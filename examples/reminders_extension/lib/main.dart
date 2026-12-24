// Bus Reminders, rebuilt as an extension.
//
// This UI was formerly the app's built-in Reminders screen and now lives
// only here, in interpreted Dart, wired to the real reminder store and
// notification scheduler through the host's `reminders` surface: the list
// via `hostBusReminders`, and cancelling one or all with
// `hostCancelBusReminder` / `hostCancelAllBusReminders`. Reminders are still
// created when you tap Remind me on a bus.
//
// AppTheme is not bridged, so the app colors are inlined as constants.

import 'package:flutter/material.dart';

import 'ext_api.dart';

void main() {}

Widget build(BuildContext context) => const RemindersScreen();

// The app's theme colors (lib/theme/app_theme.dart), inlined. AppTheme is
// not available to extensions.
const Color kPrimary = Color(0xFF9333EA);
const Color kBg = Color(0xFF000000);
const Color kCard = Color(0xFF1A1025);
const Color kTextDark = Color(0xFFF2F2F7);
const Color kTextMuted = Color(0xFF98989D);
const Color kSavings = Color(0xFF34C759);
const Color kWarning = Color(0xFFFF9500);
const Color kLocked = Color(0xFF3A3A3C);

const List<String> _months = [
  'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun',
  'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec',
];
const List<String> _weekdays = [
  'Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'
];

String _dateLabel(int ms) {
  final value = DateTime.fromMillisecondsSinceEpoch(ms);
  final h = value.hour.toString().padLeft(2, '0');
  final m = value.minute.toString().padLeft(2, '0');
  return '${_weekdays[value.weekday - 1]}, ${value.day} ${_months[value.month - 1]} · $h:$m';
}

class RemindersScreen extends StatefulWidget {
  const RemindersScreen({super.key});

  @override
  State<RemindersScreen> createState() => _RemindersScreenState();
}

