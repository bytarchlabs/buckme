import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/material.dart';

import 'package:buckme_savings/data/app_data.dart';
import 'package:buckme_savings/models/feed.dart';
import 'package:buckme_savings/models/social.dart';
import 'package:buckme_savings/services/feed_service.dart';
import 'package:buckme_savings/services/friend_service.dart';
import 'package:buckme_savings/services/story_image.dart';
import 'package:buckme_savings/services/story_service.dart';
import 'package:buckme_savings/theme/app_theme.dart';
import 'package:buckme_savings/widgets/app_toast.dart';
import 'package:buckme_savings/widgets/location_preview.dart';
import 'package:buckme_savings/widgets/share_moment_sheet.dart';
import 'package:buckme_savings/widgets/user_avatar.dart';

/// One story positioned in the flattened viewer queue.
class _ViewerStory {
  const _ViewerStory({required this.story, required this.groupKey});
  final Story story;
  final String groupKey;
}

/// Full-screen, Instagram-style viewer for the 24h stories.
///
/// [startKey] is the story group to open first ("me" for our stories, or the
/// author's peer id/name). [startStoryId] opens one story inside that group
/// (used by buckme://story deep links). Swiping taps advance through the group
/// and then on to the next author's stories.
class StoryViewerScreen extends StatefulWidget {
  const StoryViewerScreen({super.key, this.startKey, this.startStoryId});

  final String? startKey;

  /// Raw story id to show first, when it is still live.
  final String? startStoryId;

  @override
  State<StoryViewerScreen> createState() => _StoryViewerScreenState();
}

class _StoryViewerScreenState extends State<StoryViewerScreen> {
  static const Duration _storyDuration = Duration(seconds: 5);

  final List<_ViewerStory> _items = [];
  int _index = 0;
  Timer? _timer;

  static const List<List<Color>> _backgrounds = [
    [Color(0xFF4C1D95), Color(0xFF1E1B4B)],
    [Color(0xFF7C2D12), Color(0xFF3B0764)],
    [Color(0xFF134E4A), Color(0xFF1E1B4B)],
    [Color(0xFF831843), Color(0xFF2E1065)],
    [Color(0xFF1E3A8A), Color(0xFF4C1D95)],
  ];

