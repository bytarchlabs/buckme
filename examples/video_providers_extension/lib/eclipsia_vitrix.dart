// AniLight, ported from the Eclipsia CloudStream source `vitrix.js`.
//
// Looks the title up on AniLight's API (title names come from TMDB, or from
// Kitsu/AniList for anime ids), scores every search hit against the requested
// season and episode, then resolves the balancer links of the best matches
// into sub and dub streams.

import 'dart:convert';

import 'eclipsia_framework.dart';

class VitrixSource extends ESiteSource {
  @override
  String get id => 'vitrix';

  @override
  String get name => 'Vitrix.';

  @override
  String get siteUrl => 'https://anilight.live';

  static const String _baseUrl = 'https://anilight.live';
  static const String _apiBase = 'https://api.anilight.live/api';
  static const String _userAgent =
      'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 '
      '(KHTML, like Gecko) Chrome/157.0.0.0 Safari/537.36';

  static const Map<String, String> _subLangs = <String, String>{
    'ar': 'Arabic',
    'baq': 'Basque',
    'cat': 'Catalan',
    'cze': 'Czech',
    'dan': 'Danish',
    'de': 'German',
    'dut': 'Dutch',
    'en': 'English',
    'es': 'Spanish',
    'fil': 'Filipino',
    'fin': 'Finnish',
    'fr': 'French',
    'glg': 'Galician',
    'gre': 'Greek',
    'heb': 'Hebrew',
    'hrv': 'Croatian',
    'hun': 'Hungarian',
    'id': 'Indonesian',
    'it': 'Italian',
    'ja': 'Japanese',
    'ko': 'Korean',
    'may': 'Malay',
    'nob': 'Norwegian',
    'pol': 'Polish',
    'pt': 'Portuguese',
    'ro': 'Romanian',
    'ru': 'Russian',
    'rum': 'Romanian',
    'swe': 'Swedish',
    'th': 'Thai',
    'tur': 'Turkish',
    'ukr': 'Ukrainian',
    'vi': 'Vietnamese',
    'zh': 'Chinese',
  };

