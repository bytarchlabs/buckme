// Web fallback for [BuckDatabase]: sqflite has no web support, so the same
// interface is backed by shared_preferences. The queries collapse to full
// reads, which is what the web build already did before the migration.

import 'package:shared_preferences/shared_preferences.dart';

import 'package:buckme_savings/models/community.dart';
import 'package:buckme_savings/models/help_request.dart';
import 'package:buckme_savings/models/message.dart';
import 'package:buckme_savings/models/safety_check_in.dart';

import 'package:buckme_savings/services/database_interface.dart';

/// Picked by the conditional export in database.dart on the web.
BuckDatabase createDatabase() => WebDatabase();

class WebDatabase implements BuckDatabase {
  static const _messagesKey = 'db_messages';
  static const _postsKey = 'db_community_posts';
  static const _eventsKey = 'db_community_events';
  static const _helpKey = 'db_help_requests';
  static const _safetyKey = 'db_safety_check_ins';

  SharedPreferences? _prefs;

  @override
  Future<void> open() async {
    _prefs ??= await SharedPreferences.getInstance();
  }

  @override
  Future<void> close() async {}

  @override
  Future<List<DirectMessage>> allMessages() async =>
      DirectMessage.decode(_read(_messagesKey));

  @override
  Future<List<DirectMessage>> recentMessages({int limit = 500}) async {
    final all = await allMessages();
    return all.length > limit ? all.sublist(0, limit) : all;
  }

  @override
  Future<void> insertMessage(DirectMessage message) async {
    final all = await allMessages();
    final out = List<DirectMessage>.from(all)
      ..removeWhere((m) => m.id == message.id)
      ..insert(0, message)
      ..sort((a, b) => b.timestamp.compareTo(a.timestamp));
    await _write(_messagesKey, DirectMessage.encode(out));
  }

  @override
  Future<void> updateMessage(DirectMessage message) => insertMessage(message);

  @override
  Future<void> deleteMessages(Iterable<String> ids) async {
    final wanted = ids.toSet();
    if (wanted.isEmpty) return;
    final all = await allMessages();
    await _write(_messagesKey,
        DirectMessage.encode(all.where((m) => !wanted.contains(m.id)).toList()));
  }

  @override
  Future<List<CommunityPost>> allCommunityPosts() async =>
      CommunityPost.decode(_read(_postsKey));

  @override
  Future<void> replaceCommunityPosts(List<CommunityPost> posts) =>
      _write(_postsKey, CommunityPost.encode(posts));

  @override
  Future<List<CommunityEvent>> allCommunityEvents() async =>
      CommunityEvent.decode(_read(_eventsKey));

  @override
  Future<void> replaceCommunityEvents(List<CommunityEvent> events) =>
      _write(_eventsKey, CommunityEvent.encode(events));

  @override
  Future<List<HelpRequest>> allHelpRequests() async =>
      HelpRequest.decode(_read(_helpKey));

  @override
  Future<void> replaceHelpRequests(List<HelpRequest> requests) =>
      _write(_helpKey, HelpRequest.encode(requests));

  @override
  Future<List<SafetyCheckIn>> allSafetyCheckIns() async =>
      SafetyCheckIn.decode(_read(_safetyKey));

  @override
  Future<void> replaceSafetyCheckIns(List<SafetyCheckIn> checkIns) =>
      _write(_safetyKey, SafetyCheckIn.encode(checkIns));

  String _read(String key) => _prefs?.getString(key) ?? '';

  Future<void> _write(String key, String value) async {
    final p = _prefs;
    if (p == null) return;
    await p.setString(key, value);
  }
}
