// Safety check-in, rebuilt as an extension.
//
// This UI was formerly the app's built-in Safety screen and now lives only
// here, in interpreted Dart, wired to the real check-in system through the
// host's `safety` surface: check-ins via `hostSafetyCheckIns`, arming with
// `hostArmSafety` (using the same split-friendly friend list), confirming
// with `hostConfirmSafety` and clearing with `hostClearSafety`. If a timer
// expires unconfirmed, the chosen friends still get the heads-up on their
// own phone over the peer network.
//
// AppTheme is not bridged, so the app colors are inlined as constants.

import 'package:flutter/material.dart';

import 'ext_api.dart';

void main() {}

Widget build(BuildContext context) => const SafetyScreen();

// The app's theme colors (lib/theme/app_theme.dart), inlined. AppTheme is
// not available to extensions.
const Color kPrimary = Color(0xFF9333EA);
const Color kBg = Color(0xFF000000);
const Color kCard = Color(0xFF1A1025);
const Color kTextDark = Color(0xFFF2F2F7);
const Color kTextMuted = Color(0xFF98989D);
const Color kSavings = Color(0xFF34C759);
const Color kDanger = Color(0xFFE53935);

const int kMaxContacts = 8;
const int kMaxNoteLength = 120;

class SafetyScreen extends StatefulWidget {
  const SafetyScreen({super.key});

  @override
  State<SafetyScreen> createState() => _SafetyScreenState();
}

class _SafetyScreenState extends State<SafetyScreen> {
  List<Map<String, dynamic>> _checkIns = [];

  @override
  void initState() {
    super.initState();
    _reload();
  }

  void _reload() {
    try {
      final checkIns = hostSafetyCheckIns();
      if (!mounted) return;
      setState(() => _checkIns = checkIns);
    } catch (_) {}
  }

