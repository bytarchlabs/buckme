// AniChan, ported from the Eclipsia CloudStream source `xandril.js`.
//
// Resolves a TMDB id (or a kitsu:/anilist: reference) to an AniList id, then
// asks AniChan's watch API for its servers. The API seals the server list with
// AES-GCM (the key is HMAC-SHA256 of a nonce under a key recovered from the
// Next.js chunks), so this file carries the small SHA-256/HMAC/AES-GCM pieces
// it needs, along with the P.A.C.K.E.R. unpacker for the kiwi embeds.

import 'dart:convert';
import 'dart:math' as math;

import 'eclipsia_framework.dart';

class XandrilSource extends ESiteSource {
  @override
  String get id => 'xandril';

  @override
  String get name => 'Xandril.';

  @override
  String get siteUrl => 'https://anichan.to';

  static const String _provider = 'AniChan';
  static const String _base = 'https://anichan.to';
  static const String _userAgent =
      'Mozilla/5.0 (Linux; Android 17; Pixel 10) AppleWebKit/537.36 '
      '(KHTML, like Gecko) Chrome/157.0.0.0 Mobile Safari/537.36';
  static const Map<String, String> _headers = <String, String>{
    'User-Agent': _userAgent,
    'Accept': 'application/json',
  };
  static const List<String> _serverOrder = <String>[
    'anichan',
    'vidstream',
    'echovideo',
    'hd-1',
    'hd-2',
    'kaa',
    'zoko',
  ];

  @override
  Future<List<EStream>> streams(EQuery query) => guard(() async {
        final mediaType = _normalizeType(query.mediaType);
        final refMatch = RegExp(r'^(kitsu|anilist):(\d+)(?::(\d+))?$',
                caseSensitive: false)
            .firstMatch(query.tmdbId.trim());
        var season = query.season;
        var episode = query.episode;
        _AnimeRef? animeRef;
        if (refMatch != null) {
          animeRef = _AnimeRef(
            source: (refMatch.group(1) ?? '').toLowerCase(),
            id: refMatch.group(2) ?? '',
            episode: refMatch.group(3),
          );
          season = 1;
          episode = animeRef.episode != null && animeRef.episode!.isNotEmpty
              ? eInt(animeRef.episode)
              : (episode != 0 ? episode : 1);
          if (episode < 1) return const <EStream>[];
        }

        if (animeRef == null &&
            !RegExp(r'^\d+$').hasMatch(query.tmdbId)) {
          return const <EStream>[];
        }
        if (mediaType != 'movie' && mediaType != 'tv') {
          return const <EStream>[];
        }
        if (mediaType == 'tv' && season < 1) return const <EStream>[];

        final target = animeRef != null
            ? await _mapAnimeRef(animeRef, episode)
            : await _mapTmdb(query, mediaType);
        if (target == null) return const <EStream>[];
        final resolvedTarget = target;

        final client = _WatchClient();
        final replies = await eRunAll<List<_Ranked>>(
          <Future<List<_Ranked>> Function()>[
            () => _gather(client, resolvedTarget, <String>['sub', 'hsub'], 'sub'),
            () async {
              final pair = await eRunAll<dynamic>(
                <Future<dynamic> Function()>[
                  () => _api('/api/catalog/anime/${resolvedTarget.id}'),
                  () => _api('/api/watch/episodes?anilistId=${resolvedTarget.id}'),
                ],
                (task) => (task as Future<dynamic> Function())(),
              );
              if (_hasDub(pair[0], pair[1])) {
                return await _gather(
                    client, resolvedTarget, <String>['dub'], 'dub');
              }
              return <_Ranked>[];
            },
          ],
          (task) => (task as Future<List<_Ranked>> Function())(),
        );
        final merged = <_Ranked>[
          if (replies.isNotEmpty) ...?replies[0],
          if (replies.length > 1) ...?replies[1],
        ];
        return _sortRanked(_dedupeRanked(merged));
      });

  static String _normalizeType(String mediaType) {
    final type = mediaType.toLowerCase().trim();
    if (type == 'series' || type == 'show' || type == 'other') return 'tv';
    return type;
  }

  // ---- mapping a request onto an AniChan catalog id ----

  Future<_AniTarget?> _mapTmdb(EQuery query, String mediaType) async {
    final details = await eTmdb('/$mediaType/${query.tmdbId}');
    if (details.isEmpty) return null;
    return mediaType == 'movie'
        ? _mapMovie(details)
        : _mapSeries(details, query);
  }

  Future<_AniTarget?> _mapAnimeRef(_AnimeRef ref, int episode) async {
    final info = await _fetchAnimeInfo(ref);
    if (info == null) return null;
    final ep = eTruthy(info['isMovie']) ? 1 : episode;
    final anilistId = es(info['anilistId']);
    if (anilistId.isNotEmpty) return _AniTarget(id: anilistId, ep: ep);
    final titles = eList(info['titles']).map(es).toList();
    final match = await _pickBest(
      titles,
      _PickOptions(
        names: titles,
        year: info['year'] is int ? info['year'] as int : null,
        season: 1,
        movie: eTruthy(info['isMovie']),
      ),
    );
    return match == null ? null : _AniTarget(id: es(match['id']), ep: ep);
  }

  Future<_AniTarget?> _mapMovie(Map<String, dynamic> details) async {
    final names = <String>[
      if (eTruthy(details['title'])) es(details['title']),
      if (eTruthy(details['original_title'])) es(details['original_title']),
    ];
    final match = await _pickBest(
      names,
      _PickOptions(
        names: names,
        year: _yearOf(es(details['release_date'])),
        movie: true,
      ),
    );
    return match == null ? null : _AniTarget(id: es(match['id']), ep: 1);
  }

