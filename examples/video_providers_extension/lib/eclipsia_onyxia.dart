// Ani.Pm, ported from the Eclipsia CloudStream source `onyxia.js`.
//
// Matches a TMDB (or kitsu/anilist reference) title against anipm.pk's anime
// catalogue, then resolves the Settlar embed sessions and the beta HLS server
// into playable streams with their subtitle tracks.

import 'eclipsia_framework.dart';

/// One resolved stream plus the raw subtitle list still to be normalized.
class _OStream {
  _OStream({
    required this.url,
    required this.label,
    required this.quality,
    this.headers = const <String, String>{},
    this.subtitles = const <ESubtitle>[],
    this.raw,
  });

  final String url;
  final String label;
  final String quality;
  final Map<String, String> headers;
  List<ESubtitle> subtitles;
  List<dynamic>? raw;

  EStream toStream() => EStream(
        url: url,
        label: label,
        quality: quality,
        headers: headers,
        subtitles: subtitles,
      );
}

class OnyxiaSource extends ESiteSource {
  @override
  String get id => 'onyxia';

  @override
  String get name => 'Onyxia.';

  @override
  String get siteUrl => 'https://anipm.pk';

  @override
  Future<List<EStream>> streams(EQuery q) => guard(() async {
        var mediaType = q.mediaType.toLowerCase().trim();
        if (mediaType == 'series' ||
            mediaType == 'show' ||
            mediaType == 'other') {
          mediaType = 'tv';
        }
        var season = q.season;
        var episode = q.episode;
        final animeRef = RegExp(r'^(kitsu|anilist):(\d+)(?::(\d+))?$',
                caseSensitive: false)
            .firstMatch(q.tmdbId.trim());
        if (animeRef != null) {
          mediaType = 'tv';
          season = 1;
          final refEpisode = animeRef.group(3);
          episode = eInt(refEpisode != null && refEpisode.isNotEmpty
              ? refEpisode
              : episode);
          // `Number(x || episode || 1)`: zero falls back to one.
          if (episode == 0) episode = 1;
          if (episode < 1) return const <EStream>[];
        }
        final run = _OnyxiaRun(
          tmdbId: q.tmdbId,
          mediaType: mediaType,
          season: season,
          episode: episode,
          animeRef: animeRef,
        );
        final query = run.buildQuery();
        if (query == null) return const <EStream>[];
        final details = await run.fetchTmdbDetails(eInt(query['season']));
        if (details == null || eList(details['titles']).isEmpty) {
          return const <EStream>[];
        }
        final anime =
            await run.findAnime(details, eTruthy(query['isTv']), eInt(query['season']));
        if (anime == null) return const <EStream>[];
        final streams = await run.collect(anime, query);
        return [for (final stream in streams) stream.toStream()];
      });
}

class _OnyxiaRun {
  _OnyxiaRun({
    required this.tmdbId,
    required this.mediaType,
    required this.season,
    required this.episode,
    this.animeRef,
  });

  static const String _base = 'https://anipm.pk';
  static const String _apiBase = 'https://embed.settlar.io';
  static const String _tmdbApi = 'https://api.themoviedb.org/3';
  static const String _userAgent =
      'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 '
      '(KHTML, like Gecko) Chrome/157.0.0.0 Safari/537.36';

  final String tmdbId;
  final String mediaType;
  final int season;
  final int episode;
  final RegExpMatch? animeRef;

  /// The query the JS builds (and mutates for anime references that turn out
  /// to be movies).
  Map<String, dynamic>? query;

  // ---- small helpers ----

  static List<String> _tokenize(Object? value) {
    final parts = es(value).toLowerCase().split(RegExp(r'[^a-z0-9]+'));
    return [for (final part in parts) if (part.isNotEmpty) part];
  }

  static String _normalize(Object? value) => _tokenize(value).join();

