// HotPlot: short drama series from hotplot.ai.
//
// The watch pages are a Next.js app whose payload embeds the episode list
// (`"episodes":[{id, no, title, access, ...}]`), and playback goes through
// `POST /api/v1/playback/sessions` with `{episode_id}`, which answers with a
// signed HLS `manifest_url` (the AES-128 key uri in that manifest is public).
// The site ships no extension; this was written from its pages and API.

import 'eclipsia_framework.dart';
import 'ext_api.dart';
import 'media_models.dart';

class HotPlotProvider extends Provider {
  @override
  String get id => 'hotplot';

  @override
  String get name => 'HotPlot';

  @override
  String get description => 'Short drama series from HotPlot';

  @override
  String get siteUrl => 'https://hotplot.ai';

  @override
  String get category => 'Short Dramas';

  static const String _base = 'https://hotplot.ai';
  static const String _lang = 'en-US';
  static const String _ua =
      'Mozilla/5.0 (Linux; Android 14; Pixel 8) AppleWebKit/537.36 '
      '(KHTML, like Gecko) Chrome/131.0.0.0 Mobile Safari/537.36';
  static const String _urlPrefix = 'hotplot:';

  static const Map<String, String> _headers = <String, String>{
    'User-Agent': _ua,
    'Accept': 'text/html,application/xhtml+xml,application/xml;q=0.9,*/*;q=0.8',
  };

  static String? _first(List<String> values) =>
      values.isEmpty ? null : values.first;

  /// The site sits behind Cloudflare: read pages with the host WebView and
  /// fall back to a plain fetch when that is not available.
  Future<String> _page(String url) async {
    try {
      final page = await hostWebFetch(url, referer: '$_base/');
      final body = eTrim(page?['body']);
      if (body.isNotEmpty) return body;
    } catch (_) {}
    return hostFetch(url, headers: _headers);
  }

  static Map<String, dynamic> _jsonOf(String raw) {
    try {
      final data = hostJsonDecode(raw);
      return data is Map ? eMap(data) : <String, dynamic>{};
    } catch (_) {
      return <String, dynamic>{};
    }
  }

  static Map<String, dynamic>? _payloadOf(String url) {
    final index = url.indexOf(_urlPrefix);
    if (index < 0) return null;
    final data = _jsonOf(url.substring(index + _urlPrefix.length));
    return data.isEmpty ? null : data;
  }

  /// The JSON array that follows [marker] in [source], matched by brackets.
  static String _jsonArrayAfter(String source, String marker) {
    final start = source.indexOf(marker);
    if (start < 0) return '';
    final open = source.indexOf('[', start);
    if (open < 0) return '';
    var depth = 0;
    var inString = false;
    var escaped = false;
    for (var i = open; i < source.length; i++) {
      final ch = source[i];
      if (inString) {
        if (escaped) {
          escaped = false;
        } else if (ch == '\\') {
          escaped = true;
        } else if (ch == '"') {
          inString = false;
        }
        continue;
      }
      if (ch == '"') {
        inString = true;
      } else if (ch == '[') {
        depth++;
      } else if (ch == ']') {
        depth--;
        if (depth == 0) return source.substring(open, i + 1);
      }
    }
    return '';
  }

  // ---- listings ----

  List<MediaTitle> _cards(String html) {
    final doc = hostHtmlParse(html);
    final out = <MediaTitle>[];
    final seen = <String>{};
    for (final node in hostHtmlSelect(doc, 'a[href*="/watch/"]')) {
      final href = hostHtmlAttr(node, 'href').trim();
      if (href.isEmpty || !seen.add(href)) continue;
      final img = _first(hostHtmlSelect(node, 'img'));
      var name = img == null ? '' : hostHtmlAttr(img, 'alt').trim();
      if (name.isEmpty) name = eTrim(hostHtmlText(node));
      if (name.isEmpty) continue;
      out.add(MediaTitle(
        name: name,
        url: hostFixUrl(href, _base),
        providerId: id,
        providerName: this.name,
        posterUrl: img == null ? '' : hostHtmlAttr(img, 'src').trim(),
        type: 'TV',
      ));
    }
    return out;
  }

  @override
  Future<List<MediaTitle>> homeItems() async {
    final rows = await homeRows();
    return <MediaTitle>[
      for (final row in rows) ...row.items,
    ];
  }

