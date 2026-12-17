import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:geolocator/geolocator.dart';
import 'package:latlong2/latlong.dart';
import 'package:buckme_savings/models/bus_route.dart';
import 'package:buckme_savings/services/bus_location_service.dart';
import 'package:buckme_savings/services/routing_service.dart';
import 'package:buckme_savings/theme/app_theme.dart';
import 'package:buckme_savings/widgets/app_toast.dart';

/// Full-screen map for one bus route, with live GPS, numbered waypoints and
/// a driving route from the user's position to the boarding stop.
class BusRouteMapScreen extends StatefulWidget {
  final BusRoute route;
  final Position? position;

  const BusRouteMapScreen({super.key, required this.route, this.position});

  @override
  State<BusRouteMapScreen> createState() => _BusRouteMapScreenState();
}

class _BusRouteMapScreenState extends State<BusRouteMapScreen> {
  final MapController _mapCtrl = MapController();
  final BusLocationService _locations = BusLocationService.instance;
  StreamSubscription<Position>? _posSub;
  Position? _position;
  List<BusLocation> _waypoints = [];
  List<LatLng> _userRoute = [];
  List<LatLng> _roadRoute = [];
  int _routeRequestId = 0;
  int? _selected;
  bool _loading = true;
  String? _error;

  static const LatLng _belizeCenter = LatLng(17.1899, -88.4976);

  LatLng get _userLatLng => _position == null
      ? _belizeCenter
      : LatLng(_position!.latitude, _position!.longitude);

  @override
  void initState() {
    super.initState();
    _position = widget.position;
    _init();
  }

  @override
  void dispose() {
    _posSub?.cancel();
    super.dispose();
  }

  Future<void> _init() async {
    final names = widget.route.stops.isNotEmpty
        ? widget.route.stops.map((s) => s.location)
        : [widget.route.origin, widget.route.destination];
    var points = await _locations.findAll(names);
    if (points.isEmpty) {
      points = await _locations.findAll([widget.route.origin, widget.route.destination]);
    }
    if (!mounted) return;
    setState(() {
      _waypoints = points;
      _loading = false;
    });
    _focusMap();
    _fetchRoadRoute();
    await _initLocation();
    if (_position != null) _fetchUserRoute();
  }

  Future<void> _fetchRoadRoute() async {
    final targets = _waypoints.map((e) => e.point).toList();
    if (targets.length < 2) return;
    final requestId = ++_routeRequestId;
    final path = await RoutingService.getRouteVia(targets);
    if (!mounted || requestId != _routeRequestId) return;
    if (path.length > 1) {
      setState(() => _roadRoute = path);
      _focusMap();
    }
  }

  Future<void> _initLocation() async {
    try {
      if (!await Geolocator.isLocationServiceEnabled()) {
        if (mounted) setState(() => _error = 'Location services are disabled');
        return;
      }
      var permission = await Geolocator.checkPermission();
      if (permission == LocationPermission.denied) {
        permission = await Geolocator.requestPermission();
      }
      if (permission == LocationPermission.denied ||
          permission == LocationPermission.deniedForever) {
        if (mounted) setState(() => _error = 'Location permission not granted');
        return;
      }
      final pos = await Geolocator.getCurrentPosition(desiredAccuracy: LocationAccuracy.medium);
      if (!mounted) return;
      setState(() {
        _position = pos;
        _error = null;
      });
      _posSub?.cancel();
      _posSub = Geolocator.getPositionStream(
        locationSettings: const LocationSettings(accuracy: LocationAccuracy.medium, distanceFilter: 30),
      ).listen((p) {
        if (!mounted) return;
        setState(() => _position = p);
        if (_waypoints.isNotEmpty) _fetchUserRoute();
      });
    } catch (_) {
      if (mounted) setState(() => _error = 'Live location unavailable');
    }
  }

  Future<void> _fetchUserRoute() async {
    if (_waypoints.isEmpty || _position == null) return;
    final path = await RoutingService.getRoute(_userLatLng, _waypoints.first.point);
    if (mounted && path.isNotEmpty) setState(() => _userRoute = path);
  }