  static List<String> _unique(List<String> list) {
    final out = <String>[];
    for (final item in list) {
      if (!out.contains(item)) out.add(item);
    }
    return out;
  }

  static List<T> _flatten<T>(List<List<T>?> lists) {
    final out = <T>[];
    for (final list in lists) {
      if (list != null) out.addAll(list);
    }
    return out;
  }

  static String? _ordinalOf(int number) {
    const values = <String>['', '', '2nd', '3rd', '4th', '5th', '6th'];
    if (number < 0 || number >= values.length) return null;
    return values[number].isEmpty ? null : values[number];
  }

  static String? _romanOf(int number) {
    const values = <String>['', '', 'ii', 'iii', 'iv', 'v', 'vi'];
    if (number < 0 || number >= values.length) return null;
    return values[number].isEmpty ? null : values[number];
  }

  static String _pad4(int number) {
    var text = number.toString();
    while (text.length < 4) {
      text = '0$text';
    }
    return text;
  }

  // ---- http ----

  Future<dynamic> _fetchJson(String url, [String referer = '']) => eFetchJson(
        url,
        headers: <String, String>{
          'User-Agent': _userAgent,
          'Accept': 'application/json',
        },
        referer: referer.isNotEmpty ? referer : '$_base/',
      );

  Future<dynamic> _tmdbJson(String path) {
    final separator = path.contains('?') ? '&' : '?';
    return _fetchJson('$_tmdbApi$path${separator}api_key=$kTmdbKey',
        'https://www.themoviedb.org/');
  }

  // ---- anime reference (kitsu / anilist) ----

  Future<Map<String, dynamic>?> _fetchAnimeInfo() async {
    final ref = animeRef!;
    final source = es(ref.group(1)).toLowerCase();
    final id = ref.group(2)!;
    if (source == 'anilist') {
      final data = await ePostJson(
        'https://graphql.anilist.co',
        <String, dynamic>{
          'query':
              'query(\$id:Int){Media(id:\$id,type:ANIME){id format startDate{year} synonyms title{romaji english native}}}',
          'variables': <String, dynamic>{'id': eInt(id)},
        },
        headers: <String, String>{
          'Content-Type': 'application/json',
          'Accept': 'application/json',
        },
      );
      final media = eMap(eMap(eMap(data)['data'])['Media']);
      if (media.isEmpty) return null;
      final names = eMap(media['title']);
      final titles = <String>[
        es(names['english']),
        es(names['romaji']),
        for (final synonym in eList(media['synonyms'])) es(synonym),
        es(names['native']),
      ].where((t) => t.isNotEmpty).toList();
      final uniqueTitles = _unique(titles).take(8).toList();
      if (uniqueTitles.isEmpty) return null;
      final start = eMap(media['startDate']);
      final year = eInt(start['year']);
      return <String, dynamic>{
        'name': uniqueTitles[0],
        'titles': uniqueTitles,
        'year': year > 0 ? year : null,
        'anilistId': es(media['id']),
        'isMovie': es(media['format']).toUpperCase() == 'MOVIE',
      };
    }
    final data = await eFetchJson(
      'https://kitsu.io/api/edge/anime/$id?include=mappings',
      headers: <String, String>{'Accept': 'application/vnd.api+json'},
    );
    final attributes = eMap(eMap(eMap(data)['data'])['attributes']);
    if (attributes.isEmpty) return null;
    final map = eMap(attributes['titles']);
    final titles = <String>[
      es(map['en']),
      es(map['en_us']),
      es(attributes['canonicalTitle']),
      es(map['en_jp']),
      es(map['ja_jp']),
      for (final abbreviated in eList(attributes['abbreviatedTitles']))
        es(abbreviated),
    ].where((t) => t.isNotEmpty).toList();
    final uniqueTitles = _unique(titles).take(8).toList();
    if (uniqueTitles.isEmpty) return null;
    final mappings = <Map<String, dynamic>>[];
    for (final raw in eList(eMap(data)['included'])) {
      final item = eMap(raw);
      if (eMap(item['attributes'])['externalSite'] == 'anilist/anime') {
        mappings.add(item);
      }
    }
    final startDate = es(attributes['startDate']);
    final year = eInt(startDate.length >= 4 ? startDate.substring(0, 4) : '');
    return <String, dynamic>{
      'name': uniqueTitles[0],
      'titles': uniqueTitles,
      'year': year > 0 ? year : null,
      'anilistId': mappings.isEmpty
          ? null
          : es(eMap(mappings[0]['attributes'])['externalId']),
      'isMovie': es(attributes['subtype']).toLowerCase() == 'movie',
    };
  }

