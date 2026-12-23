// Price compare, the crowdsourced price book rebuilt as an extension.
//
// This UI was formerly the app's built-in Price compare screen and now
// lives only here, in interpreted Dart, wired to the real price book
// through the host's `social` surface: prices are read with `hostPrices`,
// shared with `hostSharePrice` and removed with `hostRemovePrice`. What an
// extension records is broadcast to friends exactly like the host does.
//
// AppTheme is not bridged, so the app colors are inlined as constants.

import 'package:flutter/material.dart';

import 'ext_api.dart';

void main() {}

Widget build(BuildContext context) => const PriceCompareScreen();

// The app's theme colors (lib/theme/app_theme.dart), inlined. AppTheme is
// not available to extensions.
const Color kPrimary = Color(0xFF9333EA);
const Color kAccent = Color(0xFFA855F7);
const Color kBg = Color(0xFF000000);
const Color kCard = Color(0xFF1A1025);
const Color kTextDark = Color(0xFFF2F2F7);
const Color kTextMuted = Color(0xFF98989D);
const Color kSavings = Color(0xFF34C759);

class PriceCompareScreen extends StatefulWidget {
  const PriceCompareScreen({super.key});

  @override
  State<PriceCompareScreen> createState() => _PriceCompareScreenState();
}

class _PriceCompareScreenState extends State<PriceCompareScreen> {
  final _searchCtrl = TextEditingController();
  List<Map<String, dynamic>> _prices = [];
  String _query = '';

  @override
  void initState() {
    super.initState();
    _reload();
  }

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  void _reload() {
    try {
      setState(() => _prices = hostPrices());
    } catch (_) {}
  }

  String _when(int ts) {
    final diff =
        DateTime.now().difference(DateTime.fromMillisecondsSinceEpoch(ts));
    if (diff.inMinutes < 1) return 'just now';
    if (diff.inHours < 1) return '${diff.inMinutes}m ago';
    if (diff.inDays < 1) return '${diff.inHours}h ago';
    return '${diff.inDays}d ago';
  }

