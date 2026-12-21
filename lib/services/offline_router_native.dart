import 'dart:io' show Directory, File;

import 'package:geo_route_finder/geo_route_finder.dart';
import 'package:latlong2/latlong.dart';
import 'package:path_provider/path_provider.dart';

import 'offline_router_base.dart';

/// Native offline router: an OpenStreetMap extract is downloaded once,
/// compiled into a compact routing graph and stored on the device. After
/// that, routes are computed fully on the phone with no network.
OfflineRouter createPlatformOfflineRouter() => _NativeOfflineRouter();

class _NativeOfflineRouter implements OfflineRouter {
  _NativeOfflineRouter();

  static const String _graphId = 'buckme_roads';

  static const VehicleProfile _profile = VehicleProfile.car;

  AStarRouter? _router;
  Future<void>? _loading;

  Future<Directory> _dir() async {
    final base = await getApplicationSupportDirectory();
    final dir = Directory('${base.path}/routing');
    if (!await dir.exists()) await dir.create(recursive: true);
    return dir;
  }

  Future<LocalFileStorage> _storage() async =>
      LocalFileStorage(directory: (await _dir()).path);

  Future<bool> _graphStored() async =>
      (await _storage()).exists(_graphId);

  void _reset() {
    _router = null;
    _loading = null;
  }

  @override
  Future<bool> isReady() async {
    try {
      return await _graphStored();
    } catch (_) {
      return false;
    }
  }

  @override
  Future<void> prepare({
    String region = 'central-america/belize',
    void Function(double fraction, String message)? onProgress,
  }) async {
    if (await _graphStored()) {
      onProgress?.call(1, 'Road map already on this phone');
      return;
    }
    final dir = await _dir();
    final downloader = OsmDownloader(outputDirectory: dir);
    try {
      onProgress?.call(0, 'Downloading the road map for $region');
      final pbf = await downloader.downloadRegion(
        region: region,
        onProgress: (received, total, url) {
          final fraction =
              total == null || total == 0 ? null : received / total;
          onProgress?.call(
            fraction == null ? 0.5 : fraction * 0.85,
            fraction == null
                ? 'Downloading the road map'
                : 'Downloading the road map ${(fraction * 100).round()}%',
          );
        },
      );
      onProgress?.call(0.9, 'Building the road graph (one time)');
      final storage = await _storage();
      await OsmConverter(profile: _profile).convert(
        inputFile: pbf,
        storage: storage,
        graphId: _graphId,
      );
      _reset();
      onProgress?.call(1, 'Offline routing is ready');
    } finally {
      downloader.close();
    }
  }

  @override
  Future<int> sizeBytes() async {
    try {
      final dir = await _dir();
      var total = 0;
      await for (final entity in dir.list()) {
        if (entity is File) total += (await entity.length()).toInt();
      }
      return total;
    } catch (_) {
      return 0;
    }
  }

  Future<AStarRouter?> _load() async {
    if (_router != null) return _router;
    _loading ??= () async {
      if (!await _graphStored()) return;
      final router = AStarRouter(
        storage: await _storage(),
        graphId: _graphId,
        profile: _profile,
      );
      await router.ensureLoaded();
      _router = router;
    }();
    try {
      await _loading;
    } catch (_) {
      // A broken or partial graph must not break routing: the caller falls
      // back to the online service or the bundled cache.
      _reset();
    }
    return _router;
  }

  @override
  Future<List<LatLng>> route(LatLng from, LatLng to) async {
    final router = await _load();
    if (router == null) return [];
    try {
      final result = await router.findRoute(
        GeoCoordinate(lat: from.latitude, lon: from.longitude),
        GeoCoordinate(lat: to.latitude, lon: to.longitude),
      );
      if (!result.found || result.geometry.length < 2) return [];
      return result.geometry
          .map((c) => LatLng(c.lat, c.lon))
          .toList(growable: false);
    } catch (_) {
      return [];
    }
  }
}
