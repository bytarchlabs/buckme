// The host API surface extensions are allowed to call.
//
// Security model: interpreted extension code runs in our process with the
// full Flutter Material bridge, so it can build any UI we can. What it must
// NOT reach is BuckMe's private state (keys, tokens, the raw database) or
// anything outside the declared permissions. This class is the only object
// the extension can reach for host functionality, and every method checks
// the extension's granted permissions first.
//
// The extension never receives this object directly: the runtime injects
// top-level functions bound to a per-extension instance, so a compromised
// extension cannot walk to other extensions' grants or to the host's
// internals.

import 'dart:convert';
import 'dart:typed_data';

import 'package:http/http.dart' as http;

import 'package:buckme_savings/data/app_data.dart';
import 'package:buckme_savings/extensions/permissions.dart';
import 'package:buckme_savings/models/message.dart';
import 'package:buckme_savings/models/social.dart';
import 'package:buckme_savings/services/edge_chat_service.dart';
import 'package:buckme_savings/services/feed_service.dart';
import 'package:buckme_savings/services/friend_service.dart';
import 'package:buckme_savings/services/notification_service.dart';
import 'package:buckme_savings/services/post_service.dart';
import 'package:buckme_savings/services/story_service.dart';

/// One extension's view of the host. All calls are permission-checked and
/// namespaced to this extension's id.
class ExtensionHostApi {
  ExtensionHostApi({required this.extensionId, required this.grants});

  final String extensionId;
  final ExtensionGrants grants;

  /// Key-value storage, namespaced under the extension id so two extensions
  /// can never read each other's data (and never ours).
  static const _storagePrefix = 'ext_storage_';

  Future<void> storageSet(String key, String value) async {
    grants.require(ExtensionPermission.storage);
    if (key.isEmpty || key.length > 100) {
      throw ArgumentError('storage key must be 1-100 characters');
    }
    if (value.length > 10000) {
      throw ArgumentError('storage value too large (max 10000 chars)');
    }
    final prefs = AppData.instance.preferences;
    await prefs.setString('$_storagePrefix$extensionId.$key', value);
  }

  Future<String> storageGet(String key) async {
    grants.require(ExtensionPermission.storage);
    if (key.isEmpty || key.length > 100) {
      throw ArgumentError('storage key must be 1-100 characters');
    }
    return AppData.instance.preferences
            .getString('$_storagePrefix$extensionId.$key') ??
        '';
  }

  /// HTTPS GET returning the response body as a string. Only https, only
  /// GET, only with the network permission; a size cap keeps a hostile
  /// server from filling the phone's memory through an extension.
  Future<String> fetch(String url) async {
    grants.require(ExtensionPermission.network);
    final uri = Uri.tryParse(url);
    if (uri == null ||
        uri.scheme != 'https' ||
        uri.host.isEmpty ||
        uri.fragment.isNotEmpty) {
      throw ArgumentError('only https:// URLs are allowed');
    }
    final client = _makeClient();
    try {
      final response =
          await client.get(uri).timeout(const Duration(seconds: 15));
      final body = response.body;
      return body.length > 200000 ? body.substring(0, 200000) : body;
    } finally {
      client.close();
    }
  }

  /// A short-lived HTTP client. Injected so tests can stub the network.
  http.Client? Function() clientFactory = () => http.Client();

  http.Client _makeClient() =>
      clientFactory() ?? http.Client();

  /// Shows a local notification.
  Future<void> notify({required String title, required String body}) async {
    grants.require(ExtensionPermission.notifications);
    if (title.isEmpty) return;
    await NotificationService.instance.show(
      title: title.length > 60 ? title.substring(0, 60) : title,
      body: body.length > 150 ? body.substring(0, 150) : body,
      id: 'ext-$extensionId'.hashCode.remainder(100000),
    );
  }

  /// The user's display name (empty when unset).
  String get userName {
    grants.require(ExtensionPermission.profile);
    return AppData.instance.userName;
  }

  /// The user's handle without the leading @ (empty when unset).
  String get userHandle {
    grants.require(ExtensionPermission.profile);
    return AppData.instance.userHandle;
  }

