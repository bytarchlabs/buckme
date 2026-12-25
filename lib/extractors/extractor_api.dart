// The native extractor framework, in the spirit of CloudStream's
// ExtractorApi.
//
// An extractor turns a page URL (a video host's watch page) into the direct
// stream links inside it. Each extractor is a small class with a mainUrl and
// a getUrl() that fetches the page, finds the media URL with regular
// expressions and returns ExtractorLink objects.
//
// Only GET + regex + JSON extractors: the JS-only embed resolvers are not
// here, since the app has no JavaScript engine for them.
//
// The fetch and decode hooks are injected: ExtensionHostApi passes its
// permission-checked HTTP fetcher, and tests pass saved pages.

import 'dart:convert';

import 'package:http/http.dart' as http;

import 'html.dart';

/// Fetches a page as text; throws on a failed request.
typedef ExtractorFetch = Future<String> Function(String url);

/// Decodes JSON text into maps/lists; throws on invalid JSON.
typedef ExtractorDecode = Object? Function(String source);

/// The default fetcher: https GET with the same limits as the host bridge.
Future<String> defaultExtractorFetch(String url) async {
  final uri = Uri.tryParse(url);
  if (uri == null ||
      uri.scheme != 'https' ||
      uri.host.isEmpty ||
      uri.fragment.isNotEmpty) {
    throw ArgumentError('only https:// URLs are allowed');
  }
  final client = http.Client();
  try {
    final response =
        await client.get(uri).timeout(const Duration(seconds: 15));
    final body = response.body;
    return body.length > 200000 ? body.substring(0, 200000) : body;
  } finally {
    client.close();
  }
}

/// The default JSON decoder.
Object? defaultExtractorDecode(String source) => jsonDecode(source);

abstract class ExtractorApi {
  ExtractorApi({ExtractorFetch? fetch, ExtractorDecode? decode})
      : _fetch = fetch ?? defaultExtractorFetch,
        _decode = decode ?? defaultExtractorDecode;

  final ExtractorFetch _fetch;
  final ExtractorDecode _decode;

  String get name;
  String get mainUrl;

  /// The stream links found in [url]. Throws when the page cannot be parsed.
  Future<List<ExtractorLink>> getUrl(String url, {String? referer});

  /// The canonical page for an id, e.g. `$mainUrl/e/$id`.
  String getExtractorUrl(String id) => '$mainUrl/$id';

  /// Fetches [url] with the injected fetcher.
  Future<String> fetchText(String url) => _fetch(url);

  /// Decodes JSON with the injected decoder.
  Object? decodeJson(String source) => _decode(source);

  /// Splits [streamUrl] into its variants by fetching the playlist (a media
  /// playlist is returned as itself). One fetch is enough: the variants are
  /// links to the host's own player.
  Future<List<ExtractorLink>> resolveM3u8(String streamUrl,
      {String name = 'm3u8'}) async {
    var text = '';
    try {
      text = await fetchText(streamUrl);
    } catch (_) {
      return [
        ExtractorLink(
            source: name, name: name, url: streamUrl, isM3u8: true)
      ];
    }
    final variants = parseM3u8(text, streamUrl);
    if (variants.isEmpty) {
      return [
        ExtractorLink(
            source: name, name: name, url: streamUrl, isM3u8: true)
      ];
    }
    final links = <ExtractorLink>[];
    for (final v in variants) {
      links.add(ExtractorLink(
        source: name,
        name: v.quality == null ? name : '${v.quality}p',
        url: v.url,
        quality: v.quality,
        isM3u8: true,
      ));
    }
    return links;
  }

  /// The links a jwplayer setup script holds (CloudStream's JwPlayerHelper):
  /// the "sources" files, or failing that any HLS url in the script.
  List<ExtractorLink> jwPlayerLinks(String script, {required String base}) {
    final links = <ExtractorLink>[];
    for (final block in allMatches(script, '"?sources"?:\\s*(\\[.*?\\])')) {
      final raw = block.group(1) ?? '';
      var marked = raw;
      for (final key in ['file', 'label', 'type']) {
        marked = marked.replaceAll(
            RegExp('"?' + key + '"?:'), '"' + key + '":');
      }
      dynamic data;
      try {
        data = decodeJson(marked);
      } catch (_) {
        try {
          final fixed = marked
              .replaceAll("'", '"')
              .replaceAll(RegExp(r',\s*}'), '}')
              .replaceAll(RegExp(r',\s*\]'), ']');
          data = decodeJson(fixed);
        } catch (_) {
          data = null;
        }
      }
      if (data is! List) continue;
      for (final item in data) {
        if (item is! Map) continue;
        final file = (item['file'] ?? '').toString();
        if (file.isEmpty) continue;
        final label = (item['label'] ?? 'JWPlayer').toString();
        links.add(ExtractorLink(
          source: 'JWPlayer',
          name: label,
          url: fixUrl(file, base),
          quality: qualityFromName(label),
          referer: base,
          isM3u8: file.contains('.m3u8') || file.contains('.txt'),
        ));
      }
    }
    if (links.isEmpty) {
      for (final m
          in allMatches(script, "file\\s*:\\s*['\"]([^'\"]+)['\"]")) {
        final file = m.group(1) ?? '';
        if (file.isEmpty) continue;
        if (!file.startsWith('http') && !file.startsWith('/')) continue;
        links.add(ExtractorLink(
          source: 'JWPlayer',
          name: 'JWPlayer',
          url: fixUrl(file, base),
          referer: base,
          isM3u8: file.contains('.m3u8') || file.contains('.txt'),
        ));
      }
    }
    if (links.isEmpty) {
      for (final m in allMatches(
          script, "[:=]\\s*['\"]([^'\"\\s]+(?:\\.m3u8|master\\.txt)[^'\"\\s]*)['\"]")) {
        final url = m.group(1) ?? '';
        if (url.isEmpty) continue;
        links.add(ExtractorLink(
          source: 'JWPlayer',
          name: 'JWPlayer',
          url: fixUrl(url, base),
          referer: base,
          isM3u8: true,
        ));
      }
    }
    return links;
  }
}

/// One playable link an extractor found.
class ExtractorLink {
  const ExtractorLink({
    required this.source,
    required this.name,
    required this.url,
    this.quality,
    this.referer,
    this.isM3u8 = false,
  });

  /// The extractor that found it.
  final String source;

  /// A label for the link (the file name, the quality, ...).
  final String name;
  final String url;
  final int? quality;
  final String? referer;
  final bool isM3u8;
}
