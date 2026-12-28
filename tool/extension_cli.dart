// Extension packaging CLI.
//
// Usage (from the repo root, with Flutter/Dart on PATH):
//
//   dart run tool/extension_cli.dart validate <extension-folder>
//   dart run tool/extension_cli.dart package <extension-folder> [--out <dir>]
//   dart run tool/extension_cli.dart compile <extension-folder> [--out <dir>]
//
// An extension folder contains:
//   manifest.json          the validated manifest (see lib/extensions/manifest.dart)
//   lib/main.dart          the entrypoint named in the manifest
//   ...any other .dart or .json files the entrypoint imports
//
// `package` writes <out>/<extension-id>@<version>/ with the manifest and the
// source files named the way the marketplace expects (slashes replaced by
// `__`). That folder is what a publisher attaches to a GitHub Release.
//
// This is a real packager: it reads the actual files and refuses to package
// a bundle the host would reject.

import 'dart:convert';
import 'dart:io';

import 'package:tom_ast_generator/tom_ast_generator.dart';
import 'package:tom_d4rt_ast/runtime.dart' show AstBundle, SCompilationUnit;

import 'package:buckme_savings/extensions/bundle_paths.dart';
import 'package:buckme_savings/extensions/bundle_prepare.dart'
    show prepareExtensionSources;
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
    case 'compile':
      await _compile(rest);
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
  dart run tool/extension_cli.dart compile <extension-folder> [--out <dir>]

