// Cno, ported from the Eclipsia CloudStream source `sylphera.js`.
//
// Loads the Cno media detail for a TMDB id, checks it against TMDB metadata,
// then parses each HLS master playlist by hand: 2160p and 1080p variants are
// kept, and a single-variant playlist whose path carries a resolution folder
// is expanded into the 2160p/1080p urls of that folder.

import 'dart:convert';

import 'eclipsia_framework.dart';

class SylpheraSource extends ESiteSource {
  @override
  String get id => 'sylphera';

  @override
  String get name => 'Cno';

  @override
  String get siteUrl => 'https://cno.to';

  static const String _base = 'https://cno.to';
  static const String _userAgent =
      'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 '
      '(KHTML, like Gecko) Chrome/157.0.0.0 Safari/537.36';
  static const Map<String, String> _headers = <String, String>{
    'User-Agent': _userAgent,
    'Referer': '$_base/',
    'Accept': '*/*',
    'Sec-Fetch-Site': 'same-origin',
  };

  @override
  Future<List<EStream>> streams(EQuery query) => guard(() async {
        final isTvShow = query.isTv;
        if (!RegExp(r'^\d+$').hasMatch(query.tmdbId)) return const <EStream>[];
        if (!isTvShow && !query.isMovie) return const <EStream>[];
        if (isTvShow && (query.season <= 0 || query.episode <= 0)) {
          return const <EStream>[];
        }

        final mediaPath = (isTvShow ? 'tv/' : 'movie/') + query.tmdbId;
        final episodeSuffix =
            isTvShow ? '/${query.season}/${query.episode}' : '';
        final steps = isTvShow ? <int>[1, 0, 2] : <int>[1, 0];

        final results = await eRunAll<dynamic>(steps, (step) async {
          if (step == 0) {
            return _fetchTmdbMetadata(query.tmdbId, query.mediaType);
          }
          if (step == 1) {
            return _fetchJson(
                '$_base/api/$mediaPath${isTvShow ? '/episode$episodeSuffix' : ''}',
                _headers);
          }
          return _fetchJson('$_base/api/$mediaPath', _headers);
        });

        final mediaDetail = results[0];
        final tmdbMetadata = results[1];
        final showDetail = results.length > 2 ? results[2] : null;
        final entry = isTvShow ? showDetail : mediaDetail;
        if (!_matchesExpectedMedia(entry, tmdbMetadata, query.tmdbId)) {
          return const <EStream>[];
        }

        final sources = mediaDetail is Map && mediaDetail['sources'] is List
            ? eMapList(mediaDetail['sources'])
            : const <Map<String, dynamic>>[];
        final masterUrls = <String>[];
        for (final source in sources) {
          if (es(source['kind']) == 'hls' && es(source['url']).isNotEmpty) {
            masterUrls.add(_resolveUrl('$_base/', es(source['url'])));
          }
        }

        var streams = await _fetchAllMasterStreams(masterUrls);
        if (streams.isEmpty) {
          streams = await _fetchAllMasterStreams(<String>[
            for (final serverId in <int>[18, 19, 20, 21, 22, 23])
              '$_base/api/s/$serverId/$mediaPath$episodeSuffix?v=3'
          ]);
        }
        return _dedupeAndSort(streams);
      });

  Future<Map<String, dynamic>?> _fetchTmdbMetadata(
      String id, String type) async {
    final payload =
        await _fetchJson('$kTmdbApi/$type/$id?api_key=$kTmdbKey', <String, String>{
      'User-Agent': _userAgent,
    });
    if (payload is! Map) return null;
    final data = eMap(payload);
    if (!eTruthy(data['id'])) return null;
    final date = es(data['release_date']).isNotEmpty
        ? es(data['release_date'])
        : es(data['first_air_date']);
    return <String, dynamic>{
      'title': es(data['title']).isNotEmpty
          ? es(data['title'])
          : es(data['name']),
      'year': eInt(eSlice(date, 0, 4)),
    };
  }

  Future<Map<String, dynamic>?> _fetchText(
      String url, Map<String, String> headers) async {
    if (url.isEmpty) return null;
    final response = await eHttp(url, headers: headers);
    if (response.isEmpty) return null;
    final status = eInt(response['status'], 200);
    if (status < 200 || status >= 300) return null;
    return <String, dynamic>{
      'body': eHttpBody(response),
      'finalUrl': eHttpUrl(response, url),
    };
  }

  Future<dynamic> _fetchJson(String url, Map<String, String> headers) async {
    final result = await _fetchText(url, headers);
    if (result == null) return null;
    try {
      return jsonDecode(es(result['body']));
    } catch (_) {
      return null;
    }
  }

  static String _normalizeTitle(Object? title) => eLower(title)
      .replaceAll('&', ' and ')
      .replaceAll(RegExp(r'[^a-z0-9]+'), ' ')
      .trim();

  static bool _matchesExpectedMedia(
      Object? rawEntry, Object? rawTmdb, String id) {
    if (rawEntry is! Map) return false;
    final entry = eMap(rawEntry);
    if (es(entry['id']) != id) return false;
    final tmdb = eMap(rawTmdb);
    final title = es(tmdb['title']);
    if (title.isNotEmpty) {
      if (_normalizeTitle(entry['title']) != _normalizeTitle(title)) {
        return false;
      }
      final siteYear = eInt(entry['year']);
      final tmdbYear = eInt(tmdb['year']);
      if (tmdbYear != 0 && siteYear != 0 && (siteYear - tmdbYear).abs() > 1) {
        return false;
      }
    }
    return true;
  }

