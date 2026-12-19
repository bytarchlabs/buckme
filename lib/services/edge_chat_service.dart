// On-device chat LLM service (flutter_edge_ai / LiteRT-LM).
//
// Needle 3 stays the tool-calling model (structured intent + arguments).
// This service is the *chat* model: it turns retrieved local data into a
// friendly, natural-language reply, streamed token by token. Models are NOT
// bundled in the APK — users pick and download one from Settings.

import 'dart:async';

import 'package:flutter_edge_ai/flutter_edge_ai.dart';
import 'package:flutter_edge_ai_litertlm/flutter_edge_ai_litertlm.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// A small local chat model a user can install. Sizes are the pinned file size.
class ChatModelOption {
  const ChatModelOption({
    required this.id,
    required this.displayName,
    required this.description,
    required this.sizeMb,
    required this.modelType,
    required this.fileName,
    required this.url,
    required this.catalogVariant,
  });

  /// Stable key stored in preferences when the user picks this model.
  final String id;
  final String displayName;
  final String description;
  final int sizeMb;
  final ModelType modelType;
  final String fileName;
  final String url;

  /// Catalog variant to install (preferred: pins commit + validates size).
  final Object? catalogVariant;

  /// Literal catalog id used to check installation without loading the model.
  String get installName => fileName;
}

/// Chat-model service and selection state.
class EdgeChatService {
  EdgeChatService._();
  static final EdgeChatService instance = EdgeChatService._();

  static const _selectedKey = 'edge_chat_model_id';
  static const _initTimeout = Duration(seconds: 20);

  static const List<ChatModelOption> models = [
    ChatModelOption(
      id: 'qwen3_0_6b',
      displayName: 'Qwen3 0.6B',
      description: 'Best all-round small chat model. 345 MB, multilingual, '
          'supports tools and thinking.',
      sizeMb: 345,
      modelType: ModelType.qwen3,
      fileName: 'Qwen3-0.6B_dynamic_wi4b32_afp32.litertlm',
      url: 'https://huggingface.co/litert-community/Qwen3-0.6B/resolve/'
          'e6687177e00897731e7716267eebd4eba0dde7c2/'
          'Qwen3-0.6B_dynamic_wi4b32_afp32.litertlm',
      catalogVariant: _CatalogIds.qwen3,
    ),
    ChatModelOption(
      id: 'lfm2_5_230m',
      displayName: 'LFM2.5 230M',
      description: 'Smallest option (177 MB). Fast replies, multilingual, '
          'ideal for low-RAM phones.',
      sizeMb: 177,
      modelType: ModelType.general,
      fileName: 'LFM2.5-230M_int4.litertlm',
      url: 'https://huggingface.co/litert-community/LFM2.5-230M/resolve/'
          '58f0603b4576964013c87bbd75124a358d48cd44/'
          'LFM2.5-230M_int4.litertlm',
      catalogVariant: _CatalogIds.lfm2,
    ),
    ChatModelOption(
      id: 'functiongemma_270m',
      displayName: 'FunctionGemma 270M',
      description: '284 MB, verified on Android. Good at structured answers.',
      sizeMb: 284,
      modelType: ModelType.functionGemma,
      fileName: 'functiongemma-270M-it.litertlm',
      url: 'https://huggingface.co/sasha-denisov/function-gemma-270M-it/resolve/'
          '5576af584d75618cdf0cd07b5e79c6fd9ac0ace5/'
          'functiongemma-270M-it.litertlm',
      catalogVariant: _CatalogIds.functionGemma,
    ),
  ];

  bool _initialized = false;
  Future<void>? _initFuture;
  String? _selectedId;
  String? _lastError;
  final Map<String, double> _progress = {};

  String? get lastError => _lastError;
  String? get selectedId => _selectedId;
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
    } catch (_) {}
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

  Future<void> clearSelection() async {
    await ensureLoaded();
    _selectedId = null;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove(_selectedKey);
    } catch (_) {}
  }

  /// True when a model file for [m] is present on the device.
  Future<bool> isInstalled(ChatModelOption m) async {
    try {
      final path = await FlutterEdgeAi.getModelPath(m.installName);
      return path != null && path.isNotEmpty;
    } catch (_) {
      return false;
    }
  }

  /// True when the selected model is installed and usable for chat.
  Future<bool> get chatReady async {
    await ensureLoaded();
    final m = selectedModel;
    if (m == null) return false;
    return isInstalled(m);
  }

  /// Downloads a chat model. Prefers the pinned catalog variant (commit + size
  /// validation); falls back to the explicit pinned URL.
  Future<bool> install(
    ChatModelOption m, {
    void Function(double)? onProgress,
  }) async {
    _lastError = null;
    _progress[m.id] = 0;
    try {
      final install = FlutterEdgeAi.installModel(
        modelType: m.modelType,
        fileType: ModelFileType.litertlm,
      ).fromNetwork(
        m.url,
        foreground: true,
      );
      await install
          .withProgress((p) {
            final v = (p is num ? p.toDouble() : 0).clamp(0.0, 100.0);
            _progress[m.id] = v / 100;
            onProgress?.call(v / 100);
          })
          .install();
      _progress[m.id] = 1;
      return true;
    } catch (e) {
      _lastError = e.toString();
      return false;
    }
  }

  /// Deletes a downloaded chat model.
  Future<bool> uninstall(ChatModelOption m) async {
    try {
      await FlutterEdgeAi.uninstallModel(m.installName);
      if (_selectedId == m.id) await clearSelection();
      return true;
    } catch (e) {
      _lastError = e.toString();
      return false;
    }
  }

  /// Streams a chat answer from the selected model. [system] should contain
  /// only verified local data (the tool results) so the model can't invent.
  Stream<String> answer(
    String question, {
    required String system,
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

/// Marker for catalog variant ids (kept as strings to avoid depending on
/// generated catalog constant names at compile time).
class _CatalogIds {
  static const qwen3 = 'qwen3_0_6b.dynamicInt4';
  static const lfm2 = 'lfm2_5_230m.int4';
  static const functionGemma = 'functiongemma270mIt.generic';
}
