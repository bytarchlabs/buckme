import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_chrome_cast/flutter_chrome_cast.dart';

/// Thin wrapper around the Google Cast plugin, used by the media player.
///
/// Discovery is only active while the device picker is open. The default
/// receiver (`CC1AD845`) handles direct MP4/WebM/HLS/DASH URLs. A source that
/// needs custom HTTP headers cannot send them to that receiver; the caller
/// still allows it to try and shows a warning.
class CastService {
  CastService._();

  static final CastService instance = CastService._();

  static const String _defaultReceiverAppId =
      GoogleCastDiscoveryCriteria.kDefaultApplicationId;

  Future<bool>? _initializing;
  bool _initialized = false;

  /// Google Cast is available on Android and iOS builds.
  bool get isSupported =>
      !kIsWeb && (Platform.isAndroid || Platform.isIOS);

  bool get isInitialized => _initialized;

  bool get isCasting => GoogleCastSessionManager.instance.hasConnectedSession;

  GoogleCastSession? get currentSession =>
      GoogleCastSessionManager.instance.currentSession;

  Stream<GoogleCastSession?> get sessionStream =>
      GoogleCastSessionManager.instance.currentSessionStream;

  String get deviceName => currentSession?.device?.friendlyName ?? '';

  /// Initializes the Cast context once. Safe to call from main() and from
  /// every entry point that may be reached before that call finishes.
  Future<void> initialize() async {
    if (!isSupported) return;
    if (_initialized) return;
    final pending = _initializing ??= _initialize();
    try {
      await pending;
    } finally {
      _initializing = null;
    }
  }

  Future<bool> _initialize() async {
    final options = Platform.isAndroid
        ? GoogleCastOptionsAndroid(
            appId: _defaultReceiverAppId,
            stopCastingOnAppTerminated: false,
          )
        : IOSGoogleCastOptions(
            GoogleCastDiscoveryCriteriaInitialize.initWithApplicationID(
              _defaultReceiverAppId,
            ),
            stopCastingOnAppTerminated: false,
          );
    final result = await GoogleCastContext.instance
        .setSharedInstanceWithOptions(options);
    _initialized = result;
    return result;
  }

  Future<void> startDiscovery() async {
    await initialize();
    await GoogleCastDiscoveryManager.instance
        .startDiscovery(activeScan: true);
  }

  Future<void> stopDiscovery() async {
    if (!isSupported) return;
    try {
      await GoogleCastDiscoveryManager.instance.stopDiscovery();
    } catch (_) {
      // The plugin can throw when discovery was never started.
    }
  }

  List<GoogleCastDevice> get devices =>
      GoogleCastDiscoveryManager.instance.devices;

  Stream<List<GoogleCastDevice>> get devicesStream =>
      GoogleCastDiscoveryManager.instance.devicesStream;

  bool isConnectedTo(GoogleCastDevice device) {
    final current = currentSession?.device;
    if (current == null) return false;
    return current.deviceID == device.deviceID;
  }

  /// Connects to [device] and waits for the receiver session to become
  /// connected before returning.
  Future<bool> connect(GoogleCastDevice device) async {
    final sessions = GoogleCastSessionManager.instance;
    final started = await sessions.startSessionWithDevice(device);
    if (!started) return false;
    if (sessions.hasConnectedSession) return true;
    try {
      await sessions.currentSessionStream
          .firstWhere(
            (session) =>
                session?.connectionState == GoogleCastConnectState.connected,
          )
          .timeout(const Duration(seconds: 20));
      return true;
    } on TimeoutException {
      return false;
    }
  }

  Future<void> endSession() async {
    if (!isSupported) return;
    try {
      await GoogleCastSessionManager.instance.endSessionAndStopCasting();
    } catch (_) {
      // The receiver may already have ended the session.
    }
  }

  /// Loads a direct stream URL on the currently connected receiver.
  Future<void> load({
    required String url,
    required String title,
    String subtitle = '',
    bool live = false,
  }) async {
    final uri = Uri.tryParse(url);
    if (uri == null || !uri.hasScheme) {
      throw const FormatException('This source does not have a castable URL.');
    }
    if (uri.scheme == 'file') {
      throw const FormatException(
        'Local files cannot be cast. Pick a streaming source instead.',
      );
    }
    final contentType = _contentType(uri);
    final information = GoogleCastMediaInformation(
      contentId: url,
      contentUrl: uri,
      contentType: contentType,
      streamType: live
          ? CastMediaStreamType.live
          : CastMediaStreamType.buffered,
      metadata: GoogleCastMovieMediaMetadata(
        title: title,
        subtitle: subtitle.isEmpty ? 'BuckMe' : subtitle,
      ),
    );
    await GoogleCastRemoteMediaClient.instance.loadMedia(
      information,
      autoPlay: true,
    );
  }

  /// The Default Media Receiver accepts these common streaming formats.
  String _contentType(Uri url) {
    final path = url.path.toLowerCase();
    if (path.endsWith('.m3u8') || path.contains('m3u8')) {
      return 'application/x-mpegURL';
    }
    if (path.endsWith('.mpd')) return 'application/dash+xml';
    if (path.endsWith('.webm')) return 'video/webm';
    if (path.endsWith('.mkv')) return 'video/x-matroska';
    if (path.endsWith('.mp3')) return 'audio/mpeg';
    if (path.endsWith('.aac') || path.endsWith('.m4a')) return 'audio/mp4';
    return 'video/mp4';
  }
}
