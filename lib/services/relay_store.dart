// Local storage for the gossip relay.
//
// Keeps the envelopes this device still has to forward and, separately, the
// ids it has already handled (so a re-sent update is never processed twice).
// Both lists are bounded and pruned by age, so the file can't grow forever.

import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import 'package:buckme_savings/models/relay.dart';

class RelayStore {
  RelayStore._();
  static final RelayStore instance = RelayStore._();

  static const String _queueKey = 'relay_queue';
  static const String _seenKey = 'relay_seen';

  /// Remember this many ids at most (oldest drop first).
  static const int maxSeen = 400;
  static const int maxQueue = 120;

  SharedPreferences? _prefs;

  Future<SharedPreferences> _p() async =>
      _prefs ??= await SharedPreferences.getInstance();

  /// Envelopes waiting to be forwarded (live only).
  Future<List<RelayEnvelope>> loadQueue() async {
    final prefs = await _p();
    final list = RelayEnvelope.decode(prefs.getString(_queueKey) ?? '')
        .where((e) => e.isLive)
        .toList();
    return list;
  }

  Future<void> saveQueue(List<RelayEnvelope> queue) async {
    final prefs = await _p();
    final trimmed = queue.length > maxQueue
        ? queue.sublist(queue.length - maxQueue)
        : queue;
    await prefs.setString(_queueKey, RelayEnvelope.encode(trimmed));
  }

  /// Id -> handled time (ms).
  Future<Map<String, int>> loadSeen() async {
    final prefs = await _p();
    return _decodeSeen(prefs.getString(_seenKey) ?? '');
  }

  Future<void> saveSeen(Map<String, int> seen) async {
    final prefs = await _p();
    // Drop the oldest entries beyond the cap.
    final entries = seen.entries.toList()
      ..sort((a, b) => a.value.compareTo(b.value));
    final kept = entries.length > maxSeen
        ? Map.fromEntries(entries.sublist(entries.length - maxSeen))
        : seen;
    await prefs.setString(_seenKey, jsonEncode(kept));
  }

  /// Forgets the relay history (used by "Clear all data").
  Future<void> clear() async {
    final prefs = await _p();
    await prefs.remove(_queueKey);
    await prefs.remove(_seenKey);
  }

  Map<String, int> _decodeSeen(String raw) {
    if (raw.isEmpty) return {};
    try {
      final map = jsonDecode(raw) as Map<String, dynamic>;
      return map.map((k, v) => MapEntry(k, (v as num).toInt()));
    } catch (_) {
      return {};
    }
  }
}
