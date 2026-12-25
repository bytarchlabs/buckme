// AniZone, ported from the Eclipsia CloudStream source `lenyr.js`.
//
// Maps a TMDB title (or a kitsu/anilist reference) to a MAL id, matches the
// anime cards on anizone.to, then reads the episode page: the primary Vidstack
// player plus every alternate server switched through Livewire.

import 'dart:convert';

import 'eclipsia_framework.dart';

/// Stable sort: ties keep their original order.
List<T> _stableSort<T>(List<T> list, int Function(T a, T b) compare) {
  final indexed = <MapEntry<int, T>>[
    for (var i = 0; i < list.length; i++) MapEntry(i, list[i])
  ];
  indexed.sort((a, b) {
    final diff = compare(a.value, b.value);
    return diff != 0 ? diff : a.key - b.key;
  });
  return [for (final entry in indexed) entry.value];
}

/// One tag the provider's minimal HTML reader produced.
class _Tag {
  _Tag({required this.name, required this.close, required this.attrs});

  final String name;
  final bool close;
  final Map<String, String> attrs;
  int end = 0;
}

class LenyrSource extends ESiteSource {
  @override
  String get id => 'lenyr';

  @override
  String get name => 'Lenyr.';

  @override
  String get siteUrl => 'https://anizone.to';

  @override
  Future<List<EStream>> streams(EQuery q) => guard(() async {
        var mediaType = q.mediaType.toLowerCase().trim();
        if (mediaType == 'series' ||
            mediaType == 'show' ||
            mediaType == 'other') {
          mediaType = 'tv';
        }
        var season = q.season;
        var episode = q.episode;
        final animeRef = RegExp(r'^(kitsu|anilist):(\d+)(?::(\d+))?$',
                caseSensitive: false)
            .firstMatch(q.tmdbId.trim());
        if (animeRef != null) {
          mediaType = 'tv';
          season = 1;
          final refEpisode = animeRef.group(3);
          episode = eInt(refEpisode != null && refEpisode.isNotEmpty
              ? refEpisode
              : episode);
          if (episode == 0) episode = 1;
          if (episode < 1) return const <EStream>[];
        }
        final run = _LenyrRun(
          tmdbId: q.tmdbId,
          mediaType: mediaType,
          season: season,
          episode: episode,
          animeRef: animeRef,
        );
        final query = run.buildQuery();
        if (query == null) return const <EStream>[];
        final lookup = eTruthy(query['isSeries']) && animeRef == null
            ? run.lookupTv(query)
            : run.lookupMovie(query);
        final found = await lookup;
        return run.resolveStreams(query, found);
      });
}

class _LenyrRun {
  _LenyrRun({
    required this.tmdbId,
    required this.mediaType,
    required this.season,
    required this.episode,
    this.animeRef,
  });

  static const String _base = 'https://anizone.to';
  static const String _tmdbApi = 'https://api.themoviedb.org/3';
  static const String _userAgent =
      'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 '
      '(KHTML, like Gecko) Chrome/157.0.0.0 Safari/537.36';

  final String tmdbId;
  final String mediaType;
  final int season;
  final int episode;
  final RegExpMatch? animeRef;

  static const Map<String, String> _headers = <String, String>{
    'User-Agent': _userAgent,
    'Referer': '$_base/',
  };

  // ---- small helpers ----

  static String _charAt(String text, int index) =>
      index >= 0 && index < text.length ? text[index] : '';

  static bool _contains(String whole, String part) => whole.contains(part);

  static bool _hasSuffix(String text, String suffix) =>
      text.length >= suffix.length && text.endsWith(suffix);

  static List<String> _unique(List<String> list) {
    final out = <String>[];
    for (final item in list) {
      if (!out.contains(item)) out.add(item);
    }
    return out;
  }

  static List<dynamic> _valuesOf(Map<dynamic, dynamic> map) => map.values.toList();

  static List<dynamic> _truthy(List<dynamic> list) =>
      [for (final item in list) if (eTruthy(item)) item];

  static int? _parseIntStrict(Object? value) {
    final text = es(value).trim();
    final match = RegExp(r'^[+-]?\d+').firstMatch(text);
    if (match == null) return null;
    return int.tryParse(match.group(0)!);
  }

  static String _norm(Object? value) {
    if (!eTruthy(value)) return '';
    return es(value).toLowerCase().replaceAll(RegExp(r'[^a-z0-9]'), '');
  }

  static bool _anyTitle(
      List<dynamic> titles, bool Function(String title) test) {
    for (final raw in titles) {
      if (test(es(raw))) return true;
    }
    return false;
  }

  static bool _matchesAny(String text, List<RegExp> patterns) {
    for (final pattern in patterns) {
      if (pattern.hasMatch(text)) return true;
    }
    return false;
  }

  // ---- http ----

  Future<String> _fetchText(String path) async {
    final url = path.startsWith('http') ? path : '$_base$path';
    return eFetch(url, headers: _headers);
  }

  Future<dynamic> _fetchJson(String url,
      {Map<String, String>? headers,
      String method = 'GET',
      String body = ''}) async {
    final text =
        await eFetch(url, headers: headers, method: method, body: body);
    if (text.trim().isEmpty) return null;
    try {
      return jsonDecode(text);
    } catch (_) {
      return null;
    }
  }

