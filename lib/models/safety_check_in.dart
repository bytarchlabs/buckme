// Safety check-ins: set a timer before you head out (walking home alone,
// meeting someone new, a late shift), pick trusted friends, and confirm you
// are safe before it runs out. If the timer expires unconfirmed, everyone
// on the list gets a heads-up on their own phone so they can reach you.
//
// This is NOT an emergency service: the alert only travels over the peer
// network (and the gossip relay for friends who are offline), so it needs
// connectivity and is best-effort. The app never promises delivery.

import 'dart:convert';

/// Where a safety check-in is in its life.
enum SafetyStatus { armed, safe, expired }

class SafetyCheckIn {
  const SafetyCheckIn({
    required this.id,
    required this.createdAt,
    required this.dueAt,
    required this.contacts,
    required this.status,
    this.note = '',
    this.confirmedAt,
    this.expiredAt,
  });

  /// Shortest and longest timer the UI offers.
  static const Duration minDuration = Duration(minutes: 5);
  static const Duration maxDuration = Duration(hours: 8);

  static const int maxContacts = 8;
  static const int maxNoteLength = 120;

  final String id;

  /// When the timer started (ms since epoch).
  final int createdAt;

  /// When the user must confirm by.
  final int dueAt;

  /// Peer ids of the friends who get the heads-up if it expires.
  final List<String> contacts;

  final SafetyStatus status;

  /// Optional context, e.g. "Walking home from work".
  final String note;

  /// When the user confirmed they are safe.
  final int? confirmedAt;

  /// When the timer ran out without a confirmation.
  final int? expiredAt;

  bool get isArmed => status == SafetyStatus.armed;

  bool get isSafe => status == SafetyStatus.safe;

  bool get isExpired => status == SafetyStatus.expired;

  /// Milliseconds left before the timer runs out (negative when past due).
  int get msLeft => dueAt - DateTime.now().millisecondsSinceEpoch;

  bool get isPastDue => msLeft <= 0;

  /// "4m left" / "overdue by 2m".
  String get leftLabel {
    final left = msLeft;
    if (left <= 0) {
      final over = -left;
      return 'overdue by ${over < 60000 ? '${(over / 1000).round()}s' : '${(over / 60000).round()}m'}';
    }
    if (left < 60000) return '${(left / 1000).round()}s left';
    if (left < 3600000) return '${(left / 60000).round()}m left';
    return '${(left / 3600000).round()}h left';
  }

  SafetyCheckIn copyWith({
    SafetyStatus? status,
    int? confirmedAt,
    int? expiredAt,
  }) =>
      SafetyCheckIn(
        id: id,
        createdAt: createdAt,
        dueAt: dueAt,
        contacts: contacts,
        note: note,
        status: status ?? this.status,
        confirmedAt: confirmedAt ?? this.confirmedAt,
        expiredAt: expiredAt ?? this.expiredAt,
      );

  Map<String, dynamic> toJson() => {
        'id': id,
        'created_at': createdAt,
        'due_at': dueAt,
        'contacts': contacts,
        'note': note,
        'status': status.name,
        if (confirmedAt != null) 'confirmed_at': confirmedAt,
        if (expiredAt != null) 'expired_at': expiredAt,
      };

  factory SafetyCheckIn.fromJson(Map<String, dynamic> j) {
    int ts(String key) {
      final raw = j[key];
      return raw is num
          ? raw.toInt()
          : int.tryParse(raw?.toString() ?? '') ?? 0;
    }

    final status = SafetyStatus.values.firstWhere(
      (s) => s.name == (j['status']?.toString() ?? ''),
      orElse: () => SafetyStatus.armed,
    );
    final contacts = (j['contacts'] as List<dynamic>? ?? const [])
        .map((e) => e.toString().trim())
        .where((e) => e.isNotEmpty)
        .take(maxContacts)
        .toList();
    return SafetyCheckIn(
      id: j['id']?.toString() ?? '',
      createdAt: ts('created_at'),
      dueAt: ts('due_at'),
      contacts: contacts,
      note: (j['note']?.toString() ?? '').trim(),
      status: status,
      confirmedAt:
          j['confirmed_at'] is num ? (j['confirmed_at'] as num).toInt() : null,
      expiredAt:
          j['expired_at'] is num ? (j['expired_at'] as num).toInt() : null,
    );
  }

  static String encode(List<SafetyCheckIn> items) =>
      jsonEncode(items.map((e) => e.toJson()).toList());

  static List<SafetyCheckIn> decode(String raw) {
    if (raw.isEmpty) return [];
    try {
      return (jsonDecode(raw) as List<dynamic>)
          .map((e) => SafetyCheckIn.fromJson(e as Map<String, dynamic>))
          .toList();
    } catch (_) {
      return [];
    }
  }
}
