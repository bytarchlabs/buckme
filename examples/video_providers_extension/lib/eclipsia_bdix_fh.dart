// FlixHub FTP, ported from the Eclipsia CloudStream source `bdix-fh.js`.
//
// Slugifies the TMDB title, opens the site's watch page (retrying the `-1`
// mirror), then reads stream urls from the embedded player attributes, media
// links and any media url in the markup. TV titles walk the episode sidebar
// to the matching episode before doing the same.

import 'eclipsia_framework.dart';

class BdixFhSource extends ESiteSource {
  @override
  String get id => 'bdix-fh';

  @override
  String get name => 'FlixHub FTP';

  @override
  String get siteUrl => 'https://flixhub.net';

  static const String _base = 'https://flixhub.net';
  static const String _userAgent =
      'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 '
      '(KHTML, like Gecko) Chrome/157.0.0.0 Safari/537.36';

  static const Map<String, String> _headers = <String, String>{
    'User-Agent': _userAgent,
    'Referer': '$_base/',
    'Accept': 'text/html,application/xhtml+xml,application/xml;q=0.9,*/*;q=0.8',
  };

  @override
  Future<List<EStream>> streams(EQuery query) => guard(() async {
        final mediaType = _mediaType(query.mediaType);
        if (!_validQuery(query, mediaType)) return const <EStream>[];
        final title = await _tmdbTitle(query, mediaType);
        final slug = title.isEmpty ? '' : _toSlug(title);
        if (slug.isEmpty) return const <EStream>[];
        final html = await _resolveWatchPage(slug, mediaType);
        if (html.isEmpty) return const <EStream>[];
        if (mediaType == 'movie') {
          return _buildStreamEntries(_extractStreamUrls(html));
        }
        return _episodeStreams(html, query);
      });

  static String _mediaType(String raw) {
    var mediaType = raw.toLowerCase().trim();
    if (mediaType == 'series' || mediaType == 'show' || mediaType == 'other') {
      mediaType = 'tv';
    }
    return mediaType;
  }

  static bool _validQuery(EQuery query, String mediaType) {
    if (!RegExp(r'^\d+$').hasMatch(query.tmdbId)) return false;
    if (mediaType != 'movie' && mediaType != 'tv') return false;
    if (mediaType == 'tv' && (query.season <= 0 || query.episode <= 0)) {
      return false;
    }
    return true;
  }

  static Future<String> _fetchHtml(String url) =>
      eFetch(url, headers: _headers);

  static Future<String> _tmdbTitle(EQuery query, String mediaType) async {
    final isTv = mediaType == 'tv';
    final data = await eTmdb('/${isTv ? 'tv' : 'movie'}/${query.tmdbId}');
    return isTv ? es(data['name']) : es(data['title']);
  }

  static String _toSlug(String title) => title
      .toLowerCase()
      .replaceAll("'", '')
      .replaceAll(RegExp(r'[^a-z0-9]+'), '-')
      .replaceAll(RegExp(r'^-+|-+$'), '');

  /// Tries the watch page and its `-1` mirror; only a page with a player counts.
  static Future<String> _resolveWatchPage(String slug, String mediaType) async {
    final segment = mediaType == 'tv' ? 'series' : 'movie';
    final urls = <String>[
      '$_base/watch/$segment/$slug',
      '$_base/watch/$segment/$slug-1',
    ];
    for (final url in urls) {
      final page = await _fetchHtml(url);
      if (page.isNotEmpty && page.contains('theaterPlayer')) return page;
    }
    return '';
  }

  static Future<List<EStream>> _episodeStreams(
      String html, EQuery query) async {
    final episodes = _parseEpisodeList(html);
    _Episode? target;
    for (final episode in episodes) {
      if (episode.season == query.season && episode.episode == query.episode) {
        target = episode;
        break;
      }
    }
    if (target == null) return const <EStream>[];
    final episodeHtml = await _fetchHtml(target.watchUrl);
    if (episodeHtml.isEmpty) return const <EStream>[];
    return _buildStreamEntries(_extractStreamUrls(episodeHtml));
  }

