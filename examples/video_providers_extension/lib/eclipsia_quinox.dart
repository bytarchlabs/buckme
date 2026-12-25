// VidNest, ported from the Eclipsia CloudStream source `quinox.js`.
//
// Six VidNest server paths answer a per-title payload. The payload is usually
// AES-GCM ciphertext signed with a nonce, so the port carries the original's
// SHA-256 and AES block routines; streams, quality hints and subtitles are
// pulled from the decrypted JSON, availability-checked, grouped and ranked.

import 'dart:convert';
import 'dart:math' as math;

import 'eclipsia_framework.dart';

class QuinoxSource extends ESiteSource {
  @override
  String get id => 'quinox';

  @override
  String get name => 'Quinox.';

  @override
  String get siteUrl => 'https://vidnest.fun';

  @override
  Future<List<EStream>> streams(EQuery query) =>
      guard(() => _QuinoxRun(query).run());
}

const String _baseUrl = 'https://vidnest.fun';
const String _apiBase = 'https://promox.vidnest.fun';
const String _userAgent =
    'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 '
    '(KHTML, like Gecko) Chrome/157.0.0.0 Safari/537.36';

class _Server {
  const _Server(this.path, this.displayName);

  final String path;
  final String displayName;
}

const List<_Server> _servers = <_Server>[
  _Server('flixhq', 'Beta'),
  _Server('yflix', 'Catflix'),
  _Server('rogflix', 'Filxer'),
  _Server('vidzee', 'Gama'),
  _Server('ophim', 'Lamda'),
  _Server('primesrc', 'Prime'),
];

const Map<String, String> _langLabels = <String, String>{
  'original': 'Original Audio',
  'latin american spanish': 'Espa\u00f1ol [Latino]',
  'brazilian portuguese': 'Portugu\u00eas [Brasil]',
};

class _ApiQuery {
  _ApiQuery({
    required this.id,
    required this.isMovie,
    required this.type,
    required this.season,
    required this.episode,
  });

  final String id;
  final bool isMovie;
  final String type;
  final int season;
  final int episode;
  bool checked = false;
  bool dead = false;
}

class _Candidate {
  _Candidate({
    required this.url,
    required this.label,
    required this.groupKey,
    required this.quality,
    required this.headers,
    required this.isOriginalAudio,
    required this.rank,
  });

  final String url;
  final String label;
  final String groupKey;
  final String quality;
  final Map<String, String> headers;
  final bool isOriginalAudio;
  final int rank;

  bool isUnverified = false;
  String playlistText = '';
  int totalBytes = 0;
  int bandwidth = 0;
  String videoCodec = '';
  String audioCodec = '';
  int sizeBytes = 0;
}

class _QuinoxRun {
  _QuinoxRun(this.request);

  final EQuery request;

  static final math.Random _random = math.Random();
  static const String _nonceAlphabet =
      'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/';

  static final List<int> _primes = _makePrimes();
  static final List<int> _sha256K = <int>[
    for (final prime in _primes)
      eInt32((math.pow(prime, 1 / 3) * 4294967296).toInt())
  ];
  static final List<int> _sha256Init = <int>[
    for (final prime in _primes.take(8))
      eInt32((math.pow(prime, 0.5) * 4294967296).toInt())
  ];
  static List<int>? _aesSboxCache;

  Future<List<EStream>> run() async {
    final apiQuery = _buildQuery();
    if (apiQuery == null) return const <EStream>[];

    final runtimeFuture = _fetchRuntimeMinutes(apiQuery);
    final serverResults =
        await eRunAll<Map<String, dynamic>>(_servers, (raw) {
      return _makeLookup(raw as _Server, apiQuery);
    });
    final runtimeMinutes = await runtimeFuture;

    final candidates = _gather(serverResults);
    if (candidates.isEmpty) return const <EStream>[];
    final subtitles = _collectSubtitles(serverResults);
    final checks = await eRunAll<Map<String, dynamic>>(candidates, (raw) {
      return _checkStreamAvailability(raw as _Candidate);
    });
    return _toStreams(_select(candidates, checks, runtimeMinutes), subtitles);
  }