  Future<_AniTarget?> _mapSeries(
      Map<String, dynamic> details, EQuery query) async {
    final base = <String>[
      if (eTruthy(details['name'])) es(details['name']),
      if (eTruthy(details['original_name'])) es(details['original_name']),
    ];
    final seasons = eList(details['seasons']);
    final seasonInfo =
        _findSeason(seasons, query.season) ?? <String, dynamic>{};

    if (query.season == 1) {
      final match = await _pickBest(
        base,
        _PickOptions(
          names: base,
          year: _yearOf(es(details['first_air_date'])),
          epCount: _epCountOf(seasonInfo),
          season: 1,
        ),
      );
      return match == null
          ? null
          : _AniTarget(id: es(match['id']), ep: query.episode);
    }

    final seasonName = es(seasonInfo['name']);
    final generic = seasonName.isEmpty ||
        RegExp(r'^season \d+$', caseSensitive: false).hasMatch(seasonName) ||
        RegExp(r'^specials$', caseSensitive: false).hasMatch(seasonName);
    final specific = <String>[];
    for (final name in base) {
      specific.add('$name season ${query.season}');
      specific.add('$name ${query.season}');
      if (!generic) specific.add('$name $seasonName');
    }
    if (!generic) specific.add(seasonName);

    final match = await _pickBest(
      <String>[...specific, ...base],
      _PickOptions(
        names: specific,
        year: _yearOf(es(seasonInfo['air_date'])),
        epCount: _epCountOf(seasonInfo),
        season: query.season,
      ),
    );
    if (match != null) {
      return _AniTarget(id: es(match['id']), ep: query.episode);
    }

    var absolute = query.episode;
    for (final rawSeason in seasons) {
      final season = eMap(rawSeason);
      final number = eInt(season['season_number']);
      if (number > 0 && number < query.season) {
        absolute += eInt(season['episode_count']);
      }
    }
    final first = await _pickBest(
      base,
      _PickOptions(
        names: base,
        year: _yearOf(es(details['first_air_date'])),
        season: 1,
      ),
    );
    return first == null
        ? null
        : _AniTarget(id: es(first['id']), ep: absolute);
  }

  static Map<String, dynamic>? _findSeason(
      List<dynamic> seasons, int number) {
    for (final raw in seasons) {
      final season = eMap(raw);
      if (eInt(season['season_number']) == number) return season;
    }
    return null;
  }

  static int? _epCountOf(Map<String, dynamic> season) {
    final value = season['episode_count'];
    return value == null ? null : eInt(value);
  }

  static int _yearOf(String date) {
    if (date.isEmpty) return 0;
    return eInt(date.length > 4 ? date.substring(0, 4) : date);
  }

  /// Scores the suggest results against the wanted titles and returns the
  /// best one when it clears the confidence bar.
  Future<Map<String, dynamic>?> _pickBest(
      List<String> queries, _PickOptions opts) async {
    final uniq = <String>[];
    for (final query in queries) {
      if (query.isNotEmpty && !uniq.contains(query)) uniq.add(query);
    }
    final limited = uniq.take(5).toList();

    var first = true;
    var dead = false;
    final lists = await eRunAll<List<dynamic>>(limited, (raw) async {
      final query = es(raw);
      final isFirst = first;
      first = false;
      if (dead) return const <dynamic>[];
      final reply = await _api('/api/suggest?q=${Uri.encodeComponent(query)}');
      if (reply == null && isFirst) dead = true;
      return reply != null && reply['results'] is List
          ? reply['results'] as List
          : const <dynamic>[];
    });

    final seen = <String>{};
    Map<String, dynamic>? best;
    var bestScore = -1.0;
    for (final list in lists) {
      for (final rawCandidate in eList(list)) {
        final candidate = eMap(rawCandidate);
        final id = candidate['id'];
        if (!eTruthy(id) || !seen.add(es(id))) continue;
        final score = _scoreCandidate(candidate, opts);
        if (score > bestScore) {
          bestScore = score;
          best = candidate;
        }
      }
    }
    return bestScore >= 70 ? best : null;
  }

  static double _scoreCandidate(
      Map<String, dynamic> candidate, _PickOptions opts) {
    var best = 0.0;
    final titles = <String>[
      if (eTruthy(candidate['title'])) es(candidate['title']),
      if (eTruthy(candidate['titleRomaji'])) es(candidate['titleRomaji']),
    ];
    for (final title in titles) {
      for (final name in opts.names) {
        final a = _norm(title);
        final b = _norm(name);
        if (a.isEmpty || b.isEmpty) continue;
        final contains = a.contains(b) || b.contains(a);
        final score = a == b
            ? 100.0
            : math.max(
                _tokenOverlap(a, b) * 80, contains ? 60.0 : 0.0);
        if (score > best) best = score;
      }
    }
    final startDate = eMap(candidate['startDate']);
    final candidateYear = eInt(startDate['year']);
    final targetYear = opts.year ?? 0;
    if (targetYear != 0 && candidateYear != 0) {
      final distance = (candidateYear - targetYear).abs();
      if (distance == 0) {
        best += 30;
      } else if (distance == 1) {
        best += 15;
      }
    }
    if ((opts.epCount ?? 0) != 0 &&
        eTruthy(candidate['episodes']) &&
        eInt(candidate['episodes']) == opts.epCount) {
      best += 25;
    }
    final marked = titles.any((title) => _hasSeasonMark(_norm(title)));
    if (opts.movie) {
      best += candidate['format'] == 'MOVIE' ? 20 : -30;
    } else {
      if (candidate['format'] == 'MOVIE') best -= 30;
      if (opts.season > 1) {
        if (marked) best += 10;
      } else if (marked) {
        best -= 15;
      }
    }
    return best;
  }

  static String _norm(String value) => value
      .toLowerCase()
      .replaceAll(RegExp(r'[^a-z0-9]+'), ' ')
      .trim();

  static _TokenSet _tokenSet(String text) {
    final tokens = <String>{};
    for (final part in text.split(' ')) {
      tokens.add(part);
    }
    return _TokenSet(tokens: tokens, size: tokens.length);
  }

  static double _tokenOverlap(String a, String b) {
    final setA = _tokenSet(a);
    final setB = _tokenSet(b);
    var hit = 0;
    for (final token in setA.tokens) {
      if (setB.tokens.contains(token)) hit++;
    }
    return hit / math.max(setA.size, setB.size);
  }

