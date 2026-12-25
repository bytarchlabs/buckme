// Vidy, ported from the Eclipsia CloudStream source `rynara.js`.
//
// TMDB supplies the title, year and IMDb id; a per-media seed from Vidy's API
// keys a custom XOR keystream over each city endpoint's base64 payload, and
// the decrypted JSON lists the mirror links per city.

import 'dart:convert';
import 'dart:math' as math;

import 'eclipsia_framework.dart';

class RynaraSource extends ESiteSource {
  @override
  String get id => 'rynara';

  @override
  String get name => 'Rynara';

  @override
  String get siteUrl => 'https://www.vidy.st';

  @override
  Future<List<EStream>> streams(EQuery query) =>
      guard(() => _RynaraRun(query).run());
}

const String _provider = 'Vidy';
const String _baseUrl = 'https://www.vidy.st';
const String _apiBase = 'https://api.wecollege.net';
const String _tmdbApi = 'https://api.themoviedb.org/3';
const String _tmdbKey = '307b7b8ef035c6aa336900aef4e203bd';
const String _userAgent =
    'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 '
    '(KHTML, like Gecko) Chrome/157.0.0.0 Safari/537.36';

const Map<String, String> _headers = <String, String>{
  'User-Agent': _userAgent,
  'Accept': '*/*',
  'Referer': '$_baseUrl/',
  'Origin': _baseUrl,
};

const Map<String, String> _pHeaders = <String, String>{
  'User-Agent': _userAgent,
  'Referer': '$_baseUrl/',
  'Origin': _baseUrl,
};

class _City {
  const _City(this.slug, this.display, this.langNote);

  final String slug;
  final String display;
  final String langNote;
}

const List<_City> _servers = <_City>[
  _City('atlanta', 'Atlanta', 'English'),
  _City('austin', 'Austin', 'English'),
  _City('berlin', 'Berlin', 'German'),
  _City('boise', 'Boise', 'English'),
  _City('delhi', 'Delhi', 'Hindi'),
  _City('miami', 'Miami', 'English'),
  _City('munich', 'Munich', 'German'),
  _City('phoenix', 'Phoenix', 'English'),
  _City('reno', 'Reno', 'English'),
  _City('seattle', 'Seattle', 'English'),
];

class _RQuery {
  const _RQuery(this.id, this.kind, this.season, this.episode);

  final String id;
  final String kind;
  final int season;
  final int episode;
}

class _Req {
  const _Req({
    required this.mediaType,
    required this.tmdbId,
    required this.imdbId,
    required this.title,
    required this.year,
    required this.season,
    required this.episode,
    required this.germanTitle,
  });

  final String mediaType;
  final String tmdbId;
  final String imdbId;
  final String title;
  final String year;
  final int season;
  final int episode;
  final String? germanTitle;
}

class _SeedPool {
  _SeedPool(this.mediaId, this.fetch);

  final String mediaId;
  final Future<Map<String, dynamic>> Function(String url) fetch;
  String? seed;
  bool alive = false;
  bool dead = false;
  Future<void> queue = Future<void>.value();

  Future<String?> _fetchSeed(int rateLimited) async {
    final res = await fetch('$_apiBase/seed?mediaId=$mediaId');
    if (res.isEmpty) {
      dead = true;
      return null;
    }
    final status = eInt(res['status']);
    if (status == 200) {
      dynamic reply;
      try {
        reply = jsonDecode(es(res['body']));
      } catch (_) {
        reply = null;
      }
      final fresh =
          eMap(reply)['seed'] is String && es(eMap(reply)['seed']).isNotEmpty
              ? es(eMap(reply)['seed'])
              : null;
      if (fresh == null) return null;
      seed = fresh;
      alive = true;
      return fresh;
    }
    if (status == 429 && rateLimited < 1) return _fetchSeed(rateLimited + 1);
    return null;
  }

  void drop() {
    seed = null;
  }

