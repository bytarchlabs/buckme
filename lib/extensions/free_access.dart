// The portal's free-access switch.
//
// The NewGen TV website reads GET /v1/extensions/policy so the admin can make
// every extension free (or paid) without shipping an app update. The app makes
// the same check before it enforces an extension's `access` block or its
// online subscription: when the portal answers freeAccess=true, the code lock
// and the online check are skipped. A failed check counts as free so a missing
// answer can never lock anyone out.

import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;

import 'package:buckme_savings/services/bytarch_client.dart';

/// Cached answer of GET /v1/extensions/policy.
class ExtensionFreeAccess {
  ExtensionFreeAccess._();

  static const Duration _ttl = Duration(seconds: 60);
  static const Duration _timeout = Duration(seconds: 5);

  static bool _free = false;
  static DateTime? _checkedAt;
  static Future<bool>? _pending;

  /// The last known answer. False until the portal has been asked (a failed\n  /// or missing answer then counts as free).
  static bool get free => _free;

  /// Reads the portal policy (cached for a minute) and returns [free].
  static Future<bool> refresh({bool force = false}) async {
    final now = DateTime.now();
    if (!force && _checkedAt != null && now.difference(_checkedAt!) < _ttl) {
      return _free;
    }
    final pending = _pending;
    if (pending != null) return pending;
    final future = _fetch();
    _pending = future;
    try {
      return await future;
    } finally {
      _pending = null;
    }
  }

  static Future<bool> _fetch() async {
    var free = true;
    try {
      final uri = Uri.parse('${BytArchClient.baseUrl}/v1/extensions/policy');
      final response = await http.get(
        uri,
        headers: const {'User-Agent': 'BuckMe/1.0'},
      ).timeout(_timeout);
      if (response.statusCode == 200) {
        final decoded = jsonDecode(response.body);
        if (decoded is Map && decoded['freeAccess'] is bool) {
          free = decoded['freeAccess'] != false;
        }
      }
    } catch (_) {}
    _free = free;
    _checkedAt = DateTime.now();
    return free;
  }

  /// Test hook: set the current answer without a network call.
  static void debugSet(bool free) {
    _free = free;
    _checkedAt = DateTime.now();
  }

  /// Test hook: forget the cache (paid by default).
  static void reset() {
    _free = false;
    _checkedAt = null;
    _pending = null;
  }
}