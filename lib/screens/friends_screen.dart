import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'package:buckme_savings/data/app_data.dart';
import 'package:buckme_savings/models/social.dart';
import 'package:buckme_savings/services/friend_service.dart';
import 'package:buckme_savings/services/story_image.dart';
import 'package:buckme_savings/services/story_service.dart';
import 'package:buckme_savings/theme/app_theme.dart';
import 'package:buckme_savings/widgets/app_toast.dart';

/// Friends over the peer network, with the stories they share at places
/// (ATMs, terminals).
class FriendsScreen extends StatefulWidget {
  const FriendsScreen({super.key});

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
  StreamSubscription<String>? _statusSub;
  StreamSubscription<List<NearbyFriend>>? _nearbySub;
  StreamSubscription<Story>? _storySub;
  StreamSubscription<Friend>? _friendSub;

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
    _start();
  }

  Future<void> _start() async {
    await _svc.start(name: AppData.instance.userName);
    if (!mounted) return;
    setState(() {
      _status = _svc.peerId == null ? _status : 'Online as ${_svc.peerId}';
      _nearby = _svc.nearbyNow;
    });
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
    _addController.dispose();
    super.dispose();
  }

  Future<void> _copyId() async {
    final id = _svc.peerId;
    if (id == null) return;
    await Clipboard.setData(ClipboardData(text: id));
    if (mounted) AppToast.success(context, 'Your friend code copied');
  }

  Future<void> _add(String peerId, {String? name}) async {
    final ok = await _svc.addFriend(peerId, name: name);
    if (!mounted) return;
    if (ok) {
      AppToast.success(context, 'Friend request sent');
      _reload();
    } else {
      AppToast.warning(context, 'Could not reach that friend code');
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
                IconButton(
                  onPressed: () => Navigator.pop(context),
                  icon: const Icon(Icons.arrow_back_ios_new,
                      color: AppTheme.textDark, size: 20),
                ),
                const Text('Friends',
                    style: TextStyle(
                        fontSize: 20,
                        fontWeight: FontWeight.bold,
                        color: AppTheme.textDark)),
                const Spacer(),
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
                  title: n.name,
                  subtitle: n.peerId,
                  trailing: TextButton(
                    onPressed: () => _add(n.peerId, name: n.name),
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
                  leading: Icon(
                    f.pending ? Icons.hourglass_top : Icons.person,
                    color: f.pending ? AppTheme.warning : AppTheme.savings,
                    size: 18,
                  ),
                  title: f.name,
                  subtitle: f.peerId,
                  trailing: IconButton(
                    onPressed: () => _remove(f),
                    icon: const Icon(Icons.person_remove_outlined,
                        size: 17, color: AppTheme.textMuted),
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
