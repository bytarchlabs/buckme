// Default extensions: the ones the catalog installs automatically.
//
// index.json entries carrying `"installByDefault": true` are installed
// before the user ever opens the marketplace, so the core tools (community
// board, messages, errands...) are there out of the box. The check runs on
// every start rather than once per phone, so defaults added to the catalog
// later (like the Software updates screen) reach existing installs too. The
// download is the same bundle a marketplace install uses: manifest.json plus
// the sources under their encoded asset names, validated by the manager.
//
// The user stays in control: anything they uninstall is remembered in an
// opt-out list and never installed again automatically, and a cleared
// opt-out list (a fresh install) starts over.

import 'package:shared_preferences/shared_preferences.dart';

import 'package:buckme_savings/extensions/manager.dart';
import 'package:buckme_savings/extensions/registry.dart';

class ExtensionDefaultsService {
  ExtensionDefaultsService._();
  static final ExtensionDefaultsService instance =
      ExtensionDefaultsService._();

  static const _optOutKey = 'extension_defaults_opt_out';

  /// Ids the user uninstalled on purpose; never auto-installed again.
  Future<Set<String>> optOuts() async {
    final prefs = await SharedPreferences.getInstance();
    return (prefs.getStringList(_optOutKey) ?? const []).toSet();
  }

  /// Records that [extensionId] must not be auto-installed any more.
  Future<void> optOut(String extensionId) async {
    final prefs = await SharedPreferences.getInstance();
    final current = (prefs.getStringList(_optOutKey) ?? const []).toSet()
      ..add(extensionId);
    await prefs.setStringList(_optOutKey, current.toList());
  }

  /// Installs every catalog extension marked `installByDefault` that is not
  /// installed and not opted out. Runs on each start, so newly added catalog
  /// defaults reach existing phones as well. Silently ignores failures so a
  /// flaky network never disturbs startup. Returns how many were installed.
  Future<int> installDefaultsIfNeeded() async {
    var installed = 0;
    try {
      final (entries, _) =
          await ExtensionRegistry.instance.fetchCatalog();
      final wanted = entries.where((e) => e.installByDefault).toList();
      // An empty catalog means the fetch failed (fetchCatalog returns empty
      // on error); the next start retries.
      if (wanted.isEmpty) return 0;

      final manager = ExtensionManager.instance;
      await manager.reload();
      final optedOut = await optOuts();
      final (listings, _) = await ExtensionRegistry.instance.fetchListings();
      for (final entry in wanted) {
        if (optedOut.contains(entry.id)) continue;
        if (manager.byId(entry.id) != null) continue;
        final candidates =
            listings.where((l) => l.manifest.id == entry.id).toList()
              ..sort((a, b) => ExtensionRegistry.compareVersions(
                  b.manifest.version, a.manifest.version));
        if (candidates.isEmpty) continue;
        try {
          final sources = await ExtensionRegistry.instance
              .downloadBundle(candidates.first);
          final error = await manager.install(sources: sources);
          if (error == null) installed++;
        } catch (_) {
          // One failed default must not block the others.
        }
      }
    } catch (_) {
      // Offline or a bad catalog: try again next start.
    }
    return installed;
  }
}
