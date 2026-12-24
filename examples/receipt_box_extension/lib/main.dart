// Receipt Box, rebuilt as an extension.
//
// This UI was formerly the app's built-in Receipt Box screen and now lives
// only here, in interpreted Dart, wired to the real receipt store through
// the host's `receipts` surface: the archive via `hostReceipts`, thumbnails
// and the full-size view via `hostReceiptImage` (the host builds the image
// widget because the interpreter cannot), and deletes via
// `hostRemoveReceipt`. Scanning opens the host scanner with
// `hostNavigate('/scan-receipt')` and splitting opens the Split extension's
// screen through the host split calls.
//
// AppTheme is not bridged, so the app colors are inlined as constants.

import 'package:flutter/material.dart';

import 'ext_api.dart';

void main() {}

Widget build(BuildContext context) => const ReceiptBoxScreen();

// The app's theme colors (lib/theme/app_theme.dart), inlined. AppTheme is
// not available to extensions.
const Color kPrimary = Color(0xFF9333EA);
const Color kAccent = Color(0xFF00D9C0);
const Color kBg = Color(0xFF000000);
const Color kCard = Color(0xFF1A1025);
const Color kTextDark = Color(0xFFF2F2F7);
const Color kTextMuted = Color(0xFF98989D);
const Color kSavings = Color(0xFF34C759);
const Color kLocked = Color(0xFF3A3A3C);
const Color kExpense = Color(0xFFFF6B6B);

String _fmt(num v) {
  if (v >= 1000) {
    return v.toStringAsFixed(0).replaceAllMapped(
        RegExp(r'(\d{1,3})(?=(\d{3})+(?!\d))'), (m) => '${m[1]},');
  }
  return v.toStringAsFixed(2);
}

String _dateLabel(int ms) {
  final d = DateTime.fromMillisecondsSinceEpoch(ms);
  const months = [
    'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun',
    'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec',
  ];
  return '${months[d.month - 1]} ${d.day}, ${d.year}';
}

class ReceiptBoxScreen extends StatefulWidget {
  const ReceiptBoxScreen({super.key});

  @override
  State<ReceiptBoxScreen> createState() => _ReceiptBoxScreenState();
}

