import 'dart:async';
import 'dart:convert';
import 'package:flutter/services.dart' show rootBundle;
import 'package:http/http.dart' as http;
import 'package:buckme_savings/models/bus_route.dart';

class BusListResult<T> {
  final T data;
  final bool offline;
  final String? error;
  const BusListResult(this.data, {this.offline = false, this.error});
}

class BusSearchResult {
  final List<BusRoute> routes;
  final bool offline;
  final String? error;
  const BusSearchResult(this.routes, {this.offline = false, this.error});
}

/// Client for https://api.belizebusschedules.com with a bundled offline
/// fallback snapshot derived from the Belize Bus Schedules seed database.
class BusScheduleService {
  static const String _base = 'https://api.belizebusschedules.com';
  static const Duration _timeout = Duration(seconds: 8);

  final http.Client _client;
  BusScheduleService({http.Client? client}) : _client = client ?? http.Client();

  List<BusRoute>? _offlineRoutes;

  Future<List<BusRoute>> _loadOffline() async {
    if (_offlineRoutes != null) return _offlineRoutes!;
    try {
      final raw = await rootBundle.loadString('assets/data/bus_schedules.json');
      final list = jsonDecode(raw) as List<dynamic>;
      _offlineRoutes = list
          .whereType<Map>()
          .map((e) => BusRoute.fromJson(Map<String, dynamic>.from(e)))
          .toList();
    } catch (_) {
      _offlineRoutes = [];
    }
    return _offlineRoutes!;
  }

  Future<dynamic> _get(String path) async {
    final res = await _client
        .get(Uri.parse('$_base$path'), headers: {'Accept': 'application/json'})
        .timeout(_timeout);
    if (res.statusCode < 200 || res.statusCode >= 300) {
      throw Exception('Request failed (${res.statusCode})');
    }
    return jsonDecode(res.body);
  }

  Future<dynamic> _post(String path, Map<String, dynamic> body) async {
    final res = await _client
        .post(
          Uri.parse('$_base$path'),
          headers: {
            'Accept': 'application/json',
            'Content-Type': 'application/json',
          },
          body: jsonEncode(body),
        )
        .timeout(_timeout);
    if (res.statusCode < 200 || res.statusCode >= 300) {
      throw Exception('Request failed (${res.statusCode})');
    }
    return jsonDecode(res.body);
  }

  // ---- public API ----

