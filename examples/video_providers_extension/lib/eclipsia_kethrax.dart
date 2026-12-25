// VixSrc, ported from the Eclipsia CloudStream source `kethrax.js`.
//
// The title page is a player shell: window.masterPlaylist holds the signed
// m3u8 url plus its query params, and window.streams lists alternate servers.
// Every server is probed, the best variant height becomes the quality, and
// subtitle tracks are resolved to their real .vtt urls.

import 'dart:convert';

import 'eclipsia_framework.dart';

class KethraxSource extends ESiteSource {
  @override
  String get id => 'kethrax';

  @override
  String get name => 'Kethrax.';

  @override
  String get siteUrl => 'https://vixsrc.to';

  static const String _base = 'https://vixsrc.to';
  static const String _userAgent =
      'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 '
      '(KHTML, like Gecko) Chrome/157.0.0.0 Safari/537.36';
  static const Map<String, String> _headers = <String, String>{
    'User-Agent': _userAgent,
    'Accept': '*/*',
    'Referer': '$_base/',
    'Origin': _base,
  };

  @override
  Future<List<EStream>> streams(EQuery query) => guard(() async {
        final clean = query.tmdbId
            .trim()
            .replaceFirst(RegExp(r'^tmdb:', caseSensitive: false), '');
        if (!RegExp(r'^\d+$').hasMatch(clean)) return const <EStream>[];
        if (!query.isMovie && !query.isTv) return const <EStream>[];
        if (query.isTv && (query.season <= 0 || query.episode <= 0)) {
          return const <EStream>[];
        }

        final apiUrl = query.isTv
            ? '$_base/api/tv/${Uri.encodeComponent(clean)}/${query.season}/${query.episode}?lang=it'
            : '$_base/api/movie/${Uri.encodeComponent(clean)}?lang=it';
        final text = await eFetch(apiUrl, headers: _headers);
        final data = _parseJson(text);
        final src = data is Map ? es(eMap(data)['src']) : '';
        if (src.isEmpty) return const <EStream>[];
        final html = await eFetch(_absUrl(src, '$_base/'), headers: _headers);
        if (html.isEmpty) return const <EStream>[];
        return _gather(html, query, clean);
      });

  Future<List<EStream>> _gather(String html, EQuery query, String tmdbId) async {
    final player = _readPlayer(html);
    if (player == null) return const <EStream>[];
    final watchPlayer = player;

    final rows = await eRunAll<Map<String, dynamic>>(
        watchPlayer.servers, (raw) => _probe(eMap(raw), watchPlayer.params));
    final valid = <Map<String, dynamic>>[];
    List<Map<String, dynamic>>? pending;
    for (final row in rows) {
      if (row == null) continue;
      valid.add(row);
      final subs = eMapList(row['subtitles']);
      if (pending == null && subs.isNotEmpty) pending = subs;
    }
    if (valid.isEmpty) {
      valid.add(<String, dynamic>{
        'url': _buildUrl(player.masterBase, player.params),
        'quality': '1080p',
      });
    }

    final extra = await eRunAll<dynamic>(<String>['subtitles', 'duration'],
        (task) async {
      if (task == 'subtitles') {
        final subs = pending;
        return subs != null ? await _resolveSubtitles(subs) : <ESubtitle>[];
      }
      return _fetchDuration(query, tmdbId);
    });
    final rawSubs = extra.isNotEmpty ? extra[0] : null;
    final subtitles = <ESubtitle>[
      if (rawSubs is List)
        for (final sub in rawSubs)
          if (sub is ESubtitle) sub
    ];
    final duration =
        extra.length > 1 && eTruthy(extra[1]) ? es(extra[1]) : 'Variable';
    return <EStream>[
      for (final row in valid) _toStream(row, duration, subtitles),
    ];
  }

