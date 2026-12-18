// Optional on-device voice transcription (Whistle).
//
// Records 16 kHz mono WAV to a temp file with the `record` package, then
// transcribes it fully offline with the Cactus Whistle model. Nothing is sent
// to a server. Users who haven't downloaded Whistle get a clear prompt.

import 'dart:io';

import 'package:path_provider/path_provider.dart';
import 'package:record/record.dart';

import 'model_manager.dart';

class VoiceUnavailableException implements Exception {
  VoiceUnavailableException(this.reason);
  final String reason;
  @override
  String toString() => reason;
}

class VoiceService {
  VoiceService._();
  static final VoiceService instance = VoiceService._();

  final AudioRecorder _recorder = AudioRecorder();
  String? _currentPath;

  bool get isRecording => _currentPath != null;

  /// Starts recording to a temp WAV file. Returns false if mic permission was
  /// denied or recording could not start.
  Future<bool> start() async {
    if (_currentPath != null) return true;
    try {
      if (!await _recorder.hasPermission()) return false;
      final dir = await getTemporaryDirectory();
      final path =
          '${dir.path}${Platform.pathSeparator}whistle_${DateTime.now().millisecondsSinceEpoch}.wav';
      await _recorder.start(
        const RecordConfig(
          encoder: AudioEncoder.wav,
          sampleRate: 16000,
          numChannels: 1,
        ),
        path: path,
      );
      _currentPath = path;
      return true;
    } catch (_) {
      _currentPath = null;
      return false;
    }
  }

  /// Stops recording and transcribes offline with Whistle. Returns null if
  /// nothing was recorded; throws VoiceUnavailableException on failure.
  Future<String?> stopAndTranscribe({String language = 'en'}) async {
    final path = _currentPath;
    _currentPath = null;
    if (path == null) return null;
    String? wavPath;
    try {
      wavPath = await _recorder.stop();
    } catch (_) {
      wavPath = path;
    }
    final target = wavPath ?? path;
    final file = File(target);
    if (!await file.exists() || await file.length() < 1000) {
      await _safeDelete(file);
      return null;
    }
    try {
      final mgr = ModelManager.instance;
      if (await mgr.stateOf(CactusModel.whistle) != ModelState.ready) {
        throw VoiceUnavailableException(
            'Download the Whistle model in Settings → On-device models to use voice.');
      }
      final text = await mgr.transcribeAudio(target, language: language);
      return (text == null || text.trim().isEmpty) ? null : text.trim();
    } catch (e) {
      if (e is VoiceUnavailableException) rethrow;
      throw VoiceUnavailableException('Transcription failed: $e');
    } finally {
      await _safeDelete(File(target));
    }
  }

  Future<void> cancel() async {
    _currentPath = null;
    try {
      await _recorder.cancel();
    } catch (_) {}
  }

  Future<void> _safeDelete(File f) async {
    try {
      if (await f.exists()) await f.delete();
    } catch (_) {}
  }

  Future<void> dispose() async {
    try {
      await _recorder.dispose();
    } catch (_) {}
  }
}
