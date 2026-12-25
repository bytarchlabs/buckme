// TungTube, ported from the Eclipsia CloudStream source `zevran.js`.
//
// The stream list API returns cached torrents; up to three (one per quality
// tier) are handed to /api/play, which answers with a ready playback url. Each
// result is labelled with the language/source/codec metadata parsed from the
// release name.

import 'dart:convert';

import 'eclipsia_framework.dart';

class ZevranSource extends ESiteSource {
  @override
  String get id => 'zevran';

  @override
  String get name => 'Zevran.';

  @override
  String get siteUrl => 'https://media.tung.download';

  static const String _provider = 'TungTube';
  static const String _base = 'https://media.tung.download';
  static const String _tmdbApi = 'https://api.themoviedb.org/3';
  static const String _userAgent =
      'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 '
      '(KHTML, like Gecko) Chrome/157.0.0.0 Safari/537.36';
  static const String _separator = ' • ';

  @override
  Future<List<EStream>> streams(EQuery eQuery) => guard(() async {
        final query = _buildQuery(eQuery);
        if (query == null) return const <EStream>[];
        final isTvShow = eTruthy(query['isTvShow']);
        final seasonNumber = eInt(query['seasonNumber']);
        final episodeNumber = eInt(query['episodeNumber']);
        final tmdbId = es(query['resolvedTmdbId']);

        final apiHeaders = <String, String>{
          'User-Agent': _userAgent,
          'Referer': '$_base/',
          'Origin': _base,
        };
        final streamListUrl = isTvShow
            ? '$_base/api/streams/tv/$tmdbId?season=$seasonNumber&episode=$episodeNumber&hevc=1'
            : '$_base/api/streams/movie/$tmdbId?hevc=1';

        final replies = await eRunAll<dynamic>(<dynamic>[
          <String, dynamic>{
            'url': '$_tmdbApi/${isTvShow ? 'tv' : 'movie'}/$tmdbId?api_key=${Uri.encodeComponent(kTmdbKey)}',
            'headers': null,
          },
          <String, dynamic>{'url': streamListUrl, 'headers': apiHeaders},
        ], (rawRequest) {
          final request = eMap(rawRequest);
          final rawHeaders = request['headers'];
          return _fetchJson(es(request['url']),
              headers: rawHeaders is Map
                  ? <String, String>{
                      for (final entry in rawHeaders.entries)
                        es(entry.key): es(entry.value)
                    }
                  : null);
        });

        final details = eMap(replies[0]);
        final streamList = replies[1];

        final releaseYear = es(eTruthy(details['release_date'])
                ? details['release_date']
                : details['first_air_date'])
            .split('-')[0];

        int? runtimeMinutes;
        if (isTvShow) {
          final runTimes = eList(details['episode_run_time']);
          final lastEpisode = eMap(details['last_episode_to_air']);
          final first = runTimes.isEmpty ? 0 : eInt(runTimes[0]);
          final last = eInt(lastEpisode['runtime']);
          runtimeMinutes = first != 0 ? first : (last != 0 ? last : null);
        } else {
          final runtime = eInt(details['runtime']);
          runtimeMinutes = runtime != 0 ? runtime : null;
        }

        final playbackTitle = eTruthy(details['title'])
            ? es(details['title'])
            : (eTruthy(details['name']) ? es(details['name']) : tmdbId);
        final playbackLabel = isTvShow
            ? '$playbackTitle S$seasonNumber:E$episodeNumber'
            : (releaseYear.isNotEmpty
                ? '$playbackTitle $releaseYear'
                : playbackTitle);

        final cachedTorrents = <Map<String, dynamic>>[];
        for (final raw in eList(eMap(streamList)['items'])) {
          final item = eMap(raw);
          if (eTruthy(item['cached']) &&
              eTruthy(item['info_hash']) &&
              eTruthy(item['magnet'])) {
            cachedTorrents.add(item);
          }
        }

        final playResults =
            await eRunAll<Map<String, dynamic>>(
                _selectCachedTorrents(cachedTorrents), (rawTorrent) async {
          final torrent = eMap(rawTorrent);
          final body = <String, dynamic>{
            'info_hash': torrent['info_hash'],
            'magnet': torrent['magnet'],
            if (isTvShow) 'season': seasonNumber,
            if (isTvShow) 'episode': episodeNumber,
            'label': playbackLabel,
          };
          final playResult = await _fetchJson('$_base/api/play',
              method: 'POST',
              headers: <String, String>{
                'Content-Type': 'application/json',
                'User-Agent': _userAgent,
                'Referer': '$_base/',
                'Origin': _base,
              },
              body: jsonEncode(body));
          final play = eMap(playResult);
          return es(play['state']) == 'ready' && eTruthy(play['url'])
              ? <String, dynamic>{'torrent': torrent, 'playResult': play}
              : null;
        });

        final seenUrls = <String>[];
        final entries = <Map<String, dynamic>>[];
        for (final raw in playResults) {
          if (raw == null) continue;
          final entry = eMap(raw);
          final play = eMap(entry['playResult']);
          final torrent = eMap(entry['torrent']);
          final sizeBytes = eDouble(eTruthy(play['size'])
              ? play['size']
              : torrent['size']);
          final releaseText =
              '${es(play['file'])} ${es(torrent['title'])}'.toLowerCase();
          final resolution = RegExp(r'\b(?:2160p|4k|uhd)\b').hasMatch(releaseText)
              ? '2160p'
              : RegExp(r'\b(?:1080p|fhd)\b').hasMatch(releaseText)
                  ? '1080p'
                  : RegExp(r'\b(?:720p|hd)\b').hasMatch(releaseText)
                      ? '720p'
                      : RegExp(r'\b(?:480p|sd)\b').hasMatch(releaseText)
                          ? '480p'
                          : '1080p';
          final sizeLabel = sizeBytes >= 1073741824
              ? '${(sizeBytes / 1073741824).toStringAsFixed(1)} GB'
              : (sizeBytes > 0
                  ? '${(sizeBytes / 1048576).round()} MB'
                  : '');
          final display = _enrichMetadata(
              releaseText, resolution, sizeLabel, sizeBytes, runtimeMinutes);
          final playUrl = es(play['url']);
          final url = playUrl.startsWith('http') ? playUrl : '$_base$playUrl';
          if (seenUrls.contains(url)) continue;
          seenUrls.add(url);
          entries.add(<String, dynamic>{
            'title': display['title'],
            'quality': display['quality'],
            'url': url,
            'headers': <String, String>{
              'User-Agent': _userAgent,
              'Referer': '$_base/',
            },
            'sizeBytes': sizeBytes,
            'resolutionRank':
                const <String>['480p', '720p', '1080p', '2160p'].indexOf(resolution),
          });
        }

        final positioned = <Map<String, dynamic>>[
          for (var i = 0; i < entries.length; i++)
            <String, dynamic>{'stream': entries[i], 'position': i}
        ];
        positioned.sort((a, b) {
          final streamA = eMap(a['stream']);
          final streamB = eMap(b['stream']);
          final byRank =
              eInt(streamB['resolutionRank']) - eInt(streamA['resolutionRank']);
          if (byRank != 0) return byRank;
          final bySize = eDouble(streamB['sizeBytes']) - eDouble(streamA['sizeBytes']);
          if (bySize != 0) return bySize > 0 ? 1 : -1;
          return eInt(a['position']) - eInt(b['position']);
        });

        return <EStream>[
          for (final entry in positioned)
            EStream(
              url: es(eMap(entry['stream'])['url']),
              label: es(eMap(entry['stream'])['title']),
              quality: es(eMap(entry['stream'])['quality']),
              headers: <String, String>{
                for (final header
                    in eMap(eMap(entry['stream'])['headers']).entries)
                  es(header.key): es(header.value)
              },
            )
        ];
      });

