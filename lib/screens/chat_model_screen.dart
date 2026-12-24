import 'package:flutter/material.dart';
import 'package:buckme_savings/theme/app_theme.dart';
import 'package:buckme_savings/services/edge_chat_service.dart';
import 'package:buckme_savings/widgets/app_toast.dart';

/// Settings screen to pick, download and delete an on-device chat LLM.
/// Needle 3 remains the tool-calling model; this model writes the chat answer.
class ChatModelScreen extends StatefulWidget {
  const ChatModelScreen({super.key});

  @override
  State<ChatModelScreen> createState() => _ChatModelScreenState();
}

class _ChatModelScreenState extends State<ChatModelScreen> {
  final EdgeChatService _svc = EdgeChatService.instance;
  final Map<String, bool> _installed = {};
  bool _loading = true;
  String? _busyId;

  @override
  void initState() {
    super.initState();
    _refresh();
  }

  Future<void> _refresh() async {
    await _svc.ensureLoaded();
    await _svc.refreshCatalog(); // fresh from GitHub, no cache
    for (final m in _svc.models) {
      _installed[m.id] = await _svc.isInstalled(m);
    }
    if (!mounted) return;
    setState(() => _loading = false);
  }

  Future<void> _pick(ChatModelOption m) async {
    if (_installed[m.id] != true) return;
    await _svc.select(m.id);
    if (!mounted) return;
    AppToast.success(context, '${m.displayName} selected for chatting');
    setState(() {});
  }

  Future<void> _download(ChatModelOption m) async {
    if (_busyId != null) return;
    setState(() => _busyId = m.id);
    final ok = await _svc.install(
      m,
      onProgress: (_) {
        if (mounted) setState(() {});
      },
    );
    if (!mounted) return;
    setState(() {
      _busyId = null;
      _installed[m.id] = ok;
    });
    if (ok) {
      await _svc.select(m.id);
      if (!mounted) return;
      AppToast.success(context, '${m.displayName} downloaded and selected');
      setState(() {});
    } else {
      AppToast.warning(context, _svc.lastError ?? 'Download failed');
    }
  }

