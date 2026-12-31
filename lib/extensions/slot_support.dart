// Fast checks for whether an installed extension can contribute to an
// extension slot.
//
// Slot support is not declared in the manifest, so the host would otherwise
// have to spin up the interpreter for every enabled extension whenever a
// screen with a slot opens. Starting the interpreter is expensive and blocks
// the UI isolate, which froze the Bucks and Settings lists for seconds even
// when the extension had no slot entry point at all. Scanning the readable
// sources, or the decoded AST JSON, for the entry point names is enough to
// skip those extensions without ever constructing an interpreter.

import 'dart:convert';
import 'dart:io';

import 'package:buckme_savings/extensions/ast_bundle_codec.dart';

final RegExp _slotEntryPoint = RegExp(r'\b(?:buildSlot|slotData)\b');

/// True when any readable Dart source in [sources] mentions a slot entry
/// point. This is deliberately a plain text scan: a false positive only means
/// the runtime tries the extension as before.
bool sourcesDeclareSlotEntryPoint(Map<String, String> sources) {
  for (final entry in sources.entries) {
    if (!entry.key.endsWith('.dart')) continue;
    if (_slotEntryPoint.hasMatch(entry.value)) return true;
  }
  return false;
}

/// Decodes a transport-encoded AST bundle (`bundle.ast`) and checks whether
/// the module JSON contains a slot entry point. Returns true when the bundle
/// cannot be decoded, so an unusual-but-valid bundle still gets its chance
/// in the interpreter.
bool astBundleDeclaresSlotEntryPoint(String encoded) {
  if (encoded.trim().isEmpty) return false;
  try {
    final bytes = base64Decode(encoded);
    final json = utf8.decode(gzip.decode(bytes));
    return _slotEntryPoint.hasMatch(json);
  } catch (_) {
    return true;
  }
}

/// Raw slot capability for [sources]. Source bundles are cheap to scan
/// synchronously; AST bundles are decoded by the caller off the UI isolate.
bool? detectSlotEntryPointLocally(Map<String, String> sources) {
  final ast = sources[kAstBundleSourceKey];
  if (ast != null && ast.isNotEmpty) return null;
  return sourcesDeclareSlotEntryPoint(sources);
}