  _ApiQuery? _buildQuery() {
    final id = request.tmdbId;
    if (!RegExp(r'^\d+$').hasMatch(id)) return null;
    var type = request.mediaType.toLowerCase().trim();
    if (type == 'series' || type == 'show' || type == 'other') type = 'tv';
    if (type != 'movie' && type != 'tv') return null;
    if (type == 'tv' && (request.season <= 0 || request.episode <= 0)) {
      return null;
    }
    return _ApiQuery(
      id: id,
      isMovie: type == 'movie',
      type: type,
      season: request.season,
      episode: request.episode,
    );
  }

  // ---- servers and payloads ----

  Future<Map<String, dynamic>?> _makeLookup(
      _Server server, _ApiQuery query) async {
    if (query.dead) return <String, dynamic>{'server': server, 'payload': null};
    final payload = await _fetchServerResponse(server, query);
    return <String, dynamic>{'server': server, 'payload': payload};
  }

  Future<Map<String, dynamic>?> _fetchServerResponse(
      _Server server, _ApiQuery query) async {
    final resourcePath = query.isMovie
        ? '/${server.path}/movie/${query.id}'
        : '/${server.path}/tv/${query.id}/${query.season}/${query.episode}';
    final first = !query.checked;
    query.checked = true;
    final response = await eHttp(
      '$_apiBase$resourcePath?_n=${_generateNonce()}',
      headers: <String, String>{
        'User-Agent': _userAgent,
        'Referer': '$_baseUrl/',
        'Origin': _baseUrl,
      },
    );
    final status = eInt(response['status']);
    final ok = status >= 200 && status < 300;
    if (response.isEmpty && first) query.dead = true;
    if (response.isEmpty || !ok) return null;
    dynamic payload;
    try {
      payload = jsonDecode(es(response['body']));
    } catch (_) {
      payload = null;
    }
    dynamic decoded;
    try {
      final map = eMap(payload);
      if (payload != null && eDouble(map['v']) == 2 && map['d'] is String) {
        decoded = jsonDecode(_decryptResponse(es(map['d']), es(map['n'])));
      } else {
        decoded = payload;
      }
    } catch (_) {
      decoded = null;
    }
    return decoded is Map ? eMap(decoded) : null;
  }

  static String _generateNonce() {
    final buffer = StringBuffer();
    for (var i = 0; i < 22; i++) {
      buffer.write(_nonceAlphabet[(_random.nextDouble() * 62).floor()]);
    }
    return buffer.toString();
  }

  static List<Map<String, dynamic>> _extractStreamEntries(
      Map<String, dynamic> payload) {
    final sharedHeaders =
        payload['headers'] is Map ? eMap(payload['headers']) : <String, dynamic>{};
    final sources = <dynamic>[
      if (eTruthy(payload['url']))
        <String, dynamic>{'url': payload['url'], 'quality': payload['quality']},
      ...eList(payload['streams']),
      ...eList(payload['sources']),
      if (payload['data'] is Map &&
          eMap(payload['data'])['stream'] is Map &&
          eTruthy(eMap(eMap(payload['data'])['stream'])['playlist']))
        <String, dynamic>{
          'url': eMap(eMap(payload['data'])['stream'])['playlist']
        },
    ];
    final out = <Map<String, dynamic>>[];
    for (final raw in sources) {
      final source = eMap(raw);
      if (raw == null || !eTruthy(source['url'])) continue;
      out.add(<String, dynamic>{
        'url': es(source['url']),
        'language': es(source['language']),
        'qualityHint': es(source['quality']),
        'headers': raw is Map && source['headers'] is Map
            ? eMap(source['headers'])
            : sharedHeaders,
      });
    }
    return out;
  }

  // ---- quality and candidates ----

