import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import 'package:buckme_savings/data/app_data.dart';
import 'package:buckme_savings/extensions/icon_names.dart';
import 'package:buckme_savings/extensions/manager.dart';
import 'package:buckme_savings/models/feed.dart';
import 'package:buckme_savings/models/social.dart';
import 'package:buckme_savings/services/feed_service.dart';
import 'package:buckme_savings/services/friend_service.dart';
import 'package:buckme_savings/services/extension_launcher.dart';
import 'package:buckme_savings/services/story_image.dart';
import 'package:buckme_savings/services/post_service.dart';
import 'package:buckme_savings/services/story_service.dart';
import 'package:buckme_savings/services/tip_store.dart';
import 'package:buckme_savings/theme/app_theme.dart';
import 'package:buckme_savings/widgets/app_toast.dart';
import 'package:buckme_savings/widgets/post_composer.dart';
import 'package:buckme_savings/widgets/share_moment_sheet.dart';
import 'package:buckme_savings/widgets/story_composer.dart';
import 'package:buckme_savings/widgets/user_avatar.dart';

enum _FeedFilter { all, friends, publicPosts, money }

/// Instagram-style home feed: stories at the top, then a stream of money
/// moments from the user's own data and friends' shared updates.
class FeedScreen extends StatefulWidget {
  const FeedScreen({super.key, this.onOpenFriends, this.onOpenBucks});

  /// Jumps to the Friends tab (used by the empty states and story tray).
  final VoidCallback? onOpenFriends;

  /// Jumps to the Bucks tab (used by the empty Money state).
  final VoidCallback? onOpenBucks;

  @override
  State<FeedScreen> createState() => _FeedScreenState();
}

class _FeedScreenState extends State<FeedScreen> {
  final List<StreamSubscription<dynamic>> _subs = [];
  Timer? _clock;
  _FeedFilter _filter = _FeedFilter.all;

  @override
  void initState() {
    super.initState();
    final svc = FriendService.instance;
    _subs.add(svc.friendUpdates.listen((_) => _bump()));
    _subs.add(svc.incomingStories.listen((_) => _bump()));
    _subs.add(svc.incomingPosts.listen((_) => _bump()));
    _subs.add(svc.cheerUpdates.listen((_) => _bump()));
    // Keeps "5m" age labels and expired stories fresh while the tab is open.
    _clock = Timer.periodic(const Duration(minutes: 1), (_) => _bump());
  }

  @override
  void dispose() {
    for (final s in _subs) {
      s.cancel();
    }
    _clock?.cancel();
    super.dispose();
  }

  void _bump() {
    if (mounted) setState(() {});
  }

  Future<void> _refresh() async {
    _bump();
    await Future<void>.delayed(const Duration(milliseconds: 350));
  }

  Future<void> _cheer(FeedMoment m) async {
    final nowCheered = await AppData.instance.toggleCheer(m.id);
    if (!mounted) return;
    if (nowCheered && !m.mine && m.authorPeerId.isNotEmpty) {
      unawaited(FriendService.instance.cheer(
        peerId: m.authorPeerId,
        momentId: m.id,
        title: m.title,
      ));
    }
  }

  Future<void> _share(FeedMoment m) async {
    await showShareMomentSheet(context, m);
  }

