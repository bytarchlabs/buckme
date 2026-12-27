// WatchDrama: Asian drama series from watchdrama.app.
//
// Plain HTML: home sections are <section> blocks of /watch/ cards, search is
// /search?q=, and a drama's page carries its episodes as embedded JSON
// ("number", "episodeId", "title", "thumbnailUrl", "streamUrl"), where the
// stream url is already a playable HLS playlist.
// Reverse engineered from WatchDrama.cs3 (classes.dex).

import 'eclipsia_framework.dart';
import 'ext_api.dart';
import 'media_models.dart';

class WatchDramaProvider extends Provider {
  @override
  String get id => 'watchdrama';

  @override
  String get name => 'WatchDrama';

  @override
  String get description => 'Asian drama series with sub and dub';

  @override
  String get siteUrl => 'https://watchdrama.app';

  @override
  String get category => 'Short Dramas';

  static const String _base = 'https://watchdrama.app';
  static const String _ua =
      'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 '
      '(KHTML, like Gecko) Chrome/149.0.0.0 Safari/537.36';

  static const Map<String, String> _headers = <String, String>{
    'User-Agent': _ua,
    'Accept':
        'text/html,application/xhtml+xml,application/xml;q=0.9,image/avif,'
        'image/webp,*/*;q=0.8',
    'Accept-Language': 'en-US,en;q=0.9',
  };

  static String? _first(List<String> values) =>
      values.isEmpty ? null : values.first;

  static String _unescape(String text) {
    var out = text
        .replaceAll('\\/', '/')
        .replaceAll('\\n', '\n')
        .replaceAll('\\r', '\r')
        .replaceAll('\\t', '\t')
        .replaceAll('\\b', '\b')
        .replaceAll('\\f', '\f')
        .replaceAll('\\\\', '\\');
    out = out.replaceAllMapped(RegExp(r'\\u([0-9a-fA-F]{4})'), (match) {
      final code = int.tryParse(match.group(1) ?? '', radix: 16);
      return code == null ? match.group(0) ?? '' : String.fromCharCode(code);
    });
    return out;
  }

  /// A string field of an embedded JSON document.
  static String _jsonString(String source, String key) {
    final pattern = RegExp(
        '"${RegExp.escape(key)}"\\s*:\\s*"((?:\\\\.|[^"\\\\])*)"',
        dotAll: true);
    final match = pattern.firstMatch(source);
    return match == null ? '' : _unescape(match.group(1) ?? '');
  }

  static Map<String, dynamic> _jsonOf(String raw) {
    try {
      final data = hostJsonDecode(raw);
      return data is Map ? eMap(data) : <String, dynamic>{};
    } catch (_) {
      return <String, dynamic>{};
    }
  }

  // ---- cards ----

  /// Every /watch/ card inside [root] (a document or element node id),
  /// deduplicated by url.
  List<MediaTitle> _cards(String root) {
    final out = <MediaTitle>[];
    final seen = <String>{};
    for (final node in hostHtmlSelect(root, 'a[href]')) {
      final href = hostHtmlAttr(node, 'href').trim();
      if (!href.startsWith('/watch/')) continue;
      final url = hostFixUrl(href, _base);
      if (!seen.add(url)) continue;
      final item = _cardOf(node, url);
      if (item != null) out.add(item);
    }
    return out;
  }

  MediaTitle? _cardOf(String node, String url) {
    var title = '';
    final titleNode = _first(hostHtmlSelect(node, '.card-title'));
    if (titleNode != null) title = hostHtmlText(titleNode).trim();
    if (title.isEmpty) {
      final altNode = _first(hostHtmlSelect(node, 'img[alt]'));
      if (altNode != null) title = hostHtmlAttr(altNode, 'alt').trim();
    }
    if (title.isEmpty) {
      title = hostHtmlAttr(node, 'aria-label')
          .replaceFirst(RegExp(r'^(Play|Show)\s+', caseSensitive: false), '')
          .trim();
    }
    if (title.isEmpty) return null;
    final imgNode = _first(hostHtmlSelect(node, 'img.card-img')) ??
        _first(hostHtmlSelect(node, 'img[src]'));
    var poster = '';
    if (imgNode != null) {
      poster = hostHtmlAttr(imgNode, 'src').trim();
      if (poster.isEmpty) poster = hostHtmlAttr(imgNode, 'data-src').trim();
    }
    return MediaTitle(
      name: title,
      url: url,
      providerId: id,
      providerName: name,
      posterUrl: poster,
      type: 'TV',
    );
  }

  // ---- provider api ----

  @override
  Future<List<MediaTitle>> homeItems() async {
    final rows = await homeRows();
    return <MediaTitle>[
      for (final row in rows) ...row.items,
    ];
  }