  static String _detectQuality(String text) {
    final value = text;
    if (RegExp(r'\b(4k|2160p?)\b', caseSensitive: false).hasMatch(value)) {
      return '2160p';
    }
    final match =
        RegExp(r'\b(1080|720|480|360)p?\b', caseSensitive: false).firstMatch(value);
    return match != null ? '${match.group(1)}p' : 'Auto';
  }

  static int _rankOf(String quality) {
    if (quality == '2160p') return 3;
    if (quality == '1080p') return 2;
    if (quality == 'Auto') return 1;
    return 0;
  }

  _Candidate? _toCandidate(Map<String, dynamic> entry, _Server server) {
    final quality = _detectQuality('${entry['qualityHint']} ${entry['url']}');
    final rank = _rankOf(quality);
    final language = es(entry['language']).trim();
    final languageKey = language.toLowerCase();
    if (rank == 0 || (quality == 'Auto' && language.isEmpty)) return null;
    final label = <String>[
      'VidNest',
      server.displayName,
      _langLabels[languageKey] ?? language,
    ].where((part) => part.isNotEmpty).join(' \u2022 ');
    return _Candidate(
      url: es(entry['url']),
      label: label,
      groupKey: language.isNotEmpty
          ? '${server.displayName}|$languageKey'
          : '${server.displayName}||${entry['url']}',
      quality: quality,
      headers: _sanitizeHeaders(eMap(entry['headers'])),
      isOriginalAudio: language.isEmpty || languageKey == 'original',
      rank: rank,
    );
  }

  static Map<String, String> _sanitizeHeaders(Map<String, dynamic> rawHeaders) {
    final headers = <String, String>{};
    rawHeaders.forEach((rawName, value) {
      final name = rawName.trim();
      if (name.isEmpty || value == null || value is Map || value is List) return;
      if (RegExp(r'^(connection|accept|accept-encoding|host|content-length|range)$',
              caseSensitive: false)
          .hasMatch(name)) {
        return;
      }
      final normalizedValue = es(value).trim();
      if (normalizedValue.isNotEmpty) headers[name] = normalizedValue;
    });
    if (headers.containsKey('Origin')) {
      headers['Origin'] = headers['Origin']!.replaceFirst(RegExp(r'/+$'), '');
    }
    if (!headers.containsKey('User-Agent')) {
      headers['User-Agent'] = _userAgent;
    }
    return headers;
  }

  List<_Candidate> _gather(List<Map<String, dynamic>?> serverResults) {
    final candidates = <_Candidate>[];
    for (final result in serverResults) {
      if (result == null || result['payload'] == null) continue;
      final server = result['server'] as _Server;
      final entries = _extractStreamEntries(eMap(result['payload']));
      for (final entry in entries.take(6)) {
        final url = es(entry['url']);
        if (!RegExp(r'^https?:', caseSensitive: false).hasMatch(url)) continue;
        if (RegExp(r'/embed[/.]|embed\.php', caseSensitive: false)
            .hasMatch(url)) {
          continue;
        }
        final candidate = _toCandidate(entry, server);
        if (candidate != null) candidates.add(candidate);
      }
    }
    return candidates;
  }

  // ---- availability ----

