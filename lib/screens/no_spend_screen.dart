import 'dart:async';

import 'package:flutter/material.dart';
import 'package:geolocator/geolocator.dart';
import 'package:latlong2/latlong.dart';

import 'package:buckme_savings/data/app_data.dart';
import 'package:buckme_savings/models/no_spend.dart';
import 'package:buckme_savings/models/spend_zone.dart';
import 'package:buckme_savings/services/live_location_service.dart';
import 'package:buckme_savings/services/no_spend_service.dart';
import 'package:buckme_savings/theme/app_theme.dart';
import 'package:buckme_savings/widgets/app_toast.dart';

/// No-spend streaks from the ledger, a two-week streak calendar and the spend
/// zones that nudge the user when they walk into a place where they overspend.
class NoSpendScreen extends StatefulWidget {
  const NoSpendScreen({super.key});

  @override
  State<NoSpendScreen> createState() => _NoSpendScreenState();
}

class _NoSpendScreenState extends State<NoSpendScreen> {
  LatLng? _here;
  StreamSubscription<Position>? _posSub;

  @override
  void initState() {
    super.initState();
    final current = LiveLocationService.instance.current;
    if (current != null) {
      _here = LatLng(current.latitude, current.longitude);
    }
    _posSub = LiveLocationService.instance.stream.listen((p) {
      if (!mounted) return;
      setState(() => _here = LatLng(p.latitude, p.longitude));
    });
    unawaited(LiveLocationService.instance.start());
    AppData.instance.addListener(_onData);
  }

  @override
  void dispose() {
    _posSub?.cancel();
    AppData.instance.removeListener(_onData);
    super.dispose();
  }

  void _onData() {
    if (mounted) setState(() {});
  }

