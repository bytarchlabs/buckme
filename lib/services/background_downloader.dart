import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// Thin wrapper over Android's system DownloadManager (see MainActivity.kt).
///
/// Downloads run in a system service, so they keep going when the app is
/// closed, and Android shows its own progress/completion notification.
class BackgroundDownloader {
  BackgroundDownloader._();
  static final BackgroundDownloader instance = BackgroundDownloader._();

  static const _channel = MethodChannel('com.bytarch.buckme_savings/downloads');

  /// Only Android implements this; elsewhere callers use the in-app download.
  bool get isSupported => !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  /// Starts a download of [url] into the app's external files directory
  /// ([folder] under Downloads, default the models directory). Returns the
  /// system download id, or null when not supported.
  Future<int?> enqueue({
    required String url,
    required String fileName,
    String title = 'BuckMe model',
    String folder = 'models',
    Map<String, String> headers = const {},
  }) async {
    if (!isSupported) return null;
    try {
      return await _channel.invokeMethod<int>('enqueue', {
        'url': url,
        'fileName': fileName,
        'title': title,
        'folder': folder,
        'headers': headers,
      });
    } on PlatformException {
      return null;
    }
  }

  /// Progress of a download: state is running/success/failed/..., plus bytes.
  Future<({String state, int received, int total})> status(int id) async {
    final res = await _channel.invokeMapMethod<String, dynamic>('status', {'id': id});
    if (res == null) return (state: 'missing', received: 0, total: 0);
    return (
      state: res['state']?.toString() ?? 'unknown',
      received: (res['received'] as num?)?.toInt() ?? 0,
      total: (res['total'] as num?)?.toInt() ?? 0,
    );
  }

  /// The downloaded file's path once the download succeeded, else null.
  Future<String?> localPath(int id, String fileName,
          {String folder = 'models'}) =>
      _channel.invokeMethod<String>(
          'localPath', {'id': id, 'fileName': fileName, 'folder': folder});

  Future<void> cancel(int id) async {
    try {
      await _channel.invokeMethod('cancel', {'id': id});
    } catch (_) {}
  }

  /// Cancels the download (if [id] is given) and deletes the file.
  Future<void> delete({
    int? id,
    required String fileName,
    String folder = 'models',
  }) async {
    if (!isSupported) return;
    try {
      await _channel.invokeMethod('delete', {
        'id': id,
        'fileName': fileName,
        'folder': folder,
      });
    } catch (_) {}
  }

  /// Starts an HLS download (playlist segments merged into one file by the
  /// foreground service). [fileName] is the base name, without extension.
  Future<String?> enqueueHls({
    required String id,
    required String url,
    required String fileName,
    String folder = 'media',
    String title = 'BuckMe download',
    Map<String, String> headers = const {},
  }) async {
    if (!isSupported) return null;
    try {
      return await _channel.invokeMethod<String>('enqueueHls', {
        'id': id,
        'url': url,
        'fileName': fileName,
        'folder': folder,
        'title': title,
        'headers': headers,
      });
    } on PlatformException {
      return null;
    }
  }

  /// Progress of an HLS download: state, segments (or bytes) and the final
  /// file path once done.
  Future<
      ({
        String state,
        int received,
        int total,
        int bytes,
        bool paused,
        String? path,
        String? error
      })> hlsStatus(String id) async {
    final res = await _channel
        .invokeMapMethod<String, dynamic>('hlsStatus', {'id': id});
    if (res == null) {
      return (
        state: 'missing',
        received: 0,
        total: 0,
        bytes: 0,
        paused: false,
        path: null,
        error: null
      );
    }
    return (
      state: res['state']?.toString() ?? 'unknown',
      received: (res['received'] as num?)?.toInt() ?? 0,
      total: (res['total'] as num?)?.toInt() ?? 0,
      bytes: (res['bytes'] as num?)?.toInt() ?? 0,
      paused: res['paused'] == true,
      path: res['path']?.toString(),
      error: res['error']?.toString(),
    );
  }

  /// Pauses, resumes or stops a running HLS download ("pause", "resume",
  /// "stop"); the notification actions do the same.
  Future<void> hlsAction(String id, String action) async {
    if (!isSupported) return;
    try {
      await _channel.invokeMethod('hlsAction', {'id': id, 'action': action});
    } catch (_) {}
  }

  /// Cancels an HLS download and deletes its file.
  Future<void> hlsDelete({required String id, String? path}) async {
    if (!isSupported) return;
    try {
      await _channel
          .invokeMethod('hlsDelete', {'id': id, 'path': path});
    } catch (_) {}
  }
}
