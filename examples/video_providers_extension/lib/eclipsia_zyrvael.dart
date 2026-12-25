// Anikoto, ported from the Eclipsia CloudStream source `zyrvael.js`.
//
// Searches anikoto.cz by the TMDB title (or the kitsu/anilist reference),
// picks the closest anime entry, resolves the right season and episode, then
// asks every server for a player url and extracts its HLS master url (the
// encrypted `enc` payload is AES-256-CBC decrypted locally).

import 'dart:convert';
import 'dart:math' as math;

import 'eclipsia_framework.dart';

class ZyrvaelSource extends ESiteSource {
  @override
  String get id => 'zyrvael';

  @override
  String get name => 'Zyrvael.';

  @override
  String get siteUrl => 'https://anikoto.cz';

  static const String _base = 'https://anikoto.cz';
  static const String _tmdbApi = 'https://api.themoviedb.org/3';
  static const String _tmdbKey = '307b7b8ef035c6aa336900aef4e203bd';
  static const String _ua =
      'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 '
      '(KHTML, like Gecko) Chrome/157.0.0.0 Safari/537.36';
  static const Map<String, String> _headers = <String, String>{
    'User-Agent': _ua,
    'Referer': '$_base/',
  };
  static const Map<String, String> _ajaxHeaders = <String, String>{
    'User-Agent': _ua,
    'Referer': '$_base/',
    'X-Requested-With': 'XMLHttpRequest',
  };
  static const String _b64 =
      'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/';

  /// Accented latin letters and their base letter, for title folding.
  static const List<List<String>> _fold = <List<String>>[
    <String>['a', 'àáâãäåāăą'],
    <String>['c', 'çćĉċč'],
    <String>['d', 'ď'],
    <String>['e', 'èéêëēĕėęě'],
    <String>['g', 'ĝğġģ'],
    <String>['h', 'ĥ'],
    <String>['i', 'ìíîïĩīĭį'],
    <String>['j', 'ĵ'],
    <String>['k', 'ķ'],
    <String>['l', 'ĺļľ'],
    <String>['n', 'ñńņň'],
    <String>['o', 'òóôõöōŏő'],
    <String>['r', 'ŕŗř'],
    <String>['s', 'śŝşš'],
    <String>['t', 'ţť'],
    <String>['u', 'ùúûüũūŭůűų'],
    <String>['w', 'ŵ'],
    <String>['y', 'ýÿŷ'],
    <String>['z', 'źżž'],
  ];

  static final List<int> _sbox = List<int>.filled(256, 0);
  static final List<int> _invSbox = List<int>.filled(256, 0);
  static final Map<String, String> _folded = <String, String>{};
  static bool _tablesReady = false;

  @override
  Future<List<EStream>> streams(EQuery query) => guard(() async {
        _ensureTables();
        final mediaType = _mediaTypeOf(query.mediaType);
        var season = query.season;
        var episode = query.episode;
        final animeRef = _animeRefOf(query.tmdbId);
        if (animeRef != null) {
          season = 1;
          final refEpisodeText = animeRef.episode;
          if (eTruthy(refEpisodeText)) {
            episode = eInt(refEpisodeText);
          } else {
            episode = episode != 0 ? episode : 1;
          }
          if (episode < 1) return const <EStream>[];
        }
        final type = animeRef != null ? 'tv' : mediaType;
        if (animeRef == null &&
            !RegExp(r'^\d+$').hasMatch(query.tmdbId)) {
          return const <EStream>[];
        }
        if (type != 'movie' && type != 'tv') return const <EStream>[];
        if (type == 'tv' && (season <= 0 || episode <= 0)) {
          return const <EStream>[];
        }
        final q = _Query(
          query.tmdbId,
          type,
          type == 'tv' ? season : 1,
          type == 'tv' ? episode : 1,
        );
        const set = _Settings();

        final meta =
            await _fetchTmdbMetadata(q.id, q.mediaType, q.season, animeRef, q);
        if (meta == null || es(meta['title']).isEmpty) {
          return const <EStream>[];
        }
        final candidates = await _findCandidates(meta);
        if (candidates.isEmpty) return const <EStream>[];
        final matched = _pickBestCandidate(candidates, meta, q.season);
        if (matched == null || matched.id.isEmpty) return const <EStream>[];
        final seasonAnimeId = await _resolveTargetSeasonId(
            matched.id,
            q.season,
            meta['seasonName'] == null ? null : es(meta['seasonName']));
        final episodes = await _fetchEpisodeList(seasonAnimeId);
        if (episodes.isEmpty) return const <EStream>[];
        return _loadStreams(episodes, meta, q.episode, set);
      });

  // ---- tmdb / anime metadata ----

