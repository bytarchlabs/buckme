import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:qr_flutter/qr_flutter.dart';
import 'package:share_plus/share_plus.dart';

import 'package:buckme_savings/data/app_data.dart';
import 'package:buckme_savings/models/presence.dart';
import 'package:buckme_savings/models/social.dart';
import 'package:buckme_savings/services/friend_service.dart';
import 'package:buckme_savings/services/no_spend_service.dart';
import 'package:buckme_savings/services/story_image.dart';
import 'package:buckme_savings/services/story_service.dart';
import 'package:buckme_savings/theme/app_theme.dart';
import 'package:buckme_savings/widgets/app_toast.dart';
import 'package:buckme_savings/widgets/username_dialog.dart';

/// Friends over the peer network, with the stories they share at places
/// (ATMs, terminals).
class FriendsScreen extends StatefulWidget {
  const FriendsScreen({super.key, this.invite, this.embedded = false});

  /// Invite from a buckme://add link or QR code, handled on open.
  final ({String peerId, String name, String handle})? invite;

  /// True when shown inside the tab shell (hides the back arrow).
  final bool embedded;

  @override
  State<FriendsScreen> createState() => _FriendsScreenState();
}

class _FriendsScreenState extends State<FriendsScreen> {
  final _svc = FriendService.instance;
  final _addController = TextEditingController();
  String _status = 'Starting…';
  List<NearbyFriend> _nearby = [];
  List<Story> _stories = [];
  List<Friend> _friends = [];
  Map<String, FriendPresence> _presence = {};
  StreamSubscription<String>? _statusSub;
  StreamSubscription<List<NearbyFriend>>? _nearbySub;
  StreamSubscription<Story>? _storySub;
  StreamSubscription<Friend>? _friendSub;
  StreamSubscription<Map<String, FriendPresence>>? _presenceSub;
  StreamSubscription<String>? _nudgeSub;

