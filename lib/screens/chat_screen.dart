import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/gestures.dart';
import 'package:path_provider/path_provider.dart';
import 'package:provider/provider.dart';
import 'package:record/record.dart';
import 'package:file_picker/file_picker.dart';
import 'package:image_picker/image_picker.dart';
import 'package:share_plus/share_plus.dart';

import 'package:buckme_savings/data/app_data.dart';
import 'package:buckme_savings/models/message.dart';
import 'package:buckme_savings/services/deep_links.dart';
import 'package:buckme_savings/services/friend_service.dart';
import 'package:buckme_savings/theme/app_theme.dart';
import 'package:buckme_savings/widgets/app_toast.dart';
import 'package:buckme_savings/widgets/user_avatar.dart';

/// Private chat with a friend, or with a group of friends.
///
/// Messages go straight over the peer connection when the friend is online
/// and stay queued (Pending) until they reconnect, never through the relay.
/// A group message is fanned out to every member over their own link.
class ChatScreen extends StatefulWidget {
  const ChatScreen({
    super.key,
    this.peerId = '',
    this.groupId = '',
    this.friendName = '',
    this.friendHandle = '',
  });

  /// The friend in a one-to-one chat (empty for a group chat).
  final String peerId;

  /// The group chat to open instead of a 1:1 conversation (empty = 1:1).
  final String groupId;

  final String friendName;
  final String friendHandle;

  @override
  State<ChatScreen> createState() => _ChatScreenState();
}

class _ChatScreenState extends State<ChatScreen> {
  final _controller = TextEditingController();
  final _scroll = ScrollController();
  final List<StreamSubscription<DirectMessage>> _subs = [];
  final _recorder = AudioRecorder();
  bool _sending = false;
  bool _recording = false;
  int _recordingStart = 0;

  /// The message being replied to (shown above the composer until cleared).
  DirectMessage? _replyTo;

