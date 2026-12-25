// MovieBox, ported from the Eclipsia CloudStream source `mavonyx.js`.
//
// The mobile API (api3.aoneroom.com) only answers HMAC-MD5 signed requests:
// every call carries a timestamp, a canonical-string signature and a client
// info blob, and the `x-user` response header refreshes the bearer token. The
// TMDB title is matched against the catalog search, the subject's dub list
// becomes the audio tracks, and each track's mobile/web play-info gives the
// DASH/HLS manifests.

import 'dart:convert';
import 'dart:math' as math;

import 'eclipsia_framework.dart';

class MavonyxSource extends ESiteSource {
  @override
  String get id => 'mavonyx';

  @override
  String get name => 'Mavonyx.';

  @override
  String get siteUrl => 'https://themoviebox.xyz';

  @override
  Future<List<EStream>> streams(EQuery query) =>
      guard(() => _MovieBoxSession(query).run());
}

/// One getStreams call: the token state and every helper the JS closes over.
class _MovieBoxSession {
  _MovieBoxSession(this.request);

  final EQuery request;

  static const String _provider = 'MovieBox';
  static const String _tmdbApi = 'https://api.themoviedb.org/3';
  static const String _mobileApi = 'https://api3.aoneroom.com';
  static const String _tokenApi = 'https://apig.inmoviebox.com';
  static const String _h5Api = 'https://h5-api.aoneroom.com';
  static const String _webUserAgent =
      'Mozilla/5.0 (Linux; Android 16; Pixel 9) AppleWebKit/537.36 '
      '(KHTML, like Gecko) Chrome/157.0.0.0 Mobile Safari/537.36';
  static const String _mobileUserAgent =
      'com.community.mbox.in/50020130 (Linux; B; Android 16; en_IN; Pixel 9; '
      'Build/UD1A.230803.041; Cronet/145.0.7582.0)';

  /// BuckMe has no SCRAPER_SETTINGS: this is the JS default (no overrides).
  static const Map<String, dynamic> _settings = <String, dynamic>{};

  static const Map<String, String> _regionalAudioLabels = <String, String>{
    'esla': 'Español [Latino]',
    'ptbr': 'Português [Brasil]',
    'es': 'Español',
    'spanish': 'Español',
    'pt': 'Português',
    'portuguese': 'Português',
  };

  static const Map<String, String> _languageNames = <String, String>{
    'en': 'English', 'hi': 'Hindi', 'ta': 'Tamil', 'te': 'Telugu',
    'ml': 'Malayalam', 'kn': 'Kannada', 'bn': 'Bengali', 'pa': 'Punjabi',
    'mr': 'Marathi', 'gu': 'Gujarati', 'ur': 'Urdu', 'ar': 'Arabic',
    'es': 'Spanish', 'pt': 'Portuguese', 'fr': 'French', 'de': 'German',
    'it': 'Italian', 'ru': 'Russian', 'ja': 'Japanese', 'ko': 'Korean',
    'zh': 'Chinese', 'th': 'Thai', 'id': 'Indonesian', 'in': 'Indonesian',
    'ms': 'Malay', 'tl': 'Tagalog', 'fil': 'Filipino', 'tr': 'Turkish',
    'vi': 'Vietnamese', 'nl': 'Dutch', 'pl': 'Polish', 'sv': 'Swedish',
    'fa': 'Persian', 'he': 'Hebrew', 'el': 'Greek', 'ro': 'Romanian',
    'hu': 'Hungarian', 'cs': 'Czech', 'uk': 'Ukrainian', 'da': 'Danish',
    'fi': 'Finnish', 'no': 'Norwegian', 'bg': 'Bulgarian', 'hr': 'Croatian',
    'sr': 'Serbian', 'sk': 'Slovak', 'si': 'Sinhala', 'ne': 'Nepali',
    'my': 'Burmese', 'km': 'Khmer',
  };

  static const List<String> _knownResolutions = <String>[
    '2160', '1440', '1080', '720', '480', '360', '240'
  ];

  static const Map<String, int> _resolutionRank = <String, int>{
    '2160p': 5,
    '1440p': 4,
    '1080p': 3,
    '720p': 2,
    '480p': 1,
  };

  static const List<String> _alwaysEnabledTracks = <String>[
    'Original',
    'English Dub'
  ];
  static const List<String> _defaultEnabledTracks = <String>['Hindi Dub'];

  String _authToken = '';
  Future<String>? _pendingTokenRequest;

  late final String _deviceId = _randomDeviceId();
  late final String _clientInfo = jsonEncode(<String, dynamic>{
    'package_name': 'com.community.mbox.in',
    'version_name': '4.0.03.0920.03',
    'version_code': 50020130,
    'os': 'android',
    'os_version': '14',
    'device_id': _deviceId,
    'install_store': 'official',
    'brand': 'Google',
    'model': 'Pixel 8',
    'system_language': 'en',
    'net': 'NETWORK_WIFI',
    'region': 'IN',
    'timezone': 'Asia/Calcutta',
    'sp_code': '',
  });

  String get _mediaType {
    final type = eLower(request.mediaType).trim();
    if (type == 'series' || type == 'show' || type == 'other') return 'tv';
    return type;
  }

  String get _tmdbId => request.tmdbId;

  // ---- entry ----

