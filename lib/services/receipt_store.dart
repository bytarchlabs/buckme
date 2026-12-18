import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

/// A scanned receipt kept in the archive.
class Receipt {
  final String id;
  final String imagePath;
  final double amount;
  final String merchant;
  final String category;
  final DateTime scannedAt;
  final bool expense;

  const Receipt({
    required this.id,
    required this.imagePath,
    required this.amount,
    required this.merchant,
    required this.category,
    required this.scannedAt,
    this.expense = true,
  });

  Map<String, dynamic> toJson() => {
        'id': id,
        'imagePath': imagePath,
        'amount': amount,
        'merchant': merchant,
        'category': category,
        'scannedAt': scannedAt.millisecondsSinceEpoch,
        'expense': expense,
      };

  factory Receipt.fromJson(Map<String, dynamic> json) => Receipt(
        id: json['id']?.toString() ?? '',
        imagePath: json['imagePath']?.toString() ?? '',
        amount: (json['amount'] as num?)?.toDouble() ?? 0.0,
        merchant: json['merchant']?.toString() ?? '',
        category: json['category']?.toString() ?? 'other',
        scannedAt: DateTime.fromMillisecondsSinceEpoch(
          (json['scannedAt'] as num?)?.toInt() ?? 0,
        ),
        expense: json['expense'] as bool? ?? true,
      );
}

/// Persists scanned receipts in shared_preferences so they survive restarts.
class ReceiptStore {
  ReceiptStore._();
  static final ReceiptStore instance = ReceiptStore._();

  static const _key = 'buckme_receipts';

  Future<List<Receipt>> load() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_key) ?? '';
    if (raw.isEmpty) return [];
    try {
      final list = jsonDecode(raw) as List<dynamic>;
      return list
          .map((e) => Receipt.fromJson(e as Map<String, dynamic>))
          .toList();
    } catch (_) {
      return [];
    }
  }

  Future<void> add(Receipt receipt) async {
    final items = await load();
    items.insert(0, receipt);
    await _save(items);
  }

  Future<void> remove(String id) async {
    final items = await load();
    items.removeWhere((r) => r.id == id);
    await _save(items);
  }

  Future<void> clear() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_key);
  }

  Future<void> _save(List<Receipt> items) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_key, jsonEncode(items.map((r) => r.toJson()).toList()));
  }
}
