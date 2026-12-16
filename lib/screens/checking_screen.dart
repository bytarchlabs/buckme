import 'package:flutter/material.dart';
import 'package:buckme_savings/theme/app_theme.dart';
import 'package:buckme_savings/storage/user_prefs.dart';

class CheckingScreen extends StatefulWidget {
  const CheckingScreen({super.key});

  @override
  State<CheckingScreen> createState() => _CheckingScreenState();
}

class _CheckingScreenState extends State<CheckingScreen> {
  double _balance = 0;
  double _limit = 100000;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final b = await UserPrefs.getCheckingBalance();
    final l = await UserPrefs.getCheckingLimit();
    if (mounted) setState(() {
      _balance = b;
      _limit = l;
    });
  }

  Future<void> _editLimit() async {
    final ctrl = TextEditingController(text: _limit.toStringAsFixed(0));
    final v = await showDialog<double>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: AppTheme.card,
        title: const Text('Set Checking Limit', style: TextStyle(color: AppTheme.textDark)),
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
      await UserPrefs.saveCheckingLimit(v);
      if (mounted) setState(() => _limit = v);
    }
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
                icon: const Icon(Icons.arrow_back_ios_new, color: Colors.white, size: 20),
              ),
              const SizedBox(width: 4),
              const Text('Checking Account', style: TextStyle(fontSize: 20, fontWeight: FontWeight.bold, color: AppTheme.textDark)),
            ],
          ),
          const SizedBox(height: 12),
          // Balance card
          Container(
            padding: const EdgeInsets.all(20),
            decoration: BoxDecoration(
              gradient: const LinearGradient(
                colors: [AppTheme.primary, AppTheme.primaryDark],
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
              ),
              borderRadius: BorderRadius.circular(16),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text('Balance', style: TextStyle(color: Colors.white70, fontSize: 14)),
                const SizedBox(height: 8),
                Text(
                  '\$${_balance.toStringAsFixed(2)}',
                  style: const TextStyle(color: Colors.white, fontSize: 36, fontWeight: FontWeight.bold),
                ),
                const SizedBox(height: 8),
                GestureDetector(
                  onTap: _editLimit,
                  child: Text('Limit \$${_limit.toStringAsFixed(0)}  (tap to change)', style: const TextStyle(color: Colors.white60, fontSize: 12)),
                ),
              ],
            ),
          ),
          const SizedBox(height: 24),
          // Action buttons
          ElevatedButton.icon(
            onPressed: () async {
              final ctrl = TextEditingController(text: _balance.toStringAsFixed(2));
              final v = await showDialog<double>(
                context: context,
                builder: (ctx) => AlertDialog(
                  backgroundColor: AppTheme.card,
                  title: const Text('Set Checking Balance', style: TextStyle(color: AppTheme.textDark)),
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
                await UserPrefs.saveCheckingBalance(v);
                if (mounted) setState(() => _balance = v);
              }
            },
            icon: const Icon(Icons.edit),
            label: const Text('Set Balance'),
          ),
          const SizedBox(height: 12),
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
          _ActionTile(
            icon: Icons.document_scanner_outlined,
            title: 'Scan Receipt',
            subtitle: 'Update balance from a receipt',
            onTap: () => Navigator.pushNamed(context, '/scan-receipt'),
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