  @override
  Future<List<EStream>> streams(EQuery query) => guard(() async {
        // Mutable request state, shared by the local steps below.
        var mediaType = eLower(query.mediaType).trim();
        if (mediaType == 'series' || mediaType == 'show' || mediaType == 'other') {
          mediaType = 'tv';
        }
        final animeRef = RegExp(r'^(kitsu|anilist):(\d+)(?::(\d+))?$',
                caseSensitive: false)
            .firstMatch(query.tmdbId.trim());
        var season = query.season;
        var episode = query.episode;
        var wantTv = false;
        String? cachedSessionToken;

        if (animeRef != null) {
          mediaType = 'tv';
          season = 1;
          final refEpisode = animeRef?.group(3);
          episode = refEpisode != null
              ? eInt(refEpisode)
              : (episode != 0 ? episode : 1);
          if (episode < 1) return <EStream>[];
        }

        Map<String, String> buildHeaders(
            [Map<String, String> extra = const <String, String>{}]) {
          final headers = <String, String>{
            'User-Agent': _userAgent,
            'Accept': 'application/json, text/plain, */*',
            'Accept-Language': 'en-US,en;q=0.9',
            'Referer': '$_baseUrl/',
          };
          headers.addAll(extra);
          return headers;
        }

        Map<String, String> playHeaders() =>
            <String, String>{'User-Agent': _userAgent, 'Referer': '$_baseUrl/'};

        // A request that returns null when the network fails or the status is 0.
        Future<Map<String, dynamic>?> safeFetch(
          String url, {
          Map<String, String>? headers,
          String method = 'GET',
          String body = '',
          bool followRedirects = true,
        }) async {
          final response = await eHttp(url,
              method: method,
              headers: headers,
              body: body,
              followRedirects: followRedirects);
          if (response.isEmpty) return null;
          if (eInt(response['status']) == 0) return null;
          return response;
        }

        Future<dynamic> readJson(Map<String, dynamic>? response) async {
          if (response == null) return null;
          final status = eInt(response['status']);
          if (status < 200 || status > 299) return null;
          final body = eHttpBody(response);
          if (body.trim().isEmpty) return null;
          try {
            return jsonDecode(body);
          } catch (_) {
            return null;
          }
        }

        Future<dynamic> fetchJson(String url,
            [Map<String, String>? headers]) async {
          final response = await safeFetch(url, headers: headers ?? buildHeaders());
          return readJson(response);
        }

        Future<String?> ensureSession(bool forceRefresh) async {
          if (!forceRefresh && cachedSessionToken != null) {
            return cachedSessionToken;
          }
          final response = await safeFetch('$_apiBase/sources/verify',
              method: 'POST',
              headers: buildHeaders(
                  <String, String>{'Content-Type': 'application/json'}),
              body: jsonEncode(<String, dynamic>{'token': 'direct'}));
          final payload = await readJson(response);
          final token = eMap(payload)['sessionToken'];
          if (token is String && token.isNotEmpty) cachedSessionToken = token;
          return cachedSessionToken;
        }

        Future<List<dynamic>?> searchTitles(String text) async {
          final results = await fetchJson(
              '$_apiBase/search?q=${Uri.encodeComponent(text)}&hideAdult=true',
              buildHeaders());
          if (results == null) return null;
          if (results is List) {
            return <dynamic>[
              for (final media in results)
                if (media is Map && media['isAdult'] != true) media
            ];
          }
          return <dynamic>[];
        }

        // One sources call with a session token; reports whether the token was
        // rejected so the caller can retry with a fresh one.
        Future<Map<String, dynamic>> requestSources(
            String url, bool forceRefresh) async {
          final sessionToken = await ensureSession(forceRefresh);
          if (sessionToken == null) {
            return <String, dynamic>{'done': true, 'value': null};
          }
          final response = await safeFetch(url,
              headers: buildHeaders(
                  <String, String>{'x-source-session': sessionToken}));
          if (response != null) {
            final status = eInt(response['status']);
            if (status != 401 && status != 403) {
              return <String, dynamic>{
                'done': true,
                'value': await readJson(response),
              };
            }
          }
          return <String, dynamic>{'done': false, 'value': null};
        }

        Future<dynamic> fetchSources(
            String animeId, int ep, String language, bool useBackup) async {
          final url = '$_apiBase/sources?id=$animeId&episode=$ep'
              '&language=$language${useBackup ? '&backup=true' : ''}';
          final first = await requestSources(url, false);
          if (eTruthy(first['done'])) return first['value'];
          final second = await requestSources(url, true);
          return eTruthy(second['done']) ? second['value'] : null;
        }

        List<String> extractTokens(Map<String, dynamic> entry) {
          final raw = entry['url'];
          final values = raw is List
              ? raw
              : (raw == null ? const <dynamic>[] : <dynamic>[raw]);
          return <String>[
            for (final token in values)
              if (token is String && token.trim().isNotEmpty) token
          ];
        }

        // The balancer link redirects to the real stream; when redirects are
        // not followed the Location header carries it.
        Future<String?> resolveStreamUrl(String token) async {
          final balancerUrl = '$_apiBase/lb/e/$token';
          final response = await safeFetch(balancerUrl,
              headers: buildHeaders(), followRedirects: false);
          if (response == null) return null;
          final location = _header(response, 'location').trim();
          if (RegExp(r'^https?://', caseSensitive: false).hasMatch(location)) {
            return location;
          }
          final status = eInt(response['status']);
          if (status >= 300 && status < 400) return balancerUrl;
          if (status >= 200 && status <= 299) {
            final url = es(response['url']);
            return url.isNotEmpty && url != balancerUrl ? url : balancerUrl;
          }
          return null;
        }

        // Reads a playlist's declared heights; null when it is not a playlist.
        Future<Map<String, dynamic>?> probeHlsPlaylist(String url) async {
          final response = await safeFetch(url, headers: buildHeaders());
          if (response == null) return null;
          final status = eInt(response['status']);
          if (status < 200 || status > 299) return null;
          final playlist = eHttpBody(response);
          final text =
              playlist.startsWith('\uFEFF') ? playlist.substring(1) : playlist;
          if (!text.startsWith('#EXTM3U')) return null;
          var height = 0;
          for (final match
              in RegExp(r'RESOLUTION=\d+x(\d+)').allMatches(playlist)) {
            final value = eInt(match.group(1));
            if (value > height) height = value;
          }
          return <String, dynamic>{
            'url': url,
            'height': height != 0 ? height : null,
          };
        }

        String formatLanguageLabel(Object? rawLabel) {
          final label = eTrim(rawLabel);
          if (RegExp(r'[\sA-Z]').hasMatch(label)) return label;
          final parts = label.split('-');
          final code = parts.isEmpty ? '' : parts[0];
          final variantParts = parts.length > 1 ? parts.sublist(1) : <String>[];
          final languageName = _subLangs[code.toLowerCase()];
          if (languageName == null || variantParts.isEmpty) {
            return languageName ?? label;
          }
          final variant =
              const <String, String>{'signs': 'Signs', 'sdh': 'SDH'}[
                      variantParts[0]] ??
                  variantParts.join('-');
          return '$languageName ($variant)';
        }

        List<ESubtitle> collectSubtitleTracks(List<dynamic> tracks) {
          final seenLabels = <String>{};
          final subtitles = <ESubtitle>[];
          for (final rawTrack in tracks) {
            final track = eMap(rawTrack);
            final kind = es(track['kind']);
            if (eTruthy(track['kind']) && kind != 'captions') continue;
            final token =
                track['url'] is String ? eTrim(track['url']) : '';
            final labelPart =
                eTruthy(track['label']) ? eTrim(track['label']) : '';
            final langPart =
                eTruthy(track['lang']) ? eTrim(track['lang']) : '';
            final rawLabel = labelPart.isNotEmpty ? labelPart : langPart;
            if (token.isEmpty || rawLabel.isEmpty) continue;
            final label = formatLanguageLabel(rawLabel);
            if (!seenLabels.add(label.toLowerCase())) continue;
            subtitles.add(ESubtitle(
              url: '$_apiBase/proxy/captions?token='
                  '${Uri.encodeComponent(token)}',
              label: label,
              language: label,
            ));
          }
          return subtitles;
        }

        List<String> getTitleVariants(Map<String, dynamic> media) {
          final title = eMap(media['title']);
          final out = <String>[];
          for (final value in <Object?>[
            title['english'],
            title['romaji'],
            title['userPreferred'],
            title['native'],
          ]) {
            if (eTruthy(value)) out.add(es(value));
          }
          return out;
        }

        List<String> getNormalizedTitles(Map<String, dynamic> media) {
          final out = <String>[];
          for (final title in getTitleVariants(media)) {
            final normalized = _normalizeTitle(title);
            if (normalized.isNotEmpty) out.add(normalized);
          }
          return out;
        }

        int? parseSeasonNumber(Object? title) {
          final text = eLower(title);
          var match = RegExp(r'season\s*(\d+)').firstMatch(text) ??
              RegExp(r'(\d+)(?:st|nd|rd|th)\s*season').firstMatch(text);
          if (match != null) return eInt(match.group(1));
          match = RegExp(r'\b(ii|iii|iv|v)\b\s*$').firstMatch(text);
          if (match == null) return null;
          return const <String, int>{'ii': 2, 'iii': 3, 'iv': 4, 'v': 5}[
              match.group(1)];
        }

        int? findSeasonNumber(Map<String, dynamic> media) {
          for (final variant in getTitleVariants(media)) {
            final found = parseSeasonNumber(variant);
            if (found != null) return found;
          }
          return null;
        }

        int scoreMatch(
            Map<String, dynamic> media, Map<String, dynamic> target) {
          final targetNames = <String>[];
          for (final name in eList(target['names'])) {
            final normalized = _normalizeTitle(name);
            if (normalized.isNotEmpty) targetNames.add(normalized);
          }

          var score = 0;
          for (final title in getNormalizedTitles(media)) {
            for (final name in targetNames) {
              if (title == name) {
                if (score < 10) score = 10;
              } else if (title.startsWith(name) || name.startsWith(title)) {
                if (score < 6) score = 6;
              } else if (title.contains(name) || name.contains(title)) {
                if (score < 4) score = 4;
              }
            }
          }
          if (score == 0) return 0;

          final targetYear = target['year'];
          final mediaYear = media['seasonYear'];
          if (eTruthy(targetYear) && eTruthy(mediaYear)) {
            final delta = (eInt(mediaYear) - eInt(targetYear)).abs();
            score += delta == 0 ? 5 : (delta == 1 ? 2 : -3);
          }

          if (target['mediaType'] == 'movie') {
            score += es(media['format']) == 'MOVIE' ? 4 : -4;
          } else if (es(media['format']) == 'MOVIE') {
            score -= 3;
          }

          if (target['mediaType'] == 'tv') {
            final candidateSeason = findSeasonNumber(media);
            final targetSeason = eInt(target['season']);
            if (targetSeason > 1) {
              if (candidateSeason == targetSeason) {
                score += 6;
              } else if (candidateSeason != null) {
                score -= 4;
              }
            } else if (candidateSeason != null && candidateSeason > 1) {
              score -= 4;
            }
          }
          return score;
        }

        Future<Map<String, dynamic>?> fetchAnimeInfo() async {
          final ref = animeRef!;
          final source = eLower(ref.group(1));
          final id = ref.group(2) ?? '';
          if (source == 'anilist') {
            final data = await ePostJson(
              'https://graphql.anilist.co',
              <String, dynamic>{
                'query':
                    r'query($id:Int){Media(id:$id,type:ANIME){id format '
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
          final startYear =
              eInt(eSlice(es(attributes['startDate']), 0, 4));
          return <String, dynamic>{
            'name': limited[0],
            'titles': limited,
            'year': startYear != 0 ? startYear : null,
            'anilistId': mappings.isNotEmpty
                ? es(mappings[0]['externalId'])
                : null,
            'isMovie': eLower(attributes['subtype']) == 'movie',
          };
        }

        // Names, year and episode air dates for the requested title.
        Future<Map<String, dynamic>?> fetchTmdbMetadata(
            String id, String type, int? seasonArg) async {
          if (animeRef != null) {
            final info = await fetchAnimeInfo();
            if (info == null) return null;
            if (eTruthy(info['isMovie'])) {
              mediaType = 'movie';
              episode = 1;
              wantTv = false;
            }
            return <String, dynamic>{
              'names': eList(info['titles']).take(4).toList(),
              'year': info['year'],
              'seasonName': null,
              'episodeCount': null,
              'windowStart': null,
              'windowEnd': null,
              'episodeAirTimes': <String, int>{},
            };
          }

          final isTv = type == 'tv';
          final keyQuery = '?api_key=$kTmdbKey&language=en-US';
          final headers = <String, String>{'User-Agent': _userAgent};

          // The season request is the TV-engine heavy-season path guard: on
          // phones the whole season is always fetched.
          final replies = await eRunAll<dynamic>(<dynamic>[0, 1], (rawStep) async {
            final step = eInt(rawStep);
            if (step == 0) {
              return await fetchJson(
                  '$kTmdbApi/${isTv ? 'tv' : 'movie'}/$id$keyQuery', headers);
            }
            if (!isTv || seasonArg == null) return null;
            return await fetchJson(
                '$kTmdbApi/tv/$id/season/$seasonArg$keyQuery', headers);
          });

          if (replies[0] == null) return null;
          final details = eMap(replies[0]);
          final seasonDetails = eMap(replies[1]);

          final dateString = isTv
              ? (eTruthy(seasonDetails['air_date'])
                  ? es(seasonDetails['air_date'])
                  : es(details['first_air_date']))
              : es(details['release_date']);

          final names = <String>[];
          for (final value in isTv
              ? <Object?>[details['name'], details['original_name']]
              : <Object?>[details['title'], details['original_title']]) {
            if (!eTruthy(value)) continue;
            final text = es(value);
            if (!names.contains(text)) names.add(text);
          }

          final episodes = seasonDetails['episodes'] is List
              ? seasonDetails['episodes'] as List
              : const <dynamic>[];
          final episodeAirTimes = <String, int>{};
          for (final rawEpisode in episodes) {
            final entry = eMap(rawEpisode);
            final airTime = _dateParse(entry['air_date']);
            if (airTime != null) {
              episodeAirTimes[es(entry['episode_number'])] = airTime;
            }
          }
          int? windowStart;
          int? windowEnd;
          if (episodeAirTimes.isNotEmpty) {
            var low = episodeAirTimes.values.first;
            var high = low;
            for (final time in episodeAirTimes.values) {
              if (time < low) low = time;
              if (time > high) high = time;
            }
            windowStart = low;
            windowEnd = high;
          }

          final yearText = eSlice(dateString, 0, 4);
          final yearValue = eInt(yearText);
          return <String, dynamic>{
            'names': names,
            'year': yearValue != 0 ? yearValue : null,
            'seasonName':
                eTruthy(seasonDetails['name']) ? es(seasonDetails['name']) : null,
            'episodeCount': episodes.isNotEmpty ? episodes.length : null,
            'windowStart': windowStart,
            'windowEnd': windowEnd,
            'episodeAirTimes': episodeAirTimes,
          };
        }

        int? getStartTimestamp(Map<String, dynamic> media) {
          final date = eMap(media['startDate']);
          if (date.isEmpty || !eTruthy(date['year'])) return null;
          final year = eInt(date['year']);
          final month = eTruthy(date['month']) ? eInt(date['month']) : 1;
          final day = eTruthy(date['day']) ? eInt(date['day']) : 1;
          return DateTime.utc(year, month, day).millisecondsSinceEpoch;
        }

        // The anime that are the same show split across cours/seasons.
        List<Map<String, dynamic>> buildCourGroup(
          List<Map<String, dynamic>> allMedia,
          Map<String, dynamic> topMatch,
          Map<String, dynamic> metadata,
          int seasonNumber,
        ) {
          final targetNames = <String>[];
          for (final name in eList(metadata['names'])) {
            final normalized = _normalizeTitle(name);
            if (normalized.isNotEmpty) targetNames.add(normalized);
          }

          final group = <Map<String, dynamic>>[];
          for (final media in allMedia) {
            if (es(media['format']) == 'MOVIE') continue;
            if (media['id'] == topMatch['id']) {
              group.add(media);
              continue;
            }

            final startsWithTarget = getNormalizedTitles(media).any((title) =>
                targetNames.any((name) =>
                    title.startsWith(name) || name.startsWith(title)));
            if (!startsWithTarget) continue;

            final candidateSeason = findSeasonNumber(media);
            if (seasonNumber > 1
                ? (candidateSeason != null && candidateSeason != seasonNumber)
                : (candidateSeason != null && candidateSeason > 1)) {
              continue;
            }

            final startTimestamp = getStartTimestamp(media);
            if (startTimestamp == null) continue;

            if (metadata['windowStart'] != null) {
              final windowStart = eInt(metadata['windowStart']);
              final windowEnd = eInt(metadata['windowEnd']);
              if (startTimestamp < windowStart - 60 * 86400000 ||
                  startTimestamp > windowEnd + 60 * 86400000) {
                continue;
              }
            } else {
              if (!eTruthy(metadata['year'])) continue;
              final year = DateTime.fromMillisecondsSinceEpoch(
                      startTimestamp,
                      isUtc: true)
                  .year;
              if ((year - eInt(metadata['year'])).abs() > 1) continue;
            }
            group.add(media);
          }

          return _stableSort(group, (a, b) =>
              (getStartTimestamp(a) ?? 0) - (getStartTimestamp(b) ?? 0));
        }

        Map<String, dynamic>? mapEpisodeToCour(
          List<Map<String, dynamic>> courGroup,
          Map<String, dynamic> metadata,
          int episodeNumber,
        ) {
          if (courGroup.length < 2) return null;

          var episodeOffset = 0;
          for (var index = 0; index < courGroup.length; index++) {
            final rawCount = courGroup[index]['episodes'];
            final isLast = index == courGroup.length - 1;
            if (rawCount == null && !isLast) break;
            final courEpisodeCount = eInt(rawCount);
            if (isLast || episodeNumber <= episodeOffset + courEpisodeCount) {
              if (episodeNumber > episodeOffset) {
                return <String, dynamic>{
                  'id': courGroup[index]['id'],
                  'episode': episodeNumber - episodeOffset,
                };
              }
              break;
            }
            episodeOffset += courEpisodeCount;
          }

          final airTimes = eMap(metadata['episodeAirTimes']);
          final airTime = airTimes['$episodeNumber'];
          if (airTime == null) return null;

          Map<String, dynamic>? matchedCour;
          for (final media in courGroup) {
            final startTimestamp = getStartTimestamp(media);
            if (startTimestamp != null &&
                startTimestamp <= eInt(airTime) + 30 * 86400000) {
              matchedCour = media;
            }
          }
          if (matchedCour == null) return null;

          var episodesBefore = 0;
          for (var position = 0;
              courGroup[position]['id'] != matchedCour['id'];
              position++) {
            episodesBefore += eInt(courGroup[position]['episodes']);
          }
          return episodeNumber > episodesBefore
              ? <String, dynamic>{
                  'id': matchedCour['id'],
                  'episode': episodeNumber - episodesBefore,
                }
              : null;
        }

        Future<Map<String, dynamic>> findMatches(
          Map<String, dynamic> metadata,
          String type,
          int seasonNumber,
          int episodeNumber,
        ) async {
          final queries = <String>[
            for (final name in eList(metadata['names'])) es(name)
          ];
          void addQuery(String value) {
            if (!queries.contains(value)) queries.add(value);
          }

          if (type == 'tv' && seasonNumber > 1) {
            for (final name in eList(metadata['names'])) {
              addQuery('${es(name)} Season $seasonNumber');
            }
            final seasonName = es(metadata['seasonName']);
            if (seasonName.isNotEmpty &&
                !RegExp(r'^season\s*\d+$', caseSensitive: false)
                    .hasMatch(seasonName)) {
              addQuery('${es(eList(metadata['names']).isEmpty ? '' : eList(metadata['names'])[0])} '
                  '$seasonName');
              addQuery(seasonName);
            }
          }

          if (type == 'tv' &&
              ((metadata['episodeCount'] != null &&
                      eInt(metadata['episodeCount']) > 14) ||
                  episodeNumber > 14)) {
            for (final suffix in <String>[
              'Part 2',
              'Part 3',
              '2nd Cour',
              'Cour 2',
              'Season 2',
            ]) {
              addQuery(
                  '${es(eList(metadata['names']).isEmpty ? '' : eList(metadata['names'])[0])} '
                  '$suffix');
            }
          }

          // The TV engine stops searching after a failed search; on phones
          // every query is still issued.
          final searchResults = await eRunAll<List<dynamic>>(
              queries.take(9).toList(), (raw) async {
            final list = await searchTitles(es(raw));
            return list ?? <dynamic>[];
          });

          final ids = <dynamic>[];
          final allMedia = <Map<String, dynamic>>[];
          for (final list in searchResults) {
            for (final rawMedia in list ?? <dynamic>[]) {
              if (rawMedia is! Map) continue;
              final media = eMap(rawMedia);
              final mediaId = media['id'];
              if (mediaId == null) continue;
              final index = ids.indexOf(mediaId);
              if (index == -1) {
                ids.add(mediaId);
                allMedia.add(media);
              } else {
                allMedia[index] = media;
              }
            }
          }

          final targetNames = <String>[
            for (final name in eList(metadata['names'])) es(name)
          ];
          final seasonName = es(metadata['seasonName']);
          if (seasonName.isNotEmpty) targetNames.add(seasonName);
          final target = <String, dynamic>{
            'names': targetNames,
            'year': metadata['year'],
            'mediaType': type,
            'season': seasonNumber > 0 ? seasonNumber : 1,
          };

          final scored = <Map<String, dynamic>>[];
          for (final media in allMedia) {
            final score = scoreMatch(media, target);
            if (score >= 10) {
              scored.add(<String, dynamic>{'media': media, 'score': score});
            }
          }
          final ranked =
              _stableSort(scored, (a, b) => eInt(b['score']) - eInt(a['score']));
          return <String, dynamic>{'ranked': ranked, 'all': allMedia};
        }

        int? parseHeight(Object? qualityLabel) {
          final digits = es(qualityLabel).replaceAll(RegExp(r'\D'), '');
          if (digits.isEmpty) return null;
          final height = int.tryParse(digits);
          if (height == null || height < 100 || height > 4320) return null;
          return height;
        }

        // A JS array value; a non-array throws unless a string is tolerated.
        List<dynamic> listOf(Object? value, bool allowString) {
          // `value || []`: only JS-falsy values fall back to an empty array
          // (an empty list or map is truthy in JS).
          if (value == null ||
              value == false ||
              (value is num && (value == 0 || value.isNaN)) ||
              (value is String && value.isEmpty)) {
            return <dynamic>[];
          }
          if (value is List) return value;
          if (allowString && value is String) return <dynamic>[];
          throw FormatException('list');
        }

        Future<Map<String, dynamic>?> resolvePrimary(
            Map<String, dynamic> entry) async {
          final tokens = extractTokens(entry);
          final token = tokens.isEmpty ? '' : tokens[0];
          if (token.isEmpty) return null;
          final url = await resolveStreamUrl(token);
          if (url == null) return null;
          return <String, dynamic>{
            'url': url,
            'height': parseHeight(entry['quality']),
          };
        }

        // The TV engine stops probing after the first 1080p playlist; on
        // phones every token is probed and the first match in order wins.
        Future<Map<String, dynamic>?> resolveBackup(
            Map<String, dynamic> entry) async {
          final playlists = await eRunAll<Map<String, dynamic>>(
              extractTokens(entry), (rawToken) async {
            final url = await resolveStreamUrl(es(rawToken));
            if (url == null) return null;
            return probeHlsPlaylist(url);
          });
          for (final playlist in playlists) {
            if (playlist == null) continue;
            final height = playlist['height'];
            if (height == null || eInt(height) == 1080) return playlist;
          }
          return null;
        }

        Future<List<EStream>?> buildStreams(
            String animeId, int ep, String language) async {
          final isDub = language == 'dub';
          final audioName = isDub ? 'English' : 'Japanese';
          final streams = <EStream>[];
          final seenUrls = <String>{};

          void addStream(String provider, String url, int? height) {
            if (seenUrls.contains(url) || (height != null && height != 1080)) {
              return;
            }
            seenUrls.add(url);
            final label = '$provider \u2022 $audioName';
            streams.add(EStream(
              url: url,
              label: label,
              quality: height != null ? '${height}p' : 'Auto',
              height: height ?? 0,
              headers: playHeaders(),
            ));
          }

          final replies = await eRunAll<dynamic>(<dynamic>[false, true],
              (rawUseBackup) => fetchSources(
                  animeId, ep, language, rawUseBackup == true));
          final primary = replies[0];
          final backup = replies[1];
          final primarySources = listOf(eMap(primary)['sources'], false);
          final backupSources = listOf(eMap(backup)['sources'], true);
          final tracks = <dynamic>[
            ...listOf(eMap(primary)['tracks'], true),
            ...listOf(eMap(backup)['tracks'], true),
          ];

          final jobs = <Map<String, dynamic>>[
            for (final entry in primarySources)
              <String, dynamic>{'entry': entry, 'backup': false},
            for (final entry in backupSources)
              <String, dynamic>{'entry': entry, 'backup': true},
          ];

          Map<String, dynamic>? backupPlaylist;
          final resolved =
              await eRunAll<Map<String, dynamic>>(jobs, (rawJob) async {
            final job = eMap(rawJob);
            final entry = eMap(job['entry']);
            if (!eTruthy(job['backup'])) return resolvePrimary(entry);
            return resolveBackup(entry);
          });

          for (var index = 0; index < resolved.length; index++) {
            final result = resolved[index];
            if (result == null) continue;
            if (!eTruthy(jobs[index]['backup'])) {
              final height = result['height'];
              addStream('AniLight', es(result['url']),
                  height is int ? height : null);
            } else if (backupPlaylist == null) {
              backupPlaylist = result;
            }
          }
          final playlist = backupPlaylist;
          if (playlist != null) {
            addStream('MegaPlay', es(playlist['url']), null);
          }

          final subtitles = collectSubtitleTracks(tracks);
          if (subtitles.isNotEmpty) {
            for (var index = 0; index < streams.length; index++) {
              final stream = streams[index];
              streams[index] = EStream(
                url: stream.url,
                label: stream.label,
                quality: stream.quality,
                height: stream.height,
                headers: stream.headers,
                subtitles: subtitles,
              );
            }
          }
          return streams;
        }

        List<Map<String, dynamic>> buildAttempts(
          Map<String, dynamic> matches,
          Map<String, dynamic> metadata,
          bool isTv,
        ) {
          final keys = <String>[];
          final attempts = <Map<String, dynamic>>[];

          void addAttempt(Object? animeId, int targetEpisode) {
            final key = '$animeId:$targetEpisode';
            final attempt = <String, dynamic>{
              'animeId': animeId,
              'episode': targetEpisode,
            };
            final index = keys.indexOf(key);
            if (index == -1) {
              keys.add(key);
              attempts.add(attempt);
            } else {
              attempts[index] = attempt;
            }
          }

          final topMatches = <Map<String, dynamic>>[];
          for (final raw in eList(matches['ranked']).take(2)) {
            topMatches.add(eMap(eMap(raw)['media']));
          }
          if (isTv && topMatches.isNotEmpty) {
            final courMapping = mapEpisodeToCour(
              buildCourGroup(
                  eMapList(matches['all']), topMatches[0], metadata, season),
              metadata,
              episode,
            );
            if (courMapping != null) {
              addAttempt(
                  courMapping['id'], eInt(courMapping['episode']));
            }
          }
          for (final media in topMatches) {
            addAttempt(media['id'], isTv ? episode : 1);
          }
          return attempts;
        }

        Future<Map<String, dynamic>> runAttempt(
            Map<String, dynamic> attempt) async {
          try {
            final streamLists = await eRunAll<List<EStream>>(
                <dynamic>['sub', 'dub'],
                (rawLanguage) => buildStreams(es(attempt['animeId']),
                    eInt(attempt['episode']), es(rawLanguage)));
            if (streamLists[0] == null && streamLists[1] == null) {
              return <String, dynamic>{
                'failed': true,
                'streams': <EStream>[],
              };
            }
            final seenUrls = <String>{};
            final uniqueStreams = <EStream>[];
            for (final list in streamLists) {
              for (final stream in list ?? <EStream>[]) {
                if (!seenUrls.add(stream.url)) continue;
                uniqueStreams.add(stream);
              }
            }
            return <String, dynamic>{
              'failed': false,
              'streams': uniqueStreams,
            };
          } catch (_) {
            return <String, dynamic>{'failed': true, 'streams': <EStream>[]};
          }
        }

        Future<List<EStream>> tryAttempts(
            List<Map<String, dynamic>> attempts, int index) async {
          if (index >= attempts.length) return <EStream>[];
          final result = await runAttempt(attempts[index]);
          if (eTruthy(result['failed'])) return <EStream>[];
          final streams = <EStream>[
            for (final stream in eList(result['streams']))
              if (stream is EStream) stream
          ];
          if (streams.isNotEmpty) return streams;
          return tryAttempts(attempts, index + 1);
        }

        bool? buildQuery() {
          final isTv = mediaType == 'tv';
          if (animeRef == null &&
              !RegExp(r'^\d+$').hasMatch(query.tmdbId)) {
            return null;
          }
          if (!isTv && mediaType != 'movie') return null;
          if (isTv && (season <= 0 || episode <= 0)) return null;
          return isTv;
        }

        final queryIsTv = buildQuery();
        if (queryIsTv == null) return <EStream>[];
        wantTv = queryIsTv;

        final metadata = await fetchTmdbMetadata(
            query.tmdbId, mediaType, wantTv ? season : null);
        if (metadata == null) return <EStream>[];
        final names = eList(metadata['names']);
        if (names.isEmpty) return <EStream>[];

        final matches = await findMatches(metadata, mediaType, season, episode);
        if (eList(matches['ranked']).isEmpty) return <EStream>[];

        final attempts = buildAttempts(matches, metadata, wantTv);
        final sessionToken = await ensureSession(false);
        if (sessionToken == null) return <EStream>[];
        return tryAttempts(attempts, 0);
      });

  static String _header(Map<String, dynamic> response, String name) {
    final headers = eMap(response['headers']);
    final wanted = name.toLowerCase();
    for (final entry in headers.entries) {
      if (entry.key.toLowerCase() == wanted) return es(entry.value);
    }
    return '';
  }

  // JS Date.parse for the ISO dates the providers pass.
  static int? _dateParse(Object? value) {
    final text = es(value).trim();
    if (text.isEmpty) return null;
    if (RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(text)) {
      return DateTime.tryParse('${text}T00:00:00Z')?.millisecondsSinceEpoch;
    }
    return DateTime.tryParse(text)?.millisecondsSinceEpoch;
  }

  static String _normalizeTitle(Object? title) =>
      eLower(title).replaceAll(RegExp(r'[^a-z0-9]+'), '');

  static List<T> _stableSort<T>(List<T> items, int Function(T a, T b) compare) {
    final indexed = <MapEntry<int, T>>[
      for (var index = 0; index < items.length; index++)
        MapEntry<int, T>(index, items[index])
    ];
    indexed.sort((a, b) {
      final result = compare(a.value, b.value);
      return result != 0 ? result : a.key - b.key;
    });
    return <T>[for (final entry in indexed) entry.value];
  }
}
