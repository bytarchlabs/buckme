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

import 'package:battery_plus/battery_plus.dart';
import 'package:flutter_peer/flutter_peer.dart';
import 'package:geolocator/geolocator.dart';
import 'package:latlong2/latlong.dart';
import 'package:cryptography/cryptography.dart';
import 'package:uuid/uuid.dart';
import 'package:vibration/vibration.dart';

import 'package:buckme_savings/data/app_data.dart';
import 'package:buckme_savings/models/bulk_pool.dart';
import 'package:buckme_savings/models/carpool.dart';
import 'package:buckme_savings/models/deal.dart';
import 'package:buckme_savings/models/event_room.dart';
import 'package:buckme_savings/models/errand.dart';
import 'package:buckme_savings/models/price_entry.dart';
import 'package:buckme_savings/models/meetup.dart';
import 'package:buckme_savings/models/message.dart';
import 'package:buckme_savings/models/post.dart';
import 'package:buckme_savings/models/presence.dart';
import 'package:buckme_savings/models/receipt_split.dart';
import 'package:buckme_savings/models/relay.dart';
import 'package:buckme_savings/models/social.dart';
import 'package:buckme_savings/models/community.dart';
import 'package:buckme_savings/models/help_request.dart';
import 'package:buckme_savings/models/safety_check_in.dart';
import 'package:buckme_savings/services/no_spend_service.dart';
import 'package:buckme_savings/services/notification_service.dart';
import 'package:buckme_savings/services/peer_crypto.dart';
import 'package:buckme_savings/services/relay_store.dart';
import 'package:buckme_savings/services/route_cache_service.dart';
import 'package:buckme_savings/services/chat_media_service.dart';

/// A peer seen on the local network.
class NearbyFriend {
  NearbyFriend({
    required this.peerId,
    required this.name,
    this.username = '',
    required this.seenAt,
  });
  final String peerId;
  final String name;

  /// The peer's own username (without @), when they have set one.
  final String username;
  final DateTime seenAt;

  bool get fresh => DateTime.now().difference(seenAt).inSeconds < 30;
}

/// Wire message between friends.
class _Wire {
  static const hello = 'hello';
  static const friendRequest = 'friend_request';
  static const friendAccept = 'friend_accept';
  static const story = 'story';
  static const storyRemove = 'story_remove';
  static const post = 'post';
  static const postRemove = 'post_remove';
  static const dm = 'dm';
  static const presence = 'presence';
  static const nudge = 'nudge';
  static const meetup = 'meetup';
  static const meetupClear = 'meetup_clear';
  static const meetupEta = 'meetup_eta';
  static const meetupEvent = 'meetup_event';
  static const relay = 'relay';
  static const room = 'room';
  static const roomPin = 'room_pin';
  static const roomLeave = 'room_leave';
  static const deal = 'deal';
  static const dealRemove = 'deal_remove';
  static const price = 'price';
  static const priceRemove = 'price_remove';
  static const errand = 'errand';
  static const errandRemove = 'errand_remove';
  static const carpool = 'carpool';
  static const carpoolRemove = 'carpool_remove';
  static const pool = 'pool';
  static const poolRemove = 'pool_remove';
  static const split = 'split';
  static const splitRemove = 'split_remove';
  static const cheer = 'cheer';
  static const key = 'key';
  static const sealed = 'sealed';
  static const groupInvite = 'group_invite';
  static const groupLeave = 'group_leave';
  static const groupRemove = 'group_remove';
  static const communityPost = 'community_post';
  static const communityPostRemove = 'community_post_remove';
  static const communityEvent = 'community_event';
  static const communityEventRemove = 'community_event_remove';
  static const help = 'help';
  static const helpRemove = 'help_remove';
  static const reaction = 'reaction';
  static const safetyAlert = 'safety_alert';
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
  final Map<String, FriendPresence> _presence = {};
  /// Everyone's distance/ETA to the active meetup, keyed by peer id.
  final Map<String, MeetupEta> _meetupEtas = {};
  /// Whether we're currently inside the meetup radius, per pin id.
  final Map<String, bool> _insideMeetup = {};
  /// Gossip relay: envelopes waiting to be forwarded and ids already seen.
  List<RelayEnvelope> _relayQueue = [];
  Map<String, int> _relaySeen = {};
  int _relayCounter = 0;
  bool _relayLoaded = false;
  /// Event room members by room code, then peer id.
  final Map<String, Map<String, RoomMember>> _roomMembers = {};
  final _roomController = StreamController<Map<String, Map<String, RoomMember>>>.broadcast();
  final _roomUpdateController = StreamController<EventRoom>.broadcast();
  /// Deal ids removed or dismissed on this phone; ignored if they come back.
  final Set<String> _dealsRemoved = {};
  final _dealController = StreamController<List<DealPin>>.broadcast();
  /// Price entries removed or dismissed on this phone.
  final Set<String> _pricesRemoved = {};
  final _priceController = StreamController<List<PriceEntry>>.broadcast();
  /// Errand ids removed or dismissed on this phone.
  final Set<String> _errandsRemoved = {};
  final _errandController = StreamController<List<Errand>>.broadcast();
  /// Carpool ride ids removed or dismissed on this phone.
  final Set<String> _carpoolsRemoved = {};
  final _carpoolController = StreamController<List<CarpoolRide>>.broadcast();
  /// Bulk pool ids removed or dismissed on this phone.
  final Set<String> _poolsRemoved = {};
  final _poolController = StreamController<List<BulkPool>>.broadcast();

  /// Test hook: forgets every dismissal so seeded data shows up in the
  /// live lists and the feed again.
  void debugResetDismissalsForTest() {
    _dealsRemoved.clear();
    _pricesRemoved.clear();
    _errandsRemoved.clear();
    _carpoolsRemoved.clear();
    _poolsRemoved.clear();
    _splitsRemoved.clear();
    _communityRemoved.clear();
    _helpRemoved.clear();
  }
  /// Receipt split ids removed or dismissed on this phone.
  final Set<String> _splitsRemoved = {};
  final _splitController = StreamController<List<ReceiptSplit>>.broadcast();
  /// Cheers friends sent us for our moments, keyed by moment id.
  final Map<String, int> _cheerCounts = {};
  final _cheerController = StreamController<Map<String, int>>.broadcast();
  /// Group chats received from friends.
  final _groupController = StreamController<ChatGroup>.broadcast();
  /// Community posts and events received from friends or the relay.
  final _communityPostController = StreamController<List<CommunityPost>>.broadcast();
  final _communityEventController = StreamController<List<CommunityEvent>>.broadcast();
  final Set<String> _communityRemoved = {};
  /// Help requests received from friends or the relay.
  final _helpController = StreamController<List<HelpRequest>>.broadcast();
  final Set<String> _helpRemoved = {};
  /// Safety check-ins armed on this phone.
  final _safetyController = StreamController<List<SafetyCheckIn>>.broadcast();
  Timer? _safetyTimer;
  RawDatagramSocket? _beacon;
  Timer? _beaconTimer;
  Timer? _cleanupTimer;
  Timer? _heartbeatTimer;

  final _ready = Completer<void>();
  final _statusController = StreamController<String>.broadcast();
  /// Derived AES keys per peer id, so we don't re-run HKDF per message.
  final Map<String, SecretKey> _sessionKeys = {};
  /// Public keys we've learned, keyed by peer id (base64, 32 bytes).
  final Map<String, String> _peerKeys = {};
  /// This device's long-lived identity (lazily created).
  PeerIdentity? _identity;
  final _nearbyController =
      StreamController<List<NearbyFriend>>.broadcast();
  final _storyController = StreamController<Story>.broadcast();
  /// Public posts received from any peer (friend or not) or via the relay.
  final _postController = StreamController<Post>.broadcast();
  /// Post ids already handled this run, so direct + relayed copies alert once.
  final Set<String> _postsSeen = {};
  /// Story ids already handled this run, so direct + relayed copies alert once.
  final Set<String> _storiesSeen = {};
  /// Story ids removed here or by their author; ignored if they come back.
  final Set<String> _storiesRemoved = {};
  /// Post ids removed here or by their author; ignored if they come back.
  final Set<String> _postsRemoved = {};
  /// Private messages received from friends.
  final _messageController = StreamController<DirectMessage>.broadcast();
  final _friendController = StreamController<Friend>.broadcast();
  final _presenceController =
      StreamController<Map<String, FriendPresence>>.broadcast();
  final _nudgeController = StreamController<String>.broadcast();
  final _meetupController = StreamController<MeetupPin?>.broadcast();
  final _meetupEtaController = StreamController<Map<String, MeetupEta>>.broadcast();
  final _meetupEventController = StreamController<MeetupEvent>.broadcast();
  StreamSubscription<Friend>? _friendSub;

  /// Deep link scheme for invite links (buckme://add?id=…&name=…).
  static const String inviteScheme = 'buckme';

  /// The peer id, once the signaling connection is open.
  String? get peerId => _peerId;

  /// The display name we broadcast to friends.
  String get myName => _myName;
  bool get started => _started;

  /// Status lines for the UI ("Connecting…", "Online as …").
  Stream<String> get status => _statusController.stream;

  /// Nearby peers, updated as beacons arrive or expire.
  Stream<List<NearbyFriend>> get nearby => _nearbyController.stream;
  List<NearbyFriend> get nearbyNow =>
      _nearby.values.where((n) => n.fresh).toList();

  /// Stories friends sent us.
  Stream<Story> get incomingStories => _storyController.stream;

  /// Public posts received from any phone (no friendship needed).
  Stream<Post> get incomingPosts => _postController.stream;

  /// Private messages received from friends.
  Stream<DirectMessage> get incomingMessages => _messageController.stream;

  /// Friends that were added/updated by an incoming message.
  Stream<Friend> get friendUpdates => _friendController.stream;

  /// Live presence of every friend we've heard from.
  Stream<Map<String, FriendPresence>> get presenceUpdates =>
      _presenceController.stream;
  Map<String, FriendPresence> get presenceNow => Map.unmodifiable(_presence);
  FriendPresence? presenceOf(String peerId) => _presence[peerId];

  /// Nudges ("where are you?") received from friends.
  Stream<String> get nudges => _nudgeController.stream;

  /// A shareable invite link for this user.
  String inviteLink() {
    final id = _peerId ?? AppData.instance.peerId;
    final name = Uri.encodeComponent(_myName);
    final handle = Uri.encodeComponent(AppData.instance.userHandle);
    return '$inviteScheme://add?id=${Uri.encodeComponent(id)}&name=$name'
        '${handle.isEmpty ? '' : '&handle=$handle'}';
  }

  /// Parses a buckme://add?id=…&name=…&handle=… link. Returns null when it
  /// isn't one.
  static ({String peerId, String name, String handle})? parseInvite(
      String link) {
    try {
      final uri = Uri.parse(link.trim());
      if (uri.scheme != inviteScheme || uri.host != 'add') return null;
      final id = uri.queryParameters['id'] ?? '';
      if (id.isEmpty) return null;
      return (
        peerId: id,
        name: uri.queryParameters['name'] ?? 'Friend',
        handle: uri.queryParameters['handle'] ?? '',
      );
    } catch (_) {
      return null;
    }
  }

  /// Sends a nudge (vibrate/sound) to [peerId].
  Future<bool> nudge(String peerId) =>
      sendEncrypted(peerId, {'type': _Wire.nudge, 'name': _myName});

  /// Meetup pins received from friends (null = the meetup was cleared).
  Stream<MeetupPin?> get meetupUpdates => _meetupController.stream;

  /// Everyone's ETA to the active meetup, keyed by peer id.
  Stream<Map<String, MeetupEta>> get meetupEtaUpdates =>
      _meetupEtaController.stream;
  Map<String, MeetupEta> get meetupEtasNow => Map.unmodifiable(_meetupEtas);

  /// Arrival/departure events around the meetup pin (ours and friends').
  Stream<MeetupEvent> get meetupEvents => _meetupEventController.stream;

  /// How many gossip envelopes are waiting for offline friends to reconnect.
  int get relayPending => _relayQueue.length;
  bool get relayLoaded => _relayLoaded;

  /// Loads the gossip history now (the Friends screen shows its count).
  Future<void> loadRelay() => _ensureRelayLoaded();

  /// Shares a meetup pin with every connected friend and stores it locally.
  Future<void> shareMeetup(MeetupPin pin) async {
    await AppData.instance.setMeetup(pin);
    _meetupEtas.clear();
    _insideMeetup.remove(pin.id);
    _meetupEtaController.add(meetupEtasNow);
    for (final peerId in _connections.keys.toList()) {
      await sendEncrypted(peerId, {'type': _Wire.meetup, ...pin.toJson()});
    }
    await _relayMessage({'type': 'meetup', ...pin.toJson()});
  }

  /// Clears the meetup locally and tells friends.
  Future<void> clearMeetup() async {
    await AppData.instance.setMeetup(null);
    _meetupEtas.clear();
    _insideMeetup.clear();
    _meetupEtaController.add(meetupEtasNow);
    for (final peerId in _connections.keys.toList()) {
      await sendEncrypted(peerId, {'type': _Wire.meetupClear});
    }
    _meetupController.add(null);
  }

  /// Computes our own distance/ETA to the active meetup and broadcasts it.
  /// Called by the heartbeat, so the group sees live ETAs.
  Future<void> publishMyEta() async {
    final pin = AppData.instance.meetup;
    if (pin == null || !pin.isLive) return;
    Position? p;
    try {
      p = await Geolocator.getLastKnownPosition() ??
          await Geolocator.getCurrentPosition(
              desiredAccuracy: LocationAccuracy.medium,
              timeLimit: const Duration(seconds: 5));
    } catch (_) {}
    if (p == null) return;
    final meters = Geolocator.distanceBetween(
        p.latitude, p.longitude, pin.lat, pin.lng);
    // OSRM driving estimate when online; 30 km/h town average otherwise.
    final drive = await _driveMinutes(
            LatLng(p.latitude, p.longitude), LatLng(pin.lat, pin.lng)) ??
        (meters / 1000 / 30 * 60).round().clamp(1, 9999).toInt();
    final eta = MeetupEta(
      pinId: pin.id,
      peerId: _peerId ?? AppData.instance.peerId,
      name: _myName,
      distanceMeters: meters,
      driveMinutes: drive,
      updatedAt: DateTime.now().millisecondsSinceEpoch,
    );
    _meetupEtas[eta.peerId] = eta;
    _meetupEtaController.add(meetupEtasNow);
    _checkMeetupGeofence(pin, eta.peerId, eta.name, eta.distanceMeters);
    for (final conn in _connections.values) {
      if (!conn.isOpen) continue;
      unawaited(sendEncrypted(
        conn.peerId,
        {'type': _Wire.meetupEta, ...eta.toJson()},
      ));
    }
  }

  /// Fires ARRIVED / LEFT once when a distance crosses the meetup radius,
  /// and relays the event to friends.
  void _checkMeetupGeofence(
      MeetupPin pin, String peerId, String name, double meters) {
    final inside = meters <= MeetupEvent.radiusMeters;
    final wasInside = _insideMeetup[pin.id];
    _insideMeetup[pin.id] = inside;
    // Unknown before = no event, just remember the state.
    if (wasInside == null || wasInside == inside) return;
    final event = MeetupEvent(
      pinId: pin.id,
      peerId: peerId,
      name: name,
      arrived: inside,
      at: DateTime.now().millisecondsSinceEpoch,
    );
    _meetupEventController.add(event);
    for (final conn in _connections.values) {
      if (!conn.isOpen) continue;
      unawaited(sendEncrypted(
        conn.peerId,
        {'type': _Wire.meetupEvent, ...event.toJson()},
      ));
    }
  }

  /// Keeps the meetup arrival check in sync with the live GPS feed: the map
  /// screen forwards every position update, so ARRIVED/LEFT fires as you
  /// cross the radius instead of waiting for the 30 s heartbeat.
  void watchLivePosition(Position p) {
    final pin = AppData.instance.meetup;
    if (pin == null || !pin.isLive) return;
    final meters =
        Geolocator.distanceBetween(p.latitude, p.longitude, pin.lat, pin.lng);
    _checkMeetupGeofence(
        pin, _peerId ?? AppData.instance.peerId, _myName, meters);
  }

  /// Driving time in minutes between two points (OSRM), or null offline.
  Future<int?> _driveMinutes(LatLng from, LatLng to) async {
    try {
      final path = await RouteCacheService.instance.route(from, to);
      if (path.length < 2) return null;
      const distance = Distance();
      var meters = 0.0;
      for (var i = 0; i < path.length - 1; i++) {
        meters += distance.as(LengthUnit.Meter, path[i], path[i + 1]);
      }
      // ~35 km/h average for town driving.
      return (meters / 1000 / 35 * 60).round().clamp(1, 9999).toInt();
    } catch (_) {
      return null;
    }
  }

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
    // flutter_peer's signaling socket can fail asynchronously (e.g. no DNS)
    // in a future it never observes; a guarded zone turns that into a status
    // line instead of an unhandled exception.
    runZonedGuarded(() {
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
    }, (error, stack) {
      _statusController.add('Network unavailable: $error');
      if (!_ready.isCompleted) _ready.complete();
    });
    // Keep friends' details fresh as they change.
    _friendSub ??= _friendController.stream.listen((friend) {
      _upsertFriend(friend);
    });
    unawaited(_startBeacon());
    _startCleanup();
    _startHeartbeat();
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
      _markOnline(conn.peerId);
      // Exchange keys as soon as a link opens, before any payload.
      unawaited(_ensureKeyExchange(conn.peerId));
      _pushSplitsTo(conn.peerId);
      // Retry private messages that never reached them.
      unawaited(_pushMessagesTo(conn.peerId));
      // Hand cached gossip (including public posts) to peers that reach us.
      unawaited(_ensureRelayLoaded().then((_) => _forwardRelay()));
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
      _markOnline(peerId);
      // Exchange keys as soon as a link opens, before any payload.
      unawaited(_ensureKeyExchange(peerId));
      // Catch a newly reachable friend up on the active meetup and my ETA.
      final pin = AppData.instance.meetup;
      if (pin != null && pin.isLive) {
        unawaited(sendEncrypted(
          peerId,
          {'type': _Wire.meetup, ...pin.toJson()},
        ));
        unawaited(publishMyEta());
      }
      // Deliver gossip they missed while offline.
      unawaited(_ensureRelayLoaded().then((_) => _forwardRelay()));
      // Catch a newly reachable friend up on the rooms we're in.
      unawaited(publishRoomPins());
      // Same for private receipt splits involving us both.
      _pushSplitsTo(peerId);
      // Retry private messages that never reached them.
      unawaited(_pushMessagesTo(peerId));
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

