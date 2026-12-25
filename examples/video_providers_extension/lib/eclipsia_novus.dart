// MovieDokan, ported from the Eclipsia CloudStream source `novus.js`.
//
// WordPress movie/TV site: TMDB titles are searched through the WP REST API,
// the matching post yields download cards or an embed iframe, and the player
// page plus the dldokan mirror sections are turned into stream rows.

import 'dart:convert';

import 'eclipsia_framework.dart';

class NovusSource extends ESiteSource {
  @override
  String get id => 'novus';

  @override
  String get name => 'Novus.';

  @override
  String get siteUrl => 'https://moviedokan.vip';

  static const String _base = 'https://moviedokan.vip';
  static const String _dldk = 'https://dldokan.biz';
  static const String _userAgent =
      'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 '
      '(KHTML, like Gecko) Chrome/157.0.0.0 Safari/537.36';

  static const Map<String, String> _headers = <String, String>{
    'User-Agent': _userAgent,
    'Accept': '*/*',
    'Referer': '$_base/',
  };

  static const Map<String, String> _jsonHeaders = <String, String>{
    'User-Agent': _userAgent,
    'Accept': 'application/json',
  };

  @override
  Future<List<EStream>> streams(EQuery query) => guard(() async {
        final q = _buildQuery(query);
        if (q == null) return const <EStream>[];

        final info = await _fetchTmdbInfo(q.id, q.type);
        if (info == null) return const <EStream>[];

        final posts = await _findPosts(info, q);
        if (posts.isEmpty) return const <EStream>[];

        final target = await _pickTarget(posts, q);
        if (target == null) return const <EStream>[];

        final result = await _collectStreams(target, q);

        final seen = <String>{};
        final entries = <_IndexedRow>[];
        for (final row in result.rows) {
          if (!_isWanted(row.quality)) continue;
          if (!RegExp(r'^https?://').hasMatch(row.url)) continue;
          if (!seen.add(row.url)) continue;
          entries.add(_IndexedRow(row, entries.length));
        }
        entries.sort((a, b) {
          final ra = _rankOf(a.row.quality) * 10 + a.row.priority;
          final rb = _rankOf(b.row.quality) * 10 + b.row.priority;
          final byRank = rb - ra;
          return byRank != 0 ? byRank : a.index - b.index;
        });
        return [
          for (final entry in entries) _toStream(entry.row, result.subtitles)
        ];
      });

  // ---- query ----

  static _Query? _buildQuery(EQuery query) {
    var mediaType = eLower(eTrim(query.mediaType));
    if (mediaType == 'series' || mediaType == 'show' || mediaType == 'other') {
      mediaType = 'tv';
    }
    if (!RegExp(r'^\d+$').hasMatch(query.tmdbId)) return null;
    final isTv = mediaType == 'tv';
    if (!isTv && mediaType != 'movie') return null;
    if (isTv && (query.season <= 0 || query.episode <= 0)) return null;
    return _Query(
      type: mediaType,
      id: query.tmdbId,
      season: isTv ? query.season : null,
      episode: isTv ? query.episode : null,
    );
  }

  // ---- tmdb ----

  Future<_TmdbInfo?> _fetchTmdbInfo(String id, String type) async {
    final data = await eTmdb('/$type/$id');
    if (data.isEmpty) return null;
    final titles = <String>[];
    for (final value in <Object?>[
      data['title'],
      data['name'],
      data['original_title'],
      data['original_name'],
    ]) {
      if (value is String && value.trim().isNotEmpty) {
        final text = value.trim();
        if (!titles.contains(text)) titles.add(text);
      }
    }
    if (titles.isEmpty) return null;
    final date = es(data['release_date']).isNotEmpty
        ? es(data['release_date'])
        : es(data['first_air_date']);
    return _TmdbInfo(
      titles: titles,
      year: RegExp(r'^\d{4}').hasMatch(date) ? eInt(eSubstr(date, 0, 4)) : null,
    );
  }

  // ---- wp rest search ----

  Future<List<_Post>> _searchSite(String title, String type) async {
    final endpoint = type == 'tv' ? 'tvshows' : 'movies';
    final url = '$_base/wp-json/wp/v2/$endpoint'
        '?search=${Uri.encodeComponent(title)}&per_page=15&_fields=id,link,title';
    final data = await eFetchJson(url, headers: _jsonHeaders);
    if (data is! List) return const <_Post>[];
    final out = <_Post>[];
    for (final raw in data) {
      final item = eMap(raw);
      final link = item['link'];
      final titleNode = item['title'];
      final rendered = titleNode is Map ? titleNode['rendered'] : null;
      if (link is! String || link.isEmpty) continue;
      if (rendered is! String) continue;
      out.add(_Post(link: link, title: _stripTags(rendered)));
    }
    return out;
  }

  Future<List<_Post>> _findPosts(_TmdbInfo info, _Query query) async {
    final titles = info.titles.take(2).toList();
    final lists = await eRunAll<List<_Post>>(
        titles, (raw) => _searchSite(es(raw), query.type));
    final seen = <String>{};
    final scored = <_ScoredPost>[];
    for (final list in lists) {
      for (final item in list ?? const <_Post>[]) {
        if (!seen.add(item.link)) continue;
        final score = _scoreTitleMatch(item.title, info.titles);
        if (score == 0) continue;
        if (query.type == 'movie' && !_isYearMatch(item.title, info.year)) {
          continue;
        }
        if (query.type == 'tv') {
          final slugSeason =
              RegExp(r'-s(\d{1,2})(?:[-/?]|$)', caseSensitive: false)
                  .firstMatch(item.link);
          if (slugSeason != null && eInt(slugSeason.group(1)) != query.season) {
            continue;
          }
        }
        scored.add(_ScoredPost(item, score, scored.length));
      }
    }
    scored.sort((a, b) {
      final byScore = b.score - a.score;
      return byScore != 0 ? byScore : a.index - b.index;
    });
    return [for (final entry in scored) entry.post];
  }

  // ---- title matching ----

  static String _normalizeTitle(Object? value) => eLower(es(value))
      .replaceAll(RegExp(r'[^a-z0-9\u0900-\u097f\u0980-\u09ff]+'), ' ')
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim();

