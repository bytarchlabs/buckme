// 4kHdHub, ported from the Eclipsia CloudStream source `hexion.js`.
//
// Searches the site for the TMDB title, opens the matching movie/series card
// and reads the download items on that page. Every download button is routed
// through its file host (HubCloud, HubDrive, PixelDrain, Mega, Buzz, Google
// Drive, T3, 10Gbps, FSL...) and the direct links are ranked by resolution
// and size.

import 'dart:convert';

import 'eclipsia_framework.dart';

class HexionSource extends ESiteSource {
  @override
  String get id => 'hexion';

  @override
  String get name => 'Hexion.';

  @override
  String get siteUrl => 'https://4khdhub.lol';

  static const String _base = 'https://4khdhub.lol';
  static const String _megaApi = 'https://g.api.mega.co.nz/cs';
  static const String _userAgent = 'Mozilla/5.0 (Linux; Android 10; K) '
      'AppleWebKit/537.36 (KHTML, like Gecko) Chrome/159.0.0.0 '
      'Mobile Safari/537.36';

  static const Map<String, String> _headers = <String, String>{
    'User-Agent': _userAgent,
  };

  static const Map<String, String> _apiHeaders = <String, String>{
    'User-Agent': _userAgent,
    'Accept': 'application/json',
  };

  @override
  Future<List<EStream>> streams(EQuery query) => guard(() async {
        final mediaType = _normalizeType(query.mediaType);
        if (!RegExp(r'^\d+$').hasMatch(query.tmdbId)) {
          return const <EStream>[];
        }
        if (mediaType != 'movie' && mediaType != 'tv') {
          return const <EStream>[];
        }
        if (mediaType == 'tv' && (query.season <= 0 || query.episode <= 0)) {
          return const <EStream>[];
        }
        final isTv = mediaType == 'tv';

        final info = await _fetchTmdbInfo(query.tmdbId, mediaType);
        if (info == null) return const <EStream>[];
        final card = await _searchSite(info, isTv, 0);
        if (card == null) return const <EStream>[];
        final html = await eFetch(es(card['url']), headers: _headers);
        if (html.isEmpty) return const <EStream>[];

        List<Map<String, dynamic>> files;
        if (!isTv) {
          files = _movieFiles(html);
        } else {
          final target =
              await _fetchTarget(query.season, query.episode, query.tmdbId);
          if (target == null) return const <EStream>[];
          files = _episodeFiles(html, target);
        }
        final rows = await _resolveFiles(files);
        return _rank(rows, eInt(info['runtime']));
      });

  static String _normalizeType(String mediaType) {
    final type = mediaType.toLowerCase().trim();
    if (type == 'series' || type == 'show' || type == 'other') return 'tv';
    return type;
  }

  // ---- TMDB ----

  Future<Map<String, dynamic>?> _fetchTmdbInfo(String id, String type) async {
    final data = await eTmdb('/$type/$id', <String, String>{
      'append_to_response': 'alternative_titles',
    });
    if (data.isEmpty) return null;
    final alt = eMap(data['alternative_titles']);
    final altList = eList(eTruthy(alt['titles']) ? alt['titles'] : alt['results']);
    final extra = <String>[];
    for (final raw in altList) {
      final item = eMap(raw);
      if (!RegExp(r'^(US|GB|IN)$').hasMatch(es(item['iso_3166_1']))) continue;
      extra.add(es(item['title']));
    }
    final candidates = <String>[
      es(data['title']).isNotEmpty ? es(data['title']) : es(data['name']),
      es(data['original_title']).isNotEmpty
          ? es(data['original_title'])
          : es(data['original_name']),
      ...extra,
    ];
    final titles = <String>[];
    for (final title in candidates) {
      if (title.isEmpty || _normalizeTitle(title).isEmpty) continue;
      if (titles.contains(title)) continue;
      titles.add(title);
    }
    final limited = titles.take(4).toList();
    final date = es(data['release_date']).isNotEmpty
        ? es(data['release_date'])
        : es(data['first_air_date']);
    final year = eInt(eSubstr(date, 0, 4));
    final runtime = type == 'tv' ? _tvRuntime(data) : eInt(data['runtime']);
    if (limited.isEmpty) return null;
    return <String, dynamic>{
      'titles': limited,
      'year': year,
      'runtime': runtime,
    };
  }

  static int _tvRuntime(Map<String, dynamic> data) {
    final episodeRun = eList(data['episode_run_time']);
    if (episodeRun.isNotEmpty && eTruthy(episodeRun.first)) {
      return eInt(episodeRun.first);
    }
    final last = eMap(data['last_episode_to_air']);
    if (eTruthy(last['runtime'])) return eInt(last['runtime']);
    return 0;
  }

  /// The special long-running show whose site seasons differ from TMDB's:
  /// maps the requested TMDB episode onto the site's flat episode list.
  Future<Map<String, int>?> _fetchTarget(
      int season, int episode, String id) async {
    if (id != '65942') {
      return <String, int>{'season': season, 'episode': episode};
    }
    final show = await eTmdb('/tv/$id');
    final seasons = <int>[
      for (final raw in eList(show['seasons']))
        if (eInt(eMap(raw)['season_number']) > 0)
          eInt(eMap(raw)['season_number']),
    ];
    final lists = await eRunAll<Map<String, dynamic>>(
        seasons, (n) => eTmdb('/tv/$id/season/${eInt(n)}'));
    if (lists.isEmpty) return null;
    for (final list in lists) {
      if (list == null || list['episodes'] == null) return null;
    }
    final all = <Map<String, dynamic>>[];
    for (final list in lists) {
      if (list == null) continue;
      for (final raw in eList(list['episodes'])) all.add(eMap(raw));
    }
    all.sort((a, b) {
      final bySeason =
          eInt(a['season_number']).compareTo(eInt(b['season_number']));
      return bySeason != 0
          ? bySeason
          : eInt(a['episode_number']).compareTo(eInt(b['episode_number']));
    });
    for (var i = 0; i < all.length; i++) {
      if (eInt(all[i]['season_number']) == season &&
          eInt(all[i]['episode_number']) == episode) {
        return i < 25
            ? <String, int>{'season': 1, 'episode': i + 1}
            : <String, int>{'position': i - 25};
      }
    }
    return null;
  }

