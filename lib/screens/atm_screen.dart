import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:geolocator/geolocator.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart';
import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:provider/provider.dart';
import 'package:buckme_savings/theme/app_theme.dart';
import 'package:buckme_savings/data/app_data.dart';
import 'package:buckme_savings/models/atm.dart';
import 'package:buckme_savings/models/extras.dart';
import 'package:buckme_savings/models/meetup.dart';
import 'package:buckme_savings/models/event_room.dart';
import 'package:buckme_savings/models/carpool.dart';
import 'package:buckme_savings/models/deal.dart';
import 'package:buckme_savings/models/errand.dart';
import 'package:buckme_savings/models/spend_zone.dart';
import 'package:buckme_savings/models/trail.dart';
import 'package:share_plus/share_plus.dart';
import 'package:buckme_savings/services/friend_service.dart';
import 'package:buckme_savings/services/feed_service.dart';
import 'package:buckme_savings/services/no_spend_service.dart';
import 'package:buckme_savings/services/route_cache_service.dart';
import 'package:buckme_savings/services/trail_service.dart';
import 'package:buckme_savings/services/tile_cache_provider.dart';
import 'package:buckme_savings/services/live_location_service.dart';
import 'package:buckme_savings/services/bus_location_service.dart';
import 'package:buckme_savings/services/bus_schedule_service.dart';
import 'package:buckme_savings/services/bus_recommender.dart';
import 'package:buckme_savings/services/routing_service.dart';
import 'package:buckme_savings/models/bus_route.dart';
import 'package:buckme_savings/widgets/map_markers.dart';
import 'package:buckme_savings/widgets/offline_chip.dart';
import 'package:buckme_savings/widgets/app_toast.dart';
import 'package:buckme_savings/widgets/buck_map.dart';
import 'package:buckme_savings/widgets/post_composer.dart';
import 'package:buckme_savings/widgets/story_composer.dart';
import 'package:buckme_savings/models/social.dart';

class AtmScreen extends StatefulWidget {
  const AtmScreen({super.key, this.embedded = false});

  /// True when shown inside the tab shell (hides the back arrow).
  final bool embedded;

  @override
  State<AtmScreen> createState() => _AtmScreenState();
}

class _AtmScreenState extends State<AtmScreen> {
  Position? _position;
  String? _error;
  bool _online = true;
  final MapController _mapCtrl = MapController();
  final DraggableScrollableController _sheetCtrl = DraggableScrollableController();
  final LiveLocationService _location = LiveLocationService.instance;
  StreamSubscription<Position>? _posSub;
  StreamSubscription<List<ConnectivityResult>>? _connSub;
  Atm? _selected;
  List<LatLng> _route = [];
  int _routeRequestId = 0;
  bool _placingNote = false;
  /// When true, the next map tap drops the meetup pin.
  bool _placingMeetup = false;
  List<BusLocation> _terminals = [];
  MeetupPin? _meetup;
  Map<String, MeetupEta> _meetupEtas = {};
  List<MeetupEvent> _meetupEvents = [];
  StreamSubscription<MeetupPin?>? _meetupSub;
  StreamSubscription<Map<String, MeetupEta>>? _meetupEtaSub;
  StreamSubscription<MeetupEvent>? _meetupEventSub;
  /// Temporary event rooms and live member pins per room code.
  List<EventRoom> _rooms = [];
  Map<String, Map<String, RoomMember>> _roomMembers = {};
  StreamSubscription<Map<String, Map<String, RoomMember>>>? _roomMembersSub;
  StreamSubscription<EventRoom>? _roomUpdateSub;
  /// When true, the next map tap pins a deal.
  bool _placingDeal = false;
  List<DealPin> _deals = [];
  StreamSubscription<List<DealPin>>? _dealSub;
  /// Errand pings from friends and this phone.
  List<Errand> _errands = [];
  StreamSubscription<List<Errand>>? _errandSub;
  /// Rides on the carpool radar.
  List<CarpoolRide> _carpools = [];
  StreamSubscription<List<CarpoolRide>>? _carpoolSub;
  /// When true, the next map tap places a spend zone.
  bool _placingSpendZone = false;
  /// Local spend zones shown as warning circles and pins.
  List<SpendZone> _spendZones = [];
  /// A saved trail being replayed on the map.
  List<LatLng> _replayPoints = [];

  // ---- bus routes tab ----
  /// Sheet tab: 0 = ATMs, 1 = Terminals, 2 = Bus routes.
  int _tab = 0;
  /// Routes sub-tab: 0 = Suggested, 1 = Popular / search results.
  int _busTab = 0;
  final BusScheduleService _busService = BusScheduleService();
  bool _busLoading = true;
  bool _busOffline = false;
  List<String> _locations = [];
  List<String> _companies = [];
  List<BusRoute> _popular = [];
  List<BusRoute> _results = [];
  bool _hasSearched = false;
  String _resultTitle = '';
  String? _busError;
  String? _from;
  String? _to;
  String? _company;
  TimeOfDay? _depTime;
  List<BusRecommendation> _suggestions = [];
  List<BusRoute> _snapshotRoutes = [];
  List<BusLocation> _allLocations = [];
  BusRoute? _activeRoute;
  List<BusLocation> _waypoints = [];
  List<LatLng> _userRoute = [];
  List<LatLng> _roadRoute = [];
  /// Destination of a route opened from a terminal or a tapped spot, shown
  /// in the sheet while the line is on the map.
  ({LatLng point, String label})? _routeTarget;
  Timer? _suggestionTimer;
  DateTime? _suggestionsAt;
  LatLng? _suggestionsFrom;
  DateTime _now = DateTime.now();

  @override
  void initState() {
    super.initState();
    _position = _location.current;
    _meetup = AppData.instance.meetup;
    _meetupEtas = FriendService.instance.meetupEtasNow;
    _meetupSub = FriendService.instance.meetupUpdates.listen((pin) {
      if (!mounted) return;
      setState(() => _meetup = pin);
      if (pin != null) {
        try {
          _mapCtrl.move(LatLng(pin.lat, pin.lng), 14);
        } catch (_) {}
      }
    });
    _meetupEtaSub =
        FriendService.instance.meetupEtaUpdates.listen((etas) {
      if (mounted) setState(() => _meetupEtas = etas);
    });
    _meetupEventSub = FriendService.instance.meetupEvents.listen((event) {
      if (!mounted) return;
      setState(() => _meetupEvents.insert(0, event));
      AppToast.info(
          context,
          event.arrived
              ? '${event.name} arrived at the meetup'
              : '${event.name} left the meetup');
    });
    _rooms = AppData.instance.rooms.where((r) => r.isLive).toList();
    _roomMembers = FriendService.instance.roomMembersNow;
    _roomMembersSub = FriendService.instance.roomMembers.listen((members) {
      if (mounted) setState(() => _roomMembers = members);
    });
    _roomUpdateSub = FriendService.instance.roomUpdates.listen((room) {
      if (!mounted) return;
      setState(() {
        _rooms = AppData.instance.rooms.where((r) => r.isLive).toList();
      });
      AppToast.info(
          context,
          room.createdBy ==
                  (FriendService.instance.peerId ?? AppData.instance.peerId)
              ? 'Room ${room.code} is live'
              : '${room.createdByName} started room ${room.name} · ${room.code}');
    });
    _deals = FriendService.instance.dealsNow;
    _dealSub = FriendService.instance.dealUpdates.listen((list) {
      if (mounted) setState(() => _deals = list);
    });
    _errands = FriendService.instance.errandsNow;
    _errandSub = FriendService.instance.errandUpdates.listen((list) {
      if (mounted) setState(() => _errands = list);
    });
    _carpools = FriendService.instance.carpoolsNow;
    _carpoolSub = FriendService.instance.carpoolUpdates.listen((list) {
      if (mounted) setState(() => _carpools = list);
    });
    _spendZones = AppData.instance.spendZones;
    _init();
  }

  Future<void> _init() async {
    final conn = await Connectivity().checkConnectivity();
    if (mounted) setState(() => _online = !conn.contains(ConnectivityResult.none));
    _connSub = Connectivity().onConnectivityChanged.listen((results) {
      if (mounted) setState(() => _online = !results.contains(ConnectivityResult.none));
    });
    _posSub = _location.stream.listen((p) {
      if (!mounted) return;
      FriendService.instance.watchLivePosition(p);
      TrailService.instance.addPosition(p);
      setState(() => _position = p);
      if (_selected != null && _online) _showRoute(_selected!);
      _refreshSuggestions();
    });
    // Keep "Leave in…" labels live and re-rank suggestions every 30 s.
    _suggestionTimer =
        Timer.periodic(const Duration(seconds: 30), (_) {
      if (!mounted) return;
      setState(() => _now = DateTime.now());
      _refreshSuggestions(force: true);
    });
    await _location.start();
    if (!mounted) return;
    setState(() {
      _position = _location.current ?? _position;
      _error = _location.error;
    });
    if (_position != null) _focusOnUser();
    CachedTileProvider.prefetch(_userLatLng);
    // Everything lives on this one map: ATMs and bus terminals together.
    final terminals = await BusLocationService.instance.all();
    if (!mounted) return;
    setState(() =>
        _terminals = terminals.where((l) => l.kind == 'terminal').toList());
    unawaited(_loadBus());
  }

  @override
  void dispose() {
    _posSub?.cancel();
    _connSub?.cancel();
    _suggestionTimer?.cancel();
    _meetupSub?.cancel();
    _meetupEtaSub?.cancel();
    _meetupEventSub?.cancel();
    _roomMembersSub?.cancel();
    _roomUpdateSub?.cancel();
    _dealSub?.cancel();
    _errandSub?.cancel();
    _carpoolSub?.cancel();
    _sheetCtrl.dispose();
    super.dispose();
  }

  // ---- meetup ----

  /// Centers the map on the active meetup pin.
  void _focusMeetup() {
    final pin = _meetup;
    if (pin == null) return;
    try {
      _mapCtrl.move(LatLng(pin.lat, pin.lng), 14);
    } catch (_) {}
  }

  /// Drops a meetup pin (after the user taps the map) and shares it.
  Future<void> _saveMeetup(LatLng point) async {
    final label = await _askMeetupLabel();
    if (label == null || !mounted) return;
    final pin = MeetupPin(
      id: DateTime.now().microsecondsSinceEpoch.toString(),
      label: label.isEmpty ? 'Meetup' : label,
      lat: point.latitude,
      lng: point.longitude,
      createdBy: FriendService.instance.peerId ?? AppData.instance.peerId,
      createdByName: AppData.instance.userName,
      createdAt: DateTime.now().millisecondsSinceEpoch,
    );
    await FriendService.instance.shareMeetup(pin);
    if (!mounted) return;
    setState(() => _meetup = pin);
    AppToast.success(context, 'Meetup shared with your friends');
  }

