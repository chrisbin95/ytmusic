import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../models/track.dart';
import '../providers/app_providers.dart';
import '../theme/app_theme.dart';
import 'playlist_picker_sheet.dart';

class TrackTile extends ConsumerWidget {
  const TrackTile({
    super.key,
    required this.track,
    required this.onTap,
    this.trailingAction,
  });

  final Track track;
  final VoidCallback onTap;
  final Widget? trailingAction;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final currentTrack = ref.watch(currentTrackProvider).valueOrNull;
    final isCurrent = currentTrack?.id == track.id;
    final isLiked = ref.watch(
      likedTracksProvider.select((list) => list.any((t) => t.id == track.id)),
    );

    return ListTile(
      onTap: onTap,
      contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 2),
      leading: ClipRRect(
        borderRadius: BorderRadius.circular(8),
        child: SizedBox(
          width: 52,
          height: 52,
          child: Stack(
            fit: StackFit.expand,
            children: [
              if (track.thumbnailUrl.isNotEmpty)
                CachedNetworkImage(
                  imageUrl: track.thumbnailUrl,
                  fit: BoxFit.cover,
                  memCacheWidth: 128,
                  errorWidget: (_, __, ___) => _artworkPlaceholder(),
                )
              else
                _artworkPlaceholder(),
              if (isCurrent)
                Container(
                  color: Colors.black54,
                  child: const Icon(
                    Icons.equalizer_rounded,
                    color: AppTheme.accent,
                  ),
                ),
            ],
          ),
        ),
      ),
      title: Text(
        track.title,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(
          fontWeight: isCurrent ? FontWeight.w700 : FontWeight.w500,
          color: isCurrent ? AppTheme.accent : AppTheme.textPrimary,
        ),
      ),
      subtitle: Text(
        track.duration > Duration.zero
            ? '${track.artist} • ${track.formattedDuration}'
            : track.artist,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: const TextStyle(color: AppTheme.textSecondary, fontSize: 13),
      ),
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          IconButton(
            icon: Icon(
              isLiked ? Icons.favorite_rounded : Icons.favorite_border_rounded,
              color: isLiked ? AppTheme.accent : AppTheme.textSecondary,
              size: 20,
            ),
            onPressed: () =>
                ref.read(likedTracksProvider.notifier).toggleLike(track),
            tooltip: isLiked ? 'Unlike' : 'Like',
          ),
          if (trailingAction != null)
            trailingAction!
          else
            PopupMenuButton<String>(
              icon: const Icon(
                Icons.more_vert_rounded,
                color: AppTheme.textSecondary,
              ),
              color: AppTheme.surfaceElevated,
              onSelected: (value) async {
                final handler = ref.read(audioHandlerProvider);
                switch (value) {
                  case 'radio':
                    await handler.startRadioFromTrack(track);
                    if (context.mounted) {
                      ScaffoldMessenger.of(context).showSnackBar(
                        SnackBar(
                          content: Text('Started radio from "${track.title}"'),
                        ),
                      );
                    }
                  case 'queue':
                    await handler.addToQueue(track);
                    if (context.mounted) {
                      ScaffoldMessenger.of(context).showSnackBar(
                        SnackBar(
                          content: Text('Added "${track.title}" to queue'),
                        ),
                      );
                    }
                  case 'playlist':
                    if (context.mounted) {
                      await showPlaylistPickerSheet(context, track);
                    }
                }
              },
              itemBuilder: (context) => const [
                PopupMenuItem(
                  value: 'radio',
                  child: ListTile(
                    dense: true,
                    contentPadding: EdgeInsets.zero,
                    leading: Icon(Icons.radio_rounded),
                    title: Text('Start Radio'),
                  ),
                ),
                PopupMenuItem(
                  value: 'queue',
                  child: ListTile(
                    dense: true,
                    contentPadding: EdgeInsets.zero,
                    leading: Icon(Icons.playlist_add_rounded),
                    title: Text('Add to Queue'),
                  ),
                ),
                PopupMenuItem(
                  value: 'playlist',
                  child: ListTile(
                    dense: true,
                    contentPadding: EdgeInsets.zero,
                    leading: Icon(Icons.library_add_rounded),
                    title: Text('Add to Playlist'),
                  ),
                ),
              ],
            ),
        ],
      ),
    );
  }

  Widget _artworkPlaceholder() {
    return Container(
      color: AppTheme.surfaceElevated,
      child: const Icon(
        Icons.music_note_rounded,
        color: AppTheme.textSecondary,
      ),
    );
  }
}
