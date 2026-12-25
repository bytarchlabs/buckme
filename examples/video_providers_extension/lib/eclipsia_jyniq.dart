// Wikimedia Commons, ported from the Eclipsia CloudStream source `jyniq.js`.
//
// Movie only. Finds the film on TMDB, looks for its Wikipedia article, collects
// video file titles (webm/mp4/ogv/ogg) from the article's images, then asks
// Commons for their image info and keeps the videos long enough to be a film.

import 'eclipsia_framework.dart';

class JyniqSource extends ESiteSource {
  @override
  String get id => 'jyniq';

  @override
  String get name => 'Wikimedia';

  @override
  String get siteUrl => 'https://commons.wikimedia.org';

  static const String _commonsApi = 'https://commons.wikimedia.org/w/api.php';
  static const String _wikipediaApi = 'https://en.wikipedia.org/w/api.php';
  static const String _commonsReferer = 'https://commons.wikimedia.org/';
  static const String _userAgent =
      'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 '
      '(KHTML, like Gecko) Chrome/157.0 Safari/537.36';
  static const Map<String, String> _requestHeaders = <String, String>{
    'User-Agent': _userAgent,
    'Accept': 'application/json',
  };
  static const String _imageInfoProps = 'url|size|metadata';

  /// The original's `minSeconds` setting defaults to six minutes.
  static const int _minDurSecs = 360;

  @override
  Future<List<EStream>> streams(EQuery query) => guard(() async {
        if (!query.isMovie) return const <EStream>[];
        if (!RegExp(r'^\d+$').hasMatch(query.tmdbId)) return const <EStream>[];

        final movieData = await _fetchJson(
            '$kTmdbApi/movie/${query.tmdbId}?api_key=$kTmdbKey');
        final movie = _movieMetadata(movieData);
        if (movie == null) return const <EStream>[];

        final fileTitles = await _discoverFilmVideoFiles(
            movie['title']!, movie['year']!, movie['originalTitle']!);
        if (fileTitles.isEmpty) return const <EStream>[];
        final pages = await _batchFetchCommonsImageInfo(fileTitles);
        return _gather(pages);
      });

  Future<dynamic> _fetchJson(String url) =>
      eFetchJson(url, headers: _requestHeaders);

  static Map<String, String>? _movieMetadata(Object? data) {
    final movie = eMap(data);
    final title = es(movie['title']);
    if (title.isEmpty) return null;
    return <String, String>{
      'title': title,
      'year': eSlice(es(movie['release_date']), 0, 4),
      'originalTitle': es(movie['original_title']).isNotEmpty
          ? es(movie['original_title'])
          : title,
    };
  }

  /// Candidate article titles, most specific first.
  static List<String> _candidateTitles(
      String title, String year, String originalTitle) {
    final candidates = <String>[];
    if (year.isNotEmpty) {
      candidates.add('$title ($year film)');
      if (originalTitle != title) {
        candidates.add('$originalTitle ($year film)');
      }
    }
    candidates.add('$title (film)');
    candidates.add(title);
    if (originalTitle != title) candidates.add('$originalTitle (film)');
    return candidates;
  }

  Future<List<String>> _queryWikipediaVideoFiles(List<String> titles) async {
    final url = '$_wikipediaApi?action=query&format=json&formatversion=2'
        '&titles=${Uri.encodeComponent(titles.join('|'))}'
        '&prop=images&imlimit=50';
    final data = await _fetchJson(url);
    return _extractVideoFileTitles(
        eList(eMap(eMap(data)['query'])['pages']));
  }

  static List<String> _extractVideoFileTitles(List<dynamic> pages) {
    final seen = <String>{};
    final videoFiles = <String>[];
    for (final rawPage in pages) {
      final page = eMap(rawPage);
      if (eTruthy(page['missing'])) continue;
      for (final rawImage in eList(page['images'])) {
        final title = es(eMap(rawImage)['title']);
        if (RegExp(r'\.(webm|mp4|ogv|ogg)(\?|$)', caseSensitive: false)
                .hasMatch(title) &&
            seen.add(title)) {
          videoFiles.add(title);
        }
      }
    }
    return videoFiles;
  }

  Future<List<String>> _searchVideoFiles(String title, String year) async {
    final terms = <String>[title, year, 'film']
        .where((part) => part.isNotEmpty)
        .join(' ');
    final url = '$_wikipediaApi?action=query&format=json&formatversion=2'
        '&list=search&srsearch=${Uri.encodeComponent(terms)}'
        '&srlimit=5&srnamespace=0';
    final data = await _fetchJson(url);
    final results = eList(eMap(eMap(data)['query'])['search']);
    if (results.isEmpty) return const <String>[];
    return _queryWikipediaVideoFiles(
        results.take(3).map((result) => es(eMap(result)['title'])).toList());
  }

