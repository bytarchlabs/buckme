import 'package:flutter/material.dart';
import 'package:buckme_savings/theme/app_theme.dart';
import 'package:buckme_savings/services/ai_service.dart';
import 'package:buckme_savings/services/chat_store.dart';
import 'package:buckme_savings/services/voice_service.dart';
import 'package:buckme_savings/services/edge_chat_service.dart';
import 'package:buckme_savings/widgets/chat_model_picker.dart';
import 'package:buckme_savings/widgets/app_toast.dart';

class AskBuckScreen extends StatefulWidget {
  const AskBuckScreen({super.key});

  @override
  State<AskBuckScreen> createState() => _AskBuckScreenState();
}

class _AskBuckScreenState extends State<AskBuckScreen> with WidgetsBindingObserver {
  final _controller = TextEditingController();
  final _scroll = ScrollController();
  final ChatStore _store = ChatStore.instance;
  bool _recording = false;

  Future<void> _toggleMic() async {
    if (_store.busy) return;
    if (!_recording) {
      final ok = await VoiceService.instance.start();
      if (!mounted) return;
      if (ok) {
        setState(() => _recording = true);
      } else {
        AppToast.warning(context, 'Microphone permission is needed for voice input');
      }
      return;
    }
    setState(() => _recording = false);
    try {
      final text = await VoiceService.instance.stopAndTranscribe();
      if (!mounted) return;
      if (text == null || text.isEmpty) {
        AppToast.info(context, 'Did not catch that. Try again or type it.');
        return;
      }
      _controller.text = text;
      await _send(text);
    } catch (e) {
      if (!mounted) return;
      AppToast.warning(context, e.toString().replaceFirst('Exception: ', ''));
    }
  }

