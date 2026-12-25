// MovieLinkBD, ported from the Eclipsia CloudStream source `jhaeros.js`.
//
// The site's current domain is read from a small remote config, then the
// search page is matched against the TMDB title. Download buttons carry an
// obfuscated file path (base64 XORed with an LCG keystream) that is decoded
// and followed through the site's file pages, collecting direct file links.

import 'dart:convert';

import 'eclipsia_framework.dart';

class JhaerosSource extends ESiteSource {
  @override
  String get id => 'jhaeros';

  @override
  String get name => 'Jhaeros.';

  // The movie site's own domain is discovered at runtime from this config
  // host, so there is no fixed base url to show.
  @override
  String get siteUrl => 'https://cdn.eclipsia.dpdns.org';

  static const String _configUrl = 'https://cdn.eclipsia.dpdns.org/config.json';
  static const String _userAgent = 'Mozilla/5.0 (Linux; Android 13; Pixel 7) '
      'AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 '
      'Mobile Safari/537.36';
  static const String _htmlAccept =
      'text/html,application/xhtml+xml,application/xml;q=0.9,*/*;q=0.8';

  /// The site base url discovered from the config during a request.
  String _base = '';

  @override
  Future<List<EStream>> streams(EQuery query) => guard(() async {
        final type = _normalizeType(query.mediaType);
        final isTv = type == 'tv';
        if (!RegExp(r'^\d+$').hasMatch(query.tmdbId)) {
          return const <EStream>[];
        }
        if (!isTv && type != 'movie') return const <EStream>[];
        if (isTv && (query.season <= 0 || query.episode <= 0)) {
          return const <EStream>[];
        }
        _base = '';

        final pair = await eRunAll<dynamic>(<String>['base', 'tmdb'], (kind) {
          return kind == 'base'
              ? _fetchBaseUrl()
              : _fetchTmdbDetails(type, query.tmdbId);
        });
        final base = pair[0];
        if (!eTruthy(base)) return const <EStream>[];
        _base = es(base);
        final details = eMap(pair[1]);
        final title = es(details['title']).isNotEmpty
            ? es(details['title'])
            : es(details['name']);
        if (title.isEmpty) return const <EStream>[];
        final runtimeMinutes = isTv ? _tvRuntime(details) : eInt(details['runtime']);
        final tmdbYear = _yearOf(details);
        final normalizedTitle = _normalizeTitle(title);

        final searchHtml =
            await _requestPage('/search?q=${Uri.encodeQueryComponent(title)}');
        if (searchHtml == null) return const <EStream>[];
        final cards = _parseSearchResults(searchHtml, type)
            .where((card) =>
                es(card['normalizedTitle']) == normalizedTitle &&
                _isYearCompatible(card['year'] as int?, tmdbYear) &&
                (type == 'movie' ||
                    card['season'] == null ||
                    eInt(card['season']) == query.season))
            .toList();

        final sourceLists = await eRunAll<List<dynamic>>(cards, (rawCard) async {
          final card = eMap(rawCard);

          Future<List<dynamic>> load() async {
            final html = await _requestPage(es(card['path']));
            return html == null
                ? <dynamic>[]
                : await _fetchButtonSources(
                    html, type, query.season, query.episode);
          }

          final sources = await load();
          if (sources.isNotEmpty) return sources;
          return load();
        });
        for (final list in sourceLists) {
          final streams = _toStreams(eList(list), runtimeMinutes);
          if (streams.isNotEmpty) return streams;
        }
        return const <EStream>[];
      });

  static String _normalizeType(String mediaType) {
    final type = mediaType.toLowerCase().trim();
    if (type == 'series' || type == 'show' || type == 'other') return 'tv';
    return type;
  }

  // ---- base url discovery ----