  static String _cleanTitle(String title) {
    var s = _stripTags(title)
        .replaceAll(RegExp(r'[\u200b-\u200f\u2060\ufeff]'), '');
    final open = s.indexOf('(');
    if (open >= 0 && s.indexOf(')', open) < 0) s = s.substring(0, open);
    s = s.replaceAll(RegExp(r'\([^)]*\)|\[[^\]]*\]'), ' ');
    String? previous;
    while (previous != s) {
      previous = s;
      s = s.replaceAll(
          RegExp(
              r'''\s*[-–]?\s*\b(Full\s*HD|HDTS|HDRip|BluRay|WEB-?DL|WEBRip|HDTC(\s*V\d+)?|HDCam|DVDScr|Bengali\s+Dubbed(\s+Movie)?|Bangla\s+Dubbed(\s+Movie)?|Hindi\s+Dubbed(\s+Movie)?|Dual\s*Audio|(Bengali|Bangla|Hindi|Tamil|Telugu|English|Korean|Chinese|Japanese)\s+(ORG|Dubbed|Not\s+Available)|ORG(\s+(Hindi|Bangla|Bengali|English))?|E-?Subs?|UnCut|Download|\d{3,4}p|4K|x26[45]|H\.?26[45]|HEVC|AAC|MP3|\d{3,4}\s*MB|\d+(\.\d+)?\s*GB|Season\s*\d+|S\d{1,2}(?!\d)|Ep?\s*\d+|Vol\s*\d+)\b.*$''',
              caseSensitive: false),
          ' ');
      s = s.replaceAll(RegExp(r'\s+'), ' ').trim();
    }
    return s.replaceAll(RegExp(r'^[\s\-–|:]+|[\s\-–|:]+$'), '');
  }

  static int _scoreTitleMatch(String candidate, List<String> expected) {
    final a = _normalizeTitle(_cleanTitle(candidate));
    var best = 0;
    if (a.isEmpty) return 0;
    for (final value in expected) {
      final b = _normalizeTitle(value);
      if (b.isEmpty) continue;
      if (a == b) return 2;
      if (a.startsWith(b) || b.startsWith(a)) best = 1;
    }
    return best;
  }

  static bool _isYearMatch(String title, int? expectedYear) {
    final match = RegExp(r'\((\d{4})\)').firstMatch(title);
    if (match == null || expectedYear == null) return true;
    return (eInt(match.group(1)) - expectedYear).abs() <= 1;
  }

  // ---- quality ----

  static String _qualityOf(Object? raw) {
    final value = es(raw);
    final match = RegExp(r'(\d{3,4})\s*[pP]').firstMatch(value);
    var height = match == null ? 0 : eInt(match.group(1));
    if (height == 0 && RegExp(r'4k|2160', caseSensitive: false).hasMatch(value)) {
      height = 2160;
    }
    if (height >= 2000) return '2160p';
    if (height >= 1000) return '1080p';
    if (height >= 700) return '720p';
    if (height >= 450) return '480p';
    if (height > 0) return '360p';
    return 'Auto';
  }

  static int _rankOf(String quality) => const <String, int>{
        '2160p': 5,
        '1080p': 4,
        '720p': 3,
        '480p': 2,
        '360p': 1,
      }[quality] ??
      0;

  static bool _isWanted(String quality) =>
      quality == 'Auto' || _rankOf(quality) >= 3;

  // ---- text helpers ----

  static String _decodeEntities(Object? raw) => es(raw)
      .replaceAll('&#038;', '&')
      .replaceAll('&amp;', '&')
      .replaceAll('&quot;', '"')
      .replaceAll('&#39;', "'")
      .replaceAll('&lt;', '<')
      .replaceAll('&gt;', '>')
      .replaceAll(r'\u0026', '&');

  static String _stripTags(Object? raw) => eCollapse(
      _decodeEntities(es(raw).replaceAll(RegExp(r'<[^>]*>'), ' ')));

  static String _absolute(String url, String base) {
    final value = _decodeEntities(url).trim();
    if (RegExp(r'^https?://', caseSensitive: false).hasMatch(value)) {
      return value;
    }
    final originMatch =
        RegExp(r'^(https?://[^/]+)', caseSensitive: false).firstMatch(base);
    final origin = originMatch?.group(1) ?? _base;
    if (value.startsWith('//')) return 'https:$value';
    if (value.startsWith('/')) return '$origin$value';
    return '$origin/$value';
  }

  static String _lastSegment(String url) {
    final text = url.split('?').first.replaceAll(RegExp(r'/+$'), '');
    final parts = text.split('/');
    return parts.isEmpty ? '' : parts.last;
  }

  static String _readAttr(String tag, String name) {
    final match = RegExp(
            r'\b' +
                name +
                r'''\s*=\s*("([^"]*)"|'([^']*)')''',
            caseSensitive: false)
        .firstMatch(tag);
    if (match == null) return '';
    return _decodeEntities(match.group(2) ?? match.group(3));
  }

  /// JS `parseInt(text, 10)`: null stands in for NaN.
  static int? _parseIntOrNull(String text) {
    final match = RegExp(r'^[+-]?\d+').firstMatch(text.trim());
    return match == null ? null : int.tryParse(match.group(0) ?? '');
  }

  static List<T> _unique<T>(List<T> list) {
    final seen = <T>{};
    final out = <T>[];
    for (final value in list) {
      if (!seen.add(value)) continue;
      out.add(value);
    }
    return out;
  }

  static List<T> _stableSort<T>(List<T> items, int Function(T a, T b) compare) {
    final indexed = <MapEntry<int, T>>[
      for (var i = 0; i < items.length; i++) MapEntry(i, items[i])
    ];
    indexed.sort((a, b) {
      final byCompare = compare(a.value, b.value);
      return byCompare != 0 ? byCompare : a.key - b.key;
    });
    return [for (final entry in indexed) entry.value];
  }

  // ---- sha256 (the gofile token) ----

