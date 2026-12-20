import 'dart:async';

import 'package:flutter/material.dart';
import 'package:geolocator/geolocator.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:provider/provider.dart';
import 'package:buckme_savings/theme/app_theme.dart';
import 'package:buckme_savings/data/app_data.dart';
import 'package:buckme_savings/widgets/app_toast.dart';
import 'package:buckme_savings/models/extras.dart';
import 'package:buckme_savings/models/bus_route.dart';
import 'package:buckme_savings/services/bus_schedule_service.dart';
import 'package:buckme_savings/services/bus_location_service.dart';
import 'package:buckme_savings/services/routing_service.dart';
import 'package:buckme_savings/services/route_cache_service.dart';
import 'package:buckme_savings/screens/bus_route_map_screen.dart';
import 'package:buckme_savings/services/bus_reminder_service.dart';
import 'package:buckme_savings/services/bus_recommender.dart';
import 'package:buckme_savings/services/tile_cache_provider.dart';
import 'package:buckme_savings/services/live_location_service.dart';
import 'package:buckme_savings/widgets/map_markers.dart';
import 'package:buckme_savings/widgets/offline_chip.dart';
import 'package:buckme_savings/widgets/story_composer.dart';
import 'package:buckme_savings/models/social.dart';

class BusScheduleScreen extends StatefulWidget {
  const BusScheduleScreen({super.key});

  @override
  State<BusScheduleScreen> createState() => _BusScheduleScreenState();
}

