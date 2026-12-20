// On-device tool registry for Ask BuckMe.
//
// Needle 3 is a tool-calling model: it picks tools and fills their arguments
// from the user's request. These tools read the app's local data (balances,
// transactions, budgets, wishlist, goal, recurring bills, commute, challenges,
// pledges, round-ups) so the assistant can answer from real numbers, and the
// UI can show which tools were called.

import 'package:buckme_savings/data/app_data.dart';
import 'package:llamadart/llamadart.dart' as llama;

/// One tool invocation requested by the model.
class ToolCall {
  const ToolCall(this.name, this.arguments);
  final String name;
  final Map<String, dynamic> arguments;
}

/// Result of executing one tool: the raw data plus a readable summary.
class ToolResult {
  const ToolResult({
    required this.name,
    required this.arguments,
    required this.summary,
    this.data = const {},
    this.ok = true,
  });

  final String name;
  final Map<String, dynamic> arguments;
  final String summary;
  final Map<String, dynamic> data;
  final bool ok;
}

class LocalTools {
  LocalTools._();

  static const categories = [
    'food', 'groceries', 'transport', 'bills', 'shopping',
    'entertainment', 'health', 'other',
  ];

  /// JSON tool schemas passed to Needle 3 via cactus_init's tools_json.
  static List<Map<String, dynamic>> schemas() => [
        {
          'name': 'get_balances',
          'description': 'Get the checking balance, family savings, savings goal, '
              'saving streak and round-up pot.',
          'parameters': {'type': 'object', 'properties': {}},
        },
        {
          'name': 'get_spending',
          'description': 'Get money spent, optionally filtered by category and '
              'by period (this_month or all_time).',
          'parameters': {
            'type': 'object',
            'properties': {
              'category': {'type': 'string', 'enum': categories},
              'period': {
                'type': 'string',
                'enum': ['this_month', 'all_time'],
              },
            },
          },
        },
        {
          'name': 'list_transactions',
          'description': 'List the most recent transactions.',
          'parameters': {
            'type': 'object',
            'properties': {
              'limit': {'type': 'integer', 'minimum': 1, 'maximum': 10},
              'category': {'type': 'string', 'enum': categories},
              'positive': {'type': 'boolean'},
            },
          },
        },
        {
          'name': 'get_budgets',
          'description': 'Get the monthly budget per spending category and how '
              'much has been spent against each.',
          'parameters': {'type': 'object', 'properties': {}},
        },
        {
          'name': 'get_goal',
          'description': 'Get the savings goal, amount saved, amount remaining '
              'and percent complete.',
          'parameters': {'type': 'object', 'properties': {}},
        },
        {
          'name': 'get_wishlist',
          'description': 'List wishlist items the user wants to buy.',
          'parameters': {'type': 'object', 'properties': {}},
        },
        {
          'name': 'get_recurring',
          'description': 'List recurring bills with amount and next due date.',
          'parameters': {'type': 'object', 'properties': {}},
        },
        {
          'name': 'get_commute',
          'description': 'Get commute costs and travel time totals.',
          'parameters': {'type': 'object', 'properties': {}},
        },
        {
          'name': 'get_challenges',
          'description': 'List active savings challenges and their progress.',
          'parameters': {'type': 'object', 'properties': {}},
        },
        {
          'name': 'get_pledges',
          'description': 'List family pledges toward the shared goal.',
          'parameters': {'type': 'object', 'properties': {}},
        },
        {
          'name': 'afford_check',
          'description': 'Check whether the user can afford a purchase amount '
              'from their checking balance.',
          'parameters': {
            'type': 'object',
            'properties': {
              'amount': {'type': 'number'},
            },
            'required': ['amount'],
          },
        },
        {
          'name': 'get_summary',
          'description': 'Get an overall snapshot of the user\'s money: balances, '
              'spending this month, goal progress and streak.',
          'parameters': {'type': 'object', 'properties': {}},
        },
      ];

