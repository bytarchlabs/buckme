// Persistent, background-capable store for the Ask BuckMe chat.
//
// Why this exists:
//  * The on-device Needle 3 model can take several seconds to answer, and the
//    user may navigate away or background the app while waiting. The request
//    is driven from this singleton (not the widget), so it keeps running and
//    the reply is appended to the stored conversation when it lands.
//  * The conversation survives navigation and app restarts; it is only
//    cleared when the user taps Clear chat.
//  * When the answer arrives while the chat screen or app is not in front,
//    a local notification tells the user the reply is ready.

import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'ai_service.dart';
import 'edge_chat_service.dart';
import 'notification_service.dart';

/// One persisted chat turn.
class ChatMessage {
  const ChatMessage({
    required this.text,
    required this.fromUser,
    this.error = false,
    this.tools = const [],
    this.confidence,
    this.needsModel = false,
    required this.timestamp,
  });

  final String text;
  final bool fromUser;
  final bool error;
  final List<ToolTrace> tools;
  final double? confidence;

  /// True when this turn couldn't answer because no chat model is downloaded;
  /// the UI shows a Download CTA for it.
  final bool needsModel;
  final int timestamp;

  Map<String, dynamic> toJson() => {
        'text': text,
        'fromUser': fromUser,
        'error': error,
        'confidence': confidence,
        'needsModel': needsModel,
        'timestamp': timestamp,
        'tools': [
          for (final t in tools)
            {
              'name': t.name,
              'arguments': t.arguments,
              'result': t.result,
              'note': t.note,
              'ok': t.ok,
              'onDevice': t.onDevice,
            }
        ],
      };

  factory ChatMessage.fromJson(Map<String, dynamic> j) {
    final rawTools = j['tools'];
    final tools = <ToolTrace>[];
    if (rawTools is List) {
      for (final item in rawTools) {
        if (item is Map) {
          final args = item['arguments'];
          tools.add(ToolTrace(
            name: item['name']?.toString() ?? '',
            arguments: args is Map
                ? Map<String, dynamic>.from(args)
                : const <String, dynamic>{},
            result: item['result']?.toString() ?? '',
            note: item['note']?.toString() ?? '',
            ok: item['ok'] is bool ? item['ok'] as bool : true,
            onDevice: item['onDevice'] is bool ? item['onDevice'] as bool : true,
          ));
        }
      }
    }
    return ChatMessage(
      text: j['text']?.toString() ?? '',
      fromUser: j['fromUser'] as bool? ?? false,
      error: j['error'] as bool? ?? false,
      tools: tools,
      confidence: (j['confidence'] as num?)?.toDouble(),
      needsModel: j['needsModel'] as bool? ?? false,
      timestamp: (j['timestamp'] as num?)?.toInt() ??
          DateTime.now().millisecondsSinceEpoch,
    );
  }
}

class ChatStore extends ChangeNotifier {
  ChatStore._();
  static final ChatStore instance = ChatStore._();

  static const _prefsKey = 'ask_buck_chat_v1';
  static const _autoCompactKey = 'ask_buck_auto_compact';
  static const int _notificationId = 4242;
  static const String greeting =
      'Hey! I\'m BuckMe. Ask me about your spending, savings or goals.';

  final List<ChatMessage> _messages = [];
  bool _busy = false;
  bool _compacting = false;
  bool _autoCompact = true;
  bool _screenVisible = false;
  bool _appResumed = true;
  Future<void>? _loadFuture;
  int _runId = 0;

  List<ChatMessage> get messages => List.unmodifiable(_messages);
  bool get busy => _busy;
  bool get compacting => _compacting;
  bool get autoCompact => _autoCompact;

  /// Fraction (0..1) of the chat model's context window in use, or null when
  /// no model is loaded.
  double? get contextUsed => EdgeChatService.instance.contextUsedFraction;

  /// True when the context is filling up and compacting would help.
  bool get shouldOfferCompaction {
    final used = contextUsed;
    return used != null && used >= EdgeChatService.compactThreshold;
  }

  bool get hasConversation => _messages.any((m) => m.fromUser);

  /// Loads the conversation once. Safe to call from any screen.
  Future<void> ensureLoaded() => _loadFuture ??= _load();

