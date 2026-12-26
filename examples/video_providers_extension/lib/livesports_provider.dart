// LiveSports: the live sports events of the Eclipsia `playz` module,
// ported from its JS assets (`events/catalog.js` and `events/stream.js`).
//
// The site is an encrypted JSON API: the base url and the key material come
// from a Firebase Remote Config call, the payloads are AES-CBC base64 with a
// key/iv derived from that material, and a channel's servers are plain JSON.
// Events are grouped by category and each one opens a "Watch Live" entry.

import 'dart:convert';
import 'dart:math' as math;

import 'eclipsia_framework.dart';
import 'ext_api.dart';
import 'media_models.dart';

class LivesportsProvider extends Provider {
  @override
  String get id => 'playz-live';

  @override
  String get name => 'LiveSports';

  @override
  String get description => 'Live sports events (cricket, football, more)';

  @override
  String get siteUrl => 'https://tourniquest.site';

  @override
  String get category => 'Live TV';

  static const String _urlPrefix = 'llfb:';
  static const String _defaultBase = 'https://reliablewebcenter.online';
  static const String _defaultLora =
      'zH7hY9@lO=8uXk#f%mI/VvJd2G10Z5eU+L6Pi&aEbwA4scBCStQ3KyWqRjDgnoMRP';
  static const String _sig = 'Mc1pOdG+rjLRsO8tlGCxcBFqGIU';
  static const String _userAgent = 'PLAYFy/1.7 (Android)';
  static const String _fallbackKey = 'ouAzyvGQqd5yAi5G';
  static const String _fallbackIv = 'QC4a1NX)XXEHq1bf';
  static const String _browserUserAgent =
      'Mozilla/5.0 (Linux; Android 10) AppleWebKit/537.36 Chrome/122.0.0.0 '
      'Mobile Safari/537.36';
  static const List<String> _direct = <String>[
    '.m3u8',
    '.mpd',
    '.mp4',
    '.ts',
    '.mkv',
    '.webm',
  ];
  static const Map<String, String> _headerNames = <String, String>{
    'user-agent': 'User-Agent',
    'referer': 'Referer',
    'origin': 'Origin',
    'cookie': 'Cookie',
  };

  /// The Firebase config, fetched once per media call.
  Map<String, String>? _config;

  // ---- crypto ----
  //
  // b64ToBytes + aesDecryptCbc + utf8Decode, and the FNV-1a key derivation the
  // original uses. The host does the AES; the derivation stays here.

  static List<int> _toBytes(String text) =>
      <int>[for (var i = 0; i < text.length; i++) text.codeUnitAt(i) & 255];

  static int _imul(int a, int b) => (a * b) & 0xffffffff;

  static int _fnv(String text, int seed) {
    var h = seed & 0xffffffff;
    for (var i = 0; i < text.length; i++) {
      h = _imul((text.codeUnitAt(i) & 255) ^ h, 16777619) & 0xffffffff;
    }
    return h;
  }

  static List<int> _derive(
      String lora, int seed, int factor, int step, int stride) {
    var h = _fnv(_sig, seed);
    final out = List<int>.filled(16, 0);
    var offset = 0;
    for (var i = 0; i < 16; i++) {
      final c = _sig.codeUnitAt((i * stride) % _sig.length);
      h = (((c + offset) & 0xffffffff) ^ _imul(h, factor)) & 0xffffffff;
      out[i] = lora.codeUnitAt(h % lora.length) & 255;
      offset = (offset + step) & 0xffffffff;
    }
    return out;
  }

  static String _hex(List<int> bytes) => <String>[
        for (final byte in bytes)
          (byte & 0xff).toRadixString(16).padLeft(2, '0')
      ].join();

  /// The payload as standard padded base64, cut to whole AES blocks: the
  /// original decrypts `for (p + 16 <= length)` and drops the tail.
  static String _blockBase64(String value) {
    var text = value
        .replaceAll('-', '+')
        .replaceAll('_', '/')
        .replaceAll(RegExp(r'\s+'), '');
    while (text.length % 4 != 0) {
      text += '=';
    }
    try {
      final bytes = base64.decode(text);
      final usable = bytes.length - (bytes.length % 16);
      if (usable <= 0) return '';
      return base64.encode(bytes.sublist(0, usable));
    } catch (_) {
      return '';
    }
  }

