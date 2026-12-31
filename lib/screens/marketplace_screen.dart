import 'dart:async';

import 'package:flutter/material.dart';
import 'package:webview_flutter/webview_flutter.dart';
import 'package:buckme_savings/extensions/manager.dart';
import 'package:buckme_savings/extensions/manifest.dart';
import 'package:buckme_savings/extensions/permissions.dart';
import 'package:buckme_savings/extensions/registry.dart';
import 'package:buckme_savings/services/extension_task_service.dart';
import 'package:buckme_savings/screens/extension_detail_screen.dart';
import 'package:buckme_savings/theme/app_theme.dart';
import 'package:buckme_savings/widgets/app_toast.dart';

/// The public extension store (a static GitHub Pages site) the marketplace
/// shows in a WebView. Its "Open in BuckMe" buttons are `buckme://extension`
/// links that are intercepted and handled in-app. The custom domain is used
/// directly because the github.io address redirects to it.
const String kMarketplaceWebUrl =
    'https://extensions.buckme.bytarch.devs.dev/';

/// A request to open the marketplace on a source, from a deep link or a
/// pasted link: a GitHub `owner/name` repo or an https URL (catalog JSON or
/// direct manifest). When the source publishes a single matching extension,
/// the marketplace offers to install it.
class MarketplaceRequest {
  const MarketplaceRequest({required this.repo, this.extensionId});

  /// GitHub `owner/name`, or an https source URL.
  final String repo;
  final String? extensionId;
}

/// The extension marketplace: the web store in a WebView by default, with
/// the native listing (GitHub repos + https sources, install/update) as the
/// fallback and for handling install links.
class MarketplaceScreen extends StatefulWidget {
  const MarketplaceScreen({super.key, this.request, this.webStore = true});

  final MarketplaceRequest? request;

  /// False shows the native listing straight away (used by tests and as the
  /// fallback view).
  final bool webStore;

  @override
  State<MarketplaceScreen> createState() => _MarketplaceScreenState();
}

class _MarketplaceScreenState extends State<MarketplaceScreen> {
  List<RegistryListing> _listings = [];
  List<String> _errors = [];
  List<String> _repos = [];
  List<CatalogEntry> _catalog = [];
  List<String> _categories = [];
  String _selectedCategory = '';
  bool _loading = true;
  bool _installing = false;
  String _query = '';

  WebViewController? _webController;
  bool _webLoading = true;
  int _webProgress = 0;
  String? _webError;
  bool _nativeView = false;

  @override
  void initState() {
    super.initState();
    if (widget.webStore) _initWebStore();
    if (widget.request != null) {
      _bootstrap();
    } else if (!widget.webStore) {
      // The native list is shown straight away: load it once.
      unawaited(_refresh());
    }
  }

  void _initWebStore() {
    final controller = WebViewController()
      ..setJavaScriptMode(JavaScriptMode.unrestricted)
      ..setBackgroundColor(AppTheme.bg)
      ..setNavigationDelegate(
        NavigationDelegate(
          onPageStarted: (_) {
            if (!mounted) return;
            setState(() {
              _webLoading = true;
              _webError = null;
            });
          },
          onProgress: (progress) {
            if (mounted) setState(() => _webProgress = progress);
          },
          onPageFinished: (_) {
            if (!mounted) return;
            setState(() {
              _webLoading = false;
              _webError = null;
            });
          },
          onWebResourceError: (error) {
            // Only a failed main frame is a failed store; a missing image
            // must not replace the page with the error card.
            if (error.isForMainFrame == false) return;
            if (!mounted) return;
            setState(() {
              _webError = error.description;
              _webLoading = false;
            });
          },
          onNavigationRequest: (request) {
            final uri = Uri.tryParse(request.url);
            if (uri != null && uri.scheme == 'buckme') {
              // The site's "Open in BuckMe" link: handle it in the app
              // instead of letting Android open an external intent.
              unawaited(_handleInstallLink(uri));
              return NavigationDecision.prevent;
            }
            return NavigationDecision.navigate;
          },
        ),
      )
      ..loadRequest(Uri.parse(kMarketplaceWebUrl));
    _webController = controller;
  }