  /// Resolves [reference] against the origin and directory of [baseUrl].
  static String _resolveUrl(String baseUrl, String reference) {
    if (RegExp(r'^https?://', caseSensitive: false).hasMatch(reference)) {
      return reference;
    }
    final baseMatch = RegExp(r'^(https?://[^/?#]+)([^?#]*)',
            caseSensitive: false)
        .firstMatch(baseUrl);
    if (baseMatch == null) return reference;
    final origin = baseMatch.group(1) ?? '';
    final path = baseMatch.group(2) ?? '';
    if (reference.startsWith('//')) {
      return '${baseUrl.split(':').first}:$reference';
    }
    if (reference.startsWith('/')) return '$origin$reference';
    return origin + path.replaceFirst(RegExp(r'[^/]*$'), '') + reference;
  }

  static String? _findVariantUri(List<String> lines, int index) {
    for (var i = index + 1; i < lines.length; i++) {
      final candidate = lines[i].trim();
      if (candidate.isNotEmpty && !candidate.startsWith('#')) return candidate;
    }
    return null;
  }

  static List<Map<String, dynamic>> _selectVariant(
      List<Map<String, dynamic>> variants,
      String quality,
      bool Function(Map<String, dynamic>) predicate) {
    for (final variant in variants) {
      if (predicate(variant)) {
        return <Map<String, dynamic>>[
          <String, dynamic>{'url': variant['url'], 'quality': quality}
        ];
      }
    }
    return const <Map<String, dynamic>>[];
  }

  static List<Map<String, dynamic>> _parseHlsVariants(
      String playlistText, String playlistUrl) {
    if (playlistText.isEmpty ||
        !playlistText.contains('#EXT-X-STREAM-INF')) {
      return const <Map<String, dynamic>>[];
    }

    final lines = playlistText.split(RegExp(r'\r?\n'));
    final variants = <Map<String, dynamic>>[];
    for (var index = 0; index < lines.length; index++) {
      final resolution =
          RegExp(r'RESOLUTION=\d+x(\d+)', caseSensitive: false)
              .firstMatch(lines[index]);
      if (resolution == null) continue;
      final variantUri = _findVariantUri(lines, index);
      if (variantUri == null) continue;
      variants.add(<String, dynamic>{
        'url': _resolveUrl(playlistUrl, variantUri),
        'height': eInt(resolution.group(1)),
      });
    }

    if (variants.length == 1) {
      final pathMatch = RegExp(r'^(.*/)(\d{3,4})x(\d{3,4})/([^/?#]+)(\?.*)?$')
          .firstMatch(es(variants[0]['url']));
      if (pathMatch != null) {
        final query = pathMatch.group(5) ?? '';
        final file = pathMatch.group(4) ?? '';
        final prefix = pathMatch.group(1) ?? '';
        return <Map<String, dynamic>>[
          <String, dynamic>{
            'url': '${prefix}3840x2160/$file$query',
            'quality': '2160p',
          },
          <String, dynamic>{
            'url': '${prefix}1920x1080/$file$query',
            'quality': '1080p',
          },
        ];
      }
    }

    return <Map<String, dynamic>>[
      ..._selectVariant(
          variants, '2160p', (variant) => eInt(variant['height']) >= 2100),
      ..._selectVariant(
          variants,
          '1080p',
          (variant) =>
              eInt(variant['height']) >= 1000 &&
              eInt(variant['height']) < 1400),
    ];
  }

  Future<List<EStream>> _fetchMasterStreams(dynamic rawUrl) async {
    final masterUrl = es(rawUrl);
    final playlist = await _fetchText(masterUrl, _headers);
    if (playlist == null) return const <EStream>[];
    final out = <EStream>[];
    for (final variant
        in _parseHlsVariants(es(playlist['body']), es(playlist['finalUrl']))) {
      final quality = es(variant['quality']);
      out.add(EStream(
        url: es(variant['url']),
        label: 'Cno • $quality',
        quality: quality,
        headers: <String, String>{
          'User-Agent': _userAgent,
          'Referer': '$_base/',
        },
      ));
    }
    return out;
  }

  Future<List<EStream>> _fetchAllMasterStreams(List<String> masterUrls) async {
    final groups =
        await eRunAll<List<EStream>>(masterUrls, _fetchMasterStreams);
    final merged = <EStream>[];
    for (final group in groups) {
      if (group != null) merged.addAll(group);
    }
    return merged;
  }

  /// 2160p first, stable inside each quality, duplicate urls dropped.
  static List<EStream> _dedupeAndSort(List<EStream> streams) {
    final seen = <String>{};
    final kept = <_RankedStream>[];
    for (final stream in streams) {
      if (!seen.add(stream.url)) continue;
      kept.add(_RankedStream(
          stream, kept.length, stream.quality == '2160p' ? 1 : 0));
    }
    kept.sort((a, b) {
      final byRank = b.rank.compareTo(a.rank);
      if (byRank != 0) return byRank;
      return a.index.compareTo(b.index);
    });
    return [for (final entry in kept) entry.stream];
  }
}

class _RankedStream {
  const _RankedStream(this.stream, this.index, this.rank);

  final EStream stream;
  final int index;
  final int rank;
}
