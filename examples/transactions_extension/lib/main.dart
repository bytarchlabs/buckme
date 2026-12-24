// Transactions, the ledger list rebuilt as an extension.
//
// This UI was formerly the app's built-in Transactions screen and now
// lives only here, in interpreted Dart, wired to the real ledger through
// the host's `transactions` surface: rows are read with
// `hostRecentTransactions` and a new row is written with
// `hostAddTransaction` (which also feeds the no-spend streak and the feed).
//
// AppTheme is not bridged, so the app colors are inlined as constants.

import 'package:flutter/material.dart';

import 'ext_api.dart';

void main() {}

Widget build(BuildContext context) => const TransactionsScreen();

// The app's theme colors (lib/theme/app_theme.dart), inlined. AppTheme is
// not available to extensions.
const Color kPrimary = Color(0xFF9333EA);
const Color kBg = Color(0xFF000000);
const Color kCard = Color(0xFF1A1025);
const Color kTextDark = Color(0xFFF2F2F7);
const Color kTextMuted = Color(0xFF98989D);
const Color kSavings = Color(0xFF34C759);

class TransactionsScreen extends StatefulWidget {
  const TransactionsScreen({super.key});

  @override
  State<TransactionsScreen> createState() => _TransactionsScreenState();
}

class _TransactionsScreenState extends State<TransactionsScreen> {
  List<Map<String, dynamic>> _items = [];

  @override
  void initState() {
    super.initState();
    _reload();
  }

  void _reload() {
    try {
      setState(() => _items = hostRecentTransactions(limit: 100));
    } catch (_) {}
  }

  Future<void> _add() async {
    final title = TextEditingController();
    final amount = TextEditingController();
    final category = TextEditingController(text: 'other');
    var isSpend = true;
    String? error;
    final result = await showDialog<Map<String, dynamic>>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setLocal) => AlertDialog(
          backgroundColor: kCard,
          title: const Text('Add a transaction',
              style: TextStyle(fontSize: 17, fontWeight: FontWeight.bold)),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                TextField(
                  controller: title,
                  autofocus: true,
                  textCapitalization: TextCapitalization.sentences,
                  decoration: const InputDecoration(
                    labelText: 'What was it?',
                    hintText: 'e.g. Groceries',
                  ),
                ),
                TextField(
                  controller: amount,
                  keyboardType: const TextInputType.numberWithOptions(
                      decimal: true),
                  decoration: const InputDecoration(
                    labelText: 'Amount',
                    prefixText: '\$ ',
                  ),
                ),
                TextField(
                  controller: category,
                  textCapitalization: TextCapitalization.words,
                  decoration: const InputDecoration(
                    labelText: 'Category (optional)',
                    hintText: 'e.g. food',
                  ),
                ),
                const SizedBox(height: 8),
                Row(
                  children: [
                    ChoiceChip(
                      label: Text('Spent',
                          style: TextStyle(
                              fontSize: 11,
                              color: isSpend ? Colors.white : kTextDark)),
                      selected: isSpend,
                      selectedColor: kPrimary,
                      backgroundColor: kBg,
                      side: BorderSide.none,
                      onSelected: (_) => setLocal(() => isSpend = true),
                    ),
                    const SizedBox(width: 6),
                    ChoiceChip(
                      label: Text('Received',
                          style: TextStyle(
                              fontSize: 11,
                              color: !isSpend ? Colors.white : kTextDark)),
                      selected: !isSpend,
                      selectedColor: kSavings,
                      backgroundColor: kBg,
                      side: BorderSide.none,
                      onSelected: (_) => setLocal(() => isSpend = false),
                    ),
                  ],
                ),
                if (error != null)
                  Padding(
                    padding: const EdgeInsets.only(top: 8),
                    child: Text(error!,
                        style: const TextStyle(color: kPrimary, fontSize: 12)),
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
                final a =
                    double.tryParse(amount.text.trim().replaceAll(',', '.'));
                if (t.isEmpty) {
                  setLocal(() => error = 'Name the transaction');
                  return;
                }
                if (a == null || a == 0) {
                  setLocal(() => error = 'Enter an amount');
                  return;
                }
                Navigator.pop(ctx, {
                  'title': t,
                  'amount': isSpend ? -a.abs() : a.abs(),
                  'category': category.text.trim(),
                });
              },
              child: const Text('Add'),
            ),
          ],
        ),
      ),
    );
    title.dispose();
    amount.dispose();
    category.dispose();
    if (result == null || !mounted) return;
    try {
      await hostAddTransaction(
        title: result['title'] as String,
        amount: result['amount'] as double,
        category: result['category'] as String,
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
        .showSnackBar(const SnackBar(content: Text('Transaction added')));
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
                const SizedBox(width: 4),
                const Expanded(
                  child: Text('Transactions',
                      style: TextStyle(
                          fontSize: 20,
                          fontWeight: FontWeight.bold,
                          color: kTextDark)),
                ),
                FilledButton.icon(
                  onPressed: _add,
                  style: FilledButton.styleFrom(
                    backgroundColor: kPrimary,
                    foregroundColor: Colors.white,
                    padding: const EdgeInsets.symmetric(horizontal: 12),
                    minimumSize: const Size(0, 36),
                  ),
                  icon: const Icon(Icons.add, size: 15),
                  label: const Text('Add', style: TextStyle(fontSize: 12)),
                ),
              ],
            ),
            const SizedBox(height: 12),
            if (_items.isEmpty)
              const Padding(
                padding: EdgeInsets.all(40),
                child: Column(
                  children: [
                    Icon(Icons.receipt_long_outlined,
                        color: kTextMuted, size: 48),
                    SizedBox(height: 12),
                    Text('No transactions yet',
                        style:
                            TextStyle(color: kTextMuted, fontSize: 14)),
                  ],
                ),
              )
            else
              ..._items.map(_tile),
          ],
        ),
      ),
    );
  }

  Widget _tile(Map<String, dynamic> t) {
    final positive = t['positive'] == true;
    final category = t['category'] as String? ?? '';
    final amount = (t['amount'] as num?)?.toDouble() ?? 0;
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Card(
        color: kCard,
        child: ListTile(
          leading: CircleAvatar(
            backgroundColor: (positive ? kSavings : kPrimary)
                .withValues(alpha: 0.15),
            child: Icon(
              positive ? Icons.arrow_downward : Icons.arrow_upward,
              color: positive ? kSavings : kPrimary,
            ),
          ),
          title: Text(t['title'] as String? ?? '',
              style: const TextStyle(
                  fontWeight: FontWeight.w600, color: kTextDark)),
          subtitle: Text(
            category == 'checking' || category == 'savings'
                ? '${t['date']} • ${category == 'checking' ? 'Checking' : 'Family Savings'}'
                : (category.isEmpty ? '${t['date']}' : '${t['date']} • $category'),
            style: const TextStyle(color: kTextMuted),
          ),
          trailing: Text(
            '${positive ? '+' : ''}\$${amount.toStringAsFixed(2)}',
            style: TextStyle(
              fontWeight: FontWeight.bold,
              color: positive ? kSavings : kPrimary,
            ),
          ),
        ),
      ),
    );
  }
}