  Future<BusListResult<List<String>>> getLocations() async {
    try {
      final data = await _get('/api/getLocations');
      final list = _parseNames(data);
      if (list.isNotEmpty) return BusListResult(list);
    } catch (_) {}
    final routes = await _loadOffline();
    final names = <String>{};
    for (final r in routes) {
      if (r.origin.isNotEmpty) names.add(r.origin);
      if (r.destination.isNotEmpty) names.add(r.destination);
      for (final s in r.stops) {
        if (s.location.isNotEmpty) names.add(s.location);
      }
    }
    return BusListResult(names.toList()..sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase())), offline: true);
  }

  Future<BusListResult<List<String>>> getCompanies() async {
    try {
      final data = await _get('/api/getCompanies');
      final list = _parseNames(data);
      if (list.isNotEmpty) return BusListResult(list);
    } catch (_) {}
    final routes = await _loadOffline();
    final names = routes.map((r) => r.company).where((c) => c.isNotEmpty).toSet().toList()
      ..sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase()));
    return BusListResult(names, offline: true);
  }

  Future<BusListResult<List<BusRoute>>> getInitialRoutes({int limit = 16, int offset = 0}) async {
    try {
      final data = await _get('/api/getInitialRoutes?limit=$limit&offset=$offset');
      final routes = _parseRoutes(data);
      if (routes.isNotEmpty) return BusListResult(routes);
    } catch (_) {}
    final all = await _loadOffline();
    final slice = all.skip(offset).take(limit).toList();
    return BusListResult(slice, offline: true);
  }

  /// Full route list from the bundled snapshot, used to suggest buses near the
  /// user even when the API is unreachable.
  Future<List<BusRoute>> getSnapshotRoutes() => _loadOffline();

  Future<BusSearchResult> searchRoutes({
    required String from,
    required String to,
    String? company,
    String? departureTime,
  }) async {
    final body = <String, dynamic>{'from': from, 'to': to};
    if (company != null && company.trim().isNotEmpty) body['company'] = company.trim();
    if (departureTime != null && departureTime.trim().isNotEmpty && departureTime.trim() != 'Any') {
      body['departureTime'] = departureTime.trim();
    }
    try {
      final data = await _post('/api/searchRoutes', body);
      if (data is Map && data['success'] == false) {
        return BusSearchResult([], error: data['error']?.toString() ?? 'Search failed');
      }
      final routes = _parseRoutes(data);
      return BusSearchResult(_sortByDeparture(routes));
    } catch (_) {
      final routes = await _searchOffline(from, to, company: company, departureTime: departureTime);
      return BusSearchResult(routes, offline: true);
    }
  }

  Future<BusSearchResult> getCompanySchedules(String companyName) async {
    try {
      final data = await _post('/api/getCompanySchedules', {'companyName': companyName});
      if (data is Map && data['success'] == false) {
        return BusSearchResult([], error: data['error']?.toString() ?? 'Failed to load schedules');
      }
      final routes = _parseRoutes(data);
      return BusSearchResult(_sortByDeparture(routes));
    } catch (_) {
      final all = await _loadOffline();
      final q = companyName.trim().toLowerCase();
      final routes = all
          .where((r) => r.company.toLowerCase() == q || r.company.toLowerCase().contains(q))
          .toList();
      return BusSearchResult(_sortByDeparture(routes), offline: true);
    }
  }

  // ---- helpers ----

  List<String> _parseNames(dynamic data) {
    if (data is! List) return [];
    final out = <String>[];
    for (final item in data) {
      final name = item is String ? item : (item is Map ? item['name']?.toString() : null);
      if (name != null && name.trim().isNotEmpty) out.add(name.trim());
    }
    return out;
  }

  List<BusRoute> _parseRoutes(dynamic data) {
    if (data is! List) return [];
    return data
        .whereType<Map>()
        .map((e) => BusRoute.fromJson(Map<String, dynamic>.from(e)))
        .toList();
  }

  List<BusRoute> _sortByDeparture(List<BusRoute> routes) {
    final list = List<BusRoute>.from(routes);
    list.sort((a, b) {
      final ma = BusRoute.minutesOfDay(a.effectiveDeparture);
      final mb = BusRoute.minutesOfDay(b.effectiveDeparture);
      if (ma == null && mb == null) return 0;
      if (ma == null) return 1;
      if (mb == null) return -1;
      return ma.compareTo(mb);
    });
    return list;
  }

  String _norm(String s) => s.trim().toLowerCase();

  Future<List<BusRoute>> _searchOffline(
    String from,
    String to, {
    String? company,
    String? departureTime,
  }) async {
    final routes = await _loadOffline();
    final fromQ = _norm(from);
    final toQ = _norm(to);
    final compQ = company == null ? '' : _norm(company);
    final timeTarget = departureTime == null || departureTime.trim() == 'Any'
        ? null
        : BusRoute.minutesOfDay(departureTime);
    final out = <BusRoute>[];

    for (final r in routes) {
      if (compQ.isNotEmpty && !_norm(r.company).contains(compQ)) continue;

      // Full stop sequence; fall back to origin/destination when stops are absent.
      List<BusStop> seq = r.stops;
      if (seq.isEmpty) {
        seq = [
          BusStop(location: r.origin, depart: r.departureTime),
          BusStop(location: r.destination, arrive: r.arrivalTime),
        ];
      }
      final fromIdx = seq.indexWhere((s) => _norm(s.location) == fromQ);
      if (fromIdx < 0) continue;
      var toIdx = -1;
      for (var i = fromIdx + 1; i < seq.length; i++) {
        if (_norm(seq[i].location) == toQ) {
          toIdx = i;
          break;
        }
      }
      if (toIdx < 0) continue;

      final fromStop = seq[fromIdx];
      final toStop = seq[toIdx];
      final dep = fromStop.depart ?? fromStop.arrive ?? r.departureTime;
      final arr = toStop.arrive ?? toStop.depart ?? r.arrivalTime;

      if (timeTarget != null) {
        final depMin = BusRoute.minutesOfDay(dep);
        if (depMin == null || depMin != timeTarget) continue;
      }

      out.add(BusRoute(
        bid: r.bid,
        company: r.company,
        route: r.route,
        origin: r.origin,
        destination: r.destination,
        departureTime: r.departureTime,
        arrivalTime: r.arrivalTime,
        daysOfOperation: r.daysOfOperation,
        serviceType: r.serviceType,
        stops: r.stops,
        notes: r.notes,
        phoneNumber: r.phoneNumber,
        relevantDepartureTime: dep,
        relevantArrivalTime: arr,
        displayOrigin: fromStop.location,
        displayDestination: toStop.location,
        boardingLocation: fromStop.location,
      ));
    }
    return _sortByDeparture(out);
  }
}
