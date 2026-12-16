import 'package:flutter/material.dart';
import 'package:buckme_savings/theme/app_theme.dart';
import 'package:buckme_savings/widgets/app_toast.dart';
import 'package:buckme_savings/storage/user_prefs.dart';
import 'package:buckme_savings/models/transaction.dart';

class BuckYourselfScreen extends StatefulWidget {
  const BuckYourselfScreen({super.key});

  @override
  State<BuckYourselfScreen> createState() => _BuckYourselfScreenState();
}

class _BuckYourselfScreenState extends State<BuckYourselfScreen> {
  double _amount = 100;
  double _checking = 0;
  double _savings = 0;
  double _goal = 0;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final c = await UserPrefs.getCheckingBalance();
    final s = await UserPrefs.getSavingsBalance();
    final g = await UserPrefs.getSavingsGoal();
    if (mounted) setState(() {
      _checking = c;
      _savings = s;
      _goal = g <= 0 ? 100000 : g;
    });
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppTheme.bg,
      body: Padding(
        padding: const EdgeInsets.fromLTRB(20, 12, 20, 20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                IconButton(
                  onPressed: () => Navigator.pop(context),
                  icon: const Icon(Icons.arrow_back_ios_new, color: AppTheme.textDark, size: 20),
                ),
                const SizedBox(width: 4),
                const Text('Buck Yourself', style: TextStyle(fontSize: 20, fontWeight: FontWeight.bold, color: AppTheme.textDark)),
              ],
            ),
            const SizedBox(height: 16),
            Container(
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: AppTheme.warning.withValues(alpha: 0.12),
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: AppTheme.warning.withValues(alpha: 0.4)),
              ),
              child: const Row(
                children: [
                  Icon(Icons.warning_amber_rounded, color: AppTheme.warning),
                  SizedBox(width: 12),
                  Expanded(
                    child: Text(
                      'You will not be able to withdraw once transferred. Are you sure?',
                      style: TextStyle(fontSize: 13, color: AppTheme.textDark),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 28),
            const Text('Amount', textAlign: TextAlign.center, style: TextStyle(color: AppTheme.textMuted, fontSize: 14)),
            const SizedBox(height: 6),
            Text(
              '\$${_amount.toStringAsFixed(0)}',
              textAlign: TextAlign.center,
              style: const TextStyle(fontSize: 52, fontWeight: FontWeight.bold, color: AppTheme.primary),
            ),
            const SizedBox(height: 8),
            Text(
              'Goal \$${(_goal / 1000).toStringAsFixed(0)}K',
              textAlign: TextAlign.center,
              style: const TextStyle(color: AppTheme.textMuted, fontSize: 13),
            ),
            const SizedBox(height: 24),
            Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                _StepButton(
                  icon: Icons.remove,
                  enabled: _amount > 100,
                  onTap: () => setState(() => _amount -= 100),
                ),
                const SizedBox(width: 32),
                _StepButton(
                  icon: Icons.add,
                  enabled: true,
                  onTap: () => setState(() => _amount += 100),
                ),
              ],
            ),
            const SizedBox(height: 28),
            Container(
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(
                color: AppTheme.card,
                borderRadius: BorderRadius.circular(14),
              ),
              child: Column(
                children: [
                  _PreviewRow(label: 'Checking Account', value: '\$${_fmt(_checking - _amount)}'),
                  const SizedBox(height: 8),
                  _PreviewRow(label: 'Family Savings', value: '\$${_fmt(_savings + _amount)}'),
                ],
              ),
            ),
            const Spacer(),
            ElevatedButton(
              onPressed: () async {
                if (_amount > _checking) {
                  AppToast.error(context, 'Insufficient checking balance');
                  return;
                }
                await UserPrefs.saveCheckingBalance(_checking - _amount);
                await UserPrefs.saveSavingsBalance(_savings + _amount);
                await UserPrefs.addTransaction(Tx(
                  title: 'Buck Yourself',
                  amount: _amount,
                  date: _today(),
                  positive: false,
                ));
                AppToast.success(context, 'Bucking Complete — Money successfully moved!');
                Navigator.pop(context);
              },
              child: const Text('Buck \'Em'),
            ),
            const SizedBox(height: 8),
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('Cancel', style: TextStyle(color: AppTheme.textMuted)),
            ),
          ],
        ),
      ),
    );
  }
}

class _StepButton extends StatelessWidget {
  final IconData icon;
  final bool enabled;
  final VoidCallback onTap;

  const _StepButton({required this.icon, required this.enabled, required this.onTap});

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: enabled ? onTap : null,
      borderRadius: BorderRadius.circular(28),
      child: Container(
        width: 56,
        height: 56,
        decoration: BoxDecoration(
          color: enabled ? AppTheme.primary : AppTheme.locked,
          borderRadius: BorderRadius.circular(28),
        ),
        child: Icon(icon, color: Colors.white),
      ),
    );
  }
}

class _PreviewRow extends StatelessWidget {
  final String label;
  final String value;

  const _PreviewRow({required this.label, required this.value});

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        Text(label, style: const TextStyle(color: AppTheme.textMuted, fontSize: 14)),
        Text(value, style: const TextStyle(fontWeight: FontWeight.bold, color: AppTheme.textDark)),
      ],
    );
  }
}

String _today() {
  final now = DateTime.now();
  const months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
  return '${months[now.month - 1]} ${now.day}';
}

String _fmt(double v) {
  if (v >= 1000) {
    return v.toStringAsFixed(0).replaceAllMapped(RegExp(r'(\d{1,3})(?=(\d{3})+(?!\d))'), (m) => '${m[1]},');
  }
  return v.toStringAsFixed(2);
}