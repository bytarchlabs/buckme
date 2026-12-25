// MoviesDrive, ported from the Eclipsia CloudStream source `vornix.js`.
//
// Searches MoviesDrive by IMDB id (falling back to the title), opens the post,
// reads the heading blocks that name a 1080p/2160p release, follows each host
// link through HubCloud and keeps the FSL and Pixeldrain files, ranked by
// quality, then provider, then size.

import 'dart:convert';

import 'eclipsia_framework.dart';

class VornixSource extends ESiteSource {
  @override
  String get id => 'vornix';

  @override
  String get name => 'Vornix.';

  @override
  String get siteUrl => 'https://new5.moviesdrive.cyou';

  @override
  Future<List<EStream>> streams(EQuery query) =>
      guard(() => _VornixRun(query.mediaType).run(query));
}

// ---- shared constants ----

const String _provider = 'MoviesDrive';
const String _defaultBaseUrl = 'https://new5.moviesdrive.cyou';
const String _configUrl = 'https://cdn.eclipsia.dpdns.org/config.json';
const String _userAgent = 'Mozilla/5.0 (Windows NT 10.0; Win64; x64) '
    'AppleWebKit/537.36 (KHTML, like Gecko) Chrome/157.0.0.0 Safari/537.36';
const String _playUserAgent = 'Mozilla/5.0 (Windows NT 10.0; Win64; x64) '
    'AppleWebKit/537.36 (KHTML, like Gecko) Chrome/157.0.0.0 Safari/537.36';
const Map<String, String> _headers = <String, String>{
  'User-Agent': _userAgent,
  'Accept': 'text/html,application/xhtml+xml,application/xml;q=0.9,'
      'image/avif,image/webp,image/apng,*/*;q=0.8',
};

// ---- query ----

class _VornixQuery {
  const _VornixQuery({
    required this.tmdbId,
    required this.mediaType,
    this.season,
    this.episode,
  });

  final String tmdbId;
  final String mediaType;
  final int? season;
  final int? episode;
}

// ---- results ----

class _Candidate {
  const _Candidate({
    required this.name,
    required this.url,
    required this.quality,
    required this.size,
    required this.headers,
  });

  final String name;
  final String url;
  final String quality;
  final String size;
  final Map<String, String> headers;
}

class _Reply {
  const _Reply(this.status, this.text);

  final int status;
  final String text;

  bool get ok => status >= 200 && status < 300;
}

class _HubPage {
  const _HubPage(this.url, this.html);

  final String url;
  final String html;
}

class _UrlParts {
  const _UrlParts(this.protocol, this.host);

  final String protocol;
  final String host;
}

// ---- the run ----

class _VornixRun {
  _VornixRun(String mediaType) : _mediaType = _normalizeType(mediaType);

  final String _mediaType;
  String _baseUrl = _defaultBaseUrl;

  static String _normalizeType(String mediaType) {
    final type = mediaType.trim().toLowerCase();
    if (type == 'series' || type == 'show' || type == 'other') return 'tv';
    return type;
  }

  Future<List<EStream>> run(EQuery request) async {
    final query = _buildQuery(request);
    if (query == null) return const <EStream>[];

    final pair = await eRunAll<dynamic>(<String>['base', 'tmdb'], (raw) async {
      if (es(raw) == 'base') return _fetchBaseUrl();
      return _fetchTmdb(query);
    });

    final base = pair.isEmpty ? null : pair[0];
    if (eTruthy(base)) _baseUrl = es(base);

    final tmdb = pair.length > 1 ? eMap(pair[1]) : <String, dynamic>{};
    if (tmdb.isEmpty) return const <EStream>[];

    final external = eMap(tmdb['external_ids']);
    final imdbId = external['imdb_id'] == null ? '' : es(external['imdb_id']);
    final title =
        es(tmdb['title']).isNotEmpty ? es(tmdb['title']) : es(tmdb['name']);
    if (title.isEmpty) return const <EStream>[];

    final post = await _findPost(imdbId, title, query);
    if (post == null || post['permalink'] is! String) return const <EStream>[];
    final permalink = es(post['permalink']);
    final postUrl =
        permalink.startsWith('http') ? permalink : '$_baseUrl$permalink';

    final page = await _load(postUrl, _headers);
    if (page == null) return const <EStream>[];

    final candidates = _mediaType == 'movie'
        ? await _movieStreams(page.text, postUrl)
        : await _seriesStreams(page.text, query);

    final ranked = _rankAndTrim(_dedupe(candidates));
    return <EStream>[
      for (final item in ranked)
        EStream(
          url: item.url,
          label: item.name,
          quality: item.quality,
          headers: item.headers,
        ),
    ];
  }