  static bool _hasSeasonMark(String text) => RegExp(
          r'\b(season|2nd|3rd|4th|5th|6th|part|cour|final|ii|iii|iv)\b')
      .hasMatch(text);

  /// Kitsu or AniList anime info for a `kitsu:`/`anilist:` reference.
  Future<Map<String, dynamic>?> _fetchAnimeInfo(_AnimeRef ref) async {
    if (ref.source == 'anilist') {
      final data = await ePostJson(
        'https://graphql.anilist.co',
        <String, dynamic>{
          'query':
              'query(\$id:Int){Media(id:\$id,type:ANIME){id format startDate{year} synonyms title{romaji english native}}}',
          'variables': <String, dynamic>{'id': eInt(ref.id)},
        },
        headers: <String, String>{
          'Content-Type': 'application/json',
          'Accept': 'application/json',
        },
      );
      final media =
          data is Map ? eMap(eMap(eMap(data)['data'])['Media']) : null;
      if (media == null || media.isEmpty) return null;
      final names = eMap(media['title']);
      final titles = <String>[];
      void addTitle(Object? value) {
        final text = es(value);
        if (text.isNotEmpty && !titles.contains(text)) titles.add(text);
      }

      addTitle(names['english']);
      addTitle(names['romaji']);
      for (final synonym in eList(media['synonyms'])) addTitle(synonym);
      addTitle(names['native']);
      final limited = titles.take(8).toList();
      if (limited.isEmpty) return null;
      final startDate = eMap(media['startDate']);
      return <String, dynamic>{
        'name': limited[0],
        'titles': limited,
        'year': eTruthy(startDate['year']) ? eInt(startDate['year']) : null,
        'anilistId': es(media['id']),
        'isMovie': es(media['format']).toUpperCase() == 'MOVIE',
      };
    }

    final data = await eFetchJson(
      'https://kitsu.io/api/edge/anime/${ref.id}?include=mappings',
      headers: <String, String>{'Accept': 'application/vnd.api+json'},
    );
    final attributes = data is Map
        ? eMap(eMap(data)['data'])['attributes']
        : null;
    if (attributes == null) return null;
    final attrs = eMap(attributes);
    final names = eMap(attrs['titles']);
    final titles = <String>[];
    void addTitle(Object? value) {
      final text = es(value);
      if (text.isNotEmpty && !titles.contains(text)) titles.add(text);
    }

    addTitle(names['en']);
    addTitle(names['en_us']);
    addTitle(attrs['canonicalTitle']);
    addTitle(names['en_jp']);
    addTitle(names['ja_jp']);
    for (final title in eList(attrs['abbreviatedTitles'])) addTitle(title);
    final limited = titles.take(8).toList();
    if (limited.isEmpty) return null;

    final mappings = <Map<String, dynamic>>[];
    if (data is Map) {
      for (final item in eList(eMap(data)['included'])) {
        final mapping = eMap(item);
        if (eMap(mapping['attributes'])['externalSite'] == 'anilist/anime') {
          mappings.add(mapping);
        }
      }
    }
    final startDate = es(attrs['startDate']);
    final year = eInt(startDate.length > 4 ? startDate.substring(0, 4) : startDate);
    return <String, dynamic>{
      'name': limited[0],
      'titles': limited,
      'year': year != 0 ? year : null,
      'anilistId': mappings.isEmpty
          ? null
          : es(eMap(mappings.first['attributes'])['externalId']),
      'isMovie': es(attrs['subtype']).toLowerCase() == 'movie',
    };
  }

  // ---- AniChan's own JSON API ----

  Future<Map<String, dynamic>?> _api(String path) async {
    final data = await eFetchJson('$_base$path', headers: _headers);
    return data is Map ? eMap(data) : null;
  }

  static bool _hasDub(dynamic detailRaw, dynamic infoRaw) {
    final info = eMap(infoRaw);
    if (info['dubAvailable'] == true) return true;
    final detail = eMap(detailRaw);
    final selfhost = eMap(detail['selfhost']);
    return eList(selfhost['cachedDub']).isNotEmpty;
  }

  Future<List<_Ranked>> _gather(_WatchClient client, _AniTarget target,
      List<String> cats, String category) async {
    final servers = await client.fetchServers(target.id, target.ep, cats);
    if (servers.isEmpty) return const <_Ranked>[];
    return _convertServers(servers, category);
  }

  // ---- servers to streams ----

  Future<List<_Ranked>> _convertServers(
      List<Map<String, dynamic>> servers, String category) async {
    final language = category == 'dub' ? 'English' : 'Japanese';
    final linkHeaders = <String, String>{
      'User-Agent': _userAgent,
      'Referer': '$_base/',
    };
    final streams = <_Ranked>[];
    final kiwis = <Map<String, dynamic>>[];

    for (final server in servers) {
      if (es(server['type']).toLowerCase() == 'embed' &&
          eTruthy(server['embed'])) {
        if (server['name'] == 'kiwi') kiwis.add(server);
        continue;
      }
      final streamUrl = _streamUrlOf(server);
      if (streamUrl == null) continue;
      streams.add(_mkStream(
        language,
        _isHard(server),
        _rawLabel(server),
        streamUrl,
        linkHeaders,
        _subtitlesOf(server),
      ));
    }

    final resolved = await eRunAll<List<_Ranked>>(kiwis, (raw) async {
      final server = eMap(raw);
      final kiwi = await _kiwiResolve(es(server['embed']));
      if (kiwi == null) return const <_Ranked>[];
      return <_Ranked>[
        _mkStream(
          language,
          _isHard(server),
          _rawLabel(server),
          kiwi.file,
          <String, String>{
            'User-Agent': _userAgent,
            'Referer': kiwi.referer,
          },
          const <ESubtitle>[],
        ),
      ];
    });

    final all = <_Ranked>[...streams];
    for (final reply in resolved) {
      if (reply != null) all.addAll(reply);
    }
    return all;
  }