  Future<Map<String, dynamic>?> _fetchTmdbMetadata(
      String id, String type, int targetSeason, _AnimeRef? animeRef,
      _Query q) async {
    if (animeRef != null) {
      final info = await _fetchAnimeInfo(animeRef);
      if (info == null) return null;
      if (info['isMovie'] == true) q.episode = 1;
      final titles = <String>[
        for (final raw in eList(info['titles'])) es(raw)
      ];
      return <String, dynamic>{
        'kind': info['isMovie'] == true ? 'movie' : 'tv',
        'title': info['name'],
        'originalTitle': titles.length > 1 ? titles[1] : null,
        'alternateTitles': titles.skip(2).toList(),
        'seasonName': null,
        'absoluteOffset': 0,
      };
    }
    final endpoint = type == 'movie' ? 'movie' : 'tv';
    final url = '$_tmdbApi/$endpoint/$id'
        '?api_key=$_tmdbKey&append_to_response=alternative_titles';
    final data = await _fetchJson(url, _headers);
    if (data == null) return null;
    final details = eMap(data);
    final genreIds = <int>[
      for (final raw in eList(details['genres'])) eInt(eMap(raw)['id'])
    ];
    final originCountries = <String>[
      for (final raw in eList(details['origin_country'])) es(raw)
    ];
    // Only anime: the animation genre or a Japanese origin.
    if (!genreIds.contains(16) && !originCountries.contains('JP')) {
      return null;
    }
    final title = endpoint == 'tv' ? details['name'] : details['title'];
    final origTitle =
        endpoint == 'tv' ? details['original_name'] : details['original_title'];
    final alt = eMap(details['alternative_titles']);
    final altList = _jsOr(_jsOr(alt['results'], alt['titles']),
        const <dynamic>[]);
    final altTitles = <String>[
      for (final raw in eList(altList))
        _decodeEntities(es(eMap(raw)['title']))
    ];
    var absoluteOffset = 0;
    String? seasonName;
    if (endpoint == 'tv' && targetSeason > 0) {
      for (final raw in eList(details['seasons'])) {
        final season = eMap(raw);
        final number = eInt(season['season_number']);
        if (number > 0 && number < targetSeason) {
          absoluteOffset += eInt(season['episode_count']);
        }
        if (number == targetSeason) seasonName = es(season['name']);
      }
    }
    return <String, dynamic>{
      'kind': endpoint,
      'title': _decodeEntities(es(title)),
      'originalTitle': eTruthy(origTitle) ? _decodeEntities(es(origTitle)) : null,
      'alternateTitles': altTitles,
      'seasonName': seasonName,
      'absoluteOffset': absoluteOffset,
    };
  }

