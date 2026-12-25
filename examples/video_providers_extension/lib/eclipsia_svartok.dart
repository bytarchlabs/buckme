// Vivarium, ported from the Eclipsia CloudStream source `svartok.js`.
//
// The API is signed (HMAC-SHA256 over method, path, timestamp and nonce) and
// guarded by a small proof-of-work header. Stream candidates arrive as
// server-sent events, one `source` event per provider; candidates are grouped
// per provider and dub language, and the best of each group is labelled
// "Auto".

import 'dart:convert';

import 'eclipsia_framework.dart';

class SvartokSource extends ESiteSource {
  @override
  String get id => 'svartok';

  @override
  String get name => 'Svartok.';

  @override
  String get siteUrl => 'https://vivarium.st';

  @override
  Future<List<EStream>> streams(EQuery query) =>
      guard(() => _VivariumSession(query).run());
}

class _VivariumSession {
  _VivariumSession(this.query) {
    _innerPad = _buildPad(0x36);
    _outerPad = _buildPad(0x5c);
  }

  final EQuery query;

  static const String _configUrl = 'https://cdn.eclipsia.dpdns.org/config.json';
  static const String _userAgent =
      'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 '
      '(KHTML, like Gecko) Chrome/157.0.0.0 Safari/537.36';

  // SCRAPER_SETTINGS has no BuckMe equivalent, so the JS defaults apply:
  // Hemera and Hyperion are the enabled providers, Hindi the enabled dub.
  static const List<String> _enabledProviders = <String>['hemera', 'hyperion'];
  static const List<String> _enabledLanguages = <String>['hi'];
  static const List<String> _fastProviders = <String>['Poseidon', 'Hemera'];

  static const int _powMaxBits = 14;
  static const int _powMaxTries = 4194304;

  static const String _defaultHmacKey =
      'a6a4640a38c1337737b50f8dd589e3b96715cae7bab6a8d0d55e9dc1a41c5dd1';

  String _base = 'https://vivarium.st';
  String _secret =
      '5f32c057441aee77f4247e28c25ff104517256dcda7c04dea51a8c9288dd5916';
  String _clientVersion = 'bfbe0daa4503';
  List<int> _hmacKeyBytes = eUtf8Bytes(_defaultHmacKey);
  late List<int> _innerPad;
  late List<int> _outerPad;
  int _clockOffsetMs = 0;

  int _powXor = 4251152164;
  int _powRot = 22;
  int _powMul = 2476564355;
  String _powOrder = '102';
  int _powBits = 12;
  bool _powOnEs = false;

  List<int> _pfT = <int>[3647586557, 965768845, 483155425, 2087001107];
  List<int> _pfY = <int>[4, 1, 4, 2, 1, 1398307273, 1, 2975153423, 4, 3, 4, 1];
  List<int> _pfN1 = <int>[
    4, 2, 4, 2, 2, 26, 0, 266165801, 3, 2029803301, 2, 14, 4, 2, 4, 3
  ];
  List<int> _pfN2 = <int>[
    4, 0, 4, 0, 4, 3, 3, 2173379604, 3, 2542186590, 2, 5, 1, 2040897497, 4, 2
  ];

  Future<List<EStream>> run() async {
    final isTv = _buildQuery();
    if (isTv == null) return const <EStream>[];
    return _resolveStreams(isTv);
  }

  // ---- query ----

  bool? _buildQuery() {
    var mediaType = eLower(eTrim(query.mediaType));
    if (mediaType == 'series' || mediaType == 'show' || mediaType == 'other') {
      mediaType = 'tv';
    }
    if (!RegExp(r'^\d+$').hasMatch(query.tmdbId)) return null;
    if (mediaType != 'movie' && mediaType != 'tv') return null;
    final isTv = mediaType == 'tv';
    if (isTv && (query.season <= 0 || query.episode <= 0)) return null;
    return isTv;
  }

  // ---- config ----

  Future<void> _loadConfig() async {
    final response = await eHttp(_configUrl, headers: <String, String>{
      'User-Agent': _userAgent,
      'Accept': 'application/json',
    });
    if (response.isEmpty) return;
    final status = eInt(response['status']);
    if (status < 200 || status >= 300) return;
    final data = _decodeJson(eHttpBody(response));
    final map = eMap(data);
    if (map.isEmpty) return;
    for (final key in map.keys) {
      final normalized =
          key.toLowerCase().replaceAll(RegExp(r'[^a-z0-9]+'), '');
      if (normalized.contains('vivarium')) {
        _applyConfig(map[key]);
        return;
      }
    }
  }

