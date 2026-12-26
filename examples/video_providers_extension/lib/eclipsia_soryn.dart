// Netmirror, ported from the Eclipsia CloudStream source `soryn.js`.
//
// The newtv mirror API hands out a per-session user token; with it each OTT
// catalog (Netflix, Prime, Hotstar) is searched for the TMDB title, the
// matching post is walked down to a season/episode id, and the player
// response gives the HLS master url.

import 'dart:convert';

import 'eclipsia_framework.dart';

/// One card of a NetMirror home row.
class SorynCard {
  const SorynCard({
    required this.id,
    required this.ott,
    this.poster = '',
    this.landscape = false,
  });

  final String id;
  final String ott;
  final String poster;
  final bool landscape;
}

/// One named row of the NetMirror home ("Trending", "Netflix", ...).
class SorynRow {
  const SorynRow({required this.title, required this.items});

  final String title;
  final List<SorynCard> items;
}

/// A NetMirror title's resolved name, kind and year.
class SorynTitleInfo {
  const SorynTitleInfo({this.title = '', this.kind = '', this.year = 0});

  final String title;

  /// "movie" or "series" (empty when the post is neither).
  final String kind;
  final int year;
}

class SorynSource extends ESiteSource {
  @override
  String get id => 'soryn';

  @override
  String get name => 'Soryn.';

  @override
  String get siteUrl => 'https://tv.imgcdn.kim/newtv/';

  static const String _base = 'https://tv.imgcdn.kim/newtv/';
  static const String _tmdbApi = 'https://api.themoviedb.org/3';
  static const String _appUserAgent =
      'Mozilla/5.0 (X11; Linux x86_64; rv:130.0) Gecko/20100101 '
      'Firefox/130.0 /OS.GatuNewTV v1.0';
  static const String _streamUserAgent =
      'Mozilla/5.0 (X11; Linux x86_64; rv:130.0) Gecko/20100101 Firefox/130.0';
  static const String _referer = 'https://net52.cc';

  /// [ott code, display name] for every catalog the site mirrors.
  static const List<List<String>> _platforms = <List<String>>[
    <String>['nf', 'Netflix'],
    <String>['pv', 'Prime Video'],
    <String>['hs', 'Disney+ Hotstar'],
  ];

  @override
  Future<List<EStream>> streams(EQuery query) => guard(() async {
        if (!RegExp(r'^\d+$').hasMatch(query.tmdbId)) return const <EStream>[];
        if (!query.isMovie && !query.isTv) return const <EStream>[];
        if (query.isTv && (query.season <= 0 || query.episode <= 0)) {
          return const <EStream>[];
        }

        final pair = await eRunAll<dynamic>(
            <dynamic>['token', 'info'], (kind) async {
          if (es(kind) == 'token') return _getUserToken();
          return _fetchTmdbInfo(query.tmdbId, query.mediaType);
        });
        final token = es(pair[0]);
        final info = pair[1];
        if (token.isEmpty) return const <EStream>[];
        if (info is! Map || eList(info['titles']).isEmpty) {
          return const <EStream>[];
        }

        final results = await eRunAll<List<EStream>>(_platforms, (catalog) {
          final row = eList(catalog);
          return _getCatalogStreams(
              es(row[0]), es(row[1]), eMap(info), token, query);
        });

        final seenUrls = <String>{};
        final streams = <EStream>[];
        for (final list in results) {
          if (list == null) continue;
          for (final stream in list) {
            if (!seenUrls.add(stream.url)) continue;
            streams.add(stream);
          }
        }
        return streams;
      });

  /// The OTT catalog the app variant opens with (Netflix by default).
  static const String _defaultOtt = 'nf';

  /// Resolved titles, kept for the session: a card resolves once.
  static final Map<String, SorynTitleInfo> _titleCache =
      <String, SorynTitleInfo>{};

