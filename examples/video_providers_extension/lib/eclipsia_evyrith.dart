// Vidrock, ported from the Eclipsia CloudStream source `evyrith.js`.
//
// The site's API returns server entries whose urls are sealed with a custom
// AES-CTR + GF(2^128) tag scheme. Each entry is decrypted, its master playlist
// fetched, and the best bandwidth variant with a known resolution becomes a
// stream labelled by server name.

import 'dart:convert';

import 'eclipsia_framework.dart';

class EvyrithSource extends ESiteSource {
  @override
  String get id => 'evyrith';

  @override
  String get name => 'Evyrith.';

  @override
  String get siteUrl => 'https://vidrock.net';

  static const String _base = 'https://vidrock.net';
  static const String _userAgent =
      'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 '
      '(KHTML, like Gecko) Chrome/157.0.0.0 Safari/537.36';

  static const Map<String, String> _headers = <String, String>{
    'User-Agent': _userAgent,
    'Referer': '$_base/',
    'Origin': _base,
  };

  static const String _streamKey =
      '7f3e9c2a8b5d1f4e6a9c3b7d2e5f8a1c4b6d9e2f5a8c1b4d7e9f2a5c8b1d4e7f';

  @override
  Future<List<EStream>> streams(EQuery query) => guard(() async {
        final mediaType = _mediaType(query.mediaType);
        final path = _buildQuery(query, mediaType);
        if (path == null) return const <EStream>[];
        final data = await eFetchJson('$_base/api/$path', headers: _headers);
        if (!eTruthy(data) || data is! Map) return const <EStream>[];
        final map = eMap(data);
        if (eTruthy(map['error'])) return const <EStream>[];
        final resolved = await _collect(map);
        return _rank(resolved);
      });

  static String _mediaType(String raw) {
    var mediaType = raw.toLowerCase().trim();
    if (mediaType == 'series' || mediaType == 'show' || mediaType == 'other') {
      mediaType = 'tv';
    }
    return mediaType;
  }

  static String? _buildQuery(EQuery query, String mediaType) {
    if (mediaType != 'movie' && mediaType != 'tv') return null;
    if (mediaType == 'tv' && (query.season <= 0 || query.episode <= 0)) {
      return null;
    }
    if (!RegExp(r'^\d+$').hasMatch(query.tmdbId)) return null;
    final numeric = eInt(query.tmdbId);
    if (numeric == 0) return null;
    if (mediaType == 'tv') {
      return 'tv/$numeric/${query.season}/${query.episode}';
    }
    return 'movie/$numeric';
  }

  // ---- resolving servers ----

  static Future<List<EStream?>> _collect(Map<String, dynamic> data) {
    final items = <Map<String, dynamic>>[];
    for (final key in data.keys) {
      final entry = data[key];
      if (entry is Map && eTruthy(eMap(entry)['url'])) {
        items.add(<String, dynamic>{'name': es(key), 'entry': eMap(entry)});
      }
    }
    return eRunAll<EStream>(items, (item) {
      return _resolveServer(es(item['name']), eMap(item['entry']));
    });
  }

  static Future<EStream?> _resolveServer(
      String serverName, Map<String, dynamic> entry) async {
    try {
      final masterUrl = _decryptStreamUrl(es(entry['url']));
      if (masterUrl == null ||
          masterUrl.isEmpty ||
          !RegExp(r'^https?://', caseSensitive: false).hasMatch(masterUrl)) {
        return null;
      }
      final text = await eFetch(masterUrl, headers: _headers);
      if (text.isEmpty) return null;
      final variant = _extractTopVariant(text, masterUrl);
      if (variant == null) return null;
      return _toStream(serverName, masterUrl,
          _resolutionLabel(variant.width, variant.height));
    } catch (_) {
      return null;
    }
  }

  static EStream _toStream(
      String serverName, String masterUrl, String? quality) {
    final label = serverName
        .replaceAll(
            RegExp(r'\s*(1080p\s+)?server\s*2\s*$', caseSensitive: false), '')
        .trim();
    final displayName = 'Vidrock \u2022 $label';
    return EStream(
      url: masterUrl,
      label: displayName,
      quality: quality ?? '',
      headers: _headers,
    );
  }

