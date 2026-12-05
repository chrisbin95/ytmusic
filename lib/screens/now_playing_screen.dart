import 'package:audio_service/audio_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../models/track.dart';
import '../providers/app_providers.dart';
import '../theme/app_theme.dart';
import '../widgets/artwork_image.dart';
import '../widgets/audio_effects_sheet.dart';
import '../widgets/audio_visualizer.dart';
import '../widgets/playlist_picker_sheet.dart';
import '../widgets/sleep_timer_sheet.dart';
import '../widgets/youtube_embed_player.dart';

class NowPlayingScreen extends ConsumerWidget {
  const NowPlayingScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final ytTrack = ref.watch(activeYouTubeTrackProvider);
    if (ytTrack != null) {
      return _buildYouTubeForegroundView(context, ref, ytTrack);
    }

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
        const Color(0xFF0E2B1C);
    final blendedTop =
        Color.lerp(dominantColor, const Color(0xFF0E2B1C), 0.35)!;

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
    final sleepRemaining = ref.watch(sleepTimerProvider).valueOrNull;
    final playbackStatus = ref.watch(playbackStatusProvider).valueOrNull;
    final position =
        ref.watch(positionProvider).valueOrNull ?? Duration.zero;
    final speed = ref.watch(settingsProvider.select((s) => s.speed));
    final isLiked = ref.watch(
      likedTracksProvider.select((list) => list.any((t) => t.id == track.id)),
    );

