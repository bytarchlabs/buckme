// HDHub4u, ported from the Eclipsia CloudStream source `qyrvaen.js`.
//
// Finds the matching HDHub4u post by TMDB title (or by IMDB id for movies),
// reads the post page for download links, follows them through hubdrive /
// hubcloud / hblinks and turns the hubcloud file buttons into streams with
// enriched labels (source, HDR, codec, audio, languages).

import 'dart:convert';

import 'eclipsia_framework.dart';

class QyrvaenSource extends ESiteSource {
  @override
  String get id => 'qyrvaen';

  @override
  String get name => 'Qyrvaen.';

  @override
  String get siteUrl => 'https://new17.hdhub4u.cl';

  @override
  Future<List<EStream>> streams(EQuery query) =>
      guard(() => _QyrvaenRun(query).run());
}

const String _provider = 'HdHub4u';
const String _defaultBase = 'https://new17.hdhub4u.cl';
const String _cnfgUrl = 'https://cdn.eclipsia.dpdns.org/config.json';
const String _srchUrl = 'https://search.pingora.fyi';
const String _hbcBase = 'https://hubcloud.ist';
const String _userAgent =
    'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 '
    '(KHTML, like Gecko) Chrome/157.0.0.0 Safari/537.36';

const Map<String, String> _headers = <String, String>{
  'User-Agent': _userAgent,
};

/// One run of the provider: the base url is re-resolved per call, so the
/// mutable state lives here instead of on the source.
class _QyrvaenRun {
  _QyrvaenRun(this.query)
      : mediaType = _normalizeMediaType(query.mediaType),
        base = _defaultBase;

  final EQuery query;
  final String mediaType;
  String base;
  int? _runtimeMinutes;

  static String _normalizeMediaType(String raw) {
    var mediaType = raw.toLowerCase().trim();
    if (mediaType == 'series' || mediaType == 'show' || mediaType == 'other') {
      mediaType = 'tv';
    }
    return mediaType;
  }

  int get _season => query.season;
  int get _episode => query.episode;

  bool get _validQuery {
    if (!RegExp(r'^\d+$').hasMatch(query.tmdbId)) return false;
    if (mediaType != 'movie' && mediaType != 'tv') return false;
    if (mediaType == 'tv' && (_season <= 0 || _episode <= 0)) return false;
    return true;
  }

  Future<List<EStream>> run() async {
    if (!_validQuery) return const <EStream>[];
    final pair = await eRunAll<dynamic>(<String>['base', 'tmdb'], (kind) async {
      if (kind == 'base') return await _fetchBaseUrl();
      return await _fetchTmdbInfo();
    });
    final newBase = pair.isNotEmpty ? pair[0] : null;
    if (newBase is String && newBase.isNotEmpty) base = newBase;

    final mediaInfo = eMap(pair.length > 1 ? pair[1] : null);
    final title = es(mediaInfo['title']).isNotEmpty
        ? es(mediaInfo['title'])
        : es(mediaInfo['name']);
    if (title.isEmpty) return const <EStream>[];

    _runtimeMinutes = _runtimeOf(mediaInfo);

    final external = eMap(mediaInfo['external_ids']);
    var imdbId = es(external['imdb_id']);
    if (imdbId.isEmpty) imdbId = es(mediaInfo['imdb_id']);
    final releaseDate = mediaType == 'tv'
        ? es(mediaInfo['first_air_date'])
        : es(mediaInfo['release_date']);
    final year =
        releaseDate.isEmpty ? 0 : eInt(eSlice(releaseDate, 0, 4));

    final match = await _findMatch(title, year, imdbId);
    if (match == null) return const <EStream>[];
    return _streamsFromMatch(match, title);
  }

  int? _runtimeOf(Map<String, dynamic> mediaInfo) {
    if (mediaType == 'tv') {
      final runTimes = eList(mediaInfo['episode_run_time']);
      final first = runTimes.isNotEmpty ? eInt(runTimes[0]) : 0;
      final last = eInt(eMap(mediaInfo['last_episode_to_air'])['runtime']);
      final value = first != 0 ? first : last;
      return value != 0 ? value : null;
    }
    final value = eInt(mediaInfo['runtime']);
    return value != 0 ? value : null;
  }

  // ---- base url discovery ----

  Future<String?> _fetchBaseUrl() async {
    final text = await eFetch(_cnfgUrl, headers: <String, String>{
      'User-Agent': _userAgent,
      'Accept': 'application/json',
    });
    if (text.isEmpty) return null;
    dynamic data;
    try {
      data = jsonDecode(text);
    } catch (_) {
      return null;
    }
    if (data is! Map) return null;
    final map = eMap(data);
    for (final key in map.keys) {
      final normalized = key.toLowerCase().replaceAll(RegExp(r'[^a-z0-9]+'), '');
      if (!normalized.contains('hdhub4u')) continue;
      final picked = _pickBaseUrl(map[key]);
      if (picked != null) return picked;
    }
    return null;
  }

