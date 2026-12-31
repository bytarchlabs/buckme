// On-demand model download + low-RAM lifecycle manager for the Cactus engine.
//
// Design constraints (from the real Cactus 4.0.0 Android ABI):
//  * No model handle, no per-model unload. Models are global state in the
//    .so. We keep at most ONE model resident at a time.
//  * To guarantee isolation + release, every inference runs inside a short-
//    lived Isolate.run that: loads weights -> init -> call -> reset -> exit.
//    When the isolate exits, the .so's native memory is released.
//  * Weights (*.cact) live in app support storage, downloaded ONLY when a
//    feature is used, size-verified, atomically renamed, deletable, and are
//    NEVER bundled in the APK.
//
// If the .so or a model is unavailable, callers get ModelUnavailableException
// which the UI converts into a friendly "download to use this feature" prompt
// or a fallback.

import 'dart:convert';
import 'dart:isolate';
import 'dart:typed_data';

import 'dart:io' show File, Directory;
import 'dart:ui' show ImageByteFormat, instantiateImageCodec;

import 'package:crypto/crypto.dart' as crypto;
import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';

import 'cactus_ffi.dart';

/// Which on-device model a feature needs.
enum CactusModel {
  needle3, // text tool-calling / structured JSON / embeddings
  mirage, // receipt OCR / form extraction / vision
  whistle, // offline speech transcription (7 languages)
  ;
  String get fileName => switch (this) {
        CactusModel.needle3 => 'needle3.cact',
        CactusModel.mirage => 'mirage.cact',
        CactusModel.whistle => 'whistle.cact',
      };

  String get displayName => switch (this) {
        CactusModel.needle3 => 'Needle 3',
        CactusModel.mirage => 'Mirage',
        CactusModel.whistle => 'Whistle',
      };

  /// Expected `.cact` size in bytes (used for size verification and progress).
  int get expectedBytes => switch (this) {
        CactusModel.needle3 => 35335380,
        CactusModel.mirage => 32308515,
        CactusModel.whistle => 16919407,
      };

  /// Revision pinned by the Cactus Python library (cactus/agent/fetch.py,
  /// engine 4.0.0). These match the exact weights the library fetches.
  String get revision => switch (this) {
        CactusModel.needle3 => 'd6c7d6a2e9655505e0f8e23339356dd1705900eb',
        CactusModel.mirage => '8cc62ef4521c3508f8c2e35284c9742b43ee606b',
        CactusModel.whistle => '741118687e1f008f06d1351a402a731274789790',
      };

  /// SHA-256 pinned by the Cactus Python library (fetch.py MODEL_SHA256).
  String get sha256 => switch (this) {
        CactusModel.needle3 =>
          'c9d915eca282ed42d1a09b143b592adb4cc6744ffe2d294adf5cfc5548170c38',
        CactusModel.mirage =>
          'd423d400d31edc63eb932ab58adc03ae536cd244b0c43ed9fd3745f91297185f',
        CactusModel.whistle =>
          'b6e02f048568ac5d01a2042556c658061e699acbc0aa2a1439f52f3d461dffeb',
      };

  /// Direct HTTPS URL on the (non-gated) Cactus-Compute HF repos at the
  /// exact pinned revision.
  String get downloadUrl {
    final repo = switch (this) {
      CactusModel.needle3 => 'needle3',
      CactusModel.mirage => 'mirage',
      CactusModel.whistle => 'whistle',
    };
    return 'https://huggingface.co/Cactus-Compute/$repo/resolve/'
        '$revision/$fileName?download=true';
  }
}

/// Install state for a model.
enum ModelState { notDownloaded, downloading, ready, error }

class _ModelEntry {
  ModelState state = ModelState.notDownloaded;
  double progress = 0;
  String? error;
  int bytes = 0;
}

/// Thrown when a required native model/runtime isn't ready (not downloaded,
/// download failed, or unsupported ABI). UI shows a prompt/fallback.
class ModelUnavailableException implements Exception {
  ModelUnavailableException(this.model, this.reason);
  final String model;
  final String reason;

  @override
  String toString() => 'ModelUnavailableException($model): $reason';
}

/// On-demand download + lifecycle manager. Singleton.
class ModelManager {
  ModelManager._();
  static final ModelManager instance = ModelManager._();

  static const _stateFile = 'cactus_models.json';
  static const _cacheDirName = 'cactus_models';

