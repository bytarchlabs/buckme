// AnimeWorld, ported from the Eclipsia CloudStream source `gravix.js`.
//
// The site is searched by the TMDB (or kitsu/anilist) title, the series page
// is resolved to an episode link, and the episode page's iframes are turned
// into streams: Zephyrix players through their getVideo API, Abyss players
// through enc-dec.app, and direct dub links as-is.

import 'dart:convert';
import 'dart:math' as math;

import 'eclipsia_framework.dart';

class GravixSource extends ESiteSource {
  @override
  String get id => 'gravix';

  @override
  String get name => 'Gravix.';

  @override
  String get siteUrl => 'https://watchanimeworld.one';

  @override
  Future<List<EStream>> streams(EQuery query) =>
      guard(() => _GravixRun(query).run());
}

const String _baseUrl = 'https://watchanimeworld.one';
const String _tmdbApi = 'https://api.themoviedb.org/3';
const String _tmdbKey = '307b7b8ef035c6aa336900aef4e203bd';
const String _userAgent =
    'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 '
    '(KHTML, like Gecko) Chrome/157.0.0.0 Safari/537.36';

const Map<String, String> _headers = <String, String>{
  'User-Agent': _userAgent,
  'Accept':
      'text/html,application/xhtml+xml,application/xml;q=0.9,*/*;q=0.8',
  'Accept-Language': 'en-US,en;q=0.9',
  'Referer': '$_baseUrl/',
};

class _AnimeRef {
  const _AnimeRef(this.source, this.id, this.episode);

  final String source;
  final String id;
  final String? episode;
}

class _HtmlNode {
  _HtmlNode(this.tag, this.attrs, this.parent);

  final String tag;
  final Map<String, String> attrs;
  final _HtmlNode? parent;
  final List<_HtmlNode> children = <_HtmlNode>[];
  String text = '';
}

class _GravixRun {
  _GravixRun(this.request);

  final EQuery request;

  late String _mediaType;
  late int _season;
  late int _episode;
  _AnimeRef? _animeRef;
  Map<String, dynamic>? _queryState;

  Future<List<EStream>> run() async {
    _setupQuery();
    final query = _buildQuery();
    if (query == null) return const <EStream>[];
    _queryState = query;
    final info = await _getTmdbInfo(query['isSeries'] == true);
    if (info == null || es(info['title']).isEmpty) return const <EStream>[];
    final candidates = await _searchSite(info, query['isSeries'] == true);
    if (candidates.isEmpty) return const <EStream>[];
    final pageUrl = await _resolvePage(query, candidates);
    return pageUrl != null ? await _streamsFor(pageUrl) : const <EStream>[];
  }

  void _setupQuery() {
    var type = request.mediaType.toLowerCase().trim();
    if (type == 'series' || type == 'show' || type == 'other') type = 'tv';
    _mediaType = type;
    _season = request.season;
    _episode = request.episode;
    final match = RegExp(r'^(kitsu|anilist):(\d+)(?::(\d+))?$',
            caseSensitive: false)
        .firstMatch(request.tmdbId.trim());
    if (match != null) {
      _animeRef = _AnimeRef(
        (match.group(1) ?? '').toLowerCase(),
        match.group(2) ?? '',
        match.group(3),
      );
      _mediaType = 'tv';
      _season = 1;
      final third = match.group(3);
      _episode = third != null
          ? int.tryParse(third) ?? 0
          : (request.episode != 0 ? request.episode : 1);
    }
  }

  Map<String, dynamic>? _buildQuery() {
    final isNumeric = RegExp(r'^\d+$').hasMatch(request.tmdbId);
    if (_animeRef == null && !isNumeric) return null;
    if (_mediaType != 'movie' && _mediaType != 'tv') return null;
    if (_mediaType != 'tv') {
      return <String, dynamic>{'isSeries': false, 'season': 0, 'episode': 0};
    }
    if (_season < 1 || _episode < 1) return null;
    return <String, dynamic>{
      'isSeries': true,
      'season': _season,
      'episode': _episode,
    };
  }

  static Map<String, String> _merge(
      Map<String, String> first, Map<String, String> second) {
    return <String, String>{...first, ...second};
  }

  static bool _isOk(Map<String, dynamic> response) {
    final status = eInt(response['status']);
    return status >= 200 && status < 300;
  }

