import 'dart:async';

import 'package:flutter/material.dart';

import 'package:buckme_savings/data/app_data.dart';
import 'package:buckme_savings/models/community.dart';
import 'package:buckme_savings/services/friend_service.dart';
import 'package:buckme_savings/theme/app_theme.dart';
import 'package:buckme_savings/widgets/app_toast.dart';

/// A community board: announcements, discussions and events shared with
/// nearby BuckMe users over the peer network. No server stores any of it;
/// each phone keeps its own copy of what it has received.
class CommunityScreen extends StatefulWidget {
  const CommunityScreen({super.key});

  @override
  State<CommunityScreen> createState() => _CommunityScreenState();
}

class _CommunityScreenState extends State<CommunityScreen> {
  List<CommunityPost> _posts = [];
  List<CommunityEvent> _events = [];
  StreamSubscription<List<CommunityPost>>? _postSub;
  StreamSubscription<List<CommunityEvent>>? _eventSub;
  bool _showEvents = false;

  @override
  void initState() {
    super.initState();
    final svc = FriendService.instance;
    _posts = svc.communityPostsNow;
    _events = svc.communityEventsNow;
    _postSub = svc.communityPostUpdates.listen((list) {
      if (mounted) setState(() => _posts = list);
    });
    _eventSub = svc.communityEventUpdates.listen((list) {
      if (mounted) setState(() => _events = list);
    });
  }

  @override
  void dispose() {
    _postSub?.cancel();
    _eventSub?.cancel();
    super.dispose();
  }

