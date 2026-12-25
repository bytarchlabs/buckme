// Stream source providers, in the spirit of CloudStream's MainAPI:
// homeItems -> search -> load -> loadLinks, one small class per source.
//
// Only public or freely licensed sources belong here. Every provider uses
// the host's https GET (hostFetch) and returns plain data objects; nothing in
// this file touches the network directly.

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

  /// 'Movie', 'TV', ... (CloudStream's TvType).
  final String type;
}

/// One playable row on a title page (an episode, a channel, a film).
class Entry {
  const Entry({required this.name, this.subtitle, this.data = '', this.url = ''});

  final String name;
  final String? subtitle;

  /// What the provider already knows will play (a direct media url).
  final String data;

  /// The host page to extract a stream from when [data] is empty (e.g. a
  /// Mediafire or Sendvid page: the host runs its native extractor).
  final String url;
}

/// The title page: the metadata CloudStream shows plus the playable entries.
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
  const StreamLinks({required this.videoUrl, this.subtitleUrl, this.headers});

  final String videoUrl;
  final String? subtitleUrl;
  final dynamic headers;
}

/// A source. Implement each method with hostFetch.
abstract class Provider {
  String get id;
  String get name;
  String get description;

  /// The provider's own site, opened by "Open in browser".
  String get siteUrl;

  /// The Home rails.
  Future<List<MediaTitle>> homeItems();
  Future<List<MediaTitle>> search(String query);
  Future<TitleDetails> load(MediaTitle title);
  Future<StreamLinks?> loadLinks(MediaTitle title, Entry entry);
}

/// The message of an error, without Dart's "Exception: " prefix.
String shortError(Object e) => e.toString().replaceFirst('Exception: ', '');

// ---- archive.org (public-domain films) ----

class ArchiveOrgProvider extends Provider {
  @override
  String get id => 'archive_org';
  @override
  String get name => 'Internet Archive';
  @override
  String get description => 'Public-domain films and videos, free to watch';
  @override
  String get siteUrl => 'https://archive.org';

  static const String _base = 'https://archive.org';

  @override
  Future<List<MediaTitle>> homeItems() async {
    final raw = await hostFetch('$_base/advancedsearch.php'
        '?q=mediatype%3A(movies)+AND+collection%3A(feature_films)'
        '&fl%5B%5D=identifier&fl%5B%5D=title&fl%5B%5D=year&fl%5B%5D=avg_rating'
        '&sort%5B%5D=downloads+desc&rows=24&page=1&output=json');
    return _titles(raw);
  }

  @override
  Future<List<MediaTitle>> search(String query) async {
    final q = Uri.encodeQueryComponent(query);
    final raw = await hostFetch('$_base/advancedsearch.php'
        '?q=$q+AND+mediatype%3A(movies)'
        '&fl%5B%5D=identifier&fl%5B%5D=title&fl%5B%5D=year&fl%5B%5D=avg_rating'
        '&rows=24&page=1&output=json');
    return _titles(raw);
  }

  List<MediaTitle> _titles(String raw) {
    final decoded = hostJsonDecode(raw);
    if (decoded is! Map<String, dynamic>) return [];
    final response = decoded['response'];
    if (response is! Map<String, dynamic>) return [];
    final docs = response['docs'];
    if (docs is! List) return [];
    return [
      for (final d in docs)
        if (d is Map<String, dynamic> &&
            (d['identifier'] ?? '').toString().isNotEmpty)
          MediaTitle(
            name: (d['title'] ?? d['identifier']).toString(),
            url: '$id:${d['identifier']}',
            providerId: id,
            providerName: name,
            posterUrl: '$_base/services/img/${d['identifier']}',
            score: _score(d['avg_rating']),
            quality: 'HD',
            type: 'Movie',
          )
    ];
  }

  @override
  Future<TitleDetails> load(MediaTitle title) async {
    final identifier = title.url.split(':').last;
    final raw = await hostFetch('$_base/metadata/$identifier');
    final decoded = hostJsonDecode(raw);
    final meta = decoded is Map<String, dynamic> ? decoded : const {};
    final files = meta['files'] is List ? meta['files'] as List : const [];
    final entries = <Entry>[];
    for (final f in files) {
      if (f is! Map) continue;
      final name = (f['name'] ?? '').toString();
      if (name.toLowerCase().endsWith('.mp4')) {
        entries.add(Entry(
          name: (f['title'] ?? name).toString(),
          subtitle: _mb(f['size']),
          data: '$_base/download/$identifier/${Uri.encodeComponent(name)}',
        ));
      }
    }
    return TitleDetails(
      description: _text(meta['description']),
      posterUrl: '$_base/services/img/$identifier',
      type: 'Movie',
      year: (meta['year'] ?? '').toString(),
      score: _score(meta['avg_rating']),
      status: '',
      tags: _list(meta['subject']),
      cast: _list(meta['director']),
      entries: entries.isEmpty
          ? [Entry(name: 'Play', data: '$_base/download/$identifier/')]
          : entries,
    );
  }

  @override
  Future<StreamLinks?> loadLinks(MediaTitle title, Entry entry) async {
    if (entry.data.isEmpty) return null;
    return StreamLinks(videoUrl: entry.data);
  }

  static String _score(Object? raw) {
    final v = double.tryParse('$raw') ?? 0;
    if (v <= 0) return '';
    return v.toStringAsFixed(1);
  }

  static String _mb(Object? size) {
    final bytes = int.tryParse('$size') ?? 0;
    if (bytes <= 0) return '';
    return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
  }

  /// A metadata field that is a string, a list or HTML: flattened to text.
  static String _text(Object? raw) {
    if (raw == null) return '';
    if (raw is List) {
      return raw.map((e) => _text(e)).where((e) => e.isNotEmpty).join('\n');
    }
    final noTags = raw.toString().replaceAll(RegExp(r'<[^>]*>'), ' ');
    return noTags.replaceAll(RegExp(r'\s+'), ' ').trim();
  }

  static List<String> _list(Object? raw) {
    if (raw == null) return const [];
    if (raw is List) return [for (final e in raw) e.toString()];
    final text = raw.toString().trim();
    return text.isEmpty ? const [] : [text];
  }
}

/// Every provider the Streams extension ships.
final List<Provider> kProviders = [ArchiveOrgProvider()];

Provider? providerById(String id) {
  for (final p in kProviders) {
    if (p.id == id) return p;
  }
  return null;
}
