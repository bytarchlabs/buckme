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

/// Success sentinel for native calls.
const int cactusOk = 0;

final class CactusLib {
  CactusLib._();

  static DynamicLibrary? _lib;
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
    } catch (_) {
      _lib = null;
    }
    return _lib;
  }

  // ---- Signatures, exactly matching cactus.h ----

  static int Function(Pointer<Uint8>, Uint64) _loadFn(DynamicLibrary lib) =>
      lib.lookup<Int32 Function(Pointer<Uint8>, Uint64)>('cactus_load');

  static int Function(
      Pointer<Utf8>, Pointer<Utf8>, Pointer<Utf8>) _initFn(DynamicLibrary lib) =>
      lib.lookup<Int32 Function(Pointer<Utf8>, Pointer<Utf8>, Pointer<Utf8>)>(
          'cactus_init');

  /// (const char* input, const float* pcm, int samples, int max_new_tokens,
  ///  char* out, int out_capacity)
  static int Function(
      Pointer<Utf8>,
      Pointer<Float>,
      Int32,
      Int32,
      Pointer<Utf8>,
      Int32) _completeFn(DynamicLibrary lib) => lib
      .lookup<Int32 Function(Pointer<Utf8>, Pointer<Float>, Int32, Int32,
          Pointer<Utf8>, Int32)>('cactus_complete');

  /// (const float* pcm, int samples, const char* language, const char*
  ///  keywords, int word_timestamps, char* out, int out_capacity)
  static int Function(
      Pointer<Float>,
      Int32,
      Pointer<Utf8>,
      Pointer<Utf8>,
      Int32,
      Pointer<Utf8>,
      Int32) _transcribeFn(DynamicLibrary lib) => lib
      .lookup<Int32 Function(Pointer<Float>, Int32, Pointer<Utf8>, Pointer<Utf8>,
          Int32, Pointer<Utf8>, Int32)>('cactus_transcribe');

  static Void Function() _resetFn(DynamicLibrary lib) =>
      lib.lookup<Void Function()>('cactus_reset');

  static Pointer<Utf8> Function() _lastErrorFn(DynamicLibrary lib) =>
      lib.lookup<Pointer<Utf8> Function()>('cactus_last_error');

  /// (const unsigned char* rgb, int width, int height, const char* options,
  ///  const char* language, const char* keywords, char* out, int out_capacity)
  static int Function(
      Pointer<Uint8>,
      Int32,
      Int32,
      Pointer<Utf8>,
      Pointer<Utf8>,
      Pointer<Utf8>,
      Pointer<Utf8>,
      Int32) _describeFn(DynamicLibrary lib) => lib
      .lookup<Int32 Function(Pointer<Uint8>, Int32, Int32, Pointer<Utf8>,
          Pointer<Utf8>, Pointer<Utf8>, Pointer<Utf8>, Int32)>('cactus_describe');

  // ---- Helpers ----

  static String lastError() {
    final lib = lib;
    if (lib == null) return 'cactus native library not loaded';
    try {
      final p = _lastErrorFn(lib)();
      final s = p.toDartString();
      return s.isEmpty ? 'unknown error' : s;
    } catch (_) {
      return 'unknown error';
    }
  }

  static void _reset() {
    final lib = lib;
    if (lib == null) return;
    try {
      _resetFn(lib)();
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
  /// Returns true on success. The weights buffer is retained until unload().
  static bool loadModel(Uint8List cactBytes) {
    final lib = lib;
    if (lib == null) return false;
    final fn = _loadFn(lib);
    final prev = _weightsBuf;
    if (prev != null) {
      _weightsBuf = null;
      try {
        calloc.free(prev);
      } catch (_) {}
    }
    final ptr = calloc<Uint8>(cactBytes.length);
    ptr.asTypedList(cactBytes.length).setAll(0, cactBytes);
    final ok = fn(ptr, cactBytes.length) == cactusOk;
    if (ok) {
      _weightsBuf = ptr;
    } else {
      calloc.free(ptr);
    }
    return ok;
  }

  /// Configures engine system prompt + JSON tool schema + optional tool index.
  static bool init({
    String systemPrompt = '',
    String toolsJson = '',
    String toolIndexPath = '',
  }) {
    final lib = lib;
    if (lib == null) return false;
    final fn = _initFn(lib);
    final sp = systemPrompt.toNativeUtf8();
    final tj = toolsJson.toNativeUtf8();
    final tp = toolIndexPath.toNativeUtf8();
    try {
      return fn(sp, tj, tp) == cactusOk;
    } finally {
      calloc.free(sp);
      calloc.free(tj);
      calloc.free(tp);
    }
  }

  /// Runs a text completion with optional raw 16 kHz mono Float32 PCM.
  /// Returns the produced text or null on failure.
  static String? complete({
    required String input,
    Float32List? pcm,
    int maxNewTokens = 256,
  }) {
    final lib = lib;
    if (lib == null) return null;
    final fn = _completeFn(lib);
    final inPtr = input.toNativeUtf8();
    // pcm: pass null pointer when absent (engine ignores for text-only).
    final pcmPtr = pcm == null ? calloc<Float>(0) : calloc<Float>(pcm.length);
    final out = calloc<Uint8>(4096);
    try {
      if (pcm != null) pcmPtr.setAll(0, pcm);
      final rc = fn(inPtr, pcmPtr, pcm?.length ?? 0, maxNewTokens, out, 4096);
      if (rc != cactusOk) return null;
      return _readCString(out, 4096);
    } finally {
      calloc.free(inPtr);
      if (pcm != null) calloc.free(pcmPtr);
      calloc.free(out);
    }
  }

  /// Transcribes raw 16 kHz mono Float32 PCM samples.
  static String? transcribe({
    required Float32List pcm,
    String language = 'en',
    String keywords = '',
    bool wordTimestamps = false,
  }) {
    final lib = lib;
    if (lib == null) return null;
    final fn = _transcribeFn(lib);
    final pcmPtr = calloc<Float>(pcm.length)..setAll(0, pcm);
    final langPtr = language.toNativeUtf8();
    final kwPtr = keywords.toNativeUtf8();
    final out = calloc<Uint8>(8192);
    try {
      final rc = fn(
        pcmPtr,
        pcm.length,
        langPtr,
        kwPtr,
        wordTimestamps ? 1 : 0,
        out,
        8192,
      );
      if (rc != cactusOk) return null;
      return _readCString(out, 8192);
    } finally {
      calloc.free(pcmPtr);
      calloc.free(langPtr);
      calloc.free(kwPtr);
      calloc.free(out);
    }
  }

  /// Runs Mirage-style vision/describe over RGB pixels.
  /// Returns the produced text or null on failure.
  static String? describe(
    Uint8List rgb,
    int width,
    int height, {
    String options = '',
    String language = '',
    String keywords = '',
  }) {
    final lib = lib;
    if (lib == null) return null;
    final fn = _describeFn(lib);
    final rgbPtr = calloc<Uint8>(rgb.length)..setAll(0, rgb);
    final optPtr = options.toNativeUtf8();
    final langPtr = language.toNativeUtf8();
    final kwPtr = keywords.toNativeUtf8();
    final out = calloc<Uint8>(4096);
    try {
      final rc = fn(
        rgbPtr,
        width,
        height,
        optPtr,
        langPtr,
        kwPtr,
        out,
        4096,
      );
      if (rc != cactusOk) return null;
      return _readCString(out, 4096);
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
