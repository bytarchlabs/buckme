// Friends over peer-to-peer WebRTC (flutter_peer) plus a small UDP beacon for
// discovering friends on the same Wi-Fi.
//
// Signaling goes through the public PeerJS server. Once a data connection is
// open, everything (friend requests, stories, photos) travels directly
// between phones as JSON messages.
//
// Discovery: each device broadcasts a tiny UDP packet (its peer id + name) on
// the LAN; nearby devices listen and list whoever they hear. No server is
// involved in finding someone next to you.

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_peer/flutter_peer.dart';
import 'package:uuid/uuid.dart';

import 'package:buckme_savings/data/app_data.dart';
import 'package:buckme_savings/models/social.dart';

/// A peer seen on the local network.
class NearbyFriend {
  NearbyFriend({required this.peerId, required this.name, required this.seenAt});
  final String peerId;
  final String name;
  final DateTime seenAt;

  bool get fresh => DateTime.now().difference(seenAt).inSeconds < 30;
}

/// Wire message between friends.
class _Wire {
  static const hello = 'hello';
  static const friendRequest = 'friend_request';
  static const friendAccept = 'friend_accept';
  static const story = 'story';
}

class FriendService {
  FriendService._();
  static final FriendService instance = FriendService._();

  static const int beaconPort = 47311;
  static const int peerPort = 443;
  static const String peerHost = '0.peerjs.com';

  Peer? _peer;
  String? _peerId;
  bool _started = false;
  String _myName = 'BuckMe user';

  final Map<String, DataConnection> _connections = {};
  final Map<String, NearbyFriend> _nearby = {};
  RawDatagramSocket? _beacon;
  Timer? _beaconTimer;
  Timer? _cleanupTimer;

  final _ready = Completer<void>();
  final _statusController = StreamController<String>.broadcast();
  final _nearbyController =
      StreamController<List<NearbyFriend>>.broadcast();
  final _storyController = StreamController<Story>.broadcast();
  final _friendController = StreamController<Friend>.broadcast();
  StreamSubscription<Story>? _storySub;
  StreamSubscription<Friend>? _friendSub;

  Future<void> _saveIncomingStory(Story story) async {
    final list = List<Story>.from(AppData.instance.stories)
      ..removeWhere((s) => s.id == story.id)
      ..insert(0, story.copyWith(mine: false));
    await AppData.instance.setStories(list);
  }

  /// The peer id, once the signaling connection is open.
  String? get peerId => _peerId;
  bool get started => _started;

  /// Status lines for the UI ("Connecting…", "Online as …").
  Stream<String> get status => _statusController.stream;

  /// Nearby peers, updated as beacons arrive or expire.
  Stream<List<NearbyFriend>> get nearby => _nearbyController.stream;
  List<NearbyFriend> get nearbyNow =>
      _nearby.values.where((n) => n.fresh).toList();

  /// Stories friends sent us.
  Stream<Story> get incomingStories => _storyController.stream;

  /// Friends that were added/updated by an incoming message.
  Stream<Friend> get friendUpdates => _friendController.stream;

  /// Connects to the signaling server and starts listening. Safe to call
  /// more than once. Uses the saved peer id so friends keep reaching us.
  Future<String?> start({String? name}) async {
    if (name != null && name.trim().isNotEmpty) _myName = name.trim();
    if (_started) {
      if (_ready.isCompleted) return _peerId;
      try {
        await _ready.future.timeout(const Duration(seconds: 20));
      } catch (_) {
        return null;
      }
      return _peerId;
    }
    _started = true;
    _statusController.add('Connecting…');
    final saved = AppData.instance.peerId;
    final id = saved.isNotEmpty
        ? saved
        : 'buckme-${const Uuid().v4().replaceAll('-', '').substring(0, 16)}';
    final peer = Peer(
      id: id,
      host: peerHost,
      port: peerPort,
      secure: true,
    );
    _peer = peer;
    peer.onOpen((openedId) {
      _peerId = openedId;
      if (!_ready.isCompleted) _ready.complete();
      _statusController.add('Online as $openedId');
      AppData.instance.setPeerId(openedId);
    });
    peer.onError((error) {
      _statusController.add('Network error: $error');
      // Don't poison the ready future: a later open still works, and the
      // caller gets null now instead of a permanent error.
      if (!_ready.isCompleted) _ready.complete();
    });
    peer.onDisconnected(() {
      _statusController.add('Disconnected');
    });
    peer.onConnection(_handleIncoming);
    // Save stories friends send as they arrive.
    _storySub ??= _storyController.stream.listen((story) {
      unawaited(_saveIncomingStory(story));
    });
    _friendSub ??= _friendController.stream.listen((friend) {
      _upsertFriend(friend);
    });
    unawaited(_startBeacon());
    _startCleanup();
    try {
      await _ready.future.timeout(const Duration(seconds: 20));
    } catch (e) {
      _statusController.add('Could not connect: $e');
      return null;
    }
    return _peerId;
  }

