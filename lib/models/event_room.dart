// Temporary event rooms: a one-time group space for a concert, road trip or
// hike.
//
// One person creates a room and gets a short code. Friends who join share
// their live pin (position + what they're doing) inside the room, and the
// room disappears on its own after a day. Nothing is stored on a server: the
// room travels between phones over the peer network, relayed through the
// gossip layer when a friend is offline.

import 'dart:convert';
import 'dart:math';

/// A member's live pin inside a room.
class RoomMember {
  const RoomMember({
    required this.peerId,
    required this.name,
    required this.lat,
    required this.lng,
    required this.updatedAt,
    this.activity = 'unknown',
    this.battery,
  });

  final String peerId;
  final String name;
  final double lat;
  final double lng;
  final int updatedAt;
  final String activity;
  final int? battery;

  /// Older pins are treated as stale and hidden.
  bool get isFresh =>
      DateTime.now().millisecondsSinceEpoch - updatedAt < 120000;

  Map<String, dynamic> toJson() => {
        'peer_id': peerId,
        'name': name,
        'lat': lat,
        'lng': lng,
        'updated_at': updatedAt,
        'activity': activity,
        if (battery != null) 'battery': battery,
      };

  factory RoomMember.fromJson(Map<String, dynamic> j) => RoomMember(
        peerId: j['peer_id']?.toString() ?? '',
        name: j['name']?.toString() ?? 'Friend',
        lat: (j['lat'] as num?)?.toDouble() ?? 0,
        lng: (j['lng'] as num?)?.toDouble() ?? 0,
        updatedAt: (j['updated_at'] as num?)?.toInt() ?? 0,
        activity: j['activity']?.toString() ?? 'unknown',
        battery: (j['battery'] as num?)?.toInt(),
      );
}

/// A temporary group room.
class EventRoom {
  const EventRoom({
    required this.code,
    required this.name,
    required this.createdBy,
    required this.createdByName,
    required this.createdAt,
    this.joined = false,
  });

  /// Rooms live for one day (a concert evening, a hike, a road trip).
  static const Duration lifetime = Duration(hours: 24);

  final String code;
  final String name;
  final String createdBy;
  final String createdByName;
  final int createdAt;

  /// True when this device is inside the room (shares its pin).
  final bool joined;

  DateTime get expiresAt =>
      DateTime.fromMillisecondsSinceEpoch(createdAt).add(lifetime);
  bool get isLive => DateTime.now().isBefore(expiresAt);

  /// Hours left, for the badge.
  String get leftLabel {
    final left = expiresAt.difference(DateTime.now());
    if (left.isNegative) return 'expired';
    if (left.inHours >= 1) return '${left.inHours}h left';
    return '${left.inMinutes}m left';
  }

  EventRoom copyWith({bool? joined}) => EventRoom(
        code: code,
        name: name,
        createdBy: createdBy,
        createdByName: createdByName,
        createdAt: createdAt,
        joined: joined ?? this.joined,
      );

  Map<String, dynamic> toJson() => {
        'code': code,
        'name': name,
        'created_by': createdBy,
        'created_by_name': createdByName,
        'created_at': createdAt,
        'joined': joined,
      };

  factory EventRoom.fromJson(Map<String, dynamic> j) => EventRoom(
        code: j['code']?.toString() ?? '',
        name: j['name']?.toString() ?? 'Room',
        createdBy: j['created_by']?.toString() ?? '',
        createdByName: j['created_by_name']?.toString() ?? '',
        createdAt: (j['created_at'] as num?)?.toInt() ??
            DateTime.now().millisecondsSinceEpoch,
        joined: j['joined'] as bool? ?? false,
      );

  /// A short, readable room code like HIKE-4821.
  static String makeCode(String name) {
    final word = name
        .toUpperCase()
        .replaceAll(RegExp(r'[^A-Z]'), '')
        .padRight(4, 'X')
        .substring(0, 4);
    final n = Random().nextInt(9000) + 1000;
    return '$word-$n';
  }

  static String encode(List<EventRoom> items) =>
      jsonEncode(items.map((e) => e.toJson()).toList());

  static List<EventRoom> decode(String raw) {
    if (raw.isEmpty) return [];
    try {
      return (jsonDecode(raw) as List<dynamic>)
          .map((e) => EventRoom.fromJson(e as Map<String, dynamic>))
          .where((r) => r.code.isNotEmpty && r.isLive)
          .toList();
    } catch (_) {
      return [];
    }
  }
}
