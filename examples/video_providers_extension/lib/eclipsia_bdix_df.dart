// DhakaFlix FTP, ported from the Eclipsia CloudStream source `bdix-df.js`.
//
// The BDIX file servers expose a JSON search over their FTP root (a POST of
// `{action, search: {href, ignorecase, pattern}}`). The TMDB title is tried as
// a space-escaped and a dot-separated pattern against both mirrors; the first
// variant that answers with video files wins.

import 'dart:convert';

import 'eclipsia_framework.dart';

class BdixDfSource extends ESiteSource {
  @override
  String get id => 'bdix-df';

  @override
  String get name => 'DhakaFlix FTP';

  @override
  String get siteUrl => 'http://172.16.50.12';

  static const String _provider = 'DhakaFlix FTP';
  static const String _tmdbApi = 'https://api.themoviedb.org/3';
  static const String _userAgent =
      'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 '
      '(KHTML, like Gecko) Chrome/151.0.0.0 Safari/537.36';

  /// The two BDIX mirrors, each rooted at its own share.
  static const List<List<String>> _servers = <List<String>>[
    <String>['http://172.16.50.12', '/DHAKA-FLIX-12/'],
    <String>['http://172.16.50.14', '/DHAKA-FLIX-14/'],
  ];

  static const Map<String, String> _headers = <String, String>{
    'User-Agent': _userAgent,
    'Content-Type': 'application/json',
  };

  static const List<List<dynamic>> _audioTable = <List<dynamic>>[
    [r'ddp.?51.*truehd.*71|truehd.*71.*ddp.?51', 'DDP 5.1 + TrueHD 7.1'],
    [r'ddp.?51.*ddp.?71|ddp.?71.*ddp.?51', 'DDP 5.1 + DDP 7.1'],
    [r'ddp.?51.*aac.?71|aac.?71.*ddp.?51', 'DDP 5.1 + AAC 7.1'],
    [r'ddp.?51', 'DDP 5.1'],
    [r'truehd', 'TrueHD 7.1'],
    [r'aac.*71|71.*aac', 'AAC 7.1'],
    [r'aac', 'AAC 5.1'],
  ];

  @override
  Future<List<EStream>> streams(EQuery query) => guard(() async {
        final request = _buildQuery(query);
        if (request == null) return const <EStream>[];
        final meta = await _tmdbMeta(request);
        if (meta == null || es(meta['title']).isEmpty) return const <EStream>[];
        request['year'] =
            es(request['mediaType']) == 'movie' ? meta['year'] : null;
        return _probeServers(_searchVariants(es(meta['title'])), request);
      });

  // ---- query ----

  Map<String, dynamic>? _buildQuery(EQuery query) {
    if (!RegExp(r'^\d+$').hasMatch(query.tmdbId)) return null;
    if (!query.isMovie && !query.isTv) return null;
    if (query.isTv && (query.season <= 0 || query.episode <= 0)) return null;
    return <String, dynamic>{
      'tmdbId': query.tmdbId,
      'mediaType': query.mediaType,
      'season': query.isTv ? query.season : null,
      'episode': query.isTv ? query.episode : null,
      'year': null,
    };
  }

  Future<Map<String, dynamic>?> _tmdbMeta(Map<String, dynamic> request) async {
    final data = await _httpGet(
        '$_tmdbApi/${es(request['mediaType']) == 'tv' ? 'tv' : 'movie'}/${request['tmdbId']}?api_key=${Uri.encodeComponent(kTmdbKey)}');
    final map = eMap(data);
    if (map.isEmpty) return null;
    return <String, dynamic>{
      'title': eTruthy(map['title']) ? map['title'] : (eTruthy(map['name']) ? map['name'] : ''),
      'year': eSlice(es(eTruthy(map['release_date']) ? map['release_date'] : map['first_air_date']), 0, 4),
    };
  }

  // ---- file server requests ----

  Future<dynamic> _httpGet(String url) async {
    final response =
        await eHttp(url, headers: <String, String>{'User-Agent': _userAgent});
    if (!_ok(response)) return null;
    return _decode(eHttpBody(response));
  }

