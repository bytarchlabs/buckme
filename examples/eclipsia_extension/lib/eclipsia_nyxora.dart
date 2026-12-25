// Fojik, ported from the Eclipsia CloudStream source `nyxora.js`.
//
// Movies only: TMDB gives the title and year, the site search finds the movie
// page, its download forms are posted one by one, and the destination pages
// are unwrapped through form posts / API tokens until a playable file url is
// reached.

import 'dart:convert';
import 'dart:math' as math;

import 'eclipsia_framework.dart';

class NyxoraSource extends ESiteSource {
  @override
  String get id => 'nyxora';

  @override
  String get name => 'Nyxora.';

  @override
  String get siteUrl => 'https://fojik.site';

  @override
  Future<List<EStream>> streams(EQuery query) =>
      guard(() => _NyxoraRun(query).run());
}

const String _provider = 'Fojik';
const String _baseUrl = 'https://fojik.site';
const String _tmdbApi = 'https://api.themoviedb.org/3';
const String _tmdbKey = '307b7b8ef035c6aa336900aef4e203bd';
const String _userAgent =
    'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 '
    '(KHTML, like Gecko) Chrome/157.0.0.0 Safari/537.36';

class _NyxoraRun {
  _NyxoraRun(this.request);

  final EQuery request;
  int? runtimeMinutes;

  Future<List<EStream>> run() async {
    var type = request.mediaType.toLowerCase().trim();
    if (type == 'series' || type == 'show' || type == 'other') type = 'tv';
    if (!RegExp(r'^\d+$').hasMatch(request.tmdbId) || type != 'movie') {
      return const <EStream>[];
    }
    final movie =
        await _fetchJson('$_tmdbApi/movie/${request.tmdbId}?api_key=$_tmdbKey');
    final details = eMap(movie);
    runtimeMinutes =
        eTruthy(details['runtime']) ? eInt(details['runtime']) : null;
    final year = int.tryParse(
            es(details['release_date']).split('-').first) ??
        0;
    final titles = <String>[];
    for (final raw in <dynamic>[details['title'], details['original_title']]) {
      final title = es(raw);
      if (eTruthy(raw) && !titles.contains(title)) titles.add(title);
    }
    final moviePage =
        titles.isNotEmpty ? await _findMoviePage(titles, year) : null;
    if (moviePage == null) return const <EStream>[];
    final page = await _fetchHtmlPage(es(moviePage['href']));
    final rows = page != null
        ? _parseDownloadRows(es(page['text']), es(moviePage['href']))
            .take(2)
            .toList()
        : <Map<String, dynamic>>[];
    final rowResults =
        await eRunAll<List<Map<String, dynamic>>>(rows, (raw) async {
      final row = eMap(raw);
      final response = await _postFormData(
        es(row['action']),
        <String, String>{'FU': es(row['FU']), 'FN': es(row['FN'])},
        es(moviePage['href']),
      );
      final linksPageUrl = await _resolveDestination(response, 0);
      if (linksPageUrl == null) return null;
      return await _resolveLinksPage(
          linksPageUrl, '${moviePage['title']} ${row['FN']}');
    });
    return _mergeAndSortStreams(rowResults);
  }

  // ---- transport ----

  Future<Map<String, dynamic>?> _sendRequest(
    String method,
    String url,
    Map<String, String> headers,
    String? body,
  ) async {
    final response = await eHttp(url,
        method: method, headers: headers, body: body ?? '');
    if (response.isEmpty) return null;
    final finalUrl = es(response['url']);
    return <String, dynamic>{
      'text': es(response['body']),
      'url': finalUrl.isNotEmpty ? finalUrl : url,
    };
  }

  Future<dynamic> _fetchJson(String url) async {
    final response = await eHttp(url);
    if (response.isEmpty) return null;
    final status = eInt(response['status']);
    if (status < 200 || status >= 300) return null;
    try {
      return jsonDecode(es(response['body']));
    } catch (_) {
      return null;
    }
  }