  Future<void> _delete(ChatModelOption m) async {
    if (_busyId != null) return;
    final confirm = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: AppTheme.card,
        title: Text('Delete ${m.displayName}?',
            style: const TextStyle(color: AppTheme.textDark, fontSize: 17)),
        content: Text(
          'Frees about ${m.sizeMb} MB. You can download it again anytime.',
          style: const TextStyle(color: AppTheme.textMuted, fontSize: 13),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel', style: TextStyle(color: AppTheme.textMuted)),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Delete', style: TextStyle(color: AppTheme.warning)),
          ),
        ],
      ),
    );
    if (confirm != true) return;
    setState(() => _busyId = m.id);
    final ok = await _svc.uninstall(m);
    if (!mounted) return;
    setState(() {
      _busyId = null;
      if (ok) _installed[m.id] = false;
    });
    if (ok) {
      AppToast.info(context, '${m.displayName} deleted');
    } else {
      AppToast.warning(context, _svc.lastError ?? 'Delete failed');
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppTheme.bg,
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            Row(
              children: [
                IconButton(
                  onPressed: () => Navigator.pop(context),
                  icon: const Icon(Icons.arrow_back_ios_new,
                      color: AppTheme.textDark, size: 20),
                ),
                const SizedBox(width: 4),
                const Text('Chat model',
                    style: TextStyle(
                        fontSize: 20,
                        fontWeight: FontWeight.bold,
                        color: AppTheme.textDark)),
                const Spacer(),
                if (_svc.catalogSource != null)
                  Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 7, vertical: 4),
                    decoration: BoxDecoration(
                      color: (_svc.catalogSource == 'live'
                              ? AppTheme.savings
                              : AppTheme.warning)
                          .withValues(alpha: 0.15),
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Text(
                      _svc.catalogSource == 'live' ? 'Live' : 'Offline',
                      style: TextStyle(
                        color: _svc.catalogSource == 'live'
                            ? AppTheme.savings
                            : AppTheme.warning,
                        fontSize: 10,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                IconButton(
                  tooltip: 'Refresh catalog',
                  onPressed: _loading ? null : _refresh,
                  icon: const Icon(Icons.refresh,
                      color: AppTheme.textMuted, size: 20),
                ),
              ],
            ),
            const SizedBox(height: 6),
            const Text(
              'Pick a small on-device LLM to write your chat replies. '
              'Needle 3 decides when your data is needed and reads it via tools. '
              'Nothing is bundled — download only what you use. '
              'Downloads continue in the background with a notification.',
              style: TextStyle(color: AppTheme.textMuted, fontSize: 12),
            ),
            const SizedBox(height: 8),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              dense: true,
              activeThumbColor: AppTheme.savings,
              title: const Text('Download a model automatically',
                  style: TextStyle(
                      color: AppTheme.textDark,
                      fontSize: 13,
                      fontWeight: FontWeight.w600)),
              subtitle: const Text(
                'On first run, fetch the small LFM2.5 230M model when none is installed.',
                style: TextStyle(color: AppTheme.textMuted, fontSize: 11),
              ),
              value: !_svc.defaultModelOptOut,
              onChanged: (on) async {
                await _svc.setDefaultModelOptOut(!on);
                if (!mounted) return;
                setState(() {});
              },
            ),
            const SizedBox(height: 8),
            if (_loading)
              const Center(child: CircularProgressIndicator(color: AppTheme.primary))
            else
              for (final m in _svc.models)
                _modelCard(context, m),
            const SizedBox(height: 24),
          ],
        ),
      ),
    );
  }

  Widget _chip(IconData icon, String label) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 4),
      decoration: BoxDecoration(
        color: AppTheme.primary.withValues(alpha: 0.10),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 11, color: AppTheme.primary),
          const SizedBox(width: 4),
          Text(label,
              style: const TextStyle(color: AppTheme.primary, fontSize: 10)),
        ],
      ),
    );
  }

  Widget _modelCard(BuildContext context, ChatModelOption m) {
    final installed = _installed[m.id] ?? false;
    final selected = _svc.selectedId == m.id;
    final busy = _busyId == m.id;
    final progress = _svc.progressOf(m.id);
    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: AppTheme.card,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(
          color: selected ? AppTheme.savings : Colors.transparent,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(
                selected ? Icons.check_circle : Icons.smart_toy_outlined,
                color: selected ? AppTheme.savings : AppTheme.primary,
                size: 20,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  m.displayName,
                  style: const TextStyle(
                      color: AppTheme.textDark,
                      fontSize: 15,
                      fontWeight: FontWeight.w600),
                ),
              ),
              Text('${m.sizeMb} MB',
                  style: const TextStyle(
                      color: AppTheme.textMuted, fontSize: 11)),
            ],
          ),
          const SizedBox(height: 6),
          Text(m.description,
              style: const TextStyle(
                  color: AppTheme.textMuted, fontSize: 12, height: 1.35)),
          const SizedBox(height: 8),
          Wrap(
            spacing: 6,
            runSpacing: 4,
            children: [
              _chip(Icons.tune, m.quantization),
              if (m.ramRequiredMb > 0)
                _chip(Icons.memory, '${m.ramRequiredMb} MB RAM'),
              if (m.spaceRequiredMb > 0)
                _chip(Icons.storage, '${m.spaceRequiredMb} MB free'),
            ],
          ),
          if (m.requirements.isNotEmpty) ...[
            const SizedBox(height: 8),
            Text('Requires: ${m.requirements}',
                style: const TextStyle(
                    color: AppTheme.textMuted, fontSize: 10, height: 1.3)),
          ],
          const SizedBox(height: 10),
          if (busy && !installed) ...[
            LinearProgressIndicator(
              value: progress > 0 ? progress : null,
              color: AppTheme.primary,
              backgroundColor: AppTheme.locked,
            ),
            const SizedBox(height: 6),
            Text(
              progress > 0
                  ? 'Downloading ${(progress * 100).toStringAsFixed(0)}%'
                  : 'Downloading… keep the app open',
              style: const TextStyle(color: AppTheme.primary, fontSize: 11),
            ),
          ],
          Row(
            children: [
              if (installed && selected)
                const Row(
                  children: [
                    Icon(Icons.verified, size: 14, color: AppTheme.savings),
                    SizedBox(width: 4),
                    Text('In use for chat',
                        style: TextStyle(
                            color: AppTheme.savings, fontSize: 11)),
                  ],
                )
              else if (selected)
                const Text('Selected',
                    style: TextStyle(color: AppTheme.textMuted, fontSize: 11)),
              const Spacer(),
              if (!installed)
                FilledButton.icon(
                  onPressed: busy ? null : () => _download(m),
                  icon: const Icon(Icons.download, size: 16),
                  label: const Text('Download'),
                  style: FilledButton.styleFrom(
                    backgroundColor: AppTheme.primary,
                    foregroundColor: Colors.white,
                  ),
                )
              else ...[
                if (!selected)
                  TextButton(
                    onPressed: busy ? null : () => _pick(m),
                    child: const Text('Use for chat'),
                  ),
                IconButton(
                  tooltip: 'Delete model',
                  onPressed: busy ? null : () => _delete(m),
                  icon: const Icon(Icons.delete_outline,
                      size: 18, color: AppTheme.warning),
                ),
              ],
            ],
          ),
        ],
      ),
    );
  }
}
