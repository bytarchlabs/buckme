// Eclipsia sources: the shared runtime for the CloudStream-style JS
// providers, ported to BuckMe's extension sandbox.
//
// Every Eclipsia plugin answers one question: given a TMDB id (and a
// season/episode for TV), which streams play this title? The originals are
// JavaScript with the contract
//
//   getStreams(tmdbId, mediaType, season, episode)
//     -> [{ name, title, url, quality, headers, subtitles, type, height }]
//
// This file mirrors the parts of that world the ports need: a query and a
// stream model, the JS-shaped helpers (Object/Array/string coercion, fetch
// wrappers that return null on failure, HLS master parsing, quality ranks)
// and small base classes. A source file only implements its provider logic.

import 'dart:convert';
import 'dart:math' as math;

import 'ext_api.dart';

// ---- query and result models ----

/// One request: what to play, identified the way TMDB identifies it.
class EQuery {
  const EQuery({
    required this.tmdbId,
    required this.mediaType,
    this.season = 0,
    this.episode = 0,
    this.title = '',
    this.year = '',
  });

  final String tmdbId;

  /// 'movie' or 'tv'.
  final String mediaType;
  final int season;
  final int episode;
  final String title;
  final String year;

  bool get isTv => mediaType == 'tv';
  bool get isMovie => mediaType == 'movie';

  /// True when the id is numeric and the type is one the sources understand.
  bool get isValid {
    if (!RegExp(r'^\d+$').hasMatch(tmdbId)) return false;
    if (mediaType == 'movie') return true;
    return mediaType == 'tv' && season > 0 && episode > 0;
  }

  /// The id as a number-ish string, for APIs that index by TMDB id.
  String get id => tmdbId;
}

/// A subtitle track a stream offers.
class ESubtitle {
  const ESubtitle({
    required this.url,
    this.label = '',
    this.language = '',
  });

  final String url;
  final String label;
  final String language;

  Map<String, dynamic> toMap() => <String, dynamic>{
        'url': url,
        'label': label.isEmpty ? language : label,
        'language': language,
      };
}

/// One playable stream, normalized across sources.
class EStream {
  const EStream({
    required this.url,
    this.label = '',
    this.quality = '',
    this.height = 0,
    this.headers = const <String, String>{},
    this.subtitles = const <ESubtitle>[],
  });

  final String url;
  final String label;
  final String quality;

  /// Vertical resolution when the source knows it (0 otherwise).
  final int height;
  final Map<String, String> headers;
  final List<ESubtitle> subtitles;

  Map<String, dynamic> toMap() => <String, dynamic>{
        'name': label,
        'title': label,
        'url': url,
        'quality': quality,
        'headers': headers,
        'subtitles': [for (final s in subtitles) s.toMap()],
        'height': height,
      };
}

/// A source: one Eclipsia plugin, ported.
abstract class ESource {
  String get id;
  String get name;
  String get siteUrl;

  /// The plugin's getStreams, resolved for [query]. Never throws: failures
  /// become an empty list, like the JS `.then(null, () => [])` tails.
  Future<List<EStream>> streams(EQuery query);

  /// Runs [body], returning [] on any error (the JS providers' final catch).
  Future<List<EStream>> guard(Future<List<EStream>> Function() body) async {
    try {
      return await body();
    } catch (_) {
      return const <EStream>[];
    }
  }
}

/// A source whose streams all come from one site, with the usual metadata.
abstract class ESiteSource extends ESource {
  String get siteUrl;
}

// ---- JS-shaped coercions ----
//
// The originals are JavaScript, so their code leans on `String(x || "")`,
// truthiness and array/object duck typing. These helpers keep a port close to
// the original line by line instead of sprinkling `is` checks everywhere.

/// JS `String(x)` for the values the providers produce, with null as "".
String es(Object? value) {
  if (value == null) return '';
  if (value is String) return value;
  if (value is double) {
    if (value == value.roundToDouble() && value.isFinite) {
      return value.toInt().toString();
    }
    return value.toString();
  }
  return value.toString();
}