  // ---- site search ----

  Future<Map<String, dynamic>?> _searchSite(
      Map<String, dynamic> info, bool isTv, int index) async {
    final titles = eList(info['titles']);
    if (index >= titles.length) return null;
    final raw = es(titles[index]);
    var title = raw
        .replaceAll(RegExp(r'\([^)]*\)|\[[^\]]*\]'), ' ')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
    if (title.isEmpty) title = raw;
    final html = await eFetch(
        '$_base/?s=${Uri.encodeQueryComponent(title)}',
        headers: _headers);
    final card = _pickCard(_parseCards(html), title, info, isTv);
    return card ?? await _searchSite(info, isTv, index + 1);
  }

  List<Map<String, dynamic>> _parseCards(String html) {
    final cards = <Map<String, dynamic>>[];
    for (final card in _byClass(html, 'movie-card')) {
      final inner = es(card['inner']);
      final img =
          RegExp(r'<img\b[^<>]*>', caseSensitive: false).firstMatch(inner);
      final yearMatch =
          RegExp(r'\d{4}').firstMatch(_firstText(inner, 'movie-card-meta'));
      final url = _toAbsoluteUrl(_getAttr(es(card['tag']), 'href'), '$_base/');
      var title = _firstText(inner, 'movie-card-title');
      if (title.isEmpty && img != null) {
        title = _getAttr(img.group(0) ?? '', 'alt').trim();
      }
      if (url.isEmpty || title.isEmpty) continue;
      cards.add(<String, dynamic>{
        'url': url,
        'title': title,
        'year': yearMatch == null ? 0 : eInt(yearMatch.group(0)),
        'isSeries': url.contains('-series-'),
      });
    }
    return cards;
  }

  Map<String, dynamic>? _pickCard(List<Map<String, dynamic>> cards,
      String title, Map<String, dynamic> info, bool isTv) {
    Map<String, dynamic>? best;
    var bestScore = 0;
    final expectedYear = eInt(info['year']);
    for (final card in cards) {
      final match = _scoreTitleMatch(es(card['title']), title);
      final close = _isYearMatch(eInt(card['year']), expectedYear);
      final isSeries = card['isSeries'] == true;
      if (match == 0 || (!isTv && isSeries)) continue;
      if (!close && !(isTv && match == 2 && eInt(card['year']) > expectedYear)) {
        continue;
      }
      if (match == 1 && eInt(card['year']) != expectedYear) continue;
      final score = match * 8 +
          (isSeries == isTv ? 4 : 0) +
          (eInt(card['year']) == expectedYear ? 2 : (close ? 1 : 0));
      if (score > bestScore) {
        best = card;
        bestScore = score;
      }
    }
    return best;
  }

  static String _normalizeTitle(Object? value) {
    var text = es(value).toLowerCase();
    text = text.replaceAll(RegExp(r'\([^)]*\)|\[[^\]]*\]'), ' ');
    text = text.replaceAll('&', ' and ');
    text = text.replaceAll(RegExp("['\u2019]"), '');
    text = text.replaceAll(RegExp(r'[\s!-/:-@\[-`{-~\u2013\u2014]+'), ' ');
    return text.trim();
  }

  static int _scoreTitleMatch(String candidate, String expected) {
    final a = _normalizeTitle(candidate);
    final b = _normalizeTitle(expected);
    if (a.isEmpty || b.isEmpty) return 0;
    if (a == b) return 2;
    return '$a '.startsWith('$b ') ? 1 : 0;
  }

  static bool _isYearMatch(int post, int expected) {
    if (post == 0 || expected == 0) return true;
    return (post - expected).abs() <= 1;
  }

  // ---- movie page ----

  List<Map<String, dynamic>> _movieFiles(String html) {
    final files = <Map<String, dynamic>>[];
    for (final item in _byClass(html, 'download-item')) {
      final inner = es(item['inner']);
      var name = _firstText(inner, 'file-title');
      final headers = _byClass(inner, 'download-header');
      final header = headers.isEmpty ? null : headers.first;
      var size = '';
      if (header != null) {
        final headerInner = es(header['inner']);
        if (name.isEmpty) {
          name = _textOf(headerInner.replaceAll(
              RegExp(r'<([a-z0-9]+)\b[^>]*>[\s\S]*?<\/\1>',
                  caseSensitive: false),
              ' '));
        }
        for (final badge in _byClass(headerInner, 'badge')) {
          final text = _textOf(es(badge['inner']));
          if (size.isEmpty &&
              RegExp(r'\d\s*(GB|MB)', caseSensitive: false).hasMatch(text)) {
            size = text;
          }
        }
      }
      final links = _webLinks(inner);
      if (links.isEmpty) continue;
      files.add(<String, dynamic>{
        'name': name,
        'text': '$name ${header == null ? '' : _textOf(es(header['inner']))}',
        'size': size,
        'links': links,
      });
    }
    return files;
  }

  // ---- episode page ----

  List<Map<String, dynamic>> _episodeFiles(
      String html, Map<String, int> target) {
    final sections = _findElements(html, (tag) => _getAttr(tag, 'id') == 'episodes');
    if (sections.isEmpty) return <Map<String, dynamic>>[];
    final files = <Map<String, dynamic>>[];
    for (final group in _byClass(es(sections.first['inner']), 'season-item')) {
      if (!_hasClass(es(group['tag']), 'episode-item')) continue;
      final groupInner = es(group['inner']);
      final match = RegExp(r'S(\d+)', caseSensitive: false)
              .firstMatch(_firstText(groupInner, 'episode-title')) ??
          RegExp(r'(\d+)').firstMatch(_firstText(groupInner, 'episode-number'));
      final groupSeason = match == null ? 1 : eInt(match.group(1));
      for (final item in _byClass(groupInner, 'episode-download-item')) {
        final itemInner = es(item['inner']);
        final name = _firstText(itemInner, 'episode-file-title');
        final found = RegExp(r'(\d+)').firstMatch(_firstText(itemInner, 'badge-psa')) ??
            RegExp(r'E(\d+)', caseSensitive: false).firstMatch(name);
        if (found == null) continue;
        final linksHtml = _byClass(itemInner, 'episode-links')
            .map((box) => es(box['inner']))
            .join('');
        final links = _webLinks(linksHtml);
        if (links.isEmpty) continue;
        final text =
            '$name ${_textOf(itemInner.replaceAll(RegExp(r'<a\b[\s\S]*?<\/a>', caseSensitive: false), ' '))}';
        files.add(<String, dynamic>{
          'season': groupSeason,
          'episode': eInt(found.group(1)),
          'name': name,
          'text': text,
          'size': _firstText(itemInner, 'badge-size'),
          'links': links,
        });
      }
    }
    return _selectEpisode(files, target);
  }

