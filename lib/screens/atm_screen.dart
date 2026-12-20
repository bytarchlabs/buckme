import 'dart:async';

import 'package:flutter/material.dart';
import 'package:geolocator/geolocator.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart';
import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:provider/provider.dart';
import 'package:buckme_savings/theme/app_theme.dart';
import 'package:buckme_savings/data/app_data.dart';
import 'package:buckme_savings/models/atm.dart';
import 'package:buckme_savings/models/extras.dart';
import 'package:buckme_savings/services/route_cache_service.dart';
import 'package:buckme_savings/services/tile_cache_provider.dart';
import 'package:buckme_savings/services/live_location_service.dart';
import 'package:buckme_savings/services/bus_location_service.dart';
import 'package:buckme_savings/widgets/map_markers.dart';
import 'package:buckme_savings/widgets/offline_chip.dart';
import 'package:buckme_savings/widgets/app_toast.dart';
import 'package:buckme_savings/widgets/buck_map.dart';
import 'package:buckme_savings/widgets/story_composer.dart';
import 'package:buckme_savings/models/social.dart';

class AtmScreen extends StatefulWidget {
  const AtmScreen({super.key});

  @override
  State<AtmScreen> createState() => _AtmScreenState();
}

class _AtmScreenState extends State<AtmScreen> {
  String _bank = '';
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
  List<BusLocation> _terminals = [];

  @override
  void initState() {
    super.initState();
    _bank = context.read<AppData>().bank;
    _position = _location.current;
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
      setState(() => _position = p);
      if (_selected != null && _online) _showRoute(_selected!);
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
    setState(() => _terminals = terminals);
  }

  @override
  void dispose() {
    _posSub?.cancel();
    _connSub?.cancel();
    _sheetCtrl.dispose();
    super.dispose();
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

  LatLng get _userLatLng => _position == null
      ? const LatLng(17.5046, -88.1962)
      : LatLng(_position!.latitude, _position!.longitude);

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

  @override
  Widget build(BuildContext context) {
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
          IconButton(
            onPressed: () => Navigator.pop(context),
            tooltip: 'Back',
            icon: const Icon(Icons.arrow_back_ios_new, color: AppTheme.textDark, size: 20),
          ),
          Container(
            width: 38,
            height: 38,
            decoration: BoxDecoration(color: AppTheme.primary.withValues(alpha: 0.16), borderRadius: BorderRadius.circular(10)),
            child: const Icon(Icons.account_balance, color: AppTheme.primary, size: 19),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(_bank.isEmpty ? 'ATM Finder' : _bank,
                    style: const TextStyle(fontSize: 17, fontWeight: FontWeight.bold, color: AppTheme.textDark)),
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
            onPressed: () => setState(() => _placingNote = !_placingNote),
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
        placingNote: _placingNote,
        onCancelPlacing: () => setState(() => _placingNote = false),
        onNoteTap: _showNote,
        onMapTap: (point) {
          if (_placingNote) {
            setState(() => _placingNote = false);
            _savePendingNote(point);
            return;
          }
          setState(() {
            _selected = null;
            _route = [];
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
        ],
        layers: [
          MarkerLayer(
            markers: [
              // Bus terminals share this map with the ATMs.
              ..._terminals.map((t) => Marker(
                    point: t.point,
                    width: 34,
                    height: 34,
                    child: GestureDetector(
                      onTap: () => AppToast.info(
                          context, '${t.name} · bus terminal'),
                      onLongPress: () => showStoryComposer(
                        context,
                        place: StoryPlace.terminal,
                        placeName: t.name,
                        address: t.address ?? 'Bus terminal',
                        lat: t.lat,
                        lng: t.lon,
                      ),
                      child: Image.asset(
                        'assets/bus_terminal_default.png',
                        fit: BoxFit.contain,
                      ),
                    ),
                  )),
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
              const SizedBox(height: 12),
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
                            onPressed: () => setState(() => _placingNote = true),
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
                    onPressed: () => setState(() => _placingNote = true),
                    icon: const Icon(Icons.add_location_alt, color: AppTheme.accent, size: 16),
                    label: const Text('Drop a map note', style: TextStyle(color: AppTheme.accent, fontSize: 13)),
                  ),
                ),
              if (_selected != null)
                _DetailCard(
                  atm: _selected!,
                  distance: _position == null
                      ? 0
                      : Geolocator.distanceBetween(
                          _position!.latitude, _position!.longitude, _selected!.lat, _selected!.lng),
                  onDirections: () => _showRoute(_selected!),
                  onClose: () => setState(() {
                    _selected = null;
                    _route = [];
                  }),
                )
              else ...[
                Row(
                  children: [
                    const Icon(Icons.account_balance, color: AppTheme.primary, size: 18),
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
                if (_terminals.isNotEmpty) ...[
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      const Icon(Icons.directions_bus, color: AppTheme.warning, size: 18),
                      const SizedBox(width: 8),
                      const Expanded(
                        child: Text('Bus terminals',
                            style: TextStyle(color: AppTheme.textDark, fontWeight: FontWeight.bold, fontSize: 16)),
                      ),
                      Text('${_terminals.length}', style: const TextStyle(color: AppTheme.textMuted, fontSize: 12)),
                    ],
                  ),
                  const SizedBox(height: 8),
                  ..._terminals.map((t) => Card(
                        margin: const EdgeInsets.only(bottom: 8),
                        color: AppTheme.card,
                        child: ListTile(
                          leading: Container(
                            width: 36,
                            height: 36,
                            decoration: BoxDecoration(
                                color: AppTheme.warning.withValues(alpha: 0.12),
                                borderRadius: BorderRadius.circular(10)),
                            child: const Icon(Icons.directions_bus,
                                color: AppTheme.warning, size: 18),
                          ),
                          title: Text(t.name,
                              style: const TextStyle(
                                  fontWeight: FontWeight.bold,
                                  color: AppTheme.textDark,
                                  fontSize: 13)),
                          subtitle: Text(t.address ?? 'Bus terminal',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                  color: AppTheme.textMuted, fontSize: 11)),
                          trailing: IconButton(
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
                          onTap: () {
                            try {
                              _mapCtrl.move(t.point, 14);
                            } catch (_) {}
                          },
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
}

class _DetailCard extends StatelessWidget {
  final Atm atm;
  final double distance;
  final VoidCallback onDirections;
  final VoidCallback onClose;
  const _DetailCard({required this.atm, required this.distance, required this.onDirections, required this.onClose});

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
        ],
      ),
    );
  }
}