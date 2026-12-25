// Re:ANIME, ported from the Eclipsia CloudStream source `praxiel.js`.
//
// Resolves the title on Re:ANIME (by TMDB id, or a kitsu/anilist reference),
// reads the server list for the season/episode, then turns every embed into an
// MKV download link. The HLS path, off by default in the original, rewrites
// each master playlist into data-uri playlists.

import 'dart:convert';

import 'eclipsia_framework.dart';

class PraxielSource extends ESiteSource {
  @override
  String get id => 'praxiel';

  @override
  String get name => 'Praxiel.';

  @override
  String get siteUrl => _base;

  static const String _provider = 'Re:ANIME';
  static const String _base = 'https://reanime.to';
  static const String _apiBase = 'https://flixcloud.cc';
  static const String _encDecApi = 'https://enc-dec.app/api';
  static const String _userAgent =
      'Mozilla/5.0 (Linux; Android 16; Pixel 8) AppleWebKit/537.36 '
      '(KHTML, like Gecko) Chrome/157.0.0.0 Mobile Safari/537.36';

  /// The original reads an `hlsEnabled` scraper setting that defaults to off.
  /// BuckMe has no scraper settings, so HLS stays off and MKV is returned.
  static const bool _hlsEnabled = false;

  static const Map<String, String> _jsonHeaders = <String, String>{
    'User-Agent': _userAgent,
    'Accept': 'application/json',
  };

  @override
  Future<List<EStream>> streams(EQuery query) => guard(() async {
        var mediaType = eLower(eTrim(query.mediaType));
        if (mediaType == 'series' ||
            mediaType == 'show' ||
            mediaType == 'other') {
          mediaType = 'tv';
        }
        final animeRef = RegExp(r'^(kitsu|anilist):(\d+)(?::(\d+))?$',
                caseSensitive: false)
            .firstMatch(eTrim(query.tmdbId));
        var season = query.season;
        var episode = query.episode;
        if (animeRef != null) {
          mediaType = 'tv';
          season = 1;
          final rawEpisode = animeRef.group(3);
          episode = rawEpisode != null && rawEpisode.isNotEmpty
              ? eInt(rawEpisode)
              : (episode != 0 ? episode : 1);
          if (!(episode >= 1)) return const <EStream>[];
        }
        final isTv = mediaType == 'tv';
        if (mediaType != 'movie' && !isTv) return const <EStream>[];
        if (animeRef == null &&
            !RegExp(r'^\d+$').hasMatch(query.tmdbId)) {
          return const <EStream>[];
        }
        if (isTv && (season <= 0 || episode <= 0)) return const <EStream>[];
        final number = isTv ? season : 1;
        final episodeNumber = isTv ? episode : 1;

        final servers = await _locateServers(
          number: number,
          episodeNumber: episodeNumber,
          mediaType: mediaType,
          tmdbId: query.tmdbId,
          animeRef: animeRef,
        );
        if (servers.isEmpty) return const <EStream>[];

        final embeds = _extractEmbeds(servers);
        final replies = await eRunAll<List<Map<String, dynamic>>>(
            embeds, (embed) => _collectServerStreams(eMap(embed)));
        return <EStream>[
          for (final stream in _byRank(_dedupeStreams(_flatten(replies))))
            _toStream(stream)
        ];
      });

  // ---- locating the servers -------------------------------------------------

  Future<List<Map<String, dynamic>>> _locateServers({
    required int number,
    required int episodeNumber,
    required String mediaType,
    required String tmdbId,
    required RegExpMatch? animeRef,
  }) async {
    if (animeRef != null) {
      final info = await _fetchAnimeInfo(
          eLower(animeRef.group(1)), animeRef.group(2) ?? '');
      if (info == null || es(info['anilistId']).isEmpty) {
        return const <Map<String, dynamic>>[];
      }
      final target = info['isMovie'] == true ? 1 : episodeNumber;
      return _fetchServerList('/api/flix/${es(info['anilistId'])}/$target');
    }
    final direct = await _fetchServerList(
        '/api/flix/0/$episodeNumber?tmdb=${Uri.encodeQueryComponent(tmdbId)}'
        '&season=$number');
    if (direct.isNotEmpty) return direct;
    return _searchServers(number, episodeNumber, mediaType, tmdbId);
  }

