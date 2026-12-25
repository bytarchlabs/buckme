// Circle FTP, ported from the Eclipsia CloudStream source `bdix-cf.js`.
//
// A BDIX file server with a JSON API: the TMDB title is searched in
// /api/posts, posts are grouped by cleaned title (plus year for non-anime),
// the best group is matched, and its detail pages yield the video links.

import 'dart:convert';

import 'eclipsia_framework.dart';

class BdixCfSource extends ESiteSource {
  @override
  String get id => 'bdix-cf';

  @override
  String get name => 'Circle FTP';

  @override
  String get siteUrl => 'http://new.circleftp.net';

  static const String _base = 'http://new.circleftp.net';
  static const String _baseP = 'http://new.circleftp.net:5000';
  static const String _fallback = 'http://15.1.1.50:5000';
  static const String _userAgent =
      'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 '
      '(KHTML, like Gecko) Chrome/157.0.0.0 Safari/537.36';
  static const Map<String, String> _headers = <String, String>{
    'User-Agent': _userAgent,
    'Accept': 'application/json, text/plain, */*',
    'Accept-Language': 'en-US,en;q=0.9',
    'Referer': '$_base/',
  };
  static const Map<String, int> _qualityRank = <String, int>{
    '2160p': 5,
    '1440p': 4,
    '1080p': 3,
    '720p': 2,
    '576p': 1,
    '480p': 0,
    'Unknown': -1,
  };

  @override
  Future<List<EStream>> streams(EQuery query) => guard(() async {
        if (!RegExp(r'^\d+$').hasMatch(query.tmdbId)) return const <EStream>[];
        if (!query.isMovie && !query.isTv) return const <EStream>[];
        if (query.isTv && (query.season <= 0 || query.episode <= 0)) {
          return const <EStream>[];
        }
        final links = await _findLinks(query);
        return _buildStreams(links);
      });

  /// The file server's API, with the LAN mirror as fallback when the
  /// primary host does not answer.
  Future<String> _circleGet(String path) async {
    final p = path.startsWith('/') ? path : '/$path';
    final primary = await eHttp('$_baseP$p', headers: _headers);
    final status = eInt(primary['status']);
    if (status >= 200 && status < 300) return eHttpBody(primary);
    return eFetch('$_fallback$p', headers: _headers);
  }

  Future<Map<String, dynamic>?> _getTmdbInfo(EQuery query) async {
    final data = await eTmdb(
        query.isTv ? '/tv/${query.tmdbId}' : '/movie/${query.tmdbId}');
    if (data.isEmpty) return null;
    final title = query.isTv ? data['name'] : data['title'];
    final date = es(query.isTv ? data['first_air_date'] : data['release_date']);
    return <String, dynamic>{
      'title': eTruthy(title) ? es(title) : null,
      'year': date.isEmpty
          ? null
          : eInt(date.length > 4 ? date.substring(0, 4) : date),
    };
  }

  Future<List<Map<String, dynamic>>> _searchPosts(String title) async {
    final text = await _circleGet(
        '/api/posts?searchTerm=${Uri.encodeComponent(title)}&order=desc');
    if (text.isEmpty) return const <Map<String, dynamic>>[];
    final obj = _parseJson(text);
    if (obj == null) return const <Map<String, dynamic>>[];

    dynamic raw;
    if (obj is List) {
      raw = obj;
    } else if (obj is Map) {
      raw = eMap(obj)['posts'];
      if (!eTruthy(raw)) raw = eMap(obj)['data'];
      if (!eTruthy(raw)) raw = <dynamic>[];
    } else {
      raw = <dynamic>[];
    }
    if (raw is! List) return const <Map<String, dynamic>>[];

    final posts = <Map<String, dynamic>>[];
    for (final item in raw) {
      final post = item is Map ? eMap(item) : <String, dynamic>{};
      final type = es(post['type']);
      if (type != 'singleVideo' && type != 'series') continue;
      posts.add(<String, dynamic>{
        'id': post['id'],
        'type': type,
        'title': es(post['title']),
        'name': es(post['name']),
        'categories': post['categories'] ?? <dynamic>[],
      });
    }
    return posts;
  }

  Future<Map<String, dynamic>?> _fetchPostDetail(dynamic id) async {
    final text = await _circleGet('/api/posts/${es(id)}');
    if (text.isEmpty) return null;
    final obj = _parseJson(text);
    if (obj is! Map) return null;
    final map = eMap(obj);
    if (eTruthy(map['post'])) return eMap(map['post']);
    if (eTruthy(map['data'])) return eMap(map['data']);
    return map;
  }