  static const List<int> _shaK = <int>[
    0x428a2f98, 0x71374491, 0xb5c0fbcf, 0xe9b5dba5, 0x3956c25b, 0x59f111f1,
    0x923f82a4, 0xab1c5ed5, 0xd807aa98, 0x12835b01, 0x243185be, 0x550c7dc3,
    0x72be5d74, 0x80deb1fe, 0x9bdc06a7, 0xc19bf174, 0xe49b69c1, 0xefbe4786,
    0x0fc19dc6, 0x240ca1cc, 0x2de92c6f, 0x4a7484aa, 0x5cb0a9dc, 0x76f988da,
    0x983e5152, 0xa831c66d, 0xb00327c8, 0xbf597fc7, 0xc6e00bf3, 0xd5a79147,
    0x06ca6351, 0x14292967, 0x27b70a85, 0x2e1b2138, 0x4d2c6dfc, 0x53380d13,
    0x650a7354, 0x766a0abb, 0x81c2c92e, 0x92722c85, 0xa2bfe8a1, 0xa81a664b,
    0xc24b8b70, 0xc76c51a3, 0xd192e819, 0xd6990624, 0xf40e3585, 0x106aa070,
    0x19a4c116, 0x1e376c08, 0x2748774c, 0x34b0bcb5, 0x391c0cb3, 0x4ed8aa4a,
    0x5b9cca4f, 0x682e6ff3, 0x748f82ee, 0x78a5636f, 0x84c87814, 0x8cc70208,
    0x90befffa, 0xa4506ceb, 0xbef9a3f7, 0xc67178f2,
  ];

  static int _rotr(int x, int n) =>
      ((x & 0xffffffff) >> n) | ((x << (32 - n)) & 0xffffffff);

  static String _sha256Hex(String message) {
    final h = <int>[
      0x6a09e667, 0xbb67ae85, 0x3c6ef372, 0xa54ff53a,
      0x510e527f, 0x9b05688c, 0x1f83d9ab, 0x5be0cd19,
    ];
    final bytes = <int>[];
    for (var i = 0; i < message.length; i++) {
      bytes.add(message.codeUnitAt(i) & 255);
    }
    final bitLength = bytes.length * 8;
    bytes.add(0x80);
    while (bytes.length % 64 != 56) {
      bytes.add(0);
    }
    bytes.addAll(<int>[
      0, 0, 0, 0,
      (bitLength >> 24) & 255,
      (bitLength >> 16) & 255,
      (bitLength >> 8) & 255,
      bitLength & 255,
    ]);
    final w = List<int>.filled(64, 0);
    for (var i = 0; i < bytes.length; i += 64) {
      for (var j = 0; j < 16; j++) {
        final base = i + j * 4;
        w[j] = ((bytes[base] << 24) |
                (bytes[base + 1] << 16) |
                (bytes[base + 2] << 8) |
                bytes[base + 3]) &
            0xffffffff;
      }
      for (var j = 16; j < 64; j++) {
        final s0 = _rotr(w[j - 15], 7) ^ _rotr(w[j - 15], 18) ^ (w[j - 15] >> 3);
        final s1 = _rotr(w[j - 2], 17) ^ _rotr(w[j - 2], 19) ^ (w[j - 2] >> 10);
        w[j] = (w[j - 16] + s0 + w[j - 7] + s1) & 0xffffffff;
      }
      var a = h[0], b = h[1], c = h[2], d = h[3];
      var e = h[4], f = h[5], g = h[6], hh = h[7];
      for (var j = 0; j < 64; j++) {
        final t1 = (hh +
                (_rotr(e, 6) ^ _rotr(e, 11) ^ _rotr(e, 25)) +
                ((e & f) ^ ((~e & 0xffffffff) & g)) +
                _shaK[j] +
                w[j]) &
            0xffffffff;
        final t2 = ((_rotr(a, 2) ^ _rotr(a, 13) ^ _rotr(a, 22)) +
                ((a & b) ^ (a & c) ^ (b & c))) &
            0xffffffff;
        hh = g;
        g = f;
        f = e;
        e = (d + t1) & 0xffffffff;
        d = c;
        c = b;
        b = a;
        a = (t1 + t2) & 0xffffffff;
      }
      h[0] = (h[0] + a) & 0xffffffff;
      h[1] = (h[1] + b) & 0xffffffff;
      h[2] = (h[2] + c) & 0xffffffff;
      h[3] = (h[3] + d) & 0xffffffff;
      h[4] = (h[4] + e) & 0xffffffff;
      h[5] = (h[5] + f) & 0xffffffff;
      h[6] = (h[6] + g) & 0xffffffff;
      h[7] = (h[7] + hh) & 0xffffffff;
    }
    return h
        .map((x) => (x & 0xffffffff).toRadixString(16).padLeft(8, '0'))
        .join();
  }

  // ---- network ----

  static dynamic _parseJson(String text) {
    try {
      return jsonDecode(text);
    } catch (_) {
      return null;
    }
  }

  Future<_Page?> _fetchPage(String url, Map<String, String> headers) async {
    final response = await eHttp(url, headers: headers);
    if (response.isEmpty) return null;
    final status = eInt(response['status']);
    if (status < 200 || status >= 300) return null;
    final finalUrl = es(response['url']);
    return _Page(
      text: eHttpBody(response),
      url: RegExp(r'^https?://').hasMatch(finalUrl) ? finalUrl : url,
    );
  }

  Future<String> _fetchText(String url, Map<String, String> headers) async {
    final page = await _fetchPage(url, headers);
    return page?.text ?? '';
  }

  Future<dynamic> _postJson(
      String url, Map<String, String> headers, String body) async {
    final response =
        await eHttp(url, method: 'POST', headers: headers, body: body);
    if (response.isEmpty) return null;
    final status = eInt(response['status']);
    if (status < 200 || status >= 300) return null;
    return _parseJson(eHttpBody(response));
  }

  static String _headerOf(Map<String, dynamic> response, String name) {
    final headers = eMap(response['headers']);
    for (final entry in headers.entries) {
      if (eLower(entry.key) != name.toLowerCase()) continue;
      final value = entry.value;
      if (value is List) return value.isEmpty ? '' : es(value.first);
      return es(value);
    }
    return '';
  }

  // ---- site pages ----

  static List<_Card> _parseDownloadCards(String html) {
    final rows = RegExp(r'<tr[^>]*download-card[\s\S]*?</tr>',
        caseSensitive: false).allMatches(html);
    final seen = <String>{};
    final cards = <_Card>[];
    for (final row in rows) {
      final rowHtml = row.group(0) ?? '';
      final href = RegExp(r'''href=["']([^"']*/links/[^"']+)["']''',
              caseSensitive: false)
          .firstMatch(rowHtml);
      if (href == null) continue;
      final slug = _lastSegment(_decodeEntities(href.group(1)));
      if (slug.isEmpty || !seen.add(slug)) continue;
      final q = RegExp(
              r'''<strong[^>]*class=["'][^"']*\bqua\b[^"']*["'][^>]*>([\s\S]*?)</strong>''',
              caseSensitive: false)
          .firstMatch(rowHtml);
      cards.add(_Card(slug: slug, quality: q == null ? '' : _stripTags(q.group(1))));
    }
    return cards;
  }