`compile` packages the extension as a precompiled AST bundle (runtime "ast"
in the manifest): the release carries manifest.json plus bundle.ast, a gzip
blob of serialized Dart AST. No Dart source is attached, so the provider
logic is not readable in the release. The host decodes bundle.ast with the
analyzer-free runtime (tom_d4rt_flutter_ast). Requires a Flutter/Dart SDK
with the tom_ast_generator package resolvable (the app's pubspec provides
it as a dev toolchain via `dart pub get` in the repo root).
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
  stdout.writeln(
    'Manifest OK: ${parsed.id} v${parsed.version} '
    '(${parsed.name} by ${parsed.publisher})',
  );
  stdout.writeln('Entrypoint: ${parsed.entrypoint}');
  stdout.writeln(
    'Permissions: ${parsed.permissions.isEmpty ? 'none' : parsed.permissions.map((p) => p.wireName).join(', ')}',
  );
  stdout.writeln('Files: ${sources.keys.length - 1} source file(s) + manifest');
  final problems = findStructuralProblems(parsed, sources);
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
  final positional = args.where((a) => a != '--out' && a != outDir).toList();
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
  final problems = findStructuralProblems(parsed, sources);
  if (problems.isNotEmpty) {
    for (final p in problems) {
      stderr.writeln('Problem: $p');
    }
    exit(1);
  }
  final target = outDir ?? 'build/extensions';
  final releaseDir = Directory('$target/${parsed.id}@${parsed.version}');
  await releaseDir.create(recursive: true);
  // manifest.json keeps its own name; sources use the marketplace encoding.
  await File('${releaseDir.path}/manifest.json').writeAsString(manifest);
  for (final e in sources.entries) {
    if (e.key == 'manifest.json') continue;
    await File('${releaseDir.path}/${ExtensionRegistryAsset.encode(e.key)}')
        .writeAsString(e.value);
  }
  stdout.writeln('Packaged ${parsed.id}@${parsed.version}');
  stdout.writeln('  ${releaseDir.path}');
  stdout.writeln(
    '  Attach this folder as the assets of a GitHub release '
    'tagged ${parsed.id}@${parsed.version}.',
  );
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
List<String> findStructuralProblems(
  ExtensionManifest manifest,
  Map<String, String> sources,
) {
  final problems = <String>[];
  if (sources[manifest.entrypoint] == null) {
    problems.add('The entrypoint ${manifest.entrypoint} is missing');
  }
  final entry = sources[manifest.entrypoint] ?? '';
  if (!entry.contains('Widget build(') &&
      !entry.contains('build(BuildContext')) {
    problems.add(
      'The entrypoint has no top-level build(BuildContext) function',
    );
  }
  for (final path in sources.keys) {
    if (path.startsWith('/') || path.contains('..')) {
      problems.add('Illegal path $path');
    }
    if (path.contains('\\')) {
      problems.add('Path $path uses backslashes; use forward slashes');
    }
  }
  // Relative imports resolve against the importing file's directory, exactly
  // as the runtime does, and must stay inside the bundle.
  for (final e in sources.entries) {
    for (final match in extensionImportPattern.allMatches(e.value)) {
      final raw = match.group(1) ?? '';
      final String? resolved;
      try {
        resolved = resolveBundleImport(e.key, raw);
      } on BundleImportException {
        problems.add('${e.key} imports "$raw", which is outside the bundle');
        continue;
      }
      if (resolved == null) continue;
      if (!sources.containsKey(resolved)) {
        problems.add(
          '${e.key} imports "$resolved", which is not in the bundle',
        );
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

/// Packages [folder] as a precompiled AST release: the same validation and
/// layout as `package`, but the Dart sources are compiled to a serialized
/// AST bundle (bundle.ast) and NOT attached. The manifest is rewritten with
/// "runtime": "ast" so the host picks the analyzer-free interpreter.
Future<void> _compile(List<String> args) async {
  String? outDir;
  for (var i = 0; i < args.length; i++) {
    if (args[i] == '--out' && i + 1 < args.length) {
      outDir = args[++i];
    }
  }
  final positional = args.where((a) => a != '--out' && a != outDir).toList();
  final folder = positional.isEmpty ? '.' : positional[0];
  final dir = Directory(folder);
  if (!await dir.exists()) {
    stderr.writeln('Not a folder: $folder');
    exit(1);
  }
  final (sources, error) = await _collectSources(dir);
  if (error != null) {
    stderr.writeln('Compile failed: $error');
    exit(1);
  }
  final manifest = sources!['manifest.json']!;
  final (parsed, parseError) = ExtensionManifest.parse(manifest);
  if (parsed == null) {
    stderr.writeln('Manifest error: $parseError');
    exit(1);
  }
  final problems = findStructuralProblems(parsed, sources);
  if (problems.isNotEmpty) {
    for (final p in problems) {
      stderr.writeln('Problem: $p');
    }
    exit(1);
  }

  // Compile the Dart sources (entrypoint + its relative imports) to an
  // AstBundle. The generated host API wrapper is compiled in place of the
  // stub, exactly as the source runtime would substitute it, so the
  // interpreted code sees the same library URI (package:ext_api/ext_api.dart)
  // the manifest documents. package:flutter is bridged at runtime.
  final AstBundle bundle;
  try {
    // The bundler resolves relative imports from disk, so compile the real
    // files; the host API stub is swapped for the generated wrapper first by
    // writing a temp tree.
    bundle = await _compileWithWrapper(dir, parsed);
  } catch (e) {
    stderr.writeln('AST compilation failed: $e');
    exit(1);
  }
  // AstBundle.toBytes already produces gzip-compressed JSON. A second gzip
  // layer would leave the runtime with compressed bytes after decoding once.
  final astBytes = bundle.toBytes();
  try {
    final decoded = AstBundle.fromBytes(astBytes);
    if (decoded.entryPointUri != bundle.entryPointUri ||
        decoded.modules.length != bundle.modules.length) {
      throw StateError('The serialized bundle did not round-trip');
    }
    if (decoded.sources?.isNotEmpty ?? false) {
      throw StateError('The serialized bundle contains Dart source');
    }
  } catch (e) {
    stderr.writeln('AST serialization failed: $e');
    exit(1);
  }
  if (astBytes.length > 32 * 1024 * 1024) {
    stderr.writeln('Compiled bundle too large: ${astBytes.length} bytes');
    exit(1);
  }

  // Rewrite the manifest with runtime: ast.
  final manifestJson = (jsonDecode(manifest) as Map<String, dynamic>);
  manifestJson['runtime'] = 'ast';
  final astManifest = const JsonEncoder.withIndent('  ').convert(manifestJson);

  final target = outDir ?? 'build/extensions';
  final releaseDir = Directory('$target/${parsed.id}@${parsed.version}-ast');
  await releaseDir.create(recursive: true);
  await File('${releaseDir.path}/manifest.json').writeAsString(astManifest);
  await File('${releaseDir.path}/bundle.ast').writeAsBytes(astBytes);
  final sourceCount = bundle.modules.length;
  stdout.writeln('Compiled ${parsed.id}@${parsed.version} to AST');
  stdout.writeln('  modules: $sourceCount');
  stdout.writeln('  bundle.ast: ${astBytes.length} bytes');
  stdout.writeln('  ${releaseDir.path}');
  stdout.writeln(
    '  Attach manifest.json and bundle.ast as the assets of a '
    'GitHub release tagged ${parsed.id}@${parsed.version}.',
  );
}

/// Compiles [dir]'s sources with the generated host API wrapper swapped in
/// for the stub, using a temporary mirror of the bundle so the bundler reads
/// the wrapper instead of the throwing stub.
Future<AstBundle> _compileWithWrapper(
  Directory dir,
  ExtensionManifest manifest,
) async {
  final temp = await Directory.systemTemp.createTemp('buckme_ast_');
  try {
    final (sources, error) = await _collectSources(dir);
    if (error != null) throw StateError(error);
    final prepared = prepareExtensionSources(
      extensionId: manifest.id,
      entrypoint: manifest.entrypoint,
      sources: sources!,
    );
    for (final e in prepared.entries) {
      // Bundle keys use forward slashes (`package:ext_api/ext_api.dart` is a
      // virtual library, not a file); only real file paths get native
      // separators. `package:` keys are written under their literal name.
      final key = e.key;
      final String outPath;
      if (key.startsWith('package:')) {
        outPath = '${temp.path}/${key.substring('package:'.length).replaceAll('/', '__')}';
      } else {
        outPath = '${temp.path}/${key.replaceAll('/', Platform.pathSeparator)}';
      }
      final out = File(outPath);
      await out.parent.create(recursive: true);
      await out.writeAsString(e.value);
    }
    // A minimal pubspec so the bundler can detect the project root.
    await File(
      '${temp.path}/pubspec.yaml',
    ).writeAsString('name: buckme_ext_compile\nenvironment:\n  sdk: ^3.0.0\n');
    final bundler = AstBundler(
      projectRoot: temp.path,
      bridgedLibraries: const {
        'package:flutter/material.dart',
        'package:ext_api/ext_api.dart',
        'package:buckme_host/host.dart',
      },
    );
    final entry = File(
      '${temp.path}/${manifest.entrypoint.replaceAll('/', Platform.pathSeparator)}',
    );
    final built = await bundler.createFromFile(entry.path);
    // The bundler keys modules with the platform path style
    // (`lib\main.dart` on Windows, `lib/main.dart` on Linux) but the manifest
    // and the runtime always use forward slashes. Re-key to forward slashes
    // so a Windows-built bundle is byte-compatible with a CI-built one.
    final modules = <String, SCompilationUnit>{
      for (final e in built.modules.entries) e.key.replaceAll('\\', '/'): e.value,
    };
    return AstBundle(
      entryPointUri: built.entryPointUri.replaceAll('\\', '/'),
      modules: modules,
      sources: built.sources,
      generator: built.generator,
      facts: built.facts,
    );
  } finally {
    await temp.delete(recursive: true);
  }
}
