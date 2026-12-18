import 'dart:convert';

/// A thing the user wants to save for, linked loosely to the main goal.
class WishItem {
  final String id;
  final String title;
  final double price;
  final String note;
  final bool bought;

  const WishItem({
    required this.id,
    required this.title,
    required this.price,
    this.note = '',
    this.bought = false,
  });

  Map<String, dynamic> toJson() => {
        'id': id,
        'title': title,
        'price': price,
        'note': note,
        'bought': bought,
      };

  factory WishItem.fromJson(Map<String, dynamic> j) => WishItem(
        id: j['id']?.toString() ?? '',
        title: j['title']?.toString() ?? '',
        price: (j['price'] as num?)?.toDouble() ?? 0,
        note: j['note']?.toString() ?? '',
        bought: j['bought'] as bool? ?? false,
      );

  WishItem copyWith({String? title, double? price, String? note, bool? bought}) => WishItem(
        id: id,
        title: title ?? this.title,
        price: price ?? this.price,
        note: note ?? this.note,
        bought: bought ?? this.bought,
      );

  static String encode(List<WishItem> items) => jsonEncode(items.map((e) => e.toJson()).toList());

  static List<WishItem> decode(String raw) {
    if (raw.isEmpty) return [];
    try {
      return (jsonDecode(raw) as List<dynamic>)
          .map((e) => WishItem.fromJson(e as Map<String, dynamic>))
          .toList();
    } catch (_) {
      return [];
    }
  }
}

/// A repeating expense with a due date.
class RecurringItem {
  final String id;
  final String title;
  final double amount;
  final String category;
  final int intervalDays;
  final String nextDue; // ISO yyyy-MM-dd

  const RecurringItem({
    required this.id,
    required this.title,
    required this.amount,
    required this.category,
    required this.intervalDays,
    required this.nextDue,
  });

  Map<String, dynamic> toJson() => {
        'id': id,
        'title': title,
        'amount': amount,
        'category': category,
        'intervalDays': intervalDays,
        'nextDue': nextDue,
      };

  factory RecurringItem.fromJson(Map<String, dynamic> j) => RecurringItem(
        id: j['id']?.toString() ?? '',
        title: j['title']?.toString() ?? '',
        amount: (j['amount'] as num?)?.toDouble() ?? 0,
        category: j['category']?.toString() ?? 'bills',
        intervalDays: (j['intervalDays'] as num?)?.toInt() ?? 30,
        nextDue: j['nextDue']?.toString() ?? '',
      );

  static String encode(List<RecurringItem> items) => jsonEncode(items.map((e) => e.toJson()).toList());

  static List<RecurringItem> decode(String raw) {
    if (raw.isEmpty) return [];
    try {
      return (jsonDecode(raw) as List<dynamic>)
          .map((e) => RecurringItem.fromJson(e as Map<String, dynamic>))
          .toList();
    } catch (_) {
      return [];
    }
  }
}

/// A family member's pledged contribution toward the shared goal.
class Pledge {
  final String id;
  final String name;
  final double pledged;
  final double given;

  const Pledge({
    required this.id,
    required this.name,
    required this.pledged,
    required this.given,
  });

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'pledged': pledged,
        'given': given,
      };

  factory Pledge.fromJson(Map<String, dynamic> j) => Pledge(
        id: j['id']?.toString() ?? '',
        name: j['name']?.toString() ?? '',
        pledged: (j['pledged'] as num?)?.toDouble() ?? 0,
        given: (j['given'] as num?)?.toDouble() ?? 0,
      );

  static String encode(List<Pledge> items) => jsonEncode(items.map((e) => e.toJson()).toList());

  static List<Pledge> decode(String raw) {
    if (raw.isEmpty) return [];
    try {
      return (jsonDecode(raw) as List<dynamic>)
          .map((e) => Pledge.fromJson(e as Map<String, dynamic>))
          .toList();
    } catch (_) {
      return [];
    }
  }
}

/// Savings challenge: 52-week ladder, a no-spend stretch, or custom target.
class Challenge {
  final String id;
  final String kind; // 'weekly52' | 'nospend' | 'custom'
  final String title;
  final double target;
  final String startIso;
  final bool active;

  const Challenge({
    required this.id,
    required this.kind,
    required this.title,
    required this.target,
    required this.startIso,
    this.active = true,
  });

  int get weekNumber {
    final start = DateTime.tryParse(startIso) ?? DateTime.now();
    final days = DateTime.now().difference(start).inDays;
    if (days < 0) return 1;
    return (days / 7).floor() + 1;
  }

  double expectedSaved() {
    if (kind == 'weekly52') {
      final week = weekNumber.clamp(1, 52);
      // Sum 1..week * base, where base = target / 1378 (sum of 1..52).
      return (week * (week + 1) / 2) * (target / 1378);
    }
    final weeks = weekNumber.clamp(1, 52);
    return target * (weeks / 52);
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'kind': kind,
        'title': title,
        'target': target,
        'startIso': startIso,
        'active': active,
      };

  factory Challenge.fromJson(Map<String, dynamic> j) => Challenge(
        id: j['id']?.toString() ?? '',
        kind: j['kind']?.toString() ?? 'custom',
        title: j['title']?.toString() ?? 'Challenge',
        target: (j['target'] as num?)?.toDouble() ?? 0,
        startIso: j['startIso']?.toString() ?? DateTime.now().toIso8601String(),
        active: j['active'] as bool? ?? true,
      );

  static String encode(List<Challenge> items) => jsonEncode(items.map((e) => e.toJson()).toList());

  static List<Challenge> decode(String raw) {
    if (raw.isEmpty) return [];
    try {
      return (jsonDecode(raw) as List<dynamic>)
          .map((e) => Challenge.fromJson(e as Map<String, dynamic>))
          .toList();
    } catch (_) {
      return [];
    }
  }
}

/// User-pinned note on the map (ATM, bus stop, anywhere).
class MapNote {
  final String id;
  final double lat;
  final double lng;
  final String title;
  final String note;

  const MapNote({
    required this.id,
    required this.lat,
    required this.lng,
    required this.title,
    required this.note,
  });

  Map<String, dynamic> toJson() => {
        'id': id,
        'lat': lat,
        'lng': lng,
        'title': title,
        'note': note,
      };

  factory MapNote.fromJson(Map<String, dynamic> j) => MapNote(
        id: j['id']?.toString() ?? '',
        lat: (j['lat'] as num?)?.toDouble() ?? 0,
        lng: (j['lng'] as num?)?.toDouble() ?? 0,
        title: j['title']?.toString() ?? '',
        note: j['note']?.toString() ?? '',
      );

  MapNote copyWith({String? title, String? note}) => MapNote(
        id: id,
        lat: lat,
        lng: lng,
        title: title ?? this.title,
        note: note ?? this.note,
      );

  static String encode(List<MapNote> items) => jsonEncode(items.map((e) => e.toJson()).toList());

  static List<MapNote> decode(String raw) {
    if (raw.isEmpty) return [];
    try {
      return (jsonDecode(raw) as List<dynamic>)
          .map((e) => MapNote.fromJson(e as Map<String, dynamic>))
          .toList();
    } catch (_) {
      return [];
    }
  }
}