  void _applyConfig(Object? raw) {
    if (raw is! Map) return;
    final entry = eMap(raw);

    final base = _pickBaseUrl(entry['base_url']);
    if (base != null) _base = base;
    if (_isToken(entry['secret'])) _secret = es(entry['secret']);
    if (_isToken(entry['cv'])) _clientVersion = es(entry['cv']);
    if (_isToken(entry['hmac_key'])) {
      var keyBytes = eUtf8Bytes(es(entry['hmac_key']));
      if (keyBytes.length > 64) keyBytes = _sha256Digest(keyBytes);
      _hmacKeyBytes = keyBytes;
      _innerPad = _buildPad(0x36);
      _outerPad = _buildPad(0x5c);
    }
    if (_isNumber(entry['pow_xor'])) _powXor = eInt(entry['pow_xor']);
    if (_isNumber(entry['pow_rot']) &&
        eDouble(entry['pow_rot']) > 0 &&
        eDouble(entry['pow_rot']) < 32) {
      _powRot = eInt(entry['pow_rot']);
    }
    if (_isNumber(entry['pow_mul'])) _powMul = eInt(entry['pow_mul']);
    final order = entry['pow_order'];
    if (order is String && RegExp(r'^[012]{3}$').hasMatch(order)) {
      _powOrder = order;
    }
    if (_isNumberList(entry['pf_t'], 4)) _pfT = _intList(entry['pf_t']);
    if (_isNumberList(entry['pf_y'], 0)) _pfY = _intList(entry['pf_y']);
    if (_isNumberList(entry['pf_n1'], 0)) _pfN1 = _intList(entry['pf_n1']);
    if (_isNumberList(entry['pf_n2'], 0)) _pfN2 = _intList(entry['pf_n2']);
  }

  static bool _isToken(Object? value) => value is String && value.isNotEmpty;

  static bool _isNumber(Object? value) => value is num && value.isFinite;

  static bool _isNumberList(Object? value, int length) {
    if (value is! List || value.isEmpty) return false;
    if (length > 0 ? value.length != length : value.length.isOdd) return false;
    for (final item in value) {
      if (!_isNumber(item)) return false;
    }
    return true;
  }

  static List<int> _intList(Object? value) =>
      <int>[for (final item in eList(value)) eInt(item)];

  static String? _pickBaseUrl(Object? value) {
    if (value is! String ||
        !RegExp(r'^https?://[^/\s]+', caseSensitive: false).hasMatch(value)) {
      return null;
    }
    return value.replaceAll(RegExp(r'/+$'), '');
  }

  // ---- sha256 / hmac ----

  static const List<int> _k256 = <int>[
    0x428a2f98, 0x71374491, 0xb5c0fbcf, 0xe9b5dba5, 0x3956c25b, 0x59f111f1,
    0x923f82a4, 0xab1c5ed5, 0xd807aa98, 0x12835b01, 0x243185be, 0x550c7dc3,
    0x72be5d74, 0x80deb1fe, 0x9bdc06a7, 0xc19bf174, 0xe49b69c1, 0xefbe4786,
    0x0fc19dc6, 0x240ca1cc, 0x2de92c6f, 0x4a7484aa, 0x5cb0a9dc, 0x76f988da,
    0x983e5152, 0xa831c66d, 0xb00327c8, 0xbf597fc7, 0xc6e00bf3, 0xd5a79147,
    0x06ca6351, 0x14292967, 0x27b70a85, 0x2e1b2138, 0x4d2c6dfc, 0x53380d13,
    0x650a7354, 0x766a0abb, 0x81c2c92e, 0x92722c85, 0xa2bfe8a1, 0xa81a664b,
    0xc24b8b70, 0xc76c51a3, 0xd192e819, 0xd6990624, 0xf40e3585, 0x106aa070,
    0x19a4c116, 0x1e376c08, 0x2748774c, 0x34b0bcb5, 0x391c0cb3, 0x4ed8aa4a,
    0x5b9cca4f, 0x682e6ff3, 0x748f82ee, 0x78a5636f, 0x84c87814, 0x8cc70208,
    0x90befffa, 0xa4506ceb, 0xbef9a3f7, 0xc67178f2,
  ];

  static int _rotr32(int x, int n) =>
      ((x & 0xffffffff) >> n) | ((x << (32 - n)) & 0xffffffff);

