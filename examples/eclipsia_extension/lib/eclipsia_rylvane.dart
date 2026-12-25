// WcoFlix, ported from the Eclipsia CloudStream source `rylvane.js`.
//
// Resolves a TMDB title (or a kitsu/anilist reference) to a catalog entry on
// wcoflix.tv, picks the matching episode, and reads the embed player's
// getvidlink JSON for the stream tokens.

import 'dart:convert';
import 'dart:math' as math;

import 'eclipsia_framework.dart';

class RylvaneSource extends ESiteSource {
  @override
  String get id => 'rylvane';

  @override
  String get name => 'Rylvane.';

  @override
  String get siteUrl => 'https://www.wcoflix.tv';

  static const String _base = 'https://www.wcoflix.tv';
  static const String _embed = 'https://embed.wcostream.com';
  static const String _tmdbApi = 'https://api.themoviedb.org/3';
  static const String _tmdbKey = '307b7b8ef035c6aa336900aef4e203bd';
  static const String _provider = 'WcoFlix';
  static const String _ua =
      'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 '
      '(KHTML, like Gecko) Chrome/157.0 Safari/537.36';

  static const List<_Quality> _qualities = <_Quality>[
    _Quality('1080p', <String>['fhd'], 'enable1080p'),
    _Quality('720p', <String>['hd'], 'enable720p'),
    _Quality('480p', <String>['enc', 'sd'], 'enable480p'),
    _Quality('360p', <String>['ld', 'low'], 'enable360p'),
  ];

  @override
  Future<List<EStream>> streams(EQuery query) => guard(() async {
        var mediaType = _mediaTypeOf(query.mediaType);
        var season = query.season;
        var episode = query.episode;
        final animeRef = _animeRefOf(query.tmdbId);
        if (animeRef != null) {
          mediaType = 'tv';
          season = 1;
          final refEpisodeText = animeRef.episode;
          if (eTruthy(refEpisodeText)) {
            episode = eInt(refEpisodeText);
          } else {
            episode = episode != 0 ? episode : 1;
          }
          if (episode < 1) return const <EStream>[];
        }
        if (animeRef == null &&
            !RegExp(r'^\d+$').hasMatch(query.tmdbId)) {
          return const <EStream>[];
        }
        if (mediaType != 'movie' && mediaType != 'tv') {
          return const <EStream>[];
        }
        if (mediaType == 'tv' && (season <= 0 || episode <= 0)) {
          return const <EStream>[];
        }
        final q = _Query(query.tmdbId, mediaType, season, episode);
        const set = _Settings();

        final lookups = <Future<List<dynamic>> Function()>[
          () => _fetchTmdbTitles(animeRef, q),
          () => _loadCatalog(),
        ];
        final replies = await eRunAll<List<dynamic>>(
            lookups, (raw) => (raw as Future<List<dynamic>> Function())());
        final titles = <String>[
          for (final raw in replies[0] ?? const <dynamic>[]) es(raw)
        ];
        final catalog = <_CatalogEntry>[
          for (final raw in replies[1] ?? const <dynamic>[])
            if (raw is _CatalogEntry) raw
        ];

        final matches = _findCatalogMatches(catalog, titles);
        final episodeGroups = await eRunAll<List<_Episode>>(
            matches, (raw) => _fetchEpisodes(raw as _CatalogEntry, q));
        final items =
            _uniqueBy(_flatten<_Episode>(episodeGroups), (item) => item.url);
        final streamGroups = await eRunAll<List<EStream>>(
            items, (raw) => _resolveStreams(raw as _Episode, set));
        final streams =
            _uniqueBy(_flatten<EStream>(streamGroups), (stream) => stream.url);

        final indexed = <MapEntry<int, EStream>>[
          for (var i = 0; i < streams.length; i++) MapEntry(i, streams[i])
        ];
        indexed.sort((a, b) {
          final byWeight =
              _resWeight(b.value.quality) - _resWeight(a.value.quality);
          return byWeight != 0 ? byWeight : a.key - b.key;
        });
        return [for (final entry in indexed) entry.value];
      });

  // ---- titles ----

