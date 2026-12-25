// KatWorld (KatMovieHD / KatDrama / PikaHD), ported from the Eclipsia
// CloudStream source `qorva.js`.
//
// The sites are SvelteKit apps: their data comes as newline-delimited JSON
// chunks where objects are flattened into an array and referenced by index
// (devalue). The port resolves those chunks, searches the sites by TMDB title
// variants, reads each post's content for play/pack/file links, resolves them
// through the kmhd link hub (StreamTape, HubCloud, GDFlix), verifies the urls
// with a range request and keeps one stream per host and quality.

import 'dart:convert';

import 'eclipsia_framework.dart';

class QorvaSource extends ESiteSource {
  @override
  String get id => 'qorva';

  @override
  String get name => 'KatWorld';

  @override
  String get siteUrl => _movieBase;

  static const String _movieBase = 'https://new.katmoviehd.top';
  static const String _tvBase = 'https://new.katdrama.my';
  static const String _animeBase = 'https://new.pikahd.co';
  static const String _lnkBase = 'https://links.kmhd.me';
  static const String _hbcBase = 'hubcloud.ist';
  static const List<String> _gdfBase = <String>[
    'new5.gdflix.io',
    'new4.gdflix.io',
  ];
  static const String _userAgent =
      'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 '
      '(KHTML, like Gecko) Chrome/157.0.0.0 Safari/537.36';

  @override
  Future<List<EStream>> streams(EQuery query) => guard(() async {
        if (!RegExp(r'^\d+$').hasMatch(query.tmdbId)) return const <EStream>[];
        if (!query.isMovie && !query.isTv) return const <EStream>[];
        if (query.isTv && (query.season <= 0 || query.episode <= 0)) {
          return const <EStream>[];
        }
        final mediaType = query.isTv ? 'tv' : 'movie';
        final meta = await _getTmdbNames(query.tmdbId, mediaType);
        if (meta == null) return const <EStream>[];
        return _streamsFromSites(meta, _pickSites(meta, mediaType),
            mediaType, query.season, query.episode);
      });

  // ---- network ----

  Future<Map<String, dynamic>?> _request(String url,
      {String method = 'GET',
      Map<String, String>? headers,
      String body = ''}) async {
    if (url.isEmpty) return null;
    final response =
        await eHttp(url, method: method, headers: headers, body: body);
    return response.isEmpty ? null : response;
  }

  /// A GET returning the body, or null when the request or its status fails.
  Future<String?> _getText(String url,
      [Map<String, String>? extraHeaders]) async {
    final origin = RegExp(r'^https?://[^/]+').firstMatch(url)?.group(0) ?? '';
    final headers = <String, String>{
      'User-Agent': _userAgent,
      'Accept': 'text/html,application/json,*/*;q=0.8',
      'Referer': '$origin/',
      'Accept-Language': 'en-US,en;q=0.9',
      ...?extraHeaders,
    };
    final response = await _request(url, headers: headers);
    if (response == null) return null;
    final status = eInt(response['status'], 200);
    if (status < 200 || status >= 300) return null;
    return eHttpBody(response);
  }

  // ---- text helpers ----

  static String _decodeEntities(Object? raw) {
    return es(raw)
        .replaceAll('&amp;', '&')
        .replaceAll('&lt;', '<')
        .replaceAll('&gt;', '>')
        .replaceAll('&quot;', '"')
        .replaceAll(RegExp(r'&#8211;|&ndash;'), '-')
        .replaceAll(RegExp(r'&#8212;|&mdash;'), '-')
        .replaceAll(RegExp(r'&#8217;|&#0?39;|&apos;'), "'")
        .replaceAll('&nbsp;', ' ');
  }

  static String _stripTags(Object? html) => eCollapse(
      _decodeEntities(es(html).replaceAll(RegExp(r'<[^>]*>'), ' ')));

  static List<String> _normWords(Object? raw) {
    return eLower(raw)
        .replaceAll('&amp;', '&')
        .replaceAll(RegExp(r'[^a-z0-9]+'), ' ')
        .trim()
        .split(' ')
        .where((word) => word.isNotEmpty)
        .toList();
  }

  static String _qualityFromText(Object? raw) {
    final text = es(raw);
    final match = RegExp(r'\b(2160p|1440p|1080p|720p|480p|360p)\b',
                caseSensitive: false)
            .firstMatch(text) ??
        RegExp(r'\b4k\b', caseSensitive: false).firstMatch(text);
    if (match == null) return '';
    final quality = eLower(match.group(1) ?? match.group(0));
    return quality == '4k' ? '2160p' : quality;
  }

  static int _qualityRank(Object? raw) {
    final number = eInt(raw);
    if (number >= 2160) return 4;
    if (number >= 1080) return 3;
    if (number >= 720) return 2;
    if (number >= 480) return 1;
    return 0;
  }

  static Map<String, dynamic> _parseTitle(Object? raw) {
    final text = eCollapse(_decodeEntities(raw));
    final yearMatch = RegExp(r'\b(19\d{2}|20\d{2})\b').firstMatch(text);
    final year = yearMatch == null ? null : eInt(yearMatch.group(1));

    final seasonMatch =
        RegExp(r'^(.*?\(Season\s*\d+\))', caseSensitive: false).firstMatch(text);
    final base = seasonMatch == null ? text : (seasonMatch.group(1) ?? text);

    var cut = base
        .split(RegExp(
            r'\s+(?=\(?(?:Hindi|English|Dual|Dubbed|ORG|Clean|Full|All\s+Episodes|Complete|TCRip|HDRip|WEB|BluRay|AMZN|Netflix|JioHotstar|Prime|1080p|720p|480p|2160p|4K|10bit|x265|x264|DD\b|5\.1))',
            caseSensitive: false))
        .first;
    cut = cut
        .replaceAll(RegExp(r'\s*[-\u2013|:]+\s*$'), '')
        .replaceAll(RegExp(r'\s*\|.*$'), '')
        .trim();
    final opens = RegExp(r'\(').allMatches(cut).length;
    final closes = RegExp(r'\)').allMatches(cut).length;
    if (opens > closes) {
      cut = cut.replaceAll(RegExp(r'\s*\([^()]*$'), '').trim();
    }
    if (cut.length < 2) {
      cut = text
          .split(RegExp(r'\s+(?:Hindi|English|Dual|Dubbed)',
              caseSensitive: false))
          .first
          .trim();
    }
    return <String, dynamic>{
      'name': cut.isEmpty ? eSlice(text, 0, 80) : cut,
      'year': year,
    };
  }

  static int _seasonOf(Object? title, Object? slug) {
    final text = es(title);
    final slugText = es(slug);
    final match = RegExp(r'Season\s*(\d+)', caseSensitive: false)
            .firstMatch(text) ??
        RegExp(r'\bS(\d{1,2})\b', caseSensitive: false).firstMatch(text) ??
        RegExp(r'-s(?:eason-)?(\d{1,2})(?:-|$)', caseSensitive: false)
            .firstMatch(slugText);
    return match == null ? 1 : eInt(match.group(1));
  }

  // ---- sveltekit devalue chunks ----