  Future<void> _newPost() async {
    final controller = TextEditingController();
    var announcement = false;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setLocal) => AlertDialog(
          backgroundColor: AppTheme.card,
          title: const Text('New post',
              style: TextStyle(fontSize: 17, fontWeight: FontWeight.bold)),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextField(
                  controller: controller,
                  autofocus: true,
                  maxLines: 4,
                  maxLength: CommunityPost.maxLength,
                  textCapitalization: TextCapitalization.sentences,
                  decoration: const InputDecoration(
                    hintText: 'Share something with the community…',
                    counterText: '',
                  ),
                ),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  dense: true,
                  value: announcement,
                  activeColor: AppTheme.primary,
                  title: const Text('Announcement',
                      style: TextStyle(
                          color: AppTheme.textDark, fontSize: 13)),
                  subtitle: const Text('Pinned to the top of the board',
                      style:
                          TextStyle(color: AppTheme.textMuted, fontSize: 11)),
                  onChanged: (v) => setLocal(() => announcement = v),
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
              child: const Text('Post'),
            ),
          ],
        ),
      ),
    );
    controller.dispose();
    if (ok != true || !mounted) return;
    final text = controller.text.trim();
    // controller is disposed, so the text was captured before.
    if (text.isEmpty) return;
    await FriendService.instance.postCommunityPost(
      communityId: 'local',
      text: text,
      announcement: announcement,
    );
    if (mounted) AppToast.success(context, 'Posted to the community');
  }

  Future<void> _newEvent() async {
    final title = TextEditingController();
    final place = TextEditingController();
    final note = TextEditingController();
    var startAt = DateTime.now().add(const Duration(days: 1));
    final picked = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setLocal) => AlertDialog(
          backgroundColor: AppTheme.card,
          title: const Text('Community event',
              style: TextStyle(fontSize: 17, fontWeight: FontWeight.bold)),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextField(
                  controller: title,
                  autofocus: true,
                  maxLength: CommunityEvent.maxTitleLength,
                  textCapitalization: TextCapitalization.sentences,
                  decoration: const InputDecoration(
                    labelText: 'What is happening?',
                    hintText: 'e.g. Beach clean-up',
                    counterText: '',
                  ),
                ),
                TextField(
                  controller: place,
                  textCapitalization: TextCapitalization.words,
                  decoration: const InputDecoration(
                    labelText: 'Where?',
                    hintText: 'e.g. Central Park',
                  ),
                ),
                const SizedBox(height: 8),
                Row(
                  children: [
                    const Text('When',
                        style: TextStyle(
                            color: AppTheme.textMuted, fontSize: 12)),
                    const Spacer(),
                    TextButton(
                      onPressed: () async {
                        final date = await showDatePicker(
                          context: ctx,
                          initialDate: startAt,
                          firstDate: DateTime.now(),
                          lastDate:
                              DateTime.now().add(const Duration(days: 365)),
                        );
                        if (date == null) return;
                        final time = await showTimePicker(
                          context: ctx,
                          initialTime:
                              TimeOfDay.fromDateTime(startAt),
                        );
                        if (time == null) return;
                        setLocal(() => startAt = DateTime(
                            date.year, date.month, date.day, time.hour,
                            time.minute));
                      },
                      child: Text(_fmt(startAt),
                          style: const TextStyle(
                              color: AppTheme.primary, fontSize: 12)),
                    ),
                  ],
                ),
                TextField(
                  controller: note,
                  maxLength: CommunityEvent.maxNoteLength,
                  textCapitalization: TextCapitalization.sentences,
                  decoration: const InputDecoration(
                    labelText: 'Details (optional)',
                    counterText: '',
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
              child: const Text('Post event'),
            ),
          ],
        ),
      ),
    );
    final t = title.text.trim();
    final p = place.text.trim();
    final n = note.text.trim();
    title.dispose();
    place.dispose();
    note.dispose();
    if (picked != true || !mounted) return;
    if (t.isEmpty) return;
    await FriendService.instance.postCommunityEvent(
      communityId: 'local',
      title: t,
      place: p,
      startAt: startAt.millisecondsSinceEpoch,
      note: n,
    );
    if (mounted) AppToast.success(context, 'Event posted');
  }

  String _fmt(DateTime d) {
    const days = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];
    const months = [
      'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun',
      'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'
    ];
    final hour = d.hour % 12 == 0 ? 12 : d.hour % 12;
    final ampm = d.hour < 12 ? 'am' : 'pm';
    return '${days[d.weekday - 1]} ${d.day} ${months[d.month - 1]}'
        ' · $hour:${d.minute.toString().padLeft(2, '0')}$ampm';
  }

  @override
  Widget build(BuildContext context) {
    final posts = _posts
        .where((p) => p.communityId == 'local')
        .toList()
      ..sort((a, b) {
        if (a.announcement != b.announcement) return a.announcement ? -1 : 1;
        return b.createdAt.compareTo(a.createdAt);
      });
    final events = _events
        .where((e) => e.communityId == 'local' && !e.isPast)
        .toList()
      ..sort((a, b) => a.startAt.compareTo(b.startAt));
    return Scaffold(
      backgroundColor: AppTheme.bg,
      appBar: AppBar(
        backgroundColor: AppTheme.bg,
        elevation: 0,
        scrolledUnderElevation: 0,
        foregroundColor: AppTheme.textDark,
        title: const Text('Community',
            style: TextStyle(
                color: AppTheme.textDark,
                fontSize: 18,
                fontWeight: FontWeight.w800)),
        actions: [
          IconButton(
            tooltip: _showEvents ? 'Show posts' : 'Show events',
            onPressed: () => setState(() => _showEvents = !_showEvents),
            icon: Icon(
              _showEvents ? Icons.forum_outlined : Icons.event_outlined,
              color: AppTheme.textMuted,
              size: 20,
            ),
          ),
          IconButton(
            tooltip: _showEvents ? 'New event' : 'New post',
            onPressed: _showEvents ? _newEvent : _newPost,
            icon: const Icon(Icons.add_rounded,
                color: AppTheme.primary, size: 24),
          ),
        ],
      ),
      body: SafeArea(
        top: false,
        child: _showEvents
            ? _eventsList(events)
            : _postsList(posts, events.length),
      ),
    );
  }

  Widget _postsList(List<CommunityPost> posts, int eventCount) {
    if (posts.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(32),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.groups_outlined,
                  color: AppTheme.textMuted, size: 48),
              const SizedBox(height: 12),
              const Text('No posts yet',
                  style: TextStyle(
                      color: AppTheme.textDark,
                      fontSize: 16,
                      fontWeight: FontWeight.w700)),
              const SizedBox(height: 6),
              const Text(
                'Start a conversation. Posts are shared directly with '
                'nearby BuckMe friends and expire after a week.',
                textAlign: TextAlign.center,
                style: TextStyle(color: AppTheme.textMuted, fontSize: 12),
              ),
              const SizedBox(height: 16),
              FilledButton.icon(
                onPressed: _newPost,
                icon: const Icon(Icons.edit_outlined, size: 17),
                label: const Text('Write the first post'),
                style:
                    FilledButton.styleFrom(backgroundColor: AppTheme.primary),
              ),
            ],
          ),
        ),
      );
    }
    return ListView.separated(
      padding: const EdgeInsets.fromLTRB(12, 8, 12, 24),
      itemCount: posts.length + (eventCount > 0 ? 1 : 0),
      separatorBuilder: (_, __) => const SizedBox(height: 8),
      itemBuilder: (context, i) {
        if (i == posts.length) {
          return _eventTeaser(eventCount);
        }
        final p = posts[i];
        final mine = p.authorPeerId == (FriendService.instance.peerId ?? '');
        return _PostCard(
          post: p,
          mine: mine,
          onDelete: mine
              ? () => FriendService.instance.removeCommunityPost(p.id)
              : null,
          onDismiss: mine
              ? null
              : () => FriendService.instance.dismissCommunityPost(p.id),
        );
      },
    );
  }

  Widget _eventTeaser(int count) => Card(
        color: AppTheme.card.withValues(alpha: 0.7),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
        child: ListTile(
          onTap: () => setState(() => _showEvents = true),
          leading: const Icon(Icons.event_outlined, color: AppTheme.savings),
          title: Text('$count upcoming events on the board',
              style: const TextStyle(
                  color: AppTheme.textDark,
                  fontSize: 13,
                  fontWeight: FontWeight.w700)),
          subtitle: const Text('Tap to see them',
              style: TextStyle(color: AppTheme.textMuted, fontSize: 11)),
        ),
      );

  Widget _eventsList(List<CommunityEvent> events) {
    if (events.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(32),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.event_outlined,
                  color: AppTheme.textMuted, size: 48),
              const SizedBox(height: 12),
              const Text('No events coming up',
                  style: TextStyle(
                      color: AppTheme.textDark,
                      fontSize: 16,
                      fontWeight: FontWeight.w700)),
              const SizedBox(height: 6),
              const Text(
                'Post a community event and everyone nearby will see it.',
                textAlign: TextAlign.center,
                style: TextStyle(color: AppTheme.textMuted, fontSize: 12),
              ),
              const SizedBox(height: 16),
              FilledButton.icon(
                onPressed: _newEvent,
                icon: const Icon(Icons.event_rounded, size: 17),
                label: const Text('Post an event'),
                style:
                    FilledButton.styleFrom(backgroundColor: AppTheme.primary),
              ),
            ],
          ),
        ),
      );
    }
    return ListView.separated(
      padding: const EdgeInsets.fromLTRB(12, 8, 12, 24),
      itemCount: events.length,
      separatorBuilder: (_, __) => const SizedBox(height: 8),
      itemBuilder: (context, i) {
        final e = events[i];
        final mine = e.createdBy == (FriendService.instance.peerId ?? '');
        return _EventCard(
          event: e,
          mine: mine,
          onCancel: mine
              ? () => FriendService.instance.removeCommunityEvent(e.id)
              : null,
          onDismiss: mine
              ? null
              : () => FriendService.instance.dismissCommunityEvent(e.id),
        );
      },
    );
  }
}