  _VornixQuery? _buildQuery(EQuery request) {
    if (_mediaType != 'movie' && _mediaType != 'tv') return null;
    if (!RegExp(r'^\d+$').hasMatch(request.tmdbId)) return null;
    if (_mediaType == 'movie') {
      return _VornixQuery(
          tmdbId: request.tmdbId, mediaType: 'movie');
    }
    if (!RegExp(r'^\d+$').hasMatch(es(request.season)) ||
        !RegExp(r'^\d+$').hasMatch(es(request.episode))) {
      return null;
    }
    return _VornixQuery(
      tmdbId: request.tmdbId,
      mediaType: 'tv',
      season: request.season,
      episode: request.episode,
    );
  }

  Future<Map<String, dynamic>> _fetchTmdb(_VornixQuery query) =>
      eTmdb('/${query.mediaType}/${query.tmdbId}', <String, String>{
        'append_to_response': 'external_ids',
      });

  // ---- network ----

  Future<_Reply?> _load(String url, Map<String, String> headers) async {
    final response = await eHttp(url, headers: headers);
    if (response.isEmpty) return null;
    return _Reply(eInt(response['status']), eHttpBody(response));
  }

  Future<dynamic> _fetchJson(
      String url, Map<String, String> headers, bool strict) async {
    final reply = await _load(url, headers);
    if (reply == null) return null;
    if (strict && !reply.ok) return null;
    try {
      return jsonDecode(reply.text);
    } catch (_) {
      return null;
    }
  }

  Map<String, String> _withReferer(String referer) => <String, String>{
        'User-Agent': _headers['User-Agent']!,
        'Accept': _headers['Accept']!,
        'Referer': referer,
      };

  // ---- base url discovery ----

  Future<String?> _fetchBaseUrl() async {
    final data = await _fetchJson(
        _configUrl,
        <String, String>{
          'User-Agent': _headers['User-Agent']!,
          'Accept': 'application/json',
        },
        true);
    if (data is! Map) return null;
    final config = eMap(data);
    for (final key in config.keys) {
      final normalized =
          key.toLowerCase().replaceAll(RegExp(r'[^a-z0-9]+'), '');
      if (!normalized.contains('moviesdrive')) continue;
      final base = _pickBaseUrl(config[key]);
      if (base != null) return base;
    }
    return null;
  }

  static String? _pickBaseUrl(Object? value) {
    Object? candidate = value;
    if (candidate is Map) {
      final map = eMap(candidate);
      candidate = eTruthy(map['base_url'])
          ? map['base_url']
          : eTruthy(map['baseUrl'])
              ? map['baseUrl']
              : map['url'];
    }
    if (candidate is! String) return null;
    if (!RegExp(r'^https?://[^/\s]+', caseSensitive: false)
        .hasMatch(candidate)) {
      return null;
    }
    return candidate.replaceAll(RegExp(r'/+$'), '');
  }

  // ---- js-shaped list helpers ----

  static List<T> _flatten<T>(List<List<T>?> lists) {
    final out = <T>[];
    for (final list in lists) {
      if (list == null) continue;
      out.addAll(list);
    }
    return out;
  }

  static List<String> _unique(List<String> list) {
    final seen = <String>{};
    final out = <String>[];
    for (final item in list) {
      if (!seen.add(item)) continue;
      out.add(item);
    }
    return out;
  }

  static List<_Candidate> _dedupe(List<_Candidate> streams) {
    final seen = <String>{};
    final out = <_Candidate>[];
    for (final stream in streams) {
      final url = stream.url;
      if (url.isEmpty) continue;
      if (!RegExp(r'^https?://', caseSensitive: false).hasMatch(url)) continue;
      if (!seen.add(url)) continue;
      out.add(stream);
    }
    return out;
  }

