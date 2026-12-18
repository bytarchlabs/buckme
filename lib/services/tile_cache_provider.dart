import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/painting.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:http/http.dart' as http;
import 'package:latlong2/latlong.dart';
import 'package:path_provider/path_provider.dart';

/// Tile provider that keeps every tile it downloads on disk, so map areas that
/// have been viewed once keep rendering when the device is offline.
///
/// When [gtaStyle] is set, each tile is recolored into the GTA 6 map palette
/// (teal water, mint land, white roads) as it loads. The recolored tile is
/// what gets cached, so the work happens once per tile.
class CachedTileProvider extends TileProvider {
  CachedTileProvider({super.headers, this.gtaStyle = false});

  final bool gtaStyle;

  static const String userAgent = 'com.bytarch.buckme_savings';
  static Directory? _cacheDir;
  static bool _prefetched = false;

  /// Where downloaded tiles are stored. Initialised lazily so the provider can
  /// be constructed synchronously inside a widget build.
  static Future<Directory> cacheDir({bool styled = false}) async {
    final existing = _cacheDir;
    if (existing != null) {
      if (!styled) return existing;
      final styledDir = Directory('${existing.path}${Platform.pathSeparator}gta-v2');
      if (!await styledDir.exists()) await styledDir.create(recursive: true);
      return styledDir;
    }
    final base = await getApplicationCacheDirectory();
    final dir = Directory('${base.path}${Platform.pathSeparator}map_tiles');
    if (!await dir.exists()) await dir.create(recursive: true);
    _cacheDir = dir;
    return cacheDir(styled: styled);
  }

  /// Warms the disk cache around [center] once per app run, so the area around
  /// ATMs and bus terminals is available offline after a single online visit.
  static Future<void> prefetch(
    LatLng center, {
    int minZoom = 10,
    int maxZoom = 14,
    double radiusKm = 2.5,
  }) async {
    if (_prefetched) return;
    _prefetched = true;
    final dir = await cacheDir();
    final client = http.Client();
    try {
      for (var zoom = minZoom; zoom <= maxZoom; zoom++) {
        for (final tile in _tilesAround(center, zoom, radiusKm)) {
          final file = File('${dir.path}${Platform.pathSeparator}'
              '$zoom-${tile.$1}-${tile.$2}.png');
          if (await file.exists()) continue;
          final url =
              'https://tile.openstreetmap.org/$zoom/${tile.$1}/${tile.$2}.png';
          try {
            final res = await client
                .get(Uri.parse(url), headers: {'User-Agent': userAgent})
                .timeout(const Duration(seconds: 8));
            if (res.statusCode == 200 && res.bodyBytes.isNotEmpty) {
              await file.writeAsBytes(res.bodyBytes, flush: false);
              // Style it right away so the GTA cache is warm too.
              try {
                final styledDir = await cacheDir(styled: true);
                final styledFile = File(
                    '${styledDir.path}${Platform.pathSeparator}$zoom-${tile.$1}-${tile.$2}.png');
                if (!await styledFile.exists()) {
                  await styledFile.writeAsBytes(
                      await _CachedTileImage.recolorPng(res.bodyBytes),
                      flush: false);
                }
              } catch (_) {
                // Styling is cosmetic; keep the raw tile.
              }
            }
          } catch (_) {
            // Offline or throttled: stop warming, keep what we have.
            return;
          }
        }
      }
    } finally {
      client.close();
    }
  }

  static Iterable<(int, int)> _tilesAround(
      LatLng center, int zoom, double radiusKm) sync* {
    final dLat = radiusKm / 111.0;
    final cosLat = math.cos(center.latitude * math.pi / 180).abs().clamp(0.1, 1.0);
    final dLng = radiusKm / (111.0 * cosLat);
    final topLeft = _tileOf(LatLng(center.latitude + dLat, center.longitude - dLng), zoom);
    final bottomRight = _tileOf(LatLng(center.latitude - dLat, center.longitude + dLng), zoom);
    final n = 1 << zoom;
    final x0 = math.max(0, math.min(topLeft.$1, bottomRight.$1));
    final x1 = math.min(n - 1, math.max(topLeft.$1, bottomRight.$1));
    final y0 = math.max(0, math.min(topLeft.$2, bottomRight.$2));
    final y1 = math.min(n - 1, math.max(topLeft.$2, bottomRight.$2));
    for (var x = x0; x <= x1; x++) {
      for (var y = y0; y <= y1; y++) {
        yield (x, y);
      }
    }
  }

