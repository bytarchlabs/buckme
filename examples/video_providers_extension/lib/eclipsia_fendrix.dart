// Cinejoy, ported from the Eclipsia CloudStream source `fendrix.js`.
//
// Looks the title up on TMDB, asks the enc-dec proxy for a sealed session per
// server, posts the sealed payload to the API mirrors and decrypts the
// AES-GCM reply into stream items (HLS playlists or file qualities).
//
// The binary POST and the reply decryption are ported, but the request body is
// raw bytes and BuckMe's hostHttp only carries text bodies, so the request
// itself cannot be sent from the sandbox (see `_readEndpoint`).

import 'dart:convert';

import 'eclipsia_framework.dart';

class FendrixSource extends ESiteSource {
  @override
  String get id => 'fendrix';

  @override
  String get name => 'Fendrix.';

  @override
  String get siteUrl => 'https://cinejoy.pk';

  static const String _base = 'https://cinejoy.pk';
  static const List<String> _apiBase = <String>[
    'https://api.wing.st',
    'https://api.shegu.st',
  ];
  static const List<String> _servers = <String>['Nebula', 'Light', 'Sirius'];
  static const String _userAgent = 'Mozilla/5.0 (Windows NT 10.0; Win64; x64) '
      'AppleWebKit/537.36 (KHTML, like Gecko) Chrome/157.0.0.0 '
      'Safari/537.36';

  @override
  Future<List<EStream>> streams(EQuery query) => guard(() async {
        final type = _normalizeType(query.mediaType);
        final isTv = type == 'tv';
        if (!RegExp(r'^\d+$').hasMatch(query.tmdbId.trim())) {
          return const <EStream>[];
        }
        if (type != 'movie' && type != 'tv') return const <EStream>[];
        if (isTv && (query.season <= 0 || query.episode <= 0)) {
          return const <EStream>[];
        }
        final seasonNumber = isTv ? query.season : 1;
        final episodeNumber = isTv ? query.episode : 1;
        final requestHeaders = <String, String>{
          'Origin': _base,
          'Referer': '$_base/',
          'User-Agent': _userAgent,
        };

        final details = await _fetchTmdbDetails(query.tmdbId, type);
        final itemsByServer = <dynamic>[];
        final first =
            await _readServer(_servers[0], isTv, query, details, seasonNumber,
                episodeNumber, requestHeaders);
        if (first == null) {
          itemsByServer.add(null);
        } else {
          itemsByServer.add(first);
          itemsByServer.addAll(await eRunAll<dynamic>(
              _servers.sublist(1),
              (server) => _readServer(es(server), isTv, query, details,
                  seasonNumber, episodeNumber, requestHeaders)));
        }

        final items = <dynamic>[];
        for (final list in itemsByServer) {
          items.addAll(eList(list));
        }
        final streams = <EStream>[
          for (final stream in await _resolveStreamItems(items, requestHeaders))
            _toStream(stream)
        ];
        final ranked = <MapEntry<int, EStream>>[
          for (var i = 0; i < streams.length; i++) MapEntry(i, streams[i])
        ];
        ranked.sort((a, b) {
          final byWeight = _resolutionWeight(b.value.quality) -
              _resolutionWeight(a.value.quality);
          return byWeight != 0 ? byWeight : a.key - b.key;
        });
        return <EStream>[for (final entry in ranked) entry.value];
      });

  static String _normalizeType(String mediaType) {
    final type = mediaType.toLowerCase().trim();
    if (type == 'series' || type == 'show' || type == 'other') return 'tv';
    return type;
  }

  Future<Map<String, dynamic>> _fetchTmdbDetails(
      String id, String type) async {
    final data = await eTmdb('/$type/$id', <String, String>{
      'append_to_response': 'external_ids',
    });
    final title = type == 'tv'
        ? (es(data['name']).isNotEmpty ? es(data['name']) : es(data['original_name']))
        : (es(data['title']).isNotEmpty
            ? es(data['title'])
            : es(data['original_title']));
    final release =
        type == 'tv' ? es(data['first_air_date']) : es(data['release_date']);
    final external = eMap(data['external_ids']);
    return <String, dynamic>{
      'title': title,
      'year': release.isEmpty ? '' : eSubstr(release, 0, 4),
      'imdbId': es(external['imdb_id']),
    };
  }

  // ---- session and endpoints ----

