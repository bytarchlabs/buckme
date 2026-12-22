// The local database layer.
//
// Under `flutter test` there is no sqflite factory (the VM is neither web
// nor a device), so these tests drive the shared_preferences-backed
// implementation directly. That still exercises the interface contract
// both implementations keep: messages dedupe by id, the newest 500
// survive, and the replace-style stores round-trip. The Android schema
// itself (tables, indexes, the migration hook) is verified by CI building
// the APK and by device testing.

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:buckme_savings/models/community.dart';
import 'package:buckme_savings/models/help_request.dart';
import 'package:buckme_savings/models/message.dart';
import 'package:buckme_savings/models/safety_check_in.dart';
import 'package:buckme_savings/services/database_interface.dart';
import 'package:buckme_savings/services/database_web.dart';

DirectMessage _dm(String id, {String peerId = 'peer-a', int ts = 1000}) =>
    DirectMessage(
      id: id,
      peerId: peerId,
      myPeerId: 'me',
      authorPeerId: 'peer-a',
      authorName: 'Friend',
      authorHandle: '',
      text: 'hello $id',
      timestamp: ts,
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late BuckDatabase db;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    db = WebDatabase();
    await db.open();
  });

  group('messages', () {
    test('inserted messages come back newest first', () async {
      await db.insertMessage(_dm('m1', ts: 1000));
      await db.insertMessage(_dm('m2', ts: 2000));
      final all = await db.allMessages();
      expect(all.map((m) => m.id).toList(), ['m2', 'm1']);
    });

    test('reinserting an id replaces the row, not a duplicate', () async {
      await db.insertMessage(_dm('m1'));
      await db.insertMessage(_dm('m1'));
      expect((await db.allMessages()).length, 1);
    });

    test('updateMessage rewrites read and delivered flags', () async {
      await db.insertMessage(_dm('m1'));
      final stored = (await db.allMessages()).first;
      await db.updateMessage(stored.copyWith(read: true, delivered: true));
      final updated = (await db.allMessages()).first;
      expect(updated.read, isTrue);
      expect(updated.delivered, isTrue);
    });

    test('deleteMessages removes exactly the given ids', () async {
      await db.insertMessage(_dm('m1'));
      await db.insertMessage(_dm('m2'));
      await db.insertMessage(_dm('m3'));
      await db.deleteMessages(['m1', 'm3']);
      expect((await db.allMessages()).map((m) => m.id), ['m2']);
      // Deleting nothing is a no-op, not a crash.
      await db.deleteMessages(const []);
    });

    test('recentMessages caps the list', () async {
      for (var i = 0; i < 600; i++) {
        await db.insertMessage(_dm('m$i', ts: i));
      }
      expect((await db.recentMessages(limit: 500)).length, 500);
      expect((await db.allMessages()).length, 600);
    });

    test('full rows round-trip, attachments and groups included', () async {
      const original = DirectMessage(
        id: 'g1',
        peerId: 'grp-1',
        myPeerId: 'me',
        authorPeerId: 'peer-a',
        authorName: 'Friend',
        authorHandle: 'friend',
        text: '',
        timestamp: 1000,
        groupId: 'grp-1',
        replyToId: 'm0',
        attachmentKind: 'voice',
        attachmentPath: '/tmp/note.m4a',
        attachmentName: 'Voice note.m4a',
        attachmentBytes: 24000,
        attachmentDurationMs: 4300,
      );
      await db.insertMessage(original);
      final got = (await db.allMessages()).first;
      expect(got.groupId, 'grp-1');
      expect(got.replyToId, 'm0');
      expect(got.attachmentKind, 'voice');
      expect(got.attachmentDurationMs, 4300);
    });
  });

  group('replace-style stores', () {
    test('community posts replace the whole table', () async {
      const a = CommunityPost(
        id: 'cp-1',
        communityId: 'local',
        authorPeerId: 'peer-a',
        authorName: 'Maria',
        authorHandle: '',
        text: 'first',
        createdAt: 1000,
      );
      await db.replaceCommunityPosts([a]);
      expect((await db.allCommunityPosts()).map((p) => p.id), ['cp-1']);
      const b = CommunityPost(
        id: 'cp-2',
        communityId: 'local',
        authorPeerId: 'peer-b',
        authorName: 'Kwame',
        authorHandle: '',
        text: 'second',
        createdAt: 2000,
      );
      await db.replaceCommunityPosts([b]);
      final posts = await db.allCommunityPosts();
      expect(posts.map((p) => p.id), ['cp-2']);
      expect(posts.first.text, 'second');
    });

    test('community events round-trip', () async {
      final event = CommunityEvent(
        id: 'ce-1',
        communityId: 'local',
        title: 'Clean-up',
        place: 'Park',
        startAt: 5000,
        createdBy: 'peer-a',
        createdByName: 'Maria',
        createdAt: 1000,
      );
      await db.replaceCommunityEvents([event]);
      final got = (await db.allCommunityEvents()).single;
      expect(got.title, 'Clean-up');
      expect(got.startAt, 5000);
    });

    test('help requests keep status and helper', () async {
      const request = HelpRequest(
        id: 'h-1',
        kind: HelpKind.ride,
        title: 'Ride to the airport',
        createdBy: 'peer-a',
        createdByName: 'Maria',
        createdAt: 1000,
        updatedAt: 2000,
        status: HelpStatus.offered,
        offeredBy: 'peer-b',
        offeredByName: 'Kwame',
      );
      await db.replaceHelpRequests([request]);
      final got = (await db.allHelpRequests()).single;
      expect(got.status, HelpStatus.offered);
      expect(got.offeredByName, 'Kwame');
    });

    test('safety check-ins keep contacts and status', () async {
      const checkIn = SafetyCheckIn(
        id: 's-1',
        createdAt: 1000,
        dueAt: 460000,
        contacts: ['peer-a', 'peer-b'],
        note: 'Walking home',
        status: SafetyStatus.armed,
      );
      await db.replaceSafetyCheckIns([checkIn]);
      final got = (await db.allSafetyCheckIns()).single;
      expect(got.contacts, ['peer-a', 'peer-b']);
      expect(got.isArmed, isTrue);
      // Confirming survives a reload.
      await db.replaceSafetyCheckIns(
          [got.copyWith(status: SafetyStatus.safe, confirmedAt: 9000)]);
      final confirmed = (await db.allSafetyCheckIns()).single;
      expect(confirmed.isSafe, isTrue);
      expect(confirmed.confirmedAt, 9000);
    });
  });
}
