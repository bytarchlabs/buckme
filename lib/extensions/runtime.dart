// The extension runtime: loads a bundle and renders its UI.
//
// A bundle is a set of Dart source files keyed by path, plus a manifest.
// The runtime:
//  1. hands the sources to a SourceFlutterD4rt interpreter (full Flutter
//     Material bridge, so the extension builds real widgets)
//  2. injects a per-extension host API as top-level functions under a
//     `package:ext_api` library URI, so the extension calls `hostNotify()`,
//     `hostFetch()` and friends without knowing they are permission checks
//  3. calls the entrypoint's top-level `build(BuildContext)` and returns
//     the resulting native Widget
//
// Security: the interpreter's own permission system (no filesystem, no
// network, no processes, no isolates by default) is the inner ring; the
// ExtensionHostApi permission checks are the outer ring. An extension that
// tries `dart:io` gets a runtime error, not host data.

import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:tom_d4rt/tom_d4rt.dart';
import 'package:tom_d4rt_flutter/tom_d4rt_flutter.dart';

import 'package:buckme_savings/extensions/host_api.dart';
import 'package:buckme_savings/extensions/manifest.dart';
import 'package:buckme_savings/extensions/permissions.dart';

/// The library URI the host API is registered under. Extensions import it
/// with `import 'package:ext_api/ext_api.dart';`.
const String kHostApiLibrary = 'package:ext_api/ext_api.dart';

class ExtensionLoadException implements Exception {
  ExtensionLoadException(this.message);
  final String message;

  @override
  String toString() => message;
}

class ExtensionRuntime {
  ExtensionRuntime._() : _runner = SourceFlutterD4rt();

  static final ExtensionRuntime instance = ExtensionRuntime._();

  final SourceFlutterD4rt _runner;

  bool _warmedUp = false;

  /// Moves the interpreter's one-time warm-up (analyzer front-end, bridge
  /// registration) off the first extension frame. Call once at startup.
  Future<void> warmup() async {
    if (_warmedUp) return;
    _warmedUp = true;
    _runner.warmup();
  }

  /// Renders [manifest]'s entrypoint from [sources] inside the host widget
  /// tree. Throws [ExtensionLoadException] with a user-safe message when
  /// the extension fails to load; the raw error goes to the extension log.
  /// [grants] are the effective permissions (manifest minus revocations).
  Widget build({
    required ExtensionManifest manifest,
    required Map<String, String> sources,
    required ExtensionGrants grants,
    required BuildContext context,
  }) {
    final entrySource = sources[manifest.entrypoint];
    if (entrySource == null) {
      throw ExtensionLoadException(
          'Entrypoint ${manifest.entrypoint} is missing from the bundle');
    }
    final api = ExtensionHostApi(
      extensionId: manifest.id,
      grants: grants,
    );
    try {
      final interpreter = _runner.interpreter;
      _injectHostApi(interpreter, api);
      final program = _resolveProgram(manifest.entrypoint, sources);
      return _runner.buildProgram<Widget>(program, buildContext: context);
    } on ExtensionLoadException {
      rethrow;
    } catch (e) {
      ExtensionLog.instance
          .add(manifest.id, 'load failed: ${e.toString()}');
      throw ExtensionLoadException(
          'Extension "${manifest.name}" could not be loaded');
    }
  }

  /// Builds the source map into a [SampleProgram] rooted at the entrypoint,
  /// resolving only relative imports between the bundle's own files. A file
  /// importing something outside the bundle (or a parent path) is rejected.
  SampleProgram _resolveProgram(
      String entrypoint, Map<String, String> sources) {
    final resolved = <String, String>{};
    final pending = <String>[entrypoint];
    while (pending.isNotEmpty) {
      final path = pending.removeLast();
      if (resolved.containsKey(path)) continue;
      final source = sources[path];
      if (source == null) {
        throw ExtensionLoadException(
            'Import "$path" is not part of the extension bundle');
      }
      resolved[path] = source;
      pending.addAll(_relativeImports(source));
    }
    return SampleProgram(
      libraryUri: entrypoint,
      basePath: '',
      sources: resolved,
    );
  }

  /// Relative `import 'x.dart'` paths in a source file, normalized to
  /// bundle-relative paths. `package:` and `dart:` imports stay out: those
  /// resolve through the bridge layer.
  static final RegExp _importPattern =
      RegExp(r'''import\s+['"]([^'"]+)['"]''');

  List<String> _relativeImports(String source) {
    final out = <String>[];
    for (final match in _importPattern.allMatches(source)) {
      final raw = match.group(1) ?? '';
      if (raw.startsWith('dart:') || raw.startsWith('package:')) continue;
      if (raw.startsWith('/')) {
        throw ExtensionLoadException('Absolute imports are not allowed');
      }
      if (raw.contains('..')) {
        throw ExtensionLoadException('Parent-path imports are not allowed');
      }
      // Relative to the importing file's directory; the bundle is flat
      // (lib/...), so resolve lexically.
      out.add(_normalize(raw));
    }
    return out;
  }

