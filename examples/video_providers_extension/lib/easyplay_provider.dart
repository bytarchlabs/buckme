// EasyPlay: live TV from the EasyPlay line service.
//
// The service hands out an Xtream panel: a POST to
// https://easyapi.sh/live-tv/api/v1/acquire with `{"takeover":true}` and an
// installation identity (token + device id) returns a playlist url like
// `http://panel:port/get.php?username=...&password=...&output=...`. The panel
// is then read through its player_api.php (live categories and streams) and
// played from `panel/live/<user>/<pass>/<stream>.<ext>`.
//
// Reverse engineered from EasyPlayProvider.cs3 (classes.dex).

import 'dart:math' as math;

import 'eclipsia_framework.dart';
import 'ext_api.dart';
import 'media_models.dart';

class EasyPlayProvider extends Provider {
  @override
  String get id => 'easyplay';

  @override
  String get name => 'EasyPlay';

  @override
  String get description => 'Live TV channels from the EasyPlay line';

  @override
  String get siteUrl => 'https://easyapi.sh';

  @override
  String get category => 'Live TV';

  static const List<String> _apiHosts = <String>[
    'https://easyapi.sh',
    'https://popcornflix.app',
  ];
  static const String _acquirePath = '/live-tv/api/v1/acquire';
  static const String _appUserAgent = 'okhttp/5.3.0';
  static const String _playerUserAgent = 'VLC/3.0.20 LibVLC/3.0.20';
  static const String _tokenKey = 'easyplay_token';
  static const String _deviceKey = 'easyplay_device';
  static const String _urlPrefix = 'easyplay:';
  static const int _rowLimit = 30;
  static const int _searchLimit = 80;

  /// The panel credentials, kept for this media call.
  _Lease? _lease;

  /// The catalog, kept for this media call.
  List<_Channel>? _channels;

  /// Why the last acquire failed, shown instead of a generic message.
  String _lastError = '';

  // ---- identity / acquire ----

  static String _randomHex(int bytes) {
    final random = math.Random.secure();
    final buffer = StringBuffer();
    for (var i = 0; i < bytes; i++) {
      buffer.write(random.nextInt(256).toRadixString(16).padLeft(2, '0'));
    }
    return buffer.toString();
  }

  /// The installation identity the service knows this device by: a random
  /// token and a device id, persisted so the line stays the same.
  Future<Map<String, String>> _identity() async {
    var token = '';
    var device = '';
    try {
      token = (await hostStorageGet(_tokenKey)).trim();
      device = (await hostStorageGet(_deviceKey)).trim();
    } catch (_) {}
    if (token.isEmpty || device.isEmpty) {
      token = _randomHex(32);
      device = token.length > 16 ? token.substring(0, 16) : token;
      try {
        await hostStorageSet(_tokenKey, token);
        await hostStorageSet(_deviceKey, device);
      } catch (_) {}
    }
    return <String, String>{'token': token, 'device': device};
  }

  static dynamic _safeJson(String text) {
    if (text.trim().isEmpty) return null;
    try {
      return hostJsonDecode(text);
    } catch (_) {
      return null;
    }
  }

  /// Asks the line service for a panel, trying each known host.
  Future<_Lease?> _acquire({bool force = false}) async {
    final cached = _lease;
    final now = DateTime.now().millisecondsSinceEpoch;
    if (!force && cached != null && cached.expiresAtMs > now) return cached;
    final identity = await _identity();
    final headers = <String, String>{
      'X-Installation-Token': identity['token'] ?? '',
      'X-Device-Id': identity['device'] ?? '',
      'Content-Type': 'application/json',
      'User-Agent': _appUserAgent,
    };
    _lastError = '';
    void remember(String message) {
      // The first host is the primary one: keep its reason, not a fallback's.
      if (_lastError.isEmpty && message.isNotEmpty) _lastError = message;
    }

    for (final host in _apiHosts) {
      try {
        final response = await hostPostJson(
            '$host$_acquirePath', <String, dynamic>{'takeover': true},
            headers: headers);
        final status = eInt(response['status']);
        final body = eHttpBody(response);
        if (status == 409) {
          remember('another device is using the line');
          continue;
        }
        if (status < 200 || status >= 300) {
          final error = eTrim(eMap(_safeJson(body))['error']);
          remember(error.isNotEmpty ? error : 'HTTP $status');
          continue;
        }
        final lease =
            _parseLease(eTrim(eMap(_safeJson(body))['playlist_url']));
        if (lease != null) {
          _lease = lease;
          _lastError = '';
          return lease;
        }
        remember('the line returned no playlist');
      } catch (e) {
        remember(e.toString().replaceFirst('Exception: ', ''));
      }
    }
    hostLog('EasyPlay acquire failed: $_lastError');
    return null;
  }