  Future<String?> _fetchBaseUrl() async {
    final response = await _httpGet(_configUrl, <String, String>{
      'User-Agent': _userAgent,
      'Accept': 'application/json',
    });
    if (response == null || eInt(response['status']) != 200) return null;
    dynamic data;
    try {
      data = jsonDecode(es(response['body']));
    } catch (_) {
      return null;
    }
    if (data is! Map) return null;
    final config = eMap(data);
    for (final key in config.keys) {
      if (!key
          .toLowerCase()
          .replaceAll(RegExp(r'[^a-z0-9]+'), '')
          .contains('movielinkbd')) {
        continue;
      }
      final base = _pickBaseUrl(config[key]);
      if (base != null) return base;
    }
    return null;
  }

  static String? _pickBaseUrl(Object? value) {
    var candidate = value;
    if (candidate is Map) {
      final map = eMap(candidate);
      candidate = eTruthy(map['base_url'])
          ? map['base_url']
          : eTruthy(map['baseUrl'])
              ? map['baseUrl']
              : map['url'];
    }
    final text = es(candidate);
    if (!RegExp(r'^https?://[^/\s]+', caseSensitive: false).hasMatch(text)) {
      return null;
    }
    return text.replaceAll(RegExp(r'/+$'), '');
  }

  static String _adoptBase(String requestedBase, String finalUrl) {
    final match = RegExp(r'^(https?://[^/\s]+)', caseSensitive: false)
        .firstMatch(finalUrl);
    if (match != null &&
        RegExp('movielinkbd', caseSensitive: false)
            .hasMatch(match.group(1) ?? '')) {
      return match.group(1) ?? requestedBase;
    }
    return requestedBase;
  }

  // ---- network ----

  Future<Map<String, dynamic>?> _httpGet(
      String url, Map<String, String> headers) async {
    final response = await eHttp(url, method: 'GET', headers: headers);
    return response.isEmpty ? null : response;
  }

  static Map<String, String> _buildHeaders(String referer, String accept) =>
      <String, String>{
        'User-Agent': _userAgent,
        'Accept': accept,
        'Referer': referer,
      };

  Future<String?> _requestPage(String path) async {
    if (_base.isEmpty) return null;
    final base = _base;
    final response =
        await _httpGet('$base$path', _buildHeaders('$base/', _htmlAccept));
    if (response == null) return null;
    final status = eInt(response['status']);
    if (status < 200 || status >= 300) return null;
    _base = _adoptBase(base, es(response['url']));
    return es(response['body']);
  }

  Future<Map<String, dynamic>?> _fetchTmdbDetails(String type, String id) async {
    final data = await eTmdb('/$type/$id');
    return data.isEmpty ? null : data;
  }

  static int _tvRuntime(Map<String, dynamic> details) {
    final run = eList(details['episode_run_time']);
    if (run.isNotEmpty && eTruthy(run.first)) return eInt(run.first);
    final last = eMap(details['last_episode_to_air']);
    if (eTruthy(last['runtime'])) return eInt(last['runtime']);
    return 0;
  }

