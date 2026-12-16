import 'dart:convert';

class Tx {
  final String title;
  final double amount;
  final String date;
  final bool positive;
  final String category;
  const Tx({required this.title, required this.amount, required this.date, required this.positive, this.category = 'other'});

  Map<String, dynamic> toJson() => {
        'title': title,
        'amount': amount,
        'date': date,
        'positive': positive,
        'category': category,
      };

  factory Tx.fromJson(Map<String, dynamic> json) => Tx(
        title: json['title'] as String? ?? '',
        amount: (json['amount'] as num?)?.toDouble() ?? 0.0,
        date: json['date'] as String? ?? '',
        positive: json['positive'] as bool? ?? true,
        category: json['category'] as String? ?? 'other',
      );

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