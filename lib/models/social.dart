// Friends and location stories for the peer-to-peer social feature.
//
// A friend is another BuckMe user identified by their peer id (WebRTC data
// connection over flutter_peer). A story is a short post tied to a place the
// user wants to share: an ATM/terminal on the map, or any lat/lng.

import 'dart:convert';

/// Someone the user is connected with over the peer network.
class Friend {
  const Friend({
    required this.id,
    required this.name,
    required this.peerId,
    this.username = '',
    this.lastSeen,
    this.pending = false,
  });

  /// Stable local id (uuid or the peer id itself).
  final String id;
  final String name;

  /// The friend's own username (without the leading @), shared over the peer
  /// network. Empty when they haven't set one.
  final String username;

  /// The friend's peer id on the signaling network.
  final String peerId;

  /// Last time a connection to this friend succeeded.
  final int? lastSeen;

  /// True when the friend hasn't accepted / connected yet.
  final bool pending;

  /// "@name" when a username is set, otherwise the plain name.
  String get displayName {
    if (handle.isNotEmpty) return handle;
    final n = name.trim();
    return n.isEmpty ? 'Friend' : n;
  }

  /// "@name" when set, else empty.
  String get handle {
    final h = username.trim();
    return h.isEmpty ? '' : '@$h';
  }

  /// "Maria @maria.b" (or just the name when there is no username).
  String get fullLabel {
    final n = name.trim().isEmpty ? 'Friend' : name.trim();
    return handle.isEmpty ? n : '$n $handle';
  }

  Friend copyWith({
    String? name,
    String? username,
    int? lastSeen,
    bool? pending,
  }) =>
      Friend(
        id: id,
        name: name ?? this.name,
        username: username ?? this.username,
        peerId: peerId,
        lastSeen: lastSeen ?? this.lastSeen,
        pending: pending ?? this.pending,
      );

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'username': username,
        'peer_id': peerId,
        'last_seen': lastSeen,
        'pending': pending,
      };

  factory Friend.fromJson(Map<String, dynamic> j) => Friend(
        id: j['id']?.toString() ?? '',
        name: j['name']?.toString() ?? '',
        username: j['username']?.toString() ?? '',
        peerId: j['peer_id']?.toString() ?? '',
        lastSeen: (j['last_seen'] as num?)?.toInt(),
        pending: j['pending'] as bool? ?? false,
      );

  static String encode(List<Friend> items) =>
      jsonEncode(items.map((e) => e.toJson()).toList());

  static List<Friend> decode(String raw) {
    if (raw.isEmpty) return [];
    try {
      return (jsonDecode(raw) as List<dynamic>)
          .map((e) => Friend.fromJson(e as Map<String, dynamic>))
          .toList();
    } catch (_) {
      return [];
    }
  }
}

/// What a story is attached to.
enum StoryPlace { atm, terminal, other }

/// A short location story kept locally or shared with friends.
///
/// Stories live for 24 hours: after [Story.lifetime] they are removed from the
/// feed (see `AppData.stories`). A story can be public (shared over the peer
/// network) or local-only (saved on this phone only).
class Story {
  const Story({
    required this.id,
    required this.author,
    required this.authorPeerId,
    required this.place,
    required this.placeName,
    required this.address,
    required this.lat,
    required this.lng,
    required this.caption,
    required this.timestamp,
    this.imageBase64,
    this.mine = false,
    this.isPublic = true,
  });

  /// How long a story stays visible.
  static const Duration lifetime = Duration(hours: 24);

  /// Maximum characters kept from a story caption / place label.
  static const int maxCaptionLength = 300;
  static const int maxPlaceLength = 120;
  static const int maxAddressLength = 180;

  final String id;
  final String author;
  final String authorPeerId;
  final StoryPlace place;

  /// Name of the ATM/terminal/place.
  final String placeName;
  final String address;
  final double lat;
  final double lng;
  final String caption;
  final int timestamp;

  /// Small (degraded) JPEG, base64 encoded, so it fits over the data channel.
  final String? imageBase64;

  /// True for stories the user wrote.
  final bool mine;

  /// True when shared with friends/others; false for local-only stories.
  final bool isPublic;

  /// When the story stops being visible.
  DateTime get expiresAt =>
      DateTime.fromMillisecondsSinceEpoch(timestamp).add(lifetime);

  /// True while the story is still within its 24 hours.
  bool get isLive => DateTime.now().isBefore(expiresAt);

  /// Deep link that opens this story in BuckMe: buckme://story?id=…
  String get shareLink =>
      'buckme://story?id=${Uri.encodeComponent(id.trim())}';

  /// Parses a buckme://story?id=… link. Returns the story id, or null when
  /// the link isn't one.
  static String? idFromLink(String link) {
    try {
      final uri = Uri.parse(link.trim());
      if (uri.scheme != 'buckme' || uri.host != 'story') return null;
      final id = uri.queryParameters['id']?.trim() ?? '';
      return id.isEmpty ? null : id;
    } catch (_) {
      return null;
    }
  }

  /// A place is only worth pinning when both coordinates are real.
  bool get hasCoords =>
      lat.isFinite && lng.isFinite && (lat != 0 || lng != 0);

  Story copyWith({bool? mine, String? imageBase64, bool? isPublic}) => Story(
        id: id,
        author: author,
        authorPeerId: authorPeerId,
        place: place,
        placeName: placeName,
        address: address,
        lat: lat,
        lng: lng,
        caption: caption,
        timestamp: timestamp,
        imageBase64: imageBase64 ?? this.imageBase64,
        mine: mine ?? this.mine,
        isPublic: isPublic ?? this.isPublic,
      );

  Map<String, dynamic> toJson() => {
        'id': id,
        'author': author,
        'author_peer_id': authorPeerId,
        'place': place.name,
        'place_name': placeName,
        'address': address,
        'lat': lat,
        'lng': lng,
        'caption': caption,
        'timestamp': timestamp,
        'image': imageBase64,
        'mine': mine,
        'is_public': isPublic,
      };

  factory Story.fromJson(Map<String, dynamic> j) => Story(
        id: j['id']?.toString() ?? '',
        author: j['author']?.toString() ?? '',
        authorPeerId: j['author_peer_id']?.toString() ?? '',
        place: StoryPlace.values.firstWhere(
          (p) => p.name == j['place']?.toString(),
          orElse: () => StoryPlace.other,
        ),
        placeName: j['place_name']?.toString() ?? '',
        address: j['address']?.toString() ?? '',
        lat: (j['lat'] as num?)?.toDouble() ?? 0,
        lng: (j['lng'] as num?)?.toDouble() ?? 0,
        caption: j['caption']?.toString() ?? '',
        timestamp: (j['timestamp'] as num?)?.toInt() ??
            DateTime.now().millisecondsSinceEpoch,
        imageBase64: j['image']?.toString(),
        mine: j['mine'] as bool? ?? false,
        isPublic: j['is_public'] as bool? ?? true,
      );

  static String encode(List<Story> items) =>
      jsonEncode(items.map((e) => e.toJson()).toList());

  static List<Story> decode(String raw) {
    if (raw.isEmpty) return [];
    try {
      return (jsonDecode(raw) as List<dynamic>)
          .map((e) => Story.fromJson(e as Map<String, dynamic>))
          .toList();
    } catch (_) {
      return [];
    }
  }
}
