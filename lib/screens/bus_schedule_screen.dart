import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:buckme_savings/theme/app_theme.dart';
import 'package:buckme_savings/widgets/app_toast.dart';
import 'package:buckme_savings/models/bus_route.dart';
import 'package:buckme_savings/services/bus_schedule_service.dart';

class BusScheduleScreen extends StatefulWidget {
  const BusScheduleScreen({super.key});

  @override
  State<BusScheduleScreen> createState() => _BusScheduleScreenState();
}

class _BusScheduleScreenState extends State<BusScheduleScreen> {
  final BusScheduleService _service = BusScheduleService();

  bool _loading = true;
  bool _offline = false;
  List<String> _locations = [];
  List<String> _companies = [];
  List<BusRoute> _popular = [];

  String? _from;
  String? _to;
  String? _company;
  TimeOfDay? _depTime;

  bool _searching = false;
  bool _hasSearched = false;
  bool _resultOffline = false;
  String? _error;
  String _resultTitle = '';
  List<BusRoute> _results = [];

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    if (mounted) setState(() => _loading = true);
    final r = await Future.wait<dynamic>([
      _service.getLocations(),
      _service.getCompanies(),
      _service.getInitialRoutes(limit: 12),
    ]);
    if (!mounted) return;
    final loc = r[0] as BusListResult<List<String>>;
    final comp = r[1] as BusListResult<List<String>>;
    final init = r[2] as BusListResult<List<BusRoute>>;
    setState(() {
      _locations = loc.data;
      _companies = comp.data;
      _popular = init.data;
      _offline = loc.offline || comp.offline || init.offline;
      _loading = false;
    });
  }

  Future<void> _pickTime() async {
    final t = await showTimePicker(
      context: context,
      initialTime: _depTime ?? TimeOfDay.now(),
      helpText: 'Departure time',
    );
    if (t != null && mounted) setState(() => _depTime = t);
  }

  void _clearSearch() {
    setState(() {
      _hasSearched = false;
      _results = [];
      _error = null;
      _resultOffline = false;
      _from = null;
      _to = null;
      _company = null;
      _depTime = null;
    });
  }

  Future<void> _search() async {
    FocusScope.of(context).unfocus();
    final from = _from;
    final to = _to;
    final company = _company;
    final hasRoute = from != null && to != null;
    if (!hasRoute && (company == null || company.isEmpty)) {
      AppToast.warning(context, 'Choose a departure and destination');
      return;
    }
    if ((from == null) != (to == null)) {
      AppToast.warning(context, 'Choose both departure and destination');
      return;
    }
    if (from == to) {
      AppToast.warning(context, 'Departure and destination must differ');
      return;
    }
    setState(() {
      _searching = true;
      _error = null;
    });
    BusSearchResult res;
    if (hasRoute) {
      res = await _service.searchRoutes(
        from: from,
        to: to,
        company: company,
        departureTime: _depTime == null ? null : formatBusTime(_depTime!.hour, _depTime!.minute),
      );
    } else {
      res = await _service.getCompanySchedules(company!);
    }
    if (!mounted) return;
    setState(() {
      _searching = false;
      _hasSearched = true;
      _results = res.routes;
      _resultOffline = res.offline;
      _error = res.error;
      _resultTitle = hasRoute ? 'Buses from $from to $to' : '$company schedules';
    });
    if (res.offline) AppToast.info(context, 'Offline — showing saved schedule data');
    if (res.error != null) {
      AppToast.error(context, res.error!);
    } else if (res.routes.isEmpty) {
      AppToast.warning(context, 'No buses found for that search');
    }
  }

  @override
  Widget build(BuildContext context) {
    final list = _hasSearched ? _results : _popular;
    final offline = _hasSearched ? _resultOffline : _offline;
    return Scaffold(
      backgroundColor: AppTheme.bg,
      body: SafeArea(
        child: RefreshIndicator(
          onRefresh: _load,
          color: AppTheme.primary,
          backgroundColor: AppTheme.card,
          child: ListView(
            physics: const AlwaysScrollableScrollPhysics(),
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
            children: [
              _buildHeader(),
              const SizedBox(height: 12),
              _buildSearchCard(),
              const SizedBox(height: 18),
              if (_error != null) _buildError(),
              if (offline) _buildOfflineBadge(),
              if (_loading)
                const Padding(
                  padding: EdgeInsets.symmetric(vertical: 48),
                  child: Center(child: CircularProgressIndicator(color: AppTheme.primary)),
                )
              else ...[
                _buildSectionHeader(list.length),
                const SizedBox(height: 10),
                if (list.isEmpty) _buildEmpty(),
                ...list.map((r) => Padding(
                      padding: const EdgeInsets.only(bottom: 10),
                      child: _RouteCard(route: r, onTap: () => _showDetails(r)),
                    )),
              ],
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildHeader() {
    return Row(
      children: [
        IconButton(
          onPressed: () => Navigator.pop(context),
          icon: const Icon(Icons.arrow_back_ios_new, color: AppTheme.textDark, size: 20),
        ),
        const SizedBox(width: 2),
        const Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('Bus Schedule', style: TextStyle(fontSize: 20, fontWeight: FontWeight.bold, color: AppTheme.textDark)),
              Text('Belize bus routes & times', style: TextStyle(fontSize: 12, color: AppTheme.textMuted)),
            ],
          ),
        ),
        IconButton(
          onPressed: _loading ? null : _load,
          tooltip: 'Refresh',
          icon: const Icon(Icons.refresh, color: AppTheme.textMuted),
        ),
      ],
    );
  }

  Widget _buildDropdown({
    required String label,
    required IconData icon,
    required String? value,
    required List<String> items,
    required ValueChanged<String?> onChanged,
    bool allowAny = false,
  }) {
    return DropdownButtonFormField<String>(
      value: value ?? (allowAny ? '' : null),
      isExpanded: true,
      dropdownColor: AppTheme.card,
      icon: const Icon(Icons.expand_more, color: AppTheme.textMuted),
      style: const TextStyle(color: AppTheme.textDark, fontSize: 14),
      decoration: InputDecoration(
        labelText: label,
        labelStyle: const TextStyle(color: AppTheme.textMuted, fontSize: 13),
        prefixIcon: Icon(icon, color: AppTheme.primary, size: 20),
        filled: true,
        fillColor: const Color(0xFF120B1C),
        contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
        border: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: BorderSide.none),
        enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: const BorderSide(color: Colors.white10)),
        focusedBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: const BorderSide(color: AppTheme.primary)),
      ),
      items: [
        if (allowAny) const DropdownMenuItem(value: '', child: Text('Any company', style: TextStyle(color: AppTheme.textMuted))),
        ...items.map((e) => DropdownMenuItem(value: e, child: Text(e, overflow: TextOverflow.ellipsis))),
      ],
      onChanged: onChanged,
    );
  }

  Widget _buildSearchCard() {
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: AppTheme.card,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: AppTheme.primary.withValues(alpha: 0.25)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Row(
            children: [
              Icon(Icons.directions_bus, color: AppTheme.primary, size: 20),
              SizedBox(width: 8),
              Text('Find a Bus', style: TextStyle(color: AppTheme.textDark, fontWeight: FontWeight.bold, fontSize: 15)),
            ],
          ),
          const SizedBox(height: 12),
          _buildDropdown(
            label: 'From',
            icon: Icons.trip_origin,
            value: _from,
            items: _locations,
            onChanged: (v) => setState(() => _from = v),
          ),
          const SizedBox(height: 8),
          Align(
            alignment: Alignment.center,
            child: InkWell(
              borderRadius: BorderRadius.circular(20),
              onTap: () => setState(() {
                final tmp = _from;
                _from = _to;
                _to = tmp;
              }),
              child: Container(
                padding: const EdgeInsets.all(6),
                decoration: BoxDecoration(color: AppTheme.primary.withValues(alpha: 0.15), shape: BoxShape.circle),
                child: const Icon(Icons.swap_vert, color: AppTheme.primary, size: 18),
              ),
            ),
          ),
          const SizedBox(height: 8),
          _buildDropdown(
            label: 'To',
            icon: Icons.place_outlined,
            value: _to,
            items: _locations,
            onChanged: (v) => setState(() => _to = v),
          ),
          const SizedBox(height: 8),
          _buildDropdown(
            label: 'Bus company (optional)',
            icon: Icons.business_outlined,
            value: _company,
            items: _companies,
            allowAny: true,
            onChanged: (v) => setState(() => _company = (v == null || v.isEmpty) ? null : v),
          ),
          const SizedBox(height: 8),
          _buildTimeRow(),
          const SizedBox(height: 12),
          SizedBox(
            width: double.infinity,
            child: ElevatedButton.icon(
              onPressed: _searching ? null : _search,
              icon: _searching
                  ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                  : const Icon(Icons.search, size: 20),
              label: Text(_searching ? 'Searching...' : 'Find a Bus', style: const TextStyle(fontWeight: FontWeight.w600)),
              style: ElevatedButton.styleFrom(
                backgroundColor: AppTheme.primary,
                foregroundColor: Colors.white,
                disabledBackgroundColor: AppTheme.primaryDark,
                padding: const EdgeInsets.symmetric(vertical: 14),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildTimeRow() {
    final label = _depTime == null
        ? 'Departure time: Any'
        : 'Departure time: ${formatBusTime(_depTime!.hour, _depTime!.minute)}';
    return InkWell(
      onTap: _pickTime,
      borderRadius: BorderRadius.circular(12),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
        decoration: BoxDecoration(
          color: const Color(0xFF120B1C),
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: Colors.white10),
        ),
        child: Row(
          children: [
            const Icon(Icons.schedule, color: AppTheme.primary, size: 20),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                label,
                style: TextStyle(color: _depTime == null ? AppTheme.textMuted : AppTheme.textDark, fontSize: 14),
              ),
            ),
            if (_depTime != null)
              GestureDetector(
                onTap: () => setState(() => _depTime = null),
                child: const Icon(Icons.close, color: AppTheme.textMuted, size: 18),
              )
            else
              const Icon(Icons.expand_more, color: AppTheme.textMuted),
          ],
        ),
      ),
    );
  }

  Widget _buildSectionHeader(int count) {
    return Row(
      children: [
        Expanded(
          child: Text(
            _hasSearched ? _resultTitle : 'Popular Routes',
            style: const TextStyle(color: AppTheme.textDark, fontWeight: FontWeight.bold, fontSize: 15),
          ),
        ),
        if (_hasSearched)
          TextButton(
            onPressed: _clearSearch,
            child: const Text('Clear', style: TextStyle(color: AppTheme.accent, fontSize: 13)),
          ),
        Text('$count found', style: const TextStyle(color: AppTheme.textMuted, fontSize: 12)),
      ],
    );
  }

  Widget _buildError() {
    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: Colors.redAccent.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: Colors.redAccent.withValues(alpha: 0.4)),
      ),
      child: Row(
        children: [
          const Icon(Icons.error_outline, color: Colors.redAccent, size: 18),
          const SizedBox(width: 8),
          Expanded(child: Text(_error ?? '', style: const TextStyle(color: AppTheme.textDark, fontSize: 13))),
        ],
      ),
    );
  }

  Widget _buildOfflineBadge() {
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Row(
        children: [
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
            decoration: BoxDecoration(
              color: AppTheme.warning.withValues(alpha: 0.14),
              borderRadius: BorderRadius.circular(20),
            ),
            child: const Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(Icons.cloud_off, color: AppTheme.warning, size: 14),
                SizedBox(width: 6),
                Text('Offline schedule snapshot', style: TextStyle(color: AppTheme.warning, fontSize: 11, fontWeight: FontWeight.w600)),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildEmpty() {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 36),
      child: Column(
        children: [
          Icon(Icons.directions_bus_outlined, color: AppTheme.textMuted.withValues(alpha: 0.7), size: 52),
          const SizedBox(height: 12),
          Text(
            _hasSearched ? 'No buses found' : 'No routes available',
            style: const TextStyle(color: AppTheme.textDark, fontSize: 15, fontWeight: FontWeight.w600),
          ),
          const SizedBox(height: 4),
          const Text('Try a different route, time, or company.', style: TextStyle(color: AppTheme.textMuted, fontSize: 12)),
        ],
      ),
    );
  }

  void _showDetails(BusRoute route) {
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => _RouteDetailsSheet(route: route),
    );
  }
}