  Future<String?> current() {
    final run = queue.then((_) async {
      if (dead) return null;
      if (seed != null) return seed;
      return _fetchSeed(0);
    });
    queue = run.then<void>((_) {}, onError: (_) {});
    return run.then((value) => value, onError: (_) => null);
  }
}

class _KeystreamState {
  _KeystreamState(this.slots, this.filled, this.acc);

  final List<int> slots;
  final List<bool> filled;
  int acc;
}

class _RynaraRun {
  _RynaraRun(this.request);

  final EQuery request;

  static const Map<String, int> _qRank = <String, int>{
    '2160p': 2,
    '1080p': 1,
    'Auto': 0,
  };

  Future<List<EStream>> run() async {
    final query = _buildQuery();
    if (query == null) return const <EStream>[];
    final settings = _settings();
    final meta =
        await _loadMeta(query.id, query.kind, settings['berlin'] == true);
    if (meta == null) return const <EStream>[];
    final req = _Req(
      mediaType: query.kind,
      tmdbId: query.id,
      imdbId: es(meta['imdbId']),
      title: es(meta['title']),
      year: es(meta['year']),
      season: query.season,
      episode: query.episode,
      germanTitle: meta['germanTitle'] is String ? meta['germanTitle'] as String : null,
    );
    final pool = _SeedPool(
        query.id, (url) => eHttp(url, headers: _headers));
    final cities =
        _servers.where((city) => settings[city.slug] == true).toList();
    final rows = await eRunAll<Map<String, dynamic>>(cities, (raw) async {
      final city = raw as _City;
      try {
        final reply = await _citySources(city, req, pool);
        return <String, dynamic>{'city': city, 'reply': reply};
      } catch (_) {
        return <String, dynamic>{'city': city, 'reply': null};
      }
    });
    return _gather(rows);
  }

  _RQuery? _buildQuery() {
    final text = request.tmdbId;
    if (!RegExp(r'^\d+$').hasMatch(text)) return null;
    var type = request.mediaType.toLowerCase().trim();
    if (type == 'series' || type == 'show' || type == 'other') type = 'tv';
    final isTv = type == 'tv';
    if (type != 'movie' && !isTv) return null;
    if (isTv && (request.season <= 0 || request.episode <= 0)) return null;
    return _RQuery(
      text,
      isTv ? 'tv' : 'movie',
      isTv ? request.season : 1,
      isTv ? request.episode : 1,
    );
  }

  Map<String, bool> _settings() {
    return <String, bool>{for (final city in _servers) city.slug: true};
  }

  // ---- transport ----

  Future<dynamic> _getJson(String url) async {
    final res = await eHttp(url, headers: <String, String>{
      'User-Agent': _userAgent,
      'Accept': 'application/json',
    });
    if (res.isEmpty || eInt(res['status']) != 200) return null;
    try {
      return jsonDecode(es(res['body']));
    } catch (_) {
      return null;
    }
  }

  Future<Map<String, dynamic>?> _loadMeta(
      String id, String kind, bool needGerman) async {
    final base = '$_tmdbApi/$kind/$id';
    final urls = <String>[
      '$base?api_key=$_tmdbKey&language=en&append_to_response=external_ids'
    ];
    if (needGerman) urls.add('$base/translations?api_key=$_tmdbKey');
    final results =
        await eRunAll<dynamic>(urls, (raw) => _getJson(es(raw)));
    final rawDetails = results.isNotEmpty ? results[0] : null;
    if (rawDetails == null) return null;
    final details = eMap(rawDetails);
    final title =
        es((kind == 'tv' ? details['name'] : details['title']) ?? '').trim();
    if (title.isEmpty) return null;
    final date = es((kind == 'tv'
        ? details['first_air_date']
        : details['release_date']) ??
        '');
    final year = RegExp(r'^\d{4}').hasMatch(date) ? date.substring(0, 4) : '0';
    final externalIds = eMap(details['external_ids']);
    final imdbId = es(details['imdb_id']).isNotEmpty
        ? es(details['imdb_id'])
        : es(externalIds['imdb_id']);

    String? germanTitle;
    final translations =
        results.length > 1 ? eMap(results[1])['translations'] : null;
    if (translations is List) {
      for (final rawTranslation in translations) {
        final translation = eMap(rawTranslation);
        if (translation['iso_639_1'] == 'de') {
          final data = eMap(translation['data']);
          final german = es(data['title']).isNotEmpty
              ? es(data['title']).trim()
              : es(data['name']).trim();
          if (german.isNotEmpty && german != title) germanTitle = german;
          break;
        }
      }
    }
    return <String, dynamic>{
      'title': title,
      'year': year,
      'imdbId': imdbId,
      'germanTitle': germanTitle,
    };
  }

