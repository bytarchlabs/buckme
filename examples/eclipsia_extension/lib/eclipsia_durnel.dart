// CTGMovies, ported from the Eclipsia CloudStream source `durnel.js`.
//
// TMDB gives the title and year; the site's cockpit API is searched for it,
// the best matching catalog item is opened, and its movie links (or the links
// of the requested episode) become streams.

import 'dart:convert';

import 'eclipsia_framework.dart';

class DurnelSource extends ESiteSource {
  @override
  String get id => 'durnel';

  @override
  String get name => 'Durnel.';

  @override
  String get siteUrl => 'https://ctgmovies.com';

  static const String _provider = 'CTGMovies';
  static const String _base = 'https://ctgmovies.com';
  static const String _apiBase =
      'https://cockpit.103.109.92.178.nip.io/api/v1';
  static const String _userAgent =
      'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 '
      '(KHTML, like Gecko) Chrome/157.0.0.0 Safari/537.36';
  static const Map<String, String> _webHeaders = <String, String>{
    'User-Agent': _userAgent,
    'Accept': 'application/json',
    'Accept-Language': 'en',
    'Referer': '$_base/',
    'Origin': _base,
  };
  static const Map<String, String> _streamHeaders = <String, String>{
    'User-Agent': _userAgent,
    'Accept':
        'video/webm,video/ogg,video/*;q=0.9,application/ogg;q=0.7,audio/*;q=0.6,*/*;q=0.5',
    'Accept-Language': 'en-US,en;q=0.9',
    'Referer': '$_base/',
  };

  @override
  Future<List<EStream>> streams(EQuery query) => guard(() async {
        if (!RegExp(r'^\d+$').hasMatch(query.tmdbId)) return const <EStream>[];
        if (!query.isMovie && !query.isTv) return const <EStream>[];
        if (query.isTv && (query.season <= 0 || query.episode <= 0)) {
          return const <EStream>[];
        }
        final mediaInfo = await _getTmdbDetails(query);
        if (mediaInfo == null || !eTruthy(mediaInfo['title'])) {
          return const <EStream>[];
        }
        final items = await _searchCtg(es(mediaInfo['title']), query);
        final match = _findBestMatch(mediaInfo, items, query.mediaType);
        if (match == null) return const <EStream>[];
        return query.isTv
            ? _getEpisodeStreams(match, query)
            : _getMovieStreams(match);
      });

  // ---- the cockpit API ----

  /// The API host first, then the same path on the site's own origin.
  Future<String> _apiGet(String path, [Map<String, dynamic>? query]) async {
    final p = path.startsWith('/') ? path : '/$path';
    final primary = await eHttp('$_apiBase$p${_queryString(query)}',
        headers: _webHeaders);
    final status = eInt(primary['status']);
    if (status >= 200 && status < 300) return eHttpBody(primary);
    return eFetch('$_base/api/v1$p${_queryString(query)}',
        headers: _webHeaders);
  }

  static String _queryString(Map<String, dynamic>? query) {
    if (query == null) return '';
    final params = <String>[];
    for (final entry in query.entries) {
      if (entry.value == null) continue;
      params.add('${Uri.encodeComponent(entry.key)}='
          '${Uri.encodeComponent(es(entry.value))}');
    }
    return params.isEmpty ? '' : '?${params.join('&')}';
  }

  Future<Map<String, dynamic>?> _getTmdbDetails(EQuery query) async {
    final data = await eTmdb(
        query.isTv ? '/tv/${query.tmdbId}' : '/movie/${query.tmdbId}');
    if (data.isEmpty) return null;
    final title = query.isTv ? data['name'] : data['title'];
    final releaseDate =
        query.isTv ? data['first_air_date'] : data['release_date'];
    return <String, dynamic>{
      'title': eTruthy(title) ? es(title) : null,
      'year': eTruthy(releaseDate)
          ? eInt(es(releaseDate).split('-').first)
          : null,
    };
  }

