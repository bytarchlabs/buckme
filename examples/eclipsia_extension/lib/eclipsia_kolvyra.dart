// OttBangla, ported from the Eclipsia CloudStream source `kolvyra.js`.
//
// The TMDB title is searched on the site's REST API (an API-KEY header), the
// best-scoring movie/series entry is picked, its details page lists the video
// files per season/episode, and each playable url becomes a stream labelled by
// the server it came from.

import 'dart:convert';
import 'dart:math' as math;

import 'eclipsia_framework.dart';

class KolvyraSource extends ESiteSource {
  @override
  String get id => 'kolvyra';

  @override
  String get name => 'Kolvyra.';

  @override
  String get siteUrl => 'https://ottbangla.top';

  static const String _provider = 'OttBangla';
  static const String _apiBase = 'https://ottbangla.top/rest-api/v130/';
  static const String _tmdbApi = 'https://api.themoviedb.org/3';
  static const String _userAgent =
      'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 '
      '(KHTML, like Gecko) Chrome/157.0.0.0 Safari/537.36';
  static const String _playerUserAgent = 'exoplayer';

  static const Map<String, String> _headers = <String, String>{
    'API-KEY': r'ott5$%$ff-*)( piry .',
    'User-Agent': 'okhttp/4.9.0',
    'Accept': 'application/json',
  };

  @override
  Future<List<EStream>> streams(EQuery eQuery) => guard(() async {
        final query = _buildQuery(eQuery);
        if (query == null) return const <EStream>[];
        final isTv = es(query['type']) == 'tv';

        final info = await _fetchTmdbInfo(es(query['id']), es(query['type']));
        if (info == null) return const <EStream>[];

        final queries = <String>[];
        for (final raw in eList(info['queries'])) {
          if (raw is String &&
              raw.trim().isNotEmpty &&
              !queries.contains(raw)) {
            queries.add(raw);
          }
        }

        final results = await eRunAll<dynamic>(queries, (rawQuery) {
          return _fetchJson(
              '$_apiBase search?q=${Uri.encodeComponent(es(rawQuery))}&page=1&type=movieserieslive');
        });

        final seen = <String>{};
        final scored = <Map<String, dynamic>>[];
        for (final data in results) {
          for (final candidate in _toCandidates(data, isTv)) {
            final id = es(candidate['id']);
            if (!seen.add(id)) continue;
            var best = 0;
            for (final title in eList(info['titles'])) {
              best = math.max(best, _scoreTitleMatch(candidate['name'], title));
            }
            if (best == 0) continue;
            int rank;
            if (isTv) {
              if (candidate['season'] != null) {
                if (eInt(candidate['season']) != eInt(query['season'])) continue;
                rank = 2;
              } else {
                if (!_isYearMatch(candidate['year'], info['year'])) continue;
                rank = 1;
              }
            } else {
              if (!_isYearMatch(candidate['year'], info['year'])) continue;
              rank = candidate['year'] != null &&
                      info['year'] != null &&
                      eInt(candidate['year']) == eInt(info['year'])
                  ? 2
                  : 1;
            }
            scored.add(<String, dynamic>{
              'c': candidate,
              'rank': rank,
              'index': scored.length,
            });
          }
        }
        scored.sort((a, b) {
          final byRank = eInt(b['rank']) - eInt(a['rank']);
          return byRank != 0 ? byRank : eInt(a['index']) - eInt(b['index']);
        });
        if (scored.isEmpty) return const <EStream>[];
        final pick = eMap(scored[0]['c']);

        final details = await _fetchJson(
            '$_apiBase single_details?type=${isTv ? 'tvseries' : 'movie'}&id=${Uri.encodeComponent(es(pick['id']))}');
        if (details is! Map) return const <EStream>[];

        final rows = <Map<String, dynamic>>[];
        if (isTv) {
          final seasons = eList(details['season']);
          Map<String, dynamic>? found;
          for (var seasonIndex = 0; seasonIndex < seasons.length; seasonIndex++) {
            if (found != null || seasons[seasonIndex] is! Map) continue;
            final season = eMap(seasons[seasonIndex]);
            final seasonNumber =
                _numberIn(season['seasons_name']) ?? seasonIndex + 1;
            if (pick['season'] == null && seasonNumber != eInt(query['season'])) {
              continue;
            }
            final episodes = eList(season['episodes']);
            for (var episodeIndex = 0;
                episodeIndex < episodes.length;
                episodeIndex++) {
              if (found != null || episodes[episodeIndex] is! Map) continue;
              final episode = eMap(episodes[episodeIndex]);
              final number =
                  _numberIn(episode['episodes_name']) ?? episodeIndex + 1;
              if (number == eInt(query['episode'])) found = episode;
            }
          }
          if (found != null) {
            rows.addAll(_buildRows(found['file_url'], found['episodes_name'],
                found['file_type'], found['subtitle']));
          }
        } else {
          for (final raw in eList(details['videos'])) {
            if (raw is! Map) continue;
            final video = eMap(raw);
            rows.addAll(_buildRows(
                video['file_url'], video['label'], video['file_type'], video['subtitle']));
          }
        }

        final used = <String>{};
        final unique = <Map<String, dynamic>>[];
        for (final row in rows) {
          if (!used.add(es(row['url']))) continue;
          unique.add(row);
        }
        final indexed = <Map<String, dynamic>>[
          for (var i = 0; i < unique.length; i++)
            <String, dynamic>{
              'row': unique[i],
              'index': i,
              'height': eInt(es(unique[i]['quality'])),
            }
        ];
        indexed.sort((a, b) {
          final byHeight = eInt(b['height']) - eInt(a['height']);
          return byHeight != 0 ? byHeight : eInt(a['index']) - eInt(b['index']);
        });
        return <EStream>[for (final entry in indexed) _toStream(eMap(entry['row']))];
      });

