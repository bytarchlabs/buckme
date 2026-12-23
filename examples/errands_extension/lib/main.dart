// Errands, the errand-ping board rebuilt as an extension.
//
// This UI was formerly the app's built-in Errands screen and now lives only
// here, in interpreted Dart, wired to the real ping list through the host's
// `social` surface: pings are read with `hostErrands`, posted with
// `hostPostErrand`, taken with `hostAcceptErrand`, finished with
// `hostCompleteErrand` and released with `hostReopenErrand`. What an
// extension posts is broadcast to friends exactly like the host does.
//
// AppTheme is not bridged, so the app colors are inlined as constants.

import 'package:flutter/material.dart';

import 'ext_api.dart';

void main() {}

Widget build(BuildContext context) => const ErrandsScreen();

// The app's theme colors (lib/theme/app_theme.dart), inlined. AppTheme is
// not available to extensions.
const Color kPrimary = Color(0xFF9333EA);
const Color kAccent = Color(0xFFA855F7);
const Color kBg = Color(0xFF000000);
const Color kCard = Color(0xFF1A1025);
const Color kTextDark = Color(0xFFF2F2F7);
const Color kTextMuted = Color(0xFF98989D);
const Color kSavings = Color(0xFF34C759);
const Color kWarning = Color(0xFFFF9500);

class ErrandsScreen extends StatefulWidget {
  const ErrandsScreen({super.key});

  @override
  State<ErrandsScreen> createState() => _ErrandsScreenState();
}

class _ErrandsScreenState extends State<ErrandsScreen> {
  List<Map<String, dynamic>> _errands = [];

  @override
  void initState() {
    super.initState();
    _reload();
  }

  void _reload() {
    try {
      setState(() => _errands = hostErrands());
    } catch (_) {
      // The host reloads the list after every action anyway.
    }
  }

