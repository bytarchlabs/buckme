// The marketplace registry: GitHub Releases discovery.
//
// A listing is only accepted when its release tag names the same
// extension id and version as its manifest (so a release cannot advertise
// one id and ship another), and the asset encoding maps bundle paths to
// release asset names (which cannot contain slashes). The tests drive the
// registry through a stubbed HTTP client, so no network is touched.

import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import 'package:buckme_savings/extensions/manifest.dart';
import 'package:buckme_savings/extensions/registry.dart';

const _manifest = '''
{
  "id": "com.example.weather",
  "name": "Weather",
  "version": "1.0.0",
  "description": "Weather forecasts.",
  "publisher": "Example Developer",
  "entrypoint": "lib/main.dart",
  "extensionApiVersion": 1,
  "permissions": ["network"]
}
''';

/// An HTTP client that answers from a fixed map of URL -> body (a String is
/// UTF-8 encoded; a List<int> is returned as raw bytes), and records the
/// URLs it was asked for.
class StubClient implements http.Client {
  StubClient(this.responses);

  final Map<String, Object> responses;
  final List<String> requested = [];

  @override
  Future<http.Response> get(Uri url, {Map<String, String>? headers}) async {
    requested.add(url.toString());
    final body = responses[url.toString()];
    if (body == null) return http.Response('not found', 404);
    if (body is List<int>) {
      return http.Response.bytes(body, 200,
          headers: const {'content-type': 'application/octet-stream'});
    }
    return http.Response(body as String, 200);
  }