class _RemindersScreenState extends State<RemindersScreen> {
  List<Map<String, dynamic>> _items = [];
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    List<Map<String, dynamic>> items = [];
    try {
      items = await hostBusReminders();
    } catch (_) {}
    if (!mounted) return;
    setState(() {
      _items = items;
      _loading = false;
    });
  }

  Future<void> _cancel(Map<String, dynamic> item) async {
    try {
      await hostCancelBusReminder(item['id'] as int);
    } catch (_) {}
    if (!mounted) return;
    _toast('Reminder for ${item['stopName']} cancelled');
    _load();
  }

  Future<void> _clearAll() async {
    try {
      await hostCancelAllBusReminders();
    } catch (_) {}
    if (!mounted) return;
    _toast('All bus reminders cancelled');
    _load();
  }

  void _toast(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(message)));
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: kBg,
      body: SafeArea(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _header(),
            Expanded(
              child: _loading
                  ? const Center(
                      child: CircularProgressIndicator(color: kPrimary))
                  : _items.isEmpty
                      ? _empty()
                      : RefreshIndicator(
                          color: kPrimary,
                          backgroundColor: kCard,
                          onRefresh: _load,
                          child: ListView.builder(
                            padding:
                                const EdgeInsets.fromLTRB(16, 8, 16, 28),
                            itemCount: _items.length,
                            itemBuilder: (context, index) =>
                                _card(_items[index]),
                          ),
                        ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _header() {
    return Container(
      padding: const EdgeInsets.fromLTRB(4, 6, 12, 12),
      decoration: const BoxDecoration(
        color: kBg,
        border: Border(bottom: BorderSide(color: Color(0x14FFFFFF))),
      ),
      child: Row(
        children: [
          IconButton(
            onPressed: () => Navigator.pop(context),
            tooltip: 'Back',
            icon: const Icon(Icons.arrow_back_ios_new,
                color: kTextDark, size: 20),
          ),
          const SizedBox(width: 2),
          const Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('Bus Reminders',
                    style: TextStyle(
                        fontSize: 20,
                        fontWeight: FontWeight.bold,
                        color: kTextDark)),
                Text('Upcoming departures near you',
                    style: TextStyle(fontSize: 12, color: kTextMuted)),
              ],
            ),
          ),
          if (_items.isNotEmpty)
            TextButton(
              onPressed: _clearAll,
              child: const Text('Clear all',
                  style: TextStyle(color: kWarning, fontSize: 13)),
            ),
        ],
      ),
    );
  }

  Widget _empty() {
    return ListView(
      padding: const EdgeInsets.symmetric(horizontal: 32, vertical: 80),
      children: const [
        Icon(Icons.alarm_off, size: 60, color: Color(0x42FFFFFF)),
        SizedBox(height: 16),
        Text(
          'No bus reminders',
          textAlign: TextAlign.center,
          style: TextStyle(
              color: kTextDark, fontSize: 17, fontWeight: FontWeight.w600),
        ),
        SizedBox(height: 8),
        Text(
          'Open a bus, pick the stop near you and tap Remind me. It will show up here.',
          textAlign: TextAlign.center,
          style: TextStyle(color: kTextMuted, fontSize: 13, height: 1.5),
        ),
      ],
    );
  }

  Widget _card(Map<String, dynamic> item) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: InkWell(
        borderRadius: BorderRadius.circular(16),
        onTap: () => _details(item),
        child: Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: kCard,
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: kSavings.withValues(alpha: 0.22)),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Container(
                    width: 38,
                    height: 38,
                    decoration: BoxDecoration(
                      color: kSavings.withValues(alpha: 0.14),
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: const Icon(Icons.directions_bus,
                        color: kSavings, size: 20),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          item['company'] as String? ?? '',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                              color: kTextDark,
                              fontSize: 14,
                              fontWeight: FontWeight.bold),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          item['route'] as String? ?? '',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                              color: kTextMuted, fontSize: 11),
                        ),
                      ],
                    ),
                  ),
                  TextButton(
                    onPressed: () => _cancel(item),
                    child: const Text('Cancel',
                        style: TextStyle(color: kWarning, fontSize: 12)),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              Row(
                children: [
                  const Icon(Icons.place_outlined, color: kPrimary, size: 15),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      '${item['stopName']} · ${item['distanceLabel']}',
                      style:
                          const TextStyle(color: kTextDark, fontSize: 12),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              Row(
                children: [
                  _chip(Icons.schedule,
                      'Departs ${item['timeLabel']}', kPrimary),
                  const SizedBox(width: 8),
                  _chip(Icons.notifications_active,
                      'Notify ${item['notifyLabel']}', kSavings),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _chip(IconData icon, String label, Color color) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, color: color, size: 13),
          const SizedBox(width: 5),
          Text(label,
              style: TextStyle(
                  color: color, fontSize: 11, fontWeight: FontWeight.w600)),
        ],
      ),
    );
  }

  void _details(Map<String, dynamic> item) {
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (sheetCtx) {
        final destination = item['destination'] as String?;
        return Container(
          decoration: const BoxDecoration(
            color: kBg,
            borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
          ),
          padding: const EdgeInsets.fromLTRB(20, 12, 20, 28),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Center(
                child: Container(
                  width: 40,
                  height: 4,
                  decoration: BoxDecoration(
                      color: kLocked, borderRadius: BorderRadius.circular(2)),
                ),
              ),
              const SizedBox(height: 16),
              Row(
                children: [
                  Container(
                    width: 42,
                    height: 42,
                    decoration: BoxDecoration(
                      color: kSavings.withValues(alpha: 0.14),
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: const Icon(Icons.alarm, color: kSavings, size: 22),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Text(
                      '${item['company']} · ${item['timeLabel']}',
                      style: const TextStyle(
                          color: kTextDark,
                          fontSize: 17,
                          fontWeight: FontWeight.bold),
                    ),
                  ),
                  IconButton(
                    onPressed: () => Navigator.pop(sheetCtx),
                    icon: const Icon(Icons.close, color: kTextMuted),
                  ),
                ],
              ),
              const SizedBox(height: 16),
              _detailRow(Icons.route, 'Route', item['route'] as String? ?? ''),
              _detailRow(Icons.place_outlined, 'Boarding stop',
                  item['stopName'] as String? ?? ''),
              _detailRow(Icons.near_me, 'Distance',
                  item['distanceLabel'] as String? ?? ''),
              if (destination != null && destination.isNotEmpty)
                _detailRow(Icons.flag_outlined, 'Destination', destination),
              _detailRow(Icons.schedule, 'Bus departs',
                  _dateLabel(item['departureAt'] as int? ?? 0)),
              _detailRow(Icons.notifications_active, 'Reminder at',
                  _dateLabel(item['notifyAt'] as int? ?? 0)),
              _detailRow(Icons.info_outline, 'Time',
                  item['departureTime'] as String? ?? ''),
              const SizedBox(height: 18),
              SizedBox(
                width: double.infinity,
                child: ElevatedButton.icon(
                  onPressed: () {
                    Navigator.pop(sheetCtx);
                    _cancel(item);
                  },
                  icon: const Icon(Icons.alarm_off, size: 19),
                  label: const Text('Cancel reminder'),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: kWarning.withValues(alpha: 0.16),
                    foregroundColor: kWarning,
                    padding: const EdgeInsets.symmetric(vertical: 13),
                    shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12)),
                  ),
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _detailRow(IconData icon, String label, String value) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Row(
        children: [
          Icon(icon, color: kTextMuted, size: 17),
          const SizedBox(width: 12),
          SizedBox(
            width: 110,
            child: Text(label,
                style: const TextStyle(color: kTextMuted, fontSize: 12)),
          ),
          Expanded(
            child: Text(
              value,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                  color: kTextDark,
                  fontSize: 13,
                  fontWeight: FontWeight.w500),
            ),
          ),
        ],
      ),
    );
  }
}
