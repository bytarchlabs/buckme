import 'dart:async';

import 'package:flutter/material.dart';

import 'package:buckme_savings/data/app_data.dart';
import 'package:buckme_savings/models/errand.dart';
import 'package:buckme_savings/services/friend_service.dart';
import 'package:buckme_savings/services/live_location_service.dart';
import 'package:buckme_savings/theme/app_theme.dart';
import 'package:buckme_savings/widgets/app_toast.dart';

/// Errand pings: friends ask each other for a small hand ("pick up bread",
/// "drop a parcel") and whoever is free takes it. Pings can carry a location
/// and expire after 24 hours.
class ErrandsScreen extends StatefulWidget {
  const ErrandsScreen({super.key});

  @override
  State<ErrandsScreen> createState() => _ErrandsScreenState();
}

class _ErrandsScreenState extends State<ErrandsScreen> {
  List<Errand> _errands = [];
  StreamSubscription<List<Errand>>? _sub;

  @override
  void initState() {
    super.initState();
    _errands = FriendService.instance.errandsNow;
    _sub = FriendService.instance.errandUpdates.listen((list) {
      if (mounted) setState(() => _errands = list);
    });
  }

  @override
  void dispose() {
    _sub?.cancel();
    super.dispose();
  }

  String get _myPeer =>
      FriendService.instance.peerId ?? AppData.instance.peerId;