  static _SitePage _parseSitePage(String html, String url) {
    final iframe = RegExp(r'''<iframe[^>]+src=["']([^"']*dldokan_play[^"']*)["']''',
            caseSensitive: false)
        .firstMatch(html);
    final iframeUrl = iframe == null ? null : _absolute(iframe.group(1) ?? '', url);
    final post = iframeUrl == null
        ? null
        : RegExp(r'dldokan_play=(\d+)').firstMatch(iframeUrl);
    final buttons = <_Button>[];
    for (final tag
        in RegExp(r'<button[^>]*dldokan-ep[^>]*>', caseSensitive: false)
            .allMatches(html)) {
      final tagText = tag.group(0) ?? '';
      final epId = eTrim(_readAttr(tagText, 'data-ep'));
      final label = _parseIntOrNull(_readAttr(tagText, 'data-label'));
      if (epId.isNotEmpty) {
        buttons.add(_Button(
          epId: epId,
          num: label,
          fileName: eTrim(_readAttr(tagText, 'title')),
        ));
      }
    }
    return _SitePage(
      iframeUrl: iframeUrl,
      postId: post?.group(1),
      cards: _parseDownloadCards(html),
      buttons: buttons,
    );
  }

  static List<_SeriesFile> _parseSeriesPage(String html) {
    final files = <_SeriesFile>[];
    final blocks =
        html.split(RegExp(r'<div class="file-card"', caseSensitive: false));
    for (final block in blocks.skip(1)) {
      final fileHref =
          RegExp(r'<a href="(/file/[^"]+)"', caseSensitive: false)
              .firstMatch(block);
      final name = RegExp(r'<h3>([\s\S]*?)</h3>', caseSensitive: false)
          .firstMatch(block);
      if (fileHref == null || name == null) continue;
      final seasonMatch =
          RegExp(r'season-tag[\s\S]*?Season\s*(\d+)', caseSensitive: false)
              .firstMatch(block);
      final episodeMatch =
          RegExp(r'episode-tag[\s\S]*?Episode\s*(\d+)', caseSensitive: false)
              .firstMatch(block);
      files.add(_SeriesFile(
        fileName: _stripTags(name.group(1)),
        season: seasonMatch == null ? null : eInt(seasonMatch.group(1)),
        episode: episodeMatch == null ? null : eInt(episodeMatch.group(1)),
        token: _lastSegment(fileHref.group(1) ?? ''),
      ));
    }
    return files;
  }

  static _Player _parsePlayerSources(String html) {
    final sourceMatch =
        RegExp(r'window\.__HLS_SOURCES\s*=\s*(\[[^\]]*\])').firstMatch(html);
    final subMatch = RegExp(r'"subs"\s*:\s*(\[[^\]]*\])').firstMatch(html);
    final sourceList = sourceMatch == null
        ? null
        : _parseJson(_decodeEntities(sourceMatch.group(1)));
    final subList =
        subMatch == null ? null : _parseJson(_decodeEntities(subMatch.group(1)));

    final sources = <_PlayerSource>[];
    if (sourceList is List) {
      for (final raw in sourceList) {
        final item = eMap(raw);
        final url = item['url'];
        if (url is! String || url.isEmpty) continue;
        sources.add(_PlayerSource(
          q: item['q'] is String ? eTrim(item['q']) : '',
          url: url,
        ));
      }
    }

    final subtitles = <ESubtitle>[];
    if (subList is List) {
      for (final raw in subList) {
        final item = eMap(raw);
        final src = item['src'];
        if (src is! String || !RegExp(r'^https?://').hasMatch(src)) continue;
        final language = eTruthy(item['lang'])
            ? es(item['lang'])
            : eTruthy(item['l'])
                ? es(item['l'])
                : 'Subtitle';
        subtitles.add(ESubtitle(url: src, language: language));
      }
    }
    return _Player(sources: sources, subtitles: subtitles);
  }

  // ---- links chain ----

  Future<_Chain> _resolveLinksChain(String slug) async {
    final linksUrl = '$_base/links/$slug/';
    final html = await _fetchText(linksUrl, _headers);
    var ticket = RegExp(
            r'''<a[^>]+id=["']link["'][^>]*href=["']([^"']+)["']''',
            caseSensitive: false)
        .firstMatch(html);
    ticket ??= RegExp(r'''<a[^>]+href=["']([^"']*linkshield[^"']*)["']''',
            caseSensitive: false)
        .firstMatch(html);
    if (ticket == null) {
      return _Chain(ticket: null, chain: null, linksUrl: linksUrl);
    }
    final ticketUrl = _absolute(ticket.group(1) ?? '', linksUrl);
    if (RegExp(r'fastdokan', caseSensitive: false).hasMatch(ticketUrl)) {
      return _Chain(ticket: ticketUrl, chain: null, linksUrl: linksUrl);
    }
    final shield = await _fetchText(ticketUrl, <String, String>{
      'User-Agent': _userAgent,
      'Referer': linksUrl,
    });
    final target = RegExp(r'''<a[^>]+href=["']([^"']*dldokan[^"']*)["']''',
            caseSensitive: false)
        .firstMatch(shield);
    return _Chain(
      ticket: ticketUrl,
      chain: target == null ? null : _absolute(target.group(1) ?? '', ticketUrl),
      linksUrl: linksUrl,
    );
  }

  Future<List<_SeriesFile>> _loadSeriesFiles(_SitePage page) async {
    final slugs = page.cards.take(2).map((card) => card.slug).toList();
    final lists = await eRunAll<List<_SeriesFile>>(slugs, (raw) async {
      final found = await _resolveLinksChain(es(raw));
      final chain = found.chain ?? '';
      if (chain.isEmpty ||
          !chain.contains('dldokan') ||
          !chain.contains('/series/')) {
        return <_SeriesFile>[];
      }
      final html = await _fetchText(chain, <String, String>{
        'User-Agent': _userAgent,
        'Referer': '$_base/',
      });
      return _parseSeriesPage(html);
    });
    final files = <_SeriesFile>[];
    for (final list in lists) {
      if (list != null) files.addAll(list);
    }
    return files;
  }

  // ---- target selection ----

