import 'dart:async';

import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;

import 'package:buckme_savings/extensions/manager.dart';
import 'package:buckme_savings/extensions/registry.dart';
import 'package:buckme_savings/theme/app_theme.dart';
import 'package:buckme_savings/widgets/app_toast.dart';

/// The extension marketplace: browse releases from the configured GitHub
/// repos, install or update an extension straight from a release.
class MarketplaceScreen extends StatefulWidget {
  const MarketplaceScreen({super.key});

  @override
  State<MarketplaceScreen> createState() => _MarketplaceScreenState();
}

class _MarketplaceScreenState extends State<MarketplaceScreen> {
  List<RegistryListing> _listings = [];
  List<String> _errors = [];
  List<String> _repos = [];
  bool _loading = true;
  bool _installing = false;
  String _query = '';

  @override
  void initState() {
    super.initState();
    _refresh();
  }

  Future<void> _refresh() async {
    setState(() => _loading = true);
    _repos = await ExtensionRegistry.instance.repos();
    if (_repos.isEmpty) {
      if (!mounted) return;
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
        title: const Text('Add a registry repo',
            style: TextStyle(fontSize: 17, fontWeight: FontWeight.bold)),
        content: TextField(
          controller: controller,
          autofocus: true,
          decoration: const InputDecoration(
            hintText: 'owner/name',
            helperText: 'e.g. alice/buckme-extensions. Public repos only.',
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

  Future<void> _install(RegistryListing listing) async {
    if (_installing) return;
    setState(() => _installing = true);
    try {
      final (sources, integrity) =
          await ExtensionRegistry.instance.downloadBundle(listing);
      final error =
          await ExtensionManager.instance.install(
              sources: sources, integrity: integrity);
      if (!mounted) return;
      if (error != null) {
        AppToast.warning(context, error);
        return;
      }
      AppToast.success(
          context, '${listing.manifest.name} ${listing.manifest.version} installed');
    } catch (_) {
      if (mounted) {
        AppToast.warning(context, 'Could not download that extension');
      }
    } finally {
      if (mounted) setState(() => _installing = false);
    }
  }

  /// Whether an installed extension has a newer release available.
  String? _updateFor(RegistryListing listing) {
    final installed = ExtensionManager.instance.byId(listing.manifest.id);
    if (installed == null) return null;
    final cmp = ExtensionRegistry.compareVersions(
        listing.manifest.version, installed.manifest.version);
    return cmp > 0 ? installed.manifest.version : null;
  }

  @override
  Widget build(BuildContext context) {
    final filtered = _query.isEmpty
        ? _listings
        : _listings
            .where((l) =>
                l.manifest.name.toLowerCase().contains(_query) ||
                l.manifest.description.toLowerCase().contains(_query) ||
                l.manifest.id.toLowerCase().contains(_query))
            .toList();
    return Scaffold(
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
          IconButton(
            tooltip: 'Add a registry repo',
            onPressed: _addRepo,
            icon: const Icon(Icons.add_rounded,
                color: AppTheme.primary, size: 24),
          ),
        ],
      ),
      body: SafeArea(
        top: false,
        child: _loading
            ? const Center(child: CircularProgressIndicator())
            : _repos.isEmpty
                ? _empty()
                : RefreshIndicator(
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
                                            color: AppTheme.textMuted,
                                            fontSize: 11))),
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
                            installing: _installing,
                            onInstall: () => _install(listing),
                          ),
                      ],
                    ),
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
              'releases, then browse and install from here. Nothing is '
              'hardcoded and no server of ours is involved.',
              textAlign: TextAlign.center,
              style: TextStyle(color: AppTheme.textMuted, fontSize: 12),
            ),
            const SizedBox(height: 16),
            FilledButton.icon(
              onPressed: _addRepo,
              icon: const Icon(Icons.add_rounded, size: 17),
              label: const Text('Add a repo'),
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
    this.onInstall,
  });

  final RegistryListing listing;

  /// The installed version an update is available from (null = not installed
  /// or up to date).
  final String? updateFrom;
  final bool installing;
  final VoidCallback? onInstall;

  @override
  Widget build(BuildContext context) {
    final manifest = listing.manifest;
    final isUpdate = updateFrom != null;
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
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Text(manifest.name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                                color: AppTheme.textDark,
                                fontSize: 14,
                                fontWeight: FontWeight.w700)),
                      ),
                      Text('v${manifest.version}',
                          style: const TextStyle(
                              color: AppTheme.textMuted, fontSize: 11)),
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
                  Text(
                    '${manifest.publisher} · '
                    '${manifest.permissions.length} permission${manifest.permissions.length == 1 ? '' : 's'}',
                    style: const TextStyle(
                        color: AppTheme.textMuted, fontSize: 10.5),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 8),
            FilledButton.tonal(
              onPressed: installing ? null : onInstall,
              style: FilledButton.styleFrom(
                backgroundColor: (isUpdate ? AppTheme.savings : AppTheme.primary)
                    .withValues(alpha: 0.15),
                foregroundColor:
                    isUpdate ? AppTheme.savings : AppTheme.primary,
                padding:
                    const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
                textStyle: const TextStyle(
                    fontSize: 12, fontWeight: FontWeight.w700),
              ),
              child: Text(isUpdate ? 'Update' : 'Install'),
            ),
          ],
        ),
      ),
    );
  }
}
