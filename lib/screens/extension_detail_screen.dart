// One extension's detail page: what it is, what it asks for and what it adds.
//
// Shared by the marketplace (a listing, possibly not installed) and the
// installed extensions list, so the same facts are shown in the same order
// wherever the user lands. Actions live in the page: install/update, open,
// and (for installed extensions) enable/disable and uninstall.

import 'package:flutter/material.dart';

import 'package:buckme_savings/extensions/manager.dart';
import 'package:buckme_savings/extensions/manifest.dart';
import 'package:buckme_savings/extensions/permissions.dart';
import 'package:buckme_savings/theme/app_theme.dart';
import 'package:buckme_savings/widgets/app_toast.dart';

class ExtensionDetailScreen extends StatefulWidget {
  const ExtensionDetailScreen({
    super.key,
    required this.manifest,
    this.installedVersion,
    this.updateAvailable = false,
    this.official = false,
    this.rating,
    this.installing = false,
    this.onInstall,
    this.onOpen,
  });

  /// The manifest to describe: the newest listing's, or the installed one.
  final ExtensionManifest manifest;

  /// The version on this phone, or null when not installed.
  final String? installedVersion;

  /// True when the listing is newer than the installed version.
  final bool updateAvailable;

  final bool official;
  final int? rating;
  final bool installing;
  final VoidCallback? onInstall;
  final VoidCallback? onOpen;

  @override
  State<ExtensionDetailScreen> createState() => _ExtensionDetailScreenState();
}

class _ExtensionDetailScreenState extends State<ExtensionDetailScreen> {
  late bool _enabled = _lookupEnabled();
  late String? _installedVersion = widget.installedVersion;

  bool _lookupEnabled() {
    final ext = ExtensionManager.instance.byId(widget.manifest.id);
    return ext?.enabled ?? false;
  }

  /// Keeps the page in step with the manager after an action here.
  void _refresh() {
    final ext = ExtensionManager.instance.byId(widget.manifest.id);
    setState(() {
      _enabled = ext?.enabled ?? false;
      _installedVersion = ext?.manifest.version;
    });
  }

  Future<void> _toggle() async {
    await ExtensionManager.instance
        .setEnabled(widget.manifest.id, !_enabled);
    _refresh();
    if (mounted) {
      AppToast.info(context, _enabled ? 'Extension enabled' : 'Extension disabled');
    }
  }

  Future<void> _uninstall() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: AppTheme.card,
        title: const Text('Uninstall extension?',
            style: TextStyle(fontSize: 17, fontWeight: FontWeight.bold)),
        content: Text(
            '${widget.manifest.name} and its stored data will be removed from '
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
    await ExtensionManager.instance.uninstall(widget.manifest.id);
    if (!mounted) return;
    Navigator.pop(context);
    AppToast.success(context, 'Uninstalled');
  }

