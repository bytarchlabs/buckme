// Installed extension records and the manager.
//
// The manager owns the lifecycle: install (validate the manifest and the
// entrypoint, store), enable/disable (the UI simply stops rendering a
// disabled extension), uninstall (drop the record), and revoking permissions
// (dropping grants the extension no longer has).

import 'dart:convert';
import 'dart:io';

import 'package:shared_preferences/shared_preferences.dart';
import 'package:flutter/foundation.dart';
import 'package:buckme_savings/extensions/ast_bundle_codec.dart'
    show kAstBundleSourceKey;
import 'package:buckme_savings/extensions/host_api.dart';
import 'package:buckme_savings/extensions/manifest.dart';
import 'package:buckme_savings/extensions/permissions.dart';

/// One installed extension: its manifest, its files and its grants.
class InstalledExtension {
  const InstalledExtension({
    required this.manifest,
    required this.sources,
    required this.enabled,
    required this.installedAt,
  });

  final ExtensionManifest manifest;

  /// Path -> source, exactly as installed. Loaded into the runtime when the
  /// extension's screen opens.
  final Map<String, String> sources;

  final bool enabled;

  /// When the extension was installed (ms since epoch).
  final int installedAt;

  InstalledExtension copyWith({bool? enabled}) => InstalledExtension(
    manifest: manifest,
    sources: sources,
    enabled: enabled ?? this.enabled,
    installedAt: installedAt,
  );

  Map<String, dynamic> toJson() => {
    'manifest': manifest.toJson(),
    'sources': sources,
    'enabled': enabled,
    'installedAt': installedAt,
  };

  static InstalledExtension? fromJson(Map<String, dynamic> json) {
    final manifestJson = json['manifest'];
    if (manifestJson is! Map<String, dynamic>) return null;
    final (manifest, error) = ExtensionManifest.parse(jsonEncode(manifestJson));
    if (manifest == null || error != null) return null;
    final sourcesJson = json['sources'];
    if (sourcesJson is! Map<String, dynamic>) return null;
    return InstalledExtension(
      manifest: manifest,
      sources: sourcesJson.map((k, v) => MapEntry(k, v.toString())),
      enabled: json['enabled'] as bool? ?? true,
      installedAt: json['installedAt'] is num
          ? (json['installedAt'] as num).toInt()
          : 0,
    );
  }
}

/// Installs, lists and manages extensions. Records live in
/// shared_preferences under `extensions_installed`; the sources travel with
/// the record, so a disabled extension costs nothing but a JSON blob.
class ExtensionManager {
  ExtensionManager._();
  static final ExtensionManager instance = ExtensionManager._();

  static const _storeKey = 'extensions_installed';

  List<InstalledExtension> _installed = [];
  bool _loaded = false;

  /// The raw store contents [_installed] was built from. [reload] compares
  /// against it so a no-op reload (the settings screen calls one on every
  /// open, as does the periodic update check) does not bump [revision] and
  /// make every mounted extension slot run its interpreter again.
  String _loadedStore = '';

  /// Permissions the user has explicitly revoked, as
  /// `<extensionId>:<permissionName>` keys.
  Set<String> _revokedKeys = {};

  List<InstalledExtension> get installed => List.unmodifiable(_installed);

  /// Bumps whenever the installed set changes (install, enable/disable,
  /// uninstall, reload), so shell UI that mirrors extensions (the nav bar,
  /// the Bucks hub cards) can rebuild without polling.
  final ValueNotifier<int> revision = ValueNotifier<int>(0);

