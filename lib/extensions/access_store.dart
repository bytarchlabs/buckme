// Stored access codes and their current state.
//
// The code itself is kept (not just an "unlocked" flag) so the signature and
// expiry are re-checked every time the extension is opened. A subscription
// therefore ends on its own: once the expiry passes the extension locks
// again, with no background job and no server call.
//
// Codes live under `extension_access_codes` in shared_preferences, keyed by
// extension id. They survive an app update, an extension update and an
// uninstall/reinstall, so a customer does not lose a purchase by reinstalling.

import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import 'package:buckme_savings/extensions/access_code.dart';
import 'package:buckme_savings/extensions/manifest.dart';

/// The access state of one extension at a point in time.
class ExtensionAccessStatus {
  const ExtensionAccessStatus({
    this.required = false,
    this.unlocked = false,
    this.access,
    this.check,
  });

  /// The manifest declares an `access` block.
  final bool required;

  /// A stored code is valid (signature good, not expired).
  final bool unlocked;

  /// The manifest's access block, for hints and links.
  final ExtensionAccess? access;

  /// The last verification result, when a code is stored.
  final AccessCodeCheck? check;

  /// Expiry of the stored code (UTC), when there is one.
  DateTime? get expiresAt => check?.payload?.expiresAt;

  /// A user-facing reason the code did not unlock, or ''.
  String get message => check?.message ?? '';
}

/// Persists entered codes and verifies them against manifests.
class ExtensionAccessStore {
  ExtensionAccessStore._();
  static final ExtensionAccessStore instance = ExtensionAccessStore._();

  static const String storeKey = 'extension_access_codes';

  final Map<String, String> _codes = <String, String>{};
  bool _loaded = false;

  Future<void> _ensureLoaded() async {
    if (_loaded) return;
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(storeKey) ?? '';
    _codes.clear();
    if (raw.isNotEmpty) {
      try {
        final decoded = jsonDecode(raw);
        if (decoded is Map) {
          for (final entry in decoded.entries) {
            final code = normalizeAccessCode(entry.value.toString());
            if (code != null) _codes[entry.key.toString()] = code;
          }
        }
      } catch (_) {
        // A corrupt store just means every extension is locked again.
      }
    }
    _loaded = true;
  }

  /// The stored code for [extensionId], or null.
  Future<String?> codeFor(String extensionId) async {
    await _ensureLoaded();
    return _codes[extensionId];
  }

  /// The stored code without hitting the disk, for UI that already loaded.
  String? codeForSync(String extensionId) => _codes[extensionId];

  /// Stores a code for [extensionId]. The code is not validated here; the
  /// caller verifies it first (or [statusFor] does on the next open).
  Future<void> saveCode(String extensionId, String code) async {
    final normalized = normalizeAccessCode(code);
    if (normalized == null) return;
    await _ensureLoaded();
    _codes[extensionId] = normalized;
    await _save();
  }

  /// Forgets the code for [extensionId].
  Future<void> clearCode(String extensionId) async {
    await _ensureLoaded();
    if (_codes.remove(extensionId) == null) return;
    await _save();
  }

  Future<void> _save() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(storeKey, jsonEncode(_codes));
  }

  /// Re-verifies the stored code for [manifest]'s extension.
  Future<ExtensionAccessStatus> statusFor(ExtensionManifest manifest) async {
    final access = manifest.access;
    if (access == null) return const ExtensionAccessStatus();
    final code = await codeFor(manifest.id);
    if (code == null) {
      return ExtensionAccessStatus(required: true, access: access);
    }
    final check = await verifyAccessCode(
      code: code,
      extensionId: manifest.id,
      publicKey: access.publicKey,
    );
    return ExtensionAccessStatus(
      required: true,
      unlocked: check.isValid,
      access: access,
      check: check,
    );
  }

  /// Drops cached state so the next call re-reads shared_preferences. Tests
  /// use this between cases.
  Future<void> reset() async {
    _codes.clear();
    _loaded = false;
    await _ensureLoaded();
  }
}