  Future<String> _decryptWith(String encoded, List<int> key, List<int> iv) async {
    final data = _blockBase64(encoded);
    if (data.isEmpty) return '';
    final keyHex = _hex(key);
    final ivHex = _hex(iv);
    String text = '';
    try {
      text = await hostAesCbcDecrypt(data, keyHex, ivHex, encoding: 'hex');
    } catch (_) {
      try {
        text = await hostAesCbcDecrypt(data, keyHex, ivHex,
            padding: false, encoding: 'hex');
      } catch (_) {
        return '';
      }
    }
    text = text.trim();
    if (text.isEmpty) return '';
    final first = text[0];
    final isJson = first == '[' || first == '{';
    return isJson && !text.contains('\uFFFD') ? text : '';
  }

  Future<String> _decrypt(String encoded, String lora) async {
    final derived = await _decryptWith(
      encoded,
      _derive(lora, 2166136261, 31, 13, 1),
      _derive(lora, 2166129450, 29, 7, 3),
    );
    if (derived.isNotEmpty) return derived;
    return _decryptWith(
        encoded, _toBytes(_fallbackKey), _toBytes(_fallbackIv));
  }

  // ---- config and api ----

  static String _randomId() {
    final random = math.Random();
    final buffer = StringBuffer();
    for (var i = 0; i < 16; i++) {
      buffer.write(random.nextInt(256).toRadixString(16).padLeft(2, '0'));
    }
    return buffer.toString();
  }

  static dynamic _safeJson(String text) {
    if (text.isEmpty) return null;
    try {
      return hostJsonDecode(text);
    } catch (_) {
      return null;
    }
  }

  /// The base url and key material from Firebase Remote Config, falling back
  /// to the shipped defaults (and to the previous value when the call fails).
  Future<Map<String, String>> _loadConfig({bool force = false}) async {
    final cached = _config;
    if (!force && cached != null) return cached;
    final body = '{"appVersion":"1.7","appInstanceIdToken":"",'
        '"languageCode":"en-IN","appBuild":"8",'
        '"appInstanceId":"${_randomId()}","countryCode":"IN",'
        '"analyticsUserProperties":{},'
        '"appId":"1:239487160038:android:308875071ce6f0fd48f527",'
        '"platformVersion":"33","sdkVersion":"22.1.2",'
        '"packageName":"com.playfy.tv"}';
    final response = await eHttp(
      'https://firebaseremoteconfig.googleapis.com/v1/projects/239487160038/'
      'namespaces/firebase:fetch',
      method: 'POST',
      headers: <String, String>{
        'Content-Type': 'application/json',
        'Accept': 'application/json',
        'User-Agent':
            'Dalvik/2.1.0 (Linux; U; Android 13; Pixel 5 Build/TQ3A.230901.001)',
        'X-Android-Cert': '31CD6939D1BEAE32D1B0EF2D9460B170116A1885',
        'X-Android-Package': 'com.playfy.tv',
        'X-Firebase-RC-Fetch-Type': 'BASE/1',
        'X-Goog-Api-Key': 'AIzaSyDdHIwVAD3XgP5bEwZOcR1QIz7gO5q5EoM',
      },
      body: body,
    );
    final status = eInt(response['status']);
    final data = status >= 200 && status < 300
        ? _safeJson(eHttpBody(response))
        : null;
    final entries = eMap(eMap(data)['entries']);
    final previous = _config ?? const <String, String>{};
    final base = eTrim(entries['baseUrl']).replaceAll(RegExp(r'/+$'), '');
    final lora = eTrim(entries['lora']);
    final fresh = <String, String>{
      'base': base.isNotEmpty
          ? base
          : (previous['base'] ?? '').isNotEmpty
              ? previous['base']!
              : _defaultBase,
      'lora': lora.isNotEmpty
          ? lora
          : (previous['lora'] ?? '').isNotEmpty
              ? previous['lora']!
              : _defaultLora,
    };
    _config = fresh;
    return fresh;
  }