  @override
  Future<List<MediaRow>> homeRows() async {
    final raw =
        await hostFetch(_base, headers: _headers, referer: '$_base/');
    final doc = hostHtmlParse(raw);
    final rows = <MediaRow>[];
    for (final section in hostHtmlSelect(doc, 'section')) {
      final label = hostHtmlAttr(section, 'aria-label').trim();
      if (label.toLowerCase() == 'featured dramas') continue;
      final headingNode = _first(hostHtmlSelect(section, 'h2'));
      final heading =
          headingNode == null ? '' : hostHtmlText(headingNode).trim();
      if (heading.isEmpty) continue;
      final items = _cards(section);
      if (items.isNotEmpty) rows.add(MediaRow(title: heading, items: items));
    }
    if (rows.isEmpty) {
      final items = _cards(doc);
      if (items.isNotEmpty) rows.add(MediaRow(title: name, items: items));
    }
    return rows;
  }

  @override
  Future<List<MediaTitle>> search(String query) async {
    final raw = await hostFetch('$_base/search?q=${hostUrlEncode(query)}',
        headers: _headers, referer: '$_base/');
    return _cards(hostHtmlParse(raw));
  }

  @override
  Future<TitleDetails> load(MediaTitle title) async {
    final raw =
        await hostFetch(title.url, headers: _headers, referer: '$_base/');
    final doc = hostHtmlParse(raw);
    final h1 = _first(hostHtmlSelect(doc, 'h1'));
    var name = h1 == null ? '' : hostHtmlText(h1).trim();
    final posterNode =
        _first(hostHtmlSelect(doc, 'meta[property="og:image"]'));
    var poster =
        posterNode == null ? '' : hostHtmlAttr(posterNode, 'content').trim();
    final descNode =
        _first(hostHtmlSelect(doc, 'meta[name="description"]'));
    var description =
        descNode == null ? '' : hostHtmlAttr(descNode, 'content').trim();
    // The page keeps its data as escaped JSON inside a script.
    final normalized = raw.replaceAll('\\"', '"');
    if (name.isEmpty) name = _jsonString(normalized, 'title');
    if (poster.isEmpty) poster = _jsonString(normalized, 'posterUrl');
    if (description.isEmpty) {
      description = _jsonString(normalized, 'description');
    }
    final entries = <Entry>[];
    final seen = <String>{};
    final episodePattern = RegExp(
        r'"number"\s*:\s*(\d+)\s*,\s*"episodeId"\s*:\s*"([^"]*)"\s*,\s*'
        r'"title"\s*:\s*"([^"]*)"\s*,\s*"thumbnailUrl"\s*:\s*"([^"]*)"\s*,\s*'
        r'"streamUrl"\s*:\s*"([^"]+)"',
        dotAll: true);
    for (final match in episodePattern.allMatches(normalized)) {
      final number = match.group(1) ?? '';
      final streamUrl = _unescape(match.group(5) ?? '');
      if (streamUrl.isEmpty || !seen.add(streamUrl)) continue;
      final epTitle = _unescape(match.group(3) ?? '');
      entries.add(Entry(
        name: epTitle.isEmpty ? 'Episode $number' : epTitle,
        subtitle: 'Episode $number',
        data: streamUrl,
      ));
    }
    return TitleDetails(
      description: description.isEmpty ? name : description,
      posterUrl: poster.isNotEmpty ? poster : title.posterUrl,
      type: 'TV',
      entries: entries,
    );
  }

  /// The stream url in [entry] (a playlist) with the headers the CDN wants.
  @override
  Future<StreamLinks?> loadLinks(MediaTitle title, Entry entry) async {
    final data = entry.data.trim().isEmpty ? title.url : entry.data.trim();
    var streamUrl = data;
    var referer = '$_base/';
    if (data.startsWith('{')) {
      final map = _jsonOf(data);
      final url = eTrim(map['url']);
      if (url.isNotEmpty) streamUrl = url;
      final ref = eTrim(map['referer']);
      if (ref.isNotEmpty) referer = ref;
    }
    if (!streamUrl.startsWith('http')) return null;
    final quality = _qualityOf(streamUrl);
    final headers = <String, String>{
      'User-Agent': _ua,
      'Referer': referer,
    };
    return StreamLinks(
      videoUrl: streamUrl,
      headers: headers,
      sources: <Map<String, dynamic>>[
        <String, dynamic>{
          'url': streamUrl,
          'label': quality > 0 ? '${quality}p' : 'Auto',
          'quality': quality,
          'headers': headers,
        },
      ],
    );
  }

  static int _qualityOf(String url) {
    if (RegExp(r'[-_/]hd(\.|-)', caseSensitive: false).hasMatch(url)) {
      return 720;
    }
    if (RegExp(r'[-_/]sd(\.|-)', caseSensitive: false).hasMatch(url)) {
      return 480;
    }
    return 0;
  }
}
