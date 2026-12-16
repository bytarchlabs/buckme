import 'dart:convert';

import 'package:flutter/services.dart' show rootBundle;
import 'package:latlong2/latlong.dart';

/// A known bus stop / terminal with coordinates, bundled with the app so the
/// map works even when the schedule API is unreachable.
class BusLocation {
  final String name;
  final double lat;
  final double lon;
  final String kind;
  final String corridor;
  final List<String> aliases;
  final String? address;
  final String? phone;

  const BusLocation({
    required this.name,
    required this.lat,
    required this.lon,
    required this.kind,
    required this.corridor,
    required this.aliases,
    this.address,
    this.phone,
  });

  LatLng get point => LatLng(lat, lon);

  factory BusLocation.fromJson(Map<String, dynamic> json) => BusLocation(
        name: json['name']?.toString() ?? '',
        lat: (json['lat'] as num?)?.toDouble() ?? 0.0,
        lon: (json['lon'] as num?)?.toDouble() ?? 0.0,
        kind: json['kind']?.toString() ?? 'stop',
        corridor: json['corridor']?.toString() ?? '',
        aliases: (json['aliases'] as List<dynamic>? ?? [])
            .map((e) => e.toString())
            .where((e) => e.isNotEmpty)
            .toList(),
        address: json['address']?.toString(),
        phone: json['phone']?.toString(),
      );
}

class BusLocationService {
  BusLocationService._();
  static final BusLocationService instance = BusLocationService._();

  static const String _asset = 'assets/data/bus_locations.json';
  List<BusLocation>? _cache;
  Map<String, BusLocation>? _lookup;

  Future<List<BusLocation>> all() async {
    final cached = _cache;
    if (cached != null) return cached;
    try {
      final raw = await rootBundle.loadString(_asset);
      final list = jsonDecode(raw) as List<dynamic>;
      _cache = list
          .whereType<Map>()
          .map((e) => BusLocation.fromJson(Map<String, dynamic>.from(e)))
          .where((e) => e.name.isNotEmpty)
          .toList();
    } catch (_) {
      _cache = [];
    }
    _buildLookup();
    return _cache!;
  }

  void _buildLookup() {
    final map = <String, BusLocation>{};
    for (final loc in _cache ?? []) {
      for (final name in [loc.name, ...loc.aliases]) {
        map.putIfAbsent(normalize(name), () => loc);
      }
    }
    _lookup = map;
  }

  Future<BusLocation?> find(String name) async {
    if (_lookup == null) await all();
    if (name.trim().isEmpty) return null;
    final key = normalize(name);
    final direct = _lookup![key];
    if (direct != null) return direct;
    // Fall back to a tolerant "contains" match for minor naming differences.
    for (final entry in _lookup!.entries) {
      if (key.length >= 4 && (key.contains(entry.key) || entry.key.contains(key))) {
        return entry.value;
      }
    }
    return null;
  }

  Future<List<BusLocation>> findAll(Iterable<String> names) async {
    final out = <BusLocation>[];
    final seen = <String>{};
    for (final name in names) {
      final loc = await find(name);
      if (loc == null) continue;
      final key = '${loc.lat.toStringAsFixed(4)},${loc.lon.toStringAsFixed(4)}';
      if (seen.add(key)) out.add(loc);
    }
    return out;
  }

  static String normalize(String value) {
    var s = value.toLowerCase().trim();
    const replacements = {
      'à': 'a', 'á': 'a', 'â': 'a', 'ã': 'a', 'ä': 'a', 'å': 'a',
      'è': 'e', 'é': 'e', 'ê': 'e', 'ë': 'e',
      'ì': 'i', 'í': 'i', 'î': 'i', 'ï': 'i',
      'ò': 'o', 'ó': 'o', 'ô': 'o', 'õ': 'o', 'ö': 'o',
      'ù': 'u', 'ú': 'u', 'û': 'u', 'ü': 'u',
      'ñ': 'n', 'ç': 'c', 'ý': 'y', 'ÿ': 'y',
    };
    s = s.split('').map((c) => replacements[c] ?? c).join();
    s = s.replaceAll(RegExp(r'[^a-z0-9]+'), ' ');
    return s.trim();
  }
}
