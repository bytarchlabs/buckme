// Records breadcrumb trails from the live GPS feed.
//
// One trail records at a time. Points are appended from LiveLocationService,
// saved periodically so a crash loses at most a few seconds, and finished
// trails can be exported as GPX.

import 'dart:async';
import 'dart:io';

import 'package:geolocator/geolocator.dart';
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';
import 'package:uuid/uuid.dart';

import 'package:buckme_savings/data/app_data.dart';
import 'package:buckme_savings/models/trail.dart';
import 'package:buckme_savings/services/live_location_service.dart';

class TrailService {
  TrailService._();
  static final TrailService instance = TrailService._();

  /// Breadcrumbs closer than this to the previous one are skipped (GPS jitter
  /// while standing still).
  static const double _minMeters = 8;

  /// Save the in-progress trail at most every this often.
  static const Duration _saveEvery = Duration(seconds: 15);

  Trail? _recording;
  DateTime _lastSave = DateTime.fromMillisecondsSinceEpoch(0);

  /// The trail currently being recorded, if any.
  Trail? get recording => _recording;
  bool get isRecording => _recording != null;

  List<Trail> get saved => AppData.instance.trails;

  /// Starts a new trail and begins collecting points.
  Future<Trail> start({String? name}) async {
    if (_recording != null) return _recording!;
    final now = DateTime.now();
    final trail = Trail(
      id: const Uuid().v4(),
      name: name?.trim().isNotEmpty == true
          ? name!.trim()
          : 'Trail ${now.day}/${now.month} ${now.hour}:${now.minute.toString().padLeft(2, '0')}',
      startedAt: now.millisecondsSinceEpoch,
      points: const [],
    );
    _recording = trail;
    // Seed with the current fix so the trail starts where you are.
    final pos = LiveLocationService.instance.current;
    if (pos != null) _append(pos);
    return trail;
  }

  /// Adds one GPS fix to the recording trail, if it moved enough.
  void addPosition(Position p) {
    if (_recording == null) return;
    _append(p);
  }

  void _append(Position p) {
    final trail = _recording;
    if (trail == null) return;
    final last = trail.points.isEmpty ? null : trail.points.last;
    if (last != null &&
        Geolocator.distanceBetween(
                last.lat, last.lng, p.latitude, p.longitude) <
            _minMeters) {
      return;
    }
    final updated = trail.copyWith(points: [
      ...trail.points,
      Breadcrumb(
        lat: p.latitude,
        lng: p.longitude,
        at: p.timestamp.millisecondsSinceEpoch,
        speed: p.speedAccuracy > 0 ? p.speed : null,
        altitude: p.altitude,
      ),
    ]);
    _recording = updated;
    final now = DateTime.now();
    if (now.difference(_lastSave) > _saveEvery) {
      _lastSave = now;
      unawaited(_persist(updated));
    }
  }

  /// Stops recording, saves the trail and returns it.
  Future<Trail?> stop() async {
    final trail = _recording;
    if (trail == null) return null;
    final finished = trail.copyWith(endedAt: DateTime.now().millisecondsSinceEpoch);
    _recording = null;
    _lastSave = DateTime.fromMillisecondsSinceEpoch(0);
    await _persist(finished);
    return finished;
  }

  Future<void> _persist(Trail trail) async {
    final list = List<Trail>.from(AppData.instance.trails)
      ..removeWhere((t) => t.id == trail.id)
      ..insert(0, trail);
    await AppData.instance.setTrails(list);
  }

  Future<void> delete(String id) async {
    final list = List<Trail>.from(AppData.instance.trails)
      ..removeWhere((t) => t.id == id);
    await AppData.instance.setTrails(list);
  }

  /// Writes the trail as GPX and opens the system share sheet.
  Future<void> exportGpx(Trail trail) async {
    final dir = await getApplicationDocumentsDirectory();
    final safeName = trail.name.replaceAll(RegExp(r'[^\w -]'), '').trim();
    final file = File(
        '${dir.path}/${safeName.isEmpty ? 'trail' : safeName}_${trail.id.substring(0, 8)}.gpx');
    await file.writeAsString(trail.toGpx());
    await Share.shareXFiles(
      [XFile(file.path)],
      subject: 'BuckMe trail: ${trail.name}',
      text: 'GPS trail exported from BuckMe.',
    );
  }
}
