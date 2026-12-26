import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'search_screen.dart';
import '../view_models/podcast_view_model.dart';
import '../data/models/channel_model.dart';
import '../data/models/podcast_model.dart';
import 'channel_detail_screen.dart';
import 'player_screen.dart';
import 'about_screen.dart';

class PodcastView extends ConsumerStatefulWidget {
  const PodcastView({super.key});

  @override
  ConsumerState<PodcastView> createState() => _PodcastViewState();
}

class _PodcastViewState extends ConsumerState<PodcastView> {
  final TextEditingController _searchController = TextEditingController();

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final homeState = ref.watch(homeDataProvider);
    final theme = Theme.of(context);

    return Scaffold(
      backgroundColor: theme.scaffoldBackgroundColor,
      body: RefreshIndicator(
        onRefresh: () async {
          await ref.read(homeDataProvider.notifier).refresh();
        },
        child: CustomScrollView(
          slivers: [
            if (homeState.isOffline)
              SliverToBoxAdapter(
                child: Container(
                  width: double.infinity,
                  color: Colors.orange[700],
                  padding: const EdgeInsets.symmetric(
                    vertical: 8,
                    horizontal: 16,
                  ),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      const Icon(Icons.wifi_off, size: 16, color: Colors.white),
                      const SizedBox(width: 8),
                      const Text(
                        'غير متصل - بيانات مخزنة محلياً',
                        style: TextStyle(color: Colors.white, fontSize: 12),
                      ),
                    ],
                  ),
                ),
              ),

            SliverAppBar(
              title: const Text(
                'moqran',
                style: TextStyle(fontWeight: FontWeight.bold),
              ),
              centerTitle: true,
              elevation: 0,
              backgroundColor: theme.primaryColor,
              foregroundColor: Colors.white,
              floating: true,
              snap: true,
              actions: [
                IconButton(
                  icon: const Icon(Icons.info_outline),
                  onPressed: () {
                    Navigator.push(
                      context,
                      MaterialPageRoute(builder: (_) => const AboutScreen()),
                    );
                  },
                  tooltip: 'عن التطبيق',
                ),
              ],
            ),

            SliverToBoxAdapter(
              child: Container(
                margin: const EdgeInsets.all(16),
                child: Row(
                  children: [
                    Expanded(
                      child: Container(
                        decoration: BoxDecoration(
                          color: theme.cardColor,
                          borderRadius: BorderRadius.circular(30),
                          boxShadow: [
                            BoxShadow(
                              color: Colors.black.withValues(alpha: 0.05),
                              blurRadius: 8,
                              offset: const Offset(0, 2),
                            ),
                          ],
                        ),
                        child: TextField(
                          controller: _searchController,
                          // تم استبدال الانتقال العشوائي أثناء الكتابة بالضغط على زر البحث لتجنب تراكم الشاشات
                          onSubmitted: (query) {
                            if (query.trim().isNotEmpty) {
                              Navigator.push(
                                context,
                                MaterialPageRoute(
                                  builder: (context) =>
                                      SearchScreen(initialQuery: query.trim()),
                                ),
                              );
                              _searchController.clear();
                            }
                          },
                          enabled: !homeState.isOffline,
                          decoration: InputDecoration(
                            hintText: homeState.isOffline
                                ? 'غير متصل - لا يمكن البحث'
                                : 'ابحث عن بودكاست...',
                            hintStyle: TextStyle(color: theme.hintColor),
                            prefixIcon: Icon(
                              Icons.search,
                              color: theme.hintColor,
                            ),
                            border: InputBorder.none,
                            contentPadding: const EdgeInsets.symmetric(
                              horizontal: 16,
                              vertical: 14,
                            ),
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),

            if (homeState.isLoading &&
                homeState.recentlyPlayed.isEmpty &&
                homeState.topEpisodes.isEmpty)
              const SliverFillRemaining(
                child: Center(
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      CircularProgressIndicator(),
                      SizedBox(height: 16),
                      Text('جاري تحميل البودكاست...'),
                    ],
                  ),
                ),
              )
            else if (homeState.error != null &&
                homeState.topEpisodes.isEmpty &&
                homeState.topChannels.isEmpty)
              SliverFillRemaining(
                child: Center(
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Icon(Icons.wifi_off, size: 64, color: Colors.grey[400]),
                      const SizedBox(height: 16),
                      Text(
                        homeState.isOffline
                            ? 'لا توجد بيانات مخزنة'
                            : 'لا يوجد اتصال بالإنترنت',
                        style: theme.textTheme.titleMedium,
                      ),
                      const SizedBox(height: 8),
                      Text(
                        homeState.isOffline
                            ? 'قم بتشغيل التطبيق مرة أخرى عند توفر الإنترنت'
                            : 'تأكد من اتصالك بالإنترنت ثم حاول مرة أخرى',
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: theme.hintColor,
                        ),
                      ),
                      const SizedBox(height: 24),
                      ElevatedButton.icon(
                        onPressed: () {
                          ref.read(homeDataProvider.notifier).refresh();
                        },
                        icon: const Icon(Icons.refresh),
                        label: const Text('إعادة المحاولة'),
                        style: ElevatedButton.styleFrom(
                          backgroundColor: theme.primaryColor,
                          foregroundColor: Colors.white,
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(30),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              )
            else ...[
              if (homeState.recentlyPlayed.isNotEmpty)
                SliverToBoxAdapter(
                  child: _buildSectionHeader(
                    title: 'آخر الاستماع',
                    subtitle: 'استمر في الاستماع من حيث توقفت',
                    onSeeAll: () => _navigateToAllEpisodes(
                      context,
                      'آخر الاستماع',
                      homeState.recentlyPlayed,
                    ),
                  ),
                ),

              if (homeState.recentlyPlayed.isNotEmpty)
                SliverToBoxAdapter(
                  child: _buildHorizontalList(items: homeState.recentlyPlayed),
                ),

              const SliverToBoxAdapter(child: SizedBox(height: 8)),

              if (homeState.topEpisodes.isNotEmpty)
                SliverToBoxAdapter(
                  child: _buildSectionHeader(
                    title: homeState.isOffline
                        ? 'أبرز الحلقات (مخزنة)'
                        : 'أبرز الحلقات',
                    subtitle: homeState.isOffline
                        ? 'بيانات من التخزين المحلي'
                        : 'الأكثر استماعاً هذا الأسبوع',
                    onSeeAll: () => _navigateToAllEpisodes(
                      context,
                      'أبرز الحلقات',
                      homeState.topEpisodes,
                    ),
                  ),
                ),

              if (homeState.topEpisodes.isNotEmpty)
                SliverToBoxAdapter(
                  child: _buildHorizontalList(items: homeState.topEpisodes),
                ),

              const SliverToBoxAdapter(child: SizedBox(height: 8)),

              if (homeState.topChannels.isNotEmpty)
                SliverToBoxAdapter(
                  child: _buildSectionHeader(
                    title: homeState.isOffline
                        ? 'قنوات مميزة (مخزنة)'
                        : 'قنوات مميزة',
                    subtitle: homeState.isOffline
                        ? 'بيانات من التخزين المحلي'
                        : 'اكتشف قنوات جديدة',
                    onSeeAll: () => _navigateToAllChannels(
                      context,
                      'أبرز القنوات',
                      homeState.topChannels,
                    ),
                  ),
                ),

              if (homeState.topChannels.isNotEmpty)
                SliverToBoxAdapter(
                  child: _buildChannelList(items: homeState.topChannels),
                ),

              const SliverToBoxAdapter(child: SizedBox(height: 24)),
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildSectionHeader({
    required String title,
    required String subtitle,
    required VoidCallback onSeeAll,
  }) {
    final theme = Theme.of(context);

    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: theme.textTheme.titleLarge?.copyWith(
                    fontWeight: FontWeight.bold,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  subtitle,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: theme.hintColor,
                  ),
                ),
              ],
            ),
          ),
          TextButton(
            onPressed: onSeeAll,
            style: TextButton.styleFrom(
              foregroundColor: theme.primaryColor,
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(20),
              ),
            ),
            child: const Row(
              children: [
                Text('عرض الكل'),
                SizedBox(width: 4),
                Icon(Icons.arrow_forward_ios, size: 12),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildHorizontalList({required List<PodcastModel> items}) {
    return SizedBox(
      height: 230,
      child: ListView.builder(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 12),
        itemCount: items.length > 10 ? 10 : items.length,
        itemBuilder: (context, index) {
          return _buildEpisodeCard(items[index]);
        },
      ),
    );
  }

  Widget _buildChannelList({required List<ChannelModel> items}) {
    return SizedBox(
      height: 120,
      child: ListView.builder(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 12),
        itemCount: items.length > 10 ? 10 : items.length,
        itemBuilder: (context, index) {
          return _buildChannelCard(items[index]);
        },
      ),
    );
  }

  Widget _buildEpisodeCard(PodcastModel episode) {
    final theme = Theme.of(context);

    final imageUrl = episode.artworkUrl100;
    final hasValidImage =
        imageUrl.isNotEmpty &&
        imageUrl.startsWith('http') &&
        !imageUrl.contains('null');

    return GestureDetector(
      onTap: () => _navigateToPlayer(episode),
      child: Container(
        width: 160,
        margin: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
        decoration: BoxDecoration(
          color: theme.cardColor,
          borderRadius: BorderRadius.circular(16),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withValues(alpha: 0.06),
              blurRadius: 8,
              offset: const Offset(0, 2),
            ),
          ],
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            ClipRRect(
              borderRadius: const BorderRadius.vertical(
                top: Radius.circular(16),
              ),
              child: hasValidImage
                  ? Image.network(
                      imageUrl,
                      height: 140,
                      width: double.infinity,
                      fit: BoxFit.cover,
                      errorBuilder: (context, error, stackTrace) =>
                          _buildImagePlaceholder(theme),
                      loadingBuilder: (context, child, loadingProgress) {
                        if (loadingProgress == null) return child;
                        return Container(
                          height: 140,
                          color: theme.primaryColor.withValues(alpha: 0.05),
                          child: const Center(
                            child: CircularProgressIndicator(strokeWidth: 2),
                          ),
                        );
                      },
                    )
                  : _buildImagePlaceholder(theme),
            ),

            Padding(
              padding: const EdgeInsets.all(8),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    episode.trackName,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.bodyMedium?.copyWith(
                      fontWeight: FontWeight.w600,
                      fontSize: 12,
                      height: 1.2,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    episode.artistName,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.bodySmall?.copyWith(
                      fontSize: 10,
                      color: theme.hintColor,
                    ),
                  ),
                  if (episode.lastPosition > 0) ...[
                    const SizedBox(height: 4),
                    Row(
                      children: [
                        Icon(
                          Icons.play_circle_outline,
                          size: 10,
                          color: theme.primaryColor,
                        ),
                        const SizedBox(width: 4),
                        Expanded(
                          child: ClipRRect(
                            borderRadius: BorderRadius.circular(2),
                            child: LinearProgressIndicator(
                              // تم استخدام clamp لتجنب حدوث خطأ إذا تجاوزت القيمة 1.0
                              value: (episode.lastPosition / 3600).clamp(
                                0.0,
                                1.0,
                              ),
                              backgroundColor: theme.hintColor.withValues(
                                alpha: 0.2,
                              ),
                              valueColor: AlwaysStoppedAnimation(
                                theme.primaryColor,
                              ),
                              minHeight: 2,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ],
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildImagePlaceholder(ThemeData theme) {
    return Container(
      height: 140,
      color: theme.primaryColor.withValues(alpha: 0.15),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Icon(
            Icons.podcasts,
            size: 45,
            color: theme.primaryColor.withValues(alpha: 0.5),
          ),
          const SizedBox(height: 8),
          Text(
            'بودكاست',
            style: TextStyle(
              fontSize: 11,
              color: theme.hintColor,
              fontWeight: FontWeight.w500,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildChannelCard(ChannelModel channel) {
    final theme = Theme.of(context);

    final imageUrl = channel.artworkUrl100;
    final hasValidImage = imageUrl.isNotEmpty && imageUrl.startsWith('http');

    return GestureDetector(
      onTap: () => _openChannelDetails(channel),
      child: Container(
        width: 90,
        margin: const EdgeInsets.symmetric(horizontal: 6),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Container(
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                boxShadow: [
                  BoxShadow(
                    color: Colors.black.withValues(alpha: 0.1),
                    blurRadius: 8,
                    offset: const Offset(0, 2),
                  ),
                ],
              ),
              child: CircleAvatar(
                radius: 35,
                backgroundImage: hasValidImage ? NetworkImage(imageUrl) : null,
                backgroundColor: theme.primaryColor.withValues(alpha: 0.1),
                child: !hasValidImage
                    ? Icon(Icons.mic, size: 30, color: theme.primaryColor)
                    : null,
              ),
            ),
            const SizedBox(height: 8),
            Text(
              channel.collectionName,
              textAlign: TextAlign.center,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.bodySmall?.copyWith(
                fontSize: 12,
                fontWeight: FontWeight.w500,
              ),
            ),
          ],
        ),
      ),
    );
  }

  void _navigateToPlayer(PodcastModel podcast) {
    Navigator.push(
      context,
      MaterialPageRoute(builder: (context) => PlayerScreen(podcast: podcast)),
    ).then((_) {
      ref.read(homeDataProvider.notifier).refresh();
    });
  }

  void _openChannelDetails(ChannelModel channel) {
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (context) => ChannelDetailScreen(channel: channel),
      ),
    );
  }

  void _navigateToAllEpisodes(
    BuildContext context,
    String title,
    List<PodcastModel> episodes,
  ) {
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (context) => Scaffold(
          appBar: AppBar(
            title: Text(title),
            backgroundColor: Theme.of(context).primaryColor,
            foregroundColor: Colors.white,
          ),
          body: ListView.builder(
            padding: const EdgeInsets.all(12),
            itemCount: episodes.length,
            itemBuilder: (context, index) {
              final episode = episodes[index];
              final imageUrl = episode.artworkUrl100;
              final hasImage =
                  imageUrl.isNotEmpty && imageUrl.startsWith('http');

              return Card(
                margin: const EdgeInsets.only(bottom: 8),
                child: ListTile(
                  leading: ClipRRect(
                    borderRadius: BorderRadius.circular(8),
                    child: hasImage
                        ? Image.network(
                            imageUrl,
                            width: 50,
                            height: 50,
                            fit: BoxFit.cover,
                            errorBuilder: (context, error, stackTrace) =>
                                Container(
                                  width: 50,
                                  height: 50,
                                  color: Colors.grey[300],
                                  child: const Icon(Icons.podcasts),
                                ),
                          )
                        : Container(
                            width: 50,
                            height: 50,
                            color: Colors.grey[300],
                            child: const Icon(Icons.podcasts),
                          ),
                  ),
                  title: Text(
                    episode.trackName,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  subtitle: Text(
                    episode.artistName,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  trailing: const Icon(Icons.play_arrow),
                  onTap: () => _navigateToPlayer(episode),
                ),
              );
            },
          ),
        ),
      ),
    );
  }

  void _navigateToAllChannels(
    BuildContext context,
    String title,
    List<ChannelModel> channels,
  ) {
    // نستخدم معرّف القناة الفريد بدلاً من اسم الناشر لتفادي دمج القنوات المختلفة.
    final Map<String, ChannelModel> map = {};
    for (var channel in channels) {
      if (channel.collectionId.isNotEmpty) {
        map[channel.collectionId] = channel;
      }
    }
    final uniqueChannels = map.values.toList();

    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (context) => Scaffold(
          appBar: AppBar(
            title: Text(title),
            backgroundColor: Theme.of(context).primaryColor,
            foregroundColor: Colors.white,
          ),
          body: GridView.builder(
            padding: const EdgeInsets.all(16),
            gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
              crossAxisCount: 2,
              childAspectRatio: 0.9,
              crossAxisSpacing: 16,
              mainAxisSpacing: 16,
            ),
            itemCount: uniqueChannels.length,
            itemBuilder: (context, index) {
              final channel = uniqueChannels[index];
              final imageUrl = channel.artworkUrl100;
              final hasImage =
                  imageUrl.isNotEmpty && imageUrl.startsWith('http');

              return GestureDetector(
                onTap: () => _openChannelDetails(channel),
                child: Column(
                  children: [
                    CircleAvatar(
                      radius: 55,
                      backgroundImage: hasImage ? NetworkImage(imageUrl) : null,
                      backgroundColor: Colors.grey[300],
                      child: !hasImage
                          ? const Icon(Icons.podcasts, size: 40)
                          : null,
                    ),
                    const SizedBox(height: 12),
                    Text(
                      channel.collectionName,
                      textAlign: TextAlign.center,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontWeight: FontWeight.bold),
                    ),
                  ],
                ),
              );
            },
          ),
        ),
      ),
    );
  }
}
