// ShowBox, ported from the Eclipsia CloudStream source `pynvix.js`.
//
// Calls the ShowBox id-mapping proxy with a user token, keeps the ShowBox
// quality links and also walks the FebBox share page for direct file urls.
// Tokens are normally entered in the provider settings; BuckMe has no such
// screen, so with the shipped defaults there is no token and nothing is
// queried (the same result as the JS with an empty SCRAPER_SETTINGS).

import 'dart:convert';

import 'eclipsia_framework.dart';

class PynvixSource extends ESiteSource {
  @override
  String get id => 'pynvix';

  @override
  String get name => 'Pynvix.';

  @override
  String get siteUrl => 'https://www.febbox.com';

  static const String _baseUrl =
      'https://id-mapping-api-showbox-proxy.hf.space/api/media';
  static const String _userAgent =
      'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 '
      '(KHTML, like Gecko) Chrome/157.0.0.0 Safari/537.36';
  static const List<String> _servers = <String>['ShowBox', 'FebBox'];
  static const Map<String, String> _qualityKeys = <String, String>{
    '4K': 'show4k',
    '1080p': 'show1080p',
    '720p': 'show720p',
    'Original': 'showOriginal',
  };
  static const Map<String, String> _proxyHeaders = <String, String>{
    'User-Agent': _userAgent,
    'Accept': 'application/json',
    'Accept-Language': 'en-US,en;q=0.9',
    'Content-Type': 'application/json',
  };

  /// The defaults of the original `onSettings` screen (all resolutions on).
  static const Map<String, dynamic> _settings = <String, dynamic>{
    'show4k': true,
    'show1080p': true,
    'show720p': true,
    'showOriginal': true,
  };

  @override
  Future<List<EStream>> streams(EQuery q) => guard(() async {
        var mediaType = q.mediaType.toLowerCase().trim();
        if (mediaType == 'series' ||
            mediaType == 'show' ||
            mediaType == 'other') {
          mediaType = 'tv';
        }
        final query = _buildQuery(q, mediaType);
        if (query == null) return const <EStream>[];

        final result = await _fetchProxy(query);
        if (result == null) return const <EStream>[];
        final streams = _showboxStreams(result['data']);
        final data = eMap(result['data']);
        dynamic showboxId = eTruthy(data['id'])
            ? data['id']
            : (eTruthy(data['mid']) ? data['mid'] : null);
        if (showboxId == null) {
          final nested = eMap(data['data']);
          showboxId = eTruthy(nested['id'])
              ? nested['id']
              : (eTruthy(nested['mid']) ? nested['mid'] : null);
        }
        final direct = showboxId != null
            ? await _shareStreams(showboxId, query, es(result['token']))
            : const <Map<String, dynamic>>[];

        final seen = <String>{};
        final out = <EStream>[];
        for (final stream in <Map<String, dynamic>>[...streams, ...direct]) {
          final url = es(stream['url']);
          if (url.isEmpty || !seen.add(url)) continue;
          final headers = <String, String>{};
          for (final entry in eMap(stream['headers']).entries) {
            headers[es(entry.key)] = es(entry.value);
          }
          out.add(EStream(
            url: url,
            label: es(stream['name']),
            quality: es(stream['quality']),
            headers: headers,
          ));
        }
        return out;
      });

  // ---- settings ----

  static bool _qualityEnabled(String quality) {
    final key = _qualityKeys[quality];
    if (key == null) return false;
    final value = _settings[key];
    return !(value == false || value == 'false');
  }

  static List<String> _readTokens() {
    final raw = <String>[];
    if (eTruthy(_settings['uiToken'])) raw.add(es(_settings['uiToken']));
    if (eTruthy(_settings['uiTokens'])) raw.add(es(_settings['uiTokens']));
    final parts = raw.join(',').split(RegExp(r'[,\n]+'));
    final seen = <String>{};
    final out = <String>[];
    for (final part in parts) {
      final token = _parseToken(part);
      if (token.isEmpty || !seen.add('t_$token')) continue;
      out.add(token);
    }
    return out;
  }

