// Automatic extension updates.
//
// While the app is open the registry index is polled continuously (every
// 30 seconds, each url stamped with ?v=<timestamp> so no CDN cache can serve
// an old index), and the moment its version fingerprint changes the full
// listing is fetched and the newest release of every installed extension is
// installed. A slower full check stays as a fallback for repos without an
// index. In the background WorkManager runs the same check on its own
// schedule, since Android caps background work.
//
// Failures are silent: a marketplace check that cannot run right now must
// never disturb the user, and the next check picks it up.

import 'dart:async';
import 'dart:convert';

import 'package:flutter/widgets.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import 'package:buckme_savings/extensions/manager.dart';
import 'package:buckme_savings/extensions/registry.dart';

/// The result of checking one installed extension for a newer release.
///
/// A null [listing] means no update was found. [error] is non-empty when the
/// check itself could not be completed (offline, bad index); the UI can then
/// offer a retry instead of claiming the extension is up to date.
class ExtensionUpdateInfo {
  const ExtensionUpdateInfo({this.listing, this.error = ''});

  final RegistryListing? listing;
  final String error;

  bool get hasUpdate => listing != null;
}

class ExtensionUpdateService with WidgetsBindingObserver {
  ExtensionUpdateService._();
  static final ExtensionUpdateService instance =
      ExtensionUpdateService._();

  static const _lastCheckKey = 'extension_last_update_check';

  /// The realtime poll of the registry indexes: a changed index means a new
  /// extension release was published.
  static const Duration _pollInterval = Duration(seconds: 30);

  /// The full check (GitHub listings) as a fallback for repos whose index
  /// cannot be read.
  static const Duration _checkInterval = Duration(minutes: 10);
  static const Duration _resumeInterval = Duration(minutes: 2);

  Timer? _pollTimer;
  Timer? _checkTimer;
  bool _checking = false;
  bool _polling = false;
  bool _observing = false;

  /// The last version fingerprint per repo index.
  final Map<String, String> _fingerprints = <String, String>{};

  /// Called once at app start. Checks immediately when the last check is
  /// stale, then keeps checking while the app is open.
  Future<void> start() async {
    if (!_observing) {
      _observing = true;
      WidgetsBinding.instance.addObserver(this);
    }
    await maybeCheck();
    _startTimers();
  }

  void _startTimers() {
    _pollTimer ??= Timer.periodic(_pollInterval, (_) {
      unawaited(pollNow());
    });
    _checkTimer ??= Timer.periodic(_checkInterval, (_) {
      unawaited(checkNow());
    });
  }

