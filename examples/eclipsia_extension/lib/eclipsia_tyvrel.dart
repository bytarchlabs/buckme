// Nxsha, ported from the Eclipsia CloudStream source `tyvrel.js`.
//
// The site's API is encrypted: each request carries an AES-CBC payload (a
// PBKDF-ish MD5 key/iv derivation and a table-driven AES variant) and each
// reply carries a `_hash` token that decrypts back to JSON. When the baked-in
// passphrase stops working the provider scans the site's Next.js chunks for a
// new 64-hex key. Servers are listed per title, every source is probed for
// playability and the survivors are named by quality and audio tracks.

import 'dart:convert';
import 'dart:math' as math;

import 'eclipsia_framework.dart';

class TyvrelSource extends ESiteSource {
  @override
  String get id => 'tyvrel';

  @override
  String get name => 'Tyvrel.';

  @override
  String get siteUrl => 'https://nxsha.space';

  @override
  Future<List<EStream>> streams(EQuery query) =>
      guard(() => _TyvrelRun(query.mediaType).run(query));
}

// ---- shared constants ----

const String _nxshaBase = 'https://nxsha.space';
const String _nxshaUserAgent = 'Mozilla/5.0 (Windows NT 10.0; Win64; x64) '
    'AppleWebKit/537.36 (KHTML, like Gecko) Chrome/157.0.0.0 Safari/537.36';
const String _nxshaPassphrase =
    '38c8cd65d781936f4b9fe1fd985234fd7335699855051abf76ea3493bcfc0120';
const String _base64Alphabet =
    'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/';
const Map<String, String> _nxshaHeaders = <String, String>{
  'User-Agent': _nxshaUserAgent,
  'Referer': '$_nxshaBase/',
  'Accept-Language': 'en-US,en;q=0.9',
};
const List<String> _languages = <String>[
  'english', 'hindi', 'tamil', 'telugu', 'malayalam', 'kannada', 'bengali',
  'bangla', 'punjabi', 'marathi', 'gujarati', 'urdu', 'korean', 'japanese',
  'chinese', 'spanish', 'french', 'german', 'russian', 'arabic', 'turkish',
  'thai', 'indonesian', 'portuguese', 'italian',
];
const List<_Server> _servers = <_Server>[
  _Server('nitro', 'Nitro'),
  _Server('streamflix', 'StremFx'),
  _Server('castle', 'CastVid'),
  _Server('rive-citadel', 'Citadel'),
];

class _Server {
  const _Server(this.id, this.label);

  final String id;
  final String label;
}

class _Entry {
  const _Entry(this.server, this.source);

  final Map<String, dynamic> server;
  final Map<String, dynamic> source;
}

class _Candidate {
  const _Candidate({
    required this.name,
    required this.url,
    required this.quality,
    required this.headers,
    required this.server,
  });

  final String name;
  final String url;
  final String quality;
  final Map<String, String> headers;
  final String server;
}

class _NitroBest {
  const _NitroBest(this.stream, this.rank);

  final _Candidate stream;
  final int rank;
}

class _KeyIv {
  const _KeyIv(this.key, this.iv);

  final List<int> key;
  final List<int> iv;
}

// ---- the run ----

class _TyvrelRun {
  _TyvrelRun(String mediaType) : _mediaType = _normalizeType(mediaType);

  final String _mediaType;
  final math.Random _random = math.Random();
  String _passphrase = _nxshaPassphrase;
  Future<bool>? _refreshing;
  bool _lastRefresh = false;

  static String _normalizeType(String mediaType) {
    final type = mediaType.trim().toLowerCase();
    if (type == 'series' || type == 'show' || type == 'other') return 'tv';
    return type;
  }

  Future<List<EStream>> run(EQuery request) async {
    final query = _buildQuery(request);
    if (query == null) return const <EStream>[];
    return _gather(query);
  }

