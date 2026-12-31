import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:package_info_plus/package_info_plus.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'dart:convert';

import 'package:buckme_savings/widgets/app_toast.dart';
import 'package:buckme_savings/services/notification_service.dart';

/// The latest publicly released APK, as reported by GitHub Releases.
class AppUpdate {
  final String version;
  final String tag;
  final String apkUrl;
  final String? notes;
  final DateTime? publishedAt;
  final String? pageUrl;

  const AppUpdate({
    required this.version,
    required this.tag,
    required this.apkUrl,
    this.notes,
    this.publishedAt,
    this.pageUrl,
  });
}

/// Checks GitHub Releases for a newer BuckMe APK, downloads it and hands it
/// to Android's installer. The repo is public, so no token is required.
class UpdateService {
  UpdateService._();
  static final UpdateService instance = UpdateService._();

  static const String owner = 'bytarchlabs';
  static const String repo = 'buckme';
  static const String releasesPage =
      'https://github.com/$owner/$repo/releases';
  static const String _api =
      'https://api.github.com/repos/$owner/$repo/releases/latest';
  static const String _channel = 'com.bytarch.buckme_savings/updater';
  static const String _lastCheckKey = 'buckme_last_update_check';
  static const String _downloadPathKey = 'buckme_update_download_path';
  static const String _downloadVersionKey = 'buckme_update_download_version';

  /// Re-check while the app stays open, so a release published mid-session is
  /// picked up without a restart. The GitHub API allows 60 calls an hour per
  /// address unauthenticated, so this stays well under that.
  static const Duration _checkInterval = Duration(minutes: 30);

  final MethodChannel _method = const MethodChannel(_channel);
  Timer? _timer;
  PackageInfo? _info;

  // ---- download state (also polled by the updates extension) ----
  bool downloading = false;
  String? downloadVersion;
  int downloadReceived = 0;
  int downloadTotal = 0;
  String? downloadPath;
  String? downloadError;
  DateTime? _lastNotify;

  Map<String, dynamic> downloadState() => {
        'downloading': downloading,
        'version': downloadVersion,
        'received': downloadReceived,
        'total': downloadTotal,
        'progress': downloadTotal > 0
            ? (downloadReceived / downloadTotal).clamp(0.0, 1.0)
            : 0.0,
        'path': downloadPath,
        'error': downloadError,
      };

  Future<void> _notifyDownload(String version) async {
    final percent = downloadTotal > 0
        ? ((downloadReceived / downloadTotal) * 100).clamp(0, 100).round()
        : 0;
    final mb = (downloadReceived / (1024 * 1024)).toStringAsFixed(1);
    await NotificationService.instance.appUpdateProgress(
      title: 'Downloading update $version',
      body: downloadTotal > 0 ? '$percent%  ·  $mb MB' : '$mb MB',
      progress: percent,
      indeterminate: downloadTotal <= 0,
      ongoing: true,
    );
  }

  Future<PackageInfo> get info async {
    final cached = _info;
    if (cached != null) return cached;
    final value = await PackageInfo.fromPlatform();
    _info = value;
    return value;
  }

  /// Queries the latest GitHub release and returns it only when it is newer
  /// than the installed version and has an APK attached.
  Future<AppUpdate?> checkLatest() async {
    try {
      final current = await info;
      // A timestamped url so no cache in front of the API serves an old
      // "latest release".
      final api = Uri.parse(
          '$_api?v=${DateTime.now().millisecondsSinceEpoch}');
      final res = await http.get(
        api,
        headers: {
          'User-Agent': 'BuckMe/${current.version}',
          'Accept': 'application/vnd.github+json',
        },
      ).timeout(const Duration(seconds: 12));
      if (res.statusCode != 200) return null;

      final data = jsonDecode(res.body) as Map<String, dynamic>;
      final tag = data['tag_name']?.toString() ?? '';
      final version = tag.replaceFirst(RegExp(r'^v'), '');

      final assets = (data['assets'] as List<dynamic>? ?? [])
          .whereType<Map<String, dynamic>>()
          .where((a) =>
              a['name']?.toString().toLowerCase().endsWith('.apk') == true)
          .toList();
      if (assets.isEmpty || version.isEmpty) return null;

      final apk = assets.first;
      if (!_isNewer(version, current.version)) return null;

      return AppUpdate(
        version: version,
        tag: tag,
        apkUrl: apk['browser_download_url']?.toString() ?? '',
        notes: data['body']?.toString(),
        publishedAt: DateTime.tryParse(data['published_at']?.toString() ?? ''),
        pageUrl: data['html_url']?.toString() ?? releasesPage,
      );
    } catch (_) {
      return null;
    }
  }

  /// Compares dotted versions ("1.0.2" > "1.0.1"). Release tags and Flutter
  /// build numbers use different scales, so only the version is compared.
  bool _isNewer(String latestVersion, String currentVersion) {
    final a = _numbers(latestVersion);
    final b = _numbers(currentVersion);
    final length = a.length > b.length ? a.length : b.length;
    for (var i = 0; i < length; i++) {
      final av = i < a.length ? a[i] : 0;
      final bv = i < b.length ? b[i] : 0;
      if (av != bv) return av > bv;
    }
    return false;
  }

  List<int> _numbers(String version) => version
      .split(RegExp(r'[^0-9]+'))
      .where((s) => s.isNotEmpty)
      .map((s) => int.tryParse(s) ?? 0)
      .toList();