  Future<Map<String, dynamic>> _checkStreamAvailability(
      _Candidate candidate) async {
    final headers = <String, String>{...candidate.headers};
    final isPlaylist =
        RegExp(r'\.m3u8(\?|$)', caseSensitive: false).hasMatch(candidate.url);
    if (!isPlaylist) headers['Range'] = 'bytes=0-2047';

    final response = await eHttp(candidate.url, headers: headers);
    if (response.isEmpty) return <String, dynamic>{'verdict': 'unknown'};

    final status = eInt(response['status']);
    final text = es(response['body']);
    final trimmed = text
        .replaceFirst(RegExp(r'^\uFEFF'), '')
        .replaceFirst(RegExp(r'^\s+'), '');
    final bodyStart =
        trimmed.length > 600 ? trimmed.substring(0, 600) : trimmed;

    if (status == 200 || status == 206) {
      if (RegExp(r'^#EXTM3U').hasMatch(bodyStart)) {
        return <String, dynamic>{'verdict': 'ok', 'playlistText': text};
      }
      if (RegExp(r'<MPD[\s>]', caseSensitive: false).hasMatch(bodyStart)) {
        return <String, dynamic>{'verdict': 'ok'};
      }
      if (RegExp(r'^<(!doctype|html|head|body)', caseSensitive: false)
          .hasMatch(bodyStart)) {
        return <String, dynamic>{'verdict': 'dead'};
      }
      final rangeMatch = RegExp(r'/(\d+)\s*$')
          .firstMatch(_headerOf(response, 'content-range'));
      final contentLength = _headerOf(response, 'content-length');
      final totalBytes = rangeMatch != null
          ? int.tryParse(rangeMatch.group(1) ?? '') ?? 0
          : status == 200 && RegExp(r'^\d+$').hasMatch(contentLength)
              ? int.tryParse(contentLength) ?? 0
              : 0;
      return <String, dynamic>{'verdict': 'ok', 'totalBytes': totalBytes};
    }
    if (status == 0) {
      final statusText = es(response['statusText']);
      return <String, dynamic>{
        'verdict': RegExp(
                r'host lookup|ENOTFOUND|getaddrinfo|No address|unreachable',
                caseSensitive: false)
            .hasMatch(statusText)
            ? 'dead'
            : 'unknown'
      };
    }
    return <String, dynamic>{
      'verdict': <int>[401, 403, 426, 427, 429].contains(status)
          ? 'unknown'
          : 'dead'
    };
  }

  static String _headerOf(Map<String, dynamic> response, String name) {
    final raw = response['headers'];
    if (raw is Map) {
      for (final entry in raw.entries) {
        if (es(entry.key).toLowerCase() == name.toLowerCase()) {
          return es(entry.value);
        }
      }
    }
    return '';
  }

  // ---- selection and labels ----

  List<_Candidate> _select(List<_Candidate> candidates,
      List<Map<String, dynamic>?> checks, int runtimeMinutes) {
    final bestPerGroup = <String, _Candidate>{};
    for (var index = 0; index < candidates.length; index++) {
      final candidate = candidates[index];
      final check = index < checks.length && checks[index] != null
          ? checks[index]!
          : <String, dynamic>{'verdict': 'unknown'};
      if (es(check['verdict']) == 'dead') continue;
      final playlistText = es(check['playlistText']);
      if (playlistText.isNotEmpty) candidate.playlistText = playlistText;
      final totalBytes = eInt(check['totalBytes']);
      if (totalBytes != 0) candidate.totalBytes = totalBytes;
      candidate.isUnverified = es(check['verdict']) == 'unknown';
      final variant = _pickBestVariant(candidate.playlistText);
      candidate.bandwidth = variant.bandwidth;
      candidate.videoCodec = variant.videoCodec;
      candidate.audioCodec = variant.audioCodec;
      candidate.sizeBytes = candidate.totalBytes != 0
          ? candidate.totalBytes
          : candidate.bandwidth != 0 && runtimeMinutes != 0
              ? (candidate.bandwidth * runtimeMinutes * 60) ~/ 8
              : 0;

      final current = bestPerGroup[candidate.groupKey];
      if (current == null ||
          (current.isUnverified && !candidate.isUnverified) ||
          (current.isUnverified == candidate.isUnverified &&
              candidate.sizeBytes > current.sizeBytes)) {
        bestPerGroup[candidate.groupKey] = candidate;
      }
    }

    final winners = bestPerGroup.values.toList();
    final verified =
        winners.where((candidate) => !candidate.isUnverified).toList();
    final keptUncertain = winners
        .where((candidate) => candidate.isUnverified)
        .take(math.max(0, 3 - math.min(verified.length, 2)))
        .toList();
    return _sortStable(verified + keptUncertain, (first, second) {
      final byVerified = _flag(first.isUnverified) - _flag(second.isUnverified);
      if (byVerified != 0) return byVerified;
      final byAuto = _flag(first.quality == 'Auto') - _flag(second.quality == 'Auto');
      if (byAuto != 0) return byAuto;
      final byOriginal =
          _flag(second.isOriginalAudio) - _flag(first.isOriginalAudio);
      if (byOriginal != 0) return byOriginal;
      return second.rank - first.rank;
    });
  }