  /// Resolves a flattened devalue array: numbers are indexes into [arr].
  static List<dynamic> _devalueResolve(List<dynamic> arr) {
    final resolver = _DevalueResolver(arr);
    for (var i = 0; i < arr.length; i++) {
      resolver.get(i);
    }
    return resolver.resolved;
  }

  /// Every resolved data chunk of a __data.json body.
  static List<List<dynamic>> _resolveAllChunks(String? text) {
    final out = <List<dynamic>>[];
    for (final line in es(text).split('\n')) {
      final trimmed = line.trim();
      if (trimmed.isEmpty) continue;
      try {
        final obj = jsonDecode(trimmed);
        if (obj is! Map) continue;
        if (es(obj['type']) == 'chunk' && obj['data'] is List) {
          out.add(_devalueResolve(obj['data'] as List));
        } else if (es(obj['type']) == 'data' && obj['nodes'] is List) {
          for (final node in obj['nodes'] as List) {
            if (node is Map && node['data'] is List) {
              out.add(_devalueResolve(node['data'] as List));
            }
          }
        }
      } catch (_) {
        continue;
      }
    }
    return out;
  }

  static Map<String, dynamic>? _findIn(List<List<dynamic>> chunks,
      bool Function(Map<String, dynamic>) predicate) {
    for (final chunk in chunks) {
      for (final value in chunk) {
        if (value is Map) {
          final map = eMap(value);
          if (predicate(map)) return map;
        }
      }
    }
    return null;
  }

  Future<List<dynamic>> _fetchItems(String url) async {
    final text = await _getText(url);
    final hit = _findIn(
        _resolveAllChunks(text),
        (value) =>
            value['items'] is List ||
            (value['data'] is Map && (value['data'] as Map)['items'] is List));
    if (hit == null) return const <dynamic>[];
    if (hit['items'] is List) return hit['items'] as List;
    return (hit['data'] as Map)['items'] as List;
  }

  static String _decodePostContent(String html) {
    final match =
        RegExp(r'"post_content":"([\s\S]*?)"\},"error"').firstMatch(html);
    if (match == null) return html;
    return (match.group(1) ?? '')
        .replaceAll(r'\u003C', '<')
        .replaceAll(r'\u003E', '>')
        .replaceAll(r'\u002F', '/')
        .replaceAll(r'\"', '"')
        .replaceAll(r'\\', '\\')
        .replaceAll(r'\n', '\n')
        .replaceAll(r'\r', '\r');
  }

  Future<String> _fetchPostContent(String site, String slug) async {
    final text =
        await _getText('$site/$slug/__data.json?x-sveltekit-invalidated=01');
    if (text == null) return '';
    final hit = _findIn(
        _resolveAllChunks(text),
        (value) =>
            value['post_content'] is String ||
            (value['data'] is Map &&
                (value['data'] as Map)['post_content'] is String));
    if (hit != null) {
      if (hit['post_content'] is String) return hit['post_content'] as String;
      return es((hit['data'] as Map)['post_content']);
    }
    final html = await _getText('$site/$slug');
    return html == null ? '' : _decodePostContent(html);
  }

  // ---- kmhd link hub ----

  static Map<String, dynamic>? _parseKmhdPlay(String html, String id) {
    final info = <String, dynamic>{};
    final pattern = RegExp(r'(\w+):\{name:"([^"]+)"((?:,[a-z_]+:"[^"]*")*)\}');
    for (final match in pattern.allMatches(html)) {
      final name = match.group(2) ?? '';
      if (!RegExp(r'(?:\.|\s)(mkv|mp4|avi)\b', caseSensitive: false)
          .hasMatch(name)) {
        continue;
      }
      final attrs = match.group(3) ?? '';
      final streamTape =
          RegExp(r'streamtape_res:"([^"]*)"').firstMatch(attrs)?.group(1);
      final streamWish =
          RegExp(r'streamwish_res:"([^"]*)"').firstMatch(attrs)?.group(1);
      info[match.group(1) ?? ''] = <String, dynamic>{
        'name': name,
        'streamtape_res': streamTape == 'None' ? null : streamTape,
        'streamwish_res': streamWish == 'None' ? null : streamWish,
      };
    }
    if (info.isEmpty) return null;
    return <String, dynamic>{'_id': id, 'name': 'Play $id', 'info': info};
  }

  Future<Map<String, dynamic>?> _fetchKmhdData(
      String kind, String id) async {
    try {
      final path = kind == 'pack'
          ? '/pack/${Uri.encodeComponent(id)}/__data.json?x-sveltekit-invalidated=01'
          : '/play/__data.json?x-sveltekit-invalidated=01&id=${Uri.encodeComponent(id)}';
      final text = await _getText('$_lnkBase$path', <String, String>{
        'Referer': '$_lnkBase/',
        'Origin': _lnkBase,
      });
      if (text == null) return null;
      final hit = _findIn(_resolveAllChunks(text),
          (value) => eTruthy(value['_id']) && eTruthy(value['info']));
      if (hit != null || kind != 'play') return hit;
      final html = await _getText('$_lnkBase/play?id=$id',
          <String, String>{'Referer': '$_lnkBase/'});
      return html == null ? null : _parseKmhdPlay(html, id);
    } catch (_) {
      return null;
    }
  }

  static List<Map<String, dynamic>> _parseKmhdLinks(String html) {
    final out = <Map<String, dynamic>>[];
    final anchors = RegExp(
        r'''<a[^>]+href=["'](?:https?://links\.kmhd\.(?:me|eu))?/(play|pack)/?(?:\?id=|=)?([A-Za-z0-9_-]+)["'][^>]*>([\s\S]*?)</a>''',
        caseSensitive: false);
    for (final match in anchors.allMatches(html)) {
      out.add(<String, dynamic>{
        'kind': match.group(1) ?? '',
        'id': match.group(2) ?? '',
        'label': _stripTags(match.group(3)),
      });
    }
    final gdAnchors = RegExp(
        r'''<a[^>]+href=["'](https?://(?:gdflix\.dev|gdlink\.dev|gd\.kmhd\.(?:eu|me)|new\d*\.gdflix\.io)/file/[A-Za-z0-9]+)["'][^>]*>([\s\S]*?)</a>''',
        caseSensitive: false);
    for (final match in gdAnchors.allMatches(html)) {
      final url = match.group(1) ?? '';
      out.add(<String, dynamic>{
        'kind': 'gdflix',
        'id': url,
        'label': _stripTags(match.group(2)),
        'url': url,
      });
    }
    return out;
  }

  static List<Map<String, dynamic>> _fileLinks(String html) {
    final out = <Map<String, dynamic>>[];
    final anchors = RegExp(
        r'''<a[^>]+href=["'](?:https?://links\.kmhd\.(?:me|eu))?/file/([A-Za-z0-9_-]+)["'][^>]*>([\s\S]*?)</a>''',
        caseSensitive: false);
    for (final match in anchors.allMatches(html)) {
      var label = _stripTags(match.group(2));
      if (_qualityFromText(label).isEmpty) {
        final before = eSlice(html, 0, match.start);
        final found = RegExp(
                r'\b(?:2160p|1440p|1080p|720p|480p|360p)\b|\b4k\b',
                caseSensitive: false)
            .allMatches(before)
            .toList();
        final context =
            found.isEmpty ? '' : _qualityFromText(found.last.group(0));
        if (context.isNotEmpty) label = '$context $label';
      }
      out.add(<String, dynamic>{
        'id': match.group(1) ?? '',
        'label': label,
        'at': match.start,
        'end': match.start + (match.group(0)?.length ?? 0),
      });
    }
    return out;
  }