/// JS truthiness for the values the providers produce.
bool eTruthy(Object? value) {
  if (value == null || value == false) return false;
  if (value is num) return value != 0 && !value.isNaN;
  if (value is String) return value.isNotEmpty;
  if (value is List) return value.isNotEmpty;
  if (value is Map) return value.isNotEmpty;
  return true;
}

/// `Object.assign({}, raw)` for bridged maps.
Map<String, dynamic> eMap(Object? raw) {
  if (raw is Map) {
    final out = <String, dynamic>{};
    for (final entry in raw.entries) out[es(entry.key)] = entry.value;
    return out;
  }
  return <String, dynamic>{};
}

/// A JS array value: lists pass through, everything else becomes [].
List<dynamic> eList(Object? raw) {
  if (raw is List) return raw;
  if (raw == null) return const <dynamic>[];
  return <dynamic>[raw];
}

/// A list of maps, skipping non-map entries.
List<Map<String, dynamic>> eMapList(Object? raw) {
  final out = <Map<String, dynamic>>[];
  for (final item in eList(raw)) {
    if (item is Map) out.add(eMap(item));
  }
  return out;
}

/// `parseInt(x, 10) || 0`, with a fallback.
int eInt(Object? raw, [int fallback = 0]) {
  if (raw is num) return raw.isFinite ? raw.toInt() : fallback;
  final text = es(raw).trim();
  final match = RegExp(r'^[+-]?\d+').firstMatch(text);
  if (match == null) return fallback;
  return int.tryParse(match.group(0) ?? '') ?? fallback;
}

/// `Number(x)` or [fallback].
double eDouble(Object? raw, [double fallback = 0]) {
  if (raw is num) return raw.toDouble();
  return double.tryParse(es(raw).trim()) ?? fallback;
}

/// `String(x).trim()`.
String eTrim(Object? raw) => es(raw).trim();

/// `String(x).toLowerCase()`.
String eLower(Object? raw) => es(raw).toLowerCase();

/// Collapses runs of whitespace (the providers' `replace(/\s+/g, " ")`).
String eCollapse(String text) => text.replaceAll(RegExp(r'\s+'), ' ').trim();

/// Strips HTML tags (the providers' `replace(/<[^>]*>/g, " ")`).
String eStripTags(String text) =>
    eCollapse(text.replaceAll(RegExp(r'<[^>]*>'), ' '));

/// Decodes HTML entities by letting the host's DOM read the fragment.
String eDecodeEntities(String html) {
  if (html.isEmpty) return '';
  if (!html.contains('&')) return html;
  try {
    final node = hostHtmlParse(html);
    return hostHtmlText(node);
  } catch (_) {
    return html
        .replaceAll('&amp;', '&')
        .replaceAll('&lt;', '<')
        .replaceAll('&gt;', '>')
        .replaceAll('&quot;', '"')
        .replaceAll('&#39;', "'")
        .replaceAll('&nbsp;', ' ');
  }
}

/// The first capture of [pattern] in [text], or "".
String eGroup(String text, String pattern,
    {int group = 1, bool caseSensitive = false, bool dotAll = true}) {
  if (text.isEmpty) return '';
  final match = RegExp(pattern,
          caseSensitive: caseSensitive, dotAll: dotAll)
      .firstMatch(text);
  return match == null ? '' : (match.group(group) ?? '');
}

/// Every capture of [pattern] in [text].
List<String> eGroups(String text, String pattern,
    {int group = 1, bool caseSensitive = false, bool dotAll = true}) {
  if (text.isEmpty) return const <String>[];
  final out = <String>[];
  for (final match in RegExp(pattern,
          caseSensitive: caseSensitive, dotAll: dotAll)
      .allMatches(text)) {
    final value = match.group(group);
    if (value != null) out.add(value);
  }
  return out;
}

