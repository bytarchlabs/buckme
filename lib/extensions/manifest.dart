// Extension manifests.
//
// An extension is a Dart source bundle plus a manifest describing what it
// is, which API version it targets and which host permissions it wants.
// The manifest is JSON (machine-validated, no YAML parser dependency) and
// every field the host acts on is validated here, not trusted.

import 'dart:convert';

import 'package:buckme_savings/extensions/icon_names_data.dart'
    show isBridgedIconName;
import 'package:buckme_savings/extensions/permissions.dart';

/// The host API version this build of BuckMe implements. Extensions
/// declaring a higher version are rejected: they may rely on APIs that
/// do not exist here.
const int kExtensionApiVersion = 1;

/// Where an extension may appear outside its own screen.
///
/// A contribution is one entry in a named slot the host renders. The slot
/// name is the contract: `nav.item` (a home bottom-nav icon), `bucks.card`
/// (a card in the Bucks hub), `feed.appBarAction` (an action button in the
/// Feed app bar) and `profile.action` (an action in the profile screen).
/// Unknown slots are a manifest error, never silently dropped, and an
/// extension without contributions behaves exactly as before.
class ExtensionContributions {
  const ExtensionContributions([this.items = const []]);

  final List<ExtensionContribution> items;

  bool get isEmpty => items.isEmpty;

  /// The items in one slot, in manifest order.
  List<ExtensionContribution> inSlot(String slot) => [
    for (final c in items)
      if (c.slot == slot) c,
  ];

  /// The first item in [slot], or null.
  ExtensionContribution? firstInSlot(String slot) {
    for (final c in items) {
      if (c.slot == slot) return c;
    }
    return null;
  }

  Map<String, dynamic> toJson() => {
    'items': [for (final c in items) c.toJson()],
  };
}

/// Every slot an extension can contribute to, with what it renders.
const Map<String, String> kContributionSlots = {
  'nav.item': 'An icon in the home bottom navigation bar',
  'bucks.card': 'A card in the Bucks money hub',
  'feed.appBarAction': 'An action button in the Feed app bar',
  'profile.action': 'An action in the profile screen',
  'native.media': 'Provider data for the native media center',
};

/// One named-slot contribution. Fields are optional per slot and validated
/// where the slot uses them.
class ExtensionContribution {
  const ExtensionContribution({
    required this.slot,
    this.label = '',
    this.title = '',
    this.subtitle = '',
    this.iconName = '',
    this.colorHex = '',
  });

  final String slot;

  /// Short name for inline slots (nav item tooltip, action tooltip).
  final String label;

  /// Card heading (card-style slots).
  final String title;

  /// Card body (card-style slots).
  final String subtitle;

  /// A bridged icon name (see icon_names.dart).
  final String iconName;

  /// `#RRGGBB`, or empty for the app's default accent.
  final String colorHex;

  Map<String, dynamic> toJson() => {
    'slot': slot,
    if (label.isNotEmpty) 'label': label,
    if (title.isNotEmpty) 'title': title,
    if (subtitle.isNotEmpty) 'subtitle': subtitle,
    if (iconName.isNotEmpty) 'icon': iconName,
    if (colorHex.isNotEmpty) 'color': colorHex,
  };
}

/// Subscription gate declared by a manifest.
///
/// When an extension has this block it stays locked until the user enters a
/// code signed by the publisher's private key (see `access_code.dart`). The
/// app verifies the signature and expiry offline with [publicKey]; no server
/// is involved and codes stop working when they expire.
class ExtensionAccess {
  const ExtensionAccess({
    required this.publicKey,
    this.hint = '',
    this.url = '',
  });

  /// Base64url Ed25519 public key (32 bytes). The private seed stays with
  /// the publisher and is used to issue codes.
  final String publicKey;

  /// One short line shown on the lock screen, e.g. where to buy a code.
  final String hint;

  /// Optional page the user can open to get a code (http/https).
  final String url;