  static String _headerOf(Map<String, dynamic> response, String name) {
    final raw = response['headers'];
    if (raw is Map) {
      for (final entry in raw.entries) {
        if (es(entry.key).toLowerCase() == name.toLowerCase()) {
          return es(entry.value);
        }
      }
    }
    return '';
  }

  // ---- transport ----

  Future<Map<String, dynamic>?> _request(
    String url, {
    String method = 'GET',
    Map<String, String>? headers,
    String? body,
  }) async {
    final response = await eHttp(url,
        method: method, headers: headers, body: body ?? '');
    return response.isEmpty ? null : response;
  }

  Future<String> _getText(String url, [Map<String, String>? extra]) async {
    final response = await _request(url,
        headers: extra == null ? _headers : _merge(_headers, extra));
    if (response == null || !_isOk(response)) return '';
    return es(response['body']);
  }

  Future<dynamic> _fetchJson(
    String url, {
    String method = 'GET',
    Map<String, String>? headers,
    String? body,
  }) async {
    final response =
        await _request(url, method: method, headers: headers, body: body);
    if (response == null || !_isOk(response)) return null;
    try {
      return jsonDecode(es(response['body']));
    } catch (_) {
      return null;
    }
  }

  // ---- anime info ----

  Future<Map<String, dynamic>?> _fetchAnimeInfo() async {
    final ref = _animeRef!;
    if (ref.source == 'anilist') {
      final data = await _fetchJson(
        'https://graphql.anilist.co',
        method: 'POST',
        headers: const <String, String>{
          'Content-Type': 'application/json',
          'Accept': 'application/json',
        },
        body: jsonEncode(<String, dynamic>{
          'query':
              'query(\$id:Int){Media(id:\$id,type:ANIME){id format startDate{year} synonyms title{romaji english native}}}',
          'variables': <String, dynamic>{'id': int.tryParse(ref.id) ?? 0},
        }),
      );
      final media = eMap(eMap(eMap(data)['data'])['Media']);
      if (media.isEmpty) return null;
      final names = eMap(media['title']);
      final all = <dynamic>[
        names['english'],
        names['romaji'],
        ...eList(media['synonyms']),
        names['native'],
      ];
      final titles = <String>[];
      for (final value in all) {
        final title = es(value);
        if (eTruthy(value) && !titles.contains(title)) titles.add(title);
      }
      final limited = titles.take(8).toList();
      if (limited.isEmpty) return null;
      final startDate = eMap(media['startDate']);
      return <String, dynamic>{
        'name': limited[0],
        'titles': limited,
        'year': _yearOf(startDate['year']),
        'anilistId': es(media['id']),
        'isMovie': es(media['format']).toUpperCase() == 'MOVIE',
      };
    }

    final data = await _fetchJson(
      'https://kitsu.io/api/edge/anime/${ref.id}?include=mappings',
      headers: const <String, String>{'Accept': 'application/vnd.api+json'},
    );
    if (data == null) return null;
    final attributes = eMap(eMap(eMap(data)['data'])['attributes']);
    if (attributes.isEmpty) return null;
    final map = eMap(attributes['titles']);
    final titles = <String>[];
    for (final value in <dynamic>[
      map['en'],
      map['en_us'],
      attributes['canonicalTitle'],
      map['en_jp'],
      map['ja_jp'],
      ...eList(attributes['abbreviatedTitles']),
    ]) {
      final title = es(value);
      if (eTruthy(value) && !titles.contains(title)) titles.add(title);
    }
    final limited = titles.take(8).toList();
    if (limited.isEmpty) return null;
    final mappings = <Map<String, dynamic>>[
      for (final item in eList(eMap(data)['included']))
        if (eMap(eMap(item)['attributes'])['externalSite'] == 'anilist/anime')
          eMap(item)
    ];
    return <String, dynamic>{
      'name': limited[0],
      'titles': limited,
      'year': _yearOf(eSlice(es(attributes['startDate']), 0, 4)),
      'anilistId': mappings.isNotEmpty
          ? es(eMap(mappings[0]['attributes'])['externalId'])
          : null,
      'isMovie': es(attributes['subtype']).toLowerCase() == 'movie',
    };
  }