  // ---- post parsing ----

  static List<Map<String, dynamic>> _playEpisodes(
      Map<String, dynamic> playData) {
    final out = <Map<String, dynamic>>[];
    final info = eMap(playData['info']);
    for (final key in info.keys) {
      final value = eMap(info[key]);
      final name = es(value['name']);
      if (name.isEmpty ||
          !RegExp(r'(?:\.|\s)(mkv|mp4|avi)\b', caseSensitive: false)
              .hasMatch(name)) {
        continue;
      }
      final sem =
          RegExp(r'S(\d{1,2})\s?E(\d{1,3})', caseSensitive: false)
              .firstMatch(name);
      out.add(<String, dynamic>{
        'key': key,
        'hasSeason': sem != null,
        'season': sem == null ? null : eInt(sem.group(1)),
        'episode': sem == null ? out.length + 1 : eInt(sem.group(2)),
        'quality': _qualityFromText(name),
        'streamtape':
            eTruthy(value['streamtape_res']) && es(value['streamtape_res']) != 'None'
                ? value['streamtape_res']
                : null,
      });
    }
    return out;
  }

  /// Appends pairs `[id, label]` whose id is not already in [list].
  static List<List<String>> _addFiles(
      List<List<String>> list, List<List<String>>? extra) {
    for (final file in extra ?? const <List<String>>[]) {
      final known = list.any(
          (existing) => existing.isNotEmpty && file.isNotEmpty && existing[0] == file[0]);
      if (!known) list.add(file);
    }
    return list;
  }

  static Map<String, dynamic>? _firstLink(
      List<Map<String, dynamic>> links, String kind) {
    for (final link in links) {
      if (es(link['kind']) == kind) return link;
    }
    return null;
  }

  static Map<int, List<List<String>>> _groupByEpisode(
      String content, List<Map<String, dynamic>> files) {
    final byEpisode = <int, List<List<String>>>{};
    final marks = <MapEntry<int, int>>[];
    final marker = RegExp(
        r'(?:\bEpisode|\bEp\.?|\bE)\s*0*(\d{1,3})\b(?![^<]{0,6}Added)',
        caseSensitive: false);
    final downloadAt = RegExp(r'DOWNLOAD LINKS|Single Episodes? Link',
            caseSensitive: false)
        .firstMatch(content)
        ?.start ??
        -1;
    for (final match in marker.allMatches(content)) {
      if (match.start > downloadAt) {
        marks.add(MapEntry(eInt(match.group(1)), match.start));
      }
    }
    if (marks.isEmpty || files.isEmpty) return byEpisode;
    for (final file in files) {
      int? current;
      for (final mark in marks) {
        if (mark.value < eInt(file['end'])) current = mark.key;
      }
      if (current != null) {
        (byEpisode[current] ??= <List<String>>[]).add(
            <String>[es(file['id']), es(file['label'])]);
      }
    }
    return byEpisode;
  }

  static Map<String, dynamic> _collectPackEpisodes(
      List<dynamic> packData, int season) {
    final packEps = <String, Map<String, dynamic>>{};
    final packKeys = <String>[];
    for (final raw in packData) {
      final entry = eMap(raw);
      final data = eMap(entry['d']);
      if (data.isEmpty || !eTruthy(data['info'])) continue;
      final pk = eMap(entry['pk']);
      final label = es(pk['label'])
          .replaceAll(RegExp(r'\s*Links?\b', caseSensitive: false), '')
          .replaceAll(RegExp(r'\s+'), ' ')
          .trim();
      final info = eMap(data['info']);
      for (final key in info.keys) {
        final value = eMap(info[key]);
        final name = es(value['name']);
        if (name.isEmpty ||
            !RegExp(r'\.(mkv|mp4|avi)\b', caseSensitive: false)
                .hasMatch(name)) {
          continue;
        }
        final sem =
            RegExp(r'S(\d{1,2})\s?E(\d{1,3})', caseSensitive: false)
                .firstMatch(name);
        final em = sem != null
            ? null
            : RegExp(r'(?:\bE|\bEP|Episode)[ ._-]?(\d{1,3})\b',
                    caseSensitive: false)
                .firstMatch(name);
        if (sem == null && em == null) continue;
        final number =
            sem != null ? eInt(sem.group(1)) : season;
        final episodeNumber =
            eInt(sem != null ? sem.group(2) : em!.group(1));
        final compound = '$number:$episodeNumber';
        var pack = packEps[compound];
        if (pack == null) {
          pack = <String, dynamic>{
            'season': number,
            'episode': episodeNumber,
            'f': <List<String>>[],
          };
          packEps[compound] = pack;
          packKeys.add(compound);
        }
        final quality = _qualityFromText(name);
        (pack['f'] as List<List<String>>).add(<String>[
          key,
          label.isNotEmpty ? label : (quality.isNotEmpty ? quality : 'Auto'),
        ]);
      }
    }
    return <String, dynamic>{'packEps': packEps, 'packKeys': packKeys};
  }

