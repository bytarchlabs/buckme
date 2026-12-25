// Mapple, ported from the Eclipsia CloudStream source `maelith.js`.
//
// Opens a session against mapple.fun (cookie jar, playback token, and a
// SHA-256 proof-of-work challenge when the API asks for one), asks each
// configured server for an encrypted stream url, and expands the HLS master
// playlist into one stream per variant.

import 'dart:convert';
import 'dart:math' as math;

import 'eclipsia_framework.dart';

class MaelithSource extends ESiteSource {
  @override
  String get id => 'maelith';

  @override
  String get name => 'Maelith.';

  @override
  String get siteUrl => 'https://mapple.fun';

  static const String _base = 'https://mapple.fun';
  static const String _desktopUa =
      'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 '
      '(KHTML, like Gecko) Chrome/157.0.0.0 Safari/537.36';
  static const String _mobileUa =
      'Mozilla/5.0 (Linux; Android 10) AppleWebKit/537.36 '
      '(KHTML, like Gecko) Chrome/157.0.0.0 Safari/537.36';

  /// The servers the site exposes; only some have a `source` slug, the rest
  /// are addressed by their `key` (which the JS never sends).
  static const List<_Server> _servers = <_Server>[
    _Server('Zeus', 'mapple'),
    _Server('Aphrodite'),
    _Server('Hephaestus'),
    _Server('Prometheus', 's10'),
    _Server('Poseidon', 's25'),
    _Server('Atlas'),
  ];

  @override
  Future<List<EStream>> streams(EQuery query) => guard(() async {
        final type = _mediaTypeOf(query.mediaType);
        if (!RegExp(r'^\d+$').hasMatch(query.tmdbId)) return const <EStream>[];
        if (type != 'movie' && type != 'tv') return const <EStream>[];
        if (type == 'tv' && (query.season <= 0 || query.episode <= 0)) {
          return const <EStream>[];
        }
        final tvSlug = type == 'tv' ? '${query.season}-${query.episode}' : '';
        final referer = type == 'tv'
            ? '$_base/tv/${query.tmdbId}/${query.season}/${query.episode}'
            : '$_base/movie/${query.tmdbId}';
        final session =
            await _createSession(referer, query.tmdbId, type, tvSlug);
        if (session == null) return const <EStream>[];
        final results = await eRunAll<List<EStream>>(
          _servers,
          (raw) => _fetchServerStreams(
              raw as _Server, type, tvSlug, session, query.tmdbId),
        );
        final all = <EStream>[];
        for (final list in results) {
          if (list != null) all.addAll(list);
        }
        return _selectStreams(all);
      });

  // ---- session ----

  /// The whole handshake: home page (cookies), ui session token, then the
  /// playback token (with proof of work when demanded). Null on any failure.
  Future<_Session?> _createSession(
      String referer, String tmdbId, String type, String tvSlug) async {
    final jar = _CookieJar();
    try {
      final home = await _request(_base,
          headers: <String, String>{
            'User-Agent': _mobileUa,
            'Accept': 'text/html',
          });
      if (home == null) return null;
      jar.update(home);
      final tokenResponse = await _request('$_base/api/ui/session',
          method: 'POST',
          headers: _apiHeaders(referer, true, jar.serialize()),
          body: '');
      if (tokenResponse == null) return null;
      jar.update(tokenResponse);
      if (!_ok(tokenResponse)) return null;
      final tokenData = _jsonBody(tokenResponse);
      final requestToken = tokenData is Map ? es(tokenData['token']) : '';
      if (requestToken.isEmpty) return null;
      return await _open(jar, referer, requestToken, <String, dynamic>{
        'mediaId': eInt(tmdbId),
        'mediaType': type,
        'tv_slug': tvSlug,
        'requestToken': requestToken,
      });
    } catch (_) {
      return null;
    }
  }

