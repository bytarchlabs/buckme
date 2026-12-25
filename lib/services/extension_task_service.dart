// The extension change in flight (install, update, remove), with its progress
// shown on screen and in a notification.
//
// An install is a download plus a bundle write, which can outlast the screen
// that started it: the notification keeps the state visible while the app is
// in the background, and the on-screen bar follows the same phases.

import 'dart:async';

import 'package:flutter/material.dart';

import 'package:buckme_savings/extensions/manager.dart';
import 'package:buckme_savings/extensions/registry.dart';
import 'package:buckme_savings/services/notification_service.dart';
import 'package:buckme_savings/widgets/extension_task_bar.dart';

/// One step of a task, as the bar and the notification show it.
class ExtensionTask {
  const ExtensionTask({
    required this.action,
    required this.name,
    required this.phase,
    this.progress,
    this.done = false,
    this.failed = false,
  });

  /// "Installing", "Updating" or "Uninstalling".
  final String action;
  final String name;
  final String phase;

  /// 0..1, or null while the step has no measurable progress.
  final double? progress;
  final bool done;
  final bool failed;

  String get title => '$action $name';

  ExtensionTask copyWith({String? phase, double? progress, bool? done, bool? failed}) =>
      ExtensionTask(
        action: action,
        name: name,
        phase: phase ?? this.phase,
        progress: progress ?? this.progress,
        done: done ?? this.done,
        failed: failed ?? this.failed,
      );
}

class ExtensionTaskService {
  ExtensionTaskService._();
  static final ExtensionTaskService instance = ExtensionTaskService._();

  /// The notification every change uses: one at a time, replaced in place.
  static const int notificationId = 9001;

  final ValueNotifier<ExtensionTask?> task = ValueNotifier<ExtensionTask?>(null);

  /// Set from main(): the root messenger the progress bar appears in.
  GlobalKey<ScaffoldMessengerState>? messengerKey;

  bool _busy = false;
  int _generation = 0;

  bool get busy => _busy;

  /// Installs or updates [listing]. Returns null, or a short error to show.
  Future<String?> install(RegistryListing listing, {bool update = false}) async {
    if (_busy) return 'Another extension is being changed';
    _busy = true;
    _begin(update ? 'Updating' : 'Installing', listing.manifest.name);
    try {
      await _step('Resolving the bundle', 0.1);
      final sources = await ExtensionRegistry.instance.downloadBundle(listing);
      await _step('Downloaded, installing', 0.6);
      final error = await ExtensionManager.instance.install(sources: sources);
      await _end(error == null ? 'Installed' : error, failed: error != null);
      return error;
    } catch (_) {
      await _end('Could not download that extension', failed: true);
      return 'Could not download that extension';
    } finally {
      _busy = false;
    }
  }

  /// Installs already-read [sources] (a sample or a picked bundle). Returns
  /// null, or a short error to show.
  Future<String?> installSources(Map<String, String> sources, String name) async {
    if (_busy) return 'Another extension is being changed';
    _busy = true;
    _begin('Installing', name);
    try {
      await _step('Writing the bundle', 0.5);
      final error = await ExtensionManager.instance.install(sources: sources);
      await _end(error == null ? 'Installed' : error, failed: error != null);
      return error;
    } catch (_) {
      await _end('Could not install it', failed: true);
      return 'Could not install it';
    } finally {
      _busy = false;
    }
  }

  /// Removes the extension [id]. Returns null, or a short error to show.
  Future<String?> uninstall(String id, String name) async {
    if (_busy) return 'Another extension is being changed';
    _busy = true;
    _begin('Uninstalling', name);
    try {
      await _step('Removing its files', 0.4);
      await ExtensionManager.instance.uninstall(id);
      await _end('Uninstalled');
      return null;
    } catch (_) {
      await _end('Could not remove it', failed: true);
      return 'Could not remove it';
    } finally {
      _busy = false;
    }
  }

  void _begin(String action, String name) {
    _generation++;
    task.value = ExtensionTask(
        action: action, name: name, phase: 'Starting', progress: 0);
    _showBar();
    unawaited(_showNotification());
  }

  Future<void> _step(String phase, double progress) async {
    final current = task.value;
    if (current == null) return;
    task.value = current.copyWith(phase: phase, progress: progress);
    await _showNotification();
  }

  Future<void> _end(String phase, {bool failed = false}) async {
    final current = task.value;
    if (current == null) return;
    final generation = _generation;
    task.value = current.copyWith(
        phase: phase, progress: 1, done: true, failed: failed);
    await _showNotification();
    await Future<void>.delayed(const Duration(seconds: 2));
    if (generation != _generation) return;
    task.value = null;
    _hideBar();
    await NotificationService.instance.cancel(notificationId);
  }

  Future<void> _showNotification() async {
    final current = task.value;
    if (current == null) return;
    await NotificationService.instance.extensionProgress(
      id: ExtensionTaskService.notificationId,
      title: current.title,
      body: current.phase,
      progress: current.done ? 100 : ((current.progress ?? 0) * 100).round(),
      indeterminate: !current.done && current.progress == null,
      ongoing: !current.done,
    );
  }

  void _showBar() {
    final messenger = messengerKey?.currentState;
    if (messenger == null) return;
    messenger.clearSnackBars();
    messenger.showSnackBar(const SnackBar(
      duration: Duration(days: 1),
      backgroundColor: Color(0xFF161616),
      behavior: SnackBarBehavior.fixed,
      content: ExtensionTaskBar(),
    ));
  }

  void _hideBar() {
    messengerKey?.currentState?.hideCurrentSnackBar();
  }
}