  static String? _pickBaseUrl(dynamic value) {
    dynamic candidate = value;
    if (candidate is Map) {
      final map = eMap(candidate);
      if (eTruthy(map['base_url'])) {
        candidate = map['base_url'];
      } else if (eTruthy(map['baseUrl'])) {
        candidate = map['baseUrl'];
      } else {
        candidate = map['url'];
      }
    }
    if (candidate is! String) return null;
    if (!RegExp(r'^https?://[^/\s]+', caseSensitive: false)
        .hasMatch(candidate)) {
      return null;
    }
    return candidate.replaceAll(RegExp(r'/+$'), '');
  }

  Future<Map<String, dynamic>?> _fetchTmdbInfo() async {
    final endpoint = mediaType == 'tv' ? 'tv' : 'movie';
    final data = await eTmdb('/$endpoint/${query.tmdbId}',
        <String, String>{'append_to_response': 'external_ids'});
    return data.isEmpty ? null : data;
  }

  // ---- matching a post ----

  Future<_Match?> _findMatch(String title, int year, String imdbId) async {
    final jobs = <Future<_Match?> Function()>[
      () async => imdbId.isNotEmpty && mediaType == 'movie'
          ? await _fetchPostByImdbId(imdbId)
          : null,
      () => _searchPost(title, year),
    ];
    final found = await eRunAll<_Match>(
        jobs, (job) => (job as Future<_Match?> Function())());
    return found[0] ?? found[1];
  }

  Future<_Match?> _fetchPostByImdbId(String imdbId) async {
    final data = await eFetchJson(
        '$base/wp-json/wp/v2/posts?search=${Uri.encodeComponent(imdbId)}',
        headers: _headers);
    if (data is! List) return null;
    final posts = data;
    if (posts.isEmpty) return null;
    final post = eMap(posts[0]);
    final link = es(post['link']);
    if (link.isEmpty) return null;
    return _Match(es(eMap(post['title'])['rendered']), link);
  }

  Future<_Match?> _searchPost(String title, int year) async {
    final url = '$_srchUrl/collections/post/documents/search'
        '?q=${Uri.encodeComponent(title)}'
        '&query_by=post_title,category&query_by_weights=4,2'
        '&sort_by=sort_by_date:desc&limit=15&highlight_fields=none'
        '&use_cache=true&page=1';
    final headers = <String, String>{
      ..._headers,
      'Accept': 'application/json, text/plain, */*',
      'Referer': '$base/',
      'Origin': base,
    };
    try {
      final searchJson = await eFetchJson(url, headers: headers);
      final hits = eList(eMap(searchJson)['hits']);
      if (hits.isEmpty) return null;
      final results = <_Match>[];
      for (final hit in hits) {
        final document = eMap(eMap(hit)['document']);
        results.add(_Match(es(document['post_title']),
            es(document['permalink'])));
      }
      return _selectBestMatch(title, year, results) ?? results[0];
    } catch (_) {
      return null;
    }
  }

  _Match? _selectBestMatch(
      String expectedTitle, int expectedYear, List<_Match> candidates) {
    _Match? best;
    var bestScore = 0.0;
    for (final candidate in candidates) {
      final yearMatch =
          RegExp(r'\b(19|20)\d{2}\b').firstMatch(candidate.title);
      final candidateYear =
          yearMatch == null ? 0 : eInt(yearMatch.group(0));
      var score = _computeTitleScore(
          expectedTitle, candidate.title, expectedYear, candidateYear);
      if (mediaType == 'tv' && _season != 0) {
        final seasonMatch = RegExp(r'(?:season\s*|s)0?(\d+)',
                caseSensitive: false)
            .firstMatch(candidate.title);
        if (seasonMatch != null && eInt(seasonMatch.group(1)) == _season) {
          score += 0.5;
        } else if (seasonMatch != null) {
          score -= 0.75;
        }
      }
      if (best == null || score > bestScore) {
        best = candidate;
        bestScore = score;
      }
    }
    return best != null && bestScore >= 0.6 ? best : null;
  }

  static double _computeTitleScore(
      String expected, String candidate, int expectedYear, int candidateYear) {
    final expectedTokens = _normalizeTitle(expected)
        .split(' ')
        .where((token) => token.isNotEmpty)
        .toList();
    final candidateTokens = _normalizeTitle(candidate)
        .split(' ')
        .where((token) => token.isNotEmpty)
        .toList();
    if (expectedTokens.isEmpty || candidateTokens.isEmpty) return 0;

    final candidateSet = candidateTokens.toSet();
    final hits =
        expectedTokens.where(candidateSet.contains).length;
    var score = hits / expectedTokens.length;

    if (expectedTokens.every(candidateSet.contains)) score += 0.25;
    if (expectedYear != 0 && candidateYear == expectedYear) {
      score += 0.25;
    } else if (expectedYear != 0 &&
        candidateYear != 0 &&
        (candidateYear - expectedYear).abs() > 1) {
      score -= 0.5;
    }
    return score;
  }

