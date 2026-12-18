import 'dart:convert';

class Tx {
  final String title;
  final double amount;
  final String date;
  final bool positive;
  final String category;
  /// Milliseconds since epoch. Older records may not have this.
  final int? timestamp;

  const Tx({
    required this.title,
    required this.amount,
    required this.date,
    required this.positive,
    this.category = 'other',
    this.timestamp,
  });

  Tx copyWith({
    String? title,
    double? amount,
    String? date,
    bool? positive,
    String? category,
    int? timestamp,
  }) {
    return Tx(
      title: title ?? this.title,
      amount: amount ?? this.amount,
      date: date ?? this.date,
      positive: positive ?? this.positive,
      category: category ?? this.category,
      timestamp: timestamp ?? this.timestamp,
    );
  }

  Map<String, dynamic> toJson() => {
        'title': title,
        'amount': amount,
        'date': date,
        'positive': positive,
        'category': category,
        if (timestamp != null) 'timestamp': timestamp,
      };

  factory Tx.fromJson(Map<String, dynamic> json) => Tx(
        title: json['title'] as String? ?? '',
        amount: (json['amount'] as num?)?.toDouble() ?? 0.0,
        date: json['date'] as String? ?? '',
        positive: json['positive'] as bool? ?? true,
        category: json['category'] as String? ?? 'other',
        timestamp: (json['timestamp'] as num?)?.toInt(),
      );

  /// Best-effort epoch millis for this transaction: the stored timestamp when
  /// present, otherwise the "MMM d" string resolved against the most recent
  /// matching day (so Dec 18 recorded in 2026 resolves to 2026-12-18).
  int epochMs() {
    final ts = timestamp;
    if (ts != null) return ts;
    final now = DateTime.now();
    final parsed = _parseShortDate(date);
    if (parsed != null) {
      var candidate = DateTime(parsed.year, parsed.month, parsed.day);
      if (candidate.isAfter(now)) {
        candidate = DateTime(parsed.year - 1, parsed.month, parsed.day);
      }
      return candidate.millisecondsSinceEpoch;
    }
    return now.millisecondsSinceEpoch;
  }

  static DateTime? _parseShortDate(String raw) {
    const months = [
      'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun',
      'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec',
    ];
    final m = RegExp(r'^([A-Z][a-z]{2})\s+(\d{1,2})$').firstMatch(raw.trim());
    if (m == null) return null;
    final month = months.indexOf(m.group(1) ?? '') + 1;
    if (month == 0) return null;
    final day = int.tryParse(m.group(2) ?? '');
    if (day == null || day < 1 || day > 31) return null;
    return DateTime(DateTime.now().year, month, day);
  }

  static String encode(List<Tx> items) =>
      jsonEncode(items.map((e) => e.toJson()).toList());

  static List<Tx> decode(String raw) {
    if (raw.isEmpty) return [];
    try {
      final list = jsonDecode(raw) as List<dynamic>;
      return list.map((e) => Tx.fromJson(e as Map<String, dynamic>)).toList();
    } catch (_) {
      return [];
    }
  }
}
