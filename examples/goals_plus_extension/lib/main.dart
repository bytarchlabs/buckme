// Goals & Challenges, rebuilt as an extension.
//
// This UI was formerly the app's built-in Goals+ screen and now lives only
// here, in interpreted Dart, wired to the real stores through the host's
// `transactions` surface: the streak summary via `hostSavingsProgress`,
// round-ups via `hostRoundUp` / `hostSetRoundUpEnabled` /
// `hostSetRoundUpStep` / `hostSweepRoundUpPot`, and challenges, wishlist and
// family pledges via their host calls. A pledge contribution moves money
// into Family Savings exactly like the host did.
//
// AppTheme is not bridged, so the app colors are inlined as constants.

import 'package:flutter/material.dart';

import 'ext_api.dart';

void main() {}

Widget build(BuildContext context) => const GoalsPlusScreen();

// The app's theme colors (lib/theme/app_theme.dart), inlined. AppTheme is
// not available to extensions.
const Color kPrimary = Color(0xFF9333EA);
const Color kBg = Color(0xFF000000);
const Color kCard = Color(0xFF1A1025);
const Color kTextDark = Color(0xFFF2F2F7);
const Color kTextMuted = Color(0xFF98989D);
const Color kSavings = Color(0xFF34C759);
const Color kWarning = Color(0xFFFF9500);

String _fmt(num v) {
  if (v >= 1000) {
    return v.toStringAsFixed(0).replaceAllMapped(
        RegExp(r'(\d{1,3})(?=(\d{3})+(?!\d))'), (m) => '${m[1]},');
  }
  return v.toStringAsFixed(2);
}

class GoalsPlusScreen extends StatefulWidget {
  const GoalsPlusScreen({super.key});

  @override
  State<GoalsPlusScreen> createState() => _GoalsPlusScreenState();
}

class _GoalsPlusScreenState extends State<GoalsPlusScreen> {
  Map<String, dynamic> _progress = {};
  Map<String, dynamic> _roundUp = {};
  List<Map<String, dynamic>> _challenges = [];
  List<Map<String, dynamic>> _wishlist = [];
  List<Map<String, dynamic>> _pledges = [];

  @override
  void initState() {
    super.initState();
    _reload();
  }

  void _reload() {
    try {
      final progress = hostSavingsProgress();
      final roundUp = hostRoundUp();
      final challenges = hostChallenges();
      final wishlist = hostWishlist();
      final pledges = hostPledges();
      if (!mounted) return;
      setState(() {
        _progress = progress;
        _roundUp = roundUp;
        _challenges = challenges;
        _wishlist = wishlist;
        _pledges = pledges;
      });
    } catch (_) {}
  }

