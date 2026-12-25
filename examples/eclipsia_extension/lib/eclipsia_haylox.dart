// Vidlink, ported from the Eclipsia CloudStream source `haylox.js`.
//
// The TMDB id is encrypted by enc-dec.app, vidlink's API is asked for the
// encrypted id, and every url in the reply (direct qualities or a master
// playlist) becomes a stream; only 2160p/1440p/1080p/720p survive.

import 'eclipsia_framework.dart';

class HayloxSource extends ESiteSource {
  @override
  String get id => 'haylox';

  @override
  String get name => 'Haylox.';

  @override
  String get siteUrl => 'https://vidlink.pro';

  static const String _apiBase = 'https://vidlink.pro/api/b';
  static const String _encApi = 'https://enc-dec.app/api';
  static const String _userAgent =
      'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 '
      '(KHTML, like Gecko) Chrome/157.0.0.0 Safari/537.36';
  static const Map<String, String> _headers = <String, String>{
    'User-Agent': _userAgent,
    'Referer': 'https://vidlink.pro/',
    'Origin': 'https://vidlink.pro',
  };
  static const List<String> _allowedQualities = <String>[
    '2160p',
    '1440p',
    '1080p',
    '720p',
  ];

  @override
  Future<List<EStream>> streams(EQuery query) => guard(() async {
        if (!query.isMovie && !query.isTv) return const <EStream>[];
        if (!RegExp(r'^\d+$').hasMatch(query.tmdbId)) return const <EStream>[];
        if (query.isTv && (query.season <= 0 || query.episode <= 0)) {
          return const <EStream>[];
        }

        final encrypted =
            await eFetchJson('$_encApi/enc-vidlink?text=${query.tmdbId}');
        final encryptedId = encrypted is Map && encrypted['result'] != null
            ? es(encrypted['result'])
            : '';
        if (encryptedId.isEmpty) return const <EStream>[];

        final vidlinkUrl = query.isTv
            ? '$_apiBase/tv/$encryptedId/${query.season}/${query.episode}'
            : '$_apiBase/movie/$encryptedId';
        final data = await eFetchJson(vidlinkUrl, headers: _headers);
        if (data == null) return const <EStream>[];

        final extracted = _collect(data);
        if (extracted.isEmpty) return const <EStream>[];

        final direct = <EStream>[];
        final playlists = <String>[];
        for (final item in extracted) {
          if (item.playlist.isNotEmpty) {
            playlists.add(item.playlist);
          } else if (item.stream != null) {
            direct.add(item.stream!);
          }
        }
        if (playlists.isEmpty) return _rank(direct);

        final replies = await eRunAll<List<EStream>>(playlists, _fetchPlaylist);
        final all = <EStream>[...direct];
        for (final reply in replies) {
          if (reply != null) all.addAll(reply);
        }
        return _rank(all);
      });

  /// The streams and playlist urls nested anywhere in vidlink's reply.
  List<_Found> _collect(dynamic raw) {
    final results = <_Found>[];
    if (raw is! Map) return results;
    final data = eMap(raw);
    final streamObj =
        data['stream'] is Map ? eMap(data['stream']) : <String, dynamic>{};

    if (streamObj['qualities'] is Map) {
      final qualities = eMap(streamObj['qualities']);
      for (final key in qualities.keys) {
        final item =
            qualities[key] is Map ? eMap(qualities[key]) : <String, dynamic>{};
        final url = es(item['url']);
        if (url.isEmpty) continue;
        final stream = _toStream(url, key);
        if (stream != null) results.add(_Found.stream(stream));
      }
      final playlist = es(streamObj['playlist']);
      if (playlist.isNotEmpty) results.add(_Found.playlist(playlist));
      return results;
    }

    if (eTruthy(streamObj['playlist'])) {
      results.add(_Found.playlist(es(streamObj['playlist'])));
      return results;
    }

    if (eTruthy(data['url'])) {
      final stream = _toStream(es(data['url']), data['quality']);
      if (stream != null) results.add(_Found.stream(stream));
      return results;
    }

    if (data['streams'] is List) {
      for (final item in eList(data['streams'])) {
        final entry = eMap(item);
        final url = es(entry['url']);
        if (url.isEmpty) continue;
        final key = eTruthy(entry['quality'])
            ? entry['quality']
            : entry['resolution'];
        final stream = _toStream(url, key);
        if (stream != null) results.add(_Found.stream(stream));
      }
      return results;
    }

    if (data['links'] is List) {
      for (final item in eList(data['links'])) {
        final entry = eMap(item);
        final url = es(entry['url']);
        if (url.isEmpty) continue;
        final stream = _toStream(url, entry['quality']);
        if (stream != null) results.add(_Found.stream(stream));
      }
      return results;
    }

    _walk(data, results);
    return results;
  }

  /// Last resort: any http url under a quality-looking key.
  void _walk(Object? obj, List<_Found> results) {
    if (obj is Map) {
      final map = eMap(obj);
      for (final key in map.keys) {
        final lower = key.toLowerCase();
        if (lower.contains('subtitle') || lower.contains('caption')) continue;
        final value = map[key];
        if (value is String) {
          if (!value.startsWith('http')) continue;
          if (_isSubtitleUrl(value)) continue;
          final found = _toStream(value, key);
          if (found != null) results.add(_Found.stream(found));
        } else if (value is Map || value is List) {
          _walk(value, results);
        }
      }
    } else if (obj is List) {
      for (var i = 0; i < obj.length; i++) {
        final value = obj[i];
        if (value is String) {
          if (!value.startsWith('http')) continue;
          if (_isSubtitleUrl(value)) continue;
          final found = _toStream(value, '$i');
          if (found != null) results.add(_Found.stream(found));
        } else if (value is Map || value is List) {
          _walk(value, results);
        }
      }
    }
  }

