// Friends, the friends tab rebuilt as an extension.
//
// This UI was formerly the app's built-in Friends screen and now lives
// only here, in interpreted Dart, wired to the real peer network through
// the host's `chat` surface: the friend list comes from `hostFriends`,
// identity and presence from `hostMyPeerId` / `hostFriendPresence` /
// `hostNearbyPeers`, and adding, nudging and removing friends goes through
// `hostAddFriend` / `hostNudge` / `hostRemoveFriend`. A friend's chat opens
// the native chat screen through the `navigation` surface.
//
// The QR code and system share sheet are not on the extension surface, so
// the invite is shown as a selectable link instead.
//
// AppTheme is not bridged, so the app colors are inlined as constants.

import 'package:flutter/material.dart';

import 'ext_api.dart';

void main() {}

Widget build(BuildContext context) => const FriendsScreen();

// The app's theme colors (lib/theme/app_theme.dart), inlined. AppTheme is
// not available to extensions.
const Color kPrimary = Color(0xFF9333EA);
const Color kBg = Color(0xFF000000);
const Color kCard = Color(0xFF1A1025);
const Color kTextDark = Color(0xFFF2F2F7);
const Color kTextMuted = Color(0xFF98989D);
const Color kSavings = Color(0xFF34C759);
const Color kWarning = Color(0xFFFF9500);

class FriendsScreen extends StatefulWidget {
  const FriendsScreen({super.key});

  @override
  State<FriendsScreen> createState() => _FriendsScreenState();
}

