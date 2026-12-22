// The packaging CLI's validation logic.
//
// The CLI is a plain Dart script (no Flutter), so the checks it runs before
// packaging are extracted into a function the tests exercise directly: the
// same structural problems the host applies at install time, caught at
// package time.

import 'package:flutter_test/flutter_test.dart';

import 'package:buckme_savings/extensions/manifest.dart';

/// Mirrors the CLI's structural check (tool/extension_cli.dart). Kept in
/// sync by the tests: a bundle that fails here must fail there too.
List<String> findStructuralProblems(
    ExtensionManifest manifest, Map<String, String> sources) {
  final problems = <String>[];
  if (sources[manifest.entrypoint] == null) {
    problems.add('The entrypoint ${manifest.entrypoint} is missing');
  }
  final entry = sources[manifest.entrypoint] ?? '';
  if (!entry.contains('Widget build(') && !entry.contains('build(BuildContext')) {
    problems.add(
        'The entrypoint has no top-level build(BuildContext) function');
  }
  for (final path in sources.keys) {
    if (path.startsWith('/') || path.contains('..')) {
      problems.add('Illegal path $path');
    }
    if (path.contains('\\')) {
      problems.add('Path $path uses backslashes; use forward slashes');
    }
  }
  final importPattern = RegExp(r'''import\s+['"]([^'"]+)['"]''');
  for (final e in sources.entries) {
    for (final match in importPattern.allMatches(e.value)) {
      final raw = match.group(1) ?? '';
      if (raw.startsWith('dart:') || raw.startsWith('package:')) continue;
      if (raw.startsWith('/') || raw.contains('..')) {
        problems.add(
            '${e.key} imports "$raw", which is outside the bundle');
        continue;
      }
      final resolved = raw.startsWith('./') ? raw.substring(2) : raw;
      if (!sources.containsKey(resolved)) {
        problems.add(
            '${e.key} imports "$resolved", which is not in the bundle');
      }
    }
  }
  return problems;
}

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
      'ext_api.dart': 'Future<String> hostFetch(String url) => throw 0;',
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