  static List<int> _sha256Digest(List<int> input) {
    final state = <int>[
      0x6a09e667, 0xbb67ae85, 0x3c6ef372, 0xa54ff53a,
      0x510e527f, 0x9b05688c, 0x1f83d9ab, 0x5be0cd19,
    ];
    final byteLength = input.length;
    final bitLengthHigh = byteLength ~/ 0x20000000;
    final bitLengthLow = (byteLength << 3) & 0xffffffff;
    final padded = List<int>.from(input)..add(0x80);
    while (padded.length % 64 != 56) {
      padded.add(0);
    }
    padded.addAll(<int>[
      (bitLengthHigh >> 24) & 255,
      (bitLengthHigh >> 16) & 255,
      (bitLengthHigh >> 8) & 255,
      bitLengthHigh & 255,
      (bitLengthLow >> 24) & 255,
      (bitLengthLow >> 16) & 255,
      (bitLengthLow >> 8) & 255,
      bitLengthLow & 255,
    ]);

    final schedule = List<int>.filled(64, 0);
    for (var offset = 0; offset < padded.length; offset += 64) {
      for (var round = 0; round < 16; round++) {
        final base = offset + round * 4;
        schedule[round] = ((padded[base] << 24) |
                (padded[base + 1] << 16) |
                (padded[base + 2] << 8) |
                padded[base + 3]) &
            0xffffffff;
      }
      for (var round = 16; round < 64; round++) {
        final early = schedule[round - 15];
        final late = schedule[round - 2];
        final sigma0 =
            _rotr32(early, 7) ^ _rotr32(early, 18) ^ (early >> 3);
        final sigma1 = _rotr32(late, 17) ^ _rotr32(late, 19) ^ (late >> 10);
        schedule[round] =
            (schedule[round - 16] + sigma0 + schedule[round - 7] + sigma1) &
                0xffffffff;
      }

      var a = state[0], b = state[1], c = state[2], d = state[3];
      var e = state[4], f = state[5], g = state[6], h = state[7];
      for (var round = 0; round < 64; round++) {
        final bigSigma1 =
            _rotr32(e, 6) ^ _rotr32(e, 11) ^ _rotr32(e, 25);
        final choice = (e & f) ^ ((~e & 0xffffffff) & g);
        final temp1 =
            (h + bigSigma1 + choice + _k256[round] + schedule[round]) &
                0xffffffff;
        final bigSigma0 =
            _rotr32(a, 2) ^ _rotr32(a, 13) ^ _rotr32(a, 22);
        final majority = (a & b) ^ (a & c) ^ (b & c);
        final temp2 = (bigSigma0 + majority) & 0xffffffff;
        h = g;
        g = f;
        f = e;
        e = (d + temp1) & 0xffffffff;
        d = c;
        c = b;
        b = a;
        a = (temp1 + temp2) & 0xffffffff;
      }
      state[0] = (state[0] + a) & 0xffffffff;
      state[1] = (state[1] + b) & 0xffffffff;
      state[2] = (state[2] + c) & 0xffffffff;
      state[3] = (state[3] + d) & 0xffffffff;
      state[4] = (state[4] + e) & 0xffffffff;
      state[5] = (state[5] + f) & 0xffffffff;
      state[6] = (state[6] + g) & 0xffffffff;
      state[7] = (state[7] + h) & 0xffffffff;
    }

    final digest = <int>[];
    for (var i = 0; i < 8; i++) {
      digest.addAll(<int>[
        (state[i] >> 24) & 255,
        (state[i] >> 16) & 255,
        (state[i] >> 8) & 255,
        state[i] & 255,
      ]);
    }
    return digest;
  }

  List<int> _buildPad(int mask) {
    final pad = <int>[];
    for (var i = 0; i < 64; i++) {
      final keyByte = i < _hmacKeyBytes.length ? _hmacKeyBytes[i] : 0;
      pad.add(keyByte ^ mask);
    }
    return pad;
  }

  String _hmacSha256Hex(List<int> messageBytes) {
    final inner = _sha256Digest(<int>[..._innerPad, ...messageBytes]);
    final mac = _sha256Digest(<int>[..._outerPad, ...inner]);
    final buffer = StringBuffer();
    for (final byte in mac) {
      buffer.write(byte.toRadixString(16).padLeft(2, '0'));
    }
    return buffer.toString();
  }

  String _signRequest(
      String method, String pathAndQuery, String timestamp, String nonce) {
    final message = '${method.toUpperCase()}\n$pathAndQuery\n$timestamp'
        '${nonce.isNotEmpty ? '\n$nonce' : ''}\n$_secret';
    return _hmacSha256Hex(eUtf8Bytes(message));
  }

