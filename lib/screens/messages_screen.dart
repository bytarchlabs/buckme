import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import 'package:buckme_savings/data/app_data.dart';
import 'package:buckme_savings/models/message.dart';
import 'package:buckme_savings/services/friend_service.dart';
import 'package:buckme_savings/theme/app_theme.dart';
import 'package:buckme_savings/widgets/user_avatar.dart';

/// One row in the messages list: a friend or group and its latest message.
class _Thread {
  const _Thread({
    required this.peerId,
    required this.name,
    required this.unread,
    this.latest,
    this.isGroup = false,
  });

  /// Friend peer id, or the group id when [isGroup].
  final String peerId;
  final String name;

  /// Newest message in the thread (null for a fresh group).
  final DirectMessage? latest;
  final int unread;
  final bool isGroup;
}

/// Private message threads with friends.
class MessagesScreen extends StatefulWidget {
  const MessagesScreen({super.key});

  @override
  State<MessagesScreen> createState() => _MessagesScreenState();
}

class _MessagesScreenState extends State<MessagesScreen> {
  StreamSubscription<DirectMessage>? _sub;
  StreamSubscription<ChatGroup>? _groupSub;
  final TextEditingController _search = TextEditingController();
  bool _searching = false;

  @override
  void initState() {
    super.initState();
    _sub = FriendService.instance.incomingMessages.listen((_) {
      if (mounted) setState(() {});
    });
    _groupSub = FriendService.instance.groupUpdates.listen((_) {
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    _sub?.cancel();
    _groupSub?.cancel();
    _search.dispose();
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
      if (m.groupId.isNotEmpty) continue;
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
    // One thread per group, even before anyone has said anything.
    for (final g in data.groups) {
      threads.add(_Thread(
        peerId: g.id,
        name: g.name,
        latest: data.latestGroupMessage(g.id),
        unread: data.unreadGroupMessages(g.id),
        isGroup: true,
      ));
    }
    int at(_Thread t) => t.latest?.timestamp ?? 0;
    threads.sort((a, b) => at(b).compareTo(at(a)));
    return threads;
  }

  Future<void> _open(_Thread thread) async {
    await Navigator.pushNamed(
      context,
      '/chat',
      arguments: thread.isGroup
          ? {'group': thread.peerId}
          : {
              'peer': thread.peerId,
              'name': thread.name,
            },
    );
    if (mounted) setState(() {});
  }

  /// Picks friends and a name, then creates the group and opens it.
  Future<void> _createGroup(AppData data) async {
    final friends =
        data.friends.where((f) => !f.pending && f.peerId.trim().isNotEmpty).toList();
    if (friends.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
          content: Text('Add friends first, then you can make a group.')));
      return;
    }
    final selected = <String>{};
    final nameController = TextEditingController();
    final descriptionController = TextEditingController();
    final result = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) => AlertDialog(
          backgroundColor: AppTheme.card,
          title: const Text('New group',
              style: TextStyle(color: AppTheme.textDark, fontSize: 17)),
          content: SizedBox(
            width: 340,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextField(
                  controller: nameController,
                  maxLength: ChatGroup.maxNameLength,
                  style: const TextStyle(
                      color: AppTheme.textDark, fontSize: 14),
                  decoration: const InputDecoration(
                    hintText: 'Group name',
                    hintStyle: TextStyle(color: AppTheme.textMuted),
                    counterText: '',
                  ),
                ),
                TextField(
                  controller: descriptionController,
                  maxLength: ChatGroup.maxDescriptionLength,
                  textCapitalization: TextCapitalization.sentences,
                  style: const TextStyle(
                      color: AppTheme.textDark, fontSize: 13),
                  decoration: const InputDecoration(
                    hintText: 'Description (optional)',
                    hintStyle: TextStyle(color: AppTheme.textMuted),
                    counterText: '',
                  ),
                ),
                const SizedBox(height: 8),
                ConstrainedBox(
                  constraints: const BoxConstraints(maxHeight: 260),
                  child: ListView(
                    shrinkWrap: true,
                    children: [
                      for (final f in friends)
                        CheckboxListTile(
                          dense: true,
                          value: selected.contains(f.peerId),
                          activeColor: AppTheme.primary,
                          contentPadding: EdgeInsets.zero,
                          title: Text(f.displayName,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                  color: AppTheme.textDark, fontSize: 13)),
                          onChanged: (on) => setDialogState(() {
                            if (on == true) {
                              selected.add(f.peerId);
                            } else {
                              selected.remove(f.peerId);
                            }
                          }),
                        ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              style: FilledButton.styleFrom(backgroundColor: AppTheme.primary),
              child: const Text('Create'),
            ),
          ],
        ),
      ),
    );
    final name = nameController.text.trim();
    final description = descriptionController.text.trim();
    nameController.dispose();
    descriptionController.dispose();
    if (result != true || !mounted) return;
    if (name.isEmpty || selected.isEmpty) return;
    final group = await FriendService.instance.createGroup(
      name,
      selected,
      description: description,
    );
    if (!mounted || group == null) return;
    await Navigator.pushNamed(context, '/chat', arguments: {'group': group.id});
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final data = context.watch<AppData>();
    final allThreads = _threads(data);
    final query = _search.text.trim().toLowerCase();
    final threads = query.isEmpty
        ? allThreads
        : allThreads
            .where((t) =>
                t.name.toLowerCase().contains(query) ||
                (t.latest?.text.toLowerCase().contains(query) ?? false))
            .toList();
    return Scaffold(
      backgroundColor: AppTheme.bg,
      appBar: AppBar(
        backgroundColor: AppTheme.bg,
        elevation: 0,
        scrolledUnderElevation: 0,
        foregroundColor: AppTheme.textDark,
        title: _searching
            ? TextField(
                controller: _search,
                autofocus: true,
                style: const TextStyle(
                    color: AppTheme.textDark, fontSize: 14),
                decoration: const InputDecoration(
                  hintText: 'Search messages',
                  hintStyle: TextStyle(color: AppTheme.textMuted),
                  border: InputBorder.none,
                ),
                onChanged: (_) => setState(() {}),
              )
            : const Text(
                'Messages',
                style: TextStyle(
                  color: AppTheme.textDark,
                  fontSize: 18,
                  fontWeight: FontWeight.w800,
                ),
              ),
        actions: [
          IconButton(
            tooltip: _searching ? 'Close search' : 'Search',
            onPressed: () => setState(() {
              _searching = !_searching;
              if (!_searching) {
                _search.clear();
              } else {
                _search.text = '';
              }
            }),
            icon: Icon(
              _searching ? Icons.close_rounded : Icons.search_rounded,
              color: AppTheme.textMuted,
              size: 20,
            ),
          ),
          IconButton(
            tooltip: 'New group',
            onPressed: () => _createGroup(context.read<AppData>()),
            icon: const Icon(Icons.group_add_outlined,
                color: AppTheme.textMuted, size: 20),
          ),
        ],
      ),
      body: SafeArea(
        top: false,
        child: threads.isEmpty
            ? (_searching && _search.text.trim().isNotEmpty
                ? const Center(
                    child: Text('No messages match',
                        style: TextStyle(
                            color: AppTheme.textMuted, fontSize: 13)))
                : _empty())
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
                  final latest = t.latest;
                  final mine = latest?.mine ?? false;
                  final flat =
                      latest?.text.replaceAll(RegExp(r'\s+'), ' ') ?? '';
                  // In a group, name whoever wrote the latest message.
                  final author = latest?.authorName.trim() ?? '';
                  final preview = t.isGroup && !mine
                      ? '${author.isEmpty ? 'Friend' : author}: $flat'
                      : flat.isEmpty
                          ? 'No messages yet'
                          : flat;
                  return ListTile(
                    onTap: () => _open(t),
                    leading: t.isGroup
                        ? CircleAvatar(
                            radius: 21,
                            backgroundColor:
                                AppTheme.savings.withValues(alpha: 0.18),
                            child: const Icon(Icons.groups_rounded,
                                color: AppTheme.savings, size: 22),
                          )
                        : UserAvatar(name: t.name, size: 42),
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
                        if (latest != null)
                          Text(
                            latest.ageLabel,
                            style: const TextStyle(
                              color: AppTheme.textMuted,
                              fontSize: 11,
                            ),
                          ),
                      ],
                    ),
                    subtitle: Row(
                      children: [
                        if (mine && latest != null)
                          Padding(
                            padding: const EdgeInsets.only(right: 3),
                            child: Icon(
                              latest.delivered
                                  ? Icons.done_all_rounded
                                  : Icons.schedule_rounded,
                              size: 13,
                              color: latest.delivered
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