  static (int, int) _tileOf(LatLng p, int z) {
    final n = 1 << z;
    final x = ((p.longitude + 180) / 360 * n).floor();
    final latRad = p.latitude * math.pi / 180;
    final y = ((1 - math.log(math.tan(latRad) + 1 / math.cos(latRad)) / math.pi) / 2 * n)
        .floor();
    return (x, y);
  }

  @override
  ImageProvider getImage(TileCoordinates coordinates, TileLayer options) {
    return _CachedTileImage(
      url: getTileUrl(coordinates, options),
      coords: coordinates,
      headers: headers,
      gtaStyle: gtaStyle,
    );
  }
}

/// Recolors one RGBA tile into the GTA 6 map palette.
///
/// The mapping mirrors the official Leonida map: teal water, pale mint land,
/// white roads, dark slate labels, deeper mint parks. It has to be per-pixel
/// and non-linear, since OSM water and land share a similar luminance.
Uint8List gtaRecolor(Uint8List rgba) {
  final out = Uint8List.fromList(rgba);
  int mix(int a, int b, double t) => (a + (b - a) * t).round().clamp(0, 255);
  for (var i = 0; i < out.length; i += 4) {
    final r = rgba[i], g = rgba[i + 1], b = rgba[i + 2];
    final mx = math.max(r, math.max(g, b));
    final mn = math.min(r, math.min(g, b));
    final lum = 0.299 * r + 0.587 * g + 0.114 * b;
    final sat = mx == 0 ? 0.0 : (mx - mn) / mx;

    int nr, ng, nb;
    if (lum < 70) {
      // labels and outlines: dark slate, fading to black
      final t = 1 - lum / 70;
      nr = mix(14, 0, t);
      ng = mix(40, 0, t);
      nb = mix(46, 0, t);
    } else if (lum < 165 && sat < 0.28) {
      // street / place labels: OSM draws them grey-blue with a pale halo,
      // so keep them dark instead of letting them wash out into the land
      final t = ((lum - 70) / 95.0).clamp(0.0, 1.0);
      nr = mix(14, 96, t);
      ng = mix(40, 132, t);
      nb = mix(46, 138, t);
    } else if (lum > 235 && sat < 0.08) {
      // roads and bright fills
      nr = 255; ng = 253; nb = 246;
    } else if (b > r + 8 && b >= g) {
      // water: deeper blue gets deeper teal
      final shallow = ((lum - 170) / 70.0).clamp(0.0, 1.0);
      final t = (0.55 + 0.45 * shallow);
      nr = mix(1, 2, t);
      ng = mix(106, 170, t);
      nb = mix(128, 202, t);
    } else if (g > r + 6 && g > b + 6) {
      // parks and vegetation
      final t = (lum / 240.0).clamp(0.0, 1.0);
      nr = mix(168, 176, t);
      ng = mix(214, 214, t);
      nb = mix(182, 201, t);
    } else {
      // land, shaded by luminance
      final t = ((lum - 120) / 135.0).clamp(0.0, 1.0);
      nr = mix(176, 213, t);
      ng = mix(214, 234, t);
      nb = mix(201, 225, t);
    }
    out[i] = nr;
    out[i + 1] = ng;
    out[i + 2] = nb;
  }
  return out;
}

/// Loads a tile from disk when cached, otherwise from the network, writing the
/// downloaded bytes back to the disk cache.
class _CachedTileImage extends ImageProvider<_CachedTileImage> {
  final String url;
  final TileCoordinates coords;
  final Map<String, String> headers;
  final bool gtaStyle;