  /// The NetMirror home rows: the slider ("Featured") and one row per
  /// category of main.php, which also carries the per-platform rows
  /// (Netflix, Disney+ Hotstar, ...).
  Future<List<SorynRow>> homeRows() async {
    final json = await _request('main.php', ott: _defaultOtt);
    if (json == null) return const <SorynRow>[];
    final map = eMap(json);
    final wide =
        es(map['imgcdn_h']).isNotEmpty ? es(map['imgcdn_h']) : es(map['imgcdn']);
    final tall =
        es(map['imgcdn_v']).isNotEmpty ? es(map['imgcdn_v']) : wide;
    String fill(String template, String id) =>
        id.isEmpty ? '' : template.replaceAll('------------------', id);

    final trays = <String, List<SorynCard>>{};
    final slides = <SorynCard>[];
    final seenSlides = <String>{};
    for (final raw in eList(map['slider'])) {
      final slide = eMap(raw);
      final id = es(slide['id']);
      if (id.isEmpty || !seenSlides.add(id)) continue;
      final hero =
          es(slide['img']).isNotEmpty ? es(slide['img']) : fill(wide, id);
      slides.add(
          SorynCard(id: id, ott: _defaultOtt, poster: hero, landscape: true));
    }
    if (slides.isNotEmpty) trays['Featured'] = slides;

    var index = 0;
    for (final raw in eList(map['post'])) {
      index++;
      final row = eMap(raw);
      final template = es(row['row']) == 'v' ? tall : wide;
      final landscape = es(row['row']) != 'v' && _defaultOtt != 'hs';
      final items = <SorynCard>[];
      final seen = <String>{};
      for (final part in es(row['ids']).split(',')) {
        final id = part.trim();
        if (id.isEmpty || !seen.add(id)) continue;
        items.add(SorynCard(
            id: id,
            ott: _defaultOtt,
            poster: fill(template, id),
            landscape: landscape));
      }
      if (items.isEmpty) continue;
      var name = es(row['cate']);
      if (name.isEmpty) name = 'Featured';
      while (trays.containsKey(name)) {
        name = '$name $index';
      }
      trays[name] = items;
    }
    return [
      for (final entry in trays.entries)
        SorynRow(title: entry.key, items: entry.value)
    ];
  }

  /// Titles and kinds for [ids], one post.php per id (cached), in parallel.
  Future<Map<String, SorynTitleInfo>> titleInfos(List<String> ids) async {
    final unique = <String>[];
    final seen = <String>{};
    for (final id in ids) {
      if (id.isNotEmpty && seen.add(id)) unique.add(id);
    }
    final out = <String, SorynTitleInfo>{};
    const batch = 4;
    for (var start = 0; start < unique.length; start += batch) {
      final chunk = unique.skip(start).take(batch).toList();
      final results = await Future.wait(chunk.map((id) async {
        final cached = _titleCache[id];
        if (cached != null) return cached;
        final data = await _request('post.php',
            ott: _defaultOtt, params: <String, String>{'id': id});
        final map = eMap(data);
        final type = es(map['type']);
        final info = SorynTitleInfo(
          title: es(map['title']),
          kind: type == 't' ? 'series' : type == 'm' ? 'movie' : '',
          year: _parseInt(map['year']) ?? 0,
        );
        _titleCache[id] = info;
        return info;
      }));
      for (var i = 0; i < chunk.length; i++) {
        out[chunk[i]] = results[i];
      }
    }
    return out;
  }

  // ---- catalog api ----
  /// One API call; a non-2xx answer or unparsable body is null.
  Future<dynamic> _request(String route,
      {String? ott,
      Map<String, String>? params,
      Map<String, String>? extraHeaders}) async {
    final headers = <String, String>{
      'x-requested-with': 'NetmirrorNewTV v1.0',
      'User-Agent': _appUserAgent,
      'Accept': 'application/json',
    };
    if (ott != null && ott.isNotEmpty) headers['ott'] = ott;
    if (extraHeaders != null) headers.addAll(extraHeaders);
    final queryString = params == null
        ? ''
        : '?${params.entries.map((entry) => '${Uri.encodeComponent(entry.key)}=${Uri.encodeComponent(entry.value)}').join('&')}';
    final response = await eHttp('$_base$route$queryString', headers: headers);
    if (!_ok(response)) return null;
    return _decode(eHttpBody(response));
  }

  /// The anonymous session token, sent as the `usertoken` header later.
  Future<String> _getUserToken() async {
    // The otp is base64 of "111111".
    final data = await _request('otp.php',
        extraHeaders: <String, String>{'otp': eAtob('MTExMTEx')});
    final map = eMap(data);
    if (es(map['status']) == 'ok' && eTruthy(map['usertoken'])) {
      return es(map['usertoken']);
    }
    return '';
  }