  static List<Map<String, dynamic>> _assembleEpisodes({
    required int season,
    required List<Map<String, dynamic>> links,
    required Map<String, dynamic>? play,
    required Map<String, dynamic>? playData,
    required List<Map<String, dynamic>> files,
    required Map<int, List<List<String>>> byEpisode,
    required Map<String, Map<String, dynamic>> packEps,
    required List<String> packKeys,
  }) {
    final episodes = <Map<String, dynamic>>[];

    void pushPackOnly(String key) {
      final pack = packEps[key]!;
      final episode = eInt(pack['episode']);
      final fileList = [
        for (final file in pack['f'] as List<List<String>>)
          List<String>.from(file)
      ];
      episodes.add(<String, dynamic>{
        'season': eInt(pack['season']),
        'episode': episode,
        'ref': <String, dynamic>{'f': _addFiles(fileList, byEpisode[episode])},
      });
    }

    if (play != null) {
      final list =
          playData != null ? _playEpisodes(playData) : <Map<String, dynamic>>[];
      for (final item in list) {
        final episodeNumber = eInt(item['episode']);
        episodes.add(<String, dynamic>{
          'season': eTruthy(item['hasSeason']) ? item['season'] : season,
          'episode': episodeNumber,
          'ref': <String, dynamic>{
            'p': play['id'],
            'k': item['key'],
            'q': item['quality'],
            'st': item['streamtape'],
            'f': byEpisode[episodeNumber] ?? <List<String>>[],
          },
        });
      }
      if (episodes.length == 1 &&
          byEpisode.isEmpty &&
          packKeys.isEmpty) {
        final ref = episodes[0]['ref'] as Map<String, dynamic>;
        ref['f'] = <List<String>>[
          for (final file in files) <String>[es(file['id']), es(file['label'])]
        ];
      }
      if (packKeys.isNotEmpty) {
        final have = <String>{};
        for (final episode in episodes) {
          final key = '${eInt(episode['season'])}:${eInt(episode['episode'])}';
          have.add(key);
          final pack = packEps[key];
          if (pack != null) {
            final ref = episode['ref'] as Map<String, dynamic>;
            ref['f'] = _addFiles(
                (ref['f'] as List<List<String>>?) ?? <List<String>>[],
                pack['f'] as List<List<String>>);
          }
        }
        for (final key in packKeys) {
          if (!have.contains(key)) pushPackOnly(key);
        }
      }
    }

    if (episodes.isEmpty && packKeys.isNotEmpty) {
      for (final key in packKeys) {
        pushPackOnly(key);
      }
    }
    if (episodes.isEmpty && byEpisode.isNotEmpty) {
      final keys = byEpisode.keys.toList()..sort();
      for (final number in keys) {
        episodes.add(<String, dynamic>{
          'season': season,
          'episode': number,
          'ref': <String, dynamic>{'f': byEpisode[number]},
        });
      }
    }
    if (episodes.isEmpty && files.isNotEmpty) {
      episodes.add(<String, dynamic>{
        'season': season,
        'episode': 1,
        'ref': <String, dynamic>{
          'f': <List<String>>[
            for (final file in files)
              <String>[es(file['id']), es(file['label'])]
          ],
        },
      });
    }
    if (episodes.isEmpty) {
      final gd = links
          .where((link) =>
              es(link['kind']) == 'gdflix' &&
              !RegExp(r'\bpack\b|\bzip\b', caseSensitive: false)
                  .hasMatch(es(link['label'])))
          .toList();
      if (gd.isNotEmpty) {
        episodes.add(<String, dynamic>{
          'season': season,
          'episode': 1,
          'ref': <String, dynamic>{
            'g': <List<String>>[
              for (final link in gd.take(4))
                <String>[es(link['url']), es(link['label'])]
            ],
          },
        });
      }
    }
    return episodes;
  }

  Future<List<Map<String, dynamic>>> _postEpisodes(
      String content, String slug, String title) async {
    final season = _seasonOf(title, slug);
    final links = _parseKmhdLinks(content);
    final play = _firstLink(links, 'play');
    final files = _fileLinks(content);
    final byEpisode = _groupByEpisode(content, files);
    final packs =
        links.where((link) => es(link['kind']) == 'pack').take(4).toList();

    final packReplies = await eRunAll<Map<String, dynamic>>(
        packs, (raw) async {
      final pack = eMap(raw);
      final data = await _fetchKmhdData('pack', es(pack['id']));
      return <String, dynamic>{'pk': pack, 'd': data};
    });
    final playData = play == null
        ? null
        : await _fetchKmhdData('play', es(play['id']));
    final collected = _collectPackEpisodes(
        [for (final reply in packReplies) if (reply != null) reply], season);

    return _assembleEpisodes(
      season: season,
      links: links,
      play: play,
      playData: playData,
      files: files,
      byEpisode: byEpisode,
      packEps: collected['packEps'] as Map<String, Map<String, dynamic>>,
      packKeys: collected['packKeys'] as List<String>,
    );
  }

  // ---- resolving ----

  Future<String?> _touchMe(String fileId, String code) async {
    try {
      final response = await _request(
          '$_lnkBase/api/touchme/${Uri.encodeComponent(fileId)}?c=${Uri.encodeComponent(code)}',
          method: 'POST',
          headers: <String, String>{
            'User-Agent': _userAgent,
            'Referer': '$_lnkBase/play?id=xxx',
            'Origin': _lnkBase,
            'Accept': 'application/json',
            'Content-Type': 'application/x-www-form-urlencoded',
          },
          body: '');
      if (response == null) return null;
      final body = eHttpBody(response);
      if (body.trim().isEmpty) return null;
      final data = eMap(jsonDecode(body));
      final linkId = es(data['linkId']);
      if (es(data['status']) == 'Done' &&
          linkId.isNotEmpty &&
          linkId != 'None') {
        return linkId;
      }
      return null;
    } catch (_) {
      return null;
    }
  }

  Future<String?> _extractStreamTape(String embedUrl) async {
    final html =
        await _getText(embedUrl, <String, String>{'Referer': 'https://streamtape.com/'});
    if (html == null) return null;
    final script = RegExp(
            r"robotlink'\)\.innerHTML\s*=\s*'([^']*)'\s*\+\s*\('([^']+)'\)\.substring\(2\)\.substring\(1\)")
        .firstMatch(html);
    if (script != null) {
      final second = script.group(2) ?? '';
      final afterTwo = second.length > 2 ? second.substring(2) : '';
      final tail = afterTwo.length > 1 ? afterTwo.substring(1) : '';
      final built = (script.group(1) ?? '') + tail;
      return built.startsWith('//') ? 'https:$built' : built;
    }
    final match = RegExp(r'id="robotlink"[^>]*>([^<]+)<').firstMatch(html);
    if (match == null) return null;
    var url = (match.group(1) ?? '').trim();
    url = url.replaceFirst(RegExp(r'^\/(?=[^/])'), '//');
    if (url.startsWith('//')) return 'https:$url';
    if (url.startsWith('http')) return url;
    return null;
  }

  Future<List<String>> _resolveHubcloud(String pageUrl) async {
    try {
      final html = await _getText(
          pageUrl, <String, String>{'Referer': 'https://$_hbcBase/'});
      if (html == null) return const <String>[];
      var download =
          RegExp(r'''id=["']download["'][^>]*href=["']([^"']+)["']''')
                  .firstMatch(html)
                  ?.group(1) ??
              RegExp(r'''href=["']([^"']*hubcloud\.php[^"']+)["']''')
                  .firstMatch(html)
                  ?.group(1) ??
              '';
      if (download.isEmpty) return const <String>[];
      download = download.replaceAll('&amp;', '&');
      if (!RegExp(r'hubcloud\.php|gamerxyt').hasMatch(download)) {
        return RegExp(r'r2\.cloudflarestorage\.com|pixel\.hubcloud|pixeldrain')
                .hasMatch(download)
            ? <String>[download]
            : const <String>[];
      }
      final page = await _getText(
          download, <String, String>{'Referer': pageUrl});
      final out = <String>[];
      if (page == null) return out;
      final r2 = RegExp(
              r'''https://[^"'\s<>]*r2\.cloudflarestorage\.com[^"'\s<>]+''')
          .firstMatch(page)
          ?.group(0);
      if (r2 != null) out.add(r2.replaceAll('&amp;', '&'));
      final pixel = RegExp(r'''https://pixel\.hubcloud\.cx/\?id=[^"'\s<>]+''')
          .firstMatch(page)
          ?.group(0);
      if (pixel != null) out.add(pixel);
      if (out.isEmpty) {
        final pixeldrain = RegExp(
                r'https://pixeldrain\.(?:com|dev)/u/([A-Za-z0-9]+)')
            .firstMatch(page)
            ?.group(1);
        if (pixeldrain != null) {
          out.add('https://pixeldrain.com/api/file/$pixeldrain?download');
        }
      }
      return out;
    } catch (_) {
      return const <String>[];
    }
  }

