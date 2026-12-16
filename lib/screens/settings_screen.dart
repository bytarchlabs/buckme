import 'package:flutter/material.dart';
import 'package:buckme_savings/theme/app_theme.dart';
import 'package:buckme_savings/storage/user_prefs.dart';
import 'package:buckme_savings/widgets/app_toast.dart';

class SettingsScreen extends StatefulWidget {
  const SettingsScreen({super.key});

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  String _bank = '';
  bool _notifications = true;
  bool _biometric = false;
  double _checkingLimit = 100000;
  double _savingsGoal = 0;
  String _apiKey = '';
  String _apiModel = '';
  bool _cloudOcr = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final bank = await UserPrefs.getBankName();
    final limit = await UserPrefs.getCheckingLimit();
    final goal = await UserPrefs.getSavingsGoal();
    final key = await UserPrefs.getApiKey();
    final model = await UserPrefs.getApiModel();
    final cloud = await UserPrefs.getCloudOcrEnabled();
    if (mounted) setState(() {
      _bank = bank;
      _checkingLimit = limit;
      _savingsGoal = goal;
      _apiKey = key;
      _apiModel = model;
      _cloudOcr = cloud;
    });
  }

  Future<void> _changeBank(String v) async {
    await UserPrefs.saveBankName(v);
    if (mounted) {
      setState(() => _bank = v);
      AppToast.success(context, 'Bank updated');
    }
  }

  Future<void> _clearData() async {
    await UserPrefs.clearAll();
    if (mounted) {
      setState(() {
        _bank = '';
        _checkingLimit = 100000;
        _savingsGoal = 0;
        _apiKey = '';
        _apiModel = '';
        _cloudOcr = false;
      });
      AppToast.info(context, 'Data cleared');
    }
  }

  Future<void> _editApiKey() async {
    final ctrl = TextEditingController(text: _apiKey);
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
      await UserPrefs.saveApiKey(v);
      if (mounted) {
        setState(() => _apiKey = v);
        AppToast.success(context, 'API key saved');
      }
    }
  }

  Future<void> _editApiModel() async {
    final ctrl = TextEditingController(text: _apiModel);
    final v = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: AppTheme.card,
        title: const Text('Model name', style: TextStyle(color: AppTheme.textDark)),
        content: TextField(
          controller: ctrl,
          style: const TextStyle(color: AppTheme.textDark),
          decoration: const InputDecoration(hintText: 'e.g. gpt-4o-mini'),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
          TextButton(onPressed: () => Navigator.pop(ctx, ctrl.text.trim()), child: const Text('Save')),
        ],
      ),
    );
    if (v != null) {
      await UserPrefs.saveApiModel(v);
      if (mounted) {
        setState(() => _apiModel = v);
        AppToast.success(context, 'Model saved');
      }
    }
  }

  Future<void> _editCheckingLimit() async {
    final ctrl = TextEditingController(text: _checkingLimit.toStringAsFixed(0));
    final v = await showDialog<double>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: AppTheme.card,
        title: const Text('Set Checking Limit', style: TextStyle(color: AppTheme.textDark)),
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
      await UserPrefs.saveCheckingLimit(v);
      if (mounted) {
        setState(() => _checkingLimit = v);
        AppToast.success(context, 'Checking limit updated');
      }
    }
  }

  Future<void> _editSavingsGoal() async {
    final ctrl = TextEditingController(text: _savingsGoal.toStringAsFixed(0));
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
      await UserPrefs.saveSavingsGoal(v);
      if (mounted) {
        setState(() => _savingsGoal = v);
        AppToast.success(context, 'Savings goal updated');
      }
    }
  }

  @override
  Widget build(BuildContext context) {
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
                value: _bank.isEmpty ? null : _bank,
                hint: const Text('Select', style: TextStyle(color: AppTheme.textMuted)),
                underline: const SizedBox.shrink(),
                dropdownColor: AppTheme.card,
                style: const TextStyle(color: AppTheme.textDark),
                items: const [
                  DropdownMenuItem(value: 'Belize Bank', child: Text('Belize Bank')),
                ],
                onChanged: (v) { if (v != null) _changeBank(v); },
              ),
            ),
            _Tile(
              icon: Icons.person,
              title: 'Cardholder',
              trailing: Text(_bank.isEmpty ? 'USER' : _bank.toUpperCase(), style: const TextStyle(color: AppTheme.textMuted)),
            ),
            const SizedBox(height: 8),
            _Section(title: 'Preferences'),
            _SwitchTile(
              icon: Icons.notifications,
              title: 'Notifications',
              value: _notifications,
              onChanged: (v) => setState(() => _notifications = v),
            ),
            _SwitchTile(
              icon: Icons.fingerprint,
              title: 'Biometric unlock',
              value: _biometric,
              onChanged: (v) => setState(() => _biometric = v),
            ),
            const SizedBox(height: 8),
            _Section(title: 'Limits & Goals'),
            _Tile(
              icon: Icons.credit_card,
              title: 'Checking limit',
              trailing: Text('\$${_checkingLimit.toStringAsFixed(0)}', style: const TextStyle(color: AppTheme.textMuted)),
              onTap: _editCheckingLimit,
            ),
            _Tile(
              icon: Icons.flag,
              title: 'Savings goal',
              trailing: Text(_savingsGoal > 0 ? '\$${_savingsGoal.toStringAsFixed(0)}' : 'Not set', style: const TextStyle(color: AppTheme.textMuted)),
              onTap: _editSavingsGoal,
            ),
            const SizedBox(height: 8),
            _Section(title: 'Cloud AI (bytarch)'),
            _SwitchTile(
              icon: Icons.cloud_outlined,
              title: 'Use cloud OCR when online',
              value: _cloudOcr,
              onChanged: (v) async {
                await UserPrefs.saveCloudOcrEnabled(v);
                if (mounted) setState(() => _cloudOcr = v);
              },
            ),
            _Tile(
              icon: Icons.key,
              title: 'API key',
              trailing: Text(_apiKey.isEmpty ? 'Not set' : '••••${_apiKey.length > 4 ? _apiKey.substring(_apiKey.length - 4) : ''}', style: const TextStyle(color: AppTheme.textMuted)),
              onTap: _editApiKey,
            ),
            _Tile(
              icon: Icons.smart_toy_outlined,
              title: 'Model',
              trailing: Text(_apiModel.isEmpty ? 'Not set' : _apiModel, style: const TextStyle(color: AppTheme.textMuted)),
              onTap: _editApiModel,
            ),
            const SizedBox(height: 8),
            _Section(title: 'Data'),
            _Tile(
              icon: Icons.delete_outline,
              title: 'Clear saved data',
              onTap: _clearData,
              trailing: const Icon(Icons.chevron_right, color: AppTheme.textMuted),
            ),
            const SizedBox(height: 8),
            _Section(title: 'About'),
            _Tile(
              icon: Icons.info_outline,
              title: 'Version',
              trailing: const Text('1.0.0', style: TextStyle(color: AppTheme.textMuted)),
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
  final Widget? trailing;
  final VoidCallback? onTap;
  const _Tile({required this.icon, required this.title, this.trailing, this.onTap});

  @override
  Widget build(BuildContext context) {
    return Card(
      color: AppTheme.card,
      child: ListTile(
        leading: Icon(icon, color: AppTheme.primary),
        title: Text(title, style: const TextStyle(color: AppTheme.textDark)),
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
        activeThumbColor: AppTheme.primary,
        onChanged: onChanged,
      ),
    );
  }
}