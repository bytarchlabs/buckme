// Builds the home feed from the app's own data and what friends share.
//
// The feed is a pure snapshot: nothing is persisted for it, so it always
// reflects the latest balances, stories, deals, pools and so on. Feed moments
// link back into the screens where the user can act on them.

import 'package:buckme_savings/data/app_data.dart';
import 'package:buckme_savings/models/errand.dart';
import 'package:buckme_savings/models/feed.dart';
import 'package:buckme_savings/models/help_request.dart';
import 'package:buckme_savings/models/post.dart';
import 'package:buckme_savings/models/social.dart';
import 'package:buckme_savings/services/friend_service.dart';
import 'package:buckme_savings/services/no_spend_service.dart';

class FeedService {
  FeedService._();

  /// Maximum number of cards in the feed.
  static const int maxMoments = 60;

  /// Maximum number of local savings deposits shown as moments.
  static const int maxDeposits = 12;

  /// Maximum number of price entries shown as moments.
  static const int maxPrices = 8;

  /// Maximum number of public posts mixed into the feed.
  static const int maxPosts = 20;

  static String _fmt(double v) {
    if (v >= 1000) {
      return v.toStringAsFixed(0).replaceAllMapped(
          RegExp(r'(\d{1,3})(?=(\d{3})+(?!\d))'), (m) => '${m[1]},');
    }
    return v.toStringAsFixed(2);
  }

  static String _money(double v) => '\$${_fmt(v)}';

  static String _cleanHandle(String raw) =>
      raw.trim().replaceFirst(RegExp(r'^@+'), '');

  /// Story group key: "me" for our own stories, otherwise the author's peer
  /// id (falling back to their name when an old story has no peer id).
  static String storyGroupKey(Story s) {
    if (s.mine) return 'me';
    final id = s.authorPeerId.trim();
    if (id.isNotEmpty) return id;
    final name = s.author.trim();
    return name.isEmpty ? 'friend' : name;
  }

  /// Live stories grouped by author. Our group comes first; the rest are
  /// ordered by their newest story. Stories within a group run oldest first
  /// so the viewer advances through them in the order they were posted.
  static Map<String, List<Story>> storyGroups() {
    final live = AppData.instance.stories.where((s) => s.isLive).toList();
    final groups = <String, List<Story>>{};
    for (final s in live) {
      groups.putIfAbsent(storyGroupKey(s), () => []).add(s);
    }
    for (final list in groups.values) {
      list.sort((a, b) => a.timestamp.compareTo(b.timestamp));
    }
    final keys = groups.keys.toList()
      ..sort((a, b) {
        if (a == 'me') return -1;
        if (b == 'me') return 1;
        return groups[b]!.last.timestamp.compareTo(groups[a]!.last.timestamp);
      });
    return {for (final k in keys) k: groups[k]!};
  }

  /// Finds a feed moment by the raw post or story id (the id carried in a
  /// buckme://post or buckme://story deep link). Null when the item has
  /// expired or isn't on this phone.
  static FeedMoment? findById(String rawId, {bool story = false}) {
    final id = rawId.trim();
    if (id.isEmpty) return null;
    if (story) {
      for (final s in AppData.instance.stories) {
        if (s.id == id) return momentForStory(s);
      }
      return null;
    }
    for (final p in AppData.instance.posts) {
      if (p.id == id) return momentForPost(p, isMine: p.mine);
    }
    return null;
  }

  /// Feed card for a single story (used by the viewer and deep links).
  static FeedMoment momentForStory(Story s) {
    final data = AppData.instance;
    final handle = s.mine ? _cleanHandle(data.userHandle) : '';
    return FeedMoment(
      id: 'story-${s.id}',
      kind: FeedKind.story,
      createdAt: s.timestamp,
      title: s.placeName.trim().isEmpty ? 'Story' : s.placeName.trim(),
      body: s.caption.trim(),
      authorPeerId: s.authorPeerId,
      authorName: s.mine
          ? (data.userName.trim().isEmpty ? 'You' : data.userName.trim())
          : (s.author.trim().isEmpty ? 'Friend' : s.author.trim()),
      authorHandle: handle,
      place: s.address.trim(),
      imageBase64: s.imageBase64,
      route: '/story-viewer',
      routeArgs: storyGroupKey(s),
      mine: s.mine,
      storyKey: storyGroupKey(s),
      localOnly: s.mine && !s.isPublic,
      lat: s.hasCoords ? s.lat : null,
      lng: s.hasCoords ? s.lng : null,
      storyId: s.id,
    );
  }