  static List<T> _sortBy<T>(List<T> list, int Function(T a, T b) compare) {
    final slots = <MapEntry<int, T>>[
      for (var i = 0; i < list.length; i++) MapEntry(i, list[i]),
    ];
    slots.sort((a, b) {
      final result = compare(a.value, b.value);
      return result != 0 ? result : a.key - b.key;
    });
    return <T>[for (final slot in slots) slot.value];
  }

  static double _parseFloat(String text) {
    final match = RegExp(r'^[+-]?(?:\d+\.?\d*|\.\d+)(?:[eE][+-]?\d+)?')
        .firstMatch(text.trim());
    if (match == null) return 0;
    return double.tryParse(match.group(0)!) ?? 0;
  }

  static double _toGB(String size) {
    if (size.isEmpty) return 0;
    final match = RegExp(r'([\d.]+)\s*(GB|MB)', caseSensitive: false)
        .firstMatch(size);
    if (match == null) return 0;
    final value = _parseFloat(match.group(1) ?? '');
    return (match.group(2) ?? '').toUpperCase() == 'GB' ? value : value / 1024;
  }

  static String? _resolveQuality(String? raw) {
    if (raw == null || raw.isEmpty) return null;
    final match = RegExp(r'(\d{3,4})[pP]').firstMatch(raw);
    if (match != null) return '${match.group(1)}p';
    final upper = raw.toUpperCase();
    if (upper.contains('4K') ||
        upper.contains('2160') ||
        upper.contains('UHD')) {
      return '2160p';
    }
    return null;
  }

  static bool _isWantedBlock(String text) {
    final tokens = RegExp(r'\d{3,4}[pP]|4K|UHD', caseSensitive: false)
        .allMatches(text)
        .map((match) => match.group(0) ?? '')
        .toList();
    if (tokens.isEmpty) return true;
    for (final token in tokens) {
      final quality = _resolveQuality(token) ?? '';
      if (RegExp(r'^(1080p|2160p)$').hasMatch(quality)) return true;
    }
    return false;
  }

  static int _qualityRank(String quality) {
    final q = quality.toUpperCase();
    if (q == '4K' || q == '2160P') return 2;
    if (q == '1080P') return 1;
    return 0;
  }

  static int _providerRank(String name) {
    final n = name.toLowerCase();
    if (n.contains('fsl')) return 2;
    if (n.contains('pixeldrain')) return 1;
    return 0;
  }

  static List<_Candidate> _rankAndTrim(List<_Candidate> streams) {
    final ordered = _sortBy(streams, (a, b) {
      final byQuality = _qualityRank(b.quality) - _qualityRank(a.quality);
      if (byQuality != 0) return byQuality;
      final byProvider = _providerRank(b.name) - _providerRank(a.name);
      if (byProvider != 0) return byProvider;
      return _toGB(b.size).compareTo(_toGB(a.size));
    });
    final tally = <String, int>{};
    final out = <_Candidate>[];
    for (final stream in ordered) {
      final bucket = '${stream.name}|${stream.quality}';
      final count = (tally[bucket] ?? 0) + 1;
      tally[bucket] = count;
      if (count > 3) continue;
      // The phone build carries no invisible zero-width sort prefix.
      out.add(_Candidate(
        name: stream.name,
        url: stream.url,
        quality: stream.quality,
        size: stream.size,
        headers: stream.headers,
      ));
    }
    return out;
  }

  // ---- html tree ----

