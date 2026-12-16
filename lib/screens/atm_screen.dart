import 'dart:async';
import 'package:flutter/material.dart';
import 'package:geolocator/geolocator.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart';
import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:buckme_savings/theme/app_theme.dart';
import 'package:buckme_savings/storage/user_prefs.dart';
import 'package:buckme_savings/models/atm.dart';
import 'package:buckme_savings/services/routing_service.dart';

class AtmScreen extends StatefulWidget {
  const AtmScreen({super.key});

  @override
  State<AtmScreen> createState() => _AtmScreenState();
}

class _AtmScreenState extends State<AtmScreen> {
  String _bank = '';
  Position? _position;
  String? _error;
  bool _loading = true;
  final MapController _mapCtrl = MapController();
  StreamSubscription<Position>? _posSub;
  StreamSubscription<List<ConnectivityResult>>? _connSub;
  Atm? _selected;
  List<LatLng> _route = [];
  bool _routing = false;
  bool _online = true;

  @override
  void initState() {
    super.initState();
    _init();
  }

  Future<void> _init() async {
    final bank = await UserPrefs.getBankName();
    if (mounted) setState(() => _bank = bank);
    final conn = await Connectivity().checkConnectivity();
    if (mounted) setState(() => _online = !conn.contains(ConnectivityResult.none));
    _connSub = Connectivity().onConnectivityChanged.listen((results) {
      final online = !results.contains(ConnectivityResult.none);
      if (mounted) setState(() => _online = online);
    });
    await _startTracking();
  }

