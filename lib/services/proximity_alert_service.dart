import 'dart:async';

import 'package:geolocator/geolocator.dart';
import 'package:buckme_savings/data/app_data.dart';
import 'package:buckme_savings/models/atm.dart';
import 'package:buckme_savings/services/bus_location_service.dart';
import 'package:buckme_savings/services/live_location_service.dart';
import 'package:buckme_savings/services/notification_service.dart';

/// Alerts the user once when they arrive near a bus terminal or bank ATM.
/// Runs while the app is open, using the shared cached GPS feed.
class ProximityAlertService {
  ProximityAlertService._();
  static final ProximityAlertService instance = ProximityAlertService._();

  static const double terminalRadius = 300;
  static const double atmRadius = 150;

  StreamSubscription<Position>? _subscription;
  final Set<String> _inside = {};
  List<BusLocation> _terminals = [];
  bool _started = false;

  Future<void> start() async {
    if (_started) return;
    _started = true;
    _terminals = (await BusLocationService.instance.all())
        .where((l) => l.kind == 'terminal')
        .toList();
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

  void check(Position position) {
    if (!AppData.instance.notificationsEnabled ||
        !AppData.instance.nearbyAlerts) {
      _inside.clear();
      return;
    }

    for (final terminal in _terminals) {
      _maybeAlert(
        key: 'bus:${terminal.name}',
        name: terminal.name,
        kind: 'Bus terminal',
        radius: terminalRadius,
        distance: Geolocator.distanceBetween(
          position.latitude,
          position.longitude,
          terminal.lat,
          terminal.lon,
        ),
      );
    }
    for (final atm in belizeBankAtms) {
      _maybeAlert(
        key: 'atm:${atm.name}',
        name: atm.name,
        kind: 'Belize Bank ATM',
        radius: atmRadius,
        distance: Geolocator.distanceBetween(
          position.latitude,
          position.longitude,
          atm.lat,
          atm.lng,
        ),
      );
    }
  }

  void _maybeAlert({
    required String key,
    required String name,
    required String kind,
    required double radius,
    required double distance,
  }) {
    if (distance <= radius) {
      if (!_inside.add(key)) return;
      final id = 40000 + key.hashCode.remainder(20000).abs();
      NotificationService.instance.show(
        id: id,
        title: 'Nearby $kind',
        body: '$name is about ${(distance / 1000).toStringAsFixed(2)} km away.',
      );
    } else if (distance > radius * 2) {
      _inside.remove(key);
    }
  }
}
