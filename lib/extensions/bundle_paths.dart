// Bundle path helpers shared by the extension runtime and the packaging CLI.
//
// Extensions are a map of bundle path -> Dart source. Relative imports are
// resolved against the importing file's directory, matching how the
// interpreter resolves import URIs; anything that escapes the bundle is
// rejected before the interpreter ever sees it.

/// Matches `import '...'` / `import "..."` directives in Dart source.
final RegExp extensionImportPattern = RegExp(r'''import\s+['"]([^'"]+)['"]''');

/// Thrown when an import is malformed or points outside the bundle.
class BundleImportException implements Exception {
  const BundleImportException(this.message);

  final String message;

  @override
  String toString() => message;
}

/// Resolves [raw], an import written inside the bundle file [importer], to
/// its bundle-relative path.
///
/// Returns `null` for `dart:` and `package:` imports, which the interpreter
/// resolves through the host bridge layer. Throws [BundleImportException]
/// for absolute paths, parent paths (`..`), backslash paths and any other
/// URI scheme: a bundle can only import its own files.
String? resolveBundleImport(String importer, String raw) {
  if (raw.startsWith('dart:') || raw.startsWith('package:')) return null;
  if (raw.isEmpty) {
    throw const BundleImportException('Empty imports are not allowed');
  }
  if (raw.startsWith('/')) {
    throw const BundleImportException('Absolute imports are not allowed');
  }
  if (raw.contains('\\')) {
    throw const BundleImportException('Backslash imports are not allowed');
  }
  final pathOnly = raw.split('?').first.split('#').first;
  if (pathOnly.split('/').contains('..')) {
    throw const BundleImportException('Parent-path imports are not allowed');
  }
  final Uri uri;
  try {
    uri = Uri.parse(importer).resolve(raw);
  } on FormatException {
    throw BundleImportException('Import "$raw" is not a valid path');
  }
  if (uri.hasScheme) {
    throw BundleImportException(
      'Import "$raw" is not part of the extension bundle',
    );
  }
  final resolved = uri.toString();
  if (resolved.isEmpty ||
      resolved.startsWith('/') ||
      resolved.split('/').contains('..')) {
    throw BundleImportException(
      'Import "$raw" is outside the extension bundle',
    );
  }
  return resolved;
}

/// Walks the import graph from [entrypoint] and returns every reachable file
/// (bundle path -> source). Throws [BundleImportException] when the
/// entrypoint or a transitively imported file is missing, or when an import
/// escapes the bundle.
Map<String, String> resolveBundleSources(
  String entrypoint,
  Map<String, String> sources,
) {
  final resolved = <String, String>{};
  final pending = <String>[entrypoint];
  while (pending.isNotEmpty) {
    final path = pending.removeLast();
    if (resolved.containsKey(path)) continue;
    final source = sources[path];
    if (source == null) {
      throw BundleImportException(
        'Import "$path" is not part of the extension bundle',
      );
    }
    resolved[path] = source;
    for (final match in extensionImportPattern.allMatches(source)) {
      final raw = match.group(1) ?? '';
      final target = resolveBundleImport(path, raw);
      if (target != null) pending.add(target);
    }
  }
  return resolved;
}