  /// Executes a tool by name against the current app data.
  static Future<ToolResult> execute(
    String name,
    Map<String, dynamic> args,
    AppData d,
  ) async {
    switch (name) {
      case 'get_balances':
        return _balances(args, d);
      case 'get_spending':
        return _spending(args, d);
      case 'list_transactions':
        return _listTransactions(args, d);
      case 'get_budgets':
        return _budgets(args, d);
      case 'get_goal':
        return _goal(args, d);
      case 'get_wishlist':
        return _wishlist(args, d);
      case 'get_recurring':
        return _recurring(args, d);
      case 'get_commute':
        return _commute(args, d);
      case 'get_challenges':
        return _challenges(args, d);
      case 'get_pledges':
        return _pledges(args, d);
      case 'afford_check':
        return _afford(args, d);
      case 'get_summary':
      default:
        return _summary(name, args, d);
    }
  }

  /// The local tools as llamadart [ToolDefinition]s with handlers bound to
  /// [d], so a GGUF chat model can call them natively through
  /// `ChatSession.sendWithTools`.
  static List<llama.ToolDefinition> llamaTools(AppData d) {
    return [
      for (final schema in schemas())
        _toLlamaTool(schema, d),
    ];
  }

  static llama.ToolDefinition _toLlamaTool(
    Map<String, dynamic> schema,
    AppData d,
  ) {
    final name = schema['name']?.toString() ?? '';
    final description = schema['description']?.toString() ?? '';
    final params = <llama.ToolParam>[];
    final rawParams = schema['parameters'];
    if (rawParams is Map && rawParams['properties'] is Map) {
      final props = rawParams['properties'] as Map;
      final required = (rawParams['required'] as List?) ?? const [];
      props.forEach((key, value) {
        if (value is! Map) return;
        final prop = Map<String, dynamic>.from(value);
        final isRequired = required.contains(key);
        final type = prop['type']?.toString() ?? 'string';
        final desc = prop['description']?.toString() ?? '';
        if (prop['enum'] is List) {
          params.add(llama.ToolParam.enumType(
            key.toString(),
            values: (prop['enum'] as List).map((e) => e.toString()).toList(),
            description: desc,
            required: isRequired,
          ));
        } else if (type == 'integer') {
          params.add(llama.ToolParam.integer(
            key.toString(),
            description: desc,
            required: isRequired,
          ));
        } else if (type == 'number') {
          params.add(llama.ToolParam.number(
            key.toString(),
            description: desc,
            required: isRequired,
          ));
        } else if (type == 'boolean') {
          params.add(llama.ToolParam.boolean(
            key.toString(),
            description: desc,
            required: isRequired,
          ));
        } else {
          params.add(llama.ToolParam.string(
            key.toString(),
            description: desc,
            required: isRequired,
          ));
        }
      });
    }
    return llama.ToolDefinition(
      name: name,
      description: description,
      parameters: params,
      handler: (p) async {
        final res = await execute(name, Map<String, dynamic>.from(p.raw), d);
        return res.summary;
      },
    );
  }

  // ---- individual tools ----

  static ToolResult _balances(Map<String, dynamic> args, AppData d) {
    final data = {
      'checking': d.checkingBalance,
      'savings': d.savingsBalance,
      'goal': d.savingsGoal,
      'streak_days': d.streakDays,
      'round_up_pot': d.roundUpPot,
    };
    return ToolResult(
      name: 'get_balances',
      arguments: args,
      data: data,
      summary: 'checking \$${_m(d.checkingBalance)}, savings '
          '\$${_m(d.savingsBalance)}, goal \$${_m(d.savingsGoal)}, streak '
          '${d.streakDays}d, round-up \$${_m(d.roundUpPot)}',
    );
  }

