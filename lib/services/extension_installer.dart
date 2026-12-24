// Installs one catalog extension by id: resolves its newest release in the
// configured repos, downloads the bundle and installs it. Used by the
// onboarding step and by anything else that offers extensions outside the
// marketplace screen.

import 'package:buckme_savings/extensions/manager.dart';
import 'package:buckme_savings/extensions/registry.dart';

class ExtensionInstaller {
  ExtensionInstaller._();
  static final ExtensionInstaller instance = ExtensionInstaller._();

  /// Installs [extensionId] from the catalog. Returns null on success, or a
  /// short error to show the user.
  Future<String?> installFromCatalog(String extensionId) async {
    final manager = ExtensionManager.instance;
    await manager.reload();
    if (manager.byId(extensionId) != null) return null;
    final (listings, _) = await ExtensionRegistry.instance.fetchListings();
    final candidates =
        listings.where((l) => l.manifest.id == extensionId).toList()
          ..sort((a, b) => ExtensionRegistry.compareVersions(
              b.manifest.version, a.manifest.version));
    if (candidates.isEmpty) {
      return 'Not available right now';
    }
    try {
      final sources =
          await ExtensionRegistry.instance.downloadBundle(candidates.first);
      return await manager.install(sources: sources);
    } catch (_) {
      return 'Could not download it';
    }
  }
}
