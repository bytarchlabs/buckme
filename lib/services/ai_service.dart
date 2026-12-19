import 'dart:convert';

import 'package:buckme_savings/data/app_data.dart';
import 'package:buckme_savings/services/bytarch_client.dart';
import 'package:buckme_savings/services/model_manager.dart';

/// One step the assistant took, shown in the chat like an agent trace
/// (e.g. the tool the on-device model called and the local lookup it ran).
class ToolTrace {
  const ToolTrace({
    required this.name,
    this.arguments = const {},
    this.result = '',
    this.note = '',
    this.ok = true,
    this.onDevice = true,
  });

  final String name;
  final Map<String, dynamic> arguments;
  final String result;
  final String note;
  final bool ok;
  final bool onDevice;

  /// Compact one-line preview of the arguments, e.g. `intent: afford, amount: 500`.
  String get argsPreview {
    if (arguments.isEmpty) return '';
    final parts = arguments.entries
        .where((e) => e.value != null && '${e.value}'.isNotEmpty)
        .map((e) => '${e.key}: ${e.value}')
        .toList();
    return parts.join(', ');
  }
}

/// An assistant reply plus the tool-call trace behind it.
class AiAnswer {
  const AiAnswer({
    required this.text,
    this.tools = const [],
    this.onDevice = false,
    this.confidence,
  });

