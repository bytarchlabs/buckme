// Software updates, rebuilt as an extension.
//
// This UI was formerly the app's built-in Updates screen and now lives only
// here, in interpreted Dart, wired to the real updater through the host's
// `updates` surface: the installed version via `hostInstalledVersion`, the
// latest release via `hostLatestUpdate`, and downloading + installing with
// `hostDownloadUpdate`, `hostCanInstallUpdate`, `hostOpenUpdateSettings`
// and `hostInstallUpdate`. Android's installer still does the actual
// install; this screen just drives it.
//
// AppTheme is not bridged, so the app colors are inlined as constants.

import 'dart:async';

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
  bool _installing = false;
  String? _error;
  Map<String, dynamic>? _download;
  Timer? _poll;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _poll?.cancel();
    super.dispose();
  }

  Future<void> _tick() async {
    try {
      final state = await hostUpdateDownloadState();
      if (!mounted) return;
      setState(() => _download = state);
    } catch (_) {}
  }

  void _startPolling() {
    _poll?.cancel();
    _poll = Timer.periodic(const Duration(milliseconds: 300), (_) {
      _tick();
    });
  }

  void _stopPolling() {
    _poll?.cancel();
    _poll = null;
  }

  double? _progress() {
    final state = _download;
    if (state == null || state['downloading'] != true) return null;
    final total = state['total'];
    if (total is num && total > 0) {
      final value = state['progress'];
      if (value is num) return value.toDouble().clamp(0.0, 1.0);
    }
    return null;
  }

  String _progressLabel() {
    final state = _download;
    if (state == null || state['downloading'] != true) return 'Installing…';
    final total = state['total'];
    final received = state['received'];
    if (total is num && total > 0 && received is num) {
      final percent = ((received / total) * 100).round();
      final mb = (received / (1024 * 1024)).toStringAsFixed(1);
      return '$percent%  ·  $mb MB';
    }
    return 'Starting download…';
  }

  Future<void> _load() async {
    setState(() {
      _checking = true;
      _error = null;
    });
    Map<String, dynamic>? info;
    Map<String, dynamic>? update;
    Map<String, dynamic>? download;
    try {
      info = await hostInstalledVersion();
      update = await hostLatestUpdate();
      download = hostUpdateDownloadState();
    } catch (_) {}
    if (!mounted) return;
    setState(() {
      _info = info;
      _update = update;
      _download = download;
      _checking = false;
    });
  }

  /// The APK path when this update was already downloaded (e.g. before the
  /// screen was closed), so the user can install it without downloading again.
  String? _readyPath() {
    final state = _download;
    final update = _update;
    if (state == null || update == null) return null;
    if (state['downloading'] == true) return null;
    final path = state['path'];
    if (path is! String || path.isEmpty) return null;
    final version = state['version'];
    if (version is String && version.isNotEmpty && version != update['version']) {
      return null;
    }
    return path;
  }

  Future<void> _installReady(String path) async {
    setState(() {
      _installing = true;
      _error = null;
    });
    try {
      if (!await hostCanInstallUpdate()) {
        if (!mounted) return;
        setState(() => _installing = false);
        _toast('Enable "install unknown apps" to update');
        await hostOpenUpdateSettings();
        return;
      }
      await hostInstallUpdate(path);
    } catch (_) {
      if (mounted) {
        setState(() {
          _installing = false;
          _error = 'Could not open the installer for the downloaded update.';
        });
      }
      return;
    }
    if (mounted) setState(() => _installing = false);
  }

  Future<void> _install() async {
    if (_update == null) return;
    setState(() {
      _installing = true;
      _error = null;
      _download = null;
    });
    _startPolling();
    try {
      final path = await hostDownloadUpdate();
      _stopPolling();
      await _tick();
      if (!await hostCanInstallUpdate()) {
        if (!mounted) return;
        setState(() => _installing = false);
        _toast('Enable "install unknown apps" to update');
        await hostOpenUpdateSettings();
        return;
      }
      await hostInstallUpdate(path);
      if (mounted) setState(() => _installing = false);
    } catch (_) {
      _stopPolling();
      if (!mounted) return;
      setState(() {
        _installing = false;
        _error = 'Could not download the update. Check your connection.';
      });
    }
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
          if (_installing) ...[
            const SizedBox(height: 16),
            ClipRRect(
              borderRadius: BorderRadius.circular(4),
              child: LinearProgressIndicator(
                value: _progress(),
                color: kSavings,
                backgroundColor: Colors.white12,
                minHeight: 6,
              ),
            ),
            const SizedBox(height: 6),
            Text(
              _progressLabel(),
              style: const TextStyle(color: kTextMuted, fontSize: 12),
            ),
          ],
          const SizedBox(height: 16),
          SizedBox(
            width: double.infinity,
            child: ElevatedButton.icon(
              onPressed: _installing
                  ? null
                  : (_readyPath() != null
                      ? () => _installReady(_readyPath()!)
                      : _install),
              icon: _installing
                  ? const SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(
                          strokeWidth: 2, color: Colors.white),
                    )
                  : Icon(_readyPath() != null
                      ? Icons.install_mobile
                      : Icons.download, size: 19),
              label: Text(_installing
                  ? _progressLabel()
                  : (_readyPath() != null
                      ? 'Install update'
                      : 'Download & install')),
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
