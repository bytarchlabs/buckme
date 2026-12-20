// A good deal a friend spotted and pinned on the map.
//
// One friend drops a pin at the shop/market with what's on offer, the price
// and an optional usual price. Friends see it on the map and are told how
// much they'd save. Deals expire on their own and travel over the peer
// network (and the gossip relay when a friend is offline).

import 'dart:convert';

/// A deal pin shared between friends.
class DealPin {
  const DealPin({
    required this.id,
    required this.title,
    required this.store,
    required this.price,
    this.wasPrice,
    this.note = '',
    required this.lat,
    required this.lng,
    required this.createdBy,
    required this.createdByName,
    required this.createdAt,
  });

  /// How long a deal pin stays on friends' maps.
  static const Duration lifetime = Duration(hours: 24);

  final String id;

  /// What's on offer, e.g. "Rice 5 kg".
  final String title;

  /// Where it is, e.g. "Central market".
  final String store;

  /// The deal price.
  final double price;

  /// The usual price, when the friend knows it.
  final double? wasPrice;

  final String note;
  final double lat;
  final double lng;

  /// Peer id (and display name) of whoever shared the deal.
  final String createdBy;
  final String createdByName;
  final int createdAt;

  DateTime get expiresAt =>
      DateTime.fromMillisecondsSinceEpoch(createdAt).add(lifetime);

  bool get isLive => DateTime.now().isBefore(expiresAt);

  /// Money saved compared with [wasPrice], or null when unknown.
  double? get saving {
    final was = wasPrice;
    if (was == null || was <= price) return null;
    return was - price;
  }

  /// Percent off the usual price, or null when unknown.
  int? get discountPercent {
    final was = wasPrice;
    if (was == null || was <= 0 || was <= price) return null;
    return (((was - price) / was) * 100).round();
  }

  /// "5h left" / "42m left".
  String get leftLabel {
    final left = expiresAt.difference(DateTime.now());
    if (left.isNegative) return 'expired';
    if (left.inHours >= 1) return '${left.inHours}h left';
    return '${left.inMinutes}m left';
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'title': title,
        'store': store,
        'price': price,
        if (wasPrice != null) 'was_price': wasPrice,
        'note': note,
        'lat': lat,
        'lng': lng,
        'created_by': createdBy,
        'created_by_name': createdByName,
        'created_at': createdAt,
      };

  factory DealPin.fromJson(Map<String, dynamic> j) => DealPin(
        id: j['id']?.toString() ?? '',
        title: j['title']?.toString() ?? 'Deal',
        store: j['store']?.toString() ?? '',
        price: (j['price'] as num?)?.toDouble() ?? 0,
        wasPrice: (j['was_price'] as num?)?.toDouble(),
        note: j['note']?.toString() ?? '',
        lat: (j['lat'] as num?)?.toDouble() ?? 0,
        lng: (j['lng'] as num?)?.toDouble() ?? 0,
        createdBy: j['created_by']?.toString() ?? '',
        createdByName: j['created_by_name']?.toString() ?? '',
        createdAt: (j['created_at'] as num?)?.toInt() ??
            DateTime.now().millisecondsSinceEpoch,
      );

  static String encode(List<DealPin> items) =>
      jsonEncode(items.map((e) => e.toJson()).toList());

  static List<DealPin> decode(String raw) {
    if (raw.isEmpty) return [];
    try {
      return (jsonDecode(raw) as List<dynamic>)
          .map((e) => DealPin.fromJson(e as Map<String, dynamic>))
          .where((d) => d.id.isNotEmpty && d.isLive)
          .toList();
    } catch (_) {
      return [];
    }
  }
}
