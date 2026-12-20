import 'package:flutter/material.dart';

import 'package:buckme_savings/services/edge_chat_service.dart';
import 'package:buckme_savings/services/tip_service.dart';
import 'package:buckme_savings/services/tip_store.dart';
import 'package:buckme_savings/theme/app_theme.dart';
import 'package:buckme_savings/widgets/app_toast.dart';

/// Inbox of AI-written savings tips, plus the controls that produce them.
class TipsScreen extends StatefulWidget {
  const TipsScreen({super.key});

  @override
  State<TipsScreen> createState() => _TipsScreenState();
}

class _TipsScreenState extends State<TipsScreen> {
  final TipStore _store = TipStore.instance;
  bool _modelReady = false;
  bool _readyChecked = false;

  @override
  void initState() {
    super.initState();
    _init();
  }

  Future<void> _init() async {
    await _store.ensureLoaded();
    final ready = await EdgeChatService.instance.chatReady;
    if (!mounted) return;
    setState(() {
      _modelReady = ready;
      _readyChecked = true;
    });
  }

  Future<void> _generate() async {
    if (TipService.instance.generating) return;
    final res = await TipService.instance.generateTip(notify: true);
    if (!mounted) return;
    setState(() {});
    switch (res) {
      case TipResult.generated:
        AppToast.success(context, 'New tip added');
      case TipResult.noModel:
        AppToast.warning(context,
            'Download a chat model first (Chat model in Settings)');
      case TipResult.failed:
        AppToast.warning(context, 'Could not write a tip right now. Try again.');
    }
  }