  static Map<String, String> _refererHeaders(String referer) =>
      <String, String>{'Referer': referer, 'User-Agent': _userAgent};

  Future<Map<String, dynamic>?> _fetchHtmlPage(String url) {
    return _sendRequest(
      'GET',
      url,
      <String, String>{
        'User-Agent': _userAgent,
        'Accept':
            'text/html,application/xhtml+xml,application/xml;q=0.9,*/*;q=0.8',
        'Accept-Language': 'bn,en-US;q=0.9,en;q=0.8',
      },
      null,
    );
  }

  Future<Map<String, dynamic>?> _postFormData(
      String url, Map<String, String> fields, String referer) {
    final body = fields.keys
        .map((key) =>
            '${Uri.encodeComponent(key)}=${Uri.encodeComponent(fields[key] ?? '')}')
        .join('&');
    return _sendRequest(
      'POST',
      url,
      <String, String>{
        'Content-Type': 'application/x-www-form-urlencoded',
        'Referer': referer,
        'User-Agent': _userAgent,
        'X-Requested-With': 'XMLHttpRequest',
      },
      body,
    );
  }

  // ---- html helpers ----

  static String _decodeHtmlEntities(String text) {
    return text.replaceAllMapped(
      RegExp(r'&(#x[0-9a-f]+|#\d+|quot|lt|gt|nbsp|amp);', caseSensitive: false),
      (match) {
        final all = match.group(0)!;
        final key = (match.group(1) ?? '').toLowerCase();
        if (key.startsWith('#')) {
          final code = key.startsWith('#x')
              ? int.tryParse(key.substring(2), radix: 16)
              : int.tryParse(key.substring(1));
          if (code == null || code < 0 || code > 0x10FFFF) return all;
          return String.fromCharCode(code);
        }
        const named = <String, String>{
          'quot': '"',
          'lt': '<',
          'gt': '>',
          'nbsp': ' ',
          'amp': '&',
        };
        return named[key] ?? all;
      },
    );
  }

  static String _stripHtmlTags(String html) => _decodeHtmlEntities(
          html.replaceAll(RegExp(r'<[^>]*>'), ' '))
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim();

  static String? _getHtmlAttribute(String source, String attributeName) {
    final match = RegExp(
            '(?:^|\\s)$attributeName\\s*=\\s*(?:"([^"]*)"|\'([^\']*)\')',
            caseSensitive: false)
        .firstMatch(source);
    if (match == null) return null;
    return _decodeHtmlEntities(match.group(1) ?? match.group(2) ?? '');
  }

  static String _getOrigin(String url) {
    final match = RegExp(r'^(https?):\/\/([^\/:?#]+)', caseSensitive: false)
        .firstMatch(url);
    return match == null ? '' : '${match.group(1)}://${match.group(2)}';
  }

  static String _getHostname(String url) => _getOrigin(url)
      .replaceFirst(RegExp(r'^https?:\/\/', caseSensitive: false), '')
      .toLowerCase();

  static String _resolveFormAction(String action, String baseUrl) {
    final origin = _getOrigin(baseUrl);
    if (action.startsWith('http') || origin.isEmpty) return action;
    return origin + (action.startsWith('/') ? '' : '/') + action;
  }

  // ---- parsing ----

  static int _parseQuality(String text) {
    final match = RegExp(r'(\d{3,4})[pP]').firstMatch(text);
    if (match != null) return int.tryParse(match.group(1) ?? '') ?? 0;
    return RegExp(r'2160|4k', caseSensitive: false).hasMatch(text) ? 2160 : 0;
  }

  static String _cleanMovieTitle(String rawTitle) {
    final first = rawTitle
        .split(RegExp(r' \| | WEB-DL| WEBRip| HDRip| BluRay| Blu-ray| HDTVRip'))
        .first;
    return first.trim().replaceAll(RegExp(r'[\s:\-]+$'), '');
  }

