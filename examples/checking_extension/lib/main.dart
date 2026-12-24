// Checking account, rebuilt as an extension.
//
// This UI was formerly the app's built-in Checking screen and now lives
// only here, in interpreted Dart, wired to the real app data through the
// host's `transactions` and `profile` surfaces: the balance from
// `hostCheckingBalance`, setting it with `hostSetCheckingBalance` (which
// records a ledger row exactly like the host), moving money with
// `hostBuckYourself`, and shortcuts through `hostNavigate`.
//
// AppTheme is not bridged, so the app colors are inlined as constants.

import 'package:flutter/material.dart';

import 'ext_api.dart';

void main() {}

Widget build(BuildContext context) => const CheckingScreen();

// The app's theme colors (lib/theme/app_theme.dart), inlined. AppTheme is
// not available to extensions.
const Color kPrimary = Color(0xFF9333EA);
const Color kPrimaryDark = Color(0xFF6B21A8);
const Color kBg = Color(0xFF000000);
const Color kCard = Color(0xFF1A1025);
const Color kTextDark = Color(0xFFF2F2F7);
const Color kTextMuted = Color(0xFF98989D);

class CheckingScreen extends StatefulWidget {
  const CheckingScreen({super.key});

  @override
  State<CheckingScreen> createState() => _CheckingScreenState();
}

class _CheckingScreenState extends State<CheckingScreen> {
  double _balance = 0;

  @override
  void initState() {
    super.initState();
    _reload();
  }

  void _reload() {
    try {
      final balance = hostCheckingBalance;
      if (!mounted) return;
      setState(() => _balance = balance);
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
        title: const Text('Set Checking Balance',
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
      await hostSetCheckingBalance(v);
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
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Text('Move money from checking into Family Savings.',
                style: TextStyle(color: kTextMuted, fontSize: 12)),
            const SizedBox(height: 8),
            TextField(
              controller: ctrl,
              autofocus: true,
              keyboardType:
                  const TextInputType.numberWithOptions(decimal: true),
              style: const TextStyle(color: kTextDark),
              decoration: const InputDecoration(prefixText: '\$ '),
            ),
          ],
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
      _toast('Moved \$${v.toStringAsFixed(2)} to Family Savings');
    } catch (e) {
      _toast(e.toString().replaceFirst('Exception: ', ''));
    }
    _reload();
  }

  Future<void> _go(String route) async {
    try {
      await hostNavigate(route);
    } catch (_) {}
    _reload();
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
                    color: Colors.white, size: 20),
              ),
              const SizedBox(width: 4),
              const Text('Checking Account',
                  style: TextStyle(
                      fontSize: 20,
                      fontWeight: FontWeight.bold,
                      color: kTextDark)),
            ],
          ),
          const SizedBox(height: 12),
          Container(
            padding: const EdgeInsets.all(20),
            decoration: BoxDecoration(
              gradient: const LinearGradient(
                colors: [kPrimary, kPrimaryDark],
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
              ),
              borderRadius: BorderRadius.circular(16),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text('Balance',
                    style:
                        TextStyle(color: Colors.white70, fontSize: 14)),
                const SizedBox(height: 8),
                Text(
                  '\$${_balance.toStringAsFixed(2)}',
                  style: const TextStyle(
                      color: Colors.white,
                      fontSize: 36,
                      fontWeight: FontWeight.bold),
                ),
              ],
            ),
          ),
          const SizedBox(height: 24),
          ElevatedButton.icon(
            onPressed: _setBalance,
            icon: const Icon(Icons.edit),
            label: const Text('Set Balance'),
          ),
          const SizedBox(height: 12),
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
          _actionTile(
            icon: Icons.document_scanner_outlined,
            title: 'Scan Receipt',
            subtitle: 'Update balance from a receipt',
            onTap: () => _go('/scan-receipt'),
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