  // ---- proof of work ----

  String? _buildPowHeader(String nonce, bool force) {
    if (nonce.isEmpty ||
        (!force && !_powOnEs) ||
        _powBits <= 0 ||
        _powBits > _powMaxBits) {
      return null;
    }
    final x = _solvePow(nonce, _powBits);
    if (x < 0) return null;
    final p = _computeProof(x, nonce);
    return p != 0 ? '$x,$p' : '$x';
  }

  int _solvePow(String nonce, int bits) {
    final tag = <int>[];
    var message = <int>[];
    var counterAt = 0;
    final nonceBytes = eUtf8Bytes(nonce);
    for (var i = 0; i < 16; i += 2) {
      tag.add(int.tryParse(eSubstr(_secret, i, 2), radix: 16) ?? 0);
    }
    for (var i = 0; i < _powOrder.length; i++) {
      final piece = _powOrder[i];
      if (piece == '0') {
        message.addAll(tag);
      } else if (piece == '1') {
        message.addAll(nonceBytes);
      } else {
        counterAt = message.length;
        message.addAll(<int>[0, 0, 0, 0]);
      }
    }
    final shift = 32 - bits;
    for (var n = 0; n < _powMaxTries; n++) {
      final t = (n ^ _powXor) & 0xffffffff;
      final rotated =
          ((t << _powRot) | (t >> (32 - _powRot))) & 0xffffffff;
      final v = (rotated * (_powMul & 0xffffffff)) & 0xffffffff;
      message[counterAt] = (v >> 24) & 255;
      message[counterAt + 1] = (v >> 16) & 255;
      message[counterAt + 2] = (v >> 8) & 255;
      message[counterAt + 3] = v & 255;
      final d = _sha256Digest(message);
      final head =
          ((d[0] << 24) | (d[1] << 16) | (d[2] << 8) | d[3]) & 0xffffffff;
      if ((head >> shift) == 0) return n;
    }
    return -1;
  }

  int _mixProof(List<int> program, int x) {
    var acc = x & 0xffffffff;
    for (var i = 0; i < program.length; i += 2) {
      final op = program[i];
      final value = program[i + 1];
      if (op == 0) {
        acc = (acc ^ value) & 0xffffffff;
      } else if (op == 1) {
        acc = (acc * (value & 0xffffffff)) & 0xffffffff;
      } else if (op == 2) {
        acc = ((acc << value) | (acc >> (32 - value))) & 0xffffffff;
      } else if (op == 3) {
        acc = (acc + value) & 0xffffffff;
      } else {
        acc = (acc ^ (value < _pfT.length ? _pfT[value] : 0)) & 0xffffffff;
      }
    }
    return acc;
  }

  int _computeProof(int x, String nonce) {
    if (x < 0) {
      return (_mixProof(_pfN1, x) ^ _mixProof(_pfN2, x)) & 0xffffffff;
    }
    final mixed = _mixProof(_pfY, x & 0xffffffff);
    final h = _sha256Digest(eUtf8Bytes('$mixed$nonce'));
    return ((h[0] << 24) | (h[1] << 16) | (h[2] << 8) | h[3]) & 0xffffffff;
  }

  // ---- signed requests ----

  Map<String, String> _defaultHeaders() => <String, String>{
        'User-Agent': _userAgent,
        'Referer': '$_base/',
        'Accept': '*/*',
      };

  static String _headerOf(Map<String, dynamic> response, String name) {
    final headers = eMap(response['headers']);
    for (final entry in headers.entries) {
      if (eLower(entry.key) != name.toLowerCase()) continue;
      final value = entry.value;
      if (value is List) return value.isEmpty ? '' : es(value.first);
      return es(value);
    }
    return '';
  }

  static int _parseHttpDate(String value) {
    final match = RegExp(
            r'(\d{1,2})\s+([A-Za-z]{3})\s+(\d{4})\s+(\d{2}):(\d{2}):(\d{2})')
        .firstMatch(value);
    if (match == null) return 0;
    const months = <String>[
      'jan', 'feb', 'mar', 'apr', 'may', 'jun',
      'jul', 'aug', 'sep', 'oct', 'nov', 'dec',
    ];
    final month = months.indexOf(eLower(match.group(2))) + 1;
    if (month == 0) return 0;
    return DateTime.utc(
      eInt(match.group(3)),
      month,
      eInt(match.group(1)),
      eInt(match.group(4)),
      eInt(match.group(5)),
      eInt(match.group(6)),
    ).millisecondsSinceEpoch;
  }