  /// Gets a playback token for [payload], solving the proof-of-work
  /// challenge and retrying once when the API requires it.
  Future<_Session?> _open(_CookieJar jar, String referer, String requestToken,
      Map<String, dynamic> payload) async {
    final result = await _initPlayback(jar, referer, payload);
    if (result is Map && eTruthy(result['success']) && eTruthy(result['token'])) {
      return _Session(requestToken, es(result['token']), jar, referer);
    }
    if (!(result is Map &&
        eTruthy(result['requiresPow']) &&
        eTruthy(result['pow']))) {
      return null;
    }
    final pow = eMap(result['pow']);
    final difficulty =
        eTruthy(pow['difficulty']) ? eInt(pow['difficulty']) : 18;
    final nonce = _solveProofOfWork(es(pow['challenge']), difficulty);
    if (nonce == null) return null;
    final second = await _initPlayback(jar, referer, <String, dynamic>{
      'mediaId': payload['mediaId'],
      'mediaType': payload['mediaType'],
      'tv_slug': payload['tv_slug'],
      'requestToken': requestToken,
      'pow': <String, dynamic>{
        'challengeId': pow['challengeId'],
        'nonce': nonce,
      },
    });
    if (second is Map && eTruthy(second['token'])) {
      return _Session(requestToken, es(second['token']), jar, referer);
    }
    return null;
  }

  Future<dynamic> _initPlayback(
      _CookieJar jar, String referer, Map<String, dynamic> payload) async {
    final response = await _request('$_base/api/playback-init',
        method: 'POST',
        headers: _apiHeaders(referer, true, jar.serialize()),
        body: jsonEncode(payload));
    if (response == null) return null;
    jar.update(response);
    return _jsonBody(response);
  }

  // ---- one server ----

  Future<List<EStream>> _fetchServerStreams(_Server server, String type,
      String tvSlug, _Session session, String tmdbId) async {
    try {
      final data = <String, dynamic>{
        'mediaId': eInt(tmdbId),
        'mediaType': type,
        'tv_slug': tvSlug,
      };
      if (server.source != null) data['source'] = server.source;
      final encrypted = await _fetchJson('$_base/api/encrypt',
          method: 'POST',
          headers: _apiHeaders(session.referer, true, session.jar.serialize()),
          body: jsonEncode(<String, dynamic>{
            'data': data,
            'endpoint': 'stream-encrypted',
            'requestToken': session.requestToken,
          }));
      if (!(encrypted is Map && eTruthy(encrypted['url']))) {
        return const <EStream>[];
      }
      final streamEndpoint = '$_base${es(encrypted['url'])}'
          '&requestToken=${Uri.encodeComponent(session.requestToken)}'
          '&token=${Uri.encodeComponent(session.playbackToken)}';
      final streamData = await _fetchJson(streamEndpoint,
          headers:
              _apiHeaders(session.referer, false, session.jar.serialize()));
      dynamic streamUrl;
      if (streamData is Map &&
          eTruthy(streamData['success']) &&
          streamData['data'] is Map) {
        streamUrl = eMap(streamData['data'])['stream_url'];
      }
      final text = es(streamUrl);
      if (!RegExp(r'^https?://', caseSensitive: false).hasMatch(text) ||
          text.contains('playback-unavailable')) {
        return const <EStream>[];
      }
      final variants = await _parseMasterPlaylist(text, server.name);
      if (variants != null && variants.isNotEmpty) return variants;
      return <EStream>[_toStream(text, server.name, 'Auto')];
    } catch (_) {
      return const <EStream>[];
    }
  }

  /// Expands an HLS master playlist into one stream per variant, labelled by
  /// the RESOLUTION of the preceding #EXT-X-STREAM-INF line.
  Future<List<EStream>?> _parseMasterPlaylist(
      String playlistUrl, String serverName) async {
    final response = await _request(playlistUrl, headers: _playbackHeaders());
    if (response == null || !_ok(response)) return null;
    final content = eHttpBody(response);
    if (!content.contains('#EXT-X-STREAM-INF')) return null;
    final streams = <EStream>[];
    var quality = 'Unknown';
    for (final rawLine in content.split('\n')) {
      final line = rawLine.trim();
      if (line.startsWith('#EXT-X-STREAM-INF')) {
        final resolution = RegExp(r'RESOLUTION=(\d+)x(\d+)').firstMatch(line);
        quality = resolution == null
            ? 'Unknown'
            : _resolutionLabel(eInt(resolution.group(1)), eInt(resolution.group(2)));
      } else if (line.isNotEmpty && !line.startsWith('#')) {
        streams.add(_toStream(
            _resolvePlaylistUrl(line, playlistUrl), serverName, quality));
        quality = 'Unknown';
      }
    }
    return streams;
  }

