import 'dart:convert';

class BusStop {
  final String location;
  final String? arrive;
  final String? depart;

  const BusStop({required this.location, this.arrive, this.depart});

  static String? _clean(dynamic v) {
    if (v == null) return null;
    final s = v.toString().trim();
    if (s.isEmpty || s.toLowerCase() == 'null') return null;
    return s;
  }

  factory BusStop.fromJson(Map<String, dynamic> json) => BusStop(
        location: json['location']?.toString() ?? '',
        arrive: _clean(json['arrive']),
        depart: _clean(json['depart']),
      );

  Map<String, dynamic> toJson() => {
        'location': location,
        'arrive': arrive,
        'depart': depart,
      };
}

class BusRoute {
  final int? bid;
  final String company;
  final String route;
  final String origin;
  final String destination;
  final String departureTime;
  final String? arrivalTime;
  final String daysOfOperation;
  final String serviceType;
  final List<BusStop> stops;
  final String? notes;
  final String? phoneNumber;
  final String? relevantDepartureTime;
  final String? relevantArrivalTime;
  final String? displayOrigin;
  final String? displayDestination;
  final String? boardingLocation;

  const BusRoute({
    this.bid,
    required this.company,
    required this.route,
    required this.origin,
    required this.destination,
    required this.departureTime,
    this.arrivalTime,
    required this.daysOfOperation,
    required this.serviceType,
    required this.stops,
    this.notes,
    this.phoneNumber,
    this.relevantDepartureTime,
    this.relevantArrivalTime,
    this.displayOrigin,
    this.displayDestination,
    this.boardingLocation,
  });

  String? get effectiveDeparture => relevantDepartureTime ?? departureTime;
  String? get effectiveArrival => relevantArrivalTime ?? arrivalTime;

  static String? _str(dynamic v) {
    if (v == null) return null;
    final s = v.toString().trim();
    if (s.isEmpty || s.toLowerCase() == 'null') return null;
    return s;
  }

  static List<BusStop> _parseStops(dynamic raw) {
    dynamic data = raw;
    if (data is String) {
      try {
        data = jsonDecode(data);
      } catch (_) {
        return [];
      }
    }
    if (data is! List) return [];
    return data
        .whereType<Map>()
        .map((e) => BusStop.fromJson(Map<String, dynamic>.from(e)))
        .where((s) => s.location.isNotEmpty)
        .toList();
  }

  factory BusRoute.fromJson(Map<String, dynamic> json) {
    final origin = _str(json['origin']) ?? '';
    final destination = _str(json['destination']) ?? '';
    return BusRoute(
      bid: json['BID'] is int ? json['BID'] as int : int.tryParse('${json['BID'] ?? ''}'),
      company: _str(json['company']) ?? 'Unknown Company',
      route: _str(json['route']) ?? '$origin to $destination',
      origin: origin,
      destination: destination,
      departureTime: _str(json['departure_time']) ?? '',
      arrivalTime: _str(json['arrival_time']),
      daysOfOperation: _str(json['days_of_operation']) ?? '',
      serviceType: _str(json['service_type']) ?? 'Regular',
      stops: _parseStops(json['stops_data']),
      notes: _str(json['notes']),
      phoneNumber: _str(json['phone_number']),
      relevantDepartureTime: _str(json['relevant_departure_time']),
      relevantArrivalTime: _str(json['relevant_arrival_time']),
      displayOrigin: _str(json['display_origin']),
      displayDestination: _str(json['display_destination']),
      boardingLocation: _str(json['boarding_location']),
    );
  }

  Map<String, dynamic> toJson() => {
        'BID': bid,
        'company': company,
        'route': route,
        'origin': origin,
        'destination': destination,
        'departure_time': departureTime,
        'arrival_time': arrivalTime,
        'days_of_operation': daysOfOperation,
        'service_type': serviceType,
        'stops_data': stops.map((s) => s.toJson()).toList(),
        'notes': notes,
        'phone_number': phoneNumber,
        'relevant_departure_time': relevantDepartureTime,
        'relevant_arrival_time': relevantArrivalTime,
        'display_origin': displayOrigin,
        'display_destination': displayDestination,
        'boarding_location': boardingLocation,
      };

  /// Minutes since midnight for a time like "2:45 PM"; null if unparseable.
  static int? minutesOfDay(String? raw) {
    if (raw == null) return null;
    final m = RegExp(r'(\d{1,2})\s*:\s*(\d{2})\s*([AaPp][Mm])').firstMatch(raw.trim());
    if (m == null) return null;
    var h = int.parse(m.group(1)!);
    final min = int.parse(m.group(2)!);
    final ap = m.group(3)!.toUpperCase();
    if (ap == 'PM' && h != 12) h += 12;
    if (ap == 'AM' && h == 12) h = 0;
    return h * 60 + min;
  }
}

/// Convert a [TimeOfDay]-style hour/minute into the API's "h:mm AM/PM" format.
String formatBusTime(int hour, int minute) {
  final ap = hour >= 12 ? 'PM' : 'AM';
  var h = hour % 12;
  if (h == 0) h = 12;
  return '$h:${minute.toString().padLeft(2, '0')} $ap';
}