  Future<Map<String, dynamic>?> _fetchTmdbInfo(
      String id, String type) async {
    final isMovie = type == 'movie';
    final response = await eHttp(
        '$_tmdbApi/${isMovie ? 'movie' : 'tv'}/$id?api_key=${Uri.encodeComponent(kTmdbKey)}');
    if (!_ok(response)) return null;
    final data = eMap(_decode(eHttpBody(response)));
    final title = isMovie ? data['title'] : data['name'];
    final originalTitle = isMovie ? data['original_title'] : data['original_name'];
    final titles = <String>[];
    if (eTruthy(title)) titles.add(es(title));
    if (eTruthy(originalTitle) && originalTitle != title) {
      titles.add(es(originalTitle));
    }
    final date = eTruthy(data['release_date'])
        ? data['release_date']
        : data['first_air_date'];
    final year = _parseInt(eSlice(es(date), 0, 4));
    return <String, dynamic>{
      'titles': titles,
      'year': year == null || year == 0 ? null : year,
    };
  }

  /// Finds the post for a title in one catalog, trying each TMDB title.
  Future<Map<String, dynamic>?> _findTitle(
      String ott, Map<String, dynamic> info, String type) async {
    final expectedType = type == 'movie' ? 'm' : 't';
    final seenIds = <dynamic>[];
    final candidates = <Map<String, dynamic>>[];
    final titles = [for (final raw in eList(info['titles'])) es(raw)];

    Future<void> searchStep(int i) async {
      if (i >= titles.length) return;
      final title = titles[i];
      final data = await _request('search.php',
          ott: ott, params: <String, String>{'s': title});
      if (data == null && i == 0) return;
      final results = data is Map && data['searchResult'] is List
          ? data['searchResult'] as List
          : const <dynamic>[];
      final expectedTitle = _normalizeTitle(title);
      for (final raw in results) {
        final result = eMap(raw);
        final resultId = result['id'];
        if (!eTruthy(resultId) || seenIds.contains(resultId)) continue;
        seenIds.add(resultId);
        final score =
            _scoreTitleMatch(_normalizeTitle(result['t']), expectedTitle);
        if (score > 0) {
          candidates.add(<String, dynamic>{
            'id': es(resultId),
            'score': score,
            'index': candidates.length,
          });
        }
      }
      if (candidates.any((candidate) => eInt(candidate['score']) == 2)) return;
      return searchStep(i + 1);
    }

    Future<Map<String, dynamic>?> postStep(
        List<Map<String, dynamic>> list, int i) async {
      if (i >= list.length) return null;
      final post =
          await _request('post.php', ott: ott, params: <String, String>{'id': es(list[i]['id'])});
      if (post == null && i == 0) return null;
      final postMap = eMap(post);
      if (post == null || es(postMap['type']) != expectedType) {
        return postStep(list, i + 1);
      }
      if (!_isYearMatch(postMap, info['year'])) return postStep(list, i + 1);
      return <String, dynamic>{
        'id': eTruthy(postMap['main_id'])
            ? es(postMap['main_id'])
            : es(list[i]['id']),
        'post': postMap,
      };
    }

    await searchStep(0);
    candidates.sort((a, b) {
      final byScore = eInt(b['score']) - eInt(a['score']);
      return byScore != 0 ? byScore : eInt(a['index']) - eInt(b['index']);
    });
    return postStep(candidates.take(3).toList(), 0);
  }

  /// The episode id inside a post, paging through the season's episodes.
  Future<String> _findEpisodeId(String ott, Map<String, dynamic> post,
      int seasonNumber, int episodeNumber) async {
    final seasons =
        post['season'] is List ? post['season'] as List : const <dynamic>[];
    Map<String, dynamic>? targetSeason;
    for (var i = 0; i < seasons.length; i++) {
      final season = eMap(seasons[i]);
      if (_parseSeasonNumber(season['s'], i) == seasonNumber) {
        targetSeason = season;
        break;
      }
    }
    if (targetSeason == null || !eTruthy(targetSeason['id'])) return '';
    final seasonId = es(targetSeason['id']);

    Future<String> pageStep(int page) async {
      if (page > 12) return '';
      final data = await _request('episodes.php',
          ott: ott, params: <String, String>{'id': seasonId, 'page': '$page'});
      if (data == null) return '';
      final dataMap = eMap(data);
      final episodes =
          dataMap['episodes'] is List ? dataMap['episodes'] as List : const <dynamic>[];
      for (final raw in episodes) {
        final item = eMap(raw);
        if (eTruthy(item['id']) && _parseInt(item['ep']) == episodeNumber) {
          return es(item['id']);
        }
      }
      if (!(eInt(dataMap['nextPageShow']) == 1 &&
          eInt(dataMap['nextPage']) > page)) {
        return '';
      }
      return pageStep(page + 1);
    }

    return pageStep(1);
  }