  static String _resolvePlaylistUrl(String entry, String playlistUrl) {
    if (RegExp(r'^https?://', caseSensitive: false).hasMatch(entry)) {
      return entry;
    }
    final cleanUrl = playlistUrl.split('#')[0].split('?')[0];
    if (entry.startsWith('/')) {
      final origin =
          RegExp(r'^(https?://[^/]+)', caseSensitive: false).firstMatch(cleanUrl);
      return '${origin == null ? '' : origin.group(1)}$entry';
    }
    final lastSlash = cleanUrl.lastIndexOf('/');
    return '${cleanUrl.substring(0, lastSlash + 1)}$entry';
  }

  static String _resolutionLabel(int width, int height) {
    if (width >= 3200 || height >= 2000) return '2160p';
    if (width >= 1800 || height >= 1000) return '1080p';
    if (width >= 1200 || height >= 700) return '720p';
    return '${height}p';
  }

  static EStream _toStream(String url, String serverName, String quality) {
    final label = 'Mapple \u2022 $serverName';
    return EStream(
      url: url,
      label: label,
      quality: quality,
      headers: _playbackHeaders(),
    );
  }

  /// Keeps only the 1080p and 2160p candidates, best first, at most 20.
  ///
  /// The JS prefixes the labels with zero-width characters to force this
  /// order in the TV engine's list; the order is applied here instead, so the
  /// labels stay plain.
  static List<EStream> _selectStreams(List<EStream> streams) {
    final seen = <String>{};
    final candidates = <MapEntry<int, EStream>>[];
    for (final stream in streams) {
      if (stream.url.isEmpty || !seen.add(stream.url)) continue;
      final rank = _qualityRank(stream.quality);
      if (rank == 10 || rank == 6) {
        candidates.add(MapEntry(rank, stream));
      }
    }
    final indexed = <MapEntry<int, MapEntry<int, EStream>>>[
      for (var i = 0; i < candidates.length; i++) MapEntry(i, candidates[i])
    ];
    indexed.sort((a, b) {
      final byRank = b.value.key - a.value.key;
      return byRank != 0 ? byRank : a.key - b.key;
    });
    return [for (final entry in indexed.take(20)) entry.value.value];
  }

  static int _qualityRank(Object? quality) {
    final value = eLower(quality);
    if (value == 'auto') return 5;
    if (RegExp(r'2160|4k|uhd').hasMatch(value)) return 10;
    if (RegExp(r'1440|2k').hasMatch(value)) return 8;
    if (RegExp(r'1080|fhd').hasMatch(value)) return 6;
    if (RegExp(r'720|hd').hasMatch(value)) return 4;
    if (value.contains('480')) return 2;
    return 0;
  }

  // ---- http ----

  static Map<String, String> _apiHeaders(
      String referer, bool isJson, String cookie) {
    final headers = <String, String>{
      'User-Agent': _mobileUa,
      'Accept': '*/*',
      'Origin': _base,
      'Referer': referer,
    };
    if (isJson) headers['Content-Type'] = 'application/json';
    if (cookie.isNotEmpty) headers['Cookie'] = cookie;
    return headers;
  }

  static Map<String, String> _playbackHeaders() => <String, String>{
        'Referer': '$_base/',
        'Origin': _base,
        'User-Agent': _desktopUa,
      };

  /// A rich request, or null when the network call failed (the JS fetch
  /// rejection).
  static Future<Map<String, dynamic>?> _request(String url,
      {String method = 'GET',
      Map<String, String>? headers,
      String body = ''}) async {
    final response =
        await eHttp(url, method: method, headers: headers, body: body);
    if (response.isEmpty) return null;
    return response;
  }