  static List<Map<String, dynamic>> _selectEpisode(
      List<Map<String, dynamic>> files, Map<String, int> target) {
    var wanted = target;
    final position = target['position'];
    if (position != null) {
      final sorted = files.where((f) => eInt(f['season']) >= 2).toList()
        ..sort((a, b) {
          final bySeason = eInt(a['season']).compareTo(eInt(b['season']));
          return bySeason != 0
              ? bySeason
              : eInt(a['episode']).compareTo(eInt(b['episode']));
        });
      final keys = <Map<String, dynamic>>[];
      for (var i = 0; i < sorted.length; i++) {
        if (i == 0 ||
            sorted[i]['season'] != sorted[i - 1]['season'] ||
            sorted[i]['episode'] != sorted[i - 1]['episode']) {
          keys.add(sorted[i]);
        }
      }
      if (position < 0 || position >= keys.length) {
        return <Map<String, dynamic>>[];
      }
      wanted = <String, int>{
        'season': eInt(keys[position]['season']),
        'episode': eInt(keys[position]['episode']),
      };
    }
    return files
        .where((f) =>
            eInt(f['season']) == wanted['season'] &&
            eInt(f['episode']) == wanted['episode'])
        .toList();
  }

  // ---- link resolution ----

  Future<List<Map<String, dynamic>>> _resolveFiles(
      List<Map<String, dynamic>> files) async {
    final jobs = <Map<String, dynamic>>[];
    for (final file in files) {
      for (final link in eList(file['links'])) {
        jobs.add(<String, dynamic>{'file': file, 'link': es(link)});
      }
    }
    final found = await eRunAll<Map<String, dynamic>>(
        jobs, (job) => _resolveLink(eMap(job)));
    final seenDrives = <String>{};
    final drives = <Map<String, dynamic>>[];
    for (final entry in found) {
      if (entry == null) continue;
      final cloud = es(entry['cloud']);
      final id = RegExp(r'/(?:drive|file)/([A-Za-z0-9]+)').firstMatch(cloud);
      final key = '\$${id == null ? cloud : id.group(1)}';
      if (!cloud.contains('hubcloud') || seenDrives.contains(key)) {
        entry['cloud'] = '';
      } else {
        seenDrives.add(key);
      }
      drives.add(entry);
    }
    final lists = await eRunAll<List<Map<String, dynamic>>>(drives,
        (entry) {
      final cloud = es(eMap(entry)['cloud']);
      if (cloud.isEmpty) return Future.value(<Map<String, dynamic>>[]);
      return _hubCloud(eMap(eMap(entry)['file']), cloud);
    });
    final out = <Map<String, dynamic>>[];
    for (var i = 0; i < drives.length; i++) {
      out.addAll(eMapList(drives[i]['rows']));
      final list = lists[i];
      if (list != null) out.addAll(list);
    }
    return out;
  }

  Future<Map<String, dynamic>?> _resolveLink(
      Map<String, dynamic> job) async {
    final file = eMap(job['file']);
    final link = es(job['link']);
    final direct = link.contains('hubcloud') || link.contains('hubdrive');
    final target = direct ? link : await _decodeGreen(link);
    if (target.contains('hubdrive')) return _hubDrive(file, target);
    return <String, dynamic>{
      'file': file,
      'rows': <Map<String, dynamic>>[],
      'cloud': target,
    };
  }

  /// Unwraps the green base64 chain some buttons point at.
  Future<String> _decodeGreen(String url) async {
    final body = await eFetch(url,
        headers: <String, String>{
          'User-Agent': _userAgent,
          'Referer': '$_base/',
        });
    final match = RegExp(r"s\('o','([^']+)'").firstMatch(body);
    if (match == null) return '';
    var rotated = _decodeBase64(_decodeBase64(match.group(1) ?? ''));
    rotated = rotated.replaceAllMapped(
        RegExp('[a-z]', caseSensitive: false), (m) {
      final code = (m.group(0) ?? '').codeUnitAt(0);
      final base = code <= 90 ? 65 : 97;
      return String.fromCharCode((code - base + 13) % 26 + base);
    });
    final data = _parseJson(_decodeBase64(rotated));
    final o = data is Map ? es(eMap(data)['o']) : '';
    return o.isEmpty ? '' : _decodeBase64(o);
  }

  // ---- hosts ----

  Future<List<Map<String, dynamic>>> _hubCloud(
      Map<String, dynamic> file, String url) async {
    final drive = await _fetchPage(url);
    final html = es(drive['html']);
    Map<String, dynamic>? button;
    for (final a in _anchorsOf(html)) {
      if (es(a['id']) == 'download') {
        button = a;
        break;
      }
    }
    final script = RegExp(r"var url\s*=\s*'([^']+)'").firstMatch(html);
    final gamer = button != null && es(button['href']).startsWith('http')
        ? es(button['href'])
        : script != null
            ? (script.group(1) ?? '')
            : '';
    if (gamer.isEmpty) return <Map<String, dynamic>>[];
    final page = await eFetch(gamer,
        headers: <String, String>{
          'User-Agent': _userAgent,
          'Referer': es(drive['url']),
        });
    return _readButtons(file, page);
  }

