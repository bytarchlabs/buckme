// CineStream: movies, series and anime from the Stremio metadata catalogs
// (Cinemeta for films/series, Kitsu for anime), ported from the CineStream
// extension of the CSX repo (SaurabhKaperwan/CSX).
//
// The provider is metadata-driven: catalogs and search come from the public
// Cinemeta/Kitsu addon endpoints, details from their meta endpoints, and the
// playback sources are per-entry invokers. The first source ported is
// PrimeSrc (a panel a page behind Cloudflare, read with the host's WebView
// fetch), whose links are handed to the host's native extractors.

import 'eclipsia_framework.dart';
import 'ext_api.dart';
import 'media_models.dart';

class CineStreamProvider extends Provider {
  @override
  String get id => 'cinestream';

  @override
  String get name => 'CineStream';

  @override
  String get description => 'Movies, series and anime from Cinemeta and Kitsu';

  @override
  String get siteUrl => 'https://cinemeta-catalogs.strem.io';

  @override
  String get category => 'Movies';

  static const String _cinemetaCatalogs =
      'https://cinemeta-catalogs.strem.io';
  static const String _cinemeta = 'https://v3-cinemeta.strem.io';
  static const String _kitsu = 'https://anime-kitsu.strem.fun';
  static const String _imageProxy = 'https://wsrv.nl/?url=';
  static const String _primeSrcBase = 'https://primesrc.me';
  static const String _urlPrefix = 'cinestream:';
  static const String _ua =
      'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 '
      '(KHTML, like Gecko) Chrome/149.0.0.0 Safari/537.36';

  static const Map<String, String> _headers = <String, String>{
    'User-Agent': _ua,
    'Accept': 'application/json, text/plain, */*',
  };

  /// The home shelves: (catalog url without the skip, label).
  static const List<List<String>> _shelves = <List<String>>[
    <String>['$_cinemetaCatalogs/top/catalog/movie/top', 'Top Movies'],
    <String>['$_cinemetaCatalogs/top/catalog/series/top', 'Top Series'],
    <String>['$_kitsu/catalog/anime/kitsu-anime-airing', 'Airing Anime'],
    <String>['$_kitsu/catalog/anime/kitsu-anime-trending', 'Top Anime'],
  ];

  static Map<String, dynamic> _jsonOf(String raw) {
    try {
      final data = hostJsonDecode(raw);
      return data is Map ? eMap(data) : <String, dynamic>{};
    } catch (_) {
      return <String, dynamic>{};
    }
  }

  /// Posters go through wsrv.nl like the original's image proxy.
  static String _proxy(String url) =>
      url.trim().isEmpty ? '' : '$_imageProxy${hostUrlEncode(url.trim())}';

  static Map<String, dynamic>? _payloadOf(String url) {
    final index = url.indexOf(_urlPrefix);
    if (index < 0) return null;
    final data = _jsonOf(url.substring(index + _urlPrefix.length));
    return data.isEmpty ? null : data;
  }

  // ---- listings ----

  MediaTitle? _itemOf(Map<String, dynamic> meta) {
    final id = eTrim(meta['id']);
    if (id.isEmpty) return null;
    final type = eTrim(meta['type']);
    final aliases = eList(meta['aliases']);
    var title = aliases.isEmpty ? '' : eTrim(aliases.first);
    if (title.isEmpty) title = eTrim(meta['name']);
    if (title.isEmpty) return null;
    return MediaTitle(
      name: title,
      url: '$_urlPrefix${hostJsonEncode(<String, String>{'id': id, 'type': type})}',
      providerId: this.id,
      providerName: name,
      posterUrl: _proxy(eTrim(meta['poster'])),
      score: eTrim(meta['imdbRating']),
      type: type == 'movie' ? 'Movie' : (type == 'anime' ? 'Anime' : 'TV'),
    );
  }

