// The extension runtime: loads a bundle and renders its UI.
//
// A bundle is a set of Dart source files keyed by path, plus a manifest.
// The runtime:
//  1. resolves the bundle's relative imports and substitutes a generated
//     host API wrapper for `package:ext_api/ext_api.dart` and for any
//     bundled host API stub, so `hostNotify()`, `hostFetch()` and friends
//     forward to the host without the extension seeing permission checks
//  2. hands the sources to a SourceFlutterD4rt interpreter (full Flutter
//     Material bridge, so the extension builds real widgets) and calls the
//     entrypoint's top-level `build(BuildContext)`
//  3. returns the resulting native Widget
//
// The wrapper embeds the extension id and calls one stateless native
// dispatcher (`buckmeHostCall`), registered once per interpreter under
// `package:buckme_host/host.dart`. The dispatcher looks the id up in
// ExtensionApiRegistry and forwards to that extension's own
// ExtensionHostApi, so per-extension permission checks never depend on
// re-registering bridged functions (whose pooled registries are cached for
// the life of the interpreter).
//
// Security: the interpreter's own permission system (no filesystem, no
// network, no processes, no isolates by default) is the inner ring; the
// ExtensionHostApi permission checks are the outer ring. An extension that
// tries `dart:io` gets a runtime error, not host data.

import 'dart:async';
import 'dart:convert';
import 'dart:isolate';

import 'package:flutter/material.dart';
import 'package:tom_d4rt/tom_d4rt.dart';
import 'package:tom_d4rt_flutter/tom_d4rt_flutter.dart';
import 'package:tom_d4rt_flutter_ast/tom_d4rt_flutter_ast.dart' as d4ast;

import 'package:buckme_savings/extensions/ast_bundle_codec.dart';
import 'package:buckme_savings/extensions/bundle_paths.dart';
import 'package:buckme_savings/extensions/bundle_prepare.dart';
import 'package:buckme_savings/extensions/host_api.dart';
import 'package:buckme_savings/extensions/host_api_wrapper.dart';
import 'package:buckme_savings/extensions/manifest.dart';
import 'package:buckme_savings/extensions/online_access.dart';
import 'package:buckme_savings/extensions/permissions.dart';
import 'package:buckme_savings/extensions/slot_support.dart';

export 'package:buckme_savings/extensions/host_api_wrapper.dart';
export 'package:buckme_savings/extensions/bundle_prepare.dart'
    show prepareExtensionSources;

const String _hostDispatcherPackage = 'buckme_host';

/// Converts a map argument bridged from interpreted code, or null.
Map<String, dynamic>? _hostMapArg(Object? raw) {
  if (raw is! Map) return null;
  return <String, dynamic>{
    for (final entry in raw.entries) entry.key.toString(): entry.value,
  };
}

Map<String, String> _hostStringMapArg(Object? raw) {
  if (raw is! Map) return const <String, String>{};
  return <String, String>{
    for (final entry in raw.entries)
      entry.key.toString(): entry.value?.toString() ?? '',
  };
}

List<Map<String, dynamic>> _hostMarkerListArg(Object? raw) {
  if (raw is! List) return const <Map<String, dynamic>>[];
  final out = <Map<String, dynamic>>[];
  for (final item in raw) {
    final map = _hostMapArg(item);
    if (map != null) out.add(map);
  }
  return out;
}

String _optStringArg(List<Object?> positional, int index, String fallback) =>
    positional.length > index && positional[index] is String
    ? positional[index] as String
    : fallback;

String? _optNullableStringArg(List<Object?> positional, int index) =>
    positional.length > index && positional[index] is String
    ? positional[index] as String
    : null;

bool _optBoolArg(List<Object?> positional, int index, bool fallback) =>
    positional.length > index && positional[index] is bool
    ? positional[index] as bool
    : fallback;

int _optIntArg(List<Object?> positional, int index, int fallback) {
  if (positional.length <= index) return fallback;
  final value = positional[index];
  if (value is num) return value.toInt();
  return int.tryParse(value?.toString() ?? '') ?? fallback;
}

class ExtensionLoadException implements Exception {
  ExtensionLoadException(this.message);
  final String message;

  @override
  String toString() => message;
}

class ExtensionRuntime {
  // `reuseAcrossRuns: false` keeps the interpreter from reusing bridged
  // module environments across extension builds. The host dispatcher is
  // stateless, so sharing would not leak grants, but fresh module
  // environments per build keep script state and interpreted top-level
  // variables from leaking between extensions.
  ExtensionRuntime._()
    : _runner = SourceFlutterD4rt.withInterpreter(
        D4rt(reuseAcrossRuns: false),
      ) {
    _registerHostDispatcher();
  }

  static final ExtensionRuntime instance = ExtensionRuntime._();

  final SourceFlutterD4rt _runner;

  /// Analyzer-free interpreter for precompiled AST bundles. It is created on
  /// first use so source-only installs never pay for the second bridge set.
  d4ast.FlutterD4rt? _astRunner;

  /// Decoded AST bundles by extension id + encoded payload, so repeated media
  /// calls do not re-gunzip and re-parse the 2.4 MB module graph each time.
  final Map<String, ({String encoded, d4ast.AstBundle bundle})> _astCache = {};

  /// Slot entry-point checks by extension id, version and bundle size. Slot
  /// support is not in the manifest, so these let a screen with a slot skip
  /// extensions that do not define `buildSlot` / `slotData` without starting
  /// the interpreter (which blocks the UI isolate).
  final Map<String, bool> _slotSupportCache = {};

  bool _warmedUp = false;

  /// Moves the interpreter's one-time warm-up (analyzer front-end, bridge
  /// registration) off the first extension frame. Call once at startup.
  Future<void> warmup() async {
    if (_warmedUp) return;
    _warmedUp = true;
    _runner.warmup();
  }

  /// Registers the single native dispatcher every generated host API wrapper
  /// calls. It is registered once, in its own package, so the interpreter's
  /// pooled registries stay stable across builds; per-extension binding
  /// happens through the extension id passed by the wrapper.
  void _registerHostDispatcher() {
    final interpreter = _runner.interpreter;
    if (interpreter.providePackage(_hostDispatcherPackage) == false) {
      interpreter.registertopLevelFunction(
        'buckmeHostCall',
        (visitor, positional, named, typeArgs) => _dispatchHostCall(positional),
        kHostDispatcherLibrary,
      );
    }
  }

  d4ast.FlutterD4rt _ast() {
    final existing = _astRunner;
    if (existing != null) return existing;
    final runner = d4ast.FlutterD4rt.withInterpreter(
      d4ast.D4rtRunner(reuseAcrossRuns: false),
    );
    final interpreter = runner.interpreter;
    if (interpreter.providePackage(_hostDispatcherPackage) == false) {
      interpreter.registertopLevelFunction(
        'buckmeHostCall',
        (visitor, positional, named, typeArgs) => _dispatchHostCall(positional),
        kHostDispatcherLibrary,
      );
    }
    _astRunner = runner;
    return runner;
  }

  d4ast.AstBundle _astBundleFor(
    ExtensionManifest manifest,
    Map<String, String> sources,
  ) {
    final encoded = sources[kAstBundleSourceKey];
    if (encoded == null || encoded.isEmpty) {
      throw ExtensionLoadException(
        'The compiled bundle for "${manifest.name}" is missing',
      );
    }
    final cached = _astCache[manifest.id];
    if (cached != null && cached.encoded == encoded) return cached.bundle;
    final bundle = d4ast.AstBundle.fromBytes(base64Decode(encoded));
    _astCache[manifest.id] = (encoded: encoded, bundle: bundle);
    return bundle;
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
    if (sources[kAstBundleSourceKey] == null &&
        sources[manifest.entrypoint] == null) {
      throw ExtensionLoadException(
        'Entrypoint ${manifest.entrypoint} is missing from the bundle',
      );
    }
    final onlineRequired = manifest.access != null;
    if (onlineRequired &&
        !ExtensionOnlineAccess.instance.isVerified(manifest.id)) {
      throw ExtensionLoadException(
        'Connect to the internet to verify your subscription before opening '
        '"${manifest.name}".',
      );
    }
    final api = ExtensionHostApi(
      extensionId: manifest.id,
      grants: grants,
      onlineRequired: onlineRequired,
    );
    try {
      ExtensionApiRegistry.instance.register(api);
      if (sources[kAstBundleSourceKey] != null) {
        final runner = _ast();
        final bundle = _astBundleFor(manifest, sources);
        return runner.build<Widget>(bundle, context);
      }
      final prepared = prepareExtensionSources(
        extensionId: manifest.id,
        entrypoint: manifest.entrypoint,
        sources: sources,
      );
      final interpreter = _runner.interpreter;
      final raw = interpreter.execute(
        library: manifest.entrypoint,
        sources: prepared,
        basePath: null,
        allowFileSystemImports: false,
        name: 'build',
        positionalArgs: [context],
      );
      final widget = D4.unwrapAs<Widget>(raw, visitor: interpreter.visitor);
      return widget;
    } on BundleImportException catch (e) {
      throw ExtensionLoadException(e.message);
    } catch (e) {
      ExtensionLog.instance.add(manifest.id, 'load failed: ${e.toString()}');
      throw ExtensionLoadException(
        'Extension "${manifest.name}" could not be loaded',
      );
    }
  }

  /// Whether [manifest]'s installed bundle has a slot entry point at all.
  ///
  /// Source bundles are scanned directly. Compiled AST bundles are decoded in
  /// a background isolate and the answer is cached, so opening a host screen
  /// never has to start the interpreter just to discover that an extension
  /// contributes nothing.
  Future<bool> supportsSlot({
    required ExtensionManifest manifest,
    required Map<String, String> sources,
  }) async {
    final ast = sources[kAstBundleSourceKey];
    if (ast == null || ast.isEmpty) {
      return sourcesDeclareSlotEntryPoint(sources);
    }
    final key = '${manifest.id}@${manifest.version}#${ast.length}';
    final cached = _slotSupportCache[key];
    if (cached != null) return cached;
    final supported = await Isolate.run(
      () => astBundleDeclaresSlotEntryPoint(ast),
    );
    _slotSupportCache[key] = supported;
    return supported;
  }

