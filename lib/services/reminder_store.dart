import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

/// A saved bus reminder, including everything needed to show it again and to
/// cancel it later.
class ReminderItem {
  final int id;
  final String company;
  final String route;
  final String stopName;
  final String departureTime;
  final String? destination;
  final double distanceMeters;
  final DateTime notifyAt;
  final DateTime departureAt;

  const ReminderItem({
    required this.id,
    required this.company,
    required this.route,
    required this.stopName,
    required this.departureTime,
    this.destination,
    required this.distanceMeters,
    required this.notifyAt,
    required this.departureAt,
  });

  Map<String, dynamic> toJson() => {
        'id': id,
        'company': company,
        'route': route,
        'stopName': stopName,
        'departureTime': departureTime,
        'destination': destination,
        'distanceMeters': distanceMeters,
        'notifyAt': notifyAt.toIso8601String(),
        'departureAt': departureAt.toIso8601String(),
      };

  factory ReminderItem.fromJson(Map<String, dynamic> json) => ReminderItem(
        id: (json['id'] as num?)?.toInt() ?? 0,
        company: json['company']?.toString() ?? 'Bus',
        route: json['route']?.toString() ?? '',
        stopName: json['stopName']?.toString() ?? '',
        departureTime: json['departureTime']?.toString() ?? '',
        destination: json['destination']?.toString(),
        distanceMeters: (json['distanceMeters'] as num?)?.toDouble() ?? 0,
        notifyAt: DateTime.tryParse(json['notifyAt']?.toString() ?? '') ??
            DateTime.fromMillisecondsSinceEpoch(0),
        departureAt: DateTime.tryParse(json['departureAt']?.toString() ?? '') ??
            DateTime.fromMillisecondsSinceEpoch(0),
      );

  String get timeLabel {
    final h = departureAt.hour.toString().padLeft(2, '0');
    final m = departureAt.minute.toString().padLeft(2, '0');
    return '$h:$m';
  }

  String get notifyLabel {
    final h = notifyAt.hour.toString().padLeft(2, '0');
    final m = notifyAt.minute.toString().padLeft(2, '0');
    return '$h:$m';
  }

  String get distanceLabel =>
      distanceMeters >= 1000
          ? '${(distanceMeters / 1000).toStringAsFixed(1)} km away'
          : '${distanceMeters.round()} m away';
}

/// Persists bus reminders so they can be listed, inspected and cancelled.
class ReminderStore {
  ReminderStore._();
  static final ReminderStore instance = ReminderStore._();

  static const String key = 'buckme_bus_reminders';

  Future<List<ReminderItem>> all() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(key);
    if (raw == null || raw.isEmpty) return [];
    try {
      final decoded = jsonDecode(raw) as List<dynamic>;
      return decoded
          .whereType<Map>()
          .map((e) => ReminderItem.fromJson(Map<String, dynamic>.from(e)))
          .toList();
    } catch (_) {
      return [];
    }
  }

  Future<void> _write(List<ReminderItem> items) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(
      key,
      jsonEncode(items.map((e) => e.toJson()).toList()),
    );
  }

  Future<void> save(ReminderItem item) async {
    final items = await all();
    items.removeWhere((e) => e.id == item.id);
    items.add(item);
    await _write(items);
  }

  Future<void> remove(int id) async {
    final items = await all();
    items.removeWhere((e) => e.id == id);
    await _write(items);
  }

  Future<void> replaceAll(List<ReminderItem> items) => _write(items);

  Future<void> clear() => _write([]);
}
