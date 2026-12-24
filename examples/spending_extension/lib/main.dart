// Spending, the spending tracker rebuilt as an extension.
//
// This UI was formerly the app's built-in Spending screen and now lives
// only here, in interpreted Dart, wired to the real ledger through the
// host's `transactions` surface: the ledger comes from
// `hostRecentTransactions` and new spending is written with
// `hostAddTransaction`. The Budgets screen is still native, so it opens
// through `hostNavigate`.
//
// AppTheme is not bridged, so the app colors are inlined as constants.

import 'package:flutter/material.dart';

import 'ext_api.dart';

void main() {}

Widget build(BuildContext context) => const SpendingScreen();

// The app's theme colors (lib/theme/app_theme.dart), inlined. AppTheme is
// not available to extensions.
const Color kPrimary = Color(0xFF9333EA);
const Color kBg = Color(0xFF000000);
const Color kCard = Color(0xFF1A1025);
const Color kTextDark = Color(0xFFF2F2F7);
const Color kTextMuted = Color(0xFF98989D);
const Color kSavings = Color(0xFF34C759);
const Color kWarning = Color(0xFFFF9500);

// The app's spending categories (lib/screens/spending_screen.dart), with
// colors inlined because the icons' palette is not part of the API.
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

IconData _catIcon(String key) => switch (key) {
      'food' => Icons.restaurant,
      'groceries' => Icons.shopping_cart,
      'transport' => Icons.directions_car,
      'bills' => Icons.receipt,
      'shopping' => Icons.shopping_bag,
      'entertainment' => Icons.movie,
      'health' => Icons.favorite,
      _ => Icons.category,
    };

String _labelFor(String key) {
  for (final c in kCategories) {
    if (c['key'] == key) return c['label']!;
  }
  return 'Other';
}

class SpendingScreen extends StatefulWidget {
  const SpendingScreen({super.key});

  @override
  State<SpendingScreen> createState() => _SpendingScreenState();
}

class _SpendingScreenState extends State<SpendingScreen> {
  List<Map<String, dynamic>> _ledger = [];
  String _filter = 'all';

  @override
  void initState() {
    super.initState();
    _reload();
  }

  void _reload() {
    try {
      setState(() => _ledger = hostRecentTransactions(limit: 100));
    } catch (_) {}
  }

  List<Map<String, dynamic>> get _items =>
      _ledger.where((t) => t['positive'] != true).toList();