  static bool _isHard(Map<String, dynamic> server) =>
      es(server['subType']).toLowerCase() == 'hard';

  static String? _streamUrlOf(Map<String, dynamic> server) {
    final raw = eTruthy(server['stream']) ? es(server['stream']) : '';
    if (_isHttp(raw)) return raw;
    return raw.startsWith('/') ? '$_base$raw' : null;
  }

  static String _rawLabel(Map<String, dynamic> server) {
    final base = eTruthy(server['label'])
        ? es(server['label'])
        : (eTruthy(server['name']) ? es(server['name']) : _provider);
    return base
        .replaceAll('\u2605', '')
        .replaceAll(RegExp(r'\s*\u29C9\s*\(ads\)'), '')
        .trim();
  }

  static String _prettyServer(String label) {
    final match = RegExp(r'^(\S+)(.*)$').firstMatch(label);
    const names = <String>['EchoVideo', 'VidStream', 'Zoko', 'Kaa'];
    if (match == null) return label;
    final first = (match.group(1) ?? '').toLowerCase();
    final at = names.indexWhere((name) => name.toLowerCase() == first);
    if (at < 0) return label;
    return '${names[at]}${match.group(2) ?? ''}';
  }

  static int _serverRank(String server) {
    final first = server.toLowerCase().split(RegExp(r'\s+')).first;
    final index = _serverOrder.indexOf(first);
    return index < 0 ? _serverOrder.length : index;
  }

  static List<ESubtitle> _subtitlesOf(Map<String, dynamic> server) {
    final subs = <ESubtitle>[];
    final seenLang = <String>{};
    for (final raw in eList(server['subtitles'])) {
      final sub = eMap(raw);
      final url = es(sub['url']);
      if (!_isHttp(url)) continue;
      final lang = es(sub['lang']).isNotEmpty ? es(sub['lang']) : 'English';
      if (!seenLang.add(lang)) continue;
      subs.add(ESubtitle(url: url, label: lang, language: lang));
    }
    return subs;
  }

  _Ranked _mkStream(
    String language,
    bool hard,
    String label,
    String url,
    Map<String, String> headers,
    List<ESubtitle> subtitles,
  ) {
    final server = _prettyServer(label);
    final lang = language + (hard ? ' [Hard Sub]' : '');
    final display = server.toLowerCase() == 'anichan'
        ? '$_provider • $lang'
        : '$_provider • $server • $lang';
    return _Ranked(
      EStream(
        url: url,
        label: display,
        quality: _qualityFrom(label),
        headers: headers,
        subtitles: subtitles,
      ),
      _serverRank(server),
    );
  }

  static String _qualityFrom(String label) {
    final match = RegExp(r'(2160|1440|1080|720|480|360)').firstMatch(label);
    return match == null ? 'Auto' : '${match.group(1)}p';
  }

  static List<_Ranked> _dedupeRanked(List<_Ranked> rows) {
    final seen = <String>{};
    final out = <_Ranked>[];
    for (final row in rows) {
      final url = row.stream.url;
      if (url.isEmpty || !seen.add(url)) continue;
      out.add(row);
    }
    return out;
  }

  static List<EStream> _sortRanked(List<_Ranked> rows) {
    final indexed = <MapEntry<int, _Ranked>>[
      for (var i = 0; i < rows.length; i++) MapEntry(i, rows[i])
    ];
    indexed.sort((a, b) {
      final byRank = a.value.rank - b.value.rank;
      return byRank != 0 ? byRank : a.key - b.key;
    });
    return <EStream>[for (final entry in indexed) entry.value.stream];
  }

  // ---- kiwi embeds ----

  Future<_Kwik?> _kiwiResolve(String paheUrl) async {
    final headers = <String, String>{'User-Agent': _userAgent};
    final page = await eFetch(paheUrl, headers: headers);
    if (page.isEmpty) return null;
    final match = RegExp(r'const\s+url\s*=\s*"(https?://[^"]+)"')
            .firstMatch(page) ??
        RegExp(r'"(https?://[^"]*workers\.dev[^"]*)"').firstMatch(page);
    if (match == null) return null;
    final target = (match.group(1) ?? '').replaceAll(RegExp(r'/+$'), '');
    final slug = paheUrl.replaceAll(RegExp(r'/+$'), '').split('/').last;
    final response =
        await eHttp('$target/$slug', headers: headers, followRedirects: false);
    final kwikUrl = _locationOf(response);
    if (kwikUrl == null) return null;
    return _kwikFetch(kwikUrl, paheUrl, headers);
  }

  static String? _locationOf(Map<String, dynamic> response) {
    final headers = eMap(response['headers']);
    var location = '';
    for (final entry in headers.entries) {
      if (entry.key.toLowerCase() == 'location') {
        location = es(entry.value);
        break;
      }
    }
    return _isHttp(location) ? location : null;
  }

  Future<_Kwik?> _kwikFetch(
      String kwikUrl, String paheUrl, Map<String, String> headers) async {
    final response = await eHttp(kwikUrl,
        headers: <String, String>{'Referer': paheUrl, ...headers});
    final status = eInt(response['status']);
    if (status < 200 || status >= 300) return null;
    final html = eHttpBody(response);
    return _kwikSolve(html, eHttpUrl(response, kwikUrl), headers);
  }

  Future<_Kwik?> _kwikSolve(
      String html, String pageUrl, Map<String, String> headers) async {
    final unpacked = _unpackKwik(html);
    if (unpacked == null) return _kwikPlain(html, pageUrl);
    final sourceMatch =
        RegExp(r'''source\s*=\s*["']([^"']+)["']''').firstMatch(unpacked);
    final source = sourceMatch?.group(1) ?? '';
    if (_isHttp(source)) return _Kwik(file: source, referer: pageUrl);
    final action = RegExp(r'action="([^"]+)"').firstMatch(unpacked);
    final token = RegExp(r'value="([^"]+)"').firstMatch(unpacked);
    if (action == null || token == null) return _kwikPlain(html, pageUrl);
    final location = await _kwikForm(
        action.group(1) ?? '', token.group(1) ?? '', pageUrl, headers);
    return location.isNotEmpty
        ? _Kwik(file: location, referer: pageUrl)
        : _kwikPlain(html, pageUrl);
  }

