import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:geolocator/geolocator.dart' show Position;
import 'package:latlong2/latlong.dart';

import 'package:buckme_savings/services/live_location_service.dart';
import 'package:buckme_savings/services/tile_cache_provider.dart';
import 'package:buckme_savings/theme/app_theme.dart';

/// The map an extension renders through `hostMapView`.
///
/// It is the app's own map stack (same OpenStreetMap tiles, same offline tile
/// cache, same look), so a map drawn by an extension behaves exactly like the
/// maps in the native screens. Markers come from the extension as plain maps:
/// `{lat, lng, label?, color? (ARGB int)}`. With [showUser] the shared live
/// location marker is drawn as it moves.
class ExtensionMapView extends StatefulWidget {
  const ExtensionMapView({
    super.key,
    required this.lat,
    required this.lng,
    this.zoom = 13,
    this.markers = const [],
    this.showUser = true,
  });

  final double lat;
  final double lng;
  final double zoom;
  final List<Map<String, dynamic>> markers;
  final bool showUser;

  @override
  State<ExtensionMapView> createState() => _ExtensionMapViewState();
}

class _ExtensionMapViewState extends State<ExtensionMapView> {
  final MapController _controller = MapController();

  @override
  void initState() {
    super.initState();
    if (widget.showUser) {
      // Warms the shared GPS feed so the user blip appears without the
      // extension having to call hostLocationSnapshot first.
      unawaited(LiveLocationService.instance.start());
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  List<Marker> _pins() {
    final pins = <Marker>[];
    for (final raw in widget.markers) {
      final lat = (raw['lat'] as num?)?.toDouble();
      final lng = (raw['lng'] as num?)?.toDouble();
      if (lat == null || lng == null) continue;
      final label = (raw['label'] ?? '').toString();
      final colorValue = raw['color'];
      final color = colorValue is num
          ? Color(colorValue.toInt())
          : AppTheme.primary;
      pins.add(
        Marker(
          point: LatLng(lat, lng),
          width: 44,
          height: 44,
          child: Tooltip(
            message: label,
            child: Icon(Icons.location_on, color: color, size: 36),
          ),
        ),
      );
    }
    return pins;
  }

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<Position>(
      stream: widget.showUser ? LiveLocationService.instance.stream : null,
      initialData: widget.showUser ? LiveLocationService.instance.current : null,
      builder: (context, snapshot) {
        final user = snapshot.data;
        return FlutterMap(
          mapController: _controller,
          options: MapOptions(
            initialCenter: LatLng(widget.lat, widget.lng),
            initialZoom: widget.zoom.clamp(1.0, 19.0),
          ),
          children: [
            TileLayer(
              urlTemplate: 'https://tile.openstreetmap.org/{z}/{x}/{y}.png',
              userAgentPackageName: CachedTileProvider.userAgent,
              tileProvider: CachedTileProvider(),
            ),
            MarkerLayer(
              markers: [
                ..._pins(),
                if (widget.showUser && user != null)
                  Marker(
                    point: LatLng(user.latitude, user.longitude),
                    width: 40,
                    height: 40,
                    child: Container(
                      decoration: BoxDecoration(
                        color: AppTheme.primary.withValues(alpha: 0.2),
                        shape: BoxShape.circle,
                      ),
                      child: const Icon(
                        Icons.my_location,
                        color: AppTheme.primary,
                        size: 22,
                      ),
                    ),
                  ),
              ],
            ),
          ],
        );
      },
    );
  }
}