  static Map<String, dynamic>? _buildQuery(EQuery q, String mediaType) {
    final id = q.tmdbId.trim();
    if (mediaType != 'movie' && mediaType != 'tv') return null;
    if (!RegExp(r'^\d+$').hasMatch(id) || eInt(id) <= 0) return null;
    final isTv = mediaType == 'tv';
    if (isTv && (q.season < 1 || q.episode < 1)) return null;
    final tokens = _readTokens();
    if (tokens.isEmpty) return null;
    final apiBase = es(_settings['apiBase']);
    return <String, dynamic>{
      'id': q.tmdbId,
      'isTv': isTv,
      'season': q.season,
      'episode': q.episode,
      'tokens': tokens,
      'apiBase': apiBase.isNotEmpty ? apiBase : _baseUrl,
    };
  }

  // ---- token parsing (the FebBox token is base64 + 3DES) ----

  static const String _base64Alphabet =
      'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/';

  static List<int>? _decodeBase64(String text) {
    final body = text.replaceAll(RegExp(r'\s+'), '').replaceAll(RegExp(r'=+$'), '');
    if (body.length % 4 == 1) return null;
    final bytes = <int>[];
    var bits = 0;
    var value = 0;
    for (var i = 0; i < body.length; i++) {
      final index = _base64Alphabet.indexOf(body[i]);
      if (index < 0) return null;
      value = (value << 6) | index;
      bits += 6;
      if (bits >= 8) {
        bits -= 8;
        bytes.add((value >> bits) & 255);
        value = value & ((1 << bits) - 1);
      }
    }
    return bytes;
  }

  static String _toUtf8(List<int> bytes) => utf8.decode(bytes);

  static List<int> _asciiBytes(String text) =>
      [for (var i = 0; i < text.length; i++) text.codeUnitAt(i) & 255];

  static List<int> _table(String text) {
    final parts = text.split(' ');
    return [for (final part in parts) int.tryParse(part) ?? 0];
  }

  static List<int> _permute(List<int> bits, List<int> map) =>
      [for (final index in map) bits[index - 1]];

  static List<int> _toBits(List<int> bytes) {
    final out = <int>[];
    for (final byte in bytes) {
      for (var j = 7; j >= 0; j--) {
        out.add((byte >> j) & 1);
      }
    }
    return out;
  }

  static List<int> _fromBits(List<int> bits) {
    final out = <int>[];
    for (var i = 0; i + 7 < bits.length; i += 8) {
      var value = 0;
      for (var j = 0; j < 8; j++) {
        value = (value << 1) | bits[i + j];
      }
      out.add(value);
    }
    return out;
  }

  static List<List<int>> _subkeys(List<int> keyBytes) {
    final pc1 = _table(
        '57 49 41 33 25 17 9 1 58 50 42 34 26 18 10 2 59 51 43 35 27 19 11 3 60 52 44 36 63 55 47 39 31 23 15 7 62 54 46 38 30 22 14 6 61 53 45 37 29 21 13 5 28 20 12 4');
    final pc2 = _table(
        '14 17 11 24 1 5 3 28 15 6 21 10 23 19 12 4 26 8 16 7 27 20 13 2 41 52 31 37 47 55 30 40 51 45 33 48 44 49 39 56 34 53 46 42 50 36 29 32');
    final shifts = _table('1 1 2 2 2 2 2 2 1 2 2 2 2 2 2 1');
    final permuted = _permute(_toBits(keyBytes), pc1);
    final left = permuted.sublist(0, 28);
    final right = permuted.sublist(28);
    final keys = <List<int>>[];
    for (var i = 0; i < 16; i++) {
      for (var s = 0; s < shifts[i]; s++) {
        left.add(left.removeAt(0));
        right.add(right.removeAt(0));
      }
      keys.add(_permute(<int>[...left, ...right], pc2));
    }
    return keys;
  }