  Map<String, dynamic> toJson() => <String, dynamic>{
    'publicKey': publicKey,
    if (hint.isNotEmpty) 'hint': hint,
    if (url.isNotEmpty) 'url': url,
  };
}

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
    this.contributions = const ExtensionContributions(),
    this.access,
    this.runtime = 'source',
    this.bundleUrl = '',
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

  /// Slots this extension adds itself to outside its own screen (nav bar,
  /// Bucks hub card). Empty by default.
  final ExtensionContributions contributions;

  /// Subscription gate, or null for a free extension.
  final ExtensionAccess? access;

  /// `source` (the default: Dart sources run by the analyzer interpreter) or
  /// `ast` (a precompiled, source-less bundle run by the analyzer-free
  /// runtime; the release carries `bundle.ast` instead of Dart files).
  final String runtime;

  /// Where the AST bundle lives when the extension is hosted outside GitHub
  /// Releases. Either a relative path resolved against the manifest's URL
  /// (e.g. `bundle.ast` or `files/bundle.ast`) or an absolute https URL.
  /// Empty means the bundle sits next to the manifest as `bundle.ast`.
  final String bundleUrl;

  bool get isAst => runtime == 'ast';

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
    if (!contributions.isEmpty) 'contributes': contributions.toJson(),
    if (access != null) 'access': access!.toJson(),
    if (runtime != 'source') 'runtime': runtime,
    if (bundleUrl.isNotEmpty) 'bundleUrl': bundleUrl,
  };

  /// Parses and validates. Returns the first problem found, or null when
  /// the manifest is acceptable.
  static (ExtensionManifest?, String?) parse(String raw) {
    dynamic decoded;
    try {
      decoded = jsonDecode(raw.startsWith('\uFEFF') ? raw.substring(1) : raw);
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
      return (
        null,
        'id must be reverse-domain like com.example.weather (got "$id")',
      );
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
      return (null, 'entrypoint must be a relative path like lib/main.dart');
    }

    final apiVersion = decoded['extensionApiVersion'];
    final api = apiVersion is num ? apiVersion.toInt() : -1;
    if (api != kExtensionApiVersion) {
      return (
        null,
        'extensionApiVersion $api is not supported (host implements $kExtensionApiVersion)',
      );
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

    final (contributions, contributionError) = _parseContributions(
      decoded['contributes'],
    );
    if (contributionError != null) return (null, contributionError);

    final (access, accessError) = _parseAccess(decoded['access']);
    if (accessError != null) return (null, accessError);

    final runtime = field('runtime').isEmpty ? 'source' : field('runtime');
    if (runtime != 'source' && runtime != 'ast') {
      return (null, 'runtime must be "source" or "ast"');
    }

    // The optional bundle location for self-hosted extensions: a relative
    // path inside the manifest's directory, or an absolute https URL.
    final bundleUrl = field('bundleUrl');
    if (bundleUrl.isNotEmpty) {
      final uri = Uri.tryParse(bundleUrl);
      final absolute = uri != null && uri.hasScheme;
      if (absolute) {
        if (uri.scheme != 'https' || uri.host.isEmpty) {
          return (
            null,
            'bundleUrl must be an https link or a relative path '
                '(got "$bundleUrl")',
          );
        }
      } else if (bundleUrl.startsWith('/') || bundleUrl.contains('..')) {
        return (
          null,
          'bundleUrl must be an https link or a relative path '
              '(got "$bundleUrl")',
        );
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
        contributions: contributions,
        access: access,
        runtime: runtime,
        bundleUrl: bundleUrl,
      ),
      null,
    );
  }

  /// Parses the optional subscription `access` block. A missing block means
  /// a free extension; a present one must carry a valid 32-byte Ed25519
  /// public key. Unknown fields are errors so a typo cannot silently leave
  /// an extension unlocked.
  static (ExtensionAccess?, String?) _parseAccess(dynamic raw) {
    if (raw == null) return (null, null);
    if (raw is! Map<String, dynamic>) {
      return (null, 'access must be an object');
    }
    for (final key in raw.keys) {
      if (key != 'publicKey' && key != 'hint' && key != 'url') {
        return (
          null,
          'unknown access field "$key" '
              '(only publicKey, hint and url are supported)',
        );
      }
    }
    final publicKeyRaw = (raw['publicKey'] ?? '').toString().trim();
    if (publicKeyRaw.isEmpty) return (null, 'access.publicKey is required');
    var normalized = publicKeyRaw.replaceAll(RegExp(r'\s+'), '');
    normalized = normalized
        .replaceAll('+', '-')
        .replaceAll('/', '_')
        .replaceAll('=', '');
    List<int> keyBytes;
    try {
      keyBytes = base64Url.decode(base64Url.normalize(normalized));
    } catch (_) {
      return (null, 'access.publicKey is not valid base64');
    }
    if (keyBytes.length != 32) {
      return (null, 'access.publicKey must be a 32-byte Ed25519 key');
    }
    final hint = (raw['hint'] ?? '').toString().trim();
    if (hint.length > 200) {
      return (null, 'access.hint is too long (max 200)');
    }
    final url = (raw['url'] ?? '').toString().trim();
    if (url.isNotEmpty) {
      final uri = Uri.tryParse(url);
      if (uri == null ||
          (uri.scheme != 'http' && uri.scheme != 'https') ||
          uri.host.isEmpty) {
        return (null, 'access.url must be an http(s) link (got "$url")');
      }
    }
    return (ExtensionAccess(publicKey: normalized, hint: hint, url: url), null);
  }

  /// Parses the optional `contributes` block. Every value is validated: a
  /// bad icon name, an unknown slot or a missing field is a manifest error,
  /// never ignored.
  static (ExtensionContributions, String?) _parseContributions(dynamic raw) {
    if (raw == null) return (const ExtensionContributions(), null);
    if (raw is! Map<String, dynamic>) {
      return (const ExtensionContributions(), 'contributes must be an object');
    }
    final rawItems = raw['items'];
    if (rawItems == null) {
      for (final key in raw.keys) {
        if (key != 'items') {
          return (
            const ExtensionContributions(),
            'unknown contributes field "$key" (only items is supported)',
          );
        }
      }
      return (const ExtensionContributions(), null);
    }
    if (rawItems is! List) {
      return (
        const ExtensionContributions(),
        'contributes.items must be a list',
      );
    }
    String str(dynamic v) => (v ?? '').toString().trim();
    final items = <ExtensionContribution>[];
    for (final rawItem in rawItems) {
      if (rawItem is! Map<String, dynamic>) {
        return (
          const ExtensionContributions(),
          'each contribution must be an object',
        );
      }
      final slot = str(rawItem['slot']);
      if (!kContributionSlots.containsKey(slot)) {
        return (
          const ExtensionContributions(),
          'unknown contribution slot "$slot" '
              '(supported: ${kContributionSlots.keys.join(', ')})',
        );
      }
      final label = str(rawItem['label']);
      final title = str(rawItem['title']);
      final subtitle = str(rawItem['subtitle']);
      final icon = str(rawItem['icon']);
      final color = str(rawItem['color']);
      if (label.length > 20) {
        return (
          const ExtensionContributions(),
          'contribution label is too long (max 20)',
        );
      }
      if (title.length > 40) {
        return (
          const ExtensionContributions(),
          'contribution title is too long (max 40)',
        );
      }
      if (subtitle.length > 80) {
        return (
          const ExtensionContributions(),
          'contribution subtitle is too long (max 80)',
        );
      }
      if (slot != 'native.media') {
        if (!isBridgedIconName(icon)) {
          return (
            const ExtensionContributions(),
            'contribution icon "$icon" is not a bridged icon',
          );
        }
        if (color.isNotEmpty && !RegExp(r'^#[0-9a-fA-F]{6}$').hasMatch(color)) {
          return (
            const ExtensionContributions(),
            'contribution color must look like #34C759 (got "$color")',
          );
        }
      }
      if (slot == 'nav.item' && label.isEmpty) {
        return (const ExtensionContributions(), 'nav.item needs a label');
      }
      if (slot == 'bucks.card' && title.isEmpty) {
        return (const ExtensionContributions(), 'bucks.card needs a title');
      }
      if ((slot == 'feed.appBarAction' || slot == 'profile.action') &&
          label.isEmpty) {
        return (const ExtensionContributions(), '$slot needs a label');
      }
      items.add(
        ExtensionContribution(
          slot: slot,
          label: label,
          title: title,
          subtitle: subtitle,
          iconName: icon,
          colorHex: color,
        ),
      );
    }
    for (final key in raw.keys) {
      if (key != 'items') {
        return (
          const ExtensionContributions(),
          'unknown contributes field "$key" (only items is supported)',
        );
      }
    }
    return (ExtensionContributions(items), null);
  }
}