  static List<EStream> _buildStreamEntries(List<String> urls) {
    final seen = <String>{};
    final entries = <EStream>[];
    for (final url in urls) {
      if (entries.length >= 2) break;
      if (url.isEmpty || !seen.add(url)) continue;
      final quality = _qualityOf(url);
      final label = 'FlixHub FTP \u2022 $quality';
      entries.add(EStream(
        url: url,
        label: label,
        quality: quality,
        headers: <String, String>{
          'User-Agent': _userAgent,
          'Referer': '$_base/',
        },
      ));
    }
    return entries;
  }

  static String _qualityOf(String url) {
    final s = url.toLowerCase();
    if (s.contains('4k') || s.contains('2160')) return '2160p';
    if (s.contains('1440')) return '1440p';
    if (s.contains('1080')) return '1080p';
    if (s.contains('720')) return '720p';
    if (s.contains('480')) return '480p';
    if (s.contains('360')) return '360p';
    return 'auto';
  }

  static List<String> _extractStreamUrls(String html) {
    final tags = _Page(html).tags;
    final visited = <String>{};
    final results = <String>[];

    void collect(String? rawUrl) {
      final url = (rawUrl ?? '').trim();
      if (url.isNotEmpty && url.startsWith('http') && visited.add(url)) {
        results.add(url);
      }
    }

    for (final tag in tags) {
      if (tag.attrs['id'] == 'theaterPlayer') {
        collect(tag.attrs['data-stream-url']);
        break;
      }
    }
    for (final tag in tags) {
      if (tag.attrs.containsKey('data-download-url')) {
        collect(tag.attrs['data-download-url']);
        break;
      }
    }
    for (final tag in tags) {
      if (tag.name == 'source' && tag.attrs.containsKey('src')) {
        collect(tag.attrs['src']);
      }
    }
    for (final tag in tags) {
      final href = tag.attrs['href'];
      if (tag.name == 'a' && href != null && href.contains('/stream/')) {
        collect(href.startsWith('http') ? href : '$_base$href');
      }
    }

    final pattern = RegExp(
        r'''https?://[^\s"'<>\\]+\.(?:mp4|mkv|m3u8|webm|m4v)(?:\?[^\s"'<>\\]*)?''',
        caseSensitive: false);
    for (final match in pattern.allMatches(html)) {
      collect(match.group(0));
    }
    return results;
  }

  static List<_Episode> _parseEpisodeList(String html) {
    final page = _Page(html);
    final episodes = _cardEpisodes(page);
    return episodes.isNotEmpty ? episodes : _linkEpisodes(page);
  }

  /// Episodes listed as `article.player-sidebar-card` blocks with a season.
  static List<_Episode> _cardEpisodes(_Page page) {
    final episodes = <_Episode>[];
    final visited = <String>{};
    final tags = page.tags;
    for (final card in tags) {
      if (card.name != 'article' || !_hasClass(card, 'player-sidebar-card')) {
        continue;
      }
      final rawSeason = card.attrs['data-season-number'];
      if (rawSeason == null) continue;
      final seasonNumber = eInt(rawSeason);
      if (seasonNumber == 0) continue;

      var regionEnd = _closeOf(page.lower, 'article', card.end);
      if (regionEnd < 0) regionEnd = page.html.length;

      _Tag? anchor;
      var titleText = '';
      for (final tag in tags) {
        if (tag.start < card.end || tag.start >= regionEnd) continue;
        if (anchor == null && _isEpisodeLink(tag)) anchor = tag;
        if (_hasClass(tag, 'player-sidebar-card-title')) {
          titleText += _innerText(page.html, page.lower, tag);
        }
      }
      final href = anchor?.attrs['href'] ?? '';
      if (href.isEmpty) continue;

      final slug = _episodeSlug(href);
      if (slug.isEmpty || !visited.add(slug)) continue;

      final trimmed = titleText.trim();
      final match = RegExp(r'^E(\d+)', caseSensitive: false)
              .firstMatch(trimmed) ??
          RegExp(r'(\d+)').firstMatch(trimmed);
      var count = 0;
      for (final episode in episodes) {
        if (episode.season == seasonNumber) count++;
      }
      episodes.add(_Episode(
        seasonNumber,
        match == null ? count + 1 : eInt(match.group(1)),
        _absolute(href),
      ));
    }
    return episodes;
  }

