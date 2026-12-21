// Private one-to-one messages between friends.
//
// Messages travel directly over the peer connection (never through the gossip
// relay) and are kept on both phones for the conversation view.

import 'dart:convert';

/// One private message in a conversation with a friend.
class DirectMessage {
  const DirectMessage({
    required this.id,
    required this.peerId,
    required this.myPeerId,
    required this.authorPeerId,
    required this.authorName,
    required this.authorHandle,
    required this.text,
    required this.timestamp,
    this.mine = false,
    this.read = false,
    this.delivered = false,
  });

  /// Maximum characters kept from a message.
  static const int maxLength = 1000;

  final String id;

  /// The other person in the conversation (recipient when mine, sender when
  /// received).
  final String peerId;

  /// This device's peer id at the time the message was stored.
  final String myPeerId;

  /// Peer id of whoever wrote the message.
  final String authorPeerId;

  /// Display name of the author.
  final String authorName;

  /// Author's username without the leading @ (empty when none).
  final String authorHandle;

  final String text;

  /// When the message was sent (ms since epoch).
  final int timestamp;

  /// True for messages this user wrote.
  final bool mine;

  /// True once the recipient has opened the conversation (incoming only).
  final bool read;

  /// True once the message reached the other phone.
  final bool delivered;

  DirectMessage copyWith({
    String? peerId,
    String? authorName,
    String? authorHandle,
    bool? mine,
    bool? read,
    bool? delivered,
  }) =>
      DirectMessage(
        id: id,
        peerId: peerId ?? this.peerId,
        myPeerId: myPeerId,
        authorPeerId: authorPeerId,
        authorName: authorName ?? this.authorName,
        authorHandle: authorHandle ?? this.authorHandle,
        text: text,
        timestamp: timestamp,
        mine: mine ?? this.mine,
        read: read ?? this.read,
        delivered: delivered ?? this.delivered,
      );

  /// "now", "5m", "3h", "2d".
  String get ageLabel {
    final diff = DateTime.now()
        .difference(DateTime.fromMillisecondsSinceEpoch(timestamp));
    if (diff.inSeconds < 60) return 'now';
    if (diff.inMinutes < 60) return '${diff.inMinutes}m';
    if (diff.inHours < 24) return '${diff.inHours}h';
    if (diff.inDays < 7) return '${diff.inDays}d';
    return '${(diff.inDays / 7).floor()}w';
  }

  /// Compact payload sent over the peer connection.
  Map<String, dynamic> toWire() => {
        'id': id,
        'to': peerId,
        'author_peer_id': authorPeerId,
        'author': authorName,
        'author_handle': authorHandle,
        'text': text,
        'timestamp': timestamp,
      };

  /// Full local representation (persisted and included in backups).
  Map<String, dynamic> toJson() => {
        ...toWire(),
        'peer_id': peerId,
        'my_peer_id': myPeerId,
        'mine': mine,
        'read': read,
        'delivered': delivered,
      };

  factory DirectMessage.fromJson(Map<String, dynamic> j) {
    final rawTs = j['timestamp'];
    final ts = rawTs is num
        ? rawTs.toInt()
        : int.tryParse(rawTs?.toString() ?? '') ?? 0;
    final mine = j['mine'] as bool? ?? false;
    final authorPeer = j['author_peer_id']?.toString() ?? '';
    final rawText = j['text']?.toString() ?? '';
    final rawHandle = (j['author_handle']?.toString() ?? '')
        .trim()
        .replaceFirst(RegExp(r'^@+'), '');
    final rawName = j['author']?.toString() ?? '';
    return DirectMessage(
      id: j['id']?.toString() ?? '',
      peerId: j['peer_id']?.toString() ??
          (mine ? j['to']?.toString() ?? '' : authorPeer),
      myPeerId: j['my_peer_id']?.toString() ?? '',
      authorPeerId: authorPeer,
      authorName: rawName.length > 60 ? rawName.substring(0, 60) : rawName,
      authorHandle:
          rawHandle.length > 30 ? rawHandle.substring(0, 30) : rawHandle,
      text: rawText.length > maxLength ? rawText.substring(0, maxLength) : rawText,
      timestamp: ts > 0 ? ts : DateTime.now().millisecondsSinceEpoch,
      mine: mine,
      read: j['read'] as bool? ?? false,
      delivered: j['delivered'] as bool? ?? false,
    );
  }

  static String encode(List<DirectMessage> items) =>
      jsonEncode(items.map((e) => e.toJson()).toList());

  static List<DirectMessage> decode(String raw) {
    if (raw.isEmpty) return [];
    try {
      return (jsonDecode(raw) as List<dynamic>)
          .map((e) => DirectMessage.fromJson(e as Map<String, dynamic>))
          .toList();
    } catch (_) {
      return [];
    }
  }
}