  static String _normalizeTitle(String value) => value
      .toLowerCase()
      .replaceAll(RegExp(r'\b(the|a|an)\b'), ' ')
      .replaceAll(RegExp(r'[^a-z0-9]+'), ' ')
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim();

  // ---- post page and link collection ----

  Future<List<EStream>> _streamsFromMatch(_Match match, String title) async {
    final pageHtml = await eFetch(_pageUrlOf(match), headers: _headers);
    if (pageHtml.isEmpty) return const <EStream>[];
    final links = _collectLinks(pageHtml);
    if (links.isEmpty) return const <EStream>[];
    final displayTitle =
        mediaType == 'tv' ? 'S${_season}E${_episode}' : title;
    final perLink = await eRunAll<List<_HubStream>>(
        links, (link) => _resolveAndDispatch(es(link), displayTitle));
    final streams = _flatten(perLink)
        .where((s) => s.url.isNotEmpty && _passesMinSizeCheck(s.bytes))
        .toList();
    return _applySettings(streams);
  }

  String _pageUrlOf(_Match match) {
    final matchPath = match.url.startsWith('http')
        ? match.url.replaceFirst(RegExp(r'^https?://[^/]+'), '')
        : match.url;
    return '$base${matchPath.startsWith('/') ? '' : '/'}$matchPath';
  }

  List<String> _collectLinks(String pageHtml) {
    final doc = _parseHtml(pageHtml);
    final raw = mediaType == 'tv' ? _episodeLinks(doc) : _movieLinks(doc);
    final seen = <String>{};
    final out = <String>[];
    for (final link in raw) {
      if (link.isEmpty || !seen.add(link)) continue;
      out.add(link);
    }
    return out;
  }

  List<String> _episodeLinks(_HtmlDoc doc) {
    final anchors = doc.all
        .where((el) => el.tag == 'a' && _inside(el, (p) => p.tag == 'h5'))
        .toList();
    final links = <String>[];
    final epPattern = RegExp('Episode\\s*0?$_episode\\b',
        caseSensitive: false);
    for (final anchor in anchors) {
      if (epPattern.hasMatch(_textOf(anchor)) &&
          es(anchor.attrs['href']).isNotEmpty) {
        links.add(es(anchor.attrs['href']));
      }
    }
    if (links.isNotEmpty) return links;

    for (final anchor in anchors) {
      final match = RegExp(r'Episode\s*0?(\d+)', caseSensitive: false)
          .firstMatch(_textOf(anchor));
      if (match != null &&
          eInt(match.group(1)) == _episode &&
          es(anchor.attrs['href']).isNotEmpty) {
        links.add(es(anchor.attrs['href']));
      }
    }
    if (links.isNotEmpty) return links;

    final epNumPattern =
        RegExp('^E0*$_episode\\b', caseSensitive: false);
    final headings = doc.all.where((el) => el.tag == 'h4').toList();
    for (final heading in headings) {
      if (!epNumPattern.hasMatch(_textOf(heading).trim())) continue;
      final inner = doc.all.where((el) =>
          el.tag == 'a' && _inside(el, (p) => identical(p, heading)));
      for (final link in inner) {
        if (es(link.attrs['href']).isNotEmpty) links.add(es(link.attrs['href']));
      }
    }
    return links;
  }

  List<String> _movieLinks(_HtmlDoc doc) {
    final links = <String>[];
    final labelled = doc.all
        .where((el) =>
            el.tag == 'a' && _inside(el, (p) => p.tag == 'h3' || p.tag == 'h4'))
        .toList();
    final wanted = RegExp(r'480|720|1080|2160|4K', caseSensitive: false);
    for (final el in labelled) {
      if (wanted.hasMatch(_textOf(el)) && es(el.attrs['href']).isNotEmpty) {
        links.add(es(el.attrs['href']));
      }
    }
    final streamAnchors = doc.all
        .where((el) =>
            el.tag == 'a' &&
            _inside(
                el,
                (p) =>
                    p.tag == 'div' &&
                    p.parent != null &&
                    _hasClass(p.parent!, 'page-body')))
        .toList();
    for (final el in streamAnchors) {
      if (RegExp(r'https?://.*?(hdstream4u|hubstream)\.',
              caseSensitive: false)
          .hasMatch(es(el.attrs['href']))) {
        links.add(es(el.attrs['href']));
      }
    }
    return links;
  }

  // ---- extractors ----