  Future<String?> _askMeetupLabel() {
    final ctrl = TextEditingController();
    return showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: AppTheme.card,
        title: const Text('Meetup pin',
            style: TextStyle(color: AppTheme.textDark)),
        content: TextField(
          controller: ctrl,
          autofocus: true,
          style: const TextStyle(color: AppTheme.textDark),
          decoration: const InputDecoration(
            hintText: 'Where are we meeting? (e.g. BTL Park)',
            hintStyle: TextStyle(color: AppTheme.textMuted),
          ),
          onSubmitted: (v) => Navigator.pop(ctx, v),
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('Cancel')),
          FilledButton(
              onPressed: () => Navigator.pop(ctx, ctrl.text.trim()),
              child: const Text('Share pin')),
        ],
      ),
    );
  }

  Future<void> _clearMeetup() async {
    await FriendService.instance.clearMeetup();
    if (!mounted) return;
    setState(() => _meetup = null);
    AppToast.info(context, 'Meetup cleared');
  }

  // ---- trails ----

  /// Starts or stops recording a breadcrumb trail.
  Future<void> _toggleTrail() async {
    final trails = TrailService.instance;
    if (trails.isRecording) {
      final trail = await trails.stop();
      if (!mounted) return;
      setState(() {});
      if (trail != null) {
        AppToast.success(
            context,
            'Trail saved: ${(trail.distanceMeters / 1000).toStringAsFixed(2)} km '
            'in ${(trail.durationSeconds / 60).round()} min');
      }
    } else {
      await trails.start();
      if (!mounted) return;
      setState(() {});
      AppToast.info(context, 'Recording your trail — move around');
    }
  }

  /// Bottom sheet listing recorded trails: replay on the map or export GPX.
  void _showTrails() {
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: AppTheme.bg,
      shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(24))),
      builder: (ctx) {
        final trails = AppData.instance.trails;
        return StatefulBuilder(
          builder: (ctx, setSheetState) => Container(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
            constraints:
                BoxConstraints(maxHeight: MediaQuery.of(ctx).size.height * 0.7),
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
                        borderRadius: BorderRadius.circular(2)),
                  ),
                ),
                const SizedBox(height: 12),
                const Text('Breadcrumb trails',
                    style: TextStyle(
                        color: AppTheme.textDark,
                        fontWeight: FontWeight.bold,
                        fontSize: 16)),
                const SizedBox(height: 4),
                const Text(
                    'Recorded on this phone only. Replay one on the map or '
                    'export it as GPX.',
                    style:
                        TextStyle(color: AppTheme.textMuted, fontSize: 11)),
                const SizedBox(height: 10),
                if (trails.isEmpty)
                  const Padding(
                    padding: EdgeInsets.symmetric(vertical: 20),
                    child: Text('No trails yet. Tap the timeline button to record one.',
                        style: TextStyle(
                            color: AppTheme.textMuted, fontSize: 12)),
                  )
                else
                  Flexible(
                    child: ListView(
                      shrinkWrap: true,
                      children: [
                        for (final t in trails)
                          Container(
                            margin: const EdgeInsets.only(bottom: 8),
                            padding: const EdgeInsets.all(10),
                            decoration: BoxDecoration(
                                color: AppTheme.card,
                                borderRadius: BorderRadius.circular(12)),
                            child: Row(
                              children: [
                                const Icon(Icons.timeline,
                                    color: AppTheme.accent, size: 20),
                                const SizedBox(width: 10),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Text(t.name,
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: const TextStyle(
                                              color: AppTheme.textDark,
                                              fontWeight: FontWeight.w600,
                                              fontSize: 13)),
                                      Text(
                                        '${(t.distanceMeters / 1000).toStringAsFixed(2)} km · '
                                        '${(t.durationSeconds / 60).round()} min · '
                                        '${t.points.length} points',
                                        style: const TextStyle(
                                            color: AppTheme.textMuted,
                                            fontSize: 10),
                                      ),
                                    ],
                                  ),
                                ),
                                IconButton(
                                  tooltip: 'Show on map',
                                  icon: const Icon(Icons.map_outlined,
                                      color: AppTheme.savings, size: 19),
                                  onPressed: () {
                                    Navigator.pop(ctx);
                                    _replayTrail(t);
                                  },
                                ),
                                IconButton(
                                  tooltip: 'Export GPX',
                                  icon: const Icon(Icons.ios_share,
                                      color: AppTheme.primary, size: 18),
                                  onPressed: () {
                                    unawaited(TrailService.instance.exportGpx(t));
                                  },
                                ),
                                IconButton(
                                  tooltip: 'Delete trail',
                                  icon: const Icon(Icons.delete_outline,
                                      color: AppTheme.textMuted, size: 18),
                                  onPressed: () async {
                                    await TrailService.instance.delete(t.id);
                                    setSheetState(() {});
                                    if (mounted) setState(() {});
                                  },
                                ),
                              ],
                            ),
                          ),
                      ],
                    ),
                  ),
              ],
            ),
          ),
        );
      },
    );
  }

  /// Draws a saved trail on the map and zooms to it.
  void _replayTrail(Trail trail) {
    if (trail.points.length < 2) {
      AppToast.warning(context, 'This trail has too few points to show');
      return;
    }
    final points = trail.points.map((p) => LatLng(p.lat, p.lng)).toList();
    setState(() {
      _replayPoints = points;
      _activeRoute = null;
      _waypoints = [];
      _userRoute = [];
      _roadRoute = [];
      _route = [];
      _routeTarget = null;
    });
    _focusMap(points);
    AppToast.info(context, 'Showing ${trail.name}');
  }

  Future<void> _recenter() async {
    final pos = await _location.refresh();
    if (!mounted) return;
    setState(() {
      _position = pos ?? _position;
      _error = _location.error;
    });
    _focusOnUser();
  }

  void _focusOnUser() {
    try {
      _mapCtrl.move(_userLatLng, _mapCtrl.camera.zoom);
    } catch (_) {}
  }

  List<MapEntry<Atm, double>> _nearest() {
    final origin = _position;
    final list = belizeBankAtms.map((a) {
      final d = origin == null
          ? 0.0
          : Geolocator.distanceBetween(origin.latitude, origin.longitude, a.lat, a.lng);
      return MapEntry(a, d);
    }).toList();
    list.sort((x, y) => x.value.compareTo(y.value));
    return list.take(12).toList();
  }

  /// Bus terminals sorted by distance from the user, nearest first. Distance
  /// is null until the GPS position is known.
  List<MapEntry<BusLocation, double?>> _nearestTerminals() {
    final origin = _position;
    final list = _terminals.map((t) {
      final d = origin == null
          ? null
          : Geolocator.distanceBetween(
              origin.latitude, origin.longitude, t.lat, t.lon);
      return MapEntry(t, d);
    }).toList();
    list.sort((x, y) {
      final a = x.value;
      final b = y.value;
      if (a == null && b == null) return 0;
      if (a == null) return 1;
      if (b == null) return -1;
      return a.compareTo(b);
    });
    return list;
  }

  /// The closest terminal, or null without terminals.
  BusLocation? get _nearestTerminal {
    final sorted = _nearestTerminals();
    return sorted.isEmpty ? null : sorted.first.key;
  }

  /// Centers the map on the closest terminal (when the Terminals tab opens).
  void _focusNearestTerminal() {
    final t = _nearestTerminal;
    if (t == null) return;
    try {
      _mapCtrl.move(t.point, 13);
    } catch (_) {}
  }

  LatLng get _userLatLng => _position == null
      ? const LatLng(17.5046, -88.1962)
      : LatLng(_position!.latitude, _position!.longitude);

  /// Opens the spot options for wherever the user is right now.
  Future<void> _addHere() => _showSpotSheet(_userLatLng);

  /// Opens the composer for a story at [point] (public or local only) or a
  /// public post there, with a map note as the third option.
  Future<void> _showSpotSheet(LatLng point) async {
    final label =
        '${point.latitude.toStringAsFixed(4)}, ${point.longitude.toStringAsFixed(4)}';
    final choice = await showModalBottomSheet<String>(
      context: context,
      backgroundColor: AppTheme.card,
      shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(18))),
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 14, 16, 18),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text('This spot',
                  style: TextStyle(
                      color: AppTheme.textDark,
                      fontSize: 16,
                      fontWeight: FontWeight.bold)),
              const SizedBox(height: 2),
              Text(label,
                  style: const TextStyle(
                      color: AppTheme.textMuted, fontSize: 11)),
              const SizedBox(height: 12),
              _spotOption(
                ctx,
                'story',
                Icons.auto_stories_outlined,
                AppTheme.warning,
                'Add a story',
                'Public for 24h, or keep it local',
              ),
              _spotOption(
                ctx,
                'post',
                Icons.dynamic_feed_outlined,
                AppTheme.primary,
                'Add a post',
                'Public text or photo for 24h',
              ),
              _spotOption(
                ctx,
                'directions',
                Icons.navigation_outlined,
                AppTheme.savings,
                'Directions here',
                'Road route from where you are',
              ),
              _spotOption(
                ctx,
                'note',
                Icons.sticky_note_2_outlined,
                AppTheme.accent,
                'Drop a map note',
                'Private pin on your own map',
              ),
            ],
          ),
        ),
      ),
    );
    if (!mounted || choice == null) return;
    switch (choice) {
      case 'story':
        await showStoryComposer(
          context,
          place: StoryPlace.other,
          placeName: 'Pinned spot',
          address: label,
          lat: point.latitude,
          lng: point.longitude,
        );
      case 'post':
        await showPostComposer(
          context,
          placeName: 'Pinned spot',
          address: label,
          lat: point.latitude,
          lng: point.longitude,
        );
      case 'directions':
        await _showPointRoute(point);
      case 'note':
        await _savePendingNote(point);
    }
  }

  Widget _spotOption(BuildContext ctx, String value, IconData icon,
      Color color, String title, String subtitle) {
    return ListTile(
      contentPadding: EdgeInsets.zero,
      leading: Icon(icon, color: color, size: 22),
      title: Text(title,
          style: const TextStyle(
              color: AppTheme.textDark,
              fontSize: 14,
              fontWeight: FontWeight.w600)),
      subtitle: Text(subtitle,
          style: const TextStyle(color: AppTheme.textMuted, fontSize: 11)),
      onTap: () => Navigator.pop(ctx, value),
    );
  }

  Future<void> _showNote(MapNote note) async {
    final titleCtrl = TextEditingController(text: note.title);
    final noteCtrl = TextEditingController(text: note.note);
    MapNote? updated;
    await showDialog<MapNote?>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: AppTheme.card,
        title: const Text('Map note', style: TextStyle(color: AppTheme.textDark)),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: titleCtrl,
              style: const TextStyle(color: AppTheme.textDark),
              decoration: const InputDecoration(
                labelText: 'Title',
                labelStyle: TextStyle(color: AppTheme.textMuted),
                filled: true,
                fillColor: AppTheme.bg,
              ),
            ),
            const SizedBox(height: 8),
            TextField(
              controller: noteCtrl,
              maxLines: 4,
              style: const TextStyle(color: AppTheme.textDark),
              decoration: const InputDecoration(
                labelText: 'Note',
                labelStyle: TextStyle(color: AppTheme.textMuted),
                filled: true,
                fillColor: AppTheme.bg,
              ),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () async {
              final notes = [...context.read<AppData>().mapNotes]
                ..removeWhere((n) => n.id == note.id);
              await context.read<AppData>().setMapNotes(notes);
              if (ctx.mounted) Navigator.pop(ctx);
            },
            child: const Text('Delete', style: TextStyle(color: Colors.redAccent)),
          ),
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
          TextButton(
            onPressed: () {
              final trimmedTitle = titleCtrl.text.trim();
              final updatedNote = note.copyWith(
                title: trimmedTitle.isEmpty ? 'Untitled note' : trimmedTitle,
                note: noteCtrl.text.trim(),
              );
              updated = updatedNote;
              final notes = [...context.read<AppData>().mapNotes]
                ..removeWhere((n) => n.id == note.id)
                ..add(updatedNote);
              context.read<AppData>().setMapNotes(notes).then((_) {
                if (ctx.mounted) Navigator.pop(ctx);
              });
            },
            child: const Text('Save'),
          ),
        ],
      ),
    );
    titleCtrl.dispose();
    noteCtrl.dispose();
    if (updated != null) {
      final notes = [...context.read<AppData>().mapNotes]
        ..removeWhere((n) => n.id == note.id)
        ..add(updated!);
      await context.read<AppData>().setMapNotes(notes);
    }
  }

  Future<void> _savePendingNote(LatLng point) async {
    final titleCtrl = TextEditingController(text: 'My stop');
    final noteCtrl = TextEditingController();
    if (!mounted) {
      titleCtrl.dispose();
      noteCtrl.dispose();
      return;
    }
    final MapNote? result = await showDialog<MapNote?>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: AppTheme.card,
        title: const Text('New map note', style: TextStyle(color: AppTheme.textDark)),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: titleCtrl,
              style: const TextStyle(color: AppTheme.textDark),
              decoration: const InputDecoration(
                labelText: 'Title',
                labelStyle: TextStyle(color: AppTheme.textMuted),
                filled: true,
                fillColor: AppTheme.bg,
              ),
            ),
            const SizedBox(height: 8),
            TextField(
              controller: noteCtrl,
              maxLines: 4,
              style: const TextStyle(color: AppTheme.textDark),
              decoration: const InputDecoration(
                labelText: 'Note',
                labelStyle: TextStyle(color: AppTheme.textMuted),
                filled: true,
                fillColor: AppTheme.bg,
              ),
            ),
          ],
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
          TextButton(
            onPressed: () {
              final trimmed = titleCtrl.text.trim();
              Navigator.pop(ctx, MapNote(
                id: DateTime.now().microsecondsSinceEpoch.toString(),
                lat: point.latitude,
                lng: point.longitude,
                title: trimmed.isEmpty ? 'Untitled note' : trimmed,
                note: noteCtrl.text.trim(),
              ));
            },
            child: const Text('Drop pin'),
          ),
        ],
      ),
    );
    titleCtrl.dispose();
    noteCtrl.dispose();
    if (result == null) {
      if (mounted) setState(() => _placingNote = false);
      return;
    }
    final notes = [...context.read<AppData>().mapNotes, result];
    await context.read<AppData>().setMapNotes(notes);
    if (!mounted) return;
    setState(() => _placingNote = false);
    AppToast.success(context, 'Note added');
    return;
  }

  Future<void> _showRoute(Atm atm) async {
    final requestId = ++_routeRequestId;
    setState(() {
      _selected = atm;
      _route = [];
      _routeTarget = null;
      // One route on the map at a time: drop any bus route.
      _activeRoute = null;
      _waypoints = [];
      _userRoute = [];
      _roadRoute = [];
    });
    final target = LatLng(atm.lat, atm.lng);
    final route = await RouteCacheService.instance.route(_userLatLng, target);
    if (!mounted || requestId != _routeRequestId) return;
    // No road route (offline): draw a straight line so the direction is clear.
    setState(() => _route = route.length > 1 ? route : [_userLatLng, target]);
    if (_sheetCtrl.isAttached) {
      _sheetCtrl.animateTo(0.24, duration: const Duration(milliseconds: 260), curve: Curves.easeOutCubic);
    }
  }

  /// Draws the road route from where the user is to [target], for any
  /// point: a bus terminal, a tapped spot, a map note. Follows roads via
  /// OSRM and falls back to the bundled terminal cache, then a straight
  /// line, when offline. [label] names the destination in the sheet.
  Future<void> _showPointRoute(LatLng target, {String label = ''}) async {
    final requestId = ++_routeRequestId;
    setState(() {
      _selected = null;
      _activeRoute = null;
      _waypoints = [];
      _userRoute = [];
      _roadRoute = [];
      _route = [];
      _routeTarget = (point: target, label: label);
    });
    final route = await RouteCacheService.instance.route(_userLatLng, target);
    if (!mounted || requestId != _routeRequestId) return;
    setState(() => _route = route.length > 1 ? route : [_userLatLng, target]);
    _focusMap([_userLatLng, target]);
    if (_sheetCtrl.isAttached) {
      _sheetCtrl.animateTo(0.24,
          duration: const Duration(milliseconds: 260),
          curve: Curves.easeOutCubic);
    }
  }

  // ---- bus routes ----

  Future<void> _loadBus() async {
    if (mounted) setState(() => _busLoading = true);
    final r = await Future.wait<dynamic>([
      _busService.getLocations(),
      _busService.getCompanies(),
      _busService.getInitialRoutes(limit: 12),
    ]);
    if (!mounted) return;
    final loc = r[0] as BusListResult<List<String>>;
    final comp = r[1] as BusListResult<List<String>>;
    final init = r[2] as BusListResult<List<BusRoute>>;
    final all = await BusLocationService.instance.all();
    if (!mounted) return;
    setState(() {
      _locations = loc.data;
      _companies = comp.data;
      _popular = init.data;
      _busOffline = loc.offline || comp.offline || init.offline;
      _terminals = all.where((l) => l.kind == 'terminal').toList();
      _allLocations = all;
      _busLoading = false;
    });
    _refreshSuggestions(force: true);
  }

  /// Ranks upcoming buses near the user by walk time plus wait time,
  /// widening the search until something matches.
  Future<void> _refreshSuggestions({bool force = false}) async {
    if (_position == null || _allLocations.isEmpty) return;
    final now = DateTime.now();
    _now = now;
    final at = _suggestionsAt;
    final from = _suggestionsFrom;
    if (!force && at != null && from != null) {
      final seconds = now.difference(at).inSeconds;
      final moved = Geolocator.distanceBetween(
          from.latitude, from.longitude, _userLatLng.latitude, _userLatLng.longitude);
      if (seconds < 12 && moved < 30) return;
    }
    _suggestionsAt = now;
    _suggestionsFrom = _userLatLng;
    if (_snapshotRoutes.isEmpty) {
      _snapshotRoutes = await _busService.getSnapshotRoutes();
      if (!mounted) return;
    }
    final routes = <BusRoute>[..._popular, ..._results, ..._snapshotRoutes];
    const attempts = [(180, 8.0), (360, 8.0), (720, 20.0)];
    List<BusRecommendation> recs = [];
    for (final (window, radius) in attempts) {
      recs = BusRecommender.instance.recommend(
        from: _userLatLng,
        routes: routes,
        locations: _allLocations,
        now: now,
        windowMinutes: window,
        maxDistanceKm: radius,
      );
      if (recs.isNotEmpty) break;
    }
    if (!mounted) return;
    setState(() => _suggestions = recs);
  }

  double _zoomFor(List<LatLng> points) {
    if (points.length < 2) return 12;
    var minLat = points.first.latitude, maxLat = points.first.latitude;
    var minLng = points.first.longitude, maxLng = points.first.longitude;
    for (final p in points) {
      if (p.latitude < minLat) minLat = p.latitude;
      if (p.latitude > maxLat) maxLat = p.latitude;
      if (p.longitude < minLng) minLng = p.longitude;
      if (p.longitude > maxLng) maxLng = p.longitude;
    }
    final span = (maxLat - minLat) > (maxLng - minLng)
        ? maxLat - minLat
        : maxLng - minLng;
    if (span > 8) return 5;
    if (span > 4) return 6;
    if (span > 2) return 6.8;
    if (span > 1) return 7.5;
    if (span > 0.5) return 8.5;
    if (span > 0.2) return 9.5;
    if (span > 0.08) return 10.5;
    return 12;
  }

  void _focusMap(List<LatLng> points) {
    if (points.isEmpty) return;
    final all = [...points];
    if (_position != null) all.add(_userLatLng);
    double lat = 0, lng = 0;
    for (final p in points) {
      lat += p.latitude;
      lng += p.longitude;
    }
    final center = points.length == 1
        ? points.first
        : LatLng(lat / points.length, lng / points.length);
    try {
      _mapCtrl.move(center, _zoomFor(all));
    } catch (_) {}
  }

  Future<void> _setWaypoints(List<String> names, {BusRoute? route}) async {
    final service = BusLocationService.instance;
    var points = await service.findAll(names);
    if (points.isEmpty && route != null) {
      points = await service.findAll([route.origin, route.destination]);
    }
    if (!mounted) return;
    final requestId = ++_routeRequestId;
    setState(() {
      _activeRoute = route;
      _waypoints = points;
      _userRoute = [];
      _roadRoute = [];
      // One route on the map at a time: drop any ATM route.
      _route = [];
      _routeTarget = null;
    });
    if (points.isEmpty) return;
    final targets = points.map((e) => e.point).toList();
    _focusMap(targets);
    RouteCacheService.instance.routeVia(targets).then((path) {
      if (!mounted || requestId != _routeRequestId) return;
      if (path.length > 1) {
        setState(() => _roadRoute = path);
        _focusMap(path);
      }
    });
    if (_position != null) {
      final target = points.first.point;
      final path = await RoutingService.getRoute(_userLatLng, target);
      if (mounted && requestId == _routeRequestId && path.isNotEmpty) {
        setState(() => _userRoute = path);
      }
    }
  }

  void _showRouteWaypoints(BusRoute route, {bool collapseSheet = true}) {
    final names = route.stops.isNotEmpty
        ? route.stops.map((s) => s.location).toList()
        : [route.origin, route.destination];
    _setWaypoints(names, route: route);
    if (collapseSheet && _sheetCtrl.isAttached) {
      _sheetCtrl.animateTo(0.16,
          duration: const Duration(milliseconds: 260),
          curve: Curves.easeOutCubic);
    }
  }

  void _syncMapFromSelection() {
    final from = _from;
    final to = _to;
    if (from != null || to != null) {
      _setWaypoints([if (from != null) from, if (to != null) to]);
    } else {
      setState(() {
        _activeRoute = null;
        _waypoints = [];
        _userRoute = [];
        _roadRoute = [];
      });
      try {
        _mapCtrl.move(_userLatLng, 8);
      } catch (_) {}
    }
  }

  bool _validateSearch() {
    final from = _from;
    final to = _to;
    final company = _company;
    final hasRoute = from != null && to != null;
    if (!hasRoute && (company == null || company.isEmpty)) {
      AppToast.warning(context, 'Choose a departure and destination');
      return false;
    }
    if ((from == null) != (to == null)) {
      AppToast.warning(context, 'Choose both departure and destination');
      return false;
    }
    if (from == to) {
      AppToast.warning(context, 'Departure and destination must differ');
      return false;
    }
    return true;
  }

  Future<void> _search() async {
    final from = _from;
    final to = _to;
    final company = _company;
    final hasRoute = from != null && to != null;
    setState(() {
      _busLoading = true;
      _busError = null;
    });
    BusSearchResult res;
    if (hasRoute) {
      res = await _busService.searchRoutes(
        from: from,
        to: to,
        company: company,
        departureTime: _depTime == null
            ? null
            : formatBusTime(_depTime!.hour, _depTime!.minute),
      );
    } else {
      res = await _busService.getCompanySchedules(company!);
    }
    if (!mounted) return;
    setState(() {
      _busLoading = false;
      _hasSearched = true;
      _results = res.routes;
      _busOffline = res.offline;
      _busError = res.error;
      _resultTitle =
          hasRoute ? 'Buses from $from to $to' : '$company schedules';
      // Search results live in the Popular sub-tab.
      _busTab = 1;
    });
    if (_sheetCtrl.isAttached) {
      _sheetCtrl.animateTo(0.72,
          duration: const Duration(milliseconds: 280),
          curve: Curves.easeOutCubic);
    }
    _refreshSuggestions(force: true);
    if (res.routes.isNotEmpty) {
      final first = res.routes.first;
      final names = first.stops.isNotEmpty
          ? first.stops.map((s) => s.location).toList()
          : [first.origin, first.destination];
      _setWaypoints(names, route: first);
    } else {
      _syncMapFromSelection();
    }
    if (res.offline) {
      AppToast.info(context, 'Offline — showing saved schedule data');
    }
    if (res.error != null) {
      AppToast.error(context, res.error!);
    } else if (res.routes.isEmpty) {
      AppToast.warning(context, 'No buses found for that search');
    }
  }

  Future<void> _showFindBusSheet(BuildContext context) async {
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (sheetCtx) => StatefulBuilder(
        builder: (ctx, setSheetState) {
          void rebuild(VoidCallback fn) {
            fn();
            if (mounted) setState(() {});
            setSheetState(() {});
          }

          return Padding(
            padding:
                EdgeInsets.only(bottom: MediaQuery.of(ctx).viewInsets.bottom),
            child: Container(
              constraints: BoxConstraints(
                  maxHeight: MediaQuery.of(ctx).size.height * 0.9),
              decoration: const BoxDecoration(
                color: AppTheme.bg,
                borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
              ),
              child: SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(16, 10, 16, 24),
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
                            borderRadius: BorderRadius.circular(2)),
                      ),
                    ),
                    const SizedBox(height: 12),
                    Row(
                      children: [
                        Container(
                          width: 36,
                          height: 36,
                          decoration: BoxDecoration(
                              color: AppTheme.primary
                                  .withValues(alpha: 0.14),
                              borderRadius: BorderRadius.circular(10)),
                          child: const Icon(Icons.directions_bus,
                              color: AppTheme.primary, size: 19),
                        ),
                        const SizedBox(width: 10),
                        const Expanded(
                          child: Text('Find a Bus',
                              style: TextStyle(
                                  color: AppTheme.textDark,
                                  fontWeight: FontWeight.bold,
                                  fontSize: 17)),
                        ),
                        IconButton(
                          onPressed: () => Navigator.pop(sheetCtx),
                          tooltip: 'Close',
                          icon: const Icon(Icons.close,
                              color: AppTheme.textMuted),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    _busDropdown(
                      label: 'From',
                      icon: Icons.trip_origin,
                      value: _from,
                      items: _locations,
                      onChanged: (v) {
                        _from = v;
                        _syncMapFromSelection();
                        setSheetState(() {});
                      },
                    ),
                    const SizedBox(height: 8),
                    Align(
                      alignment: Alignment.center,
                      child: InkWell(
                        borderRadius: BorderRadius.circular(20),
                        onTap: () {
                          rebuild(() {
                            final tmp = _from;
                            _from = _to;
                            _to = tmp;
                          });
                          _syncMapFromSelection();
                        },
                        child: Container(
                          padding: const EdgeInsets.all(6),
                          decoration: BoxDecoration(
                              color: AppTheme.primary
                                  .withValues(alpha: 0.15),
                              shape: BoxShape.circle),
                          child: const Icon(Icons.swap_vert,
                              color: AppTheme.primary, size: 18),
                        ),
                      ),
                    ),
                    const SizedBox(height: 8),
                    _busDropdown(
                      label: 'To',
                      icon: Icons.place_outlined,
                      value: _to,
                      items: _locations,
                      onChanged: (v) {
                        _to = v;
                        _syncMapFromSelection();
                        setSheetState(() {});
                      },
                    ),
                    const SizedBox(height: 8),
                    _busDropdown(
                      label: 'Bus company (optional)',
                      icon: Icons.business_outlined,
                      value: _company,
                      items: _companies,
                      allowAny: true,
                      onChanged: (v) => rebuild(
                          () => _company =
                              (v == null || v.isEmpty) ? null : v),
                    ),
                    const SizedBox(height: 8),
                    InkWell(
                      onTap: () async {
                        final t = await showTimePicker(
                          context: ctx,
                          initialTime: _depTime ?? TimeOfDay.now(),
                          helpText: 'Departure time',
                        );
                        if (t != null) {
                          _depTime = t;
                          setSheetState(() {});
                        }
                      },
                      borderRadius: BorderRadius.circular(12),
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 12, vertical: 14),
                        decoration: BoxDecoration(
                            color: const Color(0xFF120B1C),
                            borderRadius: BorderRadius.circular(12),
                            border: Border.all(color: Colors.white10)),
                        child: Row(
                          children: [
                            const Icon(Icons.schedule,
                                color: AppTheme.primary, size: 20),
                            const SizedBox(width: 12),
                            Text(
                              _depTime == null
                                  ? 'Departure time (optional)'
                                  : 'After ${_depTime!.format(ctx)}',
                              style: TextStyle(
                                  color: _depTime == null
                                      ? AppTheme.textMuted
                                      : AppTheme.textDark,
                                  fontSize: 14),
                            ),
                            const Spacer(),
                            if (_depTime != null)
                              GestureDetector(
                                onTap: () => setSheetState(
                                    () => _depTime = null),
                                child: const Icon(Icons.close,
                                    color: AppTheme.textMuted, size: 16),
                              ),
                          ],
                        ),
                      ),
                    ),
                    const SizedBox(height: 14),
                    SizedBox(
                      width: double.infinity,
                      child: ElevatedButton.icon(
                        onPressed: () {
                          FocusScope.of(ctx).unfocus();
                          if (_validateSearch()) {
                            Navigator.pop(sheetCtx);
                            _search();
                          }
                        },
                        icon: const Icon(Icons.search),
                        label: const Text('Search buses',
                            style: TextStyle(fontWeight: FontWeight.w600)),
                        style: ElevatedButton.styleFrom(
                          backgroundColor: AppTheme.primary,
                          foregroundColor: Colors.white,
                          padding: const EdgeInsets.symmetric(vertical: 14),
                          shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(12)),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          );
        },
      ),
    );
  }

  Widget _busDropdown({
    required String label,
    required IconData icon,
    required String? value,
    required List<String> items,
    required ValueChanged<String?> onChanged,
    bool allowAny = false,
  }) {
    return DropdownButtonFormField<String>(
      value: value ?? (allowAny ? '' : null),
      isExpanded: true,
      dropdownColor: AppTheme.card,
      icon: const Icon(Icons.expand_more, color: AppTheme.textMuted),
      style: const TextStyle(color: AppTheme.textDark, fontSize: 14),
      decoration: InputDecoration(
        labelText: label,
        labelStyle: const TextStyle(color: AppTheme.textMuted, fontSize: 13),
        prefixIcon: Icon(icon, color: AppTheme.primary, size: 20),
        filled: true,
        fillColor: const Color(0xFF120B1C),
        contentPadding:
            const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
        border: OutlineInputBorder(
            borderRadius: BorderRadius.circular(12),
            borderSide: BorderSide.none),
        enabledBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(12),
            borderSide: const BorderSide(color: Colors.white10)),
        focusedBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(12),
            borderSide: const BorderSide(color: AppTheme.primary)),
      ),
      items: [
        if (allowAny)
          const DropdownMenuItem(
              value: '',
              child: Text('Any company',
                  style: TextStyle(color: AppTheme.textMuted))),
        ...items.map((e) =>
            DropdownMenuItem(value: e, child: Text(e, overflow: TextOverflow.ellipsis))),
      ],
      onChanged: onChanged,
    );
  }

  @override
  Widget build(BuildContext context) {
    // Rebuild when stories, notes or other shared data changes so the map
    // markers stay current.
    context.watch<AppData>();
    return Scaffold(
      backgroundColor: AppTheme.bg,
      body: SafeArea(
        bottom: false,
        child: Stack(
          children: [
            Positioned.fill(
              child: SafeArea(top: true, bottom: false, child: _buildMap()),
            ),
            Positioned(
              left: 0,
              right: 0,
              top: 0,
              child: SafeArea(bottom: false, child: _buildTopBar()),
            ),
            const Positioned(
              right: 12,
              top: 90,
              child: SafeArea(child: OfflineChip()),
            ),
            Positioned(
              right: 12,
              top: 138,
              child: SafeArea(
                child: FilledButton.icon(
                  onPressed: _addHere,
                  style: FilledButton.styleFrom(
                    backgroundColor: AppTheme.primary,
                    foregroundColor: Colors.white,
                    padding: const EdgeInsets.symmetric(
                        horizontal: 12, vertical: 9),
                    shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(22)),
                  ),
                  icon: const Icon(Icons.add, size: 18),
                  label: const Text(
                    'Add',
                    style: TextStyle(
                        fontWeight: FontWeight.bold, fontSize: 13),
                  ),
                ),
              ),
            ),
            _buildAtmSheet(),
          ],
        ),
      ),
    );
  }

  Widget _buildTopBar() {
    return Container(
      padding: const EdgeInsets.fromLTRB(4, 6, 8, 10),
      decoration: const BoxDecoration(
        color: AppTheme.bg,
        border: Border(bottom: BorderSide(color: Color(0x14FFFFFF))),
      ),
      child: Row(
        children: [
          if (!widget.embedded)
            IconButton(
              onPressed: () => Navigator.pop(context),
              tooltip: 'Back',
              icon: const Icon(Icons.arrow_back_ios_new, color: AppTheme.textDark, size: 20),
            )
          else
            const SizedBox(width: 6),
          Container(
            width: 38,
            height: 38,
            decoration: BoxDecoration(color: AppTheme.primary.withValues(alpha: 0.16), borderRadius: BorderRadius.circular(10)),
            child: const Icon(Icons.atm, color: AppTheme.primary, size: 19),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text('Map',
                    style: TextStyle(fontSize: 17, fontWeight: FontWeight.bold, color: AppTheme.textDark)),
                Text(
                  _position == null
                      ? 'Waiting for GPS...'
                      : 'Live GPS · ${_userLatLng.latitude.toStringAsFixed(4)}, ${_userLatLng.longitude.toStringAsFixed(4)}',
                  style: const TextStyle(fontSize: 11, color: AppTheme.textMuted),
                ),
              ],
            ),
          ),
          IconButton(
            onPressed: _recenter,
            tooltip: 'Recenter',
            icon: const Icon(Icons.my_location, color: AppTheme.textDark),
          ),
          IconButton(
            onPressed: _toggleTrail,
            tooltip: TrailService.instance.isRecording
                ? 'Stop trail'
                : 'Record a trail',
            icon: Icon(
              TrailService.instance.isRecording
                  ? Icons.stop_circle
                  : Icons.timeline,
              color: TrailService.instance.isRecording
                  ? AppTheme.warning
                  : AppTheme.textDark,
            ),
          ),
          IconButton(
            onPressed: () => setState(() {
              _placingNote = !_placingNote;
              if (_placingNote) {
                _placingMeetup = false;
                _placingDeal = false;
                _placingSpendZone = false;
              }
            }),
            tooltip: 'Map note',
            icon: Icon(_placingNote ? Icons.check_circle : Icons.sticky_note_2,
                color: _placingNote ? AppTheme.savings : AppTheme.textDark),
          ),
        ],
      ),
    );
  }

  Widget _buildMap() {
    return SizedBox.expand(
      child: BuckMap(
        mapController: _mapCtrl,
        initialCenter: _userLatLng,
        initialZoom: 13,
        userPoint: _userLatLng,
        placingNote: _placingNote || _placingSpendZone,
        placingNoteLabel: _placingSpendZone
            ? 'Tap the map to place the spend zone'
            : 'Tap the map to drop a note',
        onCancelPlacing: () => setState(() {
          _placingNote = false;
          _placingSpendZone = false;
        }),
        onNoteTap: _showNote,
        onMapLongPress: _showSpotSheet,
        onMapTap: (point) {
          if (_placingNote) {
            setState(() => _placingNote = false);
            _savePendingNote(point);
            return;
          }
          if (_placingMeetup) {
            setState(() => _placingMeetup = false);
            _saveMeetup(point);
            return;
          }
          if (_placingDeal) {
            setState(() => _placingDeal = false);
            _saveDealPin(point);
            return;
          }
          if (_placingSpendZone) {
            setState(() => _placingSpendZone = false);
            _saveSpendZone(point);
            return;
          }
          setState(() {
            _selected = null;
            _route = [];
            _routeTarget = null;
          });
        },
        beforeLayers: [
          if (_route.length > 1)
            AnimatedPolylineLayer(
              points: _route,
              color: AppTheme.primary,
              strokeWidth: 5,
              borderColor: Colors.black54,
            ),
          if (_waypoints.isNotEmpty && _roadRoute.length > 1)
            AnimatedPolylineLayer(
              points: _roadRoute,
              color: AppTheme.primary,
              strokeWidth: 5,
              borderColor: Colors.black54,
            )
          else if (_waypoints.length > 1 && _roadRoute.isEmpty)
            AnimatedPolylineLayer(
              points: _waypoints.map((e) => e.point).toList(),
              color: AppTheme.primary.withValues(alpha: 0.55),
              strokeWidth: 3,
            ),
          if (_userRoute.length > 1)
            AnimatedPolylineLayer(
              points: _userRoute,
              color: AppTheme.savings,
              strokeWidth: 4,
            ),
          // The trail being recorded, drawn as it grows.
          if (TrailService.instance.recording != null &&
              TrailService.instance.recording!.points.length > 1)
            AnimatedPolylineLayer(
              points: TrailService.instance.recording!.points
                  .map((p) => LatLng(p.lat, p.lng))
                  .toList(),
              color: AppTheme.accent,
              strokeWidth: 4,
            ),
          // A saved trail replayed from the trails list.
          if (_replayPoints.length > 1)
            AnimatedPolylineLayer(
              points: _replayPoints,
              color: AppTheme.accent,
              strokeWidth: 4,
              borderColor: Colors.black54,
            ),
          // Pickup → destination lines for rides on the carpool radar.
          ..._carpools
              .where((c) => c.isLive && c.hasFromPin && c.hasToPin)
              .map((c) => AnimatedPolylineLayer(
                    points: [
                      LatLng(c.fromLat!, c.fromLng!),
                      LatLng(c.toLat!, c.toLng!),
                    ],
                    color: AppTheme.primary.withValues(alpha: 0.65),
                    strokeWidth: 3,
                  )),
        ],
        layers: [
          if (_spendZones.isNotEmpty)
            CircleLayer(
              circles: _spendZones
                  .map((z) => CircleMarker(
                        point: LatLng(z.lat, z.lng),
                        radius: z.radius,
                        useRadiusInMeter: true,
                        color: AppTheme.warning.withValues(alpha: 0.12),
                        borderColor: AppTheme.warning.withValues(alpha: 0.75),
                        borderStrokeWidth: 1.5,
                      ))
                  .toList(),
            ),
          MarkerLayer(
            markers: [
              // Meetup pin, when a meetup is active.
              if (_meetup != null)
                Marker(
                  point: LatLng(_meetup!.lat, _meetup!.lng),
                  width: 46,
                  height: 46,
                  child: GestureDetector(
                    onTap: () {
                      try {
                        _mapCtrl.move(LatLng(_meetup!.lat, _meetup!.lng), 15);
                      } catch (_) {}
                      AppToast.info(
                          context, 'Meetup: ${_meetup!.label}');
                    },
                    child: Container(
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: AppTheme.accent.withValues(alpha: 0.18),
                        border: Border.all(color: AppTheme.accent, width: 2),
                      ),
                      child: const Icon(Icons.people_alt,
                          color: AppTheme.accent, size: 22),
                    ),
                  ),
                ),
              // Deal pins friends shared (and ours).
              ..._deals.where((d) => d.isLive).map((d) => Marker(
                    point: LatLng(d.lat, d.lng),
                    width: 40,
                    height: 40,
                    child: GestureDetector(
                      onTap: () => _showDeal(d),
                      child: Container(
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: AppTheme.warning,
                          border: Border.all(color: Colors.white, width: 2),
                          boxShadow: const [
                            BoxShadow(color: Colors.black38, blurRadius: 4),
                          ],
                        ),
                        child: const Icon(Icons.local_offer,
                            color: Colors.white, size: 18),
                      ),
                    ),
                  )),
              // Errand pings pinned to a place.
              ..._errands.where((e) => e.isLive && e.hasPin).map((e) {
                final color = e.status == ErrandStatus.open
                    ? AppTheme.savings
                    : e.status == ErrandStatus.accepted
                        ? AppTheme.warning
                        : AppTheme.textMuted;
                return Marker(
                  point: LatLng(e.lat!, e.lng!),
                  width: 40,
                  height: 40,
                  child: GestureDetector(
                    onTap: () => _showErrand(e),
                    child: Container(
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: color,
                        border: Border.all(color: Colors.white, width: 2),
                        boxShadow: const [
                          BoxShadow(color: Colors.black38, blurRadius: 4),
                        ],
                      ),
                      child: const Icon(Icons.assignment,
                          color: Colors.white, size: 18),
                    ),
                  ),
                );
              }),
              // Carpool radar: pickup and destination pins.
              ..._carpools.where((c) => c.isLive).expand((c) {
                final out = <Marker>[];
                if (c.hasFromPin) {
                  out.add(Marker(
                    point: LatLng(c.fromLat!, c.fromLng!),
                    width: 40,
                    height: 40,
                    child: GestureDetector(
                      onTap: () => _showCarpool(c),
                      child: Container(
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: AppTheme.primary,
                          border: Border.all(color: Colors.white, width: 2),
                          boxShadow: const [
                            BoxShadow(color: Colors.black38, blurRadius: 4),
                          ],
                        ),
                        child: const Icon(Icons.directions_car,
                            color: Colors.white, size: 18),
                      ),
                    ),
                  ));
                }
                if (c.hasToPin) {
                  out.add(Marker(
                    point: LatLng(c.toLat!, c.toLng!),
                    width: 40,
                    height: 40,
                    child: GestureDetector(
                      onTap: () => _showCarpool(c),
                      child: Container(
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: AppTheme.savings,
                          border: Border.all(color: Colors.white, width: 2),
                          boxShadow: const [
                            BoxShadow(color: Colors.black38, blurRadius: 4),
                          ],
                        ),
                        child: const Icon(Icons.flag,
                            color: Colors.white, size: 18),
                      ),
                    ),
                  ));
                }
                return out;
              }),
              // Spend zones saved on this phone.
              ..._spendZones.map((z) => Marker(
                    point: LatLng(z.lat, z.lng),
                    width: 40,
                    height: 40,
                    child: GestureDetector(
                      onTap: () => _showSpendZone(z),
                      child: Container(
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: AppTheme.warning,
                          border: Border.all(color: Colors.white, width: 2),
                          boxShadow: const [
                            BoxShadow(color: Colors.black38, blurRadius: 4),
                          ],
                        ),
                        child: const Icon(Icons.warning_amber_rounded,
                            color: Colors.white, size: 18),
                      ),
                    ),
                  )),
              // Stories friends and we shared at places, one pin per group.
              ...(() {
                final out = <Marker>[];
                for (final entry in FeedService.storyGroups().entries) {
                  final list = entry.value;
                  final latest = list.last;
                  // Only pin stories that carry real coordinates.
                  if (latest.lat == 0 && latest.lng == 0) continue;
                  final mine = entry.key == 'me';
                  out.add(Marker(
                    point: LatLng(latest.lat, latest.lng),
                    width: 42,
                    height: 42,
                    child: GestureDetector(
                      onTap: () => Navigator.pushNamed(
                        context,
                        '/story-viewer',
                        arguments: entry.key,
                      ),
                      child: Container(
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: mine ? AppTheme.savings : AppTheme.warning,
                          border: Border.all(color: Colors.white, width: 2),
                          boxShadow: const [
                            BoxShadow(color: Colors.black38, blurRadius: 4),
                          ],
                        ),
                        child: Stack(
                          clipBehavior: Clip.none,
                          children: [
                            const Center(
                              child: Icon(Icons.auto_stories,
                                  color: Colors.white, size: 18),
                            ),
                            if (list.length > 1)
                              Positioned(
                                right: -3,
                                top: -3,
                                child: Container(
                                  padding: const EdgeInsets.symmetric(
                                      horizontal: 4, vertical: 1),
                                  decoration: BoxDecoration(
                                    color: AppTheme.bg,
                                    borderRadius: BorderRadius.circular(8),
                                  ),
                                  child: Text(
                                    '${list.length}',
                                    style: TextStyle(
                                      color: mine
                                          ? AppTheme.savings
                                          : AppTheme.warning,
                                      fontSize: 9,
                                      fontWeight: FontWeight.bold,
                                    ),
                                  ),
                                ),
                              ),
                          ],
                        ),
                      ),
                    ),
                  ));
                }
                return out;
              })(),
              // Live pins of people in the event rooms we've joined.
              ...(() {
                final my = _myPeer;
                final joinedCodes = _rooms
                    .where((r) => r.joined)
                    .map((r) => r.code)
                    .toSet();
                final seen = <String>{};
                final out = <Marker>[];
                for (final entry in _roomMembers.entries) {
                  if (!joinedCodes.contains(entry.key)) continue;
                  for (final m in entry.value.values) {
                    if (m.peerId == my || !m.isFresh) continue;
                    if (!seen.add(m.peerId)) continue;
                    out.add(Marker(
                      point: LatLng(m.lat, m.lng),
                      width: 40,
                      height: 40,
                      child: GestureDetector(
                        onTap: () {
                          try {
                            _mapCtrl.move(LatLng(m.lat, m.lng), 15);
                          } catch (_) {}
                          final act = _activityText(m.activity);
                          AppToast.info(
                            context,
                            '${m.name}${act.isEmpty ? '' : ' · $act'}'
                            '${m.battery == null ? '' : ' · ${m.battery}% battery'}',
                          );
                        },
                        child: Container(
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            color: AppTheme.primary,
                            border: Border.all(color: Colors.white, width: 2),
                            boxShadow: const [
                              BoxShadow(color: Colors.black38, blurRadius: 4),
                            ],
                          ),
                          alignment: Alignment.center,
                          child: Text(
                            m.name.trim().isEmpty
                                ? '?'
                                : m.name.trim()[0].toUpperCase(),
                            style: const TextStyle(
                                color: Colors.white,
                                fontWeight: FontWeight.bold,
                                fontSize: 14),
                          ),
                        ),
                      ),
                    ));
                  }
                }
                return out;
              })(),
              // Bus route stops, numbered like the bus page.
              ...List.generate(_waypoints.length, (i) {
                final w = _waypoints[i];
                final last = i == _waypoints.length - 1;
                return Marker(
                  point: w.point,
                  width: 38,
                  height: 38,
                  child: WaypointMarker(
                    number: i + 1,
                    color: last ? AppTheme.savings : AppTheme.primary,
                    onTap: () => _setWaypoints([w.name]),
                  ),
                );
              }),
              // Bus terminals share this map with the ATMs.
              ...(() {
                final nearest = _nearestTerminal;
                return _terminals.map((t) {
                  final isNearest = nearest != null && nearest.name == t.name;
                  return Marker(
                    point: t.point,
                    width: isNearest ? 44 : 34,
                    height: isNearest ? 44 : 34,
                    child: GestureDetector(
                      onTap: () => _showPointRoute(t.point, label: t.name),
                      onLongPress: () => showStoryComposer(
                        context,
                        place: StoryPlace.terminal,
                        placeName: t.name,
                        address: t.address ?? 'Bus terminal',
                        lat: t.lat,
                        lng: t.lon,
                      ),
                      child: Container(
                        decoration: isNearest
                            ? BoxDecoration(
                                shape: BoxShape.circle,
                                border: Border.all(
                                    color: AppTheme.savings, width: 2),
                                color: AppTheme.savings.withValues(alpha: 0.15),
                              )
                            : null,
                        child: Image.asset(
                          'assets/bus_terminal_default.png',
                          fit: BoxFit.contain,
                        ),
                      ),
                    ),
                  );
                });
              })(),
              ...belizeBankAtms.map((a) => Marker(
                    point: LatLng(a.lat, a.lng),
                    width: 44,
                    height: 44,
                    child: TweenAnimationBuilder<double>(
                      tween: Tween(begin: 0.5, end: 1),
                      duration: const Duration(milliseconds: 380),
                      curve: Curves.easeOutBack,
                      builder: (ctx, scale, child) =>
                          Transform.scale(scale: scale, child: child),
                      child: GestureDetector(
                        onTap: () => _showRoute(a),
                        onLongPress: () => showStoryComposer(
                          context,
                          place: StoryPlace.atm,
                          placeName: a.name,
                          address: a.address,
                          lat: a.lat,
                          lng: a.lng,
                        ),
                        child: AnimatedScale(
                          duration: const Duration(milliseconds: 200),
                          scale: _selected == a ? 1.25 : 1,
                          child: Image.asset(
                            'assets/gta_atm_default.png',
                            fit: BoxFit.contain,
                          ),
                        ),
                      ),
                    ),
                  )),
            ],
          ),
        ],
      ),
    );
  }

  /// Shows the routes that start, end or stop at [terminal].
  void _routesThroughTerminal(BusLocation terminal) {
    final name = terminal.name.toLowerCase();
    bool matches(BusRoute r) {
      if (r.origin.toLowerCase() == name ||
          r.destination.toLowerCase() == name) {
        return true;
      }
      return r.stops.any((s) => s.location.toLowerCase() == name);
    }

    final list = [..._popular, ..._results, ..._snapshotRoutes, ..._suggestions.map((s) => s.route)];
    final seen = <String>{};
    final found = <BusRoute>[];
    for (final r in list) {
      final key = '${r.company}|${r.route}|${r.departureTime}';
      if (seen.add(key) && matches(r)) found.add(r);
    }
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: Colors.transparent,
      builder: (ctx) => Container(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
        constraints: BoxConstraints(maxHeight: MediaQuery.of(ctx).size.height * 0.7),
        decoration: const BoxDecoration(
          color: AppTheme.bg,
          borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
        ),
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
                    borderRadius: BorderRadius.circular(2)),
              ),
            ),
            const SizedBox(height: 12),
            Text('Routes at ${terminal.name}',
                style: const TextStyle(
                    color: AppTheme.textDark,
                    fontWeight: FontWeight.bold,
                    fontSize: 16)),
            const SizedBox(height: 8),
            if (found.isEmpty)
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 20),
                child: Text('No routes found for this terminal right now.',
                    style:
                        TextStyle(color: AppTheme.textMuted, fontSize: 12)),
              )
            else
              Flexible(
                child: ListView(
                  shrinkWrap: true,
                  children: [
                    for (final r in found)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 10),
                        child: _busRouteCard(r),
                      ),
                  ],
                ),
              ),
          ],
        ),
      ),
    );
  }

  /// Meetup tab: drop a temporary pin everyone can see, with each friend's
  /// live distance and ETA to it.
  Widget _buildMeetupTab() {
    final pin = _meetup;
    final etas = _meetupEtas.values.toList()
      ..sort((a, b) => a.distanceMeters.compareTo(b.distanceMeters));
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            const Icon(Icons.people_alt, color: AppTheme.accent, size: 18),
            const SizedBox(width: 8),
            const Expanded(
              child: Text('Meetup',
                  style: TextStyle(
                      color: AppTheme.textDark,
                      fontWeight: FontWeight.bold,
                      fontSize: 16)),
            ),
            TextButton.icon(
              onPressed: _showTrails,
              icon: const Icon(Icons.timeline, size: 14, color: AppTheme.accent),
              label: const Text('Trails',
                  style: TextStyle(color: AppTheme.accent, fontSize: 12)),
            ),
            if (pin != null)
              TextButton.icon(
                onPressed: _clearMeetup,
                icon: const Icon(Icons.close, size: 14, color: AppTheme.warning),
                label: const Text('Clear',
                    style: TextStyle(color: AppTheme.warning, fontSize: 12)),
              ),
          ],
        ),
        const SizedBox(height: 6),
        if (pin == null) ...[
          const Text(
            'Drop a pin where you\'re meeting and every friend sees it on '
            'their map, with their own distance and ETA. Pins expire after '
            '12 hours.',
            style: TextStyle(color: AppTheme.textMuted, fontSize: 12),
          ),
          const SizedBox(height: 12),
          FilledButton.icon(
            onPressed: () {
              setState(() {
                _placingMeetup = true;
                _placingNote = false;
                _placingDeal = false;
                _placingSpendZone = false;
              });
              if (_sheetCtrl.isAttached) {
                _sheetCtrl.animateTo(0.16,
                    duration: const Duration(milliseconds: 260),
                    curve: Curves.easeOutCubic);
              }
              AppToast.info(context, 'Tap the map to place the meetup pin');
            },
            icon: const Icon(Icons.add_location_alt, size: 16),
            label: const Text('Drop meetup pin'),
          ),
        ] else ...[
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
                color: AppTheme.card,
                borderRadius: BorderRadius.circular(12)),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    const Icon(Icons.people_alt, color: AppTheme.accent, size: 18),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(pin.label,
                          style: const TextStyle(
                              color: AppTheme.textDark,
                              fontWeight: FontWeight.bold,
                              fontSize: 14)),
                    ),
                    Text(
                      pin.createdBy == (FriendService.instance.peerId ?? AppData.instance.peerId)
                          ? 'You'
                          : pin.createdByName,
                      style: const TextStyle(
                          color: AppTheme.textMuted, fontSize: 10),
                    ),
                  ],
                ),
                const SizedBox(height: 4),
                Text(
                  '${pin.lat.toStringAsFixed(5)}, ${pin.lng.toStringAsFixed(5)}',
                  style:
                      const TextStyle(color: AppTheme.textMuted, fontSize: 10),
                ),
                const SizedBox(height: 8),
                Row(
                  children: [
                    ActionChip(
                      avatar: const Icon(Icons.my_location,
                          color: AppTheme.savings, size: 13),
                      label: const Text('Center', style: TextStyle(fontSize: 10)),
                      backgroundColor: AppTheme.savings.withValues(alpha: 0.10),
                      side: BorderSide.none,
                      onPressed: _focusMeetup,
                    ),
                    const SizedBox(width: 6),
                    ActionChip(
                      avatar: const Icon(Icons.sync,
                          color: AppTheme.primary, size: 13),
                      label: const Text('Share my ETA',
                          style: TextStyle(fontSize: 10)),
                      backgroundColor: AppTheme.primary.withValues(alpha: 0.10),
                      side: BorderSide.none,
                      onPressed: () {
                        unawaited(FriendService.instance.publishMyEta());
                        AppToast.success(context, 'ETA shared');
                      },
                    ),
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(height: 12),
          const Text('Who\'s close',
              style: TextStyle(
                  color: AppTheme.textDark,
                  fontWeight: FontWeight.bold,
                  fontSize: 13)),
          const SizedBox(height: 6),
          if (etas.isEmpty)
            const Text('No ETAs yet. Friends get them as they connect.',
                style: TextStyle(color: AppTheme.textMuted, fontSize: 12))
          else
            ...etas.map((e) => Container(
                  margin: const EdgeInsets.only(bottom: 6),
                  padding: const EdgeInsets.symmetric(
                      horizontal: 10, vertical: 8),
                  decoration: BoxDecoration(
                      color: AppTheme.card,
                      borderRadius: BorderRadius.circular(12)),
                  child: Row(
                    children: [
                      const Icon(Icons.person_pin_circle,
                          color: AppTheme.savings, size: 18),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(e.name,
                            style: const TextStyle(
                                color: AppTheme.textDark,
                                fontSize: 13,
                                fontWeight: FontWeight.w600)),
                      ),
                      Text(
                        e.distanceMeters < 950
                            ? '${e.distanceMeters.toStringAsFixed(0)} m'
                            : '${(e.distanceMeters / 1000).toStringAsFixed(2)} km',
                        style: const TextStyle(
                            color: AppTheme.textMuted, fontSize: 11),
                      ),
                      const SizedBox(width: 10),
                      Text(
                        '${e.driveMinutes} min drive · ${e.walkMinutes} min walk',
                        style: const TextStyle(
                            color: AppTheme.primary, fontSize: 10),
                      ),
                    ],
                  ),
                )),
          if (_meetupEvents.isNotEmpty) ...[
            const SizedBox(height: 8),
            const Text('Arrivals',
                style: TextStyle(
                    color: AppTheme.textDark,
                    fontWeight: FontWeight.bold,
                    fontSize: 13)),
            const SizedBox(height: 4),
            ..._meetupEvents.take(6).map((e) => Padding(
                  padding: const EdgeInsets.only(bottom: 3),
                  child: Row(
                    children: [
                      Icon(
                        e.arrived ? Icons.check_circle : Icons.directions_run,
                        size: 13,
                        color: e.arrived
                            ? AppTheme.savings
                            : AppTheme.textMuted,
                      ),
                      const SizedBox(width: 6),
                      Expanded(
                        child: Text(
                          '${e.name} ${e.arrived ? 'arrived' : 'left'}',
                          style: const TextStyle(
                              color: AppTheme.textMuted, fontSize: 11),
                        ),
                      ),
                      Text(
                        _clock(DateTime.fromMillisecondsSinceEpoch(e.at)),
                        style: const TextStyle(
                            color: AppTheme.textMuted, fontSize: 10),
                      ),
                    ],
                  ),
                )),
          ],
        ],
        const SizedBox(height: 16),
        ..._buildRoomsSection(),
        const SizedBox(height: 16),
        ..._buildDealsSection(),
        const SizedBox(height: 16),
        ..._buildErrandsSection(),
        const SizedBox(height: 16),
        ..._buildCarpoolsSection(),
        const SizedBox(height: 16),
        ..._buildSpendZonesSection(),
      ],
    );
  }

  String _clock(DateTime t) {
    final h = t.hour % 12 == 0 ? 12 : t.hour % 12;
    final m = t.minute.toString().padLeft(2, '0');
    return '$h:$m ${t.hour < 12 ? 'AM' : 'PM'}';
  }

  // ---- deal pins ----

  double _dealDistance(DealPin d) => const Distance()
      .as(LengthUnit.Meter, _userLatLng, LatLng(d.lat, d.lng))
      .toDouble();

  Future<void> _saveDealPin(LatLng point) async {
    final form = await _askDealDetails();
    if (form == null || !mounted) return;
    final deal = DealPin(
      id: '${DateTime.now().microsecondsSinceEpoch}-${form.title.hashCode}',
      title: form.title,
      store: form.store,
      price: form.price,
      wasPrice: form.wasPrice,
      note: form.note,
      lat: point.latitude,
      lng: point.longitude,
      createdBy: FriendService.instance.peerId ?? AppData.instance.peerId,
      createdByName: AppData.instance.userName,
      createdAt: DateTime.now().millisecondsSinceEpoch,
    );
    await FriendService.instance.shareDeal(deal);
    if (!mounted) return;
    setState(() => _deals = FriendService.instance.dealsNow);
    AppToast.success(
        context, 'Deal shared · \$${deal.price.toStringAsFixed(2)}');
  }

  Future<({String title, String store, double price, double? wasPrice, String note})?>
      _askDealDetails() async {
    final title = TextEditingController();
    final store = TextEditingController();
    final price = TextEditingController();
    final was = TextEditingController();
    final note = TextEditingController();
    String? error;
    final result = await showDialog<
        ({String title, String store, double price, double? wasPrice, String note})>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setLocal) => AlertDialog(
          backgroundColor: AppTheme.card,
          title: const Text('Share a deal',
              style: TextStyle(fontSize: 17, fontWeight: FontWeight.bold)),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'Pin a good price you found so friends nearby can grab it '
                  'too. Deals expire after 24 hours.',
                  style: TextStyle(color: AppTheme.textMuted, fontSize: 12),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: title,
                  autofocus: true,
                  textCapitalization: TextCapitalization.sentences,
                  decoration: const InputDecoration(
                    labelText: 'What\'s the deal?',
                    hintText: 'e.g. Rice 5 kg',
                  ),
                ),
                TextField(
                  controller: store,
                  textCapitalization: TextCapitalization.words,
                  decoration: const InputDecoration(
                    labelText: 'Store / place',
                    hintText: 'e.g. Central market',
                  ),
                ),
                Row(
                  children: [
                    Expanded(
                      child: TextField(
                        controller: price,
                        keyboardType: const TextInputType.numberWithOptions(
                            decimal: true),
                        decoration: const InputDecoration(
                          labelText: 'Price',
                          prefixText: '\$ ',
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: TextField(
                        controller: was,
                        keyboardType: const TextInputType.numberWithOptions(
                            decimal: true),
                        decoration: const InputDecoration(
                          labelText: 'Was (optional)',
                          prefixText: '\$ ',
                        ),
                      ),
                    ),
                  ],
                ),
                TextField(
                  controller: note,
                  textCapitalization: TextCapitalization.sentences,
                  decoration: const InputDecoration(
                    labelText: 'Note (optional)',
                    hintText: 'e.g. only until Sunday',
                  ),
                ),
                if (error != null)
                  Padding(
                    padding: const EdgeInsets.only(top: 8),
                    child: Text(error!,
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
                final t = title.text.trim();
                final p = double.tryParse(price.text.trim().replaceAll(',', '.'));
                if (t.isEmpty) {
                  setLocal(() => error = 'Give the deal a title');
                  return;
                }
                if (p == null || p <= 0) {
                  setLocal(() => error = 'Enter the deal price');
                  return;
                }
                double? w;
                final wasText = was.text.trim();
                if (wasText.isNotEmpty) {
                  w = double.tryParse(wasText.replaceAll(',', '.'));
                  if (w == null || w <= 0) {
                    setLocal(() => error = 'Was price should be a number');
                    return;
                  }
                }
                Navigator.pop(ctx, (
                  title: t,
                  store: store.text.trim().isEmpty
                      ? 'Somewhere nearby'
                      : store.text.trim(),
                  price: p,
                  wasPrice: w,
                  note: note.text.trim(),
                ));
              },
              child: const Text('Share'),
            ),
          ],
        ),
      ),
    );
    title.dispose();
    store.dispose();
    price.dispose();
    was.dispose();
    note.dispose();
    return result;
  }

  void _showDeal(DealPin d) {
    final mine = d.createdBy == _myPeer;
    final saving = d.saving;
    final pct = d.discountPercent;
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: AppTheme.card,
      shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(18))),
      builder: (ctx) => Padding(
        padding: const EdgeInsets.fromLTRB(20, 16, 20, 24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Container(
                  width: 34,
                  height: 34,
                  decoration: const BoxDecoration(
                      color: AppTheme.warning, shape: BoxShape.circle),
                  child: const Icon(Icons.local_offer,
                      color: Colors.white, size: 17),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(d.title,
                          style: const TextStyle(
                              color: AppTheme.textDark,
                              fontWeight: FontWeight.bold,
                              fontSize: 16)),
                      Text(d.store,
                          style: const TextStyle(
                              color: AppTheme.textMuted, fontSize: 12)),
                    ],
                  ),
                ),
                Text(d.leftLabel,
                    style: const TextStyle(
                        color: AppTheme.warning, fontSize: 11)),
              ],
            ),
            const SizedBox(height: 12),
            Row(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                Text('\$${d.price.toStringAsFixed(2)}',
                    style: const TextStyle(
                        color: AppTheme.savings,
                        fontWeight: FontWeight.bold,
                        fontSize: 26)),
                if (d.wasPrice != null && saving != null) ...[
                  const SizedBox(width: 8),
                  Padding(
                    padding: const EdgeInsets.only(bottom: 4),
                    child: Text('\$${d.wasPrice!.toStringAsFixed(2)}',
                        style: const TextStyle(
                            color: AppTheme.textMuted,
                            fontSize: 13,
                            decoration: TextDecoration.lineThrough)),
                  ),
                  const SizedBox(width: 8),
                  Padding(
                    padding: const EdgeInsets.only(bottom: 5),
                    child: Text(
                      'Save \$${saving.toStringAsFixed(2)}'
                      '${pct == null ? '' : ' · $pct% off'}',
                      style: const TextStyle(
                          color: AppTheme.savings,
                          fontWeight: FontWeight.w600,
                          fontSize: 12),
                    ),
                  ),
                ],
              ],
            ),
            if (d.note.isNotEmpty) ...[
              const SizedBox(height: 8),
              Text(d.note,
                  style: const TextStyle(
                      color: AppTheme.textDark, fontSize: 13, height: 1.35)),
            ],
            const SizedBox(height: 8),
            Text(
              'Shared by ${mine ? 'you' : d.createdByName} · '
              '${d.lat.toStringAsFixed(4)}, ${d.lng.toStringAsFixed(4)}',
              style: const TextStyle(color: AppTheme.textMuted, fontSize: 11),
            ),
            const SizedBox(height: 12),
            Row(
              children: [
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: () {
                      Navigator.pop(ctx);
                      try {
                        _mapCtrl.move(LatLng(d.lat, d.lng), 16);
                      } catch (_) {}
                    },
                    icon: const Icon(Icons.my_location, size: 15),
                    label: const Text('Center on map'),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: FilledButton.icon(
                    style: FilledButton.styleFrom(
                      backgroundColor:
                          mine ? AppTheme.warning : AppTheme.card,
                      foregroundColor: mine ? Colors.white : AppTheme.textDark,
                    ),
                    onPressed: () async {
                      Navigator.pop(ctx);
                      if (mine) {
                        await FriendService.instance.removeDeal(d.id);
                      } else {
                        await FriendService.instance.dismissDeal(d.id);
                      }
                      if (!mounted) return;
                      setState(() => _deals = FriendService.instance.dealsNow);
                      AppToast.info(context,
                          mine ? 'Deal removed' : 'Deal hidden on this phone');
                    },
                    icon: Icon(mine ? Icons.delete_outline : Icons.visibility_off,
                        size: 15),
                    label: Text(mine ? 'Remove' : 'Hide'),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  List<Widget> _buildDealsSection() {
    final live = _deals.where((d) => d.isLive).toList()
      ..sort((a, b) => _dealDistance(a).compareTo(_dealDistance(b)));
    return [
      Row(
        children: [
          const Icon(Icons.local_offer, color: AppTheme.warning, size: 18),
          const SizedBox(width: 8),
          const Expanded(
            child: Text('Deal pins',
                style: TextStyle(
                    color: AppTheme.textDark,
                    fontWeight: FontWeight.bold,
                    fontSize: 14)),
          ),
          TextButton.icon(
            onPressed: () {
              setState(() {
                _placingDeal = true;
                _placingMeetup = false;
                _placingNote = false;
                _placingSpendZone = false;
              });
              if (_sheetCtrl.isAttached) {
                _sheetCtrl.animateTo(0.16,
                    duration: const Duration(milliseconds: 260),
                    curve: Curves.easeOutCubic);
              }
              AppToast.info(context, 'Tap the map to pin the deal');
            },
            icon: const Icon(Icons.add_location_alt,
                size: 14, color: AppTheme.warning),
            label: const Text('Drop deal',
                style: TextStyle(color: AppTheme.warning, fontSize: 12)),
          ),
        ],
      ),
      const Text(
        'Good prices friends found nearby: item, store and how much you save. '
        'Pins expire after 24 hours.',
        style: TextStyle(color: AppTheme.textMuted, fontSize: 11),
      ),
      const SizedBox(height: 8),
      if (live.isEmpty)
        const Text('No deals pinned yet. Found a bargain? Drop a pin.',
            style: TextStyle(color: AppTheme.textMuted, fontSize: 12))
      else
        ...live.map((d) {
          final mine = d.createdBy == _myPeer;
          final meters = _dealDistance(d);
          final saving = d.saving;
          final pct = d.discountPercent;
          return Container(
            margin: const EdgeInsets.only(bottom: 8),
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(
              color: AppTheme.card,
              borderRadius: BorderRadius.circular(12),
              border: mine
                  ? Border.all(color: AppTheme.warning.withValues(alpha: 0.5))
                  : null,
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    const Icon(Icons.local_offer,
                        color: AppTheme.warning, size: 16),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(d.title,
                          style: const TextStyle(
                              color: AppTheme.textDark,
                              fontWeight: FontWeight.bold,
                              fontSize: 13)),
                    ),
                    Text('\$${d.price.toStringAsFixed(2)}',
                        style: const TextStyle(
                            color: AppTheme.savings,
                            fontWeight: FontWeight.bold,
                            fontSize: 15)),
                  ],
                ),
                const SizedBox(height: 3),
                Text(
                  '${d.store}${d.wasPrice != null && saving != null ? ' · was \$${d.wasPrice!.toStringAsFixed(2)}' : ''}'
                  '${pct == null ? '' : ' · $pct% off'}',
                  style:
                      const TextStyle(color: AppTheme.textMuted, fontSize: 11),
                ),
                if (d.note.isNotEmpty) ...[
                  const SizedBox(height: 3),
                  Text(d.note,
                      style: const TextStyle(
                          color: AppTheme.textDark, fontSize: 12)),
                ],
                const SizedBox(height: 3),
                Text(
                  '${mine ? 'You' : d.createdByName} · '
                  '${meters < 950 ? '${meters.toStringAsFixed(0)} m' : '${(meters / 1000).toStringAsFixed(1)} km'}'
                  ' · ${d.leftLabel}',
                  style: const TextStyle(
                      color: AppTheme.textMuted, fontSize: 10),
                ),
                const SizedBox(height: 6),
                Row(
                  children: [
                    ActionChip(
                      avatar: const Icon(Icons.my_location,
                          color: AppTheme.savings, size: 13),
                      label: const Text('Center',
                          style: TextStyle(fontSize: 10)),
                      backgroundColor: AppTheme.savings.withValues(alpha: 0.10),
                      side: BorderSide.none,
                      onPressed: () {
                        try {
                          _mapCtrl.move(LatLng(d.lat, d.lng), 16);
                        } catch (_) {}
                      },
                    ),
                    const SizedBox(width: 6),
                    ActionChip(
                      avatar: Icon(
                          mine ? Icons.delete_outline : Icons.visibility_off,
                          color: mine ? AppTheme.warning : AppTheme.textMuted,
                          size: 13),
                      label: Text(mine ? 'Remove' : 'Hide',
                          style: const TextStyle(fontSize: 10)),
                      backgroundColor: (mine ? AppTheme.warning : AppTheme.textMuted)
                          .withValues(alpha: 0.10),
                      side: BorderSide.none,
                      onPressed: () async {
                        if (mine) {
                          await FriendService.instance.removeDeal(d.id);
                        } else {
                          await FriendService.instance.dismissDeal(d.id);
                        }
                        if (!mounted) return;
                        setState(
                            () => _deals = FriendService.instance.dealsNow);
                        AppToast.info(
                            context,
                            mine
                                ? 'Deal removed'
                                : 'Deal hidden on this phone');
                      },
                    ),
                  ],
                ),
              ],
            ),
          );
        }),
    ];
  }

  // ---- errand pings ----

  void _refreshErrands() {
    if (mounted) setState(() => _errands = FriendService.instance.errandsNow);
  }

  double? _errandDistance(Errand e) {
    if (!e.hasPin) return null;
    return const Distance()
        .as(LengthUnit.Meter, _userLatLng, LatLng(e.lat!, e.lng!))
        .toDouble();
  }

  Future<void> _errandAccept(Errand e) async {
    final ok = await FriendService.instance.acceptErrand(e.id);
    if (!mounted) return;
    _refreshErrands();
    if (ok) AppToast.success(context, 'You\'re on it: ${e.title}');
  }

  Future<void> _errandComplete(Errand e) async {
    final ok = await FriendService.instance.completeErrand(e.id);
    if (!mounted) return;
    _refreshErrands();
    if (ok) AppToast.success(context, 'Marked done: ${e.title}');
  }

  Future<void> _errandReopen(Errand e) async {
    final ok = await FriendService.instance.reopenErrand(e.id);
    if (!mounted) return;
    _refreshErrands();
    if (ok) AppToast.info(context, 'Released: ${e.title}');
  }

  Future<void> _errandRemove(Errand e) async {
    await FriendService.instance.removeErrand(e.id);
    if (!mounted) return;
    _refreshErrands();
    AppToast.info(context, 'Errand removed');
  }

  Future<void> _errandHide(Errand e) async {
    await FriendService.instance.dismissErrand(e.id);
    if (!mounted) return;
    _refreshErrands();
    AppToast.info(context, 'Errand hidden on this phone');
  }

  Future<void> _openErrands() async {
    await Navigator.pushNamed(context, '/errands');
    _refreshErrands();
  }

  void _showErrand(Errand e) {
    final mine = e.createdBy == _myPeer;
    final runner = e.acceptedBy == _myPeer;
    final statusColor = e.status == ErrandStatus.open
        ? AppTheme.savings
        : e.status == ErrandStatus.accepted
            ? AppTheme.warning
            : AppTheme.textMuted;
    final statusLabel = e.status == ErrandStatus.open
        ? 'Open'
        : e.status == ErrandStatus.accepted
            ? 'On it'
            : 'Done';
    final runnerName = runner ? 'You' : (e.acceptedByName ?? 'A friend');
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: AppTheme.card,
      shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(18))),
      builder: (ctx) => Padding(
        padding: const EdgeInsets.fromLTRB(20, 16, 20, 24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Container(
                  width: 34,
                  height: 34,
                  decoration: BoxDecoration(
                      color: statusColor, shape: BoxShape.circle),
                  child: Icon(
                      e.status == ErrandStatus.open
                          ? Icons.assignment
                          : e.status == ErrandStatus.accepted
                              ? Icons.directions_run
                              : Icons.task_alt,
                      color: Colors.white,
                      size: 17),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(e.title,
                          style: const TextStyle(
                              color: AppTheme.textDark,
                              fontWeight: FontWeight.bold,
                              fontSize: 16)),
                      Text(
                        '${e.place.isEmpty ? 'Anywhere' : e.place} · '
                        'asked by ${mine ? 'you' : e.createdByName} · '
                        '${e.leftLabel}',
                        style: const TextStyle(
                            color: AppTheme.textMuted, fontSize: 11),
                      ),
                    ],
                  ),
                ),
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                  decoration: BoxDecoration(
                    color: statusColor.withValues(alpha: 0.14),
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Text(statusLabel,
                      style: TextStyle(
                          color: statusColor,
                          fontSize: 10,
                          fontWeight: FontWeight.bold)),
                ),
              ],
            ),
            if (e.reward > 0) ...[
              const SizedBox(height: 10),
              Text('\$${e.reward.toStringAsFixed(2)} thank-you offered',
                  style: const TextStyle(
                      color: AppTheme.savings,
                      fontWeight: FontWeight.w600,
                      fontSize: 12.5)),
            ],
            if (e.note.isNotEmpty) ...[
              const SizedBox(height: 8),
              Text(e.note,
                  style: const TextStyle(
                      color: AppTheme.textDark, fontSize: 13, height: 1.35)),
            ],
            if (e.acceptedBy != null) ...[
              const SizedBox(height: 8),
              Text(
                e.status == ErrandStatus.done
                    ? 'Done by $runnerName'
                    : '$runnerName ${runner ? 'are' : 'is'} on it',
                style: const TextStyle(
                    color: AppTheme.textDark,
                    fontWeight: FontWeight.w600,
                    fontSize: 12.5),
              ),
            ],
            const SizedBox(height: 12),
            Wrap(
              spacing: 8,
              runSpacing: 6,
              children: [
                if (e.hasPin)
                  OutlinedButton.icon(
                    onPressed: () {
                      Navigator.pop(ctx);
                      try {
                        _mapCtrl.move(LatLng(e.lat!, e.lng!), 16);
                      } catch (_) {}
                    },
                    icon: const Icon(Icons.my_location, size: 15),
                    label: const Text('Center'),
                  ),
                if (e.status == ErrandStatus.open && !mine)
                  FilledButton.icon(
                    style: FilledButton.styleFrom(
                        backgroundColor: AppTheme.savings,
                        foregroundColor: Colors.white),
                    onPressed: () async {
                      Navigator.pop(ctx);
                      await _errandAccept(e);
                    },
                    icon: const Icon(Icons.pan_tool_alt, size: 15),
                    label: const Text('I\'ll do it'),
                  ),
                if (e.status == ErrandStatus.accepted && (mine || runner))
                  FilledButton.icon(
                    style: FilledButton.styleFrom(
                        backgroundColor: AppTheme.savings,
                        foregroundColor: Colors.white),
                    onPressed: () async {
                      Navigator.pop(ctx);
                      await _errandComplete(e);
                    },
                    icon: const Icon(Icons.check_circle, size: 15),
                    label: const Text('Mark done'),
                  ),
                if (e.status == ErrandStatus.accepted && runner)
                  OutlinedButton.icon(
                    onPressed: () async {
                      Navigator.pop(ctx);
                      await _errandReopen(e);
                    },
                    icon: const Icon(Icons.undo, size: 15),
                    label: const Text('Release'),
                  ),
                if (mine)
                  OutlinedButton.icon(
                    onPressed: () async {
                      Navigator.pop(ctx);
                      await _errandRemove(e);
                    },
                    icon: const Icon(Icons.delete_outline, size: 15),
                    label: const Text('Remove'),
                  )
                else
                  OutlinedButton.icon(
                    onPressed: () async {
                      Navigator.pop(ctx);
                      await _errandHide(e);
                    },
                    icon: const Icon(Icons.visibility_off, size: 15),
                    label: const Text('Hide'),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  List<Widget> _buildErrandsSection() {
    final live = _errands.where((e) => e.isLive).toList()
      ..sort((a, b) {
        final byStatus = a.status.index.compareTo(b.status.index);
        if (byStatus != 0) return byStatus;
        final da = _errandDistance(a);
        final db = _errandDistance(b);
        if (da != null && db != null) return da.compareTo(db);
        return b.updatedAt.compareTo(a.updatedAt);
      });
    return [
      Row(
        children: [
          const Icon(Icons.assignment_outlined,
              color: AppTheme.savings, size: 18),
          const SizedBox(width: 8),
          const Expanded(
            child: Text('Errand pings',
                style: TextStyle(
                    color: AppTheme.textDark,
                    fontWeight: FontWeight.bold,
                    fontSize: 14)),
          ),
          TextButton.icon(
            onPressed: _openErrands,
            icon: const Icon(Icons.open_in_new, size: 14,
                color: AppTheme.savings),
            label: const Text('Open',
                style: TextStyle(color: AppTheme.savings, fontSize: 12)),
          ),
        ],
      ),
      const Text(
        'Small favors friends can do for each other: pick something up, drop '
        'a parcel. Pings expire after 24 hours.',
        style: TextStyle(color: AppTheme.textMuted, fontSize: 11),
      ),
      const SizedBox(height: 8),
      if (live.isEmpty)
        const Text(
            'No errand pings right now. Ask for a hand from the Errands screen.',
            style: TextStyle(color: AppTheme.textMuted, fontSize: 12))
      else
        ...live.map((e) {
          final mine = e.createdBy == _myPeer;
          final runner = e.acceptedBy == _myPeer;
          final statusColor = e.status == ErrandStatus.open
              ? AppTheme.savings
              : e.status == ErrandStatus.accepted
                  ? AppTheme.warning
                  : AppTheme.textMuted;
          final statusLabel = e.status == ErrandStatus.open
              ? 'Open'
              : e.status == ErrandStatus.accepted
                  ? 'On it'
                  : 'Done';
          final distance = _errandDistance(e);
          return InkWell(
            borderRadius: BorderRadius.circular(12),
            onTap: () => _showErrand(e),
            child: Container(
              margin: const EdgeInsets.only(bottom: 8),
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: AppTheme.card,
                borderRadius: BorderRadius.circular(12),
                border: e.status == ErrandStatus.open
                    ? Border.all(
                        color: AppTheme.savings.withValues(alpha: 0.35))
                    : null,
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Icon(
                          e.status == ErrandStatus.open
                              ? Icons.assignment_outlined
                              : e.status == ErrandStatus.accepted
                                  ? Icons.directions_run
                                  : Icons.task_alt,
                          color: statusColor,
                          size: 16),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(e.title,
                            style: const TextStyle(
                                color: AppTheme.textDark,
                                fontWeight: FontWeight.bold,
                                fontSize: 13)),
                      ),
                      Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 7, vertical: 2),
                        decoration: BoxDecoration(
                          color: statusColor.withValues(alpha: 0.14),
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: Text(statusLabel,
                            style: TextStyle(
                                color: statusColor,
                                fontSize: 10,
                                fontWeight: FontWeight.bold)),
                      ),
                    ],
                  ),
                  const SizedBox(height: 3),
                  Text(
                    '${e.place.isEmpty ? 'Anywhere' : e.place} · '
                    '${mine ? 'You' : e.createdByName}'
                    '${e.reward > 0 ? ' · \$${e.reward.toStringAsFixed(2)} thank-you' : ''}'
                    '${distance == null ? '' : distance < 950 ? ' · ${distance.toStringAsFixed(0)} m' : ' · ${(distance / 1000).toStringAsFixed(1)} km'}'
                    ' · ${e.leftLabel}',
                    style:
                        const TextStyle(color: AppTheme.textMuted, fontSize: 11),
                  ),
                  if (e.note.isNotEmpty) ...[
                    const SizedBox(height: 3),
                    Text(e.note,
                        style: const TextStyle(
                            color: AppTheme.textDark, fontSize: 12)),
                  ],
                  if (e.acceptedBy != null) ...[
                    const SizedBox(height: 3),
                    Text(
                      e.status == ErrandStatus.done
                          ? 'Done by ${runner ? 'you' : (e.acceptedByName ?? 'a friend')}'
                          : '${runner ? 'You' : (e.acceptedByName ?? 'A friend')} '
                              '${runner ? 'are' : 'is'} on it',
                      style: const TextStyle(
                          color: AppTheme.textDark,
                          fontSize: 11.5,
                          fontWeight: FontWeight.w600),
                    ),
                  ],
                  const SizedBox(height: 6),
                  Row(
                    children: [
                      if (e.hasPin)
                        ActionChip(
                          avatar: const Icon(Icons.my_location,
                              color: AppTheme.savings, size: 13),
                          label: const Text('Center',
                              style: TextStyle(fontSize: 10)),
                          backgroundColor:
                              AppTheme.savings.withValues(alpha: 0.10),
                          side: BorderSide.none,
                          visualDensity: VisualDensity.compact,
                          onPressed: () {
                            try {
                              _mapCtrl.move(LatLng(e.lat!, e.lng!), 16);
                            } catch (_) {}
                          },
                        ),
                      if (e.hasPin) const SizedBox(width: 6),
                      if (e.status == ErrandStatus.open && !mine)
                        ActionChip(
                          avatar: const Icon(Icons.pan_tool_alt,
                              color: AppTheme.savings, size: 13),
                          label: const Text('I\'ll do it',
                              style: TextStyle(fontSize: 10)),
                          backgroundColor:
                              AppTheme.savings.withValues(alpha: 0.10),
                          side: BorderSide.none,
                          visualDensity: VisualDensity.compact,
                          onPressed: () => _errandAccept(e),
                        ),
                      if (e.status == ErrandStatus.accepted &&
                          (mine || runner))
                        ActionChip(
                          avatar: const Icon(Icons.check_circle,
                              color: AppTheme.savings, size: 13),
                          label: const Text('Mark done',
                              style: TextStyle(fontSize: 10)),
                          backgroundColor:
                              AppTheme.savings.withValues(alpha: 0.10),
                          side: BorderSide.none,
                          visualDensity: VisualDensity.compact,
                          onPressed: () => _errandComplete(e),
                        ),
                    ],
                  ),
                ],
              ),
            ),
          );
        }),
    ];
  }

  // ---- carpool radar ----

  void _refreshCarpools() {
    if (mounted) setState(() => _carpools = FriendService.instance.carpoolsNow);
  }

  double? _carpoolDistance(CarpoolRide c) {
    if (!c.hasFromPin) return null;
    return const Distance()
        .as(LengthUnit.Meter, _userLatLng, LatLng(c.fromLat!, c.fromLng!))
        .toDouble();
  }

  Future<void> _carpoolClaim(CarpoolRide c) async {
    final ok = await FriendService.instance.claimSeat(c.id);
    if (!mounted) return;
    _refreshCarpools();
    if (ok) {
      AppToast.success(context, 'Seat claimed with ${c.driverName}');
    } else {
      AppToast.warning(context, 'No seats left on that ride');
    }
  }

  Future<void> _carpoolRelease(CarpoolRide c) async {
    await FriendService.instance.releaseSeat(c.id);
    if (!mounted) return;
    _refreshCarpools();
    AppToast.info(context, 'Seat released');
  }

  Future<void> _carpoolCancel(CarpoolRide c) async {
    await FriendService.instance.removeCarpool(c.id);
    if (!mounted) return;
    _refreshCarpools();
    AppToast.info(context, 'Ride cancelled');
  }

  Future<void> _carpoolHide(CarpoolRide c) async {
    await FriendService.instance.dismissCarpool(c.id);
    if (!mounted) return;
    _refreshCarpools();
    AppToast.info(context, 'Ride hidden on this phone');
  }

  Future<void> _openCarpool() async {
    await Navigator.pushNamed(context, '/carpool');
    _refreshCarpools();
  }

  void _showCarpool(CarpoolRide c) {
    final mine = c.driverPeer == _myPeer;
    final rider = c.hasRider(_myPeer);
    final dist = _carpoolDistance(c);
    final distLabel = dist == null
        ? ''
        : dist < 950
            ? '${dist.toStringAsFixed(0)} m away'
            : '${(dist / 1000).toStringAsFixed(1)} km away';
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: AppTheme.card,
      shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(18))),
      builder: (ctx) => Padding(
        padding: const EdgeInsets.fromLTRB(20, 16, 20, 24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Container(
                  width: 34,
                  height: 34,
                  decoration: const BoxDecoration(
                      color: AppTheme.primary, shape: BoxShape.circle),
                  child: const Icon(Icons.directions_car,
                      color: Colors.white, size: 17),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(mine ? 'Your ride' : '${c.driverName}\'s ride',
                          style: const TextStyle(
                              color: AppTheme.textDark,
                              fontWeight: FontWeight.bold,
                              fontSize: 16)),
                      Text(
                        '${c.departLabel} · ${c.seatsLeft} of ${c.seats} '
                        'seat${c.seats == 1 ? '' : 's'} free'
                        '${distLabel.isEmpty ? '' : ' · $distLabel'}',
                        style: const TextStyle(
                            color: AppTheme.textMuted, fontSize: 11),
                      ),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Icon(Icons.trip_origin,
                    color: AppTheme.savings, size: 13),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(c.fromLabel,
                      style: const TextStyle(
                          color: AppTheme.textDark, fontSize: 13)),
                ),
              ],
            ),
            const Padding(
              padding: EdgeInsets.only(left: 5, top: 2, bottom: 2),
              child: Icon(Icons.more_vert, color: AppTheme.textMuted, size: 12),
            ),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Icon(Icons.flag, color: AppTheme.primary, size: 13),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(c.toLabel,
                      style: const TextStyle(
                          color: AppTheme.textDark, fontSize: 13)),
                ),
              ],
            ),
            if (c.riders.isNotEmpty) ...[
              const SizedBox(height: 8),
              Text(
                'Riding: ${c.riders.map((r) => r.peerId == _myPeer ? 'You' : r.name).join(', ')}',
                style: const TextStyle(
                    color: AppTheme.textDark,
                    fontWeight: FontWeight.w600,
                    fontSize: 12.5),
              ),
            ],
            if (c.note.isNotEmpty) ...[
              const SizedBox(height: 8),
              Text(c.note,
                  style: const TextStyle(
                      color: AppTheme.textDark, fontSize: 13, height: 1.35)),
            ],
            const SizedBox(height: 8),
            Text(
              'Posted by ${mine ? 'you' : c.driverName} · ${c.leftLabel}',
              style: const TextStyle(color: AppTheme.textMuted, fontSize: 11),
            ),
            const SizedBox(height: 12),
            Wrap(
              spacing: 8,
              runSpacing: 6,
              children: [
                if (c.hasFromPin)
                  OutlinedButton.icon(
                    onPressed: () {
                      Navigator.pop(ctx);
                      try {
                        _mapCtrl.move(LatLng(c.fromLat!, c.fromLng!), 15);
                      } catch (_) {}
                    },
                    icon: const Icon(Icons.my_location, size: 15),
                    label: const Text('Pickup'),
                  ),
                if (!mine && !rider && !c.isFull)
                  FilledButton.icon(
                    style: FilledButton.styleFrom(
                        backgroundColor: AppTheme.savings,
                        foregroundColor: Colors.white),
                    onPressed: () async {
                      Navigator.pop(ctx);
                      await _carpoolClaim(c);
                    },
                    icon: const Icon(Icons.event_seat, size: 15),
                    label: const Text('Claim seat'),
                  ),
                if (!mine && rider)
                  FilledButton.icon(
                    style: FilledButton.styleFrom(
                        backgroundColor: AppTheme.warning,
                        foregroundColor: Colors.white),
                    onPressed: () async {
                      Navigator.pop(ctx);
                      await _carpoolRelease(c);
                    },
                    icon: const Icon(Icons.event_seat, size: 15),
                    label: const Text('Leave seat'),
                  ),
                if (mine)
                  OutlinedButton.icon(
                    onPressed: () async {
                      Navigator.pop(ctx);
                      await _carpoolCancel(c);
                    },
                    icon: const Icon(Icons.delete_outline, size: 15),
                    label: const Text('Cancel ride'),
                  )
                else
                  OutlinedButton.icon(
                    onPressed: () async {
                      Navigator.pop(ctx);
                      await _carpoolHide(c);
                    },
                    icon: const Icon(Icons.visibility_off, size: 15),
                    label: const Text('Hide'),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  List<Widget> _buildCarpoolsSection() {
    final live = _carpools.where((c) => c.isLive).toList()
      ..sort((a, b) {
        final da = _carpoolDistance(a);
        final db = _carpoolDistance(b);
        if (da != null && db != null) {
          final byDist = da.compareTo(db);
          if (byDist != 0) return byDist;
        } else if (da != null) {
          return -1;
        } else if (db != null) {
          return 1;
        }
        final ta = a.departAt ?? (a.createdAt + 86400000);
        final tb = b.departAt ?? (b.createdAt + 86400000);
        return ta.compareTo(tb);
      });
    return [
      Row(
        children: [
          const Icon(Icons.directions_car, color: AppTheme.primary, size: 18),
          const SizedBox(width: 8),
          const Expanded(
            child: Text('Carpool radar',
                style: TextStyle(
                    color: AppTheme.textDark,
                    fontWeight: FontWeight.bold,
                    fontSize: 14)),
          ),
          TextButton.icon(
            onPressed: _openCarpool,
            icon:
                const Icon(Icons.open_in_new, size: 14, color: AppTheme.primary),
            label: const Text('Open',
                style: TextStyle(color: AppTheme.primary, fontSize: 12)),
          ),
        ],
      ),
      const Text(
        'Friends with empty seats heading your way. Claim a seat or post your '
        'own ride. Rides leave the radar after 8 hours.',
        style: TextStyle(color: AppTheme.textMuted, fontSize: 11),
      ),
      const SizedBox(height: 8),
      if (live.isEmpty)
        const Text(
            'No rides on the radar right now. Driving somewhere? Offer a seat.',
            style: TextStyle(color: AppTheme.textMuted, fontSize: 12))
      else
        ...live.map((c) {
          final mine = c.driverPeer == _myPeer;
          final rider = c.hasRider(_myPeer);
          final dist = _carpoolDistance(c);
          return InkWell(
            borderRadius: BorderRadius.circular(12),
            onTap: () => _showCarpool(c),
            child: Container(
              margin: const EdgeInsets.only(bottom: 8),
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: AppTheme.card,
                borderRadius: BorderRadius.circular(12),
                border: rider
                    ? Border.all(color: AppTheme.savings.withValues(alpha: 0.5))
                    : mine
                        ? Border.all(
                            color: AppTheme.accent.withValues(alpha: 0.5))
                        : null,
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      const Icon(Icons.directions_car,
                          color: AppTheme.primary, size: 16),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(mine ? 'Your ride' : c.driverName,
                            style: const TextStyle(
                                color: AppTheme.textDark,
                                fontWeight: FontWeight.bold,
                                fontSize: 13)),
                      ),
                      Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 7, vertical: 2),
                        decoration: BoxDecoration(
                          color: AppTheme.savings.withValues(alpha: 0.14),
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: Text(c.departLabel,
                            style: const TextStyle(
                                color: AppTheme.savings,
                                fontSize: 10,
                                fontWeight: FontWeight.bold)),
                      ),
                    ],
                  ),
                  const SizedBox(height: 3),
                  Text(
                    '${c.fromLabel} → ${c.toLabel} · '
                    '${c.seatsLeft} of ${c.seats} seat${c.seats == 1 ? '' : 's'} free'
                    '${dist == null ? '' : dist < 950 ? ' · ${dist.toStringAsFixed(0)} m' : ' · ${(dist / 1000).toStringAsFixed(1)} km'}'
                    ' · ${c.leftLabel}',
                    style:
                        const TextStyle(color: AppTheme.textMuted, fontSize: 11),
                  ),
                  if (c.note.isNotEmpty) ...[
                    const SizedBox(height: 3),
                    Text(c.note,
                        style: const TextStyle(
                            color: AppTheme.textDark, fontSize: 12)),
                  ],
                  const SizedBox(height: 6),
                  Wrap(
                    spacing: 6,
                    runSpacing: 4,
                    children: [
                      if (c.hasFromPin)
                        ActionChip(
                          avatar: const Icon(Icons.my_location,
                              color: AppTheme.savings, size: 13),
                          label: const Text('Pickup',
                              style: TextStyle(fontSize: 10)),
                          backgroundColor:
                              AppTheme.savings.withValues(alpha: 0.10),
                          side: BorderSide.none,
                          visualDensity: VisualDensity.compact,
                          onPressed: () {
                            try {
                              _mapCtrl.move(
                                  LatLng(c.fromLat!, c.fromLng!), 15);
                            } catch (_) {}
                          },
                        ),
                      if (!mine && !rider && !c.isFull)
                        ActionChip(
                          avatar: const Icon(Icons.event_seat,
                              color: AppTheme.savings, size: 13),
                          label: const Text('Claim seat',
                              style: TextStyle(fontSize: 10)),
                          backgroundColor:
                              AppTheme.savings.withValues(alpha: 0.10),
                          side: BorderSide.none,
                          visualDensity: VisualDensity.compact,
                          onPressed: () => _carpoolClaim(c),
                        ),
                      if (!mine && rider)
                        ActionChip(
                          avatar: const Icon(Icons.event_seat,
                              color: AppTheme.warning, size: 13),
                          label: const Text('Leave seat',
                              style: TextStyle(fontSize: 10)),
                          backgroundColor:
                              AppTheme.warning.withValues(alpha: 0.10),
                          side: BorderSide.none,
                          visualDensity: VisualDensity.compact,
                          onPressed: () => _carpoolRelease(c),
                        ),
                      if (!mine && !rider && c.isFull)
                        const Padding(
                          padding: EdgeInsets.symmetric(vertical: 6),
                          child: Text('Full',
                              style: TextStyle(
                                  color: AppTheme.textMuted,
                                  fontSize: 11,
                                  fontWeight: FontWeight.bold)),
                        ),
                      if (mine)
                        ActionChip(
                          avatar: const Icon(Icons.delete_outline,
                              color: AppTheme.warning, size: 13),
                          label: const Text('Cancel',
                              style: TextStyle(fontSize: 10)),
                          backgroundColor:
                              AppTheme.warning.withValues(alpha: 0.10),
                          side: BorderSide.none,
                          visualDensity: VisualDensity.compact,
                          onPressed: () => _carpoolCancel(c),
                        ),
                    ],
                  ),
                ],
              ),
            ),
          );
        }),
    ];
  }

  // ---- spend zones ----

  double _spendZoneDistance(SpendZone z) => const Distance()
      .as(LengthUnit.Meter, _userLatLng, LatLng(z.lat, z.lng))
      .toDouble();

  Future<void> _openNoSpend() async {
    await Navigator.pushNamed(context, '/no-spend');
    if (!mounted) return;
    setState(() => _spendZones = AppData.instance.spendZones);
  }

  void _beginPlacingSpendZone() {
    setState(() {
      _placingSpendZone = true;
      _placingNote = false;
      _placingMeetup = false;
      _placingDeal = false;
    });
    if (_sheetCtrl.isAttached) {
      _sheetCtrl.animateTo(0.16,
          duration: const Duration(milliseconds: 260),
          curve: Curves.easeOutCubic);
    }
    AppToast.info(context, 'Tap the map to place the spend zone');
  }

  Future<void> _saveSpendZone(LatLng point) async {
    final name = TextEditingController();
    final note = TextEditingController();
    const radiusOptions = [100.0, 200.0, 300.0, 500.0];
    var radiusIndex = 1;
    String? error;
    final result = await showDialog<
        ({String name, String note, double radius})>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setLocal) => AlertDialog(
          backgroundColor: AppTheme.card,
          title: const Text('Pin a spend zone',
              style: TextStyle(fontSize: 17, fontWeight: FontWeight.bold)),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'Walking into this circle nudges you with your no-spend '
                  'streak. Zones stay on this phone.',
                  style: TextStyle(color: AppTheme.textMuted, fontSize: 12),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: name,
                  autofocus: true,
                  textCapitalization: TextCapitalization.words,
                  decoration: const InputDecoration(
                    labelText: 'Place name',
                    hintText: 'e.g. Corner shop, Mall',
                  ),
                ),
                TextField(
                  controller: note,
                  textCapitalization: TextCapitalization.sentences,
                  decoration: const InputDecoration(
                    labelText: 'Note (optional)',
                    hintText: 'e.g. snacks after work',
                  ),
                ),
                const SizedBox(height: 8),
                const Text('Warning radius',
                    style: TextStyle(color: AppTheme.textMuted, fontSize: 11)),
                const SizedBox(height: 4),
                Wrap(
                  spacing: 6,
                  runSpacing: 4,
                  children: [
                    for (var i = 0; i < radiusOptions.length; i++)
                      ChoiceChip(
                        label: Text(
                            '${radiusOptions[i].toStringAsFixed(0)} m',
                            style: TextStyle(
                                fontSize: 11,
                                color: radiusIndex == i
                                    ? Colors.white
                                    : AppTheme.textDark)),
                        selected: radiusIndex == i,
                        selectedColor: AppTheme.warning,
                        backgroundColor: AppTheme.bg,
                        side: BorderSide.none,
                        visualDensity: VisualDensity.compact,
                        onSelected: (_) =>
                            setLocal(() => radiusIndex = i),
                      ),
                  ],
                ),
                if (error != null)
                  Padding(
                    padding: const EdgeInsets.only(top: 8),
                    child: Text(error!,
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
                final n = name.text.trim();
                if (n.isEmpty) {
                  setLocal(() => error = 'Give the place a name');
                  return;
                }
                Navigator.pop(ctx, (
                  name: n,
                  note: note.text.trim(),
                  radius: radiusOptions[radiusIndex],
                ));
              },
              child: const Text('Add zone'),
            ),
          ],
        ),
      ),
    );
    name.dispose();
    note.dispose();
    if (result == null || !mounted) return;
    await NoSpendService.instance.addZone(
      name: result.name,
      lat: point.latitude,
      lng: point.longitude,
      radius: result.radius,
      note: result.note,
    );
    if (!mounted) return;
    setState(() => _spendZones = AppData.instance.spendZones);
    AppToast.success(context, 'Spend zone added: ${result.name}');
  }

  Future<void> _removeSpendZone(SpendZone zone) async {
    await NoSpendService.instance.removeZone(zone.id);
    if (!mounted) return;
    setState(() => _spendZones = AppData.instance.spendZones);
    AppToast.info(context, 'Spend zone removed');
  }

  void _showSpendZone(SpendZone zone) {
    final dist = _spendZoneDistance(zone);
    final distLabel = dist < 950
        ? '${dist.toStringAsFixed(0)} m away'
        : '${(dist / 1000).toStringAsFixed(1)} km away';
    final streak = NoSpendService.instance.currentStreak;
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: AppTheme.card,
      shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(18))),
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 16, 20, 22),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Container(
                    width: 38,
                    height: 38,
                    decoration: BoxDecoration(
                      color: AppTheme.warning.withValues(alpha: 0.16),
                      shape: BoxShape.circle,
                    ),
                    child: const Icon(Icons.warning_amber_rounded,
                        color: AppTheme.warning, size: 20),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(zone.name,
                            style: const TextStyle(
                                color: AppTheme.textDark,
                                fontWeight: FontWeight.bold,
                                fontSize: 16)),
                        Text(
                          '${zone.radius.toStringAsFixed(0)} m radius · '
                          '$distLabel',
                          style: const TextStyle(
                              color: AppTheme.textMuted, fontSize: 11),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              if (zone.note.isNotEmpty) ...[
                const SizedBox(height: 8),
                Text(zone.note,
                    style: const TextStyle(
                        color: AppTheme.textDark, fontSize: 13)),
              ],
              const SizedBox(height: 8),
              Text(
                'Walking into this circle alerts you once per visit while '
                'warnings are on. Current streak: $streak '
                'day${streak == 1 ? '' : 's'}.',
                style: const TextStyle(
                    color: AppTheme.textMuted, fontSize: 12, height: 1.3),
              ),
              const SizedBox(height: 12),
              Wrap(
                spacing: 8,
                runSpacing: 6,
                children: [
                  FilledButton.icon(
                    style: FilledButton.styleFrom(
                      backgroundColor: AppTheme.primary,
                      foregroundColor: Colors.white,
                    ),
                    onPressed: () {
                      Navigator.pop(ctx);
                      try {
                        _mapCtrl.move(LatLng(zone.lat, zone.lng), 16);
                      } catch (_) {}
                    },
                    icon: const Icon(Icons.my_location, size: 15),
                    label: const Text('Show on map'),
                  ),
                  OutlinedButton.icon(
                    style: OutlinedButton.styleFrom(
                        foregroundColor: AppTheme.warning),
                    onPressed: () {
                      Navigator.pop(ctx);
                      unawaited(_removeSpendZone(zone));
                    },
                    icon: const Icon(Icons.delete_outline,
                        size: 15, color: AppTheme.warning),
                    label: const Text('Remove'),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  List<Widget> _buildSpendZonesSection() {
    final zones = List<SpendZone>.from(_spendZones)
      ..sort((a, b) {
        final da = _spendZoneDistance(a);
        final db = _spendZoneDistance(b);
        return da.compareTo(db);
      });
    final streak = NoSpendService.instance.currentStreak;
    return [
      Row(
        children: [
          const Icon(Icons.warning_amber_rounded,
              color: AppTheme.warning, size: 18),
          const SizedBox(width: 8),
          const Expanded(
            child: Text('Spend zones',
                style: TextStyle(
                    color: AppTheme.textDark,
                    fontWeight: FontWeight.bold,
                    fontSize: 14)),
          ),
          TextButton(
            onPressed: _openNoSpend,
            child: const Text('Streaks',
                style: TextStyle(color: AppTheme.savings, fontSize: 12)),
          ),
          TextButton.icon(
            onPressed: _beginPlacingSpendZone,
            icon: const Icon(Icons.add_location_alt,
                size: 14, color: AppTheme.warning),
            label: const Text('Pin zone',
                style: TextStyle(color: AppTheme.warning, fontSize: 12)),
          ),
        ],
      ),
      Text(
        'Places where it is easy to overspend. Walking into a circle nudges '
        'you once per visit. Current no-spend streak: $streak '
        'day${streak == 1 ? '' : 's'}.',
        style: const TextStyle(color: AppTheme.textMuted, fontSize: 11),
      ),
      const SizedBox(height: 8),
      if (zones.isEmpty)
        Container(
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: AppTheme.card,
            borderRadius: BorderRadius.circular(12),
          ),
          child: Row(
            children: [
              const Expanded(
                child: Text(
                  'No spend zones yet. Pin the mall, corner shop or anywhere '
                  'you tend to overspend.',
                  style: TextStyle(color: AppTheme.textMuted, fontSize: 11.5),
                ),
              ),
              const SizedBox(width: 8),
              TextButton(
                onPressed: _beginPlacingSpendZone,
                child: const Text('Pin a zone',
                    style: TextStyle(color: AppTheme.warning, fontSize: 12)),
              ),
            ],
          ),
        )
      else
        ...zones.map((z) {
          final dist = _spendZoneDistance(z);
          final distLabel = dist < 950
              ? '${dist.toStringAsFixed(0)} m'
              : '${(dist / 1000).toStringAsFixed(1)} km';
          return InkWell(
            borderRadius: BorderRadius.circular(12),
            onTap: () => _showSpendZone(z),
            child: Container(
              margin: const EdgeInsets.only(bottom: 8),
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: AppTheme.card,
                borderRadius: BorderRadius.circular(12),
                border: Border.all(
                    color: AppTheme.warning.withValues(alpha: 0.35)),
              ),
              child: Row(
                children: [
                  const Icon(Icons.warning_amber_rounded,
                      color: AppTheme.warning, size: 18),
                  const SizedBox(width: 9),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(z.name,
                            style: const TextStyle(
                                color: AppTheme.textDark,
                                fontWeight: FontWeight.bold,
                                fontSize: 13)),
                        const SizedBox(height: 2),
                        Text(
                          '${z.radius.toStringAsFixed(0)} m radius · '
                          '$distLabel away'
                          '${z.note.isEmpty ? '' : ' · ${z.note}'}',
                          style: const TextStyle(
                              color: AppTheme.textMuted, fontSize: 11),
                        ),
                      ],
                    ),
                  ),
                  IconButton(
                    tooltip: 'Remove zone',
                    onPressed: () => _removeSpendZone(z),
                    icon: const Icon(Icons.delete_outline,
                        color: AppTheme.textMuted, size: 18),
                  ),
                ],
              ),
            ),
          );
        }),
    ];
  }

  // ---- event rooms ----

  String get _myPeer =>
      FriendService.instance.peerId ?? AppData.instance.peerId;

  String _activityText(String raw) {
    if (raw.isEmpty || raw == 'unknown') return '';
    return raw[0].toUpperCase() + raw.substring(1);
  }

  Future<void> _createRoom() async {
    final ctrl = TextEditingController();
    final name = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: AppTheme.card,
        title: const Text('New event room',
            style: TextStyle(fontSize: 17, fontWeight: FontWeight.bold)),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'A temporary group for a concert, hike or road trip. It expires '
              'after 24 hours and friends in the room see each other\'s live '
              'pin.',
              style: TextStyle(color: AppTheme.textMuted, fontSize: 12),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: ctrl,
              autofocus: true,
              textCapitalization: TextCapitalization.words,
              decoration: const InputDecoration(
                labelText: 'Room name',
                hintText: 'e.g. Friday hike',
              ),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, ctrl.text.trim()),
            child: const Text('Create'),
          ),
        ],
      ),
    );
    ctrl.dispose();
    if (name == null || !mounted) return;
    final room = await FriendService.instance.createRoom(name);
    if (!mounted) return;
    await _showRoomCode(room);
  }

  Future<void> _showRoomCode(EventRoom room) async {
    if (!mounted) return;
    await showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: AppTheme.card,
        title: Text(room.name,
            style: const TextStyle(fontSize: 17, fontWeight: FontWeight.bold)),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Text('Share this code with friends:',
                style: TextStyle(color: AppTheme.textMuted, fontSize: 12)),
            const SizedBox(height: 10),
            SelectableText(
              room.code,
              style: const TextStyle(
                color: AppTheme.accent,
                fontSize: 26,
                fontWeight: FontWeight.bold,
                letterSpacing: 2,
              ),
            ),
            const SizedBox(height: 8),
            const Text(
              'Friends who received the room tap Join, or enter the code in '
              'Rooms → Join.',
              textAlign: TextAlign.center,
              style: TextStyle(color: AppTheme.textMuted, fontSize: 11),
            ),
          ],
        ),
        actions: [
          TextButton.icon(
            onPressed: () {
              Clipboard.setData(ClipboardData(text: room.code));
              AppToast.success(ctx, 'Room code copied');
            },
            icon: const Icon(Icons.copy, size: 15),
            label: const Text('Copy'),
          ),
          TextButton.icon(
            onPressed: () => unawaited(SharePlus.instance.share(ShareParams(
                text: 'Join my BuckMe room "${room.name}" with code '
                    '${room.code}'))),
            icon: const Icon(Icons.share, size: 15),
            label: const Text('Share'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Done'),
          ),
        ],
      ),
    );
  }

  Future<void> _joinRoom() async {
    final ctrl = TextEditingController();
    final code = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: AppTheme.card,
        title: const Text('Join an event room',
            style: TextStyle(fontSize: 17, fontWeight: FontWeight.bold)),
        content: TextField(
          controller: ctrl,
          autofocus: true,
          textCapitalization: TextCapitalization.characters,
          decoration: const InputDecoration(
            labelText: 'Room code',
            hintText: 'HIKE-4821',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, ctrl.text.trim()),
            child: const Text('Join'),
          ),
        ],
      ),
    );
    ctrl.dispose();
    if (code == null || code.isEmpty || !mounted) return;
    final ok = await FriendService.instance.joinRoom(code);
    if (!mounted) return;
    if (ok) {
      AppToast.success(context, 'Joined room ${code.toUpperCase()}');
    } else {
      AppToast.warning(context,
          'No room with that code yet — it arrives from a friend first');
    }
  }

  Future<void> _leaveRoom(EventRoom room) async {
    await FriendService.instance.leaveRoom(room.code);
    if (!mounted) return;
    setState(() {
      _rooms = AppData.instance.rooms.where((r) => r.isLive).toList();
    });
    AppToast.info(context, 'Left ${room.name}');
  }

  void _focusRoom(EventRoom room) {
    final members = _roomMembers[room.code]?.values
            .where((m) => m.isFresh && m.peerId != _myPeer) ??
        const <RoomMember>[];
    if (members.isEmpty) return;
    final m = members.first;
    try {
      _mapCtrl.move(LatLng(m.lat, m.lng), 15);
    } catch (_) {}
  }

  List<Widget> _buildRoomsSection() {
    final live = _rooms.where((r) => r.isLive).toList()
      ..sort((a, b) => (b.joined ? 1 : 0).compareTo(a.joined ? 1 : 0));
    return [
      Row(
        children: [
          const Icon(Icons.group, color: AppTheme.accent, size: 18),
          const SizedBox(width: 8),
          const Expanded(
            child: Text('Event rooms',
                style: TextStyle(
                    color: AppTheme.textDark,
                    fontWeight: FontWeight.bold,
                    fontSize: 14)),
          ),
          TextButton.icon(
            onPressed: _joinRoom,
            icon: const Icon(Icons.login, size: 14, color: AppTheme.primary),
            label: const Text('Join',
                style: TextStyle(color: AppTheme.primary, fontSize: 12)),
          ),
          TextButton.icon(
            onPressed: _createRoom,
            icon: const Icon(Icons.add, size: 14, color: AppTheme.accent),
            label: const Text('Create',
                style: TextStyle(color: AppTheme.accent, fontSize: 12)),
          ),
        ],
      ),
      const Text(
        'Temporary groups for a concert, hike or road trip. Each room shows '
        'everyone\'s live pin and expires after 24 hours.',
        style: TextStyle(color: AppTheme.textMuted, fontSize: 11),
      ),
      const SizedBox(height: 8),
      if (live.isEmpty)
        const Text('No rooms yet. Create one and share the code.',
            style: TextStyle(color: AppTheme.textMuted, fontSize: 12))
      else
        ...live.map((room) {
          final online = _roomMembers[room.code]?.values
                  .where((m) => m.isFresh)
                  .length ??
              0;
          return Container(
            margin: const EdgeInsets.only(bottom: 8),
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(
              color: AppTheme.card,
              borderRadius: BorderRadius.circular(12),
              border: room.joined
                  ? Border.all(color: AppTheme.accent.withValues(alpha: 0.5))
                  : null,
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Icon(room.joined ? Icons.groups : Icons.group_outlined,
                        color: room.joined
                            ? AppTheme.accent
                            : AppTheme.textMuted,
                        size: 18),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(room.name,
                          style: const TextStyle(
                              color: AppTheme.textDark,
                              fontWeight: FontWeight.bold,
                              fontSize: 13)),
                    ),
                    Text(room.leftLabel,
                        style: const TextStyle(
                            color: AppTheme.textMuted, fontSize: 10)),
                  ],
                ),
                const SizedBox(height: 4),
                Row(
                  children: [
                    InkWell(
                      onTap: () {
                        Clipboard.setData(ClipboardData(text: room.code));
                        AppToast.success(context, 'Room code copied');
                      },
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(room.code,
                              style: const TextStyle(
                                  color: AppTheme.accent,
                                  fontWeight: FontWeight.bold,
                                  fontSize: 12,
                                  letterSpacing: 1)),
                          const SizedBox(width: 4),
                          const Icon(Icons.copy,
                              color: AppTheme.accent, size: 12),
                        ],
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        'by ${room.createdBy == _myPeer ? 'You' : room.createdByName}',
                        style: const TextStyle(
                            color: AppTheme.textMuted, fontSize: 10),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 6),
                Row(
                  children: [
                    if (room.joined) ...[
                      ActionChip(
                        avatar: const Icon(Icons.my_location,
                            color: AppTheme.savings, size: 13),
                        label: const Text('Center',
                            style: TextStyle(fontSize: 10)),
                        backgroundColor:
                            AppTheme.savings.withValues(alpha: 0.10),
                        side: BorderSide.none,
                        onPressed: () => _focusRoom(room),
                      ),
                      const SizedBox(width: 6),
                      ActionChip(
                        avatar: const Icon(Icons.logout,
                            color: AppTheme.warning, size: 13),
                        label: const Text('Leave',
                            style: TextStyle(fontSize: 10)),
                        backgroundColor:
                            AppTheme.warning.withValues(alpha: 0.10),
                        side: BorderSide.none,
                        onPressed: () => _leaveRoom(room),
                      ),
                    ] else ...[
                      ActionChip(
                        avatar: const Icon(Icons.login,
                            color: AppTheme.accent, size: 13),
                        label: const Text('Join room',
                            style: TextStyle(fontSize: 10)),
                        backgroundColor:
                            AppTheme.accent.withValues(alpha: 0.10),
                        side: BorderSide.none,
                        onPressed: () async {
                          final ok = await FriendService.instance
                              .joinRoom(room.code);
                          if (!mounted) return;
                          if (ok) {
                            AppToast.success(context, 'Joined ${room.name}');
                          }
                        },
                      ),
                    ],
                    const Spacer(),
                    if (online > 0)
                      Text('$online live pin${online == 1 ? '' : 's'}',
                          style: const TextStyle(
                              color: AppTheme.textMuted, fontSize: 10)),
                  ],
                ),
              ],
            ),
          );
        }),
    ];
  }

  /// Card under the map for a route opened from a terminal or a tapped spot:
  /// where it goes, how far, and a way to clear the line.
  Widget _routeTargetCard(({LatLng point, String label}) target) {
    final meters = _position == null
        ? null
        : Geolocator.distanceBetween(_position!.latitude,
            _position!.longitude, target.point.latitude, target.point.longitude);
    final distLabel = meters == null
        ? ''
        : meters < 950
            ? '${meters.toStringAsFixed(0)} m away'
            : '${(meters / 1000).toStringAsFixed(2)} km away';
    final label = target.label.trim().isEmpty
        ? '${target.point.latitude.toStringAsFixed(4)}, '
            '${target.point.longitude.toStringAsFixed(4)}'
        : target.label.trim();
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: AppTheme.card,
        borderRadius: BorderRadius.circular(14),
      ),
      child: Row(
        children: [
          Container(
            width: 40,
            height: 40,
            decoration: BoxDecoration(
              color: AppTheme.savings.withValues(alpha: 0.12),
              borderRadius: BorderRadius.circular(10),
            ),
            child: const Icon(Icons.route, color: AppTheme.savings, size: 20),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                        color: AppTheme.textDark,
                        fontSize: 13,
                        fontWeight: FontWeight.bold)),
                Text(
                  [
                    'Route from here',
                    if (distLabel.isNotEmpty) distLabel,
                  ].join(' · '),
                  style: const TextStyle(
                      color: AppTheme.textMuted, fontSize: 11),
                ),
              ],
            ),
          ),
          IconButton(
            tooltip: 'Clear route',
            onPressed: () => setState(() {
              _route = [];
              _routeTarget = null;
            }),
            icon: const Icon(Icons.close, color: AppTheme.textMuted),
          ),
        ],
      ),
    );
  }

  Widget _buildTabs() {
    return Container(
      padding: const EdgeInsets.all(4),
      decoration: BoxDecoration(
        color: AppTheme.card,
        borderRadius: BorderRadius.circular(12),
      ),
      child: Row(
        children: [
          Expanded(child: _tabButton('ATMs', 0, Icons.atm)),
          Expanded(child: _tabButton('Terminals', 1, Icons.directions_bus)),
          Expanded(child: _tabButton('Bus routes', 2, Icons.route)),
          Expanded(child: _tabButton('Meetup', 3, Icons.people_alt)),
        ],
      ),
    );
  }

  Widget _tabButton(String label, int index, IconData icon) {
    final selected = _tab == index;
    return InkWell(
      onTap: () {
        setState(() => _tab = index);
        if (index == 1) _focusNearestTerminal();
        if (index == 3) _focusMeetup();
      },
      borderRadius: BorderRadius.circular(9),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 180),
        curve: Curves.easeOutCubic,
        padding: const EdgeInsets.symmetric(vertical: 9),
        decoration: BoxDecoration(
          color: selected ? AppTheme.primary : Colors.transparent,
          borderRadius: BorderRadius.circular(9),
        ),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(icon,
                size: 14,
                color: selected ? Colors.white : AppTheme.textMuted),
            const SizedBox(width: 5),
            Text(label,
                style: TextStyle(
                    color: selected ? Colors.white : AppTheme.textMuted,
                    fontSize: 11,
                    fontWeight: FontWeight.w600)),
          ],
        ),
      ),
    );
  }

  Widget _buildBusTab() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Expanded(child: _busSubTab('Suggested', 0, Icons.auto_awesome)),
            const SizedBox(width: 6),
            Expanded(
                child: _busSubTab('Popular', 1, Icons.local_fire_department)),
            const SizedBox(width: 6),
            GestureDetector(
              onTap: () => Navigator.pushNamed(context, '/reminders'),
              child: Container(
                padding: const EdgeInsets.symmetric(
                    horizontal: 10, vertical: 8),
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(9),
                  border: Border.all(color: AppTheme.locked),
                ),
                child: const Icon(Icons.alarm,
                    size: 15, color: AppTheme.textMuted),
              ),
            ),
            const SizedBox(width: 6),
            GestureDetector(
              onTap: _busLoading ? null : _loadBus,
              child: Container(
                padding: const EdgeInsets.symmetric(
                    horizontal: 10, vertical: 8),
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(9),
                  border: Border.all(color: AppTheme.locked),
                ),
                child: const Icon(Icons.refresh,
                    size: 15, color: AppTheme.textMuted),
              ),
            ),
          ],
        ),
        const SizedBox(height: 10),
        if (_activeRoute != null)
          Container(
            margin: const EdgeInsets.only(bottom: 10),
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
            decoration: BoxDecoration(
              color: AppTheme.card,
              borderRadius: BorderRadius.circular(10),
            ),
            child: Row(
              children: [
                const Icon(Icons.polyline, color: AppTheme.savings, size: 14),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    'On map: ${_activeRoute!.company} · '
                    '${_activeRoute!.origin} → ${_activeRoute!.destination}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                        color: AppTheme.textMuted, fontSize: 10),
                  ),
                ),
                GestureDetector(
                  onTap: () => setState(() {
                    _activeRoute = null;
                    _waypoints = [];
                    _userRoute = [];
                    _roadRoute = [];
                  }),
                  child: const Icon(Icons.close,
                      color: AppTheme.textMuted, size: 14),
                ),
              ],
            ),
          ),
        SizedBox(
          width: double.infinity,
          child: ElevatedButton.icon(
            onPressed: () => _showFindBusSheet(context),
            icon: const Icon(Icons.search, size: 20),
            label: const Text('Find a Bus',
                style: TextStyle(fontWeight: FontWeight.w600)),
            style: ElevatedButton.styleFrom(
              backgroundColor: AppTheme.primary,
              foregroundColor: Colors.white,
              padding: const EdgeInsets.symmetric(vertical: 13),
              shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(12)),
            ),
          ),
        ),
        const SizedBox(height: 12),
        if (_busTab == 0)
          if (_suggestions.isNotEmpty)
            ..._busSuggestions()
          else
            _busEmpty(
                'No buses near you right now. Check the Popular tab for routes.'),
        if (_busTab == 1) ...[
          Text(
            _hasSearched ? _resultTitle : 'Popular Routes',
            style: const TextStyle(
                color: AppTheme.textDark,
                fontWeight: FontWeight.bold,
                fontSize: 14),
          ),
          if (_busError != null)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Text(_busError!,
                  style: const TextStyle(
                      color: AppTheme.warning, fontSize: 11)),
            ),
          if (_busOffline)
            const Padding(
              padding: EdgeInsets.only(top: 8),
              child: Text('Offline — showing saved routes',
                  style: TextStyle(color: AppTheme.warning, fontSize: 11)),
            ),
          const SizedBox(height: 8),
          if (_busLoading)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 36),
              child: Center(
                  child: CircularProgressIndicator(color: AppTheme.primary)),
            )
          else if ((_hasSearched ? _results : _popular).isEmpty)
            _busEmpty('No routes found.')
          else
            ...(_hasSearched ? _results : _popular).map((r) => Padding(
                  padding: const EdgeInsets.only(bottom: 10),
                  child: _busRouteCard(r),
                )),
        ],
      ],
    );
  }

  Widget _busSubTab(String label, int index, IconData icon) {
    final selected = _busTab == index;
    return InkWell(
      onTap: () => setState(() => _busTab = index),
      borderRadius: BorderRadius.circular(9),
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 8),
        decoration: BoxDecoration(
          color: selected
              ? AppTheme.primary.withValues(alpha: 0.15)
              : Colors.transparent,
          borderRadius: BorderRadius.circular(9),
          border: Border.all(
            color: selected ? AppTheme.primary : AppTheme.locked,
          ),
        ),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(icon,
                size: 13,
                color: selected ? AppTheme.primary : AppTheme.textMuted),
            const SizedBox(width: 4),
            Text(label,
                style: TextStyle(
                    color: selected ? AppTheme.primary : AppTheme.textMuted,
                    fontSize: 11,
                    fontWeight: FontWeight.w600)),
          ],
        ),
      ),
    );
  }

  Widget _busEmpty(String text) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 24),
        child: Center(
          child: Text(text,
              textAlign: TextAlign.center,
              style:
                  const TextStyle(color: AppTheme.textMuted, fontSize: 12)),
        ),
      );

  List<Widget> _busSuggestions() {
    return [
      Row(
        children: [
          const Icon(Icons.near_me, color: AppTheme.savings, size: 16),
          const SizedBox(width: 6),
          const Expanded(
            child: Text('Suggested for you',
                style: TextStyle(
                    color: AppTheme.textDark,
                    fontWeight: FontWeight.bold,
                    fontSize: 14)),
          ),
          Text('${_suggestions.length}',
              style:
                  const TextStyle(color: AppTheme.textMuted, fontSize: 12)),
        ],
      ),
      const SizedBox(height: 6),
      ..._suggestions.map((rec) {
        final dep = rec.boardingTime;
        final leaveNow = rec.leavingNowAt(_now);
        final label = rec.leaveLabelAt(_now);
        return Padding(
          padding: const EdgeInsets.only(bottom: 8),
          child: InkWell(
            borderRadius: BorderRadius.circular(14),
            onTap: () {
              _showRouteWaypoints(rec.route, collapseSheet: false);
              _showRouteDetails(rec.route);
            },
            child: Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: AppTheme.card,
                borderRadius: BorderRadius.circular(14),
                border: Border.all(
                    color: AppTheme.savings.withValues(alpha: 0.3)),
              ),
              child: Row(
                children: [
                  Container(
                    width: 40,
                    height: 40,
                    decoration: BoxDecoration(
                      color: AppTheme.savings.withValues(alpha: 0.14),
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: const Icon(Icons.directions_bus,
                        color: AppTheme.savings, size: 20),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text('${rec.route.company} · $dep',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                                color: AppTheme.textDark,
                                fontWeight: FontWeight.bold,
                                fontSize: 13)),
                        const SizedBox(height: 2),
                        Text(
                          'Board at ${rec.boarding.name} · '
                          '${(rec.distanceMeters / 1000).toStringAsFixed(1)} km · '
                          '${rec.walkMinutes} min walk',
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                              color: AppTheme.textMuted, fontSize: 11),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 8),
                  Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
                    decoration: BoxDecoration(
                      color: leaveNow
                          ? AppTheme.warning.withValues(alpha: 0.16)
                          : AppTheme.savings.withValues(alpha: 0.14),
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Text(
                      label,
                      style: TextStyle(
                        color:
                            leaveNow ? AppTheme.warning : AppTheme.savings,
                        fontSize: 10,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        );
      }),
    ];
  }

  Widget _busRouteCard(BusRoute route) {
    final dep = route.effectiveDeparture ?? '';
    return InkWell(
      borderRadius: BorderRadius.circular(14),
      onTap: () {
        _showRouteWaypoints(route, collapseSheet: false);
        _showRouteDetails(route);
      },
      child: Container(
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: AppTheme.card,
          borderRadius: BorderRadius.circular(14),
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
                    color: AppTheme.primary.withValues(alpha: 0.12),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: const Icon(Icons.directions_bus,
                      color: AppTheme.primary, size: 18),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Text('${route.company} · $dep',
                      style: const TextStyle(
                          color: AppTheme.textDark,
                          fontWeight: FontWeight.bold,
                          fontSize: 13)),
                ),
                IconButton(
                  tooltip: 'Show on map',
                  onPressed: () => _showRouteWaypoints(route),
                  icon: const Icon(Icons.map_outlined,
                      color: AppTheme.primary, size: 18),
                ),
              ],
            ),
            const SizedBox(height: 6),
            Text('${route.origin} → ${route.destination}',
                style: const TextStyle(
                    color: AppTheme.textDark, fontSize: 12)),
            if (route.notes != null && route.notes!.isNotEmpty)
              Text(route.notes!,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                      color: AppTheme.textMuted, fontSize: 11)),
          ],
        ),
      ),
    );
  }

  void _showRouteDetails(BusRoute route) {
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: Colors.transparent,
      builder: (ctx) => Container(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
        decoration: const BoxDecoration(
          color: AppTheme.bg,
          borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
        ),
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
                    borderRadius: BorderRadius.circular(2)),
              ),
            ),
            const SizedBox(height: 12),
            Row(
              children: [
                const Icon(Icons.directions_bus, color: AppTheme.primary),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                      '${route.company} · ${route.effectiveDeparture ?? ''}',
                      style: const TextStyle(
                          color: AppTheme.textDark,
                          fontWeight: FontWeight.bold,
                          fontSize: 16)),
                ),
              ],
            ),
            const SizedBox(height: 6),
            Text('${route.origin} → ${route.destination}',
                style:
                    const TextStyle(color: AppTheme.textDark, fontSize: 13)),
            if (route.notes != null && route.notes!.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: Text(route.notes!,
                    style: const TextStyle(
                        color: AppTheme.textMuted, fontSize: 12)),
              ),
            if (route.phoneNumber != null && route.phoneNumber!.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: Text('Phone: ${route.phoneNumber}',
                    style: const TextStyle(
                        color: AppTheme.savings, fontSize: 12)),
              ),
            if (route.daysOfOperation.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: Text('Runs: ${route.daysOfOperation}',
                    style: const TextStyle(
                        color: AppTheme.textMuted, fontSize: 11)),
              ),
            if (route.stops.isNotEmpty) ...[
              const SizedBox(height: 10),
              const Text('Stops',
                  style: TextStyle(
                      color: AppTheme.textDark,
                      fontWeight: FontWeight.bold,
                      fontSize: 13)),
              const SizedBox(height: 4),
              ...route.stops.map((s) => Padding(
                    padding: const EdgeInsets.only(bottom: 2),
                    child: Text(
                      '${s.depart ?? s.arrive ?? ''}  ${s.location}',
                      style: const TextStyle(
                          color: AppTheme.textMuted, fontSize: 11),
                    ),
                  )),
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildAtmSheet() {
    final nearest = _nearest();
    final notes = context.watch<AppData>().mapNotes;
    return DraggableScrollableSheet(
      controller: _sheetCtrl,
      initialChildSize: 0.42,
      minChildSize: 0.16,
      maxChildSize: 0.85,
      snap: true,
      snapSizes: const [0.16, 0.42, 0.85],
      builder: (sheetCtx, scrollController) {
        return Container(
          decoration: const BoxDecoration(
            color: AppTheme.bg,
            borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
            boxShadow: [BoxShadow(color: Colors.black87, blurRadius: 18, offset: Offset(0, -4))],
          ),
          child: ListView(
            controller: scrollController,
            padding: const EdgeInsets.fromLTRB(16, 10, 16, 28),
            children: [
              Center(
                child: Container(
                  width: 40,
                  height: 4,
                  decoration: BoxDecoration(color: AppTheme.locked, borderRadius: BorderRadius.circular(2)),
                ),
              ),
              const SizedBox(height: 10),
              _buildTabs(),
              const SizedBox(height: 10),
              if (_tab != 2) ...[
                if (notes.isNotEmpty)
                  Container(
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(color: AppTheme.card, borderRadius: BorderRadius.circular(12)),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            const Icon(Icons.sticky_note_2, color: AppTheme.accent, size: 18),
                            const SizedBox(width: 8),
                            const Expanded(
                              child: Text('Your notes',
                                  style: TextStyle(color: AppTheme.textDark, fontWeight: FontWeight.bold, fontSize: 14)),
                            ),
                            TextButton(
                              onPressed: () => setState(() {
                            _placingNote = true;
                            _placingMeetup = false;
                            _placingDeal = false;
                            _placingSpendZone = false;
                          }),
                              child: const Text('New', style: TextStyle(color: AppTheme.accent, fontSize: 13)),
                            ),
                          ],
                        ),
                        ...notes.map((n) => ListTile(
                              dense: true,
                              contentPadding: EdgeInsets.zero,
                              leading: const Icon(Icons.place, color: AppTheme.accent, size: 18),
                              title: Text(n.title, maxLines: 1, overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(color: AppTheme.textDark, fontSize: 13)),
                              subtitle: Text(n.note, maxLines: 1, overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(color: AppTheme.textMuted, fontSize: 11)),
                              onTap: () => _showNote(n),
                            )),
                      ],
                    ),
                  )
                else
                  Align(
                    alignment: Alignment.centerLeft,
                    child: TextButton.icon(
                      onPressed: () => setState(() {
                        _placingNote = true;
                        _placingMeetup = false;
                        _placingDeal = false;
                        _placingSpendZone = false;
                      }),
                      icon: const Icon(Icons.add_location_alt, color: AppTheme.accent, size: 16),
                      label: const Text('Drop a map note', style: TextStyle(color: AppTheme.accent, fontSize: 13)),
                    ),
                  ),
              ],
              if (_routeTarget != null)
                _routeTargetCard(_routeTarget!)
              else if (_selected != null && _tab == 0)
                _DetailCard(
                  atm: _selected!,
                  distance: _position == null
                      ? 0
                      : Geolocator.distanceBetween(
                          _position!.latitude, _position!.longitude, _selected!.lat, _selected!.lng),
                  onDirections: () => _showRoute(_selected!),
                  onAddStory: () => showStoryComposer(
                    context,
                    place: StoryPlace.atm,
                    placeName: _selected!.name,
                    address: _selected!.address,
                    lat: _selected!.lat,
                    lng: _selected!.lng,
                  ),
                  onAddPost: () => showPostComposer(
                    context,
                    placeName: _selected!.name,
                    address: _selected!.address,
                    lat: _selected!.lat,
                    lng: _selected!.lng,
                  ),
                  onClose: () => setState(() {
                    _selected = null;
                    _route = [];
                    _routeTarget = null;
                  }),
                )
              else if (_tab == 0) ...[
                Row(
                  children: [
                    const Icon(Icons.atm, color: AppTheme.primary, size: 18),
                    const SizedBox(width: 8),
                    const Expanded(
                      child: Text('Nearby ATMs', style: TextStyle(color: AppTheme.textDark, fontWeight: FontWeight.bold, fontSize: 16)),
                    ),
                    Text('${nearest.length} found', style: const TextStyle(color: AppTheme.textMuted, fontSize: 12)),
                  ],
                ),
                if (!_online)
                  const Padding(
                    padding: EdgeInsets.only(top: 8),
                    child: Text('Offline — route directions may be unavailable',
                        style: TextStyle(color: AppTheme.warning, fontSize: 11)),
                  ),
                if (_error != null)
                  Padding(
                    padding: const EdgeInsets.only(top: 8),
                    child: Text(_error!, style: const TextStyle(color: AppTheme.warning, fontSize: 11)),
                  ),
                const SizedBox(height: 12),
                ...nearest.map((entry) {
                  final atm = entry.key;
                  final distKm = entry.value / 1000;
                  return Card(
                    margin: const EdgeInsets.only(bottom: 8),
                    color: AppTheme.card,
                    child: ListTile(
                      leading: Container(
                        width: 36,
                        height: 36,
                        decoration: BoxDecoration(color: AppTheme.savings.withValues(alpha: 0.12), borderRadius: BorderRadius.circular(10)),
                        child: const Icon(Icons.atm, color: AppTheme.savings, size: 18),
                      ),
                      title: Text(atm.name, style: const TextStyle(fontWeight: FontWeight.bold, color: AppTheme.textDark, fontSize: 13)),
                      subtitle: Text('${atm.address}\n${distKm.toStringAsFixed(2)} km away',
                          style: const TextStyle(color: AppTheme.textMuted, fontSize: 11)),
                      isThreeLine: true,
                      trailing: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          IconButton(
                            tooltip: 'Share a story here',
                            icon: const Icon(Icons.auto_stories_outlined,
                                color: AppTheme.warning, size: 20),
                            onPressed: () => showStoryComposer(
                              context,
                              place: StoryPlace.atm,
                              placeName: atm.name,
                              address: atm.address,
                              lat: atm.lat,
                              lng: atm.lng,
                            ),
                          ),
                          IconButton(
                            icon: const Icon(Icons.route,
                                color: AppTheme.primary, size: 20),
                            onPressed: () => _showRoute(atm),
                          ),
                        ],
                      ),
                      onTap: () => _showRoute(atm),
                    ),
                  );
                }),
              ],
              if (_tab == 1) ...[
                Row(
                  children: [
                    const Icon(Icons.directions_bus, color: AppTheme.warning, size: 18),
                    const SizedBox(width: 8),
                    const Expanded(
                      child: Text('Nearby terminals',
                          style: TextStyle(color: AppTheme.textDark, fontWeight: FontWeight.bold, fontSize: 16)),
                    ),
                    Text('${_terminals.length} found',
                        style: const TextStyle(color: AppTheme.textMuted, fontSize: 12)),
                  ],
                ),
                if (_position == null)
                  const Padding(
                    padding: EdgeInsets.only(top: 8),
                    child: Text('Waiting for your location…',
                        style: TextStyle(color: AppTheme.textMuted, fontSize: 11)),
                  ),
                const SizedBox(height: 8),
                ..._nearestTerminals().map((entry) {
                  final t = entry.key;
                  final meters = entry.value;
                  final distLabel = meters == null
                      ? ''
                      : (meters < 950
                          ? '${meters.toStringAsFixed(0)} m away'
                          : '${(meters / 1000).toStringAsFixed(2)} km away');
                  return Card(
                      margin: const EdgeInsets.only(bottom: 8),
                      color: AppTheme.card,
                      child: InkWell(
                        borderRadius: BorderRadius.circular(12),
                        onTap: () => _showPointRoute(t.point, label: t.name),
                        child: Padding(
                          padding: const EdgeInsets.all(12),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(
                                children: [
                                  Container(
                                    width: 36,
                                    height: 36,
                                    decoration: BoxDecoration(
                                        color: AppTheme.warning.withValues(alpha: 0.12),
                                        borderRadius: BorderRadius.circular(10)),
                                    child: const Icon(Icons.directions_bus,
                                        color: AppTheme.warning, size: 18),
                                  ),
                                  const SizedBox(width: 10),
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment: CrossAxisAlignment.start,
                                      children: [
                                        Text(t.name,
                                            style: const TextStyle(
                                                fontWeight: FontWeight.bold,
                                                color: AppTheme.textDark,
                                                fontSize: 13)),
                                        Text(
                                          [
                                            if (t.address != null && t.address!.isNotEmpty) t.address,
                                            if (t.corridor.isNotEmpty) t.corridor,
                                          ].join(' · '),
                                          maxLines: 2,
                                          overflow: TextOverflow.ellipsis,
                                          style: const TextStyle(
                                              color: AppTheme.textMuted, fontSize: 11),
                                        ),
                                        if (distLabel.isNotEmpty)
                                          Row(
                                            children: [
                                              const Icon(Icons.near_me,
                                                  size: 11, color: AppTheme.savings),
                                              const SizedBox(width: 3),
                                              Text(distLabel,
                                                  style: const TextStyle(
                                                      color: AppTheme.savings,
                                                      fontSize: 11,
                                                      fontWeight: FontWeight.w600)),
                                            ],
                                          ),
                                      ],
                                    ),
                                  ),
                                  IconButton(
                                    tooltip: 'Share a story here',
                                    icon: const Icon(Icons.auto_stories_outlined,
                                        color: AppTheme.warning, size: 20),
                                    onPressed: () => showStoryComposer(
                                      context,
                                      place: StoryPlace.terminal,
                                      placeName: t.name,
                                      address: t.address ?? 'Bus terminal',
                                      lat: t.lat,
                                      lng: t.lon,
                                    ),
                                  ),
                                ],
                              ),
                              if (t.phone != null && t.phone!.isNotEmpty)
                                Padding(
                                  padding: const EdgeInsets.only(top: 4),
                                  child: Text('Phone: ${t.phone}',
                                      style: const TextStyle(
                                          color: AppTheme.textMuted, fontSize: 10)),
                                ),
                              const SizedBox(height: 6),
                              Wrap(
                                spacing: 6,
                                runSpacing: 4,
                                children: [
                                  ActionChip(
                                    avatar: const Icon(Icons.route,
                                        color: AppTheme.savings, size: 13),
                                    label: const Text('Route to here',
                                        style: TextStyle(fontSize: 10)),
                                    backgroundColor:
                                        AppTheme.savings.withValues(alpha: 0.10),
                                    side: BorderSide.none,
                                    onPressed: () =>
                                        _showPointRoute(t.point, label: t.name),
                                  ),
                                  ActionChip(
                                    avatar: const Icon(Icons.search,
                                        color: AppTheme.primary, size: 13),
                                    label: const Text('Routes here',
                                        style: TextStyle(fontSize: 10)),
                                    backgroundColor: AppTheme.primary.withValues(alpha: 0.10),
                                    side: BorderSide.none,
                                    onPressed: () => _routesThroughTerminal(t),
                                  ),
                                  ActionChip(
                                    avatar: const Icon(Icons.trip_origin,
                                        color: AppTheme.savings, size: 13),
                                    label: const Text('Plan from here',
                                        style: TextStyle(fontSize: 10)),
                                    backgroundColor: AppTheme.savings.withValues(alpha: 0.10),
                                    side: BorderSide.none,
                                    onPressed: () {
                                      setState(() {
                                        _from = t.name;
                                        _busTab = 1;
                                      });
                                      _syncMapFromSelection();
                                      _showFindBusSheet(context);
                                    },
                                  ),
                                  ActionChip(
                                    avatar: const Icon(Icons.place_outlined,
                                        color: AppTheme.accent, size: 13),
                                    label: const Text('Center',
                                        style: TextStyle(fontSize: 10)),
                                    backgroundColor: AppTheme.accent.withValues(alpha: 0.10),
                                    side: BorderSide.none,
                                    onPressed: () {
                                      try {
                                        _mapCtrl.move(t.point, 14);
                                      } catch (_) {}
                                    },
                                  ),
                                ],
                              ),
                            ],
                          ),
                        ),
                      ));
                }),
              ],
              if (_tab == 2) _buildBusTab(),
              if (_tab == 3) _buildMeetupTab(),
            ],
          ),
        );
      },
    );
  }
}

