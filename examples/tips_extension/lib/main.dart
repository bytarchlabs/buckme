// Tips, the AI tips inbox rebuilt as an extension.
//
// This UI was formerly the app's built-in Tips screen and now lives only
// here, in interpreted Dart, wired to the real tip store through the host's
// `tips` surface: tips are read with `hostTips`, managed with
// `hostMarkTipRead` / `hostRemoveTip` / `hostClearTips`, the daily toggle
// with `hostTipsAutoEnabled` / `hostSetTipsAuto`, and a new tip is written
// by the local model through `hostGenerateTip` (guarded by
// `hostTipsModelReady`).
//
// AppTheme is not bridged, so the app colors are inlined as constants.

import 'package:flutter/material.dart';

import 'ext_api.dart';

void main() {}

Widget build(BuildContext context) => const TipsScreen();

// The app's theme colors (lib/theme/app_theme.dart), inlined. AppTheme is
// not available to extensions.
const Color kPrimary = Color(0xFF9333EA);
const Color kBg = Color(0xFF000000);
const Color kCard = Color(0xFF1A1025);
const Color kTextDark = Color(0xFFF2F2F7);
const Color kTextMuted = Color(0xFF98989D);
const Color kSavings = Color(0xFF34C759);
const Color kWarning = Color(0xFFFF9500);

class TipsScreen extends StatefulWidget {
  const TipsScreen({super.key});

  @override
  State<TipsScreen> createState() => _TipsScreenState();
}

class _TipsScreenState extends State<TipsScreen> {
  List<Map<String, dynamic>> _tips = [];
  bool _modelReady = false;
  bool _readyChecked = false;
  bool _generating = false;
  bool _auto = false;

  @override
  void initState() {
    super.initState();
    _init();
  }

  Future<void> _init() async {
    var ready = false;
    try {
      ready = await hostTipsModelReady;
    } catch (_) {}
    _reload();
    if (!mounted) return;
    setState(() {
      _modelReady = ready;
      _readyChecked = true;
    });
  }

  void _reload() {
    try {
      final tips = hostTips();
      final auto = hostTipsAutoEnabled;
      if (!mounted) return;
      setState(() {
        _tips = tips;
        _auto = auto;
      });
    } catch (_) {}
  }

