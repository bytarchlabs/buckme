// Keeps the offline road map current without the user doing anything.
//
// The road graph is what lets the map route without internet, so it is
// downloaded on first launch and refreshed later whenever the phone is
// online. A notification reports the start and the result, so the work is
// visible even though it runs in the background. Like every other background
// task here it runs inside the app process: Android may stop it when the app
// is killed, in which case it simply resumes on the next launch.

import 'dart:async';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:buckme_savings/data/app_data.dart';
import 'package:buckme_savings/services/notification_service.dart';
import 'package:buckme_savings/services/offline_router.dart';

class RoadMapSync {
  RoadMapSync._();
  static final RoadMapSync instance = RoadMapSync._();

  /// Default region: the same extract the Settings download uses.
  static const String region = 'central-america/belize';

  /// Notification id so a new status replaces the previous one.
  static const int notificationId = 210;

  /// At most one update check every this often, so relaunching the app does
  /// not re-download the road map all the time.
  static const Duration minInterval = Duration(hours: 20);

  static const String _lastCheckKey = 'road_map_checked_at';

  StreamSubscription<List<ConnectivityResult>>? _sub;
  bool _running = false;
  bool _started = false;

  /// Whether a download/update is running right now.
  bool get running => _running;

  /// Starts watching connectivity: syncs now when online, and again when the
  /// phone comes back online. Safe to call more than once.
  ///
  /// Web builds have no on-device road graph, so nothing runs there.
  Future<void> start() async {
    if (_started || kIsWeb) return;
    _started = true;
    _sub = Connectivity().onConnectivityChanged.listen((results) {
      if (results.contains(ConnectivityResult.none)) return;
      unawaited(syncNow());
    });
    unawaited(syncNow());
  }

  /// Stops watching connectivity (the app is going away).
  Future<void> stop() async {
    await _sub?.cancel();
    _sub = null;
    _started = false;
  }

  /// Downloads the road map when missing, or checks for updates when the
  /// last check is older than [minInterval]. Never throws: failures are only
  /// notified.
  Future<void> syncNow({bool force = false}) async {
    if (_running) return;
    _running = true;
    try {
      // Without internet there is nothing to download or check.
      final conn = await Connectivity().checkConnectivity();
      if (conn.contains(ConnectivityResult.none)) return;
      final prefs = await SharedPreferences.getInstance();
      final hasGraph = await offlineRouterInstance.isReady();
      if (hasGraph && !force) {
        final last = prefs.getInt(_lastCheckKey);
        final due = last == null ||
            DateTime.now().millisecondsSinceEpoch - last >=
                minInterval.inMilliseconds;
        if (!due) return;
      }
      await NotificationService.instance.show(
        title: hasGraph ? 'Updating the road map' : 'Downloading the road map',
        body: hasGraph
            ? 'Checking for new roads in the background'
            : 'Routes will work without internet once this finishes',
        id: notificationId,
      );
      // force: refresh the graph even when one is already stored. An
      // unchanged remote (HTTP 304) is detected and the rebuild is skipped.
      final changed =
          await offlineRouterInstance.prepare(region: region, force: true);
      await prefs.setInt(_lastCheckKey, DateTime.now().millisecondsSinceEpoch);
      final ready = await offlineRouterInstance.isReady();
      // The graph may have just arrived: switch routing to it (unless the
      // user picked a source), so offline routing works from now on.
      await AppData().applyRoutingMode(roadGraphReady: ready);
      if (changed || !hasGraph) {
        await NotificationService.instance.show(
          title: 'Road map ready',
          body: ready
              ? 'Map routing now runs on this phone, internet or not'
              : 'The road map could not be prepared; try again from Settings',
          id: notificationId,
          payload: '/settings',
        );
      } else {
        // Nothing new: drop the "updating" notification silently.
        await NotificationService.instance.cancel(notificationId);
      }
    } catch (e) {
      // Only in the log: the user sees the notification.
      debugPrint('Road map sync failed: $e');
      await NotificationService.instance.show(
        title: 'Road map update failed',
        body: 'Open Settings to retry when you have internet',
        id: notificationId,
        payload: '/settings',
      );
    } finally {
      _running = false;
    }
  }
}