  @override
  Future<List<MediaRow>> homeRows() async {
    final raw = await _page('$_base/$_lang');
    final items = _cards(raw);
    if (items.isEmpty) return <MediaRow>[];
    return <MediaRow>[
      MediaRow(title: 'Home', items: items.take(30).toList()),
    ];
  }

  @override
  Future<List<MediaTitle>> search(String query) async {
    final raw = await _page(
        '$_base/$_lang/search?q=${hostUrlEncode(query)}');
    return _cards(raw);
  }

  // ---- details ----

  @override
  Future<TitleDetails> load(MediaTitle title) async {
    final raw = await _page(title.url);
    // The app payload is escaped JSON inside the page.
    final plain = raw.replaceAll(r'\"', '"');
    final doc = hostHtmlParse(raw);
    final ogTitle = _first(hostHtmlSelect(doc, 'meta[property="og:title"]'));
    final ogImage = _first(hostHtmlSelect(doc, 'meta[property="og:image"]'));
    final ogDesc =
        _first(hostHtmlSelect(doc, 'meta[property="og:description"]'));
    var poster =
        ogImage == null ? '' : hostHtmlAttr(ogImage, 'content').trim();
    if (poster.isEmpty) poster = title.posterUrl;
    final showTitle = ogTitle == null
        ? ''
        : eTrim(hostHtmlAttr(ogTitle, 'content'))
            .split('|')
            .first
            .replaceFirst(RegExp(r'^Watch\s+', caseSensitive: false), '')
            .trim();
    final episodesJson = _jsonArrayAfter(plain, '"episodes":');
    final entries = <Entry>[];
    if (episodesJson.isNotEmpty) {
      try {
        final decoded = hostJsonDecode(episodesJson);
        if (decoded is List) {
          for (final rawEpisode in decoded) {
            final episode = eMap(rawEpisode);
            final episodeId = eTrim(episode['id']);
            if (episodeId.isEmpty) continue;
            final number = eInt(episode['no']);
            final episodeTitle = eTrim(episode['title']);
            entries.add(Entry(
              name: episodeTitle.isEmpty ? 'Episode $number' : episodeTitle,
              subtitle: 'EP $number',
              data: '$_urlPrefix${hostJsonEncode(<String, dynamic>{
                'id': episodeId,
                'no': number,
                'title': episodeTitle.isEmpty ? showTitle : episodeTitle,
              })}',
            ));
          }
        }
      } catch (_) {}
    }
    return TitleDetails(
      description: ogDesc == null
          ? ''
          : eTrim(hostHtmlAttr(ogDesc, 'content')),
      posterUrl: poster,
      type: 'TV',
      entries: entries,
    );
  }

  // ---- links ----

  @override
  Future<StreamLinks?> loadLinks(MediaTitle title, Entry entry) async {
    final info = _payloadOf(entry.data);
    if (info == null) return null;
    final episodeId = eTrim(info['id']);
    if (episodeId.isEmpty) return null;
    final headers = <String, String>{
      'Content-Type': 'application/json',
      'User-Agent': _ua,
      'Origin': _base,
      'Referer': title.url,
    };
    final response = await hostPostJson(
        '$_base/api/v1/playback/sessions',
        <String, dynamic>{'episode_id': episodeId},
        headers: headers);
    final data = eMap(_jsonOf(eHttpBody(response))['data']);
    final manifest = eTrim(data['manifest_url']);
    if (manifest.isEmpty) return null;
    final playHeaders = <String, String>{
      'User-Agent': _ua,
      'Referer': '$_base/',
    };
    final subtitles = <Map<String, dynamic>>[];
    for (final rawSub in eList(data['subtitles'])) {
      final map = eMap(rawSub);
      final url = eTrim(map['url']);
      if (url.isEmpty) continue;
      subtitles.add(<String, dynamic>{
        'url': url,
        'label': eTrim(map['language']).isEmpty
            ? eTrim(map['label'])
            : eTrim(map['language']),
      });
    }
    return StreamLinks(
      videoUrl: manifest,
      headers: playHeaders,
      sources: <Map<String, dynamic>>[
        <String, dynamic>{
          'url': manifest,
          'label': 'HLS',
          'headers': playHeaders,
        },
      ],
      subtitles: subtitles,
    );
  }
}