  static int _flag(bool value) => value ? 1 : 0;

  static List<T> _sortStable<T>(List<T> items, int Function(T, T) compare) {
    final decorated = <MapEntry<int, T>>[
      for (var index = 0; index < items.length; index++)
        MapEntry(index, items[index])
    ];
    decorated.sort((first, second) {
      final result = compare(first.value, second.value);
      return result != 0 ? result : first.key - second.key;
    });
    return <T>[for (final entry in decorated) entry.value];
  }

  List<EStream> _toStreams(
      List<_Candidate> ordered, List<ESubtitle> subtitles) {
    final seenUrls = <String>{};
    final streams = <EStream>[];
    for (final candidate in ordered) {
      if (!seenUrls.add(candidate.url)) continue;
      // The original prepends an invisible zero-width sort prefix on the
      // phone build; the label text is kept without it.
      streams.add(EStream(
        url: candidate.url,
        label: candidate.label,
        quality: candidate.quality,
        headers: candidate.headers,
        subtitles: subtitles,
      ));
    }
    return streams;
  }

  // ---- subtitles ----

  static List<ESubtitle> _collectSubtitles(
      List<Map<String, dynamic>?> serverResults) {
    final subtitles = <ESubtitle>[];
    final seen = <String>{};
    const order = <String>[
      'English', 'Hindi', 'Urdu', 'Arabic', 'Bengali', 'Tamil', 'Telugu',
      'Malayalam', 'Indonesian', 'Malay', 'Spanish', 'French', 'Portuguese',
      'Brazilian', 'Turkish',
    ];
    for (final result in serverResults) {
      if (result == null || result['payload'] == null) continue;
      final payload = eMap(result['payload']);
      for (final raw in eList(payload['subtitles'])) {
        final subtitle = eMap(raw);
        final url = es(subtitle['url']);
        if (url.isEmpty || !RegExp(r'^https?:', caseSensitive: false).hasMatch(url)) {
          continue;
        }
        final language = es(subtitle['lang']).isNotEmpty
            ? es(subtitle['lang'])
            : es(subtitle['label']).isNotEmpty
                ? es(subtitle['label'])
                : 'Subtitle';
        final cleaned =
            language.replaceFirst(RegExp(r'\s+\d+$'), '').trim();
        if (!seen.add(cleaned)) continue;
        subtitles.add(ESubtitle(
          url: url,
          label: cleaned,
          language: cleaned,
        ));
      }
    }
    int subtitleRank(String language) {
      final index = order.indexOf(language);
      return index < 0 ? 99 : index;
    }

    final sorted = _sortStable(subtitles,
        (first, second) => subtitleRank(first.language) - subtitleRank(second.language));
    return sorted.take(15).toList();
  }

  // ---- runtime ----

  Future<int> _fetchRuntimeMinutes(_ApiQuery query) async {
    const apiKey = '439c478a771f35c05022f9feabcca01c';
    Future<Map<String, dynamic>> fetchTmdb(String path) async {
      final data = await eFetchJson(
        'https://api.themoviedb.org/3$path?api_key=$apiKey&language=en-US',
        headers: <String, String>{'User-Agent': _userAgent},
      );
      return eMap(data);
    }

    if (query.isMovie) {
      final movie = await fetchTmdb('/movie/${query.id}');
      return eInt(movie['runtime']);
    }
    final episodeData =
        await fetchTmdb('/tv/${query.id}/season/${query.season}/episode/${query.episode}');
    if (eTruthy(episodeData['runtime'])) return eInt(episodeData['runtime']);
    final show = await fetchTmdb('/tv/${query.id}');
    final times = eList(show['episode_run_time']);
    return times.isNotEmpty ? eInt(times[0]) : 0;
  }