  final String text;
  final List<ToolTrace> tools;
  final bool onDevice;
  final double? confidence;
}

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
      throw Exception(
          'Download the Needle 3 model in Settings → On-device models (works offline, free), '
          'or set a BytArch API key in Settings → API key to use cloud AI.');
    }
  }

  /// Streams a reply for the chat UI: first the tool-call trace appears, then
  /// the answer text grows in real time (token streaming for cloud replies,
  /// step-by-step for the on-device model). Each emitted [AiAnswer] is the
  /// full snapshot so far; the last one is complete.
  static Stream<AiAnswer> askStream(
    String question, {
    List<Map<String, String>> history = const [],
    AppData? data,
  }) async* {
    final d = data ?? AppData.instance;
    final sys = 'You are BuckMe, a friendly, concise personal savings coach '
        'for a Belize-based savings app. Answer in 2-4 short sentences. '
        'Use the user\'s local data below. Never invent transactions. '
        'Amounts are in Belize dollars (BZ\$). Be encouraging and practical.\n\n'
        '${context(d)}';

    if (await onDeviceReady(CactusModel.needle3)) {
      yield AiAnswer(
        text: '',
        onDevice: true,
        tools: const [
          ToolTrace(
            name: 'answer_question',
            result: 'Running on-device…',
            note: 'Needle 3',
          ),
        ],
      );
      final local = await _askOnDevice(question, d);
      if (local != null) {
        yield AiAnswer(
          text: '',
          onDevice: true,
          confidence: local.confidence,
          tools: local.tools,
        );
        // The on-device answer is computed locally in one shot; reveal it
        // word-by-word so the chat still fills in progressively.
        final words = local.text.split(RegExp(r'(?<=\s)'));
        var shown = '';
        for (var i = 0; i < words.length; i++) {
          shown += words[i];
          if (i == words.length - 1 || shown.trim().isNotEmpty) {
            yield AiAnswer(
              text: shown,
              onDevice: true,
              confidence: local.confidence,
              tools: local.tools,
            );
          }
        }
        return;
      }
    }

    _check();
    final messages = <Map<String, String>>[
      {'role': 'system', 'content': sys},
      ...history,
      {'role': 'user', 'content': question},
    ];
    const cloudTools = [
      ToolTrace(
        name: 'cloud_chat',
        result: 'Streaming…',
        note: 'BytArch cloud',
        onDevice: false,
      ),
    ];
    yield AiAnswer(text: '', tools: cloudTools, onDevice: false);
    var text = '';
    await for (final chunk in BytArchClient.chatStream(
      apiKey: d.apiKey,
      model: d.apiModel,
      messages: messages,
    )) {
      text += chunk;
      yield AiAnswer(text: text.trimLeft(), tools: cloudTools, onDevice: false);
    }
    if (text.trim().isEmpty) {
      throw Exception('No reply from model');
    }
    yield AiAnswer(text: text.trim(), tools: cloudTools, onDevice: false);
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
  /// [history] is prior turns with roles 'user'/'assistant'. Returns an
  /// [AiAnswer] with the text plus the tool-call trace for the chat UI.
  static Future<AiAnswer> ask(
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
      final local = await _askOnDevice(question, d);
      if (local != null) return local;
    }

    _check();
    final messages = <Map<String, String>>[
      {'role': 'system', 'content': sys},
      ...history,
      {'role': 'user', 'content': question},
    ];
    final reply = await BytArchClient.chat(
      apiKey: d.apiKey,
      model: d.apiModel,
      messages: messages,
    );
    return AiAnswer(
      text: reply,
      tools: [
        ToolTrace(
          name: 'cloud_chat',
          result: 'Sent question to ${d.apiModel}',
          note: 'BytArch cloud',
          onDevice: false,
        ),
      ],
    );
  }

  /// Classifies the question with Needle 3 and answers from [d]. Returns null
  /// if the model refused or the call failed (caller falls back to cloud).
  static Future<AiAnswer?> _askOnDevice(String question, AppData d) async {
    final tools = ModelManager.singleToolJson(
      name: 'answer_question',
      description: 'Classify a question about the user\'s money so BuckMe can answer it.',
      properties: {
        'intent': {
          'type': 'string',
          'enum': [
            'spending_this_month',
            'afford',
            'cut_back',
            'goal_eta',
            'balance',
            'savings',
            'general',
          ],
        },
        'amount': {'type': 'number'},
        'category': {'type': 'string'},
        'note': {'type': 'string'},
      },
      required: ['intent'],
    );
    final env = await ModelManager.instance.completeJson(
      systemPrompt: 'Pick the intent that best matches the user\'s question. '
          'Use "afford" for "can I afford X" and fill amount with the price. '
          'Use "goal_eta" for "how long until my goal".',
      toolsJson: tools,
      input: question,
      maxNewTokens: 128,
    );
    if (env == null) return null; // engine call failed: let caller fall back

    final confidence = env['confidence'] is num
        ? (env['confidence'] as num).toDouble()
        : null;
    final args = ModelManager.firstCallArguments(env);
    final traceName = _firstCallName(env) ?? 'answer_question';
    if (args == null) {
      // Model ran but refused / found no matching intent: still answer from
      // the user's real data rather than erroring.
      final text = _answerIntent('general', d);
      return AiAnswer(
        text: text,
        onDevice: true,
        confidence: confidence,
        tools: [
          ToolTrace(
            name: traceName,
            result: 'No matching intent; using general summary',
            note: 'Needle 3 · on-device',
          ),
          ToolTrace(
            name: 'local_data.read',
            result: 'balances, transactions, goal',
            note: 'SQLite/preferences',
          ),
        ],
      );
    }
    final intent = (args['intent'] ?? '').toString();
    final amount = args['amount'] is num
        ? (args['amount'] as num).toDouble()
        : double.tryParse((args['amount'] ?? '').toString());
    final answer = _answerIntent(intent, d,
        amount: amount, question: question);
    return AiAnswer(
      text: answer,
      onDevice: true,
      confidence: confidence,
      tools: [
        ToolTrace(
          name: traceName,
          arguments: args,
          result: 'intent=$intent${amount != null ? ', amount=${amount.toStringAsFixed(2)}' : ''}',
          note: 'Needle 3 · on-device',
        ),
        ToolTrace(
          name: _intentDataTool(intent),
          result: _intentDataSummary(intent, d),
          note: 'Local data',
        ),
      ],
    );
  }

  static String? _firstCallName(Map<String, dynamic>? env) {
    if (env == null) return null;
    for (final key in const ['function_calls', 'suppressed_calls']) {
      final calls = env[key];
      if (calls is List && calls.isNotEmpty) {
        final c = calls.first;
        if (c is Map && c['name'] is String) return c['name'] as String;
      }
    }
    return null;
  }

  static String _intentDataTool(String intent) {
    switch (intent) {
      case 'spending_this_month':
      case 'cut_back':
        return 'local_data.transactions';
      case 'afford':
        return 'local_data.checking_balance';
      case 'goal_eta':
        return 'local_data.savings_goal';
      case 'balance':
      case 'savings':
      default:
        return 'local_data.summary';
    }
  }

  static String _intentDataSummary(String intent, AppData d) {
    switch (intent) {
      case 'spending_this_month':
      case 'cut_back':
        return '${d.transactions.length} tx, spent this month '
            '\$${d.spentThisMonth.toStringAsFixed(2)}';
      case 'afford':
        return 'checking \$${d.checkingBalance.toStringAsFixed(2)}';
      case 'goal_eta':
        return 'goal \$${d.savingsGoal.toStringAsFixed(2)}, saved '
            '\$${d.totalSaved.toStringAsFixed(2)}';
      default:
        return 'checking \$${d.checkingBalance.toStringAsFixed(2)}, savings '
            '\$${d.savingsBalance.toStringAsFixed(2)}';
    }
  }

  static String _answerIntent(
    String intent,
    AppData d, {
    double? amount,
    String question = '',
  }) {
    final checking = d.checkingBalance;
    final savings = d.savingsBalance;
    switch (intent) {
      case 'spending_this_month':
        final spent = d.spentThisMonth;
        final byCat = <String, double>{};
        for (final t in d.transactions.where((t) => !t.positive)) {
          byCat[t.category] = (byCat[t.category] ?? 0) + t.amount.abs();
        }
        final top = byCat.entries.toList()..sort((a, b) => b.value.compareTo(a.value));
        final topText = top.isEmpty
            ? ''
            : ' Top category: ${top.first.key} (\$${top.first.value.toStringAsFixed(2)}).';
        return 'You\'ve spent \$${spent.toStringAsFixed(2)} this month.$topText';
      case 'afford':
        final goal = amount ?? _priceFromText(question) ?? 0;
        if (goal <= 0) {
          return 'Tell me the price and I\'ll check whether you can afford it. '
              'You currently have \$${checking.toStringAsFixed(2)} in checking.';
        }
        if (checking >= goal) {
          return 'Yes: \$${checking.toStringAsFixed(2)} in checking covers '
              '\$${goal.toStringAsFixed(2)}, leaving '
              '\$${(checking - goal).toStringAsFixed(2)}.';
        }
        final gap = goal - checking;
        return 'Not yet: you have \$${checking.toStringAsFixed(2)} in checking, '
            'so you\'re \$${gap.toStringAsFixed(2)} short of '
            '\$${goal.toStringAsFixed(2)}.';
      case 'cut_back':
        final byCat = <String, double>{};
        for (final t in d.transactions.where((t) => !t.positive)) {
          byCat[t.category] = (byCat[t.category] ?? 0) + t.amount.abs();
        }
        if (byCat.isEmpty) {
          return 'No spending logged yet. Add a few expenses and I\'ll spot '
              'where you can cut back.';
        }
        final top = byCat.entries.toList()..sort((a, b) => b.value.compareTo(a.value));
        return 'Your biggest spend is ${top.first.key} at '
            '\$${top.first.value.toStringAsFixed(2)} this month. Trimming 10% '
            'there would save about \$${(top.first.value * 0.10).toStringAsFixed(2)}.';
      case 'goal_eta':
        final goal = d.savingsGoal;
        final current = d.totalSaved;
        if (goal <= 0) return 'You haven\'t set a savings goal yet.';
        if (current >= goal) {
          return 'You\'ve hit your \$${goal.toStringAsFixed(0)} goal! ';
        }
        final remaining = goal - current;
        return 'You have \$${current.toStringAsFixed(2)} toward your '
            '\$${goal.toStringAsFixed(0)} goal, \$${remaining.toStringAsFixed(2)} to go.';
      case 'balance':
        return 'Checking: \$${checking.toStringAsFixed(2)}. '
            'Family savings: \$${savings.toStringAsFixed(2)}. '
            'Savings goal: \$${d.savingsGoal.toStringAsFixed(2)}.';
      case 'savings':
        return 'You have \$${savings.toStringAsFixed(2)} in family savings and '
            '\$${d.roundUpPot.toStringAsFixed(2)} in your round-up pot. '
            'You\'re on a ${d.streakDays}-day saving streak.';
      default:
        return 'Checking: \$${checking.toStringAsFixed(2)}, savings: '
            '\$${savings.toStringAsFixed(2)}, spent this month: '
            '\$${d.spentThisMonth.toStringAsFixed(2)}. Ask me about your '
            'spending, savings or goals.';
    }
  }

  static double? _priceFromText(String text) {
    final m = RegExp(r'\$\s*(\d[\d,]*(?:\.\d+)?)').firstMatch(text);
    if (m == null) return null;
    return double.tryParse(m.group(1)!.replaceAll(',', ''));
  }

  /// Generates this week's coaching nudge.
  static Future<String> coach({AppData? data}) async {
    final a = await ask(
      'Give me one short weekly savings tip based on my data, with a concrete '
      'action I can take today.',
      data: data,
    );
    return a.text;
  }

  /// Extracts line items from receipt OCR text into structured JSON. Tries
  /// on-device Needle 3 first when installed, then the cloud model.
  static Future<Map<String, dynamic>> receiptDetails(String ocrText) async {
    final local = await receiptDetailsFromText(ocrText);
    if (local != null && local['total'] is num) return local;
    return _receiptDetailsCloud(ocrText);
  }

  /// Needle-3-only receipt field structuring. Returns the tool arguments, or
  /// null if the model isn't installed or refused. No cloud fallback.
  static Future<Map<String, dynamic>?> receiptDetailsFromText(String ocrText) async {
    if (!await onDeviceReady(CactusModel.needle3)) return null;
    final tools = ModelManager.singleToolJson(
      name: 'receipt_fields',
      description: 'Extract structured fields from receipt text.',
      properties: {
        'merchant': {'type': 'string'},
        'total': {'type': 'number'},
        'date': {'type': 'string'},
        'category': {
          'type': 'string',
          'enum': [
            'food', 'groceries', 'transport', 'bills', 'shopping',
            'entertainment', 'health', 'other'
          ],
        },
      },
      required: ['total'],
    );
    final env = await ModelManager.instance.completeJson(
      systemPrompt: 'Extract the receipt fields from the text below.',
      toolsJson: tools,
      input: ocrText,
      maxNewTokens: 256,
    );
    return ModelManager.firstCallArguments(env);
  }

  static Future<Map<String, dynamic>> _receiptDetailsCloud(String ocrText) async {
    _check();
    const sys = 'You are a receipt parser. Return ONLY a JSON object: '
        '{"merchant": string|null, "total": number|null, "date": string|null, '
        '"category": string|null, "items": [{"name": string, "price": number}]}. '
        'Categories: food, groceries, transport, bills, shopping, entertainment, health, other.';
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
    if (await onDeviceReady(CactusModel.needle3)) {
      final price = _priceFromText(itemText) ?? 0;
      final weekly = d.spentThisMonth <= 0
          ? 0.0
          : (price / 4).clamp(0.0, d.spentThisMonth / 2);
      if (price > 0 && weekly > 0) {
        return 'To afford \$${price.toStringAsFixed(2)}, set aside about '
            '\$${weekly.toStringAsFixed(2)} a week for 4 weeks. You\'ve spent '
            '\$${d.spentThisMonth.toStringAsFixed(2)} this month, so a '
            '10% cut (\$${(d.spentThisMonth * 0.10).toStringAsFixed(2)}) '
            'covers most of it.';
      }
    }
    final sys = 'You are a savings planner. The user wants to afford an item. '
        'Given the item and their finances below, reply in 2-3 short sentences '
        'with a concrete weekly savings target and the date they could afford it.\n\n'
        '${context(d)}';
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