  void _syncServerClock(Map<String, dynamic> response) {
    try {
      final dateHeader = _headerOf(response, 'date');
      if (dateHeader.isEmpty) return;
      final serverTime = _parseHttpDate(dateHeader);
      if (serverTime == 0) return;
      _clockOffsetMs = serverTime - DateTime.now().millisecondsSinceEpoch;
    } catch (_) {
      // An unparsable Date header just leaves the clock offset alone.
    }
  }

  Future<Map<String, dynamic>> _getUnsigned(String path) async {
    final response = await eHttp('$_base$path', headers: _defaultHeaders());
    _syncServerClock(response);
    return response;
  }

  Future<Map<String, dynamic>> _getSigned(String path, String nonce,
      [Map<String, String>? extra]) async {
    final timestamp =
        '${((DateTime.now().millisecondsSinceEpoch + _clockOffsetMs) / 1000).floor()}';
    final headers = _defaultHeaders();
    headers['x-ts'] = timestamp;
    headers['x-cv'] = _clientVersion;
    if (nonce.isNotEmpty) headers['x-nonce'] = nonce;
    headers['x-sig'] = _signRequest('GET', path, timestamp, nonce);
    if (extra != null) headers.addAll(extra);
    return eHttp('$_base$path', headers: headers);
  }

  Future<List<dynamic>> _fetchNonces() async {
    final response = await _getUnsigned('/api/n');
    if (response.isEmpty) return const <dynamic>[];
    final bits = _headerOf(response, 'x-b');
    if (bits.isNotEmpty) {
      final parsed = double.tryParse(bits);
      if (parsed != null) _powBits = parsed.toInt();
    }
    _powOnEs = _headerOf(response, 'x-es') == '1';
    final status = eInt(response['status']);
    if (status < 200 || status >= 300) return const <dynamic>[];
    final data = _decodeJson(eHttpBody(response));
    return data is List ? data : const <dynamic>[];
  }

  Future<String> _fetchEventStream(String queryString, String nonce) async {
    final powValue = _buildPowHeader(nonce, false);
    final response = await _getSigned(
        '/api/es?$queryString',
        nonce,
        powValue == null
            ? null
            : <String, String>{'x-pow': powValue});
    final status = eInt(response['status']);
    if (status < 200 || status >= 300) return '';
    return eHttpBody(response);
  }

  Future<List<_Candidate>> _fetchFastProvider(
      String baseQuery, String name, String nonce) async {
    if (nonce.isEmpty) return const <_Candidate>[];
    final powValue = _buildPowHeader(nonce, true);
    if (_powBits > 0 && powValue == null) return const <_Candidate>[];
    final extra = <String, String>{'x-way': 'play'};
    if (powValue != null) extra['x-pow'] = powValue;
    final response = await _getSigned(
        '/api/e?$baseQuery&only=$name', nonce, extra);
    final status = eInt(response['status']);
    if (status < 200 || status >= 300) return const <_Candidate>[];
    final data = _decodeJson(eHttpBody(response));
    final streams = eMap(data)['streams'];
    if (streams is! List) return const <_Candidate>[];
    return _extractCandidates(<_SseEvent>[
      _SseEvent(
        event: 'source',
        data: jsonEncode(<String, dynamic>{
          'provider': name,
          'streams': streams,
        }),
      ),
    ]);
  }

  Future<List<_Candidate>> _fetchBaseCandidates(
      String baseQuery, List<dynamic> nonces, List<String> allowedProviders) {
    final fastNames = _fastProviders
        .where((name) => allowedProviders.contains(name.toLowerCase()))
        .toList();

    Future<List<_Candidate>> fromEventStream() async {
      final text = await _fetchEventStream(baseQuery, _nonceAt(nonces, 0));
      return _extractCandidates(_parseSse(text));
    }

    Future<List<_Candidate>> fromFastPath() async {
      if (fastNames.isEmpty || _powBits > _powMaxBits) {
        return const <_Candidate>[];
      }
      final lists = await eRunAll<List<_Candidate>>(fastNames, (raw) async {
        final name = es(raw);
        final nonce = _nonceAt(nonces, 1 + _fastProviders.indexOf(name));
        return _fetchFastProvider(baseQuery, name, nonce);
      });
      final merged = <_Candidate>[];
      for (final list in lists) {
        if (list != null) merged.addAll(list);
      }
      return merged;
    }

    // IS_TV is false: the event stream and the fast path race, first non-empty
    // list wins.
    return _firstNonEmpty(<Future<List<_Candidate>>>[
      fromEventStream(),
      fromFastPath(),
    ]);
  }