  Future<String?> _unwrapInstant(String url) async {
    try {
      final response = await _request(url, headers: <String, String>{
        'User-Agent': _userAgent,
        'Range': 'bytes=0-0',
      });
      if (response == null) return url;
      final finalUrl = es(response['url']);
      final match = RegExp(r'[?&]url=([^&#]+)').firstMatch(finalUrl);
      if (match != null) {
        final inner = Uri.decodeComponent(match.group(1) ?? '');
        if (RegExp(r'^https?://', caseSensitive: false).hasMatch(inner)) {
          return inner;
        }
      }
      if (RegExp(r'\.pages\.dev/', caseSensitive: false).hasMatch(finalUrl)) {
        return null;
      }
      if (finalUrl.isNotEmpty &&
          finalUrl != url &&
          RegExp(r'^https?:', caseSensitive: false).hasMatch(finalUrl)) {
        return finalUrl;
      }
      return url;
    } catch (_) {
      return url;
    }
  }

  Future<Map<String, dynamic>> _gdPost(
      String host, String fid, String base, String action) async {
    try {
      final response = await _request('https://$host/$base/$fid',
          method: 'POST',
          headers: <String, String>{
            'User-Agent': _userAgent,
            'Referer': 'https://$host/file/$fid',
            'x-token': host,
            'Content-Type': 'application/x-www-form-urlencoded',
          },
          body:
              'action=$action&key=acbe2066696a1d44345698deb3d9ebf9ae9bbdfd&action_token=');
      if (response == null) return <String, dynamic>{};
      final body = eHttpBody(response);
      if (body.trim().isEmpty) return <String, dynamic>{};
      final data = jsonDecode(body);
      return data is Map ? eMap(data) : <String, dynamic>{};
    } catch (_) {
      return <String, dynamic>{};
    }
  }

  Future<String?> _googleDownload(String gid) async {
    final html = await _getText(
        'https://drive.usercontent.google.com/download?id=$gid&export=download',
        <String, String>{'Referer': 'https://drive.google.com/'});
    if (html == null) return null;
    final action =
        RegExp(r'action="([^"]+)"').firstMatch(html)?.group(1) ?? '';
    final fields = <String>[];
    for (final match
        in RegExp(r'name="([^"]+)"\s+value="([^"]*)"').allMatches(html)) {
      fields.add(
          '${match.group(1)}=${Uri.encodeComponent(match.group(2) ?? '')}');
    }
    return action.isNotEmpty && fields.isNotEmpty
        ? '$action?${fields.join('&')}'
        : null;
  }

  static void _collectGdLinks(
      String html, List<String> instant, List<String> direct) {
    for (final match in RegExp(
            r'''https://pub-[^\s"']+\.r2\.dev/[^\s"']+\?token=[^\s"']+''')
        .allMatches(html)) {
      final url = (match.group(0) ?? '').replaceAll('&amp;', '&');
      if (!direct.contains(url)) direct.add(url);
    }
    for (final match in RegExp(r'''https://[^"']*busycdn\.xyz/[^"']+''')
        .allMatches(html)) {
      final url = (match.group(0) ?? '').replaceAll('&amp;', '&');
      if (!instant.contains(url)) instant.add(url);
    }
  }

  Future<void> _postGdflix(
      String host, String fid, List<String> instant, List<String> direct) async {
    final replies = await eRunAll<Map<String, dynamic>>(
        <String>['instant', 'direct'], (raw) async {
      final action = es(raw);
      return _gdPost(host, fid, action == 'instant' ? 'mfile' : 'file', action);
    });
    final responses = <Map<String, dynamic>>[
      replies.isNotEmpty ? replies[0] ?? <String, dynamic>{} : <String, dynamic>{},
      replies.length > 1 ? replies[1] ?? <String, dynamic>{} : <String, dynamic>{},
    ];
    final instantUrl = es(responses[0]['url']).replaceAll('&amp;', '&');
    if (!eTruthy(responses[0]['error']) && instantUrl.startsWith('http')) {
      instant.add(instantUrl);
    }
    final directUrl = es(responses[1]['url']).replaceAll('&amp;', '&');
    if (eTruthy(responses[1]['error']) || !directUrl.startsWith('http')) return;
    if (!RegExp(r'drive\.google\.com').hasMatch(directUrl)) {
      direct.add(directUrl);
      return;
    }
    final gid =
        RegExp(r'[?&]id=([A-Za-z0-9_-]{10,})').firstMatch(directUrl)?.group(1);
    if (gid == null) return;
    final link = await _googleDownload(gid);
    if (link != null) direct.add(link);
  }

  Future<Map<String, dynamic>> _resolveGdflix(String pageUrl) async {
    final instant = <String>[];
    final direct = <String>[];
    final fid =
        RegExp(r'/file/([A-Za-z0-9]+)').firstMatch(pageUrl)?.group(1);
    if (fid == null) {
      return <String, dynamic>{'instant': instant, 'direct': direct};
    }
    final given =
        RegExp(r'^https?://([^/]+)').firstMatch(pageUrl)?.group(1);
    final hosts = <String>[];
    for (final host in <String?>[
      given != null && RegExp(r'gdflix\.', caseSensitive: false).hasMatch(given)
          ? given
          : null,
      ..._gdfBase,
    ]) {
      if (host != null && !hosts.contains(host)) hosts.add(host);
    }
    final pages = <List<String>>[
      for (final host in hosts) <String>[host, 'https://$host/file/$fid'],
      <String>[hosts.first, 'https://gdflix.dev/file/$fid'],
    ];

    Future<Map<String, dynamic>> readPages(
        int index, String html, String gdHost) async {
      if (index >= pages.length ||
          RegExp(r'busycdn\.xyz|r2\.dev').hasMatch(html)) {
        return <String, dynamic>{'html': html, 'host': gdHost};
      }
      final text = await _getText(pages[index][1],
          <String, String>{'Referer': 'https://${pages[index][0]}/'});
      return readPages(
          index + 1, text ?? '', text == null ? gdHost : pages[index][0]);
    }

    try {
      final found = await readPages(0, '', hosts.first);
      final html = es(found['html']);
      final gdHost = es(found['host']);
      _collectGdLinks(html, instant, direct);
      if (direct.isEmpty && instant.isEmpty) {
        await _postGdflix(gdHost, fid, instant, direct);
      }
    } catch (_) {
      // The original swallows this and still unwraps what it has.
    }

    final unwrapped = await eRunAll<String>(
        instant.take(3).toList(), (raw) => _unwrapInstant(es(raw)));
    final cleaned = <String>[];
    for (final url in unwrapped) {
      if (url != null && !cleaned.contains(url)) cleaned.add(url);
    }
    return <String, dynamic>{'instant': cleaned, 'direct': direct};
  }

