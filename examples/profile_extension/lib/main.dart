// Profile, the profile tab rebuilt as an extension.
//
// This UI was formerly the app's built-in Profile screen and now lives
// only here, in interpreted Dart, wired to the real host surfaces: identity
// and balances from `profile` (with `hostSetUserHandle` /
// `hostSetAvailability` writing back), the moment grid from `feed`, the
// friend count from `chat`, and the settings/friends/safety screens through
// `navigation`.
//
// AppTheme is not bridged, so the app colors are inlined as constants. The
// avatar and grid photos render through the native `hostStoryImage` bridge.

import 'package:flutter/material.dart';

import 'ext_api.dart';

void main() {}

Widget build(BuildContext context) => const ProfileScreen();

// The app's theme colors (lib/theme/app_theme.dart), inlined. AppTheme is
// not available to extensions.
const Color kPrimary = Color(0xFF9333EA);
const Color kAccent = Color(0xFFA855F7);
const Color kBg = Color(0xFF000000);
const Color kCard = Color(0xFF1A1025);
const Color kLocked = Color(0xFF3A3A3C);
const Color kTextDark = Color(0xFFF2F2F7);
const Color kTextMuted = Color(0xFF98989D);
const Color kSavings = Color(0xFF34C759);
const Color kWarning = Color(0xFFFF9500);

String _money(num v) {
  if (v >= 1000) {
    return v.toStringAsFixed(0).replaceAllMapped(
        RegExp(r'(\d{1,3})(?=(\d{3})+(?!\d))'), (m) => '${m[1]},');
  }
  return v.toStringAsFixed(2);
}

class ProfileScreen extends StatefulWidget {
  const ProfileScreen({super.key});

  @override
  State<ProfileScreen> createState() => _ProfileScreenState();
}

class _ProfileScreenState extends State<ProfileScreen> {
  String _name = '';
  String _handle = '';
  String _availability = '';
  double _checking = 0;
  double _savings = 0;
  double _goal = 0;
  int _friendCount = 0;
  List<Map<String, dynamic>> _moments = [];

  @override
  void initState() {
    super.initState();
    _reload();
  }

  void _reload() {
    try {
      final mine =
          hostFeedMoments().where((m) => m['mine'] == true).toList();
      final friends = hostFriends().length;
      if (!mounted) return;
      setState(() {
        _name = hostUserName;
        _handle = hostUserHandle;
        _availability = hostAvailability;
        _checking = hostCheckingBalance;
        _savings = hostSavingsBalance;
        _goal = hostSavingsGoal;
        _friendCount = friends;
        _moments = mine;
      });
    } catch (_) {}
  }

