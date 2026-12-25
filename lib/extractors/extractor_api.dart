// The native extractor framework, in the spirit of CloudStream's
// ExtractorApi.
//
// An extractor turns a page URL (a video host's watch page) into the direct
// stream links inside it. Each extractor is a small class with a mainUrl and
// a getUrl() that fetches the page, finds the media URL with regular
// expressions and returns ExtractorLink objects.
//
// Only GET + regex + JSON extractors: the JS-only embed resolvers are not
// here, since the app has no JavaScript engine for them.
//
// The fetch and decode hooks are injected: ExtensionHostApi passes its
// permission-checked HTTP fetcher, and tests pass saved pages.

import 'dart:convert';

import 'html.dart';
import 'network.dart';
import 'subtitles.dart';

export 'network.dart';

/// Decodes JSON text into maps/lists; throws on invalid JSON.
typedef ExtractorDecode = Object? Function(String source);

/// The default JSON decoder.
Object? defaultExtractorDecode(String source) => jsonDecode(source);

abstract class ExtractorApi {
  ExtractorApi({ExtractorFetch? fetch, ExtractorDecode? decode})
    : _fetch = fetch ?? defaultExtractorFetch,
      _decode = decode ?? defaultExtractorDecode;

  final ExtractorFetch _fetch;
  final ExtractorDecode _decode;
  final List<ExtractorSubtitle> _subtitles = [];

  /// The fetcher this extractor was built with, for extractors that resolve
  /// nested hosts.
  ExtractorFetch get fetcher => _fetch;

  String get name;
  String get mainUrl;

  /// Extra host URLs (mirror domains) that route to this extractor.
  List<String> get aliases => const [];

  /// The stream links found in [url]. Throws when the page cannot be parsed.
  Future<List<ExtractorLink>> getUrl(String url, {String? referer});

  /// The canonical page for an id, e.g. `$mainUrl/e/$id`.
  String getExtractorUrl(String id) => '$mainUrl/$id';

  /// Subtitles found during the last [extract] call.
  List<ExtractorSubtitle> get subtitles => List.unmodifiable(_subtitles);

  /// Records a subtitle track found by an extractor.
  void addSubtitle(ExtractorSubtitle subtitle) => _subtitles.add(subtitle);

  /// Runs [getUrl] and returns the links plus any subtitles it recorded.
  Future<ExtractionResult> extract(String url, {String? referer}) async {
    _subtitles.clear();
    final links = await getUrl(url, referer: referer);
    return ExtractionResult(
      links: links,
      subtitles: List.unmodifiable(_subtitles),
    );
  }

  /// Sends a full request and returns its response (status, final URL,
  /// headers, cookies and body).
  Future<ExtractorResponse> send(
    String url, {
    String method = 'GET',
    Map<String, String>? headers,
    String? referer,
    String body = '',
    bool followRedirects = true,
  }) {
    final merged = <String, String>{...?headers};
    if (referer != null && referer.isNotEmpty) {
      final hasReferer = merged.keys.any((k) => k.toLowerCase() == 'referer');
      if (!hasReferer) merged['Referer'] = referer;
    }
    return _fetch(
      ExtractorRequest(
        url: url,
        method: method,
        headers: merged,
        body: body,
        followRedirects: followRedirects,
      ),
    );
  }

  /// Fetches [url] with optional headers/referer and returns the body text.
  Future<String> fetchText(
    String url, {
    Map<String, String>? headers,
    String? referer,
    String method = 'GET',
    String body = '',
    bool followRedirects = true,
  }) async {
    final response = await send(
      url,
      method: method,
      headers: headers,
      referer: referer,
      body: body,
      followRedirects: followRedirects,
    );
    return response.body;
  }

  /// POSTs an application/x-www-form-urlencoded form.
  Future<ExtractorResponse> postForm(
    String url,
    Map<String, String> fields, {
    Map<String, String>? headers,
    String? referer,
  }) {
    final body = fields.entries
        .map(
          (e) =>
              '${Uri.encodeQueryComponent(e.key)}=${Uri.encodeQueryComponent(e.value)}',
        )
        .join('&');
    final merged = <String, String>{
      'content-type': 'application/x-www-form-urlencoded',
      ...?headers,
    };
    return send(
      url,
      method: 'POST',
      headers: merged,
      referer: referer,
      body: body,
    );
  }