  /// One decrypted JSON document from the site, retried once with a fresh
  /// config exactly like the original.
  Future<dynamic> _fetchJson(String path, [int attempt = 0]) async {
    if (attempt > 1) return null;
    dynamic data;
    try {
      final config = await _loadConfig(force: attempt > 0);
      final response = await eHttp(
        '${config['base']}/$path',
        headers: <String, String>{
          'User-Agent': _userAgent,
          'Accept': 'application/json',
        },
      );
      final status = eInt(response['status']);
      if (status >= 200 && status < 300) {
        final raw = eHttpBody(response).trim();
        final wrapper = _safeJson(raw);
        final wrapped = eTrim(eMap(wrapper)['data']);
        final encoded = wrapped.isNotEmpty ? wrapped : raw;
        if (encoded.isNotEmpty) {
          final first = encoded[0];
          final text = first == '[' || first == '{'
              ? encoded
              : await _decrypt(encoded, config['lora'] ?? _defaultLora);
          data = _safeJson(text);
        }
      }
    } catch (_) {}
    if (data != null) return data;
    return _fetchJson(path, attempt + 1);
  }

  // ---- time ----

  static final RegExp _timePattern = RegExp(
      r'^(\d{4})/(\d{2})/(\d{2}) (\d{2}):(\d{2}):(\d{2}) ([+-])(\d{2}):?(\d{2})$');

  static DateTime? _parseTime(String text) {
    final match = _timePattern.firstMatch(text.trim());
    if (match == null) return null;
    final sign = match.group(7) == '-' ? -1 : 1;
    final offset = sign *
        (int.parse(match.group(8) ?? '0') * 60 +
            int.parse(match.group(9) ?? '0'));
    final wall = DateTime.utc(
      int.parse(match.group(1) ?? '0'),
      int.parse(match.group(2) ?? '1'),
      int.parse(match.group(3) ?? '1'),
      int.parse(match.group(4) ?? '0'),
      int.parse(match.group(5) ?? '0'),
      int.parse(match.group(6) ?? '0'),
    );
    return wall.subtract(Duration(minutes: offset));
  }

  static const List<String> _months = <String>[
    'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun',
    'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'
  ];

  static String _pad2(int n) => n < 10 ? '0$n' : '$n';

  /// The event time with its zone, e.g. "Dec 25, 2026 15:30 UTC+6".
  static String _plotTime(DateTime? time) {
    if (time == null) return '';
    final offset = DateTime.now().timeZoneOffset.inMinutes;
    final local = time.add(Duration(minutes: offset));
    final abs = offset.abs();
    final zone = offset == 0
        ? 'UTC'
        : 'UTC${offset < 0 ? '-' : '+'}${abs ~/ 60}'
            '${abs % 60 != 0 ? ':${_pad2(abs % 60)}' : ''}';
    return '${_months[local.month - 1]} ${_pad2(local.day)}, ${local.year} '
        '${_pad2(local.hour)}:${_pad2(local.minute)} $zone';
  }

  // ---- events ----

  static String _field(Object? info, String key) {
    final value = eTrim(eMap(info)[key]);
    return value == 'null' ? '' : value;
  }

  static String _statusOf(Map<String, dynamic> event) {
    final now = DateTime.now();
    final start = _parseTime(_field(event['eventInfo'], 'startTime'));
    final end = _parseTime(_field(event['eventInfo'], 'endTime'));
    if (end != null && !now.isBefore(end)) return 'ENDED';
    if (start != null && now.isBefore(start)) return 'UPCOMING';
    return start != null ? 'LIVE' : '';
  }

  static String _categoryOf(Map<String, dynamic> event) {
    final category = eTrim(event['category']);
    return category.isEmpty ? 'Other' : category;
  }

  static String _displayTitle(Map<String, dynamic> event) {
    final a = _field(event['eventInfo'], 'teamA');
    final b = _field(event['eventInfo'], 'teamB');
    if (a.isNotEmpty && b.isNotEmpty) {
      return a.toLowerCase() == b.toLowerCase() ? a : '$a vs $b';
    }
    final title = eTrim(event['title']);
    return title.isEmpty ? 'Unknown' : title;
  }