  Future<_Target?> _loadTarget(_Post post, _Query query) async {
    final page = await _fetchPage(post.link, _headers);
    if (page == null) return null;
    final parsed = _parseSitePage(page.text, page.url);
    if (query.type == 'movie') {
      return _Target(type: 'movie', page: parsed, tokens: const [], epId: null);
    }

    final slugSeason = RegExp(r'-s(\d{1,2})(?:[-/?]|$)', caseSensitive: false)
        .firstMatch(post.link);
    int? buttonSeason;
    for (final button in parsed.buttons) {
      final m = RegExp(r'\bS(\d{1,2})-?E', caseSensitive: false)
          .firstMatch(button.fileName);
      if (buttonSeason == null && m != null) buttonSeason = eInt(m.group(1));
    }
    final defaultSeason = buttonSeason ??
        (slugSeason == null ? 1 : eInt(slugSeason.group(1)));

    final files = await _loadSeriesFiles(parsed);
    final tokens = <_Token>[];
    for (final file in files) {
      if (file.episode != query.episode) continue;
      if ((file.season ?? defaultSeason) != query.season) continue;
      tokens.add(_Token(token: file.token, quality: _qualityOf(file.fileName)));
    }

    String? epId;
    if (defaultSeason == query.season) {
      for (final button in parsed.buttons) {
        if (epId == null && button.num == query.episode) epId = button.epId;
      }
    }
    if (tokens.isEmpty && epId == null) return null;
    return _Target(type: 'ep', page: parsed, tokens: tokens, epId: epId);
  }

  Future<_Target?> _pickTarget(List<_Post> posts, _Query query) async {
    final targets = await eRunAll<_Target>(
        posts.take(3).toList(), (raw) => _loadTarget(raw as _Post, query));
    for (final target in targets) {
      if (target != null) return target;
    }
    return null;
  }

  // ---- file rows ----

  static Map<String, String> _dldokanHeaders(String token) => <String, String>{
        'User-Agent': _userAgent,
        'Referer': '$_dldk/file/$token',
      };

  static Map<String, String> _ajaxHeaders(String token) => <String, String>{
        'User-Agent': _userAgent,
        'Referer': '$_dldk/download/pixeldrain.php?token=$token',
        'X-Requested-With': 'XMLHttpRequest',
        'Accept': 'application/json, text/plain, */*',
        'Content-Type': 'application/x-www-form-urlencoded',
      };

  static List<String> _findR2(String html) => _unique(<String>[
        for (final match in RegExp(
                r'''https://[a-z0-9-]+\.r2\.dev/[^"'<>\s]+''',
                caseSensitive: false)
            .allMatches(html))
          _decodeEntities(match.group(0)),
      ]);

  Future<String> _fetchSection(String file, String token) async {
    final html = await _fetchText(
        '$_dldk/download/$file?token=${Uri.encodeComponent(token)}',
        _dldokanHeaders(token));
    return RegExp(r'Just a moment|Attention Required').hasMatch(html)
        ? ''
        : html;
  }

  Future<List<_Row>> _sectionInstant(String token, String quality) async {
    final html = await _fetchSection('instant.php', token);
    return _findR2(html)
        .take(1)
        .map((url) => _Row(
            server: 'Instant',
            priority: 8,
            url: url,
            quality: quality,
            isHls: false))
        .toList();
  }

  Future<List<_Row>> _sectionCloud(String token, String quality) async {
    final html = await _fetchSection('fastcloud.php', token);
    final urls = _findR2(html);
    return <_Row>[
      for (var i = 0; i < urls.length; i++)
        _Row(
          server: urls.length > 1 ? 'Cloud ${i + 1}' : 'Cloud',
          priority: 7,
          url: urls[i],
          quality: quality,
          isHls: false,
        ),
    ];
  }

  Future<List<_Row>> _sectionFast(String token, String quality) async {
    final json = await _postJson(
        '$_dldk/download/fastdl.php?go=1&token=${Uri.encodeComponent(token)}',
        <String, String>{
          'User-Agent': _userAgent,
          'Referer': '$_dldk/file/$token',
          'X-Requested-With': 'XMLHttpRequest',
          'Content-Type': 'application/x-www-form-urlencoded',
        },
        '');
    Object? landing;
    if (json is Map) {
      landing = eTruthy(json['url']) ? json['url'] : json['download_url'];
    }
    if (landing is! String || !RegExp(r'^https?://').hasMatch(landing)) {
      return const <_Row>[];
    }
    final html = await _fetchText(landing, _dldokanHeaders(token));
    final google = RegExp(
            r'''https://video-downloads\.googleusercontent\.com/[^"'<>\s]+''')
        .firstMatch(html);
    final direct = google == null
        ? RegExp(r'''href="(https://[^"]+\.(?:mkv|mp4|avi|webm)[^"]*)"''',
                caseSensitive: false)
            .firstMatch(html)
        : null;
    final url = google != null
        ? google.group(0)
        : direct != null
            ? direct.group(1)
            : '';
    if (url == null || url.isEmpty) return const <_Row>[];
    return <_Row>[
      _Row(
          server: 'Fast',
          priority: 6,
          url: _decodeEntities(url),
          quality: quality,
          isHls: false)
    ];
  }

  Future<List<_Row>> _sectionOnlinePlay(String token, String quality) async {
    final html = await _fetchSection('player1.php', token);
    final text = _decodeEntities(html);
    final hls = RegExp(r'DEFAULT_URL\s*=\s*"([^"]+)"').firstMatch(text);
    final fast =
        RegExp(r'FAST\s*=\s*\{[^}]*file\s*:\s*"([^"]+)"').firstMatch(text);
    final out = <_Row>[];
    if (hls != null && RegExp(r'^https?://').hasMatch(hls.group(1) ?? '')) {
      out.add(_Row(
          server: 'Online Play',
          priority: 5,
          url: hls.group(1) ?? '',
          quality: quality,
          isHls: true));
    }
    if (fast != null && RegExp(r'^https?://').hasMatch(fast.group(1) ?? '')) {
      out.add(_Row(
          server: 'Online Play Fast',
          priority: 4,
          url: fast.group(1) ?? '',
          quality: quality,
          isHls: false));
    }
    return out;
  }

  Future<Map<String, dynamic>?> _pollMirrors(
      String token, String jobId, int attempt) async {
    if (attempt >= 3) return null;
    final status = await _postJson(
        '$_dldk/download/pixeldrain.php?token=${Uri.encodeComponent(token)}',
        _ajaxHeaders(token),
        'ajax_action=job_status&job=${Uri.encodeComponent(jobId)}');
    final rawUrls = eMap(status)['urls'];
    final hasUrls = (rawUrls is Map && rawUrls.isNotEmpty) ||
        (rawUrls is List && rawUrls.isNotEmpty);
    if (status != null && hasUrls) return eMap(status);
    return _pollMirrors(token, jobId, attempt + 1);
  }