  static int? _yearOf(Object? value) {
    final text = es(value);
    if (text.isEmpty) return null;
    final head = eSlice(text, 0, 4);
    final match = RegExp(r'^\d+').firstMatch(head);
    return match == null ? null : int.tryParse(match.group(0)!);
  }

  Future<Map<String, dynamic>?> _getTmdbInfo(bool isSeries) async {
    if (_animeRef != null) {
      final info = await _fetchAnimeInfo();
      if (info == null) return null;
      if (info['isMovie'] == true) {
        final state = _queryState;
        if (state != null) state['isSeries'] = false;
      }
      final titles = eList(info['titles']);
      return <String, dynamic>{
        'title': es(info['name']),
        'originalTitle': titles.length > 1 ? es(titles[1]) : '',
      };
    }
    final data = await _fetchJson(
        '$_tmdbApi/${isSeries ? 'tv' : 'movie'}/${request.tmdbId}?api_key=$_tmdbKey');
    if (data == null) return null;
    final details = eMap(data);
    final title = es(details['name']).isNotEmpty
        ? es(details['name'])
        : es(details['title']);
    final original = es(details['original_name']).isNotEmpty
        ? es(details['original_name'])
        : es(details['original_title']);
    return <String, dynamic>{'title': title, 'originalTitle': original};
  }

  // ---- html ----

  static String _decodeEntities(String text) {
    if (!text.contains('&')) return text;
    return text.replaceAllMapped(
      RegExp(r'&(#x[0-9a-f]+|#[0-9]+|[a-z]+);', caseSensitive: false),
      (match) {
        final all = match.group(0)!;
        final body = (match.group(1) ?? '').toLowerCase();
        if (body.startsWith('#')) {
          final code = body.startsWith('#x')
              ? int.tryParse(body.substring(2), radix: 16)
              : int.tryParse(body.substring(1));
          if (code != null && code > 0 && code < 65536) {
            return String.fromCharCode(code);
          }
          return all;
        }
        const named = <String, String>{
          'amp': '&',
          'lt': '<',
          'gt': '>',
          'quot': '"',
          'apos': "'",
          'nbsp': ' ',
        };
        return named[body] ?? all;
      },
    );
  }

  static Map<String, String> _parseAttrs(String source) {
    final attrs = <String, String>{};
    final pattern = RegExp(
        r'''([^\s"'<>/=]+)(?:\s*=\s*(?:"([^"]*)"|'([^']*)'|([^\s"'=<>`]+)))?''');
    for (final match in pattern.allMatches(source)) {
      final name = (match.group(1) ?? '').toLowerCase();
      if (attrs.containsKey(name)) continue;
      final value =
          match.group(2) ?? match.group(3) ?? match.group(4) ?? '';
      attrs[name] = _decodeEntities(value);
    }
    return attrs;
  }

  static _HtmlNode _parseHtml(String html) {
    final root = _HtmlNode('#root', <String, String>{}, null);
    final lower = html.toLowerCase();
    const voids =
        ' area base br col embed hr img input link meta param source track wbr ';
    final pattern = RegExp(
        r'''<!--[\s\S]*?-->|<(\/?)([a-zA-Z][a-zA-Z0-9:-]*)((?:"[^"]*"|'[^']*'|[^'">])*)>''');
    var current = root;
    var last = 0;
    var skipUntil = 0;

    void addText(String raw) {
      if (raw.isEmpty) return;
      final node = _HtmlNode('#text', <String, String>{}, current);
      node.text = _decodeEntities(raw);
      current.children.add(node);
    }

    for (final match in pattern.allMatches(html)) {
      if (match.start < skipUntil) continue;
      if (match.start > last) addText(html.substring(last, match.start));
      last = match.end;
      final tagName = match.group(2);
      if (tagName == null) continue;
      final name = tagName.toLowerCase();
      if (match.group(1) == '/') {
        var up = current;
        while (up.parent != null && up.tag != name) {
          up = up.parent!;
        }
        if (up.tag == name) current = up.parent ?? current;
        continue;
      }
      final rest = match.group(3) ?? '';
      final node = _HtmlNode(name, _parseAttrs(rest), current);
      current.children.add(node);
      if (voids.contains(' $name ') || RegExp(r'/\s*$').hasMatch(rest)) {
        continue;
      }
      current = node;
      if (name == 'script' || name == 'style') {
        var end = lower.indexOf('</$name', last);
        if (end < 0) end = html.length;
        skipUntil = end;
        last = end;
      }
    }
    if (last < html.length) addText(html.substring(last));
    return root;
  }