class _PostCard extends StatelessWidget {
  const _PostCard({
    required this.post,
    required this.mine,
    this.onDelete,
    this.onDismiss,
  });

  final CommunityPost post;
  final bool mine;
  final VoidCallback? onDelete;
  final VoidCallback? onDismiss;

  @override
  Widget build(BuildContext context) {
    return Card(
      color: AppTheme.card.withValues(alpha: 0.9),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(14, 12, 14, 8),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                if (post.announcement)
                  Padding(
                    padding: const EdgeInsets.only(right: 6),
                    child: Icon(Icons.campaign_rounded,
                        color: AppTheme.primary, size: 16),
                  ),
                Expanded(
                  child: Text(
                    post.authorName.trim().isEmpty
                        ? 'A neighbour'
                        : post.authorName.trim(),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                        color: AppTheme.savings,
                        fontSize: 12,
                        fontWeight: FontWeight.w700),
                  ),
                ),
                Text(post.ageLabel,
                    style: const TextStyle(
                        color: AppTheme.textMuted, fontSize: 11)),
                PopupMenuButton<String>(
                  padding: EdgeInsets.zero,
                  iconSize: 18,
                  color: AppTheme.card,
                  onSelected: (choice) {
                    if (choice == 'delete') onDelete?.call();
                    if (choice == 'dismiss') onDismiss?.call();
                  },
                  itemBuilder: (_) => [
                    if (mine)
                      const PopupMenuItem(
                          value: 'delete', child: Text('Delete post'))
                    else
                      const PopupMenuItem(
                          value: 'dismiss', child: Text('Hide post')),
                  ],
                ),
              ],
            ),
            const SizedBox(height: 4),
            Text(
              post.text,
              style: const TextStyle(
                  color: AppTheme.textDark, fontSize: 13.5, height: 1.35),
            ),
          ],
        ),
      ),
    );
  }
}