  static bool _isSubtitleUrl(String value) =>
      value.contains('.srt') ||
      value.contains('.vtt') ||
      value.contains('subtitle') ||
      value.contains('caption');

  EStream? _toStream(String url, Object? qualityKey) {
    if (url.isEmpty) return null;
    final quality = _qualityOf(qualityKey);
    if (quality.isEmpty) return null;
    return EStream(
      url: url,
      label: 'Vidlink',
      quality: quality,
      headers: <String, String>{
        'User-Agent': _userAgent,
        'Referer': 'https://vidlink.pro/',
      },
    );
  }

  static String _qualityOf(Object? raw) {
    if (!eTruthy(raw)) return '';
    final s = es(raw).toLowerCase();
    if (s.contains('2160') || s.contains('4k')) return '2160p';
    if (s.contains('1440') || s.contains('2k')) return '1440p';
    if (s.contains('1080') || s.contains('fhd')) return '1080p';
    if (s.contains('720') || s.contains('hd')) return '720p';
    final match = RegExp(r'(\d{3,4})p?').firstMatch(s);
    if (match != null) {
      final h = eInt(match.group(1));
      if (h >= 2160) return '2160p';
      if (h >= 1440) return '1440p';
      if (h >= 1080) return '1080p';
      if (h >= 720) return '720p';
    }
    return '';
  }

  static int _qualityRank(String quality) {
    final q = quality.toUpperCase();
    if (q == '4K' || q == '2160P') return 5;
    if (q == '1440P') return 4;
    if (q == '1080P') return 3;
    if (q == '720P') return 2;
    if (q == '480P') return 1;
    return 0;
  }

  /// Drops unsupported qualities and duplicates, best resolution first.
  static List<EStream> _rank(List<EStream> streams) {
    final seen = <String>{};
    final kept = <EStream>[];
    for (final stream in streams) {
      if (!_allowedQualities.contains(stream.quality)) continue;
      if (stream.url.isEmpty || !stream.url.startsWith('https')) continue;
      if (!seen.add(stream.url)) continue;
      kept.add(stream);
    }
    final indexed = <MapEntry<int, EStream>>[
      for (var i = 0; i < kept.length; i++) MapEntry(i, kept[i])
    ];
    indexed.sort((a, b) {
      final byQuality =
          _qualityRank(b.value.quality) - _qualityRank(a.value.quality);
      return byQuality != 0 ? byQuality : a.key - b.key;
    });
    return [for (final entry in indexed) entry.value];
  }

  Future<List<EStream>> _fetchPlaylist(dynamic raw) async {
    final playlistUrl = es(raw);
    final content = await eFetch(playlistUrl, headers: _headers);
    if (content.isEmpty) return const <EStream>[];
    final found = <EStream>[];
    for (final row in _parseM3u8(content, playlistUrl)) {
      final key = row.resolution.isEmpty
          ? null
          : '${row.resolution.split('x').last}p';
      final stream = _toStream(row.url, key);
      if (stream != null) found.add(stream);
    }
    return found;
  }

  static List<_Variant> _parseM3u8(String content, String baseUrl) {
    final lines = <String>[
      for (final line in content.split('\n'))
        if (line.trim().isNotEmpty) line.trim()
    ];
    final streams = <_Variant>[];
    _Variant? current;
    for (final line in lines) {
      if (line.startsWith('#EXT-X-STREAM-INF:')) {
        current = _Variant();
        final resMatch = RegExp(r'RESOLUTION=(\d+x\d+)').firstMatch(line);
        if (resMatch != null) current.resolution = resMatch.group(1) ?? '';
      } else if (current != null && !line.startsWith('#')) {
        current.url = _resolveUrl(line, baseUrl);
        streams.add(current);
        current = null;
      }
    }
    return streams;
  }

  /// The provider's own relative-url resolver (handles `..` segments).
  static String _resolveUrl(String url, String baseUrl) {
    if (url.isEmpty) return '';
    if (url.startsWith('http')) return url;
    final match = RegExp(r'^(https?:)//([^/?#]+)([^?#]*)').firstMatch(baseUrl);
    if (match == null) return url;
    final scheme = match.group(1) ?? '';
    final origin = '$scheme//${match.group(2)}';
    if (url.startsWith('//')) return '$scheme$url';
    final basePath =
        (match.group(3) ?? '').isEmpty ? '/' : (match.group(3) ?? '');
    if (url.startsWith('?') || url.startsWith('#')) {
      return '$origin$basePath$url';
    }
    final full = url.startsWith('/')
        ? url
        : '${basePath.substring(0, basePath.lastIndexOf('/') + 1)}$url';
    final tailAt = full.indexOf(RegExp(r'[?#]'));
    final tail = tailAt == -1 ? '' : full.substring(tailAt);
    final segments =
        (tailAt == -1 ? full : full.substring(0, tailAt)).split('/');
    final out = <String>[];
    for (var i = 0; i < segments.length; i++) {
      final segment = segments[i];
      final last = i == segments.length - 1;
      if (segment == '..') {
        if (out.length > 1) out.removeLast();
        if (last) out.add('');
      } else if (segment == '.') {
        if (last) out.add('');
      } else {
        out.add(segment);
      }
    }
    return '$origin${out.join('/')}$tail';
  }
}

class _Found {
  _Found.stream(this.stream) : playlist = '';
  _Found.playlist(this.playlist) : stream = null;

  final EStream? stream;
  final String playlist;
}

class _Variant {
  String resolution = '';
  String url = '';
}