  // ---- HLS variant picking ----

  static _Variant _pickBestVariant(String playlistText) {
    var best = _Variant(0, '', '');
    final pattern = RegExp(r'#EXT-X-STREAM-INF:([^\r\n]*)');
    for (final match in pattern.allMatches(playlistText)) {
      final line = match.group(1) ?? '';
      final bandwidthMatch = RegExp(r'BANDWIDTH=(\d+)').firstMatch(line);
      final bandwidth =
          bandwidthMatch != null ? int.tryParse(bandwidthMatch.group(1) ?? '') ?? 0 : 0;
      if (bandwidth <= best.bandwidth) continue;
      final codecsMatch = RegExp(r'CODECS="([^"]*)"').firstMatch(line);
      final codecs = codecsMatch != null
          ? (codecsMatch.group(1) ?? '').split(',')
          : const <String>[];
      best = _Variant(
        bandwidth,
        _labelCodec(codecs, const <List<String>>[
          <String>['hvc1', 'H.265'],
          <String>['hev1', 'H.265'],
          <String>['avc1', 'H.264'],
          <String>['avc3', 'H.264'],
          <String>['av01', 'AV1'],
          <String>['vp09', 'VP9'],
        ]),
        _labelCodec(codecs, const <List<String>>[
          <String>['mp4a', 'AAC'],
          <String>['ac-3', 'AC3'],
          <String>['ec-3', 'EAC3'],
          <String>['opus', 'Opus'],
        ]),
      );
    }
    return best;
  }

  static String _labelCodec(List<String> codecs, List<List<String>> labels) {
    for (final rawCodec in codecs) {
      final codec = rawCodec.trim().toLowerCase();
      for (final label in labels) {
        if (codec.startsWith(label[0])) return label[1];
      }
    }
    return '';
  }

  // ---- 32-bit helpers (JS bitwise semantics) ----

  static int _ushr(int value, int count) => (value & 0xffffffff) >> count;

  static int _rotr(int value, int count) =>
      eInt32(_ushr(value, count) | (value << (32 - count)));

  static List<int> _makePrimes() {
    final primes = <int>[];
    for (var n = 2; primes.length < 64; n++) {
      var prime = true;
      for (final candidate in primes) {
        if (n % candidate == 0) {
          prime = false;
          break;
        }
      }
      if (prime) primes.add(n);
    }
    return primes;
  }

  // ---- SHA-256 ----

