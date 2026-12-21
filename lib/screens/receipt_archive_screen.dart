import 'dart:io';

import 'package:flutter/material.dart';
import 'package:buckme_savings/theme/app_theme.dart';
import 'package:buckme_savings/services/receipt_store.dart';
import 'package:buckme_savings/widgets/app_toast.dart';

String _fmt(double v) {
  if (v >= 1000) {
    return v.toStringAsFixed(0).replaceAllMapped(RegExp(r'(\d{1,3})(?=(\d{3})+(?!\d))'), (m) => '${m[1]},');
  }
  return v.toStringAsFixed(2);
}

/// Searchable archive of scanned receipts with thumbnails.
class ReceiptArchiveScreen extends StatefulWidget {
  const ReceiptArchiveScreen({super.key});

  @override
  State<ReceiptArchiveScreen> createState() => _ReceiptArchiveScreenState();
}

class _ReceiptArchiveScreenState extends State<ReceiptArchiveScreen> {
  List<Receipt> _receipts = [];
  bool _loading = true;
  String _query = '';

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final items = await ReceiptStore.instance.load();
    if (!mounted) return;
    setState(() {
      _receipts = items;
      _loading = false;
    });
  }

  void _delete(String id) async {
    await ReceiptStore.instance.remove(id);
    await _load();
    if (mounted) AppToast.info(context, 'Receipt deleted');
  }

  @override
  Widget build(BuildContext context) {
    final q = _query.trim().toLowerCase();
    final visible = q.isEmpty
        ? _receipts
        : _receipts
            .where((r) => r.merchant.toLowerCase().contains(q) || r.category.contains(q))
            .toList();

    return Scaffold(
      backgroundColor: AppTheme.bg,
      body: SafeArea(
        child: Column(
          children: [
            Row(
              children: [
                IconButton(
                  onPressed: () => Navigator.pop(context),
                  icon: const Icon(Icons.arrow_back_ios_new, color: AppTheme.textDark, size: 20),
                ),
                const SizedBox(width: 4),
                const Text('Receipt Box', style: TextStyle(fontSize: 20, fontWeight: FontWeight.bold, color: AppTheme.textDark)),
              ],
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 10, 16, 4),
              child: TextField(
                onChanged: (v) => setState(() => _query = v),
                style: const TextStyle(color: AppTheme.textDark),
                decoration: InputDecoration(
                  hintText: 'Search merchant or category',
                  hintStyle: const TextStyle(color: AppTheme.textMuted),
                  prefixIcon: const Icon(Icons.search, color: AppTheme.textMuted),
                  filled: true,
                  fillColor: AppTheme.card,
                  border: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: BorderSide.none),
                ),
              ),
            ),
            Expanded(
              child: _loading
                  ? const Center(child: CircularProgressIndicator(color: AppTheme.primary))
                  : visible.isEmpty
                      ? Center(
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              const Icon(Icons.receipt_long_outlined, color: AppTheme.textMuted, size: 48),
                              const SizedBox(height: 12),
                              Text(_query.isEmpty ? 'No receipts scanned yet' : 'No receipts match "$q"',
                                  style: const TextStyle(color: AppTheme.textMuted, fontSize: 14)),
                              const SizedBox(height: 16),
                              ElevatedButton.icon(
                                onPressed: () => Navigator.pushNamed(context, '/scan-receipt').then((_) => _load()),
                                icon: const Icon(Icons.document_scanner, size: 18),
                                label: const Text('Scan a receipt'),
                              ),
                            ],
                          ),
                        )
                      : RefreshIndicator(
                          color: AppTheme.primary,
                          onRefresh: _load,
                          child: ListView.builder(
                            padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
                            itemCount: visible.length,
                            itemBuilder: (_, i) {
                              final r = visible[i];
                              return _ReceiptTile(receipt: r, onDelete: () => _delete(r.id));
                            },
                          ),
                        ),
            ),
          ],
        ),
      ),
    );
  }
}

