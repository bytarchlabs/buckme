// Help requests, rebuilt as an extension.
//
// This UI was formerly the app's built-in Help screen and now lives only
// here, in interpreted Dart, wired to the real peer help system through the
// host's `help` surface: requests via `hostHelpRequests`, posting with
// `hostPostHelpRequest`, and offering, completing, reopening and removing
// with the matching host calls. Requests still travel directly to friends
// and through the gossip relay, and expire after 48 hours.
//
// AppTheme is not bridged, so the app colors are inlined as constants.

import 'package:flutter/material.dart';

import 'ext_api.dart';

void main() {}

Widget build(BuildContext context) => const HelpScreen();

// The app's theme colors (lib/theme/app_theme.dart), inlined. AppTheme is
// not available to extensions.
const Color kPrimary = Color(0xFF9333EA);
const Color kBg = Color(0xFF000000);
const Color kCard = Color(0xFF1A1025);
const Color kTextDark = Color(0xFFF2F2F7);
const Color kTextMuted = Color(0xFF98989D);
const Color kSavings = Color(0xFF34C759);
const Color kWarning = Color(0xFFFF9500);

const List<Map<String, String>> kKinds = [
  {'key': 'ride', 'label': 'Ride'},
  {'key': 'borrow', 'label': 'Borrow'},
  {'key': 'assist', 'label': 'A hand'},
  {'key': 'recommend', 'label': 'Recommend'},
];

IconData _kindIcon(String kind) => switch (kind) {
      'ride' => Icons.directions_car_outlined,
      'borrow' => Icons.shopping_bag_outlined,
      'assist' => Icons.front_hand_outlined,
      'recommend' => Icons.lightbulb_outline,
      _ => Icons.volunteer_activism_outlined,
    };

class HelpScreen extends StatefulWidget {
  const HelpScreen({super.key});

  @override
  State<HelpScreen> createState() => _HelpScreenState();
}

class _HelpScreenState extends State<HelpScreen> {
  List<Map<String, dynamic>> _requests = [];

  @override
  void initState() {
    super.initState();
    _reload();
  }

  void _reload() {
    try {
      final requests = hostHelpRequests();
      if (!mounted) return;
      setState(() => _requests = requests);
    } catch (_) {}
  }

