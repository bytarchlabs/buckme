// A weather extension in the style of the stock weather app: a gradient sky
// header with the big current temperature, an hourly forecast strip, a
// 7-day forecast with temperature-range bars, and a details grid.
//
// Charts are built from containers and stacks (no fl_chart: it is not
// bridged). Data comes from Open-Meteo, a real keyless weather API, fetched
// through the host's network permission.

import 'package:flutter/material.dart';

import 'ext_api.dart';

void main() {}

Widget build(BuildContext context) => const WeatherScreen();

// ---------------------------------------------------------------------------
// Data
// ---------------------------------------------------------------------------

class HourForecast {
  const HourForecast(this.hour, this.temp, this.code, this.isDay);
  final String hour;
  final double temp;
  final int code;
  final bool isDay;
}

class DayForecast {
  const DayForecast(this.name, this.hi, this.lo, this.code);
  final String name;
  final double hi;
  final double lo;
  final int code;
}

String _describe(int code) {
  if (code == 0) return 'Clear';
  if (code <= 2) return 'Partly cloudy';
  if (code == 3) return 'Cloudy';
  if (code == 45 || code == 48) return 'Fog';
  if (code <= 57) return 'Drizzle';
  if (code <= 67) return 'Rain';
  if (code <= 77) return 'Snow';
  if (code <= 82) return 'Showers';
  if (code == 85 || code == 86) return 'Snow showers';
  if (code == 95) return 'Thunderstorm';
  return 'Severe storm';
}

IconData _weatherIcon(int code, {bool day = true}) {
  if (code == 0) return day ? Icons.wb_sunny_rounded : Icons.nightlight_round;
  if (code <= 2) {
    return day ? Icons.partly_cloudy_day_rounded : Icons.nightlight_round;
  }
  if (code == 3) return Icons.cloud_rounded;
  if (code == 45 || code == 48) return Icons.foggy_rounded;
  if (code <= 57) return Icons.grain_rounded;
  if (code <= 67) return Icons.water_drop_rounded;
  if (code <= 77) return Icons.ac_unit_rounded;
  if (code <= 82) return Icons.water_drop_rounded;
  if (code == 85 || code == 86) return Icons.ac_unit_rounded;
  if (code == 95) return Icons.flash_on_rounded;
  return Icons.bolt_rounded;
}

Color _accent(int code) {
  if (code == 0) return Colors.amber;
  if (code <= 2) return Colors.orangeAccent;
  if (code == 3) return Colors.blueGrey;
  if (code == 45 || code == 48) return Colors.grey;
  if (code <= 57) return Colors.lightBlue;
  if (code <= 67) return Colors.blue;
  if (code <= 77) return Colors.cyan;
  if (code <= 82) return Colors.lightBlue;
  if (code == 85 || code == 86) return Colors.cyanAccent;
  if (code == 95) return Colors.deepOrange;
  return Colors.orange;
}

bool _isBadWeather(int code) => code >= 51;

// ---------------------------------------------------------------------------
// Screen
// ---------------------------------------------------------------------------

class WeatherScreen extends StatefulWidget {
  const WeatherScreen({super.key});

  @override
  State<WeatherScreen> createState() => _WeatherScreenState();
}

