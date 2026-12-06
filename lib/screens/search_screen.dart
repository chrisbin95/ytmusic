import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:permission_handler/permission_handler.dart';

import '../models/home_feed.dart';
import '../models/search_result.dart';
import '../models/track.dart';
import '../providers/app_providers.dart';
import '../services/media/media_contracts.dart';
import '../services/retry_helper.dart';
import '../theme/app_theme.dart';
import '../widgets/artwork_image.dart';
import '../widgets/error_retry_view.dart';
import '../widgets/glass_container.dart';
import '../widgets/track_tile.dart';
import 'now_playing_screen.dart';

class SearchScreen extends ConsumerStatefulWidget {
  const SearchScreen({super.key});

  @override
  ConsumerState<SearchScreen> createState() => _SearchScreenState();
}

class _SearchScreenState extends ConsumerState<SearchScreen> {
  final TextEditingController _controller = TextEditingController();
  final FocusNode _searchFocusNode = FocusNode();

  @override
  void dispose() {
    _searchFocusNode.dispose();
    _controller.dispose();
    super.dispose();
  }

  void _unfocusSearch() {
    _searchFocusNode.unfocus();
    FocusManager.instance.primaryFocus?.unfocus();
  }

  void _triggerQuickSearch(String query) {
    _unfocusSearch();
    _controller.text = query;
    _controller.selection = TextSelection.fromPosition(
      TextPosition(offset: query.length),
    );
    ref.read(searchControllerProvider.notifier).submitSearch(query);
  }

  Future<void> _onTrackTapped(Track track, List<Track> queue) async {
    _unfocusSearch();
    final handler = ref.read(audioHandlerProvider);
    if (track.provider == MediaProviderId.youtube) {
      await handler.pause();
      ref.read(activeYouTubeTrackProvider.notifier).select(track);
      if (mounted) {
        await Navigator.of(context).push(
          MaterialPageRoute<void>(builder: (_) => const NowPlayingScreen()),
        );
      }
      return;
    }
    ref.read(activeYouTubeTrackProvider.notifier).clear();
    await handler.playTrack(track, newQueue: queue);
  }

