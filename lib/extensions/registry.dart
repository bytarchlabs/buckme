// Marketplace registry: GitHub Releases and self-hosted extensions.
//
// Extensions are published either as GitHub Releases or as plain https
// files. A GitHub release is tagged `<extension-id>@<version>`
// (e.g. `com.example.weather@1.0.0`) and carries the bundle as release
// assets: `manifest.json` and the Dart source files under their bundle
// paths (slashes replaced by `__` in the asset name, since release asset
// names cannot contain `/`).
//
// A self-hosted extension is any https URL: either a catalog JSON in the
// same format as index.json, or a direct `manifest.json` URL whose AST
// bundle is the sibling `bundle.ast` (or the manifest's `bundleUrl`).
//
// The registry is just a list of sources the user has added: GitHub repos
// (owner/name) and https URLs; nothing is hardcoded and no server of ours
// is involved. Listing and downloading use the public GitHub REST API and
// the source URLs over https.

import 'dart:convert';

import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import 'package:buckme_savings/extensions/ast_bundle_codec.dart'
    show kAstBundleSourceKey;
import 'package:buckme_savings/extensions/manifest.dart';

/// One extension release found in a registry repo.
class RegistryListing {
  const RegistryListing({
    required this.manifest,
    required this.repo,
    required this.tag,
    required this.assetUrls,
  });

  final ExtensionManifest manifest;

  /// owner/name of the repo the release lives in.
  final String repo;

  /// Release tag, e.g. `com.example.weather@1.0.0`.
  final String tag;

  /// Asset name -> download URL.
  final Map<String, String> assetUrls;
}

/// A parsed extension install link: a GitHub repo reference or an https URL
/// of a catalog JSON / direct manifest, plus an optional extension id.
class ExtensionLink {
  const ExtensionLink({this.repo, this.url, this.extensionId});

  /// GitHub `owner/name` when the extension is published as GitHub Releases.
  final String? repo;

  /// Absolute https URL of a catalog JSON or a direct manifest.json.
  final String? url;

  /// Selects one extension when the source publishes several.
  final String? extensionId;

  bool get isUrl => url != null;

  /// The value to store in the registry: the repo name or the https URL.
  String get source => repo ?? url!;
}

/// Returns [value] as a normalized https URL with a host and a path, or
/// null when it is not one. Fragments are dropped; userinfo is rejected so a
/// link cannot disguise its host.
String? _normalizeHttpsUrl(String value) {
  final text = value.trim();
  final uri = Uri.tryParse(text);
  if (uri == null || uri.scheme != 'https' || uri.host.isEmpty) return null;
  if (uri.userInfo.isNotEmpty) return null;
  if (uri.path.isEmpty || uri.path == '/') return null;
  // Drop the fragment by cutting the raw text so the rest of the URL keeps
  // its exact percent-encoding (a re-built Uri would decode e.g. %40).
  final hash = text.indexOf('#');
  return hash == -1 ? text : text.substring(0, hash);
}

/// True when [uri] points at a GitHub repository rather than a file inside
/// one (a release asset manifest, raw file, etc.).
bool _isGithubRepoLink(Uri uri) {
  if (uri.host != 'github.com' && uri.host != 'www.github.com') return false;
  final path = uri.path;
  if (path.endsWith('.json')) return false;
  if (path.contains('/releases/download/')) return false;
  if (path.startsWith('/raw/')) return false;
  return true;
}

Uri? _tryHttpUri(String value) {
  if (!value.contains('://')) return null;
  final uri = Uri.tryParse(value);
  if (uri == null) return null;
  if (uri.scheme != 'http' && uri.scheme != 'https') return null;
  if (uri.host.isEmpty) return null;
  return uri;
}

/// GitHub Releases-backed extension registry.
class ExtensionRegistry {
  ExtensionRegistry._();
  static final ExtensionRegistry instance = ExtensionRegistry._();

  static const _reposKey = 'extension_registry_repos';