  Future<List<EStream>> run() async {
    final query = _buildQuery();
    if (query == null) return const <EStream>[];

    final replies = await _runTasks(<Future<dynamic> Function()>[
      _fetchTmdbMetadata,
      () => _ensureToken(false),
    ]);
    final metadata = replies[0] is Map ? eMap(replies[0]) : null;
    if (metadata == null) return const <EStream>[];

    final subjectId = await _findMatchingSubjectId(metadata);
    if (subjectId == null || subjectId.isEmpty) return const <EStream>[];

    final subject = eMap(await _fetchSubjectDetail(subjectId));
    if (subject.isEmpty) return const <EStream>[];

    final enabledTracks = _extractAudioTracks(subject, subjectId)
        .where(_isTrackEnabled)
        .toList();
    if (enabledTracks.isEmpty) return const <EStream>[];

    final context = <String, dynamic>{
      'originalSubjectId': subjectId,
      'mainSite': _resolveMainSite(subject),
      'season': query['season'],
      'episode': query['episode'],
    };

    final trackResults = await eRunAll<List<Map<String, dynamic>>>(
        enabledTracks, (track) => _resolveAudioTrack(context, eMap(track)));
    final flattened = <Map<String, dynamic>>[];
    for (final list in trackResults) {
      if (list != null) flattened.addAll(list);
    }
    return <EStream>[
      for (final candidate in _sortByResolution(_dedupeByUrl(flattened)))
        _toStreamResult(candidate)
    ];
  }

  /// [isTv, season, episode] or null for an unsupported request.
  Map<String, dynamic>? _buildQuery() {
    final isTv = _mediaType == 'tv';
    if (!RegExp(r'^\d+$').hasMatch(_tmdbId)) return null;
    if (!isTv && _mediaType != 'movie') return null;
    if (isTv && (request.season <= 0 || request.episode <= 0)) return null;
    return <String, dynamic>{
      'isTv': isTv,
      'season': isTv ? request.season : 0,
      'episode': isTv ? request.episode : 0,
    };
  }

  /// `runAll` over a list of thunks, keeping a null for each failure.
  Future<List<dynamic>> _runTasks(List<Future<dynamic> Function()> tasks) =>
      eRunAll<dynamic>(tasks, (task) => (task as Future<dynamic> Function())());

  // ---- settings ----

  static bool _readToggle(String key, bool fallback) {
    final value = _settings[key];
    if (value == null || value == '') return fallback;
    return !(value == false || value == 'false');
  }

  static bool _isResolutionEnabled(String resolution) {
    if (resolution == 'Unknown') return true;
    if (resolution == '2160p') return _readToggle('res_2160p', true);
    if (resolution == '1080p') return _readToggle('res_1080p', true);
    if (resolution == '720p') return _readToggle('res_720p', false);
    return false;
  }

  static bool _isTrackEnabled(Map<String, dynamic> track) {
    final label = _toAudioTrackLabel(track['language']);
    if (label == 'Arabic Hardsub') return false;
    return _alwaysEnabledTracks.contains(label) ||
        _readToggle(_audioTrackSettingKey(label),
            _defaultEnabledTracks.contains(label));
  }

  static String _audioTrackSettingKey(String label) => 'dub_${eLower(label).replaceAll(RegExp(r'[^a-z0-9]+'), '_').replaceAll(RegExp(r'^_+|_+$'), '')}';

  // ---- network ----

  Future<Map<String, dynamic>> _http(String url,
          {String method = 'GET',
          Map<String, String>? headers,
          String? body}) =>
      eHttp(url, method: method, headers: headers, body: body ?? '');

  /// The `x-user` style response header, matched case-insensitively.
  static String _header(Map<String, dynamic> response, String name) {
    final headers = eMap(response['headers']);
    for (final entry in headers.entries) {
      if (eLower(entry.key) != name.toLowerCase()) continue;
      final value = entry.value;
      if (value is List) return value.isEmpty ? '' : es(value.first);
      return es(value);
    }
    return '';
  }

  Future<Map<String, dynamic>> _sendSigned(
      String method, String url, String? body, bool withAuth) async {
    final timestamp = DateTime.now().millisecondsSinceEpoch;
    const accept = 'application/json';
    final contentType = method == 'POST'
        ? 'application/json; charset=utf-8'
        : 'application/json';
    final headers = <String, String>{
      'User-Agent': _mobileUserAgent,
      'Accept': accept,
      'Content-Type': contentType,
      'x-client-token': _buildClientToken(timestamp),
      'x-tr-signature': _buildRequestSignature(
        method: method,
        accept: accept,
        contentType: contentType,
        url: url,
        body: body,
        timestamp: timestamp,
      ),
      'x-client-info': _clientInfo,
      'x-client-status': '0',
    };
    if (withAuth) {
      final token = await _ensureToken(false);
      if (token.isNotEmpty) headers['Authorization'] = 'Bearer $token';
    }
    final response = await _http(url, method: method, headers: headers, body: body);
    final refreshedToken = _parseTokenHeader(_header(response, 'x-user'));
    if (refreshedToken.isNotEmpty) {
      _authToken = refreshedToken;
      _pendingTokenRequest = Future<String>.value(refreshedToken);
    }
    return response;
  }

  /// Fetches a bearer token from the ranking endpoint's `x-user` header.
  Future<String> _requestToken() async {
    final response = await _sendSigned(
        'GET',
        '$_tokenApi/wefeed-mobile-bff/tab/ranking-list?tabId=0&categoryType=4516404531735022304&page=1&perPage=1',
        null,
        false);
    final token = _parseTokenHeader(_header(response, 'x-user'));
    if (token.isNotEmpty) _authToken = token;
    return _authToken;
  }

  Future<String> _ensureToken(bool forceRefresh) {
    if (forceRefresh || _pendingTokenRequest == null) {
      _pendingTokenRequest = _requestToken();
    }
    return _pendingTokenRequest!;
  }

  /// A mobile API call; 401/441 retries once with a fresh token.
  Future<Map<String, dynamic>?> _callMobileApi(
      String method, String pathAndQuery, String? body) async {
    final url = '$_mobileApi$pathAndQuery';
    final tokenBefore = _authToken;
    var response = await _sendSigned(method, url, body, true);
    final status = eInt(response['status']);
    if (status == 401 || status == 441) {
      if (_authToken.isEmpty || _authToken == tokenBefore) {
        await _ensureToken(true);
      }
      response = await _sendSigned(method, url, body, true);
    }
    final finalStatus = eInt(response['status']);
    return finalStatus > 0 && finalStatus < 500 ? response : null;
  }