  Future<Map<String, dynamic>?> _hubDrive(
      Map<String, dynamic> file, String url) async {
    final page = await _fetchPage(url);
    final html = es(page['html']);
    if (html.isEmpty) return null;
    Map<String, dynamic>? cloud;
    for (final a in _anchorsOf(html)) {
      final href = es(a['href']);
      if (href.contains('hubcloud') && href.contains('/drive/')) {
        cloud = a;
        break;
      }
    }
    final nodes = _findElements(html, (tag) => _getAttr(tag, 'id') == 'down-id');
    List<Map<String, dynamic>> rows;
    try {
      rows = await _hubDriveInstant(file, es(page['url']),
          nodes.isEmpty ? '' : _textOf(es(nodes.first['inner'])));
    } catch (_) {
      rows = <Map<String, dynamic>>[];
    }
    return <String, dynamic>{
      'file': file,
      'rows': rows,
      'cloud': cloud == null ? '' : es(cloud['href']),
    };
  }

  Future<List<Map<String, dynamic>>> _hubDriveInstant(
      Map<String, dynamic> file, String pageUrl, String downId) async {
    final match = RegExp(r'/file/([A-Za-z0-9]+)').firstMatch(pageUrl);
    final id = downId.isNotEmpty ? downId : (match?.group(1) ?? '');
    if (id.isEmpty) return <Map<String, dynamic>>[];
    final response = await eHttp(
      '${_originOf(pageUrl)}/ajax.php?ajax=direct-download',
      method: 'POST',
      headers: <String, String>{
        'User-Agent': _userAgent,
        'Content-Type': 'application/x-www-form-urlencoded',
        'X-Requested-With': 'XMLHttpRequest',
        'X-Tz': _tzHeader(),
        'Referer': pageUrl,
      },
      body: 'id=${Uri.encodeComponent(id)}',
    );
    final data = _parseJson(eHttpBody(response));
    if (data is! Map || es(eMap(data)['code']) != '200') {
      return <Map<String, dynamic>>[];
    }
    final info = eMap(data);
    final path = info['file'] is String ? es(info['file']) : '';
    final name = RegExp(r'[?&]n=([^&]+)').firstMatch(path);
    final isZip = name != null &&
        RegExp(r'\.zip$', caseSensitive: false)
            .hasMatch(_decodeBase64(_decodeParam(name.group(1) ?? '')));
    final nested = eMap(info['data']);
    final gd = nested['gd'] is String ? es(nested['gd']) : '';
    final direct = RegExp(r'googleusercontent|drive\.google').hasMatch(gd)
        ? <Map<String, dynamic>>[]
        : _makeRow(file, 'HubDrive', gd);
    if (path.isEmpty || isZip) return direct;
    final rows = await _readLanding(
        file, _toAbsoluteUrl(path, '${_originOf(pageUrl)}/'), pageUrl);
    return <Map<String, dynamic>>[...rows, ...direct];
  }

  Future<List<Map<String, dynamic>>> _readLanding(
      Map<String, dynamic> file, String url, String referer) async {
    final html = await eFetch(url,
        headers: <String, String>{
          'User-Agent': _userAgent,
          'Referer': referer,
        });
    final rows = <Map<String, dynamic>>[];
    for (final a in _anchorsOf(html)) {
      final href = _toAbsoluteUrl(es(a['href']), url);
      if (!href.startsWith('http') || href.contains('hubdrive.blog')) continue;
      final text = es(a['text']);
      final isButton =
          RegExp(r'^(download here|try instant)', caseSensitive: false)
              .hasMatch(text);
      if (!isButton &&
          !RegExp(r'workers\.dev|\.r2\.dev|r2\.cloudflarestorage\.com|data\.gd',
                  caseSensitive: false)
              .hasMatch(href)) {
        continue;
      }
      rows.addAll(_makeRow(
          file,
          RegExp(r'workers\.dev', caseSensitive: false).hasMatch(href)
              ? 'gDrive'
              : 'HubDrive',
          href));
    }
    return rows;
  }

  Future<List<Map<String, dynamic>>> _readButtons(
      Map<String, dynamic> file, String html) async {
    final live = _parseJsPixel(html);
    final seen = <String>{};
    final rows = <Map<String, dynamic>>[];
    for (final a in _anchorsOf(html)) {
      var href = es(a['href']);
      final id = es(a['id']);
      final liveHref = es(live['\$$id']);
      if (liveHref.isNotEmpty) {
        href = liveHref;
      } else if (id.startsWith('pxl') ||
          href.toLowerCase().contains('negn6f')) {
        href = es(live['\$pxl']).isNotEmpty ? es(live['\$pxl']) : href;
      }
      if (href.isEmpty || !seen.add(href)) continue;
      try {
        rows.addAll(await _resolveButton(file, es(a['text']), href));
      } catch (_) {
        // A failing host just contributes nothing.
      }
    }
    return rows;
  }

  /// The page's JS reassigns some anchor hrefs from variables; read those.
  static Map<String, String> _parseJsPixel(String html) {
    final vars = <String, String>{};
    final out = <String, String>{};
    var fallback = '';
    for (final match in RegExp(
            r'''var\s+([A-Za-z_]\w*)\s*=\s*["']([^"']+)["']''')
        .allMatches(html)) {
      final key = '\$${match.group(1)}';
      final value = match.group(2) ?? '';
      vars[key] = value;
      if (RegExp('pixeldrain', caseSensitive: false).hasMatch(value)) {
        if ((match.group(1) ?? '').startsWith('pxl')) out[key] = value;
        if (fallback.isEmpty) fallback = value;
      }
    }
    if (es(out['\$pxl']).isEmpty && fallback.isNotEmpty) {
      out['\$pxl'] = fallback;
    }
    for (final match in RegExp(
            r'''getElementById\(\s*["']([^"']+)["']\s*\)\s*\.\s*href\s*=\s*([A-Za-z_]\w*)''')
        .allMatches(html)) {
      final value = es(vars['\$${match.group(2)}']);
      if (value.isNotEmpty) out['\$${match.group(1)}'] = value;
    }
    for (final match in RegExp(
            r'''getElementById\(\s*["']([^"']+)["']\s*\)\s*\.\s*href\s*=\s*["']([^"']+)["']''')
        .allMatches(html)) {
      out['\$${match.group(1)}'] = match.group(2) ?? '';
    }
    return out;
  }