  Map<String, dynamic>? _buildQuery(EQuery request) {
    final text = request.tmdbId;
    if (!RegExp(r'^\d+$').hasMatch(text)) return null;
    if (_mediaType != 'movie' && _mediaType != 'tv') return null;
    if (_mediaType != 'tv') {
      return <String, dynamic>{
        'tmdbId': text,
        'imdb_id': '',
        'type': 'movie',
        'season': 0,
        'episode': 0,
      };
    }
    return <String, dynamic>{
      'tmdbId': text,
      'imdb_id': '',
      'type': 'tv',
      'season': request.season,
      'episode': _normalizeEpisode(request.episode),
    };
  }

  static int _normalizeEpisode(int value) => value >= 800
      ? (value % 100) + 1 + ((value ~/ 100) - 8) * 2
      : value;

  // ---- network ----

  Future<String> _fetchText(String url) async {
    final response = await eHttp(url, headers: _nxshaHeaders);
    if (response.isEmpty) return '';
    final status = eInt(response['status']);
    return status >= 200 && status < 300 ? eHttpBody(response) : '';
  }

  Future<dynamic> _fetchJson(String url) async {
    final response = await eHttp(url, headers: _nxshaHeaders);
    if (response.isEmpty) return null;
    final status = eInt(response['status']);
    if (status < 200 || status >= 300) return null;
    final body = eHttpBody(response);
    if (body.trim().isEmpty) return null;
    try {
      return jsonDecode(body);
    } catch (_) {
      return null;
    }
  }

  static String _headerOf(Map<String, dynamic> response, String name) {
    final headers = response['headers'];
    final wanted = name.toLowerCase();
    if (headers is Map) {
      for (final entry in headers.entries) {
        if (es(entry.key).toLowerCase() == wanted) return es(entry.value);
      }
    }
    return '';
  }

  // ---- payload crypto ----

  String _reqSalt() {
    const alphabet = '0123456789abcdefghijklmnopqrstuvwxyz';
    final buffer = StringBuffer();
    for (var i = 0; i < 8; i++) {
      buffer.write(alphabet[_random.nextInt(alphabet.length)]);
    }
    return buffer.toString();
  }

  String _encryptPayload(Map<String, dynamic> payload) {
    final stamped = <String, dynamic>{
      ...payload,
      '_req_ts': DateTime.now().millisecondsSinceEpoch,
      '_req_salt': _reqSalt(),
    };
    return _toBase64Url(
        _cipher.aesEncrypt(jsonEncode(stamped), _passphrase));
  }

  Map<String, dynamic>? _tryDecrypt(String token) {
    try {
      final parsed =
          jsonDecode(_cipher.aesDecrypt(_fromBase64Url(token), _passphrase));
      if (parsed is Map) return eMap(parsed);
      return null;
    } catch (_) {
      return null;
    }
  }

  Future<Map<String, dynamic>> _decryptPayload(String token) async {
    var result = _tryDecrypt(token);
    if (result != null || token.isEmpty) {
      return result ?? <String, dynamic>{};
    }
    final refreshed = await _refreshPassphrase(token);
    if (refreshed) result = _tryDecrypt(token);
    return result ?? <String, dynamic>{};
  }

  Future<bool> _refreshPassphrase(String sample) {
    final running = _refreshing;
    if (running != null) return running;
    if (_lastRefresh) return Future<bool>.value(false);
    _lastRefresh = true;
    final future = _findPassphrase(sample).then((found) {
      _refreshing = null;
      return found;
    }, onError: (Object _) {
      _refreshing = null;
      return false;
    });
    _refreshing = future;
    return future;
  }

  Future<Map<String, dynamic>?> _callApi(
      String endpoint, Map<String, dynamic> payload) async {
    final response =
        await _fetchJson('$_nxshaBase/api/$endpoint?q=${_encryptPayload(payload)}');
    if (response == null) return null;
    return _decryptPayload(es(eMap(response)['_hash']));
  }

  // ---- passphrase discovery ----