  Future<_SealedSession?> _createEncryptedSession({
    required String server,
    required bool isTv,
    required String tmdbId,
    required int season,
    required int episode,
    required String title,
    required String year,
    required String imdbId,
  }) async {
    var shegu = 'https://api.shegu.xyz/?type=${isTv ? 'series' : 'movie'}'
        '&tmdb=$tmdbId&server=$server';
    if (isTv) shegu += '&season=$season&episode=$episode';
    if (title.isNotEmpty) shegu += '&title=${Uri.encodeComponent(title)}';
    if (year.isNotEmpty) shegu += '&year=$year';
    if (imdbId.isNotEmpty) shegu += '&imdb=$imdbId';
    final proxy =
        'https://enc-dec.app/api/enc-cinejoy?url=${Uri.encodeComponent(shegu)}';
    final json = await _fetchJson(proxy, <String, String>{
      'User-Agent': 'Mozilla/5.0 (Windows NT 10.0; Win64; x64)',
    });
    if (json == null) return null;
    final response = eMap(json);
    if (eInt(response['status']) != 200 || !eTruthy(response['result'])) {
      return null;
    }
    final result = eMap(response['result']);
    final state = eMap(result['state']);
    return _SealedSession(
      body: _decodeBase64ToBytes(es(result['data'])),
      responseKey: _decodeBase64ToBytes(es(state['responseKey'])),
      aad: _decodeBase64ToBytes(es(state['aad'])),
    );
  }

  Future<List<Map<String, dynamic>>?> _readServer(
      String serverName,
      bool isTv,
      EQuery query,
      Map<String, dynamic> tmdbDetails,
      int seasonNumber,
      int episodeNumber,
      Map<String, String> requestHeaders) async {
    try {
      final sealed = await _createEncryptedSession(
        server: serverName,
        isTv: isTv,
        tmdbId: query.tmdbId,
        season: seasonNumber,
        episode: episodeNumber,
        title: es(tmdbDetails['title']),
        year: es(tmdbDetails['year']),
        imdbId: es(tmdbDetails['imdbId']),
      );
      if (sealed == null) return null;
      return await _tryMirrors(0, sealed, serverName);
    } catch (_) {
      return null;
    }
  }

  Future<List<Map<String, dynamic>>?> _tryMirrors(
      int index, _SealedSession sealed, String serverName) async {
    if (index >= _apiBase.length) return null;
    final items = await _readEndpoint(_apiBase[index], sealed, serverName);
    if (items != null) return items;
    return _tryMirrors(index + 1, sealed, serverName);
  }

  /// The original POSTs the sealed payload as raw bytes to `endpoint + "/g"`
  /// and reads the AES-GCM encrypted reply. `hostHttp` only carries text
  /// bodies, so the binary request cannot be sent from the sandbox.
  Future<List<Map<String, dynamic>>?> _readEndpoint(
      String endpoint, _SealedSession sealed, String serverName) async {
    return null;
  }

  /// Decrypts one reply: 12-byte IV, AES-GCM ciphertext, JSON payload.
  /// Kept for the day the host can carry byte bodies; `_readEndpoint` cannot
  /// reach it yet.
  // ignore: unused_element
  Map<String, dynamic>? _decryptReply(
      List<int> encryptedData, _SealedSession sealed) {
    try {
      final initVector = encryptedData.sublist(0, 12);
      final ciphertext = encryptedData.sublist(12);
      final plaintext =
          _aesGcmDecrypt(ciphertext, sealed.responseKey, initVector, sealed.aad);
      final payload = jsonDecode(_decodeUtf8(plaintext));
      return payload is Map ? eMap(payload) : null;
    } catch (_) {
      return null;
    }
  }

  // ignore: unused_element
  static List<Map<String, dynamic>> _streamItemsOf(
      Map<String, dynamic>? payload, String serverName) {
    final data = eMap(payload == null ? null : payload['data']);
    final rawItems = data['stream'];
    if (rawItems is! List) return <Map<String, dynamic>>[];
    return <Map<String, dynamic>>[
      for (final raw in rawItems)
        if (raw is Map) <String, dynamic>{...eMap(raw), 'sourceServer': serverName}
    ];
  }

  // ---- network ----

