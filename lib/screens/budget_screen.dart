import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:buckme_savings/theme/app_theme.dart';
import 'package:buckme_savings/data/app_data.dart';
import 'package:buckme_savings/models/extras.dart';
import 'package:buckme_savings/models/transaction.dart';
import 'package:buckme_savings/widgets/app_toast.dart';

const _cats = [
  {'key': 'food', 'label': 'Food & Dining', 'color': Color(0xFFFF9500)},
  {'key': 'groceries', 'label': 'Groceries', 'color': Color(0xFF34C759)},
  {'key': 'transport', 'label': 'Transport', 'color': Color(0xFF007AFF)},
  {'key': 'bills', 'label': 'Bills & Utilities', 'color': Color(0xFFAF52DE)},
  {'key': 'shopping', 'label': 'Shopping', 'color': Color(0xFFFF2D55)},
  {'key': 'entertainment', 'label': 'Entertainment', 'color': Color(0xFF5856D6)},
  {'key': 'health', 'label': 'Health', 'color': Color(0xFFFF3B30)},
  {'key': 'other', 'label': 'Other', 'color': Color(0xFF8E8E93)},
];

String _fmt(double v) {
  if (v >= 1000) {
    return v.toStringAsFixed(0).replaceAllMapped(RegExp(r'(\d{1,3})(?=(\d{3})+(?!\d))'), (m) => '${m[1]},');
  }
  return v.toStringAsFixed(2);
}

/// Monthly category caps and upcoming recurring expenses.
class BudgetScreen extends StatelessWidget {
  const BudgetScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final data = context.watch<AppData>();
    final now = DateTime.now();

    final spent = <String, double>{};
    for (final t in data.transactions.where((t) => !t.positive)) {
      final dt = DateTime.fromMillisecondsSinceEpoch(t.epochMs());
      if (dt.year == now.year && dt.month == now.month) {
        final key = t.category.isEmpty ? 'other' : t.category;
        spent[key] = (spent[key] ?? 0) + t.amount.abs();
      }
    }

    final recurring = [...data.recurring]
      ..sort((a, b) => a.nextDue.compareTo(b.nextDue));

