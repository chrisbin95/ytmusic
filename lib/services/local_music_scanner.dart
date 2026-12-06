import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:permission_handler/permission_handler.dart';

import '../models/track.dart';
import 'media/media_contracts.dart';

/// Scans local Android device storage directories for playable audio files
/// in a background isolate so the UI stays responsive.
class LocalMusicScanner {
  LocalMusicScanner._();

  static const Set<String> audioExtensions = <String>{
    '.mp3',
    '.m4a',
    '.flac',
    '.wav',
    '.ogg',
    '.aac',
    '.opus',
    '.wma',
  };

  static const Set<String> _ignoredDirs = <String>{
    'android',
    'miui',
    'dcim',
    'pictures',
    'movies',
    'notifications',
    'alarms',
  };

  static const List<String> _defaultAndroidRoots = <String>[
    '/storage/emulated/0',
  ];

  static Future<bool> hasAudioPermission() async {
    if (!Platform.isAndroid) return true;
    try {
      if (await Permission.audio.isGranted) return true;
      if (await Permission.storage.isGranted) return true;
    } catch (_) {}
    return false;
  }

  static Future<({bool granted, bool permanentlyDenied})>
      requestAudioPermission() async {
    if (!Platform.isAndroid) {
      return (granted: true, permanentlyDenied: false);
    }
    try {
      final audioStatus = await Permission.audio.request();
      if (audioStatus.isGranted) {
        return (granted: true, permanentlyDenied: false);
      }
      final storageStatus = await Permission.storage.request();
      if (storageStatus.isGranted) {
        return (granted: true, permanentlyDenied: false);
      }
      return (
        granted: false,
        permanentlyDenied:
            audioStatus.isPermanentlyDenied || storageStatus.isPermanentlyDenied,
      );
    } catch (_) {
      return (granted: false, permanentlyDenied: false);
    }
  }

  /// Scans [roots] (or `/storage/emulated/0` on Android) in a background isolate.
  static Future<List<Track>> scanDeviceAudio({List<String>? roots}) async {
    final targetRoots = roots ?? _defaultAndroidRoots;
    final rawMaps = await compute(_scanRootsIsolate, targetRoots);
    return rawMaps.map(Track.fromMap).toList();
  }

  static List<Map<String, dynamic>> _scanRootsIsolate(List<String> roots) {
    final seenPaths = <String>{};
    final found = <Map<String, dynamic>>[];

    void scanDir(Directory dir, {int depth = 0}) {
      if (depth > 6) return;
      List<FileSystemEntity> entries;
      try {
        entries = dir.listSync(followLinks: false);
      } catch (_) {
        return;
      }

      for (final entity in entries) {
        final name = p.basename(entity.path);
        if (name.startsWith('.')) continue;

        if (entity is Directory) {
          if (_ignoredDirs.contains(name.toLowerCase())) continue;
          scanDir(entity, depth: depth + 1);
        } else if (entity is File) {
          final ext = p.extension(name).toLowerCase();
          if (!audioExtensions.contains(ext)) continue;

          final canonical = entity.path;
          if (!seenPaths.add(canonical)) continue;

          try {
            // Skip tiny UI chimes/alerts (< 32 KB).
            if (entity.lengthSync() < 32768) continue;
          } catch (_) {
            continue;
          }

          final title = p.basenameWithoutExtension(name).trim();
          final folderName = p.basename(dir.path);
          found.add(<String, dynamic>{
            'id': 'local:$canonical',
            'title': title.isNotEmpty ? title : name,
            'artist': folderName.isNotEmpty && folderName != '0'
                ? folderName
                : 'Local Storage',
            'album': 'On Device',
            'thumbnailUrl': '',
            'durationMs': 0,
            'providerId': MediaProviderId.local.id,
          });
        }
      }
    }

    for (final rootPath in roots) {
      final dir = Directory(rootPath);
      if (dir.existsSync()) {
        scanDir(dir);
      }
    }

    found.sort(
      (a, b) => (a['title'] as String)
          .toLowerCase()
          .compareTo((b['title'] as String).toLowerCase()),
    );
    return found;
  }
}
