// Receipt splitting between friends over peer data channels.
//
// One friend splits a bill into equal shares (their own share plus selected
// friends) and sends each participant their share directly over the peer
// data connection. Friends mark their share paid; the creator can mark cash
// received too. Splits stay private to the people on the bill and expire.

import 'dart:convert';

/// One person's slice of a split receipt.
class SplitShare {
  const SplitShare({
    required this.peerId,
    required this.name,
    required this.amount,
    this.paid = false,
    this.paidAt,
  });

  final String peerId;
  final String name;
  final double amount;

  /// True once this person's share has been marked paid.
  final bool paid;

  /// When the share was marked paid (ms since epoch).
  final int? paidAt;

  Map<String, dynamic> toJson() => {
        'peer_id': peerId,
        'name': name,
        'amount': amount,
        if (paid) 'paid': true,
        if (paidAt != null) 'paid_at': paidAt,
      };

  factory SplitShare.fromJson(Map<String, dynamic> j) {
    final paid = j['paid'] == true;
    return SplitShare(
      peerId: j['peer_id']?.toString() ?? '',
      name: j['name']?.toString() ?? '',
      amount: (j['amount'] as num?)?.toDouble() ?? 0,
      paid: paid,
      paidAt: paid ? (j['paid_at'] as num?)?.toInt() : null,
    );
  }

  SplitShare copyWith({
    String? name,
    double? amount,
    bool? paid,
    int? paidAt,
  }) {
    final nextPaid = paid ?? this.paid;
    return SplitShare(
      peerId: peerId,
      name: name ?? this.name,
      amount: amount ?? this.amount,
      paid: nextPaid,
      paidAt: nextPaid ? (paidAt ?? this.paidAt) : null,
    );
  }
}

/// A receipt split among friends.
class ReceiptSplit {
  const ReceiptSplit({
    required this.id,
    this.receiptId = '',
    required this.merchant,
    required this.total,
    this.note = '',
    required this.createdBy,
    required this.createdByName,
    required this.createdAt,
    required this.updatedAt,
    this.shares = const [],
  });

  /// Maximum time a split stays active.
  static const Duration lifetime = Duration(hours: 48);

  final String id;

  /// Id of the archived receipt this split came from, when there is one.
  final String receiptId;

  final String merchant;
  final double total;
  final String note;

  /// Peer id (and display name) of whoever created the split.
  final String createdBy;
  final String createdByName;
  final int createdAt;

  /// Last change time; newer updates win when syncing paid status.
  final int updatedAt;

  /// Everyone's slice, including the creator's own slice when they are on it.
  final List<SplitShare> shares;

  DateTime get expiresAt =>
      DateTime.fromMillisecondsSinceEpoch(createdAt).add(lifetime);

  bool get isLive => DateTime.now().isBefore(expiresAt);

  /// "41h left" / "25m left".
  String get leftLabel {
    final left = expiresAt.difference(DateTime.now());
    if (left.isNegative) return 'expired';
    if (left.inHours >= 1) return '${left.inHours}h left';
    return '${left.inMinutes}m left';
  }

  String get title => merchant.trim().isEmpty ? 'Receipt' : merchant.trim();

  /// Shares owed by friends (everyone except the creator).
  List<SplitShare> get friendShares =>
      shares.where((s) => s.peerId != createdBy).toList();

  SplitShare? shareFor(String peerId) {
    for (final s in shares) {
      if (s.peerId == peerId) return s;
    }
    return null;
  }

  bool includes(String peerId) => shareFor(peerId) != null;

  /// Total owed back to the creator by friends.
  double get friendsTotal =>
      friendShares.fold(0.0, (sum, s) => sum + s.amount);

  double get paidTotal =>
      friendShares.where((s) => s.paid).fold(0.0, (sum, s) => sum + s.amount);

  double get outstandingTotal {
    final left = friendsTotal - paidTotal;
    return left < 0 ? 0 : left;
  }

  int get paidCount => friendShares.where((s) => s.paid).length;

  int get friendCount => friendShares.length;

  bool get allPaid => friendCount > 0 && friendShares.every((s) => s.paid);

  bool get isValid {
    if (id.isEmpty || createdBy.isEmpty || merchant.trim().isEmpty) {
      return false;
    }
    if (total <= 0 || shares.isEmpty) return false;
    final ids = <String>{};
    var sum = 0.0;
    for (final s in shares) {
      if (s.peerId.isEmpty || s.name.trim().isEmpty || s.amount <= 0) {
        return false;
      }
      if (!ids.add(s.peerId)) return false;
      sum += s.amount;
    }
    if ((sum - total).abs() > 0.02) return false;
    return true;
  }

  ReceiptSplit copyWith({
    String? note,
    int? updatedAt,
    List<SplitShare>? shares,
  }) =>
      ReceiptSplit(
        id: id,
        receiptId: receiptId,
        merchant: merchant,
        total: total,
        note: note ?? this.note,
        createdBy: createdBy,
        createdByName: createdByName,
        createdAt: createdAt,
        updatedAt: updatedAt ?? this.updatedAt,
        shares: shares ?? this.shares,
      );

  Map<String, dynamic> toJson() => {
        'id': id,
        if (receiptId.isNotEmpty) 'receipt_id': receiptId,
        'merchant': merchant,
        'total': total,
        if (note.isNotEmpty) 'note': note,
        'created_by': createdBy,
        'created_by_name': createdByName,
        'created_at': createdAt,
        'updated_at': updatedAt,
        'shares': shares.map((s) => s.toJson()).toList(),
      };

  factory ReceiptSplit.fromJson(Map<String, dynamic> j) {
    final rawShares = j['shares'];
    final shares = <SplitShare>[];
    if (rawShares is List) {
      for (final s in rawShares) {
        if (s is Map) {
          final share = SplitShare.fromJson(Map<String, dynamic>.from(s));
          if (share.peerId.isNotEmpty && share.amount > 0) shares.add(share);
        }
      }
    }
    final created =
        (j['created_at'] as num?)?.toInt() ?? DateTime.now().millisecondsSinceEpoch;
    return ReceiptSplit(
      id: j['id']?.toString() ?? '',
      receiptId: j['receipt_id']?.toString() ?? '',
      merchant: j['merchant']?.toString() ?? '',
      total: (j['total'] as num?)?.toDouble() ?? 0,
      note: j['note']?.toString() ?? '',
      createdBy: j['created_by']?.toString() ?? '',
      createdByName: j['created_by_name']?.toString() ?? '',
      createdAt: created,
      updatedAt: (j['updated_at'] as num?)?.toInt() ?? created,
      shares: shares,
    );
  }

  static String encode(List<ReceiptSplit> items) =>
      jsonEncode(items.map((e) => e.toJson()).toList());

  static List<ReceiptSplit> decode(String raw) {
    if (raw.isEmpty) return [];
    try {
      return (jsonDecode(raw) as List<dynamic>)
          .map((e) => ReceiptSplit.fromJson(e as Map<String, dynamic>))
          .where((s) => s.isValid && s.isLive)
          .toList();
    } catch (_) {
      return [];
    }
  }
}