  Exception _lineError() {
    final reason =
        _lastError.isEmpty ? 'the line service is unavailable' : _lastError;
    // The service hands out a limited pool of lines: a 503 usually clears up.
    final hint = reason.toLowerCase().contains('unavailable')
        ? ' (no free line right now - try again later)'
        : '';
    return Exception('EasyPlay: $reason$hint');
  }

  /// The Xtream credentials inside a playlist url:
  /// `http://panel:port/get.php?username=...&password=...&output=...`.
  static _Lease? _parseLease(String playlistUrl) {
    final url = playlistUrl.trim();
    if (url.isEmpty) return null;
    final getIndex = url.indexOf('get.php');
    final rawBase = getIndex < 0 ? '' : url.substring(0, getIndex);
    if (rawBase.isEmpty || !rawBase.toLowerCase().startsWith('http')) {
      return null;
    }
    // Panels are plain http; the service hands out https bases.
    var base = rawBase.replaceFirst(
        RegExp('^https://', caseSensitive: false), 'http://');
    if (!base.endsWith('/')) base = '$base/';
    final query = url.indexOf('?');
    if (query < 0) return null;
    final params = <String, String>{};
    for (final pair in url.substring(query + 1).split('&')) {
      final eq = pair.indexOf('=');
      if (eq <= 0) continue;
      params[pair.substring(0, eq)] = pair.substring(eq + 1);
    }
    final username = eTrim(params['username']);
    final password = eTrim(params['password']);
    if (username.isEmpty || password.isEmpty) return null;
    final output = eTrim(params['output']);
    return _Lease(
      base: base,
      username: username,
      password: password,
      output: output.isEmpty ? 'm3u8' : output,
      expiresAtMs: DateTime.now().millisecondsSinceEpoch + 6 * 60 * 60 * 1000,
    );
  }

  // ---- catalog ----

  Future<List<_Channel>> _catalog() async {
    final cached = _channels;
    if (cached != null) return cached;
    final lease = await _acquire();
    if (lease == null) throw _lineError();
    final user = hostUrlEncode(lease.username);
    final pass = hostUrlEncode(lease.password);
    final categories = <String, String>{};
    try {
      final raw = await hostFetch('${lease.base}player_api.php'
          '?username=$user&password=$pass&action=get_live_categories');
      final data = _safeJson(raw);
      if (data is List) {
        for (final item in data) {
          final map = eMap(item);
          final id = eTrim(map['category_id']);
          if (id.isNotEmpty) categories[id] = eTrim(map['category_name']);
        }
      }
    } catch (_) {}
    final channels = <_Channel>[];
    try {
      final raw = await hostFetch('${lease.base}player_api.php'
          '?username=$user&password=$pass&action=get_live_streams');
      final data = _safeJson(raw);
      if (data is List) {
        for (final item in data) {
          final map = eMap(item);
          final streamId = eTrim(map['stream_id']);
          if (streamId.isEmpty) continue;
          final categoryId = eTrim(map['category_id']);
          final channel = _Channel(
            streamId: streamId,
            name: eTrim(map['name']),
            icon: eTrim(map['stream_icon']),
            categoryId: categoryId,
            category: categories[categoryId] ?? '',
          );
          channels.add(channel);
        }
      }
    } catch (_) {}
    if (channels.isEmpty) {
      throw Exception('EasyPlay: the panel returned no channels');
    }
    channels.sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
    _channels = channels;
    return channels;
  }

  MediaTitle _itemOf(_Channel channel) {
    final payload = <String, dynamic>{
      'streamId': channel.streamId,
      'name': channel.name,
      'icon': channel.icon,
      'category': channel.category,
    };
    return MediaTitle(
      name: channel.name.isEmpty ? 'Channel ${channel.streamId}' : channel.name,
      url: '$_urlPrefix${hostJsonEncode(payload)}',
      providerId: id,
      providerName: name,
      posterUrl: channel.icon,
      type: 'Live',
    );
  }