  /// Renders an extension's contribution to a host screen slot.
  ///
  /// The extension's entrypoint may define
  /// `Widget? buildSlot(BuildContext context, String slot, String argsJson)`.
  /// Extensions without it contribute nothing, and anything that throws is
  /// logged and skipped so one broken extension cannot break a host screen.
  Future<Widget?> buildSlot({
    required ExtensionManifest manifest,
    required Map<String, String> sources,
    required ExtensionGrants grants,
    required BuildContext context,
    required String slot,
    required String argsJson,
  }) async {
    if (sources[kAstBundleSourceKey] == null &&
        sources[manifest.entrypoint] == null) {
      return null;
    }
    if (manifest.access != null &&
        !ExtensionOnlineAccess.instance.isVerified(manifest.id)) {
      return null;
    }
    final api = ExtensionHostApi(
      extensionId: manifest.id,
      grants: grants,
      onlineRequired: manifest.access != null,
    );
    try {
      ExtensionApiRegistry.instance.register(api);
      if (sources[kAstBundleSourceKey] != null) {
        final runner = _ast();
        final bundle = _astBundleFor(manifest, sources);
        final raw = await runner.executeAsync<Object?>(
          bundle,
          name: 'buildSlot',
          positionalArgs: <Object?>[context, slot, argsJson],
        );
        return raw is Widget ? raw : null;
      }
      final prepared = prepareExtensionSources(
        extensionId: manifest.id,
        entrypoint: manifest.entrypoint,
        sources: sources,
      );
      final interpreter = _runner.interpreter;
      final raw = await interpreter.executeAsAsync<Object?>(
        library: manifest.entrypoint,
        sources: prepared,
        basePath: null,
        allowFileSystemImports: false,
        name: 'buildSlot',
        positionalArgs: [context, slot, argsJson],
      );
      if (raw == null) return null;
      return D4.unwrapAs<Widget>(raw, visitor: interpreter.visitor);
    } catch (e) {
      ExtensionLog.instance.add(manifest.id, 'slot $slot failed: $e');
      return null;
    }
  }

  /// Data-only slot contribution: the extension's entrypoint may define
  /// `String? slotData(String slot, String argsJson)` returning JSON
  /// `{"items":[{"title","subtitle","icon","color","route"}]}`. The host
  /// renders those items with its own native rows. Returns null when the
  /// extension has no data for the slot.
  Future<String?> slotData({
    required ExtensionManifest manifest,
    required Map<String, String> sources,
    required ExtensionGrants grants,
    required String slot,
    required String argsJson,
  }) async {
    if (sources[kAstBundleSourceKey] == null &&
        sources[manifest.entrypoint] == null) {
      return null;
    }
    if (manifest.access != null &&
        !ExtensionOnlineAccess.instance.isVerified(manifest.id)) {
      return null;
    }
    final api = ExtensionHostApi(
      extensionId: manifest.id,
      grants: grants,
      onlineRequired: manifest.access != null,
    );
    try {
      ExtensionApiRegistry.instance.register(api);
      if (sources[kAstBundleSourceKey] != null) {
        final runner = _ast();
        final bundle = _astBundleFor(manifest, sources);
        final raw = await runner.executeAsync<Object?>(
          bundle,
          name: 'slotData',
          positionalArgs: <Object?>[slot, argsJson],
        );
        return raw is String ? raw : null;
      }
      final prepared = prepareExtensionSources(
        extensionId: manifest.id,
        entrypoint: manifest.entrypoint,
        sources: sources,
      );
      final interpreter = _runner.interpreter;
      final raw = await interpreter.executeAsAsync<Object?>(
        library: manifest.entrypoint,
        sources: prepared,
        basePath: null,
        allowFileSystemImports: false,
        name: 'slotData',
        positionalArgs: [slot, argsJson],
      );
      return raw is String ? raw : null;
    } catch (e) {
      ExtensionLog.instance.add(manifest.id, 'slotData $slot failed: $e');
      return null;
    }
  }

  /// Calls an extension's top-level `mediaOp(String requestJson)` entrypoint
  /// for the native media center. The extension performs its own
  /// permission-checked host calls and returns a JSON string.
  Future<String> invokeMedia({
    required ExtensionManifest manifest,
    required Map<String, String> sources,
    required ExtensionGrants grants,
    required String requestJson,
  }) async {
    if (sources[kAstBundleSourceKey] == null &&
        sources[manifest.entrypoint] == null) {
      throw ExtensionLoadException(
        'Entrypoint ${manifest.entrypoint} is missing from the bundle',
      );
    }
    final onlineRequired = manifest.access != null;
    if (onlineRequired &&
        !ExtensionOnlineAccess.instance.isVerified(manifest.id)) {
      throw const ExtensionOnlineRequiredException();
    }
    final api = ExtensionHostApi(
      extensionId: manifest.id,
      grants: grants,
      onlineRequired: onlineRequired,
    );
    try {
      ExtensionApiRegistry.instance.register(api);
      if (sources[kAstBundleSourceKey] != null) {
        final runner = _ast();
        final bundle = _astBundleFor(manifest, sources);
        final raw = await runner.executeAsync<Object?>(
          bundle,
          name: 'mediaOp',
          positionalArgs: <Object?>[requestJson],
        );
        return raw is String ? raw : '${raw ?? ''}';
      }
      final prepared = prepareExtensionSources(
        extensionId: manifest.id,
        entrypoint: manifest.entrypoint,
        sources: sources,
      );
      // Media calls are the heavy interpreter work: run them in a background
      // isolate so browsing and the player stay smooth. Host calls are
      // proxied back to this isolate, where the plugins live. Falls back to
      // running inline when the interpreter cannot run off the UI isolate.
      debugPrint(
        'media call ${manifest.id}: ${requestJson.length > 120 ? requestJson.substring(0, 120) : requestJson}',
      );
      if (await _supportsIsolatedMedia()) {
        try {
          final result = await _runMediaInIsolate(
            prepared,
            manifest.entrypoint,
            requestJson,
          );
          debugPrint('media isolate result: ${result.length} chars');
          return result;
        } catch (e) {
          // Any isolate failure retries inline: the call must still work,
          // even if it means the old (blocking) path.
          debugPrint('Extension media isolate failed, running inline: $e');
        }
      }
      final interpreter = _runner.interpreter;
      final raw = await interpreter.executeAsAsync<Object?>(
        library: manifest.entrypoint,
        sources: prepared,
        basePath: null,
        allowFileSystemImports: false,
        name: 'mediaOp',
        positionalArgs: [requestJson],
      );
      return raw is String ? raw : '${raw ?? ''}';
    } on BundleImportException catch (e) {
      throw ExtensionLoadException(e.message);
    } catch (e, stack) {
      final detail = e.toString();
      ExtensionLog.instance.add(manifest.id, 'media call failed: $detail');
      // Keep the cause in the message: the media screen shows it, so a
      // failing provider can be diagnosed without a log viewer.
      final short = detail.length > 180 ? detail.substring(0, 180) : detail;
      final frames = stack
          .toString()
          .split('\n')
          .where((line) => line.trim().isNotEmpty)
          .take(4)
          .map((line) => line.trim())
          .join(' | ');
      throw ExtensionLoadException(
        'Extension "${manifest.name}" could not provide media data: $short'
        '${frames.isEmpty ? '' : ' [$frames]'}',
      );
    }
  }

  /// Forwards one wrapper call to the extension's [ExtensionHostApi]. The
  /// wrapper passes `[extensionId, op, ...positional]`, flattening its named
  /// arguments into positional slots for the dispatcher.
  Object? _dispatchHostCall(List<Object?> positional) {
    final extensionId = D4.getRequiredArg<String>(
      positional,
      0,
      'extensionId',
      'buckmeHostCall',
    );
    final api = ExtensionApiRegistry.instance.lookup(extensionId);
    if (api == null) {
      throw StateError('Extension "$extensionId" is not loaded');
    }
    return _dispatchApiCall(api, positional);
  }
}

