// BingeBang, ported from the Eclipsia CloudStream source `waelum.js`.
//
// Finds the watch page through the site's TMDB-backed search, reads the
// player config (an XOR-obfuscated `k`/`d` pair) for its ticket, then calls the
// player sources API. The API body is encrypted with a SHA-256 keystream; each
// decrypted server entry becomes a stream, keeping Arabic subtitles only.

import 'dart:convert';

import 'eclipsia_framework.dart';

class WaelumSource extends ESiteSource {
  @override
  String get id => 'waelum';

  @override
  String get name => 'Waelum.';

  @override
  String get siteUrl => 'https://bingebang.sx';

  static const String _base = 'https://bingebang.sx';
  static const String _userAgent =
      'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 '
      '(KHTML, like Gecko) Chrome/157.0.0.0 Safari/537.36';

  static Map<String, String> _pageHeaders() => <String, String>{
        'User-Agent': _userAgent,
        'Accept':
            'text/html,application/xhtml+xml,application/xml;q=0.9,*/*;q=0.8',
        'Referer': '$_base/',
      };

  static Map<String, String> _apiHeaders() => <String, String>{
        'User-Agent': _userAgent,
        'Accept': 'application/json, text/plain, */*',
        'Referer': '$_base/',
      };

  static Map<String, String> _playerHeaders(String playUrl, String ticket) =>
      <String, String>{
        'User-Agent': _userAgent,
        'Accept': 'application/json, text/plain, */*',
        'Referer': playUrl,
        'Origin': _base,
        'X-BB-Player': '1',
        'X-BB-Ticket': ticket,
      };

  @override
  Future<List<EStream>> streams(EQuery query) => guard(() async {
        if (!_validQuery(query)) return const <EStream>[];
        final info = await _tmdbInfo(query);
        if (info == null) return const <EStream>[];
        final watch = await _findWatchUrl(info, query.tmdbId, query.isTv);
        if (watch == null || watch.isEmpty) return const <EStream>[];
        final playBase = _absUrl(watch).replaceFirst('/watch/', '/play/');
        final playUrl = query.isTv
            ? '$playBase/${query.season}/${query.episode}'
            : playBase;
        return _loadServers(playUrl);
      });

  static bool _validQuery(EQuery query) {
    if (query.mediaType != 'movie' && query.mediaType != 'tv') return false;
    if (!RegExp(r'^\d+$').hasMatch(query.tmdbId)) return false;
    if (query.isTv && (query.season <= 0 || query.episode <= 0)) return false;
    return true;
  }

  static String _absUrl(String p) {
    if (p.isEmpty || RegExp(r'^https?:', caseSensitive: false).hasMatch(p)) {
      return p;
    }
    return p.startsWith('/') ? '$_base$p' : '$_base/$p';
  }

  // ---- finding the watch page ----

  static Future<_TmdbInfo?> _tmdbInfo(EQuery query) async {
    final isTv = query.isTv;
    final data = await eTmdb('/${isTv ? 'tv' : 'movie'}/${query.tmdbId}');
    if (data.isEmpty) return null;
    final date = es(data['release_date']).isNotEmpty
        ? es(data['release_date'])
        : es(data['first_air_date']);
    final rawNames = <String>[
      es(data['title']).isNotEmpty ? es(data['title']) : es(data['name']),
      es(data['original_title']).isNotEmpty
          ? es(data['original_title'])
          : es(data['original_name']),
    ];
    final names = <String>[];
    for (final name in rawNames) {
      if (name.isNotEmpty && !names.contains(name)) names.add(name);
    }
    final yearText =
        date.length >= 4 ? date.substring(0, 4) : date;
    return _TmdbInfo(names, int.tryParse(yearText) ?? 0);
  }

  static String _norm(Object? s) => es(s)
      .toLowerCase()
      .replaceAll(RegExp(r'[^a-z0-9]+'), ' ')
      .trim();

