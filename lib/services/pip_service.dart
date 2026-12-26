// Android picture-in-picture for the video player: the native side calls
// enterPictureInPictureMode with the video's aspect ratio.

import 'dart:io';

import 'package:flutter/services.dart';

/// Enters Android picture-in-picture.
class PipService {
  PipService._();

  static const MethodChannel _channel =
      MethodChannel('com.bytarch.buckme_savings/pip');

  /// Enters PiP with [width]x[height] as the aspect ratio. False when the
  /// platform has no PiP or the system refused.
  static Future<bool> enter({int width = 16, int height = 9}) async {
    if (!Platform.isAndroid) return false;
    try {
      return await _channel.invokeMethod<bool>('enter', <String, int>{
            'width': width > 0 ? width : 16,
            'height': height > 0 ? height : 9,
          }) ??
          false;
    } catch (_) {
      return false;
    }
  }
}
