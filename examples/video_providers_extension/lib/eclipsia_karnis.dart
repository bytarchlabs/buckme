// Castle, ported from the Eclipsia CloudStream source `karnis.js`.
//
// Talks to the hlowb.com film API. Its JSON replies are AES-128-CBC encrypted
// with a per-session key fetched from /system/getSecurityKey, so the provider
// gets the key, searches TMDB's title, opens the matching movie's details and
// asks for the episode's video at each resolution (and dub track).

import 'dart:convert';

import 'eclipsia_framework.dart';

class KarnisSource extends ESiteSource {
  @override
  String get id => 'karnis';

  @override
  String get name => 'Karnis.';

  @override
  String get siteUrl => 'https://api.hlowb.com';

  static const String _baseApi = 'https://api.hlowb.com';
  static const String _pkg = 'com.external.castle';
  static const String _channel = '2';
  static const String _client = '1';
  static const String _lang = 'en-US';

  static const Map<String, String> _aHeaders = <String, String>{
    'User-Agent': 'okhttp/4.11.0',
    'Accept': 'application/json',
    'Accept-Language': 'en-US,en;q=0.9',
    'Referer': _baseApi,
  };

  static const Map<String, String> _pHeaders = <String, String>{
    'User-Agent':
        'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 '
            '(KHTML, like Gecko) Chrome/157.0.0.0 Safari/537.36',
    'Accept': 'video/webm,video/ogg,video/*;q=0.9,application/ogg;q=0.7,'
        'audio/*;q=0.6,*/*;q=0.5',
    'Accept-Language': 'en-US,en;q=0.9',
    'Sec-Fetch-Dest': 'video',
    'Sec-Fetch-Mode': 'cors',
    'Sec-Fetch-Site': 'same-origin',
  };

  /// The resolutions the API serves, best first (3 = 1080p, 2 = 720p).
  static const List<int> _resolutions = <int>[3, 2];

  static const Map<String, String> _qualityByResolution = <String, String>{
    '3': '1080p',
    '2': '720p',
    '1': '480p',
  };

  /// Fills the AES key after the API-provided material.
  static const String _suffix = 'T!BgJB';

  static const List<String> _allowedLangs = <String>[
    'english',
    'hindi',
    'bangla',
    'bengali',
  ];

  @override
  Future<List<EStream>> streams(EQuery query) => guard(() async {
        if (!RegExp(r'^\d+$').hasMatch(query.tmdbId)) return const <EStream>[];
        final type = query.mediaType.toLowerCase().trim();
        if (type != 'movie' && type != 'tv') return const <EStream>[];
        final isTv = type == 'tv';
        if (isTv && (query.season < 1 || query.episode < 1)) {
          return const <EStream>[];
        }

        final ready = await eRunAll<dynamic>(
            <dynamic>['info', 'key'],
            (task) async => task == 'info'
                ? await _fetchTmdbInfo(query.tmdbId, isTv)
                : await _fetchSecurityKey());
        final info = ready[0] as Map<String, dynamic>?;
        final securityKey = ready[1] as String?;
        if (info == null || securityKey == null) return const <EStream>[];

        final year = info['year'];
        final term = eTruthy(year)
            ? '${es(info['title'])} $year'
            : es(info['title']);
        final result = await _searchKarnis(securityKey, term);
        if (result == null) return const <EStream>[];

        final rows = eMapList(_extractData(result)['rows']);
        if (rows.isEmpty) return const <EStream>[];
        final match = _pickRow(rows, es(info['title']));
        final movieId = _firstTruthy(
            <Object?>[match['id'], match['redirectId'], match['redirectIdStr']]);
        if (movieId.isEmpty) return const <EStream>[];

        final details = await _getDetails(securityKey, movieId);
        if (details == null) return const <EStream>[];
        return _resolveEpisode(securityKey, isTv, query.season, query.episode,
            movieId, details);
      });

  static String _firstTruthy(List<Object?> values) {
    for (final value in values) {
      if (eTruthy(value)) return es(value);
    }
    return '';
  }

  /// `obj.data` when it is an object, else the object itself.
  static Map<String, dynamic> _extractData(Object? value) {
    final map = eMap(value);
    final data = map['data'];
    if (data is Map) return eMap(data);
    return map;
  }

  // ---- tmdb and the session key ----

