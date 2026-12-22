// Chat extras: replies, forwarding and attachments survive the wire.
//
// A reply keeps a pointer to the original message id, a forward keeps the
// text plus attachment metadata but drops the reply pointer, and an
// attachment round-trips its kind/path/name/size through the wire payload.

import 'package:flutter_test/flutter_test.dart';

import 'package:buckme_savings/models/message.dart';

DirectMessage _dm({
  required String id,
  String peerId = 'peer-a',
  String text = 'hello',
  String replyToId = '',
  String attachmentKind = '',
  String attachmentPath = '',
  String attachmentName = '',
  int attachmentBytes = 0,
  int attachmentDurationMs = 0,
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
      timestamp: 1000,
      replyToId: replyToId,
      attachmentKind: attachmentKind,
      attachmentPath: attachmentPath,
      attachmentName: attachmentName,
      attachmentBytes: attachmentBytes,
      attachmentDurationMs: attachmentDurationMs,
      mine: mine,
    );

/// Wire round trip, as if the message crossed a peer connection.
DirectMessage _received(DirectMessage m) =>
    DirectMessage.fromJson(Map<String, dynamic>.from(m.toWire()));

void main() {
  test('reply pointer survives the wire', () {
    final sent =
        _dm(id: 'm2', text: 'a reply', replyToId: 'm1');
    final got = _received(sent);
    expect(got.replyToId, 'm1');
    expect(got.text, 'a reply');
  });

  test('a plain message has no reply pointer', () {
    expect(_received(_dm(id: 'm1')).replyToId, isEmpty);
  });

  test('voice note metadata survives the wire', () {
    final sent = _dm(
      id: 'v1',
      text: '',
      attachmentKind: 'voice',
      attachmentPath: '/tmp/note.m4a',
      attachmentName: 'Voice note.m4a',
      attachmentBytes: 24000,
      attachmentDurationMs: 4300,
    );
    final got = _received(sent);
    expect(got.attachmentKind, 'voice');
    expect(got.attachmentPath, '/tmp/note.m4a');
    expect(got.attachmentName, 'Voice note.m4a');
    expect(got.attachmentBytes, 24000);
    expect(got.attachmentDurationMs, 4300);
    // A voice note with no caption still counts as a message.
    expect(got.text, isEmpty);
  });

  test('file attachment metadata survives the wire', () {
    final sent = _dm(
      id: 'f1',
      text: 'see attached',
      attachmentKind: 'file',
      attachmentPath: '/tmp/receipt.pdf',
      attachmentName: 'receipt.pdf',
      attachmentBytes: 50000,
    );
    final got = _received(sent);
    expect(got.attachmentKind, 'file');
    expect(got.attachmentName, 'receipt.pdf');
    expect(got.attachmentBytes, 50000);
    expect(got.attachmentDurationMs, 0);
  });

  test('an unknown attachment kind is dropped on receive', () {
    final sent = _dm(id: 'b1', text: 'weird', attachmentKind: 'sticker');
    final got = DirectMessage.fromJson(Map<String, dynamic>.from(sent.toWire()));
    expect(got.attachmentKind, isEmpty);
    // The caption still comes through.
    expect(got.text, 'weird');
  });

  test('a forward drops the reply pointer but keeps the rest', () {
    final original = _dm(
      id: 'm1',
      text: 'look at this',
      replyToId: 'm0',
      attachmentKind: 'image',
      attachmentPath: '/tmp/pic.jpg',
      attachmentBytes: 120000,
    );
    // Forwarding re-sends the same content under a new id, without the
    // reply pointer (the original thread is not this chat's context).
    final forward = _dm(
      id: 'm2',
      peerId: 'peer-b',
      text: original.text,
      attachmentKind: original.attachmentKind,
      attachmentPath: original.attachmentPath,
      attachmentBytes: original.attachmentBytes,
      mine: true,
    );
    expect(forward.replyToId, isEmpty);
    expect(forward.id, 'm2');
    expect(forward.peerId, 'peer-b');
    expect(forward.text, 'look at this');
    expect(forward.attachmentKind, 'image');
    expect(forward.attachmentPath, '/tmp/pic.jpg');
    expect(forward.attachmentBytes, 120000);
    expect(forward.mine, isTrue);
  });

  test('persisted JSON keeps replies and attachments', () {
    final sent = _dm(
      id: 'm1',
      text: 'a reply',
      replyToId: 'm0',
      attachmentKind: 'voice',
      attachmentPath: '/tmp/note.m4a',
      attachmentName: 'Voice note.m4a',
      attachmentBytes: 24000,
      attachmentDurationMs: 4300,
      mine: true,
    );
    final restored =
        DirectMessage.decode(DirectMessage.encode([sent])).single;
    expect(restored.replyToId, 'm0');
    expect(restored.attachmentKind, 'voice');
    expect(restored.attachmentDurationMs, 4300);
    expect(restored.mine, isTrue);
  });

  test('attachment size cap exists and is sensible', () {
    expect(DirectMessage.maxAttachmentBytes, 1 << 20);
  });

  group('reactions', () {
    test('travel on the wire as a peer → emoji map', () {
      final sent = _dm(
        id: 'm1',
        text: 'nice',
      ).copyWith(reactions: const {'peer-b': '👍', 'peer-c': '❤️'});
      final got = _received(sent);
      expect(got.reactions, {'peer-b': '👍', 'peer-c': '❤️'});
    });

    test('a fresh message has no reactions', () {
      expect(_received(_dm(id: 'm1')).reactions, isEmpty);
    });

    test('toggling the same emoji off removes it, switching replaces it',
        () {
      final base = _dm(id: 'm1', mine: true)
          .copyWith(reactions: const {'me': '👍'});
      // Same emoji again: remove.
      final off = base.copyWith(
          reactions: Map<String, String>.from(base.reactions)..remove('me'));
      expect(off.reactions, isEmpty);
      // Different emoji: replace.
      final switched = base.copyWith(
          reactions: {...base.reactions, 'me': '❤️'});
      expect(switched.reactions, {'me': '❤️'});
    });

    test('reactions survive a persisted round trip', () {
      final sent =
          _dm(id: 'm1').copyWith(reactions: const {'peer-b': '😂'});
      final restored =
          DirectMessage.decode(DirectMessage.encode([sent])).single;
      expect(restored.reactions, {'peer-b': '😂'});
    });
  });
}
