// MlsBd, ported from the Eclipsia CloudStream source `lyrin.js`.
//
// Searches the site's WordPress REST API for the TMDB title, keeps the posts
// whose title matches, reads the per-section download links out of the post
// body (movies: every section, series: the section covering the episode) and
// routes each link through its host (Gdflix, Gdxfiles, Filepress, Multicloud,
// HubCloud, Pixeldrain, ...) before ranking the results.

import 'dart:convert';

import 'eclipsia_framework.dart';

class LyrinSource extends ESiteSource {
  @override
  String get id => 'lyrin';

  @override
  String get name => 'Lyrin.';

  @override
  String get siteUrl => 'https://mlsbd.co';

  static const String _base = 'https://mlsbd.co';
  static const String _userAgent = 'Mozilla/5.0 (Windows NT 10.0; Win64; x64) '
      'AppleWebKit/537.36 (KHTML, like Gecko) Chrome/120.0.0.0 '
      'Safari/537.36';
  static const String _htmlAccept =
      'text/html,application/xhtml+xml,application/xml;q=0.9,*/*;q=0.8';

  @override
  Future<List<EStream>> streams(EQuery query) => guard(() async {
        final mediaType = _normalizeType(query.mediaType);
        final isTv = mediaType == 'tv';
        if (!RegExp(r'^\d+$').hasMatch(query.tmdbId) ||
            (!isTv && mediaType != 'movie') ||
            (isTv && (query.season <= 0 || query.episode <= 0))) {
          return const <EStream>[];
        }

        final details = await eTmdb('/${isTv ? 'tv' : 'movie'}/${query.tmdbId}');
        final title = es(details['title']).isNotEmpty
            ? es(details['title'])
            : es(details['name']);
        if (title.isEmpty) return const <EStream>[];
        final minutes = _runtimeOf(details, isTv);
        final tmdbYear = _yearOf(details);

        final posts = await _getJson('$_base/wp-json/wp/v2/posts'
            '?search=${Uri.encodeQueryComponent(title)}&per_page=20'
            '&_fields=id,slug,title,link,content,date');
        if (posts is! List) return const <EStream>[];

        final candidates = <Map<String, dynamic>>[];
        for (final raw in posts) {
          final post = eMap(raw);
          candidates.add(<String, dynamic>{
            'raw': _textOf(eMap(post['title'])['rendered']),
            'content': es(eMap(post['content'])['rendered']),
          });
        }

        final links = <Map<String, dynamic>>[];
        final seen = <String>{};
        var kept = 0;
        for (final post in candidates) {
          final raw = es(post['raw']);
          if (raw.isEmpty) continue;
          if (_normalizeTitle(_postBaseName(es(post['content']), raw)) !=
              _normalizeTitle(title)) {
            continue;
          }
          final yearMatch =
              RegExp(r'\(\s*((?:19|20)\d{2})').firstMatch(raw);
          final year = yearMatch == null ? 0 : eInt(yearMatch.group(1));
          if (!isTv &&
              year != 0 &&
              tmdbYear != null &&
              (year - tmdbYear).abs() > 1) {
            continue;
          }
          if (kept >= 4) break;
          kept++;
          for (final link in _collectLinks(
              es(post['content']), raw, query.season, query.episode, isTv)) {
            final href = es(link['href']);
            if (seen.contains(href) ||
                RegExp(r'\b(?:480|360|240)p\b', caseSensitive: false)
                    .hasMatch(es(link['text']))) {
              continue;
            }
            seen.add(href);
            links.add(link);
          }
        }

        final all = await _each(links, (rawLink) async {
          final link = eMap(rawLink);
          final items = await _routeLink(es(link['href']));
          final out = <Map<String, dynamic>>[];
          for (final entry in eList(items)) {
            final item = eMap(entry);
            if (es(item['quality']).isEmpty) item['quality'] = es(link['text']);
            if (es(item['size']).isEmpty) item['size'] = es(link['size']);
            out.add(item);
          }
          return out;
        });
        return _toStreams(all, minutes);
      });

  static String _normalizeType(String mediaType) {
    final type = mediaType.toLowerCase().trim();
    if (type == 'series' || type == 'show' || type == 'other') return 'tv';
    return type;
  }

  static int _runtimeOf(Map<String, dynamic> details, bool isTv) {
    if (isTv) {
      final run = eList(details['episode_run_time']);
      if (run.isNotEmpty && eTruthy(run.first)) return eInt(run.first);
      final last = eMap(details['last_episode_to_air']);
      if (eTruthy(last['runtime'])) return eInt(last['runtime']);
      return 0;
    }
    return eInt(details['runtime']);
  }

  static int? _yearOf(Map<String, dynamic> details) {
    final date = es(details['release_date']).isNotEmpty
        ? es(details['release_date'])
        : es(details['first_air_date']);
    final year = eInt(eSubstr(date, 0, 4));
    return year == 0 ? null : year;
  }

  // ---- network ----

  Future<Map<String, dynamic>?> _req(String url,
      {String? method, Map<String, String>? headers, Object? json}) async {
    final merged = <String, String>{'User-Agent': _userAgent, ...?headers};
    var body = '';
    if (json != null) {
      body = jsonEncode(json);
      merged['Content-Type'] = 'application/json';
    }
    final response = await eHttp(
      url,
      method: method ?? (json != null ? 'POST' : 'GET'),
      headers: merged,
      body: body,
    );
    if (response.isEmpty) return null;
    return response;
  }