  /// Feed card for a single post (used by the post viewer and deep links).
  static FeedMoment momentForPost(Post p, {bool isMine = false}) {
    final data = AppData.instance;
    final rawHandle = _cleanHandle(p.authorHandle);
    final rawName = p.author.trim();
    final placeName = p.placeName.trim();
    final address = p.address.trim();
    final mine = isMine || p.mine;
    final handle = mine ? _cleanHandle(data.userHandle) : rawHandle;
    final name = mine
        ? (data.userName.trim().isEmpty ? 'You' : data.userName.trim())
        : (rawHandle.isNotEmpty
            ? '@$rawHandle'
            : (rawName.isEmpty ? 'BuckMe user' : rawName));
    return FeedMoment(
      id: 'post-${p.id}',
      kind: FeedKind.post,
      createdAt: p.timestamp,
      title: p.text.trim(),
      body: placeName.isNotEmpty && address.isNotEmpty ? address : '',
      authorPeerId: p.authorPeerId,
      authorName: name,
      authorHandle: handle,
      place: placeName.isNotEmpty ? placeName : address,
      imageBase64: p.imageBase64,
      mine: mine,
      lat: p.lat,
      lng: p.lng,
      postId: p.id,
    );
  }

  /// Everything currently worth showing on the home feed, newest first so
  /// posts and stories read from most to least recent.
  static List<FeedMoment> build() {
    final data = AppData.instance;
    final me = FriendService.instance.myPeerId;
    final friendsByPeer = <String, Friend>{};
    for (final f in data.friends) {
      if (f.peerId.isNotEmpty) friendsByPeer.putIfAbsent(f.peerId, () => f);
    }

    bool isMinePeer(String peerId) =>
        peerId.isNotEmpty &&
        (peerId == me ||
            (data.peerId.isNotEmpty && peerId == data.peerId));

    ({String name, String handle, bool mine}) authorFor(
        String peerId, String fallbackName) {
      final fallback = fallbackName.trim();
      final myName = data.userName.trim();
      if (isMinePeer(peerId) ||
          (peerId.isEmpty && (fallback.isEmpty || fallback == myName))) {
        return (
          name: myName.isEmpty ? 'You' : myName,
          handle: _cleanHandle(data.userHandle),
          mine: true,
        );
      }
      if (peerId.isEmpty) {
        return (name: fallback, handle: '', mine: false);
      }
      final f = friendsByPeer[peerId];
      if (f != null) {
        return (
          name: f.name.trim().isEmpty ? 'Friend' : f.name.trim(),
          handle: _cleanHandle(f.username),
          mine: false,
        );
      }
      return (name: fallback.isEmpty ? 'Friend' : fallback, handle: '', mine: false);
    }

    final mineAuthor = (
      name: data.userName.trim().isEmpty ? 'You' : data.userName.trim(),
      handle: _cleanHandle(data.userHandle),
      mine: true,
    );
    final moments = <FeedMoment>[];

    // ---- stories ----
    for (final s in data.stories) {
      if (!s.isLive) continue;
      final author = s.mine
          ? mineAuthor
          : authorFor(s.authorPeerId, s.author);
      final placeLabel = s.address.trim().isNotEmpty
          ? s.address.trim()
          : switch (s.place) {
              StoryPlace.atm => 'ATM',
              StoryPlace.terminal => 'Bus terminal',
              StoryPlace.other => 'Story',
            };
      moments.add(FeedMoment(
        id: 'story-${s.id}',
        kind: FeedKind.story,
        createdAt: s.timestamp,
        title: s.placeName.trim().isEmpty ? 'Story' : s.placeName.trim(),
        body: s.caption.trim(),
        authorPeerId: s.mine ? me : s.authorPeerId,
        authorName: author.name,
        authorHandle: author.handle,
        place: placeLabel,
        imageBase64: s.imageBase64,
        badge: '',
        route: '/story-viewer',
        routeArgs: storyGroupKey(s),
        mine: s.mine || author.mine,
        storyKey: storyGroupKey(s),
        localOnly: s.mine && !s.isPublic,
        lat: s.hasCoords ? s.lat : null,
        lng: s.hasCoords ? s.lng : null,
        storyId: s.id,
      ));
    }

    // ---- public posts (24h, no friendship needed) ----
    final posts = data.posts.toList()
      ..sort((a, b) => b.timestamp.compareTo(a.timestamp));
    for (final p in posts.take(maxPosts)) {
      if (!p.isLive) continue;
      final rawName = p.author.trim();
      final isMine = p.mine || isMinePeer(p.authorPeerId);
      final rawHandle = _cleanHandle(p.authorHandle);
      final author = isMine
          ? mineAuthor
          : (
              // The username identifies the card holder, so prefer it over
              // a display name on public posts.
              name: rawHandle.isNotEmpty
                  ? '@$rawHandle'
                  : (rawName.isEmpty ? 'BuckMe user' : rawName),
              handle: rawHandle,
              mine: false,
            );
      final placeName = p.placeName.trim();
      final address = p.address.trim();
      final placeLabel = placeName.isNotEmpty
          ? placeName
          : address;
      final postBody =
          placeName.isNotEmpty && address.isNotEmpty ? address : '';
      moments.add(FeedMoment(
        id: 'post-${p.id}',
        kind: FeedKind.post,
        createdAt: p.timestamp,
        title: p.text.trim(),
        body: postBody,
        authorPeerId: isMine ? me : p.authorPeerId,
        authorName: author.name,
        authorHandle: author.handle,
        place: placeLabel,
        imageBase64: p.imageBase64,
        mine: isMine,
        lat: p.lat,
        lng: p.lng,
        postId: p.id,
      ));
    }

    // ---- savings deposits from the ledger ----
    final deposits = data.transactions
        .where((t) => t.positive && t.category == 'savings')
        .toList()
      ..sort((a, b) => b.epochMs().compareTo(a.epochMs()));
    for (final tx in deposits.take(maxDeposits)) {
      final amount = tx.amount.abs();
      final title = tx.title.trim().isEmpty ? 'Savings deposit' : tx.title.trim();
      moments.add(FeedMoment(
        id: 'tx-${tx.epochMs()}-${amount.toStringAsFixed(2)}-${title.hashCode}',
        kind: FeedKind.saving,
        createdAt: tx.epochMs(),
        title: title,
        body: 'Added to Family Savings',
        authorPeerId: me,
        authorName: mineAuthor.name,
        authorHandle: mineAuthor.handle,
        place: tx.date,
        amount: amount,
        badge: '+${_money(amount)}',
        route: '/extension',
        routeArgs: 'com.example.savings',
        mine: true,
      ));
    }

    // ---- savings goal progress ----
    if (data.savingsGoal > 0 && data.savingsBalance > 0) {
      final pct = ((data.savingsBalance / data.savingsGoal) * 100)
          .clamp(0, 100)
          .round();
      final reached = data.savingsBalance >= data.savingsGoal;
      final latestSave = deposits.isEmpty ? null : deposits.first.epochMs();
      moments.add(FeedMoment(
        id: 'goal',
        kind: FeedKind.goal,
        createdAt: latestSave ?? DateTime.now().millisecondsSinceEpoch,
        title: reached
            ? 'Savings goal reached!'
            : 'Savings goal $pct% there',
        body: '${_money(data.savingsBalance)} of '
            '${_money(data.savingsGoal)} saved',
        authorPeerId: me,
        authorName: mineAuthor.name,
        authorHandle: mineAuthor.handle,
        place: 'Family Savings',
        amount: data.savingsBalance,
        badge: '$pct%',
        route: '/extension',
        routeArgs: 'com.example.savings',
        mine: true,
      ));
    }

    // ---- saving streak ----
    if (data.streakDays > 0) {
      DateTime when = DateTime.now();
      final parts = data.lastSaveDay.split('-');
      if (parts.length == 3) {
        final y = int.tryParse(parts[0]);
        final m = int.tryParse(parts[1]);
        final d = int.tryParse(parts[2]);
        if (y != null && m != null && d != null) {
          when = DateTime(y, m, d);
        }
      }
      moments.add(FeedMoment(
        id: 'streak',
        kind: FeedKind.streak,
        createdAt: when.millisecondsSinceEpoch,
        title: '${data.streakDays}-day saving streak',
        body: 'You saved every day. Keep it going!',
        authorPeerId: me,
        authorName: mineAuthor.name,
        authorHandle: mineAuthor.handle,
        place: 'Family Savings',
        badge: '${data.streakDays}d',
        route: '/extension',
        routeArgs: 'com.example.savings',
        mine: true,
      ));
    }

    // ---- no-spend streak ----
    final noSpend = NoSpendService.instance.stats;
    if (noSpend.currentStreak > 0) {
      final n = noSpend.currentStreak;
      moments.add(FeedMoment(
        id: 'no-spend',
        kind: FeedKind.noSpend,
        createdAt: noSpend.today.millisecondsSinceEpoch,
        title: '$n-day no-spend streak',
        body: noSpend.hasTodaySpend
            ? 'Spending is logged today - start fresh tomorrow'
            : 'No spending logged today. Keep it up!',
        authorPeerId: me,
        authorName: mineAuthor.name,
        authorHandle: mineAuthor.handle,
        place: 'No-spend streak',
        badge: '${n}d',
        route: '/extension',
        routeArgs: 'com.example.no_spend',
        mine: true,
      ));
    }

    // ---- deals shared with friends ----
    for (final deal in data.deals) {
      if (!deal.isLive) continue;
      final author = authorFor(deal.createdBy, deal.createdByName);
      final discount = deal.discountPercent;
      final bodyBits = <String>[
        if (deal.store.trim().isNotEmpty) deal.store.trim(),
        if (deal.note.trim().isNotEmpty) deal.note.trim(),
      ];
      moments.add(FeedMoment(
        id: 'deal-${deal.id}',
        kind: FeedKind.deal,
        createdAt: deal.createdAt,
        title: deal.title.trim().isEmpty ? 'Good deal' : deal.title.trim(),
        body: bodyBits.join(' · '),
        authorPeerId: deal.createdBy,
        authorName: author.name,
        authorHandle: author.handle,
        place: deal.store.trim(),
        amount: deal.price,
        badge: discount != null ? '$discount% off' : _money(deal.price),
        route: '/atm',
        mine: author.mine,
      ));
    }

    // ---- crowd price book ----
    final prices = data.prices.toList()
      ..sort((a, b) => b.updatedAt.compareTo(a.updatedAt));
    for (final p in prices.take(maxPrices)) {
      final author = authorFor(p.createdBy, p.createdByName);
      final bodyBits = <String>[
        if (p.store.trim().isNotEmpty) p.store.trim(),
        if (p.size.trim().isNotEmpty) p.size.trim(),
        if (p.note.trim().isNotEmpty) p.note.trim(),
      ];
      moments.add(FeedMoment(
        id: 'price-${p.id}',
        kind: FeedKind.price,
        createdAt: p.updatedAt,
        title: '${p.item.trim().isEmpty ? 'Item' : p.item.trim()} '
            'for ${_money(p.price)}',
        body: bodyBits.join(' · '),
        authorPeerId: p.createdBy,
        authorName: author.name,
        authorHandle: author.handle,
        place: p.store.trim(),
        amount: p.price,
        badge: _money(p.price),
        route: '/extension',
        routeArgs: 'com.example.price_compare',
        mine: author.mine,
      ));
    }

    // ---- errand pings ----
    for (final e in data.errands) {
      if (!e.isLive) continue;
      final author = authorFor(e.createdBy, e.createdByName);
      final statusText = switch (e.status) {
        ErrandStatus.open => e.reward > 0
            ? 'Open - thanks ${_money(e.reward)}'
            : 'Open - needs a hand',
        ErrandStatus.accepted => '${e.acceptedByName ?? 'A friend'} is on it',
        ErrandStatus.done => 'Done',
      };
      final badge = switch (e.status) {
        ErrandStatus.open => e.reward > 0 ? _money(e.reward) : 'Open',
        ErrandStatus.accepted => 'On it',
        ErrandStatus.done => 'Done',
      };
      final bodyBits = <String>[
        if (e.place.trim().isNotEmpty) e.place.trim(),
        statusText,
        if (e.note.trim().isNotEmpty) e.note.trim(),
      ];
      moments.add(FeedMoment(
        id: 'errand-${e.id}',
        kind: FeedKind.errand,
        createdAt: e.createdAt,
        title: e.title.trim().isEmpty ? 'Errand' : e.title.trim(),
        body: bodyBits.join(' · '),
        authorPeerId: e.createdBy,
        authorName: author.name,
        authorHandle: author.handle,
        place: e.place.trim(),
        amount: e.reward > 0 ? e.reward : null,
        badge: badge,
        route: '/extension',
        routeArgs: 'com.example.errands',
        mine: author.mine,
      ));
    }

    // ---- help requests ----
    for (final r in FriendService.instance.helpRequestsNow) {
      final author = authorFor(r.createdBy, r.createdByName);
      final statusText = switch (r.status) {
        HelpStatus.open => 'Needs help',
        HelpStatus.offered =>
          '${r.offeredByName ?? 'A friend'} offered to help',
        HelpStatus.done => 'Done',
      };
      moments.add(FeedMoment(
        id: 'help-${r.id}',
        kind: FeedKind.help,
        createdAt: r.createdAt,
        title: r.title.trim().isEmpty ? 'Needs a hand' : r.title.trim(),
        body: [
          statusText,
          if (r.detail.trim().isNotEmpty) r.detail.trim(),
        ].join(' · '),
        authorPeerId: r.createdBy,
        authorName: author.name,
        authorHandle: author.handle,
        badge: switch (r.status) {
          HelpStatus.open => r.kindLabel,
          HelpStatus.offered => 'Help offered',
          HelpStatus.done => 'Done',
        },
        route: '/extension',
        routeArgs: 'com.example.help',
        mine: author.mine,
      ));
    }

    // ---- community posts ----
    for (final p in FriendService.instance.communityPostsNow) {
      final author = authorFor(p.authorPeerId, p.authorName);
      moments.add(FeedMoment(
        id: 'community-${p.id}',
        kind: FeedKind.community,
        createdAt: p.createdAt,
        title: p.announcement ? 'Community announcement' : 'Community post',
        body: p.text,
        authorPeerId: p.authorPeerId,
        authorName: author.name,
        authorHandle: author.handle,
        badge: p.announcement ? 'Announcement' : '',
        route: '/extension',
        routeArgs: 'com.example.community',
        mine: author.mine,
      ));
    }

    // ---- carpool seats ----
    for (final ride in data.carpools) {
      if (!ride.isLive) continue;
      final author = authorFor(ride.driverPeer, ride.driverName);
      final seats = ride.seatsLeft;
      final bodyBits = <String>[
        if (ride.fromLabel.trim().isNotEmpty) 'From ${ride.fromLabel.trim()}',
        if (ride.note.trim().isNotEmpty) ride.note.trim(),
      ];
      moments.add(FeedMoment(
        id: 'carpool-${ride.id}',
        kind: FeedKind.carpool,
        createdAt: ride.createdAt,
        title: '${ride.driverName.trim().isEmpty ? 'A friend' : ride.driverName.trim()} '
            'is driving to ${ride.toLabel.trim().isEmpty ? 'somewhere' : ride.toLabel.trim()}',
        body: bodyBits.join(' · '),
        authorPeerId: ride.driverPeer,
        authorName: author.name,
        authorHandle: author.handle,
        place: ride.toLabel.trim(),
        badge: ride.isFull
            ? 'Full'
            : '$seats seat${seats == 1 ? '' : 's'} left',
        route: '/extension',
        routeArgs: 'com.example.carpool',
        mine: author.mine,
      ));
    }

    // ---- bulk-buy pools ----
    for (final pool in data.pools) {
      if (!pool.isLive) continue;
      final author = authorFor(pool.createdBy, pool.createdByName);
      final bodyBits = <String>[
        if (pool.store.trim().isNotEmpty) pool.store.trim(),
        '${pool.totalQty}/${pool.targetQty} ${pool.unit}s claimed',
        if (pool.note.trim().isNotEmpty) pool.note.trim(),
      ];
      moments.add(FeedMoment(
        id: 'pool-${pool.id}',
        kind: FeedKind.pool,
        createdAt: pool.createdAt,
        title: pool.title.trim().isEmpty ? 'Bulk pool' : pool.title.trim(),
        body: bodyBits.join(' · '),
        authorPeerId: pool.createdBy,
        authorName: author.name,
        authorHandle: author.handle,
        place: pool.store.trim(),
        amount: pool.unitPrice,
        badge: pool.closed
            ? 'Ordered'
            : '${_money(pool.unitPrice)}/${pool.unit}',
        route: '/extension',
        routeArgs: 'com.example.bulk_pool',
        mine: author.mine,
      ));
    }

    // ---- receipt splits ----
    for (final split in data.splits) {
      if (!split.isLive) continue;
      final author = authorFor(split.createdBy, split.createdByName);
      final String badge;
      if (split.allPaid) {
        badge = 'Settled';
      } else if (split.friendsTotal > 0) {
        badge = '${_money(split.outstandingTotal)} left';
      } else {
        badge = _money(split.total);
      }
      final bodyBits = <String>[
        'Split ${_money(split.total)} with '
            '${split.friendCount} friend${split.friendCount == 1 ? '' : 's'}',
        if (split.note.trim().isNotEmpty) split.note.trim(),
      ];
      moments.add(FeedMoment(
        id: 'split-${split.id}',
        kind: FeedKind.split,
        createdAt: split.createdAt,
        title: split.title,
        body: bodyBits.join(' · '),
        authorPeerId: split.createdBy,
        authorName: author.name,
        authorHandle: author.handle,
        place: '${split.paidCount}/${split.friendCount} paid',
        amount: split.total,
        badge: badge,
        route: '/extension',
        routeArgs: 'com.example.receipt_split',
        mine: author.mine,
      ));
    }

    // ---- sou-sou payouts ----
    for (final club in data.souSous) {
      final payouts = club.payouts.reversed.take(3).toList();
      for (final payout in payouts) {
        moments.add(FeedMoment(
          id: 'sousou-${club.id}-${payout.round}',
          kind: FeedKind.souSou,
          createdAt: payout.at,
          title: '${payout.memberName.trim().isEmpty ? 'A member' : payout.memberName.trim()} '
              'took the pot',
          body: '${club.name} · Round ${payout.round + 1}',
          authorPeerId: me,
          authorName: mineAuthor.name,
          authorHandle: mineAuthor.handle,
          place: club.name,
          amount: payout.amount,
          badge: _money(payout.amount),
          route: '/extension',
          routeArgs: 'com.example.sou_sou',
          mine: true,
        ));
      }
    }

    // ---- meetup pin ----
    final pin = data.meetup;
    if (pin != null && pin.isLive) {
      final author = authorFor(pin.createdBy, pin.createdByName);
      final left = pin.expiresAt.difference(DateTime.now());
      final leftLabel = left.inHours >= 1
          ? '${left.inHours}h left'
          : '${left.inMinutes < 0 ? 0 : left.inMinutes}m left';
      moments.add(FeedMoment(
        id: 'meetup-${pin.id}',
        kind: FeedKind.meetup,
        createdAt: pin.createdAt,
        title: 'Meetup: ${pin.label.trim().isEmpty ? 'on the map' : pin.label.trim()}',
        body: 'Friends are heading there · $leftLabel',
        authorPeerId: pin.createdBy,
        authorName: author.name,
        authorHandle: author.handle,
        place: pin.label.trim(),
        badge: leftLabel,
        route: '/atm',
        mine: author.mine,
      ));
    }

    moments.sort((a, b) {
      final byTime = b.createdAt.compareTo(a.createdAt);
      if (byTime != 0) return byTime;
      return a.id.compareTo(b.id);
    });
    if (moments.length > maxMoments) {
      return moments.sublist(0, maxMoments);
    }
    return moments;
  }
}
