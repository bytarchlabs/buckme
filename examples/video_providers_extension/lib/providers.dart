// Five public video providers as BuckMe providers:
// Dailymotion, Internet Archive, Invidious, Twitch and YouTube.
//
// The provider lifecycle:
//   homeItems()      -> the provider's home rail
//   search(query)    -> a list of titles
//   load(title)      -> the title's playable entries
//   loadLinks(entry) -> the playable stream
// Every provider uses the host's network/HTML/JSON helpers; nothing in this
// file touches the network or a file directly.

import 'anikoto_provider.dart';
import 'cinestream_provider.dart';
import 'dramafren_provider.dart';
import 'eclipsia_anime_catalogs.dart';
import 'eclipsia_framework.dart';
import 'eclipsia_soryn.dart';
import 'eclipsia_sources.dart';
import 'ext_api.dart';
import 'hotplot_provider.dart';
import 'narto_provider.dart';
import 'onshort_provider.dart';
import 'ppv_provider.dart';
import 'tvgarden_provider.dart';
import 'watchdrama_provider.dart';
import 'livesports_provider.dart';
import 'media_models.dart';

/// The message of an error, without Dart's "Exception: " prefix.
String shortError(Object e) => e.toString().replaceFirst('Exception: ', '');

// ---- shared helpers ----

String _s(Object? value) => value == null ? '' : value.toString();

Map<String, dynamic> _mapOf(Object? raw) {
  final out = <String, dynamic>{};
  if (raw is Map) {
    for (final e in raw.entries) out[_s(e.key)] = e.value;
  }
  return out;
}

String _cleanText(Object? raw) {
  if (raw == null) return '';
  if (raw is List) {
    final parts = <String>[];
    for (final e in raw) {
      final t = _cleanText(e);
      if (t.isNotEmpty) parts.add(t);
    }
    return parts.join('\n');
  }
  final noTags = raw.toString().replaceAll(RegExp(r'<[^>]*>'), ' ');
  return noTags.replaceAll(RegExp(r'\s+'), ' ').trim();
}

List<String> _asList(Object? raw) {
  final out = <String>[];
  if (raw == null) return out;
  if (raw is List) {
    for (final e in raw) {
      final t = _s(e).trim();
      if (t.isNotEmpty) out.add(t);
    }
    return out;
  }
  final text = _s(raw).trim();
  if (text.isNotEmpty) out.add(text);
  return out;
}

String _scoreText(Object? raw) {
  final v = double.tryParse(_s(raw));
  if (v == null || v <= 0) return '';
  return v.toStringAsFixed(1);
}

String _sizeText(Object? raw) {
  final bytes = double.tryParse(_s(raw));
  if (bytes == null || bytes <= 0) return '';
  return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
}

int _qualityOf(String label) {
  final q = hostQualityFromName(label);
  return q == null ? 0 : q;
}

String _afterLast(String value, String mark) {
  final i = value.lastIndexOf(mark);
  if (i < 0) return value;
  return value.substring(i + mark.length).trim();
}

String _yearOf(String date) {
  if (date.length < 4) return '';
  if (date.length == 4) {
    final y = int.tryParse(date);
    if (y != null) return '$y';
  }
  final range = RegExp(r'\b(\d{4})-(\d{4})\b').firstMatch(date);
  if (range != null) return range.group(1) ?? '';
  final single = RegExp(r'\b(\d{4})\b').firstMatch(date);
  return single == null ? '' : (single.group(1) ?? '');
}

String _firstGroup(String text, String pattern) {
  final m = RegExp(pattern, dotAll: true, caseSensitive: false).firstMatch(text);
  return m == null ? '' : (m.group(1) ?? '');
}

String _metaContent(String html, String property) {
  final a = _firstGroup(
      html,
      '<meta[^>]*property="' +
          property +
          '"[^>]*content="([^"]*)"');
  if (a.isNotEmpty) return a;
  return _firstGroup(
      html,
      '<meta[^>]*content="([^"]*)"[^>]*property="' +
          property +
          '"[^>]*');
}

String _firstText(String doc, String selector) {
  final nodes = hostHtmlSelect(doc, selector);
  if (nodes.isEmpty) return '';
  return hostHtmlText(nodes.first);
}

String _nestedAttr(
    String doc, String parentSelector, String childSelector, String attr) {
  final parents = hostHtmlSelect(doc, parentSelector);
  if (parents.isEmpty) return '';
  final kids = hostHtmlSelect(parents.first, childSelector);
  if (kids.isEmpty) return '';
  return hostHtmlAttr(kids.first, attr);
}

/// Picks the playable URL from an Invidious video API response.
String _pickInvidiousStream(Object? decoded, String base) {
  final map = _mapOf(decoded);
  final hls = _s(map['hlsUrl']);
  if (hls.isNotEmpty) return hostFixUrl(hls, base);
  final streams = map['formatStreams'];
  if (streams is List) {
    var bestUrl = '';
    var bestQuality = -1;
    for (final item in streams) {
      if (item is! Map) continue;
      final rawUrl = _s(item['url']);
      if (rawUrl.isEmpty) continue;
      final quality = _qualityOf(_s(item['resolution']));
      if (bestUrl.isEmpty || quality > bestQuality) {
        bestUrl = hostFixUrl(rawUrl, base);
        bestQuality = quality;
      }
    }
    if (bestUrl.isNotEmpty) return bestUrl;
  }
  return '';
}

// ---- Dailymotion ----

class DailymotionProvider extends Provider {
  @override
  String get id => 'dailymotion';
  @override
  String get name => 'Dailymotion';
  @override
  String get description => 'Watch videos from Dailymotion';
  @override
  String get siteUrl => 'https://www.dailymotion.com';

  static const String _api = 'https://api.dailymotion.com';

  @override
  Future<List<MediaTitle>> homeItems() => _videos('');

  /// One row per Dailymotion channel, so the home is more than one rail.
  @override
  Future<List<MediaRow>> homeRows() async {
    final rows = <MediaRow>[];
    const shelves = <List<String>>[
      <String>['Trending', ''],
      <String>['Music', 'music'],
      <String>['Movies', 'movies'],
      <String>['TV Shows', 'tv'],
      <String>['Sports', 'sport'],
      <String>['Gaming', 'videogames'],
    ];
    for (final shelf in shelves) {
      final channel = shelf[1];
      final items =
          await _videos(channel.isEmpty ? '' : '&channel=$channel');
      if (items.isNotEmpty) rows.add(MediaRow(title: shelf[0], items: items));
    }
    if (rows.isEmpty) return <MediaRow>[MediaRow(title: name, items: await homeItems())];
    return rows;
  }

  @override
  Future<List<MediaTitle>> search(String query) =>
      _videos('&search=${hostUrlEncode(query)}');

  Future<List<MediaTitle>> _videos(String extra) async {
    final raw = await hostFetch(
        '$_api/videos?fields=id,title,thumbnail_360_url&limit=26&page=1$extra');
    final decoded = hostJsonDecode(raw);
    final decodedMap = _mapOf(decoded);
    final list = decodedMap['list'];
    final out = <MediaTitle>[];
    if (list is! List) return out;
    for (final item in list) {
      if (item is! Map) continue;
      final videoId = _s(item['id']);
      if (videoId.isEmpty) continue;
      final title = _s(item['title']);
      out.add(MediaTitle(
        name: title.isEmpty ? videoId : title,
        url: 'https://www.dailymotion.com/video/$videoId',
        providerId: id,
        providerName: name,
        posterUrl: _s(item['thumbnail_360_url']),
        type: 'Movie',
      ));
    }
    return out;
  }

  @override
  Future<TitleDetails> load(MediaTitle title) async {
    final match = RegExp(r'dailymotion\.com/video/([a-zA-Z0-9]+)')
        .firstMatch(title.url);
    final videoId =
        match == null ? _afterLast(title.url, '/') : (match.group(1) ?? '');
    final raw = await hostFetch(
        '$_api/video/$videoId?fields=id,title,description,thumbnail_720_url');
    final map = _mapOf(hostJsonDecode(raw));
    final loadedId = _s(map['id']).isEmpty ? videoId : _s(map['id']);
    final poster = _s(map['thumbnail_720_url']);
    return TitleDetails(
      description: _cleanText(map['description']),
      posterUrl: poster.isEmpty ? title.posterUrl : poster,
      type: 'Movie',
      entries: [Entry(name: 'Play', subtitle: 'Dailymotion', data: loadedId)],
    );
  }

