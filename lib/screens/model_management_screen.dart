import 'package:flutter/material.dart';
import 'package:buckme_savings/theme/app_theme.dart';
import 'package:buckme_savings/services/model_manager.dart';
import 'package:buckme_savings/widgets/app_toast.dart';

/// Settings screen to download, inspect, or delete the on-device Cactus
/// models (Needle 3, Mirage, Whistle). Weights are NOT bundled in the APK;
/// each one is fetched on demand from its pinned Cactus release revision.
class ModelManagementScreen extends StatefulWidget {
  const ModelManagementScreen({super.key});

  @override
  State<ModelManagementScreen> createState() => _ModelManagementScreenState();
}

class _ModelManagementScreenState extends State<ModelManagementScreen> {
  final ModelManager _mgr = ModelManager.instance;
  final Map<CactusModel, ModelState> _states = {};
  final Map<CactusModel, double> _progress = {};
  final Map<CactusModel, String?> _errors = {};
  bool _runtimeOk = false;
  bool _loading = true;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _refresh();
  }

  Future<void> _refresh() async {
    _runtimeOk = _mgr.runtimeAvailable;
    for (final m in CactusModel.values) {
      _states[m] = await _mgr.stateOf(m);
      _progress[m] = await _mgr.progressOf(m);
      _errors[m] = await _mgr.errorOf(m);
    }
    if (!mounted) return;
    setState(() => _loading = false);
  }

  Future<void> _download(CactusModel m) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _states[m] = ModelState.downloading;
      _progress[m] = 0;
      _errors[m] = null;
    });
    final ok = await _mgr.ensureModel(m, onProgress: (p) {
      if (!mounted) return;
      setState(() => _progress[m] = p);
    });
    if (!mounted) return;
    setState(() => _busy = false);
    await _refresh();
    if (!mounted) return;
    if (ok) {
      AppToast.success(context, '${m.displayName} downloaded');
    } else {
      AppToast.warning(context,
          '${m.displayName} download failed: ${_errors[m] ?? 'check connection'}');
    }
  }

  Future<void> _delete(CactusModel m) async {
    if (_busy) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: AppTheme.card,
        title: Text('Delete ${m.displayName}?',
            style: const TextStyle(color: AppTheme.textDark, fontSize: 17)),
        content: Text(
            'Frees ~${(m.expectedBytes / 1000000).toStringAsFixed(0)} MB. '
            'Features needing it will prompt to re-download.',
            style: const TextStyle(color: AppTheme.textMuted, fontSize: 13)),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Cancel',
                  style: TextStyle(color: AppTheme.textMuted))),
          TextButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Delete',
                  style: TextStyle(color: AppTheme.warning))),
        ],
      ),
    );
    if (confirmed != true) return;
    setState(() => _busy = true);
    await _mgr.deleteModel(m);
    if (!mounted) return;
    setState(() => _busy = false);
    await _refresh();
    if (!mounted) return;
    AppToast.info(context, '${m.displayName} deleted');
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppTheme.bg,
      body: SafeArea(
        child: Column(
          children: [
            Row(
              children: [
                IconButton(
                  onPressed: () => Navigator.pop(context),
                  icon: const Icon(Icons.arrow_back_ios_new,
                      color: AppTheme.textDark, size: 20),
                ),
                const SizedBox(width: 4),
                const Text('On-device models',
                    style: TextStyle(
                        fontSize: 20,
                        fontWeight: FontWeight.bold,
                        color: AppTheme.textDark)),
                const Spacer(),
                IconButton(
                  onPressed: _loading ? null : _refresh,
                  icon: const Icon(Icons.refresh, color: AppTheme.textMuted),
                ),
              ],
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
              child: Text(
                _runtimeOk
                    ? 'Download only what you need. Each model works fully offline once installed.'
                    : 'The Cactus runtime is not available on this device or ABI; on-device AI is disabled.',
                style: const TextStyle(
                    color: AppTheme.textMuted, fontSize: 12),
              ),
            ),
            if (!_runtimeOk)
              Container(
                margin: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: AppTheme.warning.withValues(alpha: 0.1),
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(
                      color: AppTheme.warning.withValues(alpha: 0.35)),
                ),
                child: const Text(
                  'Unsupported device: the native Cactus engine (arm64) could not be loaded.',
                  style: TextStyle(color: AppTheme.warning, fontSize: 12),
                ),
              ),
            Expanded(
              child: _loading
                  ? const Center(
                      child: CircularProgressIndicator(
                          color: AppTheme.primary))
                  : ListView.separated(
                      padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
                      itemCount: CactusModel.values.length,
                      separatorBuilder: (_, __) => const SizedBox(height: 10),
                      itemBuilder: (_, i) =>
                          _buildCard(context, CactusModel.values[i]),
                    ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildCard(BuildContext context, CactusModel m) {
    final state = _states[m] ?? ModelState.notDownloaded;
    final progress = _progress[m] ?? 0;
    final sizeMb = (m.expectedBytes / 1000000).toStringAsFixed(1);
    final downloading = state == ModelState.downloading;
    final ready = state == ModelState.ready;
    final error = state == ModelState.error;

    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: AppTheme.card,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(
          color: error
              ? AppTheme.warning.withValues(alpha: 0.4)
              : Colors.transparent,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(
                m == CactusModel.needle3
                    ? Icons.psychology_outlined
                    : m == CactusModel.mirage
                        ? Icons.receipt_long_outlined
                        : Icons.mic_none_outlined,
                color: AppTheme.primary,
                size: 22,
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Text(m.displayName,
                    style: const TextStyle(
                        color: AppTheme.textDark,
                        fontSize: 15,
                        fontWeight: FontWeight.w600)),
              ),
              Text(
                ready ? 'Installed · ${sizeMb} MB' : '${sizeMb} MB',
                style: const TextStyle(
                    color: AppTheme.textMuted, fontSize: 11),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            m == CactusModel.needle3
                ? 'Parses your requests and runs the Ask BuckMe intent engine. 35 MB.'
                : m == CactusModel.mirage
                    ? 'Reads receipts offline and extracts amounts, merchants, dates. 32 MB.'
                    : 'Turns speech into text on-device, 7 languages. 17 MB.',
            style: const TextStyle(color: AppTheme.textMuted, fontSize: 12),
          ),
          const SizedBox(height: 10),
          if (downloading) ...[
            LinearProgressIndicator(
              value: progress > 0 ? progress : null,
              color: AppTheme.primary,
              backgroundColor: AppTheme.locked,
            ),
            const SizedBox(height: 6),
            Text(
              progress > 0
                  ? 'Downloading ${(progress * 100).toStringAsFixed(0)}%'
                  : 'Downloading…',
              style: const TextStyle(color: AppTheme.primary, fontSize: 11),
            ),
            const SizedBox(height: 8),
          ],
          if (error && _errors[m] != null) ...[
            Text(
              _errors[m]!,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(color: AppTheme.warning, fontSize: 11),
            ),
            const SizedBox(height: 8),
          ],
          Row(
            children: [
              if (ready) ...[
                const Icon(Icons.check_circle,
                    color: AppTheme.savings, size: 15),
                const SizedBox(width: 6),
                const Text('Ready for offline use',
                    style: TextStyle(color: AppTheme.savings, fontSize: 11)),
              ],
              const Spacer(),
              if (ready)
                TextButton.icon(
                  onPressed: _busy ? null : () => _delete(m),
                  icon: const Icon(Icons.delete_outline,
                      size: 16, color: AppTheme.warning),
                  label: const Text('Delete',
                      style: TextStyle(color: AppTheme.warning, fontSize: 12)),
                )
              else if (!downloading)
                FilledButton.icon(
                  onPressed: (_busy || !_runtimeOk) ? null : () => _download(m),
                  icon: const Icon(Icons.download, size: 16),
                  label: Text(error ? 'Retry download' : 'Download'),
                  style: FilledButton.styleFrom(
                    backgroundColor: AppTheme.primary,
                    foregroundColor: Colors.white,
                    padding: const EdgeInsets.symmetric(horizontal: 12),
                  ),
                ),
            ],
          ),
        ],
      ),
    );
  }
}
