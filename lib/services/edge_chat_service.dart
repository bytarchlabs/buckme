// On-device chat LLM service (llamadart / llama.cpp GGUF).
//
// Needle 3 stays the tool-calling model (structured intent + arguments).
// This service is the *chat* model: it turns retrieved local data into a
// friendly, natural-language reply, streamed token by token. Models are NOT
// bundled in the APK — the catalog is fetched live from GitHub (no cache) and
// the chosen model is downloaded on demand from Settings.

import 'dart:async';
import 'dart:convert';
import 'dart:io' show Directory, File, HttpClient, Platform;

import 'package:llamadart/llamadart.dart' as llama;
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'notification_service.dart';
import 'background_downloader.dart';

/// A small local chat model a user can install, as published in the live
/// config/chat_models.json catalog.
class ChatModelOption {
  const ChatModelOption({
    required this.id,
    required this.displayName,
    required this.description,
    required this.sizeMb,
    required this.quantization,
    required this.ramRequiredMb,
    required this.spaceRequiredMb,
    required this.requirements,
    required this.fileName,
    required this.url,
  });

  /// Stable key stored in preferences when the user picks this model.
  final String id;
  final String displayName;
  final String description;
  final int sizeMb;
  final String quantization;
  final int ramRequiredMb;
  final int spaceRequiredMb;
  final String requirements;
  final String fileName;
  final String url;

  factory ChatModelOption.fromJson(Map<String, dynamic> j) {
    return ChatModelOption(
      id: j['id']?.toString() ?? '',
      displayName: j['name']?.toString() ?? j['displayName']?.toString() ?? 'Model',
      description: j['description']?.toString() ?? '',
      sizeMb: (j['size_mb'] as num?)?.toInt() ?? (j['sizeMb'] as num?)?.toInt() ?? 0,
      quantization: j['quantization']?.toString() ?? 'unknown',
      ramRequiredMb: (j['ram_required_mb'] as num?)?.toInt() ??
          (j['ramRequiredMb'] as num?)?.toInt() ?? 0,
      spaceRequiredMb: (j['space_required_mb'] as num?)?.toInt() ??
          (j['spaceRequiredMb'] as num?)?.toInt() ?? 0,
      requirements: j['requirements']?.toString() ?? '',
      fileName: j['file_name']?.toString() ?? j['fileName']?.toString() ?? '',
      url: j['url']?.toString() ?? '',
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': displayName,
        'description': description,
        'size_mb': sizeMb,
        'quantization': quantization,
        'ram_required_mb': ramRequiredMb,
        'space_required_mb': spaceRequiredMb,
        'requirements': requirements,
        'file_name': fileName,
        'url': url,
      };
}

/// Chat-model service and selection state, backed by llamadart directly.
class EdgeChatService {
  EdgeChatService._();
  static final EdgeChatService instance = EdgeChatService._();

  static const _selectedKey = 'edge_chat_model_id';
  static const _useToolsKey = 'edge_chat_use_tools';
  static const _defaultOptOutKey = 'edge_chat_default_opt_out';
  static const _catalogUrl =
      'https://raw.githubusercontent.com/bytarchlabs/buckme/main/config/chat_models.json';

  /// Context window the chat runs with.
  static const int contextSize = 4096;

  /// Above this estimated token count (of [contextSize]) the UI offers to
  /// compact the conversation before the engine has to trim it.
  static const double compactThreshold = 0.7;

