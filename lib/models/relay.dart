// Gossip relay: social updates hop between friends so someone who was
// offline still receives them.
//
// When friend A posts a story (or drops a meetup pin) while friend C is
// offline, friend B receives it first, caches it and forwards it to C as
// soon as C connects. Each update travels inside an envelope with a unique
// id, so a device that has already seen it never processes or forwards it
// twice (no loops between friends).

import 'dart:convert';

/// One relayed social update.
class RelayEnvelope {
  const RelayEnvelope({
    required this.id,
    required this.origin,
    required this.originName,
    required this.at,
    required this.payload,
    this.hops = 0,
  });

  /// Stop re-broadcasting after this many hops (A → B → C → D).
  static const int maxHops = 4;

  /// Relayed updates expire like the content they carry.
  static const Duration lifetime = Duration(hours: 48);

  /// Unique across the network: origin + creation time + a counter.
  final String id;

  /// Peer id and name of whoever created the update.
  final String origin;
  final String originName;

  /// Creation time (milliseconds since epoch).
  final int at;

  /// How many friends it has hopped through.
  final int hops;

  /// The original wire message (e.g. {'type': 'story', 'story': {...}}).
  final Map<String, dynamic> payload;

  DateTime get createdAt => DateTime.fromMillisecondsSinceEpoch(at);
  bool get isLive => DateTime.now().isBefore(createdAt.add(lifetime));
  bool get canForward => hops < maxHops;

  RelayEnvelope forwarded() => RelayEnvelope(
        id: id,
        origin: origin,
        originName: originName,
        at: at,
        payload: payload,
        hops: hops + 1,
      );

  Map<String, dynamic> toJson() => {
        'id': id,
        'origin': origin,
        'origin_name': originName,
        'at': at,
        'hops': hops,
        'payload': payload,
      };

  factory RelayEnvelope.fromJson(Map<String, dynamic> j) => RelayEnvelope(
        id: j['id']?.toString() ?? '',
        origin: j['origin']?.toString() ?? '',
        originName: j['origin_name']?.toString() ?? 'Friend',
        at: (j['at'] as num?)?.toInt() ??
            DateTime.now().millisecondsSinceEpoch,
        hops: (j['hops'] as num?)?.toInt() ?? 0,
        payload: j['payload'] is Map
            ? Map<String, dynamic>.from(j['payload'] as Map)
            : const {},
      );

  static String encode(List<RelayEnvelope> items) =>
      jsonEncode(items.map((e) => e.toJson()).toList());

  static List<RelayEnvelope> decode(String raw) {
    if (raw.isEmpty) return [];
    try {
      return (jsonDecode(raw) as List<dynamic>)
          .map((e) => RelayEnvelope.fromJson(e as Map<String, dynamic>))
          .where((e) => e.id.isNotEmpty && e.payload.isNotEmpty)
          .toList();
    } catch (_) {
      return [];
    }
  }
}