  /// The curated catalog the marketplace shows by default. Users can add
  /// their own repos on top; this one is never removed.
  static const String officialRegistryRepo = 'bytarchlabs/extension-registry';
  static const String officialIndexUrl =
      'https://raw.githubusercontent.com/$officialRegistryRepo/main/index.json';

  /// Asset-name encoding: release asset names cannot contain `/`, so the
  /// publisher replaces them with `__` (lib/main.dart -> lib__main.dart).
  static String assetNameFor(String path) => path.replaceAll('/', '__');
  static String pathForAsset(String assetName) =>
      assetName.replaceAll('__', '/');

  /// Compares two dotted version strings. Returns > 0 when [a] is newer,
  /// < 0 when [b] is newer, 0 when equal. Non-numeric segments compare
  /// lexically; a missing segment counts as 0.
  static int compareVersions(String a, String b) {
    final as = a.split('.').map((s) => int.tryParse(s) ?? 0).toList();
    final bs = b.split('.').map((s) => int.tryParse(s) ?? 0).toList();
    final len = as.length > bs.length ? as.length : bs.length;
    for (var i = 0; i < len; i++) {
      final ai = i < as.length ? as[i] : 0;
      final bi = i < bs.length ? bs[i] : 0;
      if (ai != bi) return ai.compareTo(bi);
    }
    return 0;
  }

  static final RegExp _repoPattern = RegExp(
    r'^(?![-.])([\w-]+(?:\.[\w-]+)*)/([-.\w]+)$',
  );

  /// Normalizes a repo reference to `owner/name`. Accepts `owner/name` and
  /// GitHub links such as `https://github.com/owner/name`,
  /// `https://github.com/owner/name.git`, `.../releases` or `.../tree/main`.
  /// Throws [ArgumentError] when it is not a GitHub repo.
  static String normalizeRepo(String input) {
    var value = input.trim();
    if (value.isEmpty) {
      throw ArgumentError(
        'Use owner/name or a GitHub link, e.g. alice/buckme-extensions',
      );
    }
    if (value.startsWith('buckme://')) {
      final parsed = parseInstallLink(value);
      if (parsed == null || parsed.repo == null) {
        throw ArgumentError('That is not a valid extension link');
      }
      return parsed.repo!;
    }
    if (value.contains('://') ||
        value.startsWith('github.com/') ||
        value.startsWith('www.github.com/')) {
      final uri = Uri.tryParse(
        value.contains('://') ? value : 'https://$value',
      );
      if (uri == null ||
          (uri.host != 'github.com' && uri.host != 'www.github.com')) {
        throw ArgumentError(
          'Use a GitHub repo link, e.g. https://github.com/alice/buckme-extensions',
        );
      }
      final segments = uri.pathSegments.where((s) => s.isNotEmpty).toList();
      if (segments.length < 2) {
        throw ArgumentError(
          'Use a GitHub repo link, e.g. https://github.com/alice/buckme-extensions',
        );
      }
      var repo = segments[1];
      if (repo.endsWith('.git')) {
        repo = repo.substring(0, repo.length - 4);
      }
      value = '${segments[0]}/$repo';
    }
    // Two non-empty segments, no leading/trailing dot or dash, no dots-only
    // segments (so `../etc` and `a/../b` cannot slip through).
    if (!_repoPattern.hasMatch(value) ||
        value.split('/').any((seg) => seg == '.' || seg == '..')) {
      throw ArgumentError(
        'Use owner/name or a GitHub repo link, e.g. alice/buckme-extensions',
      );
    }
    return value;
  }

  /// Normalizes any registry source: a GitHub repo reference or an https URL
  /// of a catalog JSON / direct manifest.
  static String normalizeSource(String input) {
    final value = input.trim();
    if (value.isEmpty) {
      throw ArgumentError(
        'Use owner/name, a GitHub link, or an https URL',
      );
    }
    if (value.startsWith('buckme://')) {
      final link = parseInstallLink(value);
      if (link == null) {
        throw ArgumentError('That is not a valid extension link');
      }
      return link.source;
    }
    final uri = _tryHttpUri(value);
    if (uri != null && !_isGithubRepoLink(uri)) {
      final url = _normalizeHttpsUrl(value);
      if (url == null) {
        throw ArgumentError(
          'Use an https URL (or a GitHub owner/name link), '
          'e.g. https://example.com/extensions/manifest.json',
        );
      }
      return url;
    }
    return normalizeRepo(value);
  }