class _RouteCard extends StatelessWidget {
  final BusRoute route;
  final VoidCallback onTap;

  const _RouteCard({required this.route, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final dep = route.effectiveDeparture ?? '--';
    final arr = route.effectiveArrival;
    final from = route.displayOrigin ?? route.origin;
    final to = route.displayDestination ?? route.destination;
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(16),
      child: Container(
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(color: AppTheme.card, borderRadius: BorderRadius.circular(16)),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Container(
                  width: 38,
                  height: 38,
                  decoration: BoxDecoration(color: AppTheme.primary.withValues(alpha: 0.14), borderRadius: BorderRadius.circular(10)),
                  child: const Icon(Icons.directions_bus, color: AppTheme.primary, size: 20),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(route.company, style: const TextStyle(color: AppTheme.textDark, fontWeight: FontWeight.bold, fontSize: 14)),
                      Text('$from → $to', style: const TextStyle(color: AppTheme.textMuted, fontSize: 12)),
                    ],
                  ),
                ),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                  decoration: BoxDecoration(color: AppTheme.savings.withValues(alpha: 0.14), borderRadius: BorderRadius.circular(8)),
                  child: Text(route.serviceType, style: const TextStyle(color: AppTheme.savings, fontSize: 10, fontWeight: FontWeight.w700)),
                ),
              ],
            ),
            const SizedBox(height: 12),
            Row(
              children: [
                _timeBlock('DEPARTS', dep),
                const Padding(
                  padding: EdgeInsets.symmetric(horizontal: 10),
                  child: Icon(Icons.arrow_forward, color: AppTheme.textMuted, size: 16),
                ),
                _timeBlock('ARRIVES', arr ?? '--'),
                const Spacer(),
                if (route.stops.isNotEmpty)
                  Row(
                    children: [
                      const Icon(Icons.timeline, color: AppTheme.primary, size: 14),
                      const SizedBox(width: 4),
                      Text('${route.stops.length} stops', style: const TextStyle(color: AppTheme.primary, fontSize: 11, fontWeight: FontWeight.w600)),
                    ],
                  ),
              ],
            ),
            if (route.daysOfOperation.isNotEmpty) ...[
              const SizedBox(height: 10),
              Row(
                children: [
                  const Icon(Icons.calendar_today_outlined, color: AppTheme.textMuted, size: 13),
                  const SizedBox(width: 6),
                  Expanded(child: Text(route.daysOfOperation, style: const TextStyle(color: AppTheme.textMuted, fontSize: 11))),
                  const Icon(Icons.chevron_right, color: AppTheme.textMuted, size: 18),
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _timeBlock(String label, String time) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(label, style: const TextStyle(color: AppTheme.textMuted, fontSize: 9, fontWeight: FontWeight.w700, letterSpacing: 0.8)),
        const SizedBox(height: 2),
        Text(time, style: const TextStyle(color: AppTheme.textDark, fontSize: 16, fontWeight: FontWeight.bold)),
      ],
    );
  }
}

