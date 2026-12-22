// The [BuckDatabase] interface: the contract both implementations keep.

import 'dart:convert';

import 'package:buckme_savings/models/community.dart';
import 'package:buckme_savings/models/help_request.dart';
import 'package:buckme_savings/models/message.dart';
import 'package:buckme_savings/models/safety_check_in.dart';

/// Schema version. Bump this and add a migration in the native
/// implementation's `onUpgrade` when the tables change.
const int kDbVersion = 1;

/// One row of the messages table: a [DirectMessage] keyed by its id.
class MessageRow {
  MessageRow(this.message);

  final DirectMessage message;

  Map<String, Object?> toRow() => {
        'id': message.id,
        'peer_id': message.peerId,
        'group_id': message.groupId,
        'author_peer_id': message.authorPeerId,
        'timestamp': message.timestamp,
        'mine': message.mine ? 1 : 0,
        'json': jsonEncode(message.toJson()),
      };
}

/// The local database. See database_native.dart (sqflite) and
/// database_web.dart (shared_preferences fallback).
abstract class BuckDatabase {
  /// Set by the platform implementation's library (database.dart wires it
  /// to createDatabase from the picked file).
  static BuckDatabase Function()? factory;

  static BuckDatabase? _instance;

  static BuckDatabase get instance {
    if (_instance == null) {
      final make = factory;
      if (make == null) {
        throw StateError('BuckDatabase.factory is not set');
      }
      _instance = make();
    }
    return _instance!;
  }

  /// Opens the database, creating or migrating the schema as needed.
  Future<void> open();

  Future<void> close();

  // ---- messages ----

  Future<List<DirectMessage>> allMessages();

  Future<void> insertMessage(DirectMessage message);

  Future<void> updateMessage(DirectMessage message);

  Future<void> deleteMessages(Iterable<String> ids);

  /// The newest message first, capped at [limit].
  Future<List<DirectMessage>> recentMessages({int limit = 500});

  // ---- community posts ----

  Future<List<CommunityPost>> allCommunityPosts();

  Future<void> replaceCommunityPosts(List<CommunityPost> posts);

  // ---- community events ----

  Future<List<CommunityEvent>> allCommunityEvents();

  Future<void> replaceCommunityEvents(List<CommunityEvent> events);

  // ---- help requests ----

  Future<List<HelpRequest>> allHelpRequests();

  Future<void> replaceHelpRequests(List<HelpRequest> requests);

  // ---- safety check-ins ----

  Future<List<SafetyCheckIn>> allSafetyCheckIns();

  Future<void> replaceSafetyCheckIns(List<SafetyCheckIn> checkIns);
}
