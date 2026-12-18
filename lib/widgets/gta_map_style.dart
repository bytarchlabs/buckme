import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';

import 'package:buckme_savings/services/tile_cache_provider.dart';

/// Palette used to make the maps read like the GTA 6 map.
class GtaMapColors {
  GtaMapColors._();

  /// Player blip / route line blue.
  static const Color blip = Color(0xFF5BC8F5);

  /// Route line highlight.
  static const Color route = Color(0xFF69D2FF);

  /// Route outline.
  static const Color routeBorder = Color(0xFFFFFFFF);
}

/// OSM tiles recolored into the GTA 6 map palette.
///
/// The recolor happens per pixel inside [CachedTileProvider] (teal water, mint
/// land, white roads) and the result is cached on disk, so each tile is styled
/// once and the styling keeps working offline.
class GtaTileLayer extends StatelessWidget {
  const GtaTileLayer({super.key});

  static const String tileUrl = 'https://tile.openstreetmap.org/{z}/{x}/{y}.png';

  @override
  Widget build(BuildContext context) {
    return TileLayer(
      urlTemplate: tileUrl,
      userAgentPackageName: CachedTileProvider.userAgent,
      tileProvider: CachedTileProvider(gtaStyle: true),
    );
  }
}
