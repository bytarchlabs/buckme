// A temporary meetup pin shared between friends.
//
// One friend drops a pin on the map (a venue, a corner, an address) and every
// connected friend receives it over the peer network. Each phone then works
// out its own distance and ETA locally and shares that back, so the group sees
// who is close and who is still on the way. Pins expire on their own.

import 'dart:convert';

/// A meetup destination shared with friends.
class MeetupPin {
  const MeetupPin({
    required this.id,
    required this.label,
    required this.lat,
    required this.lng,
    required this.createdBy,
    required this.createdByName,
    required this.createdAt,
  });

  /// How long a meetup pin stays active.
  static const Duration lifetime = Duration(hours: 12);

  final String id;
  final String label;
  final double lat;
  final double lng;

  /// Peer id (and display name) of whoever dropped the pin.
  final String createdBy;
  final String createdByName;
  final int createdAt;

  DateTime get expiresAt =>
      DateTime.fromMillisecondsSinceEpoch(createdAt).add(lifetime);

  bool get isLive => DateTime.now().isBefore(expiresAt);

  String get etaKey => id;

  Map<String, dynamic> toJson() => {
        'id': id,
        'label': label,
        'lat': lat,
        'lng': lng,
        'created_by': createdBy,
        'created_by_name': createdByName,
        'created_at': createdAt,
      };

  factory MeetupPin.fromJson(Map<String, dynamic> j) => MeetupPin(
        id: j['id']?.toString() ?? '',
        label: j['label']?.toString() ?? 'Meetup',
        lat: (j['lat'] as num?)?.toDouble() ?? 0,
        lng: (j['lng'] as num?)?.toDouble() ?? 0,
        createdBy: j['created_by']?.toString() ?? '',
        createdByName: j['created_by_name']?.toString() ?? '',
        createdAt: (j['created_at'] as num?)?.toInt() ??
            DateTime.now().millisecondsSinceEpoch,
      );

  static String? encode(MeetupPin? pin) => pin == null ? null : jsonEncode(pin.toJson());

  static MeetupPin? decode(String raw) {
    if (raw.isEmpty) return null;
    try {
      return MeetupPin.fromJson(jsonDecode(raw) as Map<String, dynamic>);
    } catch (_) {
      return null;
    }
  }
}

/// One friend's distance and ETA to the active meetup pin.
class MeetupEta {  const MeetupEta({
    required this.pinId,
    required this.peerId,
    required this.name,
    required this.distanceMeters,
    required this.driveMinutes,
    required this.updatedAt,
  });

  final String pinId;
  final String peerId;
  final String name;
  final double distanceMeters;
  final int driveMinutes;
  final int updatedAt;

  /// Walking estimate at ~5 km/h on the straight-line distance.
  int get walkMinutes => (distanceMeters / 1000 * 12).round().clamp(1, 9999).toInt();

  Map<String, dynamic> toJson() => {
        'pin_id': pinId,
        'peer_id': peerId,
        'name': name,
        'distance_m': distanceMeters,
        'drive_min': driveMinutes,
        'updated_at': updatedAt,
      };

  factory MeetupEta.fromJson(Map<String, dynamic> j) => MeetupEta(
        pinId: j['pin_id']?.toString() ?? '',
        peerId: j['peer_id']?.toString() ?? '',
        name: j['name']?.toString() ?? 'Friend',
        distanceMeters: (j['distance_m'] as num?)?.toDouble() ?? 0,
        driveMinutes: (j['drive_min'] as num?)?.toInt() ?? 0,
        updatedAt: (j['updated_at'] as num?)?.toInt() ??
            DateTime.now().millisecondsSinceEpoch,
      );
}

/// A one-time "I arrived / I left" event around the meetup pin.
///
/// Each phone watches its own distance to the pin: crossing inside the radius
/// fires ARRIVED once, leaving it fires LEFT once. The events are relayed to
/// friends and kept for the meetup's history.
class MeetupEvent {
  const MeetupEvent({
    required this.pinId,
    required this.peerId,
    required this.name,
    required this.arrived,
    required this.at,
  });

  /// Radius around the pin that counts as "arrived".
  static const double radiusMeters = 100;

  final String pinId;
  final String peerId;
  final String name;

  /// True = ARRIVED, false = LEFT.
  final bool arrived;
  final int at;

  Map<String, dynamic> toJson() => {
        'pin_id': pinId,
        'peer_id': peerId,
        'name': name,
        'arrived': arrived,
        'at': at,
      };

  factory MeetupEvent.fromJson(Map<String, dynamic> j) => MeetupEvent(
        pinId: j['pin_id']?.toString() ?? '',
        peerId: j['peer_id']?.toString() ?? '',
        name: j['name']?.toString() ?? 'Friend',
        arrived: j['arrived'] as bool? ?? false,
        at: (j['at'] as num?)?.toInt() ??
            DateTime.now().millisecondsSinceEpoch,
      );
}