  static const _suggestions = [
    'How much did I spend this month?',
    'Can I afford a \$500 trip?',
    'Where can I cut back?',
    'How long until my goal?',
  ];

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _store.ensureLoaded();
    _store.setScreenVisible(true);
    _store.setAppResumed(true);
  }

  @override
  void dispose() {
    _store.setScreenVisible(false);
    WidgetsBinding.instance.removeObserver(this);
    _controller.dispose();
    _scroll.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _store.setAppResumed(state == AppLifecycleState.resumed);
  }

  Future<void> _send([String? text]) async {
    final question = (text ?? _controller.text).trim();
    if (question.isEmpty || _store.busy) return;
    _controller.clear();
    // The store owns the request so it keeps running if the user leaves.
    await _store.send(question);
  }

  Future<void> _openModelPicker() async {
    await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => const ChatModelPickerSheet(),
    );
    if (mounted) setState(() {});
  }

  Future<void> _clearChat() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: AppTheme.card,
        title: const Text('Clear chat?',
            style: TextStyle(color: AppTheme.textDark, fontSize: 17)),
        content: const Text(
          'This deletes the conversation. BuckMe will start fresh.',
          style: TextStyle(color: AppTheme.textMuted, fontSize: 13),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel', style: TextStyle(color: AppTheme.textMuted)),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Clear', style: TextStyle(color: AppTheme.warning)),
          ),
        ],
      ),
    );
    if (ok != true) return;
    await _store.clear();
    if (mounted) AppToast.info(context, 'Chat cleared');
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppTheme.bg,
      body: SafeArea(
        child: ListenableBuilder(
          listenable: _store,
          builder: (context, _) {
            final messages = _store.messages;
            _scrollToEnd();
            return Column(
              children: [
                Row(
                  children: [
                    IconButton(
                      onPressed: () => Navigator.pop(context),
                      icon: const Icon(Icons.arrow_back_ios_new, color: AppTheme.textDark, size: 20),
                    ),
                    Container(
                      width: 38, height: 38,
                      decoration: BoxDecoration(color: AppTheme.primary.withValues(alpha: 0.15), borderRadius: BorderRadius.circular(10)),
                      child: const Icon(Icons.smart_toy_outlined, color: AppTheme.primary, size: 20),
                    ),
                    const SizedBox(width: 10),
                    const Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text('Ask BuckMe', style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold, color: AppTheme.textDark)),
                          Text('AI savings coach', style: TextStyle(fontSize: 11, color: AppTheme.textMuted)),
                        ],
                      ),
                    ),
                    if (_store.hasConversation)
                      IconButton(
                        tooltip: 'Clear chat',
                        onPressed: _store.busy ? null : _clearChat,
                        icon: const Icon(Icons.delete_sweep_outlined, color: AppTheme.textMuted, size: 20),
                      ),
                    TextButton.icon(
                      onPressed: _openModelPicker,
                      icon: const Icon(Icons.smart_toy_outlined, size: 15),
                      label: Text(
                        EdgeChatService.instance.selectedModel?.displayName ?? 'Pick model',
                        style: const TextStyle(fontSize: 11),
                      ),
                      style: TextButton.styleFrom(
                        foregroundColor: AppTheme.primary,
                        minimumSize: const Size(0, 32),
                        padding: const EdgeInsets.symmetric(horizontal: 8),
                      ),
                    ),
                    IconButton(
                      onPressed: () => Navigator.pushNamed(context, '/settings'),
                      icon: const Icon(Icons.settings_outlined, color: AppTheme.textMuted, size: 20),
                    ),
                  ],
                ),
                const Divider(height: 1, color: Color(0x14FFFFFF)),
                Expanded(
                  child: ListView.builder(
                    controller: _scroll,
                    padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
                    itemCount: messages.length + (_store.busy ? 1 : 0),
                    itemBuilder: (_, i) {
                      if (i == messages.length) {
                        return const Padding(
                          padding: EdgeInsets.all(12),
                          child: Row(
                            children: [
                              SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2, color: AppTheme.primary)),
                              SizedBox(width: 10),
                              Text('BuckMe is thinking…', style: TextStyle(color: AppTheme.textMuted, fontSize: 12)),
                            ],
                          ),
                        );
                      }
                      final m = messages[i];
                      final isStreamingLast = _store.busy && i == messages.length - 1 && !m.fromUser;
                      if (m.fromUser) {
                        return Align(
                          alignment: Alignment.centerRight,
                          child: Container(
                            margin: const EdgeInsets.only(bottom: 12),
                            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
                            constraints: BoxConstraints(maxWidth: MediaQuery.of(context).size.width * 0.82),
                            decoration: const BoxDecoration(
                              color: AppTheme.primary,
                              borderRadius: BorderRadius.only(
                                topLeft: Radius.circular(16),
                                topRight: Radius.circular(4),
                                bottomLeft: Radius.circular(16),
                                bottomRight: Radius.circular(16),
                              ),
                            ),
                            child: Text(
                              m.text,
                              style: const TextStyle(color: AppTheme.textDark, fontSize: 14, height: 1.4),
                            ),
                          ),
                        );
                      }
                      return Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          if (m.tools.isNotEmpty) ...[
                            _ToolTraceList(tools: m.tools),
                            const SizedBox(height: 6),
                          ],
                          if (m.text.isNotEmpty || !isStreamingLast)
                            Align(
                              alignment: Alignment.centerLeft,
                              child: Container(
                                margin: const EdgeInsets.only(bottom: 12),
                                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
                                constraints: BoxConstraints(maxWidth: MediaQuery.of(context).size.width * 0.82),
                                decoration: BoxDecoration(
                                  color: m.error ? const Color(0x33FF5252) : AppTheme.card,
                                  borderRadius: const BorderRadius.only(
                                    topLeft: Radius.circular(4),
                                    topRight: Radius.circular(16),
                                    bottomLeft: Radius.circular(16),
                                    bottomRight: Radius.circular(16),
                                  ),
                                ),
                                child: Text(
                                  m.text,
                                  style: const TextStyle(color: AppTheme.textDark, fontSize: 14, height: 1.4),
                                ),
                              ),
                            ),
                          if (isStreamingLast && m.text.isEmpty)
                            const Padding(
                              padding: EdgeInsets.all(12),
                              child: Row(
                                children: [
                                  SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2, color: AppTheme.primary)),
                                  SizedBox(width: 10),
                                  Text('Thinking…', style: TextStyle(color: AppTheme.textMuted, fontSize: 12)),
                                ],
                              ),
                            ),
                          if (m.confidence != null)
                            Padding(
                              padding: const EdgeInsets.only(bottom: 8),
                              child: Text(
                                'confidence ${(m.confidence! * 100).toStringAsFixed(0)}%',
                                style: const TextStyle(color: AppTheme.textMuted, fontSize: 10),
                              ),
                            ),
                        ],
                      );
                    },
                  ),
                ),
                if (messages.length <= 1 || !_store.hasConversation)
                  SizedBox(
                    height: 44,
                    child: ListView(
                      scrollDirection: Axis.horizontal,
                      padding: const EdgeInsets.symmetric(horizontal: 16),
                      children: _suggestions.map((s) {
                        return Padding(
                          padding: const EdgeInsets.only(right: 8),
                          child: ActionChip(
                            backgroundColor: AppTheme.card,
                            label: Text(s, style: const TextStyle(color: AppTheme.primary, fontSize: 11)),
                            onPressed: _store.busy ? null : () => _send(s),
                          ),
                        );
                      }).toList(),
                    ),
                  ),
                const SizedBox(height: 8),
                Padding(
                  padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
                  child: Row(
                    children: [
                      Expanded(
                        child: TextField(
                          controller: _controller,
                          style: const TextStyle(color: AppTheme.textDark),
                          textInputAction: TextInputAction.send,
                          onSubmitted: (_) => _send(),
                          decoration: const InputDecoration(
                            hintText: 'Ask about your money…',
                            hintStyle: TextStyle(color: AppTheme.textMuted),
                            filled: true,
                            fillColor: AppTheme.card,
                            border: OutlineInputBorder(borderRadius: BorderRadius.all(Radius.circular(22)), borderSide: BorderSide.none),
                            contentPadding: EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      IconButton(
                        tooltip: _recording ? 'Stop and transcribe' : 'Voice input',
                        onPressed: _store.busy ? null : _toggleMic,
                        icon: Icon(
                          _recording ? Icons.stop_circle : Icons.mic_none,
                          color: _recording ? AppTheme.warning : AppTheme.primary,
                        ),
                      ),
                      IconButton(
                        onPressed: _store.busy ? null : () => _send(),
                        icon: const Icon(Icons.send, color: AppTheme.primary),
                      ),
                    ],
                  ),
                ),
              ],
            );
          },
        ),
      ),
    );
  }

  void _scrollToEnd() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_scroll.hasClients) {
        _scroll.animateTo(
          _scroll.position.maxScrollExtent,
          duration: const Duration(milliseconds: 250),
          curve: Curves.easeOut,
        );
      }
    });
  }
}

