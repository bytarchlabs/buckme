// FshareTV, ported from the Eclipsia CloudStream source `fyndra.js`.
//
// Movies only: the TMDB title is looked up in the site's autocomplete API,
// the best-scoring movie page is opened, and the file ids embedded in
// `Movie.setSource('...')` are resolved through /api/file/<id>/source.
// Sources are ranked by quality; backup storage is used only when nothing
// primary exists.

import 'dart:convert';

import 'eclipsia_framework.dart';

class FyndraSource extends ESiteSource {
  @override
  String get id => 'fyndra';

  @override
  String get name => 'Fyndra.';

  @override
  String get siteUrl => 'https://fsharetv.co';

  static const String _base = 'https://fsharetv.co';
  static const String _tmdbApi = 'https://api.themoviedb.org/3';
  static const String _userAgent =
      'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 '
      '(KHTML, like Gecko) Chrome/157.0.0.0 Safari/537.36';

  @override
  Future<List<EStream>> streams(EQuery query) => guard(() async {
        final tmdbId = query.tmdbId;
        if (!query.isMovie || !RegExp(r'^\d+$').hasMatch(tmdbId)) {
          return const <EStream>[];
        }
        final metadata = await _fetchMovieMetadata(tmdbId);
        if (metadata == null) return const <EStream>[];
        final pageUrl = await _findMoviePageUrl(metadata);
        if (pageUrl == null || pageUrl.isEmpty) return const <EStream>[];
        return _collectStreams(pageUrl);
      });

  // ---- page and api fetching ----

  Map<String, String> get _pageHeaders => <String, String>{
        'Referer': '$_base/',
        'User-Agent': _userAgent,
      };

  Map<String, String> _apiHeaders(String referer) => <String, String>{
        'Accept': 'application/json',
        'X-Requested-With': 'XMLHttpRequest',
        'Referer': referer,
        'User-Agent': _userAgent,
      };

  /// The page text, or null on a failed request.
  Future<String?> _fetchText(String url, Map<String, String> headers) async {
    final response = await eHttp(url, headers: headers);
    if (!_ok(response)) return null;
    return eHttpBody(response);
  }

  Future<dynamic> _fetchJson(String url, [Map<String, String>? headers]) async {
    final text = await _fetchText(url, headers ?? const <String, String>{});
    if (text == null) return null;
    try {
      return jsonDecode(text);
    } catch (_) {
      return null;
    }
  }

  static String _toAbsoluteUrl(String path) {
    if (path.isEmpty) return '';
    if (RegExp(r'^https?://', caseSensitive: false).hasMatch(path)) return path;
    return '$_base${path.startsWith('/') ? '' : '/'}$path';
  }

  // ---- metadata and page discovery ----

  Future<Map<String, dynamic>?> _fetchMovieMetadata(String tmdbId) async {
    final details = await _fetchJson(
        '$_tmdbApi/movie/$tmdbId?api_key=${Uri.encodeComponent(kTmdbKey)}');
    final map = eMap(details);
    if (map.isEmpty) return null;
    final titles = _removeDuplicates(<Object?>[
      map['title'],
      map['original_title'],
    ].map((title) => eTruthy(title) ? es(title).trim() : '').where((title) => title.isNotEmpty).toList());
    if (titles.isEmpty) return null;
    final releaseYear = _parseInt(eSlice(es(map['release_date']), 0, 4));
    return <String, dynamic>{
      'titles': titles,
      'releaseYear': releaseYear,
      'imdbId': eTruthy(map['imdb_id']) ? es(map['imdb_id']) : '',
    };
  }

  Future<List<Map<String, dynamic>>> _searchMoviesByTitle(String title) async {
    final data = await _fetchJson(
        '$_base/api/movie/autocomplete-search?query=${Uri.encodeComponent(title)}',
        _apiHeaders('$_base/'));
    final movies = eMap(eMap(data)['data'])['movies'];
    if (movies is! List) return <Map<String, dynamic>>[];
    return <Map<String, dynamic>>[
      for (final raw in movies)
        if (raw is Map && eTruthy(eMap(raw)['uri']) && eTruthy(eMap(raw)['title']))
          eMap(raw)
    ];
  }

