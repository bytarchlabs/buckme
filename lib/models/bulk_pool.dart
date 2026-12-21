// Bulk-buy pooling: friends go in together on a bulk order to unlock a
// lower unit price.
//
// One friend starts a pool with the item, the bulk unit price and a target
// quantity. Friends add their share; when the target is reached the creator
// marks it ordered. Pools sync over the peer network and the gossip relay,
// and expire after their deadline (at most 48 hours).

import 'dart:convert';

/// One friend's share of a bulk pool.
class PoolMember {
  const PoolMember({
    required this.peerId,
    required this.name,
    required this.qty,
    required this.at,
  });

  final String peerId;
  final String name;
  final int qty;

  /// When this share was last updated (ms since epoch).
  final int at;

  Map<String, dynamic> toJson() =>
      {'peer_id': peerId, 'name': name, 'qty': qty, 'at': at};

  factory PoolMember.fromJson(Map<String, dynamic> j) => PoolMember(
        peerId: j['peer_id']?.toString() ?? '',
        name: j['name']?.toString() ?? 'Friend',
        qty: (j['qty'] as num?)?.toInt() ?? 0,
        at: (j['at'] as num?)?.toInt() ?? 0,
      );
}

/// A bulk-buy pool shared between friends.
class BulkPool {
  const BulkPool({
    required this.id,
    required this.title,
    this.store = '',
    this.unit = 'unit',
    required this.unitPrice,
    this.soloPrice,
    required this.targetQty,
    this.note = '',
    required this.createdBy,
    required this.createdByName,
    required this.createdAt,
    required this.updatedAt,
    this.deadline,
    this.members = const [],
    this.closed = false,
    this.closedAt,
  });

  /// Maximum time a pool stays open.
  static const Duration lifetime = Duration(hours: 48);

  final String id;

  /// What's being bought, e.g. "Rice".
  final String title;

  /// Where, e.g. "Central market".
  final String store;

  /// Unit name, e.g. "bag".
  final String unit;

  /// Bulk price per unit.
  final double unitPrice;

  /// Normal (solo) price per unit, when known.
  final double? soloPrice;

  /// Units needed to unlock the bulk price.
  final int targetQty;

  final String note;

  /// Peer id (and display name) of whoever started the pool.
  final String createdBy;
  final String createdByName;
  final int createdAt;

  /// Last change time; newer updates win when syncing shares.
  final int updatedAt;

  /// Optional deadline (ms since epoch), capped at [lifetime].
  final int? deadline;

  final List<PoolMember> members;

  /// True once the creator placed the order.
  final bool closed;
  final int? closedAt;

  DateTime get expiresAt {
    final fallback =
        DateTime.fromMillisecondsSinceEpoch(createdAt).add(lifetime);
    final d = deadline;
    if (d == null) return fallback;
    final dl = DateTime.fromMillisecondsSinceEpoch(d);
    return dl.isBefore(fallback) ? dl : fallback;
  }

  bool get isLive => DateTime.now().isBefore(expiresAt);

  int get totalQty => members.fold(0, (sum, m) => sum + m.qty);

  int get remaining => targetQty - totalQty < 0 ? 0 : targetQty - totalQty;

  double get progress => targetQty <= 0 ? 0 : totalQty / targetQty;

  /// Running total at the bulk price.
  double get totalCost => totalQty * unitPrice;

  /// Money saved vs the solo price at the current quantity, or null.
  double? get savings {
    final solo = soloPrice;
    if (solo == null || solo <= unitPrice) return null;
    return (solo - unitPrice) * totalQty;
  }

  /// Money saved per unit, or null when no solo price is known.
  double? get unitSaving {
    final solo = soloPrice;
    if (solo == null || solo <= unitPrice) return null;
    return solo - unitPrice;
  }

  int memberQty(String peerId) {
    for (final m in members) {
      if (m.peerId == peerId) return m.qty;
    }
    return 0;
  }

