import 'dart:async';

import 'package:flutter/material.dart';

import 'package:buckme_savings/data/app_data.dart';
import 'package:buckme_savings/models/safety_check_in.dart';
import 'package:buckme_savings/services/friend_service.dart';
import 'package:buckme_savings/theme/app_theme.dart';
import 'package:buckme_savings/widgets/app_toast.dart';

/// Safety check-ins: arm a timer before heading out, pick trusted friends,
/// and confirm you are safe before it runs out. If the timer expires
/// unconfirmed, the friends on the list get a heads-up on their own phone.
///
/// This is not an emergency service: the alert only travels over the peer
/// network, so it needs connectivity and is best-effort. The screen says so.
class SafetyScreen extends StatefulWidget {
  const SafetyScreen({super.key});

  @override
  State<SafetyScreen> createState() => _SafetyScreenState();
}

class _SafetyScreenState extends State<SafetyScreen> {
  List<SafetyCheckIn> _checkIns = [];
  StreamSubscription<List<SafetyCheckIn>>? _sub;

  @override
  void initState() {
    super.initState();
    _checkIns = FriendService.instance.safetyCheckInsNow;
    _sub = FriendService.instance.safetyUpdates.listen((list) {
      if (mounted) setState(() => _checkIns = list);
    });
  }

  @override
  void dispose() {
    _sub?.cancel();
    super.dispose();
  }

  String get _myPeer =>
      FriendService.instance.peerId ?? AppData.instance.peerId;

  Future<void> _arm() async {
    final friends = AppData.instance.friends
        .where((f) => !f.pending && f.peerId.trim().isNotEmpty)
        .toList();
    if (friends.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
          content: Text(
              'Add friends first: they are the ones who get the heads-up.')));
      return;
    }
    final selected = <String>{};
    final note = TextEditingController();
    var minutes = 30;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setLocal) => AlertDialog(
          backgroundColor: AppTheme.card,
          title: const Text('Safety check-in',
              style: TextStyle(fontSize: 17, fontWeight: FontWeight.bold)),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'Pick who to alert if you do not confirm in time. The '
                  'heads-up goes over the peer network, so it needs '
                  'connectivity and is best-effort.',
                  style: TextStyle(color: AppTheme.textMuted, fontSize: 11.5),
                ),
                const SizedBox(height: 12),
                Text('Confirm within',
                    style: TextStyle(
                        color: AppTheme.textDark,
                        fontSize: 12.5,
                        fontWeight: FontWeight.w700)),
                Wrap(
                  spacing: 6,
                  children: [
                    for (final m in const [5, 15, 30, 60, 120, 240])
                      ChoiceChip(
                        label: Text(m < 60 ? '$m min' : '${m ~/ 60} h'),
                        selected: minutes == m,
                        selectedColor: AppTheme.primary,
                        backgroundColor: AppTheme.bg,
                        labelStyle: TextStyle(
                            color: minutes == m
                                ? Colors.white
                                : AppTheme.textMuted,
                            fontSize: 12),
                        onSelected: (_) => setLocal(() => minutes = m),
                      ),
                  ],
                ),
                const SizedBox(height: 8),
                TextField(
                  controller: note,
                  maxLength: SafetyCheckIn.maxNoteLength,
                  textCapitalization: TextCapitalization.sentences,
                  decoration: const InputDecoration(
                    labelText: 'Where are you going? (optional)',
                    hintText: 'e.g. Walking home from work',
                    counterText: '',
                  ),
                ),
                const SizedBox(height: 8),
                Text('Alert if I don\'t confirm',
                    style: TextStyle(
                        color: AppTheme.textDark,
                        fontSize: 12.5,
                        fontWeight: FontWeight.w700)),
                ConstrainedBox(
                  constraints: const BoxConstraints(maxHeight: 220),
                  child: ListView(
                    shrinkWrap: true,
                    children: [
                      for (final f in friends)
                        CheckboxListTile(
                          dense: true,
                          contentPadding: EdgeInsets.zero,
                          activeColor: AppTheme.primary,
                          value: selected.contains(f.peerId),
                          title: Text(f.displayName,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                  color: AppTheme.textDark, fontSize: 13)),
                          onChanged: (on) => setLocal(() {
                            if (on == true) {
                              if (selected.length <
                                  SafetyCheckIn.maxContacts) {
                                selected.add(f.peerId);
                              }
                            } else {
                              selected.remove(f.peerId);
                            }
                          }),
                        ),
                    ],
                  ),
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
              style: FilledButton.styleFrom(backgroundColor: AppTheme.primary),
              child: const Text('Start timer'),
            ),
          ],
        ),
      ),
    );
    final n = note.text.trim();
    note.dispose();
    if (ok != true || !mounted) return;
    if (selected.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
          content: Text('Pick at least one friend to alert.')));
      return;
    }
    await FriendService.instance.armSafetyCheckIn(
      duration: Duration(minutes: minutes),
      contacts: selected,
      note: n,
    );
    if (mounted) AppToast.success(context, 'Timer started');
  }

  Future<void> _confirm(SafetyCheckIn c) async {
    final ok = await FriendService.instance.confirmSafety(c.id);
    if (mounted) {
      AppToast.success(
          context, ok ? 'Your friends have been told you\'re safe' : 'Too late');
    }
  }

  @override
  Widget build(BuildContext context) {
    final armed = _checkIns.where((c) => c.isArmed).toList();
    final past = _checkIns.where((c) => !c.isArmed).toList();
    return Scaffold(
      backgroundColor: AppTheme.bg,
      appBar: AppBar(
        backgroundColor: AppTheme.bg,
        elevation: 0,
        scrolledUnderElevation: 0,
        foregroundColor: AppTheme.textDark,
        title: const Text('Safety check-in',
            style: TextStyle(
                color: AppTheme.textDark,
                fontSize: 18,
                fontWeight: FontWeight.w800)),
      ),
      floatingActionButton: armed.isEmpty
          ? FloatingActionButton.extended(
              onPressed: _arm,
              backgroundColor: AppTheme.primary,
              foregroundColor: Colors.white,
              icon: const Icon(Icons.timer_outlined, size: 20),
              label: const Text('Start a timer'),
            )
          : null,
      body: SafeArea(
        top: false,
        child: _checkIns.isEmpty
            ? _empty()
            : ListView(
                padding: const EdgeInsets.fromLTRB(12, 8, 12, 88),
                children: [
                  for (final c in armed) _ArmedCard(checkIn: c, onConfirm: () => _confirm(c)),
                  if (past.isNotEmpty) ...[
                    const Padding(
                      padding: EdgeInsets.fromLTRB(4, 16, 4, 8),
                      child: Text('Earlier',
                          style: TextStyle(
                              color: AppTheme.textMuted,
                              fontSize: 12,
                              fontWeight: FontWeight.w700)),
                    ),
                    for (final c in past) _PastCard(checkIn: c),
                  ],
                ],
              ),
      ),
    );
  }

  Widget _empty() {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.health_and_safety_outlined,
                color: AppTheme.textMuted, size: 48),
            const SizedBox(height: 12),
            const Text('Get home safe',
                style: TextStyle(
                    color: AppTheme.textDark,
                    fontSize: 16,
                    fontWeight: FontWeight.w700)),
            const SizedBox(height: 6),
            const Text(
              'Arm a timer before you head out. Confirm you are safe before '
              'it runs out, and the friends you picked get a heads-up if you '
              'don\'t.\n\nBest-effort over the peer network: not an '
              'emergency service.',
              textAlign: TextAlign.center,
              style: TextStyle(color: AppTheme.textMuted, fontSize: 12),
            ),
          ],
        ),
      ),
    );
  }
}

