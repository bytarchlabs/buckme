// AnimeCube, ported from the Eclipsia CloudStream source `vyranel.js`.
//
// Finds the anime slug from AnimeCube's sitemap, selects the episode slug from
// the Next.js RSC payload of the anime page, reads the source registry for the
// season tab, then resolves each source (Dailymotion or Rumble embeds) into a
// stream.

import 'dart:convert';

import 'eclipsia_framework.dart';

class VyranelSource extends ESiteSource {
  @override
  String get id => 'vyranel';

  @override
  String get name => 'Vyranel.';

  @override
  String get siteUrl => 'https://animecube.live';

  static const String _baseUrl = 'https://animecube.live';
  static const String _userAgent =
      'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 '
      '(KHTML, like Gecko) Chrome/157.0 Safari/537.36';

  @override
  Future<List<EStream>> streams(EQuery query) => guard(() async {
        var mediaType = eLower(query.mediaType).trim();
        if (mediaType == 'series' || mediaType == 'show' || mediaType == 'other') {
          mediaType = 'tv';
        }
        final animeRef = RegExp(r'^(kitsu|anilist):(\d+)(?::(\d+))?$',
                caseSensitive: false)
            .firstMatch(query.tmdbId.trim());
        var season = query.season;
        var episode = query.episode;
        if (animeRef != null) {
          mediaType = 'tv';
          season = 1;
          final refEpisode = animeRef?.group(3);
          episode = refEpisode != null
              ? eInt(refEpisode)
              : (episode != 0 ? episode : 1);
          if (episode < 1) return <EStream>[];
        }

        // A request returning the body text, or null on a network/HTTP error.
        Future<String?> fetchText(String url, [String? referer]) async {
          final response = await eHttp(url, headers: <String, String>{
            'User-Agent': _userAgent,
            'Referer': referer ?? '$_baseUrl/',
          });
          if (response.isEmpty) return null;
          final status = eInt(response['status']);
          if (status < 200 || status > 299) return null;
          return eHttpBody(response);
        }

        Future<dynamic> fetchJson(String url, [String? referer]) async {
          final text = await fetchText(url, referer);
          if (text == null) return null;
          try {
            return jsonDecode(text);
          } catch (_) {
            return null;
          }
        }

        String? titleOf(dynamic data) {
          if (data == null) return null;
          final item = eMap(data);
          final title =
              mediaType == 'tv' ? item['name'] : item['title'];
          return eTruthy(title) ? es(title) : null;
        }

        // The Next.js flight payload: pushed string chunks, joined and with
        // the JSON escaping undone.
        String extractRscPayload(String html) {
          final chunks = <String>[];
          for (final match in RegExp(
                  r'self\.__next_f\.push\(\[1,"((?:\\.|[^"\\])*)"\]\)')
              .allMatches(html)) {
            chunks.add(match.group(1) ?? '');
          }
          return chunks
              .join('')
              .replaceAllMapped(RegExp(r'\\u([0-9a-fA-F]{4})'),
                  (match) => String.fromCharCode(
                      int.parse(match.group(1) ?? '0', radix: 16)))
              .replaceAll(r'\/', '/')
              .replaceAll(r'\n', '\n')
              .replaceAll(r'\"', '"')
              .replaceAll(r'\\', '\\');
        }

        String? selectAnimeSlug(String xml, String title) {
          final seen = <String>{};
          final slugs = <String>[];
          for (final match
              in RegExp(r'/anime/([a-z0-9-]+)').allMatches(xml)) {
            final slug = match.group(1) ?? '';
            if (seen.add(slug)) slugs.add(slug);
          }
          final tokens = eLower(title)
              .replaceAll(RegExp(r'[^a-z0-9]+'), ' ')
              .trim()
              .split(' ');
          for (final slug in slugs) {
            final spaced = slug.replaceAll('-', ' ');
            var matched = true;
            for (final token in tokens) {
              if (!spaced.contains(token)) {
                matched = false;
                break;
              }
            }
            if (matched) return slug;
          }
          return null;
        }

        String? selectEpisodeSlug(
            String html, String animeSlug, int seasonNumber, int episodeNumber) {
          final rsc = extractRscPayload(html);
          final seen = <String>{};
          final eps = <Map<String, dynamic>>[];
          final escaped =
              animeSlug.replaceAllMapped(RegExp(r'[.*+?^${}()|[\]\\]'),
                  (match) => '\\${match.group(0)}');
          final pattern = RegExp('"($escaped-tab-(\\d+)-ep-(\\d+))"');
          for (final match in pattern.allMatches(rsc)) {
            final epSlug = match.group(1) ?? '';
            if (!seen.add(epSlug)) continue;
            eps.add(<String, dynamic>{
              'epSlug': epSlug,
              'tab': eInt(match.group(2)),
              'ep': eInt(match.group(3)),
              'index': eps.length,
            });
          }
          eps.sort((a, b) {
            final byTab = eInt(a['tab']) - eInt(b['tab']);
            if (byTab != 0) return byTab;
            final byEp = eInt(a['ep']) - eInt(b['ep']);
            if (byEp != 0) return byEp;
            return eInt(a['index']) - eInt(b['index']);
          });
          for (final entry in eps) {
            if (eInt(entry['tab']) == seasonNumber &&
                eInt(entry['ep']) == episodeNumber) {
              return es(entry['epSlug']);
            }
          }
          if (episodeNumber >= 1 &&
              episodeNumber <= eps.length &&
              eps[episodeNumber - 1] != null) {
            return es(eps[episodeNumber - 1]['epSlug']);
          }
          return null;
        }

        // The registry maps anime slug -> primary tab id -> season tab id ->
        // source version token.
        Map<String, dynamic>? selectSourceVersion(
            dynamic registry, String animeSlug, String epSlug) {
          final tabMatch = RegExp(r'-tab-(\d+)-ep-(\d+)').firstMatch(epSlug);
          if (tabMatch == null) return null;
          final seasonId = 'tab-${tabMatch.group(1)}';
          final root = eMap(registry);
          final bySeasonAll = eMap(root['bySeason']);
          final bySeason = eMap(bySeasonAll[animeSlug]);
          for (final primaryId in bySeason.keys) {
            final tabs = eMap(bySeason[primaryId]);
            final token = tabs[seasonId];
            if (eTruthy(tabs) && eTruthy(token)) {
              return <String, dynamic>{
                'primaryId': primaryId,
                'token': token,
                'seasonId': seasonId,
              };
            }
          }
          return null;
        }

        Future<List<EStream>> resolveDailymotionStreams(
            String videoId, String animeSlug) async {
          const referer = 'https://geo.dailymotion.com/';
          final data = await fetchJson(
            'https://geo.dailymotion.com/video/'
            '${Uri.encodeComponent(videoId)}.json?legacy=true&embedder='
            '${Uri.encodeComponent('$_baseUrl/anime/$animeSlug')}',
            referer,
          );
          final root = eMap(data);
          if (eTruthy(root['error'])) return <EStream>[];
          final qualities = eMap(root['qualities']);
          final auto = qualities['auto'];
          final masterUrl = auto is List && auto.isNotEmpty
              ? es(eMap(auto[0])['url'])
              : '';
          if (masterUrl.isEmpty) return <EStream>[];
          return <EStream>[
            EStream(
              url: masterUrl,
              label: 'AnimeCube \u2022 Dailymotion',
              quality: 'Auto',
              headers: <String, String>{
                'User-Agent': _userAgent,
                'Referer': referer,
              },
            ),
          ];
        }

        Future<List<EStream>> resolveRumbleStreams(String videoId) async {
          const referer = 'https://rumble.com/';
          final data = await fetchJson(
            'https://rumble.com/embedJS/u3/?request=video&ver=2&v='
            '${Uri.encodeComponent(videoId)}',
            '$_baseUrl/',
          );
          if (!eTruthy(data)) return <EStream>[];
          final root = eMap(data);
          final streams = <EStream>[];
          final headers = <String, String>{
            'User-Agent': _userAgent,
            'Referer': referer,
          };
          final ua = eMap(root['ua']);
          final hls = eMap(ua['hls']);
          final hlsAuto = eMap(hls['auto']);
          final hlsUrl = es(hlsAuto['url']);
          if (hlsUrl.isNotEmpty) {
            streams.add(EStream(
              url: hlsUrl,
              label: 'AnimeCube \u2022 Rumble',
              quality: 'Auto',
              headers: headers,
            ));
          }
          final mp4 = eMap(ua['mp4']);
          for (final qualityKey in mp4.keys) {
            final src = es(eMap(mp4[qualityKey])['url']);
            if (src.isEmpty) continue;
            streams.add(EStream(
              url: src,
              label: 'AnimeCube \u2022 Rumble',
              quality:
                  RegExp(r'^\d+$').hasMatch(qualityKey) ? '${qualityKey}p' : 'Auto',
              headers: headers,
            ));
          }
          return streams;
        }

        Future<List<EStream>> resolveSource(
            dynamic source, String animeSlug) async {
          final entry = eMap(source);
          final platform = es(entry['platform']);
          if (platform.isEmpty) return <EStream>[];
          if (platform == 'dailymotion' &&
              (eTruthy(entry['privateId']) || eTruthy(entry['videoId']))) {
            final videoId = eTruthy(entry['privateId'])
                ? es(entry['privateId'])
                : es(entry['videoId']);
            return resolveDailymotionStreams(videoId, animeSlug);
          }
          if (platform == 'rumble' && eTruthy(entry['videoId'])) {
            return resolveRumbleStreams(es(entry['videoId']));
          }
          return <EStream>[];
        }

        List<EStream> collect(List<List<EStream>?> lists) {
          final seen = <String>{};
          final streams = <EStream>[];
          for (final list in lists) {
            for (final stream in list ?? <EStream>[]) {
              if (!RegExp(r'^https?:', caseSensitive: false)
                  .hasMatch(stream.url)) {
                continue;
              }
              if (!seen.add(stream.url)) continue;
              streams.add(stream);
            }
          }
          return streams;
        }

        Future<List<EStream>> resolveSources(
          Map<String, dynamic> queryInfo,
          String animeSlug,
          String html,
          dynamic registry,
        ) async {
          final epSlug = selectEpisodeSlug(html, animeSlug,
              eInt(queryInfo['season']), eInt(queryInfo['episode']));
          if (epSlug == null) return <EStream>[];
          final version = selectSourceVersion(registry, animeSlug, epSlug);
          if (version == null) return <EStream>[];
          final sourcesUrl = '$_baseUrl/api/anime/$animeSlug/episode/$epSlug'
              '/sources?v=${Uri.encodeComponent(es(version['token']))}'
              '&primaryTabId=${Uri.encodeComponent(es(version['primaryId']))}'
              '&seasonId=${Uri.encodeComponent(es(version['seasonId']))}';
          final payload =
              await fetchJson(sourcesUrl, '$_baseUrl/anime/$animeSlug');
          final payloadMap = eMap(payload);
          final rawSources = payloadMap['sources'];
          final sources =
              rawSources is List ? rawSources : const <dynamic>[];
          final replies = await eRunAll<List<EStream>>(sources,
              (source) => resolveSource(source, animeSlug));
          return collect(replies);
        }

        // On phones the anime is located through the sitemap only; the guessed
        // slug probe belongs to the TV engine path.
        Map<String, dynamic>? locateAnime(String title, String sitemap) {
          final slug = selectAnimeSlug(sitemap, title);
          if (slug == null || slug.isEmpty) return null;
          return <String, dynamic>{'animeSlug': slug, 'html': null};
        }

        Map<String, dynamic>? buildQuery() {
          if (mediaType != 'movie' && mediaType != 'tv') return null;
          if (animeRef == null &&
              !RegExp(r'^\d+$').hasMatch(query.tmdbId)) {
            return null;
          }
          final info = <String, dynamic>{
            'tmdbUrl':
                '$kTmdbApi/$mediaType/${query.tmdbId}?api_key=$kTmdbKey',
            'season': 1,
            'episode': 1,
          };
          if (mediaType == 'movie') return info;
          if (season <= 0 || episode <= 0) return null;
          info['season'] = season;
          info['episode'] = episode;
          return info;
        }

        final queryInfo = buildQuery();
        if (queryInfo == null) return <EStream>[];

        final first = await eRunAll<dynamic>(
            <dynamic>['title', 'sitemap'], (rawTask) async {
          if (es(rawTask) == 'title') {
            if (animeRef == null) {
              return fetchJson(es(queryInfo['tmdbUrl']), kTmdbApi);
            }
            final info = await _fetchAnimeInfo(animeRef!);
            if (info != null && eTruthy(info['isMovie'])) {
              queryInfo['episode'] = 1;
            }
            return info == null
                ? null
                : <String, dynamic>{
                    'name': info['name'],
                    'title': info['name'],
                  };
          }
          return fetchText('$_baseUrl/sitemap.xml');
        });

        final title = titleOf(first[0]);
        if (title == null) return <EStream>[];
        final found = locateAnime(title, es(first[1]));
        if (found == null) return <EStream>[];
        final animeSlug = es(found['animeSlug']);
        final foundHtml = found['html'];

        final second = await eRunAll<dynamic>(
            <dynamic>['html', 'registry'], (rawTask) async {
          if (es(rawTask) == 'html') {
            if (eTruthy(foundHtml)) return foundHtml;
            return fetchText(
                '$_baseUrl/anime/${Uri.encodeComponent(animeSlug)}');
          }
          return fetchJson('$_baseUrl/api/anime-sources-versions',
              '$_baseUrl/anime/$animeSlug');
        });

        return resolveSources(
            queryInfo, animeSlug, es(second[0]), second[1]);
      });