  static List<int> _sha256(List<int> input) {
    final message = List<int>.from(input)..add(0x80);
    while (message.length % 64 != 56) {
      message.add(0);
    }
    final bitLength = input.length * 8;
    message.addAll(<int>[
      0, 0, 0, 0,
      (bitLength >> 24) & 255,
      (bitLength >> 16) & 255,
      (bitLength >> 8) & 255,
      bitLength & 255,
    ]);

    final schedule = List<int>.filled(64, 0);
    var hash = List<int>.from(_sha256Init);

    for (var offset = 0; offset < message.length; offset += 64) {
      for (var i = 0; i < 64; i++) {
        if (i < 16) {
          schedule[i] = eInt32(
              (message[offset + 4 * i] << 24) |
                  (message[offset + 4 * i + 1] << 16) |
                  (message[offset + 4 * i + 2] << 8) |
                  message[offset + 4 * i + 3]);
        } else {
          final sigma0 = _rotr(schedule[i - 15], 7) ^
              _rotr(schedule[i - 15], 18) ^
              _ushr(schedule[i - 15], 3);
          final sigma1 = _rotr(schedule[i - 2], 17) ^
              _rotr(schedule[i - 2], 19) ^
              _ushr(schedule[i - 2], 10);
          schedule[i] =
              eInt32(schedule[i - 16] + sigma0 + schedule[i - 7] + sigma1);
        }
      }
      var state = List<int>.from(hash);
      for (var i = 0; i < 64; i++) {
        final a = state[0];
        final b = state[1];
        final c = state[2];
        final d = state[3];
        final e = state[4];
        final f = state[5];
        final g = state[6];
        final h = state[7];
        final temp1 = eInt32(h +
            (_rotr(e, 6) ^ _rotr(e, 11) ^ _rotr(e, 25)) +
            ((e & f) ^ (~e & g)) +
            _sha256K[i] +
            schedule[i]);
        final temp2 = eInt32(
            (_rotr(a, 2) ^ _rotr(a, 13) ^ _rotr(a, 22)) +
                ((a & b) ^ (a & c) ^ (b & c)));
        state = <int>[
          eInt32(temp1 + temp2),
          a,
          b,
          c,
          eInt32(d + temp1),
          e,
          f,
          g,
        ];
      }
      final previous = state;
      hash = <int>[
        for (var index = 0; index < hash.length; index++)
          eInt32(hash[index] + previous[index])
      ];
    }

    final digest = <int>[];
    for (final value in hash) {
      digest.addAll(<int>[
        _ushr(value, 24) & 255,
        _ushr(value, 16) & 255,
        _ushr(value, 8) & 255,
        value & 255,
      ]);
    }
    return digest;
  }

  // ---- AES ----

  static int _xtime(int value) =>
      ((value << 1) ^ ((value & 0x80) != 0 ? 0x11b : 0)) & 255;

  static List<int> _aesSbox() {
    final cached = _aesSboxCache;
    if (cached != null) return cached;
    final exponents = List<int>.filled(256, 0);
    final logarithms = List<int>.filled(256, 0);
    var value = 1;
    for (var i = 0; i < 256; i++) {
      exponents[i] = value;
      logarithms[value] = i;
      value ^= _xtime(value);
    }
    final table = <int>[];
    for (var index = 0; index < exponents.length; index++) {
      var inverse = index == 0 ? 0 : exponents[255 - logarithms[index]];
      var result = inverse;
      for (var rotation = 0; rotation < 4; rotation++) {
        inverse = ((inverse << 1) | (inverse >> 7)) & 255;
        result ^= inverse;
      }
      table.add(result ^ 0x63);
    }
    _aesSboxCache = table;
    return table;
  }

  static List<int> _expandAesKey(List<int> key) {
    final sbox = _aesSbox();
    final roundKeys = List<int>.from(key);
    var roundConstant = 1;
    for (var i = 32; i < 240; i += 4) {
      var word = roundKeys.sublist(i - 4, i);
      if (i % 32 == 0) {
        word = <int>[word[1], word[2], word[3], word[0]]
            .map((byte) => sbox[byte])
            .toList();
        word[0] ^= roundConstant;
        roundConstant = _xtime(roundConstant);
      } else if (i % 32 == 16) {
        word = word.map((byte) => sbox[byte]).toList();
      }
      for (var k = 0; k < 4; k++) {
        roundKeys.add(roundKeys[i - 32 + k] ^ word[k]);
      }
    }
    return roundKeys;
  }

  static int _mixColumnByte(List<int> shifted, int i) {
    final base = i - (i % 4);
    int at(int offset) => shifted[base + ((i % 4) + offset) % 4];
    return _xtime(at(0)) ^ _xtime(at(1)) ^ at(1) ^ at(2) ^ at(3);
  }

