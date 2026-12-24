// Add spending, the quick-entry screen rebuilt as an extension.
//
// This UI was formerly the app's built-in Add Spending screen and now
// lives only here, in interpreted Dart, wired to the real ledger through
// the host's `transactions` surface: each saved item is written with
// `hostAddTransaction` (so balances, round-ups and the no-spend streak stay
// consistent). The receipt scanner is native, so it opens through
// `hostNavigate`.
//
// AppTheme is not bridged, so the app colors are inlined as constants.

import 'package:flutter/material.dart';

import 'ext_api.dart';

void main() {}

Widget build(BuildContext context) => const AddSpendingScreen();

// The app's theme colors (lib/theme/app_theme.dart), inlined. AppTheme is
// not available to extensions.
const Color kPrimary = Color(0xFF9333EA);
const Color kBg = Color(0xFF000000);
const Color kCard = Color(0xFF1A1025);
const Color kTextDark = Color(0xFFF2F2F7);
const Color kTextMuted = Color(0xFF98989D);
const Color kWarning = Color(0xFFFF9500);

const List<String> _catKeys = [
  'food', 'groceries', 'transport', 'bills',
  'shopping', 'entertainment', 'health', 'other',
];
const Map<String, String> _catLabels = {
  'food': 'Food & Dining',
  'groceries': 'Groceries',
  'transport': 'Transport',
  'bills': 'Bills & Utilities',
  'shopping': 'Shopping',
  'entertainment': 'Entertainment',
  'health': 'Health',
  'other': 'Other',
};

class AddSpendingScreen extends StatefulWidget {
  const AddSpendingScreen({super.key});

  @override
  State<AddSpendingScreen> createState() => _AddSpendingScreenState();
}

class _AddSpendingScreenState extends State<AddSpendingScreen> {
  bool _bulk = false;
  final List<_Item> _items = [_Item()];
  bool _saving = false;

  Future<void> _save() async {
    final valid = _items
        .where((i) =>
            i.titleCtrl.text.trim().isNotEmpty &&
            double.tryParse(i.amountCtrl.text) != null)
        .toList();
    if (valid.isEmpty) {
      _toast('Enter at least one item with amount');
      return;
    }
    setState(() => _saving = true);
    var saved = 0;
    for (final i in valid) {
      try {
        await hostAddTransaction(
          title: i.titleCtrl.text.trim(),
          amount: -double.parse(i.amountCtrl.text),
          category: i.category,
        );
        saved++;
      } catch (e) {
        _toast(e.toString().replaceFirst('Exception: ', ''));
        break;
      }
    }
    if (!mounted) return;
    setState(() => _saving = false);
    if (saved == 0) return;
    _toast('$saved item(s) added');
    Navigator.pop(context);
  }

  void _toast(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(message)));
  }

  @override
  void dispose() {
    for (final i in _items) {
      i.titleCtrl.dispose();
      i.amountCtrl.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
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
              const Text('Add Spending',
                  style: TextStyle(
                      fontSize: 20,
                      fontWeight: FontWeight.bold,
                      color: kTextDark)),
            ],
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                child: ChoiceChip(
                  label: const Text('Single item'),
                  selected: !_bulk,
                  selectedColor: kPrimary,
                  onSelected: (_) => setState(() => _bulk = false),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: ChoiceChip(
                  label: const Text('Bulk entry'),
                  selected: _bulk,
                  selectedColor: kPrimary,
                  onSelected: (_) => setState(() => _bulk = true),
                ),
              ),
            ],
          ),
          const SizedBox(height: 16),
          ..._items.asMap().entries.map((entry) {
            final idx = entry.key;
            final item = entry.value;
            return Container(
              margin: const EdgeInsets.only(bottom: 12),
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                  color: kCard, borderRadius: BorderRadius.circular(12)),
              child: Column(
                children: [
                  TextField(
                    controller: item.titleCtrl,
                    style: const TextStyle(color: kTextDark),
                    decoration: const InputDecoration(
                        labelText: 'Item name',
                        labelStyle: TextStyle(color: kTextMuted)),
                  ),
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      Expanded(
                        child: TextField(
                          controller: item.amountCtrl,
                          keyboardType: const TextInputType.numberWithOptions(
                              decimal: true),
                          style: const TextStyle(color: kTextDark),
                          decoration: const InputDecoration(
                              labelText: 'Amount',
                              prefixText: '\$ ',
                              labelStyle: TextStyle(color: kTextMuted)),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: DropdownButton<String>(
                          value: item.category,
                          isExpanded: true,
                          dropdownColor: kCard,
                          style: const TextStyle(color: kTextDark),
                          items: _catKeys
                              .map((k) => DropdownMenuItem(
                                  value: k, child: Text(_catLabels[k]!)))
                              .toList(),
                          onChanged: (v) =>
                              setState(() => item.category = v ?? 'other'),
                        ),
                      ),
                    ],
                  ),
                  if (_bulk && _items.length > 1)
                    Align(
                      alignment: Alignment.centerRight,
                      child: TextButton(
                        onPressed: () {
                          item.titleCtrl.dispose();
                          item.amountCtrl.dispose();
                          setState(() => _items.removeAt(idx));
                        },
                        child: const Text('Remove',
                            style: TextStyle(color: Colors.redAccent)),
                      ),
                    ),
                ],
              ),
            );
          }),
          if (_bulk)
            TextButton.icon(
              onPressed: () => setState(() => _items.add(_Item())),
              icon: const Icon(Icons.add, color: kPrimary),
              label: const Text('Add another item',
                  style: TextStyle(color: kPrimary)),
            ),
          const SizedBox(height: 16),
          SizedBox(
            width: double.infinity,
            child: ElevatedButton(
              onPressed: _saving ? null : _save,
              child: _saving
                  ? const SizedBox(
                      height: 20,
                      width: 20,
                      child: CircularProgressIndicator(
                          strokeWidth: 2, color: Colors.white))
                  : const Text('Save'),
            ),
          ),
          const SizedBox(height: 8),
          TextButton(
            onPressed: () => hostNavigate('/scan-receipt'),
            child: const Text('Or scan a receipt',
                style: TextStyle(color: kTextMuted)),
          ),
        ],
      ),
    );
  }
}

class _Item {
  final titleCtrl = TextEditingController();
  final amountCtrl = TextEditingController();
  String category = 'other';
}