  Future<void> _addSpending() async {
    final title = TextEditingController();
    final amount = TextEditingController();
    var category = 'other';
    String? error;
    final result = await showDialog<List<Object?>>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setLocal) => AlertDialog(
          backgroundColor: kCard,
          title: const Text('Add spending',
              style: TextStyle(fontSize: 17, fontWeight: FontWeight.bold)),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              TextField(
                controller: title,
                autofocus: true,
                textCapitalization: TextCapitalization.sentences,
                decoration: const InputDecoration(
                  labelText: 'Item name',
                ),
              ),
              TextField(
                controller: amount,
                keyboardType:
                    const TextInputType.numberWithOptions(decimal: true),
                decoration: const InputDecoration(
                  labelText: 'Amount',
                  prefixText: '\$ ',
                ),
              ),
              const SizedBox(height: 10),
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
                onChanged: (v) => setLocal(() => category = v ?? 'other'),
              ),
              if (error != null)
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: Text(error!,
                      style: const TextStyle(color: kWarning, fontSize: 12)),
                ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () {
                final t = title.text.trim();
                final a = double.tryParse(amount.text.trim().replaceAll(',', '.'));
                if (t.isEmpty) {
                  setLocal(() => error = 'Name the item');
                  return;
                }
                if (a == null || a <= 0) {
                  setLocal(() => error = 'Enter an amount');
                  return;
                }
                Navigator.pop(ctx, <Object?>[t, a, category]);
              },
              child: const Text('Save'),
            ),
          ],
        ),
      ),
    );
    title.dispose();
    amount.dispose();
    if (result == null || !mounted) return;
    try {
      await hostAddTransaction(
        title: result[0] as String,
        amount: -(result[1] as double),
        category: result[2] as String,
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text(e.toString().replaceFirst('Exception: ', ''))));
      return;
    }
    if (!mounted) return;
    _reload();
    ScaffoldMessenger.of(context)
        .showSnackBar(const SnackBar(content: Text('Spending added')));
  }

  @override
  Widget build(BuildContext context) {
    final items = _items;
    final byCat = <String, double>{};
    for (final t in items) {
      final raw = t['category'] as String? ?? '';
      final c = raw.isEmpty ? 'other' : raw;
      byCat[c] = (byCat[c] ?? 0) + ((t['amount'] as num?)?.abs().toDouble() ?? 0);
    }
    final total = items.fold<double>(
        0, (s, t) => s + ((t['amount'] as num?)?.abs().toDouble() ?? 0));
    final filtered = _filter == 'all'
        ? items
        : items.where((t) => t['category'] == _filter).toList();

    return Scaffold(
      backgroundColor: kBg,
      floatingActionButton: FloatingActionButton(
        backgroundColor: kPrimary,
        onPressed: _addSpending,
        child: const Icon(Icons.add, color: Colors.white),
      ),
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
              const Text('Spending Tracker',
                  style: TextStyle(
                      fontSize: 20,
                      fontWeight: FontWeight.bold,
                      color: kTextDark)),
            ],
          ),
          const SizedBox(height: 12),
          InkWell(
            onTap: () => hostNavigate('/extensions'),
            borderRadius: BorderRadius.circular(14),
            child: Container(
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                  color: kCard, borderRadius: BorderRadius.circular(14)),
              child: const Row(
                children: [
                  Icon(Icons.account_balance_wallet_outlined,
                      color: kPrimary),
                  SizedBox(width: 12),
                  Expanded(
                      child: Text('Budgets & recurring',
                          style: TextStyle(
                              color: kTextDark,
                              fontWeight: FontWeight.bold,
                              fontSize: 14))),
                  Icon(Icons.chevron_right, color: kTextMuted),
                ],
              ),
            ),
          ),
          const SizedBox(height: 12),
          Container(
            padding: const EdgeInsets.all(20),
            decoration: BoxDecoration(
                color: kCard, borderRadius: BorderRadius.circular(16)),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text('Total spending',
                    style: TextStyle(color: kTextMuted, fontSize: 13)),
                const SizedBox(height: 6),
                Text('\$${_fmt(total)}',
                    style: const TextStyle(
                        color: kPrimary,
                        fontSize: 32,
                        fontWeight: FontWeight.bold)),
                const SizedBox(height: 4),
                Text('${items.length} transactions',
                    style:
                        const TextStyle(color: kTextMuted, fontSize: 12)),
              ],
            ),
          ),
          const SizedBox(height: 16),
          if (byCat.isNotEmpty) ...[
            const Text('By category',
                style: TextStyle(
                    color: kTextDark,
                    fontWeight: FontWeight.bold,
                    fontSize: 15)),
            const SizedBox(height: 8),
            ...byCat.entries.map((e) {
              final pct = total > 0 ? e.value / total : 0.0;
              final color = _catColor(e.key);
              return Container(
                margin: const EdgeInsets.only(bottom: 8),
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                    color: kCard, borderRadius: BorderRadius.circular(12)),
                child: Column(
                  children: [
                    Row(
                      children: [
                        Icon(_catIcon(e.key), color: color, size: 20),
                        const SizedBox(width: 10),
                        Expanded(
                            child: Text(_labelFor(e.key),
                                style: const TextStyle(
                                    color: kTextDark,
                                    fontWeight: FontWeight.w600))),
                        Text('\$${_fmt(e.value)}',
                            style: const TextStyle(
                                color: kTextDark,
                                fontWeight: FontWeight.bold)),
                      ],
                    ),
                    const SizedBox(height: 6),
                    ClipRRect(
                      borderRadius: BorderRadius.circular(4),
                      child: LinearProgressIndicator(
                        value: pct,
                        minHeight: 6,
                        backgroundColor: kBg,
                        valueColor: AlwaysStoppedAnimation(color),
                      ),
                    ),
                  ],
                ),
              );
            }),
            const SizedBox(height: 16),
          ],
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              children: [
                _chip('all', 'All'),
                ...kCategories.map((c) => _chip(c['key']!, c['label']!)),
              ],
            ),
          ),
          const SizedBox(height: 12),
          if (filtered.isEmpty)
            const Padding(
              padding: EdgeInsets.all(40),
              child: Column(
                children: [
                  Icon(Icons.receipt_long_outlined,
                      color: kTextMuted, size: 48),
                  SizedBox(height: 12),
                  Text('No spending recorded yet',
                      style: TextStyle(color: kTextMuted, fontSize: 14)),
                ],
              ),
            )
          else
            ...filtered.map((t) => Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: Card(
                    color: kCard,
                    child: ListTile(
                      leading: CircleAvatar(
                        backgroundColor: kPrimary.withValues(alpha: 0.15),
                        child: const Icon(Icons.arrow_upward, color: kPrimary),
                      ),
                      title: Text(t['title'] as String? ?? '',
                          style: const TextStyle(
                              fontWeight: FontWeight.w600, color: kTextDark)),
                      subtitle: Text(
                          '${t['date']} • ${_labelFor(t['category'] as String? ?? 'other')}',
                          style: const TextStyle(
                              color: kTextMuted, fontSize: 12)),
                      trailing: Text(
                          '-\$${((t['amount'] as num?) ?? 0).abs().toStringAsFixed(2)}',
                          style: const TextStyle(
                              fontWeight: FontWeight.bold, color: kPrimary)),
                    ),
                  ),
                )),
        ],
      ),
    );
  }

  Widget _chip(String key, String label) {
    final selected = _filter == key;
    return Padding(
      padding: const EdgeInsets.only(right: 8),
      child: ChoiceChip(
        label: Text(label,
            style: TextStyle(
                color: selected ? Colors.white : kTextDark, fontSize: 12)),
        selected: selected,
        selectedColor: kPrimary,
        backgroundColor: kCard,
        onSelected: (_) => setState(() => _filter = key),
      ),
    );
  }
}
