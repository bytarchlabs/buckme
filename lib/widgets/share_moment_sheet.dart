import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import 'package:share_plus/share_plus.dart';

import 'package:buckme_savings/data/app_data.dart';
import 'package:buckme_savings/models/feed.dart';
import 'package:buckme_savings/models/social.dart';
import 'package:buckme_savings/services/friend_service.dart';
import 'package:buckme_savings/theme/app_theme.dart';
import 'package:buckme_savings/widgets/app_toast.dart';
import 'package:buckme_savings/widgets/location_preview.dart';

/// Plain-text version of a moment for sharing outside the app or in a chat.
///
/// Stories and posts share a deep link (buckme://post or buckme://story) so
/// whoever has BuckMe can open the item itself instead of reading a place
/// and coordinates.
String shareMomentText(FeedMoment moment) {
  final title = moment.title.trim();
  final body = moment.body.trim();
  final bits = <String>[
    if (title.isNotEmpty) title,
    if (body.isNotEmpty && body != title) body,
  ];
  final link = shareMomentLink(moment);
  if (link == null) {
    if (moment.place.trim().isNotEmpty) bits.add(moment.place.trim());
    return bits.join('\n');
  }
  final author = moment.authorLabel.trim();
  return [
    if (author.isNotEmpty && !moment.mine) '$author on BuckMe',
    if (bits.isNotEmpty) bits.join('\n'),
    'Open in BuckMe: $link',
  ].join('\n');
}

/// The deep link for a moment, or null when it has none (a post that isn't
/// stored on this phone yet, or other kinds of moments).
String? shareMomentLink(FeedMoment moment) {
  if (moment.kind == FeedKind.post && moment.postId.trim().isNotEmpty) {
    return 'buckme://post?id=${Uri.encodeComponent(moment.postId.trim())}';
  }
  if (moment.kind == FeedKind.story && moment.storyId.trim().isNotEmpty) {
    return 'buckme://story?id=${Uri.encodeComponent(moment.storyId.trim())}';
  }
  return null;
}

/// Share sheet: send a moment to a friend privately, use the system share
/// sheet, or copy its text.
Future<void> showShareMomentSheet(BuildContext context, FeedMoment moment) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    backgroundColor: Colors.transparent,
    builder: (_) => _ShareMomentSheet(moment: moment),
  );
}

class _ShareMomentSheet extends StatefulWidget {
  const _ShareMomentSheet({required this.moment});

  final FeedMoment moment;

  @override
  State<_ShareMomentSheet> createState() => _ShareMomentSheetState();
}

class _ShareMomentSheetState extends State<_ShareMomentSheet> {
  String? _sendingTo;

  Future<void> _sendToFriend(Friend friend) async {
    if (_sendingTo != null) return;
    setState(() => _sendingTo = friend.peerId);
    final text = shareMomentText(widget.moment);
    final ok = await FriendService.instance.sendMessage(friend.peerId, text);
    if (!mounted) return;
    setState(() => _sendingTo = null);
    final label = friend.displayName;
    if (ok) {
      AppToast.success(context, 'Sent to $label');
    } else {
      AppToast.info(context, 'Queued for $label · sends when they connect');
    }
    Navigator.pop(context);
  }

  Future<void> _systemShare() async {
    final text = shareMomentText(widget.moment);
    final subject = widget.moment.kind == FeedKind.post
        ? (widget.moment.mine ? 'My BuckMe post' : 'BuckMe post')
        : (widget.moment.mine ? 'My BuckMe moment' : 'BuckMe moment');
    try {
      await SharePlus.instance.share(ShareParams(text: text, subject: subject));
    } catch (_) {
      if (mounted) AppToast.info(context, 'Sharing is not available');
    }
  }

  Future<void> _copy() async {
    final text = shareMomentText(widget.moment);
    await Clipboard.setData(ClipboardData(text: text));
    if (!mounted) return;
    AppToast.success(context, 'Copied to clipboard');
  }

  Future<void> _copyLink() async {
    final link = shareMomentLink(widget.moment);
    if (link == null) return;
    await Clipboard.setData(ClipboardData(text: link));
    if (!mounted) return;
    AppToast.success(context, 'Link copied');
  }