  static String _normalizeTitle(String title) => _decodeHtmlEntities(title)
      .toLowerCase()
      .replaceAll('&', 'and')
      .replaceAll(RegExp(r'[^a-z0-9]'), '');

  static List<Map<String, dynamic>> _parseSearchResults(String html) {
    final results = <Map<String, dynamic>>[];
    final seenLinks = <String, bool>{};
    final cards = html.split(RegExp(r'<article\b', caseSensitive: false));
    for (final card in cards.skip(1)) {
      final linkMatch = RegExp(r'''<a\b[^>]*\bhref\s*=\s*["']([^"']+)["']''',
              caseSensitive: false)
          .firstMatch(card);
      final href =
          linkMatch != null ? _decodeHtmlEntities(linkMatch.group(1) ?? '') : '';
      final imageTag =
          RegExp(r'<img\b[^>]*>', caseSensitive: false).firstMatch(card);
      var title = (imageTag != null
              ? _getHtmlAttribute(imageTag.group(0) ?? '', 'alt') ?? ''
              : '')
          .trim();
      if (!href.startsWith('$_baseUrl/') ||
          !href.contains('/movie/') ||
          seenLinks[href] == true) {
        continue;
      }
      seenLinks[href] = true;
      if (title.isEmpty) {
        final heading = RegExp(r'<h3\b[^>]*>([\s\S]*?)<\/h3>',
                caseSensitive: false)
            .firstMatch(card);
        title = heading != null ? _stripHtmlTags(heading.group(1) ?? '') : '';
      }
      if (title.length < 3 ||
          href.contains('/tvshows/') ||
          RegExp(
                  r'\bseason\s*\d|\bs\d{1,2}\s?[-:e]|\bepi(?:sode)?\s?\d|\bcomplete\b.*\bseason|web\s*series|\bkdrama\b|tv\s*\/\s*web',
                  caseSensitive: false)
              .hasMatch(title)) {
        continue;
      }
      final yearMatch = RegExp(r'\b(?:19|20)\d{2}\b').firstMatch(title);
      results.add(<String, dynamic>{
        'href': href,
        'title': title,
        'baseTitle': _cleanMovieTitle(title)
            .split(RegExp(r'\s*[\(\[]\s*(?:19|20)\d{2}'))
            .first,
        'year': yearMatch != null ? int.tryParse(yearMatch.group(0) ?? '') ?? 0 : 0,
      });
    }
    return results;
  }

  static Map<String, dynamic>? _pickBestMatch(
      List<Map<String, dynamic>> results, String wantedTitle, int wantedYear) {
    final normalizedWanted = _normalizeTitle(wantedTitle);
    Map<String, dynamic>? bestMatch;
    var bestScore = 0;
    for (final result in results) {
      final yearDiff = (eInt(result['year']) - wantedYear).abs();
      final score = wantedYear == 0 || eInt(result['year']) == 0
          ? 1
          : yearDiff == 0
              ? 3
              : yearDiff == 1
                  ? 2
                  : 0;
      if (normalizedWanted.isNotEmpty &&
          _normalizeTitle(es(result['baseTitle'])) == normalizedWanted &&
          score > bestScore) {
        bestMatch = result;
        bestScore = score;
      }
    }
    return bestMatch;
  }

  static List<Map<String, dynamic>> _parseForms(String html) {
    final forms = <Map<String, dynamic>>[];
    for (final formMatch in RegExp(r'<form\b([^>]*)>([\s\S]*?)<\/form>',
            caseSensitive: false)
        .allMatches(html)) {
      final inputs = <Map<String, String>>[];
      for (final inputMatch in RegExp(r'<input\b[^>]*>', caseSensitive: false)
          .allMatches(formMatch.group(2) ?? '')) {
        final inputHtml = inputMatch.group(0) ?? '';
        final name = _getHtmlAttribute(inputHtml, 'name');
        if (name == null) continue;
        inputs.add(<String, String>{
          'name': name,
          'type': _getHtmlAttribute(inputHtml, 'type') ?? '',
          'value': _getHtmlAttribute(inputHtml, 'value') ?? '',
        });
      }
      forms.add(<String, dynamic>{
        'action': _getHtmlAttribute(formMatch.group(1) ?? '', 'action') ?? '',
        'inputs': inputs,
      });
    }
    return forms;
  }