  static String _posterOf(Map<String, dynamic> event) {
    final image = eTrim(event['image']);
    return image.startsWith('http') ? image : '';
  }

  /// Every published event, live first, then upcoming, then ended.
  Future<List<Map<String, dynamic>>> _events() async {
    final root = await _fetchJson('cats/live-events.json');
    final list = eMapList(eMap(root)['channels']);
    final entries = <Map<String, dynamic>>[];
    var index = 0;
    for (final event in list) {
      if (eMap(event).isEmpty) {
        index++;
        continue;
      }
      if (es(event['publish']) != '1' || eTrim(event['id']).isEmpty) {
        index++;
        continue;
      }
      final status = _statusOf(event);
      final weight = status == 'LIVE'
          ? 0
          : status == 'UPCOMING'
              ? 1
              : status == 'ENDED'
                  ? 2
                  : 3;
      final start = _parseTime(_field(event['eventInfo'], 'startTime'));
      entries.add(<String, dynamic>{
        'event': event,
        'index': index,
        'weight': weight,
        'start': start == null ? 8640000000000000 : start.millisecondsSinceEpoch,
      });
      index++;
    }
    entries.sort((a, b) {
      final byWeight = eInt(a['weight']).compareTo(eInt(b['weight']));
      if (byWeight != 0) return byWeight;
      final byStart = eInt(a['start']).compareTo(eInt(b['start']));
      if (byStart != 0) return byStart;
      return eInt(a['index']).compareTo(eInt(b['index']));
    });
    return <Map<String, dynamic>>[for (final entry in entries) eMap(entry['event'])];
  }

  MediaTitle _itemOf(Map<String, dynamic> event) {
    final title = _displayTitle(event);
    final poster = _posterOf(event);
    final payload = <String, dynamic>{
      'id': es(event['id']),
      'title': title,
      'poster': poster,
      'tournament': _field(event['eventInfo'], 'eventName'),
      'start': _field(event['eventInfo'], 'startTime'),
      'servers': event['formats'] is List ? (event['formats'] as List).length : 0,
    };
    return MediaTitle(
      name: title,
      url: '$_urlPrefix${hostJsonEncode(payload)}',
      providerId: id,
      providerName: name,
      posterUrl: poster,
      type: 'Live',
    );
  }

  @override
  Future<List<MediaTitle>> homeItems() async {
    final events = await _events();
    return <MediaTitle>[for (final event in events) _itemOf(event)];
  }

  /// One row per sport/category so the home is grouped, not one long rail.
  @override
  Future<List<MediaRow>> homeRows() async {
    final events = await _events();
    final groups = <String, List<MediaTitle>>{};
    for (final event in events) {
      final category = _categoryOf(event);
      groups
          .putIfAbsent(category.isEmpty ? 'Live Sports' : category,
              () => <MediaTitle>[])
          .add(_itemOf(event));
    }
    return <MediaRow>[
      for (final entry in groups.entries)
        MediaRow(title: entry.key, items: entry.value),
    ];
  }

  @override
  Future<List<MediaTitle>> search(String query) async {
    final needle = query.trim().toLowerCase();
    if (needle.isEmpty) return homeItems();
    final events = await _events();
    final out = <MediaTitle>[];
    for (final event in events) {
      final item = _itemOf(event);
      if (item.name.toLowerCase().contains(needle) ||
          _categoryOf(event).toLowerCase().contains(needle)) {
        out.add(item);
      }
    }
    return out;
  }

  @override
  Future<TitleDetails> load(MediaTitle title) async {
    final data = _payloadOf(title.url);
    if (data == null) {
      return const TitleDetails(entries: []);
    }
    final start = _parseTime(es(data['start']));
    final servers = eInt(data['servers']);
    final plot = <String>[
      eTrim(data['tournament']).isEmpty
          ? ''
          : 'Tournament: ${eTrim(data['tournament'])}',
      start == null ? '' : 'Starts: ${_plotTime(start)}',
      servers > 0 ? '\nAvailable servers: $servers' : '',
    ].where((line) => line.isNotEmpty).join('\n');
    return TitleDetails(
      description: plot,
      posterUrl: eTrim(data['poster']),
      type: 'Live',
      status: start == null ? '' : _statusOf(<String, dynamic>{
        'eventInfo': <String, dynamic>{'startTime': eTrim(data['start'])},
      }),
      entries: <Entry>[
        Entry(name: 'Watch Live', subtitle: name, data: title.url),
      ],
    );
  }