Object? _dispatchApiCall(ExtensionHostApi api, List<Object?> positional) {
  final op = D4.getRequiredArg<String>(positional, 1, 'op', 'buckmeHostCall');
  switch (op) {
    case 'storageSet':
      final key = D4.getRequiredArg<String>(
        positional,
        2,
        'key',
        'hostStorageSet',
      );
      final value = D4.getRequiredArg<String>(
        positional,
        3,
        'value',
        'hostStorageSet',
      );
      return () async {
        await api.storageSet(key, value);
        return null;
      }();
    case 'storageGet':
      return api.storageGet(
        D4.getRequiredArg<String>(positional, 2, 'key', 'hostStorageGet'),
      );
    case 'fetch':
      return api.fetch(
        D4.getRequiredArg<String>(positional, 2, 'url', 'hostFetch'),
        headers: _hostStringMapArg(
          positional.length > 3 ? positional[3] : null,
        ),
        referer: _optNullableStringArg(positional, 4),
        method: _optStringArg(positional, 5, 'GET'),
        body: _optStringArg(positional, 6, ''),
      );
    case 'http':
      return api.httpRequest(
        D4.getRequiredArg<String>(positional, 2, 'url', 'hostHttp'),
        method: _optStringArg(positional, 3, 'GET'),
        headers: _hostStringMapArg(
          positional.length > 4 ? positional[4] : null,
        ),
        cookies: _hostStringMapArg(
          positional.length > 5 ? positional[5] : null,
        ),
        body: _optStringArg(positional, 6, ''),
        followRedirects: _optBoolArg(positional, 7, true),
      );
    case 'postForm':
      return api.postForm(
        D4.getRequiredArg<String>(positional, 2, 'url', 'hostPostForm'),
        _hostStringMapArg(positional.length > 3 ? positional[3] : null),
        headers: _hostStringMapArg(
          positional.length > 4 ? positional[4] : null,
        ),
      );
    case 'postJson':
      return api.postJson(
        D4.getRequiredArg<String>(positional, 2, 'url', 'hostPostJson'),
        positional.length > 3 ? positional[3] : null,
        headers: _hostStringMapArg(
          positional.length > 4 ? positional[4] : null,
        ),
      );
    case 'sniffStream':
      return api.sniffStream(
        D4.getRequiredArg<String>(positional, 2, 'url', 'hostSniffStream'),
        referer: _optStringArg(positional, 3, ''),
        timeoutMs: _optIntArg(positional, 4, 20000),
      );
    case 'webFetch':
      return api.webFetch(
        D4.getRequiredArg<String>(positional, 2, 'url', 'hostWebFetch'),
        referer: _optStringArg(positional, 3, ''),
        timeoutMs: _optIntArg(positional, 4, 30000),
      );
    case 'extractMedia':
      return api.extractMedia(
        D4.getRequiredArg<String>(positional, 2, 'url', 'hostExtractMedia'),
      );
    case 'extractMediaAll':
      final rawUrls = positional.length > 2 && positional[2] is List
          ? (positional[2] as List).whereType<String>().toList()
          : <String>[];
      return api.extractMediaAll(rawUrls);
    case 'htmlParse':
      return api.htmlParse(
        D4.getRequiredArg<String>(positional, 2, 'html', 'hostHtmlParse'),
      );
    case 'htmlSelect':
      return api.htmlSelect(
        D4.getRequiredArg<String>(positional, 2, 'nodeId', 'hostHtmlSelect'),
        D4.getRequiredArg<String>(positional, 3, 'selector', 'hostHtmlSelect'),
      );
    case 'htmlAttr':
      return api.htmlAttr(
        D4.getRequiredArg<String>(positional, 2, 'nodeId', 'hostHtmlAttr'),
        D4.getRequiredArg<String>(positional, 3, 'name', 'hostHtmlAttr'),
      );
    case 'htmlText':
      return api.htmlText(
        D4.getRequiredArg<String>(positional, 2, 'nodeId', 'hostHtmlText'),
      );
    case 'htmlOwnText':
      return api.htmlOwnText(
        D4.getRequiredArg<String>(positional, 2, 'nodeId', 'hostHtmlOwnText'),
      );
    case 'htmlInnerHtml':
      return api.htmlInnerHtml(
        D4.getRequiredArg<String>(positional, 2, 'nodeId', 'hostHtmlInnerHtml'),
      );
    case 'htmlOuterHtml':
      return api.htmlOuterHtml(
        D4.getRequiredArg<String>(positional, 2, 'nodeId', 'hostHtmlOuterHtml'),
      );
    case 'htmlTag':
      return api.htmlTag(
        D4.getRequiredArg<String>(positional, 2, 'nodeId', 'hostHtmlTag'),
      );
    case 'htmlParent':
      return api.htmlParent(
        D4.getRequiredArg<String>(positional, 2, 'nodeId', 'hostHtmlParent'),
      );
    case 'htmlClear':
      api.htmlClear();
      return null;
    case 'formFields':
      return api.formFields(
        D4.getRequiredArg<String>(positional, 2, 'html', 'hostFormFields'),
      );
    case 'formQuery':
      return api.formQuery(
        _hostStringMapArg(positional.length > 2 ? positional[2] : null),
      );
    case 'embeddedUrls':
      return api.embeddedUrls(
        D4.getRequiredArg<String>(positional, 2, 'html', 'hostEmbeddedUrls'),
        D4.getRequiredArg<String>(positional, 3, 'base', 'hostEmbeddedUrls'),
      );
    case 'unpackJs':
      return api.unpackJs(
        D4.getRequiredArg<String>(positional, 2, 'script', 'hostUnpackJs'),
      );
    case 'getPacked':
      return api.getPacked(
        D4.getRequiredArg<String>(positional, 2, 'script', 'hostGetPacked'),
      );
    case 'unpackPacker':
      return api.unpackPacker(
        D4.getRequiredArg<String>(positional, 2, 'script', 'hostUnpackPacker'),
      );
    case 'cryptoJsDecrypt':
      return api.cryptoJsDecrypt(
        D4.getRequiredArg<String>(
          positional,
          2,
          'password',
          'hostCryptoJsDecrypt',
        ),
        D4.getRequiredArg<String>(
          positional,
          3,
          'cipherText',
          'hostCryptoJsDecrypt',
        ),
      );
    case 'cryptoJsEncrypt':
      return api.cryptoJsEncrypt(
        D4.getRequiredArg<String>(
          positional,
          2,
          'password',
          'hostCryptoJsEncrypt',
        ),
        D4.getRequiredArg<String>(
          positional,
          3,
          'plainText',
          'hostCryptoJsEncrypt',
        ),
      );
    case 'aesDecrypt':
      return api.aesCbcDecrypt(
        D4.getRequiredArg<String>(positional, 2, 'data', 'hostAesCbcDecrypt'),
        D4.getRequiredArg<String>(positional, 3, 'key', 'hostAesCbcDecrypt'),
        D4.getRequiredArg<String>(positional, 4, 'iv', 'hostAesCbcDecrypt'),
        padding: _optBoolArg(positional, 5, true),
        encoding: _optStringArg(positional, 6, 'hex'),
      );
    case 'aesEncrypt':
      return api.aesCbcEncrypt(
        D4.getRequiredArg<String>(positional, 2, 'text', 'hostAesCbcEncrypt'),
        D4.getRequiredArg<String>(positional, 3, 'key', 'hostAesCbcEncrypt'),
        D4.getRequiredArg<String>(positional, 4, 'iv', 'hostAesCbcEncrypt'),
        padding: _optBoolArg(positional, 5, true),
        encoding: _optStringArg(positional, 6, 'hex'),
      );
    case 'md5':
      return api.md5Text(
        D4.getRequiredArg<String>(positional, 2, 'text', 'hostMd5'),
      );
    case 'base64Encode':
      return api.base64EncodeText(
        D4.getRequiredArg<String>(positional, 2, 'text', 'hostBase64Encode'),
      );
    case 'base64Decode':
      return api.base64DecodeText(
        D4.getRequiredArg<String>(positional, 2, 'data', 'hostBase64Decode'),
      );
    case 'hexEncode':
      return api.hexEncodeText(
        D4.getRequiredArg<String>(positional, 2, 'text', 'hostHexEncode'),
      );
    case 'hexDecode':
      return api.hexDecodeText(
        D4.getRequiredArg<String>(positional, 2, 'hex', 'hostHexDecode'),
      );
    case 'urlEncode':
      return api.urlEncodeText(
        D4.getRequiredArg<String>(positional, 2, 'text', 'hostUrlEncode'),
      );
    case 'urlDecode':
      return api.urlDecodeText(
        D4.getRequiredArg<String>(positional, 2, 'text', 'hostUrlDecode'),
      );
    case 'fixUrl':
      return api.fixUrlForExtension(
        D4.getRequiredArg<String>(positional, 2, 'url', 'hostFixUrl'),
        D4.getRequiredArg<String>(positional, 3, 'base', 'hostFixUrl'),
      );
    case 'qualityFromName':
      return api.qualityFromNameForExtension(
        D4.getRequiredArg<String>(
          positional,
          2,
          'label',
          'hostQualityFromName',
        ),
      );
    case 'qualityLabel':
      final quality = positional.length > 2 && positional[2] is num
          ? (positional[2] as num).toInt()
          : 0;
      return api.qualityLabelForExtension(quality);
    case 'normalizeLanguage':
      return api.normalizeLanguageForExtension(
        D4.getRequiredArg<String>(
          positional,
          2,
          'label',
          'hostNormalizeLanguage',
        ),
      );
    case 'languageName':
      return api.languageNameForExtension(
        D4.getRequiredArg<String>(positional, 2, 'code', 'hostLanguageName'),
      );
    case 'parseHls':
      return api.parseHlsForExtension(
        D4.getRequiredArg<String>(positional, 2, 'text', 'hostParseHls'),
        D4.getRequiredArg<String>(positional, 3, 'base', 'hostParseHls'),
      );
    case 'manifestLinks':
      return api.manifestLinksForExtension(
        D4.getRequiredArg<String>(positional, 2, 'json', 'hostManifestLinks'),
      );
    case 'extractJson':
      return api.extractJsonText(
        D4.getRequiredArg<String>(positional, 2, 'source', 'hostExtractJson'),
        D4.getRequiredArg<String>(positional, 3, 'marker', 'hostExtractJson'),
      );
    case 'notify':
      final title = D4.getRequiredArg<String>(
        positional,
        2,
        'title',
        'hostNotify',
      );
      final body = D4.getRequiredArg<String>(
        positional,
        3,
        'body',
        'hostNotify',
      );
      return () async {
        await api.notify(title: title, body: body);
        return null;
      }();
    case 'socketOpen':
      return api.socketOpen(
        _optStringArg(positional, 2, ''),
        headers: _hostStringMapArg(positional.length > 3 ? positional[3] : null),
      );
    case 'socketSend':
      return () async {
        await api.socketSend(
          _optStringArg(positional, 2, ''),
          _optStringArg(positional, 3, ''),
        );
        return null;
      }();
    case 'socketSendBytes':
      return () async {
        await api.socketSendBytes(
          _optStringArg(positional, 2, ''),
          _optStringArg(positional, 3, ''),
        );
        return null;
      }();
    case 'socketPoll':
      return api.socketPoll(_optStringArg(positional, 2, ''));
    case 'socketError':
      return api.socketError(_optStringArg(positional, 2, ''));
    case 'socketClose':
      return () async {
        await api.socketClose(_optStringArg(positional, 2, ''));
        return null;
      }();
    case 'tcpOpen':
      return api.tcpOpen(
        _optStringArg(positional, 2, ''),
        _optIntArg(positional, 3, 0),
        tls: _optBoolArg(positional, 4, false),
      );
    case 'tcpSend':
      return () async {
        await api.tcpSend(
          _optStringArg(positional, 2, ''),
          _optStringArg(positional, 3, ''),
          isBase64: _optBoolArg(positional, 4, false),
        );
        return null;
      }();
    case 'tcpPoll':
      return api.tcpPoll(_optStringArg(positional, 2, ''));
    case 'tcpError':
      return api.tcpError(_optStringArg(positional, 2, ''));
    case 'tcpClose':
      return () async {
        await api.tcpClose(_optStringArg(positional, 2, ''));
        return null;
      }();
    case 'udpOpen':
      return api.udpOpen(
        _optStringArg(positional, 2, ''),
        _optIntArg(positional, 3, 0),
      );
    case 'udpSend':
      return () async {
        await api.udpSend(
          _optStringArg(positional, 2, ''),
          _optStringArg(positional, 3, ''),
          host: _optStringArg(positional, 4, ''),
          port: _optIntArg(positional, 5, 0),
          isBase64: _optBoolArg(positional, 6, false),
        );
        return null;
      }();
    case 'udpPoll':
      return api.udpPoll(_optStringArg(positional, 2, ''));
    case 'udpClose':
      return () async {
        api.udpClose(_optStringArg(positional, 2, ''));
        return null;
      }();
    case 'httpStreamOpen':
      return api.httpStreamOpen(
        _optStringArg(positional, 2, ''),
        method: _optStringArg(positional, 3, 'GET'),
        headers: _hostStringMapArg(positional.length > 4 ? positional[4] : null),
        body: _optStringArg(positional, 5, ''),
      );
    case 'httpStreamPoll':
      return api.httpStreamPoll(_optStringArg(positional, 2, ''));
    case 'httpStreamStatus':
      return api.httpStreamStatus(_optStringArg(positional, 2, ''));
    case 'httpStreamError':
      return api.httpStreamError(_optStringArg(positional, 2, ''));
    case 'httpStreamClose':
      return () async {
        await api.httpStreamClose(_optStringArg(positional, 2, ''));
        return null;
      }();
    case 'notifyEx':
      return () async {
        await api.notifyEx(
          title: _optStringArg(positional, 2, ''),
          body: _optStringArg(positional, 3, ''),
          id: _optIntArg(positional, 4, 0),
          icon: _optStringArg(positional, 5, ''),
          largeIcon: _optStringArg(positional, 6, ''),
          color: _optIntArg(positional, 7, 0) == 0
              ? null
              : _optIntArg(positional, 7, 0),
          ongoing: _optBoolArg(positional, 8, false),
          bigText: _optStringArg(positional, 9, ''),
          subText: _optStringArg(positional, 10, ''),
          payload: _optStringArg(positional, 11, ''),
        );
        return null;
      }();
    case 'scheduleNotification':
      return api.scheduleNotification(
        id: _optIntArg(positional, 2, 0),
        atMs: _optIntArg(positional, 3, 0),
        title: _optStringArg(positional, 4, ''),
        body: _optStringArg(positional, 5, ''),
        icon: _optStringArg(positional, 6, ''),
        largeIcon: _optStringArg(positional, 7, ''),
        color: _optIntArg(positional, 8, 0) == 0
            ? null
            : _optIntArg(positional, 8, 0),
        ongoing: _optBoolArg(positional, 9, false),
        bigText: _optStringArg(positional, 10, ''),
        subText: _optStringArg(positional, 11, ''),
      );
    case 'cancelNotification':
      return () async {
        await api.cancelNotification(_optIntArg(positional, 2, 0));
        return null;
      }();
    case 'cancelAllNotifications':
      return () async {
        await api.cancelAllNotifications();
        return null;
      }();
    case 'pickFile':
      return api.pickFile(kind: _optStringArg(positional, 2, 'text'));
    case 'exportFile':
      return api.exportFile(
        _optStringArg(positional, 2, ''),
        _optStringArg(positional, 3, ''),
        isBase64: _optBoolArg(positional, 4, false),
        mime: _optStringArg(positional, 5, ''),
        subject: _optStringArg(positional, 6, ''),
      );
    case 'saveFile':
      return api.saveFile(
        _optStringArg(positional, 2, ''),
        _optStringArg(positional, 3, ''),
        isBase64: _optBoolArg(positional, 4, false),
        folder: _optStringArg(positional, 5, 'extensions'),
      );
    case 'downloadFile':
      return api.downloadFile(
        _optStringArg(positional, 2, ''),
        name: _optStringArg(positional, 3, ''),
        title: _optStringArg(positional, 4, ''),
      );
    case 'canInstallApk':
      return api.canInstallApk();
    case 'openInstallSettings':
      return () async {
        await api.openInstallSettings();
        return null;
      }();
    case 'installApk':
      return api.installApk(_optStringArg(positional, 2, ''));
    case 'startBackgroundTask':
      return api.startBackgroundTask(
        _optStringArg(positional, 2, ''),
        _optIntArg(positional, 3, 15),
        _optStringArg(positional, 4, ''),
        title: _optStringArg(positional, 5, ''),
        body: _optStringArg(positional, 6, ''),
        method: _optStringArg(positional, 7, 'GET'),
        postBody: _optStringArg(positional, 8, ''),
      );
    case 'stopBackgroundTask':
      return () async {
        await api.stopBackgroundTask(_optStringArg(positional, 2, ''));
        return null;
      }();
    case 'markdown':
      return api.markdown(
        _optStringArg(positional, 2, ''),
        fontSize: _optIntArg(positional, 3, 15).toDouble(),
        color: _optStringArg(positional, 4, ''),
        followLinks: _optBoolArg(positional, 5, false),
      );
    case 'webEvalResult':
      return api.webEvalResult(
        _optStringArg(positional, 2, ''),
        _optStringArg(positional, 3, ''),
      );
    case 'webLoadHtml':
      return () async {
        await api.webLoadHtml(
          _optStringArg(positional, 2, ''),
          _optStringArg(positional, 3, ''),
          baseUrl: _optStringArg(positional, 4, ''),
        );
        return null;
      }();
    case 'webForward':
      return api.webForward(_optStringArg(positional, 2, ''));
    case 'webSetUserAgent':
      return () async {
        await api.webSetUserAgent(
          _optStringArg(positional, 2, ''),
          _optStringArg(positional, 3, ''),
        );
        return null;
      }();
    case 'webSetMediaGestures':
      return () async {
        await api.webSetMediaGestures(
          _optStringArg(positional, 2, ''),
          _optBoolArg(positional, 3, true),
        );
        return null;
      }();
    case 'webSetCookie':
      return () async {
        await api.webSetCookie(
          _optStringArg(positional, 2, ''),
          _optStringArg(positional, 3, ''),
          _optStringArg(positional, 4, ''),
          path: _optStringArg(positional, 5, '/'),
        );
        return null;
      }();
    case 'webClearCookies':
      return () async {
        await api.webClearCookies();
        return null;
      }();
    case 'license':
      return api.license;
    case 'userName':
      return api.userName;
    case 'userHandle':
      return api.userHandle;
    case 'checkingBalance':
      return api.checkingBalance;
    case 'savingsBalance':
      return api.savingsBalance;
    case 'savingsGoal':
      return api.savingsGoal;
    case 'setUserHandle':
      return () async {
        await api.setUserHandle(
          D4.getRequiredArg<String>(
            positional,
            2,
            'handle',
            'hostSetUserHandle',
          ),
        );
        return null;
      }();
    case 'setUserName':
      return () async {
        await api.setUserName(
          D4.getRequiredArg<String>(positional, 2, 'name', 'hostSetUserName'),
        );
        return null;
      }();
    case 'availability':
      return api.availability;
    case 'setAvailability':
      return () async {
        await api.setAvailability(
          D4.getRequiredArg<String>(
            positional,
            2,
            'availability',
            'hostSetAvailability',
          ),
        );
        return null;
      }();
    case 'inviteLink':
      return api.inviteLink;
    case 'recentTransactions':
      final rawLimit = positional.length > 2 ? positional[2] : 20;
      final limit = rawLimit is num ? rawLimit.toInt() : 20;
      return api.recentTransactions(limit: limit);
    case 'addTransaction':
      final title = D4.getRequiredArg<String>(
        positional,
        2,
        'title',
        'hostAddTransaction',
      );
      final amount = positional.length > 3 && positional[3] is num
          ? (positional[3] as num).toDouble()
          : 0.0;
      final category = positional.length > 4 && positional[4] is String
          ? positional[4] as String
          : 'other';
      return api.addTransaction(
        title: title,
        amount: amount,
        category: category,
      );
    case 'log':
      api.log(D4.getRequiredArg<String>(positional, 2, 'message', 'hostLog'));
      return null;
    case 'jsonEncode':
      return jsonEncode(
        D4.getRequiredArg<Object>(positional, 2, 'value', 'hostJsonEncode'),
      );
    case 'jsonDecode':
      return jsonDecode(
        D4.getRequiredArg<String>(positional, 2, 'source', 'hostJsonDecode'),
      );
    case 'aiChat':
      return api.aiChat(
        D4.getRequiredArg<String>(positional, 2, 'prompt', 'hostAiChat'),
      );
    case 'aiChatRaw':
      return api.aiChatRaw(
        D4.getRequiredArg<String>(positional, 2, 'prompt', 'hostAiChatRaw'),
        system: _optStringArg(positional, 3, ''),
        maxTokens: _optIntArg(positional, 4, 512),
        temperature: positional.length > 5 && positional[5] is num
            ? (positional[5] as num).toDouble()
            : 0.8,
      );
    case 'aiModels':
      return api.aiModels();
    case 'aiComplete':
      return api.aiComplete(
        D4.getRequiredArg<String>(positional, 2, 'prompt', 'hostAiComplete'),
        system: _optStringArg(positional, 3, ''),
        toolsJson: _optStringArg(positional, 4, ''),
        maxTokens: _optIntArg(positional, 5, 256),
      );
    case 'aiDescribeImage':
      return api.aiDescribeImage(
        D4.getRequiredArg<String>(
          positional,
          2,
          'imageBase64',
          'hostAiDescribeImage',
        ),
      );
    case 'aiTranscribe':
      return api.aiTranscribe(
        D4.getRequiredArg<String>(
          positional,
          2,
          'wavBase64',
          'hostAiTranscribe',
        ),
        language: _optStringArg(positional, 3, 'en'),
      );
    case 'communityPosts':
      return api.communityPosts();
    case 'communityEvents':
      return api.communityEvents();
    case 'postCommunityPost':
      final text = D4.getRequiredArg<String>(
        positional,
        2,
        'text',
        'hostPostCommunityPost',
      );
      final announcement = positional.length > 3 && positional[3] == true;
      return () async {
        final post = await api.postCommunityPost(
          text,
          announcement: announcement,
        );
        return post;
      }();
    case 'postCommunityEvent':
      final title = D4.getRequiredArg<String>(
        positional,
        2,
        'title',
        'hostPostCommunityEvent',
      );
      final rawStart = D4.getRequiredArg<Object>(
        positional,
        3,
        'startAt',
        'hostPostCommunityEvent',
      );
      final startAt = rawStart is num
          ? rawStart.toInt()
          : int.tryParse(rawStart.toString()) ?? 0;
      final place = positional.length > 4 && positional[4] is String
          ? positional[4] as String
          : '';
      final note = positional.length > 5 && positional[5] is String
          ? positional[5] as String
          : '';
      return () async {
        final event = await api.postCommunityEvent(
          title: title,
          startAt: startAt,
          place: place,
          note: note,
        );
        return event;
      }();
    case 'removeCommunityPost':
      return () async {
        await api.removeCommunityPost(
          D4.getRequiredArg<String>(
            positional,
            2,
            'id',
            'hostRemoveCommunityPost',
          ),
        );
        return null;
      }();
    case 'removeCommunityEvent':
      return () async {
        await api.removeCommunityEvent(
          D4.getRequiredArg<String>(
            positional,
            2,
            'id',
            'hostRemoveCommunityEvent',
          ),
        );
        return null;
      }();
    case 'feedMoments':
      return api.feedMoments();
    case 'feedStoryGroups':
      return api.feedStoryGroups();
    case 'isMomentCheered':
      return api.isMomentCheered(
        D4.getRequiredArg<String>(
          positional,
          2,
          'momentId',
          'hostIsMomentCheered',
        ),
      );
    case 'momentCheerCount':
      return api.momentCheerCount(
        D4.getRequiredArg<String>(
          positional,
          2,
          'momentId',
          'hostMomentCheerCount',
        ),
      );
    case 'toggleCheer':
      return api.toggleCheer(
        D4.getRequiredArg<String>(positional, 2, 'momentId', 'hostToggleCheer'),
      );
    case 'storyImage':
      final base64 = D4.getRequiredArg<String>(
        positional,
        2,
        'base64',
        'hostStoryImage',
      );
      final width = positional.length > 3 && positional[3] is num
          ? (positional[3] as num).toDouble()
          : null;
      final height = positional.length > 4 && positional[4] is num
          ? (positional[4] as num).toDouble()
          : null;
      return api.storyImage(base64, width: width, height: height);
    case 'posts':
      return api.posts();
    case 'publishPost':
      final text = D4.getRequiredArg<String>(
        positional,
        2,
        'text',
        'hostPublishPost',
      );
      final photo = positional.length > 4 && positional[4] is String
          ? positional[4] as String
          : null;
      return api.publishPost(text, photo: photo);
    case 'deletePost':
      return () async {
        await api.deletePost(
          D4.getRequiredArg<String>(positional, 2, 'id', 'hostDeletePost'),
        );
        return null;
      }();
    case 'stories':
      return api.stories();
    case 'publishStory':
      final placeName = D4.getRequiredArg<String>(
        positional,
        2,
        'placeName',
        'hostPublishStory',
      );
      final address = D4.getRequiredArg<String>(
        positional,
        3,
        'address',
        'hostPublishStory',
      );
      final rawLat = D4.getRequiredArg<Object>(
        positional,
        4,
        'lat',
        'hostPublishStory',
      );
      final rawLng = D4.getRequiredArg<Object>(
        positional,
        5,
        'lng',
        'hostPublishStory',
      );
      final caption = D4.getRequiredArg<String>(
        positional,
        6,
        'caption',
        'hostPublishStory',
      );
      final photo = positional.length > 7 && positional[7] is String
          ? positional[7] as String
          : null;
      return api.publishStory(
        placeName: placeName,
        address: address,
        lat: rawLat is num ? rawLat.toDouble() : 0,
        lng: rawLng is num ? rawLng.toDouble() : 0,
        caption: caption,
        photo: photo,
      );
    case 'deleteStory':
      return () async {
        await api.deleteStory(
          D4.getRequiredArg<String>(positional, 2, 'id', 'hostDeleteStory'),
        );
        return null;
      }();
    case 'friends':
      return api.friends();
    case 'addFriend':
      final peerId = D4.getRequiredArg<String>(
        positional,
        2,
        'peerId',
        'hostAddFriend',
      );
      final name = positional.length > 3 && positional[3] is String
          ? positional[3] as String
          : null;
      return api.addFriend(peerId, name: name);
    case 'myPeerId':
      return api.myPeerId;
    case 'nearbyPeers':
      return api.nearbyPeers();
    case 'friendPresence':
      return api.friendPresence();
    case 'probeFriends':
      return () async {
        await api.probeFriends();
        return null;
      }();
    case 'relayPending':
      return api.relayPending;
    case 'loadRelay':
      return () async {
        await api.loadRelay();
        return null;
      }();
    case 'removeFriend':
      return () async {
        await api.removeFriend(
          D4.getRequiredArg<String>(
            positional,
            2,
            'peerId',
            'hostRemoveFriend',
          ),
        );
        return null;
      }();
    case 'nudge':
      return api.nudge(
        D4.getRequiredArg<String>(positional, 2, 'peerId', 'hostNudge'),
      );
    case 'conversations':
      return api.conversations();
    case 'messages':
      return api.messages(
        D4.getRequiredArg<String>(positional, 2, 'peerId', 'hostMessages'),
      );
    case 'groupMessages':
      return api.groupMessages(
        D4.getRequiredArg<String>(
          positional,
          2,
          'groupId',
          'hostGroupMessages',
        ),
      );
    case 'sendMessage':
      return api.sendMessage(
        D4.getRequiredArg<String>(positional, 2, 'peerId', 'hostSendMessage'),
        D4.getRequiredArg<String>(positional, 3, 'text', 'hostSendMessage'),
      );
    case 'groups':
      return api.groups();
    case 'createGroup':
      final name = D4.getRequiredArg<String>(
        positional,
        2,
        'name',
        'hostCreateGroup',
      );
      final rawMembers = positional.length > 3 && positional[3] is List
          ? (positional[3] as List).whereType<String>().toList()
          : <String>[];
      final description = positional.length > 4 && positional[4] is String
          ? positional[4] as String
          : '';
      return api.createGroup(
        name,
        members: rawMembers,
        description: description,
      );
    case 'sendGroupMessage':
      return api.sendGroupMessage(
        D4.getRequiredArg<String>(
          positional,
          2,
          'groupId',
          'hostSendGroupMessage',
        ),
        D4.getRequiredArg<String>(
          positional,
          3,
          'text',
          'hostSendGroupMessage',
        ),
      );
    case 'leaveGroup':
      return () async {
        await api.leaveGroup(
          D4.getRequiredArg<String>(positional, 2, 'groupId', 'hostLeaveGroup'),
        );
        return null;
      }();
    case 'nearbyFriends':
      return api.nearbyFriends();
    case 'navigate':
      return api.navigate(
        D4.getRequiredArg<String>(positional, 2, 'route', 'hostNavigate'),
      );
    case 'promptText':
      return api.promptText(
        _optStringArg(positional, 2, ''),
        _optStringArg(positional, 3, ''),
        _optStringArg(positional, 4, ''),
      );
    case 'setUiMode':
      return api.setUiMode(_optStringArg(positional, 2, ''));
    case 'openChat':
      final peerId = positional.length > 2 && positional[2] is String
          ? positional[2] as String
          : '';
      final groupId = positional.length > 3 && positional[3] is String
          ? positional[3] as String
          : '';
      return api.openChat(peerId: peerId, groupId: groupId);
    case 'openStoryViewer':
      return api.openStoryViewer(
        D4.getRequiredArg<String>(
          positional,
          2,
          'groupKey',
          'hostOpenStoryViewer',
        ),
      );
    case 'openPostViewer':
      return api.openPostViewer(
        D4.getRequiredArg<String>(
          positional,
          2,
          'postId',
          'hostOpenPostViewer',
        ),
      );
    case 'locationSnapshot':
      return api.locationSnapshot();
    case 'mapView':
      return api.mapView(
        lat: (D4.getRequiredArg<Object>(
          positional,
          2,
          'lat',
          'hostMapView',
        ) as num).toDouble(),
        lng: (D4.getRequiredArg<Object>(
          positional,
          3,
          'lng',
          'hostMapView',
        ) as num).toDouble(),
        zoom: positional.length > 4 && positional[4] is num
            ? (positional[4] as num).toDouble()
            : 13.0,
        markers: _hostMarkerListArg(
          positional.length > 5 ? positional[5] : null,
        ),
        showUser: _optBoolArg(positional, 6, true),
      );
    case 'openInMaps':
      return api.openInMaps(
        lat: (D4.getRequiredArg<Object>(
          positional,
          2,
          'lat',
          'hostOpenInMaps',
        ) as num).toDouble(),
        lng: (D4.getRequiredArg<Object>(
          positional,
          3,
          'lng',
          'hostOpenInMaps',
        ) as num).toDouble(),
        label: _optStringArg(positional, 4, ''),
      );
    case 'clipboardGet':
      return api.clipboardGet();
    case 'clipboardSet':
      return () async {
        await api.clipboardSet(_optStringArg(positional, 2, ''));
        return null;
      }();
    case 'vibrate':
      return api.vibrate(_optIntArg(positional, 2, 200));
    case 'shareText':
      return () async {
        await api.shareText(
          _optStringArg(positional, 2, ''),
          subject: _optStringArg(positional, 3, ''),
        );
        return null;
      }();
    case 'batteryState':
      return api.batteryState();
    case 'connectivity':
      return api.connectivity();
    case 'appInfo':
      return api.appInfo();
    case 'openExternalUrl':
      return api.openExternalUrl(_optStringArg(positional, 2, ''));
    case 'installExtension':
      return api.installExtension(_optStringArg(positional, 2, ''));
    case 'distanceMeters':
      return api.distanceMeters(
        fromLat: (D4.getRequiredArg<Object>(
          positional,
          2,
          'fromLat',
          'hostDistanceMeters',
        ) as num).toDouble(),
        fromLng: (D4.getRequiredArg<Object>(
          positional,
          3,
          'fromLng',
          'hostDistanceMeters',
        ) as num).toDouble(),
        toLat: (D4.getRequiredArg<Object>(
          positional,
          4,
          'toLat',
          'hostDistanceMeters',
        ) as num).toDouble(),
        toLng: (D4.getRequiredArg<Object>(
          positional,
          5,
          'toLng',
          'hostDistanceMeters',
        ) as num).toDouble(),
      );
    case 'errands':
      return api.errands();
    case 'postErrand':
      final title = D4.getRequiredArg<String>(
        positional,
        2,
        'title',
        'hostPostErrand',
      );
      final place = positional.length > 3 && positional[3] is String
          ? positional[3] as String
          : '';
      final reward = positional.length > 4 && positional[4] is num
          ? (positional[4] as num).toDouble()
          : 0.0;
      final note = positional.length > 5 && positional[5] is String
          ? positional[5] as String
          : '';
      final lat = positional.length > 6 && positional[6] is num
          ? (positional[6] as num).toDouble()
          : null;
      final lng = positional.length > 7 && positional[7] is num
          ? (positional[7] as num).toDouble()
          : null;
      return api.postErrand(
        title: title,
        place: place,
        reward: reward,
        note: note,
        lat: lat,
        lng: lng,
      );
    case 'acceptErrand':
      return api.acceptErrand(
        D4.getRequiredArg<String>(positional, 2, 'id', 'hostAcceptErrand'),
      );
    case 'completeErrand':
      return api.completeErrand(
        D4.getRequiredArg<String>(positional, 2, 'id', 'hostCompleteErrand'),
      );
    case 'reopenErrand':
      return api.reopenErrand(
        D4.getRequiredArg<String>(positional, 2, 'id', 'hostReopenErrand'),
      );
    case 'removeErrand':
      return () async {
        await api.removeErrand(
          D4.getRequiredArg<String>(positional, 2, 'id', 'hostRemoveErrand'),
        );
        return null;
      }();
    case 'carpools':
      return api.carpools();
    case 'offerRide':
      final fromLabel = D4.getRequiredArg<String>(
        positional,
        2,
        'fromLabel',
        'hostOfferRide',
      );
      final toLabel = D4.getRequiredArg<String>(
        positional,
        3,
        'toLabel',
        'hostOfferRide',
      );
      final fromLat = positional.length > 4 && positional[4] is num
          ? (positional[4] as num).toDouble()
          : null;
      final fromLng = positional.length > 5 && positional[5] is num
          ? (positional[5] as num).toDouble()
          : null;
      final toLat = positional.length > 6 && positional[6] is num
          ? (positional[6] as num).toDouble()
          : null;
      final toLng = positional.length > 7 && positional[7] is num
          ? (positional[7] as num).toDouble()
          : null;
      final departAt = positional.length > 8 && positional[8] is num
          ? (positional[8] as num).toInt()
          : null;
      final seats = positional.length > 9 && positional[9] is num
          ? (positional[9] as num).toInt()
          : 3;
      final note = positional.length > 10 && positional[10] is String
          ? positional[10] as String
          : '';
      return api.offerRide(
        fromLabel: fromLabel,
        toLabel: toLabel,
        fromLat: fromLat,
        fromLng: fromLng,
        toLat: toLat,
        toLng: toLng,
        departAt: departAt,
        seats: seats,
        note: note,
      );
    case 'claimSeat':
      return api.claimSeat(
        D4.getRequiredArg<String>(positional, 2, 'id', 'hostClaimSeat'),
      );
    case 'releaseSeat':
      return api.releaseSeat(
        D4.getRequiredArg<String>(positional, 2, 'id', 'hostReleaseSeat'),
      );
    case 'removeCarpool':
      return () async {
        await api.removeCarpool(
          D4.getRequiredArg<String>(positional, 2, 'id', 'hostRemoveCarpool'),
        );
        return null;
      }();
    case 'pools':
      return api.pools();
    case 'createPool':
      final title = D4.getRequiredArg<String>(
        positional,
        2,
        'title',
        'hostCreatePool',
      );
      final unitPrice = positional.length > 3 && positional[3] is num
          ? (positional[3] as num).toDouble()
          : 0.0;
      final targetQty = positional.length > 4 && positional[4] is num
          ? (positional[4] as num).toInt()
          : 0;
      final store = positional.length > 5 && positional[5] is String
          ? positional[5] as String
          : '';
      final unit = positional.length > 6 && positional[6] is String
          ? positional[6] as String
          : 'unit';
      final soloPrice = positional.length > 7 && positional[7] is num
          ? (positional[7] as num).toDouble()
          : null;
      final deadline = positional.length > 8 && positional[8] is num
          ? (positional[8] as num).toInt()
          : null;
      final note = positional.length > 9 && positional[9] is String
          ? positional[9] as String
          : '';
      return api.createPool(
        title: title,
        unitPrice: unitPrice,
        targetQty: targetQty,
        store: store,
        unit: unit,
        soloPrice: soloPrice,
        deadline: deadline,
        note: note,
      );
    case 'joinPool':
      return api.joinPool(
        D4.getRequiredArg<String>(positional, 2, 'id', 'hostJoinPool'),
        positional.length > 3 && positional[3] is num
            ? (positional[3] as num).toInt()
            : 0,
      );
    case 'leavePool':
      return api.leavePool(
        D4.getRequiredArg<String>(positional, 2, 'id', 'hostLeavePool'),
      );
    case 'closePool':
      return api.closePool(
        D4.getRequiredArg<String>(positional, 2, 'id', 'hostClosePool'),
      );
    case 'removePool':
      return () async {
        await api.removePool(
          D4.getRequiredArg<String>(positional, 2, 'id', 'hostRemovePool'),
        );
        return null;
      }();
    case 'prices':
      return api.prices();
    case 'sharePrice':
      final item = D4.getRequiredArg<String>(
        positional,
        2,
        'item',
        'hostSharePrice',
      );
      final store = D4.getRequiredArg<String>(
        positional,
        3,
        'store',
        'hostSharePrice',
      );
      final price = positional.length > 4 && positional[4] is num
          ? (positional[4] as num).toDouble()
          : 0.0;
      final size = positional.length > 5 && positional[5] is String
          ? positional[5] as String
          : '';
      final note = positional.length > 6 && positional[6] is String
          ? positional[6] as String
          : '';
      return api.sharePrice(
        item: item,
        store: store,
        price: price,
        size: size,
        note: note,
      );
    case 'removePrice':
      return () async {
        await api.removePrice(
          D4.getRequiredArg<String>(positional, 2, 'id', 'hostRemovePrice'),
        );
        return null;
      }();
    case 'souSous':
      return api.souSous();
    case 'createSouSou':
      final name = D4.getRequiredArg<String>(
        positional,
        2,
        'name',
        'hostCreateSouSou',
      );
      final amount = positional.length > 3 && positional[3] is num
          ? (positional[3] as num).toDouble()
          : 0.0;
      final members = positional.length > 4 && positional[4] is List
          ? (positional[4] as List).whereType<String>().toList()
          : <String>[];
      final period = positional.length > 5 && positional[5] is String
          ? positional[5] as String
          : 'weekly';
      return api.createSouSou(
        name: name,
        amount: amount,
        members: members,
        period: period,
      );
    case 'setSouSouMemberPaid':
      return api.setSouSouMemberPaid(
        D4.getRequiredArg<String>(
          positional,
          2,
          'id',
          'hostSetSouSouMemberPaid',
        ),
        D4.getRequiredArg<String>(
          positional,
          3,
          'memberId',
          'hostSetSouSouMemberPaid',
        ),
        positional.length > 4 && positional[4] == true,
      );
    case 'markSouSouAllPaid':
      return api.markSouSouAllPaid(
        D4.getRequiredArg<String>(positional, 2, 'id', 'hostMarkSouSouAllPaid'),
      );
    case 'recordSouSouPayout':
      return api.recordSouSouPayout(
        D4.getRequiredArg<String>(
          positional,
          2,
          'id',
          'hostRecordSouSouPayout',
        ),
      );
    case 'setSouSouArchived':
      return api.setSouSouArchived(
        D4.getRequiredArg<String>(positional, 2, 'id', 'hostSetSouSouArchived'),
        positional.length > 3 && positional[3] == true,
      );
    case 'deleteSouSou':
      return () async {
        await api.deleteSouSou(
          D4.getRequiredArg<String>(positional, 2, 'id', 'hostDeleteSouSou'),
        );
        return null;
      }();
    case 'noSpendStats':
      return api.noSpendStats();
    case 'spendZones':
      return api.spendZones();
    case 'spendZoneAlerts':
      return api.spendZoneAlerts;
    case 'setSpendZoneAlerts':
      return () async {
        await api.setSpendZoneAlerts(
          positional.length > 2 && positional[2] == true,
        );
        return null;
      }();
    case 'addSpendZone':
      final name = D4.getRequiredArg<String>(
        positional,
        2,
        'name',
        'hostAddSpendZone',
      );
      final lat = positional.length > 3 && positional[3] is num
          ? (positional[3] as num).toDouble()
          : 0.0;
      final lng = positional.length > 4 && positional[4] is num
          ? (positional[4] as num).toDouble()
          : 0.0;
      final radius = positional.length > 5 && positional[5] is num
          ? (positional[5] as num).toDouble()
          : 200.0;
      final note = positional.length > 6 && positional[6] is String
          ? positional[6] as String
          : '';
      return api.addSpendZone(
        name: name,
        lat: lat,
        lng: lng,
        radius: radius,
        note: note,
      );
    case 'removeSpendZone':
      return () async {
        await api.removeSpendZone(
          D4.getRequiredArg<String>(positional, 2, 'id', 'hostRemoveSpendZone'),
        );
        return null;
      }();
    case 'commute':
      return api.commute();
    case 'logCommuteTrip':
      final from = D4.getRequiredArg<String>(
        positional,
        2,
        'from',
        'hostLogCommuteTrip',
      );
      final to = D4.getRequiredArg<String>(
        positional,
        3,
        'to',
        'hostLogCommuteTrip',
      );
      final minutes = positional.length > 4 && positional[4] is num
          ? (positional[4] as num).toDouble()
          : 0.0;
      final cost = positional.length > 5 && positional[5] is num
          ? (positional[5] as num).toDouble()
          : 0.0;
      return api.logCommuteTrip(
        from: from,
        to: to,
        minutes: minutes,
        cost: cost,
      );
    case 'removeCommuteTrip':
      return api.removeCommuteTrip(
        D4.getRequiredArg<String>(positional, 2, 'id', 'hostRemoveCommuteTrip'),
      );
    case 'budgets':
      return api.budgets;
    case 'setBudget':
      return () async {
        await api.setBudget(
          D4.getRequiredArg<String>(positional, 2, 'category', 'hostSetBudget'),
          positional.length > 3 && positional[3] is num
              ? (positional[3] as num).toDouble()
              : 0.0,
        );
        return null;
      }();
    case 'recurring':
      return api.recurring();
    case 'addRecurring':
      final title = D4.getRequiredArg<String>(
        positional,
        2,
        'title',
        'hostAddRecurring',
      );
      final amount = positional.length > 3 && positional[3] is num
          ? (positional[3] as num).toDouble()
          : 0.0;
      final category = positional.length > 4 && positional[4] is String
          ? positional[4] as String
          : 'bills';
      final intervalDays = positional.length > 5 && positional[5] is num
          ? (positional[5] as num).toInt()
          : 30;
      return api.addRecurring(
        title: title,
        amount: amount,
        category: category,
        intervalDays: intervalDays,
      );
    case 'payRecurring':
      return api.payRecurring(
        D4.getRequiredArg<String>(positional, 2, 'id', 'hostPayRecurring'),
      );
    case 'removeRecurring':
      return () async {
        await api.removeRecurring(
          D4.getRequiredArg<String>(positional, 2, 'id', 'hostRemoveRecurring'),
        );
        return null;
      }();
    case 'challenges':
      return api.challenges();
    case 'addChallenge':
      final title = D4.getRequiredArg<String>(
        positional,
        2,
        'title',
        'hostAddChallenge',
      );
      final target = positional.length > 3 && positional[3] is num
          ? (positional[3] as num).toDouble()
          : 0.0;
      final kind = positional.length > 4 && positional[4] is String
          ? positional[4] as String
          : 'custom';
      return api.addChallenge(title: title, target: target, kind: kind);
    case 'removeChallenge':
      return () async {
        await api.removeChallenge(
          D4.getRequiredArg<String>(positional, 2, 'id', 'hostRemoveChallenge'),
        );
        return null;
      }();
    case 'wishlist':
      return api.wishlist();
    case 'addWish':
      final title = D4.getRequiredArg<String>(
        positional,
        2,
        'title',
        'hostAddWish',
      );
      final price = positional.length > 3 && positional[3] is num
          ? (positional[3] as num).toDouble()
          : 0.0;
      final note = positional.length > 4 && positional[4] is String
          ? positional[4] as String
          : '';
      return api.addWish(title: title, price: price, note: note);
    case 'toggleWishBought':
      return api.toggleWishBought(
        D4.getRequiredArg<String>(positional, 2, 'id', 'hostToggleWishBought'),
      );
    case 'removeWish':
      return () async {
        await api.removeWish(
          D4.getRequiredArg<String>(positional, 2, 'id', 'hostRemoveWish'),
        );
        return null;
      }();
    case 'pledges':
      return api.pledges();
    case 'addPledge':
      return api.addPledge(
        name: D4.getRequiredArg<String>(positional, 2, 'name', 'hostAddPledge'),
        pledged: positional.length > 3 && positional[3] is num
            ? (positional[3] as num).toDouble()
            : 0.0,
      );
    case 'givePledge':
      return api.givePledge(
        D4.getRequiredArg<String>(positional, 2, 'id', 'hostGivePledge'),
        positional.length > 3 && positional[3] is num
            ? (positional[3] as num).toDouble()
            : 0.0,
      );
    case 'removePledge':
      return () async {
        await api.removePledge(
          D4.getRequiredArg<String>(positional, 2, 'id', 'hostRemovePledge'),
        );
        return null;
      }();
    case 'roundUp':
      return api.roundUp();
    case 'setRoundUpEnabled':
      return () async {
        await api.setRoundUpEnabled(
          positional.length > 2 && positional[2] == true,
        );
        return null;
      }();
    case 'setRoundUpStep':
      return () async {
        await api.setRoundUpStep(
          positional.length > 2 && positional[2] is num
              ? (positional[2] as num).toDouble()
              : 0.0,
        );
        return null;
      }();
    case 'sweepRoundUpPot':
      return api.sweepRoundUpPot();
    case 'savingsProgress':
      return api.savingsProgress;
    case 'setCheckingBalance':
      return () async {
        await api.setCheckingBalance(
          positional.length > 2 && positional[2] is num
              ? (positional[2] as num).toDouble()
              : 0.0,
          title: positional.length > 3 && positional[3] is String
              ? positional[3] as String
              : null,
        );
        return null;
      }();
    case 'setSavingsBalance':
      return () async {
        await api.setSavingsBalance(
          positional.length > 2 && positional[2] is num
              ? (positional[2] as num).toDouble()
              : 0.0,
          title: positional.length > 3 && positional[3] is String
              ? positional[3] as String
              : null,
        );
        return null;
      }();
    case 'setSavingsGoal':
      return () async {
        await api.setSavingsGoal(
          positional.length > 2 && positional[2] is num
              ? (positional[2] as num).toDouble()
              : 0.0,
        );
        return null;
      }();
    case 'buckYourself':
      return api.buckYourself(
        positional.length > 2 && positional[2] is num
            ? (positional[2] as num).toDouble()
            : 0.0,
      );
    case 'tips':
      return api.tips();
    case 'tipsAutoEnabled':
      return api.tipsAutoEnabled;
    case 'setTipsAuto':
      return () async {
        await api.setTipsAuto(positional.length > 2 && positional[2] == true);
        return null;
      }();
    case 'markTipRead':
      return () async {
        await api.markTipRead(
          positional.length > 2 && positional[2] is num
              ? (positional[2] as num).toInt()
              : 0,
        );
        return null;
      }();
    case 'removeTip':
      return () async {
        await api.removeTip(
          positional.length > 2 && positional[2] is num
              ? (positional[2] as num).toInt()
              : 0,
        );
        return null;
      }();
    case 'clearTips':
      return () async {
        await api.clearTips();
        return null;
      }();
    case 'generateTip':
      return api.generateTip();
    case 'tipsModelReady':
      return api.tipsModelReady;
    case 'receipts':
      return api.receipts();
    case 'receiptImage':
      return api.receiptImage(
        D4.getRequiredArg<String>(
          positional,
          2,
          'imagePath',
          'hostReceiptImage',
        ),
        width: positional.length > 3 && positional[3] is num
            ? (positional[3] as num).toDouble()
            : null,
        height: positional.length > 4 && positional[4] is num
            ? (positional[4] as num).toDouble()
            : null,
      );
    case 'removeReceipt':
      return () async {
        await api.removeReceipt(
          D4.getRequiredArg<String>(positional, 2, 'id', 'hostRemoveReceipt'),
        );
        return null;
      }();
    case 'clearReceipts':
      return () async {
        await api.clearReceipts();
        return null;
      }();
    case 'receiptSplits':
      return api.receiptSplits();
    case 'splitFriends':
      return api.splitFriends();
    case 'createReceiptSplit':
      final merchant = D4.getRequiredArg<String>(
        positional,
        2,
        'merchant',
        'hostCreateReceiptSplit',
      );
      final total = positional.length > 3 && positional[3] is num
          ? (positional[3] as num).toDouble()
          : 0.0;
      final receiptId = positional.length > 4 && positional[4] is String
          ? positional[4] as String
          : '';
      final note = positional.length > 5 && positional[5] is String
          ? positional[5] as String
          : '';
      final includeMe = positional.length > 6 && positional[6] == true;
      final friendPeerIds = positional.length > 7 && positional[7] is List
          ? [
              for (final e in positional[7] as List)
                if (e is String) e,
            ]
          : <String>[];
      return api.createReceiptSplit(
        merchant: merchant,
        total: total,
        receiptId: receiptId,
        note: note,
        includeMe: includeMe,
        friendPeerIds: friendPeerIds,
      );
    case 'markReceiptSplitPaid':
      return api.markReceiptSplitPaid(
        D4.getRequiredArg<String>(
          positional,
          2,
          'id',
          'hostMarkReceiptSplitPaid',
        ),
        D4.getRequiredArg<String>(
          positional,
          3,
          'sharePeerId',
          'hostMarkReceiptSplitPaid',
        ),
        positional.length > 4 && positional[4] == true,
      );
    case 'removeReceiptSplit':
      return api.removeReceiptSplit(
        D4.getRequiredArg<String>(
          positional,
          2,
          'id',
          'hostRemoveReceiptSplit',
        ),
      );
    case 'dismissReceiptSplit':
      return () async {
        await api.dismissReceiptSplit(
          D4.getRequiredArg<String>(
            positional,
            2,
            'id',
            'hostDismissReceiptSplit',
          ),
        );
        return null;
      }();
    case 'helpRequests':
      return api.helpRequests();
    case 'postHelpRequest':
      return api.postHelpRequest(
        title: D4.getRequiredArg<String>(
          positional,
          2,
          'title',
          'hostPostHelpRequest',
        ),
        kind: positional.length > 3 && positional[3] is String
            ? positional[3] as String
            : 'assist',
        detail: positional.length > 4 && positional[4] is String
            ? positional[4] as String
            : '',
      );
    case 'offerHelp':
      return api.offerHelp(
        D4.getRequiredArg<String>(positional, 2, 'id', 'hostOfferHelp'),
      );
    case 'completeHelp':
      return api.completeHelp(
        D4.getRequiredArg<String>(positional, 2, 'id', 'hostCompleteHelp'),
      );
    case 'reopenHelp':
      return api.reopenHelp(
        D4.getRequiredArg<String>(positional, 2, 'id', 'hostReopenHelp'),
      );
    case 'removeHelp':
      return () async {
        await api.removeHelp(
          D4.getRequiredArg<String>(positional, 2, 'id', 'hostRemoveHelp'),
        );
        return null;
      }();
    case 'safetyCheckIns':
      return api.safetyCheckIns();
    case 'armSafety':
      final minutes = positional.length > 2 && positional[2] is num
          ? (positional[2] as num).toInt()
          : 30;
      final contacts = positional.length > 3 && positional[3] is List
          ? [
              for (final e in positional[3] as List)
                if (e is String) e,
            ]
          : <String>[];
      final note = positional.length > 4 && positional[4] is String
          ? positional[4] as String
          : '';
      return api.armSafety(
        minutes: minutes,
        contactPeerIds: contacts,
        note: note,
      );
    case 'confirmSafety':
      return api.confirmSafety(
        D4.getRequiredArg<String>(positional, 2, 'id', 'hostConfirmSafety'),
      );
    case 'clearSafety':
      return () async {
        await api.clearSafety(
          D4.getRequiredArg<String>(positional, 2, 'id', 'hostClearSafety'),
        );
        return null;
      }();
    case 'busReminders':
      return api.busReminders();
    case 'cancelBusReminder':
      return () async {
        await api.cancelBusReminder(
          positional.length > 2 && positional[2] is num
              ? (positional[2] as num).toInt()
              : 0,
        );
        return null;
      }();
    case 'cancelAllBusReminders':
      return () async {
        await api.cancelAllBusReminders();
        return null;
      }();
    case 'installedVersion':
      return api.installedVersion();
    case 'latestUpdate':
      return api.latestUpdate();
    case 'downloadUpdate':
      return api.downloadUpdate();
    case 'updateDownloadState':
      return api.updateDownloadState();
    case 'canInstallUpdate':
      return api.canInstallUpdate();
    case 'openUpdateSettings':
      return () async {
        await api.openUpdateSettings();
        return null;
      }();
    case 'installUpdate':
      return () async {
        await api.installUpdate(
          D4.getRequiredArg<String>(positional, 2, 'path', 'hostInstallUpdate'),
        );
        return null;
      }();
    case 'videoCreate':
      return api.createVideo(
        D4.getRequiredArg<String>(positional, 2, 'url', 'hostVideoCreate'),
        headers: _hostMapArg(positional.length > 3 ? positional[3] : null),
      );
    case 'videoPlayer':
      return api.videoPlayer(
        D4.getRequiredArg<String>(positional, 2, 'playerId', 'hostVideoPlayer'),
        aspectRatio: positional.length > 3 && positional[3] is num
            ? (positional[3] as num).toDouble()
            : null,
      );
    case 'videoState':
      return api.videoState(
        D4.getRequiredArg<String>(positional, 2, 'playerId', 'hostVideoState'),
      );
    case 'videoPlay':
      return () async {
        await api.videoPlay(
          D4.getRequiredArg<String>(positional, 2, 'playerId', 'hostVideoPlay'),
        );
        return null;
      }();
    case 'videoPause':
      return () async {
        await api.videoPause(
          D4.getRequiredArg<String>(
            positional,
            2,
            'playerId',
            'hostVideoPause',
          ),
        );
        return null;
      }();
    case 'videoSeek':
      return () async {
        await api.videoSeek(
          D4.getRequiredArg<String>(positional, 2, 'playerId', 'hostVideoSeek'),
          positional.length > 3 && positional[3] is num
              ? (positional[3] as num).toDouble()
              : 0.0,
        );
        return null;
      }();
    case 'videoSetSpeed':
      return () async {
        await api.videoSetSpeed(
          D4.getRequiredArg<String>(
            positional,
            2,
            'playerId',
            'hostVideoSetSpeed',
          ),
          positional.length > 3 && positional[3] is num
              ? (positional[3] as num).toDouble()
              : 1.0,
        );
        return null;
      }();
    case 'videoSetVolume':
      return () async {
        await api.videoSetVolume(
          D4.getRequiredArg<String>(
            positional,
            2,
            'playerId',
            'hostVideoSetVolume',
          ),
          positional.length > 3 && positional[3] is num
              ? (positional[3] as num).toDouble()
              : 1.0,
        );
        return null;
      }();
    case 'videoSetSubtitles':
      return () async {
        await api.videoSetSubtitles(
          D4.getRequiredArg<String>(
            positional,
            2,
            'playerId',
            'hostVideoSetSubtitles',
          ),
          positional.length > 3 && positional[3] is String
              ? positional[3] as String
              : '',
        );
        return null;
      }();
    case 'videoClose':
      return () async {
        await api.videoClose(
          D4.getRequiredArg<String>(
            positional,
            2,
            'playerId',
            'hostVideoClose',
          ),
        );
        return null;
      }();
    case 'mediaPush':
      api.pushMedia(
        D4.getRequiredArg<String>(positional, 2, 'json', 'hostMediaPush'),
      );
      return null;
    case 'webCreate':
      return api.webCreate(
        D4.getRequiredArg<String>(positional, 2, 'url', 'hostWebCreate'),
        userAgent: _optStringArg(positional, 3, ''),
      );
    case 'webView':
      return api.webView(
        D4.getRequiredArg<String>(positional, 2, 'webId', 'hostWebView'),
      );
    case 'webLoad':
      return () async {
        await api.webLoad(
          D4.getRequiredArg<String>(positional, 2, 'webId', 'hostWebLoad'),
          D4.getRequiredArg<String>(positional, 3, 'url', 'hostWebLoad'),
        );
        return null;
      }();
    case 'webReload':
      return () async {
        await api.webReload(
          D4.getRequiredArg<String>(positional, 2, 'webId', 'hostWebReload'),
        );
        return null;
      }();
    case 'webBack':
      return api.webBack(
        D4.getRequiredArg<String>(positional, 2, 'webId', 'hostWebBack'),
      );
    case 'webEval':
      return () async {
        await api.webEval(
          D4.getRequiredArg<String>(positional, 2, 'webId', 'hostWebEval'),
          D4.getRequiredArg<String>(positional, 3, 'js', 'hostWebEval'),
        );
        return null;
      }();
    case 'webState':
      return api.webState(
        D4.getRequiredArg<String>(positional, 2, 'webId', 'hostWebState'),
      );
    case 'webMessages':
      return api.webMessages(
        D4.getRequiredArg<String>(positional, 2, 'webId', 'hostWebMessages'),
      );
    case 'webClose':
      api.webClose(
        D4.getRequiredArg<String>(positional, 2, 'webId', 'hostWebClose'),
      );
      return null;
    case 'serveStart':
      return api.serveStart(
        _hostStringMapArg(positional.length > 2 ? positional[2] : null),
        isolated: _optBoolArg(positional, 3, true),
      );
    case 'serveSet':
      api.serveSet(
        D4.getRequiredArg<String>(positional, 2, 'serverId', 'hostServeSet'),
        _hostStringMapArg(positional.length > 3 ? positional[3] : null),
      );
      return null;
    case 'serveStop':
      return () async {
        await api.serveStop(
          D4.getRequiredArg<String>(positional, 2, 'serverId', 'hostServeStop'),
        );
        return null;
      }();
    case 'poster':
      final url = D4.getRequiredArg<String>(positional, 2, 'url', 'hostPoster');
      final width = positional.length > 3 && positional[3] is num
          ? (positional[3] as num).toDouble()
          : null;
      final height = positional.length > 4 && positional[4] is num
          ? (positional[4] as num).toDouble()
          : null;
      final radius = positional.length > 5 && positional[5] is num
          ? (positional[5] as num).toDouble()
          : 0.0;
      return api.poster(url, width: width, height: height, radius: radius);
    case 'openUrl':
      return api.openUrl(
        D4.getRequiredArg<String>(positional, 2, 'url', 'hostOpenUrl'),
      );
    case 'listFiles':
      return () async => api.listFiles();
    case 'readFile':
      return () async => api.readFile(
        D4.getRequiredArg<String>(positional, 2, 'name', 'hostReadFile'),
      );
    case 'writeFile':
      return () async {
        await api.writeFile(
          D4.getRequiredArg<String>(positional, 2, 'name', 'hostWriteFile'),
          D4.getRequiredArg<String>(positional, 3, 'contents', 'hostWriteFile'),
        );
        return null;
      }();
    case 'deleteFile':
      return () async => api.deleteFile(
        D4.getRequiredArg<String>(positional, 2, 'name', 'hostDeleteFile'),
      );
    default:
      throw StateError('Unknown host API operation "$op"');
  }
}