  // ---- query and tmdb details ----

  Map<String, dynamic>? buildQuery() {
    if (animeRef == null && !RegExp(r'^\d+$').hasMatch(tmdbId)) return null;
    if (mediaType != 'movie' && mediaType != 'tv') return null;
    final isTv = mediaType == 'tv';
    if (isTv && (season < 1 || episode < 1)) return null;
    final episodeNumber = isTv ? episode : 1;
    if (episodeNumber < 1) return null;
    query = <String, dynamic>{
      'isTv': isTv,
      'season': isTv ? season : 0,
      'episodeNumber': episodeNumber,
    };
    return query;
  }

  Future<String?> _seasonDateOf(
      Map<String, dynamic> data, String id, int number) async {
    final seasons = eList(data['seasons']);
    String? date;
    for (final raw in seasons) {
      final entry = eMap(raw);
      if (eInt(entry['season_number']) == number) {
        date = es(entry['air_date']);
        break;
      }
    }
    if (date != null && date.isNotEmpty) return date;
    final seasonData = await _tmdbJson('/tv/$id/season/$number');
    final airDate = es(eMap(seasonData)['air_date']);
    return airDate.isEmpty ? null : airDate;
  }

  Future<Map<String, dynamic>?> fetchTmdbDetails(int number) async {
    if (animeRef != null) {
      final info = await _fetchAnimeInfo();
      if (info == null) return null;
      info['primaryTitles'] = eList(info['titles']).take(3).toList();
      if (eTruthy(info['isMovie'])) {
        query!['isTv'] = false;
        query!['episodeNumber'] = 1;
      }
      return info;
    }
    final isTv = mediaType == 'tv';
    final data = await _tmdbJson(
        '/${isTv ? 'tv' : 'movie'}/$tmdbId?append_to_response=alternative_titles');
    if (data == null) return null;
    final dm = eMap(data);
    final alternativeTitles = eMap(dm['alternative_titles']);
    final alternatives = alternativeTitles['results'] is List
        ? alternativeTitles['results'] as List
        : (alternativeTitles['titles'] is List
            ? alternativeTitles['titles'] as List
            : const <dynamic>[]);
    final altTitles = <String>[];
    for (final raw in alternatives) {
      final title = es(eMap(raw)['title']);
      if (title.isNotEmpty) altTitles.add(title);
      if (altTitles.length >= 6) break;
    }
    final primary = <String>[
      if (isTv) ...[es(dm['name']), es(dm['original_name'])],
      if (!isTv) ...[es(dm['title']), es(dm['original_title'])],
    ].where((t) => t.isNotEmpty).toList();
    final titles = _unique(<String>[...primary, ...altTitles]);

    var date = isTv ? es(dm['first_air_date']) : es(dm['release_date']);
    if (isTv && number > 1) {
      final seasonDate = await _seasonDateOf(dm, tmdbId, number);
      if (seasonDate != null && seasonDate.isNotEmpty) date = seasonDate;
    }
    final year = eInt(date.length >= 4 ? date.substring(0, 4) : '');
    return <String, dynamic>{
      'name': primary.isNotEmpty ? primary[0] : (titles.isNotEmpty ? titles[0] : ''),
      'primaryTitles': primary,
      'titles': titles,
      'year': year > 0 ? year : null,
    };
  }

