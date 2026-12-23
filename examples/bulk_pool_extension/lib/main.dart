// Bulk-buy pooling, rebuilt as an extension.
//
// This UI was formerly the app's built-in Bulk pool screen and now lives
// only here, in interpreted Dart, wired to the real pools through the
// host's `social` surface: pools are read with `hostPools`, started with
// `hostCreatePool`, joined with `hostJoinPool`, left with `hostLeavePool`
// and closed with `hostClosePool`. What an extension starts is broadcast
// to friends exactly like the host does.
//
// AppTheme is not bridged, so the app colors are inlined as constants.

import 'package:flutter/material.dart';

import 'ext_api.dart';

void main() {}

Widget build(BuildContext context) => const BulkPoolScreen();

// The app's theme colors (lib/theme/app_theme.dart), inlined. AppTheme is
// not available to extensions.
const Color kPrimary = Color(0xFF9333EA);
const Color kAccent = Color(0xFFA855F7);
const Color kBg = Color(0xFF000000);
const Color kCard = Color(0xFF1A1025);
const Color kTextDark = Color(0xFFF2F2F7);
const Color kTextMuted = Color(0xFF98989D);
const Color kSavings = Color(0xFF34C759);
const Color kWarning = Color(0xFFFF9500);

class BulkPoolScreen extends StatefulWidget {
  const BulkPoolScreen({super.key});

  @override
  State<BulkPoolScreen> createState() => _BulkPoolScreenState();
}

class _BulkPoolScreenState extends State<BulkPoolScreen> {
  List<Map<String, dynamic>> _pools = [];

  @override
  void initState() {
    super.initState();
    _reload();
  }

  void _reload() {
    try {
      setState(() => _pools = hostPools());
    } catch (_) {}
  }