class _BusScheduleScreenState extends State<BusScheduleScreen>
    with WidgetsBindingObserver {
  final BusScheduleService _service = BusScheduleService();

  bool _loading = true;
  bool _offline = false;
  List<String> _locations = [];
  List<String> _companies = [];
  List<BusRoute> _popular = [];

  String? _from;
  String? _to;
  String? _company;
  TimeOfDay? _depTime;

  bool _searching = false;
  bool _hasSearched = false;
  bool _resultOffline = false;
  String? _error;
  String _resultTitle = '';
  List<BusRoute> _results = [];

  // Map / live position state (mirrors the ATM finder experience).
  final MapController _mapCtrl = MapController();
  final DraggableScrollableController _sheetCtrl = DraggableScrollableController();
  final LiveLocationService _location = LiveLocationService.instance;
  StreamSubscription<Position>? _posSub;
  Position? _position;
  String? _locationError;
  List<BusLocation> _terminals = [];
  List<BusLocation> _allLocations = [];
  BusRoute? _activeRoute;
  List<BusLocation> _waypoints = [];
  List<LatLng> _userRoute = [];
  List<LatLng> _roadRoute = [];
  int _routeRequestId = 0;
  bool _placingNote = false;

  // Suggestions based on where the user is and what time it is.
  List<BusRecommendation> _suggestions = [];
  List<BusRoute> _snapshotRoutes = [];
  Timer? _suggestionTimer;
  DateTime? _suggestionsAt;
  LatLng? _suggestionsFrom;

  // A ticking clock keeps the "Leave in…" labels live between full re-ranks.
  Timer? _clockTimer;
  DateTime _now = DateTime.now();
  int _lastClockMinute = -1;

  // Bottom sheet tabs: 0 = Suggested, 1 = Popular / search results.
  int _sheetTab = 0;

  static const LatLng _belizeCenter = LatLng(17.1899, -88.4976);

  LatLng get _userLatLng => _position == null
      ? _belizeCenter
      : LatLng(_position!.latitude, _position!.longitude);

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _now = DateTime.now();
    _lastClockMinute = _now.minute;
    _position = _location.current;
    _load();
    _startLocation();

    // Tick every second but only rebuild when the displayed minute changes,
    // so the "Leave in…" chips stay accurate without a 1 Hz full rebuild.
    _clockTimer = Timer.periodic(const Duration(seconds: 1), (_) {
      final now = DateTime.now();
      if (now.minute == _lastClockMinute || !mounted) return;
      _lastClockMinute = now.minute;
      setState(() => _now = now);
    });
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _clockTimer?.cancel();
    _suggestionTimer?.cancel();
    _sheetCtrl.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && mounted) {
      // The device clock may have jumped while backgrounded.
      _now = DateTime.now();
      _lastClockMinute = _now.minute;
      _refreshSuggestions(force: true);
    }
  }

  void _startLocation() {
    _posSub?.cancel();
    _posSub = _location.stream.listen((p) {
      if (!mounted) return;
      setState(() => _position = p);
      _refreshSuggestions();
    });
    _location.start().then((pos) {
      if (!mounted) return;
      setState(() {
        _position = pos ?? _position;
        _locationError = _location.error;
      });
      CachedTileProvider.prefetch(_userLatLng);
      _refreshSuggestions(force: true);
    });
    // Re-rank every 30 s, so a bus that leaves drops off promptly.
    _suggestionTimer?.cancel();
    _suggestionTimer = Timer.periodic(const Duration(seconds: 30), (_) {
      _now = DateTime.now();
      _lastClockMinute = _now.minute;
      _refreshSuggestions(force: true);
    });
  }

  /// Ranks upcoming buses near the user by walk time plus wait time.
  ///
  /// The search widens (3 h / 8 km, then 6 h, then 12 h / 20 km) until
  /// something matches, so the list isn't empty late at night or out in a
  /// village just because the next bus is further out.
  Future<void> _refreshSuggestions({bool force = false}) async {
    if (_position == null || _allLocations.isEmpty) return;

    final now = DateTime.now();
    _now = now;
    _lastClockMinute = now.minute;

    // GPS fires often; re-rank after ~12 s or a ~30 m move so walking toward
    // a stop updates the walk time without re-ranking on every fix.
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
      _snapshotRoutes = await _service.getSnapshotRoutes();
      if (!mounted) return;
    }
    final routes = <BusRoute>[..._popular, ..._results, ..._snapshotRoutes];
    // Widen the search until something matches: first in time, then in
    // distance, so a rural or late-night user still gets a suggestion.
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

  Future<void> _recenter() async {
    final pos = await _location.refresh();
    if (!mounted) return;
    setState(() {
      _position = pos ?? _position;
      _locationError = _location.error;
    });
    try {
      _mapCtrl.move(_userLatLng, 12);
    } catch (_) {}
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
    final center = points.length == 1 ? points.first : LatLng(lat / points.length, lng / points.length);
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
    });
    if (points.isEmpty) {
      try {
        _mapCtrl.move(_userLatLng, 8);
      } catch (_) {}
      return;
    }
    final targets = points.map((e) => e.point).toList();
    _focusMap(targets);
    // Follow roads between the waypoints (OSRM), like a navigation route.
    // Falls back to the bundled terminal-to-terminal routes when offline.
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

  void _showRouteWaypoints(BusRoute route, {bool collapseSheet = true}) {
    final names = route.stops.isNotEmpty
        ? route.stops.map((s) => s.location).toList()
        : [route.origin, route.destination];
    _setWaypoints(names, route: route);
    if (collapseSheet && _sheetCtrl.isAttached) {
      _sheetCtrl.animateTo(0.16, duration: const Duration(milliseconds: 260), curve: Curves.easeOutCubic);
    }
  }

  void _showRouteMap(BusRoute route) {
    Navigator.push(
      context,
      MaterialPageRoute<void>(builder: (_) => BusRouteMapScreen(route: route, position: _position ?? _location.current)),
    );
  }

  Future<void> _load() async {
    if (mounted) setState(() => _loading = true);
    final r = await Future.wait<dynamic>([
      _service.getLocations(),
      _service.getCompanies(),
      _service.getInitialRoutes(limit: 12),
    ]);
    if (!mounted) return;
    final loc = r[0] as BusListResult<List<String>>;
    final comp = r[1] as BusListResult<List<String>>;
    final init = r[2] as BusListResult<List<BusRoute>>;
    final allLocations = await BusLocationService.instance.all();
    if (!mounted) return;
    setState(() {
      _locations = loc.data;
      _companies = comp.data;
      _popular = init.data;
      _offline = loc.offline || comp.offline || init.offline;
      _terminals = allLocations.where((l) => l.kind == 'terminal').toList();
      _allLocations = allLocations;
      _loading = false;
    });
    _refreshSuggestions(force: true);
  }

  Future<void> _pickTime() async {
    final t = await showTimePicker(
      context: context,
      initialTime: _depTime ?? TimeOfDay.now(),
      helpText: 'Departure time',
    );
    if (t != null && mounted) setState(() => _depTime = t);
  }

  void _clearSearch() {
    setState(() {
      _hasSearched = false;
      _results = [];
      _error = null;
      _resultOffline = false;
      _from = null;
      _to = null;
      _company = null;
      _depTime = null;
    });
    _syncMapFromSelection();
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
      _searching = true;
      _error = null;
    });
    BusSearchResult res;
    if (hasRoute) {
      res = await _service.searchRoutes(
        from: from,
        to: to,
        company: company,
        departureTime: _depTime == null ? null : formatBusTime(_depTime!.hour, _depTime!.minute),
      );
    } else {
      res = await _service.getCompanySchedules(company!);
    }
    if (!mounted) return;
    setState(() {
      _searching = false;
      _hasSearched = true;
      _results = res.routes;
      _resultOffline = res.offline;
      _error = res.error;
      _resultTitle = hasRoute ? 'Buses from $from to $to' : '$company schedules';
      // Search results live in the Popular tab.
      _sheetTab = 1;
    });
    if (_sheetCtrl.isAttached) {
      _sheetCtrl.animateTo(0.72, duration: const Duration(milliseconds: 280), curve: Curves.easeOutCubic);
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
    if (res.offline) AppToast.info(context, 'Offline — showing saved schedule data');
    if (res.error != null) {
      AppToast.error(context, res.error!);
    } else if (res.routes.isEmpty) {
      AppToast.warning(context, 'No buses found for that search');
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppTheme.bg,
      body: Stack(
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
          _buildRoutesSheet(),
        ],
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
          IconButton(
            onPressed: () => Navigator.pop(context),
            tooltip: 'Back',
            icon: const Icon(Icons.arrow_back_ios_new, color: AppTheme.textDark, size: 20),
          ),
          const SizedBox(width: 2),
          const Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('Bus Schedule', style: TextStyle(fontSize: 20, fontWeight: FontWeight.bold, color: AppTheme.textDark)),
                Text('Belize bus routes & times', style: TextStyle(fontSize: 12, color: AppTheme.textMuted)),
              ],
            ),
          ),
          IconButton(
            onPressed: () => Navigator.pushNamed(context, '/reminders'),
            tooltip: 'My reminders',
            icon: const Icon(Icons.alarm, color: AppTheme.textDark),
          ),
          IconButton(
            onPressed: _loading ? null : _load,
            tooltip: 'Refresh',
            icon: const Icon(Icons.refresh, color: AppTheme.textDark),
          ),
          IconButton(
            onPressed: () => setState(() => _placingNote = !_placingNote),
            tooltip: 'Map note',
            icon: Icon(_placingNote ? Icons.check_circle : Icons.sticky_note_2,
                color: _placingNote ? AppTheme.savings : AppTheme.textDark),
          ),
        ],
      ),
    );
  }

  Widget _buildRoutesSheet() {
    final list = _hasSearched ? _results : _popular;
    final offline = _hasSearched ? _resultOffline : _offline;
    return DraggableScrollableSheet(
      controller: _sheetCtrl,
      initialChildSize: 0.42,
      minChildSize: 0.16,
      maxChildSize: 0.88,
      snap: true,
      snapSizes: const [0.16, 0.42, 0.88],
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
              const SizedBox(height: 12),
              _buildNotesStrip(),
              _buildSheetTabs(),
              const SizedBox(height: 12),
              SizedBox(
                width: double.infinity,
                child: ElevatedButton.icon(
                  onPressed: () => _showFindBusSheet(context),
                  icon: const Icon(Icons.search, size: 20),
                  label: const Text('Find a Bus', style: TextStyle(fontWeight: FontWeight.w600)),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: AppTheme.primary,
                    foregroundColor: Colors.white,
                    padding: const EdgeInsets.symmetric(vertical: 13),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                  ),
                ),
              ),
              const SizedBox(height: 12),
              if (_sheetTab == 0) ...[
                if (_suggestions.isNotEmpty) ...[
                  _buildSuggestions(),
                ] else ...[
                  _buildNoSuggestions(),
                ],
              ] else ...[
                _buildListHeader(list.length),
                if (_error != null) _buildError(),
                if (offline) _buildOfflineBadge(),
                if (_loading || _searching)
                  const Padding(
                    padding: EdgeInsets.symmetric(vertical: 36),
                    child: Center(child: CircularProgressIndicator(color: AppTheme.primary)),
                  )
                else ...[
                  if (list.isEmpty) _buildEmpty(),
                  ...list.map((r) => Padding(
                        padding: const EdgeInsets.only(bottom: 10),
                        child: _RouteCard(
                          route: r,
                          onTap: () {
                            _showRouteWaypoints(r, collapseSheet: false);
                            _showDetails(r);
                          },
                          onMap: () => _showRouteWaypoints(r),
                        ),
                      )),
                ],
              ],
            ],
          ),
        );
      },
    );
  }

  Widget _buildNotesStrip() {
    final notes = context.watch<AppData>().mapNotes;
    if (notes.isEmpty) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
        decoration: BoxDecoration(color: AppTheme.card, borderRadius: BorderRadius.circular(12)),
        child: Wrap(
          spacing: 6,
          runSpacing: 4,
          children: [
            for (final n in notes.take(6))
              ActionChip(
                avatar: const Icon(Icons.place, color: AppTheme.accent, size: 14),
                label: Text(n.title, style: const TextStyle(color: AppTheme.textDark, fontSize: 11)),
                onPressed: () => _showNote(n),
              ),
          ],
        ),
      ),
    );
  }

  Widget _buildSheetTabs() {
    return Container(
      padding: const EdgeInsets.all(4),
      decoration: BoxDecoration(
        color: AppTheme.card,
        borderRadius: BorderRadius.circular(12),
      ),
      child: Row(
        children: [
          Expanded(child: _buildSheetTab('Suggested', 0, Icons.auto_awesome)),
          Expanded(child: _buildSheetTab('Popular', 1, Icons.local_fire_department)),
        ],
      ),
    );
  }

  Widget _buildSheetTab(String label, int index, IconData icon) {
    final selected = _sheetTab == index;
    return InkWell(
      onTap: () => setState(() => _sheetTab = index),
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
            Icon(icon, size: 16, color: selected ? Colors.white : AppTheme.textMuted),
            const SizedBox(width: 6),
            Text(
              label,
              style: TextStyle(
                color: selected ? Colors.white : AppTheme.textMuted,
                fontWeight: FontWeight.w700,
                fontSize: 13,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildListHeader(int count) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Row(
        children: [
          Expanded(
            child: Text(
              _hasSearched ? _resultTitle : 'Popular Routes',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(color: AppTheme.textDark, fontWeight: FontWeight.bold, fontSize: 16),
            ),
          ),
          if (_hasSearched)
            TextButton(
              onPressed: _clearSearch,
              child: const Text('Clear', style: TextStyle(color: AppTheme.accent, fontSize: 13)),
            ),
          Text('$count found', style: const TextStyle(color: AppTheme.textMuted, fontSize: 12)),
        ],
      ),
    );
  }

  Widget _buildMap() {
    final waypointPoints = _waypoints.map((e) => e.point).toList();
    final terminalMarkers = _waypoints.isEmpty
        ? _terminals.map((t) => Marker(
            point: t.point,
            width: 40,
            height: 40,
            child: GestureDetector(
              onTap: () => _setWaypoints([t.name]),
              onLongPress: () => showStoryComposer(
                context,
                place: StoryPlace.terminal,
                placeName: t.name,
                address: 'Bus terminal',
                lat: t.lat,
                lng: t.lon,
              ),
              child: Image.asset(
                'assets/bus_terminal_default.png',
                fit: BoxFit.contain,
              ),
            ),
          ))
        : <Marker>[];

    return SizedBox.expand(
      child: Stack(
        children: [
          FlutterMap(
            mapController: _mapCtrl,
            options: MapOptions(
              initialCenter: _userLatLng,
              initialZoom: _position == null ? 7 : 12,
              onTap: (_, point) {
                if (_placingNote) {
                  setState(() => _placingNote = false);
                  _savePendingNote(point);
                  return;
                }
              },
            ),
            children: [
              TileLayer(
                urlTemplate: 'https://tile.openstreetmap.org/{z}/{x}/{y}.png',
                userAgentPackageName: CachedTileProvider.userAgent,
                tileProvider: CachedTileProvider(),
              ),
              if (_placingNote)
                Positioned(
                  top: 12,
                  left: 12,
                  right: 12,
                  child: SafeArea(
                    bottom: false,
                    child: Container(
                      padding: const EdgeInsets.all(10),
                      decoration: BoxDecoration(
                        color: const Color(0xEE1A1025),
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(color: AppTheme.primary),
                      ),
                      child: const Row(
                        children: [
                          Icon(Icons.add_location_alt, color: AppTheme.primary, size: 18),
                          SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              'Tap the map to drop a note',
                              style: TextStyle(color: AppTheme.textDark, fontSize: 13, fontWeight: FontWeight.w600),
                            ),
                          ),
                          Icon(Icons.close, color: AppTheme.textMuted, size: 18),
                        ],
                      ),
                    ),
                  ),
                ),
              if (context.watch<AppData>().mapNotes.isNotEmpty)
                Positioned(
                  top: 12,
                  right: 12,
                  child: SafeArea(
                    bottom: false,
                    child: Chip(
                      avatar: Icon(Icons.sticky_note_2, color: AppTheme.accent, size: 16),
                      label: Text('Notes', style: TextStyle(color: AppTheme.textDark, fontSize: 11)),
                      backgroundColor: const Color(0xAA1A1025),
                      side: BorderSide(color: Color(0x33FFFFFF)),
                    ),
                  ),
                ),
              if (waypointPoints.length > 1 && _roadRoute.length > 1)
                AnimatedPolylineLayer(
                  points: _roadRoute,
                  color: AppTheme.primary,
                  strokeWidth: 5,
                  borderColor: Colors.black54,
                )
              else if (waypointPoints.length > 1 && _roadRoute.isEmpty)
                AnimatedPolylineLayer(
                  points: waypointPoints,
                  color: AppTheme.primary.withValues(alpha: 0.55),
                  strokeWidth: 3,
                ),
              if (_userRoute.length > 1)
                AnimatedPolylineLayer(
                  points: _userRoute,
                  color: AppTheme.savings,
                  strokeWidth: 4,
                ),
              MarkerLayer(
                markers: [
                  Marker(
                    point: _userLatLng,
                    width: 52,
                    height: 52,
                    child: const Center(child: LiveUserMarker()),
                  ),
                  ...terminalMarkers,
                  ...context.watch<AppData>().mapNotes.map((note) => Marker(
                        point: LatLng(note.lat, note.lng),
                        width: 36,
                        height: 36,
                        child: GestureDetector(
                          onTap: () => _showNote(note),
                          child: Container(
                            width: 30,
                            height: 30,
                            decoration: BoxDecoration(
                              color: AppTheme.primary.withValues(alpha: 0.2),
                              shape: BoxShape.circle,
                              border: Border.all(color: AppTheme.accent),
                            ),
                            child: const Icon(Icons.sticky_note_2, color: AppTheme.accent, size: 16),
                          ),
                        ),
                      )),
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
                ],
              ),
            ],
          ),
          Positioned(
            right: 10,
            top: 78,
            child: Column(
              children: [
                const OfflineChip(margin: EdgeInsets.only(bottom: 6)),
                _mapButton(Icons.my_location, 'Recenter', _recenter),
                const SizedBox(height: 6),
                _mapButton(Icons.fullscreen, 'Full map', () {
                  if (_activeRoute != null) {
                    _showRouteMap(_activeRoute!);
                  } else {
                    AppToast.info(context, 'Select a route to see its waypoints');
                  }
                }),
              ],
            ),
          ),
          if (_locationError != null)
            Positioned(
              left: 10,
              top: 112,
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
                decoration: BoxDecoration(color: const Color(0xAA000000), borderRadius: BorderRadius.circular(8)),
                child: Text(_locationError!, style: const TextStyle(color: AppTheme.warning, fontSize: 10)),
              ),
            ),
        ],
      ),
    );
  }

  Widget _mapButton(IconData icon, String tooltip, VoidCallback onTap) {
    return InkWell(
      onTap: onTap,
      child: Container(
        width: 34,
        height: 34,
        decoration: BoxDecoration(color: const Color(0xAA000000), borderRadius: BorderRadius.circular(9)),
        child: Tooltip(message: tooltip, child: Icon(icon, color: AppTheme.textDark, size: 18)),
      ),
    );
  }

  Widget _buildDropdown({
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
        contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
        border: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: BorderSide.none),
        enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: const BorderSide(color: Colors.white10)),
        focusedBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: const BorderSide(color: AppTheme.primary)),
      ),
      items: [
        if (allowAny) const DropdownMenuItem(value: '', child: Text('Any company', style: TextStyle(color: AppTheme.textMuted))),
        ...items.map((e) => DropdownMenuItem(value: e, child: Text(e, overflow: TextOverflow.ellipsis))),
      ],
      onChanged: onChanged,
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
    final result = await showDialog<MapNote?>(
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
    AppToast.success(context, 'Note added');
    return;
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
            padding: EdgeInsets.only(bottom: MediaQuery.of(ctx).viewInsets.bottom),
            child: Container(
              constraints: BoxConstraints(maxHeight: MediaQuery.of(ctx).size.height * 0.9),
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
                        decoration: BoxDecoration(color: AppTheme.locked, borderRadius: BorderRadius.circular(2)),
                      ),
                    ),
                    const SizedBox(height: 12),
                    Row(
                      children: [
                        Container(
                          width: 36,
                          height: 36,
                          decoration: BoxDecoration(color: AppTheme.primary.withValues(alpha: 0.14), borderRadius: BorderRadius.circular(10)),
                          child: const Icon(Icons.directions_bus, color: AppTheme.primary, size: 19),
                        ),
                        const SizedBox(width: 10),
                        const Expanded(
                          child: Text('Find a Bus', style: TextStyle(color: AppTheme.textDark, fontWeight: FontWeight.bold, fontSize: 17)),
                        ),
                        IconButton(
                          onPressed: () => Navigator.pop(sheetCtx),
                          tooltip: 'Close',
                          icon: const Icon(Icons.close, color: AppTheme.textMuted),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    _buildDropdown(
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
                          decoration: BoxDecoration(color: AppTheme.primary.withValues(alpha: 0.15), shape: BoxShape.circle),
                          child: const Icon(Icons.swap_vert, color: AppTheme.primary, size: 18),
                        ),
                      ),
                    ),
                    const SizedBox(height: 8),
                    _buildDropdown(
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
                    _buildDropdown(
                      label: 'Bus company (optional)',
                      icon: Icons.business_outlined,
                      value: _company,
                      items: _companies,
                      allowAny: true,
                      onChanged: (v) => rebuild(() => _company = (v == null || v.isEmpty) ? null : v),
                    ),
                    const SizedBox(height: 8),
                    _buildTimeRow(onChanged: () => setSheetState(() {})),
                    const SizedBox(height: 14),
                    SizedBox(
                      width: double.infinity,
                      child: ElevatedButton.icon(
                        onPressed: _searching
                            ? null
                            : () {
                                FocusScope.of(ctx).unfocus();
                                if (_validateSearch()) {
                                  Navigator.pop(sheetCtx);
                                  _search();
                                }
                              },
                        icon: _searching
                            ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                            : const Icon(Icons.search, size: 20),
                        label: Text(_searching ? 'Searching...' : 'Find a Bus', style: const TextStyle(fontWeight: FontWeight.w600)),
                        style: ElevatedButton.styleFrom(
                          backgroundColor: AppTheme.primary,
                          foregroundColor: Colors.white,
                          disabledBackgroundColor: AppTheme.primaryDark,
                          padding: const EdgeInsets.symmetric(vertical: 14),
                          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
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

  Widget _buildTimeRow({VoidCallback? onChanged}) {
    final label = _depTime == null
        ? 'Departure time: Any'
        : 'Departure time: ${formatBusTime(_depTime!.hour, _depTime!.minute)}';
    return InkWell(
      onTap: () async {
        await _pickTime();
        onChanged?.call();
      },
      borderRadius: BorderRadius.circular(12),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
        decoration: BoxDecoration(
          color: const Color(0xFF120B1C),
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: Colors.white10),
        ),
        child: Row(
          children: [
            const Icon(Icons.schedule, color: AppTheme.primary, size: 20),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                label,
                style: TextStyle(color: _depTime == null ? AppTheme.textMuted : AppTheme.textDark, fontSize: 14),
              ),
            ),
            if (_depTime != null)
              GestureDetector(
                onTap: () {
                  setState(() => _depTime = null);
                  onChanged?.call();
                },
                child: const Icon(Icons.close, color: AppTheme.textMuted, size: 18),
              )
            else
              const Icon(Icons.expand_more, color: AppTheme.textMuted),
          ],
        ),
      ),
    );
  }

  Widget _buildSuggestions() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            const Icon(Icons.near_me, color: AppTheme.savings, size: 16),
            const SizedBox(width: 6),
            const Expanded(
              child: Text('Suggested for you',
                  style: TextStyle(color: AppTheme.textDark, fontWeight: FontWeight.bold, fontSize: 14)),
            ),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
              decoration: BoxDecoration(
                color: AppTheme.savings.withValues(alpha: 0.12),
                borderRadius: BorderRadius.circular(6),
              ),
              child: const Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(Icons.brightness_1, color: AppTheme.savings, size: 6),
                  SizedBox(width: 4),
                  Text('Live', style: TextStyle(color: AppTheme.savings, fontSize: 10, fontWeight: FontWeight.w700)),
                ],
              ),
            ),
            const SizedBox(width: 6),
            Text('${_suggestions.length}', style: const TextStyle(color: AppTheme.textMuted, fontSize: 12)),
          ],
        ),
        const SizedBox(height: 6),
        ..._suggestions.map((rec) {
          final dep = rec.boardingTime;
          // Recomputed against the ticking clock, so it counts down live.
          final leaveNow = rec.leavingNowAt(_now);
          final label = rec.leaveLabelAt(_now);
          return Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: InkWell(
              borderRadius: BorderRadius.circular(14),
              onTap: () {
                _showRouteWaypoints(rec.route, collapseSheet: false);
                _showDetails(rec.route);
              },
              child: Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: AppTheme.card,
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(color: AppTheme.savings.withValues(alpha: 0.3)),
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
                      child: const Icon(Icons.directions_bus, color: AppTheme.savings, size: 20),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text('${rec.route.company} · $dep',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(color: AppTheme.textDark, fontWeight: FontWeight.bold, fontSize: 13)),
                          const SizedBox(height: 2),
                          Text(
                            'Board at ${rec.boarding.name} · '
                            '${(rec.distanceMeters / 1000).toStringAsFixed(1)} km · '
                            '${rec.walkMinutes} min walk',
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(color: AppTheme.textMuted, fontSize: 11),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 8),
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
                      decoration: BoxDecoration(
                        color: leaveNow
                            ? AppTheme.warning.withValues(alpha: 0.16)
                            : AppTheme.savings.withValues(alpha: 0.14),
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: Text(
                        label,
                        style: TextStyle(
                          color: leaveNow ? AppTheme.warning : AppTheme.savings,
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
      ],
    );
  }

  Widget _buildNoSuggestions() {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: AppTheme.card,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: const Color(0x14FFFFFF)),
      ),
      child: Row(
        children: [
          const Icon(Icons.directions_bus_outlined, color: AppTheme.textMuted, size: 16),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              _position == null
                  ? 'Waiting for your location to suggest buses near you.'
                  : 'No buses nearby in the next few hours. Search a route instead.',
              style: const TextStyle(color: AppTheme.textMuted, fontSize: 11),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildError() {
    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: Colors.redAccent.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: Colors.redAccent.withValues(alpha: 0.4)),
      ),
      child: Row(
        children: [
          const Icon(Icons.error_outline, color: Colors.redAccent, size: 18),
          const SizedBox(width: 8),
          Expanded(child: Text(_error ?? '', style: const TextStyle(color: AppTheme.textDark, fontSize: 13))),
        ],
      ),
    );
  }

  Widget _buildOfflineBadge() {
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Row(
        children: [
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
            decoration: BoxDecoration(
              color: AppTheme.warning.withValues(alpha: 0.14),
              borderRadius: BorderRadius.circular(20),
            ),
            child: const Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(Icons.cloud_off, color: AppTheme.warning, size: 14),
                SizedBox(width: 6),
                Text('Offline schedule snapshot', style: TextStyle(color: AppTheme.warning, fontSize: 11, fontWeight: FontWeight.w600)),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildEmpty() {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 36),
      child: Column(
        children: [
          Icon(Icons.directions_bus_outlined, color: AppTheme.textMuted.withValues(alpha: 0.7), size: 52),
          const SizedBox(height: 12),
          Text(
            _hasSearched ? 'No buses found' : 'No routes available',
            style: const TextStyle(color: AppTheme.textDark, fontSize: 15, fontWeight: FontWeight.w600),
          ),
          const SizedBox(height: 4),
          const Text('Try a different route, time, or company.', style: TextStyle(color: AppTheme.textMuted, fontSize: 12)),
        ],
      ),
    );
  }

  void _showDetails(BusRoute route) {
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (sheetCtx) => _RouteDetailsSheet(
        route: route,
        onMap: () {
          Navigator.pop(sheetCtx);
          _showRouteWaypoints(route);
        },
        onRemind: () async {
          final result = await BusReminderService.instance.schedule(
            route,
            position: _userLatLng,
            locations: _allLocations,
          );
          if (!context.mounted) return;
          if (result == null) {
            AppToast.error(context, 'No upcoming stop near your location for this bus');
          } else {
            final hour = result.when.hour.toString().padLeft(2, '0');
            final minute = result.when.minute.toString().padLeft(2, '0');
            AppToast.success(
              context,
              'Reminder set · ${result.stopName} at $hour:$minute',
            );
          }
        },
      ),
    );
  }
}