  void _toast(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _arm() async {
    final friends = hostSplitFriends();
    if (friends.isEmpty) {
      _toast('Add friends first: they are the ones who get the heads-up.');
      return;
    }
    final selected = <String>{};
    final note = TextEditingController();
    var minutes = 30;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setLocal) => AlertDialog(
          backgroundColor: kCard,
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
                  style: TextStyle(color: kTextMuted, fontSize: 11.5),
                ),
                const SizedBox(height: 12),
                const Text('Confirm within',
                    style: TextStyle(
                        color: kTextDark,
                        fontSize: 12.5,
                        fontWeight: FontWeight.w700)),
                Wrap(
                  spacing: 6,
                  children: [
                    for (final m in const [5, 15, 30, 60, 120, 240])
                      ChoiceChip(
                        label: Text(m < 60 ? '$m min' : '${m ~/ 60} h'),
                        selected: minutes == m,
                        selectedColor: kPrimary,
                        backgroundColor: kBg,
                        labelStyle: TextStyle(
                            color:
                                minutes == m ? Colors.white : kTextMuted,
                            fontSize: 12),
                        onSelected: (_) => setLocal(() => minutes = m),
                      ),
                  ],
                ),
                const SizedBox(height: 8),
                TextField(
                  controller: note,
                  maxLength: kMaxNoteLength,
                  textCapitalization: TextCapitalization.sentences,
                  decoration: const InputDecoration(
                    labelText: 'Where are you going? (optional)',
                    hintText: 'e.g. Walking home from work',
                    counterText: '',
                  ),
                ),
                const SizedBox(height: 8),
                const Text('Alert if I don\'t confirm',
                    style: TextStyle(
                        color: kTextDark,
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
                          activeColor: kPrimary,
                          value: selected.contains(f['peerId']),
                          title: Text(f['label'] as String? ?? 'Friend',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                  color: kTextDark, fontSize: 13)),
                          onChanged: (on) => setLocal(() {
                            final id = f['peerId'] as String? ?? '';
                            if (on == true) {
                              if (selected.length < kMaxContacts) {
                                selected.add(id);
                              }
                            } else {
                              selected.remove(id);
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
                child: const Text('Cancel')),
            FilledButton(
                onPressed: () => Navigator.pop(ctx, true),
                style: FilledButton.styleFrom(backgroundColor: kPrimary),
                child: const Text('Start timer')),
          ],
        ),
      ),
    );
    final n = note.text.trim();
    note.dispose();
    if (ok != true) return;
    if (selected.isEmpty) {
      _toast('Pick at least one friend to alert.');
      return;
    }
    Map<String, dynamic>? checkIn;
    try {
      checkIn = await hostArmSafety(
          minutes: minutes, contactPeerIds: selected.toList(), note: n);
    } catch (_) {}
    _reload();
    if (checkIn != null) _toast('Timer started');
  }

  Future<void> _confirm(Map<String, dynamic> c) async {
    var ok = false;
    try {
      ok = await hostConfirmSafety(c['id'] as String);
    } catch (_) {}
    _reload();
    _toast(ok ? 'Your friends have been told you\'re safe' : 'Too late');
  }

  @override
  Widget build(BuildContext context) {
    final armed =
        _checkIns.where((c) => c['armed'] == true).toList();
    final past =
        _checkIns.where((c) => c['armed'] != true).toList();
    return Scaffold(
      backgroundColor: kBg,
      appBar: AppBar(
        backgroundColor: kBg,
        elevation: 0,
        scrolledUnderElevation: 0,
        foregroundColor: kTextDark,
        title: const Text('Safety check-in',
            style: TextStyle(
                color: kTextDark,
                fontSize: 18,
                fontWeight: FontWeight.w800)),
      ),
      floatingActionButton: armed.isEmpty
          ? FloatingActionButton.extended(
              onPressed: _arm,
              backgroundColor: kPrimary,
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
                  for (final c in armed)
                    _armedCard(c),
                  if (past.isNotEmpty) ...[
                    const Padding(
                      padding: EdgeInsets.fromLTRB(4, 16, 4, 8),
                      child: Text('Earlier',
                          style: TextStyle(
                              color: kTextMuted,
                              fontSize: 12,
                              fontWeight: FontWeight.w700)),
                    ),
                    for (final c in past) _pastCard(c),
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
                color: kTextMuted, size: 48),
            const SizedBox(height: 12),
            const Text('Get home safe',
                style: TextStyle(
                    color: kTextDark,
                    fontSize: 16,
                    fontWeight: FontWeight.w700)),
            const SizedBox(height: 6),
            const Text(
              'Arm a timer before you head out. Confirm you are safe before '
              'it runs out, and the friends you picked get a heads-up if you '
              'don\'t.\n\nBest-effort over the peer network: not an '
              'emergency service.',
              textAlign: TextAlign.center,
              style: TextStyle(color: kTextMuted, fontSize: 12),
            ),
          ],
        ),
      ),
    );
  }

  Widget _armedCard(Map<String, dynamic> c) {
    final urgent = ((c['msLeft'] as int?) ?? 0) < 300000;
    final note = c['note'] as String? ?? '';
    final count = c['contactCount'] as int? ?? 0;
    return Card(
      color: kCard.withValues(alpha: 0.95),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: BorderSide(
            color: urgent
                ? Colors.red.withValues(alpha: 0.6)
                : kPrimary.withValues(alpha: 0.5),
            width: 1.5),
      ),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          children: [
            Icon(Icons.timer_outlined,
                size: 30, color: urgent ? Colors.red : kPrimary),
            const SizedBox(height: 8),
            Text(
              c['leftLabel'] as String? ?? '',
              style: TextStyle(
                  color: urgent ? Colors.red : kTextDark,
                  fontSize: 24,
                  fontWeight: FontWeight.w800),
            ),
            if (note.isNotEmpty) ...[
              const SizedBox(height: 4),
              Text(note,
                  textAlign: TextAlign.center,
                  style:
                      const TextStyle(color: kTextMuted, fontSize: 12)),
            ],
            const SizedBox(height: 4),
            Text(
              'Alerting $count friend${count == 1 ? '' : 's'} if not confirmed',
              style: const TextStyle(color: kTextMuted, fontSize: 11),
            ),
            const SizedBox(height: 12),
            FilledButton.icon(
              onPressed: () => _confirm(c),
              style: FilledButton.styleFrom(
                  backgroundColor: kSavings,
                  foregroundColor: Colors.white),
              icon: const Icon(Icons.check_rounded, size: 18),
              label: const Text('I\'m safe'),
            ),
          ],
        ),
      ),
    );
  }

  Widget _pastCard(Map<String, dynamic> c) {
    final safe = c['safe'] == true;
    final note = c['note'] as String? ?? '';
    return Card(
      color: kCard.withValues(alpha: 0.5),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      child: ListTile(
        leading: Icon(
          safe
              ? Icons.check_circle_outline_rounded
              : Icons.warning_amber_rounded,
          color: safe ? kSavings : Colors.red,
          size: 20,
        ),
        title: Text(
          safe ? 'Confirmed safe' : 'Timer expired · friends alerted',
          style: TextStyle(
              color: kTextDark.withValues(alpha: 0.7),
              fontSize: 13,
              fontWeight: FontWeight.w600),
        ),
        subtitle: note.isEmpty
            ? null
            : Text(note,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(color: kTextMuted, fontSize: 11)),
        trailing: IconButton(
          icon: const Icon(Icons.close_rounded,
              size: 16, color: kTextMuted),
          onPressed: () async {
            try {
              await hostClearSafety(c['id'] as String);
            } catch (_) {}
            _reload();
          },
        ),
      ),
    );
  }
}