  List<Map<String, dynamic>> _groupPosts(List<Map<String, dynamic>> posts) {
    final groups = <String, Map<String, dynamic>>{};
    final order = <String>[];
    for (final post in posts) {
      final cleaned = _extractMeta(es(post['name']), es(post['title']));
      final anime = _isAnime(post['categories'], es(post['title']));
      final year =
          _parseYear(es(post['title'])) ?? _parseYear(es(post['name']));
      final key = '${_normalize(cleaned)}${!anime && year != null ? '|$year' : ''}';
      if (!groups.containsKey(key)) {
        groups[key] = <String, dynamic>{
          'cleanedTitle': cleaned,
          'year': year,
          'posts': <Map<String, dynamic>>[],
        };
        order.add(key);
      }
      (groups[key]!['posts'] as List<Map<String, dynamic>>).add(
          <String, dynamic>{'id': post['id'], 'type': post['type']});
    }
    return <Map<String, dynamic>>[for (final key in order) groups[key]!];
  }

  static int _scoreGroup(Map<String, dynamic> group, String targetNorm,
      int? targetYear, String type) {
    final itemNorm = _normalize(es(group['cleanedTitle']));
    var score = -1;
    if (itemNorm == targetNorm) {
      score = 100;
      if (targetYear != null && group['year'] == targetYear) score += 50;
    } else if (targetNorm.length >= 4 && itemNorm.contains(targetNorm)) {
      score = 60;
      if (targetYear != null && group['year'] == targetYear) score += 30;
    } else if (itemNorm.length >= 4 && targetNorm.contains(itemNorm)) {
      score = 40;
    }
    final posts = eList(group['posts']);
    final mainType = posts.isNotEmpty ? eMap(posts.first)['type'] : null;
    if (type == 'movie' && mainType == 'singleVideo') score += 10;
    if (type == 'tv' && mainType == 'series') score += 10;
    return score;
  }

  Map<String, dynamic>? _matchGroup(Map<String, dynamic> mediaInfo,
      List<Map<String, dynamic>> posts, String type) {
    if (posts.isEmpty) return null;
    final targetNorm = _normalize(es(mediaInfo['title']));
    final groups = _groupPosts(posts);
    Map<String, dynamic>? best;
    var bestScore = -1;
    for (final group in groups) {
      final year = mediaInfo['year'] is int ? mediaInfo['year'] as int : null;
      final score = _scoreGroup(group, targetNorm, year, type);
      if (score > bestScore) {
        bestScore = score;
        best = group;
      }
    }
    return bestScore >= 30 ? best : null;
  }

  List<Map<String, String>> _movieLinks(List<Map<String, dynamic>> details) {
    final links = <Map<String, String>>[];
    for (final obj in details) {
      final content = obj['content'];
      if (content is String && content.trim().isNotEmpty) {
        links.add(<String, String>{
          'url': content.trim(),
          'title': es(obj['title']),
        });
      }
    }
    return links;
  }

  List<Map<String, String>> _episodeLinks(List<Map<String, dynamic>> details,
      int seasonNumber, int episodeNumber) {
    final links = <Map<String, String>>[];
    for (final obj in details) {
      final content = obj['content'];
      if (content is! List) continue;

      final seasonIndex = seasonNumber - 1;
      if (seasonIndex >= 0 && seasonIndex < content.length) {
        final byIndex = content[seasonIndex];
        if (byIndex is Map && byIndex['episodes'] is List) {
          final episodes = byIndex['episodes'] as List;
          final episodeIndex = episodeNumber - 1;
          if (episodeIndex >= 0 && episodeIndex < episodes.length) {
            final direct = episodes[episodeIndex];
            final directMap =
                direct is Map ? eMap(direct) : <String, dynamic>{};
            final directUrl = es(directMap['link']).isNotEmpty
                ? es(directMap['link'])
                : es(directMap['url']);
            if (directUrl.isNotEmpty) {
              links.add(<String, String>{
                'url': directUrl,
                'title': es(directMap['title']).isNotEmpty
                    ? es(directMap['title'])
                    : es(obj['title']),
              });
              continue;
            }
          }
        }
      }

      for (var si = 0; si < content.length; si++) {
        final s = content[si];
        if (s is! Map) continue;
        final seasonMap = eMap(s);
        final seasonText = es(seasonMap['seasonName']).isNotEmpty
            ? es(seasonMap['seasonName'])
            : es(seasonMap['name']);
        final seasonMatch = RegExp(r'\d+').firstMatch(seasonText);
        final parsedSeason = seasonMatch == null ? 0 : eInt(seasonMatch.group(0));
        final sNum = parsedSeason != 0 ? parsedSeason : si + 1;
        if (sNum != seasonNumber) continue;
        final episodes = eList(seasonMap['episodes']);
        for (var ei = 0; ei < episodes.length; ei++) {
          final ep = episodes[ei];
          if (ep is! Map) continue;
          final epMap = eMap(ep);
          Object? rawEpisode = epMap['episode'];
          if (!eTruthy(rawEpisode)) rawEpisode = epMap['number'];
          if (!eTruthy(rawEpisode)) rawEpisode = epMap['ep'];
          final parsedEpisode = eInt(rawEpisode);
          final eNum = parsedEpisode != 0 ? parsedEpisode : ei + 1;
          if (eNum != episodeNumber) continue;
          final url = es(epMap['link']).isNotEmpty
              ? es(epMap['link'])
              : es(epMap['url']);
          if (url.isEmpty) continue;
          links.add(<String, String>{
            'url': url,
            'title': es(epMap['title']).isNotEmpty
                ? es(epMap['title'])
                : es(obj['title']),
          });
        }
      }
    }
    return links;
  }