  Future<void> _clear() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: AppTheme.card,
        title: const Text('Clear all tips?',
            style: TextStyle(color: AppTheme.textDark, fontSize: 17)),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel',
                style: TextStyle(color: AppTheme.textMuted)),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Clear', style: TextStyle(color: AppTheme.warning)),
          ),
        ],
      ),
    );
    if (ok == true) await _store.clear();
  }

  String _when(int ts) {
    final dt = DateTime.fromMillisecondsSinceEpoch(ts);
    final diff = DateTime.now().difference(dt);
    if (diff.inMinutes < 1) return 'just now';
    if (diff.inHours < 1) return '${diff.inMinutes}m ago';
    if (diff.inDays < 1) return '${diff.inHours}h ago';
    if (diff.inDays < 7) return '${diff.inDays}d ago';
    final months = ['Jan','Feb','Mar','Apr','May','Jun','Jul','Aug','Sep','Oct','Nov','Dec'];
    return '${dt.day} ${months[dt.month - 1]}';
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppTheme.bg,
      body: SafeArea(
        child: ListenableBuilder(
          listenable: _store,
          builder: (context, _) {
            final tips = _store.tips;
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(8, 8, 8, 0),
                  child: Row(
                    children: [
                      IconButton(
                        onPressed: () => Navigator.pop(context),
                        icon: const Icon(Icons.arrow_back_ios_new,
                            color: AppTheme.textDark, size: 20),
                      ),
                      const Text('Tips',
                          style: TextStyle(
                              fontSize: 20,
                              fontWeight: FontWeight.bold,
                              color: AppTheme.textDark)),
                      const SizedBox(width: 8),
                      if (_store.unreadCount > 0)
                        Container(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 7, vertical: 2),
                          decoration: BoxDecoration(
                            color: AppTheme.primary,
                            borderRadius: BorderRadius.circular(10),
                          ),
                          child: Text('${_store.unreadCount} new',
                              style: const TextStyle(
                                  color: Colors.white, fontSize: 10)),
                        ),
                      const Spacer(),
                      if (tips.isNotEmpty)
                        TextButton(
                          onPressed: _clear,
                          child: const Text('Clear',
                              style: TextStyle(color: AppTheme.textMuted)),
                        ),
                    ],
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
                  child: Row(
                    children: [
                      Expanded(
                        child: FilledButton.icon(
                          onPressed:
                              _modelReady && !TipService.instance.generating
                                  ? _generate
                                  : null,
                          icon: TipService.instance.generating
                              ? const SizedBox(
                                  width: 14,
                                  height: 14,
                                  child: CircularProgressIndicator(
                                      strokeWidth: 2, color: Colors.white))
                              : const Icon(Icons.auto_awesome, size: 16),
                          label: Text(TipService.instance.generating
                              ? 'Writing…'
                              : 'Generate a tip'),
                          style: FilledButton.styleFrom(
                            backgroundColor: AppTheme.primary,
                            foregroundColor: Colors.white,
                            minimumSize: const Size(0, 42),
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      InkWell(
                        onTap: () => _store.setAutoTips(!_store.autoTips),
                        borderRadius: BorderRadius.circular(12),
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 10, vertical: 8),
                          decoration: BoxDecoration(
                            color: (_store.autoTips
                                    ? AppTheme.savings
                                    : AppTheme.textMuted)
                                .withValues(alpha: 0.12),
                            borderRadius: BorderRadius.circular(12),
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(
                                _store.autoTips
                                    ? Icons.notifications_active
                                    : Icons.notifications_off,
                                size: 14,
                                color: _store.autoTips
                                    ? AppTheme.savings
                                    : AppTheme.textMuted,
                              ),
                              const SizedBox(width: 4),
                              Text(
                                _store.autoTips ? 'Daily' : 'Off',
                                style: TextStyle(
                                    color: _store.autoTips
                                        ? AppTheme.savings
                                        : AppTheme.textMuted,
                                    fontSize: 11,
                                    fontWeight: FontWeight.w600),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                if (_readyChecked && !_modelReady)
                  const Padding(
                    padding: EdgeInsets.symmetric(horizontal: 16),
                    child: Text(
                      'Download a chat model to get AI tips (Settings → Chat model).',
                      style: TextStyle(color: AppTheme.warning, fontSize: 11),
                    ),
                  ),
                Expanded(
                  child: tips.isEmpty
                      ? Center(
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              const Icon(Icons.lightbulb_outline,
                                  color: AppTheme.textMuted, size: 40),
                              const SizedBox(height: 10),
                              Text(
                                _readyChecked && !_modelReady
                                    ? 'Tips need a chat model first.'
                                    : 'No tips yet. Tap Generate.',
                                style: const TextStyle(
                                    color: AppTheme.textMuted, fontSize: 13),
                              ),
                            ],
                          ),
                        )
                      : ListView.separated(
                          padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
                          itemCount: tips.length,
                          separatorBuilder: (_, __) =>
                              const SizedBox(height: 8),
                          itemBuilder: (_, i) => _card(tips[i]),
                        ),
                ),
              ],
            );
          },
        ),
      ),
    );
  }

  Widget _card(SavingsTip tip) {
    return InkWell(
      onTap: () => tip.read ? null : _store.markRead(tip.id),
      borderRadius: BorderRadius.circular(14),
      child: Container(
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: AppTheme.card,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(
            color: tip.read ? Colors.transparent : AppTheme.primary.withValues(alpha: 0.5),
          ),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(
                  tip.read ? Icons.lightbulb_outline : Icons.lightbulb,
                  size: 18,
                  color: tip.read ? AppTheme.textMuted : AppTheme.primary,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    tip.title,
                    style: TextStyle(
                      color: AppTheme.textDark,
                      fontSize: 14,
                      fontWeight:
                          tip.read ? FontWeight.w500 : FontWeight.bold,
                    ),
                  ),
                ),
                Text(_when(tip.timestamp),
                    style: const TextStyle(
                        color: AppTheme.textMuted, fontSize: 10)),
                IconButton(
                  tooltip: 'Delete',
                  onPressed: () => _store.remove(tip.id),
                  icon: const Icon(Icons.delete_outline,
                      size: 16, color: AppTheme.textMuted),
                ),
              ],
            ),
            const SizedBox(height: 4),
            Text(tip.body,
                style: const TextStyle(
                    color: AppTheme.textMuted, fontSize: 12.5, height: 1.4)),
            const SizedBox(height: 6),
            Text(tip.category.toUpperCase(),
                style: const TextStyle(
                    color: AppTheme.primary,
                    fontSize: 9,
                    fontWeight: FontWeight.w700,
                    letterSpacing: 0.5)),
          ],
        ),
      ),
    );
  }
}