  Future<dynamic> _fetchJson(String url, Map<String, String> headers) async {
    final response = await eHttp(url, headers: headers);
    if (response.isEmpty) return null;
    final status = eInt(response['status']);
    if (status < 200 || status >= 300) return null;
    try {
      return jsonDecode(eHttpBody(response));
    } catch (_) {
      return null;
    }
  }

  Future<String?> _fetchText(String url, Map<String, String> headers) async {
    final response = await eHttp(url, headers: headers);
    if (response.isEmpty) return null;
    final status = eInt(response['status']);
    if (status < 200 || status >= 300) return null;
    return eHttpBody(response);
  }

  // ---- stream items ----

  Future<List<Map<String, dynamic>>> _resolveStreamItems(
      List<dynamic> rawItems, Map<String, String> headers) async {
    final items = <Map<String, dynamic>>[
      for (final item in rawItems)
        if (item is Map) eMap(item)
    ];
    final lists = await eRunAll<List<Map<String, dynamic>>>(
        items, (item) => _resolveStreamItem(eMap(item), headers));
    final all = <Map<String, dynamic>>[];
    for (final list in lists) {
      if (list != null) all.addAll(list);
    }
    return _dedupeAndClean(all);
  }

  Future<List<Map<String, dynamic>>> _resolveStreamItem(
      Map<String, dynamic> item, Map<String, String> headers) async {
    final subtitleTracks = _normalizeSubtitleTracks(item['captions']);
    final sourceServer = es(item['sourceServer']);
    final streamName =
        'Cinejoy \u2022 ${sourceServer.isNotEmpty ? sourceServer : _servers[0]}';
    final resolved = <Map<String, dynamic>>[];

    Map<String, dynamic> build(String url, String quality) =>
        <String, dynamic>{
          'name': streamName,
          'title': streamName,
          'url': url,
          'quality': quality,
          'headers': headers,
          'subtitles': subtitleTracks,
        };

    if (item['type'] == 'hls' && eTruthy(item['playlist'])) {
      final playlist = es(item['playlist']);
      final masterText = await _fetchText(playlist, headers);
      if (masterText == null) return resolved;
      final variants = _extractHlsVariants(masterText, playlist);
      if (RegExp(r'#EXT-X-MEDIA\s*:\s*TYPE=AUDIO', caseSensitive: false)
          .hasMatch(masterText)) {
        var maxHeight = 0;
        for (final variant in variants) {
          if (eInt(variant['height']) > maxHeight) {
            maxHeight = eInt(variant['height']);
          }
        }
        final masterQuality = maxHeight >= 2160
            ? '2160p'
            : maxHeight == 1080
                ? '1080p'
                : maxHeight == 720
                    ? '720p'
                    : 'Auto';
        resolved.add(build(playlist, masterQuality));
      } else {
        for (final variant in variants) {
          final height = eInt(variant['height']);
          if (height != 2160 && height != 1080) continue;
          resolved.add(build(es(variant['url']), height == 2160 ? '2160p' : '1080p'));
        }
      }
      return resolved;
    }

    if (item['type'] == 'file' && item['qualities'] is Map) {
      final qualities = eMap(item['qualities']);
      for (final key in qualities.keys) {
        final entry = eMap(qualities[key]);
        final qualityUrl = es(entry['url']);
        if (qualityUrl.isEmpty ||
            !qualityUrl.startsWith('http') ||
            !_isHighValueQuality(key)) {
          continue;
        }
        resolved.add(build(qualityUrl, _normalizeQualityLabel(key)));
      }
    }
    return resolved;
  }

  static List<Map<String, dynamic>> _dedupeAndClean(
      List<Map<String, dynamic>> streams) {
    final seen = <String>{};
    final out = <Map<String, dynamic>>[];
    for (final stream in streams) {
      if (!seen.add(es(stream['url']))) continue;
      final cleaned = Map<String, dynamic>.from(stream);
      if (eList(cleaned['subtitles']).isEmpty) {
        cleaned.remove('subtitles');
      }
      out.add(cleaned);
    }
    return out;
  }

  static List<Map<String, String>> _normalizeSubtitleTracks(
      Object? rawTracks) {
    if (rawTracks is! List) return <Map<String, String>>[];
    final out = <Map<String, String>>[];
    for (final raw in rawTracks) {
      final track = eMap(raw);
      final label = es(track['language']).isNotEmpty
          ? es(track['language'])
          : es(track['id']);
      final url = track['url'] is String ? es(track['url']).trim() : '';
      if (url.isEmpty) continue;
      out.add(<String, String>{
        'url': url,
        'language': (label.isEmpty ? 'en' : label).toLowerCase(),
        'name': label.isEmpty ? 'Subtitle' : label,
      });
    }
    return out;
  }

