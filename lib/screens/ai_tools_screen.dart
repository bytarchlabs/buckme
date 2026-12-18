import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:provider/provider.dart';
import 'package:buckme_savings/theme/app_theme.dart';
import 'package:buckme_savings/data/app_data.dart';
import 'package:buckme_savings/services/ai_service.dart';
import 'package:buckme_savings/services/notification_service.dart';
import 'package:buckme_savings/services/receipt_ocr.dart';
import 'package:buckme_savings/models/transaction.dart';
import 'package:buckme_savings/widgets/app_toast.dart';

/// AI-powered extras: weekly coach, budget snap, smart receipt parsing.
class AiToolsScreen extends StatefulWidget {
  const AiToolsScreen({super.key});

  @override
  State<AiToolsScreen> createState() => _AiToolsScreenState();
}

class _AiToolsScreenState extends State<AiToolsScreen> {
  final _picker = ImagePicker();
  final _snapText = TextEditingController();
  bool _busy = false;
  String? _coachTip;
  String? _snapPlan;
  Map<String, dynamic>? _receipt;
  String? _ocrText;
  String? _error;

  @override
  void dispose() {
    _snapText.dispose();
    super.dispose();
  }

  Future<void> _coach() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final tip = await AiService.coach();
      if (!mounted) return;
      setState(() {
        _coachTip = tip;
        _busy = false;
      });
      await NotificationService.instance.show(
        title: 'Your weekly BuckMe tip',
        body: tip.length > 180 ? '${tip.substring(0, 180)}…' : tip,
        id: 77,
      );
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e.toString().replaceFirst('Exception: ', '');
        _busy = false;
      });
    }
  }

  Future<void> _snap() async {
    final file = await _picker.pickImage(source: ImageSource.camera, imageQuality: 90);
    if (file == null) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final ocr = await recognizeReceiptText(file.path);
      _snapText.text = ocr.trim().isEmpty ? 'Price tag photo' : ocr;
      final plan = await AiService.budgetSnap(_snapText.text);
      if (!mounted) return;
      setState(() {
        _snapPlan = plan;
        _busy = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e.toString().replaceFirst('Exception: ', '');
        _busy = false;
      });
    }
  }

  Future<void> _parseReceipt() async {
    final file = await _picker.pickImage(source: ImageSource.gallery, imageQuality: 90);
    if (file == null) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final ocr = await recognizeReceiptText(file.path);
      final parsed = await AiService.receiptDetails(ocr);
      if (!mounted) return;
      setState(() {
        _ocrText = ocr;
        _receipt = parsed;
        _busy = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e.toString().replaceFirst('Exception: ', '');
        _busy = false;
      });
    }
  }

  double? get _parsedTotal {
    final r = _receipt;
    if (r == null) return null;
    final a = r['total'];
    if (a is num) return a.toDouble();
    if (a is String) return double.tryParse(a.replaceAll('\$', ''));
    return null;
  }

  Future<void> _addParsedExpense() async {
    final total = _parsedTotal;
    final r = _receipt;
    if (total == null || total <= 0 || r == null) {
      AppToast.error(context, 'No total found to add');
      return;
    }
    final data = context.read<AppData>();
    final now = DateTime.now();
    const months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
    await data.addTransaction(Tx(
      title: r['merchant']?.toString() ?? 'Receipt',
      amount: total,
      date: '${months[now.month - 1]} ${now.day}',
      positive: false,
      category: r['category']?.toString() ?? 'other',
    ));
    await data.setCheckingBalance(data.checkingBalance - total, title: 'Receipt: ${r['merchant'] ?? 'expense'}');
    if (!mounted) return;
    AppToast.success(context, 'Added \$${total.toStringAsFixed(2)} expense');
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
              const Text('AI Tools', style: TextStyle(fontSize: 20, fontWeight: FontWeight.bold, color: AppTheme.textDark)),
            ],
          ),
          const SizedBox(height: 6),
          const Text('Powered by your BytArch model', style: TextStyle(color: AppTheme.textMuted, fontSize: 12)),
          const SizedBox(height: 16),

          if (_error != null) ...[
            Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(color: const Color(0x33FF5252), borderRadius: BorderRadius.circular(10)),
              child: Text(_error!, style: const TextStyle(color: Colors.redAccent, fontSize: 12)),
            ),
            const SizedBox(height: 12),
          ],
          if (_busy) const Center(child: CircularProgressIndicator(color: AppTheme.primary)),

          // ---- coach ----
          _card(
            icon: Icons.lightbulb_outline,
            color: AppTheme.warning,
            title: 'Savings coach',
            subtitle: 'A weekly nudge based on your spending',
            action: TextButton.icon(
              onPressed: _busy ? null : _coach,
              icon: const Icon(Icons.auto_awesome, size: 16),
              label: const Text('Get this week\'s tip'),
            ),
            child: _coachTip == null
                ? null
                : Text(_coachTip!, style: const TextStyle(color: AppTheme.textDark, fontSize: 13, height: 1.5)),
          ),
          const SizedBox(height: 14),

          // ---- budget snap ----
          _card(
            icon: Icons.photo_camera,
            color: AppTheme.primary,
            title: 'Budget Snap',
            subtitle: 'Photograph a price tag → get a savings plan',
            action: TextButton.icon(
              onPressed: _busy ? null : _snap,
              icon: const Icon(Icons.camera_alt, size: 16),
              label: const Text('Snap a price'),
            ),
            child: _snapPlan == null
                ? null
                : Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(_snapText.text, maxLines: 3, overflow: TextOverflow.ellipsis,
                          style: const TextStyle(color: AppTheme.textMuted, fontSize: 11)),
                      const SizedBox(height: 8),
                      Text(_snapPlan!, style: const TextStyle(color: AppTheme.textDark, fontSize: 13, height: 1.5)),
                    ],
                  ),
          ),
          const SizedBox(height: 14),

          // ---- smart receipt parsing ----
          _card(
            icon: Icons.document_scanner,
            color: AppTheme.savings,
            title: 'Smart receipt parsing',
            subtitle: 'Pull merchant, total & line items with AI',
            action: TextButton.icon(
              onPressed: _busy ? null : _parseReceipt,
              icon: const Icon(Icons.document_scanner_outlined, size: 16),
              label: const Text('Parse a receipt'),
            ),
            child: _receipt == null
                ? null
                : Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      if (_parsedTotal != null)
                        Text('Total: \$${_parsedTotal!.toStringAsFixed(2)}',
                            style: const TextStyle(color: AppTheme.savings, fontSize: 20, fontWeight: FontWeight.bold)),
                      Text('Merchant: ${_receipt!['merchant'] ?? '?'}',
                          style: const TextStyle(color: AppTheme.textDark, fontSize: 13)),
                      Text('Category: ${_receipt!['category'] ?? 'other'}',
                          style: const TextStyle(color: AppTheme.textMuted, fontSize: 12)),
                      if (_receipt!['items'] is List) ...[
                        const SizedBox(height: 6),
                        ...(_receipt!['items'] as List).take(8).map((item) => Text(
                              '• ${item is Map ? item['name'] ?? 'item' : item}',
                              style: const TextStyle(color: AppTheme.textMuted, fontSize: 12),
                            )),
                      ],
                      if (_ocrText != null) ...[
                        const SizedBox(height: 8),
                        ExpansionTile(
                          title: const Text('Raw OCR text', style: TextStyle(color: AppTheme.textMuted, fontSize: 12)),
                          children: [
                            Padding(
                              padding: const EdgeInsets.all(8),
                              child: Text(_ocrText!, style: const TextStyle(color: AppTheme.textMuted, fontSize: 11)),
                            ),
                          ],
                        ),
                      ],
                      const SizedBox(height: 8),
                      ElevatedButton.icon(
                        onPressed: _addParsedExpense,
                        icon: const Icon(Icons.add, size: 16),
                        label: const Text('Add as expense'),
                        style: ElevatedButton.styleFrom(padding: const EdgeInsets.symmetric(vertical: 10)),
                      ),
                    ],
                  ),
          ),
          const SizedBox(height: 24),
        ],
      ),
    );
  }

  Widget _card({
    required IconData icon,
    required Color color,
    required String title,
    required String subtitle,
    required Widget action,
    Widget? child,
  }) {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(color: AppTheme.card, borderRadius: BorderRadius.circular(14)),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(icon, color: color, size: 20),
              const SizedBox(width: 8),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(title, style: const TextStyle(color: AppTheme.textDark, fontWeight: FontWeight.bold, fontSize: 15)),
                    Text(subtitle, style: const TextStyle(color: AppTheme.textMuted, fontSize: 12)),
                  ],
                ),
              ),
            ],
          ),
          if (child != null) ...[
            const SizedBox(height: 14),
            child,
          ],
          const SizedBox(height: 4),
          Align(alignment: Alignment.centerRight, child: action),
        ],
      ),
    );
  }
}
