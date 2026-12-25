// The native extractors, written from what each host serves and using only
// https GET, regular expressions and JSON. Every one is a host that serves
// people's own uploads or public archives, never a stream-embedding site.
//
// Each getUrl() fetches the page through the injected fetcher, finds the
// media URL and returns ExtractorLink objects; nothing here holds a player or
// a file.

import 'dom.dart';
import 'extractor_api.dart';
import 'html.dart';
import 'site_extractors.dart';
import 'text.dart';

/// Internet Archive: the item page lists its playable files.
class InternetArchiveExtractor extends ExtractorApi {
  InternetArchiveExtractor({super.fetch, super.decode});

  @override
  String get name => 'Internet Archive';
  @override
  String get mainUrl => 'https://archive.org';

  static const List<String> _media = [
    '.mp4',
    '.mpg',
    '.mkv',
    '.avi',
    '.ogv',
    '.ogg',
    '.mp3',
    '.wav',
    '.flac',
  ];

  @override
  String getExtractorUrl(String id) => '$mainUrl/details/$id';

  @override
  Future<List<ExtractorLink>> getUrl(String url, {String? referer}) async {
    final html = await fetchText(url);
    final links = <ExtractorLink>[];
    for (final m in allMatches(html, r'href\s*=\s*"([^"]*/download/[^"]+)"')) {
      final href = m.group(1) ?? '';
      final path = href.split('?').first;
      final lower = path.toLowerCase();
      var isMedia = false;
      for (final ext in _media) {
        if (lower.endsWith(ext)) isMedia = true;
      }
      if (!isMedia) continue;
      final file = path.split('/').last.replaceAll('%20', ' ');
      links.add(
        ExtractorLink(
          source: name,
          name: file,
          url: fixUrl(href, url),
          quality: qualityFromName(file),
        ),
      );
    }
    if (links.isNotEmpty) return links;
    // Fallback: the page's own video meta.
    final meta = metaContent(html, 'og:video');
    if (meta != null && meta.isNotEmpty) {
      return [ExtractorLink(source: name, name: name, url: meta)];
    }
    return links;
  }
}

/// Blogger / Google Video: the player config holds a "streams" array with
/// play_url (and a format id that gives the quality).
class BloggerExtractor extends ExtractorApi {
  BloggerExtractor({super.fetch, super.decode});

  @override
  String get name => 'Blogger';
  @override
  String get mainUrl => 'https://www.blogger.com';

  @override
  Future<List<ExtractorLink>> getUrl(String url, {String? referer}) async {
    final html = await fetchText(url);
    final links = <ExtractorLink>[];
    for (final script in scripts(html)) {
      final i = script.indexOf('"streams":[');
      if (i < 0) continue;
      final rest = script.substring(i + '"streams":['.length);
      final j = rest.indexOf(']');
      if (j < 0) continue;
      dynamic data;
      try {
        data = decodeJson('[' + rest.substring(0, j) + ']');
      } catch (_) {
        continue;
      }
      if (data is! List) continue;
      for (final item in data) {
        if (item is! Map) continue;
        final playUrl = (item['play_url'] ?? '').toString();
        if (playUrl.isEmpty) continue;
        final format = int.tryParse('${item['format_id'] ?? ''}');
        final quality = format == 18
            ? 360
            : format == 22
            ? 720
            : qualityFromName(playUrl);
        links.add(
          ExtractorLink(
            source: name,
            name: quality == null ? name : '${quality}p',
            url: playUrl,
            quality: quality,
            referer: 'https://www.youtube.com/',
          ),
        );
      }
    }
    return links;
  }
}

/// Mediafire: the download button holds the direct file.
class MediafireExtractor extends ExtractorApi {
  MediafireExtractor({super.fetch, super.decode});

  @override
  String get name => 'Mediafire';
  @override
  String get mainUrl => 'https://www.mediafire.com';