class _ReceiptTile extends StatelessWidget {
  final Receipt receipt;
  final VoidCallback onDelete;

  const _ReceiptTile({required this.receipt, required this.onDelete});

  String get _dateLabel {
    final d = receipt.scannedAt;
    const months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
    return '${months[d.month - 1]} ${d.day}, ${d.year}';
  }

  void _openSheet(BuildContext context) {
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: Colors.transparent,
      isScrollControlled: true,
      builder: (_) => Container(
        height: MediaQuery.of(context).size.height * 0.85,
        decoration: const BoxDecoration(
          color: AppTheme.bg,
          borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
        ),
        child: Column(
          children: [
            const SizedBox(height: 10),
            Container(width: 40, height: 4, decoration: BoxDecoration(color: AppTheme.locked, borderRadius: BorderRadius.circular(2))),
            const SizedBox(height: 8),
            Expanded(
              child: ClipRRect(
                borderRadius: BorderRadius.circular(12),
                child: Image.file(
                  File(receipt.imagePath),
                  fit: BoxFit.contain,
                  errorBuilder: (_, __, ___) => const Center(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(Icons.broken_image, color: AppTheme.textMuted, size: 48),
                        SizedBox(height: 8),
                        Text('Image no longer available', style: TextStyle(color: AppTheme.textMuted, fontSize: 13)),
                      ],
                    ),
                  ),
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.all(16),
              child: Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(receipt.merchant.isEmpty ? 'Receipt' : receipt.merchant,
                            style: const TextStyle(color: AppTheme.textDark, fontSize: 16, fontWeight: FontWeight.bold)),
                        Text('$_dateLabel · ${receipt.category}',
                            style: const TextStyle(color: AppTheme.textMuted, fontSize: 12)),
                      ],
                    ),
                  ),
                  Text(
                    '${receipt.expense ? '-' : '+'}\$${_fmt(receipt.amount)}',
                    style: TextStyle(
                      color: receipt.expense ? const Color(0xFFFF6B6B) : AppTheme.savings,
                      fontSize: 18,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      decoration: BoxDecoration(color: AppTheme.card, borderRadius: BorderRadius.circular(14)),
      child: ListTile(
        contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        leading: ClipRRect(
          borderRadius: BorderRadius.circular(8),
          child: SizedBox(
            width: 48, height: 48,
            child: Image.file(
              File(receipt.imagePath),
              fit: BoxFit.cover,
              errorBuilder: (_, __, ___) => const Icon(Icons.receipt, color: AppTheme.textMuted),
            ),
          ),
        ),
        title: Text(receipt.merchant.isEmpty ? 'Receipt' : receipt.merchant,
            style: const TextStyle(color: AppTheme.textDark, fontWeight: FontWeight.w600, fontSize: 14)),
        subtitle: Text('$_dateLabel · ${receipt.category}', style: const TextStyle(color: AppTheme.textMuted, fontSize: 12)),
        trailing: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              '${receipt.expense ? '-' : '+'}\$${_fmt(receipt.amount)}',
              style: TextStyle(
                color: receipt.expense ? const Color(0xFFFF6B6B) : AppTheme.savings,
                fontWeight: FontWeight.bold,
                fontSize: 14,
              ),
            ),
            IconButton(
              tooltip: 'Split with friends',
              visualDensity: VisualDensity.compact,
              padding: EdgeInsets.zero,
              constraints: const BoxConstraints.tightFor(width: 32, height: 32),
              icon: const Icon(Icons.call_split, color: AppTheme.accent, size: 19),
              onPressed: () => Navigator.pushNamed(context, '/receipt-split',
                  arguments: receipt),
            ),
            IconButton(
              visualDensity: VisualDensity.compact,
              padding: EdgeInsets.zero,
              constraints: const BoxConstraints.tightFor(width: 32, height: 32),
              icon: const Icon(Icons.delete_outline, color: AppTheme.textMuted, size: 20),
              onPressed: () => onDelete(),
            ),
          ],
        ),
        onTap: () => _openSheet(context),
      ),
    );
  }
}