  // ---- end-to-end encryption ----

  /// Sends [message] to [peerId] encrypted end-to-end when we hold their
  /// public key; falls back to plaintext only while the key exchange is
  /// still in flight (first seconds of a brand-new link).
  Future<bool> sendEncrypted(
    String peerId,
    Map<String, dynamic> message,
  ) async {
    final conn = await connect(peerId);
    if (conn == null) return false;
    final key = await _sessionKeyFor(peerId);
    if (key == null) {
      // No key yet: send in the clear once, the exchange finishes shortly.
      try {
        conn.send(jsonEncode(message));
        return true;
      } catch (_) {
        return false;
      }
    }
    try {
      final sealed = await PeerCrypto.seal(jsonEncode(message), key);
      conn.send(jsonEncode({'type': _Wire.sealed, ...sealed.toWire()}));
      return true;
    } catch (_) {
      return false;
    }
  }

  /// The AES key shared with [peerId], deriving it when both sides have
  /// published keys. Null while the exchange is incomplete.
  Future<SecretKey?> _sessionKeyFor(String peerId) async {
    final cached = _sessionKeys[peerId];
    if (cached != null) return cached;
    final peerKey = _peerKeys[peerId];
    if (peerKey == null) return null;
    final identity = _identity;
    if (identity == null) return null;
    try {
      final key = await identity.sharedKey(peerKey);
      _sessionKeys[peerId] = key;
      return key;
    } catch (_) {
      return null;
    }
  }

  /// Makes sure [peerId] knows our public key and we know theirs.
  Future<void> _ensureKeyExchange(String peerId) async {
    if (peerId.isEmpty || peerId == _myPeerId) return;
    if (_peerKeys.containsKey(peerId)) return;
    _identity ??= await PeerIdentity.instance();
    final conn = _connections[peerId];
    if (conn == null || !conn.isOpen) return;
    try {
      conn.send(jsonEncode({
        'type': _Wire.key,
        'pub': _identity!.publicKeyBase64,
      }));
    } catch (_) {}
  }

  /// Records a peer's published public key and derives the shared key.
  void _applyPeerKey(String peerId, Map<String, dynamic> map) {
    final pub = map['pub']?.toString().trim() ?? '';
    if (pub.isEmpty || pub.length > 100) return;
    // A base64 key is 44 chars for 32 bytes; anything else is malformed.
    if (pub.length != 44) return;
    _peerKeys[peerId] = pub;
    _sessionKeys.remove(peerId);
  }

  // ---- messages ----

  void _handleMessage(DataConnection conn, dynamic data) {
    try {
      final raw = data is String ? data : utf8.decode(data as Uint8List);
      final msg = jsonDecode(raw);
      if (msg is! Map) return;
      final map = Map<String, dynamic>.from(msg);
      final from = conn.peerId;
      if (map['type'] == _Wire.sealed) {
        unawaited(_openSealed(conn, map));
        return;
      }
      _dispatch(conn, from, map);
    } catch (_) {
      // Ignore malformed messages: a peer channel is untrusted input.
    }
  }

  /// Runs one plaintext (or already-decrypted) wire message.
  void _dispatch(DataConnection conn, String from, Map<String, dynamic> map) {
    try {
      switch (map['type']) {
        case _Wire.hello:
          break;
        case _Wire.key:
          _applyPeerKey(from, map);
          // Reply with our key so the exchange completes in one round trip.
          unawaited(_ensureKeyExchange(from));
        case _Wire.friendRequest:
          final name = map['name']?.toString() ?? 'Friend';
          final username = map['username']?.toString() ?? '';
          final friend = Friend(
            id: from,
            name: name,
            username: username,
            peerId: from,
            lastSeen: DateTime.now().millisecondsSinceEpoch,
          );
          // Auto-accept: reply so both sides are friends, and record them.
          _upsertFriend(friend);
          _friendController.add(friend);
          unawaited(sendEncrypted(from, {
            'type': _Wire.friendAccept,
            'name': _myName,
            'username': AppData.instance.userHandle,
          }));
        case _Wire.friendAccept:
          final name = map['name']?.toString() ?? 'Friend';
          final username = map['username']?.toString() ?? '';
          final known = _friendByPeer(from);
          final friend = (known ??
                  Friend(id: from, name: name, peerId: from))
              .copyWith(
            name: known == null ? name : known.name,
            username: username.isEmpty ? known?.username : username,
            pending: false,
            lastSeen: DateTime.now().millisecondsSinceEpoch,
          );
          _upsertFriend(friend);
          _friendController.add(friend);
        case _Wire.story:
          final json = map['story'];
          if (json is Map) {
            _applyIncomingStory(
              Story.fromJson(Map<String, dynamic>.from(json)),
              from: from,
            );
          }
        case _Wire.storyRemove:
          _applyStoryRemove(
            map['id']?.toString() ?? '',
            from: from,
            authorPeerId: map['author_peer_id']?.toString(),
          );
        case _Wire.post:
          final json = map['post'];
          if (json is Map) {
            unawaited(_applyIncomingPost(
              Post.fromJson(Map<String, dynamic>.from(json)),
              from: from,
            ));
          }
        case _Wire.postRemove:
          _applyPostRemove(
            map['id']?.toString() ?? '',
            from: from,
            authorPeerId: map['author_peer_id']?.toString(),
          );
        case _Wire.dm:
          _applyIncomingMessage(map, from: from);
        case _Wire.meetup:
          final pin = MeetupPin.fromJson(map);
          if (pin.isLive) {
            unawaited(AppData.instance.setMeetup(pin));
            _meetupController.add(pin);
            _meetupEtas.clear();
            _insideMeetup.remove(pin.id);
            _meetupEtaController.add(meetupEtasNow);
            // Tell the group where I am relative to the pin right away.
            unawaited(publishMyEta());
          }
        case _Wire.meetupClear:
          unawaited(AppData.instance.setMeetup(null));
          _meetupEtas.clear();
          _insideMeetup.clear();
          _meetupEtaController.add(meetupEtasNow);
          _meetupController.add(null);
        case _Wire.meetupEta:
          final eta = MeetupEta.fromJson(map);
          final pin = AppData.instance.meetup;
          if (pin != null && eta.pinId == pin.id) {
            _meetupEtas[eta.peerId] = eta;
            _meetupEtaController.add(meetupEtasNow);
          }
        case _Wire.meetupEvent:
          final event = MeetupEvent.fromJson(map);
          final pin = AppData.instance.meetup;
          if (pin != null && event.pinId == pin.id) {
            _meetupEventController.add(event);
            unawaited(NotificationService.instance.show(
              title: event.arrived ? '${event.name} arrived' : '${event.name} left',
              body: event.arrived
                  ? 'They reached the meetup: ${pin.label}'
                  : 'They left the meetup: ${pin.label}',
              id: event.at.remainder(100000),
            ));
          }
        case _Wire.presence:
          _applyPresence(from, map);
        case _Wire.relay:
          unawaited(_handleRelay(map));
        case _Wire.room:
          _applyRoom(map);
        case _Wire.roomPin:
          _applyRoomPin(map);
        case _Wire.roomLeave:
          final code = map['code']?.toString() ?? '';
          _roomMembers[code]?.remove(from);
          _roomController.add(roomMembersNow);
        case _Wire.deal:
          _applyDeal(map);
        case _Wire.dealRemove:
          _applyDealRemove(map['id']?.toString() ?? '');
        case _Wire.price:
          _applyPrice(map);
        case _Wire.priceRemove:
          _applyPriceRemove(map['id']?.toString() ?? '');
        case _Wire.errand:
          _applyErrand(map);
        case _Wire.errandRemove:
          _applyErrandRemove(map['id']?.toString() ?? '');
        case _Wire.carpool:
          _applyCarpool(map);
        case _Wire.carpoolRemove:
          _applyCarpoolRemove(map['id']?.toString() ?? '');
        case _Wire.pool:
          _applyPool(map);
        case _Wire.poolRemove:
          _applyPoolRemove(map['id']?.toString() ?? '');
        case _Wire.split:
          _applySplit(map, from: from);
        case _Wire.splitRemove:
          _applySplitRemove(
            map['id']?.toString() ?? '',
            from: from,
            createdBy: map['created_by']?.toString(),
          );
        case _Wire.cheer:
          _applyCheer(map, from: from);
        case _Wire.groupInvite:
          _applyGroupInvite(map, from: from);
        case _Wire.groupLeave:
          _applyGroupLeave(map);
        case _Wire.groupRemove:
          _applyGroupRemove(map['group']?.toString() ?? '');
        case _Wire.communityPost:
          _applyCommunityPost(map, from: from);
        case _Wire.communityPostRemove:
          _applyCommunityPostRemove(map['id']?.toString() ?? '');
        case _Wire.communityEvent:
          _applyCommunityEvent(map, from: from);
        case _Wire.communityEventRemove:
          _applyCommunityEventRemove(map['id']?.toString() ?? '');
        case _Wire.help:
          _applyHelp(map, from: from);
        case _Wire.helpRemove:
          _applyHelpRemove(map['id']?.toString() ?? '');
        case _Wire.reaction:
          _applyReaction(map, from: from);
        case _Wire.safetyAlert:
          _applySafetyAlert(map, from: from);
        case _Wire.nudge:
          final name =
              _friendByPeer(from)?.name ?? map['name']?.toString() ?? 'A friend';
          _nudgeController.add(name);
          unawaited(_vibrateNudge());
      }
    } catch (_) {
      // Ignore malformed messages: a peer channel is untrusted input.
    }
  }

  /// Decrypts and dispatches a sealed payload from [conn]. Unsealable
  /// messages are dropped: an attacker injecting ciphertext must not be able
  /// to inject plaintext into the app.
  Future<void> _openSealed(DataConnection conn, Map<String, dynamic> map) async {
    final from = conn.peerId;
    final sealed = SealedMessage.fromWire(map);
    if (sealed == null) return;
    final key = await _sessionKeyFor(from);
    if (key == null) return;
    final plaintext = await PeerCrypto.open(sealed, key);
    if (plaintext == null) return;
    try {
      final decoded = jsonDecode(plaintext);
      if (decoded is! Map) return;
      final inner = Map<String, dynamic>.from(decoded);
      // Dispatch exactly like a plaintext message, minus the sealed wrapper.
      final replay = <String, dynamic>{...inner};
      _dispatch(conn, from, replay);
    } catch (_) {}
  }

  Future<void> _vibrateNudge() async {
    try {
      if (await Vibration.hasVibrator()) {
        Vibration.vibrate(pattern: [0, 400, 200, 400]);
      }
    } catch (_) {}
  }