  Future<List<_HubStream>> _resolveAndDispatch(
      String link, String displayTitle) async {
    try {
      var finalLink = link;
      if (link.contains('?id=')) finalLink = await _resolveRedirectTarget(link);
      if (finalLink.isEmpty) return const <_HubStream>[];
      if (finalLink.toLowerCase().contains('hubdrive')) {
        return await _extractHubDrive(finalLink, displayTitle);
      }
      return await _dispatchExtractor(finalLink, displayTitle);
    } catch (_) {
      return const <_HubStream>[];
    }
  }

  Future<List<_HubStream>> _dispatchExtractor(
      String url, String displayTitle) async {
    if (url.isEmpty || !url.startsWith('http')) return const <_HubStream>[];
    final host = _originOf(url).toLowerCase();
    if (host.contains('hubdrive')) return _extractHubDrive(url, displayTitle);
    if (host.contains('hubcloud')) return _extractHubCloud(url, displayTitle);
    if (host.contains('hblinks')) return _extractHbLinks(url, displayTitle);
    return const <_HubStream>[];
  }

  Future<List<_HubStream>> _extractHubCloud(
      String url, String displayTitle) async {
    try {
      final currentUrl = url.contains('hubcloud.ink')
          ? url.replaceFirst('hubcloud.ink', _hostnameOf(_hbcBase))
          : url;
      final baseUrl = _originOf(currentUrl);
      if (baseUrl.isEmpty) return const <_HubStream>[];
      final href = await _hubCloudHref(currentUrl, baseUrl);
      if (href.trim().isEmpty) return const <_HubStream>[];
      final pageHtml = await eFetch(href, headers: _headers);
      if (pageHtml.isEmpty) return const <_HubStream>[];
      return _hubCloudStreams(_parseHtml(pageHtml), href, displayTitle);
    } catch (_) {
      return const <_HubStream>[];
    }
  }

  Future<String> _hubCloudHref(String currentUrl, String baseUrl) async {
    if (currentUrl.contains('hubcloud.php')) return currentUrl;
    final html = await eFetch(currentUrl, headers: _headers);
    if (html.isEmpty) return '';
    final found = _parseHtml(html)
        .all
        .where((el) => el.attrs['id'] == 'download')
        .toList();
    final raw = found.isEmpty ? '' : es(found[0].attrs['href']);
    if (raw.isEmpty) return '';
    if (raw.toLowerCase().startsWith('http')) return raw;
    return '${baseUrl.replaceAll(RegExp(r'/+$'), '')}/'
        '${raw.replaceAll(RegExp(r'^/+'), '')}';
  }

  List<_HubStream> _hubCloudStreams(
      _HtmlDoc doc, String href, String displayTitle) {
    final sizeEls = doc.all
        .where((el) => el.tag == 'i' && el.attrs['id'] == 'size')
        .toList();
    final headerEls = doc.all
        .where((el) => el.tag == 'div' && _hasClass(el, 'card-header'))
        .toList();
    final rawSize = sizeEls.isEmpty ? '' : _textOf(sizeEls[0]);
    final headerText = headerEls.isEmpty ? '' : _textOf(headerEls[0]);
    final quality = _resolutionLabel(_parseResolutionValue(headerText));
    final sizeBytes = _parseSizeToBytes(rawSize);
    final sizeText = _formatFileSize(sizeBytes);

    final buttons = doc.all
        .where((el) => el.tag == 'a' && _hasClass(el, 'btn'))
        .toList();
    final out = <_HubStream>[];
    for (final button in buttons) {
      final link = es(button.attrs['href']);
      final label = _textOf(button).toLowerCase();
      if (link.isEmpty) continue;
      if (!label.contains('fsl server') &&
          !label.contains('fslv2') &&
          !label.contains('s3 server') &&
          !label.contains('mega server') &&
          !label.contains('download file')) {
        continue;
      }
      final meta = _composeStreamMeta(
          displayTitle, quality, headerText, 'FSL', sizeText, sizeBytes);
      out.add(_HubStream(
        url: link,
        title: meta.title,
        quality: meta.quality,
        bytes: sizeBytes,
        resolution: quality,
        headers: <String, String>{
          'Referer': href,
          'User-Agent': _userAgent,
        },
      ));
    }
    return out;
  }

  Future<List<_HubStream>> _extractHubDrive(
      String url, String displayTitle) async {
    try {
      final html = await eFetch(url, headers: _headers);
      if (html.isEmpty) return const <_HubStream>[];
      final buttons = _parseHtml(html).all.where((el) {
        return _hasClass(el, 'btn') &&
            _hasClass(el, 'btn-primary') &&
            _hasClass(el, 'btn-user') &&
            _hasClass(el, 'btn-success1') &&
            _hasClass(el, 'm-1');
      }).toList();
      final href = buttons.isEmpty ? '' : es(buttons[0].attrs['href']);
      if (href.isEmpty || !href.toLowerCase().contains('hubcloud')) {
        return const <_HubStream>[];
      }
      return await _extractHubCloud(href, displayTitle);
    } catch (_) {
      return const <_HubStream>[];
    }
  }

