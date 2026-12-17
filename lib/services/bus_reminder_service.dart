import 'package:buckme_savings/models/bus_route.dart';
import 'package:buckme_savings/services/notification_service.dart';

/// Turns a bus schedule row into a local reminder 15 minutes before departure.
class BusReminderService {
  BusReminderService._();
  static final BusReminderService instance = BusReminderService._();

  static const int leadMinutes = 15;

  static const Map<String, int> _dayNumbers = {
    'monday': 1,
    'tuesday': 2,
    'wednesday': 3,
    'thursday': 4,
    'friday': 5,
    'saturday': 6,
    'sunday': 7,
  };

  Set<int> _days(String raw) {
    final value = raw.toLowerCase().replaceAll("'", '');
    if (value.contains('daily') || value.contains('every day')) {
      return {1, 2, 3, 4, 5, 6, 7};
    }
    final found = <String>[];
    for (final entry in _dayNumbers.entries) {
      if (value.contains(entry.key)) found.add(entry.key);
    }
    if (found.isEmpty) return {1, 2, 3, 4, 5, 6, 7};

    final days = <int>{};
    final first = _dayNumbers[found.first]!;
    final linked = value.contains(' to ') || value.contains('-');
    if (linked && found.length >= 2) {
      final last = _dayNumbers[found.last]!;
      for (var d = first; d <= last; d++) {
        days.add(d);
      }
    } else {
      for (final name in found) {
        days.add(_dayNumbers[name]!);
      }
    }
    return days;
  }

  /// Returns the time the reminder was scheduled for, or null if the schedule
  /// could not be understood / was already in the past.
  Future<DateTime?> schedule(BusRoute route) async {
    final minutes = BusRoute.minutesOfDay(route.effectiveDeparture);
    if (minutes == null) return null;
    final days = _days(route.daysOfOperation);
    final now = DateTime.now();

    DateTime? departure;
    for (var i = 0; i < 14; i++) {
      final date = DateTime(now.year, now.month, now.day + i);
      if (!days.contains(date.weekday)) continue;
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
    final id = 2000 + (route.bid ?? route.route.hashCode.abs() % 10000);
    final from = route.displayOrigin ?? route.origin;
    final ok = await NotificationService.instance.schedule(
      id: id,
      when: remindAt,
      title: 'Bus reminder · ${route.company}',
      body: 'Departs $from at ${route.effectiveDeparture}. Get ready!',
    );
    return ok ? remindAt : null;
  }
}