  static Map<String, dynamic> _makeStream(String url, String host,
      String quality, Map<String, String> headers, int rank) {
    return <String, dynamic>{
      'url': url,
      'host': host,
      'quality': quality,
      'headers': headers,
      'rank': rank,
    };
  }

  static List<Map<String, dynamic>> _gdStreams(
      Map<String, dynamic> gd, String quality) {
    final out = <Map<String, dynamic>>[];
    for (final raw in eList(gd['instant'])) {
      out.add(_makeStream(es(raw), 'GDFlix Instant', quality,
          <String, String>{'User-Agent': _userAgent}, 2));
    }
    for (final raw in eList(gd['direct'])) {
      final url = es(raw);
      if (RegExp(r'drive\.google\.com/open').hasMatch(url)) continue;
      out.add(_makeStream(url, 'GDFlix', quality,
          <String, String>{'User-Agent': _userAgent}, 3));
    }
    return out;
  }

  Future<List<Map<String, dynamic>>> _tapeStreams(
      String embedUrl, String quality) async {
    final url = await _extractStreamTape(embedUrl);
    if (url == null || url.isEmpty) return const <Map<String, dynamic>>[];
    return <Map<String, dynamic>>[
      _makeStream(url, 'StreamTape', quality, <String, String>{
        'User-Agent': _userAgent,
        'Referer': 'https://streamtape.com/',
      }, 1)
    ];
  }

  Future<List<Map<String, dynamic>>> _hubcloudStreams(
      String pageUrl, String quality) async {
    final links = await _resolveHubcloud(pageUrl);
    return <Map<String, dynamic>>[
      for (final url in links)
        _makeStream(url, 'HubCloud', quality,
            <String, String>{'User-Agent': _userAgent}, 0)
    ];
  }

  Future<List<Map<String, dynamic>>> _streamsForFile(
      String fileId, String label, List<String> codes) async {
    final links =
        await eRunAll<String>(codes, (code) => _touchMe(fileId, es(code)));
    final mirrors = <String, String>{};
    for (var i = 0; i < codes.length; i++) {
      final link = i < links.length ? links[i] : null;
      if (link != null) mirrors[codes[i]] = link;
    }
    final quality = _qualityFromText(label);
    final jobs = <Future<List<Map<String, dynamic>>> Function()>[];

    final streamTape = es(mirrors['streamtape_res']);
    if (streamTape.isNotEmpty) {
      jobs.add(() => _tapeStreams(
          streamTape.startsWith('http')
              ? streamTape
              : 'https://streamtape.com/e/$streamTape',
          quality));
    }
    final hubdrive = es(mirrors['hubdrive_res']);
    if (hubdrive.isNotEmpty) {
      jobs.add(() => _hubcloudStreams(hubdrive, quality));
    }
    final gdflix = es(mirrors['gdflix_res']);
    if (gdflix.isNotEmpty) {
      jobs.add(() async {
        final gd = await _resolveGdflix(gdflix);
        return _gdStreams(gd, quality);
      });
    }

    final replies = await eRunAll<List<Map<String, dynamic>>>(
        jobs, (job) => (job as Future<List<Map<String, dynamic>>> Function())());
    return _flatten(replies);
  }

  Future<List<Map<String, dynamic>>> _playStreams(
      Map<String, dynamic> ref) async {
    final jobs = <Future<List<Map<String, dynamic>>> Function()>[
      () => _streamsForFile(
          es(ref['k']), '', <String>['hubdrive_res', 'gdflix_res']),
      () => es(ref['st']).isNotEmpty
          ? _tapeStreams('https://streamtape.com/e/${ref['st']}', '')
          : Future<List<Map<String, dynamic>>>.value(
              const <Map<String, dynamic>>[]),
    ];
    final replies = await eRunAll<List<Map<String, dynamic>>>(
        jobs, (job) => (job as Future<List<Map<String, dynamic>>> Function())());
    final all = _flatten(replies);
    for (final stream in all) {
      stream['quality'] = es(ref['q']);
    }
    return all;
  }

  static List<String> _pair(Object? raw) {
    final list = eList(raw);
    return <String>[
      es(list.isNotEmpty ? list[0] : null),
      es(list.length > 1 ? list[1] : null),
    ];
  }

  static bool _isHdFile(Object? raw) {
    final list = eList(raw);
    final quality = _qualityFromText(list.length > 1 ? list[1] : null);
    return quality == '1080p' || quality == '2160p';
  }

  Future<List<Map<String, dynamic>>> _streamsFromRef(
      Map<String, dynamic> ref) async {
    final jobs = <Future<List<Map<String, dynamic>>> Function()>[];
    if (eTruthy(ref['p']) && eTruthy(ref['k'])) {
      jobs.add(() => _playStreams(ref));
    }
    for (final raw in eList(ref['g']).take(4).where(_isHdFile).take(4)) {
      final pair = _pair(raw);
      jobs.add(() async {
        final gd = await _resolveGdflix(pair[0]);
        return _gdStreams(gd, _qualityFromText(pair[1]));
      });
    }
    for (final raw in eList(ref['f']).take(6).where(_isHdFile).take(6)) {
      final pair = _pair(raw);
      jobs.add(() => _streamsForFile(
          pair[0], pair[1], <String>['hubdrive_res', 'gdflix_res', 'streamtape_res']));
    }
    final replies = await eRunAll<List<Map<String, dynamic>>>(
        jobs, (job) => (job as Future<List<Map<String, dynamic>>> Function())());
    return _flatten(replies);
  }

  // ---- verification ----

  static String _headerValue(Map<String, dynamic> response, String name) {
    final headers = eMap(response['headers']);
    for (final entry in headers.entries) {
      if (entry.key.toLowerCase() == name) return es(entry.value);
    }
    return '';
  }

  /// A short range request: ok, dead (an html/zip error page) or unknown.
  Future<String> _probe(Map<String, dynamic> stream) async {
    try {
      final headers = <String, String>{
        for (final entry in eMap(stream['headers']).entries)
          entry.key: es(entry.value),
        'Range': 'bytes=0-2047',
      };
      final response = await _request(es(stream['url']), headers: headers);
      if (response == null) return 'unknown';
      final status = eInt(response['status']);
      // The original also reads statusText for a status of 0; the host map
      // here has no statusText, so that case stays unknown.
      if (status == 0) return 'unknown';
      if (status == 200 || status == 206) {
        if (eInt(_headerValue(response, 'content-length')) > 65536) {
          return 'unknown';
        }
        final body = eSlice(
            eHttpBody(response)
                .replaceFirst(RegExp('^\uFEFF'), '')
                .replaceFirst(RegExp(r'^\s+'), ''),
            0,
            600);
        if (RegExp(r'^<(!doctype|html|head|body)', caseSensitive: false)
            .hasMatch(body)) {
          return 'dead';
        }
        if (RegExp('^PK\u0003\u0004|^Rar!').hasMatch(body)) return 'dead';
        return 'ok';
      }
      if (status == 401 || status == 403 || status == 429) return 'unknown';
      return 'dead';
    } catch (_) {
      return 'unknown';
    }
  }