  Future<Map<String, dynamic>> _fetchPage(String path) async {
    final url = path.startsWith('http') ? path : '$_base$path';
    final response = await eHttp(url, headers: _headers);
    final status = eInt(response['status']);
    if (response.isEmpty || status < 200 || status >= 300) {
      return <String, dynamic>{'text': '', 'cookies': '', 'ok': false};
    }
    return <String, dynamic>{
      'text': eHttpBody(response),
      'cookies': eHttpCookies(response),
      'ok': true,
    };
  }

  // ---- anime reference (kitsu / anilist) ----

  Future<Map<String, dynamic>?> _fetchAnimeInfo() async {
    final ref = animeRef!;
    final source = es(ref.group(1)).toLowerCase();
    final id = ref.group(2)!;
    if (source == 'anilist') {
      final data = await ePostJson(
        'https://graphql.anilist.co',
        <String, dynamic>{
          'query':
              'query(\$id:Int){Media(id:\$id,type:ANIME){id format startDate{year} synonyms title{romaji english native}}}',
          'variables': <String, dynamic>{'id': eInt(id)},
        },
        headers: <String, String>{
          'Content-Type': 'application/json',
          'Accept': 'application/json',
        },
      );
      final media = eMap(eMap(eMap(data)['data'])['Media']);
      if (media.isEmpty) return null;
      final names = eMap(media['title']);
      final titles = <String>[
        es(names['english']),
        es(names['romaji']),
        for (final synonym in eList(media['synonyms'])) es(synonym),
        es(names['native']),
      ].where((t) => t.isNotEmpty).toList();
      final uniqueTitles = _unique(titles).take(8).toList();
      if (uniqueTitles.isEmpty) return null;
      final start = eMap(media['startDate']);
      final year = eInt(start['year']);
      return <String, dynamic>{
        'name': uniqueTitles[0],
        'titles': uniqueTitles,
        'year': year > 0 ? year : null,
        'anilistId': es(media['id']),
        'isMovie': es(media['format']).toUpperCase() == 'MOVIE',
      };
    }
    final data = await eFetchJson(
      'https://kitsu.io/api/edge/anime/$id?include=mappings',
      headers: <String, String>{'Accept': 'application/vnd.api+json'},
    );
    final attributes = eMap(eMap(eMap(data)['data'])['attributes']);
    if (attributes.isEmpty) return null;
    final map = eMap(attributes['titles']);
    final titles = <String>[
      es(map['en']),
      es(map['en_us']),
      es(attributes['canonicalTitle']),
      es(map['en_jp']),
      es(map['ja_jp']),
      for (final abbreviated in eList(attributes['abbreviatedTitles']))
        es(abbreviated),
    ].where((t) => t.isNotEmpty).toList();
    final uniqueTitles = _unique(titles).take(8).toList();
    if (uniqueTitles.isEmpty) return null;
    final mappings = <Map<String, dynamic>>[];
    for (final raw in eList(eMap(data)['included'])) {
      final item = eMap(raw);
      if (eMap(item['attributes'])['externalSite'] == 'anilist/anime') {
        mappings.add(item);
      }
    }
    final startDate = es(attributes['startDate']);
    final year = _parseIntStrict(
        startDate.length >= 4 ? startDate.substring(0, 4) : '');
    return <String, dynamic>{
      'name': uniqueTitles[0],
      'titles': uniqueTitles,
      'year': year,
      'anilistId': mappings.isEmpty
          ? null
          : es(eMap(mappings[0]['attributes'])['externalId']),
      'isMovie': es(attributes['subtype']).toLowerCase() == 'movie',
    };
  }

  // ---- query ----

  Map<String, dynamic>? buildQuery() {
    final clean = tmdbId.trim();
    if (animeRef == null && !RegExp(r'^\d+$').hasMatch(clean)) return null;
    if (mediaType != 'movie' && mediaType != 'tv') return null;
    final isSeries = mediaType == 'tv';
    if (isSeries && (season < 1 || episode < 1)) return null;
    return <String, dynamic>{
      'id': clean,
      'isSeries': isSeries,
      'seasonNum': isSeries ? season : 1,
      'episodeNum': isSeries ? episode : 1,
    };
  }

  // ---- the provider's HTML reader ----

  static String _fromCodePoint(int code) {
    if (!(code > 0) || code > 1114111) return '\uFFFD';
    if (code <= 65535) return String.fromCharCode(code);
    final shifted = code - 65536;
    return String.fromCharCodes(
        <int>[55296 + (shifted >> 10), 56320 + (shifted & 1023)]);
  }

  static String _decodeEntities(String text) {
    if (!text.contains('&')) return text;
    const named = <String, String>{
      'quot': '"',
      'amp': '&',
      'apos': "'",
      'lt': '<',
      'gt': '>',
      'nbsp': '\u00A0',
    };
    return text.replaceAllMapped(
        RegExp(r'&(#[xX][0-9a-fA-F]+|#[0-9]+|[a-zA-Z]+);'), (match) {
      final body = match.group(1)!;
      if (body.startsWith('#')) {
        final hex = body.length > 1 &&
            (body[1] == 'x' || body[1] == 'X');
        return _fromCodePoint(
            int.tryParse(body.substring(hex ? 2 : 1), radix: hex ? 16 : 10) ??
                0);
      }
      return named[body] ?? match.group(0)!;
    });
  }

  static bool _isSpace(String ch) =>
      ch == ' ' || ch == '\t' || ch == '\n' || ch == '\r' || ch == '\f';

