// Purstream, ported from the Eclipsia CloudStream source `wrenok.js`.
//
// Looks the title up on TMDB, finds the matching Purstream catalog entry by
// title, then reads the movie sheet or the episode stream list and keeps the
// HLS/MP4 urls.

import 'eclipsia_framework.dart';

class WrenokSource extends ESiteSource {
  @override
  String get id => 'wrenok';

  @override
  String get name => 'Purstream';

  @override
  String get siteUrl => 'https://purstream.sh';

  static const String _apiBase = 'https://api.purstream.vc/api/v1';
  static const String _userAgent =
      'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 '
      '(KHTML, like Gecko) Chrome/157.0.0.0 Safari/537.36';
  static const Map<String, String> _headers = <String, String>{
    'User-Agent': _userAgent,
    'Referer': 'https://purstream.sh/',
  };
  static const Map<String, int> _qualityRank = <String, int>{
    '4K': 4,
    '1080p': 3,
    '720p': 2,
  };

  @override
  Future<List<EStream>> streams(EQuery query) => guard(() async {
        if (!RegExp(r'^\d+$').hasMatch(query.tmdbId)) return const <EStream>[];
        if (!query.isMovie && !query.isTv) return const <EStream>[];
        if (query.isTv && (query.season <= 0 || query.episode <= 0)) {
          return const <EStream>[];
        }

        final type = query.isTv ? 'tv' : 'movie';
        final details = await eTmdb('/$type/${query.tmdbId}');
        final title = es(details['title']).isNotEmpty
            ? es(details['title'])
            : es(details['name']);
        if (title.isEmpty) return const <EStream>[];

        final match = await _findIdByTitle(title, type);
        if (match == null) return const <EStream>[];
        final id = es(match['id']);

        final streams = <EStream>[];
        if (query.isTv) {
          final sources =
              await _fetchEpisodeSources(id, query.season, query.episode);
          for (final source in sources) {
            streams.add(_toStream(
                es(source['stream_url']), source['source_name']));
          }
        } else {
          final sources = await _fetchMovieSources(id);
          for (final source in sources) {
            final url = es(source['url']);
            if (!RegExp(r'\.m3u8', caseSensitive: false).hasMatch(url) &&
                !RegExp(r'\.mp4', caseSensitive: false).hasMatch(url)) {
              continue;
            }
            streams.add(_toStream(url, source['name']));
          }
        }
        return _sortStreams(_unique(streams));
      });

  /// The catalog search, preferring an entry of the requested type.
  Future<Map<String, dynamic>?> _findIdByTitle(
      String title, String preferType) async {
    final data = await eFetchJson(
        '$_apiBase/search-bar/search/${Uri.encodeComponent(title)}',
        headers: _headers);
    final movies = eMap(eMap(eMap(data)['data'])['items'])['movies'];
    final items = eMapList(eMap(movies)['items']);
    if (items.isEmpty) return null;
    for (final item in items) {
      if (es(item['type']) == preferType) return item;
    }
    return items.first;
  }

  Future<List<Map<String, dynamic>>> _fetchMovieSources(String id) async {
    final data = await eFetchJson('$_apiBase/media/$id/sheet',
        headers: _headers);
    final items = eMap(eMap(data)['data'])['items'];
    if (!eTruthy(items)) return const <Map<String, dynamic>>[];
    return eMapList(eMap(items)['urls']);
  }

  Future<List<Map<String, dynamic>>> _fetchEpisodeSources(
      String id, int season, int episode) async {
    final data = await eFetchJson(
        '$_apiBase/stream/$id/episode?season=$season&episode=$episode',
        headers: _headers);
    final items = eMap(eMap(data)['data'])['items'];
    if (!eTruthy(items)) return const <Map<String, dynamic>>[];
    return eMapList(eMap(items)['sources']);
  }

  static EStream _toStream(String url, Object? rawQuality) {
    return EStream(
      url: url,
      label: 'Purstream • French • English',
      quality: _parseQuality(rawQuality),
      headers: _headers,
    );
  }

  static String _parseQuality(Object? raw) {
    final text = es(raw).toUpperCase();
    if (text.contains('4K')) return '4K';
    if (text.contains('1080')) return '1080p';
    if (text.contains('720')) return '720p';
    return '1080p';
  }

  /// Keeps only http(s) urls, first occurrence wins.
  static List<EStream> _unique(List<EStream> streams) {
    final seen = <String>{};
    final out = <EStream>[];
    for (final stream in streams) {
      if (!RegExp(r'^https?:', caseSensitive: false).hasMatch(stream.url)) {
        continue;
      }
      if (!seen.add(stream.url)) continue;
      out.add(stream);
    }
    return out;
  }

  /// Best quality first, stable on ties.
  static List<EStream> _sortStreams(List<EStream> streams) {
    final indexed = <MapEntry<int, EStream>>[
      for (var i = 0; i < streams.length; i++) MapEntry(i, streams[i])
    ];
    indexed.sort((a, b) {
      final rankA = _qualityRank[a.value.quality] ?? 1;
      final rankB = _qualityRank[b.value.quality] ?? 1;
      final byRank = rankB.compareTo(rankA);
      if (byRank != 0) return byRank;
      return a.key.compareTo(b.key);
    });
    return [for (final entry in indexed) entry.value];
  }
}