  Future<List<Map<String, dynamic>>> _resolveButton(
      Map<String, dynamic> file, String text, String href) async {
    final label = text.toLowerCase();
    final link = href.toLowerCase();
    if (!href.startsWith('http') || !RegExp(r'^(download|watch)').hasMatch(label)) {
      return <Map<String, dynamic>>[];
    }
    if (RegExp(r'telegram|zipdisk|tbox').hasMatch(label) ||
        link.split('?')[0].endsWith('.zip')) {
      return <Map<String, dynamic>>[];
    }
    if (link.contains('/drive/zd/') || link.contains('pixel.hubcloud')) {
      return <Map<String, dynamic>>[];
    }
    if (label.contains('t3') || link.contains('t3dl.php')) return _t3(file, href);
    if (label.contains('10gbps') || link.contains('gpdl')) {
      return _tenGbps(file, href);
    }
    if (link.contains('drive.google') || link.contains('googleusercontent')) {
      return _gdrive(file, href);
    }
    if (label.contains('fslv2')) return _makeRow(file, 'FSLv2', href);
    if (label.contains('fsl')) return _makeRow(file, 'FSL', href);
    if (label.contains('buzz')) return _buzz(file, href);
    if (label.contains('mgt') || link.contains('transfer.it')) {
      return _mgt(file, href);
    }
    if (label.contains('pixel') || link.contains('pixeldrain')) {
      return _pixel(file, href);
    }
    if (label.contains('download file')) {
      return _makeRow(file, 'HubCloud', href);
    }
    if (label.startsWith('watch')) return _watch(file, href);
    return <Map<String, dynamic>>[];
  }

  Future<List<Map<String, dynamic>>> _t3(
      Map<String, dynamic> file, String href) async {
    final direct = await _resolveFinalUrl(href, 0);
    return direct == href ? <Map<String, dynamic>>[] : _makeRow(file, 'T3', direct);
  }

  Future<List<Map<String, dynamic>>> _tenGbps(
      Map<String, dynamic> file, String href) async {
    final found = await _resolveFinalUrl(href, 0);
    var url = found.isEmpty ? href : found;
    final at = url.indexOf('link=');
    if (at != -1) url = _decodeParam(url.substring(at + 5));
    if (url == href &&
        !RegExp(r'googleusercontent|\.(mkv|mp4)(\?|$)', caseSensitive: false)
            .hasMatch(url)) {
      return <Map<String, dynamic>>[];
    }
    return _makeRow(file, '10Gbps', url);
  }

  List<Map<String, dynamic>> _gdrive(
      Map<String, dynamic> file, String href) {
    var url = href;
    if (RegExp('drive\\.google', caseSensitive: false).hasMatch(href)) {
      final id = RegExp(r'/file/d/([A-Za-z0-9_-]+)').firstMatch(href) ??
          RegExp(r'[?&]id=([A-Za-z0-9_-]+)').firstMatch(href);
      if (id != null) {
        url = 'https://drive.usercontent.google.com/download'
            '?id=${id.group(1)}&export=download&confirm=t';
      }
    }
    return _makeRow(file, 'GDrive', url);
  }

  List<Map<String, dynamic>> _watch(
      Map<String, dynamic> file, String href) {
    final match = RegExp(r'[?&]u=([^&]+)').firstMatch(href);
    final real = match == null ? '' : _decodeBase64(_decodeParam(match.group(1) ?? ''));
    return real.contains('googleusercontent')
        ? <Map<String, dynamic>>[]
        : _makeRow(file, 'Watch', real);
  }

  Future<List<Map<String, dynamic>>> _pixel(
      Map<String, dynamic> file, String href) async {
    final match =
        RegExp(r'/(?:u|file)/([A-Za-z0-9]+)', caseSensitive: false).firstMatch(href);
    if (match == null ||
        (match.group(1) ?? '').toLowerCase() == 'negn6f') {
      return <Map<String, dynamic>>[];
    }
    final host = RegExp('pixeldrain\\.com', caseSensitive: false).hasMatch(href)
        ? 'https://pixeldrain.com'
        : 'https://pixeldrain.dev';
    final id = match.group(1) ?? '';
    final info = await eFetchJson('$host/api/file/$id/info', headers: _apiHeaders);
    if (info == null) return <Map<String, dynamic>>[];
    final infoMap = eMap(info);
    if (infoMap['can_download'] == false) return <Map<String, dynamic>>[];
    if (infoMap['size'] != null && !(eDouble(infoMap['size']) > 0)) {
      return <Map<String, dynamic>>[];
    }
    return _makeRow(file, 'Pixel', '$host/api/file/$id', '$host/');
  }

  Future<List<Map<String, dynamic>>> _buzz(
      Map<String, dynamic> file, String href) async {
    final last = href.replaceAll(RegExp(r'/+$'), '').split('/').last;
    String id;
    if (RegExp(r'^[a-z0-9]{8,20}$', caseSensitive: false).hasMatch(last)) {
      id = last;
    } else {
      final match =
          RegExp(r'([a-z0-9]{8,20})/?(?:\?[^/]*)?$', caseSensitive: false)
              .firstMatch(href);
      id = match?.group(1) ?? last;
    }
    final landing =
        await _fetchPage('${_originOf(href)}/$id', <String, String>{'User-Agent': _userAgent});
    final page = es(landing['html']);
    final base = _originOf(es(landing['url']));
    final pageUrl = '$base/$id';
    var link = RegExp(r'''<a[^>]*hx-get=["']([^"']*download[^"']*)["']''',
            caseSensitive: false)
        .firstMatch(page);
    link ??= RegExp(r'''href=["']([^"']*\/download[^"']*)["']''',
            caseSensitive: false)
        .firstMatch(page);
    if (link == null) return <Map<String, dynamic>>[];
    final value = _decodeEntities(link.group(1) ?? '');
    final token = value.startsWith('http')
        ? value
        : '$base/${value.replaceAll(RegExp(r'^/+'), '')}';
    final response = await eHttp(
      token,
      headers: <String, String>{
        'User-Agent': _userAgent,
        'HX-Request': 'true',
        'HX-Current-URL': pageUrl,
        'Sec-Fetch-Dest': 'empty',
        'Sec-Fetch-Mode': 'cors',
        'Sec-Fetch-Site': 'same-origin',
        'Accept': '*/*',
        'Referer': pageUrl,
        'Range': 'bytes=0-0',
      },
      followRedirects: false,
    );
    final redirect = _headerOf(response, 'hx-redirect');
    final direct =
        redirect.isNotEmpty ? redirect : _headerOf(response, 'location');
    if (direct.startsWith('http')) return _makeRow(file, 'Buzz', direct);
    final text = eHttpBody(response);
    for (final match in RegExp(r'''https?://[^\s"'<>]+''').allMatches(text)) {
      final url = match.group(0) ?? '';
      if (RegExp('download', caseSensitive: false).hasMatch(url) ||
          RegExp(r'\.(mkv|mp4|avi|webm|m4v|ts)(\?|$)', caseSensitive: false)
              .hasMatch(url)) {
        return _makeRow(file, 'Buzz', url);
      }
    }
    return <Map<String, dynamic>>[];
  }

