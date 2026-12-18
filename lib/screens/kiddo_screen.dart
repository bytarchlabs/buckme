import 'dart:io';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:buckme_savings/theme/app_theme.dart';
import 'package:buckme_savings/data/app_data.dart';

String _fmt(double v) {
  if (v >= 1000) {
    return v.toStringAsFixed(0).replaceAllMapped(RegExp(r'(\d{1,3})(?=(\d{3})+(?!\d))'), (m) => '${m[1]},');
  }
  return v.toStringAsFixed(2);
}

/// A simplified, kid-friendly view of the main savings goal.
class KiddoScreen extends StatelessWidget {
  const KiddoScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final data = context.watch<AppData>();
    final balance = data.savingsBalance;
    final goal = data.savingsGoal > 0 ? data.savingsGoal : 1;
    final progress = (balance / goal).clamp(0.0, 1.0);
    final remaining = (goal - balance).clamp(0.0, double.infinity);

    return Scaffold(
      backgroundColor: AppTheme.bg,
      body: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(20),
          child: Column(
            children: [
              Row(
                children: [
                  IconButton(
                    onPressed: () => Navigator.pop(context),
                    icon: const Icon(Icons.arrow_back_ios_new, color: AppTheme.textDark, size: 20),
                  ),
                  const Text('Kiddo Savings', style: TextStyle(fontSize: 20, fontWeight: FontWeight.bold, color: AppTheme.textDark)),
                ],
              ),
              const SizedBox(height: 28),
              if (data.goalPhotoPath.isNotEmpty && File(data.goalPhotoPath).existsSync())
                ClipRRect(
                  borderRadius: BorderRadius.circular(20),
                  child: Image.file(
                    File(data.goalPhotoPath),
                    height: 180,
                    width: double.infinity,
                    fit: BoxFit.cover,
                    errorBuilder: (_, __, ___) => const SizedBox.shrink(),
                  ),
                ),
              const SizedBox(height: 16),
              Container(
                padding: const EdgeInsets.all(24),
                decoration: BoxDecoration(
                  color: AppTheme.card,
                  borderRadius: BorderRadius.circular(20),
                  border: Border.all(color: AppTheme.savings.withValues(alpha: 0.3)),
                ),
                child: Column(
                  children: [
                    const Text('My savings', style: TextStyle(color: AppTheme.textMuted, fontSize: 16)),
                    const SizedBox(height: 8),
                    Text('\$${_fmt(balance)}', style: const TextStyle(color: AppTheme.savings, fontSize: 48, fontWeight: FontWeight.bold)),
                    const SizedBox(height: 20),
                    ClipRRect(
                      borderRadius: BorderRadius.circular(12),
                      child: LinearProgressIndicator(
                        value: progress,
                        minHeight: 18,
                        backgroundColor: AppTheme.bg,
                        valueColor: const AlwaysStoppedAnimation(AppTheme.savings),
                      ),
                    ),
                    const SizedBox(height: 12),
                    Text(
                      progress >= 1
                          ? 'Goal reached! You did it! 🎉'
                          : '\$${_fmt(remaining)} left until my goal!',
                      textAlign: TextAlign.center,
                      style: const TextStyle(color: AppTheme.textDark, fontSize: 16, fontWeight: FontWeight.w600),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 24),
              SizedBox(
                width: double.infinity,
                child: ElevatedButton.icon(
                  onPressed: () => Navigator.pushNamed(context, '/buck-yourself'),
                  icon: const Icon(Icons.savings, size: 28),
                  label: const Text('Add to my savings', style: TextStyle(fontSize: 18)),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: AppTheme.savings,
                    foregroundColor: Colors.black,
                    padding: const EdgeInsets.symmetric(vertical: 18),
                  ),
                ),
              ),
              const SizedBox(height: 12),
              TextButton.icon(
                onPressed: () => Navigator.pushNamed(context, '/goals-plus'),
                icon: const Icon(Icons.emoji_events, color: AppTheme.primary),
                label: const Text('See my challenges', style: TextStyle(color: AppTheme.primary, fontSize: 16)),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
