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

/// Base map layer recolored into the GTA 6 map palette.
///
/// Uses Esri's Light Gray Canvas base, which carries no text, so the recolor
/// (teal water, mint land) happens inside [CachedTileProvider] and gets cached
/// on disk. Labels come from [GtaLabelLayer] and stay untouched.
class GtaTileLayer extends StatelessWidget {
  const GtaTileLayer({super.key});

  @override
  Widget build(BuildContext context) {
    return TileLayer(
      urlTemplate: CachedTileProvider.gtaBaseUrl,
      userAgentPackageName: CachedTileProvider.userAgent,
      tileProvider: CachedTileProvider(gtaStyle: true),
    );
  }
}

/// Label layer that sits on top of [GtaTileLayer].
///
/// Esri's reference tiles are transparent with only text and outlines, so the
/// street and place names render exactly as published: crisp, legible and
/// never color-shifted by the palette.
class GtaLabelLayer extends StatelessWidget {
  const GtaLabelLayer({super.key});

  @override
  Widget build(BuildContext context) {
    return TileLayer(
      urlTemplate: CachedTileProvider.gtaLabelUrl,
      userAgentPackageName: CachedTileProvider.userAgent,
      tileProvider: CachedTileProvider(cacheSubdir: 'labels'),
      tileDisplay: const TileDisplay.fadeIn(),
    );
  }
}