  Future<void> _startTracking() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      bool serviceEnabled = await Geolocator.isLocationServiceEnabled();
      if (!serviceEnabled) {
        setState(() {
          _error = 'Location services are disabled.';
          _loading = false;
        });
        return;
      }
      LocationPermission permission = await Geolocator.checkPermission();
      if (permission == LocationPermission.denied) {
        permission = await Geolocator.requestPermission();
        if (permission == LocationPermission.denied) {
          setState(() {
            _error = 'Location permission denied.';
            _loading = false;
          });
          return;
        }
      }
      if (permission == LocationPermission.deniedForever) {
        setState(() {
          _error = 'Location permission permanently denied.';
          _loading = false;
        });
        return;
      }
      final pos = await Geolocator.getCurrentPosition(desiredAccuracy: LocationAccuracy.high);
      if (!mounted) return;
      setState(() {
        _position = pos;
        _loading = false;
      });
      // Auto-select nearest ATM and show route
      final nearest = _nearest();
      if (nearest.isNotEmpty) {
        _showRoute(nearest.first.key);
      }
      _posSub?.cancel();
      _posSub = Geolocator.getPositionStream(
        locationSettings: const LocationSettings(accuracy: LocationAccuracy.high, distanceFilter: 10),
      ).listen((p) {
        if (mounted) {
          setState(() => _position = p);
          if (_selected != null && _online) _showRoute(_selected!);
          try {
            _mapCtrl.move(_userLatLng, _mapCtrl.camera.zoom);
          } catch (_) {}
        }
      });
    } catch (e) {
      if (mounted) setState(() {
        _error = 'Could not get location: $e';
        _loading = false;
      });
    }
  }

  @override
  void dispose() {
    _posSub?.cancel();
    super.dispose();
  }

  List<MapEntry<Atm, double>> _nearest() {
    if (_position == null) return [];
    final list = belizeBankAtms.map((a) {
      final d = Geolocator.distanceBetween(_position!.latitude, _position!.longitude, a.lat, a.lng);
      return MapEntry(a, d);
    }).toList();
    list.sort((x, y) => x.value.compareTo(y.value));
    return list.take(8).toList();
  }

  LatLng get _userLatLng => _position == null
      ? const LatLng(17.5046, -88.1962)
      : LatLng(_position!.latitude, _position!.longitude);

  Future<void> _showRoute(Atm atm) async {
    setState(() {
      _selected = atm;
      _routing = true;
      _route = [];
    });
    final route = await RoutingService.getRoute(_userLatLng, LatLng(atm.lat, atm.lng));
    if (mounted) setState(() {
      _route = route;
      _routing = false;
    });
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : _error != null
              ? Center(child: Padding(padding: const EdgeInsets.all(24), child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(_error!, textAlign: TextAlign.center, style: const TextStyle(color: AppTheme.textMuted)),
                    const SizedBox(height: 16),
                    ElevatedButton.icon(onPressed: () => Navigator.pop(context), icon: const Icon(Icons.arrow_back), label: const Text('Back')),
                  ],
                )))
              : Column(
                  children: [
                    Padding(
                      padding: const EdgeInsets.all(12),
                      child: Row(
                        children: [
                          IconButton(
                            onPressed: () => Navigator.pop(context),
                            icon: const Icon(Icons.arrow_back_ios_new, color: AppTheme.textDark, size: 20),
                          ),
                          Container(
                            width: 40,
                            height: 40,
                            decoration: BoxDecoration(
                              color: AppTheme.primary.withValues(alpha: 0.12),
                              borderRadius: BorderRadius.circular(10),
                            ),
                            child: const Icon(Icons.account_balance, color: AppTheme.primary),
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(_bank.isEmpty ? 'Your bank' : _bank, style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 14, color: AppTheme.textDark)),
                                Text('Live position: ${_userLatLng.latitude.toStringAsFixed(4)}, ${_userLatLng.longitude.toStringAsFixed(4)}', style: const TextStyle(color: AppTheme.textMuted, fontSize: 11)),
                              ],
                            ),
                          ),
                          IconButton(
                            onPressed: _startTracking,
                            icon: const Icon(Icons.my_location, color: AppTheme.primary),
                          ),
                        ],
                      ),
                    ),
                    Expanded(
                      flex: 3,
                      child: FlutterMap(
                        mapController: _mapCtrl,
                        options: MapOptions(
                          initialCenter: _userLatLng,
                          initialZoom: 13,
                          onTap: (_, __) => setState(() => _selected = null),
                        ),
                        children: [
                          TileLayer(
                            urlTemplate: 'https://tile.openstreetmap.org/{z}/{x}/{y}.png',
                            userAgentPackageName: 'com.buckme.savings',
                          ),
                          if (_route.isNotEmpty)
                            PolylineLayer(
                              polylines: [
                                Polyline(
                                  points: _route,
                                  color: AppTheme.primary,
                                  strokeWidth: 4,
                                ),
                              ],
                            ),
                          MarkerLayer(
                            markers: [
                              Marker(
                                point: _userLatLng,
                                width: 40,
                                height: 40,
                                child: Container(
                                  decoration: BoxDecoration(
                                    color: AppTheme.primary,
                                    shape: BoxShape.circle,
                                    border: Border.all(color: Colors.white, width: 3),
                                    boxShadow: const [BoxShadow(color: Colors.black45, blurRadius: 6)],
                                  ),
                                  child: const Icon(Icons.person, color: Colors.white, size: 20),
                                ),
                              ),
                              ...belizeBankAtms.map((a) => Marker(
                                    point: LatLng(a.lat, a.lng),
                                    width: 36,
                                    height: 36,
                                    child: GestureDetector(
                                      onTap: () => setState(() => _selected = a),
                                      child: Container(
                                        decoration: BoxDecoration(
                                          color: _selected == a ? AppTheme.warning : AppTheme.savings,
                                          shape: BoxShape.circle,
                                          border: Border.all(color: Colors.white, width: 2),
                                        ),
                                        child: const Icon(Icons.atm, color: Colors.white, size: 18),
                                      ),
                                    ),
                                  )),
                            ],
                          ),
                        ],
                      ),
                    ),
                    Expanded(
                      flex: 2,
                      child: _selected != null
                          ? _DetailCard(atm: _selected!, distance: Geolocator.distanceBetween(_userLatLng.latitude, _userLatLng.longitude, _selected!.lat, _selected!.lng), onDirections: () => _showRoute(_selected!), onClose: () => setState(() { _selected = null; _route = []; }))
                          : ListView.builder(
                              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                              itemCount: _nearest().length,
                              itemBuilder: (ctx, i) {
                                final entry = _nearest()[i];
                                final atm = entry.key;
                                final distKm = entry.value / 1000;
                                return Card(
                                  margin: const EdgeInsets.only(bottom: 8),
                                  child: ListTile(
                                    leading: Container(
                                      width: 36,
                                      height: 36,
                                      decoration: BoxDecoration(
                                        color: AppTheme.savings.withValues(alpha: 0.12),
                                        borderRadius: BorderRadius.circular(10),
                                      ),
                                      child: const Icon(Icons.atm, color: AppTheme.savings, size: 18),
                                    ),
                                    title: Text(atm.name, style: const TextStyle(fontWeight: FontWeight.bold, color: AppTheme.textDark, fontSize: 13)),
                                    subtitle: Text('${atm.address}\n${distKm.toStringAsFixed(2)} km away', style: const TextStyle(color: AppTheme.textMuted, fontSize: 11)),
                                    isThreeLine: true,
                                    trailing: IconButton(
                                      icon: const Icon(Icons.route, color: AppTheme.primary, size: 20),
                                      onPressed: () => _showRoute(atm),
                                    ),
                                    onTap: () => setState(() => _selected = atm),
                                  ),
                                );
                              },
                            ),
                    ),
                  ],
                ),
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
      margin: const EdgeInsets.all(12),
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: AppTheme.card,
        borderRadius: BorderRadius.circular(16),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                width: 44,
                height: 44,
                decoration: BoxDecoration(
                  color: AppTheme.savings.withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(12),
                ),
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
              IconButton(
                icon: const Icon(Icons.close, color: AppTheme.textMuted),
                onPressed: onClose,
              ),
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
            ),
          ),
        ],
      ),
    );
  }
}