  Future<Map<String, dynamic>?> _startMirrors(String token) async {
    final json = await _postJson(
        '$_dldk/download/pixeldrain.php?token=${Uri.encodeComponent(token)}',
        _ajaxHeaders(token),
        'ajax_action=start_transfer');
    if (json == null) return null;
    final jobId = eMap(json)['jobId'];
    if (jobId is String && jobId.isNotEmpty) {
      return _pollMirrors(token, jobId, 0);
    }
    return eMap(json);
  }

  static void _collectGoFileLinks(Object? node, List<Map<String, String>> out) {
    if (node is! Map) return;
    final link = node['link'];
    if (link is String && RegExp(r'^https?://').hasMatch(link)) {
      out.add(<String, String>{'url': link, 'name': es(node['name'])});
    }
    final children = node['children'];
    if (children is Map) {
      for (final key in children.keys) {
        _collectGoFileLinks(children[key], out);
      }
    }
  }

  Future<List<_Row>> _resolveGoFile(String pageUrl, String quality) async {
    final code =
        RegExp(r'gofile\.io/d/([A-Za-z0-9]{6,16})').firstMatch(pageUrl);
    if (code == null) return const <_Row>[];
    final contentId = code.group(1) ?? '';
    final account = await ePostJson(
        'https://api.gofile.io/accounts', <String, dynamic>{},
        headers: <String, String>{
          'User-Agent': _userAgent,
          'Content-Type': 'application/json',
        });
    final accountToken = eMap(eMap(account)['data'])['token'];
    if (accountToken is! String || accountToken.isEmpty) {
      return const <_Row>[];
    }
    final bucket =
        DateTime.now().millisecondsSinceEpoch ~/ 1000 ~/ 14400;
    final wt = _sha256Hex(
        '$_userAgent::en-US::$contentId::$bucket::12af056dacea0b');
    final json = await eFetchJson(
        'https://api.gofile.io/contents/$contentId?wt=$wt',
        headers: <String, String>{
          'User-Agent': _userAgent,
          'Authorization': 'Bearer $accountToken',
          'Accept-Language': 'en-US',
          'Accept': 'application/json',
        });
    final data = eMap(json);
    if (es(data['status']) != 'ok') return const <_Row>[];
    final links = <Map<String, String>>[];
    _collectGoFileLinks(data['data'], links);
    return <_Row>[
      for (final link in links)
        if ((link['url'] ?? '').contains('gofile.io'))
          _Row(
            server: 'GoFile',
            priority: 3,
            url: link['url'] ?? '',
            quality: quality != 'Auto'
                ? quality
                : _qualityOf(link['name']),
            isHls: false,
            extra: <String, String>{'Cookie': 'accountToken=$accountToken'},
          ),
    ];
  }

  Future<List<_Row>> _resolveBuzzHeavier(String pageUrl, String quality) async {
    final originMatch =
        RegExp(r'^(https?://[^/]+)', caseSensitive: false).firstMatch(pageUrl);
    final origin = originMatch?.group(1) ?? '';
    final fileId = _lastSegment(pageUrl);
    if (origin.isEmpty || fileId.isEmpty) return const <_Row>[];
    final filePage = '$origin/$fileId';
    final html = await _fetchText(filePage, _headers);
    final hx = RegExp(r'''<a[^>]*hx-get=["']([^"']*download[^"']*)["']''',
            caseSensitive: false)
        .firstMatch(html);
    if (hx == null) return const <_Row>[];
    final tokenUrl = _absolute(hx.group(1) ?? '', filePage);
    final response = await eHttp(tokenUrl, headers: <String, String>{
      'User-Agent': _userAgent,
      'Accept': '*/*',
      'Referer': filePage,
      'HX-Request': 'true',
      'HX-Current-URL': filePage,
    });
    if (response.isEmpty) return const <_Row>[];
    final direct = _headerOf(response, 'HX-Redirect');
    if (!RegExp(r'^https?://').hasMatch(direct)) return const <_Row>[];
    return <_Row>[
      _Row(
          server: 'Buzzheavier',
          priority: 2,
          url: direct,
          quality: quality,
          isHls: false)
    ];
  }

  Future<List<_Row>> _sectionMirrors(String token, String quality) async {
    final json = await _startMirrors(token);
    final urls = json == null ? const <String, dynamic>{} : eMap(json['urls']);
    if (urls.isEmpty) return const <_Row>[];
    final pixeldrain = urls['pixeldrain'] is String
        ? _decodeEntities(urls['pixeldrain'])
        : '';
    final gofile =
        urls['gofile'] is String ? _decodeEntities(urls['gofile']) : '';
    final buzz = urls['buzzheavier'] is String
        ? _decodeEntities(urls['buzzheavier'])
        : '';
    final out = <_Row>[];
    if (RegExp(r'^https?://').hasMatch(pixeldrain)) {
      out.add(_Row(
        server: 'Pixeldrain',
        priority: 3,
        url: pixeldrain.contains('pixeldrain')
            ? 'https://pixeldrain.com/api/file/${_lastSegment(pixeldrain)}?download'
            : pixeldrain,
        quality: quality,
        isHls: false,
      ));
    }
    final jobs = <Future<List<_Row>> Function()>[
      () => RegExp(r'^https?://').hasMatch(gofile)
          ? _resolveGoFile(gofile, quality)
          : Future.value(<_Row>[]),
      () => RegExp(r'^https?://').hasMatch(buzz)
          ? _resolveBuzzHeavier(buzz, quality)
          : Future.value(<_Row>[]),
    ];
    final lists = await eRunAll<List<_Row>>(jobs, (raw) {
      final job = raw as Future<List<_Row>> Function();
      return job();
    });
    for (final list in lists) {
      if (list != null) out.addAll(list);
    }
    return out;
  }

  Future<List<_Row>> _collectFileRows(String token, String quality) async {
    final sections = <Future<List<_Row>> Function()>[
      () => _sectionInstant(token, quality),
      () => _sectionCloud(token, quality),
      () => _sectionFast(token, quality),
      () => _sectionOnlinePlay(token, quality),
      () => _sectionMirrors(token, quality),
    ];
    final lists = await eRunAll<List<_Row>>(sections, (raw) {
      final section = raw as Future<List<_Row>> Function();
      return section();
    });
    return _flattenRows(lists);
  }