  // ---- url encoding ----

  static String _javaEncode(String text) {
    var out = Uri.encodeComponent(text);
    out = out.replaceAllMapped(RegExp(r"[!'()~]"), (match) {
      final char = match.group(0)!;
      return '%${char.codeUnitAt(0).toRadixString(16).toUpperCase()}';
    });
    return out.replaceAll('%20', '+');
  }

  static String _titleOnWire(String title) =>
      _javaEncode(title).replaceAll('+', '%20').replaceAll('%', '%25');

  String _buildUrl(_City city, _Req req, String seed) {
    var q = 'title=${_titleOnWire(req.title)}';
    q += '&mediaType=${req.mediaType}';
    q += '&year=${req.year}';
    q += '&episodeId=${req.episode}';
    q += '&seasonId=${req.season}';
    q += '&tmdbId=${req.tmdbId}';
    if (req.imdbId.isNotEmpty) q += '&imdbId=${req.imdbId}';
    if (city.slug == 'munich') q += '&language=german';
    if (city.slug == 'berlin' && req.germanTitle != null) {
      q += '&altTitle=${_titleOnWire(req.germanTitle!)}';
    }
    q += '&enc=2&seed=${_javaEncode(seed)}';
    return '$_apiBase/${city.slug}/sources?$q';
  }

  Future<dynamic> _citySources(_City city, _Req req, _SeedPool pool) {
    var transportRetries = 1;
    var staleStrikes = 0;
    var coolDowns = 0;

    Future<dynamic> attempt(int n) async {
      if (n >= 5) return null;
      final seed = await pool.current();
      if (seed == null) return null;
      final res = await eHttp(_buildUrl(city, req, seed), headers: _headers);
      if (res.isEmpty) {
        if (transportRetries > 0) {
          transportRetries--;
          return attempt(n + 1);
        }
        if (!pool.alive) pool.dead = true;
        return null;
      }
      final code = eInt(res['status']);
      if (code == 200) {
        final body = es(res['body']);
        final plain =
            body.isNotEmpty ? _decrypt(body, seed, req.tmdbId) : null;
        if (plain == null) {
          staleStrikes++;
          if (staleStrikes >= 2) {
            pool.drop();
            staleStrikes = 0;
          }
          return attempt(n + 1);
        }
        try {
          return jsonDecode(plain);
        } catch (_) {
          return null;
        }
      }
      if (code == 401) {
        staleStrikes++;
        if (staleStrikes >= 3) {
          pool.drop();
          staleStrikes = 0;
        }
        return attempt(n + 1);
      }
      if (code == 429) {
        if (coolDowns >= 1) return null;
        coolDowns++;
        pool.drop();
        return attempt(n + 1);
      }
      return null;
    }

    return attempt(0);
  }

  // ---- payload decryption ----

  static int _ushr(int value, int count) => (value & 0xffffffff) >> count;

  static int _imul(int a, int b) {
    final ah = (a & 0xffffffff) >> 16;
    final al = a & 0xffff;
    final bh = (b & 0xffffffff) >> 16;
    final bl = b & 0xffff;
    return eInt32(
        (al * bl) + (((ah * bl + al * bh) << 16) & 0xffffffff));
  }

  static int _fmix(int value) {
    var v = eInt32(value);
    v ^= _ushr(v, 16);
    v = _imul(v, 0x85ebca6b);
    v ^= _ushr(v, 13);
    v = _imul(v, 0xc2b2ae35);
    v ^= _ushr(v, 16);
    return eInt32(v);
  }