  static List<EStream> _rank(List<EStream?> resolved) {
    final seen = <String>{};
    final unique = <EStream>[];
    for (final stream in resolved) {
      if (stream == null || stream.url.isEmpty) continue;
      if (!seen.add(stream.url)) continue;
      unique.add(stream);
    }
    final sorted = <EStream>[];
    for (var weight = 2; weight >= 0; weight--) {
      for (final stream in unique) {
        if (_resWeight(stream.quality) == weight) sorted.add(stream);
      }
    }
    return sorted;
  }

  static int _resWeight(String quality) {
    if (quality == '2160p') return 2;
    if (quality == '1080p') return 1;
    return 0;
  }

  static String? _resolutionLabel(int width, int height) {
    if (width >= 3840 || height >= 2160) return '2160p';
    if (width >= 1920 || height >= 1080) return '1080p';
    return null;
  }

  // ---- HLS master variant selection ----

  static _TopVariant? _extractTopVariant(String text, String base) {
    final lines = [for (final line in text.split('\n')) line.trim()];
    _TopVariant? best;
    for (var i = 0; i < lines.length; i++) {
      if (!lines[i].startsWith('#EXT-X-STREAM-INF')) continue;
      final segLine = i + 1 < lines.length ? lines[i + 1] : '';
      if (segLine.isEmpty || segLine.startsWith('#')) continue;
      final url = _resolveUrl(segLine, base);
      if (url == null) continue;
      final bandwidthMatch = RegExp(r'BANDWIDTH=(\d+)').firstMatch(lines[i]);
      final bandwidth = eInt(bandwidthMatch?.group(1) ?? '0');
      final size = RegExp(r'RESOLUTION=(\d+)x(\d+)').firstMatch(lines[i]);
      final width = size == null ? 0 : eInt(size.group(1));
      final height = size == null ? 0 : eInt(size.group(2));
      if (_resolutionLabel(width, height) == null) continue;
      if (best == null || bandwidth > best.bandwidth) {
        best = _TopVariant(url, bandwidth, width, height);
      }
    }
    return best;
  }

  /// Resolves [path] against [base] like the URL constructor the JS uses.
  static String? _resolveUrl(String path, String base) {
    if (RegExp(r'^[a-zA-Z][a-zA-Z0-9+.\-]*:').hasMatch(path)) return path;
    final parts = RegExp(
            r'^([a-zA-Z][a-zA-Z0-9+.\-]*:)//([^/?#]*)([^?#]*)(\?[^#]*)?')
        .firstMatch(base);
    if (parts == null) return null;
    final scheme = parts.group(1) ?? '';
    final origin = '$scheme//${parts.group(2) ?? ''}';
    final basePath = es(parts.group(3)).isEmpty ? '/' : parts.group(3)!;
    final baseQuery = parts.group(4) ?? '';
    if (path.startsWith('//')) return '$scheme$path';
    if (path.isEmpty) return '$origin$basePath$baseQuery';
    if (path.startsWith('?')) return '$origin$basePath$path';
    if (path.startsWith('#')) return '$origin$basePath$baseQuery$path';
    final tail = RegExp(r'^[^?#]*').firstMatch(path)!.group(0)!;
    final rest = path.substring(tail.length);
    final joined = tail.startsWith('/')
        ? tail
        : basePath.substring(0, basePath.lastIndexOf('/') + 1) + tail;
    final segments = joined.split('/');
    final out = <String>[];
    for (var i = 1; i < segments.length; i++) {
      final segment = segments[i];
      final last = i == segments.length - 1;
      if (segment == '..') {
        if (out.isNotEmpty) out.removeLast();
        if (last) out.add('');
      } else if (segment == '.') {
        if (last) out.add('');
      } else {
        out.add(segment);
      }
    }
    return '$origin/${out.join('/')}$rest';
  }

  // ---- AES-CTR + GHASH decryption ----

  static const List<int> _aesRcon = <int>[
    0x01, 0x02, 0x04, 0x08, 0x10, 0x20, 0x40, 0x80, 0x1b, 0x36,
  ];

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