  /// The TMDB title plus its alternative titles, normalized for matching.
  /// For a kitsu/anilist id the anime's own titles are used instead.
  Future<List<dynamic>> _fetchTmdbTitles(_AnimeRef? animeRef, _Query q) async {
    if (animeRef != null) {
      final info = await _fetchAnimeInfo(animeRef);
      if (info == null) return <dynamic>[];
      if (info['isMovie'] == true) q.mediaType = 'movie';
      final out = <String>[];
      for (final raw in eList(info['titles'])) {
        final title = _normalizeTitle(raw);
        if (title.isNotEmpty && !out.contains(title)) out.add(title);
      }
      return out;
    }
    final endpoint = q.mediaType == 'movie' ? 'movie' : 'tv';
    final url = '$_tmdbApi/$endpoint/${q.id}'
        '?api_key=$_tmdbKey&append_to_response=alternative_titles';
    final data = await _fetchJson(url);
    final details = eMap(data);
    if (details.isEmpty) return <dynamic>[];
    final alternatives = eMap(details['alternative_titles']);
    final altList =
        _jsOr(_jsOr(alternatives['titles'], alternatives['results']),
            const <dynamic>[]);
    final alternativeTitles = <dynamic>[
      for (final raw in eList(altList).take(15)) eMap(raw)['title']
    ];
    final candidates = <dynamic>[
      details['title'],
      details['name'],
      details['original_title'],
      details['original_name'],
      ...alternativeTitles,
    ];
    final out = <String>[];
    for (final raw in candidates) {
      final title = _normalizeTitle(raw);
      if (title.isNotEmpty && !out.contains(title)) out.add(title);
    }
    return out;
  }

  /// Kitsu or AniList metadata for an anime reference, or null.
  Future<Map<String, dynamic>?> _fetchAnimeInfo(_AnimeRef ref) async {
    if (ref.source == 'anilist') {
      final data = await ePostJson(
        'https://graphql.anilist.co',
        <String, dynamic>{
          'query':
              'query(\$id:Int){Media(id:\$id,type:ANIME){id format startDate{year} synonyms title{romaji english native}}}',
          'variables': <String, dynamic>{'id': eInt(ref.id)},
        },
        headers: <String, String>{
          'Content-Type': 'application/json',
          'Accept': 'application/json',
        },
      );
      final media = eMap(eMap(eMap(data)['data'])['Media']);
      if (media.isEmpty) return null;
      final names = eMap(media['title']);
      final titles = <String>[];
      for (final raw in <dynamic>[
        names['english'],
        names['romaji'],
        ...eList(media['synonyms']),
        names['native'],
      ]) {
        final title = es(raw);
        if (title.isNotEmpty && !titles.contains(title)) titles.add(title);
      }
      final kept = titles.take(8).toList();
      if (kept.isEmpty) return null;
      final startDate = eMap(media['startDate']);
      final year = eTruthy(media['startDate']) ? eInt(startDate['year']) : 0;
      return <String, dynamic>{
        'name': kept[0],
        'titles': kept,
        'year': year == 0 ? null : year,
        'anilistId': es(media['id']),
        'isMovie': eLower(media['format']).toUpperCase() == 'MOVIE',
      };
    }
    final data = await _fetchJson(
        'https://kitsu.io/api/edge/anime/${ref.id}?include=mappings',
        headers: <String, String>{'Accept': 'application/vnd.api+json'});
    final attributes = eMap(eMap(eMap(data)['data'])['attributes']);
    if (attributes.isEmpty) return null;
    final map = eMap(attributes['titles']);
    final titles = <String>[];
    for (final raw in <dynamic>[
      map['en'],
      map['en_us'],
      attributes['canonicalTitle'],
      map['en_jp'],
      map['ja_jp'],
      ...eList(attributes['abbreviatedTitles']),
    ]) {
      final title = es(raw);
      if (title.isNotEmpty && !titles.contains(title)) titles.add(title);
    }
    final kept = titles.take(8).toList();
    if (kept.isEmpty) return null;
    final mappings = <Map<String, dynamic>>[];
    for (final raw in eList(eMap(data)['included'])) {
      final item = eMap(raw);
      if (item['attributes'] is! Map) continue;
      if (es(eMap(item['attributes'])['externalSite']) == 'anilist/anime') {
        mappings.add(item);
      }
    }
    final startYear = eInt(eSlice(es(attributes['startDate']), 0, 4));
    return <String, dynamic>{
      'name': kept[0],
      'titles': kept,
      'year': startYear == 0 ? null : startYear,
      'anilistId': mappings.isEmpty
          ? null
          : es(eMap(mappings[0]['attributes'])['externalId']),
      'isMovie': eLower(attributes['subtype']) == 'movie',
    };
  }

  // ---- catalog ----

  Future<List<dynamic>> _loadCatalog() async {
    final replies = await eRunAll<List<_CatalogEntry>>(
      <String>['/subbed-anime-list', '/dubbed-anime-list', '/cartoon-list'],
      (raw) async {
        final html = await _fetchText('$_base${es(raw)}');
        return html == null
            ? const <_CatalogEntry>[]
            : _parseCatalogPage(html);
      },
    );
    return _flatten<_CatalogEntry>(replies);
  }