  // Kitsu/AniList lookup for anime refs: titles, year, movie-ness.
  static Future<Map<String, dynamic>?> _fetchAnimeInfo(
      RegExpMatch animeRef) async {
    final source = eLower(animeRef.group(1));
    final id = animeRef.group(2) ?? '';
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
        },
      );
      final media = eMap(eMap(eMap(data)['data'])['Media']);
      if (media.isEmpty) return null;
      final names = eMap(media['title']);
      final titles = <String>[];
      for (final value in <Object?>[
        names['english'],
        names['romaji'],
        ...eList(media['synonyms']),
        names['native'],
      ]) {
        if (!eTruthy(value)) continue;
        final text = es(value);
        if (!titles.contains(text)) titles.add(text);
      }
      final limited = titles.take(8).toList();
      if (limited.isEmpty) return null;
      final startDate = eMap(media['startDate']);
      final startYear = eInt(startDate['year']);
      return <String, dynamic>{
        'name': limited[0],
        'titles': limited,
        'year': startYear != 0 ? startYear : null,
        'anilistId': es(media['id']),
        'isMovie': es(media['format']).toUpperCase() == 'MOVIE',
      };
    }

    final data = await eFetchJson(
      'https://kitsu.io/api/edge/anime/$id?include=mappings',
      headers: <String, String>{'Accept': 'application/vnd.api+json'},
    );
    final root = eMap(data);
    final node = eMap(root['data']);
    if (node['attributes'] == null) return null;
    final attributes = eMap(node['attributes']);
    final names = eMap(attributes['titles']);
    final titles = <String>[];
    for (final value in <Object?>[
      names['en'],
      names['en_us'],
      attributes['canonicalTitle'],
      names['en_jp'],
      names['ja_jp'],
      ...eList(attributes['abbreviatedTitles']),
    ]) {
      if (!eTruthy(value)) continue;
      final text = es(value);
      if (!titles.contains(text)) titles.add(text);
    }
    final limited = titles.take(8).toList();
    if (limited.isEmpty) return null;
    final mappings = <Map<String, dynamic>>[];
    for (final item in eList(root['included'])) {
      final attributesOfItem = eMap(eMap(item)['attributes']);
      if (attributesOfItem['externalSite'] == 'anilist/anime') {
        mappings.add(attributesOfItem);
      }
    }
    final startYear = eInt(eSlice(es(attributes['startDate']), 0, 4));
    return <String, dynamic>{
      'name': limited[0],
      'titles': limited,
      'year': startYear != 0 ? startYear : null,
      'anilistId': mappings.isNotEmpty ? es(mappings[0]['externalId']) : null,
      'isMovie': eLower(attributes['subtype']) == 'movie',
    };
  }
}