    final handler = ref.read(audioHandlerProvider);
    final hasSleepTimer = sleepRemaining != null || handler.sleepAtEndOfTrack;
    final isActuallyPlaying = isPlaying &&
        processingState == AudioProcessingState.ready &&
        position > Duration.zero;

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
              blendedTop.withValues(alpha: 0.92),
              AppTheme.surface,
              AppTheme.background,
            ],
            stops: const [0.0, 0.45, 0.85],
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
                    color: AppTheme.accentBright,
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
                icon: Icon(
                  Icons.bedtime_rounded,
                  color: hasSleepTimer ? AppTheme.accentBright : Colors.white,
                ),
                tooltip: 'Sleep Timer',
                onPressed: () => showSleepTimerSheet(context),
              ),
              IconButton(
                icon: const Icon(Icons.equalizer_rounded),
                tooltip: 'Equalizer & Effects',
                onPressed: () => showAudioEffectsSheet(context),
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
                  const SizedBox(height: 14),
                  if (playbackStatus != null && !isActuallyPlaying)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 8),
                      child: _PlaybackStatusBadge(
                        status: playbackStatus,
                        onTap: () => _showDiagnosticsSheet(
                          context,
                          handler.diagnosticLogs,
                        ),
                      ),
                    ),
                  AudioVisualizer(
                    isPlaying: isActuallyPlaying,
                    speed: speed,
                    barCount: 28,
                    height: 30,
                  ),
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
                  const SizedBox(height: 16),
                  const _SeekBar(),
                  const SizedBox(height: 14),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      IconButton(
                        icon: Icon(
                          Icons.shuffle_rounded,
                          color: shuffleEnabled
                              ? AppTheme.accentBright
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
                      Container(
                        width: 72,
                        height: 72,
                        decoration: const BoxDecoration(
                          shape: BoxShape.circle,
                          gradient: AppTheme.emeraldGlowGradient,
                        ),
                        child: IconButton(
                          onPressed: isPlaying ? handler.pause : handler.play,
                          icon: isBuffering
                              ? const SizedBox(
                                  width: 28,
                                  height: 28,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 3,
                                    color: Colors.white,
                                  ),
                                )
                              : Icon(
                                  isPlaying
                                      ? Icons.pause_rounded
                                      : Icons.play_arrow_rounded,
                                  size: 40,
                                  color: Colors.white,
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
                              : AppTheme.accentBright,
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
                  const SizedBox(height: 18),
                  Container(
                    padding: const EdgeInsets.all(4),
                    decoration: BoxDecoration(
                      color: Colors.white.withValues(alpha: 0.06),
                      borderRadius: BorderRadius.circular(28),
                      border: Border.all(
                        color: AppTheme.accent.withValues(alpha: 0.22),
                      ),
                    ),
                    child: SingleChildScrollView(
                      scrollDirection: Axis.horizontal,
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          _TabPill(
                            icon: Icons.radio_rounded,
                            label: radioEnabled ? 'Radio On' : 'Radio',
                            active: radioEnabled,
                            onTap: () async {
                              final next = !radioEnabled;
                              await handler.setRadioEnabled(next);
                              if (next && context.mounted) {
                                ScaffoldMessenger.of(context).showSnackBar(
                                  const SnackBar(
                                    content: Text(
                                      'Radio mode active — queuing related tracks',
                                    ),
                                  ),
                                );
                              }
                            },
                          ),
                          _TabPill(
                            icon: Icons.queue_music_rounded,
                            label: 'Up Next',
                            onTap: () => _showQueueSheet(context),
                          ),
                          _TabPill(
                            icon: Icons.graphic_eq_rounded,
                            label: 'EQ & Pitch',
                            onTap: () => showAudioEffectsSheet(context),
                          ),
                          if (sleepRemaining != null)
                            _TabPill(
                              icon: Icons.bedtime_rounded,
                              label:
                                  '${sleepRemaining.inMinutes}:${(sleepRemaining.inSeconds % 60).toString().padLeft(2, '0')}',
                              active: true,
                              onTap: () => showSleepTimerSheet(context),
                            ),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(height: 18),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildYouTubeForegroundView(
    BuildContext context,
    WidgetRef ref,
    Track ytTrack,
  ) {
    final isLiked = ref.watch(
      likedTracksProvider.select((list) => list.any((t) => t.id == ytTrack.id)),
    );
    final hasAudiusTrack =
        ref.watch(currentTrackProvider).valueOrNull != null;

    return Scaffold(
      backgroundColor: AppTheme.background,
      appBar: AppBar(
        leading: IconButton(
          icon: const Icon(Icons.keyboard_arrow_down_rounded, size: 32),
          onPressed: () => Navigator.of(context).maybePop(),
        ),
        centerTitle: true,
        title: const Column(
          children: [
            Text(
              'YOUTUBE PLAYER',
              style: TextStyle(
                fontSize: 11,
                fontWeight: FontWeight.w700,
                letterSpacing: 1.4,
                color: AppTheme.accentBright,
              ),
            ),
            Text(
              'Foreground In-App Mode',
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w500,
                color: Colors.white,
              ),
            ),
          ],
        ),
      ),
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 24),
          child: Column(
            children: [
              const Spacer(flex: 1),
              YoutubeEmbedPlayer(videoId: ytTrack.id),
              const SizedBox(height: 16),
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 6,
                ),
                decoration: BoxDecoration(
                  color: AppTheme.accent.withValues(alpha: 0.14),
                  borderRadius: BorderRadius.circular(20),
                  border: Border.all(
                    color: AppTheme.accent.withValues(alpha: 0.35),
                  ),
                ),
                child: const Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      Icons.ondemand_video_rounded,
                      size: 15,
                      color: AppTheme.accentBright,
                    ),
                    SizedBox(width: 6),
                    Text(
                      'Pauses when backgrounded (YouTube policy)',
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                        color: Colors.white,
                      ),
                    ),
                  ],
                ),
              ),
              const Spacer(flex: 1),
              _TrackHeader(
                track: ytTrack,
                isLiked: isLiked,
                onToggleLike: () => ref
                    .read(likedTracksProvider.notifier)
                    .toggleLike(ytTrack),
                onAddToPlaylist: () =>
                    showPlaylistPickerSheet(context, ytTrack),
              ),
              const SizedBox(height: 20),
              if (hasAudiusTrack)
                OutlinedButton.icon(
                  onPressed: () {
                    ref.read(activeYouTubeTrackProvider.notifier).clear();
                  },
                  icon: const Icon(Icons.graphic_eq_rounded),
                  label: const Text('Return to Audius Background Player'),
                ),
              const Spacer(flex: 1),
            ],
          ),
        ),
      ),
    );
  }

  void _showDiagnosticsSheet(BuildContext context, List<String> logs) {
    final text = logs.isEmpty ? 'No playback logs yet.' : logs.join('\n');
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: AppTheme.surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (ctx) => Padding(
        padding: const EdgeInsets.fromLTRB(20, 16, 20, 24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                const Text(
                  'Playback Diagnostics',
                  style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
                ),
                TextButton.icon(
                  onPressed: () {
                    Clipboard.setData(ClipboardData(text: text));
                    Navigator.of(ctx).pop();
                    ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(content: Text('Playback log copied')),
                    );
                  },
                  icon: const Icon(Icons.copy_rounded, size: 16),
                  label: const Text('Copy'),
                ),
              ],
            ),
            const SizedBox(height: 8),
            ConstrainedBox(
              constraints: const BoxConstraints(maxHeight: 280),
              child: SingleChildScrollView(
                child: SelectableText(
                  text,
                  style: const TextStyle(
                    fontFamily: 'monospace',
                    fontSize: 11.5,
                    color: AppTheme.textSecondary,
                    height: 1.4,
                  ),
                ),
              ),
            ),
          ],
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