  Future<void> _addZone() async {
    final name = TextEditingController();
    final note = TextEditingController();
    const radiusOptions = [100.0, 200.0, 300.0, 500.0];
    var radiusIndex = 1;
    String? error;
    final result = await showDialog<({String name, String note, double radius})>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setLocal) => AlertDialog(
          backgroundColor: AppTheme.card,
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
                    style:
                        TextStyle(color: AppTheme.textMuted, fontSize: 11)),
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
    final current = LiveLocationService.instance.current ??
        await LiveLocationService.instance.start();
    if (!mounted) return;
    if (current == null) {
      AppToast.warning(context, 'Location unavailable, try again in a moment');
      return;
    }
    await NoSpendService.instance.addZone(
      name: result.name,
      lat: current.latitude,
      lng: current.longitude,
      radius: result.radius,
      note: result.note,
    );
    if (!mounted) return;
    setState(() {});
    AppToast.success(context, 'Spend zone added: ${result.name}');
  }

  Future<void> _removeZone(SpendZone zone) async {
    await NoSpendService.instance.removeZone(zone.id);
    if (!mounted) return;
    setState(() {});
    AppToast.info(context, 'Spend zone removed');
  }

  String _distanceLabel(SpendZone zone) {
    final here = _here;
    if (here == null) return '';
    final m = const Distance()
        .as(LengthUnit.Meter, here, LatLng(zone.lat, zone.lng))
        .toDouble();
    return m < 950
        ? '${m.toStringAsFixed(0)} m away'
        : '${(m / 1000).toStringAsFixed(1)} km away';
  }

  String _streakMessage(NoSpendStats s) {
    if (!s.hasLedger) {
      return 'Log your spending to start tracking. Any day with no expense '
          'logged counts as a no-spend day.';
    }
    if (s.hasTodaySpend) {
      return 'You\'ve logged spending today, so the streak restarts tomorrow. '
          'Best streak so far: ${s.bestStreak} '
          'day${s.bestStreak == 1 ? '' : 's'}.';
    }
    if (s.currentStreak > 0) {
      return s.bestStreak == s.currentStreak
          ? 'No spending logged today — this is your best streak yet!'
          : 'No spending logged today. Best streak: ${s.bestStreak} '
              'day${s.bestStreak == 1 ? '' : 's'}.';
    }
    return 'No no-spend days yet. Skip an expense today to start a streak.';
  }

  @override
  Widget build(BuildContext context) {
    final data = AppData.instance;
    final stats = NoSpendStats.fromTransactions(data.transactions);
    final zones = data.spendZones;
    return Scaffold(
      backgroundColor: AppTheme.bg,
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            Row(
              children: [
                IconButton(
                  onPressed: () => Navigator.pop(context),
                  icon: const Icon(Icons.arrow_back_ios_new,
                      color: AppTheme.textDark, size: 20),
                ),
                const Expanded(
                  child: Text('No-spend streaks',
                      style: TextStyle(
                          fontSize: 20,
                          fontWeight: FontWeight.bold,
                          color: AppTheme.textDark)),
                ),
                FilledButton.icon(
                  onPressed: _addZone,
                  style: FilledButton.styleFrom(
                    backgroundColor: AppTheme.primary,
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
              'Spend zones warn you when you walk into places where it\'s '
              'easy to overspend.',
              style: TextStyle(color: AppTheme.textMuted, fontSize: 11),
            ),
            const SizedBox(height: 14),
            Container(
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(
                color: AppTheme.card,
                borderRadius: BorderRadius.circular(18),
                border: Border.all(
                    color: AppTheme.savings.withValues(alpha: 0.35)),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: [
                      const Icon(Icons.local_fire_department,
                          color: AppTheme.savings, size: 34),
                      const SizedBox(width: 6),
                      Text('${stats.currentStreak}',
                          style: const TextStyle(
                              color: AppTheme.savings,
                              fontSize: 42,
                              fontWeight: FontWeight.bold,
                              height: 1)),
                      const SizedBox(width: 8),
                      Padding(
                        padding: const EdgeInsets.only(bottom: 5),
                        child: Text(
                          'day${stats.currentStreak == 1 ? '' : 's'} '
                          'no-spend streak',
                          style: const TextStyle(
                              color: AppTheme.textDark,
                              fontSize: 13,
                              fontWeight: FontWeight.w600),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  Text(_streakMessage(stats),
                      style: const TextStyle(
                          color: AppTheme.textMuted,
                          fontSize: 12,
                          height: 1.3)),
                ],
              ),
            ),
            const SizedBox(height: 10),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _stat('${stats.bestStreak}d', 'Best streak', AppTheme.accent),
                const SizedBox(width: 8),
                _stat('${stats.noSpendThisMonth}', 'No-spend days this month',
                    AppTheme.savings),
                const SizedBox(width: 8),
                _stat('\$${stats.spentToday.toStringAsFixed(2)}', 'Spent today',
                    AppTheme.warning),
              ],
            ),
            const SizedBox(height: 10),
            Container(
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
                      const Expanded(
                        child: Text('Last 14 days',
                            style: TextStyle(
                                color: AppTheme.textDark,
                                fontWeight: FontWeight.bold,
                                fontSize: 13)),
                      ),
                      Text('${stats.totalNoSpendDays} no-spend days tracked',
                          style: const TextStyle(
                              color: AppTheme.textMuted, fontSize: 10)),
                    ],
                  ),
                  const SizedBox(height: 10),
                  if (stats.days.isEmpty)
                    const Text(
                      'Your streak calendar appears once the ledger has '
                      'transactions.',
                      style: TextStyle(
                          color: AppTheme.textMuted, fontSize: 11.5),
                    )
                  else
                    Row(
                      children: [
                        for (final d in stats.days)
                          Expanded(
                            child: Column(
                              children: [
                                Container(
                                  width: 18,
                                  height: 18,
                                  decoration: BoxDecoration(
                                    shape: BoxShape.circle,
                                    color: !d.tracked
                                        ? Colors.transparent
                                        : d.noSpend
                                            ? AppTheme.savings
                                            : AppTheme.warning,
                                    border: !d.tracked
                                        ? Border.all(
                                            color: AppTheme.textMuted
                                                .withValues(alpha: 0.4))
                                        : null,
                                  ),
                                  child: d.noSpend
                                      ? const Icon(Icons.check,
                                          size: 12, color: Colors.white)
                                      : null,
                                ),
                                const SizedBox(height: 4),
                                Text('${d.day.day}',
                                    style: const TextStyle(
                                        color: AppTheme.textMuted,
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
                      _legendDot(AppTheme.savings, 'No-spend'),
                      _legendDot(AppTheme.warning, 'Spent'),
                      _legendDot(Colors.transparent, 'Before ledger'),
                    ],
                  ),
                ],
              ),
            ),
            const SizedBox(height: 10),
            Container(
              decoration: BoxDecoration(
                color: AppTheme.card,
                borderRadius: BorderRadius.circular(14),
              ),
              child: SwitchListTile(
                dense: true,
                secondary: const Icon(Icons.notifications_active_outlined,
                    color: AppTheme.warning, size: 20),
                title: const Text('Spend zone warnings',
                    style: TextStyle(
                        color: AppTheme.textDark,
                        fontSize: 13,
                        fontWeight: FontWeight.w600)),
                subtitle: const Text(
                  'Nudge me when I walk into a place where I overspend',
                  style: TextStyle(color: AppTheme.textMuted, fontSize: 10),
                ),
                value: data.spendZoneAlerts,
                activeColor: AppTheme.warning,
                onChanged: (v) async {
                  await data.setSpendZoneAlerts(v);
                  if (!v) NoSpendService.instance.resetZones();
                  if (mounted) setState(() {});
                },
              ),
            ),
            const SizedBox(height: 16),
            Row(
              children: [
                const Icon(Icons.location_on_outlined,
                    color: AppTheme.warning, size: 18),
                const SizedBox(width: 8),
                Expanded(
                  child: Text('Spend zones (${zones.length})',
                      style: const TextStyle(
                          color: AppTheme.textDark,
                          fontWeight: FontWeight.bold,
                          fontSize: 14)),
                ),
                TextButton.icon(
                  onPressed: _addZone,
                  icon: const Icon(Icons.add, size: 15,
                      color: AppTheme.warning),
                  label: const Text('Add',
                      style: TextStyle(color: AppTheme.warning, fontSize: 12)),
                ),
              ],
            ),
            const Text(
              'Pin at your current spot: a mall, a shop, a street. Walking '
              'into the radius notifies you once per visit.',
              style: TextStyle(color: AppTheme.textMuted, fontSize: 11),
            ),
            const SizedBox(height: 8),
            if (zones.isEmpty)
              const Text(
                'No spend zones yet. Add one when you\'re standing where you '
                'tend to overspend.',
                style: TextStyle(color: AppTheme.textMuted, fontSize: 12),
              )
            else
              ...zones.map(_zoneCard),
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
          color: AppTheme.card,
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
                    const TextStyle(color: AppTheme.textMuted, fontSize: 10)),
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
                ? Border.all(color: AppTheme.textMuted.withValues(alpha: 0.6))
                : null,
          ),
        ),
        const SizedBox(width: 4),
        Text(label,
            style: const TextStyle(color: AppTheme.textMuted, fontSize: 10)),
      ],
    );
  }

  Widget _zoneCard(SpendZone zone) {
    final dist = _distanceLabel(zone);
    final parts = <String>[
      '${zone.radius.toStringAsFixed(0)} m radius',
      if (dist.isNotEmpty) dist,
      if (zone.note.isNotEmpty) zone.note,
    ];
    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.all(11),
      decoration: BoxDecoration(
        color: AppTheme.card,
        borderRadius: BorderRadius.circular(13),
        border: Border.all(color: AppTheme.warning.withValues(alpha: 0.25)),
      ),
      child: Row(
        children: [
          const Icon(Icons.warning_amber_rounded,
              color: AppTheme.warning, size: 20),
          const SizedBox(width: 9),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(zone.name,
                    style: const TextStyle(
                        color: AppTheme.textDark,
                        fontWeight: FontWeight.bold,
                        fontSize: 13)),
                const SizedBox(height: 2),
                Text(parts.join(' · '),
                    style: const TextStyle(
                        color: AppTheme.textMuted, fontSize: 11)),
              ],
            ),
          ),
          IconButton(
            tooltip: 'Remove zone',
            onPressed: () => _removeZone(zone),
            icon: const Icon(Icons.delete_outline,
                color: AppTheme.textMuted, size: 18),
          ),
        ],
      ),
    );
  }
}