  @override
  Future<StreamLinks?> loadLinks(MediaTitle title, Entry entry) async {
    var videoId = entry.data;
    if (videoId.isEmpty) {
      final match =
          RegExp(r'dailymotion\.com/video/([a-zA-Z0-9]+)').firstMatch(title.url);
      videoId = match == null ? '' : (match.group(1) ?? '');
    }
    if (videoId.isEmpty) return null;
    final raw = await hostFetch(
        'https://www.dailymotion.com/player/metadata/video/$videoId',
        referer: 'https://www.dailymotion.com/embed/video/$videoId');
    final meta = _mapOf(hostJsonDecode(raw));
    var videoUrl = '';
    final qualities = _mapOf(meta['qualities']);
    final auto = qualities['auto'];
    if (auto is List) {
      for (final item in auto) {
        if (item is! Map) continue;
        final url = _s(item['url']);
        if (url.isEmpty) continue;
        if (url.contains('.m3u8')) {
          videoUrl = url;
          break;
        }
        if (videoUrl.isEmpty && url.startsWith('http')) videoUrl = url;
      }
    }
    if (videoUrl.isEmpty) return null;
    String? subtitleUrl;
    final subtitles = _mapOf(meta['subtitles']);
    if (subtitles['enable'] == true) {
      final data = _mapOf(subtitles['data']);
      for (final pair in data.entries) {
        final sub = _mapOf(pair.value);
        final urls = sub['urls'];
        if (urls is List && urls.isNotEmpty) {
          final first = _s(urls.first);
          if (first.isNotEmpty) {
            subtitleUrl = first;
            break;
          }
        }
      }
    }
    return StreamLinks(videoUrl: videoUrl, subtitleUrl: subtitleUrl);
  }
}

// ---- Internet Archive ----

class InternetArchiveProvider extends Provider {
  @override
  String get id => 'archive_org';
  @override
  String get name => 'Internet Archive';
  @override
  String get description => 'Watch content from the Internet Archive';
  @override
  String get siteUrl => 'https://archive.org';

  static const String _base = 'https://archive.org';

  @override
  Future<List<MediaTitle>> homeItems() async {
    final raw = await hostFetch('$_base/advancedsearch.php'
        '?q=mediatype%3A(movies)'
        '&fl%5B%5D=identifier&fl%5B%5D=title&fl%5B%5D=mediatype'
        '&fl%5B%5D=avg_rating&rows=26&page=1&output=json');
    return _titles(raw);
  }

  /// One row per Internet Archive collection.
  @override
  Future<List<MediaRow>> homeRows() async {
    final rows = <MediaRow>[];
    const shelves = <List<String>>[
      <String>['Movies', 'mediatype:(movies)'],
      <String>['TV Classics', 'mediatype:(movies) AND collection:(classic_tv)'],
      <String>['Feature Films', 'mediatype:(movies) AND collection:(feature_films)'],
      <String>['Old Time Radio', 'mediatype:(audio) AND collection:(oldtimeradio)'],
      <String>['Music', 'mediatype:(audio)'],
    ];
    for (final shelf in shelves) {
      try {
        final query = hostUrlEncode(shelf[1]);
        final raw = await hostFetch('$_base/advancedsearch.php'
            '?q=$query'
            '&fl%5B%5D=identifier&fl%5B%5D=title&fl%5B%5D=mediatype'
            '&fl%5B%5D=avg_rating&rows=20&page=1&output=json');
        final items = _titles(raw);
        if (items.isNotEmpty) rows.add(MediaRow(title: shelf[0], items: items));
      } catch (_) {}
    }
    if (rows.isEmpty) return <MediaRow>[MediaRow(title: name, items: await homeItems())];
    return rows;
  }

  @override
  Future<List<MediaTitle>> search(String query) async {
    final q = hostUrlEncode('$query mediatype:(movies OR audio)');
    final raw = await hostFetch('$_base/advancedsearch.php'
        '?q=$q'
        '&fl%5B%5D=identifier&fl%5B%5D=title&fl%5B%5D=mediatype'
        '&fl%5B%5D=avg_rating&rows=26&page=1&output=json');
    return _titles(raw);
  }

  List<MediaTitle> _titles(String raw) {
    final decoded = _mapOf(hostJsonDecode(raw));
    final response = _mapOf(decoded['response']);
    final docs = response['docs'];
    final out = <MediaTitle>[];
    if (docs is! List) return out;
    for (final doc in docs) {
      if (doc is! Map) continue;
      final identifier = _s(doc['identifier']);
      if (identifier.isEmpty) continue;
      final entryTitle = _s(doc['title']);
      final isAudio = _s(doc['mediatype']) == 'audio';
      out.add(MediaTitle(
        name: entryTitle.isEmpty ? identifier : entryTitle,
        url: '$_base/details/$identifier',
        providerId: id,
        providerName: name,
        posterUrl: '$_base/services/img/$identifier',
        score: _scoreText(doc['avg_rating']),
        type: isAudio ? 'Music' : 'Movie',
      ));
    }
    return out;
  }

  @override
  Future<TitleDetails> load(MediaTitle title) async {
    final identifier = _afterLast(title.url, '/');
    final raw = await hostFetch('$_base/metadata/$identifier');
    final root = _mapOf(hostJsonDecode(raw));
    final meta = _mapOf(root['metadata']);
    final files = root['files'];
    final isAudio = _s(meta['mediatype']) == 'audio';
    final server = _s(root['server']);
    final dir = _s(root['dir']);
    final directBase = server.isEmpty
        ? '$_base/download/$identifier'
        : 'https://$server$dir';
    final entries = <Entry>[];
    final uniqueNames = <String>[];
    if (files is List) {
      for (final file in files) {
        if (file is! Map) continue;
        final fileName = _s(file['name']);
        if (fileName.isEmpty) continue;
        final format = _s(file['format']);
        final original = _s(file['original']).isEmpty ? fileName : _s(file['original']);
        final seconds = _secondsOf(_s(file['length']));
        if (isAudio) {
          if (!_isAudioFormat(format)) continue;
        } else {
          if (!_isVideoFormat(format)) continue;
          if (seconds > 0 && seconds < 10) continue;
        }
        final clean = _cleanFileName(original);
        final unique = clean.replaceAll('512kb', '').trim();
        if (!uniqueNames.contains(unique)) uniqueNames.add(unique);
        final height = int.tryParse(_s(file['height'])) ?? 0;
        final parts = <String>[];
        if (format.isNotEmpty) parts.add(format);
        if (height > 0) parts.add(hostQualityLabel(height));
        final size = _sizeText(file['size']);
        if (size.isNotEmpty) parts.add(size);
        final listed = _s(file['title']);
        entries.add(Entry(
          name: listed.isEmpty ? clean : listed,
          subtitle: parts.join(' · '),
          data: _fileUrl(directBase, fileName),
        ));
      }
    }
    if (entries.isEmpty) {
      entries.add(Entry(
        name: 'Play',
        subtitle: 'Open archive page',
        url: '$_base/details/$identifier',
      ));
    }
    var type = isAudio ? 'Music' : 'Movie';
    if (!isAudio && uniqueNames.length > 1) type = 'TV';
    return TitleDetails(
      description: _cleanText(meta['description']),
      posterUrl: '$_base/services/img/$identifier',
      type: type,
      year: _yearOf(_s(meta['date'])),
      score: _scoreText(meta['avg_rating']),
      tags: _asList(meta['subject']),
      cast: _asList(meta['creator']),
      entries: entries,
    );
  }

  @override
  Future<StreamLinks?> loadLinks(MediaTitle title, Entry entry) async {
    if (entry.data.isEmpty) return null;
    return StreamLinks(videoUrl: entry.data);
  }

  static bool _isVideoFormat(String format) {
    final lower = format.toLowerCase();
    return lower.contains('mpeg') ||
        lower.startsWith('h.264') ||
        lower.startsWith('matroska') ||
        lower.startsWith('divx') ||
        lower.startsWith('ogg video');
  }

  static bool _isAudioFormat(String format) {
    final lower = format.toLowerCase();
    return lower.contains('mp3') ||
        lower.contains('ogg vorbis') ||
        lower.contains('flac') ||
        lower.contains('wav') ||
        lower.contains('aac');
  }

  static double _secondsOf(String length) {
    final numeric = double.tryParse(length);
    if (numeric != null) return numeric;
    if (!length.contains(':')) return 0;
    final parts = length.split(':');
    if (parts.length == 2) {
      final m = double.tryParse(parts[0]) ?? 0;
      final s = double.tryParse(parts[1]) ?? 0;
      return m * 60 + s;
    }
    if (parts.length == 3) {
      final h = double.tryParse(parts[0]) ?? 0;
      final m = double.tryParse(parts[1]) ?? 0;
      final s = double.tryParse(parts[2]) ?? 0;
      return h * 3600 + m * 60 + s;
    }
    return 0;
  }

  static String _cleanFileName(String name) {
    var base = name;
    final slash = base.lastIndexOf('/');
    if (slash >= 0) base = base.substring(slash + 1);
    final dot = base.lastIndexOf('.');
    if (dot > 0) base = base.substring(0, dot);
    return base.replaceAll('_', ' ').trim();
  }

  static String _fileUrl(String base, String name) {
    final parts = name.split('/');
    final encoded = <String>[];
    for (final part in parts) encoded.add(hostUrlEncode(part));
    final prefix = base.endsWith('/') ? base : '$base/';
    return prefix + encoded.join('/');
  }
}

// ---- Invidious ----

class InvidiousProvider extends Provider {
  @override
  String get id => 'invidious';
  @override
  String get name => 'Invidious';
  @override
  String get description => 'Watch videos from a public Invidious instance';
  @override
  String get siteUrl => _base;

  static const String _base = 'https://inv.nadeko.net';

  @override
  Future<List<MediaTitle>> homeItems() async {
    final out = <MediaTitle>[];
    for (final path in const <String>[
      '/api/v1/popular?fields=videoId,title',
      '/api/v1/trending?fields=videoId,title',
    ]) {
      out.addAll(await _list(path));
    }
    return out;
  }

