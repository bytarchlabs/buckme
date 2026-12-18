import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:geolocator/geolocator.dart';
import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';

/// A named bundle of offline map tiles covering a geographic area.
///
/// Packs download the tiles they need into the shared tile cache (the same
/// cache the map uses) and record exactly which files they added. That way a
/// pack is genuinely usable offline later, and deleting one only frees the
/// tiles that no other pack still needs.
class OfflinePack {
  final String id;
  final String name;
  final double lat;
  final double lng;
  final int zoomMin;
  final int zoomMax;
  final double radiusKm;
  final List<String> tiles;
  final DateTime createdAt;

  const OfflinePack({
    required this.id,
    required this.name,
    required this.lat,
    required this.lng,
    required this.zoomMin,
    required this.zoomMax,
    required this.radiusKm,
    required this.tiles,
    required this.createdAt,
  });

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'lat': lat,
        'lng': lng,
        'zoomMin': zoomMin,
        'zoomMax': zoomMax,
        'radiusKm': radiusKm,
        'tiles': tiles,
        'createdAt': createdAt.toIso8601String(),
      };

  factory OfflinePack.fromJson(Map<String, dynamic> j) => OfflinePack(
        id: j['id']?.toString() ?? '',
        name: j['name']?.toString() ?? 'Offline pack',
        lat: (j['lat'] as num?)?.toDouble() ?? 0,
        lng: (j['lng'] as num?)?.toDouble() ?? 0,
        zoomMin: (j['zoomMin'] as num?)?.toInt() ?? 12,
        zoomMax: (j['zoomMax'] as num?)?.toInt() ?? 15,
        radiusKm: (j['radiusKm'] as num?)?.toDouble() ?? 3,
        tiles: (j['tiles'] as List<dynamic>? ?? const [])
            .map((e) => e.toString())
            .toList(),
        createdAt: DateTime.tryParse(j['createdAt']?.toString() ?? '') ?? DateTime.now(),
      );
}

/// Manages offline map packs stored in the app's documents directory.
class OfflinePackService {
  OfflinePackService._();
  static final OfflinePackService instance = OfflinePackService._();

  static const String metaDirName = 'offline_packs';

  static Future<Directory> _metaDir() async {
    final dir = await getApplicationDocumentsDirectory();
    final packs = Directory('${dir.path}${Platform.pathSeparator}$metaDirName');
    if (!await packs.exists()) await packs.create(recursive: true);
    return packs;
  }

  static Future<Directory> _tileDir() async {
    final base = await getApplicationCacheDirectory();
    final dir = Directory('${base.path}${Platform.pathSeparator}map_tiles');
    if (!await dir.exists()) await dir.create(recursive: true);
    return dir;
  }

  static String _tileName(int z, int x, int y) => '$z-$x-$y.png';

  /// Downloads the tile area into the shared cache and records the new files.
  static Future<OfflinePack> create({
    required String name,
    required LatLngCenter center,
    int zoomMin = 11,
    int zoomMax = 15,
    double radiusKm = 4,
  }) async {
    final dir = await _tileDir();
    final id = DateTime.now().microsecondsSinceEpoch.toString();
    final tiles = <String>[];
    final client = http.Client();
    try {
      for (var z = zoomMin; z <= zoomMax; z++) {
        for (final (x, y) in _tilesAround(center.lat, center.lng, z, radiusKm)) {
          final fileName = _tileName(z, x, y);
          final file = File('${dir.path}${Platform.pathSeparator}$fileName');
          if (await file.exists()) continue;
          final url = 'https://tile.openstreetmap.org/$z/$x/$y.png';
          try {
            final res = await client
                .get(Uri.parse(url), headers: {'User-Agent': 'com.bytarch.buckme_savings'})
                .timeout(const Duration(seconds: 10));
            if (res.statusCode == 200 && res.bodyBytes.isNotEmpty) {
              await file.writeAsBytes(res.bodyBytes, flush: false);
              tiles.add(fileName);
            }
          } catch (_) {
            // Keep going: partial packs still work offline.
          }
        }
      }
    } finally {
      client.close();
    }
    final pack = OfflinePack(
      id: id,
      name: name,
      lat: center.lat,
      lng: center.lng,
      zoomMin: zoomMin,
      zoomMax: zoomMax,
      radiusKm: radiusKm,
      tiles: tiles,
      createdAt: DateTime.now(),
    );
    await _save(pack);
    return pack;
  }

  static Future<void> _save(OfflinePack pack) async {
    final dir = await _metaDir();
    final file = File('${dir.path}${Platform.pathSeparator}${pack.id}.json');
    await file.writeAsString(jsonEncode(pack.toJson()));
  }