  Future<dynamic> _fetchMobileJson(
      String method, String pathAndQuery, Object? payload) async {
    final response = await _callMobileApi(
        method, pathAndQuery, payload == null ? null : jsonEncode(payload));
    if (response == null || eInt(response['status']) != 200) return null;
    return _decode(eHttpBody(response));
  }

  Future<dynamic> _fetchSubjectDetail(String subjectId) async {
    final json = await _fetchMobileJson(
        'GET', '/wefeed-mobile-bff/subject-api/get?subjectId=$subjectId', null);
    final data = eMap(json)['data'];
    return data == null ? null : data;
  }

  Future<Map<String, dynamic>?> _fetchTmdbMetadata() async {
    final isTv = _mediaType == 'tv';
    final details = await eFetchJson(
        '$_tmdbApi/${isTv ? 'tv' : 'movie'}/${Uri.encodeComponent(_tmdbId)}?api_key=$kTmdbKey');
    if (details == null) return null;
    final map = eMap(details);
    final titles = <String>[];
    for (final candidate in <dynamic>[
      map['title'],
      map['name'],
      map['original_title'],
      map['original_name'],
    ]) {
      final title = eTruthy(candidate) ? es(candidate).trim() : '';
      if (title.isNotEmpty && !titles.contains(title)) titles.add(title);
    }
    if (titles.isEmpty) return null;
    final date = eTruthy(map['release_date'])
        ? map['release_date']
        : map['first_air_date'];
    final year = int.tryParse(eSlice(es(date), 0, 4));
    final rating = map['vote_average'];
    return <String, dynamic>{
      'titles': titles,
      'year': year,
      'rating': rating is num && rating > 0 ? rating.toDouble() : null,
      'isTv': isTv,
    };
  }

  // ---- title matching ----

  /// Lowercased, punctuation and exotic spaces collapsed, like the JS.
  static String _normalizeTitle(Object? raw) => eLower(raw)
      .replaceAll(RegExp("[‘’‛′]"), "'")
      .replaceAll(RegExp(r'[^a-z0-9À-\uFFFF ]'), ' ')
      .replaceAll(RegExp(r'[\u0020-\u206F\u3000-\u303F\uFF00-\uFF0F\uFF1A-\uFF20]'), ' ')
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim();

  static String _stripTitleNoise(Object? raw) => es(raw)
      .replaceAll(RegExp(r'\[.*?\]'), ' ')
      .replaceAll(RegExp(r'\(.*?\)'), ' ')
      .replaceAll(
          RegExp(r'\b(dub|dubbed|hd|4k|hindi|tamil|telugu|dual audio)\b',
              caseSensitive: false),
          ' ');

  /// The unique tokens of a normalized title, in order.
  static List<String> _titleTokens(String text) {
    final seen = <String>{};
    final out = <String>[];
    for (final part in text.split(' ')) {
      if (part.isNotEmpty && seen.add(part)) out.add(part);
    }
    return out;
  }

  static bool _titlesOverlap(String a, String b) {
    final tokensA = _titleTokens(a);
    final tokensB = _titleTokens(b);
    if (tokensA.isEmpty || tokensB.isEmpty) return false;
    final setB = tokensB.toSet();
    var shared = 0;
    for (final token in tokensA) {
      if (setB.contains(token)) shared++;
    }
    return shared >=
        math.max(1, ((math.min(tokensA.length, tokensB.length) * 3) ~/ 4));
  }

  static int _scoreTitleMatch(String rawTitle, List<String> expectedTitles) {
    final variants = <String>[
      _normalizeTitle(
          rawTitle.split('[').first.replaceAll(RegExp(r'\(.*?\)'), ' ')),
      _normalizeTitle(_stripTitleNoise(rawTitle)),
    ];
    var score = 0;
    for (final expected in expectedTitles) {
      final normalizedExpected = _normalizeTitle(expected);
      if (normalizedExpected.isEmpty) continue;
      for (final variant in variants) {
        if (variant.isEmpty) continue;
        if (_titlesOverlap(normalizedExpected, variant)) return 50;
        if (normalizedExpected.contains(variant) ||
            variant.contains(normalizedExpected)) {
          score = math.max(score, 20);
        }
      }
    }
    return score;
  }

  static int _scoreYearMatch(int? expectedYear, Object? releaseDate) {
    final foundYear = int.tryParse(eSlice(es(releaseDate), 0, 4));
    if (expectedYear == null || foundYear == null) return 0;
    final difference = (foundYear - expectedYear).abs();
    if (difference == 0) return 40;
    if (difference == 1) return 20;
    if (difference >= 4) return -40;
    if (difference >= 2) return -15;
    return 0;
  }

  static int _scoreRatingMatch(double? expectedRating, Object? ratingValue) {
    final foundRating = eDouble(ratingValue, double.nan);
    if (expectedRating == null || foundRating.isNaN) return 0;
    final difference = (foundRating - expectedRating).abs();
    if (difference <= 0.5) return 10;
    if (difference <= 1.0) return 5;
    return 0;
  }

  static int _scoreSearchResult(
      Map<String, dynamic> result, Map<String, dynamic> metadata) {
    final rawTitle = es(result['title']);
    final subjectType = eInt(result['subjectType']);
    final resultIsTv = subjectType == 2 || subjectType == 7;
    return _scoreTitleMatch(rawTitle,
            <String>[for (final title in eList(metadata['titles'])) es(title)]) +
        _scoreYearMatch(metadata['year'] as int?, result['releaseDate']) +
        _scoreRatingMatch(metadata['rating'] as double?, result['imdbRatingValue']) +
        (eTruthy(metadata['isTv']) == resultIsTv ? 15 : -30) +
        (rawTitle.contains('[') ? 0 : 2);
  }

