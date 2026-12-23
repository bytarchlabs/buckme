// Community, the app's community board rebuilt as an extension.
//
// This is the UI of `lib/screens/community_screen.dart` re-created in
// interpreted Dart, wired to the real community board through the host's
// `social` surface: posts and events are read with `hostCommunityPosts` /
// `hostCommunityEvents`, written with `hostPostCommunityPost` /
// `hostPostCommunityEvent`, and removed with `hostRemoveCommunityPost` /
// `hostRemoveCommunityEvent`. What an extension posts is broadcast to
// friends exactly like the app's own screen does.
//
// AppTheme is not bridged, so the app colors are inlined as constants.

import 'package:flutter/material.dart';

import 'ext_api.dart';

void main() {}

Widget build(BuildContext context) => const CommunityScreen();

// The app's theme colors (lib/theme/app_theme.dart), inlined. AppTheme is
// not available to extensions.
const Color kPrimary = Color(0xFF9333EA);
const Color kBg = Color(0xFF000000);
const Color kCard = Color(0xFF1A1025);
const Color kTextDark = Color(0xFFF2F2F7);
const Color kTextMuted = Color(0xFF98989D);
const Color kSavings = Color(0xFF34C759);

const int kPostMaxLength = 600;
const int kEventTitleLength = 80;
const int kEventNoteLength = 300;

class CommunityScreen extends StatefulWidget {
  const CommunityScreen({super.key});

  @override
  State<CommunityScreen> createState() => _CommunityScreenState();
}