  static _Kwik? _kwikPlain(String html, String pageUrl) {
    final match =
        RegExp(r'''source\s*=\s*["']([^"']+)["']''').firstMatch(html);
    final url = match?.group(1) ?? '';
    if (_isHttp(url) && (url.contains('.m3u8') || url.contains('.mp4'))) {
      return _Kwik(file: url, referer: pageUrl);
    }
    return null;
  }

  Future<String> _kwikForm(String action, String token, String pageUrl,
      Map<String, String> headers) async {
    final response = await eHttp(
      action,
      method: 'POST',
      headers: <String, String>{
        'Referer': pageUrl,
        'Content-Type': 'application/x-www-form-urlencoded',
        ...headers,
      },
      body: '_token=${Uri.encodeComponent(token)}',
      followRedirects: false,
    );
    if (eInt(response['status']) != 302) return '';
    return _locationOf(response) ?? '';
  }

  static String? _unpackKwik(String html) {
    final at = html.indexOf('eval(function(p,a,c,k,e,');
    if (at < 0) return null;
    final end = html.indexOf('</script>', at);
    try {
      return _unpackPacked(
          end > 0 ? html.substring(at, end) : html.substring(at));
    } catch (_) {
      return null;
    }
  }

  /// Dean Edwards' P.A.C.K.E.R. unpacker.
  static String? _unpackPacked(String src) {
    final match = RegExp(
            r'''}\('([\s\S]*?)',\s*(\d+),\s*(\d+),\s*'([\s\S]*?)'\.split\('\|'\)''')
        .firstMatch(src);
    if (match == null) return null;
    final payload = (match.group(1) ?? '')
        .replaceAll(r"\'", "'")
        .replaceAll('\\\\', '\\');
    final radix = eInt(match.group(2));
    var count = eInt(match.group(3));
    final dict = (match.group(4) ?? '').split('|');
    final lookup = <String, String>{};

    String toBase(int n) {
      final digit = n % radix;
      final text = digit > 35
          ? String.fromCharCode(digit + 29)
          : digit.toRadixString(36);
      return (n < radix ? '' : toBase(n ~/ radix)) + text;
    }

    while (count > 0) {
      count--;
      final key = toBase(count);
      lookup[key] =
          count < dict.length && dict[count].isNotEmpty ? dict[count] : key;
    }
    return payload.replaceAllMapped(RegExp(r'\b\w+\b'), (m) {
      final word = m.group(0) ?? '';
      return lookup[word] ?? word;
    });
  }
}

// ---- the sealed watch client ----

class _WatchClient {
  static const List<String> _keys = <String>[
    '6be19f72',
    'wuEoOR48/o2oD14z71nB9MG2eC3T5q+uayZj5fb3Xsk=',
    '0Avpb+a3t0ihtp6DLmBkfB3wStHog0zOAhKALhnfeC4=',
  ];

  static const Object _sameKeys = Object();

  final Map<String, String> _cookies = <String, String>{};
  Future<Map<String, dynamic>?>? _sessionPromise;
  Future<List<String>?>? _keysPromise;

  Map<String, String> _headers([Map<String, String>? extra]) {
    final headers = <String, String>{
      'User-Agent': XandrilSource._userAgent,
      'Accept': 'application/json',
      'Referer': '${XandrilSource._base}/',
      'Origin': XandrilSource._base,
    };
    if (_cookies.isNotEmpty) {
      headers['Cookie'] = _cookies.entries
          .map((entry) => '${entry.key}=${entry.value}')
          .join('; ');
    }
    if (extra != null) headers.addAll(extra);
    return headers;
  }

  void _storeCookies(Map<String, dynamic> response) {
    final raw = response['cookies'];
    if (raw is Map && raw.isNotEmpty) {
      for (final entry in raw.entries) {
        _cookies[es(entry.key)] = es(entry.value);
      }
      return;
    }
    var header = es(raw);
    if (header.isEmpty) {
      for (final entry in eMap(response['headers']).entries) {
        if (entry.key.toLowerCase() == 'set-cookie') {
          header = es(entry.value);
          break;
        }
      }
    }
    if (header.isEmpty) return;
    for (final part in header.split(RegExp(r',(?=\s*[A-Za-z0-9_\-.%]+=)'))) {
      final kv = part.split(';').first.trim();
      final at = kv.indexOf('=');
      if (at > 0) _cookies[kv.substring(0, at)] = kv.substring(at + 1);
    }
  }

  Future<Map<String, dynamic>?> _session() =>
      _sessionPromise ??= _createSession();

  Future<Map<String, dynamic>?> _createSession() async {
    final response = await eHttp(
      '${XandrilSource._base}/api/watch/session',
      method: 'POST',
      headers: _headers(<String, String>{'Content-Type': 'application/json'}),
      body: '{"token":""}',
    );
    _storeCookies(response);
    final status = eInt(response['status']);
    if (status < 200 || status >= 300) return null;
    final json = _parseJson(eHttpBody(response));
    if (json is Map && eTruthy(eMap(json)['n'])) return eMap(json);
    return null;
  }

  List<int> _keyBytes(List<String> keys) =>
      eXor(eBytesFromBase64(keys[1]), eBytesFromBase64(keys[2]));

