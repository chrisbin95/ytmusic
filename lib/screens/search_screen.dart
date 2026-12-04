import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../models/search_result.dart';
import '../providers/app_providers.dart';
import '../theme/app_theme.dart';
import '../widgets/track_tile.dart';

class SearchScreen extends ConsumerStatefulWidget {
  const SearchScreen({super.key});

  @override
  ConsumerState<SearchScreen> createState() => _SearchScreenState();
}

class _SearchScreenState extends ConsumerState<SearchScreen> {
  final TextEditingController _controller = TextEditingController();

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _triggerQuickSearch(String query) {
    _controller.text = query;
    _controller.selection = TextSelection.fromPosition(
      TextPosition(offset: query.length),
    );
    ref.read(searchControllerProvider.notifier).submitSearch(query);
  }

  @override
  Widget build(BuildContext context) {
    final searchState = ref.watch(searchControllerProvider);
    final history = ref.watch(searchHistoryProvider);
    final notifier = ref.read(searchControllerProvider.notifier);

    return Scaffold(
      appBar: AppBar(
        title: const Text('Discover'),
      ),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 10),
            child: TextField(
              controller: _controller,
              onChanged: notifier.onQueryChanged,
              onSubmitted: notifier.submitSearch,
              textInputAction: TextInputAction.search,
              decoration: InputDecoration(
                hintText: 'Songs, albums, or artists...',
                hintStyle: const TextStyle(color: AppTheme.textSecondary),
                prefixIcon: const Icon(Icons.search_rounded),
                suffixIcon: searchState.query.isNotEmpty
                    ? IconButton(
                        icon: const Icon(Icons.clear_rounded),
                        onPressed: () {
                          _controller.clear();
                          notifier.onQueryChanged('');
                        },
                      )
                    : null,
                filled: true,
                fillColor: AppTheme.surfaceElevated,
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(14),
                  borderSide: BorderSide.none,
                ),
                contentPadding: const EdgeInsets.symmetric(vertical: 12),
              ),
            ),
          ),
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Row(
              children: SearchCategory.values.map((category) {
                final selected = searchState.category == category;
                return Padding(
                  padding: const EdgeInsets.only(right: 8),
                  child: ChoiceChip(
                    label: Text(category.label),
                    selected: selected,
                    onSelected: (_) => notifier.setCategory(category),
                    selectedColor: AppTheme.accent.withValues(alpha: 0.28),
                    backgroundColor: AppTheme.surface,
                    side: BorderSide(
                      color: selected ? AppTheme.accent : Colors.white12,
                    ),
                  ),
                );
              }).toList(),
            ),
          ),
          const SizedBox(height: 8),
          Expanded(
            child: _buildBody(searchState, history),
          ),
        ],
      ),
    );
  }

  Widget _buildBody(SearchState searchState, List<String> history) {
    if (searchState.query.trim().isEmpty) {
      return _buildHistoryView(history);
    }

    if (searchState.isLoading) {
      return const Center(
        child: CircularProgressIndicator(color: AppTheme.accent),
      );
    }

    if (searchState.errorMessage != null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(
                Icons.wifi_off_rounded,
                size: 48,
                color: AppTheme.textSecondary,
              ),
              const SizedBox(height: 12),
              Text(
                searchState.errorMessage!,
                textAlign: TextAlign.center,
                style: const TextStyle(color: AppTheme.textSecondary),
              ),
              const SizedBox(height: 16),
              FilledButton(
                onPressed: () => ref
                    .read(searchControllerProvider.notifier)
                    .submitSearch(searchState.query),
                child: const Text('Retry'),
              ),
            ],
          ),
        ),
      );
    }

    final results = searchState.results;
    if (results.isEmpty) {
      return const Center(
        child: Text(
          'No results found',
          style: TextStyle(color: AppTheme.textSecondary),
        ),
      );
    }

    final handler = ref.read(audioHandlerProvider);

    return ListView(
      padding: const EdgeInsets.only(bottom: 100),
      children: [
        if (results.artists.isNotEmpty) ...[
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
                        CircleAvatar(
                          radius: 40,
                          backgroundColor: AppTheme.surfaceElevated,
                          backgroundImage: artist.thumbnailUrl.isNotEmpty
                              ? CachedNetworkImageProvider(artist.thumbnailUrl)
                              : null,
                          child: artist.thumbnailUrl.isEmpty
                              ? const Icon(Icons.person_rounded, size: 34)
                              : null,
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
        if (results.albums.isNotEmpty) ...[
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
                  onTap: () =>
                      _triggerQuickSearch('${album.title} ${album.artist}'),
                  child: Container(
                    width: 124,
                    margin: const EdgeInsets.only(right: 14),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        ClipRRect(
                          borderRadius: BorderRadius.circular(10),
                          child: album.thumbnailUrl.isNotEmpty
                              ? CachedNetworkImage(
                                  imageUrl: album.thumbnailUrl,
                                  width: 124,
                                  height: 124,
                                  fit: BoxFit.cover,
                                  memCacheWidth: 256,
                                )
                              : Container(
                                  width: 124,
                                  height: 124,
                                  color: AppTheme.surfaceElevated,
                                  child: const Icon(Icons.album_rounded),
                                ),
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
        if (results.songs.isNotEmpty) ...[
          const _SectionHeader(title: 'Songs'),
          ...results.songs.map(
            (track) => TrackTile(
              track: track,
              onTap: () =>
                  handler.playTrack(track, newQueue: results.songs),
            ),
          ),
        ],
      ],
    );
  }

  Widget _buildHistoryView(List<String> history) {
    if (history.isEmpty) {
      return const Center(
        child: Padding(
          padding: EdgeInsets.all(32),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                Icons.graphic_eq_rounded,
                size: 56,
                color: AppTheme.textSecondary,
              ),
              SizedBox(height: 12),
              Text(
                'Search YouTube Music',
                style: TextStyle(fontSize: 17, fontWeight: FontWeight.w600),
              ),
              SizedBox(height: 6),
              Text(
                'Find songs, albums, and artists or start an endless Radio queue.',
                textAlign: TextAlign.center,
                style: TextStyle(color: AppTheme.textSecondary),
              ),
            ],
          ),
        ),
      );
    }

    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 100),
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            const Text(
              'Recent Searches',
              style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700),
            ),
            TextButton(
              onPressed: () =>
                  ref.read(searchHistoryProvider.notifier).clear(),
              child: const Text('Clear'),
            ),
          ],
        ),
        ...history.map(
          (query) => ListTile(
            contentPadding: EdgeInsets.zero,
            leading: const Icon(
              Icons.history_rounded,
              color: AppTheme.textSecondary,
            ),
            title: Text(query),
            trailing: IconButton(
              icon: const Icon(
                Icons.close_rounded,
                size: 18,
                color: AppTheme.textSecondary,
              ),
              onPressed: () =>
                  ref.read(searchHistoryProvider.notifier).remove(query),
            ),
            onTap: () => _triggerQuickSearch(query),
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
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
      child: Text(
        title,
        style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700),
      ),
    );
  }
}
