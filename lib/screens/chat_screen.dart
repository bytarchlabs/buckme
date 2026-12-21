import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import 'package:buckme_savings/data/app_data.dart';
import 'package:buckme_savings/models/message.dart';
import 'package:buckme_savings/services/friend_service.dart';
import 'package:buckme_savings/theme/app_theme.dart';
import 'package:buckme_savings/widgets/user_avatar.dart';

/// One-to-one private chat with a friend.
///
/// Messages go straight over the peer connection when the friend is online
/// and stay queued (Pending) until they reconnect, never through the relay.
class ChatScreen extends StatefulWidget {
  const ChatScreen({
    super.key,
    required this.peerId,
    this.friendName = '',
    this.friendHandle = '',
  });

  final String peerId;
  final String friendName;
  final String friendHandle;

  @override
  State<ChatScreen> createState() => _ChatScreenState();
}

class _ChatScreenState extends State<ChatScreen> {
  final _controller = TextEditingController();
  final _scroll = ScrollController();
  final List<StreamSubscription<DirectMessage>> _subs = [];
  bool _sending = false;

  @override
  void initState() {
    super.initState();
    final svc = FriendService.instance;
    _subs.add(svc.incomingMessages.listen((m) {
      if (!mounted || m.peerId != widget.peerId) return;
      unawaited(AppData.instance.markThreadRead(widget.peerId));
      setState(() {});
      _scrollToBottom();
    }));
    // Opening the thread reads it.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      unawaited(AppData.instance.markThreadRead(widget.peerId));
      _scrollToBottom();
    });
  }

  @override
  void dispose() {
    for (final s in _subs) {
      s.cancel();
    }
    _controller.dispose();
    _scroll.dispose();
    super.dispose();
  }

  void _scrollToBottom() {
    if (!_scroll.hasClients) return;
    _scroll.jumpTo(0);
  }

  Future<void> _send() async {
    final text = _controller.text.trim();
    if (text.isEmpty || _sending) return;
    setState(() => _sending = true);
    _controller.clear();
    await FriendService.instance.sendMessage(widget.peerId, text);
    if (!mounted) return;
    setState(() => _sending = false);
    _scrollToBottom();
  }

  String _title(AppData data) {
    final given = widget.friendName.trim();
    if (given.isNotEmpty) return given;
    for (final f in data.friends) {
      if (f.peerId == widget.peerId) return f.displayName;
    }
    return widget.friendHandle.trim().isEmpty
        ? 'Friend'
        : widget.friendHandle.trim();
  }

  @override
  Widget build(BuildContext context) {
    final data = context.watch<AppData>();
    final title = _title(data);
    if (widget.peerId.trim().isEmpty) {
      return Scaffold(
        backgroundColor: AppTheme.bg,
        appBar: AppBar(
          backgroundColor: AppTheme.bg,
          elevation: 0,
          scrolledUnderElevation: 0,
          foregroundColor: AppTheme.textDark,
          title: const Text('Chat',
              style: TextStyle(
                  color: AppTheme.textDark,
                  fontSize: 17,
                  fontWeight: FontWeight.w800)),
        ),
        body: const Center(
          child: Padding(
            padding: EdgeInsets.all(32),
            child: Text(
              'Pick a friend to message.',
              textAlign: TextAlign.center,
              style: TextStyle(color: AppTheme.textMuted, fontSize: 13),
            ),
          ),
        ),
      );
    }
    final messages = data.conversationWith(widget.peerId);
    final online =
        FriendService.instance.presenceOf(widget.peerId)?.online ?? false;
    return Scaffold(
      backgroundColor: AppTheme.bg,
      appBar: AppBar(
        backgroundColor: AppTheme.bg,
        elevation: 0,
        scrolledUnderElevation: 0,
        foregroundColor: AppTheme.textDark,
        titleSpacing: 0,
        title: Row(
          children: [
            UserAvatar(name: title, size: 34),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      color: AppTheme.textDark,
                      fontSize: 15,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                  Text(
                    online ? 'Online' : 'Offline · sends when they connect',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: online
                          ? const Color(0xFF22C55E)
                          : AppTheme.textMuted,
                      fontSize: 10.5,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
      body: SafeArea(
        top: false,
        child: Column(
          children: [
            Expanded(
              child: messages.isEmpty
                  ? _empty(title)
                  : ListView.builder(
                      controller: _scroll,
                      reverse: true,
                      padding: const EdgeInsets.fromLTRB(12, 8, 12, 8),
                      itemCount: messages.length,
                      itemBuilder: (context, i) {
                        final m = messages[i];
                        return _Bubble(message: m);
                      },
                    ),
            ),
            _composer(),
          ],
        ),
      ),
    );
  }

  Widget _empty(String title) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            UserAvatar(name: title, size: 64),
            const SizedBox(height: 12),
            Text(
              'Say hi to $title',
              style: const TextStyle(
                color: AppTheme.textDark,
                fontSize: 16,
                fontWeight: FontWeight.w700,
              ),
            ),
            const SizedBox(height: 6),
            const Text(
              'Messages are private between you two. They wait here until '
              'your friend connects.',
              textAlign: TextAlign.center,
              style: TextStyle(color: AppTheme.textMuted, fontSize: 12),
            ),
          ],
        ),
      ),
    );
  }

  Widget _composer() {
    return Container(
      padding: const EdgeInsets.fromLTRB(10, 6, 8, 8),
      decoration: BoxDecoration(
        color: AppTheme.card.withValues(alpha: 0.6),
        border: Border(
          top: BorderSide(color: Colors.white.withValues(alpha: 0.06)),
        ),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          Expanded(
            child: TextField(
              controller: _controller,
              minLines: 1,
              maxLines: 5,
              maxLength: DirectMessage.maxLength,
              textCapitalization: TextCapitalization.sentences,
              style: const TextStyle(color: AppTheme.textDark, fontSize: 14),
              decoration: InputDecoration(
                counterText: '',
                hintText: 'Message…',
                hintStyle: const TextStyle(color: AppTheme.textMuted),
                filled: true,
                fillColor: AppTheme.bg,
                contentPadding:
                    const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(22),
                  borderSide: BorderSide.none,
                ),
              ),
              onSubmitted: (_) => _send(),
            ),
          ),
          const SizedBox(width: 6),
          IconButton(
            onPressed: _sending ? null : _send,
            tooltip: 'Send',
            icon: _sending
                ? const SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Icon(Icons.send_rounded, color: AppTheme.primary),
          ),
        ],
      ),
    );
  }
}

