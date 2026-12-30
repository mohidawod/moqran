import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../view_models/podcast_view_model.dart';
import '../view_models/channel_view_model.dart';
import '../core/state/api_response.dart';
import '../core/services/audio_player_service.dart';
import '../providers/app_providers.dart';
import '../providers/favorites_provider.dart';
import '../data/models/channel_model.dart';
import '../data/models/podcast_model.dart';

import 'player_screen.dart' as player;
import 'channel_detail_screen.dart' as channel;

class SearchScreen extends ConsumerStatefulWidget {
  final String initialQuery;

  /// Optional identity shared by this screen's podcast and channel search sessions.
  ///
  /// Production callers should normally omit this. When supplied, for example
  /// by tests, it must be unique and stable for the lifetime of this mounted
  /// [SearchScreen] state.
  final Object? searchSessionKey;
  const SearchScreen({
    super.key,
    required this.initialQuery,
    this.searchSessionKey,
  });

  @override
  ConsumerState<SearchScreen> createState() => _SearchScreenState();
}

class _SearchScreenState extends ConsumerState<SearchScreen> 
    with SingleTickerProviderStateMixin {
  final TextEditingController _controller = TextEditingController();
  String _query = '';
  late TabController _tabController;
  final FocusNode _focusNode = FocusNode();
  late final Object _sessionKey = widget.searchSessionKey ?? Object();
  Timer? _debounceTimer;

  @override
  void initState() {
    super.initState();
    _tabController = TabController(length: 2, vsync: this);
    _controller.text = widget.initialQuery;
    _query = widget.initialQuery;
    if (_query.isNotEmpty) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        _performSearch();
      });
    }
  }

  @override
  void dispose() {
    _debounceTimer?.cancel();
    _tabController.dispose();
    _controller.dispose();
    _focusNode.dispose();
    super.dispose();
  }

  void _performSearch() {
    _debounceTimer?.cancel();
    _debounceTimer = null;
    final q = _controller.text.trim();
    if (q.isEmpty) {
      _resetSearchResults();
      if (_query != _controller.text) {
        setState(() => _query = _controller.text);
      }
      return;
    }
    if (_query != _controller.text) {
      setState(() => _query = _controller.text);
    }
    ref.read(podcastSearchSessionProvider(_sessionKey).notifier).search(q);
    ref.read(channelSearchSessionProvider(_sessionKey).notifier).searchChannels(q);
  }

  void _onSearchChanged(String query) {
    _debounceTimer?.cancel();
    _debounceTimer = null;
    final wasEmpty = _query.isEmpty;
    final isEmpty = query.isEmpty;
    _query = query;
    if (wasEmpty != isEmpty) {
      setState(() {});
    }
    if (query.trim().isEmpty) {
      _resetSearchResults();
      return;
    }
    _debounceTimer = Timer(const Duration(milliseconds: 500), _performSearch);
  }

  void _resetSearchResults() {
    ref.read(podcastSearchSessionProvider(_sessionKey).notifier).resetSearch();
    ref.read(channelSearchSessionProvider(_sessionKey).notifier).resetSearch();
  }

  void _clearSearch() {
    _controller.clear();
    _debounceTimer?.cancel();
    _debounceTimer = null;
    _resetSearchResults();
    if (_query.isNotEmpty) {
      setState(() => _query = '');
    }
    _focusNode.requestFocus();
  }

  @override
  Widget build(BuildContext context) {
    final episodes = ref.watch(podcastSearchSessionProvider(_sessionKey));
    final channels = ref.watch(channelSearchSessionProvider(_sessionKey));
    final theme = Theme.of(context);

    return Scaffold(
      backgroundColor: theme.scaffoldBackgroundColor,
      appBar: AppBar(
        backgroundColor: Colors.transparent,
        elevation: 0,
        centerTitle: false,
        leading: IconButton(
          icon: Icon(Icons.arrow_back_ios, color: theme.iconTheme.color),
          onPressed: () => Navigator.pop(context),
        ),
        title: null,
        bottom: PreferredSize(
          preferredSize: const Size.fromHeight(48),
          child: Container(
            margin: const EdgeInsets.symmetric(horizontal: 16),
            decoration: BoxDecoration(
              color: theme.cardColor.withValues(alpha: 0.5),
              borderRadius: BorderRadius.circular(32),
            ),
            child: TabBar(
              controller: _tabController,
              indicator: BoxDecoration(
                color: theme.primaryColor,
                borderRadius: BorderRadius.circular(32),
              ),
              indicatorSize: TabBarIndicatorSize.tab,
              dividerColor: Colors.transparent,
              labelColor: Colors.white,
              unselectedLabelColor: theme.hintColor,
              labelStyle: const TextStyle(
                fontWeight: FontWeight.w600,
                fontSize: 14,
              ),
              unselectedLabelStyle: const TextStyle(
                fontWeight: FontWeight.w500,
                fontSize: 14,
              ),
              tabs: const [
                Tab(
                  icon: Icon(Icons.music_note, size: 18),
                  text: 'الحلقات',
                ),
                Tab(
                  icon: Icon(Icons.podcasts, size: 18),
                  text: 'القنوات',
                ),
              ],
            ),
          ),
        ),
      ),
      body: Column(
        children: [
          Container(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
            child: Container(
              height: 56,
              decoration: BoxDecoration(
                color: theme.cardColor,
                borderRadius: BorderRadius.circular(28),
                boxShadow: [
                  BoxShadow(
                    color: Colors.black.withValues(alpha: 0.06),
                    blurRadius: 12,
                    offset: const Offset(0, 2),
                    spreadRadius: 0,
                  ),
                  BoxShadow(
                    color: Colors.black.withValues(alpha: 0.03),
                    blurRadius: 4,
                    offset: const Offset(0, 1),
                    spreadRadius: 0,
                  ),
                ],
              ),
              child: TextField(
                controller: _controller,
                focusNode: _focusNode,
                onChanged: _onSearchChanged,
                onSubmitted: (_) => _performSearch(),
                decoration: InputDecoration(
                  hintText: 'ابحث عن الحلقات أو القنوات...',
                  hintStyle: TextStyle(
                    color: theme.hintColor,
                    fontSize: 15,
                    fontWeight: FontWeight.w400,
                  ),
                  suffixIcon: _query.isNotEmpty
                      ? Container(
                          margin: const EdgeInsets.all(8),
                          decoration: BoxDecoration(
                            color: theme.hintColor.withValues(alpha: 0.15),
                            shape: BoxShape.circle,
                          ),
                          child: IconButton(
                            icon: Icon(Icons.close, color: theme.hintColor, size: 16),
                            onPressed: _clearSearch,
                            padding: EdgeInsets.zero,
                            constraints: const BoxConstraints(minWidth: 28, minHeight: 28),
                          ),
                        )
                      : null,
                  border: InputBorder.none,
                  contentPadding: const EdgeInsets.symmetric(
                    horizontal: 20,
                    vertical: 14,
                  ),
                ),
              ),
            ),
          ),
          Expanded(
            child: TabBarView(
              controller: _tabController,
              children: [
                _buildEpisodesTab(episodes, theme),
                _buildChannelsTab(channels, theme),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildEpisodesTab(ApiResponse<List<PodcastModel>> response, ThemeData theme) {
    if (response.status == Status.loading) {
      return Center(
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Container(
              width: 48,
              height: 48,
              padding: const EdgeInsets.all(10),
              child: const CircularProgressIndicator(strokeWidth: 3),
            ),
            const SizedBox(height: 16),
            Text(
              'جاري البحث عن الحلقات...',
              style: theme.textTheme.bodyMedium?.copyWith(
                color: theme.hintColor,
              ),
            ),
          ],
        ),
      );
    }
    
    if (response.status == Status.error) {
      return Center(
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Container(
              width: 80,
              height: 80,
              decoration: BoxDecoration(
                color: theme.colorScheme.error.withValues(alpha: 0.08),
                shape: BoxShape.circle,
              ),
              child: Icon(
                Icons.error_outline_rounded,
                size: 40,
                color: theme.colorScheme.error,
              ),
            ),
            const SizedBox(height: 20),
            Text(
              response.message ?? 'خطأ ما',
              style: theme.textTheme.titleMedium?.copyWith(
                fontWeight: FontWeight.w600,
              ),
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 8),
            Text(
              'يرجى التحقق من اتصال الإنترنت',
              style: theme.textTheme.bodyMedium?.copyWith(
                color: theme.hintColor,
              ),
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 24),
            ElevatedButton.icon(
              onPressed: _performSearch,
              icon: const Icon(Icons.refresh_rounded, size: 18),
              label: const Text('إعادة المحاولة'),
              style: ElevatedButton.styleFrom(
                backgroundColor: theme.primaryColor,
                foregroundColor: Colors.white,
                elevation: 0,
                padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(30),
                ),
              ),
            ),
          ],
        ),
      );
    }
    
    final list = response.data ?? [];
    if (list.isEmpty) {
      return Center(
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Container(
              width: 80,
              height: 80,
              decoration: BoxDecoration(
                color: theme.hintColor.withValues(alpha: 0.1),
                shape: BoxShape.circle,
              ),
              child: Icon(
                Icons.search_off_rounded,
                size: 40,
                color: theme.hintColor,
              ),
            ),
            const SizedBox(height: 20),
            Text(
              'لا توجد نتائج',
              style: theme.textTheme.titleMedium?.copyWith(
                fontWeight: FontWeight.w600,
              ),
            ),
            const SizedBox(height: 6),
            Text(
              'جرب البحث بكلمات أخرى',
              style: theme.textTheme.bodyMedium?.copyWith(
                color: theme.hintColor,
              ),
            ),
          ],
        ),
      );
    }

    final audio = ref.read(audioPlayerServiceProvider);
    final playback = ref.watch(playbackStateListenableProvider);
    return ListView.builder(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 20),
      itemCount: list.length,
      itemBuilder: (ctx, i) {
        final item = list[i];
        final isFav = ref.read(favoritesNotifierProvider.notifier)
            .isPodcastFavorite(item.trackId);
        return _PlaybackSnapshotSelector<bool>(
          valueListenable: playback,
          selector: (snapshot) =>
              snapshot.trackId == item.trackId && snapshot.playing,
          builder: (context, isCurrentPlaying) => Container(
          margin: const EdgeInsets.only(bottom: 12),
          decoration: BoxDecoration(
            color: theme.cardColor,
            borderRadius: BorderRadius.circular(20),
            border: Border.all(
              color: theme.dividerColor.withValues(alpha: 0.08),
              width: 1,
            ),
          ),
          child: InkWell(
            onTap: () => Navigator.push(
              ctx,
              MaterialPageRoute(
                builder: (_) => player.PlayerScreen(podcast: item),
              ),
            ),
            borderRadius: BorderRadius.circular(20),
            child: Padding(
              padding: const EdgeInsets.all(14),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  ClipRRect(
                    borderRadius: BorderRadius.circular(16),
                    child: item.artworkUrl100.isNotEmpty
                        ? Image.network(
                            item.artworkUrl100,
                            width: 60,
                            height: 60,
                            fit: BoxFit.cover,
                            errorBuilder: (context, error, stackTrace) => Container(
                              width: 60,
                              height: 60,
                              color: theme.primaryColor.withValues(alpha: 0.1),
                              child: Icon(
                                Icons.podcasts_rounded,
                                size: 30,
                                color: theme.primaryColor,
                              ),
                            ),
                          )
                        : Container(
                            width: 60,
                            height: 60,
                            color: theme.primaryColor.withValues(alpha: 0.1),
                            child: Icon(
                              Icons.podcasts_rounded,
                              size: 30,
                              color: theme.primaryColor,
                            ),
                          ),
                  ),
                  const SizedBox(width: 14),
                  
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          item.trackName,
                          style: theme.textTheme.titleSmall?.copyWith(
                            fontWeight: FontWeight.w700,
                            fontSize: 15,
                            height: 1.3,
                          ) ?? const TextStyle(
                            fontWeight: FontWeight.w700,
                            fontSize: 15,
                          ),
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                        ),
                        const SizedBox(height: 6),
                        Row(
                          children: [
                            Icon(Icons.mic_rounded, size: 13, color: theme.hintColor),
                            const SizedBox(width: 5),
                            Expanded(
                              child: Text(
                                item.artistName,
                                style: TextStyle(
                                  fontSize: 12,
                                  color: theme.hintColor,
                                  fontWeight: FontWeight.w400,
                                ),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                  
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Container(
                        decoration: BoxDecoration(
                          color: isCurrentPlaying 
                              ? theme.primaryColor.withValues(alpha: 0.15)
                              : theme.primaryColor.withValues(alpha: 0.1),
                          shape: BoxShape.circle,
                        ),
                        child: IconButton(
                          icon: Icon(
                            isCurrentPlaying ? Icons.pause_rounded : Icons.play_arrow_rounded,
                            color: theme.primaryColor,
                            size: 24,
                          ),
                          onPressed: () async {
                            try {
                              if (isCurrentPlaying) {
                                await audio.pauseAudio();
                              } else {
                                await audio.playAudio(
                                  item.previewUrl,
                                  title: item.trackName,
                                  trackId: item.trackId,
                                  podcast: item,
                                );
                              }
                            } catch (error) {
                              // The service snapshot owns playback identity
                              // and reports failures; this tap publishes none.
                              debugPrint('تعذر إجراء تشغيل من البحث: $error');
                            }
                          },
                          constraints: const BoxConstraints(
                            minWidth: 42,
                            minHeight: 42,
                          ),
                          padding: EdgeInsets.zero,
                        ),
                      ),
                      const SizedBox(width: 4),
                      IconButton(
                        icon: Icon(
                          isFav ? Icons.favorite_rounded : Icons.favorite_border_rounded,
                          color: isFav ? theme.colorScheme.error : theme.hintColor,
                          size: 20,
                        ),
                        onPressed: () => ref.read(favoritesNotifierProvider.notifier)
                            .toggleFavorite(item),
                        constraints: const BoxConstraints(
                          minWidth: 38,
                          minHeight: 38,
                        ),
                        padding: EdgeInsets.zero,
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ),
      );
      },
    );
  }

  Widget _buildChannelsTab(ApiResponse<List<ChannelModel>> response, ThemeData theme) {
    if (response.status == Status.loading) {
      return Center(
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Container(
              width: 48,
              height: 48,
              padding: const EdgeInsets.all(10),
              child: const CircularProgressIndicator(strokeWidth: 3),
            ),
            const SizedBox(height: 16),
            Text(
              'جاري البحث عن القنوات...',
              style: theme.textTheme.bodyMedium?.copyWith(
                color: theme.hintColor,
              ),
            ),
          ],
        ),
      );
    }
    
    if (response.status == Status.error) {
      return Center(
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Container(
              width: 80,
              height: 80,
              decoration: BoxDecoration(
                color: theme.colorScheme.error.withValues(alpha: 0.08),
                shape: BoxShape.circle,
              ),
              child: Icon(
                Icons.error_outline_rounded,
                size: 40,
                color: theme.colorScheme.error,
              ),
            ),
            const SizedBox(height: 20),
            Text(
              response.message ?? 'خطأ ما',
              style: theme.textTheme.titleMedium?.copyWith(
                fontWeight: FontWeight.w600,
              ),
            ),
            const SizedBox(height: 8),
            Text(
              'يرجى التحقق من اتصال الإنترنت',
              style: theme.textTheme.bodyMedium?.copyWith(
                color: theme.hintColor,
              ),
            ),
            const SizedBox(height: 24),
            ElevatedButton.icon(
              onPressed: _performSearch,
              icon: const Icon(Icons.refresh_rounded, size: 18),
              label: const Text('إعادة المحاولة'),
              style: ElevatedButton.styleFrom(
                backgroundColor: theme.primaryColor,
                foregroundColor: Colors.white,
                elevation: 0,
                padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(30),
                ),
              ),
            ),
          ],
        ),
      );
    }
    
    final list = response.data ?? [];
    if (list.isEmpty) {
      return Center(
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Container(
              width: 80,
              height: 80,
              decoration: BoxDecoration(
                color: theme.hintColor.withValues(alpha: 0.1),
                shape: BoxShape.circle,
              ),
              child: Icon(
                Icons.podcasts_rounded,
                size: 40,
                color: theme.hintColor,
              ),
            ),
            const SizedBox(height: 20),
            Text(
              'لا توجد نتائج',
              style: theme.textTheme.titleMedium?.copyWith(
                fontWeight: FontWeight.w600,
              ),
            ),
            const SizedBox(height: 6),
            Text(
              'جرب البحث بكلمات أخرى',
              style: theme.textTheme.bodyMedium?.copyWith(
                color: theme.hintColor,
              ),
            ),
          ],
        ),
      );
    }

    return GridView.builder(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 20),
      gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
        crossAxisCount: 2,
        childAspectRatio: 0.85,
        crossAxisSpacing: 14,
        mainAxisSpacing: 14,
      ),
      itemCount: list.length,
      itemBuilder: (ctx, i) {
        final item = list[i];
        return Container(
          decoration: BoxDecoration(
            color: theme.cardColor,
            borderRadius: BorderRadius.circular(20),
            border: Border.all(
              color: theme.dividerColor.withValues(alpha: 0.08),
              width: 1,
            ),
          ),
          child: InkWell(
            onTap: () => Navigator.push(
              ctx,
              MaterialPageRoute(
                builder: (_) => channel.ChannelDetailScreen(channel: item),
              ),
            ),
            borderRadius: BorderRadius.circular(20),
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                mainAxisSize: MainAxisSize.min,
                children: [
                  ClipRRect(
                    borderRadius: BorderRadius.circular(42.5),
                    child: item.artworkUrl100.isNotEmpty
                        ? Image.network(
                            item.artworkUrl100,
                            width: 85,
                            height: 85,
                            fit: BoxFit.cover,
                            errorBuilder: (context, error, stackTrace) => Container(
                              width: 85,
                              height: 85,
                              color: theme.primaryColor.withValues(alpha: 0.1),
                              child: Icon(
                                Icons.podcasts_rounded,
                                size: 38,
                                color: theme.primaryColor,
                              ),
                            ),
                          )
                        : Container(
                            width: 85,
                            height: 85,
                            color: theme.primaryColor.withValues(alpha: 0.1),
                            child: Icon(
                              Icons.podcasts_rounded,
                              size: 38,
                              color: theme.primaryColor,
                            ),
                          ),
                  ),
                  const SizedBox(height: 14),
                  Text(
                    item.collectionName,
                    style: theme.textTheme.titleSmall?.copyWith(
                      fontWeight: FontWeight.w700,
                      fontSize: 13,
                      height: 1.3,
                    ) ?? const TextStyle(
                      fontWeight: FontWeight.w700,
                      fontSize: 13,
                    ),
                    maxLines: 2,
                    textAlign: TextAlign.center,
                    overflow: TextOverflow.ellipsis,
                  ),
                  const SizedBox(height: 6),
                  Text(
                    item.artistName,
                    style: TextStyle(
                      fontSize: 11,
                      color: theme.hintColor,
                      fontWeight: FontWeight.w400,
                    ),
                    maxLines: 1,
                    textAlign: TextAlign.center,
                    overflow: TextOverflow.ellipsis,
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}

/// Rebuilds only when the selected playback fields change.
///
/// Position and buffer updates still publish new snapshots, but a row whose
/// committed identity and playing flag are unchanged does not rebuild.
class _PlaybackSnapshotSelector<T> extends StatefulWidget {
  const _PlaybackSnapshotSelector({
    required this.valueListenable,
    required this.selector,
    required this.builder,
  });

  final ValueListenable<PlaybackSnapshot> valueListenable;
  final T Function(PlaybackSnapshot snapshot) selector;
  final Widget Function(BuildContext context, T selected) builder;

  @override
  State<_PlaybackSnapshotSelector<T>> createState() =>
      _PlaybackSnapshotSelectorState<T>();
}

class _PlaybackSnapshotSelectorState<T>
    extends State<_PlaybackSnapshotSelector<T>> {
  late T _selected;

  @override
  void initState() {
    super.initState();
    _selected = widget.selector(widget.valueListenable.value);
    widget.valueListenable.addListener(_handleSnapshotChanged);
  }

  @override
  void didUpdateWidget(covariant _PlaybackSnapshotSelector<T> oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.valueListenable, widget.valueListenable)) {
      oldWidget.valueListenable.removeListener(_handleSnapshotChanged);
      widget.valueListenable.addListener(_handleSnapshotChanged);
    }
    _selected = widget.selector(widget.valueListenable.value);
  }

  void _handleSnapshotChanged() {
    final next = widget.selector(widget.valueListenable.value);
    if (next == _selected) return;
    setState(() => _selected = next);
  }

  @override
  void dispose() {
    widget.valueListenable.removeListener(_handleSnapshotChanged);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.builder(context, _selected);
}
