import 'package:flutter/material.dart';
import 'package:buckme_savings/theme/app_theme.dart';
import 'package:buckme_savings/storage/user_prefs.dart';

class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  String _bank = '';
  double _checking = 0;
  double _savings = 0;
  double _goal = 0;
  double _limit = 100000;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final bank = await UserPrefs.getBankName();
    final checking = await UserPrefs.getCheckingBalance();
    final savings = await UserPrefs.getSavingsBalance();
    final goal = await UserPrefs.getSavingsGoal();
    final limit = await UserPrefs.getCheckingLimit();
    if (mounted) {
      setState(() {
        _bank = bank;
        _checking = checking;
        _savings = savings;
        _goal = goal;
        _limit = limit;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppTheme.bg,
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
          children: [
            Row(
              children: [
                Container(
                  width: 44,
                  height: 44,
                  decoration: BoxDecoration(
                    color: AppTheme.primary,
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: const Center(
                    child: Text(
                      'b',
                      style: TextStyle(
                        color: Colors.white,
                        fontSize: 26,
                        fontWeight: FontWeight.w900,
                        fontStyle: FontStyle.italic,
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 12),
                Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text('BuckMe', style: TextStyle(fontSize: 22, fontWeight: FontWeight.bold, color: AppTheme.textDark)),
                    Text('Hi there', style: const TextStyle(fontSize: 13, color: AppTheme.textMuted)),
                  ],
                ),
              ],
            ),
            const SizedBox(height: 20),
            _CheckingCard(
              balance: _checking,
              limit: _limit.toInt(),
              cardholder: _bank.toUpperCase().isEmpty ? 'USER' : _bank.toUpperCase(),
              onTap: () => Navigator.pushNamed(context, '/checking'),
            ),
            const SizedBox(height: 16),
            _SavingsCard(
              balance: _savings,
              goal: _goal > 0 ? _goal : 1.0,
              status: 'Bucked Dry',
              onTap: () => Navigator.pushNamed(context, '/savings'),
            ),
            const SizedBox(height: 16),
            _AtmCard(onTap: () => Navigator.pushNamed(context, '/atm')),
            const SizedBox(height: 16),
            _SettingsCard(onTap: () => Navigator.pushNamed(context, '/settings')),
            const SizedBox(height: 16),
            _SpendingCard(onTap: () => Navigator.pushNamed(context, '/spending')),
          ],
        ),
      ),
    );
  }
}

class _CheckingCard extends StatelessWidget {
  final double balance;
  final int limit;
  final String cardholder;
  final VoidCallback onTap;

  const _CheckingCard({required this.balance, required this.limit, required this.cardholder, required this.onTap});

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(20),
      child: Container(
        height: 200,
        padding: const EdgeInsets.all(22),
        decoration: BoxDecoration(
          gradient: const LinearGradient(
            colors: [Color(0xFF9333EA), Color(0xFF4C1D95), Color(0xFF1E1B4B)],
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
          ),
          borderRadius: BorderRadius.circular(20),
          boxShadow: const [BoxShadow(color: Color(0x669333EA), blurRadius: 24, offset: Offset(0, 12))],
        ),
        child: Stack(
          children: [
            // Subtle watermark B
            Positioned(
              left: -20,
              bottom: -30,
              child: Text(
                'b',
                style: TextStyle(
                  color: Colors.white.withValues(alpha: 0.08),
                  fontSize: 180,
                  fontWeight: FontWeight.w900,
                  fontStyle: FontStyle.italic,
                ),
              ),
            ),
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                const Text(
                  'buckme',
                  style: TextStyle(
                    color: Colors.white,
                    fontSize: 20,
                    fontWeight: FontWeight.w800,
                    fontStyle: FontStyle.italic,
                    letterSpacing: 1.2,
                  ),
                ),
                Container(
                  width: 44,
                  height: 32,
                  decoration: BoxDecoration(
                    color: const Color(0xFFD4AF37),
                    borderRadius: BorderRadius.circular(6),
                    gradient: const LinearGradient(
                      colors: [Color(0xFFE8C547), Color(0xFFB8860B)],
                      begin: Alignment.topLeft,
                      end: Alignment.bottomRight,
                    ),
                  ),
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Container(height: 1, color: Colors.black26),
                      const SizedBox(height: 6),
                      Container(height: 1, color: Colors.black26),
                      const SizedBox(height: 6),
                      Container(height: 1, color: Colors.black26),
                    ],
                  ),
                ),
              ],
            ),
            const Text(
              '••••  ••••  ••••  4242',
              style: TextStyle(
                color: Colors.white,
                fontSize: 18,
                fontWeight: FontWeight.w600,
                letterSpacing: 2,
              ),
            ),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text('CARDHOLDER', style: TextStyle(color: Colors.white54, fontSize: 9, letterSpacing: 1.2)),
                    const SizedBox(height: 2),
                    Text(cardholder.isEmpty ? 'USER' : cardholder, style: const TextStyle(color: Colors.white, fontSize: 13, fontWeight: FontWeight.w600, letterSpacing: 1.2)),
                  ],
                ),
                Column(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    const Text('BALANCE', style: TextStyle(color: Colors.white54, fontSize: 9, letterSpacing: 1.2)),
                    const SizedBox(height: 2),
                    Text(
                      '\$${_fmt(balance)}',
                      style: const TextStyle(color: Colors.white, fontSize: 16, fontWeight: FontWeight.bold),
                    ),
                    Text(
                      'Limit \$${_fmt(limit.toDouble())}',
                      style: const TextStyle(color: Colors.white54, fontSize: 10),
                    ),
                  ],
                ),
              ],
            ),
          ],
        ),
          ],
        ),
      ),
    );
  }
}