  static _VNode _parseHtml(String html) {
    final root = _VNode.element('#root', <String, String>{}, null);
    const voids = <String>{
      'area', 'base', 'br', 'col', 'embed', 'hr', 'img', 'input', 'link',
      'meta', 'param', 'source', 'track', 'wbr',
    };
    const autoClosed = <String>{'p', 'li', 'dt', 'dd', 'option'};
    final raws = <String, RegExp>{
      'script': RegExp(r'</script\s*>', caseSensitive: false),
      'style': RegExp(r'</style\s*>', caseSensitive: false),
      'textarea': RegExp(r'</textarea\s*>', caseSensitive: false),
      'title': RegExp(r'</title\s*>', caseSensitive: false),
    };
    final attrRe = RegExp(
        r'''([^\s"'<>/=]+)(?:\s*=\s*(?:"([^"]*)"|'([^']*)'|([^\s"'=<>`]+)))?''');
    final length = html.length;
    var node = root;
    var pos = 0;

    void addText(_VNode parent, String text, bool raw) {
      if (text.isEmpty) return;
      parent.children.add(_VNode.textNode(raw ? text : _decode(text), parent));
    }

    while (pos < length) {
      final lt = html.indexOf('<', pos);
      if (lt == -1) {
        addText(node, html.substring(pos), false);
        break;
      }
      if (lt > pos) addText(node, html.substring(pos, lt), false);
      pos = lt;

      if (eSubstr(html, pos, 4) == '<!--') {
        final endComment = html.indexOf('-->', pos + 4);
        pos = endComment == -1 ? length : endComment + 3;
        continue;
      }

      final next = pos + 1 < length ? html[pos + 1] : '';
      if (next == '!' || next == '?') {
        final endDecl = html.indexOf('>', pos + 2);
        pos = endDecl == -1 ? length : endDecl + 1;
        continue;
      }

      if (next == '/') {
        final endTag = html.indexOf('>', pos + 2);
        if (endTag == -1) break;
        final closing = html
            .substring(pos + 2, endTag)
            .replaceFirst(RegExp(r'\s[\s\S]*$'), '')
            .toLowerCase();
        var ancestor = node;
        while (ancestor.tag != closing && ancestor.parent != null) {
          ancestor = ancestor.parent!;
        }
        if (ancestor.tag == closing) node = ancestor.parent ?? node;
        pos = endTag + 1;
        continue;
      }

      if (!RegExp(r'[a-zA-Z]').hasMatch(next)) {
        addText(node, '<', true);
        pos += 1;
        continue;
      }

      var i = pos + 1;
      var quote = '';
      while (i < length) {
        final ch = html[i];
        if (quote.isNotEmpty) {
          if (ch == quote) quote = '';
        } else if (ch == '"' || ch == "'") {
          quote = ch;
        } else if (ch == '>') {
          break;
        }
        i += 1;
      }
      if (i >= length) break;

      final inner = html.substring(pos + 1, i);
      final nameMatch = RegExp(r'^[a-zA-Z][^\s/>]*').firstMatch(inner);
      final rawName = nameMatch == null ? '' : nameMatch.group(0)!;
      final attrs = <String, String>{};
      final rest = inner.substring(rawName.length);
      for (final match in attrRe.allMatches(rest)) {
        final key = (match.group(1) ?? '').toLowerCase();
        if (attrs.containsKey(key)) continue;
        final raw = match.group(2) ?? match.group(3) ?? match.group(4) ?? '';
        attrs[key] = _decode(raw);
      }

      final name = rawName.toLowerCase();
      pos = i + 1;
      if (autoClosed.contains(name) && node.tag == name) {
        node = node.parent ?? node;
      }
      final element = _VNode.element(name, attrs, node);
      node.children.add(element);

      final raw = raws[name];
      if (raw != null) {
        final tail = html.substring(pos);
        final closeMatch = raw.firstMatch(tail);
        final contentEnd = closeMatch == null ? length : pos + closeMatch.start;
        addText(element, html.substring(pos, contentEnd), true);
        pos = closeMatch == null ? length : pos + closeMatch.end;
        continue;
      }
      if (!voids.contains(name)) node = element;
    }
    return root;
  }

  static void _traverse(_VNode root, void Function(_VNode node) visit) {
    for (final child in root.children) {
      visit(child);
      if (child.isElement) _traverse(child, visit);
    }
  }

  static List<_VNode> _select(_VNode root, bool Function(_VNode node) test) {
    final found = <_VNode>[];
    _traverse(root, (node) {
      if (node.isElement && test(node)) found.add(node);
    });
    return found;
  }

  static String _textOf(_VNode node) {
    final out = StringBuffer();
    _traverse(node, (child) {
      if (!child.isElement) out.write(child.text);
    });
    return out.toString();
  }

  static bool _hasHref(_VNode node) =>
      node.tag == 'a' && node.attrs.containsKey('href');

  static _VNode? _nextElement(_VNode node) {
    final parent = node.parent;
    if (parent == null) return null;
    final siblings = parent.children;
    for (var i = siblings.indexOf(node) + 1; i < siblings.length; i++) {
      if (siblings[i].isElement) return siblings[i];
    }
    return null;
  }

