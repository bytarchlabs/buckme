import 'dart:async';

import 'package:flutter/material.dart';
import 'package:geolocator/geolocator.dart';
import 'package:latlong2/latlong.dart';

import 'package:buckme_savings/data/app_data.dart';
import 'package:buckme_savings/models/carpool.dart';
import 'package:buckme_savings/services/friend_service.dart';
import 'package:buckme_savings/services/live_location_service.dart';
import 'package:buckme_savings/theme/app_theme.dart';
import 'package:buckme_savings/widgets/app_toast.dart';

/// Carpool radar: friends driving somewhere offer their empty seats; friends
/// heading the same way see who's leaving nearby and claim a seat.
class CarpoolScreen extends StatefulWidget {
  const CarpoolScreen({super.key});

  @override
  State<CarpoolScreen> createState() => _CarpoolScreenState();
}

class _CarpoolScreenState extends State<CarpoolScreen> {
  List<CarpoolRide> _rides = [];
  Position? _pos;
  StreamSubscription<List<CarpoolRide>>? _sub;
  StreamSubscription<Position>? _posSub;

  @override
  void initState() {
    super.initState();
    _rides = FriendService.instance.carpoolsNow;
    _pos = LiveLocationService.instance.current;
    _sub = FriendService.instance.carpoolUpdates.listen((list) {
      if (mounted) setState(() => _rides = list);
    });
    _posSub = LiveLocationService.instance.stream.listen((p) {
      if (mounted) setState(() => _pos = p);
    });
    unawaited(LiveLocationService.instance.start());
  }

  @override
  void dispose() {
    _sub?.cancel();
    _posSub?.cancel();
    super.dispose();
  }

  String get _myPeer =>
      FriendService.instance.peerId ?? AppData.instance.peerId;

  double? _distanceToPickup(CarpoolRide r) {
    final p = _pos;
    if (p == null || !r.hasFromPin) return null;
    return const Distance()
        .as(LengthUnit.Meter, LatLng(p.latitude, p.longitude),
            LatLng(r.fromLat!, r.fromLng!))
        .toDouble();
  }

