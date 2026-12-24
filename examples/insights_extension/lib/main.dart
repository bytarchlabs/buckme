// Insights, the analytics screen rebuilt as an extension.
//
// This UI was formerly the app's built-in Insights screen and now lives
// only here, in interpreted Dart, wired to the real ledger through the
// host's `transactions` surface (`hostRecentTransactions`) and the savings
// goal through `profile` (`hostSavingsBalance` / `hostSavingsGoal`). The
// forecast, the simulator and the heatmap are all derived from that data,
// exactly like the host did.
//
// AppTheme is not bridged, so the app colors are inlined as constants.

import 'dart:math';

import 'package:flutter/material.dart';

import 'ext_api.dart';

void main() {}

Widget build(BuildContext context) => const InsightsScreen();

// The app's theme colors (lib/theme/app_theme.dart), inlined. AppTheme is
// not available to extensions.
const Color kPrimary = Color(0xFF9333EA);
const Color kBg = Color(0xFF000000);
const Color kCard = Color(0xFF1A1025);
const Color kLocked = Color(0xFF3A3A3C);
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

String _monthName(int m) {
  const names = [
    'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun',
    'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec',
  ];
  return names[m - 1];
}

class InsightsScreen extends StatefulWidget {
  const InsightsScreen({super.key});

  @override
  State<InsightsScreen> createState() => _InsightsScreenState();
}

class _InsightsScreenState extends State<InsightsScreen> {
  List<Map<String, dynamic>> _ledger = [];
  double _balance = 0;
  double _goal = 0;
  double _extraPerWeek = 0;
  double _extraPerMonth = 0;

  @override
  void initState() {
    super.initState();
    _reload();
  }

  void _reload() {
    try {
      final ledger = hostRecentTransactions(limit: 100);
      final balance = hostSavingsBalance;
      final goal = hostSavingsGoal;
      if (!mounted) return;
      setState(() {
        _ledger = ledger;
        _balance = balance;
        _goal = goal;
      });
    } catch (_) {}
  }

  /// Parses "MMM d" style dates the host stores, or falls back to now.
  int _epoch(Map<String, dynamic> t) {
    final ts = t['timestamp'];
    if (ts is int && ts > 0) return ts;
    return DateTime.now().millisecondsSinceEpoch;
  }

