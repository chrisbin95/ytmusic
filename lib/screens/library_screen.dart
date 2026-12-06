import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;
import 'package:permission_handler/permission_handler.dart';

import '../models/playlist.dart';
import '../models/track.dart';
import '../providers/app_providers.dart';
import '../services/media/media_contracts.dart';
import '../theme/app_theme.dart';
import '../widgets/artwork_image.dart';
import '../widgets/track_tile.dart';
import 'now_playing_screen.dart';

class LibraryScreen extends ConsumerWidget {
  const LibraryScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final likedTracks = ref.watch(likedTracksProvider);
    final playlists = ref.watch(playlistsProvider);
    final localState = ref.watch(localTracksProvider);

    return Scaffold(
      backgroundColor: Colors.transparent,
      appBar: AppBar(
        title: const Text('Your Library'),
        actions: [
          IconButton(
            icon: const Icon(Icons.add_rounded),
            tooltip: 'New Playlist',
            onPressed: () => _showCreatePlaylistDialog(context, ref),
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 110),
        children: [
          _LikedSongsCard(
            count: likedTracks.length,
            onTap: () => Navigator.of(context).push(
              MaterialPageRoute<void>(
                builder: (_) => const _LikedSongsScreen(),
              ),
            ),
          ),
          const SizedBox(height: 12),
          _LocalMusicCard(
            count: localState.tracks.length,
            isScanning: localState.isScanning,
            onTap: () {
              if (localState.tracks.isEmpty && !localState.isScanning) {
                ref
                    .read(localTracksProvider.notifier)
                    .scanDevice(promptPermission: true);
              }
              Navigator.of(context).push(
                MaterialPageRoute<void>(
                  builder: (_) => const _LocalSongsScreen(),
                ),
              );
            },
          ),
          const SizedBox(height: 20),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              const Text(
                'Playlists',
                style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700),
              ),
              TextButton.icon(
                onPressed: () => _showCreatePlaylistDialog(context, ref),
                icon: const Icon(Icons.add_rounded, size: 18),
                label: const Text('Create'),
              ),
            ],
          ),
          const SizedBox(height: 8),
          if (playlists.isEmpty)
            Container(
              padding: const EdgeInsets.all(24),
              decoration: BoxDecoration(
                color: AppTheme.surface.withValues(alpha: 0.78),
                borderRadius: BorderRadius.circular(16),
                border: Border.all(
                  color: AppTheme.accent.withValues(alpha: 0.16),
                ),
              ),
              child: const Column(
                children: [
                  Icon(
                    Icons.library_music_rounded,
                    size: 40,
                    color: AppTheme.accentBright,
                  ),
                  SizedBox(height: 10),
                  Text(
                    'No playlists yet',
                    style: TextStyle(fontWeight: FontWeight.w600),
                  ),
                  SizedBox(height: 4),
                  Text(
                    'Create a playlist to organize your favorite tracks offline.',
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      color: AppTheme.textSecondary,
                      fontSize: 13,
                    ),
                  ),
                ],
              ),
            )
          else
            ...playlists.map(
              (playlist) => Card(
                margin: const EdgeInsets.only(bottom: 10),
                child: ListTile(
                  contentPadding: const EdgeInsets.symmetric(
                    horizontal: 14,
                    vertical: 6,
                  ),
                  leading: ArtworkImage(
                    url: playlist.coverUrl ?? '',
                    width: 52,
                    height: 52,
                    memCacheWidth: 128,
                    fallbackIcon: Icons.queue_music_rounded,
                  ),
                  title: Text(
                    playlist.name,
                    style: const TextStyle(fontWeight: FontWeight.w600),
                  ),
                  subtitle: Text(
                    '${playlist.tracks.length} tracks',
                    style: const TextStyle(color: AppTheme.textSecondary),
                  ),
                  trailing: IconButton(
                    icon: const Icon(
                      Icons.delete_outline_rounded,
                      color: AppTheme.textSecondary,
                    ),
                    onPressed: () => ref
                        .read(playlistsProvider.notifier)
                        .deletePlaylist(playlist.id),
                  ),
                  onTap: () => Navigator.of(context).push(
                    MaterialPageRoute<void>(
                      builder: (_) =>
                          _PlaylistDetailScreen(playlistId: playlist.id),
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }

  Future<void> _showCreatePlaylistDialog(
    BuildContext context,
    WidgetRef ref,
  ) async {
    final controller = TextEditingController();
    final name = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: AppTheme.surfaceElevated,
        title: const Text('Create Playlist'),
        content: TextField(
          controller: controller,
          autofocus: true,
          decoration: const InputDecoration(hintText: 'Playlist name'),
          onSubmitted: (value) => Navigator.pop(ctx, value),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, controller.text),
            child: const Text('Create'),
          ),
        ],
      ),
    );
    controller.dispose();

    if (name != null && name.trim().isNotEmpty) {
      await ref.read(playlistsProvider.notifier).createPlaylist(name);
    }
  }
}