  static String? _firstHref(_VNode? node) {
    if (node == null) return null;
    final anchors = _select(node, (n) => n.tag == 'a');
    return anchors.isEmpty ? null : anchors.first.attrs['href'];
  }

  static _VNode? _insideHeading(_VNode node) {
    var ancestor = node.parent;
    while (ancestor != null) {
      if (ancestor.tag == 'h5') return ancestor;
      ancestor = ancestor.parent;
    }
    return null;
  }

  static String _joinText(List<_VNode> nodes) {
    final out = StringBuffer();
    for (final node in nodes) {
      out.write(_textOf(node));
    }
    return out.toString().trim();
  }

  static String _decode(String text) {
    if (!text.contains('&')) return text;
    const named = <String, String>{
      'amp': '&',
      'lt': '<',
      'gt': '>',
      'quot': '"',
      'apos': "'",
      'nbsp': '\u00A0',
    };
    return text.replaceAllMapped(
        RegExp(r'&(#[xX][0-9a-fA-F]+|#[0-9]+|[a-zA-Z]+);'), (match) {
      final whole = match.group(0) ?? '';
      final body = match.group(1) ?? '';
      if (!body.startsWith('#')) return named[body] ?? whole;
      final hex = body.length > 1 && (body[1] == 'x' || body[1] == 'X');
      final code = hex
          ? int.tryParse(body.substring(2), radix: 16) ?? 0
          : int.tryParse(body.substring(1), radix: 10) ?? 0;
      if (code <= 0 || code > 1114111) return whole;
      if (code < 65536) return String.fromCharCode(code);
      final rest = code - 65536;
      return String.fromCharCodes(
          <int>[55296 + (rest >> 10), 56320 + (rest & 1023)]);
    });
  }

  // ---- hubcloud ----

  static String _landingTarget(String html) {
    final doc = _parseHtml(html);
    final php = _select(
        doc, (n) => _hasHref(n) && (n.attrs['href'] ?? '').contains('hubcloud.php'));
    if (php.isNotEmpty) return php.first.attrs['href'] ?? '';
    final button = _select(doc, (n) => n.attrs['id'] == 'download');
    if (button.isNotEmpty) return button.first.attrs['href'] ?? '';
    final inline = RegExp(r'''var url = ["']([^"']+)["']''').firstMatch(html);
    return inline == null ? '' : (inline.group(1) ?? '');
  }

  Future<_HubPage?> _hubCloudPage(String pageUrl, String referer) async {
    final first = await _load(pageUrl, _withReferer(referer));
    if (first == null) return null;
    if (pageUrl.contains('hubcloud.php')) return _HubPage(pageUrl, first.text);
    final target = _landingTarget(first.text);
    if (target.isEmpty) return _HubPage(pageUrl, first.text);
    var resolved = target;
    if (!resolved.startsWith('http')) {
      final base = _splitUrl(pageUrl);
      if (base == null) return null;
      resolved = '${base.protocol}//${base.host}/'
          '${resolved.replaceFirst(RegExp(r'^/'), '')}';
    }
    final second = await _load(resolved, _withReferer(pageUrl));
    return second == null ? null : _HubPage(resolved, second.text);
  }

  static _UrlParts? _splitUrl(String address) {
    final match = RegExp(
            r'^([a-zA-Z][a-zA-Z0-9+.\-]*)://(?:[^/?#@]*@)?(\[[^\]]*\]|[^/?#:]+)')
        .firstMatch(address);
    if (match == null) return null;
    return _UrlParts(
        '${match.group(1)}:', (match.group(2) ?? '').toLowerCase());
  }

