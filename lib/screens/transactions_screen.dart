import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:buckme_savings/theme/app_theme.dart';
import 'package:buckme_savings/data/app_data.dart';

class TransactionsScreen extends StatelessWidget {
  const TransactionsScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final data = context.watch<AppData>();
    final items = data.transactions;

    return Scaffold(
      backgroundColor: AppTheme.bg,
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Row(
            children: [
              IconButton(
                onPressed: () => Navigator.pop(context),
                icon: const Icon(Icons.arrow_back_ios_new, color: AppTheme.textDark, size: 20),
              ),
              const SizedBox(width: 4),
              const Text('Transactions', style: TextStyle(fontSize: 20, fontWeight: FontWeight.bold, color: AppTheme.textDark)),
            ],
          ),
          const SizedBox(height: 12),
          if (items.isEmpty)
            Padding(
              padding: const EdgeInsets.all(40),
              child: Column(
                children: const [
                  Icon(Icons.receipt_long_outlined, color: AppTheme.textMuted, size: 48),
                  SizedBox(height: 12),
                  Text('No transactions yet', style: TextStyle(color: AppTheme.textMuted, fontSize: 14)),
                ],
              ),
            )
          else
            ...items.map((t) => Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: Card(
                    color: AppTheme.card,
                    child: ListTile(
                      leading: CircleAvatar(
                        backgroundColor: t.positive ? AppTheme.savings.withValues(alpha: 0.15) : AppTheme.primary.withValues(alpha: 0.15),
                        child: Icon(
                          t.positive ? Icons.arrow_downward : Icons.arrow_upward,
                          color: t.positive ? AppTheme.savings : AppTheme.primary,
                        ),
                      ),
                      title: Text(t.title, style: const TextStyle(fontWeight: FontWeight.w600, color: AppTheme.textDark)),
                      subtitle: Text(
                        t.category == 'checking' || t.category == 'savings'
                            ? '${t.date} • ${t.category == 'checking' ? 'Checking' : 'Family Savings'}'
                            : t.date,
                        style: const TextStyle(color: AppTheme.textMuted),
                      ),
                      trailing: Text(
                        '${t.positive ? '+' : ''}\$${t.amount.abs().toStringAsFixed(2)}',
                        style: TextStyle(
                          fontWeight: FontWeight.bold,
                          color: t.positive ? AppTheme.savings : AppTheme.primary,
                        ),
                      ),
                    ),
                  ),
                )),
        ],
      ),
    );
  }
}