  /// Re-reads the store (called by the manager screen on return).
  Future<void> reload() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_storeKey) ?? '';
    if (_loaded && raw == _loadedStore) return;
    _loaded = false;
    await _ensureLoaded();
    revision.value++;
  }

  InstalledExtension? byId(String id) {
    for (final e in _installed) {
      if (e.manifest.id == id) return e;
    }
    return null;
  }

  /// True when [id] is installed and enabled.
  bool hasEnabled(String id) {
    final ext = byId(id);
    return ext != null && ext.enabled;
  }

  /// Enabled extensions contributing to [slot], in install order.
  List<InstalledExtension> contributorsTo(String slot) => [
    for (final e in _installed)
      if (e.enabled && e.manifest.contributions.firstInSlot(slot) != null) e,
  ];

  /// Enabled extensions contributing a nav-bar item, in install order.
  /// Capped so a user who installs many cannot crowd out the app's own tabs.
  static const int maxNavContributions = 3;

  List<InstalledExtension> get navContributors {
    final out = <InstalledExtension>[];
    for (final e in contributorsTo('nav.item')) {
      out.add(e);
      if (out.length >= maxNavContributions) break;
    }
    return out;
  }

  /// Enabled extensions contributing a card to the Bucks hub.
  List<InstalledExtension> get homeCardContributors =>
      contributorsTo('bucks.card');

  Future<void> _ensureLoaded() async {
    if (_loaded) return;
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_storeKey) ?? '';
    final list = <InstalledExtension>[];
    if (raw.isNotEmpty) {
      try {
        final decoded = jsonDecode(raw);
        if (decoded is List) {
          for (final item in decoded) {
            if (item is! Map<String, dynamic>) continue;
            final ext = InstalledExtension.fromJson(item);
            if (ext != null) list.add(ext);
          }
        }
      } catch (_) {
        // A corrupt store drops the records rather than crashing the app;
        // the user reinstalls extensions.
      }
    }
    _installed = list;
    _loadedStore = raw;
    _revokedKeys =
        (prefs.getStringList('extension_revoked_permissions') ?? const [])
            .toSet();
    _loaded = true;
  }

  Future<void> _save() async {
    final prefs = await SharedPreferences.getInstance();
    final encoded = jsonEncode([for (final e in _installed) e.toJson()]);
    await prefs.setString(_storeKey, encoded);
    _loadedStore = encoded;
    revision.value++;
  }

  /// Validates and installs a bundle. A bundle whose manifest is invalid or
  /// whose entrypoint is missing is rejected. Returns an error string on
  /// rejection.
  Future<String?> install({required Map<String, String> sources}) async {
    await _ensureLoaded();
    final manifestRaw = sources['manifest.json'];
    if (manifestRaw == null) return 'The bundle has no manifest.json';
    final (manifest, error) = ExtensionManifest.parse(manifestRaw);
    if (manifest == null) return error;
    final hasAst = (sources[kAstBundleSourceKey] ?? '').isNotEmpty;
    if (!hasAst && sources[manifest.entrypoint] == null) {
      return 'The entrypoint ${manifest.entrypoint} is missing';
    }
    // Replace an existing install (an update), else add. An update keeps the
    // user's enabled/disabled choice.
    final previous = [
      for (final e in _installed)
        if (e.manifest.id == manifest.id) e,
    ];
    final wasEnabled = previous.isEmpty ? true : previous.first.enabled;
    _installed.removeWhere((e) => e.manifest.id == manifest.id);
    _installed.add(
      InstalledExtension(
        manifest: manifest,
        sources: sources,
        enabled: wasEnabled,
        installedAt: DateTime.now().millisecondsSinceEpoch,
      ),
    );
    await _save();
    return null;
  }

  Future<void> setEnabled(String id, bool enabled) async {
    await _ensureLoaded();
    _installed = _installed.map((e) {
      if (e.manifest.id != id) return e;
      return e.copyWith(enabled: enabled);
    }).toList();
    await _save();
  }

  Future<void> uninstall(String id) async {
    await _ensureLoaded();
    _installed.removeWhere((e) => e.manifest.id == id);
    _revokedKeys.removeWhere((key) => key.startsWith('$id:'));
    ExtensionApiRegistry.instance.forget(id);
    await _saveRevoked();
    await _save();
  }

  /// Permissions the user has explicitly revoked, per extension id. A
  /// revoked permission is removed from the effective grants even though
  /// the manifest still declares it; restoring it gives it back.

  /// Revokes one permission for [id]. Returns false when the extension
  /// never had it.
  Future<bool> revokePermission(
    String id,
    ExtensionPermission permission,
  ) async {
    await _ensureLoaded();
    final ext = byId(id);
    if (ext == null) return false;
    if (!ext.manifest.permissions.contains(permission)) return false;
    _revokedKeys.add('$id:${permission.wireName}');
    await _saveRevoked();
    return true;
  }

  /// Restores a revoked permission.
  Future<void> restorePermission(
    String id,
    ExtensionPermission permission,
  ) async {
    await _ensureLoaded();
    _revokedKeys.remove('$id:${permission.wireName}');
    await _saveRevoked();
  }

  Future<void> _saveRevoked() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setStringList(
      'extension_revoked_permissions',
      _revokedKeys.toList(),
    );
  }

  /// Grants for an extension: its manifest permissions minus the ones the
  /// user revoked. Safe to call before an explicit load (the runtime calls
  /// it when rendering).
  Future<ExtensionGrants> grantsFor(String id) async {
    await _ensureLoaded();
    return grantsForSync(id);
  }

  /// Synchronous grants, for UI that has already loaded the manager.
  ExtensionGrants grantsForSync(String id) {
    final ext = byId(id);
    if (ext == null) return const ExtensionGrants({});
    final effective = ext.manifest.permissions
        .where((p) => !_revokedKeys.contains('$id:${p.wireName}'))
        .toSet();
    return ExtensionGrants(effective);
  }

  /// A standalone installer for testing: writes a bundle to disk and reads
  /// it back through [install] (the path a file-picker install uses).
  Future<String?> installFromFiles(List<File> files) async {
    final sources = <String, String>{};
    for (final f in files) {
      sources[f.path.split(Platform.pathSeparator).last] = await f
          .readAsString();
    }
    return install(sources: sources);
  }
}
