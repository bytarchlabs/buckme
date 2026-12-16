import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:buckme_savings/theme/app_theme.dart';
import 'package:buckme_savings/data/app_data.dart';
import 'package:buckme_savings/models/transaction.dart';
import 'package:buckme_savings/widgets/app_toast.dart';

const List<String> _catKeys = ['food', 'groceries', 'transport', 'bills', 'shopping', 'entertainment', 'health', 'other'];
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

  String _today() {
    final now = DateTime.now();
    const months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
    return '${months[now.month - 1]} ${now.day}';
  }

  Future<void> _save() async {
    final valid = _items.where((i) => i.titleCtrl.text.trim().isNotEmpty && double.tryParse(i.amountCtrl.text) != null).toList();
    if (valid.isEmpty) {
      AppToast.error(context, 'Enter at least one item with amount');
      return;
    }
    setState(() => _saving = true);
    final data = context.read<AppData>();
    for (final i in valid) {
      await data.addTransaction(Tx(
        title: i.titleCtrl.text.trim(),
        amount: double.parse(i.amountCtrl.text),
        date: _today(),
        positive: false,
        category: i.category,
      ));
    }
    if (!mounted) return;
    AppToast.success(context, '${valid.length} item(s) added');
    Navigator.pop(context);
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
              const Text('Add Spending', style: TextStyle(fontSize: 20, fontWeight: FontWeight.bold, color: AppTheme.textDark)),
            ],
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                child: ChoiceChip(
                  label: const Text('Single item'),
                  selected: !_bulk,
                  selectedColor: AppTheme.primary,
                  onSelected: (_) => setState(() => _bulk = false),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: ChoiceChip(
                  label: const Text('Bulk entry'),
                  selected: _bulk,
                  selectedColor: AppTheme.primary,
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
              decoration: BoxDecoration(color: AppTheme.card, borderRadius: BorderRadius.circular(12)),
              child: Column(
                children: [
                  TextField(
                    controller: item.titleCtrl,
                    style: const TextStyle(color: AppTheme.textDark),
                    decoration: const InputDecoration(labelText: 'Item name', labelStyle: TextStyle(color: AppTheme.textMuted)),
                  ),
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      Expanded(
                        child: TextField(
                          controller: item.amountCtrl,
                          keyboardType: const TextInputType.numberWithOptions(decimal: true),
                          style: const TextStyle(color: AppTheme.textDark),
                          decoration: const InputDecoration(labelText: 'Amount', prefixText: '\$ ', labelStyle: TextStyle(color: AppTheme.textMuted)),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: DropdownButtonFormField<String>(
                          value: item.category,
                          dropdownColor: AppTheme.card,
                          style: const TextStyle(color: AppTheme.textDark),
                          decoration: const InputDecoration(labelText: 'Category', labelStyle: TextStyle(color: AppTheme.textMuted)),
                          items: _catKeys.map((k) => DropdownMenuItem(value: k, child: Text(_catLabels[k]!))).toList(),
                          onChanged: (v) => setState(() => item.category = v ?? 'other'),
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
                        child: const Text('Remove', style: TextStyle(color: Colors.redAccent)),
                      ),
                    ),
                ],
              ),
            );
          }),
          if (_bulk)
            TextButton.icon(
              onPressed: () => setState(() => _items.add(_Item())),
              icon: const Icon(Icons.add, color: AppTheme.primary),
              label: const Text('Add another item', style: TextStyle(color: AppTheme.primary)),
            ),
          const SizedBox(height: 16),
          SizedBox(
            width: double.infinity,
            child: ElevatedButton(
              onPressed: _saving ? null : _save,
              child: _saving ? const SizedBox(height: 20, width: 20, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white)) : const Text('Save'),
            ),
          ),
          const SizedBox(height: 8),
          TextButton(
            onPressed: () => Navigator.pushNamed(context, '/scan-receipt'),
            child: const Text('Or scan a receipt', style: TextStyle(color: AppTheme.textMuted)),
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