// ---- isolated media calls ----
//
// The interpreter is CPU-bound and, inline, it blocks the UI isolate while a
// provider resolves dozens of sources. Media calls are therefore run in a
// background isolate with their own interpreter; the host API functions they
// call are forwarded to the main isolate (where the plugins and the
// ExtensionHostApi live) over ports.

Future<bool>? _isolateSupport;

/// Host calls that are pure Dart and synchronous: the media isolate runs them
/// itself (a proxied call would return a Future the sync wrapper cannot use).
const Set<String> _localMediaOps = <String>{
  'jsonEncode',
  'jsonDecode',
  'htmlParse',
  'htmlSelect',
  'htmlAttr',
  'htmlText',
  'htmlOwnText',
  'htmlInnerHtml',
  'htmlOuterHtml',
  'htmlTag',
  'htmlParent',
  'htmlClear',
  'formFields',
  'formQuery',
  'embeddedUrls',
  'unpackJs',
  'getPacked',
  'unpackPacker',
  'md5',
  'base64Encode',
  'base64Decode',
  'hexEncode',
  'hexDecode',
  'urlEncode',
  'urlDecode',
  'fixUrl',
  'qualityFromName',
  'qualityLabel',
  'normalizeLanguage',
  'languageName',
  'parseHls',
  'manifestLinks',
  'extractJson',
  'log',
  'distanceMeters',
};