  /// POSTs a JSON body.
  Future<ExtractorResponse> postJson(
    String url,
    Object value, {
    Map<String, String>? headers,
    String? referer,
  }) {
    final merged = <String, String>{
      'content-type': 'application/json',
      ...?headers,
    };
    return send(
      url,
      method: 'POST',
      headers: merged,
      referer: referer,
      body: jsonEncode(value),
    );
  }

  /// Decodes JSON with the injected decoder.
  Object? decodeJson(String source) => _decode(source);

  /// Splits [streamUrl] into its variants by fetching the playlist (a media
  /// playlist is returned as itself). One fetch is enough: the variants are
  /// links to the host's own player.
  Future<List<ExtractorLink>> resolveM3u8(
    String streamUrl, {
    String name = 'm3u8',
    String? referer,
    Map<String, String> headers = const {},
  }) async {
    var text = '';
    try {
      text = await fetchText(streamUrl, headers: headers, referer: referer);
    } catch (_) {
      return [
        ExtractorLink(
          source: name,
          name: name,
          url: streamUrl,
          referer: referer,
          headers: headers,
          isM3u8: true,
        ),
      ];
    }
    final playlist = parseHls(text, streamUrl);
    if (playlist.iFramesOnly) return const <ExtractorLink>[];
    for (final track in playlist.media) {
      if (track.type != 'SUBTITLES' || track.uri.isEmpty) continue;
      addSubtitle(
        ExtractorSubtitle(
          url: track.uri,
          label: track.name,
          language: normalizeLanguage(
            track.language.isNotEmpty ? track.language : track.name,
          ),
          kind: 'subtitles',
          referer: referer,
          headers: headers,
        ),
      );
    }
    final audioGroups = <String>{
      for (final track in playlist.media)
        if (track.type == 'AUDIO' && track.uri.isNotEmpty) track.groupId,
    };
    final needsMaster = playlist.variants.any(
      (v) => v.audioGroup.isNotEmpty && audioGroups.contains(v.audioGroup),
    );
    if (needsMaster) {
      // Separate audio renditions need the master playlist; the player picks
      // the matching audio group itself.
      return [
        ExtractorLink(
          source: name,
          name: name,
          url: streamUrl,
          referer: referer,
          headers: headers,
          isM3u8: true,
        ),
      ];
    }
    if (playlist.variants.isNotEmpty) {
      final links = <ExtractorLink>[];
      for (final v in playlist.variants) {
        final label = qualityLabel(v.quality);
        links.add(
          ExtractorLink(
            source: name,
            name: label.isEmpty ? name : label,
            url: v.url,
            quality: v.quality,
            referer: referer,
            headers: headers,
            isM3u8: true,
          ),
        );
      }
      return links;
    }
    // A media playlist (segments) or an unparsed playlist: the stream URL
    // itself is the playable link.
    return [
      ExtractorLink(
        source: name,
        name: name,
        url: streamUrl,
        referer: referer,
        headers: headers,
        isM3u8: true,
      ),
    ];
  }

