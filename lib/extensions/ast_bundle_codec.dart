// Encoding and decoding of precompiled AST extension bundles.
//
// A compiled extension release carries `bundle.ast`, the gzip-compressed
// serialized AST bundle produced by `tom_ast_generator`. The registry
// download stores those bytes base64-encoded in the installed sources map
// under [kAstBundleSourceKey]; the runtime decodes them and hands the
// decoded bundle to the analyzer-free interpreter.
//
// The actual AST decoding lives in the tom_d4rt_ast package (it needs the
// interpreter's node model); this file only handles the transport encoding
// so tests and the CLI can share it without importing Flutter.

import 'dart:convert';
import 'dart:io';

/// The sources-map key that carries the base64 gzip AST bundle.
const String astBundleSourceKey = 'bundle.ast';

/// The same key as [astBundleSourceKey]; the runtime and manager use this
/// shorter name while the codec exposes the canonical wire name.
const String kAstBundleSourceKey = astBundleSourceKey;

/// Wraps [modules] in the transport encoding (gzip + base64 of a JSON map).
/// Used by tests and the packaging CLI; the real compiler embeds the same
/// map inside the tom_d4rt AstBundle container.
String encodeAstBundleForTest(Map<String, String> modules) {
  final json = jsonEncode(modules);
  return base64Encode(gzip.encode(utf8.encode(json)));
}

/// Decodes a transport-encoded bundle, or null when [encoded] is not one.
Map<String, String>? decodeAstBundleForTest(String encoded) {
  if (encoded.trim().isEmpty) return null;
  try {
    final bytes = base64Decode(encoded);
    final json = utf8.decode(gzip.decode(bytes));
    final decoded = jsonDecode(json);
    if (decoded is! Map) return null;
    return {
      for (final e in decoded.entries)
        if (e.value is String) e.key.toString(): e.value as String,
    };
  } catch (_) {
    return null;
  }
}

/// A stable fingerprint of the bundle's Dart text. A precompiled AST bundle
/// records the fingerprint of the sources it was built from, so the host can
/// refuse a compiled artifact that does not match the installed bundle.
String bundleSourceFingerprint(Map<String, String> sources) {
  final paths = sources.keys.where((p) => p.endsWith('.dart')).toList()..sort();
  final out = StringBuffer();
  for (final path in paths) {
    final text = sources[path] ?? '';
    // FNV-1a 64-bit over path + length + text.
    var hash = 0xcbf29ce484222325;
    void feed(int byte) {
      hash ^= byte & 0xff;
      hash = (hash * 0x100000001b3) & 0xffffffffffffffff;
    }

    for (final unit in path.codeUnits) {
      feed(unit >> 8);
      feed(unit);
    }
    feed(text.length >> 24);
    feed(text.length >> 16);
    feed(text.length >> 8);
    feed(text.length);
    for (final unit in text.codeUnits) {
      feed(unit >> 8);
      feed(unit);
    }
    out.write('$path:${hash.toRadixString(16)};');
  }
  return out.toString();
}