  final Map<CactusModel, _ModelEntry> _entries = {};
  Future<void>? _initFuture;
  Future<void> _inferLock = Future.value();
  String? lastNativeError;

  /// Serializes inference: the Cactus engine holds one global model, so
  /// concurrent loads would thrash each other. Queued via _inferLock.
  Future<T> _serialized<T>(Future<T> Function() body) {
    final run = _inferLock.then((_) => body());
    _inferLock = run.then((_) {}, onError: (_) {});
    return run;
  }

  Future<void> _init() {
    return _initFuture ??= _loadState();
  }

  Future<void> _loadState() async {
    try {
      final dir = await _cacheDir();
      final f = File('${dir.path}/$_stateFile');
      if (await f.exists()) {
        final map = jsonDecode(await f.readAsString()) as Map<String, dynamic>;
        for (final e in map.entries) {
          final m = _modelFromKey(e.key);
          if (m == null) continue;
          final entry = _entries[m] ??= _ModelEntry();
          var state = _stateFromKey(e.value['state']);
          // A "downloading" state persisted from a previous process is stale:
          // no transfer is active after a restart, so allow a fresh download.
          if (state == ModelState.downloading) state = ModelState.notDownloaded;
          entry.state = state;
          entry.progress = (e.value['progress'] as num?)?.toDouble() ?? 0;
          entry.bytes = (e.value['bytes'] as num?)?.toInt() ?? 0;
          entry.error = e.value['error'] as String?;
        }
      }
      // Reconcile recorded "ready" entries with the filesystem: if a weights
      // file is missing or truncated (e.g. cleared by the OS), mark it absent.
      for (final m in CactusModel.values) {
        final entry = _entries[m];
        if (entry == null || entry.state != ModelState.ready) continue;
        final file = await _weightFile(m);
        if (!await file.exists() || await file.length() != m.expectedBytes) {
          entry.state = ModelState.notDownloaded;
          entry.progress = 0;
          entry.bytes = 0;
        }
      }
    } catch (_) {
      // Corrupt/absent state -> treat as notDownloaded.
    }
  }

  CactusModel? _modelFromKey(String key) {
    for (final m in CactusModel.values) {
      if (m.fileName == key) return m;
    }
    return null;
  }

  ModelState _stateFromKey(String key) => switch (key) {
        'downloading' => ModelState.downloading,
        'ready' => ModelState.ready,
        'error' => ModelState.error,
        _ => ModelState.notDownloaded,
      };

  String _stateToKey(ModelState s) => switch (s) {
        ModelState.downloading => 'downloading',
        ModelState.ready => 'ready',
        ModelState.error => 'error',
        ModelState.notDownloaded => 'notDownloaded',
      };

  Future<Directory> _cacheDir() async {
    final base = await getApplicationSupportDirectory();
    final dir = Directory('${base.path}/$_cacheDirName');
    if (!await dir.exists()) await dir.create(recursive: true);
    return dir;
  }

  Future<File> _weightFile(CactusModel m) async {
    final dir = await _cacheDir();
    return File('${dir.path}/${m.fileName}');
  }

  Future<ModelState> stateOf(CactusModel m) async {
    await _init();
    return _entries[m]?.state ?? ModelState.notDownloaded;
  }

  Future<double> progressOf(CactusModel m) async {
    await _init();
    return _entries[m]?.progress ?? 0;
  }

  Future<String?> errorOf(CactusModel m) async {
    await _init();
    return _entries[m]?.error;
  }

  /// True when the native runtime .so is loadable on this device/ABI.
  bool get runtimeAvailable => CactusLib.lib != null;

