// The Android NewPipe bridge: YouTube resolving (signature deciphering,
// muxed and HLS streams) runs in Kotlin through NewPipeExtractor, exposed by
// MainActivity on a MethodChannel. Other platforms return nothing.

import 'dart:io';

import 'package:flutter/services.dart';

import '../extractors/extractor_api.dart';

/// Calls the native YouTube resolver.
class YoutubeNative {
  YoutubeNative._();

  static const MethodChannel _channel =
      MethodChannel('com.bytarch.buckme_savings/youtube');

  /// The streams [url] serves, as extractor links (empty off Android or when
  /// the native side cannot resolve it).
  static Future<List<ExtractorLink>> resolve(String url) async {
    if (!Platform.isAndroid) return const [];
    final raw = await _channel.invokeMethod<List<Object?>>(
        'resolve', <String, String>{'url': url});
    if (raw == null) return const [];
    final links = <ExtractorLink>[];
    for (final item in raw) {
      if (item is! Map) continue;
      final link = (item['url'] ?? '').toString();
      if (link.isEmpty) continue;
      final quality = item['quality'];
      links.add(ExtractorLink(
        source: 'YouTube',
        name: (item['label'] ?? 'YouTube').toString(),
        url: link,
        quality: quality is num && quality != 0 ? quality.toInt() : null,
        isM3u8: item['isM3u8'] == true || link.contains('.m3u8'),
      ));
    }
    return links;
  }
}