  static List<_HtmlNode> _find(
      _HtmlNode node, bool Function(_HtmlNode) test) {
    final out = <_HtmlNode>[];
    final stack = <_HtmlNode>[];
    for (var i = node.children.length - 1; i >= 0; i--) {
      stack.add(node.children[i]);
    }
    while (stack.isNotEmpty) {
      final current = stack.removeLast();
      if (current.tag != '#text' && test(current)) out.add(current);
      for (var i = current.children.length - 1; i >= 0; i--) {
        stack.add(current.children[i]);
      }
    }
    return out;
  }

  static String _textOf(_HtmlNode node) {
    final buffer = StringBuffer();
    final stack = <_HtmlNode>[node];
    while (stack.isNotEmpty) {
      final current = stack.removeLast();
      if (current.tag == '#text') {
        buffer.write(current.text);
        continue;
      }
      for (var i = current.children.length - 1; i >= 0; i--) {
        stack.add(current.children[i]);
      }
    }
    return buffer.toString();
  }

  static bool _hasClass(_HtmlNode node, String name) {
    final classes =
        ' ${(node.attrs['class'] ?? '').replaceAll(RegExp(r'\s+'), ' ')} ';
    return classes.contains(' $name ');
  }

  // ---- matching ----

  static String _normalize(String value) => value
      .toLowerCase()
      .replaceAll(RegExp(r'[^\w\s]'), ' ')
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim();

  static Set<String> _wordSet(String text) =>
      text.split(' ').where((word) => word.isNotEmpty).toSet();

  static double _similarity(String a, String b) {
    final x = _normalize(a);
    final y = _normalize(b);
    if (x.isEmpty || y.isEmpty) return 0.0;
    if (x == y) return 1.0;
    if (x.contains(y) || y.contains(x)) return 0.85;
    final wx = _wordSet(x);
    final wy = _wordSet(y);
    var hit = 0;
    var union = 0;
    for (final word in wx) {
      union++;
      if (wy.contains(word)) hit++;
    }
    for (final word in wy) {
      if (!wx.contains(word)) union++;
    }
    return union != 0 ? hit / union : 0.0;
  }

  static bool _isFullHd(List<Object?> values) {
    final text = values
        .map(es)
        .where((value) => value.isNotEmpty)
        .join(' ');
    if (text.isEmpty) return true;
    final match =
        RegExp(r'(\d{3,4})\s*p', caseSensitive: false).firstMatch(text);
    if (match != null) return match.group(1) == '1080';
    return !RegExp(r'4k|uhd|2160', caseSensitive: false).hasMatch(text);
  }

  // ---- base64 / utf8 ----

  static String _decodeBase64(String input) {
    const alphabet =
        'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/';
    final out = StringBuffer();
    var buffer = 0;
    var bits = 0;
    for (var i = 0; i < input.length; i++) {
      final index = alphabet.indexOf(input[i]);
      if (index < 0) continue;
      buffer = (buffer << 6) | index;
      bits += 6;
      if (bits >= 8) {
        bits -= 8;
        out.writeCharCode((buffer >> bits) & 255);
        buffer &= (1 << bits) - 1;
      }
    }
    return out.toString();
  }

  static String _decodeUtf8(String binary) {
    final out = StringBuffer();
    var i = 0;
    while (i < binary.length) {
      final first = binary.codeUnitAt(i++);
      final extra = first >= 194 && first <= 223
          ? 1
          : first >= 224 && first <= 239
              ? 2
              : first >= 240 && first <= 244
                  ? 3
                  : 0;
      if (first < 128) {
        out.writeCharCode(first);
        continue;
      }
      if (extra == 0) {
        out.writeCharCode(0xFFFD);
        continue;
      }
      var point = first & (63 >> extra);
      var valid = true;
      for (var k = 0; k < extra; k++) {
        final next =
            i + k < binary.length ? binary.codeUnitAt(i + k) : -1;
        if (next < 0 || (next & 192) != 128) {
          valid = false;
          break;
        }
        point = (point << 6) | (next & 63);
      }
      final floor = extra == 1
          ? 128
          : extra == 2
              ? 2048
              : 65536;
      if (!valid ||
          point < floor ||
          point > 1114111 ||
          (point >= 55296 && point <= 57343)) {
        out.writeCharCode(0xFFFD);
        continue;
      }
      i += extra;
      if (point >= 65536) {
        point -= 65536;
        out.writeCharCode(55296 + (point >> 10));
        out.writeCharCode(56320 + (point & 1023));
      } else {
        out.writeCharCode(point);
      }
    }
    return out.toString();
  }