  Future<String?> _getHtml(String url, [String? referer]) async {
    final response = await _req(url, headers: <String, String>{
      'Accept': _htmlAccept,
      'Referer': referer ?? '${_baseOf(url)}/',
    });
    if (response == null) return null;
    final status = eInt(response['status']);
    return status >= 200 && status < 300 ? eHttpBody(response) : null;
  }

  Future<dynamic> _getJson(String url,
      [Map<String, String>? headers, Object? payload]) async {
    final response = await _req(url, headers: headers, json: payload);
    if (response == null) return null;
    if (payload == null) {
      final status = eInt(response['status']);
      if (status < 200 || status >= 300) return null;
    }
    try {
      return jsonDecode(eHttpBody(response));
    } catch (_) {
      return null;
    }
  }

  Future<String> _finalUrl(String url, [String? referer]) async {
    final response = await _req(url, method: 'HEAD', headers: <String, String>{
      'Referer': referer ?? '${_baseOf(url)}/',
    });
    if (response == null) return url;
    final resolved = es(response['url']);
    return resolved.isEmpty ? url : resolved;
  }

  /// The sandbox has no timers, so retry loops run back to back.
  static Future<void> _sleep(int ms) async {}

  static Map<String, String> _fpHeaders(String base, String id) =>
      <String, String>{
        'Accept': 'application/json, text/plain, */*',
        'Origin': base,
        'Referer': '$base/file/$id',
      };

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

  // ---- text helpers ----

  static String _baseOf(String url) {
    final match = RegExp(r'^(https?://[^/\s?#]+)', caseSensitive: false)
        .firstMatch(url);
    return match == null ? '' : (match.group(1) ?? '');
  }

  static String _absolute(String link, String base) {
    if (RegExp(r'^https?://', caseSensitive: false).hasMatch(link)) return link;
    if (link.startsWith('//')) return 'https:$link';
    return '$base${link.startsWith('/') ? '' : '/'}$link';
  }

  static String _textOf(Object? html) {
    var text = es(html).replaceAll(RegExp(r'<[^>]+>'), ' ');
    text = text.replaceAllMapped(
        RegExp(r'&#(\d+);'), (m) => String.fromCharCode(eInt(m.group(1))));
    text = text.replaceAllMapped(
        RegExp(r'&#x([0-9a-f]+);', caseSensitive: false),
        (m) => String.fromCharCode(
            int.tryParse(m.group(1) ?? '', radix: 16) ?? 0));
    text = text
        .replaceAll('&quot;', '"')
        .replaceAll('&lt;', '<')
        .replaceAll('&gt;', '>')
        .replaceAll('&nbsp;', ' ')
        .replaceAll('&amp;', '&');
    return text.replaceAll(RegExp(r'\s+'), ' ').trim();
  }

  static String _attr(String tag, String name) {
    final match = RegExp('\\s$name="([^"]*)"').firstMatch(tag);
    return match == null
        ? ''
        : (match.group(1) ?? '').replaceAll('&amp;', '&');
  }

  static List<Map<String, String>> _anchors(String html) {
    final out = <Map<String, String>>[];
    final pattern = RegExp(r'<a\b([^>]*)>([\s\S]*?)</a>', caseSensitive: false);
    for (final match in pattern.allMatches(html)) {
      final tag = '<a${match.group(1) ?? ''}>';
      out.add(<String, String>{
        'tag': tag,
        'href': _attr(tag, 'href').trim(),
        'text': _textOf(match.group(2)),
        'inner': match.group(2) ?? '',
      });
    }
    return out;
  }

  static bool _hasClass(String tag, String name) =>
      RegExp('\\b$name\\b').hasMatch(_attr(tag, 'class'));

  static String _normalizeTitle(Object? value) =>
      es(value).toLowerCase().replaceAll(RegExp(r'[^a-z0-9]+'), ' ').trim();

  static String? _qualityFrom(Object? text) {
    final value = es(text).toLowerCase();
    if (RegExp('2160|4k').hasMatch(value)) return '2160p';
    if (value.contains('1080')) return '1080p';
    if (value.contains('720')) return '720p';
    return null;
  }

  static String _b64(String text) {
    const alphabet =
        'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/';
    final out = <int>[];
    var buffer = 0;
    var bits = 0;
    for (var i = 0; i < text.length; i++) {
      final index = alphabet.indexOf(text[i]);
      if (index == -1) continue;
      buffer = (buffer << 6) | index;
      bits += 6;
      if (bits >= 8) {
        bits -= 8;
        out.add((buffer >> bits) & 255);
        buffer &= (1 << bits) - 1;
      }
    }
    return String.fromCharCodes(out);
  }

  static String _pixeldrainApi(String link) {
    final tail = link
        .split('?')[0]
        .replaceAll(RegExp(r'/+$'), '')
        .split('/')
        .last;
    return '${_baseOf(link)}/api/file/$tail?download';
  }

  Map<String, dynamic> Function(String) _maker(
      String server, Object? fileName,
      [Object? size, Map<String, String>? headers]) {
    return (String url) => <String, dynamic>{
          'url': url,
          'server': server,
          'fileName': _textOf(fileName),
          'size': size,
          'headers': headers,
        };
  }