  static List<_CatalogEntry> _parseCatalogPage(String html) {
    final source = html.replaceAll(RegExp(r'\\n'), ' ');
    final linkPattern = RegExp(
        r'<li[^>]*>\s*<a\s+href="(/anime/[^"]+)"(?:[^>]*?\btitle="([^"]*)")?[^>]*>([^<]{0,120})</a>',
        caseSensitive: false);
    final entries = <_CatalogEntry>[];
    final seenPaths = <String>{};
    for (final match in linkPattern.allMatches(source)) {
      final rawTitle =
          eTruthy(match.group(2)) ? match.group(2) : match.group(3);
      final title = _decodeEntities(es(rawTitle)).trim();
      final path = match.group(1) ?? '';
      if (title.isNotEmpty && seenPaths.add(path)) {
        entries.add(_CatalogEntry(_normalizeTitle(title), '$_base$path'));
      }
    }
    return entries;
  }

  /// Catalog entries whose normalized title matches one of [titles], best
  /// first, at most four (all sharing the top score).
  static List<_CatalogEntry> _findCatalogMatches(
      List<_CatalogEntry> catalog, List<String> titles) {
    final scored = <_Scored>[];
    for (var i = 0; i < catalog.length; i++) {
      final entry = catalog[i];
      final name = entry.normalizedTitle;
      var score = 0;
      for (final title in titles) {
        if (name == title) {
          score = 100;
          break;
        }
        final isPrefixMatch = title.length >= 5 &&
            name.length >= 5 &&
            (name.startsWith(title) || title.startsWith(name));
        if (isPrefixMatch) {
          final lengthRatio =
              math.min(name.length, title.length) / math.max(name.length, title.length);
          score = math.max(score, 50 + (lengthRatio * 40).round());
        }
      }
      if (score >= 60) scored.add(_Scored(entry, score, i));
    }
    scored.sort((a, b) {
      final byScore = b.score - a.score;
      return byScore != 0 ? byScore : a.index - b.index;
    });
    if (scored.isEmpty) return const <_CatalogEntry>[];
    final top = scored.first.score;
    return [
      for (final item in scored.take(4))
        if (item.score == top) item.entry
    ];
  }

  // ---- episodes ----

  static List<_Episode> _parseEpisodeLinks(String html) {
    final linkPattern = RegExp(
        r'<a\s+href="(/[^"]*?-episode-(\d+)[^"]*)"[^>]*class="dark-episode-item"[^>]*>',
        caseSensitive: false);
    final episodes = <_Episode>[];
    final seenPaths = <String>{};
    for (final match in linkPattern.allMatches(html)) {
      final tag = match.group(0) ?? '';
      final path = match.group(1) ?? '';
      final number = eInt(match.group(2));
      if (!seenPaths.contains(path) && number != 0) {
        seenPaths.add(path);
        final dataLang = RegExp(r'data-lang="(sub|dub)"', caseSensitive: false)
            .firstMatch(tag);
        final seasonMatch = RegExp(r'-season-(\d+)-episode-', caseSensitive: false)
            .firstMatch(path);
        String? language;
        if (dataLang != null) {
          language = eLower(dataLang.group(1));
        } else if (RegExp(r'english-dubbed', caseSensitive: false)
            .hasMatch(path)) {
          language = 'dub';
        } else if (RegExp(r'english-subbed', caseSensitive: false)
            .hasMatch(path)) {
          language = 'sub';
        }
        episodes.add(_Episode(
          url: '$_base$path',
          number: number,
          season: seasonMatch == null ? null : eInt(seasonMatch.group(1)),
          language: language,
        ));
      }
    }
    return episodes;
  }

  /// Episodes matching the query: for a movie the first episode number, for a
  /// show the requested episode (and season when the links carry seasons).
  static List<_Episode> _selectEpisodes(List<_Episode> episodes, _Query q) {
    if (q.mediaType == 'movie') {
      int? firstNumber;
      for (final item in episodes) {
        if (firstNumber == null || item.number < firstNumber) {
          firstNumber = item.number;
        }
      }
      return [
        for (final item in episodes)
          if (item.number == firstNumber) item
      ];
    }
    var hasSeasons = false;
    for (final item in episodes) {
      if (item.season != null) hasSeasons = true;
    }
    final targetEpisode = q.episode != 0 ? q.episode : 1;
    final targetSeason = q.season != 0 ? q.season : 1;
    return [
      for (final item in episodes)
        if (item.number == targetEpisode &&
            (!hasSeasons || (item.season ?? 1) == targetSeason))
          item
    ];
  }