  /// The JS `firstNonEmpty([...])`: whichever leg resolves with a non-empty
  /// list first wins, and an empty list once every leg is empty.
  Future<List<_Candidate>> _firstNonEmpty(
      List<Future<List<_Candidate>>> futures) {
    if (futures.isEmpty) {
      return Future<List<_Candidate>>.value(const <_Candidate>[]);
    }
    Future<List<_Candidate>> branch(int index) {
      return futures[index].then((list) {
        if (list.isNotEmpty) return list;
        final rest = <Future<List<_Candidate>>>[
          for (var i = 0; i < futures.length; i++)
            if (i != index) futures[i],
        ];
        return rest.isEmpty
            ? Future<List<_Candidate>>.value(list)
            : _firstNonEmpty(rest);
      });
    }

    return Future.any(<Future<List<_Candidate>>>[
      for (var i = 0; i < futures.length; i++) branch(i),
    ]);
  }

  static String _nonceAt(List<dynamic> nonces, int index) {
    if (index < 0 || index >= nonces.length) return '';
    return eTruthy(nonces[index]) ? es(nonces[index]) : '';
  }

  // ---- event stream parsing ----

  static List<_SseEvent> _parseSse(String text) {
    final events = <_SseEvent>[];
    for (final block in text.split(RegExp(r'\r?\n\r?\n'))) {
      if (block.isEmpty) continue;
      var event = 'message';
      var data = '';
      for (final line in block.split(RegExp(r'\r?\n'))) {
        final separatorIndex = line.indexOf(':');
        if (separatorIndex <= 0) continue;
        final field = line.substring(0, separatorIndex);
        var value = line.substring(separatorIndex + 1);
        if (value.startsWith(' ')) value = value.substring(1);
        if (field == 'event') {
          event = value;
        } else if (field == 'data') {
          data += (data.isNotEmpty ? '\n' : '') + value;
        }
      }
      events.add(_SseEvent(event: event, data: data));
    }
    return events;
  }

  List<_Candidate> _extractCandidates(List<_SseEvent> events) {
    final candidates = <_Candidate>[];
    for (final sse in events) {
      if (sse.event != 'source') continue;
      final payload = _decodeJson(sse.data);
      if (payload == null) continue;
      final payloadMap = eMap(payload);
      final sources = eList(payloadMap['streams']);
      for (final rawSource in sources) {
        final source = eMap(rawSource);
        final url = source['url'];
        if (!eTruthy(url)) continue;

        final inlineSubs = <ESubtitle>[];
        final subs = source['subs'];
        if (subs is List) {
          for (final rawSub in subs) {
            final sub = eMap(rawSub);
            final subUrl = sub['url'];
            final subLang = sub['lang'];
            if (!eTruthy(subUrl) || !eTruthy(subLang)) continue;
            inlineSubs.add(ESubtitle(
              url: _toAbsoluteUrl(es(subUrl)),
              label: eTruthy(sub['label'])
                  ? es(sub['label'])
                  : _langName(es(subLang)),
              language: es(subLang),
            ));
          }
        }

        final provider = eTruthy(source['provider'])
            ? es(source['provider'])
            : eTruthy(payloadMap['provider'])
                ? es(payloadMap['provider'])
                : '?';
        final rankValue = eDouble(source['rank']);
        candidates.add(_Candidate(
          url: _toAbsoluteUrl(es(url)),
          quality: eTruthy(source['quality'])
              ? es(source['quality'])
              : 'Auto',
          provider: provider,
          rank: rankValue == rankValue.roundToDouble()
              ? rankValue.toInt()
              : rankValue,
          type: eTruthy(source['type']) ? es(source['type']) : 'hls',
          hevc: eTruthy(source['hevc']),
          hdr: eTruthy(source['hdr']),
          optional: eTruthy(source['opt']),
          pinned: eTruthy(source['pin']),
          lang: eTruthy(source['lang']) ? es(source['lang']) : 'en',
          dub: eTruthy(source['dub']),
          inlineSubs: inlineSubs,
        ));
      }
    }
    return candidates;
  }

  String _toAbsoluteUrl(String url) {
    if (RegExp(r'^https?://', caseSensitive: false).hasMatch(url)) return url;
    if (url.startsWith('//')) return 'https:$url';
    if (url.startsWith('/')) return '$_base$url';
    return '$_base/$url';
  }