  void _toast(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _editHandle() async {
    final controller = TextEditingController(text: _handle);
    final value = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: kCard,
        title: const Text('Your username',
            style: TextStyle(fontSize: 17, fontWeight: FontWeight.bold)),
        content: TextField(
          controller: controller,
          autofocus: true,
          maxLength: 30,
          decoration: const InputDecoration(
            prefixText: '@',
            hintText: 'e.g. maria_saves',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, controller.text.trim()),
            child: const Text('Save'),
          ),
        ],
      ),
    );
    controller.dispose();
    if (value == null || !mounted) return;
    try {
      await hostSetUserHandle(value);
    } catch (e) {
      _toast(e.toString().replaceFirst('Exception: ', ''));
      return;
    }
    _reload();
    _toast('You are @$value');
  }

  Future<void> _editAvailability() async {
    final controller = TextEditingController(text: _availability);
    const chips = ['Available', 'Busy', 'Working', 'Studying', 'Going out'];
    final value = await showDialog<String>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setLocal) => AlertDialog(
          backgroundColor: kCard,
          title: const Text("What's your status?",
              style: TextStyle(fontSize: 17, fontWeight: FontWeight.bold)),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final chip in chips)
                    ActionChip(
                      label: Text(chip),
                      backgroundColor: kBg,
                      labelStyle: const TextStyle(
                          color: kTextDark, fontSize: 12),
                      onPressed: () {
                        controller.text = chip;
                        setLocal(() {});
                      },
                    ),
                ],
              ),
              const SizedBox(height: 12),
              TextField(
                controller: controller,
                maxLength: 80,
                style: const TextStyle(color: kTextDark, fontSize: 13),
                decoration: const InputDecoration(
                  hintText: 'or write something…',
                  hintStyle:
                      TextStyle(color: kTextMuted, fontSize: 12),
                ),
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, ''),
              child:
                  const Text('Clear', style: TextStyle(color: kWarning)),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(ctx, controller.text.trim()),
              child: const Text('Save'),
            ),
          ],
        ),
      ),
    );
    controller.dispose();
    if (value == null || !mounted) return;
    try {
      await hostSetAvailability(value);
    } catch (e) {
      _toast(e.toString().replaceFirst('Exception: ', ''));
      return;
    }
    _reload();
    _toast(value.isEmpty ? 'Status cleared' : 'Status: $value');
  }

  void _showInvite() {
    String link;
    try {
      link = hostInviteLink;
    } catch (_) {
      link = '';
    }
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: kCard,
      shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(18))),
      builder: (ctx) => Padding(
        padding: const EdgeInsets.fromLTRB(20, 16, 20, 24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text('Your invite link',
                style: TextStyle(
                    color: kTextDark,
                    fontSize: 16,
                    fontWeight: FontWeight.bold)),
            const SizedBox(height: 12),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: kBg,
                borderRadius: BorderRadius.circular(10),
              ),
              child: SelectableText(link,
                  style: const TextStyle(
                      color: kAccent, fontSize: 12)),
            ),
            const SizedBox(height: 8),
            const Text(
              'Send it to a friend in any app: opening it adds you on BuckMe.',
              style: TextStyle(color: kTextMuted, fontSize: 11.5),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _openMoment(Map<String, dynamic> m) async {
    final kind = m['kind'] as String? ?? '';
    if (kind == 'post') {
      await hostOpenPostViewer(m['id'] as String);
      return;
    }
    if (kind == 'story') {
      await hostOpenStoryViewer('me');
      return;
    }
    final route = m['route'] as String? ?? '';
    if (route.isEmpty || route == '/extension') return;
    await hostNavigate(route);
  }

  @override
  Widget build(BuildContext context) {
    final name = _name.trim().isEmpty ? 'BuckMe user' : _name.trim();
    final handle = _handle.trim();
    final goalPct =
        _goal > 0 ? ((_savings / _goal) * 100).clamp(0, 100).round() : 0;
    return Scaffold(
      backgroundColor: kBg,
      body: SafeArea(
        bottom: false,
        child: ListView(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 28),
          children: [
            Row(
              children: [
                IconButton(
                  onPressed: () => Navigator.maybePop(context),
                  tooltip: 'Back',
                  icon: const Icon(Icons.arrow_back_ios_new,
                      color: kTextDark, size: 20),
                ),
                Expanded(
                  child: Text(
                    handle.isEmpty ? name : '@$handle',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                        color: kTextDark,
                        fontSize: 21,
                        fontWeight: FontWeight.w800),
                  ),
                ),
                IconButton(
                  onPressed: _showInvite,
                  tooltip: 'Share profile',
                  icon: const Icon(Icons.ios_share, color: kTextMuted),
                ),
                IconButton(
                  onPressed: () => hostNavigate('/extensions'),
                  tooltip: 'Extensions',
                  icon: const Icon(Icons.extension_outlined,
                      color: kTextDark),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Row(
              children: [
                Container(
                  width: 88,
                  height: 88,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: kCard,
                    border: Border.all(color: kPrimary, width: 2),
                  ),
                  alignment: Alignment.center,
                  child: Text(
                    name.substring(0, 1).toUpperCase(),
                    style: const TextStyle(
                        color: kTextDark,
                        fontSize: 32,
                        fontWeight: FontWeight.bold),
                  ),
                ),
                const SizedBox(width: 16),
                Expanded(
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                    children: [
                      _stat('${_moments.length}', 'moments'),
                      _stat('$_friendCount', 'friends'),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            Text(name,
                style: const TextStyle(
                    color: kTextDark,
                    fontSize: 15,
                    fontWeight: FontWeight.w700)),
            const SizedBox(height: 2),
            Text(handle.isEmpty ? 'No username yet' : '@$handle',
                style: TextStyle(
                    color: handle.isEmpty ? kTextMuted : kAccent,
                    fontSize: 12.5,
                    fontWeight: FontWeight.w600)),
            const SizedBox(height: 4),
            Text(
              _goal > 0
                  ? 'Saving toward \$${_money(_goal)}'
                  : 'Building better money habits with BuckMe',
              style: const TextStyle(color: kTextMuted, fontSize: 12.5),
            ),
            if (_availability.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: Text('Status: $_availability',
                    style: const TextStyle(
                        color: kWarning, fontSize: 12)),
              ),
            const SizedBox(height: 14),
            Row(
              children: [
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: _editHandle,
                    icon: const Icon(Icons.alternate_email, size: 16),
                    label: Text(handle.isEmpty ? 'Set username' : 'Edit handle'),
                    style: OutlinedButton.styleFrom(
                      foregroundColor: kTextDark,
                      side: const BorderSide(color: kLocked),
                      minimumSize: const Size(0, 40),
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: FilledButton.icon(
                    onPressed: () => hostNavigate('/extensions'),
                    icon: const Icon(Icons.people_outline, size: 17),
                    label: const Text('Friends'),
                    style: FilledButton.styleFrom(
                      backgroundColor: kPrimary,
                      foregroundColor: Colors.white,
                      minimumSize: const Size(0, 40),
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Row(
              children: [
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: _editAvailability,
                    icon: const Icon(Icons.waving_hand_outlined, size: 16),
                    label: Text(
                        _availability.isEmpty ? 'Set status' : 'Change status'),
                    style: OutlinedButton.styleFrom(
                      foregroundColor: kTextDark,
                      side: const BorderSide(color: kLocked),
                      minimumSize: const Size(0, 40),
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 18),
            _sectionTitle('Your bucks'),
            SizedBox(
              height: 86,
              child: ListView(
                scrollDirection: Axis.horizontal,
                children: [
                  _buckTile('Checking', '\$${_money(_checking)}',
                      Icons.account_balance_wallet_outlined, kPrimary),
                  _buckTile('Family Savings', '\$${_money(_savings)}',
                      Icons.savings_outlined, kSavings),
                  _buckTile('Goal', _goal > 0 ? '$goalPct%' : 'Not set',
                      Icons.flag_outlined, kWarning),
                ],
              ),
            ),
            const SizedBox(height: 18),
            Row(
              children: [
                _sectionTitle('Your moments', pad: false),
                const Spacer(),
                Text('${_moments.length}',
                    style: const TextStyle(
                        color: kTextMuted,
                        fontSize: 12,
                        fontWeight: FontWeight.w600)),
              ],
            ),
            const SizedBox(height: 8),
            if (_moments.isEmpty)
              Container(
                padding:
                    const EdgeInsets.symmetric(vertical: 28, horizontal: 16),
                decoration: BoxDecoration(
                  color: kCard.withValues(alpha: 0.6),
                  borderRadius: BorderRadius.circular(16),
                  border:
                      Border.all(color: Colors.white.withValues(alpha: 0.05)),
                ),
                child: const Column(
                  children: [
                    Icon(Icons.auto_awesome_outlined,
                        color: kTextMuted, size: 34),
                    SizedBox(height: 8),
                    Text('No moments yet',
                        style: TextStyle(
                            color: kTextDark,
                            fontSize: 14,
                            fontWeight: FontWeight.w700)),
                    SizedBox(height: 4),
                    Text(
                      'Save something or share a story or public post and it '
                      'will appear in your grid.',
                      textAlign: TextAlign.center,
                      style:
                          TextStyle(color: kTextMuted, fontSize: 12),
                    ),
                  ],
                ),
              )
            else
              GridView.builder(
                shrinkWrap: true,
                physics: const NeverScrollableScrollPhysics(),
                padding: EdgeInsets.zero,
                gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                  crossAxisCount: 3,
                  crossAxisSpacing: 3,
                  mainAxisSpacing: 3,
                  childAspectRatio: 1,
                ),
                itemCount: _moments.length > 48 ? 48 : _moments.length,
                itemBuilder: (context, i) =>
                    _MomentTile(moment: _moments[i], onTap: () => _openMoment(_moments[i])),
              ),
          ],
        ),
      ),
    );
  }

  Widget _stat(String value, String label) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(value,
            style: const TextStyle(
                color: kTextDark,
                fontSize: 18,
                fontWeight: FontWeight.w800)),
        const SizedBox(height: 2),
        Text(label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style:
                const TextStyle(color: kTextMuted, fontSize: 11)),
      ],
    );
  }

  Widget _sectionTitle(String title, {bool pad = true}) {
    return Padding(
      padding: EdgeInsets.only(bottom: pad ? 8 : 0),
      child: Text(title.toUpperCase(),
          style: const TextStyle(
              color: kTextMuted,
              fontSize: 10,
              fontWeight: FontWeight.w700,
              letterSpacing: 1.2)),
    );
  }

  Widget _buckTile(String label, String value, IconData icon, Color color) {
    return Padding(
      padding: const EdgeInsets.only(right: 8),
      child: Container(
        width: 132,
        padding: const EdgeInsets.all(11),
        decoration: BoxDecoration(
          color: kCard,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: color.withValues(alpha: 0.22)),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(icon, color: color, size: 15),
                const SizedBox(width: 5),
                Expanded(
                  child: Text(
                    label.toUpperCase(),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                        color: kTextMuted,
                        fontSize: 9,
                        fontWeight: FontWeight.w700,
                        letterSpacing: 0.6),
                  ),
                ),
              ],
            ),
            const Spacer(),
            Text(value,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                    color: kTextDark,
                    fontSize: 16,
                    fontWeight: FontWeight.w800)),
          ],
        ),
      ),
    );
  }
}

class _MomentTile extends StatelessWidget {
  const _MomentTile({required this.moment, required this.onTap});

  final Map<String, dynamic> moment;
  final VoidCallback onTap;

  List<Color> _gradient(String kind) => switch (kind) {
        'story' => const [Color(0xFF7C3AED), Color(0xFFDB2777)],
        'post' => const [Color(0xFF0284C7), Color(0xFF3730A3)],
        'saving' => const [Color(0xFF15803D), Color(0xFF065F46)],
        'goal' => const [Color(0xFF7C3AED), Color(0xFF4C1D95)],
        'streak' => const [Color(0xFFB45309), Color(0xFF7C2D12)],
        'no_spend' => const [Color(0xFF0F766E), Color(0xFF134E4A)],
        _ => const [Color(0xFF3F3F46), Color(0xFF18181B)],
      };

  IconData _kindIcon(String kind) => switch (kind) {
        'story' => Icons.auto_stories_rounded,
        'post' => Icons.public_rounded,
        'saving' => Icons.savings_rounded,
        'goal' => Icons.flag_rounded,
        'streak' => Icons.local_fire_department_rounded,
        'no_spend' => Icons.event_available_rounded,
        _ => Icons.auto_awesome,
      };

  @override
  Widget build(BuildContext context) {
    final kind = moment['kind'] as String? ?? '';
    final image = moment['image'] as String? ?? '';
    final colors = _gradient(kind);
    return GestureDetector(
      onTap: onTap,
      child: ClipRRect(
        borderRadius: BorderRadius.circular(8),
        child: image.isNotEmpty && (kind == 'story' || kind == 'post')
            ? hostStoryImage(image)
            : Container(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    colors: colors,
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                  ),
                ),
                padding: const EdgeInsets.all(8),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Icon(_kindIcon(kind), color: Colors.white, size: 20),
                    const Spacer(),
                    if ((moment['badge'] as String? ?? '').trim().isNotEmpty)
                      Text(moment['badge'] as String,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                              color: Colors.white,
                              fontSize: 13,
                              fontWeight: FontWeight.w900)),
                    Text(
                      (moment['title'] as String? ?? '').trim().isEmpty
                          ? (moment['kindLabel'] as String? ?? '')
                          : (moment['title'] as String).trim(),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: Colors.white.withValues(alpha: 0.9),
                        fontSize: 10,
                        fontWeight: FontWeight.w600,
                        height: 1.15,
                      ),
                    ),
                  ],
                ),
              ),
      ),
    );
  }
}