  void _focusMap() {
    final points = _roadRoute.length > 1
        ? _roadRoute
        : _waypoints.map((e) => e.point).toList();
    if (points.isEmpty) {
      try {
        _mapCtrl.move(_userLatLng, 7);
      } catch (_) {}
      return;
    }
    double lat = 0, lng = 0;
    for (final p in points) {
      lat += p.latitude;
      lng += p.longitude;
    }
    final center = points.length == 1
        ? points.first
        : LatLng(lat / points.length, lng / points.length);
    var span = 0.0;
    for (final p in points) {
      final d = (p.latitude - center.latitude).abs() + (p.longitude - center.longitude).abs();
      if (d > span) span = d;
    }
    double zoom = 12.0;
    if (span > 8) zoom = 5;
    else if (span > 4) zoom = 6;
    else if (span > 2) zoom = 6.8;
    else if (span > 1) zoom = 7.5;
    else if (span > 0.5) zoom = 8.5;
    else if (span > 0.2) zoom = 9.5;
    else if (span > 0.08) zoom = 10.5;
    try {
      _mapCtrl.move(center, zoom);
    } catch (_) {}
  }

  String _timingFor(BusLocation loc) {
    final keys = <String>{BusLocationService.normalize(loc.name)};
    for (final a in loc.aliases) {
      keys.add(BusLocationService.normalize(a));
    }
    for (final stop in widget.route.stops) {
      final k = BusLocationService.normalize(stop.location);
      if (keys.contains(k)) {
        if (stop.arrive != null && stop.depart != null && stop.arrive != stop.depart) {
          return 'Arrives ${stop.arrive} · Departs ${stop.depart}';
        }
        if (stop.depart != null) return 'Departs ${stop.depart}';
        if (stop.arrive != null) return 'Arrives ${stop.arrive}';
      }
    }
    return '';
  }

