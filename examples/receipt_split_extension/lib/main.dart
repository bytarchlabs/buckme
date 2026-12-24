// Split receipts, rebuilt as an extension.
//
// This UI was formerly the app's built-in Split receipts screen and now
// lives only here, in interpreted Dart, wired to the real split service
// through the host's `receipts` surface: splits via `hostReceiptSplits`,
// creating one with `hostCreateReceiptSplit`, marking shares with
// `hostMarkReceiptSplitPaid`, and deleting or hiding with
// `hostRemoveReceiptSplit` / `hostDismissReceiptSplit`.
//
// AppTheme is not bridged, so the app colors are inlined as constants.

import 'package:flutter/material.dart';

import 'ext_api.dart';

void main() {}

Widget build(BuildContext context) => const SplitScreen();

// The app's theme colors (lib/theme/app_theme.dart), inlined. AppTheme is
// not available to extensions.
const Color kPrimary = Color(0xFF9333EA);
const Color kAccent = Color(0xFF00D9C0);
const Color kBg = Color(0xFF000000);
const Color kCard = Color(0xFF1A1025);
const Color kTextDark = Color(0xFFF2F2F7);
const Color kTextMuted = Color(0xFF98989D);
const Color kSavings = Color(0xFF34C759);
const Color kLocked = Color(0xFF3A3A3C);
const Color kWarning = Color(0xFFFF9500);

String _money(num v) => '\$${v.toStringAsFixed(2)}';

class SplitScreen extends StatefulWidget {
  const SplitScreen({super.key});

  @override
  State<SplitScreen> createState() => _SplitScreenState();
}

class _SplitScreenState extends State<SplitScreen> {
  List<Map<String, dynamic>> _splits = [];

  @override
  void initState() {
    super.initState();
    _reload();
  }

  void _reload() {
    try {
      final splits = hostReceiptSplits();
      if (!mounted) return;
      setState(() => _splits = splits);
    } catch (_) {}
  }

