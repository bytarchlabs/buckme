// Extension packaging CLI.
//
// Usage (from the repo root, with Flutter/Dart on PATH):
//
//   dart run tool/extension_cli.dart validate <extension-folder>
//   dart run tool/extension_cli.dart package <extension-folder> [--out <dir>]
//
// An extension folder contains:
//   manifest.json          the validated manifest (see lib/extensions/manifest.dart)
//   lib/main.dart          the entrypoint named in the manifest
//   ...any other .dart or .json files the entrypoint imports
//
// `package` writes <out>/<extension-id>@<version>/ with the manifest, the
// integrity map (SHA-256 per source file), and the source files named the
// way the marketplace expects (slashes replaced by `__`). That folder is
// what a publisher attaches to a GitHub Release.
//
// This is a real packager: it reads the actual files, hashes the actual
// bytes, and refuses to package a bundle the host would reject.

import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart' as crypto;

import 'package:buckme_savings/extensions/manifest.dart';
import 'package:buckme_savings/extensions/permissions.dart';

Future<void> main(List<String> args) async {
  if (args.isEmpty) {
    _usage();
    exit(2);
  }
  final command = args[0];
  final rest = args.skip(1).toList();
  switch (command) {
    case 'validate':
      await _validate(rest);
    case 'package':
      await _package(rest);
    default:
      stderr.writeln('Unknown command: $command');
      _usage();
      exit(2);
  }
}

void _usage() {
  stderr.writeln('''
Usage:
  dart run tool/extension_cli.dart validate <extension-folder>
  dart run tool/extension_cli.dart package <extension-folder> [--out <dir>]
''');
}

Future<void> _validate(List<String> args) async {
  final folder = args.isEmpty ? '.' : args[0];
  final dir = Directory(folder);
  if (!await dir.exists()) {
    stderr.writeln('Not a folder: $folder');
    exit(1);
  }
  final (sources, error) = await _collectSources(dir);
  if (error != null) {
    stderr.writeln('Validation failed: $error');
    exit(1);
  }
  final manifest = sources!['manifest.json']!;
  final (parsed, parseError) = ExtensionManifest.parse(manifest);
  if (parsed == null) {
    stderr.writeln('Manifest error: $parseError');
    exit(1);
  }
  stdout.writeln('Manifest OK: ${parsed.id} v${parsed.version} '
      '(${parsed.name} by ${parsed.publisher})');
  stdout.writeln('Entrypoint: ${parsed.entrypoint}');
  stdout.writeln(
      'Permissions: ${parsed.permissions.isEmpty ? 'none' : parsed.permissions.map((p) => p.wireName).join(', ')}');
  stdout.writeln('Files: ${sources.keys.length - 1} source file(s) + manifest');
  final problems = _findStructuralProblems(parsed, sources);
  if (problems.isNotEmpty) {
    for (final p in problems) {
      stderr.writeln('Problem: $p');
    }
    exit(1);
  }
  stdout.writeln('Validation passed.');
}

Future<void> _package(List<String> args) async {
  String? outDir;
  for (var i = 0; i < args.length; i++) {
    if (args[i] == '--out' && i + 1 < args.length) {
      outDir = args[++i];
    }
  }
  final positional =
      args.where((a) => a != '--out' && a != outDir).toList();
  final folder = positional.isEmpty ? '.' : positional[0];
  final dir = Directory(folder);
  if (!await dir.exists()) {
    stderr.writeln('Not a folder: $folder');
    exit(1);
  }
  final (sources, error) = await _collectSources(dir);
  if (error != null) {
    stderr.writeln('Packaging failed: $error');
    exit(1);
  }
  final manifest = sources!['manifest.json']!;
  final (parsed, parseError) = ExtensionManifest.parse(manifest);
  if (parsed == null) {
    stderr.writeln('Manifest error: $parseError');
    exit(1);
  }
  final problems = _findStructuralProblems(parsed, sources);
  if (problems.isNotEmpty) {
    for (final p in problems) {
      stderr.writeln('Problem: $p');
    }
    exit(1);
  }
  // Integrity: SHA-256 of every source file (not the manifest itself).
  final integrity = <String, String>{
    for (final e in sources.entries)
      if (e.key != 'manifest.json')
        e.key: crypto.sha256.convert(utf8.encode(e.value)).toString(),
  };
  final target = outDir ?? 'build/extensions';
  final releaseDir = Directory(
      '$target/${parsed.id}@${parsed.version}');
  await releaseDir.create(recursive: true);
  // manifest.json keeps its own name; sources use the marketplace encoding.
  await File('${releaseDir.path}/manifest.json')
      .writeAsString(manifest);
  await File('${releaseDir.path}/integrity.json')
      .writeAsString(const JsonEncoder.withIndent('  ').convert({
    for (final e in integrity.entries)
      ExtensionRegistryAsset.encode(e.key): e.value,
  }));
  for (final e in sources.entries) {
    if (e.key == 'manifest.json') continue;
    await File('${releaseDir.path}/${ExtensionRegistryAsset.encode(e.key)}')
        .writeAsString(e.value);
  }
  stdout.writeln('Packaged ${parsed.id}@${parsed.version}');
  stdout.writeln('  ${releaseDir.path}');
  stdout.writeln('  Attach this folder as the assets of a GitHub release '
      'tagged ${parsed.id}@${parsed.version}.');
}

/// Reads every .dart/.json file under the folder (manifest at the root,
/// sources under their relative paths).
Future<(Map<String, String>?, String?)> _collectSources(Directory dir) async {
  final sources = <String, String>{};
  final manifestFile = File('${dir.path}/manifest.json');
  if (!await manifestFile.exists()) {
    return (null, 'The folder has no manifest.json at its root');
  }
  sources['manifest.json'] = await manifestFile.readAsString();
  await for (final entity in dir.list(recursive: true)) {
    if (entity is! File) continue;
    if (entity.path.endsWith('\\') || entity.path.endsWith('/')) continue;
    final relative = entity.path
        .substring(dir.path.length)
        .replaceAll('\\', '/')
        .replaceFirst(RegExp(r'^/'), '');
    if (relative.isEmpty || relative == 'manifest.json') continue;
    if (!relative.endsWith('.dart') && !relative.endsWith('.json')) continue;
    if (relative.startsWith('.') || relative.contains('..')) continue;
    sources[relative] = await entity.readAsString();
  }
  return (sources, null);
}

/// Structural checks the host will apply at install time, run here so a
/// publisher sees them before publishing.
List<String> _findStructuralProblems(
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
  // Relative imports must resolve inside the bundle.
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

/// Asset-name encoding, mirroring lib/extensions/registry.dart. Kept local
/// so the CLI has no Flutter dependency (it runs on the plain Dart VM).
class ExtensionRegistryAsset {
  static String encode(String path) => path.replaceAll('/', '__');
}