  Future<void> _offerRide() async {
    final from = TextEditingController();
    final to = TextEditingController();
    final seats = TextEditingController(text: '3');
    final note = TextEditingController();
    var pinPickup = true;
    var whenIndex = 0;
    String? error;
    final whenOptions = <({String label, int? minutes})>[
      (label: 'Now', minutes: 0),
      (label: '30m', minutes: 30),
      (label: '1h', minutes: 60),
      (label: '2h', minutes: 120),
      (label: 'Flexible', minutes: null),
    ];
    final result = await showDialog<
        ({
          String from,
          String to,
          int seats,
          String note,
          bool pin,
          int? departInMinutes
        })>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setLocal) {
          return AlertDialog(
            backgroundColor: AppTheme.card,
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
                    style: TextStyle(color: AppTheme.textMuted, fontSize: 12),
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
                      style: TextStyle(
                          color: AppTheme.textMuted, fontSize: 11)),
                  const SizedBox(height: 4),
                  Wrap(
                    spacing: 6,
                    runSpacing: 4,
                    children: [
                      for (var i = 0; i < whenOptions.length; i++)
                        ChoiceChip(
                          label: Text(whenOptions[i].label,
                              style: TextStyle(
                                  fontSize: 11,
                                  color: whenIndex == i
                                      ? Colors.white
                                      : AppTheme.textDark)),
                          selected: whenIndex == i,
                          selectedColor: AppTheme.accent,
                          backgroundColor: AppTheme.bg,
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
                    activeColor: AppTheme.accent,
                    value: pinPickup,
                    onChanged: (v) =>
                        setLocal(() => pinPickup = v ?? false),
                    title: const Text('Pin pickup at my location',
                        style: TextStyle(
                            color: AppTheme.textDark, fontSize: 12.5)),
                  ),
                  if (error != null)
                    Padding(
                      padding: const EdgeInsets.only(top: 4),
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
                  Navigator.pop(ctx, (
                    from: f,
                    to: t,
                    seats: s,
                    note: note.text.trim(),
                    pin: pinPickup,
                    departInMinutes: whenOptions[whenIndex].minutes,
                  ));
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
    double? fromLat;
    double? fromLng;
    if (result.pin) {
      final pos = LiveLocationService.instance.current ??
          await LiveLocationService.instance.start();
      fromLat = pos?.latitude;
      fromLng = pos?.longitude;
    }
    final now = DateTime.now().millisecondsSinceEpoch;
    final departAt = result.departInMinutes == null
        ? null
        : now + result.departInMinutes! * 60000;
    await FriendService.instance.offerRide(
      fromLabel: result.from,
      fromLat: fromLat,
      fromLng: fromLng,
      toLabel: result.to,
      departAt: departAt,
      seats: result.seats,
      note: result.note,
    );
    if (!mounted) return;
    setState(() => _rides = FriendService.instance.carpoolsNow);
    AppToast.success(
        context,
        result.pin && fromLat == null
            ? 'Ride on the radar (location unavailable, no pickup pin)'
            : 'Ride on the radar · friends can see it');
  }

  Future<void> _claim(CarpoolRide r) async {
    final ok = await FriendService.instance.claimSeat(r.id);
    if (!mounted) return;
    setState(() => _rides = FriendService.instance.carpoolsNow);
    if (ok) {
      AppToast.success(context, 'Seat claimed with ${r.driverName}');
    } else {
      AppToast.warning(context, 'No seats left on that ride');
    }
  }

  Future<void> _release(CarpoolRide r) async {
    await FriendService.instance.releaseSeat(r.id);
    if (!mounted) return;
    setState(() => _rides = FriendService.instance.carpoolsNow);
    AppToast.info(context, 'Seat released');
  }

  Future<void> _cancel(CarpoolRide r) async {
    await FriendService.instance.removeCarpool(r.id);
    if (!mounted) return;
    setState(() => _rides = FriendService.instance.carpoolsNow);
    AppToast.info(context, 'Ride cancelled');
  }

  Future<void> _hide(CarpoolRide r) async {
    await FriendService.instance.dismissCarpool(r.id);
    if (!mounted) return;
    setState(() => _rides = FriendService.instance.carpoolsNow);
    AppToast.info(context, 'Ride hidden on this phone');
  }

  List<CarpoolRide> _sorted() {
    final list = List<CarpoolRide>.from(_rides);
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
      final ta = a.departAt ?? (a.createdAt + 86400000);
      final tb = b.departAt ?? (b.createdAt + 86400000);
      return ta.compareTo(tb);
    });
    return list;
  }

  @override
  Widget build(BuildContext context) {
    final rides = _sorted();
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
                  child: Text('Carpool radar',
                      style: TextStyle(
                          fontSize: 20,
                          fontWeight: FontWeight.bold,
                          color: AppTheme.textDark)),
                ),
                FilledButton.icon(
                  onPressed: _offerRide,
                  style: FilledButton.styleFrom(
                    backgroundColor: AppTheme.primary,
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
              style: TextStyle(color: AppTheme.textMuted, fontSize: 11),
            ),
            const SizedBox(height: 14),
            if (rides.isEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 24),
                child: Column(
                  children: [
                    const Icon(Icons.directions_car_outlined,
                        color: AppTheme.textMuted, size: 36),
                    const SizedBox(height: 8),
                    const Text(
                      'No rides on the radar yet. Driving somewhere? Offer '
                      'your empty seats.',
                      textAlign: TextAlign.center,
                      style: TextStyle(color: AppTheme.textMuted, fontSize: 12),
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

  Widget _rideCard(CarpoolRide r) {
    final mine = r.driverPeer == _myPeer;
    final rider = r.hasRider(_myPeer);
    final dist = _distanceToPickup(r);
    final distLabel = dist == null
        ? ''
        : dist < 950
            ? '${dist.toStringAsFixed(0)} m from you'
            : '${(dist / 1000).toStringAsFixed(1)} km from you';
    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: AppTheme.card,
        borderRadius: BorderRadius.circular(14),
        border: rider
            ? Border.all(color: AppTheme.savings.withValues(alpha: 0.5))
            : mine
                ? Border.all(color: AppTheme.accent.withValues(alpha: 0.5))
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
                    (mine ? AppTheme.accent : AppTheme.primary)
                        .withValues(alpha: 0.25),
                child: Icon(Icons.directions_car,
                    color: mine ? AppTheme.accent : AppTheme.primary, size: 16),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(mine ? 'Your ride' : r.driverName,
                    style: const TextStyle(
                        color: AppTheme.textDark,
                        fontWeight: FontWeight.bold,
                        fontSize: 13.5)),
              ),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                decoration: BoxDecoration(
                  color: AppTheme.savings.withValues(alpha: 0.14),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Text(r.departLabel,
                    style: const TextStyle(
                        color: AppTheme.savings,
                        fontSize: 10,
                        fontWeight: FontWeight.bold)),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Icon(Icons.trip_origin,
                  color: AppTheme.savings, size: 12),
              const SizedBox(width: 5),
              Expanded(
                child: Text(r.fromLabel,
                    style: const TextStyle(
                        color: AppTheme.textDark, fontSize: 12.5)),
              ),
              const Padding(
                padding: EdgeInsets.symmetric(horizontal: 4),
                child: Icon(Icons.arrow_forward,
                    color: AppTheme.textMuted, size: 12),
              ),
              Expanded(
                child: Text(r.toLabel,
                    style: const TextStyle(
                        color: AppTheme.textDark, fontSize: 12.5)),
              ),
            ],
          ),
          const SizedBox(height: 5),
          Text(
            '${r.seatsLeft} of ${r.seats} seat${r.seats == 1 ? '' : 's'} free'
            '${r.taken > 0 ? ' · Riding: ${r.riders.map((x) => x.peerId == _myPeer ? 'You' : x.name).join(', ')}' : ''}'
            '${distLabel.isEmpty ? '' : ' · $distLabel'}'
            ' · ${r.leftLabel}',
            style: const TextStyle(color: AppTheme.textMuted, fontSize: 11),
          ),
          if (r.note.isNotEmpty) ...[
            const SizedBox(height: 4),
            Text(r.note,
                style: const TextStyle(
                    color: AppTheme.textDark, fontSize: 12.5, height: 1.3)),
          ],
          const SizedBox(height: 8),
          Wrap(
            spacing: 6,
            runSpacing: 4,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              if (mine)
                _chip('Cancel ride', Icons.delete_outline, AppTheme.warning,
                    () => _cancel(r)),
              if (!mine && rider)
                _chip('Leave seat', Icons.event_seat, AppTheme.warning,
                    () => _release(r)),
              if (!mine && !rider && !r.isFull)
                _chip('Claim seat', Icons.event_seat, AppTheme.savings,
                    () => _claim(r)),
              if (!mine && !rider && r.isFull)
                const Padding(
                  padding: EdgeInsets.symmetric(vertical: 6),
                  child: Text('Full',
                      style: TextStyle(
                          color: AppTheme.textMuted,
                          fontSize: 11,
                          fontWeight: FontWeight.bold)),
                ),
              if (!mine)
                _chip('Hide', Icons.visibility_off, AppTheme.textMuted,
                    () => _hide(r)),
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
