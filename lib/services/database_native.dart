// Native (Android/iOS) implementation of [BuckDatabase] on sqflite.

import 'dart:convert';

import 'package:sqflite/sqflite.dart';

import 'package:buckme_savings/models/community.dart';
import 'package:buckme_savings/models/help_request.dart';
import 'package:buckme_savings/models/message.dart';
import 'package:buckme_savings/models/safety_check_in.dart';

import 'package:buckme_savings/services/database_interface.dart';

/// Picked by the conditional export in database.dart on native platforms.
BuckDatabase createDatabase() => NativeDatabase();

class NativeDatabase implements BuckDatabase {
  Database? _db;

  static const messages = 'messages';
  static const posts = 'community_posts';
  static const events = 'community_events';
  static const help = 'help_requests';
  static const safety = 'safety_check_ins';

  @override
  Future<void> open() async {
    if (_db != null) return;
    final dir = await getDatabasesPath();
    _db = await openDatabase(
      '$dir/buckme.db',
      version: kDbVersion,
      onCreate: (db, version) => _createAll(db),
      onUpgrade: (db, oldVersion, newVersion) => onUpgrade(db, oldVersion),
    );
  }

  @override
  Future<void> close() async {
    await _db?.close();
    _db = null;
  }

  Future<void> _createAll(Database db) async {
    await db.execute('''
      CREATE TABLE $messages (
        id TEXT PRIMARY KEY,
        peer_id TEXT NOT NULL,
        group_id TEXT NOT NULL DEFAULT '',
        author_peer_id TEXT NOT NULL,
        timestamp INTEGER NOT NULL,
        mine INTEGER NOT NULL DEFAULT 0,
        json TEXT NOT NULL
      )
    ''');
    await db.execute(
        'CREATE INDEX idx_messages_peer ON $messages (peer_id, timestamp)');
    await db.execute(
        'CREATE INDEX idx_messages_group ON $messages (group_id, timestamp)');
    await db.execute('''
      CREATE TABLE $posts (
        id TEXT PRIMARY KEY,
        community_id TEXT NOT NULL,
        created_at INTEGER NOT NULL,
        json TEXT NOT NULL
      )
    ''');
    await db.execute('''
      CREATE TABLE $events (
        id TEXT PRIMARY KEY,
        community_id TEXT NOT NULL,
        start_at INTEGER NOT NULL,
        json TEXT NOT NULL
      )
    ''');
    await db.execute('''
      CREATE TABLE $help (
        id TEXT PRIMARY KEY,
        status TEXT NOT NULL,
        updated_at INTEGER NOT NULL,
        json TEXT NOT NULL
      )
    ''');
    await db.execute('''
      CREATE TABLE $safety (
        id TEXT PRIMARY KEY,
        status TEXT NOT NULL,
        created_at INTEGER NOT NULL,
        json TEXT NOT NULL
      )
    ''');
  }

  /// Migrations between schema versions. Never drop data in an upgrade:
  /// each step alters the tables in place. v1 is the first version, so
  /// there is nothing to migrate yet; future steps go here, e.g.
  /// `if (oldVersion < 2) { await db.execute('ALTER TABLE ...'); }`.
  Future<void> onUpgrade(Database db, int oldVersion) async {}

  @override
  Future<List<DirectMessage>> allMessages() async {
    final rows = await _db!.query(messages, orderBy: 'timestamp DESC');
    return [for (final row in rows) _messageFrom(row)];
  }

  @override
  Future<List<DirectMessage>> recentMessages({int limit = 500}) async {
    final rows =
        await _db!.query(messages, orderBy: 'timestamp DESC', limit: limit);
    return [for (final row in rows) _messageFrom(row)];
  }

  DirectMessage _messageFrom(Map<String, Object?> row) {
    final json = row['json'] as String? ?? '';
    if (json.isNotEmpty) {
      final decoded = DirectMessage.decode(json);
      if (decoded.isNotEmpty) return decoded.first;
    }
    return DirectMessage(
      id: (row['id'] as String?) ?? '',
      peerId: (row['peer_id'] as String?) ?? '',
      myPeerId: '',
      authorPeerId: (row['author_peer_id'] as String?) ?? '',
      authorName: '',
      authorHandle: '',
      text: '',
      timestamp: (row['timestamp'] as int?) ?? 0,
      mine: (row['mine'] as int?) == 1,
    );
  }