  static _Tag? _readTag(String html, int open) {
    final length = html.length;
    var i = open + 1;
    var close = false;
    if (_charAt(html, i) == '/') {
      close = true;
      i++;
    }
    final nameStart = i;
    if (!RegExp(r'[A-Za-z]').hasMatch(_charAt(html, i))) return null;
    while (i < length && RegExp(r'[A-Za-z0-9:_-]').hasMatch(html[i])) {
      i++;
    }
    final tag = _Tag(
      name: html.substring(nameStart, i).toLowerCase(),
      close: close,
      attrs: <String, String>{},
    );

    while (i < length) {
      while (i < length && (_isSpace(_charAt(html, i)) || _charAt(html, i) == '/')) {
        i++;
      }
      if (i >= length) return null;
      if (_charAt(html, i) == '>') {
        tag.end = i + 1;
        return tag;
      }
      final attrStart = i;
      while (i < length &&
          !_isSpace(_charAt(html, i)) &&
          _charAt(html, i) != '=' &&
          _charAt(html, i) != '>' &&
          _charAt(html, i) != '/') {
        i++;
      }
      final attrName = html.substring(attrStart, i).toLowerCase();
      while (i < length && _isSpace(_charAt(html, i))) {
        i++;
      }
      var value = '';
      if (_charAt(html, i) == '=') {
        i++;
        while (i < length && _isSpace(_charAt(html, i))) {
          i++;
        }
        final quote = _charAt(html, i);
        if (quote == '"' || quote == "'") {
          final closeQuote = html.indexOf(quote, i + 1);
          if (closeQuote == -1) return null;
          value = html.substring(i + 1, closeQuote);
          i = closeQuote + 1;
        } else {
          final valueStart = i;
          while (i < length &&
              !_isSpace(_charAt(html, i)) &&
              _charAt(html, i) != '>') {
            i++;
          }
          value = html.substring(valueStart, i);
        }
      }
      if (attrName.isNotEmpty && !tag.attrs.containsKey(attrName)) {
        tag.attrs[attrName] = _decodeEntities(value);
      }
    }
    return null;
  }

  static List<_Tag> _parseTags(String html) {
    final tags = <_Tag>[];
    var pos = 0;
    while (pos < html.length) {
      final open = html.indexOf('<', pos);
      if (open == -1) break;
      final headEnd = open + 4 > html.length ? html.length : open + 4;
      if (html.substring(open, headEnd) == '<!--') {
        final commentEnd = html.indexOf('-->', open + 4);
        if (commentEnd == -1) break;
        pos = commentEnd + 3;
        continue;
      }
      final tag = _readTag(html, open);
      if (tag == null) {
        pos = open + 1;
        continue;
      }
      tags.add(tag);
      pos = tag.end;
      if (!tag.close && (tag.name == 'script' || tag.name == 'style')) {
        final closer = RegExp('</${tag.name}', caseSensitive: false);
        final found = closer.firstMatch(html.substring(pos));
        if (found == null) break;
        pos = pos + found.start;
      }
    }
    return tags;
  }

  static List<_Tag> _select(List<_Tag> tags, String? name, String? attr) {
    final out = <_Tag>[];
    for (final tag in tags) {
      if (tag.close) continue;
      if (name != null && tag.name != name) continue;
      if (attr != null && !tag.attrs.containsKey(attr)) continue;
      out.add(tag);
    }
    return out;
  }

  static List<_Tag> _subtree(List<_Tag> tags, int index) {
    final name = tags[index].name;
    var depth = 1;
    final inner = <_Tag>[];
    for (var i = index + 1; i < tags.length; i++) {
      if (tags[i].name == name) depth += tags[i].close ? -1 : 1;
      if (depth == 0) break;
      inner.add(tags[i]);
    }
    return inner;
  }

  // ---- embedded JSON and playlist extraction ----

  static String _unescapeJson(String raw) {
    if (raw.isEmpty) return '';
    return raw
        .replaceAll('\\u0022', '"')
        .replaceAll('\\u0026', '&')
        .replaceAll("\\'", "'")
        .replaceAll('\\/', '/')
        .replaceAll('\\\\', '\\')
        .replaceAll('\\&', '&')
        .replaceAll('\\0', '\\u0000')
        .replaceAllMapped(
            RegExp(r'\\x([0-9a-fA-F]{2})'), (m) => '\\u00${m.group(1)}')
        .replaceAll(RegExp(r'\\(?!["\\/bfnrt]|u[0-9a-fA-F]{4})'), '');
  }

  static dynamic _parseEmbedded(String raw) =>
      jsonDecode(_unescapeJson(raw));

  // ---- TMDB and anime mapping ----

  Future<String?> _resolveImdbId(dynamic id) async {
    final data = await _fetchJson(
        '$_tmdbApi/tv/${es(id)}/external_ids?api_key=$kTmdbKey');
    final imdb = es(eMap(data)['imdb_id']);
    return imdb.isEmpty ? null : imdb;
  }

  static bool _withinTwoDays(Object? a, Object? b) {
    if (!eTruthy(a) || !eTruthy(b)) return false;
    DateTime? parse(String value) {
      final datePart = value.split('T')[0];
      final match = RegExp(r'^(\d{4})-(\d{2})-(\d{2})').firstMatch(datePart);
      if (match == null) return null;
      return DateTime.utc(int.parse(match.group(1)!),
          int.parse(match.group(2)!), int.parse(match.group(3)!));
    }

    final t1 = parse(es(a));
    final t2 = parse(es(b));
    if (t1 == null || t2 == null) return false;
    final diff = t1.difference(t2).inMilliseconds.abs();
    return (diff / 86400000).ceil() <= 2;
  }

