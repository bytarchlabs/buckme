// Eclipsia: one media provider over the 53 ported Eclipsia sources.
//
// The provider lifecycle:
//   homeItems()      -> TMDB trending
//   search(query)    -> TMDB multi search
//   load(title)      -> TMDB details and the title's playable entries
//   loadLinks(entry) -> every source's streams, pushed to the player as
//                       they resolve so playback starts on the first one
//
// The catalog is TMDB because the Eclipsia sources resolve streams by TMDB
// id; the sources themselves are in eclipsia_sources.dart.

import 'eclipsia_framework.dart';
import 'eclipsia_sources.dart';
import 'ext_api.dart';

import 'ext_api.dart';

/// One title: where it came from, its poster and the card badges.
class MediaTitle {
  const MediaTitle({
    required this.name,
    required this.url,
    required this.providerId,
    required this.providerName,
    this.posterUrl = '',
    this.score = '',
    this.episode = '',
    this.quality = '',
    this.isDub = false,
    this.isSub = false,
    this.type = '',
  });

  final String name;
  final String url;
  final String providerId;
  final String providerName;
  final String posterUrl;
  final String score;
  final String episode;
  final String quality;
  final bool isDub;
  final bool isSub;

  /// 'Movie', 'TV', 'Music', 'Live', ... media type.
  final String type;
}

/// One playable row on a title page (an episode, a channel, a film).
class Entry {
  const Entry({required this.name, this.subtitle, this.data = '', this.url = ''});

  final String name;
  final String? subtitle;

  /// What the provider already knows will play (a direct media url).
  final String data;

  /// The host page to extract a stream from when [data] is empty.
  final String url;
}

/// The title page: the metadata shown plus the playable entries.
class TitleDetails {
  const TitleDetails({
    this.description = '',
    this.posterUrl = '',
    this.type = '',
    this.year = '',
    this.score = '',
    this.status = '',
    this.tags = const [],
    this.cast = const [],
    this.trailerUrl = '',
    required this.entries,
  });

  final String description;
  final String posterUrl;
  final String type;
  final String year;
  final String score;
  final String status;
  final List<String> tags;
  final List<String> cast;
  final String trailerUrl;
  final List<Entry> entries;
}

/// What loadLinks found: a stream, an optional subtitle file and the request
/// headers the stream needs (e.g. Referer).
class StreamLinks {
  const StreamLinks({
    required this.videoUrl,
    this.subtitleUrl,
    this.headers,
    this.sources = const [],
    this.subtitles = const [],
  });

  final String videoUrl;
  final String? subtitleUrl;
  final dynamic headers;

  /// Extra playable sources, best first, each with url, label, quality and
  /// headers. The player lists them so the user can switch server.
  final List<Map<String, dynamic>> sources;

  /// Extra subtitle tracks, each with url, label and headers.
  final List<Map<String, dynamic>> subtitles;
}

/// A source. Every provider returns plain data objects.
abstract class Provider {
  String get id;
  String get name;
  String get description;
  String get siteUrl;

  /// The provider's home rail.
  Future<List<MediaTitle>> homeItems();
  Future<List<MediaTitle>> search(String query);
  Future<TitleDetails> load(MediaTitle title);
  Future<StreamLinks?> loadLinks(MediaTitle title, Entry entry);
}

// ---- Eclipsia sources ----
//
// Each Eclipsia source is a CloudStream-style stream resolver keyed by TMDB
// id. The catalog around it (home, search, details, episodes) is TMDB, shared
// by every source; the source itself only resolves streams.

class EclipsiaProvider extends Provider {
  EclipsiaProvider();

  /// The Eclipsia sources, tried in this order.
  List<ESource> get sources => kESources;

  @override
  String get id => 'eclipsia';

  @override
  String get name => 'Eclipsia';

  @override
  String get description =>
      'Movie and TV streams from ${kESources.length} Eclipsia sources';

  @override
  String get siteUrl => 'https://eclipsia.dpdns.org';

  MediaTitle _titleOf(ETmdbTitle t) => MediaTitle(
        name: t.year.isEmpty ? t.name : '${t.name} (${t.year})',
        url: t.url,
        providerId: id,
        providerName: name,
        posterUrl: t.poster,
        score: t.score,
        type: t.type == 'tv' ? 'TV' : 'Movie',
      );

  @override
  Future<List<MediaTitle>> homeItems() async {
    final titles = await eTmdbTrending();
    return [for (final t in titles) _titleOf(t)];
  }

  @override
  Future<List<MediaTitle>> search(String query) async {
    final titles = await eTmdbSearch(query);
    return [for (final t in titles) _titleOf(t)];
  }

  @override
  Future<TitleDetails> load(MediaTitle title) async {
    final t = ETmdbTitle.fromUrl(title.url,
        name: title.name, poster: title.posterUrl);
    if (t == null) {
      return const TitleDetails(entries: []);
    }
    final details = await eTmdbDetails(t);
    final entries = <Entry>[];
    if (t.type == 'movie') {
      entries.add(Entry(
          name: 'Play ┬╖ Movie', subtitle: name, data: 'movie|${t.id}|0|0'));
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
        entries.add(Entry(name: 'Play ┬╖ S1E1', subtitle: name, data: 'tv|${t.id}|1|1'));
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
  Future<StreamLinks?> loadLinks(MediaTitle title, Entry entry) async {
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
    final all = <EStream>[];
    // Resolve every source in order. Each hit is pushed to the player right
    // away so playback can start on the first one while the rest load; the
    // call returns the complete sorted list at the end.
    for (final source in sources) {
      List<EStream> found;
      try {
        found = await source.streams(query);
      } catch (_) {
        found = const <EStream>[];
      }
      if (found.isEmpty) continue;
      all.addAll(found);
      final subtitles = <ESubtitle>[];
      for (final stream in found) {
        subtitles.addAll(stream.subtitles);
      }
      ePushSources(found, subtitles: subtitles, tag: entry.data);
    }
    final ordered = eSortStreams(eDedupe(all));
    if (ordered.isEmpty) return null;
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

