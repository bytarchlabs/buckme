// Errand pings: a friend asks the group for a hand with a small errand
// ("pick up bread at the corner shop", "drop a parcel at the courier").
//
// The request is shared with every friend as a ping; whoever is free taps
// "I'll do it", and the creator or runner marks it done. Errands can carry a
// map pin, expire on their own and travel over the peer network and the
// gossip relay for friends who are offline.

import 'dart:convert';

/// Where an errand is in its short life.
enum ErrandStatus { open, accepted, done }

/// One errand ping shared between friends.
class Errand {
  const Errand({
    required this.id,
    required this.title,
    this.place = '',
    this.lat,
    this.lng,
    this.reward = 0,
    this.note = '',
    required this.createdBy,
    required this.createdByName,
    required this.createdAt,
    required this.updatedAt,
    this.status = ErrandStatus.open,
    this.acceptedBy,
    this.acceptedByName,
    this.doneAt,
  });

  /// How long a ping stays active.
  static const Duration lifetime = Duration(hours: 24);

  final String id;

  /// What needs doing, e.g. "Pick up bread".
  final String title;

  /// Where, e.g. "Corner shop on 5th".
  final String place;

  /// Optional map pin for the place.
  final double? lat;
  final double? lng;

  /// Optional thank-you money offered, 0 when none.
  final double reward;

  final String note;

  /// Peer id (and display name) of whoever asked.
  final String createdBy;
  final String createdByName;
  final int createdAt;

  /// Last change (status / runner) time; newer updates win when syncing.
  final int updatedAt;

  final ErrandStatus status;

  /// Who took the errand, when accepted.
  final String? acceptedBy;
  final String? acceptedByName;
  final int? doneAt;

  bool get hasPin => lat != null && lng != null;

  DateTime get expiresAt =>
      DateTime.fromMillisecondsSinceEpoch(createdAt).add(lifetime);

  bool get isLive => DateTime.now().isBefore(expiresAt);

  bool get isOpen => status == ErrandStatus.open;

  /// "5h left" / "42m left".
  String get leftLabel {
    final left = expiresAt.difference(DateTime.now());
    if (left.isNegative) return 'expired';
    if (left.inHours >= 1) return '${left.inHours}h left';
    return '${left.inMinutes}m left';
  }

  Errand copyWith({
    String? title,
    String? place,
    double? lat,
    double? lng,
    double? reward,
    String? note,
    int? updatedAt,
    ErrandStatus? status,
    String? acceptedBy,
    String? acceptedByName,
    bool clearAccepted = false,
    int? doneAt,
    bool clearDone = false,
  }) =>
      Errand(
        id: id,
        title: title ?? this.title,
        place: place ?? this.place,
        lat: lat ?? this.lat,
        lng: lng ?? this.lng,
        reward: reward ?? this.reward,
        note: note ?? this.note,
        createdBy: createdBy,
        createdByName: createdByName,
        createdAt: createdAt,
        updatedAt: updatedAt ?? this.updatedAt,
        status: status ?? this.status,
        acceptedBy: clearAccepted ? null : (acceptedBy ?? this.acceptedBy),
        acceptedByName:
            clearAccepted ? null : (acceptedByName ?? this.acceptedByName),
        doneAt: clearDone ? null : (doneAt ?? this.doneAt),
      );

  Map<String, dynamic> toJson() => {
        'id': id,
        'title': title,
        if (place.isNotEmpty) 'place': place,
        if (lat != null) 'lat': lat,
        if (lng != null) 'lng': lng,
        if (reward > 0) 'reward': reward,
        if (note.isNotEmpty) 'note': note,
        'created_by': createdBy,
        'created_by_name': createdByName,
        'created_at': createdAt,
        'updated_at': updatedAt,
        'status': status.name,
        if (acceptedBy != null) 'accepted_by': acceptedBy,
        if (acceptedByName != null) 'accepted_by_name': acceptedByName,
        if (doneAt != null) 'done_at': doneAt,
      };

  factory Errand.fromJson(Map<String, dynamic> j) {
    var status = ErrandStatus.open;
    final raw = j['status']?.toString();
    for (final s in ErrandStatus.values) {
      if (s.name == raw) status = s;
    }
    final createdAt =
        (j['created_at'] as num?)?.toInt() ?? DateTime.now().millisecondsSinceEpoch;
    return Errand(
      id: j['id']?.toString() ?? '',
      title: j['title']?.toString() ?? '',
      place: j['place']?.toString() ?? '',
      lat: (j['lat'] as num?)?.toDouble(),
      lng: (j['lng'] as num?)?.toDouble(),
      reward: (j['reward'] as num?)?.toDouble() ?? 0,
      note: j['note']?.toString() ?? '',
      createdBy: j['created_by']?.toString() ?? '',
      createdByName: j['created_by_name']?.toString() ?? '',
      createdAt: createdAt,
      updatedAt: (j['updated_at'] as num?)?.toInt() ?? createdAt,
      status: status,
      acceptedBy: j['accepted_by']?.toString(),
      acceptedByName: j['accepted_by_name']?.toString(),
      doneAt: (j['done_at'] as num?)?.toInt(),
    );
  }

  static String encode(List<Errand> items) =>
      jsonEncode(items.map((e) => e.toJson()).toList());

  static List<Errand> decode(String raw) {
    if (raw.isEmpty) return [];
    try {
      return (jsonDecode(raw) as List<dynamic>)
          .map((e) => Errand.fromJson(e as Map<String, dynamic>))
          .where((e) =>
              e.id.isNotEmpty && e.title.trim().isNotEmpty && e.isLive)
          .toList();
    } catch (_) {
      return [];
    }
  }
}