  static String _normalizeQualityLabel(String rawValue) {
    final normalized = rawValue.toLowerCase();
    if (normalized.contains('2160') || normalized.contains('4k')) {
      return '2160p';
    }
    if (normalized.contains('1080') || normalized.contains('fhd')) {
      return '1080p';
    }
    return 'Auto';
  }

  static bool _isHighValueQuality(String rawValue) =>
      _normalizeQualityLabel(rawValue) != 'Auto';

  static int _resolutionWeight(String quality) {
    final normalized = quality.toUpperCase();
    if (normalized == '2160P') return 2;
    if (normalized == '1080P') return 1;
    return 0;
  }

  EStream _toStream(Map<String, dynamic> stream) {
    final headers = <String, String>{};
    for (final entry in eMap(stream['headers']).entries) {
      headers[es(entry.key)] = es(entry.value);
    }
    final title = es(stream['title']).isNotEmpty
        ? es(stream['title'])
        : es(stream['name']);
    return EStream(
      url: es(stream['url']),
      label: title,
      quality: es(stream['quality']),
      headers: headers,
      subtitles: <ESubtitle>[
        for (final sub in eMapList(stream['subtitles']))
          ESubtitle(
            url: es(sub['url']),
            label: es(sub['name']),
            language: es(sub['language']),
          )
      ],
    );
  }

  // ---- HLS ----

  static List<Map<String, dynamic>> _extractHlsVariants(
      String masterText, String masterUrl) {
    final variants = <Map<String, dynamic>>[];
    Map<String, dynamic>? pending;
    for (final rawLine in masterText.split('\n')) {
      final line = rawLine.trim();
      if (line.startsWith('#EXT-X-STREAM-INF:')) {
        final resolution =
            RegExp(r'RESOLUTION=(\d+)x(\d+)', caseSensitive: false)
                .firstMatch(line);
        pending = <String, dynamic>{
          'height': resolution == null ? 0 : eInt(resolution.group(2)),
        };
      } else if (line.isNotEmpty && !line.startsWith('#') && pending != null) {
        variants.add(<String, dynamic>{
          'height': pending['height'],
          'url': _resolveUrl(line, masterUrl),
        });
        pending = null;
      }
    }
    return variants;
  }

  static String _resolveUrl(String url, String base) {
    if (url.startsWith('http')) return url;
    final parts = RegExp(r'^([a-z][a-z0-9+.\-]*:)//([^/?#]*)([^?#]*)',
            caseSensitive: false)
        .firstMatch(base);
    if (parts == null) throw StateError('url');
    final scheme = parts.group(1) ?? '';
    final origin = '$scheme//${parts.group(2)}';
    if (url.startsWith('//')) return '$scheme$url';
    final basePath = parts.group(3) ?? '';
    final path = url.startsWith('/')
        ? url
        : '${eSlice(basePath, 0, basePath.lastIndexOf('/') + 1)}$url';
    final tail = RegExp(r'[?#][\s\S]*$').firstMatch(path);
    final segments = path.replaceAll(RegExp(r'[?#][\s\S]*$'), '').split('/');
    final resolved = <String>[];
    for (var index = 0; index < segments.length; index++) {
      final segment = segments[index];
      final last = index == segments.length - 1;
      if (segment == '.' || segment == '..') {
        if (segment == '..' && resolved.length > 1) resolved.removeLast();
        if (last) resolved.add('');
        continue;
      }
      resolved.add(segment);
    }
    return '$origin${resolved.join('/')}${tail == null ? '' : tail.group(0)}';
  }

  // ---- base64 and utf-8 ----

  static List<int> _decodeBase64ToBytes(String encodedValue) {
    var normalized = encodedValue.replaceAll('-', '+').replaceAll('_', '/');
    while (normalized.length % 4 != 0) {
      normalized += '=';
    }
    return _decodeBase64(normalized);
  }