  static String _langName(String code) =>
      _langNames[code] ?? code.toUpperCase();

  static const Map<String, String> _langNames = <String, String>{
    'en': 'English', 'hi': 'Hindi', 'bn': 'Bengali', 'ta': 'Tamil',
    'te': 'Telugu', 'kn': 'Kannada', 'fr': 'French', 'de': 'German',
    'es': 'Spanish', 'ja': 'Japanese', 'ko': 'Korean', 'zh': 'Chinese',
    'ar': 'Arabic', 'pt': 'Portuguese', 'ru': 'Russian', 'it': 'Italian',
    'tr': 'Turkish', 'pl': 'Polish', 'nl': 'Dutch', 'sv': 'Swedish',
    'fi': 'Finnish', 'da': 'Danish', 'nb': 'Norwegian', 'cs': 'Czech',
    'sk': 'Slovak', 'hu': 'Hungarian', 'ro': 'Romanian', 'bg': 'Bulgarian',
    'hr': 'Croatian', 'el': 'Greek', 'he': 'Hebrew', 'id': 'Indonesian',
    'ms': 'Malay', 'th': 'Thai', 'vi': 'Vietnamese', 'uk': 'Ukrainian',
    'is': 'Icelandic', 'et': 'Estonian', 'lt': 'Lithuanian', 'lv': 'Latvian',
  };

  // ---- ranking and grouping ----

  static int _sign(num value) => value < 0 ? -1 : (value > 0 ? 1 : 0);

  static num _scoreCandidate(_Candidate candidate) {
    num score = eTruthy(candidate.rank) ? candidate.rank : 720;
    if (candidate.optional) score -= 1200;
    if (candidate.hevc) score -= 150;
    if (candidate.hdr) score -= 100;
    if (candidate.pinned) score += 500;
    if (candidate.type != 'hls') score -= 100;
    return score;
  }

  static String _numText(num value) => value == value.roundToDouble()
      ? value.toInt().toString()
      : value.toString();

  static String _resolutionLabel(_Candidate candidate) {
    final match = RegExp(r'(\d{3,4})\s*p', caseSensitive: false)
        .firstMatch(candidate.quality);
    if (match != null) return '${match.group(1)}p';
    return candidate.rank >= 1000 ? '${_numText(candidate.rank)}p' : 'Auto';
  }

  static int _resolutionHeight(_Candidate candidate) {
    final match = RegExp(r'(\d{3,4})').firstMatch(_resolutionLabel(candidate));
    return match != null ? eInt(match.group(1)) : eInt(candidate.rank);
  }

  static List<T> _stableSort<T>(List<T> items, int Function(T a, T b) compare) {
    final indexed = <MapEntry<int, T>>[
      for (var i = 0; i < items.length; i++) MapEntry(i, items[i])
    ];
    indexed.sort((a, b) {
      final byCompare = compare(a.value, b.value);
      return byCompare != 0 ? byCompare : a.key - b.key;
    });
    return [for (final entry in indexed) entry.value];
  }

  EStream _buildStream(_Candidate candidate, String? label,
      List<ESubtitle> subtitles, String? langLabel) {
    final suffix = _firstNonEmptyString(<String?>[
      langLabel,
      label,
      candidate.provider,
    ]);
    return EStream(
      url: candidate.url,
      label: 'Vivarium • $suffix',
      quality: _resolutionLabel(candidate),
      headers: <String, String>{
        'Referer': '$_base/',
        'User-Agent': _userAgent,
      },
      subtitles: subtitles,
    );
  }

  static String _firstNonEmptyString(List<String?> values) {
    for (final value in values) {
      if (value != null && value.isNotEmpty) return value;
    }
    return '';
  }

  bool _pushGroup(
      List<EStream> streams,
      Set<String> seenUrls,
      List<_Candidate> candidates,
      List<ESubtitle> subtitles,
      String? langLabel) {
    final fresh = <_Candidate>[];
    for (final candidate in candidates) {
      if (!seenUrls.add(candidate.url)) continue;
      fresh.add(candidate);
    }
    if (fresh.isEmpty) return false;

    var best = fresh[0];
    for (var j = 1; j < fresh.length; j++) {
      if (_scoreCandidate(fresh[j]) > _scoreCandidate(best)) best = fresh[j];
    }

    final sorted = _stableSort(fresh, (a, b) {
      final byHeight = _resolutionHeight(b) - _resolutionHeight(a);
      if (byHeight != 0) return byHeight;
      return _sign(_scoreCandidate(b) - _scoreCandidate(a));
    });
    for (final candidate in sorted) {
      streams.add(_buildStream(
        candidate,
        identical(candidate, best) ? 'Auto' : null,
        subtitles,
        langLabel,
      ));
    }
    return true;
  }