  /// null means "keep scanning", [_sameKeys] means "the current keys are
  /// right", a list means new keys were found.
  Object? _matchKeys(String text) {
    final match = RegExp(
            r'''["']([0-9a-f]{8})["'],[A-Za-z_$][\w$]*=["']([A-Za-z0-9+/=]{44})["'],[A-Za-z_$][\w$]*=["']([A-Za-z0-9+/=]{44})["']''')
        .firstMatch(text);
    if (match == null) return null;
    final key0 = match.group(1) ?? '';
    final key1 = match.group(2) ?? '';
    final key2 = match.group(3) ?? '';
    if (eBytesFromBase64(key1).length != 32 ||
        eBytesFromBase64(key2).length != 32) {
      return null;
    }
    final found = <String>[key0, key1, key2];
    var same = true;
    for (var i = 0; i < found.length; i++) {
      if (found[i] != _keys[i]) same = false;
    }
    return same ? _sameKeys : found;
  }

  Future<List<String>?> _findBundleKeys() => _keysPromise ??= _scanBundle();

  Future<List<String>?> _scanBundle() async {
    final html = await eFetch('${XandrilSource._base}/', headers: _headers());
    if (html.isEmpty) return null;
    final urls = <String>[
      for (final match
          in RegExp(r'src="(/_next/static/chunks/[^"]+\.js)"').allMatches(html))
        '${XandrilSource._base}${match.group(1)}',
    ];
    final texts = await eRunAll<String>(
        urls, (url) => eFetch(es(url), headers: _headers()));
    for (final text in texts) {
      if (text == null || text.isEmpty) continue;
      final result = _matchKeys(text);
      if (result == null) continue;
      if (identical(result, _sameKeys)) return null;
      return result as List<String>;
    }
    return null;
  }

  Map<String, dynamic>? _openSealed(
      Map<String, dynamic> sealed, String nonce, List<int> key) {
    try {
      final aesKey = _hmacSha256(key, _asciiBytes(nonce));
      final plain = _aesGcmDecrypt(
        aesKey,
        eBytesFromBase64(es(sealed['i'])),
        eBytesFromBase64(es(sealed['d'])),
      );
      if (plain == null) return null;
      final decoded = _parseJson(_utf8Decode(plain));
      return decoded is Map ? eMap(decoded) : null;
    } catch (_) {
      return null;
    }
  }

  Future<Map<String, dynamic>> _unseal(dynamic raw, String nonce) async {
    final sealed = eMap(raw);
    if (sealed['v'] == 1) {
      final opened = _openSealed(sealed, nonce, _keyBytes(_keys));
      if (opened != null) return opened;
      final found = await _findBundleKeys();
      final again =
          found == null ? null : _openSealed(sealed, nonce, _keyBytes(found));
      return again ?? <String, dynamic>{'servers': <dynamic>[]};
    }
    final servers = sealed['servers'];
    return servers is List && servers.isNotEmpty
        ? sealed
        : <String, dynamic>{'servers': <dynamic>[]};
  }

  Future<Map<String, dynamic>> _load(
      String anilistId, int ep, String cat, String tier) async {
    final session = await _session();
    if (session == null) return <String, dynamic>{'servers': <dynamic>[]};
    final url = '${XandrilSource._base}/api/watch/servers'
        '?anilistId=$anilistId&ep=$ep&category=$cat&tier=$tier';
    final data = await eFetchJson(
      url,
      headers: _headers(<String, String>{'X-Wk': _keys[0]}),
    );
    return _unseal(data, es(session['n']));
  }

  Future<List<Map<String, dynamic>>> _downloads(
      String anilistId, int ep, String firstCat) async {
    await _session();
    final response = await eHttp(
      '${XandrilSource._base}/api/watch/ext-downloads'
      '?anilistId=$anilistId&ep=$ep',
      headers: _headers(),
    );
    final status = eInt(response['status']);
    if (status < 200 || status >= 300) {
      return const <Map<String, dynamic>>[];
    }
    final json = _parseJson(eHttpBody(response));
    if (json is! Map) return const <Map<String, dynamic>>[];
    final payload = eMap(json);
    final kiwi = payload['kiwi'] is Map ? eMap(payload['kiwi']) : null;
    final bucket = kiwi == null
        ? null
        : (firstCat == 'dub' ? kiwi['dub'] : kiwi['sub']);
    final out = <Map<String, dynamic>>[];
    if (bucket is Map) {
      for (final entry in eMap(bucket).entries) {
        final url = entry.value;
        if (url is String && _isHttp(url)) {
          out.add(<String, dynamic>{
            'name': 'kiwi',
            'label': 'Kiwi ${entry.key}',
            'type': 'embed',
            'embed': url,
            'subType': 'soft',
          });
        }
      }
    }
    return out;
  }

  static String _serverKey(Map<String, dynamic> server) =>
      server['type'] == 'embed'
          ? <String>[
              es(server['name']),
              es(server['label']),
              es(server['embed']),
            ].join('|')
          : <String>[
              es(server['name']),
              es(server['label']),
              es(server['subType']),
            ].join('|');

  Future<List<Map<String, dynamic>>> fetchServers(
      String anilistId, int ep, List<String> cats) async {
    final specs = <Object?>[];
    for (final cat in cats) {
      specs.add(<String, String>{'cat': cat, 'tier': 'fast'});
      specs.add(<String, String>{'cat': cat, 'tier': 'rest'});
    }
    specs.add(null);

    final replies = await eRunAll<dynamic>(specs, (raw) async {
      if (raw == null) return _downloads(anilistId, ep, cats.first);
      final spec = eMap(raw);
      return _load(anilistId, ep, es(spec['cat']), es(spec['tier']));
    });

    final merged = <Map<String, dynamic>>[];
    final seen = <String>{};
    for (var slot = 0; slot < replies.length - 1; slot++) {
      final cat = cats[slot ~/ 2];
      final reply = replies[slot];
      for (final rawServer
          in reply is Map ? eList(reply['servers']) : const <dynamic>[]) {
        if (rawServer is! Map) continue;
        final server = eMap(rawServer);
        if (cat == 'hsub' &&
            !eTruthy(server['subType']) &&
            server['type'] == 'hls') {
          server['subType'] = 'hard';
        }
        if (!seen.add(_serverKey(server))) continue;
        merged.add(server);
      }
    }
    final last = replies.isEmpty ? null : replies.last;
    if (last is List) {
      for (final rawServer in last) {
        if (rawServer is Map) merged.add(eMap(rawServer));
      }
    } else if (last is Map) {
      merged.add(eMap(last));
    }
    return merged;
  }
}