  static List<String> _allMatches(String text, RegExp pattern) {
    final out = <String>[];
    for (final match in pattern.allMatches(text)) {
      out.add(match.groupCount >= 1 ? (match.group(1) ?? '') : '');
    }
    return out;
  }

  Future<List<String>> _scanChunks(
      List<String> paths, List<String> seen, List<String> candidates) async {
    final todo = <String>[
      for (final path in paths)
        if (!seen.contains(path)) path,
    ].take(16).toList();
    seen.addAll(todo);
    final bodies = await eRunAll<String>(
        todo, (raw) async => _fetchText('$_nxshaBase/_next/${es(raw)}'));
    final next = <String>[];
    for (final rawBody in bodies) {
      final body = rawBody ?? '';
      for (final key in _allMatches(body, RegExp(r'"([0-9a-f]{64})"'))) {
        if (!candidates.contains(key)) candidates.add(key);
      }
      next.addAll(_allMatches(
          body, RegExp(r'"(static/chunks/[A-Za-z0-9_.-]+\.js)"')));
    }
    return next;
  }

  Future<bool> _findPassphrase(String sample) async {
    final seen = <String>[];
    final candidates = <String>[];
    final page = await _fetchText('$_nxshaBase/embed/movie/27205');
    final more = await _scanChunks(
        _allMatches(
            page, RegExp(r'/_next/(static/chunks/[A-Za-z0-9_.-]+\.js)')),
        seen,
        candidates);
    if (candidates.isEmpty) {
      await _scanChunks(more, seen, candidates);
    }
    final previous = _passphrase;
    for (final candidate in candidates) {
      if (candidate == previous) continue;
      _passphrase = candidate;
      if (_tryDecrypt(sample) != null) return true;
    }
    _passphrase = previous;
    return false;
  }

  // ---- servers and sources ----

  static String? _labelOf(String id) {
    for (final server in _servers) {
      if (server.id == id) return server.label;
    }
    return null;
  }

  Future<List<_Entry>?> _sourcesOf(
      Map<String, dynamic> server, Map<String, dynamic> query) async {
    final payload = <String, dynamic>{
      'ex_lang': true,
      'provider': server['scraper'],
      ...query,
    };
    final result = await _callApi('sources', payload);
    if (result == null) return null;
    final rawSources = result['sources'];
    final sources = rawSources is List ? rawSources : const <dynamic>[];
    return <_Entry>[
      for (final source in sources) _Entry(server, eMap(source)),
    ];
  }

  Future<List<_Entry>> _collect(Map<String, dynamic> query) async {
    final result = await _callApi('servers', query);
    final servers = <Map<String, dynamic>>[];
    final listed = result == null ? null : result['servers'];
    if (listed is List) {
      for (final raw in listed) {
        final server = eMap(raw);
        if (server.isEmpty) continue;
        if (_labelOf(es(server['scraper'])) == null) continue;
        servers.add(server);
      }
    }
    // The original's `dead` short-circuit only gates the TV engine branch;
    // on the phone build every server is queried, so it has no effect.
    final lists = await eRunAll<List<_Entry>>(
        servers, (raw) async => _sourcesOf(eMap(raw), query));
    final entries = <_Entry>[];
    for (final list in lists) {
      if (list != null) entries.addAll(list);
    }
    return entries;
  }

  // ---- candidates ----

  static String _capitalize(String word) =>
      word.isEmpty ? '' : word[0].toUpperCase() + word.substring(1);

  static List<String> _audioTracks(String label) => <String>[
        for (final language in _languages)
          if (RegExp(r'\b' + language + r'\b', caseSensitive: false)
              .hasMatch(label))
            language,
      ];

  static bool _isNoiseWord(String word) =>
      _languages.contains(word.toLowerCase()) ||
      RegExp(
              r'^(nitro|multi|dual|audio|org|original|dubbed|subbed|subs?|hin|eng|'
              r'web-?dl|web-?rip|blu-?ray|brrip|hdrip|hdtv|dvdrip|hdcam|cam|hq|hd|uhd)$',
              caseSensitive: false)
          .hasMatch(word);