  static int? _yearOf(Map<String, dynamic> details) {
    final date = es(details['release_date']).isNotEmpty
        ? es(details['release_date'])
        : es(details['first_air_date']);
    final year = eInt(eSubstr(date, 0, 4));
    return year == 0 ? null : year;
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

  // ---- search page ----

  static String _normalizeTitle(Object? value) =>
      es(value).toLowerCase().replaceAll(RegExp(r'[^a-z0-9]+'), ' ').trim();

  static String _stripHtmlTags(String html) => html
      .replaceAll(RegExp(r'<[^>]+>'), ' ')
      .replaceAll('&amp;', '&')
      .replaceAll(RegExp(r'&#0?39;'), "'")
      .replaceAll('&quot;', '"')
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim();

  static Map<String, dynamic> _parseSearchCard(String text) {
    final yearMatch = RegExp(r'\(((?:19|20)\d{2})\)').firstMatch(text);
    final seasonMatch =
        RegExp(r'\bS(\d{1,2})\b', caseSensitive: false).firstMatch(text) ??
            RegExp(r'Season\s*(\d{1,2})', caseSensitive: false).firstMatch(text);
    return <String, dynamic>{
      'normalizedTitle': _normalizeTitle(text.replaceAll(
          RegExp(
              r'\[[^\]]*\]|\(\d{4}\)|\bS\d{1,2}\b|Season\s*\d{1,2}|\bCompleted\b',
              caseSensitive: false),
          ' ')),
      'year': yearMatch == null ? null : eInt(yearMatch.group(1)),
      'season': seasonMatch == null ? null : eInt(seasonMatch.group(1)),
    };
  }

  static List<Map<String, dynamic>> _parseSearchResults(
      String html, String type) {
    var cards = <Map<String, dynamic>>[];
    final visited = <String>{};
    final start = html.indexOf('movie-cards-container');
    final scope = start >= 0 ? html.substring(start) : html;
    final pattern = RegExp(
        r'<a[^>]*href="(/(?:movie|series|anime|drama)/[^"]+)"[^>]*>([\s\S]{0,800}?)</a>');
    for (final match in pattern.allMatches(scope)) {
      final path = match.group(1) ?? '';
      if (visited.contains(path) ||
          (type == 'movie' && !path.startsWith('/movie/'))) {
        continue;
      }
      final whole = match.group(0) ?? '';
      final openTag = eSlice(whole, 0, whole.indexOf('>') + 1);
      final titleAttr = RegExp(r'\stitle="([^"]*)"').firstMatch(openTag);
      final text = _stripHtmlTags(
          titleAttr != null && eTruthy(titleAttr.group(1))
              ? (titleAttr.group(1) ?? '')
              : (match.group(2) ?? ''));
      if (text.isEmpty) continue;
      visited.add(path);
      final card = _parseSearchCard(text);
      card['path'] = path;
      cards.add(card);
    }
    if (type != 'movie') {
      int rank(Map<String, dynamic> card) =>
          es(card['path']).startsWith('/movie/') ? 1 : 0;
      final indexed = <MapEntry<int, Map<String, dynamic>>>[
        for (var i = 0; i < cards.length; i++) MapEntry(i, cards[i])
      ];
      indexed.sort((a, b) {
        final byRank = rank(a.value) - rank(b.value);
        return byRank != 0 ? byRank : a.key - b.key;
      });
      cards = <Map<String, dynamic>>[for (final entry in indexed) entry.value];
    }
    return cards;
  }

  static bool _isYearCompatible(int? cardYear, int? tmdbYear) =>
      cardYear == null ||
      tmdbYear == null ||
      (cardYear - tmdbYear).abs() <= 1;

  // ---- obfuscated button paths ----

  static int _multiply32(int a, int b) {
    final ah = (eUint32(a) >> 16) & 65535;
    final al = a & 65535;
    final bh = (eUint32(b) >> 16) & 65535;
    final bl = b & 65535;
    return eInt32(al * bl + eUint32((ah * bl + al * bh) << 16));
  }

  static List<int> _decodeBase64(String text) {
    const alphabet =
        'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/';
    final clean = text.replaceAll(RegExp(r'=+$'), '');
    final bytes = <int>[];
    var buffer = 0;
    var bits = 0;
    for (var i = 0; i < clean.length; i++) {
      final index = alphabet.indexOf(clean[i]);
      if (index == -1) throw FormatException('base64');
      buffer = (buffer << 6) | index;
      bits += 6;
      if (bits >= 8) {
        bits -= 8;
        bytes.add((buffer >> bits) & 255);
        buffer &= (1 << bits) - 1;
      }
    }
    return bytes;
  }

  static String _decodeUtf8(List<int> bytes) {
    final buffer = StringBuffer();
    for (final byte in bytes) {
      buffer.write('%${byte < 16 ? '0' : ''}${byte.toRadixString(16)}');
    }
    return Uri.decodeComponent(buffer.toString());
  }

  static String? _decodeObfuscatedText(
      String encodedPayload, String seedHex, String roundCount) {
    try {
      var state = (int.tryParse(seedHex, radix: 16) ?? 0) & 0xffffffff;

      int next() {
        state = eUint32(_multiply32(state, 1103515245) + 12345);
        return state;
      }

      var rounds = eInt(roundCount);
      while (rounds > 0) {
        next();
        rounds--;
      }
      final binary = _decodeBase64(encodedPayload.replaceAll(RegExp(r'\s+'), ''));
      if (binary.isEmpty) return null;
      final bytes = <int>[];
      for (var i = 0; i < binary.length; i++) {
        bytes.add(binary[i] ^ ((next() >> 16) & 255));
      }
      return _decodeUtf8(bytes);
    } catch (_) {
      return null;
    }
  }

  static String? _decodeButtonPath(
      String encodedPayload, String seedHex, String roundCount) {
    final text = _decodeObfuscatedText(encodedPayload, seedHex, roundCount);
    return text != null && text.startsWith('/file/') ? text : null;
  }

  // ---- download buttons ----

  static List<Map<String, dynamic>> _parseDownloadButtons(
      String html, String type, int seasonNumber, int episodeNumber) {
    final episodeCards = <Map<String, dynamic>>[];
    if (type != 'movie') {
      var all = <Map<String, dynamic>>[];
      for (final match in RegExp(
              r'<[a-z0-9]+\b[^>]*\bdata-episode-number="\d+"[^>]*>')
          .allMatches(html)) {
        all.add(<String, dynamic>{
          'index': match.start,
          'tag': match.group(0) ?? '',
        });
      }
      final epCards = all
          .where((card) =>
              RegExp(r'class="[^"]*\bep-card\b').hasMatch(es(card['tag'])))
          .toList();
      if (epCards.isNotEmpty) all = epCards;
      for (final card in all) {
        final tag = es(card['tag']);
        final episode = eInt(_getAttr(tag, 'data-episode-number'));
        final rangeStart = int.tryParse(_getAttr(tag, 'data-range-start'));
        final rangeEnd = int.tryParse(_getAttr(tag, 'data-range-end'));
        final season = int.tryParse(_getAttr(tag, 'data-season-number'));
        episodeCards.add(<String, dynamic>{
          'position': card['index'],
          'episode': episode,
          'start': rangeStart ?? episode,
          'end': rangeEnd ?? episode,
          'season': season,
        });
      }
    }
    final buttons = <Map<String, dynamic>>[];
    final anchorPattern = RegExp(r'<a\b[^>]*\bdata-dl="[^"]+"[^>]*>[\s\S]*?</a>');
    for (final match in anchorPattern.allMatches(html)) {
      final tag = match.group(0) ?? '';
      final openTag = eSlice(tag, 0, tag.indexOf('>') + 1);
      final data = _getAttr(openTag, 'data-dl');
      final seed = _getAttr(openTag, 'data-ds');
      final rounds = _getAttr(openTag, 'data-dr');
      if (data.isEmpty || !RegExp(r'^[0-9a-fA-F]+$').hasMatch(seed)) continue;
      final text = _stripHtmlTags(tag);
      final bracket = RegExp(r'\[([^\]]+)\]').firstMatch(text);
      final label = bracket != null ? (bracket.group(1) ?? '') : text;
      final qualityMatch =
          RegExp(r'(\d{3,4}p|4k)', caseSensitive: false).firstMatch(label);
      if (qualityMatch == null) continue;
      final sizeMatch = RegExp(r'([\d.]+\s*(?:gb|mb|kb))', caseSensitive: false)
          .firstMatch(label);
      if (type != 'movie') {
        Map<String, dynamic>? owner;
        for (final card in episodeCards) {
          if (eInt(card['position']) < match.start) {
            owner = card;
          } else {
            break;
          }
        }
        if (owner == null) continue;
        if (owner['season'] != null && eInt(owner['season']) != seasonNumber) {
          continue;
        }
        if (episodeNumber < eInt(owner['start']) ||
            episodeNumber > eInt(owner['end'])) {
          continue;
        }
      }
      final qualityText = qualityMatch.group(1) ?? '';
      buttons.add(<String, dynamic>{
        'quality': RegExp('4k', caseSensitive: false).hasMatch(qualityText)
            ? '2160p'
            : qualityText.toLowerCase(),
        'size': sizeMatch == null ? '' : eCollapse(sizeMatch.group(1) ?? ''),
        'label': label,
        'data': data,
        'seed': seed,
        'rounds': rounds,
      });
    }
    return buttons;
  }

  Future<List<dynamic>> _fetchButtonSources(
      String html, String type, int seasonNumber, int episodeNumber) async {
    final buttons = _parseDownloadButtons(
            html, type, seasonNumber, episodeNumber)
        .where((button) =>
            RegExp('2160|1080|720|4k', caseSensitive: false)
                .hasMatch(es(button['quality'])))
        .toList();
    final lists = await eRunAll<List<Map<String, dynamic>>>(
        buttons, (rawButton) => _resolveButtonSource(eMap(rawButton)));
    final flat = <dynamic>[];
    for (final list in lists) {
      if (list != null) flat.addAll(list);
    }
    return flat;
  }

  Future<List<Map<String, dynamic>>> _resolveButtonSource(
      Map<String, dynamic> button) async {
    final filePath = _decodeButtonPath(
        es(button['data']), es(button['seed']), es(button['rounds']));
    if (filePath == null) return <Map<String, dynamic>>[];
    final found = <Map<String, dynamic>>[];

    void addLinks(String html, String host, String rowBtn) {
      final links = _directFileLinks(html);
      for (var i = 0; i < links.length; i++) {
        found.add(<String, dynamic>{
          'url': links[i]['url'],
          'section': _sectionLabel(host, rowBtn, es(links[i]['btn']), i),
        });
      }
    }

    final hub = await _requestPage(filePath);
    if (hub == null) return <Map<String, dynamic>>[];
    addLinks(hub, '', 'Download');
    await eRunAll<dynamic>(_parseRows(hub), (rawRow) async {
      final row = eMap(rawRow);
      final hop = await _requestPage(es(row['href']));
      if (hop == null) return null;
      addLinks(hop, es(row['host']), es(row['btn']));
      await eRunAll<dynamic>(_parseRows(hop), (rawInner) async {
        final inner = eMap(rawInner);
        final innerHop = await _requestPage(es(inner['href']));
        if (innerHop != null) {
          addLinks(innerHop, es(inner['host']), es(inner['btn']));
        }
        return null;
      });
      return null;
    });
    final named = await eRunAll<Map<String, dynamic>>(found, (rawItem) async {
      final item = eMap(rawItem);
      final fileName = es(item['section']) == 'Fsl'
          ? await _fetchFileName(es(item['url']), '$_base/')
          : _nameFromUrl(es(item['url']));
      return <String, dynamic>{
        'url': es(item['url']),
        'quality': button['quality'],
        'size': button['size'],
        'fileName': '${fileName ?? ''} ${es(button['label'])}',
        'section': es(item['section']),
      };
    });
    return <Map<String, dynamic>>[
      for (final entry in named)
        if (entry != null) entry
    ];
  }

  // ---- file pages ----

  static bool _isDirectFileUrl(String url) {
    if (!RegExp(r'^https?://', caseSensitive: false).hasMatch(url)) return false;
    final host = url
        .replaceAll(RegExp(r'^https?://', caseSensitive: false), '')
        .split('/')[0]
        .toLowerCase();
    if (host.contains('fsl-cdn')) return true;
    final clean = url.split('?')[0].split('#')[0];
    final dot = clean.lastIndexOf('.');
    final ext = dot >= 0 ? clean.substring(dot + 1).toLowerCase() : '';
    return ext == 'mp4' || ext == 'mkv' || ext == 'webm';
  }

  static List<Map<String, String>> _directFileLinks(String html) {
    final out = <Map<String, String>>[];
    final seen = <String>{};
    for (final match in RegExp(r'<a\b[^>]*>', caseSensitive: false).allMatches(html)) {
      final openTag = match.group(0) ?? '';
      final href = _getAttr(openTag, 'href');
      if (!_isDirectFileUrl(href) || !seen.add(href)) continue;
      out.add(<String, String>{
        'url': href,
        'btn': _getAttr(openTag, 'data-btn').trim(),
      });
    }
    for (final match in RegExp(r'''https://fsl-cdn[^"'<>\s\\]+''').allMatches(html)) {
      final url = (match.group(0) ?? '').replaceAll('&amp;', '&');
      if (!seen.add(url)) continue;
      out.add(<String, String>{'url': url, 'btn': ''});
    }
    return out;
  }

  static List<Map<String, String>> _parseRows(String html) {
    final rows = <Map<String, String>>[];
    final pattern = RegExp(r'<a\b[^>]*class="[^"]*\bdlh-arow\b[^"]*"[^>]*>[\s\S]*?</a>');
    for (final match in pattern.allMatches(html)) {
      final whole = match.group(0) ?? '';
      final openTag = eSlice(whole, 0, whole.indexOf('>') + 1);
      final href = _getAttr(openTag, 'href');
      if (!href.startsWith('/file/')) continue;
      final host = _getAttr(openTag, 'data-host').toLowerCase();
      final text = _stripHtmlTags(whole);
      final skip = host.isNotEmpty
          ? host.startsWith('gphotos') || host.startsWith('telegram')
          : RegExp('TELEGRAM|GOOGLE|GP ', caseSensitive: false).hasMatch(text);
      if (skip) continue;
      var btn = _getAttr(openTag, 'data-btn').trim();
      if (btn.isEmpty) btn = host.isNotEmpty ? host : eSlice(text, 0, 24);
      if (btn.isEmpty) btn = 'Download';
      rows.add(<String, String>{'href': href, 'host': host, 'btn': btn});
      if (rows.length >= 6) break;
    }
    return rows;
  }

  static String _sectionLabel(
      String host, String rowBtn, String anchorBtn, int index) {
    if (host.contains('fsl')) return 'Fsl';
    if (host.contains('mp4')) return 'MP4';
    if (host.contains('oneclick')) {
      return index == 0
          ? 'Fast Cloud'
          : index == 1
              ? 'Super Fast'
              : 'Fast Cloud ${index + 1}';
    }
    if (host.contains('instantcloud')) return 'Fast Cloud';
    if (host.startsWith('mirror-')) {
      final name = host
          .replaceAll(RegExp(r'^mirror-'), '')
          .replaceAll(RegExp(r'[-_]?entry$'), '');
      return name.isEmpty
          ? name
          : '${name[0].toUpperCase()}${name.substring(1)}';
    }
    if (host.contains('xcloud')) return 'XCloud';
    if (anchorBtn.isNotEmpty) return eSlice(anchorBtn, 0, 24);
    if (host.isNotEmpty) return '${host[0].toUpperCase()}${host.substring(1)}';
    return eSlice(rowBtn.isNotEmpty ? rowBtn : 'Download', 0, 24);
  }

  static String? _nameFromUrl(String url) {
    final segment = url.split('?')[0].split('/').last;
    try {
      final decoded = Uri.decodeComponent(segment);
      return decoded.isEmpty ? null : decoded;
    } catch (_) {
      return segment.isEmpty ? null : segment;
    }
  }

  Future<String?> _fetchFileName(String url, String referer) async {
    // The original reads only the response headers with a GET; the sandbox's
    // request returns the whole body, so a HEAD keeps it from downloading the
    // video itself.
    final response = await eHttp(url, method: 'HEAD', headers: <String, String>{
      'User-Agent': _userAgent,
      'Accept': '*/*',
      'Referer': referer,
    });
    if (response.isEmpty) return _nameFromUrl(url);
    final disposition = _headerOf(response, 'content-disposition');
    if (disposition.isNotEmpty) {
      final encoded = RegExp(r"filename\*\s*=\s*utf-8''([^;]+)",
              caseSensitive: false)
          .firstMatch(disposition);
      if (encoded != null) {
        final raw = (encoded.group(1) ?? '').trim();
        try {
          return Uri.decodeComponent(raw);
        } catch (_) {
          return raw;
        }
      }
      final quoted =
          RegExp(r'filename\s*=\s*"([^"]+)"', caseSensitive: false).firstMatch(disposition) ??
              RegExp(r'filename\s*=\s*([^;]+)', caseSensitive: false).firstMatch(disposition);
      if (quoted != null) return (quoted.group(1) ?? '').trim();
    }
    return _nameFromUrl(url);
  }

  // ---- html helpers ----

  static String _getAttr(String tag, String name) {
    final match = RegExp('\\s$name="([^"]*)"').firstMatch(tag);
    return match == null
        ? ''
        : (match.group(1) ?? '').replaceAll('&amp;', '&');
  }

  // ---- result building ----

  static int _parseSizeToBytes(Object? text) {
    final match = RegExp(r'([\d.]+)\s*(gb|mb|kb)', caseSensitive: false)
        .firstMatch(es(text));
    if (match == null) return 0;
    final value = double.tryParse(match.group(1) ?? '');
    if (value == null) return 0;
    final unit = (match.group(2) ?? '').toLowerCase();
    final factor = unit == 'gb'
        ? 1073741824
        : unit == 'mb'
            ? 1048576
            : 1024;
    return (value * factor).round();
  }

  static String _formatBitrate(int bytes, int minutes) {
    if (bytes == 0 || minutes == 0) return '';
    return '${((bytes * 8) / (minutes * 60) / 1000000).toStringAsFixed(1)} Mbps';
  }

  static Map<String, String> _enrichMetadata(String src, String qualityStr,
      String serverLabel, String sizeStr, int sizeBytes, int runtimeMinutes) {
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
    final title = <String>['MovieLinkBD', qualityStr, sizeStr]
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
      _formatBitrate(sizeBytes, runtimeMinutes),
    ].where((part) => part.isNotEmpty).join(bullet);
    final techLine = <String>[bit10Tag, dvTag, hdrTag, codec, audio, sizeStr]
        .where((part) => part.isNotEmpty)
        .join(bullet);
    return <String, String>{
      'title': title,
      'quality': <String>[langLine, sourceLine, techLine]
          .where((part) => part.isNotEmpty)
          .join('\n'),
    };
  }