class _TabPill extends StatelessWidget {
  const _TabPill({
    required this.icon,
    required this.label,
    required this.onTap,
    this.active = false,
  });

  final IconData icon;
  final String label;
  final VoidCallback onTap;
  final bool active;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(24),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 200),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(24),
          gradient: active ? AppTheme.emeraldGlowGradient : null,
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              icon,
              size: 16,
              color: active ? Colors.white : Colors.white70,
            ),
            const SizedBox(width: 6),
            Text(
              label,
              style: TextStyle(
                fontSize: 12,
                fontWeight: active ? FontWeight.w700 : FontWeight.w600,
                color: Colors.white,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _PlaybackStatusBadge extends StatelessWidget {
  const _PlaybackStatusBadge({required this.status, this.onTap});

  final String status;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final isError = status.startsWith('Error');
    final IconData icon;
    if (isError) {
      icon = Icons.error_outline_rounded;
    } else if (status.contains('Buffering')) {
      icon = Icons.downloading_rounded;
    } else if (status.contains('Connecting')) {
      icon = Icons.wifi_tethering_rounded;
    } else {
      icon = Icons.graphic_eq_rounded;
    }

    final color = isError ? Colors.redAccent : AppTheme.accentBright;

    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(20),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
        decoration: BoxDecoration(
          color: color.withValues(alpha: 0.14),
          borderRadius: BorderRadius.circular(20),
          border: Border.all(color: color.withValues(alpha: 0.35)),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 15, color: color),
            const SizedBox(width: 6),
            Flexible(
              child: Text(
                status,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                  color: isError ? Colors.redAccent : Colors.white,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _ArtworkCard extends StatelessWidget {
  const _ArtworkCard({required this.artworkUrl});

  final String artworkUrl;

  @override
  Widget build(BuildContext context) {
    final size = (MediaQuery.sizeOf(context).width - 72).clamp(210.0, 320.0);
    return Hero(
      tag: 'now_playing_artwork',
      child: Container(
        width: size,
        height: size,
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(20),
          border: Border.all(
            color: AppTheme.accent.withValues(alpha: 0.28),
            width: 1.2,
          ),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withValues(alpha: 0.5),
              blurRadius: 30,
              offset: const Offset(0, 14),
            ),
          ],
        ),
        child: ArtworkImage(
          url: artworkUrl,
          width: size,
          height: size,
          borderRadius: 19,
          memCacheWidth: 544,
          iconSize: 80,
        ),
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
              _MarqueeText(
                text: track.title,
                resetKey: track.id,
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
            color: isLiked ? AppTheme.accentBright : Colors.white,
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

class _MarqueeText extends StatefulWidget {
  const _MarqueeText({
    required this.text,
    required this.resetKey,
    required this.style,
  });

  final String text;
  final String resetKey;
  final TextStyle style;

  @override
  State<_MarqueeText> createState() => _MarqueeTextState();
}

class _MarqueeTextState extends State<_MarqueeText> {
  final ScrollController _scrollController = ScrollController();
  int _generation = 0;
  bool _isOverflowing = false;

  @override
  void didUpdateWidget(covariant _MarqueeText oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.text != widget.text ||
        oldWidget.resetKey != widget.resetKey) {
      _generation++;
      if (_scrollController.hasClients) {
        _scrollController.jumpTo(0);
      }
      _scheduleMarquee();
    }
  }

  @override
  void dispose() {
    _generation++;
    _scrollController.dispose();
    super.dispose();
  }

  void _scheduleMarquee() {
    final gen = _generation;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || gen != _generation) return;
      if (_isOverflowing && !MediaQuery.disableAnimationsOf(context)) {
        _runMarqueeLoop(gen);
      }
    });
  }

  Future<void> _runMarqueeLoop(int gen) async {
    while (mounted && gen == _generation) {
      await Future<void>.delayed(const Duration(milliseconds: 1400));
      if (!mounted || gen != _generation || !_scrollController.hasClients) {
        return;
      }
      final maxExtent = _scrollController.position.maxScrollExtent;
      if (maxExtent <= 0) return;

      final scrollMs = (maxExtent / 38 * 1000).round().clamp(1500, 12000);
      await _scrollController.animateTo(
        maxExtent,
        duration: Duration(milliseconds: scrollMs),
        curve: Curves.linear,
      );
      if (!mounted || gen != _generation) return;

      await Future<void>.delayed(const Duration(milliseconds: 1100));
      if (!mounted || gen != _generation || !_scrollController.hasClients) {
        return;
      }

      await _scrollController.animateTo(
        0,
        duration: const Duration(milliseconds: 550),
        curve: Curves.easeInOut,
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final disableAnimations = MediaQuery.disableAnimationsOf(context);
    final effectiveStyle = DefaultTextStyle.of(context).style.merge(widget.style);

    return Semantics(
      label: widget.text,
      child: ExcludeSemantics(
        child: LayoutBuilder(
          builder: (context, constraints) {
            final painter = TextPainter(
              text: TextSpan(text: widget.text, style: effectiveStyle),
              maxLines: 1,
              textDirection: Directionality.of(context),
              textScaler: MediaQuery.textScalerOf(context),
            )..layout();

            final overflows = painter.width > constraints.maxWidth;
            if (overflows != _isOverflowing) {
              _isOverflowing = overflows;
              if (overflows && !disableAnimations) {
                _generation++;
                _scheduleMarquee();
              }
            }

            if (!overflows || disableAnimations) {
              return Text(
                widget.text,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: widget.style,
              );
            }

            return ClipRect(
              child: SingleChildScrollView(
                controller: _scrollController,
                scrollDirection: Axis.horizontal,
                physics: const NeverScrollableScrollPhysics(),
                child: Text(
                  widget.text,
                  maxLines: 1,
                  softWrap: false,
                  style: widget.style,
                ),
              ),
            );
          },
        ),
      ),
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
            activeTrackColor: AppTheme.accentBright,
            inactiveTrackColor: Colors.white24,
            secondaryActiveTrackColor: AppTheme.accent.withValues(alpha: 0.4),
            thumbColor: AppTheme.accentBright,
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
                      leading: ArtworkImage(
                        url: item.thumbnailUrl,
                        width: 44,
                        height: 44,
                        borderRadius: 6,
                        memCacheWidth: 96,
                      ),
                      title: Text(
                        item.title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontWeight:
                              isCurrent ? FontWeight.w700 : FontWeight.w500,
                          color: isCurrent
                              ? AppTheme.accentBright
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
                              color: AppTheme.accentBright,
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