  static String _languageOf(String key) {
    if (key == 'hin') return 'Hindi';
    if (key == 'tam') return 'Tamil';
    if (key == 'tel') return 'Telugu';
    if (key == 'eng') return 'English';
    if (key == 'jpn') return 'Japanese';
    return key.toUpperCase();
  }

  // ---- site search ----

  Future<List<String>> _searchSite(
      Map<String, dynamic> info, bool isSeries) async {
    final html =
        await _getText('$_baseUrl/?s=${Uri.encodeComponent(es(info['title']))}');
    if (html.isEmpty) return const <String>[];
    final root = _parseHtml(html);
    final want = isSeries ? '/series/' : '/movies/';
    final seen = <String>{};
    final found = <Map<String, dynamic>>[];

    void add(String? href, String title) {
      if (href == null || href.isEmpty || !href.contains(want)) return;
      if (!seen.add(href)) return;
      final originalTitle = es(info['originalTitle']);
      final sim = math.max(
        _similarity(es(info['title']), title),
        originalTitle.isNotEmpty ? _similarity(originalTitle, title) : 0.0,
      );
      found.add(<String, dynamic>{
        'href': href,
        'sim': sim,
        'order': found.length,
      });
    }

    final blocks = _find(
      root,
      (node) =>
          node.tag == 'article' ||
          _hasClass(node, 'result-item') ||
          (node.tag == 'div' && _hasClass(node, 'item')) ||
          _hasClass(node, 'search-post'),
    );
    for (final block in blocks) {
      final anchors = _find(block, (node) => node.tag == 'a');
      final anchor = anchors.isNotEmpty ? anchors[0] : null;
      final heads = _find(
        block,
        (node) =>
            _hasClass(node, 'title') ||
            node.tag == 'h2' ||
            node.tag == 'h3' ||
            _hasClass(node, 'entry-title'),
      );
      final headText = StringBuffer();
      for (final head in heads) {
        headText.write(_textOf(head));
      }
      var title = headText.toString().trim();
      if (title.isEmpty && anchor != null) title = anchor.attrs['title'] ?? '';
      if (title.isEmpty && anchor != null) title = _textOf(anchor).trim();
      add(anchor?.attrs['href'], title);
    }

    if (found.isEmpty) {
      for (final anchor in _find(
          root, (node) => node.tag == 'a' && node.attrs['href'] != null)) {
        final href = anchor.attrs['href'] ?? '';
        final match = RegExp(r'^https?://[^/]+/(?:series|movies)/([^/]+)/')
            .firstMatch(href);
        if (match == null || match.group(1) == 'page') continue;
        var title = anchor.attrs['title'] ?? '';
        if (title.isEmpty) title = _textOf(anchor).trim();
        if (title.isEmpty) title = (match.group(1) ?? '').replaceAll('-', ' ');
        add(href, title);
      }
    }

    final good =
        found.where((candidate) => (candidate['sim'] as double) >= 0.5).toList();
    final pool = good.isNotEmpty ? good : found;
    pool.sort((a, b) {
      final bySim =
          (b['sim'] as double).compareTo(a['sim'] as double);
      return bySim != 0 ? bySim : (a['order'] as int) - (b['order'] as int);
    });
    return <String>[for (final candidate in pool.take(2)) es(candidate['href'])];
  }

  // ---- episode resolution ----

  static String? _findEpisodeUrl(_HtmlNode root, int season, int episode) {
    final links = <Map<String, String>>[
      for (final anchor in _find(
          root,
          (node) =>
              node.tag == 'a' &&
              node.attrs['href'] != null &&
              node.attrs['href']!.contains('/episode/')))
        <String, String>{
          'href': anchor.attrs['href'] ?? '',
          'text': _textOf(anchor).trim(),
        }
    ];
    final patterns = <RegExp>[
      RegExp('(^|[^0-9])${season}x0?${episode}(?![0-9])',
          caseSensitive: false),
      RegExp('s0?${season}[-_ ]?e0?${episode}(?![0-9])',
          caseSensitive: false),
      RegExp('season[-_\\s]*${season}[-_\\s]*episode[-_\\s]*${episode}(?![0-9])',
          caseSensitive: false),
    ];
    for (final pattern in patterns) {
      for (final link in links) {
        if (pattern.hasMatch(es(link['href'])) ||
            pattern.hasMatch(es(link['text']))) {
          return link['href'];
        }
      }
    }
    return null;
  }