  static List<_Row> _flattenRows(List<List<_Row>?> lists) {
    final out = <_Row>[];
    for (final list in lists) {
      if (list != null) out.addAll(list);
    }
    return out;
  }

  // ---- gdflix / fastdokan ----

  Future<List<_Row>> _extractGdflix(String html, String pageUrl) async {
    final baseMatch =
        RegExp(r'^(https?://[^/]+)', caseSensitive: false).firstMatch(pageUrl);
    final base = baseMatch?.group(1) ?? '';
    if (base.isEmpty) return const <_Row>[];
    final nameMatch =
        RegExp(r'Name\s*:\s*([^<\n]+)', caseSensitive: false).firstMatch(html);
    final quality = _qualityOf(nameMatch?.group(1));

    final anchors = <_Anchor>[];
    for (final m in RegExp(
            r'''<a\b[^>]*href=["']([^"']+)["'][^>]*>([\s\S]*?)<\/a>''',
            caseSensitive: false)
        .allMatches(html)) {
      anchors.add(_Anchor(
        link: _decodeEntities(m.group(1)).trim(),
        text: _stripTags(m.group(2)),
      ));
    }

    final lists = await eRunAll<List<_Row>>(anchors, (raw) async {
      final anchor = raw as _Anchor;
      if (anchor.link.isEmpty || anchor.text.isEmpty) return <_Row>[];
      final abs = _absolute(anchor.link, pageUrl);
      final referer = <String, String>{'Referer': base};
      if (RegExp(r'DIRECT SERVER', caseSensitive: false).hasMatch(anchor.text)) {
        return <_Row>[
          _Row(
              server: 'GDFlix',
              priority: 6,
              url: abs,
              quality: quality,
              isHls: false,
              extra: referer)
        ];
      }
      if (RegExp(r'CLOUD DOWNLOAD', caseSensitive: false)
          .hasMatch(anchor.text)) {
        return <_Row>[
          _Row(
              server: 'GDFlix R2',
              priority: 6,
              url: abs,
              quality: quality,
              isHls: false,
              extra: referer)
        ];
      }
      if (RegExp(r'FSL', caseSensitive: false).hasMatch(anchor.text)) {
        return <_Row>[
          _Row(
              server: 'GDFlix FSL',
              priority: 5,
              url: abs,
              quality: quality,
              isHls: false,
              extra: referer)
        ];
      }
      if (RegExp(r'pixeldra', caseSensitive: false).hasMatch(anchor.link)) {
        final origin =
            RegExp(r'^(https?://[^/]+)', caseSensitive: false)
                    .firstMatch(abs)
                    ?.group(1) ??
                '';
        return <_Row>[
          _Row(
              server: 'Pixeldrain',
              priority: 3,
              url: '$origin/api/file/${_lastSegment(abs)}?download',
              quality: quality,
              isHls: false)
        ];
      }
      if (RegExp(r'FAST CLOUD|ZIPDISK', caseSensitive: false)
              .hasMatch(anchor.text) ||
          RegExp(r'/cflare/', caseSensitive: false).hasMatch(abs)) {
        final sub = await _fetchText(abs, <String, String>{
          'User-Agent': _userAgent,
          'Referer': pageUrl,
        });
        final out = <_Row>[];
        for (final s in RegExp(
                r'''<a\b[^>]*class=["'][^"']*btn-success[^"']*["'][^>]*href=["']([^"']+)["']|<a\b[^>]*href=["']([^"']+)["'][^>]*class=["'][^"']*btn-success[^"']*["']''',
                caseSensitive: false)
            .allMatches(sub)) {
          final dl = _decodeEntities(s.group(1) ?? s.group(2))
              .trim()
              .replaceAll(RegExp(r'\.zip(?=\?|$)', caseSensitive: false), '');
          if (!RegExp(r'^https?://').hasMatch(dl)) continue;
          out.add(_Row(
            server: 'GDFlix Fast Cloud',
            priority: 6,
            url: dl.replaceAll(' ', '%20'),
            quality: quality,
            isHls: false,
            extra: referer,
          ));
        }
        return out;
      }
      return <_Row>[];
    });
    return _flattenRows(lists);
  }

  Future<List<_Row>> _fastdokanRows(
      String ticketUrl, String linksUrl) async {
    final portal = await _fetchText(ticketUrl, <String, String>{
      'User-Agent': _userAgent,
      'Referer': linksUrl,
    });
    final view = RegExp(r'''<a[^>]+href=["']([^"']*views[^"']*)["']''',
            caseSensitive: false)
        .firstMatch(portal);
    if (view == null) return const <_Row>[];
    final viewUrl = _absolute(view.group(1) ?? '', ticketUrl);
    final html = await _fetchText(viewUrl, <String, String>{
      'User-Agent': _userAgent,
      'Referer': ticketUrl,
    });
    final urls = <String>[];
    for (final button in RegExp(r'<button[^>]*core-button[\s\S]*?</button>',
            caseSensitive: false)
        .allMatches(html)) {
      final href = RegExp(r'''href=["']([^"']+)["']''', caseSensitive: false)
          .firstMatch(button.group(0) ?? '');
      if (href == null) continue;
      final link = href.group(1) ?? '';
      if (!RegExp(r'gdlink|gdflix', caseSensitive: false).hasMatch(link)) {
        continue;
      }
      urls.add(_absolute(link, viewUrl));
    }
    final lists = await eRunAll<List<_Row>>(_unique(urls), (raw) async {
      final page = await _fetchPage(es(raw), <String, String>{
        'User-Agent': _userAgent,
        'Referer': 'https://fastdokan.top/',
      });
      if (page == null) return <_Row>[];
      return await _extractGdflix(page.text, page.url);
    });
    return _flattenRows(lists);
  }

  Future<List<_Row>> _fallbackRows(_Target target, _Query query) async {
    final lists = await eRunAll<List<_Row>>(target.page.cards, (raw) async {
      final card = raw as _Card;
      final cardQuality = _qualityOf(card.quality);
      if (!_isWanted(cardQuality)) return <_Row>[];
      final found = await _resolveLinksChain(card.slug);
      final ticket = found.ticket ?? '';
      if (query.type == 'movie' &&
          ticket.isNotEmpty &&
          RegExp(r'fastdokan', caseSensitive: false).hasMatch(ticket)) {
        return _fastdokanRows(ticket, found.linksUrl);
      }
      final chain = found.chain ?? '';
      if (chain.isEmpty || !chain.contains('/file/')) return <_Row>[];
      return _collectFileRows(_lastSegment(chain), cardQuality);
    });
    return _flattenRows(lists);
  }

