// DramaFren: short drama series from v2.dramafren.org.
//
// A WordPress site with the "moviestream-dramabox" plugin. The catalog is
// /?msdb_catalog=1 (the `s` parameter searches it), a book page is
// /?msdb_book=<id>&msdb_lang=en, and the episodes and their sources come from
// wp-admin/admin-ajax.php actions `msdb_playlist` and `msdb_video`, which
// return direct mp4 urls per quality.

import 'eclipsia_framework.dart';
import 'ext_api.dart';
import 'media_models.dart';

class DramaFrenProvider extends Provider {
  @override
  String get id => 'dramafren';

  @override
  String get name => 'DramaFren';

  @override
  String get description => 'Short drama series from DramaFren';

  @override
  String get siteUrl => 'https://v2.dramafren.org';

  @override
  String get category => 'Short Dramas';

  static const String _base = 'https://v2.dramafren.org';
  static const String _ajax = '$_base/wp-admin/admin-ajax.php';
  static const String _lang = 'en';
  static const String _ua =
      'Mozilla/5.0 (Linux; Android 14; Pixel 8) AppleWebKit/537.36 '
      '(KHTML, like Gecko) Chrome/131.0.0.0 Mobile Safari/537.36';
  static const String _urlPrefix = 'dramafren:';

  static const Map<String, String> _headers = <String, String>{
    'User-Agent': _ua,
    'Accept': 'text/html,application/xhtml+xml,application/xml;q=0.9,*/*;q=0.8',
  };

  static Map<String, String> _ajaxHeaders(String referer) => <String, String>{
        'User-Agent': _ua,
        'Referer': referer,
        'Origin': _base,
        'X-Requested-With': 'XMLHttpRequest',
      };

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

  static Map<String, dynamic>? _payloadOf(String url) {
    final index = url.indexOf(_urlPrefix);
    if (index < 0) return null;
    final data = _jsonOf(url.substring(index + _urlPrefix.length));
    return data.isEmpty ? null : data;
  }

  static String _bookOf(String url) =>
      RegExp(r'msdb_book=(\d+)').firstMatch(url)?.group(1) ?? '';

  // ---- listings ----

  List<MediaTitle> _cards(String html) {
    final doc = hostHtmlParse(html);
    final out = <MediaTitle>[];
    final seen = <String>{};
    for (final node in hostHtmlSelect(doc, 'article.msdb-card')) {
      final anchor = _first(hostHtmlSelect(node, 'a[href]'));
      final href = anchor == null ? '' : hostHtmlAttr(anchor, 'href').trim();
      if (href.isEmpty || !seen.add(href)) continue;
      final img = _first(hostHtmlSelect(node, 'img'));
      final h2 = _first(hostHtmlSelect(node, 'h2'));
      var name = h2 == null ? '' : eTrim(hostHtmlText(h2));
      if (name.isEmpty && img != null) name = hostHtmlAttr(img, 'alt').trim();
      if (name.isEmpty) continue;
      out.add(MediaTitle(
        name: name,
        url: href,
        providerId: id,
        providerName: this.name,
        posterUrl: img == null ? '' : hostHtmlAttr(img, 'src').trim(),
        type: 'TV',
      ));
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
    for (var page = 1; page <= 2; page++) {
      try {
        final raw = await hostFetch('$_base/?msdb_catalog=1&msdb_page=$page',
            headers: _headers);
        final items = _cards(raw);
        if (items.isEmpty) break;
        rows.add(MediaRow(
            title: page == 1 ? 'Catalog' : 'Catalog $page', items: items));
      } catch (_) {}
    }
    return rows;
  }

  @override
  Future<List<MediaTitle>> search(String query) async {
    final raw = await hostFetch(
        '$_base/?msdb_catalog=1&s=${hostUrlEncode(query)}',
        headers: _headers);
    return _cards(raw);
  }

  // ---- details ----

  @override
  Future<TitleDetails> load(MediaTitle title) async {
    final book = _bookOf(title.url);
    final raw = await hostFetch(title.url, headers: _headers);
    final doc = hostHtmlParse(raw);
    final posterNode =
        _first(hostHtmlSelect(doc, '.msdb-detail-poster img')) ??
            _first(hostHtmlSelect(doc, 'img'));
    final descNode = _first(hostHtmlSelect(doc, 'meta[name="description"]'));
    final episodes = book.isEmpty
        ? const <Map<String, dynamic>>[]
        : await _playlist(book, title.url);
    return TitleDetails(
      description: descNode == null
          ? ''
          : eTrim(hostHtmlAttr(descNode, 'content')),
      posterUrl: posterNode == null
          ? title.posterUrl
          : hostHtmlAttr(posterNode, 'src').trim(),
      type: 'TV',
      entries: <Entry>[
        for (final episode in episodes)
          Entry(
            name: eTrim(episode['name']).isEmpty
                ? 'Episode'
                : eTrim(episode['name']),
            data: '$_urlPrefix${hostJsonEncode(<String, dynamic>{
              'book': book,
              'chapter': eTrim(episode['id']),
              'lang': _lang,
            })}',
          ),
      ],
    );
  }

  /// The episode list of a book (`msdb_playlist`).
  Future<List<Map<String, dynamic>>> _playlist(
      String book, String referer) async {
    try {
      final response = await hostPostForm(
          _ajax,
          <String, String>{
            'action': 'msdb_playlist',
            'book': book,
            'chapter': '',
            'lang': _lang,
          },
          headers: _ajaxHeaders(referer));
      final data = eMap(_jsonOf(eHttpBody(response))['data']);
      final out = <Map<String, dynamic>>[];
      for (final episode in eList(data['episodes'])) {
        final map = eMap(episode);
        if (eTrim(map['id']).isEmpty) continue;
        out.add(map);
      }
      return out;
    } catch (_) {
      return const <Map<String, dynamic>>[];
    }
  }

  // ---- links ----

  @override
  Future<StreamLinks?> loadLinks(MediaTitle title, Entry entry) async {
    final info = _payloadOf(entry.data);
    if (info == null) return null;
    final book = eTrim(info['book']);
    final chapter = eTrim(info['chapter']);
    final lang = eTrim(info['lang']).isEmpty ? _lang : eTrim(info['lang']);
    if (book.isEmpty || chapter.isEmpty) return null;
    final referer = '$_base/?msdb_book=$book&msdb_lang=$lang';
    final response = await hostPostForm(
        _ajax,
        <String, String>{
          'action': 'msdb_video',
          'book': book,
          'chapter': chapter,
          'lang': lang,
        },
        headers: _ajaxHeaders(referer));
    final sourcesMap = eMap(eMap(_jsonOf(eHttpBody(response))['data'])['sources']);
    final headers = <String, String>{
      'User-Agent': _ua,
      'Referer': '$_base/',
    };
    final entries = <MapEntry<int, String>>[];
    for (final source in sourcesMap.entries) {
      final url = eTrim(source.value);
      if (url.isEmpty) continue;
      final quality = int.tryParse(source.key.toString()) ?? 0;
      entries.add(MapEntry<int, String>(quality, url));
    }
    entries.sort((a, b) => b.key.compareTo(a.key));
    if (entries.isEmpty) return null;
    return StreamLinks(
      videoUrl: entries.first.value,
      headers: headers,
      sources: <Map<String, dynamic>>[
        for (final entry in entries)
          <String, dynamic>{
            'url': entry.value,
            'label': entry.key > 0 ? '${entry.key}p' : 'Auto',
            'quality': entry.key,
            'headers': headers,
          },
      ],
    );
  }
}