  Future<void> _load() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      _autoCompact = prefs.getBool(_autoCompactKey) ?? true;
      final raw = prefs.getString(_prefsKey) ?? '';
      if (raw.isNotEmpty) {
        final list = jsonDecode(raw);
        if (list is List) {
          for (final item in list) {
            if (item is Map) {
              _messages.add(ChatMessage.fromJson(Map<String, dynamic>.from(item)));
            }
          }
        }
      }
    } catch (_) {
      // Corrupt/absent store -> start fresh.
    }
    if (_messages.isEmpty) {
      _messages.add(ChatMessage(
        text: greeting,
        fromUser: false,
        timestamp: DateTime.now().millisecondsSinceEpoch,
      ));
    }
    notifyListeners();
  }

  Future<void> _persist() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(
        _prefsKey,
        jsonEncode(_messages.map((m) => m.toJson()).toList()),
      );
    } catch (_) {}
  }

  /// Called by the chat screen so replies that land while it's in front don't
  /// need a notification.
  void setScreenVisible(bool visible) {
    _screenVisible = visible;
  }

  /// Called by the chat screen's lifecycle observer.
  void setAppResumed(bool resumed) {
    _appResumed = resumed;
  }

  /// Clears the conversation (keeps the greeting). Also invalidates any
  /// in-flight answer so its late snapshots are discarded, and resets the
  /// model session so the LLM forgets the cleared turns too.
  Future<void> clear() async {
    _runId++;
    _busy = false;
    _messages
      ..clear()
      ..add(ChatMessage(
        text: greeting,
        fromUser: false,
        timestamp: DateTime.now().millisecondsSinceEpoch,
      ));
    notifyListeners();
    await _persist();
    try {
      await NotificationService.instance.cancel(_notificationId);
    } catch (_) {}
    // Reset the model's own history as well; otherwise the next reply still
    // remembers the conversation the user just cleared.
    try {
      await EdgeChatService.instance.resetConversation();
    } catch (_) {}
  }

  /// Prior user/assistant turns (excluding the greeting and errors), in the
  /// shape the chat model expects. Tool results from a turn are folded into
  /// that turn's user message, so the model can refer back to data it looked
  /// up earlier ("and the biggest one?").
  List<Map<String, String>> _history() {
    final out = <Map<String, String>>[];
    for (final m in _messages) {
      if (m.error) continue;
      if (!m.fromUser && m.text == greeting) continue;
      if (m.fromUser) {
        if (m.text.trim().isEmpty) continue;
        out.add({'role': 'user', 'content': m.text});
        continue;
      }
      // Assistant turn: attach what the tools returned for the previous
      // user message, then the reply, so the model can refer back to data it
      // looked up earlier ("and the biggest one?").
      final facts = m.tools
          .map((t) => '- ${t.name}: ${t.result}')
          .where((line) => line.trim() != '- : ')
          .join('\n');
      if (facts.isNotEmpty && out.isNotEmpty && out.last['role'] == 'user') {
        out.last = {
          'role': 'user',
          'content': '${out.last['content']}\n\nData looked up:\n$facts',
        };
      }
      if (m.text.trim().isNotEmpty) {
        out.add({'role': 'assistant', 'content': m.text});
      }
    }
    return out;
  }

  /// Persists whether the chat compacts itself when the context fills up.
  Future<void> setAutoCompact(bool value) async {
    await ensureLoaded();
    _autoCompact = value;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool(_autoCompactKey, value);
    } catch (_) {}
    notifyListeners();
  }

  /// Compacts the model's conversation: older turns become a summary so
  /// chatting can continue past the context window. Called manually from the
  /// UI, or automatically before a send when [autoCompact] is on.
  Future<void> compactNow() async {
    if (_busy || _compacting) return;
    _compacting = true;
    notifyListeners();
    try {
      await EdgeChatService.instance.compact();
      _messages.add(ChatMessage(
        text: 'Context compacted: earlier turns were summarized so the '
            'conversation can continue.',
        fromUser: false,
        timestamp: DateTime.now().millisecondsSinceEpoch,
      ));
      await _persist();
    } catch (e) {
      _messages.add(ChatMessage(
        text: 'Could not compact the chat: ${e.toString().replaceFirst('Bad state: ', '')}',
        fromUser: false,
        error: true,
        timestamp: DateTime.now().millisecondsSinceEpoch,
      ));
    } finally {
      _compacting = false;
      notifyListeners();
    }
  }

  /// Sends [question] and streams the answer into the stored conversation.
  /// Runs in the singleton so it continues if the screen is closed or the
  /// app is backgrounded; a notification is sent when the answer lands while
  /// the user isn't looking at the chat.
  Future<void> send(String question, {bool useTools = true}) async {
    final q = question.trim();
    if (q.isEmpty || _busy) return;
    await ensureLoaded();
    // Before the context fills: compact the model's conversation so the new
    // question still fits (the engine would otherwise silently drop history).
    if (_autoCompact && shouldOfferCompaction) {
      await compactNow();
    }
    final runId = _runId;
    final history = _history();
    _busy = true;
    _messages.add(ChatMessage(
      text: q,
      fromUser: true,
      timestamp: DateTime.now().millisecondsSinceEpoch,
    ));
    notifyListeners();
    unawaited(_persist());

    var streamingIndex = -1;
    var lastText = '';
    try {
      await for (final snap in AiService.askStream(
        q,
        history: history,
        useTools: useTools,
      )) {
        if (runId != _runId) return; // chat was cleared mid-flight
        final msg = ChatMessage(
          text: snap.text,
          fromUser: false,
          tools: snap.tools,
          confidence: snap.confidence,
          needsModel: snap.needsModel,
          timestamp: DateTime.now().millisecondsSinceEpoch,
        );
        if (streamingIndex == -1) {
          streamingIndex = _messages.length;
          _messages.add(msg);
        } else {
          _messages[streamingIndex] = msg;
        }
        lastText = snap.text;
        notifyListeners();
      }
      if (runId != _runId) return;
      _busy = false;
      notifyListeners();
      await _persist();
      if (lastText.trim().isNotEmpty) {
        _notifyIfAway(lastText.trim());
      }
    } catch (e) {
      if (runId != _runId) return;
      if (streamingIndex != -1 && streamingIndex < _messages.length) {
        _messages.removeAt(streamingIndex);
      }
      final err = e.toString().replaceFirst('Exception: ', '');
      _messages.add(ChatMessage(
        text: err,
        fromUser: false,
        error: true,
        timestamp: DateTime.now().millisecondsSinceEpoch,
      ));
      _busy = false;
      notifyListeners();
      await _persist();
      _notifyIfAway(err, isError: true);
    }
  }

  /// Sends a notification only when the user isn't looking at the chat.
  void _notifyIfAway(String answer, {bool isError = false}) {
    final visible = _screenVisible && _appResumed;
    if (visible) return;
    final clipped = answer.length > 180 ? '${answer.substring(0, 180)}…' : answer;
    unawaited(NotificationService.instance.show(
      title: isError ? 'BuckMe couldn\'t answer' : 'BuckMe answered',
      body: clipped,
      id: _notificationId,
    ));
  }
}
