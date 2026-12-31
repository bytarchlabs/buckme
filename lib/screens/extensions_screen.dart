import 'dart:convert';

import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show rootBundle;
import 'package:file_picker/file_picker.dart';

import 'package:buckme_savings/extensions/ast_bundle_codec.dart'
    show kAstBundleSourceKey;
import 'package:buckme_savings/extensions/manager.dart';
import 'package:buckme_savings/extensions/manifest.dart';
import 'package:buckme_savings/extensions/permissions.dart';
import 'package:buckme_savings/extensions/registry.dart';
import 'package:buckme_savings/services/extension_defaults_service.dart';
import 'package:buckme_savings/services/extension_task_service.dart';
import 'package:buckme_savings/screens/extension_detail_screen.dart';
import 'package:buckme_savings/screens/marketplace_screen.dart';
import 'package:buckme_savings/theme/app_theme.dart';
import 'package:buckme_savings/widgets/app_toast.dart';

/// Installed extensions: enable/disable, uninstall, and install a new
/// extension from a bundle of Dart files. The extension's UI renders in its
/// own screen once installed (see extension_screen.dart).
class ExtensionsScreen extends StatefulWidget {
  const ExtensionsScreen({super.key, this.embedded = false});

  /// When true the screen lives inside the home tab host: no back button,
  /// and the marketplace pushes onto the root navigator.
  final bool embedded;

  @override
  State<ExtensionsScreen> createState() => _ExtensionsScreenState();
}

class _ExtensionsScreenState extends State<ExtensionsScreen> {
  List<InstalledExtension> _extensions = [];
  bool _loading = true;
  bool _installing = false;
  String _query = '';
  String _filter = 'all';
  final TextEditingController _searchController = TextEditingController();

  /// Installed extensions matching the search box and the status filter.
  List<InstalledExtension> get _visible {
    final q = _query.trim().toLowerCase();
    return _extensions.where((ext) {
      if (_filter == 'enabled' && !ext.enabled) return false;
      if (_filter == 'disabled' && ext.enabled) return false;
      if (q.isEmpty) return true;
      final m = ext.manifest;
      return '${m.name} ${m.id} ${m.description} ${m.publisher}'
          .toLowerCase()
          .contains(q);
    }).toList();
  }

  int _countMatching(bool enabled) =>
      _extensions.where((ext) => ext.enabled == enabled).length;

  @override
  void initState() {
    super.initState();
    ExtensionManager.instance.revision.addListener(_onExtensionsChanged);
    _reload();
  }

  @override
  void dispose() {
    ExtensionManager.instance.revision.removeListener(_onExtensionsChanged);
    _searchController.dispose();
    super.dispose();
  }

  /// Refreshes immediately whenever an extension is installed, updated or
  /// removed from anywhere in the app, including deep links.
  void _onExtensionsChanged() {
    if (!mounted) return;
    setState(() {
      _extensions = ExtensionManager.instance.installed;
      _loading = false;
    });
  }

  Future<void> _reload() async {
    await ExtensionManager.instance.reload();
    if (!mounted) return;
    setState(() {
      _extensions = ExtensionManager.instance.installed;
      _loading = false;
    });
  }