  static Future<List<OfflinePack>> list() async {
    final dir = await _metaDir();
    final packs = <OfflinePack>[];
    await for (final entity in dir.list()) {
      if (entity is! File || !entity.path.endsWith('.json')) continue;
      try {
        final raw = await entity.readAsString();
        packs.add(OfflinePack.fromJson(jsonDecode(raw) as Map<String, dynamic>));
      } catch (_) {
        // Corrupt entry: skip it.
      }
    }
    packs.sort((a, b) => b.createdAt.compareTo(a.createdAt));
    return packs;
  }

  /// Tile directory used by [pack] (shared with the map tile cache).
  static Future<Directory> tileDirFor(OfflinePack pack) => _tileDir();

  static Future<double> sizeOf(OfflinePack pack) async =>
      (await _sizeOfTiles(pack.tiles)).toDouble();

  static Future<int> _sizeOfTiles(List<String> tileNames) async {
    final dir = await _tileDir();
    var bytes = 0;
    for (final name in tileNames) {
      try {
        final f = File('${dir.path}${Platform.pathSeparator}$name');
        if (await f.exists()) bytes += (await f.stat()).size;
      } catch (_) {}
    }
    return bytes;
  }

  /// Deletes a pack and frees tiles no other pack references.
  static Future<void> delete(OfflinePack pack) async {
    final remaining = await list();
    final stillUsed = <String>{};
    for (final p in remaining.where((p) => p.id != pack.id)) {
      stillUsed.addAll(p.tiles);
    }
    final dir = await _tileDir();
    for (final name in pack.tiles) {
      if (stillUsed.contains(name)) continue;
      try {
        final f = File('${dir.path}${Platform.pathSeparator}$name');
        if (await f.exists()) await f.delete();
      } catch (_) {}
    }
    final dir2 = await _metaDir();
    try {
      final f = File('${dir2.path}${Platform.pathSeparator}${pack.id}.json');
      if (await f.exists()) await f.delete();
    } catch (_) {}
  }

  /// Removes every cached tile and every pack. Used by "Clear offline data".
  static Future<void> clearAll() async {
    final tiles = await _tileDir();
    await for (final entity in tiles.list()) {
      try {
        if (entity is File) await entity.delete();
      } catch (_) {}
    }
    final meta = await _metaDir();
    await for (final entity in meta.list()) {
      try {
        if (entity is File) await entity.delete();
      } catch (_) {}
    }
  }

  static Future<int> cachedTileCount() async {
    final dir = await _tileDir();
    var count = 0;
    await for (final entity in dir.list()) {
      if (entity is File) count++;
    }
    return count;
  }

  static Future<double> cachedSize() async {
    final dir = await _tileDir();
    var bytes = 0;
    await for (final entity in dir.list()) {
      try {
        if (entity is File) bytes += (await entity.stat()).size;
      } catch (_) {}
    }
    return bytes.toDouble();
  }

  /// Current GPS position, used as the default pack center. Returns null when
  /// location is unavailable so callers can fall back to a city default.
  static Future<Position?> determinePosition() async {
    try {
      if (!await Geolocator.isLocationServiceEnabled()) return null;
      final permission = await Geolocator.checkPermission();
      if (permission == LocationPermission.denied ||
          permission == LocationPermission.deniedForever) {
        if (permission == LocationPermission.denied) {
          await Geolocator.requestPermission();
        }
      }
      final pos = await Geolocator.getCurrentPosition(
        desiredAccuracy: LocationAccuracy.low,
      );
      return pos;
    } catch (_) {
      return null;
    }
  }
}

/// Simple lat/lng container passed into pack creation.
class LatLngCenter {
  final double lat;
  final double lng;
  const LatLngCenter(this.lat, this.lng);
}

/// Tiles covering a rectangle-ish area around [lat]/[lng] at [zoom],
/// roughly [radiusKm] across.
Iterable<(int, int)> _tilesAround(double lat, double lng, int zoom, double radiusKm) sync* {
  final dLat = radiusKm / 111.0;
  final cosLat = math.cos(lat * math.pi / 180).abs().clamp(0.1, 1.0);
  final dLng = radiusKm / (111.0 * cosLat);
  final topLeft = _tileOf(LatLngPoint(lat + dLat, lng - dLng), zoom);
  final bottomRight = _tileOf(LatLngPoint(lat - dLat, lng + dLng), zoom);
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

class LatLngPoint {
  final double latitude;
  final double longitude;
  const LatLngPoint(this.latitude, this.longitude);
}

(int, int) _tileOf(LatLngPoint p, int z) {
  final n = 1 << z;
  final x = ((p.longitude + 180) / 360 * n).floor();
  final latRad = p.latitude * math.pi / 180;
  final y = ((1 - math.log(math.tan(latRad) + 1 / math.cos(latRad)) / math.pi) / 2 * n).floor();
  return (x, y);
}