  static List<int> _desBlock(List<int> block, List<List<int>> keys) {
    final ip = _table(
        '58 50 42 34 26 18 10 2 60 52 44 36 28 20 12 4 62 54 46 38 30 22 14 6 64 56 48 40 32 24 16 8 57 49 41 33 25 17 9 1 59 51 43 35 27 19 11 3 61 53 45 37 29 21 13 5 63 55 47 39 31 23 15 7');
    final fp = _table(
        '40 8 48 16 56 24 64 32 39 7 47 15 55 23 63 31 38 6 46 14 54 22 62 30 37 5 45 13 53 21 61 29 36 4 44 12 52 20 60 28 35 3 43 11 51 19 59 27 34 2 42 10 50 18 58 26 33 1 41 9 49 17 57 25');
    final expand = _table(
        '32 1 2 3 4 5 4 5 6 7 8 9 8 9 10 11 12 13 12 13 14 15 16 17 16 17 18 19 20 21 20 21 22 23 24 25 24 25 26 27 28 29 28 29 30 31 32 1');
    final mix = _table(
        '16 7 20 21 29 12 28 17 1 15 23 26 5 18 31 10 2 8 24 14 32 27 3 9 19 13 30 6 22 11 4 25');
    final boxes = <List<int>>[
      _table(
          '14 4 13 1 2 15 11 8 3 10 6 12 5 9 0 7 0 15 7 4 14 2 13 1 10 6 12 11 9 5 3 8 4 1 14 8 13 6 2 11 15 12 9 7 3 10 5 0 15 12 8 2 4 9 1 7 5 11 3 14 10 0 6 13'),
      _table(
          '15 1 8 14 6 11 3 4 9 7 2 13 12 0 5 10 3 13 4 7 15 2 8 14 12 0 1 10 6 9 11 5 0 14 7 11 10 4 13 1 5 8 12 6 9 3 2 15 13 8 10 1 3 15 4 2 11 6 7 12 0 5 14 9'),
      _table(
          '10 0 9 14 6 3 15 5 1 13 12 7 11 4 2 8 13 7 0 9 3 4 6 10 2 8 5 14 12 11 15 1 13 6 4 9 8 15 3 0 11 1 2 12 5 10 14 7 1 10 13 0 6 9 8 7 4 15 14 3 11 5 2 12'),
      _table(
          '7 13 14 3 0 6 9 10 1 2 8 5 11 12 4 15 13 8 11 5 6 15 0 3 4 7 2 12 1 10 14 9 10 6 9 0 12 11 7 13 15 1 3 14 5 2 8 4 3 15 0 6 10 1 13 8 9 4 5 11 12 7 2 14'),
      _table(
          '2 12 4 1 7 10 11 6 8 5 3 15 13 0 14 9 14 11 2 12 4 7 13 1 5 0 15 10 3 9 8 6 4 2 1 11 10 13 7 8 15 9 12 5 6 3 0 14 11 8 12 7 1 14 2 13 6 15 0 9 10 4 5 3'),
      _table(
          '12 1 10 15 9 2 6 8 0 13 3 4 14 7 5 11 10 15 4 2 7 12 9 5 6 1 13 14 0 11 3 8 9 14 15 5 2 8 12 3 7 0 4 10 1 13 11 6 4 3 2 12 9 5 15 10 11 14 1 7 6 0 8 13'),
      _table(
          '4 11 2 14 15 0 8 13 3 12 9 7 5 10 6 1 13 0 11 7 4 9 1 10 14 3 5 12 2 15 8 6 1 4 11 13 12 3 7 14 10 15 6 8 0 5 9 2 6 11 13 8 1 4 10 7 9 5 0 15 14 2 3 12'),
      _table(
          '13 2 8 4 6 15 11 1 10 9 3 14 5 0 12 7 1 15 13 8 10 3 7 4 12 5 6 11 0 14 9 2 7 11 4 1 9 12 14 2 0 6 10 13 15 3 5 8 2 1 14 7 4 10 8 13 15 12 9 0 3 5 6 11'),
    ];
    final state = _permute(block, ip);
    var left = state.sublist(0, 32);
    var right = state.sublist(32);
    for (var round = 0; round < 16; round++) {
      final mixed = _permute(right, expand);
      for (var i = 0; i < 48; i++) {
        mixed[i] ^= keys[round][i];
      }
      var out = <int>[];
      for (var box = 0; box < 8; box++) {
        final row = (mixed[box * 6] << 1) | mixed[box * 6 + 5];
        final column = (mixed[box * 6 + 1] << 3) |
            (mixed[box * 6 + 2] << 2) |
            (mixed[box * 6 + 3] << 1) |
            mixed[box * 6 + 4];
        final value = boxes[box][row * 16 + column];
        for (var j = 3; j >= 0; j--) {
          out.add((value >> j) & 1);
        }
      }
      out = _permute(out, mix);
      final next = <int>[];
      for (var i = 0; i < 32; i++) {
        next.add(left[i] ^ out[i]);
      }
      left = right;
      right = next;
    }
    return _permute(<int>[...right, ...left], fp);
  }