  static String _postIdOf(_HtmlNode root) {
    final body = _find(root, (node) => node.tag == 'body');
    final match = RegExp(r'postid-(\d+)').firstMatch(
        body.isNotEmpty ? (body[0].attrs['class'] ?? '') : '');
    if (match != null && (match.group(1) ?? '').isNotEmpty) {
      return match.group(1)!;
    }
    final holder = _find(
        root, (node) => node.attrs.containsKey('data-post'));
    return holder.isNotEmpty ? holder[0].attrs['data-post'] ?? '' : '';
  }

  Future<String?> _resolveEpisode(String seriesUrl, int season, int episode) async {
    final html = await _getText(seriesUrl);
    if (html.isEmpty) return null;
    final root = _parseHtml(html);
    final direct = _findEpisodeUrl(root, season, episode);
    if (direct != null) return direct;
    final postId = _postIdOf(root);
    if (postId.isEmpty) return null;
    final ajaxUrl =
        '$_baseUrl/wp-admin/admin-ajax.php?action=action_select_season&season=$season&post=$postId';
    final ajax = await _getText(ajaxUrl, <String, String>{'Referer': seriesUrl});
    if (ajax.isEmpty) return null;
    return _findEpisodeUrl(_parseHtml(ajax), season, episode);
  }

  Future<String?> _findEpisodePage(
      List<String> candidates, int season, int episode) async {
    Future<String?> one(String url) async {
      try {
        final found = await _resolveEpisode(url, season, episode);
        if (found != null || season == 1) return found;
        return await _resolveEpisode(url, 1, episode);
      } catch (_) {
        return null;
      }
    }

    final replies = await eRunAll<String>(
        candidates, (raw) => one(es(raw)));
    for (final reply in replies) {
      if (reply != null) return reply;
    }
    return null;
  }

  Future<String?> _resolvePage(
      Map<String, dynamic> query, List<String> candidates) async {
    if (query['isSeries'] != true) {
      return candidates.isNotEmpty ? candidates[0] : null;
    }
    return _findEpisodePage(
        candidates, eInt(query['season']), eInt(query['episode']));
  }

  // ---- sources ----

  static String _cookieOf(Map<String, dynamic>? response) {
    if (response == null) return '';
    return _headerOf(response, 'set-cookie')
        .split(RegExp(r',(?=[^;]+=[^;]+)'))
        .map((cookie) => cookie.trim().split(';')[0])
        .where((cookie) => cookie.isNotEmpty)
        .join('; ');
  }

  Future<Map<String, dynamic>?> _extractZephyrix(
      String playerUrl, String referer) async {
    final match = RegExp(r'^(https?://[^/]+)/video/([a-f0-9]+)',
            caseSensitive: false)
        .firstMatch(playerUrl);
    if (match == null) return null;
    final origin = match.group(1)!;
    final hash = match.group(2)!;
    try {
      final page = await _request(playerUrl,
          headers: _merge(_headers, <String, String>{'Referer': referer}));
      final cookie = _cookieOf(page);
      final cookieHeader = cookie.isNotEmpty
          ? <String, String>{'Cookie': cookie}
          : <String, String>{};
      final headers = _merge(
        _merge(_headers, <String, String>{
          'Content-Type': 'application/x-www-form-urlencoded',
          'Referer': playerUrl,
          'Origin': origin,
          'X-Requested-With': 'XMLHttpRequest',
        }),
        cookieHeader,
      );
      final response = await _request(
        '$origin/player/index.php?data=$hash&do=getVideo',
        method: 'POST',
        headers: headers,
        body: 'hash=$hash&r=${Uri.encodeComponent('$_baseUrl/')}',
      );
      if (response == null || !_isOk(response)) return null;
      dynamic data;
      try {
        data = jsonDecode(es(response['body']));
      } catch (_) {
        return null;
      }
      if (data == null) return null;
      final map = eMap(data);
      dynamic chosen;
      for (final field in <String>[
        'securedLink',
        'videoSource',
        'source',
        'file'
      ]) {
        if (eTruthy(map[field])) {
          chosen = map[field];
          break;
        }
      }
      if (chosen is! String || chosen.isEmpty) return null;
      final url = chosen;
      final hashMatch = RegExp(r'/cdn/hls/([a-f0-9]+)/').firstMatch(url);
      final contentHash = hashMatch != null ? hashMatch.group(1)! : hash;
      return <String, dynamic>{
        'url': url,
        'headers': <String, String>{
          'Referer': '$origin/',
          'Origin': origin,
          'User-Agent': _userAgent,
          ...cookieHeader,
        },
        'subtitles': <Map<String, String>>[
          <String, String>{
            'url':
                '$origin/cdn/down/$contentHash/Subtitle/subtitle_eng.srt',
            'language': 'en',
            'name': 'English',
          }
        ],
      };
    } catch (_) {
      return null;
    }
  }

