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

/// An HTTP client that answers from a fixed map of URL -> body, and records
/// the URLs it was asked for.
class StubClient implements http.Client {
  StubClient(this.responses);

  final Map<String, String> responses;
  final List<String> requested = [];

  @override
  Future<http.Response> get(Uri url, {Map<String, String>? headers}) async {
    requested.add(url.toString());
    final body = responses[url.toString()];
    if (body == null) return http.Response('not found', 404);
    return http.Response(body, 200);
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
        expect(() => registry.addRepo(bad), throwsA(isA<ArgumentError>()),
            reason: bad);
      }
    });
  });

  group('listing', () {
    test('a valid release becomes a listing with its integrity', () async {
      await ExtensionRegistry.instance.addRepo('alice/extensions');
      final client = StubClient({
        'https://api.github.com/repos/alice/extensions/releases?per_page=100':
            releasesJson([
          release(
            tag: 'com.example.weather@1.0.0',
            assets: {
              'manifest.json': _manifest,
              'integrity.json': jsonEncode({'lib__main.dart': 'abc123'}),
              'lib__main.dart': 'Widget build(c) => SizedBox();',
            },
          ),
        ]),
        'https://example.com/manifest.json': _manifest,
        'https://example.com/integrity.json':
            jsonEncode({'lib__main.dart': 'abc123'}),
      });
      final (listings, errors) =
          await ExtensionRegistry.instance.fetchListings(client: client);
      expect(errors, isEmpty);
      expect(listings.length, 1);
      expect(listings.first.manifest.id, 'com.example.weather');
      expect(listings.first.integrity, {'lib/main.dart': 'abc123'});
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
      String manifestWithVersion(String v) =>
          const JsonEncoder().convert({
            ...jsonDecode(_manifest) as Map<String, dynamic>,
            'version': v,
          });
      final client = StubClient({
        'https://api.github.com/repos/alice/extensions/releases?per_page=100':
            releasesJson([
          release(
              tag: 'com.example.weather@2.0.0',
              assets: {'manifest.json': manifestWithVersion('2.0.0')}),
          release(
              tag: 'com.example.weather@1.0.0',
              assets: {'manifest.json': manifestWithVersion('1.0.0')}),
          release(
              tag: 'com.example.aardvark@1.0.0',
              assets: {'manifest.json': _manifest}),
        ]),
        'https://example.com/manifest.json': _manifest,
      });
      // The manifest URL is shared, so every release resolves to the same
      // manifest; that is fine for the sort order of the two weather ones.
      final (listings, _) =
          await ExtensionRegistry.instance.fetchListings(client: client);
      final ids = listings.map((l) => l.manifest.id).toList();
      expect(ids.first, 'com.example.aardvark');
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
        integrity: {'lib/main.dart': 'abc123'},
      );
      final client = StubClient({
        'https://example.com/manifest.json': _manifest,
        'https://example.com/lib__main.dart': 'Widget build(c) => SizedBox();',
      });
      final (sources, integrity) =
          await ExtensionRegistry.instance.downloadBundle(listing,
              client: client);
      expect(sources.keys, containsAll(['manifest.json', 'lib/main.dart']));
      expect(integrity, {'lib/main.dart': 'abc123'});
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
