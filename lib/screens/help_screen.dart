import 'dart:async';

import 'package:flutter/material.dart';

import 'package:buckme_savings/data/app_data.dart';
import 'package:buckme_savings/models/help_request.dart';
import 'package:buckme_savings/services/friend_service.dart';
import 'package:buckme_savings/theme/app_theme.dart';
import 'package:buckme_savings/widgets/app_toast.dart';

/// Help requests: ask the circle for a ride, a borrowed item, a hand or a
/// recommendation, and whoever can help answers. Requests are shared the
/// same way as errands: directly to friends and through the gossip relay,
/// and they expire after 48 hours.
class HelpScreen extends StatefulWidget {
  const HelpScreen({super.key});

  @override
  State<HelpScreen> createState() => _HelpScreenState();
}

class _HelpScreenState extends State<HelpScreen> {
  List<HelpRequest> _requests = [];
  StreamSubscription<List<HelpRequest>>? _sub;

  @override
  void initState() {
    super.initState();
    _requests = FriendService.instance.helpRequestsNow;
    _sub = FriendService.instance.helpUpdates.listen((list) {
      if (mounted) setState(() => _requests = list);
    });
  }

  @override
  void dispose() {
    _sub?.cancel();
    super.dispose();
  }

  String get _myPeer =>
      FriendService.instance.peerId ?? AppData.instance.peerId;

  Future<void> _post() async {
    var kind = HelpKind.assist;
    final title = TextEditingController();
    final detail = TextEditingController();
    String? error;
    final result = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setLocal) => AlertDialog(
          backgroundColor: AppTheme.card,
          title: const Text('Ask for help',
              style: TextStyle(fontSize: 17, fontWeight: FontWeight.bold)),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'Your friends see this and can offer to help. Requests '
                  'expire after 48 hours.',
                  style: TextStyle(color: AppTheme.textMuted, fontSize: 12),
                ),
                const SizedBox(height: 10),
                Wrap(
                  spacing: 6,
                  children: [
                    for (final k in HelpKind.values)
                      ChoiceChip(
                        label: Text(k == HelpKind.ride
                            ? 'Ride'
                            : k == HelpKind.borrow
                                ? 'Borrow'
                                : k == HelpKind.assist
                                    ? 'A hand'
                                    : 'Recommend'),
                        selected: kind == k,
                        selectedColor: AppTheme.primary,
                        backgroundColor: AppTheme.bg,
                        labelStyle: TextStyle(
                          color: kind == k
                              ? Colors.white
                              : AppTheme.textMuted,
                          fontSize: 12,
                        ),
                        onSelected: (_) => setLocal(() => kind = k),
                      ),
                  ],
                ),
                TextField(
                  controller: title,
                  autofocus: true,
                  maxLength: HelpRequest.maxTitleLength,
                  textCapitalization: TextCapitalization.sentences,
                  decoration: const InputDecoration(
                    labelText: 'What do you need?',
                    hintText: 'e.g. Ride to the airport',
                    counterText: '',
                  ),
                ),
                TextField(
                  controller: detail,
                  maxLength: HelpRequest.maxDetailLength,
                  textCapitalization: TextCapitalization.sentences,
                  decoration: const InputDecoration(
                    labelText: 'Details (optional)',
                    hintText: 'e.g. Friday 6am, two bags',
                    counterText: '',
                  ),
                ),
                if (error != null)
                  Padding(
                    padding: const EdgeInsets.only(top: 4),
                    child: Text(error!,
                        style: const TextStyle(
                            color: AppTheme.warning, fontSize: 12)),
                  ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () {
                if (title.text.trim().isEmpty) {
                  setLocal(() => error = 'Say what you need');
                  return;
                }
                Navigator.pop(ctx, true);
              },
              style: FilledButton.styleFrom(backgroundColor: AppTheme.primary),
              child: const Text('Ask friends'),
            ),
          ],
        ),
      ),
    );
    final t = title.text.trim();
    final d = detail.text.trim();
    title.dispose();
    detail.dispose();
    if (result != true || !mounted) return;
    if (t.isEmpty) return;
    await FriendService.instance.postHelpRequest(
      kind: kind,
      title: t,
      detail: d,
    );
    if (mounted) AppToast.success(context, 'Asked your friends');
  }

  Future<void> _offer(HelpRequest r) async {
    final ok = await FriendService.instance.offerHelp(r.id);
    if (!mounted) return;
    AppToast.success(
        context, ok ? 'You offered to help' : 'Someone already offered');
  }

  Future<void> _markDone(HelpRequest r) async {
    await FriendService.instance.completeHelp(r.id);
    if (mounted) AppToast.success(context, 'Marked done');
  }

  Future<void> _reopen(HelpRequest r) async {
    await FriendService.instance.reopenHelp(r.id);
    if (mounted) AppToast.success(context, 'Back up for grabs');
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
        title: const Text('Help',
            style: TextStyle(
                color: AppTheme.textDark,
                fontSize: 18,
                fontWeight: FontWeight.w800)),
      ),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: _post,
        backgroundColor: AppTheme.primary,
        foregroundColor: Colors.white,
        icon: const Icon(Icons.volunteer_activism_outlined, size: 20),
        label: const Text('Ask for help'),
      ),
      body: SafeArea(
        top: false,
        child: _requests.isEmpty
            ? _empty()
            : ListView.separated(
                padding: const EdgeInsets.fromLTRB(12, 8, 12, 88),
                itemCount: _requests.length,
                separatorBuilder: (_, __) => const SizedBox(height: 8),
                itemBuilder: (context, i) {
                  final r = _requests[i];
                  final mine = r.createdBy == _myPeer;
                  final offeredByMe = r.offeredBy == _myPeer;
                  return _HelpCard(
                    request: r,
                    mine: mine,
                    offeredByMe: offeredByMe,
                    onOffer: r.isOpen && !mine ? () => _offer(r) : null,
                    onDone: (mine || offeredByMe) &&
                            r.status != HelpStatus.done
                        ? () => _markDone(r)
                        : null,
                    onReopen: r.status == HelpStatus.offered && mine
                        ? () => _reopen(r)
                        : null,
                    onRemove: mine
                        ? () => FriendService.instance.removeHelp(r.id)
                        : () => FriendService.instance.dismissHelp(r.id),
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
            const Icon(Icons.volunteer_activism_outlined,
                color: AppTheme.textMuted, size: 48),
            const SizedBox(height: 12),
            const Text('No requests right now',
                style: TextStyle(
                    color: AppTheme.textDark,
                    fontSize: 16,
                    fontWeight: FontWeight.w700)),
            const SizedBox(height: 6),
            const Text(
              'Need a ride, a tool, or a hand with something? Ask here. '
              'Friends can offer to help and you mark it done when they do.',
              textAlign: TextAlign.center,
              style: TextStyle(color: AppTheme.textMuted, fontSize: 12),
            ),
          ],
        ),
      ),
    );
  }
}

