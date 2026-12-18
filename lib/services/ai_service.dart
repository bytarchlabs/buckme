import 'dart:convert';

import 'package:buckme_savings/data/app_data.dart';
import 'package:buckme_savings/services/bytarch_client.dart';
import 'package:buckme_savings/services/model_manager.dart';

/// AI features that run on-device via Cactus (Needle 3 / Mirage / Whistle)
/// when the relevant model is installed, and fall back to the BytArch cloud
/// model configured in Settings when a key is set.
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

  /// True when the on-device model is downloaded and the native runtime loads.
  static Future<bool> onDeviceReady(CactusModel model) async {
    final mgr = ModelManager.instance;
    if (!mgr.runtimeAvailable) return false;
    return await mgr.stateOf(model) == ModelState.ready;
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

  /// Conversational financial coach. Tries the on-device Needle 3 model
  /// first when installed; otherwise falls back to the BytArch cloud model.
  /// [history] is prior turns with roles 'user'/'assistant'.
  static Future<String> ask(
    String question, {
    List<Map<String, String>> history = const [],
    AppData? data,
  }) async {
    final d = data ?? AppData.instance;
    final sys = 'You are BuckMe, a friendly, concise personal savings coach '
        'for a Belize-based savings app. Answer in 2-4 short sentences. '
        'Use the user\'s local data below. Never invent transactions. '
        'Amounts are in Belize dollars (BZ\$). Be encouraging and practical.\n\n'
        '${context(d)}';

    if (await onDeviceReady(CactusModel.needle3)) {
      final prior = history
          .map((m) => '${m['role']}: ${m['content']}')
          .join('\n');
      final prompt = prior.isEmpty
          ? question
          : 'Conversation so far:\n$prior\n\nUser: $question\nAssistant:';
      final local = await ModelManager.instance.completeText(
        systemPrompt: sys,
        input: prompt,
        maxNewTokens: 256,
      );
      if (local != null && local.trim().isNotEmpty) return local.trim();
    }

    _check();
    final messages = <Map<String, String>>[
      {'role': 'system', 'content': sys},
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

  /// Extracts line items from receipt OCR text into structured JSON. Tries
  /// on-device Needle 3 first when installed, then the cloud model.
  static Future<Map<String, dynamic>> receiptDetails(String ocrText) async {
    const sys = 'You are a receipt parser. Return ONLY a JSON object: '
        '{"merchant": string|null, "total": number|null, "date": string|null, '
        '"category": string|null, "items": [{"name": string, "price": number}]}. '
        'Categories: food, groceries, transport, bills, shopping, entertainment, health, other.';

    if (await onDeviceReady(CactusModel.needle3)) {
      final reply = await ModelManager.instance.completeText(
        systemPrompt: sys,
        input: ocrText,
        maxNewTokens: 512,
      );
      if (reply != null) {
        final parsed = _parseJsonObject(reply);
        if (parsed != null) return parsed;
      }
    }

    _check();
    final d = AppData.instance;
    final reply = await BytArchClient.chat(
      apiKey: d.apiKey,
      model: d.apiModel,
      messages: [
        {'role': 'system', 'content': sys},
        {'role': 'user', 'content': ocrText},
      ],
    );
    return _parseJsonObject(reply) ?? {'raw': reply};
  }

  /// Parses the first JSON object out of a model reply (tolerates prose).
  static Map<String, dynamic>? parseJsonObject(String reply) {
    final start = reply.indexOf('{');
    final end = reply.lastIndexOf('}');
    if (start >= 0 && end > start) {
      try {
        return jsonDecode(reply.substring(start, end + 1)) as Map<String, dynamic>;
      } catch (_) {}
    }
    return null;
  }

  static Map<String, dynamic>? _parseJsonObject(String reply) => parseJsonObject(reply);

  /// Turns a photo's OCR text / typed price into a savings plan.
  static Future<String> budgetSnap(String itemText) async {
    final d = AppData.instance;
    final sys = 'You are a savings planner. The user wants to afford an item. '
        'Given the item and their finances below, reply in 2-3 short sentences '
        'with a concrete weekly savings target and the date they could afford it.\n\n'
        '${context(d)}';
    if (await onDeviceReady(CactusModel.needle3)) {
      final local = await ModelManager.instance.completeText(
        systemPrompt: sys,
        input: 'I want this: $itemText',
        maxNewTokens: 256,
      );
      if (local != null && local.trim().isNotEmpty) return local.trim();
    }
    _check();
    return BytArchClient.chat(
      apiKey: d.apiKey,
      model: d.apiModel,
      messages: [
        {'role': 'system', 'content': sys},
        {'role': 'user', 'content': 'I want this: $itemText'},
      ],
    );
  }
}