  /// One row per Invidious feed.
  @override
  Future<List<MediaRow>> homeRows() async {
    final rows = <MediaRow>[];
    const shelves = <List<String>>[
      <String>['Popular', '/api/v1/popular?fields=videoId,title'],
      <String>['Trending', '/api/v1/trending?fields=videoId,title'],
      <String>['Music', '/api/v1/trending?type=Music&fields=videoId,title'],
      <String>['Gaming', '/api/v1/trending?type=Gaming&fields=videoId,title'],
    ];
    for (final shelf in shelves) {
      final items = await _list(shelf[1]);
      if (items.isNotEmpty) rows.add(MediaRow(title: shelf[0], items: items));
    }
    if (rows.isEmpty) return <MediaRow>[MediaRow(title: name, items: await homeItems())];
    return rows;
  }

  Future<List<MediaTitle>> _list(String path) async {
    final out = <MediaTitle>[];
    try {
      final raw = await hostFetch('$_base$path');
      final decoded = hostJsonDecode(raw);
      if (decoded is! List) return out;
      for (final item in decoded) {
        if (item is! Map) continue;
        final title = _fromItem(item);
        if (title != null) out.add(title);
      }
    } catch (_) {}
    return out;
  }

  @override
  Future<List<MediaTitle>> search(String query) async {
    final raw = await hostFetch(
        '$_base/api/v1/search?q=${hostUrlEncode(query)}&page=1&type=video&fields=videoId,title');
    final decoded = hostJsonDecode(raw);
    final out = <MediaTitle>[];
    if (decoded is! List) return out;
    for (final item in decoded) {
      if (item is! Map) continue;
      final title = _fromItem(item);
      if (title != null) out.add(title);
    }
    return out;
  }

  MediaTitle? _fromItem(Map item) {
    final videoId = _s(item['videoId']);
    if (videoId.isEmpty) return null;
    final title = _s(item['title']);
    return MediaTitle(
      name: title.isEmpty ? videoId : title,
      url: '$_base/watch?v=$videoId',
      providerId: id,
      providerName: name,
      posterUrl: '$_base/vi/$videoId/mqdefault.jpg',
      type: 'Movie',
    );
  }

  @override
  Future<TitleDetails> load(MediaTitle title) async {
    final videoId = _videoIdOf(title.url);
    if (videoId.isEmpty) throw StateError('Unsupported Invidious URL');
    final raw = await hostFetch(
        '$_base/api/v1/videos/$videoId?fields=videoId,title,description,author,formatStreams,hlsUrl');
    final map = _mapOf(hostJsonDecode(raw));
    final author = _s(map['author']);
    final cast = <String>[];
    if (author.isNotEmpty) cast.add(author);
    return TitleDetails(
      description: _s(map['description']),
      posterUrl: '$_base/vi/$videoId/hqdefault.jpg',
      type: 'Movie',
      cast: cast,
      entries: [Entry(name: 'Play', subtitle: author, data: videoId)],
    );
  }

  @override
  Future<StreamLinks?> loadLinks(MediaTitle title, Entry entry) async {
    final videoId =
        entry.data.isEmpty ? _videoIdOf(title.url) : entry.data;
    if (videoId.isEmpty) return null;
    final raw = await hostFetch(
        '$_base/api/v1/videos/$videoId?fields=formatStreams,hlsUrl');
    final url = _pickInvidiousStream(hostJsonDecode(raw), _base);
    if (url.isEmpty) return null;
    return StreamLinks(videoUrl: url);
  }

  static String _videoIdOf(String url) {
    final match = RegExp(r'watch\?v=([a-zA-Z0-9_-]+)').firstMatch(url);
    if (match != null) return match.group(1) ?? '';
    if (url.contains('/watch/')) return _afterLast(url, '/');
    return '';
  }
}

// ---- Twitch ----

class TwitchProvider extends Provider {
  @override
  String get id => 'twitch';
  @override
  String get name => 'Twitch';
  @override
  String get description => 'Watch livestreams from Twitch';
  @override
  String get siteUrl => 'https://www.twitch.tv';

  static const String _base = 'https://twitchtracker.com';
  static const String _streamApi = 'https://pwn.sh/tools/streamapi.py?url=';

  @override
  Future<List<MediaTitle>> homeItems() async {
    final raw = await hostFetch('$_base/channels/live?page=1');
    final doc = hostHtmlParse(raw);
    final rows = hostHtmlSelect(doc, 'table#channels tr');
    final out = <MediaTitle>[];
    for (final row in rows) {
      final title = _rowTitle(row);
      if (title != null) out.add(title);
    }
    return out;
  }

  /// One row per streamed game, biggest first, so the home is more than one
  /// rail.
  @override
  Future<List<MediaRow>> homeRows() async {
    final groups = <String, List<MediaTitle>>{};
    for (var page = 1; page <= 2; page++) {
      try {
        final raw = await hostFetch('$_base/channels/live?page=$page');
        final doc = hostHtmlParse(raw);
        for (final row in hostHtmlSelect(doc, 'table#channels tr')) {
          final title = _rowTitle(row);
          if (title == null) continue;
          final game = _rowGame(row);
          groups
              .putIfAbsent(game.isEmpty ? 'Live Channels' : game,
                  () => <MediaTitle>[])
              .add(title);
        }
      } catch (_) {}
    }
    final entries = groups.entries.toList()
      ..sort((a, b) => b.value.length.compareTo(a.value.length));
    final rows = <MediaRow>[
      for (final entry in entries.take(10))
        MediaRow(title: entry.key, items: entry.value),
    ];
    if (rows.isEmpty) return <MediaRow>[MediaRow(title: name, items: await homeItems())];
    return rows;
  }

  /// The game a channel row streams, or ''.
  String _rowGame(String row) {
    final metas = hostHtmlSelect(row, 'div.meta');
    if (metas.isEmpty) return '';
    final text = hostHtmlText(metas.first).trim();
    return text.toLowerCase() == 'viewers' ? '' : text;
  }

  @override
  Future<List<MediaTitle>> search(String query) async {
    final raw = await hostFetch(
        '$_base/search?q=${hostUrlEncode(query)}',
        referer: _base);
    final doc = hostHtmlParse(raw);
    final rows = hostHtmlSelect(doc, 'table.tops tr');
    final out = <MediaTitle>[];
    for (final row in rows) {
      final title = _rowTitle(row);
      if (title != null) out.add(title);
    }
    return out;
  }

  MediaTitle? _rowTitle(String row) {
    final anchors = hostHtmlSelect(row, 'a');
    if (anchors.isEmpty) return null;
    var linkName = '';
    var displayName = '';
    for (final anchor in anchors) {
      final href = hostHtmlAttr(anchor, 'href');
      if (linkName.isEmpty && href.isNotEmpty) linkName = _afterLast(href, '/');
      final text = hostHtmlText(anchor);
      if (displayName.isEmpty && text.isNotEmpty) displayName = text;
    }
    if (linkName.isEmpty) return null;
    var image = '';
    final imgs = hostHtmlSelect(row, 'img');
    if (imgs.isNotEmpty) image = hostHtmlAttr(imgs.first, 'src');
    return MediaTitle(
      name: displayName.isEmpty ? linkName : displayName,
      url: '$_base/$linkName',
      providerId: id,
      providerName: name,
      posterUrl: image,
      type: 'Live',
    );
  }

  @override
  Future<TitleDetails> load(MediaTitle title) async {
    final channel = _afterLast(title.url, '/');
    final raw = await hostFetch('$_base/$channel', referer: _base);
    final doc = hostHtmlParse(raw);
    final pageName = _firstText(doc, 'div#app-title');
    if (pageName.isEmpty) {
      throw StateError('Could not load page, please try again.');
    }
    int? rank;
    final rankBoxes = hostHtmlSelect(doc, 'div.rank-badge');
    if (rankBoxes.isNotEmpty) {
      final spans = hostHtmlSelect(rankBoxes.first, 'span');
      if (spans.isNotEmpty) {
        rank = int.tryParse(hostHtmlText(spans.last));
      }
    }
    final image = _nestedAttr(doc, 'div#app-logo', 'img', 'src');
    var poster = _nestedAttr(doc, 'div.embed-responsive', 'img', 'src');
    if (poster.isEmpty) poster = image;
    final language = _firstText(doc, 'a.label.label-soft');
    final isLive = hostHtmlSelect(doc, 'div.live-indicator-container').isNotEmpty;
    final description = _cleanText(_firstGroup(
        raw,
        '<div[^>]*style="word-wrap:break-word;font-size:12px;"[^>]*>(.*?)</div>'));
    final tags = <String>[];
    tags.add(isLive ? 'Live' : 'Offline');
    if (language.isNotEmpty) tags.add(language);
    if (rank != null) tags.add('Rank: $rank');
    final twitchUrl = 'https://twitch.tv/$channel';
    return TitleDetails(
      description: description,
      posterUrl: poster.isEmpty ? image : poster,
      type: 'Live',
      tags: tags,
      entries: [
        Entry(
          name: 'Watch live',
          subtitle: isLive ? 'Live now' : 'Offline',
          data: twitchUrl,
        )
      ],
    );
  }