  /// Downloads a model on-demand into app storage. Resumable via .part,
  /// size-verified, atomically renamed on completion. Returns true on success.
  ///
  /// Call ONLY when the user triggers the feature needing this model.
  Future<bool> ensureModel(
    CactusModel model, {
    void Function(double)? onProgress,
  }) async {
    await _init();
    final entry = _entries[model] ??= _ModelEntry();

    if (entry.state == ModelState.ready) {
      final f = await _weightFile(model);
      if (await f.exists() && f.length == model.expectedBytes) return true;
      entry.state = ModelState.notDownloaded;
    }
    if (entry.state == ModelState.downloading) return false;

    if (!runtimeAvailable) {
      entry.state = ModelState.error;
      entry.error = 'Cactus native library unavailable on this device/ABI';
      await _saveState();
      return false;
    }

    entry.state = ModelState.downloading;
    entry.progress = 0;
    entry.error = null;
    await _saveState();

    final dir = await _cacheDir();
    final part = File('${dir.path}/${model.fileName}.part');
    final finalPath = File('${dir.path}/${model.fileName}');

    final client = http.Client();
    try {
      if (await part.exists()) await part.delete();
      final req = http.Request('GET', Uri.parse(model.downloadUrl));
      final resp = await client.send(req);
      if (resp.statusCode != 200) {
        throw Exception('Download failed: HTTP ${resp.statusCode}');
      }
      final total = resp.contentLength ?? 0;

      final sink = part.openWrite();
      final digestSink = _DigestSink();
      final hasher = crypto.sha256.startChunkedConversion(digestSink);
      var received = 0;
      try {
        await for (final chunk in resp.stream) {
          sink.add(chunk);
          hasher.add(chunk);
          received += chunk.length;
          if (total > 0) {
            entry.progress = (received / total).clamp(0.0, 1.0);
            onProgress?.call(entry.progress);
          }
        }
      } finally {
        await sink.close();
        hasher.close();
      }
      final gotSha = digestSink.value?.toString() ?? '';

      if (total > 0 && received != total) {
        throw Exception('Incomplete download ($received/$total bytes)');
      }
      if (received != model.expectedBytes) {
        throw Exception(
            'Unexpected size: got $received, expected ${model.expectedBytes}');
      }
      if (gotSha != model.sha256) {
        throw Exception('Checksum mismatch for ${model.fileName}');
      }

      if (await finalPath.exists()) await finalPath.delete();
      await part.rename(finalPath.path);

      entry.state = ModelState.ready;
      entry.progress = 1.0;
      entry.bytes = received;
      entry.error = null;
      await _saveState();
      return true;
    } catch (e) {
      entry.state = ModelState.error;
      entry.error = e.toString();
      await _saveState();
      try {
        if (await part.exists()) await part.delete();
      } catch (_) {}
      return false;
    } finally {
      client.close();
    }
  }

  Future<void> _saveState() async {
    try {
      final dir = await _cacheDir();
      final map = <String, dynamic>{};
      for (final e in _entries.entries) {
        map[e.key.fileName] = {
          'state': _stateToKey(e.value.state),
          'progress': e.value.progress,
          'bytes': e.value.bytes,
          'error': e.value.error,
        };
      }
      await File('${dir.path}/$_stateFile').writeAsString(jsonEncode(map));
    } catch (_) {}
  }

  /// Deletes a model's weights (and any .part) and resets its state.
  Future<void> deleteModel(CactusModel m) async {
    await _init();
    try {
      final f = await _weightFile(m);
      if (await f.exists()) await f.delete();
      final part = File('${(await _cacheDir()).path}/${m.fileName}.part');
      if (await part.exists()) await part.delete();
    } catch (_) {}
    final entry = _entries[m] ??= _ModelEntry();
    entry.state = ModelState.notDownloaded;
    entry.progress = 0;
    entry.bytes = 0;
    entry.error = null;
    CactusLib.reset();
    await _saveState();
  }

  /// Total bytes used by downloaded models.
  Future<int> getStorageUsage() async {
    await _init();
    var total = 0;
    for (final e in _entries.entries) {
      if (e.value.state == ModelState.ready) total += e.value.bytes;
    }
    return total;
  }

  Future<String> storageSummary() async {
    final usage = await getStorageUsage();
    final ready =
        _entries.values.where((e) => e.state == ModelState.ready).length;
    return '$ready model(s), ${_fmt(usage)}';
  }

  String _fmt(int bytes) => bytes >= 1000000
      ? (bytes / 1000000).toStringAsFixed(1) + ' MB'
      : (bytes / 1000).toStringAsFixed(0) + ' KB';

  // ---- High-level feature APIs ----

  /// Runs Needle 3 (or another text model) and returns the parsed JSON
  /// envelope from the engine, e.g.
  /// `{type: "call", function_calls: [{name, arguments}], confidence: ...}`.
  /// Returns null when the model isn't ready or the engine call fails.
  Future<Map<String, dynamic>?> completeJson({
    CactusModel model = CactusModel.needle3,
    String systemPrompt = '',
    String toolsJson = '',
    required String input,
    int maxNewTokens = 256,
  }) async {
    final ok = await ensureModel(model);
    if (!ok) return null;
    final raw = await _infer(
      model,
      systemPrompt: systemPrompt,
      toolsJson: toolsJson,
      input: input,
      maxNewTokens: maxNewTokens,
    );
    if (raw == null) return null;
    return _decodeEnvelope(raw);
  }