  Future<void> _postErrand() async {
    final title = TextEditingController();
    final place = TextEditingController();
    final reward = TextEditingController();
    final note = TextEditingController();
    var pinLocation = false;
    String? error;
    final result = await showDialog<
        ({String title, String place, double reward, String note, bool pin})>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setLocal) => AlertDialog(
          backgroundColor: AppTheme.card,
          title: const Text('Ask for a hand',
              style: TextStyle(fontSize: 17, fontWeight: FontWeight.bold)),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'Ping your friends with a small errand. Whoever is free can '
                  'take it. Pings expire after 24 hours.',
                  style: TextStyle(color: AppTheme.textMuted, fontSize: 12),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: title,
                  autofocus: true,
                  textCapitalization: TextCapitalization.sentences,
                  decoration: const InputDecoration(
                    labelText: 'What do you need?',
                    hintText: 'e.g. Pick up bread',
                  ),
                ),
                TextField(
                  controller: place,
                  textCapitalization: TextCapitalization.words,
                  decoration: const InputDecoration(
                    labelText: 'Where (optional)',
                    hintText: 'e.g. Corner shop on 5th',
                  ),
                ),
                Row(
                  children: [
                    Expanded(
                      child: TextField(
                        controller: reward,
                        keyboardType: const TextInputType.numberWithOptions(
                            decimal: true),
                        decoration: const InputDecoration(
                          labelText: 'Thank-you (optional)',
                          prefixText: '\$ ',
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: TextField(
                        controller: note,
                        textCapitalization: TextCapitalization.sentences,
                        decoration: const InputDecoration(
                          labelText: 'Note (optional)',
                          hintText: 'e.g. before 6pm',
                        ),
                      ),
                    ),
                  ],
                ),
                CheckboxListTile(
                  contentPadding: EdgeInsets.zero,
                  dense: true,
                  controlAffinity: ListTileControlAffinity.leading,
                  activeColor: AppTheme.accent,
                  value: pinLocation,
                  onChanged: (v) =>
                      setLocal(() => pinLocation = v ?? false),
                  title: const Text('Attach my current location',
                      style: TextStyle(
                          color: AppTheme.textDark, fontSize: 12.5)),
                ),
                if (error != null)
                  Padding(
                    padding: const EdgeInsets.only(top: 4),
                    child: Text(error!,
                        style: const TextStyle(
                            color: AppTheme.warning, fontSize: 12)),
                  ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () {
                final t = title.text.trim();
                if (t.isEmpty) {
                  setLocal(() => error = 'Say what you need');
                  return;
                }
                var r = 0.0;
                final rewardText = reward.text.trim();
                if (rewardText.isNotEmpty) {
                  r = double.tryParse(rewardText.replaceAll(',', '.')) ?? -1;
                  if (r < 0) {
                    setLocal(() => error = 'Thank-you should be a number');
                    return;
                  }
                }
                Navigator.pop(ctx, (
                  title: t,
                  place: place.text.trim(),
                  reward: r,
                  note: note.text.trim(),
                  pin: pinLocation,
                ));
              },
              child: const Text('Ping friends'),
            ),
          ],
        ),
      ),
    );
    title.dispose();
    place.dispose();
    reward.dispose();
    note.dispose();
    if (result == null || !mounted) return;
    double? lat;
    double? lng;
    if (result.pin) {
      final pos = LiveLocationService.instance.current ??
          await LiveLocationService.instance.start();
      lat = pos?.latitude;
      lng = pos?.longitude;
    }
    await FriendService.instance.postErrand(
      title: result.title,
      place: result.place,
      reward: result.reward,
      note: result.note,
      lat: lat,
      lng: lng,
    );
    if (!mounted) return;
    setState(() => _errands = FriendService.instance.errandsNow);
    AppToast.success(
        context,
        result.pin && lat == null
            ? 'Errand pinged (location unavailable, no pin)'
            : 'Errand pinged to your friends');
  }

  Future<void> _accept(Errand e) async {
    final ok = await FriendService.instance.acceptErrand(e.id);
    if (!mounted) return;
    setState(() => _errands = FriendService.instance.errandsNow);
    if (ok) AppToast.success(context, 'You\'re on it: ${e.title}');
  }

  Future<void> _complete(Errand e) async {
    final ok = await FriendService.instance.completeErrand(e.id);
    if (!mounted) return;
    setState(() => _errands = FriendService.instance.errandsNow);
    if (ok) AppToast.success(context, 'Marked done: ${e.title}');
  }

  Future<void> _reopen(Errand e) async {
    final ok = await FriendService.instance.reopenErrand(e.id);
    if (!mounted) return;
    setState(() => _errands = FriendService.instance.errandsNow);
    if (ok) AppToast.info(context, 'Released: ${e.title}');
  }

  Future<void> _remove(Errand e) async {
    await FriendService.instance.removeErrand(e.id);
    if (!mounted) return;
    setState(() => _errands = FriendService.instance.errandsNow);
    AppToast.info(context, 'Errand removed');
  }

  Future<void> _hide(Errand e) async {
    await FriendService.instance.dismissErrand(e.id);
    if (!mounted) return;
    setState(() => _errands = FriendService.instance.errandsNow);
    AppToast.info(context, 'Errand hidden on this phone');
  }

  @override
  Widget build(BuildContext context) {
    final open = _errands.where((e) => e.status == ErrandStatus.open).toList();
    final accepted =
        _errands.where((e) => e.status == ErrandStatus.accepted).toList();
    final done = _errands.where((e) => e.status == ErrandStatus.done).toList();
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
                const Expanded(
                  child: Text('Errand pings',
                      style: TextStyle(
                          fontSize: 20,
                          fontWeight: FontWeight.bold,
                          color: AppTheme.textDark)),
                ),
                FilledButton.icon(
                  onPressed: _postErrand,
                  style: FilledButton.styleFrom(
                    backgroundColor: AppTheme.primary,
                    foregroundColor: Colors.white,
                    padding: const EdgeInsets.symmetric(horizontal: 12),
                    minimumSize: const Size(0, 36),
                  ),
                  icon: const Icon(Icons.campaign, size: 15),
                  label: const Text('Ask for a hand',
                      style: TextStyle(fontSize: 12)),
                ),
              ],
            ),
            const SizedBox(height: 4),
            const Text(
              'Small favors friends can do for each other: pick something up, '
              'drop a parcel, hold a spot. Whoever takes one shows up as the '
              'runner for everyone.',
              style: TextStyle(color: AppTheme.textMuted, fontSize: 11),
            ),
            const SizedBox(height: 14),
            if (_errands.isEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 24),
                child: Column(
                  children: [
                    const Icon(Icons.assignment_outlined,
                        color: AppTheme.textMuted, size: 36),
                    const SizedBox(height: 8),
                    const Text(
                      'No errands right now. Need a hand? Ping your friends.',
                      textAlign: TextAlign.center,
                      style: TextStyle(color: AppTheme.textMuted, fontSize: 12),
                    ),
                    const SizedBox(height: 12),
                    OutlinedButton.icon(
                      onPressed: _postErrand,
                      icon: const Icon(Icons.campaign, size: 15),
                      label: const Text('Ask for a hand'),
                    ),
                  ],
                ),
              )
            else ...[
              if (open.isNotEmpty) _group('Open', open),
              if (accepted.isNotEmpty) _group('On it', accepted),
              if (done.isNotEmpty) _group('Done', done),
            ],
          ],
        ),
      ),
    );
  }

  Widget _group(String title, List<Errand> items) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.only(bottom: 6, top: 4),
          child: Text(title,
              style: const TextStyle(
                  color: AppTheme.textMuted,
                  fontSize: 11,
                  fontWeight: FontWeight.bold,
                  letterSpacing: 0.6)),
        ),
        ...items.map(_errandCard),
        const SizedBox(height: 8),
      ],
    );
  }

  Widget _errandCard(Errand e) {
    final mine = e.createdBy == _myPeer;
    final runner = e.acceptedBy == _myPeer;
    final statusColor = e.status == ErrandStatus.open
        ? AppTheme.savings
        : e.status == ErrandStatus.accepted
            ? AppTheme.warning
            : AppTheme.textMuted;
    final statusLabel = e.status == ErrandStatus.open
        ? 'Open'
        : e.status == ErrandStatus.accepted
            ? 'On it'
            : 'Done';
    final who = mine ? 'You' : e.createdByName;
    final runnerName = runner ? 'You' : (e.acceptedByName ?? 'A friend');
    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: AppTheme.card,
        borderRadius: BorderRadius.circular(14),
        border: e.status == ErrandStatus.open
            ? Border.all(color: AppTheme.savings.withValues(alpha: 0.35))
            : null,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(
                e.status == ErrandStatus.open
                    ? Icons.assignment_outlined
                    : e.status == ErrandStatus.accepted
                        ? Icons.directions_run
                        : Icons.task_alt,
                color: statusColor,
                size: 18,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(e.title,
                    style: const TextStyle(
                        color: AppTheme.textDark,
                        fontWeight: FontWeight.bold,
                        fontSize: 14)),
              ),
              Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                decoration: BoxDecoration(
                  color: statusColor.withValues(alpha: 0.14),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Text(statusLabel,
                    style: TextStyle(
                        color: statusColor,
                        fontSize: 10,
                        fontWeight: FontWeight.bold)),
              ),
            ],
          ),
          const SizedBox(height: 4),
          Text(
            '${e.place.isEmpty ? 'Anywhere' : e.place} · asked by $who · '
            '${e.leftLabel}',
            style: const TextStyle(color: AppTheme.textMuted, fontSize: 11),
          ),
          if (e.reward > 0) ...[
            const SizedBox(height: 4),
            Text('\$${e.reward.toStringAsFixed(2)} thank-you offered',
                style: const TextStyle(
                    color: AppTheme.savings,
                    fontSize: 11.5,
                    fontWeight: FontWeight.w600)),
          ],
          if (e.note.isNotEmpty) ...[
            const SizedBox(height: 5),
            Text(e.note,
                style: const TextStyle(
                    color: AppTheme.textDark, fontSize: 12.5, height: 1.3)),
          ],
          if (e.acceptedBy != null) ...[
            const SizedBox(height: 5),
            Text(
              e.status == ErrandStatus.done
                  ? 'Done by ${runner ? 'you' : (e.acceptedByName ?? 'a friend')}'
                  : '$runnerName ${runner ? 'are' : 'is'} on it',
              style: const TextStyle(
                  color: AppTheme.textDark,
                  fontSize: 12,
                  fontWeight: FontWeight.w600),
            ),
          ],
          const SizedBox(height: 8),
          Wrap(
            spacing: 6,
            runSpacing: 4,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              if (e.status == ErrandStatus.open && !mine)
                _chip('I\'ll do it', Icons.pan_tool_alt, AppTheme.savings,
                    () => _accept(e)),
              if (e.status == ErrandStatus.open && mine)
                const Padding(
                  padding: EdgeInsets.symmetric(vertical: 6),
                  child: Text('Waiting for a friend to take it',
                      style:
                          TextStyle(color: AppTheme.textMuted, fontSize: 11)),
                ),
              if (e.status == ErrandStatus.accepted && (mine || runner))
                _chip('Mark done', Icons.check_circle, AppTheme.savings,
                    () => _complete(e)),
              if (e.status == ErrandStatus.accepted && runner)
                _chip('Release', Icons.undo, AppTheme.warning,
                    () => _reopen(e)),
              if (mine)
                _chip('Remove', Icons.delete_outline, AppTheme.warning,
                    () => _remove(e)),
              if (!mine)
                _chip('Hide', Icons.visibility_off, AppTheme.textMuted,
                    () => _hide(e)),
            ],
          ),
        ],
      ),
    );
  }

  Widget _chip(
      String label, IconData icon, Color color, VoidCallback onTap) {
    return ActionChip(
      avatar: Icon(icon, color: color, size: 13),
      label: Text(label, style: const TextStyle(fontSize: 10)),
      backgroundColor: color.withValues(alpha: 0.10),
      side: BorderSide.none,
      visualDensity: VisualDensity.compact,
      onPressed: onTap,
    );
  }
}
