import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

/// Manages temporary audio stream cache files.
///
/// NOTE (Stage 44 cache compliance): Persistent cross-session caching of
/// Audius API streams is prohibited by Audius API Terms. Stage 45 will call
/// [purgeSessionCache] on session termination for session-scoped compliance.
class AudioCacheManager {
  AudioCacheManager._();

  static const String _cacheDirName = 'audio_cache';
  static const int minValidAudioBytes = 16384;

  static Future<Directory> getCacheDirectory({Directory? baseDirectory}) async {
    final tempDir = baseDirectory ?? await getTemporaryDirectory();
    final cacheDir = Directory(p.join(tempDir.path, _cacheDirName));
    if (!await cacheDir.exists()) {
      await cacheDir.create(recursive: true);
    }
    return cacheDir;
  }

  static Future<File> getCacheFileForTrack(
    String trackId, {
    Directory? baseDirectory,
  }) async {
    final dir = await getCacheDirectory(baseDirectory: baseDirectory);
    final safeId = trackId.replaceAll(RegExp(r'[^a-zA-Z0-9_-]'), '_');
    return File(p.join(dir.path, '$safeId.audio'));
  }

  /// Validates that [file] exists, is not a `.part` temporary file, meets
  /// [minValidAudioBytes], and matches [expectedBytes] when known.
  static Future<bool> isCacheFileValid(
    File file, {
    int? expectedBytes,
  }) async {
    if (file.path.endsWith('.part')) return false;
    if (!await file.exists()) return false;
    final length = await file.length();
    if (length <= minValidAudioBytes) return false;
    if (expectedBytes != null && expectedBytes > 0 && length != expectedBytes) {
      return false;
    }
    return true;
  }

  /// Atomically promotes a completed [tempFile] (`.part`) to [targetFile] only
  /// after verifying completeness. Deletes [tempFile] if validation fails.
  static Future<bool> promoteTempFile(
    File tempFile,
    File targetFile, {
    int? expectedBytes,
  }) async {
    if (!await tempFile.exists()) return false;
    final length = await tempFile.length();
    final validSize = length > minValidAudioBytes &&
        (expectedBytes == null ||
            expectedBytes <= 0 ||
            length == expectedBytes);
    if (!validSize) {
      await _safeDelete(tempFile);
      return false;
    }
    if (await targetFile.exists()) {
      await _safeDelete(targetFile);
    }
    await tempFile.rename(targetFile.path);
    return true;
  }

  /// Removes `.audio`, `.part`, and `.mime` sidecars for [trackId].
  static Future<void> cleanupSidecarsForTrack(
    String trackId, {
    Directory? baseDirectory,
  }) async {
    final target = await getCacheFileForTrack(
      trackId,
      baseDirectory: baseDirectory,
    );
    await _safeDelete(File('${target.path}.part'));
    await _safeDelete(File('${target.path}.mime'));
  }

  /// Purges all session-scoped temporary audio files and sidecars.
  static Future<void> purgeSessionCache({Directory? baseDirectory}) async {
    await clearCache(baseDirectory: baseDirectory);
  }

  static Future<void> _safeDelete(File file) async {
    try {
      if (await file.exists()) {
        await file.delete();
      }
    } catch (_) {}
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

  static Future<void> clearCache({Directory? baseDirectory}) async {
    final dir = await getCacheDirectory(baseDirectory: baseDirectory);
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
  /// total cache usage is under [limitMb], also cleaning orphaned `.part`/`.mime` sidecars.
  static Future<void> enforceLimit({
    required int limitMb,
    String? activeTrackId,
    Directory? baseDirectory,
  }) async {
    final limitBytes = limitMb * 1024 * 1024;
    final dir = await getCacheDirectory(baseDirectory: baseDirectory);
    if (!await dir.exists()) return;

    final files = <_CachedFileEntry>[];
    var totalBytes = 0;
    final activeFileName = activeTrackId != null
        ? '${activeTrackId.replaceAll(RegExp(r'[^a-zA-Z0-9_-]'), '_')}.audio'
        : null;

    await for (final entity in dir.list(followLinks: false)) {
      if (entity is File) {
        final name = p.basename(entity.path);
        // Clean up orphaned .part files not belonging to the active track.
        if (name.endsWith('.part') &&
            (activeFileName == null || name != '$activeFileName.part')) {
          await _safeDelete(entity);
          continue;
        }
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

    for (final entry in files) {
      if (totalBytes <= limitBytes) break;
      if (activeFileName != null &&
          p.basename(entry.file.path) == activeFileName) {
        continue;
      }
      try {
        await entry.file.delete();
        totalBytes -= entry.size;
        await _safeDelete(File('${entry.file.path}.mime'));
        await _safeDelete(File('${entry.file.path}.part'));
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
