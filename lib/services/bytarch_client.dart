import 'dart:convert';

import 'package:http/http.dart' as http;

/// Shared configuration for the upstream BytArch AI portal.
class BytArchClient {
  /// Identifier registered with the portal for this app.
  static const String client = 'buckme';

  static const String baseUrl = 'https://portal.bytarch.com';
  static const String modelsEndpoint = '$baseUrl/v1/models';
  static const String chatEndpoint = '$baseUrl/v1/chat/completions';
  static const Duration timeout = Duration(seconds: 12);

  static Map<String, String> headers(String apiKey, {bool json = false}) => {
        'Accept': 'application/json',
        'Authorization': 'Bearer $apiKey',
        'X-Client': client,
        if (json) 'Content-Type': 'application/json',
      };

  /// Fetches the models available to the given API key for the `buckme` client.
  ///
  /// Supports the OpenAI-style `{ "data": [{ "id": "..." }] }` shape as well
  /// as a bare list of model ids/names.
  /// Sends an OpenAI-style chat completion request and returns the reply text.
  static Future<String> chat({
    required String apiKey,
    required String model,
    required List<Map<String, String>> messages,
  }) async {
    final body = jsonEncode({'model': model, 'messages': messages});
    final response = await http
        .post(
          Uri.parse(chatEndpoint),
          headers: headers(apiKey, json: true),
          body: body,
        )
        .timeout(timeout);
    if (response.statusCode != 200) {
      String message = 'Request failed (${response.statusCode})';
      try {
        final data = jsonDecode(response.body);
        final error = data is Map ? data['error'] : null;
        if (error is Map && error['message'] != null) {
          message = error['message'].toString();
        }
      } catch (_) {}
      throw Exception(message);
    }
    final data = jsonDecode(response.body) as Map<String, dynamic>;
    final choices = data['choices'] as List<dynamic>?;
    if (choices == null || choices.isEmpty) throw Exception('No reply from model');
    return (choices.first['message']['content'] as String? ?? '').trim();
  }

  /// Streams an OpenAI-style chat completion token-by-token via SSE
  /// (`stream: true`). Falls back to parsing a non-streamed JSON body if the
  /// server doesn't answer with `text/event-stream`.
  static Stream<String> chatStream({
    required String apiKey,
    required String model,
    required List<Map<String, String>> messages,
  }) async* {
    final client = http.Client();
    try {
      final req = http.Request('POST', Uri.parse(chatEndpoint));
      req.headers.addAll(headers(apiKey, json: true));
      req.body = jsonEncode({
        'model': model,
        'messages': messages,
        'stream': true,
      });
      final resp = await client.send(req).timeout(timeout);
      if (resp.statusCode != 200) {
        final body = await resp.stream.bytesToString();
        String message = 'Request failed (${resp.statusCode})';
        try {
          final data = jsonDecode(body);
          final error = data is Map ? data['error'] : null;
          if (error is Map && error['message'] != null) {
            message = error['message'].toString();
          }
        } catch (_) {}
        throw Exception(message);
      }
      final contentType = (resp.headers['content-type'] ?? '').toLowerCase();
      if (!contentType.contains('text/event-stream')) {
        final body = await resp.stream.bytesToString();
        final data = jsonDecode(body) as Map<String, dynamic>;
        final choices = data['choices'] as List<dynamic>?;
        final text = choices == null || choices.isEmpty
            ? ''
            : (choices.first['message']['content'] as String? ?? '');
        if (text.trim().isNotEmpty) yield text.trim();
        return;
      }
      await for (final line in resp.stream
          .transform(utf8.decoder)
          .transform(const LineSplitter())) {
        final l = line.trim();
        if (l.isEmpty || !l.startsWith('data:')) continue;
        final payload = l.substring(5).trim();
        if (payload == '[DONE]') break;
        try {
          final obj = jsonDecode(payload);
          final choices = obj is Map ? obj['choices'] : null;
          if (choices is List && choices.isNotEmpty) {
            final delta = choices.first['delta'];
            if (delta is Map && delta['content'] is String) {
              final c = delta['content'] as String;
              if (c.isNotEmpty) yield c;
            }
          }
        } catch (_) {
          // Ignore malformed SSE fragments; keep streaming.
        }
      }
    } finally {
      client.close();
    }
  }

  static Future<List<BytArchModel>> fetchModels(String apiKey) async {
    if (apiKey.trim().isEmpty) {
      throw Exception('Add your BytArch API key first');
    }
    final response = await http
        .get(Uri.parse(modelsEndpoint), headers: headers(apiKey))
        .timeout(timeout);
    if (response.statusCode != 200) {
      String message = 'Request failed (${response.statusCode})';
      try {
        final body = jsonDecode(response.body);
        if (body is Map) {
          final error = body['error'];
          if (error is Map && error['message'] != null) {
            message = error['message'].toString();
          } else if (error is String) {
            message = error;
          }
        }
      } catch (_) {}
      throw Exception(message);
    }

    final data = jsonDecode(response.body);
    final raw = data is Map ? data['data'] : data;
    if (raw is! List) throw Exception('Unexpected models response');

    final models = <BytArchModel>[];
    final seen = <String>{};
    for (final item in raw) {
      final id = item is String
          ? item
          : (item is Map ? item['id']?.toString() ?? item['name']?.toString() : null);
      if (id == null || id.trim().isEmpty) continue;
      final key = id.trim().toLowerCase();
      if (!seen.add(key)) continue;
      final map = item is Map ? item : null;
      models.add(BytArchModel(
        id: id.trim(),
        ownedBy: map?['owned_by']?.toString(),
        contextWindow: map?['context_window']?.toString(),
      ));
    }
    models.sort((a, b) => a.id.toLowerCase().compareTo(b.id.toLowerCase()));
    return models;
  }
}

class BytArchModel {
  final String id;
  final String? ownedBy;
  final String? contextWindow;

  const BytArchModel({required this.id, this.ownedBy, this.contextWindow});
}
