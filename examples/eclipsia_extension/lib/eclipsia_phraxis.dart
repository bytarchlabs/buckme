// Play4u, ported from the Eclipsia CloudStream source `phraxis.js`.
//
// Resolves an IMDB id (directly or through TMDB external ids), opens the
// watch/series page, reads the `window.__PA_PLAY__` JSON state, unseals any
// `pa!~` stream urls (XOR seal, optionally a SHA-256 proof-of-work key), and
// keeps the 1080p+ variants with their language labels.

import 'dart:convert';

import 'eclipsia_framework.dart';

class PhraxisSource extends ESiteSource {
  @override
  String get id => 'phraxis';

  @override
  String get name => 'Phraxis.';

  @override
  String get siteUrl => 'https://play4u.org';

  static const String _base = 'https://play4u.org';
  static const String _userAgent =
      'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 '
      '(KHTML, like Gecko) Chrome/157.0.0.0 Safari/537.36';

  @override
  Future<List<EStream>> streams(EQuery query) => guard(() async {
        final mediaType = _mediaType(query.mediaType);
        if (!_validQuery(query, mediaType)) return const <EStream>[];
        final isSeries = mediaType == 'tv';

        final imdbId = await _imdbIdOf(query, isSeries);
        if (imdbId.isEmpty) return const <EStream>[];

        final pageUrl = isSeries
            ? '$_base/series/$imdbId/s-${_pad(query.season)}/ep-${_pad(query.episode)}'
            : '$_base/watch/$imdbId';
        final html = await eFetch(pageUrl, headers: <String, String>{
          'User-Agent': _userAgent,
          'Accept': 'text/html,application/json;q=0.9,*/*;q=0.8',
          'Accept-Language': 'en-US,en;q=0.9',
          'Referer': '$_base/',
        });
        if (html.isEmpty) return const <EStream>[];

        final state = _readState(html);
        if (state != null) _unlockPlay(state);
        if (state == null ||
            !eTruthy(state['ok']) ||
            state['streams'] is! List) {
          return const <EStream>[];
        }

        final pageKey = _readPageXorKey(html);
        final candidates = _collect(eList(state['streams']), pageKey);
        return [for (final candidate in _select(candidates)) _toStream(candidate)];
      });

  static String _mediaType(String raw) {
    var mediaType = raw.toLowerCase().trim();
    if (mediaType == 'series' || mediaType == 'show' || mediaType == 'other') {
      mediaType = 'tv';
    }
    return mediaType;
  }

  static bool _validQuery(EQuery query, String mediaType) {
    if (mediaType != 'movie' && mediaType != 'tv') return false;
    final id = query.tmdbId.trim();
    if (!RegExp(r'^tt\d+$').hasMatch(id) && !RegExp(r'^\d+$').hasMatch(id)) {
      return false;
    }
    if (mediaType == 'tv' && (query.season <= 0 || query.episode <= 0)) {
      return false;
    }
    return true;
  }

  static String _pad(int value) => value.toString().padLeft(2, '0');

  static Future<String> _imdbIdOf(EQuery query, bool isSeries) async {
    final id = query.tmdbId.trim();
    if (RegExp(r'^tt\d+$').hasMatch(id)) return id;
    final data =
        await eTmdb('/${isSeries ? 'tv' : 'movie'}/$id/external_ids');
    return es(data['imdb_id']);
  }

  /// The JSON object assigned to `window.__PA_PLAY__`, brace-matched.
  static Map<String, dynamic>? _readState(String html) {
    final marker = RegExp(r'window\.__PA_PLAY__\s*=\s*\{').firstMatch(html);
    if (marker == null) return null;
    final start = marker.start + marker.group(0)!.length - 1;
    var depth = 0;
    var inString = false;
    var escaped = false;
    for (var i = start; i < html.length; i++) {
      final ch = html[i];
      if (inString) {
        if (escaped) {
          escaped = false;
        } else if (ch == '\\') {
          escaped = true;
        } else if (ch == '"') {
          inString = false;
        }
      } else if (ch == '"') {
        inString = true;
      } else if (ch == '{') {
        depth++;
      } else if (ch == '}') {
        depth--;
        if (depth == 0) {
          final parsed = jsonDecode(html.substring(start, i + 1));
          return parsed is Map ? eMap(parsed) : null;
        }
      }
    }
    return null;
  }

  static String? _readPageXorKey(String html) {
    final found =
        RegExp(r'window\.__PA_SEAL_KEY__\s*=\s*"([^"]+)"').firstMatch(html);
    return found?.group(1);
  }