  // ---- catalogue search ----

  Future<List<Map<String, dynamic>>?> _searchAnime(String query) async {
    if (query.length < 2) return <Map<String, dynamic>>[];
    final data =
        await _fetchJson('$_base/api/anime/search?q=${Uri.encodeComponent(query)}');
    if (data == null) return null;
    final items = eList(eMap(data)['items']);
    return [
      for (final raw in items)
        if (raw != null && eMap(raw)['id'] != null) eMap(raw)
    ];
  }

  static dynamic _usableId(dynamic id, dynamic anilistId) {
    if (id == null) return null;
    if (eInt(id) >= 1000000) {
      final text = es(anilistId).trim();
      final match = RegExp(r'^[+-]?\d+').firstMatch(text);
      final parsed = match == null ? null : int.tryParse(match.group(0)!);
      return parsed ?? id;
    }
    return id;
  }

  static bool _hasSeasonMarker(String title, int number) {
    if (number < 2) return false;
    final padded = ' ${_tokenize(title).join(' ')} ';
    final ordinal = _ordinalOf(number);
    final roman = _romanOf(number);
    final forms = <String>['season $number'];
    if (ordinal != null) forms.add('$ordinal season');
    if (roman != null) forms.add(roman);
    forms.add('$number');
    for (final form in forms) {
      if (padded.contains(' $form ')) return true;
    }
    return false;
  }

  static int _nameScore(
      String name, String normalizedCandidate, List<String> candidateTokens) {
    final normalizedName = _normalize(name);
    if (normalizedName.isEmpty) return 0;
    if (normalizedCandidate == normalizedName) return 100;
    if (normalizedCandidate.startsWith(normalizedName) ||
        normalizedName.startsWith(normalizedCandidate)) {
      return 60;
    }
    final nameTokens = _tokenize(name);
    var shared = 0;
    for (final token in nameTokens) {
      if (candidateTokens.contains(token)) shared++;
    }
    final longest = [nameTokens.length, candidateTokens.length, 1]
        .reduce((a, b) => a > b ? a : b);
    return ((shared / longest) * 50).round();
  }

  static int _scoreCandidate(Map<String, dynamic> candidate,
      Map<String, dynamic> details, bool isTv, int number) {
    final title = es(candidate['title']);
    final normalizedCandidate = _normalize(title);
    final candidateTokens = _tokenize(title);
    var score = 0;
    for (final raw in eList(details['titles'])) {
      final value =
          _nameScore(es(raw), normalizedCandidate, candidateTokens);
      if (value > score) score = value;
    }

    final detailsYear = eInt(details['year']);
    final candidateYear = eInt(candidate['year']);
    if (detailsYear > 0 && candidateYear > 0) {
      final difference = (detailsYear - candidateYear).abs();
      score += difference == 0 ? 30 : (difference == 1 ? 10 : -30);
    }

    final isMovie = es(candidate['type']).toLowerCase() == 'movie';
    if (isTv && isMovie) score -= 50;
    if (!isTv && isMovie) score += 20;

    if (isTv) {
      final match = RegExp(r'season\s*(\d+)|(\d+)(?:st|nd|rd|th)\s*season')
          .firstMatch(title.toLowerCase());
      final candidateSeason = match == null
          ? null
          : eInt(match.group(1) ?? match.group(2));
      if (number > 1) {
        if (_hasSeasonMarker(title, number)) {
          score += 40;
        } else if (candidateSeason != null && candidateSeason != number) {
          score -= 40;
        }
      } else if (candidateSeason != null && candidateSeason > 1) {
        score -= 40;
      }
    }
    return score;
  }

  static Map<String, dynamic> _copyItem(
      Map<String, dynamic> item, dynamic id) {
    final copy = Map<String, dynamic>.from(item);
    copy['id'] = id;
    return copy;
  }