  static bool _isQualityOnly(String token) => RegExp(
          r'^(?:\d{3,4}p?|4k|auto|[,\s])+$',
          caseSensitive: false)
      .hasMatch(token);

  static bool _isAudioOnly(String token) => token
      .split(RegExp(r'[\s,&+/]+'))
      .where((part) => part.isNotEmpty)
      .every(_isNoiseWord);

  static String _nitroTag(String label) {
    final tokens = label
        .replaceFirst(RegExp(r'^\[[^\]]+\]\s*-?\s*'), '')
        .split(RegExp(r'[|:]'))
        .map((token) => token.trim())
        .where((token) => token.isNotEmpty);
    for (final token in tokens) {
      if (_isQualityOnly(token) || _isAudioOnly(token)) continue;
      final lower = token.toLowerCase();
      if (lower == 'hevc') return 'HEVC';
      if (lower == 'atmos') return 'Atmos';
      return token;
    }
    return '';
  }

  static String? _qualityOf(String text) {
    if (RegExp(r'2160|4k', caseSensitive: false).hasMatch(text)) return '2160p';
    if (RegExp(r'1080').hasMatch(text)) return '1080p';
    if (RegExp(r'720').hasMatch(text)) return '720p';
    if (RegExp(r'\b(480|360|240)p?\b', caseSensitive: false).hasMatch(text)) {
      return null;
    }
    return 'Auto';
  }

  static String _streamName(
      String? serverLabel, String tag, List<String> languages) {
    final suffix = languages.map(_capitalize).join(' \u2022 ');
    final parts = <String>[
      'Nxsha',
      serverLabel ?? '',
      tag.isNotEmpty ? tag : suffix,
    ];
    return parts.where((part) => part.isNotEmpty).join(' \u2022 ');
  }

  static bool _isHindi(Map<String, dynamic> source) =>
      RegExp(r'hindi', caseSensitive: false).hasMatch(es(source['label']));

  static bool _isUsable(Map<String, dynamic> source) =>
      eTruthy(source['url']) &&
      !RegExp(r'embed', caseSensitive: false).hasMatch(es(source['type'])) &&
      !RegExp(r'\bsub\b', caseSensitive: false).hasMatch(es(source['label']));

  static List<_Entry> _dedupe(List<_Entry> entries) {
    final paths = <String>[];
    final kept = <_Entry>[];
    for (final entry in entries) {
      if (!_isUsable(entry.source)) continue;
      final path = es(entry.source['url']).split('?')[0];
      final index = paths.indexOf(path);
      if (index == -1) {
        paths.add(path);
        kept.add(entry);
      } else if (!_isHindi(kept[index].source) && _isHindi(entry.source)) {
        kept[index] = entry;
      }
    }
    return kept;
  }

  List<_Candidate> _buildCandidates(List<_Entry> entries) {
    final regular = <_Candidate>[];
    final nitroKeys = <String>[];
    final nitroBest = <_NitroBest>[];
    final counts = <String, int>{};

    _Candidate make(String name, Map<String, dynamic> source, String quality,
            String id) =>
        _Candidate(
          name: name,
          url: es(source['url']),
          quality: quality,
          headers: _nxshaHeaders,
          server: id,
        );

    for (final entry in entries) {
      final server = entry.server;
      final source = entry.source;
      final label = eTruthy(source['label'])
          ? es(source['label'])
          : es(source['quality']);
      if (RegExp(r'hguide', caseSensitive: false).hasMatch(
          '$label ${es(source['provider'])} ${es(source['url'])}')) {
        continue;
      }
      final quality = _qualityOf('$label ${es(source['quality'])}');
      if (quality == null) continue;

      final id = _labelOf(es(source['provider'])) != null
          ? es(source['provider'])
          : es(server['scraper']);
      final languages = _audioTracks(label);

      if (id != 'nitro') {
        final count = counts[id] ?? 0;
        if (count >= 3) continue;
        counts[id] = count + 1;
        regular.add(make(_streamName(_labelOf(id), '', languages), source,
            quality, id));
        continue;
      }

      final tag = _nitroTag(label);
      final name = _streamName(_labelOf(id), tag, languages);
      final key = tag.isNotEmpty ? tag.toLowerCase() : '~${languages.join('+')}';
      final rank = eInt(quality) * 10 + math.min<int>(languages.length, 9);
      final index = nitroKeys.indexOf(key);
      if (index == -1) {
        nitroKeys.add(key);
        nitroBest.add(_NitroBest(make(name, source, quality, id), rank));
      } else if (rank > nitroBest[index].rank) {
        nitroBest[index] = _NitroBest(make(name, source, quality, id), rank);
      }
    }

    return <_Candidate>[
      ...regular,
      for (final best in nitroBest) best.stream,
    ];
  }