  Future<List<_HubStream>> _extractHbLinks(
      String url, String displayTitle) async {
    try {
      final html = await eFetch(url, headers: _headers);
      if (html.isEmpty) return const <_HubStream>[];
      final doc = _parseHtml(html);
      bool test(_HtmlNode p) {
        if (p.tag == 'h3' || p.tag == 'h5') return true;
        return p.tag == 'p' &&
            _inside(p, (d) => d.tag == 'div' && _hasClass(d, 'entry-content'));
      }

      final anchors = doc.all
          .where((el) => el.tag == 'a' && _inside(el, test))
          .toList();
      final replies = await eRunAll<List<_HubStream>>(anchors, (raw) async {
        final el = raw as _HtmlNode;
        final href = es(el.attrs['href']);
        if (href.isEmpty) return const <_HubStream>[];
        final lower = href.toLowerCase();
        if (lower.contains('hubdrive')) {
          return _extractHubDrive(href, displayTitle);
        }
        if (lower.contains('hubcloud')) {
          return _extractHubCloud(href, displayTitle);
        }
        return const <_HubStream>[];
      });
      return _flatten(replies);
    } catch (_) {
      return const <_HubStream>[];
    }
  }

  Future<String> _resolveRedirectTarget(String url) async {
    final html = await eFetch(url, headers: _headers);
    if (html.isEmpty) return url;
    final info = _parseRedirect(html);
    if (info == null) return url;
    if (info.wpHttp.isEmpty || info.data.isEmpty) {
      return info.encodedUrl.isNotEmpty ? info.encodedUrl : url;
    }
    final follow = eFetch('${info.wpHttp}?re=${info.data}');
    if (info.encodedUrl.isNotEmpty) return info.encodedUrl;
    final text = await follow;
    if (text.isEmpty) return url;
    return _bodyText(text);
  }

  _RedirectInfo? _parseRedirect(String html) {
    try {
      final regex = RegExp(
          r"s\('o','([A-Za-z0-9+/=]+)'|ck\('_wp_http_\d+','([^']+)'");
      final combined = StringBuffer();
      for (final match in regex.allMatches(html)) {
        combined.write(match.group(1) ?? match.group(2) ?? '');
      }
      final first = _decodeBase64Strict(combined.toString());
      if (first == null) return null;
      final second = _decodeBase64Strict(first);
      if (second == null) return null;
      final third = _decodeBase64Strict(_rot13(second));
      if (third == null) return null;
      final payload = jsonDecode(third);
      if (payload is! Map) return null;
      final map = eMap(payload);
      final encoded = _decodeBase64Strict(es(map['o']));
      final wpHttp = es(map['blog_url']).isNotEmpty
          ? es(map['blog_url'])
          : es(map['l']);
      return _RedirectInfo(
          (encoded ?? '').trim(), es(map['data']).trim(), wpHttp.trim());
    } catch (_) {
      return null;
    }
  }

  static String _bodyText(String text) {
    final doc = _parseHtml(text);
    final bodies = doc.all.where((el) => el.tag == 'body').toList();
    if (bodies.isNotEmpty) return _textOf(bodies[0]).trim();
    final out = StringBuffer();
    for (final part in doc.root.parts) {
      if (part is String) {
        out.write(part);
      } else if ((part as _HtmlNode).tag != 'head') {
        out.write(_textOf(part));
      }
    }
    return out.toString().trim();
  }

  // ---- metadata enrichment ----

  _Meta _composeStreamMeta(String displayTitle, String qualityText,
      String headerText, String serverLabel, String sizeText, int sizeBytes) {
    final src = '$headerText $displayTitle'.toLowerCase();
    return _enrichMetadata(src, qualityText, serverLabel, sizeText, sizeBytes);
  }

