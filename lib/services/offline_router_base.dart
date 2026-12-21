import 'package:latlong2/latlong.dart';

/// On-device road routing, backed by an OpenStreetMap road graph compiled once
/// and stored on the phone. The implementation is selected at compile time:
/// native (Android, iOS, desktop) uses `geo_route_finder`; web has no file
/// system or road graph, so it reports the engine as unavailable.
abstract class OfflineRouter {
  /// Routes from [from] to [to], returning the road polyline, or an empty list
  /// when the road graph is not ready or no path exists.
  Future<List<LatLng>> route(LatLng from, LatLng to);

  /// Whether a compiled road graph is already stored on this device.
  Future<bool> isReady();

  /// Downloads the road graph for [region] once (or reuses the stored one),
  /// compiling it for fast routing. [onProgress] reports 0..1.
  ///
  /// With [force] an already stored graph is refreshed from the source; an
  /// unchanged remote (HTTP 304) keeps the local extract and skips the
  /// rebuild, so checking for updates stays cheap.
  ///
  /// Returns true when this call downloaded and built a new graph, false
  /// when the stored one was already current.
  Future<bool> prepare({
    String region,
    void Function(double fraction, String message)? onProgress,
    bool force = false,
  });

  /// Size on disk of the stored road graph, in bytes.
  Future<int> sizeBytes();
}
