import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart';
import 'package:provider/provider.dart';

import 'package:buckme_savings/data/app_data.dart';
import 'package:buckme_savings/models/extras.dart';
import 'package:buckme_savings/services/tile_cache_provider.dart';
import 'package:buckme_savings/theme/app_theme.dart';
import 'package:buckme_savings/widgets/map_markers.dart';

/// The app's one map: shared tile layer, styling, user blip, note layer and
/// optional tap-to-place-note behaviour.
///
/// Every screen that shows a map uses this widget, so the tile cache, the
/// offline behaviour and the look stay identical everywhere.
class BuckMap extends StatelessWidget {
  const BuckMap({
    super.key,
    required this.mapController,
    this.initialCenter,
    this.initialZoom = 12,
    this.onMapTap,
    this.onMapLongPress,
    this.layers = const [],
    this.beforeLayers = const [],
    this.showUserMarker = true,
    this.userPoint,
    this.showNotes = true,
    this.onNoteTap,
    this.placingNote = false,
    this.placingNoteLabel = 'Tap the map to drop a note',
    this.onCancelPlacing,
  });

  final MapController mapController;
  final LatLng? initialCenter;
  final double initialZoom;
  final ValueChanged<LatLng>? onMapTap;

  /// Called with the pressed point on a long press (drop a pin / note).
  final ValueChanged<LatLng>? onMapLongPress;

  /// Layers drawn after the built-in ones (markers, routes…).
  final List<Widget> layers;

  /// Layers drawn before [layers] but after tiles (polylines…).
  final List<Widget> beforeLayers;

  final bool showUserMarker;
  final LatLng? userPoint;

  /// Draw the saved map notes.
  final bool showNotes;
  final ValueChanged<MapNote>? onNoteTap;

  /// When true, a banner asks the user to tap the map to drop a note.
  final bool placingNote;

  /// Text shown in the tap-to-place banner.
  final String placingNoteLabel;
  final VoidCallback? onCancelPlacing;

  @override
  Widget build(BuildContext context) {
    final notes = showNotes
        ? context.watch<AppData>().mapNotes
        : const <MapNote>[];
    final user = userPoint;
    return Stack(
      children: [
        FlutterMap(
          mapController: mapController,
          options: MapOptions(
            initialCenter: initialCenter ?? _belizeCenter,
            initialZoom: initialZoom,
            onTap: onMapTap == null ? null : (_, point) => onMapTap!(point),
            onLongPress:
                onMapLongPress == null ? null : (_, point) => onMapLongPress!(point),
          ),
          children: [
            TileLayer(
              urlTemplate: 'https://tile.openstreetmap.org/{z}/{x}/{y}.png',
              userAgentPackageName: CachedTileProvider.userAgent,
              tileProvider: CachedTileProvider(),
            ),
            ...beforeLayers,
            if (showNotes && notes.isNotEmpty)
              MarkerLayer(
                markers: [
                  for (final note in notes)
                    Marker(
                      point: LatLng(note.lat, note.lng),
                      width: 36,
                      height: 36,
                      child: GestureDetector(
                        onTap: onNoteTap == null ? null : () => onNoteTap!(note),
                        child: Container(
                          width: 30,
                          height: 30,
                          decoration: BoxDecoration(
                            color: AppTheme.primary.withValues(alpha: 0.2),
                            shape: BoxShape.circle,
                            border: Border.all(color: AppTheme.accent),
                          ),
                          child: const Icon(Icons.sticky_note_2,
                              color: AppTheme.accent, size: 16),
                        ),
                      ),
                    ),
                ],
              ),
            if (showUserMarker && user != null)
              MarkerLayer(
                markers: [
                  Marker(
                    point: user,
                    width: 52,
                    height: 52,
                    child: const Center(child: LiveUserMarker()),
                  ),
                ],
              ),
            ...layers,
          ],
        ),
        if (placingNote)
          Positioned(
            top: 12,
            left: 12,
            right: 12,
            child: SafeArea(
              bottom: false,
              child: Container(
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: const Color(0xEE1A1025),
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: AppTheme.primary),
                ),
                child: Row(
                  children: [
                    const Icon(Icons.add_location_alt,
                        color: AppTheme.primary, size: 18),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        placingNoteLabel,
                        style: const TextStyle(
                            color: AppTheme.textDark,
                            fontSize: 13,
                            fontWeight: FontWeight.w600),
                      ),
                    ),
                    GestureDetector(
                      onTap: onCancelPlacing,
                      child: const Icon(Icons.close,
                          color: AppTheme.textMuted, size: 18),
                    ),
                  ],
                ),
              ),
            ),
          ),
      ],
    );
  }

  static const LatLng _belizeCenter = LatLng(17.1899, -88.4976);
}
