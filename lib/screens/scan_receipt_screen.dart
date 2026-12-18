import 'dart:io';
import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:path_provider/path_provider.dart';
import 'package:provider/provider.dart';
import 'package:buckme_savings/theme/app_theme.dart';
import 'package:buckme_savings/data/app_data.dart';
import 'package:buckme_savings/services/receipt_ocr.dart';
import 'package:buckme_savings/services/cloud_ocr.dart';
import 'package:buckme_savings/services/receipt_store.dart';
import 'package:buckme_savings/services/model_manager.dart';
import 'package:buckme_savings/services/ai_service.dart';
import 'package:connectivity_plus/connectivity_plus.dart';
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
  double? _amount;
  bool _scanning = false;
  bool _isExpense = true;
  String _category = 'other';

  Future<void> _pick(ImageSource source) async {
    final file = await _picker.pickImage(source: source, imageQuality: 90);
    if (file == null) return;
    setState(() {
      _imagePath = file.path;
      _ocrText = '';
      _amount = null;
      _scanning = true;
    });
    try {
      // Prefer the on-device Mirage vision model when it's installed: it reads
      // the receipt image directly. Otherwise use MLKit OCR (+ optional cloud).
      String text;
      double? parsed;
      const sys = 'You are a receipt parser. Return ONLY a JSON object: '
          '{"merchant": string|null, "total": number|null, "date": string|null, '
          '"category": string|null, "items": [{"name": string, "price": number}]}. '
          'Categories: food, groceries, transport, bills, shopping, entertainment, health, other.';

      if (await AiService.onDeviceReady(CactusModel.mirage)) {
        try {
          final raw = await ModelManager.instance.extractReceipt(file.path);
          text = raw ?? '';
          if (text.trim().isNotEmpty) {
            final fields = await ModelManager.instance.completeText(
              systemPrompt: sys,
              input: text,
              maxNewTokens: 512,
            );
            final parsedJson = fields == null
                ? null
                : AiService.parseJsonObject(fields);
            final t = parsedJson?['total'];
            if (t is num) {
              parsed = t.toDouble();
            } else if (t is String) {
              parsed = double.tryParse(t.replaceAll(RegExp(r'[^0-9.]'), ''));
            }
            if (parsedJson?['category'] is String) {
              final c = (parsedJson!['category'] as String).toLowerCase();
              if (const ['food', 'groceries', 'transport', 'bills', 'shopping', 'health', 'other'].contains(c)) {
                _category = c;
              }
            }
          }
        } catch (_) {
          // Mirage failed at runtime; fall back to MLKit below.
          text = '';
        }
      } else {
        text = await recognizeReceiptText(file.path);
      }

      // Cloud LLM enhancement when online + enabled + configured.
      final conn = await Connectivity().checkConnectivity();
      final online = !conn.contains(ConnectivityResult.none);
      final data = context.read<AppData>();
      final cloudEnabled = data.cloudOcr;
      final apiKey = data.apiKey;
      final model = data.apiModel;
      String finalText = text;
      if (online && cloudEnabled && apiKey.isNotEmpty && model.isNotEmpty) {
        try {
          final res = await CloudOcrService.extract(text);
          if (res.amount != null) parsed = res.amount;
          finalText = text + (res.raw.isNotEmpty ? '\n\n--- LLM ---\n${res.raw}' : '');
        } catch (e) {
          if (parsed == null) parsed = _parseAmount(text);
          if (mounted) AppToast.info(context, 'Cloud parse failed, using local OCR');
        }
      } else {
        parsed ??= _parseAmount(text);
      }
      if (parsed == null) parsed = _parseAmount(text);
      if (!mounted) return;
      setState(() {
        _ocrText = finalText;
        _amount = parsed;
        _scanning = false;
      });
      if (parsed == null) {
        AppToast.info(context, 'Could not find a total. Enter manually.');
      }
    } catch (e) {
      if (!mounted) return;
      setState(() => _scanning = false);
      AppToast.error(context, 'Scan failed: $e');
    }
  }

  double? _parseAmount(String text) {
    final lines = text.split('\n');
    // Prefer lines containing total keywords
    final keywords = ['total', 'amount', 'grand', 'balance', 'due'];
    double? best;
    for (final line in lines) {
      final lower = line.toLowerCase();
      if (keywords.any((k) => lower.contains(k))) {
        final m = RegExp(r'(\d[\d,]*\.?\d{0,2})').allMatches(line).toList();
        if (m.isNotEmpty) {
          final last = m.last.group(0)!.replaceAll(',', '');
          final v = double.tryParse(last);
          if (v != null && (best == null || v > best)) best = v;
        }
      }
    }
    if (best != null) return best;
    // Fallback: largest number in text
    final all = RegExp(r'(\d[\d,]*\.?\d{0,2})').allMatches(text);
    double? max;
    for (final m in all) {
      final v = double.tryParse(m.group(0)!.replaceAll(',', ''));
      if (v != null && (max == null || v > max)) max = v;
    }
    return max;
  }

  Future<void> _confirm() async {
    if (_amount == null || _amount! <= 0) {
      AppToast.error(context, 'Enter a valid amount');
      return;
    }
    final data = context.read<AppData>();
    final checking = data.checkingBalance;
    final newBalance = _isExpense ? checking - _amount! : checking + _amount!;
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
          amount: _amount!,
          merchant: _guessMerchant(),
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
            ],
          ),
          const SizedBox(height: 16),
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
          else if (_ocrText.isNotEmpty) ...[
            Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(color: AppTheme.card, borderRadius: BorderRadius.circular(12)),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text('Detected amount', style: TextStyle(color: AppTheme.textMuted, fontSize: 12)),
                  const SizedBox(height: 6),
                  TextField(
                    controller: TextEditingController(text: _amount?.toStringAsFixed(2) ?? ''),
                    keyboardType: const TextInputType.numberWithOptions(decimal: true),
                    style: const TextStyle(color: AppTheme.textDark, fontSize: 22, fontWeight: FontWeight.bold),
                    decoration: const InputDecoration(prefixText: '\$ '),
                    onChanged: (v) => _amount = double.tryParse(v),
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
            ),
            const SizedBox(height: 12),
            ExpansionTile(
              title: const Text('Raw OCR text', style: TextStyle(color: AppTheme.textMuted, fontSize: 13)),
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
}