  /// The checking balance, when the extension may see the profile.
  double get checkingBalance {
    grants.require(ExtensionPermission.profile);
    return AppData.instance.checkingBalance;
  }

  /// The savings balance, when the extension may see the profile.
  double get savingsBalance {
    grants.require(ExtensionPermission.profile);
    return AppData.instance.savingsBalance;
  }

  /// The most recent transactions, newest first, capped. Only with the
  /// transactions permission, and never the full raw store.
  List<Map<String, dynamic>> recentTransactions({int limit = 20}) {
    grants.require(ExtensionPermission.transactions);
    final capped = limit.clamp(1, 100).toInt();
    return [
      for (final t in AppData.instance.transactions.take(capped))
        {
          'title': t.title,
          'amount': t.amount,
          'positive': t.positive,
          'timestamp': t.timestamp,
        }
    ];
  }

  // ---- social (the community board) ----
  //
  // The community board is P2P: posts and events live on every phone that
  // received them and expire on their own. Extensions see the same board the
  // Community screen sees, and what they post is broadcast to friends the
  // same way. Only with the `social` permission.

  /// The live community posts (not expired, not dismissed), newest first.
  /// Each map carries `id`, `authorName`, `authorHandle`, `text`,
  /// `createdAt` (ms since epoch), `announcement`, and `mine` (posted by
  /// this user).
  List<Map<String, dynamic>> communityPosts() {
    grants.require(ExtensionPermission.social);
    final myPeerId = FriendService.instance.peerId ?? '';
    return [
      for (final p in FriendService.instance.communityPostsNow)
        {
          'id': p.id,
          'authorName': p.authorName,
          'authorHandle': p.authorHandle,
          'text': p.text,
          'createdAt': p.createdAt,
          'announcement': p.announcement,
          'mine': p.authorPeerId == myPeerId,
        }
    ];
  }

  /// The live community events (not already over, not dismissed), soonest
  /// first. Each map carries `id`, `title`, `place`, `startAt` (ms since
  /// epoch), `note`, `createdByName`, `createdAt`, and `mine`.
  List<Map<String, dynamic>> communityEvents() {
    grants.require(ExtensionPermission.social);
    final myPeerId = FriendService.instance.peerId ?? '';
    return [
      for (final e in FriendService.instance.communityEventsNow)
        {
          'id': e.id,
          'title': e.title,
          'place': e.place,
          'startAt': e.startAt,
          'note': e.note,
          'createdByName': e.createdByName,
          'createdAt': e.createdAt,
          'mine': e.createdBy == myPeerId,
        }
    ];
  }

  /// Writes a post on the community board and broadcasts it to friends.
  /// Returns the created post (same shape as [communityPosts]). Text is
  /// capped at 600 characters, matching the app's own limit.
  Future<Map<String, dynamic>> postCommunityPost(String text,
      {bool announcement = false}) async {
    grants.require(ExtensionPermission.social);
    final clean = text.trim();
    if (clean.isEmpty) throw ArgumentError('post text must not be empty');
    final post = await FriendService.instance.postCommunityPost(
      communityId: 'local',
      text: clean,
      announcement: announcement,
    );
    return {
      'id': post.id,
      'authorName': post.authorName,
      'authorHandle': post.authorHandle,
      'text': post.text,
      'createdAt': post.createdAt,
      'announcement': post.announcement,
      'mine': true,
    };
  }

  /// Posts a community event and broadcasts it. `startAt` is ms since epoch
  /// and must be in the future. Returns the created event (same shape as
  /// [communityEvents]).
  Future<Map<String, dynamic>> postCommunityEvent({
    required String title,
    required int startAt,
    String place = '',
    String note = '',
  }) async {
    grants.require(ExtensionPermission.social);
    final cleanTitle = title.trim();
    if (cleanTitle.isEmpty) throw ArgumentError('event title must not be empty');
    if (startAt <= DateTime.now().millisecondsSinceEpoch) {
      throw ArgumentError('event startAt must be in the future');
    }
    final event = await FriendService.instance.postCommunityEvent(
      communityId: 'local',
      title: cleanTitle,
      place: place.trim(),
      startAt: startAt,
      note: note.trim(),
    );
    return {
      'id': event.id,
      'title': event.title,
      'place': event.place,
      'startAt': event.startAt,
      'note': event.note,
      'createdByName': event.createdByName,
      'createdAt': event.createdAt,
      'mine': true,
    };
  }