  /// Parses an install link into a GitHub repo reference or an https source
  /// URL, and an optional extension id.
  ///
  /// Accepts:
  /// - `buckme://extension?repo=owner/name`
  /// - `buckme://extension?url=https://github.com/owner/name`
  /// - `buckme://extension?url=https://example.com/extensions/manifest.json`
  /// - `buckme://extension/owner/name`
  /// - `https://github.com/owner/name` (or `owner/name`)
  /// - `https://example.com/extensions/index.json` (or a manifest URL)
  ///
  /// `url=` names a full https source (a catalog JSON or a manifest); a
  /// GitHub repo link in either parameter still resolves to the repo.
  /// An optional `id` query parameter selects one extension when the source
  /// publishes several. Returns null when the link is not valid.
  static ExtensionLink? parseInstallLink(String input) {
    final value = input.trim();
    if (value.isEmpty) return null;
    if (value.startsWith('buckme://')) {
      final uri = Uri.tryParse(value);
      if (uri == null || uri.host != 'extension') return null;
      final id = (uri.queryParameters['id'] ?? '').trim();
      final extensionId = id.isEmpty ? null : id;
      final rawRepo = (uri.queryParameters['repo'] ?? '').trim();
      if (rawRepo.isNotEmpty) {
        try {
          return ExtensionLink(
            repo: normalizeRepo(rawRepo),
            extensionId: extensionId,
          );
        } catch (_) {
          return null;
        }
      }
      final rawUrl = (uri.queryParameters['url'] ?? '').trim();
      if (rawUrl.isNotEmpty) {
        return _linkFromSource(rawUrl, extensionId);
      }
      final segments = uri.pathSegments.where((s) => s.isNotEmpty).toList();
      if (segments.length >= 2) {
        try {
          return ExtensionLink(
            repo: normalizeRepo('${segments[0]}/${segments[1]}'),
            extensionId: extensionId,
          );
        } catch (_) {
          return null;
        }
      }
      return null;
    }
    return _linkFromSource(value, null);
  }

  /// Resolves [raw] to a repo reference (owner/name or GitHub link) when it
  /// is one, otherwise to an https source URL.
  static ExtensionLink? _linkFromSource(String raw, String? extensionId) {
    final value = raw.trim();
    if (value.isEmpty) return null;
    final uri = _tryHttpUri(value);
    if (uri != null) {
      if (_isGithubRepoLink(uri)) {
        try {
          return ExtensionLink(
            repo: normalizeRepo(value),
            extensionId: extensionId,
          );
        } catch (_) {
          return null;
        }
      }
      final url = _normalizeHttpsUrl(value);
      if (url == null) return null;
      return ExtensionLink(url: url, extensionId: extensionId);
    }
    try {
      return ExtensionLink(
        repo: normalizeRepo(value),
        extensionId: extensionId,
      );
    } catch (_) {
      return null;
    }
  }

