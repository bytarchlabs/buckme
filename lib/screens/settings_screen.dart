import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:buckme_savings/theme/app_theme.dart';
import 'package:buckme_savings/data/app_data.dart';
import 'package:buckme_savings/widgets/app_toast.dart';
import 'package:buckme_savings/services/bytarch_client.dart';
import 'package:buckme_savings/services/friend_service.dart';
import 'package:buckme_savings/services/notification_service.dart';
import 'package:buckme_savings/services/bus_reminder_service.dart';
import 'package:buckme_savings/services/receipt_store.dart';
import 'package:buckme_savings/services/offline_router.dart';
import 'package:buckme_savings/services/chat_media_service.dart';
import 'package:buckme_savings/widgets/username_dialog.dart';

class SettingsScreen extends StatefulWidget {
  const SettingsScreen({super.key});

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  bool _biometric = false;

  List<BytArchModel> _models = [];
  bool _loadingModels = false;
  String? _modelError;
  final TextEditingController _modelSearch = TextEditingController();
  bool _sheetInitialized = false;
  bool _sheetOpen = false;
  String _appVersion = '1.0.1';
  bool _roadGraphReady = false;
  int _roadGraphBytes = 0;
  int? _mediaBytes;
  bool _preparingRoadGraph = false;
  double _roadGraphProgress = 0;
  String _roadGraphMessage = '';

  @override
  void initState() {
    super.initState();
    _loadVersion();
    _loadRoadGraph();
    _loadMediaBytes();
  }

  /// Total bytes of chat media on this phone.
  Future<void> _loadMediaBytes() async {
    final bytes = await ChatMediaService.instance.totalBytes();
    if (!mounted) return;
    setState(() => _mediaBytes = bytes);
  }