  static Future<Map<String, dynamic>?> _fetchTmdbInfo(
      String id, bool isTv) async {
    final data = await eTmdb(isTv ? '/tv/$id' : '/movie/$id');
    if (data.isEmpty) return null;
    final title = isTv ? data['name'] : data['title'];
    final date = es(isTv ? data['first_air_date'] : data['release_date']);
    if (title is! String) return null;
    return <String, dynamic>{
      'title': title,
      'year': date.isNotEmpty ? eInt(date) : null,
    };
  }

  static Future<String?> _fetchSecurityKey() async {
    final url = '$_baseApi/v0.1/system/getSecurityKey/1'
        '?channel=$_channel&clientType=$_client&lang=$_lang';
    final data = await eFetchJson(url, headers: _aHeaders);
    if (data is! Map) return null;
    final map = eMap(data);
    if (map['code'] != 200 || !eTruthy(map['data'])) return null;
    return es(map['data']);
  }

  // ---- the encrypted API ----

  /// One API call: fetch, unwrap the `{data: cipher}` envelope, decrypt, parse.
  /// Any failure is null, like the JS's catch-all.
  static Future<dynamic> _karnisRequest(
    String url,
    String securityKey, {
    String method = 'GET',
    Map<String, String> headers = const <String, String>{},
    String body = '',
  }) async {
    final merged = <String, String>{..._aHeaders, ...headers};
    final raw =
        await eFetch(url, method: method, headers: merged, body: body);
    final text = raw.trim();
    if (text.isEmpty) return null;
    var cipher = text;
    try {
      final json = jsonDecode(text);
      if (json is Map && json['data'] is String) {
        cipher = (json['data'] as String).trim();
      }
    } catch (_) {
      cipher = text;
    }
    try {
      return jsonDecode(_decryptKarnis(cipher, securityKey));
    } catch (_) {
      return null;
    }
  }

  static Future<dynamic> _searchKarnis(String securityKey, String keyword) {
    final params = _toQueryString(<String, String>{
      'channel': _channel,
      'clientType': _client,
      'keyword': keyword,
      'lang': _lang,
      'mode': '1',
      'packageName': _pkg,
      'page': '1',
      'size': '30',
    });
    return _karnisRequest(
        '$_baseApi/film-api/v2.1.2/movie/searchByKeyword?$params', securityKey);
  }

  static Future<dynamic> _getDetails(String securityKey, String movieId) {
    final url = '$_baseApi/film-api/v2.1.2/movie'
        '?channel=$_channel&clientType=$_client&lang=$_lang'
        '&movieId=$movieId&packageName=$_pkg';
    return _karnisRequest(url, securityKey);
  }

  static Future<dynamic> _getVideo(String securityKey, String movieId,
      String episodeId, int resolution, Object? languageId) {
    final body = <String, String>{
      'mode': '1',
      'appMarket': 'IndiaAGuanWang',
      'clientType': _client,
      'woolUser': 'false',
      'apkSignKey': 'ED0955EB04E67A1D9F3305B95454FED485261475',
      'androidVersion': '13',
      'isNewUser': 'true',
      'packageName': _pkg,
      'movieId': movieId,
      'episodeId': episodeId,
      'resolution': '$resolution',
    };
    if (languageId != null) body['languageId'] = es(languageId);
    final url = '$_baseApi/film-api/v2.0.7/movie/getVideo2'
        '?clientType=$_client&packageName=$_pkg&channel=$_channel&lang=$_lang';
    return _karnisRequest(url, securityKey,
        method: 'POST',
        headers: const <String, String>{'Content-Type': 'application/json'},
        body: jsonEncode(body));
  }

  // ---- picking the movie and episode ----

  static Map<String, dynamic> _pickRow(
      List<Map<String, dynamic>> rows, String title) {
    final searchTitle = title.toLowerCase();
    for (final row in rows) {
      final name =
          es(eTruthy(row['title']) ? row['title'] : row['name']).toLowerCase();
      if (name.contains(searchTitle) || searchTitle.contains(name)) return row;
    }
    return rows[0];
  }

  static String _seasonMovieId(
      Map<String, dynamic> data, int seasonValue, String movieId) {
    final seasons = eMapList(data['seasons']);
    if (seasons.length <= 1) return movieId;
    for (final season in seasons) {
      if (season['number'] != seasonValue) continue;
      final id = season['movieId'];
      if (eTruthy(id) && es(id) != movieId) return es(id);
      return movieId;
    }
    return movieId;
  }

  static Map<String, dynamic>? _pickEpisode(
      Map<String, dynamic> data, bool isTv, int episodeNumber) {
    final episodes = eMapList(data['episodes']);
    if (!isTv) return episodes.isEmpty ? null : episodes[0];
    for (final episode in episodes) {
      if (episode['number'] == episodeNumber) return episode;
    }
    return null;
  }