  void _handleIncoming(DataConnection conn) {
    conn.onData((data) => _handleMessage(conn, data));
    conn.onOpen(() {
      _connections[conn.peerId] = conn;
    });
  }

  /// Opens (or reuses) a data connection to [peerId].
  Future<DataConnection?> connect(String peerId) async {
    final existing = _connections[peerId];
    if (existing != null && existing.isOpen) return existing;
    final peer = _peer;
    if (peer == null) return null;
    final conn = peer.connect(peerId);
    final opened = Completer<bool>();
    conn.onOpen(() {
      _connections[peerId] = conn;
      if (!opened.isCompleted) opened.complete(true);
    });
    conn.onData((data) => _handleMessage(conn, data));
    try {
      final ok = await opened.future.timeout(const Duration(seconds: 15));
      return ok ? conn : null;
    } catch (_) {
      return null;
    }
  }

  Future<bool> sendTo(String peerId, Map<String, dynamic> message) async {
    final conn = await connect(peerId);
    if (conn == null) return false;
    try {
      conn.send(jsonEncode(message));
      return true;
    } catch (_) {
      return false;
    }
  }

  // ---- messages ----

  void _handleMessage(DataConnection conn, dynamic data) {
    try {
      final raw = data is String ? data : utf8.decode(data as Uint8List);
      final msg = jsonDecode(raw);
      if (msg is! Map) return;
      final map = Map<String, dynamic>.from(msg);
      final from = conn.peerId;
      switch (map['type']) {
        case _Wire.hello:
          break;
        case _Wire.friendRequest:
          final name = map['name']?.toString() ?? 'Friend';
          final friend = Friend(
            id: from,
            name: name,
            peerId: from,
            lastSeen: DateTime.now().millisecondsSinceEpoch,
          );
          // Auto-accept: reply so both sides are friends, and record them.
          _upsertFriend(friend);
          _friendController.add(friend);
          unawaited(sendTo(from, {
            'type': _Wire.friendAccept,
            'name': _myName,
          }));
        case _Wire.friendAccept:
          final name = map['name']?.toString() ?? 'Friend';
          final known = _friendByPeer(from);
          final friend = (known ??
                  Friend(id: from, name: name, peerId: from))
              .copyWith(
            name: known == null ? name : known.name,
            pending: false,
            lastSeen: DateTime.now().millisecondsSinceEpoch,
          );
          _upsertFriend(friend);
          _friendController.add(friend);
        case _Wire.story:
          final json = map['story'];
          if (json is Map) {
            final story = Story.fromJson(Map<String, dynamic>.from(json));
            final known = _friendByPeer(from);
            final named = story.copyWith(mine: false);
            _storyController.add(named);
            // Remember the sender so the feed can show who it is.
            if (known == null) {
              _upsertFriend(Friend(
                id: from,
                name: story.author,
                peerId: from,
                lastSeen: DateTime.now().millisecondsSinceEpoch,
              ));
            } else {
              _upsertFriend(known.copyWith(
                  lastSeen: DateTime.now().millisecondsSinceEpoch));
            }
          }
      }
    } catch (_) {
      // Ignore malformed messages: a peer channel is untrusted input.
    }
  }

