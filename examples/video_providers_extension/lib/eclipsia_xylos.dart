// AniKage, ported from the Eclipsia CloudStream source `xylos.js`.
//
// The TMDB title (or a kitsu:/anilist: reference) is resolved to a name, the
// name is searched on anikage.cc to find its slug, and every provider/language
// combination of the episode's sources endpoint is collected; stream urls are
// proxied through og.bakayaro.live.

import 'dart:convert';

import 'eclipsia_framework.dart';

class XylosSource extends ESiteSource {
  @override
  String get id => 'xylos';

  @override
  String get name => 'Xylos.';

  @override
  String get siteUrl => 'https://anikage.cc';

  static const String _base = 'https://anikage.cc';
  static const String _apiBase = 'https://anikage.cc/api/media/anime';
  static const String _bkyBase = 'https://og.bakayaro.live';
  static const String _tmdbApi = 'https://api.themoviedb.org/3';
  static const String _userAgent =
      'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 '
      '(KHTML, like Gecko) Chrome/157.0.0.0 Safari/537.36';

  static const List<String> _sources = <String>['koto', 'kiwi', 'wave'];
  static const List<String> _langs = <String>['sub', 'dub'];

  static const Map<String, String> _jsonHeaders = <String, String>{
    'User-Agent': _userAgent,
    'Accept': 'application/json',
    'Referer': '$_base/',
    'Origin': _base,
  };

  static const Map<String, String> _streamHeaders = <String, String>{
    'User-Agent': _userAgent,
    'Referer': '$_base/',
    'Origin': _base,
  };

  @override
  Future<List<EStream>> streams(EQuery eQuery) => guard(() async {
        var mediaType = eLower(eQuery.mediaType).trim();
        if (mediaType == 'series' ||
            mediaType == 'show' ||
            mediaType == 'other') {
          mediaType = 'tv';
        }
        final animeRef = RegExp(r'^(kitsu|anilist):(\d+)(?::(\d+))?$',
                caseSensitive: false)
            .firstMatch(eQuery.tmdbId.trim());
        var season = eQuery.season;
        var episode = eQuery.episode;
        if (animeRef != null) {
          mediaType = 'tv';
          season = 1;
          final refEpisode = animeRef.group(3);
          episode = eInt(refEpisode != null && refEpisode.isNotEmpty
              ? refEpisode
              : (episode != 0 ? episode : 1));
          if (episode < 1) return const <EStream>[];
        }

        final query = <String, dynamic>{
          'id': eQuery.tmdbId,
          'mediaType': mediaType,
          'season': mediaType == 'tv' ? season : null,
          'episode': mediaType == 'movie' ? 1 : episode,
        };
        if (!_validQuery(query, animeRef != null)) return const <EStream>[];

        final details = await _getTmdbDetails(
            es(query['id']),
            es(query['mediaType']),
            query['season'] as int?,
            animeRef,
            query);
        if (details == null || es(details['title']).isEmpty) {
          return const <EStream>[];
        }
        final slug = await _findSlug(es(details['title']),
            query['season'] as int?, es(details['seasonName']));
        if (slug == null || slug.isEmpty) return const <EStream>[];
        final groups = await _gather(slug, eInt(query['episode']));
        return _unique(groups);
      });

  // ---- query ----

  static bool _validQuery(Map<String, dynamic> query, bool isAnimeRef) {
    if (!isAnimeRef && !RegExp(r'^\d+$').hasMatch(es(query['id']))) {
      return false;
    }
    final type = es(query['mediaType']);
    if (type != 'movie' && type != 'tv') return false;
    if (type == 'tv' &&
        (query['season'] == null || query['episode'] == null)) {
      return false;
    }
    return true;
  }

  // ---- titles ----

