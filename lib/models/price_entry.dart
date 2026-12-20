// Crowdsourced price book: prices the user and friends paid for everyday
// items at different stores.
//
// Each entry is one observed price (item, store, price, optional pack size
// and note). Entries sync over the peer network and the gossip relay, and
// live on the phone so the price compare screen can show the latest price
// per store and who's cheapest. Old entries stay until the user removes
// them; the latest price for a store always wins.

import 'dart:convert';

/// One observed price for an item at a store.
class PriceEntry {
  const PriceEntry({
    required this.id,
    required this.item,
    required this.store,
    required this.price,
    this.size = '',
    this.note = '',
    required this.createdBy,
    required this.createdByName,
    required this.updatedAt,
  });

  final String id;

  /// Item name, e.g. "Rice".
  final String item;

  /// Store / place, e.g. "Central market".
  final String store;

  /// Price paid.
  final double price;

  /// Pack size shown next to the price, e.g. "5 kg".
  final String size;

  final String note;

  /// Peer id (and display name) of whoever recorded the price.
  final String createdBy;
  final String createdByName;

  /// When the price was recorded (ms since epoch).
  final int updatedAt;

  /// Normalized item key used to group the same item across stores.
  String get groupKey => keyFor(item);

  /// Normalized store key used to keep only the latest price per store.
  String get storeKey => keyFor(store);

  static String keyFor(String raw) =>
      raw.toLowerCase().trim().replaceAll(RegExp(r'\s+'), ' ');

  Map<String, dynamic> toJson() => {
        'id': id,
        'item': item,
        'store': store,
        'price': price,
        if (size.isNotEmpty) 'size': size,
        if (note.isNotEmpty) 'note': note,
        'created_by': createdBy,
        'created_by_name': createdByName,
        'updated_at': updatedAt,
      };

  factory PriceEntry.fromJson(Map<String, dynamic> j) => PriceEntry(
        id: j['id']?.toString() ?? '',
        item: j['item']?.toString() ?? '',
        store: j['store']?.toString() ?? '',
        price: (j['price'] as num?)?.toDouble() ?? 0,
        size: j['size']?.toString() ?? '',
        note: j['note']?.toString() ?? '',
        createdBy: j['created_by']?.toString() ?? '',
        createdByName: j['created_by_name']?.toString() ?? '',
        updatedAt: (j['updated_at'] as num?)?.toInt() ??
            DateTime.now().millisecondsSinceEpoch,
      );

  static String encode(List<PriceEntry> items) =>
      jsonEncode(items.map((e) => e.toJson()).toList());

  static List<PriceEntry> decode(String raw) {
    if (raw.isEmpty) return [];
    try {
      return (jsonDecode(raw) as List<dynamic>)
          .map((e) => PriceEntry.fromJson(e as Map<String, dynamic>))
          .where((p) =>
              p.id.isNotEmpty &&
              p.item.trim().isNotEmpty &&
              p.store.trim().isNotEmpty &&
              p.price > 0)
          .toList();
    } catch (_) {
      return [];
    }
  }
}
