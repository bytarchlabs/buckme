// AniKoto: anime with sub and dub from anikototv.to (the site redirects to
// anikototv.bz).
//
// The site is plain HTML plus three XHR endpoints:
//   /ajax/episode/list/<animeId>   -> episode anchors with data-ids
//   /ajax/server/list?servers=...  -> per-audio server list (data-link-id)
//   /ajax/server?get=<linkId>      -> the embed url for one server
// The embeds (MegaPlay, Vidtube, Vidwish) expose their streams through
// /stream/getSourcesNew, which can answer with an AES-CBC encrypted `enc`
// token. Reverse engineered from AniKoto.cs3 (classes.dex).

import 'eclipsia_framework.dart';
import 'ext_api.dart';
import 'media_models.dart';

class AniKotoProvider extends Provider {
  @override
  String get id => 'anikoto';

  @override
  String get name => 'AniKoto';

  @override
  String get description => 'Anime with sub and dub from AniKoto';

  @override
  String get siteUrl => 'https://anikototv.to';

  @override
  String get category => 'Anime';

  static const String _base = 'https://anikototv.to';
  static const String _browserUa =
      'Mozilla/5.0 (Linux; Android 14; Pixel 8) AppleWebKit/537.36 '
      '(KHTML, like Gecko) Chrome/131.0.0.0 Mobile Safari/537.36';
  static const String _embedUa =
      'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 '
      '(KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36';

  /// The home shelves, like the original's main page.
  static const List<List<String>> _shelves = <List<String>>[
    <String>['/latest-updated', 'Latest Updated'],
    <String>['/most-viewed', 'Most Popular'],
    <String>['/status/currently-airing', 'Ongoing'],
    <String>['/type/movie', 'Movies'],
  ];

  // ---- headers ----

  static const Map<String, String> _browserHeaders = <String, String>{
    'User-Agent': _browserUa,
    'Accept':
        'text/html,application/xhtml+xml,application/xml;q=0.9,*/*;q=0.8',
    'Accept-Language': 'en-US,en;q=0.5',
  };

  static Map<String, String> _ajaxHeaders(String referer) =>
      <String, String>{
        'User-Agent': _browserUa,
        'X-Requested-With': 'XMLHttpRequest',
        'Accept': 'application/json, text/javascript, */*; q=0.01',
        'Referer': referer,
      };

  // ---- helpers ----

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

  /// The poster url of an <img> node (lazy-loaded images keep it in data-src).
  static String _imageUrl(String node) {
    var url = hostHtmlAttr(node, 'data-src').trim();
    if (url.isEmpty) url = hostHtmlAttr(node, 'src').trim();
    return url;
  }

  // ---- listings ----

  List<MediaTitle> _parseListing(String html) {
    final doc = hostHtmlParse(html);
    final out = <MediaTitle>[];
    for (final node in hostHtmlSelect(doc, 'div.item, div.flw-item')) {
      final item = _itemOf(node);
      if (item != null) out.add(item);
    }
    return out;
  }

  MediaTitle? _itemOf(String node) {
    final titleNode = _first(hostHtmlSelect(node, 'a.name.d-title')) ??
        _first(hostHtmlSelect(node, 'a[title]')) ??
        _first(hostHtmlSelect(node, 'a[href*="/watch/"]'));
    if (titleNode == null) return null;
    var href = hostHtmlAttr(titleNode, 'href').trim();
    if (href.isEmpty) {
      final anchor = _first(hostHtmlSelect(node, 'div.poster a, a'));
      href = anchor == null ? '' : hostHtmlAttr(anchor, 'href').trim();
    }
    var title = hostHtmlText(titleNode).trim();
    if (title.isEmpty) title = hostHtmlAttr(titleNode, 'title').trim();
    if (href.isEmpty || title.isEmpty) return null;
    final posterNode = _first(hostHtmlSelect(node, 'div.poster img, img'));
    final poster = posterNode == null ? '' : _imageUrl(posterNode);
    final typeNode = _first(hostHtmlSelect(node, '.tick-type, .item-type'));
    final typeText = typeNode == null ? '' : hostHtmlText(typeNode).trim();
    return MediaTitle(
      name: title,
      url: href.replaceFirst(RegExp(r'/ep-\d+$'), ''),
      providerId: id,
      providerName: name,
      posterUrl: poster,
      type: typeText.toLowerCase().contains('movie') ? 'Movie' : 'Anime',
    );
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
    for (final shelf in _shelves) {
      try {
        final raw = await hostFetch('$_base${shelf[0]}?page=1',
            headers: _browserHeaders, referer: _base);
        final items = _parseListing(raw);
        if (items.isNotEmpty) {
          rows.add(MediaRow(title: shelf[1], items: items));
        }
      } catch (_) {}
    }
    return rows;
  }

  @override
  Future<List<MediaTitle>> search(String query) async {
    final raw = await hostFetch(
        '$_base/filter?keyword=${hostUrlEncode(query)}',
        headers: _browserHeaders,
        referer: _base);
    return _parseListing(raw);
  }

