// The extension runtime: manifest validation, permission gating and the
// host API sandbox.
//
// The manifest is the security contract (what the extension is and what it
// may touch), the host API is the enforcement point (every call checks the
// grant), and the manager is the lifecycle (install, enable, disable,
// uninstall). The render tests at the end of the bundle-import group drive
// the real interpreter against minimal and example bundles.

import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:buckme_savings/data/app_data.dart';
import 'package:buckme_savings/extensions/bundle_paths.dart';
import 'package:buckme_savings/extensions/host_api.dart';
import 'package:buckme_savings/extensions/manager.dart';
import 'package:buckme_savings/extensions/manifest.dart';
import 'package:buckme_savings/extensions/online_access.dart';
import 'package:buckme_savings/extensions/permissions.dart';
import 'package:buckme_savings/extensions/runtime.dart';

const _validManifest = '''
{
  "id": "com.example.weather",
  "name": "Weather",
  "version": "1.0.0",
  "description": "Weather forecasts and charts.",
  "publisher": "Example Developer",
  "entrypoint": "lib/main.dart",
  "extensionApiVersion": 1,
  "permissions": ["network", "notifications"]
}
''';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('manifest', () {
    test('a valid manifest parses with its permissions', () {
      final (manifest, error) = ExtensionManifest.parse(_validManifest);
      expect(error, isNull);
      expect(manifest, isNotNull);
      expect(manifest!.id, 'com.example.weather');
      expect(manifest.name, 'Weather');
      expect(manifest.version, '1.0.0');
      expect(manifest.entrypoint, 'lib/main.dart');
      expect(manifest.permissions,
          {ExtensionPermission.network, ExtensionPermission.notifications});
    });

    test('every required field is enforced', () {
      for (final missing in const [
        'id',
        'name',
        'version',
        'publisher',
        'entrypoint',
      ]) {
        final json = jsonDecode(_validManifest) as Map<String, dynamic>;
        json.remove(missing);
        final (manifest, error) = ExtensionManifest.parse(jsonEncode(json));
        expect(manifest, isNull, reason: '$missing should be required');
        expect(error, isNotNull);
      }
    });

    test('a bad id shape is rejected', () {
      final json = jsonDecode(_validManifest) as Map<String, dynamic>;
      json['id'] = 'Weather';
      final (_, error) = ExtensionManifest.parse(jsonEncode(json));
      expect(error, contains('reverse-domain'));
    });

    test('a bad version is rejected', () {
      final json = jsonDecode(_validManifest) as Map<String, dynamic>;
      json['version'] = '1.0';
      final (_, error) = ExtensionManifest.parse(jsonEncode(json));
      expect(error, contains('semver'));
    });

    test('an unknown permission is rejected, not ignored', () {
      final json = jsonDecode(_validManifest) as Map<String, dynamic>;
      json['permissions'] = ['network', 'root'];
      final (_, error) = ExtensionManifest.parse(jsonEncode(json));
      expect(error, contains('unknown permission'));
    });

    test('a future extension API version is rejected', () {
      final json = jsonDecode(_validManifest) as Map<String, dynamic>;
      json['extensionApiVersion'] = 999;
      final (_, error) = ExtensionManifest.parse(jsonEncode(json));
      expect(error, contains('not supported'));
    });

    test('a parent-path entrypoint is rejected', () {
      final json = jsonDecode(_validManifest) as Map<String, dynamic>;
      json['entrypoint'] = '../evil.dart';
      final (_, error) = ExtensionManifest.parse(jsonEncode(json));
      expect(error, isNotNull);
    });

    test('malformed JSON is rejected', () {
      final (manifest, error) = ExtensionManifest.parse('{not json');
      expect(manifest, isNull);
      expect(error, isNotNull);
    });

    test('contributions parse into their named slots', () {
      final json = jsonDecode(_validManifest) as Map<String, dynamic>;
      json['contributes'] = {
        'items': [
          {'slot': 'nav.item', 'label': 'Errands', 'icon': 'directions_car'},
          {
            'slot': 'bucks.card',
            'title': 'Errands',
            'subtitle': 'Ask friends for a hand',
            'icon': 'campaign_rounded',
            'color': '#34C759',
          },
        ],
      };
      final (manifest, error) = ExtensionManifest.parse(jsonEncode(json));
      expect(error, isNull);
      expect(manifest!.contributions.items, hasLength(2));
      expect(manifest.contributions.firstInSlot('nav.item')!.label, 'Errands');
      expect(manifest.contributions.inSlot('bucks.card').single.title,
          'Errands');
      expect(manifest.contributions.inSlot('bucks.card').single.colorHex,
          '#34C759');
      // Round-trips through the stored manifest JSON.
      final again = ExtensionManifest.parse(jsonEncode(manifest.toJson()));
      expect(again.$1!.contributions.items, hasLength(2));
    });

    test('native.media contribution only needs its slot', () {
      final json = jsonDecode(_validManifest) as Map<String, dynamic>;
      json['contributes'] = {
        'items': [
          {'slot': 'native.media'},
        ],
      };
      final (manifest, error) = ExtensionManifest.parse(jsonEncode(json));
      expect(error, isNull);
      expect(manifest!.contributions.firstInSlot('native.media'), isNotNull);
    });

    test('bad contributions are rejected, not ignored', () {
      final cases = <String, Map<String, dynamic>>{
        'unknown slot': {'slot': 'toolbar.side', 'label': 'x', 'icon': 'add'},
        'unbridged icon': {'slot': 'nav.item', 'label': 'x', 'icon': 'not_an_icon'},
        'nav without label': {'slot': 'nav.item', 'icon': 'add'},
        'card without title': {
          'slot': 'bucks.card',
          'subtitle': 'x',
          'icon': 'add'
        },
        'bad color': {
          'slot': 'bucks.card',
          'title': 'x',
          'icon': 'add',
          'color': 'green'
        },
      };
      for (final entry in cases.entries) {
        final json = jsonDecode(_validManifest) as Map<String, dynamic>;
        json['contributes'] = {
          'items': [entry.value]
        };
        final (manifest, error) = ExtensionManifest.parse(jsonEncode(json));
        expect(manifest, isNull, reason: entry.key);
        expect(error, isNotNull, reason: entry.key);
      }
      // contributes itself must be an object with only items.
      final json = jsonDecode(_validManifest) as Map<String, dynamic>;
      json['contributes'] = {'navItem': {}};
      expect(ExtensionManifest.parse(jsonEncode(json)).$2,
          contains('unknown contributes field'));
    });
  });

  group('bundle imports', () {
    test('relative imports resolve against the importing file', () {
      expect(resolveBundleImport('lib/main.dart', 'ext_api.dart'),
          'lib/ext_api.dart');
      expect(resolveBundleImport('lib/main.dart', './helper.dart'),
          'lib/helper.dart');
      expect(resolveBundleImport('lib/widgets/card.dart', 'helper.dart'),
          'lib/widgets/helper.dart');
      expect(resolveBundleImport('main.dart', 'ext_api.dart'), 'ext_api.dart');
    });

    test('dart: and package: imports stay with the interpreter', () {
      expect(resolveBundleImport('lib/main.dart', 'dart:math'), isNull);
      expect(
          resolveBundleImport('lib/main.dart', 'package:flutter/material.dart'),
          isNull);
      expect(
          resolveBundleImport(
              'lib/main.dart', 'package:ext_api/ext_api.dart'),
          isNull);
    });

    test('imports that escape the bundle are rejected', () {
      for (final raw in const [
        '/etc/passwd',
        '../secret.dart',
        'sub/../../secret.dart',
        'sub\\helper.dart',
        'https://example.com/x.dart',
      ]) {
        expect(
            () => resolveBundleImport('lib/main.dart', raw),
            throwsA(isA<BundleImportException>()),
            reason: raw);
      }
    });

    test('the import graph includes transitively imported bundle files', () {
      final resolved = resolveBundleSources('lib/main.dart', {
        'lib/main.dart': '''
import 'package:flutter/material.dart';
import 'ext_api.dart';
import 'widgets/card.dart';
Widget build(BuildContext context) => const SizedBox();
''',
        'lib/ext_api.dart':
            'Future<String> hostFetch(String url) => throw UnimplementedError();',
        'lib/widgets/card.dart': "import 'helper.dart';\nclass Card {}",
        'lib/widgets/helper.dart': 'int helper() => 1;',
        'lib/unused.dart': 'int unused() => 0;',
      });
      expect(
          resolved.keys,
          containsAll([
            'lib/main.dart',
            'lib/ext_api.dart',
            'lib/widgets/card.dart',
            'lib/widgets/helper.dart',
          ]));
      expect(resolved.containsKey('lib/unused.dart'), isFalse);
    });

    test('a missing relative import is reported with its resolved path', () {
      expect(
          () => resolveBundleSources('lib/main.dart', {
                'lib/main.dart': "import 'missing.dart';\nvoid main() {}",
              }),
          throwsA(predicate((e) =>
              e is BundleImportException &&
              e.message.contains('lib/missing.dart') &&
              e.message.contains('not part of the extension bundle'))));
    });

    test('bundled host API stubs are replaced with the generated wrapper', () {
      final prepared = prepareExtensionSources(
        extensionId: 'com.example.test',
        entrypoint: 'lib/main.dart',
        sources: {
          'lib/main.dart': "import 'ext_api.dart';\n"
              'Widget build(BuildContext context) => const SizedBox();',
          'lib/ext_api.dart': '// Host API for BuckMe extensions.\n'
              'Future<String> hostFetch(String url) => throw UnimplementedError();',
        },
      );
      expect(prepared['lib/ext_api.dart'], isNot(contains('UnimplementedError')));
      expect(prepared['lib/ext_api.dart'], contains('com.example.test'));
      expect(prepared['lib/ext_api.dart'],
          contains('package:buckme_host/host.dart'));
      expect(prepared[kHostApiLibrary], prepared['lib/ext_api.dart']);
    });

    test('package:ext_api/ext_api.dart is always provided by the wrapper', () {
      final prepared = prepareExtensionSources(
        extensionId: 'com.example.test',
        entrypoint: 'lib/main.dart',
        sources: {
          'lib/main.dart': "import 'package:ext_api/ext_api.dart';\n"
              'Widget build(BuildContext context) => const SizedBox();',
        },
      );
      expect(prepared[kHostApiLibrary], contains('com.example.test'));
      expect(prepared[kHostApiLibrary], contains('package:buckme_host/host.dart'));
    });

    test('importing the raw host dispatcher library is rejected', () {
      expect(
          () => prepareExtensionSources(
                extensionId: 'com.example.test',
                entrypoint: 'lib/main.dart',
                sources: {
                  'lib/main.dart':
                      "import 'package:buckme_host/host.dart';\n"
                          'Widget build(BuildContext context) => const SizedBox();',
                },
              ),
          throwsA(predicate((e) =>
              e is BundleImportException &&
              e.message.contains('host dispatcher'))));
    });

    testWidgets(
        'an extension importing package:ext_api/ext_api.dart renders with the '
        'host API', (tester) async {
      final manifest = ExtensionManifest.parse(_validManifest).$1!;
      ExtensionLog.instance.clear(manifest.id);
      final sources = <String, String>{
        'manifest.json': _validManifest,
        'lib/main.dart': '''
import 'package:flutter/material.dart';
import 'package:ext_api/ext_api.dart';

Widget build(BuildContext context) {
  hostLog('stub-bridge-ok');
  return const Text('extension-rendered');
}
''',
      };
      await tester.pumpWidget(MaterialApp(
        home: Builder(builder: (context) {
          final Widget widget;
          try {
            widget = ExtensionRuntime.instance.build(
              manifest: manifest,
              sources: sources,
              grants: const ExtensionGrants({}),
              context: context,
            );
          } catch (e) {
            throw StateError('build failed: $e\n'
                '${ExtensionLog.instance.forExtension(manifest.id).join('\n')}');
          }
          return Scaffold(body: widget);
        }),
      ));
      expect(find.text('extension-rendered'), findsOneWidget);
      expect(
          ExtensionLog.instance
              .forExtension(manifest.id)
              .any((line) => line.contains('stub-bridge-ok')),
          isTrue);
    });

    testWidgets('an extension passes player headers through the host wrapper',
        (tester) async {
      final manifest = ExtensionManifest.parse(_validManifest).$1!;
      ExtensionLog.instance.clear(manifest.id);
      final sources = <String, String>{
        'manifest.json': _validManifest,
        'lib/main.dart': '''
import 'package:flutter/material.dart';
import 'package:ext_api/ext_api.dart';

Widget build(BuildContext context) {
  final id = hostVideoCreate('https://example.com/a.m3u8',
      headers: {'Referer': 'https://ref.test/'});
  hostLog('video-headers-ok ' + id);
  return const Text('video-headers-ok');
}
''',
      };
      await tester.pumpWidget(MaterialApp(
        home: Builder(builder: (context) {
          final Widget widget;
          try {
            widget = ExtensionRuntime.instance.build(
              manifest: manifest,
              sources: sources,
              grants: const ExtensionGrants({ExtensionPermission.media}),
              context: context,
            );
          } catch (e) {
            throw StateError('build failed: $e\n'
                '${ExtensionLog.instance.forExtension(manifest.id).join('\n')}');
          }
          return Scaffold(body: widget);
        }),
      ));
      expect(find.text('video-headers-ok'), findsOneWidget);
      expect(
          ExtensionLog.instance
              .forExtension(manifest.id)
              .any((line) => line.contains('video-headers-ok vid-')),
          isTrue);
    });

    testWidgets('an extension uses the html/js/helper host wrappers',
        (tester) async {
      final manifest = ExtensionManifest.parse(_validManifest).$1!;
      ExtensionLog.instance.clear(manifest.id);
      final sources = <String, String>{
        'manifest.json': _validManifest,
        'lib/main.dart': '''
import 'package:flutter/material.dart';
import 'package:ext_api/ext_api.dart';

Widget build(BuildContext context) {
  final doc = hostHtmlParse('<div class="x"><a href="/watch">Watch</a></div>');
  final nodes = hostHtmlSelect(doc, 'div.x a');
  final link = nodes[0];
  final href = hostHtmlAttr(link, 'href');
  final text = hostHtmlText(link);
  final fixed = hostFixUrl(href, 'https://site.test/');
  final unpacked = hostUnpackJs("eval(function(p,a,c,k,e,d){return p}('0.1',10,2,'var|foo'.split('|'),0,{}))");
  final json = hostExtractJson('<b>{"a":1}</b>', 'b>');
  hostLog('helpers-ok ' + text + ' ' + fixed + ' ' + unpacked + ' ' + json);
  hostHtmlClear();
  return const Text('helpers-ok');
}
''',
      };
      await tester.pumpWidget(MaterialApp(
        home: Builder(builder: (context) {
          final Widget widget;
          try {
            widget = ExtensionRuntime.instance.build(
              manifest: manifest,
              sources: sources,
              grants: const ExtensionGrants({}),
              context: context,
            );
          } catch (e) {
            throw StateError('build failed: $e\n'
                '${ExtensionLog.instance.forExtension(manifest.id).join('\n')}');
          }
          return Scaffold(body: widget);
        }),
      ));
      expect(find.text('helpers-ok'), findsOneWidget);
      expect(
          ExtensionLog.instance
              .forExtension(manifest.id)
              .any((line) => line.contains(
                  'helpers-ok Watch https://site.test/watch var.foo {"a":1}')),
          isTrue);
    });

    testWidgets('the Weather example renders with its local ext_api stub',
        (tester) async {
      final manifestRaw =
          File('examples/weather_extension/manifest.json').readAsStringSync();
      final manifest = ExtensionManifest.parse(manifestRaw).$1!;
      final sources = <String, String>{
        'manifest.json': manifestRaw,
        'lib/main.dart': File('examples/weather_extension/lib/main.dart')
            .readAsStringSync(),
        'lib/ext_api.dart': File('examples/weather_extension/lib/ext_api.dart')
            .readAsStringSync(),
      };
      await tester.pumpWidget(MaterialApp(
        home: Builder(builder: (context) {
          final Widget widget;
          try {
            widget = ExtensionRuntime.instance.build(
              manifest: manifest,
              sources: sources,
              grants: ExtensionGrants(manifest.permissions.toSet()),
              context: context,
            );
          } catch (e) {
            throw StateError('build failed: $e\n'
                '${ExtensionLog.instance.forExtension(manifest.id).join('\n')}');
          }
          return Scaffold(body: widget);
        }),
      ));
      // The card renders before any async work: the header (place +
      // description) and the "Try again" affordance are the pre-fetch UI.
      // The fetch itself needs the network, which the test binding denies.
      await tester.pump();
      expect(find.text('BELIZE CITY'), findsOneWidget);
      expect(find.text('Clear'), findsOneWidget);
      expect(find.text('0°'), findsOneWidget);
    });

    testWidgets('the Community example renders its empty board',
        (tester) async {
      final manifestRaw =
          File('examples/community_extension/manifest.json').readAsStringSync();
      final manifest = ExtensionManifest.parse(manifestRaw).$1!;
      final sources = <String, String>{
        'manifest.json': manifestRaw,
        'lib/main.dart': File('examples/community_extension/lib/main.dart')
            .readAsStringSync(),
        'lib/ext_api.dart': File('examples/community_extension/lib/ext_api.dart')
            .readAsStringSync(),
      };
      await tester.pumpWidget(MaterialApp(
        home: Builder(builder: (context) {
          final Widget widget;
          try {
            widget = ExtensionRuntime.instance.build(
              manifest: manifest,
              sources: sources,
              grants: ExtensionGrants(manifest.permissions.toSet()),
              context: context,
            );
          } catch (e) {
            throw StateError('build failed: $e\n'
                '${ExtensionLog.instance.forExtension(manifest.id).join('\n')}');
          }
          return Scaffold(body: widget);
        }),
      ));
      await tester.pump();
      expect(find.text('Community'), findsOneWidget);
      expect(find.text('No posts yet'), findsOneWidget);
      expect(find.text('Write the first post'), findsOneWidget);
    });

    for (final name in const [
      'profile',
      'friends',
      'spending',
      'add_spending',
      'insights',
    ]) {
      testWidgets('the $name example renders', (tester) async {
        final manifestRaw =
            File('examples/${name}_extension/manifest.json').readAsStringSync();
        final manifest = ExtensionManifest.parse(manifestRaw).$1!;
        final sources = <String, String>{
          'manifest.json': manifestRaw,
          'lib/main.dart':
              File('examples/${name}_extension/lib/main.dart').readAsStringSync(),
          'lib/ext_api.dart': File('examples/${name}_extension/lib/ext_api.dart')
              .readAsStringSync(),
        };
        await tester.pumpWidget(MaterialApp(
          home: Builder(builder: (context) {
            final Widget widget;
            try {
              widget = ExtensionRuntime.instance.build(
                manifest: manifest,
                sources: sources,
                grants: ExtensionGrants(manifest.permissions.toSet()),
                context: context,
              );
            } catch (e) {
              throw StateError('build failed: $e\n'
                  '${ExtensionLog.instance.forExtension(manifest.id).join('\n')}');
            }
            return Scaffold(body: widget);
          }),
        ));
        await tester.pump();
        expect(find.byType(Scaffold), findsWidgets);
      });
    }

    test('a Video Providers bundle resolves every file it imports', () {
      const sources = <String, String>{
        'lib/main.dart':
            "import 'ext_api.dart';\nimport 'providers.dart';\n"
                "import 'ui.dart';\nvoid main() {}",
        'lib/ext_api.dart': 'String greet() => "";',
        'lib/providers.dart':
            'class DailymotionProvider {}\n'
                'class InternetArchiveProvider {}\n'
                'class InvidiousProvider {}\n'
                'class TwitchProvider {}\n'
                'class YouTubeProvider {}\n',
        'lib/ui.dart': 'class VideoProvidersUi {}\n',
      };
      final resolved = resolveBundleSources('lib/main.dart', sources);
      expect(
          resolved.keys,
          containsAll([
            'lib/main.dart',
            'lib/ext_api.dart',
            'lib/providers.dart',
            'lib/ui.dart',
          ]));
      final providers = sources['lib/providers.dart']!;
      for (final name in const [
        'DailymotionProvider',
        'InternetArchiveProvider',
        'InvidiousProvider',
        'TwitchProvider',
        'YouTubeProvider',
      ]) {
        expect(providers, contains('class $name'));
      }
    });

    testWidgets('a Video Providers bundle with access builds when verified',
        (tester) async {
      const manifestRaw = r'''
{
  "id": "com.example.video_providers",
  "name": "Video Providers",
  "version": "1.30.14",
  "description": "Video sources for the media center.",
  "publisher": "BytArch Officials",
  "entrypoint": "lib/main.dart",
  "extensionApiVersion": 1,
  "permissions": ["network", "media", "files", "navigation", "storage"],
  "contributes": {"items": [{"slot": "native.media"}]},
  "access": {
    "publicKey": "GjUNXa3G-0Vs3r0UtYJvAGRYZs_ML97W9rHmWIYpe78",
    "hint": "Subscribe to unlock Video Providers.",
    "url": "https://portal.bytarch.com/pricing"
  }
}
''';
      final manifest = ExtensionManifest.parse(manifestRaw).$1!;
      final sources = <String, String>{
        'manifest.json': manifestRaw,
        'lib/main.dart': '''
import 'package:flutter/material.dart';

void main() {}

Widget build(BuildContext context) => const StubApp();

class StubApp extends StatelessWidget {
  const StubApp({super.key});

  @override
  Widget build(BuildContext context) => const Scaffold();
}
''',
      };
      // This bundle carries an access block, so the runtime refuses to build
      // it without a verified subscription. Tests run without a portal: force
      // a verified session for its manifest id.
      ExtensionOnlineAccess.instance
          .debugForce(manifest, ExtensionOnlinePhase.verified);
      await tester.pumpWidget(MaterialApp(
        home: Builder(builder: (context) {
          final Widget widget;
          try {
            widget = ExtensionRuntime.instance.build(
              manifest: manifest,
              sources: sources,
              grants: ExtensionGrants(manifest.permissions.toSet()),
              context: context,
            );
          } catch (e) {
            throw StateError('build failed: $e\n'
                '${ExtensionLog.instance.forExtension(manifest.id).join('\n')}');
          }
          return Scaffold(body: widget);
        }),
      ));
      await tester.pump();
      expect(find.byType(Scaffold), findsWidgets);
      ExtensionOnlineAccess.instance.debugClear(manifest.id);
    });

  });

  group('host api permissions', () {
    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      final data = AppData();
      data.debugResetForTest();
      await data.init();
      await data.clearAll();
    });

    ExtensionHostApi buildApi(Set<ExtensionPermission> granted) =>
        ExtensionHostApi(
            extensionId: 'com.example.test',
            grants: ExtensionGrants(granted));

    test('storage works when granted and is namespaced', () async {
      final api = buildApi({ExtensionPermission.storage});
      await api.storageSet('key', 'value');
      expect(await api.storageGet('key'), 'value');
      // A second extension's namespace is separate.
      final other = ExtensionHostApi(
          extensionId: 'com.example.other',
          grants: const ExtensionGrants({ExtensionPermission.storage}));
      expect(await other.storageGet('key'), '');
    });

    test('storage without the grant throws', () async {
      final api = buildApi({});
      expect(() => api.storageSet('key', 'value'),
          throwsA(isA<ExtensionPermissionException>()));
      expect(() => api.storageGet('key'),
          throwsA(isA<ExtensionPermissionException>()));
    });

    test('profile getters without the grant throw', () {
      final api = buildApi({});
      expect(() => api.userName, throwsA(isA<ExtensionPermissionException>()));
      expect(() => api.userHandle,
          throwsA(isA<ExtensionPermissionException>()));
      expect(() => api.checkingBalance,
          throwsA(isA<ExtensionPermissionException>()));
    });

    test('profile getters with the grant return the profile', () async {
      final data = AppData();
      await data.setUserName('Maria');
      final api = buildApi({ExtensionPermission.profile});
      expect(api.userName, 'Maria');
    });

    test('transactions without the grant throw, with it they are capped',
        () {
      final api = buildApi({});
      expect(() => api.recentTransactions(),
          throwsA(isA<ExtensionPermissionException>()));
      final granted = buildApi({ExtensionPermission.transactions});
      expect(granted.recentTransactions(limit: 5), isEmpty);
      expect(() => granted.addTransaction(title: 'x', amount: 1),
          returnsNormally);
    });

    test('addTransaction writes the ledger with full fields', () async {
      final granted = buildApi({ExtensionPermission.transactions});
      final spend = await granted.addTransaction(
          title: 'Groceries', amount: -12.5, category: 'food');
      expect(spend['positive'], false);
      expect(spend['amount'], 12.5);
      expect(spend['category'], 'food');
      expect(spend['timestamp'], isA<int>());
      final income =
          await granted.addTransaction(title: 'Gift', amount: 20);
      expect(income['positive'], true);
      // Recent rows now carry category, date and a timestamp.
      final rows = granted.recentTransactions(limit: 5);
      expect(rows, hasLength(2));
      expect(rows.first['title'], 'Gift');
      expect(rows.first['category'], 'other');
      expect(rows.first['date'], isNotEmpty);
      expect(rows.last['category'], 'food');
      // Validation.
      expect(() => granted.addTransaction(title: '  ', amount: 1),
          throwsA(isA<ArgumentError>()));
      expect(() => granted.addTransaction(title: 'x', amount: 0),
          throwsA(isA<ArgumentError>()));
    });

    test('fetch rejects non-https and malformed URLs', () async {
      final api = buildApi({ExtensionPermission.network});
      for (final url in const [
        'http://insecure.example.com',
        'ftp://x',
        'not a url',
        '',
      ]) {
        await expectLater(api.fetch(url), throwsA(isA<ArgumentError>()),
            reason: url);
      }
    });

    test('fetch without the grant throws before any URL check', () async {
      final api = buildApi({});
      await expectLater(api.fetch('https://example.com'),
          throwsA(isA<ExtensionPermissionException>()));
    });

    test('fetch hits the network when granted (stubbed client)', () async {
      final api = buildApi({ExtensionPermission.network});
      late http.BaseRequest seen;
      api.clientFactory = () => MockClient((request) async {
            seen = request;
            return http.Response('{"t":21}', 200);
          });
      expect(
          await api.fetch('https://api.example.com/weather',
              headers: {'User-Agent': 'UA'}, referer: 'https://ref.test/'),
          '{"t":21}');
      expect(seen.url.toString(), 'https://api.example.com/weather');
      expect(_reqHeader(seen, 'user-agent'), 'UA');
      expect(_reqHeader(seen, 'referer'), 'https://ref.test/');
    });

    test('http needs network, validates and returns response metadata',
        () async {
      final denied = buildApi({});
      await expectLater(denied.httpRequest('https://example.com'),
          throwsA(isA<ExtensionPermissionException>()));
      final api = buildApi({ExtensionPermission.network});
      for (final bad in const [
        'http://example.com',
        'file:///x',
        'not a url',
        'https://example.com#frag',
      ]) {
        await expectLater(
            api.httpRequest(bad), throwsA(isA<ArgumentError>()));
      }
      await expectLater(api.httpRequest('https://example.com', method: 'DELETE'),
          throwsA(isA<ArgumentError>()));
      await expectLater(
          api.httpRequest('https://example.com', headers: {'X': 'a\r\nb'}),
          throwsA(isA<ArgumentError>()));
      final seen = <http.Request>[];
      api.clientFactory = () => MockClient((request) async {
            seen.add(request);
            if (request.method == 'POST') {
              return http.Response('ok', 200,
                  headers: {'set-cookie': 'sid=1; Path=/'});
            }
            return http.Response('{"x":1}', 200,
                headers: {'x-test': 'yes'});
          });
      final res = await api.httpRequest('https://example.com/api',
          method: 'GET',
          headers: {'Accept': 'application/json'},
          cookies: {'a': 'b'});
      expect(res['status'], 200);
      expect(res['url'], 'https://example.com/api');
      expect(res['body'], '{"x":1}');
      expect((res['headers'] as Map)['x-test'], 'yes');
      expect(_reqHeader(seen.single, 'cookie'), 'a=b');
      expect(_reqHeader(seen.single, 'accept'), 'application/json');
      final post = await api.postForm(
          'https://example.com/form', {'x': '1', 'y': 'a b'});
      expect(post['body'], 'ok');
      expect(seen.last.method, 'POST');
      expect(seen.last.body, 'x=1&y=a+b');
      expect(_reqHeader(seen.last, 'content-type'),
          'application/x-www-form-urlencoded');
      expect((post['cookies'] as Map)['sid'], '1');
      final json = await api.postJson('https://example.com/json', {'n': 2});
      expect(json['body'], 'ok');
      expect(seen.last.body, '{"n":2}');
      expect(_reqHeader(seen.last, 'content-type'), 'application/json');
    });

    test('html DOM helpers parse, query and read nodes', () {
      final api = buildApi({});
      const page = '''<html><head><title>Film 720p</title></head><body>
<div class="card"><a href="/watch" data-id="7">Watch <b>now</b></a>
<iframe src="https://player.test/e/1"></iframe></div></body></html>''';
      final doc = api.htmlParse(page);
      final links = api.htmlSelect(doc, 'div.card a');
      expect(links, hasLength(1));
      final link = links.single;
      expect(api.htmlTag(link), 'a');
      expect(api.htmlAttr(link, 'href'), '/watch');
      expect(api.htmlAttr(link, 'class'), '');
      expect(api.htmlText(link), 'Watch now');
      expect(api.htmlOwnText(link), 'Watch');
      expect(api.htmlInnerHtml(link), contains('Watch'));
      expect(api.htmlOuterHtml(link), contains('href="/watch"'));
      final parent = api.htmlParent(link);
      expect(parent, isNotNull);
      expect(api.htmlAttr(parent!, 'class'), 'card');
      expect(api.htmlText(api.htmlSelect(doc, 'div.card').single), 'Watch now');
      expect(api.htmlSelect(doc, 'script'), isEmpty);
      expect(
          api.formFields(
              '<form><input name="a" value="1">'
              '<input type="checkbox" name="b" checked></form>'),
          {'a': '1', 'b': ''});
      expect(api.formQuery({'a': '1', 'b': 'x y'}), 'a=1&b=x+y');
      expect(
          api.embeddedUrls(
              '<iframe src="https://player.test/e/1"></iframe>',
              'https://host.test/'),
          ['https://player.test/e/1']);
      expect(() => api.htmlSelect('missing', 'a'), throwsArgumentError);
      expect(() => api.htmlSelect(doc, ''), throwsArgumentError);
      // Large pages are allowed: a drama site's listing is ~800k chars.
      expect(api.htmlParse('x' * 500001), isNotNull);
      api.htmlClear();
      expect(() => api.htmlText(link), throwsArgumentError);
    });

    test('js, crypto, encoding and playlist helpers', () async {
      final api = buildApi({});
      const packed = "eval(function(p,a,c,k,e,d){return p}"
          "('0.1',10,2,'var|foo'.split('|'),0,{}))";
      expect(api.unpackJs('x $packed y'), 'x var.foo y');
      expect(api.getPacked(packed), isNotNull);
      expect(api.unpackPacker(packed), 'var.foo');
      expect(api.md5Text('hello'), '5d41402abc4b2a76b9719d911017c592');
      expect(api.base64EncodeText('hi'), 'aGk=');
      expect(api.base64DecodeText('aGk='), 'hi');
      expect(api.hexEncodeText('hi'), '6869');
      expect(api.hexDecodeText('6869'), 'hi');
      expect(api.urlEncodeText('a b/c'), 'a%20b%2Fc');
      expect(api.urlDecodeText('a+b%20c'), 'a b c');
      expect(api.fixUrlForExtension('a.mp4', 'https://site.test/watch/1'),
          'https://site.test/watch/a.mp4');
      expect(api.qualityFromNameForExtension('4K'), 2160);
      expect(api.qualityLabelForExtension(2160), '4K');
      expect(api.normalizeLanguageForExtension('English - CC'), 'en');
      expect(api.languageNameForExtension('en'), 'English');
      expect(
          await api.cryptoJsDecrypt(
              'secret', 'U2FsdGVkX18BAgMEBQYHCN4vTQH4jGLp+Wak1VrMt48='),
          'hello');
      expect((await api.cryptoJsEncrypt('secret', 'hello')).isNotEmpty, isTrue);
      const key = '000102030405060708090a0b0c0d0e0f'
          '101112131415161718191a1b1c1d1e1f';
      const iv = '000102030405060708090a0b0c0d0e0f';
      expect(await api.aesCbcDecrypt('f9Etr7fpWZ0LhJrYwuPCHw==', key, iv),
          'hello');
      expect(await api.aesCbcEncrypt('hello', key, iv),
          'f9Etr7fpWZ0LhJrYwuPCHw==');
      final hls = api.parseHlsForExtension(
          '#EXTM3U\n#EXT-X-STREAM-INF:BANDWIDTH=1000,RESOLUTION=640x360\n'
              '360.m3u8\n',
          'https://cdn.test/master.m3u8');
      final variants = (hls['variants'] as List).cast<Map<String, dynamic>>();
      expect(variants.single['url'], 'https://cdn.test/360.m3u8');
      expect(variants.single['quality'], 360);
      expect(hls['isMedia'], isFalse);
      final manifest = api.manifestLinksForExtension(
          '{"720":"https://cdn.test/720.m3u8",'
          '"1080":"https://cdn.test/1080.m3u8"}');
      expect(manifest.first['quality'], '1080p');
      expect(api.extractJsonText('<script>var x = {"a":1};</script>', 'x ='),
          '{"a":1}');
    });

    test('aiChat without the grant throws', () {
      final api = buildApi({});
      expect(() => api.aiChat('hello'),
          throwsA(isA<ExtensionPermissionException>()));
    });

    test('aiChat rejects an empty or oversized prompt', () async {
      final api = buildApi({ExtensionPermission.ai});
      expect(() => api.aiChat('   '), throwsA(isA<ArgumentError>()));
      expect(() => api.aiChat('x' * 4001), throwsA(isA<ArgumentError>()));
    });

    test('aiChat throws when no model is ready', () async {
      final api = buildApi({ExtensionPermission.ai});
      await expectLater(api.aiChat('hello'), throwsException);
    });

    test('feed without the grant throws, with it the feed builds', () {
      final api = buildApi({});
      expect(() => api.feedMoments(),
          throwsA(isA<ExtensionPermissionException>()));
      expect(() => api.posts(),
          throwsA(isA<ExtensionPermissionException>()));
      expect(() => api.stories(),
          throwsA(isA<ExtensionPermissionException>()));
      final granted = buildApi({ExtensionPermission.feed});
      expect(granted.feedMoments, returnsNormally);
      expect(granted.posts, returnsNormally);
      expect(granted.stories, returnsNormally);
    });

    test('publishPost rejects an empty post', () async {
      final api = buildApi({ExtensionPermission.feed});
      await expectLater(api.publishPost(''), throwsArgumentError);
    });

    test('feed story groups, cheers and viewers', () async {
      final api = buildApi({ExtensionPermission.feed});
      expect(api.feedStoryGroups(), isEmpty);
      // A moment that exists on this phone can be cheered and un-cheered.
      final moments = api.feedMoments();
      if (moments.isNotEmpty) {
        final id = moments.first['id'] as String;
        expect(api.isMomentCheered(id), isFalse);
        expect(await api.toggleCheer(id), isTrue);
        expect(api.isMomentCheered(id), isTrue);
        expect(await api.toggleCheer(id), isFalse);
        expect(api.isMomentCheered(id), isFalse);
      }
      // Every moment map carries the full card fields.
      for (final m in moments) {
        expect(m, contains('kindLabel'));
        expect(m, contains('ageLabel'));
        expect(m, contains('route'));
        expect(m, contains('isMoney'));
      }
      expect(() => api.toggleCheer(' '), throwsArgumentError);
      // Opening a viewer without the navigation grant throws.
      expect(() => api.openStoryViewer('me'),
          throwsA(isA<ExtensionPermissionException>()));
    });

    test('storyImage builds a widget from base64 and rejects garbage', () {
      final api = buildApi({ExtensionPermission.feed});
      // 1x1 transparent PNG.
      const pixel =
          'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAA'
          'AADUlEQVR42mNkYPhfDwAChwGA60e6kgAAAABJRU5ErkJggg==';
      expect(api.storyImage(pixel), isA<Widget>());
      expect(() => api.storyImage('not base64!'), throwsA(isA<ArgumentError>()));
      expect(() => api.storyImage(''), throwsA(isA<ArgumentError>()));
      final ungranted = buildApi({});
      expect(() => ungranted.storyImage(pixel),
          throwsA(isA<ExtensionPermissionException>()));
    });

    test('chat without the grant throws', () {
      final api = buildApi({});
      expect(() => api.friends(),
          throwsA(isA<ExtensionPermissionException>()));
      expect(() => api.conversations(),
          throwsA(isA<ExtensionPermissionException>()));
      expect(() => api.groups(),
          throwsA(isA<ExtensionPermissionException>()));
      expect(() => api.sendMessage('peer', 'hi'),
          throwsA(isA<ExtensionPermissionException>()));
    });

    test('chat with the grant reads friends, threads and groups', () async {
      final api = buildApi({ExtensionPermission.chat});
      expect(api.friends, returnsNormally);
      expect(api.conversations, returnsNormally);
      expect(api.groups, returnsNormally);
      expect(api.messages('nobody'), isEmpty);
    });

    test('sendMessage rejects an empty or oversized text', () async {
      final api = buildApi({ExtensionPermission.chat});
      expect(() => api.sendMessage('peer', '  '), throwsA(isA<ArgumentError>()));
      expect(() => api.sendMessage('peer', 'x' * 1001),
          throwsA(isA<ArgumentError>()));
    });

    test('createGroup rejects an empty name and no members', () async {
      final api = buildApi({ExtensionPermission.chat});
      expect(() => api.createGroup('  '), throwsA(isA<ArgumentError>()));
      expect(() => api.createGroup('name'), throwsA(isA<ArgumentError>()));
    });

    test('peer identity, nearby peers and presence with the chat grant',
        () async {
      final api = buildApi({});
      expect(() => api.myPeerId,
          throwsA(isA<ExtensionPermissionException>()));
      expect(() => api.nearbyPeers(),
          throwsA(isA<ExtensionPermissionException>()));
      final granted = buildApi({ExtensionPermission.chat});
      expect(granted.myPeerId, isA<String>());
      expect(granted.nearbyPeers(), isEmpty);
      expect(granted.friendPresence(), isEmpty);
      expect(granted.relayPending, isA<int>());
      await granted.probeFriends();
      await granted.loadRelay();
    });

    test('profile writes: handle, name and availability', () async {
      final api = buildApi({});
      expect(() => api.setUserHandle('x'),
          throwsA(isA<ExtensionPermissionException>()));
      final granted = buildApi({ExtensionPermission.profile});
      await granted.setUserHandle('@maria.saves');
      expect(granted.userHandle, 'maria.saves');
      await granted.setUserName('Maria');
      expect(granted.userName, 'Maria');
      await granted.setAvailability('Working');
      expect(granted.availability, 'Working');
      expect(granted.inviteLink, contains('buckme'));
      expect(granted.savingsGoal, isA<double>());
      // Validation.
      expect(() => granted.setUserHandle('bad handle!'),
          throwsA(isA<ArgumentError>()));
      expect(() => granted.setUserName('  '), throwsA(isA<ArgumentError>()));
      expect(() => granted.setAvailability('x' * 81),
          throwsA(isA<ArgumentError>()));
    });

    test('location without the grant throws', () {
      final api = buildApi({});
      expect(() => api.nearbyFriends(),
          throwsA(isA<ExtensionPermissionException>()));
    });

    test('social without the grant throws, with it the board reads', () {
      final api = buildApi({});
      expect(() => api.communityPosts(),
          throwsA(isA<ExtensionPermissionException>()));
      expect(() => api.communityEvents(),
          throwsA(isA<ExtensionPermissionException>()));
      final granted = buildApi({ExtensionPermission.social});
      expect(granted.communityPosts, returnsNormally);
      expect(granted.communityEvents, returnsNormally);
    });

    test('errands without the grant throw, with it they read and write',
        () async {
      final api = buildApi({});
      expect(() => api.errands(),
          throwsA(isA<ExtensionPermissionException>()));
      expect(() => api.postErrand(title: 'x'),
          throwsA(isA<ExtensionPermissionException>()));
      final granted = buildApi({ExtensionPermission.social});
      expect(granted.errands(), isEmpty);
      final errand = await granted.postErrand(title: 'Pick up bread');
      expect(errand['title'], 'Pick up bread');
      expect(errand['mine'], true);
      expect(errand['status'], 'open');
      expect(granted.errands(), hasLength(1));
      expect(await granted.acceptErrand(errand['id'] as String), isTrue);
      expect(granted.errands().single['status'], 'accepted');
      expect(
          await granted.completeErrand(errand['id'] as String), isTrue);
      expect(granted.errands().single['status'], 'done');
      expect(await granted.reopenErrand(errand['id'] as String), isTrue);
      expect(granted.errands().single['status'], 'open');
      await granted.removeErrand(errand['id'] as String);
      expect(granted.errands(), isEmpty);
      expect(() => granted.postErrand(title: '  '),
          throwsA(isA<ArgumentError>()));
    });

    test('carpools read and write with the social grant', () async {
      final granted = buildApi({ExtensionPermission.social});
      expect(granted.carpools(), isEmpty);
      final ride = await granted.offerRide(
          fromLabel: 'Home', toLabel: 'Airport', seats: 2);
      expect(ride['seats'], 2);
      expect(ride['seatsLeft'], 2);
      expect(ride['mine'], true);
      expect(granted.carpools(), hasLength(1));
      expect(await granted.claimSeat(ride['id'] as String), isTrue);
      expect(granted.carpools().single['seatsLeft'], 1);
      expect(granted.carpools().single['rider'], true);
      expect(await granted.releaseSeat(ride['id'] as String), isTrue);
      expect(granted.carpools().single['rider'], false);
      await granted.removeCarpool(ride['id'] as String);
      expect(granted.carpools(), isEmpty);
      expect(() => granted.offerRide(fromLabel: 'Home', toLabel: ' '),
          throwsA(isA<ArgumentError>()));
      expect(
          () => granted.offerRide(
              fromLabel: 'a', toLabel: 'b', seats: 9),
          throwsA(isA<ArgumentError>()));
    });

    test('pools read and write with the social grant', () async {
      final granted = buildApi({ExtensionPermission.social});
      expect(granted.pools(), isEmpty);
      final pool = await granted.createPool(
          title: 'Rice', unitPrice: 10, targetQty: 20, soloPrice: 14);
      expect(pool['targetQty'], 20);
      expect(pool['myQty'], 0);
      expect(pool['mine'], true);
      expect(pool['savings'], 0);
      expect(granted.pools(), hasLength(1));
      expect(await granted.joinPool(pool['id'] as String, 4), isTrue);
      expect(granted.pools().single['myQty'], 4);
      expect(granted.pools().single['totalQty'], 4);
      expect((granted.pools().single['savings'] as num).toDouble(), 16);
      expect(await granted.leavePool(pool['id'] as String), isTrue);
      expect(granted.pools().single['myQty'], 0);
      expect(await granted.closePool(pool['id'] as String), isTrue);
      expect(granted.pools().single['closed'], true);
      await granted.removePool(pool['id'] as String);
      expect(granted.pools(), isEmpty);
      expect(() => granted.createPool(title: 'x', unitPrice: 0, targetQty: 5),
          throwsA(isA<ArgumentError>()));
      expect(
          () => granted.joinPool('x', 0), throwsA(isA<ArgumentError>()));
    });

    test('prices read and write with the social grant', () async {
      final granted = buildApi({ExtensionPermission.social});
      expect(granted.prices(), isEmpty);
      final price = await granted.sharePrice(
          item: 'Rice', store: 'Central market', price: 25);
      expect(price['price'], 25);
      expect(price['mine'], true);
      expect(granted.prices(), hasLength(1));
      expect(granted.prices().single['groupKey'], 'rice');
      await granted.removePrice(price['id'] as String);
      expect(granted.prices(), isEmpty);
      expect(
          () => granted.sharePrice(
              item: ' ', store: 'x', price: 1),
          throwsA(isA<ArgumentError>()));
      expect(
          () => granted.sharePrice(
              item: 'x', store: 'y', price: 0),
          throwsA(isA<ArgumentError>()));
    });

    test('sou-sous read and write with the transactions grant', () async {
      final granted = buildApi({ExtensionPermission.transactions});
      expect(granted.souSous(), isEmpty);
      final club = await granted.createSouSou(
          name: 'Work', amount: 50, members: ['You', 'Maria']);
      expect(club['pot'], 100);
      expect(club['paidCount'], 0);
      expect(club['nextRecipientName'], 'You');
      expect(granted.souSous(), hasLength(1));
      final updated = await granted.setSouSouMemberPaid(
          club['id'] as String,
          ((club['members'] as List).first as Map<String, dynamic>)['id']
              as String,
          true);
      expect(updated['paidCount'], 1);
      // The payout needs every member paid in.
      await expectLater(
          granted.recordSouSouPayout(club['id'] as String), throwsStateError);
      await granted.markSouSouAllPaid(club['id'] as String);
      final paid =
          await granted.recordSouSouPayout(club['id'] as String);
      expect(paid['paidCount'], 0);
      expect((paid['payouts'] as List), hasLength(1));
      expect(paid['nextRecipientName'], 'Maria');
      final closed =
          await granted.setSouSouArchived(club['id'] as String, true);
      expect(closed['archived'], true);
      await granted.deleteSouSou(club['id'] as String);
      expect(granted.souSous(), isEmpty);
      expect(
          () => granted.createSouSou(
              name: 'x', amount: 10, members: ['You']),
          throwsA(isA<ArgumentError>()));
    });

    test('no-spend stats, zones and the alert toggle with the grant',
        () async {
      final data = AppData();
      // The alert toggle defaults to on; the test asserts the off path.
      await data.setSpendZoneAlerts(false);
      final granted = buildApi({ExtensionPermission.transactions});
      final stats = granted.noSpendStats();
      expect(stats['currentStreak'], 0);
      expect(stats['hasLedger'], false);
      expect(granted.spendZones(), isEmpty);
      expect(granted.spendZoneAlerts, isFalse);
      await granted.setSpendZoneAlerts(true);
      expect(granted.spendZoneAlerts, isTrue);
      final zone = await granted.addSpendZone(
          name: 'Mall', lat: 17.5, lng: -88.2, radius: 300);
      expect(zone['name'], 'Mall');
      expect(zone['radius'], 300);
      expect(granted.spendZones(), hasLength(1));
      await granted.removeSpendZone(zone['id'] as String);
      expect(granted.spendZones(), isEmpty);
      await granted.setSpendZoneAlerts(false);
      expect(granted.spendZoneAlerts, isFalse);
      expect(
          () => granted.addSpendZone(name: ' ', lat: 1, lng: 1),
          throwsA(isA<ArgumentError>()));
      // Without the grant everything throws.
      final api = buildApi({});
      expect(() => api.noSpendStats(),
          throwsA(isA<ExtensionPermissionException>()));
      expect(() => api.spendZones(),
          throwsA(isA<ExtensionPermissionException>()));
    });

    test('commute reads, logs and deletes with the transactions grant',
        () async {
      final granted = buildApi({ExtensionPermission.transactions});
      expect((granted.commute()['trips'] as List), isEmpty);
      final summary = await granted.logCommuteTrip(
          from: 'Home', to: 'Work', minutes: 30, cost: 5);
      expect((summary['trips'] as List), hasLength(1));
      expect(summary['totalCost'], 5);
      expect(summary['totalMinutes'], 30);
      // The trip cost lands in the ledger (title "Commute: Home → Work").
      expect(
          AppData.instance.transactions
              .where((t) => t.title == 'Commute: Home → Work'),
          isNotEmpty);
      final again = await granted.logCommuteTrip(
          from: 'Home', to: 'Work', minutes: 30, cost: 5);
      expect(((again['trips'] as List).single)['count'], 2);
      final trip = (again['trips'] as List).single;
      final after = await granted.removeCommuteTrip(trip['id'] as String);
      expect((after['trips'] as List), isEmpty);
      expect(after['totalCost'], 0);
      expect(
          () => granted.logCommuteTrip(
              from: ' ', to: 'x', minutes: 1, cost: 1),
          throwsA(isA<ArgumentError>()));
    });

    test('money-planning extras read and write with the grant', () async {
      final api = buildApi({});
      expect(() => api.budgets,
          throwsA(isA<ExtensionPermissionException>()));
      expect(() => api.recurring(),
          throwsA(isA<ExtensionPermissionException>()));
      final granted = buildApi({ExtensionPermission.transactions});

      // Budgets
      expect(granted.budgets, isEmpty);
      await granted.setBudget('food', 100);
      expect(granted.budgets['food'], 100);
      await granted.setBudget('food', 0);
      expect(granted.budgets, isEmpty);

      // Recurring: add, pay (ledger + checking), remove
      expect(granted.recurring(), isEmpty);
      final rec = await granted.addRecurring(
          title: 'Rent', amount: 200, category: 'bills', intervalDays: 30);
      expect(granted.recurring(), hasLength(1));
      final checkingBefore = AppData.instance.checkingBalance;
      final paid = await granted.payRecurring(rec['id'] as String);
      expect(paid['id'], rec['id']);
      expect(paid['amount'], 200);
      expect(AppData.instance.checkingBalance, checkingBefore - 200);
      expect(
          AppData.instance.transactions
              .where((t) => t.title == 'Rent'),
          isNotEmpty);
      await granted.removeRecurring(rec['id'] as String);
      expect(granted.recurring(), isEmpty);

      // Challenges, wishlist, pledges
      final challenge = await granted.addChallenge(
          title: '52 weeks', target: 1378, kind: 'weekly52');
      expect(challenge['weekNumber'], isA<int>());
      await granted.removeChallenge(challenge['id'] as String);
      expect(granted.challenges(), isEmpty);

      final wish = await granted.addWish(title: 'Bike', price: 300);
      expect(wish['bought'], false);
      expect((await granted.toggleWishBought(wish['id'] as String))['bought'],
          true);
      await granted.removeWish(wish['id'] as String);
      expect(granted.wishlist(), isEmpty);

      final pledge = await granted.addPledge(name: 'Ana', pledged: 100);
      final given = await granted.givePledge(pledge['id'] as String, 25);
      expect(given['given'], 25);
      await granted.removePledge(pledge['id'] as String);
      expect(granted.pledges(), isEmpty);

      // Round-ups and the streak summary
      expect(granted.roundUp()['enabled'], isA<bool>());
      await granted.setRoundUpEnabled(true);
      await granted.setRoundUpStep(1.0);
      expect(granted.roundUp()['step'], 1.0);
      expect(await granted.sweepRoundUpPot(), isA<double>());
      expect(granted.savingsProgress['streakDays'], isA<int>());
    });

    test('tips read, manage and generate with the tips grant', () async {
      final api = buildApi({});
      expect(() => api.tips(),
          throwsA(isA<ExtensionPermissionException>()));
      final granted = buildApi({ExtensionPermission.tips});
      expect(granted.tips(), isEmpty);
      expect(granted.tipsAutoEnabled, isA<bool>());
      await granted.setTipsAuto(true);
      expect(granted.tipsAutoEnabled, isTrue);
      await granted.setTipsAuto(false);
      expect(granted.tipsAutoEnabled, isFalse);
      // No chat model is loaded in tests: generation reports that instead
      // of inventing a tip.
      expect(await granted.tipsModelReady, isFalse);
      expect(await granted.generateTip(), 'no_model');
      await granted.clearTips();
    });

    test('balances can be set and moved with the transactions grant',
        () async {
      final api = buildApi({});
      expect(() => api.setCheckingBalance(1),
          throwsA(isA<ExtensionPermissionException>()));
      final granted = buildApi({ExtensionPermission.transactions});
      await granted.setCheckingBalance(150, title: 'Set in test');
      expect(AppData.instance.checkingBalance, 150);
      expect(
          AppData.instance.transactions
              .where((t) => t.title == 'Set in test'),
          isNotEmpty);
      await granted.setSavingsBalance(20, title: 'Savings in test');
      expect(AppData.instance.savingsBalance, 20);
      await granted.setSavingsGoal(500);
      expect(AppData.instance.savingsGoal, 500);
      final moved = await granted.buckYourself(50);
      expect(moved, 50);
      expect(AppData.instance.checkingBalance, 100);
      expect(AppData.instance.savingsBalance, 70);
      expect(() => granted.buckYourself(999999),
          throwsA(isA<StateError>()));
    });

    test('bus reminders and updates with their grants', () async {
      final api = buildApi({});
      expect(() => api.busReminders(),
          throwsA(isA<ExtensionPermissionException>()));
      expect(() => api.installedVersion(),
          throwsA(isA<ExtensionPermissionException>()));
      expect(() => api.installUpdate('a.apk'),
          throwsA(isA<ExtensionPermissionException>()));
      final rem = buildApi({ExtensionPermission.reminders});
      expect(await rem.busReminders(), isEmpty);
      await rem.cancelAllBusReminders();
      // The version and installer go through Android plugins that the test
      // host does not provide, so only the argument check is exercised.
      final upd = buildApi({ExtensionPermission.updates});
      expect(() => upd.installUpdate(' '), throwsA(isA<ArgumentError>()));
    });

    test('safety check-ins arm and confirm with the safety grant', () async {
      final api = buildApi({});
      expect(() => api.safetyCheckIns(),
          throwsA(isA<ExtensionPermissionException>()));
      final granted = buildApi({ExtensionPermission.safety});
      expect(granted.safetyCheckIns(), isEmpty);
      expect(await granted.armSafety(minutes: 30, contactPeerIds: []),
          isNull);
      await granted.clearSafety('nope');
    });

    test('help requests post and answer with the help grant', () async {
      final api = buildApi({});
      expect(() => api.helpRequests(),
          throwsA(isA<ExtensionPermissionException>()));
      expect(
          () => api.postHelpRequest(title: 'x', kind: 'ride'),
          throwsA(isA<ExtensionPermissionException>()));
      final granted = buildApi({ExtensionPermission.help});
      expect(granted.helpRequests(), isEmpty);
      final posted = await granted.postHelpRequest(
          title: 'Ride to the airport', kind: 'ride', detail: 'Friday 6am');
      expect(posted['title'], 'Ride to the airport');
      expect(posted['kind'], 'ride');
      expect(posted['status'], 'open');
      expect(granted.helpRequests(), hasLength(1));
      await granted.removeHelp(posted['id'] as String);
      expect(granted.helpRequests(), isEmpty);
    });

    test('receipt archive and splits with the receipts grant', () async {
      final api = buildApi({});
      expect(() => api.receiptSplits(),
          throwsA(isA<ExtensionPermissionException>()));
      expect(() => api.splitFriends(),
          throwsA(isA<ExtensionPermissionException>()));
      final granted = buildApi({ExtensionPermission.receipts});
      expect(await granted.receipts(), isEmpty);
      expect(granted.receiptSplits(), isEmpty);
      expect(granted.splitFriends(), isEmpty);
      // No splits exist, so marking one reports that it is gone.
      expect(await granted.markReceiptSplitPaid('nope', 'peer', true),
          isFalse);
      expect(await granted.removeReceiptSplit('nope'), isFalse);
      await granted.clearReceipts();
    });

    test('private files stay inside the extension folder', () async {
      final api = buildApi({});
      expect(() => api.listFiles(),
          throwsA(isA<ExtensionPermissionException>()));
      final granted = buildApi({ExtensionPermission.files});
      // The folder itself needs path_provider (an Android plugin), so the
      // test host cannot reach the disk. Everything that must be refused
      // before touching it still can be.
      for (final bad in ['../secret', '/etc/passwd', 'C:/x', 'a/../../b', '']) {
        expect(() => granted.readFile(bad), throwsA(isA<ArgumentError>()));
        expect(() => granted.writeFile(bad, 'x'),
            throwsA(isA<ArgumentError>()));
        expect(() => granted.deleteFile(bad), throwsA(isA<ArgumentError>()));
      }
    });

    test('media ops need the media grant', () {
      final api = buildApi({});
      expect(() => api.createVideo('https://example.com/a.m3u8'),
          throwsA(isA<ExtensionPermissionException>()));
      expect(() => api.videoState('vid-1'),
          throwsA(isA<ExtensionPermissionException>()));
      expect(() => api.videoPlayer('vid-1'),
          throwsA(isA<ExtensionPermissionException>()));
      final granted = buildApi({ExtensionPermission.media});
      expect(() => granted.createVideo('file:///x'),
          throwsA(isA<ArgumentError>()));
      final id = granted.createVideo('https://example.com/a.m3u8');
      expect(granted.videoState(id)['position'], 0);
      expect(
          () => granted.createVideo('https://example.com/b.m3u8',
              headers: {'Referer': 'https://ref.test\r\nX: y'}),
          throwsA(isA<ArgumentError>()));
      final withHeaders = granted.createVideo('https://example.com/b.m3u8',
          headers: {'Referer': 'https://ref.test/'});
      expect(granted.videoState(withHeaders)['position'], 0);
      expect(() => granted.videoPlayer('vid-404'),
          throwsA(isA<ArgumentError>()));
    });

    test('network images need the network grant and an https url', () {
      final api = buildApi({});
      expect(() => api.poster('https://example.com/a.png'),
          throwsA(isA<ExtensionPermissionException>()));
      final granted = buildApi({ExtensionPermission.network});
      for (final bad in [
        'http://example.com/a.png',
        'file:///x',
        'not a url',
        'https://example.com/a.png#frag',
      ]) {
        expect(() => granted.poster(bad), throwsA(isA<ArgumentError>()));
      }
    });

    test('opening links needs the navigation grant and only takes buckme links',
        () async {
      final api = buildApi({});
      await expectLater(api.openUrl('buckme://media?url=x'),
          throwsA(isA<ExtensionPermissionException>()));
      final granted = buildApi({ExtensionPermission.navigation});
      for (final bad in [
        'https://example.com',
        'file:///x',
        'javascript:alert(1)',
        'nope',
      ]) {
        expect(await granted.openUrl(bad), isFalse);
      }
    });

    test('extractMedia needs the network grant and an https url', () async {
      final api = buildApi({});
      await expectLater(api.extractMedia('https://www.mediafire.com/file/x'),
          throwsA(isA<ExtensionPermissionException>()));
      final granted = buildApi({ExtensionPermission.network});
      for (final bad in [
        'http://example.com/a',
        'file:///x',
        'not a url',
        'https://example.com/a#frag',
      ]) {
        await expectLater(
            granted.extractMedia(bad), throwsA(isA<ArgumentError>()));
      }
    });

    test('extractMedia runs the native extractor with the stubbed client',
        () async {
      final api = buildApi({ExtensionPermission.network});
      final pages = {
        'https://www.mediafire.com/file/abc/film':
            '<div class="dl-btn-label">Film 1080p</div>'
                '<a id="downloadButton" '
                'href="https://download.mediafire.com/film.mp4">'
                'Download</a>',
      };
      api.clientFactory =
          () => MockClient((request) async => http.Response(pages[request.url.toString()] ?? '', 200));
      final media =
          await api.extractMedia('https://www.mediafire.com/file/abc/film');
      final links = (media['links'] as List).cast<Map<String, dynamic>>();
      expect(links.single['source'], 'Mediafire');
      expect(links.single['url'], 'https://download.mediafire.com/film.mp4');
      expect(links.single['quality'], 1080);
      expect(links.single['isM3u8'], false);
      expect(links.single['headers'], isEmpty);
      expect(media['subtitles'], isEmpty);
    });

    test('extractMedia returns caption tracks and link headers', () async {
      final api = buildApi({ExtensionPermission.network});
      const page = '<script>jwplayer("v").setup({'
          'sources: [{ file: "https://cdn.test/master.m3u8", label: "720p" }],'
          'tracks: [{ file: "https://cdn.test/en.vtt", kind: "captions", '
          'label: "English" }]'
          '});</script>';
      api.clientFactory = () => MockClient((request) async =>
          http.Response(request.url.host == 'www.jwplayer.com' ? page : '', 200));
      final media =
          await api.extractMedia('https://www.jwplayer.com/embed/1');
      final links = (media['links'] as List).cast<Map<String, dynamic>>();
      expect(links.single['url'], 'https://cdn.test/master.m3u8');
      expect(links.single['headers'], {'Referer': 'https://www.jwplayer.com/embed/1'});
      final subs = (media['subtitles'] as List).cast<Map<String, dynamic>>();
      expect(subs.single['url'], 'https://cdn.test/en.vtt');
      expect(subs.single['label'], 'English');
      expect(subs.single['kind'], 'captions');
    });

    test('location snapshot and distance with the location grant', () {
      final api = buildApi({});
      expect(() => api.locationSnapshot(),
          throwsA(isA<ExtensionPermissionException>()));
      expect(
          () => api.distanceMeters(
              fromLat: 0, fromLng: 0, toLat: 1, toLng: 1),
          throwsA(isA<ExtensionPermissionException>()));
      final granted = buildApi({ExtensionPermission.location});
      // ~111 km for one degree of latitude.
      final d = granted.distanceMeters(
          fromLat: 17, fromLng: -88, toLat: 18, toLng: -88);
      expect(d, greaterThan(100000));
      expect(d, lessThan(115000));
    });
  });

  group('manager', () {
    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      await ExtensionManager.instance.uninstall('com.example.weather');
    });

    Map<String, String> bundle({
      String entry = 'Widget build(BuildContext c) => const SizedBox();',
    }) =>
        {
          'manifest.json': _validManifest,
          'lib/main.dart': entry,
        };

    test('a complete bundle installs and lists', () async {
      final sources = bundle();
      final error =
          await ExtensionManager.instance.install(sources: sources);
      expect(error, isNull);
      final ext = ExtensionManager.instance.byId('com.example.weather');
      expect(ext, isNotNull);
      expect(ext!.enabled, isTrue);
      expect(ext.manifest.name, 'Weather');
    });

    test('a bundle without a manifest is rejected', () async {
      final error = await ExtensionManager.instance
          .install(sources: {'lib/main.dart': 'x'});
      expect(error, contains('manifest'));
    });

    test('a bundle whose entrypoint is missing is rejected', () async {
      final sources = bundle();
      sources.remove('lib/main.dart');
      final error =
          await ExtensionManager.instance.install(sources: sources);
      expect(error, contains('entrypoint'));
    });

    test('extra source files are stored with the bundle', () async {
      final sources = bundle();
      sources['lib/helper.dart'] = 'int helper() => 1;';
      final error =
          await ExtensionManager.instance.install(sources: sources);
      expect(error, isNull);
      expect(
          ExtensionManager.instance
              .byId('com.example.weather')!
              .sources['lib/helper.dart'],
          'int helper() => 1;');
    });

    test('disable then enable flips the record, uninstall removes it',
        () async {
      final sources = bundle();
      await ExtensionManager.instance.install(sources: sources);
      await ExtensionManager.instance.setEnabled('com.example.weather', false);
      expect(
          ExtensionManager.instance.byId('com.example.weather')!.enabled,
          isFalse);
      await ExtensionManager.instance.setEnabled('com.example.weather', true);
      expect(
          ExtensionManager.instance.byId('com.example.weather')!.enabled,
          isTrue);
      await ExtensionManager.instance.uninstall('com.example.weather');
      expect(ExtensionManager.instance.byId('com.example.weather'), isNull);
    });

    test('only enabled extensions contribute to shell slots', () async {
      const contributing = '''
{
  "id": "com.example.shell",
  "name": "Shell",
  "version": "1.0.0",
  "description": "Adds shell entries.",
  "publisher": "Example Developer",
  "entrypoint": "lib/main.dart",
  "extensionApiVersion": 1,
  "permissions": [],
  "contributes": {
    "items": [
      {"slot": "nav.item", "label": "Tools", "icon": "add"},
      {"slot": "bucks.card", "title": "Tools", "icon": "add"},
      {"slot": "feed.appBarAction", "label": "Tools", "icon": "add"},
      {"slot": "profile.action", "label": "Tools", "icon": "add"}
    ]
  }
}
''';
      await ExtensionManager.instance.uninstall('com.example.shell');
      await ExtensionManager.instance.install(sources: {
        'manifest.json': contributing,
        'lib/main.dart': 'Widget build(BuildContext c) => const SizedBox();',
      });
      expect(ExtensionManager.instance.navContributors, hasLength(1));
      expect(ExtensionManager.instance.homeCardContributors, hasLength(1));
      expect(ExtensionManager.instance.contributorsTo('feed.appBarAction'),
          hasLength(1));
      expect(ExtensionManager.instance.contributorsTo('profile.action'),
          hasLength(1));
      await ExtensionManager.instance.setEnabled('com.example.shell', false);
      expect(ExtensionManager.instance.navContributors, isEmpty);
      expect(ExtensionManager.instance.homeCardContributors, isEmpty);
      expect(ExtensionManager.instance.contributorsTo('feed.appBarAction'),
          isEmpty);
      await ExtensionManager.instance.uninstall('com.example.shell');
    });

    test('the revision notifier bumps on every change', () async {
      final before = ExtensionManager.instance.revision.value;
      await ExtensionManager.instance.install(sources: bundle());
      expect(ExtensionManager.instance.revision.value,
          greaterThan(before));
      final afterInstall = ExtensionManager.instance.revision.value;
      await ExtensionManager.instance.uninstall('com.example.weather');
      expect(ExtensionManager.instance.revision.value,
          greaterThan(afterInstall));
    });

    test('reinstalling the same id replaces the record (an update)', () async {
      final sources = bundle();
      await ExtensionManager.instance.install(sources: sources);
      final updated = bundle(entry: '// v2');
      final error =
          await ExtensionManager.instance.install(sources: updated);
      expect(error, isNull);
      expect(ExtensionManager.instance.installed.length, 1);
      expect(
          ExtensionManager.instance
              .byId('com.example.weather')!.sources['lib/main.dart'],
          '// v2');
    });

    test('records persist across a manager reload', () async {
      final sources = bundle();
      await ExtensionManager.instance.install(sources: sources);
      await ExtensionManager.instance.reload();
      expect(ExtensionManager.instance.byId('com.example.weather'), isNotNull);
    });

    test('revoking a permission removes it from the effective grants',
        () async {
      final sources = bundle();
      await ExtensionManager.instance.install(sources: sources);
      // The manifest grants network and notifications.
      expect(
          ExtensionManager.instance
              .grantsForSync('com.example.weather')
              .allows(ExtensionPermission.network),
          isTrue);
      expect(
          await ExtensionManager.instance.revokePermission(
              'com.example.weather', ExtensionPermission.network),
          isTrue);
      final grants =
          ExtensionManager.instance.grantsForSync('com.example.weather');
      expect(grants.allows(ExtensionPermission.network), isFalse);
      // The other grant is untouched.
      expect(grants.allows(ExtensionPermission.notifications), isTrue);
      // Restoring gives it back.
      await ExtensionManager.instance.restorePermission(
          'com.example.weather', ExtensionPermission.network);
      expect(
          ExtensionManager.instance
              .grantsForSync('com.example.weather')
              .allows(ExtensionPermission.network),
          isTrue);
    });

    test('revoking a permission the extension never had is a no-op', () async {
      final sources = bundle();
      await ExtensionManager.instance.install(sources: sources);
      expect(
          await ExtensionManager.instance.revokePermission(
              'com.example.weather', ExtensionPermission.storage),
          isFalse);
    });

    test('revocations persist across a reload', () async {
      final sources = bundle();
      await ExtensionManager.instance.install(sources: sources);
      await ExtensionManager.instance.revokePermission(
          'com.example.weather', ExtensionPermission.network);
      await ExtensionManager.instance.reload();
      expect(
          ExtensionManager.instance
              .grantsForSync('com.example.weather')
              .allows(ExtensionPermission.network),
          isFalse);
    });

    test('uninstalling clears the revocations', () async {
      final sources = bundle();
      await ExtensionManager.instance.install(sources: sources);
      await ExtensionManager.instance.revokePermission(
          'com.example.weather', ExtensionPermission.network);
      await ExtensionManager.instance.uninstall('com.example.weather');
      // Reinstalling starts with a clean grant set.
      await ExtensionManager.instance.install(sources: sources);
      expect(
          ExtensionManager.instance
              .grantsForSync('com.example.weather')
              .allows(ExtensionPermission.network),
          isTrue);
    });

    test('uninstalling forgets the live host API for the extension', () async {
      final sources = bundle();
      await ExtensionManager.instance.install(sources: sources);
      final api = ExtensionHostApi(
          extensionId: 'com.example.weather',
          grants: const ExtensionGrants({}));
      ExtensionApiRegistry.instance.register(api);
      expect(
          ExtensionApiRegistry.instance.lookup('com.example.weather'), same(api));
      await ExtensionManager.instance.uninstall('com.example.weather');
      expect(
          ExtensionApiRegistry.instance.lookup('com.example.weather'), isNull);
    });
  });

  group('online subscription gating', () {
    const gatedManifest = ExtensionManifest(
      id: 'com.example.gated',
      name: 'Gated',
      version: '1.0.0',
      description: 'Online subscription extension',
      publisher: 'Test',
      entrypoint: 'lib/main.dart',
      permissions: [ExtensionPermission.network],
      apiVersion: 1,
      access: ExtensionAccess(
        publicKey: 'GjUNXa3G-0Vs3r0UtYJvAGRYZs_ML97W9rHmWIYpe78',
      ),
    );

    tearDown(() {
      ExtensionOnlineAccess.instance.debugClearAll();
    });

    test('host network calls need a verified online session when gated',
        () async {
      final api = ExtensionHostApi(
        extensionId: gatedManifest.id,
        grants: const ExtensionGrants({ExtensionPermission.network}),
        onlineRequired: true,
      );
      api.clientFactory =
          () => MockClient((request) async => http.Response('ok', 200));
      await expectLater(
        api.httpRequest('https://example.com/feed'),
        throwsA(isA<ExtensionOnlineRequiredException>()),
      );

      final session = ExtensionOnlineAccess.instance
          .debugForce(gatedManifest, ExtensionOnlinePhase.offline,
              message: 'offline');
      await expectLater(
        api.fetch('https://example.com/feed'),
        throwsA(isA<ExtensionOnlineRequiredException>()),
      );

      session.debugSetPhase(ExtensionOnlinePhase.verifying);
      await expectLater(
        api.fetch('https://example.com/feed'),
        throwsA(isA<ExtensionOnlineRequiredException>()),
      );

      session.debugSetPhase(ExtensionOnlinePhase.verified);
      expect(await api.fetch('https://example.com/feed'), 'ok');
    });

    test('free extensions (no access block) are not gated', () async {
      final api = ExtensionHostApi(
        extensionId: 'com.example.free',
        grants: const ExtensionGrants({ExtensionPermission.network}),
      );
      api.clientFactory =
          () => MockClient((request) async => http.Response('free', 200));
      expect(await api.fetch('https://example.com/feed'), 'free');
    });

    test('media calls refuse to run while the subscription is not verified',
        () async {
      final manifest = ExtensionManifest.parse(
        _validManifest
            .replaceAll('com.example.weather', gatedManifest.id)
            .replaceAll(
              '"permissions": ["network", "notifications"]',
              '"permissions": ["network"], '
                  '"access": {"publicKey": "${gatedManifest.access!.publicKey}"}',
            ),
      ).$1!;
      await expectLater(
        ExtensionRuntime.instance.invokeMedia(
          manifest: manifest,
          sources: const {'lib/main.dart': 'String mediaOp(String r) => "";'},
          grants: const ExtensionGrants({ExtensionPermission.network}),
          requestJson: '{"op":"providers"}',
        ),
        throwsA(isA<ExtensionOnlineRequiredException>()),
      );
    });
  });
}

String _reqHeader(http.BaseRequest request, String name) {
  for (final entry in request.headers.entries) {
    if (entry.key.toLowerCase() == name.toLowerCase()) return entry.value;
  }
  return '';
}