  void _toast(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _post() async {
    var kind = 'assist';
    final title = TextEditingController();
    final detail = TextEditingController();
    String? error;
    final result = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setLocal) => AlertDialog(
          backgroundColor: kCard,
          title: const Text('Ask for help',
              style: TextStyle(fontSize: 17, fontWeight: FontWeight.bold)),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'Your friends see this and can offer to help. Requests '
                  'expire after 48 hours.',
                  style: TextStyle(color: kTextMuted, fontSize: 12),
                ),
                const SizedBox(height: 10),
                Wrap(
                  spacing: 6,
                  children: [
                    for (final k in kKinds)
                      ChoiceChip(
                        label: Text(k['label']!),
                        selected: kind == k['key'],
                        selectedColor: kPrimary,
                        backgroundColor: kBg,
                        labelStyle: TextStyle(
                          color: kind == k['key']
                              ? Colors.white
                              : kTextMuted,
                          fontSize: 12,
                        ),
                        onSelected: (_) =>
                            setLocal(() => kind = k['key']!),
                      ),
                  ],
                ),
                TextField(
                  controller: title,
                  autofocus: true,
                  maxLength: 80,
                  textCapitalization: TextCapitalization.sentences,
                  decoration: const InputDecoration(
                    labelText: 'What do you need?',
                    hintText: 'e.g. Ride to the airport',
                    counterText: '',
                  ),
                ),
                TextField(
                  controller: detail,
                  maxLength: 300,
                  textCapitalization: TextCapitalization.sentences,
                  decoration: const InputDecoration(
                    labelText: 'Details (optional)',
                    hintText: 'e.g. Friday 6am, two bags',
                    counterText: '',
                  ),
                ),
                if (error != null)
                  Padding(
                    padding: const EdgeInsets.only(top: 4),
                    child: Text(error!,
                        style: const TextStyle(
                            color: kWarning, fontSize: 12)),
                  ),
              ],
            ),
          ),
          actions: [
            TextButton(
                onPressed: () => Navigator.pop(ctx, false),
                child: const Text('Cancel')),
            FilledButton(
              onPressed: () {
                if (title.text.trim().isEmpty) {
                  setLocal(() => error = 'Say what you need');
                  return;
                }
                Navigator.pop(ctx, true);
              },
              style: FilledButton.styleFrom(backgroundColor: kPrimary),
              child: const Text('Ask friends'),
            ),
          ],
        ),
      ),
    );
    final t = title.text.trim();
    final d = detail.text.trim();
    title.dispose();
    detail.dispose();
    if (result != true || t.isEmpty) return;
    try {
      await hostPostHelpRequest(title: t, kind: kind, detail: d);
    } catch (_) {}
    _reload();
    _toast('Asked your friends');
  }

  Future<void> _offer(Map<String, dynamic> r) async {
    var ok = false;
    try {
      ok = await hostOfferHelp(r['id'] as String);
    } catch (_) {}
    _reload();
    _toast(ok ? 'You offered to help' : 'Someone already offered');
  }

  Future<void> _markDone(Map<String, dynamic> r) async {
    try {
      await hostCompleteHelp(r['id'] as String);
    } catch (_) {}
    _reload();
    _toast('Marked done');
  }

  Future<void> _reopen(Map<String, dynamic> r) async {
    try {
      await hostReopenHelp(r['id'] as String);
    } catch (_) {}
    _reload();
    _toast('Back up for grabs');
  }

  Future<void> _remove(Map<String, dynamic> r) async {
    try {
      await hostRemoveHelp(r['id'] as String);
    } catch (_) {}
    _reload();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: kBg,
      appBar: AppBar(
        backgroundColor: kBg,
        elevation: 0,
        scrolledUnderElevation: 0,
        foregroundColor: kTextDark,
        title: const Text('Help',
            style: TextStyle(
                color: kTextDark,
                fontSize: 18,
                fontWeight: FontWeight.w800)),
      ),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: _post,
        backgroundColor: kPrimary,
        foregroundColor: Colors.white,
        icon: const Icon(Icons.volunteer_activism_outlined, size: 20),
        label: const Text('Ask for help'),
      ),
      body: SafeArea(
        top: false,
        child: _requests.isEmpty
            ? _empty()
            : ListView.separated(
                padding: const EdgeInsets.fromLTRB(12, 8, 12, 88),
                itemCount: _requests.length,
                separatorBuilder: (_, __) => const SizedBox(height: 8),
                itemBuilder: (context, i) => _helpCard(_requests[i]),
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
            const Icon(Icons.volunteer_activism_outlined,
                color: kTextMuted, size: 48),
            const SizedBox(height: 12),
            const Text('No requests right now',
                style: TextStyle(
                    color: kTextDark,
                    fontSize: 16,
                    fontWeight: FontWeight.w700)),
            const SizedBox(height: 6),
            const Text(
              'Need a ride, a tool, or a hand with something? Ask here. '
              'Friends can offer to help and you mark it done when they do.',
              textAlign: TextAlign.center,
              style: TextStyle(color: kTextMuted, fontSize: 12),
            ),
          ],
        ),
      ),
    );
  }

  Widget _helpCard(Map<String, dynamic> r) {
    final done = r['status'] == 'done';
    final offered = r['status'] == 'offered';
    final mine = r['mine'] == true;
    final offeredByMe = r['offeredByMe'] == true;
    final createdByName = (r['createdByName'] as String? ?? '').trim();
    final kindLabel = r['kindLabel'] as String? ?? '';
    return Card(
      color: kCard.withValues(alpha: done ? 0.5 : 0.9),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(14, 12, 8, 12),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Container(
              width: 42,
              height: 42,
              decoration: BoxDecoration(
                color: (done ? kTextMuted : kPrimary).withValues(alpha: 0.15),
                borderRadius: BorderRadius.circular(10),
              ),
              child: Icon(_kindIcon(r['kind'] as String? ?? ''),
                  size: 20, color: done ? kTextMuted : kPrimary),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          r['title'] as String? ?? '',
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                              color: kTextDark,
                              fontSize: 14,
                              fontWeight: FontWeight.w700,
                              decoration: done
                                  ? TextDecoration.lineThrough
                                  : TextDecoration.none),
                        ),
                      ),
                      if (done)
                        const Padding(
                          padding: EdgeInsets.only(left: 6),
                          child: Icon(Icons.check_circle_outline_rounded,
                              color: kSavings, size: 16),
                        ),
                    ],
                  ),
                  if ((r['detail'] as String? ?? '').isNotEmpty) ...[
                    const SizedBox(height: 3),
                    Text(
                      r['detail'] as String,
                      style: const TextStyle(
                          color: kTextMuted, fontSize: 12.5, height: 1.3),
                    ),
                  ],
                  const SizedBox(height: 5),
                  Text(
                    [
                      '$kindLabel · ${mine ? 'you' : createdByName.isEmpty ? 'a friend' : createdByName}',
                      if (offered)
                        mine
                            ? '${r['offeredByName'] ?? 'A friend'} offered to help'
                            : offeredByMe
                                ? 'You offered to help'
                                : 'Help offered',
                    ].join(' · '),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                        color: kTextMuted, fontSize: 10.5),
                  ),
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      if (r['status'] == 'open' && !mine)
                        FilledButton.tonal(
                          onPressed: () => _offer(r),
                          style: FilledButton.styleFrom(
                            backgroundColor: kPrimary.withValues(alpha: 0.15),
                            foregroundColor: kPrimary,
                            padding: const EdgeInsets.symmetric(
                                horizontal: 12, vertical: 4),
                            textStyle: const TextStyle(
                                fontSize: 12, fontWeight: FontWeight.w700),
                          ),
                          child: const Text('I can help'),
                        ),
                      if ((mine || offeredByMe) && !done)
                        FilledButton.tonal(
                          onPressed: () => _markDone(r),
                          style: FilledButton.styleFrom(
                            backgroundColor:
                                kSavings.withValues(alpha: 0.15),
                            foregroundColor: kSavings,
                            padding: const EdgeInsets.symmetric(
                                horizontal: 12, vertical: 4),
                            textStyle: const TextStyle(
                                fontSize: 12, fontWeight: FontWeight.w700),
                          ),
                          child: const Text('Done'),
                        ),
                      if (offered && mine)
                        TextButton(
                          onPressed: () => _reopen(r),
                          style: TextButton.styleFrom(
                              padding:
                                  const EdgeInsets.symmetric(horizontal: 8)),
                          child: const Text('Still need it',
                              style: TextStyle(fontSize: 12)),
                        ),
                      const Spacer(),
                      PopupMenuButton<String>(
                        padding: EdgeInsets.zero,
                        iconSize: 18,
                        color: kCard,
                        onSelected: (_) => _remove(r),
                        itemBuilder: (_) => [
                          PopupMenuItem(
                              value: 'remove',
                              child: Text(
                                  mine ? 'Delete request' : 'Hide request')),
                        ],
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