  static Map<String, dynamic>? _metaOf(Map<String, dynamic> epData,
      Map<String, dynamic> tvData, Map<String, dynamic> seasonData,
      int episodeNum) {
    if (!eTruthy(epData['air_date'])) return null;
    final airDate = es(epData['air_date']).split('T')[0];
    var dayIndex = 0;
    for (final raw in eList(seasonData['episodes'])) {
      final ep = eMap(raw);
      final date = eTruthy(ep['air_date']) ? es(ep['air_date']).split('T')[0] : null;
      if (date == airDate && eInt(ep['episode_number']) < episodeNum) dayIndex++;
    }
    final showTitle = eTruthy(tvData['name'])
        ? es(tvData['name'])
        : es(tvData['original_name']);
    final originalTitle = eTruthy(tvData['original_name'])
        ? es(tvData['original_name'])
        : es(tvData['original_title']);
    return <String, dynamic>{
      'airDate': airDate,
      'dayIndex': dayIndex,
      'showTitle': showTitle,
      'originalTitle': originalTitle,
      'seasonName': es(seasonData['name']),
    };
  }

  static Map<String, dynamic>? _episodeFromAniZip(
      Map<String, dynamic> ani, Object? airDate, int dayIndex) {
    try {
      if (!eTruthy(ani['episodes'])) return null;
      final titles =
          eTruthy(ani['titles']) ? _truthy(_valuesOf(eMap(ani['titles']))) : <dynamic>[];
      final eps = _valuesOf(eMap(ani['episodes']));
      var candidates = <int>[];
      for (final raw in eps) {
        final ep = eMap(raw);
        final number = _parseIntStrict(ep['episode']);
        final date = eTruthy(ep['airDateUtc'])
            ? ep['airDateUtc']
            : (eTruthy(ep['airDate']) ? ep['airDate'] : ep['airdate']);
        if (number != null && _withinTwoDays(date, airDate)) {
          candidates.add(number);
        }
      }
      candidates = _stableSort<int>(candidates, (a, b) => a - b);
      if (dayIndex >= candidates.length) return null;
      return <String, dynamic>{
        'episodeNumber': candidates[dayIndex],
        'titles': titles,
      };
    } catch (_) {
      return null;
    }
  }

  static Map<String, dynamic>? _episodeFromAnimap(
      Map<String, dynamic> data, Object? airDate, int dayIndex) {
    try {
      if (!eTruthy(data['aired_from']) ||
          !_withinTwoDays(data['aired_from'], airDate)) {
        return null;
      }
      final titles = _truthy(<dynamic>[
        data['title'],
        data['title_english'],
        data['title_japanese'],
        ...eList(data['title_synonyms']),
      ]);
      return <String, dynamic>{
        'episodeNumber': dayIndex + 1,
        'titles': titles,
      };
    } catch (_) {
      return null;
    }
  }

  static List<dynamic> _malIdsOf(List<dynamic?> replies) {
    final ids = <dynamic>[];
    for (final reply in replies) {
      final data = eMap(reply);
      if (data.isEmpty) continue;
      final raw = data['mal_id'];
      final list = raw is List ? raw : (eTruthy(raw) ? <dynamic>[raw] : <dynamic>[]);
      for (final item in list) {
        if (eTruthy(item)) ids.add(item);
      }
    }
    return _stableSort<dynamic>(_unique([for (final id in ids) es(id)])
        .cast<dynamic>(), (a, b) {
      final diff = eDouble(b) - eDouble(a);
      return diff > 0 ? 1 : (diff < 0 ? -1 : 0);
    });
  }

  Future<List<dynamic>> _collectMalIds(String imdbId, String id) async {
    final replies = await eRunAll<dynamic>(<String>[
      imdbId.isNotEmpty ? 'https://animap.id/api/map/imdb/$imdbId' : '',
      id.isNotEmpty ? 'https://animap.id/api/map/tmdb/$id' : '',
    ], (rawUrl) async {
      final url = es(rawUrl);
      return url.isNotEmpty ? await _fetchJson(url) : null;
    });
    return _malIdsOf(replies);
  }

  Future<Map<String, dynamic>?> _resolveAnimeMapping(
      Map<String, dynamic> query, dynamic imdbId, Map<String, dynamic>? meta) async {
    if (!eTruthy(imdbId) || meta == null) return null;
    final malIds = await _collectMalIds(es(imdbId), es(query['id']));
    final airDate = meta['airDate'];
    final dayIndex = eInt(meta['dayIndex']);
    final replies = await eRunAll<List<dynamic>>(malIds, (rawMalId) async {
      final malId = es(rawMalId);
      final pair = await eRunAll<dynamic>(<String>[
        'https://api.ani.zip/mappings?mal_id=$malId',
        'https://animap.id/api/mal/$malId',
      ], (rawUrl) => _fetchJson(es(rawUrl)));
      return <dynamic>[for (final item in pair) item];
    });
    for (var j = 0; j < malIds.length; j++) {
      final pair = replies[j] ?? <dynamic>[];
      final aniZip = pair.isNotEmpty ? eMap(pair[0]) : <String, dynamic>{};
      final malData = pair.length > 1 ? pair[1] : null;
      final found = _episodeFromAniZip(aniZip, airDate, dayIndex) ??
          _episodeFromAnimap(eMap(malData), airDate, dayIndex);
      if (found != null) {
        return <String, dynamic>{
          'episode': found['episodeNumber'],
          'titles': found['titles'],
          'malData': malData,
        };
      }
    }
    if (malIds.length == 1 && eInt(query['seasonNum']) == 1) {
      final first = replies[0] ?? <dynamic>[];
      return <String, dynamic>{
        'episode': query['episodeNum'],
        'titles': <dynamic>[],
        'malData': first.length > 1 ? first[1] : null,
      };
    }
    return null;
  }