  @override
  Widget build(BuildContext context) {
    final balance = _balance;
    final goal = _goal;

    // ---- forecast ----
    // Average weekly savings rate over the last 90 days of savings deposits.
    final now = DateTime.now();
    final cutoff =
        now.subtract(const Duration(days: 90)).millisecondsSinceEpoch;
    final deposits = _ledger
        .where((t) =>
            t['positive'] == true &&
            t['category'] == 'savings' &&
            _epoch(t) >= cutoff)
        .toList();
    final savedInWindow =
        deposits.fold<double>(0, (s, t) => s + ((t['amount'] as num?)?.abs().toDouble() ?? 0));
    final perWeek = savedInWindow / (90 / 7);
    final perMonth = perWeek * 4.345;

    DateTime? eta;
    if (goal > balance && perWeek > 0) {
      final weeksNeeded = (goal - balance) / perWeek;
      eta = now.add(Duration(days: (weeksNeeded * 7).ceil()));
    }

    // ---- simulator ----
    final simPerWeek = perWeek + _extraPerWeek;
    final simPerMonth = perMonth + _extraPerMonth;
    DateTime? simEta;
    var simTotal = 0.0;
    if (goal > balance && simPerWeek > 0) {
      final weeksNeeded = (goal - balance) / simPerWeek;
      simEta = now.add(Duration(days: (weeksNeeded * 7).ceil()));
      simTotal = balance + simPerWeek * weeksNeeded;
    } else if (simPerWeek > 0) {
      simTotal = balance;
    }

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
              const Text('Insights',
                  style: TextStyle(
                      fontSize: 20,
                      fontWeight: FontWeight.bold,
                      color: kTextDark)),
            ],
          ),
          const SizedBox(height: 16),

          // ---------------- Forecast card ----------------
          Container(
            padding: const EdgeInsets.all(20),
            decoration: BoxDecoration(
                color: kCard, borderRadius: BorderRadius.circular(16)),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Row(
                  children: [
                    Icon(Icons.trending_up, color: kSavings, size: 20),
                    SizedBox(width: 8),
                    Text('Buck Forecast',
                        style: TextStyle(
                            color: kTextDark,
                            fontWeight: FontWeight.bold,
                            fontSize: 16)),
                  ],
                ),
                const SizedBox(height: 14),
                if (goal <= 0) ...[
                  const Text('Set a savings goal to see your forecast.',
                      style: TextStyle(color: kTextMuted, fontSize: 13)),
                ] else ...[
                  Text(
                    eta != null
                        ? 'At this pace you will reach \$${_fmt(goal)} on'
                        : 'You have already reached your goal!',
                    style:
                        const TextStyle(color: kTextMuted, fontSize: 13),
                  ),
                  if (eta != null) ...[
                    const SizedBox(height: 4),
                    Text(
                      '${_monthName(eta.month)} ${eta.day}, ${eta.year}',
                      style: const TextStyle(
                          color: kSavings,
                          fontSize: 28,
                          fontWeight: FontWeight.bold),
                    ),
                    const SizedBox(height: 10),
                    Text(
                      'Saving \$${_fmt(perWeek)}/week (avg of last 90 days)',
                      style: const TextStyle(
                          color: kTextMuted, fontSize: 12),
                    ),
                  ],
                ],
              ],
            ),
          ),
          const SizedBox(height: 16),

          // ---------------- Simulator card ----------------
          Container(
            padding: const EdgeInsets.all(20),
            decoration: BoxDecoration(
                color: kCard, borderRadius: BorderRadius.circular(16)),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Row(
                  children: [
                    Icon(Icons.calculate, color: kPrimary, size: 20),
                    SizedBox(width: 8),
                    Text('Savings Simulator',
                        style: TextStyle(
                            color: kTextDark,
                            fontWeight: FontWeight.bold,
                            fontSize: 16)),
                  ],
                ),
                const SizedBox(height: 6),
                const Text('What if you saved a little more?',
                    style: TextStyle(color: kTextMuted, fontSize: 12)),
                const SizedBox(height: 16),
                _SliderRow(
                  label: 'Extra per week',
                  value: _extraPerWeek,
                  min: 0,
                  max: 500,
                  onChanged: (v) => setState(() => _extraPerWeek = v),
                ),
                _SliderRow(
                  label: 'Extra per month',
                  value: _extraPerMonth,
                  min: 0,
                  max: 2000,
                  onChanged: (v) => setState(() => _extraPerMonth = v),
                ),
                const SizedBox(height: 14),
                if (goal > balance && simEta != null) ...[
                  Row(
                    children: [
                      const Icon(Icons.event_available,
                          color: kSavings, size: 16),
                      const SizedBox(width: 6),
                      Expanded(
                        child: Text(
                          'New ETA: ${_monthName(simEta.month)} ${simEta.day}, ${simEta.year}',
                          style: const TextStyle(
                              color: kSavings,
                              fontSize: 15,
                              fontWeight: FontWeight.bold),
                        ),
                      ),
                    ],
                  ),
                  if (eta != null && simEta.isBefore(eta)) ...[
                    const SizedBox(height: 4),
                    Text(
                      '${max(1, eta.difference(simEta).inDays)} days sooner',
                      style:
                          const TextStyle(color: kSavings, fontSize: 12),
                    ),
                  ] else if (eta != null && simEta.isAfter(eta)) ...[
                    const SizedBox(height: 4),
                    Text(
                      '${max(1, simEta.difference(eta).inDays)} days later',
                      style:
                          const TextStyle(color: kWarning, fontSize: 12),
                    ),
                  ],
                ] else if (goal <= 0) ...[
                  const Text('Set a savings goal to simulate.',
                      style: TextStyle(color: kTextMuted, fontSize: 13)),
                ] else ...[
                  const Text('Goal already reached',
                      style: TextStyle(
                          color: kSavings,
                          fontSize: 14,
                          fontWeight: FontWeight.bold)),
                ],
                if (goal > balance && simPerWeek > 0) ...[
                  const SizedBox(height: 6),
                  Text(
                    'Monthly pace \$${_fmt(simPerMonth)} · projected total at goal: \$${_fmt(max(simTotal, balance))}',
                    style: const TextStyle(
                        color: kTextMuted, fontSize: 12),
                  ),
                ],
              ],
            ),
          ),
          const SizedBox(height: 16),

          // ---------------- Heatmap card ----------------
          _HeatmapCard(transactions: _ledger),
        ],
      ),
    );
  }
}

class _SliderRow extends StatelessWidget {
  final String label;
  final double value;
  final double min;
  final double max;
  final ValueChanged<double> onChanged;

  const _SliderRow({
    required this.label,
    required this.value,
    required this.min,
    required this.max,
    required this.onChanged,
  });

  String get _money {
    if (value >= 1000) return '\$${(value / 1000).toStringAsFixed(1)}K';
    return '\$${value.toStringAsFixed(0)}';
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Text(label,
                style: const TextStyle(color: kTextDark, fontSize: 13)),
            Text(_money,
                style: const TextStyle(
                    color: kPrimary,
                    fontSize: 13,
                    fontWeight: FontWeight.bold)),
          ],
        ),
        SliderTheme(
          data: SliderTheme.of(context).copyWith(
            trackHeight: 4,
            activeTrackColor: kPrimary,
            inactiveTrackColor: kLocked,
            thumbColor: Colors.white,
          ),
          child: Slider(
            value: value.clamp(min, max),
            min: min,
            max: max,
            onChanged: onChanged,
          ),
        ),
      ],
    );
  }
}

