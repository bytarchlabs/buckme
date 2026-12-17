import 'dart:async';

import 'package:geolocator/geolocator.dart';

/// One shared, cached GPS feed for the whole app.
///
/// Screens come and go, but the last known position and the platform position
/// stream live here, so reopening a map shows a position immediately instead
/// of waiting for a fresh GPS fix.
class LiveLocationService {
  LiveLocationService._();
  static final LiveLocationService instance = LiveLocationService._();

  final StreamController<Position> _controller = StreamController<Position>.broadcast();
  Stream<Position> get stream => _controller.stream;

  Position? _position;
  Position? get current => _position;

  String? _error;
  String? get error => _error;

  bool _started = false;
  bool _starting = false;
  StreamSubscription<Position>? _subscription;

  /// Starts tracking if needed and returns the best position available right
  /// now (cached value first, then last-known / current fix).
  Future<Position?> start() async {
    if (_position != null) return _position;
    if (_starting) {
      // Wait briefly for the in-flight start to publish something.
      for (var i = 0; i < 10 && _position == null; i++) {
        await Future.delayed(const Duration(milliseconds: 50));
      }
      return _position;
    }
    _starting = true;
    try {
      if (!await Geolocator.isLocationServiceEnabled()) {
        _error = 'Location services are disabled';
        return null;
      }
      var permission = await Geolocator.checkPermission();
      if (permission == LocationPermission.denied) {
        permission = await Geolocator.requestPermission();
      }
      if (permission == LocationPermission.denied ||
          permission == LocationPermission.deniedForever) {
        _error = 'Location permission not granted';
        return null;
      }

      // Cache-first: last known fix is instant even when GPS is still warming up.
      final last = await Geolocator.getLastKnownPosition();
      if (last != null) _publish(last);

      final pos = await Geolocator.getCurrentPosition(
        desiredAccuracy: LocationAccuracy.high,
        timeLimit: const Duration(seconds: 4),
      );
      _publish(pos);

      await _subscription?.cancel();
      _subscription = Geolocator.getPositionStream(
        locationSettings: const LocationSettings(
          accuracy: LocationAccuracy.high,
          distanceFilter: 1,
        ),
      ).listen(_publish, onError: (_) => _error = 'Live location unavailable');

      _started = true;
      _error = null;
      return _position;
    } catch (_) {
      _error = 'Live location unavailable';
      return _position;
    } finally {
      _starting = false;
    }
  }

  void _publish(Position position) {
    _position = position;
    _error = null;
    if (!_controller.isClosed) _controller.add(position);
  }

  /// Force a fresh fix (used by the recenter/refresh buttons).
  Future<Position?> refresh() async {
    if (!_started) return start();
    try {
      final pos = await Geolocator.getCurrentPosition(
        desiredAccuracy: LocationAccuracy.high,
        timeLimit: const Duration(seconds: 4),
      );
      _publish(pos);
    } catch (_) {
      _error = 'Live location unavailable';
    }
    return _position;
  }
}
