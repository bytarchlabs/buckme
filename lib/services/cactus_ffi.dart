// Cactus native FFI binding for Android arm64-v8a.
//
// Mirrors the official `cactus.h` from the Cactus Compute 4.0.0 release
// (android-arm64 target). Hand-written and verified against that header.
//
// ABI facts (from cactus.h 4.0.0):
//  * cactus_load / cactus_init / cactus_complete / cactus_transcribe /
//    cactus_describe / cactus_embed / cactus_stream_transcribe_process return
//    `int`: 0 on success, non-zero on failure.
//  * Outputs are CALLER-OWNED char[] buffers (out + out_capacity). The engine
//    writes into your buffer and returns 0; it does NOT return a heap pointer
//    you must free. There is no per-result dealloc API.
//  * cactus_last_error() returns a static engine-owned string — do not free.
//  * cactus_set_audio / cactus_reset are void.
//  * No model handle: models are global state, loaded via cactus_load and
//    reset via cactus_reset. Load the model you need before each call.
//
// The shared library `libnative-cactus.so` is built (see
// android/app/src/main/cpp/CMakeLists.txt) by statically linking the official
// libcactus.a. Weights (*.cact) are NEVER bundled — downloaded at runtime.

import 'dart:ffi';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:ffi/ffi.dart';

/// Success sentinel for native calls.
const int cactusOk = 0;

// ---- Native function types (exactly matching cactus.h) ----

typedef _LoadNative = Int32 Function(Pointer<Uint8>, Uint64);
typedef _LoadDart = int Function(Pointer<Uint8>, int);

typedef _InitNative = Int32 Function(Pointer<Utf8>, Pointer<Utf8>, Pointer<Utf8>);
typedef _InitDart = int Function(Pointer<Utf8>, Pointer<Utf8>, Pointer<Utf8>);

typedef _CompleteNative = Int32 Function(
    Pointer<Utf8>, Pointer<Float>, Int32, Int32, Pointer<Utf8>, Int32);
typedef _CompleteDart = int Function(
    Pointer<Utf8>, Pointer<Float>, int, int, Pointer<Utf8>, int);

typedef _TranscribeNative = Int32 Function(
    Pointer<Float>, Int32, Pointer<Utf8>, Pointer<Utf8>, Int32, Pointer<Utf8>, Int32);
typedef _TranscribeDart = int Function(
    Pointer<Float>, int, Pointer<Utf8>, Pointer<Utf8>, int, Pointer<Utf8>, int);

typedef _DescribeNative = Int32 Function(
    Pointer<Uint8>, Int32, Int32, Pointer<Utf8>, Pointer<Utf8>, Pointer<Utf8>,
    Pointer<Utf8>, Int32);
typedef _DescribeDart = int Function(
    Pointer<Uint8>, int, int, Pointer<Utf8>, Pointer<Utf8>, Pointer<Utf8>,
    Pointer<Utf8>, int);

typedef _ResetNative = Void Function();
typedef _ResetDart = void Function();

typedef _LastErrorNative = Pointer<Utf8> Function();
typedef _LastErrorDart = Pointer<Utf8> Function();

final class CactusLib {
  CactusLib._();

  static DynamicLibrary? _lib;
  static String? _libError;

  // Kept alive for the lifetime of a loaded model: cactus_load may retain a
  // pointer to the weights buffer, so freeing it right after load risks a
  // use-after-free. Released in unload().
  static Pointer<Uint8>? _weightsBuf;

  /// Lazily opens `libnative-cactus.so` from the app's native library dir.
  /// Returns null (rather than throwing) when the ABI/arch is unsupported or
  /// the library failed to load — callers degrade gracefully.
  static DynamicLibrary? get lib {
    if (_lib != null) return _lib;
    try {
      _lib = DynamicLibrary.open('libnative-cactus.so');
    } catch (e) {
      _libError = e.toString();
      _lib = null;
    }
    return _lib;
  }

  /// Human-readable reason the native library failed to open (if any).
  static String? get libLoadError => _lib != null ? null : _libError;

  static void _log(String msg) {
    // Low-volume diagnostics; appears in `adb logcat` under the flutter tag.
    // ignore: avoid_print
    print('[Cactus] $msg');
  }

  // ---- Lookups ----

  static _LoadDart? _loadFn(DynamicLibrary d) {
    try {
      return d.lookupFunction<_LoadNative, _LoadDart>('cactus_load');
    } catch (_) {
      return null;
    }
  }

  static _InitDart? _initFn(DynamicLibrary d) {
    try {
      return d.lookupFunction<_InitNative, _InitDart>('cactus_init');
    } catch (_) {
      return null;
    }
  }

