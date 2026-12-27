import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:buckme_savings/extensions/manifest.dart';
import 'package:buckme_savings/extensions/permissions.dart';
import 'package:buckme_savings/models/media_link.dart';
import 'package:buckme_savings/screens/native_media_center.dart';

const _manifest = ExtensionManifest(
  id: 'com.example.video_providers',
  name: 'Video Providers',
  version: '1.0.0',
  description: 'Test extension',
  publisher: 'Test',
  entrypoint: 'lib/main.dart',
  permissions: [],
  apiVersion: 1,
);

Map<String, dynamic> _details() {
  final entries = <Map<String, dynamic>>[];
  for (final audio in <String>['Sub', 'Dub']) {
    for (var season = 1; season <= 2; season++) {
      for (var episode = 1; episode <= 14; episode++) {
        final title = '$audio S${season}E$episode';
        entries.add(<String, dynamic>{
          'name': 'S${season}E$episode · $title · $audio',
          'subtitle': '',
          'data': '${season}_${episode}_$audio',
          'url': '',
        });
      }
    }
  }
  return <String, dynamic>{
    'description': 'A test show',
    'posterUrl': '',
    'type': 'TV',
    'entries': entries,
  };
}

Future<Map<String, dynamic>> _fakeCall(Map<String, dynamic> request) async {
  switch (request['op']) {
    case 'providers':
      return <String, dynamic>{
        'providers': [
          <String, dynamic>{
            'id': 'test',
            'name': 'Test Provider',
            'description': 'Test',
            'type': 'Series',
          },
        ],
      };
    case 'home':
      return <String, dynamic>{'items': <dynamic>[], 'rows': <dynamic>[]};
    case 'load':
      return _details();
    default:
      return <String, dynamic>{};
  }
}

void main() {
  testWidgets('details page filters by Sub/Dub, seasons and pages episodes',
      (tester) async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    tester.view.physicalSize = const Size(900, 3600);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(MaterialApp(
      home: NativeMediaCenterScreen(
        manifest: _manifest,
        sources: const <String, String>{},
        grants: const ExtensionGrants({}),
        callOverride: _fakeCall,
        initialRequest: const MediaOpenRequest(
          extensionId: 'com.example.video_providers',
          providerId: 'test',
          url: 'https://example.com/show',
          name: 'Test Show',
          type: 'TV',
        ),
      ),
    ));
    await tester.pumpAndSettle();

    // Sub and Dub are separate filters; the list starts on Sub.
    expect(find.text('Sub'), findsOneWidget);
    expect(find.text('Dub'), findsOneWidget);
    expect(find.text('Season 1'), findsOneWidget);
    expect(find.text('Season 2'), findsOneWidget);
    expect(find.text('14 Episodes'), findsOneWidget);
    expect(find.text('1. Sub S1E1'), findsOneWidget);
    expect(find.text('1. Dub S1E1'), findsNothing);
    expect(find.text('Showing 1–12 of 14'), findsOneWidget);

    // Page 2 of the active season.
    await tester.tap(find.text('Next'));
    await tester.pumpAndSettle();
    expect(find.text('Showing 13–14 of 14'), findsOneWidget);
    expect(find.text('13. Sub S1E13'), findsOneWidget);
    expect(find.text('1. Sub S1E1'), findsNothing);

    // Switching to Dub goes back to page 1 and keeps the same season.
    await tester.tap(find.text('Dub'));
    await tester.pumpAndSettle();
    expect(find.text('1. Dub S1E1'), findsOneWidget);
    expect(find.text('1. Sub S1E1'), findsNothing);
    expect(find.text('Showing 1–12 of 14'), findsOneWidget);

    // Pick Season 2, then switch audio: the season stays selected.
    await tester.tap(find.text('Season 2'));
    await tester.pumpAndSettle();
    expect(find.text('1. Dub S2E1'), findsOneWidget);
    expect(find.text('1. Dub S1E1'), findsNothing);

    await tester.tap(find.text('Sub'));
    await tester.pumpAndSettle();
    expect(find.text('1. Sub S2E1'), findsOneWidget);
    expect(find.text('1. Sub S1E1'), findsNothing);
  });
}
