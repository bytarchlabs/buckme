import 'dart:convert';

import 'package:buckme_savings/data/app_data.dart';
import 'package:buckme_savings/services/bytarch_client.dart';
import 'package:buckme_savings/services/cactus_ffi.dart';
import 'package:buckme_savings/services/edge_chat_service.dart';
import 'package:buckme_savings/services/local_tools.dart';
import 'package:buckme_savings/services/model_manager.dart';

/// Verified data gathered by the Needle 3 tool-calling step.
class _ToolGather {
  const _ToolGather({
    required this.calls,
    required this.results,
    required this.traces,
    this.confidence,
    this.needsTools = true,
  });
  final List<ToolCall> calls;
  final List<ToolResult> results;
  final List<ToolTrace> traces;
  final double? confidence;
  final bool needsTools;
}

/// An answer computed locally without a model (keyword match on local data).
class _LocalAnswer {
  const _LocalAnswer({
    required this.tool,
    required this.arguments,
    required this.summary,
    required this.text,
  });
  final String tool;
  final Map<String, dynamic> arguments;
  final String summary;
  final String text;
}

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
    this.needsModel = false,
  });

  final String text;
  final List<ToolTrace> tools;
  final bool onDevice;
  final double? confidence;

  /// True when no chat model is downloaded and the UI should offer a download.
  final bool needsModel;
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
    bool useTools = true,
  }) async* {
    final d = data ?? AppData.instance;
    final sys = 'You are BuckMe, a friendly, concise personal savings coach '
        'for a Belize-based savings app. Answer in 2-4 short sentences. '
        'Use the user\'s local data below. Never invent transactions. '
        'Amounts are in Belize dollars (BZ\$). Be encouraging and practical.\n\n'
        '${context(d)}';

    // Tools OFF: skip Needle 3 entirely, pure chat with the local LLM (or
    // cloud if configured). No data lookup, no tool trace.
    if (!useTools) {
      yield* _streamChatOnly(question, d, sys, history: history);
      return;
    }

    final ready = await onDeviceReady(CactusModel.needle3);
    String? engineError;
    if (ready) {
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
      final gathered = await _gatherWithNeedle(question, d, history: history);
      if (gathered != null) {
        yield AiAnswer(
          text: '',
          onDevice: true,
          confidence: gathered.confidence,
          tools: gathered.traces,
        );

        // Needle decided whether data tools are needed.
        if (!gathered.needsTools) {
          if (await EdgeChatService.instance.chatReady) {
            var text = '';
            try {
              await for (final token in EdgeChatService.instance.answer(
                question,
                system: 'You are BuckMe, a friendly, concise personal savings '
                    'coach for a savings app in Belize. Answer in 1-3 short '
                    'sentences. Be warm and practical. No user data was needed '
                    'for this message.',
                history: history,
                // The chat model can call the same local tools natively if the
                // user asks something the first pass missed.
                tools: LocalTools.llamaTools(d),
              )) {
                text += token;
                yield AiAnswer(
                  text: text.trimLeft(),
                  onDevice: true,
                  confidence: gathered.confidence,
                  tools: gathered.traces,
                );
              }
            } catch (e) {
              _log('Edge chat model failed: $e');
            }
            if (text.trim().isNotEmpty) return;
          }
          // Needle said no data tools, and no chat model answered. Ask for a
          // chat model download when there's no cloud key either.
          if (!configured) {
            final modelName = EdgeChatService.instance.selectedModel?.displayName;
            yield AiAnswer(
              text: modelName == null
                  ? 'No chat model is downloaded yet. Download a small model to chat — nothing is bundled in the app.'
                  : '$modelName is selected but not downloaded yet. Download it to start chatting.',
              onDevice: true,
              confidence: gathered.confidence,
              tools: gathered.traces,
              needsModel: true,
            );
            return;
          }
          yield AiAnswer(
            text: 'Hey! I\'m BuckMe. Ask me about your spending, savings or goals.',
            onDevice: true,
            confidence: gathered.confidence,
            tools: gathered.traces,
          );
          return;
        }

        // Needle picked data tools. The local chat LLM writes the answer from
        // the verified facts, streaming tokens as they are produced.
        if (await EdgeChatService.instance.chatReady) {
          final facts = gathered.results
              .map((r) => '- ${r.name}: ${r.summary}')
              .join('\n');
          final system = 'You are BuckMe, a friendly, concise personal savings '
              'coach for a savings app in Belize. Amounts are Belize dollars '
              '(BZ\$). Answer the user in 1-3 short sentences using ONLY these '
              'verified facts. Never invent numbers or transactions. If a fact '
              'is missing, say you don\'t have that data.\n\n'
              'Verified data:\n$facts';
          var text = '';
          try {
            await for (final token in EdgeChatService.instance.answer(
              question,
              system: system,
              history: history,
              tools: LocalTools.llamaTools(d),
            )) {
              text += token;
              yield AiAnswer(
                text: text.trimLeft(),
                onDevice: true,
                confidence: gathered.confidence,
                tools: gathered.traces,
              );
            }
          } catch (e) {
            _log('Edge chat model failed: $e');
          }
          if (text.trim().isNotEmpty) return;
          // Model produced nothing: fall through to the deterministic answer.
        }

        final fallback = _composeAnswer(
          gathered.calls,
          gathered.results,
          d,
          question,
        );
        final words = fallback.split(RegExp(r'(?<=\s)'));
        var shown = '';
        for (final w in words) {
          shown += w;
          yield AiAnswer(
            text: shown,
            onDevice: true,
            confidence: gathered.confidence,
            tools: gathered.traces,
          );
        }
        return;
      }
      engineError = ModelManager.instance.lastNativeError ?? 'engine call failed';
      _log('Needle engine call failed: $engineError');
    }

    // Chat LLM without Needle: gather facts by keyword routing, then let the
    // selected local model write the answer. No cloud key needed.
    if (await EdgeChatService.instance.chatReady) {
      await EdgeChatService.instance.ensureLoaded();
      final quick = _answerLocally(question, d);
      final toolName = quick?.tool ?? 'get_summary';
      final args = quick?.arguments ?? const <String, dynamic>{};
      final res = await LocalTools.execute(toolName, args, d);
      final trace = ToolTrace(
        name: res.name,
        arguments: res.arguments,
        result: res.summary,
        note: 'Local data',
      );
      yield AiAnswer(text: '', onDevice: true, tools: [trace]);
      final system = 'You are BuckMe, a friendly, concise personal savings '
          'coach for a savings app in Belize. Amounts are Belize dollars '
          '(BZ\$). Answer the user in 1-3 short sentences using ONLY this '
          'verified fact. Never invent numbers or transactions.\n\n'
          'Verified data:\n- ${res.name}: ${res.summary}';
      var text = '';
      try {
        await for (final token in EdgeChatService.instance.answer(
          question,
          system: system,
          history: history,
        )) {
          text += token;
          yield AiAnswer(
            text: text.trimLeft(),
            onDevice: true,
            tools: [trace],
          );
        }
      } catch (e) {
        _log('Edge chat model failed: $e');
      }
      if (text.trim().isNotEmpty) return;
      if (quick != null) {
        yield AiAnswer(
          text: quick.text,
          onDevice: true,
          tools: [trace],
        );
        return;
      }
    }

    // Cloud path, when a key/model is configured.
    if (configured) {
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
      return;
    }

    // No model and no cloud key: answer deterministically from local data
    // for common questions so Ask BuckMe still works out of the box.
    final localFast = _answerLocally(question, d);
    if (localFast != null) {
      yield AiAnswer(
        text: '',
        onDevice: true,
        tools: [
          ToolTrace(
            name: localFast.tool,
            arguments: localFast.arguments,
            result: localFast.summary,
            note: 'Local data (no model needed)',
          ),
        ],
      );
      final words = localFast.text.split(RegExp(r'(?<=\s)'));
      var shown = '';
      for (var i = 0; i < words.length; i++) {
        shown += words[i];
        yield AiAnswer(
          text: shown,
          onDevice: true,
          tools: [
            ToolTrace(
              name: localFast.tool,
              arguments: localFast.arguments,
              result: localFast.summary,
              note: 'Local data (no model needed)',
            ),
          ],
        );
      }
      return;
    }

    // Nothing could answer: give a precise, honest message.
    final runtimeOk = ModelManager.instance.runtimeAvailable;
    if (!runtimeOk) {
      final e = CactusLib.libLoadError;
      throw Exception(
          'The on-device engine could not load on this device'
          '${e == null ? '' : ' ($e)'}. '
          'Download Needle 3 in Settings → On-device models, or set a BytArch API key.');
    }
    if (ready && engineError != null) {
      throw Exception(
          'The Needle 3 model is installed but the engine failed: $engineError. '
          'Try deleting and re-downloading the model in Settings → On-device models.');
    }
    throw Exception(
        'Download the Needle 3 model in Settings → On-device models (works offline, free), '
        'or set a BytArch API key in Settings → API key to use cloud AI.');
  }

  static void _log(String msg) {
    // ignore: avoid_print
    print('[AiService] $msg');
  }

  /// Deterministic keyword-based answers from local data. Returns null when
  /// the question doesn't match a known intent. Used when no model/key exists
  /// so basic questions ("what's my balance") still work.
  static _LocalAnswer? _answerLocally(String question, AppData d) {
    final q = question.toLowerCase();
    double? price;
    final pm = RegExp(r'\$\s*(\d[\d,]*(?:\.\d+)?)').firstMatch(q);
    if (pm != null) price = double.tryParse(pm.group(1)!.replaceAll(',', ''));
    final numM = RegExp(r'(\d[\d,]*(?:\.\d+)?)').firstMatch(q);
    price ??= numM == null ? null : double.tryParse(numM.group(1)!.replaceAll(',', ''));

    bool has(List<String> words) => words.any(q.contains);

    if (has(['afford', 'can i buy', 'can i get'])) {
      final amount = price ?? 0;
      if (amount <= 0) {
        return _LocalAnswer(
          tool: 'afford_check',
          arguments: const {},
          summary: 'no price given; checking \$${d.checkingBalance.toStringAsFixed(2)}',
          text: 'Tell me the price and I\'ll check. You have '
              '\$${d.checkingBalance.toStringAsFixed(2)} in checking.',
        );
      }
      final can = d.checkingBalance >= amount;
      final summary = can
          ? 'yes: \$${d.checkingBalance.toStringAsFixed(2)} covers '
              '\$${amount.toStringAsFixed(2)}'
          : 'no: \$${amount.toStringAsFixed(2)} is '
              '\$${(amount - d.checkingBalance).toStringAsFixed(2)} more than checking';
      return _LocalAnswer(
        tool: 'afford_check',
        arguments: {'amount': amount},
        summary: summary,
        text: can
            ? 'Yes: \$${d.checkingBalance.toStringAsFixed(2)} in checking covers '
                '\$${amount.toStringAsFixed(2)}, leaving '
                '\$${(d.checkingBalance - amount).toStringAsFixed(2)}.'
            : 'Not yet: you have \$${d.checkingBalance.toStringAsFixed(2)} in '
                'checking, so you\'re \$${(amount - d.checkingBalance).toStringAsFixed(2)} '
                'short of \$${amount.toStringAsFixed(2)}.',
      );
    }

    if (has(['balance', 'how much do i have', 'how much money', 'checking'])) {
      return _LocalAnswer(
        tool: 'get_balances',
        arguments: const {},
        summary: 'checking \$${d.checkingBalance.toStringAsFixed(2)}, savings '
            '\$${d.savingsBalance.toStringAsFixed(2)}',
        text: 'Checking: \$${d.checkingBalance.toStringAsFixed(2)}. '
            'Family savings: \$${d.savingsBalance.toStringAsFixed(2)}. '
            'Savings goal: \$${d.savingsGoal.toStringAsFixed(2)}.',
      );
    }

    if (has(['spent', 'spend', 'spending', 'expenses'])) {
      final byCat = <String, double>{};
      for (final t in d.transactions.where((t) => !t.positive)) {
        byCat[t.category] = (byCat[t.category] ?? 0) + t.amount.abs();
      }
      final top = byCat.entries.toList()..sort((a, b) => b.value.compareTo(a.value));
      final topText = top.isEmpty
          ? ''
          : ' Top category: ${top.first.key} (\$${top.first.value.toStringAsFixed(2)}).';
      return _LocalAnswer(
        tool: 'get_spending',
        arguments: const {'period': 'this_month'},
        summary: 'spent this month \$${d.spentThisMonth.toStringAsFixed(2)}',
        text: 'You\'ve spent \$${d.spentThisMonth.toStringAsFixed(2)} this month.$topText',
      );
    }

    if (has(['goal', 'until i reach', 'how long'])) {
      final goal = d.savingsGoal;
      final saved = d.totalSaved;
      final remaining = (goal - saved).clamp(0.0, double.infinity);
      return _LocalAnswer(
        tool: 'get_goal',
        arguments: const {},
        summary: 'saved \$${saved.toStringAsFixed(2)} of \$${goal.toStringAsFixed(2)}',
        text: goal <= 0
            ? 'You haven\'t set a savings goal yet.'
            : saved >= goal
                ? 'You\'ve hit your \$${goal.toStringAsFixed(0)} goal!'
                : 'You\'ve saved \$${saved.toStringAsFixed(2)} of your '
                    '\$${goal.toStringAsFixed(0)} goal, \$${remaining.toStringAsFixed(2)} to go.',
      );
    }

    if (has(['cut back', 'save more', 'reduce', 'trim'])) {
      final byCat = <String, double>{};
      for (final t in d.transactions.where((t) => !t.positive)) {
        byCat[t.category] = (byCat[t.category] ?? 0) + t.amount.abs();
      }
      if (byCat.isEmpty) {
        return _LocalAnswer(
          tool: 'get_spending',
          arguments: const {},
          summary: 'no expenses logged',
          text: 'No spending logged yet. Add a few expenses and I\'ll spot where you can cut back.',
        );
      }
      final top = byCat.entries.toList()..sort((a, b) => b.value.compareTo(a.value));
      return _LocalAnswer(
        tool: 'get_spending',
        arguments: const {'period': 'this_month'},
        summary: 'top category ${top.first.key} \$${top.first.value.toStringAsFixed(2)}',
        text: 'Your biggest spend is ${top.first.key} at '
            '\$${top.first.value.toStringAsFixed(2)}. Trimming 10% there would '
            'save about \$${(top.first.value * 0.10).toStringAsFixed(2)}.',
      );
    }

    if (has(['savings', 'saved', 'round-up', 'round up', 'streak'])) {
      return _LocalAnswer(
        tool: 'get_balances',
        arguments: const {},
        summary: 'savings \$${d.savingsBalance.toStringAsFixed(2)}, streak ${d.streakDays}d',
        text: 'You have \$${d.savingsBalance.toStringAsFixed(2)} in family savings '
            'and \$${d.roundUpPot.toStringAsFixed(2)} in your round-up pot. '
            'You\'re on a ${d.streakDays}-day saving streak.',
      );
    }

    if (has(['budget', 'budgets'])) {
      if (d.budgets.isEmpty) {
        return _LocalAnswer(
          tool: 'get_budgets',
          arguments: const {},
          summary: 'no budgets set',
          text: 'You haven\'t set any category budgets yet.',
        );
      }
      final parts = d.budgets.entries
          .map((e) => '${e.key} \$${e.value.toStringAsFixed(2)}')
          .join(', ');
      return _LocalAnswer(
        tool: 'get_budgets',
        arguments: const {},
        summary: parts,
        text: 'Your monthly budgets: $parts.',
      );
    }

    if (has(['last transaction', 'recent', 'transactions'])) {
      final tx = d.transactions.take(5).toList();
      if (tx.isEmpty) {
        return _LocalAnswer(
          tool: 'list_transactions',
          arguments: const {'limit': 5},
          summary: 'no transactions',
          text: 'No transactions yet.',
        );
      }
      final parts = tx
          .map((t) => '${t.title} ${t.positive ? '+' : '-'}\$${t.amount.toStringAsFixed(2)}')
          .join(', ');
      return _LocalAnswer(
        tool: 'list_transactions',
        arguments: const {'limit': 5},
        summary: parts,
        text: 'Recent transactions: $parts.',
      );
    }

    return null;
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

  /// Structured result of the Needle 3 tool-calling step.
  /// [needsTools] is false when the model chose `chat_directly` or refused,
  /// meaning the chat LLM should answer from general knowledge, no data lookup.
  ///
  /// [history] is the recent conversation, so follow-ups ("and last month?")
  /// resolve against what was said before.
  static Future<_ToolGather?> _gatherWithNeedle(
    String question,
    AppData d, {
    List<Map<String, String>> history = const [],
  }) async {
    final tools = [
      ...LocalTools.schemas(),
      {
        'name': 'chat_directly',
        'description': 'Answer from general knowledge when the question does '
            'NOT need any of the user\'s financial data — e.g. greetings, '
            'small talk, general savings tips, or "what can you do". Pick this '
            'when no data tool applies.',
        'parameters': {'type': 'object', 'properties': {}},
      },
    ];
    // Recent turns only: Needle 3 has a small context.
    final recent =
        history.length > 6 ? history.sublist(history.length - 6) : history;
    final conversation = recent.isEmpty
        ? ''
        : '\n\nConversation so far:\n'
            '${recent.map((m) => '${m['role']}: ${m['content']}').join('\n')}';
    final env = await ModelManager.instance.completeJson(
      systemPrompt: 'You are BuckMe. Decide whether the user\'s message needs '
          'their local financial data. If it asks about balances, spending, '
          'budgets, goals, wishlist, bills, commute, pledges or affordability, '
          'call the matching data tool(s) and fill arguments from the message. '
          'If it is a greeting, small talk, a general question, or nothing to '
          'do with their money, call chat_directly instead of a data tool.'
          '$conversation',
      toolsJson: jsonEncode(tools),
      input: question,
      maxNewTokens: 256,
    );
    if (env == null) return null; // engine call failed: let caller fall back

    final confidence = env['confidence'] is num
        ? (env['confidence'] as num).toDouble()
        : null;
    final calls = _allCalls(env);

    // Needle can also signal "no tool" via an empty call list.
    final direct = calls.isEmpty ||
        (calls.length == 1 && calls.first.name == 'chat_directly');
    if (direct) {
      return _ToolGather(
        calls: const [],
        results: const [],
        traces: [
          ToolTrace(
            name: 'chat_directly',
            result: calls.isEmpty
                ? 'No data tool needed (model abstained)'
                : 'No data lookup needed',
            note: 'Needle 3 · on-device',
          ),
        ],
        confidence: confidence,
        needsTools: false,
      );
    }

    final results = <ToolResult>[];
    final traces = <ToolTrace>[];

    final effective = calls.take(4).toList();
    for (final call in effective) {
      final res = await LocalTools.execute(call.name, call.arguments, d);
      results.add(res);
      traces.add(ToolTrace(
        name: res.name,
        arguments: res.arguments,
        result: res.summary,
        note: 'Needle 3 · on-device',
      ));
    }
    return _ToolGather(
      calls: effective,
      results: results,
      traces: traces,
      confidence: confidence,
      needsTools: true,
    );
  }

  /// Asks Needle 3 to pick and fill tools, then composes an answer from the
  /// real data. Used by non-streaming callers (e.g. coach).
  static Future<AiAnswer?> _askOnDevice(String question, AppData d) async {
    final gathered = await _gatherWithNeedle(question, d);
    if (gathered == null) return null;
    final chatText = (await EdgeChatService.instance.chatReady)
        ? await _chatAnswer(question, gathered.results)
        : null;
    final text = chatText ??
        _composeAnswer(gathered.calls, gathered.results, d, question);
    return AiAnswer(
      text: text,
      onDevice: true,
      confidence: gathered.confidence,
      tools: gathered.traces,
    );
  }

  /// Asks the selected on-device chat LLM to write a natural answer using
  /// ONLY the verified tool facts. Returns null on failure (caller falls back
  /// to the deterministic sentence).
  static Future<String?> _chatAnswer(
    String question,
    List<ToolResult> results,
  ) async {
    final facts = results.map((r) => '- ${r.name}: ${r.summary}').join('\n');
    final system = 'You are BuckMe, a friendly, concise personal savings coach '
        'for a savings app in Belize. Amounts are Belize dollars (BZ\$). '
        'Answer the user\'s question in 1-3 short sentences, using ONLY the '
        'verified facts below. Never invent numbers or transactions. If a fact '
        'is missing, say you don\'t have that data.\n\nVerified data:\n$facts';
    final buffer = StringBuffer();
    try {
      await for (final token
          in EdgeChatService.instance.answer(question, system: system)) {
        buffer.write(token);
      }
    } catch (_) {
      return null;
    }
    final text = buffer.toString().trim();
    return text.isEmpty ? null : text;
  }

  /// Extracts every call from `function_calls` (falling back to
  /// `suppressed_calls`) in the Needle envelope.
  static List<ToolCall> _allCalls(Map<String, dynamic>? env) {
    if (env == null) return const [];
    for (final key in const ['function_calls', 'suppressed_calls']) {
      final list = env[key];
      if (list is List && list.isNotEmpty) {
        final out = <ToolCall>[];
        for (final c in list) {
          if (c is Map && c['name'] is String) {
            final args = c['arguments'];
            out.add(ToolCall(
              c['name'] as String,
              args is Map ? Map<String, dynamic>.from(args) : <String, dynamic>{},
            ));
          }
        }
        if (out.isNotEmpty) return out;
      }
    }
    return const [];
  }

  /// Builds a friendly, data-backed sentence (or a few) from the tool results.
  static String _composeAnswer(
    List<ToolCall> calls,
    List<ToolResult> results,
    AppData d,
    String question,
  ) {
    final lines = <String>[];
    for (final r in results) {
      lines.add(_sentenceFor(r, d, question));
    }
    return lines.join(' ');
  }

  static String _sentenceFor(ToolResult r, AppData d, String question) {
    switch (r.name) {
      case 'get_spending':
        final total = (r.data['total'] as num?)?.toDouble() ?? 0;
        final period = r.data['period'] == 'this_month' ? 'this month' : 'all time';
        final cat = r.data['category'] as String?;
        final byCat = r.data['by_category'];
        String topText = '';
        if (byCat is Map && byCat.isNotEmpty) {
          final entries = byCat.entries
              .map((e) => MapEntry(e.key.toString(), (e.value as num).toDouble()))
              .toList()
            ..sort((a, b) => b.value.compareTo(a.value));
          topText = ' Top category: ${entries.first.key} '
              '(\$${entries.first.value.toStringAsFixed(2)}).';
        }
        if (cat != null && cat.isNotEmpty) {
          return 'You spent \$${total.toStringAsFixed(2)} on $cat $period.';
        }
        return 'You\'ve spent \$${total.toStringAsFixed(2)} $period.$topText';
      case 'get_balances':
        return 'Checking: \$${d.checkingBalance.toStringAsFixed(2)}. '
            'Family savings: \$${d.savingsBalance.toStringAsFixed(2)}. '
            'Savings goal: \$${d.savingsGoal.toStringAsFixed(2)}. '
            'You\'re on a ${d.streakDays}-day saving streak.';
      case 'get_goal':
        final goal = (r.data['goal'] as num?)?.toDouble() ?? 0;
        final saved = (r.data['saved'] as num?)?.toDouble() ?? 0;
        final pct = (r.data['percent'] as num?)?.toDouble() ?? 0;
        final remaining = (r.data['remaining'] as num?)?.toDouble() ?? 0;
        if (goal <= 0) return 'You haven\'t set a savings goal yet.';
        if (saved >= goal) {
          return 'You\'ve hit your \$${goal.toStringAsFixed(0)} goal!';
        }
        return 'You\'ve saved \$${saved.toStringAsFixed(2)} of your '
            '\$${goal.toStringAsFixed(0)} goal (${pct.toStringAsFixed(0)}%), '
            '\$${remaining.toStringAsFixed(2)} to go.';
      case 'afford_check':
        final amount = (r.data['amount'] as num?)?.toDouble() ?? 0;
        final can = r.data['can_afford'] == true;
        final checking = (r.data['checking'] as num?)?.toDouble() ?? 0;
        if (amount <= 0) {
          return 'Tell me the price and I\'ll check. You have '
              '\$${checking.toStringAsFixed(2)} in checking.';
        }
        if (can) {
          return 'Yes: \$${checking.toStringAsFixed(2)} in checking covers '
              '\$${amount.toStringAsFixed(2)}, leaving '
              '\$${(checking - amount).toStringAsFixed(2)}.';
        }
        final gap = (r.data['shortfall'] as num?)?.toDouble() ?? (amount - checking);
        return 'Not yet: you have \$${checking.toStringAsFixed(2)} in checking, '
            'so you\'re \$${gap.toStringAsFixed(2)} short of '
            '\$${amount.toStringAsFixed(2)}.';
      case 'get_budgets':
        final budgets = r.data['budgets'];
        if (budgets is Map && budgets.isNotEmpty) {
          final under = <String>[];
          final over = <String>[];
          budgets.forEach((k, v) {
            final m = v as Map;
            final budget = (m['budget'] as num?)?.toDouble() ?? 0;
            final spent = (m['spent'] as num?)?.toDouble() ?? 0;
            if (spent > budget && budget > 0) {
              over.add('$k over by \$${(spent - budget).toStringAsFixed(2)}');
            } else {
              under.add('$k \$${(budget - spent).toStringAsFixed(2)} left');
            }
          });
          return 'Budgets: ${under.join(', ')}'
              '${over.isNotEmpty ? '. Over budget: ${over.join(', ')}' : ''}.';
        }
        return 'You haven\'t set any category budgets yet.';
      case 'list_transactions':
        final tx = r.data['transactions'];
        if (tx is List && tx.isNotEmpty) {
          final parts = tx.map((t) => '${t['title']} '
              '${t['positive'] == true ? '+' : '-'}'
              '\$${(t['amount'] as num).toStringAsFixed(2)}').join(', ');
          return 'Recent transactions: $parts.';
        }
        return 'No matching transactions.';
      case 'get_wishlist':
        final items = r.data['items'];
        if (items is List && items.isNotEmpty) {
          final parts = items.map((w) => '${w['title']} '
              '\$${(w['price'] as num).toStringAsFixed(2)}').join(', ');
          return 'On your wishlist: $parts.';
        }
        return 'Your wishlist is empty.';
      case 'get_recurring':
        final items = r.data['items'];
        if (items is List && items.isNotEmpty) {
          final parts = items.map((x) => '${x['title']} '
              '\$${(x['amount'] as num).toStringAsFixed(2)} due ${x['next_due']}').join(', ');
          return 'Recurring bills: $parts.';
        }
        return 'No recurring bills set.';
      case 'get_commute':
        final trips = r.data['trips'] as int? ?? 0;
        final cost = (r.data['total_cost'] as num?)?.toDouble() ?? 0;
        final mins = (r.data['total_minutes'] as num?)?.toDouble() ?? 0;
        return 'Commuting: $trips trips, \$${cost.toStringAsFixed(2)} total '
            'and ${mins.toStringAsFixed(0)} minutes.';
      case 'get_challenges':
        final items = r.data['items'];
        if (items is List && items.isNotEmpty) {
          final parts = items.map((c) => '${c['title']} '
              '(target \$${(c['target'] as num).toStringAsFixed(0)})').join(', ');
          return 'Challenges: $parts.';
        }
        return 'No challenges are active.';
      case 'get_pledges':
        final items = r.data['items'];
        if (items is List && items.isNotEmpty) {
          final parts = items.map((p) => '${p['name']} gave '
              '\$${(p['given'] as num).toStringAsFixed(2)} of '
              '\$${(p['pledged'] as num).toStringAsFixed(2)}').join(', ');
          return 'Family pledges: $parts.';
        }
        return 'No family pledges yet.';
      case 'get_summary':
      default:
        return 'Here\'s your snapshot: ${r.summary}.';
    }
  }

  static double? _priceFromText(String text) {
    final m = RegExp(r'\$\s*(\d[\d,]*(?:\.\d+)?)').firstMatch(text);
    if (m == null) return null;
    return double.tryParse(m.group(1)!.replaceAll(',', ''));
  }

  /// Pure chat (Tools OFF): no Needle 3, no data lookup, no tool trace.
  /// Streams from the selected local LLM; falls back to cloud/local answer.
  static Stream<AiAnswer> _streamChatOnly(
    String question,
    AppData d,
    String sys, {
    List<Map<String, String>> history = const [],
  }) async* {
    final chatReady = await EdgeChatService.instance.chatReady;
    if (chatReady) {
      var text = '';
      String? err;
      try {
        await for (final token in EdgeChatService.instance.answer(
          question,
          system: 'You are BuckMe, a friendly, concise personal savings coach '
              'for a savings app in Belize. Answer in 1-3 short sentences. '
              'Be warm and practical. You have no access to the user\'s '
              'financial data in this mode, so don\'t claim any numbers.',
          history: history,
        )) {
          text += token;
          yield AiAnswer(text: text.trimLeft(), onDevice: true);
        }
      } catch (e) {
        err = e.toString();
        _log('Edge chat model failed: $err');
        _log(await EdgeChatService.instance.diagnose());
      }
      if (text.trim().isNotEmpty) return;
      if (err != null) {
        yield AiAnswer(
          text: 'The chat model couldn\'t answer: $err\n\n'
              'Tap the model chip below to re-download or pick another model.',
          onDevice: true,
        );
        return;
      }
    } else {
      final diag = await EdgeChatService.instance.diagnose();
      _log('Chat model not ready: $diag');
    }
    if (configured) {
      final reply = await BytArchClient.chat(
        apiKey: d.apiKey,
        model: d.apiModel,
        messages: [
          {'role': 'system', 'content': sys},
          {'role': 'user', 'content': question},
        ],
      );
      yield AiAnswer(
        text: reply,
        tools: [
          ToolTrace(
            name: 'cloud_chat',
            result: 'Sent to ${d.apiModel}',
            note: 'BytArch cloud',
            onDevice: false,
          ),
        ],
      );
      return;
    }
    final quick = _answerLocally(question, d);
    if (quick != null) {
      yield AiAnswer(text: quick.text, onDevice: true);
      return;
    }
    // No chat model downloaded and no cloud key: tell the user to download one.
    final modelName = EdgeChatService.instance.selectedModel?.displayName;
    yield AiAnswer(
      text: modelName == null
          ? 'No chat model is downloaded yet. Download a small model to start chatting — nothing is bundled in the app.'
          : '$modelName is selected but not downloaded yet. Download it to start chatting.',
      onDevice: true,
      needsModel: true,
    );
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

  /// Runs a one-shot prompt on the selected local chat model. Returns null if
  /// no model is ready or it fails. Used by cloud-AI features so they also
  /// work fully offline with the user's chosen local LLM.
  static Future<String?> _localText(String system, String prompt) async {
    if (!await EdgeChatService.instance.chatReady) return null;
    final buf = StringBuffer();
    try {
      await for (final token
          in EdgeChatService.instance.answer(prompt, system: system)) {
        buf.write(token);
      }
    } catch (_) {
      return null;
    }
    final text = buf.toString().trim();
    return text.isEmpty ? null : text;
  }

  /// Parses receipt text into structured fields with the selected local model.
  /// Used by the Scan Receipt screen when a cloud key is configured but a
  /// local chat model is available (local wins).
  static Future<Map<String, dynamic>> localReceiptParse(String ocrText) async {
    const sys = 'You are a receipt parser. Return ONLY a JSON object: '
        '{"merchant": string|null, "total": number|null, "date": string|null, '
        '"category": string|null}. Categories: food, groceries, transport, '
        'bills, shopping, other.';
    final text = await _localText(sys, ocrText);
    if (text == null) return {};
    return _parseJsonObject(text) ?? {};
  }

  /// Extracts line items from receipt OCR text into structured JSON. Tries
  /// on-device Needle 3 first, then the selected local chat LLM, then cloud.
  static Future<Map<String, dynamic>> receiptDetails(String ocrText) async {
    final local = await receiptDetailsFromText(ocrText);
    if (local != null && local['total'] is num) return local;
    const sys = 'You are a receipt parser. Return ONLY a JSON object: '
        '{"merchant": string|null, "total": number|null, "date": string|null, '
        '"category": string|null, "items": [{"name": string, "price": number}]}. '
        'Categories: food, groceries, transport, bills, shopping, entertainment, health, other.';
    final localText = await _localText(sys, ocrText);
    if (localText != null) {
      final parsed = _parseJsonObject(localText);
      if (parsed != null) return parsed;
    }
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
    final local = await _localText(sys, 'I want this: $itemText');
    if (local != null) return local;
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
