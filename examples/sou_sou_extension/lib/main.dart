// Sou-sou tracker, rebuilt as an extension.
//
// This UI was formerly the app's built-in Sou-sou screen and now lives
// only here, in interpreted Dart, wired to the real sou-sou store through
// the host's `transactions` surface: clubs are read with `hostSouSous`,
// created with `hostCreateSouSou`, paid in with `hostSetSouSouMemberPaid`,
// paid out with `hostRecordSouSouPayout`, closed with `hostSetSouSouArchived`
// and deleted with `hostDeleteSouSou`. The store is the same one the old
// screen used, so nothing is lost.
//
// AppTheme is not bridged, so the app colors are inlined as constants.

import 'package:flutter/material.dart';

import 'ext_api.dart';

void main() {}

Widget build(BuildContext context) => const SouSouScreen();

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

String _money(num v) => '\$${v.toStringAsFixed(2)}';

String _dateShort(int ts) {
  const months = [
    'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun',
    'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec',
  ];
  final d = DateTime.fromMillisecondsSinceEpoch(ts);
  return '${months[d.month - 1]} ${d.day}';
}

class SouSouScreen extends StatefulWidget {
  const SouSouScreen({super.key});

  @override
  State<SouSouScreen> createState() => _SouSouScreenState();
}

class _SouSouScreenState extends State<SouSouScreen> {
  List<Map<String, dynamic>> _clubs = [];

  @override
  void initState() {
    super.initState();
    _reload();
  }

  void _reload() {
    try {
      setState(() => _clubs = hostSouSous());
    } catch (_) {}
  }

