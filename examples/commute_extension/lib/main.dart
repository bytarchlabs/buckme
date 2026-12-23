// Commute cost tracker, rebuilt as an extension.
//
// This UI was formerly the app's built-in Commute screen and now lives
// only here, in interpreted Dart, wired to the real commute store through
// the host's `transactions` surface: trips and totals are read with
// `hostCommute`, a trip is logged with `hostLogCommuteTrip` (the cost is
// written as a normal expense transaction, exactly like the app did) and a
// saved trip is deleted with `hostRemoveCommuteTrip`.
//
// AppTheme is not bridged, so the app colors are inlined as constants.

import 'package:flutter/material.dart';

import 'ext_api.dart';

void main() {}

Widget build(BuildContext context) => const CommuteScreen();

// The app's theme colors (lib/theme/app_theme.dart), inlined. AppTheme is
// not available to extensions.
const Color kPrimary = Color(0xFF9333EA);
const Color kBg = Color(0xFF000000);
const Color kCard = Color(0xFF1A1025);
const Color kTextDark = Color(0xFFF2F2F7);
const Color kTextMuted = Color(0xFF98989D);
const Color kSavings = Color(0xFF34C759);

String _fmt(num v) {
  if (v >= 1000) {
    return v.toStringAsFixed(0).replaceAllMapped(
        RegExp(r'(\d{1,3})(?=(\d{3})+(?!\d))'), (m) => '${m[1]},');
  }
  return v.toStringAsFixed(2);
}

String _hours(num minutesValue) {
  final h = minutesValue / 60;
  if (h >= 100) return '${h.toStringAsFixed(0)}h';
  if (h >= 10) return '${h.toStringAsFixed(1)}h';
  if (h >= 1) {
    final whole = h.floor();
    final rest = ((h - whole) * 60).round();
    return rest == 0 ? '${whole}h' : '${whole}h ${rest}m';
  }
  return '${h.toStringAsFixed(1)}h';
}

class CommuteScreen extends StatefulWidget {
  const CommuteScreen({super.key});

  @override
  State<CommuteScreen> createState() => _CommuteScreenState();
}

class _CommuteScreenState extends State<CommuteScreen> {
  final _from = TextEditingController();
  final _to = TextEditingController();
  final _minutes = TextEditingController(text: '45');
  final _cost = TextEditingController();
  bool _saving = false;
  Map<String, dynamic> _summary = const {'trips': [], 'totalCost': 0.0, 'totalMinutes': 0.0};

  @override
  void initState() {
    super.initState();
    _reload();
  }

  @override
  void dispose() {
    _from.dispose();
    _to.dispose();
    _minutes.dispose();
    _cost.dispose();
    super.dispose();
  }

  void _reload() {
    try {
      setState(() => _summary = hostCommute());
    } catch (_) {}
  }

  List<Map<String, dynamic>> get _trips =>
      (_summary['trips'] as List?)?.cast<Map<String, dynamic>>() ?? const [];

  num get _totalCost => _summary['totalCost'] as num? ?? 0;
  num get _totalMinutes => _summary['totalMinutes'] as num? ?? 0;