  int _scoreMovieMatch(
      Map<String, dynamic> candidate, Map<String, dynamic> metadata) {
    final normalizedTitles = [
      for (final title in eList(metadata['titles'])) _normalizeTitle(title)
    ];
    final candidateYear = _parseInt(candidate['year']);
    final imdbId = es(metadata['imdbId']);
    if (imdbId.isNotEmpty && es(candidate['imdb_id']) == imdbId) return 100;
    if (!normalizedTitles.contains(_normalizeTitle(candidate['title']))) {
      return 0;
    }
    final releaseYear = metadata['releaseYear'] as int?;
    if (releaseYear == null || candidateYear == null) return 1;
    final difference = (candidateYear - releaseYear).abs();
    if (difference == 0) return 3;
    return difference == 1 ? 2 : 0;
  }

  Future<String?> _findMoviePageUrl(Map<String, dynamic> metadata) async {
    final searchResults = await eRunAll<List<Map<String, dynamic>>>(
        eList(metadata['titles']), (title) => _searchMoviesByTitle(es(title)));
    Map<String, dynamic>? bestMatch;
    var bestScore = 0;
    for (final group in searchResults) {
      if (group == null) continue;
      for (final candidate in group) {
        final score = _scoreMovieMatch(candidate, metadata);
        if (score > bestScore) {
          bestScore = score;
          bestMatch = candidate;
        }
      }
    }
    return bestMatch == null ? null : _toAbsoluteUrl(es(bestMatch['uri']));
  }

  // ---- file sources ----

  /// The first two `Movie.setSource('...')` ids in the page.
  static List<String> _extractFileIds(String pageHtml) {
    final ids = <String>[];
    for (final id in eGroups(pageHtml, r"Movie\.setSource\(\s*'([^']+)'",
        caseSensitive: true)) {
      if (!ids.contains(id)) ids.add(id);
    }
    return ids.take(2).toList();
  }

  static List<dynamic> _collectFileSources(Map<String, dynamic> file) {
    var sources = <dynamic>[...eList(file['sources'])];
    for (final alternative in eList(file['alternatives'])) {
      if (alternative is List) sources = <dynamic>[...sources, ...alternative];
    }
    return sources;
  }

  Future<List<Map<String, dynamic>>> _fetchStreamEntries(
      String fileId, String pageUrl) async {
    final response =
        await _fetchJson('$_base/api/file/$fileId/source', _apiHeaders(pageUrl));
    final file = eMap(eMap(response)['data'])['file'];
    if (file is! Map) return <Map<String, dynamic>>[];
    final entries = <Map<String, dynamic>>[];
    for (final raw in _collectFileSources(eMap(file))) {
      final source = eMap(raw);
      final src = source['src'];
      if (src is! String || src.isEmpty) continue;
      if (RegExp(r'youtube', caseSensitive: false).hasMatch(es(source['type']))) {
        continue;
      }
      if (src.contains('youtube.com')) continue;
      entries.add(_toStreamEntry(source));
    }
    return entries;
  }

  static Map<String, dynamic> _toStreamEntry(Map<String, dynamic> source) {
    final qualityLabel = _resolveQualityLabel(source);
    final resolution = _parseResolution(
        eTruthy(source['quality']) ? source['quality'] : qualityLabel);
    return <String, dynamic>{
      'title': 'FshareTV • $qualityLabel',
      'url': _toAbsoluteUrl(es(source['src'])),
      'quality': resolution >= 2160
          ? '2160p'
          : (resolution > 0 ? '${resolution}p' : qualityLabel),
      'resolution': resolution,
      'rank': _toQualityRank(resolution),
      'isBackup': es(source['storage']) == '__backup',
    };
  }