/// Whether a headless interpreter can run in a background isolate. Probed
/// once; false keeps media calls inline (the old behaviour).
Future<bool> _supportsIsolatedMedia() {
  return _isolateSupport ??= Isolate.run(() async {
    try {
      final runner = SourceFlutterD4rt.withInterpreter(
        D4rt(reuseAcrossRuns: false),
      );
      final raw = await runner.interpreter.executeAsAsync<Object?>(
        library: 'probe.dart',
        sources: <String, String>{
          'probe.dart':
              "import 'package:flutter/material.dart';\n"
              'Future<int> probe() async => 1 + 1;',
        },
        basePath: null,
        allowFileSystemImports: false,
        name: 'probe',
        positionalArgs: const <Object?>[],
      );
      return raw == 2;
    } catch (_) {
      return false;
    }
  });
}

/// Runs the extension's media entrypoint in a background isolate and returns
/// its result string.
Future<String> _runMediaInIsolate(
  Map<String, String> prepared,
  String entrypoint,
  String requestJson,
) async {
  final hostCalls = ReceivePort();
  final results = ReceivePort();
  final done = Completer<List<Object?>>();
  hostCalls.listen((message) async {
    if (message is! List || message.length != 2) return;
    final SendPort reply = message[0] as SendPort;
    final positional = message[1];
    try {
      Object? value = ExtensionRuntime.instance._dispatchHostCall(
        positional as List,
      );
      if (value is Future) value = await value;
      reply.send(<Object?>['ok', value]);
    } catch (e) {
      reply.send(<Object?>['error', e.toString()]);
    }
  });
  results.listen((message) {
    if (done.isCompleted) return;
    if (message is List) {
      done.complete(message.cast<Object?>());
    } else if (message != null) {
      done.complete(<Object?>['error', message.toString()]);
    }
  });
  final isolate = await Isolate.spawn(_mediaIsolateEntry, <Object?>[
    hostCalls.sendPort,
    results.sendPort,
    prepared,
    entrypoint,
    requestJson,
  ], onError: results.sendPort);
  try {
    final message = await done.future.timeout(
      const Duration(minutes: 15),
      onTimeout: () => <Object?>['error', 'media call timed out'],
    );
    if (message.isNotEmpty && message[0] == 'ok') {
      final value = (message[1] ?? '').toString();
      // An empty answer is not a valid media response: let the caller fall
      // back to the inline interpreter instead of showing an empty screen.
      if (value.trim().isEmpty) throw StateError('empty media result');
      return value;
    }
    throw StateError(
      message.length > 1 ? message[1].toString() : 'media call failed',
    );
  } finally {
    isolate.kill(priority: Isolate.immediate);
    hostCalls.close();
    results.close();
  }
}