  /// Side-loads from a pasted https manifest/catalog URL, a GitHub repo link
  /// or a buckme://extension link. A direct extension URL installs right
  /// here; a repo link opens the marketplace offer because that repo may
  /// publish several extensions.
  Future<void> _installFromLink() async {
    final controller = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: AppTheme.card,
        title: const Text('Install from URL',
            style: TextStyle(fontSize: 17, fontWeight: FontWeight.bold)),
        content: TextField(
          controller: controller,
          autofocus: true,
          decoration: const InputDecoration(
            hintText: 'https URL, repo link or buckme:// link',
            helperText: 'https://example.com/extensions/manifest.json\n'
                'https://example.com/extensions/index.json\n'
                'https://github.com/owner/name\n'
                'buckme://extension?url=https://example.com/manifest.json',
            helperMaxLines: 4,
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
            child: const Text('Open'),
          ),
        ],
      ),
    );
    final value = controller.text.trim();
    controller.dispose();
    if (ok != true || !mounted || value.isEmpty) return;
    final parsed = ExtensionRegistry.parseInstallLink(value);
    if (parsed == null) {
      AppToast.warning(
          context, 'That is not a GitHub repo, https URL or extension link');
      return;
    }
    if (parsed.url != null) {
      await _installFromUrl(parsed.url!);
      return;
    }
    await Navigator.pushNamed(context, '/marketplace',
        arguments:
            MarketplaceRequest(repo: parsed.source, extensionId: parsed.extensionId));
    await _reload();
  }

  /// Fetches one extension from its https URL (manifest.json or catalog) and
  /// installs it after the user confirms the permissions it asks for.
  Future<void> _installFromUrl(String url) async {
    if (_installing) return;
    setState(() => _installing = true);
    try {
      final listing = await ExtensionRegistry.instance.listingFromUrl(url);
      if (!mounted) return;
      if (listing == null) {
        AppToast.warning(
            context, 'No installable extension was found at that URL');
        return;
      }
      if (!await _confirmInstall(listing.manifest) || !mounted) return;
      final error = await ExtensionTaskService.instance.install(listing);
      if (!mounted) return;
      if (error != null) {
        AppToast.warning(context, error);
        return;
      }
      AppToast.success(context, '${listing.manifest.name} installed');
      await _reload();
    } catch (_) {
      if (mounted) AppToast.warning(context, 'Could not load that URL');
    } finally {
      if (mounted) setState(() => _installing = false);
    }
  }

  /// Shows what an extension asks for and lets the user confirm the install.
  Future<bool> _confirmInstall(ExtensionManifest manifest) async {
    final permissions = manifest.permissions.isEmpty
        ? 'No permissions'
        : 'Permissions: '
            '${manifest.permissions.map((p) => p.explanation).join(', ')}';
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: AppTheme.card,
        title: Text('Install ${manifest.name}?',
            style: const TextStyle(fontSize: 17, fontWeight: FontWeight.bold)),
        content: Text(
          'v${manifest.version} by ${manifest.publisher}\n'
          '${manifest.description}\n\n$permissions',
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
    return ok == true;
  }

  /// Installs the bundled sample extension through the same validated path
  /// as a marketplace install, so the example is reachable without a repo.
  Future<void> _installSample() async {
    if (_installing) return;
    setState(() => _installing = true);
    try {
      const base = 'assets/extensions/sample_weather';
      final sources = <String, String>{
        'manifest.json': await rootBundle.loadString('$base/manifest.json'),
        'lib/main.dart': await rootBundle.loadString('$base/lib/main.dart'),
        'lib/ext_api.dart': await rootBundle.loadString('$base/lib/ext_api.dart'),
      };
      final error = await ExtensionTaskService.instance
          .installSources(sources, 'Extension');
      if (!mounted) return;
      if (error != null) {
        AppToast.warning(context, error);
        return;
      }
      AppToast.success(context, 'Sample extension installed');
      await _reload();
    } catch (_) {
      if (mounted) {
        AppToast.warning(context, 'Could not install the sample extension');
      }
    } finally {
      if (mounted) setState(() => _installing = false);
    }
  }

  /// Installs from picked files on the device: the manifest plus either the
  /// Dart sources or the compiled `bundle.ast`. The manager validates and
  /// installs exactly as it does for a marketplace download.
  Future<void> _install() async {
    if (_installing) return;
    setState(() => _installing = true);
    try {
      final result = await FilePicker.platform.pickFiles(
        allowMultiple: true,
        type: FileType.custom,
        allowedExtensions: ['json', 'dart', 'ast'],
      );
      if (result == null || result.files.isEmpty) return;
      final sources = <String, String>{};
      for (final f in result.files) {
        final path = f.path;
        if (path == null) continue;
        if (f.name.toLowerCase().endsWith('.ast')) {
          final bytes = await File(path).readAsBytes();
          sources[kAstBundleSourceKey] = base64Encode(bytes);
          continue;
        }
        final content = await _readFile(path);
        if (content == null) continue;
        sources[f.name] = content;
      }
      if (!sources.containsKey('manifest.json')) {
        if (mounted) {
          AppToast.warning(
              context, 'Pick manifest.json together with the extension files');
        }
        return;
      }
      _placeEntrypoint(sources);
      final error = await ExtensionTaskService.instance
          .installSources(sources, 'Extension');
      if (!mounted) return;
      if (error != null) {
        AppToast.warning(context, error);
        return;
      }
      AppToast.success(context, 'Extension installed');
      await _reload();
    } catch (_) {
      if (mounted) AppToast.warning(context, 'Could not install that bundle');
    } finally {
      if (mounted) setState(() => _installing = false);
    }
  }

  /// A flat file pick loses the folders, so a picked `main.dart` would not
  /// match an entrypoint of `lib/main.dart`. Move the entrypoint's file to
  /// the path the manifest names.
  void _placeEntrypoint(Map<String, String> sources) {
    final raw = sources['manifest.json'];
    if (raw == null) return;
    final (manifest, _) = ExtensionManifest.parse(raw);
    if (manifest == null) return;
    final entrypoint = manifest.entrypoint;
    if (sources.containsKey(entrypoint)) return;
    final base = entrypoint.split('/').last;
    final content = sources.remove(base);
    if (content != null) sources[entrypoint] = content;
  }

  /// Installs a bundle straight from a folder on the device: the folder's
  /// `manifest.json` plus either `bundle.ast` or its `lib/` Dart sources.
  Future<void> _installFromFolder() async {
    if (_installing) return;
    final picked = await FilePicker.platform.getDirectoryPath();
    if (picked == null || !mounted) return;
    setState(() => _installing = true);
    try {
      final root = Directory(picked);
      final sep = Platform.pathSeparator;
      final manifestFile = File('${root.path}${sep}manifest.json');
      if (!await manifestFile.exists()) {
        if (mounted) {
          AppToast.warning(context, 'That folder has no manifest.json');
        }
        return;
      }
      final sources = <String, String>{
        'manifest.json': await manifestFile.readAsString(),
      };
      final (manifest, _) = ExtensionManifest.parse(sources['manifest.json']!);
      if (manifest == null) {
        if (mounted) {
          AppToast.warning(context, 'That manifest.json is not valid');
        }
        return;
      }
      if (manifest.isAst) {
        final rel = manifest.bundleUrl.isNotEmpty &&
                !manifest.bundleUrl.contains('://')
            ? manifest.bundleUrl
            : kAstBundleSourceKey;
        final astFile = File('${root.path}${rel.replaceAll('/', sep)}');
        if (!await astFile.exists()) {
          if (mounted) {
            AppToast.warning(context, 'The folder has no $rel');
          }
          return;
        }
        sources[kAstBundleSourceKey] =
            base64Encode(await astFile.readAsBytes());
      } else {
        final lib = Directory('${root.path}${sep}lib');
        if (await lib.exists()) {
          await for (final entity in lib.list(recursive: true)) {
            if (entity is! File) continue;
            if (!entity.path.toLowerCase().endsWith('.dart')) continue;
            final rel = entity.path
                .substring(root.path.length + 1)
                .replaceAll('\\', '/');
            if (rel.contains('..')) continue;
            sources[rel] = await entity.readAsString();
          }
        }
        if (!sources.containsKey(manifest.entrypoint)) {
          if (mounted) {
            AppToast.warning(
                context, 'The folder has no ${manifest.entrypoint}');
          }
          return;
        }
      }
      final error = await ExtensionTaskService.instance
          .installSources(sources, manifest.name);
      if (!mounted) return;
      if (error != null) {
        AppToast.warning(context, error);
        return;
      }
      AppToast.success(context, '${manifest.name} installed');
      await _reload();
    } catch (_) {
      if (mounted) AppToast.warning(context, 'Could not install that folder');
    } finally {
      if (mounted) setState(() => _installing = false);
    }
  }

  Future<String?> _readFile(String path) async {
    try {
      return await File(path).readAsString();
    } catch (_) {
      return null;
    }
  }

  Future<void> _toggle(InstalledExtension ext) async {
    await ExtensionManager.instance.setEnabled(
        ext.manifest.id, !ext.enabled);
    await _reload();
  }

  Future<void> _uninstall(InstalledExtension ext) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: AppTheme.card,
        title: const Text('Uninstall extension?',
            style: TextStyle(fontSize: 17, fontWeight: FontWeight.bold)),
        content: Text(
            '${ext.manifest.name} and its stored data will be removed from '
            'this phone.',
            style: const TextStyle(color: AppTheme.textMuted, fontSize: 12.5)),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            style: FilledButton.styleFrom(backgroundColor: Colors.redAccent),
            child: const Text('Uninstall'),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    await ExtensionTaskService.instance
        .uninstall(ext.manifest.id, ext.manifest.name);
    // An explicit uninstall also opts out of the catalog's default install,
    // so it never comes back on its own.
    await ExtensionDefaultsService.instance.optOut(ext.manifest.id);
    await _reload();
    if (mounted) AppToast.success(context, 'Uninstalled');
  }

  Future<void> _open(InstalledExtension ext) async {
    await Navigator.pushNamed(context, '/extension',
        arguments: ext.manifest.id);
    await _reload();
  }

  Future<void> _details(InstalledExtension ext) async {
    await Navigator.push(
      context,
      MaterialPageRoute<void>(
        builder: (_) => ExtensionDetailScreen(
          manifest: ext.manifest,
          installedVersion: ext.manifest.version,
          onOpen: ext.enabled ? () => _open(ext) : null,
        ),
      ),
    );
    await _reload();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppTheme.bg,
      appBar: AppBar(
        backgroundColor: AppTheme.bg,
        elevation: 0,
        scrolledUnderElevation: 0,
        foregroundColor: AppTheme.textDark,
        automaticallyImplyLeading: !widget.embedded,
        title: const Text('Extensions',
            style: TextStyle(
                color: AppTheme.textDark,
                fontSize: 18,
                fontWeight: FontWeight.w800)),
        actions: [
          PopupMenuButton<String>(
            tooltip: 'Side-load an extension',
            icon: const Icon(Icons.link_rounded,
                color: AppTheme.textMuted, size: 22),
            onSelected: (value) {
              if (value == 'url') _installFromLink();
              if (value == 'files') _install();
              if (value == 'folder') _installFromFolder();
            },
            itemBuilder: (_) => const [
              PopupMenuItem(
                value: 'url',
                child: Text('Install from URL'),
              ),
              PopupMenuItem(
                value: 'files',
                child: Text('Install from files'),
              ),
              PopupMenuItem(
                value: 'folder',
                child: Text('Install from folder'),
              ),
            ],
          ),
          IconButton(
            tooltip: 'Marketplace',
            onPressed: () async {
              await Navigator.pushNamed(context, '/marketplace');
              await _reload();
            },
            icon: const Icon(Icons.storefront_outlined,
                color: AppTheme.textMuted, size: 22),
          ),
        ],
      ),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: _installing ? null : _install,
        backgroundColor: AppTheme.primary,
        foregroundColor: Colors.white,
        icon: _installing
            ? const SizedBox(
                width: 18,
                height: 18,
                child: CircularProgressIndicator(
                    strokeWidth: 2, color: Colors.white))
            : const Icon(Icons.add_rounded, size: 20),
        label: const Text('Install'),
      ),
      body: SafeArea(
        top: false,
        child: _loading
            ? const Center(child: CircularProgressIndicator())
            : _extensions.isEmpty
                ? _empty()
                : _buildList(),
      ),
    );
  }

  Widget _buildList() {
    final visible = _visible;
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
          child: TextField(
            controller: _searchController,
            onChanged: (v) => setState(() => _query = v),
            style: const TextStyle(color: AppTheme.textDark, fontSize: 13),
            decoration: InputDecoration(
              hintText: 'Search installed extensions',
              prefixIcon: const Icon(Icons.search_rounded,
                  color: AppTheme.textMuted, size: 20),
              suffixIcon: _query.isEmpty
                  ? null
                  : IconButton(
                      tooltip: 'Clear search',
                      icon: const Icon(Icons.close_rounded,
                          color: AppTheme.textMuted, size: 18),
                      onPressed: () {
                        _searchController.clear();
                        setState(() => _query = '');
                      },
                    ),
              filled: true,
              fillColor: AppTheme.card,
              isDense: true,
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(12),
                borderSide: BorderSide.none,
              ),
            ),
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 10, 12, 0),
          child: SizedBox(
            height: 34,
            child: ListView(
              scrollDirection: Axis.horizontal,
              children: [
                _filterChip('all', 'All (${_extensions.length})'),
                _filterChip(
                    'enabled', 'Enabled (${_countMatching(true)})'),
                _filterChip(
                    'disabled', 'Disabled (${_countMatching(false)})'),
              ],
            ),
          ),
        ),
        Expanded(
          child: visible.isEmpty
              ? Center(
                  child: Padding(
                    padding: const EdgeInsets.all(24),
                    child: Text(
                      'No extensions match your search',
                      textAlign: TextAlign.center,
                      style: const TextStyle(
                          color: AppTheme.textMuted, fontSize: 13),
                    ),
                  ),
                )
              : ListView.separated(
                  padding: const EdgeInsets.fromLTRB(12, 8, 12, 88),
                  itemCount: visible.length,
                  separatorBuilder: (_, __) => const SizedBox(height: 8),
                  itemBuilder: (context, i) {
                    final ext = visible[i];
                    return _ExtensionCard(
                      extension: ext,
                      onToggle: () => _toggle(ext),
                      onUninstall: () => _uninstall(ext),
                      onOpen: ext.enabled ? () => _open(ext) : null,
                      onDetails: () => _details(ext),
                    );
                  },
                ),
        ),
      ],
    );
  }

  Widget _filterChip(String filter, String label) {
    final selected = _filter == filter;
    return Padding(
      padding: const EdgeInsets.only(right: 8),
      child: GestureDetector(
        onTap: () => setState(() => _filter = filter),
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
            const Icon(Icons.extension_outlined,
                color: AppTheme.textMuted, size: 48),
            const SizedBox(height: 12),
            const Text('No extensions yet',
                style: TextStyle(
                    color: AppTheme.textDark,
                    fontSize: 16,
                    fontWeight: FontWeight.w700)),
            const SizedBox(height: 6),
            const Text(
              'Extensions are small Dart apps that run inside BuckMe with '
              'the permissions you approve. Install a bundle from a '
              'developer you trust.',
              textAlign: TextAlign.center,
              style: TextStyle(color: AppTheme.textMuted, fontSize: 12),
            ),
            const SizedBox(height: 16),
            FilledButton.icon(
              onPressed: _installSample,
              icon: const Icon(Icons.download_rounded, size: 17),
              label: const Text('Install the sample extension'),
              style: FilledButton.styleFrom(
                  backgroundColor: AppTheme.primary),
            ),
            const SizedBox(height: 8),
            OutlinedButton.icon(
              onPressed: _installFromLink,
              icon: const Icon(Icons.link_rounded, size: 17),
              label: const Text('Install from a GitHub link'),
            ),
          ],
        ),
      ),
    );
  }
}

