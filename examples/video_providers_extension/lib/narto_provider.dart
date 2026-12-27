// Narto Drama: short drama series from edge.narto-drama.com.
//
// Server-rendered HTML: the home and /search pages list `article` cards
// linking to /detail/watch/<slug>, and a detail page embeds its episode list
// as `const episodeItemsRaw = [...]` JSON, each episode carrying a direct
// mp4 (or a provider play url). The site itself ships no extension; this was
// written from its pages.

import 'eclipsia_framework.dart';
import 'ext_api.dart';
import 'media_models.dart';

class NartoProvider extends Provider {
  @override
  String get id => 'narto';

  @override
  String get name => 'Narto Drama';

  @override
  String get description => 'Short drama series from Narto Drama';

  @override
  String get siteUrl => 'https://edge.narto-drama.com';

  @override
  String get category => 'Short Dramas';

  static const String _base = 'https://edge.narto-drama.com';
  static const String _lang = 'en-US';
  static const String _ua =
      'Mozilla/5.0 (Linux; Android 14; Pixel 8) AppleWebKit/537.36 '
      '(KHTML, like Gecko) Chrome/131.0.0.0 Mobile Safari/537.36';
  static const String _urlPrefix = 'narto:';

  static const Map<String, String> _headers = <String, String>{
    'User-Agent': _ua,
    'Accept': 'text/html,application/xhtml+xml,application/xml;q=0.9,*/*;q=0.8',
    'Accept-Language': 'en-US,en;q=0.9',
  };

  static String? _first(List<String> values) =>
      values.isEmpty ? null : values.first;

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

