import 'dart:async';

import 'package:flutter/material.dart';

import 'package:buckme_savings/data/app_data.dart';
import 'package:buckme_savings/models/price_entry.dart';
import 'package:buckme_savings/services/friend_service.dart';
import 'package:buckme_savings/theme/app_theme.dart';
import 'package:buckme_savings/widgets/app_toast.dart';

/// Crowdsourced price book: what the user and friends paid for everyday
/// items, grouped by item with the latest price per store, cheapest first.
class PriceCompareScreen extends StatefulWidget {
  const PriceCompareScreen({super.key});

  @override
  State<PriceCompareScreen> createState() => _PriceCompareScreenState();
}

class _PriceCompareScreenState extends State<PriceCompareScreen> {
  final _searchCtrl = TextEditingController();
  List<PriceEntry> _prices = [];
  StreamSubscription<List<PriceEntry>>? _sub;
  String _query = '';

  @override
  void initState() {
    super.initState();
    _prices = FriendService.instance.pricesNow;
    _sub = FriendService.instance.priceUpdates.listen((list) {
      if (mounted) setState(() => _prices = list);
    });
  }

  @override
  void dispose() {
    _sub?.cancel();
    _searchCtrl.dispose();
    super.dispose();
  }

  String get _myPeer =>
      FriendService.instance.peerId ?? AppData.instance.peerId;

