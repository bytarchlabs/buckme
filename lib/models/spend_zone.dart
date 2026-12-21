// Spend zones: places where it's easy to overspend (a mall, a favourite shop,
// the corner store). Walking into one of these circles nudges the user with
// their no-spend streak. Zones stay on this phone and in backups.

import 'dart:convert';

/// A circle on the map that warns when the user walks in.
class SpendZone {
  const SpendZone({
    required this.id,
    required this.name,
    required this.lat,
    required this.lng,
    this.radius = 200,
    this.note = '',
    required this.createdAt,
  });

  /// Smallest and largest allowed warning radius, in metres.
  static const double minRadius = 50;
  static const double maxRadius = 2000;

  final String id;
  final String name;
  final double lat;
  final double lng;

  /// Warning radius in metres.
  final double radius;

  final String note;

  /// When the zone was created (ms since epoch).
  final int createdAt;

  bool get isValid =>
      id.isNotEmpty &&
      name.trim().isNotEmpty &&
      radius >= minRadius &&
      radius <= maxRadius;

  SpendZone copyWith({
    String? name,
    double? lat,
    double? lng,
    double? radius,
    String? note,
  }) =>
      SpendZone(
        id: id,
        name: name ?? this.name,
        lat: lat ?? this.lat,
        lng: lng ?? this.lng,
        radius: (radius ?? this.radius).clamp(minRadius, maxRadius).toDouble(),
        note: note ?? this.note,
        createdAt: createdAt,
      );

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'lat': lat,
        'lng': lng,
        'radius': radius,
        if (note.isNotEmpty) 'note': note,
        'created_at': createdAt,
      };

  factory SpendZone.fromJson(Map<String, dynamic> j) {
    final created = (j['created_at'] as num?)?.toInt() ??
        DateTime.now().millisecondsSinceEpoch;
    return SpendZone(
      id: j['id']?.toString() ?? '',
      name: j['name']?.toString() ?? '',
      lat: (j['lat'] as num?)?.toDouble() ?? 0,
      lng: (j['lng'] as num?)?.toDouble() ?? 0,
      radius: ((j['radius'] as num?)?.toDouble() ?? 200)
          .clamp(minRadius, maxRadius)
          .toDouble(),
      note: j['note']?.toString() ?? '',
      createdAt: created,
    );
  }

  static String encode(List<SpendZone> items) =>
      jsonEncode(items.map((e) => e.toJson()).toList());

  static List<SpendZone> decode(String raw) {
    if (raw.isEmpty) return [];
    try {
      return (jsonDecode(raw) as List<dynamic>)
          .map((e) => SpendZone.fromJson(e as Map<String, dynamic>))
          .where((z) =>
              z.isValid &&
              z.lat >= -90 &&
              z.lat <= 90 &&
              z.lng >= -180 &&
              z.lng <= 180)
          .toList();
    } catch (_) {
      return [];
    }
  }
}