  void _toast(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _log() async {
    final from = _from.text.trim();
    final to = _to.text.trim();
    final mins = int.tryParse(_minutes.text) ?? 0;
    final amount = double.tryParse(_cost.text.replaceAll('\$', '')) ?? 0;
    if (from.isEmpty || to.isEmpty) {
      _toast('Enter where you are going');
      return;
    }
    if (mins <= 0 && amount <= 0) {
      _toast('Enter a travel time or a cost');
      return;
    }
    setState(() => _saving = true);
    try {
      _summary = await hostLogCommuteTrip(
        from: from,
        to: to,
        minutes: mins.toDouble(),
        cost: amount,
      );
    } catch (e) {
      setState(() => _saving = false);
      _toast(e.toString().replaceFirst('Exception: ', ''));
      return;
    }
    if (!mounted) return;
    setState(() => _saving = false);
    _cost.clear();
    setState(() {});
    _toast('Trip logged');
  }

  Future<void> _deleteTrip(Map<String, dynamic> trip) async {
    try {
      _summary = await hostRemoveCommuteTrip(trip['id'] as String);
    } catch (e) {
      _toast(e.toString().replaceFirst('Exception: ', ''));
      return;
    }
    setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final trips = [..._trips]
      ..sort((a, b) => (b['count'] as num).compareTo(a['count'] as num));
    final days =
        _trips.fold<int>(0, (sum, t) => sum + (t['count'] as num).toInt());

    return Scaffold(
      backgroundColor: kBg,
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
          children: [
            Row(
              children: [
                IconButton(
                  onPressed: () => Navigator.pop(context),
                  icon: const Icon(Icons.arrow_back_ios_new,
                      color: kTextDark, size: 20),
                ),
                const SizedBox(width: 4),
                const Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('Commute Cost',
                          style: TextStyle(
                              fontSize: 20,
                              fontWeight: FontWeight.bold,
                              color: kTextDark)),
                      Text('What the daily grind really costs',
                          style: TextStyle(
                              fontSize: 12, color: kTextMuted)),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 16),

            // ---- summary ----
            Container(
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(
                  color: kCard, borderRadius: BorderRadius.circular(14)),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text('Commute history',
                      style: TextStyle(
                          color: kTextDark,
                          fontWeight: FontWeight.bold,
                          fontSize: 15)),
                  const SizedBox(height: 12),
                  Row(
                    children: [
                      _Stat('Trips', '$days'),
                      _Stat('Money', '\$${_fmt(_totalCost)}'),
                      _Stat('Time', _hours(_totalMinutes)),
                    ],
                  ),
                  const SizedBox(height: 10),
                  if (days > 0)
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            '≈ \$${_fmt(_totalCost / days)} per trip',
                            style: const TextStyle(
                                color: kTextMuted, fontSize: 12),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            '≈ \$${_fmt(_totalCost / 20)} per week',
                            textAlign: TextAlign.end,
                            style: const TextStyle(
                                color: kTextMuted, fontSize: 12),
                          ),
                        ),
                      ],
                    ),
                ],
              ),
            ),
            const SizedBox(height: 14),

            // ---- log a trip ----
            Container(
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(
                  color: kCard, borderRadius: BorderRadius.circular(14)),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text('Log a trip',
                      style: TextStyle(
                          color: kTextDark,
                          fontWeight: FontWeight.bold,
                          fontSize: 15)),
                  const SizedBox(height: 12),
                  Row(
                    children: [
                      Expanded(
                        child: TextField(
                          controller: _from,
                          style: const TextStyle(color: kTextDark),
                          decoration: _dec('From'),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: TextField(
                          controller: _to,
                          style: const TextStyle(color: kTextDark),
                          decoration: _dec('To'),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      Expanded(
                        flex: 2,
                        child: TextField(
                          controller: _minutes,
                          keyboardType: TextInputType.number,
                          style: const TextStyle(color: kTextDark),
                          decoration: _dec('Minutes'),
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        flex: 3,
                        child: TextField(
                          controller: _cost,
                          keyboardType:
                              const TextInputType.numberWithOptions(
                                  decimal: true),
                          style: const TextStyle(color: kTextDark),
                          decoration: _dec('Cost (BZ\$)'),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  SizedBox(
                    width: double.infinity,
                    child: ElevatedButton(
                      onPressed: _saving ? null : _log,
                      child: _saving
                          ? const SizedBox(
                              width: 18,
                              height: 18,
                              child: CircularProgressIndicator(
                                  strokeWidth: 2))
                          : const Text('Log trip'),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 18),

            // ---- trips list ----
            const Text('Saved trips',
                style: TextStyle(
                    color: kTextDark,
                    fontWeight: FontWeight.bold,
                    fontSize: 15)),
            const SizedBox(height: 8),
            if (trips.isEmpty)
              Container(
                padding: const EdgeInsets.all(18),
                decoration: BoxDecoration(
                    color: kCard,
                    borderRadius: BorderRadius.circular(12)),
                child: const Center(
                  child: Text(
                      'No trips yet — log your first commute above',
                      style: TextStyle(
                          color: kTextMuted, fontSize: 13)),
                ),
              )
            else
              ...trips.map(_tripTile),
          ],
        ),
      ),
    );
  }

  Widget _tripTile(Map<String, dynamic> trip) {
    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
          color: kCard, borderRadius: BorderRadius.circular(12)),
      child: Row(
        children: [
          const Icon(Icons.directions_car_outlined,
              color: kPrimary, size: 22),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('${trip['from']} → ${trip['to']}',
                    style: const TextStyle(
                        color: kTextDark,
                        fontWeight: FontWeight.w600,
                        fontSize: 13)),
                Text(
                    "${trip['count']}× · ${(trip['minutes'] as num).toStringAsFixed(0)} min · "
                    '\$${(trip['cost'] as num).toStringAsFixed(2)} per trip',
                    style: const TextStyle(
                        color: kTextMuted, fontSize: 11)),
              ],
            ),
          ),
          Column(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              Text('\$${(trip['cost'] as num).toStringAsFixed(2)}',
                  style: const TextStyle(
                      color: kSavings,
                      fontSize: 13,
                      fontWeight: FontWeight.bold)),
              IconButton(
                icon: const Icon(Icons.delete_outline,
                    color: kTextMuted, size: 18),
                onPressed: () => _deleteTrip(trip),
              ),
            ],
          ),
        ],
      ),
    );
  }

  InputDecoration _dec(String label) => InputDecoration(
        labelText: label,
        labelStyle: const TextStyle(color: kTextMuted),
        filled: true,
        fillColor: kBg,
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(10),
          borderSide: const BorderSide(color: Color(0x22FFFFFF)),
        ),
      );
}

class _Stat extends StatelessWidget {
  final String label;
  final String value;
  const _Stat(this.label, this.value);

  @override
  Widget build(BuildContext context) {
    return Expanded(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(value,
              style: const TextStyle(
                  color: kSavings,
                  fontSize: 18,
                  fontWeight: FontWeight.bold)),
          Text(label,
              style: const TextStyle(color: kTextMuted, fontSize: 11)),
        ],
      ),
    );
  }
}