  static String? _getInputValue(
      List<Map<String, String>> inputs, String inputName) {
    for (final input in inputs) {
      if (input['name'] == inputName) return input['value'];
    }
    return null;
  }

  static List<Map<String, dynamic>> _parseDownloadRows(
      String html, String pageUrl) {
    final seenRows = <String, bool>{};
    final rows = <Map<String, dynamic>>[];
    for (final form in _parseForms(html)) {
      final inputs = <Map<String, String>>[
        for (final raw in eList(form['inputs'])) eMapInput(raw)
      ];
      final fu = _getInputValue(inputs, 'FU');
      if (fu == null) continue;
      final fn = _getInputValue(inputs, 'FN') ?? '';
      final action = _resolveFormAction(
        es(form['action']).isNotEmpty
            ? es(form['action'])
            : 'https://search.technews24.site/blog.php',
        pageUrl,
      );
      final rowKey = '$fu|$action|$fn';
      if (seenRows[rowKey] != true) {
        seenRows[rowKey] = true;
        rows.add(<String, dynamic>{'FU': fu, 'FN': fn, 'action': action});
      }
    }
    return rows;
  }

  static Map<String, String> eMapInput(Object? raw) {
    final out = <String, String>{};
    if (raw is Map) {
      for (final entry in raw.entries) {
        out[es(entry.key)] = es(entry.value);
      }
    }
    return out;
  }

  // ---- destination unwrapping ----

  static String? _decodeBase64Path(String encoded) {
    var text = encoded.replaceAll('-', '+').replaceAll('_', '/');
    text = text.replaceFirst(RegExp(r'=+$'), '');
    while (text.length % 4 != 0) {
      text += '=';
    }
    final decoded = eAtob(text);
    return decoded.startsWith('/') && decoded.length > 2 ? decoded : null;
  }

  static Map<String, dynamic>? _extractApiTokens(String html) {
    final tokenMatch =
        RegExp(r"""var\s+sss\s*=\s*'([^']+)'""").firstMatch(html);
    if (tokenMatch == null) return null;
    String? apiPath;
    for (final match in RegExp(r"""atob\('([^']+)'\)""").allMatches(html)) {
      if (apiPath != null) break;
      apiPath = _decodeBase64Path(match.group(1) ?? '');
    }
    if (apiPath == null) {
      for (final match in RegExp(r"""['"]([A-Za-z0-9+\/=_-]{8,60})['"]""")
          .allMatches(html)) {
        if (apiPath != null) break;
        apiPath = _decodeBase64Path(match.group(1) ?? '');
      }
    }
    if (apiPath == null) return null;
    final versionMatch =
        RegExp(r"""v:\s*['"]([0-9a-f]{12,14})['"]""").firstMatch(html) ??
            RegExp(r"""['"]([0-9a-f]{12,14})['"]""").firstMatch(html);
    return <String, dynamic>{
      'token': tokenMatch.group(1) ?? '',
      'version': versionMatch != null ? versionMatch.group(1) ?? '' : '',
      'apiPath': apiPath,
    };
  }