  @override
  void initState() {
    super.initState();
    final svc = FriendService.instance;
    _subs.add(svc.incomingMessages.listen((m) {
      if (!mounted) return;
      if (!_isForThisThread(m)) return;
      _markRead();
      setState(() {});
      _scrollToBottom();
    }));
    // Opening the thread reads it.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _markRead();
      _scrollToBottom();
    });
  }

  bool get _isGroup => widget.groupId.trim().isNotEmpty;

  /// Whether [m] belongs in the open conversation.
  bool _isForThisThread(DirectMessage m) => _isGroup
      ? m.groupId == widget.groupId
      : m.groupId.isEmpty && m.peerId == widget.peerId;

  void _markRead() {
    final data = AppData.instance;
    unawaited(_isGroup
        ? data.markGroupRead(widget.groupId)
        : data.markThreadRead(widget.peerId));
  }

  @override
  void dispose() {
    for (final s in _subs) {
      s.cancel();
    }
    unawaited(_recorder.dispose());
    _controller.dispose();
    _scroll.dispose();
    super.dispose();
  }

  void _scrollToBottom() {
    if (!_scroll.hasClients) return;
    _scroll.jumpTo(0);
  }

  Future<void> _send() async {
    final text = _controller.text.trim();
    if ((text.isEmpty && _replyTo == null) || _sending) return;
    if (text.isEmpty) return;
    setState(() => _sending = true);
    _controller.clear();
    final reply = _replyTo;
    _replyTo = null;
    final extras = (
      replyToId: reply?.id ?? '',
      kind: '',
      path: '',
      name: '',
      bytes: 0,
      durationMs: 0,
    );
    if (_isGroup) {
      final group = AppData.instance.groupById(widget.groupId);
      if (group != null) {
        await FriendService.instance.sendGroupMessage(
          group,
          text,
          replyToId: extras.replyToId,
        );
      }
    } else {
      await FriendService.instance.sendMessage(
        widget.peerId,
        text,
        replyToId: extras.replyToId,
      );
    }
    if (!mounted) return;
    setState(() => _sending = false);
    _scrollToBottom();
  }

  /// Sends with an attachment (voice/image/file) plus optional caption.
  Future<void> _sendAttachment({
    required String kind,
    required String path,
    String name = '',
    int bytes = 0,
    int durationMs = 0,
  }) async {
    if (_sending) return;
    setState(() => _sending = true);
    final reply = _replyTo;
    _replyTo = null;
    final text = _controller.text.trim();
    _controller.clear();
    if (_isGroup) {
      final group = AppData.instance.groupById(widget.groupId);
      if (group != null) {
        await FriendService.instance.sendGroupMessage(
          group,
          text,
          replyToId: reply?.id ?? '',
          attachmentKind: kind,
          attachmentPath: path,
          attachmentName: name,
          attachmentBytes: bytes,
          attachmentDurationMs: durationMs,
        );
      }
    } else {
      await FriendService.instance.sendMessage(
        widget.peerId,
        text,
        replyToId: reply?.id ?? '',
        attachmentKind: kind,
        attachmentPath: path,
        attachmentName: name,
        attachmentBytes: bytes,
        attachmentDurationMs: durationMs,
      );
    }
    if (!mounted) return;
    setState(() => _sending = false);
    _scrollToBottom();
  }

  /// Records a voice note: press-and-hold the mic to record, release to send,
  /// drag away (or tap cancel) to discard.
  Future<void> _startRecording() async {
    if (_recording || _sending) return;
    try {
      if (!await _recorder.hasPermission()) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
              content: Text('Allow the microphone to send voice notes.')));
        }
        return;
      }
      final dir = await getTemporaryDirectory();
      final path =
          '${dir.path}${Platform.pathSeparator}note_${DateTime.now().millisecondsSinceEpoch}.m4a';
      await _recorder.start(
        const RecordConfig(encoder: AudioEncoder.aacLc, bitRate: 48000),
        path: path,
      );
      setState(() {
        _recording = true;
        _recordingStart = DateTime.now().millisecondsSinceEpoch;
      });
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('Could not start recording.')));
      }
    }
  }

  Future<void> _stopRecording({required bool send}) async {
    if (!_recording) return;
    final startedAt = _recordingStart;
    setState(() => _recording = false);
    final path = await _recorder.stop();
    if (path == null) return;
    if (!send) {
      try {
        await File(path).delete();
      } catch (_) {}
      return;
    }
    final file = File(path);
    if (!await file.exists()) return;
    final bytes = await file.length();
    // Under a second is a mis-tap: drop it instead of sending a beep.
    final elapsed = DateTime.now().millisecondsSinceEpoch - startedAt;
    if (elapsed < 800 || bytes < 2000) {
      try {
        await file.delete();
      } catch (_) {}
      return;
    }
    await _sendAttachment(
      kind: 'voice',
      path: path,
      name: 'Voice note.m4a',
      bytes: bytes,
      durationMs: elapsed,
    );
  }

  /// Picks an image or a file and sends it as an attachment with caption.
  Future<void> _pickAttachment({required bool image}) async {
    try {
      if (image) {
        final picked =
            await ImagePicker().pickImage(source: ImageSource.gallery);
        if (picked == null) return;
        final file = File(picked.path);
        await _sendAttachment(
          kind: 'image',
          path: picked.path,
          name: picked.name,
          bytes: await file.length(),
        );
        return;
      }
      final result = await FilePicker.platform.pickFiles();
      if (result == null || result.files.isEmpty) return;
      final f = result.files.single;
      final path = f.path;
      if (path == null) return;
      if ((f.size) > DirectMessage.maxAttachmentBytes) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
              content: Text('Files up to 1 MB can be sent in chat.')));
        }
        return;
      }
      await _sendAttachment(
        kind: 'file',
        path: path,
        name: f.name,
        bytes: f.size,
      );
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('Could not pick a file.')));
      }
    }
  }

  /// Copies [m] into this conversation as a forwarded message.
  Future<void> _forward(DirectMessage m) async {
    final target = await _pickForwardTarget();
    if (target == null || !mounted) return;
    final isGroup = target.startsWith('grp-');
    final text = m.text;
    if (isGroup) {
      final group = AppData.instance.groupById(target);
      if (group == null) return;
      await FriendService.instance.sendGroupMessage(
        group,
        text,
        attachmentKind: m.attachmentKind,
        attachmentPath: m.attachmentPath,
        attachmentName: m.attachmentName,
        attachmentBytes: m.attachmentBytes,
        attachmentDurationMs: m.attachmentDurationMs,
      );
    } else {
      await FriendService.instance.sendMessage(
        target,
        text,
        attachmentKind: m.attachmentKind,
        attachmentPath: m.attachmentPath,
        attachmentName: m.attachmentName,
        attachmentBytes: m.attachmentBytes,
        attachmentDurationMs: m.attachmentDurationMs,
      );
    }
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Forwarded.')));
    }
  }

  /// Picks a friend or group to forward [m] to. Returns a friend peer id or a
  /// group id, or null when cancelled.
  Future<String?> _pickForwardTarget() async {
    final data = AppData.instance;
    final friends =
        data.friends.where((f) => !f.pending && f.peerId.trim().isNotEmpty);
    final groups = data.groups;
    if (friends.isEmpty && groups.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
          content: Text('No one to forward to yet.')));
      return null;
    }
    return showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: AppTheme.card,
        title: const Text('Forward to',
            style: TextStyle(color: AppTheme.textDark, fontSize: 17)),
        content: SizedBox(
          width: 340,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxHeight: 320),
            child: ListView(
              shrinkWrap: true,
              children: [
                for (final g in groups)
                  ListTile(
                    leading: const Icon(Icons.groups_rounded,
                        color: AppTheme.savings),
                    title: Text(g.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                            color: AppTheme.textDark, fontSize: 14)),
                    onTap: () => Navigator.pop(ctx, g.id),
                  ),
                for (final f in friends)
                  ListTile(
                    leading: const Icon(Icons.person_outline_rounded,
                        color: AppTheme.savings),
                    title: Text(f.displayName,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                            color: AppTheme.textDark, fontSize: 14)),
                    onTap: () => Navigator.pop(ctx, f.peerId),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  String _title(AppData data) {
    if (_isGroup) {
      final group = data.groupById(widget.groupId);
      return group != null && group.name.trim().isNotEmpty
          ? group.name.trim()
          : 'Group';
    }
    final given = widget.friendName.trim();
    if (given.isNotEmpty) return given;
    for (final f in data.friends) {
      if (f.peerId == widget.peerId) return f.displayName;
    }
    return widget.friendHandle.trim().isEmpty
        ? 'Friend'
        : widget.friendHandle.trim();
  }

  /// Name shown above someone else's bubble in a group.
  String _authorLabel(DirectMessage m, AppData data) {
    final name = m.authorName.trim();
    if (name.isNotEmpty) return name;
    for (final f in data.friends) {
      if (f.peerId == m.authorPeerId) return f.displayName;
    }
    return m.authorHandle.trim().isEmpty ? 'Friend' : '@${m.authorHandle}';
  }

  @override
  Widget build(BuildContext context) {
    final data = context.watch<AppData>();
    final title = _title(data);
    final group = _isGroup ? data.groupById(widget.groupId) : null;
    final noTarget = _isGroup
        ? group == null
        : widget.peerId.trim().isEmpty;
    if (noTarget) {
      return Scaffold(
        backgroundColor: AppTheme.bg,
        appBar: AppBar(
          backgroundColor: AppTheme.bg,
          elevation: 0,
          scrolledUnderElevation: 0,
          foregroundColor: AppTheme.textDark,
          title: Text(_isGroup ? 'Group' : 'Chat',
              style: const TextStyle(
                  color: AppTheme.textDark,
                  fontSize: 17,
                  fontWeight: FontWeight.w800)),
        ),
        body: Center(
          child: Padding(
            padding: const EdgeInsets.all(32),
            child: Text(
              _isGroup
                  ? 'This group is no longer on this phone.'
                  : 'Pick a friend to message.',
              textAlign: TextAlign.center,
              style: const TextStyle(
                  color: AppTheme.textMuted, fontSize: 13),
            ),
          ),
        ),
      );
    }
    final messages = _isGroup
        ? data.groupConversation(widget.groupId)
        : data.conversationWith(widget.peerId);
    final online =
        !_isGroup && (FriendService.instance.presenceOf(widget.peerId)?.online ?? false);
    final subtitle = _isGroup
        ? '${group!.memberPeerIds.length} members · private group'
        : online
            ? 'Online'
            : 'Offline · sends when they connect';
    return Scaffold(
      backgroundColor: AppTheme.bg,
      appBar: AppBar(
        backgroundColor: AppTheme.bg,
        elevation: 0,
        scrolledUnderElevation: 0,
        foregroundColor: AppTheme.textDark,
        titleSpacing: 0,
        title: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: () => _isGroup ? _groupInfo() : _chatInfo(),
          child: Row(
            children: [
              UserAvatar(name: title, size: 34),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        color: AppTheme.textDark,
                        fontSize: 15,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                    Text(
                      subtitle,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: online
                            ? const Color(0xFF22C55E)
                            : AppTheme.textMuted,
                        fontSize: 10.5,
                      ),
                    ),
                  ],
                ),
              ),
              const Icon(Icons.chevron_right_rounded,
                  color: AppTheme.textMuted, size: 18),
            ],
          ),
        ),
      ),
      body: SafeArea(
        top: false,
        child: Column(
          children: [
            Expanded(
              child: messages.isEmpty
                  ? _empty(title)
                  : ListView.builder(
                      controller: _scroll,
                      reverse: true,
                      padding: const EdgeInsets.fromLTRB(12, 8, 12, 8),
                      itemCount: messages.length,
                      itemBuilder: (context, i) {
                        final m = messages[i];
                        // In a group only others' bubbles carry a name, and
                        // only when it changes from the older message below.
                        final older = i + 1 < messages.length ? messages[i + 1] : null;
                        final showAuthor = _isGroup &&
                            !m.mine &&
                            (older == null ||
                                older.authorPeerId != m.authorPeerId);
                        DirectMessage? quoted;
                        if (m.replyToId.isNotEmpty) {
                          for (final x in messages) {
                            if (x.id == m.replyToId) {
                              quoted = x;
                              break;
                            }
                          }
                        }
                        return _Bubble(
                          message: m,
                          author: showAuthor ? _authorLabel(m, data) : '',
                          quoted: quoted == null
                              ? null
                              : _QuotedPreview(
                                  author: _isGroup && !quoted.mine
                                      ? _authorLabel(quoted, data)
                                      : quoted.mine
                                          ? 'You'
                                          : title,
                                  text: quoted.text,
                                  kind: quoted.attachmentKind,
                                ),
                          onReply: () => setState(() => _replyTo = m),
                          onForward: () => unawaited(_forward(m)),
                        );
                      },
                    ),
            ),
            _composer(),
          ],
        ),
      ),
    );
  }

  Widget _empty(String title) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            UserAvatar(name: title, size: 64),
            const SizedBox(height: 12),
            Text(
              _isGroup ? 'Start the $title chat' : 'Say hi to $title',
              style: const TextStyle(
                color: AppTheme.textDark,
                fontSize: 16,
                fontWeight: FontWeight.w700,
              ),
            ),
            const SizedBox(height: 6),
            Text(
              _isGroup
                  ? 'Everyone in the group sees your messages. They are sent '
                      'directly to each member, never through a server.'
                  : 'Messages are private between you two. They wait here until '
                      'your friend connects.',
              textAlign: TextAlign.center,
              style: const TextStyle(color: AppTheme.textMuted, fontSize: 12),
            ),
          ],
        ),
      ),
    );
  }

  /// Group info: description, members, admin controls (edit, remove,
  /// leave) and delete.
  Future<void> _groupInfo() async {
    final data = AppData.instance;
    final group = data.groupById(widget.groupId);
    if (group == null) return;
    final myPeer = FriendService.instance.peerId ?? '';
    final amAdmin = group.isAdmin(myPeer);
    await showModalBottomSheet(
      context: context,
      backgroundColor: AppTheme.card,
      isScrollControlled: true,
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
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
              const SizedBox(height: 14),
              Text(group.name,
                  style: const TextStyle(
                      color: AppTheme.textDark,
                      fontSize: 18,
                      fontWeight: FontWeight.w800)),
              if (group.description.isNotEmpty) ...[
                const SizedBox(height: 4),
                Text(group.description,
                    style: const TextStyle(
                        color: AppTheme.textMuted, fontSize: 12.5)),
              ],
              const SizedBox(height: 4),
              Text('${group.memberPeerIds.length} members',
                  style: const TextStyle(
                      color: AppTheme.textMuted, fontSize: 11)),
              const SizedBox(height: 10),
              ConstrainedBox(
                constraints: const BoxConstraints(maxHeight: 280),
                child: ListView(
                  shrinkWrap: true,
                  children: [
                    for (final peer in group.memberPeerIds)
                      ListTile(
                        dense: true,
                        contentPadding: EdgeInsets.zero,
                        leading: Icon(
                          peer == myPeer
                              ? Icons.person_rounded
                              : Icons.person_outline_rounded,
                          color: AppTheme.savings,
                          size: 20,
                        ),
                        title: Text(
                          peer == myPeer
                              ? 'You'
                              : _memberLabel(peer, group),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                              color: AppTheme.textDark, fontSize: 13.5),
                        ),
                        trailing: group.isAdmin(peer)
                            ? const Text('admin',
                                style: TextStyle(
                                    color: AppTheme.savings, fontSize: 11))
                            : (amAdmin && peer != myPeer
                                ? IconButton(
                                    icon: const Icon(
                                        Icons.person_remove_outlined,
                                        size: 17,
                                        color: AppTheme.textMuted),
                                    tooltip: 'Remove from group',
                                    onPressed: () {
                                      Navigator.pop(ctx);
                                      unawaited(FriendService.instance
                                          .removeGroupMember(
                                              group.id, peer));
                                    },
                                  )
                                : null),
                      ),
                  ],
                ),
              ),
              const SizedBox(height: 8),
              if (amAdmin)
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: const Icon(Icons.edit_outlined,
                      color: AppTheme.primary, size: 20),
                  title: const Text('Edit group',
                      style: TextStyle(
                          color: AppTheme.textDark, fontSize: 14)),
                  onTap: () {
                    Navigator.pop(ctx);
                    _editGroup(group);
                  },
                ),
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: const Icon(Icons.logout_rounded,
                    color: AppTheme.primary, size: 20),
                title: const Text('Leave group',
                    style: TextStyle(
                        color: AppTheme.textDark, fontSize: 14)),
                onTap: () {
                  Navigator.pop(ctx);
                  _leaveGroup();
                },
              ),
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: const Icon(Icons.delete_outline_rounded,
                    color: Colors.redAccent, size: 20),
                title: const Text('Delete chat history',
                    style: TextStyle(
                        color: AppTheme.textDark, fontSize: 14)),
                onTap: () {
                  Navigator.pop(ctx);
                  _deleteHistory();
                },
              ),
            ],
          ),
        ),
      ),
    );
  }

  String _memberLabel(String peer, ChatGroup group) {
    for (final f in AppData.instance.friends) {
      if (f.peerId == peer) return f.displayName;
    }
    return peer;
  }

  /// Edit the group name/description (admins only).
  Future<void> _editGroup(ChatGroup group) async {
    final name = TextEditingController(text: group.name);
    final description =
        TextEditingController(text: group.description);
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: AppTheme.card,
        title: const Text('Edit group',
            style: TextStyle(fontSize: 17, fontWeight: FontWeight.bold)),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                controller: name,
                maxLength: ChatGroup.maxNameLength,
                decoration: const InputDecoration(labelText: 'Name'),
              ),
              TextField(
                controller: description,
                maxLength: ChatGroup.maxDescriptionLength,
                textCapitalization: TextCapitalization.sentences,
                decoration: const InputDecoration(
                    labelText: 'Description (optional)'),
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
            onPressed: () => Navigator.pop(ctx, true),
            style: FilledButton.styleFrom(backgroundColor: AppTheme.primary),
            child: const Text('Save'),
          ),
        ],
      ),
    );
    final n = name.text.trim();
    final d = description.text.trim();
    name.dispose();
    description.dispose();
    if (ok != true || !mounted) return;
    final done = await FriendService.instance.updateGroup(
      groupId: group.id,
      name: n,
      description: d,
    );
    if (mounted) {
      AppToast.success(context, done ? 'Group updated' : 'Only admins can edit');
    }
  }

  Future<void> _leaveGroup() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: AppTheme.card,
        title: const Text('Leave this group?',
            style: TextStyle(fontSize: 17, fontWeight: FontWeight.bold)),
        content: const Text(
            'You will stop receiving its messages. You can be re-added '
            'later.',
            style: TextStyle(color: AppTheme.textMuted, fontSize: 12.5)),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            style:
                FilledButton.styleFrom(backgroundColor: Colors.redAccent),
            child: const Text('Leave'),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    await FriendService.instance.leaveGroup(widget.groupId);
    if (mounted) Navigator.pop(context);
  }

  /// 1:1 chat info: delete the conversation.
  Future<void> _chatInfo() async {
    await showModalBottomSheet(
      context: context,
      backgroundColor: AppTheme.card,
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: const Icon(Icons.delete_outline_rounded,
                  color: Colors.redAccent, size: 20),
              title: const Text('Delete conversation',
                  style: TextStyle(
                      color: AppTheme.textDark, fontSize: 14)),
              subtitle: const Text(
                  'Removes every message on this phone. Your friend keeps '
                  'their copy.',
                  style: TextStyle(color: AppTheme.textMuted, fontSize: 11.5)),
              onTap: () {
                Navigator.pop(ctx);
                _deleteHistory();
              },
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _deleteHistory() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: AppTheme.card,
        title: const Text('Delete chat history?',
            style: TextStyle(fontSize: 17, fontWeight: FontWeight.bold)),
        content: const Text(
            'Every message in this conversation is removed from this phone '
            'for good. The other side keeps their copy.',
            style: TextStyle(color: AppTheme.textMuted, fontSize: 12.5)),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            style: FilledButton.styleFrom(backgroundColor: Colors.redAccent),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    final data = AppData.instance;
    if (_isGroup) {
      await data.deleteGroupConversation(widget.groupId);
    } else {
      await data.deleteConversation(widget.peerId);
    }
    if (mounted) {
      AppToast.success(context, 'Chat history deleted');
      setState(() {});
    }
  }

  Widget _composer() {
    final hasText = _controller.text.trim().isNotEmpty;
    return Container(
      padding: const EdgeInsets.fromLTRB(10, 6, 8, 8),
      decoration: BoxDecoration(
        color: AppTheme.card.withValues(alpha: 0.6),
        border: Border(
          top: BorderSide(color: Colors.white.withValues(alpha: 0.06)),
        ),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (_replyTo != null) _replyBar(),
          if (_recording) _recordingBar(),
          Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              Expanded(
                child: TextField(
                  controller: _controller,
                  minLines: 1,
                  maxLines: 5,
                  maxLength: DirectMessage.maxLength,
                  textCapitalization: TextCapitalization.sentences,
                  style:
                      const TextStyle(color: AppTheme.textDark, fontSize: 14),
                  decoration: InputDecoration(
                    counterText: '',
                    hintText: 'Message…',
                    hintStyle: const TextStyle(color: AppTheme.textMuted),
                    filled: true,
                    fillColor: AppTheme.bg,
                    contentPadding: const EdgeInsets.symmetric(
                        horizontal: 14, vertical: 10),
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(22),
                      borderSide: BorderSide.none,
                    ),
                    prefixIcon: PopupMenuButton<String>(
                      tooltip: 'Attach',
                      icon: const Icon(Icons.add_circle_outline_rounded,
                          color: AppTheme.textMuted, size: 22),
                      color: AppTheme.card,
                      onSelected: (choice) {
                        if (choice == 'image') {
                          unawaited(_pickAttachment(image: true));
                        } else if (choice == 'file') {
                          unawaited(_pickAttachment(image: false));
                        }
                      },
                      itemBuilder: (_) => const [
                        PopupMenuItem(
                            value: 'image',
                            child: Row(children: [
                              Icon(Icons.image_outlined,
                                  size: 18, color: AppTheme.textMuted),
                              SizedBox(width: 10),
                              Text('Photo',
                                  style: TextStyle(
                                      color: AppTheme.textDark,
                                      fontSize: 13)),
                            ])),
                        PopupMenuItem(
                            value: 'file',
                            child: Row(children: [
                              Icon(Icons.attach_file_rounded,
                                  size: 18, color: AppTheme.textMuted),
                              SizedBox(width: 10),
                              Text('File (up to 1 MB)',
                                  style: TextStyle(
                                      color: AppTheme.textDark,
                                      fontSize: 13)),
                            ])),
                      ],
                    ),
                  ),
                  onChanged: (_) => setState(() {}),
                  onSubmitted: (_) => _send(),
                ),
              ),
              const SizedBox(width: 6),
              // Hold to record a voice note; release to send, drag off to
              // cancel. When typing text, it is a plain send button.
              GestureDetector(
                onLongPressStart: hasText ? null : (_) => _startRecording(),
                onLongPressEnd: hasText
                    ? null
                    : (_) => _stopRecording(send: true),
                onLongPressCancel: hasText
                    ? null
                    : () => _stopRecording(send: false),
                child: IconButton(
                  onPressed: hasText
                      ? (_sending ? null : _send)
                      : null,
                  tooltip: hasText ? 'Send' : 'Hold to record',
                  icon: _sending
                      ? const SizedBox(
                          width: 18,
                          height: 18,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : Icon(
                          hasText
                              ? Icons.send_rounded
                              : Icons.mic_none_rounded,
                          color: _recording ? Colors.red : AppTheme.primary,
                        ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _replyBar() {
    final m = _replyTo!;
    return Container(
      margin: const EdgeInsets.fromLTRB(4, 0, 4, 6),
      padding: const EdgeInsets.fromLTRB(10, 6, 4, 6),
      decoration: BoxDecoration(
        color: AppTheme.bg,
        borderRadius: BorderRadius.circular(10),
        border: Border(
          left: BorderSide(color: AppTheme.primary, width: 3),
        ),
      ),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Replying to ${m.mine ? 'yourself' : m.authorName.trim().isEmpty ? 'message' : m.authorName.trim()}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                      color: AppTheme.primary,
                      fontSize: 11,
                      fontWeight: FontWeight.w700),
                ),
                Text(
                  m.text.trim().isEmpty ? m.attachmentKind : m.text,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                      color: AppTheme.textMuted, fontSize: 12),
                ),
              ],
            ),
          ),
          IconButton(
            visualDensity: VisualDensity.compact,
            onPressed: () => setState(() => _replyTo = null),
            icon: const Icon(Icons.close_rounded,
                size: 18, color: AppTheme.textMuted),
          ),
        ],
      ),
    );
  }

  Widget _recordingBar() {
    return Container(
      margin: const EdgeInsets.fromLTRB(4, 0, 4, 6),
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(
        color: AppTheme.bg,
        borderRadius: BorderRadius.circular(10),
      ),
      child: const Row(
        children: [
          Icon(Icons.fiber_manual_record_rounded, color: Colors.red, size: 12),
          SizedBox(width: 8),
          Text('Recording… release to send, drag away to cancel',
              style: TextStyle(color: AppTheme.textMuted, fontSize: 11.5)),
        ],
      ),
    );
  }
}

