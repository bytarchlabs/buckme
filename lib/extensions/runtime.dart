// The extension runtime: loads a bundle and renders its UI.
//
// A bundle is a set of Dart source files keyed by path, plus a manifest.
// The runtime:
//  1. hands the sources to a SourceFlutterD4rt interpreter (full Flutter
//     Material bridge, so the extension builds real widgets)
//  2. injects a per-extension host API as top-level functions under the
//     documented `package:ext_api/ext_api.dart` URI and under any bundled
//     host API stub path, so the extension calls `hostNotify()`,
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

import 'package:buckme_savings/extensions/bundle_paths.dart';
import 'package:buckme_savings/extensions/host_api.dart';
import 'package:buckme_savings/extensions/manifest.dart';
import 'package:buckme_savings/extensions/permissions.dart';

/// The library URI the host API is registered under. Extensions import it
/// with `import 'package:ext_api/ext_api.dart';`.
const String kHostApiLibrary = 'package:ext_api/ext_api.dart';

/// Banner carried by the host API stub (`lib/ext_api.dart` in the example
/// bundles). A bundled source containing it is served from the host API
/// bridge instead of being interpreted, so its throwing stubs never run.
const String kHostApiStubMarker = 'Host API for BuckMe extensions';

/// Library URIs the host API must be registered under for [sources]: the
/// documented `package:ext_api/ext_api.dart`, plus any bundled copy of the
/// host API stub an extension imports relatively (for example
/// `lib/ext_api.dart`). Registering the stub's own path as a bridged library
/// makes the interpreter bind the extension's calls to the host
/// implementations instead of executing the stub's throwing functions.
List<String> hostApiLibrariesFor(Map<String, String> sources) {
  final libraries = <String>[kHostApiLibrary];
  for (final entry in sources.entries) {
    if (entry.value.contains(kHostApiStubMarker) &&
        !libraries.contains(entry.key)) {
      libraries.add(entry.key);
    }
  }
  return libraries;
}

class ExtensionLoadException implements Exception {
  ExtensionLoadException(this.message);
  final String message;

  @override
  String toString() => message;
}

class ExtensionRuntime {
  // `reuseAcrossRuns: false` keeps the interpreter from serving the host API
  // module out of its process-global bridged-module cache: that cache would
  // reuse the closures (and therefore the extension id and permission grants)
  // of whichever extension was opened first. Each extension build gets fresh
  // module environments bound to its own ExtensionHostApi instead.
  ExtensionRuntime._()
      : _runner = SourceFlutterD4rt.withInterpreter(
            D4rt(reuseAcrossRuns: false));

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
      _injectHostApi(interpreter, api, hostApiLibrariesFor(sources));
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
  /// resolving only relative imports between the bundle's own files. Imports
  /// resolve against the importing file's directory (`lib/main.dart` +
  /// `ext_api.dart` -> `lib/ext_api.dart`). A file importing something
  /// outside the bundle (or a parent path) is rejected.
  SampleProgram _resolveProgram(
      String entrypoint, Map<String, String> sources) {
    try {
      return SampleProgram(
        libraryUri: entrypoint,
        basePath: '',
        sources: resolveBundleSources(entrypoint, sources),
      );
    } on BundleImportException catch (e) {
      throw ExtensionLoadException(e.message);
    }
  }

  /// Registers the host API functions the extension can import. Each is a
  /// thin closure over the per-extension [api], so the permission checks
  /// inside it are the extension's own grants. The signature is
  /// `(visitor, positional, named, typeArgs)` per the D4 bridge contract.
  /// Registered under every library URI in [libraries] so both the
  /// `package:ext_api/ext_api.dart` import and a relative import of a bundled
  /// host API stub resolve to the real implementations.
  void _injectHostApi(
      D4rt interpreter, ExtensionHostApi api, Iterable<String> libraries) {
    for (final library in libraries) {
      _injectHostApiInto(interpreter, api, library);
    }
  }

  void _injectHostApiInto(
      D4rt interpreter, ExtensionHostApi api, String library) {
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
      library,
    );
    interpreter.registertopLevelFunction(
      'hostStorageGet',
      (visitor, positional, named, typeArgs) => api.storageGet(
          D4.getRequiredArg<String>(positional, 0, 'key', 'hostStorageGet')),
      library,
    );
    interpreter.registertopLevelFunction(
      'hostFetch',
      (visitor, positional, named, typeArgs) =>
          api.fetch(D4.getRequiredArg<String>(positional, 0, 'url', 'hostFetch')),
      library,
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
      library,
    );
    interpreter.registerGlobalGetter(
        'hostUserName', () => api.userName, library);
    interpreter.registerGlobalGetter(
        'hostUserHandle', () => api.userHandle, library);
    interpreter.registerGlobalGetter(
        'hostCheckingBalance', () => api.checkingBalance, library);
    interpreter.registerGlobalGetter(
        'hostSavingsBalance', () => api.savingsBalance, library);
    interpreter.registertopLevelFunction(
      'hostRecentTransactions',
      (visitor, positional, named, typeArgs) => api.recentTransactions(
          limit: D4.getNamedArgWithDefault<int>(named, 'limit', 20)),
      library,
    );
    interpreter.registertopLevelFunction(
      'hostLog',
      (visitor, positional, named, typeArgs) {
        api.log(D4.getRequiredArg<String>(positional, 0, 'message', 'hostLog'));
        return null;
      },
      library,
    );
    // A JSON helper so extensions do not hand-roll encoding for storage.
    interpreter.registertopLevelFunction(
      'hostJsonEncode',
      (visitor, positional, named, typeArgs) =>
          jsonEncode(D4.getRequiredArg<Object>(positional, 0, 'value',
              'hostJsonEncode')),
      library,
    );
    interpreter.registertopLevelFunction(
      'hostJsonDecode',
      (visitor, positional, named, typeArgs) => jsonDecode(
          D4.getRequiredArg<String>(positional, 0, 'source',
              'hostJsonDecode')),
      library,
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
