// Family Savings, rebuilt as an extension.
//
// This UI was formerly the app's built-in Family Savings screen and now
// lives only here, in interpreted Dart, wired to the real app data through
// the host's `transactions` and `profile` surfaces: the balance and goal
// from `hostSavingsBalance` / `hostSavingsGoal`, setting them with
// `hostSetSavingsBalance` / `hostSetSavingsGoal`, moving money in with
// `hostBuckYourself`, and shortcuts through `hostNavigate`.
//
// AppTheme is not bridged, so the app colors are inlined as constants.

import 'package:flutter/material.dart';

import 'ext_api.dart';

void main() {}

Widget build(BuildContext context) => const SavingsScreen();

// The app's theme colors (lib/theme/app_theme.dart), inlined. AppTheme is
// not available to extensions.
const Color kPrimary = Color(0xFF9333EA);
const Color kBg = Color(0xFF000000);
const Color kCard = Color(0xFF1A1025);
const Color kTextDark = Color(0xFFF2F2F7);
const Color kTextMuted = Color(0xFF98989D);
const Color kSavings = Color(0xFF34C759);
const Color kLocked = Color(0xFF3A3A3C);

String _fmt(num v) {
  if (v >= 1000) {
    return v.toStringAsFixed(0).replaceAllMapped(
        RegExp(r'(\d{1,3})(?=(\d{3})+(?!\d))'), (m) => '${m[1]},');
  }
  return v.toStringAsFixed(2);
}

class SavingsScreen extends StatefulWidget {
  const SavingsScreen({super.key});

  @override
  State<SavingsScreen> createState() => _SavingsScreenState();
}

class _SavingsScreenState extends State<SavingsScreen> {
  double _balance = 0;
  double _goal = 0;

  @override
  void initState() {
    super.initState();
    _reload();
  }

  void _reload() {
    try {
      final balance = hostSavingsBalance;
      final goal = hostSavingsGoal;
      if (!mounted) return;
      setState(() {
        _balance = balance;
        _goal = goal;
      });
    } catch (_) {}
  }