  Future<List<_Episode>> _fetchEpisodes(_CatalogEntry match, _Query q) async {
    try {
      final html = await _fetchText(match.url);
      if (html == null) return const <_Episode>[];
      return _selectEpisodes(_parseEpisodeLinks(html), q);
    } catch (_) {
      return const <_Episode>[];
    }
  }

  // ---- streams ----

  Future<List<EStream>> _resolveStreams(_Episode item, _Settings set) async {
    try {
      final episodePage = await _fetchText(item.url, referer: '$_base/');
      if (episodePage == null) return const <EStream>[];
      final iframe = RegExp(
              r'<iframe[^>]+src="(https?://embed\.wcostream\.com/inc/embed/index\.php\?[^"]+)"',
              caseSensitive: false)
          .firstMatch(episodePage);
      String? embedQuery;
      if (iframe != null) {
        final parts = _decodeEntities(es(iframe.group(1))).split('?');
        embedQuery = parts.length > 1 ? parts[1] : null;
      }
      if (!eTruthy(embedQuery)) return const <EStream>[];

      final playerUrl = '$_embed/inc/embed/video-js.php?$embedQuery';
      final playerPage = await _fetchText(playerUrl, referer: item.url);
      if (playerPage == null) return const <EStream>[];
      final resolver =
          RegExp(r'"(\/inc\/embed\/getvidlink\.php\?[^"]+)"').firstMatch(playerPage);
      if (resolver == null) return const <EStream>[];

      final resolverUrl = '$_embed${_decodeEntities(es(resolver.group(1)))}';
      final resolverBody = await _fetchText(resolverUrl,
          referer: playerUrl,
          extraHeaders: <String, String>{
            'X-Requested-With': 'XMLHttpRequest',
          });
      if (resolverBody == null) return const <EStream>[];
      final links = jsonDecode(resolverBody);
      if (links is! Map || !eTruthy(links['server'])) return const <EStream>[];
      return _buildStreams(links, item, playerUrl, set);
    } catch (_) {
      return const <EStream>[];
    }
  }

  static List<EStream> _buildStreams(
      Map links, _Episode item, String playerUrl, _Settings set) {
    final streams = <EStream>[];
    final server = es(links['server']).replaceFirst(RegExp(r'/$'), '');
    final baseLabel = '$_provider${_languageOf(item.language)}';
    final seenTokens = <String>{};
    var knownFound = false;
    for (final quality in _qualities) {
      final token = _pickToken(links, quality.keys);
      if (!eTruthy(token)) continue;
      knownFound = true;
      if (!set.enabled(quality.setting) || !seenTokens.add(es(token))) {
        continue;
      }
      streams.add(EStream(
        url: '$server/getvid?evid=${es(token)}',
        label: baseLabel,
        quality: quality.label,
        headers: <String, String>{'User-Agent': _ua, 'Referer': playerUrl},
      ));
    }
    if (!knownFound) {
      for (final entry in links.entries) {
        final key = es(entry.key);
        if (key == 'server' || key == 'cdn') continue;
        final value = entry.value;
        if (value is! String || value.isEmpty) continue;
        streams.add(EStream(
          url: '$server/getvid?evid=$value',
          label: baseLabel,
          quality: 'Auto',
          headers: <String, String>{'User-Agent': _ua, 'Referer': playerUrl},
        ));
        break;
      }
    }
    return streams;
  }

  static dynamic _pickToken(Map links, List<String> keys) {
    for (final key in keys) {
      final value = links[key];
      if (eTruthy(value)) return value;
    }
    return null;
  }

  static String _languageOf(String? code) {
    if (code == 'dub') return ' \u2022 English';
    if (code == 'sub') return ' \u2022 Japanese';
    return '';
  }

  static int _resWeight(Object? quality) {
    final q = es(quality).toUpperCase();
    if (q == '1080P') return 4;
    if (q == '720P') return 3;
    if (q == '480P') return 2;
    if (q == '360P') return 1;
    return 0;
  }

  // ---- http ----

  /// A page as text, or null when the request failed or was not 2xx.
  static Future<String?> _fetchText(String url,
      {String? referer, Map<String, String>? extraHeaders}) async {
    final headers = <String, String>{
      'User-Agent': _ua,
      'Referer': eTruthy(referer) ? referer! : '$_base/',
    };
    if (extraHeaders != null) headers.addAll(extraHeaders);
    final response = await eHttp(url, headers: headers);
    if (response.isEmpty || !_ok(response)) return null;
    return eHttpBody(response);
  }

