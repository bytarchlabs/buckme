// Tests for precompiled (runtime "ast") extension bundles.
//
// A compiled release carries manifest.json plus `bundle.ast`, a gzip blob of
// serialized Dart AST (base64 in the installed sources map under
// `bundle.ast`). These tests cover the host side that does not need the
// compiler: manifest parsing, install acceptance, the decoder and the
// source-fingerprint gate. The full render path needs the analyzer-free
// interpreter and is exercised on device.

import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:buckme_savings/extensions/access_code.dart';
import 'package:buckme_savings/extensions/ast_bundle_codec.dart';
import 'package:buckme_savings/extensions/bundle_paths.dart';
import 'package:buckme_savings/extensions/host_api_wrapper.dart'
    show bundleSourceFingerprint;
import 'package:buckme_savings/extensions/manager.dart';
import 'package:buckme_savings/extensions/manifest.dart';

const _astManifest = '''
{
  "id": "com.example.compiled",
  "name": "Compiled",
  "version": "1.0.0",
  "description": "A compiled extension.",
  "publisher": "Example Developer",
  "entrypoint": "lib/main.dart",
  "extensionApiVersion": 1,
  "permissions": ["network"],
  "runtime": "ast"
}
''';

const _sourceManifest = '''
{
  "id": "com.example.plain",
  "name": "Plain",
  "version": "1.0.0",
  "description": "A source extension.",
  "publisher": "Example Developer",
  "entrypoint": "lib/main.dart",
  "extensionApiVersion": 1,
  "permissions": ["network"]
}
''';

void main() {
  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    await ExtensionManager.instance.uninstall('com.example.compiled');
    await ExtensionManager.instance.uninstall('com.example.plain');
  });

  group('ast manifest', () {
    test('runtime ast parses and reports isAst', () {
      final (manifest, error) = ExtensionManifest.parse(_astManifest);
      expect(error, isNull);
      expect(manifest!.runtime, 'ast');
      expect(manifest.isAst, isTrue);
    });

    test('runtime defaults to source', () {
      final (manifest, error) = ExtensionManifest.parse(_sourceManifest);
      expect(error, isNull);
      expect(manifest!.runtime, 'source');
      expect(manifest.isAst, isFalse);
    });

    test('an unknown runtime is rejected', () {
      final (manifest, error) = ExtensionManifest.parse(
        _sourceManifest.replaceAll(
          '"extensionApiVersion": 1,',
          '"extensionApiVersion": 1,\n  "runtime": "wasm",',
        ),
      );
      expect(manifest, isNull);
      expect(error, contains('runtime'));
    });

    test('the runtime field round-trips through toJson', () {
      final (manifest, _) = ExtensionManifest.parse(_astManifest);
      final reparsed = ExtensionManifest.parse(jsonEncode(manifest!.toJson()));
      expect(reparsed.$1!.runtime, 'ast');
    });
  });

  group('ast bundle codec', () {
    test('round-trips a bundle payload', () {
      final encoded = encodeAstBundleForTest(<String, String>{
        'lib/main.dart': 'void main() {}',
      });
      final decoded = decodeAstBundleForTest(encoded);
      expect(decoded, isNotNull);
      expect(decoded!['lib/main.dart'], 'void main() {}');
    });

    test('rejects garbage', () {
      expect(decodeAstBundleForTest('not-a-bundle'), isNull);
      expect(decodeAstBundleForTest(''), isNull);
    });
  });

  group('ast installs', () {
    test('a compiled bundle installs without Dart sources', () async {
      final error = await ExtensionManager.instance.install(
        sources: {
          'manifest.json': _astManifest,
          kAstBundleSourceKey: 'aGVsbG8=',
        },
      );
      expect(error, isNull);
      final ext = ExtensionManager.instance.byId('com.example.compiled');
      expect(ext, isNotNull);
      expect(ext!.manifest.isAst, isTrue);
      expect(ext.sources[kAstBundleSourceKey], 'aGVsbG8=');
    });

    test('a source bundle still installs as before', () async {
      final error = await ExtensionManager.instance.install(
        sources: {
          'manifest.json': _sourceManifest,
          'lib/main.dart': 'Widget build(BuildContext c) => const SizedBox();',
        },
      );
      expect(error, isNull);
    });

    test('a compiled bundle without bundle.ast is rejected', () async {
      final error = await ExtensionManager.instance.install(
        sources: {'manifest.json': _astManifest},
      );
      expect(error, contains('entrypoint'));
    });
  });

  group('ast fingerprint', () {
    test('a fingerprint is stable across calls', () {
      final a = bundleSourceFingerprint({
        'lib/main.dart': 'void main() {}',
        'lib/util.dart': 'int one() => 1;',
      });
      final b = bundleSourceFingerprint({
        'lib/util.dart': 'int one() => 1;',
        'lib/main.dart': 'void main() {}',
      });
      expect(a, b);
    });

    test('a changed source changes the fingerprint', () {
      final a = bundleSourceFingerprint({'lib/main.dart': 'void main() {}'});
      final b = bundleSourceFingerprint({'lib/main.dart': 'void main() => 1;'});
      expect(a, isNot(b));
    });

    test('json files are ignored', () {
      final a = bundleSourceFingerprint({
        'lib/main.dart': 'void main() {}',
        'data.json': '{"a":1}',
      });
      final b = bundleSourceFingerprint({
        'lib/main.dart': 'void main() {}',
        'data.json': '{"a":2}',
      });
      expect(a, b);
    });
  });

  group('access codes (compiled extensions)', () {
    test('a code issued for an extension id verifies', () async {
      final keys = await generateAccessKeyPair();
      final code = await issueAccessCode(
        privateKeySeed: keys.seed,
        extensionId: 'com.example.compiled',
        expiresAt: DateTime.now().toUtc().add(const Duration(days: 30)),
      );
      final (manifest, _) = ExtensionManifest.parse(
        _astManifest.replaceAll(
          '"permissions": ["network"],',
          '"permissions": ["network"],\n  "access": {"publicKey": "${keys.publicKey}"}',
        ),
      );
      final check = await verifyAccessCode(
        code: code,
        extensionId: 'com.example.compiled',
        publicKey: manifest!.access!.publicKey,
      );
      expect(check.status, AccessCodeStatus.valid);
      expect(check.payload!.extensionId, 'com.example.compiled');
    });
  });
}