  Future<void> _postErrand() async {
    final title = TextEditingController();
    final place = TextEditingController();
    final reward = TextEditingController();
    final note = TextEditingController();
    var pinLocation = false;
    String? error;
    final result = await showDialog<List<Object?>>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setLocal) => AlertDialog(
          backgroundColor: kCard,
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
                  style: TextStyle(color: kTextMuted, fontSize: 12),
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
                  activeColor: kAccent,
                  value: pinLocation,
                  onChanged: (v) =>
                      setLocal(() => pinLocation = v ?? false),
                  title: const Text('Attach my current location',
                      style: TextStyle(color: kTextDark, fontSize: 12.5)),
                ),
                if (error != null)
                  Padding(
                    padding: const EdgeInsets.only(top: 4),
                    child: Text(error!,
                        style: const TextStyle(color: kWarning, fontSize: 12)),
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
                Navigator.pop(ctx, <Object?>[
                  t,
                  place.text.trim(),
                  r,
                  note.text.trim(),
                  pinLocation,
                ]);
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
    final pinned = result[4] as bool;
    double? lat;
    double? lng;
    if (pinned) {
      try {
        final pos = await hostLocationSnapshot();
        lat = pos == null ? null : (pos['lat'] as num?)?.toDouble();
        lng = pos == null ? null : (pos['lng'] as num?)?.toDouble();
      } catch (_) {}
    }
    try {
      await hostPostErrand(
        title: result[0] as String,
        place: result[1] as String,
        reward: result[2] as double,
        note: result[3] as String,
        lat: lat,
        lng: lng,
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(e.toString().replaceFirst('Exception: ', ''))));
      return;
    }
    if (!mounted) return;
    _reload();
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(pinned && lat == null
            ? 'Errand pinged (location unavailable, no pin)'
            : 'Errand pinged to your friends')));
  }

  Future<void> _accept(Map<String, dynamic> e) async {
    var ok = false;
    try {
      ok = await hostAcceptErrand(e['id'] as String);
    } catch (_) {}
    if (!mounted) return;
    _reload();
    if (ok) {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text("You're on it: ${e['title']}")));
    }
  }

  Future<void> _complete(Map<String, dynamic> e) async {
    var ok = false;
    try {
      ok = await hostCompleteErrand(e['id'] as String);
    } catch (_) {}
    if (!mounted) return;
    _reload();
    if (ok) {
      ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Marked done: ${e['title']}')));
    }
  }

  Future<void> _reopen(Map<String, dynamic> e) async {
    var ok = false;
    try {
      ok = await hostReopenErrand(e['id'] as String);
    } catch (_) {}
    if (!mounted) return;
    _reload();
    if (ok) {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text('Released: ${e['title']}')));
    }
  }

  Future<void> _remove(Map<String, dynamic> e) async {
    try {
      await hostRemoveErrand(e['id'] as String);
    } catch (_) {}
    if (!mounted) return;
    _reload();
    ScaffoldMessenger.of(context)
        .showSnackBar(const SnackBar(content: Text('Errand removed')));
  }

  @override
  Widget build(BuildContext context) {
    final open = _errands.where((e) => e['status'] == 'open').toList();
    final accepted =
        _errands.where((e) => e['status'] == 'accepted').toList();
    final done = _errands.where((e) => e['status'] == 'done').toList();
    return Scaffold(
      backgroundColor: kBg,
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            Row(
              children: [
                IconButton(
                  onPressed: () => Navigator.pop(context),
                  icon: const Icon(Icons.arrow_back_ios_new,
                      color: kTextDark, size: 20),
                ),
                const Expanded(
                  child: Text('Errand pings',
                      style: TextStyle(
                          fontSize: 20,
                          fontWeight: FontWeight.bold,
                          color: kTextDark)),
                ),
                FilledButton.icon(
                  onPressed: _postErrand,
                  style: FilledButton.styleFrom(
                    backgroundColor: kPrimary,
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
              style: TextStyle(color: kTextMuted, fontSize: 11),
            ),
            const SizedBox(height: 14),
            if (_errands.isEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 24),
                child: Column(
                  children: [
                    const Icon(Icons.assignment_outlined,
                        color: kTextMuted, size: 36),
                    const SizedBox(height: 8),
                    const Text(
                      'No errands right now. Need a hand? Ping your friends.',
                      textAlign: TextAlign.center,
                      style: TextStyle(color: kTextMuted, fontSize: 12),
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

  Widget _group(String title, List<Map<String, dynamic>> items) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.only(bottom: 6, top: 4),
          child: Text(title,
              style: const TextStyle(
                  color: kTextMuted,
                  fontSize: 11,
                  fontWeight: FontWeight.bold,
                  letterSpacing: 0.6)),
        ),
        ...items.map(_errandCard),
        const SizedBox(height: 8),
      ],
    );
  }

  Widget _errandCard(Map<String, dynamic> e) {
    final mine = e['mine'] == true;
    final runner = e['runner'] == true;
    final status = e['status'] as String;
    final statusColor = status == 'open'
        ? kSavings
        : status == 'accepted'
            ? kWarning
            : kTextMuted;
    final statusLabel = status == 'open'
        ? 'Open'
        : status == 'accepted'
            ? 'On it'
            : 'Done';
    final who = mine ? 'You' : (e['createdByName'] as String? ?? 'A friend');
    final runnerName = runner
        ? 'You'
        : (e['acceptedByName'] as String? ?? 'A friend');
    final reward = (e['reward'] as num?)?.toDouble() ?? 0.0;
    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: kCard,
        borderRadius: BorderRadius.circular(14),
        border: status == 'open'
            ? Border.all(color: kSavings.withValues(alpha: 0.35))
            : null,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(
                status == 'open'
                    ? Icons.assignment_outlined
                    : status == 'accepted'
                        ? Icons.directions_run
                        : Icons.task_alt,
                color: statusColor,
                size: 18,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(e['title'] as String? ?? '',
                    style: const TextStyle(
                        color: kTextDark,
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
            '${(e['place'] as String? ?? '').isEmpty ? 'Anywhere' : e['place']} · asked by $who · ${e['leftLabel']}',
            style: const TextStyle(color: kTextMuted, fontSize: 11),
          ),
          if (reward > 0) ...[
            const SizedBox(height: 4),
            Text('\$${reward.toStringAsFixed(2)} thank-you offered',
                style: const TextStyle(
                    color: kSavings,
                    fontSize: 11.5,
                    fontWeight: FontWeight.w600)),
          ],
          if ((e['note'] as String? ?? '').isNotEmpty) ...[
            const SizedBox(height: 5),
            Text(e['note'] as String,
                style: const TextStyle(
                    color: kTextDark, fontSize: 12.5, height: 1.3)),
          ],
          if (e['acceptedByName'] != null) ...[
            const SizedBox(height: 5),
            Text(
              status == 'done'
                  ? 'Done by ${runner ? 'you' : (e['acceptedByName'] as String? ?? 'a friend')}'
                  : '$runnerName ${runner ? 'are' : 'is'} on it',
              style: const TextStyle(
                  color: kTextDark,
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
              if (status == 'open' && !mine)
                _chip("I'll do it", Icons.pan_tool_alt, kSavings,
                    () => _accept(e)),
              if (status == 'open' && mine)
                const Padding(
                  padding: EdgeInsets.symmetric(vertical: 6),
                  child: Text('Waiting for a friend to take it',
                      style: TextStyle(color: kTextMuted, fontSize: 11)),
                ),
              if (status == 'accepted' && (mine || runner))
                _chip('Mark done', Icons.check_circle, kSavings,
                    () => _complete(e)),
              if (status == 'accepted' && runner)
                _chip('Release', Icons.undo, kWarning, () => _reopen(e)),
              if (mine)
                _chip('Remove', Icons.delete_outline, kWarning,
                    () => _remove(e)),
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