  static int _rotl(int value, int shift) {
    final s = shift & 31;
    if (s == 0) return eInt32(value);
    return eInt32((value << s) | _ushr(value, 32 - s));
  }

  static int _mod61(int value) => (value & 0xffffffff) % 61;

  static int _fnv1aMixed(String text) {
    var hash = -2128831035;
    for (var i = 0; i < text.length; i++) {
      hash ^= text.codeUnitAt(i);
      hash = _imul(hash, 0x1000193);
    }
    return _fmix(hash);
  }

  static int _toUint32(String text) {
    final parsed = double.tryParse(text.trim());
    if (parsed == null || !parsed.isFinite) return 0;
    final whole = parsed < 0 ? parsed.ceil() : parsed.floor();
    return eInt32(whole % 4294967296);
  }

  static _KeystreamState _initState(String seed, String mediaId) {
    final slots = List<int>.filled(61, 0);
    final filled = List<bool>.filled(61, false);
    var n = _fmix(_fnv1aMixed(seed) ^
        _fmix(_toUint32(mediaId) ^ -1640531527));
    for (var round = 0; round < 8; round++) {
      final slot = _mod61(n);
      n = _rotl(eInt32(n - 1640531527), 7 + (7 & round));
      slots[slot] = n ^ _fmix(n);
      filled[slot] = true;
      n = _fmix(eInt32(n + slot));
    }
    return _KeystreamState(slots, filled, _fmix(0xa5a5a5a5 ^ n));
  }

  static int _nextWord(_KeystreamState state, int counter) {
    final slot = _mod61(state.acc);
    final known = state.filled[slot];
    final picked = known ? state.slots[slot] : 0;
    final salt = picked ^ _imul(-1640531527, counter + 1);
    final acc = state.acc;
    final blended = known ? (acc | salt) : (acc ^ salt);
    final rotated = _rotl(eInt32(blended + acc), slot & 31) ^
        _rotl(acc, 31 & (slot * 7));
    final word = _fmix(eInt32(rotated - 1640531527));
    state.slots[slot] = word;
    state.filled[slot] = true;
    state.acc = word;
    return word;
  }

  static List<int> _keystream(String seed, String mediaId, int length) {
    final state = _initState(seed, mediaId);
    final out = <int>[];
    var counter = 0;
    while (out.length < length) {
      final word = _nextWord(state, counter++);
      out.add(word & 0xff);
      if (out.length < length) out.add(_ushr(word, 8) & 0xff);
      if (out.length < length) out.add(_ushr(word, 16) & 0xff);
      if (out.length < length) out.add(_ushr(word, 24) & 0xff);
    }
    return out;
  }

  static List<int>? _decodeBase64Url(String payload) {
    final text = payload
        .trim()
        .replaceAll('-', '+')
        .replaceAll('_', '/')
        .replaceFirst(RegExp(r'=+$'), '');
    if (text.length % 4 == 1) return null;
    const alphabet =
        'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/';
    final bytes = <int>[];
    var buffer = 0;
    var bits = 0;
    for (var i = 0; i < text.length; i++) {
      final value = alphabet.indexOf(text[i]);
      if (value < 0) return null;
      buffer = (buffer << 6) | value;
      bits += 6;
      if (bits >= 8) {
        bits -= 8;
        bytes.add((buffer >> bits) & 0xff);
        buffer &= (1 << bits) - 1;
      }
    }
    return bytes;
  }

