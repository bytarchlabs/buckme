import 'package:flutter/material.dart';
import 'package:buckme_savings/theme/app_theme.dart';
import 'package:buckme_savings/services/ai_service.dart';
import 'package:buckme_savings/services/voice_service.dart';
import 'package:buckme_savings/widgets/app_toast.dart';

class _Message {
  final String text;
  final bool fromUser;
  final bool error;
  final List<ToolTrace> tools;
  final double? confidence;
  final bool streaming;
  const _Message(
    this.text,
    this.fromUser, {
    this.error = false,
    this.tools = const [],
    this.confidence,
    this.streaming = false,
  });
}

/// Chat with the configured BytArch model about your local savings data.
class AskBuckScreen extends StatefulWidget {
  const AskBuckScreen({super.key});

  @override
  State<AskBuckScreen> createState() => _AskBuckScreenState();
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

class _AskBuckScreenState extends State<AskBuckScreen> {
  final _controller = TextEditingController();
  final _scroll = ScrollController();
  final List<_Message> _messages = [
    const _Message('Hey! I\'m BuckMe. Ask me about your spending, savings or goals.', false),
  ];
  final List<Map<String, String>> _history = [];
  bool _thinking = false;
  bool _recording = false;

  Future<void> _toggleMic() async {
    if (_thinking) return;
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
    setState(() => _thinking = true);
    try {
      final text = await VoiceService.instance.stopAndTranscribe();
      if (!mounted) return;
      setState(() => _thinking = false);
      if (text == null || text.isEmpty) {
        AppToast.info(context, 'Did not catch that. Try again or type it.');
        return;
      }
      _controller.text = text;
      await _send(text);
    } catch (e) {
      if (!mounted) return;
      setState(() => _thinking = false);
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
  void dispose() {
    _controller.dispose();
    _scroll.dispose();
    super.dispose();
  }

  Future<void> _send([String? text]) async {
    final question = (text ?? _controller.text).trim();
    if (question.isEmpty || _thinking) return;
    _controller.clear();
    setState(() {
      _messages.add(_Message(question, true));
      _thinking = true;
    });
    _scrollToEnd();

    // The streaming reply replaces the "thinking" row once the first snapshot
    // arrives, then keeps updating in place as text/tool steps stream in.
    try {
      await for (final snap in AiService.askStream(
        question,
        history: List.from(_history),
      )) {
        if (!mounted) return;
        setState(() {
          _thinking = false;
          final hasPartial = _messages.isNotEmpty && _messages.last.streaming;
          if (hasPartial) {
            _messages[_messages.length - 1] = _Message(
              snap.text,
              false,
              tools: snap.tools,
              confidence: snap.confidence,
              streaming: true,
            );
          } else {
            _messages.add(_Message(
              snap.text,
              false,
              tools: snap.tools,
              confidence: snap.confidence,
              streaming: true,
            ));
          }
        });
        _scrollToEnd();
      }
      if (!mounted) return;
      setState(() {
        if (_messages.isNotEmpty) {
          final last = _messages.last;
          _messages[_messages.length - 1] = _Message(
            last.text,
            last.fromUser,
            tools: last.tools,
            confidence: last.confidence,
          );
        }
        _history.add({'role': 'user', 'content': question});
        _history.add({'role': 'assistant', 'content': _messages.last.text});
        _thinking = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        // Drop a partial streaming bubble, if one was created.
        if (_messages.isNotEmpty && _messages.last.streaming) {
          _messages.removeLast();
        }
        _messages.add(_Message(
          e.toString().replaceFirst('Exception: ', ''),
          false,
          error: true,
        ));
        _thinking = false;
      });
    }
    _scrollToEnd();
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

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppTheme.bg,
      body: SafeArea(
        child: Column(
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
                itemCount: _messages.length + (_thinking ? 1 : 0),
                itemBuilder: (_, i) {
                  if (i == _messages.length) {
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
                  final m = _messages[i];
                  final bubble = Container(
                    margin: const EdgeInsets.only(bottom: 12),
                    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
                    constraints: BoxConstraints(maxWidth: MediaQuery.of(context).size.width * 0.82),
                    decoration: BoxDecoration(
                      color: m.fromUser
                          ? AppTheme.primary
                          : m.error
                              ? const Color(0x33FF5252)
                              : AppTheme.card,
                      borderRadius: BorderRadius.only(
                        topLeft: Radius.circular(m.fromUser ? 16 : 4),
                        topRight: Radius.circular(m.fromUser ? 4 : 16),
                        bottomLeft: const Radius.circular(16),
                        bottomRight: const Radius.circular(16),
                      ),
                    ),
                    child: Text(
                      m.text,
                      style: const TextStyle(color: AppTheme.textDark, fontSize: 14, height: 1.4),
                    ),
                  );
                  if (m.fromUser) {
                    return Align(alignment: Alignment.centerRight, child: bubble);
                  }
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      if (m.tools.isNotEmpty) ...[
                        _ToolTraceList(tools: m.tools),
                        const SizedBox(height: 6),
                      ],
                      Align(alignment: Alignment.centerLeft, child: bubble),
                      if (m.confidence != null)
                        Padding(
                          padding: const EdgeInsets.only(bottom: 8),
                          child: Text(
                            'confidence ${(m.confidence! * 100).toStringAsFixed(0)}%',
                            style: const TextStyle(
                              color: AppTheme.textMuted, fontSize: 10),
                          ),
                        ),
                    ],
                  );
                },
              ),
            ),
            if (_messages.length <= 1)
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
                        onPressed: () => _send(s),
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
                      decoration: InputDecoration(
                        hintText: 'Ask about your money…',
                        hintStyle: const TextStyle(color: AppTheme.textMuted),
                        filled: true,
                        fillColor: AppTheme.card,
                        border: const OutlineInputBorder(borderRadius: BorderRadius.all(Radius.circular(22)), borderSide: BorderSide.none),
                        contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  IconButton(
                    tooltip: _recording ? 'Stop and transcribe' : 'Voice input',
                    onPressed: _thinking ? null : _toggleMic,
                    icon: Icon(
                      _recording ? Icons.stop_circle : Icons.mic_none,
                      color: _recording ? AppTheme.warning : AppTheme.primary,
                    ),
                  ),
                  IconButton(
                    onPressed: _thinking ? null : () => _send(),
                    icon: const Icon(Icons.send, color: AppTheme.primary),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