  /// TMDB (or the anime reference) reduced to a title and optional season name.
  Future<Map<String, dynamic>?> _getTmdbDetails(String id, String type,
      int? seasonNumber, RegExpMatch? animeRef, Map<String, dynamic> query) async {
    if (animeRef != null) {
      final info = await _fetchAnimeInfo(animeRef);
      if (info == null) return null;
      if (eTruthy(info['isMovie'])) query['episode'] = 1;
      return <String, dynamic>{'title': info['name'], 'seasonName': null};
    }
    final endpoint = type == 'tv' ? 'tv' : 'movie';
    final wantsSeason = type == 'tv' && seasonNumber != null;
    final urls = <String>['$_tmdbApi/$endpoint/$id?api_key=${Uri.encodeComponent(kTmdbKey)}'];
    if (wantsSeason) {
      urls.add('$_tmdbApi/tv/$id/season/$seasonNumber?api_key=${Uri.encodeComponent(kTmdbKey)}');
    }
    final replies = await eRunAll<dynamic>(urls, (url) => _getJson(es(url)));
    final showData = replies[0];
    final seasonData = replies.length > 1 ? replies[1] : null;
    final name = seasonData is Map ? seasonData['name'] : null;
    if (showData == null) return null;
    final show = eMap(showData);
    final title = type == 'tv' ? show['name'] : show['title'];
    return <String, dynamic>{
      'title': eTruthy(title) ? es(title) : '',
      'seasonName': _seasonNameOf(name, seasonNumber),
    };
  }

  /// A season name that is not just "Season N", or null.
  static String? _seasonNameOf(Object? name, int? seasonNumber) {
    final text = es(name);
    if (text.isEmpty) return null;
    return eLower(text) != 'season $seasonNumber' ? text.trim() : null;
  }

  /// Anime info from AniList (GraphQL) or Kitsu, with every known title.
  Future<Map<String, dynamic>?> _fetchAnimeInfo(RegExpMatch animeRef) async {
    final source = eLower(animeRef.group(1));
    final id = es(animeRef.group(2));
    if (source == 'anilist') {
      final response = await eHttp('https://graphql.anilist.co',
          method: 'POST',
          headers: const <String, String>{
            'Content-Type': 'application/json',
            'Accept': 'application/json',
          },
          body: jsonEncode(<String, dynamic>{
            'query':
                'query(\$id:Int){Media(id:\$id,type:ANIME){id format startDate{year} synonyms title{romaji english native}}}',
            'variables': <String, dynamic>{'id': _parseInt(id) ?? 0},
          }));
      if (!_ok(response)) return null;
      final media = eMap(eMap(eMap(_decode(eHttpBody(response)))['data'])['Media']);
      if (media.isEmpty) return null;
      final names = eMap(media['title']);
      final titles = _uniqueTitles(<dynamic>[
        names['english'],
        names['romaji'],
        ...eList(media['synonyms']),
        names['native'],
      ]).take(8).toList();
      if (titles.isEmpty) return null;
      final startDate = eMap(media['startDate']);
      return <String, dynamic>{
        'name': titles[0],
        'titles': titles,
        'year': eTruthy(startDate['year']) ? _parseInt(startDate['year']) : null,
        'anilistId': es(media['id']),
        'isMovie': es(media['format']).toUpperCase() == 'MOVIE',
      };
    }
    final response = await eHttp('https://kitsu.io/api/edge/anime/$id?include=mappings',
        headers: const <String, String>{'Accept': 'application/vnd.api+json'});
    if (!_ok(response)) return null;
    final data = eMap(_decode(eHttpBody(response)));
    final attributes = eMap(eMap(data['data'])['attributes']);
    if (attributes.isEmpty) return null;
    final map = eMap(attributes['titles']);
    final titles = _uniqueTitles(<dynamic>[
      map['en'],
      map['en_us'],
      attributes['canonicalTitle'],
      map['en_jp'],
      map['ja_jp'],
      ...eList(attributes['abbreviatedTitles']),
    ]).take(8).toList();
    if (titles.isEmpty) return null;
    final mappings = <Map<String, dynamic>>[];
    for (final raw in eList(data['included'])) {
      final item = eMap(raw);
      final attrs = eMap(item['attributes']);
      if (attrs.isNotEmpty && es(attrs['externalSite']) == 'anilist/anime') {
        mappings.add(item);
      }
    }
    final year = _parseInt(eSlice(es(attributes['startDate']), 0, 4));
    return <String, dynamic>{
      'name': titles[0],
      'titles': titles,
      'year': year == null || year == 0 ? null : year,
      'anilistId': mappings.isNotEmpty
          ? es(eMap(mappings[0]['attributes'])['externalId'])
          : null,
      'isMovie': eLower(attributes['subtype']) == 'movie',
    };
  }