  Future<Map<String, dynamic>> lookupTv(Map<String, dynamic> query) async {
    final base = '$_tmdbApi/tv/${es(query['id'])}';
    final seasonNum = eInt(query['seasonNum']);
    final episodeNum = eInt(query['episodeNum']);
    final replies =
        await eRunAll<dynamic>(<Future<dynamic> Function()>[
      () => _resolveImdbId(query['id']),
      () => _fetchJson(
          '$base/season/$seasonNum/episode/$episodeNum?api_key=$kTmdbKey'),
      () => _fetchJson('$base?api_key=$kTmdbKey'),
      // The TV-engine branch (loadSeasonForTv) is engine specific; the phone
      // branch always fetches the whole season.
      () => _fetchJson('$base/season/$seasonNum?api_key=$kTmdbKey'),
    ], (task) => (task as Future<dynamic> Function())());

    final meta = _metaOf(
        eMap(replies[1]), eMap(replies[2]), eMap(replies[3]), episodeNum);
    final mapping = await _resolveAnimeMapping(query, replies[0], meta);
    final found = <String, dynamic>{
      'title': '',
      'mappedTitles': <dynamic>[],
      'fallbackTitles': <dynamic>[],
      'targetEpisode': episodeNum,
      'seasonName': '',
    };
    if (mapping != null) {
      found['targetEpisode'] =
          eTruthy(mapping['episode']) ? mapping['episode'] : episodeNum;
      found['title'] = es(meta!['showTitle']);
      found['seasonName'] = es(meta['seasonName']);
      found['mappedTitles'] = <dynamic>[
        ...eList(found['mappedTitles']),
        ...eList(mapping['titles']),
      ];
      final malData = mapping['malData'];
      final malTitle = malData == null
          ? null
          : (eTruthy(eMap(malData)['title'])
              ? es(eMap(malData)['title'])
              : (eTruthy(eMap(malData)['title_english'])
                  ? es(eMap(malData)['title_english'])
                  : null));
      if (malTitle != null) {
        (found['mappedTitles'] as List<dynamic>).add(malTitle);
        if (es(found['title']).isEmpty) found['title'] = malTitle;
      }
    }
    if (es(found['title']).isEmpty && meta != null) {
      found['title'] = es(meta['showTitle']);
      found['seasonName'] = es(meta['seasonName']);
      if (eTruthy(meta['originalTitle'])) {
        (found['fallbackTitles'] as List<dynamic>).add(meta['originalTitle']);
      }
    }
    return found;
  }

  Future<Map<String, dynamic>> lookupMovie(
      Map<String, dynamic> query) async {
    if (animeRef != null) {
      final info = await _fetchAnimeInfo();
      if (info == null) {
        return <String, dynamic>{
          'title': '',
          'mappedTitles': <dynamic>[],
          'fallbackTitles': <dynamic>[],
        };
      }
      if (eTruthy(info['isMovie'])) {
        query['isSeries'] = false;
        query['episodeNum'] = 1;
      }
      final titles = eList(info['titles']);
      return <String, dynamic>{
        'title': es(info['name']),
        'mappedTitles': <dynamic>[],
        'fallbackTitles': titles.length > 1 ? titles.sublist(1) : <dynamic>[],
        'targetEpisode': query['episodeNum'],
        'seasonName': '',
      };
    }
    final data = await _fetchJson(
        '$_tmdbApi/movie/${es(query['id'])}?api_key=$kTmdbKey');
    final found = <String, dynamic>{
      'title': '',
      'mappedTitles': <dynamic>[],
      'fallbackTitles': <dynamic>[],
      'targetEpisode': query['episodeNum'],
      'seasonName': '',
    };
    if (data != null) {
      final dataMap = eMap(data);
      found['title'] = eTruthy(dataMap['title'])
          ? es(dataMap['title'])
          : es(dataMap['original_title']);
      if (eTruthy(dataMap['original_title'])) {
        (found['fallbackTitles'] as List<dynamic>).add(dataMap['original_title']);
      }
    }
    return found;
  }

  // ---- cards ----

  static List<String> _titlesFromParsed(Map<String, dynamic> parsed) {
    final set = <String>[];
    if (eTruthy(parsed['main_title'])) set.add(es(parsed['main_title']));
    final titleList = parsed['title_list'];
    if (titleList is Map) {
      for (final value in titleList.values) {
        if (eTruthy(value)) set.add(es(value));
      }
    }
    return _unique(set);
  }

  static List<Map<String, dynamic>> _cardsFromEmbedded(String html) {
    final match = RegExp(r'''items:\s*JSON\.parse\('((?:[^'\\]|\\.)*)'\)''')
        .firstMatch(html);
    if (match == null) return <Map<String, dynamic>>[];
    try {
      final parsed = _parseEmbedded(match.group(1)!);
      if (parsed is! List) return <Map<String, dynamic>>[];
      final results = <Map<String, dynamic>>[];
      for (final raw in parsed) {
        final item = eMap(raw);
        if (!eTruthy(item['slug'])) continue;
        results.add(<String, dynamic>{
          'slug': item['slug'],
          'titles': _titlesFromParsed(item),
        });
      }
      return results;
    } catch (_) {
      return <Map<String, dynamic>>[];
    }
  }

