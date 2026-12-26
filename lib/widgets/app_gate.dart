import 'dart:async';

import 'package:flutter/material.dart';
import 'package:buckme_savings/data/app_data.dart';
import 'package:buckme_savings/screens/lock_screen.dart';
import 'package:buckme_savings/services/extension_update_service.dart';
import 'package:buckme_savings/services/tip_service.dart';

/// Locks the app when a PIN is configured. Re-locks after the app has been in
/// the background for more than a minute.
class AppGate extends StatefulWidget {
  final Widget child;
  const AppGate({super.key, required this.child});

  @override
  State<AppGate> createState() => _AppGateState();
}

class _AppGateState extends State<AppGate> with WidgetsBindingObserver {
  bool _locked = AppData.instance.appLockEnabled;
  DateTime? _pausedAt;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused || state == AppLifecycleState.detached) {
      _pausedAt = DateTime.now();
    } else if (state == AppLifecycleState.resumed) {
      final paused = _pausedAt;
      if (AppData.instance.appLockEnabled &&
          paused != null &&
          DateTime.now().difference(paused) > const Duration(minutes: 1)) {
        setState(() => _locked = true);
      }
      _pausedAt = null;
      // A new day may have started while the app was in the background:
      // let the local model write its daily tip.
      TipService.instance.maybeAutoTip();
      // Extension updates published while away install themselves.
      unawaited(ExtensionUpdateService.instance.maybeCheck());
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_locked && AppData.instance.appLockEnabled) {
      return LockScreen(
        pin: AppData.instance.appPin,
        onUnlocked: () => setState(() => _locked = false),
      );
    }
    if (_locked) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) setState(() => _locked = false);
      });
    }
    return widget.child;
  }
}