  /// The signed playlist url, its params and the alternate servers.
  _Player? _readPlayer(String html) {
    final extracted = _extractMaster(html);
    if (extracted == null) return null;

    final params = extracted.params;
    if (RegExp(r'canPlayFHD\s*=\s*true').hasMatch(html)) params['h'] = '1';
    final masterBase = _normalizeMasterPath(extracted.url);

    final servers = <Map<String, dynamic>>[];
    final streamsMatch =
        RegExp(r'window\.streams\s*=\s*(\[[\s\S]*?\]);').firstMatch(html);
    if (streamsMatch != null) {
      final parsed = _parseJson(streamsMatch.group(1) ?? '');
      if (parsed is List) {
        for (final item in parsed) {
          if (item is Map) servers.add(eMap(item));
        }
      }
    }
    servers.insert(0, <String, dynamic>{'url': masterBase});

    final seen = <String>{};
    final unique = <Map<String, dynamic>>[];
    for (final server in servers) {
      final url = _absUrl(es(server['url']), '$_base/');
      if (url.isEmpty) continue;
      final key = url.split('?').first;
      if (!seen.add(key)) continue;
      unique.add(<String, dynamic>{'url': url});
    }
    return _Player(params: params, servers: unique, masterBase: masterBase);
  }

  Future<Map<String, dynamic>?> _probe(
      Map<String, dynamic> server, Map<String, String> params) async {
    final masterUrl = _buildUrl(es(server['url']), params);
    final master = await eFetch(masterUrl, headers: _headers);
    if (!master.trim().startsWith('#EXTM3U')) return null;
    final parsed = _parseMaster(master, masterUrl);
    return <String, dynamic>{
      'url': masterUrl,
      'quality': _bestQuality(parsed.variants),
      'subtitles': parsed.subtitles,
    };
  }

  static EStream _toStream(Map<String, dynamic> row, String duration,
      List<ESubtitle> subtitles) {
    final quality = es(row['quality']);
    final url = es(row['url']);
    final isHq = quality == '2160p' || url.contains('hevc');
    final codec = isHq ? 'HEVC' : 'H.264';
    final audio = isHq ? 'DD5.1' : 'Stereo';
    return EStream(
      url: url,
      label: 'VixSrc • $duration min • $codec • $audio',
      quality: quality,
      headers: _headers,
      subtitles: subtitles,
    );
  }

  Future<String> _fetchDuration(EQuery query, String tmdbId) async {
    if (!query.isTv) {
      final data = await eTmdb('/movie/$tmdbId');
      return eTruthy(data['runtime']) ? es(data['runtime']) : 'Variable';
    }
    final episode = await eTmdb(
        '/tv/$tmdbId/season/${query.season}/episode/${query.episode}');
    if (eTruthy(episode['runtime'])) return es(episode['runtime']);
    final show = await eTmdb('/tv/$tmdbId');
    final runTimes = eList(show['episode_run_time']);
    if (runTimes.isNotEmpty) return es(runTimes.first);
    return 'Variable';
  }

  /// Keeps up to twelve subtitle rows in a language we can label, then turns
  /// each into the .vtt url its playlist segment points at.
  Future<List<ESubtitle>> _resolveSubtitles(
      List<Map<String, dynamic>> subtitles) async {
    final preferred = <Map<String, dynamic>>[];
    for (var i = 0; i < subtitles.length && preferred.length < 12; i++) {
      final sub = subtitles[i];
      final language = es(sub['language']);
      final name = es(sub['name']);
      if (RegExp(
              r'^(eng|en|spa|es|fre|fra|fr|ger|deu|de|ita|it|por|pt|tur|tr|hin|hi|ara|ar|rus|ru|jpn|ja|kor|ko|chi|zho|zh)',
              caseSensitive: false)
          .hasMatch(language) ||
          RegExp(
                  r'english|spanish|french|german|italian|portuguese|turkish|hindi|arabic|russian|japanese|korean|chinese',
                  caseSensitive: false)
              .hasMatch(name)) {
        preferred.add(sub);
      }
    }
    final rows = await eRunAll<ESubtitle>(preferred, (raw) async {
      final sub = eMap(raw);
      final url = await _subtitleSegment(es(sub['url']));
      if (url.isEmpty) return null;
      return ESubtitle(
          url: url, label: es(sub['name']), language: es(sub['language']));
    });
    return <ESubtitle>[
      for (final row in rows)
        if (row != null) row
    ];
  }