class _ExtensionCard extends StatelessWidget {
  const _ExtensionCard({
    required this.extension,
    this.onToggle,
    this.onUninstall,
    this.onOpen,
    this.onDetails,
  });

  final InstalledExtension extension;
  final VoidCallback? onToggle;
  final VoidCallback? onUninstall;
  final VoidCallback? onOpen;
  final VoidCallback? onDetails;

  @override
  Widget build(BuildContext context) {
    final manifest = extension.manifest;
    return Card(
      color: AppTheme.card.withValues(alpha: extension.enabled ? 0.9 : 0.5),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
      child: ListTile(
        onTap: onOpen,
        onLongPress: onDetails,
        leading: Icon(
          Icons.extension_rounded,
          color: extension.enabled ? AppTheme.primary : AppTheme.textMuted,
          size: 26,
        ),
        title: Text(manifest.name,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
                color: AppTheme.textDark.withValues(
                    alpha: extension.enabled ? 1.0 : 0.6),
                fontSize: 14,
                fontWeight: FontWeight.w700)),
        subtitle: Text(
          'v${manifest.version} · ${manifest.permissions.length} '
          'permission${manifest.permissions.length == 1 ? '' : 's'}',
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(color: AppTheme.textMuted, fontSize: 11.5),
        ),
        trailing: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Switch(
              value: extension.enabled,
              activeThumbColor: AppTheme.primary,
              onChanged: (_) => onToggle?.call(),
            ),
            IconButton(
              tooltip: 'Uninstall',
              onPressed: onUninstall,
              icon: const Icon(Icons.delete_outline_rounded,
                  size: 18, color: AppTheme.textMuted),
            ),
          ],
        ),
      ),
    );
  }
}