  Future<Map<String, dynamic>?> findAnime(
      Map<String, dynamic> details, bool isTv, int number) async {
    final queries = <String>[];
    final later = isTv && number > 1;
    final ordinal = _ordinalOf(number);
    final name = es(details['name']);
    if (later) {
      queries.add('$name season $number');
      if (ordinal != null) queries.add('$name $ordinal season');
    }
    for (final raw in eList(details['primaryTitles'])) {
      final primary = es(raw);
      queries.add(primary);
      if (later) queries.add('$primary season $number');
    }
    final firstTitles = eList(details['titles']).take(3);
    for (final raw in firstTitles) queries.add(es(raw));
    final uniqueQueries = _unique(
        queries.where((q) => q.isNotEmpty).toList());

    final lists = await eRunAll<List<Map<String, dynamic>>>(
        uniqueQueries, (raw) => _searchAnime(es(raw)));

    final candidates = _flatten<Map<String, dynamic>>(lists);
    final order = <dynamic>[];
    final byId = <String, Map<String, dynamic>>{};
    for (final candidate in candidates) {
      final id = _usableId(candidate['id'], candidate['anilistId']);
      if (id == null) continue;
      final key = es(id);
      if (!byId.containsKey(key)) {
        byId[key] = _copyItem(candidate, id);
        order.add(id);
      }
    }
    final detailsAnilistId = es(details['anilistId']);
    for (final id in order) {
      if (detailsAnilistId.isNotEmpty &&
          es(byId[es(id)]!['anilistId']) == detailsAnilistId) {
        return byId[es(id)];
      }
    }
    Map<String, dynamic>? bestMatch;
    var bestScore = 49;
    for (final id in order) {
      final candidate = byId[es(id)]!;
      final score = _scoreCandidate(candidate, details, isTv, number);
      if (score > bestScore) {
        bestMatch = candidate;
        bestScore = score;
      }
    }
    if (bestMatch != null) return bestMatch;
    if (detailsAnilistId.isNotEmpty) {
      return <String, dynamic>{
        'id': eInt(detailsAnilistId),
        'anilistId': detailsAnilistId,
      };
    }
    return null;
  }

  Future<dynamic> _fetchSeries(dynamic id) async {
    final series = await _fetchJson(
        '$_base/api/anime/series/${es(id)}?routes=e3');
    if (series == null && eInt(id) >= 1000000) {
      return _fetchJson(
          '$_base/api/anime/series/${eInt(id) - 1000000}?routes=e3');
    }
    return series;
  }

  // ---- stream resolution ----

  List<ESubtitle> _buildSubtitles(
      List<dynamic> rawSubtitles, Set<String> seen) {
    final subtitles = <ESubtitle>[];
    for (final raw in rawSubtitles) {
      if (raw == null) continue;
      final entry = eMap(raw);
      final url = es(entry['url']);
      final name = es(entry['label']).isNotEmpty
          ? es(entry['label'])
          : 'Subtitle';
      final urlKey = 'url:$url';
      final labelKey = 'label:${name.trim().toLowerCase()}';
      if (!RegExp(r'^https?:', caseSensitive: false).hasMatch(url) ||
          seen.contains(urlKey) ||
          seen.contains(labelKey)) {
        continue;
      }
      seen.add(urlKey);
      seen.add(labelKey);
      subtitles.add(ESubtitle(url: url, label: name, language: name));
    }
    return subtitles;
  }