  static List<Map<String, dynamic>> _cardsFromMarkup(List<_Tag> tags) {
    final results = <Map<String, dynamic>>[];
    for (var i = 0; i < tags.length; i++) {
      final tag = tags[i];
      final xData = tag.attrs['x-data'];
      if (tag.close || xData == null || !_contains(xData, 'anmTitles')) {
        continue;
      }
      final inner = _subtree(tags, i);
      final anchors = _select(inner, 'a', 'href');
      String? href;
      for (final anchor in anchors) {
        if (_contains(anchor.attrs['href'] ?? '', '/anime/')) {
          href = anchor.attrs['href'];
          break;
        }
      }
      if (href == null) continue;
      final parts = href.split('/');
      var titles = <String>[];
      final xm = RegExp(r'''JSON\.parse\('((?:[^'\\]|\\.)*)'\)''')
          .firstMatch(xData);
      if (xm != null) {
        try {
          final parsed = _parseEmbedded(xm.group(1)!);
          titles = _unique([
            for (final title in _truthy(_valuesOf(eMap(parsed)))) es(title)
          ]);
        } catch (_) {
          titles = <String>[];
        }
      }
      results.add(<String, dynamic>{
        'slug': parts.last.isNotEmpty
            ? parts.last
            : (parts.length > 1 ? parts[parts.length - 2] : ''),
        'titles': titles,
      });
    }
    return results;
  }

  static List<Map<String, dynamic>> _extractAnimeCards(String html) {
    final embedded = _cardsFromEmbedded(html);
    if (embedded.isNotEmpty) return embedded;
    return _cardsFromMarkup(_parseTags(html));
  }

  static Map<String, List<RegExp>> _buildSeasonFilter(int seasonNum) {
    if (seasonNum == 1) {
      return <String, List<RegExp>>{
        'exclude': <RegExp>[
          RegExp(r'season\s*[2-9]', caseSensitive: false),
          RegExp(r'saison\s*[2-9]', caseSensitive: false),
          RegExp(r'[\s-][iI]{2,}'),
          RegExp(r'\s+[2-9]nd', caseSensitive: false),
          RegExp(r'\s+[2-9]rd', caseSensitive: false),
          RegExp(r'\s+[2-9]th', caseSensitive: false),
          RegExp(r'\s+ii\b', caseSensitive: false),
          RegExp(r'\s+iii\b', caseSensitive: false),
          RegExp(r'\s+iv\b', caseSensitive: false),
          RegExp(r'\s+v\b', caseSensitive: false),
          RegExp(r'movie', caseSensitive: false),
          RegExp(r'gekijouban', caseSensitive: false),
          RegExp(r'the movie', caseSensitive: false),
        ],
      };
    }
    final include = <RegExp>[];
    if (seasonNum == 2) {
      include.addAll(<RegExp>[
        RegExp(r'season\s*2', caseSensitive: false),
        RegExp(r'saison\s*2', caseSensitive: false),
        RegExp(r'2nd\s*season', caseSensitive: false),
        RegExp(r'[\s-]ii\b', caseSensitive: false),
        RegExp(r'\b2\b'),
      ]);
    } else if (seasonNum == 3) {
      include.addAll(<RegExp>[
        RegExp(r'season\s*3', caseSensitive: false),
        RegExp(r'saison\s*3', caseSensitive: false),
        RegExp(r'3rd\s*season', caseSensitive: false),
        RegExp(r'[\s-]iii\b', caseSensitive: false),
        RegExp(r'\b3\b'),
      ]);
    } else if (seasonNum == 4) {
      include.addAll(<RegExp>[
        RegExp(r'season\s*4', caseSensitive: false),
        RegExp(r'saison\s*4', caseSensitive: false),
        RegExp(r'4th\s*season', caseSensitive: false),
        RegExp(r'[\s-]iv\b', caseSensitive: false),
        RegExp(r'\b4\b'),
        RegExp(r'final\s*season', caseSensitive: false),
      ]);
    } else {
      include.addAll(<RegExp>[
        RegExp('(?:season|saison)\\s*$seasonNum', caseSensitive: false),
        RegExp('\\b$seasonNum\\b'),
      ]);
    }
    return <String, List<RegExp>>{'include': include};
  }

  static String? _firstSlug(List<Map<String, dynamic>> cards) =>
      cards.isEmpty ? null : es(cards[0]['slug']);

  static String? _pickSeriesSlug(
      List<Map<String, dynamic>> cards,
      List<dynamic> candidateTitles,
      String baseTitle,
      int seasonNum,
      String seasonName) {
    final normCandidates = _truthy([for (final t in candidateTitles) _norm(t)]);
    final normBase = _norm(baseTitle);
    final normSeasonName = _norm(seasonName);

    if (normSeasonName.isNotEmpty && normSeasonName != 'season$seasonNum') {
      for (final card in cards) {
        if (_anyTitle(eList(card['titles']),
            (t) => _contains(_norm(t), normSeasonName))) {
          return es(card['slug']);
        }
      }
    }

    for (final candidate in normCandidates) {
      for (final card in cards) {
        if (_anyTitle(eList(card['titles']), (t) => _norm(t) == candidate)) {
          return es(card['slug']);
        }
      }
    }

    final filter = _buildSeasonFilter(seasonNum);
    for (final card in cards) {
      final baseMatch = _anyTitle(eList(card['titles']), (t) {
        final s = _norm(t);
        return _contains(s, normBase) || _contains(normBase, s);
      });
      if (!baseMatch) continue;
      if (seasonNum == 1) {
        if (!_anyTitle(eList(card['titles']),
            (t) => _matchesAny(t, filter['exclude']!))) {
          return es(card['slug']);
        }
      } else if (_anyTitle(eList(card['titles']),
          (t) => _matchesAny(t, filter['include']!))) {
        return es(card['slug']);
      }
    }

    return _firstSlug(cards);
  }