  Future<String?> _fetchDestinationUrl(
      Map<String, dynamic> apiTokens, String referer) async {
    final origin = _getOrigin(referer);
    if (origin.isEmpty) return null;
    final apiUrl = origin + es(apiTokens['apiPath']);
    final payload = <String, String>{
      's': es(apiTokens['token']),
      'v': es(apiTokens['version']),
    };
    final attempts = <Map<String, dynamic>>[
      <String, dynamic>{'referer': referer, 'asJson': false},
      <String, dynamic>{'referer': '$origin/', 'asJson': false},
      <String, dynamic>{'referer': referer, 'asJson': true},
    ];

    Future<String?> tryAttempt(int index) async {
      if (index >= attempts.length) return null;
      final attempt = attempts[index];
      final attemptReferer = es(attempt['referer']);
      final Map<String, dynamic>? response;
      if (attempt['asJson'] == true) {
        response = await _sendRequest(
          'POST',
          apiUrl,
          <String, String>{
            'Referer': attemptReferer,
            'Content-Type': 'application/json',
            'Accept': 'application/json',
            'X-Requested-With': 'XMLHttpRequest',
            'User-Agent': _userAgent,
          },
          jsonEncode(payload),
        );
      } else {
        response = await _postFormData(apiUrl, payload, attemptReferer);
      }
      final destination = response != null ? es(response['text']).trim() : '';
      if (destination.startsWith('http')) return destination;
      return tryAttempt(index + 1);
    }

    return tryAttempt(0);
  }

  Future<String?> _resolveDestination(
      Map<String, dynamic>? response, int depth) async {
    if (response == null || depth >= 10) return null;
    final text = es(response['text']);
    final apiTokens = _extractApiTokens(text);
    if (apiTokens != null) {
      return _fetchDestinationUrl(apiTokens, es(response['url']));
    }
    Map<String, dynamic>? form;
    for (final candidate in _parseForms(text)) {
      final inputs = eList(candidate['inputs']);
      final matches = inputs.any((raw) {
        final input = eMap(raw);
        return RegExp(r'^FU[257]?$').hasMatch(es(input['name'])) ||
            input['type'] == 'hidden';
      });
      if (matches) {
        form = candidate;
        break;
      }
    }
    if (form == null || es(form['action']).isEmpty) return null;
    final fields = <String, String>{};
    for (final raw in eList(form['inputs'])) {
      final input = eMap(raw);
      fields[es(input['name'])] = es(input['value']);
    }
    final next = await _postFormData(
      _resolveFormAction(es(form['action']), es(response['url'])),
      fields,
      es(response['url']),
    );
    return _resolveDestination(next, depth + 1);
  }

  Future<String?> _resolveBoabdLink(String url) async {
    final response =
        await _postFormData(url, <String, String>{'clouddownload': ''}, url);
    if (response == null) return null;
    final text = es(response['text']);
    final match = RegExp(r"URL='([^']+)'").firstMatch(text) ??
        RegExp(r'''url=([^"'>\s]+)''', caseSensitive: false).firstMatch(text);
    return match != null ? match.group(1) : null;
  }

  static bool _isPlayableUrl(String url) {
    final hostname = _getHostname(url);
    if (hostname.isEmpty) return false;
    return RegExp(r'\.(mp4|mkv|avi|webm|mov|m4v)(\?|$)')
            .hasMatch(url.toLowerCase()) ||
        hostname.contains('r2.cloudflarestorage.com');
  }

  static int _parseSizeToBytes(String text) {
    final match =
        RegExp(r'(\d+(?:\.\d+)?)\s*(gb|mb|kb)', caseSensitive: false)
            .firstMatch(text);
    if (match == null) return 0;
    const powers = <String, int>{'gb': 3, 'mb': 2, 'kb': 1};
    final value = double.tryParse(match.group(1) ?? '') ?? 0;
    final power = powers[(match.group(2) ?? '').toLowerCase()] ?? 0;
    return (value * math.pow(1024, power)).round();
  }

  static String _formatSize(int bytes) {
    final gigabytes = bytes / (1024 * 1024 * 1024);
    return gigabytes >= 1
        ? '${gigabytes.toStringAsFixed(1)} GB'
        : '${(bytes / (1024 * 1024)).round()} MB';
  }

  String _formatBitrate(int bytes, int? minutes) {
    if (bytes == 0 || minutes == null || minutes == 0) return '';
    return '${((bytes * 8) / (minutes * 60) / 1000000).toStringAsFixed(1)} Mbps';
  }

  // ---- metadata ----

