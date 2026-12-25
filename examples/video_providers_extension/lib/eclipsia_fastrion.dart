// SweetFox, ported from the Eclipsia CloudStream source `fastrion.js`.
//
// Fuses four back-ends behind one provider: PunkFlix (Cinezo player JSON with
// an HLS master), VidOut (plain m3u8 index), VidQueen (JSON sources) and
// BikiniFlix (signed asset playlist). The merged list is deduped by url and
// sorted by quality.

import 'eclipsia_framework.dart';

class FastrionSource extends ESiteSource {
  @override
  String get id => 'fastrion';

  @override
  String get name => 'Fastrion.';

  @override
  String get siteUrl => 'https://eclq.eu.cc';

  static const String _provider = 'SweetFox';
  static const String _voApi = 'https://eclq.eu.cc';
  static const String _pfApi = 'https://punkflix.net';
  static const String _vgApi = 'https://q.vidgold.vip';
  static const String _bfApi = 'https://media.bikiniflix.xyz';
  static const String _pfOrigin = 'https://player.cinezo.live';
  static const String _vgOrigin = 'https://player.vidqueen.st';
  static const String _bfOrigin = 'https://bikiniflix.xyz';
  static const String _userAgent =
      'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 '
      '(KHTML, like Gecko) Chrome/157.0.0.0 Safari/537.36';
  static const Map<String, int> _sort = <String, int>{
    '2160p': 4,
    '1440p': 3,
    '1080p': 2,
    '720p': 1,
  };

  @override
  Future<List<EStream>> streams(EQuery query) => guard(() async {
        if (!query.isMovie && !query.isTv) return const <EStream>[];
        if (!RegExp(r'^\d+$').hasMatch(query.tmdbId)) return const <EStream>[];
        if (query.isTv && (query.season <= 0 || query.episode <= 0)) {
          return const <EStream>[];
        }

        final id = query.tmdbId;
        final isTv = query.isTv;
        final season = query.season;
        final episode = query.episode;

        final replies = await eRunAll<List<EStream>>(
          <Future<List<EStream>> Function()>[
            () => _fetchPunkflix(id, isTv, season, episode),
            () => _fetchVidout(id, isTv, season, episode),
            () => _fetchVidqueen(id, isTv, season, episode),
            () => _fetchBikiniflix(id, isTv, season, episode),
          ],
          (task) => (task as Future<List<EStream>> Function())(),
        );

        final seen = <String>{};
        final merged = <EStream>[];
        for (final reply in replies) {
          for (final stream in reply ?? const <EStream>[]) {
            if (!seen.add(stream.url)) continue;
            merged.add(stream);
          }
        }
        final indexed = <MapEntry<int, EStream>>[
          for (var i = 0; i < merged.length; i++) MapEntry(i, merged[i])
        ];
        indexed.sort((a, b) {
          final byQuality = (_sort[b.value.quality] ?? 0) -
              (_sort[a.value.quality] ?? 0);
          return byQuality != 0 ? byQuality : a.key - b.key;
        });
        return [for (final entry in indexed) entry.value];
      });

  Future<List<EStream>> _fetchPunkflix(
      String id, bool isTv, int season, int episode) async {
    const source = 'Cinezo • PunkFlix';
    final headers = <String, String>{
      'User-Agent': _userAgent,
      'Referer': '$_pfOrigin/',
      'Origin': _pfOrigin,
    };
    final path = isTv ? 'tv/$id/$season/$episode' : 'movie/$id';
    final data = await eFetchJson('$_pfApi/$path.json',
        headers: _withAccept(headers));
    final stream = data is Map ? eMap(data['stream']) : <String, dynamic>{};
    final hls = es(stream['hls']).isNotEmpty
        ? es(stream['hls'])
        : es(stream['original']);
    if (hls.isEmpty) return const <EStream>[];

    final resolution = data is Map ? eMap(data['quality'])['resolution'] : null;
    final fallback = <EStream>[
      _createStream(source, hls, _qualityOf(resolution), headers),
    ];

    final response = await eHttp(hls, headers: headers);
    final status = eInt(response['status']);
    final base = eHttpUrl(response, hls);
    final text = status >= 200 && status < 300 ? eHttpBody(response) : '';

    final best = <String, _Variant>{};
    final order = <String>[];
    for (final match in RegExp(r'#EXT-X-STREAM-INF:([^\r\n]*)\r?\n([^\r\n#][^\r\n]*)')
        .allMatches(text)) {
      final attrs = match.group(1) ?? '';
      final resMatch = RegExp(r'RESOLUTION=(\d+x\d+)').firstMatch(attrs);
      final quality = _qualityOf(resMatch?.group(1));
      final bwMatch = RegExp(r'BANDWIDTH=(\d+)').firstMatch(attrs);
      final bw = eInt(bwMatch?.group(1));
      final url = _absUrl(base, (match.group(2) ?? '').trim());
      if (!best.containsKey(quality)) {
        order.add(quality);
        best[quality] = _Variant(bw: bw, attrs: attrs, url: url);
      } else if (bw > best[quality]!.bw) {
        best[quality] = _Variant(bw: bw, attrs: attrs, url: url);
      }
    }

    final top = <String>['2160p', '1440p', '1080p', '720p', '480p', '360p']
        .firstWhere((key) => best.containsKey(key), orElse: () => '');
    final separate =
        order.any((key) => RegExp(r'(AUDIO|SUBTITLES)="').hasMatch(best[key]!.attrs));
    if (order.isNotEmpty && (order.length == 1 || separate)) {
      return <EStream>[_createStream(source, hls, top, headers)];
    }
    if (order.isEmpty) return fallback;
    return <EStream>[
      for (final key in order)
        _createStream(source, best[key]!.url, key, headers),
    ];
  }