  static List<int>? _tripleDesDecrypt(
      List<int> cipher, List<int> key, List<int> iv) {
    final k1 = _subkeys(key.sublist(0, 8));
    final k2 = _subkeys(key.sublist(8, 16));
    final k3 = _subkeys(key.sublist(16, 24));
    final reversed1 = k1.reversed.toList();
    final reversed3 = k3.reversed.toList();
    var previous = List<int>.from(iv);
    final plain = <int>[];
    if (cipher.length % 8 != 0) return null;
    for (var i = 0; i < cipher.length; i += 8) {
      final block = cipher.sublist(i, i + 8);
      var step = _fromBits(_desBlock(_toBits(block), reversed3));
      step = _fromBits(_desBlock(_toBits(step), k2));
      step = _fromBits(_desBlock(_toBits(step), reversed1));
      for (var j = 0; j < 8; j++) {
        plain.add(step[j] ^ previous[j]);
      }
      previous = block;
    }
    return plain;
  }

  static String _parseToken(String raw) {
    final token = raw.trim();
    if (token.isEmpty) return '';
    if (!token.startsWith('eyJ')) return token;
    try {
      final parsed = jsonDecode(_toUtf8(_decodeBase64(token)!));
      if (parsed is Map && eTruthy(parsed['encrypt_data'])) {
        final cipher = _decodeBase64(es(parsed['encrypt_data']));
        final plain = cipher == null
            ? null
            : _tripleDesDecrypt(cipher, _asciiBytes('123d6cedf626dy54233aa1w6'),
                _asciiBytes('wEiphTn!'));
        if (plain != null) {
          var dataBytes = plain;
          final pad = dataBytes.isNotEmpty ? dataBytes.last : 0;
          if (pad >= 1 && pad <= 8 && pad <= dataBytes.length) {
            dataBytes = dataBytes.sublist(0, dataBytes.length - pad);
          }
          final data = jsonDecode(_toUtf8(dataBytes));
          if (data is Map && eTruthy(data['uid'])) return es(data['uid']);
        }
      }
      return token;
    } catch (_) {
      return token;
    }
  }

  // ---- proxy and FebBox ----

  static Future<Map<String, dynamic>?> _probe(String url, String token) async {
    final headers = Map<String, String>.from(_proxyHeaders);
    headers['X-FebBox-Token'] = token;
    final response = await eHttp(url, headers: headers);
    if (response.isEmpty) {
      return <String, dynamic>{'state': 'skip', 'dead': true};
    }
    final status = eInt(response['status']);
    if (status >= 200 && status < 300) {
      final body = eHttpBody(response);
      if (body.trim().isEmpty) return <String, dynamic>{'state': 'skip'};
      try {
        final data = jsonDecode(body);
        return <String, dynamic>{
          'state': 'ok',
          'data': data,
          'token': token,
        };
      } catch (_) {
        return <String, dynamic>{'state': 'skip'};
      }
    }
    if (status == 401 || status == 403 || status == 429) {
      return <String, dynamic>{'state': 'skip'};
    }
    return <String, dynamic>{'state': 'stop'};
  }