/// JS `text.substr(start, length)` with its negative-index behavior.
String eSubstr(String text, int start, [int? length]) {
  var begin = start < 0 ? math.max(text.length + start, 0) : start;
  if (begin > text.length) begin = text.length;
  final rest = text.substring(begin);
  if (length == null) return rest;
  if (length <= 0) return '';
  return rest.length <= length ? rest : rest.substring(0, length);
}

/// JS `text.slice(start, end)` for strings.
String eSlice(String text, int start, [int? end]) {
  int norm(int index) {
    if (index < 0) return math.max(text.length + index, 0);
    return math.min(index, text.length);
  }

  final begin = norm(start);
  final finish = end == null ? text.length : norm(end);
  if (finish <= begin) return '';
  return text.substring(begin, finish);
}

// ---- bytes, base64 and utf-8 ----
//
// Several providers encrypt or decode binary payloads. These helpers keep the
// byte-level behavior of TextEncoder/atob without depending on it.

/// UTF-8 bytes of [text] (the `TextEncoder` the originals use).
List<int> eUtf8Bytes(String text) => utf8.encode(text);

/// The string for [bytes], decoding UTF-8 with replacement.
String eUtf8String(List<int> bytes) {
  try {
    return utf8.decode(bytes, allowMalformed: true);
  } catch (_) {
    return '';
  }
}

/// The Latin-1 string `atob` returns for base64 [data].
String eAtob(String data) {
  try {
    final bytes = base64.decode(_padBase64(data));
    return String.fromCharCodes(bytes);
  } catch (_) {
    return '';
  }
}

/// Base64 of a Latin-1 string, like `btoa`.
String eBtoa(String text) {
  final bytes = <int>[];
  for (var i = 0; i < text.length; i++) {
    bytes.add(text.codeUnitAt(i) & 0xff);
  }
  return base64.encode(bytes);
}

/// Base64 of raw bytes.
String eBase64Bytes(List<int> bytes) => base64.encode(bytes);

/// Raw bytes of base64 [data], or [] when it is not base64.
List<int> eBytesFromBase64(String data) {
  try {
    return base64.decode(_padBase64(data));
  } catch (_) {
    return const <int>[];
  }
}

String _padBase64(String data) {
  var text = data.replaceAll(RegExp(r'\s+'), '');
  text = text.replaceAll('-', '+').replaceAll('_', '/');
  final remainder = text.length % 4;
  if (remainder == 2) return '$text==';
  if (remainder == 3) return '$text=';
  return text;
}

/// Hex string of [bytes].
String eHex(List<int> bytes) {
  final buffer = StringBuffer();
  for (final byte in bytes) {
    buffer.write((byte & 0xff).toRadixString(16).padLeft(2, '0'));
  }
  return buffer.toString();
}

/// Bytes of a hex string, or [] when it is not hex.
List<int> eUnhex(String hex) {
  final clean = hex.replaceAll(RegExp(r'[^0-9a-fA-F]'), '');
  if (clean.length < 2) return const <int>[];
  final out = <int>[];
  for (var i = 0; i + 1 < clean.length; i += 2) {
    final byte = int.tryParse(clean.substring(i, i + 2), radix: 16);
    if (byte == null) return const <int>[];
    out.add(byte);
  }
  return out;
}

/// XORs [data] with the repeating [key].
List<int> eXor(List<int> data, List<int> key) {
  if (key.isEmpty) return List<int>.from(data);
  final out = <int>[];
  for (var i = 0; i < data.length; i++) {
    out.add((data[i] ^ key[i % key.length]) & 0xff);
  }
  return out;
}

/// Keeps only the low 32 bits of a JS bitwise result, as a signed Dart int
/// would wrap.
int eInt32(int value) {
  final wrapped = value & 0xffffffff;
  return wrapped >= 0x80000000 ? wrapped - 0x100000000 : wrapped;
}

