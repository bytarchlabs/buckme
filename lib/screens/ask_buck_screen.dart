import 'package:flutter/material.dart';
import 'package:gpt_markdown/gpt_markdown.dart';
import 'package:url_launcher/url_launcher.dart';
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

/// Blinking block cursor shown while a reply streams in.
class _TypingCursor extends StatefulWidget {
  const _TypingCursor();

  @override
  State<_TypingCursor> createState() => _TypingCursorState();
}

class _TypingCursorState extends State<_TypingCursor>
    with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 900),
  )..repeat(reverse: true);

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return FadeTransition(
      opacity: _c,
      child: Container(
        width: 7,
        height: 15,
        decoration: BoxDecoration(
          color: AppTheme.primary,
          borderRadius: BorderRadius.circular(2),
        ),
      ),
    );
  }
}

class _AskBuckScreenState extends State<AskBuckScreen> with WidgetsBindingObserver {
  final _controller = TextEditingController();
  final _scroll = ScrollController();
  final ChatStore _store = ChatStore.instance;
  final FocusNode _inputFocus = FocusNode();
  bool _recording = false;
  bool _useTools = true; // mirrors EdgeChatService.useTools (persisted)
  bool _modelInstalled = false;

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
    EdgeChatService.instance.ensureLoaded().then((_) async {
      if (!mounted) return;
      setState(() => _useTools = EdgeChatService.instance.useTools);
      await _refreshModelInstalled();
    });
    _store.setScreenVisible(true);
    _store.setAppResumed(true);
  }

  @override
  void dispose() {
    _store.setScreenVisible(false);
    WidgetsBinding.instance.removeObserver(this);
    _controller.dispose();
    _inputFocus.dispose();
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
    await _store.send(question, useTools: _useTools);
  }

  Future<void> _refreshModelInstalled() async {
    final m = EdgeChatService.instance.selectedModel;
    final installed = m == null ? false : await EdgeChatService.instance.isInstalled(m);
    if (!mounted) return;
    if (installed != _modelInstalled) {
      setState(() => _modelInstalled = installed);
    }
  }

  Future<void> _openModelPicker() async {
    await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => const ChatModelPickerSheet(),
    );
    if (mounted) {
      await _refreshModelInstalled();
      setState(() {});
    }
  }

  Future<void> _clearChat() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: AppTheme.card,
        title: const Text('Clear chat?',
            style: TextStyle(color: AppTheme.textDark, fontSize: 17)),
        content: const Text('This deletes the conversation. BuckMe will start fresh.',
            style: TextStyle(color: AppTheme.textMuted, fontSize: 13)),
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
      body: Column(
        children: [
          _buildTopBar(),
          Expanded(
            child: ListenableBuilder(
              listenable: _store,
              builder: (context, _) {
                final messages = _store.messages;
                _scrollToEnd();
                if (messages.length <= 1 && !_store.busy) {
                  return _buildWelcome();
                }
                return ListView.builder(
                  controller: _scroll,
                  padding: const EdgeInsets.fromLTRB(16, 16, 16, 24),
                  itemCount: messages.length + (_store.busy ? 1 : 0),
                  itemBuilder: (_, i) => _buildItem(i, messages),
                );
              },
            ),
          ),
          _buildComposer(),
        ],
      ),
    );
  }

  Widget _buildTopBar() {
    return Container(
      decoration: const BoxDecoration(
        color: AppTheme.bg,
        border: Border(bottom: BorderSide(color: Color(0x14FFFFFF))),
      ),
      child: SafeArea(
        bottom: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(8, 6, 8, 8),
          child: Row(
            children: [
              IconButton(
                onPressed: () => Navigator.pop(context),
                icon: const Icon(Icons.arrow_back_ios_new,
                    color: AppTheme.textDark, size: 20),
              ),
              Container(
                width: 34,
                height: 34,
                decoration: BoxDecoration(
                  gradient: const LinearGradient(
                    colors: [Color(0xFF9333EA), Color(0xFF6B21A8)],
                  ),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: const Icon(Icons.auto_awesome,
                    color: Colors.white, size: 18),
              ),
              const SizedBox(width: 10),
              const Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('BuckMe',
                        style: TextStyle(
                            fontSize: 17,
                            fontWeight: FontWeight.bold,
                            color: AppTheme.textDark)),
                    Text('AI savings coach',
                        style: TextStyle(fontSize: 11, color: AppTheme.textMuted)),
                  ],
                ),
              ),
              // Tools toggle
              InkWell(
                onTap: () async {
                  final value = !_useTools;
                  setState(() => _useTools = value);
                  await EdgeChatService.instance.setUseTools(value);
                },
                borderRadius: BorderRadius.circular(20),
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
                  decoration: BoxDecoration(
                    color: _useTools
                        ? AppTheme.primary.withValues(alpha: 0.18)
                        : AppTheme.card,
                    borderRadius: BorderRadius.circular(20),
                    border: Border.all(
                      color: _useTools
                          ? AppTheme.primary.withValues(alpha: 0.6)
                          : AppTheme.locked,
                    ),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        _useTools ? Icons.build_circle_outlined : Icons.chat_bubble_outline,
                        size: 14,
                        color: _useTools ? AppTheme.primary : AppTheme.textMuted,
                      ),
                      const SizedBox(width: 5),
                      Text(
                        _useTools ? 'Tools on' : 'Chat only',
                        style: TextStyle(
                          color: _useTools ? AppTheme.primary : AppTheme.textMuted,
                          fontSize: 11,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(width: 2),
              IconButton(
                tooltip: 'Clear chat',
                onPressed: _store.hasConversation && !_store.busy ? _clearChat : null,
                icon: const Icon(Icons.delete_sweep_outlined,
                    color: AppTheme.textMuted, size: 19),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildWelcome() {
    return SingleChildScrollView(
      padding: const EdgeInsets.symmetric(horizontal: 28, vertical: 24),
      child: ConstrainedBox(
        constraints: BoxConstraints(
          minHeight: MediaQuery.of(context).size.height * 0.55,
        ),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Container(
              width: 64,
              height: 64,
              decoration: BoxDecoration(
                gradient: const LinearGradient(
                  colors: [Color(0xFF9333EA), Color(0xFF6B21A8)],
                ),
                borderRadius: BorderRadius.circular(18),
              ),
              child: const Icon(Icons.auto_awesome, color: Colors.white, size: 30),
            ),
            const SizedBox(height: 18),
            const Text(
              'Hey, I\'m BuckMe.',
              style: TextStyle(
                  color: AppTheme.textDark,
                  fontSize: 22,
                  fontWeight: FontWeight.bold),
            ),
            const SizedBox(height: 8),
            const Text(
              'Your private savings coach. Ask me about your spending,\n'
              'savings, goals — or just chat.',
              textAlign: TextAlign.center,
              style: TextStyle(
                  color: AppTheme.textMuted, fontSize: 13, height: 1.5),
            ),
            const SizedBox(height: 26),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              alignment: WrapAlignment.center,
              children: _suggestions
                  .map((s) => ActionChip(
                        label: Text(s,
                            style: const TextStyle(
                                color: AppTheme.textDark, fontSize: 12)),
                        backgroundColor: AppTheme.card,
                        side: BorderSide(
                            color: AppTheme.primary.withValues(alpha: 0.25)),
                        onPressed: () => _send(s),
                      ))
                  .toList(),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildItem(int i, List<ChatMessage> messages) {
    if (i == messages.length) {
      return const Padding(
        padding: EdgeInsets.symmetric(vertical: 18),
        child: Row(
          children: [
            SizedBox(
                width: 18,
                height: 18,
                child: CircularProgressIndicator(
                    strokeWidth: 2, color: AppTheme.primary)),
            SizedBox(width: 12),
            Text('BuckMe is thinking…',
                style: TextStyle(color: AppTheme.textMuted, fontSize: 12)),
          ],
        ),
      );
    }
    final m = messages[i];
    if (m.fromUser) {
      return Align(
        alignment: Alignment.centerRight,
        child: Container(
          margin: const EdgeInsets.only(bottom: 18),
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 11),
          constraints:
              BoxConstraints(maxWidth: MediaQuery.of(context).size.width * 0.82),
          decoration: BoxDecoration(
            color: AppTheme.primary,
            borderRadius: const BorderRadius.only(
              topLeft: Radius.circular(18),
              topRight: Radius.circular(18),
              bottomLeft: Radius.circular(18),
              bottomRight: Radius.circular(4),
            ),
          ),
          child: Text(m.text,
              style: const TextStyle(
                  color: AppTheme.textDark, fontSize: 14, height: 1.45)),
        ),
      );
    }
    final isStreamingLast = _store.busy && i == messages.length - 1;
    return Padding(
      padding: const EdgeInsets.only(bottom: 18),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: 28,
            height: 28,
            decoration: BoxDecoration(
              gradient: const LinearGradient(
                colors: [Color(0xFF9333EA), Color(0xFF6B21A8)],
              ),
              borderRadius: BorderRadius.circular(9),
            ),
            child: const Icon(Icons.auto_awesome, color: Colors.white, size: 15),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (m.tools.isNotEmpty) ...[
                  _ToolTraceList(tools: m.tools),
                  const SizedBox(height: 8),
                ],
                if (m.text.isNotEmpty)
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(
                        child: GptMarkdown(
                          m.text,
                          isStreaming: isStreamingLast,
                          style: const TextStyle(
                              color: AppTheme.textDark, fontSize: 14, height: 1.5),
                          onLinkTap: (url, title) => _openLink(url),
                        ),
                      ),
                      if (isStreamingLast)
                        const Padding(
                          padding: EdgeInsets.only(left: 2, top: 2),
                          child: _TypingCursor(),
                        ),
                    ],
                  ),
                if (isStreamingLast && m.text.isEmpty)
                  const Padding(
                    padding: EdgeInsets.symmetric(vertical: 4),
                    child: Row(
                      children: [
                        SizedBox(
                            width: 14,
                            height: 14,
                            child: CircularProgressIndicator(
                                strokeWidth: 2, color: AppTheme.primary)),
                        SizedBox(width: 10),
                        Text('Thinking…',
                            style: const TextStyle(
                                color: AppTheme.textMuted, fontSize: 12)),
                      ],
                    ),
                  ),
                if (m.confidence != null && !isStreamingLast)
                  Padding(
                    padding: const EdgeInsets.only(top: 6),
                    child: Text(
                      'confidence ${(m.confidence! * 100).toStringAsFixed(0)}%',
                      style: const TextStyle(
                          color: AppTheme.textMuted, fontSize: 10),
                    ),
                  ),
                if (m.needsModel && !isStreamingLast)
                  Padding(
                    padding: const EdgeInsets.only(top: 8),
                    child: OutlinedButton.icon(
                      onPressed: _openModelPicker,
                      icon: const Icon(Icons.download, size: 16),
                      label: const Text('Download a chat model'),
                      style: OutlinedButton.styleFrom(
                        foregroundColor: AppTheme.primary,
                        side: BorderSide(
                            color: AppTheme.primary.withValues(alpha: 0.5)),
                        padding: const EdgeInsets.symmetric(
                            horizontal: 12, vertical: 8),
                        minimumSize: const Size(0, 34),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Future<void> _openLink(String url) async {
    final uri = Uri.tryParse(url);
    if (uri == null) return;
    try {
      await launchUrl(uri, mode: LaunchMode.externalApplication);
    } catch (_) {}
  }

  Widget _buildComposer() {
    return Container(
      decoration: const BoxDecoration(
        color: AppTheme.bg,
        border: Border(top: BorderSide(color: Color(0x14FFFFFF))),
      ),
      // Scaffold already resizes for the keyboard; adding viewInsets here
      // double-counts and squeezes the message list to zero height.
      padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
      child: SafeArea(
        top: false,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            // Model selector + mode hint row
            Row(
              children: [
                InkWell(
                  onTap: _openModelPicker,
                  borderRadius: BorderRadius.circular(16),
                  child: Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                    decoration: BoxDecoration(
                      color: AppTheme.card,
                      borderRadius: BorderRadius.circular(16),
                      border: Border.all(
                          color: AppTheme.primary.withValues(alpha: 0.3)),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          _modelInstalled
                              ? Icons.smart_toy_outlined
                              : Icons.download_for_offline_outlined,
                          size: 13,
                          color: _modelInstalled
                              ? AppTheme.primary
                              : AppTheme.warning,
                        ),
                        const SizedBox(width: 5),
                        Text(
                          !_modelInstalled
                              ? (EdgeChatService.instance.selectedModel == null
                                  ? 'Download chat model'
                                  : '${EdgeChatService.instance.selectedModel!.displayName} · not downloaded')
                              : EdgeChatService.instance.selectedModel!.displayName,
                          style: TextStyle(
                              color: _modelInstalled
                                  ? AppTheme.primary
                                  : AppTheme.warning,
                              fontSize: 11),
                        ),
                        const Icon(Icons.expand_more,
                            size: 13, color: AppTheme.textMuted),
                      ],
                    ),
                  ),
                ),
                const Spacer(),
                Text(
                  _useTools ? 'Tools on · data-aware' : 'Chat only · no data',
                  style: const TextStyle(
                      color: AppTheme.textMuted, fontSize: 10),
                ),
              ],
            ),
            // Context meter: shown once a chat model session exists. When the
            // window fills up, the user can compact before history is dropped.
            ListenableBuilder(
              listenable: _store,
              builder: (context, _) {
                final used = _store.contextUsed;
                if (used == null) return const SizedBox.shrink();
                final pct = (used * 100).clamp(0, 100).round();
                final full = _store.shouldOfferCompaction;
                return Padding(
                  padding: const EdgeInsets.only(top: 6),
                  child: Row(
                    children: [
                      Expanded(
                        child: ClipRRect(
                          borderRadius: BorderRadius.circular(3),
                          child: LinearProgressIndicator(
                            value: used,
                            minHeight: 5,
                            color: full ? AppTheme.warning : AppTheme.primary,
                            backgroundColor: AppTheme.locked,
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Text('$pct%',
                          style: TextStyle(
                              color: full
                                  ? AppTheme.warning
                                  : AppTheme.textMuted,
                              fontSize: 10)),
                      const SizedBox(width: 6),
                      if (_store.compacting)
                        const SizedBox(
                          width: 12,
                          height: 12,
                          child: CircularProgressIndicator(
                              strokeWidth: 2, color: AppTheme.primary),
                        )
                      else
                        InkWell(
                          onTap: _store.busy || _store.compacting
                              ? null
                              : () => _store.compactNow(),
                          borderRadius: BorderRadius.circular(10),
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                                horizontal: 8, vertical: 3),
                            decoration: BoxDecoration(
                              color: (full
                                      ? AppTheme.warning
                                      : AppTheme.primary)
                                  .withValues(alpha: 0.12),
                              borderRadius: BorderRadius.circular(10),
                            ),
                            child: Text(
                              'Compact',
                              style: TextStyle(
                                  color: full
                                      ? AppTheme.warning
                                      : AppTheme.primary,
                                  fontSize: 10,
                                  fontWeight: FontWeight.w600),
                            ),
                          ),
                        ),
                      const SizedBox(width: 6),
                      InkWell(
                        onTap: () =>
                            _store.setAutoCompact(!_store.autoCompact),
                        borderRadius: BorderRadius.circular(10),
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 8, vertical: 3),
                          decoration: BoxDecoration(
                            color: (_store.autoCompact
                                    ? AppTheme.savings
                                    : AppTheme.textMuted)
                                .withValues(alpha: 0.12),
                            borderRadius: BorderRadius.circular(10),
                          ),
                          child: Text(
                            _store.autoCompact ? 'Auto' : 'Manual',
                            style: TextStyle(
                                color: _store.autoCompact
                                    ? AppTheme.savings
                                    : AppTheme.textMuted,
                                fontSize: 10,
                                fontWeight: FontWeight.w600),
                          ),
                        ),
                      ),
                    ],
                  ),
                );
              },
            ),
            const SizedBox(height: 8),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 10),
              decoration: BoxDecoration(
                color: AppTheme.card,
                borderRadius: BorderRadius.circular(24),
                border: Border.all(color: AppTheme.locked),
              ),
              child: Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: _controller,
                      focusNode: _inputFocus,
                      style: const TextStyle(color: AppTheme.textDark, fontSize: 14),
                      textInputAction: TextInputAction.send,
                      onSubmitted: (_) => _send(),
                      maxLines: 4,
                      minLines: 1,
                      decoration: const InputDecoration(
                        hintText: 'Message BuckMe…',
                        hintStyle: TextStyle(color: AppTheme.textMuted),
                        border: InputBorder.none,
                      ),
                    ),
                  ),
                  IconButton(
                    tooltip: _recording ? 'Stop and transcribe' : 'Voice input',
                    onPressed: _store.busy ? null : _toggleMic,
                    icon: Icon(
                      _recording ? Icons.stop_circle : Icons.mic_none,
                      color: _recording ? AppTheme.warning : AppTheme.textMuted,
                    ),
                  ),
                  Container(
                    width: 34,
                    height: 34,
                    decoration: BoxDecoration(
                      color: _store.busy
                          ? AppTheme.locked
                          : AppTheme.primary,
                      borderRadius: BorderRadius.circular(17),
                    ),
                    child: IconButton(
                      onPressed: _store.busy ? null : () => _send(),
                      icon: const Icon(Icons.arrow_upward,
                          color: Colors.white, size: 18),
                    ),
                  ),
                ],
              ),
            ),
          ],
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
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
      decoration: BoxDecoration(
        color: AppTheme.card,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: AppTheme.primary.withValues(alpha: 0.22)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.build_circle_outlined,
                  size: 12, color: AppTheme.primary.withValues(alpha: 0.9)),
              const SizedBox(width: 5),
              Text(
                tools.length == 1 ? '1 tool call' : '${tools.length} tool calls',
                style: TextStyle(
                  color: AppTheme.primary.withValues(alpha: 0.9),
                  fontSize: 10,
                  fontWeight: FontWeight.w600,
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
      padding: const EdgeInsets.only(bottom: 3),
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
                        fontFamily: 'monospace'),
                  ),
                if (trace.result.isNotEmpty)
                  Text(
                    '→ ${trace.result}',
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
