// The data objects an extension provider returns, and the provider
// contract itself. Shared by providers.dart and the standalone providers
// (livesports_provider.dart).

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

/// One named row of the home screen (Trending, Popular Movies, ...).
class MediaRow {
  const MediaRow({required this.title, required this.items, this.type = ''});

  final String title;

  /// The content type of the row (Movies, TV Shows, Anime, ...), shown as a
  /// chip and used to keep rows of a type together.
  final String type;
  final List<MediaTitle> items;
}

/// A source. Every provider returns plain data objects.
abstract class Provider {
  String get id;
  String get name;
  String get description;
  String get siteUrl;

  /// The provider's content type shown as a group in the provider sheet
  /// (Movies, TV Shows, Anime, ...). Empty means no group.
  String get category => '';

  /// The provider's home rail.
  Future<List<MediaTitle>> homeItems();

  /// The provider's home rows. One row named after the provider by default;
  /// providers with a richer home (several TMDB shelves, a catalog) override
  /// it.
  Future<List<MediaRow>> homeRows() async =>
      <MediaRow>[MediaRow(title: name, items: await homeItems())];

  Future<List<MediaTitle>> search(String query);
  Future<TitleDetails> load(MediaTitle title);
  Future<StreamLinks?> loadLinks(MediaTitle title, Entry entry);

  /// Resolves just the first playable stream. Downloads use it so the
  /// interpreter is not kept busy resolving every source after one is
  /// already downloading; providers that cannot stop early just resolve all.
  Future<StreamLinks?> loadFirstLink(MediaTitle title, Entry entry) =>
      loadLinks(title, entry);
}

