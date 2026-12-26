// Automatic extension updates.
//
// Shortly after app start (and every 6 hours while the app stays open), the
// service re-fetches the registry listings and installs the newest release
// for every installed extension that has an update. Failures are silent:
// a marketplace check that cannot run right now must never disturb the
// user, and the next check picks it up.

import 'dart:async';

import 'package:shared_preferences/shared_preferences.dart';

import 'package:buckme_savings/extensions/manager.dart';
import 'package:buckme_savings/extensions/registry.dart';

class ExtensionUpdateService {
  ExtensionUpdateService._();
  static final ExtensionUpdateService instance =
      ExtensionUpdateService._();

  static const _lastCheckKey = 'extension_last_update_check';
  // Frequent enough that a published extension update lands while the app is
  // open, without hammering the registry.
  static const Duration _checkInterval = Duration(minutes: 10);
  static const Duration _resumeInterval = Duration(minutes: 2);

  Timer? _timer;
  bool _checking = false;

  /// Called once at app start. Checks immediately when the last check is
  /// stale, then keeps checking on the interval while the app is open.
  Future<void> start() async {
    await maybeCheck();
    _timer ??= Timer.periodic(_checkInterval, (_) => checkNow());
  }

  /// Checks now if the last check is older than [_resumeInterval]: called at
  /// start and whenever the app comes back to the foreground, so an update
  /// published in the meantime is installed without the user doing anything.
  Future<void> maybeCheck() async {
    final prefs = await SharedPreferences.getInstance();
    final last = DateTime.tryParse(prefs.getString(_lastCheckKey) ?? '');
    if (last == null || DateTime.now().difference(last) >= _resumeInterval) {
      await checkNow();
    }
  }

  void stop() {
    _timer?.cancel();
    _timer = null;
  }

  /// One update check across all configured repos. Returns how many
  /// extensions were updated.
  Future<int> checkNow() async {
    if (_checking) return 0;
    _checking = true;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_lastCheckKey, DateTime.now().toIso8601String());
      final (listings, _) =
          await ExtensionRegistry.instance.fetchListings();
      if (listings.isEmpty) return 0;
      final manager = ExtensionManager.instance;
      await manager.reload();
      var updated = 0;
      for (final ext in manager.installed) {
        final candidates = listings
            .where((l) => l.manifest.id == ext.manifest.id)
            .toList()
          ..sort((a, b) => ExtensionRegistry.compareVersions(
              b.manifest.version, a.manifest.version));
        if (candidates.isEmpty) continue;
        final newest = candidates.first;
        if (ExtensionRegistry.compareVersions(
                newest.manifest.version, ext.manifest.version) >
            0) {
          try {
            final sources =
                await ExtensionRegistry.instance.downloadBundle(newest);
            final error = await manager.install(sources: sources);
            if (error == null) updated++;
          } on Exception {
            // One bad release must not stop the others.
          } catch (_) {
            // Same for unexpected download failures.
          }
        }
      }
      return updated;
    } catch (_) {
      return 0;
    } finally {
      _checking = false;
    }
  }
}
