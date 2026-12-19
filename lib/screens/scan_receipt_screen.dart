import 'dart:io';
import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:path_provider/path_provider.dart';
import 'package:provider/provider.dart';
import 'package:buckme_savings/theme/app_theme.dart';
import 'package:buckme_savings/data/app_data.dart';
import 'package:buckme_savings/services/receipt_ocr.dart';
import 'package:buckme_savings/services/receipt_store.dart';
import 'package:buckme_savings/services/receipt_parse.dart';
import 'package:buckme_savings/services/model_manager.dart';
import 'package:buckme_savings/services/ai_service.dart';
import 'package:buckme_savings/widgets/app_toast.dart';

class ScanReceiptScreen extends StatefulWidget {
  const ScanReceiptScreen({super.key});

  @override
  State<ScanReceiptScreen> createState() => _ScanReceiptScreenState();
}

class _ScanReceiptScreenState extends State<ScanReceiptScreen> {
  final _picker = ImagePicker();
  String? _imagePath;
  String _ocrText = '';
  bool _scanning = false;
  bool _isExpense = true;
  String _category = 'other';
  bool _usedVision = false;

  // Editable extraction result (from Mirage vision or OCR fallback).
  ReceiptScan? _scan;
  final Set<int> _selectedItems = {};
  final TextEditingController _amountCtrl = TextEditingController();
  final TextEditingController _merchantCtrl = TextEditingController();
  String? _merchant;
  double? _totalOverride; // user-edited total (manual override)

  // Vision model download state (for the inline CTA).
  bool _mirageReady = false;
  bool _downloadingMirage = false;
  double _downloadProgress = 0;

  @override
  void initState() {
    super.initState();
    _refreshMirageState();
  }

  @override
  void dispose() {
    _amountCtrl.dispose();
    _merchantCtrl.dispose();
    super.dispose();
  }

  Future<void> _refreshMirageState() async {
    final ready = await AiService.onDeviceReady(CactusModel.mirage);
    if (!mounted) return;
    setState(() => _mirageReady = ready);
  }

  Future<void> _downloadMirage() async {
    if (_downloadingMirage) return;
    setState(() {
      _downloadingMirage = true;
      _downloadProgress = 0;
    });
    final ok = await ModelManager.instance.ensureModel(
      CactusModel.mirage,
      onProgress: (p) {
        if (!mounted) return;
        setState(() => _downloadProgress = p);
      },
    );
    if (!mounted) return;
    setState(() {
      _downloadingMirage = false;
      _mirageReady = ok;
    });
    if (ok) {
      AppToast.success(context, 'Mirage vision model ready');
    } else {
      AppToast.warning(context, 'Download failed. Check your connection and retry.');
    }
  }

  Future<void> _pick(ImageSource source) async {
    final file = await _picker.pickImage(source: source, imageQuality: 90);
    if (file == null) return;
    setState(() {
      _imagePath = file.path;
      _ocrText = '';
      _scan = null;
      _selectedItems.clear();
      _amountCtrl.clear();
      _totalOverride = null;
      _merchant = null;
      _usedVision = false;
      _scanning = true;
    });

    try {
      String text = '';
      var usedVision = false;

      // Vision-first: Mirage reads the receipt image directly when installed.
      if (await AiService.onDeviceReady(CactusModel.mirage)) {
        try {
          final raw = await ModelManager.instance.extractReceipt(file.path);
          text = raw ?? '';
          if (text.trim().isNotEmpty) usedVision = true;
        } catch (_) {
          text = '';
        }
      }

      // Fallback to on-device MLKit OCR if Mirage isn't ready or returned
      // nothing.
      if (text.trim().isEmpty) {
        try {
          text = await recognizeReceiptText(file.path);
        } catch (_) {}
      }

      final rawLines = text.split('\n');
      final scan = parseReceiptLines(rawLines, rawText: text);
      if (!mounted) return;

      setState(() {
        _ocrText = text;
        _usedVision = usedVision;
        _scan = scan;
        _merchant = scan.merchant;
        _merchantCtrl.text = scan.merchant ?? '';
        _category = guessReceiptCategory(scan.lines);
        _selectedItems
          ..clear()
          ..addAll(List.generate(scan.items.length, (i) => i));
        _totalOverride = scan.total;
        _scanning = false;
      });
      _syncAmountFromSelection();
      if ((scan.total ?? 0) <= 0) {
        AppToast.info(context, 'Could not find a total. Enter it manually.');
      }
    } catch (e) {
      if (!mounted) return;
      setState(() => _scanning = false);
      AppToast.error(context, 'Scan failed: $e');
    }
  }