  void _toast(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _generate() async {
    if (_generating) return;
    setState(() => _generating = true);
    String outcome;
    try {
      outcome = await hostGenerateTip();
    } catch (_) {
      outcome = 'failed';
    }
    if (!mounted) return;
    setState(() => _generating = false);
    _reload();
    switch (outcome) {
      case 'generated':
        _toast('New tip added');
      case 'no_model':
        _toast('Download a chat model first (Chat model in Settings)');
      default:
        _toast('Could not write a tip right now. Try again.');
    }
  }

  Future<void> _clear() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: kCard,
        title: const Text('Clear all tips?',
            style: TextStyle(color: kTextDark, fontSize: 17)),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child:
                const Text('Cancel', style: TextStyle(color: kTextMuted)),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Clear', style: TextStyle(color: kWarning)),
          ),
        ],
      ),
    );
    if (ok != true) return;
    try {
      await hostClearTips();
    } catch (_) {}
    _reload();
  }

  Future<void> _toggleAuto() async {
    try {
      await hostSetTipsAuto(!_auto);
    } catch (_) {}
    _reload();
  }

  String _when(int ts) {
    final dt = DateTime.fromMillisecondsSinceEpoch(ts);
    final diff = DateTime.now().difference(dt);
    if (diff.inMinutes < 1) return 'just now';
    if (diff.inHours < 1) return '${diff.inMinutes}m ago';
    if (diff.inDays < 1) return '${diff.inHours}h ago';
    if (diff.inDays < 7) return '${diff.inDays}d ago';
    const months = [
      'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun',
      'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec',
    ];
    return '${dt.day} ${months[dt.month - 1]}';
  }

  int get _unread => _tips.where((t) => t['read'] != true).length;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: kBg,
      body: SafeArea(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(8, 8, 8, 0),
              child: Row(
                children: [
                  IconButton(
                    onPressed: () => Navigator.pop(context),
                    icon: const Icon(Icons.arrow_back_ios_new,
                        color: kTextDark, size: 20),
                  ),
                  const Text('Tips',
                      style: TextStyle(
                          fontSize: 20,
                          fontWeight: FontWeight.bold,
                          color: kTextDark)),
                  const SizedBox(width: 8),
                  if (_unread > 0)
                    Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 7, vertical: 2),
                      decoration: BoxDecoration(
                        color: kPrimary,
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: Text('$_unread new',
                          style: const TextStyle(
                              color: Colors.white, fontSize: 10)),
                    ),
                  const Spacer(),
                  if (_tips.isNotEmpty)
                    TextButton(
                      onPressed: _clear,
                      child: const Text('Clear',
                          style: TextStyle(color: kTextMuted)),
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
                          _modelReady && !_generating ? _generate : null,
                      icon: _generating
                          ? const SizedBox(
                              width: 14,
                              height: 14,
                              child: CircularProgressIndicator(
                                  strokeWidth: 2, color: Colors.white))
                          : const Icon(Icons.auto_awesome, size: 16),
                      label: Text(_generating ? 'Writing…' : 'Generate a tip'),
                      style: FilledButton.styleFrom(
                        backgroundColor: kPrimary,
                        foregroundColor: Colors.white,
                        minimumSize: const Size(0, 42),
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  InkWell(
                    onTap: _toggleAuto,
                    borderRadius: BorderRadius.circular(12),
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 10, vertical: 8),
                      decoration: BoxDecoration(
                        color: (_auto ? kSavings : kTextMuted)
                            .withValues(alpha: 0.12),
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            _auto
                                ? Icons.notifications_active
                                : Icons.notifications_off,
                            size: 14,
                            color: _auto ? kSavings : kTextMuted,
                          ),
                          const SizedBox(width: 4),
                          Text(_auto ? 'Daily' : 'Off',
                              style: TextStyle(
                                  color: _auto ? kSavings : kTextMuted,
                                  fontSize: 11,
                                  fontWeight: FontWeight.w600)),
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
                  style: TextStyle(color: kWarning, fontSize: 11),
                ),
              ),
            Expanded(
              child: _tips.isEmpty
                  ? Center(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const Icon(Icons.lightbulb_outline,
                              color: kTextMuted, size: 40),
                          const SizedBox(height: 10),
                          Text(
                            _readyChecked && !_modelReady
                                ? 'Tips need a chat model first.'
                                : 'No tips yet. Tap Generate.',
                            style: const TextStyle(
                                color: kTextMuted, fontSize: 13),
                          ),
                        ],
                      ),
                    )
                  : ListView.separated(
                      padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
                      itemCount: _tips.length,
                      separatorBuilder: (_, __) => const SizedBox(height: 8),
                      itemBuilder: (_, i) => _card(_tips[i]),
                    ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _card(Map<String, dynamic> tip) {
    final read = tip['read'] == true;
    final id = tip['id'] as int;
    return InkWell(
      onTap: () async {
        if (read) return;
        try {
          await hostMarkTipRead(id);
        } catch (_) {}
        _reload();
      },
      borderRadius: BorderRadius.circular(14),
      child: Container(
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: kCard,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(
            color: read
                ? Colors.transparent
                : kPrimary.withValues(alpha: 0.5),
          ),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(read ? Icons.lightbulb_outline : Icons.lightbulb,
                    size: 18, color: read ? kTextMuted : kPrimary),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(tip['title'] as String? ?? '',
                      style: TextStyle(
                          color: kTextDark,
                          fontSize: 14,
                          fontWeight: read
                              ? FontWeight.w500
                              : FontWeight.bold)),
                ),
                Text(_when(tip['timestamp'] as int? ?? 0),
                    style: const TextStyle(
                        color: kTextMuted, fontSize: 10)),
                IconButton(
                  tooltip: 'Delete',
                  onPressed: () async {
                    try {
                      await hostRemoveTip(id);
                    } catch (_) {}
                    _reload();
                  },
                  icon: const Icon(Icons.delete_outline,
                      size: 16, color: kTextMuted),
                ),
              ],
            ),
            const SizedBox(height: 4),
            Text(tip['body'] as String? ?? '',
                style: const TextStyle(
                    color: kTextMuted, fontSize: 12.5, height: 1.4)),
            const SizedBox(height: 6),
            Text((tip['category'] as String? ?? '').toUpperCase(),
                style: const TextStyle(
                    color: kPrimary,
                    fontSize: 9,
                    fontWeight: FontWeight.w700,
                    letterSpacing: 0.5)),
          ],
        ),
      ),
    );
  }
}