  /// Runs a Cactus text model and returns the engine's output exactly as it
  /// came out — no JSON envelope decoding and no added system prompt. This is
  /// the raw surface extensions call (hostAiComplete): [systemPrompt] and
  /// [toolsJson] are passed through verbatim, so an empty prompt means none.
  Future<String?> completeRaw({
    CactusModel model = CactusModel.needle3,
    String systemPrompt = '',
    String toolsJson = '',
    required String input,
    int maxNewTokens = 256,
  }) async {
    final ok = await ensureModel(model);
    if (!ok) return null;
    return _infer(
      model,
      systemPrompt: systemPrompt,
      toolsJson: toolsJson,
      input: input,
      maxNewTokens: maxNewTokens,
    );
  }

  /// Declares a single tool named [name] with [properties]/[required] so a
  /// tool-calling model (Needle 3) can return structured values or a reply.
  static String singleToolJson({
    required String name,
    required String description,
    required Map<String, dynamic> properties,
    List<String> required = const [],
  }) {
    final params = <String, dynamic>{
      'type': 'object',
      'properties': properties,
      if (required.isNotEmpty) 'required': required,
    };
    return jsonEncode([
      {'name': name, 'description': description, 'parameters': params}
    ]);
  }

  /// Extracts the first tool call's arguments from a Needle envelope.
  /// Falls back to `suppressed_calls` (calls held back for low confidence) so
  /// the caller can still see what the model understood. Returns null when the
  /// model refused (both lists empty).
  static Map<String, dynamic>? firstCallArguments(Map<String, dynamic>? env) {
    if (env == null) return null;
    for (final key in const ['function_calls', 'suppressed_calls']) {
      final calls = env[key];
      if (calls is List && calls.isNotEmpty) {
        final c = calls.first;
        if (c is Map) {
          final args = c['arguments'];
          if (args is Map) return Map<String, dynamic>.from(args);
        }
      }
    }
    return null;
  }

  static Map<String, dynamic>? _decodeEnvelope(String raw) {
    try {
      final v = jsonDecode(raw);
      if (v is Map) return Map<String, dynamic>.from(v);
    } catch (_) {}
    return null;
  }

  /// Extracts a validated savings intent from free text using Needle 3.
  /// Returns the tool arguments: {action, amount?, bucket?, note?} with one of
  /// add_to_bucket / create_bucket / log_expense / summary, or null on refusal.
  Future<Map<String, dynamic>?> extractSavingsIntent(String userMessage) async {
    final tools = singleToolJson(
      name: 'savings_intent',
      description: 'Interpret a request about the user\'s savings buckets.',
      properties: {
        'action': {
          'type': 'string',
          'enum': ['add_to_bucket', 'create_bucket', 'log_expense', 'summary'],
        },
        'amount': {'type': 'number'},
        'bucket': {'type': 'string'},
        'note': {'type': 'string'},
      },
      required: ['action'],
    );
    final env = await completeJson(
      systemPrompt: 'Convert the user request into a savings intent tool call.',
      toolsJson: tools,
      input: userMessage,
      maxNewTokens: 256,
    );
    return firstCallArguments(env);
  }

  /// OCR/field-extracts a receipt image with Mirage. Decodes the image file to
  /// RGB bytes (plus dimensions) and runs vision, returning the text lines the
  /// model read from the image (joined with newlines). Throws
  /// ModelUnavailableException when the model isn't downloaded/download fails
  /// or the image can't be decoded.
  Future<String?> extractReceipt(String imagePath) async {
    final model = CactusModel.mirage;
    final ok = await ensureModel(model);
    if (!ok) {
      throw ModelUnavailableException(
          model.displayName, await errorOf(model) ?? 'download failed');
    }
    final decoded = await _decodeImageToRgb(imagePath);
    if (decoded == null) {
      throw ModelUnavailableException(
          model.displayName, 'could not decode image: $imagePath');
    }
    return _inferDescribe(model, decoded.bytes, decoded.width, decoded.height);
  }

  /// Runs Mirage over pre-decoded RGB pixels for a receipt.
  Future<String?> extractReceiptFromRgb(
    Uint8List rgb, {
    required int width,
    required int height,
  }) async {
    final model = CactusModel.mirage;
    final ok = await ensureModel(model);
    if (!ok) {
      throw ModelUnavailableException(
          model.displayName, await errorOf(model) ?? 'download failed');
    }
    return _inferDescribe(model, rgb, width, height);
  }

