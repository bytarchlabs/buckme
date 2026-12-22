// Extension manifests.
//
// An extension is a Dart source bundle plus a manifest describing what it
// is, which API version it targets and which host permissions it wants.
// The manifest is JSON (machine-validated, no YAML parser dependency) and
// every field the host acts on is validated here, not trusted.

import 'dart:convert';

import 'package:buckme_savings/extensions/permissions.dart';

/// The host API version this build of BuckMe implements. Extensions
/// declaring a higher version are rejected: they may rely on APIs that
/// do not exist here.
const int kExtensionApiVersion = 1;

class ExtensionManifest {
  const ExtensionManifest({
    required this.id,
    required this.name,
    required this.version,
    required this.description,
    required this.publisher,
    required this.entrypoint,
    required this.permissions,
    required this.apiVersion,
    this.minAppVersion = '',
  });

  /// Reverse-domain id, e.g. `com.example.weather`. Unique per install.
  final String id;

  final String name;

  /// Semver-ish string, compared for updates.
  final String version;

  final String description;

  final String publisher;

  /// File inside the bundle whose top-level `build(BuildContext)` the host
  /// calls, e.g. `lib/main.dart`.
  final String entrypoint;

  final List<ExtensionPermission> permissions;

  /// The extension API version the manifest was written against.
  final int apiVersion;

  /// Oldest host app version this extension supports (informational).
  final String minAppVersion;

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'version': version,
        'description': description,
        'publisher': publisher,
        'entrypoint': entrypoint,
        'permissions': [for (final p in permissions) p.wireName],
        'extensionApiVersion': apiVersion,
        if (minAppVersion.isNotEmpty) 'minimumAppVersion': minAppVersion,
      };

  /// Parses and validates. Returns the first problem found, or null when
  /// the manifest is acceptable.
  static (ExtensionManifest?, String?) parse(String raw) {
    dynamic decoded;
    try {
      decoded = jsonDecode(raw);
    } catch (_) {
      return (null, 'Manifest is not valid JSON');
    }
    if (decoded is! Map<String, dynamic>) {
      return (null, 'Manifest must be a JSON object');
    }
    String field(String key) => (decoded[key] ?? '').toString().trim();

    final id = field('id');
    if (id.isEmpty) return (null, 'id is required');
    if (!RegExp(r'^[a-z][a-z0-9_]*(\.[a-z][a-z0-9_]*)+$').hasMatch(id)) {
      return (null,
          'id must be reverse-domain like com.example.weather (got "$id")');
    }
    if (id.length > 120) return (null, 'id is too long');

    final name = field('name');
    if (name.isEmpty) return (null, 'name is required');
    if (name.length > 60) return (null, 'name is too long');

    final version = field('version');
    if (version.isEmpty) return (null, 'version is required');
    if (!RegExp(r'^\d+\.\d+\.\d+$').hasMatch(version)) {
      return (null, 'version must be semver like 1.0.0 (got "$version")');
    }

    final description = field('description');
    if (description.length > 300) {
      return (null, 'description is too long (max 300)');
    }

    final publisher = field('publisher');
    if (publisher.isEmpty) return (null, 'publisher is required');
    if (publisher.length > 80) return (null, 'publisher is too long');

    final entrypoint = field('entrypoint');
    if (entrypoint.isEmpty) return (null, 'entrypoint is required');
    if (!RegExp(r'^[\w./-]+$').hasMatch(entrypoint) ||
        entrypoint.contains('..') ||
        entrypoint.startsWith('/')) {
      return (null,
          'entrypoint must be a relative path like lib/main.dart');
    }

    final apiVersion = decoded['extensionApiVersion'];
    final api = apiVersion is num ? apiVersion.toInt() : -1;
    if (api != kExtensionApiVersion) {
      return (null,
          'extensionApiVersion $api is not supported (host implements $kExtensionApiVersion)');
    }

    final permissions = <ExtensionPermission>[];
    final rawPerms = decoded['permissions'];
    if (rawPerms is List) {
      for (final raw in rawPerms) {
        final p = extensionPermissionFromName(raw.toString());
        if (p == null) {
          return (null, 'unknown permission "${raw.toString()}"');
        }
        if (!permissions.contains(p)) permissions.add(p);
      }
    }

    return (
      ExtensionManifest(
        id: id,
        name: name,
        version: version,
        description: description,
        publisher: publisher,
        entrypoint: entrypoint,
        permissions: permissions,
        apiVersion: api,
        minAppVersion: field('minimumAppVersion'),
      ),
      null,
    );
  }
}