  /// Lets the author take down their own story or public post. The viewer and
  /// every friend's feed drop it too (see FriendService.removeStory /
  /// removePost).
  Future<void> _delete(FeedMoment m) async {
    final isStory = m.kind == FeedKind.story;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: AppTheme.card,
        title: Text(
          isStory ? 'Delete story?' : 'Delete post?',
          style: const TextStyle(color: AppTheme.textDark, fontSize: 17),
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
    if (confirmed != true || !mounted) return;
    final rawId = m.id.startsWith('story-') || m.id.startsWith('post-')
        ? m.id.substring(m.id.indexOf('-') + 1)
        : m.id;
    if (isStory) {
      await StoryService.instance.delete(rawId);
    } else {
      await PostService.instance.delete(rawId);
    }
    if (!mounted) return;
    AppToast.success(context, isStory ? 'Story deleted' : 'Post deleted');
    _bump();
  }

  void _open(FeedMoment m) {
    if (m.kind == FeedKind.post) {
      Navigator.pushNamed(context, '/post-viewer', arguments: m);
      return;
    }
    final route = m.route;
    if (route == null || route.isEmpty) return;
    Navigator.pushNamed(context, route, arguments: m.routeArgs);
  }

  Future<void> _showCreateSheet() async {
    final choice = await showModalBottomSheet<_CreateChoice>(
      context: context,
      backgroundColor: Colors.transparent,
      builder: (_) => const _CreateSheet(),
    );
    if (!mounted || choice == null) return;
    if (choice == _CreateChoice.story) {
      await _composeStory();
    } else {
      await _composePost();
    }
  }

  Future<void> _composeStory() async {
    await showStoryComposerHere(context);
    _bump();
  }

  Future<void> _composePost() async {
    await showPostComposer(context);
    _bump();
  }

  void _openFriends() {
    final cb = widget.onOpenFriends;
    if (cb != null) {
      cb();
    } else {
      Navigator.pushNamed(context, '/friends');
    }
  }

  String _storyGroupLabel(String key, List<Story> stories) {
    if (key == 'me') return 'Your story';
    for (final f in AppData.instance.friends) {
      if (f.peerId.isNotEmpty && f.peerId == key) {
        final h = f.handle;
        if (h.isNotEmpty) return h;
        final n = f.name.trim();
        return n.isEmpty ? 'Friend' : n;
      }
    }
    final raw = stories.isNotEmpty ? stories.last.author.trim() : '';
    return raw.isEmpty ? 'Friend' : raw;
  }

  @override
  Widget build(BuildContext context) {
    final data = context.watch<AppData>();
    final moments = FeedService.build();
    final filtered = moments.where((m) {
      // Stories live in the tray at the top, like Instagram, not in the feed.
      if (m.kind == FeedKind.story) return false;
      return switch (_filter) {
        _FeedFilter.all => true,
        _FeedFilter.friends => !m.mine && m.kind != FeedKind.post,
        _FeedFilter.publicPosts => m.kind == FeedKind.post,
        _FeedFilter.money => m.isMoney,
      };
    }).toList();
    final groups = FeedService.storyGroups();

    return Scaffold(
      backgroundColor: AppTheme.bg,
      body: SafeArea(
        bottom: false,
        child: RefreshIndicator(
          onRefresh: _refresh,
          color: AppTheme.primary,
          backgroundColor: AppTheme.card,
          child: CustomScrollView(
            physics: const AlwaysScrollableScrollPhysics(),
            slivers: [
              SliverToBoxAdapter(child: _header()),
              SliverToBoxAdapter(child: _storiesTray(groups)),
              SliverToBoxAdapter(child: _filters()),
              if (filtered.isEmpty)
                SliverFillRemaining(
                  hasScrollBody: false,
                  child: _emptyState(),
                )
              else
                SliverPadding(
                  padding: const EdgeInsets.only(top: 4, bottom: 24),
                  sliver: SliverList(
                    delegate: SliverChildBuilderDelegate(
                      (context, i) {
                        final m = filtered[i];
                        final cheered = data.isCheered(m.id);
                        final count = (cheered ? 1 : 0) +
                            FriendService.instance.cheerCountFor(m.id);
                        return _MomentCard(
                          key: ValueKey('moment-${m.id}'),
                          moment: m,
                          cheered: cheered,
                          cheerCount: count,
                          onCheer: () => _cheer(m),
                          onOpen: () => _open(m),
                          onShare: () => _share(m),
                          onDelete: m.mine &&
                                  (m.kind == FeedKind.story ||
                                      m.kind == FeedKind.post)
                              ? () => _delete(m)
                              : null,
                        );
                      },
                      childCount: filtered.length,
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _header() {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 6, 2),
      child: Row(
        children: [
          Image.asset('assets/icon.jpg', width: 30, height: 30),
          const SizedBox(width: 8),
          const Text(
            'BuckMe',
            style: TextStyle(
              fontSize: 24,
              fontWeight: FontWeight.w900,
              fontStyle: FontStyle.italic,
              color: AppTheme.textDark,
              letterSpacing: 0.2,
            ),
          ),
          const Spacer(),
          IconButton(
            onPressed: _showCreateSheet,
            tooltip: 'Create story or post',
            icon: const Icon(Icons.add_circle_outline_rounded,
                color: AppTheme.textDark, size: 26),
          ),
          IconButton(
            onPressed: () async {
              await Navigator.pushNamed(context, '/messages');
              _bump();
            },
            tooltip: 'Messages',
            icon: Builder(builder: (context) {
              final unread = context.watch<AppData>().unreadMessages.length;
              return Badge(
                isLabelVisible: unread > 0,
                label: Text('$unread'),
                backgroundColor: AppTheme.primary,
                child: const Icon(Icons.forum_outlined,
                    color: AppTheme.textDark, size: 24),
              );
            }),
          ),
          ListenableBuilder(
            listenable: TipStore.instance,
            builder: (context, _) {
              final unread = TipStore.instance.unreadCount;
              return IconButton(
                onPressed: () async {
                  await Navigator.pushNamed(context, '/tips');
                  _bump();
                },
                tooltip: 'Tips',
                icon: Badge(
                  isLabelVisible: unread > 0,
                  label: Text('$unread'),
                  backgroundColor: AppTheme.primary,
                  child: const Icon(Icons.lightbulb_outline,
                      color: AppTheme.textDark, size: 25),
                ),
              );
            },
          ),
          IconButton(
            onPressed: () => Navigator.pushNamed(context, '/updates'),
            tooltip: 'Updates',
            icon: const Icon(Icons.notifications_none_rounded,
                color: AppTheme.textDark, size: 26),
          ),
          for (final ext
              in ExtensionManager.instance.contributorsTo('feed.appBarAction'))
            IconButton(
              onPressed: () => launchExtension(context, ext.manifest.id),
              tooltip: ext.manifest.contributions
                      .firstInSlot('feed.appBarAction')!
                      .label,
              icon: Icon(
                  bridgedIconByName(ext.manifest.contributions
                              .firstInSlot('feed.appBarAction')!
                              .iconName) ??
                      Icons.extension_outlined,
                  color: AppTheme.textDark,
                  size: 25),
            ),
        ],
      ),
    );
  }

  Widget _storiesTray(Map<String, List<Story>> groups) {
    final tiles = <Widget>[];
    final mine = groups['me'];
    tiles.add(_StoryTile(
      label: 'Your story',
      avatar: mine == null
          ? UserAvatar(
              name: AppData.instance.userName,
              size: 68,
              icon: Icons.add,
            )
          : UserAvatar(
              name: AppData.instance.userName,
              imageBase64: mine.last.imageBase64,
              size: 68,
              ring: true,
            ),
      onTap: mine == null
          ? _composeStory
          : () => Navigator.pushNamed(context, '/story-viewer',
              arguments: 'me'),
    ));
    for (final entry in groups.entries) {
      if (entry.key == 'me') continue;
      final list = entry.value;
      final first = list.last;
      tiles.add(_StoryTile(
        label: _storyGroupLabel(entry.key, list),
        avatar: UserAvatar(
          name: first.author,
          imageBase64: first.imageBase64,
          size: 68,
          ring: true,
        ),
        onTap: () => Navigator.pushNamed(context, '/story-viewer',
            arguments: entry.key),
      ));
    }
    if (groups.keys.where((k) => k != 'me').isEmpty) {
      tiles.add(_StoryTile(
        label: 'Add friends',
        avatar: const UserAvatar(
          name: 'Add',
          size: 68,
          icon: Icons.person_add_alt_1,
          background: Color(0xFF334155),
        ),
        onTap: _openFriends,
      ));
    }

    return SizedBox(
      height: 106,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.fromLTRB(14, 8, 14, 4),
        itemCount: tiles.length,
        separatorBuilder: (_, __) => const SizedBox(width: 12),
        itemBuilder: (_, i) => tiles[i],
      ),
    );
  }

  Widget _filters() {
    Widget chip(String label, IconData icon, _FeedFilter filter) {
      final selected = _filter == filter;
      return Expanded(
        child: GestureDetector(
          onTap: () => setState(() => _filter = filter),
          behavior: HitTestBehavior.opaque,
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 180),
            padding: const EdgeInsets.symmetric(vertical: 8),
            margin: const EdgeInsets.symmetric(horizontal: 4),
            decoration: BoxDecoration(
              color: selected
                  ? AppTheme.primary
                  : AppTheme.card.withValues(alpha: 0.7),
              borderRadius: BorderRadius.circular(20),
              border: Border.all(
                color: selected
                    ? AppTheme.primary
                    : Colors.white.withValues(alpha: 0.08),
              ),
            ),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Icon(icon,
                    size: 15,
                    color: selected ? Colors.white : AppTheme.textMuted),
                const SizedBox(width: 5),
                Flexible(
                  child: Text(
                    label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w700,
                      color: selected ? Colors.white : AppTheme.textMuted,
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
          chip('All', Icons.grid_view_rounded, _FeedFilter.all),
          chip('Friends', Icons.people_outline_rounded, _FeedFilter.friends),
          chip('Public', Icons.public_rounded, _FeedFilter.publicPosts),
          chip('Money', Icons.savings_outlined, _FeedFilter.money),
        ],
      ),
    );
  }

  Widget _emptyState() {
    final title = switch (_filter) {
      _FeedFilter.friends => 'No friend moments yet',
      _FeedFilter.publicPosts => 'No public posts yet',
      _FeedFilter.money => 'No money moments yet',
      _FeedFilter.all => 'Your feed is quiet',
    };
    final body = switch (_filter) {
      _FeedFilter.friends =>
        'Add friends over the peer network to see the deals, pools, '
            'errands and posts they share here.',
      _FeedFilter.publicPosts =>
        'Public posts from anyone on BuckMe pop up here for 24 hours. '
            'Write one to get the feed going - no friendship needed.',
      _FeedFilter.money =>
        'Savings deposits, goal progress, deals, pools and splits '
            'show up here as you use BuckMe.',
      _FeedFilter.all =>
        'Share a public post, or add friends to fill your feed with '
            'savings moments and updates. Stories live in the tray above.',
    };
    final actions = <Widget>[];
    if (_filter == _FeedFilter.friends) {
      actions.add(FilledButton.icon(
        onPressed: _openFriends,
        icon: const Icon(Icons.person_add_alt_1, size: 17),
        label: const Text('Find friends'),
        style: FilledButton.styleFrom(backgroundColor: AppTheme.primary),
      ));
    } else if (_filter == _FeedFilter.publicPosts) {
      actions.add(FilledButton.icon(
        onPressed: _composePost,
        icon: const Icon(Icons.public_rounded, size: 17),
        label: const Text('Write a public post'),
        style: FilledButton.styleFrom(backgroundColor: AppTheme.primary),
      ));
    } else if (_filter == _FeedFilter.money) {
      final openBucks = widget.onOpenBucks;
      if (openBucks != null) {
        actions.add(FilledButton.icon(
          onPressed: openBucks,
          icon: const Icon(Icons.savings_outlined, size: 17),
          label: const Text('Open Bucks'),
          style: FilledButton.styleFrom(backgroundColor: AppTheme.primary),
        ));
      }
    } else {
      actions.add(FilledButton.icon(
        onPressed: _showCreateSheet,
        icon: const Icon(Icons.add_circle_outline_rounded, size: 17),
        label: const Text('Share a post or story'),
        style: FilledButton.styleFrom(backgroundColor: AppTheme.primary),
      ));
      actions.add(const SizedBox(height: 8));
      actions.add(OutlinedButton.icon(
        onPressed: _openFriends,
        icon: const Icon(Icons.person_add_alt_1, size: 17),
        label: const Text('Find friends'),
        style: OutlinedButton.styleFrom(
          foregroundColor: AppTheme.textDark,
          side: const BorderSide(color: AppTheme.locked),
        ),
      ));
    }
    return Padding(
      padding: const EdgeInsets.fromLTRB(32, 24, 32, 40),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Container(
            width: 76,
            height: 76,
            decoration: BoxDecoration(
              color: AppTheme.card,
              shape: BoxShape.circle,
              border: Border.all(color: AppTheme.primary.withValues(alpha: 0.35)),
            ),
            child: const Icon(Icons.auto_awesome_rounded,
                color: AppTheme.accent, size: 34),
          ),
          const SizedBox(height: 16),
          Text(title,
              textAlign: TextAlign.center,
              style: const TextStyle(
                  color: AppTheme.textDark,
                  fontSize: 17,
                  fontWeight: FontWeight.w800)),
          const SizedBox(height: 6),
          Text(body,
              textAlign: TextAlign.center,
              style: const TextStyle(
                  color: AppTheme.textMuted, fontSize: 13, height: 1.35)),
          const SizedBox(height: 18),
          ...actions,
        ],
      ),
    );
  }
}

enum _CreateChoice { story, post }

class _CreateSheet extends StatelessWidget {
  const _CreateSheet();

  @override
  Widget build(BuildContext context) {
    final bottom = MediaQuery.of(context).padding.bottom;
    return Container(
      padding: EdgeInsets.fromLTRB(16, 12, 16, 16 + bottom),
      decoration: const BoxDecoration(
        color: AppTheme.bg,
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Center(
            child: Container(
              width: 40,
              height: 4,
              decoration: BoxDecoration(
                color: AppTheme.locked,
                borderRadius: BorderRadius.circular(2),
              ),
            ),
          ),
          const SizedBox(height: 14),
          const Text(
            'Create',
            style: TextStyle(
              color: AppTheme.textDark,
              fontSize: 17,
              fontWeight: FontWeight.w800,
            ),
          ),
          const SizedBox(height: 2),
          const Text(
            'Stories and posts both disappear after 24 hours.',
            style: TextStyle(color: AppTheme.textMuted, fontSize: 12),
          ),
          const SizedBox(height: 14),
          _CreateOption(
            icon: Icons.auto_stories_rounded,
            colors: const [Color(0xFF7C3AED), Color(0xFFDB2777)],
            title: 'Story',
            subtitle: 'Add a photo or note at a place. Shared with friends '
                'for 24 hours.',
            onTap: () => Navigator.pop(context, _CreateChoice.story),
          ),
          const SizedBox(height: 10),
          _CreateOption(
            icon: Icons.public_rounded,
            colors: const [Color(0xFF0284C7), Color(0xFF3730A3)],
            title: 'Public post',
            subtitle: 'Share text or a photo with everyone on BuckMe. Public '
                '- no friendship needed - and live for 24 hours.',
            onTap: () => Navigator.pop(context, _CreateChoice.post),
          ),
        ],
      ),
    );
  }
}

class _CreateOption extends StatelessWidget {
  const _CreateOption({
    required this.icon,
    required this.colors,
    required this.title,
    required this.subtitle,
    required this.onTap,
  });

  final IconData icon;
  final List<Color> colors;
  final String title;
  final String subtitle;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(16),
        child: Container(
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: AppTheme.card.withValues(alpha: 0.8),
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: Colors.white.withValues(alpha: 0.06)),
          ),
          child: Row(
            children: [
              Container(
                width: 44,
                height: 44,
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    colors: colors,
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                  ),
                  borderRadius: BorderRadius.circular(13),
                ),
                child: Icon(icon, color: Colors.white, size: 23),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      style: const TextStyle(
                        color: AppTheme.textDark,
                        fontSize: 14,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      subtitle,
                      style: const TextStyle(
                        color: AppTheme.textMuted,
                        fontSize: 11.5,
                        height: 1.3,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 4),
              const Icon(Icons.chevron_right_rounded,
                  color: AppTheme.textMuted),
            ],
          ),
        ),
      ),
    );
  }
}

