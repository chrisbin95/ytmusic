import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../models/playlist.dart';
import '../providers/app_providers.dart';
import '../theme/app_theme.dart';
import '../widgets/artwork_image.dart';
import '../widgets/track_tile.dart';

class LibraryScreen extends ConsumerWidget {
  const LibraryScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final likedTracks = ref.watch(likedTracksProvider);
    final playlists = ref.watch(playlistsProvider);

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

class _LikedSongsScreen extends ConsumerWidget {
  const _LikedSongsScreen();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final tracks = ref.watch(likedTracksProvider);
    final handler = ref.read(audioHandlerProvider);

    return Scaffold(
      appBar: AppBar(
        title: const Text('Liked Songs'),
        actions: [
          if (tracks.isNotEmpty)
            TextButton.icon(
              onPressed: () =>
                  handler.playTrack(tracks.first, newQueue: tracks),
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
                  onTap: () => handler.playTrack(track, newQueue: tracks),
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
    final handler = ref.read(audioHandlerProvider);

    return Scaffold(
      appBar: AppBar(
        title: Text(playlist.name),
        actions: [
          if (tracks.isNotEmpty)
            TextButton.icon(
              onPressed: () =>
                  handler.playTrack(tracks.first, newQueue: tracks),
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
                  onTap: () => handler.playTrack(track, newQueue: tracks),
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