  static EStream _toStream(_Candidate candidate) => EStream(
        url: candidate.url!,
        label: candidate.label,
        quality: '${candidate.height}p',
        headers: <String, String>{
          'User-Agent': _userAgent,
          'Referer': '$_base/',
          'Origin': _base,
        },
      );

  // ---- candidates ----

  static List<_Candidate> _collect(List<dynamic> streams, String? pageKey) {
    final out = <_Candidate>[];
    var index = 0;
    for (final raw in streams) {
      final stream = eMap(raw);
      if (!eTruthy(raw) || !eTruthy(stream['m3u8_url'])) continue;
      var decoded = _unseal(stream['m3u8_url'], pageKey);
      if (!_looksPlayableUrl(decoded) && eTruthy(pageKey)) {
        decoded = _unseal(stream['m3u8_url'], null);
      }
      out.add(_Candidate(
        order: index,
        height: _heightOf(stream),
        url: _withHlsHint(decoded),
        label: _labelOf(stream),
      ));
      index++;
    }
    return out;
  }

  static List<_Candidate> _select(List<_Candidate> candidates) {
    final seen = <String>{};
    final kept = <_Candidate>[];
    for (final candidate in candidates) {
      if (candidate.height < 1080 || candidate.url == null) continue;
      if (!seen.add('k${candidate.url}')) continue;
      kept.add(candidate);
    }
    kept.sort((a, b) {
      final byHeight = b.height - a.height;
      return byHeight != 0 ? byHeight : a.order - b.order;
    });
    return kept;
  }

  static int _heightOf(Map<String, dynamic> stream) {
    var best = 0;
    for (final raw in eList(stream['qualities'])) {
      final quality = eMap(raw);
      final label = es(quality['label']).isNotEmpty
          ? es(quality['label'])
          : es(quality['slug']);
      final match = RegExp(r'\d{3,4}').firstMatch(label);
      final parsed = eInt(quality['height']);
      final value = parsed != 0
          ? parsed
          : (match == null ? 0 : eInt(match.group(0)));
      if (value > best) best = value;
    }
    return best;
  }

  static String _labelOf(Map<String, dynamic> stream) {
    final names = <String>[];
    for (final raw in eList(stream['languages'])) {
      final name = raw is Map ? es(eMap(raw)['name']) : '';
      if (name.isNotEmpty) names.add(name);
    }
    if (names.length > 2) return 'Play4u \u2022 Multi-Dub';
    if (names.isNotEmpty) return 'Play4u \u2022 ${names.join(' \u2022 ')}';
    return 'Play4u';
  }

  // ---- url checks ----

  static bool _looksPlayableUrl(Object? candidate) {
    if (candidate is! String || candidate.length < 16) return false;
    if (!RegExp(r'^https?://[A-Za-z0-9.-]+(:\d+)?/').hasMatch(candidate)) {
      return false;
    }
    return !RegExp(r'[\x00-\x20\x7f-\uffff]').hasMatch(candidate);
  }

  static String? _withHlsHint(Object? candidate) {
    if (candidate is! String || !_looksPlayableUrl(candidate)) return null;
    return candidate + (candidate.contains('?') ? '&type=.m3u8' : '?type=.m3u8');
  }

  // ---- seal decoding ----

  static const String _defaultSealKey = 'pa4u-stream-seal-v1';

  static String _unseal(Object? value, String? overrideKey) {
    if (value is! String) return '';
    if (eSlice(value, 0, 4) != 'pa!~') return value;
    final key = eTruthy(overrideKey) ? overrideKey! : _defaultSealKey;
    final base64 = value
        .substring(4)
        .replaceAll('-', '+')
        .replaceAll('_', '/');
    final padded =
        base64 + '==='.substring(0, (4 - base64.length % 4) % 4);
    final binary = _decodeBase64(padded);
    if (binary == null) return '';
    final out = StringBuffer();
    for (var i = 0; i < binary.length; i++) {
      out.writeCharCode(
          binary.codeUnitAt(i) ^ key.codeUnitAt(i % key.length));
    }
    return out.toString();
  }

  static String? _decodeBase64(String text) {
    const alphabet =
        'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/';
    var data = text.replaceAll(RegExp(r'[\t\n\f\r ]'), '');
    if (data.length % 4 == 0) data = data.replaceFirst(RegExp(r'={1,2}$'), '');
    if (data.length % 4 == 1 || RegExp(r'[^A-Za-z0-9+/]').hasMatch(data)) {
      return null;
    }
    final out = StringBuffer();
    var acc = 0;
    var bits = 0;
    for (var i = 0; i < data.length; i++) {
      acc = (acc << 6) | alphabet.indexOf(data[i]);
      bits += 6;
      if (bits >= 8) {
        bits -= 8;
        out.writeCharCode((acc >> bits) & 255);
        acc = acc & ((1 << bits) - 1);
      }
    }
    return out.toString();
  }

