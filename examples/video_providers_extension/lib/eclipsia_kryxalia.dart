// Vidly, ported from the Eclipsia CloudStream source `kryxalia.js`.
//
// The embed page for a TMDB id holds HLS urls; each playlist is parsed for its
// best height and subtitle tracks, and low-resolution variants are dropped.

import 'eclipsia_framework.dart';

class KryxaliaSource extends ESiteSource {
  @override
  String get id => 'kryxalia';

  @override
  String get name => 'Vidly';

  @override
  String get siteUrl => 'https://vidly.pro';

  static const String _base = 'https://vidly.pro';
  static const String _userAgent =
      'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 '
      '(KHTML, like Gecko) Chrome/157.0 Safari/537.36';

  static const Map<String, String> _headers = <String, String>{
    'User-Agent': _userAgent,
    'Referer': '$_base/',
  };

  @override
  Future<List<EStream>> streams(EQuery query) => guard(() async {
        final page = _pageUrl(query);
        if (page.isEmpty) return const <EStream>[];
        final html = await eFetch(page, headers: _headers);
        if (html.trim().isEmpty) return const <EStream>[];
        final candidates = _playlistUrls(html).take(4).toList();
        final replies = await eRunAll<EStream>(candidates, (raw) async {
          final url = es(raw);
          final text = await eFetch(url, headers: _headers);
          final playlist = eParseHls(text, url);
          final height = _heightOf(playlist);
          if (height >= 1 && height <= 719) return null;
          return EStream(
            url: url,
            label: 'Vidly • Multi-Dub',
            quality: height > 0 ? '${height}p' : '1080p',
            height: height,
            headers: _headers,
            subtitles: ePlaylistSubtitles(playlist),
          );
        });
        final streams = <EStream>[];
        for (final reply in replies) {
          if (reply != null) streams.add(reply);
        }
        return eSortStreams(streams);
      });

  static String _pageUrl(EQuery query) {
    if (!RegExp(r'^\d+$').hasMatch(query.tmdbId)) return '';
    if (!query.isMovie && !query.isTv) return '';
    if (query.isTv) {
      if (query.season <= 0 || query.episode <= 0) return '';
      return '$_base/embed/tv/${query.tmdbId}/${query.season}/${query.episode}';
    }
    return '$_base/embed/movie/${query.tmdbId}';
  }

  /// Every m3u8 url in the page, after unescaping the JSON-ish slashes.
  static List<String> _playlistUrls(String html) {
    final text = html
        .replaceAll(r'\/', '/')
        .replaceAll(r'\u0026', '&')
        .replaceAll(r'\u003d', '=')
        .replaceAll(r'\u003f', '?');
    final seen = <String>{};
    final out = <String>[];
    for (final match in RegExp(
            r'''https?://[^"'\s<>\\]+\.m3u8[^"'\s<>\\]*''',
            caseSensitive: false)
        .allMatches(text)) {
      final url = match.group(0)?.trim() ?? '';
      if (url.startsWith('http') && seen.add(url)) out.add(url);
    }
    return out;
  }

  static int _heightOf(Map<String, dynamic> playlist) {
    var height = 0;
    for (final variant in eMapList(playlist['variants'])) {
      final quality = eInt(variant['quality']);
      if (quality > height) height = quality;
    }
    return height;
  }
}