  void _toast(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(message)));
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: kBg,
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Row(
            children: [
              IconButton(
                onPressed: () => Navigator.pop(context),
                icon: const Icon(Icons.arrow_back_ios_new,
                    color: kTextDark, size: 20),
              ),
              const SizedBox(width: 4),
              const Text('Goals & Challenges',
                  style: TextStyle(
                      fontSize: 20,
                      fontWeight: FontWeight.bold,
                      color: kTextDark)),
            ],
          ),
          const SizedBox(height: 14),
          // --- streak ---
          Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
                color: kCard, borderRadius: BorderRadius.circular(14)),
            child: Row(
              children: [
                const Icon(Icons.local_fire_department,
                    color: kWarning, size: 26),
                const SizedBox(width: 12),
                Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('${_progress['streakDays'] ?? 0} days',
                        style: const TextStyle(
                            color: kTextDark,
                            fontSize: 20,
                            fontWeight: FontWeight.bold)),
                    const Text('saving streak',
                        style:
                            TextStyle(color: kTextMuted, fontSize: 12)),
                  ],
                ),
                const Spacer(),
                Column(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    Text('\$${_fmt((_progress['totalSaved'] as num?) ?? 0)}',
                        style: const TextStyle(
                            color: kSavings,
                            fontSize: 18,
                            fontWeight: FontWeight.bold)),
                    const Text('all time saved',
                        style:
                            TextStyle(color: kTextMuted, fontSize: 11)),
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(height: 14),
          // --- round-ups ---
          _roundUpCard(),
          const SizedBox(height: 16),
          // --- challenges ---
          _sectionHeader('Challenges', Icons.emoji_events, _addChallenge),
          const SizedBox(height: 8),
          if (_challenges.isEmpty)
            _emptyCard('No challenges yet — start one!')
          else
            ..._challenges.map(_challengeTile),
          const SizedBox(height: 16),
          // --- wishlist ---
          _sectionHeader('Wishlist', Icons.shopping_bag, _addWish),
          const SizedBox(height: 8),
          if (_wishlist.isEmpty)
            _emptyCard('Nothing on your wishlist yet')
          else
            ..._wishlist.map(_wishTile),
          const SizedBox(height: 16),
          // --- pledges ---
          _sectionHeader('Family pledges', Icons.people, _addPledge),
          const SizedBox(height: 8),
          if (_pledges.isEmpty)
            _emptyCard('No pledges yet — add a family member')
          else
            ..._pledges.map(_pledgeTile),
          const SizedBox(height: 24),
        ],
      ),
    );
  }

  Widget _roundUpCard() {
    final enabled = _roundUp['enabled'] == true;
    final step = ((_roundUp['step'] as num?) ?? 0.5).toDouble();
    final pot = ((_roundUp['pot'] as num?) ?? 0).toDouble();
    final total = ((_roundUp['total'] as num?) ?? 0).toDouble();
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
          color: kCard, borderRadius: BorderRadius.circular(14)),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(Icons.currency_exchange, color: kSavings, size: 20),
              const SizedBox(width: 8),
              const Text('Round-up savings',
                  style: TextStyle(
                      color: kTextDark,
                      fontWeight: FontWeight.bold,
                      fontSize: 15)),
              const Spacer(),
              Switch(
                value: enabled,
                activeThumbColor: kSavings,
                onChanged: (v) async {
                  try {
                    await hostSetRoundUpEnabled(v);
                  } catch (_) {}
                  _reload();
                },
              ),
            ],
          ),
          const SizedBox(height: 6),
          const Text(
              'Round each expense up and save the spare change automatically.',
              style: TextStyle(color: kTextMuted, fontSize: 12)),
          const SizedBox(height: 12),
          Row(
            children: [
              const Text('Nearest: ',
                  style: TextStyle(color: kTextMuted, fontSize: 12)),
              for (final s in [0.50, 1.0])
                Padding(
                  padding: const EdgeInsets.only(right: 6),
                  child: ChoiceChip(
                    label: Text(s == 0.50 ? '50¢' : '\$1',
                        style: TextStyle(
                            color: step == s ? Colors.white : kTextDark,
                            fontSize: 11)),
                    selected: step == s,
                    selectedColor: kPrimary,
                    backgroundColor: kCard,
                    onSelected: (_) async {
                      try {
                        await hostSetRoundUpStep(s);
                      } catch (_) {}
                      _reload();
                    },
                  ),
                ),
            ],
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text('Pot',
                        style: TextStyle(color: kTextMuted, fontSize: 11)),
                    Text('\$${_fmt(pot)}',
                        style: const TextStyle(
                            color: kSavings,
                            fontSize: 18,
                            fontWeight: FontWeight.bold)),
                  ],
                ),
              ),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text('All time',
                        style: TextStyle(color: kTextMuted, fontSize: 11)),
                    Text('\$${_fmt(total)}',
                        style: const TextStyle(
                            color: kTextDark,
                            fontSize: 16,
                            fontWeight: FontWeight.bold)),
                  ],
                ),
              ),
              ElevatedButton(
                onPressed: pot <= 0
                    ? null
                    : () async {
                        double amount = 0;
                        try {
                          amount = await hostSweepRoundUpPot();
                        } catch (_) {}
                        _reload();
                        _toast('Swept \$${_fmt(amount)} into savings');
                      },
                style: ElevatedButton.styleFrom(
                    padding: const EdgeInsets.symmetric(
                        horizontal: 12, vertical: 8)),
                child: const Text('Sweep', style: TextStyle(fontSize: 12)),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _sectionHeader(String title, IconData icon, VoidCallback onAdd) {
    return Row(
      children: [
        Icon(icon, color: kPrimary, size: 18),
        const SizedBox(width: 6),
        Text(title,
            style: const TextStyle(
                color: kTextDark,
                fontWeight: FontWeight.bold,
                fontSize: 15)),
        const Spacer(),
        IconButton(
            onPressed: onAdd,
            icon: const Icon(Icons.add, color: kPrimary),
            tooltip: 'Add'),
      ],
    );
  }

  Widget _emptyCard(String text) {
    return Container(
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
          color: kCard, borderRadius: BorderRadius.circular(12)),
      child: Center(
          child: Text(text,
              style: const TextStyle(color: kTextMuted, fontSize: 13))),
    );
  }

  Widget _challengeTile(Map<String, dynamic> c) {
    final expected = ((c['expectedSaved'] as num?) ?? 0).toDouble();
    final saved = ((_progress['totalSaved'] as num?) ?? 0).toDouble();
    final progress = expected > 0 ? (saved / expected).clamp(0.0, 1.0) : 0.0;
    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
          color: kCard, borderRadius: BorderRadius.circular(12)),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                  child: Text(c['title'] as String? ?? '',
                      style: const TextStyle(
                          color: kTextDark,
                          fontWeight: FontWeight.bold,
                          fontSize: 14))),
              Text('Week ${c['weekNumber'] ?? 1}',
                  style: const TextStyle(color: kPrimary, fontSize: 12)),
              IconButton(
                icon: const Icon(Icons.delete_outline,
                    color: kTextMuted, size: 18),
                onPressed: () async {
                  try {
                    await hostRemoveChallenge(c['id'] as String);
                  } catch (_) {}
                  _reload();
                },
              ),
            ],
          ),
          const SizedBox(height: 6),
          ClipRRect(
            borderRadius: BorderRadius.circular(5),
            child: LinearProgressIndicator(
              value: progress.toDouble(),
              minHeight: 6,
              backgroundColor: kBg,
              valueColor: const AlwaysStoppedAnimation(kSavings),
            ),
          ),
          const SizedBox(height: 6),
          Text(
            'Saved \$${_fmt(saved)} of \$${_fmt(expected)} expected by now · target \$${_fmt((c['target'] as num?) ?? 0)}',
            style: const TextStyle(color: kTextMuted, fontSize: 11),
          ),
        ],
      ),
    );
  }

  Widget _wishTile(Map<String, dynamic> w) {
    final bought = w['bought'] == true;
    final note = w['note'] as String? ?? '';
    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      decoration: BoxDecoration(
          color: kCard, borderRadius: BorderRadius.circular(12)),
      child: ListTile(
        leading: Icon(
            bought ? Icons.check_circle : Icons.radio_button_unchecked,
            color: bought ? kSavings : kPrimary),
        title: Text(w['title'] as String? ?? '',
            style: TextStyle(
                color: kTextDark,
                fontSize: 14,
                decoration: bought ? TextDecoration.lineThrough : null)),
        subtitle: Text(note.isEmpty ? 'Wishlist' : note,
            style: const TextStyle(color: kTextMuted, fontSize: 12)),
        trailing: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text('\$${_fmt((w['price'] as num?) ?? 0)}',
                style: const TextStyle(
                    color: kTextDark, fontWeight: FontWeight.bold)),
            IconButton(
              icon: const Icon(Icons.delete_outline,
                  color: kTextMuted, size: 18),
              onPressed: () async {
                try {
                  await hostRemoveWish(w['id'] as String);
                } catch (_) {}
                _reload();
              },
            ),
          ],
        ),
        onTap: () async {
          try {
            await hostToggleWishBought(w['id'] as String);
          } catch (_) {}
          _reload();
        },
      ),
    );
  }

  Widget _pledgeTile(Map<String, dynamic> p) {
    final pledged = ((p['pledged'] as num?) ?? 0).toDouble();
    final given = ((p['given'] as num?) ?? 0).toDouble();
    final progress = pledged > 0 ? (given / pledged).clamp(0.0, 1.0) : 0.0;
    final name = p['name'] as String? ?? '';
    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
          color: kCard, borderRadius: BorderRadius.circular(12)),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              CircleAvatar(
                radius: 16,
                backgroundColor: kPrimary.withValues(alpha: 0.2),
                child: Text(name.isEmpty ? '?' : name[0].toUpperCase(),
                    style: const TextStyle(color: kPrimary, fontSize: 13)),
              ),
              const SizedBox(width: 10),
              Expanded(
                  child: Text(name,
                      style: const TextStyle(
                          color: kTextDark,
                          fontWeight: FontWeight.bold,
                          fontSize: 14))),
              Text('\$${_fmt(given)} / \$${_fmt(pledged)}',
                  style: const TextStyle(color: kSavings, fontSize: 12)),
              IconButton(
                icon: const Icon(Icons.delete_outline,
                    color: kTextMuted, size: 18),
                onPressed: () async {
                  try {
                    await hostRemovePledge(p['id'] as String);
                  } catch (_) {}
                  _reload();
                },
              ),
            ],
          ),
          const SizedBox(height: 8),
          ClipRRect(
            borderRadius: BorderRadius.circular(5),
            child: LinearProgressIndicator(
              value: progress.toDouble(),
              minHeight: 6,
              backgroundColor: kBg,
              valueColor: const AlwaysStoppedAnimation(kSavings),
            ),
          ),
          const SizedBox(height: 6),
          Align(
            alignment: Alignment.centerRight,
            child: TextButton(
              onPressed: () => _givePledge(p),
              child: const Text('Record contribution',
                  style: TextStyle(fontSize: 12)),
            ),
          ),
        ],
      ),
    );
  }

  Future<void> _givePledge(Map<String, dynamic> p) async {
    final ctrl = TextEditingController();
    final v = await showDialog<double>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: kCard,
        title: Text('Contribution from ${p['name']}',
            style: const TextStyle(color: kTextDark, fontSize: 16)),
        content: TextField(
          controller: ctrl,
          autofocus: true,
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          style: const TextStyle(color: kTextDark),
          decoration: const InputDecoration(prefixText: '\$ '),
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('Cancel')),
          TextButton(
            onPressed: () {
              final n = double.tryParse(ctrl.text);
              if (n != null && n > 0) Navigator.pop(ctx, n);
            },
            child: const Text('Add'),
          ),
        ],
      ),
    );
    ctrl.dispose();
    if (v == null) return;
    try {
      await hostGivePledge(p['id'] as String, v);
    } catch (e) {
      _toast(e.toString().replaceFirst('Exception: ', ''));
      return;
    }
    _reload();
    _toast('Contribution recorded');
  }

  Future<void> _addChallenge() async {
    String kind = 'weekly52';
    final titleCtrl = TextEditingController(text: '52-week challenge');
    final targetCtrl = TextEditingController(text: '1378');
    final picked = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDlg) => AlertDialog(
          backgroundColor: kCard,
          title: const Text('New challenge',
              style: TextStyle(color: kTextDark)),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              for (final k in ['weekly52', 'nospend', 'custom'])
                RadioListTile<String>(
                  value: k,
                  groupValue: kind,
                  title: Text(
                      k == 'weekly52'
                          ? '52-week ladder'
                          : k == 'nospend'
                              ? 'No-spend challenge'
                              : 'Custom target',
                      style:
                          const TextStyle(color: kTextDark, fontSize: 14)),
                  onChanged: (v) {
                    setDlg(() {
                      kind = v ?? 'custom';
                      titleCtrl.text = k == 'weekly52'
                          ? '52-week challenge'
                          : k == 'nospend'
                              ? 'No-spend challenge'
                              : 'My challenge';
                      targetCtrl.text = k == 'weekly52'
                          ? '1378'
                          : k == 'nospend'
                              ? '200'
                              : '500';
                    });
                  },
                ),
              TextField(
                  controller: titleCtrl,
                  style: const TextStyle(color: kTextDark),
                  decoration: const InputDecoration(
                      labelText: 'Name',
                      labelStyle: TextStyle(color: kTextMuted))),
              TextField(
                  controller: targetCtrl,
                  keyboardType: TextInputType.number,
                  style: const TextStyle(color: kTextDark),
                  decoration: const InputDecoration(
                      labelText: 'Target amount',
                      prefixText: '\$ ',
                      labelStyle: TextStyle(color: kTextMuted))),
            ],
          ),
          actions: [
            TextButton(
                onPressed: () => Navigator.pop(ctx, false),
                child: const Text('Cancel')),
            TextButton(
                onPressed: () => Navigator.pop(ctx, true),
                child: const Text('Start')),
          ],
        ),
      ),
    );
    final title = titleCtrl.text.trim();
    final target = double.tryParse(targetCtrl.text) ?? 0;
    titleCtrl.dispose();
    targetCtrl.dispose();
    if (picked != true || target <= 0) return;
    try {
      await hostAddChallenge(
          title: title.isEmpty ? 'Challenge' : title,
          target: target,
          kind: kind);
    } catch (e) {
      _toast(e.toString().replaceFirst('Exception: ', ''));
      return;
    }
    _reload();
  }

  Future<void> _addWish() async {
    final title = TextEditingController();
    final price = TextEditingController();
    final note = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: kCard,
        title:
            const Text('Add to wishlist', style: TextStyle(color: kTextDark)),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
                controller: title,
                autofocus: true,
                style: const TextStyle(color: kTextDark),
                decoration: const InputDecoration(
                    labelText: 'What do you want?',
                    labelStyle: TextStyle(color: kTextMuted))),
            TextField(
                controller: price,
                keyboardType:
                    const TextInputType.numberWithOptions(decimal: true),
                style: const TextStyle(color: kTextDark),
                decoration: const InputDecoration(
                    labelText: 'Price',
                    prefixText: '\$ ',
                    labelStyle: TextStyle(color: kTextMuted))),
            TextField(
                controller: note,
                style: const TextStyle(color: kTextDark),
                decoration: const InputDecoration(
                    labelText: 'Note (optional)',
                    labelStyle: TextStyle(color: kTextMuted))),
          ],
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Cancel')),
          TextButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Add')),
        ],
      ),
    );
    final t = title.text.trim();
    final p = double.tryParse(price.text) ?? 0;
    final n = note.text.trim();
    title.dispose();
    price.dispose();
    note.dispose();
    if (ok != true || t.isEmpty) return;
    try {
      await hostAddWish(title: t, price: p, note: n);
    } catch (_) {}
    _reload();
  }

  Future<void> _addPledge() async {
    final name = TextEditingController();
    final amount = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: kCard,
        title: const Text('Family pledge',
            style: TextStyle(color: kTextDark)),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
                controller: name,
                autofocus: true,
                style: const TextStyle(color: kTextDark),
                decoration: const InputDecoration(
                    labelText: 'Name',
                    labelStyle: TextStyle(color: kTextMuted))),
            TextField(
                controller: amount,
                keyboardType:
                    const TextInputType.numberWithOptions(decimal: true),
                style: const TextStyle(color: kTextDark),
                decoration: const InputDecoration(
                    labelText: 'Pledged amount',
                    prefixText: '\$ ',
                    labelStyle: TextStyle(color: kTextMuted))),
          ],
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Cancel')),
          TextButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Add')),
        ],
      ),
    );
    final n = name.text.trim();
    final a = double.tryParse(amount.text) ?? 0;
    name.dispose();
    amount.dispose();
    if (ok != true || n.isEmpty) return;
    try {
      await hostAddPledge(name: n, pledged: a);
    } catch (_) {}
    _reload();
  }
}
