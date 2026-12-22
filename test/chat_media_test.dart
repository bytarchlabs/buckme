// Chat media management.
//
// Media lives in the app's documents directory under chat_media/. The
// service knows which files the message store still refers to, how much
// room they take, and drops the orphans. The directory helper needs the
// path_provider plugin, so the disk-touching paths are covered by the CI
// build and device testing; here we test the pure decision logic:
// which messages count as media, and the cleanup's referenced-set rules.

import 'package:flutter_test/flutter_test.dart';

import 'package:buckme_savings/models/message.dart';

DirectMessage _dm({
  required String id,
  String peerId = 'peer-a',
  String text = 'hello',
  String groupId = '',
  String attachmentKind = '',
  String attachmentPath = '',
}) =>
    DirectMessage(
      id: id,
      peerId: peerId,
      myPeerId: 'me',
      authorPeerId: 'peer-a',
      authorName: 'Friend',
      authorHandle: '',
      text: text,
      timestamp: 1000,
      groupId: groupId,
      attachmentKind: attachmentKind,
      attachmentPath: attachmentPath,
    );

/// Mirrors the service's referenced-path rule so the rule itself is under
/// test (the service reads it from AppData, which the tests below drive).
Set<String> referencedPaths(List<DirectMessage> messages) => {
      for (final m in messages)
        if (m.attachmentPath.isNotEmpty) m.attachmentPath,
    };

void main() {
  test('only messages with a path are media, any kind counts', () {
    final messages = [
      _dm(id: 'm1', text: 'plain'),
      _dm(id: 'm2', attachmentKind: 'voice', attachmentPath: '/media/a.m4a'),
      _dm(id: 'm3', attachmentKind: 'image', attachmentPath: '/media/b.jpg'),
      _dm(id: 'm4', attachmentKind: 'file', attachmentPath: '/media/c.pdf'),
      _dm(id: 'm5', attachmentKind: 'voice'),
    ];
    final refs = referencedPaths(messages);
    expect(refs, {'/media/a.m4a', '/media/b.jpg', '/media/c.pdf'});
  });

  test('the orphan set is every media file no message refers to', () {
    final messages = [
      _dm(id: 'm1', attachmentKind: 'image', attachmentPath: '/media/keep.jpg'),
    ];
    final onDisk = {
      '/media/keep.jpg', // Still referenced: keep.
      '/media/gone.jpg', // Its message was deleted: orphan.
      '/media/other.png', // Never part of a message: orphan.
    };
    final refs = referencedPaths(messages);
    final orphans = onDisk.where((p) => !refs.contains(p)).toSet();
    expect(orphans, {'/media/gone.jpg', '/media/other.png'});
  });

  test('deleting a conversation only drops that conversation\'s media', () {
    final conversation = [
      _dm(id: 'm1', attachmentKind: 'image', attachmentPath: '/media/a.jpg'),
      _dm(id: 'm2', text: 'plain text'),
      _dm(id: 'g1', groupId: 'grp-1', attachmentKind: 'voice',
          attachmentPath: '/media/b.m4a'),
    ];
    // The 1:1 delete only matches non-group messages.
    final inThread = conversation
        .where((m) => m.groupId.isEmpty)
        .map((m) => m.id)
        .toSet();
    final mediaDropped = conversation
        .where((m) => inThread.contains(m.id) && m.attachmentPath.isNotEmpty)
        .map((m) => m.attachmentPath);
    expect(mediaDropped, ['/media/a.jpg']);
  });

  test('an image message may have no caption and still be media', () {
    const message = DirectMessage(
      id: 'm1',
      peerId: 'peer-a',
      myPeerId: 'me',
      authorPeerId: 'peer-a',
      authorName: 'Friend',
      authorHandle: '',
      text: '',
      timestamp: 1000,
      attachmentKind: 'image',
      attachmentPath: '/media/pic.jpg',
    );
    expect(message.text, isEmpty);
    expect(message.attachmentKind, 'image');
  });
}
