// Communities, help requests and safety check-ins.
//
// These models travel over the peer network, so the wire round trip is the
// contract: a post that leaves this phone must come back as the same post on
// the other side, expired content must drop off, and a safety timer must
// expire into the alert state (the contacts see the alert as a notification,
// which is service-level and covered by the service tests).

import 'package:flutter_test/flutter_test.dart';

import 'package:buckme_savings/models/community.dart';
import 'package:buckme_savings/models/help_request.dart';
import 'package:buckme_savings/models/safety_check_in.dart';

void main() {
  group('community posts', () {
    test('survive the wire round trip', () {
      const post = CommunityPost(
        id: 'cp-1',
        communityId: 'local',
        authorPeerId: 'peer-a',
        authorName: 'Maria',
        authorHandle: 'maria',
        text: 'Beach clean-up on Saturday!',
        createdAt: 1000,
        announcement: true,
      );
      final got = CommunityPost.fromJson(Map<String, dynamic>.from(post.toJson()));
      expect(got.id, 'cp-1');
      expect(got.communityId, 'local');
      expect(got.authorPeerId, 'peer-a');
      expect(got.text, 'Beach clean-up on Saturday!');
      expect(got.announcement, isTrue);
    });

    test('old posts expire', () {
      final old = CommunityPost(
        id: 'cp-1',
        communityId: 'local',
        authorPeerId: 'peer-a',
        authorName: 'Maria',
        authorHandle: '',
        text: 'old',
        createdAt: DateTime.now()
            .subtract(const Duration(days: 8))
            .millisecondsSinceEpoch,
      );
      expect(old.isExpired, isTrue);
      final fresh = CommunityPost(
        id: 'cp-2',
        communityId: 'local',
        authorPeerId: 'peer-a',
        authorName: 'Maria',
        authorHandle: '',
        text: 'fresh',
        createdAt: DateTime.now().millisecondsSinceEpoch,
      );
      expect(fresh.isExpired, isFalse);
    });

    test('long text is capped on receive', () {
      final post = CommunityPost.fromJson({
        'id': 'cp-1',
        'community': 'local',
        'author_peer_id': 'peer-a',
        'author': 'Maria',
        'text': 'x' * 1000,
        'created_at': 1000,
      });
      expect(post.text.length, CommunityPost.maxLength);
    });

    test('decode rejects malformed JSON', () {
      expect(CommunityPost.decode('not json'), isEmpty);
      expect(CommunityPost.decode(''), isEmpty);
    });
  });

  group('community events', () {
    test('survive the wire round trip', () {
      final start =
          DateTime.now().add(const Duration(days: 2)).millisecondsSinceEpoch;
      final event = CommunityEvent(
        id: 'ce-1',
        communityId: 'local',
        title: 'Football in the park',
        place: 'Central Park',
        startAt: start,
        createdBy: 'peer-a',
        createdByName: 'Maria',
        createdAt: 1000,
        note: 'Bring water',
      );
      final got =
          CommunityEvent.fromJson(Map<String, dynamic>.from(event.toJson()));
      expect(got.id, 'ce-1');
      expect(got.title, 'Football in the park');
      expect(got.place, 'Central Park');
      expect(got.startAt, start);
      expect(got.note, 'Bring water');
    });

    test('past events expire two days later', () {
      final yesterday = CommunityEvent(
        id: 'ce-1',
        communityId: 'local',
        title: 'Old',
        startAt: DateTime.now()
            .subtract(const Duration(days: 1))
            .millisecondsSinceEpoch,
        createdBy: 'peer-a',
        createdByName: 'Maria',
        createdAt: 0,
      );
      expect(yesterday.isPast, isTrue);
      expect(yesterday.isExpired, isFalse);
      final longGone = CommunityEvent(
        id: 'ce-2',
        communityId: 'local',
        title: 'Gone',
        startAt: DateTime.now()
            .subtract(const Duration(days: 3))
            .millisecondsSinceEpoch,
        createdBy: 'peer-a',
        createdByName: 'Maria',
        createdAt: 0,
      );
      expect(longGone.isExpired, isTrue);
    });
  });

  group('help requests', () {
    test('survive the wire round trip with status and helper', () {
      final request = HelpRequest(
        id: 'h-1',
        kind: HelpKind.ride,
        title: 'Ride to the airport',
        detail: 'Friday 6am, two bags',
        createdBy: 'peer-a',
        createdByName: 'Maria',
        createdAt: 1000,
        updatedAt: 2000,
        status: HelpStatus.offered,
        offeredBy: 'peer-b',
        offeredByName: 'Kwame',
      );
      final got =
          HelpRequest.fromJson(Map<String, dynamic>.from(request.toJson()));
      expect(got.kind, HelpKind.ride);
      expect(got.title, 'Ride to the airport');
      expect(got.status, HelpStatus.offered);
      expect(got.offeredBy, 'peer-b');
      expect(got.offeredByName, 'Kwame');
    });

    test('open requests expire after two days', () {
      final old = HelpRequest(
        id: 'h-1',
        kind: HelpKind.borrow,
        title: 'A ladder',
        createdBy: 'peer-a',
        createdByName: 'Maria',
        createdAt: DateTime.now()
            .subtract(const Duration(days: 3))
            .millisecondsSinceEpoch,
        updatedAt: 0,
      );
      expect(old.isLive, isFalse);
      final done = HelpRequest(
        id: 'h-2',
        kind: HelpKind.borrow,
        title: 'A ladder',
        createdBy: 'peer-a',
        createdByName: 'Maria',
        createdAt: 0,
        updatedAt: 0,
        status: HelpStatus.done,
        doneAt: DateTime.now().millisecondsSinceEpoch,
      );
      expect(done.isLive, isTrue);
    });

    test('an unknown kind falls back to assist, not a crash', () {
      final got = HelpRequest.fromJson({
        'id': 'h-1',
        'kind': 'taxi',
        'title': 'Something',
        'created_by': 'peer-a',
        'created_at': 1000,
        'updated_at': 1000,
      });
      expect(got.kind, HelpKind.assist);
    });
  });

  group('safety check-ins', () {
    test('survive the wire round trip', () {
      const checkIn = SafetyCheckIn(
        id: 's-1',
        createdAt: 1000,
        dueAt: 460000,
        contacts: ['peer-a', 'peer-b'],
        note: 'Walking home',
        status: SafetyStatus.armed,
      );
      final got = SafetyCheckIn.fromJson(
          Map<String, dynamic>.from(checkIn.toJson()));
      expect(got.id, 's-1');
      expect(got.contacts, ['peer-a', 'peer-b']);
      expect(got.note, 'Walking home');
      expect(got.isArmed, isTrue);
    });

    test('time left labels go from seconds to hours to overdue', () {
      SafetyCheckIn make(int msLeft) => SafetyCheckIn(
            id: 's',
            createdAt: 0,
            dueAt: DateTime.now().millisecondsSinceEpoch + msLeft,
            contacts: const ['peer-a'],
            status: SafetyStatus.armed,
          );
      expect(make(30 * 1000).leftLabel, contains('s left'));
      expect(make(30 * 60000).leftLabel, contains('m left'));
      expect(make(2 * 3600000).leftLabel, contains('h left'));
      expect(make(-45000).leftLabel, contains('overdue'));
      expect(make(-1000).isPastDue, isTrue);
    });

    test('copyWith moves armed to safe or expired', () {
      const armed = SafetyCheckIn(
        id: 's-1',
        createdAt: 0,
        dueAt: 1000,
        contacts: ['peer-a'],
        status: SafetyStatus.armed,
      );
      final safe = armed.copyWith(
          status: SafetyStatus.safe, confirmedAt: 5000);
      expect(safe.isSafe, isTrue);
      expect(safe.confirmedAt, 5000);
      final expired = armed.copyWith(
          status: SafetyStatus.expired, expiredAt: 5000);
      expect(expired.isExpired, isTrue);
    });

    test('contacts list is capped at eight', () {
      final got = SafetyCheckIn.fromJson({
        'id': 's',
        'created_at': 0,
        'due_at': 1,
        'contacts': [for (var i = 0; i < 20; i++) 'peer-$i'],
        'status': 'armed',
      });
      expect(got.contacts.length, SafetyCheckIn.maxContacts);
    });
  });
}