  Future<_OStream?> _resolveSettlarStream(String selection, int episodeNumber,
      String language, String label, bool wantSubtitles) async {
    final session = await _fetchJson(
        '$_base/api/anime/settlar/session?selection=${Uri.encodeComponent(selection)}'
        '&provider=anipm&ep=$episodeNumber&channel=$language&telemetry=0');
    final embedUrl = es(eMap(session)['embedUrl']);
    final token = RegExp(r't=([^&]+)').firstMatch(embedUrl);
    if (token == null) return null;
    final embed = await _fetchJson(
        '$_apiBase/api/embed/session?t=${token.group(1)}',
        '$_apiBase/embed/v1');
    final embedMap = eMap(embed);
    final source = es(embedMap['source']);
    if (!eTruthy(embedMap['source']) ||
        embedMap['source'] is! String ||
        !RegExp(r'^https?:', caseSensitive: false).hasMatch(source)) {
      return null;
    }
    return _OStream(
      url: source,
      label: label,
      quality: '1080p',
      raw: wantSubtitles && embedMap['subtitles'] is List
          ? embedMap['subtitles'] as List
          : const <dynamic>[],
    );
  }

  Future<List<_OStream>> _fetchLanguageStreams(dynamic seriesId,
      int episodeNumber, String language, Future<dynamic> packagesPromise) async {
    final query = '?ep=$episodeNumber&lang=$language&backup=1';
    const mirrors = <String>['settlar', 'anilist'];

    Future<dynamic> tryMirrors(int i) async {
      if (i >= mirrors.length) return null;
      final data = await _fetchJson(
          '$_base/api/anime/playback-bootstrap/${mirrors[i]}/$seriesId$query');
      if (data != null) return data;
      return tryMirrors(i + 1);
    }

    final bootstrap = await tryMirrors(0);
    final rawSelection = eMap(bootstrap)['settlarSelection'];
    final selection = rawSelection is String ? rawSelection.trim() : '';
    if (selection.isEmpty) return <_OStream>[];

    final packages = await packagesPromise;
    final episodesRaw = eMap(packages)['episodes'];
    final packageEntry = episodesRaw is Map
        ? eMap(episodesRaw)['$episodeNumber']
        : (episodesRaw is List && episodeNumber < episodesRaw.length
            ? episodesRaw[episodeNumber]
            : null);
    final hasHardsub =
        packageEntry != null && eMap(packageEntry)['${language}hard'] == true;
    final label = 'Ani.Pm \u2022 ${language == 'dub' ? 'English' : 'Japanese'}';

    final variants = <Map<String, dynamic>>[
      <String, dynamic>{
        'channel': language,
        'label': label,
        'subtitles': true,
      },
    ];
    if (hasHardsub) {
      variants.add(<String, dynamic>{
        'channel': '${language}hard',
        'label': '$label \u2022 Hard Sub',
        'subtitles': false,
      });
    }
    final streams = await eRunAll<_OStream>(variants, (raw) async {
      final variant = eMap(raw);
      return _resolveSettlarStream(
        selection,
        episodeNumber,
        es(variant['channel']),
        es(variant['label']),
        eTruthy(variant['subtitles']),
      );
    });
    return [for (final stream in streams) if (stream != null) stream];
  }

  Future<String?> _verifyMaster(
      String masterUrl, String referer, int attempt) async {
    final text = await eFetch(masterUrl,
        headers: <String, String>{
          'User-Agent': _userAgent,
          'Accept': '*/*',
          'Referer': referer,
        });
    final result = text.startsWith('#EXTM3U') ? masterUrl : null;
    if (result != null || attempt >= 1) return result;
    return _verifyMaster(masterUrl, referer, 1);
  }