  /// Deletes one of our own posts (broadcast to friends), or hides someone
  /// else's post on this phone.
  Future<void> removeCommunityPost(String id) async {
    grants.require(ExtensionPermission.social);
    if (id.isEmpty) throw ArgumentError('post id must not be empty');
    final mine = FriendService.instance.communityPostsNow
        .any((p) => p.id == id && p.authorPeerId == _myPeerId);
    if (mine) {
      await FriendService.instance.removeCommunityPost(id);
    } else {
      await FriendService.instance.dismissCommunityPost(id);
    }
  }

  /// Cancels one of our own events (broadcast), or hides someone else's
  /// event on this phone.
  Future<void> removeCommunityEvent(String id) async {
    grants.require(ExtensionPermission.social);
    if (id.isEmpty) throw ArgumentError('event id must not be empty');
    final mine = FriendService.instance.communityEventsNow
        .any((e) => e.id == id && e.createdBy == _myPeerId);
    if (mine) {
      await FriendService.instance.removeCommunityEvent(id);
    } else {
      await FriendService.instance.dismissCommunityEvent(id);
    }
  }

  String get _myPeerId => FriendService.instance.peerId ?? '';

  /// Logs a line to the extension's own log ring (for the manager screen).
  void log(String message) {
    ExtensionLog.instance.add(extensionId, message);
  }

  // ---- feed (public posts and stories) ----
  //
  // Public posts last 24 hours and are broadcast to anyone on BuckMe.
  // Stories are place-tied posts that last 24 hours too. Extensions see the
  // same feed the Feed screen builds, and can publish with the same
  // limits. Only with the `feed` permission.

  /// The visible public feed, newest first: moments from the user's own
  /// transactions, posts and stories, exactly what the Feed screen shows.
  /// Each map carries `id`, `kind` (story | post | saving | goal | ...),
  /// `title`, `body`, `authorName`, `authorHandle`, `amount`, `createdAt`
  /// (ms since epoch) and `mine`.
  List<Map<String, dynamic>> feedMoments() {
    grants.require(ExtensionPermission.feed);
    return [
      for (final m in FeedService.build())
        {
          'id': m.id,
          'kind': m.kind.name,
          'title': m.title,
          'body': m.body,
          'authorName': m.authorName,
          'authorHandle': m.authorHandle,
          'amount': m.amount,
          'createdAt': m.createdAt,
          'mine': m.mine,
        }
    ];
  }

  /// The public posts (24h lifetime), newest first. `image` is a base64
  /// JPEG when the post has one. Only with the `feed` permission.
  List<Map<String, dynamic>> posts() {
    grants.require(ExtensionPermission.feed);
    return [
      for (final p in AppData.instance.allPosts)
        {
          'id': p.id,
          'author': p.author,
          'authorHandle': p.authorHandle,
          'text': p.text,
          'timestamp': p.timestamp,
          'image': p.imageBase64,
          'placeName': p.placeName,
          'address': p.address,
          'mine': p.mine,
        }
    ];
  }

  /// Publishes a public post. Text up to 500 chars, `photo` an optional
  /// base64 JPEG (degraded by the host like the app does). Returns how
  /// many phones it reached directly (0 when nobody is connected; the post
  /// is still saved and relayed).
  Future<int> publishPost(String text, {String? photo}) async {
    grants.require(ExtensionPermission.feed);
    final clean = text.trim();
    if (clean.isEmpty && (photo == null || photo.isEmpty)) {
      throw ArgumentError('Add some text or a photo first');
    }
    Uint8List? bytes;
    if (photo != null && photo.isNotEmpty) {
      try {
        bytes = base64Decode(photo);
      } catch (_) {
        throw ArgumentError('photo must be base64');
      }
    }
    return PostService.instance.publish(text: clean, photo: bytes);
  }

