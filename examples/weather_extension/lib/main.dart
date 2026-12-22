// A sample extension showing the extension API: a weather card built from
// real Dart source, rendered by the host with real Flutter widgets.
//
// This is the "Weather" example from the extension brief, trimmed to what
// the in-app runtime can actually do: no fl_chart (not bridged), no
// geolocator (native plugins are not possible). It uses the host's network
// permission to fetch from a real weather API.

import 'dart:convert';

import 'package:flutter/material.dart';

import 'ext_api.dart';

void main() {}

Widget build(BuildContext context) => const WeatherCard();

class WeatherCard extends StatefulWidget {
  const WeatherCard();

  @override
  State<WeatherCard> createState() => _WeatherCardState();
}

class _WeatherCardState extends State<WeatherCard> {
  bool _loading = false;
  String _error = '';
  double _temp = 0;
  String _description = '';
  String _place = '';
  final List<double> _week = [];

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = '';
    });
    try {
      // Open-Meteo: a real, keyless weather API.
      final raw = await hostFetch(
          'https://api.open-meteo.com/v1/forecast'
          '?latitude=17.5&longitude=-88.2'
          '&current_weather=true&daily=temperature_2m_max');
      final data = hostJsonDecode(raw) as Map<String, dynamic>;
      final current = data['current_weather'] as Map<String, dynamic>?;
      final daily = data['daily'] as Map<String, dynamic>?;
      if (!mounted) return;
      setState(() {
        _temp = (current?['temperature'] as num?)?.toDouble() ?? 0;
        _description = _describe(current?['weathercode'] as int? ?? 0);
        _place = 'Belize City';
        if (daily != null) {
          final maxs = daily['temperature_2m_max'] as List? ?? const [];
          for (final v in maxs.take(7)) {
            _week.add((v as num).toDouble());
          }
        }
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = 'Could not load the forecast.';
      });
    }
  }

  String _describe(int code) {
    if (code == 0) return 'Clear';
    if (code <= 3) return 'Cloudy';
    if (code <= 48) return 'Fog';
    if (code <= 67) return 'Rain';
    if (code <= 77) return 'Snow';
    return 'Storms';
  }

  @override
  Widget build(BuildContext context) {
    return Card(
      margin: const EdgeInsets.all(16),
      child: Padding(
        padding: const EdgeInsets.all(20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                const Icon(Icons.wb_sunny_rounded,
                    color: Colors.amber, size: 28),
                const SizedBox(width: 8),
                Text(_place.isEmpty ? 'Weather' : _place,
                    style: const TextStyle(
                        fontSize: 16, fontWeight: FontWeight.bold)),
              ],
            ),
            const SizedBox(height: 16),
            if (_loading)
              const Center(child: CircularProgressIndicator())
            else if (_error.isNotEmpty)
              Text(_error, style: const TextStyle(color: Colors.redAccent))
            else if (_description.isEmpty)
              const Text('Tap to load the forecast.')
            else ...[
              Text('${_temp.round()}°',
                  style: const TextStyle(
                      fontSize: 40, fontWeight: FontWeight.w300)),
              Text(_description,
                  style: TextStyle(color: Colors.grey.shade400)),
              if (_week.isNotEmpty) ...[
                const SizedBox(height: 12),
                SizedBox(
                  height: 60,
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                    children: [
                      for (final t in _week)
                        Column(
                          mainAxisAlignment: MainAxisAlignment.end,
                          children: [
                            Text('${t.round()}°',
                                style: const TextStyle(fontSize: 10)),
                            const SizedBox(height: 4),
                            Container(
                              width: 18,
                              height: (t / 40 * 40).clamp(6, 40).toDouble(),
                              decoration: BoxDecoration(
                                color: Colors.amber.withValues(alpha: 0.6),
                                borderRadius: BorderRadius.circular(4),
                              ),
                            ),
                          ],
                        ),
                    ],
                  ),
                ),
              ],
            ],
            const SizedBox(height: 16),
            ElevatedButton.icon(
              onPressed: _loading ? null : _load,
              icon: const Icon(Icons.refresh_rounded, size: 18),
              label: const Text('Load forecast'),
            ),
          ],
        ),
      ),
    );
  }
}