  /// Fallback for pages that only list plain `/watch/episode/` anchors.
  static List<_Episode> _linkEpisodes(_Page page) {
    final episodes = <_Episode>[];
    final visited = <String>{};
    var index = 0;
    for (final tag in page.tags) {
      final href = tag.attrs['href'];
      if (tag.name != 'a' ||
          href == null ||
          !href.contains('/watch/episode/')) {
        continue;
      }
      final position = index++;
      final slug = _episodeSlug(href);
      if (slug.isEmpty || !visited.add(slug)) continue;
      final match =
          RegExp(r'(\d+)').firstMatch(_innerText(page.html, page.lower, tag));
      episodes.add(_Episode(
        1,
        match == null ? position + 1 : eInt(match.group(1)),
        _absolute(href),
      ));
    }
    return episodes;
  }

  static bool _isEpisodeLink(_Tag tag) {
    if (tag.name != 'a') return false;
    final href = tag.attrs['href'];
    return _hasClass(tag, 'player-sidebar-card-link') ||
        (href != null && href.contains('/watch/episode/'));
  }

  static String _episodeSlug(String href) {
    final parts = href.split('/episode/');
    if (parts.length < 2) return '';
    return parts[1].split('?')[0].split('#')[0];
  }

  static String _absolute(String href) =>
      href.startsWith('http') ? href : '$_base$href';

  static bool _hasClass(_Tag tag, String className) {
    final list = es(tag.attrs['class']).split(RegExp(r'\s+'));
    return list.contains(className);
  }
}

// ---- a tiny tag scanner ----
//
// The provider only needs tag names, attributes and where each tag starts and
// ends, so this parses the markup into a flat list instead of a full tree.

bool _isSpace(String ch) =>
    ch == ' ' || ch == '\t' || ch == '\r' || ch == '\n' || ch == '\f';

const Map<String, String> _entities = <String, String>{
  'amp': '&',
  'lt': '<',
  'gt': '>',
  'quot': '"',
  'apos': "'",
  'nbsp': '\u00A0',
};

String _decodeEntities(String text) {
  return text.replaceAllMapped(
      RegExp(r'&(#x[0-9a-f]+|#\d+|[a-z]+);', caseSensitive: false), (match) {
    final body = match.group(1) ?? '';
    final low = body.toLowerCase();
    if (low.startsWith('#')) {
      final code = low.startsWith('#x')
          ? int.tryParse(low.substring(2), radix: 16)
          : int.tryParse(low.substring(1));
      if (code != null && code > 0 && code < 65536) {
        return String.fromCharCode(code);
      }
      return match.group(0) ?? '';
    }
    return _entities[low] ?? match.group(0) ?? '';
  });
}

class _Tag {
  _Tag(this.name, this.attrs, this.start, this.end);

  final String name;
  final Map<String, String> attrs;
  final int start;
  final int end;
}

class _AttrRead {
  _AttrRead(this.attrs, this.end);

  final Map<String, String> attrs;
  final int end;
}

class _Page {
  _Page(this.html)
      : lower = html.toLowerCase(),
        tags = _scanTags(html, html.toLowerCase());

  final String html;
  final String lower;
  final List<_Tag> tags;
}