  static String? _pickMovieSlug(
      List<Map<String, dynamic>> cards, List<dynamic> candidateTitles) {
    final normCandidates = _truthy([for (final t in candidateTitles) _norm(t)]);
    for (final card in cards) {
      if (_anyTitle(
          eList(card['titles']), (t) => normCandidates.contains(_norm(t)))) {
        return es(card['slug']);
      }
    }
    for (final card in cards) {
      final near = _anyTitle(eList(card['titles']), (t) {
        final s = _norm(t);
        return _anyTitle(normCandidates,
            (c) => _contains(s, es(c)) || _contains(es(c), s));
      });
      if (near) return es(card['slug']);
    }
    return _firstSlug(cards);
  }

  // ---- player extraction ----

  static Map<String, dynamic> _extractVidstack(
      String html, List<_Tag> tags) {
    final match = RegExp(
            r'''vidstackPlayer\(JSON\.parse\('((?:[^'\\]|\\.)*)'\)\)''')
        .firstMatch(html);
    if (match != null) {
      try {
        final data = eMap(_parseEmbedded(match.group(1)!));
        final embeddedSrc = eTruthy(data['src'])
            ? es(data['src']).replaceAll('\\', '')
            : null;
        final embeddedTracks = <Map<String, String>>[];
        for (final raw in eList(data['subtitles'])) {
          final subtitle = eMap(raw);
          final file = eTruthy(subtitle['file'])
              ? es(subtitle['file']).replaceAll('\\', '')
              : '';
          if (file.isEmpty) continue;
          embeddedTracks.add(<String, String>{
            'url': file,
            'name': eTruthy(subtitle['title'])
                ? es(subtitle['title'])
                : (eTruthy(subtitle['language'])
                    ? es(subtitle['language'])
                    : 'English'),
            'language': eTruthy(subtitle['language'])
                ? es(subtitle['language'])
                : 'en',
          });
        }
        if (embeddedSrc != null) {
          return <String, dynamic>{
            'src': embeddedSrc,
            'tracks': embeddedTracks,
          };
        }
      } catch (_) {
        // Fall through to the markup.
      }
    }

    final players = _select(tags, 'media-player', null);
    var src = players.isNotEmpty ? players[0].attrs['src'] : null;
    if (!eTruthy(src)) {
      final um = RegExp(r'''https://[^"']+/master\.m3u8''').firstMatch(html);
      if (um != null) src = um.group(0);
    }

    final tracks = <Map<String, String>>[];
    for (final trackTag in _select(tags, 'track', null)) {
      final attrs = trackTag.attrs;
      final tsrc = attrs['src'] ?? '';
      final kind = attrs['kind'] ?? '';
      if (tsrc.isNotEmpty &&
          (kind == 'subtitles' ||
              kind == 'captions' ||
              _hasSuffix(tsrc, '.ass') ||
              _hasSuffix(tsrc, '.vtt'))) {
        tracks.add(<String, String>{
          'url': tsrc,
          'name': eTruthy(attrs['label']) ? attrs['label']! : 'English',
          'language': eTruthy(attrs['srclang']) ? attrs['srclang']! : 'en',
        });
      }
    }

    return <String, dynamic>{'src': src, 'tracks': tracks};
  }

  static EStream _toStream(
      String src, List<Map<String, String>> tracks) {
    return EStream(
      url: src,
      label: 'AniZone \u2022 Varyg',
      quality: '1080p',
      headers: _headers,
      subtitles: <ESubtitle>[
        for (final track in tracks)
          ESubtitle(
            url: es(track['url']),
            label: es(track['name']),
            language: es(track['language']),
          ),
      ],
    );
  }

  // ---- search ----

  Future<List<Map<String, dynamic>>?> _searchAnime(String query) async {
    if (query.isEmpty) return <Map<String, dynamic>>[];
    final html = await _fetchText(
        '/anime?search=${Uri.encodeComponent(query)}&sort=title-asc');
    return html.isNotEmpty ? _extractAnimeCards(html) : null;
  }

  static List<String> _searchQueries(
      Map<String, dynamic> found, String searchQuery) {
    final queries = <String>[searchQuery];
    final list = <String>[];
    if (es(found['title']) != searchQuery) {
      list.add(es(found['title']).split(':')[0].trim());
    }
    for (final raw in eList(found['fallbackTitles'])) {
      list.add(es(raw).split(':')[0].trim());
    }
    for (final item in list) {
      if (!queries.contains(item)) queries.add(item);
    }
    return queries;
  }

  Future<List<Map<String, dynamic>>> _findCards(
      Map<String, dynamic> found, String searchQuery) async {
    final queries = _searchQueries(found, searchQuery);
    final groups = await eRunAll<List<Map<String, dynamic>>>(
        queries, (raw) => _searchAnime(es(raw)));
    for (final group in groups) {
      if (group != null && group.isNotEmpty) return group;
    }
    return <Map<String, dynamic>>[];
  }

  // ---- page gathering ----

  static String _fragmentOf(dynamic json) {
    final component = eMap(eList(eMap(json)['components']).isNotEmpty
        ? eList(eMap(json)['components'])[0]
        : null);
    final effects = eMap(component['effects']);
    return es(effects['html']);
  }