  /// Offline transcription of a 16 kHz mono Float32 PCM buffer with Whistle.
  Future<String?> transcribePcm(
    Float32List pcm, {
    String language = 'en',
    String keywords = '',
    bool wordTimestamps = false,
  }) async {
    final model = CactusModel.whistle;
    final ok = await ensureModel(model);
    if (!ok) {
      throw ModelUnavailableException(
          model.displayName, await errorOf(model) ?? 'download failed');
    }
    final bytes = await (await _weightFile(model)).readAsBytes();
    final raw = await _serialized(() => Isolate.run(() {
          if (!CactusLib.loadModel(bytes)) return null;
          // Whistle does NOT use cactus_init.
          try {
            return CactusLib.transcribe(
              pcm: pcm,
              language: language,
              keywords: keywords,
              wordTimestamps: wordTimestamps,
            );
          } finally {
            CactusLib.unload();
          }
        }));
    if (raw == null) return null;
    // Engine returns {"text": "...", "language": "...", ...}.
    final env = _decodeEnvelope(raw);
    final text = env?['text'];
    if (text is String) return text;
    return null;
  }

  /// Offline transcription of a WAV file path (assumed 16 kHz mono) with
  /// Whistle. Reads the file, parses the PCM chunk, and transcribes.
  Future<String?> transcribeAudio(String wavPath, {String language = 'en'}) async {
    // Minimal WAV -> Float32 PCM parser for 16-bit mono 16 kHz inputs.
    final bytes = await File(wavPath).readAsBytes();
    final pcm = _wavToFloat32(bytes);
    if (pcm == null) {
      throw ModelUnavailableException(
          'Whistle', 'unsupported WAV format (need 16-bit mono 16 kHz)');
    }
    return transcribePcm(pcm, language: language);
  }

  // ---- Internal: run one model in an isolated isolate, then unload ----

  Future<String?> _infer(
    CactusModel model, {
    String systemPrompt = '',
    String toolsJson = '',
    required String input,
    int maxNewTokens = 256,
  }) async {
    final bytes = await (await _weightFile(model)).readAsBytes();
    lastNativeError = null;
    final res = await _serialized(() => Isolate.run(() {
          if (!CactusLib.loadModel(bytes)) {
            return _InferOutcome(null, 'cactus_load: ${CactusLib.lastError()}');
          }
          final ok = CactusLib.init(
            systemPrompt: systemPrompt,
            toolsJson: toolsJson,
          );
          if (!ok) {
            return _InferOutcome(null, 'cactus_init: ${CactusLib.lastError()}');
          }
          try {
            final out = CactusLib.complete(input: input, maxNewTokens: maxNewTokens);
            if (out == null) {
              return _InferOutcome(null, 'cactus_complete: ${CactusLib.lastError()}');
            }
            return _InferOutcome(out, null);
          } finally {
            CactusLib.unload();
          }
        }));
    lastNativeError = res.error;
    return res.value;
  }

  Future<String?> _inferDescribe(
    CactusModel model,
    Uint8List rgb,
    int width,
    int height,
  ) async {
    final bytes = await (await _weightFile(model)).readAsBytes();
    // Mirage options are a JSON object; ask for the text section (OCR lines).
    const options = '{"sections":["text"]}';
    lastNativeError = null;
    final res = await _serialized(() => Isolate.run(() {
          if (!CactusLib.loadModel(bytes)) {
            return _InferOutcome(null, 'cactus_load: ${CactusLib.lastError()}');
          }
          // Mirage does NOT use cactus_init (the Python reference only calls
          // it for text agents); calling it with no tools fails the engine.
          try {
            final raw = CactusLib.describe(
              rgb,
              width,
              height,
              options: options,
            );
            if (raw == null) {
              return _InferOutcome(
                  null, 'cactus_describe: ${CactusLib.lastError()}');
            }
            final env = _decodeEnvelope(raw);
            final text = env?['text'];
            if (text is List) {
              // Each item may be a string, or a Mirage text line
              // ({"string": "...", "bbox": [...]}).
              final joined = text
                  .map((e) {
                    if (e is String) return e;
                    if (e is Map) {
                      for (final k in const [
                        'string',
                        'text',
                        'line',
                        'value',
                        'name',
                      ]) {
                        if (e[k] is String) return e[k] as String;
                      }
                    }
                    return '';
                  })
                  .where((s) => s.isNotEmpty)
                  .join('\n');
              return _InferOutcome(joined, null);
            }
            if (text is String) return _InferOutcome(text, null);
            final snippet = raw.length > 200 ? raw.substring(0, 200) : raw;
            return _InferOutcome(null, 'vision envelope: $snippet');
          } finally {
            CactusLib.unload();
          }
        }));
    lastNativeError = res.error;
    return res.value;
  }
}

