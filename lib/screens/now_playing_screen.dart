import 'package:audio_service/audio_service.dart';
import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../models/track.dart';
import '../providers/app_providers.dart';
import '../theme/app_theme.dart';
import '../widgets/playlist_picker_sheet.dart';

class NowPlayingScreen extends ConsumerWidget {
  const NowPlayingScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final track = ref.watch(currentTrackProvider).valueOrNull;
    if (track == null) {
      return Scaffold(
        appBar: AppBar(),
        body: const Center(
          child: Text(
            'Nothing playing right now',
            style: TextStyle(color: AppTheme.textSecondary),
          ),
        ),
      );
    }

    final dominantColor = ref
            .watch(dynamicPaletteProvider(track.artworkUrl))
            .valueOrNull ??
        const Color(0xFF1E1E2C);

    final playbackState = ref.watch(playbackStateProvider).valueOrNull;
    final isPlaying = playbackState?.playing ?? false;
    final processingState =
        playbackState?.processingState ?? AudioProcessingState.idle;
    final isBuffering = processingState == AudioProcessingState.loading ||
        processingState == AudioProcessingState.buffering;

    final shuffleEnabled = ref.watch(shuffleModeProvider).valueOrNull ?? false;
    final repeatMode =
        ref.watch(repeatModeProvider).valueOrNull ?? AudioServiceRepeatMode.none;
    final radioEnabled = ref.watch(radioEnabledProvider).valueOrNull ?? true;
    final isLiked = ref.watch(
      likedTracksProvider.select((list) => list.any((t) => t.id == track.id)),
    );

    final handler = ref.read(audioHandlerProvider);

    return GestureDetector(
      onVerticalDragEnd: (details) {
        if ((details.primaryVelocity ?? 0) > 450) {
          Navigator.of(context).maybePop();
        }
      },
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 500),
        curve: Curves.easeOutCubic,
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [
              dominantColor.withValues(alpha: 0.9),
              AppTheme.background,
            ],
            stops: const [0.0, 0.72],
          ),
        ),
        child: Scaffold(
          backgroundColor: Colors.transparent,
          appBar: AppBar(
            leading: IconButton(
              icon: const Icon(Icons.keyboard_arrow_down_rounded, size: 32),
              onPressed: () => Navigator.of(context).maybePop(),
            ),
            centerTitle: true,
            title: Column(
              children: [
                Text(
                  radioEnabled ? 'RADIO MODE' : 'NOW PLAYING',
                  style: const TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w700,
                    letterSpacing: 1.4,
                    color: Colors.white70,
                  ),
                ),
                if (track.album.isNotEmpty)
                  Text(
                    track.album,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w500,
                      color: Colors.white,
                    ),
                  ),
              ],
            ),
            actions: [
              IconButton(
                icon: const Icon(Icons.queue_music_rounded),
                tooltip: 'Up Next Queue',
                onPressed: () => _showQueueSheet(context),
              ),
            ],
          ),
          body: SafeArea(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 24),
              child: Column(
                children: [
                  const Spacer(flex: 1),
                  _ArtworkCard(artworkUrl: track.artworkUrl),
                  const Spacer(flex: 1),
                  _TrackHeader(
                    track: track,
                    isLiked: isLiked,
                    onToggleLike: () => ref
                        .read(likedTracksProvider.notifier)
                        .toggleLike(track),
                    onAddToPlaylist: () =>
                        showPlaylistPickerSheet(context, track),
                  ),
                  const SizedBox(height: 20),
                  const _SeekBar(),
                  const SizedBox(height: 16),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      IconButton(
                        icon: Icon(
                          Icons.shuffle_rounded,
                          color: shuffleEnabled
                              ? AppTheme.accentSecondary
                              : Colors.white70,
                        ),
                        onPressed: () => handler.setShuffleMode(
                          shuffleEnabled
                              ? AudioServiceShuffleMode.none
                              : AudioServiceShuffleMode.all,
                        ),
                      ),
                      IconButton(
                        icon: const Icon(Icons.skip_previous_rounded, size: 38),
                        onPressed: handler.skipToPrevious,
                      ),
                      SizedBox(
                        width: 72,
                        height: 72,
                        child: FilledButton(
                          style: FilledButton.styleFrom(
                            shape: const CircleBorder(),
                            backgroundColor: Colors.white,
                            foregroundColor: Colors.black,
                            padding: EdgeInsets.zero,
                          ),
                          onPressed: isPlaying ? handler.pause : handler.play,
                          child: isBuffering
                              ? const SizedBox(
                                  width: 28,
                                  height: 28,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 3,
                                    color: Colors.black,
                                  ),
                                )
                              : Icon(
                                  isPlaying
                                      ? Icons.pause_rounded
                                      : Icons.play_arrow_rounded,
                                  size: 40,
                                ),
                        ),
                      ),
                      IconButton(
                        icon: const Icon(Icons.skip_next_rounded, size: 38),
                        onPressed: handler.skipToNext,
                      ),
                      IconButton(
                        icon: Icon(
                          repeatMode == AudioServiceRepeatMode.one
                              ? Icons.repeat_one_rounded
                              : Icons.repeat_rounded,
                          color: repeatMode == AudioServiceRepeatMode.none
                              ? Colors.white70
                              : AppTheme.accentSecondary,
                        ),
                        onPressed: () {
                          final next = switch (repeatMode) {
                            AudioServiceRepeatMode.none =>
                              AudioServiceRepeatMode.all,
                            AudioServiceRepeatMode.all =>
                              AudioServiceRepeatMode.one,
                            _ => AudioServiceRepeatMode.none,
                          };
                          handler.setRepeatMode(next);
                        },
                      ),
                    ],
                  ),
                  const SizedBox(height: 24),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      FilterChip(
                        selected: radioEnabled,
                        onSelected: (value) async {
                          await handler.setRadioEnabled(value);
                          if (value && context.mounted) {
                            ScaffoldMessenger.of(context).showSnackBar(
                              const SnackBar(
                                content: Text(
                                  'Radio mode active — queuing related tracks',
                                ),
                              ),
                            );
                          }
                        },
                        avatar: Icon(
                          Icons.radio_rounded,
                          size: 18,
                          color: radioEnabled ? Colors.white : Colors.white70,
                        ),
                        label: Text(
                          radioEnabled ? 'Radio On' : 'Start Radio',
                        ),
                        selectedColor: AppTheme.accent.withValues(alpha: 0.35),
                        backgroundColor: Colors.white.withValues(alpha: 0.08),
                        side: BorderSide.none,
                      ),
                      const SizedBox(width: 12),
                      ActionChip(
                        avatar: const Icon(
                          Icons.queue_music_rounded,
                          size: 18,
                          color: Colors.white70,
                        ),
                        label: const Text('Up Next'),
                        backgroundColor: Colors.white.withValues(alpha: 0.08),
                        side: BorderSide.none,
                        onPressed: () => _showQueueSheet(context),
                      ),
                    ],
                  ),
                  const SizedBox(height: 24),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  void _showQueueSheet(BuildContext context) {
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: AppTheme.surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (_) => const _QueueSheet(),
    );
  }
}