  /// Test-only: clears the cached repo list and the persisted store, and
  /// suppresses the official-registry re-seed until [debugRestoreOfficial]
  /// is called. Tests that stub only their own repos use this so the stub
  /// is the only thing consulted.
  @visibleForTesting
  Future<void> debugResetRepos() async {
    _repos = [];
    _loaded = false;
    _seedOfficial = false;
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_reposKey);
  }

  /// Test-only: restores the official-registry re-seed (the production
  /// behavior).
  @visibleForTesting
  void debugRestoreOfficial() {
    _seedOfficial = true;
  }

  /// Test-only HTTP client used when a method is called without an explicit
  /// [client]. Widget tests stub the marketplace's network through this
  /// instead of touching the real GitHub API.
  @visibleForTesting
  http.Client? debugClient;

  List<String> _repos = [];
  bool _loaded = false;
  bool _seedOfficial = true;

  Future<List<String>> repos() async {
    if (_loaded) return List.unmodifiable(_repos);
    final prefs = await SharedPreferences.getInstance();
    _repos = prefs.getStringList(_reposKey) ?? const [];
    // The official registry is always present: it is the default catalog
    // and the user never has to type its link. It can be removed from the
    // marketplace UI (the repo list is still theirs), but it comes back on
    // the next app start.
    if (_seedOfficial && !_repos.contains(officialRegistryRepo)) {
      _repos = [..._repos, officialRegistryRepo];
      await prefs.setStringList(_reposKey, _repos);
    }
    _loaded = true;
    return List.unmodifiable(_repos);
  }

  /// The user-added repos (without the official one), for the marketplace
  /// UI's removable list.
  Future<List<String>> userRepos() async =>
      (await repos()).where((r) => r != officialRegistryRepo).toList();

  Future<void> addRepo(String ownerName) async {
    final clean = normalizeSource(ownerName);
    await repos();
    if (_repos.contains(clean)) return;
    _repos = [..._repos, clean];
    final prefs = await SharedPreferences.getInstance();
    await prefs.setStringList(_reposKey, _repos);
  }

  Future<void> removeRepo(String ownerName) async {
    await repos();
    _repos = _repos.where((r) => r != ownerName).toList();
    // The official registry always comes back: it is the default catalog,
    // not a user choice, so removing it is a no-op for the next read.
    if (_seedOfficial && !_repos.contains(officialRegistryRepo)) {
      _repos = [..._repos, officialRegistryRepo];
    }
    final prefs = await SharedPreferences.getInstance();
    await prefs.setStringList(_reposKey, _repos);
  }

  /// One entry from the curated catalog index.
  static CatalogEntry? parseCatalogEntry(Map<String, dynamic> json) =>
      CatalogEntry.parse(json);

  /// Fetches the curated catalog index. Returns the entries and the
  /// category list; a failed fetch returns empty (the marketplace falls
  /// back to the plain release listing).
  Future<(List<CatalogEntry>, List<String>)> fetchCatalog({
    http.Client? client,
  }) async {
    final c = client ?? debugClient ?? http.Client();
    final owned = client == null && debugClient == null;
    try {
      // A timestamped url so a CDN cache never serves an old catalog.
      final res = await c
          .get(
            Uri.parse(
              '$officialIndexUrl?v=${DateTime.now().millisecondsSinceEpoch}',
            ),
          )
          .timeout(const Duration(seconds: 15));
      if (res.statusCode != 200) {
        return (<CatalogEntry>[], <String>[]);
      }
      final decoded = jsonDecode(
        _stripBom(utf8.decode(res.bodyBytes, allowMalformed: true)),
      );
      if (decoded is! Map<String, dynamic>) {
        return (<CatalogEntry>[], <String>[]);
      }
      final categories = [
        for (final c in decoded['categories'] ?? const [])
          if (c is String && c.isNotEmpty) c,
      ];
      final entries = <CatalogEntry>[];
      for (final raw in decoded['extensions'] ?? const []) {
        if (raw is! Map<String, dynamic>) continue;
        final entry = CatalogEntry.parse(raw);
        if (entry != null) entries.add(entry);
      }
      return (entries, categories);
    } catch (_) {
      return (<CatalogEntry>[], <String>[]);
    } finally {
      if (owned) c.close();
    }
  }

  /// Fetches every extension listing across all configured sources.
  /// Per-source failures are collected and returned so one bad source does
  /// not hide the others.
  Future<(List<RegistryListing>, List<String> errors)> fetchListings({
    http.Client? client,
  }) async {
    final c = client ?? debugClient ?? http.Client();
    final owned = client == null && debugClient == null;
    final out = <RegistryListing>[];
    final errors = <String>[];
    final listedIds = <String>{};
    try {
      for (final source in await repos()) {
        try {
          final listings = source.startsWith('https://')
              ? await _listUrlSource(source, c)
              : await _listRepo(source, c);
          out.addAll(listings);
          listedIds.addAll(listings.map((l) => l.manifest.id));
        } catch (e) {
          errors.add('$source: could not load extensions');
        }
      }
      // The curated catalog can also carry standalone `manifestUrl` entries
      // (self-hosted or GitHub release assets) that are installable even when
      // no release repo is configured for them.
      final (catalog, _) = await fetchCatalog(client: c);
      for (final entry in catalog) {
        if (listedIds.contains(entry.id)) continue;
        final listing = await _listingFromManifestUrl(
          entry.manifestUrl,
          c,
          source: entry.manifestUrl,
        );
        if (listing == null) continue;
        // The catalog must name the same extension and version as the
        // manifest it points at.
        if (listing.manifest.id != entry.id ||
            listing.manifest.version != entry.version) {
          continue;
        }
        out.add(listing);
        listedIds.add(entry.id);
      }
    } finally {
      if (owned) c.close();
    }
    // Newest version first per extension id.
    out.sort((a, b) {
      final byId = a.manifest.id.compareTo(b.manifest.id);
      if (byId != 0) return byId;
      return compareVersions(b.manifest.version, a.manifest.version);
    });
    return (out, errors);
  }

  /// All releases of one GitHub repo, across every page of the REST API (the
  /// API caps a page at 100; newer releases used to be hidden beyond it).
  Future<List<RegistryListing>> _listRepo(String repo, http.Client c) async {
    const perPage = 100;
    // A runaway pagination guard (100 pages = 10,000 releases).
    const maxPages = 100;
    final out = <RegistryListing>[];
    for (var page = 1; page <= maxPages; page++) {
      // Page 1 keeps the bare query so existing stubs/URLs are unchanged.
      final query = page == 1
          ? 'per_page=$perPage'
          : 'per_page=$perPage&page=$page';
      final res = await c
          .get(
            Uri.parse(
              'https://api.github.com/repos/$repo/releases?$query',
            ),
            headers: const {'Accept': 'application/vnd.github+json'},
          )
          .timeout(const Duration(seconds: 15));
      if (res.statusCode != 200) {
        throw Exception('HTTP ${res.statusCode}');
      }
      final decoded = jsonDecode(_stripBom(res.body));
      if (decoded is! List) break;
      if (decoded.isEmpty) break;
      for (final raw in decoded) {
        if (raw is! Map) continue;
        final tag = raw['tag_name']?.toString() ?? '';
        final assetsRaw = raw['assets'];
        if (tag.isEmpty || assetsRaw is! List) continue;
        final assets = <String, String>{};
        for (final a in assetsRaw) {
          if (a is! Map) continue;
          final name = a['name']?.toString() ?? '';
          final url = a['browser_download_url']?.toString() ?? '';
          if (name.isNotEmpty && url.isNotEmpty) assets[name] = url;
        }
        final manifestUrl = assets['manifest.json'];
        if (manifestUrl == null) continue;
        // A release with no manifest.json is not an extension release.
        String manifestRaw;
        try {
          manifestRaw = await _getText(c, manifestUrl);
        } catch (_) {
          continue;
        }
        final (manifest, error) = ExtensionManifest.parse(manifestRaw);
        if (manifest == null) continue;
        // The tag must name this extension and version, so a release cannot
        // advertise a different id than the one users browse.
        if (tag != '${manifest.id}@${manifest.version}') continue;
        out.add(
          RegistryListing(
            manifest: manifest,
            repo: repo,
            tag: tag,
            assetUrls: assets,
          ),
        );
      }
      if (decoded.length < perPage) break;
    }
    return out;
  }

  /// Reads a self-hosted source: either a catalog JSON (index.json format) or
  /// a direct manifest.json. [sourceUrl] is what the user added, and becomes
  /// the listing's repo key so a deep link naming it finds the listing.
  Future<List<RegistryListing>> _listUrlSource(
    String sourceUrl,
    http.Client c,
  ) async {
    String raw;
    try {
      raw = await _getText(c, sourceUrl);
    } catch (_) {
      return const [];
    }
    dynamic decoded;
    try {
      decoded = jsonDecode(_stripBom(raw));
    } catch (_) {
      return const [];
    }
    if (decoded is! Map<String, dynamic>) return const [];
    final extensions = decoded['extensions'];
    if (extensions is List) {
      final out = <RegistryListing>[];
      for (final rawEntry in extensions) {
        if (rawEntry is! Map<String, dynamic>) continue;
        final entry = CatalogEntry.parse(rawEntry);
        if (entry == null) continue;
        final listing = await _listingFromManifestUrl(
          entry.manifestUrl,
          c,
          source: sourceUrl,
        );
        if (listing == null) continue;
        if (listing.manifest.id != entry.id ||
            listing.manifest.version != entry.version) {
          continue;
        }
        out.add(listing);
      }
      return out;
    }
    final listing = _listingFromManifestText(
      raw,
      sourceUrl,
      source: sourceUrl,
    );
    return listing == null ? const [] : [listing];
  }

  /// Fetches the listing a direct https link points at: a manifest.json or a
  /// catalog (its first extension). Nothing is added as a source and nothing
  /// is installed here. Used when the user sideloads an extension from its
  /// URL.
  Future<RegistryListing?> listingFromUrl(
    String url, {
    http.Client? client,
  }) async {
    final normalized = _normalizeHttpsUrl(url);
    if (normalized == null) return null;
    final c = client ?? debugClient ?? http.Client();
    final owned = client == null && debugClient == null;
    try {
      final listings = await _listUrlSource(normalized, c);
      return listings.isEmpty ? null : listings.first;
    } finally {
      if (owned) c.close();
    }
  }

  /// Fetches a manifest by URL and turns it into a listing. Only AST bundles
  /// can be hosted at a single URL; the bundle is `bundleUrl` resolved
  /// against the manifest URL, or the sibling `bundle.ast` by default.
  Future<RegistryListing?> _listingFromManifestUrl(
    String manifestUrl,
    http.Client c, {
    String? source,
  }) async {
    final normalized = _normalizeHttpsUrl(manifestUrl);
    if (normalized == null) return null;
    String raw;
    try {
      raw = await _getText(c, normalized);
    } catch (_) {
      return null;
    }
    return _listingFromManifestText(
      raw,
      normalized,
      source: source ?? normalized,
    );
  }

  RegistryListing? _listingFromManifestText(
    String raw,
    String manifestUrl, {
    required String source,
  }) {
    final normalized = _normalizeHttpsUrl(manifestUrl);
    if (normalized == null) return null;
    final (manifest, error) = ExtensionManifest.parse(raw);
    if (manifest == null || !manifest.isAst) return null;
    final manifestUri = Uri.parse(normalized);
    final bundleUri = manifest.bundleUrl.isNotEmpty
        ? manifestUri.resolve(manifest.bundleUrl)
        : manifestUri.resolve('bundle.ast');
    // Downloads are https only, even when a manifest names a bundle.
    if (bundleUri.scheme != 'https' || bundleUri.host.isEmpty) return null;
    return RegistryListing(
      manifest: manifest,
      repo: source,
      tag: '${manifest.id}@${manifest.version}',
      assetUrls: {
        'manifest.json': normalized,
        kAstBundleSourceKey: bundleUri.toString(),
      },
    );
  }

  /// Downloads every bundle asset for [listing] and returns the sources
  /// (bundle path -> text).
  Future<Map<String, String>> downloadBundle(
    RegistryListing listing, {
    http.Client? client,
  }) async {
    final c = client ?? debugClient ?? http.Client();
    final owned = client == null && debugClient == null;
    final sources = <String, String>{};
    try {
      for (final entry in listing.assetUrls.entries) {
        if (entry.key == 'integrity.json') continue;
        if (entry.key == kAstBundleSourceKey) {
          // Precompiled AST bundles are binary (gzip): keep the bytes as
          // base64 text so the rest of the install pipeline stays strings.
          final bytes = await _getBytes(c, entry.value);
          sources[kAstBundleSourceKey] = base64Encode(bytes);
          continue;
        }
        final text = await _getText(c, entry.value);
        // manifest.json keeps its own name; other assets decode their path.
        final path = entry.key == 'manifest.json'
            ? 'manifest.json'
            : pathForAsset(entry.key);
        sources[path] = text;
      }
    } finally {
      if (owned) c.close();
    }
    return sources;
  }

  Future<List<int>> _getBytes(http.Client c, String url) async {
    final res = await c
        .get(
          Uri.parse(url),
          headers: const {'Accept': 'application/octet-stream'},
        )
        .timeout(const Duration(seconds: 40));
    if (res.statusCode != 200) throw Exception('HTTP ${res.statusCode}');
    if (res.bodyBytes.length > 32 * 1024 * 1024) {
      throw Exception('Asset is too large');
    }
    return res.bodyBytes;
  }

  Future<String> _getText(http.Client c, String url) async {
    final res = await c
        .get(
          Uri.parse(url),
          headers: const {'Accept': 'application/octet-stream'},
        )
        .timeout(const Duration(seconds: 20));
    if (res.statusCode != 200) throw Exception('HTTP ${res.statusCode}');
    if (res.bodyBytes.length > 2 * 1024 * 1024) {
      throw Exception('Asset is too large');
    }
    // Decode as UTF-8 explicitly: http defaults to latin1 when the response
    // has no charset (GitHub serves release assets as octet-stream), which
    // corrupts non-ASCII characters in the source.
    return utf8.decode(res.bodyBytes, allowMalformed: true);
  }

  /// Drops a leading UTF-8 BOM: `jsonDecode` rejects it, and a catalog saved
  /// by an editor that adds one would otherwise look like an empty catalog.
  static String _stripBom(String text) =>
      text.startsWith('\uFEFF') ? text.substring(1) : text;
}