/// Result of a native inference call run in an isolate: the envelope text (or
/// null) plus the engine error message captured while still inside the isolate.
class _InferOutcome {
  const _InferOutcome(this.value, this.error);
  final String? value;
  final String? error;
}

/// Result of decoding an image to tightly-packed RGB24 bytes plus dimensions.
class _DecodedImage {
  _DecodedImage(this.bytes, this.width, this.height);
  final Uint8List bytes;
  final int width;
  final int height;
}

/// Decodes an image file (PNG/JPEG/WebP) to tightly-packed RGB24 bytes via
/// dart:ui's codec. Returns null if the bytes aren't a decodable image.
///
/// Runs on the current isolate; the codec is lightweight relative to model
/// inference and receipt images are small. Uses rawRgba then strips alpha.
Future<_DecodedImage?> _decodeImageToRgb(String path) async {
  try {
    final bytes = await File(path).readAsBytes();
    final codec = await instantiateImageCodec(bytes);
    final frame = await codec.getNextFrame();
    final image = frame.image;
    final rgba = await image.toByteData(
      format: ImageByteFormat.rawRgba,
    );
    if (rgba == null) return null;
    final src = rgba.buffer.asUint8List();
    final w = image.width;
    final h = image.height;
    final rgb = Uint8List(w * h * 3);
    var o = 0;
    for (var i = 0; i < src.length; i += 4) {
      rgb[o++] = src[i];
      rgb[o++] = src[i + 1];
      rgb[o++] = src[i + 2];
    }
    return _DecodedImage(rgb, w, h);
  } catch (_) {
    return null;
  }
}

/// Minimal WAV -> Float32 (mono) converter for 16-bit PCM at 16 kHz.
Float32List? _wavToFloat32(Uint8List bytes) {
  // WAV header: RIFF....WAVE fmt (audioFormat, channels, sampleRate, bits)
  // and data chunk. Supports PCM 16-bit mono 16 kHz.
  if (bytes.length < 44) return null;
  if (bytes[0] != 0x52 || bytes[1] != 0x49 || bytes[2] != 0x46 ||
      bytes[3] != 0x46) {
    return null; // 'RIFF'
  }
  int pos = 12;
  int? audioFormat, channels, sampleRate, bits;
  int? dataOffset, dataLength;
  while (pos + 8 <= bytes.length) {
    final id = String.fromCharCodes(bytes.sublist(pos, pos + 4));
    final size = _readU32(bytes, pos + 4);
    final body = pos + 8;
    if (id == 'fmt ') {
      audioFormat = _readU16(bytes, body);
      channels = _readU16(bytes, body + 2);
      sampleRate = _readU32(bytes, body + 4);
      bits = _readU16(bytes, body + 14);
    } else if (id == 'data') {
      dataOffset = body;
      dataLength = size;
      break;
    }
    pos = body + size + (size % 2);
  }
  if (audioFormat != 1 || channels != 1 || bits != 16) return null;
  if (sampleRate != 16000) return null;
  if (dataOffset == null || dataLength == null) return null;
  final count = dataLength ~/ 2;
  final out = Float32List(count);
  final data = bytes.buffer.asUint16List(dataOffset, count);
  for (var i = 0; i < count; i++) {
    // little-endian signed 16 -> float in [-1, 1)
    final s = data[i].toInt();
    out[i] = s / 32768.0;
  }
  return out;
}

int _readU16(Uint8List b, int o) => b[o] | (b[o + 1] << 8);
int _readU32(Uint8List b, int o) =>
    b[o] | (b[o + 1] << 8) | (b[o + 2] << 16) | (b[o + 3] << 24);

/// Collects hash chunks and exposes the final digest once closed.
class _DigestSink implements Sink<crypto.Digest> {
  crypto.Digest? value;

  @override
  void add(crypto.Digest data) {
    value = data;
  }

  @override
  void close() {}
}