  Future<List<Map<String, dynamic>>> _verifyStreams(
      List<Map<String, dynamic>> list) async {
    final verdicts = await eRunAll<String>(list, (raw) => _probe(eMap(raw)));
    final ok = <Map<String, dynamic>>[];
    final unknown = <Map<String, dynamic>>[];
    for (var i = 0; i < list.length; i++) {
      final verdict = i < verdicts.length ? (verdicts[i] ?? 'unknown') : 'unknown';
      if (verdict == 'ok') {
        ok.add(list[i]);
      } else if (verdict == 'unknown') {
        unknown.add(list[i]);
      }
    }
    final keepCount = 3 - (ok.length < 2 ? ok.length : 2);
    final keep = unknown.take(keepCount < 0 ? 0 : keepCount).toList();
    return <Map<String, dynamic>>[...ok, ...keep];
  }

  // ---- tmdb and search ----

  static Map<String, dynamic>? _namesFrom(
      Map<String, dynamic> data, String mediaType) {
    final altBlock = eMap(data['alternative_titles']);
    final alts = eList(
        altBlock['results'] is List ? altBlock['results'] : altBlock['titles']);
    final altNames = <Object?>[];
    for (final raw in alts) {
      final alt = eMap(raw);
      if (es(alt['iso_3166_1']) == 'JP') altNames.add(alt['title']);
    }
    for (final raw in alts) {
      altNames.add(eMap(raw)['title']);
    }
    final rawNames = <Object?>[
      mediaType == 'tv' ? data['name'] : data['title'],
      mediaType == 'tv' ? data['original_name'] : data['original_title'],
      ...altNames,
    ];
    final names = <String>[];
    for (final raw in rawNames) {
      final name = es(raw);
      if (name.isEmpty || names.contains(name) || _normWords(name).isEmpty) {
        continue;
      }
      names.add(name);
    }
    if (names.isEmpty) return null;
    final date = es(data['release_date']).isNotEmpty
        ? es(data['release_date'])
        : es(data['first_air_date']);
    final year = eInt(eSlice(date, 0, 4));
    final animation =
        eList(data['genres']).any((genre) => eInt(eMap(genre)['id']) == 16);
    final japan = es(data['original_language']) == 'ja' ||
        eList(data['origin_country']).any((country) => es(country) == 'JP') ||
        eList(data['production_countries'])
            .any((country) => es(eMap(country)['iso_3166_1']) == 'JP');
    return <String, dynamic>{
      'names': names.take(6).toList(),
      'year': year != 0 ? year : null,
      'animation': animation,
      'anime': animation && japan,
    };
  }

  Future<Map<String, dynamic>?> _getTmdbNames(
      String tmdbId, String mediaType) async {
    final endpoint = mediaType == 'tv' ? 'tv' : 'movie';
    final data = await eTmdb('/$endpoint/$tmdbId',
        <String, String>{'append_to_response': 'alternative_titles'});
    if (data.isEmpty) return null;
    return _namesFrom(data, mediaType);
  }

  static List<String> _buildQueries(List<String> names) {
    final queries = <String>[];
    for (var i = 0; i < names.length; i++) {
      final name = names[i];
      final words = _normWords(name);
      var longest = '';
      for (final word in words) {
        if (word.length > longest.length) longest = word;
      }
      final variants = i < 2
          ? <String>[name, words.join('-'), longest.isEmpty ? name : longest]
          : <String>[name];
      for (final variant in variants) {
        if (variant.isNotEmpty && !queries.contains(variant)) {
          queries.add(variant);
        }
      }
    }
    return queries.take(10).toList();
  }

  Future<List<Map<String, dynamic>>> _searchSite(
      String site, String query) async {
    try {
      final items = await _fetchItems(
          '$site/__data.json?x-sveltekit-invalidated=01&q=${Uri.encodeComponent(query)}&page=1');
      return <Map<String, dynamic>>[
        for (final item in items)
          <String, dynamic>{...eMap(item), 'site': site}
      ];
    } catch (_) {
      return const <Map<String, dynamic>>[];
    }
  }

  Future<List<Map<String, dynamic>>> _searchPosts(
      List<String> sites, List<String> queries) async {
    final seen = <String>{};
    final found = <Map<String, dynamic>>[];

    void add(List<List<Map<String, dynamic>>?> lists) {
      for (final list in lists) {
        for (final item in list ?? const <Map<String, dynamic>>[]) {
          final slug = es(item['slug']);
          final key = slug.isNotEmpty ? '${item['site']}/$slug' : null;
          if (key != null && seen.add(key)) found.add(item);
        }
      }
    }

    final pairs = <List<String>>[];
    for (final site in sites) {
      for (final query in queries) {
        pairs.add(<String>[site, query]);
      }
    }
    final lists = await eRunAll<List<Map<String, dynamic>>>(pairs, (pair) {
      final values = (pair as List).cast<String>();
      return _searchSite(values[0], values[1]);
    });
    add(lists);
    return found;
  }

  List<Map<String, dynamic>> _scorePosts(List<Map<String, dynamic>> found,
      List<String> names, int? year, String mediaType, int season) {
    final wanted = <List<String>>[for (final name in names) _normWords(name)];
    final scored = <Map<String, dynamic>>[];
    for (final item in found) {
      final title = es(item['post_title']).isNotEmpty
          ? es(item['post_title'])
          : es(item['slug']);
      if (RegExp(r'\bzip\b', caseSensitive: false).hasMatch(title)) continue;
      final isSeason =
          RegExp(r'\bSeason\s*\d+|\bS\d{1,2}\b', caseSensitive: false)
                  .hasMatch(title) ||
              RegExp(r'-s\d{1,2}(?:-|$)', caseSensitive: false)
                  .hasMatch(es(item['slug']));
      if (mediaType == 'tv') {
        if (_seasonOf(title, item['slug']) != season) continue;
      } else {
        if (isSeason) continue;
        final parsedYear = _parseTitle(title)['year'];
        if (year != null &&
            parsedYear != null &&
            ((parsedYear as int) - year).abs() > 1) {
          continue;
        }
      }

      final bare = _normWords(es(_parseTitle(title)['name']).replaceAll(
          RegExp(
              r'\(Season\s*\d+\)|\bSeason\s*\d+\b|\bS\d{1,2}\b|\((?:19|20)\d{2}(?:[-\u2013]\d{2,4})?\)',
              caseSensitive: false),
          ' '));
      final bareJoined = bare.join(' ');
      final titleWords = ' ${_normWords(title).join(' ')} ';
      final titleJoined = titleWords.replaceAll(' ', '');
      var best = -1;
      for (final words in wanted) {
        if (words.isEmpty) continue;
        if (words.join(' ') == bareJoined) {
          best = 0;
          break;
        }
        final every = words.every((word) =>
            titleWords.contains(' $word') || titleJoined.contains(word));
        if (every) best = 1;
      }
      if (best >= 0) scored.add(<String, dynamic>{'it': item, 'score': best});
    }

    final indexed = <MapEntry<int, Map<String, dynamic>>>[
      for (var i = 0; i < scored.length; i++) MapEntry(i, scored[i])
    ];
    indexed.sort((a, b) {
      final byScore =
          eInt(a.value['score']).compareTo(eInt(b.value['score']));
      if (byScore != 0) return byScore;
      return a.key.compareTo(b.key);
    });
    return <Map<String, dynamic>>[
      for (final entry in indexed) eMap(entry.value['it'])
    ];
  }