  Future<dynamic> _httpPost(String url, Map<String, dynamic> body) async {
    final response = await eHttp(url,
        method: 'POST', headers: _headers, body: jsonEncode(body));
    if (!_ok(response)) return null;
    return _decode(eHttpBody(response));
  }

  /// `[title variant, server]` jobs for every variant, deduped per variant.
  Future<List<EStream>> _probeGroup(
      List<String> variants, Map<String, dynamic> request) async {
    final jobs = <Map<String, dynamic>>[];
    for (final variant in variants) {
      for (final server in _servers) {
        jobs.add(<String, dynamic>{'server': server, 'pattern': variant});
      }
    }
    final batches = await eRunAll<List<EStream>>(jobs, (rawJob) {
      final job = eMap(rawJob);
      final server = eList(job['server']);
      return _queryServer(server, es(job['pattern']), request);
    });
    for (var variantIndex = 0; variantIndex < variants.length; variantIndex++) {
      final seen = <String>{};
      final streams = <EStream>[];
      for (var serverIndex = 0; serverIndex < _servers.length; serverIndex++) {
        final batch = batches[variantIndex * _servers.length + serverIndex];
        if (batch == null) continue;
        for (final stream in batch) {
          if (stream.url.isEmpty || !seen.add(stream.url)) continue;
          streams.add(stream);
        }
      }
      if (streams.isNotEmpty) return streams;
    }
    return <EStream>[];
  }

  Future<List<EStream>> _probeServers(
      List<String> variants, Map<String, dynamic> request) {
    return _probeGroup(variants, request);
  }

  Future<List<EStream>> _queryServer(
      List<dynamic> server, String pattern, Map<String, dynamic> request) async {
    final serverUrl = es(server[0]);
    final root = es(server[1]);
    final data = await _httpPost('$serverUrl$root', <String, dynamic>{
      'action': 'get',
      'search': <String, dynamic>{
        'href': root,
        'ignorecase': true,
        'pattern': pattern,
      },
    });
    try {
      return _toStreams(serverUrl, data, request);
    } catch (_) {
      return <EStream>[];
    }
  }

  // ---- search patterns ----

  List<String> _searchVariants(String title) {
    final clean = title.replaceAll(RegExp(r'[^a-zA-Z0-9 ]'), '').trim();
    return <String>[
      clean.replaceAll(' ', r'\ '),
      clean.replaceAll(' ', '.'),
    ];
  }

  static String _pad(Object? value) {
    final text = es(value);
    return text.length < 2 ? '0$text' : text;
  }

  bool _passesMediaTypeFilter(String href, String mediaType) {
    final text = href.toLowerCase();
    if (mediaType == 'movie') {
      return !text.contains('tv-web-series') && !text.contains('tv series');
    }
    return !text.contains('english movies') &&
        !text.contains('hindi movies') &&
        !text.contains('movies');
  }

  static bool _passesEpisodeFilter(String filename, int season, int episode) {
    return RegExp('s${_pad(season)}[. _-]?e${_pad(episode)}', caseSensitive: false)
        .hasMatch(filename);
  }

  static bool _hasSuffix(String text, String suffix) {
    return text.length >= suffix.length &&
        text.substring(text.length - suffix.length) == suffix;
  }

  static bool _isVideo(String href) {
    return _hasSuffix(href, '.mkv') ||
        _hasSuffix(href, '.mp4') ||
        _hasSuffix(href, '.avi');
  }

  // ---- stream building ----

  List<EStream> _toStreams(
      String serverUrl, dynamic data, Map<String, dynamic> request) {
    final search = eMap(data)['search'];
    if (search is! List) return <EStream>[];
    final mediaType = es(request['mediaType']);
    final year = es(request['year']);
    final streams = <EStream>[];
    for (final rawItem in search) {
      final item = eMap(rawItem);
      final href = item['href'];
      if (href is! String) continue;
      final filename = Uri.decodeComponent(href.split('/').last);
      final lower = filename.toLowerCase();
      if (!_isVideo(href.toLowerCase())) continue;
      if (!_passesMediaTypeFilter(href, mediaType)) continue;
      if (mediaType == 'tv' &&
          !_passesEpisodeFilter(lower, eInt(request['season']),
              eInt(request['episode']))) {
        continue;
      }
      if (mediaType == 'movie' && year.isNotEmpty && !lower.contains(year)) {
        continue;
      }
      streams.add(_makeStream(filename, '$serverUrl$href', _parseQuality(filename)));
    }
    return streams;
  }