  @override
  Widget build(BuildContext context) {
    final data = context.watch<AppData>();
    final friends = data.friends.where((f) => f.peerId.trim().isNotEmpty).toList();
    final bottom = MediaQuery.of(context).padding.bottom;
    final maxHeight = MediaQuery.of(context).size.height * 0.85;
    final preview = shareMomentText(widget.moment);
    return Container(
      constraints: BoxConstraints(maxHeight: maxHeight),
      decoration: const BoxDecoration(
        color: AppTheme.bg,
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      child: SafeArea(
        top: false,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Center(
                    child: Container(
                      width: 40,
                      height: 4,
                      decoration: BoxDecoration(
                        color: AppTheme.locked,
                        borderRadius: BorderRadius.circular(2),
                      ),
                    ),
                  ),
                  const SizedBox(height: 12),
                  const Row(
                    children: [
                      Icon(Icons.send_rounded, color: AppTheme.primary, size: 20),
                      SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          'Share moment',
                          style: TextStyle(
                            color: AppTheme.textDark,
                            fontSize: 16,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  if (widget.moment.hasCoords) ...[
                    Row(
                      children: [
                        LocationPreview(
                          lat: widget.moment.lat!,
                          lng: widget.moment.lng!,
                          size: 64,
                          onTap: () {
                            final nav = Navigator.of(context);
                            final lat = widget.moment.lat!;
                            final lng = widget.moment.lng!;
                            nav.pop();
                            nav.pushNamed('/atm', arguments: (lat: lat, lng: lng));
                          },
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                widget.moment.place.trim().isEmpty
                                    ? 'Location'
                                    : widget.moment.place.trim(),
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  color: AppTheme.textDark,
                                  fontSize: 12.5,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                              const SizedBox(height: 2),
                              Text(
                                '${widget.moment.lat!.toStringAsFixed(4)}, '
                                '${widget.moment.lng!.toStringAsFixed(4)}',
                                style: const TextStyle(
                                  color: AppTheme.textMuted,
                                  fontSize: 10.5,
                                ),
                              ),
                              const SizedBox(height: 2),
                              const Text(
                                'Tap the map to open the spot',
                                style: TextStyle(
                                  color: AppTheme.primary,
                                  fontSize: 10.5,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 10),
                  ],
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: AppTheme.card,
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: Text(
                      preview,
                      maxLines: 3,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        color: AppTheme.textMuted,
                        fontSize: 11.5,
                        height: 1.35,
                      ),
                    ),
                  ),
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      Expanded(
                        child: OutlinedButton.icon(
                          onPressed: _systemShare,
                          icon: const Icon(Icons.ios_share, size: 16),
                          label: const Text('Share via…'),
                          style: OutlinedButton.styleFrom(
                            foregroundColor: AppTheme.textDark,
                            side: const BorderSide(color: AppTheme.locked),
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: OutlinedButton.icon(
                          onPressed: shareMomentLink(widget.moment) == null
                              ? null
                              : _copyLink,
                          icon: const Icon(Icons.link, size: 16),
                          label: const Text('Copy link'),
                          style: OutlinedButton.styleFrom(
                            foregroundColor: AppTheme.textDark,
                            side: const BorderSide(color: AppTheme.locked),
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: OutlinedButton.icon(
                          onPressed: _copy,
                          icon: const Icon(Icons.copy_all_outlined, size: 16),
                          label: const Text('Copy'),
                          style: OutlinedButton.styleFrom(
                            foregroundColor: AppTheme.textDark,
                            side: const BorderSide(color: AppTheme.locked),
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 14),
                  const Text(
                    'Send privately to a friend',
                    style: TextStyle(
                      color: AppTheme.textDark,
                      fontSize: 13,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 6),
            if (friends.isEmpty)
              Padding(
                padding: EdgeInsets.fromLTRB(16, 8, 16, 16 + bottom),
                child: Column(
                  children: [
                    const Text(
                      'Add a friend to send this in a private chat.',
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        color: AppTheme.textMuted,
                        fontSize: 12,
                      ),
                    ),
                    const SizedBox(height: 10),
                    FilledButton.icon(
                      onPressed: () {
                        final nav = Navigator.of(context);
                        nav.pop();
                        nav.pushNamed('/extensions');
                      },
                      icon: const Icon(Icons.person_add_alt_1, size: 17),
                      label: const Text('Find friends'),
                      style: FilledButton.styleFrom(
                        backgroundColor: AppTheme.primary,
                      ),
                    ),
                  ],
                ),
              )
            else
              Flexible(
                child: ListView.builder(
                  shrinkWrap: true,
                  padding: EdgeInsets.fromLTRB(8, 0, 8, 12 + bottom),
                  itemCount: friends.length,
                  itemBuilder: (context, i) {
                    final f = friends[i];
                    final busy = _sendingTo == f.peerId;
                    return ListTile(
                      dense: true,
                      leading: CircleAvatar(
                        radius: 18,
                        backgroundColor: AppTheme.primary.withValues(alpha: 0.2),
                        child: Text(
                          _initial(f),
                          style: const TextStyle(
                            color: AppTheme.accent,
                            fontWeight: FontWeight.w800,
                            fontSize: 13,
                          ),
                        ),
                      ),
                      title: Text(
                        f.fullLabel,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          color: AppTheme.textDark,
                          fontSize: 13.5,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      subtitle: f.pending
                          ? const Text(
                              'Pending',
                              style: TextStyle(
                                color: AppTheme.warning,
                                fontSize: 10.5,
                              ),
                            )
                          : null,
                      trailing: busy
                          ? const SizedBox(
                              width: 18,
                              height: 18,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          : const Icon(
                              Icons.send_rounded,
                              size: 18,
                              color: AppTheme.primary,
                            ),
                      onTap: _sendingTo == null
                          ? () => _sendToFriend(f)
                          : null,
                    );
                  },
                ),
              ),
          ],
        ),
      ),
    );
  }

  String _initial(Friend f) {
    final n = f.name.trim();
    if (n.isNotEmpty) return n[0].toUpperCase();
    final h = f.username.trim();
    if (h.isNotEmpty) return h[0].toUpperCase();
    return 'F';
  }
}