  Future<String> _subtitleSegment(String url) async {
    final text = await eFetch(url, headers: _headers);
    if (text.isEmpty) return '';
    final match = RegExp(r'(https?://[^\s#]+\.vtt[^\s#]*)',
            caseSensitive: false)
        .firstMatch(text);
    return match?.group(1) ?? '';
  }

  // ---- player shell parsing ----

  _Extracted? _extractMaster(String html) {
    final assignment =
        RegExp(r'\bwindow\.masterPlaylist\s*=\s*\{').firstMatch(html);
    if (assignment == null) return null;
    final master = _objectAt(html, assignment.end - 1);
    final paramsMatch =
        RegExp(r'''(?:\bparams|"params"|'params')\s*:\s*\{''').firstMatch(master);
    if (paramsMatch == null) return null;
    final block = _objectAt(master, paramsMatch.end - 1);
    final params = _readLiterals(block);
    final fields = _readLiterals(master.replaceFirst(block, '{}'));
    if (es(fields['url']).isEmpty || es(params['token']).isEmpty) return null;
    return _Extracted(
      params: params,
      url: _absUrl(es(fields['url']), _base).split('#').first,
    );
  }

  static String _normalizeMasterPath(String url) {
    final q = url.indexOf('?');
    var path = q == -1 ? url : url.substring(0, q);
    final query = q == -1 ? '' : url.substring(q);
    if (!RegExp(r'\.m3u8$', caseSensitive: false).hasMatch(path)) {
      path = '${path.replaceAll(RegExp(r'/$'), '')}.m3u8';
    }
    return '$path$query';
  }

  /// The balanced `{...}` block starting at [start], quote aware.
  static String _objectAt(String source, int start) {
    var depth = 0;
    var quote = '';
    for (var i = start; i < source.length; i++) {
      final ch = source[i];
      if (quote.isNotEmpty) {
        if (ch == '\\') {
          i++;
        } else if (ch == quote) {
          quote = '';
        }
      } else if (ch == '"' || ch == "'") {
        quote = ch;
      } else if (ch == '{') {
        depth++;
      } else if (ch == '}') {
        depth--;
        if (depth == 0) return source.substring(start, i + 1);
      }
    }
    return '';
  }

  /// Simple `key: "literal"` / `key: 123` pairs out of an object literal.
  static Map<String, String> _readLiterals(String source) {
    final values = <String, String>{};
    final pattern = RegExp(
        r'''(?:"(\w+)"|'(\w+)'|\b(\w+))\s*:\s*("(?:\\[\s\S]|[^"\\])*"|'(?:\\[\s\S]|[^'\\])*'|\d+)''');
    for (final match in pattern.allMatches(source)) {
      final raw = match.group(4) ?? '';
      final key = match.group(1) ?? match.group(2) ?? match.group(3) ?? '';
      values[key] = RegExp(r'''^['"]''').hasMatch(raw)
          ? raw
              .substring(1, raw.length - 1)
              .replaceAllMapped(RegExp(r'\\(.)'), (m) => m.group(1) ?? '')
          : raw;
    }
    return values;
  }

  static Map<String, String> _parseAttrs(String line) {
    final out = <String, String>{};
    final regex = RegExp(r'(?:^|,)([A-Z0-9-]+)=("[^"]*"|[^,]*)');
    final source = line.substring(line.indexOf(':') + 1);
    for (final match in regex.allMatches(source)) {
      var value = match.group(2) ?? '';
      if (value.length > 1 &&
          value.startsWith('"') &&
          value.endsWith('"')) {
        value = value.substring(1, value.length - 1);
      }
      out[match.group(1) ?? ''] = value;
    }
    return out;
  }