  /// Deletes one of our own public posts (broadcast), or hides someone
  /// else's on this phone.
  Future<void> deletePost(String id) async {
    grants.require(ExtensionPermission.feed);
    if (id.isEmpty) throw ArgumentError('post id must not be empty');
    await PostService.instance.delete(id);
  }

  /// The user's own stories (24h lifetime), newest first. Only with the
  /// `feed` permission.
  List<Map<String, dynamic>> stories() {
    grants.require(ExtensionPermission.feed);
    return [
      for (final s in AppData.instance.stories)
        {
          'id': s.id,
          'placeName': s.placeName,
          'address': s.address,
          'caption': s.caption,
          'timestamp': s.timestamp,
          'image': s.imageBase64,
          'mine': s.mine,
        }
    ];
  }

  /// Publishes a story at a place. `photo` an optional base64 JPEG. Returns
  /// how many phones it reached directly.
  Future<int> publishStory({
    required String placeName,
    required String address,
    required double lat,
    required double lng,
    required String caption,
    String? photo,
  }) async {
    grants.require(ExtensionPermission.feed);
    final cleanCaption = caption.trim();
    if (cleanCaption.isEmpty && (photo == null || photo.isEmpty)) {
      throw ArgumentError('Add a caption or a photo first');
    }
    Uint8List? bytes;
    if (photo != null && photo.isNotEmpty) {
      try {
        bytes = base64Decode(photo);
      } catch (_) {
        throw ArgumentError('photo must be base64');
      }
    }
    return StoryService.instance.publish(
      place: StoryPlace.other,
      placeName: placeName.trim(),
      address: address.trim(),
      lat: lat,
      lng: lng,
      caption: cleanCaption,
      photo: bytes,
    );
  }

  /// Deletes one of our own stories (broadcast), or hides someone else's.
  Future<void> deleteStory(String id) async {
    grants.require(ExtensionPermission.feed);
    if (id.isEmpty) throw ArgumentError('story id must not be empty');
    await StoryService.instance.delete(id);
  }

  // ---- chat (direct messages, friends, groups) ----
  //
  // The sensitive one: an extension with `chat` can read conversations and
  // send as the user. The manifest prompt says exactly that. Only with the
  // `chat` permission.

  /// The friend list. Each map carries `id`, `name`, `username`, `peerId`,
  /// `lastSeen` (ms since epoch or null), `pending`.
  List<Map<String, dynamic>> friends() {
    grants.require(ExtensionPermission.chat);
    return [
      for (final f in AppData.instance.friends)
        {
          'id': f.id,
          'name': f.name,
          'username': f.username,
          'peerId': f.peerId,
          'lastSeen': f.lastSeen,
          'pending': f.pending,
        }
    ];
  }

  /// Adds a friend by peer id. Returns true when the invite was sent.
  Future<bool> addFriend(String peerId, {String? name}) async {
    grants.require(ExtensionPermission.chat);
    final clean = peerId.trim();
    if (clean.isEmpty) throw ArgumentError('peerId must not be empty');
    return FriendService.instance.addFriend(clean, name: name);
  }

  /// Removes a friend by peer id.
  Future<void> removeFriend(String peerId) async {
    grants.require(ExtensionPermission.chat);
    final clean = peerId.trim();
    final friend = AppData.instance.friends
        .where((f) => f.peerId == clean)
        .firstOrNull;
    if (friend == null) throw ArgumentError('not a friend: $clean');
    await FriendService.instance.removeFriend(friend);
  }

  /// Sends a nudge (vibrate/sound) to a friend. Returns true when sent.
  Future<bool> nudge(String peerId) async {
    grants.require(ExtensionPermission.chat);
    final clean = peerId.trim();
    if (clean.isEmpty) throw ArgumentError('peerId must not be empty');
    return FriendService.instance.nudge(clean);
  }