  @override
  Future<List<ExtractorLink>> getUrl(String url, {String? referer}) async {
    final html = await fetchText(url);
    final doc = parseHtml(html);
    final title = textOf(selectFirst(doc, 'div.dl-btn-label'));
    final video = attrOfNode(selectFirst(doc, 'a#downloadButton'), 'href');
    if (video == null || video.isEmpty) return const [];
    final quality = qualityFromName(title);
    return [
      ExtractorLink(
        source: name,
        name: quality == null ? name : '${quality}p',
        url: fixUrl(video, mainUrl),
        quality: quality,
      ),
    ];
  }
}

/// Sendvid: the secure video meta is an HLS playlist.
class SendvidExtractor extends ExtractorApi {
  SendvidExtractor({super.fetch, super.decode});

  @override
  String get name => 'Sendvid';
  @override
  String get mainUrl => 'https://sendvid.com';

  @override
  Future<List<ExtractorLink>> getUrl(String url, {String? referer}) async {
    final html = await fetchText(url);
    final media = metaContent(html, 'og:video:secure_url') ?? '';
    if (!media.contains('m3u8')) return const [];
    return resolveM3u8(media, name: name, referer: url);
  }
}

/// JWPlayer: the setup script lists "sources" (files) and "tracks"
/// (captions).
class JwPlayerExtractor extends ExtractorApi {
  JwPlayerExtractor({super.fetch, super.decode});

  @override
  String get name => 'JWPlayer';
  @override
  String get mainUrl => 'https://www.jwplayer.com';

  @override
  Future<List<ExtractorLink>> getUrl(String url, {String? referer}) async {
    final html = await fetchText(url);
    String? script;
    for (final s in scripts(html)) {
      for (final subtitle in jwPlayerSubtitles(s, base: url)) {
        addSubtitle(subtitle);
      }
      if (script == null &&
          (s.contains('sources:') || s.contains('"sources":'))) {
        script = s;
      }
    }
    if (script == null) return const [];
    return jwPlayerLinks(script, base: url);
  }
}

/// A generic m3u8 page: find the master playlist in the page (or a JSON map
/// of manifests) and split it into qualities.
class GenericM3u8Extractor extends ExtractorApi {
  GenericM3u8Extractor({super.fetch, super.decode});

  @override
  String get name => 'Generic m3u8';
  @override
  String get mainUrl => 'https://example.com';

  @override
  Future<List<ExtractorLink>> getUrl(String url, {String? referer}) async {
    // The url itself is a playlist: split it directly.
    if (url.contains('.m3u8')) {
      return resolveM3u8(url, name: name, referer: referer ?? url);
    }
    final html = await fetchText(url, referer: referer);
    final direct = group1(
      html,
      '["\'](https?://[^"\']+(?:master|index)\\.m3u8[^"\']*)["\']',
    );
    final manifest =
        direct ?? group1(html, '["\']([^"\']+\\.m3u8[^"\']*)["\']');
    if (manifest == null) return const [];
    return resolveM3u8(
      fixUrl(manifest, url),
      name: name,
      referer: referer ?? url,
    );
  }
}

/// YourUpload: jwplayerOptions in a script.
class YourUploadExtractor extends ExtractorApi {
  YourUploadExtractor({super.fetch, super.decode});

  @override
  String get name => 'Yourupload';
  @override
  String get mainUrl => 'https://www.yourupload.com';

  @override
  Future<List<ExtractorLink>> getUrl(String url, {String? referer}) async {
    final html = await fetchText(url);
    final quality = qualityFromName(titleOf(html));
    for (final script in scripts(html)) {
      final i = script.indexOf('var jwplayerOptions = {');
      if (i < 0) continue;
      final rest = script.substring(i + 'var jwplayerOptions = {'.length);
      final j = rest.indexOf(',\n');
      final data = j < 0 ? rest : rest.substring(0, j);
      final file = group1(data, "file\\s*:\\s*['\"]([^'\"]+)['\"]");
      if (file == null) continue;
      return [
        ExtractorLink(
          source: name,
          name: quality == null ? name : '${quality}p',
          url: fixUrl(file, url),
          quality: quality,
          referer: url,
        ),
      ];
    }
    return const [];
  }
}