class _LocalMusicCard extends StatelessWidget {
  const _LocalMusicCard({
    required this.count,
    required this.isScanning,
    required this.onTap,
  });

  final int count;
  final bool isScanning;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final subtitle = isScanning
        ? 'Scanning phone storage...'
        : (count > 0
            ? '$count ${count == 1 ? 'song' : 'songs'} on device'
            : 'Tap to scan music from phone storage');

    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(16),
      child: Container(
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(
          color: AppTheme.surface.withValues(alpha: 0.78),
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: AppTheme.accent.withValues(alpha: 0.22)),
        ),
        child: Row(
          children: [
            Container(
              width: 48,
              height: 48,
              decoration: BoxDecoration(
                color: AppTheme.accent.withValues(alpha: 0.16),
                borderRadius: BorderRadius.circular(12),
              ),
              child: const Icon(
                Icons.library_music_rounded,
                color: AppTheme.accentBright,
                size: 26,
              ),
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    'Local Music',
                    style: TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.w700,
                      color: Colors.white,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    subtitle,
                    style: const TextStyle(
                      fontSize: 13,
                      color: AppTheme.textSecondary,
                    ),
                  ),
                ],
              ),
            ),
            const Icon(
              Icons.chevron_right_rounded,
              color: AppTheme.textSecondary,
            ),
          ],
        ),
      ),
    );
  }
}

class _LocalSongsScreen extends ConsumerWidget {
  const _LocalSongsScreen();