  _Meta _enrichMetadata(String src, String qualityText, String serverLabel,
      String sizeText, int sizeBytes) {
    const bullet = ' \u2022 ';
    const r51 = r'5[.\s]?1';
    const r71 = r'7[.\s]?1';
    final audioTable = <List<Object>>[
      <Object>[
        RegExp('ddp.?$r51.*truehd.*$r71|truehd.*$r71.*ddp.?$r51',
            caseSensitive: false),
        'DDP 5.1 + TrueHD 7.1'
      ],
      <Object>[
        RegExp('ddp.?$r51.*ddp.?$r71|ddp.?$r71.*ddp.?$r51',
            caseSensitive: false),
        'DDP 5.1 + DDP 7.1'
      ],
      <Object>[
        RegExp('ddp.?$r51.*aac.?$r71|aac.?$r71.*ddp.?$r51',
            caseSensitive: false),
        'DDP 5.1 + AAC 7.1'
      ],
      <Object>[RegExp('ddp.?$r51', caseSensitive: false), 'DDP 5.1'],
      <Object>[RegExp('truehd', caseSensitive: false), 'TrueHD 7.1'],
      <Object>[
        RegExp('aac.*$r71|$r71.*aac', caseSensitive: false),
        'AAC 7.1'
      ],
      <Object>[RegExp('aac', caseSensitive: false), 'AAC 5.1'],
    ];
    final langPatterns = <List<String>>[
      <String>[r'\b(?:english|eng)\b', 'English'],
      <String>[r'\bhindi\b', 'Hindi'],
      <String>[r'\btamil\b', 'Tamil'],
      <String>[r'\btelugu\b', 'Telugu'],
      <String>[r'\bmalayalam\b', 'Malayalam'],
      <String>[r'\bkannada\b', 'Kannada'],
      <String>[r'\b(?:bengali|bangla)\b', 'Bengali'],
      <String>[r'\bpunjabi\b', 'Punjabi'],
      <String>[r'\bmarathi\b', 'Marathi'],
    ];

    final langParts = <String>[];
    for (final pattern in langPatterns) {
      if (RegExp(pattern[0], caseSensitive: false).hasMatch(src)) {
        langParts.add(pattern[1]);
      }
    }
    final audioChannels = langParts.length > 2
        ? 'Multi Audio'
        : langParts.length == 2
            ? 'Dual Audio'
            : '';

    var source = 'WEB-DL';
    var isRemux = false;
    if (RegExp(r'\bremux\b', caseSensitive: false).hasMatch(src)) {
      source = 'Blu-ray';
      isRemux = true;
    } else if (RegExp(r'\bblu[-\s]?ray\b', caseSensitive: false)
        .hasMatch(src)) {
      source = 'Blu-ray';
    } else if (RegExp(r'\b(?:webrip|hdrip)\b', caseSensitive: false)
        .hasMatch(src)) {
      source = 'WEB-Rip';
    }

    final isImax = RegExp(r'\bimax\b', caseSensitive: false).hasMatch(src);
    final bit10Tag =
        RegExp(r'\b10[\s-]?bit\b', caseSensitive: false).hasMatch(src)
            ? '10Bit'
            : '';
    final dvTag = RegExp(r'\b(?:dv|dolby[\s-]?vision)\b',
                caseSensitive: false)
            .hasMatch(src)
        ? 'DV'
        : '';

    var hdrTag = '';
    if (RegExp(r'\b(?:hdr10\+|hdr10p)\b', caseSensitive: false)
        .hasMatch(src)) {
      hdrTag = 'HDR10+';
    } else if (RegExp(r'\bhdr10\b', caseSensitive: false).hasMatch(src)) {
      hdrTag = 'HDR10';
    } else if (RegExp(r'\bhdr\b', caseSensitive: false).hasMatch(src)) {
      hdrTag = 'HDR';
    } else if (RegExp(r'\bsdr\b', caseSensitive: false).hasMatch(src)) {
      hdrTag = 'SDR';
    }

    final codec =
        RegExp(r'\b(?:hevc|x265|h\.?265)\b', caseSensitive: false)
                .hasMatch(src)
            ? 'H.265'
            : 'H.264';

    var audio = '';
    for (final entry in audioTable) {
      if ((entry[0] as RegExp).hasMatch(src)) {
        audio = entry[1] as String;
        break;
      }
    }
    if (RegExp(r'\batmos\b', caseSensitive: false).hasMatch(src)) {
      audio = audio.isNotEmpty ? '$audio Atmos' : 'Atmos';
    }

    final title = <String>[_provider, qualityText, sizeText]
        .where((part) => part.isNotEmpty)
        .join(bullet);

    final langLine = langParts.isEmpty
        ? ''
        : <String>[qualityText.toUpperCase(), ...langParts]
            .where((part) => part.isNotEmpty)
            .join(bullet);
    final sourceLine = <String>[
      source,
      isRemux ? 'REMUX' : '',
      isImax ? 'IMAX' : '',
      serverLabel,
      _formatBitrate(sizeBytes, _runtimeMinutes ?? 0),
    ].where((part) => part.isNotEmpty).join(bullet);
    final techLine = <String>[
      bit10Tag,
      dvTag,
      hdrTag,
      codec,
      audio,
      audioChannels,
    ].where((part) => part.isNotEmpty).join(bullet);

    return _Meta(
      title: title,
      quality: <String>[langLine, sourceLine, techLine]
          .where((part) => part.isNotEmpty)
          .join('\n'),
    );
  }

  // ---- sizes, resolutions and settings ----

  static int _parseResolutionValue(String str) {
    final match = RegExp(r'(\d{3,4})[pP]').firstMatch(str);
    return match == null ? 2160 : eInt(match.group(1));
  }