  Future<List<Map<String, dynamic>>> _searchCtg(
      String title, EQuery query) async {
    final params = <String, dynamic>{'search': title};
    final kinds = query.isTv
        ? <String>['tv', 'anime']
        : <String>['movies', 'anime'];
    final replies =
        await eRunAll<List<Map<String, dynamic>>>(kinds, (raw) async {
      final kind = es(raw);
      final text = await _apiGet('/$kind', params);
      try {
        return _parseSearchItems(text, kind);
      } catch (_) {
        return const <Map<String, dynamic>>[];
      }
    });
    return <Map<String, dynamic>>[
      for (final reply in replies) ...?reply,
    ];
  }

  static List<Map<String, dynamic>> _parseSearchItems(
      String raw, String kind) {
    if (raw.isEmpty) return const <Map<String, dynamic>>[];
    final parsed = jsonDecode(raw.trim());
    dynamic arr;
    if (parsed is List) {
      arr = parsed;
    } else if (parsed is Map) {
      final map = eMap(parsed);
      arr = map['movies'];
      if (!eTruthy(arr)) arr = map['results'];
      if (!eTruthy(arr)) arr = map['data'];
      if (!eTruthy(arr)) arr = <dynamic>[];
    } else {
      arr = <dynamic>[];
    }
    if (arr is! List) return const <Map<String, dynamic>>[];
    final items = <Map<String, dynamic>>[];
    for (final obj in arr) {
      if (obj is! Map) continue;
      final item = _toSearchItem(eMap(obj), kind);
      if (item != null) items.add(item);
    }
    return items;
  }

  static Map<String, dynamic>? _toSearchItem(
      Map<String, dynamic> obj, String kind) {
    final isMovie = kind == 'movies';
    final isAnime =
        kind == 'anime' || (obj['is_anime'] == true && kind != 'tv');

    final title = _optString(obj, 'title') ??
        _optString(obj, 'name') ??
        _optString(obj, 'english_title');
    if (title == null) return null;

    final id = _optString(obj, 'slug') ??
        _optString(obj, 'id') ??
        _optString(obj, '_id');
    if (id == null) return null;

    final year = _optInt(obj, 'year') ??
        _yearFromDate(_optString(obj, 'release_date')) ??
        _yearFromDate(_optString(obj, 'first_air_date'));

    return <String, dynamic>{
      'title': _cleanDisplayTitle(title),
      'id': id,
      'kind': kind,
      'type': isMovie ? 'movie' : (isAnime ? 'anime' : 'tv'),
      'year': year,
    };
  }

  Map<String, dynamic>? _findBestMatch(Map<String, dynamic> mediaInfo,
      List<Map<String, dynamic>> items, String mediaType) {
    if (items.isEmpty) return null;
    final targetNorm = _normalizedTitle(es(mediaInfo['title']));
    final targetYear = mediaInfo['year'] is int ? mediaInfo['year'] as int : null;
    Map<String, dynamic>? best;
    var bestScore = -1;

    for (final item in items) {
      final itemNorm = _normalizedTitle(es(item['title']));
      var score = -1;
      if (itemNorm == targetNorm) {
        score = 100;
        if (targetYear != null && item['year'] == targetYear) score += 50;
      } else if (itemNorm.contains(targetNorm) && targetNorm.length >= 4) {
        score = 60;
        if (targetYear != null && item['year'] == targetYear) score += 30;
      } else if (targetNorm.contains(itemNorm) && itemNorm.length >= 4) {
        score = 40;
      }
      if (mediaType == 'tv' &&
          (item['type'] == 'tv' || item['type'] == 'anime')) {
        score += 10;
      }
      if (mediaType == 'movie' &&
          (item['type'] == 'movie' || item['type'] == 'anime')) {
        score += 10;
      }
      if (score > bestScore) {
        bestScore = score;
        best = item;
      }
    }
    return bestScore >= 30 ? best : null;
  }