  List<_Candidate> _hubCloudStreams(_HubPage page) {
    final doc = _parseHtml(page.html);
    final size = _joinText(
        _select(doc, (n) => n.tag == 'i' && n.attrs['id'] == 'size'));
    final quality = _resolveQuality(_joinText(_select(
            doc,
            (n) =>
                n.tag == 'div' &&
                ' ${(n.attrs['class'] ?? '').replaceAll(RegExp(r'\s+'), ' ')} '
                    .contains(' card-header ')))) ??
        '';
    if (!RegExp(r'^(1080p|2160p)$').hasMatch(quality)) {
      return const <_Candidate>[];
    }
    if (_toGB(size) < 1) return const <_Candidate>[];

    final pxlVar =
        RegExp(r'''var\s+pxl\s*=\s*["']([^"']+)["']''').firstMatch(page.html);
    const blocked = <String>[
      'tinyurl',
      'telegram',
      'hubcloud.cx/tg',
      'hubcloud.foo/tg',
    ];
    final playbackHeaders = <String, String>{
      'User-Agent': _playUserAgent,
      'Referer': page.url,
    };
    final results = <_Candidate>[];
    for (final anchor in _select(doc, _hasHref)) {
      var href = anchor.attrs['href'] ?? '';
      final text = _textOf(anchor).toLowerCase().trim();
      if (href.isEmpty) continue;
      var isBlocked = false;
      for (final item in blocked) {
        if (href.contains(item)) isBlocked = true;
      }
      if (isBlocked) continue;
      if (href.contains('negn6f') && pxlVar != null) href = pxlVar.group(1) ?? '';

      if (text.contains('fslv2') || text.contains('fsl v2')) {
        results.add(_Candidate(
          name: '$_provider \u2022 FSLv2',
          url: href,
          quality: quality,
          size: size,
          headers: playbackHeaders,
        ));
      } else if (text.contains('fsl server') ||
          (text.contains('fsl') && !text.contains('v2'))) {
        results.add(_Candidate(
          name: '$_provider \u2022 FSL',
          url: href,
          quality: quality,
          size: size,
          headers: playbackHeaders,
        ));
      } else if (text.contains('pixeldra') ||
          text.contains('pixelserver') ||
          text.contains('pixeldrain') ||
          href.contains('pixeldrain')) {
        var directUrl = href;
        if (directUrl.contains('/u/')) {
          final parts = directUrl.split('/u/');
          final fileId = (parts.length > 1 ? parts[1] : '')
              .split('?')[0]
              .replaceFirst('/', '');
          directUrl = 'https://pixeldrain.dev/api/file/$fileId?download';
        }
        results.add(_Candidate(
          name: '$_provider \u2022 Pixeldrain',
          url: directUrl,
          quality: quality,
          size: size,
          headers: playbackHeaders,
        ));
      }
    }
    return results;
  }

  Future<List<_Candidate>> _resolveHubCloudLinks(
      String pageUrl, String referer) async {
    try {
      final page = await _hubCloudPage(pageUrl, referer);
      return page == null ? const <_Candidate>[] : _hubCloudStreams(page);
    } catch (_) {
      return const <_Candidate>[];
    }
  }

  // ---- host links ----

  static List<String> _hostLinks(String html) {
    final links = <String>[];
    for (final anchor in _select(_parseHtml(html), _hasHref)) {
      final href = anchor.attrs['href'] ?? '';
      if (RegExp(r'hubcloud|gdflix|gdlink', caseSensitive: false)
          .hasMatch(href)) {
        links.add(href);
      }
    }
    return links;
  }

  static String _formEncode(String value) {
    var out = Uri.encodeComponent(value);
    out = out.replaceAllMapped(RegExp(r"[!'()~]"),
        (match) => '%${(match.group(0) ?? '').codeUnitAt(0).toRadixString(16).toUpperCase()}');
    return out.replaceAll('%20', '+');
  }

  Future<List<String>> _extractFromMdrive(String url) async {
    if (url.isEmpty) return const <String>[];
    if (RegExp(r'hubcloud|gdflix|gdlink', caseSensitive: false).hasMatch(url) &&
        (url.contains('/drive/') || url.contains('/file/'))) {
      return <String>[url];
    }
    final reply = await _load(url, _headers);
    if (reply == null) return const <String>[];
    final html = reply.text;
    if (!url.contains('search-recover.php')) return _hostLinks(html);

    final qParam =
        RegExp(r'''const\s+Q_INITIAL\s*=\s*["']([^"']+)["']''').firstMatch(html);
    final tokenParam = RegExp(r'''const\s+FROM_AC_TOKEN\s*=\s*["']([^"']+)["']''')
        .firstMatch(html);
    if (qParam == null || tokenParam == null) return _hostLinks(html);

    final params = 'api=search&q=${_formEncode(qParam.group(1) ?? '')}'
        '&page=1&from_ac=${_formEncode(tokenParam.group(1) ?? '')}';
    final payload = await _fetchJson(
        '${url.split('/drive/')[0]}/drive/search-recover.php?$params',
        <String, String>{
          'User-Agent': _headers['User-Agent']!,
          'Accept': 'application/json',
          'Referer': url,
        },
        false);
    if (payload == null) return const <String>[];
    final hits = eMap(payload)['hits'];
    if (!eTruthy(hits)) return _hostLinks(html);
    if (hits is! List) return const <String>[];
    final out = <String>[];
    for (final hit in hits) {
      final item = eMap(hit);
      if (item.isEmpty) continue;
      if (eTruthy(item['url'])) out.add(es(item['url']));
    }
    return out;
  }