  static ToolResult _spending(Map<String, dynamic> args, AppData d) {
    final category = args['category']?.toString();
    final period = args['period']?.toString() ?? 'this_month';
    final now = DateTime.now();
    final tx = d.transactions.where((t) => !t.positive).where((t) {
      if (category != null && category.isNotEmpty && t.category != category) {
        return false;
      }
      if (period == 'this_month') {
        final dt = DateTime.fromMillisecondsSinceEpoch(t.epochMs());
        return dt.year == now.year && dt.month == now.month;
      }
      return true;
    });
    final total = tx.fold<double>(0, (s, t) => s + t.amount.abs());
    final byCat = <String, double>{};
    for (final t in tx) {
      byCat[t.category] = (byCat[t.category] ?? 0) + t.amount.abs();
    }
    final top = byCat.entries.toList()..sort((a, b) => b.value.compareTo(a.value));
    return ToolResult(
      name: 'get_spending',
      arguments: args,
      data: {
        'total': total,
        'period': period,
        'category': category,
        'by_category': byCat,
        'count': tx.length,
      },
      summary: category != null && category.isNotEmpty
          ? '$category ($period): \$${_m(total)} across ${tx.length} tx'
          : '${period == 'this_month' ? 'this month' : 'all time'}: '
              '\$${_m(total)} across ${tx.length} tx'
              '${top.isNotEmpty ? ', top ${top.first.key} \$${_m(top.first.value)}' : ''}',
    );
  }

  static ToolResult _listTransactions(Map<String, dynamic> args, AppData d) {
    final limit = (args['limit'] is num)
        ? (args['limit'] as num).toInt().clamp(1, 10)
        : 5;
    final category = args['category']?.toString();
    final positive = args['positive'];
    var tx = d.transactions.where((t) {
      if (category != null && category.isNotEmpty && t.category != category) {
        return false;
      }
      if (positive is bool && t.positive != positive) return false;
      return true;
    }).toList();
    final total = tx.length;
    tx = tx.take(limit).toList();
    final lines = tx
        .map((t) => '${t.positive ? '+' : '-'}\$${_m(t.amount)} ${t.title} '
            '(${t.category}, ${t.date})')
        .toList();
    return ToolResult(
      name: 'list_transactions',
      arguments: args,
      data: {
        'count': total,
        'shown': tx.length,
        'transactions': [
          for (final t in tx)
            {
              'title': t.title,
              'amount': t.amount,
              'positive': t.positive,
              'category': t.category,
              'date': t.date,
            }
        ],
      },
      summary: lines.isEmpty ? 'no matching transactions' : lines.join('; '),
    );
  }

  static ToolResult _budgets(Map<String, dynamic> args, AppData d) {
    final now = DateTime.now();
    final spentByCat = <String, double>{};
    for (final t in d.transactions.where((t) => !t.positive)) {
      final dt = DateTime.fromMillisecondsSinceEpoch(t.epochMs());
      if (dt.year == now.year && dt.month == now.month) {
        spentByCat[t.category] = (spentByCat[t.category] ?? 0) + t.amount.abs();
      }
    }
    final rows = <String>[];
    final data = <String, dynamic>{};
    d.budgets.forEach((cat, budget) {
      final spent = spentByCat[cat] ?? 0;
      data[cat] = {'budget': budget, 'spent': spent};
      rows.add('$cat \$${_m(spent)} of \$${_m(budget)}');
    });
    return ToolResult(
      name: 'get_budgets',
      arguments: args,
      data: {'budgets': data},
      summary: rows.isEmpty ? 'no budgets set' : rows.join('; '),
    );
  }

  static ToolResult _goal(Map<String, dynamic> args, AppData d) {
    final goal = d.savingsGoal;
    final current = d.totalSaved;
    final remaining = (goal - current).clamp(0.0, double.infinity);
    final pct = goal > 0 ? (current / goal * 100).clamp(0.0, 100.0) : 0.0;
    return ToolResult(
      name: 'get_goal',
      arguments: args,
      data: {
        'goal': goal,
        'saved': current,
        'remaining': remaining,
        'percent': pct,
      },
      summary: goal <= 0
          ? 'no goal set'
          : '\$${_m(current)} saved of \$${_m(goal)} (${pct.toStringAsFixed(0)}%), '
              '\$${_m(remaining)} to go',
    );
  }

  static ToolResult _wishlist(Map<String, dynamic> args, AppData d) {
    final items = d.wishlist;
    return ToolResult(
      name: 'get_wishlist',
      arguments: args,
      data: {
        'count': items.length,
        'items': [
          for (final w in items)
            {'title': w.title, 'price': w.price, 'bought': w.bought}
        ],
      },
      summary: items.isEmpty
          ? 'wishlist is empty'
          : items
              .take(5)
              .map((w) => '${w.title} \$${_m(w.price)}${w.bought ? ' (bought)' : ''}')
              .join('; '),
    );
  }