  EStream _makeStream(String filename, String streamUrl, String quality) {
    final combined = '$filename $streamUrl'.toLowerCase();
    final languageLine = _languageOf(combined).join(' • ');
    final sourceLine = <String>[
      _sourceOf(combined),
      if (RegExp(r'\bimax\b').hasMatch(combined)) 'IMAX',
      'BDIX',
    ].join(' • ');
    final techLine = <String>[
      if (RegExp(r'\b10bit\b').hasMatch(combined)) '10Bit',
      if (RegExp(r'\b(?:dv|dolby\s*vision)\b').hasMatch(combined)) 'DV',
      _hdrOf(combined),
      RegExp(r'\b(?:hevc|x265|265)\b').hasMatch(combined) ? 'H.265' : 'H.264',
      _audioOf(combined),
    ].where((part) => part.isNotEmpty).join(' • ');
    // CloudStream shows the three metadata lines in a `size` field that has
    // no EStream counterpart, so they ride along after the label's first line.
    final meta = <String>[languageLine, sourceLine, techLine]
        .where((line) => line.isNotEmpty)
        .join('\n');
    final label = meta.isEmpty
        ? '$_provider • ${quality.toUpperCase()}'
        : '$_provider • ${quality.toUpperCase()}\n$meta';
    return EStream(
      url: streamUrl,
      label: label,
      quality: quality,
      headers: <String, String>{'User-Agent': _userAgent},
    );
  }

  static String _parseQuality(String filename) {
    final text = filename.toLowerCase();
    if (text.contains('2160p') || text.contains('4k')) return '2160p';
    if (text.contains('1080p')) return '1080p';
    if (text.contains('720p')) return '720p';
    if (text.contains('480p')) return '480p';
    return 'hd';
  }

  static List<String> _languageOf(String combined) {
    final parts = <String>[];
    if (RegExp(r'\b(?:english|eng)\b').hasMatch(combined)) parts.add('English');
    if (RegExp(r'\bhindi\b').hasMatch(combined)) parts.add('Hindi');
    if (RegExp(r'\btamil\b').hasMatch(combined)) parts.add('Tamil');
    if (RegExp(r'\btelugu\b').hasMatch(combined)) parts.add('Telugu');
    return parts;
  }

  static String _sourceOf(String combined) {
    if (RegExp(r'\bbluray\b').hasMatch(combined)) return 'Blu-ray';
    if (RegExp(r'\b(?:webrip|hdrip)\b').hasMatch(combined)) return 'WEB-Rip';
    return 'WEB-DL';
  }

  static String _hdrOf(String combined) {
    if (RegExp(r'\bhdr10\+|hdr10p\b').hasMatch(combined)) return 'HDR10+';
    if (RegExp(r'\bhdr10\b').hasMatch(combined)) return 'HDR10';
    if (RegExp(r'\bhdr\b').hasMatch(combined)) return 'HDR';
    if (RegExp(r'\bsdr\b').hasMatch(combined)) return 'SDR';
    return '';
  }

  static String _audioOf(String combined) {
    var audio = 'DDP 5.1';
    for (final rule in _audioTable) {
      if (RegExp(es(rule[0])).hasMatch(combined)) {
        audio = es(rule[1]);
        break;
      }
    }
    if (RegExp(r'\batmos\b').hasMatch(combined)) audio += ' Atmos';
    return audio;
  }

  // ---- js-shaped helpers ----

  static bool _ok(Map<String, dynamic> response) {
    final status = eInt(response['status']);
    return status >= 200 && status < 300;
  }

  static dynamic _decode(String text) {
    if (text.trim().isEmpty) return null;
    try {
      return jsonDecode(text);
    } catch (_) {
      return null;
    }
  }
}