  Future<List<Map<String, dynamic>>> _mgt(
      Map<String, dynamic> file, String href) async {
    final handle = href.replaceAll(RegExp(r'/+$'), '').split('/').last;
    final response = await eHttp(
      '$_megaApi?x=$handle',
      method: 'POST',
      headers: <String, String>{
        'User-Agent': _userAgent,
        'Content-Type': 'application/json',
      },
      body: '[{"a":"f","c":1,"r":1}]',
    );
    final data = _parseJson(eHttpBody(response));
    final nodes = data is List && data.isNotEmpty
        ? eList(eMap(data[0])['f'])
        : <dynamic>[];
    Map<String, dynamic>? best;
    for (final raw in nodes) {
      final node = eMap(raw);
      if (node['t'] == 0 &&
          eTruthy(node['h']) &&
          (best == null || eDouble(node['s']) > eDouble(best['s']))) {
        best = node;
      }
    }
    if (best == null) return <Map<String, dynamic>>[];
    final url = '$_megaApi/g?x=$handle&n=${es(best['h'])}&fn=video.mkv';
    final direct = await _probe(url, 'https://transfer.it/');
    if (direct == url || direct.contains('transfer.it')) {
      return <Map<String, dynamic>>[];
    }
    return _makeRow(file, 'Mega', direct);
  }

  // ---- direct url helpers ----

  Future<String> _resolveFinalUrl(String url, int hops) async {
    final next = await _probe(url);
    if (next.isEmpty ||
        next == url ||
        hops >= 6 ||
        RegExp(r'\.(mkv|mp4)(\?|$)', caseSensitive: false).hasMatch(next)) {
      return next;
    }
    return _resolveFinalUrl(next, hops + 1);
  }

  /// One request without following redirects, to read where a link points.
  Future<String> _probe(String url, [String? referer]) async {
    final headers = <String, String>{
      'User-Agent': _userAgent,
      'Range': 'bytes=0-0',
    };
    if (referer != null) headers['Referer'] = referer;
    final response = await eHttp(url, headers: headers, followRedirects: false);
    if (response.isEmpty) return '';
    final location = _headerOf(response, 'location');
    if (location.isNotEmpty) return _toAbsoluteUrl(location, url);
    final finalUrl = es(response['url']);
    return finalUrl.isEmpty ? url : finalUrl;
  }

  List<Map<String, dynamic>> _makeRow(Map<String, dynamic> file, String server,
      String url, [String referer = '']) {
    final link = url.trim().replaceAll(' ', '%20');
    if (!RegExp(r'^https?://[^\s]+$', caseSensitive: false).hasMatch(link)) {
      return <Map<String, dynamic>>[];
    }
    final byName = _resolutionOf(es(file['name']));
    return <Map<String, dynamic>>[
      <String, dynamic>{
        'server': server,
        'url': link,
        'referer': referer,
        'text': eLower(file['text']),
        'resolution': byName.isNotEmpty ? byName : _resolutionOf(es(file['text'])),
        'size': es(file['size']),
        'bytes': _parseSizeToBytes(es(file['size'])),
      }
    ];
  }

  static String _resolutionOf(String text) {
    final match = RegExp(r'(2160p|1440p|1080p|720p|576p|480p|360p)',
            caseSensitive: false)
        .firstMatch(text);
    if (match != null) return (match.group(1) ?? '').toLowerCase();
    return RegExp(r'\b4K\b|UHD', caseSensitive: false).hasMatch(text)
        ? '2160p'
        : '';
  }

  static int _parseSizeToBytes(String text) {
    final match = RegExp(r'(\d+(?:\.\d+)?)\s*(TB|GB|MB|KB)',
            caseSensitive: false)
        .firstMatch(text);
    if (match == null) return 0;
    final powers = <String, int>{'KB': 1, 'MB': 2, 'GB': 3, 'TB': 4};
    final power = powers[(match.group(2) ?? '').toUpperCase()] ?? 0;
    final value = double.tryParse(match.group(1) ?? '') ?? 0;
    var factor = 1;
    for (var i = 0; i < power; i++) {
      factor *= 1024;
    }
    return (value * factor).round();
  }

  static String _tzHeader() {
    final minutes = -DateTime.now().timeZoneOffset.inMinutes;
    final abs = minutes.abs();
    final pad = abs % 60 < 10 ? '0' : '';
    return '${minutes < 0 ? '-' : '+'}${abs ~/ 60}.$pad${abs % 60}';
  }

  // ---- ranking and metadata ----

  List<EStream> _rank(List<Map<String, dynamic>> rows, int runtimeMinutes) {
    final indexed = <MapEntry<int, Map<String, dynamic>>>[
      for (var i = 0; i < rows.length; i++) MapEntry(i, rows[i])
    ];
    indexed.sort((a, b) {
      final byResolution = eInt(b.value['resolution']) - eInt(a.value['resolution']);
      if (byResolution != 0) return byResolution;
      final byBytes = eInt(b.value['bytes']) - eInt(a.value['bytes']);
      if (byBytes != 0) return byBytes;
      return a.key - b.key;
    });
    final seen = <String>{};
    final streams = <EStream>[];
    for (final entry in indexed) {
      final url = es(entry.value['url']);
      if (!seen.add(url)) continue;
      streams.add(_toStream(entry.value, runtimeMinutes));
    }
    return streams;
  }