  // ---- streams ----

  static int _qualityValue(Object? quality) {
    if (!eTruthy(quality)) return 0;
    var clean = es(quality).toLowerCase();
    clean = clean.replaceFirst(RegExp(r'^(sd|hd|fhd|uhd|4k)\s*'), '');
    clean = clean.replaceFirst(RegExp(r'p$'), '');
    return eInt(clean.trim());
  }

  static bool _isAllowedLang(Object? name) {
    if (!eTruthy(name)) return false;
    final lower = es(name).toLowerCase();
    return _allowedLangs.any(lower.contains);
  }

  /// One playable link, or null when it is below 720p.
  static EStream? _toStream(
    String url,
    Object? rawQuality,
    Object? size,
    String? label,
    String? qualityFallback,
    List<ESubtitle> subtitles,
  ) {
    var quality =
        eTruthy(rawQuality) ? es(rawQuality) : es(qualityFallback);
    quality =
        quality.replaceFirst(RegExp(r'^(SD|HD|FHD)\s+', caseSensitive: false), '');
    final value = _qualityValue(quality);
    if (value < 720) return null;
    final streamName = 'Castle'
        '${eTruthy(label) ? ' \u2022 $label' : ''}'
        '${RegExp('preview', caseSensitive: false).hasMatch(url) ? ' (preview)' : ''}';
    // The JS also attaches the formatted size; EStream has no size field.
    return EStream(
      url: url,
      label: streamName,
      quality: '${value}p',
      headers: _pHeaders,
      subtitles: subtitles,
    );
  }

  static List<EStream> _processVideo(
      dynamic videoData, String? label, String? qualityFallback) {
    final data = _extractData(videoData);
    if (!eTruthy(data['videoUrl'])) return <EStream>[];

    final subtitles = <ESubtitle>[];
    for (final rawSub in eList(data['subtitles'])) {
      final sub = eMap(rawSub);
      final url = es(sub['url']);
      if (url.isEmpty) continue;
      final abbrev = es(sub['abbreviate']);
      final language = abbrev.isNotEmpty ? abbrev : 'Unknown';
      final name = es(sub['title']).isNotEmpty
          ? es(sub['title'])
          : (abbrev.isNotEmpty ? abbrev : 'Unknown');
      subtitles.add(ESubtitle(url: url, label: name, language: language));
    }

    final videos = eList(data['videos']);
    final out = <EStream>[];
    if (videos.isNotEmpty) {
      for (final rawVideo in videos) {
        final video = eMap(rawVideo);
        final stream = _toStream(
          eTruthy(video['url']) ? es(video['url']) : es(data['videoUrl']),
          eTruthy(video['resolutionDescription'])
              ? video['resolutionDescription']
              : video['resolution'],
          video['size'],
          label,
          qualityFallback,
          subtitles,
        );
        if (stream != null) out.add(stream);
      }
      return out;
    }
    final stream = _toStream(es(data['videoUrl']), qualityFallback,
        data['size'], label, qualityFallback, subtitles);
    return stream == null ? <EStream>[] : <EStream>[stream];
  }

  static Future<List<EStream>> _fetchStreams(String securityKey,
      String movieId, String episodeId, int resolution, Object? languageId,
      String? label) async {
    final videoData = await _getVideo(
        securityKey, movieId, episodeId, resolution, languageId);
    if (videoData == null) return <EStream>[];
    try {
      return _processVideo(
          videoData, label, _qualityByResolution['$resolution']);
    } catch (_) {
      return <EStream>[];
    }
  }

  /// The first resolution that yields anything (1080p, then 720p).
  static Future<List<EStream>> _firstResolution(
      String securityKey, String movieId, String episodeId) async {
    final groups = await eRunAll<List<EStream>>(_resolutions,
        (resolution) async {
      return _fetchStreams(
          securityKey, movieId, episodeId, eInt(resolution), null, null);
    });
    for (final group in groups) {
      if (group != null && group.isNotEmpty) return group;
    }
    return <EStream>[];
  }