  static List<String> _uniqueTitles(List<dynamic> values) {
    final out = <String>[];
    for (final value in values) {
      final title = es(value);
      if (value != null && title.isNotEmpty && !out.contains(title)) {
        out.add(title);
      }
    }
    return out;
  }

  // ---- slug lookup ----

  static String _pickTitle(Object? raw) {
    final title = eMap(raw);
    for (final key in <String>['english', 'romaji', 'native']) {
      if (eTruthy(title[key])) return es(title[key]);
    }
    return '';
  }

  Future<String?> _searchSlug(String query) async {
    final data = await _getJson(
        '$_apiBase/search?q=${Uri.encodeComponent(query)}&limit=5');
    final results = eMap(data)['data'];
    final list = results is List ? results : const <dynamic>[];
    if (list.isEmpty) return null;
    final q = query.toLowerCase();
    for (final raw in list) {
      final item = eMap(raw);
      if (_pickTitle(item['title']).toLowerCase() == q) return es(item['slug']);
    }
    final firstSlug = eMap(list[0])['slug'];
    return eTruthy(firstSlug) ? es(firstSlug) : null;
  }

  Future<String?> _findSlug(
      String title, int? seasonNumber, String seasonName) async {
    final queries = <String>[];
    if (seasonName.isNotEmpty) queries.add(seasonName);
    if (seasonNumber != null && seasonNumber > 1) {
      queries.add('$title Season $seasonNumber');
    }
    queries.add(title);
    return _firstHit(queries, _searchSlug);
  }

  /// The first query that returns a non-empty answer.
  Future<String?> _firstHit(
      List<String> list, Future<String?> Function(String) fn) async {
    final results = await eRunAll<String>(list, (item) => fn(es(item)));
    for (final result in results) {
      if (result != null && result.isNotEmpty) return result;
    }
    return null;
  }

  // ---- sources ----

  Future<dynamic> _getJson(String url) async {
    final response = await eHttp(url, headers: _jsonHeaders);
    if (!_ok(response)) return null;
    return _decode(eHttpBody(response));
  }

  List<ESubtitle> _toSubtitles(List<dynamic> list) {
    final out = <ESubtitle>[];
    for (final raw in list) {
      final item = eMap(raw);
      if (item.isEmpty || !eTruthy(item['file'])) continue;
      final label = eTruthy(item['label']) ? es(item['label']) : 'Subtitle';
      out.add(ESubtitle(
        url: '$_bkyBase/stream/${item['file']}',
        label: label,
        language: label,
      ));
    }
    return out;
  }

  Future<List<EStream>> _fetchSources(
      String slug, int episodeNumber, String provider, String lang) async {
    final data = await _getJson(
        '$_apiBase/$slug/episodes/$episodeNumber/sources?lang=$lang&provider=$provider');
    if (data == null) return <EStream>[];
    final map = eMap(data);
    final subtitles = _toSubtitles(eList(map['subtitles']));
    final langLabel = lang == 'dub' ? 'English' : 'Japanese';
    final providerLabel = provider.isEmpty
        ? provider
        : '${provider[0].toUpperCase()}${provider.substring(1)}';
    final label = 'AniKage • $providerLabel • $langLabel';
    final out = <EStream>[];
    for (final raw in eList(map['sources'])) {
      final source = eMap(raw);
      if (source.isEmpty || !eTruthy(source['url'])) continue;
      final isHls = source['isM3U8'] != false;
      out.add(EStream(
        url: '$_bkyBase${isHls ? '/m3u8/' : '/stream/'}${source['url']}',
        label: label,
        quality: '1080p',
        headers: _streamHeaders,
        subtitles: subtitles,
      ));
    }
    return out;
  }

  Future<List<List<EStream>?>> _gather(String slug, int episodeNumber) {
    final jobs = <List<String>>[];
    for (final provider in _sources) {
      for (final lang in _langs) {
        jobs.add(<String>[provider, lang]);
      }
    }
    return eRunAll<List<EStream>>(jobs, (job) {
      final row = eList(job);
      return _fetchSources(slug, episodeNumber, es(row[0]), es(row[1]));
    });
  }

  static List<EStream> _unique(List<List<EStream>?> groups) {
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

  static int? _parseInt(Object? raw) {
    final match = RegExp(r'^\s*([+-]?\d+)').firstMatch(es(raw));
    if (match == null) return null;
    return int.tryParse(match.group(1) ?? '');
  }
}
