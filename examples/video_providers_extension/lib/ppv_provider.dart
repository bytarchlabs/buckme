// PPV: live sports and 24/7 channels from ppv.st.
//
// The catalog is JSON: https://api.ppv.st/api/streams lists events, each with
// one or more channels carrying an embed iframe (streamer.st/embed/...). The
// embed builds its m3u8 url in obfuscated JavaScript, so the stream is read by
// loading the embed in the host's headless WebView (hostSniffStream).
// Reverse engineered from PPVProvider.cs3 (classes.dex).

import 'eclipsia_framework.dart';
import 'ext_api.dart';
import 'media_models.dart';

class PpvProvider extends Provider {
  @override
  String get id => 'ppv';

  @override
  String get name => 'PPV';

  @override
  String get description => 'Live sports and 24/7 channels from PPV';

  @override
  String get siteUrl => 'https://ppv.st';

  @override
  String get category => 'Live TV';

  static const List<String> _apiHosts = <String>[
    'https://api.ppv.st/api/streams',
    'https://api.ppv.cx/api/streams',
  ];
  static const String _urlPrefix = 'ppv:';
  static const String _browserUa =
      'Mozilla/5.0 (Linux; Android 14; Pixel 8) AppleWebKit/537.36 '
      '(KHTML, like Gecko) Chrome/131.0.0.0 Mobile Safari/537.36';
  static const String _playerUa = 'VLC/3.0.20 LibVLC/3.0.20';

  /// The catalog channels, kept for this media call.
  List<Map<String, dynamic>>? _channels;

  static Map<String, dynamic> _jsonOf(String raw) {
    try {
      final data = hostJsonDecode(raw);
      return data is Map ? eMap(data) : <String, dynamic>{};
    } catch (_) {
      return <String, dynamic>{};
    }
  }

  // ---- catalog ----

  /// Every channel of every event, flattened with its event's category.
  Future<List<Map<String, dynamic>>> _catalog() async {
    final cached = _channels;
    if (cached != null) return cached;
    for (final api in _apiHosts) {
      try {
        final raw = await hostFetch(api, headers: <String, String>{
          'User-Agent': _browserUa,
          'Accept': 'application/json',
        });
        final data = _jsonOf(raw);
        final events = data['streams'];
        final out = <Map<String, dynamic>>[];
        if (events is List) {
          for (final event in events) {
            final eventMap = eMap(event);
            for (final channel in eList(eventMap['streams'])) {
              final map = eMap(channel);
              if (eTrim(map['iframe']).isEmpty) continue;
              out.add(_channelOf(eventMap, map));
            }
          }
        }
        if (out.isNotEmpty) {
          _channels = out;
          return out;
        }
      } catch (_) {}
    }
    return <Map<String, dynamic>>[];
  }

  static Map<String, dynamic> _channelOf(
      Map<String, dynamic> event, Map<String, dynamic> channel) {
    final category = eTrim(event['category']);
    return <String, dynamic>{
      'name': eTrim(channel['name']),
      'tag': eTrim(channel['tag']),
      'source': eTrim(channel['source_tag']),
      'poster': eTrim(channel['poster']),
      'iframe': eTrim(channel['iframe']),
      'category':
          category.isNotEmpty ? category : eTrim(channel['category_name']),
      'starts': eInt(channel['starts_at']),
      'ends': eInt(channel['ends_at']),
      'always': eInt(channel['always_live']) == 1,
      'viewers': eTrim(channel['viewers']),
      'sub': <Map<String, dynamic>>[
        for (final sub in eList(channel['substreams']))
          <String, dynamic>{
            'name': eTrim(eMap(sub)['name']),
            'source': eTrim(eMap(sub)['source_tag']),
            'iframe': eTrim(eMap(sub)['iframe']),
          },
      ],
    };
  }

  MediaTitle _itemOf(Map<String, dynamic> channel) {
    final name = eTrim(channel['name']);
    return MediaTitle(
      name: name.isEmpty ? 'Live' : name,
      url: '$_urlPrefix${hostJsonEncode(channel)}',
      providerId: id,
      providerName: this.name,
      posterUrl: eTrim(channel['poster']),
      type: 'Live',
    );
  }

