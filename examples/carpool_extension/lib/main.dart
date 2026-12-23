// Carpool, the ride radar rebuilt as an extension.
//
// This UI was formerly the app's built-in Carpool screen and now lives only
// here, in interpreted Dart, wired to the real radar through the host's
// `social` surface: rides are read with `hostCarpools`, offered with
// `hostOfferRide`, claimed with `hostClaimSeat` and released with
// `hostReleaseSeat`. What an extension posts is broadcast to friends
// exactly like the host does.
//
// Distances come from the host's `location` surface (latlong2 is not
// bridged). AppTheme is not bridged, so the app colors are inlined.

import 'package:flutter/material.dart';

import 'ext_api.dart';

void main() {}

Widget build(BuildContext context) => const CarpoolScreen();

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

class CarpoolScreen extends StatefulWidget {
  const CarpoolScreen({super.key});

  @override
  State<CarpoolScreen> createState() => _CarpoolScreenState();
}

class _CarpoolScreenState extends State<CarpoolScreen> {
  List<Map<String, dynamic>> _rides = [];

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
      setState(() => _rides = hostCarpools());
    } catch (_) {}
  }

  double? _distanceToPickup(Map<String, dynamic> r) {
    if (_hereLat == null || _hereLng == null) return null;
    final lat = (r['fromLat'] as num?)?.toDouble();
    final lng = (r['fromLng'] as num?)?.toDouble();
    if (lat == null || lng == null) return null;
    return hostDistanceMeters(
        fromLat: _hereLat!, fromLng: _hereLng!, toLat: lat, toLng: lng);
  }

  List<Map<String, dynamic>> _sorted() {
    final list = List<Map<String, dynamic>>.from(_rides);
    list.sort((a, b) {
      final da = _distanceToPickup(a);
      final db = _distanceToPickup(b);
      if (da != null && db != null) {
        final byDist = da.compareTo(db);
        if (byDist != 0) return byDist;
      } else if (da != null) {
        return -1;
      } else if (db != null) {
        return 1;
      }
      final ta = (a['departAt'] as int?) ?? (a['createdAt'] as int) + 86400000;
      final tb = (b['departAt'] as int?) ?? (b['createdAt'] as int) + 86400000;
      return ta.compareTo(tb);
    });
    return list;
  }

  Future<void> _offerRide() async {
    final from = TextEditingController();
    final to = TextEditingController();
    final seats = TextEditingController(text: '3');
    final note = TextEditingController();
    var pinPickup = true;
    var whenIndex = 0;
    String? error;
    const whenLabels = ['Now', '30m', '1h', '2h', 'Flexible'];
    const whenMinutes = [0, 30, 60, 120, -1];
    final result = await showDialog<List<Object?>>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setLocal) {
          return AlertDialog(
            backgroundColor: kCard,
            title: const Text('Offer a ride',
                style: TextStyle(fontSize: 17, fontWeight: FontWeight.bold)),
            content: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    'Post your empty seats so friends heading your way can '
                    'hop in. Rides stay on the radar for 8 hours.',
                    style: TextStyle(color: kTextMuted, fontSize: 12),
                  ),
                  const SizedBox(height: 10),
                  TextField(
                    controller: from,
                    autofocus: true,
                    textCapitalization: TextCapitalization.words,
                    decoration: const InputDecoration(
                      labelText: 'Leaving from',
                      hintText: 'e.g. Home on 5th',
                    ),
                  ),
                  TextField(
                    controller: to,
                    textCapitalization: TextCapitalization.words,
                    decoration: const InputDecoration(
                      labelText: 'Going to',
                      hintText: 'e.g. Airport',
                    ),
                  ),
                  const SizedBox(height: 6),
                  const Text('Leaving',
                      style: TextStyle(color: kTextMuted, fontSize: 11)),
                  const SizedBox(height: 4),
                  Wrap(
                    spacing: 6,
                    runSpacing: 4,
                    children: [
                      for (var i = 0; i < whenLabels.length; i++)
                        ChoiceChip(
                          label: Text(whenLabels[i],
                              style: TextStyle(
                                  fontSize: 11,
                                  color: whenIndex == i
                                      ? Colors.white
                                      : kTextDark)),
                          selected: whenIndex == i,
                          selectedColor: kAccent,
                          backgroundColor: kBg,
                          side: BorderSide.none,
                          visualDensity: VisualDensity.compact,
                          onSelected: (_) => setLocal(() => whenIndex = i),
                        ),
                    ],
                  ),
                  Row(
                    children: [
                      Expanded(
                        child: TextField(
                          controller: seats,
                          keyboardType: TextInputType.number,
                          decoration: const InputDecoration(
                            labelText: 'Seats free',
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: TextField(
                          controller: note,
                          textCapitalization: TextCapitalization.sentences,
                          decoration: const InputDecoration(
                            labelText: 'Note (optional)',
                            hintText: 'e.g. boot space',
                          ),
                        ),
                      ),
                    ],
                  ),
                  CheckboxListTile(
                    contentPadding: EdgeInsets.zero,
                    dense: true,
                    controlAffinity: ListTileControlAffinity.leading,
                    activeColor: kAccent,
                    value: pinPickup,
                    onChanged: (v) =>
                        setLocal(() => pinPickup = v ?? false),
                    title: const Text('Pin pickup at my location',
                        style: TextStyle(color: kTextDark, fontSize: 12.5)),
                  ),
                  if (error != null)
                    Padding(
                      padding: const EdgeInsets.only(top: 4),
                      child: Text(error!,
                          style:
                              const TextStyle(color: kWarning, fontSize: 12)),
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
                  final f = from.text.trim();
                  final t = to.text.trim();
                  final s = int.tryParse(seats.text.trim());
                  if (f.isEmpty) {
                    setLocal(() => error = 'Say where you are leaving from');
                    return;
                  }
                  if (t.isEmpty) {
                    setLocal(() => error = 'Say where you are going');
                    return;
                  }
                  if (s == null || s < 1 || s > 8) {
                    setLocal(() => error = 'Seats should be 1 to 8');
                    return;
                  }
                  Navigator.pop(ctx, <Object?>[
                    f,
                    t,
                    s,
                    note.text.trim(),
                    pinPickup,
                    whenMinutes[whenIndex],
                  ]);
                },
                child: const Text('Put on radar'),
              ),
            ],
          );
        },
      ),
    );
    from.dispose();
    to.dispose();
    seats.dispose();
    note.dispose();
    if (result == null || !mounted) return;
    final pinned = result[4] as bool;
    double? fromLat;
    double? fromLng;
    if (pinned) {
      try {
        final pos = await hostLocationSnapshot();
        fromLat = pos == null ? null : (pos['lat'] as num?)?.toDouble();
        fromLng = pos == null ? null : (pos['lng'] as num?)?.toDouble();
      } catch (_) {}
    }
    final departInMinutes = result[5] as int;
    final departAt = departInMinutes < 0
        ? null
        : DateTime.now().millisecondsSinceEpoch + departInMinutes * 60000;
    try {
      await hostOfferRide(
        fromLabel: result[0] as String,
        toLabel: result[1] as String,
        fromLat: fromLat,
        fromLng: fromLng,
        seats: result[2] as int,
        note: result[3] as String,
        departAt: departAt,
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
        content: Text(pinned && fromLat == null
            ? 'Ride on the radar (location unavailable, no pickup pin)'
            : 'Ride on the radar · friends can see it')));
  }

  Future<void> _claim(Map<String, dynamic> r) async {
    var ok = false;
    try {
      ok = await hostClaimSeat(r['id'] as String);
    } catch (_) {}
    if (!mounted) return;
    await _reload();
    if (ok) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text('Seat claimed with ${r['driverName']}')));
    } else {
      ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('No seats left on that ride')));
    }
  }

  Future<void> _release(Map<String, dynamic> r) async {
    try {
      await hostReleaseSeat(r['id'] as String);
    } catch (_) {}
    if (!mounted) return;
    await _reload();
    ScaffoldMessenger.of(context)
        .showSnackBar(const SnackBar(content: Text('Seat released')));
  }

  Future<void> _cancel(Map<String, dynamic> r) async {
    try {
      await hostRemoveCarpool(r['id'] as String);
    } catch (_) {}
    if (!mounted) return;
    await _reload();
    ScaffoldMessenger.of(context)
        .showSnackBar(const SnackBar(content: Text('Ride cancelled')));
  }

  @override
  Widget build(BuildContext context) {
    final rides = _sorted();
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
                  child: Text('Carpool radar',
                      style: TextStyle(
                          fontSize: 20,
                          fontWeight: FontWeight.bold,
                          color: kTextDark)),
                ),
                FilledButton.icon(
                  onPressed: _offerRide,
                  style: FilledButton.styleFrom(
                    backgroundColor: kPrimary,
                    foregroundColor: Colors.white,
                    padding: const EdgeInsets.symmetric(horizontal: 12),
                    minimumSize: const Size(0, 36),
                  ),
                  icon: const Icon(Icons.directions_car, size: 15),
                  label: const Text('Offer a ride',
                      style: TextStyle(fontSize: 12)),
                ),
              ],
            ),
            const SizedBox(height: 4),
            const Text(
              'Friends driving your way post their empty seats. See who is '
              'leaving from nearby and claim a spot. Rides leave the radar '
              'after 8 hours.',
              style: TextStyle(color: kTextMuted, fontSize: 11),
            ),
            const SizedBox(height: 14),
            if (rides.isEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 24),
                child: Column(
                  children: [
                    const Icon(Icons.directions_car_outlined,
                        color: kTextMuted, size: 36),
                    const SizedBox(height: 8),
                    const Text(
                      'No rides on the radar yet. Driving somewhere? Offer '
                      'your empty seats.',
                      textAlign: TextAlign.center,
                      style: TextStyle(color: kTextMuted, fontSize: 12),
                    ),
                    const SizedBox(height: 12),
                    OutlinedButton.icon(
                      onPressed: _offerRide,
                      icon: const Icon(Icons.directions_car, size: 15),
                      label: const Text('Offer a ride'),
                    ),
                  ],
                ),
              )
            else
              ...rides.map(_rideCard),
          ],
        ),
      ),
    );
  }

  Widget _rideCard(Map<String, dynamic> r) {
    final mine = r['mine'] == true;
    final rider = r['rider'] == true;
    final dist = _distanceToPickup(r);
    final distLabel = dist == null
        ? ''
        : dist < 950
            ? '${dist.toStringAsFixed(0)} m from you'
            : '${(dist / 1000).toStringAsFixed(1)} km from you';
    final riders = (r['riders'] as List?) ?? const [];
    final riderNames = [
      for (final x in riders)
        (x as Map<String, dynamic>)['peerId'] == r['driverPeer']
            ? 'You'
            : (x['name'] as String? ?? 'Friend'),
    ];
    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: kCard,
        borderRadius: BorderRadius.circular(14),
        border: rider
            ? Border.all(color: kSavings.withValues(alpha: 0.5))
            : mine
                ? Border.all(color: kAccent.withValues(alpha: 0.5))
                : null,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              CircleAvatar(
                radius: 15,
                backgroundColor:
                    (mine ? kAccent : kPrimary).withValues(alpha: 0.25),
                child: Icon(Icons.directions_car,
                    color: mine ? kAccent : kPrimary, size: 16),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(mine ? 'Your ride' : (r['driverName'] as String? ?? ''),
                    style: const TextStyle(
                        color: kTextDark,
                        fontWeight: FontWeight.bold,
                        fontSize: 13.5)),
              ),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                decoration: BoxDecoration(
                  color: kSavings.withValues(alpha: 0.14),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Text(r['departLabel'] as String? ?? '',
                    style: const TextStyle(
                        color: kSavings,
                        fontSize: 10,
                        fontWeight: FontWeight.bold)),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Icon(Icons.trip_origin, color: kSavings, size: 12),
              const SizedBox(width: 5),
              Expanded(
                child: Text(r['fromLabel'] as String? ?? '',
                    style: const TextStyle(color: kTextDark, fontSize: 12.5)),
              ),
              const Padding(
                padding: EdgeInsets.symmetric(horizontal: 4),
                child: Icon(Icons.arrow_forward,
                    color: kTextMuted, size: 12),
              ),
              Expanded(
                child: Text(r['toLabel'] as String? ?? '',
                    style: const TextStyle(color: kTextDark, fontSize: 12.5)),
              ),
            ],
          ),
          const SizedBox(height: 5),
          Text(
            '${r['seatsLeft']} of ${r['seats']} seat${r['seats'] == 1 ? '' : 's'} free'
            '${(r['taken'] as int? ?? 0) > 0 ? ' · Riding: ${riderNames.join(', ')}' : ''}'
            '${distLabel.isEmpty ? '' : ' · $distLabel'}'
            ' · ${r['leftLabel']}',
            style: const TextStyle(color: kTextMuted, fontSize: 11),
          ),
          if ((r['note'] as String? ?? '').isNotEmpty) ...[
            const SizedBox(height: 4),
            Text(r['note'] as String,
                style: const TextStyle(
                    color: kTextDark, fontSize: 12.5, height: 1.3)),
          ],
          const SizedBox(height: 8),
          Wrap(
            spacing: 6,
            runSpacing: 4,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              if (mine)
                _chip('Cancel ride', Icons.delete_outline, kWarning,
                    () => _cancel(r)),
              if (!mine && rider)
                _chip('Leave seat', Icons.event_seat, kWarning,
                    () => _release(r)),
              if (!mine && !rider && r['isFull'] != true)
                _chip('Claim seat', Icons.event_seat, kSavings,
                    () => _claim(r)),
              if (!mine && !rider && r['isFull'] == true)
                const Padding(
                  padding: EdgeInsets.symmetric(vertical: 6),
                  child: Text('Full',
                      style: TextStyle(
                          color: kTextMuted,
                          fontSize: 11,
                          fontWeight: FontWeight.bold)),
                ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _chip(
      String label, IconData icon, Color color, VoidCallback onTap) {
    return ActionChip(
      avatar: Icon(icon, color: color, size: 13),
      label: Text(label, style: const TextStyle(fontSize: 10)),
      backgroundColor: color.withValues(alpha: 0.10),
      side: BorderSide.none,
      visualDensity: VisualDensity.compact,
      onPressed: onTap,
    );
  }
}
