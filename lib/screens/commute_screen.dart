import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:buckme_savings/theme/app_theme.dart';
import 'package:buckme_savings/data/app_data.dart';
import 'package:buckme_savings/models/commute.dart';
import 'package:buckme_savings/widgets/app_toast.dart';

String _fmt(double v) {
  if (v >= 1000) {
    return v.toStringAsFixed(0).replaceAllMapped(RegExp(r'(\d{1,3})(?=(\d{3})+(?!\d))'), (m) => '${m[1]},');
  }
  return v.toStringAsFixed(2);
}

String _hours(double minutes) {
  final h = minutes / 60;
  if (h >= 100) return '${h.toStringAsFixed(0)}h';
  if (h >= 10) return '${h.toStringAsFixed(1)}h';
  if (h >= 1) {
    final whole = h.floor();
    final rest = ((h - whole) * 60).round();
    return rest == 0 ? '${whole}h' : '${whole}h ${rest}m';
  }
  return '${h.toStringAsFixed(1)}h';
}

/// Commute cost tracker: log each trip's time and cost, then see what the
/// daily grind really costs per month and per year.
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

  @override
  void dispose() {
    _from.dispose();
    _to.dispose();
    _minutes.dispose();
    _cost.dispose();
    super.dispose();
  }

  Future<void> _log(AppData data) async {
    final from = _from.text.trim();
    final to = _to.text.trim();
    final mins = int.tryParse(_minutes.text) ?? 0;
    final amount = double.tryParse(_cost.text.replaceAll('\$', '')) ?? 0;
    if (from.isEmpty || to.isEmpty) {
      AppToast.error(context, 'Enter where you are going');
      return;
    }
    if (mins <= 0 && amount <= 0) {
      AppToast.error(context, 'Enter a travel time or a cost');
      return;
    }
    setState(() => _saving = true);
    await data.logCommuteTrip(
      from: from,
      to: to,
      minutes: mins.toDouble(),
      cost: amount,
    );
    if (!mounted) return;
    setState(() => _saving = false);
    _cost.clear();
    AppToast.success(context, 'Trip logged');
  }

  @override
  Widget build(BuildContext context) {
    final data = context.watch<AppData>();
    final trips = [...data.commuteTrips]
      ..sort((a, b) => b.count.compareTo(a.count));
    final days = data.commuteTrips.fold<int>(0, (sum, t) => sum + t.count);

    return Scaffold(
      backgroundColor: AppTheme.bg,
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
          children: [
            Row(
              children: [
                IconButton(
                  onPressed: () => Navigator.pop(context),
                  icon: const Icon(Icons.arrow_back_ios_new, color: AppTheme.textDark, size: 20),
                ),
                const SizedBox(width: 4),
                const Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text('Commute Cost', style: TextStyle(fontSize: 20, fontWeight: FontWeight.bold, color: AppTheme.textDark)),
                      const Text('What the daily grind really costs', style: TextStyle(fontSize: 12, color: AppTheme.textMuted)),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 16),

            // ---- summary ----
            Container(
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(color: AppTheme.card, borderRadius: BorderRadius.circular(14)),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text('Commute history', style: TextStyle(color: AppTheme.textDark, fontWeight: FontWeight.bold, fontSize: 15)),
                  const SizedBox(height: 12),
                  Row(
                    children: [
                      _Stat('Trips', '$days'),
                      _Stat('Money', '\$${_fmt(data.commuteTotalCost)}'),
                      _Stat('Time', _hours(data.commuteTotalMinutes)),
                    ],
                  ),
                  const SizedBox(height: 10),
                  if (days > 0)
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            '≈ \$${_fmt(days > 0 ? data.commuteTotalCost / days : 0)} per trip',
                            style: const TextStyle(color: AppTheme.textMuted, fontSize: 12),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            '≈ \$${_fmt(data.commuteTotalCost / 20)} per week',
                            textAlign: TextAlign.end,
                            style: const TextStyle(color: AppTheme.textMuted, fontSize: 12),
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
              decoration: BoxDecoration(color: AppTheme.card, borderRadius: BorderRadius.circular(14)),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text('Log a trip', style: TextStyle(color: AppTheme.textDark, fontWeight: FontWeight.bold, fontSize: 15)),
                  const SizedBox(height: 12),
                  Row(
                    children: [
                      Expanded(
                        child: TextField(
                          controller: _from,
                          style: const TextStyle(color: AppTheme.textDark),
                          decoration: _dec('From'),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: TextField(
                          controller: _to,
                          style: const TextStyle(color: AppTheme.textDark),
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
                          style: const TextStyle(color: AppTheme.textDark),
                          decoration: _dec('Minutes'),
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        flex: 3,
                        child: TextField(
                          controller: _cost,
                          keyboardType: const TextInputType.numberWithOptions(decimal: true),
                          style: const TextStyle(color: AppTheme.textDark),
                          decoration: _dec('Cost (BZ$)'),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  SizedBox(
                    width: double.infinity,
                    child: ElevatedButton(
                      onPressed: _saving ? null : () => _log(data),
                      child: _saving
                          ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
                          : const Text('Log trip'),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 18),

            // ---- trips list ----
            const Text('Saved trips',
                style: TextStyle(color: AppTheme.textDark, fontWeight: FontWeight.bold, fontSize: 15)),
            const SizedBox(height: 8),
            if (trips.isEmpty)
              Container(
                padding: const EdgeInsets.all(18),
                decoration: BoxDecoration(color: AppTheme.card, borderRadius: BorderRadius.circular(12)),
                child: const Center(
                  child: Text('No trips yet — log your first commute above',
                      style: TextStyle(color: AppTheme.textMuted, fontSize: 13)),
                ),
              )
            else
              ...trips.map((t) => _TripTile(
                    trip: t,
                    onDelete: () => data.setCommute(
                      data.commuteTrips.where((x) => x.id != t.id).toList(),
                      totalCost: data.commuteTrips
                          .where((x) => x.id != t.id)
                          .fold<double>(0.0, (s, x) => s + x.cost * x.count),
                      totalMinutes: data.commuteTrips
                          .where((x) => x.id != t.id)
                          .fold<double>(0.0, (s, x) => s + x.minutes * x.count),
                    ),
                  )),
          ],
        ),
      ),
    );
  }

  InputDecoration _dec(String label) => InputDecoration(
        labelText: label,
        labelStyle: const TextStyle(color: AppTheme.textMuted),
        filled: true,
        fillColor: AppTheme.bg,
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
          Text(value, style: const TextStyle(color: AppTheme.savings, fontSize: 18, fontWeight: FontWeight.bold)),
          Text(label, style: const TextStyle(color: AppTheme.textMuted, fontSize: 11)),
        ],
      ),
    );
  }
}

class _TripTile extends StatelessWidget {
  final CommuteTrip trip;
  final VoidCallback onDelete;
  const _TripTile({required this.trip, required this.onDelete});

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(color: AppTheme.card, borderRadius: BorderRadius.circular(12)),
      child: Row(
        children: [
          const Icon(Icons.directions_car_outlined, color: AppTheme.primary, size: 22),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('${trip.from} → ${trip.to}',
                    style: const TextStyle(color: AppTheme.textDark, fontWeight: FontWeight.w600, fontSize: 13)),
                Text(
                  '${trip.count}× · ${trip.minutes.toStringAsFixed(0)} min · '
                  '\$${trip.cost.toStringAsFixed(2)} per trip',
                  style: const TextStyle(color: AppTheme.textMuted, fontSize: 11),
                ),
              ],
            ),
          ),
          Column(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              Text('\$${trip.cost.toStringAsFixed(2)}',
                  style: const TextStyle(color: AppTheme.savings, fontSize: 13, fontWeight: FontWeight.bold)),
              IconButton(
                icon: const Icon(Icons.delete_outline, color: AppTheme.textMuted, size: 18),
                onPressed: onDelete,
              ),
            ],
          ),
        ],
      ),
    );
  }
}
