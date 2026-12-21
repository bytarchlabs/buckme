import 'dart:async';

import 'package:flutter/material.dart';

import 'package:buckme_savings/data/app_data.dart';
import 'package:buckme_savings/models/bulk_pool.dart';
import 'package:buckme_savings/services/friend_service.dart';
import 'package:buckme_savings/theme/app_theme.dart';
import 'package:buckme_savings/widgets/app_toast.dart';

/// Bulk-buy pooling: friends add their share to a joint bulk order until the
/// target quantity is reached, then the creator marks it ordered.
class BulkPoolScreen extends StatefulWidget {
  const BulkPoolScreen({super.key});

  @override
  State<BulkPoolScreen> createState() => _BulkPoolScreenState();
}

class _BulkPoolScreenState extends State<BulkPoolScreen> {
  List<BulkPool> _pools = [];
  StreamSubscription<List<BulkPool>>? _sub;

  @override
  void initState() {
    super.initState();
    _pools = FriendService.instance.poolsNow;
    _sub = FriendService.instance.poolUpdates.listen((list) {
      if (mounted) setState(() => _pools = list);
    });
  }

  @override
  void dispose() {
    _sub?.cancel();
    super.dispose();
  }

  String get _myPeer =>
      FriendService.instance.peerId ?? AppData.instance.peerId;

