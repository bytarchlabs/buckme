import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:file_picker/file_picker.dart';
import 'package:buckme_savings/data/app_data.dart';
import 'package:buckme_savings/theme/app_theme.dart';
import 'package:buckme_savings/services/backup_service.dart';
import 'package:buckme_savings/widgets/app_toast.dart';

/// Phase 5 export/backup screen: export all BuckMe data to a JSON file and
/// share it, or import a previously exported backup to restore everything.
class BackupScreen extends StatefulWidget {
  const BackupScreen({super.key});

  @override
  State<BackupScreen> createState() => _BackupScreenState();
}

class _BackupScreenState extends State<BackupScreen> {
  bool _exporting = false;
  bool _importing = false;

  Future<void> _export(AppData data) async {
    setState(() => _exporting = true);
    try {
      await BackupService.instance.export(data, context);
      if (mounted) AppToast.success(context, 'Backup shared');
    } catch (e) {
      if (mounted) AppToast.error(context, 'Export failed: $e');
    } finally {
      if (mounted) setState(() => _exporting = false);
    }
  }

  Future<void> _import() async {
    final result = await FilePicker.platform.pickFiles(
      type: FileType.any,
      allowedExtensions: ['json'],
    );
    if (result == null || result.files.single.path == null) return;

    setState(() => _importing = true);
    try {
      await BackupService.instance.import(
        context.read<AppData>(),
        result.files.single.path!,
      );
      if (mounted) {
        AppToast.success(context, 'Backup restored');
        Navigator.pop(context);
      }
    } catch (e) {
      if (mounted) AppToast.error(context, 'Import failed: $e');
    } finally {
      if (mounted) setState(() => _importing = false);
    }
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
                const Text('Export & Backup', style: TextStyle(fontSize: 20, fontWeight: FontWeight.bold, color: AppTheme.textDark)),
              ],
            ),
            const SizedBox(height: 24),
            _Section(title: 'Export'),
            const Text(
              'Export all your BuckMe data — balances, transactions, goals, '
              'round-ups, streaks, budgets, wishlist, recurring expenses, pledges, '
              'challenges, map notes, commute trips, receipts, and settings — '
              'into a single JSON file.',
              style: TextStyle(color: AppTheme.textMuted, fontSize: 14),
            ),
            const SizedBox(height: 16),
            _Tile(
              icon: Icons.share,
              title: 'Share backup',
              subtitle: 'Open the share sheet to save to Drive, email, etc.',
              trailing: const Icon(Icons.chevron_right, color: AppTheme.textMuted),
              onTap: () => _export(data),
              loading: _exporting,
            ),
            const SizedBox(height: 32),
            _Section(title: 'Restore'),
            const Text(
              'Import a previously exported BuckMe backup to restore all data '
              'on this device. This will merge receipts and overwrite other '
              'stored values.',
              style: TextStyle(color: AppTheme.textMuted, fontSize: 14),
            ),
            const SizedBox(height: 16),
            _Tile(
              icon: Icons.restore,
              title: 'Import backup',
              subtitle: 'Choose a .json backup file',
              trailing: const Icon(Icons.chevron_right, color: AppTheme.textMuted),
              onTap: _import,
              loading: _importing,
            ),
            const SizedBox(height: 32),
            _Section(title: 'Data at a glance'),
            _DataRow(label: 'Transactions', value: '${data.transactions.length}'),
            _DataRow(label: 'Receipts', value: 'in Receipt Box'),
            _DataRow(label: 'Map notes', value: '${data.mapNotes.length}'),
            _DataRow(label: 'Commute trips', value: '${data.commuteTrips.length}'),
            _DataRow(label: 'Wishlist items', value: '${data.wishlist.length}'),
            _DataRow(label: 'Challenges', value: '${data.challenges.length}'),
            const SizedBox(height: 24),
          ],
        ),
      ),
    );
  }
}

class _Section extends StatelessWidget {
  final String title;
  const _Section({required this.title});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Text(
        title,
        style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: AppTheme.accent),
      ),
    );
  }
}

class _Tile extends StatelessWidget {
  final IconData icon;
  final String title;
  final String? subtitle;
  final Widget? trailing;
  final VoidCallback? onTap;
  final bool loading;

  const _Tile({
    required this.icon,
    required this.title,
    this.subtitle,
    this.trailing,
    this.onTap,
    this.loading = false,
  });

  @override
  Widget build(BuildContext context) {
    return ListTile(
      contentPadding: const EdgeInsets.symmetric(vertical: 6),
      leading: Icon(icon, color: AppTheme.primary, size: 24),
      title: Text(title, style: const TextStyle(color: AppTheme.textDark, fontWeight: FontWeight.w600, fontSize: 15)),
      subtitle: subtitle != null ? Text(subtitle!, style: const TextStyle(color: AppTheme.textMuted, fontSize: 12)) : null,
      trailing: loading
          ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2))
          : trailing ?? const Icon(Icons.chevron_right, color: AppTheme.textMuted),
      onTap: loading ? null : onTap,
      enabled: !loading,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      tileColor: AppTheme.card,
    );
  }
}

class _DataRow extends StatelessWidget {
  final String label;
  final String value;
  const _DataRow({required this.label, required this.value});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        children: [
          Expanded(child: Text(label, style: const TextStyle(color: AppTheme.textMuted, fontSize: 13))),
          Text(value, style: const TextStyle(color: AppTheme.textDark, fontSize: 13, fontWeight: FontWeight.w600)),
        ],
      ),
    );
  }
}
