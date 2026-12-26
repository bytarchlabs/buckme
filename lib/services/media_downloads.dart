// Media downloads: episodes and movies saved to the device so they play
// offline (CloudStream's downloads tab).
//
// The file transfer itself is Android's DownloadManager (see
// background_downloader.dart and MainActivity.kt), which keeps running when
// the app is closed and shows its own notification. This service keeps the
// list (title, episode, poster, progress) in SharedPreferences and polls the
// system download ids while the app is open.

import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'background_downloader.dart';

/// One media file being (or already) downloaded.
class MediaDownload {
  MediaDownload({
    required this.id,
    required this.titleName,
    required this.titleUrl,
    required this.providerId,
    required this.entryName,
    required this.url,
    required this.fileName,
    this.posterUrl = '',
    this.headers = const {},
    this.downloadId = 0,
    this.state = 'queued',
    this.received = 0,
    this.total = 0,
    this.createdAt = 0,
    this.playlist = false,
    this.localPath = '',
    this.error = '',
  });

  final String id;
  final String titleName;
  final String titleUrl;
  final String providerId;
  final String entryName;
  final String url;
  final String fileName;
  final String posterUrl;
  final Map<String, String> headers;
  int downloadId;
  String state;

  /// For HLS downloads: segments done / segments total (bytes otherwise).
  int received;
  int total;
  final int createdAt;

  /// True when this is an HLS download handled by the foreground service.
  final bool playlist;

  /// The merged file path, reported by the HLS service when done.
  String localPath;

  /// Why the download failed, when known.
  String error;

  bool get isDone => state == 'success';

  bool get isActive => !isDone && state != 'failed';

  double get progress =>
      total > 0 ? (received / total).clamp(0.0, 1.0).toDouble() : 0.0;

  Map<String, dynamic> toJson() => <String, dynamic>{
        'id': id,
        'titleName': titleName,
        'titleUrl': titleUrl,
        'providerId': providerId,
        'entryName': entryName,
        'url': url,
        'fileName': fileName,
        'posterUrl': posterUrl,
        'headers': headers,
        'downloadId': downloadId,
        'state': state,
        'received': received,
        'total': total,
        'createdAt': createdAt,
        'playlist': playlist,
        'localPath': localPath,
        'error': error,
      };

  factory MediaDownload.fromJson(Map<String, dynamic> m) {
    final rawHeaders = m['headers'];
    final headers = <String, String>{};
    if (rawHeaders is Map) {
      for (final e in rawHeaders.entries) {
        headers[e.key.toString()] = e.value.toString();
      }
    }
    return MediaDownload(
      id: (m['id'] ?? '').toString(),
      titleName: (m['titleName'] ?? '').toString(),
      titleUrl: (m['titleUrl'] ?? '').toString(),
      providerId: (m['providerId'] ?? '').toString(),
      entryName: (m['entryName'] ?? '').toString(),
      url: (m['url'] ?? '').toString(),
      fileName: (m['fileName'] ?? '').toString(),
      posterUrl: (m['posterUrl'] ?? '').toString(),
      headers: headers,
      downloadId: (m['downloadId'] as num?)?.toInt() ?? 0,
      state: (m['state'] ?? 'queued').toString(),
      received: (m['received'] as num?)?.toInt() ?? 0,
      total: (m['total'] as num?)?.toInt() ?? 0,
      createdAt: (m['createdAt'] as num?)?.toInt() ?? 0,
      playlist: m['playlist'] == true,
      localPath: (m['localPath'] ?? '').toString(),
      error: (m['error'] ?? '').toString(),
    );
  }
}

class MediaDownloads extends ChangeNotifier {
  MediaDownloads._();

  static final MediaDownloads instance = MediaDownloads._();

  static const String _storageKey = 'media_downloads';
  static const String folder = 'media';

  final List<MediaDownload> _items = [];
  Timer? _poll;
  bool _loaded = false;

  List<MediaDownload> get items => List.unmodifiable(_items);

  bool get hasActive => _items.any((item) => item.isActive);

  /// True for HLS/DASH playlists. HLS is downloaded segment by segment by the
  /// foreground service; DASH is not downloadable yet.
  static bool isPlaylist(String url) {
    final path = url.toLowerCase().split('?').first;
    return path.endsWith('.m3u8') ||
        path.endsWith('.mpd') ||
        path.contains('manifest/dash') ||
        path.endsWith('master.txt');
  }

  /// True for a DASH manifest, which the HLS service cannot fetch.
  static bool isDash(String url) {
    final path = url.toLowerCase().split('?').first;
    return path.endsWith('.mpd') || path.contains('manifest/dash');
  }

  /// True for HLS playlists.
  static bool isHls(String url) {
    final path = url.toLowerCase().split('?').first;
    return path.endsWith('.m3u8') || path.endsWith('master.txt');
  }

  /// Whether [url] can be saved offline with its audio: DASH and the separate
  /// video-only/audio-only renditions cannot (no muxer here).
  static bool canDownload(String url, [String label = '']) {
    if (url.isEmpty) return false;
    if (isDash(url)) return false;
    final text = label.toLowerCase();
    if (text.contains('video only') ||
        text.contains('audio only') ||
        text.contains('youtube audio')) {
      return false;
    }
    return true;
  }