  static Future<List<EStream>> _loadStreams(
      String securityKey, String movieId, Map<String, dynamic> episodeObj) async {
    final episodeId = es(episodeObj['id']);
    final tracks = <Map<String, dynamic>>[];
    for (final rawTrack in eList(episodeObj['tracks'])) {
      final track = eMap(rawTrack);
      final name = eTruthy(track['languageName'])
          ? track['languageName']
          : track['abbreviate'];
      if (_isAllowedLang(name)) tracks.add(track);
    }
    var hasIndividual = false;
    for (final track in tracks) {
      if (track['existIndividualVideo'] == true) hasIndividual = true;
    }
    if (!hasIndividual) {
      return _firstResolution(securityKey, movieId, episodeId);
    }

    final jobs = <Map<String, dynamic>>[];
    for (final track in tracks) {
      if (track['languageId'] == null) continue;
      final label = eTruthy(track['languageName'])
          ? es(track['languageName'])
          : (eTruthy(track['abbreviate']) ? es(track['abbreviate']) : 'Unknown');
      for (final resolution in _resolutions) {
        jobs.add(<String, dynamic>{
          'languageId': track['languageId'],
          'label': label,
          'resolution': resolution,
        });
      }
    }

    final groups = await eRunAll<List<EStream>>(jobs, (job) {
      final row = eMap(job);
      return _fetchStreams(securityKey, movieId, episodeId,
          eInt(row['resolution']), row['languageId'], es(row['label']));
    });
    final all = <EStream>[];
    for (final group in groups) {
      if (group != null) all.addAll(group);
    }
    if (all.isNotEmpty) return all;
    return _firstResolution(securityKey, movieId, episodeId);
  }

  /// Best quality first, then source order, dropping duplicate urls.
  static List<EStream> _rank(List<EStream> allStreams) {
    final decorated = <Map<String, Object>>[];
    for (var i = 0; i < allStreams.length; i++) {
      decorated.add(<String, Object>{
        'stream': allStreams[i],
        'index': i,
        'value': _qualityValue(allStreams[i].quality),
      });
    }
    decorated.sort((a, b) {
      final byValue = (b['value'] as int) - (a['value'] as int);
      if (byValue != 0) return byValue;
      return (a['index'] as int) - (b['index'] as int);
    });
    final seen = <String>{};
    final out = <EStream>[];
    for (final row in decorated) {
      final stream = row['stream'] as EStream;
      if (stream.url.isEmpty || !seen.add(stream.url)) continue;
      out.add(stream);
    }
    return out;
  }

  static Future<List<EStream>> _finish(String securityKey, bool isTv,
      int episode, String movieId, dynamic details) async {
    final episodeObj =
        _pickEpisode(_extractData(details), isTv, episode);
    if (episodeObj == null || !eTruthy(episodeObj['id'])) {
      return <EStream>[];
    }
    return _rank(await _loadStreams(securityKey, movieId, episodeObj));
  }

  static Future<List<EStream>> _resolveEpisode(String securityKey, bool isTv,
      int season, int episode, String movieId, dynamic details) async {
    if (isTv) {
      final seasonId =
          _seasonMovieId(_extractData(details), season, movieId);
      if (seasonId != movieId) {
        final seasonDetails = await _getDetails(securityKey, seasonId);
        if (seasonDetails == null) return <EStream>[];
        return _finish(securityKey, isTv, episode, seasonId, seasonDetails);
      }
    }
    return _finish(securityKey, isTv, episode, movieId, details);
  }

  // ---- helpers ----

  static String _formEncode(String value) {
    var out = Uri.encodeComponent(value).replaceAll('%20', '+');
    for (final char in "!'()~".split('')) {
      out = out.replaceAll(
          char, '%${char.codeUnitAt(0).toRadixString(16).toUpperCase()}');
    }
    return out;
  }

  static String _toQueryString(Map<String, String> params) {
    return params.entries
        .map((entry) => '${_formEncode(entry.key)}=${_formEncode(entry.value)}')
        .join('&');
  }

  // ---- AES-128-CBC ----

