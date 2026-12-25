// Anv, ported from the Eclipsia CloudStream source `ozeris.js`.
//
// An anime catalog: TMDB (or a kitsu/anilist id) gives the titles, Anv's
// GraphQL catalog is searched and matched by title/season scoring, the wanted
// episode is requested with a session cookie, and the HLS variants are kept
// when they report a 1080 or 720 line.

import 'dart:convert';

import 'eclipsia_framework.dart';

class OzerisSource extends ESiteSource {
  @override
  String get id => 'ozeris';

  @override
  String get name => 'Ozeris.';

  @override
  String get siteUrl => 'https://anv.to';

  @override
  Future<List<EStream>> streams(EQuery query) =>
      guard(() => _OzerisRun(query).run());
}

const String _baseUrl = 'https://anv.to';
const String _tmdbApi = 'https://api.themoviedb.org/3';
const String _tmdbKey = '307b7b8ef035c6aa336900aef4e203bd';
const String _userAgent =
    'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 '
    '(KHTML, like Gecko) Chrome/157.0.0.0 Safari/537.36';

const Map<String, String> _headers = <String, String>{
  'User-Agent': _userAgent,
  'Accept-Language': 'en-US,en;q=0.9',
};

const Map<String, String> _jsonHeaders = <String, String>{
  'User-Agent': _userAgent,
  'Accept-Language': 'en-US,en;q=0.9',
  'Accept': 'application/json',
  'Content-Type': 'application/json',
  'Origin': _baseUrl,
  'Referer': '$_baseUrl/',
};

class _AnimeRef {
  const _AnimeRef(this.source, this.id, this.episode);

  final String source;
  final String id;
  final String? episode;
}