  static List<int> _encryptAesBlock(List<int> roundKeys, List<int> input) {
    final sbox = _aesSbox();
    var state = <int>[
      for (var i = 0; i < input.length; i++) input[i] ^ roundKeys[i]
    ];
    for (var round = 1; round <= 14; round++) {
      final next = List<int>.filled(16, 0);
      for (var column = 0; column < 4; column++) {
        for (var row = 0; row < 4; row++) {
          next[column * 4 + row] =
              sbox[state[((column + row) % 4) * 4 + row]];
        }
      }
      var current = next;
      if (round < 14) {
        current = <int>[
          for (var mixIndex = 0; mixIndex < next.length; mixIndex++)
            _mixColumnByte(next, mixIndex)
        ];
      }
      final roundOffset = round * 16;
      state = <int>[
        for (var i = 0; i < current.length; i++)
          current[i] ^ roundKeys[roundOffset + i]
      ];
    }
    return state;
  }

  // ---- payload decoding ----

  static String _decryptResponse(String encodedPayload, String nonce) {
    final payload = _decodeBase64(
      encodedPayload.replaceAll('-', '+').replaceAll('_', '/'),
      'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/',
    );
    if (payload.length < 12) return '';
    final iv = payload.sublist(0, 12);
    final end = payload.length - 16;
    final ciphertext = payload.sublist(12, end < 12 ? 12 : end);
    final keyBytes = <int>[
      for (final unit in (nonce +
              '|K3p8vQ2mX9rL5wZ0fN7bG1sH4tJ6dC9_y8S3wM1nQ5pL2')
          .codeUnits)
        unit
    ];
    final roundKeys = _expandAesKey(_sha256(keyBytes));
    final plaintext = <int>[];
    for (var offset = 0; offset < ciphertext.length; offset += 16) {
      final counter = offset ~/ 16 + 2;
      final block = <int>[
        ...iv,
        (counter >> 24) & 255,
        (counter >> 16) & 255,
        (counter >> 8) & 255,
        counter & 255,
      ];
      final keystream = _encryptAesBlock(roundKeys, block);
      final chunk = ciphertext.sublist(
          offset, math.min(offset + 16, ciphertext.length));
      for (var i = 0; i < chunk.length; i++) {
        plaintext.add(chunk[i] ^ keystream[i]);
      }
    }
    return _decodeUtf8(plaintext);
  }

  static List<int> _decodeBase64(String encoded, String alphabet) {
    final bytes = <int>[];
    var bitBuffer = 0;
    var bitCount = 0;
    for (var index = 0; index < encoded.length; index++) {
      final value = alphabet.indexOf(encoded[index]);
      if (value < 0) continue;
      bitBuffer = ((bitBuffer << 6) | value) & 0xFFFFFF;
      bitCount += 6;
      if (bitCount >= 8) {
        bitCount -= 8;
        bytes.add((bitBuffer >> bitCount) & 255);
      }
    }
    return bytes;
  }

  static String _fromCodePoint(int codePoint) {
    if (codePoint > 0x10FFFF) throw RangeError('code point');
    if (codePoint <= 0xFFFF) return String.fromCharCode(codePoint);
    final offset = codePoint - 0x10000;
    return String.fromCharCodes(
        <int>[0xD800 + (offset >> 10), 0xDC00 + (offset & 0x3FF)]);
  }

  static String _decodeUtf8(List<int> bytes) {
    final parts = <String>[];
    var index = 0;
    while (index < bytes.length) {
      final first = bytes[index++];
      final extra = first < 0x80
          ? 0
          : first < 0xE0
              ? 1
              : first < 0xF0
                  ? 2
                  : 3;
      var codePoint = extra != 0 ? first & (0x3F >> extra) : first;
      for (var k = 0; k < extra; k++) {
        codePoint = (codePoint << 6) | (bytes[index++] & 0x3F);
      }
      parts.add(_fromCodePoint(codePoint));
    }
    return parts.join();
  }
}

class _Variant {
  const _Variant(this.bandwidth, this.videoCodec, this.audioCodec);

  final int bandwidth;
  final String videoCodec;
  final String audioCodec;
}