  static const List<int> _aesSbox = <int>[
    0x63, 0x7c, 0x77, 0x7b, 0xf2, 0x6b, 0x6f, 0xc5, 0x30, 0x01, 0x67, 0x2b,
    0xfe, 0xd7, 0xab, 0x76, 0xca, 0x82, 0xc9, 0x7d, 0xfa, 0x59, 0x47, 0xf0,
    0xad, 0xd4, 0xa2, 0xaf, 0x9c, 0xa4, 0x72, 0xc0, 0xb7, 0xfd, 0x93, 0x26,
    0x36, 0x3f, 0xf7, 0xcc, 0x34, 0xa5, 0xe5, 0xf1, 0x71, 0xd8, 0x31, 0x15,
    0x04, 0xc7, 0x23, 0xc3, 0x18, 0x96, 0x05, 0x9a, 0x07, 0x12, 0x80, 0xe2,
    0xeb, 0x27, 0xb2, 0x75, 0x09, 0x83, 0x2c, 0x1a, 0x1b, 0x6e, 0x5a, 0xa0,
    0x52, 0x3b, 0xd6, 0xb3, 0x29, 0xe3, 0x2f, 0x84, 0x53, 0xd1, 0x00, 0xed,
    0x20, 0xfc, 0xb1, 0x5b, 0x6a, 0xcb, 0xbe, 0x39, 0x4a, 0x4c, 0x58, 0xcf,
    0xd0, 0xef, 0xaa, 0xfb, 0x43, 0x4d, 0x33, 0x85, 0x45, 0xf9, 0x02, 0x7f,
    0x50, 0x3c, 0x9f, 0xa8, 0x51, 0xa3, 0x40, 0x8f, 0x92, 0x9d, 0x38, 0xf5,
    0xbc, 0xb6, 0xda, 0x21, 0x10, 0xff, 0xf3, 0xd2, 0xcd, 0x0c, 0x13, 0xec,
    0x5f, 0x97, 0x44, 0x17, 0xc4, 0xa7, 0x7e, 0x3d, 0x64, 0x5d, 0x19, 0x73,
    0x60, 0x81, 0x4f, 0xdc, 0x22, 0x2a, 0x90, 0x88, 0x46, 0xee, 0xb8, 0x14,
    0xde, 0x5e, 0x0b, 0xdb, 0xe0, 0x32, 0x3a, 0x0a, 0x49, 0x06, 0x24, 0x5c,
    0xc2, 0xd3, 0xac, 0x62, 0x91, 0x95, 0xe4, 0x79, 0xe7, 0xc8, 0x37, 0x6d,
    0x8d, 0xd5, 0x4e, 0xa9, 0x6c, 0x56, 0xf4, 0xea, 0x65, 0x7a, 0xae, 0x08,
    0xba, 0x78, 0x25, 0x2e, 0x1c, 0xa6, 0xb4, 0xc6, 0xe8, 0xdd, 0x74, 0x1f,
    0x4b, 0xbd, 0x8b, 0x8a, 0x70, 0x3e, 0xb5, 0x66, 0x48, 0x03, 0xf6, 0x0e,
    0x61, 0x35, 0x57, 0xb9, 0x86, 0xc1, 0x1d, 0x9e, 0xe1, 0xf8, 0x98, 0x11,
    0x69, 0xd9, 0x8e, 0x94, 0x9b, 0x1e, 0x87, 0xe9, 0xce, 0x55, 0x28, 0xdf,
    0x8c, 0xa1, 0x89, 0x0d, 0xbf, 0xe6, 0x42, 0x68, 0x41, 0x99, 0x2d, 0x0f,
    0xb0, 0x54, 0xbb, 0x16,
  ];

  /// The provider's own base64 decoder: url-safe, padding optional, throws on
  /// invalid input.
  static List<int> _decodeBase64(String encoded) {
    const chars =
        'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/';
    var text = encoded
        .replaceAll(RegExp(r'\s+'), '')
        .replaceAll('-', '+')
        .replaceAll('_', '/');
    if (text.length % 4 == 0) text = text.replaceFirst(RegExp(r'==?$'), '');
    if (text.length % 4 == 1) throw const FormatException('base64');
    final out = <int>[];
    var buffer = 0;
    var bits = 0;
    for (var i = 0; i < text.length; i++) {
      final value = chars.indexOf(text[i]);
      if (value < 0) throw const FormatException('base64');
      buffer = (buffer << 6) | value;
      bits += 6;
      if (bits >= 8) {
        bits -= 8;
        out.add((buffer >> bits) & 255);
        buffer &= (1 << bits) - 1;
      }
    }
    return out;
  }

  static int _xtime(int value) =>
      ((value << 1) ^ ((value & 0x80) != 0 ? 0x1b : 0)) & 0xff;

  static int _multiply(int a, int b) {
    var product = 0;
    var x = a & 0xff;
    var y = b & 0xff;
    for (var i = 0; i < 8; i++) {
      if ((y & 1) != 0) product ^= x;
      x = _xtime(x);
      y >>= 1;
    }
    return product & 0xff;
  }