  EStream _toStream(Map<String, dynamic> row, int runtimeMinutes) {
    final meta = _enrichMetadata(
      es(row['text']),
      es(row['resolution']),
      es(row['server']),
      es(row['size']),
      eInt(row['bytes']),
      runtimeMinutes,
    );
    final headers = <String, String>{'User-Agent': _userAgent};
    if (eTruthy(row['referer'])) headers['Referer'] = es(row['referer']);
    return EStream(
      url: es(row['url']),
      label: meta['title'] ?? '',
      quality: meta['quality'] ?? '',
      headers: headers,
    );
  }

  static Map<String, String> _enrichMetadata(String src, String qualityStr,
      String serverLabel, String sizeStr, int sizeBytes, int minutes) {
    const bullet = ' \u2022 ';
    const r51 = r'5[.\s]?1';
    const r71 = r'7[.\s]?1';
    final audioTable = <MapEntry<RegExp, String>>[
      MapEntry(
          RegExp('ddp.?$r51.*truehd.*$r71|truehd.*$r71.*ddp.?$r51',
              caseSensitive: false),
          'DDP 5.1 + TrueHD 7.1'),
      MapEntry(
          RegExp('ddp.?$r51.*ddp.?$r71|ddp.?$r71.*ddp.?$r51',
              caseSensitive: false),
          'DDP 5.1 + DDP 7.1'),
      MapEntry(
          RegExp('ddp.?$r51.*aac.?$r71|aac.?$r71.*ddp.?$r51',
              caseSensitive: false),
          'DDP 5.1 + AAC 7.1'),
      MapEntry(RegExp('ddp.?$r51', caseSensitive: false), 'DDP 5.1'),
      MapEntry(RegExp('truehd', caseSensitive: false), 'TrueHD 7.1'),
      MapEntry(RegExp('aac.*$r71|$r71.*aac', caseSensitive: false), 'AAC 7.1'),
      MapEntry(RegExp('aac', caseSensitive: false), 'AAC 5.1'),
    ];
    final languageTable = <MapEntry<RegExp, String>>[
      MapEntry(RegExp(r'\b(?:english|eng)\b', caseSensitive: false), 'English'),
      MapEntry(RegExp(r'\bhindi\b', caseSensitive: false), 'Hindi'),
      MapEntry(RegExp(r'\btamil\b', caseSensitive: false), 'Tamil'),
      MapEntry(RegExp(r'\btelugu\b', caseSensitive: false), 'Telugu'),
      MapEntry(RegExp(r'\bmalayalam\b', caseSensitive: false), 'Malayalam'),
      MapEntry(RegExp(r'\bkannada\b', caseSensitive: false), 'Kannada'),
      MapEntry(
          RegExp(r'\b(?:bengali|bangla)\b', caseSensitive: false), 'Bengali'),
      MapEntry(RegExp(r'\bpunjabi\b', caseSensitive: false), 'Punjabi'),
      MapEntry(RegExp(r'\bmarathi\b', caseSensitive: false), 'Marathi'),
    ];

    final langParts = <String>[
      for (final entry in languageTable)
        if (entry.key.hasMatch(src)) entry.value
    ];

    var source = 'WEB-DL';
    var isRemux = false;
    if (RegExp(r'\bremux\b', caseSensitive: false).hasMatch(src)) {
      source = 'Blu-ray';
      isRemux = true;
    } else if (RegExp(r'\bblu[-\s]?ray\b', caseSensitive: false).hasMatch(src)) {
      source = 'Blu-ray';
    } else if (RegExp(r'\b(?:webrip|hdrip)\b', caseSensitive: false)
        .hasMatch(src)) {
      source = 'WEB-Rip';
    }

    final isImax = RegExp(r'\bimax\b', caseSensitive: false).hasMatch(src);
    final bit10Tag = RegExp(r'\b10[\s-]?bit\b', caseSensitive: false).hasMatch(src)
        ? '10Bit'
        : '';
    final dvTag = RegExp(r'\b(?:dv|dolby[\s-]?vision)\b', caseSensitive: false)
            .hasMatch(src)
        ? 'DV'
        : '';
    var hdrTag = '';
    if (RegExp(r'\b(?:hdr10\+|hdr10p)\b', caseSensitive: false).hasMatch(src)) {
      hdrTag = 'HDR10+';
    } else if (RegExp(r'\bhdr10\b', caseSensitive: false).hasMatch(src)) {
      hdrTag = 'HDR10';
    } else if (RegExp(r'\bhdr\b', caseSensitive: false).hasMatch(src)) {
      hdrTag = 'HDR';
    } else if (RegExp(r'\bsdr\b', caseSensitive: false).hasMatch(src)) {
      hdrTag = 'SDR';
    }
    final codec =
        RegExp(r'\b(?:hevc|x265|h\.?265)\b', caseSensitive: false).hasMatch(src)
            ? 'H.265'
            : 'H.264';
    var audio = '';
    for (final entry in audioTable) {
      if (entry.key.hasMatch(src)) {
        audio = entry.value;
        break;
      }
    }
    if (RegExp(r'\batmos\b', caseSensitive: false).hasMatch(src)) {
      audio = audio.isEmpty ? 'Atmos' : '$audio Atmos';
    }

    final title = <String>['4kHdHub', qualityStr, sizeStr]
        .where((part) => part.isNotEmpty)
        .join(bullet);
    final langLine = langParts.isEmpty
        ? ''
        : <String>[qualityStr.toUpperCase(), ...langParts]
            .where((part) => part.isNotEmpty)
            .join(bullet);
    final sourceLine = <String>[
      source,
      if (isRemux) 'REMUX',
      if (isImax) 'IMAX',
      serverLabel,
      _formatBitrate(sizeBytes, minutes),
    ].where((part) => part.isNotEmpty).join(bullet);
    final techLine = <String>[bit10Tag, dvTag, hdrTag, codec, audio]
        .where((part) => part.isNotEmpty)
        .join(bullet);
    return <String, String>{
      'title': title,
      'quality': <String>[langLine, sourceLine, techLine]
          .where((part) => part.isNotEmpty)
          .join('\n'),
    };
  }