  Future<List<_OStream>> _fetchBetaStreams(int anilistId, int episodeNumber,
      bool wantSub, bool wantDub) async {
    final info =
        await _fetchJson('$_base/api/anime/beta-server/$anilistId');
    final infoMap = eMap(info);
    if (!eTruthy(infoMap['available']) || infoMap['available'] != true) {
      return <_OStream>[];
    }
    final episodes = eList(infoMap['episodes']);
    if (!episodes.contains(episodeNumber)) return <_OStream>[];
    if (!((wantSub && infoMap['sub'] == true) ||
        (wantDub && infoMap['dub'] == true))) {
      return <_OStream>[];
    }
    if (!eTruthy(infoMap['path']) || !eTruthy(infoMap['origin'])) {
      return <_OStream>[];
    }
    final watchPath = es(infoMap['path']).replaceFirst(RegExp(r'^/watch/'), '');
    final split = watchPath.lastIndexOf('-');
    if (split <= 0) return <_OStream>[];
    final origin = es(infoMap['origin']).replaceFirst(RegExp(r'/+$'), '');
    final slug = watchPath.substring(0, split);
    final betaId = watchPath.substring(split + 1);
    final masterUrl =
        '$origin/hls/$betaId-$slug/E${_pad4(episodeNumber)}/master.m3u8';
    final master = await _verifyMaster(masterUrl, '$origin/', 1);
    if (master == null) return <_OStream>[];
    return <_OStream>[
      _OStream(
        url: master,
        label: 'Ani.Pm \u2022 Multi-Dub',
        quality: 'Auto',
        headers: <String, String>{
          'User-Agent': _userAgent,
          'Referer': '$origin/',
        },
      ),
    ];
  }

  static List<String> _languagesOf(
      Map<String, dynamic>? entry, Map<String, dynamic> anime) {
    const all = <String>['sub', 'dub'];
    if (entry != null) {
      return [
        for (final language in all)
          if (entry[language] == true) language
      ];
    }
    final out = <String>[
      for (final language in all)
        if (eInt(anime['${language}Count']) > 0) language
    ];
    return out.isEmpty ? all : out;
  }

  List<_OStream> _gather(List<List<_OStream>?> lists) {
    final seenSubtitles = <String>{};
    final seenUrls = <String>{};
    final streams = _flatten<_OStream>(lists);
    final out = <_OStream>[];
    for (final stream in streams) {
      if (stream.raw != null) {
        stream.subtitles = _buildSubtitles(stream.raw!, seenSubtitles);
        stream.raw = null;
      }
      if (!seenUrls.add(stream.url)) continue;
      out.add(stream);
    }
    return out;
  }

  Future<List<_OStream>> collect(
      Map<String, dynamic> anime, Map<String, dynamic> query) async {
    final episodeNumber = eInt(query['episodeNumber']);
    final series = await _fetchSeries(anime['id']);
    final seriesMap = eMap(series);
    final seriesId = seriesMap['id'] != null ? seriesMap['id'] : anime['id'];
    final anilistIdRaw = eTruthy(seriesMap['anilistId'])
        ? seriesMap['anilistId']
        : anime['anilistId'];
    final anilistId = anilistIdRaw != null ? es(anilistIdRaw).trim() : '';

    final episodes = eMapList(seriesMap['episodes']);
    Map<String, dynamic>? entry;
    for (final episodeEntry in episodes) {
      if (episodeEntry['number'] != null &&
          eInt(episodeEntry['number']) == episodeNumber) {
        entry = episodeEntry;
        break;
      }
    }
    if (episodes.isNotEmpty && entry == null) return <_OStream>[];

    final languages = _languagesOf(entry, anime);
    if (languages.isEmpty) return <_OStream>[];

    final packagesPromise = anilistId.isNotEmpty
        ? _fetchJson(
            '$_base/api/anime/anipm-server/_packages?anilistId=${Uri.encodeComponent(anilistId)}')
        : Future<dynamic>.value(null);

    final tasks = <Future<List<_OStream>> Function()>[
      for (final language in languages)
        () => _fetchLanguageStreams(
            seriesId, episodeNumber, language, packagesPromise),
    ];
    if (anilistId.isNotEmpty) {
      tasks.add(() => _fetchBetaStreams(
            eInt(anilistId),
            episodeNumber,
            languages.contains('sub'),
            languages.contains('dub'),
          ));
    }
    final replies = await eRunAll<List<_OStream>>(
        tasks, (task) => (task as Future<List<_OStream>> Function())());
    return _gather(replies);
  }
}