  Future<List<_Candidate>> _resolveStreams(
      List<String> links, String referer) async {
    final candidates = await eRunAll<List<String>>(
        links, (raw) async => _extractFromMdrive(es(raw)));
    final targets = _unique(_flatten(candidates));
    final replies = await eRunAll<List<_Candidate>>(targets, (raw) async {
      final target = es(raw);
      final parts = _splitUrl(target);
      if (parts == null || !parts.host.contains('hubcloud')) {
        return const <_Candidate>[];
      }
      return _resolveHubCloudLinks(target, referer);
    });
    return _flatten(replies);
  }

  // ---- posts ----

  Future<Map<String, dynamic>?> _findPost(
      String imdbId, String title, _VornixQuery query) async {
    List<RegExp>? seasonPatterns;
    if (_mediaType == 'tv') {
      final season = query.season ?? 0;
      seasonPatterns = <RegExp>[
        RegExp(r'\bseason\s*0?' + '$season' + r'\b', caseSensitive: false),
        RegExp(r'\bs0?' + '$season' + r'\b', caseSensitive: false),
        RegExp(r'\bseason\s*' + _pad2(season) + r'\b', caseSensitive: false),
      ];
    }

    bool matchesSeason(Map<String, dynamic> doc) {
      if (seasonPatterns == null) return true;
      final postTitle = eLower(doc['post_title']);
      final permalink = eLower(doc['permalink']);
      for (final pattern in seasonPatterns!) {
        if (pattern.hasMatch(postTitle) || pattern.hasMatch(permalink)) {
          return true;
        }
      }
      return false;
    }

    bool titleMatches(Map<String, dynamic> doc) {
      final postTitle = eLower(doc['post_title']);
      final permalink = eLower(doc['permalink']);
      final normPost = postTitle.replaceAll(RegExp(r'[^a-z0-9]'), '');
      final normQuery =
          title.toLowerCase().replaceAll(RegExp(r'[^a-z0-9]'), '');
      return normPost.contains(normQuery) ||
          postTitle.contains(title.toLowerCase()) ||
          permalink.contains(title.toLowerCase().replaceAll(' ', '-'));
    }

    List<Map<String, dynamic>> docsOf(Object? payload) {
      final docs = <Map<String, dynamic>>[];
      final hits = eMap(payload)['hits'];
      if (!eTruthy(hits) || hits is! List) return docs;
      for (final hit in hits) {
        final document = eMap(hit)['document'];
        if (eTruthy(document)) docs.add(eMap(document));
      }
      return docs;
    }

    Map<String, dynamic>? first(
        List<Map<String, dynamic>> docs, bool Function(Map<String, dynamic>) test) {
      for (final doc in docs) {
        if (test(doc)) return doc;
      }
      return null;
    }

    Map<String, dynamic>? imdbHit;
    final payloads = await eRunAll<dynamic>(<int>[0, 1], (raw) async {
      if (eInt(raw) == 0) {
        if (imdbId.isEmpty) return null;
        final payload =
            await _fetchJson('$_baseUrl/search.php?q=$imdbId&page=1', _headers, true);
        imdbHit = first(
            docsOf(payload),
            (doc) =>
                es(doc['imdb_id']) == imdbId &&
                (_mediaType == 'tv' ? matchesSeason(doc) : true));
        return payload;
      }
      // The TV engine flag is false here, so the title search always runs.
      return _fetchJson(
          '$_baseUrl/search.php?q=${Uri.encodeComponent(title)}&page=1',
          _headers,
          true);
    });

    if (imdbHit != null) return imdbHit;
    final second = payloads.length > 1 ? payloads[1] : null;
    if (!eTruthy(second)) return null;
    final docs = docsOf(second);
    if (_mediaType == 'tv') {
      return first(docs, (doc) => titleMatches(doc) && matchesSeason(doc));
    }
    final byTitle = first(docs, titleMatches);
    if (byTitle != null) return byTitle;
    return docs.isEmpty ? null : docs.first;
  }

