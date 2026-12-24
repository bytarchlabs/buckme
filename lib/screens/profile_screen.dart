import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:share_plus/share_plus.dart';

import 'package:buckme_savings/data/app_data.dart';
import 'package:buckme_savings/extensions/icon_names.dart';
import 'package:buckme_savings/extensions/manager.dart';
import 'package:buckme_savings/services/extension_launcher.dart';
import 'package:buckme_savings/models/feed.dart';
import 'package:buckme_savings/services/feed_service.dart';
import 'package:buckme_savings/services/friend_service.dart';
import 'package:buckme_savings/services/no_spend_service.dart';
import 'package:buckme_savings/services/story_image.dart';
import 'package:buckme_savings/theme/app_theme.dart';
import 'package:buckme_savings/widgets/app_toast.dart';
import 'package:buckme_savings/widgets/post_composer.dart';
import 'package:buckme_savings/widgets/user_avatar.dart';
import 'package:buckme_savings/widgets/username_dialog.dart';

/// Profile tab: avatar, stats, a compact Bucks strip and a 3-column grid of
/// the user's own feed moments.
class ProfileScreen extends StatefulWidget {
  const ProfileScreen({super.key, this.onOpenBucks, this.onOpenFriends});

  final VoidCallback? onOpenBucks;
  final VoidCallback? onOpenFriends;

  @override
  State<ProfileScreen> createState() => _ProfileScreenState();
}

class _ProfileScreenState extends State<ProfileScreen> {
  StreamSubscription<dynamic>? _friendSub;
  StreamSubscription<dynamic>? _storySub;
  StreamSubscription<dynamic>? _postSub;
  StreamSubscription<dynamic>? _cheerSub;

  @override
  void initState() {
    super.initState();
    final svc = FriendService.instance;
    _friendSub = svc.friendUpdates.listen((_) => _bump());
    _storySub = svc.incomingStories.listen((_) => _bump());
    _postSub = svc.incomingPosts.listen((_) => _bump());
    _cheerSub = svc.cheerUpdates.listen((_) => _bump());
  }

  @override
  void dispose() {
    _friendSub?.cancel();
    _storySub?.cancel();
    _postSub?.cancel();
    _cheerSub?.cancel();
    super.dispose();
  }

  void _bump() {
    if (mounted) setState(() {});
  }

  Future<void> _editHandle() async {
    final v = await showUsernameDialog(context);
    if (v == null || !mounted) return;
    await AppData.instance.setUserHandle(v);
    unawaited(FriendService.instance.publishPresence());
    if (mounted) {
      setState(() {});
      AppToast.success(context, 'You are @$v');
    }
  }

  Future<void> _shareProfile() async {
    try {
      final link = FriendService.instance.inviteLink();
      final name = AppData.instance.userName.trim();
      final handle = AppData.instance.userHandle.trim();
      await SharePlus.instance.share(ShareParams(
        text: 'Add ${name.isEmpty ? 'me' : name}'
            '${handle.isEmpty ? '' : ' (@$handle)'} on BuckMe: $link',
        subject: 'BuckMe friend invite',
      ));
    } catch (_) {
      if (mounted) AppToast.info(context, 'Sharing is not available');
    }
  }

  Future<void> _composePost() async {
    await showPostComposer(context);
    _bump();
  }

  void _openMoment(FeedMoment m) {
    if (m.kind == FeedKind.post) {
      Navigator.pushNamed(context, '/post-viewer', arguments: m);
      return;
    }
    final route = m.route;
    if (route == null || route.isEmpty) return;
    Navigator.pushNamed(context, route, arguments: m.routeArgs);
  }

  static String _money(double v) {
    if (v >= 1000) {
      return v.toStringAsFixed(0).replaceAllMapped(
          RegExp(r'(\d{1,3})(?=(\d{3})+(?!\d))'), (m) => '${m[1]},');
    }
    return v.toStringAsFixed(2);
  }

