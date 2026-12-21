import 'dart:convert';

import 'package:flutter/services.dart' show rootBundle;
import 'package:latlong2/latlong.dart';

import 'offline_router.dart';
import 'routing_mode.dart';
import 'routing_service.dart';

/// Road routes between bus terminals, computed once and bundled with the app.
///
/// The terminal set is fixed, so the polylines for terminal-to-terminal legs
/// can be precomputed. When OSRM is unreachable, the app draws these instead
/// of a straight line, so offline bus routes still follow the roads.
class RouteCacheService {
  RouteCacheService._();
  static final RouteCacheService instance = RouteCacheService._();

  static const String _asset = 'assets/data/route_cache.json';

  /// On-device router shared with the settings screen (see offline_router).
  final OfflineRouter _offlineRouter = offlineRouterInstance;

  // Keyed by rounded "lat,lng;lat,lng" pairs.
  Map<String, List<LatLng>>? _cache;

  Future<void> _load() async {
    if (_cache != null) return;
    final map = <String, List<LatLng>>{};
    try {
      final raw = await rootBundle.loadString(_asset);
      final data = jsonDecode(raw) as Map<String, dynamic>;
      data.forEach((key, value) {
        final list = (value as List<dynamic>)
            .map((p) => LatLng((p[0] as num).toDouble(), (p[1] as num).toDouble()))
            .toList();
        if (list.length > 1) map[key] = list;
      });
    } catch (_) {
      // No bundled cache: routes simply fall back to straight lines.
    }
    _cache = map;
  }

  /// Stable key for a leg, independent of tiny GPS/coordinate differences.
  static String keyFor(LatLng from, LatLng to) {
    String f(LatLng p) =>
        '${p.latitude.toStringAsFixed(3)},${p.longitude.toStringAsFixed(3)}';
    return '${f(from)};${f(to)}';
  }

  /// Route for [points], preferring OSRM and falling back to cached legs.
  ///
  /// In offline mode the on-device road graph is tried first; if it has no
  /// path (graph not downloaded yet), OSRM is still used while online, and
  /// the bundled terminal cache covers the rest.
  Future<List<LatLng>> routeVia(List<LatLng> points) async {
    if (points.length < 2) return [];
    if (routingModeHolder.offline) {
      final local = await _routeViaOffline(points);
      if (local.length > 1) return local;
    }
    final live = await RoutingService.getRouteVia(points);
    if (live.length > 1) return live;

    await _load();
    final merged = <LatLng>[];
    for (var i = 0; i < points.length - 1; i++) {
      final leg = _cache![keyFor(points[i], points[i + 1])] ??
          _cache![keyFor(points[i + 1], points[i])]?.reversed.toList();
      if (leg == null || leg.isEmpty) continue;
      if (merged.isEmpty) {
        merged.addAll(leg);
      } else {
        merged.addAll(leg.skip(1));
      }
    }
    if (merged.length > 1) return merged;
    return [];
  }

  /// Route for a single leg, preferring OSRM and falling back to the cache.
  ///
  /// In offline mode the on-device road graph is tried first, then OSRM
  /// while online, then the bundled cache for known terminal legs.
  Future<List<LatLng>> route(LatLng from, LatLng to) async {
    if (routingModeHolder.offline) {
      final local = await _offlineRouter.route(from, to);
      if (local.length > 1) return local;
    }
    final live = await RoutingService.getRoute(from, to);
    if (live.length > 1) return live;
    await _load();
    final leg = _cache![keyFor(from, to)] ??
        _cache![keyFor(to, from)]?.reversed.toList();
    return leg ?? [];
  }

  /// Routes across every leg with the on-device graph, stitching the legs.
  Future<List<LatLng>> _routeViaOffline(List<LatLng> points) async {
    final merged = <LatLng>[];
    for (var i = 0; i < points.length - 1; i++) {
      final leg = await _offlineRouter.route(points[i], points[i + 1]);
      if (leg.length < 2) return [];
      if (merged.isEmpty) {
        merged.addAll(leg);
      } else {
        merged.addAll(leg.skip(1));
      }
    }
    return merged;
  }
}