  /// The TMDB title is searched on Re:ANIME, and the first candidate whose
  /// AniList id and TMDB id/season match is used.
  Future<List<Map<String, dynamic>>> _searchServers(
      int number, int episodeNumber, String mediaType, String tmdbId) async {
    final kind = mediaType == 'tv' ? 'tv' : 'movie';
    final details =
        await eFetchJson('$kTmdbApi/$kind/$tmdbId?api_key=$kTmdbKey');
    if (details == null) return const <Map<String, dynamic>>[];
    final info = eMap(details);
    final titles = <String>[];
    void addTitle(Object? value) {
      final title = es(value);
      if (title.isNotEmpty && !titles.contains(title)) titles.add(title);
    }

    addTitle(info['name']);
    addTitle(info['title']);
    addTitle(info['original_name']);
    addTitle(info['original_title']);

    final slugLists = await eRunAll<List<String>>(
        titles.take(3).toList(), (title) => _searchSlugs(es(title)));
    final slugs = <String>[];
    for (final list in slugLists) {
      if (list == null) continue;
      for (final slug in list) {
        if (!slugs.contains(slug)) slugs.add(slug);
      }
    }

    final candidates = await eRunAll<Map<String, dynamic>>(
        slugs.take(10).toList(), (slug) => _fetchAnime(es(slug)));
    final targetId = eInt(tmdbId);
    for (final candidate in candidates) {
      if (candidate != null &&
          _matchesTarget(candidate, targetId, number, mediaType)) {
        return _fetchServerList(
            '/api/flix/${candidate['anilist_id']}/$episodeNumber');
      }
    }
    return const <Map<String, dynamic>>[];
  }

  bool _matchesTarget(
      Map<String, dynamic> candidate, int targetId, int number, String mediaType) {
    if (!eTruthy(candidate['anilist_id'])) return false;
    if (eInt(candidate['themoviedb_id']) != targetId) return false;
    final seasons = candidate['external_seasons'];
    final tmdbSeason = seasons is Map ? eMap(seasons)['tmdb'] : null;
    return !(mediaType == 'tv' && tmdbSeason != null && tmdbSeason != number);
  }

  Future<List<Map<String, dynamic>>> _fetchServerList(String path) async {
    final response = await eFetchJson('$_base$path',
        headers: <String, String>{
          ..._jsonHeaders,
          'Referer': '$_base/watch/',
        });
    final map = eMap(response);
    if (map['success'] != true) return const <Map<String, dynamic>>[];
    final servers = map['servers'];
    if (servers is! List) return const <Map<String, dynamic>>[];
    return <Map<String, dynamic>>[
      for (final server in servers)
        if (server is Map) eMap(server)
    ];
  }

  Future<List<String>> _searchSlugs(String title) async {
    final result = await eFetchJson(
        '$_base/api/v1/search?q=${Uri.encodeQueryComponent(title)}'
        '&limit=10&offset=0',
        headers: <String, String>{..._jsonHeaders, 'Referer': '$_base/'});
    final slugs = <String>[];
    for (final item in eList(eMap(result)['results'])) {
      final value = eMap(item)['anime_id'];
      if (eTruthy(value)) slugs.add(es(value));
    }
    return slugs;
  }

  Future<Map<String, dynamic>?> _fetchAnime(String slug) async {
    final data = await eFetchJson(
        '$_base/api/v1/anime/${Uri.encodeQueryComponent(slug)}',
        headers: <String, String>{..._jsonHeaders, 'Referer': '$_base/'});
    return data == null ? null : eMap(data);
  }

  /// AniList's GraphQL API or Kitsu's REST API, for kitsu:/anilist: queries.
  Future<Map<String, dynamic>?> _fetchAnimeInfo(
      String source, String id) async {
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
      if (data == null) return null;
      final media = eMap(eMap(eMap(data)['data'])['Media']);
      if (media.isEmpty) return null;
      final names = eMap(media['title']);
      final titles = <String>[];
      void addTitle(Object? value) {
        final title = es(value);
        if (title.isNotEmpty && !titles.contains(title)) titles.add(title);
      }

      addTitle(names['english']);
      addTitle(names['romaji']);
      for (final synonym in eList(media['synonyms'])) addTitle(synonym);
      addTitle(names['native']);
      final limited = titles.take(8).toList();
      if (limited.isEmpty) return null;
      final startDate = eMap(media['startDate']);
      final year = eInt(startDate['year']);
      return <String, dynamic>{
        'name': limited[0],
        'titles': limited,
        'year': year > 0 ? year : null,
        'anilistId': es(media['id']),
        'isMovie': es(media['format']).toUpperCase() == 'MOVIE',
      };
    }