class _Episode {
  _Episode(this.season, this.episode, this.watchUrl);

  final int season;
  final int episode;
  final String watchUrl;
}

_AttrRead _readAttributes(String html, int from) {
  final attrs = <String, String>{};
  final n = html.length;
  var j = from;
  const keyStops = '=> \t\r\n\f/';
  const valueStops = ' \t\r\n\f>';
  while (j < n) {
    final ch = html[j];
    if (ch == '>') {
      j++;
      break;
    }
    if (ch == '/' || _isSpace(ch)) {
      j++;
      continue;
    }
    var k = j;
    while (k < n && !keyStops.contains(html[k])) {
      k++;
    }
    final key = html.substring(j, k).toLowerCase();
    j = k;
    while (j < n && _isSpace(html[j])) {
      j++;
    }
    var value = '';
    if (j < n && html[j] == '=') {
      j++;
      while (j < n && _isSpace(html[j])) {
        j++;
      }
      final quote = j < n ? html[j] : '';
      if (quote == '"' || quote == "'") {
        var close = html.indexOf(quote, j + 1);
        if (close < 0) close = n;
        value = html.substring(j + 1, close);
        j = close + 1;
      } else {
        k = j;
        while (k < n && !valueStops.contains(html[k])) {
          k++;
        }
        value = html.substring(j, k);
        j = k;
      }
    }
    if (key.isNotEmpty && !attrs.containsKey(key)) {
      attrs[key] = _decodeEntities(value);
    }
  }
  return _AttrRead(attrs, j);
}

List<_Tag> _scanTags(String html, String lower) {
  final tags = <_Tag>[];
  final n = html.length;
  var i = 0;
  while (i < n) {
    final lt = html.indexOf('<', i);
    if (lt < 0) break;
    if (lt + 4 <= n && html.substring(lt, lt + 4) == '<!--') {
      final commentEnd = html.indexOf('-->', lt + 4);
      i = commentEnd < 0 ? n : commentEnd + 3;
      continue;
    }
    final next = lt + 1 < n ? html[lt + 1] : '';
    if (!RegExp(r'[a-zA-Z]').hasMatch(next)) {
      i = lt + 1;
      continue;
    }
    var j = lt + 1;
    while (j < n &&
        !_isSpace(html[j]) &&
        html[j] != '/' &&
        html[j] != '>') {
      j++;
    }
    final name = lower.substring(lt + 1, j);
    final read = _readAttributes(html, j);
    tags.add(_Tag(name, read.attrs, lt, read.end));
    i = read.end;
    if (name == 'script' ||
        name == 'style' ||
        name == 'textarea' ||
        name == 'title') {
      final rawEnd = lower.indexOf('</$name', i);
      i = rawEnd < 0 ? n : rawEnd;
    }
  }
  return tags;
}

/// Position of the matching close tag for [name], starting after [from].
int _closeOf(String lower, String name, int from) {
  final open = '<$name';
  final close = '</$name';
  var depth = 1;
  var pos = from;
  while (depth > 0) {
    final c = lower.indexOf(close, pos);
    if (c < 0) return -1;
    var o = lower.indexOf(open, pos);
    while (o >= 0 && o < c) {
      final after = o + open.length < lower.length ? lower[o + open.length] : '';
      if (RegExp(r'[\s/>]').hasMatch(after)) break;
      o = lower.indexOf(open, o + 1);
    }
    if (o >= 0 && o < c) {
      depth++;
      pos = o + open.length;
    } else {
      depth--;
      pos = c + close.length;
      if (depth == 0) return c;
    }
  }
  return -1;
}

String _innerText(String html, String lower, _Tag tag) {
  var end = _closeOf(lower, tag.name, tag.end);
  if (end < 0) end = html.length;
  return _decodeEntities(
      html.substring(tag.end, end).replaceAll(RegExp(r'<[^>]*>'), ''));
}
