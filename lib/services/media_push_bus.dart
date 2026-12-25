// Live source updates from an extension's media call to the media player
// that is showing it, before the call returns.
//
// The extension interpreter is request/response: a media call returns one
// JSON string when it is done. A provider that resolves many sources wants
// the player to start on the first one instead of waiting for all of them,
// so it pushes each hit through this channel (the `hostMediaPush` host API)
// while the call keeps running. The player listens for the extension it
// opened and appends what arrives.

import 'dart:async';
import 'dart:convert';

/// One process-wide broadcast channel, tagged by extension id.
class MediaPushBus {
  MediaPushBus._();

  static final MediaPushBus instance = MediaPushBus._();

  final StreamController<Map<String, dynamic>> _controller =
      StreamController<Map<String, dynamic>>.broadcast();

  /// Every pushed event, tagged with the extension that sent it.
  Stream<Map<String, dynamic>> get events => _controller.stream;

  /// Events from [extensionId] only.
  Stream<Map<String, dynamic>> forExtension(String extensionId) =>
      events.where((event) => event['extensionId'] == extensionId);

  /// Decodes and publishes [payload] from [extensionId]. Malformed JSON is
  /// dropped: a push is best-effort and must never break the media call.
  void push(String extensionId, String payload) {
    Object? decoded;
    try {
      decoded = jsonDecode(payload);
    } catch (_) {
      return;
    }
    if (decoded is! Map || _controller.isClosed) return;
    _controller.add(<String, dynamic>{
      'extensionId': extensionId,
      for (final entry in decoded.entries) entry.key.toString(): entry.value,
    });
  }
}