class _ArtworkCard extends StatelessWidget {
  const _ArtworkCard({required this.artworkUrl});

  final String artworkUrl;

  @override
  Widget build(BuildContext context) {
    final size = MediaQuery.sizeOf(context).width - 64;
    return Hero(
      tag: 'now_playing_artwork',
      child: Container(
        width: size.clamp(220.0, 340.0),
        height: size.clamp(220.0, 340.0),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(18),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withValues(alpha: 0.45),
              blurRadius: 32,
              offset: const Offset(0, 16),
            ),
          ],
        ),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(18),
          child: artworkUrl.isNotEmpty
              ? CachedNetworkImage(
                  imageUrl: artworkUrl,
                  fit: BoxFit.cover,
                  errorWidget: (_, __, ___) => _placeholder(),
                )
              : _placeholder(),
        ),
      ),
    );
  }

  Widget _placeholder() {
    return Container(
      color: AppTheme.surfaceElevated,
      child: const Icon(
        Icons.music_note_rounded,
        size: 80,
        color: AppTheme.textSecondary,
      ),
    );
  }
}

class _TrackHeader extends StatelessWidget {
  const _TrackHeader({
    required this.track,
    required this.isLiked,
    required this.onToggleLike,
    required this.onAddToPlaylist,
  });

  final Track track;
  final bool isLiked;
  final VoidCallback onToggleLike;
  final VoidCallback onAddToPlaylist;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                track.title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  fontSize: 22,
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: 4),
              Text(
                track.artist,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  fontSize: 15,
                  color: AppTheme.textSecondary,
                ),
              ),
            ],
          ),
        ),
        IconButton(
          icon: Icon(
            isLiked ? Icons.favorite_rounded : Icons.favorite_border_rounded,
            color: isLiked ? AppTheme.accent : Colors.white,
          ),
          onPressed: onToggleLike,
        ),
        IconButton(
          icon: const Icon(Icons.playlist_add_rounded),
          onPressed: onAddToPlaylist,
        ),
      ],
    );
  }
}

class _SeekBar extends ConsumerStatefulWidget {
  const _SeekBar();

  @override
  ConsumerState<_SeekBar> createState() => _SeekBarState();
}

class _SeekBarState extends ConsumerState<_SeekBar> {
  double? _dragValueMs;