  @override
  void initState() {
    super.initState();
    _load();
    _scheduleNext();
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  void _load() {
    _items.clear();
    final groups = FeedService.storyGroups();
    final startKey = widget.startKey;
    final startStoryId = widget.startStoryId?.trim() ?? '';
    var startIndex = 0;
    var found = false;
    for (final entry in groups.entries) {
      if (!found && startKey != null && entry.key == startKey) {
        startIndex = _items.length;
        found = true;
      }
      for (final s in entry.value) {
        _items.add(_ViewerStory(story: s, groupKey: entry.key));
      }
    }
    // A deep link points at one story: open exactly that one.
    if (startStoryId.isNotEmpty) {
      final i = _items.indexWhere((item) => item.story.id == startStoryId);
      if (i >= 0) {
        _index = i;
        return;
      }
    }
    if (!found) startIndex = 0;
    _index = _items.isEmpty
        ? 0
        : startIndex.clamp(0, _items.length - 1).toInt();
  }

  void _scheduleNext() {
    _timer?.cancel();
    if (_items.isEmpty) return;
    _timer = Timer(_storyDuration, _next);
  }

  void _next() {
    if (!mounted) return;
    if (_index + 1 < _items.length) {
      setState(() => _index++);
      _scheduleNext();
    } else {
      Navigator.maybePop(context);
    }
  }

  void _prev() {
    if (!mounted) return;
    if (_index > 0) {
      setState(() => _index--);
      _scheduleNext();
    } else {
      _scheduleNext();
    }
  }

  Uint8List? _photo(Story s) {
    final raw = s.imageBase64;
    if (raw == null || raw.isEmpty) return null;
    try {
      return decodeStoryImage(raw);
    } catch (_) {
      return null;
    }
  }

  ({String name, String handle}) _author(Story s) {
    if (s.mine) {
      final n = AppData.instance.userName.trim();
      final h = AppData.instance.userHandle.trim();
      return (name: n.isEmpty ? 'You' : n, handle: h);
    }
    for (final f in AppData.instance.friends) {
      if (f.peerId.isNotEmpty && f.peerId == s.authorPeerId) {
        return (name: f.name.trim().isEmpty ? 'Friend' : f.name.trim(), handle: f.username.trim());
      }
    }
    return (name: s.author.trim().isEmpty ? 'Friend' : s.author.trim(), handle: '');
  }

  bool _isMine(Story s) {
    final me = AppData.instance.peerId;
    return s.mine || (me.isNotEmpty && s.authorPeerId == me);
  }

  String _age(int timestamp) {
    final diff = DateTime.now()
        .difference(DateTime.fromMillisecondsSinceEpoch(timestamp));
    if (diff.inMinutes < 1) return 'now';
    if (diff.inMinutes < 60) return '${diff.inMinutes}m ago';
    return '${diff.inHours}h ago';
  }

  Future<void> _toggleCheer(Story s) async {
    final momentId = 'story-${s.id}';
    final nowCheered = await AppData.instance.toggleCheer(momentId);
    if (!mounted) return;
    if (nowCheered && !_isMine(s) && s.authorPeerId.isNotEmpty) {
      final title = s.caption.trim().isEmpty ? s.placeName.trim() : s.caption.trim();
      unawaited(FriendService.instance.cheer(
        peerId: s.authorPeerId,
        momentId: momentId,
        title: title,
      ));
    }
    setState(() {});
  }

  /// Builds a feed moment for a story so the share sheet can send it around.
  FeedMoment _momentFor(Story s) {
    final author = _author(s);
    final group = FeedService.storyGroupKey(s);
    return FeedMoment(
      id: 'story-${s.id}',
      kind: FeedKind.story,
      createdAt: s.timestamp,
      title: s.placeName.trim().isEmpty ? 'Story' : s.placeName.trim(),
      body: s.caption.trim(),
      authorPeerId: s.authorPeerId,
      authorName: author.name,
      authorHandle: author.handle,
      place: s.address.trim(),
      imageBase64: s.imageBase64,
      route: '/story-viewer',
      routeArgs: group,
      mine: _isMine(s),
      storyKey: group,
      localOnly: _isMine(s) && !s.isPublic,
      lat: s.hasCoords ? s.lat : null,
      lng: s.hasCoords ? s.lng : null,
      storyId: s.id,
    );
  }

  Future<void> _share(Story s) async {
    _timer?.cancel();
    await showShareMomentSheet(context, _momentFor(s));
    if (mounted) _scheduleNext();
  }

  Future<void> _delete(Story s) async {
    _timer?.cancel();
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: AppTheme.card,
        title: const Text(
          'Delete story?',
          style: TextStyle(color: AppTheme.textDark, fontSize: 17),
        ),
        content: const Text(
          'It disappears from your feed and from friends right away.',
          style: TextStyle(color: AppTheme.textMuted, fontSize: 13),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Keep'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text(
              'Delete',
              style: TextStyle(color: Color(0xFFFF3040)),
            ),
          ),
        ],
      ),
    );
    if (confirmed != true) {
      if (mounted) _scheduleNext();
      return;
    }
    await StoryService.instance.delete(s.id);
    if (!mounted) return;
    AppToast.success(context, 'Story deleted');
    _load();
    if (_items.isEmpty) {
      Navigator.maybePop(context);
      return;
    }
    setState(() => _index = _index.clamp(0, _items.length - 1).toInt());
    _scheduleNext();
  }

  @override
  Widget build(BuildContext context) {
    if (_items.isEmpty) return _buildEmpty();
    final item = _items[_index];
    final story = item.story;
    final author = _author(story);
    final mine = _isMine(story);
    final photo = _photo(story);
    final palette =
        _backgrounds[item.groupKey.hashCode.abs() % _backgrounds.length];

    // Segment range for the current author's stories.
    var groupStart = _index;
    while (groupStart > 0 && _items[groupStart - 1].groupKey == item.groupKey) {
      groupStart--;
    }
    var groupEnd = _index;
    while (groupEnd + 1 < _items.length &&
        _items[groupEnd + 1].groupKey == item.groupKey) {
      groupEnd++;
    }
    final segments = groupEnd - groupStart + 1;
    final currentSegment = _index - groupStart;

    final momentId = 'story-${story.id}';
    final cheered = AppData.instance.isCheered(momentId);
    final cheers =
        (cheered ? 1 : 0) + FriendService.instance.cheerCountFor(momentId);

    final placeIcon = switch (story.place) {
      StoryPlace.atm => Icons.atm_rounded,
      StoryPlace.terminal => Icons.directions_bus_rounded,
      StoryPlace.other => Icons.place_rounded,
    };

    return Scaffold(
      backgroundColor: Colors.black,
      body: LayoutBuilder(
        builder: (context, constraints) {
          final width = constraints.maxWidth;
          return GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTapUp: (details) {
              if (details.localPosition.dx < width * 0.32) {
                _prev();
              } else {
                _next();
              }
            },
            onLongPressStart: (_) => _timer?.cancel(),
            onLongPressEnd: (_) => _scheduleNext(),
            child: Stack(
              fit: StackFit.expand,
              children: [
                // Background: photo when present, warm gradient otherwise.
                if (photo != null)
                  Image.memory(
                    photo,
                    fit: BoxFit.cover,
                    gaplessPlayback: true,
                    errorBuilder: (_, __, ___) => _gradient(palette, story, placeIcon),
                  )
                else
                  _gradient(palette, story, placeIcon),
                // Readability overlays.
                const DecoratedBox(
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                      colors: [
                        Color(0x99000000),
                        Color(0x00000000),
                        Color(0x00000000),
                        Color(0xCC000000),
                      ],
                      stops: [0.0, 0.22, 0.55, 1.0],
                    ),
                  ),
                ),
                // Top: progress segments + author row.
                SafeArea(
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(10, 8, 6, 0),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: List.generate(segments, (i) {
                            final done = i <= currentSegment;
                            return Expanded(
                              child: Container(
                                height: 3,
                                margin: const EdgeInsets.symmetric(horizontal: 1.5),
                                decoration: BoxDecoration(
                                  color: done
                                      ? Colors.white
                                      : Colors.white.withValues(alpha: 0.32),
                                  borderRadius: BorderRadius.circular(2),
                                ),
                              ),
                            );
                          }),
                        ),
                        const SizedBox(height: 10),
                        Row(
                          children: [
                            UserAvatar(
                              name: author.name,
                              imageBase64: story.imageBase64,
                              size: 36,
                            ),
                            const SizedBox(width: 9),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    author.name,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(
                                      color: Colors.white,
                                      fontSize: 13,
                                      fontWeight: FontWeight.w700,
                                    ),
                                  ),
                                  Text(
                                    [
                                      if (author.handle.isNotEmpty) '@${author.handle}',
                                      _age(story.timestamp),
                                    ].join(' · '),
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(
                                      color: Colors.white70,
                                      fontSize: 11,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            IconButton(
                              onPressed: () => Navigator.maybePop(context),
                              tooltip: 'Close',
                              icon: const Icon(Icons.close, color: Colors.white),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ),
                // Bottom: place + caption + cheer.
                Positioned(
                  left: 0,
                  right: 0,
                  bottom: 0,
                  child: SafeArea(
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(16, 0, 8, 14),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Row(
                            children: [
                              Container(
                                padding: const EdgeInsets.symmetric(
                                    horizontal: 8, vertical: 4),
                                decoration: BoxDecoration(
                                  color: Colors.black.withValues(alpha: 0.45),
                                  borderRadius: BorderRadius.circular(20),
                                ),
                                child: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Icon(placeIcon, color: Colors.white, size: 14),
                                    const SizedBox(width: 4),
                                    ConstrainedBox(
                                      constraints: BoxConstraints(
                                        maxWidth: width - 120,
                                      ),
                                      child: Text(
                                        story.placeName.trim().isEmpty
                                            ? 'Story'
                                            : story.placeName.trim(),
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: const TextStyle(
                                          color: Colors.white,
                                          fontSize: 12,
                                          fontWeight: FontWeight.w600,
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                              if (mine) ...[
                                const SizedBox(width: 6),
                                Container(
                                  padding: const EdgeInsets.symmetric(
                                      horizontal: 8, vertical: 4),
                                  decoration: BoxDecoration(
                                    color: Colors.black.withValues(alpha: 0.45),
                                    borderRadius: BorderRadius.circular(20),
                                  ),
                                  child: Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      Icon(
                                        story.isPublic
                                            ? Icons.public_rounded
                                            : Icons.lock_outline_rounded,
                                        color: Colors.white,
                                        size: 13,
                                      ),
                                      const SizedBox(width: 4),
                                      Text(
                                        story.isPublic ? 'Public' : 'Local only',
                                        style: const TextStyle(
                                          color: Colors.white,
                                          fontSize: 11,
                                          fontWeight: FontWeight.w600,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ],
                              const Spacer(),
                              if (story.hasCoords)
                                Padding(
                                  padding: const EdgeInsets.only(right: 4),
                                  child: LocationPreview(
                                    lat: story.lat,
                                    lng: story.lng,
                                    size: 40,
                                  ),
                                ),
                            ],
                          ),
                          if (story.address.trim().isNotEmpty) ...[
                            const SizedBox(height: 6),
                            Text(
                              story.address.trim(),
                              style: const TextStyle(
                                color: Colors.white70,
                                fontSize: 11,
                              ),
                            ),
                          ],
                          if (story.caption.trim().isNotEmpty) ...[
                            const SizedBox(height: 8),
                            ConstrainedBox(
                              constraints: BoxConstraints(maxWidth: width - 80),
                              child: Text(
                                story.caption.trim(),
                                style: const TextStyle(
                                  color: Colors.white,
                                  fontSize: 14,
                                  height: 1.3,
                                  fontWeight: FontWeight.w500,
                                ),
                              ),
                            ),
                          ],
                          const SizedBox(height: 6),
                          Row(
                            children: [
                              Text(
                                mine ? 'Your story' : 'Tap sides to move',
                                style: const TextStyle(
                                  color: Colors.white54,
                                  fontSize: 11,
                                ),
                              ),
                              const Spacer(),
                              IconButton(
                                onPressed: () => _share(story),
                                tooltip: 'Share',
                                icon: const Icon(Icons.send_outlined,
                                    color: Colors.white, size: 23),
                              ),
                              if (mine)
                                IconButton(
                                  onPressed: () => _delete(story),
                                  tooltip: 'Delete',
                                  icon: const Icon(Icons.delete_outline,
                                      color: Colors.white, size: 23),
                                ),
                              if (cheers > 0)
                                Padding(
                                  padding: const EdgeInsets.only(right: 4),
                                  child: Text(
                                    '$cheers',
                                    style: const TextStyle(
                                      color: Colors.white,
                                      fontSize: 12,
                                      fontWeight: FontWeight.w700,
                                    ),
                                  ),
                                ),
                              IconButton(
                                onPressed: () => _toggleCheer(story),
                                tooltip: 'Cheer',
                                icon: Icon(
                                  cheered
                                      ? Icons.favorite_rounded
                                      : Icons.favorite_border_rounded,
                                  color: cheered
                                      ? const Color(0xFFFF3040)
                                      : Colors.white,
                                  size: 26,
                                ),
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ],
            ),
          );
        },
      ),
    );
  }

  Widget _gradient(List<Color> palette, Story story, IconData placeIcon) {
    return DecoratedBox(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          colors: palette,
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ),
      ),
      child: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 96,
              height: 96,
              decoration: BoxDecoration(
                color: Colors.white.withValues(alpha: 0.14),
                shape: BoxShape.circle,
              ),
              child: Icon(placeIcon, color: Colors.white, size: 46),
            ),
            const SizedBox(height: 14),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 28),
              child: Text(
                story.placeName.trim().isEmpty ? 'Story' : story.placeName.trim(),
                textAlign: TextAlign.center,
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 20,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildEmpty() {
    return Scaffold(
      backgroundColor: AppTheme.bg,
      body: SafeArea(
        child: Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.auto_stories_outlined,
                  color: AppTheme.textMuted, size: 48),
              const SizedBox(height: 12),
              const Text('No live stories',
                  style: TextStyle(
                      color: AppTheme.textDark,
                      fontSize: 16,
                      fontWeight: FontWeight.w700)),
              const SizedBox(height: 6),
              const Text('Stories disappear after 24 hours.',
                  style: TextStyle(color: AppTheme.textMuted, fontSize: 12)),
              const SizedBox(height: 16),
              FilledButton(
                onPressed: () => Navigator.maybePop(context),
                style: FilledButton.styleFrom(backgroundColor: AppTheme.primary),
                child: const Text('Close'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
