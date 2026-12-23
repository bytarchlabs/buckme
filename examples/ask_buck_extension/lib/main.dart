// Ask BuckMe, the AI savings coach rebuilt as an extension.
//
// This UI was formerly the app's built-in Ask Buck screen and now lives
// only here, in interpreted Dart, wired to the user's local chat model
// through the host's `ai` surface: a question goes to `hostAiChat` and the
// model's answer comes back. The model runs entirely on the phone.
//
// The old screen's voice input, model picker, streaming cursor, tool
// traces and markdown renderer rely on host services that are not part of
// the extension surface yet, so this port is a clean text chat. The chat
// history is kept in the extension's own storage and can be cleared.
//
// AppTheme is not bridged, so the app colors are inlined as constants.

import 'package:flutter/material.dart';

import 'ext_api.dart';

void main() {}

Widget build(BuildContext context) => const AskBuckScreen();

// The app's theme colors (lib/theme/app_theme.dart), inlined. AppTheme is
// not available to extensions.
const Color kPrimaryDark = Color(0xFF6B21A8);
const Color kPrimary = Color(0xFF9333EA);
const Color kBg = Color(0xFF000000);
const Color kCard = Color(0xFF1A1025);
const Color kLocked = Color(0xFF3A3A3C);
const Color kTextDark = Color(0xFFF2F2F7);
const Color kTextMuted = Color(0xFF98989D);
const Color kWarning = Color(0xFFFF9500);

const String _historyKey = 'chat_history';

const List<String> _suggestions = [
  'How much did I spend this month?',
  'Can I afford a \$500 trip?',
  'Where can I cut back?',
  'How long until my goal?',
];

class AskBuckScreen extends StatefulWidget {
  const AskBuckScreen({super.key});

  @override
  State<AskBuckScreen> createState() => _AskBuckScreenState();
}