  static Map<String, dynamic>? _payloadOf(String url) {
    final index = url.indexOf(_urlPrefix);
    if (index < 0) return null;
    final raw = url.substring(index + _urlPrefix.length);
    final data = _jsonOf(raw);
    return data.isEmpty ? null : data;
  }

  // ---- provider api ----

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
    final groups = <String, List<Map<String, dynamic>>>{};
    for (final channel in channels) {
      final category = eTrim(channel['category']);
      groups
          .putIfAbsent(category.isEmpty ? 'Live' : category,
              () => <Map<String, dynamic>>[])
          .add(channel);
    }
    final entries = groups.entries.toList()
      ..sort((a, b) => b.value.length.compareTo(a.value.length));
    return <MediaRow>[
      for (final entry in entries)
        MediaRow(
          title: entry.key,
          items: <MediaTitle>[
            for (final channel in entry.value.take(30)) _itemOf(channel),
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
      if (eTrim(channel['name']).toLowerCase().contains(needle) ||
          eTrim(channel['tag']).toLowerCase().contains(needle) ||
          eTrim(channel['category']).toLowerCase().contains(needle)) {
        out.add(_itemOf(channel));
      }
      if (out.length >= 60) break;
    }
    return out;
  }

  @override
  Future<TitleDetails> load(MediaTitle title) async {
    final channel = _payloadOf(title.url);
    if (channel == null) return const TitleDetails(entries: <Entry>[]);
    final starts = eInt(channel['starts']);
    final ends = eInt(channel['ends']);
    final now = DateTime.now().millisecondsSinceEpoch ~/ 1000;
    final status = eInt(channel['always']) == 1 || (starts <= now && (ends == 0 || now < ends))
        ? 'LIVE'
        : starts > now
            ? 'UPCOMING'
            : 'ENDED';
    final lines = <String>[
      if (eTrim(channel['source']).isNotEmpty) eTrim(channel['source']),
      if (eTrim(channel['category']).isNotEmpty)
        'Category: ${eTrim(channel['category'])}',
      if (eTrim(channel['viewers']).isNotEmpty)
        'Viewers: ${eTrim(channel['viewers'])}',
      if (ends > starts && starts > 0)
        'Ends: ${DateTime.fromMillisecondsSinceEpoch(ends * 1000).toLocal()}',
    ];
    final entries = <Entry>[
      Entry(
        name: 'Watch Live',
        subtitle: eTrim(channel['source']),
        data: hostJsonEncode(<String, dynamic>{
          'iframe': eTrim(channel['iframe']),
          'name': eTrim(channel['name']),
          'label': 'HD',
        }),
      ),
    ];
    for (final sub in eList(channel['sub'])) {
      final map = eMap(sub);
      final iframe = eTrim(map['iframe']);
      if (iframe.isEmpty) continue;
      entries.add(Entry(
        name: 'Watch SD',
        subtitle: eTrim(map['source']),
        data: hostJsonEncode(<String, dynamic>{
          'iframe': iframe,
          'name': eTrim(map['name']),
          'label': 'SD',
        }),
      ));
    }
    return TitleDetails(
      description: lines.join('\n'),
      posterUrl: eTrim(channel['poster']),
      type: 'Live',
      status: status,
      entries: entries,
    );
  }

  @override
  Future<StreamLinks?> loadLinks(MediaTitle title, Entry entry) async {
    final info = _jsonOf(entry.data);
    final iframe = eTrim(info['iframe']);
    if (iframe.isEmpty) return null;
    final sniffed = await hostSniffStream(iframe, referer: 'https://ppv.st/');
    if (sniffed == null) {
      throw Exception('Could not read the stream from this server');
    }
    final url = eTrim(sniffed['url']);
    if (url.isEmpty) return null;
    final headers = <String, String>{
      for (final header in eMap(sniffed['headers']).entries)
        header.key.toString(): header.value.toString(),
    };
    if (!headers.keys.any((key) => key.toLowerCase() == 'user-agent')) {
      headers['User-Agent'] = _playerUa;
    }
    final label = eTrim(info['label']).isEmpty ? 'Live' : eTrim(info['label']);
    return StreamLinks(
      videoUrl: url,
      headers: headers,
      sources: <Map<String, dynamic>>[
        <String, dynamic>{'url': url, 'label': label, 'headers': headers},
      ],
    );
  }
}
