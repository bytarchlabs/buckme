// Breadcrumb trails: the GPS path of a trip, kept on the device.
//
// While a trail is recording, every position fix is appended as a breadcrumb.
// Trails are stored locally (no cloud location history), can be replayed on
// the map, and exported as GPX.

import 'dart:convert';
import 'dart:math';

/// One recorded GPS point.
class Breadcrumb {
  const Breadcrumb({
    required this.lat,
    required this.lng,
    required this.at,
    this.speed,
    this.altitude,
  });

  final double lat;
  final double lng;

  /// Milliseconds since epoch.
  final int at;

  /// Metres per second, when the fix reported it.
  final double? speed;
  final double? altitude;

  Map<String, dynamic> toJson() => {
        'lat': lat,
        'lng': lng,
        'at': at,
        if (speed != null) 'speed': speed,
        if (altitude != null) 'alt': altitude,
      };

  factory Breadcrumb.fromJson(Map<String, dynamic> j) => Breadcrumb(
        lat: (j['lat'] as num?)?.toDouble() ?? 0,
        lng: (j['lng'] as num?)?.toDouble() ?? 0,
        at: (j['at'] as num?)?.toInt() ?? 0,
        speed: (j['speed'] as num?)?.toDouble(),
        altitude: (j['alt'] as num?)?.toDouble(),
      );
}

/// A recorded trip: a named list of breadcrumbs.
class Trail {
  const Trail({
    required this.id,
    required this.name,
    required this.startedAt,
    required this.points,
    this.endedAt,
  });

  final String id;
  final String name;
  final int startedAt;
  final int? endedAt;
  final List<Breadcrumb> points;

  int get durationSeconds {
    final end = endedAt ??
        (points.isEmpty
            ? startedAt
            : points.last.at);
    return ((end - startedAt) / 1000).round();
  }

  /// Total distance in metres along the recorded points.
  double get distanceMeters {
    var total = 0.0;
    for (var i = 1; i < points.length; i++) {
      final a = points[i - 1];
      final b = points[i];
      // Equirectangular approximation: plenty for a trip summary.
      const metersPerDegree = 111320.0;
      final dy = (b.lat - a.lat) * metersPerDegree;
      final dx = (b.lng - a.lng) *
          metersPerDegree *
          (0.5 * (cos(a.lat) + cos(b.lat)));
      total += sqrt(dx * dx + dy * dy);
    }
    return total;
  }

  Trail copyWith({String? name, int? endedAt, List<Breadcrumb>? points}) =>
      Trail(
        id: id,
        name: name ?? this.name,
        startedAt: startedAt,
        endedAt: endedAt ?? this.endedAt,
        points: points ?? this.points,
      );

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'started_at': startedAt,
        'ended_at': endedAt,
        'points': points.map((p) => p.toJson()).toList(),
      };

  factory Trail.fromJson(Map<String, dynamic> j) => Trail(
        id: j['id']?.toString() ?? '',
        name: j['name']?.toString() ?? 'Trail',
        startedAt: (j['started_at'] as num?)?.toInt() ?? 0,
        endedAt: (j['ended_at'] as num?)?.toInt(),
        points: (j['points'] as List<dynamic>?)
                ?.map((e) => Breadcrumb.fromJson(e as Map<String, dynamic>))
                .toList() ??
            [],
      );

  /// Standard GPX document, importable by most map and fitness apps.
  String toGpx() {
    final name = _xmlEscape(this.name);
    final buffer = StringBuffer()
      ..writeln('<?xml version="1.0" encoding="UTF-8"?>')
      ..writeln('<gpx version="1.1" creator="BuckMe" '
          'xmlns="http://www.topografix.com/GPX/1/1">')
      ..writeln('  <trk>')
      ..writeln('    <name>$name</name>')
      ..writeln('    <trkseg>');
    for (final p in points) {
      final time = DateTime.fromMillisecondsSinceEpoch(p.at)
          .toUtc()
          .toIso8601String();
      final alt = p.altitude == null ? '' : '<ele>${p.altitude}</ele>';
      buffer.writeln('      <trkpt lat="${p.lat}" lon="${p.lng}">'
          '$alt<time>$time</time></trkpt>');
    }
    buffer
      ..writeln('    </trkseg>')
      ..writeln('  </trk>')
      ..writeln('</gpx>');
    return buffer.toString();
  }

  static String _xmlEscape(String s) => s
      .replaceAll('&', '&amp;')
      .replaceAll('<', '&lt;')
      .replaceAll('>', '&gt;')
      .replaceAll('"', '&quot;');

  static String encode(List<Trail> items) =>
      jsonEncode(items.map((e) => e.toJson()).toList());

  static List<Trail> decode(String raw) {
    if (raw.isEmpty) return [];
    try {
      return (jsonDecode(raw) as List<dynamic>)
          .map((e) => Trail.fromJson(e as Map<String, dynamic>))
          .toList();
    } catch (_) {
      return [];
    }
  }
}