  @override
  Future<StreamLinks?> loadLinks(MediaTitle title, Entry entry) async {
    final streamUrl = entry.data.isEmpty ? title.url : entry.data;
    if (streamUrl.isEmpty) return null;
    final raw =
        await hostFetch('$_streamApi${hostUrlEncode(streamUrl)}');
    final map = _mapOf(hostJsonDecode(raw));
    if (map['success'] != true) return null;
    final urls = map['urls'];
    if (urls is! Map) return null;
    var bestUrl = '';
    var bestQuality = -1;
    for (final pair in urls.entries) {
      final key = _s(pair.key);
      final value = _s(pair.value);
      if (!value.startsWith('http')) continue;
      final quality = _qualityOf(key);
      if (bestUrl.isEmpty || quality > bestQuality) {
        bestUrl = value;
        bestQuality = quality;
      }
    }
    if (bestUrl.isEmpty) return null;
    return StreamLinks(videoUrl: bestUrl);
  }
}

// ---- YouTube ----

class YouTubeProvider extends Provider {
  @override
  String get id => 'youtube';
  @override
  String get name => 'YouTube';
  @override
  String get description => 'Watch YouTube videos';
  @override
  String get siteUrl => _base;

  static const String _base = 'https://www.youtube.com';
  static const List<String> _invidiousBases = <String>[
    'https://inv.nadeko.net',
    'https://yewtu.be',
    'https://invidious.nerdvpn.de',
    'https://invidious.f5.si',
  ];

  @override
  Future<List<MediaTitle>> homeItems() async {
    for (final apiBase in _invidiousBases) {
      try {
        final raw = await hostFetch(
            '$apiBase/api/v1/popular?fields=videoId,title,author');
        final decoded = hostJsonDecode(raw);
        if (decoded is! List) continue;
        final out = <MediaTitle>[];
        for (final item in decoded) {
          if (item is! Map) continue;
          final videoId = _s(item['videoId']);
          if (videoId.isEmpty) continue;
          final itemTitle = _s(item['title']);
          out.add(MediaTitle(
            name: itemTitle.isEmpty ? videoId : itemTitle,
            url: '$_base/watch?v=$videoId',
            providerId: id,
            providerName: name,
            posterUrl: 'https://i.ytimg.com/vi/$videoId/mqdefault.jpg',
            type: 'Movie',
          ));
          if (out.length >= 24) break;
        }
        if (out.isNotEmpty) return out;
      } catch (_) {}
    }
    try {
      return await search('trending');
    } catch (_) {
      return [];
    }
  }

  /// One row per Invidious feed when the first instance answers.
  @override
  Future<List<MediaRow>> homeRows() async {
    for (final apiBase in _invidiousBases) {
      try {
        final rows = <MediaRow>[];
        const shelves = <List<String>>[
          <String>['Trending', '/api/v1/trending?fields=videoId,title'],
          <String>['Popular', '/api/v1/popular?fields=videoId,title'],
          <String>['Music', '/api/v1/trending?type=Music&fields=videoId,title'],
          <String>['Gaming', '/api/v1/trending?type=Gaming&fields=videoId,title'],
          <String>['Movies', '/api/v1/trending?type=Movies&fields=videoId,title'],
        ];
        for (final shelf in shelves) {
          final raw = await hostFetch('$apiBase${shelf[1]}');
          final decoded = hostJsonDecode(raw);
          if (decoded is! List) continue;
          final items = <MediaTitle>[];
          for (final item in decoded) {
            if (item is! Map) continue;
            final videoId = _s(item['videoId']);
            if (videoId.isEmpty) continue;
            final itemTitle = _s(item['title']);
            items.add(MediaTitle(
              name: itemTitle.isEmpty ? videoId : itemTitle,
              url: '$_base/watch?v=$videoId',
              providerId: id,
              providerName: name,
              posterUrl: 'https://i.ytimg.com/vi/$videoId/mqdefault.jpg',
              type: 'Movie',
            ));
            if (items.length >= 24) break;
          }
          if (items.isNotEmpty) {
            rows.add(MediaRow(title: shelf[0], items: items));
          }
        }
        if (rows.isNotEmpty) return rows;
      } catch (_) {}
    }
    return <MediaRow>[MediaRow(title: name, items: await homeItems())];
  }

  @override
  Future<List<MediaTitle>> search(String query) async {
    final html = await hostFetch(
        '$_base/results?search_query=${hostUrlEncode(query)}&hl=en&gl=US');
    final raw = hostExtractJson(html, 'ytInitialData');
    if (raw.isEmpty) return [];
    final videos = _ytVideos(hostJsonDecode(raw));
    final out = <MediaTitle>[];
    for (final video in videos) {
      if (out.length >= 24) break;
      final videoId = video['id'] ?? '';
      if (videoId.isEmpty) continue;
      final videoTitle = video['title'] ?? '';
      final thumb = video['thumb'] ?? '';
      out.add(MediaTitle(
        name: videoTitle.isEmpty ? videoId : videoTitle,
        url: '$_base/watch?v=$videoId',
        providerId: id,
        providerName: name,
        posterUrl: thumb,
        type: 'Movie',
      ));
    }
    return out;
  }

  @override
  Future<TitleDetails> load(MediaTitle title) async {
    final videoId = _videoIdOf(title.url);
    final isCollection = title.url.contains('/playlist') ||
        title.url.contains('/channel/') ||
        title.url.contains('/@');
    if (videoId.isNotEmpty && !isCollection) {
      return _loadVideo(title, videoId);
    }
    return _loadCollection(title);
  }

  Future<TitleDetails> _loadVideo(MediaTitle title, String videoId) async {
    var displayName = title.name;
    var author = '';
    var description = '';
    var poster = title.posterUrl;
    var isLive = false;
    final tags = <String>[];
    try {
      final html =
          await hostFetch('$_base/watch?v=$videoId&hl=en&gl=US');
      final raw = hostExtractJson(html, 'ytInitialPlayerResponse');
      if (raw.isNotEmpty) {
        final player = _mapOf(hostJsonDecode(raw));
        final details = _mapOf(player['videoDetails']);
        if (_s(details['title']).isNotEmpty) displayName = _s(details['title']);
        if (_s(details['author']).isNotEmpty) author = _s(details['author']);
        description = _s(details['shortDescription']);
        isLive = details['isLiveContent'] == true;
        final thumbs = _mapOf(details['thumbnail'])['thumbnails'];
        if (thumbs is List && thumbs.isNotEmpty) {
          final last = thumbs[thumbs.length - 1];
          if (last is Map && _s(last['url']).isNotEmpty) {
            poster = _s(last['url']);
          }
        }
        final keywords = details['keywords'];
        if (keywords is List) {
          for (final word in keywords) {
            if (tags.length >= 5) break;
            final text = _s(word).trim();
            if (text.isNotEmpty) tags.add(text);
          }
        }
      }
    } catch (_) {}
    if (displayName.isEmpty || author.isEmpty) {
      try {
        final raw = await hostFetch(
            '$_base/oembed?url=${hostUrlEncode('$_base/watch?v=$videoId')}&format=json');
        final oembed = _mapOf(hostJsonDecode(raw));
        if (displayName.isEmpty) displayName = _s(oembed['title']);
        if (author.isEmpty) author = _s(oembed['author_name']);
        if (poster.isEmpty) poster = _s(oembed['thumbnail_url']);
      } catch (_) {}
    }
    if (poster.isEmpty) poster = 'https://i.ytimg.com/vi/$videoId/hqdefault.jpg';
    final cast = <String>[];
    if (author.isNotEmpty) cast.add(author);
    return TitleDetails(
      description: description,
      posterUrl: poster,
      type: isLive ? 'Live' : 'Movie',
      tags: tags,
      cast: cast,
      entries: [
        Entry(
          name: 'Play',
          subtitle: author,
          data: '$_base/watch?v=$videoId',
        )
      ],
    );
  }

  Future<TitleDetails> _loadCollection(MediaTitle title) async {
    final html = await hostFetch(title.url);
    final raw = hostExtractJson(html, 'ytInitialData');
    final entries = <Entry>[];
    var pageTitle = _firstGroup(html, r'<title[^>]*>(.*?)</title>');
    if (pageTitle.endsWith(' - YouTube')) {
      pageTitle = pageTitle.substring(0, pageTitle.length - 10);
    }
    var description = _metaContent(html, 'og:description');
    if (description.isEmpty) description = _metaContent(html, 'description');
    var poster = _metaContent(html, 'og:image');
    if (raw.isNotEmpty) {
      try {
        final videos = _ytVideos(hostJsonDecode(raw));
        for (final video in videos) {
          final videoId = video['id'] ?? '';
          if (videoId.isEmpty) continue;
          entries.add(Entry(
            name: (video['title'] ?? '').isEmpty ? videoId : (video['title'] ?? ''),
            subtitle: video['author'] ?? '',
            data: '$_base/watch?v=$videoId',
          ));
        }
        if (poster.isEmpty && videos.isNotEmpty) {
          poster = videos.first['thumb'] ?? '';
        }
      } catch (_) {}
    }
    return TitleDetails(
      description: description,
      posterUrl: poster,
      type: 'TV',
      entries: entries,
    );
  }