  Map<String, String> _enrichMetadata(
    String source,
    String qualityLabel,
    String serverLabel,
    String sizeLabel,
    int sizeBytes,
  ) {
    const separator = ' \u2022 ';
    const surround51 = r'5[.\s]?1';
    const surround71 = r'7[.\s]?1';
    final audioTable = <List<dynamic>>[
      <dynamic>[
        RegExp(
            'ddp.?$surround51.*truehd.*$surround71|truehd.*$surround71.*ddp.?$surround51',
            caseSensitive: false),
        'DDP 5.1 + TrueHD 7.1'
      ],
      <dynamic>[
        RegExp(
            'ddp.?$surround51.*ddp.?$surround71|ddp.?$surround71.*ddp.?$surround51',
            caseSensitive: false),
        'DDP 5.1 + DDP 7.1'
      ],
      <dynamic>[
        RegExp(
            'ddp.?$surround51.*aac.?$surround71|aac.?$surround71.*ddp.?$surround51',
            caseSensitive: false),
        'DDP 5.1 + AAC 7.1'
      ],
      <dynamic>[RegExp('ddp.?$surround51', caseSensitive: false), 'DDP 5.1'],
      <dynamic>[RegExp('truehd', caseSensitive: false), 'TrueHD 7.1'],
      <dynamic>[
        RegExp('aac.*$surround71|$surround71.*aac', caseSensitive: false),
        'AAC 7.1'
      ],
      <dynamic>[RegExp('aac', caseSensitive: false), 'AAC 5.1'],
    ];
    final languagePatterns = <List<dynamic>>[
      <dynamic>[RegExp(r'\b(?:english|eng)\b', caseSensitive: false), 'English'],
      <dynamic>[RegExp(r'\bhindi\b', caseSensitive: false), 'Hindi'],
      <dynamic>[RegExp(r'\btamil\b', caseSensitive: false), 'Tamil'],
      <dynamic>[RegExp(r'\btelugu\b', caseSensitive: false), 'Telugu'],
      <dynamic>[RegExp(r'\bmalayalam\b', caseSensitive: false), 'Malayalam'],
      <dynamic>[RegExp(r'\bkannada\b', caseSensitive: false), 'Kannada'],
      <dynamic>[
        RegExp(r'\b(?:bengali|bangla)\b', caseSensitive: false),
        'Bengali'
      ],
      <dynamic>[RegExp(r'\bpunjabi\b', caseSensitive: false), 'Punjabi'],
      <dynamic>[RegExp(r'\bmarathi\b', caseSensitive: false), 'Marathi'],
    ];

    final languages = <String>[];
    for (final pattern in languagePatterns) {
      if ((pattern[0] as RegExp).hasMatch(source)) {
        languages.add(pattern[1] as String);
      }
    }
    final audioChannels = languages.length > 2
        ? 'Multi Audio'
        : languages.length == 2
            ? 'Dual Audio'
            : '';
    var sourceType = 'WEB-DL';
    var isRemux = false;
    final isImax = RegExp(r'\bimax\b', caseSensitive: false).hasMatch(source);
    final tenBitTag =
        RegExp(r'\b10[\s-]?bit\b', caseSensitive: false).hasMatch(source)
            ? '10Bit'
            : '';
    final dolbyVisionTag =
        RegExp(r'\b(?:dv|dolby[\s-]?vision)\b', caseSensitive: false)
                .hasMatch(source)
            ? 'DV'
            : '';
    var hdrTag = '';
    final codec =
        RegExp(r'\b(?:hevc|x265|h\.?265)\b', caseSensitive: false)
                .hasMatch(source)
            ? 'H.265'
            : 'H.264';
    var audio = '';

    if (RegExp(r'\bremux\b', caseSensitive: false).hasMatch(source)) {
      sourceType = 'Blu-ray';
      isRemux = true;
    } else if (RegExp(r'\bblu[-\s]?ray\b', caseSensitive: false)
        .hasMatch(source)) {
      sourceType = 'Blu-ray';
    } else if (RegExp(r'\b(?:webrip|hdrip)\b', caseSensitive: false)
        .hasMatch(source)) {
      sourceType = 'WEB-Rip';
    }

    if (RegExp(r'\b(?:hdr10\+|hdr10p)\b', caseSensitive: false)
        .hasMatch(source)) {
      hdrTag = 'HDR10+';
    } else if (RegExp(r'\bhdr10\b', caseSensitive: false).hasMatch(source)) {
      hdrTag = 'HDR10';
    } else if (RegExp(r'\bhdr\b', caseSensitive: false).hasMatch(source)) {
      hdrTag = 'HDR';
    } else if (RegExp(r'\bsdr\b', caseSensitive: false).hasMatch(source)) {
      hdrTag = 'SDR';
    }

    for (final entry in audioTable) {
      if ((entry[0] as RegExp).hasMatch(source)) {
        audio = entry[1] as String;
        break;
      }
    }
    if (RegExp(r'\batmos\b', caseSensitive: false).hasMatch(source)) {
      audio = audio.isNotEmpty ? '$audio Atmos' : 'Atmos';
    }

    final languageLine = languages.isNotEmpty
        ? <String>[qualityLabel.toUpperCase(), ...languages]
            .where((value) => value.isNotEmpty)
            .join(separator)
        : '';
    final sourceLine = <String>[
      sourceType,
      if (isRemux) 'REMUX',
      if (isImax) 'IMAX',
      serverLabel,
      _formatBitrate(sizeBytes, runtimeMinutes),
    ].where((value) => value.isNotEmpty).join(separator);
    final techLine = <String>[
      tenBitTag,
      dolbyVisionTag,
      hdrTag,
      codec,
      audio,
      audioChannels,
    ].where((value) => value.isNotEmpty).join(separator);

    return <String, String>{
      'title': <String>[_provider, qualityLabel, sizeLabel]
          .where((value) => value.isNotEmpty)
          .join(separator),
      'quality': <String>[languageLine, sourceLine, techLine]
          .where((value) => value.isNotEmpty)
          .join('\n'),
    };
  }

