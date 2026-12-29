import 'package:flutter/foundation.dart';

/// Which screen an extension wants to show when it both contributes the
/// native media center and ships its own widget tree. The extension picks
/// with hostSetUiMode; with no choice stored, the host asks it through the
/// `{"op":"ui"}` media request.
class ExtensionUiModeStore {
  ExtensionUiModeStore._();

  static final Map<String, String> _modes = <String, String>{};

  /// Bumped whenever an extension changes its preferred screen, so an open
  /// ExtensionScreen can swap the UI it is showing.
  static final ValueNotifier<int> revision = ValueNotifier<int>(0);

  static String? modeFor(String extensionId) => _modes[extensionId];

  /// [mode] is 'own' or 'native'. Anything else is ignored.
  static void setMode(String extensionId, String mode) {
    if (mode != 'own' && mode != 'native') return;
    if (_modes[extensionId] == mode) return;
    _modes[extensionId] = mode;
    revision.value++;
  }
}