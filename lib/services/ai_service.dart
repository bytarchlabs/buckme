import 'dart:convert';

import 'package:buckme_savings/data/app_data.dart';
import 'package:buckme_savings/services/bytarch_client.dart';

/// AI features that use the model/key configured in Settings → Cloud AI.
class AiService {
  AiService._();
  static final AiService instance = AiService._();

  static bool get configured {
    final d = AppData.instance;
    return d.apiKey.trim().isNotEmpty && d.apiModel.trim().isNotEmpty;
  }

  static void _check() {
    if (!configured) {
      throw Exception('Set a BytArch API key and model in Settings first');
    }
  }

  /// Compact, privacy-conscious snapshot of local data for the model.
  static String context(AppData data) {
    final buf = StringBuffer();
    buf.writeln('Checking balance: \$${data.checkingBalance.toStringAsFixed(2)}');
    buf.writeln('Family savings: \$${data.savingsBalance.toStringAsFixed(2)}');
    buf.writeln('Savings goal: \$${data.savingsGoal.toStringAsFixed(2)}');
    buf.writeln('Saving streak: ${data.streakDays} days');
    buf.writeln('Spent this month: \$${data.spentThisMonth.toStringAsFixed(2)}');
    buf.writeln('Round-up pot: \$${data.roundUpPot.toStringAsFixed(2)}');
    final byCat = <String, double>{};
    for (final t in data.transactions.where((t) => !t.positive)) {
      byCat[t.category] = (byCat[t.category] ?? 0) + t.amount.abs();
    }
    if (byCat.isNotEmpty) {
      buf.writeln('Spending by category:');
      byCat.forEach((k, v) => buf.writeln('  $k: \$${v.toStringAsFixed(2)}'));
    }
    if (data.budgets.isNotEmpty) {
      buf.writeln('Budgets:');
      data.budgets.forEach((k, v) => buf.writeln('  $k: \$${v.toStringAsFixed(2)}/month'));
    }
    if (data.wishlist.isNotEmpty) {
      buf.writeln('Wishlist: ${data.wishlist.map((w) => '${w.title} (\$${w.price.toStringAsFixed(0)})').join(', ')}');
    }
    return buf.toString();
  }

  /// Conversational financial coach. [history] is prior turns with roles
  /// 'user'/'assistant'.
  static Future<String> ask(
    String question, {
    List<Map<String, String>> history = const [],
    AppData? data,
  }) async {
    _check();
    final d = data ?? AppData.instance;
    final messages = <Map<String, String>>[
      {
        'role': 'system',
        'content': 'You are BuckMe, a friendly, concise personal savings coach '
            'for a Belize-based savings app. Answer in 2-4 short sentences. '
            'Use the user\'s local data below. Never invent transactions. '
            'Amounts are in Belize dollars (BZ\$). Be encouraging and practical.\n\n'
            '${context(d)}',
      },
      ...history,
      {'role': 'user', 'content': question},
    ];
    return BytArchClient.chat(
      apiKey: d.apiKey,
      model: d.apiModel,
      messages: messages,
    );
  }

  /// Generates this week's coaching nudge.
  static Future<String> coach({AppData? data}) async {
    return ask(
      'Give me one short weekly savings tip based on my data, with a concrete '
      'action I can take today.',
      data: data,
    );
  }

  /// Extracts line items from receipt OCR text into structured JSON.
  static Future<Map<String, dynamic>> receiptDetails(String ocrText) async {
    _check();
    final d = AppData.instance;
    final reply = await BytArchClient.chat(
      apiKey: d.apiKey,
      model: d.apiModel,
      messages: [
        {
          'role': 'system',
          'content': 'You are a receipt parser. Return ONLY a JSON object: '
              '{"merchant": string|null, "total": number|null, "date": string|null, '
              '"category": string|null, "items": [{"name": string, "price": number}]}. '
              'Categories: food, groceries, transport, bills, shopping, entertainment, health, other.',
        },
        {'role': 'user', 'content': ocrText},
      ],
    );
    final start = reply.indexOf('{');
    final end = reply.lastIndexOf('}');
    if (start >= 0 && end > start) {
      try {
        return jsonDecode(reply.substring(start, end + 1)) as Map<String, dynamic>;
      } catch (_) {}
    }
    return {'raw': reply};
  }

  /// Turns a photo's OCR text / typed price into a savings plan.
  static Future<String> budgetSnap(String itemText) async {
    _check();
    final d = AppData.instance;
    return BytArchClient.chat(
      apiKey: d.apiKey,
      model: d.apiModel,
      messages: [
        {
          'role': 'system',
          'content': 'You are a savings planner. The user wants to afford an item. '
              'Given the item and their finances below, reply in 2-3 short sentences '
              'with a concrete weekly savings target and the date they could afford it.\n\n'
              '${context(d)}',
        },
        {'role': 'user', 'content': 'I want this: $itemText'},
      ],
    );
  }
}
