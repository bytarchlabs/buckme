// Private one-to-one messages between friends.
//
// Messages travel directly over the peer connection (never through the gossip
// relay) and are kept on both phones for the conversation view.

import 'dart:convert';

/// One private message in a conversation with a friend (or in a group).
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
    this.groupId = '',
    this.replyToId = '',
    this.attachmentKind = '',
    this.attachmentPath = '',
    this.attachmentName = '',
    this.attachmentBytes = 0,
    this.attachmentDurationMs = 0,
    this.reactions = const {},
    this.mine = false,
    this.read = false,
    this.delivered = false,
  });

  /// Maximum characters kept from a message.
  static const int maxLength = 1000;

  /// Maximum bytes kept from a base64 attachment (before encoding), so a
  /// message can never blow past the storage cap on its own.
  static const int maxAttachmentBytes = 1 << 20;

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

  /// The group this message belongs to (empty = a 1:1 conversation).
  final String groupId;

  /// The id of the message this one replies to (empty = not a reply).
  final String replyToId;

  /// Attachment type: '', 'voice', 'image' or 'file'.
  final String attachmentKind;

  /// Local file the attachment is saved under (voice/image/file).
  final String attachmentPath;

  /// Original file name for a file attachment (empty otherwise).
  final String attachmentName;

  /// Byte length of the original attachment (0 when none).
  final int attachmentBytes;

  /// Voice note duration in milliseconds (0 otherwise).
  final int attachmentDurationMs;

  /// Reactions: peer id → emoji. Everyone's reaction is a separate entry so
  /// the same person can only have one at a time.
  final Map<String, String> reactions;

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
    String? groupId,
    String? replyToId,
    String? attachmentKind,
    String? attachmentPath,
    String? attachmentName,
    int? attachmentBytes,
    int? attachmentDurationMs,
    Map<String, String>? reactions,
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
        groupId: groupId ?? this.groupId,
        replyToId: replyToId ?? this.replyToId,
        attachmentKind: attachmentKind ?? this.attachmentKind,
        attachmentPath: attachmentPath ?? this.attachmentPath,
        attachmentName: attachmentName ?? this.attachmentName,
        attachmentBytes: attachmentBytes ?? this.attachmentBytes,
        attachmentDurationMs: attachmentDurationMs ?? this.attachmentDurationMs,
        reactions: reactions ?? this.reactions,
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
        if (groupId.isNotEmpty) 'group': groupId,
        if (replyToId.isNotEmpty) 'reply_to': replyToId,
        if (attachmentKind.isNotEmpty) ...{
          'kind': attachmentKind,
          if (attachmentPath.isNotEmpty) 'path': attachmentPath,
          if (attachmentName.isNotEmpty) 'name': attachmentName,
          if (attachmentBytes > 0) 'bytes': attachmentBytes,
          if (attachmentDurationMs > 0) 'duration': attachmentDurationMs,
        },
        if (reactions.isNotEmpty)
          'reactions': {for (final e in reactions.entries) e.key: e.value},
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
    final kind = (j['kind']?.toString() ?? '').trim();
    final allowedKinds = const {'voice', 'image', 'file'};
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
      groupId: j['group']?.toString() ?? '',
      replyToId: (j['reply_to']?.toString() ?? '').trim(),
      attachmentKind: allowedKinds.contains(kind) ? kind : '',
      attachmentPath: (j['path']?.toString() ?? '').trim(),
      attachmentName: (j['name']?.toString() ?? '').trim(),
      attachmentBytes: j['bytes'] is num ? (j['bytes'] as num).toInt() : 0,
      attachmentDurationMs:
          j['duration'] is num ? (j['duration'] as num).toInt() : 0,
      reactions: (j['reactions'] as Map<String, dynamic>? ?? const {})
          .map((k, v) => MapEntry(k.trim(), v.toString())),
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