  // ---- the sealed play key ----
  //
  // `play.k` carries a proof-of-work: the nonce n whose SHA-256 of
  // "<salt><n>" starts with the target hash. From that a key is derived and
  // used to XOR-decrypt a base64 blob into JSON patches applied to the state.

  static const String _kSeal =
      'f7329be5140bfa12d1865b74cb5b39a310bf83344e86a977dce89065d549f926';

  static void _unlockPlay(Map<String, dynamic> play) {
    final k = play['k'];
    if (k is Map) {
      final patches = _unsealK(k);
      if (patches != null) _applyPatches(play, patches);
    }
  }

  static List<dynamic>? _unsealK(Map k) {
    if (eDouble(k['v']) != 2 ||
        !eTruthy(k['s']) ||
        !eTruthy(k['c']) ||
        !eTruthy(k['b'])) {
      return null;
    }
    final max = eDouble(k['m']) > 0 ? eDouble(k['m']).toInt() : 150000;
    final nonce = _findNonce(es(k['s']), es(k['c']), max);
    if (nonce < 0) return null;
    final key = _sha256(_asciiBytes('${es(k['s'])}:$nonce:$_kSeal'));
    final raw = _decodeBase64(es(k['b']));
    if (raw == null || raw.isEmpty) return null;

    final plain = StringBuffer();
    var block = 0;
    for (var offset = 0; offset < raw.length; offset += 32, block++) {
      final stream = _sha256(<int>[
        ...key,
        (block >> 24) & 255,
        (block >> 16) & 255,
        (block >> 8) & 255,
        block & 255,
      ]);
      final end = offset + 32 < raw.length ? offset + 32 : raw.length;
      for (var i = offset; i < end; i++) {
        plain.writeCharCode(raw.codeUnitAt(i) ^ stream[i - offset]);
      }
    }
    var text = plain.toString().replaceFirst(RegExp(r'\x00+$'), '');
    text = _decodeUriEscape(text);
    try {
      final parsed = jsonDecode(text);
      return parsed is List ? parsed : null;
    } catch (_) {
      return null;
    }
  }

  /// `decodeURIComponent(escape(text))`: Latin-1 bytes read back as UTF-8.
  static String _decodeUriEscape(String text) {
    final bytes = <int>[];
    for (final unit in text.codeUnits) {
      if (unit > 0xff) return text;
      bytes.add(unit);
    }
    try {
      return utf8.decode(bytes);
    } catch (_) {
      return text;
    }
  }

  static int _findNonce(String salt, String target, int max) {
    final clean = target.toLowerCase();
    if (!RegExp(r'^[0-9a-f]{64}$').hasMatch(clean)) return -1;
    final wanted = <int>[
      for (var i = 0; i < 8; i++)
        int.parse(clean.substring(i * 8, i * 8 + 8), radix: 16),
    ];
    final prefix = _asciiBytes(salt);
    var limit = max < 0 ? 0 : max;
    if (limit > 10000000) limit = 10000000;
    for (var n = 0; n <= limit; n++) {
      final digest = _sha256(<int>[...prefix, ..._asciiBytes('$n')]);
      var match = true;
      for (var j = 0; j < 8; j++) {
        final word = ((digest[j * 4] << 24) |
                (digest[j * 4 + 1] << 16) |
                (digest[j * 4 + 2] << 8) |
                digest[j * 4 + 3]) &
            0xffffffff;
        if (word != wanted[j]) {
          match = false;
          break;
        }
      }
      if (match) return n;
    }
    return -1;
  }

  /// Applies `["p", ...path, value]` patches, creating containers on the way.
  static void _applyPatches(dynamic root, List<dynamic> patches) {
    for (final rawEntry in patches) {
      if (rawEntry is! List || rawEntry.length != 2) continue;
      final path = eList(rawEntry[0]);
      if (rawEntry[0] is! List || path.length < 2 || path[0] != 'p') continue;
      dynamic target = root;
      for (var j = 1; j < path.length - 1; j++) {
        final key = path[j];
        if (target == null) break;
        final current = _getKey(target, key);
        if (current == null || (current is! Map && current is! List)) {
          _setKey(
              target, key, path[j + 1] is num ? <dynamic>[] : <String, dynamic>{});
        }
        target = _getKey(target, key);
      }
      if (target != null && (target is Map || target is List)) {
        _setKey(target, path[path.length - 1], rawEntry[1]);
      }
    }
  }

