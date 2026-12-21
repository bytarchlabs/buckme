// Sou-sou tracker: rotating savings clubs (sou-sou, partner, box hand).
//
// A group of members each contribute an agreed amount every round and one
// member takes the whole pot per round, rotating through the list until
// everyone has had a turn. This tracker keeps the member list, who has paid
// into the current round and the payout history on this phone.

import 'dart:convert';

/// How often a sou-sou round comes around.
enum SouSouPeriod { weekly, biweekly, monthly }

/// One person in a sou-sou.
class SouSouMember {
  const SouSouMember({required this.id, required this.name});

  final String id;
  final String name;

  bool get isValid => id.isNotEmpty && name.trim().isNotEmpty;

  Map<String, dynamic> toJson() => {'id': id, 'name': name};

  factory SouSouMember.fromJson(Map<String, dynamic> j) => SouSouMember(
        id: j['id']?.toString() ?? '',
        name: j['name']?.toString() ?? '',
      );
}

/// One recorded hand-out of the pot.
class SouSouPayout {
  const SouSouPayout({
    required this.round,
    required this.memberId,
    required this.memberName,
    required this.amount,
    required this.at,
  });

  /// Zero-based round index across the sou-sou's history.
  final int round;
  final String memberId;
  final String memberName;
  final double amount;

  /// When the payout was recorded (ms since epoch).
  final int at;

  Map<String, dynamic> toJson() => {
        'round': round,
        'member_id': memberId,
        'member_name': memberName,
        'amount': amount,
        'at': at,
      };

  factory SouSouPayout.fromJson(Map<String, dynamic> j) => SouSouPayout(
        round: (j['round'] as num?)?.toInt() ?? 0,
        memberId: j['member_id']?.toString() ?? '',
        memberName: j['member_name']?.toString() ?? '',
        amount: (j['amount'] as num?)?.toDouble() ?? 0,
        at: (j['at'] as num?)?.toInt() ?? 0,
      );
}

/// A rotating savings club tracked on this phone.
class SouSou {
  const SouSou({
    required this.id,
    required this.name,
    required this.amount,
    this.period = SouSouPeriod.weekly,
    required this.members,
    required this.startAt,
    required this.createdAt,
    required this.updatedAt,
    this.paid = const [],
    this.payouts = const [],
    this.archived = false,
    this.archivedAt,
  });

  /// Minimum members a sou-sou needs to rotate.
  static const int minMembers = 2;

  final String id;
  final String name;

  /// Contribution each member pays every round.
  final double amount;

  final SouSouPeriod period;

  final List<SouSouMember> members;

  /// When the sou-sou started (ms since epoch); drives the payout schedule.
  final int startAt;

  final int createdAt;
  final int updatedAt;

  /// Ids of members who have paid their contribution for the current round.
  final List<String> paid;

  /// Payouts already handed out, oldest first.
  final List<SouSouPayout> payouts;

  /// Closed sou-sous stay in the list under "Closed" until deleted.
  final bool archived;
  final int? archivedAt;

  /// Total handed to the recipient each round.
  double get pot => amount * members.length;

  /// Total rounds in one full rotation.
  int get roundsPerCycle => members.length;

  /// Zero-based index of the payout that is next in line.
  int get nextRoundIndex => payouts.length;

  /// 1-based cycle number (every full rotation starts a new cycle).
  int get cycle => members.isEmpty ? 1 : payouts.length ~/ members.length + 1;

  /// 1-based round within the current cycle.
  int get roundInCycle =>
      members.isEmpty ? 1 : payouts.length % members.length + 1;

  /// Whose turn it is to take the pot next.
  SouSouMember? get nextRecipient {
    if (members.isEmpty) return null;
    return members[payouts.length % members.length];
  }

  int get paidCount => members.where((m) => paid.contains(m.id)).length;

  int get unpaidCount => members.length - paidCount;

  bool get allPaid => members.isNotEmpty && paidCount == members.length;

  /// Collected so far in the current round.
  double get collectedThisRound => amount * paidCount;

  /// Still owed by members for the current round.
  double get outstandingThisRound => amount * unpaidCount;

  bool isPaid(String memberId) => paid.contains(memberId);

  bool get isValid {
    if (id.isEmpty || name.trim().isEmpty || amount <= 0) return false;
    if (members.length < minMembers) return false;
    final ids = <String>{};
    for (final m in members) {
      if (!m.isValid || !ids.add(m.id)) return false;
    }
    return true;
  }

  String get periodLabel => switch (period) {
        SouSouPeriod.weekly => 'week',
        SouSouPeriod.biweekly => '2 weeks',
        SouSouPeriod.monthly => 'month',
      };

  String get scheduleLabel => switch (period) {
        SouSouPeriod.weekly => 'Weekly',
        SouSouPeriod.biweekly => 'Every 2 weeks',
        SouSouPeriod.monthly => 'Monthly',
      };