class _QuotedPreview {
  const _QuotedPreview({
    required this.author,
    required this.text,
    required this.kind,
  });

  final String author;
  final String text;
  final String kind;
}

class _Bubble extends StatelessWidget {
  const _Bubble({
    required this.message,
    this.author = '',
    this.quoted,
    this.onReply,
    this.onForward,
  });

  final DirectMessage message;

  /// Name shown above the bubble (group chats, other people's messages).
  final String author;

  /// The message this one replies to (null = not a reply).
  final _QuotedPreview? quoted;

  final VoidCallback? onReply;
  final VoidCallback? onForward;

  String get _attachmentLabel {
    final k = message.attachmentKind;
    if (k == 'voice') {
      final secs = (message.attachmentDurationMs / 1000).round();
      return 'Voice note · $secs s';
    }
    if (k == 'image') return 'Photo';
    if (k == 'file') {
      final name = message.attachmentName.trim();
      final kb = (message.attachmentBytes / 1024).round();
      return '${name.isEmpty ? 'File' : name} · $kb KB';
    }
    return '';
  }

  Future<void> _actions(BuildContext context) async {
    final chosen = await showModalBottomSheet<String>(
      context: context,
      backgroundColor: AppTheme.card,
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 6),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                children: [
                  for (final emoji in const ['👍', '❤️', '😂', '😮', '😢', '🙏'])
                    IconButton(
                      icon: Text(emoji, style: const TextStyle(fontSize: 26)),
                      onPressed: () => Navigator.pop(ctx, 'react:$emoji'),
                    ),
                ],
              ),
            ),
            ListTile(
              leading:
                  const Icon(Icons.reply_rounded, color: AppTheme.primary),
              title: const Text('Reply',
                  style: TextStyle(color: AppTheme.textDark, fontSize: 14)),
              onTap: () => Navigator.pop(ctx, 'reply'),
            ),
            ListTile(
              leading: const Icon(Icons.shortcut_rounded,
                  color: AppTheme.primary),
              title: const Text('Forward',
                  style: TextStyle(color: AppTheme.textDark, fontSize: 14)),
              onTap: () => Navigator.pop(ctx, 'forward'),
            ),
          ],
        ),
      ),
    );
    if (chosen == null) return;
    if (chosen.startsWith('react:')) {
      final emoji = chosen.substring(6);
      await FriendService.instance.toggleReaction(message.id, emoji);
      return;
    }
    if (chosen == 'reply') onReply?.call();
    if (chosen == 'forward') onForward?.call();
  }

  @override
  Widget build(BuildContext context) {
    final mine = message.mine;
    final text = message.text.trim();
    final kind = message.attachmentKind;
    final label = _attachmentLabel;
    return Align(
      alignment: mine ? Alignment.centerRight : Alignment.centerLeft,
      child: GestureDetector(
        onLongPress: () => unawaited(_actions(context)),
        child: Container(
          constraints: BoxConstraints(
            maxWidth: MediaQuery.of(context).size.width * 0.76,
          ),
          margin: const EdgeInsets.symmetric(vertical: 3),
          padding: const EdgeInsets.fromLTRB(12, 8, 12, 7),
          decoration: BoxDecoration(
            color: mine
                ? AppTheme.primary.withValues(alpha: 0.92)
                : AppTheme.card.withValues(alpha: 0.9),
            borderRadius: BorderRadius.only(
              topLeft: const Radius.circular(16),
              topRight: const Radius.circular(16),
              bottomLeft: Radius.circular(mine ? 16 : 4),
              bottomRight: Radius.circular(mine ? 4 : 16),
            ),
            border: mine
                ? null
                : Border.all(color: Colors.white.withValues(alpha: 0.05)),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.end,
            mainAxisSize: MainAxisSize.min,
            children: [
              if (author.isNotEmpty)
                Align(
                  alignment: Alignment.centerLeft,
                  child: Padding(
                    padding: const EdgeInsets.only(bottom: 2),
                    child: Text(
                      author,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        color: AppTheme.savings,
                        fontSize: 10.5,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                ),
              if (quoted != null) _quotedBlock(),
              if (kind == 'image' && message.attachmentPath.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(bottom: 4),
                  child: GestureDetector(
                    onTap: () => _openPhoto(context),
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(10),
                      child: Image.file(
                        File(message.attachmentPath),
                        width: 220,
                        fit: BoxFit.cover,
                        errorBuilder: (_, __, ___) => Container(
                          width: 220,
                          height: 90,
                          color: Colors.white.withValues(alpha: 0.08),
                          alignment: Alignment.center,
                          child: const Icon(Icons.broken_image_outlined,
                              color: AppTheme.textMuted, size: 24),
                        ),
                      ),
                    ),
                  ),
                ),
              if (label.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(bottom: 2),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        kind == 'voice'
                            ? Icons.play_circle_outline_rounded
                            : Icons.attach_file_rounded,
                        size: 14,
                        color: mine
                            ? Colors.white.withValues(alpha: 0.85)
                            : AppTheme.primary,
                      ),
                      const SizedBox(width: 5),
                      Flexible(
                        child: Text(
                          label,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            color: mine
                                ? Colors.white.withValues(alpha: 0.9)
                                : AppTheme.textDark,
                            fontSize: 11.5,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              if (text.isNotEmpty)
                _LinkText(
                  text: text,
                  style: TextStyle(
                    color: mine ? Colors.white : AppTheme.textDark,
                    fontSize: 13.5,
                    height: 1.3,
                  ),
                ),
              const SizedBox(height: 3),
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    message.ageLabel,
                    style: TextStyle(
                      color: mine
                          ? Colors.white.withValues(alpha: 0.75)
                          : AppTheme.textMuted,
                      fontSize: 9.5,
                    ),
                  ),
                  if (mine) ...[
                    const SizedBox(width: 4),
                    Icon(
                      message.delivered
                          ? Icons.done_all_rounded
                          : Icons.schedule_rounded,
                      size: 12,
                      color: message.delivered
                          ? Colors.white
                          : Colors.white.withValues(alpha: 0.75),
                    ),
                  ],
                ],
              ),
              if (message.reactions.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(top: 3),
                  child: Wrap(
                    spacing: 4,
                    children: [
                      // One chip per distinct emoji, with the count.
                      for (final entry in _reactionCounts().entries)
                        Container(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 6, vertical: 2),
                          decoration: BoxDecoration(
                            color: Colors.black.withValues(alpha: 0.25),
                            borderRadius: BorderRadius.circular(10),
                          ),
                          child: Text(
                            '${entry.key} ${entry.value > 1 ? entry.value : ''}'.trim(),
                            style: const TextStyle(fontSize: 11),
                          ),
                        ),
                    ],
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  /// Distinct emoji → how many people reacted with it.
  Map<String, int> _reactionCounts() {
    final counts = <String, int>{};
    for (final emoji in message.reactions.values) {
      counts[emoji] = (counts[emoji] ?? 0) + 1;
    }
    return counts;
  }

  /// Full-screen photo view with a save-to-gallery action.
  void _openPhoto(BuildContext context) {
    final path = message.attachmentPath;
    if (path.isEmpty) return;
    Navigator.of(context).push(PageRouteBuilder(
      opaque: false,
      transitionDuration: const Duration(milliseconds: 180),
      pageBuilder: (_, __, ___) => _PhotoViewer(path: path),
      transitionsBuilder: (_, animation, __, child) =>
          FadeTransition(opacity: animation, child: child),
    ));
  }

  Widget _quotedBlock() {
    final q = quoted!;
    return Container(
      margin: const EdgeInsets.only(bottom: 4),
      padding: const EdgeInsets.fromLTRB(8, 5, 8, 5),
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(8),
        border: const Border(
          left: BorderSide(color: Colors.white70, width: 2),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            q.author,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(
                color: Colors.white,
                fontSize: 10,
                fontWeight: FontWeight.w700),
          ),
          Text(
            q.text.trim().isEmpty ? q.kind : q.text,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(
                color: Colors.white70, fontSize: 11.5),
          ),
        ],
      ),
    );
  }
}

/// Full-screen photo viewer: pinch/tap to dismiss, share to save.
class _PhotoViewer extends StatelessWidget {
  const _PhotoViewer({required this.path});

  final String path;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(
        backgroundColor: Colors.transparent,
        elevation: 0,
        foregroundColor: Colors.white,
        actions: [
          IconButton(
            tooltip: 'Save / share',
            icon: const Icon(Icons.ios_share_rounded),
            onPressed: () {
              Share.shareXFiles([XFile(path)],
                  subject: 'BuckMe photo', text: 'Photo from a BuckMe chat');
            },
          ),
        ],
      ),
      body: Center(
        child: InteractiveViewer(
          maxScale: 4,
          child: Image.file(File(path)),
        ),
      ),
    );
  }
}

/// Message text where buckme:// links are tappable and open the shared
/// post/story/friend invite right in the app.
class _LinkText extends StatefulWidget {
  const _LinkText({required this.text, required this.style});

  final String text;
  final TextStyle style;

  @override
  State<_LinkText> createState() => _LinkTextState();
}

class _LinkTextState extends State<_LinkText> {
  /// Finds buckme://… words in the text (links never contain spaces).
  static final RegExp _link = RegExp(r'buckme://[^\s]+');

  /// Punctuation a chat often puts right after a link ("see buckme://post?id=1.").
  static final RegExp _trailing = RegExp(r'[.,;:!?)\]}>]+$');

  final List<TapGestureRecognizer> _recognizers = [];

  @override
  void dispose() {
    for (final r in _recognizers) {
      r.dispose();
    }
    _recognizers.clear();
    super.dispose();
  }

  /// Frees the recognizers of the spans built last frame. Done after the
  /// frame so the still-mounted text never hit-tests a disposed one.
  void _scheduleRecognizerCleanup() {
    final old = List<TapGestureRecognizer>.of(_recognizers);
    _recognizers.clear();
    if (old.isEmpty) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      for (final r in old) {
        r.dispose();
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final text = widget.text;
    final style = widget.style;
    final matches = _link.allMatches(text).toList();
    _scheduleRecognizerCleanup();
    if (matches.isEmpty) return Text(text, style: style);
    final spans = <InlineSpan>[];
    var at = 0;
    for (final m in matches) {
      if (m.start > at) {
        spans.add(TextSpan(text: text.substring(at, m.start)));
      }
      final raw = m.group(0)!;
      final link = raw.replaceFirst(_trailing, '');
      final recognizer = TapGestureRecognizer()
        ..onTap = () {
          final nav = Navigator.of(context);
          openBuckmeLink(nav, Uri.parse(link),
              onUnavailable: (msg) => ScaffoldMessenger.of(context)
                  .showSnackBar(SnackBar(content: Text(msg))));
        };
      _recognizers.add(recognizer);
      spans.add(TextSpan(
        text: raw,
        style: const TextStyle(
          fontWeight: FontWeight.w700,
          decoration: TextDecoration.underline,
        ),
        recognizer: recognizer,
      ));
      at = m.end;
    }
    if (at < text.length) spans.add(TextSpan(text: text.substring(at)));
    return Text.rich(TextSpan(style: style, children: spans));
  }
}
