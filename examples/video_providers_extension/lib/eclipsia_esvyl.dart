// VidBolt, ported from the Eclipsia CloudStream source `esvyl.js`.
//
// Reads the `window.__vbTok` token from the embed page, asks the resolve API
// once per server preference, then ranks the returned sources by English audio
// and quality, keeps at most two per language and returns the first ten.

import 'dart:convert';

import 'eclipsia_framework.dart';

class EsvylSource extends ESiteSource {
  @override
  String get id => 'esvyl';

  @override
  String get name => 'VidBolt';

  @override
  String get siteUrl => 'https://vidbolt.xyz';

  static const String _base = 'https://vidbolt.xyz';
  static const String _apiBase = '$_base/api/resolve';
  static const String _referer = '$_base/';
  static const String _userAgent =
      'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 '
      '(KHTML, like Gecko) Chrome/157.0.0.0 Safari/537.36';
  static const List<String> _servers = <String>[
    'callisto',
    'dracula',
    'luna',
    'orion',
    'quantum',
    'stray',
    'vega',
  ];

  @override
  Future<List<EStream>> streams(EQuery query) => guard(() async {
        if (!RegExp(r'^\d+$').hasMatch(query.tmdbId)) return const <EStream>[];
        if (!query.isMovie && !query.isTv) return const <EStream>[];
        if (query.isTv && (query.season <= 0 || query.episode <= 0)) {
          return const <EStream>[];
        }

        final embedUrl = query.isTv
            ? '$_base/embed/tv/${query.tmdbId}/${query.season}/${query.episode}'
            : '$_base/embed/movie/${query.tmdbId}';
        var queryString = 'type=${query.mediaType}&id=${query.tmdbId}';
        if (query.isTv) {
          queryString += '&season=${query.season}&episode=${query.episode}';
        }
        queryString += '&hevc=0';

        final token = await _fetchToken(embedUrl);
        if (token == null || token.isEmpty) return const <EStream>[];

        final serverOptions = <String>['', ..._servers];
        final responses = await eRunAll<Map<String, dynamic>>(
            serverOptions, (server) async {
          final prefer = es(server);
          return _fetchResolve(
              prefer.isEmpty ? queryString : '$queryString&prefer=$prefer',
              token,
              embedUrl);
        });

        final candidates = _collectCandidates(responses);
        if (candidates.isEmpty) return const <EStream>[];
        final ranked = _rankCandidates(candidates);
        final limited = _limitPerLanguage(ranked);
        return limited.take(10).map(_toStream).toList();
      });

  Future<String?> _fetchToken(String embedUrl) async {
    try {
      final html = await eFetch(embedUrl, headers: <String, String>{
        'User-Agent': _userAgent,
        'Referer': _referer,
        'Accept': 'text/html,*/*',
      });
      final match = RegExp(r'''window\.__vbTok\s*=\s*["']([^"']+)["']''')
          .firstMatch(html);
      return match?.group(1);
    } catch (_) {
      return null;
    }
  }

  Future<Map<String, dynamic>?> _fetchResolve(
      String query, String token, String embedUrl) async {
    final response = await eHttp('$_apiBase?$query', headers: <String, String>{
      'User-Agent': _userAgent,
      'Accept': '*/*',
      'Referer': embedUrl,
      'x-vb-token': token,
      'sec-fetch-site': 'same-origin',
      'sec-fetch-mode': 'cors',
      'sec-fetch-dest': 'empty',
    });
    if (response.isEmpty) return null;
    final status = eInt(response['status'], 200);
    if (status < 200 || status >= 300) return null;
    try {
      final data = jsonDecode(eHttpBody(response));
      return data is Map ? eMap(data) : null;
    } catch (_) {
      return null;
    }
  }

  static List<Map<String, dynamic>> _collectCandidates(
      List<Map<String, dynamic>?> responses) {
    final seenUrls = <String>{};
    final candidates = <Map<String, dynamic>>[];
    for (final rawPayload in responses) {
      if (rawPayload == null) continue;
      final payload = rawPayload;
      final server = es(eMap(payload['stream'])['server']).trim();
      final sources = _extractSources(payload);
      for (final source in sources) {
        final url = es(source['url']);
        if (seenUrls.contains(url)) continue;
        final quality =
            _normalizeQuality(es(source['quality']).isNotEmpty
                ? source['quality']
                : source['name']);
        if (quality.isEmpty) continue;
        seenUrls.add(url);

        final audioNames = _parseMasterAudioNames(source['master']);
        var language = es(source['language']).trim();
        if (language.isEmpty && audioNames.length == 1) {
          language = audioNames[0];
        }
        if (language.isEmpty && audioNames.length > 1) language = 'Multi';

        candidates.add(<String, dynamic>{
          'url': url,
          'quality': quality,
          'language': _formatLanguageLabel(language),
          'audioNames': audioNames,
          'server': server,
          'isMp4': eLower(es(source['kind']).isEmpty ? 'hls' : source['kind']) ==
              'mp4',
          'order': candidates.length,
        });
      }
    }
    return candidates;
  }