  static Future<String?> _searchWatchUrl(
      String name, _TmdbInfo info, String id, bool isTv) async {
    final data = await eFetchJson(
        '$_base/api/search/multi?query=${Uri.encodeComponent(name)}',
        headers: _apiHeaders());
    if (data == null) return null;
    final results = <Map<String, dynamic>>[];
    for (final raw in eList(eMap(data)['results'])) {
      final item = eMap(raw);
      if (!eTruthy(item['url'])) continue;
      if ((es(item['media_type']) == 'tv') != isTv) continue;
      results.add(item);
    }
    for (final result in results) {
      if (es(result['id']) == id || es(result['tmdb_id']) == id) {
        return es(result['url']);
      }
    }
    final wanted = _norm(name);
    Map<String, dynamic>? best;
    var bestScore = 0;
    for (final result in results) {
      final title = _norm(es(result['title']).isNotEmpty
          ? es(result['title'])
          : es(result['name']));
      var score = 0;
      if (title == wanted) {
        score = 100;
      } else if (title.startsWith(wanted) || wanted.startsWith(title)) {
        score = 60;
      }
      final year = eInt(result['year']);
      if (score != 0 &&
          info.year != 0 &&
          year != 0 &&
          (year - info.year).abs() <= 1) {
        score += 20;
      }
      if (score > bestScore) {
        bestScore = score;
        best = result;
      }
    }
    if (bestScore < 60 || best == null) return null;
    return es(best['url']);
  }

  static Future<String?> _findWatchUrl(
      _TmdbInfo info, String id, bool isTv) async {
    final results = await eRunAll<String>(info.names, (name) {
      return _searchWatchUrl(es(name), info, id, isTv);
    });
    for (final result in results) {
      if (eTruthy(result)) return result;
    }
    return null;
  }

  // ---- the player ----

  static Future<List<EStream>> _loadServers(String playUrl) async {
    final html = await eFetch(playUrl, headers: _pageHeaders());
    final cfg = _decryptXorBlock(html);
    final ticketMatch =
        cfg == null ? null : RegExp(r'ticket:\s*"([^"]+)"').firstMatch(cfg);
    if (ticketMatch == null) return const <EStream>[];
    final ticket = ticketMatch.group(1) ?? '';
    final headers = _playerHeaders(playUrl, ticket);
    final body = await eFetch('$_base/api/player/sources', headers: headers);
    if (body.isEmpty) return const <EStream>[];
    final payload = _parseJson(_decryptPayload(body, ticket));
    final serversRaw = eMap(payload)['servers'];
    final servers = serversRaw is List ? serversRaw : <dynamic>[];
    final items = <Map<String, dynamic>>[
      for (var i = 0; i < servers.length; i++)
        <String, dynamic>{'sv': servers[i], 'i': i},
    ];
    final resolved = await eRunAll<EStream>(items, (item) {
      return _resolveServer(
          eMap(item['sv']), eInt(item['i']), headers, ticket);
    });
    return _sortStreams(_unique(resolved));
  }

  static Future<EStream?> _resolveServer(Map<String, dynamic> server,
      int index, Map<String, String> headers, String ticket) async {
    final src = es(server['source_url']);
    if (src.isEmpty) return null;
    try {
      final r = await _resolveRaw(src, headers, ticket);
      if (r == null) return null;
      final subtitles = <ESubtitle>[];
      for (final rawSub in eList(r['subtitles'])) {
        final sub = eMap(rawSub);
        if (!eTruthy(sub['url']) || !_isArabicSub(sub)) continue;
        subtitles.add(ESubtitle(
            url: es(sub['url']), label: 'Arabic', language: 'Arabic'));
      }
      final label = es(server['label']).isNotEmpty
          ? es(server['label'])
          : 'Server ${index + 1}';
      final quality = _normalizeQuality(
          es(server['quality']).isNotEmpty ? es(server['quality']) : es(r['quality']));
      if (quality == null) return null;
      return EStream(
        url: es(r['url']),
        label: 'BingeBang \u2022 $label',
        quality: quality,
        headers: <String, String>{
          'Referer': '$_base/',
          'User-Agent': _userAgent,
        },
        subtitles: subtitles,
      );
    } catch (_) {
      return null;
    }
  }

  static Future<Map<String, dynamic>?> _resolveRaw(
      String src, Map<String, String> headers, String ticket) async {
    final body = await eFetch(
        '$_base/api/player/resolve?src=${Uri.encodeComponent(src)}',
        headers: headers);
    if (body.isEmpty) return null;
    final r = _parseJson(_decryptPayload(body, ticket));
    if (r is Map && eTruthy(eMap(r)['url'])) return eMap(r);
    return null;
  }

  static bool _isArabicSub(Map<String, dynamic> sub) {
    final code = es(sub['lang']).toLowerCase();
    final label = es(sub['label']);
    return code == 'ar' ||
        code == 'ara' ||
        RegExp(r'arab', caseSensitive: false).hasMatch(label) ||
        label.contains('عرب');
  }