/// A named group of friends that shares a group chat.
///
/// Membership is stored on every member's phone; there is no server. A group
/// message is a normal [DirectMessage] tagged with [DirectMessage.groupId],
/// fanned out to each member over their encrypted peer connection.
class ChatGroup {
  const ChatGroup({
    required this.id,
    required this.name,
    required this.memberPeerIds,
    required this.createdAt,
    this.createdBy = '',
    this.description = '',
    this.adminPeerIds = const [],
  });

  static const int maxMembers = 24;
  static const int maxNameLength = 40;
  static const int maxDescriptionLength = 160;

  final String id;

  /// Display name, e.g. "Football crew".
  final String name;

  /// Peer ids of everyone in the group (including this device).
  final List<String> memberPeerIds;

  /// When the group was created (ms since epoch).
  final int createdAt;

  /// Peer id of whoever created the group.
  final String createdBy;

  /// What the group is about, shown under the name. Empty when none.
  final String description;

  /// Peer ids of the admins. Admins can edit the group and remove members.
  /// Empty means the creator is the only admin (groups made before this
  /// field existed).
  final List<String> adminPeerIds;

  bool isAdmin(String peerId) =>
      adminPeerIds.contains(peerId) ||
      (adminPeerIds.isEmpty && peerId == createdBy);

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'members': memberPeerIds,
        'created_at': createdAt,
        'created_by': createdBy,
        if (description.isNotEmpty) 'description': description,
        if (adminPeerIds.isNotEmpty) 'admins': adminPeerIds,
      };

  factory ChatGroup.fromJson(Map<String, dynamic> j) {
    final rawName = j['name']?.toString() ?? '';
    final members = (j['members'] as List<dynamic>? ?? const [])
        .map((e) => e.toString().trim())
        .where((e) => e.isNotEmpty)
        .toSet()
        .toList();
    final rawCreated = j['created_at'];
    final rawDescription = j['description']?.toString() ?? '';
    final admins = (j['admins'] as List<dynamic>? ?? const [])
        .map((e) => e.toString().trim())
        .where((e) => e.isNotEmpty)
        .toSet()
        .toList();
    return ChatGroup(
      id: j['id']?.toString() ?? '',
      name: rawName.length > maxNameLength
          ? rawName.substring(0, maxNameLength)
          : rawName,
      memberPeerIds: members,
      createdAt: rawCreated is num
          ? rawCreated.toInt()
          : int.tryParse(rawCreated?.toString() ?? '') ?? 0,
      createdBy: j['created_by']?.toString() ?? '',
      description: rawDescription.length > maxDescriptionLength
          ? rawDescription.substring(0, maxDescriptionLength)
          : rawDescription,
      adminPeerIds: admins,
    );
  }

  static String encode(List<ChatGroup> items) =>
      jsonEncode(items.map((e) => e.toJson()).toList());

  static List<ChatGroup> decode(String raw) {
    if (raw.isEmpty) return [];
    try {
      return (jsonDecode(raw) as List<dynamic>)
          .map((e) => ChatGroup.fromJson(e as Map<String, dynamic>))
          .toList();
    } catch (_) {
      return [];
    }
  }
}

/// Which group members already received each group message this phone sent.
///
/// A group message is stored once but sent over one link per member, so
/// "delivered" can't live on the single message row.
class GroupSendLedger {
  static Map<String, Set<String>> decode(String raw) {
    if (raw.isEmpty) return {};
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return {};
      final out = <String, Set<String>>{};
      decoded.forEach((key, value) {
        final id = key.toString();
        final peers = (value as List<dynamic>? ?? const [])
            .map((e) => e.toString().trim())
            .where((e) => e.isNotEmpty)
            .toSet();
        if (peers.isNotEmpty) out[id] = peers;
      });
      return out;
    } catch (_) {
      return {};
    }
  }

  static String encode(Map<String, Set<String>> ledger) => jsonEncode(
        ledger.map((key, value) => MapEntry(key, value.toList())),
      );
}
