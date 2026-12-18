import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart';
import 'package:buckme_savings/theme/app_theme.dart';
import 'package:buckme_savings/models/extras.dart';
import 'package:buckme_savings/services/offline_pack_service.dart';
import 'package:buckme_savings/services/tile_cache_provider.dart';
import 'package:buckme_savings/widgets/offline_chip.dart';

/// Reads an offline pack back from disk and shows its tiles on a map, so users
/// can confirm what they downloaded before leaving the area.
class OfflinePackPreviewScreen extends StatefulWidget {
  const OfflinePackPreviewScreen({super.key, required this.pack});

  final OfflinePack pack;

  @override
  State<OfflinePackPreviewScreen> createState() => _OfflinePackPreviewScreenState();
}

class _OfflinePackPreviewScreenState extends State<OfflinePackPreviewScreen> {
  final MapController _mapCtrl = MapController();

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _mapCtrl.move(LatLng(widget.pack.lat, widget.pack.lng), 14);
    });
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppTheme.bg,
      body: Stack(
        children: [
          Positioned.fill(
            child: FlutterMap(
              mapController: _mapCtrl,
              options: MapOptions(
                initialCenter: LatLng(widget.pack.lat, widget.pack.lng),
                initialZoom: 14,
              ),
              children: [
                TileLayer(
                  urlTemplate: 'https://tile.openstreetmap.org/{z}/{x}/{y}.png',
                  userAgentPackageName: CachedTileProvider.userAgent,
                  tileProvider: CachedTileProvider(),
                ),
                MarkerLayer(
                  markers: [
                    Marker(
                      point: LatLng(widget.pack.lat, widget.pack.lng),
                      width: 44,
                      height: 44,
                      child: const Center(
                        child: Icon(Icons.gps_fixed, color: AppTheme.primary, size: 28),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
          Positioned(
            left: 0,
            right: 0,
            top: 0,
            child: SafeArea(
              bottom: false,
              child: Container(
                padding: const EdgeInsets.fromLTRB(4, 6, 8, 10),
                decoration: const BoxDecoration(
                  color: AppTheme.bg,
                  border: Border(bottom: BorderSide(color: Color(0x14FFFFFF))),
                ),
                child: Row(
                  children: [
                    IconButton(
                      onPressed: () => Navigator.pop(context),
                      icon: const Icon(Icons.arrow_back_ios_new, color: AppTheme.textDark, size: 20),
                    ),
                    const SizedBox(width: 4),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(widget.pack.name,
                              style: const TextStyle(fontSize: 17, fontWeight: FontWeight.bold, color: AppTheme.textDark)),
                          Text(
                            '${widget.pack.tiles.length} tiles · z${widget.pack.zoomMin}–${widget.pack.zoomMax}',
                            style: const TextStyle(fontSize: 11, color: AppTheme.textMuted),
                          ),
                        ],
                      ),
                    ),
                    const Positioned(
                      right: 12,
                      top: 90,
                      child: SafeArea(child: OfflineChip()),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