  String _when(int ts) {
    final diff = DateTime.now()
        .difference(DateTime.fromMillisecondsSinceEpoch(ts));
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
    final result = await showDialog<
        ({String item, String store, double price, String size, String note})>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setLocal) => AlertDialog(
          backgroundColor: AppTheme.card,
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
                  style: TextStyle(color: AppTheme.textMuted, fontSize: 12),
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
                        style: const TextStyle(
                            color: AppTheme.warning, fontSize: 12)),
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
                final p = double.tryParse(
                    price.text.trim().replaceAll(',', '.'));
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
                Navigator.pop(ctx, (
                  item: i,
                  store: s,
                  price: p,
                  size: size.text.trim(),
                  note: note.text.trim(),
                ));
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
    final entry = PriceEntry(
      id: '${DateTime.now().microsecondsSinceEpoch}-${result.item.hashCode}',
      item: result.item,
      store: result.store,
      price: result.price,
      size: result.size,
      note: result.note,
      createdBy: _myPeer,
      createdByName: AppData.instance.userName,
      updatedAt: DateTime.now().millisecondsSinceEpoch,
    );
    await FriendService.instance.sharePrice(entry);
    if (!mounted) return;
    setState(() => _prices = FriendService.instance.pricesNow);
    AppToast.success(context, 'Price saved and shared');
  }

  Future<void> _delete(PriceEntry p) async {
    final mine = p.createdBy == _myPeer;
    if (mine) {
      await FriendService.instance.removePrice(p.id);
    } else {
      await FriendService.instance.dismissPrice(p.id);
    }
    if (!mounted) return;
    setState(() => _prices = FriendService.instance.pricesNow);
    AppToast.info(
        context, mine ? 'Price removed' : 'Price hidden on this phone');
  }

  /// Groups prices by item, keeping the newest price per store.
  List<({String key, List<PriceEntry> entries})> _groups() {
    final q = _query.trim().toLowerCase();
    final seen = <String>{};
    final map = <String, List<PriceEntry>>{};
    for (final p in _prices) {
      if (q.isNotEmpty &&
          !p.item.toLowerCase().contains(q) &&
          !p.store.toLowerCase().contains(q)) {
        continue;
      }
      // _prices is newest first, so the first hit per store is the latest.
      if (!seen.add('${p.groupKey}\u0000${p.storeKey}')) continue;
      map.putIfAbsent(p.groupKey, () => []).add(p);
    }
    final groups = map.entries.map((e) {
      final entries = [...e.value]..sort((a, b) => a.price.compareTo(b.price));
      return (key: e.key, entries: entries);
    }).toList();
    groups.sort((a, b) {
      final aLatest = a.entries
          .map((e) => e.updatedAt)
          .reduce((x, y) => x > y ? x : y);
      final bLatest = b.entries
          .map((e) => e.updatedAt)
          .reduce((x, y) => x > y ? x : y);
      return bLatest.compareTo(aLatest);
    });
    return groups;
  }

  @override
  Widget build(BuildContext context) {
    final groups = _groups();
    return Scaffold(
      backgroundColor: AppTheme.bg,
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            Row(
              children: [
                IconButton(
                  onPressed: () => Navigator.pop(context),
                  icon: const Icon(Icons.arrow_back_ios_new,
                      color: AppTheme.textDark, size: 20),
                ),
                const Expanded(
                  child: Text('Price compare',
                      style: TextStyle(
                          fontSize: 20,
                          fontWeight: FontWeight.bold,
                          color: AppTheme.textDark)),
                ),
                FilledButton.icon(
                  onPressed: _addPrice,
                  style: FilledButton.styleFrom(
                    backgroundColor: AppTheme.primary,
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
              style: TextStyle(color: AppTheme.textMuted, fontSize: 11),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _searchCtrl,
              onChanged: (v) => setState(() => _query = v),
              style: const TextStyle(color: AppTheme.textDark, fontSize: 13),
              decoration: InputDecoration(
                hintText: 'Search item or store',
                hintStyle:
                    const TextStyle(color: AppTheme.textMuted, fontSize: 12),
                prefixIcon: const Icon(Icons.search,
                    size: 18, color: AppTheme.textMuted),
                filled: true,
                fillColor: AppTheme.card,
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
                      const TextStyle(color: AppTheme.textMuted, fontSize: 12),
                ),
              )
            else
              ...groups.map(_groupCard),
          ],
        ),
      ),
    );
  }

  Widget _groupCard(({String key, List<PriceEntry> entries}) g) {
    final entries = g.entries;
    final best = entries.first;
    final worst = entries.last;
    final saving = entries.length > 1 ? worst.price - best.price : 0.0;
    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: AppTheme.card,
        borderRadius: BorderRadius.circular(14),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(Icons.compare_arrows, color: AppTheme.accent, size: 17),
              const SizedBox(width: 6),
              Expanded(
                child: Text(best.item,
                    style: const TextStyle(
                        color: AppTheme.textDark,
                        fontSize: 14,
                        fontWeight: FontWeight.bold)),
              ),
              Text('${entries.length} store${entries.length == 1 ? '' : 's'}',
                  style: const TextStyle(
                      color: AppTheme.textMuted, fontSize: 10)),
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
                              child: Text(p.store,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                      color: AppTheme.textDark,
                                      fontSize: 12.5,
                                      fontWeight: FontWeight.w600)),
                            ),
                            if (p.size.isNotEmpty)
                              Padding(
                                padding: const EdgeInsets.only(left: 6),
                                child: Text(p.size,
                                    style: const TextStyle(
                                        color: AppTheme.textMuted,
                                        fontSize: 10)),
                              ),
                            if (entries.length > 1 && p.id == best.id)
                              Container(
                                margin: const EdgeInsets.only(left: 6),
                                padding: const EdgeInsets.symmetric(
                                    horizontal: 5, vertical: 1),
                                decoration: BoxDecoration(
                                  color: AppTheme.savings
                                      .withValues(alpha: 0.15),
                                  borderRadius: BorderRadius.circular(6),
                                ),
                                child: const Text('Best',
                                    style: TextStyle(
                                        color: AppTheme.savings,
                                        fontSize: 9,
                                        fontWeight: FontWeight.bold)),
                              ),
                          ],
                        ),
                        Text(
                          '${p.createdBy == _myPeer ? 'You' : p.createdByName}'
                          ' · ${_when(p.updatedAt)}'
                          '${p.note.isEmpty ? '' : ' · ${p.note}'}',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                              color: AppTheme.textMuted, fontSize: 10),
                        ),
                      ],
                    ),
                  ),
                  Text('\$${p.price.toStringAsFixed(2)}',
                      style: TextStyle(
                          color: entries.length > 1 && p.id == best.id
                              ? AppTheme.savings
                              : AppTheme.textDark,
                          fontWeight: FontWeight.bold,
                          fontSize: 14)),
                  IconButton(
                    tooltip: p.createdBy == _myPeer ? 'Remove' : 'Hide',
                    visualDensity: VisualDensity.compact,
                    onPressed: () => _delete(p),
                    icon: Icon(
                        p.createdBy == _myPeer
                            ? Icons.delete_outline
                            : Icons.visibility_off,
                        color: AppTheme.textMuted,
                        size: 16),
                  ),
                ],
              ),
            ),
          if (entries.length > 1)
            Padding(
              padding: const EdgeInsets.only(top: 2),
              child: Text(
                'Cheapest at ${best.store} · saves '
                '\$${saving.toStringAsFixed(2)} vs ${worst.store}',
                style:
                    const TextStyle(color: AppTheme.savings, fontSize: 11),
              ),
            ),
        ],
      ),
    );
  }
}
