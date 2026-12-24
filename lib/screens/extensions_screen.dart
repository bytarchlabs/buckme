import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show rootBundle;
import 'package:file_picker/file_picker.dart';

import 'package:buckme_savings/extensions/manager.dart';
import 'package:buckme_savings/extensions/manifest.dart';
import 'package:buckme_savings/extensions/permissions.dart';
import 'package:buckme_savings/extensions/registry.dart';
import 'package:buckme_savings/services/extension_defaults_service.dart';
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

  @override
  void initState() {
    super.initState();
    _reload();
  }

  Future<void> _reload() async {
    await ExtensionManager.instance.reload();
    if (!mounted) return;
    setState(() {
      _extensions = ExtensionManager.instance.installed;
      _loading = false;
    });
  }

  /// Installs from a pasted GitHub repo link or buckme://extension link.
  /// The repo is added to the marketplace and, when it publishes a single
  /// matching extension, the marketplace offers to install it.
  Future<void> _installFromLink() async {
    final controller = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: AppTheme.card,
        title: const Text('Install from link',
            style: TextStyle(fontSize: 17, fontWeight: FontWeight.bold)),
        content: TextField(
          controller: controller,
          autofocus: true,
          decoration: const InputDecoration(
            hintText: 'GitHub repo link or buckme:// link',
            helperText: 'https://github.com/owner/name\n'
                'buckme://extension?repo=owner/name',
            helperMaxLines: 2,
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
          context, 'That is not a GitHub repo link or extension link');
      return;
    }
    await Navigator.pushNamed(context, '/marketplace',
        arguments:
            MarketplaceRequest(repo: parsed.repo, extensionId: parsed.extensionId));
    await _reload();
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
      final error = await ExtensionManager.instance.install(
        sources: sources,
      );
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

  /// Installs from a picked bundle: the user selects the manifest plus the
  /// Dart files (a flat selection), the manager validates and installs.
  Future<void> _install() async {
    if (_installing) return;
    setState(() => _installing = true);
    try {
      final result = await FilePicker.platform.pickFiles(
        allowMultiple: true,
        type: FileType.custom,
        allowedExtensions: ['json', 'dart'],
      );
      if (result == null || result.files.isEmpty) return;
      final sources = <String, String>{};
      for (final f in result.files) {
        final path = f.path;
        if (path == null) continue;
        final content = await _readFile(path);
        if (content == null) continue;
        sources[f.name] = content;
      }
      if (!sources.containsKey('manifest.json')) {
        if (mounted) {
          AppToast.warning(
              context, 'Pick manifest.json together with the Dart files');
        }
        return;
      }
      final error = await ExtensionManager.instance.install(
        sources: sources,
      );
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
    await ExtensionManager.instance.uninstall(ext.manifest.id);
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

  void _details(InstalledExtension ext) {
    final grants = ExtensionManager.instance.grantsForSync(ext.manifest.id);
    final revoked = ext.manifest.permissions
        .where((p) => !grants.allows(p))
        .toSet();
    showModalBottomSheet(
      context: context,
      backgroundColor: AppTheme.card,
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(ext.manifest.name,
                  style: const TextStyle(
                      color: AppTheme.textDark,
                      fontSize: 17,
                      fontWeight: FontWeight.w800)),
              const SizedBox(height: 2),
              Text('v${ext.manifest.version} · ${ext.manifest.publisher}',
                  style:
                      const TextStyle(color: AppTheme.textMuted, fontSize: 11)),
              if (ext.manifest.description.isNotEmpty) ...[
                const SizedBox(height: 8),
                Text(ext.manifest.description,
                    style: const TextStyle(
                        color: AppTheme.textDark, fontSize: 12.5)),
              ],
              if (ext.manifest.contributions.items.isNotEmpty) ...[
                const SizedBox(height: 12),
                const Text('Adds to the app',
                    style: TextStyle(
                        color: AppTheme.textDark,
                        fontSize: 12.5,
                        fontWeight: FontWeight.w700)),
                const SizedBox(height: 4),
                for (final c in ext.manifest.contributions.items)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 2),
                    child: Row(
                      children: [
                        const Icon(Icons.widgets_outlined,
                            color: AppTheme.accent, size: 15),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                              '${c.slot}: ${kContributionSlots[c.slot] ?? ''}',
                              style: const TextStyle(
                                  color: AppTheme.textDark, fontSize: 12)),
                        ),
                      ],
                    ),
                  ),
              ],
              const SizedBox(height: 12),
              const Text('Permissions',
                  style: TextStyle(
                      color: AppTheme.textDark,
                      fontSize: 12.5,
                      fontWeight: FontWeight.w700)),
              const SizedBox(height: 4),
              if (ext.manifest.permissions.isEmpty)
                const Text('None',
                    style: TextStyle(color: AppTheme.textMuted, fontSize: 12))
              else
                for (final p in ext.manifest.permissions)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 2),
                    child: Row(
                      children: [
                        Icon(
                          revoked.contains(p)
                              ? Icons.block_rounded
                              : Icons.verified_user_outlined,
                          color: revoked.contains(p)
                              ? Colors.redAccent
                              : AppTheme.savings,
                          size: 15,
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                            child: Text(
                                revoked.contains(p)
                                    ? '${p.explanation} (revoked)'
                                : p.explanation,
                                style: TextStyle(
                                    color: revoked.contains(p)
                                        ? AppTheme.textMuted
                                        : AppTheme.textDark,
                                    fontSize: 12))),
                        TextButton(
                          onPressed: () async {
                            if (revoked.contains(p)) {
                              await ExtensionManager.instance
                                  .restorePermission(ext.manifest.id, p);
                            } else {
                              await ExtensionManager.instance
                                  .revokePermission(ext.manifest.id, p);
                            }
                            if (ctx.mounted) Navigator.pop(ctx);
                            await _reload();
                          },
                          child: Text(revoked.contains(p) ? 'Restore' : 'Revoke',
                              style: TextStyle(
                                  fontSize: 11.5,
                                  color: revoked.contains(p)
                                      ? AppTheme.savings
                                      : Colors.redAccent)),
                        ),
                      ],
                    ),
                  ),
              const SizedBox(height: 8),
              Text('id: ${ext.manifest.id}',
                  style: const TextStyle(
                      color: AppTheme.textMuted, fontSize: 10.5)),
            ],
          ),
        ),
      ),
    );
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
          IconButton(
            tooltip: 'Install from link',
            onPressed: _installFromLink,
            icon: const Icon(Icons.link_rounded,
                color: AppTheme.textMuted, size: 22),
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
                : ListView.separated(
                    padding: const EdgeInsets.fromLTRB(12, 8, 12, 88),
                    itemCount: _extensions.length,
                    separatorBuilder: (_, __) => const SizedBox(height: 8),
                    itemBuilder: (context, i) {
                      final ext = _extensions[i];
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