class _OzerisRun {
  _OzerisRun(this.request);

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
    final tmdb = await _fetchTmdbDetails(
        request.tmdbId, _mediaType, eInt(query['season']));
    if (tmdb == null) return const <EStream>[];
    final match = await _findBestMatch(tmdb, _mediaType, eInt(query['season']));
    if (match == null) return const <EStream>[];
    final entry = await _resolveEpisodeEntry(
      eMap(match['media']),
      eList(match['candidates']),
      eInt(query['episode']),
    );
    if (entry == null) return const <EStream>[];
    final media = eMap(entry['media']);
    final pageUrl =
        '$_baseUrl/anime/${media['slug']}-episode-${entry['episodeNumber']}';
    final response =
        await _requestEpisode(media, eInt(entry['episodeNumber']), pageUrl);
    if (response == null ||
        es(eMap(response['episode'])['status']) != 'ready') {
      return const <EStream>[];
    }
    return _buildStreams(
        eMap(response['episode']), es(response['cookie']), pageUrl);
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
    final isTv = _mediaType == 'tv';
    if (_mediaType != 'movie' && !isTv) return null;
    final isNumeric = RegExp(r'^\d+$').hasMatch(request.tmdbId);
    if ((_animeRef == null && !isNumeric) ||
        (isTv && (_season < 1 || _episode < 1))) {
      return null;
    }
    return <String, dynamic>{
      'isTv': isTv,
      'season': isTv ? _season : 1,
      'episode': isTv ? _episode : 1,
    };
  }

  // ---- text helpers ----

  static String _normalizeText(String text) =>
      text.toLowerCase().replaceAll(RegExp(r'[^a-z0-9]+'), ' ').trim();

  static List<String> _unique(List<String> items) {
    final out = <String>[];
    for (final item in items) {
      if (!out.contains(item)) out.add(item);
    }
    return out;
  }

  static List<String> _getTitles(Map<String, dynamic> media) {
    final title = eMap(media['title']);
    final all = <dynamic>[
      title['english'],
      title['romaji'],
      title['native'],
      ...eList(media['synonyms']),
    ];
    return <String>[
      for (final value in all)
        if (eTruthy(value)) _normalizeText(es(value))
    ];
  }

  static int? _getPartNumber(List<String> titles) {
    final pattern = RegExp(
        r'\b(?:part|cour)\s*(\d+)\b|\b(\d+)(?:st|nd|rd|th)\s+(?:part|cour)\b');
    for (final title in titles) {
      final match = pattern.firstMatch(title);
      if (match != null) {
        return int.tryParse(match.group(1) ?? match.group(2) ?? '');
      }
    }
    return null;
  }

  static bool _hasSeasonMarker(List<String> titles, int number) {
    final marker = RegExp('(season $number\\b|\\b$number(st|nd|rd|th) season| $number\$)');
    final strip = RegExp(
        r'\b(?:part|cour)\s*\d+\b|\b\d+(?:st|nd|rd|th)\s+(?:part|cour)\b');
    for (final title in titles) {
      final stripped = title.replaceAll(strip, ' ').trim();
      if (marker.hasMatch(stripped)) return true;
    }
    return false;
  }

  static bool _anyTitle(List<String> titles, bool Function(String) test) {
    for (final title in titles) {
      if (test(title)) return true;
    }
    return false;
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

  static int? _yearOf(Object? value) {
    final text = es(value);
    if (text.isEmpty) return null;
    final head = eSlice(text, 0, 4);
    final match = RegExp(r'^\d+').firstMatch(head);
    return match == null ? null : int.tryParse(match.group(0)!);
  }

  // ---- anime info ----

  Future<Map<String, dynamic>?> _fetchAnimeInfo() async {
    final ref = _animeRef!;
    if (ref.source == 'anilist') {
      final response = await eHttp(
        'https://graphql.anilist.co',
        method: 'POST',
        headers: <String, String>{
          'Content-Type': 'application/json',
          'Accept': 'application/json',
        },
        body: jsonEncode(<String, dynamic>{
          'query':
              'query(\$id:Int){Media(id:\$id,type:ANIME){id format startDate{year} synonyms title{romaji english native}}}',
          'variables': <String, dynamic>{'id': int.tryParse(ref.id) ?? 0},
        }),
      );
      if (response.isEmpty || !_isOk(eInt(response['status']))) return null;
      dynamic data;
      try {
        data = jsonDecode(es(response['body']));
      } catch (_) {
        return null;
      }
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
        headers: const <String, String>{'Accept': 'application/vnd.api+json'});
    if (data == null) return null;
    final attributes = eMap(eMap(eMap(data)['data'])['attributes']);
    if (attributes.isEmpty) return null;
    final map = eMap(attributes['titles']);
    final titles = _unique(<String>[
      for (final value in <dynamic>[
        map['en'],
        map['en_us'],
        attributes['canonicalTitle'],
        map['en_jp'],
        map['ja_jp'],
        ...eList(attributes['abbreviatedTitles']),
      ])
        if (eTruthy(value)) es(value)
    ]).take(8).toList();
    if (titles.isEmpty) return null;
    final mappings = <Map<String, dynamic>>[
      for (final item in eList(eMap(data)['included']))
        if (eMap(eMap(item)['attributes'])['externalSite'] == 'anilist/anime')
          eMap(item)
    ];
    return <String, dynamic>{
      'name': titles[0],
      'titles': titles,
      'year': _yearOf(eSlice(es(attributes['startDate']), 0, 4)),
      'anilistId':
          mappings.isNotEmpty ? es(eMap(mappings[0]['attributes'])['externalId']) : null,
      'isMovie': es(attributes['subtype']).toLowerCase() == 'movie',
    };
  }

  // ---- tmdb ----

  Future<dynamic> _fetchJson(String url, {Map<String, String>? headers}) async {
    final response = await eHttp(url, headers: headers);
    if (response.isEmpty || !_isOk(eInt(response['status']))) return null;
    try {
      return jsonDecode(es(response['body']));
    } catch (_) {
      return null;
    }
  }

  Future<Map<String, dynamic>?> _fetchTmdbDetails(
      String id, String type, int number) async {
    if (_animeRef != null) {
      final info = await _fetchAnimeInfo();
      if (info == null) return null;
      if (info['isMovie'] == true) {
        _mediaType = 'movie';
        final state = _queryState;
        if (state != null) state['episode'] = 1;
      }
      return <String, dynamic>{
        'titles': info['titles'],
        'year': info['year'],
        'seasonYear': null,
        'seasonName': null,
        'anilistId': info['anilistId'],
      };
    }
    final isTv = type == 'tv';
    final keyQuery = 'api_key=$_tmdbKey';
    final needSeason = isTv && number > 1;
    final urls = <String>[
      '$_tmdbApi/${isTv ? 'tv' : 'movie'}/$id?$keyQuery'
    ];
    if (needSeason) urls.add('$_tmdbApi/tv/$id/season/$number?$keyQuery');
    final replies = await eRunAll<dynamic>(urls, (raw) => _fetchJson(es(raw)));
    final showRaw = replies.isNotEmpty ? replies[0] : null;
    final seasonDetails =
        replies.length > 1 ? eMap(replies[1]) : <String, dynamic>{};
    if (showRaw == null || (needSeason && seasonDetails.isEmpty)) return null;
    final show = eMap(showRaw);
    final releaseDate = es(show['release_date']).isNotEmpty
        ? es(show['release_date'])
        : es(show['first_air_date']);
    final seasonName = eTruthy(seasonDetails['name'])
        ? es(seasonDetails['name'])
        : null;
    return <String, dynamic>{
      'titles': _unique(<String>[
        for (final value in <dynamic>[
          show['name'],
          show['title'],
          show['original_name'],
          show['original_title'],
        ])
          if (eTruthy(value)) es(value)
      ]),
      'year': _yearOf(releaseDate),
      'seasonYear': eTruthy(seasonDetails['air_date'])
          ? _yearOf(seasonDetails['air_date'])
          : null,
      'seasonName': seasonName != null &&
              !RegExp(r'^season\s*\d+$', caseSensitive: false)
                  .hasMatch(seasonName.trim())
          ? seasonName
          : null,
    };
  }

  // ---- matching ----

  int _scoreCandidate(
      Map<String, dynamic> candidate, Map<String, dynamic> tmdb, int number) {
    final titles = _getTitles(candidate);
    var score = 0;
    final tmdbTitles = <String>[
      for (final value in eList(tmdb['titles']))
        if (_normalizeText(es(value)).isNotEmpty) _normalizeText(es(value))
    ];
    for (final tmdbTitle in tmdbTitles) {
      if (titles.contains(tmdbTitle)) {
        score += 10;
      } else if (_anyTitle(titles,
          (title) => title.contains(tmdbTitle) || tmdbTitle.contains(title))) {
        score += 3;
      }
    }
    if (number > 1) {
      final seasonName = _normalizeText(es(tmdb['seasonName']));
      var bonus = 0;
      if (_hasSeasonMarker(titles, number)) bonus += 10;
      if (seasonName.isNotEmpty &&
          _anyTitle(titles, (title) => title.contains(seasonName))) {
        bonus += 10;
      }
      final seasonYear = tmdb['seasonYear'];
      final year = tmdb['year'];
      if (seasonYear != null &&
          candidate['seasonYear'] == seasonYear &&
          seasonYear != year) {
        bonus += 8;
      }
      if (bonus == 0) return -1;
      score += bonus;
    } else {
      final year = tmdb['year'];
      if (year != null && candidate['seasonYear'] == year) score += 4;
      if (_hasSeasonMarker(titles, 2) || _hasSeasonMarker(titles, 3)) {
        score -= 8;
      }
    }
    return _getPartNumber(titles) != null ? score - 4 : score;
  }

  Future<Map<String, dynamic>?> _findBestMatch(
      Map<String, dynamic> tmdb, String type, int number) async {
    final isLaterSeason = type == 'tv' && number > 1;
    final queries = <String>[];
    for (final title in eList(tmdb['titles'])) {
      final text = es(title);
      if (!isLaterSeason) {
        queries.add(text);
        continue;
      }
      if (eTruthy(tmdb['seasonName'])) {
        queries.add('$text ${es(tmdb['seasonName'])}');
      }
      queries.add('$text season $number');
      queries.add('$text $number');
      queries.add(text);
    }
    final lists = await eRunAll<List<Map<String, dynamic>>>(
        _unique(queries).take(6).toList(), (raw) => _searchAnime(es(raw)));
    final candidates = _uniqueById(_flatten(lists));
    if (eTruthy(tmdb['anilistId'])) {
      for (final candidate in candidates) {
        if (es(candidate['id']) == es(tmdb['anilistId'])) {
          return <String, dynamic>{
            'media': candidate,
            'candidates': candidates
          };
        }
      }
    }
    Map<String, dynamic>? best;
    var bestScore = 0;
    for (final candidate in candidates) {
      final score = _scoreCandidate(candidate, tmdb, number);
      if (score > bestScore) {
        best = candidate;
        bestScore = score;
      }
    }
    return bestScore >= 10
        ? <String, dynamic>{'media': best, 'candidates': candidates}
        : null;
  }

  static List<Map<String, dynamic>> _flatten(
      List<List<Map<String, dynamic>>?> lists) {
    final out = <Map<String, dynamic>>[];
    for (final list in lists) {
      if (list != null) out.addAll(list);
    }
    return out;
  }

  static List<Map<String, dynamic>> _uniqueById(List<Map<String, dynamic>> items) {
    final order = <String>[];
    final byId = <String, Map<String, dynamic>>{};
    for (final item in items) {
      final key = es(item['id']);
      if (!byId.containsKey(key)) order.add(key);
      byId[key] = item;
    }
    return <Map<String, dynamic>>[for (final key in order) byId[key]!];
  }

  static List<int> _seasonsOf(List<String> titles) {
    final found = <int>[];
    for (var number = 2; number <= 9; number++) {
      if (_hasSeasonMarker(titles, number)) found.add(number);
    }
    return found;
  }

  static bool _isPartOf(Map<String, dynamic> candidate,
      Map<String, dynamic> base, List<String> baseTitles, List<int> baseSeasons) {
    final titles = _getTitles(candidate);
    if (candidate['id'] == base['id'] || _getPartNumber(titles) == null) {
      return false;
    }
    final baseSeasonYear = base['seasonYear'];
    final candidateSeasonYear = candidate['seasonYear'];
    if (baseSeasonYear != null &&
        candidateSeasonYear != null &&
        eInt(candidateSeasonYear) < eInt(baseSeasonYear)) {
      return false;
    }
    final seasons = _seasonsOf(titles);
    for (final season in seasons) {
      if (!baseSeasons.contains(season)) return false;
    }
    return _anyTitle(titles,
        (title) => _anyTitle(baseTitles, (baseTitle) => title.startsWith(baseTitle)));
  }

  Future<Map<String, dynamic>?> _resolveEpisodeEntry(
      Map<String, dynamic> base,
      List<dynamic> knownCandidates,
      int episodeNumber) async {
    if (!eTruthy(base['episodes']) || episodeNumber <= eInt(base['episodes'])) {
      return <String, dynamic>{'media': base, 'episodeNumber': episodeNumber};
    }
    final titleMap = eMap(base['title']);
    final baseName = eTruthy(titleMap['english'])
        ? es(titleMap['english'])
        : eTruthy(titleMap['romaji'])
            ? es(titleMap['romaji'])
            : null;
    final partSearches = baseName != null
        ? <String>[
            '$baseName part 2',
            '$baseName cour 2',
            '$baseName part 3',
          ]
        : <String>[];
    final lists = await eRunAll<List<Map<String, dynamic>>>(
        partSearches, (raw) => _searchAnime(es(raw)));
    final baseTitles = _getTitles(base);
    final baseSeasons = _seasonsOf(baseTitles);
    final candidates = _uniqueById(<Map<String, dynamic>>[
      ...knownCandidates.whereType<Map>().map((item) => eMap(item)),
      ..._flatten(lists),
    ]);
    final parts = <Map<String, dynamic>>[];
    for (var i = 0; i < candidates.length; i++) {
      final candidate = candidates[i];
      if (_isPartOf(candidate, base, baseTitles, baseSeasons)) {
        parts.add(<String, dynamic>{
          'media': candidate,
          'order': i,
          'number': _getPartNumber(_getTitles(candidate)),
        });
      }
    }
    parts.sort((a, b) {
      final first = a['number'] as int?;
      final second = b['number'] as int?;
      final diff =
          first != null && second != null ? first - second : 0;
      return diff != 0 ? diff : (a['order'] as int) - (b['order'] as int);
    });
    var remaining = episodeNumber - eInt(base['episodes']);
    for (final part in parts) {
      final media = eMap(part['media']);
      if (!eTruthy(media['episodes']) || remaining <= eInt(media['episodes'])) {
        return <String, dynamic>{'media': media, 'episodeNumber': remaining};
      }
      remaining -= eInt(media['episodes']);
    }
    return null;
  }

  // ---- anv api ----

  Future<List<Map<String, dynamic>>> _searchAnime(String query) async {
    final response = await eHttp(
      '$_baseUrl/api/catalog',
      method: 'POST',
      headers: _jsonHeaders,
      body: jsonEncode(<String, dynamic>{
        'operation': 'BrowseAnime',
        'variables': <String, dynamic>{
          'page': 1,
          'perPage': 20,
          'sort': <String>['POPULARITY_DESC'],
          'search': query,
        },
      }),
    );
    if (response.isEmpty || !_isOk(eInt(response['status']))) {
      return const <Map<String, dynamic>>[];
    }
    dynamic data;
    try {
      data = jsonDecode(es(response['body']));
    } catch (_) {
      return const <Map<String, dynamic>>[];
    }
    final media = eList(eMap(eMap(eMap(data)['data'])['Page'])['media']);
    return <Map<String, dynamic>>[
      for (final item in media)
        if (item is Map &&
            eTruthy(eMap(item)['id']) &&
            eTruthy(eMap(item)['slug']) &&
            !eTruthy(eMap(item)['isAdult']))
          eMap(item)
    ];
  }

  Future<String?> _fetchSessionCookie(String pageUrl) async {
    final response = await eHttp(pageUrl, headers: _headers);
    if (response.isEmpty) return null;
    final match =
        RegExp(r'shiro_watch=([^;,\s]+)').firstMatch(_headerOf(response, 'set-cookie'));
    return match != null ? 'shiro_watch=${(match.group(1) ?? '').trim()}' : null;
  }

  Future<Map<String, dynamic>?> _requestEpisode(
      Map<String, dynamic> media, int episodeNumber, String pageUrl) async {
    final cookie = await _fetchSessionCookie(pageUrl);
    if (cookie == null) return null;
    final response = await eHttp(
      '$_baseUrl/api/episode',
      method: 'POST',
      headers: <String, String>{
        ..._jsonHeaders,
        'Cookie': cookie,
        'Referer': pageUrl,
      },
      body: jsonEncode(<String, dynamic>{
        'anilistId': media['id'],
        'malId': eTruthy(media['idMal']) ? media['idMal'] : null,
        'episode': episodeNumber,
      }),
    );
    if (response.isEmpty || !_isOk(eInt(response['status']))) return null;
    dynamic data;
    try {
      data = jsonDecode(es(response['body']));
    } catch (_) {
      return null;
    }
    return data != null
        ? <String, dynamic>{'episode': data, 'cookie': cookie}
        : null;
  }

  // ---- streams ----

  static String? _toAbsoluteUrl(String url) {
    if (url.isEmpty) return null;
    return url.startsWith('http') ? url : _baseUrl + url;
  }

  Future<int> _detectStreamHeight(
      String streamUrl, Map<String, String> headers) async {
    final response = await eHttp(streamUrl, headers: headers);
    final playlist =
        !response.isEmpty && _isOk(eInt(response['status']))
            ? es(response['body'])
            : '';
    var best = 0;
    for (final match in RegExp(r'RESOLUTION=\d+x(\d+)').allMatches(playlist)) {
      final height = int.tryParse(match.group(1) ?? '') ?? 0;
      if (height > best) best = height;
    }
    return best;
  }

  static String? _languageOf(String id) {
    if (id == 'sub') return 'Japanese';
    if (id == 'dub') return 'English';
    return null;
  }

  static List<Map<String, dynamic>> _subtitlesOf(
      Map<String, dynamic> source, Map<String, String> headers) {
    final seen = <String>{};
    final subtitles = <Map<String, dynamic>>[];
    for (final raw in eList(source['tracks'])) {
      final track = eMap(raw);
      final url = _toAbsoluteUrl(es(track['src']));
      if (url == null || !seen.add(url)) continue;
      final label = eTruthy(track['label'])
          ? es(track['label']).replaceAll(RegExp(r'\s+'), ' ').trim()
          : '';
      final name = label.isNotEmpty
          ? label
          : eTruthy(track['language'])
              ? es(track['language'])
              : 'Unknown';
      subtitles.add(<String, dynamic>{
        'url': url,
        'language': eTruthy(track['language']) ? es(track['language']) : name,
        'name': name,
        'headers': headers,
      });
    }
    return subtitles;
  }

  List<Map<String, dynamic>> _collectStreams(
      Map<String, dynamic> episodeData, String cookie, String pageUrl) {
    final headers = <String, String>{
      ..._headers,
      'Cookie': cookie,
      'Referer': pageUrl,
    };
    final urlUses = <String, int>{};
    final streams = <Map<String, dynamic>>[];
    for (final rawVariant in eList(episodeData['variants'])) {
      final variant = eMap(rawVariant);
      final language = _languageOf(es(variant['id']));
      if (language == null) continue;
      for (final rawSource in eList(variant['sources'])) {
        final source = eMap(rawSource);
        final streamUrl = _toAbsoluteUrl(es(source['url']));
        final label = eTruthy(source['label']) ? es(source['label']).trim() : '';
        if (streamUrl == null || label.isEmpty) continue;
        final uses = urlUses[streamUrl] ?? 0;
        urlUses[streamUrl] = uses + 1;
        final subtitles = _subtitlesOf(source, headers);
        final name = 'Anv \u2022 $language \u2022 $label';
        streams.add(<String, dynamic>{
          'name': name,
          'url': uses == 0
              ? streamUrl
              : '$streamUrl${streamUrl.contains('?') ? '&' : '?'}f=$uses',
          'headers': headers,
          'subtitles': subtitles,
        });
      }
    }
    return streams;
  }

  Future<List<EStream>> _buildStreams(Map<String, dynamic> episodeData,
      String cookie, String pageUrl) async {
    final streams = _collectStreams(episodeData, cookie, pageUrl);
    final heights = await eRunAll<int>(streams, (raw) {
      final stream = eMap(raw);
      return _detectStreamHeight(
          es(stream['url']), _stringMap(stream['headers']));
    });
    final out = <EStream>[];
    for (var i = 0; i < streams.length; i++) {
      final height = heights[i] ?? 0;
      if (height != 1080 && height != 720) continue;
      final stream = streams[i];
      final rawSubs = eList(stream['subtitles']);
      out.add(EStream(
        url: es(stream['url']),
        label: es(stream['name']),
        quality: '${height}p',
        headers: _stringMap(stream['headers']),
        subtitles: <ESubtitle>[
          for (final raw in rawSubs)
            ESubtitle(
              url: es(eMap(raw)['url']),
              label: es(eMap(raw)['name']),
              language: es(eMap(raw)['language']),
            )
        ],
      ));
    }
    return out;
  }

  static bool _isOk(int status) => status >= 200 && status < 300;
}
