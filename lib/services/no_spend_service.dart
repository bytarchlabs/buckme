import 'dart:async';

import 'package:geolocator/geolocator.dart';

import 'package:buckme_savings/data/app_data.dart';
import 'package:buckme_savings/models/no_spend.dart';
import 'package:buckme_savings/models/spend_zone.dart';
import 'package:buckme_savings/services/live_location_service.dart';
import 'package:buckme_savings/services/notification_service.dart';

/// No-spend streaks from the ledger plus spend-zone warnings while the app is
/// open. Zones are checked on the same shared GPS feed as the nearby alerts;
/// walking into one notifies once until the user leaves it again.
class NoSpendService {
  NoSpendService._();
  static final NoSpendService instance = NoSpendService._();

  StreamSubscription<Position>? _subscription;
  final Set<String> _inside = {};
  bool _started = false;

  Future<void> start() async {
    if (_started) return;
    _started = true;
    _subscription = LiveLocationService.instance.stream.listen(check);
    final current = LiveLocationService.instance.current;
    if (current != null) check(current);
  }

  void stop() {
    _subscription?.cancel();
    _subscription = null;
    _started = false;
    _inside.clear();
  }

  /// Forgets which zones the user is currently inside (after turning alerts
  /// off or editing zones), so the next entry alerts again.
  void resetZones() => _inside.clear();

  /// Current streak numbers derived from the ledger.
  NoSpendStats get stats =>
      NoSpendStats.fromTransactions(AppData.instance.transactions);

  int get currentStreak => stats.currentStreak;

  Future<SpendZone> addZone({
    required String name,
    required double lat,
    required double lng,
    double radius = 200,
    String note = '',
  }) async {
    final now = DateTime.now().millisecondsSinceEpoch;
    final zone = SpendZone(
      id: 'zone-$now-${name.trim().hashCode}',
      name: name.trim(),
      lat: lat,
      lng: lng,
      radius: radius.clamp(SpendZone.minRadius, SpendZone.maxRadius).toDouble(),
      note: note.trim(),
      createdAt: now,
    );
    final list = [...AppData.instance.spendZones, zone];
    await AppData.instance.setSpendZones(list);
    return zone;
  }

  Future<void> removeZone(String id) async {
    _inside.remove(id);
    final list = AppData.instance.spendZones.where((z) => z.id != id).toList();
    await AppData.instance.setSpendZones(list);
  }

  void check(Position position) {
    if (!AppData.instance.notificationsEnabled ||
        !AppData.instance.spendZoneAlerts) {
      _inside.clear();
      return;
    }
    final zones = AppData.instance.spendZones;
    final ids = zones.map((z) => z.id).toSet();
    _inside.removeWhere((id) => !ids.contains(id));
    if (zones.isEmpty) return;
    final s = stats;
    for (final zone in zones) {
      final distance = Geolocator.distanceBetween(
        position.latitude,
        position.longitude,
        zone.lat,
        zone.lng,
      );
      if (distance <= zone.radius) {
        if (!_inside.add(zone.id)) continue;
        final id = 60000 + zone.id.hashCode.abs() % 4000;
        final body = s.currentStreak > 0
            ? 'You\'re on a ${s.currentStreak}-day no-spend streak. '
                'Stay strong and skip it.'
            : s.hasTodaySpend
                ? 'Today already has spending — don\'t let it snowball.'
                : 'Easy to overspend here. Keep today a no-spend day?';
        unawaited(NotificationService.instance.show(
          id: id,
          title: 'Spend zone: ${zone.name}',
          body: body,
        ));
      } else if (distance > zone.radius * 1.6) {
        _inside.remove(zone.id);
      }
    }
  }
}