  static _CompleteDart? _completeFn(DynamicLibrary d) {
    try {
      return d.lookupFunction<_CompleteNative, _CompleteDart>('cactus_complete');
    } catch (_) {
      return null;
    }
  }

  static _TranscribeDart? _transcribeFn(DynamicLibrary d) {
    try {
      return d.lookupFunction<_TranscribeNative, _TranscribeDart>(
          'cactus_transcribe');
    } catch (_) {
      return null;
    }
  }

  static _DescribeDart? _describeFn(DynamicLibrary d) {
    try {
      return d.lookupFunction<_DescribeNative, _DescribeDart>('cactus_describe');
    } catch (_) {
      return null;
    }
  }

  static _ResetDart? _resetFn(DynamicLibrary d) {
    try {
      return d.lookupFunction<_ResetNative, _ResetDart>('cactus_reset');
    } catch (_) {
      return null;
    }
  }

  static _LastErrorDart? _lastErrorFn(DynamicLibrary d) {
    try {
      return d.lookupFunction<_LastErrorNative, _LastErrorDart>(
          'cactus_last_error');
    } catch (_) {
      return null;
    }
  }

  // ---- Public helpers ----

  static String lastError() {
    final d = lib;
    if (d == null) return 'cactus native library not loaded';
    try {
      final p = _lastErrorFn(d)?.call();
      if (p == null) return 'unknown error';
      final s = p.toDartString();
      return s.isEmpty ? 'unknown error' : s;
    } catch (_) {
      return 'unknown error';
    }
  }

  static void _reset() {
    final d = lib;
    if (d == null) return;
    try {
      _resetFn(d)?.call();
    } catch (_) {
      // best-effort
    }
  }

  /// Public wrapper so other services can reset global engine state
  /// (e.g. after unloading a model) without reaching private members.
  static void reset() => _reset();

  /// Resets engine state and releases the weights buffer held since load.
  static void unload() {
    _reset();
    final b = _weightsBuf;
    _weightsBuf = null;
    if (b != null) {
      try {
        calloc.free(b);
      } catch (_) {}
    }
  }

  /// Loads model weights from raw `.cact` bytes (read from disk by the caller).
  /// Returns true on success (rc >= 0). The weights buffer is retained until
  /// unload().
  static bool loadModel(Uint8List cactBytes) {
    final d = lib;
    if (d == null) return false;
    final fn = _loadFn(d);
    if (fn == null) return false;
    final prev = _weightsBuf;
    if (prev != null) {
      _weightsBuf = null;
      try {
        calloc.free(prev);
      } catch (_) {}
    }
    final ptr = calloc<Uint8>(cactBytes.length);
    ptr.asTypedList(cactBytes.length).setAll(0, cactBytes);
    final rc = fn(ptr, cactBytes.length);
    if (rc < 0) {
      _log('cactus_load failed: rc=$rc ${lastError()}');
    }
    final ok = rc >= 0;
    if (ok) {
      _weightsBuf = ptr;
    } else {
      calloc.free(ptr);
    }
    return ok;
  }

  /// Configures engine system prompt + JSON tool schema + optional tool index.
  /// Success is rc >= 0. Optional strings are passed as NULL when empty —
  /// the engine treats an empty string as a path/JSON and fails on `""`.
  static bool init({
    String systemPrompt = '',
    String toolsJson = '',
    String toolIndexPath = '',
  }) {
    final d = lib;
    if (d == null) {
      _log('init: native library not loaded: ${_libError ?? "unknown"}');
      return false;
    }
    final fn = _initFn(d);
    if (fn == null) return false;
    Pointer<Utf8> sp;
    Pointer<Utf8> tj;
    Pointer<Utf8> tp;
    try {
      sp = systemPrompt.isEmpty ? nullptr : systemPrompt.toNativeUtf8();
      tj = toolsJson.isEmpty ? nullptr : toolsJson.toNativeUtf8();
      tp = toolIndexPath.isEmpty ? nullptr : toolIndexPath.toNativeUtf8();
    } catch (_) {
      return false;
    }
    try {
      final rc = fn(sp, tj, tp);
      if (rc < 0) {
        _log('cactus_init failed: rc=$rc ${lastError()}');
        return false;
      }
      return true;
    } finally {
      if (sp != nullptr) calloc.free(sp);
      if (tj != nullptr) calloc.free(tj);
      if (tp != nullptr) calloc.free(tp);
    }
  }