  double _selectedSum() {
    final scan = _scan;
    if (scan == null) return 0;
    var sum = 0.0;
    for (var i = 0; i < scan.items.length; i++) {
      if (_selectedItems.contains(i)) sum += scan.items[i].price;
    }
    return sum;
  }

  /// Keeps the amount field in sync with the ticked items. If the user
  /// hand-edited the total, we respect it until they toggle an item again.
  void _syncAmountFromSelection() {
    final sum = _selectedSum();
    if (sum > 0) {
      _totalOverride = double.parse(sum.toStringAsFixed(2));
      _amountCtrl.text = _totalOverride!.toStringAsFixed(2);
    } else if (_totalOverride != null) {
      _amountCtrl.text = _totalOverride!.toStringAsFixed(2);
    }
  }

  void _toggleItem(int i) {
    setState(() {
      if (_selectedItems.contains(i)) {
        _selectedItems.remove(i);
      } else {
        _selectedItems.add(i);
      }
      _syncAmountFromSelection();
    });
  }

  void _selectAll(bool select) {
    final scan = _scan;
    if (scan == null) return;
    setState(() {
      _selectedItems.clear();
      if (select) {
        _selectedItems.addAll(List.generate(scan.items.length, (i) => i));
      }
      _syncAmountFromSelection();
    });
  }