  /// Downloads the APK into the app's cache directory, keeping the download
  /// state updated and an ongoing notification in the shade so the progress
  /// is visible in the foreground and in the background.
  Future<String> download(
    AppUpdate update, {
    void Function(int received, int total)? onProgress,
  }) async {
    final dir = await getApplicationCacheDirectory();
    final file = File('${dir.path}${Platform.pathSeparator}buckme-update.apk');
    final prefs = await SharedPreferences.getInstance();

    // A previous download of this same version is still on disk: reuse it so
    // reopening the updates screen (or the app) never downloads it again.
    if (await file.exists() &&
        prefs.getString(_downloadVersionKey) == update.version &&
        await file.length() > 100000) {
      final size = await file.length();
      downloading = false;
      downloadVersion = update.version;
      downloadReceived = size;
      downloadTotal = size;
      downloadPath = file.path;
      downloadError = null;
      return file.path;
    }

    downloading = true;
    downloadVersion = update.version;
    downloadReceived = 0;
    downloadTotal = 0;
    downloadPath = null;
    downloadError = null;
    _lastNotify = null;
    await _notifyDownload(update.version);

    if (await file.exists()) await file.delete();

    try {
      final request = http.Request('GET', Uri.parse(update.apkUrl))
        ..headers['User-Agent'] = 'BuckMe/${(await info).version}';
      final response = await http.Client().send(request).timeout(
            const Duration(minutes: 5),
          );
      if (response.statusCode != 200) {
        throw Exception('Download failed (${response.statusCode})');
      }

      downloadTotal = response.contentLength ?? 0;
      final sink = file.openWrite();
      try {
        await for (final chunk in response.stream) {
          sink.add(chunk);
          downloadReceived += chunk.length;
          onProgress?.call(downloadReceived, downloadTotal);
          final now = DateTime.now();
          if (_lastNotify == null ||
              now.difference(_lastNotify!) >
                  const Duration(milliseconds: 250)) {
            _lastNotify = now;
            unawaited(_notifyDownload(update.version));
          }
        }
      } finally {
        await sink.close();
      }

      final size = await file.length();
      if (size < 100000) throw Exception('Downloaded file is too small');
      downloadPath = file.path;
      downloading = false;
      await prefs.setString(_downloadVersionKey, update.version);
      await prefs.setString(_downloadPathKey, file.path);
      await NotificationService.instance.appUpdateProgress(
        title: 'Update ${update.version} downloaded',
        body: 'Installing\u2026',
        progress: 100,
        ongoing: true,
      );
      return file.path;
    } catch (e) {
      downloading = false;
      downloadError = '$e';
      await NotificationService.instance.appUpdateProgress(
        title: 'Update ${update.version} failed',
        body: 'Could not download the update',
        progress: 0,
        ongoing: false,
      );
      rethrow;
    }
  }

  Future<bool> canInstall() async {
    final granted = await _method.invokeMethod<bool>('canInstall');
    return granted ?? false;
  }

  Future<void> openInstallSettings() async {
    await _method.invokeMethod('openInstallSettings');
  }

  Future<void> install(String path) async {
    await _method.invokeMethod('install', {'path': path});
  }

  /// Restores a finished download after an app restart: the APK is still in
  /// the cache directory, so the updates screen can install it again without
  /// downloading it from scratch.
  Future<void> restoreDownload() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final version = prefs.getString(_downloadVersionKey);
      final path = prefs.getString(_downloadPathKey);
      if (version == null || path == null) return;
      final file = File(path);
      if (!await file.exists() || await file.length() < 100000) {
        await prefs.remove(_downloadPathKey);
        await prefs.remove(_downloadVersionKey);
        return;
      }
      final size = await file.length();
      downloadVersion = version;
      downloadPath = path;
      downloadReceived = size;
      downloadTotal = size;
      downloading = false;
      downloadError = null;
    } catch (_) {}
  }
  /// Called once shortly after app start. Does nothing unless a newer public
  /// release exists; then downloads and launches the installer automatically.
  /// Keeps re-checking while the app stays open.
  Future<void> autoCheckAndInstall(GlobalKey<NavigatorState> navKey) async {
    await restoreDownload();
    await _autoCheck(navKey);
    _timer ??= Timer.periodic(_checkInterval, (_) {
      unawaited(_autoCheck(navKey));
    });
  }

  Future<void> _autoCheck(GlobalKey<NavigatorState> navKey) async {
    final prefs = await SharedPreferences.getInstance();
    final last = DateTime.tryParse(prefs.getString(_lastCheckKey) ?? '');
    if (last != null && DateTime.now().difference(last) < _checkInterval) {
      return;
    }
    await prefs.setString(_lastCheckKey, DateTime.now().toIso8601String());

    final update = await checkLatest();
    if (update == null) return;
    final context = navKey.currentContext;
    if (context == null) return;

    AppToast.info(context, 'Update ${update.version} found — downloading…');
    try {
      final path = await download(update);
      if (!await canInstall()) {
        if (!context.mounted) return;
        _askForInstallPermission(context);
        return;
      }
      await install(path);
    } catch (_) {
      if (context.mounted) {
        AppToast.error(context, 'Could not download the update');
      }
    }
  }

  void _askForInstallPermission(BuildContext context) {
    showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: const Color(0xFF120B1C),
        title: const Text('Allow app updates',
            style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold)),
        content: const Text(
          'BuckMe needs permission to install the downloaded update. Turn on '
          '"Allow installing unknown apps" on the next screen.',
          style: TextStyle(color: Color(0xFFB8B2C0)),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Later'),
          ),
          TextButton(
            onPressed: () async {
              Navigator.pop(ctx);
              await openInstallSettings();
            },
            child: const Text('Open settings'),
          ),
        ],
      ),
    );
  }
}
