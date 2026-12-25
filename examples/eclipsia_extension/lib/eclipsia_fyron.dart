// KissKH, ported from the Eclipsia CloudStream source `fyron.js`.
//
// Resolves the TMDB title, searches KissKH's drama list, picks the wanted
// episode, then asks the enc-dec helper for the keys that unlock the episode's
// video sources and subtitles.

import 'eclipsia_framework.dart';

class FyronSource extends ESiteSource {
  @override
  String get id => 'fyron';

  @override
  String get name => 'KissKH';

  @override
  String get siteUrl => 'https://kisskh.ovh';

  static const String _base = 'https://kisskh.ovh';
  static const String _encApi = 'https://enc-dec.app/api/enc-kisskh';

  @override
  Future<List<EStream>> streams(EQuery query) => guard(() async {
        if (!RegExp(r'^\d+$').hasMatch(query.tmdbId)) return const <EStream>[];
        if (!query.isMovie && !query.isTv) return const <EStream>[];
        if (query.isTv && (query.season <= 0 || query.episode <= 0)) {
          return const <EStream>[];
        }

        final endpoint = query.isTv ? 'tv' : 'movie';
        final details = await eTmdb('/$endpoint/${query.tmdbId}');
        final title = _firstDefined(
            [details['title'], details['name'], details['original_title']]);
        if (title.isEmpty) return const <EStream>[];

        final target = await _fetchEpisode(title, query);
        if (target == null) return const <EStream>[];
        final targetId = es(target['id']);

        final replies = await eRunAll<dynamic>(['sources', 'subtitles'],
            (item) async {
          if (item == 'sources') return _fetchSources(targetId);
          return _fetchSubtitles(targetId);
        });
        if (!eTruthy(replies[0])) return const <EStream>[];
        final subtitles = replies[1] is List<ESubtitle>
            ? replies[1] as List<ESubtitle>
            : const <ESubtitle>[];
        return _buildStreams(eMap(replies[0]), subtitles);
      });

  /// The first value that is not null/undefined (JS `firstDefined`).
  static String _firstDefined(List<Object?> values) {
    for (final value in values) {
      if (value != null) return es(value);
    }
    return '';
  }

  Future<Map<String, dynamic>?> _fetchEpisode(
      String title, EQuery query) async {
    final results = await eFetchJson(
        '$_base/api/DramaList/Search?q=${Uri.encodeComponent(title)}&type=0');
    if (results is! List || results.isEmpty) return null;
    final list = eMapList(results);
    final matched = _pickDrama(list, title);
    final detail = await eFetchJson(
        '$_base/api/DramaList/Drama/${matched['id']}?isq=false');
    final episodes = eMapList(eMap(detail)['episodes']);
    if (episodes.isEmpty) return null;
    return _pickEpisode(episodes, query);
  }

  static Map<String, dynamic> _pickDrama(
      List<Map<String, dynamic>> results, String title) {
    for (final result in results) {
      if (eLower(result['title']) == title.toLowerCase()) return result;
    }
    return results.first;
  }

  static Map<String, dynamic>? _pickEpisode(
      List<Map<String, dynamic>> episodes, EQuery query) {
    if (query.isMovie) return episodes.isEmpty ? null : episodes.last;
    for (final episode in episodes) {
      if (eInt(episode['number']) == query.episode) return episode;
    }
    return null;
  }

  Future<Map<String, dynamic>?> _fetchSources(String episodeId) async {
    final enc = await eFetchJson('$_encApi?text=$episodeId&type=vid');
    final key = es(eMap(enc)['result']);
    if (key.isEmpty) return null;
    final data = await eFetchJson(
        '$_base/api/DramaList/Episode/$episodeId.png?err=false&ts=&time=&kkey=$key');
    return data is Map ? eMap(data) : null;
  }

  Future<List<ESubtitle>> _fetchSubtitles(String episodeId) async {
    try {
      final enc = await eFetchJson('$_encApi?text=$episodeId&type=sub');
      final key = es(eMap(enc)['result']);
      if (key.isEmpty) return const <ESubtitle>[];
      final subs =
          await eFetchJson('$_base/api/Sub/$episodeId?kkey=$key');
      if (subs is! List || subs.isEmpty) return const <ESubtitle>[];
      final tracks = <ESubtitle>[];
      for (final raw in subs) {
        final sub = eMap(raw);
        final src = es(sub['src']);
        if (src.isEmpty) continue;
        final language =
            _firstDefined([sub['label'], sub['land'], 'Unknown']);
        tracks.add(ESubtitle(url: src, label: language, language: language));
      }
      return tracks;
    } catch (_) {
      return const <ESubtitle>[];
    }
  }

  static List<EStream> _buildStreams(
      Map<String, dynamic> sources, List<ESubtitle> subtitles) {
    const headers = <String, String>{
      'Referer': '$_base/',
      'User-Agent': _userAgent,
    };
    final raw = <Object?>[sources['Video'], sources['ThirdParty']];
    final seen = <String>{};
    final streams = <EStream>[];
    for (final item in raw) {
      if (!eTruthy(item)) continue;
      final link = _normalizeUrl(es(item));
      final String? label = link.contains('.m3u8')
          ? 'HLS'
          : link.contains('.mp4')
              ? 'MP4'
              : null;
      if (label == null || !seen.add(link)) continue;
      streams.add(EStream(
        url: link,
        label: 'Kisskh • $label',
        quality: 'Auto',
        headers: headers,
        subtitles: subtitles,
      ));
    }
    return streams;
  }

  static String _normalizeUrl(String url) =>
      url.startsWith('//') ? 'https:$url' : url;

  static const String _userAgent =
      'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 '
      '(KHTML, like Gecko) Chrome/157.0.0.0 Safari/537.36';
}