  static int _compareReleases(Map<String, dynamic> a, Map<String, dynamic> b) {
    final byResolution = eInt(b['resolution']) - eInt(a['resolution']);
    return byResolution != 0
        ? byResolution
        : eInt(b['bytes']) - eInt(a['bytes']);
  }

  Map<String, dynamic> _createStreamEntry(
      Map<String, dynamic> target, String url) {
    final metadata = _enrichMetadata(
      es(target['source']),
      eInt(target['resolution']) > 0 ? '${target['resolution']}p' : '',
      es(target['serverName']),
      eTruthy(target['bytes']) ? _formatSize(eInt(target['bytes'])) : '',
      eInt(target['bytes']),
    );
    return <String, dynamic>{
      'title': metadata['title'],
      'quality': metadata['quality'],
      'url': url,
      'resolution': target['resolution'],
      'bytes': target['bytes'],
    };
  }

  Future<Map<String, dynamic>?> _resolveServerLink(
      Map<String, dynamic> target, String linksPageUrl) async {
    final response = await _sendRequest(
        'GET', es(target['href']), _refererHeaders(linksPageUrl), null);
    final destinationUrl = await _resolveDestination(response, 0);
    if (destinationUrl == null) return null;
    String? streamUrl;
    if (destinationUrl.contains('boabd.')) {
      final direct = await _resolveBoabdLink(destinationUrl);
      streamUrl =
          direct != null && _isPlayableUrl(direct) ? direct : null;
    } else {
      streamUrl = _isPlayableUrl(destinationUrl) ? destinationUrl : null;
    }
    return streamUrl != null ? _createStreamEntry(target, streamUrl) : null;
  }

