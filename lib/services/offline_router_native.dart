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

  /// One road-map job at a time: the background sync and the Settings button
  /// share this router, and two concurrent downloads would corrupt the graph.
  Future<bool>? _busy;

  /// Runs [job] alone, reusing an in-flight run instead of starting a second.
  Future<bool> _exclusive(Future<bool> Function() job) {
    final running = _busy;
    if (running != null) return running;
    final started = job().whenComplete(() => _busy = null);
    _busy = started;
    return started;
  }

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

  /// Bytes of the downloaded extract(s) in [dir] (the .osm.pbf file), used to
  /// tell a fresh download from an unchanged one (HTTP 304 reuses the file).
  Future<int> _extractBytes(Directory dir) async {
    var total = 0;
    await for (final entity in dir.list()) {
      if (entity is File && entity.path.endsWith('.pbf')) {
        total += (await entity.length()).toInt();
      }
    }
    return total;
  }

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
  Future<bool> prepare({
    String region = 'central-america/belize',
    void Function(double fraction, String message)? onProgress,
    bool force = false,
  }) =>
      _exclusive(() => _prepare(
            region: region,
            onProgress: onProgress,
            force: force,
          ));

  Future<bool> _prepare({
    required String region,
    void Function(double fraction, String message)? onProgress,
    required bool force,
  }) async {
    final stored = await _graphStored();
    if (stored && !force) {
      onProgress?.call(1, 'Road map already on this phone');
      return false;
    }
    final dir = await _dir();
    final extractBefore = await _extractBytes(dir);
    final downloader = OsmDownloader(outputDirectory: dir);
    try {
      onProgress?.call(
          0,
          stored
              ? 'Checking for road map updates'
              : 'Downloading the road map for $region');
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
      final length = await File(pbf).exists() ? await File(pbf).length() : 0;
      // An unchanged remote (HTTP 304) leaves the same extract on disk: the
      // graph already built from it is still current, so skip the rebuild.
      if (stored && length > 0 && length == extractBefore) {
        onProgress?.call(1, 'Road map is up to date');
        return false;
      }
      onProgress?.call(0.9, 'Building the road graph');
      final storage = await _storage();
      await OsmConverter(profile: _profile).convert(
        inputFile: pbf,
        storage: storage,
        graphId: _graphId,
      );
      _reset();
      onProgress?.call(1, 'Offline routing is ready');
      return true;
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
