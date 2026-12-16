import 'package:shared_preferences/shared_preferences.dart';
import 'prefs_listener.dart';

class MobilePrefsListener implements PrefsListener {
  @override
  void listen(SharedPreferences prefs, void Function() onChange) {
    // No-op: all writes go through AppData setters which notify listeners.
  }
}

PrefsListener prefsListener() => MobilePrefsListener();