class _AskBuckScreenState extends State<AskBuckScreen> {
  final _controller = TextEditingController();
  final _scroll = ScrollController();
  final _focus = FocusNode();
  // One entry per message: [fromUser, text].
  List<List<String>> _messages = [];
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _loadHistory();
  }

  @override
  void dispose() {
    _controller.dispose();
    _scroll.dispose();
    _focus.dispose();
    super.dispose();
  }

  Future<void> _loadHistory() async {
    try {
      final raw = await hostStorageGet(_historyKey);
      if (raw.isEmpty) return;
      final decoded = hostJsonDecode(raw);
      if (decoded is List) {
        setState(() {
          _messages = [
            for (final e in decoded)
              if (e is List && e.length == 2)
                [e[0].toString(), e[1].toString()],
          ];
        });
      }
    } catch (_) {}
  }

  Future<void> _saveHistory() async {
    try {
      await hostStorageSet(_historyKey, hostJsonEncode(_messages));
    } catch (_) {}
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

  Future<void> _send([String? text]) async {
    final question = (text ?? _controller.text).trim();
    if (question.isEmpty || _busy) return;
    _controller.clear();
    setState(() {
      _messages.add(['true', question]);
      _busy = true;
    });
    _scrollToEnd();
    String answer;
    try {
      answer = await hostAiChat(question);
    } catch (e) {
      answer = e.toString().replaceFirst('Exception: ', '');
    }
    if (!mounted) return;
    setState(() {
      _messages.add(['false', answer]);
      _busy = false;
    });
    _scrollToEnd();
    await _saveHistory();
  }

  Future<void> _clearChat() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: kCard,
        title: const Text('Clear chat?',
            style: TextStyle(color: kTextDark, fontSize: 17)),
        content: const Text('This deletes the conversation. BuckMe will start fresh.',
            style: TextStyle(color: kTextMuted, fontSize: 13)),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child:
                const Text('Cancel', style: TextStyle(color: kTextMuted)),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Clear', style: TextStyle(color: kWarning)),
          ),
        ],
      ),
    );
    if (ok != true) return;
    setState(() => _messages = []);
    await _saveHistory();
    _toast('Chat cleared');
  }

  void _toast(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(message)));
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: kBg,
      body: Column(
        children: [
          _buildTopBar(),
          Expanded(
            child: _messages.isEmpty && !_busy
                ? _buildWelcome()
                : ListView.builder(
                    controller: _scroll,
                    padding: const EdgeInsets.fromLTRB(16, 16, 16, 24),
                    itemCount: _messages.length + (_busy ? 1 : 0),
                    itemBuilder: (_, i) => _buildItem(i),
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
        color: kBg,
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
                    color: kTextDark, size: 20),
              ),
              Container(
                width: 34,
                height: 34,
                decoration: BoxDecoration(
                  gradient: const LinearGradient(
                    colors: [kPrimary, kPrimaryDark],
                  ),
                  borderRadius: BorderRadius.circular(10),
                ),
                child:
                    const Icon(Icons.auto_awesome, color: Colors.white, size: 18),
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
                            color: kTextDark)),
                    Text('AI savings coach',
                        style: TextStyle(
                            fontSize: 11, color: kTextMuted)),
                  ],
                ),
              ),
              IconButton(
                tooltip: 'Clear chat',
                onPressed: _messages.isNotEmpty && !_busy ? _clearChat : null,
                icon: const Icon(Icons.delete_sweep_outlined,
                    color: kTextMuted, size: 19),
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
                  colors: [kPrimary, kPrimaryDark],
                ),
                borderRadius: BorderRadius.circular(18),
              ),
              child:
                  const Icon(Icons.auto_awesome, color: Colors.white, size: 30),
            ),
            const SizedBox(height: 18),
            const Text(
              "Hey, I'm BuckMe.",
              style: TextStyle(
                  color: kTextDark,
                  fontSize: 22,
                  fontWeight: FontWeight.bold),
            ),
            const SizedBox(height: 8),
            const Text(
              'Your private savings coach. Ask me about your spending,\n'
              'savings, goals — or just chat.',
              textAlign: TextAlign.center,
              style: TextStyle(color: kTextMuted, fontSize: 13, height: 1.5),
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
                                color: kTextDark, fontSize: 12)),
                        backgroundColor: kCard,
                        side: BorderSide(
                            color: kPrimary.withValues(alpha: 0.25)),
                        onPressed: () => _send(s),
                      ))
                  .toList(),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildItem(int i) {
    if (i == _messages.length) {
      return const Padding(
        padding: EdgeInsets.symmetric(vertical: 18),
        child: Row(
          children: [
            SizedBox(
                width: 18,
                height: 18,
                child: CircularProgressIndicator(strokeWidth: 2)),
            SizedBox(width: 12),
            Text('BuckMe is thinking…',
                style: TextStyle(color: kTextMuted, fontSize: 12)),
          ],
        ),
      );
    }
    final m = _messages[i];
    final fromUser = m[0] == 'true';
    if (fromUser) {
      return Align(
        alignment: Alignment.centerRight,
        child: Container(
          margin: const EdgeInsets.only(bottom: 18),
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 11),
          constraints: BoxConstraints(
              maxWidth: MediaQuery.of(context).size.width * 0.82),
          decoration: BoxDecoration(
            color: kPrimary,
            borderRadius: const BorderRadius.only(
              topLeft: Radius.circular(18),
              topRight: Radius.circular(18),
              bottomLeft: Radius.circular(18),
              bottomRight: Radius.circular(4),
            ),
          ),
          child: Text(m[1],
              style: const TextStyle(
                  color: kTextDark, fontSize: 14, height: 1.45)),
        ),
      );
    }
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
                colors: [kPrimary, kPrimaryDark],
              ),
              borderRadius: BorderRadius.circular(9),
            ),
            child:
                const Icon(Icons.auto_awesome, color: Colors.white, size: 15),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Text(m[1],
                style:
                    const TextStyle(color: kTextDark, fontSize: 14, height: 1.5)),
          ),
        ],
      ),
    );
  }

  Widget _buildComposer() {
    return Container(
      decoration: const BoxDecoration(
        color: kBg,
        border: Border(top: BorderSide(color: Color(0x14FFFFFF))),
      ),
      padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
      child: SafeArea(
        top: false,
        child: Row(
          children: [
            Expanded(
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 10),
                decoration: BoxDecoration(
                  color: kCard,
                  borderRadius: BorderRadius.circular(24),
                  border: Border.all(color: kLocked),
                ),
                child: TextField(
                  controller: _controller,
                  focusNode: _focus,
                  style: const TextStyle(color: kTextDark, fontSize: 14),
                  textInputAction: TextInputAction.send,
                  onSubmitted: (_) => _send(),
                  maxLines: 4,
                  minLines: 1,
                  decoration: const InputDecoration(
                    hintText: 'Message BuckMe…',
                    hintStyle: TextStyle(color: kTextMuted),
                    border: InputBorder.none,
                  ),
                ),
              ),
            ),
            const SizedBox(width: 8),
            Container(
              width: 34,
              height: 34,
              decoration: BoxDecoration(
                color: _busy ? kLocked : kPrimary,
                borderRadius: BorderRadius.circular(17),
              ),
              child: IconButton(
                onPressed: _busy ? null : () => _send(),
                icon: const Icon(Icons.arrow_upward,
                    color: Colors.white, size: 18),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