  @override
  Future<StreamLinks?> loadLinks(MediaTitle title, Entry entry) async {
    final sourceUrl = entry.data.isEmpty ? title.url : entry.data;
    final videoId = _videoIdOf(sourceUrl);
    if (videoId.isEmpty) return null;
    final innertube = await _innertubeStream(videoId);
    if (innertube.isNotEmpty) return _linksFrom(innertube);
    try {
      final html =
          await hostFetch('$_base/watch?v=$videoId&hl=en&gl=US');
      final raw = hostExtractJson(html, 'ytInitialPlayerResponse');
      if (raw.isNotEmpty) {
        final player = _mapOf(hostJsonDecode(raw));
        final streaming = _mapOf(player['streamingData']);
        final formats = streaming['formats'];
        if (formats is List) {
          var best = '';
          var bestHeight = -1;
          for (final item in formats) {
            if (item is! Map) continue;
            final url = _s(item['url']);
            if (!url.startsWith('http')) continue;
            final height = int.tryParse(_s(item['height'])) ?? 0;
            if (best.isEmpty || height > bestHeight) {
              best = url;
              bestHeight = height;
            }
          }
          if (best.isNotEmpty) return StreamLinks(videoUrl: best);
        }
      }
    } catch (_) {}
    for (final apiBase in _invidiousBases) {
      try {
        final raw = await hostFetch(
            '$apiBase/api/v1/videos/$videoId?fields=formatStreams,hlsUrl');
        final url = _pickInvidiousStream(hostJsonDecode(raw), apiBase);
        if (url.isNotEmpty) return StreamLinks(videoUrl: url);
      } catch (_) {}
    }
    // Last resort: the host's extractors (on Android this includes the
    // NewPipe bridge, which can decipher every stream).
    try {
      final media =
          await hostExtractMedia('https://www.youtube.com/watch?v=$videoId');
      final rawLinks = media['links'];
      if (rawLinks is List) {
        var best = '';
        var bestRank = -1000000;
        for (final link in rawLinks) {
          if (link is! Map) continue;
          final url = _s(link['url']);
          if (url.isEmpty) continue;
          final quality =
              link['quality'] is num ? (link['quality'] as num).toInt() : 0;
          final label = _s(link['name']).isNotEmpty
              ? _s(link['name'])
              : _s(link['source']);
          final lower = label.toLowerCase();
          // A video-only or audio-only rendition is not a real video:
          // rank it under every muxed stream so it is only a fallback.
          final separate = lower.contains('video only') ||
              lower.contains('audio only') ||
              lower == 'youtube audio';
          final rank = separate ? quality - 100000 : quality;
          if (best.isEmpty || rank > bestRank) {
            best = url;
            bestRank = rank;
          }
        }
        if (best.isNotEmpty) return StreamLinks(videoUrl: best);
      }
    } catch (_) {}
    return null;
  }

  Future<List<Map<String, dynamic>>> _innertubeStream(String videoId) async {
    try {
      final body = <String, dynamic>{
        'context': <String, dynamic>{
          'client': <String, dynamic>{
            'clientName': 'IOS',
            'clientVersion': '20.10.4',
            'deviceMake': 'Apple',
            'deviceModel': 'iPhone16,2',
            'osName': 'iPhone',
            'osVersion': '18.3.2.22D82',
            'hl': 'en',
            'gl': 'US',
          },
        },
        'videoId': videoId,
        'contentCheckOk': true,
        'racyCheckOk': true,
      };
      final response = await hostPostJson(
          '$_base/youtubei/v1/player?prettyPrint=false', body,
          headers: <String, String>{
            'User-Agent': 'com.google.ios.youtube/20.10.4 (iPhone16,2; U; '
                'CPU iOS 18_3_2 like Mac OS X; en_US)',
            'X-YouTube-Client-Name': '5',
            'X-YouTube-Client-Version': '20.10.4',
            'Origin': 'https://www.youtube.com',
            'Referer': 'https://www.youtube.com/',
          });
      final rawBody = _s(response['body']);
      if (rawBody.isEmpty) return const <Map<String, dynamic>>[];
      final player = _mapOf(hostJsonDecode(rawBody));
      final streaming = _mapOf(player['streamingData']);
      final sources = <Map<String, dynamic>>[];
      // Muxed progressive formats first: they always carry audio.
      final formats = streaming['formats'];
      if (formats is List) {
        final muxed = <Map<dynamic, dynamic>>[];
        for (final item in formats) {
          if (item is! Map) continue;
          if (!_s(item['url']).startsWith('http')) continue;
          muxed.add(item);
        }
        muxed.sort((a, b) =>
            (int.tryParse(_s(b['height'])) ?? 0) -
            (int.tryParse(_s(a['height'])) ?? 0));
        for (final item in muxed.take(6)) {
          final height = int.tryParse(_s(item['height'])) ?? 0;
          sources.add(<String, dynamic>{
            'url': _s(item['url']),
            'label': height > 0 ? 'YouTube ${height}p' : 'YouTube',
            'quality': height,
            'headers': <String, String>{},
          });
        }
      }
      // HLS carries every resolution (the audio can be a separate group).
      final hls = _s(streaming['hlsManifestUrl']);
      if (hls.isNotEmpty) {
        sources.add(<String, dynamic>{
          'url': hls,
          'label': 'YouTube HLS',
          'quality': 0,
          'headers': <String, String>{},
        });
      }
      // DASH plays in the player but cannot be downloaded.
      final dash = _s(streaming['dashManifestUrl']);
      if (dash.isNotEmpty) {
        sources.add(<String, dynamic>{
          'url': dash,
          'label': 'YouTube DASH',
          'quality': 0,
          'headers': <String, String>{},
        });
      }
      return sources;
    } catch (_) {}
    return const <Map<String, dynamic>>[];
  }

  /// StreamLinks from a list of source maps (best first).
  StreamLinks _linksFrom(List<Map<String, dynamic>> sources) {
    final first = sources.first;
    return StreamLinks(
      videoUrl: (first['url'] ?? '').toString(),
      headers: first['headers'] is Map
          ? <String, String>{
              for (final e in (first['headers'] as Map).entries)
                e.key.toString(): e.value.toString(),
            }
          : const <String, String>{},
      sources: sources,
    );
  }

  static String _videoIdOf(String url) {
    final match =
        RegExp(r'(?:v=|youtu\.be/|/shorts/)([a-zA-Z0-9_-]{6,})')
            .firstMatch(url);
    if (match != null) return match.group(1) ?? '';
    return '';
  }

  static String _ytText(Object? value) {
    final map = _mapOf(value);
    final simple = _s(map['simpleText']);
    if (simple.isNotEmpty) return simple;
    final runs = map['runs'];
    if (runs is List) {
      var out = '';
      for (final run in runs) {
        if (run is Map) out = out + _s(run['text']);
      }
      return out;
    }
    return '';
  }

  static List<Map<String, String>> _ytVideos(Object? root) {
    final out = <Map<String, String>>[];
    final seen = <String>[];
    final stack = <Object?>[root];
    while (stack.isNotEmpty) {
      final node = stack.removeLast();
      if (node is Map) {
        final video = node['videoRenderer'];
        if (video is Map) {
          final videoId = _s(video['videoId']);
          if (videoId.isNotEmpty && !seen.contains(videoId)) {
            seen.add(videoId);
            final titleText = _ytText(video['title']);
            final ownerText = _ytText(video['ownerText']);
            final byline = ownerText.isEmpty ? _ytText(video['shortBylineText']) : ownerText;
            var thumb = '';
            final thumbs = _mapOf(video['thumbnail'])['thumbnails'];
            if (thumbs is List && thumbs.isNotEmpty) {
              final last = thumbs[thumbs.length - 1];
              if (last is Map) thumb = _s(last['url']);
            }
            out.add(<String, String>{
              'id': videoId,
              'title': titleText.isEmpty ? videoId : titleText,
              'thumb': thumb,
              'author': byline,
            });
          }
        }
        for (final entry in node.entries) stack.add(entry.value);
      } else if (node is List) {
        for (final value in node) stack.add(value);
      }
    }
    return out;
  }
}

// ---- Eclipsia sources ----
//
// Each Eclipsia source is a CloudStream-style stream resolver keyed by TMDB
// id. The catalog around it (home, search, details, episodes) is TMDB, shared
// by every source; the source itself only resolves streams.

class EclipsiaProvider extends Provider {
  EclipsiaProvider({
    String id = 'eclipsia',
    String name = 'Eclipsia',
    List<ESource>? sources,
    String? description,
    String? siteUrl,
    EAnimeCatalog? catalog,
    String? category,
    String? mediaType,
  })  : _id = id,
        _name = name,
        _sources = sources ?? kESources,
        _description = description,
        _siteUrl = siteUrl,
        _catalog = catalog,
        _category = category,
        _mediaType = mediaType;

  final String _id;
  final String _name;
  final List<ESource> _sources;
  final String? _description;
  final String? _siteUrl;
  final EAnimeCatalog? _catalog;

  /// The home row type this entry shows (Korean Drama, Streaming, ...).
  final String? _category;

  /// The media type this entry keeps (Movie, TV, Anime), applied to the home
  /// rows and search results so each entry in the provider sheet is one type.
  final String? _mediaType;

  /// Row types each media type entry reads.
  static const Map<String, Set<String>> _rowsForType = {
    'Movie': {'All', 'Movies', 'Streaming'},
    'TV': {'All', 'TV Shows', 'Streaming'},
    'Anime': {'Anime'},
  };