  /// The catalog search subjects, or null when the request failed.
  Future<List<Map<String, dynamic>>?> _searchCatalog(String keyword) async {
    final json = await _fetchMobileJson(
        'POST',
        '/wefeed-mobile-bff/subject-api/search/v2',
        <String, dynamic>{
          'page': 1,
          'perPage': 20,
          'keyword': keyword,
          'restrictKid': 0,
        });
    final groups = eMap(eMap(json)['data'])['results'];
    if (groups is! List) {
      return json == null ? null : <Map<String, dynamic>>[];
    }
    final subjects = <Map<String, dynamic>>[];
    for (final rawGroup in groups) {
      if (rawGroup is! Map) continue;
      final groupSubjects = rawGroup['subjects'];
      if (groupSubjects is! List) continue;
      for (final rawSubject in groupSubjects) {
        if (rawSubject is! Map) continue;
        final subject = eMap(rawSubject);
        if (rawSubject['subjectId'] != null && eTruthy(subject['title'])) {
          subjects.add(subject);
        }
      }
    }
    return subjects;
  }

  Future<String?> _findMatchingSubjectId(
      Map<String, dynamic> metadata) async {
    final titles = <String>[for (final title in eList(metadata['titles'])) es(title)];
    final queries = <String>[titles[0]];
    if (titles.length > 1 &&
        _normalizeTitle(titles[1]) != _normalizeTitle(titles[0])) {
      queries.add(titles[1]);
    }

    String? pickSubjectId(List<Map<String, dynamic>> list) {
      Map<String, dynamic>? bestResult;
      var bestScore = double.negativeInfinity;
      for (final result in list) {
        final score = _scoreSearchResult(result, metadata).toDouble();
        if (score > bestScore) {
          bestScore = score;
          bestResult = result;
        }
      }
      return bestResult != null && bestScore >= 40
          ? es(bestResult['subjectId'])
          : null;
    }

    final subjectIds = await eRunAll<String>(queries, (rawKeyword) async {
      final list = await _searchCatalog(es(rawKeyword));
      return list == null ? null : pickSubjectId(list);
    });
    for (final subjectId in subjectIds) {
      if (subjectId != null && subjectId.isNotEmpty) return subjectId;
    }
    return null;
  }

  // ---- manifests ----

  static String _parseResolution(Object? text) {
    final haystack = eLower(text);
    for (final known in _knownResolutions) {
      if (haystack.contains(known)) return '${known}p';
    }
    return 'Unknown';
  }

  static int _resolutionRankOf(String resolution) =>
      _resolutionRank[resolution] ?? 0;

  /// The manifest url hidden in a signed cookie (Edge-Cache or CloudFront).
  static String? _extractManifestUrlFromCookie(String signCookie) {
    if (signCookie.isEmpty) return null;

    final edge = RegExp(r'Edge-Cache-Cookie=urlprefix=([^:;\s]+)').firstMatch(signCookie);
    if (edge != null) {
      final prefix = _decodeBase64(
          es(edge.group(1)).replaceAll('_', '/').replaceAll('-', '+'));
      if (prefix == null) return null;
      return '${prefix.replaceAll(RegExp(r'/+$'), '')}/index.mpd';
    }

    final policyMatch = RegExp(r'CloudFront-Policy=([^;]+)').firstMatch(signCookie);
    if (policyMatch == null) return null;
    final encodedPolicy = es(policyMatch.group(1));
    final attempts = <String>[
      encodedPolicy.replaceAll('-', '+').replaceAll('~', '/').replaceAll('_', '='),
      encodedPolicy.replaceAll('-', '+').replaceAll('_', '/'),
    ];
    for (final attempt in attempts) {
      final decoded = _decodeBase64(attempt);
      if (decoded == null) continue;
      dynamic policy;
      try {
        policy = jsonDecode(decoded);
      } catch (_) {
        continue;
      }
      final statement = eList(eMap(policy)['Statement']);
      final resource = statement.isEmpty ? null : eMap(statement[0])['Resource'];
      if (eTruthy(resource)) {
        final trimmed = es(resource).replaceAll(RegExp(r'[*/]+$'), '');
        return RegExp(r'\.mpd$', caseSensitive: false).hasMatch(trimmed)
            ? trimmed
            : '$trimmed/index.mpd';
      }
    }
    return null;
  }

  static bool _isPlaceholderStream(String resolvedUrl, String originalUrl) =>
      resolvedUrl.contains('b164fbfb4347792950bdfbfb563d39d9') ||
      (resolvedUrl == originalUrl && originalUrl.contains('/other/2026/09/'));

  static String _detectStreamFormat(Object? declaredFormat, String url) {
    final format = es(declaredFormat).toUpperCase();
    if (format == 'DASH' || url.contains('.mpd')) return 'DASH';
    if (format == 'HLS' || url.contains('.m3u8')) return 'HLS';
    return 'MP4';
  }

  static Map<String, String>? _parseDetailUrl(String detailUrl) {
    final match = RegExp(r'^(https?):\/\/([^\/?#:@]+)(?::\d+)?',
            caseSensitive: false)
        .firstMatch(detailUrl);
    if (match == null) return null;
    final cleaned = detailUrl.replaceAll(RegExp(r'/+$'), '').split('?')[0];
    return <String, String>{
      'origin': '${match.group(1)}://${match.group(2)}',
      'path': eSlice(cleaned, cleaned.lastIndexOf('/') + 1),
    };
  }

