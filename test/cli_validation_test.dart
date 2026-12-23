// The packaging CLI's validation logic.
//
// The tests drive the CLI's real structural check (tool/extension_cli.dart)
// directly: the same problems it reports at package time are the problems
// the host would reject at install time.

import 'package:flutter_test/flutter_test.dart';

import 'package:buckme_savings/extensions/manifest.dart';

import '../tool/extension_cli.dart' show findStructuralProblems;

const _manifest = '''
{
  "id": "com.example.weather",
  "name": "Weather",
  "version": "1.0.0",
  "description": "Weather.",
  "publisher": "Example Developer",
  "entrypoint": "lib/main.dart",
  "extensionApiVersion": 1,
  "permissions": ["network"]
}
''';

void main() {
  test('a well-formed bundle has no problems', () {
    final manifest = ExtensionManifest.parse(_manifest).$1!;
    final problems = findStructuralProblems(manifest, {
      'manifest.json': _manifest,
      'lib/main.dart': '''
import 'package:flutter/material.dart';
import 'ext_api.dart';
Widget build(BuildContext context) => const SizedBox();
''',
      'lib/ext_api.dart': 'Future<String> hostFetch(String url) => throw 0;',
    });
    expect(problems, isEmpty);
  });

  test('relative imports resolve against the importing file folder', () {
    final manifest = ExtensionManifest.parse(_manifest).$1!;
    final problems = findStructuralProblems(manifest, {
      'manifest.json': _manifest,
      'lib/main.dart': '''
import 'package:flutter/material.dart';
import './widgets/card.dart';
Widget build(BuildContext context) => const SizedBox();
''',
      'lib/widgets/card.dart': '''
import 'helper.dart';
class Card {}
''',
      'lib/widgets/helper.dart': 'int helper() => 1;',
    });
    expect(problems, isEmpty);
  });

  test('a missing entrypoint is a problem', () {
    final manifest = ExtensionManifest.parse(_manifest).$1!;
    final problems = findStructuralProblems(
        manifest, {'manifest.json': _manifest});
    expect(
        problems.any((p) => p.contains('entrypoint') && p.contains('missing')),
        isTrue);
  });

  test('an entrypoint without a build function is a problem', () {
    final manifest = ExtensionManifest.parse(_manifest).$1!;
    final problems = findStructuralProblems(manifest, {
      'manifest.json': _manifest,
      'lib/main.dart': 'void main() {}',
    });
    expect(problems, contains(contains('build(BuildContext)')));
  });

  test('an import outside the bundle is a problem', () {
    final manifest = ExtensionManifest.parse(_manifest).$1!;
    final problems = findStructuralProblems(manifest, {
      'manifest.json': _manifest,
      'lib/main.dart': '''
import 'package:flutter/material.dart';
import '../secret.dart';
Widget build(BuildContext context) => const SizedBox();
''',
    });
    expect(problems, contains(contains('outside the bundle')));
  });

  test('an absolute import is a problem', () {
    final manifest = ExtensionManifest.parse(_manifest).$1!;
    final problems = findStructuralProblems(manifest, {
      'manifest.json': _manifest,
      'lib/main.dart': '''
import 'package:flutter/material.dart';
import '/etc/secret.dart';
Widget build(BuildContext context) => const SizedBox();
''',
    });
    expect(problems, contains(contains('outside the bundle')));
  });

  test('an import of a file the bundle does not carry is a problem', () {
    final manifest = ExtensionManifest.parse(_manifest).$1!;
    final problems = findStructuralProblems(manifest, {
      'manifest.json': _manifest,
      'lib/main.dart': '''
import 'package:flutter/material.dart';
import 'missing.dart';
Widget build(BuildContext context) => const SizedBox();
''',
    });
    expect(problems, contains(contains('lib/missing.dart')));
    expect(problems, contains(contains('not in the bundle')));
  });

  test('a parent path in the bundle is a problem', () {
    final manifest = ExtensionManifest.parse(_manifest).$1!;
    final problems = findStructuralProblems(manifest, {
      'manifest.json': _manifest,
      'lib/main.dart': 'Widget build(BuildContext c) => const SizedBox();',
      '../evil.dart': 'void x() {}',
    });
    expect(problems, contains(contains('Illegal path')));
  });

  test('backslash paths are a problem', () {
    final manifest = ExtensionManifest.parse(_manifest).$1!;
    final problems = findStructuralProblems(manifest, {
      'manifest.json': _manifest,
      'lib\\main.dart': 'Widget build(BuildContext c) => const SizedBox();',
    });
    expect(problems, contains(contains('backslashes')));
  });
}
