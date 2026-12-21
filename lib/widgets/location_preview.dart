import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart';

import 'package:buckme_savings/services/tile_cache_provider.dart';
import 'package:buckme_savings/theme/app_theme.dart';

/// Opens the map focused on a shared location.
void openLocationOnMap(BuildContext context, double lat, double lng) {
  Navigator.pushNamed(context, '/atm', arguments: (lat: lat, lng: lng));
}

/// Snapchat-style round map preview of a shared location, with a pin in the
/// middle. Tapping it opens the full map on that point.
///
/// The tile provider needs the file system, so on web the circle falls back
/// to a plain gradient with the pin instead of a map.
class LocationPreview extends StatelessWidget {
  const LocationPreview({
    super.key,
    required this.lat,
    required this.lng,
    this.size = 72,
    this.onTap,
  });

  final double lat;
  final double lng;
  final double size;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    // LatLng asserts a real coordinate, so validate before building it.
    final canMap = !kIsWeb &&
        lat.isFinite &&
        lng.isFinite &&
        lat >= -90 &&
        lat <= 90 &&
        lng >= -180 &&
        lng <= 180;
    final circle = ClipOval(
      child: SizedBox(
        width: size,
        height: size,
        child: Stack(
          fit: StackFit.expand,
          children: [
            if (canMap)
              // The map is only decoration: no gestures, no controller.
              IgnorePointer(
                child: FlutterMap(
                  options: MapOptions(
                    initialCenter: LatLng(lat, lng),
                    initialZoom: 15,
                    interactionOptions: const InteractionOptions(
                      flags: InteractiveFlag.none,
                    ),
                  ),
                  children: [
                    TileLayer(
                      urlTemplate:
                          'https://tile.openstreetmap.org/{z}/{x}/{y}.png',
                      userAgentPackageName: CachedTileProvider.userAgent,
                      tileProvider: CachedTileProvider(),
                    ),
                  ],
                ),
              )
            else
              const DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    colors: [Color(0xFF134E4A), Color(0xFF1E1B4B)],
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                  ),
                ),
              ),
            // Pin at the centre: a teardrop tip marks the exact spot.
            Align(
              alignment: Alignment.center,
              child: Transform.translate(
                offset: Offset(0, -size * 0.07),
                child: Icon(
                  Icons.location_on_rounded,
                  color: AppTheme.primary,
                  size: size * 0.42,
                  shadows: const [
                    Shadow(color: Colors.black87, blurRadius: 4),
                  ],
                ),
              ),
            ),
            // A dot under the pin tip shows the exact coordinate.
            Align(
              alignment: Alignment.center,
              child: Transform.translate(
                offset: Offset(0, size * 0.09),
                child: Container(
                  width: 6,
                  height: 6,
                  decoration: BoxDecoration(
                    color: AppTheme.primary,
                    shape: BoxShape.circle,
                    border: Border.all(color: Colors.white, width: 1.5),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
    return Semantics(
      button: onTap != null,
      label: 'Location on map',
      child: GestureDetector(
        onTap: onTap ?? () => openLocationOnMap(context, lat, lng),
        child: Container(
          width: size,
          height: size,
          padding: const EdgeInsets.all(2),
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            border: Border.all(color: Colors.white70, width: 1.5),
            boxShadow: const [
              BoxShadow(color: Colors.black45, blurRadius: 6),
            ],
          ),
          child: circle,
        ),
      ),
    );
  }
}
