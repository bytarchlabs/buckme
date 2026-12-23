// Feed routing for extension-hosted screens.
//
// Community and AI Tools now live only as extensions. A community post on
// the home feed must therefore open the Community extension (by id), never a
// host route that no longer exists.

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:buckme_savings/data/app_data.dart';
import 'package:buckme_savings/models/community.dart';
import 'package:buckme_savings/services/feed_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    final data = AppData();
    data.debugResetForTest();
    await data.init();
    await data.clearAll();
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
}