  static Future<Map<String, dynamic>?> _fetchProxy(
      Map<String, dynamic> query) async {
    final isTv = eTruthy(query['isTv']);
    final season = eInt(query['season']);
    final episode = eInt(query['episode']);
    final url = isTv && season > 0 && episode > 0
        ? '${es(query['apiBase'])}/tv/${es(query['id'])}/$season/$episode'
        : '${es(query['apiBase'])}/movie/${es(query['id'])}';
    final tokens = eList(query['tokens']).map(es).toList();

    Future<Map<String, dynamic>?> next(int i) async {
      if (i >= tokens.length) return null;
      final result = await _probe(url, tokens[i]);
      if (result == null) return null;
      if (result['state'] == 'ok') return result;
      if (result['state'] == 'stop') return null;
      if (result['dead'] == true && i == 0) return null;
      return next(i + 1);
    }

    return next(0);
  }

  static Future<dynamic> _readJson(String url,
          [Map<String, String>? headers]) =>
      eFetchJson(url, headers: headers);

  static String _decode(String text) => text
      .replaceAll('&quot;', '"')
      .replaceAll(RegExp(r'&#0?39;'), "'")
      .replaceAll('&lt;', '<')
      .replaceAll('&gt;', '>')
      .replaceAll('&amp;', '&');

  static String _escapeRegExp(String text) =>
      text.replaceAllMapped(RegExp(r'[.*+?^${}()|[\]\\]'),
          (match) => '\\${match[0]}');

  static String _attrOf(String tag, String name) {
    final pattern = RegExp(
        "(?:^|\\s)${_escapeRegExp(name)}\\s*=\\s*(?:\"([^\"]*)\"|'([^']*)')",
        caseSensitive: false);
    final match = pattern.firstMatch(tag);
    if (match == null) return '';
    return _decode(match.group(1) ?? match.group(2) ?? '');
  }

  static int _closeOf(String html, String tag, int from) {
    final pattern = RegExp('<(/?)$tag\\b[^>]*>', caseSensitive: false);
    var depth = 1;
    for (final match in pattern.allMatches(html)) {
      if (match.start < from) continue;
      if ((match.group(1) ?? '').isNotEmpty) {
        depth--;
        if (depth == 0) return match.start;
      } else if (!match.group(0)!.endsWith('/>')) {
        depth++;
      }
    }
    return html.length;
  }

  static List<Map<String, String>> _byClass(
      String html, String name, String tag) {
    final pattern = RegExp(
        '<($tag)\\b[^>]*\\sclass\\s*=\\s*["\'](?:[^"\']*\\s)?$name(?:\\s[^"\']*)?["\'][^>]*>',
        caseSensitive: false);
    final out = <Map<String, String>>[];
    for (final open in pattern.allMatches(html)) {
      final start = open.end;
      out.add(<String, String>{
        'open': open.group(0)!,
        'inner': html.substring(
            start, _closeOf(html, open.group(1)!.toLowerCase(), start)),
      });
    }
    return out;
  }

  static String _textOf(String html) =>
      _decode(html.replaceAll(RegExp(r'<[^>]*>'), ''));