/// One entry from a catalog index (the extension-registry `index.json`
/// format). An entry only needs `id`, `name`, `version` and `manifestUrl`;
/// `repo` and `tag` are optional so extensions hosted outside GitHub
/// Releases install straight from their manifest URL.
class CatalogEntry {
  const CatalogEntry({
    required this.id,
    required this.name,
    required this.version,
    required this.description,
    required this.publisher,
    required this.category,
    required this.official,
    required this.rating,
    required this.repo,
    required this.tag,
    required this.manifestUrl,
    this.installs = 0,
    this.installByDefault = false,
  });

  final String id;
  final String name;
  final String version;
  final String description;
  final String publisher;
  final String category;
  final bool official;
  final int rating;
  final String repo;
  final String tag;
  final String manifestUrl;
  final int installs;

  /// True when the catalog marks this extension to be installed
  /// automatically on first run (see `installByDefault` in index.json).
  /// The user's explicit uninstall opts it out for good.
  final bool installByDefault;

  static CatalogEntry? parse(Map<String, dynamic> json) {
    final id = (json['id'] ?? '').toString().trim();
    final name = (json['name'] ?? '').toString().trim();
    final version = (json['version'] ?? '').toString().trim();
    final repo = (json['repo'] ?? '').toString().trim();
    final tag = (json['tag'] ?? '').toString().trim();
    final manifestUrl = (json['manifestUrl'] ?? '').toString().trim();
    if (id.isEmpty ||
        name.isEmpty ||
        version.isEmpty ||
        manifestUrl.isEmpty) {
      return null;
    }
    // Catalog manifests must be served over https.
    if (_normalizeHttpsUrl(manifestUrl) == null) return null;
    return CatalogEntry(
      id: id,
      name: name,
      version: version,
      description: (json['description'] ?? '').toString().trim(),
      publisher: (json['publisher'] ?? '').toString().trim(),
      category: (json['category'] ?? 'tools').toString().trim(),
      official: json['official'] == true,
      rating: json['rating'] is num ? (json['rating'] as num).toInt() : 0,
      repo: repo,
      tag: tag,
      manifestUrl: manifestUrl,
      installs: json['installs'] is num ? (json['installs'] as num).toInt() : 0,
      installByDefault: json['installByDefault'] == true,
    );
  }
}