  static Map<String, String> _buildSiteHeaders(
      String origin, String path, String subjectId) {
    final siteOrigin = origin.isEmpty ? 'https://themoviebox.xyz' : origin;
    return <String, String>{
      'Origin': siteOrigin,
      'Referer': path.isNotEmpty
          ? '$siteOrigin/movies/$path?id=$subjectId&type=/movie/detail&detailSe=&detailEp=&lang=en'
          : '$siteOrigin/',
      'User-Agent': _webUserAgent,
      'Accept': '*/*',
    };
  }

  static Map<String, dynamic>? _buildStreamCandidate(
      Map<String, dynamic> stream,
      Map<String, String> baseHeaders,
      Object? declaredFormat,
      Map<String, dynamic> playback) {
    final originalUrl = es(stream['url']);
    if (originalUrl.isEmpty) return null;

    final signCookie = es(stream['signCookie']);
    final resolvedUrl =
        _extractManifestUrlFromCookie(signCookie) ?? originalUrl;
    if (!RegExp(r'^https?://', caseSensitive: false).hasMatch(resolvedUrl) ||
        _isPlaceholderStream(resolvedUrl, originalUrl)) {
      return null;
    }

    final headers = Map<String, String>.from(baseHeaders);
    if (signCookie.isNotEmpty) {
      final signHeaderKey =
          eTruthy(stream['signHeaderKey']) ? es(stream['signHeaderKey']) : 'X-MB-Token';
      headers[signHeaderKey] = signCookie;
      headers['Cookie'] = signCookie;
    }
    return <String, dynamic>{
      'url': resolvedUrl,
      'format': _detectStreamFormat(declaredFormat, resolvedUrl),
      'resolution': _parseResolution(stream['resolutions']),
      'headers': headers,
      'streamId': stream['id'] != null
          ? es(stream['id'])
          : '${playback['subjectId']}|${playback['season']}|${playback['episode']}',
    };
  }

  /// Caption tracks for the first candidate, skipping Arabic.
  Future<List<ESubtitle>> _fetchSubtitles(
      String streamId, String trackLanguage, String subjectId) async {
    final encodedStreamId = Uri.encodeComponent(streamId);
    final endpoints = <String>[
      '/wefeed-mobile-bff/subject-api/get-stream-captions?subjectId=$subjectId&streamId=$encodedStreamId',
      '/wefeed-mobile-bff/subject-api/get-ext-captions?subjectId=$subjectId&resourceId=$encodedStreamId&episode=0',
    ];
    final responses = await eRunAll<dynamic>(
        endpoints, (endpoint) => _fetchMobileJson('GET', es(endpoint), null));
    final audioName = _toAudioDisplayName(trackLanguage);
    final seenUrls = <String>{};
    final subtitles = <ESubtitle>[];
    for (final json in responses) {
      final captions = eMap(eMap(json)['data'])['extCaptions'];
      if (captions is! List) continue;
      for (final rawCaption in captions) {
        final caption = eMap(rawCaption);
        final url = es(caption['url']);
        if (url.isEmpty || !seenUrls.add(url)) continue;
        final rawLanguage = eTruthy(caption['lanName'])
            ? caption['lanName']
            : (eTruthy(caption['language'])
                ? caption['language']
                : (eTruthy(caption['lan']) ? caption['lan'] : 'Unknown'));
        final language = _toLanguageName(rawLanguage);
        if (_isArabicLanguage(rawLanguage, language)) continue;
        subtitles.add(ESubtitle(
          url: url,
          label: '$language ($audioName)',
          language: language,
        ));
      }
    }
    return subtitles;
  }

  static bool _isDashStream(Map<String, dynamic> stream) =>
      es(stream['format']).toUpperCase() == 'DASH' ||
      es(stream['url']).contains('.mpd');

  Future<List<Map<String, dynamic>>> _fetchMobileStreams(
      Map<String, dynamic> playback, Map<String, dynamic> site) async {
    final json = await _fetchMobileJson(
        'GET',
        '/wefeed-mobile-bff/subject-api/play-info?subjectId=${playback['subjectId']}&se=${playback['season']}&ep=${playback['episode']}',
        null);
    final streams = eMap(eMap(json)['data'])['streams'];
    if (streams is! List) return <Map<String, dynamic>>[];

    final baseHeaders = _buildSiteHeaders(
        es(site['origin']), es(site['path']), es(playback['subjectId']));
    final all = <Map<String, dynamic>>[for (final raw in streams) eMap(raw)];
    final dashFirst = <Map<String, dynamic>>[
      ...all.where(_isDashStream),
      ...all.where((stream) => !_isDashStream(stream)),
    ];
    final candidates = <Map<String, dynamic>>[];
    for (final stream in dashFirst) {
      final candidate = _buildStreamCandidate(
          stream, baseHeaders, stream['format'], playback);
      if (candidate != null && es(candidate['format']) != 'MP4') {
        candidates.add(candidate);
      }
    }
    return candidates;
  }

  Future<Map<String, dynamic>?> _fetchWebStreamsFromOrigin(
      String origin, String path, Map<String, dynamic> playback) async {
    final headers = <String, String>{
      'User-Agent': _webUserAgent,
      'Referer': _buildSiteHeaders(origin, path, es(playback['subjectId']))['Referer']!,
      'Accept': 'application/json',
      'x-client-info': jsonEncode(<String, dynamic>{'timezone': 'Asia/Calcutta'}),
      'x-request-lang': 'en',
      'x-vip-restrict': '0',
      'x-no-high-risk-restrict': '0',
      'x-source': '',
    };
    final token =
        _authToken.isNotEmpty ? _authToken : await _ensureToken(false);
    if (token.isNotEmpty) headers['Authorization'] = 'Bearer $token';
    final url = '$origin/wefeed-h5api-bff/subject/play?subjectId=${playback['subjectId']}'
        '&se=${playback['season']}&ep=${playback['episode']}&detailPath=$path'
        '&streamSignType=1&supportCodecs%5Bhevc%5D=1&supportCodecs%5Bh264%5D=1';
    final response = await _http(url, headers: headers);
    if (eInt(response['status']) != 200) return null;
    final streams = eMap(eMap(_decode(eHttpBody(response)))['data'])['streams'];
    return streams is List && streams.isNotEmpty
        ? <String, dynamic>{'origin': origin, 'streams': streams}
        : null;
  }