  static String _formatBitrate(int bytes, int minutes) {
    if (bytes == 0 || minutes == 0) return '';
    return '${((bytes * 8) / (minutes * 60) / 1000000).toStringAsFixed(1)} Mbps';
  }

  // ---- html and text helpers ----

  Future<Map<String, String>> _fetchPage(String url,
      [Map<String, String>? headers]) async {
    final response = await eHttp(url, headers: headers ?? _headers);
    if (response.isEmpty) {
      return <String, String>{'url': url, 'html': ''};
    }
    final finalUrl = es(response['url']);
    return <String, String>{
      'url': finalUrl.isEmpty ? url : finalUrl,
      'html': eHttpBody(response),
    };
  }

  static String _headerOf(Map<String, dynamic> response, String name) {
    final headers = response['headers'];
    final wanted = name.toLowerCase();
    if (headers is Map) {
      for (final entry in headers.entries) {
        if (es(entry.key).toLowerCase() == wanted) return es(entry.value);
      }
    }
    return '';
  }

  static List<Map<String, String>> _byClass(String html, String name) =>
      _findElements(html, (tag) => _hasClass(tag, name));

  /// Every element whose opening tag passes [test], with its inner html.
  static List<Map<String, String>> _findElements(
      String html, bool Function(String tag) test) {
    final out = <Map<String, String>>[];
    final opener = RegExp(r'''<([a-z][a-z0-9]*)\b(?:"[^"]*"|'[^']*'|[^<>"'])*>''',
        caseSensitive: false);
    for (final match in opener.allMatches(html)) {
      final tag = match.group(0) ?? '';
      if (!test(tag)) continue;
      final name = match.group(1) ?? '';
      final tags =
          RegExp('</?$name\\b[^<>]*>', caseSensitive: false);
      var depth = 1;
      var inner = html.length;
      for (final next in tags.allMatches(html.substring(match.end))) {
        final closing = (next.group(0) ?? '').startsWith('</');
        depth += closing ? -1 : 1;
        if (depth == 0) {
          inner = match.end + next.start;
          break;
        }
      }
      out.add(<String, String>{
        'tag': tag,
        'inner': html.substring(match.end, inner),
      });
    }
    return out;
  }

  static String _getAttr(String tag, String name) {
    final match = RegExp(
            '\\s$name\\s*=\\s*(?:"([^"]*)"|\'([^\']*)\'|([^\\s"\'>]+))',
            caseSensitive: false)
        .firstMatch(tag);
    if (match == null) return '';
    return _decodeEntities(
        match.group(1) ?? match.group(2) ?? match.group(3) ?? '');
  }

  static bool _hasClass(String tag, String name) =>
      ' ${_getAttr(tag, 'class').replaceAll(RegExp(r'\s+'), ' ')} '
          .contains(' $name ');

  static String _textOf(String html) => eDecodeEntities(
          html.replaceAll(RegExp(r'<[^>]*>'), ' '))
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim();

  static String _firstText(String html, String name) {
    final list = _byClass(html, name);
    return list.isEmpty ? '' : _textOf(es(list.first['inner']));
  }

  static List<Map<String, String>> _anchorsOf(String html) {
    final out = <Map<String, String>>[];
    final pattern = RegExp(
        r'''(<a\b(?:"[^"]*"|'[^']*'|[^<>"'])*>)([\s\S]*?)</a>''',
        caseSensitive: false);
    for (final match in pattern.allMatches(html)) {
      final tag = match.group(1) ?? '';
      out.add(<String, String>{
        'href': _getAttr(tag, 'href').trim(),
        'id': _getAttr(tag, 'id'),
        'text': _textOf(match.group(2) ?? ''),
      });
    }
    return out;
  }

  static List<String> _webLinks(String html) {
    final out = <String>[];
    for (final a in _anchorsOf(html)) {
      final href = es(a['href']);
      if (!href.startsWith('http') ||
          href.contains('t.me') ||
          out.contains(href)) {
        continue;
      }
      out.add(href);
    }
    return out;
  }

  static String _decodeEntities(String text) => eDecodeEntities(text);

  static String _originOf(String url) {
    final match = RegExp(r'^(https?://[^/?#]+)', caseSensitive: false)
        .firstMatch(url);
    return match == null ? url : (match.group(1) ?? url);
  }

  static String _toAbsoluteUrl(String url, String base) {
    if (url.isEmpty) return '';
    if (RegExp(r'^https?://', caseSensitive: false).hasMatch(url)) return url;
    if (url.startsWith('//')) return 'https:$url';
    if (url.startsWith('/')) return _originOf(base) + url;
    if (url.startsWith('?')) return '${base.split('?')[0]}$url';
    final clean = base.split('?')[0];
    return '${clean.replaceAll(RegExp(r'[^/]*$'), '')}$url';
  }

  static String _decodeParam(String value) {
    try {
      return Uri.decodeComponent(value);
    } catch (_) {
      return value;
    }
  }

  static dynamic _parseJson(String text) {
    try {
      return jsonDecode(text);
    } catch (_) {
      return null;
    }
  }

  static String _decodeBase64(String input) {
    const chars =
        'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/';
    final clean = input
        .replaceAll(RegExp(r'\s+'), '')
        .replaceAll('-', '+')
        .replaceAll('_', '/')
        .replaceAll(RegExp(r'=+$'), '');
    if (clean.isEmpty ||
        clean.length % 4 == 1 ||
        RegExp(r'[^A-Za-z0-9+/]').hasMatch(clean)) {
      return '';
    }
    var buffer = 0;
    var bits = 0;
    final bytes = <int>[];
    for (var i = 0; i < clean.length; i++) {
      buffer = ((buffer << 6) | chars.indexOf(clean[i])) & 4095;
      bits += 6;
      if (bits >= 8) {
        bits -= 8;
        bytes.add((buffer >> bits) & 255);
      }
    }
    try {
      return utf8.decode(bytes);
    } catch (_) {
      return String.fromCharCodes(bytes);
    }
  }
}