  /// Handles a buckme://extension link emitted by the web store (or tapped
  /// inside the page): parse it, remember the source and offer the install.
  Future<void> _handleInstallLink(Uri uri) async {
    final parsed = ExtensionRegistry.parseInstallLink(uri.toString());
    if (parsed == null) {
      if (mounted) AppToast.warning(context, 'That extension link is not valid');
      return;
    }
    final request = MarketplaceRequest(
      repo: parsed.source,
      extensionId: parsed.extensionId,
    );
    try {
      await ExtensionRegistry.instance.addRepo(request.repo);
    } catch (_) {
      // Invalid source in the link: the current list still loads.
    }
    await _refresh();
    if (!mounted) return;
    await _offerRequestedInstall(request);
  }

  Future<void> _bootstrap() async {
    final req = widget.request;
    if (req != null) {
      try {
        await ExtensionRegistry.instance.addRepo(req.repo);
      } catch (_) {
        // Invalid source in the link: the current list still loads.
      }
      await _refresh();
      if (mounted) {
        await _offerRequestedInstall(req);
      }
    }
  }

  /// Offers to install the extension a deep link / pasted link points at.
  /// If the repo publishes several extensions and the link names none, the
  /// list is shown and the user picks one.
  Future<void> _offerRequestedInstall(MarketplaceRequest req) async {
    final candidates = _listings
        .where((l) =>
            l.repo == req.repo &&
            (req.extensionId == null || l.manifest.id == req.extensionId))
        .toList();
    if (candidates.isEmpty) {
      AppToast.warning(
          context,
          req.extensionId == null
              ? 'No extensions found in ${req.repo}'
              : '${req.extensionId} was not found in ${req.repo}');
      return;
    }
    final ids = candidates.map((l) => l.manifest.id).toSet();
    if (req.extensionId == null && ids.length > 1) {
      AppToast.info(context, 'Choose an extension from ${req.repo} to install');
      return;
    }
    // Listings are sorted newest first per extension id.
    final listing = candidates.first;
    final manifest = listing.manifest;
    final permissions = manifest.permissions.isEmpty
        ? 'No permissions'
        : 'Permissions: ${manifest.permissions.map((p) => p.explanation).join(', ')}';
    final contributions = manifest.contributions.isEmpty
        ? ''
        : '\n\nAdds: ${manifest.contributions.items.map((c) => '${c.slot} (${kContributionSlots[c.slot]})').join(', ')}';
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: AppTheme.card,
        title: Text('Install ${manifest.name}?',
            style: const TextStyle(fontSize: 17, fontWeight: FontWeight.bold)),
        content: Text(
          'v${manifest.version} by ${manifest.publisher}\n'
          '${manifest.description}\n\n$permissions$contributions',
          style: const TextStyle(color: AppTheme.textMuted, fontSize: 12.5),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            style: FilledButton.styleFrom(backgroundColor: AppTheme.primary),
            child: const Text('Install'),
          ),
        ],
      ),
    );
    if (ok == true && mounted) {
      final installed = await _install(listing);
      if (installed && mounted) {
        // A deep-link install should put the new extension on screen right
        // away instead of leaving the user on the marketplace.
        Navigator.of(context).pushReplacementNamed('/extension',
            arguments: listing.manifest.id);
      }
    }
  }

  Future<void> _refresh() async {
    setState(() => _loading = true);
    await ExtensionManager.instance.reload();
    _repos = await ExtensionRegistry.instance.userRepos();
    final (catalog, categories) =
        await ExtensionRegistry.instance.fetchCatalog();
    if (!mounted) return;
    setState(() {
      _catalog = catalog;
      _categories = categories;
      if (_selectedCategory.isNotEmpty &&
          !categories.contains(_selectedCategory)) {
        _selectedCategory = '';
      }
    });
    if (catalog.isEmpty && _repos.isEmpty) {
      setState(() {
        _listings = [];
        _errors = [];
        _loading = false;
      });
      return;
    }
    final (listings, errors) =
        await ExtensionRegistry.instance.fetchListings();
    if (!mounted) return;
    setState(() {
      _listings = listings;
      _errors = errors;
      _loading = false;
    });
  }

  Future<void> _addRepo() async {
    final controller = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: AppTheme.card,
        title: const Text('Add a registry source',
            style: TextStyle(fontSize: 17, fontWeight: FontWeight.bold)),
        content: TextField(
          controller: controller,
          autofocus: true,
          decoration: const InputDecoration(
            hintText: 'owner/name, GitHub link or https URL',
            helperText:
                'e.g. alice/buckme-extensions or\n'
                'https://example.com/extensions/manifest.json',
            helperMaxLines: 3,
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            style: FilledButton.styleFrom(backgroundColor: AppTheme.primary),
            child: const Text('Add'),
          ),
        ],
      ),
    );
    final value = controller.text.trim();
    controller.dispose();
    if (ok != true || !mounted) return;
    if (value.isEmpty) return;
    try {
      await ExtensionRegistry.instance.addRepo(value);
    } catch (e) {
      if (mounted) AppToast.warning(context, e.toString().replaceFirst('ArgumentError: ', ''));
      return;
    }
    await _refresh();
  }

  Future<void> _removeRepo(String repo) async {
    await ExtensionRegistry.instance.removeRepo(repo);
    await _refresh();
  }

  /// Shows a blocking progress dialog for an install, since the task bar at
  /// the bottom of the app can be easy to miss on some screens.
  void _showInstallProgress(RegistryListing listing) {
    showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => PopScope(
        canPop: false,
        child: AlertDialog(
          backgroundColor: AppTheme.card,
          title: Text(
            'Installing ${listing.manifest.name} ${listing.manifest.version}',
            style: const TextStyle(fontSize: 17, fontWeight: FontWeight.bold),
          ),
          content: ValueListenableBuilder<ExtensionTask?>(
            valueListenable: ExtensionTaskService.instance.task,
            builder: (context, task, _) => Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                LinearProgressIndicator(value: task?.progress),
                const SizedBox(height: 14),
                Text(
                  task?.phase ?? 'Starting the install…',
                  style: const TextStyle(
                      color: AppTheme.textMuted, fontSize: 12.5),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Future<bool> _install(RegistryListing listing) async {
    if (_installing) return false;
    setState(() => _installing = true);
    _showInstallProgress(listing);
    final error = await ExtensionTaskService.instance.install(listing);
    if (mounted) Navigator.of(context, rootNavigator: true).pop();
    if (!mounted) return false;
    setState(() => _installing = false);
    if (error != null) {
      AppToast.warning(context, error);
      return false;
    }
    AppToast.success(
        context, '${listing.manifest.name} ${listing.manifest.version} installed');
    return true;
  }

  /// The installed version for [listing]'s extension id, or null when it is
  /// not installed on this phone.
  String? _installedVersion(RegistryListing listing) {
    return ExtensionManager.instance.byId(listing.manifest.id)?.manifest.version;
  }

  Future<void> _openInstalled(RegistryListing listing) async {
    await Navigator.pushNamed(context, '/extension',
        arguments: listing.manifest.id);
    if (!mounted) return;
    await _refresh();
  }

  /// Opens the full detail page for [listing] (what it is, its permissions,
  /// what it adds to the app, and the install/update action).
  Future<void> _openDetails(RegistryListing listing) async {
    await Navigator.push(
      context,
      MaterialPageRoute<void>(
        builder: (_) => ExtensionDetailScreen(
          manifest: listing.manifest,
          installedVersion: _installedVersion(listing),
          updateAvailable: _updateFor(listing) != null,
          installing: _installing,
          official: _catalog
              .any((e) => e.id == listing.manifest.id && e.official),
          rating: _catalog
              .where((e) => e.id == listing.manifest.id)
              .map((e) => e.rating)
              .firstOrNull,
          onInstall: () async {
            await _install(listing);
          },
          onOpen: () => _openInstalled(listing),
        ),
      ),
    );
    if (!mounted) return;
    await _refresh();
  }

  /// Whether an installed extension has a newer release available.
  String? _updateFor(RegistryListing listing) {
    final installed = ExtensionManager.instance.byId(listing.manifest.id);
    if (installed == null) return null;
    final cmp = ExtensionRegistry.compareVersions(
        listing.manifest.version, installed.manifest.version);
    return cmp > 0 ? installed.manifest.version : null;
  }

  /// The best listing per extension id: the newest version, or the one
  /// installed when it is newer than every listing (a side-loaded bundle a
  /// repo no longer publishes). Older releases are hidden, so the
  /// marketplace never shows a row for a version the user cannot use.
  List<RegistryListing> get _visible {
    final byId = <String, RegistryListing>{};
    for (final l in _listings) {
      final existing = byId[l.manifest.id];
      if (existing == null ||
          ExtensionRegistry.compareVersions(
                  l.manifest.version, existing.manifest.version) >
              0) {
        byId[l.manifest.id] = l;
      }
    }
    // Keep an installed side-loaded version visible even when no repo
    // publishes it anymore, so the user can still manage it.
    for (final installed in ExtensionManager.instance.installed) {
      if (!byId.containsKey(installed.manifest.id)) continue;
      final listing = byId[installed.manifest.id]!;
      if (ExtensionRegistry.compareVersions(
              installed.manifest.version, listing.manifest.version) >
          0) {
        byId[installed.manifest.id] = RegistryListing(
          manifest: installed.manifest,
          repo: listing.repo,
          tag: '${installed.manifest.id}@${installed.manifest.version}',
          assetUrls: listing.assetUrls,
        );
      }
    }
    var out = byId.values.toList();
    if (_selectedCategory.isNotEmpty) {
      final inCategory = _catalog
          .where((e) => e.category == _selectedCategory)
          .map((e) => e.id)
          .toSet();
      out = out.where((l) => inCategory.contains(l.manifest.id)).toList();
    }
    if (_query.isNotEmpty) {
      out = out
          .where((l) =>
              l.manifest.name.toLowerCase().contains(_query) ||
              l.manifest.description.toLowerCase().contains(_query) ||
              l.manifest.id.toLowerCase().contains(_query))
          .toList();
    }
    out.sort((a, b) => a.manifest.id.compareTo(b.manifest.id));
    return out;
  }

  /// Installs the newest release for every installed extension that has an
  /// update available. Used by the auto-update check.
  Future<int> autoUpdateAll() async {
    if (_installing) return 0;
    var updated = 0;
    for (final ext in ExtensionManager.instance.installed) {
      final candidates = _listings
          .where((l) => l.manifest.id == ext.manifest.id)
          .toList()
        ..sort((a, b) => ExtensionRegistry.compareVersions(
            b.manifest.version, a.manifest.version));
      if (candidates.isEmpty) continue;
      final newest = candidates.first;
      if (ExtensionRegistry.compareVersions(
              newest.manifest.version, ext.manifest.version) >
          0) {
        await _install(newest);
        updated++;
      }
    }
    return updated;
  }

  @override
  Widget build(BuildContext context) {
    final showWeb = widget.webStore && !_nativeView;
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, result) async {
        if (didPop) return;
        // Android back: step back through the web store's history first.
        if (showWeb) {
          final controller = _webController;
          if (controller != null && await controller.canGoBack()) {
            await controller.goBack();
            return;
          }
        }
        if (mounted) Navigator.of(context).pop();
      },
      child: Scaffold(
        backgroundColor: AppTheme.bg,
        appBar: AppBar(
          backgroundColor: AppTheme.bg,
          elevation: 0,
          scrolledUnderElevation: 0,
          foregroundColor: AppTheme.textDark,
          title: const Text('Marketplace',
              style: TextStyle(
                  color: AppTheme.textDark,
                  fontSize: 18,
                  fontWeight: FontWeight.w800)),
          actions: [
            if (widget.webStore)
              IconButton(
                tooltip: showWeb ? 'Native list' : 'Web store',
                onPressed: _toggleView,
                icon: Icon(
                  showWeb ? Icons.view_list_rounded : Icons.public_rounded,
                  color: AppTheme.primary,
                  size: 22,
                ),
              ),
            IconButton(
              tooltip: 'Add a registry source',
              onPressed: _addRepo,
              icon: const Icon(Icons.add_rounded,
                  color: AppTheme.primary, size: 24),
            ),
          ],
        ),
        body: SafeArea(
          top: false,
          child: showWeb ? _buildWebStore() : _buildNativeList(),
        ),
      ),
    );
  }

  void _toggleView() {
    final toNative = !_nativeView;
    setState(() => _nativeView = toNative);
    // The native list is loaded lazily when it is opened.
    if (toNative) unawaited(_refresh());
  }

  Widget _buildWebStore() {
    final controller = _webController;
    if (controller == null) {
      return const Center(child: CircularProgressIndicator());
    }
    if (_webError != null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(28),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.cloud_off_rounded,
                  color: AppTheme.textMuted, size: 44),
              const SizedBox(height: 12),
              const Text(
                'Could not load the extension store',
                textAlign: TextAlign.center,
                style: TextStyle(
                    color: AppTheme.textDark,
                    fontSize: 15,
                    fontWeight: FontWeight.w700),
              ),
              const SizedBox(height: 6),
              const Text(
                'Check your connection and try again.',
                textAlign: TextAlign.center,
                style: TextStyle(color: AppTheme.textMuted, fontSize: 12),
              ),
              const SizedBox(height: 16),
              FilledButton.icon(
                onPressed: () {
                  setState(() {
                    _webError = null;
                    _webLoading = true;
                  });
                  controller.reload();
                },
                icon: const Icon(Icons.refresh_rounded, size: 17),
                label: const Text('Retry'),
                style:
                    FilledButton.styleFrom(backgroundColor: AppTheme.primary),
              ),
              TextButton(
                onPressed: () {
                  setState(() => _nativeView = true);
                  if (_listings.isEmpty && _catalog.isEmpty) unawaited(_refresh());
                },
                child: const Text('Use the native list'),
              ),
            ],
          ),
        ),
      );
    }
    return Stack(
      children: [
        WebViewWidget(controller: controller),
        if (_webLoading)
          Positioned(
            top: 0,
            left: 0,
            right: 0,
            child: LinearProgressIndicator(
              value: _webProgress <= 0 ? null : _webProgress / 100,
              minHeight: 2,
              backgroundColor: Colors.transparent,
              valueColor: const AlwaysStoppedAnimation(AppTheme.primary),
            ),
          ),
      ],
    );
  }

  Widget _buildNativeList() {
    final filtered = _visible;
    if (_loading) {
      return const Center(child: CircularProgressIndicator());
    }
    if (_repos.isEmpty && _catalog.isEmpty) return _empty();
    return RefreshIndicator(
      onRefresh: _refresh,
      color: AppTheme.primary,
      backgroundColor: AppTheme.card,
      child: ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.fromLTRB(12, 8, 12, 24),
        children: [
          TextField(
            onChanged: (v) => setState(() => _query = v),
            decoration: InputDecoration(
              hintText: 'Search extensions',
              prefixIcon: const Icon(Icons.search_rounded,
                  color: AppTheme.textMuted, size: 20),
              filled: true,
              fillColor: AppTheme.card,
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(12),
                borderSide: BorderSide.none,
              ),
            ),
          ),
          if (_categories.isNotEmpty) ...[
            const SizedBox(height: 10),
            SizedBox(
              height: 34,
              child: ListView(
                scrollDirection: Axis.horizontal,
                children: [
                  _categoryChip('', 'All'),
                  for (final c in _categories)
                    _categoryChip(c, _categoryLabel(c)),
                ],
              ),
            ),
          ],
          const SizedBox(height: 8),
          for (final repo in _repos)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 2),
              child: Row(
                children: [
                  const Icon(Icons.public_rounded,
                      color: AppTheme.textMuted, size: 14),
                  const SizedBox(width: 6),
                  Expanded(
                      child: Text(repo,
                          style: const TextStyle(
                              color: AppTheme.textMuted, fontSize: 11))),
                  IconButton(
                    visualDensity: VisualDensity.compact,
                    icon: const Icon(Icons.close_rounded,
                        size: 15, color: AppTheme.textMuted),
                    onPressed: () => _removeRepo(repo),
                  ),
                ],
              ),
            ),
          if (_errors.isNotEmpty) ...[
            const SizedBox(height: 4),
            for (final e in _errors)
              Padding(
                padding: const EdgeInsets.only(bottom: 4),
                child: Text(e,
                    style: const TextStyle(
                        color: AppTheme.warning, fontSize: 11)),
              ),
          ],
          const SizedBox(height: 8),
          if (filtered.isEmpty)
            const Padding(
              padding: EdgeInsets.all(24),
              child: Text('No extensions found',
                  textAlign: TextAlign.center,
                  style: TextStyle(
                      color: AppTheme.textMuted, fontSize: 12)),
            ),
          for (final listing in filtered)
            _ListingCard(
              listing: listing,
              updateFrom: _updateFor(listing),
              installedVersion: _installedVersion(listing),
              installing: _installing,
              onInstall: () async {
                await _install(listing);
              },
              onOpen: () => _openInstalled(listing),
              onDetails: () => _openDetails(listing),
              official: _catalog
                  .any((e) => e.id == listing.manifest.id && e.official),
              rating: _catalog
                  .where((e) => e.id == listing.manifest.id)
                  .map((e) => e.rating)
                  .firstOrNull,
            ),
        ],
      ),
    );
  }

  static String _categoryLabel(String category) =>
      category.isEmpty ? 'All' : category[0].toUpperCase() + category.substring(1);

  Widget _categoryChip(String category, String label) {
    final selected = _selectedCategory == category;
    return Padding(
      padding: const EdgeInsets.only(right: 8),
      child: GestureDetector(
        onTap: () => setState(() => _selectedCategory = category),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 150),
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
          decoration: BoxDecoration(
            color: selected
                ? AppTheme.primary
                : AppTheme.card.withValues(alpha: 0.7),
            borderRadius: BorderRadius.circular(17),
            border: Border.all(
              color: selected
                  ? AppTheme.primary
                  : Colors.white.withValues(alpha: 0.08),
            ),
          ),
          child: Text(label,
              style: TextStyle(
                  color: selected ? Colors.white : AppTheme.textMuted,
                  fontSize: 12,
                  fontWeight:
                      selected ? FontWeight.w700 : FontWeight.w500)),
        ),
      ),
    );
  }

  Widget _empty() {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.storefront_outlined,
                color: AppTheme.textMuted, size: 48),
            const SizedBox(height: 12),
            const Text('No registry repos yet',
                style: TextStyle(
                    color: AppTheme.textDark,
                    fontSize: 16,
                    fontWeight: FontWeight.w700)),
            const SizedBox(height: 6),
            const Text(
              'Add a public GitHub repo that publishes extensions as '
              'releases, or an https link to a manifest.json, then browse '
              'and install from here. Nothing is hardcoded and no server of '
              'ours is involved.',
              textAlign: TextAlign.center,
              style: TextStyle(color: AppTheme.textMuted, fontSize: 12),
            ),
            const SizedBox(height: 16),
            FilledButton.icon(
              onPressed: _addRepo,
              icon: const Icon(Icons.add_rounded, size: 17),
              label: const Text('Add a source'),
              style:
                  FilledButton.styleFrom(backgroundColor: AppTheme.primary),
            ),
          ],
        ),
      ),
    );
  }
}