  void _stopTimers() {
    _pollTimer?.cancel();
    _pollTimer = null;
    _checkTimer?.cancel();
    _checkTimer = null;
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      unawaited(maybeCheck());
      _startTimers();
    } else if (state == AppLifecycleState.paused) {
      // No polling in the background: WorkManager owns that.
      _stopTimers();
    }
  }

  /// Checks now if the last check is older than [_resumeInterval]: called at
  /// start and whenever the app comes back to the foreground, so an update
  /// published in the meantime is installed without the user doing anything.
  Future<void> maybeCheck() async {
    final prefs = await SharedPreferences.getInstance();
    final last = DateTime.tryParse(prefs.getString(_lastCheckKey) ?? '');
    if (last == null || DateTime.now().difference(last) >= _resumeInterval) {
      await checkNow();
    }
  }

  void stop() {
    _stopTimers();
    if (_observing) {
      WidgetsBinding.instance.removeObserver(this);
      _observing = false;
    }
  }

  /// Polls every registry index. The url carries a `?v=<timestamp>` so the
  /// CDN cache in front of raw.githubusercontent never answers with an old
  /// copy: every poll sees the published index as it is now. When the
  /// version fingerprint changed (a new release was published) the full
  /// check runs immediately.
  Future<void> pollNow() async {
    if (_polling || _checking) return;
    _polling = true;
    try {
      final repos = await ExtensionRegistry.instance.repos();
      final stamp = DateTime.now().millisecondsSinceEpoch;
      var changed = false;
      final client = http.Client();
      try {
        for (final repo in repos) {
          final url = Uri.parse(
              'https://raw.githubusercontent.com/$repo/main/index.json?v=$stamp');
          final response = await client.get(url, headers: <String, String>{
            'Accept': 'application/json',
            'Cache-Control': 'no-cache',
          }).timeout(const Duration(seconds: 10));
          if (response.statusCode != 200) continue;
          final fingerprint = _fingerprint(response.body);
          final previous = _fingerprints[repo];
          _fingerprints[repo] = fingerprint;
          if (previous != null && previous != fingerprint) changed = true;
        }
      } finally {
        client.close();
      }
      debugPrint('extension poll: changed=$changed');
      if (changed) await checkNow();
    } catch (e) {
      debugPrint('extension poll failed: $e');
      // Offline or a bad index: the full check still runs on its timer.
    } finally {
      _polling = false;
    }
  }

  /// The published id@version pairs of an index, so an index that only
  /// changed its timestamp does not trigger a check.
  static String _fingerprint(String body) {
    try {
      final decoded = jsonDecode(body);
      if (decoded is! Map) return body.length.toString();
      final extensions = decoded['extensions'];
      if (extensions is! List) return body.length.toString();
      final parts = <String>[];
      for (final entry in extensions) {
        if (entry is! Map) continue;
        parts.add('${entry['id']}@${entry['version']}');
      }
      parts.sort();
      return parts.join(',');
    } catch (_) {
      return body.length.toString();
    }
  }

  /// Checks one installed extension against the registry and returns its
  /// newest release when that release is newer than the installed version.
  /// Used by the extension's own settings page, so a user can update without
  /// waiting for an automatic check.
  Future<ExtensionUpdateInfo> checkForUpdate(String extensionId) async {
    final installed = ExtensionManager.instance.byId(extensionId);
    if (installed == null) {
      return const ExtensionUpdateInfo(
          error: 'This extension is not installed');
    }
    try {
      final (listings, errors) =
          await ExtensionRegistry.instance.fetchListings();
      final candidates = listings
          .where((listing) => listing.manifest.id == extensionId)
          .toList()
        ..sort((a, b) => ExtensionRegistry.compareVersions(
            b.manifest.version, a.manifest.version));
      if (candidates.isEmpty) {
        return errors.isEmpty
            ? const ExtensionUpdateInfo()
            : const ExtensionUpdateInfo(
                error: 'Could not check for updates. Try again.');
      }
      final newest = candidates.first;
      if (ExtensionRegistry.compareVersions(
              newest.manifest.version, installed.manifest.version) >
          0) {
        return ExtensionUpdateInfo(listing: newest);
      }
      return const ExtensionUpdateInfo();
    } catch (_) {
      return const ExtensionUpdateInfo(
          error: 'Could not check for updates. Try again.');
    }
  }

  /// One update check across all configured repos. Returns how many
  /// extensions were updated.
  Future<int> checkNow() async {
    if (_checking) return 0;
    _checking = true;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_lastCheckKey, DateTime.now().toIso8601String());
      final (listings, errors) =
          await ExtensionRegistry.instance.fetchListings();
      debugPrint('extension update: ${listings.length} listing(s), '
          '${errors.length} repo error(s)');
      if (listings.isEmpty) return 0;
      final manager = ExtensionManager.instance;
      await manager.reload();
      var updated = 0;
      for (final ext in manager.installed) {
        final candidates = listings
            .where((l) => l.manifest.id == ext.manifest.id)
            .toList()
          ..sort((a, b) => ExtensionRegistry.compareVersions(
              b.manifest.version, a.manifest.version));
        if (candidates.isEmpty) continue;
        final newest = candidates.first;
        if (ExtensionRegistry.compareVersions(
                newest.manifest.version, ext.manifest.version) >
            0) {
          debugPrint('extension update: ${ext.manifest.id} '
              '${ext.manifest.version} -> ${newest.manifest.version}');
          try {
            final sources =
                await ExtensionRegistry.instance.downloadBundle(newest);
            final error = await manager.install(sources: sources);
            if (error == null) {
              updated++;
            } else {
              debugPrint('extension update: install failed: $error');
            }
          } on Exception catch (e) {
            // One bad release must not stop the others.
            debugPrint('extension update: download failed: $e');
          } catch (e) {
            // Same for unexpected download failures.
            debugPrint('extension update: download failed: $e');
          }
        }
      }
      debugPrint('extension update: installed $updated');
      return updated;
    } catch (e) {
      debugPrint('extension update: check failed: $e');
      return 0;
    } finally {
      _checking = false;
    }
  }
}