  static String _resolutionLabel(int pixels) =>
      pixels >= 2160 ? '2160p' : '1080p';

  static int _parseSizeToBytes(String sizeStr) {
    final match =
        RegExp(r'([\d.]+)\s*(GB|MB|KB)', caseSensitive: false)
            .firstMatch(sizeStr);
    if (match == null) return 0;
    final value = eDouble(match.group(1));
    final unit = es(match.group(2)).toUpperCase();
    if (unit == 'GB') return (value * 1024 * 1024 * 1024).toInt();
    if (unit == 'MB') return (value * 1024 * 1024).toInt();
    return (value * 1024).toInt();
  }

  static String _formatFileSize(int bytes) {
    if (bytes == 0) return '';
    const units = <String>['Bytes', 'KB', 'MB', 'GB', 'TB'];
    var value = bytes.toDouble();
    var index = 0;
    while (value >= 1024 && index < units.length - 1) {
      value /= 1024;
      index++;
    }
    final rounded = double.parse(value.toStringAsFixed(1));
    return '${es(rounded)} ${units[index]}';
  }

  static String _formatBitrate(int bytes, int minutes) {
    if (bytes == 0 || minutes == 0) return '';
    final mbps = (bytes * 8) / (minutes * 60) / 1000000;
    return '${mbps.toStringAsFixed(1)} Mbps';
  }

  static bool _passesMinSizeCheck(int bytes) =>
      bytes == 0 || bytes >= 1024 * 1024 * 1024;

  static int _resWeight(String quality) {
    final q = quality.toUpperCase();
    if (q == '4K' || q == '2160P') return 5;
    if (q == '1440P') return 4;
    if (q == '1080P') return 3;
    if (q == '720P') return 2;
    if (q == '480P') return 1;
    return 0;
  }

  /// The provider's settings defaults: 4K and 1080p enabled, no per-resolution
  /// cap, and sorting by resolution first then size. The zero-width sort
  /// prefixes the JS adds to labels are omitted (they only affect ordering).
  List<EStream> _applySettings(List<_HubStream> streams) {
    final indexed = <MapEntry<int, _HubStream>>[
      for (var i = 0; i < streams.length; i++) MapEntry(i, streams[i]),
    ];
    indexed.sort((a, b) {
      var d = _resWeight(b.value.resolution) - _resWeight(a.value.resolution);
      if (d == 0) d = b.value.bytes - a.value.bytes;
      return d != 0 ? d : a.key - b.key;
    });
    final seen = <String>{};
    final out = <EStream>[];
    for (final entry in indexed) {
      final stream = entry.value;
      if (stream.url.isEmpty || !seen.add(stream.url)) continue;
      out.add(EStream(
        url: stream.url,
        label: stream.title,
        quality: stream.quality,
        headers: stream.headers,
      ));
    }
    return out;
  }

  // ---- small helpers ----

  static String _originOf(String url) {
    final match = RegExp(r'^(https?://[^/]+)').firstMatch(url);
    return match == null ? '' : (match.group(1) ?? '');
  }

  static String _hostnameOf(String url) {
    final match = RegExp(r'^https?://([^/:?#]+)', caseSensitive: false)
        .firstMatch(url);
    return match == null ? '' : match.group(1)!.toLowerCase();
  }

  static List<_HubStream> _flatten(List<List<_HubStream>?> lists) {
    final out = <_HubStream>[];
    for (final list in lists) {
      if (list != null) out.addAll(list);
    }
    return out;
  }

  static String _rot13(String value) =>
      value.replaceAllMapped(RegExp('[a-zA-Z]'), (match) {
        final code = match.group(0)!.codeUnitAt(0);
        final base = code <= 90 ? 65 : 97;
        return String.fromCharCode((code - base + 13) % 26 + base);
      });

  static String? _decodeBase64Strict(String value) {
    const alphabet =
        'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/';
    var input = value.replaceAll(RegExp(r'[^A-Za-z0-9+/=]'), '');
    if (input.length % 4 == 0) input = input.replaceFirst(RegExp(r'==?$'), '');
    if (input.length % 4 == 1 ||
        RegExp(r'[^A-Za-z0-9+/]').hasMatch(input)) {
      return null;
    }
    final out = StringBuffer();
    var buffer = 0;
    var bits = 0;
    for (var i = 0; i < input.length; i++) {
      buffer = (buffer << 6) | alphabet.indexOf(input[i]);
      bits += 6;
      if (bits >= 8) {
        bits -= 8;
        out.writeCharCode((buffer >> bits) & 255);
        buffer &= (1 << bits) - 1;
      }
    }
    return out.toString();
  }
}

// ---- a small HTML tree ----

class _HtmlNode {
  _HtmlNode(this.tag, this.attrs, this.parent);

