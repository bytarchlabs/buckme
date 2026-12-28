// Default extensions: catalog entries marked installByDefault are installed
// automatically, new defaults reach existing installs, the user's uninstalls
// are remembered, and a flaky network retries on the next start.

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import 'package:buckme_savings/extensions/manager.dart';
import 'package:buckme_savings/extensions/registry.dart';
import 'package:buckme_savings/services/extension_defaults_service.dart';

const _manifest = '''
{
  "id": "com.example.messages",
  "name": "Messages",
  "version": "1.0.0",
  "description": "Message threads.",
  "publisher": "BuckMe Examples",
  "entrypoint": "lib/main.dart",
  "extensionApiVersion": 1,
  "permissions": ["chat"]
}
''';

const _indexWithoutDefault = '''
{
  "format": 1,
  "categories": [],
  "extensions": [
    {"id": "com.example.messages", "name": "Messages", "version": "1.0.0",
     "repo": "alice/extensions", "tag": "com.example.messages@1.0.0",
     "manifestUrl": "https://example.com/messages/manifest.json"}
  ]
}
''';

const _index = '''
{
  "format": 1,
  "categories": [],
  "extensions": [
    {"id": "com.example.messages", "name": "Messages", "version": "1.0.0",
     "repo": "alice/extensions", "tag": "com.example.messages@1.0.0",
     "manifestUrl": "https://example.com/messages/manifest.json",
     "installByDefault": true}
  ]
}
''';

class _StubClient implements http.Client {
  _StubClient(this.responses);
  final Map<String, Object> responses;
  @override
  Future<http.Response> get(Uri url, {Map<String, String>? headers}) async {
    // Requests may carry a cache-busting ?v=<timestamp>: match without it.
    final body = responses[url.toString()] ??
        responses[url.toString().split('?').first];
    if (body == null) return http.Response('not found', 404);
    return http.Response(body as String, 200);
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
    await ExtensionManager.instance.uninstall('com.example.messages');
    await ExtensionRegistry.instance.debugResetRepos();
    await ExtensionRegistry.instance.addRepo('alice/extensions');
  });

  tearDown(() async {
    ExtensionRegistry.instance.debugRestoreOfficial();
  });

  test('a catalog default is installed once', () async {
    ExtensionRegistry.instance.debugClient = _StubClient({
      ExtensionRegistry.officialIndexUrl: _index,
      'https://api.github.com/repos/alice/extensions/releases?per_page=100': '''
[{"tag_name": "com.example.messages@1.0.0", "assets": [
  {"name": "manifest.json", "browser_download_url": "https://example.com/manifest.json"},
  {"name": "lib__main.dart", "browser_download_url": "https://example.com/lib__main.dart"}
]}]
''',
      'https://example.com/manifest.json': _manifest,
      'https://example.com/lib__main.dart':
          'Widget build(c) => const SizedBox();',
    });
    final installed =
        await ExtensionDefaultsService.instance.installDefaultsIfNeeded();
    expect(installed, 1);
    expect(ExtensionManager.instance.byId('com.example.messages'), isNotNull);
    // A later start sees it is installed and does not reinstall it.
    final again =
        await ExtensionDefaultsService.instance.installDefaultsIfNeeded();
    expect(again, 0);
    ExtensionRegistry.instance.debugClient = null;
  });

  test('a default added to the catalog later is installed on the next start',
      () async {
    ExtensionRegistry.instance.debugClient = _StubClient({
      ExtensionRegistry.officialIndexUrl: _indexWithoutDefault,
    });
    expect(
        await ExtensionDefaultsService.instance.installDefaultsIfNeeded(), 0);

    ExtensionRegistry.instance.debugClient = _StubClient({
      ExtensionRegistry.officialIndexUrl: _index,
      'https://api.github.com/repos/alice/extensions/releases?per_page=100': '''
[{"tag_name": "com.example.messages@1.0.0", "assets": [
  {"name": "manifest.json", "browser_download_url": "https://example.com/manifest.json"},
  {"name": "lib__main.dart", "browser_download_url": "https://example.com/lib__main.dart"}
]}]
''',
      'https://example.com/manifest.json': _manifest,
      'https://example.com/lib__main.dart':
          'Widget build(c) => const SizedBox();',
    });
    expect(
        await ExtensionDefaultsService.instance.installDefaultsIfNeeded(), 1);
    expect(ExtensionManager.instance.byId('com.example.messages'), isNotNull);
    ExtensionRegistry.instance.debugClient = null;
  });

  test('an uninstalled default is remembered and never reinstalled',
      () async {
    ExtensionRegistry.instance.debugClient = _StubClient({
      ExtensionRegistry.officialIndexUrl: _index,
      'https://api.github.com/repos/alice/extensions/releases?per_page=100': '''
[{"tag_name": "com.example.messages@1.0.0", "assets": [
  {"name": "manifest.json", "browser_download_url": "https://example.com/manifest.json"},
  {"name": "lib__main.dart", "browser_download_url": "https://example.com/lib__main.dart"}
]}]
''',
      'https://example.com/manifest.json': _manifest,
      'https://example.com/lib__main.dart':
          'Widget build(c) => const SizedBox();',
    });
    await ExtensionDefaultsService.instance.installDefaultsIfNeeded();
    // The user uninstalls it on purpose...
    await ExtensionManager.instance.uninstall('com.example.messages');
    await ExtensionDefaultsService.instance.optOut('com.example.messages');
    // ...and a later app start does not bring it back.
    final installed =
        await ExtensionDefaultsService.instance.installDefaultsIfNeeded();
    expect(installed, 0);
    expect(ExtensionManager.instance.byId('com.example.messages'), isNull);
    ExtensionRegistry.instance.debugClient = null;
  });

  test('a network failure retries on the next start', () async {
    ExtensionRegistry.instance.debugClient = _StubClient({});
    final installed =
        await ExtensionDefaultsService.instance.installDefaultsIfNeeded();
    expect(installed, 0);
    // The catalog was unreachable, so the next (successful) start retries.
    ExtensionRegistry.instance.debugClient = _StubClient({
      ExtensionRegistry.officialIndexUrl: _index,
      'https://api.github.com/repos/alice/extensions/releases?per_page=100': '''
[{"tag_name": "com.example.messages@1.0.0", "assets": [
  {"name": "manifest.json", "browser_download_url": "https://example.com/manifest.json"},
  {"name": "lib__main.dart", "browser_download_url": "https://example.com/lib__main.dart"}
]}]
''',
      'https://example.com/manifest.json': _manifest,
      'https://example.com/lib__main.dart':
          'Widget build(c) => const SizedBox();',
    });
    final retried =
        await ExtensionDefaultsService.instance.installDefaultsIfNeeded();
    expect(retried, 1);
    ExtensionRegistry.instance.debugClient = null;
  });
}