class _RouteCard extends StatelessWidget {
  final BusRoute route;
  final VoidCallback onTap;
  final VoidCallback onMap;

  const _RouteCard({required this.route, required this.onTap, required this.onMap});

  @override
  Widget build(BuildContext context) {
    final dep = route.effectiveDeparture ?? '--';
    final arr = route.effectiveArrival;
    final from = route.displayOrigin ?? route.origin;
    final to = route.displayDestination ?? route.destination;
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(16),
      child: Container(
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(color: AppTheme.card, borderRadius: BorderRadius.circular(16)),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Container(
                  width: 38,
                  height: 38,
                  decoration: BoxDecoration(color: AppTheme.primary.withValues(alpha: 0.14), borderRadius: BorderRadius.circular(10)),
                  child: const Icon(Icons.directions_bus, color: AppTheme.primary, size: 20),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(route.company, style: const TextStyle(color: AppTheme.textDark, fontWeight: FontWeight.bold, fontSize: 14)),
                      Text('$from → $to', style: const TextStyle(color: AppTheme.textMuted, fontSize: 12)),
                    ],
                  ),
                ),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                  decoration: BoxDecoration(color: AppTheme.savings.withValues(alpha: 0.14), borderRadius: BorderRadius.circular(8)),
                  child: Text(route.serviceType, style: const TextStyle(color: AppTheme.savings, fontSize: 10, fontWeight: FontWeight.w700)),
                ),
              ],
            ),
            const SizedBox(height: 12),
            Row(
              children: [
                _timeBlock('DEPARTS', dep),
                const Padding(
                  padding: EdgeInsets.symmetric(horizontal: 10),
                  child: Icon(Icons.arrow_forward, color: AppTheme.textMuted, size: 16),
                ),
                _timeBlock('ARRIVES', arr ?? '--'),
                const Spacer(),
                IconButton(
                  tooltip: 'Show on map',
                  icon: const Icon(Icons.map_outlined, color: AppTheme.primary, size: 20),
                  onPressed: onMap,
                ),
                if (route.stops.isNotEmpty)
                  Row(
                    children: [
                      const Icon(Icons.timeline, color: AppTheme.primary, size: 14),
                      const SizedBox(width: 4),
                      Text('${route.stops.length} stops', style: const TextStyle(color: AppTheme.primary, fontSize: 11, fontWeight: FontWeight.w600)),
                    ],
                  ),
              ],
            ),
            if (route.daysOfOperation.isNotEmpty) ...[
              const SizedBox(height: 10),
              Row(
                children: [
                  const Icon(Icons.calendar_today_outlined, color: AppTheme.textMuted, size: 13),
                  const SizedBox(width: 6),
                  Expanded(child: Text(route.daysOfOperation, style: const TextStyle(color: AppTheme.textMuted, fontSize: 11))),
                  const Icon(Icons.chevron_right, color: AppTheme.textMuted, size: 18),
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _timeBlock(String label, String time) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(label, style: const TextStyle(color: AppTheme.textMuted, fontSize: 9, fontWeight: FontWeight.w700, letterSpacing: 0.8)),
        const SizedBox(height: 2),
        Text(time, style: const TextStyle(color: AppTheme.textDark, fontSize: 16, fontWeight: FontWeight.bold)),
      ],
    );
  }
}