    return Scaffold(
      backgroundColor: AppTheme.bg,
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Row(
            children: [
              IconButton(
                onPressed: () => Navigator.pop(context),
                icon: const Icon(Icons.arrow_back_ios_new, color: AppTheme.textDark, size: 20),
              ),
              const SizedBox(width: 4),
              const Text('Budgets & Recurring', style: TextStyle(fontSize: 20, fontWeight: FontWeight.bold, color: AppTheme.textDark)),
            ],
          ),
          const SizedBox(height: 12),
          const Text('Monthly category limits', style: TextStyle(color: AppTheme.textDark, fontWeight: FontWeight.bold, fontSize: 15)),
          const SizedBox(height: 8),
          ..._cats.map((c) {
            final key = c['key'] as String;
            final used = spent[key] ?? 0;
            final limit = data.budgets[key] ?? 0;
            final over = limit > 0 && used > limit;
            final progress = limit > 0 ? (used / limit).clamp(0.0, 1.0) : 0.0;
            final color = c['color'] as Color;
            return Container(
              margin: const EdgeInsets.only(bottom: 8),
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(color: AppTheme.card, borderRadius: BorderRadius.circular(12)),
              child: Column(
                children: [
                  Row(
                    children: [
                      Icon(Icons.category, color: color, size: 20),
                      const SizedBox(width: 10),
                      Expanded(child: Text(c['label'] as String, style: const TextStyle(color: AppTheme.textDark, fontWeight: FontWeight.w600, fontSize: 13))),
                      Text(
                        limit > 0 ? '\$${_fmt(used)} / \$${_fmt(limit)}' : '\$${_fmt(used)}',
                        style: TextStyle(color: over ? Colors.redAccent : AppTheme.textDark, fontSize: 12, fontWeight: FontWeight.bold),
                      ),
                      IconButton(
                        icon: const Icon(Icons.edit, color: AppTheme.textMuted, size: 18),
                        onPressed: () => _editBudget(context, data, key, c['label'] as String, limit),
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
                        backgroundColor: AppTheme.bg,
                        valueColor: AlwaysStoppedAnimation(over ? Colors.redAccent : color),
                      ),
                    ),
                    if (over) ...[
                      const SizedBox(height: 4),
                      Align(
                        alignment: Alignment.centerRight,
                        child: Text('\$${_fmt(used - limit)} over budget', style: const TextStyle(color: Colors.redAccent, fontSize: 11)),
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
              const Text('Recurring expenses', style: TextStyle(color: AppTheme.textDark, fontWeight: FontWeight.bold, fontSize: 15)),
              const Spacer(),
              IconButton(onPressed: () => _addRecurring(context, data), icon: const Icon(Icons.add, color: AppTheme.primary)),
            ],
          ),
          const SizedBox(height: 8),
          if (recurring.isEmpty)
            Container(
              padding: const EdgeInsets.all(18),
              decoration: BoxDecoration(color: AppTheme.card, borderRadius: BorderRadius.circular(12)),
              child: const Center(child: Text('No recurring expenses yet', style: TextStyle(color: AppTheme.textMuted, fontSize: 13))),
            )
          else
            ...recurring.map((r) => _recurringTile(context, data, r, now)),
          const SizedBox(height: 24),
        ],
      ),
    );
  }

  Widget _recurringTile(BuildContext context, AppData data, RecurringItem r, DateTime now) {
    final due = DateTime.tryParse(r.nextDue);
    final days = due == null ? 0 : due.difference(DateTime(now.year, now.month, now.day)).inDays;
    final overdue = days < 0;
    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(color: AppTheme.card, borderRadius: BorderRadius.circular(12)),
      child: Row(
        children: [
          Icon(overdue ? Icons.warning_amber : Icons.event_repeat,
              color: overdue ? AppTheme.warning : AppTheme.primary, size: 22),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(r.title, style: const TextStyle(color: AppTheme.textDark, fontWeight: FontWeight.bold, fontSize: 14)),
                Text(
                  overdue
                      ? 'Overdue ${-days} day(s)'
                      : days == 0 ? 'Due today' : 'Due in $days day(s)',
                  style: TextStyle(color: overdue ? AppTheme.warning : AppTheme.textMuted, fontSize: 12),
                ),
              ],
            ),
          ),
          Text('\$${_fmt(r.amount)}', style: const TextStyle(color: AppTheme.textDark, fontWeight: FontWeight.bold)),
          IconButton(
            icon: const Icon(Icons.check_circle_outline, color: AppTheme.savings, size: 20),
            tooltip: 'Mark paid',
            onPressed: () async {
              await data.addTransaction(Tx(
                title: r.title,
                amount: r.amount,
                date: '${now.month}/${now.day}',
                positive: false,
                category: r.category,
              ));
              await data.setCheckingBalance(data.checkingBalance - r.amount, title: 'Paid: ${r.title}');
              final next = DateTime.now().add(Duration(days: r.intervalDays));
              final nextIso = '${next.year}-${next.month.toString().padLeft(2, '0')}-${next.day.toString().padLeft(2, '0')}';
              await data.setRecurring(data.recurring
                  .map((x) => x.id == r.id ? RecurringItem(id: x.id, title: x.title, amount: x.amount, category: x.category, intervalDays: x.intervalDays, nextDue: nextIso) : x)
                  .toList());
              if (context.mounted) AppToast.success(context, 'Paid \$${_fmt(r.amount)}');
            },
          ),
          IconButton(
            icon: const Icon(Icons.delete_outline, color: AppTheme.textMuted, size: 18),
            onPressed: () => data.setRecurring(data.recurring.where((x) => x.id != r.id).toList()),
          ),
        ],
      ),
    );
  }

  Future<void> _editBudget(BuildContext context, AppData data, String key, String label, double current) async {
    final ctrl = TextEditingController(text: current > 0 ? current.toStringAsFixed(0) : '');
    final v = await showDialog<double>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: AppTheme.card,
        title: Text('$label monthly limit', style: const TextStyle(color: AppTheme.textDark, fontSize: 16)),
        content: TextField(
          controller: ctrl,
          autofocus: true,
          keyboardType: TextInputType.number,
          style: const TextStyle(color: AppTheme.textDark),
          decoration: const InputDecoration(prefixText: '\$ ', hintText: '0 = no limit'),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
          TextButton(onPressed: () => Navigator.pop(ctx, double.tryParse(ctrl.text) ?? 0), child: const Text('Save')),
        ],
      ),
    );
    if (v == null) return;
    final updated = Map<String, double>.from(data.budgets);
    if (v <= 0) {
      updated.remove(key);
    } else {
      updated[key] = v;
    }
    await data.setBudgets(updated);
  }

  Future<void> _addRecurring(BuildContext context, AppData data) async {
    final title = TextEditingController();
    final amount = TextEditingController();
    final interval = TextEditingController(text: '30');
    String category = 'bills';
    final now = DateTime.now();
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDlg) => AlertDialog(
          backgroundColor: AppTheme.card,
          title: const Text('New recurring expense', style: TextStyle(color: AppTheme.textDark)),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(controller: title, autofocus: true, style: const TextStyle(color: AppTheme.textDark),
                  decoration: const InputDecoration(labelText: 'Name', labelStyle: TextStyle(color: AppTheme.textMuted))),
              TextField(controller: amount, keyboardType: const TextInputType.numberWithOptions(decimal: true),
                  style: const TextStyle(color: AppTheme.textDark),
                  decoration: const InputDecoration(labelText: 'Amount', prefixText: '\$ ', labelStyle: TextStyle(color: AppTheme.textMuted))),
              TextField(controller: interval, keyboardType: TextInputType.number,
                  style: const TextStyle(color: AppTheme.textDark),
                  decoration: const InputDecoration(labelText: 'Repeat every (days)', labelStyle: TextStyle(color: AppTheme.textMuted))),
              DropdownButtonFormField<String>(
                value: category,
                dropdownColor: AppTheme.card,
                style: const TextStyle(color: AppTheme.textDark),
                decoration: const InputDecoration(labelText: 'Category', labelStyle: TextStyle(color: AppTheme.textMuted)),
                items: _cats.map((c) => DropdownMenuItem(value: c['key'] as String, child: Text(c['label'] as String))).toList(),
                onChanged: (v) => setDlg(() => category = v ?? 'bills'),
              ),
            ],
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
            TextButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Add')),
          ],
        ),
      ),
    );
    if (ok != true || title.text.trim().isEmpty) return;
    final days = int.tryParse(interval.text) ?? 30;
    final next = now.add(Duration(days: days < 1 ? 30 : days));
    final due = '${next.year}-${next.month.toString().padLeft(2, '0')}-${next.day.toString().padLeft(2, '0')}';
    final list = List<RecurringItem>.from(data.recurring);
    list.add(RecurringItem(
      id: DateTime.now().microsecondsSinceEpoch.toString(),
      title: title.text.trim(),
      amount: double.tryParse(amount.text) ?? 0,
      category: category,
      intervalDays: days < 1 ? 30 : days,
      nextDue: due,
    ));
    await data.setRecurring(list);
  }
}