/// PixelDrain: a direct file, or the /u/<id> page's download API.
class PixelDrainExtractor extends ExtractorApi {
  PixelDrainExtractor({super.fetch, super.decode});

  @override
  String get name => 'PixelDrain';
  @override
  String get mainUrl => 'https://pixeldrain.com';

  @override
  Future<List<ExtractorLink>> getUrl(String url, {String? referer}) async {
    final id = group1(url, '/u/([^/?#]+)');
    final link = id == null || id.isEmpty
        ? url
        : '$mainUrl/api/file/$id?download';
    return [ExtractorLink(source: name, name: name, url: link, referer: url)];
  }
}

/// Krakenfiles: the embed page has a <source>.
class KrakenfilesExtractor extends ExtractorApi {
  KrakenfilesExtractor({super.fetch, super.decode});

  @override
  String get name => 'Krakenfiles';
  @override
  String get mainUrl => 'https://krakenfiles.com';

  @override
  Future<List<ExtractorLink>> getUrl(String url, {String? referer}) async {
    final id = group1(url, '/(?:view|embed-video)/([a-zA-Z0-9]+)');
    if (id == null) return const [];
    final html = await fetchText('$mainUrl/embed-video/$id');
    final doc = parseHtml(html);
    final link = attrOfNode(selectFirst(doc, 'source'), 'src');
    if (link == null || link.isEmpty) return const [];
    return [
      ExtractorLink(source: name, name: name, url: fixUrl(link, mainUrl)),
    ];
  }
}

/// Builds one extractor with the fetcher/decoder the host or a test supplies.
typedef ExtractorBuilder = ExtractorApi Function({
  ExtractorFetch? fetch,
  ExtractorDecode? decode,
});

/// Every extractor this app ships.
final List<ExtractorBuilder> kExtractors = [
  ({ExtractorFetch? fetch, ExtractorDecode? decode}) =>
      InternetArchiveExtractor(fetch: fetch, decode: decode),
  ({ExtractorFetch? fetch, ExtractorDecode? decode}) =>
      BloggerExtractor(fetch: fetch, decode: decode),
  ({ExtractorFetch? fetch, ExtractorDecode? decode}) =>
      MediafireExtractor(fetch: fetch, decode: decode),
  ({ExtractorFetch? fetch, ExtractorDecode? decode}) =>
      SendvidExtractor(fetch: fetch, decode: decode),
  ({ExtractorFetch? fetch, ExtractorDecode? decode}) =>
      JwPlayerExtractor(fetch: fetch, decode: decode),
  ({ExtractorFetch? fetch, ExtractorDecode? decode}) =>
      GenericM3u8Extractor(fetch: fetch, decode: decode),
  ({ExtractorFetch? fetch, ExtractorDecode? decode}) =>
      YourUploadExtractor(fetch: fetch, decode: decode),
  ({ExtractorFetch? fetch, ExtractorDecode? decode}) =>
      PixelDrainExtractor(fetch: fetch, decode: decode),
  ({ExtractorFetch? fetch, ExtractorDecode? decode}) =>
      KrakenfilesExtractor(fetch: fetch, decode: decode),
  ...siteExtractors,
];

/// The host part of [url] ("https://host:port/path" -> "host").
String hostOf(String url) {
  final i = url.indexOf('://');
  if (i < 0) return '';
  var rest = url.substring(i + 3);
  var end = rest.length;
  for (final mark in ['/', '?', '#']) {
    final at = rest.indexOf(mark);
    if (at >= 0 && at < end) end = at;
  }
  rest = rest.substring(0, end);
  final at = rest.indexOf('@');
  if (at >= 0) rest = rest.substring(at + 1);
  final colon = rest.indexOf(':');
  if (colon >= 0) rest = rest.substring(0, colon);
  return rest.toLowerCase();
}

String _baseHost(String host) =>
    host.startsWith('www.') ? host.substring(4) : host;

bool _hostMatches(String host, String rawUrl) {
  final mainHost = hostOf(rawUrl);
  if (mainHost.isEmpty || mainHost == 'example.com') return false;
  final h = _baseHost(host);
  final m = _baseHost(mainHost);
  return h == m || h.endsWith('.' + m);
}

