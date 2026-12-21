import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:qr_flutter/qr_flutter.dart';
import 'package:share_plus/share_plus.dart';

import 'package:buckme_savings/data/app_data.dart';
import 'package:buckme_savings/models/message.dart';
import 'package:buckme_savings/models/presence.dart';
import 'package:buckme_savings/models/social.dart';
import 'package:buckme_savings/services/friend_service.dart';
import 'package:buckme_savings/theme/app_theme.dart';
import 'package:buckme_savings/widgets/app_toast.dart';
import 'package:buckme_savings/widgets/username_dialog.dart';

/// Friends over the peer network: add, message and manage them.
///
/// Stories, errands, carpool, pools, no-spend, splits and price compare live
/// on their own screens; this one is only about people.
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
  List<Friend> _friends = [];
  Map<String, FriendPresence> _presence = {};
  StreamSubscription<String>? _statusSub;
  StreamSubscription<List<NearbyFriend>>? _nearbySub;
  StreamSubscription<Friend>? _friendSub;
  StreamSubscription<Map<String, FriendPresence>>? _presenceSub;
  StreamSubscription<String>? _nudgeSub;
  StreamSubscription<DirectMessage>? _messageSub;

  @override
  void initState() {
    super.initState();
    _friends = List.of(AppData.instance.friends);
    _statusSub = _svc.status.listen((s) {
      if (mounted) setState(() => _status = s);
    });
    _nearbySub = _svc.nearby.listen((list) {
      if (mounted) setState(() => _nearby = list);
    });
    _friendSub = _svc.friendUpdates.listen((_) => _reload());
    _presenceSub = _svc.presenceUpdates.listen((map) {
      if (mounted) setState(() => _presence = map);
    });
    _nudgeSub = _svc.nudges.listen((name) {
      if (mounted) AppToast.info(context, '$name nudged you 👋');
    });
    _messageSub = _svc.incomingMessages.listen((_) {
      if (mounted) setState(() {});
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
    });
  }

  @override
  void dispose() {
    _statusSub?.cancel();
    _nearbySub?.cancel();
    _friendSub?.cancel();
    _presenceSub?.cancel();
    _nudgeSub?.cancel();
    _messageSub?.cancel();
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

  /// Picks (or clears) what friends see as my availability. Quick chips plus
  /// a custom message.
  Future<void> _editAvailability() async {
    final controller = TextEditingController(
      text: AppData.instance.availability,
    );
    const chips = ['Available', 'Busy', 'Working', 'Studying', 'Going out'];
    final result = await showModalBottomSheet<String>(
      context: context,
      backgroundColor: AppTheme.card,
      shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(18))),
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 16, 20, 24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text("What's your status?",
                  style: TextStyle(
                      color: AppTheme.textDark,
                      fontSize: 16,
                      fontWeight: FontWeight.bold)),
              const SizedBox(height: 12),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final chip in chips)
                    ActionChip(
                      label: Text(chip),
                      backgroundColor: AppTheme.bg,
                      labelStyle: const TextStyle(
                          color: AppTheme.textDark, fontSize: 12),
                      onPressed: () => Navigator.pop(ctx, chip),
                    ),
                ],
              ),
              const SizedBox(height: 16),
              TextField(
                controller: controller,
                maxLength: 80,
                style: const TextStyle(
                    color: AppTheme.textDark, fontSize: 13),
                decoration: const InputDecoration(
                  hintText: 'or write something…',
                  hintStyle:
                      TextStyle(color: AppTheme.textMuted, fontSize: 12),
                  filled: true,
                  fillColor: AppTheme.bg,
                  border: OutlineInputBorder(),
                ),
              ),
              const SizedBox(height: 12),
              Row(
                children: [
                  TextButton(
                    onPressed: () => Navigator.pop(ctx, ''),
                    child: const Text('Clear',
                        style: TextStyle(color: AppTheme.warning)),
                  ),
                  const Spacer(),
                  FilledButton(
                    onPressed: () =>
                        Navigator.pop(ctx, controller.text.trim()),
                    style: FilledButton.styleFrom(
                        backgroundColor: AppTheme.primary),
                    child: const Text('Save'),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
    if (result == null || !mounted) return;
    await AppData.instance.setAvailability(result);
    unawaited(_svc.publishPresence());
    if (mounted) {
      AppToast.success(
          context, result.isEmpty ? 'Status cleared' : 'Status: $result');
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

  Future<void> _message(Friend f) async {
    await Navigator.pushNamed(
      context,
      '/chat',
      arguments: {
        'peer': f.peerId,
        'name': f.displayName,
      },
    );
    if (mounted) setState(() {});
  }

  /// "Online · Walking · 82%", or "Offline", for one friend.
  String _presenceLine(Friend f) {
    final p = _presence[f.peerId];
    if (p == null || !p.online) return 'Offline';
    final parts = <String>[
      if (p.availability.isNotEmpty) p.availability,
      if (p.activity != FriendActivity.unknown) FriendPresence.label(p.activity),
      if (p.battery != null) '${p.battery}%${p.charging ? ' ⚡' : ''}',
      if (p.noSpendStreak > 0) '${p.noSpendStreak}d no-spend',
    ];
    if (parts.isEmpty) return 'Online';
    return parts.join(' · ');
  }

  @override
  Widget build(BuildContext context) {
    final unreadTotal = AppData.instance.unreadMessages.length;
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
                  tooltip: 'Messages',
                  onPressed: () async {
                    await Navigator.pushNamed(context, '/messages');
                    if (mounted) setState(() {});
                  },
                  icon: Badge(
                    isLabelVisible: unreadTotal > 0,
                    label: Text('$unreadTotal'),
                    backgroundColor: AppTheme.primary,
                    child: const Icon(Icons.forum_outlined,
                        color: AppTheme.textMuted, size: 20),
                  ),
                ),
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
            _row(
              leading: const Icon(Icons.waving_hand_rounded,
                  color: AppTheme.warning, size: 18),
              title: AppData.instance.availability.isEmpty
                  ? "Set what's free friends see"
                  : AppData.instance.availability,
              subtitle: 'Your availability · tap to change',
              trailing: TextButton(
                onPressed: _editAvailability,
                child: Text(
                  AppData.instance.availability.isEmpty ? 'Set' : 'Change',
                  style: const TextStyle(fontSize: 12),
                ),
              ),
            ),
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
                        tooltip: 'Message',
                        onPressed: f.peerId.trim().isEmpty
                            ? null
                            : () => _message(f),
                        icon: const Icon(Icons.chat_bubble_outline_rounded,
                            size: 17, color: AppTheme.primary),
                      ),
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
}