  Future<void> _startPool() async {
    final title = TextEditingController();
    final store = TextEditingController();
    final unit = TextEditingController();
    final price = TextEditingController();
    final solo = TextEditingController();
    final target = TextEditingController();
    final note = TextEditingController();
    var hoursIndex = 2;
    const hourOptions = [6, 12, 24, 48];
    String? error;
    final result = await showDialog<
        ({
          String title,
          String store,
          String unit,
          double unitPrice,
          double? soloPrice,
          int targetQty,
          int hours,
          String note
        })>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setLocal) => AlertDialog(
          backgroundColor: AppTheme.card,
          title: const Text('Start a bulk pool',
              style: TextStyle(fontSize: 17, fontWeight: FontWeight.bold)),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'Go in together on a bulk order. Friends add their share '
                  'until the target is reached, then you mark it ordered.',
                  style: TextStyle(color: AppTheme.textMuted, fontSize: 12),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: title,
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
                    labelText: 'Store (optional)',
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
                          labelText: 'Bulk price',
                          prefixText: '\$ ',
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: TextField(
                        controller: unit,
                        decoration: const InputDecoration(
                          labelText: 'Per unit',
                          hintText: 'bag / kg',
                        ),
                      ),
                    ),
                  ],
                ),
                Row(
                  children: [
                    Expanded(
                      child: TextField(
                        controller: solo,
                        keyboardType: const TextInputType.numberWithOptions(
                            decimal: true),
                        decoration: const InputDecoration(
                          labelText: 'Normal price (optional)',
                          prefixText: '\$ ',
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: TextField(
                        controller: target,
                        keyboardType: TextInputType.number,
                        decoration: const InputDecoration(
                          labelText: 'Target qty',
                          hintText: 'e.g. 20',
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                const Text('Open for',
                    style:
                        TextStyle(color: AppTheme.textMuted, fontSize: 11)),
                const SizedBox(height: 4),
                Wrap(
                  spacing: 6,
                  children: [
                    for (var i = 0; i < hourOptions.length; i++)
                      ChoiceChip(
                        label: Text('${hourOptions[i]}h',
                            style: TextStyle(
                                fontSize: 11,
                                color: hoursIndex == i
                                    ? Colors.white
                                    : AppTheme.textDark)),
                        selected: hoursIndex == i,
                        selectedColor: AppTheme.accent,
                        backgroundColor: AppTheme.bg,
                        side: BorderSide.none,
                        visualDensity: VisualDensity.compact,
                        onSelected: (_) => setLocal(() => hoursIndex = i),
                      ),
                  ],
                ),
                TextField(
                  controller: note,
                  textCapitalization: TextCapitalization.sentences,
                  decoration: const InputDecoration(
                    labelText: 'Note (optional)',
                    hintText: 'e.g. split delivery',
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
                final t = title.text.trim();
                final p = double.tryParse(
                    price.text.trim().replaceAll(',', '.'));
                final s = int.tryParse(target.text.trim());
                if (t.isEmpty) {
                  setLocal(() => error = 'Name the item');
                  return;
                }
                if (p == null || p <= 0) {
                  setLocal(() => error = 'Enter the bulk unit price');
                  return;
                }
                if (s == null || s < 2) {
                  setLocal(() => error = 'Target should be at least 2 units');
                  return;
                }
                double? sp;
                final soloText = solo.text.trim();
                if (soloText.isNotEmpty) {
                  sp = double.tryParse(soloText.replaceAll(',', '.'));
                  if (sp == null || sp <= 0) {
                    setLocal(() => error = 'Normal price should be a number');
                    return;
                  }
                }
                Navigator.pop(ctx, (
                  title: t,
                  store: store.text.trim(),
                  unit: unit.text.trim(),
                  unitPrice: p,
                  soloPrice: sp,
                  targetQty: s,
                  hours: hourOptions[hoursIndex],
                  note: note.text.trim(),
                ));
              },
              child: const Text('Start pool'),
            ),
          ],
        ),
      ),
    );
    title.dispose();
    store.dispose();
    unit.dispose();
    price.dispose();
    solo.dispose();
    target.dispose();
    note.dispose();
    if (result == null || !mounted) return;
    final deadline = DateTime.now().millisecondsSinceEpoch +
        result.hours * 3600000;
    await FriendService.instance.createPool(
      title: result.title,
      store: result.store,
      unit: result.unit.isEmpty ? 'unit' : result.unit,
      unitPrice: result.unitPrice,
      soloPrice: result.soloPrice,
      targetQty: result.targetQty,
      deadline: deadline,
      note: result.note,
    );
    if (!mounted) return;
    setState(() => _pools = FriendService.instance.poolsNow);
    AppToast.success(context, 'Pool started · friends can add their share');
  }

  Future<void> _joinPool(BulkPool pool) async {
    final qty = TextEditingController(
        text: '${pool.memberQty(_myPeer) > 0 ? pool.memberQty(_myPeer) : 1}');
    String? error;
    final result = await showDialog<({int qty, String? error})>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setLocal) => AlertDialog(
          backgroundColor: AppTheme.card,
          title: Text('Join ${pool.title}',
              style: const TextStyle(
                  fontSize: 17, fontWeight: FontWeight.bold)),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                '\$${pool.unitPrice.toStringAsFixed(2)} per ${pool.unit} · '
                '${pool.totalQty} of ${pool.targetQty} already claimed.',
                style: const TextStyle(
                    color: AppTheme.textMuted, fontSize: 12),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: qty,
                autofocus: true,
                keyboardType: TextInputType.number,
                decoration: InputDecoration(
                  labelText: 'How many ${pool.unit}s?',
                  hintText: 'e.g. 4',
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
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () {
                final n = int.tryParse(qty.text.trim());
                if (n == null || n < 1 || n > 999) {
                  setLocal(() => error = 'Enter 1 to 999');
                  return;
                }
                Navigator.pop(ctx, (qty: n, error: null));
              },
              child: const Text('Add my share'),
            ),
          ],
        ),
      ),
    );
    qty.dispose();
    if (result == null || !mounted) return;
    final ok = await FriendService.instance.joinPool(pool.id, result.qty);
    if (!mounted) return;
    setState(() => _pools = FriendService.instance.poolsNow);
    if (ok) {
      AppToast.success(context,
          '${result.qty} × ${pool.unit} added · \$${(result.qty * pool.unitPrice).toStringAsFixed(2)}');
    } else {
      AppToast.warning(context, 'That pool just closed');
    }
  }

  Future<void> _leavePool(BulkPool pool) async {
    final ok = await FriendService.instance.leavePool(pool.id);
    if (!mounted) return;
    setState(() => _pools = FriendService.instance.poolsNow);
    if (ok) AppToast.info(context, 'Share removed from ${pool.title}');
  }

  Future<void> _closePool(BulkPool pool) async {
    final ok = await FriendService.instance.closePool(pool.id);
    if (!mounted) return;
    setState(() => _pools = FriendService.instance.poolsNow);
    if (ok) AppToast.success(context, 'Marked ordered: ${pool.title}');
  }

  Future<void> _removePool(BulkPool pool) async {
    await FriendService.instance.removePool(pool.id);
    if (!mounted) return;
    setState(() => _pools = FriendService.instance.poolsNow);
    AppToast.info(context, 'Pool removed');
  }

  Future<void> _hidePool(BulkPool pool) async {
    await FriendService.instance.dismissPool(pool.id);
    if (!mounted) return;
    setState(() => _pools = FriendService.instance.poolsNow);
    AppToast.info(context, 'Pool hidden on this phone');
  }

  List<BulkPool> _sorted() {
    final list = List<BulkPool>.from(_pools);
    list.sort((a, b) {
      final byClosed = (a.closed ? 1 : 0).compareTo(b.closed ? 1 : 0);
      if (byClosed != 0) return byClosed;
      return b.updatedAt.compareTo(a.updatedAt);
    });
    return list;
  }

  @override
  Widget build(BuildContext context) {
    final pools = _sorted();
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
                  child: Text('Bulk-buy pooling',
                      style: TextStyle(
                          fontSize: 20,
                          fontWeight: FontWeight.bold,
                          color: AppTheme.textDark)),
                ),
                FilledButton.icon(
                  onPressed: _startPool,
                  style: FilledButton.styleFrom(
                    backgroundColor: AppTheme.primary,
                    foregroundColor: Colors.white,
                    padding: const EdgeInsets.symmetric(horizontal: 12),
                    minimumSize: const Size(0, 36),
                  ),
                  icon: const Icon(Icons.inventory_2, size: 15),
                  label: const Text('Start a pool',
                      style: TextStyle(fontSize: 12)),
                ),
              ],
            ),
            const SizedBox(height: 4),
            const Text(
              'Go in together on bulk prices: friends add their share until '
              'the target is reached, then one of you orders. Pools expire '
              'after their deadline (48h max).',
              style: TextStyle(color: AppTheme.textMuted, fontSize: 11),
            ),
            const SizedBox(height: 14),
            if (pools.isEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 24),
                child: Column(
                  children: [
                    const Icon(Icons.inventory_2_outlined,
                        color: AppTheme.textMuted, size: 36),
                    const SizedBox(height: 8),
                    const Text(
                      'No bulk pools right now. Found a bulk price? Start a '
                      'pool and let friends join in.',
                      textAlign: TextAlign.center,
                      style: TextStyle(color: AppTheme.textMuted, fontSize: 12),
                    ),
                    const SizedBox(height: 12),
                    OutlinedButton.icon(
                      onPressed: _startPool,
                      icon: const Icon(Icons.inventory_2, size: 15),
                      label: const Text('Start a pool'),
                    ),
                  ],
                ),
              )
            else
              ...pools.map(_poolCard),
          ],
        ),
      ),
    );
  }

  Widget _poolCard(BulkPool pool) {
    final mine = pool.createdBy == _myPeer;
    final myQty = pool.memberQty(_myPeer);
    final saving = pool.savings;
    final unitSaving = pool.unitSaving;
    final reached = pool.remaining == 0;
    final progress = pool.progress.clamp(0.0, 1.0).toDouble();
    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: AppTheme.card,
        borderRadius: BorderRadius.circular(14),
        border: pool.closed
            ? Border.all(color: AppTheme.savings.withValues(alpha: 0.5))
            : myQty > 0
                ? Border.all(color: AppTheme.accent.withValues(alpha: 0.5))
                : null,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(
                  pool.closed
                      ? Icons.check_circle
                      : Icons.inventory_2_outlined,
                  color: pool.closed ? AppTheme.savings : AppTheme.accent,
                  size: 18),
              const SizedBox(width: 8),
              Expanded(
                child: Text(pool.title,
                    style: const TextStyle(
                        color: AppTheme.textDark,
                        fontWeight: FontWeight.bold,
                        fontSize: 14)),
              ),
              Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                decoration: BoxDecoration(
                  color: (pool.closed ? AppTheme.savings : AppTheme.warning)
                      .withValues(alpha: 0.14),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Text(pool.closed ? 'Ordered' : pool.leftLabel,
                    style: TextStyle(
                        color:
                            pool.closed ? AppTheme.savings : AppTheme.warning,
                        fontSize: 10,
                        fontWeight: FontWeight.bold)),
              ),
            ],
          ),
          const SizedBox(height: 4),
          Text(
            '\$${pool.unitPrice.toStringAsFixed(2)} per ${pool.unit}'
            '${pool.soloPrice == null ? '' : ' · normally \$${pool.soloPrice!.toStringAsFixed(2)}'}'
            '${pool.store.isEmpty ? '' : ' · ${pool.store}'}',
            style: const TextStyle(color: AppTheme.textMuted, fontSize: 11),
          ),
          if (unitSaving != null) ...[
            const SizedBox(height: 3),
            Text(
              'Save \$${unitSaving.toStringAsFixed(2)} per ${pool.unit}'
              ' · total saving \$${(saving ?? 0).toStringAsFixed(2)}',
              style: const TextStyle(
                  color: AppTheme.savings,
                  fontSize: 11.5,
                  fontWeight: FontWeight.w600),
            ),
          ],
          if (pool.note.isNotEmpty) ...[
            const SizedBox(height: 4),
            Text(pool.note,
                style: const TextStyle(
                    color: AppTheme.textDark, fontSize: 12.5, height: 1.3)),
          ],
          const SizedBox(height: 8),
          ClipRRect(
            borderRadius: BorderRadius.circular(4),
            child: LinearProgressIndicator(
              value: progress,
              minHeight: 6,
              backgroundColor: AppTheme.bg,
              color: reached ? AppTheme.savings : AppTheme.accent,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            '${pool.totalQty} of ${pool.targetQty} ${pool.unit}s · '
            '${reached ? 'Target reached!' : '${pool.remaining} to go'} · '
            'pool total \$${pool.totalCost.toStringAsFixed(2)}',
            style: const TextStyle(color: AppTheme.textMuted, fontSize: 11),
          ),
          if (pool.members.isNotEmpty) ...[
            const SizedBox(height: 6),
            Wrap(
              spacing: 5,
              runSpacing: 4,
              children: [
                for (final m in pool.members)
                  Container(
                    padding: const EdgeInsets.symmetric(
                        horizontal: 7, vertical: 2),
                    decoration: BoxDecoration(
                      color: AppTheme.bg,
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Text(
                      '${m.peerId == _myPeer ? 'You' : m.name} × ${m.qty}'
                      ' · \$${(m.qty * pool.unitPrice).toStringAsFixed(2)}',
                      style: const TextStyle(
                          color: AppTheme.textDark, fontSize: 10),
                    ),
                  ),
              ],
            ),
          ],
          const SizedBox(height: 8),
          Wrap(
            spacing: 6,
            runSpacing: 4,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              if (!pool.closed) ...[
                _chip(myQty > 0 ? 'Change my $myQty' : 'Join pool',
                    Icons.add_shopping_cart, AppTheme.accent,
                    () => _joinPool(pool)),
                if (myQty > 0)
                  _chip('Leave', Icons.remove_shopping_cart, AppTheme.warning,
                      () => _leavePool(pool)),
                if (mine)
                  _chip('Mark ordered', Icons.check_circle, AppTheme.savings,
                      () => _closePool(pool)),
              ],
              if (mine)
                _chip('Remove', Icons.delete_outline, AppTheme.warning,
                    () => _removePool(pool)),
              if (!mine)
                _chip('Hide', Icons.visibility_off, AppTheme.textMuted,
                    () => _hidePool(pool)),
            ],
          ),
          if (myQty > 0 && !pool.closed) ...[
            const SizedBox(height: 4),
            Text(
              'Your share: ${myQty} × ${pool.unit} = '
              '\$${(myQty * pool.unitPrice).toStringAsFixed(2)}',
              style: const TextStyle(
                  color: AppTheme.accent,
                  fontSize: 11,
                  fontWeight: FontWeight.w600),
            ),
          ],
        ],
      ),
    );
  }

  Widget _chip(
      String label, IconData icon, Color color, VoidCallback onTap) {
    return ActionChip(
      avatar: Icon(icon, color: color, size: 13),
      label: Text(label, style: const TextStyle(fontSize: 10)),
      backgroundColor: color.withValues(alpha: 0.10),
      side: BorderSide.none,
      visualDensity: VisualDensity.compact,
      onPressed: onTap,
    );
  }
}
