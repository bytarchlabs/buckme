// Live presence of a friend: online state, what they're doing and their
// battery. Presence is ephemeral (never persisted): it is rebuilt from the
// peer connections every time the app runs.

/// What a friend is doing, inferred automatically from GPS speed.
enum FriendActivity { unknown, stationary, walking, biking, driving }

/// Live status of one friend, updated by the peer network.
class FriendPresence {
  const FriendPresence({
    required this.peerId,
    this.online = false,
    this.activity = FriendActivity.unknown,
    this.battery,
    this.charging = false,
    this.noSpendStreak = 0,
    this.availability = '',
    this.updatedAt,
  });

  final String peerId;
  final bool online;
  final FriendActivity activity;

  /// Battery percentage 0-100, or null when unknown.
  final int? battery;
  final bool charging;

  /// Consecutive no-spend days the friend's ledger currently shows.
  final int noSpendStreak;

  /// What the friend says they're doing right now (empty = none set).
  final String availability;

  final DateTime? updatedAt;

  FriendPresence copyWith({
    bool? online,
    FriendActivity? activity,
    int? battery,
    bool? charging,
    int? noSpendStreak,
    String? availability,
  }) =>
      FriendPresence(
        peerId: peerId,
        online: online ?? this.online,
        activity: activity ?? this.activity,
        battery: battery ?? this.battery,
        charging: charging ?? this.charging,
        noSpendStreak: noSpendStreak ?? this.noSpendStreak,
        availability: availability ?? this.availability,
        updatedAt: DateTime.now(),
      );

  /// Activity from a GPS speed in metres per second.
  static FriendActivity activityForSpeed(double? metersPerSecond) {
    if (metersPerSecond == null || metersPerSecond < 0.3) {
      return FriendActivity.stationary;
    }
    if (metersPerSecond < 2.0) return FriendActivity.walking;
    if (metersPerSecond < 7.0) return FriendActivity.biking;
    return FriendActivity.driving;
  }

  static String label(FriendActivity a) => switch (a) {
        FriendActivity.unknown => 'Unknown',
        FriendActivity.stationary => 'Stationary',
        FriendActivity.walking => 'Walking',
        FriendActivity.biking => 'Biking',
        FriendActivity.driving => 'Driving',
      };
}
