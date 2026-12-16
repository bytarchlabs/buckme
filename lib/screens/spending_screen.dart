import 'package:flutter/material.dart';
import 'package:buckme_savings/theme/app_theme.dart';
import 'package:buckme_savings/storage/user_prefs.dart';
import 'package:buckme_savings/models/transaction.dart';

const List<Map<String, dynamic>> _categories = [
  {'key': 'food', 'label': 'Food & Dining', 'icon': Icons.restaurant, 'color': Color(0xFFFF9500)},
  {'key': 'groceries', 'label': 'Groceries', 'icon': Icons.shopping_cart, 'color': Color(0xFF34C759)},
  {'key': 'transport', 'label': 'Transport', 'icon': Icons.directions_car, 'color': Color(0xFF007AFF)},
  {'key': 'bills', 'label': 'Bills & Utilities', 'icon': Icons.receipt, 'color': Color(0xFFAF52DE)},
  {'key': 'shopping', 'label': 'Shopping', 'icon': Icons.shopping_bag, 'color': Color(0xFFFF2D55)},
  {'key': 'entertainment', 'label': 'Entertainment', 'icon': Icons.movie, 'color': Color(0xFF5856D6)},
  {'key': 'health', 'label': 'Health', 'icon': Icons.favorite, 'color': Color(0xFFFF3B30)},
  {'key': 'other', 'label': 'Other', 'icon': Icons.category, 'color': Color(0xFF8E8E93)},
];

class SpendingScreen extends StatefulWidget {
  const SpendingScreen({super.key});

  @override
  State<SpendingScreen> createState() => _SpendingScreenState();
}

class _SpendingScreenState extends State<SpendingScreen> {
  List<Tx> _items = [];
  bool _loading = true;
  String _filter = 'all';

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final items = await UserPrefs.getTransactions();
    if (mounted) setState(() {
      _items = items.where((t) => !t.positive).toList();
      _loading = false;
    });
  }

  Map<String, double> get _byCategory {
    final map = <String, double>{};
    for (final t in _items) {
      final c = t.category.isEmpty ? 'other' : t.category;
      map[c] = (map[c] ?? 0) + t.amount.abs();
    }
    return map;
  }

  double get _total => _items.fold(0.0, (s, t) => s + t.amount.abs());

  List<Tx> get _filtered {
    if (_filter == 'all') return _items;
    return _items.where((t) => t.category == _filter).toList();
  }

  @override
  Widget build(BuildContext context) {
    final byCat = _byCategory;
    return Scaffold(
      backgroundColor: AppTheme.bg,
      floatingActionButton: FloatingActionButton(
        backgroundColor: AppTheme.primary,
        onPressed: () async {
          await Navigator.pushNamed(context, '/add-spending');
          if (mounted) _load();
        },
        child: const Icon(Icons.add, color: Colors.white),
      ),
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
              const Text('Spending Tracker', style: TextStyle(fontSize: 20, fontWeight: FontWeight.bold, color: AppTheme.textDark)),
            ],
          ),
          const SizedBox(height: 12),
          // Total
          Container(
            padding: const EdgeInsets.all(20),
            decoration: BoxDecoration(color: AppTheme.card, borderRadius: BorderRadius.circular(16)),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text('Total spending', style: TextStyle(color: AppTheme.textMuted, fontSize: 13)),
                const SizedBox(height: 6),
                Text('\$${_fmt(_total)}', style: const TextStyle(color: AppTheme.primary, fontSize: 32, fontWeight: FontWeight.bold)),
                const SizedBox(height: 4),
                Text('${_items.length} transactions', style: const TextStyle(color: AppTheme.textMuted, fontSize: 12)),
              ],
            ),
          ),
          const SizedBox(height: 16),
          // Category breakdown
          if (byCat.isNotEmpty) ...[
            const Text('By category', style: TextStyle(color: AppTheme.textDark, fontWeight: FontWeight.bold, fontSize: 15)),
            const SizedBox(height: 8),
            ...byCat.entries.map((e) {
              final cat = _categories.firstWhere((c) => c['key'] == e.key, orElse: () => _categories.last);
              final pct = _total > 0 ? e.value / _total : 0.0;
              return Container(
                margin: const EdgeInsets.only(bottom: 8),
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(color: AppTheme.card, borderRadius: BorderRadius.circular(12)),
                child: Column(
                  children: [
                    Row(
                      children: [
                        Icon(cat['icon'] as IconData, color: cat['color'] as Color, size: 20),
                        const SizedBox(width: 10),
                        Expanded(child: Text(cat['label'] as String, style: const TextStyle(color: AppTheme.textDark, fontWeight: FontWeight.w600))),
                        Text('\$${_fmt(e.value)}', style: const TextStyle(color: AppTheme.textDark, fontWeight: FontWeight.bold)),
                      ],
                    ),
                    const SizedBox(height: 6),
                    ClipRRect(
                      borderRadius: BorderRadius.circular(4),
                      child: LinearProgressIndicator(
                        value: pct,
                        minHeight: 6,
                        backgroundColor: AppTheme.bg,
                        valueColor: AlwaysStoppedAnimation(cat['color'] as Color),
                      ),
                    ),
                  ],
                ),
              );
            }),
            const SizedBox(height: 16),
          ],
          // Filter chips
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              children: [
                _chip('all', 'All'),
                ..._categories.map((c) => _chip(c['key'] as String, c['label'] as String)),
              ],
            ),
          ),
          const SizedBox(height: 12),
          if (_loading)
            const Center(child: CircularProgressIndicator())
          else if (_filtered.isEmpty)
            Padding(
              padding: const EdgeInsets.all(40),
              child: Column(
                children: const [
                  Icon(Icons.receipt_long_outlined, color: AppTheme.textMuted, size: 48),
                  SizedBox(height: 12),
                  Text('No spending recorded yet', style: TextStyle(color: AppTheme.textMuted, fontSize: 14)),
                ],
              ),
            )
          else
            ..._filtered.map((t) => Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: Card(
                    color: AppTheme.card,
                    child: ListTile(
                      leading: CircleAvatar(
                        backgroundColor: AppTheme.primary.withValues(alpha: 0.15),
                        child: Icon(Icons.arrow_upward, color: AppTheme.primary),
                      ),
                      title: Text(t.title, style: const TextStyle(fontWeight: FontWeight.w600, color: AppTheme.textDark)),
                      subtitle: Text('${t.date} • ${_labelFor(t.category)}', style: const TextStyle(color: AppTheme.textMuted, fontSize: 12)),
                      trailing: Text('-\$${t.amount.abs().toStringAsFixed(2)}', style: const TextStyle(fontWeight: FontWeight.bold, color: AppTheme.primary)),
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
        label: Text(label, style: TextStyle(color: selected ? Colors.white : AppTheme.textDark, fontSize: 12)),
        selected: selected,
        selectedColor: AppTheme.primary,
        backgroundColor: AppTheme.card,
        onSelected: (_) => setState(() => _filter = key),
      ),
    );
  }

  String _labelFor(String key) {
    final cat = _categories.firstWhere((c) => c['key'] == key, orElse: () => _categories.last);
    return cat['label'] as String;
  }
}

String _fmt(double v) {
  if (v >= 1000) {
    return v.toStringAsFixed(0).replaceAllMapped(RegExp(r'(\d{1,3})(?=(\d{3})+(?!\d))'), (m) => '${m[1]},');
  }
  return v.toStringAsFixed(2);
}