/// Unsigned 32-bit view of [value].
int eUint32(int value) => value & 0xffffffff;

// ---- network ----

/// A GET (or POST) returning the body, or "" on failure.
Future<String> eFetch(
  String url, {
  Map<String, String>? headers,
  String? referer,
  String method = 'GET',
  String body = '',
}) async {
  if (url.isEmpty) return '';
  try {
    return await hostFetch(url,
        headers: headers,
        referer: referer,
        method: method,
        body: body);
  } catch (_) {
    return '';
  }
}

/// A request returning parsed JSON, or null on failure (the JS
/// `fetchJson` the providers share).
Future<dynamic> eFetchJson(
  String url, {
  Map<String, String>? headers,
  String? referer,
}) async {
  final text = await eFetch(url, headers: headers, referer: referer);
  if (text.trim().isEmpty) return null;
  try {
    return hostJsonDecode(text);
  } catch (_) {
    return null;
  }
}

/// A POST with a JSON body, returning parsed JSON or null.
Future<dynamic> ePostJson(
  String url,
  Object? value, {
  Map<String, String>? headers,
}) async {
  try {
    final response = await hostPostJson(url, value, headers: headers);
    final body = es(response['body']);
    if (body.trim().isEmpty) return null;
    return hostJsonDecode(body);
  } catch (_) {
    return null;
  }
}

/// A POST with form fields, returning parsed JSON or null.
Future<dynamic> ePostForm(
  String url,
  Map<String, String> fields, {
  Map<String, String>? headers,
}) async {
  try {
    final response = await hostPostForm(url, fields, headers: headers);
    final body = es(response['body']);
    if (body.trim().isEmpty) return null;
    return hostJsonDecode(body);
  } catch (_) {
    return null;
  }
}

/// The rich request: url after redirects, status, headers, cookies, body.
Future<Map<String, dynamic>> eHttp(
  String url, {
  String method = 'GET',
  Map<String, String>? headers,
  Map<String, String>? cookies,
  String body = '',
  bool followRedirects = true,
}) async {
  if (url.isEmpty) return <String, dynamic>{};
  try {
    return await hostHttp(url,
        method: method,
        headers: headers,
        cookies: cookies,
        body: body,
        followRedirects: followRedirects);
  } catch (_) {
    return <String, dynamic>{};
  }
}

/// The body of an [eHttp] response.
String eHttpBody(Map<String, dynamic> response) => es(response['body']);

/// The final url of an [eHttp] response (after redirects), or [fallback].
String eHttpUrl(Map<String, dynamic> response, String fallback) {
  final url = es(response['url']);
  return url.isEmpty ? fallback : url;
}

/// The cookies of an [eHttp] response as a request header value.
String eHttpCookies(Map<String, dynamic> response) {
  final raw = response['cookies'];
  if (raw is Map) {
    final parts = <String>[];
    for (final entry in raw.entries) {
      parts.add('${es(entry.key)}=${es(entry.value)}');
    }
    return parts.join('; ');
  }
  return es(raw);
}

/// Runs [fn] over every item, in order, keeping a null for each failure
/// (the providers' `runAll`).
Future<List<T?>> eRunAll<T>(
    List<dynamic> items, Future<T?> Function(dynamic item) fn) async {
  final out = <T?>[];
  for (final item in items) {
    try {
      out.add(await fn(item));
    } catch (_) {
      out.add(null);
    }
  }
  return out;
}

// ---- urls, hls and quality ----

/// Resolves [url] against [base] (the providers' `absUrl` helpers).
String eFixUrl(String url, String base) {
  if (url.isEmpty) return '';
  try {
    return hostFixUrl(url, base);
  } catch (_) {
    return url;
  }
}

/// The origin of an absolute url ("https://host").
String eOrigin(String url) {
  final match = RegExp(r'^(https?://[^/]+)').firstMatch(url);
  return match == null ? '' : (match.group(1) ?? '');
}