  // ---- probing and selection ----

  Future<String> _probe(_Candidate stream) async {
    final response = await eHttp(stream.url, headers: stream.headers);
    if (response.isEmpty) return 'unknown';
    final status = eInt(response['status']);
    if (status != 200 && status != 206) {
      return <int>[0, 401, 403, 429].contains(status) ? 'unknown' : 'dead';
    }
    if (RegExp(r'html', caseSensitive: false)
        .hasMatch(_headerOf(response, 'content-type'))) {
      return 'dead';
    }
    if (!RegExp(r'\.(m3u8|mpd)', caseSensitive: false)
        .hasMatch(stream.url)) {
      return 'ok';
    }
    final body =
        eHttpBody(response).replaceFirst(RegExp('^\uFEFF'), '').trim();
    final head = body.length > 600 ? body.substring(0, 600) : body;
    return RegExp(r'^<(!doctype|html|head|body)', caseSensitive: false)
            .hasMatch(head)
        ? 'dead'
        : 'ok';
  }

  Future<List<_Candidate>> _selectStreams(List<_Candidate> streams) async {
    final verdicts =
        await eRunAll<String>(streams, (raw) => _probe(raw as _Candidate));
    List<_Candidate> withVerdict(String verdict) => <_Candidate>[
          for (var i = 0; i < streams.length; i++)
            if (verdicts[i] == verdict) streams[i],
        ];
    final playable = withVerdict('ok');
    final uncertain = withVerdict('unknown')
        .take(6 - math.min(playable.length, 2))
        .toList();
    return <_Candidate>[...playable, ...uncertain];
  }

  static List<_Candidate> _singleStremFx(List<_Candidate> streams) {
    var taken = false;
    final out = <_Candidate>[];
    for (final stream in streams) {
      if (stream.server == 'streamflix') {
        if (taken) continue;
        taken = true;
      }
      out.add(stream);
    }
    return out;
  }

  static EStream _toStream(_Candidate candidate, String suffix) => EStream(
        url: candidate.url,
        label: candidate.name + suffix,
        quality: candidate.quality,
        headers: candidate.headers,
      );

  Future<List<EStream>> _gather(Map<String, dynamic> query) async {
    final entries = await _collect(query);
    final candidates = _buildCandidates(_dedupe(entries));
    if (candidates.isEmpty) return const <EStream>[];
    final verified = await _selectStreams(candidates);
    final playable = _singleStremFx(verified);
    if (playable.isNotEmpty) {
      return <EStream>[for (final stream in playable) _toStream(stream, '')];
    }
    return <EStream>[
      for (final stream in _singleStremFx(candidates).take(12))
        _toStream(stream, ' (unverified)'),
    ];
  }
}

// ---- crypto ----

final _NxshaCipher _cipher = _NxshaCipher();