class _EventCard extends StatelessWidget {
  const _EventCard({
    required this.event,
    required this.mine,
    this.onCancel,
    this.onDismiss,
  });

  final CommunityEvent event;
  final bool mine;
  final VoidCallback? onCancel;
  final VoidCallback? onDismiss;

  @override
  Widget build(BuildContext context) {
    return Card(
      color: AppTheme.card.withValues(alpha: 0.9),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(14, 12, 8, 12),
        child: Row(
          children: [
            Container(
              width: 44,
              height: 44,
              decoration: BoxDecoration(
                color: AppTheme.savings.withValues(alpha: 0.15),
                borderRadius: BorderRadius.circular(10),
              ),
              child: const Icon(Icons.event_rounded,
                  color: AppTheme.savings, size: 22),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    event.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                        color: AppTheme.textDark,
                        fontSize: 14,
                        fontWeight: FontWeight.w700),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    [
                      event.whenLabel,
                      if (event.place.isNotEmpty) event.place,
                    ].join(' · '),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                        color: AppTheme.textMuted, fontSize: 11.5),
                  ),
                  if (event.note.isNotEmpty) ...[
                    const SizedBox(height: 4),
                    Text(
                      event.note,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                          color: AppTheme.textDark,
                          fontSize: 12.5,
                          height: 1.3),
                    ),
                  ],
                  const SizedBox(height: 4),
                  Text(
                    'by ${event.createdByName.trim().isEmpty ? 'a neighbour' : event.createdByName.trim()}',
                    style: const TextStyle(
                        color: AppTheme.textMuted, fontSize: 10.5),
                  ),
                ],
              ),
            ),
            PopupMenuButton<String>(
              padding: EdgeInsets.zero,
              iconSize: 18,
              color: AppTheme.card,
              onSelected: (choice) {
                if (choice == 'cancel') onCancel?.call();
                if (choice == 'dismiss') onDismiss?.call();
              },
              itemBuilder: (_) => [
                if (mine)
                  const PopupMenuItem(
                      value: 'cancel', child: Text('Cancel event'))
                else
                  const PopupMenuItem(
                      value: 'dismiss', child: Text('Hide event')),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
