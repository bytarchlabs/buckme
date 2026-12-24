// Generates personalized savings tips with the on-device chat model and
// delivers them as notifications that open the Tips inbox.
//
// Requires a local chat model to be downloaded and selected (any small GGUF
// works: a tip is one short message). Without one, nothing is generated.

import 'dart:async';

import 'package:buckme_savings/data/app_data.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'edge_chat_service.dart';
import 'notification_service.dart';
import 'tip_store.dart';

/// Result of one generation attempt.
enum TipResult { generated, noModel, failed }

class TipService {
  TipService._();
  static final TipService instance = TipService._();

  /// Notification id for the newest tip (one at a time, so it replaces).
  static const int tipNotificationId = 7300;

  /// At most one automatic tip per day.
  static const _lastAutoKey = 'savings_tips_last_auto';

  bool _generating = false;
  bool _autoRunning = false;
  bool get generating => _generating;

  /// A short, data-aware prompt for the tip. Kept small: tiny models follow
  /// short instructions best.
  String _prompt(AppData d) {
    final buf = StringBuffer();
    buf.writeln('User data:');
    buf.writeln('- Checking: \$${d.checkingBalance.toStringAsFixed(2)}');
    buf.writeln('- Savings: \$${d.savingsBalance.toStringAsFixed(2)}');
    if (d.savingsGoal > 0) {
      buf.writeln('- Savings goal: \$${d.savingsGoal.toStringAsFixed(0)}');
    }
    buf.writeln('- Saving streak: ${d.streakDays} days');
    if (d.budgets.isNotEmpty) {
      final set = d.budgets.entries.where((e) => e.value > 0);
      if (set.isNotEmpty) {
        buf.writeln(
            '- Budgets: ${set.map((e) => '${e.key} \$${e.value.toStringAsFixed(0)}').join(', ')}');
      }
    }
    final month = d.spentThisMonth;
    if (month > 0) {
      buf.writeln('- Spent this month: \$${month.toStringAsFixed(2)}');
    }
    return buf.toString();
  }

  /// Asks the local model for one tip, stores it in the inbox and shows a
  /// notification. [notify] is false when the user is already looking at the
  /// inbox.
  Future<TipResult> generateTip({
    AppData? data,
    bool notify = true,
    bool automatic = false,
  }) async {
    if (_generating) return TipResult.failed;
    final d = data ?? AppData.instance;
    if (!await EdgeChatService.instance.chatReady) return TipResult.noModel;
    _generating = true;
    try {
      final system = 'You are BuckMe, a warm savings coach for a Belize '
          'savings app. Write ONE practical money tip in at most 2 short '
          'sentences (under 40 words). Use the user data when useful, but '
          'never invent numbers. No heading, no quotes, no explanation of why '
          'it works. Reply with the tip only.';
      final text = StringBuffer();
      await for (final token in EdgeChatService.instance.oneShot(
        'Give me a tip for today.\n\n${_prompt(d)}',
        system: system,
      )) {
        text.write(token);
      }
      var tip = text.toString().trim();
      // Some tiny models add a heading; keep it clean.
      tip = tip.replaceFirst(RegExp(r'^(Tip|TIP)[:\s-]+'), '').trim();
      // Keep the inbox readable: cut at a sentence boundary near 320 chars.
      if (tip.length > 320) {
        final cut = tip.lastIndexOf(RegExp(r'[.!?]'), 320);
        tip = (cut > 80 ? tip.substring(0, cut + 1) : '${tip.substring(0, 320)}…')
            .trim();
      }
      if (tip.isEmpty) return TipResult.failed;

      await TipStore.instance.add(
        title: _titleFor(tip),
        body: tip,
        category: _categoryFor(tip),
      );
      if (notify && d.notificationsEnabled) {
        await NotificationService.instance.show(
          title: 'BuckMe tip: ${_titleFor(tip)}',
          body: tip.length > 180 ? '${tip.substring(0, 180)}…' : tip,
          id: tipNotificationId,
          payload: '/extensions',
        );
      }
      if (automatic) {
        try {
          final prefs = await SharedPreferences.getInstance();
          await prefs.setInt(
              _lastAutoKey, DateTime.now().millisecondsSinceEpoch);
        } catch (_) {}
      }
      return TipResult.generated;
    } catch (_) {
      return TipResult.failed;
    } finally {
      _generating = false;
    }
  }

  Future<bool> _autoDue() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final last = prefs.getInt(_lastAutoKey) ?? 0;
      if (last == 0) return true;
      final lastDate = DateTime.fromMillisecondsSinceEpoch(last);
      final now = DateTime.now();
      return lastDate.year != now.year ||
          lastDate.month != now.month ||
          lastDate.day != now.day;
    } catch (_) {
      return false;
    }
  }

  /// Generates at most one automatic tip per day, if enabled, a model is
  /// ready and notifications are on. Called on app start and on resume.
  Future<void> maybeAutoTip() async {
    // Startup and resume can fire together; only one check may run, or both
    // would see "not tipped today" and write two tips.
    if (_autoRunning || _generating) return;
    _autoRunning = true;
    try {
      await TipStore.instance.ensureLoaded();
      if (!TipStore.instance.autoTips) return;
      if (!AppData.instance.notificationsEnabled) return;
      if (!await EdgeChatService.instance.chatReady) return;
      if (!await _autoDue()) return;
      // Claim today before generating: a crash mid-generation must not
      // produce a second automatic tip the same day.
      try {
        final prefs = await SharedPreferences.getInstance();
        await prefs.setInt(_lastAutoKey, DateTime.now().millisecondsSinceEpoch);
      } catch (_) {}
      await generateTip(automatic: true);
    } finally {
      _autoRunning = false;
    }
  }

  /// A 2-4 word title from the tip's first few words.
  String _titleFor(String tip) {
    final words = tip
        .split(RegExp(r'\s+'))
        .where((w) => w.isNotEmpty)
        .take(4)
        .join(' ');
    final cleaned = words.replaceAll(RegExp(r'[.,!?:;]+$'), '');
    return cleaned.isEmpty ? 'Today\'s tip' : cleaned;
  }

  String _categoryFor(String tip) {
    final t = tip.toLowerCase();
    if (t.contains('budget')) return 'budget';
    if (t.contains('goal')) return 'goal';
    if (t.contains('spend')) return 'spending';
    if (t.contains('save') || t.contains('saving')) return 'saving';
    return 'habit';
  }
}
