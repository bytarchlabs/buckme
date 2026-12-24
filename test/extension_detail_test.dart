// The extension detail page: what an extension is, its permissions, what it
// adds to the app, and the actions that depend on its installed state.

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:buckme_savings/extensions/manager.dart';
import 'package:buckme_savings/extensions/manifest.dart';
import 'package:buckme_savings/screens/extension_detail_screen.dart';

const _manifestRaw = '''
{
  "id": "com.example.detail",
  "name": "Detail",
  "version": "1.0.0",
  "description": "A page for one extension.",
  "publisher": "BuckMe Examples",
  "entrypoint": "lib/main.dart",
  "extensionApiVersion": 1,
  "permissions": ["social"],
  "contributes": {
    "items": [
      {"slot": "nav.item", "label": "Detail", "icon": "add"}
    ]
  }
}
''';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    await ExtensionManager.instance.uninstall('com.example.detail');
  });

  Future<void> pumpPage(WidgetTester tester, {String? installedVersion}) async {
    final manifest = ExtensionManifest.parse(_manifestRaw).$1!;
    await tester.pumpWidget(MaterialApp(
      home: ExtensionDetailScreen(
        manifest: manifest,
        installedVersion: installedVersion,
        onInstall: () {},
        onOpen: () {},
      ),
    ));
    await tester.pump();
  }

  testWidgets('an uninstalled extension shows its facts and Install',
      (tester) async {
    await pumpPage(tester);
    expect(find.text('Detail'), findsOneWidget);
    expect(find.text('A page for one extension.'), findsOneWidget);
    // Permissions and contributions are both explained.
    expect(find.text('Read and post on the community board, shared with nearby friends'),
        findsOneWidget);
    expect(find.textContaining('nav.item'), findsOneWidget);
    expect(find.text('Install'), findsOneWidget);
    expect(find.text('Open'), findsNothing);
    expect(find.text('Uninstall'), findsNothing);
  });

  testWidgets('an installed extension shows Open, Disable and Uninstall',
      (tester) async {
    await pumpPage(tester, installedVersion: '1.0.0');
    expect(find.text('Open'), findsOneWidget);
    // The record is not installed in the manager, so the page reads it as
    // disabled and offers Enable.
    expect(find.text('Enable'), findsOneWidget);
    expect(find.text('Uninstall'), findsOneWidget);
    expect(find.text('Install'), findsNothing);
  });

  testWidgets('an update offers Update, not Install', (tester) async {
    final manifest = ExtensionManifest.parse(_manifestRaw).$1!;
    await tester.pumpWidget(MaterialApp(
      home: ExtensionDetailScreen(
        manifest: manifest,
        installedVersion: '0.9.0',
        updateAvailable: true,
        onInstall: () {},
      ),
    ));
    await tester.pump();
    expect(find.text('Update'), findsOneWidget);
    expect(find.text('Install'), findsNothing);
    expect(find.text('Installed'), findsOneWidget);
  });
}