  /// Offline fallback catalog, used only when the live fetch fails.
  static const List<ChatModelOption> fallbackModels = [
    ChatModelOption(
      id: 'lfm2_5_230m_gguf',
      displayName: 'LFM2.5 230M · GGUF Q4_K_M',
      description: 'GGUF via llama.cpp. Smallest GGUF option (153 MB), '
          'multilingual.',
      sizeMb: 153,
      quantization: 'Q4_K_M (GGUF)',
      ramRequiredMb: 600,
      spaceRequiredMb: 400,
      requirements: 'Android arm64, llama.cpp runtime. Q4_K_M quantized.',
      fileName: 'LFM2.5-230M-Q4_K_M.gguf',
      url: 'https://huggingface.co/LiquidAI/LFM2.5-230M-GGUF/resolve/'
          '03502067c64ce32ac4fe87b0cec0310a1a13d3e9/LFM2.5-230M-Q4_K_M.gguf',
    ),
    ChatModelOption(
      id: 'qwen3_0_6b_gguf',
      displayName: 'Qwen3 0.6B · GGUF Q4_K_M',
      description: 'GGUF via llama.cpp. Q4_K_M quantized, multilingual.',
      sizeMb: 397,
      quantization: 'Q4_K_M (GGUF)',
      ramRequiredMb: 900,
      spaceRequiredMb: 700,
      requirements: 'Android arm64, llama.cpp runtime. Q4_K_M quantized.',
      fileName: 'Qwen3-0.6B-Q4_K_M.gguf',
      url: 'https://huggingface.co/unsloth/Qwen3-0.6B-GGUF/resolve/'
          '50968a4468ef4233ed78cd7c3de230dd1d61a56b/Qwen3-0.6B-Q4_K_M.gguf',
    ),
    ChatModelOption(
      id: 'qwen2_5_0_5b_gguf',
      displayName: 'Qwen2.5 0.5B · GGUF Q4_K_M',
      description: 'GGUF via llama.cpp. Strong small chat model, multilingual.',
      sizeMb: 491,
      quantization: 'Q4_K_M (GGUF)',
      ramRequiredMb: 1000,
      spaceRequiredMb: 800,
      requirements: 'Android arm64, llama.cpp runtime. Q4_K_M quantized.',
      fileName: 'qwen2.5-0.5b-instruct-q4_k_m.gguf',
      url: 'https://huggingface.co/Qwen/Qwen2.5-0.5B-Instruct-GGUF/resolve/'
          '9217f5db79a29953eb74d5343926648285ec7e67/'
          'qwen2.5-0.5b-instruct-q4_k_m.gguf',
    ),
    ChatModelOption(
      id: 'minicpm5_1b_gguf',
      displayName: 'MiniCPM5 1B · GGUF Q4_K_M',
      description: 'GGUF via llama.cpp. 1B parameter model, imatrix Q4_K_M.',
      sizeMb: 747,
      quantization: 'Q4_K_M imatrix (GGUF)',
      ramRequiredMb: 1800,
      spaceRequiredMb: 1000,
      requirements: 'Android arm64, llama.cpp runtime. ~2 GB free RAM recommended.',
      fileName: 'MiniCPM5-1B-XiaoDev.Q4_K_M-imatrix-mix.gguf',
      url: 'https://huggingface.co/hUh63/MiniCPM5-1B-XiaoDev-GGUF-imatrix-mix/resolve/'
          'e91023f157874e16ac3040b11cb93b6a5d2bd324/'
          'MiniCPM5-1B-XiaoDev.Q4_K_M-imatrix-mix.gguf',
    ),
    ChatModelOption(
      id: 'lfm3_1_7b_uncensored_gguf',
      displayName: 'LFM3 1.7B Uncensored · GGUF Q4_K_M',
      description: 'GGUF via llama.cpp. 1.7B LFM3 model with native tool '
          'calling, uncensored. Larger and more capable.',
      sizeMb: 1080,
      quantization: 'AD-Q4_K_M (GGUF)',
      ramRequiredMb: 2400,
      spaceRequiredMb: 1400,
      requirements: 'Android arm64, llama.cpp runtime. '
          '~2.5 GB free RAM recommended.',
      fileName: 'LFM3-1.7B-Uncensored-AD-Q4_K_M.gguf',
      url: 'https://huggingface.co/AtomicChat/LFM3-1.7B-Uncensored-GGUF/resolve/'
          '3ad712542eb9de349dbd28f2739b69c925cdec7d/'
          'LFM3-1.7B-Uncensored-AD-Q4_K_M.gguf',
    ),
    ChatModelOption(
      id: 'minico_m1_1_q8_gguf',
      displayName: 'Minico M1.1 · GGUF Q8_0',
      description: 'GGUF via llama.cpp. Minico M1.1 (LFM2) 350M on-device '
          'model with reasoning and native tool calling.',
      sizeMb: 362,
      quantization: 'Q8_0 (GGUF)',
      ramRequiredMb: 1200,
      spaceRequiredMb: 600,
      requirements: 'Android arm64, llama.cpp runtime. Q8_0 quantized.',
      fileName: 'Minico-M1.1-Q8_0.gguf',
      url: 'https://huggingface.co/Mincofficial/Minico-M1.1-GGUF/resolve/'
          'a2e8433c49652d45cb54b3217890db33d44064c6/Minico-M1.1-Q8_0.gguf',
    ),
  ];

