// Media settings shared between the settings tab and the player: persisted
// under SharedPreferences so they survive restarts (CloudStream's player
// settings that map to this player).
//
// Keys:
//   autoplay_next   (bool, default true)  - play the next episode on end
//   seek_seconds    (int, default 10)     - double-tap / rewind-forward step
//   resize_mode     (int, default 0)      - 0 fit, 1 stretch, 2 zoom, 3 fill
//   subs_delay_ms   (int, default 0)      - default subtitle delay
//   remember_episode (bool, default true)  - resume the last watched episode

import 'package:shared_preferences/shared_preferences.dart';

class MediaSettings {
  MediaSettings._();

  static const String _prefix = 'media_settings_';

  static bool autoplayNext = true;
  static int seekSeconds = 10;
  static int resizeMode = 0;
  static int subtitleDelayMs = 0;
  static bool rememberEpisode = true;

  static Future<void> load() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final auto = prefs.getBool('${_prefix}autoplay_next');
      if (auto != null) autoplayNext = auto;
      final seek = prefs.getInt('${_prefix}seek_seconds');
      if (seek != null && seek >= 5 && seek <= 60) seekSeconds = seek;
      final resize = prefs.getInt('${_prefix}resize_mode');
      if (resize != null && resize >= 0 && resize <= 3) resizeMode = resize;
      final delay = prefs.getInt('${_prefix}subs_delay_ms');
      if (delay != null && delay >= -10000 && delay <= 10000) {
        subtitleDelayMs = delay;
      }
      final rem = prefs.getBool('${_prefix}remember_episode');
      if (rem != null) rememberEpisode = rem;
    } catch (_) {}
  }

  static Future<void> save() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool('${_prefix}autoplay_next', autoplayNext);
      await prefs.setInt('${_prefix}seek_seconds', seekSeconds);
      await prefs.setInt('${_prefix}resize_mode', resizeMode);
      await prefs.setInt('${_prefix}subs_delay_ms', subtitleDelayMs);
      await prefs.setBool('${_prefix}remember_episode', rememberEpisode);
    } catch (_) {}
  }
}