  List<Map<String, dynamic>> _sorted() {
    final list = List<Map<String, dynamic>>.from(_pools);
    list.sort((a, b) {
      final byClosed = ((a['closed'] == true) ? 1 : 0)
          .compareTo((b['closed'] == true) ? 1 : 0);
      if (byClosed != 0) return byClosed;
      return (b['updatedAt'] as int).compareTo(a['updatedAt'] as int);
    });
    return list;
  }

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
    final result = await showDialog<List<Object?>>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setLocal) => AlertDialog(
          backgroundColor: kCard,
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
                  style: TextStyle(color: kTextMuted, fontSize: 12),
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
                    style: TextStyle(color: kTextMuted, fontSize: 11)),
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
                                    : kTextDark)),
                        selected: hoursIndex == i,
                        selectedColor: kAccent,
                        backgroundColor: kBg,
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
                        style: const TextStyle(color: kWarning, fontSize: 12)),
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
                final p = double.tryParse(price.text.trim().replaceAll(',', '.'));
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
                Navigator.pop(ctx, <Object?>[
                  t,
                  store.text.trim(),
                  unit.text.trim(),
                  p,
                  sp,
                  s,
                  hourOptions[hoursIndex],
                  note.text.trim(),
                ]);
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
    final deadline =
        DateTime.now().millisecondsSinceEpoch + (result[6] as int) * 3600000;
    try {
      await hostCreatePool(
        title: result[0] as String,
        store: result[1] as String,
        unit: result[2] as String,
        unitPrice: result[3] as double,
        soloPrice: result[4] as double?,
        targetQty: result[5] as int,
        deadline: deadline,
        note: result[7] as String,
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(e.toString().replaceFirst('Exception: ', ''))));
      return;
    }
    if (!mounted) return;
    _reload();
    ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
        content: Text('Pool started · friends can add their share')));
  }

  Future<void> _joinPool(Map<String, dynamic> pool) async {
    final unit = pool['unit'] as String? ?? 'unit';
    final myQty = (pool['myQty'] as num?)?.toInt() ?? 0;
    final qty = TextEditingController(text: '${myQty > 0 ? myQty : 1}');
    String? error;
    final result = await showDialog<int>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setLocal) => AlertDialog(
          backgroundColor: kCard,
          title: Text('Join ${pool['title']}',
              style: const TextStyle(fontSize: 17, fontWeight: FontWeight.bold)),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                '\$${(pool['unitPrice'] as num).toStringAsFixed(2)} per $unit · '
                '${pool['totalQty']} of ${pool['targetQty']} already claimed.',
                style: const TextStyle(color: kTextMuted, fontSize: 12),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: qty,
                autofocus: true,
                keyboardType: TextInputType.number,
                decoration: InputDecoration(
                  labelText: 'How many ${unit}s?',
                  hintText: 'e.g. 4',
                ),
              ),
              if (error != null)
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: Text(error!,
                      style: const TextStyle(color: kWarning, fontSize: 12)),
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
                Navigator.pop(ctx, n);
              },
              child: const Text('Add my share'),
            ),
          ],
        ),
      ),
    );
    qty.dispose();
    if (result == null || !mounted) return;
    var ok = false;
    try {
      ok = await hostJoinPool(pool['id'] as String, result);
    } catch (_) {}
    if (!mounted) return;
    _reload();
    if (ok) {
      final unitPrice = (pool['unitPrice'] as num).toDouble();
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text(
              '$result × $unit added · \$${(result * unitPrice).toStringAsFixed(2)}')));
    } else {
      ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('That pool just closed')));
    }
  }

  Future<void> _leavePool(Map<String, dynamic> pool) async {
    var ok = false;
    try {
      ok = await hostLeavePool(pool['id'] as String);
    } catch (_) {}
    if (!mounted) return;
    _reload();
    if (ok) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text('Share removed from ${pool['title']}')));
    }
  }

  Future<void> _closePool(Map<String, dynamic> pool) async {
    var ok = false;
    try {
      ok = await hostClosePool(pool['id'] as String);
    } catch (_) {}
    if (!mounted) return;
    _reload();
    if (ok) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text('Marked ordered: ${pool['title']}')));
    }
  }

  Future<void> _removePool(Map<String, dynamic> pool) async {
    try {
      await hostRemovePool(pool['id'] as String);
    } catch (_) {}
    if (!mounted) return;
    _reload();
    ScaffoldMessenger.of(context)
        .showSnackBar(const SnackBar(content: Text('Pool removed')));
  }

  @override
  Widget build(BuildContext context) {
    final pools = _sorted();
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
                  child: Text('Bulk-buy pooling',
                      style: TextStyle(
                          fontSize: 20,
                          fontWeight: FontWeight.bold,
                          color: kTextDark)),
                ),
                FilledButton.icon(
                  onPressed: _startPool,
                  style: FilledButton.styleFrom(
                    backgroundColor: kPrimary,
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
              style: TextStyle(color: kTextMuted, fontSize: 11),
            ),
            const SizedBox(height: 14),
            if (pools.isEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 24),
                child: Column(
                  children: [
                    const Icon(Icons.inventory_2_outlined,
                        color: kTextMuted, size: 36),
                    const SizedBox(height: 8),
                    const Text(
                      'No bulk pools right now. Found a bulk price? Start a '
                      'pool and let friends join in.',
                      textAlign: TextAlign.center,
                      style: TextStyle(color: kTextMuted, fontSize: 12),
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

  Widget _poolCard(Map<String, dynamic> pool) {
    final mine = pool['mine'] == true;
    final myQty = (pool['myQty'] as num?)?.toInt() ?? 0;
    final unit = pool['unit'] as String? ?? 'unit';
    final unitPrice = (pool['unitPrice'] as num?)?.toDouble() ?? 0.0;
    final soloPrice = (pool['soloPrice'] as num?)?.toDouble();
    final savings = (pool['savings'] as num?)?.toDouble();
    final unitSaving = (pool['unitSaving'] as num?)?.toDouble();
    final closed = pool['closed'] == true;
    final reached = (pool['remaining'] as num? ?? 0) == 0;
    final progress =
        ((pool['progress'] as num?)?.toDouble() ?? 0.0).clamp(0.0, 1.0);
    final members = (pool['members'] as List?) ?? const [];
    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: kCard,
        borderRadius: BorderRadius.circular(14),
        border: closed
            ? Border.all(color: kSavings.withValues(alpha: 0.5))
            : myQty > 0
                ? Border.all(color: kAccent.withValues(alpha: 0.5))
                : null,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(
                  closed ? Icons.check_circle : Icons.inventory_2_outlined,
                  color: closed ? kSavings : kAccent,
                  size: 18),
              const SizedBox(width: 8),
              Expanded(
                child: Text(pool['title'] as String? ?? '',
                    style: const TextStyle(
                        color: kTextDark,
                        fontWeight: FontWeight.bold,
                        fontSize: 14)),
              ),
              Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                decoration: BoxDecoration(
                  color: (closed ? kSavings : kWarning).withValues(alpha: 0.14),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Text(closed ? 'Ordered' : (pool['leftLabel'] as String? ?? ''),
                    style: TextStyle(
                        color: closed ? kSavings : kWarning,
                        fontSize: 10,
                        fontWeight: FontWeight.bold)),
              ),
            ],
          ),
          const SizedBox(height: 4),
          Text(
            '\$${unitPrice.toStringAsFixed(2)} per $unit'
            '${soloPrice == null ? '' : ' · normally \$${soloPrice.toStringAsFixed(2)}'}'
            '${(pool['store'] as String? ?? '').isEmpty ? '' : ' · ${pool['store']}'}',
            style: const TextStyle(color: kTextMuted, fontSize: 11),
          ),
          if (unitSaving != null) ...[
            const SizedBox(height: 3),
            Text(
              'Save \$${unitSaving.toStringAsFixed(2)} per $unit'
              ' · total saving \$${(savings ?? 0).toStringAsFixed(2)}',
              style: const TextStyle(
                  color: kSavings,
                  fontSize: 11.5,
                  fontWeight: FontWeight.w600),
            ),
          ],
          if ((pool['note'] as String? ?? '').isNotEmpty) ...[
            const SizedBox(height: 4),
            Text(pool['note'] as String,
                style: const TextStyle(
                    color: kTextDark, fontSize: 12.5, height: 1.3)),
          ],
          const SizedBox(height: 8),
          ClipRRect(
            borderRadius: BorderRadius.circular(4),
            child: LinearProgressIndicator(
              value: progress,
              minHeight: 6,
              backgroundColor: kBg,
              color: reached ? kSavings : kAccent,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            '${pool['totalQty']} of ${pool['targetQty']} ${unit}s · '
            '${reached ? 'Target reached!' : '${pool['remaining']} to go'} · '
            'pool total \$${(pool['totalCost'] as num? ?? 0).toStringAsFixed(2)}',
            style: const TextStyle(color: kTextMuted, fontSize: 11),
          ),
          if (members.isNotEmpty) ...[
            const SizedBox(height: 6),
            Wrap(
              spacing: 5,
              runSpacing: 4,
              children: [
                for (final m in members)
                  Container(
                    padding: const EdgeInsets.symmetric(
                        horizontal: 7, vertical: 2),
                    decoration: BoxDecoration(
                      color: kBg,
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Text(
                      '${(m as Map<String, dynamic>)['name']} × ${m['qty']}'
                      ' · \$${((m['qty'] as num) * unitPrice).toStringAsFixed(2)}',
                      style: const TextStyle(color: kTextDark, fontSize: 10),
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
              if (!closed) ...[
                _chip(myQty > 0 ? 'Change my $myQty' : 'Join pool',
                    Icons.add_shopping_cart, kAccent,
                    () => _joinPool(pool)),
                if (myQty > 0)
                  _chip('Leave', Icons.remove_shopping_cart, kWarning,
                      () => _leavePool(pool)),
                if (mine)
                  _chip('Mark ordered', Icons.check_circle, kSavings,
                      () => _closePool(pool)),
              ],
              if (mine)
                _chip('Remove', Icons.delete_outline, kWarning,
                    () => _removePool(pool)),
            ],
          ),
          if (myQty > 0 && !closed) ...[
            const SizedBox(height: 4),
            Text(
              'Your share: $myQty × $unit = '
              '\$${(myQty * unitPrice).toStringAsFixed(2)}',
              style: const TextStyle(
                  color: kAccent,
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