  /// The message threads, one map per friend: `peerId`, `name`,
  /// `unread`, `lastText`, `lastTimestamp`, and the messages themselves
  /// (`messages`: list of `id`, `authorName`, `text`, `timestamp`, `mine`,
  /// `read`, `attachmentKind`).
  List<Map<String, dynamic>> conversations() {
    grants.require(ExtensionPermission.chat);
    final byPeer = <String, List<DirectMessage>>{};
    for (final m in AppData.instance.messages) {
      if (m.groupId.isNotEmpty) continue;
      byPeer.putIfAbsent(m.peerId, () => []).add(m);
    }
    final friends = {
      for (final f in AppData.instance.friends) f.peerId: f,
    };
    final out = <Map<String, dynamic>>[];
    for (final entry in byPeer.entries) {
      final msgs = entry.value
        ..sort((a, b) => a.timestamp.compareTo(b.timestamp));
      final friend = friends[entry.key];
      out.add({
        'peerId': entry.key,
        'name': friend?.name ?? msgs.last.authorName,
        'unread': msgs.where((m) => !m.mine && !m.read).length,
        'lastText': msgs.last.text,
        'lastTimestamp': msgs.last.timestamp,
        'messages': [
          for (final m in msgs)
            {
              'id': m.id,
              'authorName': m.authorName,
              'text': m.text,
              'timestamp': m.timestamp,
              'mine': m.mine,
              'read': m.read,
              'attachmentKind': m.attachmentKind,
            }
        ],
      });
    }
    out.sort((a, b) =>
        (b['lastTimestamp'] as int).compareTo(a['lastTimestamp'] as int));
    return out;
  }

  /// The messages in one conversation, oldest first (same message shape as
  /// [conversations]).
  List<Map<String, dynamic>> messages(String peerId) {
    grants.require(ExtensionPermission.chat);
    final clean = peerId.trim();
    return [
      for (final m in AppData.instance.messages
          .where((m) => m.groupId.isEmpty && m.peerId == clean)
          .toList()
        ..sort((a, b) => a.timestamp.compareTo(b.timestamp)))
        {
          'id': m.id,
          'authorName': m.authorName,
          'text': m.text,
          'timestamp': m.timestamp,
          'mine': m.mine,
          'read': m.read,
          'attachmentKind': m.attachmentKind,
        }
    ];
  }

  /// Sends a direct message to a friend. Returns true when it was handed
  /// to the network (the message is saved either way).
  Future<bool> sendMessage(String peerId, String text) async {
    grants.require(ExtensionPermission.chat);
    final to = peerId.trim();
    final clean = text.trim();
    if (to.isEmpty) throw ArgumentError('peerId must not be empty');
    if (clean.isEmpty) throw ArgumentError('text must not be empty');
    if (clean.length > DirectMessage.maxLength) {
      throw ArgumentError('text too long (max ${DirectMessage.maxLength})');
    }
    return FriendService.instance.sendMessage(to, clean);
  }

  /// The user's group chats. Each map carries `id`, `name`, `description`,
  /// `memberPeerIds`, `adminPeerIds`, `createdBy`, `createdAt`, and the
  /// last message text when there is one.
  List<Map<String, dynamic>> groups() {
    grants.require(ExtensionPermission.chat);
    return [
      for (final g in AppData.instance.groups)
        {
          'id': g.id,
          'name': g.name,
          'description': g.description,
          'memberPeerIds': g.memberPeerIds,
          'adminPeerIds': g.adminPeerIds,
          'createdBy': g.createdBy,
          'createdAt': g.createdAt,
        }
    ];
  }

  /// Creates a group with the given member peer ids (the user is added
  /// automatically). Returns the created group, or throws when the name is
  /// empty or fewer than one other member was given.
  Future<Map<String, dynamic>> createGroup(String name,
      {List<String> members = const [], String description = ''}) async {
    grants.require(ExtensionPermission.chat);
    final clean = name.trim();
    if (clean.isEmpty) throw ArgumentError('group name must not be empty');
    if (members.isEmpty) {
      throw ArgumentError('a group needs at least one other member');
    }
    final group = await FriendService.instance.createGroup(clean, members,
        description: description);
    if (group == null) throw Exception('The group could not be created');
    return {
      'id': group.id,
      'name': group.name,
      'description': group.description,
      'memberPeerIds': group.memberPeerIds,
      'adminPeerIds': group.adminPeerIds,
      'createdBy': group.createdBy,
      'createdAt': group.createdAt,
    };
  }