// ---- shared small models ----

class _AnimeRef {
  const _AnimeRef({required this.source, required this.id, this.episode});

  final String source;
  final String id;
  final String? episode;
}

class _AniTarget {
  const _AniTarget({required this.id, required this.ep});

  final String id;
  final int ep;
}

class _PickOptions {
  const _PickOptions({
    required this.names,
    this.year,
    this.epCount,
    this.season = 0,
    this.movie = false,
  });

  final List<String> names;
  final int? year;
  final int? epCount;
  final int season;
  final bool movie;
}

class _TokenSet {
  const _TokenSet({required this.tokens, required this.size});

  final Set<String> tokens;
  final int size;
}

class _Ranked {
  const _Ranked(this.stream, this.rank);

  final EStream stream;
  final int rank;
}

class _Kwik {
  const _Kwik({required this.file, required this.referer});

  final String file;
  final String referer;
}

// ---- crypto and byte helpers ----
//
// SHA-256, HMAC-SHA256 and AES-256-GCM decryption, ported from the source's
// own pure-JS implementations so the sealed server list can be opened.

bool _isHttp(String value) => value.startsWith('http');

dynamic _parseJson(String text) {
  if (text.trim().isEmpty) return null;
  try {
    return jsonDecode(text);
  } catch (_) {
    return null;
  }
}

int _u32(int value) => value & 0xffffffff;

int _rotr(int x, int n) => _u32((x >> n) | (x << (32 - n)));

int _getU32(List<int> buf, int off) => _u32((buf[off] << 24) |
    (buf[off + 1] << 16) |
    (buf[off + 2] << 8) |
    buf[off + 3]);

void _putU32(List<int> buf, int off, int value) {
  buf[off] = (value >> 24) & 0xff;
  buf[off + 1] = (value >> 16) & 0xff;
  buf[off + 2] = (value >> 8) & 0xff;
  buf[off + 3] = value & 0xff;
}

List<int> _sha256(List<int> data) {
  const k = <int>[
    0x428a2f98, 0x71374491, 0xb5c0fbcf, 0xe9b5dba5, 0x3956c25b, 0x59f111f1,
    0x923f82a4, 0xab1c5ed5, 0xd807aa98, 0x12835b01, 0x243185be, 0x550c7dc3,
    0x72be5d74, 0x80deb1fe, 0x9bdc06a7, 0xc19bf174, 0xe49b69c1, 0xefbe4786,
    0x0fc19dc6, 0x240ca1cc, 0x2de92c6f, 0x4a7484aa, 0x5cb0a9dc, 0x76f988da,
    0x983e5152, 0xa831c66d, 0xb00327c8, 0xbf597fc7, 0xc6e00bf3, 0xd5a79147,
    0x06ca6351, 0x14292967, 0x27b70a85, 0x2e1b2138, 0x4d2c6dfc, 0x53380d13,
    0x650a7354, 0x766a0abb, 0x81c2c92e, 0x92722c85, 0xa2bfe8a1, 0xa81a664b,
    0xc24b8b70, 0xc76c51a3, 0xd192e819, 0xd6990624, 0xf40e3585, 0x106aa070,
    0x19a4c116, 0x1e376c08, 0x2748774c, 0x34b0bcb5, 0x391c0cb3, 0x4ed8aa4a,
    0x5b9cca4f, 0x682e6ff3, 0x748f82ee, 0x78a5636f, 0x84c87814, 0x8cc70208,
    0x90befffa, 0xa4506ceb, 0xbef9a3f7, 0xc67178f2,
  ];
  final h = <int>[
    0x6a09e667,
    0xbb67ae85,
    0x3c6ef372,
    0xa54ff53a,
    0x510e527f,
    0x9b05688c,
    0x1f83d9ab,
    0x5be0cd19,
  ];
  final len = data.length;
  final total = ((len + 9 + 63) >> 6) << 6;
  final buf = List<int>.filled(total, 0);
  buf.setRange(0, len, data);
  buf[len] = 0x80;
  _putU32(buf, total - 8, len ~/ 0x20000000);
  _putU32(buf, total - 4, (len << 3) & 0xffffffff);
  final w = List<int>.filled(64, 0);
  for (var off = 0; off < total; off += 64) {
    for (var i = 0; i < 16; i++) {
      w[i] = _getU32(buf, off + i * 4);
    }
    for (var i = 16; i < 64; i++) {
      final x = w[i - 15];
      final y = w[i - 2];
      final s0 = _rotr(x, 7) ^ _rotr(x, 18) ^ (x >> 3);
      final s1 = _rotr(y, 17) ^ _rotr(y, 19) ^ (y >> 10);
      w[i] = _u32(w[i - 16] + s0 + w[i - 7] + s1);
    }
    var a = h[0];
    var b = h[1];
    var c = h[2];
    var d = h[3];
    var e = h[4];
    var f = h[5];
    var g = h[6];
    var hh = h[7];
    for (var i = 0; i < 64; i++) {
      final s1 = _rotr(e, 6) ^ _rotr(e, 11) ^ _rotr(e, 25);
      final ch = (e & f) ^ ((~e) & g);
      final t1 = _u32(hh + s1 + ch + k[i] + w[i]);
      final s0 = _rotr(a, 2) ^ _rotr(a, 13) ^ _rotr(a, 22);
      final maj = (a & b) ^ (a & c) ^ (b & c);
      final t2 = _u32(s0 + maj);
      hh = g;
      g = f;
      f = e;
      e = _u32(d + t1);
      d = c;
      c = b;
      b = a;
      a = _u32(t1 + t2);
    }
    h[0] = _u32(h[0] + a);
    h[1] = _u32(h[1] + b);
    h[2] = _u32(h[2] + c);
    h[3] = _u32(h[3] + d);
    h[4] = _u32(h[4] + e);
    h[5] = _u32(h[5] + f);
    h[6] = _u32(h[6] + g);
    h[7] = _u32(h[7] + hh);
  }
  final out = List<int>.filled(32, 0);
  for (var i = 0; i < 8; i++) {
    _putU32(out, i * 4, h[i]);
  }
  return out;
}