class _SavingsCard extends StatelessWidget {
  final double balance;
  final double goal;
  final String status;
  final VoidCallback onTap;

  const _SavingsCard({required this.balance, required this.goal, required this.status, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final progress = (balance / goal).clamp(0.0, 1.0);
    final remaining = goal - balance;
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: AppTheme.card,
        borderRadius: BorderRadius.circular(16),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                width: 40,
                height: 40,
                decoration: BoxDecoration(
                  color: AppTheme.savings.withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: const Icon(Icons.lock, color: AppTheme.savings),
              ),
              const SizedBox(width: 10),
              const Expanded(
                child: Text('Family Savings', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 15, color: AppTheme.textDark)),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              Container(
                width: 56,
                height: 56,
                decoration: BoxDecoration(
                  color: AppTheme.primary.withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(28),
                ),
                child: const Center(
                  child: Icon(Icons.sentiment_very_dissatisfied, color: AppTheme.textMuted, size: 30),
                ),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '\$${_fmt(balance)}',
                      style: const TextStyle(fontSize: 24, fontWeight: FontWeight.bold, color: AppTheme.savings),
                    ),
                    Text(status, style: const TextStyle(color: AppTheme.textMuted, fontSize: 12, fontWeight: FontWeight.w600)),
                    const SizedBox(height: 6),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: List.generate(4, (i) {
                        final reached = i == 0;
                        return Icon(
                          reached ? Icons.check_circle : Icons.lock,
                          color: reached ? AppTheme.savings : AppTheme.locked,
                          size: 16,
                        );
                      }),
                    ),
                    const SizedBox(height: 6),
                    ClipRRect(
                      borderRadius: BorderRadius.circular(6),
                      child: LinearProgressIndicator(
                        value: progress,
                        minHeight: 6,
                        backgroundColor: AppTheme.bg,
                        valueColor: const AlwaysStoppedAnimation(AppTheme.savings),
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      '\$${_fmt(remaining)} to next goal',
                      style: const TextStyle(color: AppTheme.textMuted, fontSize: 11),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          SizedBox(
            width: double.infinity,
            child: ElevatedButton(
              onPressed: onTap,
              style: ElevatedButton.styleFrom(
                backgroundColor: AppTheme.primary,
                foregroundColor: Colors.white,
                padding: const EdgeInsets.symmetric(vertical: 12),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
              ),
              child: const Text('View Details', style: TextStyle(fontWeight: FontWeight.w600)),
            ),
          ),
        ],
      ),
    );
  }
}

class _SettingsCard extends StatelessWidget {
  final VoidCallback onTap;
  const _SettingsCard({required this.onTap});

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(16),
      child: Container(
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(
          color: AppTheme.card,
          borderRadius: BorderRadius.circular(16),
        ),
        child: Row(
          children: [
            Container(
              width: 44,
              height: 44,
              decoration: BoxDecoration(
                color: AppTheme.primary.withValues(alpha: 0.12),
                borderRadius: BorderRadius.circular(12),
              ),
              child: const Icon(Icons.settings, color: AppTheme.primary),
            ),
            const SizedBox(width: 12),
            const Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('Settings', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 15, color: AppTheme.textDark)),
                  SizedBox(height: 2),
                  Text('Manage your account & preferences', style: TextStyle(color: AppTheme.textMuted, fontSize: 13)),
                ],
              ),
            ),
            const Icon(Icons.chevron_right, color: AppTheme.textMuted),
          ],
        ),
      ),
    );
  }
}

class _SpendingCard extends StatelessWidget {
  final VoidCallback onTap;
  const _SpendingCard({required this.onTap});
  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(16),
      child: Container(
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(color: AppTheme.card, borderRadius: BorderRadius.circular(16)),
        child: Row(
          children: [
            Container(
              width: 44, height: 44,
              decoration: BoxDecoration(color: AppTheme.primary.withValues(alpha: 0.12), borderRadius: BorderRadius.circular(12)),
              child: const Icon(Icons.pie_chart_outline, color: AppTheme.primary),
            ),
            const SizedBox(width: 12),
            const Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('Spending Tracker', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 15, color: AppTheme.textDark)),
                  SizedBox(height: 2),
                  Text('Bills, groceries & more', style: TextStyle(color: AppTheme.textMuted, fontSize: 13)),
                ],
              ),
            ),
            const Icon(Icons.chevron_right, color: AppTheme.textMuted),
          ],
        ),
      ),
    );
  }
}

class _AtmCard extends StatelessWidget {
  final VoidCallback onTap;
  const _AtmCard({required this.onTap});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: AppTheme.card,
        borderRadius: BorderRadius.circular(16),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                width: 40,
                height: 40,
                decoration: BoxDecoration(
                  color: AppTheme.primary.withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: const Icon(Icons.atm, color: AppTheme.primary),
              ),
              const SizedBox(width: 10),
              const Text('ATM Finder', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 15, color: AppTheme.textDark)),
            ],
          ),
          const SizedBox(height: 12),
          SizedBox(
            width: double.infinity,
            child: ElevatedButton(
              onPressed: onTap,
              style: ElevatedButton.styleFrom(
                backgroundColor: AppTheme.primary,
                foregroundColor: Colors.white,
                padding: const EdgeInsets.symmetric(vertical: 12),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
              ),
              child: const Text('Set Destination', style: TextStyle(fontWeight: FontWeight.w600)),
            ),
          ),
        ],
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
