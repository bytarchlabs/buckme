import 'package:geolocator/geolocator.dart';
import 'package:latlong2/latlong.dart';

import 'package:buckme_savings/models/bus_route.dart';
import 'package:buckme_savings/services/bus_location_service.dart';
import 'package:buckme_savings/services/bus_recommender.dart';
import 'package:buckme_savings/services/notification_service.dart';

/// A reminder that was actually scheduled, with the stop it was based on.
class ScheduledBusReminder {
  final DateTime when;
  final String stopName;
  final double distanceMeters;

  const ScheduledBusReminder({
    required this.when,
    required this.stopName,
    required this.distanceMeters,
  });
}

class _Boarding {
  final BusStop stop;
  final String name;
  final double meters;
  final String time;

  const _Boarding({
    required this.stop,
    required this.name,
    required this.meters,
    required this.time,
  });

  bool get isDeparture => stop.depart != null;
}

/// Turns a bus schedule row into a local reminder 15 minutes before the bus
/// reaches the stop nearest the user's current location.
///
/// A route like Placencia → Dangriga has a different time at every stop, so
/// someone standing in Dangriga is reminded about Dangriga, not Placencia.
class BusReminderService {
  BusReminderService._();
  static final BusReminderService instance = BusReminderService._();

  static const int leadMinutes = 15;

  /// Don't remind about a stop that's a long way from where the user is.
  static const double maxDistanceKm = 20;

  /// Picks the stop on [route] closest to [position] that has a usable time.
  _Boarding? _nearestBoarding(
    BusRoute route,
    LatLng position,
    List<BusLocation> locations,
  ) {
    final lookup = <String, BusLocation>{};
    for (final loc in locations) {
      for (final name in [loc.name, ...loc.aliases]) {
        lookup.putIfAbsent(BusLocationService.normalize(name), () => loc);
      }
    }

    final stops = route.stops.isNotEmpty
        ? route.stops
        : [
            BusStop(
              location: route.displayOrigin ?? route.origin,
              depart: route.effectiveDeparture,
            ),
          ];

    _Boarding? best;
    for (final stop in stops) {
      final loc = lookup[BusLocationService.normalize(stop.location)];
      if (loc == null) continue;
      final time = stop.depart ?? stop.arrive;
      if (time == null || BusRoute.minutesOfDay(time) == null) continue;

      final meters = Geolocator.distanceBetween(
        position.latitude,
        position.longitude,
        loc.lat,
        loc.lon,
      );
      if (meters > maxDistanceKm * 1000) continue;
      if (best == null || meters < best.meters) {
        best = _Boarding(stop: stop, name: loc.name, meters: meters, time: time);
      }
    }
    return best;
  }

  /// Schedules a reminder for the next departure from the stop near [position].
  ///
  /// Returns null when the route has no stop near the user, or when there is
  /// no upcoming departure on a day the route runs.
  Future<ScheduledBusReminder?> schedule(
    BusRoute route, {
    required LatLng position,
    required List<BusLocation> locations,
  }) async {
    final boarding = _nearestBoarding(route, position, locations);
    if (boarding == null) return null;

    final minutes = BusRoute.minutesOfDay(boarding.time);
    if (minutes == null) return null;
    final now = DateTime.now();

    DateTime? departure;
    for (var i = 0; i < 14; i++) {
      final date = DateTime(now.year, now.month, now.day + i);
      if (!BusRecommender.instance.runsOn(route.daysOfOperation, date)) continue;
      final candidate = DateTime(
        date.year,
        date.month,
        date.day,
        minutes ~/ 60,
        minutes % 60,
      );
      if (candidate.isAfter(now.add(const Duration(minutes: leadMinutes)))) {
        departure = candidate;
        break;
      }
    }
    if (departure == null) return null;

    final remindAt = departure.subtract(const Duration(minutes: leadMinutes));
    final id = 2000 +
        (Object.hash(route.bid, route.route, boarding.name).abs() % 100000);
    final verb = boarding.isDeparture ? 'Departs' : 'Arrives';
    final ok = await NotificationService.instance.schedule(
      id: id,
      when: remindAt,
      title: 'Bus reminder · ${route.company}',
      body: '${boarding.name} · $verb ${boarding.time}. Get ready!',
    );
    if (!ok) return null;

    return ScheduledBusReminder(
      when: remindAt,
      stopName: boarding.name,
      distanceMeters: boarding.meters,
    );
  }
}
