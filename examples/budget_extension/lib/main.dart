// Budgets & Recurring, rebuilt as an extension.
//
// This UI was formerly the app's built-in Budget screen and now lives only
// here, in interpreted Dart, wired to the real stores through the host's
// `transactions` surface: monthly caps via `hostBudgets` / `hostSetBudget`,
// recurring expenses via `hostRecurring` / `hostAddRecurring` /
// `hostPayRecurring` / `hostRemoveRecurring`, and this month's spending from
// `hostRecentTransactions`. Paying an expense writes the ledger row and
// takes it from checking, exactly like the host did.
//
// AppTheme is not bridged, so the app colors are inlined as constants.

import 'package:flutter/material.dart';

import 'ext_api.dart';

void main() {}

Widget build(BuildContext context) => const BudgetScreen();

// The app's theme colors (lib/theme/app_theme.dart), inlined. AppTheme is
// not available to extensions.
const Color kPrimary = Color(0xFF9333EA);
const Color kBg = Color(0xFF000000);
const Color kCard = Color(0xFF1A1025);
const Color kTextDark = Color(0xFFF2F2F7);
const Color kTextMuted = Color(0xFF98989D);
const Color kSavings = Color(0xFF34C759);
const Color kWarning = Color(0xFFFF9500);
const Color kDanger = Color(0xFFFF453A);

const List<Map<String, String>> kCategories = [
  {'key': 'food', 'label': 'Food & Dining'},
  {'key': 'groceries', 'label': 'Groceries'},
  {'key': 'transport', 'label': 'Transport'},
  {'key': 'bills', 'label': 'Bills & Utilities'},
  {'key': 'shopping', 'label': 'Shopping'},
  {'key': 'entertainment', 'label': 'Entertainment'},
  {'key': 'health', 'label': 'Health'},
  {'key': 'other', 'label': 'Other'},
];

String _fmt(num v) {
  if (v >= 1000) {
    return v.toStringAsFixed(0).replaceAllMapped(
        RegExp(r'(\d{1,3})(?=(\d{3})+(?!\d))'), (m) => '${m[1]},');
  }
  return v.toStringAsFixed(2);
}

Color _catColor(String key) => switch (key) {
      'food' => kWarning,
      'groceries' => kSavings,
      'transport' => const Color(0xFF007AFF),
      'bills' => const Color(0xFFAF52DE),
      'shopping' => const Color(0xFFFF2D55),
      'entertainment' => const Color(0xFF5856D6),
      'health' => const Color(0xFFFF3B30),
      _ => kTextMuted,
    };

class BudgetScreen extends StatefulWidget {
  const BudgetScreen({super.key});

  @override
  State<BudgetScreen> createState() => _BudgetScreenState();
}

class _BudgetScreenState extends State<BudgetScreen> {
  Map<String, double> _budgets = {};
  List<Map<String, dynamic>> _recurring = [];
  List<Map<String, dynamic>> _ledger = [];

  @override
  void initState() {
    super.initState();
    _reload();
  }

  void _reload() {
    try {
      final budgets = hostBudgets;
      final recurring = hostRecurring();
      final ledger = hostRecentTransactions(limit: 100);
      if (!mounted) return;
      setState(() {
        _budgets = budgets;
        _recurring = recurring;
        _ledger = ledger;
      });
    } catch (_) {}
  }

  Map<String, double> _spentThisMonth() {
    final now = DateTime.now();
    final spent = <String, double>{};
    for (final t in _ledger.where((t) => t['positive'] != true)) {
      final ts = t['timestamp'];
      if (ts is! int) continue;
      final dt = DateTime.fromMillisecondsSinceEpoch(ts);
      if (dt.year != now.year || dt.month != now.month) continue;
      final key = (t['category'] as String? ?? '').isEmpty
          ? 'other'
          : t['category'] as String;
      spent[key] =
          (spent[key] ?? 0) + ((t['amount'] as num?)?.abs().toDouble() ?? 0);
    }
    return spent;
  }