  static List<int> _decodeBase64(String encodedValue) {
    const alphabet =
        'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/';
    var data = encodedValue.replaceAll(RegExp(r'[\t\n\f\r ]'), '');
    if (data.length % 4 == 0) data = data.replaceAll(RegExp(r'==?$'), '');
    if (data.length % 4 == 1 || RegExp(r'[^A-Za-z0-9+/]').hasMatch(data)) {
      throw FormatException('base64');
    }
    final bytes = <int>[];
    var buffer = 0;
    var bits = 0;
    for (var i = 0; i < data.length; i++) {
      buffer = (buffer << 6) | alphabet.indexOf(data[i]);
      bits += 6;
      if (bits >= 8) {
        bits -= 8;
        bytes.add((buffer >> bits) & 255);
        buffer &= (1 << bits) - 1;
      }
    }
    return bytes;
  }

  static String _decodeUtf8(List<int> byteArray) {
    final buffer = StringBuffer();
    var i = byteArray.length >= 3 &&
            byteArray[0] == 239 &&
            byteArray[1] == 187 &&
            byteArray[2] == 191
        ? 3
        : 0;
    while (i < byteArray.length) {
      final first = byteArray[i++];
      final extra = first >= 194 && first <= 223
          ? 1
          : first >= 224 && first <= 239
              ? 2
              : first >= 240 && first <= 244
                  ? 3
                  : 0;
      if (first < 128) {
        buffer.writeCharCode(first);
        continue;
      }
      if (extra == 0) {
        buffer.writeCharCode(0xFFFD);
        continue;
      }
      var point = first & (63 >> extra);
      var valid = true;
      for (var k = 0; k < extra; k++) {
        if (i + k >= byteArray.length) {
          valid = false;
          break;
        }
        final next = byteArray[i + k];
        if ((next & 192) != 128) {
          valid = false;
          break;
        }
        point = (point << 6) | (next & 63);
      }
      final floor = extra == 1 ? 128 : extra == 2 ? 2048 : 65536;
      if (!valid ||
          point < floor ||
          point > 1114111 ||
          (point >= 55296 && point <= 57343)) {
        buffer.writeCharCode(0xFFFD);
        continue;
      }
      i += extra;
      if (point >= 65536) {
        final shifted = point - 65536;
        buffer.writeCharCode(55296 + (shifted >> 10));
        buffer.writeCharCode(56320 + (shifted & 1023));
      } else {
        buffer.writeCharCode(point);
      }
    }
    return buffer.toString();
  }
}

class _SealedSession {
  _SealedSession({
    required this.body,
    required this.responseKey,
    required this.aad,
  });

  final List<int> body;
  final List<int> responseKey;
  final List<int> aad;
}

// ---- AES-GCM, as the source implements it ----

class _AesKeySchedule {
  _AesKeySchedule(this.roundWords, this.rounds);

  final List<List<int>> roundWords;
  final int rounds;
}

final List<int> _aesSbox = _buildSbox();

int _rotateLeft8(int value, int shift) =>
    ((value << shift) | (value >> (8 - shift))) & 255;

int _xtime(int x) => ((x << 1) ^ ((x & 128) != 0 ? 27 : 0)) & 255;

List<int> _buildSbox() {
  final box = List<int>.filled(256, 0);
  var p = 1;
  var q = 1;
  do {
    p = (p ^ (p << 1) ^ ((p & 128) != 0 ? 27 : 0)) & 255;
    q = (q ^ (q << 1)) & 255;
    q = (q ^ (q << 2)) & 255;
    q = (q ^ (q << 4)) & 255;
    if ((q & 128) != 0) q ^= 9;
    box[p] = (q ^
            _rotateLeft8(q, 1) ^
            _rotateLeft8(q, 2) ^
            _rotateLeft8(q, 3) ^
            _rotateLeft8(q, 4) ^
            99) &
        255;
  } while (p != 1);
  box[0] = 99;
  return box;
}

List<int> _rotateWord(List<int> word) =>
    <int>[word[1], word[2], word[3], word[0]];

List<int> _substituteWord(List<int> word) =>
    <int>[for (final byte in word) _aesSbox[byte]];