/// Renders the tool calls an assistant turn made, like an agent trace.
class _ToolTraceList extends StatelessWidget {
  const _ToolTraceList({required this.tools});
  final List<ToolTrace> tools;

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.only(bottom: 0),
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
      decoration: BoxDecoration(
        color: AppTheme.bg,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: AppTheme.primary.withValues(alpha: 0.25)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.account_tree_outlined,
                  size: 12, color: AppTheme.primary.withValues(alpha: 0.9)),
              const SizedBox(width: 5),
              Text(
                tools.length == 1 ? '1 tool call' : '${tools.length} tool calls',
                style: TextStyle(
                  color: AppTheme.primary.withValues(alpha: 0.9),
                  fontSize: 10,
                  fontWeight: FontWeight.w600,
                  letterSpacing: 0.3,
                ),
              ),
            ],
          ),
          const SizedBox(height: 5),
          for (final t in tools) _ToolTraceRow(trace: t),
        ],
      ),
    );
  }
}

class _ToolTraceRow extends StatelessWidget {
  const _ToolTraceRow({required this.trace});
  final ToolTrace trace;

  @override
  Widget build(BuildContext context) {
    final args = trace.argsPreview;
    return Padding(
      padding: const EdgeInsets.only(bottom: 4),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.only(top: 1),
            child: Icon(
              trace.ok ? Icons.check_circle_outline : Icons.error_outline,
              size: 12,
              color: trace.ok ? AppTheme.savings : AppTheme.warning,
            ),
          ),
          const SizedBox(width: 6),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Flexible(
                      child: Text(
                        trace.name,
                        style: const TextStyle(
                          color: AppTheme.textDark,
                          fontSize: 11,
                          fontWeight: FontWeight.w600,
                          fontFamily: 'monospace',
                        ),
                      ),
                    ),
                    if (trace.note.isNotEmpty)
                      Padding(
                        padding: const EdgeInsets.only(left: 6),
                        child: Text(
                          trace.note,
                          style: TextStyle(
                            color: AppTheme.textMuted.withValues(alpha: 0.85),
                            fontSize: 9,
                          ),
                        ),
                      ),
                  ],
                ),
                if (args.isNotEmpty)
                  Text(
                    args,
                    style: const TextStyle(
                      color: AppTheme.textMuted,
                      fontSize: 10,
                      fontFamily: 'monospace',
                    ),
                  ),
                if (trace.result.isNotEmpty)
                  Text(
                    '\u2192 ${trace.result}',
                    style: TextStyle(
                      color: AppTheme.savings.withValues(alpha: 0.9),
                      fontSize: 10,
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
