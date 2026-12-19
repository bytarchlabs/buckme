import 'package:flutter/material.dart';
import 'package:buckme_savings/theme/app_theme.dart';
import 'package:buckme_savings/services/edge_chat_service.dart';
import 'package:buckme_savings/widgets/app_toast.dart';

/// Bottom sheet to pick / download / delete the local chat model directly
/// from the chat screen (no need to visit Settings).
class ChatModelPickerSheet extends StatefulWidget {
  const ChatModelPickerSheet({super.key});

  @override
  State<ChatModelPickerSheet> createState() => _ChatModelPickerSheetState();
}

class _ChatModelPickerSheetState extends State<ChatModelPickerSheet> {
  final _svc = EdgeChatService.instance;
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
    await _svc.refreshCatalog();
    for (final m in _svc.models) {
      _installed[m.id] = await _svc.isInstalled(m);
    }
    if (!mounted) return;
    setState(() => _loading = false);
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
      if (ok) _installed[m.id] = true;
    });
    if (ok) {
      await _svc.select(m.id);
      if (!mounted) return;
      AppToast.success(context, '${m.displayName} ready — you can leave the app while it downloads next time');
      setState(() {});
    } else {
      AppToast.warning(context, _svc.lastError ?? 'Download failed');
    }
  }

  Future<void> _use(ChatModelOption m) async {
    await _svc.select(m.id);
    if (!mounted) return;
    AppToast.success(context, 'Using ${m.displayName} for chat');
    Navigator.pop(context, true);
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      height: MediaQuery.of(context).size.height * 0.72,
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
      decoration: const BoxDecoration(
        color: AppTheme.bg,
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      child: Column(
        children: [
          Container(width: 40, height: 4,
              decoration: BoxDecoration(
                  color: AppTheme.locked, borderRadius: BorderRadius.circular(2))),
          const SizedBox(height: 10),
          Row(
            children: [
              const Icon(Icons.smart_toy_outlined, color: AppTheme.primary),
              const SizedBox(width: 10),
              const Expanded(
                child: Text('Chat model',
                    style: TextStyle(
                        color: AppTheme.textDark,
                        fontSize: 17,
                        fontWeight: FontWeight.bold)),
              ),
              if (_svc.catalogSource != null)
                Text(_svc.catalogSource == 'live' ? 'LIVE' : 'OFFLINE',
                    style: TextStyle(
                        color: _svc.catalogSource == 'live'
                            ? AppTheme.savings
                            : AppTheme.warning,
                        fontSize: 10,
                        fontWeight: FontWeight.w700)),
              IconButton(
                onPressed: _loading ? null : _refresh,
                icon: const Icon(Icons.refresh, color: AppTheme.textMuted),
              ),
              IconButton(
                onPressed: () => Navigator.pop(context, false),
                icon: const Icon(Icons.close, color: AppTheme.textMuted),
              ),
            ],
          ),
          const Text(
            'Needle 3 still reads your data when needed. This model writes the reply.',
            style: TextStyle(color: AppTheme.textMuted, fontSize: 11),
          ),
          const SizedBox(height: 10),
          Expanded(
            child: _loading
                ? const Center(
                    child: CircularProgressIndicator(color: AppTheme.primary))
                : ListView.separated(
                    itemCount: _svc.models.length,
                    separatorBuilder: (_, __) => const SizedBox(height: 8),
                    itemBuilder: (_, i) => _card(_svc.models[i]),
                  ),
          ),
        ],
      ),
    );
  }

  Widget _card(ChatModelOption m) {
    final installed = _installed[m.id] ?? false;
    final selected = _svc.selectedId == m.id;
    final busy = _busyId == m.id;
    final progress = _svc.progressOf(m.id);
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: AppTheme.card,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
            color: selected ? AppTheme.savings : Colors.transparent),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(
                selected ? Icons.check_circle : Icons.circle_outlined,
                size: 18,
                color: selected ? AppTheme.savings : AppTheme.textMuted,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(m.displayName,
                    style: const TextStyle(
                        color: AppTheme.textDark,
                        fontSize: 14,
                        fontWeight: FontWeight.w600)),
              ),
              Text('${m.sizeMb} MB',
                  style: const TextStyle(
                      color: AppTheme.textMuted, fontSize: 11)),
            ],
          ),
          const SizedBox(height: 4),
          Text(m.quantization,
              style: const TextStyle(color: AppTheme.primary, fontSize: 10)),
          const SizedBox(height: 6),
          Row(
            children: [
              if (busy && !installed) ...[
                SizedBox(
                  width: 140,
                  child: LinearProgressIndicator(
                    value: progress > 0 ? progress : null,
                    color: AppTheme.primary,
                    backgroundColor: AppTheme.locked,
                  ),
                ),
                const SizedBox(width: 8),
                Text(
                  progress > 0
                      ? '${(progress * 100).toStringAsFixed(0)}%'
                      : 'Downloading in background…',
                  style: const TextStyle(
                      color: AppTheme.primary, fontSize: 10),
                ),
              ] else if (!installed) ...[
                FilledButton.icon(
                  onPressed: () => _download(m),
                  icon: const Icon(Icons.download, size: 15),
                  label: const Text('Download'),
                  style: FilledButton.styleFrom(
                    backgroundColor: AppTheme.primary,
                    foregroundColor: Colors.white,
                    minimumSize: const Size(0, 34),
                  ),
                ),
              ] else ...[
                if (selected)
                  const Text('In use',
                      style: TextStyle(
                          color: AppTheme.savings,
                          fontSize: 12,
                          fontWeight: FontWeight.w600))
                else
                  TextButton(
                    onPressed: () => _use(m),
                    child: const Text('Use this model'),
                  ),
                const Spacer(),
                IconButton(
                  tooltip: 'Delete',
                  onPressed: () async {
                    final ok = await _svc.uninstall(m);
                    if (!mounted) return;
                    setState(() => _installed[m.id] = !ok);
                    if (ok) AppToast.info(context, '${m.displayName} deleted');
                  },
                  icon: const Icon(Icons.delete_outline,
                      size: 17, color: AppTheme.warning),
                ),
              ],
            ],
          ),
        ],
      ),
    );
  }
}
