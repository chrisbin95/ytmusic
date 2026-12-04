import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

/// Manages temporary audio stream cache files used by `LockCachingAudioSource`.
class AudioCacheManager {
  AudioCacheManager._();

  static const String _cacheDirName = 'audio_cache';

  static Future<Directory> getCacheDirectory() async {
    final tempDir = await getTemporaryDirectory();
    final cacheDir = Directory(p.join(tempDir.path, _cacheDirName));
    if (!await cacheDir.exists()) {
      await cacheDir.create(recursive: true);
    }
    return cacheDir;
  }

  static Future<File> getCacheFileForTrack(String trackId) async {
    final dir = await getCacheDirectory();
    final safeId = trackId.replaceAll(RegExp(r'[^a-zA-Z0-9_-]'), '_');
    return File(p.join(dir.path, '$safeId.audio'));
  }

  static Future<int> getCacheSizeBytes() async {
    final dir = await getCacheDirectory();
    if (!await dir.exists()) return 0;

    var totalBytes = 0;
    await for (final entity in dir.list(recursive: true, followLinks: false)) {
      if (entity is File) {
        try {
          totalBytes += await entity.length();
        } catch (_) {
          // Ignore transient file lock or deletion errors.
        }
      }
    }
    return totalBytes;
  }

  static Future<void> clearCache() async {
    final dir = await getCacheDirectory();
    if (!await dir.exists()) return;

    await for (final entity in dir.list(followLinks: false)) {
      try {
        await entity.delete(recursive: true);
      } catch (_) {
        // Ignore files currently held open by ExoPlayer.
      }
    }
  }

  /// Evicts oldest cached audio files (LRU by last-modified timestamp) until
  /// total cache usage is under [limitMb].
  static Future<void> enforceLimit({
    required int limitMb,
    String? activeTrackId,
  }) async {
    final limitBytes = limitMb * 1024 * 1024;
    final dir = await getCacheDirectory();
    if (!await dir.exists()) return;

    final files = <_CachedFileEntry>[];
    var totalBytes = 0;

    await for (final entity in dir.list(followLinks: false)) {
      if (entity is File) {
        try {
          final stat = await entity.stat();
          totalBytes += stat.size;
          files.add(
            _CachedFileEntry(
              file: entity,
              size: stat.size,
              modified: stat.modified,
            ),
          );
        } catch (_) {}
      }
    }

    if (totalBytes <= limitBytes) return;

    files.sort((a, b) => a.modified.compareTo(b.modified));
    final activeFileName = activeTrackId != null
        ? '${activeTrackId.replaceAll(RegExp(r'[^a-zA-Z0-9_-]'), '_')}.audio'
        : null;

    for (final entry in files) {
      if (totalBytes <= limitBytes) break;
      if (activeFileName != null &&
          p.basename(entry.file.path) == activeFileName) {
        continue;
      }
      try {
        await entry.file.delete();
        totalBytes -= entry.size;
      } catch (_) {}
    }
  }

  static String formatBytes(int bytes) {
    if (bytes <= 0) return '0 MB';
    const kb = 1024.0;
    const mb = kb * 1024.0;
    const gb = mb * 1024.0;
    if (bytes >= gb) {
      return '${(bytes / gb).toStringAsFixed(2)} GB';
    }
    if (bytes >= mb) {
      return '${(bytes / mb).toStringAsFixed(1)} MB';
    }
    return '${(bytes / kb).toStringAsFixed(0)} KB';
  }
}

class _CachedFileEntry {
  const _CachedFileEntry({
    required this.file,
    required this.size,
    required this.modified,
  });

  final File file;
  final int size;
  final DateTime modified;
}
