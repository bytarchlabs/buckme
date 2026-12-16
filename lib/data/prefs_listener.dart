import 'package:shared_preferences/shared_preferences.dart';

export 'prefs_listener_mobile.dart' if (dart.library.html) 'prefs_listener_web.dart';

/// Listens for cross-process SharedPreferences changes (mobile only).
abstract class PrefsListener {
  void listen(SharedPreferences prefs, void Function() onChange);
}