  /// Languages treated as Indian content, kept off the home screen.
  static const Set<String> _indianLanguages = {
    'hi', 'ta', 'te', 'ml', 'kn', 'bn', 'mr', 'gu', 'pa', 'or', 'as',
    'sa', 'kok', 'mai', 'sat', 'ks',
  };

  static bool _isIndianTitle(ETmdbTitle title) =>
      _indianLanguages.contains(title.language.toLowerCase());

  static bool _isIndianRow(String name) {
    final lower = name.toLowerCase();
    return const <String>[
      'indian',
      'india',
      'bollywood',
      'hindi',
      'tamil',
      'telugu',
      'malayalam',
      'kannada',
      'marathi',
      'punjabi',
      'bengali',
    ].any(lower.contains);
  }

  /// A short cache of each entry's home, keyed by its type: switching back to
  /// an entry does not refetch TMDB, NetMirror and the anime catalogs.
  static final Map<String, List<MediaRow>> _homeCache =
      <String, List<MediaRow>>{};
  static final Map<String, DateTime> _homeCacheAt = <String, DateTime>{};

  /// Resolved streams per episode for a few minutes, so reopening or
  /// retrying is instant.
  static final Map<String, List<EStream>> _streamCache =
      <String, List<EStream>>{};
  static final Map<String, DateTime> _streamCacheAt = <String, DateTime>{};
  static const Duration _streamCacheTtl = Duration(minutes: 5);

  @override
  String get category {
    final category = _category;
    if (category != null) return category;
    return switch (_mediaType) {
      'Movie' => 'Movies',
      'TV' => 'TV Shows',
      'Anime' => 'Anime',
      _ => '',
    };
  }

  /// The Eclipsia sources, tried in this order.
  List<ESource> get sources => _sources;

  @override
  String get id => _id;

  @override
  String get name => _name;

  @override
  String get description =>
      _description ??
      (_sources.length == 1
          ? 'Streams from ${_sources.first.name}'
          : 'Movie and TV streams from ${_sources.length} sources');

  @override
  String get siteUrl =>
      _siteUrl ??
      (_sources.length == 1
          ? _sources.first.siteUrl
          : 'https://eclipsia.dpdns.org');

  MediaTitle _titleOf(ETmdbTitle t, {String? type}) => MediaTitle(
        name: t.year.isEmpty ? t.name : '${t.name} (${t.year})',
        url: t.url,
        providerId: id,
        providerName: name,
        posterUrl: t.poster,
        score: t.score,
        type: t.adult
            ? 'NSFW'
            : type ?? (t.type == 'tv' ? 'TV' : 'Movie'),
      );

  @override
  Future<List<MediaTitle>> homeItems() async {
    final rows = await homeRows();
    if (rows.isNotEmpty) return rows.first.items;
    return const <MediaTitle>[];
  }

  /// Keeps only the rows and cards this entry's type reads.
  List<MediaRow> _filterRows(List<MediaRow> rows) {
    final category = _category;
    final mediaType = _mediaType;
    if (category == null && mediaType == null) return rows;
    final out = <MediaRow>[];
    for (final row in rows) {
      if (category != null) {
        if (row.type != category) continue;
        out.add(row);
        continue;
      }
      final allowed = _rowsForType[mediaType];
      if (allowed == null || !allowed.contains(row.type)) continue;
      final items = <MediaTitle>[
        for (final item in row.items)
          if (item.type == mediaType) item,
      ];
      if (items.isEmpty) continue;
      out.add(MediaRow(title: row.title, type: row.type, items: items));
    }
    return out;
  }

  /// The home shelves, grouped by type like CloudStream's home: trending,
  /// then every movie row, every TV row, anime and Korean drama together (or
  /// the anime catalog's page).
  @override
  Future<List<MediaRow>> homeRows() async {
    final catalog = _catalog;
    if (catalog != null) {
      if (_mediaType != null && _mediaType != 'Anime') return const <MediaRow>[];
      return <MediaRow>[
        MediaRow(
            title: catalog.name,
            type: 'Anime',
            items: await _fromCatalog(await catalog.list())),
      ];
    }
    final cacheKey = '${_category ?? ''}|${_mediaType ?? ''}';
    final cached = _homeCache[cacheKey];
    final cachedAt = _homeCacheAt[cacheKey];
    if (cached != null &&
        cachedAt != null &&
        DateTime.now().difference(cachedAt) < const Duration(minutes: 2)) {
      return cached;
    }
    final rows = <MediaRow>[];
    final all = _category == null && _mediaType == null;
    final movies = _mediaType == 'Movie';
    final tv = _mediaType == 'TV';
    final anime = _mediaType == 'Anime';
    // Only the shelves this entry reads are fetched: a type entry stays fast
    // (and one failing source cannot empty the whole home).
    try {
      if (_category == 'Korean Drama') {
        await _addKoreanDrama(rows);
      } else if (_category == 'Streaming') {
        await _addSorynShelves(rows);
      } else {
        if (all || movies || tv) {
          await _addShelf(rows, 'Trending', 'All', '/trending/all/week');
        }
        if (all || movies) {
          await _addShelf(rows, 'Popular Movies', 'Movies', '/movie/popular');
          await _addShelf(rows, 'Top Rated Movies', 'Movies', '/movie/top_rated');
          await _addShelf(rows, 'Upcoming Movies', 'Movies', '/movie/upcoming');
        }
        if (all || tv) {
          await _addShelf(rows, 'Popular TV Shows', 'TV Shows', '/tv/popular');
          await _addShelf(rows, 'Airing Now', 'TV Shows', '/tv/on_the_air');
          await _addShelf(rows, 'This Season', 'TV Shows', '/discover/tv',
              <String, String>{
            'first_air_date.gte': _seasonStart(),
            'first_air_date.lte': _seasonEnd(),
            'sort_by': 'popularity.desc',
          });
        }
        if (all || anime) {
          await _addShelf(
              rows, 'Top Anime', 'Anime', '/discover/tv', <String, String>{
            'with_genres': '16',
            'sort_by': 'vote_average.desc',
            'vote_count.gte': '200',
          });
          await _addShelf(
              rows, 'Airing Anime', 'Anime', '/discover/tv', <String, String>{
            'with_genres': '16',
            'sort_by': 'first_air_date.desc',
            'vote_count.gte': '100',
          });
          await _addShelf(rows, 'Top Anime Movies', 'Anime', '/discover/movie',
              <String, String>{
            'with_genres': '16',
            'sort_by': 'vote_average.desc',
            'vote_count.gte': '200',
          });
          await _addAnimeShelves(rows);
        }
        if (all) {
          await _addKoreanDrama(rows);
          await _addSorynShelves(rows);
        }
      }
    } catch (_) {}
    final filtered = _filterRows(rows);
    _homeCache[cacheKey] = filtered;
    _homeCacheAt[cacheKey] = DateTime.now();
    return filtered;
  }

  /// The Korean drama shelves.
  Future<void> _addKoreanDrama(List<MediaRow> rows) async {
    await _addShelf(
        rows, 'Korean Drama', 'Korean Drama', '/discover/tv', <String, String>{
      'with_origin_country': 'KR',
      'sort_by': 'popularity.desc',
    });
    await _addShelf(rows, 'Airing Korean Drama', 'Korean Drama', '/discover/tv',
        <String, String>{
      'with_origin_country': 'KR',
      'sort_by': 'first_air_date.desc',
      'vote_count.gte': '50',
    });
  }

  /// Anime shelves from the Kitsu and AniList catalogs, mapped to TMDB so
  /// they open and play like every other card.
  Future<void> _addAnimeShelves(List<MediaRow> rows) async {
    await _addAnimeShelf(rows, 'Anime · Popular', const EKitsuCatalog());
    await _addAnimeShelf(
        rows, 'Anime · AniList Trending', const EAniListCatalog());
  }

  Future<void> _addAnimeShelf(
      List<MediaRow> rows, String title, EAnimeCatalog catalog) async {
    try {
      final hits = await catalog.list();
      final mapped = await Future.wait(<Future<MediaTitle?>>[
        for (final hit in hits.take(20))
          () async {
            final found = await _mapToTmdb(es(hit['title']), eInt(hit['year']));
            return found == null || _isIndianTitle(found)
                ? null
                : _titleOf(found, type: 'Anime');
          }(),
      ]);
      // Several catalog entries (seasons, movies, spin-offs) map to the same
      // TMDB title: keep each one once.
      final items = <MediaTitle>[];
      final seen = <String>{};
      for (final item in mapped) {
        if (item == null || !seen.add(item.url)) continue;
        items.add(item);
        if (items.length >= 12) break;
      }
      if (items.isNotEmpty) {
        rows.add(MediaRow(title: title, type: 'Anime', items: items));
      }
    } catch (_) {}
  }