  static String _utf8Decode(List<int> bytes, int start) {
    final out = StringBuffer();
    var i = start;
    while (i < bytes.length) {
      final first = bytes[i++];
      int codePoint;
      if (first < 0x80) {
        codePoint = first;
      } else if (first >= 0xc0 && first < 0xe0 && i < bytes.length) {
        codePoint = ((first & 0x1f) << 6) | (bytes[i++] & 0x3f);
      } else if (first >= 0xe0 && first < 0xf0 && i + 1 < bytes.length) {
        codePoint = ((first & 0x0f) << 12) |
            ((bytes[i++] & 0x3f) << 6) |
            (bytes[i++] & 0x3f);
      } else if (first >= 0xf0 && i + 2 < bytes.length) {
        codePoint = ((first & 0x07) << 18) |
            ((bytes[i++] & 0x3f) << 12) |
            ((bytes[i++] & 0x3f) << 6) |
            (bytes[i++] & 0x3f);
      } else {
        codePoint = 0xfffd;
      }
      if (codePoint > 0xffff) {
        codePoint -= 0x10000;
        out.writeCharCode(0xd800 + (codePoint >> 10));
        out.writeCharCode(0xdc00 + (codePoint & 0x3ff));
      } else {
        out.writeCharCode(codePoint);
      }
    }
    return out.toString();
  }

  static String? _decrypt(String payload, String seed, String mediaId) {
    try {
      final raw = _decodeBase64Url(payload);
      if (raw == null || raw.length <= 4) return null;
      final mask = _keystream(seed, mediaId, raw.length);
      final plain = <int>[
        for (var i = 0; i < raw.length; i++) (raw[i] ^ mask[i]) & 0xff
      ];
      if (plain[0] != 109 ||
          plain[1] != 118 ||
          plain[2] != 109 ||
          plain[3] != 49) {
        return null;
      }
      return _utf8Decode(plain, 4);
    } catch (_) {
      return null;
    }
  }

  // ---- gathering ----

  static String _bucket(int height) {
    if (height >= 2000) return '2160p';
    if (height >= 1000) return '1080p';
    return 'Auto';
  }

  static String? _qualityFromLabel(String text) {
    final t = text.trim().toLowerCase();
    if (t.isEmpty) return null;
    if (RegExp(r'\bauto\b').hasMatch(t)) return 'Auto';
    if (RegExp(r'\b4k\b|\buhd\b').hasMatch(t)) return '2160p';
    final match =
        RegExp(r'(^|[^0-9a-z])(\d{3,4})p?(?![0-9a-z])').firstMatch(t);
    if (match != null) {
      return _bucket(int.tryParse(match.group(2) ?? '') ?? 0);
    }
    if (RegExp(r'\bfull\s*hd\b|\bfhd\b|\bhd\b').hasMatch(t)) return '1080p';
    if (RegExp(r'\bsd\b').hasMatch(t)) return 'Auto';
    return null;
  }

  static String? _qualityFromUrl(String url) {
    final match = RegExp(r'(^|[^0-9a-z])(2160|1440|1080|720|480|360)p?(?![0-9a-z])')
        .firstMatch(url.toLowerCase());
    return match != null
        ? _bucket(int.tryParse(match.group(2) ?? '') ?? 0)
        : null;
  }

  Future<void> _probeQuality(Map<String, dynamic> record) async {
    record['quality'] = 'Auto';
    final res = await eHttp(es(record['url']), headers: _pHeaders);
    if (res.isEmpty || eInt(res['status']) != 200) return;
    final text = es(res['body']);
    var best = 0;
    for (final match in RegExp(r'RESOLUTION=(\d+)x(\d+)').allMatches(text)) {
      final width = int.tryParse(match.group(1) ?? '') ?? 0;
      final height = int.tryParse(match.group(2) ?? '') ?? 0;
      final equivalent = math.max(height, (width * 9 / 16).round());
      if (equivalent > best) best = equivalent;
    }
    if (best > 0) record['quality'] = _bucket(best);
  }