class _NxshaCipher {
  _NxshaCipher() {
    final box = List<int>.filled(256, 0);
    var p = 1;
    var q = 1;
    do {
      p = (p ^ (p << 1) ^ ((p & 0x80) != 0 ? 0x1b : 0)) & 255;
      q ^= q << 1;
      q ^= q << 2;
      q ^= q << 4;
      q &= 255;
      if ((q & 0x80) != 0) q ^= 0x09;
      final x = q ^
          _rotateLeft(q, 1) ^
          _rotateLeft(q, 2) ^
          _rotateLeft(q, 3) ^
          _rotateLeft(q, 4);
      box[p] = (x ^ 0x63) & 255;
    } while (p != 1);
    box[0] = 0x63;
    _sbox = box;
    final inverse = List<int>.filled(256, 0);
    for (var i = 0; i < 256; i++) {
      inverse[box[i]] = i;
    }
    _invSbox = inverse;
  }

  late final List<int> _sbox;
  late final List<int> _invSbox;
  final math.Random _random = math.Random();

  static int _rotateLeft(int x, int n) => ((x << n) | (x >> (8 - n))) & 255;

  static int _gmul(int a, int b) {
    var result = 0;
    var x = a;
    var y = b;
    for (var i = 0; i < 8; i++) {
      if ((y & 1) != 0) result ^= x;
      final hi = x & 0x80;
      x = (x << 1) & 255;
      if (hi != 0) x ^= 0x1b;
      y >>= 1;
    }
    return result;
  }

  List<int> _md5(List<int> input) {
    const shifts = <int>[
      7, 12, 17, 22, 5, 9, 14, 20, 4, 11, 16, 23, 6, 10, 15, 21,
    ];
    final k = List<int>.filled(64, 0);
    for (var i = 0; i < 64; i++) {
      k[i] = (math.sin(i + 1).abs() * 4294967296).floor() & 0xffffffff;
    }

    final bytes = List<int>.from(input);
    final bitLen = input.length * 8;
    bytes.add(0x80);
    while (bytes.length % 64 != 56) {
      bytes.add(0);
    }
    for (var i = 0; i < 8; i++) {
      bytes.add(i < 4 ? (bitLen >> (8 * i)) & 255 : 0);
    }

    var a0 = 0x67452301;
    var b0 = 0xefcdab89;
    var c0 = 0x98badcfe;
    var d0 = 0x10325476;

    for (var offset = 0; offset < bytes.length; offset += 64) {
      final m = List<int>.filled(16, 0);
      for (var i = 0; i < 16; i++) {
        final p = offset + i * 4;
        m[i] = (bytes[p] |
                (bytes[p + 1] << 8) |
                (bytes[p + 2] << 16) |
                (bytes[p + 3] << 24)) &
            0xffffffff;
      }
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
        f = (f + a + k[i] + m[g]) & 0xffffffff;
        a = d;
        d = c;
        c = b;
        final s = shifts[(i >> 4) * 4 + (i % 4)];
        b = (b + (((f << s) | (f >> (32 - s))) & 0xffffffff)) & 0xffffffff;
      }
      a0 = (a0 + a) & 0xffffffff;
      b0 = (b0 + b) & 0xffffffff;
      c0 = (c0 + c) & 0xffffffff;
      d0 = (d0 + d) & 0xffffffff;
    }