  // ---- query ----

  Map<String, dynamic>? _buildQuery(EQuery query) {
    if (!RegExp(r'^\d+$').hasMatch(query.tmdbId)) return null;
    if (!query.isMovie && !query.isTv) return null;
    if (query.isTv && (query.season <= 0 || query.episode <= 0)) return null;
    return <String, dynamic>{
      'resolvedTmdbId': query.tmdbId,
      'isTvShow': query.isTv,
      'seasonNumber': query.isTv ? query.season : 1,
      'episodeNumber': query.isTv ? query.episode : 1,
    };
  }

  // ---- torrent selection ----

  /// One torrent per quality tier, best first, at most three.
  static List<Map<String, dynamic>> _selectCachedTorrents(
      List<Map<String, dynamic>> candidates) {
    final selected = <Map<String, dynamic>>[];
    final patterns = <RegExp>[
      RegExp(r'\b(?:2160p|4k|uhd)\b', caseSensitive: false),
      RegExp(r'\b1080p\b', caseSensitive: false),
      RegExp(r'\b720p\b', caseSensitive: false),
      RegExp(r'.'),
    ];
    for (final pattern in patterns) {
      for (final candidate in candidates) {
        if (!pattern.hasMatch(es(candidate['title']))) continue;
        final alreadyPicked =
            selected.any((picked) => picked['info_hash'] == candidate['info_hash']);
        if (alreadyPicked) continue;
        selected.add(candidate);
        break;
      }
    }
    return selected.take(3).toList();
  }

  // ---- metadata labels ----