  /// Runs a text completion with optional raw 16 kHz mono Float32 PCM.
  /// Returns the raw JSON envelope written by the engine (e.g. Needle tool
  /// calls, Whistle transcript), or null on failure (rc < 0). Buffer sized to
  /// the Python client's Whistle output estimate so long transcripts survive.
  static String? complete({
    required String input,
    Float32List? pcm,
    int maxNewTokens = 256,
  }) {
    final d = lib;
    if (d == null) return null;
    final fn = _completeFn(d);
    if (fn == null) return null;
    final inPtr = input.toNativeUtf8();
    // NULL for pcm when there's no audio: the engine rejects a non-null
    // pointer with samples=0 as "both text and audio".
    final pcmPtr = pcm == null ? nullptr : calloc<Float>(pcm.length);
    const capacity = 1 << 20; // 1 MiB: long transcripts + JSON overhead
    final out = calloc<Uint8>(capacity);
    try {
      if (pcm != null) pcmPtr.asTypedList(pcm.length).setAll(0, pcm);
      final rc = fn(inPtr, pcmPtr, pcm?.length ?? 0, maxNewTokens,
          out.cast<Utf8>(), capacity);
      if (rc < 0) {
        _log('cactus_complete failed: rc=$rc ${lastError()}');
        return null;
      }
      return _readCString(out, capacity);
    } finally {
      calloc.free(inPtr);
      if (pcm != null) calloc.free(pcmPtr);
      calloc.free(out);
    }
  }

  /// Transcribes raw 16 kHz mono Float32 PCM samples.
  /// Returns the raw JSON envelope {"text", "language", ...} or null on failure.
  static String? transcribe({
    required Float32List pcm,
    String language = 'en',
    String keywords = '',
    bool wordTimestamps = false,
  }) {
    final d = lib;
    if (d == null) return null;
    final fn = _transcribeFn(d);
    if (fn == null) return null;
    final pcmPtr = calloc<Float>(pcm.length);
    pcmPtr.asTypedList(pcm.length).setAll(0, pcm);
    final langPtr = language.toNativeUtf8();
    final kwPtr = keywords.toNativeUtf8();
    // Python reserves count/16000 * 4096 bytes for output; keep that floor.
    final capacity = (pcm.length ~/ 16000 * 4096).clamp(1 << 16, 1 << 22);
    final out = calloc<Uint8>(capacity);
    try {
      final rc = fn(
        pcmPtr,
        pcm.length,
        langPtr,
        kwPtr,
        wordTimestamps ? 1 : 0,
        out.cast<Utf8>(),
        capacity,
      );
      if (rc < 0) return null;
      return _readCString(out, capacity);
    } finally {
      calloc.free(pcmPtr);
      calloc.free(langPtr);
      calloc.free(kwPtr);
      calloc.free(out);
    }
  }

  /// Runs Mirage-style vision/describe over RGB pixels.
  /// Returns the raw JSON envelope {"text": [...], "objects": [...]} or null.
  static String? describe(
    Uint8List rgb,
    int width,
    int height, {
    String options = '',
    String language = '',
    String keywords = '',
  }) {
    final d = lib;
    if (d == null) return null;
    final fn = _describeFn(d);
    if (fn == null) return null;
    final rgbPtr = calloc<Uint8>(rgb.length);
    rgbPtr.asTypedList(rgb.length).setAll(0, rgb);
    final optPtr = options.toNativeUtf8();
    final langPtr = language.toNativeUtf8();
    final kwPtr = keywords.toNativeUtf8();
    const capacity = 1 << 20;
    final out = calloc<Uint8>(capacity);
    try {
      final rc = fn(
        rgbPtr,
        width,
        height,
        optPtr,
        langPtr,
        kwPtr,
        out.cast<Utf8>(),
        capacity,
      );
      if (rc < 0) {
        _log('cactus_describe failed: rc=$rc ${lastError()}');
        return null;
      }
      return _readCString(out, capacity);
    } finally {
      calloc.free(rgbPtr);
      calloc.free(optPtr);
      calloc.free(langPtr);
      calloc.free(kwPtr);
      calloc.free(out);
    }
  }

  /// Reads a NUL-terminated string from a native buffer up to `capacity`.
  static String? _readCString(Pointer<Uint8> buf, int capacity) {
    var len = 0;
    while (len < capacity && buf[len] != 0) len++;
    if (len == 0) return null;
    return String.fromCharCodes(buf.asTypedList(len));
  }
}

/// Runs text inference fully on a background isolate so the UI never blocks.
/// The native .so is loaded inside the isolate and released when it exits.
/// Returns the raw JSON envelope, or null on failure.
Future<String?> runTextInference({
  required Uint8List cactBytes,
  required String input,
  int maxNewTokens = 256,
  String systemPrompt = '',
  String toolsJson = '',
}) async {
  return await Isolate.run(() {
    final ok = CactusLib.loadModel(cactBytes);
    if (!ok) return null;
    CactusLib.init(systemPrompt: systemPrompt, toolsJson: toolsJson);
    try {
      return CactusLib.complete(input: input, maxNewTokens: maxNewTokens);
    } finally {
      CactusLib.unload();
    }
  });
}