  void _markOnline(String peerId) {
    final p = (presenceOf(peerId) ?? FriendPresence(peerId: peerId))
        .copyWith(online: true);
    _presence[peerId] = p;
    _presenceController.add(presenceNow);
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

  /// Probes every saved friend: a successful connection means they're
  /// Online right now; a failure marks them Offline. Runs on the Friends
  /// screen open and can be repeated.
  Future<void> probeFriends() async {
    final friends = List<Friend>.from(AppData.instance.friends);
    for (final f in friends) {
      if (f.pending) continue;
      final ok = await connect(f.peerId);
      if (ok == null) {
        final p = (presenceOf(f.peerId) ?? FriendPresence(peerId: f.peerId))
            .copyWith(online: false);
        _presence[f.peerId] = p;
        _presenceController.add(presenceNow);
      }
    }
  }

  /// Adds a friend by peer id and sends the introduction.
  Future<bool> addFriend(String peerId, {String? name, String? username}) async {
    if (peerId.trim().isEmpty || peerId == _peerId) return false;
    final ok = await sendEncrypted(peerId.trim(), {
      'type': _Wire.friendRequest,
      'name': _myName,
      'username': AppData.instance.userHandle,
    });
    if (!ok) return false;
    final existing = _friendByPeer(peerId.trim());
    final handle =
        username == null || username.trim().isEmpty ? existing?.username : username;
    _upsertFriend((existing ??
            Friend(
              id: peerId.trim(),
              name: name ?? 'Friend',
              username: username ?? '',
              peerId: peerId.trim(),
            ))
        .copyWith(
      name: name ?? existing?.name,
      username: handle,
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

  /// Sends public [story] (with its degraded photo already embedded) to every
  /// friend, connected phone, nearby device and the gossip relay. Local-only
  /// stories are never shared.
  ///
  /// Returns how many phones received it directly.
  Future<int> shareStory(Story story) async {
    if (!story.isPublic) return 0;
    _storiesSeen.add(story.id);
    return _broadcastPublic({
      'type': _Wire.story,
      'story': story.toJson(),
    });
  }

  /// Shares a public [post] with everyone reachable: open connections, saved
  /// friends and nearby phones (no friendship required). It also enters the
  /// gossip relay so any connected peer keeps passing it along.
  ///
  /// Returns how many phones received it directly. The post is queued for the
  /// relay either way, so offline peers pick it up when they reconnect.
  Future<int> sharePost(Post post) async {
    _postsSeen.add(post.id);
    return _broadcastPublic({'type': _Wire.post, 'post': post.toJson()});
  }

  /// Sends a public payload to the gossip relay first, then directly to every
  /// open connection plus friends and nearby phones that aren't connected yet.
  Future<int> _broadcastPublic(Map<String, dynamic> payload) async {
    final myId = _myPeerId;

    // Gossip first: open peers get it immediately and forward it onward.
    await _relayMessage(payload);

    final sentTo = <String>{};
    for (final conn in _connections.values) {
      if (!conn.isOpen) continue;
      final peerId = conn.peerId;
      if (peerId.isEmpty || peerId == myId) continue;
      final ok = await sendEncrypted(peerId, payload);
      if (ok) sentTo.add(peerId);
    }

    // Reach friends and nearby phones that aren't connected yet. None of
    // this requires a friendship on the receiving side.
    final targets = <String>{};
    for (final friend in AppData.instance.friends) {
      if (friend.pending) continue;
      final peerId = friend.peerId.trim();
      if (peerId.isNotEmpty && peerId != myId) targets.add(peerId);
    }
    for (final nearby in nearbyNow) {
      final peerId = nearby.peerId.trim();
      if (peerId.isNotEmpty && peerId != myId) targets.add(peerId);
    }
    targets.removeAll(sentTo);
    if (targets.isNotEmpty) {
      final delivered = await Future.wait(targets.map((peerId) async {
        try {
          final ok = await sendEncrypted(peerId, payload);
          return ok ? peerId : null;
        } catch (_) {
          return null;
        }
      }));
      sentTo.addAll(delivered.whereType<String>());
    }
    return sentTo.length;
  }

  /// Deletes one of the user's own stories everywhere: locally, with connected
  /// peers and through the gossip relay so copies elsewhere disappear too.
  Future<bool> removeStory(String id) async {
    final storyId = id.trim();
    if (storyId.isEmpty) return false;
    Story? target;
    for (final s in AppData.instance.allStories) {
      if (s.id == storyId) {
        target = s;
        break;
      }
    }
    if (target == null) return false;
    final myId = _myPeerId;
    if (!target.mine && (myId.isEmpty || target.authorPeerId != myId)) {
      return false;
    }
    _storiesRemoved.add(storyId);
    _storiesSeen.add(storyId);
    final list = List<Story>.from(AppData.instance.allStories)
      ..removeWhere((s) => s.id == storyId);
    await AppData.instance.setStories(list);
    unawaited(_broadcastPublic({
      'type': _Wire.storyRemove,
      'id': storyId,
      'author_peer_id': target.authorPeerId,
    }));
    return true;
  }

  /// Deletes one of the user's own public posts everywhere.
  Future<bool> removePost(String id) async {
    final postId = id.trim();
    if (postId.isEmpty) return false;
    Post? target;
    for (final p in AppData.instance.allPosts) {
      if (p.id == postId) {
        target = p;
        break;
      }
    }
    if (target == null) return false;
    final myId = _myPeerId;
    if (!target.mine && (myId.isEmpty || target.authorPeerId != myId)) {
      return false;
    }
    _postsRemoved.add(postId);
    _postsSeen.add(postId);
    final list = List<Post>.from(AppData.instance.allPosts)
      ..removeWhere((p) => p.id == postId);
    await AppData.instance.setPosts(list);
    unawaited(_broadcastPublic({
      'type': _Wire.postRemove,
      'id': postId,
      'author_peer_id': target.authorPeerId,
    }));
    return true;
  }

  // ---- event rooms ----

  /// Live pins per room code, then peer id.
  Stream<Map<String, Map<String, RoomMember>>> get roomMembers =>
      _roomController.stream;
  Map<String, Map<String, RoomMember>> get roomMembersNow =>
      Map.unmodifiable(_roomMembers);

  /// Rooms created/joined/received while the app runs.
  Stream<EventRoom> get roomUpdates => _roomUpdateController.stream;

  /// Creates a room, joins it, and tells every friend.
  Future<EventRoom> createRoom(String name) async {
    final room = EventRoom(
      code: EventRoom.makeCode(name),
      name: name.trim().isEmpty ? 'Event' : name.trim(),
      createdBy: _peerId ?? AppData.instance.peerId,
      createdByName: _myName,
      createdAt: DateTime.now().millisecondsSinceEpoch,
      joined: true,
    );
    await _saveRoom(room);
    await _broadcastRoom(room);
    _roomUpdateController.add(room);
    unawaited(publishRoomPins());
    return room;
  }

  /// Joins a room (by code from a friend or typed in).
  Future<bool> joinRoom(String code) async {
    final trimmed = code.trim().toUpperCase();
    final rooms = List<EventRoom>.from(AppData.instance.rooms);
    final i = rooms.indexWhere((r) => r.code.toUpperCase() == trimmed);
    if (i < 0) return false;
    rooms[i] = rooms[i].copyWith(joined: true);
    await AppData.instance.setRooms(rooms);
    await _broadcastRoom(rooms[i]);
    _roomUpdateController.add(rooms[i]);
    unawaited(publishRoomPins());
    return true;
  }

  /// Leaves a room: friends drop our pin.
  Future<void> leaveRoom(String code) async {
    for (final conn in _connections.values) {
      if (!conn.isOpen) continue;
      unawaited(sendEncrypted(
        conn.peerId,
        {'type': _Wire.roomLeave, 'code': code},
      ));
    }
    _roomMembers[code]?.remove(_peerId ?? AppData.instance.peerId);
    _roomController.add(roomMembersNow);
    final rooms = List<EventRoom>.from(AppData.instance.rooms)
      ..removeWhere((r) => r.code == code);
    await AppData.instance.setRooms(rooms);
  }

  Future<void> _saveRoom(EventRoom room) async {
    final rooms = List<EventRoom>.from(AppData.instance.rooms)
      ..removeWhere((r) => r.code == room.code)
      ..insert(0, room);
    await AppData.instance.setRooms(rooms);
  }

  /// Sends a room to every connected friend (and gossips it for offline ones).
  Future<void> _broadcastRoom(EventRoom room) async {
    for (final conn in _connections.values) {
      if (!conn.isOpen) continue;
      unawaited(sendEncrypted(
        conn.peerId,
        {'type': _Wire.room, ...room.toJson()},
      ));
    }
    await _relayMessage({'type': 'room', ...room.toJson()});
  }

  /// Shares our live pin with every room we're in.
  Future<void> publishRoomPins() async {
    final rooms = AppData.instance.rooms.where((r) => r.joined).toList();
    if (rooms.isEmpty) return;
    Position? p;
    try {
      p = await Geolocator.getLastKnownPosition();
    } catch (_) {}
    if (p == null) return;
    final activity = FriendPresence.activityForSpeed(p.speed).name;
    for (final room in rooms) {
      final member = RoomMember(
        peerId: _peerId ?? AppData.instance.peerId,
        name: _myName,
        lat: p.latitude,
        lng: p.longitude,
        updatedAt: DateTime.now().millisecondsSinceEpoch,
        activity: activity,
        battery: _presence[_peerId]?.battery,
      );
      _roomMembers.putIfAbsent(room.code, () => {})[member.peerId] = member;
      for (final conn in _connections.values) {
        if (!conn.isOpen) continue;
        unawaited(sendEncrypted(conn.peerId, {
          'type': _Wire.roomPin,
          'code': room.code,
          ...member.toJson(),
        }));
      }
    }
    _roomController.add(roomMembersNow);
  }

  void _applyRoom(Map<String, dynamic> map) {
    final room = EventRoom.fromJson(map);
    if (room.code.isEmpty || !room.isLive) return;
    final rooms = List<EventRoom>.from(AppData.instance.rooms);
    final i = rooms.indexWhere((r) => r.code == room.code);
    // Never overwrite our own joined state with the sender's.
    final local = i >= 0 ? rooms[i] : null;
    final merged = room.copyWith(joined: local?.joined ?? false);
    if (i >= 0) {
      rooms[i] = merged;
    } else {
      rooms.insert(0, merged);
    }
    unawaited(AppData.instance.setRooms(rooms));
    _roomUpdateController.add(merged);
    if (merged.joined) unawaited(publishRoomPins());
  }

  void _applyRoomPin(Map<String, dynamic> map) {
    final code = map['code']?.toString() ?? '';
    if (code.isEmpty) return;
    if (!AppData.instance.rooms.any((r) => r.code == code)) return;
    final member = RoomMember.fromJson(map);
    if (member.peerId.isEmpty) return;
    _roomMembers.putIfAbsent(code, () => {})[member.peerId] = member;
    _roomController.add(roomMembersNow);
  }

  // ---- deal pins ----

  /// Live deal pins (ours and friends'), newest first.
  List<DealPin> get dealsNow {
    final live = AppData.instance.deals.where((d) => d.isLive).toList();
    live.sort((a, b) => b.createdAt.compareTo(a.createdAt));
    return live;
  }

  /// Emits the live deal list whenever a pin is added, removed or received.
  Stream<List<DealPin>> get dealUpdates => _dealController.stream;

  /// Shares a deal pin with every friend and gossips it for offline ones.
  Future<void> shareDeal(DealPin deal) async {
    _dealsRemoved.remove(deal.id);
    await _saveDeal(deal);
    for (final conn in _connections.values) {
      if (!conn.isOpen) continue;
      unawaited(sendEncrypted(
        conn.peerId,
        {'type': _Wire.deal, ...deal.toJson()},
      ));
    }
    await _relayMessage({'type': 'deal', ...deal.toJson()});
    _dealController.add(dealsNow);
  }

  /// Removes one of our own deals everywhere it reached.
  Future<void> removeDeal(String id) async {
    _dealsRemoved.add(id);
    final deals = List<DealPin>.from(AppData.instance.deals)
      ..removeWhere((d) => d.id == id);
    await AppData.instance.setDeals(deals);
    for (final conn in _connections.values) {
      if (!conn.isOpen) continue;
      unawaited(sendEncrypted(
        conn.peerId,
        {'type': _Wire.dealRemove, 'id': id},
      ));
    }
    await _relayMessage({'type': 'deal_remove', 'id': id});
    _dealController.add(dealsNow);
  }

  /// Hides a friend's deal on this phone without telling anyone else.
  Future<void> dismissDeal(String id) async {
    _dealsRemoved.add(id);
    final deals = List<DealPin>.from(AppData.instance.deals)
      ..removeWhere((d) => d.id == id);
    await AppData.instance.setDeals(deals);
    _dealController.add(dealsNow);
  }

  Future<void> _saveDeal(DealPin deal) async {
    final deals = List<DealPin>.from(AppData.instance.deals)
      ..removeWhere((d) => d.id == deal.id)
      ..insert(0, deal);
    await AppData.instance.setDeals(deals);
  }

  void _applyDeal(Map<String, dynamic> map) {
    final deal = DealPin.fromJson(map);
    if (deal.id.isEmpty || !deal.isLive) return;
    if (_dealsRemoved.contains(deal.id)) return;
    final deals = List<DealPin>.from(AppData.instance.deals)
      ..removeWhere((d) => d.id == deal.id)
      ..insert(0, deal);
    unawaited(AppData.instance.setDeals(deals));
    _dealController.add(dealsNow);
  }

  void _applyDealRemove(String id) {
    if (id.isEmpty) return;
    _dealsRemoved.add(id);
    if (!AppData.instance.deals.any((d) => d.id == id)) return;
    final deals = List<DealPin>.from(AppData.instance.deals)
      ..removeWhere((d) => d.id == id);
    unawaited(AppData.instance.setDeals(deals));
    _dealController.add(dealsNow);
  }

  // ---- price book ----

  /// Price entries from this phone and friends, newest first.
  List<PriceEntry> get pricesNow {
    final list = List<PriceEntry>.from(AppData.instance.prices);
    list.sort((a, b) => b.updatedAt.compareTo(a.updatedAt));
    return list;
  }

  /// Emits the price book whenever an entry is added, removed or received.
  Stream<List<PriceEntry>> get priceUpdates => _priceController.stream;

  /// Saves a price and shares it with every friend (gossiped for offline ones).
  Future<void> sharePrice(PriceEntry entry) async {
    _pricesRemoved.remove(entry.id);
    await _savePrice(entry);
    for (final conn in _connections.values) {
      if (!conn.isOpen) continue;
      unawaited(sendEncrypted(
        conn.peerId,
        {'type': _Wire.price, ...entry.toJson()},
      ));
    }
    await _relayMessage({'type': 'price', ...entry.toJson()});
    _priceController.add(pricesNow);
  }

  /// Removes one of our own prices everywhere it reached.
  Future<void> removePrice(String id) async {
    _pricesRemoved.add(id);
    final list = List<PriceEntry>.from(AppData.instance.prices)
      ..removeWhere((p) => p.id == id);
    await AppData.instance.setPrices(list);
    for (final conn in _connections.values) {
      if (!conn.isOpen) continue;
      unawaited(sendEncrypted(
        conn.peerId,
        {'type': _Wire.priceRemove, 'id': id},
      ));
    }
    await _relayMessage({'type': 'price_remove', 'id': id});
    _priceController.add(pricesNow);
  }

  /// Hides a friend's price on this phone without telling anyone else.
  Future<void> dismissPrice(String id) async {
    _pricesRemoved.add(id);
    final list = List<PriceEntry>.from(AppData.instance.prices)
      ..removeWhere((p) => p.id == id);
    await AppData.instance.setPrices(list);
    _priceController.add(pricesNow);
  }

  Future<void> _savePrice(PriceEntry entry) async {
    final list = List<PriceEntry>.from(AppData.instance.prices)
      ..removeWhere((p) => p.id == entry.id)
      ..insert(0, entry);
    await AppData.instance.setPrices(list);
  }

  void _applyPrice(Map<String, dynamic> map) {
    final entry = PriceEntry.fromJson(map);
    if (entry.id.isEmpty ||
        entry.item.trim().isEmpty ||
        entry.store.trim().isEmpty ||
        entry.price <= 0) {
      return;
    }
    if (_pricesRemoved.contains(entry.id)) return;
    final list = List<PriceEntry>.from(AppData.instance.prices)
      ..removeWhere((p) => p.id == entry.id)
      ..insert(0, entry);
    unawaited(AppData.instance.setPrices(list));
    _priceController.add(pricesNow);
  }

  void _applyPriceRemove(String id) {
    if (id.isEmpty) return;
    _pricesRemoved.add(id);
    if (!AppData.instance.prices.any((p) => p.id == id)) return;
    final list = List<PriceEntry>.from(AppData.instance.prices)
      ..removeWhere((p) => p.id == id);
    unawaited(AppData.instance.setPrices(list));
    _priceController.add(pricesNow);
  }

  // ---- errand pings ----

  String get _myPeerId => _peerId ?? AppData.instance.peerId;

  /// Our peer id once signaling is open, falling back to the cached one.
  String get myPeerId => _myPeerId;

  /// Live errands (ours and friends'), open first, then accepted, then done.
  List<Errand> get errandsNow {
    final list = AppData.instance.errands
        .where((e) => e.isLive && !_errandsRemoved.contains(e.id))
        .toList();
    list.sort((a, b) {
      final byStatus = a.status.index.compareTo(b.status.index);
      if (byStatus != 0) return byStatus;
      return b.updatedAt.compareTo(a.updatedAt);
    });
    return list;
  }

  /// Emits the live errand list whenever a ping is posted, updated or removed.
  Stream<List<Errand>> get errandUpdates => _errandController.stream;

  /// Posts an errand ping, sends it to every friend and gossips it for the
  /// friends who are offline right now.
  Future<Errand> postErrand({
    required String title,
    String place = '',
    double? lat,
    double? lng,
    double reward = 0,
    String note = '',
  }) async {
    final now = DateTime.now().millisecondsSinceEpoch;
    final errand = Errand(
      id: 'errand-$now-${title.hashCode}',
      title: title.trim(),
      place: place.trim(),
      lat: lat,
      lng: lng,
      reward: reward < 0 ? 0 : reward,
      note: note.trim(),
      createdBy: _myPeerId,
      createdByName: _myName,
      createdAt: now,
      updatedAt: now,
    );
    _errandsRemoved.remove(errand.id);
    await _saveErrand(errand);
    await _broadcastErrand(errand);
    _errandController.add(errandsNow);
    return errand;
  }

  /// Takes an open errand so the group sees who's on it.
  Future<bool> acceptErrand(String id) async {
    final current = _errandById(id);
    if (current == null || !current.isOpen) return false;
    final updated = current.copyWith(
      status: ErrandStatus.accepted,
      acceptedBy: _myPeerId,
      acceptedByName: _myName,
      updatedAt: DateTime.now().millisecondsSinceEpoch,
      clearDone: true,
    );
    await _saveErrand(updated);
    await _broadcastErrand(updated);
    _errandController.add(errandsNow);
    return true;
  }

  /// Marks an errand finished (the runner or whoever asked can do this).
  Future<bool> completeErrand(String id) async {
    final current = _errandById(id);
    if (current == null || current.status == ErrandStatus.done) return false;
    final now = DateTime.now().millisecondsSinceEpoch;
    final updated = current.copyWith(
      status: ErrandStatus.done,
      updatedAt: now,
      doneAt: now,
    );
    await _saveErrand(updated);
    await _broadcastErrand(updated);
    _errandController.add(errandsNow);
    return true;
  }

  /// Puts an accepted errand back up for grabs.
  Future<bool> reopenErrand(String id) async {
    final current = _errandById(id);
    if (current == null || current.isOpen) return false;
    final updated = current.copyWith(
      status: ErrandStatus.open,
      updatedAt: DateTime.now().millisecondsSinceEpoch,
      clearAccepted: true,
      clearDone: true,
    );
    await _saveErrand(updated);
    await _broadcastErrand(updated);
    _errandController.add(errandsNow);
    return true;
  }

  /// Removes one of our own errands everywhere it reached.
  Future<void> removeErrand(String id) async {
    _errandsRemoved.add(id);
    final list = List<Errand>.from(AppData.instance.errands)
      ..removeWhere((e) => e.id == id);
    await AppData.instance.setErrands(list);
    for (final conn in _connections.values) {
      if (!conn.isOpen) continue;
      unawaited(sendEncrypted(
        conn.peerId,
        {'type': _Wire.errandRemove, 'id': id},
      ));
    }
    await _relayMessage({'type': 'errand_remove', 'id': id});
    _errandController.add(errandsNow);
  }

  /// Hides a friend's errand on this phone without telling anyone else.
  Future<void> dismissErrand(String id) async {
    _errandsRemoved.add(id);
    final list = List<Errand>.from(AppData.instance.errands)
      ..removeWhere((e) => e.id == id);
    await AppData.instance.setErrands(list);
    _errandController.add(errandsNow);
  }

  Errand? _errandById(String id) {
    for (final e in AppData.instance.errands) {
      if (e.id == id) return e;
    }
    return null;
  }

  Future<void> _saveErrand(Errand errand) async {
    final list = List<Errand>.from(AppData.instance.errands)
      ..removeWhere((e) => e.id == errand.id)
      ..insert(0, errand);
    await AppData.instance.setErrands(list);
  }

  Future<void> _broadcastErrand(Errand errand) async {
    for (final conn in _connections.values) {
      if (!conn.isOpen) continue;
      unawaited(sendEncrypted(
        conn.peerId,
        {'type': _Wire.errand, ...errand.toJson()},
      ));
    }
    await _relayMessage({'type': 'errand', ...errand.toJson()});
  }

  void _applyErrand(Map<String, dynamic> map) {
    final errand = Errand.fromJson(map);
    if (errand.id.isEmpty || errand.title.trim().isEmpty) return;
    if (_errandsRemoved.contains(errand.id)) return;
    final existing = _errandById(errand.id);
    if (!errand.isLive) {
      if (existing != null) {
        final list = List<Errand>.from(AppData.instance.errands)
          ..removeWhere((e) => e.id == errand.id);
        unawaited(AppData.instance.setErrands(list));
        _errandController.add(errandsNow);
      }
      return;
    }
    if (existing != null && existing.updatedAt >= errand.updatedAt) return;
    final list = List<Errand>.from(AppData.instance.errands)
      ..removeWhere((e) => e.id == errand.id)
      ..insert(0, errand);
    unawaited(AppData.instance.setErrands(list));
    _errandController.add(errandsNow);
    final mine = errand.createdBy == _myPeerId;
    final notifId = errand.id.hashCode.remainder(100000);
    if (existing == null && !mine) {
      final bits = <String>[
        errand.title,
        if (errand.place.isNotEmpty) errand.place,
        if (errand.reward > 0)
          '\$${errand.reward.toStringAsFixed(2)} thank-you',
      ];
      unawaited(NotificationService.instance.show(
        title: '${errand.createdByName} needs a hand',
        body: bits.join(' · '),
        id: notifId,
      ));
    } else if (existing != null &&
        mine &&
        existing.status != errand.status) {
      if (errand.status == ErrandStatus.accepted) {
        unawaited(NotificationService.instance.show(
          title: '${errand.acceptedByName ?? 'A friend'} is on it',
          body: errand.title,
          id: notifId,
        ));
      } else if (errand.status == ErrandStatus.done) {
        unawaited(NotificationService.instance.show(
          title: 'Errand done',
          body: '${errand.acceptedByName ?? 'A friend'} finished: '
              '${errand.title}',
          id: notifId,
        ));
      }
    }
  }

  void _applyErrandRemove(String id) {
    if (id.isEmpty) return;
    _errandsRemoved.add(id);
    if (!AppData.instance.errands.any((e) => e.id == id)) return;
    final list = List<Errand>.from(AppData.instance.errands)
      ..removeWhere((e) => e.id == id);
    unawaited(AppData.instance.setErrands(list));
    _errandController.add(errandsNow);
  }

  // ---- community boards ----

  /// Live community posts (not expired, not dismissed), newest first.
  List<CommunityPost> get communityPostsNow => AppData.instance.communityPosts
      .where((p) =>
          !p.isExpired && !_communityRemoved.contains(p.id))
      .toList();

  /// Live community events (not already over, not dismissed), soonest first.
  List<CommunityEvent> get communityEventsNow =>
      AppData.instance.communityEvents
          .where((e) => !e.isExpired && !_communityRemoved.contains(e.id))
          .toList();

  Stream<List<CommunityPost>> get communityPostUpdates =>
      _communityPostController.stream;

  Stream<List<CommunityEvent>> get communityEventUpdates =>
      _communityEventController.stream;

  /// Writes a post on a community board and broadcasts it.
  Future<CommunityPost> postCommunityPost({
    required String communityId,
    required String text,
    bool announcement = false,
  }) async {
    final now = DateTime.now().millisecondsSinceEpoch;
    final post = CommunityPost(
      id: 'cp-$now-${communityId.hashCode}',
      communityId: communityId,
      authorPeerId: _myPeerId,
      authorName: _myName,
      authorHandle: AppData.instance.userHandle,
      text: _capText(text, CommunityPost.maxLength),
      createdAt: now,
      announcement: announcement,
    );
    _communityRemoved.remove(post.id);
    await _saveCommunityPost(post);
    await _broadcastCommunity('community_post', post.toJson());
    _communityPostController.add(communityPostsNow);
    return post;
  }

  /// Removes one of our own posts everywhere it reached.
  Future<void> removeCommunityPost(String id) async {
    _communityRemoved.add(id);
    await AppData.instance.setCommunityPosts(
        AppData.instance.communityPosts.where((p) => p.id != id).toList());
    for (final conn in _connections.values) {
      if (!conn.isOpen) continue;
      unawaited(sendEncrypted(
        conn.peerId,
        {'type': _Wire.communityPostRemove, 'id': id},
      ));
    }
    await _relayMessage({'type': 'community_post_remove', 'id': id});
    _communityPostController.add(communityPostsNow);
  }

  /// Hides someone else's post on this phone without telling anyone else.
  Future<void> dismissCommunityPost(String id) async {
    _communityRemoved.add(id);
    await AppData.instance.setCommunityPosts(
        AppData.instance.communityPosts.where((p) => p.id != id).toList());
    _communityPostController.add(communityPostsNow);
  }

  /// Posts an event on a community board and broadcasts it.
  Future<CommunityEvent> postCommunityEvent({
    required String communityId,
    required String title,
    String place = '',
    required int startAt,
    String note = '',
  }) async {
    final now = DateTime.now().millisecondsSinceEpoch;
    final event = CommunityEvent(
      id: 'ce-$now-${communityId.hashCode}',
      communityId: communityId,
      title: _capText(title, CommunityEvent.maxTitleLength),
      place: _capText(place, 80),
      startAt: startAt,
      createdBy: _myPeerId,
      createdByName: _myName,
      createdAt: now,
      note: _capText(note, CommunityEvent.maxNoteLength),
    );
    _communityRemoved.remove(event.id);
    await _saveCommunityEvent(event);
    await _broadcastCommunity('community_event', event.toJson());
    _communityEventController.add(communityEventsNow);
    return event;
  }

  /// Cancels one of our own events everywhere it reached.
  Future<void> removeCommunityEvent(String id) async {
    _communityRemoved.add(id);
    await AppData.instance.setCommunityEvents(
        AppData.instance.communityEvents.where((e) => e.id != id).toList());
    for (final conn in _connections.values) {
      if (!conn.isOpen) continue;
      unawaited(sendEncrypted(
        conn.peerId,
        {'type': _Wire.communityEventRemove, 'id': id},
      ));
    }
    await _relayMessage({'type': 'community_event_remove', 'id': id});
    _communityEventController.add(communityEventsNow);
  }

  /// Hides someone else's event on this phone without telling anyone else.
  Future<void> dismissCommunityEvent(String id) async {
    _communityRemoved.add(id);
    await AppData.instance.setCommunityEvents(
        AppData.instance.communityEvents.where((e) => e.id != id).toList());
    _communityEventController.add(communityEventsNow);
  }

  Future<void> _saveCommunityPost(CommunityPost post) async {
    final list = List<CommunityPost>.from(AppData.instance.communityPosts)
      ..removeWhere((p) => p.id == post.id)
      ..insert(0, post);
    await AppData.instance.setCommunityPosts(list);
  }

  Future<void> _saveCommunityEvent(CommunityEvent event) async {
    final list = List<CommunityEvent>.from(AppData.instance.communityEvents)
      ..removeWhere((e) => e.id == event.id)
      ..insert(0, event);
    await AppData.instance.setCommunityEvents(list);
  }

  Future<void> _broadcastCommunity(
      String type, Map<String, dynamic> json) async {
    for (final conn in _connections.values) {
      if (!conn.isOpen) continue;
      unawaited(sendEncrypted(conn.peerId, {'type': type, ...json}));
    }
    await _relayMessage({'type': type, ...json});
  }

  void _applyCommunityPost(Map<String, dynamic> map, {String? from}) {
    final post = CommunityPost.fromJson(map);
    if (post.id.isEmpty ||
        post.communityId.isEmpty ||
        post.authorPeerId.isEmpty ||
        post.text.trim().isEmpty) {
      return;
    }
    if (post.isExpired || _communityRemoved.contains(post.id)) return;
    // The sender must be the author, or the author must be a member already
    // known to us: otherwise a stranger could forge a post.
    if (from != null && from.isNotEmpty && from != post.authorPeerId) return;
    _saveCommunityPost(post);
    _communityPostController.add(communityPostsNow);
    if (post.authorPeerId != _myPeerId) {
      unawaited(NotificationService.instance.show(
        title: '${post.authorName} in the community',
        body: post.text,
        id: post.id.hashCode.remainder(100000),
      ));
    }
  }

  void _applyCommunityPostRemove(String id) {
    if (id.isEmpty || _communityRemoved.contains(id)) return;
    _communityRemoved.add(id);
    if (!AppData.instance.communityPosts.any((p) => p.id == id)) return;
    unawaited(AppData.instance.setCommunityPosts(
        AppData.instance.communityPosts.where((p) => p.id != id).toList()));
    _communityPostController.add(communityPostsNow);
  }

  void _applyCommunityEvent(Map<String, dynamic> map, {String? from}) {
    final event = CommunityEvent.fromJson(map);
    if (event.id.isEmpty ||
        event.communityId.isEmpty ||
        event.title.trim().isEmpty ||
        event.createdBy.isEmpty ||
        event.startAt <= 0) {
      return;
    }
    if (event.isExpired || _communityRemoved.contains(event.id)) return;
    if (from != null && from.isNotEmpty && from != event.createdBy) return;
    _saveCommunityEvent(event);
    _communityEventController.add(communityEventsNow);
    if (event.createdBy != _myPeerId) {
      unawaited(NotificationService.instance.show(
        title: '${event.createdByName}: ${event.title}',
        body: event.place.isEmpty ? event.whenLabel : '${event.whenLabel} · ${event.place}',
        id: event.id.hashCode.remainder(100000),
      ));
    }
  }

  void _applyCommunityEventRemove(String id) {
    if (id.isEmpty || _communityRemoved.contains(id)) return;
    _communityRemoved.add(id);
    if (!AppData.instance.communityEvents.any((e) => e.id == id)) return;
    unawaited(AppData.instance.setCommunityEvents(
        AppData.instance.communityEvents.where((e) => e.id != id).toList()));
    _communityEventController.add(communityEventsNow);
  }

  // ---- help requests ----

  /// Live help requests (ours and friends'), open first, then newest.
  List<HelpRequest> get helpRequestsNow {
    final list = AppData.instance.helpRequests
        .where((r) => r.isLive && !_helpRemoved.contains(r.id))
        .toList();
    list.sort((a, b) {
      if (a.isOpen != b.isOpen) return a.isOpen ? -1 : 1;
      return b.updatedAt.compareTo(a.updatedAt);
    });
    return list;
  }

  /// Emits the help list whenever a request is posted, updated or removed.
  Stream<List<HelpRequest>> get helpUpdates => _helpController.stream;

  /// Posts a help request, sends it to every friend and gossips it.
  Future<HelpRequest> postHelpRequest({
    required HelpKind kind,
    required String title,
    String detail = '',
  }) async {
    final now = DateTime.now().millisecondsSinceEpoch;
    final request = HelpRequest(
      id: 'help-$now-${title.hashCode}',
      kind: kind,
      title: _capText(title, HelpRequest.maxTitleLength),
      detail: _capText(detail, HelpRequest.maxDetailLength),
      createdBy: _myPeerId,
      createdByName: _myName,
      createdAt: now,
      updatedAt: now,
    );
    _helpRemoved.remove(request.id);
    await _saveHelp(request);
    await _broadcastHelp(request);
    _helpController.add(helpRequestsNow);
    return request;
  }

  /// Offers to help with an open request.
  Future<bool> offerHelp(String id) async {
    final current = _helpById(id);
    if (current == null || !current.isOpen) return false;
    final updated = current.copyWith(
      status: HelpStatus.offered,
      offeredBy: _myPeerId,
      offeredByName: _myName,
      updatedAt: DateTime.now().millisecondsSinceEpoch,
    );
    await _saveHelp(updated);
    await _broadcastHelp(updated);
    _helpController.add(helpRequestsNow);
    return true;
  }

  /// Marks a request finished (the asker or the helper can do this).
  Future<bool> completeHelp(String id) async {
    final current = _helpById(id);
    if (current == null || current.status == HelpStatus.done) return false;
    final now = DateTime.now().millisecondsSinceEpoch;
    final updated = current.copyWith(
      status: HelpStatus.done,
      doneAt: now,
      updatedAt: now,
    );
    await _saveHelp(updated);
    await _broadcastHelp(updated);
    _helpController.add(helpRequestsNow);
    return true;
  }

  /// Puts an offered request back up for grabs.
  Future<bool> reopenHelp(String id) async {
    final current = _helpById(id);
    if (current == null || current.status != HelpStatus.offered) return false;
    final updated = current.copyWith(
      status: HelpStatus.open,
      updatedAt: DateTime.now().millisecondsSinceEpoch,
    );
    await _saveHelp(updated);
    await _broadcastHelp(updated);
    _helpController.add(helpRequestsNow);
    return true;
  }

  /// Removes one of our own requests everywhere it reached.
  Future<void> removeHelp(String id) async {
    _helpRemoved.add(id);
    await AppData.instance.setHelpRequests(
        AppData.instance.helpRequests.where((r) => r.id != id).toList());
    for (final conn in _connections.values) {
      if (!conn.isOpen) continue;
      unawaited(sendEncrypted(
        conn.peerId,
        {'type': _Wire.helpRemove, 'id': id},
      ));
    }
    await _relayMessage({'type': 'help_remove', 'id': id});
    _helpController.add(helpRequestsNow);
  }

  /// Hides a friend's request on this phone without telling anyone else.
  Future<void> dismissHelp(String id) async {
    _helpRemoved.add(id);
    await AppData.instance.setHelpRequests(
        AppData.instance.helpRequests.where((r) => r.id != id).toList());
    _helpController.add(helpRequestsNow);
  }

  HelpRequest? _helpById(String id) {
    for (final r in AppData.instance.helpRequests) {
      if (r.id == id) return r;
    }
    return null;
  }

  Future<void> _saveHelp(HelpRequest request) async {
    final list = List<HelpRequest>.from(AppData.instance.helpRequests)
      ..removeWhere((r) => r.id == request.id)
      ..insert(0, request);
    await AppData.instance.setHelpRequests(list);
  }

  Future<void> _broadcastHelp(HelpRequest request) async {
    for (final conn in _connections.values) {
      if (!conn.isOpen) continue;
      unawaited(sendEncrypted(
        conn.peerId,
        {'type': _Wire.help, ...request.toJson()},
      ));
    }
    await _relayMessage({'type': 'help', ...request.toJson()});
  }

  void _applyHelp(Map<String, dynamic> map, {String? from}) {
    final request = HelpRequest.fromJson(map);
    if (request.id.isEmpty || request.title.trim().isEmpty) return;
    if (request.createdBy.isEmpty) return;
    if (_helpRemoved.contains(request.id)) return;
    if (from != null && from.isNotEmpty && from != request.createdBy) return;
    final existing = _helpById(request.id);
    if (!request.isLive) {
      if (existing != null) {
        unawaited(AppData.instance.setHelpRequests(
            AppData.instance.helpRequests.where((r) => r.id != request.id)
                .toList()));
        _helpController.add(helpRequestsNow);
      }
      return;
    }
    if (existing != null && existing.updatedAt >= request.updatedAt) return;
    _saveHelp(request);
    _helpController.add(helpRequestsNow);
    final mine = request.createdBy == _myPeerId;
    final notifId = request.id.hashCode.remainder(100000);
    if (existing == null && !mine) {
      unawaited(NotificationService.instance.show(
        title: '${request.createdByName} needs ${request.kindLabel.toLowerCase()}',
        body: request.detail.isEmpty ? request.title : request.detail,
        id: notifId,
      ));
    } else if (existing != null && mine && existing.status != request.status) {
      if (request.status == HelpStatus.offered) {
        unawaited(NotificationService.instance.show(
          title: '${request.offeredByName ?? 'A friend'} can help',
          body: request.title,
          id: notifId,
        ));
      } else if (request.status == HelpStatus.done) {
        unawaited(NotificationService.instance.show(
          title: 'Request closed',
          body: request.title,
          id: notifId,
        ));
      }
    }
  }

  void _applyHelpRemove(String id) {
    if (id.isEmpty || _helpRemoved.contains(id)) return;
    _helpRemoved.add(id);
    if (!AppData.instance.helpRequests.any((r) => r.id == id)) return;
    unawaited(AppData.instance.setHelpRequests(
        AppData.instance.helpRequests.where((r) => r.id != id).toList()));
    _helpController.add(helpRequestsNow);
  }

  // ---- message reactions ----

  /// Toggles this user's emoji reaction on a message and tells the author.
  /// Returns true when the reaction is now on.
  Future<bool> toggleReaction(String messageId, String emoji) async {
    final data = AppData.instance;
    DirectMessage? target;
    for (final m in data.messages) {
      if (m.id == messageId) {
        target = m;
        break;
      }
    }
    if (target == null) return false;
    final clean = emoji.trim();
    if (clean.isEmpty || clean.length > 8) return false;
    final me = _myPeerId;
    final reactions = Map<String, String>.from(target.reactions);
    final had = reactions[me] == clean;
    if (had) {
      reactions.remove(me);
    } else {
      reactions[me] = clean;
    }
    final updated = target.copyWith(reactions: reactions);
    await data.addMessage(updated);
    // Tell the author (or the chat, in a group) so their copy matches.
    final peer = target.groupId.isEmpty
        ? target.peerId
        : null;
    if (peer != null && peer.isNotEmpty && peer != me) {
      unawaited(sendEncrypted(peer, {
        'type': _Wire.reaction,
        'message': target.id,
        'emoji': clean,
        'remove': had,
        'peer': me,
      }));
    }
    if (target.groupId.isNotEmpty) {
      final group = _groupById(target.groupId);
      if (group != null) {
        for (final member in group.memberPeerIds) {
          if (member == me || member.isEmpty) continue;
          unawaited(sendEncrypted(member, {
            'type': _Wire.reaction,
            'message': target.id,
            'emoji': clean,
            'remove': had,
            'peer': me,
          }));
        }
      }
    }
    return !had;
  }

  /// Applies a friend's reaction to a message we also have.
  void _applyReaction(Map<String, dynamic> map, {String? from}) {
    final messageId = map['message']?.toString() ?? '';
    final emoji = map['emoji']?.toString().trim() ?? '';
    final peer = (map['peer']?.toString() ?? '').trim();
    final remove = map['remove'] as bool? ?? false;
    if (messageId.isEmpty || peer.isEmpty) return;
    if (from != null && from.isNotEmpty && from != peer) return;
    if (emoji.isEmpty || emoji.length > 8) return;
    final data = AppData.instance;
    DirectMessage? target;
    for (final m in data.messages) {
      if (m.id == messageId) {
        target = m;
        break;
      }
    }
    if (target == null) return;
    final reactions = Map<String, String>.from(target.reactions);
    if (remove) {
      reactions.remove(peer);
    } else {
      reactions[peer] = emoji;
    }
    unawaited(data.addMessage(target.copyWith(reactions: reactions)));
  }

  // ---- safety check-ins ----

  /// Every check-in on this phone, newest first (armed ones at the top).
  List<SafetyCheckIn> get safetyCheckInsNow {
    final list = AppData.instance.safetyCheckIns
        .where((c) => c.status != SafetyStatus.safe || !c.isSafe)
        .toList();
    list.sort((a, b) {
      if (a.isArmed != b.isArmed) return a.isArmed ? -1 : 1;
      return b.createdAt.compareTo(a.createdAt);
    });
    return list;
  }

  /// Emits the check-in list whenever one is armed, confirmed or expired.
  Stream<List<SafetyCheckIn>> get safetyUpdates => _safetyController.stream;

  /// Arms a safety timer. Returns null when there is nothing to alert.
  Future<SafetyCheckIn?> armSafetyCheckIn({
    required Duration duration,
    required Iterable<String> contacts,
    String note = '',
  }) async {
    final now = DateTime.now().millisecondsSinceEpoch;
    final cleanContacts = contacts
        .map((e) => e.trim())
        .where((e) => e.isNotEmpty)
        .toSet()
        .take(SafetyCheckIn.maxContacts)
        .toList();
    if (cleanContacts.isEmpty) return null;
    final clamped =
        duration < SafetyCheckIn.minDuration ? SafetyCheckIn.minDuration : duration;
    final checkIn = SafetyCheckIn(
      id: 'safety-$now',
      createdAt: now,
      dueAt: now + clamped.inMilliseconds,
      contacts: cleanContacts,
      note: _capText(note, SafetyCheckIn.maxNoteLength),
      status: SafetyStatus.armed,
    );
    final list = List<SafetyCheckIn>.from(AppData.instance.safetyCheckIns)
      ..removeWhere((c) => c.id == checkIn.id)
      ..insert(0, checkIn);
    await AppData.instance.setSafetyCheckIns(list);
    _safetyController.add(safetyCheckInsNow);
    _ensureSafetyTimer();
    return checkIn;
  }

  /// Confirms the user is safe: stops the timer and tells the contacts.
  Future<bool> confirmSafety(String id) async {
    final current = _safetyById(id);
    if (current == null || !current.isArmed) return false;
    final now = DateTime.now().millisecondsSinceEpoch;
    final updated = current.copyWith(
      status: SafetyStatus.safe,
      confirmedAt: now,
    );
    await _saveSafety(updated);
    // A confirmation is a normal, non-urgent broadcast.
    for (final peer in current.contacts) {
      if (peer == _myPeerId || peer.isEmpty) continue;
      unawaited(sendEncrypted(peer, {
        'type': _Wire.safetyAlert,
        'id': current.id,
        'status': 'safe',
        'peer': _myPeerId,
        'name': _myName,
      }));
    }
    _safetyController.add(safetyCheckInsNow);
    return true;
  }

  /// Cancels an armed timer without telling anyone (a false alarm).
  Future<bool> cancelSafety(String id) async {
    final current = _safetyById(id);
    if (current == null || !current.isArmed) return false;
    await AppData.instance.setSafetyCheckIns(AppData.instance.safetyCheckIns
        .where((c) => c.id != id)
        .toList());
    _safetyController.add(safetyCheckInsNow);
    return true;
  }

  /// Drops a finished check-in from the history.
  Future<void> clearSafety(String id) async {
    await AppData.instance.setSafetyCheckIns(
        AppData.instance.safetyCheckIns.where((c) => c.id != id).toList());
    _safetyController.add(safetyCheckInsNow);
  }

  SafetyCheckIn? _safetyById(String id) {
    for (final c in AppData.instance.safetyCheckIns) {
      if (c.id == id) return c;
    }
    return null;
  }

  Future<void> _saveSafety(SafetyCheckIn checkIn) async {
    final list = List<SafetyCheckIn>.from(AppData.instance.safetyCheckIns)
      ..removeWhere((c) => c.id == checkIn.id)
      ..insert(0, checkIn);
    await AppData.instance.setSafetyCheckIns(list);
  }

  /// Starts the minute timer that expires overdue check-ins (idempotent).
  void _ensureSafetyTimer() {
    if (_safetyTimer != null) return;
    _safetyTimer = Timer.periodic(const Duration(minutes: 1), (_) {
      unawaited(_expireSafetyTimers());
    });
  }

  /// Marks overdue armed check-ins as expired and alerts their contacts.
  Future<void> _expireSafetyTimers() async {
    var changed = false;
    for (final current in AppData.instance.safetyCheckIns) {
      if (!current.isArmed || !current.isPastDue) continue;
      final now = DateTime.now().millisecondsSinceEpoch;
      final updated = current.copyWith(
        status: SafetyStatus.expired,
        expiredAt: now,
      );
      await _saveSafety(updated);
      changed = true;
      // Best-effort alert: it needs connectivity and never guarantees
      // delivery. Contacts see it when their phone receives it.
      for (final peer in current.contacts) {
        if (peer == _myPeerId || peer.isEmpty) continue;
        unawaited(sendEncrypted(peer, {
          'type': _Wire.safetyAlert,
          'id': current.id,
          'status': 'expired',
          'peer': _myPeerId,
          'name': _myName,
          'note': current.note,
        }));
      }
      unawaited(NotificationService.instance.show(
        title: 'Safety check-in missed',
        body: current.note.isEmpty
            ? 'Your trusted friends have been alerted.'
            : 'Alert sent: ${current.note}',
        id: current.id.hashCode.remainder(100000),
      ));
    }
    if (changed) _safetyController.add(safetyCheckInsNow);
    // Stop the timer when nothing is armed anymore.
    if (!AppData.instance.safetyCheckIns.any((c) => c.isArmed)) {
      _safetyTimer?.cancel();
      _safetyTimer = null;
    }
  }

  /// A contact's heads-up: they confirmed they are safe, or the timer ran out.
  void _applySafetyAlert(Map<String, dynamic> map, {String? from}) {
    final peer = (map['peer']?.toString() ?? '').trim();
    final status = map['status']?.toString() ?? '';
    final name = map['name']?.toString() ?? 'A friend';
    if (from != null && from.isNotEmpty && peer.isNotEmpty && from != peer) {
      return;
    }
    if (peer.isEmpty) return;
    if (status == 'safe') {
      unawaited(NotificationService.instance.show(
        title: '$name is safe',
        body: 'They confirmed their safety check-in.',
        id: ('safe-$peer').hashCode.remainder(100000),
        payload: Uri(path: '/extensions').toString(),
      ));
      return;
    }
    if (status == 'expired') {
      final note = _capText(map['note']?.toString() ?? '', 120);
      unawaited(NotificationService.instance.show(
        title: '$name may need help',
        body: note.isEmpty
            ? 'Their safety timer ran out without a confirmation. '
                'Try reaching them.'
            : 'Timer ran out: $note',
        id: ('unsafe-$peer-${map['id']?.toString() ?? ''}')
            .hashCode
            .remainder(100000),
        payload: Uri(
          path: '/chat',
          queryParameters: {'peer': peer, 'name': name},
        ).toString(),
      ));
    }
  }

  // ---- carpool radar ----

  /// Live rides on the radar, ours and friends'.
  List<CarpoolRide> get carpoolsNow {
    final list = AppData.instance.carpools
        .where((c) => c.isLive && !_carpoolsRemoved.contains(c.id))
        .toList();
    list.sort((a, b) {
      final ta = a.departAt ?? (a.createdAt + 86400000);
      final tb = b.departAt ?? (b.createdAt + 86400000);
      return ta.compareTo(tb);
    });
    return list;
  }

  /// Emits the radar list whenever a ride is offered, updated or removed.
  Stream<List<CarpoolRide>> get carpoolUpdates => _carpoolController.stream;

  /// Offers empty seats, sends the ride to every friend and gossips it.
  Future<CarpoolRide> offerRide({
    required String fromLabel,
    double? fromLat,
    double? fromLng,
    required String toLabel,
    double? toLat,
    double? toLng,
    int? departAt,
    int seats = 3,
    String note = '',
  }) async {
    final now = DateTime.now().millisecondsSinceEpoch;
    final ride = CarpoolRide(
      id: 'ride-$now-${toLabel.hashCode}',
      driverPeer: _myPeerId,
      driverName: _myName,
      fromLabel: fromLabel.trim(),
      fromLat: fromLat,
      fromLng: fromLng,
      toLabel: toLabel.trim(),
      toLat: toLat,
      toLng: toLng,
      departAt: departAt,
      seats: seats.clamp(1, 8).toInt(),
      note: note.trim(),
      createdAt: now,
      updatedAt: now,
    );
    _carpoolsRemoved.remove(ride.id);
    await _saveCarpool(ride);
    await _broadcastCarpool(ride);
    _carpoolController.add(carpoolsNow);
    return ride;
  }

  /// Claims a free seat on someone's ride.
  Future<bool> claimSeat(String id) async {
    final current = _carpoolById(id);
    if (current == null || !current.isLive || current.isFull) return false;
    if (current.hasRider(_myPeerId)) return true;
    final rider = CarpoolRider(
      peerId: _myPeerId,
      name: _myName,
      at: DateTime.now().millisecondsSinceEpoch,
    );
    final updated = current.copyWith(
      riders: [...current.riders, rider],
      updatedAt: DateTime.now().millisecondsSinceEpoch,
    );
    await _saveCarpool(updated);
    await _broadcastCarpool(updated);
    _carpoolController.add(carpoolsNow);
    return true;
  }

  /// Gives up a seat the rider no longer needs.
  Future<bool> releaseSeat(String id) async {
    final current = _carpoolById(id);
    if (current == null || !current.hasRider(_myPeerId)) return false;
    final updated = current.copyWith(
      riders: current.riders.where((r) => r.peerId != _myPeerId).toList(),
      updatedAt: DateTime.now().millisecondsSinceEpoch,
    );
    await _saveCarpool(updated);
    await _broadcastCarpool(updated);
    _carpoolController.add(carpoolsNow);
    return true;
  }

  /// Cancels one of our rides everywhere it reached.
  Future<void> removeCarpool(String id) async {
    _carpoolsRemoved.add(id);
    final list = List<CarpoolRide>.from(AppData.instance.carpools)
      ..removeWhere((c) => c.id == id);
    await AppData.instance.setCarpools(list);
    for (final conn in _connections.values) {
      if (!conn.isOpen) continue;
      unawaited(sendEncrypted(
        conn.peerId,
        {'type': _Wire.carpoolRemove, 'id': id},
      ));
    }
    await _relayMessage({'type': 'carpool_remove', 'id': id});
    _carpoolController.add(carpoolsNow);
  }

  /// Hides a friend's ride on this phone without telling anyone else.
  Future<void> dismissCarpool(String id) async {
    _carpoolsRemoved.add(id);
    final list = List<CarpoolRide>.from(AppData.instance.carpools)
      ..removeWhere((c) => c.id == id);
    await AppData.instance.setCarpools(list);
    _carpoolController.add(carpoolsNow);
  }

  CarpoolRide? _carpoolById(String id) {
    for (final c in AppData.instance.carpools) {
      if (c.id == id) return c;
    }
    return null;
  }

  Future<void> _saveCarpool(CarpoolRide ride) async {
    final list = List<CarpoolRide>.from(AppData.instance.carpools)
      ..removeWhere((c) => c.id == ride.id)
      ..insert(0, ride);
    await AppData.instance.setCarpools(list);
  }

  Future<void> _broadcastCarpool(CarpoolRide ride) async {
    for (final conn in _connections.values) {
      if (!conn.isOpen) continue;
      unawaited(sendEncrypted(
        conn.peerId,
        {'type': _Wire.carpool, ...ride.toJson()},
      ));
    }
    await _relayMessage({'type': 'carpool', ...ride.toJson()});
  }

  void _applyCarpool(Map<String, dynamic> map) {
    final ride = CarpoolRide.fromJson(map);
    if (ride.id.isEmpty ||
        ride.driverPeer.isEmpty ||
        ride.fromLabel.trim().isEmpty ||
        ride.toLabel.trim().isEmpty ||
        ride.seats <= 0) {
      return;
    }
    if (_carpoolsRemoved.contains(ride.id)) return;
    final existing = _carpoolById(ride.id);
    if (!ride.isLive) {
      if (existing != null) {
        final list = List<CarpoolRide>.from(AppData.instance.carpools)
          ..removeWhere((c) => c.id == ride.id);
        unawaited(AppData.instance.setCarpools(list));
        _carpoolController.add(carpoolsNow);
      }
      return;
    }
    if (existing != null && existing.updatedAt >= ride.updatedAt) return;
    final list = List<CarpoolRide>.from(AppData.instance.carpools)
      ..removeWhere((c) => c.id == ride.id)
      ..insert(0, ride);
    unawaited(AppData.instance.setCarpools(list));
    _carpoolController.add(carpoolsNow);
    final mine = ride.driverPeer == _myPeerId;
    final notifId = ride.id.hashCode.remainder(100000);
    if (existing == null && !mine) {
      unawaited(NotificationService.instance.show(
        title: '${ride.driverName} is driving to ${ride.toLabel}',
        body: '${ride.seatsLeft} seat${ride.seatsLeft == 1 ? '' : 's'} '
            'free · from ${ride.fromLabel}',
        id: notifId,
      ));
    } else if (existing != null && mine) {
      final added =
          ride.riders.where((r) => !existing.hasRider(r.peerId)).toList();
      if (added.isNotEmpty) {
        unawaited(NotificationService.instance.show(
          title: added.length == 1
              ? '${added.first.name} grabbed a seat'
              : '${added.length} friends grabbed seats',
          body: 'Your ride to ${ride.toLabel} · ${ride.seatsLeft} left',
          id: notifId,
        ));
      }
    }
  }

  void _applyCarpoolRemove(String id) {
    if (id.isEmpty) return;
    _carpoolsRemoved.add(id);
    final existing = _carpoolById(id);
    if (existing == null) return;
    final list = List<CarpoolRide>.from(AppData.instance.carpools)
      ..removeWhere((c) => c.id == id);
    unawaited(AppData.instance.setCarpools(list));
    _carpoolController.add(carpoolsNow);
    if (existing.driverPeer != _myPeerId && existing.hasRider(_myPeerId)) {
      unawaited(NotificationService.instance.show(
        title: 'Ride cancelled',
        body: '${existing.driverName} cancelled the ride to '
            '${existing.toLabel}',
        id: id.hashCode.remainder(100000),
      ));
    }
  }

  // ---- bulk-buy pooling ----

  /// Live bulk pools from this phone and friends, open ones first.
  List<BulkPool> get poolsNow {
    final list = AppData.instance.pools
        .where((p) => p.isLive && !_poolsRemoved.contains(p.id))
        .toList();
    list.sort((a, b) {
      final byClosed = (a.closed ? 1 : 0).compareTo(b.closed ? 1 : 0);
      if (byClosed != 0) return byClosed;
      return b.updatedAt.compareTo(a.updatedAt);
    });
    return list;
  }

  /// Emits the pool list whenever a pool is started, updated or removed.
  Stream<List<BulkPool>> get poolUpdates => _poolController.stream;

  /// Starts a bulk-buy pool and shares it with friends.
  Future<BulkPool> createPool({
    required String title,
    String store = '',
    String unit = 'unit',
    required double unitPrice,
    double? soloPrice,
    required int targetQty,
    int? deadline,
    String note = '',
  }) async {
    final now = DateTime.now().millisecondsSinceEpoch;
    final maxDeadline = now + BulkPool.lifetime.inMilliseconds;
    final unitLabel = unit.trim().isEmpty ? 'unit' : unit.trim();
    final pool = BulkPool(
      id: 'pool-$now-${title.trim().hashCode}',
      title: title.trim(),
      store: store.trim(),
      unit: unitLabel,
      unitPrice: unitPrice,
      soloPrice:
          soloPrice != null && soloPrice > unitPrice ? soloPrice : null,
      targetQty: targetQty < 1 ? 1 : targetQty,
      note: note.trim(),
      createdBy: _myPeerId,
      createdByName: _myName,
      createdAt: now,
      updatedAt: now,
      deadline: deadline == null
          ? null
          : (deadline > maxDeadline ? maxDeadline : deadline),
    );
    _poolsRemoved.remove(pool.id);
    await _savePool(pool);
    await _broadcastPool(pool);
    _poolController.add(poolsNow);
    return pool;
  }

  /// Adds or changes our share in an open pool.
  Future<bool> joinPool(String id, int qty) async {
    final current = _poolById(id);
    if (current == null || !current.isLive || current.closed) return false;
    if (qty < 1) return false;
    final now = DateTime.now().millisecondsSinceEpoch;
    final share = PoolMember(
      peerId: _myPeerId,
      name: _myName,
      qty: qty > 999 ? 999 : qty,
      at: now,
    );
    final members = List<PoolMember>.from(current.members)
      ..removeWhere((m) => m.peerId == _myPeerId)
      ..add(share);
    final updated = current.copyWith(members: members, updatedAt: now);
    await _savePool(updated);
    await _broadcastPool(updated);
    _poolController.add(poolsNow);
    return true;
  }

  /// Takes our share back out of an open pool.
  Future<bool> leavePool(String id) async {
    final current = _poolById(id);
    if (current == null || !current.isLive || current.closed) return false;
    if (!current.hasMember(_myPeerId)) return false;
    final updated = current.copyWith(
      members: current.members.where((m) => m.peerId != _myPeerId).toList(),
      updatedAt: DateTime.now().millisecondsSinceEpoch,
    );
    await _savePool(updated);
    await _broadcastPool(updated);
    _poolController.add(poolsNow);
    return true;
  }

  /// The creator marks the bulk order placed, closing the pool everywhere.
  Future<bool> closePool(String id) async {
    final current = _poolById(id);
    if (current == null ||
        !current.isLive ||
        current.closed ||
        current.createdBy != _myPeerId) {
      return false;
    }
    final now = DateTime.now().millisecondsSinceEpoch;
    final updated = current.copyWith(
      closed: true,
      closedAt: now,
      updatedAt: now,
    );
    await _savePool(updated);
    await _broadcastPool(updated);
    _poolController.add(poolsNow);
    return true;
  }

  /// Removes one of our pools everywhere it reached.
  Future<void> removePool(String id) async {
    _poolsRemoved.add(id);
    final list = List<BulkPool>.from(AppData.instance.pools)
      ..removeWhere((p) => p.id == id);
    await AppData.instance.setPools(list);
    for (final conn in _connections.values) {
      if (!conn.isOpen) continue;
      unawaited(sendEncrypted(
        conn.peerId,
        {'type': _Wire.poolRemove, 'id': id},
      ));
    }
    await _relayMessage({'type': 'pool_remove', 'id': id});
    _poolController.add(poolsNow);
  }

  /// Hides a friend's pool on this phone without telling anyone else.
  Future<void> dismissPool(String id) async {
    _poolsRemoved.add(id);
    final list = List<BulkPool>.from(AppData.instance.pools)
      ..removeWhere((p) => p.id == id);
    await AppData.instance.setPools(list);
    _poolController.add(poolsNow);
  }

  BulkPool? _poolById(String id) {
    for (final p in AppData.instance.pools) {
      if (p.id == id) return p;
    }
    return null;
  }

  Future<void> _savePool(BulkPool pool) async {
    final list = List<BulkPool>.from(AppData.instance.pools)
      ..removeWhere((p) => p.id == pool.id)
      ..insert(0, pool);
    await AppData.instance.setPools(list);
  }

  Future<void> _broadcastPool(BulkPool pool) async {
    for (final conn in _connections.values) {
      if (!conn.isOpen) continue;
      unawaited(sendEncrypted(
        conn.peerId,
        {'type': _Wire.pool, ...pool.toJson()},
      ));
    }
    await _relayMessage({'type': 'pool', ...pool.toJson()});
  }

  void _applyPool(Map<String, dynamic> map) {
    final pool = BulkPool.fromJson(map);
    if (pool.id.isEmpty ||
        pool.createdBy.isEmpty ||
        pool.title.trim().isEmpty ||
        pool.unitPrice <= 0 ||
        pool.targetQty <= 0) {
      return;
    }
    if (_poolsRemoved.contains(pool.id)) return;
    final existing = _poolById(pool.id);
    if (!pool.isLive) {
      if (existing != null) {
        final list = List<BulkPool>.from(AppData.instance.pools)
          ..removeWhere((p) => p.id == pool.id);
        unawaited(AppData.instance.setPools(list));
        _poolController.add(poolsNow);
      }
      return;
    }
    if (existing != null && existing.updatedAt >= pool.updatedAt) return;
    if (existing != null && existing.closed && !pool.closed) return;
    final list = List<BulkPool>.from(AppData.instance.pools)
      ..removeWhere((p) => p.id == pool.id)
      ..insert(0, pool);
    unawaited(AppData.instance.setPools(list));
    _poolController.add(poolsNow);
    final mine = pool.createdBy == _myPeerId;
    final notifId = pool.id.hashCode.remainder(100000);
    if (existing == null) {
      if (!mine) {
        unawaited(NotificationService.instance.show(
          title: pool.closed
              ? '${pool.createdByName} ordered ${pool.title}'
              : '${pool.createdByName} started a bulk pool',
          body: pool.closed
              ? 'Pool is closed · ${pool.totalQty} ${pool.unit}s claimed'
              : '\$${pool.unitPrice.toStringAsFixed(2)} per ${pool.unit}'
                  '${pool.store.isEmpty ? '' : ' · ${pool.store}'}'
                  ' · target ${pool.targetQty}',
          id: notifId,
        ));
      }
      return;
    }
    if (pool.closed && !existing.closed) {
      if (!mine) {
        final myShare = pool.memberQty(_myPeerId);
        unawaited(NotificationService.instance.show(
          title: 'Bulk pool ordered',
          body: '${pool.createdByName} marked ${pool.title} ordered'
              '${myShare > 0 ? ' · your share: $myShare ${pool.unit}${myShare == 1 ? '' : 's'}' : ''}',
          id: notifId,
        ));
      }
      return;
    }
    if (mine) {
      final joined = <PoolMember>[];
      for (final m in pool.members) {
        if (m.peerId == _myPeerId) continue;
        final before = existing.members.where((e) => e.peerId == m.peerId);
        if (before.isEmpty) {
          joined.add(m);
        } else if (before.first.qty != m.qty) {
          joined.add(m);
        }
      }
      if (joined.isNotEmpty) {
        unawaited(NotificationService.instance.show(
          title: joined.length == 1
              ? '${joined.first.name} joined ${pool.title}'
              : '${joined.length} friends updated ${pool.title}',
          body: joined.length == 1
              ? '${joined.first.qty} ${pool.unit}'
                  '${joined.first.qty == 1 ? '' : 's'} · '
                  '${pool.totalQty} of ${pool.targetQty} claimed'
              : '${pool.totalQty} of ${pool.targetQty} claimed',
          id: notifId,
        ));
      }
    }
  }

  void _applyPoolRemove(String id) {
    if (id.isEmpty) return;
    _poolsRemoved.add(id);
    final existing = _poolById(id);
    if (existing == null) return;
    final list = List<BulkPool>.from(AppData.instance.pools)
      ..removeWhere((p) => p.id == id);
    unawaited(AppData.instance.setPools(list));
    _poolController.add(poolsNow);
    if (existing.createdBy != _myPeerId) {
      unawaited(NotificationService.instance.show(
        title: 'Bulk pool removed',
        body: '${existing.createdByName} removed ${existing.title}',
        id: id.hashCode.remainder(100000),
      ));
    }
  }

  // ---- receipt splits over data channels ----

  /// Live receipt splits involving this phone, newest first.
  List<ReceiptSplit> get splitsNow {
    final list = AppData.instance.splits
        .where((s) => s.isLive && !_splitsRemoved.contains(s.id))
        .toList();
    list.sort((a, b) => b.updatedAt.compareTo(a.updatedAt));
    return list;
  }

  /// Emits the split list whenever a split or share status changes.
  Stream<List<ReceiptSplit>> get splitUpdates => _splitController.stream;

  /// Splits [total] evenly between [friends] and (unless [includeMe] is false)
  /// us, then sends each participant their share directly over the peer data
  /// channel. Returns null when there is nobody to split with or the amount
  /// is too small to give everyone a positive share.
  Future<ReceiptSplit?> createSplit({
    required String merchant,
    required double total,
    String receiptId = '',
    String note = '',
    bool includeMe = true,
    required List<Friend> friends,
  }) async {
    final title = merchant.trim();
    if (title.isEmpty || total <= 0 || !total.isFinite) return null;
    final me = _myPeerId;
    if (me.isEmpty) return null;
    final picked = <Friend>[];
    final seen = <String>{me};
    for (final f in friends) {
      if (f.pending || f.peerId.isEmpty) continue;
      if (seen.add(f.peerId)) picked.add(f);
    }
    if (picked.isEmpty) return null;
    final count = picked.length + (includeMe ? 1 : 0);
    final totalCents = (total * 100).round();
    final per = totalCents ~/ count;
    if (totalCents <= 0 || per <= 0) return null;
    var remainder = totalCents - per * count;
    int nextCents() {
      final c = per + (remainder > 0 ? 1 : 0);
      if (remainder > 0) remainder--;
      return c;
    }

    final now = DateTime.now().millisecondsSinceEpoch;
    final shares = <SplitShare>[];
    if (includeMe) {
      shares.add(SplitShare(
        peerId: me,
        name: _myName,
        amount: nextCents() / 100,
        paid: true,
        paidAt: now,
      ));
    }
    for (final f in picked) {
      shares.add(SplitShare(
        peerId: f.peerId,
        name: f.handle.isEmpty ? f.name.trim() : f.handle,
        amount: nextCents() / 100,
      ));
    }
    final split = ReceiptSplit(
      id: 'split-$now-${title.hashCode}-${picked.length}',
      receiptId: receiptId,
      merchant: title,
      total: totalCents / 100,
      note: note.trim(),
      createdBy: me,
      createdByName: _myName,
      createdAt: now,
      updatedAt: now,
      shares: shares,
    );
    if (!split.isValid) return null;
    _splitsRemoved.remove(split.id);
    await _saveSplit(split);
    unawaited(_deliverSplit(split));
    _splitController.add(splitsNow);
    return split;
  }

  /// Marks one share paid or unpaid. The creator can update any friend's
  /// share; a participant can only update their own.
  Future<bool> markSplitPaid(String id, String sharePeerId, bool paid) async {
    final current = _splitById(id);
    if (current == null || !current.isLive) return false;
    final me = _myPeerId;
    if (current.createdBy != me && sharePeerId != me) return false;
    final share = current.shareFor(sharePeerId);
    if (share == null || share.peerId == current.createdBy) return false;
    if (share.paid == paid) return true;
    final now = DateTime.now().millisecondsSinceEpoch;
    final shares = current.shares
        .map((s) => s.peerId == sharePeerId
            ? s.copyWith(paid: paid, paidAt: paid ? now : null)
            : s)
        .toList();
    final updatedAt = now > current.updatedAt ? now : current.updatedAt + 1;
    final updated = current.copyWith(shares: shares, updatedAt: updatedAt);
    await _saveSplit(updated);
    unawaited(_deliverSplit(updated));
    _splitController.add(splitsNow);
    return true;
  }

  /// The creator removes a split for everyone on it.
  Future<bool> removeSplit(String id) async {
    final current = _splitById(id);
    if (current == null || current.createdBy != _myPeerId) return false;
    _splitsRemoved.add(id);
    final list = List<ReceiptSplit>.from(AppData.instance.splits)
      ..removeWhere((s) => s.id == id);
    await AppData.instance.setSplits(list);
    final message = {
      'type': _Wire.splitRemove,
      'id': id,
      'created_by': _myPeerId,
    };
    for (final peerId in current.shares.map((s) => s.peerId).toSet()) {
      if (peerId == _myPeerId || peerId.isEmpty) continue;
      unawaited(sendEncrypted(peerId, message));
    }
    _splitController.add(splitsNow);
    return true;
  }

  /// Hides a split on this phone without telling the creator.
  Future<void> dismissSplit(String id) async {
    if (id.isEmpty) return;
    _splitsRemoved.add(id);
    final list = List<ReceiptSplit>.from(AppData.instance.splits)
      ..removeWhere((s) => s.id == id);
    await AppData.instance.setSplits(list);
    _splitController.add(splitsNow);
  }

  ReceiptSplit? _splitById(String id) {
    for (final s in AppData.instance.splits) {
      if (s.id == id) return s;
    }
    return null;
  }

  Future<void> _saveSplit(ReceiptSplit split) async {
    final list = List<ReceiptSplit>.from(AppData.instance.splits)
      ..removeWhere((s) => s.id == split.id)
      ..insert(0, split);
    await AppData.instance.setSplits(list);
  }

  /// Sends [split] directly over the data channel to the people involved:
  /// participants when we are the creator, the creator when we are a guest.
  Future<void> _deliverSplit(ReceiptSplit split) async {
    final me = _myPeerId;
    final targets = <String>{};
    if (split.createdBy == me) {
      for (final s in split.shares) {
        if (s.peerId != me) targets.add(s.peerId);
      }
    } else if (split.includes(me)) {
      targets.add(split.createdBy);
    }
    if (targets.isEmpty) return;
    final message = {'type': _Wire.split, ...split.toJson()};
    for (final peerId in targets) {
      unawaited(sendEncrypted(peerId, message));
    }
  }

  /// Pushes splits shared with [peerId] when their data channel opens.
  void _pushSplitsTo(String peerId) {
    if (peerId.isEmpty) return;
    final me = _myPeerId;
    for (final split in AppData.instance.splits) {
      if (!split.isLive || _splitsRemoved.contains(split.id)) continue;
      final fromMe = split.createdBy == me && split.includes(peerId);
      final toMe = split.createdBy == peerId && split.includes(me);
      if (!fromMe && !toMe) continue;
      unawaited(sendEncrypted(
        peerId,
        {'type': _Wire.split, ...split.toJson()},
      ));
    }
  }

  void _removeLocalSplit(String id) {
    final existing = _splitById(id);
    if (existing == null) return;
    final list = List<ReceiptSplit>.from(AppData.instance.splits)
      ..removeWhere((s) => s.id == id);
    unawaited(AppData.instance.setSplits(list));
    _splitController.add(splitsNow);
  }

  void _applySplit(Map<String, dynamic> map, {String? from}) {
    final incoming = ReceiptSplit.fromJson(map);
    if (!incoming.isValid) return;
    final me = _myPeerId;
    if (_splitsRemoved.contains(incoming.id)) return;
    // Only the creator may define or change a split for a guest; a guest can
    // only send updates about a split they are part of, back to the creator.
    if (from != null && from != me) {
      if (incoming.createdBy == me) {
        if (!incoming.includes(from)) return;
      } else if (from != incoming.createdBy) {
        return;
      }
    }
    if (incoming.createdBy != me && !incoming.includes(me)) return;
    if (!incoming.isLive) {
      _removeLocalSplit(incoming.id);
      return;
    }
    final existing = _splitById(incoming.id);
    final mine = incoming.createdBy == me;
    final notifId = incoming.id.hashCode.remainder(100000);
    if (existing == null) {
      // A friend introducing a split to us must be its creator.
      if (!mine && from != null && from != incoming.createdBy) return;
      final list = List<ReceiptSplit>.from(AppData.instance.splits)
        ..removeWhere((s) => s.id == incoming.id)
        ..insert(0, incoming);
      unawaited(AppData.instance.setSplits(list));
      _splitController.add(splitsNow);
      if (!mine) {
        final myShare = incoming.shareFor(me);
        unawaited(NotificationService.instance.show(
          title: '${incoming.createdByName} split a receipt',
          body: '${incoming.title} · \$${incoming.total.toStringAsFixed(2)}'
              '${myShare == null ? '' : ' · your share \$${myShare.amount.toStringAsFixed(2)}'}',
          id: notifId,
        ));
      }
      return;
    }
    if (mine) {
      if (from == null || from == me) return;
      // A participant can only report their own share; merge just that slice
      // and send the creator-authoritative split back to everyone.
      final incomingShare = incoming.shareFor(from);
      final currentShare = existing.shareFor(from);
      if (incomingShare == null || currentShare == null) return;
      if (currentShare.paid == incomingShare.paid) return;
      final shares = existing.shares
          .map((s) => s.peerId == from
              ? s.copyWith(
                  paid: incomingShare.paid,
                  paidAt: incomingShare.paid ? incomingShare.paidAt : null)
              : s)
          .toList();
      final now = DateTime.now().millisecondsSinceEpoch;
      final latest = existing.updatedAt > incoming.updatedAt
          ? existing.updatedAt
          : incoming.updatedAt;
      final updatedAt = now > latest ? now : latest + 1;
      final merged = existing.copyWith(shares: shares, updatedAt: updatedAt);
      unawaited(_saveSplit(merged));
      _splitController.add(splitsNow);
      unawaited(_deliverSplit(merged));
      unawaited(NotificationService.instance.show(
        title: incomingShare.paid
            ? '${currentShare.name} paid their share'
            : '${currentShare.name} marked their share unpaid',
        body: '\$${currentShare.amount.toStringAsFixed(2)} · ${merged.title} · '
            '\$${merged.paidTotal.toStringAsFixed(2)} of '
            '\$${merged.friendsTotal.toStringAsFixed(2)} paid',
        id: notifId,
      ));
      return;
    }
    // Creator-authoritative update for a split we are taking part in.
    if (from != null && from != incoming.createdBy) return;
    if (incoming.updatedAt <= existing.updatedAt) return;
    final list = List<ReceiptSplit>.from(AppData.instance.splits)
      ..removeWhere((s) => s.id == incoming.id)
      ..insert(0, incoming);
    unawaited(AppData.instance.setSplits(list));
    _splitController.add(splitsNow);
    final before = existing.shareFor(me);
    final after = incoming.shareFor(me);
    if (before != null && after != null && before.paid != after.paid) {
      unawaited(NotificationService.instance.show(
        title: after.paid
            ? '${incoming.createdByName} marked your share paid'
            : '${incoming.createdByName} marked your share unpaid',
        body: '\$${after.amount.toStringAsFixed(2)} · ${incoming.title}',
        id: notifId,
      ));
    } else if (!existing.allPaid && incoming.allPaid) {
      unawaited(NotificationService.instance.show(
        title: 'Receipt split settled',
        body: 'Everyone paid their share of '
            '\$${incoming.total.toStringAsFixed(2)} at ${incoming.title}',
        id: notifId,
      ));
    }
  }

  void _applySplitRemove(String id, {String? from, String? createdBy}) {
    if (id.isEmpty) return;
    final existing = _splitById(id);
    if (existing != null) {
      final fromCreator = from == existing.createdBy ||
          (from == null && createdBy == existing.createdBy);
      if (!fromCreator) return;
    }
    _splitsRemoved.add(id);
    if (existing == null) return;
    final list = List<ReceiptSplit>.from(AppData.instance.splits)
      ..removeWhere((s) => s.id == id);
    unawaited(AppData.instance.setSplits(list));
    _splitController.add(splitsNow);
    if (existing.createdBy != _myPeerId) {
      unawaited(NotificationService.instance.show(
        title: 'Receipt split removed',
        body: '${existing.createdByName} removed ${existing.title}',
        id: id.hashCode.remainder(100000),
      ));
    }
  }

  // ---- cheers ----

  /// Counts of cheers friends sent for each of our moments.
  Stream<Map<String, int>> get cheerUpdates => _cheerController.stream;

  int cheerCountFor(String momentId) => _cheerCounts[momentId] ?? 0;

  // ---- group chats ----

  /// A group was created or updated on this phone by a friend.
  Stream<ChatGroup> get groupUpdates => _groupController.stream;

  /// Creates a group with [name], the given friends (peer ids) and an
  /// optional description, invites everyone and returns the group. The
  /// creator is the first admin.
  Future<ChatGroup?> createGroup(
    String name,
    Iterable<String> memberPeerIds, {
    String description = '',
  }) async {
    final clean = name.trim();
    if (clean.isEmpty) return null;
    final me = _myPeerId;
    final members = <String>{me};
    for (final id in memberPeerIds) {
      final peer = id.trim();
      if (peer.isNotEmpty && peer != me) members.add(peer);
    }
    if (members.length < 2) return null;
    final group = ChatGroup(
      id: 'grp-${const Uuid().v4()}',
      name: clean.length > ChatGroup.maxNameLength
          ? clean.substring(0, ChatGroup.maxNameLength)
          : clean,
      memberPeerIds: members.toList(),
      createdAt: DateTime.now().millisecondsSinceEpoch,
      createdBy: me,
      description: _capText(description, ChatGroup.maxDescriptionLength),
      adminPeerIds: [me],
    );
    await AppData.instance.addGroup(group);
    // Invite everyone; each member stores the group and tells nobody else
    // (the creator already knows the full member list).
    for (final peer in group.memberPeerIds) {
      if (peer == me) continue;
      unawaited(sendEncrypted(peer, {
        'type': _Wire.groupInvite,
        'group': group.toJson(),
      }));
    }
    _groupController.add(group);
    return group;
  }

  /// Leaves a group: drops it locally and tells the other members.
  Future<void> leaveGroup(String groupId) async {
    final group = _groupById(groupId);
    await AppData.instance.removeGroup(groupId);
    if (group == null) return;
    final me = _myPeerId;
    for (final peer in group.memberPeerIds) {
      if (peer == me) continue;
      unawaited(sendEncrypted(peer, {
        'type': _Wire.groupLeave,
        'group': groupId,
        'peer': me,
      }));
    }
  }

  /// Updates a group's name or description. Admins only: the change is
  /// broadcast to every member and rejected anywhere else.
  Future<bool> updateGroup({
    required String groupId,
    String? name,
    String? description,
  }) async {
    final group = _groupById(groupId);
    if (group == null) return false;
    final me = _myPeerId;
    if (!group.isAdmin(me)) return false;
    final cleanName = (name ?? group.name).trim();
    final cleanDescription =
        _capText(description ?? group.description, ChatGroup.maxDescriptionLength);
    if (cleanName.isEmpty) return false;
    final updated = ChatGroup(
      id: group.id,
      name: cleanName.length > ChatGroup.maxNameLength
          ? cleanName.substring(0, ChatGroup.maxNameLength)
          : cleanName,
      memberPeerIds: group.memberPeerIds,
      createdAt: group.createdAt,
      createdBy: group.createdBy,
      description: cleanDescription,
      adminPeerIds: group.adminPeerIds,
    );
    await AppData.instance.addGroup(updated);
    for (final peer in group.memberPeerIds) {
      if (peer == me || peer.isEmpty) continue;
      unawaited(sendEncrypted(peer, {
        'type': _Wire.groupInvite,
        'group': updated.toJson(),
      }));
    }
    _groupController.add(updated);
    return true;
  }

  /// Removes a member from a group. Admins only; the removed phone drops the
  /// group when it receives the new member list without them.
  Future<bool> removeGroupMember(String groupId, String peerId) async {
    final group = _groupById(groupId);
    if (group == null) return false;
    final me = _myPeerId;
    if (!group.isAdmin(me)) return false;
    final target = peerId.trim();
    if (target.isEmpty || target == me) return false;
    if (!group.memberPeerIds.contains(target)) return false;
    final members = group.memberPeerIds.where((m) => m != target).toList();
    if (members.length < 2) return false;
    final updated = ChatGroup(
      id: group.id,
      name: group.name,
      memberPeerIds: members,
      createdAt: group.createdAt,
      createdBy: group.createdBy,
      description: group.description,
      adminPeerIds: group.adminPeerIds.where((a) => a != target).toList(),
    );
    await AppData.instance.addGroup(updated);
    for (final peer in updated.memberPeerIds) {
      if (peer == me || peer.isEmpty) continue;
      unawaited(sendEncrypted(peer, {
        'type': _Wire.groupInvite,
        'group': updated.toJson(),
      }));
    }
    // The removed phone no longer accepts the group: a direct kick notice.
    unawaited(sendEncrypted(target, {
      'type': _Wire.groupRemove,
      'group': groupId,
      'peer': me,
    }));
    _groupController.add(updated);
    return true;
  }

  ChatGroup? _groupById(String id) {
    for (final g in AppData.instance.groups) {
      if (g.id == id) return g;
    }
    return null;
  }

  /// Sends a message to every other member of [group]. Each message copy is
  /// a normal DirectMessage tagged with the group id, so the receiving phone
  /// stores and displays it with the existing 1:1 machinery. Same optional
  /// reply/attachment extras as [sendMessage].
  Future<bool> sendGroupMessage(
    ChatGroup group,
    String text, {
    String replyToId = '',
    String attachmentKind = '',
    String attachmentPath = '',
    String attachmentName = '',
    int attachmentBytes = 0,
    int attachmentDurationMs = 0,
  }) async {
    final clean = _capText(text, DirectMessage.maxLength);
    final kind = attachmentKind.trim();
    final allowedKinds = const {'voice', 'image', 'file'};
    final me = _myPeerId;
    if (clean.isEmpty && !allowedKinds.contains(kind)) return false;
    final now = DateTime.now().millisecondsSinceEpoch;
    final base = DirectMessage(
      id: const Uuid().v4(),
      peerId: '',
      myPeerId: me,
      authorPeerId: me,
      authorName: _myName,
      authorHandle: AppData.instance.userHandle,
      text: clean,
      timestamp: now,
      groupId: group.id,
      replyToId: replyToId.trim(),
      attachmentKind: allowedKinds.contains(kind) ? kind : '',
      attachmentPath: attachmentPath.trim(),
      attachmentName: attachmentName.trim(),
      attachmentBytes: attachmentBytes,
      attachmentDurationMs: attachmentDurationMs,
      mine: true,
    );
    await AppData.instance.addMessage(base);
    var delivered = 0;
    for (final peer in group.memberPeerIds) {
      if (peer == me || peer.isEmpty) continue;
      final copy = base.copyWith(peerId: peer);
      final ok = await sendEncrypted(peer, {
        'type': _Wire.dm,
        'message': copy.toWire(),
      });
      if (!ok) continue;
      delivered++;
      await AppData.instance.markGroupSendDelivered(base.id, peer);
    }
    return delivered > 0;
  }

  /// Saves a group received from a friend and notifies the UI.
  void _applyGroupInvite(Map<String, dynamic> map, {String? from}) {
    final json = map['group'];
    if (json is! Map) return;
    final group = ChatGroup.fromJson(Map<String, dynamic>.from(json));
    if (group.id.isEmpty || group.name.isEmpty) return;
    if (group.memberPeerIds.length < 2) return;
    // Only accept invites for groups we're actually in.
    if (!group.memberPeerIds.contains(_myPeerId)) return;
    // Never let a stranger inject a group: the sender must be a member.
    if (from != null && !group.memberPeerIds.contains(from)) return;
    final existing = _groupById(group.id);
    if (existing != null) {
      // An update to a group we hold: only an admin may change it, and a
      // member list that drops us is a kick, not an update.
      if (from != null && !existing.isAdmin(from)) return;
      if (!group.memberPeerIds.contains(_myPeerId)) return;
    }
    unawaited(AppData.instance.addGroup(group));
    _groupController.add(group);
  }

  /// Removes a member who left a group we also belong to.
  void _applyGroupLeave(Map<String, dynamic> map) {
    final groupId = map['group']?.toString() ?? '';
    final peer = map['peer']?.toString() ?? '';
    if (groupId.isEmpty || peer.isEmpty) return;
    final group = _groupById(groupId);
    if (group == null) return;
    if (!group.memberPeerIds.contains(peer)) return;
    final members =
        group.memberPeerIds.where((m) => m != peer).toList();
    if (members.length < 2) {
      // The group folded: everyone left but us.
      unawaited(AppData.instance.removeGroup(groupId));
      return;
    }
    unawaited(AppData.instance.addGroup(ChatGroup(
      id: group.id,
      name: group.name,
      memberPeerIds: members,
      createdAt: group.createdAt,
      createdBy: group.createdBy,
      description: group.description,
      adminPeerIds: group.adminPeerIds,
    )));
  }

  /// An admin removed this phone from a group: drop it locally.
  void _applyGroupRemove(String groupId) {
    if (groupId.isEmpty) return;
    unawaited(AppData.instance.removeGroup(groupId));
  }

  /// Copies an incoming attachment into this phone's chat media storage and
  /// re-points the stored message at the local file.
  Future<void> _importIncomingMedia(DirectMessage message) async {
    final kind = message.attachmentKind;
    final path = message.attachmentPath;
    if (kind.isEmpty || path.isEmpty) return;
    try {
      final imported = await ChatMediaService.instance.importFile(path, kind);
      if (imported == path) return;
      DirectMessage? stored;
      for (final m in AppData.instance.allMessages) {
        if (m.id == message.id) {
          stored = m;
          break;
        }
      }
      if (stored == null) return;
      await AppData.instance.addMessage(
          stored.copyWith(attachmentPath: imported));
    } catch (_) {}
  }

  /// Sends a cheer for a friend's moment directly to its author.
  ///
  /// Cheers are private and direct: they are not queued in the gossip relay.
  Future<bool> cheer({
    required String peerId,
    required String momentId,
    String title = '',
  }) {
    if (peerId.isEmpty || momentId.isEmpty) return Future.value(false);
    if (peerId == _myPeerId) return Future.value(false);
    return sendEncrypted(peerId, {
      'type': _Wire.cheer,
      'moment': momentId,
      'title': title.trim(),
      'name': _myName,
      'username': AppData.instance.userHandle,
    });
  }

  void _applyCheer(Map<String, dynamic> map, {String? from}) {
    final momentId = map['moment']?.toString() ?? '';
    if (momentId.isEmpty) return;
    _cheerCounts[momentId] = (_cheerCounts[momentId] ?? 0) + 1;
    _cheerController.add(Map<String, int>.unmodifiable(_cheerCounts));
    final known = from == null ? null : _friendByPeer(from);
    final handle = (map['username']?.toString() ?? '').trim();
    final rawName = (map['name']?.toString() ?? '').trim();
    final sender = known != null
        ? known.displayName
        : handle.isNotEmpty
            ? '@$handle'
            : rawName.isEmpty
                ? 'A friend'
                : rawName;
    final title = map['title']?.toString().trim() ?? '';
    unawaited(NotificationService.instance.show(
      title: '$sender cheered your moment',
      body: title.isEmpty ? 'Someone liked what you shared' : title,
      id: 'cheer-$momentId'.hashCode.remainder(100000),
    ));
  }

  // ---- public posts ----

  /// Rejects oversized photos from untrusted peers (a degraded photo is tens
  /// of KB; anything near this limit is not a normal post).
  static const int _maxPostImageChars = 400000;

  static String _cleanPostHandle(String raw) =>
      raw.trim().replaceFirst(RegExp(r'^@+'), '');

  Future<void> _saveIncomingPost(Post post) async {
    final list = List<Post>.from(AppData.instance.allPosts)
      ..removeWhere((p) => p.id == post.id)
      ..insert(0, post.copyWith(mine: false));
    await AppData.instance.setPosts(list);
  }

  /// Validates and saves a public post from any peer (friends and strangers
  /// alike). Public posts never create a friend entry.
  Future<void> _applyIncomingPost(Post incoming, {String? from}) async {
    final postId = incoming.id.trim();
    if (postId.isEmpty) return;
    final myId = _myPeerId;
    final authorPeer = incoming.authorPeerId.trim().isNotEmpty
        ? incoming.authorPeerId.trim()
        : (from ?? '');
    if ((myId.isNotEmpty && authorPeer == myId) ||
        (from != null && myId.isNotEmpty && from == myId)) {
      return;
    }
    if (_postsRemoved.contains(postId) ||
        _postsSeen.contains(postId) ||
        AppData.instance.allPosts.any((p) => p.id == postId)) {
      _postsSeen.add(postId);
      return;
    }
    var image = incoming.imageBase64;
    if (image != null && (image.isEmpty || image.length > _maxPostImageChars)) {
      image = null;
    }
    final now = DateTime.now().millisecondsSinceEpoch;
    final rawName = incoming.author.trim();
    final rawHandle = _cleanPostHandle(incoming.authorHandle);
    final placeName = _capText(incoming.placeName, Post.maxPlaceLength);
    final address = _capText(incoming.address, Post.maxPlaceLength);
    final lat = incoming.lat;
    final lng = incoming.lng;
    final coordsOk = lat != null &&
        lng != null &&
        lat.isFinite &&
        lng.isFinite &&
        lat >= -90 &&
        lat <= 90 &&
        lng >= -180 &&
        lng <= 180;
    final clean = Post(
      id: postId,
      author: rawName.length > 60 ? rawName.substring(0, 60) : rawName,
      authorHandle:
          rawHandle.length > 30 ? rawHandle.substring(0, 30) : rawHandle,
      authorPeerId: authorPeer,
      text: _capText(incoming.text, Post.maxLength),
      timestamp: incoming.timestamp > now + 300000 ? now : incoming.timestamp,
      imageBase64: image,
      mine: false,
      placeName: placeName,
      address: address,
      lat: coordsOk ? lat : null,
      lng: coordsOk ? lng : null,
    );
    if (!clean.isValid || !clean.isLive) return;
    _postsSeen.add(postId);
    await _saveIncomingPost(clean);
    if (_postController.isClosed) return;
    _postController.add(clean);
    final handle = clean.authorHandle;
    final name = clean.author.trim();
    final who = handle.isNotEmpty
        ? '@$handle'
        : name.isNotEmpty
            ? name
            : 'Someone';
    final flat = clean.text.replaceAll(RegExp(r'\s+'), ' ').trim();
    final preview = flat.isEmpty
        ? (clean.hasPlace ? 'Shared from ${clean.placeLabel}' : 'Shared a photo')
        : flat;
    unawaited(NotificationService.instance.show(
      title: '$who posted publicly',
      body: preview.length > 90 ? '${preview.substring(0, 90)}…' : preview,
      id: 'post-$postId'.hashCode.remainder(100000),
    ));
  }

  static String _capText(String raw, int max) {
    final trimmed = raw.trim();
    return trimmed.length > max ? trimmed.substring(0, max) : trimmed;
  }

  /// Validates and saves a public story from any peer. Stories never create
  /// friend entries.
  void _applyIncomingStory(Story incoming, {String? from}) {
    final storyId = incoming.id.trim();
    if (storyId.isEmpty) return;
    final myId = _myPeerId;
    final authorPeer = incoming.authorPeerId.trim().isNotEmpty
        ? incoming.authorPeerId.trim()
        : (from ?? '');
    if ((myId.isNotEmpty && authorPeer == myId) ||
        (from != null && myId.isNotEmpty && from == myId)) {
      return;
    }
    if (_storiesRemoved.contains(storyId) ||
        _storiesSeen.contains(storyId) ||
        AppData.instance.allStories.any((s) => s.id == storyId)) {
      _storiesSeen.add(storyId);
      return;
    }
    var image = incoming.imageBase64;
    if (image != null && (image.isEmpty || image.length > _maxPostImageChars)) {
      image = null;
    }
    final caption = _capText(incoming.caption, Story.maxCaptionLength);
    if (caption.isEmpty && image == null) return;
    final lat = incoming.lat;
    final lng = incoming.lng;
    if (!lat.isFinite || !lng.isFinite || lat < -90 || lat > 90 || lng < -180 || lng > 180) {
      return;
    }
    final now = DateTime.now().millisecondsSinceEpoch;
    final rawName = incoming.author.trim();
    final rawPlace = incoming.placeName.trim();
    final clean = Story(
      id: storyId,
      author: rawName.length > 60 ? rawName.substring(0, 60) : rawName,
      authorPeerId: authorPeer,
      place: incoming.place,
      placeName: _capText(rawPlace, Story.maxPlaceLength),
      address: _capText(incoming.address, Story.maxAddressLength),
      lat: lat,
      lng: lng,
      caption: caption,
      timestamp: incoming.timestamp > now + 300000 ? now : incoming.timestamp,
      imageBase64: image,
      mine: false,
      isPublic: true,
    );
    if (!clean.isLive) return;
    _storiesSeen.add(storyId);
    final list = List<Story>.from(AppData.instance.allStories)
      ..removeWhere((s) => s.id == storyId)
      ..insert(0, clean);
    unawaited(AppData.instance.setStories(list));
    if (!_storyController.isClosed) _storyController.add(clean);
    final group = clean.authorPeerId.isNotEmpty
        ? clean.authorPeerId
        : (clean.author.trim().isEmpty ? 'friend' : clean.author.trim());
    final who = clean.author.trim().isEmpty ? 'Someone' : clean.author.trim();
    final flat = clean.caption.replaceAll(RegExp(r'\s+'), ' ').trim();
    final place = clean.placeName.trim();
    final preview = flat.isNotEmpty
        ? flat
        : place.isNotEmpty
            ? 'Story from $place'
            : 'Shared a story';
    unawaited(NotificationService.instance.show(
      title: '$who shared a story',
      body: preview.length > 90 ? '${preview.substring(0, 90)}…' : preview,
      id: 'story-$storyId'.hashCode.remainder(100000),
      payload: Uri(
        path: '/story-viewer',
        queryParameters: {'group': group},
      ).toString(),
    ));
  }

  /// Applies a story removal sent by its author. Never deletes our own story
  /// and ignores a removal whose claimed author doesn't match the stored one.
  void _applyStoryRemove(String id, {String? from, String? authorPeerId}) {
    final storyId = id.trim();
    if (storyId.isEmpty) return;
    Story? existing;
    for (final s in AppData.instance.allStories) {
      if (s.id == storyId) {
        existing = s;
        break;
      }
    }
    if (existing == null) {
      _storiesRemoved.add(storyId);
      return;
    }
    final myId = _myPeerId;
    if (existing.mine || (myId.isNotEmpty && existing.authorPeerId == myId)) {
      return;
    }
    final storedAuthor = existing.authorPeerId.trim();
    final claimed = authorPeerId?.trim() ?? '';
    final sender = from?.trim() ?? '';
    if (storedAuthor.isNotEmpty) {
      if (sender.isNotEmpty && sender != storedAuthor) return;
      if (claimed.isNotEmpty && claimed != storedAuthor) return;
    } else if (sender.isEmpty && claimed.isEmpty) {
      return;
    }
    _storiesRemoved.add(storyId);
    _storiesSeen.add(storyId);
    final list = List<Story>.from(AppData.instance.allStories)
      ..removeWhere((s) => s.id == storyId);
    unawaited(AppData.instance.setStories(list));
  }

  /// Applies a public post removal sent by its author.
  void _applyPostRemove(String id, {String? from, String? authorPeerId}) {
    final postId = id.trim();
    if (postId.isEmpty) return;
    Post? existing;
    for (final p in AppData.instance.allPosts) {
      if (p.id == postId) {
        existing = p;
        break;
      }
    }
    if (existing == null) {
      _postsRemoved.add(postId);
      return;
    }
    final myId = _myPeerId;
    if (existing.mine || (myId.isNotEmpty && existing.authorPeerId == myId)) {
      return;
    }
    final storedAuthor = existing.authorPeerId.trim();
    final claimed = authorPeerId?.trim() ?? '';
    final sender = from?.trim() ?? '';
    if (storedAuthor.isNotEmpty) {
      if (sender.isNotEmpty && sender != storedAuthor) return;
      if (claimed.isNotEmpty && claimed != storedAuthor) return;
    } else if (sender.isEmpty && claimed.isEmpty) {
      return;
    }
    _postsRemoved.add(postId);
    _postsSeen.add(postId);
    final list = List<Post>.from(AppData.instance.allPosts)
      ..removeWhere((p) => p.id == postId);
    unawaited(AppData.instance.setPosts(list));
  }

  // ---- private messages ----

  /// Sends a private message to [peerId]. The message is saved right away
  /// (pending until delivered) and retried automatically when they reconnect.
  ///
  /// [replyToId] threads this message under an earlier one. An attachment is
  /// either a voice note or a picked file/image: [attachmentPath] points at
  /// the local file and [attachmentKind] says which.
  ///
  /// Returns true when it was handed to an open connection immediately.
  Future<bool> sendMessage(
    String peerId,
    String text, {
    String replyToId = '',
    String attachmentKind = '',
    String attachmentPath = '',
    String attachmentName = '',
    int attachmentBytes = 0,
    int attachmentDurationMs = 0,
  }) async {
    final to = peerId.trim();
    final clean = _capText(text, DirectMessage.maxLength);
    final kind = attachmentKind.trim();
    final allowedKinds = const {'voice', 'image', 'file'};
    final myId = _myPeerId;
    if (to.isEmpty || to == myId) return false;
    if (clean.isEmpty && !allowedKinds.contains(kind)) return false;
    final now = DateTime.now().millisecondsSinceEpoch;
    final message = DirectMessage(
      id: const Uuid().v4(),
      peerId: to,
      myPeerId: myId,
      authorPeerId: myId,
      authorName: _myName,
      authorHandle: AppData.instance.userHandle,
      text: clean,
      timestamp: now,
      replyToId: replyToId.trim(),
      attachmentKind: allowedKinds.contains(kind) ? kind : '',
      attachmentPath: attachmentPath.trim(),
      attachmentName: attachmentName.trim(),
      attachmentBytes: attachmentBytes,
      attachmentDurationMs: attachmentDurationMs,
      mine: true,
    );
    await AppData.instance.addMessage(message);
    final conn = _connections[to];
    if (conn != null && conn.isOpen) {
      final ok = await sendEncrypted(
        to,
        {'type': _Wire.dm, 'message': message.toWire()},
      );
      if (ok) {
        await AppData.instance.markMessagesDelivered([message.id]);
        return true;
      }
    }
    unawaited(connect(to));
    return false;
  }

  /// Retries own undelivered messages queued for [peerId] on a fresh link.
  Future<void> _pushMessagesTo(String peerId) async {
    final conn = _connections[peerId];
    if (conn == null || !conn.isOpen) return;
    final myId = _myPeerId;
    final data = AppData.instance;
    final pending = data.messages
        .where((m) => m.mine && !m.delivered)
        .where((m) => m.groupId.isEmpty
            ? m.peerId == peerId
            : !data.groupSendDelivered(m.id).contains(peerId))
        .toList();
    if (pending.isEmpty) return;
    final sent = <String>[];
    for (final m in pending) {
      if (m.groupId.isEmpty) {
        final ok = await sendEncrypted(
          peerId,
          {'type': _Wire.dm, 'message': m.toWire()},
        );
        if (ok) sent.add(m.id);
        continue;
      }
      // Group copy: only for groups both sides are still in.
      final group = _groupById(m.groupId);
      if (group == null) continue;
      if (!group.memberPeerIds.contains(peerId)) continue;
      if (!group.memberPeerIds.contains(myId)) continue;
      final wire = m.toWire()..['to'] = peerId;
      final ok = await sendEncrypted(
        peerId,
        {'type': _Wire.dm, 'message': wire},
      );
      if (ok) await data.markGroupSendDelivered(m.id, peerId);
    }
    if (sent.isNotEmpty) {
      await data.markMessagesDelivered(sent);
    }
  }

  /// Validates and saves a private (or group) message received from [from].
  void _applyIncomingMessage(Map<String, dynamic> map, {String? from}) {
    final json = map['message'];
    if (json is! Map) return;
    final raw = Map<String, dynamic>.from(json);
    final id = raw['id']?.toString().trim() ?? '';
    final kind = (raw['kind']?.toString() ?? '').trim();
    // Voice notes and files always carry a caption; images may be caption-free.
    final text = _capText(raw['text']?.toString() ?? '', DirectMessage.maxLength);
    if (id.isEmpty) return;
    if (text.isEmpty && kind != 'image' && kind != 'file') return;
    final myId = _myPeerId;
    final sender = (raw['author_peer_id']?.toString().trim().isNotEmpty ?? false)
        ? raw['author_peer_id'].toString().trim()
        : (from ?? '').trim();
    if (sender.isEmpty || sender == myId) return;
    if (from != null && from.isNotEmpty && from != sender) return;
    // Group messages are addressed to the group, not to a single peer.
    final groupId = raw['group']?.toString().trim() ?? '';
    if (groupId.isEmpty) {
      final to = raw['to']?.toString().trim() ?? '';
      if (to.isNotEmpty && myId.isNotEmpty && to != myId) return;
    }
    if (AppData.instance.allMessages.any((m) => m.id == id)) return;
    // A group message only counts when we're actually in that group and the
    // sender is a member too (otherwise it's a forged broadcast).
    if (groupId.isNotEmpty) {
      final group = _groupById(groupId);
      if (group == null) return;
      if (!group.memberPeerIds.contains(sender)) return;
      if (!group.memberPeerIds.contains(myId)) return;
    }
    final now = DateTime.now().millisecondsSinceEpoch;
    final rawTs = raw['timestamp'];
    final parsedTs = rawTs is num
        ? rawTs.toInt()
        : int.tryParse(rawTs?.toString() ?? '') ?? 0;
    final ts = parsedTs <= 0
        ? now
        : (parsedTs > now + 300000 ? now : parsedTs);
    final rawName = raw['author']?.toString().trim() ?? '';
    final rawHandle = _cleanPostHandle(raw['author_handle']?.toString() ?? '');
    final allowedKinds = const {'voice', 'image', 'file'};
    final message = DirectMessage(
      id: id,
      peerId: groupId.isNotEmpty ? groupId : sender,
      myPeerId: myId,
      authorPeerId: sender,
      authorName: rawName.length > 60 ? rawName.substring(0, 60) : rawName,
      authorHandle:
          rawHandle.length > 30 ? rawHandle.substring(0, 30) : rawHandle,
      text: text,
      timestamp: ts,
      groupId: groupId,
      replyToId: (raw['reply_to']?.toString() ?? '').trim(),
      attachmentKind: allowedKinds.contains(kind) ? kind : '',
      attachmentPath: (raw['path']?.toString() ?? '').trim(),
      attachmentName: (raw['name']?.toString() ?? '').trim(),
      attachmentBytes: raw['bytes'] is num ? (raw['bytes'] as num).toInt() : 0,
      attachmentDurationMs:
          raw['duration'] is num ? (raw['duration'] as num).toInt() : 0,
      reactions: (raw['reactions'] as Map<String, dynamic>? ?? const {})
          .map((k, v) => MapEntry(k.trim(), v.toString())),
      mine: false,
      read: false,
      delivered: true,
    );
    // An incoming attachment lands in chat media storage, so the app owns
    // the file (the sender's temp path is meaningless on this phone).
    unawaited(_importIncomingMedia(message));
    unawaited(AppData.instance.addMessage(message));
    if (_messageController.isClosed) return;
    _messageController.add(message);
    final known = _friendByPeer(sender);
    final who = known != null && known.name.trim().isNotEmpty
        ? known.name.trim()
        : rawName.isNotEmpty
            ? rawName
            : rawHandle.isNotEmpty
                ? '@$rawHandle'
                : 'A friend';
    final flat = text.replaceAll(RegExp(r'\s+'), ' ').trim();
    // In a group the notification names the group, not just the sender.
    final group = groupId.isEmpty ? null : _groupById(groupId);
    final title = group != null ? '${group.name} · $who' : who;
    unawaited(NotificationService.instance.show(
      title: title,
      body: flat.length > 90 ? '${flat.substring(0, 90)}…' : flat,
      id: 'dm-$id'.hashCode.remainder(100000),
      payload: Uri(
        path: '/chat',
        queryParameters: groupId.isNotEmpty
            ? {'group': groupId}
            : {
                'peer': sender,
                'name': who,
                'handle': rawHandle,
              },
      ).toString(),
    ));
  }

  // ---- gossip relay ----

  /// Ids keep being remembered for [RelayEnvelope.lifetime], then drop off.
  Future<void> _pruneRelaySeen() async {
    final now = DateTime.now().millisecondsSinceEpoch;
    final cutoff = now - RelayEnvelope.lifetime.inMilliseconds;
    _relaySeen.removeWhere((_, at) => at < cutoff);
    await RelayStore.instance.saveSeen(_relaySeen);
  }

  /// Loads the relay history once (queue + seen ids).
  Future<void> _ensureRelayLoaded() async {
    if (_relayLoaded) return;
    _relayLoaded = true;
    _relayQueue = await RelayStore.instance.loadQueue();
    _relaySeen = await RelayStore.instance.loadSeen();
    await _pruneRelaySeen();
  }

  /// Wraps a social message in an envelope and sends it to every friend,
  /// remembering it so it can also be forwarded on their behalf.
  Future<void> _relayMessage(Map<String, dynamic> payload) async {
    await _ensureRelayLoaded();
    _relayCounter++;
    final envelope = RelayEnvelope(
      id: '${_peerId ?? AppData.instance.peerId}-'
          '${DateTime.now().millisecondsSinceEpoch}-$_relayCounter',
      origin: _peerId ?? AppData.instance.peerId,
      originName: _myName,
      at: DateTime.now().millisecondsSinceEpoch,
      payload: payload,
    );
    _relaySeen[envelope.id] = envelope.at;
    _relayQueue.add(envelope);
    unawaited(RelayStore.instance.saveSeen(_relaySeen));
    unawaited(RelayStore.instance.saveQueue(_relayQueue));
    for (final conn in _connections.values) {
      if (!conn.isOpen) continue;
      try {
        await sendEncrypted(
          conn.peerId,
          {'type': _Wire.relay, ...envelope.toJson()},
        );
      } catch (_) {}
    }
  }

  /// Receives a relayed envelope: applies it once, then forwards it.
  Future<void> _handleRelay(Map<String, dynamic> map) async {
    await _ensureRelayLoaded();
    final envelope = RelayEnvelope.fromJson(map);
    if (envelope.id.isEmpty || envelope.payload.isEmpty) return;
    // Already handled (possibly via another friend): drop it.
    if (_relaySeen.containsKey(envelope.id)) return;
    _relaySeen[envelope.id] = DateTime.now().millisecondsSinceEpoch;
    _applyRelayed(envelope.payload);
    if (envelope.canForward) _relayQueue.add(envelope.forwarded());
    unawaited(RelayStore.instance.saveSeen(_relaySeen));
    unawaited(RelayStore.instance.saveQueue(_relayQueue));
    _forwardRelay();
  }

  /// Applies a relayed payload locally, exactly like a direct message.
  void _applyRelayed(Map<String, dynamic> payload) {
    final type = payload['type']?.toString();
    switch (type) {
      case 'story':
        final json = payload['story'];
        if (json is Map) {
          _applyIncomingStory(
            Story.fromJson(Map<String, dynamic>.from(json)),
          );
        }
      case 'story_remove':
        _applyStoryRemove(
          payload['id']?.toString() ?? '',
          authorPeerId: payload['author_peer_id']?.toString(),
        );
      case 'post':
        final json = payload['post'];
        if (json is Map) {
          unawaited(_applyIncomingPost(
            Post.fromJson(Map<String, dynamic>.from(json)),
          ));
        }
      case 'post_remove':
        _applyPostRemove(
          payload['id']?.toString() ?? '',
          authorPeerId: payload['author_peer_id']?.toString(),
        );
      case 'meetup':
        final pin = MeetupPin.fromJson(payload);
        if (pin.isLive && AppData.instance.meetup == null) {
          unawaited(AppData.instance.setMeetup(pin));
          _meetupController.add(pin);
        }
      case 'meetup_event':
        final event = MeetupEvent.fromJson(payload);
        final pin = AppData.instance.meetup;
        if (pin != null && event.pinId == pin.id) {
          _meetupEventController.add(event);
        }
      case 'room':
        _applyRoom(payload);
      case 'deal':
        _applyDeal(payload);
      case 'deal_remove':
        _applyDealRemove(payload['id']?.toString() ?? '');
      case 'price':
        _applyPrice(payload);
      case 'price_remove':
        _applyPriceRemove(payload['id']?.toString() ?? '');
      case 'errand':
        _applyErrand(payload);
      case 'errand_remove':
        _applyErrandRemove(payload['id']?.toString() ?? '');
      case 'carpool':
        _applyCarpool(payload);
      case 'carpool_remove':
        _applyCarpoolRemove(payload['id']?.toString() ?? '');
      case 'pool':
        _applyPool(payload);
      case 'pool_remove':
        _applyPoolRemove(payload['id']?.toString() ?? '');
      case 'split':
        _applySplit(payload);
      case 'split_remove':
        _applySplitRemove(
          payload['id']?.toString() ?? '',
          createdBy: payload['created_by']?.toString(),
        );
      case 'community_post':
        _applyCommunityPost(payload);
      case 'community_post_remove':
        _applyCommunityPostRemove(payload['id']?.toString() ?? '');
      case 'community_event':
        _applyCommunityEvent(payload);
      case 'community_event_remove':
        _applyCommunityEventRemove(payload['id']?.toString() ?? '');
      case 'help':
        _applyHelp(payload);
      case 'help_remove':
        _applyHelpRemove(payload['id']?.toString() ?? '');
    }
  }

  /// Sends every queued envelope to all connected friends (skipping the
  /// origin), then keeps only what still needs forwarding.
  Future<void> _forwardRelay() async {
    if (_relayQueue.isEmpty) return;
    for (final envelope in _relayQueue) {
      if (!envelope.canForward) continue;
      for (final conn in _connections.values) {
        if (!conn.isOpen || conn.peerId == envelope.origin) continue;
        try {
          await sendEncrypted(
            conn.peerId,
            {'type': _Wire.relay, ...envelope.toJson()},
          );
        } catch (_) {}
      }
    }
    // Keep it queued for friends who are offline right now; drop dead ones.
    _relayQueue = _relayQueue.where((e) => e.isLive && e.canForward).toList();
    unawaited(RelayStore.instance.saveQueue(_relayQueue));
  }

  // ---- presence ----

  /// Builds this device's presence: automatic activity from GPS speed plus
  /// battery state.
  Future<Map<String, dynamic>> _myPresence() async {
    FriendActivity activity = FriendActivity.unknown;
    try {
      final pos = Geolocator.getLastKnownPosition().then((p) => p,
          onError: (_) => null);
      final p = await pos;
      if (p != null) {
        activity = FriendPresence.activityForSpeed(p.speed);
      }
    } catch (_) {}
    int? battery;
    bool charging = false;
    try {
      battery = await Battery().batteryLevel;
      charging = (await Battery().batteryState) == BatteryState.charging;
    } catch (_) {}
    return {
      'activity': activity.name,
      'battery': battery,
      'charging': charging,
      'no_streak': NoSpendService.instance.currentStreak,
      'username': AppData.instance.userHandle,
      'availability': AppData.instance.availability,
    };
  }

  /// Sends our presence right away (e.g. after changing our username).
  Future<void> publishPresence() async {
    final status = await _myPresence();
    for (final conn in _connections.values) {
      if (!conn.isOpen) continue;
      unawaited(sendEncrypted(
        conn.peerId,
        {'type': _Wire.presence, ...status},
      ));
    }
  }

  /// Sends our presence to every connected friend every 30 s and marks
  /// friends we haven't heard from recently as offline.
  void _startHeartbeat() {
    _heartbeatTimer ??= Timer.periodic(const Duration(seconds: 30), (_) async {
      await publishPresence();
      // Keep the group's meetup ETAs fresh while a pin is active.
      unawaited(publishMyEta());
      // Same for event rooms: share our live pin every 30 s.
      unawaited(publishRoomPins());
      final stale = <String>[];
      for (final entry in _presence.entries) {
        final at = entry.value.updatedAt;
        if (at != null && DateTime.now().difference(at).inSeconds > 75) {
          stale.add(entry.key);
        }
      }
      if (stale.isNotEmpty) {
        for (final id in stale) {
          _presence[id] = _presence[id]!.copyWith(online: false);
        }
        _presenceController.add(presenceNow);
      }
    });
  }

  void _applyPresence(String peerId, Map<String, dynamic> map) {
    final activity = FriendActivity.values.firstWhere(
      (a) => a.name == map['activity']?.toString(),
      orElse: () => FriendActivity.unknown,
    );
    final rawStreak = (map['no_streak'] as num?)?.toInt() ?? 0;
    _presence[peerId] = (presenceOf(peerId) ??
            FriendPresence(peerId: peerId))
        .copyWith(
      online: true,
      activity: activity,
      battery: (map['battery'] as num?)?.toInt(),
      charging: map['charging'] as bool? ?? false,
      noSpendStreak: rawStreak < 0 ? 0 : rawStreak,
      availability: (map['availability']?.toString() ?? '').trim(),
    );
    // Pick up a username that changed since we added them.
    final handle = map['username']?.toString() ?? '';
    final known = _friendByPeer(peerId);
    if (known != null && handle.isNotEmpty && handle != known.username) {
      _upsertFriend(known.copyWith(username: handle));
    }
    _presenceController.add(presenceNow);
  }

  // ---- local discovery beacon ----

  Future<void> _startBeacon() async {
    try {
      await refreshWifiBroadcast();
      _beacon = await RawDatagramSocket.bind(
        InternetAddress.anyIPv4,
        beaconPort,
        reuseAddress: true,
        reusePort: true,
      );
      _beacon!.broadcastEnabled = true;
      _beacon!.listen(
        (event) {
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
              username: msg['username']?.toString() ?? '',
              seenAt: DateTime.now(),
            );
            _nearbyController.add(nearbyNow);
          } catch (_) {}
        },
        // Sends can fail asynchronously (e.g. broadcast on cellular is not
        // permitted). Discovery is optional; never crash over it.
        onError: (_) {},
        cancelOnError: false,
      );
      // Announce ourselves a few times per minute.
      void announce() {
        final id = _peerId;
        if (id == null) return;
        final payload = utf8.encode(jsonEncode({
          'id': id,
          'name': _myName,
          'username': AppData.instance.userHandle,
        }));
        for (final target in _broadcastTargets()) {
          try {
            _beacon!.send(payload, target, beaconPort);
          } catch (_) {}
        }
      }

      _beaconTimer = Timer.periodic(const Duration(seconds: 5), (_) async {
        await refreshWifiBroadcast();
        announce();
      });
      announce();
    } catch (_) {
      // Discovery is optional: without it, friends are added by id.
    }
  }

  /// Where to broadcast the beacon: the Wi-Fi subnet's broadcast address when
  /// we can work it out, plus the global broadcast. Sending to a subnet
  /// address works on more devices than 255.255.255.255 alone.
  List<InternetAddress> _broadcastTargets() {
    final out = <InternetAddress>[InternetAddress('255.255.255.255')];
    try {
      // Synchronous scan of already-cached interfaces is not available, so
      // use the last known Wi-Fi address (refreshed by [_wifiBroadcast]).
      final b = _wifiBroadcast;
      if (b != null) out.add(InternetAddress(b));
    } catch (_) {}
    return out;
  }

  String? _wifiBroadcast;

  /// Works out the Wi-Fi subnet's broadcast address (assumes /24, the common
  /// case for home routers and hotspots).
  Future<void> refreshWifiBroadcast() async {
    try {
      final interfaces = await NetworkInterface.list(
        type: InternetAddressType.IPv4,
        includeLinkLocal: false,
      );
      for (final iface in interfaces) {
        final n = iface.name.toLowerCase();
        if (!n.startsWith('wlan') && !n.startsWith('ap') && !n.startsWith('swlan')) {
          continue;
        }
        for (final addr in iface.addresses) {
          final parts = addr.address.split('.');
          if (parts.length != 4) continue;
          _wifiBroadcast = '${parts[0]}.${parts[1]}.${parts[2]}.255';
          return;
        }
      }
    } catch (_) {}
  }

  void _startCleanup() {
    _cleanupTimer ??= Timer.periodic(const Duration(seconds: 15), (_) {
      final before = _nearby.length;
      _nearby.removeWhere((_, n) => !n.fresh);
      if (_nearby.length != before) _nearbyController.add(nearbyNow);
    });
    // Safety check-ins need the expirer even before the peer connects.
    _ensureSafetyTimer();
  }

  Future<void> dispose() async {
    _beaconTimer?.cancel();
    _cleanupTimer?.cancel();
    _safetyTimer?.cancel();
    _beacon?.close();
    _beacon = null;
    for (final c in _connections.values) {
      c.close();
    }
    _connections.clear();
    _peer?.destroy();
    _peer = null;
    _started = false;
    if (!_messageController.isClosed) _messageController.close();
  }
}