  static Map<String, String> _hdr(Object? extra) {
    final headers = <String, String>{'User-Agent': _userAgent};
    if (extra is Map) {
      for (final entry in extra.entries) {
        headers[es(entry.key)] = es(entry.value);
      }
    }
    return headers;
  }

  /// Runs [fn] over [list] like the JS `runAll`, then flattens the truthy
  /// results one level (the source's `each`).
  Future<List<dynamic>> _each(
      List<dynamic> list, Future<dynamic> Function(dynamic item) fn) async {
    final results = await eRunAll<dynamic>(list, fn);
    final out = <dynamic>[];
    for (final result in results) {
      if (!eTruthy(result)) continue;
      for (final item in eList(result)) {
        if (eTruthy(item)) out.add(item);
      }
    }
    return out;
  }

  /// Runs a list of thunks like the JS `each(jobs, job => job())`.
  Future<List<dynamic>> _runJobs(List<Future<dynamic> Function()> jobs) async {
    final out = <dynamic>[];
    for (final job in jobs) {
      try {
        for (final item in eList(await job())) {
          if (eTruthy(item)) out.add(item);
        }
      } catch (_) {
        // A failing job contributes nothing.
      }
    }
    return out;
  }

  // ---- host extractors ----

  Future<dynamic> _extractGdflix(String url, String html) async {
    final base = _baseOf(url);
    final nameMatch = RegExp(r'list-group-item[^>]*>\s*Name\s*:\s*([^<]+)',
            caseSensitive: false)
        .firstMatch(html);
    final sizeMatch = RegExp(r'list-group-item[^>]*>\s*Size\s*:\s*([^<]+)',
            caseSensitive: false)
        .firstMatch(html);
    final name = nameMatch?.group(1);
    final size = sizeMatch?.group(1);
    final mk = _maker('Gdflix', name, size, <String, String>{'Referer': base});
    final mkCfb =
        _maker('GdFlix [CFB]', name, size, <String, String>{'Referer': base});
    final jobs = <Future<dynamic> Function()>[];
    for (final a in _anchors(html)) {
      final href = es(a['href']);
      final text = es(a['text']);
      if (href.isEmpty ||
          text.isEmpty ||
          RegExp('Instant DL', caseSensitive: false).hasMatch(text)) {
        continue;
      }
      final abs = _absolute(href, base);
      if (RegExp('DIRECT SERVER', caseSensitive: false).hasMatch(text)) {
        jobs.add(() async => mk(abs));
      } else if (RegExp('CLOUD DOWNLOAD', caseSensitive: false)
          .hasMatch(text)) {
        jobs.add(() async => mk(await _finalUrl(abs)));
      } else if (RegExp('FAST CLOUD|ZIPDISK', caseSensitive: false)
              .hasMatch(text) ||
          RegExp('/cflare/', caseSensitive: false).hasMatch(abs)) {
        jobs.add(() async {
          final page = await _getHtml(abs);
          if (page == null) return <dynamic>[];
          var found = _anchors(page)
              .where((b) => _hasClass(es(b['tag']), 'btn-success'))
              .toList();
          if (found.isEmpty && page.contains('card-body')) {
            found = _anchors(eSlice(page, page.indexOf('card-body')));
          }
          return <dynamic>[
            for (final b in found)
              if (RegExp(r'^https?://', caseSensitive: false)
                  .hasMatch(_cleanZipLink(es(b['href']))))
                mk(_cleanZipLink(es(b['href'])))
          ];
        });
      } else if (RegExp('FSL', caseSensitive: false).hasMatch(text)) {
        jobs.add(() async => mk(abs));
      } else if (RegExp('pixeldra', caseSensitive: false).hasMatch(href)) {
        jobs.add(() async => mk(_pixeldrainApi(href)));
      }
    }
    if (url.contains('/file/')) {
      for (final type in <String>['1', '2']) {
        jobs.add(() async {
          final page =
              await _getHtml('${url.replaceFirst('/file/', '/wfile/')}?type=$type');
          final links = page == null
              ? <Map<String, String>>[]
              : _anchors(page)
                  .where((b) =>
                      es(b['href']).isNotEmpty &&
                      _hasClass(es(b['tag']), 'btn-success'))
                  .toList();
          return await _each(links, (rawButton) async {
            final button = eMap(rawButton);
            return mkCfb(
                await _finalUrl(_absolute(es(button['href']), base)));
          });
        });
      }
    }
    return await _runJobs(jobs);
  }

  static String _cleanZipLink(String href) =>
      href.replaceAll(RegExp(r'\.zip(?=\?|$)', caseSensitive: false), '')
          .replaceAll(' ', '%20');

