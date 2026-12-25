// Internet Archive, ported from the Eclipsia CloudStream source `brellor.js`.
//
// Finds the movie on TMDB, searches archive.org for a matching item, then
// serves its largest MP4 files through archive.org's /serve endpoint.

import 'eclipsia_framework.dart';

class BrellorSource extends ESiteSource {
  @override
  String get id => 'brellor';

  @override
  String get name => 'Internet Archive';

  @override
  String get siteUrl => 'https://archive.org';

  static const String _base = 'https://archive.org';
  static const String _userAgent =
      'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 '
      '(KHTML, like Gecko) Chrome/155.0 Safari/537.36';
  static const Map<String, String> _headers = <String, String>{
    'User-Agent': _userAgent,
    'Accept': 'application/json',
  };

  @override
  Future<List<EStream>> streams(EQuery query) => guard(() async {
        if (!query.isMovie || query.tmdbId.isEmpty) return const <EStream>[];
        final details = await eTmdb('/movie/${query.tmdbId}');
        final title = es(details['title']);
        if (title.isEmpty) return const <EStream>[];
        final year = es(details['release_date']);
        final docs = await _searchArchive(title, year);
        if (docs.isEmpty) return const <EStream>[];
        final replies = await eRunAll<List<EStream>>(
            docs.take(3).toList(), _streamsForIdentifier);
        return eDedupe(eGather(replies));
      });

  /// archive.org's advanced search, limited to movie items.
  Future<List<Map<String, dynamic>>> _searchArchive(
      String title, String year) async {
    var q = 'title:($title) AND mediatype:movies';
    final y = int.tryParse(year.length >= 4 ? year.substring(0, 4) : year);
    if (y != null) q += ' AND year:[${y - 1} TO ${y + 1}]';
    final url = '$_base/advancedsearch.php'
        '?q=${Uri.encodeQueryComponent(q)}'
        '&fl[]=identifier&fl[]=title&sort[]=downloads+desc&rows=3&output=json';
    final data = await eFetchJson(url, headers: _headers);
    final response = eMap(eMap(data)['response']);
    return eMapList(response['docs']);
  }

  /// The files of one archive item, as streams.
  Future<List<EStream>?> _streamsForIdentifier(dynamic rawDoc) async {
    final doc = eMap(rawDoc);
    final identifier = es(doc['identifier']);
    if (identifier.isEmpty) return null;
    final data = await eFetchJson(
        '$_base/metadata/${Uri.encodeQueryComponent(identifier)}',
        headers: _headers);
    if (data == null) return null;
    final metadata = eMap(eMap(data)['metadata']);
    final itemTitle = es(metadata['title']).isEmpty
        ? identifier
        : es(metadata['title']);
    final mp4s = <Map<String, dynamic>>[];
    for (final rawFile in eList(eMap(data)['files'])) {
      final file = eMap(rawFile);
      final name = es(file['name']);
      if (!RegExp(r'\.mp4$', caseSensitive: false).hasMatch(name)) continue;
      mp4s.add(<String, dynamic>{
        'name': name,
        'size': eInt(file['size']),
      });
    }
    final big = <Map<String, dynamic>>[
      for (final file in mp4s)
        if (eInt(file['size']) >= 50 * 1024 * 1024) file
    ];
    final pool = (big.isNotEmpty ? big : mp4s)
        .toList()
      ..sort((a, b) => eInt(b['size']).compareTo(eInt(a['size'])));
    final out = <EStream>[];
    for (final file in pool.take(3)) {
      final url = _serveUrl(identifier, es(file['name']));
      out.add(EStream(
        url: url,
        label: '$name • $itemTitle',
        quality: _qualityOf(es(file['name'])),
        headers: <String, String>{
          'User-Agent': _userAgent,
          'Referer': '$_base/details/$identifier',
        },
      ));
    }
    return out;
  }

  static String _serveUrl(String identifier, String fileName) {
    final parts = <String>[
      for (final part in fileName.split('/')) Uri.encodeComponent(part)
    ];
    return '$_base/serve/${Uri.encodeComponent(identifier)}/${parts.join('/')}';
  }

  static String _qualityOf(String name) {
    final n = name.toLowerCase();
    if (RegExp(r'2160|4k|uhd').hasMatch(n)) return '2160p';
    if (n.contains('1080')) return '1080p';
    if (n.contains('720')) return '720p';
    if (n.contains('480')) return '480p';
    if (n.contains('360')) return '360p';
    return 'Auto';
  }
}
