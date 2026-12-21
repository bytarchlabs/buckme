import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import 'package:buckme_savings/data/app_data.dart';
import 'package:buckme_savings/models/message.dart';
import 'package:buckme_savings/services/friend_service.dart';
import 'package:buckme_savings/theme/app_theme.dart';
import 'package:buckme_savings/widgets/user_avatar.dart';

/// One row in the messages list: a friend and the latest message with them.
class _Thread {
  const _Thread({
    required this.peerId,
    required this.name,
    required this.latest,
    required this.unread,
  });

  final String peerId;
  final String name;
  final DirectMessage latest;
  final int unread;
}

/// Private message threads with friends.
class MessagesScreen extends StatefulWidget {
  const MessagesScreen({super.key});

  @override
  State<MessagesScreen> createState() => _MessagesScreenState();
}

class _MessagesScreenState extends State<MessagesScreen> {
  StreamSubscription<DirectMessage>? _sub;

  @override
  void initState() {
    super.initState();
    _sub = FriendService.instance.incomingMessages.listen((_) {
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    _sub?.cancel();
    super.dispose();
  }

  List<_Thread> _threads(AppData data) {
    final threads = <_Thread>[];
    for (final f in data.friends) {
      final peer = f.peerId.trim();
      if (peer.isEmpty) continue;
      final latest = data.latestMessageWith(peer);
      if (latest == null) continue;
      threads.add(_Thread(
        peerId: peer,
        name: f.displayName,
        latest: latest,
        unread: data.unreadMessagesFrom(peer),
      ));
    }
    // Messages from people no longer in the friend list still open a thread.
    final known = threads.map((t) => t.peerId).toSet();
    for (final m in data.messages) {
      final peer = m.peerId.trim();
      if (peer.isEmpty || known.contains(peer)) continue;
      known.add(peer);
      threads.add(_Thread(
        peerId: peer,
        name: m.authorName.trim().isEmpty ? 'Friend' : m.authorName.trim(),
        latest: m,
        unread: data.unreadMessagesFrom(peer),
      ));
    }
    threads.sort((a, b) => b.latest.timestamp.compareTo(a.latest.timestamp));
    return threads;
  }

  Future<void> _open(_Thread thread) async {
    await Navigator.pushNamed(
      context,
      '/chat',
      arguments: {
        'peer': thread.peerId,
        'name': thread.name,
      },
    );
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final data = context.watch<AppData>();
    final threads = _threads(data);
    return Scaffold(
      backgroundColor: AppTheme.bg,
      appBar: AppBar(
        backgroundColor: AppTheme.bg,
        elevation: 0,
        scrolledUnderElevation: 0,
        foregroundColor: AppTheme.textDark,
        title: const Text(
          'Messages',
          style: TextStyle(
            color: AppTheme.textDark,
            fontSize: 18,
            fontWeight: FontWeight.w800,
          ),
        ),
      ),
      body: SafeArea(
        top: false,
        child: threads.isEmpty
            ? _empty()
            : ListView.separated(
                padding: const EdgeInsets.fromLTRB(8, 4, 8, 24),
                itemCount: threads.length,
                separatorBuilder: (_, __) => Divider(
                  height: 1,
                  indent: 68,
                  color: Colors.white.withValues(alpha: 0.05),
                ),
                itemBuilder: (context, i) {
                  final t = threads[i];
                  final mine = t.latest.mine;
                  final preview = t.latest.text.replaceAll(RegExp(r'\s+'), ' ');
                  return ListTile(
                    onTap: () => _open(t),
                    leading: UserAvatar(name: t.name, size: 42),
                    title: Row(
                      children: [
                        Expanded(
                          child: Text(
                            t.name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              color: AppTheme.textDark,
                              fontSize: 14,
                              fontWeight: t.unread > 0
                                  ? FontWeight.w800
                                  : FontWeight.w600,
                            ),
                          ),
                        ),
                        Text(
                          t.latest.ageLabel,
                          style: const TextStyle(
                            color: AppTheme.textMuted,
                            fontSize: 11,
                          ),
                        ),
                      ],
                    ),
                    subtitle: Row(
                      children: [
                        if (mine)
                          Padding(
                            padding: const EdgeInsets.only(right: 3),
                            child: Icon(
                              t.latest.delivered
                                  ? Icons.done_all_rounded
                                  : Icons.schedule_rounded,
                              size: 13,
                              color: t.latest.delivered
                                  ? AppTheme.primary
                                  : AppTheme.textMuted,
                            ),
                          ),
                        Expanded(
                          child: Text(
                            preview,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              color: t.unread > 0
                                  ? AppTheme.textDark
                                  : AppTheme.textMuted,
                              fontSize: 12.5,
                              fontWeight: t.unread > 0
                                  ? FontWeight.w600
                                  : FontWeight.w400,
                            ),
                          ),
                        ),
                        if (t.unread > 0)
                          Container(
                            margin: const EdgeInsets.only(left: 6),
                            padding: const EdgeInsets.symmetric(
                                horizontal: 7, vertical: 2),
                            decoration: BoxDecoration(
                              color: AppTheme.primary,
                              borderRadius: BorderRadius.circular(10),
                            ),
                            child: Text(
                              '${t.unread}',
                              style: const TextStyle(
                                color: Colors.white,
                                fontSize: 10.5,
                                fontWeight: FontWeight.w800,
                              ),
                            ),
                          ),
                      ],
                    ),
                  );
                },
              ),
      ),
    );
  }

  Widget _empty() {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.forum_outlined,
                color: AppTheme.textMuted, size: 48),
            const SizedBox(height: 12),
            const Text(
              'No messages yet',
              style: TextStyle(
                color: AppTheme.textDark,
                fontSize: 16,
                fontWeight: FontWeight.w700,
              ),
            ),
            const SizedBox(height: 6),
            const Text(
              'Chat privately with a friend from their profile or a shared '
              'moment.',
              textAlign: TextAlign.center,
              style: TextStyle(color: AppTheme.textMuted, fontSize: 12),
            ),
            const SizedBox(height: 16),
            FilledButton.icon(
              onPressed: () => Navigator.pushNamed(context, '/friends'),
              icon: const Icon(Icons.people_outline_rounded, size: 17),
              label: const Text('Open friends'),
              style: FilledButton.styleFrom(backgroundColor: AppTheme.primary),
            ),
          ],
        ),
      ),
    );
  }
}