  /// AES-128 key schedule: 11 round keys of 16 bytes.
  static List<int> _expandKey(List<int> key) {
    const total = 44;
    final words = List<int>.filled(total * 4, 0);
    var rcon = 1;
    for (var i = 0; i < 16; i++) {
      words[i] = i < key.length ? key[i] & 0xff : 0;
    }
    for (var i = 4; i < total; i++) {
      var t0 = words[i * 4 - 4];
      var t1 = words[i * 4 - 3];
      var t2 = words[i * 4 - 2];
      var t3 = words[i * 4 - 1];
      if (i % 4 == 0) {
        final swap = t0;
        t0 = _aesSbox[t1] ^ rcon;
        t1 = _aesSbox[t2];
        t2 = _aesSbox[t3];
        t3 = _aesSbox[swap];
        rcon = ((rcon << 1) ^ ((rcon & 0x80) != 0 ? 0x11b : 0)) & 0xff;
      }
      words[i * 4] = words[(i - 4) * 4] ^ t0;
      words[i * 4 + 1] = words[(i - 4) * 4 + 1] ^ t1;
      words[i * 4 + 2] = words[(i - 4) * 4 + 2] ^ t2;
      words[i * 4 + 3] = words[(i - 4) * 4 + 3] ^ t3;
    }
    return words;
  }

  static void _addRoundKey(List<int> state, List<int> keys, int round) {
    for (var i = 0; i < 16; i++) {
      state[i] ^= keys[round * 16 + i];
    }
  }

  static void _invShiftSub(List<int> state, List<int> inverse) {
    final next = List<int>.filled(16, 0);
    for (var column = 0; column < 4; column++) {
      for (var row = 0; row < 4; row++) {
        next[((column + row) & 3) * 4 + row] =
            inverse[state[column * 4 + row]];
      }
    }
    for (var i = 0; i < 16; i++) {
      state[i] = next[i];
    }
  }

  static void _invMixColumns(List<int> state) {
    for (var c = 0; c < 16; c += 4) {
      final a = state[c];
      final b = state[c + 1];
      final d = state[c + 2];
      final e = state[c + 3];
      state[c] = _multiply(a, 14) ^
          _multiply(b, 11) ^
          _multiply(d, 13) ^
          _multiply(e, 9);
      state[c + 1] = _multiply(a, 9) ^
          _multiply(b, 14) ^
          _multiply(d, 11) ^
          _multiply(e, 13);
      state[c + 2] = _multiply(a, 13) ^
          _multiply(b, 9) ^
          _multiply(d, 14) ^
          _multiply(e, 11);
      state[c + 3] = _multiply(a, 11) ^
          _multiply(b, 13) ^
          _multiply(d, 9) ^
          _multiply(e, 14);
    }
  }

  static List<int> _decryptAesCbc(List<int> cipher, List<int> key) {
    if (cipher.isEmpty || cipher.length % 16 != 0) {
      throw const FormatException('bad length');
    }
    final keys = _expandKey(key);
    final inverse = List<int>.filled(256, 0);
    for (var i = 0; i < 256; i++) {
      inverse[_aesSbox[i]] = i;
    }
    final plain = List<int>.filled(cipher.length, 0);
    for (var offset = 0; offset < cipher.length; offset += 16) {
      final state = List<int>.filled(16, 0);
      for (var i = 0; i < 16; i++) {
        state[i] = cipher[offset + i];
      }
      _addRoundKey(state, keys, 10);
      for (var round = 9; round >= 1; round--) {
        _invShiftSub(state, inverse);
        _addRoundKey(state, keys, round);
        _invMixColumns(state);
      }
      _invShiftSub(state, inverse);
      _addRoundKey(state, keys, 0);
      for (var i = 0; i < 16; i++) {
        plain[offset + i] =
            state[i] ^ (offset == 0 ? key[i] : cipher[offset - 16 + i]);
      }
    }
    final pad = plain[plain.length - 1];
    if (pad < 1 || pad > 16) throw const FormatException('bad padding');
    return plain.sublist(0, plain.length - pad);
  }

  static String _decryptKarnis(String encryptedB64, String securityKeyB64) {
    final material = _decodeBase64(securityKeyB64);
    final key = List<int>.filled(16, 0);
    for (var i = 0; i < 16; i++) {
      if (i < material.length) {
        key[i] = material[i] & 0xff;
      } else if (i - material.length < _suffix.length) {
        key[i] = _suffix.codeUnitAt(i - material.length) & 0xff;
      }
    }
    final result =
        utf8.decode(_decryptAesCbc(_decodeBase64(encryptedB64), key));
    if (result.isEmpty) throw const FormatException('Decryption failed');
    return result;
  }
}