  /// A JSON document, or null when the request failed or was not 2xx.
  static Future<dynamic> _fetchJson(String url,
      {Map<String, String>? headers}) async {
    final response = await eHttp(url, headers: headers);
    if (response.isEmpty || !_ok(response)) return null;
    final body = eHttpBody(response);
    if (body.trim().isEmpty) return null;
    try {
      return jsonDecode(body);
    } catch (_) {
      return null;
    }
  }

  static bool _ok(Map<String, dynamic> response) {
    final status = eInt(response['status']);
    return status >= 200 && status < 300;
  }

  // ---- text ----

  static String _decodeEntities(String text) => text
      .replaceAll('&amp;', '&')
      .replaceAll('&quot;', '"')
      .replaceAll(RegExp(r'&#039;|&#39;'), "'")
      .replaceAll('&lt;', '<')
      .replaceAll('&gt;', '>');

  static String _normalizeTitle(Object? raw) {
    var text = _decodeEntities(es(raw)).toLowerCase();
    text = text.replaceAll(RegExp(r'\(.*?\)'), ' ');
    text = text.replaceAll(RegExp(r'\b(english\s+)?(subbed|dubbed)\b'), ' ');
    text = text.replaceAll('&', ' and ');
    text = text.replaceAll(RegExp('[^a-z0-9]+'), ' ');
    text = text.replaceAll(RegExp(r'\s+'), ' ');
    return text.trim();
  }

  /// JS `a || b` for values where an empty list or map is still truthy.
  static dynamic _jsOr(dynamic a, dynamic b) {
    if (a == null || a == false) return b;
    if (a is num) return a == 0 || a.isNaN ? b : a;
    if (a is String) return a.isEmpty ? b : a;
    return a;
  }

  static String _mediaTypeOf(String mediaType) {
    var type = eLower(eTrim(mediaType));
    if (type == 'series' || type == 'show' || type == 'other') type = 'tv';
    return type;
  }

  static _AnimeRef? _animeRefOf(String tmdbId) {
    final match = RegExp(r'^(kitsu|anilist):(\d+)(?::(\d+))?$',
            caseSensitive: false)
        .firstMatch(tmdbId.trim());
    if (match == null) return null;
    return _AnimeRef(
        eLower(match.group(1)), es(match.group(2)), match.group(3));
  }

  static List<T> _flatten<T>(List<List<T>?> lists) {
    final out = <T>[];
    for (final list in lists) {
      if (list != null) out.addAll(list);
    }
    return out;
  }

  /// Keeps the first position of each key, with the last item seen for it.
  static List<T> _uniqueBy<T>(List<T> items, String Function(T) keyOf) {
    final order = <String>[];
    final byKey = <String, T>{};
    for (final item in items) {
      final key = keyOf(item);
      if (!byKey.containsKey(key)) order.add(key);
      byKey[key] = item;
    }
    return [for (final key in order) byKey[key] as T];
  }
}

class _Query {
  _Query(this.id, this.mediaType, this.season, this.episode);

  final String id;
  String mediaType;
  int season;
  int episode;
}

class _AnimeRef {
  const _AnimeRef(this.source, this.id, this.episode);

  final String source;
  final String id;
  final String? episode;
}

class _Quality {
  const _Quality(this.label, this.keys, this.setting);

  final String label;
  final List<String> keys;
  final String setting;
}

class _Settings {
  const _Settings({
    this.enable1080p = true,
    this.enable720p = true,
    this.enable480p = false,
    this.enable360p = false,
  });

  final bool enable1080p;
  final bool enable720p;
  final bool enable480p;
  final bool enable360p;

  bool enabled(String key) {
    switch (key) {
      case 'enable1080p':
        return enable1080p;
      case 'enable720p':
        return enable720p;
      case 'enable480p':
        return enable480p;
      case 'enable360p':
        return enable360p;
    }
    return false;
  }
}

class _CatalogEntry {
  const _CatalogEntry(this.normalizedTitle, this.url);

  final String normalizedTitle;
  final String url;
}

class _Scored {
  const _Scored(this.entry, this.score, this.index);

  final _CatalogEntry entry;
  final int score;
  final int index;
}

class _Episode {
  const _Episode({
    required this.url,
    required this.number,
    this.season,
    this.language,
  });

  final String url;
  final int number;
  final int? season;
  final String? language;
}