  /// Adds the NetMirror platform rows (Netflix, Disney+ Hotstar, ...) after
  /// the TMDB shelves, skipping row names the shelves already have.
  Future<void> _addSorynShelves(List<MediaRow> rows) async {
    final soryn = SorynSource();
    List<SorynRow> home;
    try {
      home = await soryn.homeRows();
    } catch (_) {
      return;
    }
    if (home.isEmpty) return;
    final existing = <String>{for (final row in rows) row.title.toLowerCase()};
    final selected = <SorynRow>[];
    for (final row in home) {
      if (row.items.isEmpty) continue;
      if (_isIndianRow(row.title)) continue;
      if (!existing.add(row.title.toLowerCase())) continue;
      selected.add(row);
    }
    if (selected.isEmpty) return;
    // NetMirror's home has dozens of rows of twenty cards: keep the home
    // bounded so title resolution stays a few parallel requests.
    const maxRows = 8;
    const maxCards = 10;
    const maxTitles = 40;
    final ids = <String>[];
    final limited = <SorynRow>[];
    for (final row in selected.take(maxRows)) {
      final cards = <SorynCard>[];
      for (final card in row.items.take(maxCards)) {
        if (ids.length >= maxTitles) break;
        cards.add(card);
        ids.add(card.id);
      }
      if (cards.isNotEmpty) limited.add(SorynRow(title: row.title, items: cards));
    }
    if (limited.isEmpty) return;
    Map<String, SorynTitleInfo> infos;
    try {
      infos = await soryn.titleInfos(ids);
    } catch (_) {
      return;
    }
    for (final row in limited) {
      final items = <MediaTitle>[];
      final seenNames = <String>{};
      for (final card in row.items) {
        final info = infos[card.id];
        if (info == null || info.title.isEmpty) continue;
        if (!seenNames.add(info.title.toLowerCase())) continue;
        items.add(MediaTitle(
          name: info.year > 0 ? '${info.title} (${info.year})' : info.title,
          url: 'nm://${card.ott}/${card.id}',
          providerId: id,
          providerName: name,
          posterUrl: card.poster,
          type: info.kind == 'series' ? 'TV' : 'Movie',
        ));
      }
      if (items.isEmpty) continue;
      rows.add(MediaRow(title: row.title, type: 'Streaming', items: items));
    }
  }

  /// A title name without its "(year)" suffix.
  static String _bareName(String name) =>
      name.replaceFirst(RegExp(r'\s*\(\d{4}\)$'), '').trim();

  /// The year in a "(year)" suffix, or 0.
  static int _titleYear(String name) {
    final match = RegExp(r'\((\d{4})\)\s*$').firstMatch(name);
    return int.tryParse(match?.group(1) ?? '') ?? 0;
  }

  /// The first day of the current TMDB season quarter.
  static String _seasonStart() {
    final now = DateTime.now();
    final month =
        now.month <= 3 ? 1 : now.month <= 6 ? 4 : now.month <= 9 ? 7 : 10;
    return '${now.year}-${month.toString().padLeft(2, '0')}-01';
  }

  /// The last day of the current TMDB season quarter.
  static String _seasonEnd() {
    final now = DateTime.now();
    final month = now.month <= 3
        ? 4
        : now.month <= 6
            ? 7
            : now.month <= 9
                ? 10
                : 1;
    final year = month == 1 ? now.year + 1 : now.year;
    final end = DateTime(year, month, 1).subtract(const Duration(days: 1));
    final paddedMonth = end.month.toString().padLeft(2, '0');
    final paddedDay = end.day.toString().padLeft(2, '0');
    return '${end.year}-$paddedMonth-$paddedDay';
  }

  Future<void> _addShelf(List<MediaRow> rows, String title, String type,
      String path, [Map<String, String> extra = const <String, String>{}]) async {
    try {
      final data = await eTmdb(path, extra);
      final items = <MediaTitle>[];
      for (final raw in eList(data['results'])) {
        final found = ETmdbTitle.fromItem(raw);
        if (found == null || _isIndianTitle(found)) continue;
        items.add(_titleOf(found, type: type == 'Anime' ? 'Anime' : null));
      }
      if (items.isNotEmpty) {
        rows.add(MediaRow(title: title, type: type, items: items));
      }
    } catch (_) {}
  }

  @override
  Future<List<MediaTitle>> search(String query) async {
    final catalog = _catalog;
    if (catalog != null) {
      if (_mediaType != null && _mediaType != 'Anime') return const <MediaTitle>[];
      return _fromCatalog(await catalog.list(query: query));
    }
    final titles = await eTmdbSearch(query);
    final out = [for (final t in titles) _titleOf(t)];
    // Anime also comes from Kitsu, mapped to TMDB and deduped.
    final seen = <String>{for (final item in out) item.url};
    try {
      final hits = await const EKitsuCatalog().list(query: query);
      final mapped = await Future.wait(<Future<MediaTitle?>>[
        for (final hit in hits.take(8))
          () async {
            final found = await _mapToTmdb(es(hit['title']), eInt(hit['year']));
            return found == null ? null : _titleOf(found, type: 'Anime');
          }(),
      ]);
      for (final item in mapped) {
        if (item == null || !seen.add(item.url)) continue;
        out.add(item);
      }
    } catch (_) {}
    return _filterTitles(out);
  }

  /// Keeps the search hits of this entry's type: a media type entry only its
  /// own type, the Korean Drama entry only shows, everything else as is.
  List<MediaTitle> _filterTitles(List<MediaTitle> titles) {
    final mediaType = _mediaType;
    if (mediaType != null) {
      return <MediaTitle>[
        for (final title in titles)
          if (title.type == mediaType) title,
      ];
    }
    if (_category == 'Korean Drama') {
      return <MediaTitle>[
        for (final title in titles)
          if (title.type == 'TV') title,
      ];
    }
    return titles;
  }

  /// Maps catalog hits to TMDB titles (the ids the sources resolve), bounded
  /// so one page of anime does not turn into a hundred lookups.
  Future<List<MediaTitle>> _fromCatalog(List<Map<String, dynamic>> hits) async {
    final out = <MediaTitle>[];
    final seen = <String>{};
    for (final hit in hits.take(12)) {
      final title = await _mapToTmdb(es(hit['title']), eInt(hit['year']));
      if (title == null) continue;
      final item = _titleOf(title);
      if (!seen.add(item.url)) continue;
      out.add(item);
    }
    return out;
  }

  /// Session cache of catalog-to-TMDB lookups (the same anime appears in
  /// several shelves and searches).
  static final Map<String, ETmdbTitle?> _mapCache = <String, ETmdbTitle?>{};

  static Future<ETmdbTitle?> _mapToTmdb(String rawTitle, int year) async {
    final wanted = rawTitle.trim().toLowerCase();
    if (wanted.isEmpty) return null;
    final cacheKey = '$wanted|$year';
    if (_mapCache.containsKey(cacheKey)) return _mapCache[cacheKey];
    final results = await eTmdbSearch(rawTitle);
    ETmdbTitle? best;
    var bestScore = -1;
    for (final item in results) {
      var score = 0;
      final name = item.name.toLowerCase();
      if (name == wanted) {
        score += 4;
      } else if (name.contains(wanted) || wanted.contains(name)) {
        score += 2;
      }
      final itemYear = int.tryParse(item.year) ?? 0;
      if (year > 0 && itemYear > 0 && (itemYear - year).abs() <= 1) score += 3;
      if (item.type == 'tv') score += 1;
      if (score > bestScore) {
        bestScore = score;
        best = item;
      }
    }
    final found = bestScore > 0 ? best : null;
    if (_mapCache.length >= 300) _mapCache.clear();
    _mapCache[cacheKey] = found;
    return found;
  }

  @override
  Future<TitleDetails> load(MediaTitle title) async {
    var target = title;
    if (title.url.startsWith('nm://')) {
      // A NetMirror card: resolve it to a TMDB title (the id the sources
      // stream for) before loading, so playback uses the existing flow.
      final mapped = await _mapToTmdb(_bareName(title.name), _titleYear(title.name));
      if (mapped == null) return const TitleDetails(entries: []);
      target = _titleOf(mapped);
    }
    final t = ETmdbTitle.fromUrl(target.url,
        name: target.name, poster: target.posterUrl);
    if (t == null) {
      return const TitleDetails(entries: []);
    }
    final details = await eTmdbDetails(t);
    final entries = <Entry>[];
    if (t.type == 'movie') {
      entries.add(Entry(
          name: 'Play · Movie', subtitle: name, data: 'movie|${t.id}|0|0'));
    } else {
      final episodes = await eTmdbEpisodes(t.id);
      for (final episode in episodes) {
        entries.add(Entry(
          name: episode.label,
          subtitle: episode.airDate,
          data: episode.data(t.id, 'tv'),
        ));
      }
      if (entries.isEmpty) {
        entries.add(Entry(name: 'Play · S1E1', subtitle: name, data: 'tv|${t.id}|1|1'));
      }
    }
    final posterPath = es(details['poster_path']);
    final date = es(details['release_date']).isNotEmpty
        ? es(details['release_date'])
        : es(details['first_air_date']);
    final vote = details['vote_average'];
    final tags = <String>[
      for (final genre in eMapList(details['genres'])) es(genre['name'])
    ];
    return TitleDetails(
      description: es(details['overview']),
      posterUrl: posterPath.isEmpty ? title.posterUrl : '$kTmdbImage$posterPath',
      type: t.type == 'tv' ? 'TV' : 'Movie',
      year: date.length >= 4 ? date.substring(0, 4) : '',
      score: vote is num && vote > 0 ? vote.toStringAsFixed(1) : '',
      status: es(details['status']),
      tags: tags,
      entries: entries,
    );
  }