  @override
  void initState() {
    super.initState();
    _friends = List.of(AppData.instance.friends);
    _stories = List.of(AppData.instance.stories);
    _statusSub = _svc.status.listen((s) {
      if (mounted) setState(() => _status = s);
    });
    _nearbySub = _svc.nearby.listen((list) {
      if (mounted) setState(() => _nearby = list);
    });
    _storySub = _svc.incomingStories.listen((_) => _reload());
    _friendSub = _svc.friendUpdates.listen((_) => _reload());
    _presenceSub = _svc.presenceUpdates.listen((map) {
      if (mounted) setState(() => _presence = map);
    });
    _nudgeSub = _svc.nudges.listen((name) {
      if (mounted) AppToast.info(context, '$name nudged you 👋');
    });
    _start();
    final invite = widget.invite;
    if (invite != null) {
      // After the first frame: the screen isn't interactive yet in init.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        _confirmInvite(invite.peerId, invite.name, invite.handle);
      });
    }
  }

  Future<void> _start() async {
    await _svc.start(name: AppData.instance.userName);
    if (!mounted) return;
    setState(() {
      _status = _svc.peerId == null ? _status : 'Online as ${_svc.peerId}';
      _nearby = _svc.nearbyNow;
      _presence = _svc.presenceNow;
    });
    // Ask every saved friend whether they're online right now.
    unawaited(_svc.probeFriends());
    // Load the gossip history so the pending count for offline friends shows.
    await _svc.loadRelay();
    if (mounted) setState(() {});
  }

  void _reload() {
    if (!mounted) return;
    setState(() {
      _friends = List.of(AppData.instance.friends);
      _stories = List.of(AppData.instance.stories);
    });
  }

  @override
  void dispose() {
    _statusSub?.cancel();
    _nearbySub?.cancel();
    _storySub?.cancel();
    _friendSub?.cancel();
    _presenceSub?.cancel();
    _nudgeSub?.cancel();
    _addController.dispose();
    super.dispose();
  }

  Future<void> _copyId() async {
    final id = _svc.peerId;
    if (id == null) return;
    await Clipboard.setData(ClipboardData(text: id));
    if (mounted) AppToast.success(context, 'Your friend code copied');
  }

  /// Edits the handle friends see next to our name.
  Future<void> _editUsername() async {
    final v = await showUsernameDialog(context);
    if (v == null || !mounted) return;
    await AppData.instance.setUserHandle(v);
    // Share the new handle with friends right away.
    unawaited(FriendService.instance.publishPresence());
    if (mounted) {
      setState(() {});
      AppToast.success(context, 'You are @$v');
    }
  }

  Future<void> _shareInvite() async {
    final link = _svc.inviteLink();
    try {
      await SharePlus.instance.share(ShareParams(
        text: 'Add me on BuckMe: $link',
        subject: 'BuckMe friend invite',
      ));
    } catch (_) {
      await Clipboard.setData(ClipboardData(text: link));
      if (mounted) AppToast.success(context, 'Invite link copied');
    }
  }

  void _showQr() {
    final link = _svc.inviteLink();
    showModalBottomSheet(
      context: context,
      backgroundColor: AppTheme.card,
      shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(18))),
      builder: (ctx) => Padding(
        padding: const EdgeInsets.fromLTRB(20, 16, 20, 24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Text('Scan to add me',
                style: TextStyle(
                    color: AppTheme.textDark,
                    fontSize: 16,
                    fontWeight: FontWeight.bold)),
            const SizedBox(height: 12),
            Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                  color: Colors.white, borderRadius: BorderRadius.circular(14)),
              child: QrImageView(
                data: link,
                version: QrVersions.auto,
                size: 220,
                backgroundColor: Colors.white,
              ),
            ),
            const SizedBox(height: 12),
            SelectableText(link,
                textAlign: TextAlign.center,
                style:
                    const TextStyle(color: AppTheme.textMuted, fontSize: 11)),
            const SizedBox(height: 12),
            Row(
              children: [
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: () async {
                      await Clipboard.setData(ClipboardData(text: link));
                      if (ctx.mounted) Navigator.pop(ctx);
                      AppToast.success(context, 'Invite link copied');
                    },
                    icon: const Icon(Icons.copy_all_outlined, size: 16),
                    label: const Text('Copy link'),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: FilledButton.icon(
                    onPressed: () {
                      Navigator.pop(ctx);
                      _shareInvite();
                    },
                    icon: const Icon(Icons.ios_share, size: 16),
                    label: const Text('Share'),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  /// Asks before adding a friend from an invite link.
  Future<void> _confirmInvite(String peerId, String name, String handle) async {
    final label = handle.trim().isEmpty ? name : '@${handle.trim()}';
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: AppTheme.card,
        title: const Text('Add friend?',
            style: TextStyle(color: AppTheme.textDark)),
        content: Text('$label wants to be your friend on BuckMe.',
            style: const TextStyle(color: AppTheme.textMuted)),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Not now')),
          FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Add friend')),
        ],
      ),
    );
    if (ok == true) await _add(peerId, name: name, username: handle);
  }

  Future<void> _add(String peerId, {String? name, String? username}) async {
    final ok = await _svc.addFriend(peerId, name: name, username: username);
    if (!mounted) return;
    if (ok) {
      AppToast.success(context, 'Friend request sent');
      _reload();
    } else {
      AppToast.warning(context, 'Could not reach that friend code');
    }
  }

  Future<void> _nudge(Friend f) async {
    final sent = await _svc.nudge(f.peerId);
    if (!mounted) return;
    if (sent) {
      AppToast.success(context, 'Nudged ${f.displayName}');
    } else {
      AppToast.warning(context, '${f.displayName} isn\'t reachable right now');
    }
  }

  Future<void> _remove(Friend f) async {
    await _svc.removeFriend(f);
    _reload();
  }

  Future<void> _deleteStory(Story s) async {
    await StoryService.instance.delete(s.id);
    _reload();
  }

  String _when(int ts) {
    final diff = DateTime.now()
        .difference(DateTime.fromMillisecondsSinceEpoch(ts));
    if (diff.inMinutes < 1) return 'just now';
    if (diff.inHours < 1) return '${diff.inMinutes}m ago';
    if (diff.inDays < 1) return '${diff.inHours}h ago';
    return '${diff.inDays}d ago';
  }

  /// Time left before a story expires (public for 24 hours).
  String _left(Story s) {
    final left = s.expiresAt.difference(DateTime.now());
    if (left.isNegative) return 'expired';
    if (left.inHours >= 1) return '${left.inHours}h left';
    return '${left.inMinutes}m left';
  }

  int get _priceCount => FriendService.instance.pricesNow.length;

  int get _openErrandCount =>
      FriendService.instance.errandsNow.where((e) => e.isOpen).length;

  int get _carpoolCount => FriendService.instance.carpoolsNow.length;

  int get _openPoolCount => FriendService.instance.poolsNow
      .where((p) => !p.closed && p.remaining > 0)
      .length;

  int get _noSpendStreak => NoSpendService.instance.currentStreak;

  int get _spendZoneCount => AppData.instance.spendZones.length;

  int get _splitCount => FriendService.instance.splitsNow.length;

  /// "Online · Walking · 82%", or "Offline", for one friend.
  String _presenceLine(Friend f) {
    final p = _presence[f.peerId];
    if (p == null || !p.online) return 'Offline';
    final parts = <String>[
      'Online',
      if (p.activity != FriendActivity.unknown) FriendPresence.label(p.activity),
      if (p.battery != null) '${p.battery}%${p.charging ? ' ⚡' : ''}',
      if (p.noSpendStreak > 0) '${p.noSpendStreak}d no-spend',
    ];
    return parts.join(' · ');
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppTheme.bg,
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            Row(
              children: [
                if (!widget.embedded)
                  IconButton(
                    onPressed: () => Navigator.pop(context),
                    icon: const Icon(Icons.arrow_back_ios_new,
                        color: AppTheme.textDark, size: 20),
                  )
                else
                  const SizedBox(width: 4),
                const Text('Friends',
                    style: TextStyle(
                        fontSize: 20,
                        fontWeight: FontWeight.bold,
                        color: AppTheme.textDark)),
                const Spacer(),
                IconButton(
                  tooltip: 'Show my QR code',
                  onPressed: _showQr,
                  icon: const Icon(Icons.qr_code_2,
                      color: AppTheme.textMuted, size: 20),
                ),
                IconButton(
                  tooltip: 'Share my invite link',
                  onPressed: _shareInvite,
                  icon: const Icon(Icons.ios_share,
                      color: AppTheme.textMuted, size: 18),
                ),
                if (_svc.peerId != null)
                  IconButton(
                    tooltip: 'Copy my friend code',
                    onPressed: _copyId,
                    icon: const Icon(Icons.copy_all_outlined,
                        color: AppTheme.textMuted, size: 20),
                  ),
              ],
            ),
            const SizedBox(height: 4),
            Text(_status,
                style: const TextStyle(color: AppTheme.textMuted, fontSize: 11)),
            if (_svc.peerId != null)
              SelectableText(_svc.peerId!,
                  style: const TextStyle(
                      color: AppTheme.primary, fontSize: 12)),
            const SizedBox(height: 8),
            _row(
              leading: const Icon(Icons.alternate_email,
                  color: AppTheme.savings, size: 18),
              title: AppData.instance.userHandle.isEmpty
                  ? 'Pick your username'
                  : '@${AppData.instance.userHandle}',
              subtitle: 'Friends see this next to your name',
              trailing: TextButton(
                onPressed: _editUsername,
                child: Text(
                  AppData.instance.userHandle.isEmpty ? 'Set' : 'Change',
                  style: const TextStyle(fontSize: 12),
                ),
              ),
            ),
            if (_svc.relayLoaded && _svc.relayPending > 0)
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: Row(
                  children: [
                    const Icon(Icons.wifi_tethering,
                        size: 12, color: AppTheme.savings),
                    const SizedBox(width: 4),
                    Text(
                      'Gossip relay: ${_svc.relayPending} update'
                      '${_svc.relayPending == 1 ? '' : 's'} waiting for '
                      'offline friends',
                      style: const TextStyle(
                          color: AppTheme.savings, fontSize: 10),
                    ),
                  ],
                ),
              ),
            const SizedBox(height: 14),
            _section('Add a friend'),
            Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _addController,
                    style: const TextStyle(
                        color: AppTheme.textDark, fontSize: 13),
                    decoration: InputDecoration(
                      hintText: 'Friend code (buckme-…)',
                      hintStyle: const TextStyle(
                          color: AppTheme.textMuted, fontSize: 12),
                      filled: true,
                      fillColor: AppTheme.card,
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(12),
                        borderSide: BorderSide.none,
                      ),
                      contentPadding: const EdgeInsets.symmetric(
                          horizontal: 12, vertical: 10),
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                FilledButton(
                  onPressed: () {
                    final code = _addController.text.trim();
                    if (code.isEmpty) return;
                    _addController.clear();
                    _add(code);
                  },
                  style: FilledButton.styleFrom(
                      backgroundColor: AppTheme.primary,
                      foregroundColor: Colors.white),
                  child: const Text('Add'),
                ),
              ],
            ),
            if (_nearby.isNotEmpty) ...[
              const SizedBox(height: 14),
              _section('Nearby on this Wi-Fi'),
              for (final n in _nearby)
                _row(
                  leading: const Icon(Icons.wifi_tethering,
                      color: AppTheme.savings, size: 18),
                  title: n.username.trim().isEmpty
                      ? n.name
                      : '@${n.username.trim()}',
                  subtitle: n.peerId,
                  trailing: TextButton(
                    onPressed: () => _add(n.peerId,
                        name: n.name, username: n.username),
                    child: const Text('Add'),
                  ),
                ),
            ],
            const SizedBox(height: 14),
            _section('My friends (${_friends.length})'),
            if (_friends.isEmpty)
              const Text('No friends yet. Share your friend code or add theirs.',
                  style: TextStyle(color: AppTheme.textMuted, fontSize: 12))
            else
              for (final f in _friends)
                _row(
                  leading: Stack(
                    clipBehavior: Clip.none,
                    children: [
                      Icon(
                        f.pending ? Icons.hourglass_top : Icons.person,
                        color: f.pending ? AppTheme.warning : AppTheme.savings,
                        size: 18,
                      ),
                      // Green dot while the friend is online.
                      if (!f.pending && (_presence[f.peerId]?.online ?? false))
                        Positioned(
                          right: -2,
                          bottom: -2,
                          child: Container(
                            width: 7,
                            height: 7,
                            decoration: const BoxDecoration(
                                color: AppTheme.savings,
                                shape: BoxShape.circle),
                          ),
                        ),
                    ],
                  ),
                  title: f.fullLabel,
                  subtitle: _presenceLine(f),
                  trailing: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      IconButton(
                        tooltip: 'Nudge (where are you?)',
                        onPressed: () => _nudge(f),
                        icon: const Icon(Icons.notifications_active_outlined,
                            size: 17, color: AppTheme.primary),
                      ),
                      IconButton(
                        onPressed: () => _remove(f),
                        icon: const Icon(Icons.person_remove_outlined,
                            size: 17, color: AppTheme.textMuted),
                      ),
                    ],
                  ),
                ),
            const SizedBox(height: 18),
            _section('Stories'),
            if (_stories.isEmpty)
              const Text(
                'Stories friends share at an ATM or terminal show up here. '
                'Open an ATM to share one.',
                style: TextStyle(color: AppTheme.textMuted, fontSize: 12),
              )
            else
              for (final s in _stories) _storyCard(s),
            const SizedBox(height: 18),
            _section('Errands'),
            Container(
              decoration: BoxDecoration(
                color: AppTheme.card,
                borderRadius: BorderRadius.circular(12),
              ),
              child: ListTile(
                dense: true,
                leading: const Icon(Icons.assignment_outlined,
                    color: AppTheme.savings, size: 20),
                title: const Text('Errand pings',
                    style: TextStyle(
                        color: AppTheme.textDark,
                        fontSize: 13,
                        fontWeight: FontWeight.w600)),
                subtitle: Text(
                  _openErrandCount == 0
                      ? 'Ask friends for a small hand'
                      : '$_openErrandCount open errand'
                          '${_openErrandCount == 1 ? '' : 's'} waiting for a hand',
                  style:
                      const TextStyle(color: AppTheme.textMuted, fontSize: 10),
                ),
                trailing: const Icon(Icons.chevron_right,
                    color: AppTheme.textMuted, size: 18),
                onTap: () async {
                  await Navigator.pushNamed(context, '/errands');
                  if (mounted) setState(() {});
                },
              ),
            ),
            const SizedBox(height: 18),
            _section('Carpool radar'),
            Container(
              decoration: BoxDecoration(
                color: AppTheme.card,
                borderRadius: BorderRadius.circular(12),
              ),
              child: ListTile(
                dense: true,
                leading: const Icon(Icons.directions_car,
                    color: AppTheme.primary, size: 20),
                title: const Text('Carpool radar',
                    style: TextStyle(
                        color: AppTheme.textDark,
                        fontSize: 13,
                        fontWeight: FontWeight.w600)),
                subtitle: Text(
                  _carpoolCount == 0
                      ? 'Offer empty seats or catch a ride with friends'
                      : '$_carpoolCount ride${_carpoolCount == 1 ? '' : 's'} on the radar',
                  style:
                      const TextStyle(color: AppTheme.textMuted, fontSize: 10),
                ),
                trailing: const Icon(Icons.chevron_right,
                    color: AppTheme.textMuted, size: 18),
                onTap: () async {
                  await Navigator.pushNamed(context, '/carpool');
                  if (mounted) setState(() {});
                },
              ),
            ),
            const SizedBox(height: 18),
            _section('Bulk-buy pooling'),
            Container(
              decoration: BoxDecoration(
                color: AppTheme.card,
                borderRadius: BorderRadius.circular(12),
              ),
              child: ListTile(
                dense: true,
                leading: const Icon(Icons.inventory_2,
                    color: AppTheme.accent, size: 20),
                title: const Text('Bulk-buy pools',
                    style: TextStyle(
                        color: AppTheme.textDark,
                        fontSize: 13,
                        fontWeight: FontWeight.w600)),
                subtitle: Text(
                  _openPoolCount == 0
                      ? 'Go in together on bulk prices with friends'
                      : '$_openPoolCount open pool${_openPoolCount == 1 ? '' : 's'} waiting for shares',
                  style:
                      const TextStyle(color: AppTheme.textMuted, fontSize: 10),
                ),
                trailing: const Icon(Icons.chevron_right,
                    color: AppTheme.textMuted, size: 18),
                onTap: () async {
                  await Navigator.pushNamed(context, '/bulk-pool');
                  if (mounted) setState(() {});
                },
              ),
            ),
            const SizedBox(height: 18),
            _section('No-spend streaks'),
            Container(
              decoration: BoxDecoration(
                color: AppTheme.card,
                borderRadius: BorderRadius.circular(12),
              ),
              child: ListTile(
                dense: true,
                leading: const Icon(Icons.local_fire_department,
                    color: AppTheme.savings, size: 20),
                title: const Text('No-spend streaks & zones',
                    style: TextStyle(
                        color: AppTheme.textDark,
                        fontSize: 13,
                        fontWeight: FontWeight.w600)),
                subtitle: Text(
                  _noSpendStreak > 0
                      ? '$_noSpendStreak-day no-spend streak${_spendZoneCount == 0 ? '' : ' · $_spendZoneCount spend zone${_spendZoneCount == 1 ? '' : 's'}'}'
                      : _spendZoneCount == 0
                          ? 'Track no-spend days and get spend-zone nudges'
                          : '$_spendZoneCount spend zone${_spendZoneCount == 1 ? '' : 's'} armed',
                  style:
                      const TextStyle(color: AppTheme.textMuted, fontSize: 10),
                ),
                trailing: const Icon(Icons.chevron_right,
                    color: AppTheme.textMuted, size: 18),
                onTap: () async {
                  await Navigator.pushNamed(context, '/no-spend');
                  if (mounted) setState(() {});
                },
              ),
            ),
            const SizedBox(height: 18),
            _section('Receipt splitting'),
            Container(
              decoration: BoxDecoration(
                color: AppTheme.card,
                borderRadius: BorderRadius.circular(12),
              ),
              child: ListTile(
                dense: true,
                leading: const Icon(Icons.call_split,
                    color: AppTheme.accent, size: 20),
                title: const Text('Split receipts',
                    style: TextStyle(
                        color: AppTheme.textDark,
                        fontSize: 13,
                        fontWeight: FontWeight.w600)),
                subtitle: Text(
                  _splitCount == 0
                      ? 'Split a bill with friends and track who paid you back'
                      : '$_splitCount live split${_splitCount == 1 ? '' : 's'} with friends',
                  style:
                      const TextStyle(color: AppTheme.textMuted, fontSize: 10),
                ),
                trailing: const Icon(Icons.chevron_right,
                    color: AppTheme.textMuted, size: 18),
                onTap: () async {
                  await Navigator.pushNamed(context, '/receipt-split');
                  if (mounted) setState(() {});
                },
              ),
            ),
            const SizedBox(height: 18),
            _section('Price compare'),
            Container(
              decoration: BoxDecoration(
                color: AppTheme.card,
                borderRadius: BorderRadius.circular(12),
              ),
              child: ListTile(
                dense: true,
                leading: const Icon(Icons.compare_arrows,
                    color: AppTheme.accent, size: 20),
                title: const Text('What friends pay',
                    style: TextStyle(
                        color: AppTheme.textDark,
                        fontSize: 13,
                        fontWeight: FontWeight.w600)),
                subtitle: Text(
                  _priceCount == 0
                      ? 'Add prices and compare stores together'
                      : '$_priceCount price${_priceCount == 1 ? '' : 's'} from '
                          'you and friends',
                  style:
                      const TextStyle(color: AppTheme.textMuted, fontSize: 10),
                ),
                trailing: const Icon(Icons.chevron_right,
                    color: AppTheme.textMuted, size: 18),
                onTap: () async {
                  await Navigator.pushNamed(context, '/price-compare');
                  if (mounted) setState(() {});
                },
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _section(String title) => Padding(
        padding: const EdgeInsets.only(bottom: 8),
        child: Text(title,
            style: const TextStyle(
                color: AppTheme.textDark,
                fontSize: 14,
                fontWeight: FontWeight.bold)),
      );

  Widget _row({
    required Widget leading,
    required String title,
    required String subtitle,
    Widget? trailing,
  }) =>
      Container(
        margin: const EdgeInsets.only(bottom: 6),
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
        decoration: BoxDecoration(
          color: AppTheme.card,
          borderRadius: BorderRadius.circular(12),
        ),
        child: Row(
          children: [
            leading,
            const SizedBox(width: 8),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(title,
                      style: const TextStyle(
                          color: AppTheme.textDark,
                          fontSize: 13,
                          fontWeight: FontWeight.w600)),
                  Text(subtitle,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                          color: AppTheme.textMuted, fontSize: 10)),
                ],
              ),
            ),
            if (trailing != null) trailing,
          ],
        ),
      );

  Widget _storyCard(Story s) {
    final placeIcon = switch (s.place) {
      StoryPlace.atm => Icons.atm,
      StoryPlace.terminal => Icons.terminal,
      StoryPlace.other => Icons.place_outlined,
    };
    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: AppTheme.card,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(
            color: s.mine
                ? AppTheme.primary.withValues(alpha: 0.4)
                : Colors.transparent),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(placeIcon, size: 16, color: AppTheme.primary),
              const SizedBox(width: 6),
              Expanded(
                child: Text(s.placeName,
                    style: const TextStyle(
                        color: AppTheme.textDark,
                        fontSize: 13,
                        fontWeight: FontWeight.w600)),
              ),
              Text(_when(s.timestamp),
                  style: const TextStyle(
                      color: AppTheme.textMuted, fontSize: 10)),
              const SizedBox(width: 6),
              Text(_left(s),
                  style: const TextStyle(
                      color: AppTheme.primary, fontSize: 10)),
              if (s.mine)
                IconButton(
                  onPressed: () => _deleteStory(s),
                  icon: const Icon(Icons.delete_outline,
                      size: 16, color: AppTheme.textMuted),
                ),
            ],
          ),
          Text('${s.author} · ${s.address}',
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style:
                  const TextStyle(color: AppTheme.textMuted, fontSize: 10)),
          if (s.imageBase64 != null) ...[
            const SizedBox(height: 8),
            ClipRRect(
              borderRadius: BorderRadius.circular(10),
              child: Image.memory(
                decodeStoryImage(s.imageBase64!),
                height: 140,
                width: double.infinity,
                fit: BoxFit.cover,
                gaplessPlayback: true,
              ),
            ),
          ],
          if (s.caption.isNotEmpty) ...[
            const SizedBox(height: 8),
            Text(s.caption,
                style: const TextStyle(
                    color: AppTheme.textDark, fontSize: 12.5, height: 1.35)),
          ],
        ],
      ),
    );
  }
}