  static bool _ok(Map<String, dynamic> response) {
    final status = eInt(response['status']);
    return status >= 200 && status < 300;
  }

  static dynamic _jsonBody(Map<String, dynamic> response) {
    final body = eHttpBody(response);
    if (body.trim().isEmpty) return null;
    try {
      return jsonDecode(body);
    } catch (_) {
      return null;
    }
  }

  static Future<dynamic> _fetchJson(String url,
      {String method = 'GET',
      Map<String, String>? headers,
      String body = ''}) async {
    final response =
        await _request(url, method: method, headers: headers, body: body);
    if (response == null || !_ok(response)) return null;
    return _jsonBody(response);
  }

  static String _mediaTypeOf(String mediaType) {
    var type = eLower(eTrim(mediaType));
    if (type == 'series' || type == 'show' || type == 'other') type = 'tv';
    return type;
  }

  // ---- sha-256 proof of work ----

  static int _shr(int value, int bits) => eUint32(value) >> bits;

  static int _shl(int value, int bits) => eInt32(value << bits);

  static int _rotr(int value, int bits) =>
      _shr(value, bits) | _shl(value, 32 - bits);

  static final List<int> _kConstants = <int>[
    1116352408, 1899447441, 3049323471, 3921009573, 961987163, 1508970993,
    2453635748, 2870763221, 3624381080, 310598401, 607225278, 1426881987,
    1925078388, 2162078206, 2614888103, 3248222580, 3835390401, 4022224774,
    264347078, 604807628, 770255983, 1249150122, 1555081692, 1996064986,
    2554220882, 2821834349, 2952996808, 3210313671, 3336571891, 3584528711,
    113926993, 338241895, 666307205, 773529912, 1294757372, 1396182291,
    1695183700, 1986661051, 2177026350, 2456956037, 2730485921, 2820302411,
    3259730800, 3345764771, 3516065817, 3600352804, 4094571909, 275423344,
    430227734, 506948616, 659060556, 883997877, 958139571, 1322822218,
    1537002063, 1747873779, 1955562222, 2024104815, 2227730452, 2361852424,
    2428436474, 2756734187, 3204031479, 3329325298,
  ];

  static final List<int> _sha256Is = <int>[
    1779033703, 3144134277, 1013904242, 2773480762, //
    1359893119, 2600822924, 528734635, 1541459225,
  ].map(eInt32).toList();