  /// Tries each mirror origin in order until one answers with streams.
  Future<List<Map<String, dynamic>>> _fetchWebStreams(
      List<String> origins, String path, Map<String, dynamic> playback,
      [int index = 0]) async {
    if (index >= origins.length) return <Map<String, dynamic>>[];
    final hit =
        await _fetchWebStreamsFromOrigin(origins[index], path, playback);
    if (hit == null) return _fetchWebStreams(origins, path, playback, index + 1);
    final baseHeaders = _buildSiteHeaders(
        es(hit['origin']), path, es(playback['subjectId']));
    final out = <Map<String, dynamic>>[];
    for (final raw in eList(hit['streams'])) {
      final candidate = _buildStreamCandidate(eMap(raw), baseHeaders, 'MP4', playback);
      if (candidate != null) out.add(candidate);
    }
    return out;
  }

  // ---- tracks ----

  static Map<String, dynamic> _resolveMainSite(Map<String, dynamic> subject) {
    final detailUrl = es(subject['detailUrl']);
    final parsed = detailUrl.isNotEmpty ? _parseDetailUrl(detailUrl) : null;
    final parsedPath = parsed == null ? '' : es(parsed['path']);
    return <String, dynamic>{
      'origin': parsed?['origin'],
      'path': parsedPath.isNotEmpty
          ? parsedPath
          : (eTruthy(subject['detailPath']) ? es(subject['detailPath']) : null),
    };
  }

  Future<Map<String, dynamic>> _resolveTrackSite(
      Map<String, dynamic> context, Map<String, dynamic> track) async {
    if (es(track['subjectId']) == es(context['originalSubjectId'])) {
      return eMap(context['mainSite']);
    }
    String? detailUrl;
    String? detailPath;
    if (eTruthy(track['detailUrl'])) {
      detailUrl = es(track['detailUrl']);
    } else {
      final detail = eMap(await _fetchSubjectDetail(es(track['subjectId'])));
      detailUrl = eTruthy(detail['detailUrl']) ? es(detail['detailUrl']) : null;
      detailPath = detailUrl == null && eTruthy(detail['detailPath'])
          ? es(detail['detailPath'])
          : null;
    }
    final parsed = detailUrl != null ? _parseDetailUrl(detailUrl) : null;
    if (parsed != null) return parsed;
    if (detailPath != null) {
      return <String, dynamic>{
        'origin': eMap(context['mainSite'])['origin'],
        'path': detailPath,
      };
    }
    return eMap(context['mainSite']);
  }

  static List<Map<String, dynamic>> _extractAudioTracks(
      Map<String, dynamic> subject, String subjectId) {
    var originalLanguage = 'Original';
    final seenIds = <String>{};
    final tracks = <Map<String, dynamic>>[];
    for (final rawDub in eList(subject['dubs'])) {
      final dub = eMap(rawDub);
      final dubSubjectId = dub['subjectId'] != null ? es(dub['subjectId']) : '';
      final language = eTruthy(dub['lanName']) ? es(dub['lanName']) : '';
      if (dubSubjectId.isEmpty || language.isEmpty) continue;
      if (dubSubjectId == subjectId) {
        originalLanguage = language;
        continue;
      }
      if (!seenIds.add(dubSubjectId)) continue;
      tracks.add(<String, dynamic>{
        'subjectId': dubSubjectId,
        'language': language,
        'detailUrl': eTruthy(dub['detailUrl']) ? es(dub['detailUrl']) : null,
      });
    }
    tracks.insert(0, <String, dynamic>{
      'subjectId': subjectId,
      'language': originalLanguage,
      'detailUrl': null,
    });
    return tracks;
  }

  /// All candidates for one audio track, with its subtitles attached.
  Future<List<Map<String, dynamic>>> _resolveAudioTrack(
      Map<String, dynamic> context, Map<String, dynamic> track) async {
    try {
      final site = await _resolveTrackSite(context, track);
      final origins = <String>[];
      final origin = es(site['origin']);
      if (origin.isNotEmpty) {
        origins.add(origin.replaceAll(RegExp(r'/+$'), ''));
      }
      if (!origins.contains(_h5Api)) origins.add(_h5Api);

      final playback = <String, dynamic>{
        'subjectId': track['subjectId'],
        'season': context['season'],
        'episode': context['episode'],
      };
      final replies = await _runTasks(<Future<dynamic> Function()>[
        () => _fetchMobileStreams(playback, site),
        () => _fetchWebStreams(origins, es(site['path']), playback),
      ]);
      final candidates = <Map<String, dynamic>>[];
      for (final reply in replies) {
        if (reply is! List) continue;
        for (final raw in reply) {
          final candidate = eMap(raw);
          if (_isResolutionEnabled(es(candidate['resolution']))) {
            candidates.add(candidate);
          }
        }
      }
      if (candidates.isEmpty) return <Map<String, dynamic>>[];

      var subtitles = <ESubtitle>[];
      if (_readToggle('subtitles', true)) {
        subtitles = await _fetchSubtitles(
            es(candidates[0]['streamId']),
            es(track['language']),
            es(track['subjectId']));
      }
      return <Map<String, dynamic>>[
        for (final candidate in candidates)
          <String, dynamic>{
            ...candidate,
            'language': track['language'],
            'subtitles': subtitles,
          }
      ];
    } catch (_) {
      return <Map<String, dynamic>>[];
    }
  }