class _HelpCard extends StatelessWidget {
  const _HelpCard({
    required this.request,
    required this.mine,
    required this.offeredByMe,
    this.onOffer,
    this.onDone,
    this.onReopen,
    this.onRemove,
  });

  final HelpRequest request;
  final bool mine;
  final bool offeredByMe;
  final VoidCallback? onOffer;
  final VoidCallback? onDone;
  final VoidCallback? onReopen;
  final VoidCallback? onRemove;

  IconData get _icon => switch (request.kind) {
        HelpKind.ride => Icons.directions_car_outlined,
        HelpKind.borrow => Icons.shopping_bag_outlined,
        HelpKind.assist => Icons.front_hand_outlined,
        HelpKind.recommend => Icons.lightbulb_outline,
  };

  @override
  Widget build(BuildContext context) {
    final done = request.status == HelpStatus.done;
    final offered = request.status == HelpStatus.offered;
    return Card(
      color: AppTheme.card.withValues(alpha: done ? 0.5 : 0.9),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(14, 12, 8, 12),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Container(
              width: 42,
              height: 42,
              decoration: BoxDecoration(
                color: (done ? AppTheme.textMuted : AppTheme.primary)
                    .withValues(alpha: 0.15),
                borderRadius: BorderRadius.circular(10),
              ),
              child: Icon(_icon,
                  size: 20,
                  color: done ? AppTheme.textMuted : AppTheme.primary),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          request.title,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                              color: AppTheme.textDark,
                              fontSize: 14,
                              fontWeight: FontWeight.w700,
                              decoration: done
                                  ? TextDecoration.lineThrough
                                  : TextDecoration.none),
                        ),
                      ),
                      if (done)
                        const Padding(
                          padding: EdgeInsets.only(left: 6),
                          child: Icon(Icons.check_circle_outline_rounded,
                              color: AppTheme.savings, size: 16),
                        ),
                    ],
                  ),
                  if (request.detail.isNotEmpty) ...[
                    const SizedBox(height: 3),
                    Text(
                      request.detail,
                      style: const TextStyle(
                          color: AppTheme.textMuted,
                          fontSize: 12.5,
                          height: 1.3),
                    ),
                  ],
                  const SizedBox(height: 5),
                  Text(
                    [
                      '${request.kindLabel} · ${mine ? 'you' : request.createdByName.trim().isEmpty ? 'a friend' : request.createdByName.trim()}',
                      if (offered)
                        mine
                            ? '${request.offeredByName ?? 'A friend'} offered to help'
                            : offeredByMe
                                ? 'You offered to help'
                                : 'Help offered',
                    ].join(' · '),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                        color: AppTheme.textMuted, fontSize: 10.5),
                  ),
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      if (onOffer != null)
                        FilledButton.tonal(
                          onPressed: onOffer,
                          style: FilledButton.styleFrom(
                            backgroundColor:
                                AppTheme.primary.withValues(alpha: 0.15),
                            foregroundColor: AppTheme.primary,
                            padding: const EdgeInsets.symmetric(
                                horizontal: 12, vertical: 4),
                            textStyle: const TextStyle(
                                fontSize: 12, fontWeight: FontWeight.w700),
                          ),
                          child: const Text("I can help"),
                        ),
                      if (onDone != null)
                        FilledButton.tonal(
                          onPressed: onDone,
                          style: FilledButton.styleFrom(
                            backgroundColor:
                                AppTheme.savings.withValues(alpha: 0.15),
                            foregroundColor: AppTheme.savings,
                            padding: const EdgeInsets.symmetric(
                                horizontal: 12, vertical: 4),
                            textStyle: const TextStyle(
                                fontSize: 12, fontWeight: FontWeight.w700),
                          ),
                          child: const Text('Done'),
                        ),
                      if (onReopen != null)
                        TextButton(
                          onPressed: onReopen,
                          style: TextButton.styleFrom(
                              padding: const EdgeInsets.symmetric(
                                  horizontal: 8)),
                          child: const Text('Still need it',
                              style: TextStyle(fontSize: 12)),
                        ),
                      const Spacer(),
                      PopupMenuButton<String>(
                        padding: EdgeInsets.zero,
                        iconSize: 18,
                        color: AppTheme.card,
                        onSelected: (choice) {
                          if (choice == 'remove') onRemove?.call();
                        },
                        itemBuilder: (_) => [
                          PopupMenuItem(
                              value: 'remove',
                              child: Text(mine
                                  ? 'Delete request'
                                  : 'Hide request')),
                        ],
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