/// Quality rank for a label like "1080p" (0 when unknown).
int eQualityOf(Object? label) => hostQualityFromName(es(label)) ?? 0;

/// The "1080p" label for a rank.
String eQualityLabel(int quality) => hostQualityLabel(quality);

/// Parses an HLS master playlist into the host's map shape
/// (variants + media), or an empty map when [text] is not a playlist.
Map<String, dynamic> eParseHls(String text, String base) {
  if (!text.contains('#EXTM3U')) return <String, dynamic>{};
  try {
    return hostParseHls(text, base);
  } catch (_) {
    return <String, dynamic>{};
  }
}

/// Fetches and parses an HLS master playlist.
Future<Map<String, dynamic>> eFetchHls(String url,
    {Map<String, String>? headers}) async {
  final text = await eFetch(url, headers: headers);
  return eParseHls(text, url);
}

/// The highest-quality variant url in a parsed playlist, or "".
String eBestVariant(Map<String, dynamic> playlist) {
  var best = '';
  var bestQuality = -1;
  for (final variant in eMapList(playlist['variants'])) {
    final url = es(variant['url']);
    if (url.isEmpty) continue;
    final quality = eInt(variant['quality']);
    if (best.isEmpty || quality > bestQuality) {
      best = url;
      bestQuality = quality;
    }
  }
  return best;
}

/// The subtitle tracks in a parsed playlist, as ESubtitles.
List<ESubtitle> ePlaylistSubtitles(Map<String, dynamic> playlist) {
  final out = <ESubtitle>[];
  for (final media in eMapList(playlist['media'])) {
    if (eLower(media['type']) != 'subtitles') continue;
    final uri = es(media['uri']);
    if (uri.isEmpty) continue;
    final label = es(media['name']).isEmpty
        ? es(media['language'])
        : es(media['name']);
    out.add(ESubtitle(
        url: uri, label: label, language: es(media['language'])));
  }
  return out;
}

/// Sorts streams best first: by height, then quality, keeping order on ties.
List<EStream> eSortStreams(List<EStream> streams) {
  final indexed = <MapEntry<int, EStream>>[
    for (var i = 0; i < streams.length; i++) MapEntry(i, streams[i])
  ];
  indexed.sort((a, b) {
    final byHeight = b.value.height.compareTo(a.value.height);
    if (byHeight != 0) return byHeight;
    final byQuality =
        eQualityOf(b.value.quality).compareTo(eQualityOf(a.value.quality));
    if (byQuality != 0) return byQuality;
    return a.key.compareTo(b.key);
  });
  return [for (final entry in indexed) entry.value];
}

/// Removes streams with a duplicate url, keeping the first.
List<EStream> eDedupe(List<EStream> streams) {
  final seen = <String>{};
  final out = <EStream>[];
  for (final stream in streams) {
    if (stream.url.isEmpty || !seen.add(stream.url)) continue;
    out.add(stream);
  }
  return out;
}

/// Flattens lists of streams, dropping the nulls eRunAll produced.
List<EStream> eGather(List<List<EStream>?> replies) {
  final out = <EStream>[];
  for (final reply in replies) {
    if (reply != null) out.addAll(reply);
  }
  return out;
}

/// Sends sources to the media player while this media call is still running,
/// so playback can start on the first source and the rest keep arriving.
/// Best-effort: a host without the push channel ignores it, and the call's
/// return value still carries the complete result.
void ePushSources(List<EStream> streams,
    {List<ESubtitle> subtitles = const <ESubtitle>[],
    String tag = '',
    int done = 0,
    int total = 0}) {
  if (streams.isEmpty && subtitles.isEmpty) return;
  try {
    hostMediaPush(hostJsonEncode(<String, dynamic>{
      'type': 'sources',
      'tag': tag,
      'done': done,
      'total': total,
      'sources': <Map<String, dynamic>>[
        for (final stream in streams)
          <String, dynamic>{
            'url': stream.url,
            'label': stream.label,
            'quality': eQualityOf(stream.quality),
            'headers': stream.headers,
          }
      ],
      'subtitles': <Map<String, dynamic>>[
        for (final subtitle in subtitles)
          <String, dynamic>{
            'url': subtitle.url,
            'label': subtitle.label,
            'headers': <String, String>{},
          }
      ],
    }));
  } catch (_) {
    // The host has no push channel: the final result still has everything.
  }
}