  void _toast(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _newSplit() async {
    final merchantCtrl = TextEditingController();
    final amountCtrl = TextEditingController();
    final noteCtrl = TextEditingController();
    final friends = hostSplitFriends();
    final selected = <String>{};
    var includeMe = true;
    var error = '';

    int participantCount() => selected.length + (includeMe ? 1 : 0);

    double? perPerson() {
      final total =
          double.tryParse(amountCtrl.text.trim().replaceAll(',', '.'));
      if (total == null || total <= 0 || !total.isFinite) return null;
      final n = participantCount();
      if (n <= 0) return null;
      return ((total * 100).round() ~/ n) / 100;
    }

    final result = await showDialog<
        ({
          String merchant,
          double total,
          String note,
          bool includeMe,
          List<String> peerIds
        })>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setLocal) {
          final each = perPerson();
          return AlertDialog(
            backgroundColor: kCard,
            title: const Text('New receipt split',
                style:
                    TextStyle(fontSize: 17, fontWeight: FontWeight.bold)),
            content: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    'Shares go straight to your friends over the peer data '
                    'channel, with no server in the middle.',
                    style: TextStyle(color: kTextMuted, fontSize: 12),
                  ),
                  const SizedBox(height: 10),
                  TextField(
                    controller: merchantCtrl,
                    textCapitalization: TextCapitalization.words,
                    decoration: const InputDecoration(
                        labelText: 'What was it for?',
                        hintText: 'e.g. Groceries, Dinner'),
                  ),
                  TextField(
                    controller: amountCtrl,
                    keyboardType: const TextInputType.numberWithOptions(
                        decimal: true),
                    onChanged: (_) => setLocal(() {}),
                    decoration: const InputDecoration(
                        labelText: 'Total', prefixText: '\$ '),
                  ),
                  TextField(
                    controller: noteCtrl,
                    textCapitalization: TextCapitalization.sentences,
                    decoration: const InputDecoration(
                        labelText: 'Note (optional)',
                        hintText: 'e.g. Saturday dinner'),
                  ),
                  const SizedBox(height: 10),
                  SwitchListTile(
                    dense: true,
                    contentPadding: EdgeInsets.zero,
                    activeColor: kAccent,
                    title: const Text('Include my share',
                        style: TextStyle(
                            color: kTextDark,
                            fontSize: 13,
                            fontWeight: FontWeight.w600)),
                    subtitle: const Text('Split between friends and you',
                        style:
                            TextStyle(color: kTextMuted, fontSize: 10)),
                    value: includeMe,
                    onChanged: (v) => setLocal(() => includeMe = v),
                  ),
                  const SizedBox(height: 4),
                  Text('Who is splitting? (${selected.length})',
                      style: const TextStyle(
                          color: kTextMuted, fontSize: 11)),
                  const SizedBox(height: 4),
                  if (friends.isEmpty)
                    const Padding(
                      padding: EdgeInsets.symmetric(vertical: 6),
                      child: Text(
                        'Add friends on the Friends screen first, then come '
                        'back to split a receipt with them.',
                        style: TextStyle(color: kTextMuted, fontSize: 12),
                      ),
                    )
                  else
                    Wrap(
                      spacing: 6,
                      runSpacing: 4,
                      children: [
                        for (final f in friends)
                          FilterChip(
                            label: Text(f['label'] as String? ?? 'Friend',
                                style: TextStyle(
                                  fontSize: 11,
                                  color: selected.contains(f['peerId'])
                                      ? Colors.white
                                      : kTextDark,
                                )),
                            selected: selected.contains(f['peerId']),
                            selectedColor: kAccent,
                            backgroundColor: kBg,
                            checkmarkColor: Colors.white,
                            side: BorderSide.none,
                            visualDensity: VisualDensity.compact,
                            onSelected: (on) => setLocal(() {
                              final id = f['peerId'] as String? ?? '';
                              if (on) {
                                selected.add(id);
                              } else {
                                selected.remove(id);
                              }
                              error = '';
                            }),
                          ),
                      ],
                    ),
                  const SizedBox(height: 10),
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                        color: kBg,
                        borderRadius: BorderRadius.circular(10)),
                    child: Text(
                      each == null
                          ? 'Enter the total to see each share.'
                          : '${participantCount()} people · ${_money(each)} each',
                      style: const TextStyle(
                          color: kTextDark,
                          fontSize: 12,
                          fontWeight: FontWeight.w600),
                    ),
                  ),
                  if (error.isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.only(top: 8),
                      child: Text(error,
                          style: const TextStyle(
                              color: kWarning, fontSize: 12)),
                    ),
                ],
              ),
            ),
            actions: [
              TextButton(
                  onPressed: () => Navigator.pop(ctx),
                  child: const Text('Cancel')),
              FilledButton(
                onPressed: () {
                  final merchant = merchantCtrl.text.trim();
                  final total = double.tryParse(
                      amountCtrl.text.trim().replaceAll(',', '.'));
                  if (merchant.isEmpty) {
                    setLocal(() => error = 'Say what the receipt was for');
                    return;
                  }
                  if (total == null || total <= 0 || !total.isFinite) {
                    setLocal(() => error = 'Enter a valid total');
                    return;
                  }
                  if (selected.isEmpty) {
                    setLocal(() => error = 'Pick at least one friend');
                    return;
                  }
                  final n = participantCount();
                  if (n <= 0 || (total * 100).round() ~/ n <= 0) {
                    setLocal(() => error = 'The total is too small to split');
                    return;
                  }
                  Navigator.pop(ctx, (
                    merchant: merchant,
                    total: total,
                    note: noteCtrl.text.trim(),
                    includeMe: includeMe,
                    peerIds: selected.toList(),
                  ));
                },
                child: const Text('Send split'),
              ),
            ],
          );
        },
      ),
    );
    merchantCtrl.dispose();
    amountCtrl.dispose();
    noteCtrl.dispose();
    if (result == null) return;
    Map<String, dynamic>? split;
    try {
      split = await hostCreateReceiptSplit(
        merchant: result.merchant,
        total: result.total,
        note: result.note,
        includeMe: result.includeMe,
        friendPeerIds: result.peerIds,
      );
    } catch (_) {}
    if (!mounted) return;
    if (split == null) {
      _toast('Could not create that split');
      return;
    }
    _reload();
    _toast(
        'Split sent over the data channel · ${_money((split['total'] as num?) ?? 0)}');
  }

  Future<void> _togglePaid(Map<String, dynamic> s, String peerId,
      bool paid) async {
    var ok = false;
    try {
      ok = await hostMarkReceiptSplitPaid(s['id'] as String, peerId, paid);
    } catch (_) {}
    if (!mounted) return;
    _reload();
    if (!ok) _toast('That split is no longer active');
  }

  Future<void> _removeSplit(Map<String, dynamic> s) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: kCard,
        title: const Text('Delete split?',
            style: TextStyle(fontSize: 17, fontWeight: FontWeight.bold)),
        content: Text(
          'Remove the ${_money((s['total'] as num?) ?? 0)} split at ${s['title']} from everyone\'s phone?',
          style: const TextStyle(color: kTextMuted, fontSize: 13),
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Cancel')),
          FilledButton(
            style: FilledButton.styleFrom(
                backgroundColor: kWarning, foregroundColor: Colors.white),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    if (ok != true) return;
    try {
      await hostRemoveReceiptSplit(s['id'] as String);
    } catch (_) {}
    _reload();
    _toast('Split removed');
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
                IconButton(
                  onPressed: () => Navigator.pop(context),
                  icon: const Icon(Icons.arrow_back_ios_new,
                      color: kTextDark, size: 20),
                ),
                const Expanded(
                  child: Text('Split receipts',
                      style: TextStyle(
                          fontSize: 20,
                          fontWeight: FontWeight.bold,
                          color: kTextDark)),
                ),
                FilledButton.icon(
                  onPressed: _newSplit,
                  style: FilledButton.styleFrom(
                    backgroundColor: kPrimary,
                    foregroundColor: Colors.white,
                    padding: const EdgeInsets.symmetric(horizontal: 12),
                    minimumSize: const Size(0, 36),
                  ),
                  icon: const Icon(Icons.call_split, size: 15),
                  label: const Text('New split',
                      style: TextStyle(fontSize: 12)),
                ),
              ],
            ),
            const SizedBox(height: 4),
            const Text(
              'Split a bill with friends and track who has paid you back. '
              'Shares travel directly over the peer data channel and expire '
              'after 48 hours.',
              style: TextStyle(color: kTextMuted, fontSize: 11),
            ),
            const SizedBox(height: 14),
            if (_splits.isEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 24),
                child: Column(
                  children: [
                    const Icon(Icons.receipt_long_outlined,
                        color: kTextMuted, size: 36),
                    const SizedBox(height: 8),
                    const Text(
                      'No receipt splits yet. Split one from the Receipt Box '
                      'or start one here.',
                      textAlign: TextAlign.center,
                      style:
                          TextStyle(color: kTextMuted, fontSize: 12),
                    ),
                    const SizedBox(height: 12),
                    OutlinedButton.icon(
                      onPressed: _newSplit,
                      icon: const Icon(Icons.call_split, size: 15),
                      label: const Text('New split'),
                    ),
                  ],
                ),
              )
            else
              ..._splits.map((s) => _splitCard(s)),
          ],
        ),
      ),
    );
  }

  Widget _splitCard(Map<String, dynamic> s) {
    final mine = s['mine'] == true;
    final allPaid = s['allPaid'] == true;
    final shares = [
      for (final x in (s['shares'] as List? ?? []))
        Map<String, dynamic>.from(x as Map)
    ];
    final myShare = s['myShare'] == null
        ? null
        : Map<String, dynamic>.from(s['myShare'] as Map);
    final friendCount = s['friendCount'] as int? ?? 0;
    final paidCount = s['paidCount'] as int? ?? 0;
    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: kCard,
        borderRadius: BorderRadius.circular(14),
        border: allPaid
            ? Border.all(color: kSavings.withValues(alpha: 0.5))
            : null,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                width: 36,
                height: 36,
                decoration: BoxDecoration(
                  color: (mine ? kAccent : kSavings).withValues(alpha: 0.14),
                  shape: BoxShape.circle,
                ),
                child: Icon(
                    mine ? Icons.call_split : Icons.request_quote_outlined,
                    color: mine ? kAccent : kSavings,
                    size: 19),
              ),
              const SizedBox(width: 9),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(s['title'] as String? ?? '',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                            color: kTextDark,
                            fontWeight: FontWeight.bold,
                            fontSize: 14)),
                    Text(
                      mine
                          ? 'You paid · $friendCount friends · ${s['leftLabel']}'
                          : '${s['createdByName']} paid · $friendCount friends · ${s['leftLabel']}',
                      style: const TextStyle(
                          color: kTextMuted, fontSize: 10.5),
                    ),
                  ],
                ),
              ),
              Text(_money((s['total'] as num?) ?? 0),
                  style: const TextStyle(
                      color: kTextDark,
                      fontWeight: FontWeight.bold,
                      fontSize: 16)),
            ],
          ),
          if ((s['note'] as String? ?? '').isNotEmpty) ...[
            const SizedBox(height: 6),
            Text(s['note'] as String,
                style:
                    const TextStyle(color: kTextMuted, fontSize: 11.5)),
          ],
          const SizedBox(height: 10),
          ClipRRect(
            borderRadius: BorderRadius.circular(4),
            child: LinearProgressIndicator(
              value: friendCount == 0
                  ? 0.0
                  : (paidCount / friendCount).clamp(0.0, 1.0),
              minHeight: 6,
              backgroundColor: kBg,
              color: allPaid ? kSavings : kAccent,
            ),
          ),
          const SizedBox(height: 5),
          Text(
            mine
                ? '$paidCount/$friendCount friends paid · ${_money((s['paidTotal'] as num?) ?? 0)} of ${_money((s['friendsTotal'] as num?) ?? 0)} back'
                    '${((s['outstandingTotal'] as num?) ?? 0) > 0 ? ' · ${_money((s['outstandingTotal'] as num?) ?? 0)} still owed' : ''}'
                : '$paidCount/$friendCount friends paid in',
            style: const TextStyle(color: kTextMuted, fontSize: 11),
          ),
          if (mine) ...[
            const SizedBox(height: 8),
            for (final share in shares.where((x) => x['isCreator'] != true))
              CheckboxListTile(
                dense: true,
                contentPadding: EdgeInsets.zero,
                controlAffinity: ListTileControlAffinity.leading,
                activeColor: kSavings,
                value: share['paid'] == true,
                onChanged: (v) => _togglePaid(
                    s, share['peerId'] as String, v == true),
                title: Text(share['name'] as String? ?? '',
                    style: const TextStyle(
                        color: kTextDark, fontSize: 12.5)),
                subtitle: Text(
                  share['paid'] == true
                      ? 'Paid ${_money((share['amount'] as num?) ?? 0)}'
                      : 'Owes ${_money((share['amount'] as num?) ?? 0)}',
                  style: TextStyle(
                      color:
                          share['paid'] == true ? kSavings : kTextMuted,
                      fontSize: 10),
                ),
              ),
            const SizedBox(height: 4),
            Align(
              alignment: Alignment.centerRight,
              child: TextButton.icon(
                style:
                    TextButton.styleFrom(foregroundColor: kWarning),
                onPressed: () => _removeSplit(s),
                icon: const Icon(Icons.delete_outline, size: 15),
                label:
                    const Text('Delete split', style: TextStyle(fontSize: 11)),
              ),
            ),
          ] else if (myShare != null) ...[
            const SizedBox(height: 10),
            Container(
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                  color: kBg, borderRadius: BorderRadius.circular(10)),
              child: Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                            'Your share: ${_money((myShare['amount'] as num?) ?? 0)}',
                            style: const TextStyle(
                                color: kTextDark,
                                fontWeight: FontWeight.w600,
                                fontSize: 13)),
                        Text(
                          myShare['paid'] == true
                              ? 'Marked paid — ${s['createdByName']} has been told'
                              : 'Still to pay ${s['createdByName']}',
                          style: TextStyle(
                              color: myShare['paid'] == true
                                  ? kSavings
                                  : kTextMuted,
                              fontSize: 10.5),
                        ),
                      ],
                    ),
                  ),
                  FilledButton(
                    style: FilledButton.styleFrom(
                      backgroundColor: myShare['paid'] == true
                          ? kLocked
                          : kSavings,
                      foregroundColor: Colors.white,
                      padding:
                          const EdgeInsets.symmetric(horizontal: 12),
                      minimumSize: const Size(0, 34),
                    ),
                    onPressed: () => _togglePaid(
                        s, myShare['peerId'] as String, myShare['paid'] != true),
                    child: Text(
                        myShare['paid'] == true ? 'Undo' : 'I paid',
                        style: const TextStyle(fontSize: 11.5)),
                  ),
                ],
              ),
            ),
            Align(
              alignment: Alignment.centerRight,
              child: TextButton.icon(
                style: TextButton.styleFrom(foregroundColor: kTextMuted),
                onPressed: () async {
                  try {
                    await hostDismissReceiptSplit(s['id'] as String);
                  } catch (_) {}
                  _reload();
                  _toast('Split hidden');
                },
                icon: const Icon(Icons.visibility_off_outlined, size: 15),
                label: const Text('Hide', style: TextStyle(fontSize: 11)),
              ),
            ),
          ],
          if (allPaid) ...[
            const SizedBox(height: 6),
            Container(
              width: double.infinity,
              padding:
                  const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
              decoration: BoxDecoration(
                color: kSavings.withValues(alpha: 0.12),
                borderRadius: BorderRadius.circular(9),
              ),
              child: const Row(
                children: [
                  Icon(Icons.check_circle, color: kSavings, size: 15),
                  SizedBox(width: 6),
                  Expanded(
                    child: Text('Settled — everyone paid their share',
                        style: TextStyle(
                            color: kSavings,
                            fontSize: 11,
                            fontWeight: FontWeight.w600)),
                  ),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }
}