  /// Chat media usage and cleanup: shows how much room the photos, voice
  /// notes and files take, and drops the ones no message refers to anymore.
  Future<void> _manageChatMedia() async {
    final total = await ChatMediaService.instance.totalBytes();
    final used = await ChatMediaService.instance.usedBytes();
    if (!mounted) return;
    final orphan = total - used;
    final confirmed = await showModalBottomSheet<bool>(
      context: context,
      backgroundColor: AppTheme.card,
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text('Chat media',
                  style: TextStyle(
                      color: AppTheme.textDark,
                      fontSize: 17,
                      fontWeight: FontWeight.w800)),
              const SizedBox(height: 8),
              _mediaLine('On this phone', _formatBytes(total)),
              _mediaLine('Used by messages', _formatBytes(used)),
              _mediaLine('No longer needed', _formatBytes(orphan < 0 ? 0 : orphan)),
              const SizedBox(height: 12),
              SizedBox(
                width: double.infinity,
                child: FilledButton.icon(
                  onPressed: orphan <= 0
                      ? null
                      : () => Navigator.pop(ctx, true),
                  style: FilledButton.styleFrom(
                      backgroundColor: AppTheme.primary),
                  icon: const Icon(Icons.cleaning_services_outlined,
                      size: 18),
                  label: Text(orphan <= 0
                      ? 'Nothing to clean up'
                      : 'Free up ${_formatBytes(orphan)}'),
                ),
              ),
            ],
          ),
        ),
      ),
    );
    if (confirmed != true || !mounted) return;
    final dropped = await ChatMediaService.instance.cleanOrphans();
    await _loadMediaBytes();
    if (!mounted) return;
    AppToast.success(context,
        dropped > 0 ? 'Removed $dropped file${dropped == 1 ? '' : 's'}' : 'Nothing to remove');
  }

  Widget _mediaLine(String label, String value) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 3),
        child: Row(
          children: [
            Expanded(
                child: Text(label,
                    style: const TextStyle(
                        color: AppTheme.textMuted, fontSize: 12.5))),
            Text(value,
                style: const TextStyle(
                    color: AppTheme.textDark,
                    fontSize: 12.5,
                    fontWeight: FontWeight.w700)),
          ],
        ),
      );

  /// Reads whether the offline road graph is already stored on the phone.
  Future<void> _loadRoadGraph() async {
    final ready = await offlineRouterInstance.isReady();
    final bytes = ready ? await offlineRouterInstance.sizeBytes() : 0;
    if (!mounted) return;
    setState(() {
      _roadGraphReady = ready;
      _roadGraphBytes = bytes;
    });
  }

  /// Downloads and compiles the road graph once, with progress on the tile.
  Future<void> _prepareRoadGraph() async {
    if (_preparingRoadGraph) return;
    setState(() {
      _preparingRoadGraph = true;
      _roadGraphProgress = 0;
      _roadGraphMessage = 'Starting';
    });
    try {
      final changed = await offlineRouterInstance.prepare(
        region: 'central-america/belize',
        // Already downloaded: re-check the source for a newer road map.
        force: _roadGraphReady,
        onProgress: (fraction, message) {
          if (!mounted) return;
          setState(() {
            _roadGraphProgress = fraction;
            _roadGraphMessage = message;
          });
        },
      );
      await _loadRoadGraph();
      if (!mounted) return;
      final switched = await context
          .read<AppData>()
          .applyRoutingMode(roadGraphReady: _roadGraphReady);
      if (!mounted) return;
      if (switched) {
        AppToast.success(context,
            'Offline road map ready · routing now runs on this phone');
      } else {
        AppToast.success(
            context, changed ? 'Offline road map ready' : 'Road map is up to date');
      }
    } catch (e) {
      if (mounted) AppToast.warning(context, 'Road map download failed: $e');
    } finally {
      if (mounted) setState(() => _preparingRoadGraph = false);
    }
  }

  Future<void> _loadVersion() async {
    final info = await PackageInfo.fromPlatform();
    if (!mounted) return;
    setState(() => _appVersion = info.version);
  }

  /// Human size for the road map tile ("12.3 MB").
  static String _formatBytes(int bytes) {
    if (bytes <= 0) return '0 B';
    if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(0)} KB';
    return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
  }

  @override
  Widget build(BuildContext context) {
    final data = context.watch<AppData>();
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
                const Text('Settings', style: TextStyle(fontSize: 20, fontWeight: FontWeight.bold, color: AppTheme.textDark)),
              ],
            ),
            const SizedBox(height: 16),
            _Section(title: 'Account'),
            _Tile(
              icon: Icons.account_balance,
              title: 'Bank',
              trailing: DropdownButton<String>(
                value: data.bank.isEmpty ? null : data.bank,
                hint: const Text('Select', style: TextStyle(color: AppTheme.textMuted)),
                underline: const SizedBox.shrink(),
                dropdownColor: AppTheme.card,
                style: const TextStyle(color: AppTheme.textDark),
                items: const [
                  DropdownMenuItem(value: 'Belize Bank', child: Text('Belize Bank')),
                ],
                onChanged: (v) {
                  if (v != null) {
                    data.setBank(v);
                    AppToast.success(context, 'Bank updated');
                  }
                },
              ),
            ),
            _Tile(
              icon: Icons.person,
              title: 'Cardholder',
              trailing: Text(data.bank.isEmpty ? 'USER' : data.bank.toUpperCase(), style: const TextStyle(color: AppTheme.textMuted)),
            ),
            _Tile(
              icon: Icons.alternate_email,
              title: 'Username',
              trailing: Text(
                data.userHandle.isEmpty ? 'Not set' : '@${data.userHandle}',
                style: TextStyle(
                    color: data.userHandle.isEmpty
                        ? AppTheme.textMuted
                        : AppTheme.savings),
              ),
              onTap: () => _editUsername(context, data),
            ),
            const SizedBox(height: 8),
            _Section(title: 'Preferences'),
            _SwitchTile(
              icon: Icons.notifications,
              title: 'Notifications',
              value: data.notificationsEnabled,
              onChanged: (v) async {
                await data.setNotificationsEnabled(v);
                if (v) {
                  await NotificationService.instance.requestPermission();
                }
              },
            ),
            _SwitchTile(
              icon: Icons.near_me,
              title: 'Nearby bus & ATM alerts',
              value: data.nearbyAlerts,
              onChanged: (v) => data.setNearbyAlerts(v),
            ),
            _Tile(
              icon: Icons.alt_route,
              title: 'Map routing',
              subtitle: data.offlineRouting
                  ? 'On this phone (road map) · works offline'
                  : data.routingChosen
                      ? 'Online (OSRM)'
                      : _roadGraphReady
                          ? 'Automatic · road map on this phone'
                          : 'Automatic · online until the road map is downloaded',
              trailing: DropdownButton<String>(
                value: data.routingChosen
                    ? (data.offlineRouting ? 'phone' : 'online')
                    : 'auto',
                underline: const SizedBox.shrink(),
                dropdownColor: AppTheme.card,
                style: const TextStyle(color: AppTheme.textDark, fontSize: 12),
                items: const [
                  DropdownMenuItem(value: 'auto', child: Text('Automatic')),
                  DropdownMenuItem(value: 'phone', child: Text('On this phone')),
                  DropdownMenuItem(value: 'online', child: Text('Online')),
                ],
                onChanged: (v) async {
                  if (v == null) return;
                  await data.setOfflineRouting(v == 'auto' ? null : v == 'phone');
                  if (!mounted) return;
                  if (v == 'phone' && !_roadGraphReady) {
                    AppToast.info(context,
                        'Download the road map below to route without internet');
                  } else {
                    AppToast.success(
                        context,
                        v == 'auto'
                            ? 'Automatic routing'
                            : v == 'phone'
                                ? 'Routing on this phone'
                                : 'Routing online');
                  }
                },
              ),
            ),
            _Tile(
              icon: _roadGraphReady ? Icons.download_done : Icons.download,
              title: 'Offline road map',
              subtitle: _preparingRoadGraph
                  ? '$_roadGraphMessage · ${(_roadGraphProgress * 100).round()}%'
                  : _roadGraphReady
                      ? 'On this phone · ${_formatBytes(_roadGraphBytes)}'
                      : 'Belize roads · download once, then route without internet',
              trailing: _preparingRoadGraph
                  ? SizedBox(
                      width: 22,
                      height: 22,
                      child: CircularProgressIndicator(
                        strokeWidth: 2.5,
                        value: _roadGraphProgress > 0 ? _roadGraphProgress : null,
                        color: AppTheme.primary,
                      ),
                    )
                  : _roadGraphReady
                      ? const Icon(Icons.check_circle, color: AppTheme.savings)
                      : const Icon(Icons.chevron_right, color: AppTheme.textMuted),
              // Tapping when ready re-checks for road updates.
              onTap: _preparingRoadGraph ? null : _prepareRoadGraph,
            ),
            _Tile(
              icon: Icons.notifications_active,
              title: 'Send test notification',
              trailing: const Icon(Icons.chevron_right, color: AppTheme.textMuted),
              onTap: () async {
                final granted = await NotificationService.instance.areEnabled();
                if (granted == false) {
                  await NotificationService.instance.requestPermission();
                  if (!context.mounted) return;
                  AppToast.warning(context, 'Enable notifications for BuckMe first');
                  return;
                }
                await NotificationService.instance.test();
                if (context.mounted) AppToast.success(context, 'Test notification sent');
              },
            ),
            _Tile(
              icon: Icons.alarm,
              title: 'Bus reminders',
              trailing: const Icon(Icons.chevron_right, color: AppTheme.textMuted),
              onTap: () => Navigator.pushNamed(context, '/reminders'),
            ),
            _Tile(
              icon: Icons.photo_library_outlined,
              title: 'Chat media',
              subtitle: _mediaBytes == null
                  ? 'Photos, voice notes and files sent in chats'
                  : '${_formatBytes(_mediaBytes!)} on this phone',
              trailing: const Icon(Icons.chevron_right, color: AppTheme.textMuted),
              onTap: _manageChatMedia,
            ),
            _SwitchTile(
              icon: Icons.fingerprint,
              title: 'Biometric unlock',
              value: _biometric,
              onChanged: (v) => setState(() => _biometric = v),
            ),
            _Tile(
              icon: Icons.lock_outline,
              title: 'App lock (PIN)',
              trailing: Text(data.appLockEnabled ? 'On' : 'Off', style: const TextStyle(color: AppTheme.textMuted)),
              onTap: () => _configurePin(context, data),
            ),
            const SizedBox(height: 8),
            _Section(title: 'Goals'),
            _Tile(
              icon: Icons.emoji_events,
              title: 'Goals & challenges',
              trailing: const Icon(Icons.chevron_right, color: AppTheme.textMuted),
              onTap: () => Navigator.pushNamed(context, '/goals-plus'),
            ),
            _SwitchTile(
              icon: Icons.child_care,
              title: 'Kiddo mode',
              value: data.kiddoMode,
              onChanged: (v) => data.setKiddoMode(v),
            ),
            _Tile(
              icon: Icons.flag,
              title: 'Savings goal',
              trailing: Text(data.savingsGoal > 0 ? '\$${data.savingsGoal.toStringAsFixed(0)}' : 'Not set', style: const TextStyle(color: AppTheme.textMuted)),
              onTap: () => _editSavingsGoal(context, data),
            ),
            const SizedBox(height: 8),
            _Section(title: 'On-device models'),
            _Tile(
              icon: Icons.memory,
              title: 'On-device models',
              subtitle: 'Download or delete Needle 3, Mirage, Whistle',
              trailing: const Icon(Icons.chevron_right, color: AppTheme.textMuted),
              onTap: () => Navigator.pushNamed(context, '/models'),
            ),
            _Tile(
              icon: Icons.smart_toy_outlined,
              title: 'Chat model (local LLM)',
              subtitle: 'Pick a small model to write Ask BuckMe replies',
              trailing: const Icon(Icons.chevron_right, color: AppTheme.textMuted),
              onTap: () => Navigator.pushNamed(context, '/chat-model'),
            ),
            const SizedBox(height: 8),
            _Section(title: 'AI features'),
            _Tile(
              icon: Icons.chat_bubble_outline,
              title: 'Ask BuckMe',
              subtitle: 'Chat about your savings data',
              trailing: const Icon(Icons.chevron_right, color: AppTheme.textMuted),
              onTap: () => Navigator.pushNamed(context, '/ask-buck'),
            ),
            _Tile(
              icon: Icons.auto_awesome,
              title: 'AI Tools',
              subtitle: 'Coach, budget snap, smart receipts',
              trailing: const Icon(Icons.chevron_right, color: AppTheme.textMuted),
              onTap: () => Navigator.pushNamed(context, '/ai-tools'),
            ),
            _Tile(
              icon: Icons.lightbulb_outline,
              title: 'AI tips',
              subtitle: 'Daily money tips written by your local model',
              trailing: const Icon(Icons.chevron_right, color: AppTheme.textMuted),
              onTap: () => Navigator.pushNamed(context, '/tips'),
            ),
            const SizedBox(height: 8),
            _Section(title: 'Friends & sharing'),
            _Tile(
              icon: Icons.people_outline,
              title: 'Friends',
              subtitle: 'Share stories at ATMs & terminals over peer-to-peer',
              trailing: const Icon(Icons.chevron_right, color: AppTheme.textMuted),
              onTap: () => Navigator.pushNamed(context, '/friends'),
            ),
            const SizedBox(height: 8),
            _Section(title: 'Cloud AI (bytarch)'),
            _SwitchTile(
              icon: Icons.currency_exchange,
              title: 'Round-up savings',
              value: data.roundUpEnabled,
              onChanged: (v) => data.setRoundUpEnabled(v),
            ),
            _SwitchTile(
              icon: Icons.cloud_outlined,
              title: 'Use cloud OCR when online',
              value: data.cloudOcr,
              onChanged: (v) => data.setCloudOcr(v),
            ),
            _Tile(
              icon: Icons.key,
              title: 'API key',
              trailing: Text(data.apiKey.isEmpty ? 'Not set' : '••••${data.apiKey.length > 4 ? data.apiKey.substring(data.apiKey.length - 4) : ''}', style: const TextStyle(color: AppTheme.textMuted)),
              onTap: () => _editApiKey(context, data),
            ),
            _Tile(
              icon: Icons.smart_toy_outlined,
              title: 'Model',
              trailing: Text(data.apiModel.isEmpty ? 'Not set' : data.apiModel, style: const TextStyle(color: AppTheme.textMuted)),
              onTap: () => _selectModel(context, data),
            ),
            const SizedBox(height: 8),
            _Section(title: 'Data'),
            _Tile(
              icon: Icons.receipt_long,
              title: 'Receipt Box',
              trailing: const Icon(Icons.chevron_right, color: AppTheme.textMuted),
              onTap: () => Navigator.pushNamed(context, '/receipts'),
            ),
            _Tile(
              icon: Icons.cloud_download,
              title: 'Offline map packs',
              subtitle: 'Download tiles to explore without internet',
              trailing: const Icon(Icons.chevron_right, color: AppTheme.textMuted),
              onTap: () => Navigator.pushNamed(context, '/offline-packs'),
            ),
            _Tile(
              icon: Icons.delete_outline,
              title: 'Clear saved data',
              onTap: () => _clearData(context, data),
              trailing: const Icon(Icons.chevron_right, color: AppTheme.textMuted),
            ),
            _Tile(
              icon: Icons.backup,
              title: 'Export & backup',
              subtitle: 'Save and restore all your BuckMe data',
              trailing: const Icon(Icons.chevron_right, color: AppTheme.textMuted),
              onTap: () => Navigator.pushNamed(context, '/backup'),
            ),
            const SizedBox(height: 8),
            _Section(title: 'Extensions'),
            _Tile(
              icon: Icons.extension_outlined,
              title: 'Extensions',
              subtitle: 'Small Dart apps that run inside BuckMe',
              trailing: const Icon(Icons.chevron_right, color: AppTheme.textMuted),
              onTap: () => Navigator.pushNamed(context, '/extensions'),
            ),
            const SizedBox(height: 8),
            const SizedBox(height: 8),
            const SizedBox(height: 8),
            _Section(title: 'About'),
            _Tile(
              icon: Icons.system_update,
              title: 'Software updates',
              trailing: const Icon(Icons.chevron_right, color: AppTheme.textMuted),
              onTap: () => Navigator.pushNamed(context, '/updates'),
            ),
            _Tile(
              icon: Icons.info_outline,
              title: 'Version',
              trailing: Text(_appVersion, style: TextStyle(color: AppTheme.textMuted)),
              onTap: () => Navigator.pushNamed(context, '/updates'),
            ),
            _Tile(
              icon: Icons.privacy_tip_outlined,
              title: 'Privacy policy',
              onTap: () {},
              trailing: const Icon(Icons.chevron_right, color: AppTheme.textMuted),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _clearData(BuildContext context, AppData data) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: AppTheme.card,
        title: const Row(
          children: [
            Icon(Icons.warning_amber_rounded, color: AppTheme.warning),
            SizedBox(width: 8),
            Expanded(
              child: Text('Clear all saved data?',
                  style: TextStyle(color: AppTheme.textDark, fontSize: 18)),
            ),
          ],
        ),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'This cannot be undone. The following will be erased:',
              style: TextStyle(color: AppTheme.textDark, fontSize: 14),
            ),
            const SizedBox(height: 12),
            ...[
              'Your bank and account setup',
              'Checking and savings balances (back to \$0)',
              'Your savings goal',
              'All transactions and spending history',
              'API key, selected model and cloud OCR setting',
              'Notification and nearby alert preferences',
              'Scheduled bus reminders and alerts',
            ].map(
              (item) => Padding(
                padding: const EdgeInsets.only(bottom: 6),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Padding(
                      padding: EdgeInsets.only(top: 6, right: 8),
                      child: Icon(Icons.circle, size: 5, color: AppTheme.warning),
                    ),
                    Expanded(
                      child: Text(item,
                          style: const TextStyle(
                              color: AppTheme.textMuted, fontSize: 13)),
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 10),
            Container(
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: AppTheme.warning.withValues(alpha: 0.1),
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: AppTheme.warning.withValues(alpha: 0.35)),
              ),
              child: const Text(
                'After clearing, BuckMe returns to the first-run setup screen.',
                style: TextStyle(color: AppTheme.warning, fontSize: 12),
              ),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel',
                style: TextStyle(color: AppTheme.textMuted)),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Clear everything',
                style: TextStyle(color: AppTheme.warning, fontWeight: FontWeight.bold)),
          ),
        ],
      ),
    );
    if (confirmed != true) return;

    await NotificationService.instance.cancelAll();
    await BusReminderService.instance.cancelAll();
    await ReceiptStore.instance.clear();
    await data.clearAll();
    if (!mounted) return;
    AppToast.info(context, 'Data cleared');
    Navigator.of(context).pushNamedAndRemoveUntil('/onboarding', (_) => false);
  }

  Future<void> _editApiKey(BuildContext context, AppData data) async {
    final ctrl = TextEditingController(text: data.apiKey);
    final v = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: AppTheme.card,
        title: const Text('API Key (bytarch)', style: TextStyle(color: AppTheme.textDark)),
        content: TextField(
          controller: ctrl,
          style: const TextStyle(color: AppTheme.textDark),
          decoration: const InputDecoration(hintText: 'bsk_...'),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
          TextButton(onPressed: () => Navigator.pop(ctx, ctrl.text.trim()), child: const Text('Save')),
        ],
      ),
    );
    if (v != null) {
      await data.setApiKey(v);
      if (!mounted) return;
      AppToast.success(context, 'API key saved');
    }
  }

  void _selectModel(BuildContext context, AppData data) {
    _modelSearch.clear();
    _models = [];
    _modelError = null;
    _sheetInitialized = false;
    _sheetOpen = true;
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => StatefulBuilder(
        builder: (ctx, setSheetState) {
          if (!_sheetInitialized) {
            _sheetInitialized = true;
            WidgetsBinding.instance.addPostFrameCallback((_) {
              if (mounted && _sheetOpen) _loadModelsForSheet(setSheetState);
            });
          }
          final query = _modelSearch.text.trim().toLowerCase();
          final visible = query.isEmpty
              ? _models
              : _models
                  .where((m) => m.id.toLowerCase().contains(query) || (m.ownedBy ?? '').toLowerCase().contains(query))
                  .toList();
          return Container(
            height: MediaQuery.of(ctx).size.height * 0.78,
            decoration: const BoxDecoration(
              color: AppTheme.bg,
              borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
            ),
            child: Column(
              children: [
                const SizedBox(height: 10),
                Container(width: 40, height: 4, decoration: BoxDecoration(color: AppTheme.locked, borderRadius: BorderRadius.circular(2))),
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 14, 12, 8),
                  child: Row(
                    children: [
                      const Icon(Icons.smart_toy_outlined, color: AppTheme.primary),
                      const SizedBox(width: 10),
                      const Expanded(
                        child: Text('Select Model', style: TextStyle(color: AppTheme.textDark, fontSize: 17, fontWeight: FontWeight.bold)),
                      ),
                      IconButton(
                        tooltip: 'Refresh models',
                        onPressed: () => _loadModelsForSheet(setSheetState, force: true),
                        icon: const Icon(Icons.refresh, color: AppTheme.textMuted),
                      ),
                      IconButton(
                        onPressed: () => Navigator.pop(ctx),
                        icon: const Icon(Icons.close, color: AppTheme.textMuted),
                      ),
                    ],
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                  child: TextField(
                    controller: _modelSearch,
                    onChanged: (_) => setSheetState(() {}),
                    style: const TextStyle(color: AppTheme.textDark),
                    decoration: InputDecoration(
                      hintText: 'Search models',
                      hintStyle: const TextStyle(color: AppTheme.textMuted),
                      prefixIcon: const Icon(Icons.search, color: AppTheme.textMuted),
                      filled: true,
                      fillColor: AppTheme.card,
                      border: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: BorderSide.none),
                    ),
                  ),
                ),
                Expanded(
                  child: _loadingModels
                      ? const Center(child: CircularProgressIndicator(color: AppTheme.primary))
                      : _modelError != null
                          ? Center(
                              child: Padding(
                                padding: const EdgeInsets.all(24),
                                child: Column(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    const Icon(Icons.cloud_off, color: AppTheme.warning, size: 36),
                                    const SizedBox(height: 12),
                                    Text(_modelError!, textAlign: TextAlign.center, style: const TextStyle(color: AppTheme.textMuted, fontSize: 13)),
                                    const SizedBox(height: 12),
                                    ElevatedButton.icon(
                                      onPressed: () => _loadModelsForSheet(setSheetState, force: true),
                                      icon: const Icon(Icons.refresh, size: 16),
                                      label: const Text('Retry'),
                                      style: ElevatedButton.styleFrom(backgroundColor: AppTheme.primary, foregroundColor: Colors.white),
                                    ),
                                  ],
                                ),
                              ),
                            )
                          : visible.isEmpty
                              ? const Center(child: Text('No matching models', style: TextStyle(color: AppTheme.textMuted)))
                              : ListView.separated(
                                  padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
                                  itemCount: visible.length,
                                  separatorBuilder: (_, __) => const SizedBox(height: 8),
                                  itemBuilder: (_, i) {
                                    final m = visible[i];
                                    final selected = data.apiModel == m.id;
                                    return ListTile(
                                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                                      tileColor: AppTheme.card,
                                      leading: Icon(selected ? Icons.check_circle : Icons.circle_outlined, color: selected ? AppTheme.savings : AppTheme.textMuted),
                                      title: Text(m.id, style: const TextStyle(color: AppTheme.textDark, fontSize: 14, fontWeight: FontWeight.w600)),
                                      subtitle: (m.ownedBy != null && m.ownedBy!.isNotEmpty)
                                          ? Text(m.ownedBy!, style: const TextStyle(color: AppTheme.textMuted, fontSize: 11))
                                          : null,
                                      onTap: () async {
                                        await data.setApiModel(m.id);
                                        if (ctx.mounted) Navigator.pop(ctx);
                                        if (context.mounted) AppToast.success(context, 'Model set to ${m.id}');
                                      },
                                    );
                                  },
                                ),
                ),
              ],
            ),
          );
        },
      ),
    ).whenComplete(() => _sheetOpen = false);
  }

  void _loadModelsForSheet(StateSetter setSheetState, {bool force = false}) {
    if (_loadingModels && !force) return;
    if (_models.isNotEmpty && !force) return;
    final apiKey = AppData.instance.apiKey;
    if (apiKey.trim().isEmpty) {
      setSheetState(() {
        _models = [];
        _loadingModels = false;
        _modelError = 'Add your BytArch API key first';
      });
      return;
    }
    setSheetState(() {
      _loadingModels = true;
      _modelError = null;
    });
    BytArchClient.fetchModels(apiKey).then((models) {
      if (!mounted || !_sheetOpen) return;
      setSheetState(() {
        _models = models;
        _loadingModels = false;
        if (models.isEmpty) _modelError = 'No models available for this key';
      });
    }).catchError((e) {
      if (!mounted || !_sheetOpen) return;
      setSheetState(() {
        _loadingModels = false;
        _modelError = e.toString().replaceFirst('Exception: ', '');
      });
    });
  }

  /// Edits the user's handle, the @name friends see for them.
  Future<void> _editUsername(BuildContext context, AppData data) async {
    final v = await showUsernameDialog(context);
    if (v == null || !context.mounted) return;
    await data.setUserHandle(v);
    // Share the new handle with friends right away.
    unawaited(FriendService.instance.publishPresence());
    if (context.mounted) AppToast.success(context, 'You are @$v');
  }

  Future<void> _configurePin(BuildContext context, AppData data) async {
    final ctrl = TextEditingController(text: data.appPin);
    final v = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: AppTheme.card,
        title: const Text('App lock PIN', style: TextStyle(color: AppTheme.textDark)),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Text('Enter a 4-digit PIN, or leave blank to turn off app lock.',
                style: TextStyle(color: AppTheme.textMuted, fontSize: 12)),
            const SizedBox(height: 12),
            TextField(
              controller: ctrl,
              autofocus: true,
              keyboardType: TextInputType.number,
              obscureText: true,
              maxLength: 4,
              style: const TextStyle(color: AppTheme.textDark),
              decoration: const InputDecoration(prefixIcon: Icon(Icons.lock, color: AppTheme.textMuted)),
            ),
          ],
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
          TextButton(
            onPressed: () {
              final pin = ctrl.text.trim();
              if (pin.isEmpty || (pin.length == 4 && int.tryParse(pin) != null)) {
                Navigator.pop(ctx, pin);
              }
            },
            child: const Text('Save'),
          ),
        ],
      ),
    );
    if (v == null) return;
    await data.setAppPin(v);
    if (!mounted) return;
    AppToast.success(context, v.isEmpty ? 'App lock disabled' : 'PIN set — lock active on next launch');
  }

  Future<void> _editSavingsGoal(BuildContext context, AppData data) async {
    final ctrl = TextEditingController(text: data.savingsGoal.toStringAsFixed(0));
    final v = await showDialog<double>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: AppTheme.card,
        title: const Text('Set Savings Goal', style: TextStyle(color: AppTheme.textDark)),
        content: TextField(
          controller: ctrl,
          keyboardType: TextInputType.number,
          style: const TextStyle(color: AppTheme.textDark),
          decoration: const InputDecoration(prefixText: '\$ '),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
          TextButton(onPressed: () {
            final p = double.tryParse(ctrl.text);
            if (p != null && p > 0) Navigator.pop(ctx, p);
          }, child: const Text('Save')),
        ],
      ),
    );
    if (v != null) {
      await data.setSavingsGoal(v);
      if (!mounted) return;
      AppToast.success(context, 'Savings goal updated');
    }
  }
}