// ---- tmdb ----
//
// The catalog side of the extension: the sources resolve streams by TMDB id,
// so the provider glue (providers.dart) searches and browses through TMDB.

const String kTmdbApi = 'https://api.themoviedb.org/3';

/// The public TMDB key the original plugins ship with.
const String kTmdbKey = '307b7b8ef035c6aa336900aef4e203bd';

const String kTmdbImage = 'https://image.tmdb.org/t/p/w500';

/// Session cache for TMDB responses: the home entries, details and search all
/// ask for the same titles and a media session repeats them.
final Map<String, Map<String, dynamic>> _tmdbCache =
    <String, Map<String, dynamic>>{};

/// A TMDB request as a map, or an empty map on failure.
Future<Map<String, dynamic>> eTmdb(String path,
    [Map<String, String> extra = const <String, String>{}]) async {
  final query = <String>['api_key=$kTmdbKey', 'language=en-US'];
  for (final entry in extra.entries) {
    query.add('${entry.key}=${Uri.encodeQueryComponent(entry.value)}');
  }
  final key = '$path?${extra.entries.map((e) => '${e.key}=${e.value}').join('&')}';
  final cached = _tmdbCache[key];
  if (cached != null) return cached;
  final data = await eFetchJson('$kTmdbApi$path?${query.join('&')}');
  final map = eMap(data);
  if (map.isNotEmpty) {
    if (_tmdbCache.length >= 300) _tmdbCache.clear();
    _tmdbCache[key] = map;
  }
  return map;
}

/// The TMDB media type of a search result ('movie' or 'tv'), or "".
String eTmdbType(Map<String, dynamic> item) {
  final type = es(item['media_type']);
  if (type == 'movie' || type == 'tv') return type;
  if (item['first_air_date'] != null) return 'tv';
  if (item['release_date'] != null) return 'movie';
  return '';
}

/// A title from a TMDB list/search item.
class ETmdbTitle {
  const ETmdbTitle({
    required this.id,
    required this.type,
    required this.name,
    this.poster = '',
    this.overview = '',
    this.score = '',
    this.year = '',
    this.genres = const <int>[],
    this.language = '',
    this.adult = false,
  });

  final int id;
  final String type;
  final String name;
  final String poster;
  final String overview;
  final String score;
  final String year;
  final List<int> genres;
  final String language;

  /// TMDB's adult flag (NSFW).
  final bool adult;

  /// Anime in TMDB's terms: animation, or Japanese original language.
  bool get isAnime => genres.contains(16) || language == 'ja';

  /// The library url the provider uses to carry this title: tmdb:<id>:<type>.
  String get url => 'tmdb:$id:$type';

  static ETmdbTitle? fromItem(Object? raw) {
    final item = eMap(raw);
    final id = eInt(item['id']);
    final type = eTmdbType(item);
    if (id <= 0 || type.isEmpty) return null;
    final name = es(item['title']).isNotEmpty
        ? es(item['title'])
        : (es(item['name']).isNotEmpty
            ? es(item['name'])
            : es(item['original_title']).isNotEmpty
                ? es(item['original_title'])
                : es(item['original_name']));
    final date = es(item['release_date']).isNotEmpty
        ? es(item['release_date'])
        : es(item['first_air_date']);
    final posterPath = es(item['poster_path']);
    final vote = item['vote_average'];
    final score = vote is num && vote > 0 ? vote.toStringAsFixed(1) : '';
    return ETmdbTitle(
      id: id,
      type: type,
      name: name.isEmpty ? 'Untitled' : name,
      poster: posterPath.isEmpty ? '' : '$kTmdbImage$posterPath',
      overview: es(item['overview']),
      score: score,
      year: date.length >= 4 ? date.substring(0, 4) : '',
      genres: <int>[
        for (final genre in eList(item['genre_ids']))
          if (genre is num) genre.toInt()
      ],
      language: es(item['original_language']),
      adult: item['adult'] == true,
    );
  }