class _StoryTile extends StatelessWidget {
  const _StoryTile({
    required this.label,
    required this.avatar,
    required this.onTap,
  });

  final String label;
  final Widget avatar;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      behavior: HitTestBehavior.opaque,
      child: SizedBox(
        width: 72,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            avatar,
            const SizedBox(height: 5),
            Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              textAlign: TextAlign.center,
              style: const TextStyle(
                color: AppTheme.textDark,
                fontSize: 11,
                fontWeight: FontWeight.w500,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

String _kindLabel(FeedKind kind) => switch (kind) {
      FeedKind.story => 'Story',
      FeedKind.post => 'Post',
      FeedKind.saving => 'Savings',
      FeedKind.goal => 'Savings goal',
      FeedKind.streak => 'Saving streak',
      FeedKind.noSpend => 'No-spend',
      FeedKind.deal => 'Deal',
      FeedKind.price => 'Price',
      FeedKind.errand => 'Errand',
      FeedKind.carpool => 'Carpool',
      FeedKind.pool => 'Bulk pool',
      FeedKind.split => 'Split',
      FeedKind.souSou => 'Sou-sou',
      FeedKind.meetup => 'Meetup',
      FeedKind.community => 'Community',
      FeedKind.help => 'Help',
    };

IconData _kindIcon(FeedKind kind) => switch (kind) {
      FeedKind.story => Icons.auto_stories_rounded,
      FeedKind.post => Icons.public_rounded,
      FeedKind.saving => Icons.savings_rounded,
      FeedKind.goal => Icons.flag_rounded,
      FeedKind.streak => Icons.local_fire_department_rounded,
      FeedKind.noSpend => Icons.event_available_rounded,
      FeedKind.deal => Icons.local_offer_rounded,
      FeedKind.price => Icons.price_change_rounded,
      FeedKind.errand => Icons.assignment_turned_in_rounded,
      FeedKind.carpool => Icons.directions_car_rounded,
      FeedKind.pool => Icons.inventory_2_rounded,
      FeedKind.split => Icons.call_split_rounded,
      FeedKind.souSou => Icons.groups_rounded,
      FeedKind.meetup => Icons.place_rounded,
      FeedKind.community => Icons.groups_rounded,
      FeedKind.help => Icons.volunteer_activism_rounded,
    };

List<Color> _kindGradient(FeedKind kind) => switch (kind) {
      FeedKind.story => const [Color(0xFF7C3AED), Color(0xFFDB2777)],
      FeedKind.post => const [Color(0xFF0284C7), Color(0xFF3730A3)],
      FeedKind.saving => const [Color(0xFF15803D), Color(0xFF065F46)],
      FeedKind.goal => const [Color(0xFF7C3AED), Color(0xFF4C1D95)],
      FeedKind.streak => const [Color(0xFFB45309), Color(0xFF7C2D12)],
      FeedKind.noSpend => const [Color(0xFF0F766E), Color(0xFF134E4A)],
      FeedKind.deal => const [Color(0xFFBE123C), Color(0xFF881337)],
      FeedKind.price => const [Color(0xFF1D4ED8), Color(0xFF1E3A8A)],
      FeedKind.errand => const [Color(0xFFC2410C), Color(0xFF9A3412)],
      FeedKind.carpool => const [Color(0xFF0369A1), Color(0xFF0C4A6E)],
      FeedKind.pool => const [Color(0xFF6D28D9), Color(0xFF4C1D95)],
      FeedKind.split => const [Color(0xFF0E7490), Color(0xFF155E75)],
      FeedKind.souSou => const [Color(0xFFA16207), Color(0xFF713F12)],
      FeedKind.meetup => const [Color(0xFFBE185D), Color(0xFF831843)],
      FeedKind.community => const [Color(0xFF4D7C0F), Color(0xFF365314)],
      FeedKind.help => const [Color(0xFF0E7490), Color(0xFF164E63)],
    };

class _MomentCard extends StatelessWidget {
  const _MomentCard({
    super.key,
    required this.moment,
    required this.cheered,
    required this.cheerCount,
    required this.onCheer,
    required this.onOpen,
    required this.onShare,
    this.onDelete,
  });

  final FeedMoment moment;
  final bool cheered;
  final int cheerCount;
  final VoidCallback onCheer;
  final VoidCallback onOpen;
  final VoidCallback onShare;
  final VoidCallback? onDelete;

  Uint8List? _photo() {
    final raw = moment.imageBase64;
    if (raw == null || raw.isEmpty) return null;
    try {
      return decodeStoryImage(raw);
    } catch (_) {
      return null;
    }
  }

  @override
  Widget build(BuildContext context) {
    final rawName = moment.authorName.trim();
    // The username identifies the card holder, so never show it twice:
    // when the name already is the handle ("@sam"), the handle chip hides.
    final handle = moment.handleLabel;
    final name = rawName.isEmpty
        ? (moment.mine ? 'You' : 'Friend')
        : rawName;
    final showHandle = handle.isNotEmpty && handle != name;
    final subtitleBits = <String>[
      if (moment.kind == FeedKind.story)
        moment.localOnly ? 'Local only' : 'Public',
      if (moment.place.trim().isNotEmpty) moment.place.trim(),
      moment.ageLabel,
    ];
    return Container(
      margin: const EdgeInsets.fromLTRB(12, 0, 12, 14),
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        color: AppTheme.card.withValues(alpha: 0.72),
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
                UserAvatar(
                  name: name,
                  imageBase64:
                      moment.kind == FeedKind.story ? moment.imageBase64 : null,
                  size: 38,
                  ring: moment.kind == FeedKind.story,
                ),
                const SizedBox(width: 9),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Flexible(
                            child: Text(
                              name,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                color: AppTheme.textDark,
                                fontSize: 13.5,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ),
                          if (showHandle) ...[
                            const SizedBox(width: 5),
                            Flexible(
                              child: Text(
                                handle,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  color: AppTheme.primary,
                                  fontSize: 11.5,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ),
                          ],
                        ],
                      ),
                      const SizedBox(height: 1),
                      Text(
                        subtitleBits.join(' · '),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          color: AppTheme.textMuted,
                          fontSize: 11,
                        ),
                      ),
                    ],
                  ),
                ),
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
                  decoration: BoxDecoration(
                    color: _kindGradient(moment.kind).first
                        .withValues(alpha: 0.22),
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Text(
                    _kindLabel(moment.kind),
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 9.5,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
                PopupMenuButton<String>(
                  tooltip: 'More',
                  color: AppTheme.card,
                  icon: const Icon(Icons.more_horiz, color: AppTheme.textMuted),
                  onSelected: (value) {
                    switch (value) {
                      case 'open':
                        onOpen();
                      case 'share':
                        onShare();
                      case 'delete':
                        onDelete?.call();
                    }
                  },
                  itemBuilder: (context) => [
                    const PopupMenuItem(
                      value: 'open',
                      child: Text('Open',
                          style: TextStyle(color: AppTheme.textDark)),
                    ),
                    const PopupMenuItem(
                      value: 'share',
                      child: Text('Share',
                          style: TextStyle(color: AppTheme.textDark)),
                    ),
                    if (onDelete != null)
                      const PopupMenuItem(
                        value: 'delete',
                        child: Text('Delete',
                            style: TextStyle(color: Color(0xFFFF3040))),
                      ),
                  ],
                ),
              ],
            ),
          ),
          GestureDetector(
            onTap: onOpen,
            behavior: HitTestBehavior.opaque,
            child: _visual(),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(4, 2, 6, 0),
            child: Row(
              children: [
                IconButton(
                  onPressed: onCheer,
                  tooltip: cheered ? 'Remove cheer' : 'Cheer',
                  icon: Icon(
                    cheered
                        ? Icons.favorite_rounded
                        : Icons.favorite_border_rounded,
                    color: cheered
                        ? const Color(0xFFFF3040)
                        : AppTheme.textDark,
                    size: 25,
                  ),
                ),
                if (cheerCount > 0)
                  Padding(
                    padding: const EdgeInsets.only(right: 2),
                    child: Text(
                      '$cheerCount',
                      style: const TextStyle(
                        color: AppTheme.textDark,
                        fontSize: 12.5,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                IconButton(
                  onPressed: onOpen,
                  tooltip: 'Open',
                  icon: const Icon(Icons.chat_bubble_outline_rounded,
                      color: AppTheme.textDark, size: 22),
                ),
                IconButton(
                  onPressed: onShare,
                  tooltip: 'Share',
                  icon: const Icon(Icons.send_outlined,
                      color: AppTheme.textDark, size: 22),
                ),
                const Spacer(),
                if (moment.badge.isNotEmpty &&
                    moment.kind != FeedKind.story &&
                    moment.kind != FeedKind.post &&
                    moment.kind != FeedKind.goal &&
                    moment.kind != FeedKind.streak &&
                    moment.kind != FeedKind.noSpend)
                  Container(
                    margin: const EdgeInsets.only(right: 6),
                    padding:
                        const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
                    decoration: BoxDecoration(
                      color: _kindGradient(moment.kind).first
                          .withValues(alpha: 0.28),
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: Text(
                      moment.badge,
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 11.5,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
              ],
            ),
          ),
          if (moment.kind == FeedKind.post && moment.title.trim().isNotEmpty)
            Padding(
              padding: const EdgeInsets.fromLTRB(14, 0, 14, 14),
              child: Text(
                moment.title.trim(),
                maxLines: 8,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  color: AppTheme.textDark,
                  fontSize: 13.5,
                  height: 1.35,
                ),
              ),
            )
          else if (moment.kind == FeedKind.post)
            const SizedBox(height: 10)
          else
            Padding(
              padding: const EdgeInsets.fromLTRB(14, 0, 14, 12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text.rich(
                    TextSpan(
                      children: [
                        TextSpan(
                          text: moment.mine ? 'You' : name,
                          style: const TextStyle(
                            color: AppTheme.textDark,
                            fontSize: 13,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                        TextSpan(
                          text: '  ${moment.title}',
                          style: const TextStyle(
                            color: AppTheme.textDark,
                            fontSize: 13,
                            fontWeight: FontWeight.w500,
                          ),
                        ),
                      ],
                    ),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                  ),
                  if (moment.body.trim().isNotEmpty) ...[
                    const SizedBox(height: 3),
                    Text(
                      moment.body.trim(),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        color: AppTheme.textMuted,
                        fontSize: 12.5,
                        height: 1.3,
                      ),
                    ),
                  ],
                ],
              ),
            ),
        ],
      ),
    );
  }

  Widget _visual() {
    final isPost = moment.kind == FeedKind.post;
    final photo =
        (moment.kind == FeedKind.story || isPost) ? _photo() : null;
    if (photo != null) {
      return SizedBox(
        height: isPost ? 270 : 230,
        width: double.infinity,
        child: Image.memory(
          photo,
          fit: BoxFit.cover,
          gaplessPlayback: true,
          errorBuilder: (_, __, ___) =>
              isPost ? _postPhotoFallback() : _banner(),
        ),
      );
    }
    if (isPost) return const SizedBox.shrink();
    return _banner();
  }

  Widget _postPhotoFallback() {
    final colors = _kindGradient(FeedKind.post);
    return Container(
      height: 140,
      width: double.infinity,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        gradient: LinearGradient(
          colors: colors,
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ),
      ),
      child: const Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(Icons.public_rounded, color: Colors.white, size: 30),
          SizedBox(height: 6),
          Text(
            'Public post photo',
            style: TextStyle(
              color: Colors.white,
              fontSize: 12,
              fontWeight: FontWeight.w600,
            ),
          ),
        ],
      ),
    );
  }

  Widget _banner() {
    final colors = _kindGradient(moment.kind);
    final showBadge = moment.badge.isNotEmpty;
    final headline = showBadge ? moment.badge : moment.title;
    final subline = showBadge ? moment.title : '';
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
      child: Stack(
        children: [
          Positioned(
            right: -26,
            top: -28,
            child: Container(
              width: 120,
              height: 120,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: Colors.white.withValues(alpha: 0.08),
              ),
            ),
          ),
          Positioned(
            right: 44,
            bottom: -40,
            child: Container(
              width: 96,
              height: 96,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: Colors.white.withValues(alpha: 0.06),
              ),
            ),
          ),
          Padding(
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
                  child: Icon(_kindIcon(moment.kind),
                      color: Colors.white, size: 27),
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        headline,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: Colors.white,
                          fontSize: showBadge ? 25 : 18,
                          fontWeight: FontWeight.w900,
                          height: 1.1,
                        ),
                      ),
                      if (subline.isNotEmpty) ...[
                        const SizedBox(height: 4),
                        Text(
                          subline,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            color: Colors.white.withValues(alpha: 0.86),
                            fontSize: 13.5,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ],
                    ],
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