  /// A file name for the entry: the title and episode, sanitized, with the
  /// url's extension (mp4 when unknown).
  static String suggestFileName(String title, String entry, String url) {
    final ext = () {
      final path = url.split('?').first;
      final dot = path.lastIndexOf('.');
      if (dot < 0 || dot < path.length - 8) return 'mp4';
      final found = path.substring(dot + 1).toLowerCase();
      return RegExp(r'^[a-z0-9]{2,5}$').hasMatch(found) ? found : 'mp4';
    }();
    final base = '$title $entry'
        .replaceAll(RegExp(r'[^A-Za-z0-9 _-]'), '')
        .trim()
        .replaceAll(RegExp(r'\s+'), '_');
    final stamp = DateTime.now().millisecondsSinceEpoch;
    final short = base.length > 60 ? base.substring(0, 60) : base;
    final stem = short.isEmpty ? 'media' : short;
    // An HLS file's extension is decided by the service (.ts or .mp4).
    if (isPlaylist(url)) return '${stem}_$stamp';
    return '${stem}_$stamp.$ext';
  }

  Future<void> load() async {
    if (_loaded) return;
    _loaded = true;
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_storageKey);
      if (raw != null && raw.isNotEmpty) {
        final decoded = jsonDecode(raw);
        if (decoded is List) {
          for (final item in decoded) {
            if (item is Map) {
              _items.add(
                  MediaDownload.fromJson(Map<String, dynamic>.from(item)));
            }
          }
        }
      }
    } catch (_) {}
    notifyListeners();
    if (hasActive) unawaited(refresh());
  }

  Future<void> _save() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(
          _storageKey, jsonEncode([for (final item in _items) item.toJson()]));
    } catch (_) {}
  }

  /// Queues [url] (the already resolved stream url) for download. Returns the
  /// item, or null when it is already downloading/queued.
  Future<MediaDownload?> add({
    required String titleName,
    required String titleUrl,
    required String providerId,
    required String entryName,
    required String url,
    required Map<String, String> headers,
    String posterUrl = '',
  }) async {
    await load();
    if (!canDownload(url)) return null;
    final existing = _items.where(
        (item) => item.titleUrl == titleUrl && item.entryName == entryName && item.isActive);
    if (existing.isNotEmpty) return null;
    final item = MediaDownload(
      id: '${DateTime.now().microsecondsSinceEpoch}',
      titleName: titleName,
      titleUrl: titleUrl,
      providerId: providerId,
      entryName: entryName,
      url: url,
      fileName: suggestFileName(titleName, entryName, url),
      posterUrl: posterUrl,
      headers: headers,
      createdAt: DateTime.now().millisecondsSinceEpoch,
      playlist: isPlaylist(url),
    );
    _items.insert(0, item);
    notifyListeners();
    await _start(item);
    await _save();
    return item;
  }

  Future<void> _start(MediaDownload item) async {
    if (item.playlist) {
      final id = await BackgroundDownloader.instance.enqueueHls(
        id: item.id,
        url: item.url,
        fileName: item.fileName,
        title: 'BuckMe: ${item.titleName}',
        folder: folder,
        headers: item.headers,
      );
      item.state = id == null ? 'failed' : 'queued';
    } else {
      final id = await BackgroundDownloader.instance.enqueue(
        url: item.url,
        fileName: item.fileName,
        title: 'BuckMe: ${item.titleName}',
        folder: folder,
        headers: item.headers,
      );
      if (id == null) {
        item.state = 'failed';
      } else {
        item.downloadId = id;
        item.state = 'queued';
      }
    }
    _ensurePoll();
    notifyListeners();
  }

  void _ensurePoll() {
    if (!hasActive) {
      _poll?.cancel();
      _poll = null;
      return;
    }
    _poll ??= Timer.periodic(const Duration(seconds: 2), (_) {
      unawaited(refresh());
    });
  }

  /// Reads the system download state for every active item.
  Future<void> refresh() async {
    var changed = false;
    for (final item in _items) {
      if (!item.isActive) continue;
      try {
        int received;
        int total;
        String state;
        if (item.playlist) {
          final status =
              await BackgroundDownloader.instance.hlsStatus(item.id);
          state = status.state == 'cancelled' ? 'failed' : status.state;
          received = status.received;
          total = status.total;
          if (status.path != null && status.path!.isNotEmpty) {
            item.localPath = status.path!;
          }
          item.error = status.error ?? '';
        } else {
          if (item.downloadId == 0) continue;
          final status =
              await BackgroundDownloader.instance.status(item.downloadId);
          state = status.state;
          received = status.received;
          total = status.total;
        }
        if (item.state != state ||
            item.received != received ||
            item.total != total) {
          item.state = state;
          item.received = received;
          item.total = total;
          changed = true;
        }
      } catch (_) {}
    }
    if (changed) {
      notifyListeners();
      await _save();
    }
    _ensurePoll();
  }

  /// The local file path of a finished download, or null.
  Future<String?> pathFor(MediaDownload item) async {
    if (item.playlist) {
      return item.localPath.isEmpty ? null : item.localPath;
    }
    if (item.downloadId == 0) return null;
    try {
      return await BackgroundDownloader.instance
          .localPath(item.downloadId, item.fileName, folder: folder);
    } catch (_) {
      return null;
    }
  }

  /// Cancels and deletes one download (file included).
  Future<void> remove(MediaDownload item) async {
    _items.remove(item);
    notifyListeners();
    await _save();
    if (item.playlist) {
      await BackgroundDownloader.instance.hlsDelete(
          id: item.id,
          path: item.localPath.isEmpty ? null : item.localPath);
    } else {
      await BackgroundDownloader.instance.delete(
        id: item.downloadId == 0 ? null : item.downloadId,
        fileName: item.fileName,
        folder: folder,
      );
    }
    _ensurePoll();
  }

  /// Deletes every finished download.
  Future<void> clearFinished() async {
    final finished = [for (final item in _items) if (item.isDone) item];
    for (final item in finished) {
      await remove(item);
    }
  }
}