  Future<void> _browseManualFiles(BuildContext context, WidgetRef ref) async {
    FilePickerResult? result;
    try {
      result = await FilePicker.platform.pickFiles(
        type: FileType.audio,
        allowMultiple: true,
      );
    } catch (e) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Could not open file picker: $e')),
        );
      }
      return;
    }
    if (result == null || result.files.isEmpty) return;

    final tracks = <Track>[];
    for (final file in result.files) {
      final filePath = file.path;
      if (filePath == null || filePath.trim().isEmpty) continue;
      final title = p.basenameWithoutExtension(filePath);
      tracks.add(
        Track(
          id: 'local:$filePath',
          title: title.isNotEmpty ? title : file.name,
          artist: 'Local Storage',
          album: 'On Device',
          thumbnailUrl: '',
          duration: Duration.zero,
          providerId: MediaProviderId.local.id,
        ),
      );
    }
    if (tracks.isEmpty) return;
    await ref.read(localTracksProvider.notifier).addManualTracks(tracks);
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Added ${tracks.length} track(s) to Local Music'),
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final localState = ref.watch(localTracksProvider);
    final localNotifier = ref.read(localTracksProvider.notifier);
    final tracks = localState.tracks;

    return Scaffold(
      appBar: AppBar(
        title: const Text('Local Music'),
        actions: [
          IconButton(
            tooltip: 'Add File',
            icon: const Icon(Icons.add_rounded),
            onPressed: () => _browseManualFiles(context, ref),
          ),
          IconButton(
            tooltip: 'Rescan Device',
            icon: localState.isScanning
                ? const SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Icon(Icons.refresh_rounded),
            onPressed: localState.isScanning
                ? null
                : () => localNotifier.scanDevice(promptPermission: true),
          ),
          if (tracks.isNotEmpty)
            TextButton.icon(
              onPressed: () =>
                  _playLibraryTrack(context, ref, tracks.first, tracks),
              icon: const Icon(Icons.play_arrow_rounded),
              label: const Text('Play All'),
            ),
        ],
      ),
      body: _buildBody(context, ref, localState, localNotifier, tracks),
    );
  }

  Widget _buildBody(
    BuildContext context,
    WidgetRef ref,
    LocalMusicState localState,
    LocalTracksNotifier localNotifier,
    List<Track> tracks,
  ) {
    if (localState.isScanning && tracks.isEmpty) {
      return const Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            CircularProgressIndicator(color: AppTheme.accentBright),
            SizedBox(height: 12),
            Text(
              'Scanning phone storage for audio files...',
              style: TextStyle(color: AppTheme.textSecondary),
            ),
          ],
        ),
      );
    }

    if (localState.permissionDenied && tracks.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(
                Icons.library_music_rounded,
                size: 44,
                color: AppTheme.accentBright,
              ),
              const SizedBox(height: 12),
              const Text(
                'Audio Permission Needed',
                style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
              ),
              const SizedBox(height: 6),
              const Text(
                'Allow audio access to scan and display songs stored on your phone.',
                textAlign: TextAlign.center,
                style: TextStyle(color: AppTheme.textSecondary, fontSize: 13),
              ),
              const SizedBox(height: 16),
              FilledButton.icon(
                onPressed: () {
                  if (localState.permanentlyDenied) {
                    openAppSettings();
                  } else {
                    localNotifier.scanDevice(promptPermission: true);
                  }
                },
                icon: const Icon(Icons.refresh_rounded),
                label: Text(
                  localState.permanentlyDenied
                      ? 'Open App Settings'
                      : 'Scan Device Music',
                ),
              ),
            ],
          ),
        ),
      );
    }

    if (tracks.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(
                Icons.music_off_rounded,
                size: 44,
                color: AppTheme.textSecondary,
              ),
              const SizedBox(height: 10),
              const Text(
                'No local music files found yet.',
                style: TextStyle(color: AppTheme.textSecondary),
              ),
              const SizedBox(height: 14),
              FilledButton.icon(
                onPressed: () =>
                    localNotifier.scanDevice(promptPermission: true),
                icon: const Icon(Icons.refresh_rounded),
                label: const Text('Scan Phone Storage'),
              ),
            ],
          ),
        ),
      );
    }

    return ListView.builder(
      padding: const EdgeInsets.only(bottom: 110),
      itemCount: tracks.length,
      itemBuilder: (context, index) {
        final track = tracks[index];
        return TrackTile(
          track: track,
          onTap: () => _playLibraryTrack(context, ref, track, tracks),
        );
      },
    );
  }
}

class _LikedSongsCard extends StatelessWidget {
  const _LikedSongsCard({
    required this.count,
    required this.onTap,
  });

  final int count;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(16),
      child: Container(
        padding: const EdgeInsets.all(18),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(16),
          gradient: const LinearGradient(
            colors: [Color(0xFF0A4726), Color(0xFF1DB954)],
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
          ),
          boxShadow: [
            BoxShadow(
              color: AppTheme.accent.withValues(alpha: 0.25),
              blurRadius: 18,
              offset: const Offset(0, 6),
            ),
          ],
        ),
        child: Row(
          children: [
            Container(
              width: 52,
              height: 52,
              decoration: BoxDecoration(
                color: Colors.black.withValues(alpha: 0.28),
                borderRadius: BorderRadius.circular(12),
              ),
              child: const Icon(
                Icons.favorite_rounded,
                color: Colors.white,
                size: 28,
              ),
            ),
            const SizedBox(width: 16),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    'Liked Songs',
                    style: TextStyle(
                      fontSize: 18,
                      fontWeight: FontWeight.w700,
                      color: Colors.white,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    '$count saved ${count == 1 ? 'track' : 'tracks'}',
                    style: const TextStyle(color: Colors.white70),
                  ),
                ],
              ),
            ),
            const Icon(Icons.chevron_right_rounded, color: Colors.white),
          ],
        ),
      ),
    );
  }
}