  /// The links a jwplayer setup script holds (CloudStream's JwPlayerHelper):
  /// the "sources" files, or failing that any HLS url in the script.
  List<ExtractorLink> jwPlayerLinks(
    String script, {
    required String base,
    Map<String, String> headers = const {},
  }) {
    final links = <ExtractorLink>[];
    for (final block in allMatches(script, '"?sources"?:\\s*(\\[.*?\\])')) {
      final raw = block.group(1) ?? '';
      var marked = raw;
      for (final key in ['file', 'label', 'type']) {
        marked = marked.replaceAll(
          RegExp('"?' + key + '"?:'),
          '"' + key + '":',
        );
      }
      dynamic data;
      try {
        data = decodeJson(marked);
      } catch (_) {
        try {
          final fixed = marked
              .replaceAll("'", '"')
              .replaceAll(RegExp(r',\s*}'), '}')
              .replaceAll(RegExp(r',\s*\]'), ']');
          data = decodeJson(fixed);
        } catch (_) {
          data = null;
        }
      }
      if (data is! List) continue;
      for (final item in data) {
        if (item is! Map) continue;
        final file = (item['file'] ?? '').toString();
        if (file.isEmpty) continue;
        final label = (item['label'] ?? 'JWPlayer').toString();
        links.add(
          ExtractorLink(
            source: 'JWPlayer',
            name: label,
            url: fixUrl(file, base),
            quality: qualityFromName(label),
            referer: base,
            headers: headers,
            isM3u8: file.contains('.m3u8') || file.contains('.txt'),
          ),
        );
      }
    }
    if (links.isEmpty) {
      for (final m in allMatches(script, "file\\s*:\\s*['\"]([^'\"]+)['\"]")) {
        final file = m.group(1) ?? '';
        if (file.isEmpty) continue;
        if (!file.startsWith('http') && !file.startsWith('/')) continue;
        links.add(
          ExtractorLink(
            source: 'JWPlayer',
            name: 'JWPlayer',
            url: fixUrl(file, base),
            referer: base,
            headers: headers,
            isM3u8: file.contains('.m3u8') || file.contains('.txt'),
          ),
        );
      }
    }
    if (links.isEmpty) {
      for (final m in allMatches(
        script,
        "[:=]\\s*['\"]([^'\"\\s]+(?:\\.m3u8|master\\.txt)[^'\"\\s]*)['\"]",
      )) {
        final url = m.group(1) ?? '';
        if (url.isEmpty) continue;
        links.add(
          ExtractorLink(
            source: 'JWPlayer',
            name: 'JWPlayer',
            url: fixUrl(url, base),
            referer: base,
            headers: headers,
            isM3u8: true,
          ),
        );
      }
    }
    return links;
  }

  /// The caption/subtitle tracks a jwplayer setup script holds.
  List<ExtractorSubtitle> jwPlayerSubtitles(
    String script, {
    required String base,
  }) {
    final subtitles = <ExtractorSubtitle>[];
    for (final block in allMatches(script, '"?tracks"?:\\s*(\\[.*?\\])')) {
      final raw = block.group(1) ?? '';
      var marked = raw;
      for (final key in ['file', 'kind', 'label']) {
        marked = marked.replaceAll(
          RegExp('"?' + key + '"?:'),
          '"' + key + '":',
        );
      }
      dynamic data;
      try {
        data = decodeJson(marked);
      } catch (_) {
        try {
          final fixed = marked
              .replaceAll("'", '"')
              .replaceAll(RegExp(r',\s*}'), '}')
              .replaceAll(RegExp(r',\s*\]'), ']');
          data = decodeJson(fixed);
        } catch (_) {
          data = null;
        }
      }
      if (data is! List) continue;
      for (final item in data) {
        if (item is! Map) continue;
        final file = (item['file'] ?? '').toString();
        final label = (item['label'] ?? '').toString();
        final kind = (item['kind'] ?? '').toString().toLowerCase();
        if (file.isEmpty || label.isEmpty) continue;
        if (!kind.contains('caption') && !kind.contains('subtitle')) continue;
        subtitles.add(
          ExtractorSubtitle(
            url: fixUrl(file, base),
            label: label,
            language: normalizeLanguage(label),
            kind: kind,
            referer: base,
          ),
        );
      }
    }
    return subtitles;
  }
}

/// One playable link an extractor found.
class ExtractorLink {
  const ExtractorLink({
    required this.source,
    required this.name,
    required this.url,
    this.quality,
    this.referer,
    this.headers = const {},
    this.isM3u8 = false,
  });

  /// The extractor that found it.
  final String source;

  /// A label for the link (the file name, the quality, ...).
  final String name;
  final String url;
  final int? quality;
  final String? referer;
  final Map<String, String> headers;
  final bool isM3u8;

  /// [headers] plus the referer (when no Referer header is already set).
  Map<String, String> get allHeaders {
    final ref = referer;
    if (ref == null || ref.isEmpty) return headers;
    final hasReferer = headers.keys.any((k) => k.toLowerCase() == 'referer');
    if (hasReferer) return headers;
    return {...headers, 'Referer': ref};
  }
}

/// One subtitle track an extractor found.
class ExtractorSubtitle {
  const ExtractorSubtitle({
    required this.url,
    this.label = '',
    this.language = '',
    this.kind = '',
    this.referer,
    this.headers = const {},
  });

  final String url;
  final String label;
  final String language;
  final String kind;
  final String? referer;
  final Map<String, String> headers;
}

/// Everything one extraction found.
class ExtractionResult {
  const ExtractionResult({this.links = const [], this.subtitles = const []});

  final List<ExtractorLink> links;
  final List<ExtractorSubtitle> subtitles;
}