  @override
  Future<StreamLinks?> loadLinks(MediaTitle title, Entry entry) async {
    final source = entry.data.isNotEmpty ? entry.data : title.url;
    final data = _payloadOf(source);
    if (data == null || es(data['id']).isEmpty) return null;
    final list = await _fetchJson('channels/${es(data['id'])}.json');
    final streams = <EStream>[];
    for (final raw in eList(list)) {
      if (raw is! Map) continue;
      final stream = _toStream(eMap(raw));
      if (stream != null) streams.add(stream);
    }
    if (streams.isEmpty) return null;
    final unique = eDedupe(streams);
    // Playable-first: the original returns DASH manifests too, but the BuckMe
    // player cannot play their DRM, so HLS/MP4 comes first and DASH last.
    final ordered = <EStream>[
      for (final stream in unique)
        if (!stream.url.contains('.mpd')) stream,
      for (final stream in unique)
        if (stream.url.contains('.mpd')) stream,
    ];
    final best = ordered.first;
    return StreamLinks(
      videoUrl: best.url,
      headers: best.headers,
      sources: <Map<String, dynamic>>[
        for (final stream in ordered)
          <String, dynamic>{
            'url': stream.url,
            'label': stream.label,
            'quality': eQualityOf(stream.quality),
            'headers': stream.headers,
          }
      ],
      subtitles: ordered
          .expand((stream) => stream.subtitles)
          .map((subtitle) => <String, dynamic>{
                'url': subtitle.url,
                'label': subtitle.label,
                'headers': <String, String>{},
              })
          .toList(),
    );
  }

  /// The llfb: payload carried in a title or entry url.
  static Map<String, dynamic>? _payloadOf(String url) {
    final index = url.indexOf(_urlPrefix);
    if (index < 0) return null;
    final data = _safeJson(url.substring(index + _urlPrefix.length));
    return data is Map ? eMap(data) : null;
  }

  // ---- servers ----

  static bool _isDirect(String url) =>
      _direct.any((extension) => url.contains(extension));

  /// A `url|header=value&header=value` link, split into its parts.
  static Map<String, dynamic> _parseLink(String link) {
    final bar = link.indexOf('|');
    if (bar < 0) {
      return <String, dynamic>{'url': link, 'headers': <String, String>{}};
    }
    final headers = <String, String>{};
    for (final pair in link.substring(bar + 1).split('&')) {
      final eq = pair.indexOf('=');
      if (eq < 0) continue;
      final key = pair.substring(0, eq).trim();
      headers[_headerNames[key.toLowerCase()] ?? key] =
          pair.substring(eq + 1).trim();
    }
    return <String, dynamic>{'url': link.substring(0, bar), 'headers': headers};
  }

  static EStream? _toStream(Map<String, dynamic> source) {
    final name = eTrim(source['title']).isEmpty
        ? 'Server'
        : eTrim(source['title']);
    if (es(source['type']) == '2') {
      final webLink = eTrim(source['webLink']);
      final target = webLink.isNotEmpty ? webLink : eTrim(source['link']);
      if (target.isEmpty || !_isDirect(target)) return null;
      return EStream(url: target, label: name);
    }
    final link = _parseLink(eTrim(source['link']));
    final url = es(link['url']);
    if (url.isEmpty || !_isDirect(url)) return null;
    final headers = <String, String>{};
    for (final header in eMap(link['headers']).entries) {
      headers[header.key] = es(header.value);
    }
    if (url.contains('.mpd')) {
      // The original also forwards ClearKey DRM here; the BuckMe player has
      // no DRM fields, so only the manifest url is kept.
      return EStream(url: url, label: name, headers: headers);
    }
    if (!headers.containsKey('User-Agent')) {
      headers['User-Agent'] = _browserUserAgent;
    }
    return EStream(url: url, label: name, headers: headers);
  }
}