class _CommunityScreenState extends State<CommunityScreen> {
  List<Map<String, dynamic>> _posts = [];
  List<Map<String, dynamic>> _events = [];
  bool _showEvents = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _refresh();
  }

  void _refresh() {
    try {
      setState(() {
        _posts = hostCommunityPosts();
        _events = hostCommunityEvents();
        _error = null;
      });
    } catch (e) {
      setState(() => _error = e.toString().replaceFirst('Exception: ', ''));
    }
  }

  void _reload() => setState(() {
        _posts = hostCommunityPosts();
        _events = hostCommunityEvents();
      });

  Future<void> _newPost() async {
    final controller = TextEditingController();
    var announcement = false;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setLocal) => AlertDialog(
          backgroundColor: kCard,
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
                  maxLength: kPostMaxLength,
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
                  activeColor: kPrimary,
                  title: const Text('Announcement',
                      style: TextStyle(color: kTextDark, fontSize: 13)),
                  subtitle: const Text('Pinned to the top of the board',
                      style: TextStyle(color: kTextMuted, fontSize: 11)),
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
              style: FilledButton.styleFrom(backgroundColor: kPrimary),
              child: const Text('Post'),
            ),
          ],
        ),
      ),
    );
    final text = controller.text.trim();
    controller.dispose();
    if (ok != true || !mounted || text.isEmpty) return;
    try {
      await hostPostCommunityPost(text, announcement: announcement);
      _reload();
    } catch (e) {
      if (!mounted) return;
      setState(() => _error = e.toString().replaceFirst('Exception: ', ''));
    }
  }

  Future<void> _newEvent() async {
    final title = TextEditingController();
    final place = TextEditingController();
    final note = TextEditingController();
    var startAt = DateTime.now().add(const Duration(days: 1));
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setLocal) => AlertDialog(
          backgroundColor: kCard,
          title: const Text('New event',
              style: TextStyle(fontSize: 17, fontWeight: FontWeight.bold)),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextField(
                  controller: title,
                  autofocus: true,
                  maxLength: kEventTitleLength,
                  textCapitalization: TextCapitalization.sentences,
                  decoration: const InputDecoration(hintText: 'What?'),
                ),
                TextField(
                  controller: place,
                  maxLength: 80,
                  textCapitalization: TextCapitalization.words,
                  decoration: const InputDecoration(hintText: 'Where?'),
                ),
                TextField(
                  controller: note,
                  maxLines: 2,
                  maxLength: kEventNoteLength,
                  textCapitalization: TextCapitalization.sentences,
                  decoration: const InputDecoration(
                      hintText: 'Notes (optional)'),
                ),
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: const Icon(Icons.event_outlined,
                      color: kSavings, size: 20),
                  title: Text(_fmt(startAt),
                      style:
                          const TextStyle(color: kTextDark, fontSize: 13)),
                  trailing: const Icon(Icons.edit_outlined,
                      color: kTextMuted, size: 18),
                  onTap: () async {
                    final date = await showDatePicker(
                      context: ctx,
                      initialDate: startAt,
                      firstDate: DateTime.now(),
                      lastDate: DateTime.now().add(const Duration(days: 365)),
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
              style: FilledButton.styleFrom(backgroundColor: kPrimary),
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
    if (ok != true || !mounted || t.isEmpty) return;
    try {
      await hostPostCommunityEvent(
          title: t, place: p, startAt: startAt.millisecondsSinceEpoch, note: n);
      _reload();
    } catch (e) {
      if (!mounted) return;
      setState(() => _error = e.toString().replaceFirst('Exception: ', ''));
    }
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

  String _ageLabel(int createdAt) {
    final diff = DateTime.now().millisecondsSinceEpoch - createdAt;
    if (diff < 60000) return 'now';
    if (diff < 3600000) return '${(diff / 60000).floor()}m';
    if (diff < 86400000) return '${(diff / 86400000).floor()}h';
    return '${(diff / 86400000).floor()}d';
  }

  String _whenLabel(int startAt) {
    final d = DateTime.fromMillisecondsSinceEpoch(startAt);
    const days = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];
    final hour = d.hour % 12 == 0 ? 12 : d.hour % 12;
    final ampm = d.hour < 12 ? 'am' : 'pm';
    return '${days[d.weekday - 1]} $hour'
        '${d.minute == 0 ? '' : ':${d.minute.toString().padLeft(2, '0')}'}$ampm';
  }

  @override
  Widget build(BuildContext context) {
    final posts = [..._posts]..sort((a, b) {
        final aa = a['announcement'] == true;
        final bb = b['announcement'] == true;
        if (aa != bb) return aa ? -1 : 1;
        return (b['createdAt'] as int).compareTo(a['createdAt'] as int);
      });
    final events = [..._events]..sort((a, b) =>
        (a['startAt'] as int).compareTo(b['startAt'] as int));
    return Scaffold(
      backgroundColor: kBg,
      appBar: AppBar(
        backgroundColor: kBg,
        elevation: 0,
        scrolledUnderElevation: 0,
        foregroundColor: kTextDark,
        title: const Text('Community',
            style: TextStyle(
                color: kTextDark, fontSize: 18, fontWeight: FontWeight.w800)),
        actions: [
          IconButton(
            tooltip: _showEvents ? 'Show posts' : 'Show events',
            onPressed: () => setState(() => _showEvents = !_showEvents),
            icon: Icon(
              _showEvents ? Icons.forum_outlined : Icons.event_outlined,
              color: kTextMuted,
              size: 20,
            ),
          ),
          IconButton(
            tooltip: _showEvents ? 'New event' : 'New post',
            onPressed: _showEvents ? _newEvent : _newPost,
            icon: const Icon(Icons.add_rounded,
                color: kPrimary, size: 24),
          ),
        ],
      ),
      body: SafeArea(
        top: false,
        child: Column(
          children: [
            if (_error != null)
              Container(
                width: double.infinity,
                margin: const EdgeInsets.fromLTRB(12, 8, 12, 0),
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                    color: const Color(0x33FF5252),
                    borderRadius: BorderRadius.circular(10)),
                child: Text(_error!,
                    style: const TextStyle(
                        color: Colors.redAccent, fontSize: 12)),
              ),
            Expanded(
              child: _showEvents
                  ? _eventsList(events)
                  : _postsList(posts, events.length),
            ),
          ],
        ),
      ),
    );
  }

  Widget _postsList(List<Map<String, dynamic>> posts, int eventCount) {
    if (posts.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(32),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.groups_outlined,
                  color: kTextMuted, size: 48),
              const SizedBox(height: 12),
              const Text('No posts yet',
                  style: TextStyle(
                      color: kTextDark,
                      fontSize: 16,
                      fontWeight: FontWeight.w700)),
              const SizedBox(height: 6),
              const Text(
                'Start a conversation. Posts are shared directly with '
                'nearby BuckMe friends and expire after a week.',
                textAlign: TextAlign.center,
                style: TextStyle(color: kTextMuted, fontSize: 12),
              ),
              const SizedBox(height: 16),
              FilledButton.icon(
                onPressed: _newPost,
                icon: const Icon(Icons.edit_outlined, size: 17),
                label: const Text('Write the first post'),
                style: FilledButton.styleFrom(backgroundColor: kPrimary),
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
        return _PostCard(
          post: posts[i],
          ageLabel: _ageLabel,
          onRemove: () async {
            await hostRemoveCommunityPost(posts[i]['id'] as String);
            _reload();
          },
        );
      },
    );
  }

  Widget _eventTeaser(int count) => Card(
        color: kCard.withValues(alpha: 0.7),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
        child: ListTile(
          onTap: () => setState(() => _showEvents = true),
          leading: const Icon(Icons.event_outlined, color: kSavings),
          title: Text('$count upcoming events on the board',
              style: const TextStyle(
                  color: kTextDark,
                  fontSize: 13,
                  fontWeight: FontWeight.w700)),
          subtitle: const Text('Tap to see them',
              style: TextStyle(color: kTextMuted, fontSize: 11)),
        ),
      );

  Widget _eventsList(List<Map<String, dynamic>> events) {
    if (events.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(32),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.event_outlined, color: kTextMuted, size: 48),
              const SizedBox(height: 12),
              const Text('No events coming up',
                  style: TextStyle(
                      color: kTextDark,
                      fontSize: 16,
                      fontWeight: FontWeight.w700)),
              const SizedBox(height: 6),
              const Text(
                'Post a community event and everyone nearby will see it.',
                textAlign: TextAlign.center,
                style: TextStyle(color: kTextMuted, fontSize: 12),
              ),
              const SizedBox(height: 16),
              FilledButton.icon(
                onPressed: _newEvent,
                icon: const Icon(Icons.event_rounded, size: 17),
                label: const Text('Post an event'),
                style: FilledButton.styleFrom(backgroundColor: kPrimary),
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
      itemBuilder: (context, i) => _EventCard(
        event: events[i],
        whenLabel: _whenLabel,
        onRemove: () async {
          await hostRemoveCommunityEvent(events[i]['id'] as String);
          _reload();
        },
      ),
    );
  }
}

