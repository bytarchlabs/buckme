// On-device chat LLM service (flutter_edge_ai / LiteRT-LM).
//
// Needle 3 stays the tool-calling model (structured intent + arguments).
// This service is the *chat* model: it turns retrieved local data into a
// friendly, natural-language reply, streamed token by token. Models are NOT
// bundled in the APK — the catalog is fetched live from GitHub (no cache) and
// the chosen model is downloaded on demand from Settings.

import 'dart:async';
import 'dart:io' show File;

import 'package:flutter_edge_ai/flutter_edge_ai.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import 'dart:convert';

import 'notification_service.dart';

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
    required this.modelType,
    required this.fileName,
    required this.url,
    this.fileType = ModelFileType.litertlm,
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
  final ModelType modelType;
  final String fileName;
  final String url;

  /// Engine selector: litertlm (.litertlm) or gguf (.gguf via llama.cpp).
  final ModelFileType fileType;

  /// Literal catalog id used to check installation without loading the model.
  String get installName => fileName;

  static ModelFileType parseFileType(String raw) {
    switch (raw.toLowerCase()) {
      case 'gguf':
        return ModelFileType.gguf;
      case 'task':
        return ModelFileType.task;
      case 'bin':
      case 'binary':
        return ModelFileType.binary;
      default:
        return ModelFileType.litertlm;
    }
  }

  static ModelType parseType(String raw) {
    switch (raw) {
      case 'gemma4':
        return ModelType.gemma4;
      case 'gemmaIt':
        return ModelType.gemmaIt;
      case 'deepSeek':
        return ModelType.deepSeek;
      case 'qwen':
        return ModelType.qwen;
      case 'qwen3':
        return ModelType.qwen3;
      case 'qwen35':
        return ModelType.qwen35;
      case 'phi':
        return ModelType.phi;
      case 'llama':
        return ModelType.llama;
      case 'hammer':
        return ModelType.hammer;
      case 'functionGemma':
        return ModelType.functionGemma;
      default:
        return ModelType.general;
    }
  }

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
      modelType: parseType(j['model_type']?.toString() ??
          j['modelType']?.toString() ?? ''),
      fileName: j['file_name']?.toString() ?? j['fileName']?.toString() ?? '',
      url: j['url']?.toString() ?? '',
      fileType: parseFileType(j['file_type']?.toString() ??
          j['fileType']?.toString() ?? 'litertlm'),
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
        'model_type': modelType.toString().split('.').last,
        'file_type': fileType.toString().split('.').last,
        'file_name': fileName,
        'url': url,
      };
}

/// Chat-model service and selection state.
class EdgeChatService {
  EdgeChatService._();
  static final EdgeChatService instance = EdgeChatService._();

  static const _selectedKey = 'edge_chat_model_id';
  static const _useToolsKey = 'edge_chat_use_tools';
  static const _initTimeout = Duration(seconds: 20);
  static const _catalogUrl =
      'https://raw.githubusercontent.com/bytarchlabs/buckme/main/config/chat_models.json';