  List<EStream> _toStreams(List<dynamic> sources, int runtimeMinutes) {
    final seen = <String>{};
    const qualityRank = <String, int>{'2160p': 3, '1080p': 2, '720p': 1};
    final kept = <Map<String, dynamic>>[];
    for (final raw in sources) {
      final source = eMap(raw);
      final url = es(source['url']);
      if (url.isEmpty || seen.contains(url)) continue;
      final rawQuality = es(source['quality']).toLowerCase();
      String? quality;
      if (RegExp('2160|4k').hasMatch(rawQuality)) {
        quality = '2160p';
      } else if (rawQuality.contains('1080')) {
        quality = '1080p';
      } else if (rawQuality.contains('720')) {
        quality = '720p';
      }
      if (quality == null) continue;
      seen.add(url);
      final sizeBytes = _parseSizeToBytes(source['size']);
      kept.add(<String, dynamic>{
        'index': kept.length,
        'url': url,
        'quality': quality,
        'bytes': sizeBytes,
        'meta': _enrichMetadata(
          '${es(source['fileName'])} $quality'.toLowerCase(),
          quality,
          es(source['section']).isNotEmpty ? es(source['section']) : 'Download',
          es(source['size']),
          sizeBytes,
          runtimeMinutes,
        ),
      });
    }
    kept.sort((a, b) {
      final byQuality = (qualityRank[b['quality']] ?? 0) -
          (qualityRank[a['quality']] ?? 0);
      if (byQuality != 0) return byQuality;
      final byBytes = eInt(b['bytes']) - eInt(a['bytes']);
      return byBytes != 0 ? byBytes : eInt(a['index']) - eInt(b['index']);
    });
    return <EStream>[
      for (final entry in kept)
        EStream(
          url: es(entry['url']),
          label: es(eMap(entry['meta'])['title']),
          quality: es(eMap(entry['meta'])['quality']),
          headers: <String, String>{
            'User-Agent': _userAgent,
            'Referer': '$_base/',
          },
        )
    ];
  }
}