  // ---- main flow ----

  Future<List<EStream>> _resolveStreams(bool isTv) async {
    final allowedProviders = _enabledProviders;
    final allowedLangs = _enabledLanguages;
    if (allowedProviders.isEmpty && allowedLangs.isEmpty) {
      return const <EStream>[];
    }

    final baseQuery = 'id=${Uri.encodeComponent(query.tmdbId)}'
        '&type=${isTv ? 'tv' : 'movie'}'
        '${isTv ? '&s=${query.season}&e=${query.episode}' : ''}';

    await _loadConfig();
    final nonces = await _fetchNonces();
    var nonceIndex = 1 + _fastProviders.length;

    final allBaseCandidates =
        await _fetchBaseCandidates(baseQuery, nonces, allowedProviders);
    if (allBaseCandidates.isEmpty) return const <EStream>[];

    final streams = <EStream>[];
    final seenUrls = <String>{};

    var englishSubs = <ESubtitle>[];
    if (allowedProviders.isNotEmpty) {
      var engCandidates = allBaseCandidates
          .where((c) =>
              !c.dub && allowedProviders.contains(c.provider.toLowerCase()))
          .toList();
      if (engCandidates.isNotEmpty) {
        engCandidates = _stableSort(engCandidates,
            (a, b) => _sign(_scoreCandidate(b) - _scoreCandidate(a)));
        englishSubs = engCandidates.first.inlineSubs;
        _pushGroup(streams, seenUrls, engCandidates, englishSubs, null);
      }
    }

    if (allowedLangs.isEmpty) return streams;

    final coveredDubLangs = <String>[];
    final dubGroups = <String, List<_Candidate>>{};
    final baseDubLangs = <String>[];
    for (final candidate in allBaseCandidates) {
      if (!candidate.dub || !allowedLangs.contains(candidate.lang)) continue;
      if (!dubGroups.containsKey(candidate.lang)) {
        dubGroups[candidate.lang] = <_Candidate>[];
        baseDubLangs.add(candidate.lang);
      }
      dubGroups[candidate.lang]!.add(candidate);
    }
    for (final lang in baseDubLangs) {
      if (_pushGroup(
          streams, seenUrls, dubGroups[lang]!, englishSubs, _langName(lang))) {
        coveredDubLangs.add(lang);
      }
    }

    final missingDubLangs = allowedLangs
        .where((code) => !coveredDubLangs.contains(code))
        .toList();
    if (missingDubLangs.isEmpty) return streams;

    final dubEventTexts = await eRunAll<String>(missingDubLangs, (raw) async {
      final code = es(raw);
      final nonce = _nonceAt(nonces, nonceIndex++);
      return _fetchEventStream(
          '$baseQuery&dubs=1&al=${Uri.encodeComponent(code)}', nonce);
    });
    for (var d = 0; d < missingDubLangs.length; d++) {
      final dubLang = missingDubLangs[d];
      final text =
          d < dubEventTexts.length ? (dubEventTexts[d] ?? '') : '';
      final dubCandidates = _extractCandidates(_parseSse(text))
          .where((candidate) => candidate.dub && candidate.lang == dubLang)
          .toList();
      _pushGroup(streams, seenUrls, dubCandidates, englishSubs,
          _langName(dubLang));
    }
    return streams;
  }

  static dynamic _decodeJson(String text) {
    try {
      return jsonDecode(text);
    } catch (_) {
      return null;
    }
  }
}

// ---- small models ----

class _SseEvent {
  const _SseEvent({required this.event, required this.data});

  final String event;
  final String data;
}

class _Candidate {
  const _Candidate({
    required this.url,
    required this.quality,
    required this.provider,
    required this.rank,
    required this.type,
    required this.hevc,
    required this.hdr,
    required this.optional,
    required this.pinned,
    required this.lang,
    required this.dub,
    required this.inlineSubs,
  });

  final String url;
  final String quality;
  final String provider;
  final num rank;
  final String type;
  final bool hevc;
  final bool hdr;
  final bool optional;
  final bool pinned;
  final String lang;
  final bool dub;
  final List<ESubtitle> inlineSubs;
}
