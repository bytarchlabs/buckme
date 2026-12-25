// Toonix, ported from the Eclipsia CloudStream source `noctyx.js`.
//
// TV only. Builds a list of candidate titles (TMDB alternative titles, or
// AniList/Kitsu names for kitsu:/anilist: ids), slugifies them into Toonix show
// urls, finds the first episode page that carries a hydrax id and access
// token, then resolves the hydrax API into quality streams.

import 'dart:convert';

import 'eclipsia_framework.dart';

class NoctyxSource extends ESiteSource {
  @override
  String get id => 'noctyx';

  @override
  String get name => 'Toonix';

  @override
  String get siteUrl => 'https://toonix.bond';

  static const String _base = 'https://toonix.bond';
  static const String _userAgent =
      'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 '
      '(KHTML, like Gecko) Chrome/157.0.0.0 Safari/537.36';

  @override
  Future<List<EStream>> streams(EQuery query) => guard(() async {
        var season = query.season;
        var episode = query.episode;
        final animeMatch = RegExp(r'^(kitsu|anilist):(\d+)(?::(\d+))?$',
                caseSensitive: false)
            .firstMatch(query.tmdbId.trim());
        if (animeMatch != null) {
          season = 1;
          final refEpisode = animeMatch.group(3);
          episode = refEpisode != null && refEpisode.isNotEmpty
              ? eInt(refEpisode)
              : (episode != 0 ? episode : 1);
          if (episode < 1) return const <EStream>[];
        }

        if (query.mediaType != 'tv') return const <EStream>[];
        if (animeMatch == null &&
            !RegExp(r'^\d+$').hasMatch(query.tmdbId)) {
          return const <EStream>[];
        }
        if (season <= 0 || episode <= 0) return const <EStream>[];

        final titles = await _fetchTitles(query.tmdbId, animeMatch);
        return _gather(season, episode, titles);
      });

  Future<List<String>?> _fetchTitles(
      String id, RegExpMatch? animeMatch) async {
    if (animeMatch != null) {
      final info = await _fetchAnimeInfo(animeMatch);
      if (info == null) return null;
      if (eTruthy(info['isMovie'])) return null;
      return [for (final title in eList(info['titles'])) es(title)];
    }

    final url = '$kTmdbApi/tv/${Uri.encodeComponent(id)}'
        '?api_key=${Uri.encodeComponent(kTmdbKey)}&language=en-US'
        '&append_to_response=alternative_titles';
    final data = await _request(url, null, true);
    if (data is! Map) return null;
    final page = eMap(data);
    final alternatives = eList(eMap(page['alternative_titles'])['results']);
    return <String>[
      es(page['name']),
      es(page['original_name']),
      for (final alt in alternatives) es(eMap(alt)['title']),
    ];
  }

  Future<Map<String, dynamic>?> _fetchAnimeInfo(RegExpMatch match) async {
    final source = eLower(match.group(1));
    final id = match.group(2) ?? '';
    if (source == 'anilist') {
      final data = await ePostJson(
          'https://graphql.anilist.co',
          <String, dynamic>{
            'query': r'query($id:Int){Media(id:$id,type:ANIME){id format '
                r'startDate{year} synonyms title{romaji english native}}}',
            'variables': <String, dynamic>{'id': eInt(id)},
          },
          headers: <String, String>{
            'Content-Type': 'application/json',
            'Accept': 'application/json',
          });
      final media = eMap(eMap(eMap(data)['data'])['Media']);
      if (media.isEmpty) return null;
      final names = eMap(media['title']);
      final titles = _uniqueTitles(<Object?>[
        names['english'],
        names['romaji'],
        ...eList(media['synonyms']),
        names['native'],
      ]);
      if (titles.isEmpty) return null;
      final year = eInt(eMap(media['startDate'])['year']);
      return <String, dynamic>{
        'name': titles[0],
        'titles': titles,
        'year': year != 0 ? year : null,
        'anilistId': es(media['id']),
        'isMovie': es(media['format']).toUpperCase() == 'MOVIE',
      };
    }

    final data = await eFetchJson(
        'https://kitsu.io/api/edge/anime/$id?include=mappings',
        headers: const <String, String>{'Accept': 'application/vnd.api+json'});
    final attributes = eMap(eMap(eMap(data)['data'])['attributes']);
    if (attributes.isEmpty) return null;
    final map = eMap(attributes['titles']);
    final titles = _uniqueTitles(<Object?>[
      map['en'],
      map['en_us'],
      attributes['canonicalTitle'],
      map['en_jp'],
      map['ja_jp'],
      ...eList(attributes['abbreviatedTitles']),
    ]);
    if (titles.isEmpty) return null;

    final mappings = <Map<String, dynamic>>[];
    for (final raw in eList(eMap(data)['included'])) {
      final item = eMap(raw);
      if (es(eMap(item['attributes'])['externalSite']) == 'anilist/anime') {
        mappings.add(item);
      }
    }
    final year = eInt(eSlice(es(attributes['startDate']), 0, 4));
    return <String, dynamic>{
      'name': titles[0],
      'titles': titles,
      'year': year != 0 ? year : null,
      'anilistId':
          mappings.isNotEmpty ? es(eMap(mappings.first['attributes'])['externalId']) : null,
      'isMovie': eLower(attributes['subtype']) == 'movie',
    };
  }

  /// Deduplicated non-empty titles, at most eight.
  static List<String> _uniqueTitles(List<Object?> values) {
    final titles = <String>[];
    for (final value in values) {
      final title = es(value);
      if (title.isEmpty || titles.contains(title)) continue;
      titles.add(title);
    }
    return titles.length > 8 ? titles.sublist(0, 8) : titles;
  }