  List<Map<String, String>> _linksOf(
          EQuery query, List<Map<String, dynamic>> details) =>
      query.isTv
          ? _episodeLinks(details, query.season, query.episode)
          : _movieLinks(details);

  Future<List<Map<String, String>>> _findLinks(EQuery query) async {
    final info = await _getTmdbInfo(query);
    if (info == null || !eTruthy(info['title'])) {
      return const <Map<String, String>>[];
    }
    final posts = await _searchPosts(es(info['title']));
    final group = _matchGroup(info, posts, query.mediaType);
    if (group == null) return const <Map<String, String>>[];
    final results = await eRunAll<Map<String, dynamic>>(
        eList(group['posts']),
        (raw) => _fetchPostDetail(eMap(raw)['id']));
    final details = <Map<String, dynamic>>[
      for (final result in results)
        if (result != null) result
    ];
    return _linksOf(query, details);
  }

  List<EStream> _buildStreams(List<Map<String, String>> links) {
    final seen = <String>{};
    final items = <MapEntry<int, EStream>>[];
    for (final link in links) {
      final url = es(link['url']);
      if (url.isEmpty || !seen.add(url)) continue;
      final quality = _qualityOf(url, es(link['title']));
      items.add(MapEntry(
        items.length,
        EStream(
          url: url,
          label: 'Circle FTP • $quality',
          quality: quality,
          headers: <String, String>{
            'User-Agent': _userAgent,
            'Referer': '$_base/',
          },
        ),
      ));
    }
    items.sort((a, b) {
      final diff = _rankOf(b.value.quality) - _rankOf(a.value.quality);
      return diff != 0 ? diff : a.key - b.key;
    });
    return <EStream>[for (final item in items) item.value];
  }

  // ---- text helpers ----

  static String _normalize(String title) => title
      .replaceAll(
          RegExp(
              r'\b(1080p|720p|480p|2160p|4k|web[- ]?dl|webrip|bluray|hdrip|x264|x265|hevc|10bit|dual[- ]?audio|hindi[- ]?dubbed|dubbed|esub)\b',
              caseSensitive: false),
          ' ')
      .replaceAll(RegExp(r'\[[^\]]*\]'), ' ')
      .toLowerCase()
      .replaceAll(RegExp(r'[^a-z0-9]+'), ' ')
      .trim();

  static int? _parseYear(String text) {
    for (final match in RegExp(r'(?:19|20)\d{2}').allMatches(text)) {
      final n = eInt(match.group(0));
      if (n >= 1900 && n <= 2035) return n;
    }
    return null;
  }

  static String _qualityOf(String url, String title) {
    final joined =
        <String>[url, title].where((value) => value.isNotEmpty).join(' ');
    final match = RegExp(
            r'(2160p|1440p|1080p|720p|576p|540p|480p|360p|4k|uhd)',
            caseSensitive: false)
        .firstMatch(joined);
    if (match == null) return 'Unknown';
    final value = (match.group(1) ?? '').toLowerCase();
    return value == '4k' || value == 'uhd' ? '2160p' : value;
  }

  static int _rankOf(String quality) => _qualityRank[quality] ?? -1;

  static String _titleCase(String text) {
    final words = text.split(RegExp(r'\s+'));
    for (var i = 0; i < words.length; i++) {
      if (words[i].isNotEmpty) {
        words[i] = words[i][0].toUpperCase() + words[i].substring(1);
      }
    }
    return words.join(' ');
  }

  /// The post's own name, or a title-derived one when the name is missing.
  static String _extractMeta(String name, String title) {
    var cleaned = name.trim();
    if (cleaned.isEmpty || cleaned.toLowerCase() == 'null') {
      cleaned = title
          .replaceAll(RegExp(r'\.[a-zA-Z0-9]{2,4}$'), '')
          .replaceAll(RegExp(r'[._-]'), ' ')
          .replaceAll(RegExp(r'\b(19|20)\d{2}\b'), '')
          .trim();
    }
    return _titleCase(cleaned);
  }

  static bool _isAnime(dynamic categories, String title) {
    if (RegExp(r'\banime\b|\bdubbed anime\b|\bova\b|\bona\b',
            caseSensitive: false)
        .hasMatch(title)) {
      return true;
    }
    if (categories is! List) return false;
    return categories.any((category) {
      String text;
      if (category is Map) {
        final map = eMap(category);
        text = es(map['name']).isNotEmpty ? es(map['name']) : es(map['title']);
      } else {
        text = es(category);
      }
      return text.toLowerCase().contains('anime');
    });
  }

  static dynamic _parseJson(String text) {
    try {
      return jsonDecode(text);
    } catch (_) {
      return null;
    }
  }
}