  @override
  void close() {}

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

String releasesJson(List<Map<String, dynamic>> releases) =>
    jsonEncode(releases);

Map<String, dynamic> release({
  required String tag,
  Map<String, String> assets = const {},
}) =>
    {
      'tag_name': tag,
      'assets': [
        for (final e in assets.entries)
          {
            'name': e.key,
            'browser_download_url': 'https://example.com/${e.key}',
          }
      ],
    };

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
  });

  group('repo management', () {
    setUp(() async {
      // The registry is a singleton; reset its repo list between tests.
      for (final r in await ExtensionRegistry.instance.repos()) {
        await ExtensionRegistry.instance.removeRepo(r);
      }
    });

    test('repos persist and de-duplicate', () async {
      final registry = ExtensionRegistry.instance;
      await registry.addRepo('alice/extensions');
      await registry.addRepo('alice/extensions');
      expect(await registry.repos(), ['alice/extensions']);
      await registry.addRepo('bob/extensions');
      expect(await registry.repos(), ['alice/extensions', 'bob/extensions']);
      await registry.removeRepo('alice/extensions');
      expect(await registry.repos(), ['bob/extensions']);
    });

    test('a malformed repo name is rejected', () async {
      final registry = ExtensionRegistry.instance;
      for (final bad in const ['', 'justname', 'a/b/c', '../etc']) {
        await expectLater(registry.addRepo(bad), throwsArgumentError,
            reason: bad);
      }
    });

    test('a GitHub repo link is accepted and normalized', () async {
      final registry = ExtensionRegistry.instance;
      await registry.addRepo('https://github.com/alice/extensions');
      expect(await registry.repos(), ['alice/extensions']);
    });
  });

  group('repo links', () {
    test('normalizeRepo accepts owner/name and GitHub links', () {
      expect(ExtensionRegistry.normalizeRepo('alice/extensions'),
          'alice/extensions');
      for (final link in const [
        'https://github.com/alice/extensions',
        'https://github.com/alice/extensions/',
        'https://github.com/alice/extensions.git',
        'https://github.com/alice/extensions/releases',
        'https://github.com/alice/extensions/releases/tag/com.example.weather@1.0.0',
        'https://github.com/alice/extensions/tree/main',
        'http://github.com/alice/extensions',
        'github.com/alice/extensions',
        'https://www.github.com/alice/extensions',
      ]) {
        expect(ExtensionRegistry.normalizeRepo(link), 'alice/extensions',
            reason: link);
      }
    });

    test('normalizeRepo rejects other hosts and malformed refs', () {
      for (final bad in const [
        'https://gitlab.com/alice/extensions',
        'https://github.com/alice',
        'https://github.com/',
        '../etc',
        'a/b/c',
      ]) {
        expect(() => ExtensionRegistry.normalizeRepo(bad),
            throwsArgumentError,
            reason: bad);
      }
    });

    test('parseInstallLink handles buckme extension links', () {
      expect(
          ExtensionRegistry.parseInstallLink(
              'buckme://extension?repo=alice/extensions'),
          (repo: 'alice/extensions', extensionId: null));
      expect(
          ExtensionRegistry.parseInstallLink(
              'buckme://extension?repo=https://github.com/alice/extensions'),
          (repo: 'alice/extensions', extensionId: null));
      expect(
          ExtensionRegistry.parseInstallLink(
              'buckme://extension?url=https://github.com/alice/extensions&id=com.example.weather'),
          (repo: 'alice/extensions', extensionId: 'com.example.weather'));
      expect(
          ExtensionRegistry.parseInstallLink(
              'buckme://extension/alice/extensions'),
          (repo: 'alice/extensions', extensionId: null));
      expect(
          ExtensionRegistry.parseInstallLink(
              'https://github.com/alice/extensions'),
          (repo: 'alice/extensions', extensionId: null));
      expect(ExtensionRegistry.parseInstallLink('buckme://post?id=1'), isNull);
      expect(ExtensionRegistry.parseInstallLink('buckme://extension'), isNull);
      expect(
          ExtensionRegistry.parseInstallLink(
              'https://gitlab.com/alice/extensions'),
          isNull);
      expect(ExtensionRegistry.parseInstallLink(''), isNull);
    });
  });

  group('listing', () {
    setUp(() async {
      for (final r in await ExtensionRegistry.instance.repos()) {
        await ExtensionRegistry.instance.removeRepo(r);
      }
    });

    test('a valid release becomes a listing', () async {
      await ExtensionRegistry.instance.addRepo('alice/extensions');
      final client = StubClient({
        'https://api.github.com/repos/alice/extensions/releases?per_page=100':
            releasesJson([
          release(
            tag: 'com.example.weather@1.0.0',
            assets: {
              'manifest.json': _manifest,
              'lib__main.dart': 'Widget build(c) => SizedBox();',
            },
          ),
        ]),
        'https://example.com/manifest.json': _manifest,
      });
      final (listings, errors) =
          await ExtensionRegistry.instance.fetchListings(client: client);
      expect(errors, isEmpty);
      expect(listings.length, 1);
      expect(listings.first.manifest.id, 'com.example.weather');
    });

    test('a release whose tag disagrees with the manifest is skipped', () async {
      await ExtensionRegistry.instance.addRepo('alice/extensions');
      final client = StubClient({
        'https://api.github.com/repos/alice/extensions/releases?per_page=100':
            releasesJson([
          release(
            tag: 'com.example.other@1.0.0',
            assets: {'manifest.json': _manifest},
          ),
        ]),
        'https://example.com/manifest.json': _manifest,
      });
      final (listings, errors) =
          await ExtensionRegistry.instance.fetchListings(client: client);
      expect(listings, isEmpty);
      expect(errors, isEmpty);
    });

    test('a release without manifest.json is skipped', () async {
      await ExtensionRegistry.instance.addRepo('alice/extensions');
      final client = StubClient({
        'https://api.github.com/repos/alice/extensions/releases?per_page=100':
            releasesJson([
          release(tag: 'com.example.weather@1.0.0'),
        ]),
      });
      final (listings, errors) =
          await ExtensionRegistry.instance.fetchListings(client: client);
      expect(listings, isEmpty);
      expect(errors, isEmpty);
    });

    test('a failing repo reports an error and the others still load',
        () async {
      await ExtensionRegistry.instance.addRepo('alice/extensions');
      await ExtensionRegistry.instance.addRepo('bob/extensions');
      final goodRelease = release(
        tag: 'com.example.weather@1.0.0',
        assets: {'manifest.json': _manifest},
      );
      final client = StubClient({
        'https://api.github.com/repos/alice/extensions/releases?per_page=100':
            'not json',
        'https://api.github.com/repos/bob/extensions/releases?per_page=100':
            releasesJson([goodRelease]),
        'https://example.com/manifest.json': _manifest,
      });
      final (listings, errors) =
          await ExtensionRegistry.instance.fetchListings(client: client);
      expect(listings.length, 1);
      expect(errors.length, 1);
      expect(errors.first, contains('alice/extensions'));
    });

    test('listings sort by id then newest version first', () async {
      await ExtensionRegistry.instance.addRepo('alice/extensions');
      Map<String, String> manifestFor(String id, String v) => {
            'https://example.com/$id-$v.json': jsonEncode({
              ...jsonDecode(_manifest) as Map<String, dynamic>,
              'id': id,
              'version': v,
            }),
          };
      final manifests = {
        ...manifestFor('com.example.weather', '2.0.0'),
        ...manifestFor('com.example.weather', '1.0.0'),
        ...manifestFor('com.example.aardvark', '1.0.0'),
      };
      final client = StubClient({
        'https://api.github.com/repos/alice/extensions/releases?per_page=100':
            jsonEncode([
          {
            'tag_name': 'com.example.weather@2.0.0',
            'assets': [
              {
                'name': 'manifest.json',
                'browser_download_url':
                    'https://example.com/com.example.weather-2.0.0.json',
              }
            ],
          },
          {
            'tag_name': 'com.example.weather@1.0.0',
            'assets': [
              {
                'name': 'manifest.json',
                'browser_download_url':
                    'https://example.com/com.example.weather-1.0.0.json',
              }
            ],
          },
          {
            'tag_name': 'com.example.aardvark@1.0.0',
            'assets': [
              {
                'name': 'manifest.json',
                'browser_download_url':
                    'https://example.com/com.example.aardvark-1.0.0.json',
              }
            ],
          },
        ]),
        ...manifests,
      });
      final (listings, errors) =
          await ExtensionRegistry.instance.fetchListings(client: client);
      expect(errors, isEmpty);
      expect(listings.length, 3);
      // aardvark sorts before weather; the newer weather release is first
      // within the same id.
      expect(listings[0].manifest.id, 'com.example.aardvark');
      expect(listings[1].manifest.version, '2.0.0');
      expect(listings[2].manifest.version, '1.0.0');
    });

    test('version comparison handles missing segments', () {
      expect(ExtensionRegistry.compareVersions('1.0.0', '1.0.0'), 0);
      expect(ExtensionRegistry.compareVersions('2.0.0', '1.0.0'), greaterThan(0));
      expect(ExtensionRegistry.compareVersions('1.0.0', '2.0.0'), lessThan(0));
      expect(
          ExtensionRegistry.compareVersions('1.0', '1.0.0'), 0);
    });
  });

  group('bundle download', () {
    setUp(() async {
      for (final r in await ExtensionRegistry.instance.repos()) {
        await ExtensionRegistry.instance.removeRepo(r);
      }
    });

    test('asset names decode back to bundle paths', () async {
      await ExtensionRegistry.instance.addRepo('alice/extensions');
      final listing = RegistryListing(
        manifest: ExtensionManifest.parse(_manifest).$1!,
        repo: 'alice/extensions',
        tag: 'com.example.weather@1.0.0',
        assetUrls: {
          'manifest.json': 'https://example.com/manifest.json',
          'lib__main.dart': 'https://example.com/lib__main.dart',
        },
      );
      final client = StubClient({
        'https://example.com/manifest.json': _manifest,
        'https://example.com/lib__main.dart': 'Widget build(c) => SizedBox();',
      });
      final sources = await ExtensionRegistry.instance
          .downloadBundle(listing, client: client);
      expect(sources.keys, containsAll(['manifest.json', 'lib/main.dart']));
      expect(sources['lib/main.dart'],
          'Widget build(c) => SizedBox();');
    });

    test('bundle sources are decoded as UTF-8 even without a charset', () async {
      await ExtensionRegistry.instance.addRepo('alice/extensions');
      final listing = RegistryListing(
        manifest: ExtensionManifest.parse(_manifest).$1!,
        repo: 'alice/extensions',
        tag: 'com.example.weather@1.0.0',
        assetUrls: {
          'manifest.json': 'https://example.com/manifest.json',
          'lib__main.dart': 'https://example.com/lib__main.dart',
        },
      );
      const source = "Widget build(c) => Text('21°');";
      final client = StubClient({
        'https://example.com/manifest.json': utf8.encode(_manifest),
        'https://example.com/lib__main.dart': utf8.encode(source),
      });
      final sources = await ExtensionRegistry.instance
          .downloadBundle(listing, client: client);
      expect(sources['lib/main.dart'], source);
    });

    test('asset name encoding round-trips', () {
      for (final path in const [
        'lib/main.dart',
        'lib/ui/counter.dart',
        'data.json',
      ]) {
        expect(
            ExtensionRegistry.pathForAsset(
                ExtensionRegistry.assetNameFor(path)),
            path);
      }
    });
  });
}
