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
/// (teal water, mint land) as it loads. The recolored tile is what gets cached,
/// so the work happens once per tile. Only the label-free base layer is styled;
/// labels are drawn by [GtaLabelLayer] and never touched.
class CachedTileProvider extends TileProvider {
  CachedTileProvider({super.headers, this.gtaStyle = false, this.cacheSubdir});

  final bool gtaStyle;

  /// Sub-folder for this layer's tiles under the map cache, so different
  /// layers (styled base, labels) never overwrite each other.
  final String? cacheSubdir;

  static const String userAgent = 'com.bytarch.buckme_savings';

  /// Esri Light Gray base (no labels) and reference (labels only) tiles.
  /// Free, no API key, attribution required.
  static const String gtaBaseUrl =
      'https://server.arcgisonline.com/ArcGIS/rest/services/Canvas/World_Light_Gray_Base/MapServer/tile/{z}/{y}/{x}';
  static const String gtaLabelUrl =
      'https://server.arcgisonline.com/ArcGIS/rest/services/Canvas/World_Light_Gray_Reference/MapServer/tile/{z}/{y}/{x}';

  static Directory? _cacheDir;
  static bool _prefetched = false;

  /// Where downloaded tiles are stored. Initialised lazily so the provider can
  /// be constructed synchronously inside a widget build.
  static Future<Directory> cacheDir({bool styled = false, String? subdir}) async {
    final root = await _rootDir();
    var dir = root;
    if (styled) {
      dir = Directory('${root.path}${Platform.pathSeparator}gta-v3');
    } else if (subdir != null) {
      dir = Directory('${root.path}${Platform.pathSeparator}$subdir');
    }
    if (!await dir.exists()) await dir.create(recursive: true);
    return dir;
  }

  static Future<Directory> _rootDir() async {
    final existing = _cacheDir;
    if (existing != null) return existing;
    final base = await getApplicationCacheDirectory();
    final dir = Directory('${base.path}${Platform.pathSeparator}map_tiles');
    if (!await dir.exists()) await dir.create(recursive: true);
    _cacheDir = dir;
    return dir;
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
          final url = gtaBaseUrl
              .replaceAll('{z}', '$zoom')
              .replaceAll('{x}', '${tile.$1}')
              .replaceAll('{y}', '${tile.$2}');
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
      cacheSubdir: cacheSubdir,
    );
  }
}

/// Recolors one RGBA base tile into the GTA 6 map palette.
///
/// Only the label-free Esri base layer passes through here, so the mapping is
/// simple: the slightly blue mid-grey water becomes saturated teal, everything
/// lighter becomes pale mint land. Labels are a separate layer and are never
/// altered, which keeps all text crisp.
Uint8List gtaRecolor(Uint8List rgba) {
  final out = Uint8List.fromList(rgba);
  int mix(int a, int b, double t) => (a + (b - a) * t).round().clamp(0, 255);
  for (var i = 0; i < out.length; i += 4) {
    final r = rgba[i], g = rgba[i + 1], b = rgba[i + 2];
    final lum = (r + g + b) / 3;

    int nr, ng, nb;
    if (b > r && lum < 228) {
      // water: #D0CFD4-ish -> teal, darker where the source is darker
      final t = ((lum - 195) / 40.0).clamp(0.0, 1.0);
      nr = mix(1, 2, 0.7 + 0.3 * t);
      ng = mix(128, 170, 0.7 + 0.3 * t);
      nb = mix(152, 202, 0.7 + 0.3 * t);
    } else {
      // land: near-white -> pale mint, keeping road lines lighter than fill
      final t = ((lum - 228) / 30.0).clamp(0.0, 1.0);
      nr = mix(186, 213, t);
      ng = mix(216, 234, t);
      nb = mix(208, 225, t);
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
  final String? cacheSubdir;

  const _CachedTileImage({
    required this.url,
    required this.coords,
    required this.headers,
    required this.gtaStyle,
    this.cacheSubdir,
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
      final dir = await CachedTileProvider.cacheDir(styled: gtaStyle, subdir: cacheSubdir);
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
      other is _CachedTileImage &&
      other.url == url &&
      other.gtaStyle == gtaStyle &&
      other.cacheSubdir == cacheSubdir;

  @override
  int get hashCode => Object.hash(url, gtaStyle, cacheSubdir);
}
