import 'package:flutter/material.dart';

import 'package:buckme_savings/data/app_data.dart';
import 'package:buckme_savings/models/sou_sou.dart';
import 'package:buckme_savings/theme/app_theme.dart';
import 'package:buckme_savings/widgets/app_toast.dart';

/// Sou-sou tracker: rotating savings clubs where each member contributes the
/// same amount every round and one member takes the whole pot in turn.
class SouSouScreen extends StatefulWidget {
  const SouSouScreen({super.key});

  @override
  State<SouSouScreen> createState() => _SouSouScreenState();
}

class _SouSouScreenState extends State<SouSouScreen> {
  @override
  void initState() {
    super.initState();
    AppData.instance.addListener(_onData);
  }

  @override
  void dispose() {
    AppData.instance.removeListener(_onData);
    super.dispose();
  }

  void _onData() {
    if (mounted) setState(() {});
  }

  String _money(double v) => '\$${v.toStringAsFixed(2)}';

  String _dateShort(int ts) {
    const months = [
      'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun',
      'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec',
    ];
    final d = DateTime.fromMillisecondsSinceEpoch(ts);
    return '${months[d.month - 1]} ${d.day}';
  }

  Future<void> _save(SouSou updated) async {
    final list = List<SouSou>.from(AppData.instance.souSous)
      ..removeWhere((s) => s.id == updated.id)
      ..insert(0, updated);
    await AppData.instance.setSouSous(list);
  }

