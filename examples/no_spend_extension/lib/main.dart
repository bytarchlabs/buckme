// No-spend streaks and spend zones, rebuilt as an extension.
//
// This UI was formerly the app's built-in No-spend screen and now lives
// only here, in interpreted Dart, wired to the real host surfaces: streaks
// are read with `hostNoSpendStats`, zones with `hostSpendZones` /
// `hostAddSpendZone` / `hostRemoveSpendZone`, and the warning toggle with
// `hostSpendZoneAlerts` / `hostSetSpendZoneAlerts` (the `transactions`
// permission). Distances come from `hostDistanceMeters` and the current
// position from `hostLocationSnapshot` (the `location` permission); there
// is no geolocator or latlong2 in the interpreter.
//
// AppTheme is not bridged, so the app colors are inlined as constants.

import 'package:flutter/material.dart';

import 'ext_api.dart';

void main() {}

Widget build(BuildContext context) => const NoSpendScreen();

// The app's theme colors (lib/theme/app_theme.dart), inlined. AppTheme is
// not available to extensions.
const Color kPrimary = Color(0xFF9333EA);
const Color kAccent = Color(0xFFA855F7);
const Color kBg = Color(0xFF000000);
const Color kCard = Color(0xFF1A1025);
const Color kTextDark = Color(0xFFF2F2F7);
const Color kTextMuted = Color(0xFF98989D);
const Color kSavings = Color(0xFF34C759);
const Color kWarning = Color(0xFFFF9500);

double? _hereLat;
double? _hereLng;

class NoSpendScreen extends StatefulWidget {
  const NoSpendScreen({super.key});

  @override
  State<NoSpendScreen> createState() => _NoSpendScreenState();
}

class _NoSpendScreenState extends State<NoSpendScreen> {
  Map<String, dynamic> _stats = const {};
  List<Map<String, dynamic>> _zones = [];
  bool _alerts = false;

  @override
  void initState() {
    super.initState();
    _reload();
  }

  Future<void> _reload() async {
    try {
      final pos = await hostLocationSnapshot();
      _hereLat = pos == null ? null : (pos['lat'] as num?)?.toDouble();
      _hereLng = pos == null ? null : (pos['lng'] as num?)?.toDouble();
    } catch (_) {}
    if (!mounted) return;
    try {
      setState(() {
        _stats = hostNoSpendStats();
        _zones = hostSpendZones();
        _alerts = hostSpendZoneAlerts;
      });
    } catch (_) {}
  }

