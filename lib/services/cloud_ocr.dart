import 'dart:convert';
import 'package:http/http.dart' as http;
import 'package:buckme_savings/storage/user_prefs.dart';

class CloudReceiptResult {
  final String? merchant;
  final double? amount;
  final String? date;
  final String? category;
  final String raw;
  CloudReceiptResult({this.merchant, this.amount, this.date, this.category, required this.raw});
}

class CloudOcrService {
  static const String endpoint = 'https://portal.bytarch.com/v1/chat/completions';
  static const String clientHeader = 'buckme-savings/1.0 (flutter-android)';

  static Future<CloudReceiptResult> extract(String ocrText) async {
    final apiKey = await UserPrefs.getApiKey();
    final model = await UserPrefs.getApiModel();
    if (apiKey.isEmpty || model.isEmpty) {
      throw Exception('API key or model not configured');
    }

    final prompt = '''You are a receipt parser. Given OCR text from a receipt, extract structured data.
Return ONLY a JSON object with these fields:
- merchant: string (store/merchant name) or null
- amount: number (total amount paid) or null
- date: string (receipt date, e.g. "Jan 5") or null
- category: string (one of: food, transport, shopping, bills, other) or null

OCR text:
$ocrText''';

    final body = jsonEncode({
      'model': model,
      'messages': [
        {'role': 'user', 'content': prompt},
      ],
    });

    final resp = await http.post(
      Uri.parse(endpoint),
      headers: {
        'Authorization': 'Bearer $apiKey',
        'Content-Type': 'application/json',
        'X-Client': clientHeader,
      },
      body: body,
    );

    if (resp.statusCode != 200) {
      throw Exception('API error ${resp.statusCode}: ${resp.body}');
    }

    final data = jsonDecode(resp.body) as Map<String, dynamic>;
    final choices = data['choices'] as List<dynamic>?;
    final content = (choices != null && choices.isNotEmpty)
        ? (choices.first['message']['content'] as String? ?? '')
        : '';

    // Try to parse JSON from content
    String? merchant;
    double? amount;
    String? date;
    String? category;
    try {
      final cleaned = content.trim();
      final start = cleaned.indexOf('{');
      final end = cleaned.lastIndexOf('}');
      if (start != -1 && end != -1 && end > start) {
        final obj = jsonDecode(cleaned.substring(start, end + 1)) as Map<String, dynamic>;
        merchant = obj['merchant']?.toString();
        final a = obj['amount'];
        if (a is num) amount = a.toDouble();
        else if (a is String) amount = double.tryParse(a);
        date = obj['date']?.toString();
        category = obj['category']?.toString();
      }
    } catch (_) {}

    return CloudReceiptResult(merchant: merchant, amount: amount, date: date, category: category, raw: content);
  }
}