  // ---- details ----

  /// The anime id of a watch page (`#watch-main` data-id).
  static String _animeId(String doc, String html) {
    for (final selector in <String>['#watch-main', '[data-id]']) {
      final node = _first(hostHtmlSelect(doc, selector));
      if (node == null) continue;
      final id = hostHtmlAttr(node, 'data-id').trim();
      if (id.isNotEmpty) return id;
    }
    final match = RegExp(r"data-id=['\x22](\d+)['\x22]").firstMatch(html);
    return match?.group(1) ?? '';
  }

  @override
  Future<TitleDetails> load(MediaTitle title) async {
    final url = title.url;
    final raw = await hostFetch(url, headers: _browserHeaders);
    final doc = hostHtmlParse(raw);
    final posterNode = _first(hostHtmlSelect(doc, '#w-info .poster img')) ??
        _first(hostHtmlSelect(doc, 'img[itemprop=image]')) ??
        _first(hostHtmlSelect(doc, '.poster img'));
    final poster = posterNode == null ? '' : _imageUrl(posterNode);
    final descriptionNode =
        _first(hostHtmlSelect(doc, '#w-info .synopsis .content')) ??
            _first(hostHtmlSelect(doc, '#w-info .synopsis')) ??
            _first(hostHtmlSelect(doc, '.synopsis .content'));
    final description =
        descriptionNode == null ? '' : eTrim(hostHtmlText(descriptionNode));
    final genres = <String>[
      for (final node in hostHtmlSelect(
          doc, '#w-info a[href*="/genre/"], .meta a[href*="/genre/"]'))
        eTrim(hostHtmlText(node)),
    ]..removeWhere((genre) => genre.isEmpty);
    final isMovie =
        hostHtmlSelect(doc, '#w-info a[href*="/type/movie"]').isNotEmpty;
    final animeId = _animeId(doc, raw);
    final entries =
        animeId.isEmpty ? <Entry>[] : await _episodeEntries(animeId, url);
    return TitleDetails(
      description: description,
      posterUrl: poster.isNotEmpty ? poster : title.posterUrl,
      type: isMovie || entries.length <= 1 ? 'Movie' : 'TV',
      tags: genres.toSet().toList(),
      entries: entries,
    );
  }

  /// Sub and dub entries from the episode-list XHR, each carrying the server
  /// ids it needs to resolve its links.
  Future<List<Entry>> _episodeEntries(
      String animeId, String watchUrl) async {
    final raw = await hostFetch('$_base/ajax/episode/list/$animeId',
        headers: _ajaxHeaders(watchUrl), referer: watchUrl);
    final html = eTrim(_jsonOf(raw)['result']);
    if (html.isEmpty) return const <Entry>[];
    final doc = hostHtmlParse(html);
    final entries = <Entry>[];
    for (final node in hostHtmlSelect(doc, 'a[data-ids]')) {
      final ids = hostHtmlAttr(node, 'data-ids').trim();
      if (ids.isEmpty) continue;
      final number = hostHtmlAttr(node, 'data-num').trim();
      final label = number.isEmpty ? 'Episode' : 'Ep $number';
      if (hostHtmlAttr(node, 'data-sub').trim() == '1') {
        entries.add(Entry(
          name: '$label · Sub',
          data: _entryData(watchUrl, ids, 'sub', number),
        ));
      }
      if (hostHtmlAttr(node, 'data-dub').trim() == '1') {
        entries.add(Entry(
          name: '$label · Dub',
          data: _entryData(watchUrl, ids, 'dub', number),
        ));
      }
    }
    return entries;
  }

  static String _entryData(
          String watchUrl, String ids, String audio, String number) =>
      hostJsonEncode(<String, String>{
        'url': watchUrl,
        'ids': ids,
        'audio': audio,
        'num': number,
      });

  // ---- links ----

  @override
  Future<StreamLinks?> loadLinks(MediaTitle title, Entry entry) async {
    final info = _jsonOf(entry.data);
    final ids = eTrim(info['ids']);
    if (ids.isEmpty) return null;
    final audio = eTrim(info['audio']);
    final watchUrl = eTrim(info['url']).isEmpty ? title.url : eTrim(info['url']);
    final number = eTrim(info['num']);
    final referer = number.isEmpty ? watchUrl : '$watchUrl/ep-$number';
    final raw = await hostFetch('$_base/ajax/server/list?servers=$ids',
        headers: _ajaxHeaders(referer), referer: referer);
    final html = eTrim(_jsonOf(raw)['result']);
    if (html.isEmpty) return null;
    final candidates = _serverCandidates(html, audio);
    // Try a few servers: embed hosts go down one at a time.
    for (final linkId in candidates.take(4)) {
      try {
        final serverRaw = await hostFetch('$_base/ajax/server?get=$linkId',
            headers: _ajaxHeaders(referer), referer: referer);
        final embed = eTrim(eMap(_jsonOf(serverRaw)['result'])['url']);
        if (embed.isEmpty) continue;
        final stream = await _resolveEmbed(embed, referer);
        if (stream != null) return stream;
      } catch (_) {}
    }
    return null;
  }