  Future<Map<String, dynamic>?> _getDetail(Map<String, dynamic> item) async {
    final raw = await _apiGet(
        '/${es(item['kind'])}/${Uri.encodeComponent(es(item['id']))}');
    if (raw.isEmpty) return null;
    try {
      final parsed = jsonDecode(raw);
      return parsed is Map ? eMap(parsed) : null;
    } catch (_) {
      return null;
    }
  }

  // ---- details to streams ----

  Future<List<EStream>> _getMovieStreams(Map<String, dynamic> item) async {
    final obj = await _getDetail(item);
    if (obj == null) return const <EStream>[];
    final links = obj['links'];
    if (links is! List || links.isEmpty) return const <EStream>[];
    return _buildStreams(<Map<String, dynamic>>[
      for (final link in links)
        if (link is Map) eMap(link)
    ]);
  }

  Future<List<EStream>> _getEpisodeStreams(
      Map<String, dynamic> item, EQuery query) async {
    final obj = await _getDetail(item);
    if (obj == null) return const <EStream>[];
    final episodes = obj['episodes'];
    if (episodes is! List || episodes.isEmpty) return const <EStream>[];

    final links = <Map<String, dynamic>>[];
    for (final rawEpisode in episodes) {
      final ep =
          rawEpisode is Map ? eMap(rawEpisode) : <String, dynamic>{};
      final epNum =
          _optInt(ep, 'episode_number') ?? _optInt(ep, 'absolute_number');
      final seasonNum = _optInt(ep, 'season_number') ?? 1;
      if (seasonNum != query.season || epNum != query.episode) continue;
      for (final rawLink in eList(ep['links'])) {
        if (rawLink is Map && rawLink['broken'] != true) {
          links.add(eMap(rawLink));
        }
      }
    }
    return links.isEmpty ? const <EStream>[] : _buildStreams(links);
  }

  List<EStream> _buildStreams(List<Map<String, dynamic>> links) {
    final seen = <String>{};
    final out = <Map<String, dynamic>>[];
    for (final link in links) {
      if (link['broken'] == true) continue;
      final rawUrl = _optString(link, 'url') ??
          _optString(link, 'file') ??
          _optString(link, 'src') ??
          _optString(link, 'link');
      if (rawUrl == null) continue;
      final finalUrl = _resolveMediaUrl(rawUrl);
      if (finalUrl.isEmpty || !seen.add(finalUrl)) continue;
      out.add(<String, dynamic>{
        'url': finalUrl,
        'quality': _qualityOf(link, finalUrl),
        'language': _collectLanguages(link),
      });
    }

    final indexed = <MapEntry<int, Map<String, dynamic>>>[
      for (var i = 0; i < out.length; i++) MapEntry(i, out[i])
    ];
    indexed.sort((a, b) {
      final diff = _resWeight(es(b.value['quality'])) -
          _resWeight(es(a.value['quality']));
      return diff != 0 ? diff : a.key - b.key;
    });
    // EStream has no language field, so the track languages ride in the label.
    return <EStream>[
      for (final entry in indexed)
        EStream(
          url: es(entry.value['url']),
          label: '$_provider • ${es(entry.value['language'])}',
          quality: es(entry.value['quality']),
          headers: _streamHeaders,
        )
    ];
  }

  static String _resolveMediaUrl(String url) {
    if (url.isEmpty) return '';
    if (url.startsWith('//')) return 'https:$url';
    if (RegExp(r'^https?://', caseSensitive: false).hasMatch(url)) return url;
    if (url.startsWith('/')) return '$_base$url';
    return url;
  }

  static String _qualityOf(Map<String, dynamic> link, String finalUrl) {
    final quality = _qualityFromUrl(finalUrl);
    if (quality != 'Unknown') return quality;
    final match = RegExp(r'(2160|1440|1080|720|480|360)p?',
            caseSensitive: false)
        .firstMatch(_optString(link, 'quality') ?? '');
    if (match == null) return quality;
    final value = eInt(match.group(1));
    if (value >= 2160) return '2160p';
    if (value >= 1440) return '1440p';
    if (value >= 1080) return '1080p';
    if (value >= 720) return '720p';
    if (value >= 480) return '480p';
    return '360p';
  }