  /// Kitsu or AniList metadata for an anime reference, or null.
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
      final media = eMap(eMap(eMap(data)['data'])['Media']);
      if (media.isEmpty) return null;
      final names = eMap(media['title']);
      final titles = <String>[];
      for (final raw in <dynamic>[
        names['english'],
        names['romaji'],
        ...eList(media['synonyms']),
        names['native'],
      ]) {
        final title = es(raw);
        if (title.isNotEmpty && !titles.contains(title)) titles.add(title);
      }
      final kept = titles.take(8).toList();
      if (kept.isEmpty) return null;
      final startDate = eMap(media['startDate']);
      final year = eTruthy(media['startDate']) ? eInt(startDate['year']) : 0;
      return <String, dynamic>{
        'name': kept[0],
        'titles': kept,
        'year': year == 0 ? null : year,
        'anilistId': es(media['id']),
        'isMovie': eLower(media['format']) == 'movie',
      };
    }
    final data = await _fetchJson(
        'https://kitsu.io/api/edge/anime/${ref.id}?include=mappings',
        <String, String>{'Accept': 'application/vnd.api+json'});
    final attributes = eMap(eMap(eMap(data)['data'])['attributes']);
    if (attributes.isEmpty) return null;
    final map = eMap(attributes['titles']);
    final titles = <String>[];
    for (final raw in <dynamic>[
      map['en'],
      map['en_us'],
      attributes['canonicalTitle'],
      map['en_jp'],
      map['ja_jp'],
      ...eList(attributes['abbreviatedTitles']),
    ]) {
      final title = es(raw);
      if (title.isNotEmpty && !titles.contains(title)) titles.add(title);
    }
    final kept = titles.take(8).toList();
    if (kept.isEmpty) return null;
    final mappings = <Map<String, dynamic>>[];
    for (final raw in eList(eMap(data)['included'])) {
      final item = eMap(raw);
      if (item['attributes'] is! Map) continue;
      if (es(eMap(item['attributes'])['externalSite']) == 'anilist/anime') {
        mappings.add(item);
      }
    }
    final startYear = eInt(eSlice(es(attributes['startDate']), 0, 4));
    return <String, dynamic>{
      'name': kept[0],
      'titles': kept,
      'year': startYear == 0 ? null : startYear,
      'anilistId': mappings.isEmpty
          ? null
          : es(eMap(mappings[0]['attributes'])['externalId']),
      'isMovie': eLower(attributes['subtype']) == 'movie',
    };
  }

  // ---- search ----

  Future<List<_Hit>> _searchAnikoto(String query) async {
    try {
      if (query.trim().isEmpty) return const <_Hit>[];
      final term = Uri.encodeComponent(query.trim());
      final html = await _fetchText('$_base/filter?keyword=$term', _headers);
      if (html != null) {
        final matches = RegExp(
                r'<div class="item [\s\S]*?<div class="ani poster tip" data-tip="(\d+)"[\s\S]*?<a class="name d-title" href="([^"]+)"(?:\s+data-jp="([^"]*)")?[^>]*>([\s\S]*?)</a>',
                caseSensitive: false)
            .allMatches(html)
            .toList();
        if (matches.isNotEmpty) {
          return <_Hit>[
            for (final match in matches)
              _Hit(
                id: es(match.group(1)),
                url: es(match.group(2)),
                jpTitle: eTruthy(match.group(3))
                    ? _decodeEntities(es(match.group(3)).trim())
                    : null,
                title: _decodeEntities(
                    es(match.group(4)).replaceAll(RegExp('<[^>]+>'), '').trim()),
              )
          ];
        }
      }
      final json =
          await _fetchJson('$_base/ajax/anime/search?keyword=$term', _ajaxHeaders);
      final result = es(eMap(eMap(json)['result'])['html']);
      final matches = RegExp(
              r'<a class="item" href="([^"]+)"[\s\S]*?<div class="name d-title"[^>]*>([\s\S]*?)</div>',
              caseSensitive: false)
          .allMatches(result);
      return <_Hit>[
        for (final match in matches)
          _Hit(
            id: '',
            url: es(match.group(1)),
            title: _decodeEntities(
                es(match.group(2)).replaceAll(RegExp('<[^>]+>'), '').trim()),
          )
      ];
    } catch (_) {
      return const <_Hit>[];
    }
  }

  /// The first query whose search returns something, or null.
  Future<List<_Hit>?> _firstHit(
      List<String> list, Future<List<_Hit>> Function(String) fn) async {
    final results = await eRunAll<List<_Hit>>(list, (raw) => fn(raw as String));
    for (final result in results) {
      if (result != null && result.isNotEmpty) return result;
    }
    return null;
  }

  Future<List<_Hit>> _findCandidates(Map<String, dynamic> meta) async {
    final list = await _firstHit(_searchQueriesOf(meta), _searchAnikoto);
    return list ?? const <_Hit>[];
  }

  static List<String> _searchQueriesOf(Map<String, dynamic> meta) {
    final title = es(meta['title']);
    final original = es(meta['originalTitle']);
    final list = <String>[
      title,
      original,
      title.contains(':') ? title.split(':')[0].trim() : '',
      title.contains('-') ? title.split('-')[0].trim() : '',
      original.contains(':') ? original.split(':')[0].trim() : '',
      for (final raw in eList(meta['alternateTitles'])) es(raw),
    ];
    return list
        .where((item) => item.trim().isNotEmpty)
        .take(8)
        .toList();
  }

  // ---- seasons / episodes / servers ----

  Future<String?> _resolveAnimeIdFromUrl(String pageUrl) async {
    final html = await _fetchText(pageUrl, _headers);
    final match =
        html == null ? null : RegExp(r'data-id="(\d+)"').firstMatch(html);
    return match == null ? null : match.group(1);
  }

  Future<List<_Season>> _fetchAnimeSeasons(String animeId) async {
    try {
      final json = await _fetchJson(
          '$_base/api/seasons/${Uri.encodeComponent(animeId)}', _ajaxHeaders);
      final html = es(eMap(json)['result']);
      final matches = RegExp(
              r'<div class="swiper-slide season (active)?">[\s\S]*?<a href="([^"]+)"[^>]*>[\s\S]*?<div class="name"[^>]*>([\s\S]*?)</div>',
              caseSensitive: false)
          .allMatches(html);
      return <_Season>[
        for (final match in matches)
          _Season(
            active: eTruthy(match.group(1)),
            url: es(match.group(2)),
            name: _decodeEntities(es(match.group(3)).trim()),
          )
      ];
    } catch (_) {
      return const <_Season>[];
    }
  }

  Future<List<_EpisodeEntry>> _fetchEpisodeList(String animeId) async {
    try {
      final json = await _fetchJson(
          '$_base/ajax/episode/list/${Uri.encodeComponent(animeId)}',
          _ajaxHeaders);
      final html = es(eMap(json)['result']);
      final matches = RegExp(
              r'<a[^>]+data-id="(\d+)"[^>]+data-num="(\d+)"[^>]+data-ids="([^"]+)"(?:[^>]*data-mal="(\d+)")?[^>]*>(?:<b>(\d+)</b>)?(?:\s*<span[^>]*class="d-title"[^>]*>([^<]*)</span>)?',
              caseSensitive: false)
          .allMatches(html);
      return <_EpisodeEntry>[
        for (final match in matches)
          _EpisodeEntry(
            id: es(match.group(1)),
            num: eInt(match.group(2)),
            dataIds: es(match.group(3)),
          )
      ];
    } catch (_) {
      return const <_EpisodeEntry>[];
    }
  }

  Future<List<_ServerEntry>> _fetchServerList(String dataIds) async {
    try {
      final json = await _fetchJson(
          '$_base/ajax/server/list?servers=${Uri.encodeComponent(dataIds)}',
          _ajaxHeaders);
      final html = es(eMap(json)['result']);
      final blocks = RegExp(r'<div class="type" data-type="(sub|dub)">([\s\S]*?)</div>',
              caseSensitive: false)
          .allMatches(html);
      final servers = <_ServerEntry>[];
      for (final block in blocks) {
        final items = RegExp(r'<li[^>]*data-link-id="([^"]+)"[^>]*>([\s\S]*?)</li>',
                caseSensitive: false)
            .allMatches(es(block.group(2)));
        for (final item in items) {
          servers.add(_ServerEntry(
            type: es(block.group(1)),
            linkId: es(item.group(1)),
            serverName: _decodeEntities(
                es(item.group(2)).replaceAll(RegExp('<[^>]+>'), '').trim()),
          ));
        }
      }
      return servers;
    } catch (_) {
      return const <_ServerEntry>[];
    }
  }

  Future<String?> _fetchPlayerUrl(String linkId) async {
    try {
      final json = await _fetchJson(
          '$_base/ajax/server?get=${Uri.encodeComponent(linkId)}',
          _ajaxHeaders);
      final url = es(eMap(eMap(json)['result'])['url']);
      return url.isEmpty ? null : url;
    } catch (_) {
      return null;
    }
  }

  Future<String> _resolveTargetSeasonId(
      String baseAnimeId, int seasonNumber, String? seasonName) async {
    if (seasonNumber <= 1) return baseAnimeId;
    final seasons = await _fetchAnimeSeasons(baseAnimeId);
    if (seasons.isEmpty) return baseAnimeId;
    _Season? matched;
    for (final season in seasons) {
      if (matched != null) break;
      if (_parseSeasonNumber(season.name) == seasonNumber) matched = season;
    }
    if (matched == null && eTruthy(seasonName)) {
      final normalizedTarget = _normalizeTitle(seasonName);
      for (final season in seasons) {
        if (matched != null) break;
        final name = _normalizeTitle(season.name);
        if (name.contains(normalizedTarget) ||
            normalizedTarget.contains(name)) {
          matched = season;
        }
      }
    }
    if (matched == null) return baseAnimeId;
    final resolvedId = await _resolveAnimeIdFromUrl(matched.url);
    return eTruthy(resolvedId) ? resolvedId! : baseAnimeId;
  }

  static _EpisodeEntry? _resolveTargetEpisode(
      List<_EpisodeEntry> episodes, int episodeNumber, int absoluteOffset) {
    if (episodes.isEmpty) return null;
    final target = episodeNumber > 0 ? episodeNumber : 1;
    for (final episode in episodes) {
      if (episode.num == target) return episode;
    }
    if (absoluteOffset > 0) {
      for (final episode in episodes) {
        if (episode.num == absoluteOffset + target) return episode;
      }
    }
    if (target > episodes.length) return null;
    return episodes[target - 1];
  }

  // ---- streams ----

  Future<List<EStream>> _loadStreams(List<_EpisodeEntry> episodes,
      Map<String, dynamic> meta, int targetEpisode, _Settings set) async {
    final matched = _resolveTargetEpisode(
        episodes, targetEpisode, eInt(meta['absoluteOffset']));
    if (matched == null || matched.dataIds.isEmpty) {
      return const <EStream>[];
    }
    final allServers = await _fetchServerList(matched.dataIds);
    if (allServers.isEmpty) return const <EStream>[];
    final results = await eRunAll<EStream>(
        _eligibleServersOf(allServers, set),
        (raw) => _extractStreamFromServer(raw as _ServerEntry));
    final streams = <EStream>[
      for (final stream in results)
        if (stream != null &&
            stream.url.isNotEmpty &&
            !(stream.quality == '1080p' && !set.enable1080) &&
            !(stream.quality == '720p' && !set.enable720))
          stream
    ];
    return _dedupeStreamsByUrl(streams);
  }

  Future<EStream?> _extractStreamFromServer(_ServerEntry server) async {
    try {
      final playerUrl = await _fetchPlayerUrl(server.linkId);
      if (!eTruthy(playerUrl)) return null;
      final player = playerUrl!;
      final playerHtml = await _fetchText(
          player, _copy(_headers, <String, String>{'Referer': '$_base/'}));
      if (!eTruthy(playerHtml)) return null;
      final dataId = RegExp(r'data-id="(\d+)"').firstMatch(playerHtml!);
      if (dataId == null) return null;
      final playerOrigin = _originOf(player);
      if (playerOrigin.isEmpty) return null;
      final sParam = _jsOr(_queryParam(player, 's'), 'tcdn');
      final sourcesUrl = '$playerOrigin/stream/getSourcesNew'
          '?id=${dataId.group(1)}&s=${Uri.encodeComponent(es(sParam))}';
      final sourcesJson = await _fetchJson(
          sourcesUrl,
          _copy(_headers, <String, String>{
            'Referer': player,
            'X-Requested-With': 'XMLHttpRequest',
          }));
      if (sourcesJson == null) return null;
      final sources = eMap(sourcesJson);
      dynamic masterUrl = eMap(sources['sources'])['file'];
      if (!eTruthy(masterUrl) && eTruthy(sources['enc'])) {
        final decrypted = _decryptAesCbc(es(sources['enc']));
        masterUrl = decrypted is Map ? decrypted['file'] : null;
      }
      if (masterUrl is! String || masterUrl.isEmpty) return null;
      var url = masterUrl;
      if (url.contains('fetch.nexabloom.top')) {
        url = url.replaceAll('fetch.nexabloom.top', 'ncdn.imgnex.top');
      }
      final subtitles = <ESubtitle>[];
      for (final raw in eList(sources['tracks'])) {
        final track = eMap(raw);
        final file = es(track['file']);
        if (file.isEmpty) continue;
        final label = es(track['label']);
        subtitles.add(ESubtitle(
          url: file,
          label: label.isEmpty ? 'Subtitles' : label,
          language: label.isEmpty ? 'Unknown' : label,
        ));
      }
      final langName = server.type == 'dub' ? 'English' : 'Japanese';
      return EStream(
        url: url,
        label: 'Anikoto \u2022 $langName \u2022 ${server.serverName}',
        quality: '1080p',
        headers: <String, String>{
          'Referer': '$playerOrigin/',
          'Origin': playerOrigin,
        },
        subtitles: subtitles,
      );
    } catch (_) {
      return null;
    }
  }

  static List<_ServerEntry> _eligibleServersOf(
      List<_ServerEntry> servers, _Settings set) {
    final allowed = <_ServerEntry>[
      for (final server in servers)
        if (!(server.type == 'sub' && !set.enableSub) &&
            !(server.type == 'dub' && !set.enableDub))
          server
    ];
    // HD servers first, keeping the site order otherwise.
    return _sorted(allowed, (a, b) {
      final aHd = _isHd(a);
      final bHd = _isHd(b);
      if (aHd == bHd) return 0;
      return aHd ? -1 : 1;
    });
  }

  static bool _isHd(_ServerEntry server) =>
      eLower(server.serverName).contains('hd');

  static List<EStream> _dedupeStreamsByUrl(List<EStream> streams) {
    final seen = <String>{};
    final out = <EStream>[];
    for (final stream in streams) {
      if (stream.url.isEmpty || !seen.add(stream.url)) continue;
      out.add(stream);
    }
    return out;
  }

  // ---- title matching ----

  static int? _parseSeasonNumber(String? title) {
    if (!eTruthy(title)) return null;
    final match = RegExp(
            r'\b(?:season\s*(\d+)|(\d+)(?:nd|rd|th|st)\s*season|part\s*(\d+))\b',
            caseSensitive: false)
        .firstMatch(title!);
    if (match == null) return null;
    final num = eTruthy(match.group(1))
        ? match.group(1)
        : (eTruthy(match.group(2)) ? match.group(2) : match.group(3));
    return eTruthy(num) ? eInt(num) : null;
  }

  static double _scoreTitleMatch(String candidateTitle, String? candidateJp,
      String targetTitle, int targetSeason) {
    final cn = _normalizeTitle(candidateTitle);
    final jn = eTruthy(candidateJp) ? _normalizeTitle(candidateJp) : '';
    final tn = _normalizeTitle(targetTitle);
    var best = 0.0;
    if ((cn.isEmpty && jn.isEmpty) || tn.isEmpty) return 0.0;
    if (cn == tn || jn == tn) return 1.0;
    for (final candidate in <String>[cn, jn]) {
      if (candidate.isEmpty) continue;
      if (candidate == tn) {
        best = 1.0;
        break;
      }
      final ratio =
          math.min(candidate.length, tn.length) / math.max(candidate.length, tn.length);
      if (candidate.startsWith(tn) || tn.startsWith(candidate)) {
        best = math.max(best, 0.8 * ratio);
      } else if (candidate.contains(tn) || tn.contains(candidate)) {
        best = math.max(best, 0.65 * ratio);
      } else {
        best = math.max(best, _diceCoefficient(candidate, tn));
      }
    }
    if (targetSeason > 1) {
      var candidateSeason = _parseSeasonNumber(candidateTitle);
      if (!eTruthy(candidateSeason)) {
        candidateSeason =
            eTruthy(candidateJp) ? _parseSeasonNumber(candidateJp) : null;
      }
      if (candidateSeason == targetSeason) {
        best += 0.35;
      } else if (candidateSeason != null) {
        best -= 0.4;
      }
    }
    return math.max(0.0, best);
  }

  static _Hit? _pickBestCandidate(
      List<_Hit> candidates, Map<String, dynamic> meta, int targetSeason) {
    if (candidates.isEmpty) return null;
    final titlesToScore = <String>[
      es(meta['title']),
      es(meta['originalTitle']),
      for (final raw in eList(meta['alternateTitles'])) es(raw),
    ].where((title) => title.trim().isNotEmpty).toList();
    final isMovie = es(meta['kind']) == 'movie';
    _Hit? best;
    var highScore = -1.0;
    for (final candidate in candidates) {
      var candidateScore = 0.0;
      for (final title in titlesToScore) {
        final score = _scoreTitleMatch(
            candidate.title, candidate.jpTitle, title, targetSeason);
        if (score > candidateScore) candidateScore = score;
      }
      final isItemMovie =
          RegExp(r'\bmovie\b', caseSensitive: false).hasMatch(candidate.title) ||
              RegExp(r'/movie\b', caseSensitive: false).hasMatch(candidate.url);
      final isItemOva =
          RegExp(r'\b(?:ova|ona|special)\b', caseSensitive: false)
                  .hasMatch(candidate.title) ||
              RegExp(r'\b(?:ova|ona|special)\b', caseSensitive: false)
                  .hasMatch(candidate.url);
      if (isMovie && !isItemMovie) {
        candidateScore *= 0.5;
      } else if (!isMovie && isItemMovie) {
        candidateScore *= 0.6;
      } else if (!isMovie && isItemOva) {
        candidateScore *= 0.7;
      }
      if (candidateScore > highScore) {
        highScore = candidateScore;
        best = candidate;
      }
    }
    return highScore >= 0.25 ? best : null;
  }

  static double _diceCoefficient(String a, String b) {
    final na = _normalizeTitle(a);
    final nb = _normalizeTitle(b);
    if (na.isEmpty || nb.isEmpty) return 0.0;
    if (na == nb) return 1.0;
    final wordsA = na.split(' ').where((word) => word.isNotEmpty).toList();
    final wordsB = nb.split(' ').where((word) => word.isNotEmpty).toList();
    if (wordsA.isEmpty || wordsB.isEmpty) return 0.0;
    final setA = _uniqueWords(na);
    final setB = _uniqueWords(nb);
    final inB = <String>{...setB};
    var intersection = 0;
    for (final word in setA) {
      if (inB.contains(word)) intersection++;
    }
    return (2 * intersection) / (wordsA.length + wordsB.length);
  }

  static List<String> _uniqueWords(String text) {
    final parts = text.split(' ');
    final seen = <String>{};
    final out = <String>[];
    for (final part in parts) {
      if (part.isEmpty || !seen.add(part)) continue;
      out.add(part);
    }
    return out;
  }

  // ---- text ----

  static String _decodeEntities(String str) {
    if (str.isEmpty) return '';
    return str
        .replaceAll('&#039;', "'")
        .replaceAll('&apos;', "'")
        .replaceAll('&quot;', '"')
        .replaceAll('&amp;', '&')
        .replaceAll('&lt;', '<')
        .replaceAll('&gt;', '>');
  }

  static String _normalizeTitle(Object? raw) {
    final str = es(raw);
    if (str.isEmpty) return '';
    var text = _foldAccents(_decodeEntities(str).toLowerCase());
    text = text.replaceAll(RegExp('[\u0300-\u036f]'), '');
    text = text.replaceAll(RegExp(r'[^a-z0-9\s]'), ' ');
    text = text.replaceAll(RegExp(r'\s+'), ' ');
    return text.trim();
  }

  static String _foldAccents(String text) =>
      text.replaceAllMapped(RegExp('[à-ž]'), (match) {
        final char = match.group(0) ?? '';
        return _folded[char] ?? char;
      });

  // ---- helpers ----

  static bool _ok(Map<String, dynamic> response) {
    final status = eInt(response['status']);
    return status >= 200 && status < 300;
  }

  static Future<String?> _fetchText(
      String url, Map<String, String> headers) async {
    final response = await eHttp(url, headers: headers);
    if (response.isEmpty || !_ok(response)) return null;
    return eHttpBody(response);
  }

  static Future<dynamic> _fetchJson(
      String url, Map<String, String> headers) async {
    final text = await _fetchText(url, headers);
    if (text == null || text.trim().isEmpty) return null;
    try {
      return jsonDecode(text);
    } catch (_) {
      return null;
    }
  }

  static Map<String, String> _copy(
          Map<String, String> source, Map<String, String> target) =>
      <String, String>{...source, ...target};

  static String _originOf(String url) {
    final match = RegExp(r'^(https?://[^/?#]+)', caseSensitive: false)
        .firstMatch(url);
    return match == null ? '' : eLower(match.group(1));
  }

  static String? _queryParam(String url, String key) {
    final qi = url.indexOf('?');
    if (qi < 0) return null;
    final hash = url.indexOf('#', qi);
    final pairs = eSlice(url, qi + 1, hash < 0 ? url.length : hash).split('&');
    for (final pair in pairs) {
      final kv = pair.split('=');
      try {
        final name = Uri.decodeComponent(kv[0].replaceAll('+', ' '));
        final value = Uri.decodeComponent(
            kv.sublist(1).join('=').replaceAll('+', ' '));
        if (name == key) return value;
      } catch (_) {
        // Malformed escape: the JS attempt() swallows it and moves on.
      }
    }
    return null;
  }

  /// JS `a || b` for values where an empty list or map is still truthy.
  static dynamic _jsOr(dynamic a, dynamic b) {
    if (a == null || a == false) return b;
    if (a is num) return a == 0 || a.isNaN ? b : a;
    if (a is String) return a.isEmpty ? b : a;
    return a;
  }

  static String _mediaTypeOf(String mediaType) {
    var type = eLower(eTrim(mediaType));
    if (type == 'series' || type == 'show' || type == 'other') type = 'tv';
    return type;
  }

  static _AnimeRef? _animeRefOf(String tmdbId) {
    final match = RegExp(r'^(kitsu|anilist):(\d+)(?::(\d+))?$',
            caseSensitive: false)
        .firstMatch(tmdbId.trim());
    if (match == null) return null;
    return _AnimeRef(
        eLower(match.group(1)), es(match.group(2)), match.group(3));
  }

  /// Sorts [list] with [compare], keeping the original order on ties.
  static List<T> _sorted<T>(List<T> list, int Function(T a, T b) compare) {
    final slots = <MapEntry<int, T>>[
      for (var i = 0; i < list.length; i++) MapEntry(i, list[i])
    ];
    slots.sort((a, b) {
      final diff = compare(a.value, b.value);
      return diff != 0 ? diff : a.key - b.key;
    });
    return <T>[for (final slot in slots) slot.value];
  }

  // ---- aes-256-cbc ----

  static void _ensureTables() {
    if (_tablesReady) return;
    _tablesReady = true;
    _buildSboxes();
    _buildFold();
  }

  static void _buildSboxes() {
    var p = 1;
    var q = 1;
    int rotl(int value, int n) => ((value << n) | (value >> (8 - n))) & 255;
    do {
      p = (p ^ (p << 1) ^ ((p & 0x80) != 0 ? 0x1b : 0)) & 255;
      q ^= q << 1;
      q ^= q << 2;
      q ^= q << 4;
      q &= 255;
      if ((q & 0x80) != 0) q ^= 0x09;
      final x = q ^ rotl(q, 1) ^ rotl(q, 2) ^ rotl(q, 3) ^ rotl(q, 4);
      _sbox[p] = (x ^ 0x63) & 255;
    } while (p != 1);
    _sbox[0] = 0x63;
    for (var i = 0; i < 256; i++) {
      _invSbox[_sbox[i]] = i;
    }
  }

  static void _buildFold() {
    for (final pair in _fold) {
      for (final rune in pair[1].runes) {
        _folded[String.fromCharCode(rune)] = pair[0];
      }
    }
  }

  static int _gmul(int a, int b) {
    var left = a;
    var right = b;
    var result = 0;
    for (var i = 0; i < 8; i++) {
      if ((right & 1) != 0) result ^= left;
      final hi = left & 0x80;
      left = (left << 1) & 255;
      if (hi != 0) left ^= 0x1b;
      right >>= 1;
    }
    return result;
  }

  static List<List<int>> _expandKey(List<int> key) {
    final words = <List<int>>[];
    var rcon = 1;
    for (var i = 0; i < 8; i++) {
      words.add(key.sublist(i * 4, i * 4 + 4));
    }
    for (var i = 8; i < 60; i++) {
      var temp = List<int>.from(words[i - 1]);
      if (i % 8 == 0) {
        temp = <int>[
          _sbox[temp[1]] ^ rcon,
          _sbox[temp[2]],
          _sbox[temp[3]],
          _sbox[temp[0]],
        ];
        rcon = _gmul(rcon, 2);
      } else if (i % 8 == 4) {
        temp = <int>[for (final byte in temp) _sbox[byte]];
      }
      final prior = words[i - 8];
      words.add(<int>[
        for (var j = 0; j < prior.length; j++) prior[j] ^ temp[j]
      ]);
    }
    final rounds = <List<int>>[];
    for (var r = 0; r < 15; r++) {
      rounds.add(<int>[
        ...words[r * 4],
        ...words[r * 4 + 1],
        ...words[r * 4 + 2],
        ...words[r * 4 + 3],
      ]);
    }
    return rounds;
  }

  static void _addRoundKey(List<int> state, List<int> key) {
    for (var i = 0; i < 16; i++) {
      state[i] ^= key[i];
    }
  }

  static List<int> _decryptBlock(List<int> block, List<List<int>> rounds) {
    final s = List<int>.from(block);
    _addRoundKey(s, rounds[14]);
    for (var r = 13; r >= 0; r--) {
      final t = List<int>.from(s);
      for (var c = 0; c < 4; c++) {
        for (var row = 0; row < 4; row++) {
          s[((c + row) % 4) * 4 + row] = t[c * 4 + row];
        }
      }
      for (var i = 0; i < 16; i++) {
        s[i] = _invSbox[s[i]];
      }
      _addRoundKey(s, rounds[r]);
      if (r > 0) {
        for (var c = 0; c < 4; c++) {
          final a = s.sublist(c * 4, c * 4 + 4);
          s[c * 4] = _gmul(a[0], 14) ^
              _gmul(a[1], 11) ^
              _gmul(a[2], 13) ^
              _gmul(a[3], 9);
          s[c * 4 + 1] = _gmul(a[0], 9) ^
              _gmul(a[1], 14) ^
              _gmul(a[2], 11) ^
              _gmul(a[3], 13);
          s[c * 4 + 2] = _gmul(a[0], 13) ^
              _gmul(a[1], 9) ^
              _gmul(a[2], 14) ^
              _gmul(a[3], 11);
          s[c * 4 + 3] = _gmul(a[0], 11) ^
              _gmul(a[1], 13) ^
              _gmul(a[2], 9) ^
              _gmul(a[3], 14);
        }
      }
    }
    return s;
  }

  /// Decrypts the player's `enc` payload and parses its JSON; null on any
  /// failure.
  static dynamic _decryptAesCbc(String encryptedBase64) {
    try {
      _ensureTables();
      final rounds = _expandKey(_padBytes('i?LMTAx0Q6,:}50U', 32));
      final data = _base64ToBytes(
          encryptedBase64.replaceAll('-', '+').replaceAll('_', '/'));
      final out = <int>[];
      var prev = _padBytes("W0;27ToaUpl_P%'c", 16);
      for (var offset = 0; offset + 16 <= data.length; offset += 16) {
        final block = data.sublist(offset, offset + 16);
        final plain = _decryptBlock(block, rounds);
        for (var i = 0; i < 16; i++) {
          out.add(plain[i] ^ prev[i]);
        }
        prev = block;
      }
      final pad = out[out.length - 1];
      return jsonDecode(utf8.decode(out.sublist(0, out.length - pad)));
    } catch (_) {
      return null;
    }
  }

  static List<int> _padBytes(String str, int length) {
    final bytes = eUtf8Bytes(str);
    return <int>[
      for (var i = 0; i < length; i++) i < bytes.length ? bytes[i] : 0
    ];
  }

  static List<int> _base64ToBytes(String str) {
    final text = str.replaceAll(RegExp('[^A-Za-z0-9+/]'), '');
    final out = <int>[];
    var bits = 0;
    var acc = 0;
    for (var i = 0; i < text.length; i++) {
      acc = (acc << 6) | _b64.indexOf(text.substring(i, i + 1));
      bits += 6;
      if (bits >= 8) {
        bits -= 8;
        out.add((acc >> bits) & 255);
        acc &= (1 << bits) - 1;
      }
    }
    return out;
  }
}

class _Query {
  _Query(this.id, this.mediaType, this.season, this.episode);

  final String id;
  final String mediaType;
  final int season;
  int episode;
}

class _AnimeRef {
  const _AnimeRef(this.source, this.id, this.episode);

  final String source;
  final String id;
  final String? episode;
}

class _Settings {
  const _Settings({
    this.enableSub = true,
    this.enableDub = true,
    this.enable1080 = true,
    this.enable720 = false,
  });

  final bool enableSub;
  final bool enableDub;
  final bool enable1080;
  final bool enable720;
}

class _Hit {
  const _Hit({required this.id, required this.url, this.jpTitle, this.title = ''});

  final String id;
  final String url;
  final String? jpTitle;
  final String title;
}

class _Season {
  const _Season({required this.active, required this.url, required this.name});

  final bool active;
  final String url;
  final String name;
}

class _EpisodeEntry {
  const _EpisodeEntry({required this.id, required this.num, required this.dataIds});

  final String id;
  final int num;
  final String dataIds;
}

class _ServerEntry {
  const _ServerEntry(
      {required this.type, required this.linkId, required this.serverName});

  final String type;
  final String linkId;
  final String serverName;
}