  List<Map<String, dynamic>> _collectServerTargets(
      String html, String releaseText) {
    final targets = <Map<String, dynamic>>[];
    final seenLinks = <String, bool>{};
    for (final paragraphMatch in RegExp(r'<p\b[^>]*>([\s\S]*?)<\/p>',
            caseSensitive: false)
        .allMatches(html)) {
      final paragraphHtml = paragraphMatch.group(1) ?? '';
      final paragraphText = _stripHtmlTags(paragraphHtml);
      for (final linkMatch in RegExp(r'<a\b([^>]*)>([\s\S]*?)</a>',
              caseSensitive: false)
          .allMatches(paragraphHtml)) {
        final href = _getHtmlAttribute(linkMatch.group(1) ?? '', 'href') ?? '';
        if (!href.startsWith('http') ||
            href.endsWith('#') ||
            seenLinks[href] == true) {
          continue;
        }
        seenLinks[href] = true;
        if (!_getHostname(href).contains('technews24')) continue;
        final rawServer = _stripHtmlTags(linkMatch.group(2) ?? '');
        targets.add(<String, dynamic>{
          'paragraphText': paragraphText,
          'serverName': (rawServer.isEmpty ? 'Server' : rawServer)
              .replaceAll(RegExp(r'\bgds\b', caseSensitive: false), 'R2'),
          'href': href,
          'index': targets.length,
          'resolution': _parseQuality(paragraphText),
          'bytes': _parseSizeToBytes(paragraphText),
          'source': '$releaseText $paragraphText'.toLowerCase(),
        });
      }
    }
    targets.sort((a, b) {
      final compare = _compareReleases(a, b);
      return compare != 0 ? compare : eInt(a['index']) - eInt(b['index']);
    });
    return targets.take(4).toList();
  }

  Future<List<Map<String, dynamic>>> _resolveLinksPage(
      String linksPageUrl, String releaseText) async {
    final response = await _sendRequest(
        'GET', linksPageUrl, _refererHeaders(_baseUrl), null);
    if (response == null) return <Map<String, dynamic>>[];
    final targets = _collectServerTargets(es(response['text']), releaseText);
    final replies = await eRunAll<Map<String, dynamic>>(
        targets, (raw) => _resolveServerLink(eMap(raw), linksPageUrl));
    return <Map<String, dynamic>>[
      for (final reply in replies)
        if (reply != null) reply
    ];
  }

  Future<Map<String, dynamic>?> _findMoviePage(
      List<String> titles, int year) {
    Future<Map<String, dynamic>?> trySearch(int index) async {
      if (index >= titles.length) return null;
      final response = await _fetchHtmlPage(
          '$_baseUrl/?s=${Uri.encodeComponent(titles[index].trim())}');
      final match = response != null
          ? _pickBestMatch(
              _parseSearchResults(es(response['text'])), titles[index], year)
          : null;
      if (match != null) return match;
      return trySearch(index + 1);
    }

    return trySearch(0);
  }

  List<EStream> _mergeAndSortStreams(
      List<List<Map<String, dynamic>>?> rowResults) {
    final seenUrls = <String, bool>{};
    final entries = <Map<String, dynamic>>[];
    for (final streams in rowResults) {
      if (streams == null) continue;
      for (final stream in streams) {
        final url = es(stream['url']);
        if (seenUrls[url] == true) continue;
        seenUrls[url] = true;
        entries.add(<String, dynamic>{'stream': stream, 'index': entries.length});
      }
    }
    entries.sort((a, b) {
      final compare =
          _compareReleases(eMap(a['stream']), eMap(b['stream']));
      return compare != 0 ? compare : eInt(a['index']) - eInt(b['index']);
    });
    // The original prefixes labels with invisible zero-width sort bits; the
    // order is kept and the label text is returned without them.
    return <EStream>[
      for (final entry in entries)
        EStream(
          url: es(eMap(entry['stream'])['url']),
          label: es(eMap(entry['stream'])['title']),
          quality: es(eMap(entry['stream'])['quality']),
          headers: _refererHeaders('$_baseUrl/'),
        )
    ];
  }
}
