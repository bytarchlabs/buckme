import 'package:flutter/material.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:url_launcher/url_launcher.dart';

import 'package:buckme_savings/services/update_service.dart';
import 'package:buckme_savings/theme/app_theme.dart';
import 'package:buckme_savings/widgets/app_toast.dart';

/// In-app release page: shows the installed version, the latest public
/// release and lets the user install it.
class UpdatesScreen extends StatefulWidget {
  const UpdatesScreen({super.key});

  @override
  State<UpdatesScreen> createState() => _UpdatesScreenState();
}

class _UpdatesScreenState extends State<UpdatesScreen> {
  PackageInfo? _info;
  AppUpdate? _update;
  bool _checking = true;
  bool _installing = false;
  double _progress = 0;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _checking = true;
      _error = null;
    });
    final info = await UpdateService.instance.info;
    final update = await UpdateService.instance.checkLatest();
    if (!mounted) return;
    setState(() {
      _info = info;
      _update = update;
      _checking = false;
    });
  }

  Future<void> _install() async {
    final update = _update;
    if (update == null) return;
    setState(() {
      _installing = true;
      _progress = 0;
    });
    try {
      final path = await UpdateService.instance.download(
        update,
        onProgress: (received, total) {
          if (!mounted) return;
          setState(() => _progress = total > 0 ? received / total : 0);
        },
      );
      if (!await UpdateService.instance.canInstall()) {
        if (!mounted) return;
        setState(() => _installing = false);
        AppToast.warning(context, 'Enable "install unknown apps" to update');
        await UpdateService.instance.openInstallSettings();
        return;
      }
      await UpdateService.instance.install(path);
      if (mounted) setState(() => _installing = false);
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _installing = false;
        _error = 'Could not download the update. Check your connection.';
      });
    }
  }

  Future<void> _openReleases() async {
    final uri = Uri.parse(UpdateService.releasesPage);
    if (await canLaunchUrl(uri)) {
      await launchUrl(uri, mode: LaunchMode.externalApplication);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppTheme.bg,
      body: SafeArea(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _buildHeader(),
            Expanded(
              child: _checking
                  ? const Center(child: CircularProgressIndicator(color: AppTheme.primary))
                  : ListView(
                      padding: const EdgeInsets.fromLTRB(16, 16, 16, 32),
                      children: [
                        _buildCurrentCard(),
                        const SizedBox(height: 14),
                        if (_error != null) _buildError(),
                        if (_update == null)
                          _buildUpToDate()
                        else
                          _buildUpdateCard(),
                        const SizedBox(height: 16),
                        OutlinedButton.icon(
                          onPressed: _openReleases,
                          icon: const Icon(Icons.open_in_new, size: 18),
                          label: const Text('View all releases on GitHub'),
                          style: OutlinedButton.styleFrom(
                            foregroundColor: AppTheme.primary,
                            side: const BorderSide(color: Color(0x33FFFFFF)),
                            padding: const EdgeInsets.symmetric(vertical: 13),
                            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                          ),
                        ),
                      ],
                    ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildHeader() {
    return Container(
      padding: const EdgeInsets.fromLTRB(4, 6, 12, 12),
      decoration: const BoxDecoration(
        color: AppTheme.bg,
        border: Border(bottom: BorderSide(color: Color(0x14FFFFFF))),
      ),
      child: Row(
        children: [
          IconButton(
            onPressed: () => Navigator.pop(context),
            tooltip: 'Back',
            icon: const Icon(Icons.arrow_back_ios_new, color: AppTheme.textDark, size: 20),
          ),
          const SizedBox(width: 2),
          const Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('Software updates',
                    style: TextStyle(fontSize: 20, fontWeight: FontWeight.bold, color: AppTheme.textDark)),
                Text('BuckMe releases', style: TextStyle(fontSize: 12, color: AppTheme.textMuted)),
              ],
            ),
          ),
          IconButton(
            onPressed: _checking ? null : _load,
            tooltip: 'Check again',
            icon: const Icon(Icons.refresh, color: AppTheme.textDark),
          ),
        ],
      ),
    );
  }

  Widget _buildCurrentCard() {
    return _card(
      icon: Icons.phone_android,
      color: AppTheme.primary,
      title: 'Installed version',
      subtitle: 'v${_info?.version ?? '—'}  ·  build ${_info?.buildNumber ?? '—'}',
    );
  }

  Widget _buildUpToDate() {
    return _card(
      icon: Icons.check_circle_outline,
      color: AppTheme.savings,
      title: 'You are up to date',
      subtitle: 'No newer public release is available right now.',
    );
  }

  Widget _buildError() {
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Text(_error!, style: const TextStyle(color: Colors.redAccent, fontSize: 13)),
    );
  }

  Widget _buildUpdateCard() {
    final update = _update!;
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: AppTheme.card,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: AppTheme.savings.withValues(alpha: 0.35)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                width: 42,
                height: 42,
                decoration: BoxDecoration(
                  color: AppTheme.savings.withValues(alpha: 0.14),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: const Icon(Icons.system_update, color: AppTheme.savings, size: 22),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('Update ${update.version} available',
                        style: const TextStyle(
                            color: AppTheme.textDark, fontSize: 16, fontWeight: FontWeight.bold)),
                    Text(update.tag,
                        style: const TextStyle(color: AppTheme.textMuted, fontSize: 12)),
                  ],
                ),
              ),
            ],
          ),
          if (update.notes != null && update.notes!.trim().isNotEmpty) ...[
            const SizedBox(height: 14),
            Text(
              update.notes!.trim(),
              maxLines: 6,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(color: AppTheme.textMuted, fontSize: 12, height: 1.5),
            ),
          ],
          if (_installing) ...[
            const SizedBox(height: 16),
            LinearProgressIndicator(
              value: _progress > 0 ? _progress : null,
              color: AppTheme.savings,
              backgroundColor: Colors.white12,
              minHeight: 6,
              borderRadius: BorderRadius.circular(4),
            ),
            const SizedBox(height: 6),
            Text('${(_progress * 100).round()}%',
                style: const TextStyle(color: AppTheme.textMuted, fontSize: 11)),
          ],
          const SizedBox(height: 16),
          SizedBox(
            width: double.infinity,
            child: ElevatedButton.icon(
              onPressed: _installing ? null : _install,
              icon: _installing
                  ? const SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
                    )
                  : const Icon(Icons.download, size: 19),
              label: Text(_installing ? 'Downloading…' : 'Download & install'),
              style: ElevatedButton.styleFrom(
                backgroundColor: AppTheme.savings,
                foregroundColor: Colors.black,
                disabledBackgroundColor: AppTheme.savings.withValues(alpha: 0.4),
                padding: const EdgeInsets.symmetric(vertical: 13),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _card({
    required IconData icon,
    required Color color,
    required String title,
    required String subtitle,
  }) {
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: AppTheme.card,
        borderRadius: BorderRadius.circular(14),
      ),
      child: Row(
        children: [
          Container(
            width: 38,
            height: 38,
            decoration: BoxDecoration(
              color: color.withValues(alpha: 0.14),
              borderRadius: BorderRadius.circular(10),
            ),
            child: Icon(icon, color: color, size: 20),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(title,
                    style: const TextStyle(
                        color: AppTheme.textDark, fontWeight: FontWeight.bold, fontSize: 14)),
                const SizedBox(height: 2),
                Text(subtitle,
                    style: const TextStyle(color: AppTheme.textMuted, fontSize: 12)),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
