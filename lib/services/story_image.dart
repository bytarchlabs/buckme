// Shrinks story photos before they go over the peer data channel.
//
// A full camera photo is several MB; a WebRTC data channel handles that badly
// (and the receiver has to buffer it). Downscaling to a small JPEG keeps a
// story around tens of KB, which is quick and reliable to share.

import 'dart:convert';
import 'dart:typed_data';

import 'package:image/image.dart' as img;

class StoryImage {
  const StoryImage({required this.base64, required this.width, required this.height});

  /// Base64 JPEG, ready for JSON.
  final String base64;
  final int width;
  final int height;

  int get bytesApprox => (base64.length * 3) ~/ 4;
}

/// Encodes [bytes] as a small JPEG: longest edge [maxEdge], quality [quality].
///
/// Returns null when the input isn't a decodable image.
StoryImage? degradeStoryImage(
  Uint8List bytes, {
  int maxEdge = 480,
  int quality = 55,
}) {
  final decoded = img.decodeImage(bytes);
  if (decoded == null) return null;
  var image = decoded;
  if (image.width > maxEdge || image.height > maxEdge) {
    image = img.copyResize(
      image,
      width: image.width >= image.height ? maxEdge : null,
      height: image.height > image.width ? maxEdge : null,
      interpolation: img.Interpolation.average,
    );
  }
  final jpg = img.encodeJpg(image, quality: quality);
  return StoryImage(
    base64: base64Encode(jpg),
    width: image.width,
    height: image.height,
  );
}

/// Decodes a stored base64 JPEG for display.
Uint8List decodeStoryImage(String base64) =>
    base64Decode(base64);