  Future<EStream?> _switchServer(
      _Tag button,
      String csrf,
      String snapshot,
      String cookies,
      String epPath,
      Map<String, dynamic> primary) async {
    final idMatch = RegExp(r'setVideo\((\d+)\)')
        .firstMatch(button.attrs['wire:click'] ?? '');
    if (idMatch == null) return null;
    final videoId = eInt(idMatch.group(1));
    final body = jsonEncode(<String, dynamic>{
      '_token': csrf,
      'components': <dynamic>[
        <String, dynamic>{
          'snapshot': snapshot,
          'updates': <String, dynamic>{},
          'calls': <dynamic>[
            <String, dynamic>{
              'path': '',
              'method': 'setVideo',
              'params': <dynamic>[videoId],
            },
          ],
        },
      ],
    });
    final text = await eFetch('$_base/livewire/update',
        method: 'POST',
        headers: <String, String>{
          'Accept': '*/*',
          'Content-Type': 'application/json',
          'X-Livewire': '',
          'X-CSRF-TOKEN': csrf,
          'Origin': _base,
          'Referer': '$_base$epPath',
          'Cookie': cookies,
          'User-Agent': _userAgent,
        },
        body: body);
    if (text.trim().isEmpty) return null;
    dynamic json;
    try {
      json = jsonDecode(text);
    } catch (_) {
      return null;
    }
    final fragment = _fragmentOf(json);
    if (fragment.isEmpty) return null;
    final altTags = _parseTags(fragment);
    final alt = _extractVidstack(fragment, altTags);
    final altSrc = es(alt['src']);
    if (altSrc.isEmpty || altSrc == es(primary['src'])) return null;
    final altTracks = eList(alt['tracks']);
    return _toStream(
      altSrc,
      altTracks.isNotEmpty
          ? [for (final t in altTracks) eMap(t).map((k, v) => MapEntry(k, es(v)))]
          : [
              for (final t in eList(primary['tracks']))
                eMap(t).map((k, v) => MapEntry(k, es(v)))
            ],
    );
  }

  Future<List<EStream>> _gather(
      Map<String, dynamic> page, String epPath) async {
    final text = es(page['text']);
    final tags = _parseTags(text);
    final primary = _extractVidstack(text, tags);
    final buttons = <_Tag>[];
    for (final button in _select(tags, 'button', 'wire:click')) {
      if (_contains(button.attrs['wire:click'] ?? '', 'setVideo')) {
        buttons.add(button);
      }
    }

    final streams = <EStream>[];
    final primarySrc = es(primary['src']);
    if (RegExp(r'^https?://', caseSensitive: false).hasMatch(primarySrc)) {
      streams.add(_toStream(primarySrc, [
        for (final t in eList(primary['tracks']))
          eMap(t).map((k, v) => MapEntry(k, es(v)))
      ]));
    }
    if (buttons.length <= 1) return streams;

    final csrfTags = _select(tags, 'script', 'data-csrf');
    final snapshotTags = _select(tags, null, 'wire:snapshot');
    final csrf = csrfTags.isNotEmpty ? (csrfTags[0].attrs['data-csrf'] ?? '') : '';
    final snapshot =
        snapshotTags.isNotEmpty ? (snapshotTags[0].attrs['wire:snapshot'] ?? '') : '';
    final cookies = es(page['cookies']);
    if (csrf.isEmpty || snapshot.isEmpty || cookies.isEmpty) return streams;

    final alternates = await eRunAll<EStream>(
        buttons.sublist(1),
        (raw) => _switchServer(
            raw as _Tag, csrf, snapshot, cookies, epPath, primary));
    final seen = <String>[for (final stream in streams) stream.url];
    for (final alternate in alternates) {
      if (alternate != null &&
          RegExp(r'^https?://', caseSensitive: false).hasMatch(alternate.url) &&
          !seen.contains(alternate.url)) {
        seen.add(alternate.url);
        streams.add(alternate);
      }
    }
    return streams;
  }

  Future<List<EStream>> resolveStreams(
      Map<String, dynamic> query, Map<String, dynamic> found) async {
    var title = es(found['title']);
    final mappedTitles = eList(found['mappedTitles']);
    if (title.isEmpty && mappedTitles.isEmpty) return <EStream>[];
    if (title.isEmpty) title = es(mappedTitles[0]);
    found['title'] = title;

    final candidateTitles = eInt(query['seasonNum']) == 1 ||
            !eTruthy(query['isSeries'])
        ? <dynamic>[...mappedTitles, title, ...eList(found['fallbackTitles'])]
        : <dynamic>[...mappedTitles];

    final searchQuery = animeRef != null
        ? title
        : title
            .split(':')[0]
            .replaceAll(
                RegExp(
                    r'season.*|\d+nd season|\d+rd season|\d+th season|saison.*',
                    caseSensitive: false),
                '')
            .trim();

    final cards = await _findCards(found, searchQuery);
    if (cards.isEmpty) return <EStream>[];
    final animeSlug = eTruthy(query['isSeries'])
        ? _pickSeriesSlug(cards, candidateTitles, searchQuery,
            eInt(query['seasonNum']), es(found['seasonName']))
        : _pickMovieSlug(cards, candidateTitles);
    if (animeSlug == null) return <EStream>[];

    final epPath = '/anime/$animeSlug/${es(found['targetEpisode'])}';
    final page = await _fetchPage(epPath);
    if (page['ok'] != true || es(page['text']).isEmpty) return <EStream>[];
    return _gather(page, epPath);
  }
}