  /// Offline fallback catalog, used only when the live fetch fails.
  static const List<ChatModelOption> fallbackModels = [
    ChatModelOption(
      id: 'qwen3_0_6b',
      displayName: 'Qwen3 0.6B',
      description: 'Best all-round small chat model. Multilingual, supports tools and thinking.',
      sizeMb: 345,
      quantization: 'dynamic INT4',
      ramRequiredMb: 900,
      spaceRequiredMb: 700,
      requirements: 'Android 11+ (API 30), arm64-v8a, LiteRT-LM runtime.',
      modelType: ModelType.qwen3,
      fileName: 'Qwen3-0.6B_dynamic_wi4b32_afp32.litertlm',
      url: 'https://huggingface.co/litert-community/Qwen3-0.6B/resolve/'
          'e6687177e00897731e7716267eebd4eba0dde7c2/'
          'Qwen3-0.6B_dynamic_wi4b32_afp32.litertlm',
    ),
    ChatModelOption(
      id: 'lfm2_5_230m',
      displayName: 'LFM2.5 230M',
      description: 'Smallest option. Fast replies, multilingual.',
      sizeMb: 177,
      quantization: 'INT4',
      ramRequiredMb: 600,
      spaceRequiredMb: 450,
      requirements: 'Android 11+ (API 30), arm64-v8a, LiteRT-LM runtime.',
      modelType: ModelType.general,
      fileName: 'LFM2.5-230M_int4.litertlm',
      url: 'https://huggingface.co/litert-community/LFM2.5-230M/resolve/'
          '58f0603b4576964013c87bbd75124a358d48cd44/'
          'LFM2.5-230M_int4.litertlm',
    ),
    ChatModelOption(
      id: 'functiongemma_270m',
      displayName: 'FunctionGemma 270M',
      description: 'Good at structured answers. Verified on Android.',
      sizeMb: 284,
      quantization: 'INT4 (generic)',
      ramRequiredMb: 700,
      spaceRequiredMb: 600,
      requirements: 'Android 11+ (API 30), arm64-v8a, LiteRT-LM runtime.',
      modelType: ModelType.functionGemma,
      fileName: 'functiongemma-270M-it.litertlm',
      url: 'https://huggingface.co/sasha-denisov/function-gemma-270M-it/resolve/'
          '5576af584d75618cdf0cd07b5e79c6fd9ac0ace5/'
          'functiongemma-270M-it.litertlm',
    ),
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
      modelType: ModelType.general,
      fileType: ModelFileType.gguf,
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
      modelType: ModelType.qwen3,
      fileType: ModelFileType.gguf,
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
      modelType: ModelType.qwen,
      fileType: ModelFileType.gguf,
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
      modelType: ModelType.general,
      fileType: ModelFileType.gguf,
      fileName: 'MiniCPM5-1B-XiaoDev.Q4_K_M-imatrix-mix.gguf',
      url: 'https://huggingface.co/hUh63/MiniCPM5-1B-XiaoDev-GGUF-imatrix-mix/resolve/'
          'e91023f157874e16ac3040b11cb93b6a5d2bd324/'
          'MiniCPM5-1B-XiaoDev.Q4_K_M-imatrix-mix.gguf',
    ),
  ];

  List<ChatModelOption> _models = fallbackModels;
  Future<void>? _initFuture;
  String? _selectedId;
  bool _useTools = true;
  String? _lastError;
  String? _catalogSource;
  final Map<String, double> _progress = {};

  /// The active catalog (live from GitHub when reachable, else fallback).
  List<ChatModelOption> get models => _models;
  String? get catalogSource => _catalogSource;
  String? get lastError => _lastError;
  String? get selectedId => _selectedId;
  bool get useTools => _useTools;
  double progressOf(String id) => _progress[id] ?? 0;

  ChatModelOption? get selectedModel {
    if (_selectedId == null) return null;
    for (final m in models) {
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
    } catch (_) {}
  }

  /// Fetches the catalog fresh every time (no caching). Cache-Control headers
  /// and a unique query string defeat both HTTP and CDN caching.
  Future<void> refreshCatalog() async {
    try {
      final uri = Uri.parse(_catalogUrl).replace(
        queryParameters: {'_': DateTime.now().microsecondsSinceEpoch.toString()},
      );
      final resp = await http.get(
        uri,
        headers: {
          'Cache-Control': 'no-cache, no-store, must-revalidate',
          'Pragma': 'no-cache',
          'Expires': '0',
        },
      ).timeout(const Duration(seconds: 15));
      if (resp.statusCode != 200) {
        throw Exception('Catalog HTTP ${resp.statusCode}');
      }
      final decoded = jsonDecode(resp.body);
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
    } catch (e) {
      _models = fallbackModels;
      _catalogSource = 'offline';
      _lastError = e.toString();
    }
  }

  Future<void> select(String id) async {
    await ensureLoaded();
    _selectedId = id;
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

  /// True when a model file for [m] is actually present on disk.
  /// NOTE: FlutterEdgeAi.getModelPath() returns a *computed* path even when
  /// nothing was downloaded ("not stat-ed"), so we must stat it ourselves.
  Future<bool> isInstalled(ChatModelOption m) async {
    try {
      final path = await FlutterEdgeAi.getModelPath(m.installName);
      if (path.isEmpty) return false;
      final f = File(path);
      if (!await f.exists()) return false;
      final len = await f.length();
      // Guard against a half-written file: a real model is many MB.
      return len > 1024 * 1024;
    } catch (_) {
      return false;
    }
  }

  /// True when the selected model is installed and can be activated for chat.
  /// An install can survive a reinstall while its "active" identity is lost;
  /// re-activate it here so getActiveModel() doesn't throw.
  Future<bool> get chatReady async {
    await ensureLoaded();
    if (_models.isEmpty) await refreshCatalog();
    final m = selectedModel;
    if (m == null) return false;
    if (!await isInstalled(m)) return false;
    await _ensureActive(m);
    // Only report ready when core actually has an active inference model;
    // otherwise answer() would throw NoActiveModelError.
    return FlutterEdgeAi.activeModelSpec != null;
  }

  /// Re-activates the selected model if it's installed but not the active
  /// inference model (e.g. after switching models, or after a reinstall).
  Future<void> _ensureActive(ChatModelOption m) async {
    try {
      final installs = await FlutterEdgeAi.listInstallations(
        type: ModelManagementType.inference,
      );
      for (final inst in installs) {
        final nameMatch = inst.files.any(
          (f) => f.endsWith(m.installName) || m.installName.endsWith(f),
        );
        final displayMatch = inst.displayName == m.fileName ||
            inst.displayName == m.displayName;
        if (nameMatch || displayMatch) {
          if (inst.isActive) return; // already active
          await FlutterEdgeAi.activateModel(inst.installationId);
          return;
        }
      }
    } catch (_) {
      // If activation isn't possible, chatReady will report false.
    }
  }

  /// Human-readable state for diagnostics/UI: what's installed, what's active,
  /// and why chat isn't ready. Logged and shown when a chat fails.
  Future<String> diagnose() async {
    await ensureLoaded();
    final m = selectedModel;
    if (m == null) return 'No chat model selected';
    final installed = await isInstalled(m);
    final active = FlutterEdgeAi.activeModelSpec;
    final buf = StringBuffer()
      ..writeln('model=${m.displayName}')
      ..writeln('file=${m.fileName}')
      ..writeln('installed=$installed')
      ..writeln('activeSpec=${active?.name ?? 'null'}');
    try {
      final installs = await FlutterEdgeAi.listInstallations(
        type: ModelManagementType.inference,
      );
      buf.writeln('installations=${installs.length}');
      for (final i in installs) {
        buf.writeln('  - ${i.displayName} [${i.state.name}] '
            'active=${i.isActive} files=${i.files}');
      }
    } catch (e) {
      buf.writeln('listInstallations error: $e');
    }
    return buf.toString();
  }

  /// Downloads a chat model from the URL in the live catalog.
  Future<bool> install(
    ChatModelOption m, {
    void Function(double)? onProgress,
  }) async {
    _lastError = null;
    _progress[m.id] = 0;
    try {
      final install = FlutterEdgeAi.installModel(
        modelType: m.modelType,
        fileType: m.fileType,
      ).fromNetwork(
        m.url,
        foreground: true,
      );
      await install
          .withProgress((p) {
            final v = p.clamp(0.0, 100.0).toDouble();
            _progress[m.id] = v / 100;
            onProgress?.call(v / 100);
          })
          .install();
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
    }
  }

  /// Deletes a downloaded chat model. Tolerates "not found" so deleting a
  /// model that was never downloaded doesn't surface an error.
  Future<bool> uninstall(ChatModelOption m) async {
    try {
      await FlutterEdgeAi.uninstallModel(m.installName);
      if (_selectedId == m.id) await clearSelection();
      return true;
    } catch (e) {
      final msg = e.toString();
      if (msg.contains('Model not found')) {
        if (_selectedId == m.id) await clearSelection();
        return true;
      }
      _lastError = msg;
      return false;
    }
  }

  /// Streams a chat answer from the selected model. [system] should contain
  /// only verified local data (the tool results) so the model can't invent.
  ///
  /// [history] is prior turns (`role`: 'user'/'assistant', `content`). They
  /// are replayed as chat messages before the new question, so the local
  /// model keeps conversational context across turns and restarts.
  Stream<String> answer(
    String question, {
    required String system,
    List<Map<String, String>> history = const [],
  }) async* {
    await ensureLoaded();
    final m = selectedModel;
    if (m == null) throw StateError('No chat model selected');
    if (!await isInstalled(m)) {
      throw StateError('${m.displayName} is not downloaded');
    }

    final model = await FlutterEdgeAi.getActiveModel(
      maxTokens: 2048,
    ).timeout(_initTimeout);
    final chat = await model.openChat(systemInstruction: system);
    try {
      // Replay prior turns so the model has conversation context. The package
      // documents clearHistory(replayHistory:) for restoring a saved history
      // (see "Saving a conversation"); each replayed message keeps its isUser
      // flag so user/assistant roles are preserved. Cap to the most recent
      // turns so we don't blow the 2048-token context.
      final recent = history.length > 8 ? history.sublist(history.length - 8) : history;
      final replay = <Message>[];
      for (final turn in recent) {
        final content = (turn['content'] ?? '').toString().trim();
        if (content.isEmpty) continue;
        final isUser = turn['role'] == 'user';
        replay.add(Message.text(text: content, isUser: isUser));
      }
      if (replay.isNotEmpty) {
        await chat.clearHistory(replayHistory: replay);
      }
      await chat.addQueryChunk(Message.text(text: question, isUser: true));
      await for (final r in chat.generateChatResponseAsync()) {
        if (r is TextResponse && r.token.isNotEmpty) yield r.token;
      }
    } finally {
      try {
        await chat.close();
      } catch (_) {}
      // Keep the model cached for the next turn; it is shared by core.
    }
  }
}