  @override
  Future<void> insertMessage(DirectMessage message) async {
    await _db!.insert(
      messages,
      MessageRow(message).toRow(),
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  @override
  Future<void> updateMessage(DirectMessage message) => insertMessage(message);

  @override
  Future<void> deleteMessages(Iterable<String> ids) async {
    final wanted = ids.toList();
    if (wanted.isEmpty) return;
    await _db!.delete(
      messages,
      where: 'id IN (${List.filled(wanted.length, '?').join(',')})',
      whereArgs: wanted,
    );
  }

  @override
  Future<List<CommunityPost>> allCommunityPosts() async {
    final rows = await _db!.query(posts, orderBy: 'created_at DESC');
    return [for (final row in rows) _postFrom(row)];
  }

  CommunityPost _postFrom(Map<String, Object?> row) {
    final json = row['json'] as String? ?? '';
    if (json.isNotEmpty) {
      final decoded = CommunityPost.decode(json);
      if (decoded.isNotEmpty) return decoded.first;
    }
    return CommunityPost(
      id: (row['id'] as String?) ?? '',
      communityId: (row['community_id'] as String?) ?? '',
      authorPeerId: '',
      authorName: '',
      authorHandle: '',
      text: '',
      createdAt: (row['created_at'] as int?) ?? 0,
    );
  }

  @override
  Future<void> replaceCommunityPosts(List<CommunityPost> newPosts) async {
    await _db!.transaction((txn) async {
      await txn.delete(posts);
      for (final p in newPosts) {
        await txn.insert(posts, {
          'id': p.id,
          'community_id': p.communityId,
          'created_at': p.createdAt,
          'json': jsonEncode(p.toJson()),
        });
      }
    });
  }

  @override
  Future<List<CommunityEvent>> allCommunityEvents() async {
    final rows = await _db!.query(events, orderBy: 'start_at ASC');
    return [for (final row in rows) _eventFrom(row)];
  }

  CommunityEvent _eventFrom(Map<String, Object?> row) {
    final json = row['json'] as String? ?? '';
    if (json.isNotEmpty) {
      final decoded = CommunityEvent.decode(json);
      if (decoded.isNotEmpty) return decoded.first;
    }
    return CommunityEvent(
      id: (row['id'] as String?) ?? '',
      communityId: (row['community_id'] as String?) ?? '',
      title: '',
      startAt: (row['start_at'] as int?) ?? 0,
      createdBy: '',
      createdByName: '',
      createdAt: 0,
    );
  }

  @override
  Future<void> replaceCommunityEvents(List<CommunityEvent> newEvents) async {
    await _db!.transaction((txn) async {
      await txn.delete(events);
      for (final e in newEvents) {
        await txn.insert(events, {
          'id': e.id,
          'community_id': e.communityId,
          'start_at': e.startAt,
          'json': jsonEncode(e.toJson()),
        });
      }
    });
  }

  @override
  Future<List<HelpRequest>> allHelpRequests() async {
    final rows = await _db!.query(help, orderBy: 'updated_at DESC');
    return [for (final row in rows) _helpFrom(row)];
  }

  HelpRequest _helpFrom(Map<String, Object?> row) {
    final json = row['json'] as String? ?? '';
    if (json.isNotEmpty) {
      final decoded = HelpRequest.decode(json);
      if (decoded.isNotEmpty) return decoded.first;
    }
    return HelpRequest(
      id: (row['id'] as String?) ?? '',
      kind: HelpKind.assist,
      title: '',
      createdBy: '',
      createdByName: '',
      createdAt: 0,
      updatedAt: (row['updated_at'] as int?) ?? 0,
    );
  }

  @override
  Future<void> replaceHelpRequests(List<HelpRequest> requests) async {
    await _db!.transaction((txn) async {
      await txn.delete(help);
      for (final r in requests) {
        await txn.insert(help, {
          'id': r.id,
          'status': r.status.name,
          'updated_at': r.updatedAt,
          'json': jsonEncode(r.toJson()),
        });
      }
    });
  }

  @override
  Future<List<SafetyCheckIn>> allSafetyCheckIns() async {
    final rows = await _db!.query(safety, orderBy: 'created_at DESC');
    return [for (final row in rows) _safetyFrom(row)];
  }

  SafetyCheckIn _safetyFrom(Map<String, Object?> row) {
    final json = row['json'] as String? ?? '';
    if (json.isNotEmpty) {
      final decoded = SafetyCheckIn.decode(json);
      if (decoded.isNotEmpty) return decoded.first;
    }
    return SafetyCheckIn(
      id: (row['id'] as String?) ?? '',
      createdAt: (row['created_at'] as int?) ?? 0,
      dueAt: 0,
      contacts: const [],
      status: SafetyStatus.armed,
    );
  }

  @override
  Future<void> replaceSafetyCheckIns(List<SafetyCheckIn> checkIns) async {
    await _db!.transaction((txn) async {
      await txn.delete(safety);
      for (final c in checkIns) {
        await txn.insert(safety, {
          'id': c.id,
          'status': c.status.name,
          'created_at': c.createdAt,
          'json': jsonEncode(c.toJson()),
        });
      }
    });
  }
}
