// Runs pages in a headless WebView: either sniffs the stream url out of a JS
// player (the first .m3u8 request) or returns the finished page, which reads
// through a Cloudflare challenge.

import 'dart:io';

import 'package:flutter/services.dart';

class StreamSniffer {
  StreamSniffer._();

  static const MethodChannel _channel =
      MethodChannel('com.bytarch.buckme_savings/stream_sniffer');

  /// Loads [url] with [referer] and returns the page's final HTML once it
  /// settles, or null on timeout. The WebView runs the page's JavaScript, so
  /// a Cloudflare challenge is solved before the page is read.
  static Future<Map<String, dynamic>?> fetchPage(
    String url, {
    String? referer,
    int timeoutMs = 30000,
  }) async {
    if (!Platform.isAndroid) return null;
    try {
      final result = await _channel.invokeMethod<Map>('fetch', <String, Object?>{
        'url': url,
        'referer': referer,
        'timeoutMs': timeoutMs,
      });
      return result == null ? null : Map<String, dynamic>.from(result);
    } catch (_) {
      return null;
    }
  }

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
