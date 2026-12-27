// TVGarden: live TV channels by country from tvgarden.world.
//
// The channels are a public dataset: one JSON file per country at
// raw.githubusercontent.com/famelack/famelack-data/tv/countries/<code>.json,
// each channel carrying its name and a `sources.streams` (or `sources.youtube`)
// list. Ported from TVGarden.kt of the Cs-Karma repo (Kraptor123/Cs-Karma).

import 'eclipsia_framework.dart';
import 'ext_api.dart';
import 'media_models.dart';

class TvGardenProvider extends Provider {
  @override
  String get id => 'tvgarden';

  @override
  String get name => 'TVGarden';

  @override
  String get description => 'Live TV channels by country';

  @override
  String get siteUrl => 'https://tvgarden.world';

  @override
  String get category => 'Live TV';

  static const String _api =
      'https://raw.githubusercontent.com/famelack/famelack-data/'
      'refs/heads/main/tv/countries';
  static const String _ua =
      'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 '
      '(KHTML, like Gecko) Chrome/110.0.0.0 Safari/537.36';
  static const String _urlPrefix = 'tvgarden:';

  /// The countries the original ships, in its order.
  static const List<String> _countries = <String>[
    'tr', 'us', 'uk', 'de', 'fr', 'es', 'it', 'nl', 'ru', 'jp',
    'kr', 'cn', 'in', 'br', 'mx', 'ar', 'ca', 'au', 'az', 'ch',
    'at', 'be', 'se', 'no', 'dk', 'fi', 'pt', 'gr', 'ua',
    'eg', 'dz', 'ma', 'tn', 'ly',
  ];

  /// A country flag as the channel poster.
  static String _flag(String countryCode) {
    final code = countryCode.toLowerCase() == 'uk'
        ? 'gb'
        : countryCode.toLowerCase();
    return 'https://flagcdn.com/w320/$code.png';
  }

  static Map<String, dynamic> _jsonOf(String raw) {
    try {
      final data = hostJsonDecode(raw);
      return data is Map ? eMap(data) : <String, dynamic>{};
    } catch (_) {
      return <String, dynamic>{};
    }
  }

  static Map<String, dynamic>? _payloadOf(String url) {
    final index = url.indexOf(_urlPrefix);
    if (index < 0) return null;
    final data = _jsonOf(url.substring(index + _urlPrefix.length));
    return data.isEmpty ? null : data;
  }

  /// The playable url of a channel: its first stream, else its first
  /// YouTube source.
  static String _streamOf(Map<String, dynamic> channel) {
    final sources = eMap(channel['sources']);
    final streams = eList(sources['streams']);
    if (streams.isNotEmpty) return eTrim(streams.first);
    final youtube = eList(sources['youtube']);
    if (youtube.isNotEmpty) return eTrim(youtube.first);
    return '';
  }

  /// One country's channels, capped so a home call stays bounded.
  Future<List<MediaTitle>> _channelsFor(String country, {int limit = 30}) async {
    final raw = await hostFetch('$_api/$country.json',
        headers: const <String, String>{'User-Agent': _ua});
    final data = hostJsonDecode(raw);
    final out = <MediaTitle>[];
    if (data is! List) return out;
    final flag = _flag(country);
    for (final item in data) {
      final channel = eMap(item);
      final name = eTrim(channel['name']);
      final stream = _streamOf(channel);
      if (name.isEmpty || stream.isEmpty) continue;
      out.add(MediaTitle(
        name: name,
        url: '$_urlPrefix${hostJsonEncode(<String, dynamic>{
          'name': name,
          'stream': stream,
          'poster': flag,
          'country': country,
        })}',
        providerId: id,
        providerName: this.name,
        posterUrl: flag,
        type: 'Live',
      ));
      if (out.length >= limit) break;
    }
    return out;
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
    final rows = <MediaRow>[];
    // Each country file is large: show the first rows, not all 35.
    for (final country in _countries) {
      if (rows.length >= 10) break;
      try {
        final items = await _channelsFor(country);
        if (items.isNotEmpty) {
          rows.add(MediaRow(title: country.toUpperCase(), items: items));
        }
      } catch (_) {}
    }
    return rows;
  }

  @override
  Future<List<MediaTitle>> search(String query) async {
    final needle = query.trim().toLowerCase();
    if (needle.isEmpty) return homeItems();
    final out = <MediaTitle>[];
    for (final country in _countries) {
      try {
        final items = await _channelsFor(country, limit: 20);
        for (final item in items) {
          if (item.name.toLowerCase().contains(needle)) out.add(item);
        }
      } catch (_) {}
      // Enough is enough: the rest of the countries would only add noise.
      if (out.length >= 40) break;
    }
    return out;
  }

  @override
  Future<TitleDetails> load(MediaTitle title) async {
    final payload = _payloadOf(title.url);
    if (payload == null) return const TitleDetails(entries: <Entry>[]);
    final name = eTrim(payload['name']);
    final poster = eTrim(payload['poster']);
    return TitleDetails(
      description: 'Live Stream',
      posterUrl: poster,
      type: 'Live',
      entries: <Entry>[
        Entry(name: name.isEmpty ? 'Watch Live' : name, data: title.url),
      ],
    );
  }

  @override
  Future<StreamLinks?> loadLinks(MediaTitle title, Entry entry) async {
    final payload = _payloadOf(entry.data.isNotEmpty ? entry.data : title.url);
    if (payload == null) return null;
    final stream = eTrim(payload['stream']);
    if (stream.isEmpty) return null;
    final headers = <String, String>{
      'User-Agent': _ua,
      'Referer': 'https://tvgarden.world/',
    };
    if (stream.contains('youtube') || stream.contains('youtu.be')) {
      final id = _youtubeId(stream);
      if (id.isEmpty) return null;
      final media =
          await hostExtractMedia('https://www.youtube.com/watch?v=$id');
      final links = <Map<String, dynamic>>[];
      for (final raw in eList(media['links'])) {
        final map = eMap(raw);
        final url = eTrim(map['url']);
        if (url.isEmpty) continue;
        links.add(<String, dynamic>{
          'url': url,
          'label': eTrim(map['name']),
          'quality': eInt(map['quality']),
          'headers': map['headers'] ?? <String, String>{},
        });
      }
      if (links.isEmpty) return null;
      return StreamLinks(
        videoUrl: eTrim(links.first['url']),
        headers: links.first['headers'],
        sources: links,
      );
    }
    final type = stream.contains('.m3u8') ? 'HLS' : 'Live';
    return StreamLinks(
      videoUrl: stream,
      headers: headers,
      sources: <Map<String, dynamic>>[
        <String, dynamic>{
          'url': stream,
          'label': type,
          'headers': headers,
        },
      ],
    );
  }

  static String _youtubeId(String url) {
    String after(String marker) {
      final index = url.indexOf(marker);
      return index < 0 ? '' : url.substring(index + marker.length);
    }

    String beforeAny(String text, List<String> markers) {
      var out = text;
      for (final marker in markers) {
        final index = out.indexOf(marker);
        if (index >= 0) out = out.substring(0, index);
      }
      return out;
    }

    if (url.contains('watch?v=')) {
      return beforeAny(after('watch?v='), <String>['&', '#']);
    }
    if (url.contains('youtu.be/')) {
      return beforeAny(after('youtu.be/'), <String>['?', '#']);
    }
    if (url.contains('/embed/')) {
      return beforeAny(after('/embed/'), <String>['?', '#']);
    }
    return url.substring(url.lastIndexOf('/') + 1);
  }
}