_AesKeySchedule _expandAesKeySchedule(List<int> rawKey) {
  final keyWords = rawKey.length ~/ 4;
  final rounds = keyWords + 6;
  final roundWords = List<List<int>>.generate(
      4 * (rounds + 1), (_) => <int>[0, 0, 0, 0]);
  for (var i = 0; i < keyWords; i++) {
    roundWords[i] = <int>[
      rawKey[i * 4],
      rawKey[i * 4 + 1],
      rawKey[i * 4 + 2],
      rawKey[i * 4 + 3],
    ];
  }
  var rcon = 1;
  for (var i = keyWords; i < roundWords.length; i++) {
    var temp = List<int>.from(roundWords[i - 1]);
    if (i % keyWords == 0) {
      temp = _substituteWord(_rotateWord(temp));
      temp[0] ^= rcon;
      rcon = _xtime(rcon);
    } else if (keyWords > 6 && i % keyWords == 4) {
      temp = _substituteWord(temp);
    }
    final prev = roundWords[i - keyWords];
    roundWords[i] = <int>[
      prev[0] ^ temp[0],
      prev[1] ^ temp[1],
      prev[2] ^ temp[2],
      prev[3] ^ temp[3],
    ];
  }
  return _AesKeySchedule(roundWords, rounds);
}

void _xorRoundKey(
    List<int> state, _AesKeySchedule schedule, int roundIndex) {
  for (var col = 0; col < 4; col++) {
    final word = schedule.roundWords[roundIndex * 4 + col];
    final offset = col * 4;
    for (var i = 0; i < 4; i++) {
      state[offset + i] ^= word[i];
    }
  }
}

void _mixSingleColumn(List<int> state, int offset) {
  final b0 = state[offset];
  final b1 = state[offset + 1];
  final b2 = state[offset + 2];
  final b3 = state[offset + 3];
  state[offset] = _xtime(b0) ^ (_xtime(b1) ^ b1) ^ b2 ^ b3;
  state[offset + 1] = b0 ^ _xtime(b1) ^ (_xtime(b2) ^ b2) ^ b3;
  state[offset + 2] = b0 ^ b1 ^ _xtime(b2) ^ (_xtime(b3) ^ b3);
  state[offset + 3] = (_xtime(b0) ^ b0) ^ b1 ^ b2 ^ _xtime(b3);
}

void _subBytesShiftRows(List<int> state) {
  for (var i = 0; i < 16; i++) {
    state[i] = _aesSbox[state[i]];
  }
  final shifted = <int>[
    state[0], state[5], state[10], state[15],
    state[4], state[9], state[14], state[3],
    state[8], state[13], state[2], state[7],
    state[12], state[1], state[6], state[11],
  ];
  for (var i = 0; i < 16; i++) {
    state[i] = shifted[i];
  }
}

List<int> _aesEncryptBlock(List<int> plainBlock, _AesKeySchedule schedule) {
  final state = List<int>.from(plainBlock);
  _xorRoundKey(state, schedule, 0);
  for (var round = 1; round < schedule.rounds; round++) {
    _subBytesShiftRows(state);
    for (var i = 0; i < 16; i += 4) {
      _mixSingleColumn(state, i);
    }
    _xorRoundKey(state, schedule, round);
  }
  _subBytesShiftRows(state);
  _xorRoundKey(state, schedule, schedule.rounds);
  return state;
}

List<int> _ghashFieldMultiply(List<int> x, List<int> y) {
  final product = <int>[0, 0, 0, 0];
  final shifted = List<int>.from(x);
  for (var bit = 0; bit < 128; bit++) {
    if (((eUint32(y[bit >> 5]) >> (31 - (bit & 31))) & 1) == 1) {
      for (var i = 0; i < 4; i++) {
        product[i] = eUint32(product[i] ^ shifted[i]);
      }
    }
    final lowBit = shifted[3] & 1;
    shifted[3] = eUint32((eUint32(shifted[3]) >> 1) | (shifted[2] << 31));
    shifted[2] = eUint32((eUint32(shifted[2]) >> 1) | (shifted[1] << 31));
    shifted[1] = eUint32((eUint32(shifted[1]) >> 1) | (shifted[0] << 31));
    shifted[0] = eUint32(shifted[0]) >> 1;
    if (lowBit == 1) shifted[0] = eUint32(shifted[0] ^ 3774873600);
  }
  return product;
}

List<int> _convertBytesToWords(List<int> byteArray) {
  final words = <int>[];
  for (var i = 0; i < 4; i++) {
    final at = i * 4;
    int byteAt(int index) => index < byteArray.length ? byteArray[index] : 0;
    words.add(eUint32((byteAt(at) << 24) |
        (byteAt(at + 1) << 16) |
        (byteAt(at + 2) << 8) |
        byteAt(at + 3)));
  }
  return words;
}