  static String? _normalizeQuality(String raw) {
    final s = raw.toLowerCase();
    if (s.contains('2160') || s.contains('4k')) return '2160p';
    if (s.contains('1080') || s.contains('full hd')) return '1080p';
    return null;
  }

  static List<EStream> _unique(List<EStream?> list) {
    final seen = <String>{};
    final out = <EStream>[];
    for (final item in list) {
      if (item == null || !seen.add(item.url)) continue;
      out.add(item);
    }
    return out;
  }

  static List<EStream> _sortStreams(List<EStream> list) {
    final indexed = <MapEntry<int, EStream>>[
      for (var i = 0; i < list.length; i++) MapEntry(i, list[i])
    ];
    indexed.sort((a, b) {
      final rankA = a.value.quality == '2160p' ? 4 : 3;
      final rankB = b.value.quality == '2160p' ? 4 : 3;
      final byRank = rankB - rankA;
      return byRank != 0 ? byRank : a.key - b.key;
    });
    return [for (final entry in indexed) entry.value];
  }

  static dynamic _parseJson(String? text) {
    if (text == null) return null;
    try {
      return jsonDecode(text);
    } catch (_) {
      return null;
    }
  }

  // ---- decoding ----

  static String _utf8String(List<int> bytes) {
    final raw = String.fromCharCodes(bytes);
    try {
      final decoded = utf8.decode(bytes);
      return decoded.startsWith('\uFEFF') ? decoded.substring(1) : decoded;
    } catch (_) {
      return raw;
    }
  }

  static List<int>? _base64UrlDecode(String value) {
    const alphabet =
        'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/';
    final text = value
        .replaceAll('-', '+')
        .replaceAll('_', '/')
        .replaceFirst(RegExp(r'=+$'), '');
    if (text.length % 4 == 1) return null;
    final bytes = <int>[];
    var buffer = 0;
    var bits = 0;
    for (var i = 0; i < text.length; i++) {
      final index = alphabet.indexOf(text[i]);
      if (index < 0) return null;
      buffer = (buffer << 6) | index;
      bits += 6;
      if (bits >= 8) {
        bits -= 8;
        bytes.add((buffer >> bits) & 255);
        buffer &= (1 << bits) - 1;
      }
    }
    return bytes;
  }

  static List<int> _parseNumList(String s) {
    final out = <int>[];
    for (final part in s.split(',')) {
      final value = int.tryParse(part.trim());
      if (value != null) out.add(value);
    }
    return out;
  }

  /// The page's `k = [...]` / `d = [...]` XOR-obfuscated config.
  static String? _decryptXorBlock(String html) {
    if (html.isEmpty) return null;
    final keyMatch = RegExp(r'k\s*=\s*\[([0-9,\s]+)\]').firstMatch(html);
    final dataMatch = RegExp(r'd\s*=\s*\[([0-9,\s]+)\]').firstMatch(html);
    if (keyMatch == null || dataMatch == null) return null;
    final key = _parseNumList(keyMatch.group(1)!);
    final data = _parseNumList(dataMatch.group(1)!);
    if (key.isEmpty || data.isEmpty) return null;
    final bytes = <int>[
      for (var i = 0; i < data.length; i++)
        (data[i] ^ key[i % key.length]) & 255,
    ];
    return _utf8String(bytes);
  }

  /// Decrypts an `{"enc":"..."}` body with a SHA-256 keystream. The first 16
  /// bytes are the IV, and the seed mixes a constant with the ticket.
  static String _decryptPayload(String body, String ticket) {
    final match = RegExp(r'"enc":"([^"]+)"').firstMatch(body);
    if (match == null) return body;
    final raw = _base64UrlDecode(match.group(1)!);
    if (raw == null) return body;
    if (raw.length <= 48) return body;

    const k = <int>[199, 71, 13, 231, 255, 68, 237];
    const v = <int>[
      254, 34, 63, 133, 200, 39, 217, 246, 38, 61, 129, 201, 32, 213, 242,
      37, 62, 132, 206, 33, 218, 166, 126, 57, 129, 205, 113, 137, 247, 37,
      53, 209,
    ];
    final seed = StringBuffer();
    for (var i = 0; i < v.length; i++) {
      seed.writeCharCode(v[i] ^ k[i % k.length]);
    }

    final payload = raw.sublist(16);
    final block = List<int>.filled(52, 0);
    final digest = _sha256(eUtf8Bytes(seed.toString() + ticket));
    for (var i = 0; i < digest.length; i++) {
      block[i] = digest[i];
    }
    for (var i = 0; i < 16; i++) {
      block[32 + i] = raw[i];
    }

    final out = <int>[];
    var counter = 0;
    for (var pos = 0; pos < payload.length; pos += 32, counter++) {
      _putWord(block, 48, counter);
      final stream = _sha256(block);
      final remaining = payload.length - pos;
      final n = remaining < 32 ? remaining : 32;
      for (var i = 0; i < n; i++) {
        out.add(payload[pos + i] ^ stream[i]);
      }
    }
    return _utf8String(out);
  }