  // ---- query ----

  Map<String, dynamic>? _buildQuery(EQuery query) {
    final isTv = query.isTv;
    if (!RegExp(r'^\d+$').hasMatch(query.tmdbId)) return null;
    if (!isTv && !query.isMovie) return null;
    if (isTv && (query.season <= 0 || query.episode <= 0)) return null;
    return <String, dynamic>{
      'type': query.mediaType,
      'id': query.tmdbId,
      'season': isTv ? query.season : null,
      'episode': isTv ? query.episode : null,
    };
  }

  // ---- api ----

  Future<dynamic> _fetchJson(String url, [Map<String, String>? headers]) async {
    final response = await eHttp(url, headers: headers ?? _headers);
    if (!_ok(response)) return null;
    return _decode(eHttpBody(response));
  }

  Future<Map<String, dynamic>?> _fetchTmdbInfo(
      String id, String type) async {
    final data = await _fetchJson(
        '$_tmdbApi/$type/$id?api_key=${Uri.encodeComponent(kTmdbKey)}',
        <String, String>{'User-Agent': _userAgent, 'Accept': 'application/json'});
    if (data is! Map) return null;
    final map = eMap(data);
    final titles = <String>[];
    for (final raw in <dynamic>[
      map['title'],
      map['name'],
      map['original_title'],
      map['original_name'],
    ]) {
      final normalized = _normalizeTitle(raw);
      if (raw is String && normalized.isNotEmpty && !titles.contains(normalized)) {
        titles.add(normalized);
      }
    }
    if (titles.isEmpty) return null;
    final date = eTruthy(map['release_date'])
        ? map['release_date']
        : map['first_air_date'];
    final year = _parseInt(eSlice(es(date), 0, 4));
    return <String, dynamic>{
      'titles': titles,
      'year': year == null || year == 0 ? null : year,
      'queries': <dynamic>[
        eTruthy(map['title']) ? map['title'] : map['name'],
        eTruthy(map['original_title'])
            ? map['original_title']
            : map['original_name'],
      ],
    };
  }

  /// Flattens the search answer's movie and tvseries lists.
  List<Map<String, dynamic>> _toCandidates(dynamic data, bool isTv) {
    final out = <Map<String, dynamic>>[];
    if (data is! Map) return out;
    for (final key in <String>['movie', 'tvseries']) {
      final list = data[key] is List ? data[key] as List : const <dynamic>[];
      for (final raw in list) {
        if (raw is! Map || raw['videos_id'] == null) continue;
        final item = eMap(raw);
        final title = item['title'] is String ? es(item['title']).trim() : '';
        if (title.isEmpty) continue;
        final flag = item['is_tvseries'] == null ? null : es(item['is_tvseries']);
        final isSeries = flag == '1'
            ? true
            : (flag == '0' ? false : key == 'tvseries');
        if (isSeries != isTv) continue;
        final cleaned = _cleanTitle(title);
        out.add(<String, dynamic>{
          'id': es(item['videos_id']),
          'name': _normalizeTitle(cleaned['name']),
          'season': cleaned['season'],
          'year': _parseInt(eSlice(es(item['release']), 0, 4)),
        });
      }
    }
    return out;
  }

  // ---- stream rows ----

  static String _qualityOf(String url) {
    final match = RegExp(r'(2160|1440|1080|720|480|360)').firstMatch(url);
    return match == null ? 'Auto' : '${match.group(1)}p';
  }