  Future<List<dynamic>> _decodeAbyss(String url) async {
    final cleanUrl =
        url.replaceFirst('https://short.icu', 'https://player.abyssplayer.com');
    final reqHeaders = <String, String>{
      'Referer': 'https://playhydrax.com/',
      'User-Agent': _userAgent,
      'Origin': 'https://playhydrax.com',
    };
    final html = await _getText(cleanUrl, reqHeaders);
    final match = RegExp(r'const\s+datas\s*=\s*"([^"]*)"').firstMatch(html);
    if (match == null || (match.group(1) ?? '').isEmpty) {
      return const <dynamic>[];
    }
    final data = await _fetchJson(
      'https://enc-dec.app/api/dec-abyss',
      method: 'POST',
      headers: _merge(
          _merge(_headers, reqHeaders),
          const <String, String>{'Content-Type': 'application/json'}),
      body: jsonEncode(<String, dynamic>{'text': match.group(1)}),
    );
    final sources = eMap(eMap(data)['result'])['sources'];
    return sources is List ? sources : const <dynamic>[];
  }

  Future<List<Map<String, dynamic>>> _readDubPlayer(
      String iframeUrl, String referer) async {
    try {
      final text =
          await _getText(iframeUrl, <String, String>{'Referer': referer});
      final match =
          RegExp(r'var\s+CONFIG\s*=\s*({[\s\S]*?});').firstMatch(text);
      if (match == null) return const <Map<String, dynamic>>[];
      final config = eMap(jsonDecode(match.group(1)!));
      final prefix = eTruthy(config['prefix'])
          ? es(config['prefix'])
          : 'https://player.abyssplayer.com/';
      final ready = eMap(config['ready']);
      final out = <Map<String, dynamic>>[];
      for (final key in ready.keys) {
        if (eTruthy(ready[key])) {
          out.add(<String, dynamic>{
            'type': 'abyss',
            'url': '$prefix${es(ready[key])}',
            'lang': _languageOf(key),
          });
        }
      }
      return out;
    } catch (_) {
      return const <Map<String, dynamic>>[];
    }
  }