  static String _qualityOf(String label) {
    if (label.isEmpty) return 'Unknown';
    final upper = label.toUpperCase();
    if (upper == 'ORG' || upper == 'ORIGINAL') return 'Original';
    if (upper == '4K' || upper == '2160P') return '4K';
    if (upper == '1440P' || upper == '2K') return '1440p';
    if (upper == '1080P' || upper == 'FHD') return '1080p';
    if (upper == '720P' || upper == 'HD') return '720p';
    if (upper == '480P' || upper == 'SD') return '480p';
    if (upper == '360P') return '360p';
    if (upper == '240P') return '240p';
    final match = RegExp(r'(\d{3,4})[pP]?').firstMatch(label);
    if (match == null) return 'Unknown';
    final height = eInt(match.group(1));
    if (height >= 2160) return '4K';
    if (height >= 1440) return '1440p';
    if (height >= 1080) return '1080p';
    if (height >= 720) return '720p';
    if (height >= 480) return '480p';
    if (height >= 360) return '360p';
    return '240p';
  }

  static String _sizeLabel(dynamic size) {
    if (!eTruthy(size)) return 'Unknown';
    if (size is String && RegExp(r'GB|MB|KB').hasMatch(size)) return size;
    if (size is num) {
      final gb = size / (1024 * 1024 * 1024);
      if (gb >= 1) return '${gb.toStringAsFixed(2)} GB';
      return '${(size / (1024 * 1024)).toStringAsFixed(2)} MB';
    }
    return es(size);
  }

  static String _pad(dynamic value) {
    final text = es(value);
    return text.length < 2 ? '0$text' : text;
  }

  static Future<List<Map<String, dynamic>>> _gather(
      List<dynamic> files, String shareKey, String cookie) async {
    final replies = await eRunAll<List<Map<String, dynamic>>>(
        files.take(6).toList(),
        (file) => _fileStreams(eMap(file), shareKey, cookie));
    final out = <Map<String, dynamic>>[];
    for (final reply in replies) {
      if (reply != null) out.addAll(reply);
    }
    return out;
  }

  static Future<List<Map<String, dynamic>>> _fileStreams(
      Map<String, dynamic> file, String shareKey, String cookie) async {
    const headers = <String, String>{
      'Accept': '*/*',
      'Accept-Language': 'en-US,en;q=0.8',
      'Referer': 'https://www.febbox.com/',
      'User-Agent': _userAgent,
    };
    final data = await _readJson(
        'https://www.febbox.com/console/video_quality_list?fid=${es(file['fid'])}&share_key=$shareKey',
        <String, String>{'Cookie': cookie});
    final dataMap = eMap(data);
    if (!eTruthy(dataMap['html'])) return <Map<String, dynamic>>[];
    final found = _byClass(es(dataMap['html']), 'file_quality', 'div');
    final streams = <Map<String, dynamic>>[];
    for (final node in found) {
      final url = _attrOf(node['open']!, 'data-url');
      if (url.isEmpty) continue;
      final quality = _qualityOf(_attrOf(node['open']!, 'data-quality'));
      if (!_qualityEnabled(quality)) continue;
      final sizeNodes = _byClass(node['inner']!, 'size', '[a-z0-9]+');
      final sizeText =
          sizeNodes.map((n) => _textOf(n['inner']!)).join().trim();
      streams.add(<String, dynamic>{
        'name': '${_servers[1]} \u2022  $quality',
        'title': '${_servers[1]} \u2022  $quality',
        'url': url,
        'quality': quality,
        'size': sizeText.isNotEmpty
            ? sizeText
            : (eTruthy(file['file_size']) ? es(file['file_size']) : 'Unknown'),
        'headers': headers,
      });
    }
    return streams;
  }

