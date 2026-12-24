import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:buckme_savings/theme/app_theme.dart';
import 'package:buckme_savings/data/app_data.dart';
import 'package:buckme_savings/services/tip_store.dart';
import 'package:buckme_savings/widgets/quick_add_sheet.dart';
import 'package:buckme_savings/extensions/icon_names.dart';
import 'package:buckme_savings/extensions/manager.dart';
import 'package:buckme_savings/services/extension_launcher.dart';

String _fmt(double v) {
  if (v >= 1000) {
    return v.toStringAsFixed(0).replaceAllMapped(RegExp(r'(\d{1,3})(?=(\d{3})+(?!\d))'), (m) => '${m[1]},');
  }
  return v.toStringAsFixed(2);
}

/// Money hub tab: bank cards, checking/savings, places and the app's tools.
class BucksScreen extends StatelessWidget {
  const BucksScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final data = context.watch<AppData>();
    return Scaffold(
      backgroundColor: AppTheme.bg,
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
          children: [
            Row(
              children: [
                SizedBox(
                  width: 44,
                  height: 44,
                  child: Image.asset(
                    'assets/icon.jpg',
                    fit: BoxFit.contain,
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text('Bucks', style: TextStyle(fontSize: 22, fontWeight: FontWeight.bold, color: AppTheme.textDark)),
                      Text(
                        data.userName.trim().isEmpty || data.userName.trim() == 'User'
                            ? 'Your money hub'
                            : 'Hi ${data.userName.trim()}',
                        style: const TextStyle(fontSize: 13, color: AppTheme.textMuted),
                      ),
                    ],
                  ),
                ),
                const Spacer(),
                ListenableBuilder(
                  listenable: TipStore.instance,
                  builder: (context, _) {
                    final unread = TipStore.instance.unreadCount;
                    return IconButton(
                      onPressed: () => Navigator.pushNamed(context, '/tips'),
                      tooltip: 'Tips',
                      icon: Badge(
                        isLabelVisible: unread > 0,
                        label: Text('$unread'),
                        backgroundColor: AppTheme.primary,
                        child: const Icon(Icons.lightbulb_outline,
                            color: AppTheme.textDark),
                      ),
                    );
                  },
                ),
                IconButton(
                  onPressed: () => Navigator.pushNamed(context, '/settings'),
                  tooltip: 'Settings',
                  icon: const Icon(Icons.settings_outlined, color: AppTheme.textDark),
                ),
              ],
            ),
            const SizedBox(height: 20),
            _CheckingCard(
              balance: data.checkingBalance,
              spending: data.transactions
                  .where((t) => !t.positive)
                  .fold(0.0, (sum, t) => sum + t.amount.abs()),
              cardholder: data.bank.toUpperCase().isEmpty ? 'USER' : data.bank.toUpperCase(),
              onTap: () => Navigator.pushNamed(context, '/checking'),
              onLongPress: () => showQuickAddSheet(context),
            ),
            const SizedBox(height: 16),
            _SavingsCard(
              balance: data.savingsBalance,
              goal: data.savingsGoal > 0 ? data.savingsGoal : 1.0,
              status: 'Bucked Dry',
              onTap: () => Navigator.pushNamed(context, '/savings'),
            ),
            const _SectionHeader('Places'),
            // One entry point for everything on the map: ATMs, bus terminals,
            // notes and stories.
            _MapCard(onTap: () => Navigator.pushNamed(context, '/atm')),
            const SizedBox(height: 10),
            _CommuteCard(
                onTap: () => launchExtension(context, 'com.example.commute')),
            const _SectionHeader('Money'),
            _InsightsCard(onTap: () => Navigator.pushNamed(context, '/insights')),
            const SizedBox(height: 10),
            _SpendingCard(onTap: () => Navigator.pushNamed(context, '/spending')),
            const SizedBox(height: 10),
            _GoalsCard(onTap: () => Navigator.pushNamed(context, '/goals-plus')),
            const _SectionHeader('AI & friends'),
            _AiCard(
                onTap: () => launchExtension(context, 'com.example.ask_buck')),
            const SizedBox(height: 10),
            _FriendsCard(onTap: () => Navigator.pushNamed(context, '/friends')),
            const _SectionHeader('Together'),
            _ToolCard(
              icon: Icons.volunteer_activism_outlined,
              color: AppTheme.savings,
              title: 'Help requests',
              subtitle: 'Ask for a ride, a hand or a recommendation',
              onTap: () => Navigator.pushNamed(context, '/help'),
            ),
            const SizedBox(height: 10),
            _ToolCard(
              icon: Icons.assignment_outlined,
              color: AppTheme.savings,
              title: 'Errand pings',
              subtitle: 'Ask friends for a small hand',
              onTap: () => launchExtension(context, 'com.example.errands'),
            ),
            const SizedBox(height: 10),
            _ToolCard(
              icon: Icons.directions_car,
              color: AppTheme.primary,
              title: 'Carpool radar',
              subtitle: 'Offer empty seats or catch a ride',
              onTap: () => launchExtension(context, 'com.example.carpool'),
            ),
            const SizedBox(height: 10),
            _ToolCard(
              icon: Icons.inventory_2,
              color: AppTheme.accent,
              title: 'Bulk-buy pools',
              subtitle: 'Go in together on bulk prices',
              onTap: () => launchExtension(context, 'com.example.bulk_pool'),
            ),
            const SizedBox(height: 10),
            _ToolCard(
              icon: Icons.local_fire_department,
              color: AppTheme.savings,
              title: 'No-spend streaks & zones',
              subtitle: 'Track no-spend days, get spend-zone nudges',
              onTap: () => launchExtension(context, 'com.example.no_spend'),
            ),
            const SizedBox(height: 10),
            _ToolCard(
              icon: Icons.call_split,
              color: AppTheme.accent,
              title: 'Split receipts',
              subtitle: 'Split a bill and track who paid you back',
              onTap: () => Navigator.pushNamed(context, '/receipt-split'),
            ),
            const SizedBox(height: 10),
            _ToolCard(
              icon: Icons.compare_arrows,
              color: AppTheme.accent,
              title: 'What friends pay',
              subtitle: 'Add prices and compare stores together',
              onTap: () => launchExtension(context, 'com.example.price_compare'),
            ),
            if (data.kiddoMode) ...[
              const SizedBox(height: 10),
              _KiddoCard(onTap: () => Navigator.pushNamed(context, '/kiddo')),
            ],
            const SizedBox(height: 10),
            _ToolCard(
              icon: Icons.extension_rounded,
              color: AppTheme.primary,
              title: 'Extensions',
              subtitle: 'Small Dart apps that run inside BuckMe',
              onTap: () => Navigator.pushNamed(context, '/extensions'),
            ),
            const SizedBox(height: 10),
            _OfflinePacksCard(onTap: () => Navigator.pushNamed(context, '/offline-packs')),
            for (final ext
                in ExtensionManager.instance.contributorsTo('bucks.card')) ...[
              const SizedBox(height: 10),
              _ToolCard(
                icon: bridgedIconByName(ext.manifest.contributions
                            .firstInSlot('bucks.card')!
                            .iconName) ??
                    Icons.extension_rounded,
                color: contributionColor(
                    ext.manifest.contributions
                        .firstInSlot('bucks.card')!
                        .colorHex,
                    accent: AppTheme.accent),
                title: ext.manifest.contributions.firstInSlot('bucks.card')!.title,
                subtitle: ext.manifest.contributions
                    .firstInSlot('bucks.card')!
                    .subtitle,
                onTap: () => launchExtension(context, ext.manifest.id),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// Small header that groups the home cards.
class _SectionHeader extends StatelessWidget {
  final String title;
  const _SectionHeader(this.title);

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(4, 18, 4, 8),
      child: Text(
        title.toUpperCase(),
        style: const TextStyle(
          color: AppTheme.textMuted,
          fontSize: 10,
          fontWeight: FontWeight.w700,
          letterSpacing: 1.2,
        ),
      ),
    );
  }
}

/// The single entry point to the app's map (ATMs, terminals, notes, stories).
class _MapCard extends StatelessWidget {
  final VoidCallback onTap;
  const _MapCard({required this.onTap});
  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(16),
      child: Container(
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(
          gradient: const LinearGradient(
            colors: [Color(0xFF2A1445), Color(0xFF1A1025)],
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
          ),
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: AppTheme.primary.withValues(alpha: 0.35)),
        ),
        child: Row(
          children: [
            Container(
              width: 44,
              height: 44,
              decoration: BoxDecoration(
                  color: AppTheme.primary.withValues(alpha: 0.18),
                  borderRadius: BorderRadius.circular(12)),
              child: const Icon(Icons.map_outlined, color: AppTheme.accent),
            ),
            const SizedBox(width: 12),
            const Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('Map',
                      style: TextStyle(
                          fontWeight: FontWeight.bold,
                          fontSize: 15,
                          color: AppTheme.textDark)),
                  SizedBox(height: 2),
                  Text('ATMs, bus terminals, notes & stories',
                      style: TextStyle(
                          color: AppTheme.textMuted, fontSize: 13)),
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

class _CheckingCard extends StatelessWidget {
  final double balance;
  final double spending;
  final String cardholder;
  final VoidCallback onTap;
  final VoidCallback? onLongPress;

  const _CheckingCard({
    required this.balance,
    required this.spending,
    required this.cardholder,
    required this.onTap,
    this.onLongPress,
  });

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      onLongPress: onLongPress,
      borderRadius: BorderRadius.circular(20),
      child: Container(
        height: 214,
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
              child: Image.asset(
                'assets/icon.jpg',
                width: 150,
                height: 160,
                fit: BoxFit.contain,
                color: Colors.white.withValues(alpha: 0.10),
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
                    const Icon(Icons.contactless_outlined, color: Colors.white70, size: 22),
                  ],
                ),
                const SizedBox(height: 12),
                Text(
                  cardholder,
                  style: const TextStyle(color: Colors.white70, fontSize: 13, letterSpacing: 1.5),
                ),
                const SizedBox(height: 14),
                Text(
                  '\$${_fmt(balance)}',
                  style: const TextStyle(color: Colors.white, fontSize: 34, fontWeight: FontWeight.bold),
                ),
                const SizedBox(height: 4),
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    const Text('Checking Account', style: TextStyle(color: Colors.white70, fontSize: 13)),
                    Flexible(
                      child: Text(
                        'Spending: -\$${_fmt(spending)}',
                        textAlign: TextAlign.end,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(color: Color(0xFFFF6B6B), fontSize: 13, fontWeight: FontWeight.w600),
                      ),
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

class _CommuteCard extends StatelessWidget {
  final VoidCallback onTap;
  const _CommuteCard({required this.onTap});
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
              decoration: BoxDecoration(color: AppTheme.warning.withValues(alpha: 0.12), borderRadius: BorderRadius.circular(12)),
              child: const Icon(Icons.directions_car, color: AppTheme.warning),
            ),
            const SizedBox(width: 12),
            const Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('Commute Cost', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 15, color: AppTheme.textDark)),
                  SizedBox(height: 2),
                  Text('Log trips · monthly cost & time', style: TextStyle(color: AppTheme.textMuted, fontSize: 13)),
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

class _OfflinePacksCard extends StatelessWidget {
  final VoidCallback onTap;
  const _OfflinePacksCard({required this.onTap});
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
              child: const Icon(Icons.cloud_download, color: AppTheme.primary),
            ),
            const SizedBox(width: 12),
            const Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('Offline Map Packs', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 15, color: AppTheme.textDark)),
                  SizedBox(height: 2),
                  Text('Download tiles for offline exploring', style: TextStyle(color: AppTheme.textMuted, fontSize: 13)),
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

class _AiCard extends StatelessWidget {
  final VoidCallback onTap;
  const _AiCard({required this.onTap});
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
              decoration: BoxDecoration(color: AppTheme.accent.withValues(alpha: 0.14), borderRadius: BorderRadius.circular(12)),
              child: const Icon(Icons.smart_toy_outlined, color: AppTheme.accent),
            ),
            const SizedBox(width: 12),
            const Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('Ask BuckMe', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 15, color: AppTheme.textDark)),
                  SizedBox(height: 2),
                  Text('Your AI savings coach', style: TextStyle(color: AppTheme.textMuted, fontSize: 13)),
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

class _FriendsCard extends StatelessWidget {
  final VoidCallback onTap;
  const _FriendsCard({required this.onTap});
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
              decoration: BoxDecoration(color: AppTheme.warning.withValues(alpha: 0.14), borderRadius: BorderRadius.circular(12)),
              child: const Icon(Icons.people_outline, color: AppTheme.warning),
            ),
            const SizedBox(width: 12),
            const Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('Friends', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 15, color: AppTheme.textDark)),
                  SizedBox(height: 2),
                  Text('Add friends, chat & nudges', style: TextStyle(color: AppTheme.textMuted, fontSize: 13)),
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

/// Generic tappable card for a tool that lives on its own screen.
class _ToolCard extends StatelessWidget {
  final IconData icon;
  final Color color;
  final String title;
  final String subtitle;
  final VoidCallback onTap;

  const _ToolCard({
    required this.icon,
    required this.color,
    required this.title,
    required this.subtitle,
    required this.onTap,
  });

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
                color: color.withValues(alpha: 0.12),
                borderRadius: BorderRadius.circular(12),
              ),
              child: Icon(icon, color: color),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(title,
                      style: const TextStyle(
                          fontWeight: FontWeight.bold,
                          fontSize: 15,
                          color: AppTheme.textDark)),
                  const SizedBox(height: 2),
                  Text(subtitle,
                      style: const TextStyle(
                          color: AppTheme.textMuted, fontSize: 13)),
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

class _KiddoCard extends StatelessWidget {  final VoidCallback onTap;
  const _KiddoCard({required this.onTap});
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
              decoration: BoxDecoration(color: AppTheme.savings.withValues(alpha: 0.12), borderRadius: BorderRadius.circular(12)),
              child: const Icon(Icons.child_care, color: AppTheme.savings),
            ),
            const SizedBox(width: 12),
            const Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('Kiddo Mode', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 15, color: AppTheme.textDark)),
                  SizedBox(height: 2),
                  Text('Simple, big-button savings view', style: TextStyle(color: AppTheme.textMuted, fontSize: 13)),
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

class _GoalsCard extends StatelessWidget {
  final VoidCallback onTap;
  const _GoalsCard({required this.onTap});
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
              decoration: BoxDecoration(color: AppTheme.warning.withValues(alpha: 0.12), borderRadius: BorderRadius.circular(12)),
              child: const Icon(Icons.emoji_events, color: AppTheme.warning),
            ),
            const SizedBox(width: 12),
            const Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('Goals & Challenges', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 15, color: AppTheme.textDark)),
                  SizedBox(height: 2),
                  Text('Streak, wishlist, pledges & more', style: TextStyle(color: AppTheme.textMuted, fontSize: 13)),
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

class _InsightsCard extends StatelessWidget {
  final VoidCallback onTap;
  const _InsightsCard({required this.onTap});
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
              decoration: BoxDecoration(color: AppTheme.savings.withValues(alpha: 0.12), borderRadius: BorderRadius.circular(12)),
              child: const Icon(Icons.insights, color: AppTheme.savings),
            ),
            const SizedBox(width: 12),
            const Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('Insights & Forecast', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 15, color: AppTheme.textDark)),
                  SizedBox(height: 2),
                  Text('Goal ETA, simulator & heatmap', style: TextStyle(color: AppTheme.textMuted, fontSize: 13)),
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