class _PostCard extends StatelessWidget {
  const _PostCard({
    required this.post,
    required this.ageLabel,
    this.onRemove,
  });

  final Map<String, dynamic> post;
  final String Function(int) ageLabel;
  final Future<void> Function()? onRemove;

  @override
  Widget build(BuildContext context) {
    final mine = post['mine'] == true;
    return Card(
      color: kCard.withValues(alpha: 0.9),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(14, 12, 14, 8),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                if (post['announcement'] == true)
                  const Padding(
                    padding: EdgeInsets.only(right: 6),
                    child: Icon(Icons.campaign_rounded,
                        color: kPrimary, size: 16),
                  ),
                Expanded(
                  child: Text(
                    (post['authorName'] as String).trim().isEmpty
                        ? 'A neighbour'
                        : (post['authorName'] as String).trim(),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                        color: kSavings,
                        fontSize: 12,
                        fontWeight: FontWeight.w700),
                  ),
                ),
                Text(ageLabel(post['createdAt'] as int),
                    style: const TextStyle(
                        color: kTextMuted, fontSize: 11)),
                PopupMenuButton<String>(
                  padding: EdgeInsets.zero,
                  iconSize: 18,
                  color: kCard,
                  onSelected: (choice) {
                    if (choice == 'remove') onRemove?.call();
                  },
                  itemBuilder: (_) => [
                    PopupMenuItem(
                        value: 'remove',
                        child: Text(mine ? 'Delete post' : 'Hide post')),
                  ],
                ),
              ],
            ),
            const SizedBox(height: 4),
            Text(
              post['text'] as String,
              style: const TextStyle(
                  color: kTextDark, fontSize: 13.5, height: 1.35),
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
    required this.whenLabel,
    this.onRemove,
  });

  final Map<String, dynamic> event;
  final String Function(int) whenLabel;
  final Future<void> Function()? onRemove;

  @override
  Widget build(BuildContext context) {
    final place = event['place'] as String;
    final note = event['note'] as String;
    return Card(
      color: kCard.withValues(alpha: 0.9),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(14, 12, 8, 12),
        child: Row(
          children: [
            Container(
              width: 44,
              height: 44,
              decoration: BoxDecoration(
                color: kSavings.withValues(alpha: 0.15),
                borderRadius: BorderRadius.circular(10),
              ),
              child: const Icon(Icons.event_rounded,
                  color: kSavings, size: 22),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    event['title'] as String,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                        color: kTextDark,
                        fontSize: 14,
                        fontWeight: FontWeight.w700),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    [
                      whenLabel(event['startAt'] as int),
                      if (place.isNotEmpty) place,
                    ].join(' · '),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                        color: kTextMuted, fontSize: 11.5),
                  ),
                  if (note.isNotEmpty) ...[
                    const SizedBox(height: 4),
                    Text(
                      note,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                          color: kTextDark, fontSize: 12.5, height: 1.3),
                    ),
                  ],
                  const SizedBox(height: 4),
                  Text(
                    'by ${(event['createdByName'] as String).trim().isEmpty ? 'a neighbour' : (event['createdByName'] as String).trim()}',
                    style: const TextStyle(
                        color: kTextMuted, fontSize: 10.5),
                  ),
                ],
              ),
            ),
            PopupMenuButton<String>(
              padding: EdgeInsets.zero,
              iconSize: 18,
              color: kCard,
              onSelected: (choice) {
                if (choice == 'remove') onRemove?.call();
              },
              itemBuilder: (_) => const [
                PopupMenuItem(value: 'remove', child: Text('Remove')),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
