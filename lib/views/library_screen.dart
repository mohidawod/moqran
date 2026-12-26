import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:moqran/providers/favorites_provider.dart';
import 'package:moqran/view_models/channel_subscription_view_model.dart';
import 'package:moqran/views/player_screen.dart' as player;
import 'package:moqran/views/channel_detail_screen.dart' as channel;
import 'package:moqran/views/downloads_screen.dart';
import 'package:moqran/data/models/podcast_model.dart';

class LibraryScreen extends ConsumerStatefulWidget {
  const LibraryScreen({super.key});

  @override
  ConsumerState<LibraryScreen> createState() => _LibraryScreenState();
}

class _LibraryScreenState extends ConsumerState<LibraryScreen>
    with SingleTickerProviderStateMixin {
  late TabController _tabController;

  @override
  void initState() {
    super.initState();
    _tabController = TabController(length: 2, vsync: this);
  }

  @override
  void dispose() {
    _tabController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    return Scaffold(
      appBar: AppBar(
        title: Text(
          'مكتبتي',
          style: TextStyle(
            fontSize: 18,
            fontWeight: FontWeight.w600,
            color: theme.textTheme.titleLarge?.color,
          ),
        ),
        backgroundColor: Colors.transparent,
        elevation: 0,
        centerTitle: true,
        actions: [
          IconButton(
            icon: const Icon(Icons.download_rounded),
            tooltip: 'الحلقات المحملة',
            onPressed: () => Navigator.push(
              context,
              MaterialPageRoute(builder: (context) => const DownloadsScreen()),
            ),
          ),
        ],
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
                  icon: Icon(Icons.favorite_rounded, size: 18),
                  text: 'المفضلة',
                ),
                Tab(
                  icon: Icon(Icons.podcasts_rounded, size: 18),
                  text: 'القنوات',
                ),
              ],
            ),
          ),
        ),
      ),
      body: TabBarView(
        controller: _tabController,
        children: [_buildFavoritesTab(), _buildChannelsTab()],
      ),
    );
  }

  // ==================== FAVORITES TAB ====================
  Widget _buildFavoritesTab() {
    final favorites = ref.watch(favoritesNotifierProvider);
    final theme = Theme.of(context);

    if (favorites.isEmpty) {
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
                Icons.favorite_border_rounded,
                size: 40,
                color: theme.hintColor,
              ),
            ),
            const SizedBox(height: 20),
            Text(
              'لا توجد حلقات مفضلة هنا',
              style: theme.textTheme.titleMedium?.copyWith(
                fontWeight: FontWeight.w600,
              ),
            ),
            const SizedBox(height: 6),
            Text(
              'اضغط على أيقونة القلب في أي حلقة للإضافة',
              style: theme.textTheme.bodyMedium?.copyWith(
                color: theme.hintColor,
              ),
            ),
          ],
        ),
      );
    }

    return ListView.builder(
      itemCount: favorites.length,
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 20),
      itemBuilder: (context, index) {
        final podcast = favorites[index];
        return _buildEpisodeCard(podcast);
      },
    );
  }

  // ==================== CHANNELS TAB ====================
  Widget _buildChannelsTab() {
    final subscribedChannels = ref.watch(subscribedChannelsProvider);
    final theme = Theme.of(context);

    return subscribedChannels.when(
      data: (channels) {
        if (channels.isEmpty) {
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
                  'لا توجد قنوات متابعة هنا',
                  style: theme.textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(height: 6),
                Text(
                  'تصفح القنوات وتابع ما تحب',
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: theme.hintColor,
                  ),
                ),
              ],
            ),
          );
        }

        return ListView.builder(
          itemCount: channels.length,
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 20),
          itemBuilder: (context, index) {
            final channelItem = channels[index];
            return _buildChannelCard(channelItem);
          },
        );
      },
      loading: () => const Center(child: CircularProgressIndicator.adaptive()),
      error: (error, stack) => Center(
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Container(
              width: 80,
              height: 80,
              decoration: BoxDecoration(
                color: Theme.of(
                  context,
                ).colorScheme.error.withValues(alpha: 0.08),
                shape: BoxShape.circle,
              ),
              child: Icon(
                Icons.error_outline_rounded,
                size: 40,
                color: Theme.of(context).colorScheme.error,
              ),
            ),
            const SizedBox(height: 20),
            Text(
              'حدث خطأ',
              style: Theme.of(
                context,
              ).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w600),
            ),
            const SizedBox(height: 6),
            Text(
              'تعذر تحميل البيانات حالياً',
              style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                color: Theme.of(context).hintColor,
              ),
            ),
          ],
        ),
      ),
    );
  }

  // ==================== EPISODE CARD ====================
  Widget _buildEpisodeCard(PodcastModel podcast) {
    final theme = Theme.of(context);
    final isFav = ref
        .read(favoritesNotifierProvider.notifier)
        .isPodcastFavorite(podcast.trackId);

    return Container(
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
          context,
          MaterialPageRoute(
            builder: (context) => player.PlayerScreen(podcast: podcast),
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
                child: podcast.artworkUrl100.isNotEmpty
                    ? Image.network(
                        podcast.artworkUrl100,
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
                      podcast.trackName,
                      style:
                          theme.textTheme.titleSmall?.copyWith(
                            fontWeight: FontWeight.w700,
                            fontSize: 15,
                            height: 1.3,
                          ) ??
                          const TextStyle(
                            fontWeight: FontWeight.w700,
                            fontSize: 15,
                          ),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
                    const SizedBox(height: 6),
                    Row(
                      children: [
                        Icon(
                          Icons.mic_rounded,
                          size: 13,
                          color: theme.hintColor,
                        ),
                        const SizedBox(width: 5),
                        Expanded(
                          child: Text(
                            podcast.artistName,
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
              Container(
                decoration: BoxDecoration(
                  color: theme.colorScheme.error.withValues(alpha: 0.1),
                  shape: BoxShape.circle,
                ),
                child: IconButton(
                  icon: Icon(
                    isFav
                        ? Icons.favorite_rounded
                        : Icons.favorite_border_rounded,
                    color: theme.colorScheme.error,
                    size: 20,
                  ),
                  onPressed: () => ref
                      .read(favoritesNotifierProvider.notifier)
                      .toggleFavorite(podcast),
                  constraints: const BoxConstraints(
                    minWidth: 38,
                    minHeight: 38,
                  ),
                  padding: EdgeInsets.zero,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  // ==================== CHANNEL CARD ====================
  Widget _buildChannelCard(dynamic channelItem) {
    final theme = Theme.of(context);

    return Container(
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
          context,
          MaterialPageRoute(
            builder: (context) =>
                channel.ChannelDetailScreen(channel: channelItem),
          ),
        ),
        borderRadius: BorderRadius.circular(20),
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              ClipRRect(
                borderRadius: BorderRadius.circular(32),
                child: channelItem.artworkUrl100.isNotEmpty
                    ? Image.network(
                        channelItem.artworkUrl100,
                        width: 64,
                        height: 64,
                        fit: BoxFit.cover,
                        errorBuilder: (context, error, stackTrace) => Container(
                          width: 64,
                          height: 64,
                          color: theme.primaryColor.withValues(alpha: 0.1),
                          child: Icon(
                            Icons.podcasts_rounded,
                            size: 32,
                            color: theme.primaryColor,
                          ),
                        ),
                      )
                    : Container(
                        width: 64,
                        height: 64,
                        color: theme.primaryColor.withValues(alpha: 0.1),
                        child: Icon(
                          Icons.podcasts_rounded,
                          size: 32,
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
                      channelItem.collectionName,
                      style:
                          theme.textTheme.titleSmall?.copyWith(
                            fontWeight: FontWeight.w700,
                            fontSize: 15,
                            height: 1.3,
                          ) ??
                          const TextStyle(
                            fontWeight: FontWeight.w700,
                            fontSize: 15,
                          ),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
                    const SizedBox(height: 6),
                    Text(
                      channelItem.artistName,
                      style: TextStyle(
                        fontSize: 12,
                        color: theme.hintColor,
                        fontWeight: FontWeight.w400,
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ],
                ),
              ),
              Icon(
                Icons.chevron_right_rounded,
                color: theme.hintColor,
                size: 24,
              ),
            ],
          ),
        ),
      ),
    );
  }
}