  Future<void> _editItem(int i) async {
    final scan = _scan;
    if (scan == null) return;
    final item = scan.items[i];
    final nameCtrl = TextEditingController(text: item.name);
    final priceCtrl = TextEditingController(text: item.price.toStringAsFixed(2));
    final result = await showDialog<List<String>>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: AppTheme.card,
        title: const Text('Edit item', style: TextStyle(color: AppTheme.textDark, fontSize: 17)),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: nameCtrl,
              style: const TextStyle(color: AppTheme.textDark),
              decoration: const InputDecoration(labelText: 'Name'),
            ),
            TextField(
              controller: priceCtrl,
              keyboardType: const TextInputType.numberWithOptions(decimal: true),
              style: const TextStyle(color: AppTheme.textDark),
              decoration: const InputDecoration(labelText: 'Price', prefixText: '\$ '),
            ),
          ],
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
          TextButton(
            onPressed: () => Navigator.pop(ctx, [nameCtrl.text.trim(), priceCtrl.text.trim()]),
            child: const Text('Save'),
          ),
        ],
      ),
    );
    if (result == null) return;
    final newPrice = double.tryParse(result[1].replaceAll(RegExp(r'[^0-9.]'), ''));
    final updated = item.copyWith(
      name: result[0].isEmpty ? item.name : result[0],
      price: (newPrice != null && newPrice >= 0) ? newPrice : item.price,
    );
    final newItems = List<ReceiptItem>.from(scan.items)..[i] = updated;
    setState(() {
      _scan = ReceiptScan(
        rawText: scan.rawText,
        lines: scan.lines,
        merchant: scan.merchant,
        total: scan.total,
        date: scan.date,
        category: scan.category,
        items: newItems,
      );
      _syncAmountFromSelection();
    });
  }

  Future<void> _confirm() async {
    final amount = double.tryParse(_amountCtrl.text.replaceAll(RegExp(r'[^0-9.]'), ''));
    if (amount == null || amount <= 0) {
      AppToast.error(context, 'Enter a valid amount');
      return;
    }
    final data = context.read<AppData>();
    final checking = data.checkingBalance;
    final newBalance = _isExpense ? checking - amount : checking + amount;
    await data.setCheckingBalance(
      newBalance,
      title: _isExpense ? 'Receipt expense' : 'Receipt income',
    );

    // Archive the receipt: copy the image to permanent storage so the
    // thumbnail survives after image_picker's temporary cache is cleared.
    if (_imagePath != null) {
      try {
        final dir = await getApplicationDocumentsDirectory();
        final target = '${dir.path}${Platform.pathSeparator}receipt_${DateTime.now().millisecondsSinceEpoch}.jpg';
        final saved = await File(_imagePath!).copy(target);
        await ReceiptStore.instance.add(Receipt(
          id: DateTime.now().microsecondsSinceEpoch.toString(),
          imagePath: saved.path,
          amount: amount,
          merchant: _merchant?.trim().isNotEmpty == true ? _merchant!.trim() : _guessMerchant(),
          category: _category,
          scannedAt: DateTime.now(),
          expense: _isExpense,
        ));
      } catch (_) {
        // Archiving is best-effort; the balance update already succeeded.
      }
    }

    if (!mounted) return;
    AppToast.success(context, 'Checking balance updated');
    Navigator.pop(context);
  }

  String _guessMerchant() {
    for (final line in _ocrText.split('\n')) {
      final l = line.trim();
      if (l.length >= 3 && l.length <= 40 && l == l.toUpperCase() && !l.contains(RegExp(r'\d'))) {
        return l
            .split(' ')
            .map((w) => w.isEmpty ? w : '${w[0]}${w.substring(1).toLowerCase()}')
            .join(' ');
      }
    }
    return 'Receipt';
  }

  @override
  Widget build(BuildContext context) {
    final scan = _scan;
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
              const Text('Scan Receipt', style: TextStyle(fontSize: 20, fontWeight: FontWeight.bold, color: AppTheme.textDark)),
              const Spacer(),
              if (_usedVision)
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                  decoration: BoxDecoration(
                    color: AppTheme.savings.withValues(alpha: 0.15),
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: const Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(Icons.visibility_outlined, size: 12, color: AppTheme.savings),
                      SizedBox(width: 4),
                      Text('Mirage vision', style: TextStyle(color: AppTheme.savings, fontSize: 10, fontWeight: FontWeight.w600)),
                    ],
                  ),
                ),
            ],
          ),
          const SizedBox(height: 12),
          if (!_mirageReady) _visionBanner(),
          Row(
            children: [
              Expanded(
                child: ElevatedButton.icon(
                  onPressed: _scanning ? null : () => _pick(ImageSource.camera),
                  icon: const Icon(Icons.camera_alt),
                  label: const Text('Camera'),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: ElevatedButton.icon(
                  onPressed: _scanning ? null : () => _pick(ImageSource.gallery),
                  icon: const Icon(Icons.photo_library),
                  label: const Text('Gallery'),
                ),
              ),
            ],
          ),
          const SizedBox(height: 16),
          if (_imagePath != null)
            ClipRRect(
              borderRadius: BorderRadius.circular(12),
              child: Image.file(File(_imagePath!), height: 220, fit: BoxFit.cover),
            ),
          const SizedBox(height: 16),
          if (_scanning)
            const Center(child: CircularProgressIndicator())
          else if (scan != null) ...[
            if (scan.items.isNotEmpty) _itemsCard(scan),
            const SizedBox(height: 12),
            _detailsCard(),
            const SizedBox(height: 12),
            ExpansionTile(
              title: const Text('Raw extracted text', style: TextStyle(color: AppTheme.textMuted, fontSize: 13)),
              children: [
                Padding(
                  padding: const EdgeInsets.all(8),
                  child: Text(_ocrText, style: const TextStyle(color: AppTheme.textMuted, fontSize: 11)),
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }

  Widget _visionBanner() {
    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: AppTheme.primary.withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: AppTheme.primary.withValues(alpha: 0.35)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Row(
            children: [
              Icon(Icons.auto_awesome, color: AppTheme.primary, size: 16),
              SizedBox(width: 8),
              Expanded(
                child: Text(
                  'Use the on-device Mirage vision model for better receipt reading.',
                  style: TextStyle(color: AppTheme.textDark, fontSize: 12),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          if (_downloadingMirage) ...[
            LinearProgressIndicator(
              value: _downloadProgress > 0 ? _downloadProgress : null,
              color: AppTheme.primary,
              backgroundColor: AppTheme.locked,
            ),
            const SizedBox(height: 6),
            Text(
              _downloadProgress > 0
                  ? 'Downloading ${(_downloadProgress * 100).toStringAsFixed(0)}%'
                  : 'Downloading…',
              style: const TextStyle(color: AppTheme.primary, fontSize: 11),
            ),
          ] else
            Row(
              children: [
                FilledButton.icon(
                  onPressed: _downloadMirage,
                  icon: const Icon(Icons.download, size: 16),
                  label: const Text('Download Mirage (31 MB)'),
                  style: FilledButton.styleFrom(
                    backgroundColor: AppTheme.primary,
                    foregroundColor: Colors.white,
                    padding: const EdgeInsets.symmetric(horizontal: 12),
                  ),
                ),
                const SizedBox(width: 8),
                TextButton(
                  onPressed: () => Navigator.pushNamed(context, '/models'),
                  child: const Text('Manage models', style: TextStyle(fontSize: 12)),
                ),
              ],
            ),
        ],
      ),
    );
  }

  Widget _itemsCard(ReceiptScan scan) {
    final allSelected = _selectedItems.length == scan.items.length;
    final sum = _selectedSum();
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(color: AppTheme.card, borderRadius: BorderRadius.circular(12)),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Text('Items detected', style: TextStyle(color: AppTheme.textMuted, fontSize: 12)),
              const Spacer(),
              TextButton(
                onPressed: () => _selectAll(!allSelected),
                style: TextButton.styleFrom(
                  minimumSize: const Size(0, 28),
                  padding: const EdgeInsets.symmetric(horizontal: 8),
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                ),
                child: Text(allSelected ? 'Deselect all' : 'Select all', style: const TextStyle(fontSize: 12)),
              ),
            ],
          ),
          const Text(
            'Tick the items you want included. Tap an item to fix its name or price.',
            style: TextStyle(color: AppTheme.textMuted, fontSize: 10),
          ),
          const SizedBox(height: 4),
          for (var i = 0; i < scan.items.length; i++)
            InkWell(
              onTap: () => _editItem(i),
              borderRadius: BorderRadius.circular(8),
              child: Row(
                children: [
                  Checkbox(
                    value: _selectedItems.contains(i),
                    activeColor: AppTheme.primary,
                    onChanged: (_) => _toggleItem(i),
                  ),
                  Expanded(
                    child: Text(
                      scan.items[i].name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: _selectedItems.contains(i) ? AppTheme.textDark : AppTheme.textMuted,
                        fontSize: 13,
                        decoration: _selectedItems.contains(i) ? null : TextDecoration.lineThrough,
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Text(
                    '\$${scan.items[i].price.toStringAsFixed(2)}',
                    style: TextStyle(
                      color: _selectedItems.contains(i) ? AppTheme.textDark : AppTheme.textMuted,
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const SizedBox(width: 4),
                  const Icon(Icons.edit_outlined, size: 13, color: AppTheme.textMuted),
                ],
              ),
            ),
          const Divider(height: 18, color: Color(0x1AFFFFFF)),
          Row(
            children: [
              Text(
                '${_selectedItems.length} of ${scan.items.length} selected',
                style: const TextStyle(color: AppTheme.textMuted, fontSize: 11),
              ),
              const Spacer(),
              Text(
                'Selected: \$${sum.toStringAsFixed(2)}',
                style: const TextStyle(color: AppTheme.savings, fontSize: 13, fontWeight: FontWeight.bold),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _detailsCard() {
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(color: AppTheme.card, borderRadius: BorderRadius.circular(12)),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text('Merchant', style: TextStyle(color: AppTheme.textMuted, fontSize: 12)),
          const SizedBox(height: 4),
          TextField(
            controller: _merchantCtrl,
            style: const TextStyle(color: AppTheme.textDark, fontSize: 14),
            decoration: const InputDecoration(
              hintText: 'Merchant name',
              hintStyle: TextStyle(color: AppTheme.textMuted),
              isDense: true,
            ),
            onChanged: (v) => _merchant = v,
          ),
          const SizedBox(height: 10),
          const Text('Amount', style: TextStyle(color: AppTheme.textMuted, fontSize: 12)),
          const SizedBox(height: 6),
          TextField(
            controller: _amountCtrl,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            style: const TextStyle(color: AppTheme.textDark, fontSize: 22, fontWeight: FontWeight.bold),
            decoration: const InputDecoration(prefixText: '\$ '),
            onChanged: (v) => _totalOverride = double.tryParse(v),
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                child: ChoiceChip(
                  label: const Text('Expense'),
                  selected: _isExpense,
                  onSelected: (_) => setState(() => _isExpense = true),
                  selectedColor: AppTheme.primary,
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: ChoiceChip(
                  label: const Text('Income'),
                  selected: !_isExpense,
                  onSelected: (_) => setState(() => _isExpense = false),
                  selectedColor: AppTheme.savings,
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          const Text('Category', style: TextStyle(color: AppTheme.textMuted, fontSize: 12)),
          const SizedBox(height: 6),
          SizedBox(
            height: 40,
            child: ListView(
              scrollDirection: Axis.horizontal,
              children: const [
                'food', 'groceries', 'transport', 'bills', 'shopping', 'health', 'other',
              ].map((key) {
                final labels = {
                  'food': 'Food', 'groceries': 'Groceries', 'transport': 'Transport',
                  'bills': 'Bills', 'shopping': 'Shopping', 'health': 'Health', 'other': 'Other',
                };
                return Padding(
                  padding: const EdgeInsets.only(right: 6),
                  child: ChoiceChip(
                    label: Text(labels[key] ?? key, style: TextStyle(
                      color: _category == key ? Colors.white : AppTheme.textDark, fontSize: 11)),
                    selected: _category == key,
                    selectedColor: AppTheme.primary,
                    backgroundColor: AppTheme.card,
                    onSelected: (_) => setState(() => _category = key),
                  ),
                );
              }).toList(),
            ),
          ),
          const SizedBox(height: 12),
          SizedBox(
            width: double.infinity,
            child: ElevatedButton(
              onPressed: _confirm,
              child: const Text('Update Balance'),
            ),
          ),
        ],
      ),
    );
  }
}