  Future<List<MediaTitle>> _catalog(String base) async {
    final raw =
        await hostFetch('$base/skip=0.json', headers: _headers);
    final metas = eList(_jsonOf(raw)['metas']);
    final out = <MediaTitle>[];
    for (final meta in metas) {
      final item = _itemOf(eMap(meta));
      if (item != null) out.add(item);
      if (out.length >= 30) break;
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
    for (final shelf in _shelves) {
      try {
        final items = await _catalog(shelf[0]);
        if (items.isNotEmpty) rows.add(MediaRow(title: shelf[1], items: items));
      } catch (_) {}
    }
    return rows;
  }

  @override
  Future<List<MediaTitle>> search(String query) async {
    final encoded = hostUrlEncode(query);
    final endpoints = <String>[
      '$_cinemeta/catalog/movie/top/search=$encoded.json',
      '$_cinemeta/catalog/series/top/search=$encoded.json',
      '$_kitsu/catalog/anime/kitsu-anime-airing/search=$encoded.json',
    ];
    final lists = <List<MediaTitle>>[];
    for (final endpoint in endpoints) {
      try {
        final metas = eList(_jsonOf(await hostFetch(endpoint, headers: _headers))['metas']);
        final items = <MediaTitle>[];
        for (final meta in metas) {
          final item = _itemOf(eMap(meta));
          if (item != null) items.add(item);
        }
        lists.add(items);
      } catch (_) {
        lists.add(<MediaTitle>[]);
      }
    }
    // Round-robin the three lists, like the original.
    final out = <MediaTitle>[];
    final longest = lists.fold<int>(0, (max, list) => list.length > max ? list.length : max);
    for (var i = 0; i < longest; i++) {
      for (final list in lists) {
        if (i < list.length) out.add(list[i]);
      }
    }
    return out;
  }

  // ---- details ----

  @override
  Future<TitleDetails> load(MediaTitle title) async {
    final payload = _payloadOf(title.url);
    if (payload == null) return const TitleDetails(entries: <Entry>[]);
    final id = eTrim(payload['id']);
    final stremioType = eTrim(payload['type']);
    if (id.isEmpty) return const TitleDetails(entries: <Entry>[]);
    final isKitsu = id.contains('kitsu') || id.contains('mal');
    final metaBase = isKitsu ? _kitsu : _cinemeta;
    final metaId = id.replaceAll(':', '%3A');
    final raw = await hostFetch('$metaBase/meta/$stremioType/$metaId.json',
        headers: _headers);
    final meta = eMap(_jsonOf(raw)['meta']);
    if (meta.isEmpty) {
      throw Exception('CineStream: no metadata for $id');
    }
    final aliases = eList(meta['aliases']);
    var displayTitle = aliases.isEmpty ? '' : eTrim(aliases.first);
    if (displayTitle.isEmpty) displayTitle = eTrim(meta['name']);
    final year = eTrim(meta['year']);
    final release = eTrim(meta['releaseInfo']);
    final genres = <String>[
      for (final genre in eList(meta['genres'])) eTrim(genre),
      for (final genre in eList(meta['genre'])) eTrim(genre),
    ]..removeWhere((genre) => genre.isEmpty);
    final imdbId = id.startsWith('tt') ? id : eTrim(meta['imdb_id']);
    final tmdbId = eTrim(meta['moviedb_id']);
    final videos = eList(meta['videos']);
    final entries = <Entry>[];
    if (videos.isEmpty || stremioType == 'movie') {
      entries.add(Entry(
        name: 'Watch',
        data: hostJsonEncode(<String, dynamic>{
          'title': displayTitle,
          'imdbId': imdbId,
          'tmdbId': tmdbId,
          'year': year.isNotEmpty ? year : release,
          'isAnime': isKitsu || stremioType == 'anime',
        }),
      ));
    } else {
      for (final video in videos) {
        final map = eMap(video);
        final season = eInt(map['season']);
        if (season == 0) continue;
        final episode = eInt(map['episode']);
        var episodeTitle = eTrim(map['name']);
        if (episodeTitle.isEmpty) episodeTitle = eTrim(map['title']);
        entries.add(Entry(
          name: 'S${season}E$episode${episodeTitle.isEmpty ? '' : ' Â· $episodeTitle'}',
          subtitle: eTrim(map['overview']).isEmpty
              ? ''
              : eTrim(map['overview']).substring(
                  0,
                  eTrim(map['overview']).length > 90
                      ? 90
                      : eTrim(map['overview']).length),
          data: hostJsonEncode(<String, dynamic>{
            'title': displayTitle,
            'imdbId': eTrim(map['imdb_id']).isEmpty ? imdbId : eTrim(map['imdb_id']),
            'tmdbId': tmdbId,
            'year': year.isNotEmpty ? year : release,
            'season': season,
            'episode': episode,
            'isAnime': isKitsu || stremioType == 'anime',
          }),
        ));
      }
    }
    return TitleDetails(
      description: eTrim(meta['description']),
      posterUrl: _proxy(eTrim(meta['poster'])),
      type: stremioType == 'movie' ? 'Movie' : 'TV',
      year: year,
      score: eTrim(meta['imdbRating']),
      tags: genres,
      entries: entries,
    );
  }

  // ---- links ----

  @override
  Future<StreamLinks?> loadLinks(MediaTitle title, Entry entry) async {
    final info = _jsonOf(entry.data);
    final sources = <Map<String, dynamic>>[];
    final subtitles = <Map<String, dynamic>>[];
    final seen = <String>{};
    void collect(List<Map<String, dynamic>> links,
        List<Map<String, dynamic>> subs) {
      for (final link in links) {
        if (seen.add(eTrim(link['url']))) sources.add(link);
      }
      subtitles.addAll(subs);
    }

    try {
      final prime = await _primeSrc(info);
      if (prime != null) collect(prime.sources, prime.subtitles);
    } catch (e) {
      hostLog('CineStream PrimeSrc: $e');
    }
    try {
      collect(await _tokyoInsider(info), const <Map<String, dynamic>>[]);
    } catch (e) {
      hostLog('CineStream TokyoInsider: $e');
    }
    if (sources.isEmpty) return null;
    return StreamLinks(
      videoUrl: eTrim(sources.first['url']),
      headers: sources.first['headers'],
      sources: sources,
      subtitles: subtitles,
    );
  }

  /// TokyoInsider: the anime page per title (Cloudflare, read with the
  /// WebView), then the episode page's direct download links.
  Future<List<Map<String, dynamic>>> _tokyoInsider(
      Map<String, dynamic> info) async {
    final out = <Map<String, dynamic>>[];
    final title = eTrim(info['title']);
    if (title.isEmpty) return out;
    final episode = info['episode'];
    final tvType = episode == null ? '_(Movie)' : '_(TV)';
    final firstChar = title[0].toUpperCase();
    final name = title.replaceAll(' ', '_');
    final pageUrl =
        'https://www.tokyoinsider.com/anime/$firstChar/$name$tvType';
    final page = await hostWebFetch(pageUrl,
        referer: 'https://www.tokyoinsider.com/');
    final body = eTrim(page?['body']);
    if (body.isEmpty) return out;
    final doc = hostHtmlParse(body);
    final links = hostHtmlSelect(doc, 'a.download-link');
    var episodeHref = '';
    for (final link in links) {
      final text = hostHtmlText(link).toLowerCase();
      if (episode == null || text.contains('episode $episode ')) {
        episodeHref = hostHtmlAttr(link, 'href').trim();
        break;
      }
    }
    if (episodeHref.isEmpty && links.isNotEmpty) {
      episodeHref = hostHtmlAttr(links.first, 'href').trim();
    }
    if (episodeHref.isEmpty) return out;
    final episodePage = await hostWebFetch(
        'https://www.tokyoinsider.com$episodeHref',
        referer: pageUrl);
    final episodeBody = eTrim(episodePage?['body']);
    if (episodeBody.isEmpty) return out;
    final episodeDoc = hostHtmlParse(episodeBody);
    for (final node in hostHtmlSelect(episodeDoc, 'div.c_h2 > div > a')) {
      final url = hostHtmlAttr(node, 'href').trim();
      if (url.isEmpty) continue;
      out.add(<String, dynamic>{
        'url': url,
        'label': eTrim(hostHtmlText(node)),
        'headers': <String, String>{'User-Agent': _ua},
      });
    }
    return out;
  }

  Map<String, String> _stringMap(Object? raw) => <String, String>{
        for (final entry in eMap(raw).entries)
          entry.key.toString(): entry.value.toString(),
      };

  /// PrimeSrc: server keys from its API, each server's link behind a
  /// Cloudflare challenge (WebView fetch), then the host extractors.
  Future<StreamLinks?> _primeSrc(Map<String, dynamic> info) async {
    final imdbId = eTrim(info['imdbId']);
    if (imdbId.isEmpty) return null;
    final season = info['season'];
    final episode = info['episode'];
    final url = season == null
        ? '$_primeSrcBase/api/v1/s?imdb=$imdbId&type=movie'
        : '$_primeSrcBase/api/v1/s?imdb=$imdbId&season=$season&episode=$episode&type=tv';
    final raw = await hostFetch(url,
        headers: _headers, referer: '$_primeSrcBase/');
    final servers = eList(_jsonOf(raw)['servers']);
    final sources = <Map<String, dynamic>>[];
    final subtitles = <Map<String, dynamic>>[];
    var tried = 0;
    for (final server in servers) {
      if (tried >= 4) break;
      tried++;
      final key = eTrim(eMap(server)['key']);
      if (key.isEmpty) continue;
      try {
        final page = await hostWebFetch('$_primeSrcBase/api/v1/l?key=$key',
            referer: '$_primeSrcBase/');
        final link = eTrim(_jsonOf(eTrim(page?['body']))['link']);
        if (link.isEmpty) continue;
        final media = await hostExtractMedia(link);
        for (final rawLink in eList(media['links'])) {
          final map = eMap(rawLink);
          final linkUrl = eTrim(map['url']);
          if (linkUrl.isEmpty) continue;
          sources.add(<String, dynamic>{
            'url': linkUrl,
            'label': eTrim(map['name']),
            'quality': eInt(map['quality']),
            'headers': _stringMap(map['headers']),
          });
        }
        for (final rawSub in eList(media['subtitles'])) {
          final map = eMap(rawSub);
          final subUrl = eTrim(map['url']);
          if (subUrl.isEmpty) continue;
          subtitles.add(<String, dynamic>{
            'url': subUrl,
            'label': eTrim(map['label']),
          });
        }
        if (sources.isNotEmpty) break;
      } catch (_) {}
    }
    if (sources.isEmpty) return null;
    return StreamLinks(
      videoUrl: eTrim(sources.first['url']),
      headers: sources.first['headers'],
      sources: sources,
      subtitles: subtitles,
    );
  }
}
