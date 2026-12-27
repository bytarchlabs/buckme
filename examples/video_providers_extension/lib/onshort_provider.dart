// OnShort: short drama series from onshort.net.
//
// A WordPress site: platform pages list `article.series-card`, the search is
// the theme's wp-json endpoint, a series page carries `#onshort-player` with a
// runtime url, and that runtime JSON holds every episode's direct video url.
// Ported from OnShort.kt of the Cs-Karma repo (Kraptor123/Cs-Karma).

import 'eclipsia_framework.dart';
import 'ext_api.dart';
import 'media_models.dart';

class OnShortProvider extends Provider {
  @override
  String get id => 'onshort';

  @override
  String get name => 'OnShort';

  @override
  String get description => 'Short drama series (ShortMax, DramaWave, NetShort)';

  @override
  String get siteUrl => 'https://onshort.net';

  @override
  String get category => 'Short Dramas';

  static const String _base = 'https://onshort.net';
  static const String _ua =
      'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 '
      '(KHTML, like Gecko) Chrome/149.0.0.0 Safari/537.36';
  static const Map<String, String> _headers = <String, String>{
    'User-Agent': _ua,
    'Accept': 'text/html,application/xhtml+xml,application/xml;q=0.9,*/*;q=0.8',
  };

  /// The platforms shown on the home, like the original's mainPage.
  static const List<List<String>> _platforms = <List<String>>[
    <String>['/platform/shortmax/', 'ShortMax'],
    <String>['/platform/dramawave/', 'DramaWave'],
    <String>['/platform/netshort/', 'NetShort'],
  ];

  static String? _first(List<String> values) =>
      values.isEmpty ? null : values.first;

  static Map<String, dynamic> _jsonOf(String raw) {
    try {
      final data = hostJsonDecode(raw);
      return data is Map ? eMap(data) : <String, dynamic>{};
    } catch (_) {
      return <String, dynamic>{};
    }
  }

  // ---- listings ----

  MediaTitle? _cardOf(String node) {
    final titleNode = _first(hostHtmlSelect(node, 'h3'));
    final anchor = _first(hostHtmlSelect(node, 'a'));
    if (titleNode == null || anchor == null) return null;
    final title = eTrim(hostHtmlText(titleNode));
    final href = eTrim(hostHtmlAttr(anchor, 'href'));
    if (title.isEmpty || href.isEmpty) return null;
    final img = _first(hostHtmlSelect(node, 'img'));
    return MediaTitle(
      name: title,
      url: hostFixUrl(href, _base),
      providerId: id,
      providerName: name,
      posterUrl: img == null ? '' : eTrim(hostHtmlAttr(img, 'src')),
      type: 'TV',
    );
  }

  List<MediaTitle> _cards(String doc) {
    final out = <MediaTitle>[];
    final seen = <String>{};
    for (final node in hostHtmlSelect(doc, 'article.series-card')) {
      final item = _cardOf(node);
      if (item != null && seen.add(item.url)) out.add(item);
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
    for (final platform in _platforms) {
      try {
        final raw = await hostFetch('$_base${platform[0]}',
            headers: _headers, referer: '$_base/');
        final items = _cards(hostHtmlParse(raw));
        if (items.isNotEmpty) {
          rows.add(MediaRow(title: platform[1], items: items));
        }
      } catch (_) {}
    }
    return rows;
  }

  @override
  Future<List<MediaTitle>> search(String query) async {
    final raw = await hostFetch(
        '$_base/wp-json/onshort-theme/v1/search'
        '?q=${hostUrlEncode(query)}&limit=48&lang=en',
        headers: _headers,
        referer: '$_base/');
    final out = <MediaTitle>[];
    for (final item in eList(_jsonOf(raw)['results'])) {
      final map = eMap(item);
      final title = eTrim(map['title']);
      final url = eTrim(map['url']);
      if (title.isEmpty || url.isEmpty) continue;
      out.add(MediaTitle(
        name: title,
        url: url,
        providerId: id,
        providerName: name,
        posterUrl: eTrim(map['cover']),
        type: 'TV',
      ));
    }
    return out;
  }

  @override
  Future<TitleDetails> load(MediaTitle title) async {
    final raw =
        await hostFetch(title.url, headers: _headers, referer: '$_base/');
    final doc = hostHtmlParse(raw);
    final player = _first(hostHtmlSelect(doc, '#onshort-player'));
    final runtimeUrl =
        player == null ? '' : eTrim(hostHtmlAttr(player, 'data-runtime'));
    final posterNode =
        _first(hostHtmlSelect(doc, 'meta[property="og:image"]'));
    final descriptionNode =
        _first(hostHtmlSelect(doc, 'meta[property="og:description"]'));
    final tags = <String>[
      for (final node in hostHtmlSelect(doc, 'div.tag-cloud span'))
        eTrim(hostHtmlText(node)),
    ]..removeWhere((tag) => tag.isEmpty);
    var total = 0;
    for (final node in hostHtmlSelect(doc, 'button.episode-button')) {
      final number = int.tryParse(hostHtmlAttr(node, 'data-episode'));
      if (number != null && number > total) total = number;
    }
    // The runtime knows the episode list even when the page doesn't render
    // the buttons.
    if (runtimeUrl.isNotEmpty) {
      try {
        final runtime = _jsonOf(await hostFetch(runtimeUrl,
            headers: _headers, referer: '$_base/'));
        final count = eList(runtime['episodes']).length;
        if (count > total) total = count;
      } catch (_) {}
    }
    final entries = <Entry>[
      for (var episode = 1; episode <= total; episode++)
        Entry(
          name: 'Episode $episode',
          data: hostJsonEncode(<String, dynamic>{
            'runtime': runtimeUrl,
            'episode': episode,
          }),
        ),
    ];
    return TitleDetails(
      description:
          descriptionNode == null ? '' : eTrim(hostHtmlAttr(descriptionNode, 'content')),
      posterUrl:
          posterNode == null ? '' : eTrim(hostHtmlAttr(posterNode, 'content')),
      type: 'TV',
      tags: tags,
      entries: entries,
    );
  }

  @override
  Future<StreamLinks?> loadLinks(MediaTitle title, Entry entry) async {
    final info = _jsonOf(entry.data);
    final runtimeUrl = eTrim(info['runtime']);
    final episodeNo = eInt(info['episode']);
    if (runtimeUrl.isEmpty || episodeNo <= 0) return null;
    final runtime = _jsonOf(await hostFetch(runtimeUrl,
        headers: _headers, referer: '$_base/'));
    String videoUrl = '';
    for (final item in eList(runtime['episodes'])) {
      final map = eMap(item);
      if (eInt(map['episode']) == episodeNo) {
        videoUrl = eTrim(map['url']);
        break;
      }
    }
    if (videoUrl.isEmpty) {
      final resolver = eTrim(runtime['episode_resolver']);
      if (resolver.isNotEmpty) {
        final single = _jsonOf(await hostFetch(
            resolver.replaceAll('{episode}', '$episodeNo'),
            headers: _headers,
            referer: '$_base/'));
        videoUrl = eTrim(single['url']);
      }
    }
    if (videoUrl.isEmpty) return null;
    final headers = <String, String>{'User-Agent': _ua};
    return StreamLinks(
      videoUrl: videoUrl,
      headers: headers,
      sources: <Map<String, dynamic>>[
        <String, dynamic>{
          'url': videoUrl,
          'label': videoUrl.contains('.m3u8') ? 'HLS' : 'Video',
          'headers': headers,
        },
      ],
    );
  }
}