  static List<Map<String, dynamic>> _dedupeByUrl(
      List<Map<String, dynamic>> candidates) {
    final seenUrls = <String>{};
    return <Map<String, dynamic>>[
      for (final candidate in candidates)
        if (seenUrls.add(es(candidate['url']))) candidate
    ];
  }

  static List<Map<String, dynamic>> _sortByResolution(
      List<Map<String, dynamic>> candidates) {
    final entries = <Map<String, dynamic>>[
      for (var i = 0; i < candidates.length; i++)
        <String, dynamic>{'candidate': candidates[i], 'index': i}
    ];
    entries.sort((a, b) {
      final byRank = _resolutionRankOf(es(eMap(b['candidate'])['resolution'])) -
          _resolutionRankOf(es(eMap(a['candidate'])['resolution']));
      return byRank != 0 ? byRank : eInt(a['index']) - eInt(b['index']);
    });
    return <Map<String, dynamic>>[
      for (final entry in entries) eMap(entry['candidate'])
    ];
  }

  static EStream _toStreamResult(Map<String, dynamic> candidate) {
    final audioName = _toAudioDisplayName(candidate['language']);
    final label =
        '$_provider • $audioName • ${candidate['resolution']} • ${candidate['format']}';
    final rawSubtitles = candidate['subtitles'];
    return EStream(
      url: es(candidate['url']),
      label: label,
      quality: es(candidate['resolution']),
      headers: <String, String>{
        for (final header in eMap(candidate['headers']).entries)
          es(header.key): es(header.value)
      },
      subtitles: rawSubtitles is List<ESubtitle>
          ? rawSubtitles
          : const <ESubtitle>[],
    );
  }

  // ---- labels ----

  static String _extractLanguageBase(Object? rawName) => es(rawName)
      .split(RegExp(r'\sdub', caseSensitive: false))[0]
      .split(RegExp(r'\ssub', caseSensitive: false))[0]
      .trim();

  static String _capitalize(String text) => text.isEmpty
      ? text
      : '${text[0].toUpperCase()}${text.substring(1)}';

  static String _toAudioTrackLabel(Object? rawName) {
    final raw = es(rawName);
    if (RegExp(r'original', caseSensitive: false).hasMatch(raw)) {
      return 'Original';
    }
    final isHardsub = RegExp(r'\ssub', caseSensitive: false).hasMatch(raw);
    final base = _extractLanguageBase(raw);
    if (base.isEmpty) return _capitalize(raw.trim());
    final regionalLabel = _regionalAudioLabels[base.toLowerCase()];
    if (regionalLabel != null) {
      return isHardsub ? '$regionalLabel Hardsub' : regionalLabel;
    }
    return '${_capitalize(base)}${isHardsub ? ' Hardsub' : ' Dub'}';
  }

  static String _toAudioDisplayName(Object? rawName) {
    final regionalLabel =
        _regionalAudioLabels[_extractLanguageBase(rawName).toLowerCase()];
    return regionalLabel ?? es(rawName).replaceAll('dub', 'Audio');
  }

  static String _toLanguageName(Object? rawLanguage) {
    final raw = es(rawLanguage).trim();
    final code = raw.toLowerCase();
    return _languageNames[code] ??
        _languageNames[code.split('-')[0]] ??
        raw;
  }

  static bool _isArabicLanguage(Object? rawLanguage, String languageName) =>
      RegExp(r'^(ar|ara|arabic)\b', caseSensitive: false)
          .hasMatch(es(rawLanguage).trim()) ||
      languageName == 'Arabic';

  // ---- device id ----

  static String _randomDeviceId() {
    final random = math.Random();
    final buffer = StringBuffer();
    for (var i = 0; i < 16; i++) {
      buffer.write(random.nextInt(256).toRadixString(16).padLeft(2, '0'));
    }
    return buffer.toString();
  }

  // ---- signed request helpers ----

  String _buildClientToken(int timestamp) {
    final value = '$timestamp';
    return '$value,${_md5Hex(value.split('').reversed.join())}';
  }

  static String _buildCanonicalString({
    required String method,
    required String accept,
    required String contentType,
    required String url,
    required String? body,
    required int timestamp,
  }) {
    final match = RegExp(r'^[a-z][a-z0-9+.-]*:\/\/[^\/?#]*([^?#]*)(?:\?([^#]*))?',
            caseSensitive: false)
        .firstMatch(url);
    final path = match == null ? '' : (match.group(1) ?? '');
    final rawQuery =
        match != null && match.group(2) != null ? match.group(2)! : '';
    var canonicalUrl = path;
    if (rawQuery.isNotEmpty) {
      final rawPairs = rawQuery.split('&');
      final pairs = <Map<String, dynamic>>[];
      for (var index = 0; index < rawPairs.length; index++) {
        final pieces = rawPairs[index].split('=');
        pairs.add(<String, dynamic>{
          'key': pieces[0],
          'value': pieces.length > 1 ? pieces[1] : '',
          'index': index,
        });
      }
      pairs.sort((a, b) {
        final keyA = es(a['key']);
        final keyB = es(b['key']);
        if (keyA != keyB) return keyA.compareTo(keyB);
        return eInt(a['index']) - eInt(b['index']);
      });
      canonicalUrl =
          '$path?${pairs.map((pair) => '${pair['key']}=${pair['value']}').join('&')}';
    }
    final bodyHash = body == null ? '' : _md5Hex(body);
    final bodyLength = body == null ? '' : '${eUtf8Bytes(body).length}';
    return '${method.toUpperCase()}\n$accept\n$contentType\n$bodyLength\n$timestamp\n$bodyHash\n$canonicalUrl';
  }