  static Map<String, dynamic>? _findEpisode(List<Map<String, dynamic>> episodes,
      String mediaType, int season, int episode) {
    if (mediaType != 'tv') return episodes.isEmpty ? null : episodes[0];
    for (final entry in episodes) {
      if (eInt(entry['season']) == season &&
          eInt(entry['episode']) == episode) {
        return entry;
      }
    }
    return null;
  }

  Future<Map<String, dynamic>?> _refFor(Map<String, dynamic> item,
      String mediaType, int season, int episode) async {
    try {
      final content =
          await _fetchPostContent(es(item['site']), es(item['slug']));
      if (content.isEmpty) return null;
      final title = '${es(item['post_title'])} ${es(item['slug'])}';
      final episodes = await _postEpisodes(content, es(item['slug']), title);
      final hit = _findEpisode(episodes, mediaType, season, episode);
      return hit == null
          ? null
          : <String, dynamic>{'ref': hit['ref'], 'site': item['site']};
    } catch (_) {
      return null;
    }
  }

  /// Flattens lists, dropping the nulls eRunAll produced.
  static List<T> _flatten<T>(List<List<T>?> lists) {
    final out = <T>[];
    for (final list in lists) {
      if (list != null) out.addAll(list);
    }
    return out;
  }

  Future<List<Map<String, dynamic>>> _gather(
      List<Map<String, dynamic>?> refs) async {
    final kept = <Map<String, dynamic>>[
      for (final ref in refs)
        if (ref != null) ref
    ];
    final replies = await eRunAll<List<Map<String, dynamic>>>(
        kept, (raw) async {
      final entry = eMap(raw);
      final list = await _streamsFromRef(eMap(entry['ref']));
      for (final stream in list) {
        stream['site'] = entry['site'];
      }
      return list;
    });
    return _flatten(replies);
  }

  Future<List<Map<String, dynamic>>> _collectPosts(
      List<Map<String, dynamic>> posts,
      String mediaType,
      int season,
      int episode) async {
    final refs = await eRunAll<Map<String, dynamic>>(posts,
        (post) => _refFor(eMap(post), mediaType, season, episode));
    return _gather(refs);
  }

  static List<Map<String, dynamic>> _rankUnique(
      List<Map<String, dynamic>> all) {
    final indexed = <MapEntry<int, Map<String, dynamic>>>[
      for (var i = 0; i < all.length; i++) MapEntry(i, all[i])
    ];
    indexed.sort((a, b) {
      final byQuality = _qualityRank(b.value['quality'])
          .compareTo(_qualityRank(a.value['quality']));
      if (byQuality != 0) return byQuality;
      final byRank = eInt(a.value['rank']).compareTo(eInt(b.value['rank']));
      if (byRank != 0) return byRank;
      return a.key.compareTo(b.key);
    });
    final seen = <String>{};
    final out = <Map<String, dynamic>>[];
    for (final entry in indexed) {
      final key = es(entry.value['url']).split('?').first;
      if (!seen.add(key)) continue;
      out.add(entry.value);
    }
    return out;
  }

  static bool _isHdStream(Map<String, dynamic> stream) =>
      stream['quality'] == '1080p' || stream['quality'] == '2160p';

  static List<Map<String, dynamic>> _pickOnePerHost(
      List<Map<String, dynamic>> verified) {
    final taken = <String>{};
    final out = <Map<String, dynamic>>[];
    for (final stream in verified) {
      final key = '${es(stream['host'])}|${es(stream['quality'])}';
      if (!taken.add(key)) continue;
      out.add(stream);
    }
    return out;
  }

  static EStream _toStream(Map<String, dynamic> stream) {
    final site = es(stream['site']) == _tvBase
        ? 'KatDrama'
        : es(stream['site']) == _movieBase
            ? 'KatMovie'
            : 'PikaHD';
    final quality = es(stream['quality']);
    final label =
        '$site • ${es(stream['host'])}${quality.isNotEmpty ? ' • $quality' : ''}';
    return EStream(
      url: es(stream['url']),
      label: label,
      quality: quality.isEmpty ? 'Unknown' : quality,
      headers: <String, String>{
        for (final entry in eMap(stream['headers']).entries)
          entry.key: es(entry.value)
      },
    );
  }

  Future<List<EStream>> _streamsFromSites(Map<String, dynamic> meta,
      List<String> sites, String mediaType, int season, int episode) async {
    final names = <String>[
      for (final name in eList(meta['names'])) es(name)
    ];
    final found = await _searchPosts(sites, _buildQueries(names));
    if (found.isEmpty) return const <EStream>[];
    final scored = _scorePosts(
        found, names, meta['year'] is int ? meta['year'] as int : null, mediaType, season);
    final perSite = <String, int>{};
    final posts = <Map<String, dynamic>>[];
    for (final item in scored) {
      final site = es(item['site']);
      final count = (perSite[site] ?? 0) + 1;
      perSite[site] = count;
      if (count <= 3) posts.add(item);
    }
    if (posts.isEmpty) return const <EStream>[];
    final all = await _collectPosts(posts, mediaType, season, episode);
    final hd = _rankUnique(all).where(_isHdStream).toList();
    if (hd.isEmpty) return const <EStream>[];
    final verified = await _verifyStreams(hd);
    return <EStream>[
      for (final stream in _pickOnePerHost(verified)) _toStream(stream)
    ];
  }

  static List<String> _pickSites(
      Map<String, dynamic> meta, String mediaType) {
    if (eTruthy(meta['anime'])) return <String>[_animeBase];
    final sites = mediaType == 'tv' ? <String>[_tvBase] : <String>[_tvBase, _movieBase];
    if (eTruthy(meta['animation'])) sites.add(_animeBase);
    return sites;
  }
}

/// Mutual recursion for [QorvaSource._devalueResolve]: a flattened array
/// where numbers are indexes into the array itself.
class _DevalueResolver {
  _DevalueResolver(this.arr)
      : resolved = List<dynamic>.filled(arr.length, null),
        done = List<bool>.filled(arr.length, false),
        busy = List<bool>.filled(arr.length, false);

  final List<dynamic> arr;
  final List<dynamic> resolved;
  final List<bool> done;
  final List<bool> busy;

  dynamic get(int index) {
    if (index < 0 || index >= arr.length) return index;
    if (done[index]) return resolved[index];
    if (busy[index]) return null;
    busy[index] = true;
    final value = arr[index];
    resolved[index] = value is num ? value : walk(value);
    busy[index] = false;
    done[index] = true;
    return resolved[index];
  }

  dynamic walk(dynamic value) {
    if (value is num) return get(value.toInt());
    if (value is List) return <dynamic>[for (final item in value) walk(item)];
    if (value is Map) {
      final out = <String, dynamic>{};
      for (final entry in value.entries) {
        out[es(entry.key)] = walk(entry.value);
      }
      return out;
    }
    return value;
  }
}