class _ListingCard extends StatelessWidget {
  const _ListingCard({
    required this.listing,
    required this.updateFrom,
    required this.installing,
    this.installedVersion,
    this.onInstall,
    this.onOpen,
    this.onDetails,
    this.official = false,
    this.rating,
  });

  final RegistryListing listing;

  /// The installed version on this phone (null = not installed).
  final String? installedVersion;

  /// The installed version an update is available from (null = not installed
  /// or up to date).
  final String? updateFrom;
  final bool installing;
  final VoidCallback? onInstall;
  final VoidCallback? onOpen;

  /// Opens the detail page (tapping the card's text area).
  final VoidCallback? onDetails;

  /// Whether the curated catalog marks this extension official, and its
  /// 1-5 editorial rating (null = unrated).
  final bool official;
  final int? rating;

  @override
  Widget build(BuildContext context) {
    final manifest = listing.manifest;
    final isUpdate = updateFrom != null;
    final isInstalled = installedVersion != null;
    return Card(
      color: AppTheme.card.withValues(alpha: 0.9),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(14, 12, 8, 12),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Icon(Icons.extension_rounded,
                color: AppTheme.primary, size: 26),
            const SizedBox(width: 12),
            Expanded(
              child: GestureDetector(
                onTap: onDetails,
                behavior: HitTestBehavior.opaque,
                child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Flexible(
                        child: Text(manifest.name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                                color: AppTheme.textDark,
                                fontSize: 14,
                                fontWeight: FontWeight.w700)),
                      ),
                      if (official) ...[
                        const SizedBox(width: 5),
                        const Icon(Icons.verified_rounded,
                            color: AppTheme.savings, size: 15),
                      ],
                      if (rating != null && rating! > 0) ...[
                        const SizedBox(width: 5),
                        Icon(Icons.star_rounded,
                            color: Colors.amber.shade400, size: 14),
                        Text('$rating',
                            style: const TextStyle(
                                color: AppTheme.textMuted, fontSize: 10.5)),
                      ],
                    ],
                  ),
                  if (manifest.description.isNotEmpty) ...[
                    const SizedBox(height: 3),
                    Text(manifest.description,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                            color: AppTheme.textMuted,
                            fontSize: 12,
                            height: 1.3)),
                  ],
                  const SizedBox(height: 4),
                  Wrap(
                    spacing: 6,
                    runSpacing: 3,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      Text('v${manifest.version}',
                          style: const TextStyle(
                              color: AppTheme.textMuted, fontSize: 11)),
                      if (isInstalled)
                        Container(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 6, vertical: 2),
                          decoration: BoxDecoration(
                            color: AppTheme.savings.withValues(alpha: 0.15),
                            borderRadius: BorderRadius.circular(8),
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              const Icon(Icons.check_circle_rounded,
                                  color: AppTheme.savings, size: 11),
                              const SizedBox(width: 3),
                              Text(
                                isUpdate
                                    ? 'Installed v$installedVersion'
                                    : 'Installed',
                                style: const TextStyle(
                                    color: AppTheme.savings,
                                    fontSize: 10,
                                    fontWeight: FontWeight.w700),
                              ),
                            ],
                          ),
                        ),
                      Text(
                        '${manifest.publisher} · '
                        '${manifest.permissions.length} permission${manifest.permissions.length == 1 ? '' : 's'}',
                        style: const TextStyle(
                            color: AppTheme.textMuted, fontSize: 10.5),
                      ),
                    ],
                  ),
                ],
              ),
              ),
            ),
            const SizedBox(width: 8),
            FilledButton.tonal(
              onPressed: installing
                  ? null
                  : isUpdate
                      ? onInstall
                      : isInstalled
                          ? onOpen
                          : onInstall,
              style: FilledButton.styleFrom(
                backgroundColor: (isUpdate || isInstalled
                        ? AppTheme.savings
                        : AppTheme.primary)
                    .withValues(alpha: 0.15),
                foregroundColor:
                    isUpdate || isInstalled ? AppTheme.savings : AppTheme.primary,
                padding:
                    const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
                textStyle: const TextStyle(
                    fontSize: 12, fontWeight: FontWeight.w700),
              ),
              child: Text(isUpdate
                  ? 'Update'
                  : isInstalled
                      ? 'Open'
                      : 'Install'),
            ),
          ],
        ),
      ),
    );
  }
}
