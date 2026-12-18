import 'dart:convert';

/// A commute record: a daily trip that costs money and/or time.
///
/// The app does not need a real GPS trace to make this useful — a trip is
/// defined by origin/destination plus the travel time and cost actually
/// spent, so it works offline and on any device without location permission.
class CommuteTrip {
  final String id;
  final String from;
  final String to;
  final double minutes;
  final double cost;
  final int count;

  const CommuteTrip({
    required this.id,
    required this.from,
    required this.to,
    required this.minutes,
    required this.cost,
    this.count = 1,
  });

  Map<String, dynamic> toJson() => {
        'id': id,
        'from': from,
        'to': to,
        'minutes': minutes,
        'cost': cost,
        'count': count,
      };

  factory CommuteTrip.fromJson(Map<String, dynamic> j) => CommuteTrip(
        id: j['id']?.toString() ?? '',
        from: j['from']?.toString() ?? 'Home',
        to: j['to']?.toString() ?? 'Work',
        minutes: (j['minutes'] as num?)?.toDouble() ?? 0,
        cost: (j['cost'] as num?)?.toDouble() ?? 0,
        count: (j['count'] as num?)?.toInt() ?? 1,
      );

  CommuteTrip copyWith({double? minutes, double? cost, int? count}) => CommuteTrip(
        id: id,
        from: from,
        to: to,
        minutes: minutes ?? this.minutes,
        cost: cost ?? this.cost,
        count: count ?? this.count,
      );

  static String encode(List<CommuteTrip> trips) => jsonEncode(trips.map((t) => t.toJson()).toList());

  static List<CommuteTrip> decode(String raw) {
    if (raw.isEmpty) return [];
    try {
      return (jsonDecode(raw) as List<dynamic>)
          .map((e) => CommuteTrip.fromJson(e as Map<String, dynamic>))
          .toList();
    } catch (_) {
      return [];
    }
  }
}
