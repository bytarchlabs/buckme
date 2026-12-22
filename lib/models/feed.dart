// Home feed moments: the Instagram-style stream that mixes the user's own
// savings activity with what friends share over the peer network.
//
// A moment is a read-only snapshot derived from AppData (see FeedService).
// It carries everything the feed card and profile grid need to render
// without touching the source models again.

/// What kind of moment a feed card shows.
enum FeedKind {
  story,
  post,
  saving,
  goal,
  streak,
  noSpend,
  deal,
  price,
  errand,
  carpool,
  pool,
  split,
  souSou,
  meetup,
  community,
  help,
}

/// One item in the home feed.
class FeedMoment {
  const FeedMoment({
    required this.id,
    required this.kind,
    required this.createdAt,
    required this.title,
    this.body = '',
    this.authorPeerId = '',
    this.authorName = '',
    this.authorHandle = '',
    this.place = '',
    this.imageBase64,
    this.amount,
    this.badge = '',
    this.route,
    this.routeArgs,
    this.mine = false,
    this.storyKey = '',
    this.localOnly = false,
    this.lat,
    this.lng,
    this.postId = '',
    this.storyId = '',
  });

  /// Stable id used for cheer tracking.
  final String id;
  final FeedKind kind;

  /// When the moment happened (ms since epoch).
  final int createdAt;

  /// Short headline, e.g. the deal title or "Saved \$25".
  final String title;

  /// Supporting line of text.
  final String body;

  /// Peer id of the friend who shared it (empty for local-only moments).
  final String authorPeerId;

  /// Display name of whoever shared it.
  final String authorName;

  /// Handle without the leading @, when known.
  final String authorHandle;

  /// Place / store / destination label.
  final String place;

  /// Small JPEG for story and public post moments.
  final String? imageBase64;

  /// Amount in dollars for money moments.
  final double? amount;

  /// Highlight chip text, e.g. "+$25.00", "12% off", "2 seats left".
  final String badge;

  /// Named route opened when the card is tapped.
  final String? route;

  /// Optional argument passed to [route].
  final Object? routeArgs;

  /// True when the moment was created on this phone.
  final bool mine;

  /// Story group key ("me" or the author's peer id / name) for stories.
  final String storyKey;

  /// True for stories saved on this phone only (never shared over peers).
  final bool localOnly;

  /// Coordinates of the place a story or post was shared from, when known.
  final double? lat;
  final double? lng;

  /// Raw post id (posts only), for deep links and the post viewer.
  final String postId;

  /// Raw story id (stories only), for deep links.
  final String storyId;

  bool get hasCoords => lat != null && lng != null;

  DateTime get when => DateTime.fromMillisecondsSinceEpoch(createdAt);

  bool get hasImage => imageBase64 != null && imageBase64!.isNotEmpty;

  /// Money-related moments are shown under the Money filter.
  bool get isMoney => switch (kind) {
        FeedKind.saving ||
        FeedKind.goal ||
        FeedKind.pool ||
        FeedKind.split ||
        FeedKind.souSou ||
        FeedKind.deal ||
        FeedKind.price =>
          true,
        _ => false,
      };

  /// "@handle" when set, otherwise the display name (or "BuckMe").
  String get authorLabel {
    final h = authorHandle.trim();
    if (h.isNotEmpty) return '@$h';
    final n = authorName.trim();
    return n.isEmpty ? 'BuckMe' : n;
  }

  String get displayName {
    final n = authorName.trim();
    if (n.isEmpty) return mine ? 'You' : 'Friend';
    return mine ? '$n (you)' : n;
  }

  String get handleLabel {
    final h = authorHandle.trim();
    return h.isEmpty ? '' : '@$h';
  }

  /// "now", "5m", "3h", "2d".
  String get ageLabel {
    final diff = DateTime.now().difference(when);
    if (diff.inSeconds < 60) return 'now';
    if (diff.inMinutes < 60) return '${diff.inMinutes}m';
    if (diff.inHours < 24) return '${diff.inHours}h';
    if (diff.inDays < 7) return '${diff.inDays}d';
    return '${(diff.inDays / 7).floor()}w';
  }
}