  static String _buildRequestSignature({
    required String method,
    required String accept,
    required String contentType,
    required String url,
    required String? body,
    required int timestamp,
  }) {
    // The shipped key is base64 twice over.
    final keyText = _decodeBase64(_decodeBase64(
            'NzZpUmwwN3MweFNOOWpxbUVXQXQ3OUVCSlp1bElRSXNWNjRGWnIyTw==') ??
        '') ?? '';
    final keyBytes = <int>[
      for (var i = 0; i < keyText.length; i++) keyText.codeUnitAt(i)
    ];
    final canonical = _buildCanonicalString(
      method: method,
      accept: accept,
      contentType: contentType,
      url: url,
      body: body,
      timestamp: timestamp,
    );
    final signature = eBase64Bytes(_hmacMd5(keyBytes, eUtf8Bytes(canonical)));
    return '$timestamp|2|$signature';
  }

  static String _parseTokenHeader(String headerValue) {
    if (headerValue.isEmpty) return '';
    try {
      final token = eMap(jsonDecode(headerValue))['token'];
      return token is String && token.split('.').length == 3 ? token : '';
    } catch (_) {
      return '';
    }
  }

  // ---- misc ----

  static dynamic _decode(String text) {
    if (text.trim().isEmpty) return null;
    try {
      return jsonDecode(text);
    } catch (_) {
      return null;
    }
  }
}

// ---- md5 / hmac (dart:convert has no digest, so the JS's own MD5 is kept) ----

int _md5Rotate(int x, int count) {
  final unsigned = eUint32(x);
  return eInt32((unsigned << count) | (unsigned >> (32 - count)));
}

List<int> _md5Bytes(List<int> input) {
  const shifts = <List<int>>[
    <int>[7, 12, 17, 22],
    <int>[5, 9, 14, 20],
    <int>[4, 11, 16, 23],
    <int>[6, 10, 15, 21],
  ];
  final k = List<int>.generate(64,
      (i) => eInt32((math.sin(i + 1).abs() * 4294967296).floor()));
  final s = List<int>.generate(64, (i) => shifts[i >> 4][i & 3]);

  final message = List<int>.from(input)..add(128);
  while (message.length % 64 != 56) {
    message.add(0);
  }
  final bits = input.length * 8;
  final low = bits % 4294967296;
  final high = bits ~/ 4294967296;
  for (var i = 0; i < 4; i++) {
    message.add((low >> (8 * i)) & 255);
  }
  for (var i = 0; i < 4; i++) {
    message.add((high >> (8 * i)) & 255);
  }

  var a0 = 1732584193;
  var b0 = -271733879;
  var c0 = -1732584194;
  var d0 = 271733878;

  for (var offset = 0; offset < message.length; offset += 64) {
    final m = List<int>.generate(
        16,
        (i) => eInt32(message[offset + i * 4] |
            (message[offset + i * 4 + 1] << 8) |
            (message[offset + i * 4 + 2] << 16) |
            (message[offset + i * 4 + 3] << 24)));
    var a = a0;
    var b = b0;
    var c = c0;
    var d = d0;
    for (var i = 0; i < 64; i++) {
      int f;
      int g;
      if (i < 16) {
        f = (b & c) | (~b & d);
        g = i;
      } else if (i < 32) {
        f = (d & b) | (~d & c);
        g = (5 * i + 1) % 16;
      } else if (i < 48) {
        f = b ^ c ^ d;
        g = (3 * i + 5) % 16;
      } else {
        f = c ^ (b | ~d);
        g = (7 * i) % 16;
      }
      f = eInt32(f + a + k[i] + m[g]);
      a = d;
      d = c;
      c = b;
      b = eInt32(b + _md5Rotate(f, s[i]));
    }
    a0 = eInt32(a0 + a);
    b0 = eInt32(b0 + b);
    c0 = eInt32(c0 + c);
    d0 = eInt32(d0 + d);
  }

  final words = <int>[a0, b0, c0, d0];
  final out = <int>[];
  for (var i = 0; i < 4; i++) {
    for (var j = 0; j < 4; j++) {
      out.add((eUint32(words[i]) >> (8 * j)) & 255);
    }
  }
  return out;
}

String _md5Hex(String text) => eHex(_md5Bytes(eUtf8Bytes(text)));

List<int> _hmacMd5(List<int> keyBytes, List<int> messageBytes) {
  final inner = <int>[];
  final outer = <int>[];
  for (var i = 0; i < 64; i++) {
    final keyByte = i < keyBytes.length ? keyBytes[i] : 0;
    inner.add(keyByte ^ 54);
    outer.add(keyByte ^ 92);
  }
  return _md5Bytes(<int>[...outer, ..._md5Bytes(<int>[...inner, ...messageBytes])]);
}

/// Strict base64 decode (Latin-1 string), null where the JS would throw.
String? _decodeBase64(String value) {
  var padded = value.replaceAll(RegExp(r'\s'), '');
  var remainder = padded.length % 4;
  while (remainder > 0 && remainder < 4) {
    padded += '=';
    remainder += 1;
  }
  if (!RegExp(r'^[A-Za-z0-9+/]*={0,2}$').hasMatch(padded)) return null;
  const alphabet =
      'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/';
  final buffer = StringBuffer();
  for (var i = 0; i < padded.length; i += 4) {
    final n0 = alphabet.indexOf(padded[i]);
    final n1 = alphabet.indexOf(padded[i + 1]);
    final n2 = padded[i + 2] == '=' ? -1 : alphabet.indexOf(padded[i + 2]);
    final n3 = padded[i + 3] == '=' ? -1 : alphabet.indexOf(padded[i + 3]);
    buffer.writeCharCode((n0 << 2) | (n1 >> 4));
    if (n2 != -1) buffer.writeCharCode(((n1 & 15) << 4) | (n2 >> 2));
    if (n3 != -1) buffer.writeCharCode(((n2 & 3) << 6) | n3);
  }
  return buffer.toString();
}