  List<ChatModelOption> _models = fallbackModels;
  Future<void>? _initFuture;
  String? _selectedId;
  bool _useTools = true;
  String? _lastError;
  String? _catalogSource;
  bool _defaultDownloadRunning = false;
  final Map<String, double> _progress = {};

  /// The model the app fetches on its own when no chat model is installed
  /// yet: the smallest GGUF option. Nothing is bundled in the APK; it is a
  /// normal download from the catalog.
  static const String defaultModelId = 'lfm2_5_230m_gguf';

  /// The default model as currently listed (live catalog or fallback).
  ChatModelOption? get defaultModel {
    for (final m in _models) {
      if (m.id == defaultModelId) return m;
    }
    return null;
  }

  /// True once the user turned the automatic download off.
  bool _defaultOptOut = false;
  bool get defaultModelOptOut => _defaultOptOut;

  /// Turns the automatic first-run download on or off. Off is remembered, so
  /// the app never fetches a model behind the user's back again.
  Future<void> setDefaultModelOptOut(bool value) async {
    await ensureLoaded();
    _defaultOptOut = value;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool(_defaultOptOutKey, value);
    } catch (_) {}
  }

  /// True while the automatic download of the default model is running.
  bool get defaultDownloadRunning => _defaultDownloadRunning;

  // The engine/model/session are kept alive between turns: chat history lives
  // in the session, so restarting it would lose the conversation context.
  llama.LlamaEngine? _engine;
  llama.ChatSession? _session;
  String? _loadedModelPath;
  // Where each model's usable file actually is, when it is not the standard
  // models-dir path (e.g. a DownloadManager file that could not be moved).
  final Map<String, String> _resolvedPaths = {};
  String? _sessionSystem;
  Future<void> _engineQueue = Future.value();

  /// The active catalog (live from GitHub when reachable, else fallback).
  List<ChatModelOption> get models => _models;
  String? get catalogSource => _catalogSource;
  String? get lastError => _lastError;
  String? get selectedId => _selectedId;
  bool get useTools => _useTools;
  double progressOf(String id) => _progress[id] ?? 0;

  ChatModelOption? get selectedModel {
    if (_selectedId == null) return null;
    for (final m in _models) {
      if (m.id == _selectedId) return m;
    }
    return null;
  }

  Future<void> ensureLoaded() => _initFuture ??= _load();