  Future<List<Map<String, dynamic>>> _collectSources(String pageUrl) async {
    final html = await _getText(pageUrl);
    if (html.isEmpty) return const <Map<String, dynamic>>[];
    final root = _parseHtml(html);
    var sources = <Map<String, dynamic>>[];
    final dubUrls = <String>[];
    var hasZephyrix = false;

    for (final element in _find(root, (node) => node.tag == 'iframe')) {
      var src = element.attrs['src'] ?? element.attrs['data-src'] ?? '';
      if (src.isEmpty) continue;
      if (src.startsWith('//')) {
        src = 'https:$src';
      } else if (src.startsWith('/')) {
        src = '$_baseUrl$src';
      }
      if (src.contains('dub-player')) {
        dubUrls.add(src);
      } else if (RegExp(r'play\.(?:zephyrix|zephyrflick)\.',
              caseSensitive: false)
          .hasMatch(src)) {
        hasZephyrix = true;
        sources.add(<String, dynamic>{
          'type': 'zephyrix',
          'url': src,
          'lang': 'Multi-Dub',
        });
      }
    }

    if (!hasZephyrix) {
      final loose = RegExp(
              r'''https?://play\.(?:zephyrflick|zephyrix)\.[^/\s"']+/video/[a-f0-9]+''',
              caseSensitive: false)
          .firstMatch(html);
      if (loose != null) {
        sources.add(<String, dynamic>{
          'type': 'zephyrix',
          'url': loose.group(0),
          'lang': 'Multi-Dub',
        });
      }
    }

    final player = RegExp(r'player1\.php\?data=([a-zA-Z0-9+=/]+)').firstMatch(html);
    List<dynamic>? listed;
    if (player != null) {
      try {
        final decoded = jsonDecode(_decodeUtf8(_decodeBase64(player.group(1)!)));
        listed = decoded is List ? decoded : null;
      } catch (_) {
        listed = null;
      }
    }
    if (listed != null) {
      for (final item in listed) {
        final map = eMap(item);
        final link = es(map['link']);
        if (link.isEmpty) continue;
        final abyss =
            link.contains('short.icu') || link.contains('abyssplayer');
        sources.add(<String, dynamic>{
          'type': abyss ? 'abyss' : 'direct',
          'url': link,
          'lang': eTruthy(map['language']) ? es(map['language']) : 'English',
        });
      }
    }

    final dubs = await eRunAll<List<Map<String, dynamic>>>(
        dubUrls, (raw) => _readDubPlayer(es(raw), pageUrl));
    for (final group in dubs) {
      if (group != null) sources = <Map<String, dynamic>>[...sources, ...group];
    }
    return sources;
  }

  static EStream _makeStream(String lang, String url,
      Map<String, String> headers, List<ESubtitle> subtitles) {
    return EStream(
      url: url,
      label: 'AnimeWorld \u2022 $lang',
      quality: '1080p',
      headers: headers,
      subtitles: subtitles,
    );
  }

  Future<List<EStream>> _buildStreams(
      Map<String, dynamic> source, String pageUrl) async {
    final lang = es(source['lang']);
    if (source['type'] == 'zephyrix') {
      final zephyrix =
          await _extractZephyrix(es(source['url']), pageUrl);
      if (zephyrix == null) return const <EStream>[];
      final subtitles = <ESubtitle>[
        for (final raw in eList(zephyrix['subtitles']))
          ESubtitle(
            url: es(eMap(raw)['url']),
            label: es(eMap(raw)['name']),
            language: es(eMap(raw)['language']),
          )
      ];
      return <EStream>[
        _makeStream(lang, es(zephyrix['url']),
            _stringMap(zephyrix['headers']), subtitles)
      ];
    }

    if (source['type'] == 'abyss') {
      final decoded = await _decodeAbyss(es(source['url']));
      final out = <EStream>[];
      for (final raw in decoded) {
        final item = eMap(raw);
        final url = es(item['url']);
        if (url.isEmpty ||
            !_isFullHd(<Object?>[
              item['label'],
              item['type'],
              item['quality'],
              item['res'],
            ])) {
          continue;
        }
        out.add(_makeStream(lang, url, <String, String>{
          'Referer': 'https://playhydrax.com/',
          'User-Agent': _userAgent,
        }, const <ESubtitle>[]));
      }
      return out;
    }

    return <EStream>[
      _makeStream(lang, es(source['url']), <String, String>{
        'Referer': '$_baseUrl/',
        'User-Agent': _userAgent,
      }, const <ESubtitle>[])
    ];
  }

  static Map<String, String> _stringMap(Object? raw) {
    final out = <String, String>{};
    if (raw is Map) {
      for (final entry in raw.entries) {
        out[es(entry.key)] = es(entry.value);
      }
    }
    return out;
  }

  static List<EStream> _gather(List<List<EStream>?> groups) {
    final seen = <String>{};
    final out = <EStream>[];
    for (final group in groups) {
      if (group == null) continue;
      for (final stream in group) {
        if (stream.url.isEmpty || !seen.add(stream.url)) continue;
        out.add(stream);
      }
    }
    return out;
  }

  Future<List<EStream>> _streamsFor(String pageUrl) async {
    final sources = await _collectSources(pageUrl);
    if (sources.isEmpty) return const <EStream>[];
    final replies = await eRunAll<List<EStream>>(
        sources, (raw) => _buildStreams(eMap(raw), pageUrl));
    return _gather(replies);
  }
}