  @override
  Future<StreamLinks?> loadLinks(MediaTitle title, Entry entry) =>
      _resolveLinks(title, entry, firstOnly: false);

  @override
  Future<StreamLinks?> loadFirstLink(MediaTitle title, Entry entry) =>
      _resolveLinks(title, entry, firstOnly: true);

  Future<StreamLinks?> _resolveLinks(MediaTitle title, Entry entry,
      {required bool firstOnly}) async {
    final parts = entry.data.split('|');
    if (parts.length < 4) return null;
    final type = parts[0] == 'tv' ? 'tv' : 'movie';
    final tmdbId = parts[1];
    final season = int.tryParse(parts[2]) ?? 0;
    final episode = int.tryParse(parts[3]) ?? 0;
    if (tmdbId.isEmpty) return null;
    final query = EQuery(
      tmdbId: tmdbId,
      mediaType: type,
      season: season,
      episode: episode,
      title: title.name,
    );
    final cacheKey = '$id|${entry.data}';
    final cached = _streamCache[cacheKey];
    final cachedAt = _streamCacheAt[cacheKey];
    if (cached != null &&
        cachedAt != null &&
        DateTime.now().difference(cachedAt) < _streamCacheTtl) {
      ePushSources(cached,
          subtitles: <ESubtitle>[
            for (final stream in cached) ...stream.subtitles,
          ],
          tag: entry.data,
          done: 1,
          total: 1);
      return _linksFor(cached);
    }
    final all = <EStream>[];
    // Every source is pulled - nothing stops early - but only a few at a
    // time: the interpreter shares the UI isolate with the app, so
    // unbounded concurrency freezes it. Each hit is pushed to the player as
    // soon as it arrives, with the progress count, so it can start playing on
    // the first one and show how much is left.
    final attempted = <String>{};
    final pages = <String>[];
    final total = sources.length;
    var completed = 0;
    // Network-bound: several sources in flight at once finishes much sooner.
    // The interpreter shares the UI isolate, so it is still bounded and
    // yields between sources.
    const concurrency = 6;
    var next = 0;
    // Set once a source resolved: a download does not need the rest.
    var stop = false;
    Future<void> worker() async {
      while (true) {
        if (stop) return;
        final index = next++;
        if (index >= sources.length) return;
        var found = const <EStream>[];
        try {
          // Bound each source: a hanging site must not hold the shared
          // interpreter (and the app's UI isolate) hostage.
          found = await Future.any<List<EStream>>(<Future<List<EStream>>>[
            sources[index].streams(query),
            Future<List<EStream>>.delayed(
                const Duration(seconds: 25), () => const <EStream>[]),
          ]);
          completed++;
          if (found.isNotEmpty) {
            // A stream without a label is named after its source, so the
            // Sources dialog reads like "AniZone • Varyg" for every entry.
            final sourceName = sources[index].name;
            final labeled = <EStream>[
              for (final stream in found)
                stream.label.isEmpty
                    ? EStream(
                        url: stream.url,
                        label: sourceName,
                        quality: stream.quality,
                        height: stream.height,
                        headers: stream.headers,
                        subtitles: stream.subtitles)
                    : stream,
            ];
            all.addAll(labeled);
            ePushSources(labeled,
                subtitles: <ESubtitle>[
                  for (final stream in labeled) ...stream.subtitles,
                ],
                tag: entry.data,
                done: completed,
                total: total);
            if (firstOnly) {
              stop = true;
              return;
            }
            for (final stream in labeled) {
              final page = stream.url;
              if (!page.startsWith('https://')) continue;
              if (_directMediaUrl.hasMatch(page.split('?').first)) continue;
              if (pages.length >= 40) break;
              if (attempted.add(page)) pages.add(page);
            }
          }
        } catch (_) {
          completed++;
        }
        // Let the app's event loop draw frames between sources: the
        // interpreter shares the UI isolate, so a tight loop stutters. A
        // runtime without timers just keeps going.
        try {
          await Future<void>.delayed(const Duration(milliseconds: 1));
        } catch (_) {}
      }
    }

    await Future.wait(<Future<void>>[
      for (var i = 0; i < concurrency; i++) worker(),
    ]);
    // Then the host pages are resolved by the native extractors in one host
    // call (the host runs them a few at a time), still pushing as they
    // arrive: the player is already playing by now and keeps getting the
    // rest of the list. A download already has its first stream.
    if (!firstOnly && pages.isNotEmpty) {
      try {
        final resolved = await hostExtractMediaAll(pages);
        for (final media in resolved) {
          final links = media['links'];
          if (links is! List) continue;
          final extra = <EStream>[];
          for (final link in links) {
            if (link is! Map) continue;
            final linkUrl = (link['url'] ?? '').toString();
            if (linkUrl.isEmpty) continue;
            final headers = <String, String>{};
            final rawHeaders = link['headers'];
            if (rawHeaders is Map) {
              for (final header in rawHeaders.entries) {
                headers['${header.key}'] = '${header.value}';
              }
            }
            final rawQuality = link['quality'];
            final quality = rawQuality is num ? rawQuality.toInt() : 0;
            final label = (link['name'] ?? link['source'] ?? '').toString();
            extra.add(EStream(
              url: linkUrl,
              label: label.isEmpty ? 'Extractor' : label,
              quality: quality > 0 ? '${quality}p' : '',
              height: quality,
              headers: headers,
            ));
          }
          if (extra.isEmpty) continue;
          all.addAll(extra);
          ePushSources(extra, tag: entry.data, done: completed, total: total);
        }
      } catch (_) {}
    }
    final ordered = eSortStreams(eDedupe(all));
    if (ordered.isEmpty) return null;
    // Keep the result for a few minutes: reopening the episode or retrying
    // the source list is then instant.
    _streamCache[cacheKey] = ordered;
    _streamCacheAt[cacheKey] = DateTime.now();
    return _linksFor(ordered);
  }

  /// The StreamLinks payload for already ordered streams.
  StreamLinks _linksFor(List<EStream> ordered) {
    final best = ordered.first;
    return StreamLinks(
      videoUrl: best.url,
      subtitleUrl: best.subtitles.isEmpty ? null : best.subtitles.first.url,
      headers: best.headers,
      sources: [
        for (final stream in ordered)
          <String, dynamic>{
            'url': stream.url,
            'label': stream.label.isEmpty ? name : stream.label,
            'quality': eQualityOf(stream.quality),
            'headers': stream.headers,
          }
      ],
      subtitles: [
        for (final subtitle in best.subtitles)
          <String, dynamic>{
            'url': subtitle.url,
            'label': subtitle.label,
            'headers': <String, String>{},
          }
      ],
    );
  }
}

/// A URL that already points at a media file (nothing to extract).
final RegExp _directMediaUrl = RegExp(
    r'\.(?:mp4|mkv|webm|m3u8|mpd|avi|mov|ts|m4v|flv|wmv|mp3|m4a|aac|ogg|zip|txt)$',
    caseSensitive: false);

/// Every provider this extension ships: the five public video sites, the
/// NewGen aggregate split by type (each entry reads its own shelves and
/// search hits, all sharing the same Eclipsia sources) and LiveSports.
///
/// NewGen is split like Eclipsia's own extension registers a provider per
/// catalog: the provider sheet lists Movies, TV Shows, Anime, Korean Drama and
/// Streaming platforms separately instead of one bundled entry.
final List<Provider> kProviders = [
  YouTubeProvider(),
  DailymotionProvider(),
  InternetArchiveProvider(),
  InvidiousProvider(),
  TwitchProvider(),
  EclipsiaProvider(
    id: 'eclipsia_movies',
    name: 'NewGen Movies',
    mediaType: 'Movie',
    description: 'Movies from every NewGen source',
    siteUrl: 'https://github.com/bytarchlabs',
  ),
  EclipsiaProvider(
    id: 'eclipsia_tv',
    name: 'NewGen TV Shows',
    mediaType: 'TV',
    description: 'TV shows from every NewGen source',
    siteUrl: 'https://github.com/bytarchlabs',
  ),
  EclipsiaProvider(
    id: 'eclipsia_anime',
    name: 'NewGen Anime',
    mediaType: 'Anime',
    description: 'Anime from the NewGen sources, Kitsu and AniList',
    siteUrl: 'https://github.com/bytarchlabs',
  ),
  EclipsiaProvider(
    id: 'eclipsia_kdrama',
    name: 'NewGen Korean Drama',
    category: 'Korean Drama',
    description: 'Korean drama from the NewGen sources',
    siteUrl: 'https://github.com/bytarchlabs',
  ),
  EclipsiaProvider(
    id: 'eclipsia_streaming',
    name: 'NewGen Streaming',
    category: 'Streaming',
    description: 'Netflix, Disney+ Hotstar and the other streaming platforms',
    siteUrl: 'https://github.com/bytarchlabs',
  ),
  LivesportsProvider(),
  AniKotoProvider(),
  PpvProvider(),
  WatchDramaProvider(),
  OnShortProvider(),
  NartoProvider(),
  DramaFrenProvider(),
  HotPlotProvider(),
  TvGardenProvider(),
  CineStreamProvider(),
];

/// Provider names for the provider selector.
final List<String> kProviderNames = [for (final p in kProviders) p.name];

Provider? providerById(String id) {
  for (final p in kProviders) {
    if (p.id == id) return p;
  }
  return null;
}
