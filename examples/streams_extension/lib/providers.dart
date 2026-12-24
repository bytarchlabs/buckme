// Stream source providers, in the spirit of CloudStream's MainAPI:
// search -> load -> loadLinks, one small class per source.
//
// Only public or freely licensed sources belong here. Every provider uses
// the host's https GET (hostFetch) and returns plain data objects; nothing in
// this file touches the network directly.

import 'ext_api.dart';

/// One search result: where it came from and how to open it.
class MediaTitle {
  const MediaTitle({
    required this.name,
    required this.url,
    required this.providerId,
    required this.providerName,
  });

  final String name;
  final String url;
  final String providerId;
  final String providerName;
}

/// One playable row on a title page (an episode, a channel, a film).
class Entry {
  const Entry({required this.name, this.subtitle, this.data = ''});

  final String name;
  final String? subtitle;
  final String data;
}

/// The title page: description, poster and the playable entries.
class TitleDetails {
  const TitleDetails({
    this.description = '',
    this.posterUrl = '',
    required this.entries,
  });

  final String description;
  final String posterUrl;
  final List<Entry> entries;
}

/// What loadLinks found: a stream and an optional subtitle file.
class StreamLinks {
  const StreamLinks({required this.videoUrl, this.subtitleUrl});

  final String videoUrl;
  final String? subtitleUrl;
}

/// A source. Implement each method with hostFetch.
abstract class Provider {
  String get id;
  String get name;
  String get description;

  Future<List<MediaTitle>> search(String query);
  Future<TitleDetails> load(MediaTitle title);
  Future<StreamLinks?> loadLinks(MediaTitle title, Entry entry);
}

// ---- archive.org (public-domain films) ----

class ArchiveOrgProvider extends Provider {
  @override
  String get id => 'archive_org';
  @override
  String get name => 'Internet Archive';
  @override
  String get description => 'Public-domain films and videos, free to watch';

  static const String _base = 'https://archive.org';

  @override
  Future<List<MediaTitle>> search(String query) async {
    final q = Uri.encodeQueryComponent(query);
    final raw = await hostFetch(
        '$_base/advancedsearch.php?q=$q+AND+mediatype%3A(movies)&fl%5B%5D=identifier'
        '&fl%5B%5D=title&rows=20&page=1&output=json');
    final decoded = hostJsonDecode(raw);
    if (decoded is! Map<String, dynamic>) return [];
    final response = decoded['response'];
    if (response is! Map<String, dynamic>) return [];
    final docs = response['docs'];
    if (docs is! List) return [];
    return [
      for (final d in docs)
        if (d is Map<String, dynamic> && (d['identifier'] ?? '').toString().isNotEmpty)
          MediaTitle(
            name: (d['title'] ?? d['identifier']).toString(),
            url: '$id:${d['identifier']}',
            providerId: id,
            providerName: name,
          )
    ];
  }

  @override
  Future<TitleDetails> load(MediaTitle title) async {
    final identifier = title.url.split(':').last;
    final raw = await hostFetch('$_base/metadata/$identifier');
    final decoded = hostJsonDecode(raw);
    final description =
        decoded is Map<String, dynamic> ? (decoded['description'] ?? '').toString() : '';
    final files = decoded is Map<String, dynamic> && decoded['files'] is List
        ? decoded['files'] as List
        : const [];
    final videos = <Map<String, dynamic>>[];
    for (final f in files) {
      if (f is! Map) continue;
      final name = (f['name'] ?? '').toString();
      if (name.toLowerCase().endsWith('.mp4')) {
        videos.add(Map<String, dynamic>.from(f));
      }
    }
    final entries = [
      for (final v in videos)
        Entry(
          name: (v['title'] ?? v['name']).toString(),
          subtitle: _mb(v['size']),
          data: '$_base/download/$identifier/${Uri.encodeComponent(v['name'] as String)}',
        )
    ];
    return TitleDetails(
      description: _stripHtml(description),
      posterUrl: '$_base/services/img/$identifier',
      entries: entries.isEmpty
          ? [
              Entry(
                  name: 'Play',
                  data: '$_base/download/$identifier/')
            ]
          : entries,
    );
  }

  @override
  Future<StreamLinks?> loadLinks(MediaTitle title, Entry entry) async {
    if (entry.data.isEmpty) return null;
    return StreamLinks(videoUrl: entry.data);
  }

  static String _mb(Object? size) {
    final bytes = int.tryParse('$size') ?? 0;
    if (bytes <= 0) return '';
    return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
  }

  static String _stripHtml(String s) {
    final noTags = s.replaceAll(RegExp(r'<[^>]*>'), ' ');
    return noTags.replaceAll(RegExp(r'\s+'), ' ').trim();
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