  Future<dynamic> _extractGdx(String url, String html) async {
    final base = _baseOf(url);
    final idMatch = RegExp(r'/file/([A-Za-z0-9]+)/').firstMatch(url);
    final id = idMatch?.group(1) ??
        url.split('?')[0].replaceAll(RegExp(r'/+$'), '').split('/').last;
    final titleMatch = RegExp(r'<title[^>]*>([\s\S]*?)</title>',
            caseSensitive: false)
        .firstMatch(html);
    final mk = _maker('Gdxfiles',
        titleMatch != null ? _textOf(titleMatch.group(1)).split(' |')[0] : id);
    final hrefs = _anchors(html).map((a) => es(a['href'])).toList();

    String? route(String part) {
      for (final href in hrefs) {
        if (href.contains(part)) return _absolute(href, base);
      }
      return null;
    }

    final r2 = route('/file/r2/$id?hash=');
    final watch = route('/file/$id/watch?hash=');
    final pixeldrain = route('/file/pixeldrain/$id?hash=');
    final jobs = <Future<dynamic> Function()>[];
    if (r2 != null) {
      jobs.add(() async {
        final page = await _getHtml(r2);
        final hash = page == null
            ? null
            : RegExp(r'download\?hash=([a-f0-9]{32})').firstMatch(page);
        if (hash == null) return <dynamic>[];
        final download = '$base/file/r2/$id/download?hash=${hash.group(1)}';
        final resolved = await _finalUrl(download);
        return resolved != download ? mk(resolved) : false;
      });
    }
    if (watch != null) {
      jobs.add(() async {
        final page = await _getHtml(watch);
        final clean = es(page)
            .replaceAll('\\/', '/')
            .replaceAll(RegExp(r'\u0026'), '&')
            .replaceAll('&amp;', '&');
        var link = '';
        final srcMatch = RegExp(
                r'''(?:const|var|let)?\s*SRC\s*=\s*["']([^"']+)["']''')
            .firstMatch(clean);
        if (srcMatch != null) {
          link = srcMatch.group(1) ?? srcMatch.group(0) ?? '';
        } else {
          final r2Match = RegExp(
                  r'''https://[a-z0-9]+\.r2\.cloudflarestorage\.com/[^"'\\\s]+''',
                  caseSensitive: false)
              .firstMatch(clean);
          if (r2Match != null) link = r2Match.group(0) ?? '';
        }
        return RegExp(r'^https?://').hasMatch(link) ? mk(link) : false;
      });
    }
    if (pixeldrain != null) {
      jobs.add(() async {
        final hostMatch =
            RegExp(r"/file/pixeldrain/([^/?#']+)").firstMatch(pixeldrain);
        final host = hostMatch?.group(1) ?? id;

        Future<dynamic> poll(int n) async {
          final body = await _getJson('$base/file/pixeldrain/$host/status');
          final status = eMap(body)['status'];
          if (body != null && status == 'completed') {
            final dl = es(eMap(body)['download_url']);
            if (!RegExp(r'^https?://').hasMatch(dl)) return false;
            final tail = dl.replaceAll(RegExp(r'/+$'), '').split('/').last;
            return mk('${_baseOf(dl)}/api/filesystem/$tail');
          }
          if (body != null && status == 'processing' && n < 2) {
            await _sleep(5000);
            return await poll(n + 1);
          }
          return <dynamic>[];
        }

        return await poll(0);
      });
    }
    return await _runJobs(jobs);
  }

  Future<dynamic> _extractFilepress(
      String url, String id, Map<String, dynamic> details) async {
    final base = _baseOf(url);
    final headers = _fpHeaders(base, id);
    final data = eMap(details['data']);
    final name = es(data['name']).isNotEmpty ? es(data['name']) : es(data['fileName']);

    Map<String, dynamic> requestBody(String value) => <String, dynamic>{
          'id': value,
          'method': 'gpixelFastDownload',
          'captchaValue': '',
        };

    Future<Map<String, dynamic>?> stage1(int n) async {
      if (n >= 3) return null;
      final init = await _getJson('$base/api/file/downlaod/', headers, requestBody(id));
      final value =
          init != null && eMap(init)['status'] == true ? eMap(init)['data'] : null;
      if (value is String) {
        if (RegExp(r'^https?://', caseSensitive: false).hasMatch(value)) {
          return <String, dynamic>{'direct': value};
        }
        if (RegExp(r'^[0-9a-f]{24}$').hasMatch(value)) {
          return <String, dynamic>{'job': value};
        }
        return null;
      }
      await _sleep(4000);
      return await stage1(n + 1);
    }

    Future<dynamic> stage2(String job, int n) async {
      if (n >= 5) return <dynamic>[];
      final res = await _getJson('$base/api/file/downlaod2/', headers, requestBody(job));
      final link =
          res != null && eMap(res)['status'] == true ? eMap(res)['data'] : null;
      if (RegExp(r'^https?://', caseSensitive: false).hasMatch(es(link))) {
        return _maker('Filepress', name)(es(link));
      }
      await _sleep(5000);
      return await stage2(job, n + 1);
    }

    final jobs = <Future<dynamic> Function()>[
      () async {
        final res = await _getJson('$base/file/video/$id/', headers);
        if (res == null || eMap(res)['status'] != true) return <dynamic>[];
        final info = eMap(eMap(res)['data']);
        final mk = _maker('Filepress',
            es(info['name']).isNotEmpty ? es(info['name']) : name);
        final sources = eList(info['thirdPartyDetails']).take(3).toList();
        return await _each(
            [for (var i = 0; i < sources.length; i++) i], (rawIndex) async {
          final i = eInt(rawIndex);
          final source = eMap(sources[i]);
          final code = es(source['filecode']).isNotEmpty
              ? es(source['filecode'])
              : es(source['fileCode']);
          if ((source['type'] == 'FASTCDN' || source['type'] == 'RCLOUD') &&
              RegExp(r'^https?://', caseSensitive: false).hasMatch(code)) {
            return mk(code);
          }
          final r = await _getJson('$base/file/video/$i/$id', headers);
          final link = r != null && eMap(r)['status'] == true
              ? es(eMap(eMap(r)['data'])['url'])
              : '';
          return RegExp(r'^https?://').hasMatch(link) ? mk(link) : false;
        });
      },
      () async {
        final r = await stage1(0);
        if (r == null) return <dynamic>[];
        if (r['direct'] != null) {
          return _maker('Filepress', name)(es(r['direct']));
        }
        return await stage2(es(r['job']), 0);
      },
    ];
    return await _runJobs(jobs);
  }