  Future<List<EStream>> _fetchVidout(
      String id, bool isTv, int season, int episode) async {
    final headers = <String, String>{'Referer': '$_voApi/'};
    if (isTv) {
      final epKey = '$episode';
      final seasonKey = '$season';
      final replies = await Future.wait<dynamic>(<Future<dynamic>>[
        eFetchJson('$_voApi/hls/tv/$id/S$season.json'),
        eFetchJson(
            '$_voApi/sub/tv/$id/$seasonKey/$epKey/subtitles.json'),
      ]);
      final index = replies[0];
      if (index is! Map) return const <EStream>[];
      final map = eMap(index);
      // m[e] and m[ep] are the same property once the number is coerced.
      final text = es(map[epKey]);
      return _isHttp(text)
          ? <EStream>[
              _createStream(
                  'VidOut', text, '1080p', headers, _parseSubs(replies[1]))
            ]
          : const <EStream>[];
    }
    final replies = await Future.wait<dynamic>(<Future<dynamic>>[
      eFetch('$_voApi/hls/movie/$id'),
      eFetchJson('$_voApi/sub/movie/$id/subtitles.json'),
    ]);
    final url = es(replies[0]).trim();
    if (!_isHttp(url)) return const <EStream>[];
    return <EStream>[
      _createStream('VidOut', url, '1080p', headers, _parseSubs(replies[1]))
    ];
  }

  Future<List<EStream>> _fetchVidqueen(
      String id, bool isTv, int season, int episode) async {
    const servers = <Map<String, String>>[
      <String, String>{'key': 's1', 'name': 'Bloodstone'},
      <String, String>{'key': 's7', 'name': 'Amethyst'},
    ];
    // runChain on the phone branch is just runAll over both servers.
    final replies = await eRunAll<List<EStream>>(servers, (raw) async {
      final server = eMap(raw);
      final key = es(server['key']);
      final path = isTv
          ? 'tv?id=$id&season=$season&episode=$episode'
          : 'movie?id=$id';
      final data = await eFetchJson(
        '$_vgApi/$path&mode=json&sources=$key',
        headers: <String, String>{
          'User-Agent': _userAgent,
          'Accept': '*/*',
          'Accept-Language': 'en-US,en;q=0.9',
          'Sec-Fetch-Site': 'cross-site',
          'Sec-Fetch-Mode': 'cors',
          'Sec-Fetch-Dest': 'empty',
          'Origin': _vgOrigin,
          'Referer': '$_vgOrigin/',
        },
      );
      if (data is! Map) return const <EStream>[];
      final source = eMap(data['source']);
      final url = es(source['url']);
      if (url.isEmpty) return const <EStream>[];
      final name = es(source['label']).isNotEmpty
          ? es(source['label'])
          : es(server['name']);
      return <EStream>[
        _createStream('VidQueen • $name', url, '1080p', <String, String>{
          'User-Agent': _userAgent,
          'Origin': _vgOrigin,
          'Referer': '$_vgOrigin/',
        }),
      ];
    });
    return <EStream>[
      for (final reply in replies) ...?reply,
    ];
  }