class _FriendsScreenState extends State<FriendsScreen> {
  final _addController = TextEditingController();
  List<Map<String, dynamic>> _friends = [];
  List<Map<String, dynamic>> _nearby = [];
  Map<String, Map<String, dynamic>> _presence = {};
  String _peerId = '';
  String _inviteLink = '';

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _addController.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    List<Map<String, dynamic>> friends = [];
    List<Map<String, dynamic>> nearby = [];
    Map<String, Map<String, dynamic>> presence = {};
    String peerId = '';
    String link = '';
    try {
      friends = hostFriends();
      nearby = hostNearbyPeers();
      for (final p in hostFriendPresence()) {
        presence[p['peerId'] as String] = p;
      }
      peerId = hostMyPeerId;
      link = hostInviteLink;
    } catch (_) {}
    try {
      await hostProbeFriends();
    } catch (_) {}
    if (!mounted) return;
    setState(() {
      _friends = friends;
      _nearby = nearby;
      _presence = presence;
      _peerId = peerId;
      _inviteLink = link;
    });
  }

  void _toast(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _add(String peerId, {String? name, String? username}) async {
    var ok = false;
    try {
      ok = await hostAddFriend(peerId, name: name);
    } catch (_) {}
    if (!mounted) return;
    if (ok) {
      _toast('Friend request sent');
      await _load();
    } else {
      _toast('Could not reach that friend code');
    }
  }

  Future<void> _nudge(Map<String, dynamic> f) async {
    var sent = false;
    try {
      sent = await hostNudge(f['peerId'] as String);
    } catch (_) {}
    if (!mounted) return;
    _toast(sent
        ? 'Nudged ${_displayName(f)}'
        : '${_displayName(f)} isn\'t reachable right now');
  }

  Future<void> _remove(Map<String, dynamic> f) async {
    try {
      await hostRemoveFriend(f['peerId'] as String);
    } catch (_) {}
    if (!mounted) return;
    await _load();
  }

  Future<void> _message(Map<String, dynamic> f) async {
    try {
      await hostOpenChat(peerId: f['peerId'] as String);
    } catch (_) {}
    if (mounted) await _load();
  }

  String _displayName(Map<String, dynamic> f) {
    final name = (f['name'] as String? ?? '').trim();
    return name.isEmpty ? 'Friend' : name;
  }

  String _fullLabel(Map<String, dynamic> f) {
    final name = _displayName(f);
    final username = (f['username'] as String? ?? '').trim();
    return username.isEmpty ? name : '$name (@$username)';
  }

  String _presenceLine(Map<String, dynamic> f) {
    final p = _presence[f['peerId']];
    if (p == null || p['online'] != true) return 'Offline';
    final parts = <String>[
      if ((p['availability'] as String? ?? '').isNotEmpty)
        p['availability'] as String,
      if ((p['activity'] as String? ?? 'unknown') != 'unknown')
        _activityLabel(p['activity'] as String),
      if (p['battery'] != null)
        '${p['battery']}%${p['charging'] == true ? ' ⚡' : ''}',
      if (((p['noSpendStreak'] as num?)?.toInt() ?? 0) > 0)
        '${p['noSpendStreak']}d no-spend',
    ];
    if (parts.isEmpty) return 'Online';
    return parts.join(' · ');
  }

  String _activityLabel(String activity) => switch (activity) {
        'stationary' => 'Stationary',
        'walking' => 'Walking',
        'biking' => 'Biking',
        'driving' => 'Driving',
        _ => 'Unknown',
      };

  void _showInvite() {
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: kCard,
      shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(18))),
      builder: (ctx) => Padding(
        padding: const EdgeInsets.fromLTRB(20, 16, 20, 24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text('Add me on BuckMe',
                style: TextStyle(
                    color: kTextDark,
                    fontSize: 16,
                    fontWeight: FontWeight.bold)),
            const SizedBox(height: 8),
            if (_peerId.isNotEmpty) ...[
              const Text('Friend code',
                  style: TextStyle(color: kTextMuted, fontSize: 11)),
              const SizedBox(height: 4),
              SelectableText(_peerId,
                  style: const TextStyle(color: kPrimary, fontSize: 13)),
              const SizedBox(height: 12),
            ],
            const Text('Invite link',
                style: TextStyle(color: kTextMuted, fontSize: 11)),
            const SizedBox(height: 4),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: kBg,
                borderRadius: BorderRadius.circular(10),
              ),
              child: SelectableText(_inviteLink,
                  style: const TextStyle(color: kPrimary, fontSize: 12)),
            ),
            const SizedBox(height: 8),
            const Text(
              'Send it to a friend in any app: opening it adds you on BuckMe.',
              style: TextStyle(color: kTextMuted, fontSize: 11.5),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: kBg,
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            Row(
              children: [
                const Text('Friends',
                    style: TextStyle(
                        fontSize: 20,
                        fontWeight: FontWeight.bold,
                        color: kTextDark)),
                const Spacer(),
                IconButton(
                  tooltip: 'Show my invite',
                  onPressed: _showInvite,
                  icon: const Icon(Icons.ios_share,
                      color: kTextMuted, size: 20),
                ),
              ],
            ),
            const SizedBox(height: 4),
            Text(
              _peerId.isEmpty ? 'Starting…' : 'Online as $_peerId',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(color: kTextMuted, fontSize: 11),
            ),
            const SizedBox(height: 14),
            _section('Add a friend'),
            Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _addController,
                    style: const TextStyle(color: kTextDark, fontSize: 13),
                    decoration: InputDecoration(
                      hintText: 'Friend code (buckme-…)',
                      hintStyle: const TextStyle(
                          color: kTextMuted, fontSize: 12),
                      filled: true,
                      fillColor: kCard,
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
                      backgroundColor: kPrimary,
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
                      color: kSavings, size: 18),
                  title: (n['username'] as String? ?? '').trim().isEmpty
                      ? n['name'] as String? ?? ''
                      : '@${n['username']}',
                  subtitle: n['peerId'] as String? ?? '',
                  trailing: TextButton(
                    onPressed: () => _add(n['peerId'] as String,
                        name: n['name'] as String?,
                        username: n['username'] as String?),
                    child: const Text('Add'),
                  ),
                ),
            ],
            const SizedBox(height: 14),
            _section('My friends (${_friends.length})'),
            if (_friends.isEmpty)
              const Text(
                  'No friends yet. Share your friend code or add theirs.',
                  style: TextStyle(color: kTextMuted, fontSize: 12))
            else
              for (final f in _friends)
                _row(
                  leading: Stack(
                    clipBehavior: Clip.none,
                    children: [
                      Icon(
                        f['pending'] == true
                            ? Icons.hourglass_top
                            : Icons.person,
                        color: f['pending'] == true ? kWarning : kSavings,
                        size: 18,
                      ),
                      if (f['pending'] != true &&
                          _presence[f['peerId']]?['online'] == true)
                        Positioned(
                          right: -2,
                          bottom: -2,
                          child: Container(
                            width: 7,
                            height: 7,
                            decoration: const BoxDecoration(
                                color: kSavings, shape: BoxShape.circle),
                          ),
                        ),
                    ],
                  ),
                  title: _fullLabel(f),
                  subtitle: _presenceLine(f),
                  trailing: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      IconButton(
                        tooltip: 'Message',
                        onPressed: (f['peerId'] as String? ?? '').trim().isEmpty
                            ? null
                            : () => _message(f),
                        icon: const Icon(
                            Icons.chat_bubble_outline_rounded,
                            size: 17,
                            color: kPrimary),
                      ),
                      IconButton(
                        tooltip: 'Nudge (where are you?)',
                        onPressed: () => _nudge(f),
                        icon: const Icon(
                            Icons.notifications_active_outlined,
                            size: 17,
                            color: kPrimary),
                      ),
                      IconButton(
                        onPressed: () => _remove(f),
                        icon: const Icon(Icons.person_remove_outlined,
                            size: 17, color: kTextMuted),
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
                color: kTextDark,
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
          color: kCard,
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
                          color: kTextDark,
                          fontSize: 13,
                          fontWeight: FontWeight.w600)),
                  Text(subtitle,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                          color: kTextMuted, fontSize: 10)),
                ],
              ),
            ),
            if (trailing != null) trailing,
          ],
        ),
      );
}