/// Calendar heatmap: each day's color intensity = money spent that day.
class _HeatmapCard extends StatelessWidget {
  final List<Map<String, dynamic>> transactions;
  const _HeatmapCard({required this.transactions});

  static const _weeks = 18;

  @override
  Widget build(BuildContext context) {
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    // spend per day (epoch-day -> amount)
    final perDay = <int, double>{};
    for (final t in transactions.where((t) => t['positive'] != true)) {
      final ts = t['timestamp'];
      final dt = ts is int && ts > 0
          ? DateTime.fromMillisecondsSinceEpoch(ts)
          : now;
      final key = DateTime(dt.year, dt.month, dt.day)
          .difference(DateTime(2026))
          .inDays;
      perDay[key] =
          (perDay[key] ?? 0) + ((t['amount'] as num?)?.abs().toDouble() ?? 0);
    }
    final maxSpend = perDay.values.fold<double>(0, (a, b) => max(a, b));
    final daysWithSpend = perDay.entries.where((e) => e.value > 0).length;

    // grid: weeks x 7, oldest week first, ending today
    final cells = <Widget>[];
    const dayLabels = ['M', 'T', 'W', 'T', 'F', 'S', 'S'];
    final start = today.subtract(Duration(days: _weeks * 7 - 1));
    for (var w = 0; w < _weeks; w++) {
      for (var d = 0; d < 7; d++) {
        final day = start.add(Duration(days: w * 7 + d));
        final key = day.difference(DateTime(2026)).inDays;
        final spend = perDay[key] ?? 0;
        final isFuture = day.isAfter(today);
        final intensity = maxSpend > 0 ? spend / maxSpend : 0.0;
        cells.add(_HeatCell(
            intensity: intensity, isFuture: isFuture, isToday: day == today));
      }
    }

    return Container(
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
          color: kCard, borderRadius: BorderRadius.circular(16)),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Row(
            children: [
              Icon(Icons.calendar_month, color: kPrimary, size: 20),
              SizedBox(width: 8),
              Text('Spending Heatmap',
                  style: TextStyle(
                      color: kTextDark,
                      fontWeight: FontWeight.bold,
                      fontSize: 16)),
            ],
          ),
          const SizedBox(height: 6),
          Text('Last $_weeks weeks · $daysWithSpend active days',
              style: const TextStyle(color: kTextMuted, fontSize: 12)),
          const SizedBox(height: 14),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Column(
                children: dayLabels
                    .map((l) => SizedBox(
                        height: 16,
                        child: Center(
                            child: Text(l,
                                style: const TextStyle(
                                    color: kTextMuted, fontSize: 9)))))
                    .toList(),
              ),
              const SizedBox(width: 4),
              Expanded(
                child: SizedBox(
                  height: 7 * 16,
                  child: GridView.count(
                    crossAxisCount: _weeks,
                    childAspectRatio: 1.6,
                    physics: const NeverScrollableScrollPhysics(),
                    children: cells,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              const Text('Less',
                  style: TextStyle(color: kTextMuted, fontSize: 10)),
              const SizedBox(width: 4),
              for (var i = 0; i <= 4; i++) ...[
                _HeatCell(
                    intensity: i / 4,
                    isFuture: false,
                    isToday: false,
                    size: 12),
                const SizedBox(width: 3),
              ],
              const Text('More',
                  style: TextStyle(color: kTextMuted, fontSize: 10)),
            ],
          ),
        ],
      ),
    );
  }
}

class _HeatCell extends StatelessWidget {
  final double intensity;
  final bool isFuture;
  final bool isToday;
  final double size;

  const _HeatCell({
    required this.intensity,
    required this.isFuture,
    required this.isToday,
    this.size = 12,
  });

  @override
  Widget build(BuildContext context) {
    Color color;
    if (isFuture) {
      color = Colors.transparent;
    } else if (intensity <= 0) {
      color = const Color(0xFF231833);
    } else if (intensity < 0.25) {
      color = const Color(0xFF4C1D95);
    } else if (intensity < 0.5) {
      color = const Color(0xFF7C3AED);
    } else if (intensity < 0.75) {
      color = const Color(0xFFA855F7);
    } else {
      color = const Color(0xFFD8B4FE);
    }
    return Container(
      margin: const EdgeInsets.all(1.5),
      decoration: BoxDecoration(
        color: color,
        borderRadius: BorderRadius.circular(3),
        border: isToday ? Border.all(color: Colors.white, width: 1) : null,
      ),
    );
  }
}
