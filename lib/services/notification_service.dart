import 'package:flutter/material.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:timezone/data/latest.dart' as tz_data;
import 'package:timezone/timezone.dart' as tz;

/// Local (on-device) notifications for BuckMe. No push server required.
class NotificationService {
  NotificationService._();
  static final NotificationService instance = NotificationService._();

  final FlutterLocalNotificationsPlugin _plugin = FlutterLocalNotificationsPlugin();
  bool _initialized = false;

  /// Set from main(): opens a route for a notification's payload.
  Future<void> Function(String route)? onOpenRoute;

  static const String channelId = 'buckme_alerts';
  static const String channelName = 'BuckMe';
  static const String channelDescription = 'Savings milestones, bus reminders, and nearby alerts';

  Future<void> init() async {
    if (_initialized) return;
    try {
      tz_data.initializeTimeZones();
      try {
        tz.setLocalLocation(tz.getLocation('America/Belize'));
      } catch (_) {}
      const android = AndroidInitializationSettings('@drawable/ic_stat_buckme');
      await _plugin.initialize(
        settings: const InitializationSettings(android: android),
        onDidReceiveNotificationResponse: (response) {
          _handleTap(response.payload);
        },
      );
      // A tap that launched the app from terminated arrives here.
      final launch = await _plugin.getNotificationAppLaunchDetails();
      if (launch?.didNotificationLaunchApp == true) {
        final payload = launch?.notificationResponse?.payload;
        // The navigator exists only after the first frame.
        WidgetsBinding.instance.addPostFrameCallback((_) {
          _handleTap(payload);
        });
      }
      await requestPermission();
      _initialized = true;
    } catch (_) {
      // Notifications are optional — the app must still work without them.
    }
  }

  /// Routes a notification tap to the matching screen. Waits (briefly) for
  /// the navigator to be ready, since a tap that launched the app arrives
  /// before the first route is built.
  void _handleTap(String? payload) {
    if (payload == null || payload.isEmpty) return;
    final open = onOpenRoute;
    if (open == null) return;
    open(payload);
  }

  Future<bool?> requestPermission() async {
    try {
      return await _plugin
          .resolvePlatformSpecificImplementation<AndroidFlutterLocalNotificationsPlugin>()
          ?.requestNotificationsPermission();
    } catch (_) {
      return null;
    }
  }

  Future<bool?> areEnabled() async {
    try {
      return await _plugin
          .resolvePlatformSpecificImplementation<AndroidFlutterLocalNotificationsPlugin>()
          ?.areNotificationsEnabled();
    } catch (_) {
      return null;
    }
  }

  Future<void> openSystemSettings() async {
    try {
      await _plugin
          .resolvePlatformSpecificImplementation<AndroidFlutterLocalNotificationsPlugin>()
          ?.openAppNotificationSettings();
    } catch (_) {}
  }

  Future<void> show({
    required String title,
    required String body,
    int id = 0,
    String? payload,
  }) async {
    if (!_initialized) await init();
    const androidDetails = AndroidNotificationDetails(
      channelId,
      channelName,
      channelDescription: channelDescription,
      importance: Importance.high,
      priority: Priority.high,
      icon: '@drawable/ic_stat_buckme',
      playSound: true,
      enableVibration: true,
    );
    try {
      await _plugin.show(
        id: id,
        title: title,
        body: body,
        notificationDetails: const NotificationDetails(android: androidDetails),
        payload: payload,
      );
    } catch (_) {}
  }

  Future<void> test() => show(
        title: 'BuckMe notifications work!',
        body: 'You will be alerted when you reach a savings milestone.',
        id: 100,
      );

  static const String progressChannelId = 'buckme_extension_tasks';
  static const String progressChannelName = 'Extension changes';

  /// The ongoing notification of an extension install/update/removal: a
  /// progress bar replaced in place as the task advances, so the state stays
  /// visible while the app is in the background.
  Future<void> extensionProgress({
    required int id,
    required String title,
    required String body,
    int progress = 0,
    bool indeterminate = false,
    bool ongoing = true,
  }) async {
    if (!_initialized) await init();
    final details = AndroidNotificationDetails(
      progressChannelId,
      progressChannelName,
      channelDescription: 'Installing, updating and removing extensions',
      importance: Importance.low,
      priority: Priority.low,
      icon: '@drawable/ic_stat_buckme',
      showProgress: true,
      maxProgress: 100,
      progress: progress.clamp(0, 100).toInt(),
      indeterminate: indeterminate,
      ongoing: ongoing,
      autoCancel: !ongoing,
      onlyAlertOnce: true,
      playSound: false,
      enableVibration: false,
    );
    try {
      await _plugin.show(
        id: id,
        title: title,
        body: body,
        notificationDetails: NotificationDetails(android: details),
      );
    } catch (_) {}
  }

  static const String appUpdateChannelId = 'buckme_app_updates';
  static const String appUpdateChannelName = 'App updates';
  static const int appUpdateNotificationId = 9001;

  /// The ongoing notification of an app update download / install: a progress
  /// bar replaced in place, so it stays visible while BuckMe is in the
  /// background. Call again with [ongoing] false for the finished state.
  Future<void> appUpdateProgress({
    required String title,
    required String body,
    int progress = 0,
    bool indeterminate = false,
    bool ongoing = true,
    String? payload,
  }) async {
    if (!_initialized) await init();
    final details = AndroidNotificationDetails(
      appUpdateChannelId,
      appUpdateChannelName,
      channelDescription: 'Downloading and installing BuckMe updates',
      importance: Importance.low,
      priority: Priority.low,
      icon: '@drawable/ic_stat_buckme',
      showProgress: true,
      maxProgress: 100,
      progress: progress.clamp(0, 100).toInt(),
      indeterminate: indeterminate,
      ongoing: ongoing,
      autoCancel: !ongoing,
      onlyAlertOnce: true,
      playSound: false,
      enableVibration: false,
    );
    try {
      await _plugin.show(
        id: appUpdateNotificationId,
        title: title,
        body: body,
        notificationDetails: NotificationDetails(android: details),
        payload: payload,
      );
    } catch (_) {}
  }

  /// Schedules a one-off notification for [when] (local Belize time).
  Future<bool> schedule({
    required int id,
    required DateTime when,
    required String title,
    required String body,
  }) async {
    if (!_initialized) await init();
    final tzWhen = tz.TZDateTime.from(when, tz.local);
    if (tzWhen.isBefore(tz.TZDateTime.now(tz.local))) return false;
    try {
      await _plugin.zonedSchedule(
        id: id,
        title: title,
        body: body,
        scheduledDate: tzWhen,
        notificationDetails: const NotificationDetails(android: androidDetails),
        androidScheduleMode: AndroidScheduleMode.inexactAllowWhileIdle,
      );
      return true;
    } catch (_) {
      return false;
    }
  }

  static const AndroidNotificationDetails androidDetails = AndroidNotificationDetails(
    channelId,
    channelName,
    channelDescription: channelDescription,
    importance: Importance.high,
    priority: Priority.high,
    icon: '@drawable/ic_stat_buckme',
    playSound: true,
    enableVibration: true,
  );

  Future<void> cancel(int id) async {
    try {
      await _plugin.cancel(id: id);
    } catch (_) {}
  }

  /// Removes every pending/scheduled notification and alert.
  Future<void> cancelAll() async {
    try {
      await _plugin.cancelAll();
    } catch (_) {}
  }
}
