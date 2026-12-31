// Marketplace installed state.
//
// A card must tell the user whether an extension is already on this phone:
// "Install" for a new one, "Installed" + "Open" once installed and up to
// date, and "Installed vX" + "Update" when a newer release exists. The tests
// drive the real screen with a stubbed registry HTTP client, so no network
// is touched.

import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import 'package:buckme_savings/extensions/manager.dart';
import 'package:buckme_savings/extensions/registry.dart';
import 'package:buckme_savings/screens/marketplace_screen.dart';

const _releasesUrl =
    'https://api.github.com/repos/alice/extensions/releases?per_page=100';
const _manifestUrl = 'https://example.com/manifest.json';
const _sourceUrl = 'https://example.com/lib__main.dart';
const _entry = 'Widget build(BuildContext c) => const SizedBox();';

String _manifest(String version) => jsonEncode({
      'id': 'com.example.weather',
      'name': 'Weather',
      'version': version,
      'description': 'Weather forecasts.',
      'publisher': 'Example Developer',
      'entrypoint': 'lib/main.dart',
      'extensionApiVersion': 1,
      'permissions': ['network'],
    });

Map<String, dynamic> _release(String version) => {
      'tag_name': 'com.example.weather@$version',
      'assets': [
        {
          'name': 'manifest.json',
          'browser_download_url': _manifestUrl,
        },
        {
          'name': 'lib__main.dart',
          'browser_download_url': _sourceUrl,
        },
      ],
    };

/// Answers registry requests from a fixed map of URL -> body; unknown URLs
/// get a 404 (which the marketplace treats as an empty catalog).
class _StubClient implements http.Client {
  _StubClient(this.responses);

  final Map<String, String> responses;

  @override
  Future<http.Response> get(Uri url, {Map<String, String>? headers}) async {
    final body = responses[url.toString()];
    return body == null
        ? http.Response('not found', 404)
        : http.Response(body, 200);
  }

  @override
  void close() {}

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    await ExtensionRegistry.instance.debugResetRepos();
    await ExtensionRegistry.instance.addRepo('alice/extensions');
    await ExtensionManager.instance.uninstall('com.example.weather');
  });

  tearDown(() async {
    ExtensionRegistry.instance.debugClient = null;
    await ExtensionRegistry.instance.debugResetRepos();
    ExtensionRegistry.instance.debugRestoreOfficial();
  });

  void stubRegistry(String version) {
    ExtensionRegistry.instance.debugClient = _StubClient({
      _releasesUrl: jsonEncode([_release(version)]),
      _manifestUrl: _manifest(version),
      _sourceUrl: _entry,
    });
  }

  Future<void> installVersion(String version) async {
    final error = await ExtensionManager.instance.install(sources: {
      'manifest.json': _manifest(version),
      'lib/main.dart': _entry,
    });
    expect(error, isNull);
  }

  testWidgets('an extension that is not installed shows Install',
      (tester) async {
    stubRegistry('1.0.0');
    await tester.pumpWidget(const MaterialApp(home: MarketplaceScreen(webStore: false)));
    await tester.pumpAndSettle();
    expect(find.text('Install'), findsOneWidget);
    expect(find.text('Installed'), findsNothing);
    expect(find.text('Open'), findsNothing);
  });

  testWidgets('an installed extension shows Installed and Open',
      (tester) async {
    stubRegistry('1.0.0');
    await installVersion('1.0.0');
    String? openedRoute;
    Object? openedArgs;
    await tester.pumpWidget(MaterialApp(
      home: const MarketplaceScreen(webStore: false),
      onGenerateRoute: (settings) {
        openedRoute = settings.name;
        openedArgs = settings.arguments;
        return MaterialPageRoute(
          builder: (_) => const Scaffold(body: Text('Extension route')),
        );
      },
    ));
    await tester.pumpAndSettle();
    expect(find.text('Installed'), findsOneWidget);
    expect(find.text('Open'), findsOneWidget);
    expect(find.text('Install'), findsNothing);

    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();
    expect(openedRoute, '/extension');
    expect(openedArgs, 'com.example.weather');
    expect(find.text('Extension route'), findsOneWidget);
  });

  testWidgets('an outdated install shows its version and Update',
      (tester) async {
    stubRegistry('2.0.0');
    await installVersion('1.0.0');
    await tester.pumpWidget(const MaterialApp(home: MarketplaceScreen(webStore: false)));
    await tester.pumpAndSettle();
    expect(find.text('Installed v1.0.0'), findsOneWidget);
    expect(find.text('Update'), findsOneWidget);
    expect(find.text('Open'), findsNothing);
    expect(find.text('Install'), findsNothing);
  });

  testWidgets('installing from the marketplace flips the card to installed',
      (tester) async {
    stubRegistry('1.0.0');
    await tester.pumpWidget(const MaterialApp(home: MarketplaceScreen(webStore: false)));
    await tester.pumpAndSettle();
    expect(find.text('Install'), findsOneWidget);

    await tester.tap(find.text('Install'));
    await tester.pumpAndSettle();
    expect(ExtensionManager.instance.byId('com.example.weather'), isNotNull);
    expect(find.text('Installed'), findsOneWidget);
    expect(find.text('Open'), findsOneWidget);
    expect(find.text('Install'), findsNothing);

    // Let the install toast finish and remove itself so no timer is left.
    await tester.pump(const Duration(seconds: 4));
    await tester.pumpAndSettle();
  });
}
