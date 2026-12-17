import 'dart:async';

import 'package:flutter/material.dart';
import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:buckme_savings/theme/app_theme.dart';

/// Small "Offline" pill shown on map pages when the device has no network.
///
/// It listens to connectivity itself so any screen can drop it in without
/// duplicating the subscription logic.
class OfflineChip extends StatefulWidget {
  final EdgeInsets margin;

  const OfflineChip({super.key, this.margin = EdgeInsets.zero});

  @override
  State<OfflineChip> createState() => _OfflineChipState();
}

class _OfflineChipState extends State<OfflineChip> {
  bool _offline = false;
  StreamSubscription<List<ConnectivityResult>>? _sub;

  @override
  void initState() {
    super.initState();
    Connectivity().checkConnectivity().then((results) {
      if (!mounted) return;
      setState(() => _offline = results.contains(ConnectivityResult.none));
    });
    _sub = Connectivity().onConnectivityChanged.listen((results) {
      if (!mounted) return;
      setState(() => _offline = results.contains(ConnectivityResult.none));
    });
  }

  @override
  void dispose() {
    _sub?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return IgnorePointer(
      child: AnimatedOpacity(
        opacity: _offline ? 1 : 0,
        duration: const Duration(milliseconds: 250),
        child: Container(
          margin: widget.margin,
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
          decoration: BoxDecoration(
            color: AppTheme.warning.withValues(alpha: 0.18),
            borderRadius: BorderRadius.circular(20),
            border: Border.all(color: AppTheme.warning.withValues(alpha: 0.5)),
          ),
          child: const Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.cloud_off, size: 13, color: AppTheme.warning),
              SizedBox(width: 5),
              Text('Offline',
                  style: TextStyle(
                      color: AppTheme.warning,
                      fontSize: 11,
                      fontWeight: FontWeight.w600)),
            ],
          ),
        ),
      ),
    );
  }
}