  @override
  Widget build(BuildContext context) {
    final waypointPoints = _waypoints.map((e) => e.point).toList();
    return Scaffold(
      backgroundColor: AppTheme.bg,
      body: SafeArea(
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(8, 8, 12, 8),
              child: Row(
                children: [
                  IconButton(
                    onPressed: () => Navigator.pop(context),
                    icon: const Icon(Icons.arrow_back_ios_new, color: AppTheme.textDark, size: 20),
                  ),
                  Container(
                    width: 38,
                    height: 38,
                    decoration: BoxDecoration(color: AppTheme.primary.withValues(alpha: 0.14), borderRadius: BorderRadius.circular(10)),
                    child: const Icon(Icons.directions_bus, color: AppTheme.primary, size: 20),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(widget.route.company, style: const TextStyle(color: AppTheme.textDark, fontWeight: FontWeight.bold, fontSize: 15)),
                        Text('${_waypoints.length} waypoints · ${widget.route.effectiveDeparture ?? '--'}',
                            style: const TextStyle(color: AppTheme.textMuted, fontSize: 11)),
                      ],
                    ),
                  ),
                  IconButton(
                    tooltip: 'Recenter',
                    onPressed: () {
                      try {
                        _mapCtrl.move(_userLatLng, 12);
                      } catch (_) {}
                    },
                    icon: const Icon(Icons.my_location, color: AppTheme.primary, size: 20),
                  ),
                ],
              ),
            ),
            Expanded(
              flex: 3,
              child: Container(
                margin: const EdgeInsets.symmetric(horizontal: 12),
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(16),
                  border: Border.all(color: AppTheme.primary.withValues(alpha: 0.25)),
                ),
                clipBehavior: Clip.antiAlias,
                child: Stack(
                  children: [
                    FlutterMap(
                      mapController: _mapCtrl,
                      options: MapOptions(
                        initialCenter: _userLatLng,
                        initialZoom: 9,
                        onTap: (_, __) => setState(() => _selected = null),
                      ),
                      children: [
                        TileLayer(
                          urlTemplate: 'https://tile.openstreetmap.org/{z}/{x}/{y}.png',
                          userAgentPackageName: 'com.buckme.savings',
                        ),
                        if (waypointPoints.length > 1 && _roadRoute.length > 1)
                          PolylineLayer(
                            polylines: [
                              Polyline(points: _roadRoute, color: AppTheme.primary, strokeWidth: 5, borderColor: Colors.black54, borderStrokeWidth: 1.5),
                            ],
                          )
                        else if (waypointPoints.length > 1 && _roadRoute.isEmpty)
                          PolylineLayer(
                            polylines: [
                              Polyline(points: waypointPoints, color: AppTheme.primary.withValues(alpha: 0.55), strokeWidth: 3),
                            ],
                          ),
                        if (_userRoute.length > 1)
                          PolylineLayer(
                            polylines: [
                              Polyline(points: _userRoute, color: AppTheme.savings, strokeWidth: 4),
                            ],
                          ),
                        MarkerLayer(
                          markers: [
                            Marker(
                              point: _userLatLng,
                              width: 38,
                              height: 38,
                              child: Container(
                                decoration: BoxDecoration(
                                  color: AppTheme.primary,
                                  shape: BoxShape.circle,
                                  border: Border.all(color: Colors.white, width: 3),
                                  boxShadow: const [BoxShadow(color: Colors.black54, blurRadius: 6)],
                                ),
                                child: const Icon(Icons.person, color: Colors.white, size: 18),
                              ),
                            ),
                            ...List.generate(_waypoints.length, (i) {
                              final w = _waypoints[i];
                              final last = i == _waypoints.length - 1;
                              final active = _selected == i;
                              return Marker(
                                point: w.point,
                                width: 38,
                                height: 38,
                                child: GestureDetector(
                                  onTap: () => setState(() => _selected = i),
                                  child: Container(
                                    decoration: BoxDecoration(
                                      color: active ? AppTheme.warning : (last ? AppTheme.savings : AppTheme.primary),
                                      shape: BoxShape.circle,
                                      border: Border.all(color: Colors.white, width: 2),
                                      boxShadow: const [BoxShadow(color: Colors.black45, blurRadius: 4)],
                                    ),
                                    child: Center(
                                      child: Text('${i + 1}', style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 14)),
                                    ),
                                  ),
                                ),
                              );
                            }),
                          ],
                        ),
                      ],
                    ),
                    if (_loading)
                      const Center(child: CircularProgressIndicator(color: AppTheme.primary)),
                    Positioned(
                      left: 10,
                      top: 10,
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                        decoration: const BoxDecoration(color: Color(0xAA000000), borderRadius: BorderRadius.all(Radius.circular(10))),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            const Icon(Icons.navigation, color: AppTheme.savings, size: 13),
                            const SizedBox(width: 6),
                            Text(
                              _position == null ? 'Location unavailable' : 'Live GPS · ${_waypoints.length} waypoints',
                              style: const TextStyle(color: AppTheme.textDark, fontSize: 11, fontWeight: FontWeight.w600),
                            ),
                          ],
                        ),
                      ),
                    ),
                    if (_error != null)
                      Positioned(
                        left: 10,
                        bottom: 10,
                        child: Container(
                          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
                          decoration: const BoxDecoration(color: Color(0xAA000000), borderRadius: BorderRadius.all(Radius.circular(8))),
                          child: Text(_error!, style: const TextStyle(color: AppTheme.warning, fontSize: 11)),
                        ),
                      ),
                  ],
                ),
              ),
            ),
            Expanded(
              flex: 2,
              child: _loading
                  ? const SizedBox.shrink()
                  : _waypoints.isEmpty
                      ? Center(
                          child: Padding(
                            padding: const EdgeInsets.all(24),
                            child: Text('No coordinates available for this route.',
                                textAlign: TextAlign.center,
                                style: const TextStyle(color: AppTheme.textMuted, fontSize: 13)),
                          ),
                        )
                      : ListView.separated(
                          padding: const EdgeInsets.fromLTRB(16, 10, 16, 20),
                          itemCount: _waypoints.length,
                          separatorBuilder: (_, __) => const SizedBox(height: 8),
                          itemBuilder: (_, i) {
                            final w = _waypoints[i];
                            final last = i == _waypoints.length - 1;
                            final timing = _timingFor(w);
                            return Card(
                              color: _selected == i ? AppTheme.card.withValues(alpha: 0.95) : const Color(0xFF120B1C),
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(12),
                                side: BorderSide(color: _selected == i ? AppTheme.primary : Colors.white10),
                              ),
                              child: ListTile(
                                onTap: () {
                                  setState(() => _selected = i);
                                  try {
                                    _mapCtrl.move(w.point, 13);
                                  } catch (_) {}
                                },
                                leading: CircleAvatar(
                                  backgroundColor: last ? AppTheme.savings : AppTheme.primary,
                                  child: Text('${i + 1}', style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 12)),
                                ),
                                title: Text(w.name, style: const TextStyle(color: AppTheme.textDark, fontWeight: FontWeight.w600, fontSize: 13)),
                                subtitle: timing.isEmpty
                                    ? null
                                    : Text(timing, style: const TextStyle(color: AppTheme.textMuted, fontSize: 11)),
                                trailing: IconButton(
                                  tooltip: 'Directions to here',
                                  icon: const Icon(Icons.directions, color: AppTheme.primary, size: 20),
                                  onPressed: () async {
                                    final path = await RoutingService.getRoute(_userLatLng, w.point);
                                    if (!mounted) return;
                                    if (path.isEmpty) {
                                      AppToast.warning(this.context, 'No driving route available');
                                      return;
                                    }
                                    setState(() {
                                      _userRoute = path;
                                      _selected = i;
                                    });
                                    try {
                                      _mapCtrl.move(w.point, 10);
                                    } catch (_) {}
                                  },
                                ),
                              ),
                            );
                          },
                        ),
            ),
          ],
        ),
      ),
    );
  }
}