  Future<void> _addPrice() async {
    final item = TextEditingController();
    final store = TextEditingController();
    final price = TextEditingController();
    final size = TextEditingController();
    final note = TextEditingController();
    String? error;
    final result = await showDialog<List<Object?>>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setLocal) => AlertDialog(
          backgroundColor: kCard,
          title: const Text('Add a price',
              style: TextStyle(fontSize: 17, fontWeight: FontWeight.bold)),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'Share what you paid so you and your friends can compare '
                  'stores. The latest price per store wins.',
                  style: TextStyle(color: kTextMuted, fontSize: 12),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: item,
                  autofocus: true,
                  textCapitalization: TextCapitalization.sentences,
                  decoration: const InputDecoration(
                    labelText: 'Item',
                    hintText: 'e.g. Rice',
                  ),
                ),
                TextField(
                  controller: store,
                  textCapitalization: TextCapitalization.words,
                  decoration: const InputDecoration(
                    labelText: 'Store',
                    hintText: 'e.g. Central market',
                  ),
                ),
                Row(
                  children: [
                    Expanded(
                      child: TextField(
                        controller: price,
                        keyboardType: const TextInputType.numberWithOptions(
                            decimal: true),
                        decoration: const InputDecoration(
                          labelText: 'Price',
                          prefixText: '\$ ',
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: TextField(
                        controller: size,
                        decoration: const InputDecoration(
                          labelText: 'Size (optional)',
                          hintText: '5 kg',
                        ),
                      ),
                    ),
                  ],
                ),
                TextField(
                  controller: note,
                  textCapitalization: TextCapitalization.sentences,
                  decoration: const InputDecoration(
                    labelText: 'Note (optional)',
                    hintText: 'e.g. on sale',
                  ),
                ),
                if (error != null)
                  Padding(
                    padding: const EdgeInsets.only(top: 8),
                    child: Text(error!,
                        style:
                            const TextStyle(color: kTextMuted, fontSize: 12)),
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
                final i = item.text.trim();
                final s = store.text.trim();
                final p = double.tryParse(price.text.trim().replaceAll(',', '.'));
                if (i.isEmpty) {
                  setLocal(() => error = 'Name the item');
                  return;
                }
                if (s.isEmpty) {
                  setLocal(() => error = 'Where did you buy it?');
                  return;
                }
                if (p == null || p <= 0) {
                  setLocal(() => error = 'Enter the price you paid');
                  return;
                }
                Navigator.pop(ctx, <Object?>[
                  i,
                  s,
                  p,
                  size.text.trim(),
                  note.text.trim(),
                ]);
              },
              child: const Text('Add & share'),
            ),
          ],
        ),
      ),
    );
    item.dispose();
    store.dispose();
    price.dispose();
    size.dispose();
    note.dispose();
    if (result == null || !mounted) return;
    try {
      await hostSharePrice(
        item: result[0] as String,
        store: result[1] as String,
        price: result[2] as double,
        size: result[3] as String,
        note: result[4] as String,
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(e.toString().replaceFirst('Exception: ', ''))));
      return;
    }
    if (!mounted) return;
    _reload();
    ScaffoldMessenger.of(context)
        .showSnackBar(const SnackBar(content: Text('Price saved and shared')));
  }

  Future<void> _delete(Map<String, dynamic> p) async {
    try {
      await hostRemovePrice(p['id'] as String);
    } catch (_) {}
    if (!mounted) return;
    _reload();
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(p['mine'] == true
            ? 'Price removed'
            : 'Price hidden on this phone')));
  }

  /// Groups prices by item, keeping the newest price per store.
  List<Map<String, dynamic>> _groups() {
    final q = _query.trim().toLowerCase();
    final seen = <String>{};
    final map = <String, List<Map<String, dynamic>>>{};
    for (final p in _prices) {
      final item = (p['item'] as String? ?? '').toLowerCase();
      final store = (p['store'] as String? ?? '').toLowerCase();
      if (q.isNotEmpty && !item.contains(q) && !store.contains(q)) continue;
      // _prices is newest first, so the first hit per store is the latest.
      final key = '${p['groupKey']}\u0000${p['storeKey']}';
      if (!seen.add(key)) continue;
      map.putIfAbsent(p['groupKey'] as String, () => []).add(p);
    }
    final groups = map.entries.map((e) {
      final entries = [...e.value]
        ..sort((a, b) => (a['price'] as num).compareTo(b['price'] as num));
      return {'key': e.key, 'entries': entries};
    }).toList();
    groups.sort((a, b) {
      final aLatest = (a['entries'] as List<Map<String, dynamic>>)
          .map((e) => e['updatedAt'] as int)
          .reduce((x, y) => x > y ? x : y);
      final bLatest = (b['entries'] as List<Map<String, dynamic>>)
          .map((e) => e['updatedAt'] as int)
          .reduce((x, y) => x > y ? x : y);
      return bLatest.compareTo(aLatest);
    });
    return groups;
  }

  @override
  Widget build(BuildContext context) {
    final groups = _groups();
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
                const Expanded(
                  child: Text('Price compare',
                      style: TextStyle(
                          fontSize: 20,
                          fontWeight: FontWeight.bold,
                          color: kTextDark)),
                ),
                FilledButton.icon(
                  onPressed: _addPrice,
                  style: FilledButton.styleFrom(
                    backgroundColor: kPrimary,
                    foregroundColor: Colors.white,
                    padding: const EdgeInsets.symmetric(horizontal: 12),
                    minimumSize: const Size(0, 36),
                  ),
                  icon: const Icon(Icons.add, size: 15),
                  label: const Text('Add price',
                      style: TextStyle(fontSize: 12)),
                ),
              ],
            ),
            const SizedBox(height: 4),
            const Text(
              'What you and your friends pay for everyday items. The latest '
              'price per store is kept, cheapest first.',
              style: TextStyle(color: kTextMuted, fontSize: 11),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _searchCtrl,
              onChanged: (v) => setState(() => _query = v),
              style: const TextStyle(color: kTextDark, fontSize: 13),
              decoration: InputDecoration(
                hintText: 'Search item or store',
                hintStyle:
                    const TextStyle(color: kTextMuted, fontSize: 12),
                prefixIcon: const Icon(Icons.search,
                    size: 18, color: kTextMuted),
                filled: true,
                fillColor: kCard,
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(12),
                  borderSide: BorderSide.none,
                ),
                contentPadding:
                    const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
              ),
            ),
            const SizedBox(height: 12),
            if (groups.isEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 20),
                child: Text(
                  _prices.isEmpty
                      ? 'No prices yet. Add the first one and friends will '
                          'see it on their phone.'
                      : 'No items match your search.',
                  textAlign: TextAlign.center,
                  style:
                      const TextStyle(color: kTextMuted, fontSize: 12),
                ),
              )
            else
              ...groups.map(_groupCard),
          ],
        ),
      ),
    );
  }

  Widget _groupCard(Map<String, dynamic> g) {
    final entries = g['entries'] as List<Map<String, dynamic>>;
    final best = entries.first;
    final worst = entries.last;
    final saving = entries.length > 1
        ? (worst['price'] as num) - (best['price'] as num)
        : 0.0;
    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: kCard,
        borderRadius: BorderRadius.circular(14),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(Icons.compare_arrows, color: kAccent, size: 17),
              const SizedBox(width: 6),
              Expanded(
                child: Text(best['item'] as String? ?? '',
                    style: const TextStyle(
                        color: kTextDark,
                        fontSize: 14,
                        fontWeight: FontWeight.bold)),
              ),
              Text('${entries.length} store${entries.length == 1 ? '' : 's'}',
                  style: const TextStyle(color: kTextMuted, fontSize: 10)),
            ],
          ),
          const SizedBox(height: 6),
          for (final p in entries)
            Padding(
              padding: const EdgeInsets.only(bottom: 4),
              child: Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Flexible(
                              child: Text(p['store'] as String? ?? '',
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                      color: kTextDark,
                                      fontSize: 12.5,
                                      fontWeight: FontWeight.w600)),
                            ),
                            if ((p['size'] as String? ?? '').isNotEmpty)
                              Padding(
                                padding: const EdgeInsets.only(left: 6),
                                child: Text(p['size'] as String,
                                    style: const TextStyle(
                                        color: kTextMuted,
                                        fontSize: 10)),
                              ),
                            if (entries.length > 1 && p['id'] == best['id'])
                              Container(
                                margin: const EdgeInsets.only(left: 6),
                                padding: const EdgeInsets.symmetric(
                                    horizontal: 5, vertical: 1),
                                decoration: BoxDecoration(
                                  color: kSavings.withValues(alpha: 0.15),
                                  borderRadius: BorderRadius.circular(6),
                                ),
                                child: const Text('Best',
                                    style: TextStyle(
                                        color: kSavings,
                                        fontSize: 9,
                                        fontWeight: FontWeight.bold)),
                              ),
                          ],
                        ),
                        Text(
                          '${p['mine'] == true ? 'You' : p['createdByName']}'
                          ' · ${_when(p['updatedAt'] as int)}'
                          '${(p['note'] as String? ?? '').isEmpty ? '' : ' · ${p['note']}'}',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                              color: kTextMuted, fontSize: 10),
                        ),
                      ],
                    ),
                  ),
                  Text('\$${(p['price'] as num).toStringAsFixed(2)}',
                      style: TextStyle(
                          color: entries.length > 1 && p['id'] == best['id']
                              ? kSavings
                              : kTextDark,
                          fontWeight: FontWeight.bold,
                          fontSize: 14)),
                  IconButton(
                    tooltip: p['mine'] == true ? 'Remove' : 'Hide',
                    visualDensity: VisualDensity.compact,
                    onPressed: () => _delete(p),
                    icon: Icon(
                        p['mine'] == true
                            ? Icons.delete_outline
                            : Icons.visibility_off,
                        color: kTextMuted,
                        size: 16),
                  ),
                ],
              ),
            ),
          if (entries.length > 1)
            Padding(
              padding: const EdgeInsets.only(top: 2),
              child: Text(
                'Cheapest at ${best['store']} · saves '
                '\$${saving.toStringAsFixed(2)} vs ${worst['store']}',
                style: const TextStyle(color: kSavings, fontSize: 11),
              ),
            ),
        ],
      ),
    );
  }
}