  /// One SHA-256 block: [data] at [offset], mutating [state] and [schedule].
  static void _compress(
      List<int> state, List<int> schedule, List<int> data, int offset) {
    for (var i = 0; i < 16; i++) {
      final pos = offset + i * 4;
      schedule[i] = eInt32((data[pos] << 24) |
          (data[pos + 1] << 16) |
          (data[pos + 2] << 8) |
          data[pos + 3]);
    }
    for (var i = 16; i < 64; i++) {
      final w15 = schedule[i - 15];
      final w2 = schedule[i - 2];
      schedule[i] = eInt32(schedule[i - 16] +
          ((_shr(w15, 7) | _shl(w15, 25)) ^
              (_shr(w15, 18) | _shl(w15, 14)) ^
              _shr(w15, 3)) +
          schedule[i - 7] +
          ((_shr(w2, 17) | _shl(w2, 15)) ^
              (_shr(w2, 19) | _shl(w2, 13)) ^
              _shr(w2, 10)));
    }
    var a = state[0];
    var b = state[1];
    var c = state[2];
    var d = state[3];
    var e = state[4];
    var f = state[5];
    var g = state[6];
    var h = state[7];
    for (var i = 0; i < 64; i += 8) {
      var sum1 = _rotr(e, 6) ^ _rotr(e, 11) ^ _rotr(e, 25);
      var choice = (e & f) ^ ((~e) & g);
      var temp1 = eInt32(h + sum1 + choice + _kConstants[i] + schedule[i]);
      var sum0 = _rotr(a, 2) ^ _rotr(a, 13) ^ _rotr(a, 22);
      var majority = (a & b) ^ (a & c) ^ (b & c);
      d = eInt32(d + temp1);
      h = eInt32(temp1 + sum0 + majority);

      sum1 = _rotr(d, 6) ^ _rotr(d, 11) ^ _rotr(d, 25);
      choice = (d & e) ^ ((~d) & f);
      temp1 = eInt32(g + sum1 + choice + _kConstants[i + 1] + schedule[i + 1]);
      sum0 = _rotr(h, 2) ^ _rotr(h, 13) ^ _rotr(h, 22);
      majority = (h & a) ^ (h & b) ^ (a & b);
      c = eInt32(c + temp1);
      g = eInt32(temp1 + sum0 + majority);

      sum1 = _rotr(c, 6) ^ _rotr(c, 11) ^ _rotr(c, 25);
      choice = (c & d) ^ ((~c) & e);
      temp1 = eInt32(f + sum1 + choice + _kConstants[i + 2] + schedule[i + 2]);
      sum0 = _rotr(g, 2) ^ _rotr(g, 13) ^ _rotr(g, 22);
      majority = (g & h) ^ (g & a) ^ (h & a);
      b = eInt32(b + temp1);
      f = eInt32(temp1 + sum0 + majority);

      sum1 = _rotr(b, 6) ^ _rotr(b, 11) ^ _rotr(b, 25);
      choice = (b & c) ^ ((~b) & d);
      temp1 = eInt32(e + sum1 + choice + _kConstants[i + 3] + schedule[i + 3]);
      sum0 = _rotr(f, 2) ^ _rotr(f, 13) ^ _rotr(f, 22);
      majority = (f & g) ^ (f & h) ^ (g & h);
      a = eInt32(a + temp1);
      e = eInt32(temp1 + sum0 + majority);

      sum1 = _rotr(a, 6) ^ _rotr(a, 11) ^ _rotr(a, 25);
      choice = (a & b) ^ ((~a) & c);
      temp1 = eInt32(d + sum1 + choice + _kConstants[i + 4] + schedule[i + 4]);
      sum0 = _rotr(e, 2) ^ _rotr(e, 13) ^ _rotr(e, 22);
      majority = (e & f) ^ (e & g) ^ (f & g);
      h = eInt32(h + temp1);
      d = eInt32(temp1 + sum0 + majority);

      sum1 = _rotr(h, 6) ^ _rotr(h, 11) ^ _rotr(h, 25);
      choice = (h & a) ^ ((~h) & b);
      temp1 = eInt32(c + sum1 + choice + _kConstants[i + 5] + schedule[i + 5]);
      sum0 = _rotr(d, 2) ^ _rotr(d, 13) ^ _rotr(d, 22);
      majority = (d & e) ^ (d & f) ^ (e & f);
      g = eInt32(g + temp1);
      c = eInt32(temp1 + sum0 + majority);

      sum1 = _rotr(g, 6) ^ _rotr(g, 11) ^ _rotr(g, 25);
      choice = (g & h) ^ ((~g) & a);
      temp1 = eInt32(b + sum1 + choice + _kConstants[i + 6] + schedule[i + 6]);
      sum0 = _rotr(c, 2) ^ _rotr(c, 13) ^ _rotr(c, 22);
      majority = (c & d) ^ (c & e) ^ (d & e);
      f = eInt32(f + temp1);
      b = eInt32(temp1 + sum0 + majority);

      sum1 = _rotr(f, 6) ^ _rotr(f, 11) ^ _rotr(f, 25);
      choice = (f & g) ^ ((~f) & h);
      temp1 = eInt32(a + sum1 + choice + _kConstants[i + 7] + schedule[i + 7]);
      sum0 = _rotr(b, 2) ^ _rotr(b, 13) ^ _rotr(b, 22);
      majority = (b & c) ^ (b & d) ^ (c & d);
      e = eInt32(e + temp1);
      a = eInt32(temp1 + sum0 + majority);
    }
    state[0] = eInt32(state[0] + a);
    state[1] = eInt32(state[1] + b);
    state[2] = eInt32(state[2] + c);
    state[3] = eInt32(state[3] + d);
    state[4] = eInt32(state[4] + e);
    state[5] = eInt32(state[5] + f);
    state[6] = eInt32(state[6] + g);
    state[7] = eInt32(state[7] + h);
  }