/// Forwards one host call from the media isolate to the main isolate and
/// returns its answer (the async half of `buckmeHostCall`).
Future<Object?> _proxyHostCall(
  SendPort hostCalls,
  List<Object?> positional,
) async {
  final reply = ReceivePort();
  hostCalls.send(<Object?>[reply.sendPort, positional]);
  final answer = await reply.first;
  reply.close();
  if (answer is List && answer.isNotEmpty) {
    if (answer[0] == 'error') throw StateError(answer[1].toString());
    return answer[1];
  }
  return null;
}

/// The background isolate: a headless interpreter whose `buckmeHostCall`
/// dispatcher forwards every host call to the main isolate and waits for the
/// answer.
Future<void> _mediaIsolateEntry(List<Object?> message) async {
  final SendPort hostCalls = message[0] as SendPort;
  final SendPort results = message[1] as SendPort;
  final prepared = Map<String, String>.from(message[2] as Map);
  final entrypoint = message[3] as String;
  final requestJson = message[4] as String;
  try {
    final runner = SourceFlutterD4rt.withInterpreter(
      D4rt(reuseAcrossRuns: false),
    );
    final interpreter = runner.interpreter;
    ExtensionHostApi? localApi;
    if (interpreter.providePackage(_hostDispatcherPackage) == false) {
      interpreter.registertopLevelFunction('buckmeHostCall', (
        visitor,
        positional,
        named,
        typeArgs,
      ) {
        final op = positional.length > 1 ? positional[1].toString() : '';
        // Pure helpers run right here: their results are ordinary Dart
        // values the interpreter understands, unlike a Map copied through
        // a port, and the sync-typed wrapper functions cannot await a
        // Future.
        if (_localMediaOps.contains(op)) {
          final id = positional.isNotEmpty ? positional[0].toString() : '';
          localApi ??= ExtensionHostApi(
            extensionId: id,
            grants: const ExtensionGrants(<ExtensionPermission>{}),
          );
          return _dispatchApiCall(localApi!, positional);
        }
        // Plugin-backed calls go through the main isolate.
        return _proxyHostCall(hostCalls, positional);
      }, kHostDispatcherLibrary);
    }
    final raw = await interpreter.executeAsAsync<Object?>(
      library: entrypoint,
      sources: prepared,
      basePath: null,
      allowFileSystemImports: false,
      name: 'mediaOp',
      positionalArgs: <Object?>[requestJson],
    );
    results.send(<Object?>['ok', raw is String ? raw : '${raw ?? ''}']);
  } catch (e) {
    results.send(<Object?>['error', e.toString()]);
  }
}