  Future<void> _addZone() async {
    final name = TextEditingController();
    final note = TextEditingController();
    const radiusOptions = [100.0, 200.0, 300.0, 500.0];
    var radiusIndex = 1;
    String? error;
    final result = await showDialog<List<Object?>>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setLocal) => AlertDialog(
          backgroundColor: kCard,
          title: const Text('Add a spend zone',
              style: TextStyle(fontSize: 17, fontWeight: FontWeight.bold)),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'Pin the place around where you are standing now. Walking '
                  'into the circle reminds you of your no-spend streak.',
                  style: TextStyle(color: kTextMuted, fontSize: 12),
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
                    style: TextStyle(color: kTextMuted, fontSize: 11)),
                const SizedBox(height: 4),
                Wrap(
                  spacing: 6,
                  runSpacing: 4,
                  children: [
                    for (var i = 0; i < radiusOptions.length; i++)
                      ChoiceChip(
                        label: Text('${radiusOptions[i].toStringAsFixed(0)} m',
                            style: TextStyle(
                                fontSize: 11,
                                color: radiusIndex == i
                                    ? Colors.white
                                    : kTextDark)),
                        selected: radiusIndex == i,
                        selectedColor: kWarning,
                        backgroundColor: kBg,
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
                        style: const TextStyle(color: kWarning, fontSize: 12)),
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
                Navigator.pop(ctx, <Object?>[
                  n,
                  note.text.trim(),
                  radiusOptions[radiusIndex],
                ]);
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
    double? lat;
    double? lng;
    try {
      final pos = await hostLocationSnapshot();
      lat = pos == null ? null : (pos['lat'] as num?)?.toDouble();
      lng = pos == null ? null : (pos['lng'] as num?)?.toDouble();
    } catch (_) {}
    if (!mounted) return;
    if (lat == null || lng == null) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
          content: Text('Location unavailable, try again in a moment')));
      return;
    }
    try {
      await hostAddSpendZone(
        name: result[0] as String,
        lat: lat,
        lng: lng,
        radius: result[2] as double,
        note: result[1] as String,
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(e.toString().replaceFirst('Exception: ', ''))));
      return;
    }
    if (!mounted) return;
    await _reload();
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text('Spend zone added: ${result[0]}')));
  }

  Future<void> _removeZone(Map<String, dynamic> zone) async {
    try {
      await hostRemoveSpendZone(zone['id'] as String);
    } catch (_) {}
    if (!mounted) return;
    await _reload();
    ScaffoldMessenger.of(context)
        .showSnackBar(const SnackBar(content: Text('Spend zone removed')));
  }

  Future<void> _toggleAlerts(bool v) async {
    try {
      await hostSetSpendZoneAlerts(v);
    } catch (_) {}
    if (!mounted) return;
    await _reload();
  }

  String _distanceLabel(Map<String, dynamic> zone) {
    if (_hereLat == null || _hereLng == null) return '';
    final m = hostDistanceMeters(
      fromLat: _hereLat!,
      fromLng: _hereLng!,
      toLat: (zone['lat'] as num).toDouble(),
      toLng: (zone['lng'] as num).toDouble(),
    );
    return m < 950
        ? '${m.toStringAsFixed(0)} m away'
        : '${(m / 1000).toStringAsFixed(1)} km away';
  }

  String _streakMessage(Map<String, dynamic> s) {
    final currentStreak = (s['currentStreak'] as num?)?.toInt() ?? 0;
    final bestStreak = (s['bestStreak'] as num?)?.toInt() ?? 0;
    if (s['hasLedger'] != true) {
      return 'Log your spending to start tracking. Any day with no expense '
          'logged counts as a no-spend day.';
    }
    if (s['hasTodaySpend'] == true) {
      return "You've logged spending today, so the streak restarts tomorrow. "
          'Best streak so far: $bestStreak '
          'day${bestStreak == 1 ? '' : 's'}.';
    }
    if (currentStreak > 0) {
      return bestStreak == currentStreak
          ? 'No spending logged today — this is your best streak yet!'
          : 'No spending logged today. Best streak: $bestStreak '
              'day${bestStreak == 1 ? '' : 's'}.';
    }
    return 'No no-spend days yet. Skip an expense today to start a streak.';
  }

  @override
  Widget build(BuildContext context) {
    final currentStreak = (_stats['currentStreak'] as num?)?.toInt() ?? 0;
    final bestStreak = (_stats['bestStreak'] as num?)?.toInt() ?? 0;
    final noSpendThisMonth =
        (_stats['noSpendThisMonth'] as num?)?.toInt() ?? 0;
    final spentToday = (_stats['spentToday'] as num?)?.toDouble() ?? 0;
    final totalNoSpendDays =
        (_stats['totalNoSpendDays'] as num?)?.toInt() ?? 0;
    final days = (_stats['days'] as List?) ?? const [];
    return Scaffold(
      backgroundColor: kBg,
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            Row(
              children: [
                IconButton(
                  onPressed: () => Navigator.pop(context),
                  icon: const Icon(Icons.arrow_back_ios_new,
                      color: kTextDark, size: 20),
                ),
                const Expanded(
                  child: Text('No-spend streaks',
                      style: TextStyle(
                          fontSize: 20,
                          fontWeight: FontWeight.bold,
                          color: kTextDark)),
                ),
                FilledButton.icon(
                  onPressed: _addZone,
                  style: FilledButton.styleFrom(
                    backgroundColor: kPrimary,
                    foregroundColor: Colors.white,
                    padding: const EdgeInsets.symmetric(horizontal: 12),
                    minimumSize: const Size(0, 36),
                  ),
                  icon: const Icon(Icons.add_location, size: 15),
                  label:
                      const Text('Add zone', style: TextStyle(fontSize: 12)),
                ),
              ],
            ),
            const SizedBox(height: 4),
            const Text(
              'No-spend streaks count calendar days with no expenses logged. '
              "Spend zones warn you when you walk into places where it's "
              'easy to overspend.',
              style: TextStyle(color: kTextMuted, fontSize: 11),
            ),
            const SizedBox(height: 14),
            Container(
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(
                color: kCard,
                borderRadius: BorderRadius.circular(18),
                border: Border.all(color: kSavings.withValues(alpha: 0.35)),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: [
                      const Icon(Icons.local_fire_department,
                          color: kSavings, size: 34),
                      const SizedBox(width: 6),
                      Text('$currentStreak',
                          style: const TextStyle(
                              color: kSavings,
                              fontSize: 42,
                              fontWeight: FontWeight.bold,
                              height: 1)),
                      const SizedBox(width: 8),
                      Padding(
                        padding: const EdgeInsets.only(bottom: 5),
                        child: Text(
                          'day${currentStreak == 1 ? '' : 's'} '
                          'no-spend streak',
                          style: const TextStyle(
                              color: kTextDark,
                              fontSize: 13,
                              fontWeight: FontWeight.w600),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  Text(_streakMessage(_stats),
                      style: const TextStyle(
                          color: kTextMuted,
                          fontSize: 12,
                          height: 1.3)),
                ],
              ),
            ),
            const SizedBox(height: 10),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _stat('${bestStreak}d', 'Best streak', kAccent),
                const SizedBox(width: 8),
                _stat('$noSpendThisMonth', 'No-spend days this month',
                    kSavings),
                const SizedBox(width: 8),
                _stat('\$${spentToday.toStringAsFixed(2)}', 'Spent today',
                    kWarning),
              ],
            ),
            const SizedBox(height: 10),
            Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: kCard,
                borderRadius: BorderRadius.circular(14),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      const Expanded(
                        child: Text('Last 14 days',
                            style: TextStyle(
                                color: kTextDark,
                                fontWeight: FontWeight.bold,
                                fontSize: 13)),
                      ),
                      Text('$totalNoSpendDays no-spend days tracked',
                          style: const TextStyle(
                              color: kTextMuted, fontSize: 10)),
                    ],
                  ),
                  const SizedBox(height: 10),
                  if (days.isEmpty)
                    const Text(
                      "Your streak calendar appears once the ledger has "
                      'transactions.',
                      style: TextStyle(
                          color: kTextMuted, fontSize: 11.5),
                    )
                  else
                    Row(
                      children: [
                        for (final d in days)
                          Expanded(
                            child: Column(
                              children: [
                                Container(
                                  width: 18,
                                  height: 18,
                                  decoration: BoxDecoration(
                                    shape: BoxShape.circle,
                                    color: d['tracked'] != true
                                        ? Colors.transparent
                                        : d['noSpend'] == true
                                            ? kSavings
                                            : kWarning,
                                    border: d['tracked'] != true
                                        ? Border.all(
                                            color: kTextMuted
                                                .withValues(alpha: 0.4))
                                        : null,
                                  ),
                                  child: d['noSpend'] == true
                                      ? const Icon(Icons.check,
                                          size: 12, color: Colors.white)
                                      : null,
                                ),
                                const SizedBox(height: 4),
                                Text(
                                    '${DateTime.parse(d['day'] as String).day}',
                                    style: const TextStyle(
                                        color: kTextMuted,
                                        fontSize: 9)),
                              ],
                            ),
                          ),
                      ],
                    ),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 12,
                    runSpacing: 4,
                    children: [
                      _legendDot(kSavings, 'No-spend'),
                      _legendDot(kWarning, 'Spent'),
                      _legendDot(Colors.transparent, 'Before ledger'),
                    ],
                  ),
                ],
              ),
            ),
            const SizedBox(height: 10),
            Container(
              decoration: BoxDecoration(
                color: kCard,
                borderRadius: BorderRadius.circular(14),
              ),
              child: SwitchListTile(
                dense: true,
                secondary: const Icon(Icons.notifications_active_outlined,
                    color: kWarning, size: 20),
                title: const Text('Spend zone warnings',
                    style: TextStyle(
                        color: kTextDark,
                        fontSize: 13,
                        fontWeight: FontWeight.w600)),
                subtitle: const Text(
                  'Nudge me when I walk into a place where I overspend',
                  style: TextStyle(color: kTextMuted, fontSize: 10),
                ),
                value: _alerts,
                activeColor: kWarning,
                onChanged: (v) => _toggleAlerts(v),
              ),
            ),
            const SizedBox(height: 16),
            Row(
              children: [
                const Icon(Icons.location_on_outlined,
                    color: kWarning, size: 18),
                const SizedBox(width: 8),
                Expanded(
                  child: Text('Spend zones (${_zones.length})',
                      style: const TextStyle(
                          color: kTextDark,
                          fontWeight: FontWeight.bold,
                          fontSize: 14)),
                ),
                TextButton.icon(
                  onPressed: _addZone,
                  icon: const Icon(Icons.add, size: 15,
                      color: kWarning),
                  label: const Text('Add',
                      style: TextStyle(color: kWarning, fontSize: 12)),
                ),
              ],
            ),
            const Text(
              'Pin at your current spot: a mall, a shop, a street. Walking '
              'into the radius notifies you once per visit.',
              style: TextStyle(color: kTextMuted, fontSize: 11),
            ),
            const SizedBox(height: 8),
            if (_zones.isEmpty)
              const Text(
                "No spend zones yet. Add one when you're standing where you "
                'tend to overspend.',
                style: TextStyle(color: kTextMuted, fontSize: 12),
              )
            else
              ..._zones.map(_zoneCard),
          ],
        ),
      ),
    );
  }

  Widget _stat(String value, String label, Color color) {
    return Expanded(
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
        decoration: BoxDecoration(
          color: kCard,
          borderRadius: BorderRadius.circular(12),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(value,
                style: TextStyle(
                    color: color,
                    fontSize: 17,
                    fontWeight: FontWeight.bold)),
            const SizedBox(height: 2),
            Text(label,
                style:
                    const TextStyle(color: kTextMuted, fontSize: 10)),
          ],
        ),
      ),
    );
  }

  Widget _legendDot(Color color, String label) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: 8,
          height: 8,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: color,
            border: color == Colors.transparent
                ? Border.all(color: kTextMuted.withValues(alpha: 0.6))
                : null,
          ),
        ),
        const SizedBox(width: 4),
        Text(label,
            style: const TextStyle(color: kTextMuted, fontSize: 10)),
      ],
    );
  }

  Widget _zoneCard(Map<String, dynamic> zone) {
    final dist = _distanceLabel(zone);
    final parts = <String>[
      '${(zone['radius'] as num).toStringAsFixed(0)} m radius',
      if (dist.isNotEmpty) dist,
      if ((zone['note'] as String? ?? '').isNotEmpty) zone['note'] as String,
    ];
    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.all(11),
      decoration: BoxDecoration(
        color: kCard,
        borderRadius: BorderRadius.circular(13),
        border: Border.all(color: kWarning.withValues(alpha: 0.25)),
      ),
      child: Row(
        children: [
          const Icon(Icons.warning_amber_rounded,
              color: kWarning, size: 20),
          const SizedBox(width: 9),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(zone['name'] as String? ?? '',
                    style: const TextStyle(
                        color: kTextDark,
                        fontWeight: FontWeight.bold,
                        fontSize: 13)),
                const SizedBox(height: 2),
                Text(parts.join(' · '),
                    style: const TextStyle(
                        color: kTextMuted, fontSize: 11)),
              ],
            ),
          ),
          IconButton(
            tooltip: 'Remove zone',
            onPressed: () => _removeZone(zone),
            icon: const Icon(Icons.delete_outline,
                color: kTextMuted, size: 18),
          ),
        ],
      ),
    );
  }
}