  Future<void> _newSouSou() async {
    final name = TextEditingController();
    final amount = TextEditingController();
    final memberInput = TextEditingController();
    var periodIndex = 0;
    final members = <String>['You'];
    var error = '';
    final friendNames = <String>[];
    for (final f in AppData.instance.friends) {
      final n = f.handle.isNotEmpty ? f.handle : f.name.trim();
      if (n.isNotEmpty && !friendNames.contains(n)) friendNames.add(n);
    }
    const periodLabels = ['Weekly', 'Every 2 weeks', 'Monthly'];
    final result = await showDialog<
        ({String name, double amount, int periodIndex, List<String> members})>(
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

          final suggestions = friendNames
              .where((n) => !members
                  .any((m) => m.toLowerCase() == n.toLowerCase()))
              .toList();
          return AlertDialog(
            backgroundColor: AppTheme.card,
            title: const Text('New sou-sou',
                style: TextStyle(fontSize: 17, fontWeight: FontWeight.bold)),
            content: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    'Everyone puts in the same amount each round and one '
                    'member takes the whole pot. The turn rotates down the '
                    'list.',
                    style: TextStyle(color: AppTheme.textMuted, fontSize: 12),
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
                      style:
                          TextStyle(color: AppTheme.textMuted, fontSize: 11)),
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
                                      : AppTheme.textDark)),
                          selected: periodIndex == i,
                          selectedColor: AppTheme.accent,
                          backgroundColor: AppTheme.bg,
                          side: BorderSide.none,
                          visualDensity: VisualDensity.compact,
                          onSelected: (_) => setLocal(() => periodIndex = i),
                        ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  Text('Members (${members.length})',
                      style: const TextStyle(
                          color: AppTheme.textMuted, fontSize: 11)),
                  const SizedBox(height: 4),
                  Wrap(
                    spacing: 5,
                    runSpacing: 4,
                    children: [
                      for (final m in members)
                        InputChip(
                          label: Text(m,
                              style: const TextStyle(
                                  fontSize: 11, color: AppTheme.textDark)),
                          backgroundColor: AppTheme.bg,
                          side: BorderSide.none,
                          visualDensity: VisualDensity.compact,
                          deleteIcon: const Icon(Icons.close,
                              size: 14, color: AppTheme.textMuted),
                          onDeleted: members.length > SouSou.minMembers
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
                            color: AppTheme.accent),
                      ),
                    ],
                  ),
                  if (suggestions.isNotEmpty) ...[
                    const SizedBox(height: 4),
                    const Text('Friends',
                        style: TextStyle(
                            color: AppTheme.textMuted, fontSize: 10)),
                    const SizedBox(height: 2),
                    Wrap(
                      spacing: 5,
                      runSpacing: 4,
                      children: [
                        for (final n in suggestions)
                          ActionChip(
                            avatar: const Icon(Icons.person_add,
                                color: AppTheme.primary, size: 13),
                            label: Text(n,
                                style: const TextStyle(fontSize: 10)),
                            backgroundColor:
                                AppTheme.primary.withValues(alpha: 0.10),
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
                  final n = name.text.trim();
                  final a =
                      double.tryParse(amount.text.trim().replaceAll(',', '.'));
                  if (n.isEmpty) {
                    setLocal(() => error = 'Name your sou-sou');
                    return;
                  }
                  if (a == null || a <= 0) {
                    setLocal(() => error = 'Enter what each member pays');
                    return;
                  }
                  if (members.length < SouSou.minMembers) {
                    setLocal(() => error =
                        'Add at least ${SouSou.minMembers} members');
                    return;
                  }
                  Navigator.pop(ctx, (
                    name: n,
                    amount: a,
                    periodIndex: periodIndex,
                    members: List<String>.from(members),
                  ));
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
    final now = DateTime.now().millisecondsSinceEpoch;
    final souSou = SouSou(
      id: 'sousou-$now-${result.name.hashCode}',
      name: result.name,
      amount: result.amount,
      period: SouSouPeriod.values[result.periodIndex],
      members: [
        for (var i = 0; i < result.members.length; i++)
          SouSouMember(id: 'm-$now-$i', name: result.members[i]),
      ],
      startAt: now,
      createdAt: now,
      updatedAt: now,
    );
    await AppData.instance
        .setSouSous([souSou, ...AppData.instance.souSous]);
    if (!mounted) return;
    AppToast.success(context, 'Sou-sou started · ${_money(souSou.pot)} pot');
  }

  Future<void> _recordPayout(
    BuildContext sheetCtx,
    SouSou s,
    SouSouMember recipient,
    Future<void> Function(SouSou updated, String toast) apply,
  ) async {
    final confirmed = await showDialog<bool>(
      context: sheetCtx,
      builder: (ctx) => AlertDialog(
        backgroundColor: AppTheme.card,
        title: Text('Payout to ${recipient.name}?',
            style: const TextStyle(fontSize: 17, fontWeight: FontWeight.bold)),
        content: Text(
          'Hand over the ${_money(s.pot)} pot for round '
          '${s.payouts.length + 1}?'
          '${s.unpaidCount > 0 ? '\n\n${s.unpaidCount} member${s.unpaidCount == 1 ? '' : 's'} haven\'t paid in yet (${_money(s.outstandingThisRound)} outstanding).' : '\n\nEveryone has paid in.'}',
          style: const TextStyle(
              color: AppTheme.textDark, fontSize: 13, height: 1.35),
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
    final now = DateTime.now().millisecondsSinceEpoch;
    final updated = s.copyWith(
      payouts: [
        ...s.payouts,
        SouSouPayout(
          round: s.payouts.length,
          memberId: recipient.id,
          memberName: recipient.name,
          amount: s.pot,
          at: now,
        ),
      ],
      paid: const [],
      updatedAt: now,
    );
    await apply(updated, 'Payout recorded for ${recipient.name}');
  }

  Future<void> _deleteSouSou(
    BuildContext sheetCtx,
    SouSou s,
    VoidCallback closeSheet,
  ) async {
    final ok = await showDialog<bool>(
      context: sheetCtx,
      builder: (ctx) => AlertDialog(
        backgroundColor: AppTheme.card,
        title: const Text('Delete sou-sou?',
            style: TextStyle(fontSize: 17, fontWeight: FontWeight.bold)),
        content: Text(
          'Remove "${s.name}" and its payout history from this phone?',
          style: const TextStyle(color: AppTheme.textMuted, fontSize: 13),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
                backgroundColor: AppTheme.warning,
                foregroundColor: Colors.white),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    if (ok != true) return;
    final list =
        AppData.instance.souSous.where((x) => x.id != s.id).toList();
    await AppData.instance.setSouSous(list);
    if (!mounted) return;
    closeSheet();
    AppToast.info(context, 'Sou-sou deleted');
  }

  Future<void> _openSouSou(SouSou initial) async {
    var current = initial;
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: AppTheme.card,
      shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(18))),
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setSheet) {
          Future<void> apply(SouSou updated, String toast) async {
            await _save(updated);
            current = updated;
            if (!ctx.mounted) return;
            setSheet(() {});
            AppToast.info(ctx, toast);
          }

          final s = current;
          final recipient = s.nextRecipient;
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
                            color: (s.archived
                                    ? AppTheme.textMuted
                                    : AppTheme.accent)
                                .withValues(alpha: 0.16),
                            shape: BoxShape.circle,
                          ),
                          child: Icon(
                              s.archived
                                  ? Icons.archive
                                  : Icons.group,
                              color: s.archived
                                  ? AppTheme.textMuted
                                  : AppTheme.accent,
                              size: 20),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(s.name,
                                  style: const TextStyle(
                                      color: AppTheme.textDark,
                                      fontWeight: FontWeight.bold,
                                      fontSize: 16)),
                              Text(
                                '${_money(s.amount)} each · '
                                '${s.scheduleLabel}'
                                '${s.archived ? ' · Closed' : ''}',
                                style: const TextStyle(
                                    color: AppTheme.textMuted, fontSize: 11),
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
                        _miniStat('Pot', _money(s.pot)),
                        const SizedBox(width: 8),
                        _miniStat('Members', '${s.members.length}'),
                        const SizedBox(width: 8),
                        _miniStat(
                            'Cycle', '${s.cycle} · round ${s.roundInCycle}'),
                      ],
                    ),
                    const SizedBox(height: 10),
                    if (!s.archived && recipient != null) ...[
                      Container(
                        padding: const EdgeInsets.all(11),
                        decoration: BoxDecoration(
                          color: AppTheme.accent.withValues(alpha: 0.10),
                          borderRadius: BorderRadius.circular(12),
                        ),
                        child: Row(
                          children: [
                            const Icon(Icons.emoji_events,
                                color: AppTheme.accent, size: 20),
                            const SizedBox(width: 9),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text('Next payout: ${recipient.name}',
                                      style: const TextStyle(
                                          color: AppTheme.textDark,
                                          fontWeight: FontWeight.bold,
                                          fontSize: 13)),
                                  Text(
                                    '${_money(s.pot)} · ${s.dueDateLabel} · '
                                    '${s.dueLabel()}',
                                    style: const TextStyle(
                                        color: AppTheme.textMuted,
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
                            'This round · ${s.paidCount}/${s.members.length} paid',
                            style: const TextStyle(
                                color: AppTheme.textDark,
                                fontWeight: FontWeight.bold,
                                fontSize: 13),
                          ),
                        ),
                        if (!s.archived && !s.allPaid)
                          TextButton(
                            onPressed: () => apply(
                              s.copyWith(
                                paid: s.members.map((m) => m.id).toList(),
                                updatedAt:
                                    DateTime.now().millisecondsSinceEpoch,
                              ),
                              'Marked everyone paid in',
                            ),
                            child: const Text('All paid',
                                style: TextStyle(fontSize: 11)),
                          ),
                        if (!s.archived && s.paid.isNotEmpty)
                          TextButton(
                            onPressed: () => apply(
                              s.copyWith(
                                paid: const [],
                                updatedAt:
                                    DateTime.now().millisecondsSinceEpoch,
                              ),
                              'Round payments cleared',
                            ),
                            child: const Text('Clear',
                                style: TextStyle(
                                    fontSize: 11,
                                    color: AppTheme.textMuted)),
                          ),
                      ],
                    ),
                    Text(
                      '${_money(s.collectedThisRound)} of ${_money(s.pot)} '
                      'collected'
                      '${s.outstandingThisRound > 0 ? ' · ${_money(s.outstandingThisRound)} still in' : ''}',
                      style: const TextStyle(
                          color: AppTheme.textMuted, fontSize: 11),
                    ),
                    const SizedBox(height: 4),
                    for (final m in s.members)
                      CheckboxListTile(
                        dense: true,
                        contentPadding: EdgeInsets.zero,
                        controlAffinity: ListTileControlAffinity.leading,
                        activeColor: AppTheme.savings,
                        value: s.isPaid(m.id),
                        onChanged: s.archived
                            ? null
                            : (v) => apply(
                                  s.copyWith(
                                    paid: v == true
                                        ? [...s.paid, m.id]
                                        : s.paid
                                            .where((id) => id != m.id)
                                            .toList(),
                                    updatedAt: DateTime.now()
                                        .millisecondsSinceEpoch,
                                  ),
                                  v == true
                                      ? '${m.name} marked paid'
                                      : '${m.name} marked unpaid',
                                ),
                        title: Text(m.name,
                            style: const TextStyle(
                                color: AppTheme.textDark, fontSize: 13)),
                        subtitle: Text('${_money(s.amount)} contribution',
                            style: const TextStyle(
                                color: AppTheme.textMuted, fontSize: 10)),
                      ),
                    const SizedBox(height: 10),
                    Wrap(
                      spacing: 8,
                      runSpacing: 6,
                      children: [
                        if (!s.archived && recipient != null)
                          FilledButton.icon(
                            style: FilledButton.styleFrom(
                              backgroundColor: AppTheme.savings,
                              foregroundColor: Colors.white,
                            ),
                            onPressed: () => _recordPayout(
                              ctx,
                              s,
                              recipient,
                              apply,
                            ),
                            icon: const Icon(Icons.payments, size: 15),
                            label: Text('Payout to ${recipient.name}'),
                          ),
                        OutlinedButton.icon(
                          onPressed: () {
                            final now =
                                DateTime.now().millisecondsSinceEpoch;
                            apply(
                              s.copyWith(
                                archived: !s.archived,
                                archivedAt: s.archived ? null : now,
                                clearArchivedAt: s.archived,
                                updatedAt: now,
                              ),
                              s.archived
                                  ? 'Sou-sou reopened'
                                  : 'Sou-sou closed',
                            );
                          },
                          icon: Icon(
                              s.archived
                                  ? Icons.replay
                                  : Icons.archive,
                              size: 15),
                          label: Text(s.archived ? 'Reopen' : 'Close'),
                        ),
                        OutlinedButton.icon(
                          style: OutlinedButton.styleFrom(
                              foregroundColor: AppTheme.warning),
                          onPressed: () => _deleteSouSou(
                              ctx, s, () => Navigator.pop(ctx)),
                          icon: const Icon(Icons.delete_outline,
                              size: 15, color: AppTheme.warning),
                          label: const Text('Delete'),
                        ),
                      ],
                    ),
                    if (s.payouts.isNotEmpty) ...[
                      const SizedBox(height: 16),
                      const Text('Payout history',
                          style: TextStyle(
                              color: AppTheme.textDark,
                              fontWeight: FontWeight.bold,
                              fontSize: 13)),
                      const SizedBox(height: 4),
                      for (final p in s.payouts.reversed)
                        Padding(
                          padding: const EdgeInsets.symmetric(vertical: 3),
                          child: Row(
                            children: [
                              const Icon(Icons.check_circle_outline,
                                  color: AppTheme.savings, size: 14),
                              const SizedBox(width: 6),
                              Expanded(
                                child: Text(
                                    'Round ${p.round + 1} · ${p.memberName}',
                                    style: const TextStyle(
                                        color: AppTheme.textDark,
                                        fontSize: 12)),
                              ),
                              Text(
                                '${_money(p.amount)} · ${_dateShort(p.at)}',
                                style: const TextStyle(
                                    color: AppTheme.textMuted, fontSize: 10),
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
    final all = AppData.instance.souSous;
    final active = all.where((s) => !s.archived).toList()
      ..sort((a, b) => b.updatedAt.compareTo(a.updatedAt));
    final closed = all.where((s) => s.archived).toList()
      ..sort((a, b) => b.updatedAt.compareTo(a.updatedAt));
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
                  child: Text('Sou-sou tracker',
                      style: TextStyle(
                          fontSize: 20,
                          fontWeight: FontWeight.bold,
                          color: AppTheme.textDark)),
                ),
                FilledButton.icon(
                  onPressed: _newSouSou,
                  style: FilledButton.styleFrom(
                    backgroundColor: AppTheme.primary,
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
              'A sou-sou pools everyone\'s contribution each round and hands '
              'the pot to one member at a time. Track who paid in, who gets '
              'paid next and the payout history.',
              style: TextStyle(color: AppTheme.textMuted, fontSize: 11),
            ),
            const SizedBox(height: 14),
            if (active.isEmpty && closed.isEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 24),
                child: Column(
                  children: [
                    const Icon(Icons.group_outlined,
                        color: AppTheme.textMuted, size: 36),
                    const SizedBox(height: 8),
                    const Text(
                      'No sou-sous yet. Start one with friends or coworkers '
                      'and keep the turns straight.',
                      textAlign: TextAlign.center,
                      style:
                          TextStyle(color: AppTheme.textMuted, fontSize: 12),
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
                        color: AppTheme.textMuted,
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
          color: AppTheme.bg,
          borderRadius: BorderRadius.circular(10),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(value,
                style: const TextStyle(
                    color: AppTheme.textDark,
                    fontWeight: FontWeight.bold,
                    fontSize: 13)),
            const SizedBox(height: 1),
            Text(label,
                style:
                    const TextStyle(color: AppTheme.textMuted, fontSize: 10)),
          ],
        ),
      ),
    );
  }

  Widget _card(SouSou s) {
    final recipient = s.nextRecipient;
    final progress = s.members.isEmpty
        ? 0.0
        : (s.paidCount / s.members.length).clamp(0.0, 1.0).toDouble();
    return InkWell(
      borderRadius: BorderRadius.circular(14),
      onTap: () => _openSouSou(s),
      child: Container(
        margin: const EdgeInsets.only(bottom: 10),
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: AppTheme.card,
          borderRadius: BorderRadius.circular(14),
          border: s.archived
              ? Border.all(color: AppTheme.textMuted.withValues(alpha: 0.25))
              : s.allPaid
                  ? Border.all(
                      color: AppTheme.savings.withValues(alpha: 0.5))
                  : null,
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(
                    s.archived ? Icons.archive : Icons.group,
                    color: s.archived
                        ? AppTheme.textMuted
                        : AppTheme.accent,
                    size: 18),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(s.name,
                      style: const TextStyle(
                          color: AppTheme.textDark,
                          fontWeight: FontWeight.bold,
                          fontSize: 14)),
                ),
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                  decoration: BoxDecoration(
                    color: (s.archived
                            ? AppTheme.textMuted
                            : AppTheme.accent)
                        .withValues(alpha: 0.14),
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Text(
                    s.archived
                        ? 'Closed'
                        : '${s.dueLabel()} · ${s.dueDateLabel}',
                    style: TextStyle(
                        color: s.archived
                            ? AppTheme.textMuted
                            : AppTheme.accent,
                        fontSize: 10,
                        fontWeight: FontWeight.bold),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 4),
            Text(
              '${_money(s.pot)} pot · ${_money(s.amount)} each '
              '${s.periodLabel} · ${s.members.length} members',
              style: const TextStyle(color: AppTheme.textMuted, fontSize: 11),
            ),
            if (!s.archived && recipient != null) ...[
              const SizedBox(height: 4),
              Text(
                'Cycle ${s.cycle} · round ${s.roundInCycle} of '
                '${s.roundsPerCycle} · next: ${recipient.name}',
                style: const TextStyle(
                    color: AppTheme.textDark,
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
                backgroundColor: AppTheme.bg,
                color: s.allPaid ? AppTheme.savings : AppTheme.accent,
              ),
            ),
            const SizedBox(height: 4),
            Text(
              '${s.paidCount}/${s.members.length} paid this round · '
              '${_money(s.collectedThisRound)} of ${_money(s.pot)} collected',
              style: const TextStyle(color: AppTheme.textMuted, fontSize: 11),
            ),
          ],
        ),
      ),
    );
  }
}