  static DateTime addPeriod(DateTime d, SouSouPeriod period, int rounds) {
    switch (period) {
      case SouSouPeriod.weekly:
        return DateTime(d.year, d.month, d.day + 7 * rounds);
      case SouSouPeriod.biweekly:
        return DateTime(d.year, d.month, d.day + 14 * rounds);
      case SouSouPeriod.monthly:
        return DateTime(d.year, d.month + rounds, d.day);
    }
  }

  /// When the next payout is due (one period after the start, plus one per
  /// payout already recorded).
  DateTime get nextPayoutDate => addPeriod(
        DateTime.fromMillisecondsSinceEpoch(startAt),
        period,
        payouts.length + 1,
      );

  String get dueDateLabel {
    final due = nextPayoutDate;
    const months = [
      'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun',
      'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec',
    ];
    return '${months[due.month - 1]} ${due.day}';
  }

  /// "due today", "due in 3d" or "2d overdue".
  String dueLabel({DateTime? now}) {
    final n = now ?? DateTime.now();
    final todayU =
        DateTime.utc(n.year, n.month, n.day);
    final due = nextPayoutDate;
    final dueU = DateTime.utc(due.year, due.month, due.day);
    final diff = dueU.difference(todayU).inDays;
    if (diff == 0) return 'due today';
    if (diff > 0) return 'due in ${diff}d';
    return '${-diff}d overdue';
  }

  SouSou copyWith({
    String? name,
    double? amount,
    SouSouPeriod? period,
    List<SouSouMember>? members,
    List<String>? paid,
    List<SouSouPayout>? payouts,
    int? updatedAt,
    bool? archived,
    int? archivedAt,
    bool clearArchivedAt = false,
  }) =>
      SouSou(
        id: id,
        name: name ?? this.name,
        amount: amount ?? this.amount,
        period: period ?? this.period,
        members: members ?? this.members,
        startAt: startAt,
        createdAt: createdAt,
        updatedAt: updatedAt ?? this.updatedAt,
        paid: paid ?? this.paid,
        payouts: payouts ?? this.payouts,
        archived: archived ?? this.archived,
        archivedAt:
            clearArchivedAt ? null : (archivedAt ?? this.archivedAt),
      );

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'amount': amount,
        'period': period.name,
        'members': members.map((m) => m.toJson()).toList(),
        'start_at': startAt,
        'created_at': createdAt,
        'updated_at': updatedAt,
        if (paid.isNotEmpty) 'paid': paid,
        if (payouts.isNotEmpty)
          'payouts': payouts.map((p) => p.toJson()).toList(),
        if (archived) 'archived': true,
        if (archivedAt != null) 'archived_at': archivedAt,
      };

  factory SouSou.fromJson(Map<String, dynamic> j) {
    final members = <SouSouMember>[];
    final rawMembers = j['members'];
    if (rawMembers is List) {
      for (final m in rawMembers) {
        if (m is Map) {
          members.add(
              SouSouMember.fromJson(Map<String, dynamic>.from(m)));
        }
      }
    }
    final ids = members.map((m) => m.id).toSet();
    final paid = <String>[];
    final rawPaid = j['paid'];
    if (rawPaid is List) {
      for (final p in rawPaid) {
        final id = p?.toString() ?? '';
        if (ids.contains(id) && !paid.contains(id)) paid.add(id);
      }
    }
    final payouts = <SouSouPayout>[];
    final rawPayouts = j['payouts'];
    if (rawPayouts is List) {
      for (final p in rawPayouts) {
        if (p is Map) {
          final payout =
              SouSouPayout.fromJson(Map<String, dynamic>.from(p));
          if (payout.memberId.isNotEmpty && payout.amount > 0) {
            payouts.add(payout);
          }
        }
      }
    }
    var period = SouSouPeriod.weekly;
    final rawPeriod = j['period']?.toString();
    for (final p in SouSouPeriod.values) {
      if (p.name == rawPeriod) period = p;
    }
    final created = (j['created_at'] as num?)?.toInt() ??
        DateTime.now().millisecondsSinceEpoch;
    return SouSou(
      id: j['id']?.toString() ?? '',
      name: j['name']?.toString() ?? '',
      amount: (j['amount'] as num?)?.toDouble() ?? 0,
      period: period,
      members: members,
      startAt: (j['start_at'] as num?)?.toInt() ?? created,
      createdAt: created,
      updatedAt: (j['updated_at'] as num?)?.toInt() ?? created,
      paid: paid,
      payouts: payouts,
      archived: j['archived'] as bool? ?? false,
      archivedAt: (j['archived_at'] as num?)?.toInt(),
    );
  }

  static String encode(List<SouSou> items) =>
      jsonEncode(items.map((e) => e.toJson()).toList());

  static List<SouSou> decode(String raw) {
    if (raw.isEmpty) return [];
    try {
      return (jsonDecode(raw) as List<dynamic>)
          .map((e) => SouSou.fromJson(e as Map<String, dynamic>))
          .where((s) => s.isValid)
          .toList();
    } catch (_) {
      return [];
    }
  }
}