  static Future<List<Map<String, dynamic>>> _shareStreams(
      dynamic showboxId, Map<String, dynamic> query, String token) async {
    final isTv = eTruthy(query['isTv']);
    final shareUrl =
        'https://www.febbox.com/mbp/to_share_page?box_type=${isTv ? 2 : 1}'
        '&mid=${es(showboxId)}&json=1';
    final cookie = token.startsWith('ui=') ? token : 'ui=$token';
    final share = await _readJson(shareUrl);
    final shareMap = eMap(share);
    if (shareMap['code'] != 1 || shareMap['data'] == null) {
      return <Map<String, dynamic>>[];
    }
    final shareData = eMap(shareMap['data']);
    final link = eTruthy(shareData['share_link'])
        ? es(shareData['share_link'])
        : es(shareData['shareLink']);
    final linkPattern =
        RegExp(r'^[a-z][a-z0-9+.\-]*:\/\/[^\/]*', caseSensitive: false);
    if (link.isEmpty || !linkPattern.hasMatch(link)) {
      return <Map<String, dynamic>>[];
    }
    final key = link
        .replaceFirst(linkPattern, '')
        .replaceFirst(RegExp(r'[?#].*$'), '')
        .split('/')
        .last;
    if (key.isEmpty) return <Map<String, dynamic>>[];
    final list = await _readJson(
        'https://www.febbox.com/file/file_share_list?share_key=$key',
        const <String, String>{'Accept-Language': 'en'});
    final listMap = eMap(list);
    final fileListRaw =
        listMap['data'] is Map ? eMap(listMap['data'])['file_list'] : null;
    if (listMap['code'] != 1 ||
        listMap['data'] == null ||
        !eTruthy(fileListRaw)) {
      return <Map<String, dynamic>>[];
    }
    final fileList = eList(fileListRaw);
    if (!isTv) return _gather(fileList, key, cookie);

    Map<String, dynamic>? folder;
    for (final raw in fileList) {
      final item = eMap(raw);
      final name = es(item['file_name']).toLowerCase();
      if (name.isNotEmpty && name == 'season ${eInt(query['season'])}') {
        folder = item;
        break;
      }
    }
    if (folder == null) return <Map<String, dynamic>>[];
    final episodes = await _readJson(
        'https://www.febbox.com/file/file_share_list?share_key=$key'
        '&parent_id=${es(folder['fid'])}&page=1',
        const <String, String>{'Accept-Language': 'en'});
    final episodesMap = eMap(episodes);
    final episodeListRaw = episodesMap['data'] is Map
        ? eMap(episodesMap['data'])['file_list']
        : null;
    if (episodesMap['code'] != 1 ||
        episodesMap['data'] == null ||
        !eTruthy(episodeListRaw)) {
      return <Map<String, dynamic>>[];
    }
    final episodeList = eList(episodeListRaw);
    final season = eInt(query['season']);
    final episode = eInt(query['episode']);
    final first = 's${_pad(season)}e${_pad(episode)}';
    final second = 's${season}e$episode';
    final files = <Map<String, dynamic>>[];
    for (final raw in episodeList) {
      final item = eMap(raw);
      final name = es(item['file_name']).toLowerCase();
      if (name.isEmpty) continue;
      if (name.contains(first) || name.contains(second)) files.add(item);
    }
    return _gather(files, key, cookie);
  }

  static List<Map<String, dynamic>> _showboxStreams(dynamic data) {
    final streams = <Map<String, dynamic>>[];
    final dataMap = eMap(data);
    if (dataMap['success'] != true) return streams;
    final versionsRaw = dataMap['versions'];
    if (versionsRaw is! List || versionsRaw.isEmpty) return streams;
    final versions = versionsRaw;
    for (var i = 0; i < versions.length; i++) {
      final version = eMap(versions[i]);
      final linksRaw = version['links'];
      if (linksRaw is! List) continue;
      for (final raw in linksRaw) {
        final link = eMap(raw);
        if (!eTruthy(link['url'])) continue;
        final quality = _qualityOf(eTruthy(link['quality'])
            ? es(link['quality'])
            : 'Unknown');
        if (!_qualityEnabled(quality)) continue;
        var label = _servers[0];
        if (versions.length > 1) label += ' V${i + 1}';
        label += ' $quality';
        streams.add(<String, dynamic>{
          'name': label,
          'title': label,
          'url': link['url'],
          'quality': quality,
          'size': _sizeLabel(eTruthy(link['size'])
              ? link['size']
              : (eTruthy(version['size']) ? version['size'] : 'Unknown')),
        });
      }
    }
    return streams;
  }
}
