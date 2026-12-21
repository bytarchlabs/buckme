// Public posts for the peer-to-peer social feed.
//
// A post is a short text and/or photo shared with everyone on BuckMe (no
// friendship needed). It may also carry an optional map place. Posts live for
// 24 hours, then disappear from the feed, just like stories.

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
    this.placeName = '',
    this.address = '',
    this.lat,
    this.lng,
  });

  /// How long a public post stays visible.
  static const Duration lifetime = Duration(hours: 24);

  /// Maximum characters kept from a post's text / place text.
  static const int maxLength = 500;
  static const int maxPlaceLength = 120;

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

  /// Optional place the post was written from (map spot / ATM name).
  final String placeName;

  /// Optional address of the place the post was written from.
  final String address;

  /// Optional coordinates of the place (both set together when known).
  final double? lat;
  final double? lng;

  /// Deep link that opens this post in BuckMe (shared in chats or copied
  /// anywhere): buckme://post?id=…
  String get shareLink =>
      'buckme://post?id=${Uri.encodeComponent(id.trim())}';

  /// Parses a buckme://post?id=… link. Returns the post id, or null when the
  /// link isn't one.
  static String? idFromLink(String link) {
    try {
      final uri = Uri.parse(link.trim());
      if (uri.scheme != 'buckme' || uri.host != 'post') return null;
      final id = uri.queryParameters['id']?.trim() ?? '';
      return id.isEmpty ? null : id;
    } catch (_) {
      return null;
    }
  }

  DateTime get expiresAt =>
      DateTime.fromMillisecondsSinceEpoch(timestamp).add(lifetime);

  /// True while the post is still within its 24 hours.
  bool get isLive => DateTime.now().isBefore(expiresAt);

  bool get hasText => text.trim().isNotEmpty;

  bool get hasImage => (imageBase64 ?? '').isNotEmpty;

  bool get hasPlace => placeName.trim().isNotEmpty || address.trim().isNotEmpty;

  bool get hasCoords => lat != null && lng != null;

  /// One-line place label combining name and address when both are known.
  String get placeLabel {
    final name = placeName.trim();
    final addr = address.trim();
    if (name.isEmpty) return addr;
    if (addr.isEmpty || addr == name) return name;
    return '$name · $addr';
  }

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
        placeName: placeName,
        address: address,
        lat: lat,
        lng: lng,
      );

  Map<String, dynamic> toJson() => {
        'id': id,
        'author': author,
        'author_handle': authorHandle,
        'author_peer_id': authorPeerId,
        'text': text,
        'timestamp': timestamp,
        'image': imageBase64,
        'mine': mine,
        'place_name': placeName,
        'address': address,
        if (lat != null && lng != null) 'lat': lat,
        if (lat != null && lng != null) 'lng': lng,
      };

  factory Post.fromJson(Map<String, dynamic> j) {
    final rawText = j['text']?.toString() ?? '';
    final rawTs = j['timestamp'];
    final ts = rawTs is num
        ? rawTs.toInt()
        : int.tryParse(rawTs?.toString() ?? '') ?? 0;
    String cap(String v) =>
        v.length > maxPlaceLength ? v.substring(0, maxPlaceLength) : v;
    final rawLat = j['lat'];
    final rawLng = j['lng'];
    final lat = rawLat is num ? rawLat.toDouble() : double.tryParse('${rawLat ?? ''}');
    final lng = rawLng is num ? rawLng.toDouble() : double.tryParse('${rawLng ?? ''}');
    final coordsOk = lat != null &&
        lng != null &&
        lat.isFinite &&
        lng.isFinite &&
        lat >= -90 &&
        lat <= 90 &&
        lng >= -180 &&
        lng <= 180;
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
      mine: j['mine'] as bool? ?? false,
      placeName: cap((j['place_name']?.toString() ?? '').trim()),
      address: cap((j['address']?.toString() ?? '').trim()),
      lat: coordsOk ? lat : null,
      lng: coordsOk ? lng : null,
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
