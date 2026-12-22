// Chat media management.
//
// Voice notes, photos and files sent in a chat live in the app's documents
// directory under chat_media/. This service knows which files the message
// store still refers to, how much room they take, and drops the orphans
// (media whose message was deleted, or whose file vanished from disk).

import 'dart:io';

import 'package:path_provider/path_provider.dart';

import 'package:buckme_savings/data/app_data.dart';
import 'package:buckme_savings/models/message.dart';

class ChatMediaService {
  ChatMediaService._();
  static final ChatMediaService instance = ChatMediaService._();

  /// The chat media directory, created on demand.
  Future<Directory> mediaDir() async {
    final dir = await getApplicationDocumentsDirectory();
    final media = Directory(
        '${dir.path}${Platform.pathSeparator}chat_media');
    if (!await media.exists()) {
      await media.create(recursive: true);
    }
    return media;
  }

  /// Moves a picked file into chat media storage and returns the new path.
  /// The original (in a temp cache) can be cleaned up by the caller.
  Future<String> importFile(String sourcePath, String kind) async {
    final source = File(sourcePath);
    if (!await source.exists()) return sourcePath;
    final dir = await mediaDir();
    final ext = sourcePath.contains('.')
        ? sourcePath.substring(sourcePath.lastIndexOf('.'))
        : '';
    final name =
        '${kind}_${DateTime.now().millisecondsSinceEpoch}$ext';
    final target = '${dir.path}${Platform.pathSeparator}$name';
    try {
      return await source.copy(target).then((f) => f.path);
    } catch (_) {
      return sourcePath;
    }
  }

  /// Total bytes of every chat media file on disk.
  Future<int> totalBytes() async {
    try {
      final dir = await mediaDir();
      var total = 0;
      await for (final entity in dir.list()) {
        if (entity is File) {
          try {
            total += await entity.length();
          } catch (_) {}
        }
      }
      return total;
    } catch (_) {
      return 0;
    }
  }

  /// Bytes used by media that a stored message still points at.
  Future<int> usedBytes() async {
    final referenced = <String>{};
    for (final m in AppData.instance.messages) {
      if (m.attachmentPath.isNotEmpty) {
        referenced.add(m.attachmentPath);
      }
    }
    var total = 0;
    for (final path in referenced) {
      try {
        total += await File(path).length();
      } catch (_) {}
    }
    return total;
  }

  /// Deletes media files no message refers to. Returns how many were dropped.
  Future<int> cleanOrphans() async {
    final referenced = <String>{};
    for (final m in AppData.instance.messages) {
      if (m.attachmentPath.isNotEmpty) {
        referenced.add(m.attachmentPath);
      }
    }
    var dropped = 0;
    try {
      final dir = await mediaDir();
      await for (final entity in dir.list()) {
        if (entity is! File) continue;
        if (referenced.contains(entity.path)) continue;
        try {
          await entity.delete();
          dropped++;
        } catch (_) {}
      }
    } catch (_) {}
    return dropped;
  }

  /// Deletes the media of specific messages (called when a conversation is
  /// deleted, so files do not linger after their messages are gone).
  Future<void> deleteMediaFor(Iterable<DirectMessage> messages) async {
    for (final m in messages) {
      final path = m.attachmentPath;
      if (path.isEmpty) continue;
      // Only files inside chat_media/ are ours to delete.
      try {
        final dir = await mediaDir();
        if (!path.startsWith(dir.path)) continue;
        final f = File(path);
        if (await f.exists()) await f.delete();
      } catch (_) {}
    }
  }
}
