// Public posts for the peer-to-peer social feed.
//
// Unlike stories, a post is not tied to a place: it is a short text and/or a
// photo shared publicly with everyone on BuckMe (no friendship needed). Posts
// live for 24 hours, then disappear from the feed, just like stories.

import 'dart:convert';

/// A public, 24-hour post written by this user or received from any peer.
class Post {
  const Post({
    required this.id,
    required this.author,
    required this.authorHandle,
    required this.authorPeerId,
    required this.text,
    required this.timestamp,
    this.imageBase64,
    this.mine = false,
  });

  /// How long a public post stays visible.
  static const Duration lifetime = Duration(hours: 24);

  /// Maximum characters kept from a post's text.
  static const int maxLength = 500;

  final String id;
  final String author;

  /// Author's username without the leading @ (empty when none).
  final String authorHandle;
  final String authorPeerId;
  final String text;

  /// When the post was created (ms since epoch).
  final int timestamp;

  /// Small (degraded) JPEG, base64 encoded, so it fits over the data channel.
  final String? imageBase64;

  /// True for posts this user wrote.
  final bool mine;

  DateTime get expiresAt =>
      DateTime.fromMillisecondsSinceEpoch(timestamp).add(lifetime);

  /// True while the post is still within its 24 hours.
  bool get isLive => DateTime.now().isBefore(expiresAt);

  bool get hasText => text.trim().isNotEmpty;

  bool get hasImage => (imageBase64 ?? '').isNotEmpty;

  /// A post needs an id and at least some text or a photo to be worth showing.
  bool get isValid => id.trim().isNotEmpty && (hasText || hasImage);

  Post copyWith({
    bool? mine,
    String? imageBase64,
    String? authorPeerId,
  }) =>
      Post(
        id: id,
        author: author,
        authorHandle: authorHandle,
        authorPeerId: authorPeerId ?? this.authorPeerId,
        text: text,
        timestamp: timestamp,
        imageBase64: imageBase64 ?? this.imageBase64,
        mine: mine ?? this.mine,
      );

  Map<String, dynamic> toJson() => {
        'id': id,
        'author': author,
        'author_handle': authorHandle,
        'author_peer_id': authorPeerId,
        'text': text,
        'timestamp': timestamp,
        'image': imageBase64,
      };

  factory Post.fromJson(Map<String, dynamic> j) {
    final rawText = j['text']?.toString() ?? '';
    final rawTs = j['timestamp'];
    final ts = rawTs is num
        ? rawTs.toInt()
        : int.tryParse(rawTs?.toString() ?? '') ?? 0;
    return Post(
      id: j['id']?.toString() ?? '',
      author: j['author']?.toString() ?? '',
      authorHandle: j['author_handle']?.toString() ?? '',
      authorPeerId: j['author_peer_id']?.toString() ?? '',
      text: rawText.length > maxLength
          ? rawText.substring(0, maxLength)
          : rawText,
      timestamp: ts > 0 ? ts : DateTime.now().millisecondsSinceEpoch,
      imageBase64: j['image']?.toString(),
    );
  }

  static String encode(List<Post> items) =>
      jsonEncode(items.map((e) => e.toJson()).toList());

  static List<Post> decode(String raw) {
    if (raw.isEmpty) return [];
    try {
      return (jsonDecode(raw) as List<dynamic>)
          .map((e) => Post.fromJson(e as Map<String, dynamic>))
          .toList();
    } catch (_) {
      return [];
    }
  }
}
