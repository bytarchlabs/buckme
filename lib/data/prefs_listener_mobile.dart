import 'package:shared_preferences/shared_preferences.dart';
import 'prefs_listener.dart';

class MobilePrefsListener implements PrefsListener {
  @override
  void listen(SharedPreferences prefs, void Function() onChange) {
    prefs.onChange.listen((_, __) => onChange());
  }
}

PrefsListener prefsListener() => MobilePrefsListener();