  /// One catalog's streams: search, resolve the content id, read the player.
  Future<List<EStream>> _getCatalogStreams(String ott, String catalogLabel,
      Map<String, dynamic> info, String token, EQuery query) async {
    final isMovie = query.mediaType == 'movie';
    final found = await _findTitle(ott, info, query.mediaType);
    if (found == null) return const <EStream>[];
    final contentId = isMovie
        ? es(found['id'])
        : await _findEpisodeId(
            ott, eMap(found['post']), query.season, query.episode);
    if (contentId.isEmpty) return const <EStream>[];

    final player = await _request('player.php',
        ott: ott,
        params: <String, String>{'id': contentId},
        extraHeaders: <String, String>{'usertoken': token});
    final playerMap = eMap(player);
    if (player == null ||
        es(playerMap['status']) == 'otp' ||
        !_hasValidStreamToken(es(playerMap['video_link']))) {
      return const <EStream>[];
    }

    final streamHeaders = <String, String>{
      'Referer':
          eTruthy(playerMap['referer']) ? es(playerMap['referer']) : _referer,
      'User-Agent': _streamUserAgent,
    };
    return <EStream>[
      EStream(
        url: es(playerMap['video_link']),
        label: 'NetMirror • $catalogLabel',
        quality: 'Auto',
        headers: streamHeaders,
      ),
    ];
  }

  // ---- matching ----

  static String _normalizeTitle(Object? value) => eLower(value)
      .replaceAll('&', ' and ')
      .replaceAll(RegExp(r'[^a-z0-9]+'), ' ')
      .trim();

  static int _scoreTitleMatch(String candidateTitle, String expectedTitle) {
    if (candidateTitle == expectedTitle) return 2;
    if (candidateTitle.startsWith(expectedTitle) ||
        expectedTitle.startsWith(candidateTitle)) {
      return 1;
    }
    return 0;
  }

  static bool _isYearMatch(Map<String, dynamic> post, Object? expectedYear) {
    final expected = _parseInt(expectedYear);
    if (expected == null || expected == 0) return true;
    final postYear = _parseInt(post['year']);
    if (postYear == null || postYear == 0) return true;
    return (postYear - expected).abs() <= 1;
  }

  /// The season number in a label like "Season 1 (12 EP)", else the index.
  static int _parseSeasonNumber(Object? label, int index) {
    final cleaned = es(label)
        .replaceAll(RegExp(r'\(\s*\d+\s*EP\s*\)', caseSensitive: false), '');
    final match = RegExp(r'(\d+)').firstMatch(cleaned);
    return match == null ? index + 1 : eInt(match.group(1));
  }

  /// `[?&]in=<token>` must exist and not be the "unknown" placeholder.
  static bool _hasValidStreamToken(String link) {
    final match = RegExp(r'[?&]in=([^&#]*)').firstMatch(link);
    if (match == null || es(match.group(1)).isEmpty) return false;
    return !eLower(match.group(1)).startsWith('unknown');
  }

  // ---- js-shaped helpers ----

  static bool _ok(Map<String, dynamic> response) {
    final status = eInt(response['status']);
    return status >= 200 && status < 300;
  }

  static dynamic _decode(String text) {
    if (text.trim().isEmpty) return null;
    try {
      return jsonDecode(text);
    } catch (_) {
      return null;
    }
  }

  /// `parseInt(x, 10)`, with null where the JS would get NaN.
  static int? _parseInt(Object? raw) {
    final match = RegExp(r'^\s*([+-]?\d+)').firstMatch(es(raw));
    if (match == null) return null;
    return int.tryParse(match.group(1) ?? '');
  }
}