  Friend? _friendByPeer(String peerId) {
    for (final f in AppData.instance.friends) {
      if (f.peerId == peerId) return f;
    }
    return null;
  }

  void _upsertFriend(Friend friend) {
    final list = List<Friend>.from(AppData.instance.friends);
    final i = list.indexWhere((f) => f.peerId == friend.peerId);
    if (i >= 0) {
      list[i] = friend;
    } else {
      list.add(friend);
    }
    AppData.instance.setFriends(list);
  }

  /// Adds a friend by peer id and sends the introduction.
  Future<bool> addFriend(String peerId, {String? name}) async {
    if (peerId.trim().isEmpty || peerId == _peerId) return false;
    final ok = await sendTo(peerId.trim(), {
      'type': _Wire.friendRequest,
      'name': _myName,
    });
    if (!ok) return false;
    final existing = _friendByPeer(peerId.trim());
    _upsertFriend((existing ??
            Friend(id: peerId.trim(), name: name ?? 'Friend', peerId: peerId.trim()))
        .copyWith(
      name: name ?? existing?.name,
      pending: existing?.pending ?? true,
      lastSeen: DateTime.now().millisecondsSinceEpoch,
    ));
    return true;
  }

  Future<void> removeFriend(Friend friend) async {
    final list = List<Friend>.from(AppData.instance.friends)
      ..removeWhere((f) => f.peerId == friend.peerId);
    await AppData.instance.setFriends(list);
  }

  /// Sends [story] (with its degraded photo already embedded) to every friend.
  /// Returns how many friends received it.
  Future<int> shareStory(Story story) async {
    var sent = 0;
    for (final friend in AppData.instance.friends) {
      if (friend.pending) continue;
      final ok = await sendTo(friend.peerId, {
        'type': _Wire.story,
        'story': story.toJson(),
      });
      if (ok) sent++;
    }
    return sent;
  }

  // ---- local discovery beacon ----

  Future<void> _startBeacon() async {
    try {
      _beacon = await RawDatagramSocket.bind(
        InternetAddress.anyIPv4,
        beaconPort,
        reuseAddress: true,
        reusePort: true,
      );
      _beacon!.broadcastEnabled = true;
      _beacon!.listen((event) {
        if (event != RawSocketEvent.read) return;
        final dg = _beacon!.receive();
        if (dg == null) return;
        try {
          final msg = jsonDecode(utf8.decode(dg.data));
          if (msg is! Map) return;
          final id = msg['id']?.toString() ?? '';
          if (id.isEmpty || id == _peerId) return;
          _nearby[id] = NearbyFriend(
            peerId: id,
            name: msg['name']?.toString() ?? 'BuckMe user',
            seenAt: DateTime.now(),
          );
          _nearbyController.add(nearbyNow);
        } catch (_) {}
      });
      // Announce ourselves a few times per minute.
      void announce() {
        final id = _peerId;
        if (id == null) return;
        try {
          final payload =
              utf8.encode(jsonEncode({'id': id, 'name': _myName}));
          _beacon!.send(
            payload,
            InternetAddress('255.255.255.255'),
            beaconPort,
          );
        } catch (_) {}
      }

      _beaconTimer = Timer.periodic(const Duration(seconds: 5), (_) => announce());
      announce();
    } catch (_) {
      // Discovery is optional: without it, friends are added by id.
    }
  }

  void _startCleanup() {
    _cleanupTimer ??= Timer.periodic(const Duration(seconds: 15), (_) {
      final before = _nearby.length;
      _nearby.removeWhere((_, n) => !n.fresh);
      if (_nearby.length != before) _nearbyController.add(nearbyNow);
    });
  }

  Future<void> dispose() async {
    _beaconTimer?.cancel();
    _cleanupTimer?.cancel();
    _beacon?.close();
    _beacon = null;
    for (final c in _connections.values) {
      c.close();
    }
    _connections.clear();
    _peer?.destroy();
    _peer = null;
    _started = false;
  }
}
