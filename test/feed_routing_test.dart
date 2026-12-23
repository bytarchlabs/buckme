// Feed routing for extension-hosted screens.
//
// The social cluster (errands, carpool, bulk pools, no-spend, price
// compare, sou-sou) now lives only as extensions. A feed moment for one of
// them must therefore open that extension (by id), never a host route that
// no longer exists.

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:buckme_savings/data/app_data.dart';
import 'package:buckme_savings/models/community.dart';
import 'package:buckme_savings/models/errand.dart';
import 'package:buckme_savings/models/carpool.dart';
import 'package:buckme_savings/models/bulk_pool.dart';
import 'package:buckme_savings/models/price_entry.dart';
import 'package:buckme_savings/models/sou_sou.dart';
import 'package:buckme_savings/models/transaction.dart';
import 'package:buckme_savings/services/feed_service.dart';
import 'package:buckme_savings/services/friend_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    final data = AppData();
    data.debugResetForTest();
    await data.init();
    await data.clearAll();
    FriendService.instance.debugResetDismissalsForTest();
  });

  test('a community post on the feed opens the Community extension', () async {
    final data = AppData();
    await data.setCommunityPosts([
      CommunityPost(
        id: 'cp-1',
        communityId: 'local',
        authorPeerId: 'peer-a',
        authorName: 'Maria',
        authorHandle: 'maria',
        text: 'Beach clean-up on Saturday!',
        createdAt: DateTime.now().millisecondsSinceEpoch,
        announcement: true,
      ),
    ]);

    final moments = FeedService.build();
    final moment = moments.firstWhere((m) => m.id == 'community-cp-1');
    expect(moment.route, '/extension');
    expect(moment.routeArgs, 'com.example.community');
    expect(moment.badge, 'Announcement');
  });

  test('social moments open their extensions, not host routes', () async {
    final data = AppData();
    final now = DateTime.now().millisecondsSinceEpoch;
    await data.setErrands([
      Errand(
        id: 'e-1',
        title: 'Pick up bread',
        createdBy: 'peer-a',
        createdByName: 'Maria',
        createdAt: now,
        updatedAt: now,
      ),
    ]);
    await data.setCarpools([
      CarpoolRide(
        id: 'r-1',
        driverPeer: 'peer-a',
        driverName: 'Maria',
        fromLabel: 'Home',
        toLabel: 'Airport',
        seats: 3,
        createdAt: now,
        updatedAt: now,
      ),
    ]);
    await data.setPools([
      BulkPool(
        id: 'p-1',
        title: 'Rice',
        unitPrice: 12,
        targetQty: 20,
        createdBy: 'peer-a',
        createdByName: 'Maria',
        createdAt: now,
        updatedAt: now,
      ),
    ]);
    await data.setPrices([
      PriceEntry(
        id: 'pr-1',
        item: 'Rice',
        store: 'Central market',
        price: 25,
        createdBy: 'peer-a',
        createdByName: 'Maria',
        updatedAt: now,
      ),
    ]);
    await data.setSouSous([
      SouSou(
        id: 'ss-1',
        name: 'Work sou-sou',
        amount: 50,
        members: [
          const SouSouMember(id: 'm-1', name: 'You'),
          const SouSouMember(id: 'm-2', name: 'Maria'),
        ],
        startAt: now,
        createdAt: now,
        updatedAt: now,
      ),
    ]);
    // A sou-sou payout moment only appears once a payout is recorded.
    final club = data.souSous.single;
    await data.setSouSous([
      club.copyWith(payouts: [
        SouSouPayout(
          round: 0,
          memberId: 'm-1',
          memberName: 'You',
          amount: club.pot,
          at: now,
        ),
      ]),
    ]);

    final moments = FeedService.build();
    expect(
        moments.firstWhere((m) => m.id == 'errand-e-1').routeArgs,
        'com.example.errands');
    expect(
        moments.firstWhere((m) => m.id == 'carpool-r-1').routeArgs,
        'com.example.carpool');
    expect(moments.firstWhere((m) => m.id == 'pool-p-1').routeArgs,
        'com.example.bulk-pool');
    expect(moments.firstWhere((m) => m.id == 'price-pr-1').routeArgs,
        'com.example.price-compare');
    expect(
        moments.firstWhere((m) => m.id == 'sousou-ss-1-0').routeArgs,
        'com.example.sou-sou');
    for (final m in moments) {
      if (m.id.startsWith('errand-') ||
          m.id.startsWith('carpool-') ||
          m.id.startsWith('pool-') ||
          m.id.startsWith('price-') ||
          m.id.startsWith('sousou-')) {
        expect(m.route, '/extension',
            reason: '${m.id} must open its extension');
      }
    }
  });

  test('the no-spend moment opens the No-spend extension', () async {
    // A no-spend streak needs a ledger with days and no expense today.
    final data = AppData();
    final now = DateTime.now();
    final yesterday = DateTime(now.year, now.month, now.day - 1);
    await data.addTransaction(Tx(
      title: 'Salary',
      amount: 500,
      date: 'Jan 1',
      positive: true,
      timestamp: yesterday.millisecondsSinceEpoch,
    ), applyRoundUp: false);

    final moments = FeedService.build();
    final moment = moments.firstWhere((m) => m.id == 'no-spend');
    expect(moment.route, '/extension');
    expect(moment.routeArgs, 'com.example.no-spend');
  });
}