  // ---- player ----

  Future<String> _resolveHlsUrl(String hlsUrl) async {
    if (hlsUrl.isEmpty) return '';
    final json = await eFetchJson(
        hlsUrl + (hlsUrl.contains('?') ? '&' : '?') + 'status=1',
        headers: _headers);
    final url = eMap(json)['url'];
    return url is String && RegExp(r'^https?://').hasMatch(url) ? url : '';
  }

  Future<_Collected> _collectStreams(_Target target, _Query query) async {
    final page = target.page;
    final postId = page.postId ?? '';
    final epId = target.epId ?? '';
    final playerUrl = target.type == 'ep' && postId.isNotEmpty && epId.isNotEmpty
        ? '$_base/?dldokan_play=$postId&ep=$epId'
        : (page.iframeUrl ?? '');
    final html = playerUrl.isEmpty
        ? ''
        : await _fetchText(playerUrl, <String, String>{
            'User-Agent': _userAgent,
            'Referer': '$_base/',
          });
    final player = _parsePlayerSources(html);

    final tokens = List<_Token>.from(target.tokens);
    final resolved = await eRunAll<_Resolved>(player.sources, (raw) async {
      final source = raw as _PlayerSource;
      final url = await _resolveHlsUrl(source.url);
      final tokenMatch =
          RegExp(r'''token=([^&\s"']+)''').firstMatch(source.url);
      return _Resolved(
        url: url,
        quality: _qualityOf(source.q),
        token: tokenMatch?.group(1),
      );
    });

    final rows = <_Row>[];
    for (final entry in resolved) {
      if (entry == null) continue;
      if (entry.url.isNotEmpty) {
        rows.add(_Row(
            server: 'HLS',
            priority: 9,
            url: entry.url,
            quality: entry.quality,
            isHls: true));
      }
      final token = entry.token ?? '';
      if (token.isNotEmpty) {
        tokens.add(_Token(token: token, quality: entry.quality));
      }
    }

    final seen = <String>{};
    final jobs = tokens
        .where((job) => _isWanted(job.quality) && seen.add(job.token))
        .toList();
    final sortedJobs = _stableSort(
            jobs, (a, b) => _rankOf(b.quality) - _rankOf(a.quality))
        .take(3)
        .toList();

    List<_Row> fileRows;
    if (sortedJobs.isNotEmpty) {
      final lists = await eRunAll<List<_Row>>(sortedJobs, (raw) {
        final job = raw as _Token;
        return _collectFileRows(job.token, job.quality);
      });
      fileRows = _flattenRows(lists);
    } else {
      fileRows = await _fallbackRows(target, query);
    }
    return _Collected(
        rows: <_Row>[...rows, ...fileRows], subtitles: player.subtitles);
  }

  static EStream _toStream(_Row entry, List<ESubtitle> subtitles) {
    final headers = <String, String>{
      'User-Agent': _userAgent,
      'Referer': '$_base/',
    };
    final extra = entry.extra;
    if (extra != null) headers.addAll(extra);
    return EStream(
      url: entry.url,
      label: 'MovieDokan • ${entry.server} • ${entry.quality}',
      quality: entry.quality,
      headers: headers,
      subtitles: subtitles,
    );
  }
}

// ---- small models ----

class _Query {
  const _Query({
    required this.type,
    required this.id,
    this.season,
    this.episode,
  });

  final String type;
  final String id;
  final int? season;
  final int? episode;
}

class _TmdbInfo {
  const _TmdbInfo({required this.titles, this.year});

  final List<String> titles;
  final int? year;
}

class _Post {
  const _Post({required this.link, required this.title});

  final String link;
  final String title;
}

class _ScoredPost {
  const _ScoredPost(this.post, this.score, this.index);

  final _Post post;
  final int score;
  final int index;
}

class _Card {
  const _Card({required this.slug, required this.quality});

  final String slug;
  final String quality;
}

class _Button {
  const _Button({required this.epId, this.num, this.fileName = ''});

  final String epId;
  final int? num;
  final String fileName;
}

class _SitePage {
  const _SitePage({
    this.iframeUrl,
    this.postId,
    this.cards = const <_Card>[],
    this.buttons = const <_Button>[],
  });

  final String? iframeUrl;
  final String? postId;
  final List<_Card> cards;
  final List<_Button> buttons;
}

class _SeriesFile {
  const _SeriesFile({
    required this.fileName,
    required this.token,
    this.season,
    this.episode,
  });

  final String fileName;
  final String token;
  final int? season;
  final int? episode;
}

class _Token {
  const _Token({required this.token, required this.quality});

  final String token;
  final String quality;
}

class _Target {
  const _Target({
    required this.type,
    required this.page,
    required this.tokens,
    this.epId,
  });

  final String type;
  final _SitePage page;
  final List<_Token> tokens;
  final String? epId;
}

class _Row {
  const _Row({
    required this.server,
    required this.priority,
    required this.url,
    required this.quality,
    required this.isHls,
    this.extra,
  });

  final String server;
  final int priority;
  final String url;
  final String quality;
  final bool isHls;
  final Map<String, String>? extra;
}

class _IndexedRow {
  const _IndexedRow(this.row, this.index);

  final _Row row;
  final int index;
}

class _Page {
  const _Page({required this.text, required this.url});

  final String text;
  final String url;
}

class _Chain {
  const _Chain({required this.ticket, required this.chain, required this.linksUrl});

  final String? ticket;
  final String? chain;
  final String linksUrl;
}

class _PlayerSource {
  const _PlayerSource({required this.q, required this.url});

  final String q;
  final String url;
}

class _Player {
  const _Player({required this.sources, required this.subtitles});

  final List<_PlayerSource> sources;
  final List<ESubtitle> subtitles;
}

class _Resolved {
  const _Resolved({required this.url, required this.quality, this.token});

  final String url;
  final String quality;
  final String? token;
}

class _Collected {
  const _Collected({required this.rows, required this.subtitles});

  final List<_Row> rows;
  final List<ESubtitle> subtitles;
}

class _Anchor {
  const _Anchor({required this.link, required this.text});

  final String link;
  final String text;
}
