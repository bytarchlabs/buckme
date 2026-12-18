import 'package:geolocator/geolocator.dart';
import 'package:latlong2/latlong.dart';

import 'package:buckme_savings/models/bus_route.dart';
import 'package:buckme_savings/services/bus_location_service.dart';

/// One bus the user could realistically catch right now: the boarding stop is
/// walkable and the departure is still ahead.
class BusRecommendation {
  final BusRoute route;
  final BusLocation boarding;
  final String boardingTime;

  /// Straight-line distance from the user to the boarding stop.
  final double distanceMeters;

  /// Minutes to walk to the stop (at a normal pace).
  final int walkMinutes;

  /// Minutes until the bus leaves the stop at ranking time.
  final int minutesUntilDeparture;

  /// The actual instant the next departure happens. Keeping this (rather than
  /// just a minute count) lets the UI count down live without re-ranking.
  final DateTime departureAt;

  const BusRecommendation({
    required this.route,
    required this.boarding,
    required this.boardingTime,
    required this.distanceMeters,
    required this.walkMinutes,
    required this.minutesUntilDeparture,
    required this.departureAt,
  });

  /// Minutes the user can still wait at home before walking, right now.
  int leaveInMinutesAt(DateTime now) => minutesUntilAt(now) - walkMinutes;

  /// Seconds until departure, floored to minutes for display.
  int minutesUntilAt(DateTime now) => departureAt.difference(now).inMinutes;

  /// Lower is better: walk first, then wait.
  double get score => (walkMinutes + (minutesUntilDeparture < 0 ? 0 : minutesUntilDeparture)).toDouble();

  String leaveLabelAt(DateTime now) {
    final wait = minutesUntilAt(now);
    if (wait <= 0) return 'Leaving now';
    final leave = wait - walkMinutes;
    if (leave <= 0) return 'Leave now';
    if (leave < 60) return 'Leave in $leave min';
    final h = leave ~/ 60;
    final m = leave % 60;
    return m == 0 ? 'Leave in ${h}h' : 'Leave in ${h}h ${m}m';
  }

  /// Whether it's time to leave for this bus, right now.
  bool leavingNowAt(DateTime now) => leaveInMinutesAt(now) <= 0;
}

/// Ranks buses by how soon the user could actually board them, given where
/// they are standing and what time it is.
class BusRecommender {
  BusRecommender._();
  static final BusRecommender instance = BusRecommender._();

  /// Rough walking pace, metres per minute.
  static const double _walkMetersPerMinute = 80;

  /// How far ahead to look for departures by default.
  static const int _windowMinutes = 180;

  /// Grace period for a bus that is just pulling out.
  static const int _graceMinutes = 5;

  List<BusRecommendation> recommend({
    required LatLng from,
    required List<BusRoute> routes,
    required List<BusLocation> locations,
    DateTime? now,
    int limit = 5,
    double maxDistanceKm = 8,
    int windowMinutes = _windowMinutes,
  }) {
    final current = now ?? DateTime.now();
    final nowMinutes = current.hour * 60 + current.minute;

    final lookup = <String, BusLocation>{};
    for (final loc in locations) {
      for (final name in [loc.name, ...loc.aliases]) {
        lookup.putIfAbsent(BusLocationService.normalize(name), () => loc);
      }
    }

    final best = <String, BusRecommendation>{};

    for (final route in routes) {
      if (!runsOn(route.daysOfOperation, current)) continue;

      final stops = route.stops.isNotEmpty
          ? route.stops
          : [
              BusStop(location: route.origin, depart: route.departureTime),
              BusStop(location: route.destination, arrive: route.arrivalTime),
            ];

      for (var i = 0; i < stops.length; i++) {
        final stop = stops[i];
        final loc = lookup[BusLocationService.normalize(stop.location)];
        if (loc == null) continue;

        final raw = stop.depart ??
            stop.arrive ??
            (i == 0 ? route.departureTime : null);
        final depMinutes = BusRoute.minutesOfDay(raw);
        if (depMinutes == null) continue;

        // A departure that already passed is either gone or just pulling out.
        var wait = depMinutes - nowMinutes;
        if (wait < -_graceMinutes) wait += 24 * 60; // overnight service
        if (wait > windowMinutes) continue;

        final meters = Geolocator.distanceBetween(
            from.latitude, from.longitude, loc.lat, loc.lon);
        if (meters > maxDistanceKm * 1000) continue;

        // Resolve the departure into a concrete instant so the UI can count
        // down live. A wait that wrapped past midnight is tomorrow's bus.
        var departureAt = DateTime(
          current.year,
          current.month,
          current.day,
          depMinutes ~/ 60,
          depMinutes % 60,
        );
        if (departureAt.difference(current).inMinutes < -_graceMinutes) {
          departureAt = departureAt.add(const Duration(days: 1));
        }

        final rec = BusRecommendation(
          route: route,
          boarding: loc,
          boardingTime: raw!,
          distanceMeters: meters,
          walkMinutes: (meters / _walkMetersPerMinute).ceil().clamp(1, 999),
          minutesUntilDeparture: wait,
          departureAt: departureAt,
        );

        // Keep the best boarding option per route.
        final key = '${route.company}|${route.route}|${loc.name}';
        final existing = best[key];
        if (existing == null || rec.score < existing.score) best[key] = rec;
      }
    }

    final list = best.values.toList()..sort((a, b) => a.score.compareTo(b.score));
    return list.take(limit).toList();
  }

  /// Whether a route runs on [day], using a tolerant reading of the free-text
  /// days field. Understands "Daily", ranges ("Monday to Saturday",
  /// "Monday-Thursday"), lists ("Monday, Friday, Saturday"), and plurals
  /// ("Friday's"). Unknown formats are treated as running, so nothing valid is
  /// hidden.
  bool runsOn(String days, DateTime day) {
    final text = days.toLowerCase().trim();
    if (text.isEmpty) return true;
    if (text.contains('daily') ||
        text.contains('everyday') ||
        text.contains('every day') ||
        text.contains('monday to sunday') ||
        text.contains('mon-sun') ||
        text.contains('mon to sun')) {
      return true;
    }

    const names = ['monday', 'tuesday', 'wednesday', 'thursday', 'friday', 'saturday', 'sunday'];
    const abbrs = ['mon', 'tue', 'wed', 'thu', 'fri', 'sat', 'sun'];

    int? indexOf(String word) {
      for (var i = 0; i < names.length; i++) {
        if (word == names[i] || word == abbrs[i]) return i;
      }
      return null;
    }

    final running = <int>{};

    // Ranges first: "monday to saturday", "monday-saturday", "mon to fri".
    final rangeRe = RegExp(r'([a-z]+)\s*(?:to|through|till|until|-)\s*([a-z]+)');
    for (final m in rangeRe.allMatches(text)) {
      final a = indexOf(m.group(1)!);
      final b = indexOf(m.group(2)!);
      if (a == null || b == null) continue;
      var i = a;
      while (true) {
        running.add(i);
        if (i == b) break;
        i = (i + 1) % 7;
      }
    }

    // Then any single day mentions outside the ranges.
    final singles = text.replaceAll(rangeRe, ' ');
    for (final word in RegExp(r'[a-z]+').allMatches(singles).map((m) => m.group(0)!)) {
      final i = indexOf(word);
      if (i != null) running.add(i);
    }

    if (running.isNotEmpty) return running.contains(day.weekday - 1);
    if (text.contains('weekday')) return day.weekday <= 5;
    if (text.contains('weekend')) return day.weekday >= 6;
    return true;
  }
}