  /// Parses the tmdb:<id>:<type> url back.
  static ETmdbTitle? fromUrl(String url, {String name = '', String poster = ''}) {
    final match = RegExp(r'^tmdb:(\d+):(movie|tv)$').firstMatch(url);
    if (match == null) return null;
    return ETmdbTitle(
      id: int.tryParse(match.group(1) ?? '') ?? 0,
      type: match.group(2) ?? 'movie',
      name: name.isEmpty ? url : name,
      poster: poster,
    );
  }
}

/// TMDB multi-search for [query].
Future<List<ETmdbTitle>> eTmdbSearch(String query) async {
  if (query.trim().isEmpty) return const <ETmdbTitle>[];
  final data = await eTmdb('/search/multi', {'query': query});
  final out = <ETmdbTitle>[];
  for (final item in eList(data['results'])) {
    final title = ETmdbTitle.fromItem(item);
    if (title != null) out.add(title);
  }
  return out;
}

/// TMDB's weekly trending titles (the providers' home rail).
Future<List<ETmdbTitle>> eTmdbTrending() async {
  final data = await eTmdb('/trending/all/week');
  final out = <ETmdbTitle>[];
  for (final item in eList(data['results'])) {
    final title = ETmdbTitle.fromItem(item);
    if (title != null) out.add(title);
  }
  return out;
}

/// TMDB details for a title url (tmdb:<id>:<type>).
Future<Map<String, dynamic>> eTmdbDetails(ETmdbTitle title) =>
    eTmdb('/${title.type}/${title.id}');

/// One episode row from a TMDB season.
class ETmdbEpisode {
  const ETmdbEpisode({
    required this.season,
    required this.episode,
    required this.name,
    this.overview = '',
    this.still = '',
    this.airDate = '',
  });

  final int season;
  final int episode;
  final String name;
  final String overview;
  final String still;
  final String airDate;

  String get label => 'S${season}E$episode${name.isEmpty ? '' : ' · $name'}';

  /// The entry data the provider reads back: type|id|season|episode.
  String data(int tmdbId, String type) => '$type|$tmdbId|$season|$episode';
}

/// Every episode of every season of a TMDB show (bounded so an extension call
/// stays quick).
Future<List<ETmdbEpisode>> eTmdbEpisodes(int tmdbId,
    {int maxSeasons = 12}) async {
  final details = await eTmdb('/tv/$tmdbId');
  final out = <ETmdbEpisode>[];
  var seasons = 0;
  for (final raw in eList(details['seasons'])) {
    final season = eMap(raw);
    final number = eInt(season['season_number']);
    if (number <= 0) continue; // specials
    if (seasons >= maxSeasons) break;
    seasons++;
    final data = await eTmdb('/tv/$tmdbId/season/$number');
    for (final rawEpisode in eList(data['episodes'])) {
      final episode = eMap(rawEpisode);
      final episodeNumber = eInt(episode['episode_number']);
      if (episodeNumber <= 0) continue;
      final stillPath = es(episode['still_path']);
      out.add(ETmdbEpisode(
        season: number,
        episode: episodeNumber,
        name: es(episode['name']),
        overview: es(episode['overview']),
        still: stillPath.isEmpty ? '' : '$kTmdbImage$stillPath',
        airDate: es(episode['air_date']),
      ));
    }
  }
  return out;
}
