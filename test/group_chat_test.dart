// Group chat storage tests.
//
// A group message is one DirectMessage shared by the whole group thread, so
// the 1:1 helpers must ignore it, reads must be scoped to the group, and
// delivery must be tracked per member (one send per member over separate
// peer links) before the message counts as delivered.

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:buckme_savings/data/app_data.dart';
import 'package:buckme_savings/models/message.dart';

DirectMessage _dm({
  required String id,
  String peerId = 'peer-a',
  String groupId = '',
  String text = 'hello',
  int timestamp = 1000,
  bool mine = false,
}) =>
    DirectMessage(
      id: id,
      peerId: peerId,
      myPeerId: 'me',
      authorPeerId: mine ? 'me' : peerId,
      authorName: mine ? 'Me' : 'Friend',
      authorHandle: '',
      text: text,
      timestamp: timestamp,
      groupId: groupId,
      mine: mine,
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late AppData data;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    data = AppData();
    data.debugResetForTest();
    await data.init();
    await data.clearAll();
  });

  group('group threads', () {
    test('group messages stay out of the 1:1 conversation helpers', () async {
      await data.addMessage(_dm(id: 'm1', peerId: 'peer-a', text: 'direct'));
      await data.addMessage(
          _dm(id: 'g1', groupId: 'grp-1', timestamp: 2000, text: 'group'));

      expect(data.conversationWith('peer-a').map((m) => m.id), ['m1']);
      expect(data.latestMessageWith('peer-a')?.id, 'm1');
      expect(data.conversationWith('grp-1'), isEmpty);
      expect(data.groupConversation('grp-1').map((m) => m.id), ['g1']);
      expect(data.latestGroupMessage('grp-1')?.id, 'g1');
    });

    test('unread counts are scoped per thread', () async {
      await data.addMessage(_dm(id: 'm1', peerId: 'peer-a'));
      await data.addMessage(_dm(id: 'm2', peerId: 'peer-a'));
      await data.addMessage(_dm(id: 'g1', groupId: 'grp-1'));
      expect(data.unreadMessagesFrom('peer-a'), 2);
      expect(data.unreadGroupMessages('grp-1'), 1);

      await data.markThreadRead('peer-a');
      expect(data.unreadMessagesFrom('peer-a'), 0);
      // Reading a 1:1 thread never touches the group thread.
      expect(data.unreadGroupMessages('grp-1'), 1);

      await data.markGroupRead('grp-1');
      expect(data.unreadGroupMessages('grp-1'), 0);
    });

    test('own group messages never count as unread', () async {
      await data
          .addMessage(_dm(id: 'g1', groupId: 'grp-1', mine: true));
      expect(data.unreadGroupMessages('grp-1'), 0);
    });

    test('group survives a reload from storage', () async {
      final group = ChatGroup(
        id: 'grp-1',
        name: 'Football crew',
        memberPeerIds: ['me', 'peer-a', 'peer-b'],
        createdAt: 1,
        createdBy: 'me',
      );
      await data.addGroup(group);
      await data.addMessage(_dm(id: 'g1', groupId: 'grp-1'));

      // A fresh instance reads the same SharedPreferences store.
      data.debugResetForTest();
      final reloaded = AppData();
      await reloaded.init();
      expect(reloaded.groupById('grp-1')?.name, 'Football crew');
      expect(reloaded.groupConversation('grp-1').map((m) => m.id), ['g1']);
    });
  });

  group('group delivery', () {
    late ChatGroup group;

    setUp(() async {
      // This phone is the sender; its own id never counts toward delivery.
      await data.setPeerId('me');
      group = ChatGroup(
        id: 'grp-1',
        name: 'Crew',
        memberPeerIds: const ['me', 'peer-a', 'peer-b'],
        createdAt: 1,
        createdBy: 'me',
      );
      await data.addGroup(group);
      await data.addMessage(
          _dm(id: 'g1', groupId: 'grp-1', mine: true));
    });

    test('delivered only once every member has it', () async {
      await data.markGroupSendDelivered('g1', 'peer-a');
      expect(data.groupSendDelivered('g1'), {'peer-a'});
      expect(data.messages.firstWhere((m) => m.id == 'g1').delivered, isFalse);

      await data.markGroupSendDelivered('g1', 'peer-b');
      expect(data.messages.firstWhere((m) => m.id == 'g1').delivered, isTrue);
    });

    test('the ledger persists across reloads', () async {
      await data.markGroupSendDelivered('g1', 'peer-a');
      data.debugResetForTest();
      final reloaded = AppData();
      await reloaded.init();
      expect(reloaded.groupSendDelivered('g1'), {'peer-a'});
    });

    test('unknown messages and strangers are ignored', () async {
      await data.markGroupSendDelivered('nope', 'peer-a');
      await data.markGroupSendDelivered('g1', 'stranger');
      // Only one real member has it so far, so the message stays pending.
      expect(data.messages.firstWhere((m) => m.id == 'g1').delivered, isFalse);
      await data.markGroupSendDelivered('g1', 'peer-a');
      expect(data.messages.firstWhere((m) => m.id == 'g1').delivered, isFalse);
    });
  });

  test('GroupSendLedger round-trips through JSON', () {
    final ledger = {
      'g1': {'peer-a', 'peer-b'},
      'g2': {'peer-c'},
    };
    final decoded = GroupSendLedger.decode(GroupSendLedger.encode(ledger));
    expect(decoded['g1'], {'peer-a', 'peer-b'});
    expect(decoded['g2'], {'peer-c'});
    expect(GroupSendLedger.decode('not json'), isEmpty);
    expect(GroupSendLedger.decode(''), isEmpty);
  });

  group('group admins and descriptions', () {
    test('the creator is an admin even without an admins list', () {
      const legacy = ChatGroup(
        id: 'grp-1',
        name: 'Crew',
        memberPeerIds: ['creator', 'peer-a'],
        createdAt: 1,
        createdBy: 'creator',
      );
      expect(legacy.isAdmin('creator'), isTrue);
      expect(legacy.isAdmin('peer-a'), isFalse);
    });

    test('an explicit admin list wins', () {
      const group = ChatGroup(
        id: 'grp-1',
        name: 'Crew',
        memberPeerIds: ['creator', 'peer-a'],
        createdAt: 1,
        createdBy: 'creator',
        adminPeerIds: ['peer-a'],
      );
      expect(group.isAdmin('peer-a'), isTrue);
      // The creator is no longer special once an explicit list exists.
      expect(group.isAdmin('creator'), isFalse);
    });

    test('description and admins survive the wire', () {
      const group = ChatGroup(
        id: 'grp-1',
        name: 'Crew',
        memberPeerIds: ['creator', 'peer-a'],
        createdAt: 1,
        createdBy: 'creator',
        description: 'Weekend football',
        adminPeerIds: ['creator'],
      );
      final got =
          ChatGroup.fromJson(Map<String, dynamic>.from(group.toJson()));
      expect(got.description, 'Weekend football');
      expect(got.adminPeerIds, ['creator']);
      expect(got.isAdmin('creator'), isTrue);
    });

    test('a long description is capped on receive', () {
      final got = ChatGroup.fromJson({
        'id': 'grp-1',
        'name': 'Crew',
        'members': ['creator', 'peer-a'],
        'created_at': 1,
        'created_by': 'creator',
        'description': 'x' * 500,
      });
      expect(got.description.length, ChatGroup.maxDescriptionLength);
    });
  });

  group('conversation deletion', () {
    test('deletes a 1:1 conversation but not group messages', () async {
      await data.setPeerId('me');
      await data.addMessage(_dm(id: 'm1', peerId: 'peer-a'));
      await data.addMessage(_dm(id: 'm2', peerId: 'peer-a'));
      await data.addMessage(_dm(id: 'g1', groupId: 'grp-1'));
      await data.deleteConversation('peer-a');
      expect(data.messages.map((m) => m.id), ['g1']);
      // Deleting an empty conversation is a no-op.
      await data.deleteConversation('nobody');
      expect(data.messages.length, 1);
    });

    test('deletes a group conversation without touching 1:1 threads',
        () async {
      await data.setPeerId('me');
      await data.addMessage(_dm(id: 'g1', groupId: 'grp-1'));
      await data.addMessage(_dm(id: 'g2', groupId: 'grp-1'));
      await data.addMessage(_dm(id: 'm1', peerId: 'peer-a'));
      await data.deleteGroupConversation('grp-1');
      expect(data.messages.map((m) => m.id), ['m1']);
    });

    test('deleting also clears the group delivery ledger', () async {
      await data.setPeerId('me');
      final group = ChatGroup(
        id: 'grp-1',
        name: 'Crew',
        memberPeerIds: const ['me', 'peer-a'],
        createdAt: 1,
        createdBy: 'me',
      );
      await data.addGroup(group);
      await data.addMessage(
          _dm(id: 'g1', groupId: 'grp-1', mine: true));
      await data.markGroupSendDelivered('g1', 'peer-a');
      expect(data.groupSendDelivered('g1'), {'peer-a'});
      await data.deleteGroupConversation('grp-1');
      expect(data.groupSendDelivered('g1'), isEmpty);
    });
  });
}