List<int> _hmacSha256(List<int> key, List<int> msg) {
  final k = key.length > 64 ? _sha256(key) : key;
  final ipad = List<int>.filled(64 + msg.length, 0);
  final opad = List<int>.filled(96, 0);
  for (var i = 0; i < 64; i++) {
    final kb = i < k.length ? k[i] : 0;
    ipad[i] = kb ^ 0x36;
    opad[i] = kb ^ 0x5c;
  }
  ipad.setRange(64, 64 + msg.length, msg);
  opad.setRange(64, 96, _sha256(ipad));
  return _sha256(opad);
}

List<int> _asciiBytes(String text) =>
    <int>[for (var i = 0; i < text.length; i++) text.codeUnitAt(i) & 0xff];

String _utf8Decode(List<int> bytes) {
  try {
    return utf8.decode(bytes);
  } catch (_) {
    return String.fromCharCodes(bytes);
  }
}

int _rotl8(int x, int s) => ((x << s) | (x >> (8 - s))) & 0xff;

int _xtime(int x) => ((x << 1) ^ ((x & 0x80) != 0 ? 0x1b : 0)) & 0xff;

final List<int> _aesSbox = _buildSbox();

List<int> _buildSbox() {
  final sbox = List<int>.filled(256, 0);
  var p = 1;
  var q = 1;
  do {
    p = (p ^ (p << 1) ^ ((p & 0x80) != 0 ? 0x11b : 0)) & 0xff;
    q ^= (q << 1) & 0xff;
    q ^= (q << 2) & 0xff;
    q ^= (q << 4) & 0xff;
    if ((q & 0x80) != 0) q ^= 0x09;
    sbox[p] =
        (q ^ _rotl8(q, 1) ^ _rotl8(q, 2) ^ _rotl8(q, 3) ^ _rotl8(q, 4) ^ 0x63) &
            0xff;
  } while (p != 1);
  sbox[0] = 0x63;
  return sbox;
}

List<int> _aesExpandKey(List<int> key) {
  final w = List<int>.filled(240, 0);
  w.setRange(0, key.length, key);
  var rcon = 1;
  for (var i = 8; i < 60; i++) {
    var t0 = w[i * 4 - 4];
    var t1 = w[i * 4 - 3];
    var t2 = w[i * 4 - 2];
    var t3 = w[i * 4 - 1];
    if (i % 8 == 0) {
      final r = t0;
      t0 = _aesSbox[t1] ^ rcon;
      t1 = _aesSbox[t2];
      t2 = _aesSbox[t3];
      t3 = _aesSbox[r];
      rcon = _xtime(rcon);
    } else if (i % 8 == 4) {
      t0 = _aesSbox[t0];
      t1 = _aesSbox[t1];
      t2 = _aesSbox[t2];
      t3 = _aesSbox[t3];
    }
    w[i * 4] = w[i * 4 - 32] ^ t0;
    w[i * 4 + 1] = w[i * 4 - 31] ^ t1;
    w[i * 4 + 2] = w[i * 4 - 30] ^ t2;
    w[i * 4 + 3] = w[i * 4 - 29] ^ t3;
  }
  return w;
}

List<int> _aesEncryptBlock(List<int> w, List<int> input) {
  final s = List<int>.filled(16, 0);
  final t = List<int>.filled(16, 0);
  for (var i = 0; i < 16; i++) {
    s[i] = input[i] ^ w[i];
  }
  for (var round = 1; round <= 14; round++) {
    for (var c = 0; c < 4; c++) {
      for (var r = 0; r < 4; r++) {
        t[r + 4 * c] = _aesSbox[s[r + 4 * ((c + r) & 3)]];
      }
    }
    if (round < 14) {
      for (var c = 0; c < 4; c++) {
        final a0 = t[c * 4];
        final a1 = t[c * 4 + 1];
        final a2 = t[c * 4 + 2];
        final a3 = t[c * 4 + 3];
        final x0 = _xtime(a0);
        final x1 = _xtime(a1);
        final x2 = _xtime(a2);
        final x3 = _xtime(a3);
        t[c * 4] = x0 ^ x1 ^ a1 ^ a2 ^ a3;
        t[c * 4 + 1] = a0 ^ x1 ^ x2 ^ a2 ^ a3;
        t[c * 4 + 2] = a0 ^ a1 ^ x2 ^ x3 ^ a3;
        t[c * 4 + 3] = x0 ^ a0 ^ a1 ^ a2 ^ x3;
      }
    }
    for (var i = 0; i < 16; i++) {
      s[i] = t[i] ^ w[round * 16 + i];
    }
  }
  return s;
}

/// AES-256-GCM's counter-mode decryption (the tag is not checked, as in the
/// source).
List<int>? _aesGcmDecrypt(List<int> key, List<int> iv, List<int> data) {
  if (key.length != 32 || iv.length != 12 || data.length < 16) return null;
  final w = _aesExpandKey(key);
  final n = data.length - 16;
  final out = List<int>.filled(n, 0);
  final ctr = List<int>.filled(16, 0);
  ctr.setRange(0, iv.length, iv);
  var counter = 2;
  for (var off = 0; off < n; off += 16) {
    ctr[12] = (counter >> 24) & 0xff;
    ctr[13] = (counter >> 16) & 0xff;
    ctr[14] = (counter >> 8) & 0xff;
    ctr[15] = counter & 0xff;
    counter = (counter + 1) & 0xffffffff;
    final keyStream = _aesEncryptBlock(w, ctr);
    final end = math.min(16, n - off);
    for (var i = 0; i < end; i++) {
      out[off + i] = data[off + i] ^ keyStream[i];
    }
  }
  return out;
}