  /// GET/POST-free request helper: returns the body text (or decoded JSON), or
  /// null for a non-200 answer or a network failure.
  Future<Object?> _request(String url, String? referer, bool asJson) async {
    final headers = <String, String>{
      'User-Agent': _userAgent,
      'Accept': asJson ? 'application/json,*/*' : 'text/html,*/*;q=0.8',
      'Accept-Language': 'en-GB,en-US;q=0.9,en;q=0.8',
    };
    if (referer != null && referer.isNotEmpty) headers['Referer'] = referer;
    final response = await eHttp(url, headers: headers);
    if (response.isEmpty) return null;
    if (eInt(response['status'], 200) != 200) return null;
    final body = eHttpBody(response);
    if (!asJson) return body;
    try {
      return jsonDecode(body);
    } catch (_) {
      return null;
    }
  }

  static String _slugify(Object? name) {
    var text = eLower(name);
    text = text.replaceAll(RegExp("[\u2018\u2019'`]"), '');
    text = text.replaceAll(RegExp(r'[^a-z0-9]+'), '-');
    text = text.replaceAll(RegExp(r'^-+|-+$'), '');
    return text;
  }

  static int _weigh(Object? quality) {
    const weights = <String, int>{
      '4K': 5,
      '2160P': 5,
      '1440P': 4,
      '1080P': 3,
      '720P': 2,
      '480P': 1,
    };
    final key = es(quality).toUpperCase();
    return weights[key] ?? 0;
  }

  static String _qualityLabel(Object? raw) {
    final text = es(raw).isEmpty ? 'Auto' : es(raw);
    var out = text.replaceFirst(RegExp(r'^4k$', caseSensitive: false), '2160p');
    final match = RegExp(r'^(\d+)P$').firstMatch(out);
    if (match != null) out = '${match.group(1)}p';
    return out;
  }

  /// Finds the episode page: first non-null of the slug candidates.
  Future<Map<String, dynamic>?> _findPage(
      String slug, int season, int episode) async {
    final watchUrl = '$_base/show/$slug/$season/$episode';
    final html = await _request(watchUrl, '$_base/', false);
    if (html is! String || html.isEmpty) return null;
    final text = html;

    var episodeId =
        eGroup(text, r'hydrax/(\d{4,10})', caseSensitive: true);
    if (episodeId.isEmpty) {
      episodeId = eGroup(
          text,
          r'''["']episode[Ii]d["']\s*[:=]\s*["']?(\d{4,10})''',
          caseSensitive: true);
    }
    final pair = RegExp(
            r'''["']ms["']\s*:\s*(\d{13})\s*,\s*["']token["']\s*:\s*["']([A-Za-z0-9\-_]{43})["']''')
        .firstMatch(text);
    var accessToken = eGroup(
        text, r'(\d{10,20}\.[A-Za-z0-9\-_]{40,50})',
        caseSensitive: true);
    if (accessToken.isEmpty && pair != null) {
      accessToken = '${pair.group(1)}.${pair.group(2)}';
    }
    if (episodeId.isEmpty || accessToken.isEmpty) return null;
    return <String, dynamic>{
      'watchUrl': watchUrl,
      'episodeId': episodeId,
      'accessToken': accessToken,
    };
  }

  Future<List<EStream>> _gather(
      int season, int episode, List<String>? titles) async {
    if (titles == null) return const <EStream>[];
    final seenSlugs = <String>{};
    final slugs = <String>[];
    for (final title in titles) {
      final slug = _slugify(title);
      if (slug.isNotEmpty && seenSlugs.add(slug)) slugs.add(slug);
      if (slugs.length >= 6) break;
    }

    final pages = await eRunAll<Map<String, dynamic>>(
        slugs, (slug) => _findPage(es(slug), season, episode));
    Map<String, dynamic>? page;
    for (final found in pages) {
      if (found != null) {
        page = found;
        break;
      }
    }
    if (page == null) return const <EStream>[];

    final payload = await _request(
        '$_base/api/hydrax/${page['episodeId']}?t=${Uri.encodeComponent(es(page['accessToken']))}',
        es(page['watchUrl']),
        true);
    if (payload is! Map) return const <EStream>[];
    final data = eMap(payload);
    if (eTruthy(data['error']) || data['qualities'] is! List) {
      return const <EStream>[];
    }
    return _toStreams(eMapList(data['qualities']));
  }

  static List<EStream> _toStreams(List<Map<String, dynamic>> qualities) {
    final seen = <String>{};
    final items = <Map<String, dynamic>>[];
    for (final entry in qualities) {
      final src = es(entry['src']);
      if (!RegExp(r'^https?://', caseSensitive: false).hasMatch(src)) continue;
      if (!seen.add(src)) continue;
      items.add(<String, dynamic>{
        'src': src,
        'quality': _qualityLabel(entry['label']),
      });
    }

    final indexed = <MapEntry<int, Map<String, dynamic>>>[
      for (var i = 0; i < items.length; i++) MapEntry(i, items[i])
    ];
    indexed.sort((a, b) {
      final byWeight = _weigh(b.value['quality'])
          .compareTo(_weigh(a.value['quality']));
      if (byWeight != 0) return byWeight;
      return a.key.compareTo(b.key);
    });

    return <EStream>[
      for (final entry in indexed)
        EStream(
          url: es(entry.value['src']),
          label: 'Toonix',
          quality: es(entry.value['quality']),
          headers: <String, String>{
            'Referer': '$_base/',
            'User-Agent': _userAgent,
          },
        )
    ];
  }
}
