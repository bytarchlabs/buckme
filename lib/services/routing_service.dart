import 'dart:convert';
import 'package:http/http.dart' as http;
import 'package:latlong2/latlong.dart';

/// Client for the OSRM public routing API (router.project-osrm.org).
class RoutingService {
  static const String _base = 'https://router.project-osrm.org/route/v1/driving';
  static const Duration _timeout = Duration(seconds: 15);

  static Future<List<LatLng>> _fetch(String coords) async {
    final url = Uri.parse('$_base/$coords?overview=full&geometries=geojson');
    try {
      final res = await http.get(url).timeout(_timeout);
      if (res.statusCode != 200) return [];
      final data = json.decode(res.body) as Map<String, dynamic>;
      final routes = data['routes'] as List<dynamic>?;
      if (routes == null || routes.isEmpty) return [];
      final geometry = routes[0]['geometry'] as Map<String, dynamic>;
      final coordinates = geometry['coordinates'] as List<dynamic>;
      return coordinates
          .map((c) => LatLng((c[1] as num).toDouble(), (c[0] as num).toDouble()))
          .toList();
    } catch (_) {
      return [];
    }
  }

  static Future<List<LatLng>> getRoute(LatLng origin, LatLng destination) {
    return _fetch('${origin.longitude},${origin.latitude};${destination.longitude},${destination.latitude}');
  }

  /// Returns the road-following route that passes through every point in order.
  ///
  /// OSRM's public server accepts a limited number of coordinates per request,
  /// so the waypoints are split into small chunks and the resulting legs are
  /// stitched together into one polyline.
  static Future<List<LatLng>> getRouteVia(List<LatLng> points) async {
    if (points.length < 2) return [];
    // Request up to 10 coordinates (9 legs) at a time.
    const maxPointsPerRequest = 10;
    final merged = <LatLng>[];
    var start = 0;
    while (start < points.length - 1) {
      final end = (start + maxPointsPerRequest - 1) >= points.length
          ? points.length - 1
          : start + maxPointsPerRequest - 1;
      final chunk = points.sublist(start, end + 1);
      if (chunk.length < 2) break;
      final coords = chunk.map((p) => '${p.longitude},${p.latitude}').join(';');
      final leg = await _fetch(coords);
      if (leg.isNotEmpty) {
        if (merged.isNotEmpty) {
          final last = merged.last;
          final first = leg.first;
          if (last.latitude == first.latitude && last.longitude == first.longitude) {
            merged.addAll(leg.skip(1));
          } else {
            merged.addAll(leg);
          }
        } else {
          merged.addAll(leg);
        }
      }
      start = end;
    }
    return merged;
  }
}