    final out = <int>[];
    final words = <int>[a0, b0, c0, d0];
    for (var w = 0; w < 4; w++) {
      for (var i = 0; i < 4; i++) {
        out.add((words[w] >> (8 * i)) & 255);
      }
    }
    return out;
  }

  List<List<int>> _expandKey(List<int> key) {
    final words = <List<int>>[];
    for (var i = 0; i < 8; i++) {
      words.add(key.sublist(i * 4, i * 4 + 4));
    }
    var rcon = 1;
    for (var i = 8; i < 60; i++) {
      var temp = List<int>.from(words[i - 1]);
      if (i % 8 == 0) {
        temp = <int>[
          _sbox[temp[1]] ^ rcon,
          _sbox[temp[2]],
          _sbox[temp[3]],
          _sbox[temp[0]],
        ];
        rcon = _gmul(rcon, 2);
      } else if (i % 8 == 4) {
        temp = <int>[for (final b in temp) _sbox[b]];
      }
      words.add(<int>[
        for (var j = 0; j < 4; j++) words[i - 8][j] ^ temp[j],
      ]);
    }
    final rounds = <List<int>>[];
    for (var r = 0; r < 15; r++) {
      rounds.add(<int>[
        ...words[r * 4],
        ...words[r * 4 + 1],
        ...words[r * 4 + 2],
        ...words[r * 4 + 3],
      ]);
    }
    return rounds;
  }

  static void _addRoundKey(List<int> state, List<int> key) {
    for (var i = 0; i < 16; i++) {
      state[i] ^= key[i];
    }
  }

  List<int> _encryptBlock(List<int> block, List<List<int>> rounds) {
    final s = List<int>.from(block);
    _addRoundKey(s, rounds[0]);
    for (var r = 1; r <= 14; r++) {
      for (var i = 0; i < 16; i++) {
        s[i] = _sbox[s[i]];
      }
      final t = List<int>.from(s);
      for (var c = 0; c < 4; c++) {
        for (var row = 0; row < 4; row++) {
          s[c * 4 + row] = t[((c + row) % 4) * 4 + row];
        }
      }
      if (r < 14) {
        for (var c = 0; c < 4; c++) {
          final a = s.sublist(c * 4, c * 4 + 4);
          s[c * 4] = _gmul(a[0], 2) ^ _gmul(a[1], 3) ^ a[2] ^ a[3];
          s[c * 4 + 1] = a[0] ^ _gmul(a[1], 2) ^ _gmul(a[2], 3) ^ a[3];
          s[c * 4 + 2] = a[0] ^ a[1] ^ _gmul(a[2], 2) ^ _gmul(a[3], 3);
          s[c * 4 + 3] = _gmul(a[0], 3) ^ a[1] ^ a[2] ^ _gmul(a[3], 2);
        }
      }
      _addRoundKey(s, rounds[r]);
    }
    return s;
  }

  List<int> _decryptBlock(List<int> block, List<List<int>> rounds) {
    final s = List<int>.from(block);
    _addRoundKey(s, rounds[14]);
    for (var r = 13; r >= 0; r--) {
      final t = List<int>.from(s);
      for (var c = 0; c < 4; c++) {
        for (var row = 0; row < 4; row++) {
          s[((c + row) % 4) * 4 + row] = t[c * 4 + row];
        }
      }
      for (var i = 0; i < 16; i++) {
        s[i] = _invSbox[s[i]];
      }
      _addRoundKey(s, rounds[r]);
      if (r > 0) {
        for (var c = 0; c < 4; c++) {
          final a = s.sublist(c * 4, c * 4 + 4);
          s[c * 4] =
              _gmul(a[0], 14) ^ _gmul(a[1], 11) ^ _gmul(a[2], 13) ^ _gmul(a[3], 9);
          s[c * 4 + 1] =
              _gmul(a[0], 9) ^ _gmul(a[1], 14) ^ _gmul(a[2], 11) ^ _gmul(a[3], 13);
          s[c * 4 + 2] =
              _gmul(a[0], 13) ^ _gmul(a[1], 9) ^ _gmul(a[2], 14) ^ _gmul(a[3], 11);
          s[c * 4 + 3] =
              _gmul(a[0], 11) ^ _gmul(a[1], 13) ^ _gmul(a[2], 9) ^ _gmul(a[3], 14);
        }
      }
    }
    return s;
  }

  _KeyIv _deriveKeyIv(String secret, List<int> salt) {
    final pass = eUtf8Bytes(secret);
    var block = <int>[];
    var derived = <int>[];
    while (derived.length < 48) {
      block = _md5(<int>[...block, ...pass, ...salt]);
      derived = <int>[...derived, ...block];
    }
    return _KeyIv(derived.sublist(0, 32), derived.sublist(32, 48));
  }

  List<int> _randomBytes(int length) =>
      <int>[for (var i = 0; i < length; i++) _random.nextInt(256)];

  String aesEncrypt(String plaintext, String secret) {
    final salt = _randomBytes(8);
    final derived = _deriveKeyIv(secret, salt);
    final rounds = _expandKey(derived.key);
    final data = List<int>.from(eUtf8Bytes(plaintext));
    final pad = 16 - (data.length % 16);
    for (var i = 0; i < pad; i++) {
      data.add(pad);
    }
    final out = <int>[];
    var prev = derived.iv;
    for (var offset = 0; offset < data.length; offset += 16) {
      final block = <int>[
        for (var j = 0; j < 16; j++) data[offset + j] ^ prev[j],
      ];
      prev = _encryptBlock(block, rounds);
      out.addAll(prev);
    }
    return _bytesToBase64(<int>[...eUtf8Bytes('Salted__'), ...salt, ...out]);
  }

  String aesDecrypt(String base64Text, String secret) {
    final raw = _base64ToBytes(base64Text);
    final salt = _slice(raw, 8, 16);
    final data = _slice(raw, 16);
    final derived = _deriveKeyIv(secret, salt);
    final rounds = _expandKey(derived.key);

    final out = <int>[];
    var prev = derived.iv;
    for (var offset = 0; offset + 16 <= data.length; offset += 16) {
      final block = data.sublist(offset, offset + 16);
      final plain = _decryptBlock(block, rounds);
      for (var i = 0; i < 16; i++) {
        out.add(plain[i] ^ prev[i]);
      }
      prev = block;
    }
    final pad = out.isEmpty ? 0 : out[out.length - 1];
    return eUtf8String(_slice(out, 0, out.length - pad));
  }

  static List<int> _slice(List<int> list, int start, [int? end]) {
    final begin =
        start < 0 ? math.max(list.length + start, 0) : math.min(start, list.length);
    final finish = end == null
        ? list.length
        : (end < 0
            ? math.max(list.length + end, 0)
            : math.min(end, list.length));
    if (finish <= begin) return <int>[];
    return list.sublist(begin, finish);
  }

  static String _bytesToBase64(List<int> bytes) {
    final out = StringBuffer();
    for (var i = 0; i < bytes.length; i += 3) {
      final a = bytes[i];
      final b = i + 1 < bytes.length ? bytes[i + 1] : 0;
      final c = i + 2 < bytes.length ? bytes[i + 2] : 0;
      out.write(_base64Alphabet[a >> 2]);
      out.write(_base64Alphabet[((a & 3) << 4) | (b >> 4)]);
      out.write(
          i + 1 < bytes.length ? _base64Alphabet[((b & 15) << 2) | (c >> 6)] : '=');
      out.write(i + 2 < bytes.length ? _base64Alphabet[c & 63] : '=');
    }
    return out.toString();
  }

  static List<int> _base64ToBytes(String text) {
    final str = text.replaceAll(RegExp(r'[^A-Za-z0-9+/]'), '');
    final out = <int>[];
    var bits = 0;
    var acc = 0;
    for (var i = 0; i < str.length; i++) {
      acc = ((acc << 6) | _base64Alphabet.indexOf(str[i])) & 0xffffffff;
      bits += 6;
      if (bits >= 8) {
        bits -= 8;
        out.add((acc >> bits) & 255);
      }
    }
    return out;
  }
}

String _toBase64Url(String base64Text) => base64Text
    .replaceAll('+', '-')
    .replaceAll('/', '_')
    .replaceAll(RegExp(r'=+$'), '');

String _fromBase64Url(String token) {
  var base64Text = token.replaceAll('-', '+').replaceAll('_', '/');
  while (base64Text.length % 4 != 0) {
    base64Text += '=';
  }
  return base64Text;
}
