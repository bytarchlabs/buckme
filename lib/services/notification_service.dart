import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:timezone/data/latest.dart' as tz_data;
import 'package:timezone/timezone.dart' as tz;

/// Local (on-device) notifications for BuckMe. No push server required.
class NotificationService {
  NotificationService._();
  static final NotificationService instance = NotificationService._();

  final FlutterLocalNotificationsPlugin _plugin = FlutterLocalNotificationsPlugin();
  bool _initialized = false;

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
      await _plugin.initialize(settings: const InitializationSettings(android: android));
      await requestPermission();
      _initialized = true;
    } catch (_) {
      // Notifications are optional — the app must still work without them.
    }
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
      );
    } catch (_) {}
  }

  Future<void> test() => show(
        title: 'BuckMe notifications work!',
        body: 'You will be alerted when you reach a savings milestone.',
        id: 100,
      );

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