  Future<dynamic> _extractMulticloud(String url, String html) async {
    final streamSrc = RegExp(r'''streamSrc\s*=\s*["']([^"']+)["']''');
    final titleMatch = RegExp(r'<title[^>]*>([\s\S]*?)</title>',
            caseSensitive: false)
        .firstMatch(html);
    final iconMatch = RegExp(
            r'''class="[^"]*\bfile-icon-name\b[^"]*"[^>]*\stitle="([^"]*)"''',
            caseSensitive: false)
        .firstMatch(html);
    final icon = (iconMatch?.group(1) ?? '').trim();
    final mk = _maker(
        'Multicloud',
        icon.isNotEmpty
            ? icon
            : titleMatch != null
                ? _textOf(titleMatch.group(1)).split(' -')[0].trim()
                : '');
    if (url.contains('/watch/')) {
      final direct = streamSrc.firstMatch(html);
      return direct == null ? <dynamic>[] : <dynamic>[mk(direct.group(1) ?? '')];
    }
    final jobs = <Future<dynamic> Function()>[];
    for (final a in _anchors(html)) {
      if (!_hasClass(es(a['tag']), 'premium-btn') || es(a['href']).isEmpty) {
        continue;
      }
      final wrapper = RegExp(r'btn-text-wrapper[^>]*>([\s\S]*?)</[a-z0-9]+>',
              caseSensitive: false)
          .firstMatch(es(a['inner']));
      final text = wrapper != null ? _textOf(wrapper.group(1)) : es(a['text']);
      final link = _absolute(es(a['href']), _baseOf(url));

      bool hit(RegExp re, String fragment) =>
          re.hasMatch(text) || link.contains(fragment);

      if (RegExp('GDFlix', caseSensitive: false).hasMatch(text)) continue;
      if (hit(RegExp('Watch Online', caseSensitive: false), '/watch/')) {
        jobs.add(() async {
          final page = await _getHtml(link);
          final m = page == null ? null : streamSrc.firstMatch(page);
          return m == null ? false : mk(m.group(1) ?? '');
        });
      } else if (hit(RegExp('Instant', caseSensitive: false), 'reqinstant.')) {
        jobs.add(() async {
          final json =
              await _getJson('$link${link.contains('?') ? '&' : '?'}api=1');
          final next = json != null &&
                  eMap(json)['success'] == true &&
                  RegExp(r'^https?://').hasMatch(es(eMap(json)['finalUrl']))
              ? es(eMap(json)['finalUrl'])
              : null;
          if (next == null) return false;
          final page = await _getHtml(next);
          final m = page == null
              ? null
              : RegExp(
                      r'''href=["'](https://[a-z0-9.-]*googleusercontent\.com/[^"']+)["']''',
                      caseSensitive: false)
                  .firstMatch(page);
          return m == null
              ? false
              : mk((m.group(1) ?? '').replaceAll('&amp;', '&'));
        });
      } else if (hit(RegExp('Turbo', caseSensitive: false), 'multidownload.')) {
        jobs.add(() async => mk(link));
      } else if (hit(RegExp('GDbazar', caseSensitive: false), 'gdbazar.')) {
        jobs.add(() async {
          final gbase = _baseOf(link);
          final code = link
              .split('?')[0]
              .replaceAll(RegExp(r'/+$'), '')
              .split('/')
              .last;
          final video = '$gbase/video/$code';

          Future<dynamic> ready(int n) async {
            final res = await _req(video, method: 'HEAD');
            final type = res == null ? '' : _headerOf(res, 'content-type');
            if (res != null &&
                (type.startsWith('video/') || type.contains('matroska'))) {
              return mk(video);
            }
            if (n >= 3) return <dynamic>[];
            await _sleep(8000);
            return await ready(n + 1);
          }

          await _getHtml('$gbase/file/$code');
          return await ready(0);
        });
      } else if (hit(RegExp('Pixeldrain', caseSensitive: false), 'pixeldra.')) {
        jobs.add(() async {
          final resolved = await _finalUrl(link);
          return RegExp('pixeldrain', caseSensitive: false).hasMatch(resolved)
              ? mk(_pixeldrainApi(resolved))
              : false;
        });
      } else if (hit(RegExp('FilePress', caseSensitive: false), 'filebee.') ||
          link.contains('filepress.')) {
        jobs.add(() async {
          final resolved = await _finalUrl(link);
          return await _routeLink(resolved.isEmpty ? link : resolved);
        });
      }
    }
    return await _runJobs(jobs);
  }