  static Map<String, dynamic>? _payloadOf(String url) {
    final index = url.indexOf(_urlPrefix);
    if (index < 0) return null;
    final data = _safeJson(url.substring(index + _urlPrefix.length));
    return data is Map ? eMap(data) : null;
  }

  /// Rows in EasyPlay's order: Arabic, 24/7 and VIP first, then the biggest
  /// categories.
  static int _rowRank(String category) {
    final lower = category.toLowerCase();
    if (lower.contains('arab')) return 0;
    if (lower.contains('24')) return 1;
    if (lower.contains('vip')) return 2;
    return 3;
  }

  @override
  Future<List<MediaTitle>> homeItems() async {
    final rows = await homeRows();
    return <MediaTitle>[
      for (final row in rows) ...row.items,
    ];
  }

  @override
  Future<List<MediaRow>> homeRows() async {
    final channels = await _catalog();
    final groups = <String, List<_Channel>>{};
    for (final channel in channels) {
      final key = channel.category.isEmpty ? 'Other' : channel.category;
      groups.putIfAbsent(key, () => <_Channel>[]).add(channel);
    }
    final entries = groups.entries.toList()
      ..sort((a, b) {
        final byRank = _rowRank(a.key).compareTo(_rowRank(b.key));
        if (byRank != 0) return byRank;
        return b.value.length.compareTo(a.value.length);
      });
    return <MediaRow>[
      for (final entry in entries.take(24))
        MediaRow(
          title: entry.key,
          items: <MediaTitle>[
            for (final channel in entry.value.take(_rowLimit))
              _itemOf(channel),
          ],
        ),
    ];
  }

  @override
  Future<List<MediaTitle>> search(String query) async {
    final needle = query.trim().toLowerCase();
    if (needle.isEmpty) return homeItems();
    final channels = await _catalog();
    final out = <MediaTitle>[];
    for (final channel in channels) {
      if (channel.name.toLowerCase().contains(needle) ||
          channel.category.toLowerCase().contains(needle)) {
        out.add(_itemOf(channel));
        if (out.length >= _searchLimit) break;
      }
    }
    return out;
  }

  @override
  Future<TitleDetails> load(MediaTitle title) async {
    final payload = _payloadOf(title.url);
    if (payload == null) return const TitleDetails(entries: <Entry>[]);
    final channel = eTrim(payload['name']);
    final category = eTrim(payload['category']);
    final icon = eTrim(payload['icon']);
    return TitleDetails(
      description: <String>[
        if (category.isNotEmpty) 'Category: $category',
        'Live channel',
      ].join('\n'),
      posterUrl: icon,
      type: 'Live',
      entries: <Entry>[
        Entry(
          name: 'Watch Live',
          subtitle: channel,
          data: title.url,
        ),
      ],
    );
  }

  @override
  Future<StreamLinks?> loadLinks(MediaTitle title, Entry entry) async {
    final payload = _payloadOf(entry.data.isNotEmpty ? entry.data : title.url);
    if (payload == null) return null;
    final streamId = eTrim(payload['streamId']);
    if (streamId.isEmpty) return null;
    final lease = await _acquire();
    if (lease == null) throw _lineError();
    final base = '${lease.base}live/${lease.username}/${lease.password}/'
        '$streamId';
    final headers = <String, String>{'User-Agent': _playerUserAgent};
    // HLS first (seekable, plays everywhere), the raw TS as the fallback.
    return StreamLinks(
      videoUrl: '$base.m3u8',
      headers: headers,
      sources: <Map<String, dynamic>>[
        <String, dynamic>{
          'url': '$base.m3u8',
          'label': 'HLS',
          'headers': headers,
        },
        <String, dynamic>{
          'url': '$base.ts',
          'label': 'TS',
          'headers': headers,
        },
      ],
    );
  }
}

/// An Xtream panel from the line service.
class _Lease {
  const _Lease({
    required this.base,
    required this.username,
    required this.password,
    required this.output,
    required this.expiresAtMs,
  });

  final String base;
  final String username;
  final String password;
  final String output;
  final int expiresAtMs;
}

/// One live channel of the panel.
class _Channel {
  const _Channel({
    required this.streamId,
    required this.name,
    required this.icon,
    required this.categoryId,
    required this.category,
  });

  final String streamId;
  final String name;
  final String icon;
  final String categoryId;
  final String category;
}