  static List<Map<String, dynamic>> _extractSources(
      Map<String, dynamic> payload) {
    final rawSources = eMap(payload['stream'])['sources'];
    if (rawSources is! List) return const <Map<String, dynamic>>[];
    return <Map<String, dynamic>>[
      for (final raw in rawSources)
        if (raw is Map && es(eMap(raw)['url']).isNotEmpty) eMap(raw)
    ];
  }

  static List<Map<String, dynamic>> _rankCandidates(
      List<Map<String, dynamic>> candidates) {
    for (final candidate in candidates) {
      final score = (_hasEnglishAudio(candidate) ? 100 : 0) +
          _qualityRank(es(candidate['quality'])) * 2;
      final order = eInt(candidate['order']);
      candidate['rank'] = score * 100 + (99 - (order < 99 ? order : 99));
    }
    final indexed = <MapEntry<int, Map<String, dynamic>>>[
      for (var i = 0; i < candidates.length; i++) MapEntry(i, candidates[i])
    ];
    indexed.sort((a, b) {
      final byRank = eInt(b.value['rank']).compareTo(eInt(a.value['rank']));
      if (byRank != 0) return byRank;
      return a.key.compareTo(b.key);
    });
    return [for (final entry in indexed) entry.value];
  }

  static int _qualityRank(String quality) => quality == '2160p' ? 5 : 3;

  static bool _hasEnglishAudio(Map<String, dynamic> candidate) {
    if (_isEnglishLabel(es(candidate['language']))) return true;
    if (es(candidate['language']) != 'Multi') return false;
    for (final raw in eList(candidate['audioNames'])) {
      if (_isEnglishLabel(es(raw))) return true;
    }
    return false;
  }

  static bool _isEnglishLabel(String label) =>
      RegExp(r'english|original', caseSensitive: false).hasMatch(label);

  static List<Map<String, dynamic>> _limitPerLanguage(
      List<Map<String, dynamic>> candidates) {
    final countByLanguage = <String, int>{};
    final out = <Map<String, dynamic>>[];
    for (final candidate in candidates) {
      final language = es(candidate['language']);
      final count = (countByLanguage[language] ?? 0) + 1;
      countByLanguage[language] = count;
      if (count <= 2) out.add(candidate);
    }
    return out;
  }

  static EStream _toStream(Map<String, dynamic> candidate) {
    final labelParts = <String>['VidBolt'];
    final server = es(candidate['server']);
    if (server.isNotEmpty) labelParts.add(_capitalize(server));
    final language = es(candidate['language']);
    if (language.isNotEmpty) labelParts.add(language);
    return EStream(
      url: es(candidate['url']),
      label: labelParts.join(' • '),
      quality: es(candidate['quality']),
      headers: <String, String>{
        'Referer': _referer,
        'User-Agent': _userAgent,
      },
    );
  }

  static String _capitalize(String text) => text.isEmpty
      ? ''
      : text.substring(0, 1).toUpperCase() + text.substring(1);

  static String _normalizeQuality(Object? raw) {
    final value = es(raw).trim().toLowerCase();
    if (RegExp(r'2160|4k|uhd').hasMatch(value)) return '2160p';
    if (RegExp(r'1080|fhd').hasMatch(value)) return '1080p';
    return '';
  }

  static String _formatLanguageLabel(String language) {
    final trimmed = language.trim();
    switch (trimmed.toLowerCase()) {
      case 'arabic sub':
        return 'Arabic [Sub]';
      case 'latin american spanish':
        return 'Español [Latino]';
      case 'brazilian portuguese':
        return 'Português [Brasil]';
      default:
        return trimmed;
    }
  }

  static List<String> _parseMasterAudioNames(Object? rawMaster) {
    final names = <String>[];
    final master = es(rawMaster);
    if (master.isEmpty) return names;
    final pattern = RegExp(r'#EXT-X-MEDIA:TYPE=AUDIO([^\n]*)');
    for (final match in pattern.allMatches(master)) {
      final nameMatch =
          RegExp(r'NAME="([^"]+)"').firstMatch(match.group(1) ?? '');
      final name = nameMatch?.group(1);
      if (name != null && !names.contains(name)) names.add(name);
    }
    return names;
  }
}