class _DetailCard extends StatelessWidget {
  final Atm atm;
  final double distance;
  final VoidCallback onDirections;
  final VoidCallback onClose;
  final VoidCallback onAddStory;
  final VoidCallback onAddPost;
  const _DetailCard({
    required this.atm,
    required this.distance,
    required this.onDirections,
    required this.onClose,
    required this.onAddStory,
    required this.onAddPost,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(color: AppTheme.card, borderRadius: BorderRadius.circular(16)),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                width: 44,
                height: 44,
                decoration: BoxDecoration(color: AppTheme.savings.withValues(alpha: 0.12), borderRadius: BorderRadius.circular(12)),
                child: const Icon(Icons.atm, color: AppTheme.savings),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(atm.name, style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 15, color: AppTheme.textDark)),
                    Text(atm.address, style: const TextStyle(color: AppTheme.textMuted, fontSize: 12)),
                  ],
                ),
              ),
              IconButton(icon: const Icon(Icons.close, color: AppTheme.textMuted), onPressed: onClose),
            ],
          ),
          const SizedBox(height: 8),
          Text('${(distance / 1000).toStringAsFixed(2)} km away', style: const TextStyle(color: AppTheme.textMuted, fontSize: 13)),
          const SizedBox(height: 12),
          SizedBox(
            width: double.infinity,
            child: ElevatedButton.icon(
              onPressed: onDirections,
              icon: const Icon(Icons.navigation_outlined),
              label: const Text('Get Directions'),
              style: ElevatedButton.styleFrom(backgroundColor: AppTheme.primary, foregroundColor: Colors.white),
            ),
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              Expanded(
                child: OutlinedButton.icon(
                  onPressed: onAddStory,
                  icon: const Icon(Icons.auto_stories_outlined, size: 18),
                  label: const Text('Story'),
                  style: OutlinedButton.styleFrom(
                    foregroundColor: AppTheme.warning,
                    side: BorderSide(color: AppTheme.warning.withValues(alpha: 0.5)),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: OutlinedButton.icon(
                  onPressed: onAddPost,
                  icon: const Icon(Icons.dynamic_feed_outlined, size: 18),
                  label: const Text('Post'),
                  style: OutlinedButton.styleFrom(
                    foregroundColor: AppTheme.primary,
                    side: BorderSide(color: AppTheme.primary.withValues(alpha: 0.5)),
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}