  static int _countLeadingZeros(int value) {
    if (value == 0) return 32;
    var count = 0;
    while (value > 0) {
      value = _shl(value, 1);
      count++;
    }
    return count;
  }

  static bool _hasLeadingZeroBits(List<int> state, int requiredBits) {
    var remaining = requiredBits;
    for (var i = 0; i < 8; i++) {
      if (remaining <= 0) return true;
      if (state[i] == 0) {
        remaining -= 32;
        continue;
      }
      return _countLeadingZeros(state[i]) >= remaining;
    }
    return true;
  }

  static int _pow10(int exponent) {
    var value = 1;
    for (var i = 0; i < exponent; i++) {
      value *= 10;
    }
    return value;
  }

  /// Finds a decimal nonce so that sha256(challenge + nonce) has
  /// [difficulty] leading zero bits, trying 1..8 digit nonces (capped at
  /// 20,000,000 per length). Null when no nonce was found.
  static String? _solveProofOfWork(String challenge, int difficulty) {
    final prefix = eUtf8Bytes(challenge);
    final prefixLength = prefix.length;
    final state = List<int>.filled(8, 0);
    final midState = List<int>.filled(8, 0);
    final schedule = List<int>.filled(64, 0);
    final firstDynamicBlock = prefixLength ~/ 64;

    for (var digits = 1; digits <= 8; digits++) {
      final rangeStart = digits == 1 ? 0 : _pow10(digits - 1);
      final rangeEnd = math.min(_pow10(digits), 20000000);
      final messageLength = prefixLength + digits;
      final paddedLength = ((messageLength + 9 + 63) ~/ 64) * 64;
      final buffer = List<int>.filled(paddedLength, 0);
      for (var index = 0; index < prefixLength; index++) {
        buffer[index] = prefix[index];
      }
      buffer[messageLength] = 128;
      final bitLength = messageLength * 8;
      buffer[paddedLength - 4] = (bitLength >> 24) & 255;
      buffer[paddedLength - 3] = (bitLength >> 16) & 255;
      buffer[paddedLength - 2] = (bitLength >> 8) & 255;
      buffer[paddedLength - 1] = bitLength & 255;

      midState.setAll(0, _sha256Is);
      for (var block = 0; block < firstDynamicBlock; block++) {
        _compress(midState, schedule, buffer, block * 64);
      }

      for (var nonce = rangeStart; nonce < rangeEnd; nonce++) {
        var remainder = nonce;
        for (var pos = messageLength - 1; pos >= prefixLength; pos--) {
          buffer[pos] = 48 + remainder % 10;
          remainder = remainder ~/ 10;
        }
        state.setAll(0, midState);
        for (var offset = firstDynamicBlock * 64;
            offset < paddedLength;
            offset += 64) {
          _compress(state, schedule, buffer, offset);
        }
        if (_hasLeadingZeroBits(state, difficulty)) return nonce.toString();
      }
    }
    return null;
  }
}

class _Server {
  const _Server(this.name, [this.source]);

  final String name;
  final String? source;
}

class _Session {
  _Session(this.requestToken, this.playbackToken, this.jar, this.referer);

  final String requestToken;
  final String playbackToken;
  final _CookieJar jar;
  final String referer;
}

/// The cookies the API sets along the handshake, replayed on each request.
class _CookieJar {
  final Map<String, String> cookies = <String, String>{};

  void update(Map<String, dynamic>? response) {
    if (response == null) return;
    final raw = response['cookies'];
    if (raw is Map) {
      for (final entry in raw.entries) {
        cookies[es(entry.key)] = es(entry.value);
      }
    } else if (raw is String && raw.isNotEmpty) {
      // Only the first name=value of a set-cookie string, like the JS.
      final pair = raw.split(';')[0].split('=');
      if (pair.length >= 2) {
        cookies[pair[0].trim()] = pair.sublist(1).join('=').trim();
      }
    }
  }

  String serialize() =>
      cookies.entries.map((entry) => '${entry.key}=${entry.value}').join('; ');
}