  Future<dynamic> _extractHubcloud(String url, String html) async {
    final base = _baseOf(url);
    var link = '';
    if (RegExp('/video/', caseSensitive: false).hasMatch(url)) {
      final m = RegExp(
              r'''class="[^"]*\bvd\b[^"]*"[\s\S]*?<center>\s*<a\b[^>]*\shref="([^"]*)"''',
              caseSensitive: false)
          .firstMatch(html);
      link = (m?.group(1) ?? '').replaceAll('&amp;', '&');
    } else if (RegExp('vcloud', caseSensitive: false).hasMatch(url)) {
      final twice = RegExp(
              r'''var\s+url\s*=\s*atob\s*\(\s*atob\s*\(\s*['"]([^'"]+)['"]\s*\)\s*\)''')
          .firstMatch(html);
      link = twice == null ? '' : _b64(_b64(twice.group(1) ?? ''));
    } else {
      final m = RegExp(r"var url = '([^']*)'").firstMatch(html);
      link = m?.group(1) ?? '';
    }
    if (link.isEmpty) return <dynamic>[];
    if (!link.startsWith('https://')) link = '$base$link';
    final page = await _getHtml(link, url);
    if (page == null) return <dynamic>[];
    final headerMatch =
        RegExp(r'card-header[^>]*>([\s\S]*?)</div>').firstMatch(page);
    final mk = _maker('HubCloud', headerMatch?.group(1) ?? '', '',
        <String, String>{'Referer': base});
    final jobs = <Future<dynamic> Function()>[];
    for (final a in _anchors(page)) {
      if (!_hasClass(es(a['tag']), 'btn') || es(a['href']).isEmpty) continue;
      final target = es(a['href']);
      final text = es(a['text']);
      if (RegExp('FSL Server|FSLv2|Mega Server|Download File').hasMatch(text)) {
        jobs.add(() async => mk(target));
      } else if (RegExp('BuzzServer').hasMatch(text)) {
        jobs.add(() async {
          final res = await _req('$target/download',
              headers: <String, String>{'Referer': target});
          final redirect = res == null ? '' : _headerOf(res, 'hx-redirect');
          return redirect.isEmpty ? false : mk('${_baseOf(target)}$redirect');
        });
      } else if (RegExp('pixeldra', caseSensitive: false).hasMatch(target)) {
        jobs.add(() async => mk(RegExp('download', caseSensitive: false)
                .hasMatch(target)
            ? target
            : _pixeldrainApi(target)));
      } else if (RegExp('Server : 10Gbps').hasMatch(text)) {
        jobs.add(() async {
          var resolved = await _finalUrl(target, base);
          if (resolved.isEmpty) resolved = target;
          return mk(resolved.contains('link=')
              ? resolved.substring(resolved.indexOf('link=') + 5)
              : resolved);
        });
      }
    }
    return await _runJobs(jobs);
  }

  Future<dynamic> _resolveHub(String link) async {
    final html = await _getHtml(link);
    if (html == null) return <dynamic>[];
    final seen = <String>{};
    final targets = <String>[];
    for (final a in _anchors(html)) {
      final href = es(a['href']);
      final host = _baseOf(href);
      if (host.isEmpty ||
          seen.contains(href) ||
          host == _baseOf(link) ||
          host == _base) {
        continue;
      }
      if (RegExp('t\\.me|telegram|facebook|twitter|instagram|youtube|whatsapp|imdb',
              caseSensitive: false)
          .hasMatch(host)) {
        continue;
      }
      seen.add(href);
      targets.add(href);
    }
    return await _each(targets, (target) => _routeLink(es(target)));
  }

  Future<dynamic> _routeLink(String link) async {
    if (RegExp('pixeldra', caseSensitive: false).hasMatch(link)) {
      return <String, dynamic>{
        'url': _pixeldrainApi(link),
        'server': 'Pixeldrain',
      };
    }
    final clean = link.split('?')[0].split('#')[0];
    if (RegExp(r'\.(?:mkv|mp4|webm|ts)$', caseSensitive: false)
        .hasMatch(clean)) {
      return <String, dynamic>{'url': link, 'server': 'Direct'};
    }
    if (RegExp('savelinks', caseSensitive: false).hasMatch(link)) {
      return await _resolveHub(link);
    }
    final html = await _getHtml(link);
    if (html == null) return <dynamic>[];
    if (RegExp(r'list-group-item[^>]*>\s*Name\b', caseSensitive: false)
        .hasMatch(html)) {
      return await _extractGdflix(link, html);
    }
    if (RegExp(r'''href="[^"]*hash=''', caseSensitive: false).hasMatch(html)) {
      return await _extractGdx(link, html);
    }
    if (RegExp('premium-btn').hasMatch(html)) {
      return await _extractMulticloud(link, html);
    }
    if (RegExp('hubcloud|vcloud', caseSensitive: false).hasMatch(_baseOf(link)) ||
        (RegExp('/video/', caseSensitive: false).hasMatch(link) &&
            RegExp(r'''class="[^"]*\bvd\b''').hasMatch(html))) {
      return await _extractHubcloud(link, html);
    }
    final id = RegExp(r'([0-9a-fA-F]{24})').firstMatch(link);
    if (id == null) return <dynamic>[];
    final json = await _getJson('${_baseOf(link)}/api/file/get/${id.group(1)}',
        _fpHeaders(_baseOf(link), id.group(1) ?? ''));
    return json is Map && eMap(json).containsKey('status')
        ? await _extractFilepress(link, id.group(1) ?? '', eMap(json))
        : <dynamic>[];
  }

