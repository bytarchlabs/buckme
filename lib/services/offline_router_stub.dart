import 'package:latlong2/latlong.dart';

import 'offline_router_base.dart';

/// Web build: there is no file system or native road graph, so offline
/// routing is unavailable and the app keeps using the online route service.
OfflineRouter createPlatformOfflineRouter() => _WebOfflineRouter();

class _WebOfflineRouter implements OfflineRouter {
  @override
  Future<List<LatLng>> route(LatLng from, LatLng to) async => [];

  @override
  Future<bool> isReady() async => false;

  @override
  Future<bool> prepare({
    String region = '',
    void Function(double fraction, String message)? onProgress,
    bool force = false,
  }) async {
    onProgress?.call(0, 'Offline routing is not available on web');
    return false;
  }

  @override
  Future<int> sizeBytes() async => 0;
}