  static dynamic _getKey(dynamic container, dynamic key) {
    if (container is Map) return container[key is String ? key : es(key)];
    if (container is List) {
      final index = key is int ? key : int.tryParse(es(key));
      if (index == null || index < 0 || index >= container.length) return null;
      return container[index];
    }
    return null;
  }

  static void _setKey(dynamic container, dynamic key, dynamic value) {
    if (container is Map) {
      container[key is String ? key : es(key)] = value;
      return;
    }
    if (container is List) {
      final index = key is int ? key : int.tryParse(es(key));
      if (index == null || index < 0) return;
      while (container.length < index) {
        container.add(null);
      }
      if (index == container.length) {
        container.add(value);
      } else {
        container[index] = value;
      }
    }
  }

  // ---- SHA-256 ----

  static const List<int> _shaK = <int>[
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

  static const List<int> _shaH0 = <int>[
    0x6a09e667, 0xbb67ae85, 0x3c6ef372, 0xa54ff53a,
    0x510e527f, 0x9b05688c, 0x1f83d9ab, 0x5be0cd19,
  ];

  static List<int> _asciiBytes(String text) =>
      [for (var i = 0; i < text.length; i++) text.codeUnitAt(i) & 255];

  static int _rotr(int x, int n) =>
      ((x >> n) | (x << (32 - n))) & 0xffffffff;

  static List<int> _sha256(List<int> message) {
    final len = message.length;
    final total = ((len + 9 + 63) >> 6) << 6;
    final data = List<int>.filled(total, 0);
    for (var i = 0; i < len; i++) {
      data[i] = message[i] & 0xff;
    }
    data[len] = 0x80;
    final bits = len * 8;
    final hi = bits ~/ 0x100000000;
    final lo = bits & 0xffffffff;
    data[total - 8] = (hi >> 24) & 255;
    data[total - 7] = (hi >> 16) & 255;
    data[total - 6] = (hi >> 8) & 255;
    data[total - 5] = hi & 255;
    data[total - 4] = (lo >> 24) & 255;
    data[total - 3] = (lo >> 16) & 255;
    data[total - 2] = (lo >> 8) & 255;
    data[total - 1] = lo & 255;

    final state = List<int>.of(_shaH0);
    final w = List<int>.filled(64, 0);
    for (var off = 0; off < total; off += 64) {
      for (var i = 0; i < 16; i++) {
        final p = off + i * 4;
        w[i] = ((data[p] << 24) |
                (data[p + 1] << 16) |
                (data[p + 2] << 8) |
                data[p + 3]) &
            0xffffffff;
      }
      for (var i = 16; i < 64; i++) {
        final w15 = w[i - 15];
        final w2 = w[i - 2];
        final s0 = _rotr(w15, 7) ^ _rotr(w15, 18) ^ (w15 >> 3);
        final s1 = _rotr(w2, 17) ^ _rotr(w2, 19) ^ (w2 >> 10);
        w[i] = (w[i - 16] + s0 + w[i - 7] + s1) & 0xffffffff;
      }
      var a = state[0], b = state[1], c = state[2], d = state[3];
      var e = state[4], f = state[5], g = state[6], h = state[7];
      for (var i = 0; i < 64; i++) {
        final s1 = _rotr(e, 6) ^ _rotr(e, 11) ^ _rotr(e, 25);
        final ch = (e & f) ^ ((~e & 0xffffffff) & g);
        final t1 = (h + s1 + ch + _shaK[i] + w[i]) & 0xffffffff;
        final s0 = _rotr(a, 2) ^ _rotr(a, 13) ^ _rotr(a, 22);
        final maj = (a & b) ^ (a & c) ^ (b & c);
        final t2 = (s0 + maj) & 0xffffffff;
        h = g;
        g = f;
        f = e;
        e = (d + t1) & 0xffffffff;
        d = c;
        c = b;
        b = a;
        a = (t1 + t2) & 0xffffffff;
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
    final out = <int>[];
    for (var i = 0; i < 8; i++) {
      out.addAll(<int>[
        (state[i] >> 24) & 255,
        (state[i] >> 16) & 255,
        (state[i] >> 8) & 255,
        state[i] & 255,
      ]);
    }
    return out;
  }
}

class _Candidate {
  _Candidate({
    required this.order,
    required this.height,
    required this.url,
    required this.label,
  });

  final int order;
  final int height;
  final String? url;
  final String label;
}