  @override
  Widget build(BuildContext context) {
    final searchState = ref.watch(searchControllerProvider);
    final activeProvider = ref.watch(activeSearchProviderProvider);
    final history = ref.watch(searchHistoryProvider);
    final notifier = ref.read(searchControllerProvider.notifier);

    return ListenableBuilder(
      listenable: _searchFocusNode,
      builder: (context, child) {
        return PopScope(
          canPop: !_searchFocusNode.hasFocus,
          onPopInvokedWithResult: (didPop, _) {
            if (!didPop && _searchFocusNode.hasFocus) {
              _unfocusSearch();
            }
          },
          child: child!,
        );
      },
      child: Scaffold(
      backgroundColor: Colors.transparent,
      appBar: AppBar(
        title: Row(
          children: [
            Container(
              padding: const EdgeInsets.all(6),
              decoration: BoxDecoration(
                gradient: AppTheme.emeraldGlowGradient,
                borderRadius: BorderRadius.circular(10),
              ),
              child: const Icon(
                Icons.graphic_eq_rounded,
                color: Colors.white,
                size: 20,
              ),
            ),
            const SizedBox(width: 10),
            const Text('YTMusic'),
          ],
        ),
      ),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 10),
            child: GlassContainer(
              borderRadius: 14,
              opacity: 0.65,
              borderColor: AppTheme.accent.withValues(alpha: 0.25),
              child: TextField(
                controller: _controller,
                focusNode: _searchFocusNode,
                onChanged: notifier.onQueryChanged,
                onSubmitted: (value) {
                  _unfocusSearch();
                  notifier.submitSearch(value);
                },
                onTapOutside: (_) => _unfocusSearch(),
                textInputAction: TextInputAction.search,
                decoration: InputDecoration(
                  hintText: 'Search songs, albums, or artists...',
                  hintStyle: const TextStyle(color: AppTheme.textSecondary),
                  prefixIcon: const Icon(
                    Icons.search_rounded,
                    color: AppTheme.accentBright,
                  ),
                  suffixIcon: searchState.query.isNotEmpty
                      ? IconButton(
                          icon: const Icon(Icons.clear_rounded),
                          onPressed: () {
                            _controller.clear();
                            notifier.onQueryChanged('');
                            _unfocusSearch();
                          },
                        )
                      : null,
                  border: InputBorder.none,
                  contentPadding: const EdgeInsets.symmetric(vertical: 14),
                ),
              ),
            ),
          ),
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
            child: Row(
              children: MediaProviderId.values.map((provider) {
                final selected = activeProvider == provider;
                final icon = switch (provider) {
                  MediaProviderId.audius => Icons.graphic_eq_rounded,
                  MediaProviderId.youtube => Icons.ondemand_video_rounded,
                  MediaProviderId.local => Icons.library_music_rounded,
                };
                final label = switch (provider) {
                  MediaProviderId.audius => 'Audius • Background',
                  MediaProviderId.youtube => 'YouTube • Video',
                  MediaProviderId.local => 'Local Music',
                };
                return Padding(
                  padding: const EdgeInsets.only(right: 8),
                  child: ChoiceChip(
                    avatar: Icon(
                      icon,
                      size: 16,
                      color: selected ? AppTheme.accentBright : Colors.white70,
                    ),
                    label: Text(
                      label,
                      style: TextStyle(
                        fontSize: 12,
                        color: Colors.white,
                        fontWeight:
                            selected ? FontWeight.w700 : FontWeight.w500,
                      ),
                    ),
                    selected: selected,
                    showCheckmark: false,
                    onSelected: (_) {
                      ref
                          .read(activeSearchProviderProvider.notifier)
                          .select(provider);
                      if (provider == MediaProviderId.local) {
                        final localState = ref.read(localTracksProvider);
                        if (localState.tracks.isEmpty &&
                            !localState.isScanning) {
                          ref
                              .read(localTracksProvider.notifier)
                              .scanDevice(promptPermission: true);
                        }
                        return;
                      }
                      if (searchState.query.trim().isNotEmpty) {
                        notifier.submitSearch(searchState.query);
                      }
                    },
                    selectedColor: AppTheme.accent.withValues(alpha: 0.35),
                    backgroundColor: AppTheme.surface,
                    side: BorderSide(
                      color: selected ? AppTheme.accentBright : Colors.white12,
                    ),
                  ),
                );
              }).toList(),
            ),
          ),
          if (searchState.query.trim().isNotEmpty &&
              activeProvider == MediaProviderId.audius) ...[
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: Row(
                children: SearchCategory.values.map((category) {
                  final selected = searchState.category == category;
                  return Padding(
                    padding: const EdgeInsets.only(right: 8),
                    child: ChoiceChip(
                      label: Text(
                        category.label,
                        style: TextStyle(
                          color: Colors.white,
                          fontWeight:
                              selected ? FontWeight.w700 : FontWeight.w500,
                        ),
                      ),
                      selected: selected,
                      showCheckmark: false,
                      onSelected: (_) => notifier.setCategory(category),
                      selectedColor: AppTheme.accent.withValues(alpha: 0.35),
                      backgroundColor: AppTheme.surface,
                      side: BorderSide(
                        color: selected ? AppTheme.accentBright : Colors.white12,
                      ),
                    ),
                  );
                }).toList(),
              ),
            ),
            const SizedBox(height: 8),
          ],
          Expanded(
            child: GestureDetector(
              behavior: HitTestBehavior.translucent,
              onTap: _unfocusSearch,
              child: NotificationListener<ScrollStartNotification>(
                onNotification: (notification) {
                  if (notification.dragDetails != null &&
                      _searchFocusNode.hasFocus) {
                    _unfocusSearch();
                  }
                  return false;
                },
                child: _buildBody(searchState, history),
              ),
            ),
          ),
        ],
      ),
    ),
    );
  }

  Widget _buildBody(SearchState searchState, List<String> history) {
    final activeProvider = ref.watch(activeSearchProviderProvider);
    if (activeProvider == MediaProviderId.local) {
      return _buildLocalMusicView(searchState.query);
    }

    if (searchState.query.trim().isEmpty) {
      return _buildHomeFeed(history);
    }

    if (searchState.isLoading) {
      return const Center(
        child: CircularProgressIndicator(color: AppTheme.accentBright),
      );
    }

    if (searchState.errorMessage != null) {
      return ErrorRetryView(
        message: searchState.errorMessage!,
        onRetry: () => ref
            .read(searchControllerProvider.notifier)
            .submitSearch(searchState.query),
      );
    }

    final results = searchState.results;
    if (results.isEmpty) {
      return const ErrorRetryView(
        icon: Icons.search_off_rounded,
        message: 'No matching songs, albums, or artists found.',
      );
    }

    return CustomScrollView(
      slivers: [
        if (results.artists.isNotEmpty)
          SliverToBoxAdapter(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const _SectionHeader(title: 'Artists'),
                SizedBox(
                  height: 132,
                  child: ListView.builder(
                    scrollDirection: Axis.horizontal,
                    padding: const EdgeInsets.symmetric(horizontal: 16),
                    itemCount: results.artists.length,
                    itemBuilder: (context, index) {
                      final artist = results.artists[index];
                      return GestureDetector(
                        onTap: () => _triggerQuickSearch(artist.name),
                        child: Container(
                          width: 96,
                          margin: const EdgeInsets.only(right: 14),
                          child: Column(
                            children: [
                              ArtworkImage(
                                url: artist.thumbnailUrl,
                                width: 80,
                                height: 80,
                                borderRadius: 40,
                                memCacheWidth: 160,
                                memCacheHeight: 160,
                                maxWidthDiskCache: 320,
                                maxHeightDiskCache: 320,
                                fallbackIcon: Icons.person_rounded,
                                iconSize: 34,
                              ),
                              const SizedBox(height: 8),
                              Text(
                                artist.name,
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                textAlign: TextAlign.center,
                                style: const TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ],
                          ),
                        ),
                      );
                    },
                  ),
                ),
              ],
            ),
          ),
        if (results.albums.isNotEmpty)
          SliverToBoxAdapter(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const _SectionHeader(title: 'Albums'),
                SizedBox(
                  height: 176,
                  child: ListView.builder(
                    scrollDirection: Axis.horizontal,
                    padding: const EdgeInsets.symmetric(horizontal: 16),
                    itemCount: results.albums.length,
                    itemBuilder: (context, index) {
                      final album = results.albums[index];
                      return GestureDetector(
                        onTap: () => _triggerQuickSearch(
                          '${album.title} ${album.artist}',
                        ),
                        child: Container(
                          width: 124,
                          margin: const EdgeInsets.only(right: 14),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              ArtworkImage(
                                url: album.thumbnailUrl,
                                width: 124,
                                height: 124,
                                borderRadius: 12,
                                memCacheWidth: 248,
                                memCacheHeight: 248,
                                maxWidthDiskCache: 480,
                                maxHeightDiskCache: 480,
                                fallbackIcon: Icons.album_rounded,
                              ),
                              const SizedBox(height: 6),
                              Text(
                                album.title,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  fontSize: 13,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                              Text(
                                album.artist,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  fontSize: 11,
                                  color: AppTheme.textSecondary,
                                ),
                              ),
                            ],
                          ),
                        ),
                      );
                    },
                  ),
                ),
              ],
            ),
          ),
        if (results.songs.isNotEmpty) ...[
          const SliverToBoxAdapter(
            child: _SectionHeader(title: 'Songs'),
          ),
          SliverList.builder(
            itemCount: results.songs.length,
            itemBuilder: (context, index) {
              final track = results.songs[index];
              return TrackTile(
                track: track,
                onTap: () => _onTrackTapped(track, results.songs),
              );
            },
          ),
        ],
        const SliverPadding(padding: EdgeInsets.only(bottom: 110)),
      ],
    );
  }

  Widget _buildLocalMusicView(String rawQuery) {
    final localState = ref.watch(localTracksProvider);
    final localNotifier = ref.read(localTracksProvider.notifier);
    final query = rawQuery.trim().toLowerCase();
    final tracks = query.isEmpty
        ? localState.tracks
        : localState.tracks
            .where(
              (t) =>
                  t.title.toLowerCase().contains(query) ||
                  t.artist.toLowerCase().contains(query),
            )
            .toList();

    if (localState.isScanning && localState.tracks.isEmpty) {
      return const Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            CircularProgressIndicator(color: AppTheme.accentBright),
            SizedBox(height: 12),
            Text(
              'Scanning phone storage for music...',
              style: TextStyle(color: AppTheme.textSecondary, fontSize: 13),
            ),
          ],
        ),
      );
    }

    if (localState.permissionDenied && localState.tracks.isEmpty) {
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
                'Allow Audio Access',
                style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
              ),
              const SizedBox(height: 6),
              const Text(
                'Allow audio storage permission to scan and list music files stored on your phone.',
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
                icon: const Icon(Icons.folder_open_rounded),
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
                size: 42,
                color: AppTheme.textSecondary,
              ),
              const SizedBox(height: 10),
              Text(
                query.isEmpty
                    ? 'No local audio files found yet.'
                    : 'No local songs match "$rawQuery".',
                textAlign: TextAlign.center,
                style: const TextStyle(color: AppTheme.textSecondary),
              ),
              if (query.isEmpty) ...[
                const SizedBox(height: 14),
                FilledButton.icon(
                  onPressed: () =>
                      localNotifier.scanDevice(promptPermission: true),
                  icon: const Icon(Icons.refresh_rounded),
                  label: const Text('Scan Phone Storage'),
                ),
              ],
            ],
          ),
        ),
      );
    }

    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 4, 12, 4),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(
                '${tracks.length} local ${tracks.length == 1 ? 'song' : 'songs'}',
                style: const TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                  color: AppTheme.textSecondary,
                ),
              ),
              TextButton.icon(
                onPressed: localState.isScanning
                    ? null
                    : () => localNotifier.scanDevice(promptPermission: true),
                icon: localState.isScanning
                    ? const SizedBox(
                        width: 14,
                        height: 14,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.refresh_rounded, size: 18),
                label: const Text('Rescan'),
              ),
            ],
          ),
        ),
        Expanded(
          child: ListView.builder(
            padding: const EdgeInsets.only(bottom: 110),
            itemCount: tracks.length,
            itemBuilder: (context, index) {
              final track = tracks[index];
              return TrackTile(
                track: track,
                onTap: () => _onTrackTapped(track, tracks),
              );
            },
          ),
        ),
      ],
    );
  }

  Widget _buildHomeFeed(List<String> history) {
    final feedAsync = ref.watch(homeFeedProvider);
    final suggestedAsync = ref.watch(suggestedForYouProvider);

    return RefreshIndicator(
      color: AppTheme.accentBright,
      backgroundColor: AppTheme.surfaceElevated,
      onRefresh: () async {
        ref.invalidate(homeFeedProvider);
        ref.invalidate(suggestedForYouProvider);
        await ref.read(homeFeedProvider.future);
      },
      child: ListView(
        padding: const EdgeInsets.only(bottom: 110),
        children: [
          if (history.isNotEmpty) ...[
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 4),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  const Text(
                    'Recent Searches',
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w700,
                      color: AppTheme.textSecondary,
                    ),
                  ),
                  GestureDetector(
                    onTap: () =>
                        ref.read(searchHistoryProvider.notifier).clear(),
                    child: const Text(
                      'Clear',
                      style: TextStyle(
                        fontSize: 12,
                        color: AppTheme.accentBright,
                      ),
                    ),
                  ),
                ],
              ),
            ),
            SizedBox(
              height: 40,
              child: ListView.builder(
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.symmetric(horizontal: 16),
                itemCount: history.length,
                itemBuilder: (context, index) {
                  final q = history[index];
                  return Padding(
                    padding: const EdgeInsets.only(right: 8),
                    child: InputChip(
                      label: Text(q, style: const TextStyle(fontSize: 12)),
                      backgroundColor: AppTheme.surface,
                      side: BorderSide(
                        color: AppTheme.accent.withValues(alpha: 0.2),
                      ),
                      onPressed: () => _triggerQuickSearch(q),
                      onDeleted: () =>
                          ref.read(searchHistoryProvider.notifier).remove(q),
                    ),
                  );
                },
              ),
            ),
          ],
          const _SectionHeader(title: 'Vibes'),
          SizedBox(
            height: 34,
            child: ListView.builder(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 16),
              itemCount: HomeFeedData.vibes.length,
              itemBuilder: (context, index) {
                final vibe = HomeFeedData.vibes[index];
                return Padding(
                  padding: const EdgeInsets.only(right: 8),
                  child: InkWell(
                    onTap: () => _triggerQuickSearch(vibe.query),
                    borderRadius: BorderRadius.circular(18),
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 14,
                        vertical: 6,
                      ),
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(18),
                        gradient: LinearGradient(
                          colors: [
                            AppTheme.accent.withValues(alpha: 0.28),
                            AppTheme.surfaceElevated,
                          ],
                        ),
                        border: Border.all(
                          color: AppTheme.accent.withValues(alpha: 0.35),
                        ),
                      ),
                      child: Center(
                        child: Text(
                          vibe.label,
                          style: const TextStyle(
                            fontWeight: FontWeight.w600,
                            fontSize: 13,
                          ),
                        ),
                      ),
                    ),
                  ),
                );
              },
            ),
          ),
          suggestedAsync.maybeWhen(
            data: (suggested) => suggested.isEmpty
                ? const SizedBox.shrink()
                : _HorizontalTrackCarousel(
                    title: 'Suggested for you',
                    tracks: suggested,
                    onTapTrack: (t) => _onTrackTapped(t, suggested),
                  ),
            orElse: () => const SizedBox.shrink(),
          ),
          feedAsync.when(
            loading: () => const Padding(
              padding: EdgeInsets.symmetric(vertical: 48),
              child: Center(
                child: CircularProgressIndicator(color: AppTheme.accentBright),
              ),
            ),
            error: (err, _) => ErrorRetryView(
              message:
                  'Could not load discovery feed (${friendlyErrorMessage(err)})',
              onRetry: () => ref.invalidate(homeFeedProvider),
            ),
            data: (feed) => Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (feed.quickPicks.isNotEmpty) ...[
                  const _SectionHeader(title: 'Quick Picks'),
                  ...feed.quickPicks.take(5).map(
                        (track) => TrackTile(
                          track: track,
                          onTap: () => _onTrackTapped(track, feed.quickPicks),
                        ),
                      ),
                ],
                if (feed.latestHits.isNotEmpty)
                  _HorizontalTrackCarousel(
                    title: 'Latest Hits',
                    tracks: feed.latestHits,
                    onTapTrack: (t) => _onTrackTapped(t, feed.latestHits),
                  ),
                if (feed.madeForYou.isNotEmpty)
                  _HorizontalTrackCarousel(
                    title: 'Made For You',
                    tracks: feed.madeForYou,
                    onTapTrack: (t) => _onTrackTapped(t, feed.madeForYou),
                  ),
                const _SectionHeader(title: 'Discover by Genre'),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  child: GridView.builder(
                    shrinkWrap: true,
                    physics: const NeverScrollableScrollPhysics(),
                    itemCount: HomeFeedData.genres.length,
                    gridDelegate:
                        const SliverGridDelegateWithFixedCrossAxisCount(
                      crossAxisCount: 2,
                      mainAxisSpacing: 10,
                      crossAxisSpacing: 10,
                      childAspectRatio: 2.8,
                    ),
                    itemBuilder: (context, index) {
                      final genre = HomeFeedData.genres[index];
                      return InkWell(
                        onTap: () => _triggerQuickSearch(genre.query),
                        borderRadius: BorderRadius.circular(14),
                        child: Container(
                          padding: const EdgeInsets.symmetric(horizontal: 14),
                          decoration: BoxDecoration(
                            borderRadius: BorderRadius.circular(14),
                            gradient: LinearGradient(
                              begin: Alignment.topLeft,
                              end: Alignment.bottomRight,
                              colors: [
                                index.isEven
                                    ? AppTheme.accent.withValues(alpha: 0.25)
                                    : const Color(0xFF0E3A23),
                                AppTheme.surface,
                              ],
                            ),
                            border: Border.all(
                              color: AppTheme.accent.withValues(alpha: 0.25),
                            ),
                          ),
                          child: Row(
                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                            children: [
                              Text(
                                genre.label,
                                style: const TextStyle(
                                  fontWeight: FontWeight.w700,
                                  fontSize: 14,
                                ),
                              ),
                              const Icon(
                                Icons.play_circle_fill_rounded,
                                color: AppTheme.accentBright,
                                size: 22,
                              ),
                            ],
                          ),
                        ),
                      );
                    },
                  ),
                ),
                if (feed.newAndNow.isNotEmpty)
                  _HorizontalTrackCarousel(
                    title: 'New & Now Hits',
                    tracks: feed.newAndNow,
                    onTapTrack: (t) => _onTrackTapped(t, feed.newAndNow),
                  ),
                ...feed.extraSections.map(
                  (section) => _HorizontalTrackCarousel(
                    title: section.title,
                    tracks: section.tracks,
                    onTapTrack: (t) => _onTrackTapped(t, section.tracks),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _HorizontalTrackCarousel extends StatelessWidget {
  const _HorizontalTrackCarousel({
    required this.title,
    required this.tracks,
    required this.onTapTrack,
  });

  final String title;
  final List<Track> tracks;
  final ValueChanged<Track> onTapTrack;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _SectionHeader(title: title),
        SizedBox(
          height: 184,
          child: ListView.builder(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 16),
            itemCount: tracks.length,
            itemBuilder: (context, index) {
              final track = tracks[index];
              return GestureDetector(
                onTap: () => onTapTrack(track),
                child: Container(
                  width: 132,
                  margin: const EdgeInsets.only(right: 12),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      ArtworkImage(
                        url: track.thumbnailUrl.isNotEmpty
                            ? track.thumbnailUrl
                            : track.artworkUrl,
                        width: 132,
                        height: 132,
                        borderRadius: 14,
                        memCacheWidth: 264,
                        memCacheHeight: 264,
                        maxWidthDiskCache: 480,
                        maxHeightDiskCache: 480,
                      ),
                      const SizedBox(height: 6),
                      Text(
                        track.title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      Text(
                        track.artist,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 11,
                          color: AppTheme.textSecondary,
                        ),
                      ),
                    ],
                  ),
                ),
              );
            },
          ),
        ),
      ],
    );
  }
}

class _SectionHeader extends StatelessWidget {
  const _SectionHeader({required this.title});

  final String title;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 18, 16, 10),
      child: Text(
        title,
        style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700),
      ),
    );
  }
}