Future<void> _playLibraryTrack(
  BuildContext context,
  WidgetRef ref,
  Track track,
  List<Track> queue,
) async {
  final handler = ref.read(audioHandlerProvider);
  if (track.provider == MediaProviderId.youtube) {
    await handler.pause();
    ref.read(activeYouTubeTrackProvider.notifier).select(track);
    if (context.mounted) {
      await Navigator.of(context).push(
        MaterialPageRoute<void>(builder: (_) => const NowPlayingScreen()),
      );
    }
    return;
  }
  ref.read(activeYouTubeTrackProvider.notifier).clear();
  await handler.playTrack(track, newQueue: queue);
}

class _LikedSongsScreen extends ConsumerWidget {
  const _LikedSongsScreen();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final tracks = ref.watch(likedTracksProvider);

    return Scaffold(
      appBar: AppBar(
        title: const Text('Liked Songs'),
        actions: [
          if (tracks.isNotEmpty)
            TextButton.icon(
              onPressed: () =>
                  _playLibraryTrack(context, ref, tracks.first, tracks),
              icon: const Icon(Icons.play_arrow_rounded),
              label: const Text('Play All'),
            ),
        ],
      ),
      body: tracks.isEmpty
          ? const Center(
              child: Text(
                'Tracks you like will appear here.',
                style: TextStyle(color: AppTheme.textSecondary),
              ),
            )
          : ListView.builder(
              padding: const EdgeInsets.only(bottom: 110),
              itemCount: tracks.length,
              itemBuilder: (context, index) {
                final track = tracks[index];
                return TrackTile(
                  track: track,
                  onTap: () => _playLibraryTrack(context, ref, track, tracks),
                );
              },
            ),
    );
  }
}

class _PlaylistDetailScreen extends ConsumerWidget {
  const _PlaylistDetailScreen({required this.playlistId});

  final String playlistId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final playlists = ref.watch(playlistsProvider);
    final playlist = playlists.cast<LocalPlaylist?>().firstWhere(
          (p) => p?.id == playlistId,
          orElse: () => null,
        );

    if (playlist == null) {
      return Scaffold(
        appBar: AppBar(),
        body: const Center(child: Text('Playlist not found')),
      );
    }

    final tracks = playlist.tracks;

    return Scaffold(
      appBar: AppBar(
        title: Text(playlist.name),
        actions: [
          if (tracks.isNotEmpty)
            TextButton.icon(
              onPressed: () =>
                  _playLibraryTrack(context, ref, tracks.first, tracks),
              icon: const Icon(Icons.play_arrow_rounded),
              label: const Text('Play All'),
            ),
        ],
      ),
      body: tracks.isEmpty
          ? const Center(
              child: Text(
                'Add songs from Discover or Now Playing.',
                style: TextStyle(color: AppTheme.textSecondary),
              ),
            )
          : ListView.builder(
              padding: const EdgeInsets.only(bottom: 110),
              itemCount: tracks.length,
              itemBuilder: (context, index) {
                final track = tracks[index];
                return TrackTile(
                  track: track,
                  onTap: () => _playLibraryTrack(context, ref, track, tracks),
                  trailingAction: IconButton(
                    icon: const Icon(
                      Icons.remove_circle_outline_rounded,
                      color: AppTheme.textSecondary,
                    ),
                    onPressed: () => ref
                        .read(playlistsProvider.notifier)
                        .removeTrackFromPlaylist(playlist.id, track.id),
                  ),
                );
              },
            ),
    );
  }
}