  static void _putWord(List<int> bytes, int offset, int value) {
    bytes[offset] = (value >> 24) & 255;
    bytes[offset + 1] = (value >> 16) & 255;
    bytes[offset + 2] = (value >> 8) & 255;
    bytes[offset + 3] = value & 255;
  }

  // ---- SHA-256 ----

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

  static int _rotr(int x, int n) =>
      ((x >> n) | (x << (32 - n))) & 0xffffffff;

  static List<int> _sha256(List<int> bytes) {
    final len = bytes.length;
    final padded = List<int>.filled(((len + 9 + 63) >> 6) << 6, 0);
    final h = <int>[
      0x6a09e667, 0xbb67ae85, 0x3c6ef372, 0xa54ff53a,
      0x510e527f, 0x9b05688c, 0x1f83d9ab, 0x5be0cd19,
    ];
    final w = List<int>.filled(64, 0);
    for (var i = 0; i < len; i++) {
      padded[i] = bytes[i] & 0xff;
    }
    padded[len] = 0x80;
    _putWord(padded, padded.length - 8, (len * 8) ~/ 0x100000000);
    _putWord(padded, padded.length - 4, (len * 8) & 0xffffffff);

    for (var off = 0; off < padded.length; off += 64) {
      for (var i = 0; i < 16; i++) {
        final p = off + i * 4;
        w[i] = ((padded[p] << 24) |
                (padded[p + 1] << 16) |
                (padded[p + 2] << 8) |
                padded[p + 3]) &
            0xffffffff;
      }
      for (var i = 16; i < 64; i++) {
        final s0 = _rotr(w[i - 15], 7) ^ _rotr(w[i - 15], 18) ^ (w[i - 15] >> 3);
        final s1 = _rotr(w[i - 2], 17) ^ _rotr(w[i - 2], 19) ^ (w[i - 2] >> 10);
        w[i] = (w[i - 16] + s0 + w[i - 7] + s1) & 0xffffffff;
      }
      var a = h[0], b = h[1], c = h[2], d = h[3];
      var e = h[4], f = h[5], g = h[6], hh = h[7];
      for (var i = 0; i < 64; i++) {
        final t1 = (hh +
                (_rotr(e, 6) ^ _rotr(e, 11) ^ _rotr(e, 25)) +
                ((e & f) ^ ((~e & 0xffffffff) & g)) +
                _k256[i] +
                w[i]) &
            0xffffffff;
        final t2 = ((_rotr(a, 2) ^ _rotr(a, 13) ^ _rotr(a, 22)) +
                ((a & b) ^ (a & c) ^ (b & c))) &
            0xffffffff;
        hh = g;
        g = f;
        f = e;
        e = (d + t1) & 0xffffffff;
        d = c;
        c = b;
        b = a;
        a = (t1 + t2) & 0xffffffff;
      }
      h[0] = (h[0] + a) & 0xffffffff;
      h[1] = (h[1] + b) & 0xffffffff;
      h[2] = (h[2] + c) & 0xffffffff;
      h[3] = (h[3] + d) & 0xffffffff;
      h[4] = (h[4] + e) & 0xffffffff;
      h[5] = (h[5] + f) & 0xffffffff;
      h[6] = (h[6] + g) & 0xffffffff;
      h[7] = (h[7] + hh) & 0xffffffff;
    }

    final out = <int>[];
    for (var i = 0; i < 8; i++) {
      out.addAll(<int>[
        (h[i] >> 24) & 255,
        (h[i] >> 16) & 255,
        (h[i] >> 8) & 255,
        h[i] & 255,
      ]);
    }
    return out;
  }
}

class _TmdbInfo {
  _TmdbInfo(this.names, this.year);

  final List<String> names;
  final int year;
}