  // ---- post page ----

  static String _postBaseName(String content, String raw) {
    final h2 = RegExp(r'''<h2[^>]*class="[^"]*\bname\b[^"]*"[^>]*>([\s\S]*?)</h2>''',
            caseSensitive: false)
        .firstMatch(content);
    var name = h2 == null ? '' : _textOf(h2.group(1));
    if (name.isEmpty) {
      name = raw.replaceAll(
          RegExp(r'\s*[-\u2013]?\s*Download\s*&?\s*Watch\s*Online.*$',
              caseSensitive: false),
          '');
      final cut = RegExp(
              r' \u2013 | WEB-DL| WEB-Rip| BluRay| HDRip| HDTV| Dual Audio',
              caseSensitive: false)
          .firstMatch(name);
      if (cut != null && cut.start > 0) name = name.substring(0, cut.start);
    }
    return name
        .replaceAll(
            RegExp(r'\[[^\]]*\]|\(\s*\d{4}(?:\s*-\s*\d{4})?\s*\)'), ' ')
        .replaceAll(
            RegExp(
                r'\bS\d{1,2}\s*E\d{1,4}(?:-\d{1,4})?\b|\bS\d{1,2}\b|Season[- ]?\d+|Epi[- ]?\d+(?:-\d+)?|Part[- ]?\d+',
                caseSensitive: false),
            ' ');
  }

  static List<Map<String, dynamic>> _collectLinks(String content, String raw,
      int seasonNumber, int episodeNumber, bool isTv) {
    final heads = <Map<String, dynamic>>[];
    final pattern = RegExp(
        r'''<([a-z0-9]+)\b[^>]*class="[^"]*\bpost-section-title\b[^"]*"[^>]*>([\s\S]*?)</\1>''',
        caseSensitive: false);
    for (final match in pattern.allMatches(content)) {
      heads.add(<String, dynamic>{
        'header': _textOf(match.group(2)),
        'start': match.start,
        'end': match.end,
      });
    }
    final sections = <Map<String, dynamic>>[];
    for (var i = 0; i < heads.length; i++) {
      final head = heads[i];
      final segment = eSlice(
          content,
          eInt(head['end']),
          i + 1 < heads.length ? eInt(heads[i + 1]['start']) : content.length);
      final links = <Map<String, dynamic>>[];
      for (final a in _anchors(segment)) {
        final href = es(a['href']);
        if (!RegExp(r'^https?://', caseSensitive: false).hasMatch(href)) {
          continue;
        }
        final text = es(a['text']);
        final size =
            RegExp(r'[\d.]+\s*(?:gb|mb)', caseSensitive: false).firstMatch(text);
        links.add(<String, dynamic>{
          'href': href,
          'text': text,
          'size': size?.group(0) ?? '',
        });
      }
      sections.add(<String, dynamic>{
        'header': es(head['header']),
        'links': links,
      });
    }
    final isSeries = sections.any((s) =>
        RegExp(r'(?:Epi|Part)[- ]?\d+', caseSensitive: false)
            .hasMatch(es(s['header'])));
    if (!isTv) {
      if (isSeries) return <Map<String, dynamic>>[];
      return <Map<String, dynamic>>[
        for (final section in sections) ...eMapList(section['links'])
      ];
    }
    final seasonMatch = RegExp(r'Season[- ]?(\d+)', caseSensitive: false)
            .firstMatch(raw) ??
        RegExp(r'\bS(\d{1,2})\s*E', caseSensitive: false).firstMatch(raw) ??
        RegExp(r'\bS(\d{1,2})\b', caseSensitive: false).firstMatch(raw);
    final headerSeason = seasonMatch == null ? 1 : eInt(seasonMatch.group(1));
    if (!isSeries || headerSeason != seasonNumber) {
      return <Map<String, dynamic>>[];
    }
    final out = <Map<String, dynamic>>[];
    for (final section in sections) {
      final header = es(section['header']);
      final ep =
          RegExp(r'Epi[- ]?(\d+)(?:-(\d+))?', caseSensitive: false).firstMatch(header);
      final part = RegExp(r'Part[- ]?(\d+)', caseSensitive: false).firstMatch(header);
      final included = ep != null
          ? episodeNumber >= eInt(ep.group(1)) &&
              episodeNumber <= eInt(ep.group(2) ?? ep.group(1))
          : part != null && eInt(part.group(1)) == episodeNumber;
      if (included) out.addAll(eMapList(section['links']));
    }
    return out;
  }

  // ---- result building ----

