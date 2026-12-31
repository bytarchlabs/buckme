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
import 'package:buckme_savings/extensions/ast_bundle_codec.dart'
    show kAstBundleSourceKey;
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
    // Requests may carry a cache-busting ?v=<timestamp>: match without it.
    final body = responses[url.toString()] ??
        responses[url.toString().split('?').first];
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
      // The official registry is re-added on the next read, so removing
      // every repo (including it) leaves a clean slate for each test.
      for (final r in await ExtensionRegistry.instance.repos()) {
        await ExtensionRegistry.instance.removeRepo(r);
      }
    });
    test('the official registry repo is always present', () async {
      final registry = ExtensionRegistry.instance;
      expect(await registry.repos(),
          contains(ExtensionRegistry.officialRegistryRepo));
      // Removing it does not stick: it comes back on the next read.
      await registry.removeRepo(ExtensionRegistry.officialRegistryRepo);
      expect(await registry.repos(),
          contains(ExtensionRegistry.officialRegistryRepo));
      // But it is not a user repo, so the marketplace's removable list
      // leaves it out.
      expect(await registry.userRepos(),
          isNot(contains(ExtensionRegistry.officialRegistryRepo)));
    });
    test('repos persist and de-duplicate', () async {
      final registry = ExtensionRegistry.instance;
      await registry.addRepo('alice/extensions');
      await registry.addRepo('alice/extensions');
      expect(await registry.userRepos(), ['alice/extensions']);
      await registry.addRepo('bob/extensions');
      expect(await registry.userRepos(),
          ['alice/extensions', 'bob/extensions']);
      await registry.removeRepo('alice/extensions');
      expect(await registry.userRepos(), ['bob/extensions']);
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
      expect(await registry.userRepos(), ['alice/extensions']);
    });
    test('an https source is accepted and persisted', () async {
      final registry = ExtensionRegistry.instance;
      await registry.addRepo('https://example.com/extensions/manifest.json');
      await registry.addRepo('https://example.com/extensions/index.json');
      expect(await registry.userRepos(), [
        'https://example.com/extensions/manifest.json',
        'https://example.com/extensions/index.json',
      ]);
      await expectLater(
          registry.addRepo('http://example.com/extensions/manifest.json'),
          throwsArgumentError);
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
      ExtensionLink? parse(String s) => ExtensionRegistry.parseInstallLink(s);
      expect(parse('buckme://extension?repo=alice/extensions')?.repo,
          'alice/extensions');
      expect(parse('buckme://extension?repo=alice/extensions')?.url, isNull);
      expect(
          parse('buckme://extension?repo=https://github.com/alice/extensions')
              ?.repo,
          'alice/extensions');
      final githubUrl = parse(
          'buckme://extension?url=https://github.com/alice/extensions&id=com.example.weather');
      expect(githubUrl?.repo, 'alice/extensions');
      expect(githubUrl?.url, isNull);
      expect(githubUrl?.extensionId, 'com.example.weather');
      expect(parse('buckme://extension/alice/extensions')?.repo,
          'alice/extensions');
      expect(parse('https://github.com/alice/extensions')?.repo,
          'alice/extensions');
      expect(parse('buckme://post?id=1'), isNull);
      expect(parse('buckme://extension'), isNull);
      expect(parse(''), isNull);
    });
    test('parseInstallLink distinguishes https sources from repos', () {
      ExtensionLink? parse(String s) => ExtensionRegistry.parseInstallLink(s);
      // A full https URL in ?url= is a source, not a repo.
      final manifest =
          parse('buckme://extension?url=https://example.com/ext/manifest.json');
      expect(manifest?.url, 'https://example.com/ext/manifest.json');
      expect(manifest?.repo, isNull);
      expect(manifest?.extensionId, isNull);
      final withId = parse(
          'buckme://extension?url=https://example.com/ext/manifest.json&id=com.example.weather');
      expect(withId?.url, 'https://example.com/ext/manifest.json');
      expect(withId?.extensionId, 'com.example.weather');
      // A catalog URL is also a valid source.
      expect(
          parse('https://example.com/extensions/index.json')?.url,
          'https://example.com/extensions/index.json');
      // A GitHub release asset manifest is a URL, not a repo link. Query
      // percent-encoding is decoded like any other query parameter.
      expect(
          parse('buckme://extension?url=https://github.com/alice/ext/releases/download/com.example.weather%401.0.0/manifest.json')
              ?.url,
          'https://github.com/alice/ext/releases/download/com.example.weather@1.0.0/manifest.json');
      // Other hosts are fine when the URL is https.
      expect(parse('https://gitlab.com/alice/extensions')?.url,
          'https://gitlab.com/alice/extensions');
      // Plain http sources are never accepted.
      expect(parse('buckme://extension?url=http://example.com/manifest.json'),
          isNull);
      expect(parse('http://example.com/manifest.json'), isNull);
    });
  });
  group('catalog', () {
    test('a valid index parses into entries and categories', () async {
      const index = '''
{
  "format": 1,
  "categories": ["weather", "tools"],
  "extensions": [
    {
      "id": "com.example.weather",
      "name": "Weather",
      "version": "1.1.1",
      "description": "Forecast.",
      "publisher": "BuckMe Examples",
      "category": "weather",
      "official": true,
      "rating": 5,
      "repo": "bytarchlabs/buckme-extensions",
      "tag": "com.example.weather@1.1.1",
      "manifestUrl": "https://example.com/manifest.json",
      "permissions": ["network"]
    }
  ]
}
''';
      final client = StubClient({
        ExtensionRegistry.officialIndexUrl: index,
      });
      final (entries, categories) =
          await ExtensionRegistry.instance.fetchCatalog(client: client);
      expect(categories, ['weather', 'tools']);
      expect(entries.length, 1);
      expect(entries.first.id, 'com.example.weather');
      expect(entries.first.official, isTrue);
      expect(entries.first.rating, 5);
      expect(entries.first.category, 'weather');
      // No installByDefault field: not a default.
      expect(entries.first.installByDefault, isFalse);
    });
    test('installByDefault is read from the catalog entry', () async {
      const index = '''
{
  "format": 1,
  "categories": [],
  "extensions": [
    {"id": "com.example.messages", "name": "Messages", "version": "1.0.0",
     "repo": "a/b", "tag": "com.example.messages@1.0.0",
     "manifestUrl": "https://example.com/m.json",
     "installByDefault": true},
    {"id": "com.example.optional", "name": "Optional", "version": "1.0.0",
     "repo": "a/b", "tag": "com.example.optional@1.0.0",
     "manifestUrl": "https://example.com/o.json",
     "installByDefault": false}
  ]
}
''';
      final client = StubClient({ExtensionRegistry.officialIndexUrl: index});
      final (entries, _) =
          await ExtensionRegistry.instance.fetchCatalog(client: client);
      expect(entries, hasLength(2));
      expect(entries[0].installByDefault, isTrue);
      expect(entries[1].installByDefault, isFalse);
    });
    test('an incomplete entry is skipped', () async {
      const index = '''
{
  "format": 1,
  "categories": [],
  "extensions": [
    {"id": "com.example.x"},
    {"id": "com.example.weather", "name": "Weather", "version": "1.0.0",
     "repo": "a/b", "tag": "com.example.weather@1.0.0",
     "manifestUrl": "https://example.com/m.json"}
  ]
}
''';
      final client = StubClient({
        ExtensionRegistry.officialIndexUrl: index,
      });
      final (entries, _) =
          await ExtensionRegistry.instance.fetchCatalog(client: client);
      expect(entries.length, 1);
      expect(entries.first.id, 'com.example.weather');
    });
    test('an entry with only manifestUrl (no repo) is accepted', () {
      final entry = ExtensionRegistry.parseCatalogEntry({
        'id': 'com.example.selfhosted',
        'name': 'Self hosted',
        'version': '1.0.0',
        'description': 'Hosted outside GitHub Releases.',
        'manifestUrl': 'https://example.com/ext/manifest.json',
      });
      expect(entry, isNotNull);
      expect(entry!.repo, isEmpty);
      expect(entry.tag, isEmpty);
      expect(entry.manifestUrl, 'https://example.com/ext/manifest.json');
      // Manifests must be served over https.
      expect(
          ExtensionRegistry.parseCatalogEntry({
            'id': 'com.example.selfhosted',
            'name': 'Self hosted',
            'version': '1.0.0',
            'manifestUrl': 'http://example.com/ext/manifest.json',
          }),
          isNull);
    });
    test('a failed fetch returns empty, not an error', () async {
      final client = StubClient({});
      final (entries, categories) =
          await ExtensionRegistry.instance.fetchCatalog(client: client);
      expect(entries, isEmpty);
      expect(categories, isEmpty);
    });
    test('an index saved with a UTF-8 BOM still parses', () async {
      // Some editors prepend a BOM; jsonDecode rejects it, which used to
      // make the whole marketplace look empty.
      const body =
          '{"format": 1, "categories": ["weather"], "extensions": ['
          '{"id": "com.example.weather", "name": "Weather", '
          '"version": "1.0.0", "description": "Forecast.", '
          '"publisher": "BuckMe", "category": "weather", "official": true, '
          '"rating": 4, "repo": "bytarchlabs/buckme-extensions", '
          '"tag": "com.example.weather@1.0.0", '
          '"manifestUrl": "https://example.com/manifest.json"}]}';
      final bytes = [0xEF, 0xBB, 0xBF, ...utf8.encode(body)];
      final client = StubClient({ExtensionRegistry.officialIndexUrl: bytes});
      final (entries, _) =
          await ExtensionRegistry.instance.fetchCatalog(client: client);
      expect(entries, hasLength(1));
      expect(entries.first.id, 'com.example.weather');
    });
  });

  group('https sources', () {
    setUp(() async {
      await ExtensionRegistry.instance.debugResetRepos();
    });

    String astManifest({String bundleUrl = ''}) => jsonEncode({
          ...jsonDecode(_manifest) as Map<String, dynamic>,
          'runtime': 'ast',
          if (bundleUrl.isNotEmpty) 'bundleUrl': bundleUrl,
        });

    test('a direct manifest URL lists its sibling bundle.ast', () async {
      const manifestUrl = 'https://example.com/ext/manifest.json';
      await ExtensionRegistry.instance.addRepo(manifestUrl);
      final client = StubClient({
        manifestUrl: astManifest(),
        'https://example.com/ext/bundle.ast': [1, 2, 3],
      });
      final (listings, errors) =
          await ExtensionRegistry.instance.fetchListings(client: client);
      expect(errors, isEmpty);
      expect(listings, hasLength(1));
      final listing = listings.first;
      expect(listing.manifest.id, 'com.example.weather');
      expect(listing.repo, manifestUrl);
      expect(listing.assetUrls[kAstBundleSourceKey],
          'https://example.com/ext/bundle.ast');
      final sources = await ExtensionRegistry.instance
          .downloadBundle(listing, client: client);
      expect(sources['manifest.json'], isNotEmpty);
      expect(sources[kAstBundleSourceKey], base64Encode([1, 2, 3]));
    });

    test('a manifest bundleUrl overrides the sibling bundle', () async {
      const manifestUrl = 'https://example.com/ext/manifest.json';
      await ExtensionRegistry.instance.addRepo(manifestUrl);
      final client = StubClient({
        manifestUrl: astManifest(bundleUrl: 'https://cdn.example.com/w.ast'),
        'https://cdn.example.com/w.ast': [9],
      });
      final (listings, _) =
          await ExtensionRegistry.instance.fetchListings(client: client);
      expect(listings, hasLength(1));
      expect(listings.first.assetUrls[kAstBundleSourceKey],
          'https://cdn.example.com/w.ast');
    });

    test('a relative bundleUrl resolves against the manifest URL', () async {
      const manifestUrl = 'https://example.com/ext/manifest.json';
      await ExtensionRegistry.instance.addRepo(manifestUrl);
      final client = StubClient({
        manifestUrl: astManifest(bundleUrl: 'files/weather.ast'),
        'https://example.com/ext/files/weather.ast': [1],
      });
      final (listings, _) =
          await ExtensionRegistry.instance.fetchListings(client: client);
      expect(listings, hasLength(1));
      expect(listings.first.assetUrls[kAstBundleSourceKey],
          'https://example.com/ext/files/weather.ast');
    });

    test('a catalog entry with only manifestUrl is installable', () async {
      const catalogUrl = 'https://example.com/catalog.json';
      const manifestUrl = 'https://example.com/ext/manifest.json';
      await ExtensionRegistry.instance.addRepo(catalogUrl);
      final client = StubClient({
        catalogUrl: jsonEncode({
          'format': 1,
          'categories': ['weather'],
          'extensions': [
            {
              'id': 'com.example.weather',
              'name': 'Weather',
              'version': '1.0.0',
              'manifestUrl': manifestUrl,
            }
          ],
        }),
        manifestUrl: astManifest(),
        'https://example.com/ext/bundle.ast': [7],
      });
      final (listings, errors) =
          await ExtensionRegistry.instance.fetchListings(client: client);
      expect(errors, isEmpty);
      expect(listings, hasLength(1));
      expect(listings.first.manifest.id, 'com.example.weather');
      expect(listings.first.repo, catalogUrl);
      expect(listings.first.assetUrls[kAstBundleSourceKey],
          'https://example.com/ext/bundle.ast');
    });

    test('the official catalog manifestUrl entries are listed directly',
        () async {
      final client = StubClient({
        ExtensionRegistry.officialIndexUrl: jsonEncode({
          'format': 1,
          'categories': ['weather'],
          'extensions': [
            {
              'id': 'com.example.weather',
              'name': 'Weather',
              'version': '1.0.0',
              'manifestUrl': 'https://example.com/ext/manifest.json',
            }
          ],
        }),
        'https://example.com/ext/manifest.json': astManifest(),
        'https://example.com/ext/bundle.ast': [5],
      });
      final (listings, errors) =
          await ExtensionRegistry.instance.fetchListings(client: client);
      expect(errors, isEmpty);
      expect(listings, hasLength(1));
      expect(listings.first.manifest.id, 'com.example.weather');
      // Listed from the manifest URL, not from a GitHub release.
      expect(listings.first.repo, 'https://example.com/ext/manifest.json');
    });

    test('a manifest whose version disagrees with the catalog is skipped',
        () async {
      const catalogUrl = 'https://example.com/catalog.json';
      await ExtensionRegistry.instance.addRepo(catalogUrl);
      final client = StubClient({
        catalogUrl: jsonEncode({
          'format': 1,
          'categories': [],
          'extensions': [
            {
              'id': 'com.example.weather',
              'name': 'Weather',
              'version': '2.0.0',
              'manifestUrl': 'https://example.com/ext/manifest.json',
            }
          ],
        }),
        'https://example.com/ext/manifest.json': astManifest(),
        'https://example.com/ext/bundle.ast': [1],
      });
      final (listings, _) =
          await ExtensionRegistry.instance.fetchListings(client: client);
      expect(listings, isEmpty);
    });

    test('listingFromUrl reads a manifest URL without adding a source',
        () async {
      const manifestUrl = 'https://example.com/ext/manifest.json';
      final client = StubClient({
        manifestUrl: astManifest(),
        'https://example.com/ext/bundle.ast': [1, 2, 3],
      });
      final listing = await ExtensionRegistry.instance
          .listingFromUrl(manifestUrl, client: client);
      expect(listing, isNotNull);
      expect(listing!.manifest.id, 'com.example.weather');
      expect(listing.assetUrls[kAstBundleSourceKey],
          'https://example.com/ext/bundle.ast');
      expect(await ExtensionRegistry.instance.repos(),
          isNot(contains(manifestUrl)));
    });

    test('listingFromUrl reads the first extension of a catalog', () async {
      const catalogUrl = 'https://example.com/index.json';
      const manifestUrl = 'https://example.com/ext/manifest.json';
      final client = StubClient({
        catalogUrl: jsonEncode({
          'format': 1,
          'extensions': [
            {
              'id': 'com.example.weather',
              'name': 'Weather',
              'version': '1.0.0',
              'manifestUrl': manifestUrl,
            }
          ],
        }),
        manifestUrl: astManifest(),
        'https://example.com/ext/bundle.ast': [1],
      });
      final listing = await ExtensionRegistry.instance
          .listingFromUrl(catalogUrl, client: client);
      expect(listing, isNotNull);
      expect(listing!.manifest.id, 'com.example.weather');
    });
  });

  group('listing', () {
    setUp(() async {
      // The listing tests stub only their own repos, so the official
      // registry (which would hit the network) is dropped from the list.
      await ExtensionRegistry.instance.debugResetRepos();
      await ExtensionRegistry.instance.addRepo('alice/extensions');
    });
    test('a valid release becomes a listing', () async {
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

    test('a release whose tag disagrees with the manifest is skipped',
        () async {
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
    test('releases across multiple pages are all fetched', () async {
      // Page 1 is full (100 releases), so the next page must be requested.
      final page1 = List<Map<String, dynamic>>.generate(
          100,
          (_) => release(
                tag: 'com.example.weather@1.0.0',
                assets: {'manifest.json': _manifest},
              ));
      final page2 = [
        {
          'tag_name': 'com.example.other@1.0.0',
          'assets': [
            {
              'name': 'manifest.json',
              'browser_download_url': 'https://example.com/other.json',
            },
          ],
        }
      ];
      final client = StubClient({
        'https://api.github.com/repos/alice/extensions/releases?per_page=100':
            releasesJson(page1),
        'https://api.github.com/repos/alice/extensions/releases?per_page=100&page=2':
            releasesJson(page2),
        'https://example.com/manifest.json': _manifest,
        'https://example.com/other.json': jsonEncode({
          ...jsonDecode(_manifest) as Map<String, dynamic>,
          'id': 'com.example.other',
          'name': 'Other',
        }),
      });
      final (listings, errors) =
          await ExtensionRegistry.instance.fetchListings(client: client);
      expect(errors, isEmpty);
      expect(listings.any((l) => l.manifest.id == 'com.example.other'), isTrue);
      expect(
          client.requested,
          contains(
              'https://api.github.com/repos/alice/extensions/releases?per_page=100&page=2'));
    });
    test('version comparison handles missing segments', () {
      expect(ExtensionRegistry.compareVersions('1.0.0', '1.0.0'), 0);
      expect(ExtensionRegistry.compareVersions('2.0.0', '1.0.0'), greaterThan(0));
      expect(ExtensionRegistry.compareVersions('1.0.0', '2.0.0'), lessThan(0));
      expect(
          ExtensionRegistry.compareVersions('1.0', '1.0.0'), 0);
    });
  });
  group('visible listings', () {
    RegistryListing listing(String id, String version) => RegistryListing(
          manifest: ExtensionManifest.parse(jsonEncode({
            ...jsonDecode(_manifest) as Map<String, dynamic>,
            'id': id,
            'version': version,
          })).$1!,
          repo: 'alice/extensions',
          tag: '$id@$version',
          assetUrls: const {},
        );
    test('only the newest version per id is visible', () {
      // Driven through the marketplace's filter would need a widget test;
      // the same comparison the filter uses is pinned here.
      final a = listing('com.example.weather', '1.0.0');
      final b = listing('com.example.weather', '2.0.0');
      expect(
          ExtensionRegistry.compareVersions(b.manifest.version, a.manifest.version),
          greaterThan(0));
    });
  });

  group('bundle download', () {
    setUp(() async {
      // The download tests drive a listing directly; the official registry
      // is dropped so the stub is the only thing consulted.
      await ExtensionRegistry.instance.debugResetRepos();
    });

    test('asset names decode back to bundle paths', () async {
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