class _Section extends StatelessWidget {
  final String title;
  const _Section({required this.title});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(4, 8, 4, 6),
      child: Text(title, style: const TextStyle(color: AppTheme.primary, fontWeight: FontWeight.bold, fontSize: 13, letterSpacing: 0.5)),
    );
  }
}

class _Tile extends StatelessWidget {
  final IconData icon;
  final String title;
  final String? subtitle;
  final Widget? trailing;
  final VoidCallback? onTap;
  const _Tile({required this.icon, required this.title, this.subtitle, this.trailing, this.onTap});

  @override
  Widget build(BuildContext context) {
    return Card(
      color: AppTheme.card,
      child: ListTile(
        leading: Icon(icon, color: AppTheme.primary),
        title: Text(title, style: const TextStyle(color: AppTheme.textDark)),
        subtitle: subtitle == null ? null : Text(subtitle!, style: const TextStyle(color: AppTheme.textMuted, fontSize: 12)),
        trailing: trailing,
        onTap: onTap,
      ),
    );
  }
}

class _SwitchTile extends StatelessWidget {
  final IconData icon;
  final String title;
  final bool value;
  final ValueChanged<bool> onChanged;
  const _SwitchTile({required this.icon, required this.title, required this.value, required this.onChanged});

  @override
  Widget build(BuildContext context) {
    return Card(
      color: AppTheme.card,
      child: SwitchListTile(
        secondary: Icon(icon, color: AppTheme.primary),
        title: Text(title, style: const TextStyle(color: AppTheme.textDark)),
        value: value,
        activeColor: AppTheme.primary,
        onChanged: onChanged,
      ),
    );
  }
}