  void _toast(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _editBudget(String key, String label, double current) async {
    final ctrl = TextEditingController(
        text: current > 0 ? current.toStringAsFixed(0) : '');
    final v = await showDialog<double>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: kCard,
        title: Text('$label monthly limit',
            style: const TextStyle(color: kTextDark, fontSize: 16)),
        content: TextField(
          controller: ctrl,
          autofocus: true,
          keyboardType: TextInputType.number,
          style: const TextStyle(color: kTextDark),
          decoration: const InputDecoration(
              prefixText: '\$ ', hintText: '0 = no limit'),
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('Cancel')),
          TextButton(
              onPressed: () =>
                  Navigator.pop(ctx, double.tryParse(ctrl.text) ?? 0),
              child: const Text('Save')),
        ],
      ),
    );
    ctrl.dispose();
    if (v == null) return;
    try {
      await hostSetBudget(key, v);
    } catch (e) {
      _toast(e.toString().replaceFirst('Exception: ', ''));
      return;
    }
    _reload();
  }

  Future<void> _addRecurring() async {
    final title = TextEditingController();
    final amount = TextEditingController();
    final interval = TextEditingController(text: '30');
    var category = 'bills';
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDlg) => AlertDialog(
          backgroundColor: kCard,
          title: const Text('New recurring expense',
              style: TextStyle(color: kTextDark)),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                  controller: title,
                  autofocus: true,
                  style: const TextStyle(color: kTextDark),
                  decoration: const InputDecoration(
                      labelText: 'Name',
                      labelStyle: TextStyle(color: kTextMuted))),
              TextField(
                  controller: amount,
                  keyboardType:
                      const TextInputType.numberWithOptions(decimal: true),
                  style: const TextStyle(color: kTextDark),
                  decoration: const InputDecoration(
                      labelText: 'Amount',
                      prefixText: '\$ ',
                      labelStyle: TextStyle(color: kTextMuted))),
              TextField(
                  controller: interval,
                  keyboardType: TextInputType.number,
                  style: const TextStyle(color: kTextDark),
                  decoration: const InputDecoration(
                      labelText: 'Repeat every (days)',
                      labelStyle: TextStyle(color: kTextMuted))),
              DropdownButton<String>(
                value: category,
                isExpanded: true,
                dropdownColor: kCard,
                style: const TextStyle(color: kTextDark),
                items: [
                  for (final c in kCategories)
                    DropdownMenuItem(
                        value: c['key'], child: Text(c['label']!)),
                ],
                onChanged: (v) => setDlg(() => category = v ?? 'bills'),
              ),
            ],
          ),
          actions: [
            TextButton(
                onPressed: () => Navigator.pop(ctx, false),
                child: const Text('Cancel')),
            TextButton(
                onPressed: () => Navigator.pop(ctx, true),
                child: const Text('Add')),
          ],
        ),
      ),
    );
    final t = title.text.trim();
    final a = double.tryParse(amount.text) ?? 0;
    final days = int.tryParse(interval.text) ?? 30;
    title.dispose();
    amount.dispose();
    interval.dispose();
    if (ok != true || t.isEmpty) return;
    try {
      await hostAddRecurring(
          title: t, amount: a, category: category, intervalDays: days);
    } catch (e) {
      _toast(e.toString().replaceFirst('Exception: ', ''));
      return;
    }
    _reload();
  }

  Future<void> _pay(Map<String, dynamic> r) async {
    try {
      await hostPayRecurring(r['id'] as String);
    } catch (e) {
      _toast(e.toString().replaceFirst('Exception: ', ''));
      return;
    }
    _reload();
    _toast('Paid \$${_fmt((r['amount'] as num?) ?? 0)}');
  }

  Future<void> _removeRecurring(Map<String, dynamic> r) async {
    try {
      await hostRemoveRecurring(r['id'] as String);
    } catch (_) {}
    _reload();
  }

  @override
  Widget build(BuildContext context) {
    final now = DateTime.now();
    final spent = _spentThisMonth();
    return Scaffold(
      backgroundColor: kBg,
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Row(
            children: [
              IconButton(
                onPressed: () => Navigator.pop(context),
                icon: const Icon(Icons.arrow_back_ios_new,
                    color: kTextDark, size: 20),
              ),
              const SizedBox(width: 4),
              const Text('Budgets & Recurring',
                  style: TextStyle(
                      fontSize: 20,
                      fontWeight: FontWeight.bold,
                      color: kTextDark)),
            ],
          ),
          const SizedBox(height: 12),
          const Text('Monthly category limits',
              style: TextStyle(
                  color: kTextDark,
                  fontWeight: FontWeight.bold,
                  fontSize: 15)),
          const SizedBox(height: 8),
          ...kCategories.map((c) {
            final key = c['key']!;
            final used = spent[key] ?? 0;
            final limit = _budgets[key] ?? 0;
            final over = limit > 0 && used > limit;
            final progress =
                limit > 0 ? (used / limit).clamp(0.0, 1.0) : 0.0;
            final color = _catColor(key);
            return Container(
              margin: const EdgeInsets.only(bottom: 8),
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                  color: kCard, borderRadius: BorderRadius.circular(12)),
              child: Column(
                children: [
                  Row(
                    children: [
                      Icon(Icons.category, color: color, size: 20),
                      const SizedBox(width: 10),
                      Expanded(
                          child: Text(c['label']!,
                              style: const TextStyle(
                                  color: kTextDark,
                                  fontWeight: FontWeight.w600,
                                  fontSize: 13))),
                      Text(
                        limit > 0
                            ? '\$${_fmt(used)} / \$${_fmt(limit)}'
                            : '\$${_fmt(used)}',
                        style: TextStyle(
                            color: over ? kDanger : kTextDark,
                            fontSize: 12,
                            fontWeight: FontWeight.bold),
                      ),
                      IconButton(
                        icon: const Icon(Icons.edit,
                            color: kTextMuted, size: 18),
                        onPressed: () =>
                            _editBudget(key, c['label']!, limit),
                      ),
                    ],
                  ),
                  if (limit > 0) ...[
                    const SizedBox(height: 6),
                    ClipRRect(
                      borderRadius: BorderRadius.circular(4),
                      child: LinearProgressIndicator(
                        value: progress,
                        minHeight: 6,
                        backgroundColor: kBg,
                        valueColor: AlwaysStoppedAnimation(
                            over ? kDanger : color),
                      ),
                    ),
                    if (over) ...[
                      const SizedBox(height: 4),
                      Align(
                        alignment: Alignment.centerRight,
                        child: Text('\$${_fmt(used - limit)} over budget',
                            style: const TextStyle(
                                color: kDanger, fontSize: 11)),
                      ),
                    ],
                  ],
                ],
              ),
            );
          }),
          const SizedBox(height: 16),
          Row(
            children: [
              const Text('Recurring expenses',
                  style: TextStyle(
                      color: kTextDark,
                      fontWeight: FontWeight.bold,
                      fontSize: 15)),
              const Spacer(),
              IconButton(
                  onPressed: _addRecurring,
                  icon: const Icon(Icons.add, color: kPrimary)),
            ],
          ),
          const SizedBox(height: 8),
          if (_recurring.isEmpty)
            Container(
              padding: const EdgeInsets.all(18),
              decoration: BoxDecoration(
                  color: kCard, borderRadius: BorderRadius.circular(12)),
              child: const Center(
                  child: Text('No recurring expenses yet',
                      style: TextStyle(color: kTextMuted, fontSize: 13))),
            )
          else
            ..._recurring.map((r) => _recurringTile(r, now)),
          const SizedBox(height: 24),
        ],
      ),
    );
  }

  Widget _recurringTile(Map<String, dynamic> r, DateTime now) {
    final due = DateTime.tryParse(r['nextDue'] as String? ?? '');
    final days = due == null
        ? 0
        : due.difference(DateTime(now.year, now.month, now.day)).inDays;
    final overdue = days < 0;
    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
          color: kCard, borderRadius: BorderRadius.circular(12)),
      child: Row(
        children: [
          Icon(overdue ? Icons.warning_amber : Icons.event_repeat,
              color: overdue ? kWarning : kPrimary, size: 22),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(r['title'] as String? ?? '',
                    style: const TextStyle(
                        color: kTextDark,
                        fontWeight: FontWeight.bold,
                        fontSize: 14)),
                Text(
                    overdue
                        ? 'Overdue ${-days} day(s)'
                        : days == 0
                            ? 'Due today'
                            : 'Due in $days day(s)',
                    style: TextStyle(
                        color: overdue ? kWarning : kTextMuted,
                        fontSize: 12)),
              ],
            ),
          ),
          Text('\$${_fmt((r['amount'] as num?) ?? 0)}',
              style: const TextStyle(
                  color: kTextDark, fontWeight: FontWeight.bold)),
          IconButton(
            icon: const Icon(Icons.check_circle_outline,
                color: kSavings, size: 20),
            tooltip: 'Mark paid',
            onPressed: () => _pay(r),
          ),
          IconButton(
            icon: const Icon(Icons.delete_outline,
                color: kTextMuted, size: 18),
            onPressed: () => _removeRecurring(r),
          ),
        ],
      ),
    );
  }
}
