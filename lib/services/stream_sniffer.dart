// Sniffs a stream url out of a JS player page: the native side loads the
// page in a headless WebView and reports the first .m3u8 request it makes.

import 'dart:io';

import 'package:flutter/services.dart';

class StreamSniffer {
  StreamSniffer._();

  static const MethodChannel _channel =
      MethodChannel('com.bytarch.buckme_savings/stream_sniffer');

  /// Loads [url] with [referer] and waits up to [timeoutMs] for a .m3u8
  /// request. Returns `{url, headers}` (the request's own headers) or null
  /// when the page never asks for one.
  static Future<Map<String, dynamic>?> sniff(
    String url, {
    String? referer,
    int timeoutMs = 20000,
  }) async {
    if (!Platform.isAndroid) return null;
    try {
      final result = await _channel.invokeMethod<Map>('sniff', <String, Object?>{
        'url': url,
        'referer': referer,
        'timeoutMs': timeoutMs,
      });
      return result == null ? null : Map<String, dynamic>.from(result);
    } catch (_) {
      return null;
    }
  }
}