  @override
  Widget build(BuildContext context) {
    final manifest = widget.manifest;
    final isInstalled = _installedVersion != null;
    final grants = ExtensionManager.instance.grantsForSync(manifest.id);
    final revoked = manifest.permissions
        .where((p) => isInstalled && !grants.allows(p))
        .toSet();
    return Scaffold(
      backgroundColor: AppTheme.bg,
      appBar: AppBar(
        backgroundColor: AppTheme.bg,
        elevation: 0,
        scrolledUnderElevation: 0,
        foregroundColor: AppTheme.textDark,
        title: const Text('Extension details',
            style: TextStyle(
                color: AppTheme.textDark,
                fontSize: 17,
                fontWeight: FontWeight.w800)),
      ),
      body: SafeArea(
        top: false,
        child: ListView(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
          children: [
            _header(manifest, isInstalled),
            const SizedBox(height: 16),
            if (manifest.description.isNotEmpty) ...[
              Text(manifest.description,
                  style: const TextStyle(
                      color: AppTheme.textDark, fontSize: 13, height: 1.4)),
              const SizedBox(height: 16),
            ],
            _section('Permissions'),
            if (manifest.permissions.isEmpty)
              const _muted('None: it does not touch your data')
            else
              for (final p in manifest.permissions)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 3),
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
                              fontSize: 12),
                        ),
                      ),
                    ],
                  ),
                ),
            const SizedBox(height: 16),
            _section('Adds to the app'),
            if (manifest.contributions.items.isEmpty)
              const _muted('Nothing: it only opens from Extensions')
            else
              for (final c in manifest.contributions.items)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 3),
                  child: Row(
                    children: [
                      const Icon(Icons.widgets_outlined,
                          color: AppTheme.accent, size: 15),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          '${c.slot}: ${kContributionSlots[c.slot] ?? ''}',
                          style: const TextStyle(
                              color: AppTheme.textDark, fontSize: 12),
                        ),
                      ),
                    ],
                  ),
                ),
            const SizedBox(height: 16),
            _section('About'),
            _aboutRow('id', manifest.id),
            _aboutRow('Version', manifest.version),
            if (_installedVersion != null && _installedVersion != manifest.version)
              _aboutRow('Installed', _installedVersion!),
            _aboutRow('Publisher', manifest.publisher),
            _aboutRow('API', 'v${manifest.apiVersion}'),
            const SizedBox(height: 20),
            ..._actions(isInstalled),
          ],
        ),
      ),
    );
  }

  Widget _header(ExtensionManifest manifest, bool isInstalled) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Container(
          width: 56,
          height: 56,
          decoration: BoxDecoration(
            color: AppTheme.primary.withValues(alpha: 0.14),
            borderRadius: BorderRadius.circular(16),
          ),
          child: const Icon(Icons.extension_rounded,
              color: AppTheme.primary, size: 30),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Flexible(
                    child: Text(manifest.name,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                            color: AppTheme.textDark,
                            fontSize: 20,
                            fontWeight: FontWeight.w800)),
                  ),
                  if (widget.official) ...[
                    const SizedBox(width: 5),
                    const Icon(Icons.verified_rounded,
                        color: AppTheme.savings, size: 17),
                  ],
                  if (widget.rating != null && widget.rating! > 0) ...[
                    const SizedBox(width: 6),
                    Icon(Icons.star_rounded,
                        color: Colors.amber.shade400, size: 16),
                    Text('${widget.rating}',
                        style: const TextStyle(
                            color: AppTheme.textMuted, fontSize: 11)),
                  ],
                ],
              ),
              const SizedBox(height: 4),
              Wrap(
                spacing: 6,
                runSpacing: 4,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Text('v${manifest.version} · ${manifest.publisher}',
                      style: const TextStyle(
                          color: AppTheme.textMuted, fontSize: 11.5)),
                  if (isInstalled)
                    _chip(
                      widget.updateAvailable ? 'Update available' : 'Installed',
                      AppTheme.savings,
                    ),
                  if (isInstalled && !_enabled)
                    _chip('Disabled', AppTheme.warning),
                ],
              ),
            ],
          ),
        ),
      ],
    );
  }

  List<Widget> _actions(bool isInstalled) {
    final widgets = <Widget>[];
    if (widget.updateAvailable) {
      widgets.add(FilledButton.icon(
        onPressed: widget.installing ? null : widget.onInstall,
        style: FilledButton.styleFrom(backgroundColor: AppTheme.savings),
        icon: const Icon(Icons.system_update_alt_rounded, size: 17),
        label: Text(widget.installing ? 'Updating…' : 'Update'),
      ));
    } else if (!isInstalled) {
      widgets.add(FilledButton.icon(
        onPressed: widget.installing ? null : widget.onInstall,
        style: FilledButton.styleFrom(backgroundColor: AppTheme.primary),
        icon: const Icon(Icons.download_rounded, size: 17),
        label: Text(widget.installing ? 'Installing…' : 'Install'),
      ));
    } else {
      widgets.add(FilledButton.icon(
        onPressed: _enabled ? widget.onOpen : null,
        style: FilledButton.styleFrom(backgroundColor: AppTheme.primary),
        icon: const Icon(Icons.open_in_new_rounded, size: 17),
        label: const Text('Open'),
      ));
      widgets.add(const SizedBox(height: 8));
      widgets.add(OutlinedButton.icon(
        onPressed: _toggle,
        icon: Icon(
            _enabled
                ? Icons.pause_circle_outline
                : Icons.play_circle_outline,
            size: 17),
        label: Text(_enabled ? 'Disable' : 'Enable'),
      ));
      widgets.add(const SizedBox(height: 8));
      widgets.add(OutlinedButton.icon(
        onPressed: _uninstall,
        style: OutlinedButton.styleFrom(foregroundColor: Colors.redAccent),
        icon: const Icon(Icons.delete_outline_rounded, size: 17),
        label: const Text('Uninstall'),
      ));
    }
    return widgets;
  }

  Widget _section(String title) => Padding(
        padding: const EdgeInsets.only(bottom: 6),
        child: Text(title.toUpperCase(),
            style: const TextStyle(
                color: AppTheme.textMuted,
                fontSize: 10,
                fontWeight: FontWeight.w700,
                letterSpacing: 1.2)),
      );

  Widget _aboutRow(String label, String value) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 3),
        child: Row(
          children: [
            SizedBox(
                width: 90,
                child: Text(label,
                    style: const TextStyle(
                        color: AppTheme.textMuted, fontSize: 12))),
            Expanded(
                child: Text(value,
                    style:
                        const TextStyle(color: AppTheme.textDark, fontSize: 12))),
          ],
        ),
      );

  Widget _chip(String text, Color color) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
        decoration: BoxDecoration(
          color: color.withValues(alpha: 0.15),
          borderRadius: BorderRadius.circular(8),
        ),
        child: Text(text,
            style: TextStyle(
                color: color, fontSize: 10, fontWeight: FontWeight.w700)),
      );
}

class _muted extends StatelessWidget {
  const _muted(this.text);
  final String text;

  @override
  Widget build(BuildContext context) => Text(text,
      style: const TextStyle(color: AppTheme.textMuted, fontSize: 12));
}
