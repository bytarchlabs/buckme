// Public stories and posts belong to the social extensions: without one of
// them installed and enabled, the app refuses to create them (local-only
// stories stay allowed).

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:buckme_savings/data/app_data.dart';
import 'package:buckme_savings/extensions/manager.dart';
import 'package:buckme_savings/models/social.dart';
import 'package:buckme_savings/services/post_service.dart';
import 'package:buckme_savings/services/story_service.dart';

const _feedManifest = '''
{
  "id": "com.example.feed",
  "name": "Feed",
  "version": "1.0.0",
  "description": "The feed.",
  "publisher": "BuckMe Examples",
  "entrypoint": "lib/main.dart",
  "extensionApiVersion": 1,
  "permissions": ["feed"]
}
''';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    final data = AppData();
    data.debugResetForTest();
    await data.init();
    await data.clearAll();
    await ExtensionManager.instance.reload();
    for (final id in StoryService.publicStoryProviders) {
      await ExtensionManager.instance.uninstall(id);
    }
  });

  test('public stories and posts are refused without a social extension',
      () async {
    expect(StoryService.canSharePublicStory, isFalse);
    await expectLater(
      StoryService.instance.publish(
        place: StoryPlace.other,
        placeName: 'Here',
        address: 'here',
        lat: 0,
        lng: 0,
        caption: 'hello',
        isPublic: true,
      ),
      throwsA(isA<StateError>()),
    );
    await expectLater(
      PostService.instance.publish(text: 'hello'),
      throwsA(isA<StateError>()),
    );
  });

  test('a local-only story is still allowed', () async {
    final sent = await StoryService.instance.publish(
      place: StoryPlace.other,
      placeName: 'Here',
      address: 'here',
      lat: 0,
      lng: 0,
      caption: 'just for me',
      isPublic: false,
    );
    expect(sent, 0);
  });

  test('installing the Feed extension allows a public story', () async {
    final error = await ExtensionManager.instance.install(sources: {
      'manifest.json': _feedManifest,
      'lib/main.dart': 'Widget build(c) => const SizedBox();',
    });
    expect(error, isNull);
    expect(StoryService.canSharePublicStory, isTrue);
  });
}