    final data = await eFetchJson(
      'https://kitsu.io/api/edge/anime/$id?include=mappings',
      headers: <String, String>{'Accept': 'application/vnd.api+json'},
    );
    if (data == null) return null;
    final attributes = eMap(eMap(eMap(data)['data'])['attributes']);
    if (attributes.isEmpty) return null;
    final map = eMap(attributes['titles']);
    final titles = <String>[];
    void addTitle(Object? value) {
      final title = es(value);
      if (title.isNotEmpty && !titles.contains(title)) titles.add(title);
    }

    addTitle(map['en']);
    addTitle(map['en_us']);
    addTitle(attributes['canonicalTitle']);
    addTitle(map['en_jp']);
    addTitle(map['ja_jp']);
    for (final title in eList(attributes['abbreviatedTitles'])) {
      addTitle(title);
    }
    final limited = titles.take(8).toList();
    if (limited.isEmpty) return null;
    String? anilistId;
    for (final item in eList(eMap(data)['included'])) {
      final included = eMap(eMap(item)['attributes']);
      if (included['externalSite'] == 'anilist/anime') {
        anilistId = es(included['externalId']);
        break;
      }
    }
    final start = es(attributes['startDate']);
    final year = eInt(start.length >= 4 ? start.substring(0, 4) : start);
    return <String, dynamic>{
      'name': limited[0],
      'titles': limited,
      'year': year != 0 ? year : null,
      'anilistId': anilistId,
      'isMovie': eLower(attributes['subtype']) == 'movie',
    };
  }

  // ---- embeds and the MKV download ------------------------------------------

  /// The server list, deduped by link (without query) plus server name, and
  /// without the "HD-2" servers.
  List<Map<String, dynamic>> _extractEmbeds(
      List<Map<String, dynamic>> servers) {
    final seen = <String>{};
    final embeds = <Map<String, dynamic>>[];
    for (final server in servers) {
      final rawLink = server['dataLink'];
      final link =
          rawLink is String && rawLink.startsWith('http') ? rawLink : null;
      if (link == null) continue;
      final serverName =
          eTrim(eTruthy(server['serverName']) ? server['serverName'] : 'HD');
      if (RegExp(r'^hd-?2$', caseSensitive: false).hasMatch(serverName)) {
        continue;
      }
      final key = '${link.split('?')[0]}$serverName';
      if (!seen.add(key)) continue;
      embeds.add(<String, dynamic>{
        'link': link,
        'audioType': server['dataType'],
      });
    }
    return embeds;
  }

  Future<List<Map<String, dynamic>>> _collectServerStreams(
      Map<String, dynamic> embed) async {
    final link = es(embed['link']);
    final replies = await eRunAll<dynamic>(<dynamic>[
      () => _hlsEnabled
          ? _collectHlsStreams(link)
          : Future<List<Map<String, dynamic>>>.value(
              const <Map<String, dynamic>>[]),
      () => _resolveDownloadLink(link),
    ], (job) async => await job());

    final streams = <Map<String, dynamic>>[];
    final hls = replies[0];
    if (hls is List) {
      for (final stream in hls) {
        if (stream is Map) streams.add(eMap(stream));
      }
    }
    final download = replies[1];
    if (download is Map) {
      final file = eMap(download);
      streams.add(<String, dynamic>{
        'name': _provider,
        'title': _provider,
        'url': file['url'],
        'quality': '1080p \u2022 MKV',
        'headers': file['headers'],
        'rank': embed['audioType'] == 'dub' ? 16 : 17,
      });
    }
    return streams;
  }

  /// The flixcloud /d/<id>/__data.json payload carries the file uuid, a JWT and
  /// the download host; the progress endpoint tells whether the file failed.
  Future<Map<String, dynamic>?> _resolveDownloadLink(String embedUrl) async {
    final idMatch =
        RegExp(r'/e/([a-z0-9]+)', caseSensitive: false).firstMatch(embedUrl);
    if (idMatch == null) return null;
    final headers = <String, String>{
      'Accept': '*/*',
      'Referer': '$_apiBase/',
      'User-Agent': _userAgent,
    };
    final payload = await eFetch('$_apiBase/d/${idMatch.group(1)}/__data.json',
        headers: headers);
    if (payload.isEmpty) return null;

    final fileMatch = RegExp(
            r'[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}',
            caseSensitive: false)
        .firstMatch(payload);
    final tokenMatch = RegExp(r'eyJ[\w-]+\.[\w-]+\.[\w-]+').firstMatch(payload);
    if (fileMatch == null || tokenMatch == null) return null;

    final hostMatch =
        RegExp(r'https://fetch\d*\.flixcloud\.cc').firstMatch(payload);
    final fetchHost = hostMatch?.group(0) ?? _apiBase;
    final file = fileMatch.group(0) ?? '';
    final token = tokenMatch.group(0) ?? '';
    final progress = await eFetch(
        '$fetchHost/download/$file/progress?token=$token',
        headers: headers);
    if (progress.contains('"status":"failed"')) return null;
    return <String, dynamic>{
      'url': '$fetchHost/download/$file?token=$token',
      'headers': headers,
    };
  }

  // ---- the HLS path (off by default) ----------------------------------------

  Future<List<Map<String, dynamic>>> _collectHlsStreams(
      String embedUrl) async {
    try {
      final embed = await _resolveEmbed(embedUrl);
      if (embed == null) return const <Map<String, dynamic>>[];
      final masters = await _buildMasterPlaylists(embed);
      final subtitles = _toSubtitleTracks(embed['subtitles']);
      final out = <Map<String, dynamic>>[];
      for (final master in masters) {
        final isDub = master['language'] == 'dub';
        final label = '$_provider \u2022 ${isDub ? 'English' : 'Japanese'}';
        out.add(<String, dynamic>{
          'name': label,
          'title': label,
          'url': master['url'],
          'quality': '1080p \u2022 HLS',
          'type': 'hls',
          'headers': <String, String>{
            'User-Agent': _userAgent,
            'Referer': '$_apiBase/',
          },
          'subtitles': <Map<String, String>>[
            for (final subtitle in subtitles)
              <String, String>{
                'url': subtitle['url'] ?? '',
                'language': subtitle['language'] ?? '',
                'name': subtitle['name'] ?? '',
              }
          ],
          'rank': isDub ? 18 : 19,
        });
      }
      return out;
    } catch (_) {
      return const <Map<String, dynamic>>[];
    }
  }

  /// Unpacks the flixcloud embed: the inline `type: "data", data: {...}`
  /// literal is decrypted by enc-dec.app into a token, the token lists the
  /// streams, and the manifest is fetched through the parse endpoint.
  Future<Map<String, dynamic>?> _resolveEmbed(String embedUrl) async {
    final page = await eFetch(embedUrl, headers: <String, String>{
      'User-Agent': _userAgent,
      'Referer': '$_base/',
    });
    final found = page.isEmpty
        ? null
        : RegExp(r'type:\s*"data",\s*data:\s*(\{[\s\S]*?\})\s*,\s*uses:')
            .firstMatch(page);
    final rawData = found?.group(1);
    if (rawData == null || rawData.isEmpty) return null;

    Map<String, dynamic> parsed;
    try {
      parsed = eMap(_parseJsObjectLiteral(rawData));
    } catch (_) {
      return null;
    }
    final subtitles = parsed['subtitles'];
    final payload = <String, dynamic>{};
    parsed.forEach((key, value) {
      if (key != 'subtitles') payload[key] = value;
    });

    final tokenResult =
        await _callEncDec('/dec-flixcloud?type=token', <String, dynamic>{
      'data': payload,
    });
    if (tokenResult == null || !eTruthy(tokenResult['token'])) return null;

    final streamResponse = await eFetchJson(
        '$_apiBase/api/m3u8/${es(tokenResult['token'])}',
        headers: <String, String>{
          'User-Agent': _userAgent,
          'Referer': '$_base/',
        });
    if (streamResponse == null) return null;

    final streamResult =
        await _callEncDec('/dec-flixcloud?type=stream', <String, dynamic>{
      'data': <String, dynamic>{
        'context': tokenResult['context'],
        'stream_response': streamResponse,
      },
    });
    if (streamResult == null ||
        !eTruthy(streamResult['stream']) ||
        !eTruthy(streamResult['context'])) {
      return null;
    }

    final context = eMap(streamResult['context']);
    final manifestUrl = '$_encDecApi/parse-flixcloud'
        '?url=${Uri.encodeComponent(es(streamResult['stream']))}'
        '&w_payload=${Uri.encodeComponent(es(context['w_payload']))}';
    final manifest = await eFetch(manifestUrl, headers: <String, String>{
      'User-Agent': _userAgent,
      'Referer': '$_apiBase/',
    });
    if (manifest.isEmpty || !manifest.contains('#EXTM3U')) return null;
    return <String, dynamic>{
      'manifestUrl': manifestUrl,
      'manifest': manifest,
      'subtitles': subtitles is List ? subtitles : <dynamic>[],
    };
  }

  Future<Map<String, dynamic>?> _callEncDec(String path, Object? body) async {
    final payload = await ePostJson('$_encDecApi$path', body,
        headers: <String, String>{
          'Content-Type': 'application/json',
          'User-Agent': _userAgent,
        });
    final map = eMap(payload);
    if (map['status'] != 200 || !eTruthy(map['result'])) return null;
    return eMap(map['result']);
  }

  /// Turns the JS object literal in the embed page into JSON: bare words
  /// before `:` become keys, other bare words become null, `!0`/`!1` become
  /// booleans, and trailing commas are dropped before decoding.
  dynamic _parseJsObjectLiteral(String source) {
    final buffer = StringBuffer();
    var cursor = 0;
    while (cursor < source.length) {
      final ch = source[cursor];
      if (ch == '"' || ch == "'") {
        var end = cursor + 1;
        var body = '';
        while (end < source.length && source[end] != ch) {
          if (source[end] == '\\') {
            body += source[end] +
                (end + 1 < source.length ? source[end + 1] : '');
            end += 2;
          } else {
            body += source[end];
            end += 1;
          }
        }
        if (ch == '"') {
          buffer.write('"$body"');
        } else {
          buffer.write(jsonEncode(body.replaceAll(RegExp(r"\\'"), "'")));
        }
        cursor = end + 1;
      } else if (RegExp(r'[A-Za-z_$]').hasMatch(ch)) {
        var wordEnd = cursor;
        while (wordEnd < source.length &&
            RegExp(r'[\w$]').hasMatch(source[wordEnd])) {
          wordEnd += 1;
        }
        final word = source.substring(cursor, wordEnd);
        var lookahead = wordEnd;
        while (lookahead < source.length &&
            RegExp(r'\s').hasMatch(source[lookahead])) {
          lookahead += 1;
        }
        if (lookahead < source.length && source[lookahead] == ':') {
          buffer.write(jsonEncode(word));
        } else if (word == 'void') {
          if (lookahead < source.length && source[lookahead] == '0') {
            lookahead += 1;
          }
          buffer.write('null');
          wordEnd = lookahead;
        } else if (word == 'true' || word == 'false' || word == 'null') {
          buffer.write(word);
        } else {
          buffer.write('null');
        }
        cursor = wordEnd;
      } else if (ch == '!' &&
          cursor + 1 < source.length &&
          (source[cursor + 1] == '0' || source[cursor + 1] == '1')) {
        buffer.write(source[cursor + 1] == '0' ? 'true' : 'false');
        cursor += 2;
      } else {
        buffer.write(ch);
        cursor += 1;
      }
    }
    final json = buffer
        .toString()
        .replaceAllMapped(RegExp(r',(\s*[}\]])'), (match) => match.group(1) ?? '');
    return jsonDecode(json);
  }

  /// Rebuilds one master playlist per audio variant (sub/dub), with each
  /// variant and audio track replaced by a data-uri playlist.
  Future<List<Map<String, dynamic>>> _buildMasterPlaylists(
      Map<String, dynamic> embed) async {
    final manifestUrl = es(embed['manifestUrl']);
    final lines = _clean(es(embed['manifest']));
    final built = _buildVariants(lines);
    final variants = eMapList(built['variants']);
    final audioSet =
        built['audioSet'] is Set<int> ? built['audioSet'] as Set<int> : <int>{};
    final urls = _playlistUrlsOf(lines, audioSet, variants, manifestUrl);
    final dataUris =
        await eRunAll<String>(urls, (url) => _fetchPlaylistDataUri(es(url)));
    final dataUriByUrl = <String, String>{};
    for (var i = 0; i < urls.length; i++) {
      final dataUri = dataUris[i];
      if (dataUri != null && dataUri.isNotEmpty) {
        dataUriByUrl[urls[i]] = dataUri;
      }
    }
    final out = <Map<String, dynamic>>[];
    for (final variant in variants) {
      final rendered =
          _renderMaster(lines, audioSet, variant, manifestUrl, dataUriByUrl);
      if (rendered != null) out.add(rendered);
    }
    return out;
  }

  /// The audio tracks decide the variants: "sub" keeps non-English audio,
  /// "dub" keeps English audio.
  Map<String, dynamic> _buildVariants(List<String> lines) {
    final audioIndexes = <int>[];
    for (var i = 0; i < lines.length; i++) {
      final line = lines[i];
      if (line.startsWith('#EXT-X-MEDIA') && line.contains('TYPE=AUDIO')) {
        audioIndexes.add(i);
      }
    }
    final english = <int>[
      for (final i in audioIndexes)
        if (_isEnglishTrack(lines[i])) i
    ];
    final other = <int>[
      for (final i in audioIndexes)
        if (!english.contains(i)) i
    ];
    final variants = <Map<String, dynamic>>[];
    if (audioIndexes.isEmpty) {
      variants.add(<String, dynamic>{'language': 'sub', 'keep': <int>{}});
    } else {
      if (other.isNotEmpty) {
        variants.add(<String, dynamic>{
          'language': 'sub',
          'keep': other.toSet(),
        });
      }
      if (english.isNotEmpty) {
        variants.add(<String, dynamic>{
          'language': 'dub',
          'keep': english.toSet(),
        });
      }
    }
    return <String, dynamic>{
      'variants': variants,
      'audioSet': audioIndexes.toSet(),
    };
  }

  bool _isEnglishTrack(String mediaLine) {
    final lang = eLower(_matchGroup(mediaLine, RegExp(r'LANGUAGE="([^"]*)"')) ?? '');
    final name = eLower(_matchGroup(mediaLine, RegExp(r'NAME="([^"]*)"')) ?? '');
    return lang.startsWith('en') || name.contains('english');
  }

  List<String> _playlistUrlsOf(List<String> lines, Set<int> audioSet,
      List<Map<String, dynamic>> variants, String manifestUrl) {
    final kept = <int>{};
    for (final variant in variants) {
      final keep = variant['keep'];
      if (keep is Set<int>) kept.addAll(keep);
    }
    final urls = <String>[];
    var expectingVariantUrl = false;
    for (var i = 0; i < lines.length; i++) {
      final line = lines[i];
      if (audioSet.contains(i)) {
        if (!kept.contains(i)) continue;
        final uri = _matchGroup(line, RegExp(r'URI="([^"]+)"'));
        final absolute =
            uri == null ? null : _toAbsoluteUrl(uri, manifestUrl);
        if (absolute != null && absolute.isNotEmpty) urls.add(absolute);
      } else if (line.startsWith('#EXT-X-STREAM-INF')) {
        expectingVariantUrl = true;
      } else if (expectingVariantUrl && !line.startsWith('#')) {
        final variantUrl = _toAbsoluteUrl(line, manifestUrl);
        if (variantUrl != null && variantUrl.isNotEmpty) urls.add(variantUrl);
        expectingVariantUrl = false;
      }
    }
    final unique = <String>[];
    for (final url in urls) {
      if (!unique.contains(url)) unique.add(url);
    }
    return unique;
  }

  Map<String, dynamic>? _renderMaster(
      List<String> lines,
      Set<int> audioSet,
      Map<String, dynamic> variant,
      String manifestUrl,
      Map<String, String> dataUriByUrl) {
    final output = <String>[];
    String? pendingStreamInf;
    var variantCount = 0;
    final keep =
        variant['keep'] is Set<int> ? variant['keep'] as Set<int> : <int>{};
    for (var i = 0; i < lines.length; i++) {
      final line = lines[i];
      if (line.startsWith('#EXT-X-MEDIA')) {
        if (!audioSet.contains(i)) {
          output.add(_rewriteUriAttribute(
              line, (uri) => _toAbsoluteUrl(uri, manifestUrl)));
          continue;
        }
        if (!keep.contains(i)) continue;
        final uri = _matchGroup(line, RegExp(r'URI="([^"]+)"'));
        if (uri == null) {
          output.add(line);
          continue;
        }
        final mediaUri = dataUriByUrl[_toAbsoluteUrl(uri, manifestUrl) ?? ''];
        if (mediaUri != null && mediaUri.isNotEmpty) {
          output.add(_rewriteUriAttribute(line, (_) => mediaUri));
        }
        continue;
      }
      if (line.startsWith('#EXT-X-STREAM-INF')) {
        pendingStreamInf = line;
        continue;
      }
      if (pendingStreamInf != null && !line.startsWith('#')) {
        final dataUri = dataUriByUrl[_toAbsoluteUrl(line, manifestUrl) ?? ''];
        if (dataUri != null && dataUri.isNotEmpty) {
          output.add(pendingStreamInf!);
          output.add(dataUri);
          variantCount += 1;
        }
        pendingStreamInf = null;
        continue;
      }
      output.add(line);
    }
    if (variantCount == 0) return null;
    return <String, dynamic>{
      'language': variant['language'],
      'url': _encodePlaylist('${output.join('\n')}\n'),
    };
  }

  Future<String?> _fetchPlaylistDataUri(String url) async {
    final playlist = await eFetch(url, headers: <String, String>{
      'User-Agent': _userAgent,
      'Referer': '$_apiBase/',
    });
    if (playlist.isEmpty || !playlist.contains('#EXTM3U')) return null;
    // IS_TV is false in BuckMe, so the original's 1 MB cap does not apply.
    final target = _matchGroup(url, RegExp(r'[?&]url=([^&]+)'));
    var base = url;
    if (target != null) {
      try {
        base = Uri.decodeComponent(target);
      } catch (_) {
        base = url;
      }
    }
    return _encodePlaylist(_absolutizePlaylist(playlist, base));
  }

  /// Every segment, key, map and media URI made absolute against [base].
  String _absolutizePlaylist(String playlist, String base) {
    final rewritten = <String>[];
    for (final line in _clean(playlist)) {
      if (!line.startsWith('#')) {
        final absolute = _toAbsoluteUrl(line, base);
        rewritten.add(absolute == null || absolute.isEmpty ? line : absolute);
      } else if (line.startsWith('#EXT-X-KEY') ||
          line.startsWith('#EXT-X-MAP')) {
        rewritten.add(
            _rewriteUriAttribute(line, (uri) => _toAbsoluteUrl(uri, base)));
      } else {
        rewritten.add(line);
      }
    }
    return '${rewritten.join('\n')}\n';
  }

  List<String> _clean(String text) => <String>[
        for (final line in text.split('\n'))
          if (line.trim().isNotEmpty) line.trim()
      ];

  /// Resolves [ref] against [base] like the original's URL helper, returning
  /// null when [base] is not an absolute http(s) url.
  String? _toAbsoluteUrl(String ref, String base) {
    if (RegExp(r'^https?://', caseSensitive: false).hasMatch(ref)) return ref;
    final parts = RegExp(r'^(https?:)//([^/?#]*)([^?#]*)(\?[^#]*)?',
            caseSensitive: false)
        .firstMatch(base);
    if (parts == null) return null;
    if (ref.startsWith('//')) return '${parts.group(1)}$ref';

    final origin = '${parts.group(1)}//${parts.group(2)}';
    final hashAt = ref.indexOf('#');
    final hash = hashAt == -1 ? '' : ref.substring(hashAt);
    final rest = hashAt == -1 ? ref : ref.substring(0, hashAt);
    final queryAt = rest.indexOf('?');
    final query = queryAt == -1 ? '' : rest.substring(queryAt);
    var path = queryAt == -1 ? rest : rest.substring(0, queryAt);
    final basePath = parts.group(3) ?? '';
    final baseQuery = parts.group(4) ?? '';

    if (path.isEmpty) {
      return '$origin$basePath${query.isNotEmpty ? query : baseQuery}$hash';
    }
    if (!path.startsWith('/')) {
      final slash = basePath.lastIndexOf('/');
      final prefix = basePath.substring(0, slash + 1);
      path = '${prefix.isEmpty ? '/' : prefix}$path';
    }
    return '$origin${_squash(path)}$query$hash';
  }

  String _squash(String path) {
    final segments = path.split('/').skip(1).toList();
    final out = <String>[];
    for (var i = 0; i < segments.length; i++) {
      final last = i == segments.length - 1;
      if (segments[i] == '.') {
        if (last) out.add('');
      } else if (segments[i] == '..') {
        if (out.isNotEmpty) out.removeLast();
        if (last) out.add('');
      } else {
        out.add(segments[i]);
      }
    }
    return '/${out.join('/')}';
  }

  String _rewriteUriAttribute(
      String line, String? Function(String uri) transform) {
    final match = RegExp(r'URI="([^"]+)"').firstMatch(line);
    if (match == null) return line;
    final rewritten = transform(match.group(1) ?? '');
    if (rewritten == null || rewritten.isEmpty) return line;
    return line.replaceRange(match.start, match.end, 'URI="$rewritten"');
  }

  String _encodePlaylist(String text) =>
      'data:application/vnd.apple.mpegurl;base64,'
      '${eBase64Bytes(eUtf8Bytes(text))}';

  List<Map<String, String>> _toSubtitleTracks(Object? raw) {
    final out = <Map<String, String>>[];
    for (final item in eList(raw)) {
      final map = eMap(item);
      final url = map['url'];
      if (url is! String || !url.startsWith('http')) continue;
      final language =
          eTruthy(map['language']) ? es(map['language']) : 'Subtitle';
      final format = eTruthy(map['format'])
          ? ' (${es(map['format']).toUpperCase()})'
          : '';
      out.add(<String, String>{
        'url': url,
        'language': language,
        'name': '$language$format',
      });
    }
    return out;
  }

  // ---- result shaping ------------------------------------------------------

  EStream _toStream(Map<String, dynamic> stream) {
    final subtitles = <ESubtitle>[];
    for (final item in eList(stream['subtitles'])) {
      final map = eMap(item);
      final url = es(map['url']);
      if (url.isEmpty) continue;
      subtitles.add(ESubtitle(
        url: url,
        label: es(map['name']),
        language: es(map['language']),
      ));
    }
    return EStream(
      url: es(stream['url']),
      label: es(stream['name']),
      quality: es(stream['quality']),
      headers: _stringMap(stream['headers']),
      subtitles: subtitles,
    );
  }

  /// Highest rank first, keeping the original order on ties.
  List<Map<String, dynamic>> _byRank(List<Map<String, dynamic>> streams) {
    final indexed = <MapEntry<int, Map<String, dynamic>>>[
      for (var i = 0; i < streams.length; i++) MapEntry(i, streams[i])
    ];
    indexed.sort((a, b) {
      final byRank = eInt(b.value['rank']) - eInt(a.value['rank']);
      if (byRank != 0) return byRank;
      return a.key - b.key;
    });
    return <Map<String, dynamic>>[for (final entry in indexed) entry.value];
  }

  List<Map<String, dynamic>> _dedupeStreams(
      List<Map<String, dynamic>> streams) {
    final seenUrls = <String>{};
    final seenHlsLabels = <String>{};
    final out = <Map<String, dynamic>>[];
    for (final stream in streams) {
      final url = es(stream['url']);
      if (url.isEmpty || !seenUrls.add(url)) continue;
      if (stream['type'] != 'hls') {
        out.add(stream);
        continue;
      }
      final labelKey = '${stream['name']}|${stream['quality']}';
      if (!seenHlsLabels.add(labelKey)) continue;
      out.add(stream);
    }
    return out;
  }

  List<Map<String, dynamic>> _flatten(
      List<List<Map<String, dynamic>>?> lists) {
    final out = <Map<String, dynamic>>[];
    for (final list in lists) {
      if (list != null) out.addAll(list);
    }
    return out;
  }

  String? _matchGroup(String text, RegExp pattern) {
    final match = pattern.firstMatch(text);
    return match == null ? null : match.group(1);
  }

  Map<String, String> _stringMap(Object? raw) {
    final out = <String, String>{};
    if (raw is Map) {
      for (final entry in raw.entries) {
        out[es(entry.key)] = es(entry.value);
      }
    }
    return out;
  }
}