  static String _qualityFromUrl(String url) {
    if (url.isEmpty) return 'Unknown';
    final match = RegExp(r'(2160p|1440p|1080p|720p|480p|360p|4k|uhd)',
            caseSensitive: false)
        .firstMatch(url);
    if (match == null) return 'Unknown';
    final value = (match.group(1) ?? '').toLowerCase();
    return value == '4k' || value == 'uhd' ? '2160p' : value;
  }

  static int _resWeight(String quality) {
    switch (quality.toLowerCase()) {
      case '2160p':
        return 5;
      case '1440p':
        return 4;
      case '1080p':
        return 3;
      case '720p':
        return 2;
      case '480p':
        return 1;
      case '360p':
        return 0;
    }
    return -1;
  }

  /// Audio/subtitle languages of a link, joined with bullets.
  static String _collectLanguages(Map<String, dynamic> link) {
    final langs = <String>[];

    void addLang(String? value) {
      if (value == null || value.isEmpty) return;
      for (final part in _splitCsv(value)) {
        if (_isValidLanguage(part) && !langs.contains(part)) langs.add(part);
      }
    }

    if (link['languages'] is List) {
      for (final lang in eList(link['languages'])) {
        addLang(es(lang).trim());
      }
    }
    addLang(_optString(link, 'language') ?? _optString(link, 'lang'));
    for (final key in <String>[
      'subtitle_tracks',
      'subtitles',
      'captions',
      'tracks',
    ]) {
      final subs = link[key];
      if (subs is! List) continue;
      for (final rawSub in subs) {
        final sub =
            rawSub is Map ? eMap(rawSub) : <String, dynamic>{};
        addLang(_optString(sub, 'label') ??
            _optString(sub, 'language') ??
            _optString(sub, 'srclang'));
      }
    }
    return langs.isNotEmpty ? langs.join(' • ') : 'English';
  }

  static List<String> _splitCsv(String value) => value
      .split(RegExp(r'[,\s]+'))
      .map((part) => part.trim())
      .where((part) => part.isNotEmpty)
      .toList();

  static bool _isValidLanguage(String lang) {
    final lower = lang.toLowerCase().trim();
    return lower.isNotEmpty &&
        lower != 'unknown' &&
        lower != 'null' &&
        lower != 'none';
  }

  // ---- small value helpers ----

  static String _cleanDisplayTitle(String title) {
    if (title.isEmpty) return '';
    return title
        .replaceAll(
            RegExp(
                r'\b(1080p|720p|480p|2160p|4k|web[- ]?dl|webrip|bluray|hdrip|x264|x265|hevc|10bit|dual[- ]?audio|hindi[- ]?dubbed|dubbed|esub)\b',
                caseSensitive: false),
            ' ')
        .replaceAll(RegExp(r'\[[^\]]*\]'), ' ')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
  }

  static String _normalizedTitle(String title) => _cleanDisplayTitle(title)
      .toLowerCase()
      .replaceAll(RegExp(r'[^a-z0-9]+'), ' ')
      .trim();

  static String? _optString(Map<String, dynamic> obj, String key) {
    if (obj[key] == null) return null;
    final value = es(obj[key]).trim();
    return value.isNotEmpty && value != 'null' ? value : null;
  }

  static int? _optInt(Map<String, dynamic> obj, String key) {
    final raw = obj[key];
    if (raw == null) return null;
    if (raw is num) return raw.toInt();
    final match = RegExp(r'^[+-]?\d+').firstMatch(es(raw));
    return match == null ? null : int.tryParse(match.group(0) ?? '');
  }

  static int? _yearFromDate(String? date) {
    if (date == null) return null;
    final match = RegExp(r'\d{4}').firstMatch(date);
    return match == null ? null : eInt(match.group(0));
  }
}