  const _CachedTileImage({
    required this.url,
    required this.coords,
    required this.headers,
    required this.gtaStyle,
  });

  String get _fileName => '${coords.z}-${coords.x}-${coords.y}.png';

  @override
  Future<_CachedTileImage> obtainKey(ImageConfiguration configuration) {
    return SynchronousFuture<_CachedTileImage>(this);
  }

  @override
  ImageStreamCompleter loadImage(
      _CachedTileImage key, ImageDecoderCallback decode) {
    return MultiFrameImageStreamCompleter(
      codec: _load(decode),
      scale: 1,
      debugLabel: _fileName,
    );
  }

  Future<ui.Codec> _load(ImageDecoderCallback decode) async {
    File? file;
    try {
      final dir = await CachedTileProvider.cacheDir(styled: gtaStyle);
      file = File('${dir.path}${Platform.pathSeparator}$_fileName');
      if (await file.exists()) {
        final bytes = await file.readAsBytes();
        if (bytes.isNotEmpty) {
          return decode(await ui.ImmutableBuffer.fromUint8List(bytes));
        }
      }
    } catch (_) {
      // Unreadable cache entry: fall through to the network.
    }

    // A styled tile may not be cached yet while the raw tile is: reuse it and
    // recolor instead of re-downloading.
    if (gtaStyle) {
      try {
        final rawDir = await CachedTileProvider.cacheDir();
        final raw = File('${rawDir.path}${Platform.pathSeparator}$_fileName');
        if (await raw.exists()) {
          final rawBytes = await raw.readAsBytes();
          if (rawBytes.isNotEmpty) {
            final styled = await recolorPng(rawBytes);
            try {
              await file?.writeAsBytes(styled, flush: false);
            } catch (_) {}
            return decode(await ui.ImmutableBuffer.fromUint8List(styled));
          }
        }
      } catch (_) {
        // Fall through to the network.
      }
    }

    final res = await http
        .get(
          Uri.parse(url),
          headers: {
            'User-Agent': CachedTileProvider.userAgent,
            ...headers,
          },
        )
        .timeout(const Duration(seconds: 12));
    if (res.statusCode != 200) {
      throw Exception('tile $url failed: ${res.statusCode}');
    }
    var bytes = res.bodyBytes;
    if (gtaStyle) {
      try {
        bytes = await recolorPng(bytes);
      } catch (_) {
        // Styling is cosmetic: show the plain tile if it fails.
      }
    }
    try {
      await file?.writeAsBytes(bytes, flush: false);
    } catch (_) {
      // Cache write failures must not break rendering.
    }
    return decode(await ui.ImmutableBuffer.fromUint8List(bytes));
  }

  /// Decodes the PNG, recolors it and re-encodes it as a PNG.
  static Future<Uint8List> recolorPng(Uint8List png) async {
    final codec = await ui.instantiateImageCodec(png);
    final frame = await codec.getNextFrame();
    final image = frame.image;
    final data = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
    final width = image.width, height = image.height;
    image.dispose();
    if (data == null) return png;

    final styled = gtaRecolor(data.buffer.asUint8List());

    final buffer = await ui.ImmutableBuffer.fromUint8List(styled);
    final descriptor = ui.ImageDescriptor.raw(buffer,
        width: width, height: height, pixelFormat: ui.PixelFormat.rgba8888);
    final outCodec = await descriptor.instantiateCodec();
    final outFrame = await outCodec.getNextFrame();
    final encoded = await outFrame.image.toByteData(format: ui.ImageByteFormat.png);
    outFrame.image.dispose();
    descriptor.dispose();
    return encoded?.buffer.asUint8List() ?? png;
  }

  @override
  bool operator ==(Object other) =>
      other is _CachedTileImage && other.url == url && other.gtaStyle == gtaStyle;

  @override
  int get hashCode => Object.hash(url, gtaStyle);
}
