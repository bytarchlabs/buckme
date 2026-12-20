// Persistent inbox for AI-generated savings tips.
//
// Tips are written by the local chat model (see TipService) and kept here so
// the user can read them later from the Tips page, even after dismissing the
// notification.

import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// One tip in the inbox.
class SavingsTip {
  const SavingsTip({
    required this.id,
    required this.title,
    required this.body,
    required this.category,
    required this.timestamp,
    this.read = false,
  });

  final int id;
  final String title;
  final String body;

  /// Short label: 'spending', 'saving', 'budget', 'goal', 'habit'…
  final String category;
  final int timestamp;
  final bool read;

  SavingsTip copyWith({bool? read}) => SavingsTip(
        id: id,
        title: title,
        body: body,
        category: category,
        timestamp: timestamp,
        read: read ?? this.read,
      );

  Map<String, dynamic> toJson() => {
        'id': id,
        'title': title,
        'body': body,
        'category': category,
        'timestamp': timestamp,
        'read': read,
      };

  factory SavingsTip.fromJson(Map<String, dynamic> j) => SavingsTip(
        id: (j['id'] as num?)?.toInt() ?? 0,
        title: j['title']?.toString() ?? '',
        body: j['body']?.toString() ?? '',
        category: j['category']?.toString() ?? 'tip',
        timestamp: (j['timestamp'] as num?)?.toInt() ??
            DateTime.now().millisecondsSinceEpoch,
        read: j['read'] as bool? ?? false,
      );
}

/// Persisted list of tips, newest first. A ChangeNotifier so the Tips page
/// and the unread badge update live.
class TipStore extends ChangeNotifier {
  TipStore._();
  static final TipStore instance = TipStore._();

  static const _prefsKey = 'savings_tips_v1';
  static const _autoKey = 'savings_tips_auto';
  static const int maxTips = 100;

  final List<SavingsTip> _tips = [];
  bool _autoTips = true;
  Future<void>? _loadFuture;
  int _nextId = 1;

  List<SavingsTip> get tips => List.unmodifiable(_tips);
  bool get autoTips => _autoTips;
  int get unreadCount => _tips.where((t) => !t.read).length;
  bool get isEmpty => _tips.isEmpty;

  Future<void> ensureLoaded() => _loadFuture ??= _load();

  Future<void> _load() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      _autoTips = prefs.getBool(_autoKey) ?? true;
      final raw = prefs.getString(_prefsKey) ?? '';
      if (raw.isNotEmpty) {
        final list = jsonDecode(raw);
        if (list is List) {
          for (final item in list) {
            if (item is Map) {
              final tip = SavingsTip.fromJson(Map<String, dynamic>.from(item));
              _tips.add(tip);
              if (tip.id >= _nextId) _nextId = tip.id + 1;
            }
          }
        }
      }
    } catch (_) {
      // Corrupt/absent store -> start fresh.
    }
    notifyListeners();
  }

  Future<void> _persist() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(
        _prefsKey,
        jsonEncode(_tips.map((t) => t.toJson()).toList()),
      );
    } catch (_) {}
  }

  Future<void> setAutoTips(bool value) async {
    await ensureLoaded();
    _autoTips = value;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool(_autoKey, value);
    } catch (_) {}
    notifyListeners();
  }

  /// Adds a tip to the top of the inbox (keeping the store bounded).
  Future<SavingsTip> add({
    required String title,
    required String body,
    required String category,
  }) async {
    await ensureLoaded();
    final tip = SavingsTip(
      id: _nextId++,
      title: title.trim(),
      body: body.trim(),
      category: category,
      timestamp: DateTime.now().millisecondsSinceEpoch,
    );
    _tips.insert(0, tip);
    if (_tips.length > maxTips) _tips.removeRange(maxTips, _tips.length);
    notifyListeners();
    await _persist();
    return tip;
  }

  Future<void> markRead(int id) async {
    final i = _tips.indexWhere((t) => t.id == id);
    if (i < 0 || _tips[i].read) return;
    _tips[i] = _tips[i].copyWith(read: true);
    notifyListeners();
    await _persist();
  }

  Future<void> markAllRead() async {
    var changed = false;
    for (var i = 0; i < _tips.length; i++) {
      if (!_tips[i].read) {
        _tips[i] = _tips[i].copyWith(read: true);
        changed = true;
      }
    }
    if (!changed) return;
    notifyListeners();
    await _persist();
  }

  Future<void> remove(int id) async {
    _tips.removeWhere((t) => t.id == id);
    notifyListeners();
    await _persist();
  }

  Future<void> clear() async {
    _tips.clear();
    notifyListeners();
    await _persist();
  }
}