  bool hasMember(String peerId) => memberQty(peerId) > 0;

  /// "7h left" / "42m left".
  String get leftLabel {
    final left = expiresAt.difference(DateTime.now());
    if (left.isNegative) return 'expired';
    if (left.inHours >= 1) return '${left.inHours}h left';
    return '${left.inMinutes}m left';
  }

  BulkPool copyWith({
    String? note,
    int? updatedAt,
    int? deadline,
    List<PoolMember>? members,
    bool? closed,
    int? closedAt,
  }) =>
      BulkPool(
        id: id,
        title: title,
        store: store,
        unit: unit,
        unitPrice: unitPrice,
        soloPrice: soloPrice,
        targetQty: targetQty,
        note: note ?? this.note,
        createdBy: createdBy,
        createdByName: createdByName,
        createdAt: createdAt,
        updatedAt: updatedAt ?? this.updatedAt,
        deadline: deadline ?? this.deadline,
        members: members ?? this.members,
        closed: closed ?? this.closed,
        closedAt: closedAt ?? this.closedAt,
      );

  Map<String, dynamic> toJson() => {
        'id': id,
        'title': title,
        if (store.isNotEmpty) 'store': store,
        'unit': unit,
        'unit_price': unitPrice,
        if (soloPrice != null) 'solo_price': soloPrice,
        'target_qty': targetQty,
        if (note.isNotEmpty) 'note': note,
        'created_by': createdBy,
        'created_by_name': createdByName,
        'created_at': createdAt,
        'updated_at': updatedAt,
        if (deadline != null) 'deadline': deadline,
        if (members.isNotEmpty)
          'members': members.map((m) => m.toJson()).toList(),
        if (closed) 'closed': true,
        if (closedAt != null) 'closed_at': closedAt,
      };

  factory BulkPool.fromJson(Map<String, dynamic> j) {
    final rawMembers = j['members'];
    final members = <PoolMember>[];
    if (rawMembers is List) {
      for (final m in rawMembers) {
        if (m is Map) {
          final member = PoolMember.fromJson(Map<String, dynamic>.from(m));
          if (member.peerId.isNotEmpty && member.qty > 0) members.add(member);
        }
      }
    }
    final createdAt =
        (j['created_at'] as num?)?.toInt() ?? DateTime.now().millisecondsSinceEpoch;
    final rawUnit = j['unit']?.toString().trim() ?? '';
    return BulkPool(
      id: j['id']?.toString() ?? '',
      title: j['title']?.toString() ?? '',
      store: j['store']?.toString() ?? '',
      unit: rawUnit.isEmpty ? 'unit' : rawUnit,
      unitPrice: (j['unit_price'] as num?)?.toDouble() ?? 0,
      soloPrice: (j['solo_price'] as num?)?.toDouble(),
      targetQty: (j['target_qty'] as num?)?.toInt() ?? 0,
      note: j['note']?.toString() ?? '',
      createdBy: j['created_by']?.toString() ?? '',
      createdByName: j['created_by_name']?.toString() ?? '',
      createdAt: createdAt,
      updatedAt: (j['updated_at'] as num?)?.toInt() ?? createdAt,
      deadline: (j['deadline'] as num?)?.toInt(),
      members: members,
      closed: j['closed'] as bool? ?? false,
      closedAt: (j['closed_at'] as num?)?.toInt(),
    );
  }

  static String encode(List<BulkPool> items) =>
      jsonEncode(items.map((e) => e.toJson()).toList());

  static List<BulkPool> decode(String raw) {
    if (raw.isEmpty) return [];
    try {
      return (jsonDecode(raw) as List<dynamic>)
          .map((e) => BulkPool.fromJson(e as Map<String, dynamic>))
          .where((p) =>
              p.id.isNotEmpty &&
              p.title.trim().isNotEmpty &&
              p.unitPrice > 0 &&
              p.targetQty > 0 &&
              p.isLive)
          .toList();
    } catch (_) {
      return [];
    }
  }
}