  List<Map<String, dynamic>> _buildRows(
      Object? file, Object? label, Object? fileType, Object? subs) {
    if (file is! String) return <Map<String, dynamic>>[];
    if (!file.startsWith('http')) return <Map<String, dynamic>>[];
    final lower = file.toLowerCase();
    final type = eLower(fileType);
    final isHls = lower.contains('.m3u8') || type == 'hls';
    final isDash = !isHls && (lower.contains('.mpd') || type == 'dash');
    final subtitles = <Map<String, dynamic>>[];
    for (final raw in eList(subs)) {
      final sub = eMap(raw);
      final url = sub['url'];
      if (url is! String) continue;
      if (!url.startsWith('http')) continue;
      subtitles.add(<String, dynamic>{
        'url': url,
        'language': eTruthy(sub['language'])
            ? sub['language']
            : (eTruthy(sub['srclang'])
                ? sub['srclang']
                : (eTruthy(sub['kind']) ? sub['kind'] : 'Subtitle')),
      });
    }
    final quality = _qualityOf(file);
    if (quality == '480p' || quality == '360p') return <Map<String, dynamic>>[];
    return <Map<String, dynamic>>[
      <String, dynamic>{
        'label': label is String ? label : '',
        'url': file,
        'quality': quality,
        'isHls': isHls,
        'isDash': isDash,
        'subtitles': subtitles,
      }
    ];
  }

  EStream _toStream(Map<String, dynamic> row) {
    var label = _provider;
    final extra = _formatServer(es(row['label']).trim());
    if (extra.isNotEmpty && extra != _provider) label += ' • $extra';
    return EStream(
      url: es(row['url']),
      label: label,
      quality: es(row['quality']),
      headers: <String, String>{'User-Agent': _playerUserAgent},
      subtitles: <ESubtitle>[
        for (final sub in eList(row['subtitles']))
          ESubtitle(
            url: es(eMap(sub)['url']),
            label: es(eMap(sub)['language']),
            language: es(eMap(sub)['language']),
          )
      ],
    );
  }

  /// "SERVER #1" style labels become "Server <roman>" (or the plain text).
  static String _formatServer(String label) {
    final match = RegExp(r'^SERVER\s*#\s*(.+)$', caseSensitive: false)
        .firstMatch(label);
    if (match == null) return label;
    final rest = es(match.group(1)).trim();
    if (RegExp(r'^\d+$').hasMatch(rest)) {
      var number = eInt(rest);
      if (number < 1 || number > 3999) return 'Server $number';
      const pairs = <List<dynamic>>[
        <dynamic>[1000, 'M'],
        <dynamic>[900, 'CM'],
        <dynamic>[500, 'D'],
        <dynamic>[400, 'CD'],
        <dynamic>[100, 'C'],
        <dynamic>[90, 'XC'],
        <dynamic>[50, 'L'],
        <dynamic>[40, 'XL'],
        <dynamic>[10, 'X'],
        <dynamic>[9, 'IX'],
        <dynamic>[5, 'V'],
        <dynamic>[4, 'IV'],
        <dynamic>[1, 'I'],
      ];
      final roman = StringBuffer();
      for (final pair in pairs) {
        while (number >= eInt(pair[0])) {
          roman.write(es(pair[1]));
          number -= eInt(pair[0]);
        }
      }
      return 'Server $roman';
    }
    if (rest.isEmpty) return '';
    return '${rest[0].toUpperCase()}${rest.substring(1).toLowerCase()}';
  }

  // ---- title cleaning ----

  /// Strips bracketed tags and a trailing season marker from a title.
  static Map<String, dynamic> _cleanTitle(String title) {
    var text = title
        .replaceAll(RegExp(r'\([^)]*\)|\[[^\]]*\]'), ' ')
        .replaceAll(
            RegExp(
                r'\s*\b(Dual\s+Audio|Hindi\s+Dubbed(?:\s+Movie)?|Bangla\s+Dubbed(?:\s+Movie)?|Dubbed|Full\s+Movie)\b.*$',
                caseSensitive: false),
            ' ')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
    int? found;
    final match = RegExp(r'\s*[-\u2013]?\s*(?:S(\d{1,2})|Season\s*(\d+))\s*$',
            caseSensitive: false)
        .firstMatch(text);
    if (match != null) {
      final first = match.group(1);
      final second = match.group(2);
      found = int.tryParse(
          first != null && first.isNotEmpty ? first : (second ?? ''));
      text = eSlice(text, 0, match.start);
    }
    text = text.replaceAll(RegExp(r'\s+'), ' ').trim();
    return <String, dynamic>{'name': text.isEmpty ? title : text, 'season': found};
  }

  // ---- matching ----

  static String _normalizeTitle(Object? value) =>
      eLower(value).replaceAll(RegExp(r'[^a-z0-9]+'), ' ').trim();

  static int _scoreTitleMatch(Object? candidate, Object? expected) {
    final c = es(candidate);
    return c.isNotEmpty && c == es(expected) ? 2 : 0;
  }

  static bool _isYearMatch(Object? year, Object? expected) {
    final y = _parseInt(year);
    final e = _parseInt(expected);
    if (y == null || y == 0 || e == null || e == 0) return true;
    return (y - e).abs() <= 1;
  }

  static int? _numberIn(Object? label) {
    final match = RegExp(r'(\d+)').firstMatch(es(label));
    return match == null ? null : eInt(match.group(1));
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

  static int? _parseInt(Object? raw) {
    final match = RegExp(r'^\s*([+-]?\d+)').firstMatch(es(raw));
    if (match == null) return null;
    return int.tryParse(match.group(1) ?? '');
  }
}