  @override
  Widget build(BuildContext context) {
    final data = context.watch<AppData>();
    // `build()` returns moments newest first, so the grid (and the feed)
    // runs from most to least recent.
    final moments = FeedService.build();
    final mine = moments.where((m) => m.mine).toList();
    final noSpend = NoSpendService.instance.stats;
    final name = data.userName.trim().isEmpty ? 'BuckMe user' : data.userName.trim();
    final handle = data.userHandle.trim();

    // Latest own story photo doubles as the profile avatar.
    String? avatarImage;
    for (final s in data.stories) {
      if (s.mine && (s.imageBase64 ?? '').isNotEmpty) {
        avatarImage = s.imageBase64;
        break;
      }
    }

    final goalPct = data.savingsGoal > 0
        ? ((data.savingsBalance / data.savingsGoal) * 100)
            .clamp(0, 100)
            .round()
        : 0;

    return Scaffold(
      backgroundColor: AppTheme.bg,
      body: SafeArea(
        bottom: false,
        child: ListView(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 28),
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    handle.isEmpty ? name : '@$handle',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      color: AppTheme.textDark,
                      fontSize: 21,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                ),
                IconButton(
                  onPressed: _shareProfile,
                  tooltip: 'Share profile',
                  icon: const Icon(Icons.ios_share, color: AppTheme.textMuted),
                ),
                IconButton(
                  onPressed: () => Navigator.pushNamed(context, '/settings'),
                  tooltip: 'Settings',
                  icon: const Icon(Icons.settings_outlined,
                      color: AppTheme.textDark),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Row(
              children: [
                UserAvatar(
                  name: name,
                  imageBase64: avatarImage,
                  size: 88,
                  ring: true,
                ),
                const SizedBox(width: 16),
                Expanded(
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                    children: [
                      _stat('${mine.length}', 'moments'),
                      _stat('${data.friends.length}', 'friends'),
                      _stat(
                        '${noSpend.currentStreak}',
                        'no-spend days',
                      ),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            Text(
              name,
              style: const TextStyle(
                color: AppTheme.textDark,
                fontSize: 15,
                fontWeight: FontWeight.w700,
              ),
            ),
            const SizedBox(height: 2),
            Text(
              handle.isEmpty ? 'No username yet' : '@$handle',
              style: TextStyle(
                color: handle.isEmpty ? AppTheme.textMuted : AppTheme.accent,
                fontSize: 12.5,
                fontWeight: FontWeight.w600,
              ),
            ),
            const SizedBox(height: 4),
            Text(
              data.savingsGoal > 0
                  ? 'Saving toward \$${_money(data.savingsGoal)}'
                  : 'Building better money habits with BuckMe',
              style: const TextStyle(color: AppTheme.textMuted, fontSize: 12.5),
            ),
            const SizedBox(height: 14),
            Row(
              children: [
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: _editHandle,
                    icon: const Icon(Icons.alternate_email, size: 16),
                    label: Text(handle.isEmpty ? 'Set username' : 'Edit handle'),
                    style: OutlinedButton.styleFrom(
                      foregroundColor: AppTheme.textDark,
                      side: const BorderSide(color: AppTheme.locked),
                      minimumSize: const Size(0, 40),
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: FilledButton.icon(
                    onPressed: widget.onOpenFriends ??
                        () => Navigator.pushNamed(context, '/friends'),
                    icon: const Icon(Icons.people_outline, size: 17),
                    label: const Text('Friends'),
                    style: FilledButton.styleFrom(
                      backgroundColor: AppTheme.primary,
                      foregroundColor: Colors.white,
                      minimumSize: const Size(0, 40),
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: FilledButton.icon(
                    onPressed: () => Navigator.pushNamed(context, '/safety'),
                    icon: const Icon(Icons.health_and_safety_outlined, size: 17),
                    label: const Text('Safety'),
                    style: FilledButton.styleFrom(
                      backgroundColor: AppTheme.savings,
                      foregroundColor: Colors.white,
                      minimumSize: const Size(0, 40),
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            const SizedBox(height: 18),
            _sectionTitle('Your bucks'),
            SizedBox(
              height: 86,
              child: ListView(
                scrollDirection: Axis.horizontal,
                children: [
                  _buckTile(
                    label: 'Checking',
                    value: '\$${_money(data.checkingBalance)}',
                    icon: Icons.account_balance_wallet_outlined,
                    color: AppTheme.primary,
                    onTap: widget.onOpenBucks,
                  ),
                  _buckTile(
                    label: 'Family Savings',
                    value: '\$${_money(data.savingsBalance)}',
                    icon: Icons.savings_outlined,
                    color: AppTheme.savings,
                    onTap: widget.onOpenBucks,
                  ),
                  _buckTile(
                    label: 'Goal',
                    value: data.savingsGoal > 0 ? '$goalPct%' : 'Not set',
                    icon: Icons.flag_outlined,
                    color: AppTheme.warning,
                    onTap: widget.onOpenBucks,
                  ),
                  _buckTile(
                    label: 'No-spend streak',
                    value: '${noSpend.currentStreak} day'
                        '${noSpend.currentStreak == 1 ? '' : 's'}',
                    icon: Icons.event_available_outlined,
                    color: AppTheme.accent,
                    onTap: () =>
                        launchExtension(context, 'com.example.no_spend'),
                  ),
                  for (final ext in ExtensionManager.instance
                      .contributorsTo('profile.action'))
                    _buckTile(
                      label: ext.manifest.contributions
                              .firstInSlot('profile.action')!
                              .label,
                      value: 'Extension',
                      icon: bridgedIconByName(ext.manifest.contributions
                                  .firstInSlot('profile.action')!
                                  .iconName) ??
                          Icons.extension_outlined,
                      color: contributionColor(ext.manifest.contributions
                          .firstInSlot('profile.action')!
                          .colorHex,
                          accent: AppTheme.accent),
                      onTap: () => launchExtension(context, ext.manifest.id),
                    ),
                ],
              ),
            ),
            const SizedBox(height: 18),
            Row(
              children: [
                _sectionTitle('Your moments', pad: false),
                const Spacer(),
                Tooltip(
                  message: 'Write a public post lasting 24 hours',
                  child: TextButton.icon(
                    onPressed: _composePost,
                    icon: const Icon(Icons.public_rounded, size: 15),
                    label: const Text('New post'),
                    style: TextButton.styleFrom(
                      foregroundColor: AppTheme.accent,
                      padding: const EdgeInsets.symmetric(horizontal: 8),
                      minimumSize: const Size(0, 32),
                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      textStyle: const TextStyle(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 6),
                Text(
                  '${mine.length}',
                  style: const TextStyle(
                    color: AppTheme.textMuted,
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            if (mine.isEmpty)
              Container(
                padding: const EdgeInsets.symmetric(vertical: 28, horizontal: 16),
                decoration: BoxDecoration(
                  color: AppTheme.card.withValues(alpha: 0.6),
                  borderRadius: BorderRadius.circular(16),
                  border: Border.all(color: Colors.white.withValues(alpha: 0.05)),
                ),
                child: const Column(
                  children: [
                    Icon(Icons.auto_awesome_outlined,
                        color: AppTheme.textMuted, size: 34),
                    SizedBox(height: 8),
                    Text(
                      'No moments yet',
                      style: TextStyle(
                        color: AppTheme.textDark,
                        fontSize: 14,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    SizedBox(height: 4),
                    Text(
                      'Save something or share a story or public post and it '
                      'will appear in your grid.',
                      textAlign: TextAlign.center,
                      style: TextStyle(color: AppTheme.textMuted, fontSize: 12),
                    ),
                  ],
                ),
              )
            else
              GridView.builder(
                shrinkWrap: true,
                physics: const NeverScrollableScrollPhysics(),
                padding: EdgeInsets.zero,
                gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                  crossAxisCount: 3,
                  crossAxisSpacing: 3,
                  mainAxisSpacing: 3,
                  childAspectRatio: 1,
                ),
                itemCount: mine.length > 48 ? 48 : mine.length,
                itemBuilder: (context, i) => _MomentTile(
                  moment: mine[i],
                  onTap: () => _openMoment(mine[i]),
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _stat(String value, String label) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          value,
          style: const TextStyle(
            color: AppTheme.textDark,
            fontSize: 18,
            fontWeight: FontWeight.w800,
          ),
        ),
        const SizedBox(height: 2),
        Text(
          label,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(color: AppTheme.textMuted, fontSize: 11),
        ),
      ],
    );
  }

  Widget _sectionTitle(String title, {bool pad = true}) {
    return Padding(
      padding: EdgeInsets.only(bottom: pad ? 8 : 0),
      child: Text(
        title.toUpperCase(),
        style: const TextStyle(
          color: AppTheme.textMuted,
          fontSize: 10,
          fontWeight: FontWeight.w700,
          letterSpacing: 1.2,
        ),
      ),
    );
  }

  Widget _buckTile({
    required String label,
    required String value,
    required IconData icon,
    required Color color,
    VoidCallback? onTap,
  }) {
    return Padding(
      padding: const EdgeInsets.only(right: 8),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(14),
        child: Container(
          width: 132,
          padding: const EdgeInsets.all(11),
          decoration: BoxDecoration(
            color: AppTheme.card,
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: color.withValues(alpha: 0.22)),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Icon(icon, color: color, size: 15),
                  const SizedBox(width: 5),
                  Expanded(
                    child: Text(
                      label.toUpperCase(),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        color: AppTheme.textMuted,
                        fontSize: 9,
                        fontWeight: FontWeight.w700,
                        letterSpacing: 0.6,
                      ),
                    ),
                  ),
                ],
              ),
              const Spacer(),
              Text(
                value,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  color: AppTheme.textDark,
                  fontSize: 16,
                  fontWeight: FontWeight.w800,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _MomentTile extends StatelessWidget {
  const _MomentTile({required this.moment, required this.onTap});

  final FeedMoment moment;
  final VoidCallback onTap;

  static String _kindLabel(FeedKind kind) => switch (kind) {
        FeedKind.story => 'Story',
        FeedKind.post => 'Public post',
        FeedKind.saving => 'Saved',
        FeedKind.goal => 'Goal',
        FeedKind.streak => 'Streak',
        FeedKind.noSpend => 'No-spend',
        FeedKind.deal => 'Deal',
        FeedKind.price => 'Price',
        FeedKind.errand => 'Errand',
        FeedKind.carpool => 'Ride',
        FeedKind.pool => 'Pool',
        FeedKind.split => 'Split',
        FeedKind.souSou => 'Sou-sou',
        FeedKind.meetup => 'Meetup',
        FeedKind.community => 'Community',
        FeedKind.help => 'Help',
      };

  static IconData _kindIcon(FeedKind kind) => switch (kind) {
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

  static List<Color> _kindGradient(FeedKind kind) => switch (kind) {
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
    final photo = (moment.kind == FeedKind.story ||
            moment.kind == FeedKind.post)
        ? _photo()
        : null;
    return GestureDetector(
      onTap: onTap,
      child: ClipRRect(
        borderRadius: BorderRadius.circular(8),
        child: photo != null
            ? Image.memory(
                photo,
                fit: BoxFit.cover,
                gaplessPlayback: true,
                errorBuilder: (_, __, ___) => _gradientTile(),
              )
            : _gradientTile(),
      ),
    );
  }

  Widget _gradientTile() {
    final colors = _kindGradient(moment.kind);
    return Container(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          colors: colors,
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ),
      ),
      padding: const EdgeInsets.all(8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(_kindIcon(moment.kind), color: Colors.white, size: 20),
          const Spacer(),
          if (moment.badge.trim().isNotEmpty)
            Text(
              moment.badge.trim(),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                color: Colors.white,
                fontSize: 13,
                fontWeight: FontWeight.w900,
              ),
            ),
          Text(
            moment.title.trim().isEmpty
                ? _kindLabel(moment.kind)
                : moment.title.trim(),
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              color: Colors.white.withValues(alpha: 0.9),
              fontSize: 10,
              fontWeight: FontWeight.w600,
              height: 1.15,
            ),
          ),
        ],
      ),
    );
  }
}