  static _ParsedMaster _parseMaster(String text, String masterUrl) {
    final variants = <int>[];
    final subtitles = <Map<String, dynamic>>[];
    for (final raw in text.split(RegExp(r'\r?\n'))) {
      final line = raw.trim();
      if (line.startsWith('#EXT-X-MEDIA:')) {
        final attrs = _parseAttrs(line);
        if (attrs['TYPE'] == 'SUBTITLES' && es(attrs['URI']).isNotEmpty) {
          final language = es(attrs['LANGUAGE']).isEmpty
              ? 'und'
              : es(attrs['LANGUAGE']);
          subtitles.add(<String, dynamic>{
            'url': _absUrl(es(attrs['URI']), masterUrl),
            'language': language.toLowerCase(),
            'name': es(attrs['NAME']).isNotEmpty
                ? attrs['NAME']
                : (es(attrs['LANGUAGE']).isNotEmpty
                    ? attrs['LANGUAGE']
                    : 'Subtitle'),
          });
        }
      } else if (line.startsWith('#EXT-X-STREAM-INF:')) {
        final info = _parseAttrs(line);
        final resolution = es(info['RESOLUTION']);
        final height =
            resolution.contains('x') ? resolution.split('x')[1] : '0';
        variants.add(eInt(height));
      }
    }
    return _ParsedMaster(variants: variants, subtitles: subtitles);
  }

  static String _bestQuality(List<int> variants) {
    var height = 0;
    for (final value in variants) {
      if (value > height) height = value;
    }
    if (height >= 2160) return '2160p';
    if (height >= 1440) return '1440p';
    if (height >= 1080) return '1080p';
    if (height >= 720) return '720p';
    if (height >= 480) return '480p';
    if (height >= 360) return '360p';
    return '1080p';
  }

  static String _buildUrl(String base, Map<String, String> params) {
    final q = base.indexOf('?');
    final path = q == -1 ? base : base.substring(0, q);
    final existing = q == -1
        ? <String>[]
        : base
            .substring(q + 1)
            .split('&')
            .where((part) => part.isNotEmpty)
            .toList();
    final keys = params.keys.where((k) => params[k] != '').toList();
    final retained = existing
        .where((part) => !keys.contains(part.split('=').first))
        .toList();
    final signed = <String>[
      for (final k in keys)
        '${Uri.encodeComponent(k)}=${Uri.encodeComponent(params[k]!)}'
    ];
    return '$path?${[...retained, ...signed].join('&')}';
  }

  static String _absUrl(String uri, String base) {
    if (uri.isEmpty) return '';
    if (RegExp(r'^https?://', caseSensitive: false).hasMatch(uri)) return uri;
    final originMatch =
        RegExp(r'^https?://[^/]+', caseSensitive: false).firstMatch(base);
    final origin = originMatch?.group(0) ?? '';
    if (uri.startsWith('/')) return '$origin$uri';
    final path = base.split('?').first;
    final cut = path.lastIndexOf('/');
    return '${cut < 0 ? '' : path.substring(0, cut + 1)}$uri';
  }

  static dynamic _parseJson(String text) {
    try {
      return jsonDecode(text);
    } catch (_) {
      return null;
    }
  }
}

class _Player {
  const _Player({
    required this.params,
    required this.servers,
    required this.masterBase,
  });

  final Map<String, String> params;
  final List<Map<String, dynamic>> servers;
  final String masterBase;
}

class _Extracted {
  const _Extracted({required this.params, required this.url});

  final Map<String, String> params;
  final String url;
}

class _ParsedMaster {
  const _ParsedMaster({required this.variants, required this.subtitles});

  final List<int> variants;
  final List<Map<String, dynamic>> subtitles;
}
