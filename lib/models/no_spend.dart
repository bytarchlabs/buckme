// No-spend streaks counted from the transaction ledger.
//
// A calendar day counts as no-spend when the ledger has no expense entry
// (`!positive`) for it. Only days from the first recorded transaction onward
// are tracked, so a fresh install doesn't claim a streak it hasn't earned, and
// logging an expense today resets the current streak immediately.

import 'package:buckme_savings/models/transaction.dart';

/// One day shown in the streak calendar.
class NoSpendDay {
  const NoSpendDay({
    required this.day,
    required this.noSpend,
    required this.tracked,
    required this.spent,
  });

  final DateTime day;
  final bool noSpend;

  /// False for days before the ledger started.
  final bool tracked;

  /// Expense total logged that day.
  final double spent;
}

/// No-spend streak numbers derived from the ledger.
class NoSpendStats {
  const NoSpendStats({
    required this.currentStreak,
    required this.bestStreak,
    required this.noSpendThisMonth,
    required this.trackedDays,
    required this.totalNoSpendDays,
    required this.spentToday,
    required this.hasTodaySpend,
    required this.today,
    required this.days,
  });

  final int currentStreak;
  final int bestStreak;

  /// No-spend days so far this calendar month.
  final int noSpendThisMonth;

  /// Days covered by the ledger, from its first transaction through today.
  final int trackedDays;

  final int totalNoSpendDays;

  /// Expense total logged today (absolute).
  final double spentToday;
  final bool hasTodaySpend;

  /// Local midnight of today.
  final DateTime today;

  /// Recent days (oldest first) for the streak calendar.
  final List<NoSpendDay> days;

  bool get hasLedger => trackedDays > 0;

  static NoSpendStats empty({DateTime? now}) {
    final t = now ?? DateTime.now();
    return NoSpendStats(
      currentStreak: 0,
      bestStreak: 0,
      noSpendThisMonth: 0,
      trackedDays: 0,
      totalNoSpendDays: 0,
      spentToday: 0,
      hasTodaySpend: false,
      today: DateTime(t.year, t.month, t.day),
      days: const [],
    );
  }

  /// Computes streaks from [txs] as of [now], with a trailing [calendarDays]
  /// strip of days ending today.
  factory NoSpendStats.fromTransactions(
    List<Tx> txs, {
    DateTime? now,
    int calendarDays = 14,
  }) {
    final clock = now ?? DateTime.now();
    final today = DateTime(clock.year, clock.month, clock.day);
    if (txs.isEmpty) return NoSpendStats.empty(now: clock);

    final spendDays = <DateTime>{};
    final spentByDay = <DateTime, double>{};
    DateTime? earliest;
    for (final t in txs) {
      final dt = DateTime.fromMillisecondsSinceEpoch(t.epochMs());
      final day = DateTime(dt.year, dt.month, dt.day);
      final first = earliest;
      if (first == null || day.isBefore(first)) earliest = day;
      if (!t.positive) {
        spendDays.add(day);
        spentByDay[day] = (spentByDay[day] ?? 0) + t.amount.abs();
      }
    }

    var start = earliest!;
    if (start.isAfter(today)) start = today;
    final monthStart = DateTime(today.year, today.month, 1);

    var trackedDays = 0;
    var totalNoSpend = 0;
    var noSpendThisMonth = 0;
    var run = 0;
    var best = 0;

    var day = start;
    var guard = 0;
    while (!day.isAfter(today) && guard < 40000) {
      guard++;
      trackedDays++;
      if (spendDays.contains(day)) {
        run = 0;
      } else {
        totalNoSpend++;
        run++;
        if (run > best) best = run;
        if (!day.isBefore(monthStart)) noSpendThisMonth++;
      }
      day = DateTime(day.year, day.month, day.day + 1);
    }

    var current = 0;
    var cursor = today;
    var back = 0;
    while (!cursor.isBefore(start) && back < 40000) {
      back++;
      if (spendDays.contains(cursor)) break;
      current++;
      cursor = DateTime(cursor.year, cursor.month, cursor.day - 1);
    }

    final windowDays = calendarDays < 1 ? 1 : calendarDays;
    final calendarStart = DateTime(
      today.year,
      today.month,
      today.day - (windowDays - 1),
    );
    final days = <NoSpendDay>[];
    var c = calendarStart;
    var cguard = 0;
    while (!c.isAfter(today) && cguard < 400) {
      cguard++;
      final tracked = !c.isBefore(start);
      days.add(NoSpendDay(
        day: c,
        noSpend: tracked && !spendDays.contains(c),
        tracked: tracked,
        spent: tracked ? (spentByDay[c] ?? 0) : 0,
      ));
      c = DateTime(c.year, c.month, c.day + 1);
    }

    return NoSpendStats(
      currentStreak: current,
      bestStreak: best,
      noSpendThisMonth: noSpendThisMonth,
      trackedDays: trackedDays,
      totalNoSpendDays: totalNoSpend,
      spentToday: spentByDay[today] ?? 0,
      hasTodaySpend: spendDays.contains(today),
      today: today,
      days: days,
    );
  }
}