  Map<String, String> _enrichMetadata(String releaseText, String resolution,
      String sizeLabel, double sizeBytes, int? runtimeMinutes) {
    final languages = <String>[
      for (final entry in const <List<String>>[
        <String>['english|eng', 'English'],
        <String>['hindi', 'Hindi'],
        <String>['tamil', 'Tamil'],
        <String>['telugu', 'Telugu'],
        <String>['malayalam', 'Malayalam'],
        <String>['kannada', 'Kannada'],
        <String>['bengali|bangla', 'Bengali'],
        <String>['punjabi', 'Punjabi'],
        <String>['marathi', 'Marathi'],
      ])
        if (RegExp('\\b(?:${entry[0]})\\b').hasMatch(releaseText)) entry[1]
    ];

    final isRemux = RegExp(r'\bremux\b').hasMatch(releaseText);
    final sourceType = isRemux || RegExp(r'\bblu[-\s]?ray\b').hasMatch(releaseText)
        ? 'Blu-ray'
        : (RegExp(r'\b(?:webrip|hdrip)\b').hasMatch(releaseText)
            ? 'WEB-Rip'
            : 'WEB-DL');

    final hdrTag = RegExp(r'\b(?:hdr10\+|hdr10p)\b').hasMatch(releaseText)
        ? 'HDR10+'
        : RegExp(r'\bhdr10\b').hasMatch(releaseText)
            ? 'HDR10'
            : RegExp(r'\bhdr\b').hasMatch(releaseText)
                ? 'HDR'
                : RegExp(r'\bsdr\b').hasMatch(releaseText)
                    ? 'SDR'
                    : '';

    final audioRules = <List<dynamic>>[
      <dynamic>[
        RegExp(r'ddp.?5[.\s]?1.*truehd.*7[.\s]?1|truehd.*7[.\s]?1.*ddp.?5[.\s]?1'),
        'DDP 5.1 + TrueHD 7.1'
      ],
      <dynamic>[
        RegExp(r'ddp.?5[.\s]?1.*ddp.?7[.\s]?1|ddp.?7[.\s]?1.*ddp.?5[.\s]?1'),
        'DDP 5.1 + DDP 7.1'
      ],
      <dynamic>[
        RegExp(r'ddp.?5[.\s]?1.*aac.?7[.\s]?1|aac.?7[.\s]?1.*ddp.?5[.\s]?1'),
        'DDP 5.1 + AAC 7.1'
      ],
      <dynamic>[RegExp(r'ddp.?5[.\s]?1'), 'DDP 5.1'],
      <dynamic>[RegExp(r'truehd'), 'TrueHD 7.1'],
      <dynamic>[RegExp(r'aac.*7[.\s]?1|7[.\s]?1.*aac'), 'AAC 7.1'],
      <dynamic>[RegExp(r'aac'), 'AAC 5.1'],
    ];
    var audioLabel = '';
    for (final rule in audioRules) {
      if ((rule[0] as RegExp).hasMatch(releaseText)) {
        audioLabel = es(rule[1]);
        break;
      }
    }
    if (RegExp(r'\batmos\b').hasMatch(releaseText)) {
      audioLabel = audioLabel.isEmpty ? 'Atmos' : '$audioLabel Atmos';
    }

    final bitrate = sizeBytes != 0 && runtimeMinutes != null
        ? '${((sizeBytes * 8) / (runtimeMinutes * 60) / 1000000).toStringAsFixed(1)} Mbps'
        : '';

    final title = <String>[_provider, resolution, sizeLabel]
        .where((part) => part.isNotEmpty)
        .join(_separator);

    final languageLine = languages.isEmpty
        ? ''
        : <String>[resolution.toUpperCase(), ...languages].join(_separator);
    final sourceLine = <String>[
      sourceType,
      if (isRemux) 'REMUX',
      if (RegExp(r'\bimax\b').hasMatch(releaseText)) 'IMAX',
      bitrate,
    ].where((part) => part.isNotEmpty).join(_separator);
    final techLine = <String>[
      if (RegExp(r'\b10[\s-]?bit\b').hasMatch(releaseText)) '10Bit',
      if (RegExp(r'\b(?:dv|dolby[\s-]?vision)\b').hasMatch(releaseText)) 'DV',
      hdrTag,
      RegExp(r'\b(?:hevc|x265|h\.?265)\b').hasMatch(releaseText)
          ? 'H.265'
          : 'H.264',
      audioLabel,
      languages.length > 2
          ? 'Multi Audio'
          : (languages.length == 2 ? 'Dual Audio' : ''),
    ].where((part) => part.isNotEmpty).join(_separator);

    final quality = <String>[languageLine, sourceLine, techLine]
        .where((line) => line.isNotEmpty)
        .join('\n');
    return <String, String>{'title': title, 'quality': quality};
  }

  // ---- network ----

  Future<dynamic> _fetchJson(String url,
      {Map<String, String>? headers, String method = 'GET', String body = ''}) async {
    final response = await eHttp(url,
        headers: headers, method: method, body: body);
    if (!_ok(response)) return null;
    final text = eHttpBody(response);
    if (text.trim().isEmpty) return null;
    try {
      return jsonDecode(text);
    } catch (_) {
      return null;
    }
  }

  static bool _ok(Map<String, dynamic> response) {
    final status = eInt(response['status']);
    return status >= 200 && status < 300;
  }
}