  List<ESubtitle> _collectSubtitles(
      _City city, dynamic reply, Map<String, Map<String, bool>> seen) {
    final out = <ESubtitle>[];
    final map = eMap(reply);
    final subs = map['subtitles'] is List ? map['subtitles'] as List : const [];
    for (final raw in subs) {
      final sub = eMap(raw);
      if (raw == null) continue;
      final subUrl = es(sub['url']);
      if (!(sub['url'] is String && subUrl.startsWith('http'))) continue;
      final format = sub['type'] != null ? es(sub['type']).toLowerCase() : '';
      if (format != 'vtt' && format != 'srt') continue;
      var label = es(sub['language']).isNotEmpty
          ? es(sub['language']).trim()
          : es(sub['lang']).trim();
      if (label.length < 4) continue;
      final cut = label.indexOf(' - [');
      if (cut > 0) label = label.substring(0, cut).trim();
      if (seen['urls']![subUrl] == true) continue;
      seen['urls']![subUrl] = true;
      if (seen['labels']![label.toLowerCase()] == true) {
        label = '$label (${city.display})';
      } else {
        seen['labels']![label.toLowerCase()] = true;
      }
      out.add(ESubtitle(
        url: subUrl,
        label: label,
        language: label,
      ));
    }
    return out;
  }

  List<Map<String, dynamic>> _collectRecords(
    _City city,
    dynamic reply,
    Map<String, bool> seenLinks,
    Map<String, Map<String, bool>> seenSubs,
  ) {
    final out = <Map<String, dynamic>>[];
    final map = eMap(reply);
    final sources = map['sources'] is List ? map['sources'] as List : const [];
    final subtitles = _collectSubtitles(city, reply, seenSubs);
    for (final raw in sources) {
      final source = eMap(raw);
      if (raw == null) continue;
      final url = es(source['url']);
      if (!(source['url'] is String && url.startsWith('http'))) continue;
      final label = es(source['quality']).trim();
      if (label.isEmpty) continue;
      if (city.slug == 'austin' && label != 'English') continue;
      if (seenLinks[url] == true) continue;
      seenLinks[url] = true;

      final hls = !url.contains('/mp4/');
      String? quality = _qualityFromLabel(label);
      quality ??= _qualityFromUrl(url);
      if (quality == null && !hls) quality = 'Auto';
      out.add(<String, dynamic>{
        'city': city,
        'url': url,
        'quality': quality,
        'hls': hls,
        'subtitles': subtitles,
      });
    }
    return out;
  }

  static EStream _toStream(Map<String, dynamic> record) {
    final city = record['city'] as _City;
    final label =
        <String>[_provider, city.display, city.langNote].join(' \u2022 ');
    final rawSubs = record['subtitles'] is List
        ? record['subtitles'] as List
        : const <dynamic>[];
    return EStream(
      url: es(record['url']),
      label: label,
      quality: es(record['quality']),
      headers: _pHeaders,
      subtitles: <ESubtitle>[
        for (final raw in rawSubs)
          if (raw is ESubtitle)
            raw
          else
            ESubtitle(
              url: es(eMap(raw)['url']),
              label: es(eMap(raw)['name']),
              language: es(eMap(raw)['language']),
            )
      ],
    );
  }

  List<EStream> _select(List<Map<String, dynamic>> records) {
    final slots = <MapEntry<int, Map<String, dynamic>>>[
      for (var index = 0; index < records.length; index++)
        MapEntry(index, records[index])
    ];
    slots.sort((a, b) {
      final diff = (_qRank[es(b.value['quality'])] ?? 0) -
          (_qRank[es(a.value['quality'])] ?? 0);
      return diff != 0 ? diff : a.key - b.key;
    });
    return <EStream>[for (final slot in slots) _toStream(slot.value)];
  }

  Future<List<EStream>> _gather(List<Map<String, dynamic>?> replies) async {
    final seenLinks = <String, bool>{};
    final seenSubs = <String, Map<String, bool>>{
      'urls': <String, bool>{},
      'labels': <String, bool>{},
    };
    final records = <Map<String, dynamic>>[];
    for (final reply in replies) {
      if (reply == null || reply['reply'] == null) continue;
      final found = _collectRecords(reply['city'] as _City, reply['reply'],
          seenLinks, seenSubs);
      records.addAll(found);
    }
    final unknown = <Map<String, dynamic>>[
      for (final record in records)
        if (record['quality'] == null) record
    ];
    for (final record in unknown) {
      await _probeQuality(record);
    }
    return _select(records);
  }
}