  Future<List<String>> _discoverFilmVideoFiles(
      String title, String year, String originalTitle) async {
    final lists = await eRunAll<List<String>>(['pages', 'search'], (task) async {
      if (task == 'pages') {
        return _queryWikipediaVideoFiles(
            _candidateTitles(title, year, originalTitle));
      }
      return _searchVideoFiles(title, year);
    });
    final primary = lists[0] ?? const <String>[];
    return primary.isNotEmpty ? primary : (lists[1] ?? const <String>[]);
  }

  Future<List<Map<String, dynamic>>> _batchFetchCommonsImageInfo(
      List<String> fileTitles) async {
    if (fileTitles.isEmpty) return const <Map<String, dynamic>>[];
    const batchSize = 20;
    final batches = <List<String>>[];
    for (var i = 0; i < fileTitles.length; i += batchSize) {
      final end =
          i + batchSize > fileTitles.length ? fileTitles.length : i + batchSize;
      batches.add(fileTitles.sublist(i, end));
    }

    final results = await eRunAll<List<dynamic>>(batches, (batch) async {
      final titles = (batch as List).cast<String>();
      final url = '$_commonsApi?action=query&format=json&formatversion=2'
          '&prop=imageinfo&iiprop=$_imageInfoProps'
          '&titles=${Uri.encodeComponent(titles.join('|'))}';
      final data = await _fetchJson(url);
      return eList(eMap(eMap(data)['query'])['pages']);
    });

    final pages = <Map<String, dynamic>>[];
    for (final result in results) {
      if (result == null) continue;
      for (final raw in result) {
        pages.add(eMap(raw));
      }
    }
    return pages.where((page) {
      final imageInfo = eList(page['imageinfo']);
      return !eTruthy(page['missing']) &&
          imageInfo.isNotEmpty &&
          es(eMap(imageInfo[0])['url']).isNotEmpty;
    }).toList();
  }

  /// A metadata entry of a Commons image info (`[{name, value}, ...]`).
  static Object? _metadataValue(
      Map<String, dynamic> imageInfo, String name) {
    for (final raw in eList(imageInfo['metadata'])) {
      final entry = eMap(raw);
      if (es(entry['name']) == name) return entry['value'];
    }
    return null;
  }

  static double _playtimeSeconds(Map<String, dynamic> imageInfo) {
    final text = es(_metadataValue(imageInfo, 'playtime_seconds')).trim();
    // parseFloat: the leading number of the string, if any.
    final match =
        RegExp(r'^[+-]?(?:\d+\.?\d*|\.\d+)(?:[eE][+-]?\d+)?').firstMatch(text);
    if (match == null) return 0;
    final seconds = double.tryParse(match.group(0) ?? '');
    return seconds == null || seconds.isNaN ? 0 : seconds;
  }

  static int _videoWidth(Map<String, dynamic> imageInfo) =>
      eInt(_metadataValue(imageInfo, 'width'));

  static String _qualityOf(int width) {
    if (width >= 3840) return '2160p';
    if (width >= 1920) return '1080p';
    if (width >= 1280) return '720p';
    if (width >= 640) return '480p';
    if (width > 0) return 'SD';
    return 'Auto';
  }

  static String _containerFormat(String url) {
    if (RegExp(r'\.mp4(\?|$)', caseSensitive: false).hasMatch(url)) {
      return 'MP4';
    }
    if (RegExp(r'\.webm(\?|$)', caseSensitive: false).hasMatch(url)) {
      return 'WebM';
    }
    return 'OGV';
  }

  static EStream? _toStream(Map<String, dynamic> page) {
    final imageInfoList = eList(page['imageinfo']);
    if (imageInfoList.isEmpty) return null;
    final imageInfo = eMap(imageInfoList[0]);
    final url = es(imageInfo['url']);
    if (url.isEmpty || _playtimeSeconds(imageInfo) < _minDurSecs) return null;
    return EStream(
      url: url,
      label: 'Wikimedia • ${_containerFormat(url)}',
      quality: _qualityOf(_videoWidth(imageInfo)),
      headers: <String, String>{
        'User-Agent': _userAgent,
        'Referer': _commonsReferer,
      },
    );
  }

  static List<EStream> _gather(List<Map<String, dynamic>> pages) {
    final seen = <String>{};
    final out = <EStream>[];
    for (final page in pages) {
      final stream = _toStream(page);
      if (stream == null || stream.url.isEmpty || !seen.add(stream.url)) {
        continue;
      }
      out.add(stream);
    }
    return out;
  }
}