  static String _pad2(int value) => value < 10 ? '0$value' : '$value';

  Future<List<_Candidate>> _movieStreams(String html, String postUrl) async {
    final doc = _parseHtml(html);
    final anchors =
        _select(doc, (n) => n.tag == 'a' && _insideHeading(n) != null);
    final links = <String>[];
    for (final anchor in anchors) {
      final href = anchor.attrs['href'] ?? '';
      if (href.isEmpty) continue;
      final heading = _insideHeading(anchor);
      if (heading == null) continue;
      if (!_isWantedBlock(_textOf(heading))) continue;
      links.add(href);
    }
    return _resolveStreams(_unique(links), postUrl);
  }

  static List<List<String>> _episodeRows(String html, RegExp episodeRe) {
    final doc = _parseHtml(html);
    final sectionRe = RegExp(r'^\s*(EP\d+|Episode\s*\d+|S\d+E\d+)',
        caseSensitive: false);
    final rows = _select(
        doc, (n) => n.tag == 'h5' && episodeRe.hasMatch(_textOf(n)));
    final all = <List<String>>[];
    for (final row in rows) {
      final links = <String>[];
      var sibling = _nextElement(row);
      while (sibling != null && !sectionRe.hasMatch(_textOf(sibling).trim())) {
        for (final anchor in _select(sibling, _hasHref)) {
          final href = anchor.attrs['href'] ?? '';
          if (href.isNotEmpty) links.add(href);
        }
        sibling = _nextElement(sibling);
      }
      if (links.isEmpty) {
        final near = _nextElement(row);
        final a1 = _firstHref(near);
        final a2 = _firstHref(near == null ? null : _nextElement(near));
        if (eTruthy(a1)) links.add(a1!);
        if (eTruthy(a2)) links.add(a2!);
      }
      all.add(_unique(links));
    }
    return all;
  }

  Future<List<_Candidate>> _episodeStreams(
      String episodePageUrl, RegExp episodeRe) async {
    final reply = await _load(episodePageUrl, _headers);
    if (reply == null) return const <_Candidate>[];
    final rows = _episodeRows(reply.text, episodeRe);
    final replies = await eRunAll<List<_Candidate>>(rows,
        (raw) async => _resolveStreams(List<String>.from(eList(raw).map(es)), episodePageUrl));
    return _flatten(replies);
  }

  Future<List<_Candidate>> _seriesStreams(
      String html, _VornixQuery query) async {
    final season = query.season ?? 0;
    final episode = query.episode ?? 0;
    final seasonRe = RegExp('Season $season|S${_pad2(season)}',
        caseSensitive: false);
    final episodeRe = RegExp(
        r'\b(?:ep|episode|e)\s*0?' + '$episode' + r'\b|s0?' + '$season' +
            r'\s*e0?' + '$episode' + r'\b',
        caseSensitive: false);
    final doc = _parseHtml(html);
    final blocks =
        _select(doc, (n) => n.tag == 'h5' && seasonRe.hasMatch(_textOf(n)));
    final pages = <String>[];
    for (final block in blocks) {
      if (!_isWantedBlock(_textOf(block))) continue;
      final near = _firstHref(_nextElement(block));
      final own = _firstHref(block);
      final episodePageUrl = eTruthy(near) ? near : own;
      if (!eTruthy(episodePageUrl)) continue;
      pages.add(episodePageUrl!);
    }
    final replies = await eRunAll<List<_Candidate>>(
        pages, (raw) async => _episodeStreams(es(raw), episodeRe));
    return _flatten(replies);
  }
}

// ---- html node ----

class _VNode {
  _VNode.element(this.tag, this.attrs, this.parent)
      : text = '',
        children = <_VNode>[];

  _VNode.textNode(this.text, this.parent)
      : tag = '',
        attrs = const <String, String>{},
        children = <_VNode>[];

  final String tag;
  final Map<String, String> attrs;
  final String text;
  final List<_VNode> children;
  _VNode? parent;

  bool get isElement => tag.isNotEmpty;
}