class _ReceiptBoxScreenState extends State<ReceiptBoxScreen> {
  List<Map<String, dynamic>> _receipts = [];
  bool _loading = true;
  String _query = '';

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    List<Map<String, dynamic>> items = [];
    try {
      items = await hostReceipts();
    } catch (_) {}
    if (!mounted) return;
    setState(() {
      _receipts = items;
      _loading = false;
    });
  }

  Future<void> _delete(String id) async {
    try {
      await hostRemoveReceipt(id);
    } catch (_) {}
    await _load();
    if (mounted) _toast('Receipt deleted');
  }

  void _toast(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _scan() async {
    try {
      final opened = await hostNavigate('/scan-receipt');
      if (!opened && mounted) {
        _toast('The scanner is not available right now');
      }
    } catch (e) {
      // Most often a missing `navigation` permission in an old install:
      // say so instead of doing nothing.
      if (mounted) {
        _toast('Update this extension to scan receipts (${e.toString().replaceFirst('Exception: ', '')})');
      }
    }
    await _load();
  }

  @override
  Widget build(BuildContext context) {
    final q = _query.trim().toLowerCase();
    final visible = q.isEmpty
        ? _receipts
        : _receipts
            .where((r) =>
                (r['merchant'] as String? ?? '').toLowerCase().contains(q) ||
                (r['category'] as String? ?? '').contains(q))
            .toList();
    return Scaffold(
      backgroundColor: kBg,
      body: SafeArea(
        child: Column(
          children: [
            Row(
              children: [
                IconButton(
                  onPressed: () => Navigator.pop(context),
                  icon: const Icon(Icons.arrow_back_ios_new,
                      color: kTextDark, size: 20),
                ),
                const SizedBox(width: 4),
                const Text('Receipt Box',
                    style: TextStyle(
                        fontSize: 20,
                        fontWeight: FontWeight.bold,
                        color: kTextDark)),
                const Spacer(),
                IconButton(
                  tooltip: 'Scan a receipt',
                  onPressed: _scan,
                  icon: const Icon(Icons.document_scanner,
                      color: kTextDark, size: 22),
                ),
              ],
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 10, 16, 4),
              child: TextField(
                onChanged: (v) => setState(() => _query = v),
                style: const TextStyle(color: kTextDark),
                decoration: InputDecoration(
                  hintText: 'Search merchant or category',
                  hintStyle: const TextStyle(color: kTextMuted),
                  prefixIcon: const Icon(Icons.search, color: kTextMuted),
                  filled: true,
                  fillColor: kCard,
                  border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(12),
                      borderSide: BorderSide.none),
                ),
              ),
            ),
            Expanded(
              child: _loading
                  ? const Center(
                      child: CircularProgressIndicator(color: kPrimary))
                  : visible.isEmpty
                      ? Center(
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              const Icon(Icons.receipt_long_outlined,
                                  color: kTextMuted, size: 48),
                              const SizedBox(height: 12),
                              Text(
                                  _query.isEmpty
                                      ? 'No receipts scanned yet'
                                      : 'No receipts match "$q"',
                                  style: const TextStyle(
                                      color: kTextMuted, fontSize: 14)),
                              const SizedBox(height: 16),
                              ElevatedButton.icon(
                                onPressed: _scan,
                                icon:
                                    const Icon(Icons.document_scanner, size: 18),
                                label: const Text('Scan a receipt'),
                              ),
                            ],
                          ),
                        )
                      : RefreshIndicator(
                          color: kPrimary,
                          onRefresh: _load,
                          child: ListView.builder(
                            padding:
                                const EdgeInsets.fromLTRB(16, 8, 16, 24),
                            itemCount: visible.length,
                            itemBuilder: (_, i) => _receiptTile(visible[i]),
                          ),
                        ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _receiptTile(Map<String, dynamic> r) {
    final expense = r['expense'] != false;
    final imagePath = r['imagePath'] as String? ?? '';
    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      decoration: BoxDecoration(
          color: kCard, borderRadius: BorderRadius.circular(14)),
      child: ListTile(
        contentPadding:
            const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        leading: ClipRRect(
          borderRadius: BorderRadius.circular(8),
          child: SizedBox(
            width: 48,
            height: 48,
            child: hostReceiptImage(imagePath, width: 48, height: 48),
          ),
        ),
        title: Text(
            (r['merchant'] as String? ?? '').isEmpty
                ? 'Receipt'
                : r['merchant'] as String,
            style: const TextStyle(
                color: kTextDark,
                fontWeight: FontWeight.w600,
                fontSize: 14)),
        subtitle: Text(
            '${_dateLabel(r['scannedAt'] as int? ?? 0)} · ${r['category'] ?? 'other'}',
            style: const TextStyle(color: kTextMuted, fontSize: 12)),
        trailing: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              '${expense ? '-' : '+'}\$${_fmt((r['amount'] as num?) ?? 0)}',
              style: TextStyle(
                  color: expense ? kExpense : kSavings,
                  fontWeight: FontWeight.bold,
                  fontSize: 14),
            ),
            IconButton(
              tooltip: 'Split with friends',
              visualDensity: VisualDensity.compact,
              padding: EdgeInsets.zero,
              constraints:
                  const BoxConstraints.tightFor(width: 32, height: 32),
              icon: const Icon(Icons.call_split, color: kAccent, size: 19),
              onPressed: () => _split(r),
            ),
            IconButton(
              visualDensity: VisualDensity.compact,
              padding: EdgeInsets.zero,
              constraints:
                  const BoxConstraints.tightFor(width: 32, height: 32),
              icon: const Icon(Icons.delete_outline,
                  color: kTextMuted, size: 20),
              onPressed: () => _delete(r['id'] as String),
            ),
          ],
        ),
        onTap: () => _open(r),
      ),
    );
  }

  Future<void> _open(Map<String, dynamic> r) async {
    final imagePath = r['imagePath'] as String? ?? '';
    final expense = r['expense'] != false;
    await showModalBottomSheet<void>(
      context: context,
      backgroundColor: Colors.transparent,
      isScrollControlled: true,
      builder: (_) => Container(
        height: MediaQuery.of(context).size.height * 0.85,
        decoration: const BoxDecoration(
          color: kBg,
          borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
        ),
        child: Column(
          children: [
            const SizedBox(height: 10),
            Container(
                width: 40,
                height: 4,
                decoration: BoxDecoration(
                    color: kLocked, borderRadius: BorderRadius.circular(2))),
            const SizedBox(height: 8),
            Expanded(
              child: ClipRRect(
                borderRadius: BorderRadius.circular(12),
                child: hostReceiptImage(imagePath),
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
                        Text(
                            (r['merchant'] as String? ?? '').isEmpty
                                ? 'Receipt'
                                : r['merchant'] as String,
                            style: const TextStyle(
                                color: kTextDark,
                                fontSize: 16,
                                fontWeight: FontWeight.bold)),
                        Text(
                            '${_dateLabel(r['scannedAt'] as int? ?? 0)} · ${r['category'] ?? 'other'}',
                            style: const TextStyle(
                                color: kTextMuted, fontSize: 12)),
                      ],
                    ),
                  ),
                  Text(
                    '${expense ? '-' : '+'}\$${_fmt((r['amount'] as num?) ?? 0)}',
                    style: TextStyle(
                        color: expense ? kExpense : kSavings,
                        fontSize: 18,
                        fontWeight: FontWeight.bold),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _split(Map<String, dynamic> r) async {
    final merchantCtrl = TextEditingController(
        text: r['merchant'] as String? ?? '');
    final amountCtrl = TextEditingController(
        text: ((r['amount'] as num?) ?? 0).toStringAsFixed(2));
    final noteCtrl = TextEditingController();
    final friends = hostSplitFriends();
    final selected = <String>{};
    var includeMe = true;
    var error = '';

    int participantCount() => selected.length + (includeMe ? 1 : 0);

    double? perPerson() {
      final total =
          double.tryParse(amountCtrl.text.trim().replaceAll(',', '.'));
      if (total == null || total <= 0 || !total.isFinite) return null;
      final n = participantCount();
      if (n <= 0) return null;
      return ((total * 100).round() ~/ n) / 100;
    }

    final result = await showDialog<
        ({
          String merchant,
          double total,
          String note,
          bool includeMe,
          List<String> peerIds
        })>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setLocal) {
          final each = perPerson();
          return AlertDialog(
            backgroundColor: kCard,
            title: Text(
              'Split ${r['merchant'] ?? 'receipt'}',
              style: const TextStyle(
                  fontSize: 17, fontWeight: FontWeight.bold),
            ),
            content: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    'Shares go straight to your friends over the peer data '
                    'channel, with no server in the middle.',
                    style: TextStyle(color: kTextMuted, fontSize: 12),
                  ),
                  const SizedBox(height: 10),
                  TextField(
                    controller: merchantCtrl,
                    textCapitalization: TextCapitalization.words,
                    decoration: const InputDecoration(
                        labelText: 'What was it for?',
                        hintText: 'e.g. Groceries, Dinner'),
                  ),
                  TextField(
                    controller: amountCtrl,
                    keyboardType: const TextInputType.numberWithOptions(
                        decimal: true),
                    onChanged: (_) => setLocal(() {}),
                    decoration: const InputDecoration(
                        labelText: 'Total', prefixText: '\$ '),
                  ),
                  TextField(
                    controller: noteCtrl,
                    textCapitalization: TextCapitalization.sentences,
                    decoration: const InputDecoration(
                        labelText: 'Note (optional)',
                        hintText: 'e.g. Saturday dinner'),
                  ),
                  const SizedBox(height: 10),
                  SwitchListTile(
                    dense: true,
                    contentPadding: EdgeInsets.zero,
                    activeColor: kAccent,
                    title: const Text('Include my share',
                        style: TextStyle(
                            color: kTextDark,
                            fontSize: 13,
                            fontWeight: FontWeight.w600)),
                    subtitle: const Text('Split between friends and you',
                        style:
                            TextStyle(color: kTextMuted, fontSize: 10)),
                    value: includeMe,
                    onChanged: (v) => setLocal(() => includeMe = v),
                  ),
                  const SizedBox(height: 4),
                  Text('Who is splitting? (${selected.length})',
                      style: const TextStyle(
                          color: kTextMuted, fontSize: 11)),
                  const SizedBox(height: 4),
                  if (friends.isEmpty)
                    const Padding(
                      padding: EdgeInsets.symmetric(vertical: 6),
                      child: Text(
                        'Add friends on the Friends screen first',
                        style: TextStyle(color: kTextMuted, fontSize: 12),
                      ),
                    )
                  else
                    Wrap(
                      spacing: 6,
                      runSpacing: 4,
                      children: [
                        for (final f in friends)
                          FilterChip(
                            label: Text(
                              f['label'] as String? ?? 'Friend',
                              style: TextStyle(
                                fontSize: 11,
                                color: selected.contains(f['peerId'])
                                    ? Colors.white
                                    : kTextDark,
                              ),
                            ),
                            selected: selected.contains(f['peerId']),
                            selectedColor: kAccent,
                            backgroundColor: kBg,
                            checkmarkColor: Colors.white,
                            side: BorderSide.none,
                            visualDensity: VisualDensity.compact,
                            onSelected: (on) => setLocal(() {
                              final id = f['peerId'] as String? ?? '';
                              if (on) {
                                selected.add(id);
                              } else {
                                selected.remove(id);
                              }
                              error = '';
                            }),
                          ),
                      ],
                    ),
                  const SizedBox(height: 10),
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                        color: kBg,
                        borderRadius: BorderRadius.circular(10)),
                    child: Text(
                      each == null
                          ? 'Enter the total to see each share.'
                          : '${participantCount()} people · \$${each.toStringAsFixed(2)} each',
                      style: const TextStyle(
                          color: kTextDark,
                          fontSize: 12,
                          fontWeight: FontWeight.w600),
                    ),
                  ),
                  if (error.isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.only(top: 8),
                      child: Text(error,
                          style: const TextStyle(
                              color: Color(0xFFFF9500), fontSize: 12)),
                    ),
                ],
              ),
            ),
            actions: [
              TextButton(
                  onPressed: () => Navigator.pop(ctx),
                  child: const Text('Cancel')),
              FilledButton(
                onPressed: () {
                  final merchant = merchantCtrl.text.trim();
                  final total = double.tryParse(
                      amountCtrl.text.trim().replaceAll(',', '.'));
                  if (merchant.isEmpty) {
                    setLocal(() => error = 'Say what the receipt was for');
                    return;
                  }
                  if (total == null || total <= 0 || !total.isFinite) {
                    setLocal(() => error = 'Enter a valid total');
                    return;
                  }
                  if (selected.isEmpty) {
                    setLocal(() => error = 'Pick at least one friend');
                    return;
                  }
                  final n = participantCount();
                  if (n <= 0 || (total * 100).round() ~/ n <= 0) {
                    setLocal(() => error = 'The total is too small to split');
                    return;
                  }
                  Navigator.pop(ctx, (
                    merchant: merchant,
                    total: total,
                    note: noteCtrl.text.trim(),
                    includeMe: includeMe,
                    peerIds: selected.toList(),
                  ));
                },
                child: const Text('Send split'),
              ),
            ],
          );
        },
      ),
    );
    merchantCtrl.dispose();
    amountCtrl.dispose();
    noteCtrl.dispose();
    if (result == null) return;
    Map<String, dynamic>? split;
    try {
      split = await hostCreateReceiptSplit(
        merchant: result.merchant,
        total: result.total,
        receiptId: r['id'] as String? ?? '',
        note: result.note,
        includeMe: result.includeMe,
        friendPeerIds: result.peerIds,
      );
    } catch (_) {}
    if (!mounted) return;
    if (split == null) {
      _toast('Could not create that split');
      return;
    }
    _toast(
        'Split sent over the data channel · \$${((split['total'] as num?) ?? 0).toStringAsFixed(2)}');
  }
}