  static ToolResult _recurring(Map<String, dynamic> args, AppData d) {
    final items = d.recurring;
    return ToolResult(
      name: 'get_recurring',
      arguments: args,
      data: {
        'count': items.length,
        'items': [
          for (final r in items)
            {
              'title': r.title,
              'amount': r.amount,
              'category': r.category,
              'next_due': r.nextDue,
            }
        ],
      },
      summary: items.isEmpty
          ? 'no recurring bills'
          : items
              .take(5)
              .map((r) => '${r.title} \$${_m(r.amount)} due ${r.nextDue}')
              .join('; '),
    );
  }

  static ToolResult _commute(Map<String, dynamic> args, AppData d) {
    final trips = d.commuteTrips;
    return ToolResult(
      name: 'get_commute',
      arguments: args,
      data: {
        'trips': trips.length,
        'total_cost': d.commuteTotalCost,
        'total_minutes': d.commuteTotalMinutes,
      },
      summary: trips.isEmpty
          ? 'no commute trips logged'
          : '${trips.length} trips, \$${_m(d.commuteTotalCost)} total, '
              '${d.commuteTotalMinutes.toStringAsFixed(0)} min',
    );
  }

  static ToolResult _challenges(Map<String, dynamic> args, AppData d) {
    final items = d.challenges;
    return ToolResult(
      name: 'get_challenges',
      arguments: args,
      data: {
        'count': items.length,
        'items': [
          for (final c in items)
            {
              'title': c.title,
              'target': c.target,
              'active': c.active,
              'expected_saved': c.expectedSaved(),
            }
        ],
      },
      summary: items.isEmpty
          ? 'no challenges'
          : items
              .take(4)
              .map((c) => '${c.title} target \$${_m(c.target)} '
                  '(week ${c.weekNumber}${c.active ? '' : ', inactive'})')
              .join('; '),
    );
  }

  static ToolResult _pledges(Map<String, dynamic> args, AppData d) {
    final items = d.pledges;
    return ToolResult(
      name: 'get_pledges',
      arguments: args,
      data: {
        'count': items.length,
        'items': [
          for (final p in items)
            {'name': p.name, 'pledged': p.pledged, 'given': p.given}
        ],
      },
      summary: items.isEmpty
          ? 'no pledges'
          : items
              .take(5)
              .map((p) => '${p.name} \$${_m(p.given)} of \$${_m(p.pledged)}')
              .join('; '),
    );
  }

  static ToolResult _afford(Map<String, dynamic> args, AppData d) {
    final amount = args['amount'] is num
        ? (args['amount'] as num).toDouble()
        : double.tryParse('${args['amount'] ?? ''}') ?? 0;
    final checking = d.checkingBalance;
    final can = checking >= amount;
    return ToolResult(
      name: 'afford_check',
      arguments: args,
      data: {
        'amount': amount,
        'checking': checking,
        'can_afford': can,
        'shortfall': can ? 0.0 : amount - checking,
      },
      summary: amount <= 0
          ? 'no price given; checking \$${_m(checking)}'
          : can
              ? 'yes: \$${_m(checking)} covers \$${_m(amount)}, leaves '
                  '\$${_m(checking - amount)}'
              : 'no: \$${_m(amount)} is \$${_m(amount - checking)} more than '
                  'checking \$${_m(checking)}',
    );
  }

  static ToolResult _summary(String name, Map<String, dynamic> args, AppData d) {
    return ToolResult(
      name: name == 'get_summary' ? 'get_summary' : name,
      arguments: args,
      data: {
        'checking': d.checkingBalance,
        'savings': d.savingsBalance,
        'spent_this_month': d.spentThisMonth,
        'goal': d.savingsGoal,
        'saved': d.totalSaved,
        'streak_days': d.streakDays,
        'transactions': d.transactions.length,
      },
      summary: 'checking \$${_m(d.checkingBalance)}, savings '
          '\$${_m(d.savingsBalance)}, spent this month '
          '\$${_m(d.spentThisMonth)}, streak ${d.streakDays}d',
    );
  }

  static String _m(double v) => v.toStringAsFixed(2);
}