  /// Sends a message to a group. Returns true when it was handed to the
  /// network.
  Future<bool> sendGroupMessage(String groupId, String text) async {
    grants.require(ExtensionPermission.chat);
    final clean = text.trim();
    if (clean.isEmpty) throw ArgumentError('text must not be empty');
    if (clean.length > DirectMessage.maxLength) {
      throw ArgumentError('text too long (max ${DirectMessage.maxLength})');
    }
    final group = AppData.instance.groupById(groupId.trim());
    if (group == null) throw ArgumentError('no such group: $groupId');
    return FriendService.instance.sendGroupMessage(group, clean);
  }

  /// Leaves a group.
  Future<void> leaveGroup(String groupId) async {
    grants.require(ExtensionPermission.chat);
    await FriendService.instance.leaveGroup(groupId.trim());
  }

  // ---- location ----

  /// The friends currently visible as nearby (seen in the last 30s),
  /// newest first. Each map carries `peerId`, `name`, `username` and
  /// `seenAt` (ms since epoch). Distance is not broadcast between phones
  /// unless a meetup is active, so it is not part of this surface.
  List<Map<String, dynamic>> nearbyFriends() {
    grants.require(ExtensionPermission.location);
    return [
      for (final n in FriendService.instance.nearbyNow)
        {
          'peerId': n.peerId,
          'name': n.name,
          'username': n.username,
          'seenAt': n.seenAt.millisecondsSinceEpoch,
        }
    ];
  }

  /// Runs a one-shot prompt through the user's selected local chat model.
  /// Only with the `ai` permission. Returns the model's answer, or throws
  /// when no model is ready (the extension shows the error, the host does
  /// not silently substitute its own text).
  Future<String> aiChat(String prompt) async {
    grants.require(ExtensionPermission.ai);
    final clean = prompt.trim();
    if (clean.isEmpty) throw ArgumentError('prompt must not be empty');
    if (clean.length > 4000) {
      throw ArgumentError('prompt too long (max 4000 chars)');
    }
    if (!await EdgeChatService.instance.chatReady) {
      throw Exception('No chat model is ready. Install one in AI Chat first.');
    }
    const system = 'You are BuckMe, a friendly, concise personal savings '
        'assistant for a savings app in Belize. Amounts are Belize dollars '
        '(BZ\$). Answer in 1-4 short sentences.';
    final buffer = StringBuffer();
    await for (final token
        in EdgeChatService.instance.answer(clean, system: system)) {
      buffer.write(token);
    }
    final text = buffer.toString().trim();
    if (text.isEmpty) throw Exception('The model returned an empty answer.');
    return text;
  }
}

/// The live [ExtensionHostApi] for each loaded extension id.
///
/// The generated host API wrapper embeds its extension id and calls one
/// stateless native dispatcher; the dispatcher uses this registry to route
/// each call to the right extension's API (and therefore its own grants).
/// Registering a new API for the same id replaces the old one; uninstalling
/// forgets it.
class ExtensionApiRegistry {
  ExtensionApiRegistry._();
  static final ExtensionApiRegistry instance = ExtensionApiRegistry._();

  final Map<String, ExtensionHostApi> _apis = {};

  void register(ExtensionHostApi api) {
    _apis[api.extensionId] = api;
  }

  ExtensionHostApi? lookup(String extensionId) => _apis[extensionId];

  void forget(String extensionId) {
    _apis.remove(extensionId);
  }
}

/// A small per-extension log ring, shown in the extension manager.
class ExtensionLog {
  ExtensionLog._();
  static final ExtensionLog instance = ExtensionLog._();

  static const int maxLinesPerExtension = 200;
  final Map<String, List<String>> _lines = {};

  void add(String extensionId, String message) {
    final list = _lines.putIfAbsent(extensionId, () => <String>[]);
    final clean = message.length > 500 ? message.substring(0, 500) : message;
    list.add(
        '${DateTime.now().toIso8601String()} $clean');
    if (list.length > maxLinesPerExtension) {
      list.removeRange(0, list.length - maxLinesPerExtension);
    }
  }

  List<String> forExtension(String extensionId) =>
      List.unmodifiable(_lines[extensionId] ?? const <String>[]);

  void clear(String extensionId) => _lines.remove(extensionId);
}