  /// The server link ids for [audio] first, then the other audio's.
  List<String> _serverCandidates(String html, String audio) {
    final doc = hostHtmlParse(html);
    final preferred = <String>[];
    final others = <String>[];
    for (final typeNode in hostHtmlSelect(doc, '.type[data-type]')) {
      final kind = hostHtmlAttr(typeNode, 'data-type').trim().toLowerCase();
      for (final node in hostHtmlSelect(typeNode, 'li[data-link-id]')) {
        final linkId = hostHtmlAttr(node, 'data-link-id').trim();
        if (linkId.isEmpty) continue;
        if (kind == audio) {
          preferred.add(linkId);
        } else {
          others.add(linkId);
        }
      }
    }
    return preferred.isNotEmpty ? preferred : others;
  }

  /// Resolves an embed page (MegaPlay, Vidtube, Vidwish) to its HLS stream.
  Future<StreamLinks?> _resolveEmbed(String embed, String referer) async {
    final uri = Uri.tryParse(embed);
    final host = uri?.host ?? '';
    if (host.isEmpty) return null;
    final base = 'https://$host';
    final pageRaw = await hostFetch(embed, headers: <String, String>{
      'User-Agent': _embedUa,
      'Referer': referer,
    });
    final doc = hostHtmlParse(pageRaw);
    var streamId = '';
    final idNode = _first(hostHtmlSelect(doc, '[data-id]'));
    if (idNode != null) streamId = hostHtmlAttr(idNode, 'data-id').trim();
    if (streamId.isEmpty) {
      final match = RegExp(r"data-id=['\x22](\d+)['\x22]").firstMatch(pageRaw);
      streamId = match?.group(1) ?? '';
    }
    if (streamId.isEmpty) return null;
    final apiRaw = await hostFetch(
        '$base/stream/getSourcesNew?id=$streamId&platform=OTHER&st=other',
        headers: <String, String>{
          'User-Agent': _embedUa,
          'Referer': embed,
          'X-Requested-With': 'XMLHttpRequest',
          'Accept': 'application/json, text/javascript, */*; q=0.01',
        });
    final data = _jsonOf(apiRaw);
    if (data.isEmpty) return null;
    var file = '';
    final sources = data['sources'];
    if (sources is Map) {
      file = eTrim(eMap(sources)['file']);
    } else if (sources is List && sources.isNotEmpty) {
      file = eTrim(eMap(sources.first)['file']);
    }
    if (file.isEmpty) {
      final enc = eTrim(data['enc']);
      if (enc.isNotEmpty) file = await _decryptStream(enc);
    }
    if (file.isEmpty) return null;
    final headers = <String, String>{
      'User-Agent': _embedUa,
      'Referer': '$base/',
    };
    final subtitles = <Map<String, dynamic>>[];
    final tracks = data['tracks'];
    if (tracks is List) {
      for (final track in tracks) {
        final map = eMap(track);
        final kind = eTrim(map['kind']);
        if (kind != 'captions' && kind != 'subtitles') continue;
        final subUrl = eTrim(map['file']);
        if (subUrl.isEmpty) continue;
        // The subtitle CDN rejects requests without the embed referer.
        subtitles.add(<String, dynamic>{
          'url': subUrl,
          'label': eTrim(map['label']),
          'headers': headers,
        });
      }
    }
    return StreamLinks(
      videoUrl: file,
      headers: headers,
      sources: <Map<String, dynamic>>[
        <String, dynamic>{'url': file, 'label': host, 'headers': headers},
      ],
      subtitles: subtitles,
    );
  }

  /// The `enc` token is AES-256-CBC (PKCS5) with a key/iv built from two
  /// 16-char seeds. The embed's own seeds are scraped from its JS; these are
  /// the shipped fallbacks and are tried first.
  Future<String> _decryptStream(String enc) async {
    var data = enc.replaceAll('-', '+').replaceAll('_', '/');
    while (data.length % 4 != 0) {
      data += '=';
    }
    const seeds = <List<String>>[
      <String>['i?LMTAx0Q6,:}50U', "W0;27ToaUpl_P%'c"],
    ];
    for (final seed in seeds) {
      try {
        final clear = await hostAesCbcDecrypt(
          data,
          _hexBytes(seed[0], 32),
          _hexBytes(seed[1], 16),
          encoding: 'hex',
        );
        final text = clear.trim();
        if (text.startsWith('http')) return text;
        final file = eTrim(_jsonOf(text)['file']);
        if (file.isNotEmpty) return file;
      } catch (_) {}
    }
    return '';
  }

  /// [seed] as a zero-padded [length]-byte hex string.
  static String _hexBytes(String seed, int length) {
    final out = StringBuffer();
    for (var i = 0; i < length; i++) {
      final code = i < seed.length ? seed.codeUnitAt(i) & 0xff : 0;
      out.write(code.toRadixString(16).padLeft(2, '0'));
    }
    return out.toString();
  }
}