  Future<void> _load() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      _selectedId = prefs.getString(_selectedKey);
      _useTools = prefs.getBool(_useToolsKey) ?? true;
      _defaultOptOut = prefs.getBool(_defaultOptOutKey) ?? false;
    } catch (_) {}
  }

  /// Fetches the catalog fresh every time (no caching). Cache-Control headers
  /// and a unique query string defeat both HTTP and CDN caching.
  Future<void> refreshCatalog() async {
    try {
      final uri = Uri.parse(_catalogUrl).replace(
        queryParameters: {'_': DateTime.now().microsecondsSinceEpoch.toString()},
      );
      final client = HttpClient();
      try {
        final req = await client.getUrl(uri);
        req.headers.set('Cache-Control', 'no-cache, no-store, must-revalidate');
        req.headers.set('Pragma', 'no-cache');
        final resp = await req.close().timeout(const Duration(seconds: 15));
        if (resp.statusCode != 200) {
          throw Exception('Catalog HTTP ${resp.statusCode}');
        }
        final body = await resp.transform(utf8.decoder).join();
        final decoded = jsonDecode(body);
        final list = decoded is Map ? decoded['models'] : decoded;
        if (list is! List) throw const FormatException('Invalid catalog');
        final parsed = <ChatModelOption>[];
        for (final item in list) {
          if (item is Map) {
            final m = ChatModelOption.fromJson(Map<String, dynamic>.from(item));
            if (m.id.isNotEmpty && m.url.isNotEmpty && m.fileName.isNotEmpty) {
              parsed.add(m);
            }
          }
        }
        if (parsed.isEmpty) throw const FormatException('Empty catalog');
        _models = parsed;
        _catalogSource = 'live';
        _lastError = null;
      } finally {
        client.close();
      }
    } catch (e) {
      _models = fallbackModels;
      _catalogSource = 'offline';
      _lastError = e.toString();
    }
  }

  Future<void> select(String id) async {
    await ensureLoaded();
    if (_selectedId != id) {
      // Switching models: drop the loaded model/session; the next answer
      // loads the newly selected one.
      _selectedId = id;
      await _resetRuntime();
    } else {
      _selectedId = id;
    }
    _lastError = null;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_selectedKey, id);
    } catch (_) {}
  }

  Future<void> setUseTools(bool value) async {
    await ensureLoaded();
    _useTools = value;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool(_useToolsKey, value);
    } catch (_) {}
  }

  Future<void> clearSelection() async {
    await ensureLoaded();
    _selectedId = null;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove(_selectedKey);
    } catch (_) {}
  }

  /// Where downloaded model files live.
  Future<String> _modelsDir() async {
    final dir = await getApplicationSupportDirectory();
    final models = Directory('${dir.path}${Platform.pathSeparator}models');
    if (!await models.exists()) await models.create(recursive: true);
    return models.path;
  }

  Future<String> _pathOf(ChatModelOption m) async =>
      '${await _modelsDir()}${Platform.pathSeparator}${m.fileName}';

  /// Where the Android DownloadManager writes files before we move them:
  /// `getExternalFilesDir(DIRECTORY_DOWNLOADS)/models` (see MainActivity.kt).
  /// path_provider's external storage dir is `getExternalFilesDir(null)`, so
  /// the "Download" segment is appended here.
  Future<String?> _externalDownloadPath(ChatModelOption m) async {
    if (Platform.isAndroid) {
      final dir = await getExternalStorageDirectory();
      if (dir != null) {
        return '${dir.path}${Platform.pathSeparator}Download'
            '${Platform.pathSeparator}models'
            '${Platform.pathSeparator}${m.fileName}';
      }
    }
    return null;
  }

  /// Moves a file the system DownloadManager wrote into our models directory,
  /// so [isInstalled] and the loader find it at one place. Returns the path
  /// of the usable file: the moved one, or the original when the move fails.
  Future<String?> _moveIntoModelsDir(ChatModelOption m, String sourcePath) async {
    final target = await _pathOf(m);
    if (sourcePath == target) return target;
    final source = File(sourcePath);
    if (!await source.exists()) return null;
    final tmp = File('$target.download');
    try {
      if (await tmp.exists()) await tmp.delete();
      await source.copy(tmp.path);
      await tmp.rename(target);
      try {
        await source.delete();
      } catch (_) {}
      return target;
    } catch (_) {
      // Copying can fail (disk space, permissions). The original file is
      // still a valid model, so use it where it is instead of pretending it
      // is not installed and downloading it again.
      try {
        if (await tmp.exists()) await tmp.delete();
      } catch (_) {}
      return sourcePath;
    }
  }

  /// The path of [m]'s usable file: the models-dir path, or wherever an
  /// adopted download ended up when it could not be moved.
  Future<String> _resolvedPathOf(ChatModelOption m) async {
    final cached = _resolvedPaths[m.id];
    if (cached != null) return cached;
    return _pathOf(m);
  }

  /// True when a model file for [m] is actually present on disk. A finished
  /// system download that landed while the app was closed is moved into the
  /// models directory first.
  Future<bool> isInstalled(ChatModelOption m) async {
    try {
      final f = File(await _pathOf(m));
      if (!await f.exists()) {
        final ext = await _externalDownloadPath(m);
        if (ext == null) return false;
        final extFile = File(ext);
        if (!await extFile.exists()) return false;
        // Only adopt complete files: a real model is many MB.
        if (await extFile.length() <= 1024 * 1024) return false;
        final usable = await _moveIntoModelsDir(m, ext);
        if (usable == null) return false;
        if (usable != await _pathOf(m)) _resolvedPaths[m.id] = usable;
        return (await File(usable).length()) > 1024 * 1024;
      }
      _resolvedPaths.remove(m.id);
      final len = await f.length();
      // Guard against a half-written file: a real model is many MB.
      return len > 1024 * 1024;
    } catch (_) {
      return false;
    }
  }

  /// True when the selected model is installed and can be used for chat.
  Future<bool> get chatReady async {
    await ensureLoaded();
    if (_models.isEmpty) await refreshCatalog();
    final m = selectedModel;
    if (m == null) return false;
    return isInstalled(m);
  }

  /// Makes sure the app has a usable chat model without the user having to
  /// pick one first.
  ///
  /// - If any catalog model is already on disk, it is selected (unless one is
  ///   already selected and installed); nothing is downloaded.
  /// - Otherwise, unless the user opted out, [defaultModel] is downloaded in
  ///   the background and selected. This is a normal catalog download, not a
  ///   bundled model.
  ///
  /// Returns true when a model ended up installed and selected.
  Future<bool> ensureDefaultModelIfNeeded() async {
    await ensureLoaded();
    if (await chatReady) return true;
    if (_models.isEmpty) await refreshCatalog();

    // Adopt whatever the user already has instead of downloading.
    ChatModelOption? installed;
    for (final m in _models) {
      if (await isInstalled(m)) {
        installed = m;
        break;
      }
    }
    if (installed != null) {
      await select(installed.id);
      return true;
    }

    if (_defaultOptOut) return false;
    final m = defaultModel;
    if (m == null) return false;
    _defaultDownloadRunning = true;
    try {
      final ok = await install(m);
      if (!ok) return false;
      await select(m.id);
      return true;
    } finally {
      _defaultDownloadRunning = false;
    }
  }

  /// Human-readable state for diagnostics/UI: what's installed, what's active,
  /// and why chat isn't ready. Logged and shown when a chat fails.
  Future<String> diagnose() async {
    await ensureLoaded();
    final m = selectedModel;
    if (m == null) return 'No chat model selected';
    final installed = await isInstalled(m);
    final buf = StringBuffer()
      ..writeln('model=${m.displayName}')
      ..writeln('file=${m.fileName}')
      ..writeln('installed=$installed')
      ..writeln('loaded=${_loadedModelPath == m.fileName}')
      ..writeln('session=${_session != null}');
    if (_lastError != null) buf.writeln('lastError=$_lastError');
    return buf.toString();
  }

  /// Downloads a chat model from the URL in the live catalog.
  ///
  /// On Android the download runs in the system DownloadManager, so it keeps
  /// going when the app is closed and shows its own notification; elsewhere it
  /// streams in-app.
  Future<bool> install(
    ChatModelOption m, {
    void Function(double)? onProgress,
  }) async {
    _lastError = null;
    _progress[m.id] = 0;
    final bg = BackgroundDownloader.instance;
    if (bg.isSupported) {
      final id = await bg.enqueue(
        url: m.url,
        fileName: m.fileName,
        title: '${m.displayName} (BuckMe)',
      );
      if (id != null) {
        // Poll until the system download finishes. The UI keeps showing
        // progress; the download itself survives the app being closed.
        final deadline = DateTime.now().add(const Duration(minutes: 60));
        while (DateTime.now().isBefore(deadline)) {
          await Future<void>.delayed(const Duration(seconds: 2));
          final st = await bg.status(id);
          if (st.total > 0) {
            final v = (st.received / st.total).clamp(0.0, 1.0);
            _progress[m.id] = v;
            onProgress?.call(v);
          }
          if (st.state == 'success') {
            final path = await bg.localPath(id, m.fileName);
            if (path != null) await _moveIntoModelsDir(m, path);
            _progress[m.id] = 1;
            if (await isInstalled(m)) {
              await NotificationService.instance.show(
                title: '${m.displayName} ready',
                body: 'Download complete. It\'s ready for Ask BuckMe chat.',
                id: 7000 + m.id.hashCode.abs() % 1000,
              );
              return true;
            }
            _lastError = 'Download finished but the model file is missing.';
            return false;
          }
          if (st.state == 'failed' || st.state == 'missing') {
            _lastError = 'System download failed. Check your connection.';
            return false;
          }
        }
        _lastError = 'Download timed out.';
        return false;
      }
      // Falling through: platform channel unavailable, use the in-app path.
    }
    HttpClient? client;
    try {
      final path = await _pathOf(m);
      final tmp = File('$path.download');
      client = HttpClient();
      final req = await client.getUrl(Uri.parse(m.url));
      req.headers.set('Cache-Control', 'no-cache');
      final resp = await req.close();
      if (resp.statusCode != 200 && resp.statusCode != 206) {
        throw Exception('Download HTTP ${resp.statusCode}');
      }
      final total = resp.contentLength > 0
          ? resp.contentLength
          : (m.sizeMb > 0 ? m.sizeMb * 1024 * 1024 : -1);
      final sink = tmp.openWrite();
      var received = 0;
      try {
        await for (final chunk in resp) {
          sink.add(chunk);
          received += chunk.length;
          if (total > 0) {
            final v = (received / total).clamp(0.0, 1.0);
            _progress[m.id] = v;
            onProgress?.call(v);
          }
        }
      } finally {
        await sink.close();
      }
      await tmp.rename(path);
      _progress[m.id] = 1;
      // Confirm the file really landed before reporting success.
      if (!await isInstalled(m)) {
        _lastError = 'Download finished but the model file is missing.';
        return false;
      }
      await NotificationService.instance.show(
        title: '${m.displayName} ready',
        body: 'Download complete. It\'s ready for Ask BuckMe chat.',
        id: 7000 + m.id.hashCode.abs() % 1000,
      );
      return true;
    } catch (e) {
      _lastError = e.toString();
      await NotificationService.instance.show(
        title: 'Download failed',
        body: '${m.displayName} could not be downloaded. Open BuckMe to retry.',
        id: 7000 + m.id.hashCode.abs() % 1000,
      );
      return false;
    } finally {
      client?.close();
    }
  }

  /// Deletes a downloaded chat model. Tolerates a missing file so deleting a
  /// model that was never downloaded doesn't surface an error.
  Future<bool> uninstall(ChatModelOption m) async {
    try {
      if (_loadedModelPath == m.fileName) await _resetRuntime();
      final f = File(await _resolvedPathOf(m));
      if (await f.exists()) await f.delete();
      _resolvedPaths.remove(m.id);
      if (_selectedId == m.id) await clearSelection();
      return true;
    } catch (e) {
      _lastError = e.toString();
      return false;
    }
  }

  /// Unloads the model and closes the engine.
  Future<void> _resetRuntime() async {
    _session = null;
    _sessionSystem = null;
    _loadedModelPath = null;
    final engine = _engine;
    _engine = null;
    if (engine != null) {
      try {
        engine.cancelGeneration();
        await engine.dispose();
      } catch (_) {}
    }
  }

  /// Loads the selected model into the engine (once), keeping the chat session
  /// alive between turns. A changed [system] only updates the session's
  /// prompt: reloading the model would drop the conversation history.
  Future<llama.ChatSession> _ensureSession(String system) async {
    final m = selectedModel;
    if (m == null) throw StateError('No chat model selected');
    if (!await isInstalled(m)) {
      throw StateError('${m.displayName} is not downloaded');
    }
    if (_session != null && _loadedModelPath == m.fileName) {
      if (_sessionSystem != system) {
        _session!.systemPrompt = system;
        _sessionSystem = system;
      }
      return _session!;
    }
    final engine = await _ensureEngine(m);
    _sessionSystem = system;
    _session = llama.ChatSession(
      engine,
      maxContextTokens: contextSize,
      systemPrompt: system,
    );
    return _session!;
  }

  /// Estimated tokens the loaded session currently holds (history + system
  /// prompt), or null when no session is loaded. ~4 characters per token is a
  /// good enough estimate for the small GGUF chat templates.
  int? get usedTokens {
    final session = _session;
    if (session == null) return null;
    var chars = (session.systemPrompt ?? '').length;
    for (final m in session.history) {
      chars += m.content.length;
    }
    return (chars / 4).ceil();
  }

  /// Fraction (0..1) of the context window in use, or null without a session.
  double? get contextUsedFraction {
    final used = usedTokens;
    return used == null ? null : (used / contextSize).clamp(0.0, 1.0);
  }

  /// Compacts the conversation: the older turns are summarized into one
  /// message and the session restarts with that summary, so chatting can go on
  /// past the context window instead of the engine silently dropping history.
  ///
  /// [keepLast] recent messages are kept verbatim after the summary. Throws
  /// [StateError] when there is nothing worth compacting.
  Future<void> compact({int keepLast = 4}) async {
    await ensureLoaded();
    await _serialized(() async {
      final session = _session;
      if (session == null) throw StateError('No chat session to compact');
      final history = session.history;
      if (history.length <= keepLast + 2) {
        throw StateError('Conversation is too short to compact');
      }
      final old = history.sublist(0, history.length - keepLast);
      final kept = history.sublist(history.length - keepLast);
      final transcript = old
          .map((m) => '${m.role.name}: ${m.content}')
          .join('\n')
          .trim();
      if (transcript.isEmpty) throw StateError('Nothing to compact');

      final summaryPrompt =
          'Summarize the conversation below in under 120 words. Keep names, '
          'numbers, amounts, decisions and open questions. Reply with the '
          'summary only.\n\n$transcript';
      final summary = StringBuffer();
      await for (final chunk in session.create(
        [llama.LlamaTextContent(summaryPrompt)],
        params: const llama.GenerationParams(maxTokens: 256, temp: 0.3),
        enableThinking: false,
      )) {
        if (chunk.choices.isEmpty) continue;
        final text = chunk.choices.first.delta.content;
        if (text != null) summary.write(text);
      }
      final summaryText = summary.toString().trim();
      if (summaryText.isEmpty) {
        throw StateError('The model returned an empty summary');
      }

      // Restart the session: summary + the most recent turns verbatim.
      session.reset();
      session.addMessage(llama.LlamaChatMessage.fromText(
        role: llama.LlamaChatRole.user,
        text: 'Summary of the earlier conversation:\n$summaryText',
      ));
      session.addMessage(llama.LlamaChatMessage.fromText(
        role: llama.LlamaChatRole.assistant,
        text: 'Understood. I\'ll continue from that context.',
      ));
      for (final m in kept) {
        session.addMessage(m);
      }
    });
  }

  /// Streams one isolated reply (used for tips and other side tasks): it runs
  /// on a temporary session over the loaded engine, so the main chat
  /// conversation is not touched.
  Stream<String> oneShot(
    String prompt, {
    required String system,
    int maxTokens = 256,
    double temperature = 0.8,
  }) async* {
    await ensureLoaded();
    final m = selectedModel;
    if (m == null) throw StateError('No chat model selected');
    if (!await isInstalled(m)) {
      throw StateError('${m.displayName} is not downloaded');
    }
    final chunks = StreamController<String>();
    unawaited(_serialized(() async {
      try {
        final engine = await _ensureEngine(m);
        final session = llama.ChatSession(
          engine,
          maxContextTokens: contextSize,
          systemPrompt: system,
        );
        try {
          await for (final chunk in session.create(
            [llama.LlamaTextContent(prompt)],
            params: llama.GenerationParams(
              maxTokens: maxTokens,
              temp: temperature,
            ),
            enableThinking: false,
          )) {
            if (chunk.choices.isEmpty) continue;
            final text = chunk.choices.first.delta.content;
            if (text != null && text.isNotEmpty) chunks.add(text);
          }
        } finally {
          session.reset();
        }
      } catch (e, st) {
        chunks.addError(e, st);
      } finally {
        await chunks.close();
      }
    }));
    yield* chunks.stream;
  }

  /// The loaded engine for [m], loading the model if needed (without a chat
  /// session).
  Future<llama.LlamaEngine> _ensureEngine(ChatModelOption m) async {
    final existing = _engine;
    if (existing != null && _loadedModelPath == m.fileName) return existing;
    await _resetRuntime();
    final path = await _resolvedPathOf(m);
    final engine = llama.LlamaEngine(llama.LlamaBackend());
    try {
      await engine.setModel(
        llama.LlamaModel(llama.ModelSource.path(path)),
        params: llama.LlamaCppModelParams(
          contextSize: contextSize,
          gpuLayers: 0,
        ),
      );
    } catch (e) {
      try {
        await engine.dispose();
      } catch (_) {}
      rethrow;
    }
    _engine = engine;
    _loadedModelPath = m.fileName;
    return engine;
  }

  /// Forgets the current conversation in the model session (used when the
  /// user clears the chat). The loaded model stays in memory; only its
  /// history is dropped.
  Future<void> resetConversation() async {
    await ensureLoaded();
    await _serialized(() async {
      _session?.reset();
    });
  }

  /// Runs [fn] after every earlier engine operation finished (one turn at a
  /// time on the shared engine).
  Future<T> _serialized<T>(Future<T> Function() fn) async {
    final previous = _engineQueue;
    final gate = Completer<void>();
    _engineQueue = gate.future;
    try {
      await previous;
      return await fn();
    } finally {
      if (!gate.isCompleted) gate.complete();
    }
  }

  /// Streams a chat answer from the selected model. [system] should contain
  /// only verified local data (the tool results) so the model can't invent.
  ///
  /// [history] is prior turns (`role`: 'user'/'assistant', `content`). The
  /// persistent session already holds the conversation, so they are only used
  /// to re-seed a session that was rebuilt (model switch, app restart): the
  /// last [maxHistory] messages are replayed before the new question.
  ///
  /// When [tools] is non-empty the model calls them natively (the GGUF chat
  /// template owns the tool protocol) and the final answer is streamed.
  Stream<String> answer(
    String question, {
    required String system,
    List<Map<String, String>> history = const [],
    List<llama.ToolDefinition> tools = const [],
  }) async* {
    await ensureLoaded();
    final chunks = StreamController<String>();
    unawaited(_serialized(() async {
      try {
        final session = await _ensureSession(system);
        if (session.history.isEmpty && history.isNotEmpty) {
          // Fresh session for this system prompt: replay recent turns so the
          // model keeps context across restarts and rebuilds.
          const maxHistory = 12;
          final recent = history.length > maxHistory
              ? history.sublist(history.length - maxHistory)
              : history;
          for (final turn in recent) {
            final content = (turn['content'] ?? '').toString().trim();
            if (content.isEmpty) continue;
            final isUser = turn['role'] == 'user';
            session.addMessage(
              llama.LlamaChatMessage.fromText(
                role: isUser
                    ? llama.LlamaChatRole.user
                    : llama.LlamaChatRole.assistant,
                text: content,
              ),
            );
          }
        }
        if (tools.isNotEmpty) {
          // Native tool calling: the model decides, calls tools through their
          // handlers, and the loop ends with a plain answer.
          final result = await session.sendWithTools(
            question,
            tools: tools,
            maxRounds: 4,
            params: const llama.GenerationParams(maxTokens: 512),
            enableThinking: false,
          );
          final text = result.text;
          if (text.isNotEmpty) chunks.add(text);
          return;
        }
        await for (final chunk in session.create(
          [llama.LlamaTextContent(question)],
          params: const llama.GenerationParams(maxTokens: 512),
          enableThinking: false,
        )) {
          if (chunk.choices.isEmpty) continue;
          final text = chunk.choices.first.delta.content;
          if (text != null && text.isNotEmpty) chunks.add(text);
        }
      } catch (e, st) {
        chunks.addError(e, st);
      } finally {
        await chunks.close();
      }
    }));
    yield* chunks.stream;
  }
}