  static String _resolveQualityLabel(Map<String, dynamic> source) {
    final label = es(source['label']).trim();
    if (label.isNotEmpty && !RegExp(r'^unknown$', caseSensitive: false).hasMatch(label)) {
      return label;
    }
    return eTruthy(source['quality']) ? '${source['quality']}p' : 'Auto';
  }

  static int _parseResolution(Object? text) {
    if (RegExp(r'4k|uhd', caseSensitive: false).hasMatch(es(text))) return 2160;
    return _parseInt(text) ?? 0;
  }

  static int _toQualityRank(int resolution) {
    if (resolution >= 2160) return 5;
    if (resolution >= 1080) return 4;
    if (resolution >= 720) return 3;
    if (resolution >= 480) return 2;
    if (resolution >= 360) return 1;
    return 0;
  }

  /// Unique urls, primary storage first, each group best quality first.
  static List<Map<String, dynamic>> _selectBestEntries(
      List<Map<String, dynamic>> entries) {
    final seenUrls = <String>{};
    final unique = <Map<String, dynamic>>[];
    for (final entry in entries) {
      if (!seenUrls.add(es(entry['url']))) continue;
      unique.add(entry);
    }
    int byQualityDescending(Map<String, dynamic> a, Map<String, dynamic> b) {
      final byRank = eInt(b['rank']) - eInt(a['rank']);
      return byRank != 0 ? byRank : eInt(b['resolution']) - eInt(a['resolution']);
    }

    final primary = _stableSort(
        unique.where((entry) => !eTruthy(entry['isBackup'])).toList(),
        byQualityDescending);
    final backup = _stableSort(
        unique.where((entry) => eTruthy(entry['isBackup'])).toList(),
        byQualityDescending);
    return primary.isNotEmpty ? primary : backup;
  }

  // ---- main flow ----

  Future<List<EStream>> _collectStreams(String pageUrl) async {
    final pageHtml = await _fetchText(pageUrl, _pageHeaders);
    if (pageHtml == null) return const <EStream>[];
    final entryGroups = await eRunAll<List<Map<String, dynamic>>>(
        _extractFileIds(pageHtml), (fileId) => _fetchStreamEntries(es(fileId), pageUrl));
    final entries = <Map<String, dynamic>>[];
    for (final group in entryGroups) {
      if (group != null) entries.addAll(group);
    }
    return <EStream>[
      for (final entry in _selectBestEntries(entries))
        EStream(
          url: es(entry['url']),
          label: es(entry['title']),
          quality: es(entry['quality']),
          headers: _pageHeaders,
        )
    ];
  }

  // ---- js-shaped helpers ----

  static bool _ok(Map<String, dynamic> response) {
    final status = eInt(response['status']);
    return status >= 200 && status < 300;
  }

  static String _normalizeTitle(Object? title) =>
      eLower(title).replaceAll(RegExp(r'[^a-z0-9]+'), ' ').trim();

  static List<String> _removeDuplicates(List<String> values) {
    final out = <String>[];
    for (final value in values) {
      if (!out.contains(value)) out.add(value);
    }
    return out;
  }

  static List<T> _stableSort<T>(
      List<T> items, int Function(T a, T b) compare) {
    final indexed = <MapEntry<int, T>>[
      for (var i = 0; i < items.length; i++) MapEntry(i, items[i])
    ];
    indexed.sort((a, b) {
      final result = compare(a.value, b.value);
      return result != 0 ? result : a.key - b.key;
    });
    return [for (final entry in indexed) entry.value];
  }

  /// `parseInt(x, 10)`, with null where the JS would get NaN.
  static int? _parseInt(Object? raw) {
    final match = RegExp(r'^\s*([+-]?\d+)').firstMatch(es(raw));
    if (match == null) return null;
    return int.tryParse(match.group(1) ?? '');
  }
}