class _RouteDetailsSheet extends StatelessWidget {
  final BusRoute route;
  const _RouteDetailsSheet({required this.route});

  Future<void> _call(BuildContext context, String phone) async {
    final cleaned = phone.replaceAll(RegExp(r'[^0-9+]'), '');
    try {
      final ok = await launchUrl(Uri(scheme: 'tel', path: cleaned), mode: LaunchMode.externalApplication);
      if (!ok && context.mounted) AppToast.error(context, 'Could not open the phone dialer');
    } catch (_) {
      if (context.mounted) AppToast.error(context, 'Could not open the phone dialer');
    }
  }

  @override
  Widget build(BuildContext context) {
    final dep = route.effectiveDeparture ?? '--';
    final arr = route.effectiveArrival;
    final from = route.displayOrigin ?? route.origin;
    final to = route.displayDestination ?? route.destination;
    final phone = route.phoneNumber;
    return Container(
      height: MediaQuery.of(context).size.height * 0.88,
      decoration: const BoxDecoration(
        color: AppTheme.bg,
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      child: Column(
        children: [
          const SizedBox(height: 10),
          Container(width: 40, height: 4, decoration: BoxDecoration(color: AppTheme.locked, borderRadius: BorderRadius.circular(2))),
          const SizedBox(height: 10),
          Expanded(
            child: ListView(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
              children: [
                _header(),
                const SizedBox(height: 14),
                _summary(dep, arr, from, to),
                const SizedBox(height: 16),
                if (route.stops.isNotEmpty) _stops(),
                if (route.notes != null && route.notes!.isNotEmpty) ...[
                  const SizedBox(height: 16),
                  _notes(route.notes!),
                ],
                if (phone != null && phone.isNotEmpty) ...[
                  const SizedBox(height: 18),
                  SizedBox(
                    width: double.infinity,
                    child: ElevatedButton.icon(
                      onPressed: () => _call(context, phone),
                      icon: const Icon(Icons.phone, size: 18),
                      label: Text('Call ${route.company} · $phone', style: const TextStyle(fontWeight: FontWeight.w600)),
                      style: ElevatedButton.styleFrom(
                        backgroundColor: AppTheme.primary,
                        foregroundColor: Colors.white,
                        padding: const EdgeInsets.symmetric(vertical: 14),
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _header() {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Container(
          width: 44,
          height: 44,
          decoration: BoxDecoration(color: AppTheme.primary.withValues(alpha: 0.15), borderRadius: BorderRadius.circular(12)),
          child: const Icon(Icons.directions_bus, color: AppTheme.primary),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(route.company, style: const TextStyle(color: AppTheme.textDark, fontSize: 18, fontWeight: FontWeight.bold)),
              const SizedBox(height: 2),
              Text(route.route, style: const TextStyle(color: AppTheme.textMuted, fontSize: 12)),
            ],
          ),
        ),
      ],
    );
  }

  Widget _chip(String label, Color color) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
      decoration: BoxDecoration(color: color.withValues(alpha: 0.15), borderRadius: BorderRadius.circular(20)),
      child: Text(label, style: TextStyle(color: color, fontSize: 11, fontWeight: FontWeight.w700)),
    );
  }

  Widget _summary(String dep, String? arr, String from, String to) {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(color: AppTheme.card, borderRadius: BorderRadius.circular(16)),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Wrap(
            spacing: 8,
            runSpacing: 6,
            children: [
              _chip(route.serviceType, AppTheme.savings),
              if (route.daysOfOperation.isNotEmpty) _chip(route.daysOfOperation, AppTheme.accent),
            ],
          ),
          const SizedBox(height: 14),
          Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(dep, style: const TextStyle(color: AppTheme.textDark, fontSize: 22, fontWeight: FontWeight.bold)),
                    const SizedBox(height: 2),
                    Text(from, style: const TextStyle(color: AppTheme.textMuted, fontSize: 12)),
                  ],
                ),
              ),
              const Icon(Icons.arrow_forward, color: AppTheme.primary, size: 20),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    Text(arr ?? '--', style: const TextStyle(color: AppTheme.textDark, fontSize: 22, fontWeight: FontWeight.bold)),
                    const SizedBox(height: 2),
                    Text(to, textAlign: TextAlign.end, style: const TextStyle(color: AppTheme.textMuted, fontSize: 12)),
                  ],
                ),
              ),
            ],
          ),
          if (route.boardingLocation != null && route.boardingLocation!.isNotEmpty) ...[
            const SizedBox(height: 12),
            Row(
              children: [
                const Icon(Icons.pin_drop_outlined, color: AppTheme.primary, size: 15),
                const SizedBox(width: 6),
                Expanded(child: Text('Board at ${route.boardingLocation}', style: const TextStyle(color: AppTheme.textMuted, fontSize: 12))),
              ],
            ),
          ],
        ],
      ),
    );
  }

  Widget _stops() {
    final stops = route.stops;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('Stops (${stops.length})', style: const TextStyle(color: AppTheme.textDark, fontWeight: FontWeight.bold, fontSize: 15)),
        const SizedBox(height: 10),
        Container(
          padding: const EdgeInsets.fromLTRB(14, 14, 14, 6),
          decoration: BoxDecoration(color: AppTheme.card, borderRadius: BorderRadius.circular(16)),
          child: Column(
            children: List.generate(stops.length, (i) {
              final s = stops[i];
              final first = i == 0;
              final last = i == stops.length - 1;
              final arr = s.arrive;
              final dep = s.depart;
              String timing = '';
              if (arr != null && dep != null) {
                timing = arr == dep ? 'Departs $dep' : 'Arrives $arr · Departs $dep';
              } else if (dep != null) {
                timing = 'Departs $dep';
              } else if (arr != null) {
                timing = 'Arrives $arr';
              }
              final dotColor = first || last ? AppTheme.primary : AppTheme.textMuted;
              return IntrinsicHeight(
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    SizedBox(
                      width: 20,
                      child: Column(
                        children: [
                          Container(
                            width: 10,
                            height: 10,
                            margin: const EdgeInsets.only(top: 4),
                            decoration: BoxDecoration(color: dotColor, shape: BoxShape.circle),
                          ),
                          if (!last)
                            Expanded(child: Container(width: 2, color: AppTheme.locked)),
                        ],
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Padding(
                        padding: const EdgeInsets.only(bottom: 14),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              s.location,
                              style: TextStyle(
                                color: first || last ? AppTheme.textDark : AppTheme.textDark.withValues(alpha: 0.85),
                                fontWeight: first || last ? FontWeight.bold : FontWeight.w500,
                                fontSize: 13,
                              ),
                            ),
                            if (timing.isNotEmpty)
                              Padding(
                                padding: const EdgeInsets.only(top: 2),
                                child: Text(timing, style: const TextStyle(color: AppTheme.textMuted, fontSize: 11)),
                              ),
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
              );
            }),
          ),
        ),
      ],
    );
  }

  Widget _notes(String notes) {
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: AppTheme.warning.withValues(alpha: 0.1),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: AppTheme.warning.withValues(alpha: 0.3)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Icon(Icons.info_outline, color: AppTheme.warning, size: 18),
          const SizedBox(width: 10),
          Expanded(child: Text(notes, style: const TextStyle(color: AppTheme.textDark, fontSize: 12, height: 1.4))),
        ],
      ),
    );
  }
}
