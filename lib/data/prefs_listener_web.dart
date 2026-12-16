import 'package:shared_preferences/shared_preferences.dart';
import 'prefs_listener.dart';

/// Web stub — SharedPreferences.onChange doesn't exist on web.
class WebPrefsListener implements PrefsListener {
  @override
  void listen(SharedPreferences prefs, void Function() onChange) {
    // No-op on web; cross-tab/reactive updates aren't available.
  }
}

PrefsListener prefsListener() => WebPrefsListener();
