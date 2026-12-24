// Messages, the private message list rebuilt as an extension.
//
// This UI was formerly the app's built-in Messages screen and now lives
// only here, in interpreted Dart, wired to the real message store through
// the host's `chat` surface: threads are read with `hostConversations` /
// `hostGroups`, and tapping one opens the native chat screen through the
// `navigation` surface (`hostOpenChat`), which keeps scrolling, attachments
// and read receipts exactly as before. Everything travels over the peer
// network, encrypted end to end.
//
// AppTheme is not bridged, so the app colors are inlined as constants.

import 'package:flutter/material.dart';

import 'ext_api.dart';

void main() {}

Widget build(BuildContext context) => const MessagesScreen();

// The app's theme colors (lib/theme/app_theme.dart), inlined. AppTheme is
// not available to extensions.
const Color kPrimary = Color(0xFF9333EA);
const Color kBg = Color(0xFF000000);
const Color kTextDark = Color(0xFFF2F2F7);
const Color kTextMuted = Color(0xFF98989D);
const Color kSavings = Color(0xFF34C759);

class MessagesScreen extends StatefulWidget {
  const MessagesScreen({super.key});

  @override
  State<MessagesScreen> createState() => _MessagesScreenState();
}

class _MessagesScreenState extends State<MessagesScreen> {
  final _search = TextEditingController();
  List<Map<String, dynamic>> _threads = [];
  bool _searching = false;

  @override
  void initState() {
    super.initState();
    _reload();
  }

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  void _reload() {
    final threads = <Map<String, dynamic>>[];
    try {
      for (final c in hostConversations()) {
        threads.add({
          'id': c['peerId'],
          'name': c['name'],
          'latestText': c['lastText'],
          'latestAt': c['lastTimestamp'],
          'unread': c['unread'],
          'isGroup': false,
        });
      }
    } catch (_) {}
    try {
      for (final g in hostGroups()) {
        threads.add({
          'id': g['id'],
          'name': g['name'],
          'latestText': '',
          'latestAt': 0,
          'unread': 0,
          'isGroup': true,
        });
      }
    } catch (_) {}
    threads.sort(
        (a, b) => (b['latestAt'] as int).compareTo(a['latestAt'] as int));
    if (!mounted) return;
    setState(() => _threads = threads);
  }

  Future<void> _open(Map<String, dynamic> thread) async {
    final id = thread['id'] as String;
    try {
      await hostOpenChat(
        peerId: thread['isGroup'] == true ? '' : id,
        groupId: thread['isGroup'] == true ? id : '',
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text(e.toString().replaceFirst('Exception: ', ''))));
      return;
    }
    if (mounted) _reload();
  }

  String _when(int ts) {
    if (ts <= 0) return '';
    final diff =
        DateTime.now().difference(DateTime.fromMillisecondsSinceEpoch(ts));
    if (diff.inMinutes < 1) return 'now';
    if (diff.inHours < 1) return '${diff.inMinutes}m';
    if (diff.inDays < 1) return '${diff.inHours}h';
    return '${diff.inDays}d';
  }

  @override
  Widget build(BuildContext context) {
    final query = _search.text.trim().toLowerCase();
    final threads = query.isEmpty
        ? _threads
        : _threads
            .where((t) =>
                (t['name'] as String).toLowerCase().contains(query) ||
                (t['latestText'] as String).toLowerCase().contains(query))
            .toList();
    return Scaffold(
      backgroundColor: kBg,
      appBar: AppBar(
        backgroundColor: kBg,
        elevation: 0,
        scrolledUnderElevation: 0,
        foregroundColor: kTextDark,
        title: _searching
            ? TextField(
                controller: _search,
                autofocus: true,
                style: const TextStyle(color: kTextDark, fontSize: 14),
                decoration: const InputDecoration(
                  hintText: 'Search messages',
                  hintStyle: TextStyle(color: kTextMuted),
                  border: InputBorder.none,
                ),
                onChanged: (_) => setState(() {}),
              )
            : const Text('Messages',
                style: TextStyle(
                    color: kTextDark,
                    fontSize: 18,
                    fontWeight: FontWeight.w800)),
        actions: [
          IconButton(
            tooltip: _searching ? 'Close search' : 'Search',
            onPressed: () => setState(() {
              _searching = !_searching;
              _search.text = '';
            }),
            icon: Icon(_searching ? Icons.close_rounded : Icons.search_rounded,
                color: kTextMuted, size: 20),
          ),
        ],
      ),
      body: SafeArea(
        top: false,
        child: threads.isEmpty
            ? _empty(query)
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
                  final unread = (t['unread'] as int? ?? 0);
                  final isGroup = t['isGroup'] == true;
                  return ListTile(
                    onTap: () => _open(t),
                    leading: CircleAvatar(
                      radius: 21,
                      backgroundColor: (isGroup ? kSavings : kPrimary)
                          .withValues(alpha: 0.18),
                      child: Icon(
                          isGroup ? Icons.groups_rounded : Icons.person,
                          color: isGroup ? kSavings : kPrimary,
                          size: 22),
                    ),
                    title: Row(
                      children: [
                        Expanded(
                          child: Text(t['name'] as String,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                  color: kTextDark,
                                  fontSize: 14,
                                  fontWeight: unread > 0
                                      ? FontWeight.w800
                                      : FontWeight.w600)),
                        ),
                        Text(_when(t['latestAt'] as int),
                            style: const TextStyle(
                                color: kTextMuted, fontSize: 11)),
                      ],
                    ),
                    subtitle: Row(
                      children: [
                        Expanded(
                          child: Text(
                            (t['latestText'] as String? ?? '').isEmpty
                                ? 'No messages yet'
                                : t['latestText'] as String,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                                color: unread > 0 ? kTextDark : kTextMuted,
                                fontSize: 12.5,
                                fontWeight: unread > 0
                                    ? FontWeight.w600
                                    : FontWeight.w400),
                          ),
                        ),
                        if (unread > 0)
                          Container(
                            margin: const EdgeInsets.only(left: 6),
                            padding: const EdgeInsets.symmetric(
                                horizontal: 7, vertical: 2),
                            decoration: BoxDecoration(
                              color: kPrimary,
                              borderRadius: BorderRadius.circular(10),
                            ),
                            child: Text('$unread',
                                style: const TextStyle(
                                    color: Colors.white,
                                    fontSize: 10.5,
                                    fontWeight: FontWeight.w800)),
                          ),
                      ],
                    ),
                  );
                },
              ),
      ),
    );
  }

  Widget _empty(String query) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.forum_outlined, color: kTextMuted, size: 48),
            const SizedBox(height: 12),
            Text(query.isNotEmpty ? 'No messages match' : 'No messages yet',
                style: const TextStyle(
                    color: kTextDark,
                    fontSize: 16,
                    fontWeight: FontWeight.w700)),
            const SizedBox(height: 6),
            const Text(
              'Chat privately with a friend from their profile or a shared '
              'moment.',
              textAlign: TextAlign.center,
              style: TextStyle(color: kTextMuted, fontSize: 12),
            ),
          ],
        ),
      ),
    );
  }
}