  static List<int> _decodeHex(String hex) {
    final out = <int>[];
    for (var i = 0; i + 1 < hex.length; i += 2) {
      out.add(int.tryParse(hex.substring(i, i + 2), radix: 16) ?? 0);
    }
    return out;
  }

  static List<int>? _decodeBase64(String encoded) {
    const chars =
        'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/';
    var text = encoded
        .replaceAll(RegExp(r'\s+'), '')
        .replaceAll('-', '+')
        .replaceAll('_', '/');
    if (text.length % 4 == 0) text = text.replaceFirst(RegExp(r'==?$'), '');
    if (text.length % 4 == 1) return null;
    final out = <int>[];
    var buffer = 0;
    var bits = 0;
    for (var i = 0; i < text.length; i++) {
      final value = chars.indexOf(text[i]);
      if (value < 0) return null;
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

  static String? _bytesToText(List<int> bytes) {
    try {
      return utf8.decode(bytes);
    } catch (_) {
      return null;
    }
  }

  static int _xtime(int value) =>
      ((value << 1) ^ ((value & 0x80) != 0 ? 0x1b : 0)) & 0xff;

  static List<int> _expandKey(List<int> key) {
    final nk = key.length >> 2;
    final total = (nk + 7) * 4;
    final words = List<int>.filled(total * 4, 0);
    for (var i = 0; i < key.length; i++) {
      words[i] = key[i];
    }
    for (var i = nk; i < total; i++) {
      var t0 = words[i * 4 - 4];
      var t1 = words[i * 4 - 3];
      var t2 = words[i * 4 - 2];
      var t3 = words[i * 4 - 1];
      if (i % nk == 0) {
        final swap = t0;
        t0 = _aesSbox[t1] ^ _aesRcon[i ~/ nk - 1];
        t1 = _aesSbox[t2];
        t2 = _aesSbox[t3];
        t3 = _aesSbox[swap];
      } else if (nk > 6 && i % nk == 4) {
        t0 = _aesSbox[t0];
        t1 = _aesSbox[t1];
        t2 = _aesSbox[t2];
        t3 = _aesSbox[t3];
      }
      words[i * 4] = words[(i - nk) * 4] ^ t0;
      words[i * 4 + 1] = words[(i - nk) * 4 + 1] ^ t1;
      words[i * 4 + 2] = words[(i - nk) * 4 + 2] ^ t2;
      words[i * 4 + 3] = words[(i - nk) * 4 + 3] ^ t3;
    }
    return words;
  }

  static void _addRoundKey(List<int> state, List<int> keys, int round) {
    for (var i = 0; i < 16; i++) {
      state[i] ^= keys[round * 16 + i];
    }
  }

  static void _subShift(List<int> state) {
    final next = List<int>.filled(16, 0);
    for (var column = 0; column < 4; column++) {
      for (var row = 0; row < 4; row++) {
        next[column * 4 + row] = _aesSbox[state[((column + row) & 3) * 4 + row]];
      }
    }
    for (var i = 0; i < 16; i++) {
      state[i] = next[i];
    }
  }

  static void _mixColumns(List<int> state) {
    for (var c = 0; c < 16; c += 4) {
      final a = state[c];
      final b = state[c + 1];
      final d = state[c + 2];
      final e = state[c + 3];
      state[c] = _xtime(a) ^ _xtime(b) ^ b ^ d ^ e;
      state[c + 1] = a ^ _xtime(b) ^ _xtime(d) ^ d ^ e;
      state[c + 2] = a ^ b ^ _xtime(d) ^ _xtime(e) ^ e;
      state[c + 3] = _xtime(a) ^ a ^ b ^ d ^ _xtime(e);
    }
  }

  static List<int> _encryptBlock(List<int> block, List<int> keys) {
    final rounds = keys.length ~/ 16 - 1;
    final state = List<int>.from(block);
    _addRoundKey(state, keys, 0);
    for (var round = 1; round < rounds; round++) {
      _subShift(state);
      _mixColumns(state);
      _addRoundKey(state, keys, round);
    }
    _subShift(state);
    _addRoundKey(state, keys, rounds);
    return state;
  }

  static void _incrementCounter(List<int> counter) {
    for (var i = 15; i >= 12; i--) {
      counter[i] = (counter[i] + 1) & 0xff;
      if (counter[i] != 0) break;
    }
  }

  static List<int> _wordsAt(List<int> bytes, int offset) {
    final words = <int>[0, 0, 0, 0];
    for (var i = 0; i < 16; i++) {
      final value = offset + i < bytes.length ? bytes[offset + i] : 0;
      words[i >> 2] = ((words[i >> 2] << 8) | value) & 0xffffffff;
    }
    return words;
  }

  static List<int> _multiply(List<int> x, List<int> h) {
    var z0 = 0, z1 = 0, z2 = 0, z3 = 0;
    var v0 = h[0], v1 = h[1], v2 = h[2], v3 = h[3];
    for (var i = 0; i < 128; i++) {
      if (((x[i >> 5] >> (31 - (i & 31))) & 1) != 0) {
        z0 ^= v0;
        z1 ^= v1;
        z2 ^= v2;
        z3 ^= v3;
      }
      final lsb = v3 & 1;
      v3 = ((v3 >> 1) | ((v2 << 31) & 0xffffffff)) & 0xffffffff;
      v2 = ((v2 >> 1) | ((v1 << 31) & 0xffffffff)) & 0xffffffff;
      v1 = ((v1 >> 1) | ((v0 << 31) & 0xffffffff)) & 0xffffffff;
      v0 = v0 >> 1;
      if (lsb != 0) v0 ^= 0xe1000000;
    }
    return <int>[
      z0 & 0xffffffff,
      z1 & 0xffffffff,
      z2 & 0xffffffff,
      z3 & 0xffffffff,
    ];
  }

  static List<int> _absorb(List<int> acc, List<int> h, List<int> block) {
    return _multiply(<int>[
      acc[0] ^ block[0],
      acc[1] ^ block[1],
      acc[2] ^ block[2],
      acc[3] ^ block[3],
    ], h);
  }

  static List<int> _ghash(List<int> h, List<int> data) {
    var acc = <int>[0, 0, 0, 0];
    for (var offset = 0; offset < data.length; offset += 16) {
      acc = _absorb(acc, h, _wordsAt(data, offset));
    }
    final bits = data.length * 8;
    return _absorb(acc, h, <int>[0, 0, bits ~/ 4294967296, bits & 0xffffffff]);
  }

  static String? _decryptStreamUrl(String encoded) {
    final raw = _decodeBase64(encoded);
    if (raw == null || raw.length - 12 < 16) return null;
    final iv = raw.sublist(0, 12);
    final ciphertext = raw.sublist(12, raw.length - 16);
    final tag = raw.sublist(raw.length - 16);

    final keys = _expandKey(_decodeHex(_streamKey));
    final h = _wordsAt(_encryptBlock(List<int>.filled(16, 0), keys), 0);
    final counter = List<int>.filled(16, 0);
    for (var i = 0; i < 12; i++) {
      counter[i] = iv[i];
    }
    counter[15] = 1;
    final mask = _encryptBlock(counter, keys);
    final digest = _ghash(h, ciphertext);
    var mismatch = 0;
    for (var i = 0; i < 16; i++) {
      mismatch |= (mask[i] ^ ((digest[i >> 2] >> (24 - 8 * (i & 3))) & 255)) ^
          tag[i];
    }
    if (mismatch != 0) return null;

    final plain = List<int>.filled(ciphertext.length, 0);
    _incrementCounter(counter);
    for (var offset = 0; offset < ciphertext.length; offset += 16) {
      final keystream = _encryptBlock(counter, keys);
      final remaining = ciphertext.length - offset;
      final end = remaining < 16 ? remaining : 16;
      for (var j = 0; j < end; j++) {
        plain[offset + j] = ciphertext[offset + j] ^ keystream[j];
      }
      _incrementCounter(counter);
    }
    return _bytesToText(plain);
  }
}

class _TopVariant {
  _TopVariant(this.url, this.bandwidth, this.width, this.height);

  final String url;
  final int bandwidth;
  final int width;
  final int height;
}
