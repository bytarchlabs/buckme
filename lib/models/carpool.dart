// Carpool radar: friends driving somewhere post their empty seats, and
// friends heading the same way can claim one.
//
// A ride has a driver, where it leaves from, where it's going, how many seats
// are free and when it leaves. Rides sync over the peer network (and gossip
// relay for offline friends), show as pins on the map and vanish after 8
// hours. Seats are claimed/released by updating the ride, newest update wins.

import 'dart:convert';

/// One friend riding along.
class CarpoolRider {
  const CarpoolRider({
    required this.peerId,
    required this.name,
    required this.at,
  });

  final String peerId;
  final String name;

  /// When the seat was claimed (ms since epoch).
  final int at;

  Map<String, dynamic> toJson() => {'peer_id': peerId, 'name': name, 'at': at};

  factory CarpoolRider.fromJson(Map<String, dynamic> j) => CarpoolRider(
        peerId: j['peer_id']?.toString() ?? '',
        name: j['name']?.toString() ?? 'Friend',
        at: (j['at'] as num?)?.toInt() ?? 0,
      );
}

/// A seat offer on the carpool radar.
class CarpoolRide {
  const CarpoolRide({
    required this.id,
    required this.driverPeer,
    required this.driverName,
    required this.fromLabel,
    this.fromLat,
    this.fromLng,
    required this.toLabel,
    this.toLat,
    this.toLng,
    this.departAt,
    required this.seats,
    this.note = '',
    required this.createdAt,
    required this.updatedAt,
    this.riders = const [],
  });

  /// How long a ride stays on the radar.
  static const Duration lifetime = Duration(hours: 8);

  final String id;

  /// Peer id (and display name) of the driver.
  final String driverPeer;
  final String driverName;

  /// Pickup description and optional map pin.
  final String fromLabel;
  final double? fromLat;
  final double? fromLng;

  /// Destination description and optional map pin.
  final String toLabel;
  final double? toLat;
  final double? toLng;

  /// Departure time (ms since epoch); null means flexible.
  final int? departAt;

  /// Seats offered (not counting the driver).
  final int seats;

  final String note;
  final int createdAt;

  /// Last change time; newer updates win when syncing seats.
  final int updatedAt;

  final List<CarpoolRider> riders;

  bool get hasFromPin => fromLat != null && fromLng != null;
  bool get hasToPin => toLat != null && toLng != null;

  int get taken => riders.length;
  int get seatsLeft => seats - riders.length < 0 ? 0 : seats - riders.length;
  bool get isFull => riders.length >= seats;
  bool hasRider(String peerId) => riders.any((r) => r.peerId == peerId);

  DateTime get expiresAt =>
      DateTime.fromMillisecondsSinceEpoch(createdAt).add(lifetime);

  bool get isLive => DateTime.now().isBefore(expiresAt);

  /// "5h left" / "42m left".
  String get leftLabel {
    final left = expiresAt.difference(DateTime.now());
    if (left.isNegative) return 'expired';
    if (left.inHours >= 1) return '${left.inHours}h left';
    return '${left.inMinutes}m left';
  }

  /// "Leaving now", "Leaves in 20m", "Leaves 6:30 PM" or "Flexible".
  String get departLabel {
    final d = departAt;
    if (d == null) return 'Flexible timing';
    final diff = d - DateTime.now().millisecondsSinceEpoch;
    if (diff <= 0) return 'Leaving now';
    if (diff < 3600000) return 'Leaves in ${(diff / 60000).ceil()}m';
    final t = DateTime.fromMillisecondsSinceEpoch(d);
    final h = t.hour % 12 == 0 ? 12 : t.hour % 12;
    final m = t.minute.toString().padLeft(2, '0');
    return 'Leaves $h:$m ${t.hour < 12 ? 'AM' : 'PM'}';
  }

  CarpoolRide copyWith({
    int? seats,
    String? note,
    int? updatedAt,
    List<CarpoolRider>? riders,
  }) =>
      CarpoolRide(
        id: id,
        driverPeer: driverPeer,
        driverName: driverName,
        fromLabel: fromLabel,
        fromLat: fromLat,
        fromLng: fromLng,
        toLabel: toLabel,
        toLat: toLat,
        toLng: toLng,
        departAt: departAt,
        seats: seats ?? this.seats,
        note: note ?? this.note,
        createdAt: createdAt,
        updatedAt: updatedAt ?? this.updatedAt,
        riders: riders ?? this.riders,
      );

  Map<String, dynamic> toJson() => {
        'id': id,
        'driver_peer': driverPeer,
        'driver_name': driverName,
        'from_label': fromLabel,
        if (fromLat != null) 'from_lat': fromLat,
        if (fromLng != null) 'from_lng': fromLng,
        'to_label': toLabel,
        if (toLat != null) 'to_lat': toLat,
        if (toLng != null) 'to_lng': toLng,
        if (departAt != null) 'depart_at': departAt,
        'seats': seats,
        if (note.isNotEmpty) 'note': note,
        'created_at': createdAt,
        'updated_at': updatedAt,
        if (riders.isNotEmpty)
          'riders': riders.map((r) => r.toJson()).toList(),
      };

  factory CarpoolRide.fromJson(Map<String, dynamic> j) {
    final rawRiders = j['riders'];
    final riders = <CarpoolRider>[];
    if (rawRiders is List) {
      for (final r in rawRiders) {
        if (r is Map) {
          final rider =
              CarpoolRider.fromJson(Map<String, dynamic>.from(r));
          if (rider.peerId.isNotEmpty) riders.add(rider);
        }
      }
    }
    final createdAt =
        (j['created_at'] as num?)?.toInt() ?? DateTime.now().millisecondsSinceEpoch;
    return CarpoolRide(
      id: j['id']?.toString() ?? '',
      driverPeer: j['driver_peer']?.toString() ?? '',
      driverName: j['driver_name']?.toString() ?? 'Friend',
      fromLabel: j['from_label']?.toString() ?? '',
      fromLat: (j['from_lat'] as num?)?.toDouble(),
      fromLng: (j['from_lng'] as num?)?.toDouble(),
      toLabel: j['to_label']?.toString() ?? '',
      toLat: (j['to_lat'] as num?)?.toDouble(),
      toLng: (j['to_lng'] as num?)?.toDouble(),
      departAt: (j['depart_at'] as num?)?.toInt(),
      seats: (j['seats'] as num?)?.toInt() ?? 0,
      note: j['note']?.toString() ?? '',
      createdAt: createdAt,
      updatedAt: (j['updated_at'] as num?)?.toInt() ?? createdAt,
      riders: riders,
    );
  }

  static String encode(List<CarpoolRide> items) =>
      jsonEncode(items.map((e) => e.toJson()).toList());

  static List<CarpoolRide> decode(String raw) {
    if (raw.isEmpty) return [];
    try {
      return (jsonDecode(raw) as List<dynamic>)
          .map((e) => CarpoolRide.fromJson(e as Map<String, dynamic>))
          .where((c) =>
              c.id.isNotEmpty &&
              c.driverPeer.isNotEmpty &&
              c.fromLabel.trim().isNotEmpty &&
              c.toLabel.trim().isNotEmpty &&
              c.seats > 0 &&
              c.isLive)
          .toList();
    } catch (_) {
      return [];
    }
  }
}
