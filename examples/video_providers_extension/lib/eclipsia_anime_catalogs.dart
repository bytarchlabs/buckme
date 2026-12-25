// The Kitsu and AniList anime catalogs, ported from the Eclipsia
// `eclipsia-anime` module (catalog/kitsu/EclipsiaKitsuApi.kt and
// catalog/anilist/EclipsiaAnilistApi.kt).
//
// Both list anime by shelf or by search text; the Eclipsia provider maps each
// hit to a TMDB title (the id its stream sources resolve) before showing it.

import 'eclipsia_framework.dart';

/// A metadata catalog that lists anime and leaves the stream mapping to the
/// provider.
abstract class EAnimeCatalog {
  String get id;
  String get name;

  /// Shelf or search hits, each `{title, year}` (best first).
  Future<List<Map<String, dynamic>>> list({String query = '', int page = 1});
}

/// AniList's GraphQL catalog.
class EAniListCatalog implements EAnimeCatalog {
  const EAniListCatalog();

  @override
  String get id => 'anilist';

  @override
  String get name => 'AniList';

  static const String _endpoint = 'https://graphql.anilist.co';

  static const String _fragment = '''
    title { romaji english native }
    startDate { year }
    coverImage { large }
    format
    episodes
  ''';

  @override
  Future<List<Map<String, dynamic>>> list(
      {String query = '', int page = 1}) async {
    final search = query.trim();
    final String body;
    final Map<String, dynamic> variables;
    if (search.isEmpty) {
      body = 'query(\$p: Int) { Page(page: \$p, perPage: 20) { media(type: ANIME, sort: POPULARITY_DESC) { $_fragment } } }';
      variables = <String, dynamic>{'p': page};
    } else {
      body = 'query(\$s: String, \$p: Int) { Page(page: \$p, perPage: 20) { media(search: \$s, type: ANIME, sort: SEARCH_MATCH) { $_fragment } } }';
      variables = <String, dynamic>{'s': search, 'p': page};
    }
    final response = await ePostJson(_endpoint,
        <String, dynamic>{'query': body, 'variables': variables},
        headers: <String, String>{'Accept': 'application/json'});
    final pageData = eMap(eMap(eMap(response)['data'])['Page']);
    final out = <Map<String, dynamic>>[];
    for (final raw in eMapList(pageData['media'])) {
      final media = eMap(raw);
      final titles = eMap(media['title']);
      final title = es(titles['english']).isNotEmpty
          ? es(titles['english'])
          : (es(titles['romaji']).isNotEmpty
              ? es(titles['romaji'])
              : es(titles['native']));
      if (title.isEmpty) continue;
      out.add(<String, dynamic>{
        'title': title,
        'year': eInt(eMap(media['startDate'])['year']),
      });
    }
    return out;
  }
}

/// Kitsu's JSON:API catalog.
class EKitsuCatalog implements EAnimeCatalog {
  const EKitsuCatalog();

  @override
  String get id => 'kitsu';

  @override
  String get name => 'Kitsu';

  static const String _endpoint = 'https://kitsu.io/api/edge/anime';

  static const String _fields =
      'fields[anime]=canonicalTitle,titles,startDate,posterImage,subtype'
      '&page%5Blimit%5D=20';

  @override
  Future<List<Map<String, dynamic>>> list(
      {String query = '', int page = 1}) async {
    final search = query.trim();
    final url = search.isEmpty
        ? '$_endpoint?$_fields&sort=popularityRank'
        : '$_endpoint?$_fields&filter%5Btext%5D=${Uri.encodeQueryComponent(search)}';
    final data = await eFetchJson(url, headers: <String, String>{
      'Accept': 'application/vnd.api+json',
    });
    final out = <Map<String, dynamic>>[];
    for (final raw in eList(eMap(data)['data'])) {
      final attributes = eMap(eMap(raw)['attributes']);
      final titles = eMap(attributes['titles']);
      final title = es(attributes['canonicalTitle']).isNotEmpty
          ? es(attributes['canonicalTitle'])
          : (es(titles['en']).isNotEmpty
              ? es(titles['en'])
              : es(titles['en_jp']));
      if (title.isEmpty) continue;
      final start = es(attributes['startDate']);
      out.add(<String, dynamic>{
        'title': title,
        'year': start.length >= 4 ? (int.tryParse(start.substring(0, 4)) ?? 0) : 0,
      });
    }
    return out;
  }
}
