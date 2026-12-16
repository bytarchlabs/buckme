import 'dart:io';
import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:buckme_savings/theme/app_theme.dart';
import 'package:buckme_savings/storage/user_prefs.dart';
import 'package:buckme_savings/models/transaction.dart';
import 'package:buckme_savings/services/receipt_ocr.dart';
import 'package:buckme_savings/services/cloud_ocr.dart';
import 'package:buckme_savings/storage/user_prefs.dart';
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
      final text = await recognizeReceiptText(file.path);
      // Try cloud LLM enhancement when online + enabled + configured
      final conn = await Connectivity().checkConnectivity();
      final online = !conn.contains(ConnectivityResult.none);
      final cloudEnabled = await UserPrefs.getCloudOcrEnabled();
      final apiKey = await UserPrefs.getApiKey();
      final model = await UserPrefs.getApiModel();
      double? parsed;
      String finalText = text;
      if (online && cloudEnabled && apiKey.isNotEmpty && model.isNotEmpty) {
        try {
          final res = await CloudOcrService.extract(text);
          if (res.amount != null) parsed = res.amount;
          finalText = text + (res.raw.isNotEmpty ? '\n\n--- LLM ---\n${res.raw}' : '');
        } catch (e) {
          parsed = _parseAmount(text);
          if (mounted) AppToast.info(context, 'Cloud parse failed, using local OCR');
        }
      } else {
        parsed = _parseAmount(text);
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
    final checking = await UserPrefs.getCheckingBalance();
    final newBalance = _isExpense ? checking - _amount! : checking + _amount!;
    await UserPrefs.saveCheckingBalance(newBalance);
    final cat = _isExpense ? 'other' : 'other';
    await UserPrefs.addTransaction(Tx(
      title: _isExpense ? 'Receipt expense' : 'Receipt income',
      amount: _amount!,
      date: _today(),
      positive: !_isExpense,
      category: cat,
    ));
    if (!mounted) return;
    AppToast.success(context, 'Checking balance updated');
    Navigator.pop(context);
  }

  String _today() {
    final now = DateTime.now();
    const months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
    return '${months[now.month - 1]} ${now.day}';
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