class _Bubble extends StatelessWidget {
  const _Bubble({required this.message});

  final DirectMessage message;

  @override
  Widget build(BuildContext context) {
    final mine = message.mine;
    final text = message.text.trim();
    return Align(
      alignment: mine ? Alignment.centerRight : Alignment.centerLeft,
      child: Container(
        constraints: BoxConstraints(
          maxWidth: MediaQuery.of(context).size.width * 0.76,
        ),
        margin: const EdgeInsets.symmetric(vertical: 3),
        padding: const EdgeInsets.fromLTRB(12, 8, 12, 7),
        decoration: BoxDecoration(
          color: mine
              ? AppTheme.primary.withValues(alpha: 0.92)
              : AppTheme.card.withValues(alpha: 0.9),
          borderRadius: BorderRadius.only(
            topLeft: const Radius.circular(16),
            topRight: const Radius.circular(16),
            bottomLeft: Radius.circular(mine ? 16 : 4),
            bottomRight: Radius.circular(mine ? 4 : 16),
          ),
          border: mine
              ? null
              : Border.all(color: Colors.white.withValues(alpha: 0.05)),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.end,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              text,
              style: TextStyle(
                color: mine ? Colors.white : AppTheme.textDark,
                fontSize: 13.5,
                height: 1.3,
              ),
            ),
            const SizedBox(height: 3),
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  message.ageLabel,
                  style: TextStyle(
                    color: mine
                        ? Colors.white.withValues(alpha: 0.75)
                        : AppTheme.textMuted,
                    fontSize: 9.5,
                  ),
                ),
                if (mine) ...[
                  const SizedBox(width: 4),
                  Icon(
                    message.delivered
                        ? Icons.done_all_rounded
                        : Icons.schedule_rounded,
                    size: 12,
                    color: message.delivered
                        ? Colors.white
                        : Colors.white.withValues(alpha: 0.75),
                  ),
                ],
              ],
            ),
          ],
        ),
      ),
    );
  }
}