  final String tag;
  final Map<String, String> attrs;
  final _HtmlNode? parent;
  final List<Object> parts = <Object>[]; // String text or _HtmlNode children
}

class _HtmlDoc {
  _HtmlDoc(this.root, this.all);

  final _HtmlNode root;
  final List<_HtmlNode> all;
}

class _Match {
  _Match(this.title, this.url);

  final String title;
  final String url;
}

class _RedirectInfo {
  _RedirectInfo(this.encodedUrl, this.data, this.wpHttp);

  final String encodedUrl;
  final String data;
  final String wpHttp;
}

class _Meta {
  _Meta({required this.title, required this.quality});

  final String title;
  final String quality;
}

class _HubStream {
  _HubStream({
    required this.url,
    required this.title,
    required this.quality,
    required this.bytes,
    required this.resolution,
    required this.headers,
  });

  final String url;
  final String title;
  final String quality;
  final int bytes;
  final String resolution;
  final Map<String, String> headers;
}

const String _voids = ' area base br col embed hr img input link meta param '
    'source track wbr ';

_HtmlDoc _parseHtml(String html) {
  final root = _HtmlNode('#root', <String, String>{}, null);
  final all = <_HtmlNode>[];
  final stack = <_HtmlNode>[root];
  final lower = html.toLowerCase();
  final re = RegExp(
      r'''<!--[\s\S]*?-->|<(\/?)([a-zA-Z][a-zA-Z0-9:-]*)((?:"[^"]*"|'[^']*'|[^>"'])*)>|<[^>]*>|[^<]+|<''');
  var skipUntil = 0;
  for (final match in re.allMatches(html)) {
    if (match.start < skipUntil) continue;
    final top = stack.last;
    final tagName = match.group(2);
    if (tagName == null) {
      final text = match.group(0) ?? '';
      if (!text.startsWith('<') || text == '<') {
        top.parts.add(_decodeEntities(text));
      }
      continue;
    }
    final tag = tagName.toLowerCase();
    if (match.group(1) == '/') {
      for (var i = stack.length - 1; i > 0; i--) {
        if (stack[i].tag == tag) {
          stack.removeRange(i, stack.length);
          break;
        }
      }
      continue;
    }
    final el = _HtmlNode(tag, _parseAttributes(match.group(3) ?? ''), top);
    top.parts.add(el);
    all.add(el);
    if (_voids.contains(' $tag ')) continue;
    if (tag == 'script' || tag == 'style') {
      final close = lower.indexOf('</$tag', match.end);
      if (close < 0) {
        skipUntil = html.length;
      } else {
        final end = html.indexOf('>', close);
        skipUntil = end < 0 ? html.length : end + 1;
      }
      continue;
    }
    stack.add(el);
  }
  return _HtmlDoc(root, all);
}

Map<String, String> _parseAttributes(String source) {
  final attrs = <String, String>{};
  final re = RegExp(
      r'''([^\s"'<>/=]+)(?:\s*=\s*(?:"([^"]*)"|'([^']*)'|([^\s"'>]+)))?''');
  for (final match in re.allMatches(source)) {
    final name = (match.group(1) ?? '').toLowerCase();
    if (attrs.containsKey(name)) continue;
    attrs[name] =
        _decodeEntities(match.group(2) ?? match.group(3) ?? match.group(4) ?? '');
  }
  return attrs;
}

String _decodeEntities(String text) {
  return text.replaceAllMapped(
      RegExp(r'&(?:#(\d+)|#[xX]([0-9a-fA-F]+)|(amp|lt|gt|quot|apos|nbsp));'),
      (match) {
    final name = match.group(3);
    if (name != null) {
      const named = <String, String>{
        'amp': '&',
        'lt': '<',
        'gt': '>',
        'quot': '"',
        'apos': "'",
        'nbsp': '\u00A0',
      };
      return named[name] ?? match.group(0)!;
    }
    final code = match.group(1) != null
        ? int.tryParse(match.group(1)!)
        : int.tryParse(match.group(2)!, radix: 16);
    if (code != null && code > 0 && code < 65536) {
      return String.fromCharCode(code);
    }
    return match.group(0)!;
  });
}

String _textOf(_HtmlNode node) {
  final out = StringBuffer();
  for (final part in node.parts) {
    out.write(part is String ? part : _textOf(part as _HtmlNode));
  }
  return out.toString();
}

bool _hasClass(_HtmlNode el, String name) {
  final classes = es(el.attrs['class']).replaceAll(RegExp(r'\s+'), ' ');
  return ' $classes '.contains(' $name ');
}

bool _inside(_HtmlNode el, bool Function(_HtmlNode) test) {
  for (_HtmlNode? parent = el.parent; parent != null; parent = parent.parent) {
    if (test(parent)) return true;
  }
  return false;
}