  String _normalize(String raw) {
    if (raw.startsWith('./')) return raw.substring(2);
    return raw;
  }

  /// Registers the host API functions the extension can import. Each is a
  /// thin closure over the per-extension [api], so the permission checks
  /// inside it are the extension's own grants. The signature is
  /// `(visitor, positional, named, typeArgs)` per the D4 bridge contract.
  void _injectHostApi(D4rt interpreter, ExtensionHostApi api) {
    // Idempotent: re-registering the same names on the same URI replaces
    // them, and the interpreter tolerates a repeated registration.
    interpreter.registertopLevelFunction(
      'hostStorageSet',
      (visitor, positional, named, typeArgs) async {
        await api.storageSet(
            D4.getRequiredArg<String>(positional, 0, 'key', 'hostStorageSet'),
            D4.getRequiredArg<String>(
                positional, 1, 'value', 'hostStorageSet'));
        return null;
      },
      kHostApiLibrary,
    );
    interpreter.registertopLevelFunction(
      'hostStorageGet',
      (visitor, positional, named, typeArgs) => api.storageGet(
          D4.getRequiredArg<String>(positional, 0, 'key', 'hostStorageGet')),
      kHostApiLibrary,
    );
    interpreter.registertopLevelFunction(
      'hostFetch',
      (visitor, positional, named, typeArgs) =>
          api.fetch(D4.getRequiredArg<String>(positional, 0, 'url', 'hostFetch')),
      kHostApiLibrary,
    );
    interpreter.registertopLevelFunction(
      'hostNotify',
      (visitor, positional, named, typeArgs) async {
        await api.notify(
          title: D4.getRequiredNamedArg<String>(named, 'title', 'hostNotify'),
          body: D4.getRequiredNamedArg<String>(named, 'body', 'hostNotify'),
        );
        return null;
      },
      kHostApiLibrary,
    );
    interpreter.registerGlobalGetter(
        'hostUserName', () => api.userName, kHostApiLibrary);
    interpreter.registerGlobalGetter(
        'hostUserHandle', () => api.userHandle, kHostApiLibrary);
    interpreter.registerGlobalGetter(
        'hostCheckingBalance', () => api.checkingBalance, kHostApiLibrary);
    interpreter.registerGlobalGetter(
        'hostSavingsBalance', () => api.savingsBalance, kHostApiLibrary);
    interpreter.registertopLevelFunction(
      'hostRecentTransactions',
      (visitor, positional, named, typeArgs) => api.recentTransactions(
          limit: D4.getNamedArgWithDefault<int>(named, 'limit', 20)),
      kHostApiLibrary,
    );
    interpreter.registertopLevelFunction(
      'hostLog',
      (visitor, positional, named, typeArgs) {
        api.log(D4.getRequiredArg<String>(positional, 0, 'message', 'hostLog'));
        return null;
      },
      kHostApiLibrary,
    );
    // A JSON helper so extensions do not hand-roll encoding for storage.
    interpreter.registertopLevelFunction(
      'hostJsonEncode',
      (visitor, positional, named, typeArgs) =>
          jsonEncode(D4.getRequiredArg<Object>(positional, 0, 'value',
              'hostJsonEncode')),
      kHostApiLibrary,
    );
    interpreter.registertopLevelFunction(
      'hostJsonDecode',
      (visitor, positional, named, typeArgs) => jsonDecode(
          D4.getRequiredArg<String>(positional, 0, 'source',
              'hostJsonDecode')),
      kHostApiLibrary,
    );
  }
}

/// The Dart preamble every extension gets: the host API contract as real
/// Dart signatures. Loaded as a source file in the bundle's import graph so
/// the analyzer sees the names.
const String kHostApiStub = '''
// Host API for BuckMe extensions. Provided by the host at runtime; the
// functions below are the contract (implemented natively, do not define).
Future<void> hostStorageSet(String key, String value) => throw UnimplementedError();
Future<String> hostStorageGet(String key) => throw UnimplementedError();
Future<String> hostFetch(String url) => throw UnimplementedError();
Future<void> hostNotify({required String title, required String body}) => throw UnimplementedError();
String get hostUserName => throw UnimplementedError();
String get hostUserHandle => throw UnimplementedError();
double get hostCheckingBalance => throw UnimplementedError();
double get hostSavingsBalance => throw UnimplementedError();
List<Map<String, dynamic>> hostRecentTransactions({int limit = 20}) => throw UnimplementedError();
void hostLog(String message) => throw UnimplementedError();
String hostJsonEncode(Object value) => throw UnimplementedError();
dynamic hostJsonDecode(String source) => throw UnimplementedError();
''';