  @override
  Widget build(BuildContext context) {
    final position =
        ref.watch(positionProvider).valueOrNull ?? Duration.zero;
    final buffered =
        ref.watch(bufferedPositionProvider).valueOrNull ?? Duration.zero;
    final duration =
        ref.watch(durationProvider).valueOrNull ??
            ref.watch(currentTrackProvider).valueOrNull?.duration ??
            Duration.zero;

    final maxMs = duration.inMilliseconds.toDouble().clamp(1.0, double.infinity);
    final currentMs = (_dragValueMs ?? position.inMilliseconds.toDouble())
        .clamp(0.0, maxMs);
    final bufferedMs = buffered.inMilliseconds.toDouble().clamp(0.0, maxMs);

    return Column(
      children: [
        SliderTheme(
          data: SliderTheme.of(context).copyWith(
            trackHeight: 3.5,
            thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 6),
            overlayShape: const RoundSliderOverlayShape(overlayRadius: 14),
            activeTrackColor: Colors.white,
            inactiveTrackColor: Colors.white24,
            secondaryActiveTrackColor: Colors.white38,
            thumbColor: Colors.white,
          ),
          child: Slider(
            value: currentMs,
            secondaryTrackValue: bufferedMs,
            max: maxMs,
            onChanged: (value) => setState(() => _dragValueMs = value),
            onChangeEnd: (value) async {
              await ref
                  .read(audioHandlerProvider)
                  .seek(Duration(milliseconds: value.round()));
              if (mounted) {
                setState(() => _dragValueMs = null);
              }
            },
          ),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 4),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(
                _format(Duration(milliseconds: currentMs.round())),
                style: const TextStyle(
                  fontSize: 12,
                  color: AppTheme.textSecondary,
                ),
              ),
              Text(
                _format(duration),
                style: const TextStyle(
                  fontSize: 12,
                  color: AppTheme.textSecondary,
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  String _format(Duration d) {
    final total = d.inSeconds;
    final min = total ~/ 60;
    final sec = (total % 60).toString().padLeft(2, '0');
    return '$min:$sec';
  }
}

class _QueueSheet extends ConsumerWidget {
  const _QueueSheet();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final queue = ref.watch(queueProvider).valueOrNull ?? const <Track>[];
    final currentTrack = ref.watch(currentTrackProvider).valueOrNull;
    final handler = ref.read(audioHandlerProvider);

    return DraggableScrollableSheet(
      expand: false,
      initialChildSize: 0.65,
      minChildSize: 0.4,
      maxChildSize: 0.92,
      builder: (context, scrollController) {
        return Column(
          children: [
            const SizedBox(height: 12),
            Container(
              width: 36,
              height: 4,
              decoration: BoxDecoration(
                color: Colors.white24,
                borderRadius: BorderRadius.circular(2),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 14, 20, 8),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  const Text(
                    'Up Next',
                    style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700),
                  ),
                  Text(
                    '${queue.length} tracks',
                    style: const TextStyle(color: AppTheme.textSecondary),
                  ),
                ],
              ),
            ),
            const Divider(height: 1),
            Expanded(
              child: ListView.builder(
                controller: scrollController,
                itemCount: queue.length,
                itemBuilder: (context, index) {
                  final item = queue[index];
                  final isCurrent = item.id == currentTrack?.id;
                  return Dismissible(
                    key: ValueKey('q_${item.id}_$index'),
                    direction: DismissDirection.endToStart,
                    background: Container(
                      color: Colors.redAccent.withValues(alpha: 0.25),
                      alignment: Alignment.centerRight,
                      padding: const EdgeInsets.only(right: 20),
                      child: const Icon(Icons.delete_outline_rounded),
                    ),
                    onDismissed: (_) => handler.removeFromQueue(index),
                    child: ListTile(
                      onTap: () => handler.skipToQueueItem(index),
                      leading: ClipRRect(
                        borderRadius: BorderRadius.circular(6),
                        child: item.thumbnailUrl.isNotEmpty
                            ? CachedNetworkImage(
                                imageUrl: item.thumbnailUrl,
                                width: 44,
                                height: 44,
                                fit: BoxFit.cover,
                                memCacheWidth: 96,
                              )
                            : Container(
                                width: 44,
                                height: 44,
                                color: AppTheme.surfaceElevated,
                                child: const Icon(Icons.music_note_rounded),
                              ),
                      ),
                      title: Text(
                        item.title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontWeight:
                              isCurrent ? FontWeight.w700 : FontWeight.w500,
                          color: isCurrent
                              ? AppTheme.accent
                              : AppTheme.textPrimary,
                        ),
                      ),
                      subtitle: Text(
                        item.artist,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          color: AppTheme.textSecondary,
                          fontSize: 13,
                        ),
                      ),
                      trailing: isCurrent
                          ? const Icon(
                              Icons.equalizer_rounded,
                              color: AppTheme.accent,
                            )
                          : null,
                    ),
                  );
                },
              ),
            ),
          ],
        );
      },
    );
  }
}