class _RouteDetailsSheet extends StatelessWidget {
  final BusRoute route;
  final VoidCallback onMap;
  final VoidCallback onRemind;
  const _RouteDetailsSheet({required this.route, required this.onMap, required this.onRemind});

  Future<void> _call(BuildContext context, String phone) async {
    final cleaned = phone.replaceAll(RegExp(r'[^0-9+]'), '');
    try {
      final ok = await launchUrl(Uri(scheme: 'tel', path: cleaned), mode: LaunchMode.externalApplication);
      if (!ok && context.mounted) AppToast.error(context, 'Could not open the phone dialer');
    } catch (_) {
      if (context.mounted) AppToast.error(context, 'Could not open the phone dialer');
    }
  }

  @override
  Widget build(BuildContext context) {
    final dep = route.effectiveDeparture ?? '--';
    final arr = route.effectiveArrival;
    final from = route.displayOrigin ?? route.origin;
    final to = route.displayDestination ?? route.destination;
    final phone = route.phoneNumber;
    return Container(
      height: MediaQuery.of(context).size.height * 0.88,
      decoration: const BoxDecoration(
        color: AppTheme.bg,
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      child: Column(
        children: [
          const SizedBox(height: 10),
          Container(width: 40, height: 4, decoration: BoxDecoration(color: AppTheme.locked, borderRadius: BorderRadius.circular(2))),
          const SizedBox(height: 10),
          Expanded(
            child: ListView(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
              children: [
                _header(),
                const SizedBox(height: 14),
                _summary(dep, arr, from, to),
                const SizedBox(height: 12),
                Row(
                  children: [
                    Expanded(
                      child: OutlinedButton.icon(
                        onPressed: onMap,
                        icon: const Icon(Icons.map_outlined, size: 18),
                        label: const Text('View waypoints on map'),
                        style: OutlinedButton.styleFrom(
                          foregroundColor: AppTheme.primary,
                          side: const BorderSide(color: AppTheme.primary),
                          padding: const EdgeInsets.symmetric(vertical: 12),
                          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    SizedBox(
                      width: 52,
                      height: 46,
                      child: OutlinedButton(
                        onPressed: onRemind,
                        style: OutlinedButton.styleFrom(
                          foregroundColor: AppTheme.savings,
                          side: const BorderSide(color: AppTheme.savings),
                          padding: EdgeInsets.zero,
                          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                        ),
                        child: const Tooltip(
                          message: 'Remind me 15 min before',
                          child: Icon(Icons.alarm_add, size: 20),
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 16),
                if (route.stops.isNotEmpty) _stops(),
                if (route.notes != null && route.notes!.isNotEmpty) ...[
                  const SizedBox(height: 16),
                  _buildRouteNotes(route.notes!),
                ],
                if (phone != null && phone.isNotEmpty) ...[
                  const SizedBox(height: 18),
                  SizedBox(
                    width: double.infinity,
                    child: ElevatedButton.icon(
                      onPressed: () => _call(context, phone),
                      icon: const Icon(Icons.phone, size: 18),
                      label: Text('Call ${route.company} · $phone', style: const TextStyle(fontWeight: FontWeight.w600)),
                      style: ElevatedButton.styleFrom(
                        backgroundColor: AppTheme.primary,
                        foregroundColor: Colors.white,
                        padding: const EdgeInsets.symmetric(vertical: 14),
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _header() {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Container(
          width: 44,
          height: 44,
          decoration: BoxDecoration(color: AppTheme.primary.withValues(alpha: 0.15), borderRadius: BorderRadius.circular(12)),
          child: const Icon(Icons.directions_bus, color: AppTheme.primary),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(route.company, style: const TextStyle(color: AppTheme.textDark, fontSize: 18, fontWeight: FontWeight.bold)),
              const SizedBox(height: 2),
              Text(route.route, style: const TextStyle(color: AppTheme.textMuted, fontSize: 12)),
            ],
          ),
        ),
      ],
    );
  }

  Widget _chip(String label, Color color) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
      decoration: BoxDecoration(color: color.withValues(alpha: 0.15), borderRadius: BorderRadius.circular(20)),
      child: Text(label, style: TextStyle(color: color, fontSize: 11, fontWeight: FontWeight.w700)),
    );
  }

  Widget _summary(String dep, String? arr, String from, String to) {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(color: AppTheme.card, borderRadius: BorderRadius.circular(16)),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Wrap(
            spacing: 8,
            runSpacing: 6,
            children: [
              _chip(route.serviceType, AppTheme.savings),
              if (route.daysOfOperation.isNotEmpty) _chip(route.daysOfOperation, AppTheme.accent),
            ],
          ),
          const SizedBox(height: 14),
          Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(dep, style: const TextStyle(color: AppTheme.textDark, fontSize: 22, fontWeight: FontWeight.bold)),
                    const SizedBox(height: 2),
                    Text(from, style: const TextStyle(color: AppTheme.textMuted, fontSize: 12)),
                  ],
                ),
              ),
              const Icon(Icons.arrow_forward, color: AppTheme.primary, size: 20),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    Text(arr ?? '--', style: const TextStyle(color: AppTheme.textDark, fontSize: 22, fontWeight: FontWeight.bold)),
                    const SizedBox(height: 2),
                    Text(to, textAlign: TextAlign.end, style: const TextStyle(color: AppTheme.textMuted, fontSize: 12)),
                  ],
                ),
              ),
            ],
          ),
          if (route.boardingLocation != null && route.boardingLocation!.isNotEmpty) ...[
            const SizedBox(height: 12),
            Row(
              children: [
                const Icon(Icons.pin_drop_outlined, color: AppTheme.primary, size: 15),
                const SizedBox(width: 6),
                Expanded(child: Text('Board at ${route.boardingLocation}', style: const TextStyle(color: AppTheme.textMuted, fontSize: 12))),
              ],
            ),
          ],
        ],
      ),
    );
  }

  Widget _stops() {
    final stops = route.stops;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('Stops (${stops.length})', style: const TextStyle(color: AppTheme.textDark, fontWeight: FontWeight.bold, fontSize: 15)),
        const SizedBox(height: 10),
        Container(
          padding: const EdgeInsets.fromLTRB(14, 14, 14, 6),
          decoration: BoxDecoration(color: AppTheme.card, borderRadius: BorderRadius.circular(16)),
          child: Column(
            children: List.generate(stops.length, (i) {
              final s = stops[i];
              final first = i == 0;
              final last = i == stops.length - 1;
              final arr = s.arrive;
              final dep = s.depart;
              String timing = '';
              if (arr != null && dep != null) {
                timing = arr == dep ? 'Departs $dep' : 'Arrives $arr · Departs $dep';
              } else if (dep != null) {
                timing = 'Departs $dep';
              } else if (arr != null) {
                timing = 'Arrives $arr';
              }
              final dotColor = first || last ? AppTheme.primary : AppTheme.textMuted;
              return IntrinsicHeight(
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    SizedBox(
                      width: 20,
                      child: Column(
                        children: [
                          Container(
                            width: 10,
                            height: 10,
                            margin: const EdgeInsets.only(top: 4),
                            decoration: BoxDecoration(color: dotColor, shape: BoxShape.circle),
                          ),
                          if (!last)
                            Expanded(child: Container(width: 2, color: AppTheme.locked)),
                        ],
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Padding(
                        padding: const EdgeInsets.only(bottom: 14),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              s.location,
                              style: TextStyle(
                                color: first || last ? AppTheme.textDark : AppTheme.textDark.withValues(alpha: 0.85),
                                fontWeight: first || last ? FontWeight.bold : FontWeight.w500,
                                fontSize: 13,
                              ),
                            ),
                            if (timing.isNotEmpty)
                              Padding(
                                padding: const EdgeInsets.only(top: 2),
                                child: Text(timing, style: const TextStyle(color: AppTheme.textMuted, fontSize: 11)),
                              ),
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
              );
            }),
          ),
        ),
      ],
    );
  }

  Widget _buildRouteNotes(String notes) {
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: AppTheme.warning.withValues(alpha: 0.1),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: AppTheme.warning.withValues(alpha: 0.3)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Icon(Icons.info_outline, color: AppTheme.warning, size: 18),
          const SizedBox(width: 10),
          Expanded(child: Text(notes, style: const TextStyle(color: AppTheme.textDark, fontSize: 12, height: 1.4))),
        ],
      ),
    );
  }
}