class _ArmedCard extends StatelessWidget {
  const _ArmedCard({required this.checkIn, required this.onConfirm});

  final SafetyCheckIn checkIn;
  final VoidCallback onConfirm;

  @override
  Widget build(BuildContext context) {
    final urgent = checkIn.msLeft < 300000;
    return Card(
      color: AppTheme.card.withValues(alpha: 0.95),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: BorderSide(
            color: urgent
                ? Colors.red.withValues(alpha: 0.6)
                : AppTheme.primary.withValues(alpha: 0.5),
            width: 1.5),
      ),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          children: [
            Icon(Icons.timer_outlined,
                size: 30,
                color: urgent ? Colors.red : AppTheme.primary),
            const SizedBox(height: 8),
            Text(
              checkIn.leftLabel,
              style: TextStyle(
                  color: urgent ? Colors.red : AppTheme.textDark,
                  fontSize: 24,
                  fontWeight: FontWeight.w800),
            ),
            if (checkIn.note.isNotEmpty) ...[
              const SizedBox(height: 4),
              Text(checkIn.note,
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                      color: AppTheme.textMuted, fontSize: 12)),
            ],
            const SizedBox(height: 4),
            Text(
              'Alerting ${checkIn.contacts.length} friend${checkIn.contacts.length == 1 ? '' : 's'} if not confirmed',
              style: const TextStyle(color: AppTheme.textMuted, fontSize: 11),
            ),
            const SizedBox(height: 12),
            FilledButton.icon(
              onPressed: onConfirm,
              style: FilledButton.styleFrom(
                  backgroundColor: AppTheme.savings,
                  foregroundColor: Colors.white),
              icon: const Icon(Icons.check_rounded, size: 18),
              label: const Text('I\'m safe'),
            ),
          ],
        ),
      ),
    );
  }
}

class _PastCard extends StatelessWidget {
  const _PastCard({required this.checkIn});

  final SafetyCheckIn checkIn;

  @override
  Widget build(BuildContext context) {
    final safe = checkIn.isSafe;
    return Card(
      color: AppTheme.card.withValues(alpha: 0.5),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      child: ListTile(
        leading: Icon(
          safe ? Icons.check_circle_outline_rounded : Icons.warning_amber_rounded,
          color: safe ? AppTheme.savings : Colors.red,
          size: 20,
        ),
        title: Text(
          safe ? 'Confirmed safe' : 'Timer expired · friends alerted',
          style: TextStyle(
              color: AppTheme.textDark.withValues(alpha: 0.7),
              fontSize: 13,
              fontWeight: FontWeight.w600),
        ),
        subtitle: checkIn.note.isEmpty
            ? null
            : Text(checkIn.note,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style:
                    const TextStyle(color: AppTheme.textMuted, fontSize: 11)),
        trailing: IconButton(
          icon: const Icon(Icons.close_rounded,
              size: 16, color: AppTheme.textMuted),
          onPressed: () =>
              FriendService.instance.clearSafety(checkIn.id),
        ),
      ),
    );
  }
}
