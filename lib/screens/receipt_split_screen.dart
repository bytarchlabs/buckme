import 'dart:async';

import 'package:flutter/material.dart';

import 'package:buckme_savings/data/app_data.dart';
import 'package:buckme_savings/models/receipt_split.dart';
import 'package:buckme_savings/services/friend_service.dart';
import 'package:buckme_savings/services/receipt_store.dart';
import 'package:buckme_savings/theme/app_theme.dart';
import 'package:buckme_savings/widgets/app_toast.dart';

/// Split receipts with friends over the peer data channel: each friend gets
/// their share directly, marks it paid on their phone, and the creator sees
/// who has settled up.
class ReceiptSplitScreen extends StatefulWidget {
  const ReceiptSplitScreen({super.key, this.receipt});

  /// Receipt to start a split from when opened out of the Receipt Box.
  final Receipt? receipt;

  @override
  State<ReceiptSplitScreen> createState() => _ReceiptSplitScreenState();
}

class _ReceiptSplitScreenState extends State<ReceiptSplitScreen> {
  List<ReceiptSplit> _splits = [];
  StreamSubscription<List<ReceiptSplit>>? _sub;
  bool _openedInitial = false;

  @override
  void initState() {
    super.initState();
    _splits = FriendService.instance.splitsNow;
    _sub = FriendService.instance.splitUpdates.listen((list) {
      if (mounted) setState(() => _splits = list);
    });
    if (widget.receipt != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || _openedInitial) return;
        _openedInitial = true;
        _newSplit(prefill: widget.receipt);
      });
    }
  }

  @override
  void dispose() {
    _sub?.cancel();
    super.dispose();
  }

  String get _me => FriendService.instance.peerId ?? AppData.instance.peerId;

  String _money(double v) => '\$${v.toStringAsFixed(2)}';

  Future<void> _newSplit({Receipt? prefill}) async {
    final merchantCtrl = TextEditingController(text: prefill?.merchant ?? '');
    final amountCtrl = TextEditingController(
      text: prefill == null ? '' : prefill.amount.toStringAsFixed(2),
    );
    final noteCtrl = TextEditingController();
    final friends = AppData.instance.friends
        .where((f) => !f.pending && f.peerId.isNotEmpty)
        .toList();
    final selected = <String>{};
    var includeMe = true;
    var error = '';

    int participantCount() => selected.length + (includeMe ? 1 : 0);

    double? perPerson() {
      final total = double.tryParse(
          amountCtrl.text.trim().replaceAll(',', '.'));
      if (total == null || total <= 0 || !total.isFinite) return null;
      final n = participantCount();
      if (n <= 0) return null;
      return ((total * 100).round() ~/ n) / 100;
    }

    final result = await showDialog<
        ({
          String merchant,
          double total,
          String note,
          bool includeMe,
          Set<String> peerIds
        })>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setLocal) {
          final each = perPerson();
          return AlertDialog(
            backgroundColor: AppTheme.card,
            title: Text(
              prefill == null ? 'New receipt split' : 'Split ${prefill.merchant}',
              style: const TextStyle(fontSize: 17, fontWeight: FontWeight.bold),
            ),
            content: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    'Shares go straight to your friends over the peer data '
                    'channel, with no server in the middle.',
                    style: TextStyle(color: AppTheme.textMuted, fontSize: 12),
                  ),
                  const SizedBox(height: 10),
                  TextField(
                    controller: merchantCtrl,
                    textCapitalization: TextCapitalization.words,
                    decoration: const InputDecoration(
                      labelText: 'What was it for?',
                      hintText: 'e.g. Groceries, Dinner',
                    ),
                  ),
                  TextField(
                    controller: amountCtrl,
                    keyboardType: const TextInputType.numberWithOptions(
                        decimal: true),
                    onChanged: (_) => setLocal(() {}),
                    decoration: const InputDecoration(
                      labelText: 'Total',
                      prefixText: '\$ ',
                    ),
                  ),
                  TextField(
                    controller: noteCtrl,
                    textCapitalization: TextCapitalization.sentences,
                    decoration: const InputDecoration(
                      labelText: 'Note (optional)',
                      hintText: 'e.g. Saturday dinner',
                    ),
                  ),
                  const SizedBox(height: 10),
                  SwitchListTile(
                    dense: true,
                    contentPadding: EdgeInsets.zero,
                    activeColor: AppTheme.accent,
                    title: const Text('Include my share',
                        style: TextStyle(
                            color: AppTheme.textDark,
                            fontSize: 13,
                            fontWeight: FontWeight.w600)),
                    subtitle: const Text(
                      'Split between friends and you',
                      style: TextStyle(color: AppTheme.textMuted, fontSize: 10),
                    ),
                    value: includeMe,
                    onChanged: (v) => setLocal(() => includeMe = v),
                  ),
                  const SizedBox(height: 4),
                  Text('Who is splitting? (${selected.length})',
                      style: const TextStyle(
                          color: AppTheme.textMuted, fontSize: 11)),
                  const SizedBox(height: 4),
                  if (friends.isEmpty)
                    const Padding(
                      padding: EdgeInsets.symmetric(vertical: 6),
                      child: Text(
                        'Add friends on the Friends screen first, then come '
                        'back to split a receipt with them.',
                        style:
                            TextStyle(color: AppTheme.textMuted, fontSize: 12),
                      ),
                    )
                  else
                    Wrap(
                      spacing: 6,
                      runSpacing: 4,
                      children: [
                        for (final f in friends)
                          FilterChip(
                            label: Text(
                              f.handle.isNotEmpty
                                  ? f.handle
                                  : (f.name.trim().isEmpty
                                      ? 'Friend'
                                      : f.name.trim()),
                              style: TextStyle(
                                fontSize: 11,
                                color: selected.contains(f.peerId)
                                    ? Colors.white
                                    : AppTheme.textDark,
                              ),
                            ),
                            selected: selected.contains(f.peerId),
                            selectedColor: AppTheme.accent,
                            backgroundColor: AppTheme.bg,
                            checkmarkColor: Colors.white,
                            side: BorderSide.none,
                            visualDensity: VisualDensity.compact,
                            onSelected: (on) => setLocal(() {
                              if (on) {
                                selected.add(f.peerId);
                              } else {
                                selected.remove(f.peerId);
                              }
                              error = '';
                            }),
                          ),
                      ],
                    ),
                  const SizedBox(height: 10),
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: AppTheme.bg,
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Text(
                      each == null
                          ? 'Enter the total to see each share.'
                          : '${participantCount()} people · ${_money(each)} each',
                      style: const TextStyle(
                          color: AppTheme.textDark,
                          fontSize: 12,
                          fontWeight: FontWeight.w600),
                    ),
                  ),
                  if (error.isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.only(top: 8),
                      child: Text(error,
                          style: const TextStyle(
                              color: AppTheme.warning, fontSize: 12)),
                    ),
                ],
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(ctx),
                child: const Text('Cancel'),
              ),
              FilledButton(
                onPressed: () {
                  final merchant = merchantCtrl.text.trim();
                  final total = double.tryParse(
                      amountCtrl.text.trim().replaceAll(',', '.'));
                  if (merchant.isEmpty) {
                    setLocal(() => error = 'Say what the receipt was for');
                    return;
                  }
                  if (total == null || total <= 0 || !total.isFinite) {
                    setLocal(() => error = 'Enter a valid total');
                    return;
                  }
                  if (selected.isEmpty) {
                    setLocal(() => error = 'Pick at least one friend');
                    return;
                  }
                  final n = participantCount();
                  if (n <= 0 || (total * 100).round() ~/ n <= 0) {
                    setLocal(() => error = 'The total is too small to split');
                    return;
                  }
                  Navigator.pop(ctx, (
                    merchant: merchant,
                    total: total,
                    note: noteCtrl.text.trim(),
                    includeMe: includeMe,
                    peerIds: Set<String>.from(selected),
                  ));
                },
                child: const Text('Send split'),
              ),
            ],
          );
        },
      ),
    );
    merchantCtrl.dispose();
    amountCtrl.dispose();
    noteCtrl.dispose();
    if (result == null || !mounted) return;
    final pickedFriends = AppData.instance.friends
        .where((f) => result.peerIds.contains(f.peerId))
        .toList();
    final split = await FriendService.instance.createSplit(
      merchant: result.merchant,
      total: result.total,
      receiptId: prefill?.id ?? '',
      note: result.note,
      includeMe: result.includeMe,
      friends: pickedFriends,
    );
    if (!mounted) return;
    if (split == null) {
      AppToast.warning(context, 'Could not create that split');
      return;
    }
    AppToast.success(
        context, 'Split sent over the data channel · ${_money(split.total)}');
  }

  Future<void> _togglePaid(ReceiptSplit split, String peerId, bool paid) async {
    final ok = await FriendService.instance.markSplitPaid(split.id, peerId, paid);
    if (!mounted) return;
    if (!ok) AppToast.warning(context, 'That split is no longer active');
  }

  Future<void> _removeSplit(ReceiptSplit split) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: AppTheme.card,
        title: const Text('Delete split?',
            style: TextStyle(fontSize: 17, fontWeight: FontWeight.bold)),
        content: Text(
          'Remove the ${_money(split.total)} split at ${split.title} from '
          'everyone\'s phone?',
          style: const TextStyle(color: AppTheme.textMuted, fontSize: 13),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: AppTheme.warning,
              foregroundColor: Colors.white,
            ),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    await FriendService.instance.removeSplit(split.id);
    if (!mounted) return;
    AppToast.info(context, 'Split removed');
  }

  @override
  Widget build(BuildContext context) {
    final me = _me;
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
                const Expanded(
                  child: Text('Split receipts',
                      style: TextStyle(
                          fontSize: 20,
                          fontWeight: FontWeight.bold,
                          color: AppTheme.textDark)),
                ),
                FilledButton.icon(
                  onPressed: () => _newSplit(),
                  style: FilledButton.styleFrom(
                    backgroundColor: AppTheme.primary,
                    foregroundColor: Colors.white,
                    padding: const EdgeInsets.symmetric(horizontal: 12),
                    minimumSize: const Size(0, 36),
                  ),
                  icon: const Icon(Icons.call_split, size: 15),
                  label: const Text('New split',
                      style: TextStyle(fontSize: 12)),
                ),
              ],
            ),
            const SizedBox(height: 4),
            const Text(
              'Split a bill with friends and track who has paid you back. '
              'Shares travel directly over the peer data channel and expire '
              'after 48 hours.',
              style: TextStyle(color: AppTheme.textMuted, fontSize: 11),
            ),
            const SizedBox(height: 14),
            if (_splits.isEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 24),
                child: Column(
                  children: [
                    const Icon(Icons.receipt_long_outlined,
                        color: AppTheme.textMuted, size: 36),
                    const SizedBox(height: 8),
                    const Text(
                      'No receipt splits yet. Split one from the Receipt Box '
                      'or start one here.',
                      textAlign: TextAlign.center,
                      style:
                          TextStyle(color: AppTheme.textMuted, fontSize: 12),
                    ),
                    const SizedBox(height: 12),
                    OutlinedButton.icon(
                      onPressed: () => _newSplit(),
                      icon: const Icon(Icons.call_split, size: 15),
                      label: const Text('New split'),
                    ),
                  ],
                ),
              )
            else
              ..._splits.map((s) => _splitCard(s, me)),
          ],
        ),
      ),
    );
  }

  Widget _splitCard(ReceiptSplit s, String me) {
    final mine = s.createdBy == me;
    final myShare = s.shareFor(me);
    final totalPeople = s.shares.length;
    final ownerShare = s.shareFor(s.createdBy);
    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: AppTheme.card,
        borderRadius: BorderRadius.circular(14),
        border: s.allPaid
            ? Border.all(color: AppTheme.savings.withValues(alpha: 0.5))
            : null,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                width: 36,
                height: 36,
                decoration: BoxDecoration(
                  color: (mine ? AppTheme.accent : AppTheme.savings)
                      .withValues(alpha: 0.14),
                  shape: BoxShape.circle,
                ),
                child: Icon(
                  mine ? Icons.call_split : Icons.request_quote_outlined,
                  color: mine ? AppTheme.accent : AppTheme.savings,
                  size: 19,
                ),
              ),
              const SizedBox(width: 9),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(s.title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                            color: AppTheme.textDark,
                            fontWeight: FontWeight.bold,
                            fontSize: 14)),
                    Text(
                      mine
                          ? 'You paid · $totalPeople people · ${s.leftLabel}'
                          : '${s.createdByName} paid · $totalPeople people · ${s.leftLabel}',
                      style: const TextStyle(
                          color: AppTheme.textMuted, fontSize: 10.5),
                    ),
                  ],
                ),
              ),
              Text(_money(s.total),
                  style: const TextStyle(
                      color: AppTheme.textDark,
                      fontWeight: FontWeight.bold,
                      fontSize: 16)),
            ],
          ),
          if (s.note.isNotEmpty) ...[
            const SizedBox(height: 6),
            Text(s.note,
                style: const TextStyle(color: AppTheme.textMuted, fontSize: 11.5)),
          ],
          const SizedBox(height: 10),
          ClipRRect(
            borderRadius: BorderRadius.circular(4),
            child: LinearProgressIndicator(
              value: s.friendCount == 0
                  ? 0.0
                  : (s.paidCount / s.friendCount).clamp(0.0, 1.0).toDouble(),
              minHeight: 6,
              backgroundColor: AppTheme.bg,
              color: s.allPaid ? AppTheme.savings : AppTheme.accent,
            ),
          ),
          const SizedBox(height: 5),
          if (mine)
            Text(
              '${s.paidCount}/${s.friendCount} friends paid · '
              '${_money(s.paidTotal)} of ${_money(s.friendsTotal)} back'
              '${s.outstandingTotal > 0 ? ' · ${_money(s.outstandingTotal)} still owed' : ''}',
              style: const TextStyle(color: AppTheme.textMuted, fontSize: 11),
            )
          else
            Text(
              '${s.paidCount}/${s.friendCount} friends paid in',
              style: const TextStyle(color: AppTheme.textMuted, fontSize: 11),
            ),
          if (mine) ...[
            const SizedBox(height: 8),
            if (ownerShare != null)
              Padding(
                padding: const EdgeInsets.only(bottom: 2),
                child: Row(
                  children: [
                    const Icon(Icons.person,
                        color: AppTheme.textMuted, size: 15),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Text('Your share',
                          style: const TextStyle(
                              color: AppTheme.textDark, fontSize: 12)),
                    ),
                    Text(_money(ownerShare.amount),
                        style: const TextStyle(
                            color: AppTheme.textMuted,
                            fontSize: 12,
                            fontWeight: FontWeight.w600)),
                  ],
                ),
              ),
            for (final share in s.friendShares)
              CheckboxListTile(
                dense: true,
                contentPadding: EdgeInsets.zero,
                controlAffinity: ListTileControlAffinity.leading,
                activeColor: AppTheme.savings,
                value: share.paid,
                onChanged: s.isLive
                    ? (v) => _togglePaid(s, share.peerId, v == true)
                    : null,
                title: Text(share.name,
                    style: const TextStyle(
                        color: AppTheme.textDark, fontSize: 12.5)),
                subtitle: Text(
                  share.paid
                      ? 'Paid ${_money(share.amount)}'
                      : 'Owes ${_money(share.amount)}',
                  style: TextStyle(
                      color: share.paid
                          ? AppTheme.savings
                          : AppTheme.textMuted,
                      fontSize: 10),
                ),
              ),
            const SizedBox(height: 4),
            Align(
              alignment: Alignment.centerRight,
              child: TextButton.icon(
                style: TextButton.styleFrom(
                    foregroundColor: AppTheme.warning),
                onPressed: () => _removeSplit(s),
                icon: const Icon(Icons.delete_outline, size: 15),
                label: const Text('Delete split',
                    style: TextStyle(fontSize: 11)),
              ),
            ),
          ] else if (myShare != null) ...[
            const SizedBox(height: 10),
            Container(
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: AppTheme.bg,
                borderRadius: BorderRadius.circular(10),
              ),
              child: Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text('Your share: ${_money(myShare.amount)}',
                            style: const TextStyle(
                                color: AppTheme.textDark,
                                fontWeight: FontWeight.w600,
                                fontSize: 13)),
                        Text(
                          myShare.paid
                              ? 'Marked paid — ${s.createdByName} has been told'
                              : 'Still to pay ${s.createdByName}',
                          style: TextStyle(
                              color: myShare.paid
                                  ? AppTheme.savings
                                  : AppTheme.textMuted,
                              fontSize: 10.5),
                        ),
                      ],
                    ),
                  ),
                  FilledButton(
                    style: FilledButton.styleFrom(
                      backgroundColor:
                          myShare.paid ? AppTheme.locked : AppTheme.savings,
                      foregroundColor: Colors.white,
                      padding: const EdgeInsets.symmetric(horizontal: 12),
                      minimumSize: const Size(0, 34),
                    ),
                    onPressed: s.isLive
                        ? () => _togglePaid(s, me, !myShare.paid)
                        : null,
                    child: Text(myShare.paid ? 'Undo' : 'I paid',
                        style: const TextStyle(fontSize: 11.5)),
                  ),
                ],
              ),
            ),
            Align(
              alignment: Alignment.centerRight,
              child: TextButton.icon(
                style: TextButton.styleFrom(
                    foregroundColor: AppTheme.textMuted),
                onPressed: () async {
                  await FriendService.instance.dismissSplit(s.id);
                  if (mounted) AppToast.info(context, 'Split hidden');
                },
                icon: const Icon(Icons.visibility_off_outlined, size: 15),
                label: const Text('Hide', style: TextStyle(fontSize: 11)),
              ),
            ),
          ],
          if (s.allPaid) ...[
            const SizedBox(height: 6),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
              decoration: BoxDecoration(
                color: AppTheme.savings.withValues(alpha: 0.12),
                borderRadius: BorderRadius.circular(9),
              ),
              child: const Row(
                children: [
                  Icon(Icons.check_circle, color: AppTheme.savings, size: 15),
                  SizedBox(width: 6),
                  Expanded(
                    child: Text('Settled — everyone paid their share',
                        style: TextStyle(
                            color: AppTheme.savings,
                            fontSize: 11,
                            fontWeight: FontWeight.w600)),
                  ),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }
}