  void _toast(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _setBalance() async {
    final ctrl = TextEditingController(text: _balance.toStringAsFixed(2));
    final v = await showDialog<double>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: kCard,
        title: const Text('Set Savings Balance',
            style: TextStyle(color: kTextDark)),
        content: TextField(
          controller: ctrl,
          keyboardType: TextInputType.number,
          style: const TextStyle(color: kTextDark),
          decoration: const InputDecoration(prefixText: '\$ '),
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('Cancel')),
          TextButton(
              onPressed: () {
                final p = double.tryParse(ctrl.text);
                if (p != null) Navigator.pop(ctx, p);
              },
              child: const Text('Save')),
        ],
      ),
    );
    ctrl.dispose();
    if (v == null) return;
    try {
      await hostSetSavingsBalance(v);
    } catch (e) {
      _toast(e.toString().replaceFirst('Exception: ', ''));
    }
    _reload();
  }

  Future<void> _editGoal() async {
    final ctrl = TextEditingController(text: _goal.toStringAsFixed(0));
    final v = await showDialog<double>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: kCard,
        title: const Text('Set Savings Goal',
            style: TextStyle(color: kTextDark)),
        content: TextField(
          controller: ctrl,
          keyboardType: TextInputType.number,
          style: const TextStyle(color: kTextDark),
          decoration: const InputDecoration(prefixText: '\$ '),
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('Cancel')),
          TextButton(
              onPressed: () {
                final p = double.tryParse(ctrl.text);
                if (p != null && p > 0) Navigator.pop(ctx, p);
              },
              child: const Text('Save')),
        ],
      ),
    );
    ctrl.dispose();
    if (v == null) return;
    try {
      await hostSetSavingsGoal(v);
    } catch (e) {
      _toast(e.toString().replaceFirst('Exception: ', ''));
    }
    _reload();
  }

  Future<void> _buckYourself() async {
    final ctrl = TextEditingController(text: '100');
    final v = await showDialog<double>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: kCard,
        title: const Text('Buck Yourself',
            style: TextStyle(color: kTextDark)),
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
                final p = double.tryParse(ctrl.text);
                if (p != null && p > 0) Navigator.pop(ctx, p);
              },
              child: const Text('Move')),
        ],
      ),
    );
    ctrl.dispose();
    if (v == null) return;
    try {
      await hostBuckYourself(v);
    } catch (e) {
      _toast(e.toString().replaceFirst('Exception: ', ''));
    }
    _reload();
  }

  Future<void> _go(String route) async {
    try {
      await hostNavigate(route);
    } catch (_) {}
  }

  @override
  Widget build(BuildContext context) {
    final hasGoal = _goal > 0;
    final effectiveGoal = hasGoal ? _goal : 1.0;
    final progress = (_balance / effectiveGoal).clamp(0.0, 1.0);
    final remaining = hasGoal ? _goal - _balance : 0.0;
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
                    color: Colors.white, size: 20),
              ),
              const SizedBox(width: 4),
              const Text('Family Savings',
                  style: TextStyle(
                      fontSize: 20,
                      fontWeight: FontWeight.bold,
                      color: kTextDark)),
            ],
          ),
          const SizedBox(height: 12),
          Container(
            padding: const EdgeInsets.all(24),
            decoration: BoxDecoration(
                color: kCard, borderRadius: BorderRadius.circular(16)),
            child: Column(
              children: [
                Container(
                  width: 80,
                  height: 80,
                  decoration: BoxDecoration(
                    color: kPrimary.withValues(alpha: 0.12),
                    borderRadius: BorderRadius.circular(40),
                  ),
                  child: const Icon(Icons.sentiment_very_dissatisfied,
                      color: kTextMuted, size: 44),
                ),
                const SizedBox(height: 12),
                const Text('Family Savings',
                    style: TextStyle(
                        fontWeight: FontWeight.bold,
                        fontSize: 18,
                        color: kTextDark)),
                const SizedBox(height: 4),
                const Text('Locked in — cannot be withdrawn',
                    style: TextStyle(color: kTextMuted, fontSize: 12)),
                const SizedBox(height: 16),
                Text(
                  '\$${_fmt(_balance)}',
                  style: const TextStyle(
                      fontSize: 40,
                      fontWeight: FontWeight.bold,
                      color: kSavings),
                ),
                const SizedBox(height: 4),
                const Text('Bucked Dry',
                    style: TextStyle(
                        color: kTextMuted,
                        fontSize: 13,
                        fontWeight: FontWeight.w600)),
                const SizedBox(height: 16),
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                  children: List.generate(4, (i) {
                    final reached = i == 0;
                    return Icon(
                      reached ? Icons.check_circle : Icons.lock,
                      color: reached ? kSavings : kLocked,
                      size: 24,
                    );
                  }),
                ),
                const SizedBox(height: 12),
                ClipRRect(
                  borderRadius: BorderRadius.circular(6),
                  child: LinearProgressIndicator(
                    value: progress.toDouble(),
                    minHeight: 8,
                    backgroundColor: kBg,
                    valueColor:
                        const AlwaysStoppedAnimation(kSavings),
                  ),
                ),
                const SizedBox(height: 8),
                Text(
                  hasGoal
                      ? '\$${_fmt(remaining)} to next goal'
                      : 'Tap Set Goal to define your target',
                  style:
                      const TextStyle(color: kTextMuted, fontSize: 13),
                ),
              ],
            ),
          ),
          const SizedBox(height: 16),
          Row(
            children: [
              Expanded(
                child: ElevatedButton.icon(
                  onPressed: _editGoal,
                  icon: const Icon(Icons.flag),
                  label: const Text('Set Goal'),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: ElevatedButton.icon(
                  onPressed: _setBalance,
                  icon: const Icon(Icons.edit),
                  label: const Text('Set Balance'),
                ),
              ),
            ],
          ),
          const SizedBox(height: 16),
          _actionTile(
            icon: Icons.savings_outlined,
            title: 'Buck Yourself',
            subtitle: 'Move money to Family Savings',
            onTap: _buckYourself,
          ),
          _actionTile(
            icon: Icons.receipt_long_outlined,
            title: 'View Transactions',
            subtitle: 'See your recent activity',
            onTap: () => _go('/extensions'),
          ),
        ],
      ),
    );
  }

  Widget _actionTile({
    required IconData icon,
    required String title,
    required String subtitle,
    required VoidCallback onTap,
  }) {
    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      decoration: BoxDecoration(
          color: kCard, borderRadius: BorderRadius.circular(14)),
      child: ListTile(
        contentPadding:
            const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
        leading: CircleAvatar(
          backgroundColor: kPrimary.withValues(alpha: 0.12),
          child: Icon(icon, color: kPrimary),
        ),
        title: Text(title,
            style: const TextStyle(
                fontWeight: FontWeight.w600, color: kTextDark)),
        subtitle:
            Text(subtitle, style: const TextStyle(color: kTextMuted, fontSize: 13)),
        trailing: const Icon(Icons.chevron_right, color: kTextMuted),
        onTap: onTap,
      ),
    );
  }
}