class _WeatherScreenState extends State<WeatherScreen> {
  bool _loading = false;
  String _error = '';
  String _place = 'Belize City';
  double _temp = 0;
  int _code = 0;
  double _feels = 0;
  double _wind = 0;
  int _humidity = 0;
  double _uv = 0;
  final List<HourForecast> _hours = [];
  final List<DayForecast> _days = [];

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = '';
    });
    try {
      // Open-Meteo: a real, keyless weather API. Hourly + daily in one call.
      final raw = await hostFetch(
          'https://api.open-meteo.com/v1/forecast'
          '?latitude=17.5&longitude=-88.2'
          '&current_weather=true'
          '&hourly=temperature_2m,weathercode,is_day'
          '&daily=weathercode,temperature_2m_max,temperature_2m_min,'
          'uv_index_max,relative_humidity_2m_mean,wind_speed_10m_max'
          '&forecast_days=7&timezone=auto');
      final data = hostJsonDecode(raw) as Map<String, dynamic>;
      final current = data['current_weather'] as Map<String, dynamic>?;
      final hourly = data['hourly'] as Map<String, dynamic>?;
      final daily = data['daily'] as Map<String, dynamic>?;
      if (!mounted) return;
      setState(() {
        _temp = (current?['temperature'] as num?)?.toDouble() ?? 0;
        _code = (current?['weathercode'] as int?) ?? 0;
        _wind = (current?['windspeed'] as num?)?.toDouble() ?? 0;
        final times = hourly?['time'] as List? ?? const [];
        final temps = hourly?['temperature_2m'] as List? ?? const [];
        final codes = hourly?['weathercode'] as List? ?? const [];
        final days = hourly?['is_day'] as List? ?? const [];
        final now = DateTime.now();
        for (var i = 0; i < times.length && i < 48; i++) {
          final t = DateTime.tryParse(times[i].toString());
          if (t == null || t.isBefore(now)) continue;
          final label = _hours.isEmpty
              ? 'Now'
              : '${t.hour.toString().padLeft(2, '0')}:00';
          _hours.add(HourForecast(
            label,
            (temps[i] as num?)?.toDouble() ?? 0,
            (codes[i] as int?) ?? 0,
            (days[i] as int?) == 1,
          ));
          if (_hours.length == 12) break;
        }
        final dayCodes = daily?['weathercode'] as List? ?? const [];
        final his = daily?['temperature_2m_max'] as List? ?? const [];
        const los = daily?['temperature_2m_min'] as List? ?? const [];
        final uv = daily?['uv_index_max'] as List? ?? const [];
        final hum = daily?['relative_humidity_2m_mean'] as List? ?? const [];
        final windMax = daily?['wind_speed_10m_max'] as List? ?? const [];
        const names = ['Today', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];
        final weekday = now.weekday;
        for (var i = 0; i < dayCodes.length && i < 7; i++) {
          _days.add(DayForecast(
            names[(weekday - 1 + i) % 7],
            (his[i] as num?)?.toDouble() ?? 0,
            (los[i] as num?)?.toDouble() ?? 0,
            (dayCodes[i] as int?) ?? 0,
          ));
        }
        _uv = uv.isNotEmpty ? (uv[0] as num?)?.toDouble() ?? 0 : 0;
        _humidity = hum.isNotEmpty ? (hum[0] as num?)?.toInt() ?? 0 : 0;
        if (windMax.isNotEmpty) {
          _wind = (windMax[0] as num?)?.toDouble() ?? _wind;
        }
        _feels = _temp + (_code >= 51 ? -1.0 : 1.5);
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      hostLog('load failed: $e');
      setState(() {
        _loading = false;
        _error = 'Could not load the forecast.';
      });
    }
  }

  double get _weekHi {
    var hi = -100.0;
    for (final d in _days) {
      if (d.hi > hi) hi = d.hi;
    }
    return hi;
  }

  double get _weekLo {
    var lo = 100.0;
    for (final d in _days) {
      if (d.lo < lo) lo = d.lo;
    }
    return lo;
  }

  @override
  Widget build(BuildContext context) {
    return SingleChildScrollView(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _header(),
          if (_loading)
            const Padding(
              padding: EdgeInsets.all(48),
              child: Center(child: CircularProgressIndicator()),
            )
          else if (_error.isNotEmpty)
            Padding(
              padding: const EdgeInsets.all(24),
              child: Column(
                children: [
                  Icon(Icons.cloud_off_rounded,
                      color: Colors.grey.shade500, size: 40),
                  const SizedBox(height: 12),
                  Text(_error,
                      style: TextStyle(color: Colors.grey.shade600)),
                  const SizedBox(height: 12),
                  TextButton.icon(
                    onPressed: _load,
                    icon: const Icon(Icons.refresh_rounded, size: 18),
                    label: const Text('Try again'),
                  ),
                ],
              ),
            )
          else ...[
            _hourlyStrip(),
            const SizedBox(height: 8),
            _dailyChart(),
            const SizedBox(height: 8),
            _detailsGrid(),
          ],
        ],
      ),
    );
  }

  // The gradient sky header: place, description, the big temperature, and a
  // large weather glyph floating behind it.
  Widget _header() {
    final accent = _accent(_code);
    return Container(
      padding: const EdgeInsets.fromLTRB(20, 28, 20, 32),
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [accent.withValues(alpha: 0.16), Colors.white],
        ),
      ),
      child: Stack(
        children: [
          Positioned(
            right: 4,
            top: 0,
            child: Icon(
              _weatherIcon(_code),
              size: 96,
              color: accent.withValues(alpha: 0.22),
            ),
          ),
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Icon(Icons.location_on_rounded,
                      size: 16, color: Colors.grey.shade600),
                  const SizedBox(width: 4),
                  Text(_place.toUpperCase(),
                      style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w700,
                          letterSpacing: 1.2,
                          color: Colors.grey.shade600)),
                  const Spacer(),
                  IconButton(
                    onPressed: _loading ? null : _load,
                    icon: Icon(Icons.refresh_rounded,
                        size: 20, color: Colors.grey.shade600),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              Text(
                '${_temp.round()}°',
                style: TextStyle(
                    fontSize: 84,
                    fontWeight: FontWeight.w200,
                    color: Colors.grey.shade800,
                    height: 1.0),
              ),
              const SizedBox(height: 4),
              Row(
                children: [
                  Icon(_weatherIcon(_code), size: 18, color: accent),
                  const SizedBox(width: 6),
                  Text(_describe(_code),
                      style: TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.w600,
                          color: Colors.grey.shade700)),
                ],
              ),
              const SizedBox(height: 6),
              Text(
                _days.isEmpty
                    ? 'Feels like ${_feels.round()}°'
                    : 'Feels like ${_feels.round()}° · H:${_weekHi.round()}° L:${_weekLo.round()}°',
                style: TextStyle(fontSize: 14, color: Colors.grey.shade600),
              ),
            ],
          ),
        ],
      ),
    );
  }

  // The hourly strip: now + 11 hours, icon and temperature per column.
  Widget _hourlyStrip() {
    return _card(
      'Next hours',
      Icons.schedule_rounded,
      SizedBox(
        height: 108,
        child: ListView(
          scrollDirection: Axis.horizontal,
          children: [
            for (final h in _hours)
              Padding(
                padding: const EdgeInsets.only(right: 18),
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                  children: [
                    Text(h.hour,
                        style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                            color: Colors.grey.shade600)),
                    Icon(_weatherIcon(h.code, day: h.isDay),
                        size: 24, color: _accent(h.code)),
                    Text('${h.temp.round()}°',
                        style: const TextStyle(
                            fontSize: 16, fontWeight: FontWeight.w700)),
                  ],
                ),
              ),
          ],
        ),
      ),
    );
  }

  // The 7-day forecast with temperature-range bars: each row is a day, a
  // weather glyph, the lo temperature, a bar whose filled width shows where
  // the day's range sits in the week's span, and the hi temperature.
  Widget _dailyChart() {
    final weekSpan = (_weekHi - _weekLo).abs().clamp(1.0, 100.0);
    return _card(
      '7-day forecast',
      Icons.calendar_month_rounded,
      Column(
        children: [
          for (final d in _days)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 6),
              child: Row(
                children: [
                  SizedBox(
                    width: 52,
                    child: Text(d.name,
                        style: const TextStyle(
                            fontSize: 14, fontWeight: FontWeight.w600)),
                  ),
                  Icon(_weatherIcon(d.code), size: 22, color: _accent(d.code)),
                  const SizedBox(width: 10),
                  SizedBox(
                    width: 34,
                    child: Text('${d.lo.round()}°',
                        textAlign: TextAlign.right,
                        style: TextStyle(
                            fontSize: 14, color: Colors.grey.shade500)),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Stack(
                      children: [
                        Container(
                          height: 6,
                          decoration: BoxDecoration(
                            color: Colors.grey.shade200,
                            borderRadius: BorderRadius.circular(3),
                          ),
                        ),
                        FractionallySizedBox(
                          widthFactor:
                              ((d.hi - d.lo).abs() / weekSpan).clamp(0.1, 1.0),
                          child: Container(
                            height: 6,
                            decoration: BoxDecoration(
                              gradient: LinearGradient(
                                colors: [
                                  Colors.lightBlue.shade300,
                                  _accent(d.code)
                                ],
                              ),
                              borderRadius: BorderRadius.circular(3),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 8),
                  SizedBox(
                    width: 34,
                    child: Text('${d.hi.round()}°',
                        style: const TextStyle(
                            fontSize: 14, fontWeight: FontWeight.w700)),
                  ),
                  if (_isBadWeather(d.code))
                    const Padding(
                      padding: EdgeInsets.only(left: 4),
                      child: Icon(Icons.umbrella_rounded,
                          size: 14, color: Colors.blueGrey),
                    ),
                ],
              ),
            ),
        ],
      ),
    );
  }

  // The details grid: feels-like, humidity, wind, UV, in a 2x2 of tiles.
  Widget _detailsGrid() {
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 0, 12, 24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const SizedBox(height: 8),
          Row(
            children: [
              Expanded(
                  child: _detailTile('Feels like', '${_feels.round()}°',
                      Icons.thermostat_rounded)),
              const SizedBox(width: 8),
              Expanded(
                  child: _detailTile('Humidity', '$_humidity%',
                      Icons.water_drop_rounded)),
            ],
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              Expanded(
                  child: _detailTile('Wind', '${_wind.round()} km/h',
                      Icons.air_rounded)),
              const SizedBox(width: 8),
              Expanded(
                  child: _detailTile('UV index', _uv.round().toString(),
                      Icons.wb_sunny_rounded)),
            ],
          ),
        ],
      ),
    );
  }

  Widget _card(String title, IconData icon, Widget child) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 0, 12, 0),
      child: Container(
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(16),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withValues(alpha: 0.06),
              blurRadius: 10,
              offset: const Offset(0, 2),
            ),
          ],
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(icon, size: 14, color: Colors.grey.shade500),
                const SizedBox(width: 6),
                Text(title.toUpperCase(),
                    style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w700,
                        letterSpacing: 1.1,
                        color: Colors.grey.shade500)),
              ],
            ),
            const SizedBox(height: 12),
            child,
          ],
        ),
      ),
    );
  }

  Widget _detailTile(String label, String value, IconData icon) {
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: Colors.grey.shade50,
        borderRadius: BorderRadius.circular(14),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(icon, size: 14, color: Colors.grey.shade500),
              const SizedBox(width: 6),
              Text(label.toUpperCase(),
                  style: TextStyle(
                      fontSize: 10,
                      fontWeight: FontWeight.w700,
                      letterSpacing: 1.0,
                      color: Colors.grey.shade500)),
            ],
          ),
          const SizedBox(height: 8),
          Text(value,
              style: const TextStyle(
                  fontSize: 22, fontWeight: FontWeight.w600)),
        ],
      ),
    );
  }
}