  List<EStream> _toStreams(List<dynamic> sources, int minutes) {
    final seen = <String>{};
    const rank = <String, int>{'2160p': 3, '1080p': 2, '720p': 1};
    final kept = <Map<String, dynamic>>[];
    for (final raw in sources) {
      final source = eMap(raw);
      final url = es(source['url']);
      if (url.isEmpty || seen.contains(url)) continue;
      final quality =
          _qualityFrom(source['fileName']) ?? _qualityFrom(source['quality']);
      if (quality == null) continue;
      seen.add(url);
      final sizeText = RegExp(r'[\d.]+\s*(?:gb|mb|kb)', caseSensitive: false)
              .firstMatch(es(source['size']))?.group(0) ??
          '';
      final unit = (RegExp('[a-z]+', caseSensitive: false)
                  .firstMatch(sizeText)
                  ?.group(0) ??
              '')
          .toLowerCase();
      const factors = <String, int>{'gb': 1073741824, 'mb': 1048576, 'kb': 1024};
      final bytes = (eDouble(RegExp(r'[\d.]+').firstMatch(sizeText)?.group(0)) *
              (factors[unit] ?? 0))
          .round();
      kept.add(<String, dynamic>{
        'index': kept.length,
        'source': source,
        'quality': quality,
        'bytes': bytes,
        'meta': _enrichMetadata(
          '${es(source['fileName'])} $quality'.toLowerCase(),
          quality,
          es(source['server']),
          sizeText,
          bytes,
          minutes,
        ),
      });
    }
    kept.sort((a, b) {
      final byQuality = (rank[b['quality']] ?? 0) - (rank[a['quality']] ?? 0);
      if (byQuality != 0) return byQuality;
      final byBytes = eInt(b['bytes']) - eInt(a['bytes']);
      return byBytes != 0 ? byBytes : eInt(a['index']) - eInt(b['index']);
    });
    return <EStream>[
      for (final entry in kept)
        EStream(
          url: es(eMap(entry['source'])['url']),
          label: es(eMap(entry['meta'])['title']),
          quality: es(eMap(entry['meta'])['quality']),
          headers: _hdr(eMap(entry['source'])['headers']),
        )
    ];
  }

  static Map<String, String> _enrichMetadata(String src, String quality,
      String server, String size, int bytes, int minutes) {
    const dot = ' \u2022 ';
    final ddp = r'ddp.?5[.\s]?1';
    const seven = r'7[.\s]?1';
    RegExp pair(String x, String y) =>
        RegExp('$x.*$y|$y.*$x', caseSensitive: false);
    final audioTable = <MapEntry<RegExp, String>>[
      MapEntry(pair(ddp, 'truehd.*$seven'), 'DDP 5.1 + TrueHD 7.1'),
      MapEntry(pair(ddp, 'ddp.?$seven'), 'DDP 5.1 + DDP 7.1'),
      MapEntry(pair(ddp, 'aac.?$seven'), 'DDP 5.1 + AAC 7.1'),
      MapEntry(RegExp(ddp, caseSensitive: false), 'DDP 5.1'),
      MapEntry(RegExp('truehd', caseSensitive: false), 'TrueHD 7.1'),
      MapEntry(pair('aac', seven), 'AAC 7.1'),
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
    final languages = <String>[
      for (final entry in languageTable)
        if (entry.key.hasMatch(src)) entry.value
    ];
    final remux = RegExp(r'\bremux\b', caseSensitive: false).hasMatch(src);
    final source = remux ||
            RegExp(r'\bblu[-\s]?ray\b', caseSensitive: false).hasMatch(src)
        ? 'Blu-ray'
        : RegExp(r'\b(?:webrip|hdrip)\b', caseSensitive: false).hasMatch(src)
            ? 'WEB-Rip'
            : 'WEB-DL';
    var hdr = '';
    if (RegExp(r'\b(?:hdr10\+|hdr10p)\b', caseSensitive: false).hasMatch(src)) {
      hdr = 'HDR10+';
    } else if (RegExp(r'\bhdr10\b', caseSensitive: false).hasMatch(src)) {
      hdr = 'HDR10';
    } else if (RegExp(r'\bhdr\b', caseSensitive: false).hasMatch(src)) {
      hdr = 'HDR';
    } else if (RegExp(r'\bsdr\b', caseSensitive: false).hasMatch(src)) {
      hdr = 'SDR';
    }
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
    final bitrate = bytes != 0 && minutes != 0
        ? '${((bytes * 8) / (minutes * 60) / 1000000).toStringAsFixed(1)} Mbps'
        : '';
    final qualityLine = languages.isEmpty
        ? ''
        : <String>[quality.toUpperCase(), ...languages].join(dot);
    final sourceLine = <String>[
      source,
      if (remux) 'REMUX',
      if (RegExp(r'\bimax\b', caseSensitive: false).hasMatch(src)) 'IMAX',
      server,
      bitrate,
    ].where((part) => part.isNotEmpty).join(dot);
    final techLine = <String>[
      RegExp(r'\b10[\s-]?bit\b', caseSensitive: false).hasMatch(src)
          ? '10Bit'
          : '',
      RegExp(r'\b(?:dv|dolby[\s-]?vision)\b', caseSensitive: false)
              .hasMatch(src)
          ? 'DV'
          : '',
      hdr,
      RegExp(r'\b(?:hevc|x265|h\.?265)\b', caseSensitive: false).hasMatch(src)
          ? 'H.265'
          : 'H.264',
      audio,
      size,
    ].where((part) => part.isNotEmpty).join(dot);
    return <String, String>{
      'title': <String>['MlsBd', quality, size]
          .where((part) => part.isNotEmpty)
          .join(dot),
      'quality': <String>[qualityLine, sourceLine, techLine]
          .where((part) => part.isNotEmpty)
          .join('\n'),
    };
  }
}
