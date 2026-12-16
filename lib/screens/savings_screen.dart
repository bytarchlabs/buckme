import 'package:flutter/material.dart';
import 'package:buckme_savings/theme/app_theme.dart';

import 'package:buckme_savings/storage/user_prefs.dart';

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
    _load();
  }

  Future<void> _load() async {
    final b = await UserPrefs.getSavingsBalance();
    final g = await UserPrefs.getSavingsGoal();
    if (mounted) setState(() {
      _balance = b;
      _goal = g;
    });
  }

  double get _effectiveGoal => _goal > 0 ? _goal : 1;

  Future<void> _editGoal() async {
    final ctrl = TextEditingController(text: _goal.toStringAsFixed(0));
    final v = await showDialog<double>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: AppTheme.card,
        title: const Text('Set Savings Goal', style: TextStyle(color: AppTheme.textDark)),
        content: TextField(
          controller: ctrl,
          keyboardType: TextInputType.number,
          style: const TextStyle(color: AppTheme.textDark),
          decoration: const InputDecoration(prefixText: '\$ '),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
          TextButton(onPressed: () {
            final p = double.tryParse(ctrl.text);
            if (p != null && p > 0) Navigator.pop(ctx, p);
          }, child: const Text('Save')),
        ],
      ),
    );
    if (v != null) {
      await UserPrefs.saveSavingsGoal(v);
      if (mounted) setState(() => _goal = v);
    }
  }

  @override
  Widget build(BuildContext context) {
    final balance = _balance;
    final goal = _goal;
    final hasGoal = goal > 0;
    final effectiveGoal = hasGoal ? goal : 1.0;
    final progress = (balance / effectiveGoal).clamp(0.0, 1.0);
    final remaining = hasGoal ? goal - balance : 0.0;

    return Scaffold(
      backgroundColor: AppTheme.bg,
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Row(
            children: [
              IconButton(
                onPressed: () => Navigator.pop(context),
                icon: const Icon(Icons.arrow_back_ios_new, color: Colors.white, size: 20),
              ),
              const SizedBox(width: 4),
              const Text('Family Savings', style: TextStyle(fontSize: 20, fontWeight: FontWeight.bold, color: AppTheme.textDark)),
            ],
          ),
          const SizedBox(height: 12),
          // Balance card
          Container(
            padding: const EdgeInsets.all(24),
            decoration: BoxDecoration(
              color: AppTheme.card,
              borderRadius: BorderRadius.circular(16),
            ),
            child: Column(
              children: [
                // mascot
                Container(
                  width: 80,
                  height: 80,
                  decoration: BoxDecoration(
                    color: AppTheme.primary.withValues(alpha: 0.12),
                    borderRadius: BorderRadius.circular(40),
                  ),
                  child: const Icon(Icons.sentiment_very_dissatisfied, color: AppTheme.textMuted, size: 44),
                ),
                const SizedBox(height: 12),
                const Text('Family Savings', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 18, color: AppTheme.textDark)),
                const SizedBox(height: 4),
                const Text('Locked in — cannot be withdrawn', style: TextStyle(color: AppTheme.textMuted, fontSize: 12)),
                const SizedBox(height: 16),
                Text(
                  '\$${_fmt(balance)}',
                  style: const TextStyle(fontSize: 40, fontWeight: FontWeight.bold, color: AppTheme.savings),
                ),
                const SizedBox(height: 4),
                const Text('Bucked Dry', style: TextStyle(color: AppTheme.textMuted, fontSize: 13, fontWeight: FontWeight.w600)),
                const SizedBox(height: 16),
                // milestone markers
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                  children: List.generate(4, (i) {
                    final reached = i == 0;
                    return Icon(
                      reached ? Icons.check_circle : Icons.lock,
                      color: reached ? AppTheme.savings : AppTheme.locked,
                      size: 24,
                    );
                  }),
                ),
                const SizedBox(height: 12),
                ClipRRect(
                  borderRadius: BorderRadius.circular(6),
                  child: LinearProgressIndicator(
                    value: progress,
                    minHeight: 8,
                    backgroundColor: AppTheme.bg,
                    valueColor: const AlwaysStoppedAnimation(AppTheme.savings),
                  ),
                ),
                const SizedBox(height: 8),
                Text(
                  hasGoal ? '\$${_fmt(remaining)} to next goal' : 'Tap Set Goal to define your target',
                  style: const TextStyle(color: AppTheme.textMuted, fontSize: 13),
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
                  onPressed: () async {
                    final ctrl = TextEditingController(text: _balance.toStringAsFixed(2));
                    final v = await showDialog<double>(
                      context: context,
                      builder: (ctx) => AlertDialog(
                        backgroundColor: AppTheme.card,
                        title: const Text('Set Savings Balance', style: TextStyle(color: AppTheme.textDark)),
                        content: TextField(
                          controller: ctrl,
                          keyboardType: TextInputType.number,
                          style: const TextStyle(color: AppTheme.textDark),
                          decoration: const InputDecoration(prefixText: '\$ '),
                        ),
                        actions: [
                          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
                          TextButton(onPressed: () {
                            final p = double.tryParse(ctrl.text);
                            if (p != null) Navigator.pop(ctx, p);
                          }, child: const Text('Save')),
                        ],
                      ),
                    );
                    if (v != null) {
                      await UserPrefs.saveSavingsBalance(v);
                      if (mounted) setState(() => _balance = v);
                    }
                  },
                  icon: const Icon(Icons.edit),
                  label: const Text('Set Balance'),
                ),
              ),
            ],
          ),
          const SizedBox(height: 16),
          // Action buttons
          _ActionTile(
            icon: Icons.savings_outlined,
            title: 'Buck Yourself',
            subtitle: 'Move money to Family Savings',
            onTap: () => Navigator.pushNamed(context, '/buck-yourself'),
          ),
          _ActionTile(
            icon: Icons.receipt_long_outlined,
            title: 'View Transactions',
            subtitle: 'See your recent activity',
            onTap: () => Navigator.pushNamed(context, '/transactions'),
          ),
        ],
      ),
    );
  }
}

class _ActionTile extends StatelessWidget {
  final IconData icon;
  final String title;
  final String subtitle;
  final VoidCallback onTap;

  const _ActionTile({required this.icon, required this.title, required this.subtitle, required this.onTap});

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      decoration: BoxDecoration(
        color: AppTheme.card,
        borderRadius: BorderRadius.circular(14),
      ),
      child: ListTile(
        contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
        leading: CircleAvatar(
          backgroundColor: AppTheme.primary.withValues(alpha: 0.12),
          child: Icon(icon, color: AppTheme.primary),
        ),
        title: Text(title, style: const TextStyle(fontWeight: FontWeight.w600, color: AppTheme.textDark)),
        subtitle: Text(subtitle, style: const TextStyle(color: AppTheme.textMuted, fontSize: 13)),
        trailing: const Icon(Icons.chevron_right, color: AppTheme.textMuted),
        onTap: onTap,
      ),
    );
  }
}

String _fmt(double v) {
  if (v >= 1000) {
    return v.toStringAsFixed(0).replaceAllMapped(RegExp(r'(\d{1,3})(?=(\d{3})+(?!\d))'), (m) => '${m[1]},');
  }
  return v.toStringAsFixed(2);
}
