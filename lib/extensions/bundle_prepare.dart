// Bundle preparation: resolves the import graph and installs the generated
// host API wrapper. Pure Dart (no Flutter imports) so the packaging CLI
// compiles extensions with the exact same substitution the runtime uses.

import 'package:buckme_savings/extensions/bundle_paths.dart';
import 'package:buckme_savings/extensions/host_api_wrapper.dart';

/// Resolves the bundle's import graph and installs the generated host API
/// wrapper for [extensionId]: the documented `package:ext_api/ext_api.dart`
/// library is always present, and any bundled host API stub (a source
/// carrying [kHostApiStubMarker]) is replaced with the same wrapper. Relative
/// imports resolve against the importing file's directory (`lib/main.dart` +
/// `ext_api.dart` -> `lib/ext_api.dart`); imports outside the bundle are
/// rejected.
Map<String, String> prepareExtensionSources({
  required String extensionId,
  required String entrypoint,
  required Map<String, String> sources,
}) {
  final resolved = resolveBundleSources(entrypoint, sources);
  // Extensions must never import the raw dispatcher library: calling it with
  // another extension's id would impersonate that extension. The generated
  // wrapper is the only code allowed to reference it, and it does not
  // re-export the dispatcher.
  for (final source in resolved.values) {
    for (final match in extensionImportPattern.allMatches(source)) {
      final raw = match.group(1) ?? '';
      if (raw == 'package:buckme_host' ||
          raw.startsWith('package:buckme_host/')) {
        throw const BundleImportException(
          'Importing the host dispatcher is not allowed',
        );
      }
    }
  }
  final wrapper = buildHostApiWrapper(extensionId);
  final prepared = <String, String>{};
  for (final entry in resolved.entries) {
    prepared[entry.key] = entry.value.contains(kHostApiStubMarker)
        ? wrapper
        : entry.value;
  }
  prepared[kHostApiLibrary] = wrapper;
  return prepared;
}
