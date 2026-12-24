// Feed, the home feed rebuilt as an extension.
//
// This UI was formerly the app's built-in Feed screen and now lives only
// here, in interpreted Dart, wired to the real feed through the host's
// `feed` surface: moments are read with `hostFeedMoments`, the story tray
// with `hostFeedStoryGroups`, and cheers with `hostIsMomentCheered` /
// `hostMomentCheerCount` / `hostToggleCheer`. Stories and public posts open
// in the full viewers through the `navigation` surface
// (`hostOpenStoryViewer` / `hostOpenPostViewer`), and new ones are composed
// right here with `hostPublishStory` / `hostPublishPost`.
//
// AppTheme is not bridged, so the app colors are inlined as constants. The
// sliver-based layout and Image.memory are not in the bridged widget set
// either, so this port uses a plain ListView and a story tray that opens the
// viewer directly.

import 'package:flutter/material.dart';

import 'ext_api.dart';

void main() {}

Widget build(BuildContext context) => const FeedScreen();

// The app's theme colors (lib/theme/app_theme.dart), inlined. AppTheme is
// not available to extensions.
const Color kPrimary = Color(0xFF9333EA);
const Color kAccent = Color(0xFFA855F7);
const Color kBg = Color(0xFF000000);
const Color kCard = Color(0xFF1A1025);
const Color kLocked = Color(0xFF3A3A3C);
const Color kTextDark = Color(0xFFF2F2F7);
const Color kTextMuted = Color(0xFF98989D);
const Color kSavings = Color(0xFF34C759);

class FeedScreen extends StatefulWidget {
  const FeedScreen({super.key});

  @override
  State<FeedScreen> createState() => _FeedScreenState();
}

class _FeedScreenState extends State<FeedScreen> {
  List<Map<String, dynamic>> _moments = [];
  Map<String, List<Map<String, dynamic>>> _storyGroups = {};
  String _filter = 'all';

  @override
  void initState() {
    super.initState();
    _reload();
  }

  void _reload() {
    try {
      final moments = hostFeedMoments();
      final groups = hostFeedStoryGroups();
      if (!mounted) return;
      setState(() {
        _moments = moments;
        _storyGroups = groups;
      });
    } catch (_) {}
  }

  Future<void> _cheer(Map<String, dynamic> m) async {
    try {
      await hostToggleCheer(m['id'] as String);
    } catch (_) {}
    if (mounted) _reload();
  }

  Future<void> _open(Map<String, dynamic> m) async {
    final kind = m['kind'] as String? ?? '';
    if (kind == 'post') {
      final postId = m['postId'] as String? ?? '';
      final ok = await hostOpenPostViewer(
          postId.isEmpty ? (m['id'] as String).replaceFirst('post-', '') : postId);
      if (!ok) _snack('This post is no longer available');
      return;
    }
    final route = m['route'] as String? ?? '';
    final args = m['routeArgs'] as String? ?? '';
    if (route == '/extension' && args.isNotEmpty) {
      // Another extension's screen: the host opens it from the Extension
      // tab, so this port just points at the extension id.
      _snack('Open the $args extension from Extensions');
      return;
    }
    if (kind == 'story') {
      final key = m['storyGroup'] as String? ?? 'me';
      await hostOpenStoryViewer(key);
      return;
    }
    if (route.isNotEmpty) {
      final ok = await hostNavigate(route);
      if (!ok) _snack('That screen is not available to extensions');
    }
  }

  Future<void> _openStoryGroup(String key) async {
    await hostOpenStoryViewer(key);
    if (mounted) _reload();
  }