bool _isKnownExtractorHost(String url) {
  final host = hostOf(url);
  if (host.isEmpty) return false;
  for (final build in kExtractors) {
    final probe = build();
    if (_hostMatches(host, probe.mainUrl)) return true;
    for (final alias in probe.aliases) {
      if (_hostMatches(host, alias)) return true;
    }
  }
  return false;
}

/// The extractor that handles [url] (by host), or null.
ExtractorApi? extractorFor(
  String url, {
  ExtractorFetch? fetch,
  ExtractorDecode? decode,
}) {
  // Multi-host extractors (GDMirrorbot) resolve nested links through the
  // registry; give them a lookup that shares the caller's fetcher.
  nestedExtractorLookup = (nestedUrl, nestedFetch) =>
      extractorFor(nestedUrl, fetch: nestedFetch);
  final host = hostOf(url);
  if (host.isEmpty) return null;
  for (final build in kExtractors) {
    final probe = build();
    final rawHosts = <String>[probe.mainUrl, ...probe.aliases];
    for (final raw in rawHosts) {
      if (_hostMatches(host, raw)) {
        return build(fetch: fetch, decode: decode);
      }
    }
  }
  if (url.startsWith('https://')) {
    // Mirror domains: pick the known host the domain looks most like.
    ExtractorBuilder? mirror;
    var best = 0.75;
    for (final build in kExtractors) {
      final probe = build();
      final mainHost = hostOf(probe.mainUrl);
      if (mainHost.isEmpty || mainHost == 'example.com') continue;
      final score = similarity(_baseHost(host), _baseHost(mainHost));
      if (score > best) {
        best = score;
        mirror = build;
      }
    }
    if (mirror != null) return mirror(fetch: fetch, decode: decode);
  }
  // A plain .m3u8 url needs no page: the generic one splits it.
  if (url.startsWith('https://') && url.contains('.m3u8')) {
    return GenericM3u8Extractor(fetch: fetch, decode: decode);
  }
  // Any other https page gets one generic try for an m3u8 inside it.
  if (url.startsWith('https://')) {
    return GenericM3u8Extractor(fetch: fetch, decode: decode);
  }
  return null;
}

ExtractionResult _sortedResult(ExtractionResult result) {
  final sorted = [...result.links]
    ..sort((a, b) => (b.quality ?? 0).compareTo(a.quality ?? 0));
  return ExtractionResult(links: sorted, subtitles: result.subtitles);
}

/// The links (best quality first) and subtitles for [url]; empty when no
/// extractor applies or the page holds none. When a page has no direct
/// stream, up to [depth] levels of embedded frames on known hosts are tried.
Future<ExtractionResult> extractMedia(
  String url, {
  ExtractorFetch? fetch,
  ExtractorDecode? decode,
  int depth = 2,
}) async {
  final extractor = extractorFor(url, fetch: fetch, decode: decode);
  if (extractor == null) return const ExtractionResult();
  final result = await extractor.extract(url);
  if (result.links.isNotEmpty || depth <= 0 || !url.startsWith('https://')) {
    return _sortedResult(result);
  }
  String page = '';
  try {
    final response = await (fetch ?? defaultExtractorFetch)(
      ExtractorRequest(url: url),
    );
    page = response.body;
  } catch (_) {
    return const ExtractionResult();
  }
  final links = <ExtractorLink>[];
  final subtitles = <ExtractorSubtitle>[];
  var tried = 0;
  for (final embedded in embeddedUrls(page, url)) {
    if (embedded == url) continue;
    if (!_isKnownExtractorHost(embedded) && !embedded.contains('.m3u8')) {
      continue;
    }
    if (tried >= 3) break;
    tried++;
    try {
      final nested = await extractMedia(
        embedded,
        fetch: fetch,
        decode: decode,
        depth: depth - 1,
      );
      links.addAll(nested.links);
      subtitles.addAll(nested.subtitles);
    } catch (_) {}
    if (links.isNotEmpty) break;
  }
  return _sortedResult(ExtractionResult(links: links, subtitles: subtitles));
}
