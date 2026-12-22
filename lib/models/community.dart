// Communities: shared interest groups that live on every member's phone.
//
// A community is a named public board: posts (announcements, discussions)
// and events (meetups) are broadcast over the peer network and the gossip
// relay, the same way errands and carpools travel. There is no server; the
// creator is the first admin and anyone already in can invite by sharing.

import 'dart:convert';

/// One post on a community board.
class CommunityPost {
  const CommunityPost({
    required this.id,
    required this.communityId,
    required this.authorPeerId,
    required this.authorName,
    required this.authorHandle,
    required this.text,
    required this.createdAt,
    this.announcement = false,
  });

  /// How long a post stays on the board.
  static const Duration lifetime = Duration(days: 7);

  /// Maximum characters kept from a post.
  static const int maxLength = 600;

  final String id;

  /// The community this belongs to.
  final String communityId;

  final String authorPeerId;
  final String authorName;
  final String authorHandle;

  final String text;

  /// When the post was written (ms since epoch).
  final int createdAt;

  /// True for pinned announcements (admins only).
  final bool announcement;

  bool get isExpired =>
      DateTime.now().millisecondsSinceEpoch - createdAt >
      lifetime.inMilliseconds;

  /// "5m", "3h", "2d" ago.
  String get ageLabel {
    final diff =
        DateTime.now().millisecondsSinceEpoch - createdAt;
    if (diff < 60000) return 'now';
    if (diff < 3600000) return '${(diff / 60000).floor()}m';
    if (diff < 86400000) return '${(diff / 3600000).floor()}h';
    return '${(diff / 86400000).floor()}d';
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'community': communityId,
        'author_peer_id': authorPeerId,
        'author': authorName,
        'author_handle': authorHandle,
        'text': text,
        'created_at': createdAt,
        'announcement': announcement,
      };

  factory CommunityPost.fromJson(Map<String, dynamic> j) {
    final rawTs = j['created_at'];
    final ts = rawTs is num
        ? rawTs.toInt()
        : int.tryParse(rawTs?.toString() ?? '') ?? 0;
    final rawText = j['text']?.toString() ?? '';
    final rawHandle = (j['author_handle']?.toString() ?? '')
        .trim()
        .replaceFirst(RegExp(r'^@+'), '');
    final rawName = j['author']?.toString() ?? '';
    return CommunityPost(
      id: j['id']?.toString() ?? '',
      communityId: j['community']?.toString() ?? '',
      authorPeerId: (j['author_peer_id']?.toString() ?? '').trim(),
      authorName: rawName.length > 60 ? rawName.substring(0, 60) : rawName,
      authorHandle:
          rawHandle.length > 30 ? rawHandle.substring(0, 30) : rawHandle,
      text: rawText.length > maxLength ? rawText.substring(0, maxLength) : rawText,
      createdAt: ts > 0 ? ts : DateTime.now().millisecondsSinceEpoch,
      announcement: j['announcement'] as bool? ?? false,
    );
  }

  static String encode(List<CommunityPost> items) =>
      jsonEncode(items.map((e) => e.toJson()).toList());

  static List<CommunityPost> decode(String raw) {
    if (raw.isEmpty) return [];
    try {
      return (jsonDecode(raw) as List<dynamic>)
          .map((e) => CommunityPost.fromJson(e as Map<String, dynamic>))
          .toList();
    } catch (_) {
      return [];
    }
  }
}

/// A community event (a meetup posted on the board).
class CommunityEvent {
  const CommunityEvent({
    required this.id,
    required this.communityId,
    required this.title,
    this.place = '',
    required this.startAt,
    required this.createdBy,
    required this.createdByName,
    required this.createdAt,
    this.note = '',
  });

  /// How long before the event it disappears from the board.
  static const Duration lifetime = Duration(days: 2);

  static const int maxTitleLength = 80;
  static const int maxNoteLength = 300;

  final String id;
  final String communityId;

  /// What is happening, e.g. "Beach clean-up".
  final String title;

  /// Where, e.g. "Central Park".
  final String place;

  /// When it starts (ms since epoch).
  final int startAt;

  final String createdBy;
  final String createdByName;
  final int createdAt;

  final String note;

  bool get isPast => DateTime.now().millisecondsSinceEpoch > startAt;

  bool get isExpired =>
      DateTime.now().millisecondsSinceEpoch >
      startAt + lifetime.inMilliseconds;

  /// "Sat 2pm" style short label.
  String get whenLabel {
    final d = DateTime.fromMillisecondsSinceEpoch(startAt);
    const days = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];
    final hour = d.hour % 12 == 0 ? 12 : d.hour % 12;
    final ampm = d.hour < 12 ? 'am' : 'pm';
    return '${days[d.weekday - 1]} $hour'
        '${d.minute == 0 ? '' : ':${d.minute.toString().padLeft(2, '0')}'}$ampm';
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'community': communityId,
        'title': title,
        'place': place,
        'start_at': startAt,
        'created_by': createdBy,
        'created_by_name': createdByName,
        'created_at': createdAt,
        'note': note,
      };

  factory CommunityEvent.fromJson(Map<String, dynamic> j) {
    int ts(String key) {
      final raw = j[key];
      return raw is num
          ? raw.toInt()
          : int.tryParse(raw?.toString() ?? '') ?? 0;
    }

    return CommunityEvent(
      id: j['id']?.toString() ?? '',
      communityId: j['community']?.toString() ?? '',
      title: (j['title']?.toString() ?? '').trim(),
      place: (j['place']?.toString() ?? '').trim(),
      startAt: ts('start_at'),
      createdBy: (j['created_by']?.toString() ?? '').trim(),
      createdByName: j['created_by_name']?.toString() ?? '',
      createdAt: ts('created_at'),
      note: (j['note']?.toString() ?? '').trim(),
    );
  }

  static String encode(List<CommunityEvent> items) =>
      jsonEncode(items.map((e) => e.toJson()).toList());

  static List<CommunityEvent> decode(String raw) {
    if (raw.isEmpty) return [];
    try {
      return (jsonDecode(raw) as List<dynamic>)
          .map((e) => CommunityEvent.fromJson(e as Map<String, dynamic>))
          .toList();
    } catch (_) {
      return [];
    }
  }
}