  void _snack(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(message)));
  }

  /// Story or post, composed right here: both go through the `feed` surface
  /// (`hostPublishStory` / `hostPublishPost`), the same calls the host used.
  Future<void> _compose() async {
    final choice = await showModalBottomSheet<String>(
      context: context,
      backgroundColor: kCard,
      shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(18))),
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 14, 16, 18),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text('Share something',
                  style: TextStyle(
                      color: kTextDark,
                      fontSize: 16,
                      fontWeight: FontWeight.bold)),
              const SizedBox(height: 12),
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: const Icon(Icons.auto_stories_outlined,
                    color: kAccent),
                title: const Text('Story',
                    style: TextStyle(color: kTextDark, fontSize: 14)),
                subtitle: const Text('Shared for 24h with friends and peers',
                    style: TextStyle(color: kTextMuted, fontSize: 11)),
                onTap: () => Navigator.pop(ctx, 'story'),
              ),
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading:
                    const Icon(Icons.dynamic_feed_outlined, color: kPrimary),
                title: const Text('Post',
                    style: TextStyle(color: kTextDark, fontSize: 14)),
                subtitle: const Text('Public text for 24h',
                    style: TextStyle(color: kTextMuted, fontSize: 11)),
                onTap: () => Navigator.pop(ctx, 'post'),
              ),
            ],
          ),
        ),
      ),
    );
    if (choice == null || !mounted) return;
    if (choice == 'story') {
      await _composeStory();
    } else {
      await _composePost();
    }
  }

  Future<void> _composeStory() async {
    final caption = TextEditingController();
    final place = TextEditingController(text: 'Here');
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: kCard,
        title: const Text('New story',
            style: TextStyle(fontSize: 17, fontWeight: FontWeight.bold)),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: place,
              style: const TextStyle(color: kTextDark),
              decoration: const InputDecoration(
                  labelText: 'Place',
                  labelStyle: TextStyle(color: kTextMuted)),
            ),
            TextField(
              controller: caption,
              autofocus: true,
              maxLength: 200,
              maxLines: 3,
              minLines: 1,
              style: const TextStyle(color: kTextDark),
              decoration: const InputDecoration(
                  labelText: 'What happened?',
                  counterText: '',
                  labelStyle: TextStyle(color: kTextMuted)),
            ),
          ],
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Cancel')),
          FilledButton(
            onPressed: () {
              if (caption.text.trim().isEmpty) {
                _snack('Write something first');
                return;
              }
              Navigator.pop(ctx, true);
            },
            child: const Text('Share'),
          ),
        ],
      ),
    );
    final text = caption.text.trim();
    final where = place.text.trim();
    caption.dispose();
    place.dispose();
    if (ok != true) return;
    try {
      final sent = await hostPublishStory(
        placeName: where.isEmpty ? 'Somewhere' : where,
        address: where,
        lat: 0,
        lng: 0,
        caption: text,
      );
      _reload();
      _snack(sent == 0
          ? 'Story saved · add friends to share it'
          : 'Story shared with $sent phone${sent == 1 ? '' : 's'}');
    } catch (e) {
      _snack(e.toString().replaceFirst('Exception: ', ''));
    }
  }

  Future<void> _composePost() async {
    final text = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: kCard,
        title: const Text('New post',
            style: TextStyle(fontSize: 17, fontWeight: FontWeight.bold)),
        content: TextField(
          controller: text,
          autofocus: true,
          maxLength: 500,
          maxLines: 5,
          minLines: 2,
          style: const TextStyle(color: kTextDark),
          decoration: const InputDecoration(
              hintText: 'Say something public',
              counterText: '',
              hintStyle: TextStyle(color: kTextMuted)),
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Cancel')),
          FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Post')),
        ],
      ),
    );
    final body = text.text.trim();
    text.dispose();
    if (ok != true || body.isEmpty) return;
    try {
      final sent = await hostPublishPost(body);
      _reload();
      _snack(sent == 0
          ? 'Post is live for 24 hours'
          : 'Post shared with $sent phone${sent == 1 ? '' : 's'} · 24h');
    } catch (e) {
      _snack(e.toString().replaceFirst('Exception: ', ''));
    }
  }

  List<Map<String, dynamic>> _filtered() {
    return _moments.where((m) {
      // Stories live in the tray at the top, not in the feed.
      if (m['kind'] == 'story') return false;
      switch (_filter) {
        case 'friends':
          return m['mine'] != true && m['kind'] != 'post';
        case 'public':
          return m['kind'] == 'post';
        case 'money':
          return m['isMoney'] == true;
        default:
          return true;
      }
    }).toList();
  }

  @override
  Widget build(BuildContext context) {
    final filtered = _filtered();
    return Scaffold(
      backgroundColor: kBg,
      body: SafeArea(
        bottom: false,
        child: ListView(
          padding: const EdgeInsets.only(bottom: 24),
          children: [
            _header(),
            _storiesTray(),
            _filters(),
            if (filtered.isEmpty)
              _emptyState()
            else
              ...filtered.map(_momentCard),
          ],
        ),
      ),
    );
  }

  Widget _header() {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 6, 2),
      child: Row(
        children: [
          const Text(
            'BuckMe',
            style: TextStyle(
              fontSize: 24,
              fontWeight: FontWeight.w900,
              fontStyle: FontStyle.italic,
              color: kTextDark,
              letterSpacing: 0.2,
            ),
          ),
          const Spacer(),
          IconButton(
            onPressed: _compose,
            tooltip: 'Create story or post',
            icon: const Icon(Icons.add_circle_outline_rounded,
                color: kTextDark, size: 26),
          ),
          IconButton(
            onPressed: () => hostNavigate('/extensions'),
            tooltip: 'Extensions (Tips lives there)',
            icon: const Icon(Icons.lightbulb_outline,
                color: kTextDark, size: 25),
          ),
        ],
      ),
    );
  }

  Widget _storiesTray() {
    final keys = _storyGroups.keys.toList();
    return SizedBox(
      height: 96,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.fromLTRB(14, 8, 14, 4),
        itemCount: keys.length + 1,
        separatorBuilder: (_, __) => const SizedBox(width: 12),
        itemBuilder: (_, i) {
          if (i == 0) return _addStoryBubble();
          final key = keys[i - 1];
          final list = _storyGroups[key] ?? const [];
          final last = list.isEmpty ? null : list.last;
          final label = key == 'me'
              ? 'Your story'
              : (last?['author'] as String? ?? 'Friend');
          final image = last?['image'] as String? ?? '';
          return GestureDetector(
            onTap: () => _openStoryGroup(key),
            behavior: HitTestBehavior.opaque,
            child: SizedBox(
              width: 72,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Container(
                    width: 62,
                    height: 62,
                    clipBehavior: Clip.antiAlias,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: kCard,
                      border: Border.all(color: kPrimary, width: 2),
                    ),
                    child: image.isEmpty
                        ? const Icon(Icons.person, color: kTextMuted, size: 26)
                        : hostStoryImage(image, width: 62, height: 62),
                  ),
                  const SizedBox(height: 5),
                  Text(
                    label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    textAlign: TextAlign.center,
                    style: const TextStyle(
                        color: kTextDark,
                        fontSize: 11,
                        fontWeight: FontWeight.w500),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }

  Widget _addStoryBubble() {
    return GestureDetector(
      onTap: _composeStory,
      behavior: HitTestBehavior.opaque,
      child: SizedBox(
        width: 72,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 62,
              height: 62,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: kCard,
                border: Border.all(color: kLocked, width: 2),
              ),
              child: const Icon(Icons.add, color: kTextDark, size: 26),
            ),
            const SizedBox(height: 5),
            const Text(
              'Add story',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              textAlign: TextAlign.center,
              style: TextStyle(
                  color: kTextDark,
                  fontSize: 11,
                  fontWeight: FontWeight.w500),
            ),
          ],
        ),
      ),
    );
  }

  Widget _filters() {
    Widget chip(String label, IconData icon, String value) {
      final selected = _filter == value;
      return Expanded(
        child: GestureDetector(
          onTap: () => setState(() => _filter = value),
          behavior: HitTestBehavior.opaque,
          child: Container(
            padding: const EdgeInsets.symmetric(vertical: 8),
            margin: const EdgeInsets.symmetric(horizontal: 4),
            decoration: BoxDecoration(
              color: selected ? kPrimary : kCard.withValues(alpha: 0.7),
              borderRadius: BorderRadius.circular(20),
              border: Border.all(
                color: selected
                    ? kPrimary
                    : Colors.white.withValues(alpha: 0.08),
              ),
            ),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Icon(icon,
                    size: 15,
                    color: selected ? Colors.white : kTextMuted),
                const SizedBox(width: 5),
                Flexible(
                  child: Text(
                    label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w700,
                      color: selected ? Colors.white : kTextMuted,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      );
    }

    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 4, 12, 12),
      child: Row(
        children: [
          chip('All', Icons.grid_view_rounded, 'all'),
          chip('Friends', Icons.people_outline_rounded, 'friends'),
          chip('Public', Icons.public_rounded, 'public'),
          chip('Money', Icons.savings_outlined, 'money'),
        ],
      ),
    );
  }

  Widget _emptyState() {
    final title = switch (_filter) {
      'friends' => 'No friend moments yet',
      'public' => 'No public posts yet',
      'money' => 'No money moments yet',
      _ => 'Your feed is quiet',
    };
    final body = switch (_filter) {
      'friends' =>
        'Add friends over the peer network to see the deals, pools, '
            'errands and posts they share here.',
      'public' =>
        'Public posts from anyone on BuckMe pop up here for 24 hours.',
      'money' =>
        'Savings deposits, goal progress, deals, pools and splits '
            'show up here as you use BuckMe.',
      _ =>
        'Share a public post, or add friends to fill your feed with '
            'savings moments and updates. Stories live in the tray above.',
    };
    return Padding(
      padding: const EdgeInsets.fromLTRB(32, 24, 32, 40),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Container(
            width: 76,
            height: 76,
            decoration: BoxDecoration(
              color: kCard,
              shape: BoxShape.circle,
              border: Border.all(color: kPrimary.withValues(alpha: 0.35)),
            ),
            child: const Icon(Icons.auto_awesome,
                color: kAccent, size: 34),
          ),
          const SizedBox(height: 16),
          Text(title,
              textAlign: TextAlign.center,
              style: const TextStyle(
                  color: kTextDark,
                  fontSize: 17,
                  fontWeight: FontWeight.w800)),
          const SizedBox(height: 6),
          Text(body,
              textAlign: TextAlign.center,
              style: const TextStyle(
                  color: kTextMuted, fontSize: 13, height: 1.35)),
        ],
      ),
    );
  }

  List<Color> _gradient(String kind) => switch (kind) {
        'story' => const [Color(0xFF7C3AED), Color(0xFFDB2777)],
        'post' => const [Color(0xFF0284C7), Color(0xFF3730A3)],
        'saving' => const [Color(0xFF15803D), Color(0xFF065F46)],
        'goal' => const [Color(0xFF7C3AED), Color(0xFF4C1D95)],
        'streak' => const [Color(0xFFB45309), Color(0xFF7C2D12)],
        'no_spend' => const [Color(0xFF0F766E), Color(0xFF134E4A)],
        'deal' => const [Color(0xFFBE123C), Color(0xFF881337)],
        'price' => const [Color(0xFF1D4ED8), Color(0xFF1E3A8A)],
        'errand' => const [Color(0xFFC2410C), Color(0xFF9A3412)],
        'carpool' => const [Color(0xFF0369A1), Color(0xFF0C4A6E)],
        'pool' => const [Color(0xFF6D28D9), Color(0xFF4C1D95)],
        'split' => const [Color(0xFF0E7490), Color(0xFF155E75)],
        'sou_sou' => const [Color(0xFFA16207), Color(0xFF713F12)],
        'meetup' => const [Color(0xFFBE185D), Color(0xFF831843)],
        'community' => const [Color(0xFF4D7C0F), Color(0xFF365314)],
        'help' => const [Color(0xFF0E7490), Color(0xFF164E63)],
        _ => const [Color(0xFF3F3F46), Color(0xFF18181B)],
      };

  IconData _kindIcon(String kind) => switch (kind) {
        'story' => Icons.auto_stories_rounded,
        'post' => Icons.public_rounded,
        'saving' => Icons.savings_rounded,
        'goal' => Icons.flag_rounded,
        'streak' => Icons.local_fire_department_rounded,
        'no_spend' => Icons.event_available_rounded,
        'deal' => Icons.local_offer_rounded,
        'price' => Icons.price_change_rounded,
        'errand' => Icons.assignment_turned_in_rounded,
        'carpool' => Icons.directions_car_rounded,
        'pool' => Icons.inventory_2_rounded,
        'split' => Icons.call_split_rounded,
        'sou_sou' => Icons.groups_rounded,
        'meetup' => Icons.place_rounded,
        'community' => Icons.groups_rounded,
        'help' => Icons.volunteer_activism_rounded,
        _ => Icons.auto_awesome,
      };

  Widget _momentCard(Map<String, dynamic> m) {
    final kind = m['kind'] as String? ?? '';
    final id = m['id'] as String? ?? '';
    final cheered = hostIsMomentCheered(id);
    final count = (cheered ? 1 : 0) + hostMomentCheerCount(id);
    final name = (m['authorName'] as String? ?? '').trim().isEmpty
        ? (m['mine'] == true ? 'You' : 'Friend')
        : m['authorName'] as String;
    final handle = m['authorLabel'] as String? ?? '';
    final subtitle = [
      if ((m['place'] as String? ?? '').isNotEmpty) m['place'],
      m['ageLabel'],
    ].join(' · ');
    final badge = m['badge'] as String? ?? '';
    final title = m['title'] as String? ?? '';
    final body = m['body'] as String? ?? '';
    return Container(
      margin: const EdgeInsets.fromLTRB(12, 0, 12, 14),
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        color: kCard.withValues(alpha: 0.72),
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: Colors.white.withValues(alpha: 0.05)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 10, 4, 8),
            child: Row(
              children: [
                CircleAvatar(
                  radius: 19,
                  backgroundColor: _gradient(kind).first.withValues(alpha: 0.3),
                  child: Text(
                    name.isEmpty ? '?' : name.substring(0, 1).toUpperCase(),
                    style: const TextStyle(
                        color: kTextDark,
                        fontWeight: FontWeight.bold,
                        fontSize: 15),
                  ),
                ),
                const SizedBox(width: 9),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Flexible(
                            child: Text(name,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                    color: kTextDark,
                                    fontSize: 13.5,
                                    fontWeight: FontWeight.w700)),
                          ),
                          if (handle.isNotEmpty && handle != name) ...[
                            const SizedBox(width: 5),
                            Flexible(
                              child: Text(handle,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                      color: kPrimary,
                                      fontSize: 11.5,
                                      fontWeight: FontWeight.w600)),
                            ),
                          ],
                        ],
                      ),
                      const SizedBox(height: 1),
                      Text(subtitle,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                              color: kTextMuted, fontSize: 11)),
                    ],
                  ),
                ),
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
                  decoration: BoxDecoration(
                    color: _gradient(kind).first.withValues(alpha: 0.22),
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Text(m['kindLabel'] as String? ?? '',
                      style: const TextStyle(
                          color: Colors.white,
                          fontSize: 9.5,
                          fontWeight: FontWeight.w700)),
                ),
              ],
            ),
          ),
          GestureDetector(
            onTap: () => _open(m),
            behavior: HitTestBehavior.opaque,
            child: _banner(m, kind),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(4, 2, 6, 0),
            child: Row(
              children: [
                IconButton(
                  onPressed: () => _cheer(m),
                  tooltip: cheered ? 'Remove cheer' : 'Cheer',
                  icon: Icon(
                    cheered
                        ? Icons.favorite_rounded
                        : Icons.favorite_border_rounded,
                    color: cheered ? const Color(0xFFFF3040) : kTextDark,
                    size: 25,
                  ),
                ),
                if (count > 0)
                  Padding(
                    padding: const EdgeInsets.only(right: 2),
                    child: Text('$count',
                        style: const TextStyle(
                            color: kTextDark,
                            fontSize: 12.5,
                            fontWeight: FontWeight.w700)),
                  ),
                IconButton(
                  onPressed: () => _open(m),
                  tooltip: 'Open',
                  icon: const Icon(Icons.chat_bubble_outline_rounded,
                      color: kTextDark, size: 22),
                ),
                const Spacer(),
                if (badge.isNotEmpty &&
                    kind != 'story' &&
                    kind != 'post' &&
                    kind != 'goal' &&
                    kind != 'streak' &&
                    kind != 'no_spend')
                  Container(
                    margin: const EdgeInsets.only(right: 6),
                    padding:
                        const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
                    decoration: BoxDecoration(
                      color: _gradient(kind).first.withValues(alpha: 0.28),
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: Text(badge,
                        style: const TextStyle(
                            color: Colors.white,
                            fontSize: 11.5,
                            fontWeight: FontWeight.w700)),
                  ),
              ],
            ),
          ),
          if (kind == 'post' && title.isNotEmpty)
            Padding(
              padding: const EdgeInsets.fromLTRB(14, 0, 14, 14),
              child: Text(title,
                  maxLines: 8,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                      color: kTextDark, fontSize: 13.5, height: 1.35)),
            )
          else if (kind != 'post')
            Padding(
              padding: const EdgeInsets.fromLTRB(14, 0, 14, 12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(title,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                          color: kTextDark,
                          fontSize: 13,
                          fontWeight: FontWeight.w500)),
                  if (body.isNotEmpty) ...[
                    const SizedBox(height: 3),
                    Text(body,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                            color: kTextMuted,
                            fontSize: 12.5,
                            height: 1.3)),
                  ],
                ],
              ),
            ),
        ],
      ),
    );
  }

  Widget _banner(Map<String, dynamic> m, String kind) {
    final image = m['image'] as String? ?? '';
    final isPost = kind == 'post';
    if (image.isNotEmpty && (kind == 'story' || isPost)) {
      return ClipRRect(
        borderRadius: BorderRadius.circular(0),
        child: hostStoryImage(image,
            width: double.infinity, height: isPost ? 270 : 230),
      );
    }
    final colors = _gradient(kind);
    final badge = m['badge'] as String? ?? '';
    final title = m['title'] as String? ?? '';
    final headline = badge.isNotEmpty ? badge : title;
    final subline = badge.isNotEmpty ? title : '';
    return Container(
      height: 124,
      width: double.infinity,
      decoration: BoxDecoration(
        gradient: LinearGradient(
          colors: colors,
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16),
        child: Row(
          children: [
            Container(
              width: 52,
              height: 52,
              decoration: BoxDecoration(
                color: Colors.white.withValues(alpha: 0.18),
                borderRadius: BorderRadius.circular(16),
              ),
              child: Icon(_kindIcon(kind), color: Colors.white, size: 27),
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(headline,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                          color: Colors.white,
                          fontSize: badge.isNotEmpty ? 25 : 18,
                          fontWeight: FontWeight.w900,
                          height: 1.1)),
                  if (subline.isNotEmpty) ...[
                    const SizedBox(height: 4),
                    Text(subline,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                            color: Colors.white.withValues(alpha: 0.86),
                            fontSize: 13.5,
                            fontWeight: FontWeight.w600)),
                  ],
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