  /// The JSON array that follows [marker] in [source], matched by brackets so
  /// nested arrays and strings do not cut it short.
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
    for (final node in hostHtmlSelect(doc, 'article')) {
      final anchor =
          _first(hostHtmlSelect(node, 'a[href*="/detail/watch/"]'));
      var href = anchor == null ? '' : hostHtmlAttr(anchor, 'href').trim();
      if (href.isEmpty) href = hostHtmlAttr(node, 'data-watch-url').trim();
      if (href.isEmpty || !seen.add(href)) continue;
      final img = _first(hostHtmlSelect(node, 'img'));
      final titleNode = _first(hostHtmlSelect(node, 'h3.title'));
      var name = titleNode == null ? '' : eTrim(hostHtmlText(titleNode));
      if (name.isEmpty && anchor != null) {
        name = eTrim(hostHtmlText(anchor));
      }
      if (name.isEmpty && img != null) name = hostHtmlAttr(img, 'alt').trim();
      if (name.isEmpty) continue;
      out.add(MediaTitle(
        name: name,
        url: href,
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
    final raw = await hostFetch('$_base/?lang=$_lang', headers: _headers);
    final items = _cards(raw);
    if (items.isEmpty) return <MediaRow>[];
    return <MediaRow>[
      MediaRow(
        title: 'Home',
        items: items.take(30).toList(),
      ),
    ];
  }

  @override
  Future<List<MediaTitle>> search(String query) async {
    final raw = await hostFetch(
        '$_base/search?q=${hostUrlEncode(query)}&lang=$_lang',
        headers: _headers,
        referer: '$_base/');
    return _cards(raw);
  }

  // ---- details ----

  @override
  Future<TitleDetails> load(MediaTitle title) async {
    final raw = await hostFetch(title.url, headers: _headers);
    final doc = hostHtmlParse(raw);
    final posterNode = _first(hostHtmlSelect(doc, 'meta[property="og:image"]'));
    final descNode = _first(hostHtmlSelect(doc, 'meta[property="og:description"]')) ??
        _first(hostHtmlSelect(doc, 'meta[name="description"]'));
    final movieId =
        RegExp(r'const movieId = (\d+);').firstMatch(raw)?.group(1) ?? '';
    var poster =
        posterNode == null ? '' : hostHtmlAttr(posterNode, 'content').trim();
    if (poster.isEmpty && movieId.isNotEmpty) {
      poster = '$_base/assets/poster/$movieId.jpg';
    }
    final provider =
        RegExp(r'const movieSourceAppName = "([^"]*)"').firstMatch(raw)?.group(1) ??
            '';
    final episodesJson = _jsonArrayAfter(raw, 'const episodeItemsRaw =');
    final entries = <Entry>[];
    if (episodesJson.isNotEmpty) {
      try {
        final decoded = hostJsonDecode(episodesJson);
        if (decoded is List) {
          for (final rawEpisode in decoded) {
            final episode = eMap(rawEpisode);
            final number = eInt(episode['number']);
            final direct = eTrim(episode['direct_play_url']);
            final play = eTrim(episode['play_url']);
            final watch = eTrim(episode['watch_url']);
            if (direct.isEmpty && play.isEmpty) continue;
            var name = eTrim(episode['title']);
            if (name.isEmpty) name = 'Episode $number';
            entries.add(Entry(
              name: name,
              data: '$_urlPrefix${hostJsonEncode(<String, dynamic>{
                'number': number,
                'direct': direct,
                'play': play,
                'provider': provider,
                'watch': watch,
              })}',
            ));
          }
        }
      } catch (_) {}
    }
    // A series page (no episode JSON) links each episode's watch page: the
    // link is resolved from there when it plays.
    if (entries.isEmpty) {
      final seen = <String>{};
      final numbered = <Map<String, dynamic>>[];
      for (final node in hostHtmlSelect(doc, 'a[href*="/detail/watch/"]')) {
        final href = hostHtmlAttr(node, 'href').trim();
        final match = RegExp(r'/detail/watch/.+?/(\d+)(?:\?|$)').firstMatch(href);
        if (match == null) continue;
        final number = int.tryParse(match.group(1) ?? '') ?? 0;
        final clean = href.split('?').first;
        if (number <= 0 || !seen.add(clean)) continue;
        numbered.add(<String, dynamic>{'number': number, 'url': clean});
      }
      numbered.sort((a, b) => eInt(a['number']).compareTo(eInt(b['number'])));
      for (final episode in numbered) {
        final number = eInt(episode['number']);
        entries.add(Entry(
          name: 'Episode $number',
          data: '$_urlPrefix${hostJsonEncode(<String, dynamic>{
            'number': number,
            'episodeUrl': eTrim(episode['url']),
            'provider': provider,
          })}',
        ));
      }
    }
    return TitleDetails(
      description: descNode == null
          ? ''
          : eTrim(hostHtmlAttr(descNode, 'content')),
      posterUrl: poster.isNotEmpty ? poster : title.posterUrl,
      type: 'TV',
      entries: entries,
    );
  }

  // ---- links ----

  @override
  Future<StreamLinks?> loadLinks(MediaTitle title, Entry entry) async {
    final info = _payloadOf(entry.data);
    if (info == null) return null;
    var direct = eTrim(info['direct']);
    var play = eTrim(info['play']);
    final provider = eTrim(info['provider']).toLowerCase();
    final number = eInt(info['number']);
    final episodeUrl = eTrim(info['episodeUrl']);
    // An entry from a series page knows only its episode's watch page.
    if (direct.isEmpty && play.isEmpty && episodeUrl.isNotEmpty) {
      try {
        final raw = await hostFetch(episodeUrl, headers: _headers);
        final json = _jsonArrayAfter(raw, 'const episodeItemsRaw =');
        final decoded = json.isEmpty ? null : hostJsonDecode(json);
        if (decoded is List) {
          for (final item in decoded) {
            final episode = eMap(item);
            if (eInt(episode['number']) != number) continue;
            direct = eTrim(episode['direct_play_url']);
            play = eTrim(episode['play_url']);
            break;
          }
        }
      } catch (_) {}
    }
    var playUrl = play;
    // DramaBox hands out an encrypted play url: the site decrypts it through
    // its bridge before playing.
    if (playUrl.isNotEmpty && provider == 'dramabox') {
      playUrl = await _decryptBridge(playUrl);
    }
    final headers = <String, String>{
      'User-Agent': _ua,
      'Referer': '$_base/',
    };
    final urls = <String>[
      if (playUrl.isNotEmpty) playUrl,
      if (direct.isNotEmpty) direct,
    ];
    if (urls.isEmpty) return null;
    final sources = <Map<String, dynamic>>[];
    for (var i = 0; i < urls.length; i++) {
      sources.add(<String, dynamic>{
        'url': urls[i],
        'label': i == 0 ? 'Main' : 'Backup',
        'headers': headers,
      });
    }
    return StreamLinks(
      videoUrl: urls.first,
      headers: headers,
      sources: sources,
    );
  }

  /// The site's DramaBox decrypt bridge, used when a title's play url is
  /// encrypted.
  Future<String> _decryptBridge(String url) async {
    try {
      final raw = await hostFetch(
          'https://api.sansekai.my.id/api/dramabox/decrypt-stream'
          '?url=${hostUrlEncode(url)}',
          headers: _headers);
      final data = _jsonOf(raw);
      for (final key in <String>['url', 'stream', 'play_url', 'link']) {
        final value = eTrim(data[key]);
        if (value.isNotEmpty) return value;
      }
      final nested = eMap(data['data']);
      for (final key in <String>['url', 'stream', 'play_url', 'link']) {
        final value = eTrim(nested[key]);
        if (value.isNotEmpty) return value;
      }
    } catch (_) {}
    return '';
  }
}