List<int> _convertWordsToBytes(List<int> words) {
  final bytes = <int>[];
  for (var i = 0; i < 4; i++) {
    bytes.add((eUint32(words[i]) >> 24) & 255);
    bytes.add((eUint32(words[i]) >> 16) & 255);
    bytes.add((eUint32(words[i]) >> 8) & 255);
    bytes.add(eUint32(words[i]) & 255);
  }
  return bytes;
}

List<int> _ghashProcessBlocks(
    List<int> accumulatedHash, List<int> hashSubkey, List<int> dataBlock) {
  var accumulated = accumulatedHash;
  for (var i = 0; i < dataBlock.length; i += 16) {
    final block = <int>[];
    for (var j = 0; j < 16; j++) {
      block.add(i + j < dataBlock.length ? dataBlock[i + j] : 0);
    }
    final blockBuffer = _convertBytesToWords(block);
    accumulated = _ghashFieldMultiply(<int>[
      eUint32(accumulated[0] ^ blockBuffer[0]),
      eUint32(accumulated[1] ^ blockBuffer[1]),
      eUint32(accumulated[2] ^ blockBuffer[2]),
      eUint32(accumulated[3] ^ blockBuffer[3]),
    ], hashSubkey);
  }
  return accumulated;
}

List<int> _incrementCounter(List<int> counterBlock) {
  final incremented = List<int>.from(counterBlock);
  for (var i = 15; i >= 12; i--) {
    incremented[i] = (incremented[i] + 1) & 255;
    if (incremented[i] != 0) break;
  }
  return incremented;
}

bool _timingSafeByteEqual(List<int> a, List<int> b) {
  var mismatch = 0;
  for (var i = 0; i < a.length; i++) {
    mismatch |= a[i] ^ b[i];
  }
  return mismatch == 0;
}

List<int> _aesGcmDecrypt(
    List<int> ciphertext, List<int> encryptionKey, List<int> initVector,
    List<int> additionalAuthData) {
  if (initVector.length != 12 || ciphertext.length < 16) {
    throw StateError('Invalid AES-GCM input');
  }
  final keySchedule = _expandAesKeySchedule(encryptionKey);
  final hashSubkey = _convertBytesToWords(
      _aesEncryptBlock(List<int>.filled(16, 0), keySchedule));
  final counterJ0 = <int>[...initVector, 0, 0, 0, 1];
  final ciphertextBody = ciphertext.sublist(0, ciphertext.length - 16);
  final authTag = ciphertext.sublist(ciphertext.length - 16);
  var ghashAccumulator = <int>[0, 0, 0, 0];
  ghashAccumulator =
      _ghashProcessBlocks(ghashAccumulator, hashSubkey, additionalAuthData);
  ghashAccumulator =
      _ghashProcessBlocks(ghashAccumulator, hashSubkey, ciphertextBody);
  final aadBitLength = additionalAuthData.length * 8;
  final dataBitLength = ciphertextBody.length * 8;
  final lengthBlock = _convertWordsToBytes(<int>[
    aadBitLength ~/ 4294967296,
    aadBitLength % 4294967296,
    dataBitLength ~/ 4294967296,
    dataBitLength % 4294967296,
  ]);
  ghashAccumulator =
      _ghashProcessBlocks(ghashAccumulator, hashSubkey, lengthBlock);
  final ghashResult = _convertWordsToBytes(ghashAccumulator);
  final encryptedCounter = _aesEncryptBlock(counterJ0, keySchedule);
  final expectedAuthTag = <int>[
    for (var i = 0; i < 16; i++) encryptedCounter[i] ^ ghashResult[i]
  ];
  if (!_timingSafeByteEqual(authTag, expectedAuthTag)) {
    throw StateError('aes-gcm: invalid tag');
  }
  final plaintextOut = <int>[];
  var counter = _incrementCounter(counterJ0);
  for (var offset = 0; offset < ciphertextBody.length; offset += 16) {
    final keystream = _aesEncryptBlock(counter, keySchedule);
    final remaining = ciphertextBody.length - offset;
    final chunkLength = 16 < remaining ? 16 : remaining;
    for (var j = 0; j < chunkLength; j++) {
      plaintextOut.add(ciphertextBody[offset + j] ^ keystream[j]);
    }
    counter = _incrementCounter(counter);
  }
  return plaintextOut;
}