  void _toast(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _newSouSou() async {
    final name = TextEditingController();
    final amount = TextEditingController();
    final memberInput = TextEditingController();
    var periodIndex = 0;
    final members = <String>['You'];
    var error = '';
    var friends = <String>[];
    try {
      for (final f in hostFriends()) {
        final n = (f['username'] as String? ?? '').isNotEmpty
            ? f['username'] as String
            : (f['name'] as String? ?? '').trim();
        if (n.isNotEmpty && !friends.contains(n)) friends.add(n);
      }
    } catch (_) {
      friends = [];
    }
    const periodLabels = ['Weekly', 'Every 2 weeks', 'Monthly'];
    const periodNames = ['weekly', 'biweekly', 'monthly'];
    final result = await showDialog<List<Object?>>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setLocal) {
          void addMember(String raw) {
            final n = raw.trim();
            if (n.isEmpty) return;
            if (members.any((m) => m.toLowerCase() == n.toLowerCase())) {
              setLocal(() => error = '$n is already on the list');
              return;
            }
            if (members.length >= 30) {
              setLocal(() => error = '30 members is the max');
              return;
            }
            setLocal(() {
              members.add(n);
              memberInput.clear();
              error = '';
            });
          }

          final suggestions = friends
              .where((n) =>
                  !members.any((m) => m.toLowerCase() == n.toLowerCase()))
              .toList();
          return AlertDialog(
            backgroundColor: kCard,
            title: const Text('New sou-sou',
                style: TextStyle(fontSize: 17, fontWeight: FontWeight.bold)),
            content: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    "Everyone puts in the same amount each round and one "
                    'member takes the whole pot. The turn rotates down the '
                    'list.',
                    style: TextStyle(color: kTextMuted, fontSize: 12),
                  ),
                  const SizedBox(height: 10),
                  TextField(
                    controller: name,
                    autofocus: true,
                    textCapitalization: TextCapitalization.words,
                    decoration: const InputDecoration(
                      labelText: 'Name',
                      hintText: 'e.g. Work sou-sou',
                    ),
                  ),
                  TextField(
                    controller: amount,
                    keyboardType: const TextInputType.numberWithOptions(
                        decimal: true),
                    decoration: const InputDecoration(
                      labelText: 'Each member pays',
                      prefixText: '\$ ',
                    ),
                  ),
                  const SizedBox(height: 8),
                  const Text('How often',
                      style: TextStyle(color: kTextMuted, fontSize: 11)),
                  const SizedBox(height: 4),
                  Wrap(
                    spacing: 6,
                    runSpacing: 4,
                    children: [
                      for (var i = 0; i < periodLabels.length; i++)
                        ChoiceChip(
                          label: Text(periodLabels[i],
                              style: TextStyle(
                                  fontSize: 11,
                                  color: periodIndex == i
                                      ? Colors.white
                                      : kTextDark)),
                          selected: periodIndex == i,
                          selectedColor: kAccent,
                          backgroundColor: kBg,
                          side: BorderSide.none,
                          visualDensity: VisualDensity.compact,
                          onSelected: (_) => setLocal(() => periodIndex = i),
                        ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  Text('Members (${members.length})',
                      style: const TextStyle(
                          color: kTextMuted, fontSize: 11)),
                  const SizedBox(height: 4),
                  Wrap(
                    spacing: 5,
                    runSpacing: 4,
                    children: [
                      for (final m in members)
                        InputChip(
                          label: Text(m,
                              style: const TextStyle(
                                  fontSize: 11, color: kTextDark)),
                          backgroundColor: kBg,
                          side: BorderSide.none,
                          visualDensity: VisualDensity.compact,
                          deleteIcon: const Icon(Icons.close,
                              size: 14, color: kTextMuted),
                          onDeleted: members.length > 2
                              ? () => setLocal(() => members.remove(m))
                              : null,
                        ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  Row(
                    children: [
                      Expanded(
                        child: TextField(
                          controller: memberInput,
                          textCapitalization: TextCapitalization.words,
                          onSubmitted: addMember,
                          decoration: const InputDecoration(
                            labelText: 'Add a member',
                            hintText: 'Name',
                            isDense: true,
                          ),
                        ),
                      ),
                      IconButton(
                        tooltip: 'Add member',
                        onPressed: () => addMember(memberInput.text),
                        icon: const Icon(Icons.add_circle,
                            color: kAccent),
                      ),
                    ],
                  ),
                  if (suggestions.isNotEmpty) ...[
                    const SizedBox(height: 4),
                    const Text('Friends',
                        style: TextStyle(
                            color: kTextMuted, fontSize: 10)),
                    const SizedBox(height: 2),
                    Wrap(
                      spacing: 5,
                      runSpacing: 4,
                      children: [
                        for (final n in suggestions)
                          ActionChip(
                            avatar: const Icon(Icons.person_add,
                                color: kPrimary, size: 13),
                            label: Text(n,
                                style: const TextStyle(fontSize: 10)),
                            backgroundColor:
                                kPrimary.withValues(alpha: 0.10),
                            side: BorderSide.none,
                            visualDensity: VisualDensity.compact,
                            onPressed: () => addMember(n),
                          ),
                      ],
                    ),
                  ],
                  if (error.isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.only(top: 8),
                      child: Text(error,
                          style:
                              const TextStyle(color: kWarning, fontSize: 12)),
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
                  final n = name.text.trim();
                  final a = double.tryParse(
                      amount.text.trim().replaceAll(',', '.'));
                  if (n.isEmpty) {
                    setLocal(() => error = 'Name your sou-sou');
                    return;
                  }
                  if (a == null || a <= 0) {
                    setLocal(() => error = 'Enter what each member pays');
                    return;
                  }
                  if (members.length < 2) {
                    setLocal(() => error = 'Add at least 2 members');
                    return;
                  }
                  Navigator.pop(ctx, <Object?>[
                    n,
                    a,
                    periodIndex,
                    List<String>.from(members),
                  ]);
                },
                child: const Text('Create'),
              ),
            ],
          );
        },
      ),
    );
    name.dispose();
    amount.dispose();
    memberInput.dispose();
    if (result == null || !mounted) return;
    try {
      await hostCreateSouSou(
        name: result[0] as String,
        amount: result[1] as double,
        period: periodNames[result[2] as int],
        members: (result[3] as List).cast<String>(),
      );
    } catch (e) {
      _toast(e.toString().replaceFirst('Exception: ', ''));
      return;
    }
    _reload();
    _toast('Sou-sou started');
  }

  Future<void> _apply(Future<Map<String, dynamic>> Function() action,
      String toast) async {
    try {
      await action();
    } catch (e) {
      _toast(e.toString().replaceFirst('Exception: ', ''));
      return;
    }
    _reload();
    _toast(toast);
  }

  Future<void> _recordPayout(
      BuildContext sheetCtx, Map<String, dynamic> s) async {
    final unpaidCount = (s['unpaidCount'] as num?)?.toInt() ?? 0;
    final confirmed = await showDialog<bool>(
      context: sheetCtx,
      builder: (ctx) => AlertDialog(
        backgroundColor: kCard,
        title: Text('Payout to ${s['nextRecipientName']}?',
            style:
                const TextStyle(fontSize: 17, fontWeight: FontWeight.bold)),
        content: Text(
          'Hand over the ${_money(s['pot'] as num)} pot for round '
          '${(s['payouts'] as List).length + 1}?'
          '${unpaidCount > 0 ? '\n\n$unpaidCount member${unpaidCount == 1 ? '' : 's'} haven\'t paid in yet (${_money(s['outstandingThisRound'] as num)} outstanding).' : '\n\nEveryone has paid in.'}',
          style: const TextStyle(
              color: kTextDark, fontSize: 13, height: 1.35),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Record payout'),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    await _apply(
        () => hostRecordSouSouPayout(s['id'] as String),
        'Payout recorded for ${s['nextRecipientName']}');
  }

  Future<void> _deleteSouSou(
      BuildContext sheetCtx, Map<String, dynamic> s) async {
    final ok = await showDialog<bool>(
      context: sheetCtx,
      builder: (ctx) => AlertDialog(
        backgroundColor: kCard,
        title: const Text('Delete sou-sou?',
            style: TextStyle(fontSize: 17, fontWeight: FontWeight.bold)),
        content: Text(
          'Remove "${s['name']}" and its payout history from this phone?',
          style: const TextStyle(color: kTextMuted, fontSize: 13),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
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
      await hostDeleteSouSou(s['id'] as String);
    } catch (e) {
      _toast(e.toString().replaceFirst('Exception: ', ''));
      return;
    }
    if (!sheetCtx.mounted) return;
    Navigator.pop(sheetCtx);
    _reload();
    _toast('Sou-sou deleted');
  }

  Future<void> _openSouSou(Map<String, dynamic> initial) async {
    var current = initial;
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: kCard,
      shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(18))),
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setSheet) {
          Future<void> apply(
              Future<Map<String, dynamic>> Function() action,
              String toast) async {
            try {
              current = await action();
            } catch (e) {
              _toast(e.toString().replaceFirst('Exception: ', ''));
              return;
            }
            if (!ctx.mounted) return;
            setSheet(() {});
            _toast(toast);
          }

          final s = current;
          final archived = s['archived'] == true;
          final allPaid = s['allPaid'] == true;
          final paidCount = (s['paidCount'] as num?)?.toInt() ?? 0;
          final memberCount = (s['members'] as List).length;
          final payouts = (s['payouts'] as List).reversed.toList();
          final maxH = MediaQuery.of(ctx).size.height * 0.82;
          return SafeArea(
            child: ConstrainedBox(
              constraints: BoxConstraints(maxHeight: maxH),
              child: SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(20, 16, 20, 24),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Container(
                          width: 38,
                          height: 38,
                          decoration: BoxDecoration(
                            color: (archived ? kTextMuted : kAccent)
                                .withValues(alpha: 0.16),
                            shape: BoxShape.circle,
                          ),
                          child: Icon(
                              archived ? Icons.archive : Icons.group,
                              color: archived
                                  ? kTextMuted
                                  : kAccent,
                              size: 20),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(s['name'] as String? ?? '',
                                  style: const TextStyle(
                                      color: kTextDark,
                                      fontWeight: FontWeight.bold,
                                      fontSize: 16)),
                              Text(
                                '${_money(s['amount'] as num)} each · '
                                '${s['scheduleLabel']}'
                                '${archived ? ' · Closed' : ''}',
                                style: const TextStyle(
                                    color: kTextMuted, fontSize: 11),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        _miniStat('Pot', _money(s['pot'] as num)),
                        const SizedBox(width: 8),
                        _miniStat('Members', '$memberCount'),
                        const SizedBox(width: 8),
                        _miniStat('Cycle',
                            '${s['cycle']} · round ${s['roundInCycle']}'),
                      ],
                    ),
                    const SizedBox(height: 10),
                    if (!archived && s['nextRecipientName'] != null) ...[
                      Container(
                        padding: const EdgeInsets.all(11),
                        decoration: BoxDecoration(
                          color: kAccent.withValues(alpha: 0.10),
                          borderRadius: BorderRadius.circular(12),
                        ),
                        child: Row(
                          children: [
                            const Icon(Icons.emoji_events,
                                color: kAccent, size: 20),
                            const SizedBox(width: 9),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                      'Next payout: ${s['nextRecipientName']}',
                                      style: const TextStyle(
                                          color: kTextDark,
                                          fontWeight: FontWeight.bold,
                                          fontSize: 13)),
                                  Text(
                                    '${_money(s['pot'] as num)} · ${s['dueDateLabel']} · '
                                    '${s['dueLabel']}',
                                    style: const TextStyle(
                                        color: kTextMuted,
                                        fontSize: 11),
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 12),
                    ],
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            'This round · $paidCount/$memberCount paid',
                            style: const TextStyle(
                                color: kTextDark,
                                fontWeight: FontWeight.bold,
                                fontSize: 13),
                          ),
                        ),
                        if (!archived && !allPaid)
                          TextButton(
                            onPressed: () => apply(
                              () => hostMarkSouSouAllPaid(s['id'] as String),
                              'Marked everyone paid in',
                            ),
                            child: const Text('All paid',
                                style: TextStyle(fontSize: 11)),
                          ),
                        if (!archived &&
                            ((s['paid'] as List?) ?? const []).isNotEmpty)
                          TextButton(
                            onPressed: () => apply(
                              () async {
                                var latest = s;
                                for (final id in [
                                  ...(s['paid'] as List).cast<String>()
                                ]) {
                                  latest = await hostSetSouSouMemberPaid(
                                      s['id'] as String, id, false);
                                }
                                return latest;
                              },
                              'Round payments cleared',
                            ),
                            child: const Text('Clear',
                                style: TextStyle(
                                    fontSize: 11, color: kTextMuted)),
                          ),
                      ],
                    ),
                    Text(
                      '${_money(s['collectedThisRound'] as num)} of ${_money(s['pot'] as num)} '
                      'collected'
                      '${((s['outstandingThisRound'] as num?) ?? 0) > 0 ? ' · ${_money(s['outstandingThisRound'] as num)} still in' : ''}',
                      style: const TextStyle(
                          color: kTextMuted, fontSize: 11),
                    ),
                    const SizedBox(height: 4),
                    for (final m in (s['members'] as List))
                      CheckboxListTile(
                        dense: true,
                        contentPadding: EdgeInsets.zero,
                        controlAffinity: ListTileControlAffinity.leading,
                        activeColor: kSavings,
                        value: ((s['paid'] as List?) ?? const [])
                            .contains((m as Map<String, dynamic>)['id']),
                        onChanged: archived
                            ? null
                            : (v) => apply(
                                  () => hostSetSouSouMemberPaid(
                                      s['id'] as String,
                                      m['id'] as String,
                                      v == true),
                                  v == true
                                      ? '${m['name']} marked paid'
                                      : '${m['name']} marked unpaid',
                                ),
                        title: Text(m['name'] as String? ?? '',
                            style: const TextStyle(
                                color: kTextDark, fontSize: 13)),
                        subtitle: Text(
                            '${_money(s['amount'] as num)} contribution',
                            style: const TextStyle(
                                color: kTextMuted, fontSize: 10)),
                      ),
                    const SizedBox(height: 10),
                    Wrap(
                      spacing: 8,
                      runSpacing: 6,
                      children: [
                        if (!archived && s['nextRecipientName'] != null)
                          FilledButton.icon(
                            style: FilledButton.styleFrom(
                              backgroundColor: kSavings,
                              foregroundColor: Colors.white,
                            ),
                            onPressed: () => _recordPayout(ctx, s),
                            icon: const Icon(Icons.payments, size: 15),
                            label:
                                Text('Payout to ${s['nextRecipientName']}'),
                          ),
                        OutlinedButton.icon(
                          onPressed: () => apply(
                            () => hostSetSouSouArchived(
                                s['id'] as String, !archived),
                            archived
                                ? 'Sou-sou reopened'
                                : 'Sou-sou closed',
                          ),
                          icon: Icon(
                              archived
                                  ? Icons.replay
                                  : Icons.archive,
                              size: 15),
                          label: Text(archived ? 'Reopen' : 'Close'),
                        ),
                        OutlinedButton.icon(
                          style: OutlinedButton.styleFrom(
                              foregroundColor: kWarning),
                          onPressed: () => _deleteSouSou(ctx, s),
                          icon: const Icon(Icons.delete_outline,
                              size: 15, color: kWarning),
                          label: const Text('Delete'),
                        ),
                      ],
                    ),
                    if (payouts.isNotEmpty) ...[
                      const SizedBox(height: 16),
                      const Text('Payout history',
                          style: TextStyle(
                              color: kTextDark,
                              fontWeight: FontWeight.bold,
                              fontSize: 13)),
                      const SizedBox(height: 4),
                      for (final p in payouts)
                        Padding(
                          padding: const EdgeInsets.symmetric(vertical: 3),
                          child: Row(
                            children: [
                              const Icon(Icons.check_circle_outline,
                                  color: kSavings, size: 14),
                              const SizedBox(width: 6),
                              Expanded(
                                child: Text(
                                    'Round ${(p as Map<String, dynamic>)['round'] + 1} · ${p['memberName']}',
                                    style: const TextStyle(
                                        color: kTextDark,
                                        fontSize: 12)),
                              ),
                              Text(
                                '${_money(p['amount'] as num)} · ${_dateShort(p['at'] as int)}',
                                style: const TextStyle(
                                    color: kTextMuted, fontSize: 10),
                              ),
                            ],
                          ),
                        ),
                    ],
                  ],
                ),
              ),
            ),
          );
        },
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final active =
        _clubs.where((s) => s['archived'] != true).toList();
    final closed =
        _clubs.where((s) => s['archived'] == true).toList();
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
                  child: Text('Sou-sou tracker',
                      style: TextStyle(
                          fontSize: 20,
                          fontWeight: FontWeight.bold,
                          color: kTextDark)),
                ),
                FilledButton.icon(
                  onPressed: _newSouSou,
                  style: FilledButton.styleFrom(
                    backgroundColor: kPrimary,
                    foregroundColor: Colors.white,
                    padding: const EdgeInsets.symmetric(horizontal: 12),
                    minimumSize: const Size(0, 36),
                  ),
                  icon: const Icon(Icons.group_add, size: 15),
                  label: const Text('New sou-sou',
                      style: TextStyle(fontSize: 12)),
                ),
              ],
            ),
            const SizedBox(height: 4),
            const Text(
              "A sou-sou pools everyone's contribution each round and hands "
              'the pot to one member at a time. Track who paid in, who gets '
              'paid next and the payout history.',
              style: TextStyle(color: kTextMuted, fontSize: 11),
            ),
            const SizedBox(height: 14),
            if (active.isEmpty && closed.isEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 24),
                child: Column(
                  children: [
                    const Icon(Icons.group_outlined,
                        color: kTextMuted, size: 36),
                    const SizedBox(height: 8),
                    const Text(
                      'No sou-sous yet. Start one with friends or coworkers '
                      'and keep the turns straight.',
                      textAlign: TextAlign.center,
                      style: TextStyle(color: kTextMuted, fontSize: 12),
                    ),
                    const SizedBox(height: 12),
                    OutlinedButton.icon(
                      onPressed: _newSouSou,
                      icon: const Icon(Icons.group_add, size: 15),
                      label: const Text('New sou-sou'),
                    ),
                  ],
                ),
              )
            else ...[
              ...active.map(_card),
              if (closed.isNotEmpty) ...[
                const SizedBox(height: 14),
                const Text('Closed',
                    style: TextStyle(
                        color: kTextMuted,
                        fontSize: 11,
                        fontWeight: FontWeight.bold,
                        letterSpacing: 0.6)),
                const SizedBox(height: 6),
                ...closed.map(_card),
              ],
            ],
          ],
        ),
      ),
    );
  }

  Widget _miniStat(String label, String value) {
    return Expanded(
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 8),
        decoration: BoxDecoration(
          color: kBg,
          borderRadius: BorderRadius.circular(10),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(value,
                style: const TextStyle(
                    color: kTextDark,
                    fontWeight: FontWeight.bold,
                    fontSize: 13)),
            const SizedBox(height: 1),
            Text(label,
                style:
                    const TextStyle(color: kTextMuted, fontSize: 10)),
          ],
        ),
      ),
    );
  }

  Widget _card(Map<String, dynamic> s) {
    final archived = s['archived'] == true;
    final allPaid = s['allPaid'] == true;
    final paidCount = (s['paidCount'] as num?)?.toInt() ?? 0;
    final memberCount = (s['members'] as List).length;
    final progress =
        memberCount == 0 ? 0.0 : (paidCount / memberCount).clamp(0.0, 1.0);
    return InkWell(
      borderRadius: BorderRadius.circular(14),
      onTap: () => _openSouSou(s),
      child: Container(
        margin: const EdgeInsets.only(bottom: 10),
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: kCard,
          borderRadius: BorderRadius.circular(14),
          border: archived
              ? Border.all(color: kTextMuted.withValues(alpha: 0.25))
              : allPaid
                  ? Border.all(color: kSavings.withValues(alpha: 0.5))
                  : null,
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(archived ? Icons.archive : Icons.group,
                    color: archived ? kTextMuted : kAccent, size: 18),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(s['name'] as String? ?? '',
                      style: const TextStyle(
                          color: kTextDark,
                          fontWeight: FontWeight.bold,
                          fontSize: 14)),
                ),
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                  decoration: BoxDecoration(
                    color: (archived ? kTextMuted : kAccent)
                        .withValues(alpha: 0.14),
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Text(
                    archived
                        ? 'Closed'
                        : '${s['dueLabel']} · ${s['dueDateLabel']}',
                    style: TextStyle(
                        color: archived ? kTextMuted : kAccent,
                        fontSize: 10,
                        fontWeight: FontWeight.bold),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 4),
            Text(
              '${_money(s['pot'] as num)} pot · ${_money(s['amount'] as num)} each '
              '${s['periodLabel']} · $memberCount members',
              style: const TextStyle(color: kTextMuted, fontSize: 11),
            ),
            if (!archived && s['nextRecipientName'] != null) ...[
              const SizedBox(height: 4),
              Text(
                'Cycle ${s['cycle']} · round ${s['roundInCycle']} of '
                '${s['roundsPerCycle']} · next: ${s['nextRecipientName']}',
                style: const TextStyle(
                    color: kTextDark,
                    fontSize: 11.5,
                    fontWeight: FontWeight.w600),
              ),
            ],
            const SizedBox(height: 8),
            ClipRRect(
              borderRadius: BorderRadius.circular(4),
              child: LinearProgressIndicator(
                value: progress,
                minHeight: 6,
                backgroundColor: kBg,
                color: allPaid ? kSavings : kAccent,
              ),
            ),
            const SizedBox(height: 4),
            Text(
              '$paidCount/$memberCount paid this round · '
              '${_money(s['collectedThisRound'] as num)} of ${_money(s['pot'] as num)} collected',
              style: const TextStyle(color: kTextMuted, fontSize: 11),
            ),
          ],
        ),
      ),
    );
  }
}