  Future<List<EStream>> _fetchBikiniflix(
      String id, bool isTv, int season, int episode) async {
    final headers = <String, String>{
      'User-Agent': _userAgent,
      'Origin': _bfOrigin,
      'Referer': '$_bfOrigin/',
    };
    final meta = await eTmdb(isTv ? '/tv/$id' : '/movie/$id');
    final year = es(meta['release_date']).isNotEmpty
        ? es(meta['release_date'])
        : es(meta['first_air_date']);
    final shortYear = year.length >= 4 ? year.substring(0, 4) : year;
    final title = es(meta['title']).isNotEmpty
        ? es(meta['title'])
        : (es(meta['name']).isNotEmpty ? es(meta['name']) : 'Unknown');
    final path = isTv ? 'tv/$id/$season/$episode' : 'movie/$id';
    final yearParam =
        RegExp(r'^\d{4}$').hasMatch(shortYear) ? '&year=$shortYear' : '';
    final answer = await eFetchJson(
      '$_bfApi/source1/$path?format=png&title=${Uri.encodeComponent(title)}$yearParam',
      headers: headers,
    );
    if (answer is! Map) return const <EStream>[];
    final asset = eMap(answer);
    final assetUrl = es(asset['url']);
    if (!RegExp(r'^/asset/bikini1/[\w-]+(?:\.m3u8)?$').hasMatch(assetUrl)) {
      return const <EStream>[];
    }
    if (asset['encoded'] != null && es(asset['encoded']) != 'none') {
      return const <EStream>[];
    }
    final playlist = '$_bfApi$assetUrl';
    final text = await eFetch(playlist, headers: headers);
    if (!RegExp(r'^\s*#EXTM3U').hasMatch(text)) return const <EStream>[];

    var top = '';
    var height = 0;
    for (final match in RegExp(r'RESOLUTION=(\d+)x(\d+)').allMatches(text)) {
      final h = eInt(match.group(2));
      if (h > height) {
        height = h;
        top = '${match.group(1)}x${match.group(2)}';
      }
    }

    final subtitles = <ESubtitle>[];
    for (final rawCaption in eList(asset['captions'])) {
      final caption = eMap(rawCaption);
      final url = es(caption['url']);
      if (!RegExp(r'^/asset/bikini1/[\w-]+$').hasMatch(url)) continue;
      final language = es(caption['language']).isNotEmpty
          ? es(caption['language'])
          : (es(caption['label']).isNotEmpty ? es(caption['label']) : 'Unknown');
      final label = es(caption['label']).isNotEmpty
          ? es(caption['label'])
          : (es(caption['language']).isNotEmpty
              ? es(caption['language'])
              : 'Unknown');
      subtitles.add(ESubtitle(
          url: '$_bfApi$url', label: label, language: language));
    }

    return <EStream>[
      _createStream('Server I', playlist, _qualityOf(top), headers, subtitles,
          'BikiniFlix'),
    ];
  }

  static EStream _createStream(
    String source,
    String url,
    String quality,
    Map<String, String> headers, [
    List<ESubtitle> subtitles = const <ESubtitle>[],
    String provider = _provider,
  ]) {
    final label = '$provider • $source';
    return EStream(
      url: url,
      label: label,
      quality: quality,
      headers: headers,
      subtitles: subtitles,
    );
  }

  static Map<String, String> _withAccept(Map<String, String> headers) =>
      <String, String>{...headers, 'Accept': '*/*'};

  static bool _isHttp(String value) => value.startsWith('http');

  /// Subtitle tracks from a JSON reply: `{subtitles: {lang: url}}` or a bare
  /// `{lang: url}` map.
  static List<ESubtitle> _parseSubs(dynamic raw) {
    if (raw is! Map) return const <ESubtitle>[];
    final data = eMap(raw);
    final map = data['subtitles'] is Map ? eMap(data['subtitles']) : data;
    final subs = <ESubtitle>[];
    for (final entry in map.entries) {
      final url = entry.value;
      if (url is! String || !_isHttp(url)) continue;
      subs.add(ESubtitle(url: url, label: entry.key, language: entry.key));
    }
    return subs;
  }

  static String _qualityOf(Object? raw) {
    final match = RegExp(r'^(\d+)x(\d+)$').firstMatch(es(raw));
    if (match == null) return '1080p';
    final w = eInt(match.group(1));
    final h = eInt(match.group(2));
    if (h >= 2000 || w >= 3600) return '2160p';
    if (h >= 1300 || w >= 2400) return '1440p';
    if (w >= 1800) return '1080p';
    if (w >= 1200) return '720p';
    return w >= 700 ? '480p' : '360p';
  }

  static String _absUrl(String base, String rel) {
    if (RegExp(r'^https?:').hasMatch(rel)) return rel;
    if (rel.startsWith('//')) {
      final scheme = base.split('//').first;
      return '$scheme$rel';
    }
    if (rel.startsWith('/')) {
      final match = RegExp(r'^https?://[^/?#]+').firstMatch(base);
      return '${match?.group(0) ?? ''}$rel';
    }
    final path = base.replaceAll(RegExp(r'[?#].*$'), '');
    final cut = path.lastIndexOf('/');
    return '${cut < 0 ? '' : path.substring(0, cut + 1)}$rel';
  }
}

class _Variant {
  const _Variant({required this.bw, required this.attrs, required this.url});

  final int bw;
  final String attrs;
  final String url;
}
