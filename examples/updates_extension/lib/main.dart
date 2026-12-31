// Software updates, rebuilt as an extension.
//
// This UI was formerly the app's built-in Updates screen and now lives only
// here, in interpreted Dart, wired to the host's `updates` surface: the
// installed version via `hostInstalledVersion` and the latest release via
// `hostLatestUpdate`. The download itself is handed to the system browser
// (`hostOpenExternalUrl`), which saves the APK and opens the installer.
//
// AppTheme is not bridged, so the app colors are inlined as constants.

import 'package:flutter/material.dart';

import 'ext_api.dart';

void main() {}

Widget build(BuildContext context) => const UpdatesScreen();

// The app's theme colors (lib/theme/app_theme.dart), inlined. AppTheme is
// not available to extensions.
const Color kPrimary = Color(0xFF9333EA);
const Color kBg = Color(0xFF000000);
const Color kCard = Color(0xFF1A1025);
const Color kTextDark = Color(0xFFF2F2F7);
const Color kTextMuted = Color(0xFF98989D);
const Color kSavings = Color(0xFF34C759);
const Color kDanger = Color(0xFFFF5252);

class UpdatesScreen extends StatefulWidget {
  const UpdatesScreen({super.key});

  @override
  State<UpdatesScreen> createState() => _UpdatesScreenState();
}

class _UpdatesScreenState extends State<UpdatesScreen> {
  Map<String, dynamic>? _info;
  Map<String, dynamic>? _update;
  bool _checking = true;
  bool _opening = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _checking = true;
      _error = null;
    });
    Map<String, dynamic>? info;
    Map<String, dynamic>? update;
    try {
      info = await hostInstalledVersion();
      update = await hostLatestUpdate();
    } catch (_) {}
    if (!mounted) return;
    setState(() {
      _info = info;
      _update = update;
      _checking = false;
    });
  }

  /// Opens the release APK link in the browser so it can download and install.
  Future<void> _openInBrowser() async {
    final update = _update;
    if (update == null) return;
    final apk = (update['apkUrl'] ?? '').toString().trim();
    final page = (update['pageUrl'] ?? '').toString().trim();
    final url = apk.isNotEmpty ? apk : page;
    if (url.isEmpty) {
      setState(() => _error = 'This release has no download link.');
      return;
    }
    setState(() {
      _opening = true;
      _error = null;
    });
    try {
      final ok = await hostOpenExternalUrl(url);
      if (!ok && mounted) {
        setState(() => _error = 'Could not open the browser.');
      }
    } catch (_) {
      if (mounted) setState(() => _error = 'Could not open the browser.');
    }
    if (mounted) setState(() => _opening = false);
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
              child: _checking
                  ? const Center(
                      child: CircularProgressIndicator(color: kPrimary))
                  : ListView(
                      padding: const EdgeInsets.fromLTRB(16, 16, 16, 32),
                      children: [
                        _card(
                          icon: Icons.phone_android,
                          color: kPrimary,
                          title: 'Installed version',
                          subtitle:
                              'v${_info?['version'] ?? '—'}  ·  build ${_info?['buildNumber'] ?? '—'}',
                        ),
                        const SizedBox(height: 14),
                        if (_error != null)
                          Padding(
                            padding: const EdgeInsets.only(bottom: 12),
                            child: Text(_error!,
                                style: const TextStyle(
                                    color: kDanger, fontSize: 13)),
                          ),
                        if (_update == null)
                          _card(
                            icon: Icons.check_circle_outline,
                            color: kSavings,
                            title: 'You are up to date',
                            subtitle:
                                'No newer public release is available right now.',
                          )
                        else
                          _updateCard(_update!),
                        const SizedBox(height: 16),
                      ],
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
                Text('Software updates',
                    style: TextStyle(
                        fontSize: 20,
                        fontWeight: FontWeight.bold,
                        color: kTextDark)),
                Text('BuckMe releases',
                    style: TextStyle(fontSize: 12, color: kTextMuted)),
              ],
            ),
          ),
          IconButton(
            onPressed: _checking ? null : _load,
            tooltip: 'Check again',
            icon: const Icon(Icons.refresh, color: kTextDark),
          ),
        ],
      ),
    );
  }

  Widget _updateCard(Map<String, dynamic> update) {
    final notes = (update['notes'] as String? ?? '').trim();
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: kCard,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: kSavings.withValues(alpha: 0.35)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                width: 42,
                height: 42,
                decoration: BoxDecoration(
                  color: kSavings.withValues(alpha: 0.14),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: const Icon(Icons.system_update,
                    color: kSavings, size: 22),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('Update ${update['version']} available',
                        style: const TextStyle(
                            color: kTextDark,
                            fontSize: 16,
                            fontWeight: FontWeight.bold)),
                    Text(update['tag'] as String? ?? '',
                        style: const TextStyle(
                            color: kTextMuted, fontSize: 12)),
                  ],
                ),
              ),
            ],
          ),
          if (notes.isNotEmpty) ...[
            const SizedBox(height: 14),
            Text(
              notes,
              maxLines: 6,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                  color: kTextMuted, fontSize: 12, height: 1.5),
            ),
          ],
          const SizedBox(height: 16),
          SizedBox(
            width: double.infinity,
            child: ElevatedButton.icon(
              onPressed: _opening ? null : _openInBrowser,
              icon: _opening
                  ? const SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(
                          strokeWidth: 2, color: Colors.white),
                    )
                  : const Icon(Icons.download, size: 19),
              label: const Text('Download in browser'),
              style: ElevatedButton.styleFrom(
                backgroundColor: kSavings,
                foregroundColor: Colors.black,
                disabledBackgroundColor: kSavings.withValues(alpha: 0.4),
                padding: const EdgeInsets.symmetric(vertical: 13),
                shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12)),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _card({
    required IconData icon,
    required Color color,
    required String title,
    required String subtitle,
  }) {
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
          color: kCard, borderRadius: BorderRadius.circular(14)),
      child: Row(
        children: [
          Container(
            width: 38,
            height: 38,
            decoration: BoxDecoration(
              color: color.withValues(alpha: 0.14),
              borderRadius: BorderRadius.circular(10),
            ),
            child: Icon(icon, color: color, size: 20),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(title,
                    style: const TextStyle(
                        color: kTextDark,
                        fontWeight: FontWeight.bold,
                        fontSize: 14)),
                const SizedBox(height: 2),
                Text(subtitle,
                    style: const TextStyle(
                        color: kTextMuted, fontSize: 12)),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
