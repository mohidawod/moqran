import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../data/models/channel_model.dart';
import '../data/models/channel_episodes.dart';
import '../data/models/podcast_model.dart';
import '../view_models/channel_episodes_view_model.dart';
import '../view_models/channel_subscription_view_model.dart';
import 'player_screen.dart';

class ChannelDetailScreen extends ConsumerWidget {
  final ChannelModel channel;

  const ChannelDetailScreen({super.key, required this.channel});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final subscriptionState = ref.watch(channelSubscriptionProvider);
    final episodesState = ref.watch(
      channelEpisodesProvider(channel.collectionId),
    );

    return Scaffold(
      appBar: AppBar(
        title: Text(
          channel.collectionName,
          style: TextStyle(
            fontSize: 18,
            fontWeight: FontWeight.w600,
            color: theme.textTheme.titleLarge?.color,
          ),
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
        backgroundColor: Colors.transparent,
        elevation: 0,
        centerTitle: true,
        leading: IconButton(
          icon: Icon(Icons.arrow_back_ios, color: theme.iconTheme.color),
          onPressed: () => Navigator.pop(context),
        ),
      ),
      body: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 16),
          child: Center(
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                const SizedBox(height: 20),

                Container(
                  width: 180,
                  height: 180,
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(32),
                    boxShadow: [
                      BoxShadow(
                        color: Colors.black.withValues(alpha: 0.12),
                        blurRadius: 24,
                        offset: const Offset(0, 8),
                      ),
                      BoxShadow(
                        color: Colors.black.withValues(alpha: 0.06),
                        blurRadius: 8,
                        offset: const Offset(0, 2),
                      ),
                    ],
                  ),
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(32),
                    child: channel.artworkUrl100.isNotEmpty
                        ? Image.network(
                            channel.artworkUrl100,
                            width: 180,
                            height: 180,
                            fit: BoxFit.cover,
                            errorBuilder: (context, error, stackTrace) =>
                                Container(
                                  width: 180,
                                  height: 180,
                                  color: theme.primaryColor.withValues(
                                    alpha: 0.1,
                                  ),
                                  child: Icon(
                                    Icons.podcasts_rounded,
                                    size: 70,
                                    color: theme.primaryColor,
                                  ),
                                ),
                          )
                        : Container(
                            width: 180,
                            height: 180,
                            color: theme.primaryColor.withValues(alpha: 0.1),
                            child: Icon(
                              Icons.podcasts_rounded,
                              size: 70,
                              color: theme.primaryColor,
                            ),
                          ),
                  ),
                ),

                const SizedBox(height: 28),

                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 8),
                  child: Text(
                    channel.collectionName,
                    style: theme.textTheme.headlineSmall?.copyWith(
                      fontWeight: FontWeight.w700,
                      fontSize: 24,
                      height: 1.3,
                    ),
                    textAlign: TextAlign.center,
                    maxLines: 3,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),

                const SizedBox(height: 12),

                Text(
                  channel.artistName,
                  style: TextStyle(
                    color: theme.hintColor,
                    fontSize: 16,
                    fontWeight: FontWeight.w500,
                    letterSpacing: 0.3,
                  ),
                  textAlign: TextAlign.center,
                ),

                const SizedBox(height: 24),

                _buildSubscriptionAction(
                  context,
                  ref,
                  theme,
                  subscriptionState,
                ),

                const SizedBox(height: 24),

                _buildEpisodesSection(context, ref, theme, episodesState),

                const SizedBox(height: 32),

                SizedBox(
                  width: double.infinity,
                  child: ElevatedButton(
                    onPressed: () => Navigator.pop(context),
                    style: ElevatedButton.styleFrom(
                      backgroundColor: theme.primaryColor,
                      foregroundColor: Colors.white,
                      elevation: 0,
                      padding: const EdgeInsets.symmetric(vertical: 14),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(32),
                      ),
                      textStyle: const TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    child: const Text('رجوع'),
                  ),
                ),

                const SizedBox(height: 20),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildSubscriptionAction(
    BuildContext context,
    WidgetRef ref,
    ThemeData theme,
    AsyncValue<ChannelSubscriptionState> subscriptionState,
  ) {
    if (channel.collectionId.trim().isEmpty) {
      return _buildSubscriptionButton(
        theme,
        label: 'معرّف القناة غير متوفر',
        icon: Icons.info_outline_rounded,
      );
    }

    if (subscriptionState.hasError) {
      return Column(
        children: [
          Text(
            'تعذر تحميل حالة المتابعة',
            style: TextStyle(color: theme.colorScheme.error),
          ),
          const SizedBox(height: 8),
          TextButton(
            onPressed: () {
              ref.read(channelSubscriptionProvider.notifier).reload();
            },
            child: const Text('إعادة المحاولة'),
          ),
        ],
      );
    }

    final data = subscriptionState.asData?.value;
    if (data == null) {
      return _buildSubscriptionButton(
        theme,
        label: 'جارٍ تحميل حالة المتابعة...',
        loading: true,
      );
    }

    final isSubscribed = data.isSubscribed(channel.collectionId);
    final isPending = data.isPending(channel.collectionId);
    if (isPending) {
      return _buildSubscriptionButton(
        theme,
        label: 'جارٍ تحديث حالة المتابعة...',
        loading: true,
      );
    }

    return _buildSubscriptionButton(
      theme,
      label: isSubscribed ? 'إلغاء المتابعة' : 'متابعة القناة',
      icon: isSubscribed
          ? Icons.bookmark_remove_rounded
          : Icons.bookmark_add_rounded,
      onPressed: () async {
        final controller = ref.read(channelSubscriptionProvider.notifier);
        try {
          if (isSubscribed) {
            await controller.unsubscribeFromChannel(channel.collectionId);
          } else {
            await controller.subscribeToChannel(channel);
          }
        } catch (_) {
          if (!context.mounted) return;
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text('تعذر تحديث حالة المتابعة. حاول مرة أخرى.'),
            ),
          );
        }
      },
    );
  }

  Widget _buildEpisodesSection(
    BuildContext context,
    WidgetRef ref,
    ThemeData theme,
    AsyncValue<ChannelEpisodesState> episodesState,
  ) {
    Widget content;
    if (episodesState.isLoading) {
      content = _buildEpisodesLoading(theme);
    } else if (episodesState.hasError) {
      content = _buildEpisodesError(context, ref, theme, episodesState.error);
    } else {
      final data = episodesState.requireValue;
      content = _buildEpisodesData(context, ref, theme, data);
    }

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(24),
      decoration: BoxDecoration(
        color: theme.cardColor,
        borderRadius: BorderRadius.circular(24),
        border: Border.all(
          color: theme.dividerColor.withValues(alpha: 0.1),
          width: 1,
        ),
      ),
      child: content,
    );
  }

  Widget _buildEpisodesLoading(ThemeData theme) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 16),
      child: Column(
        children: [
          CircularProgressIndicator(color: theme.primaryColor),
          const SizedBox(height: 16),
          Text(
            'جارٍ التحقق من حلقات القناة باللغة العربية...',
            style: theme.textTheme.bodyMedium?.copyWith(
              color: theme.hintColor,
              fontSize: 14,
            ),
            textAlign: TextAlign.center,
          ),
        ],
      ),
    );
  }

  Widget _buildEpisodesError(
    BuildContext context,
    WidgetRef ref,
    ThemeData theme,
    Object? error,
  ) {
    final kind = error is ChannelEpisodesException ? error.kind : null;
    final String title;
    final String message;
    switch (kind) {
      case ChannelEpisodesFailureKind.invalidRequest:
        title = 'معرّف القناة غير صالح';
        message = 'تعذر تحديد القناة المطلوبة لعرض الحلقات.';
      case ChannelEpisodesFailureKind.remoteUnavailable:
        title = 'تعذر الاتصال بمصدر الحلقات';
        message = 'تحقق من اتصالك بالإنترنت ثم أعد المحاولة.';
      case ChannelEpisodesFailureKind.invalidAppleResponse:
        title = 'تعذر تحميل بيانات الحلقات';
        message = 'لم نتمكن من قراءة بيانات القناة من المصدر. حاول مرة أخرى.';
      case ChannelEpisodesFailureKind.rssInvalid:
        title = 'تعذر التحقق من أن الحلقات باللغة العربية';
        message = 'تعذر قراءة خلاصة البودكاست. تحقق من اتصالك ثم أعد المحاولة.';
      case ChannelEpisodesFailureKind.rssLanguageUnverified:
        title = 'تعذر التحقق من أن الحلقات باللغة العربية';
        message =
            'لغة خلاصة البودكاست غير محددة أو غير صالحة. أعد المحاولة لاحقاً.';
      case ChannelEpisodesFailureKind.nonArabic:
        title = 'هذا البودكاست ليس باللغة العربية';
        message =
            'لا يتم عرض الحلقات إلا بعد التحقق من أن لغة خلاصة البودكاست عربية.';
      case null:
        title = 'تعذر تحميل الحلقات';
        message = 'حاول مرة أخرى لاحقاً.';
    }

    return Column(
      children: [
        Container(
          width: 64,
          height: 64,
          decoration: BoxDecoration(
            color: theme.colorScheme.error.withValues(alpha: 0.1),
            shape: BoxShape.circle,
          ),
          child: Icon(
            Icons.error_outline_rounded,
            size: 32,
            color: theme.colorScheme.error,
          ),
        ),
        const SizedBox(height: 16),
        Text(
          title,
          style: theme.textTheme.titleMedium?.copyWith(
            fontWeight: FontWeight.w700,
            fontSize: 18,
          ),
          textAlign: TextAlign.center,
        ),
        const SizedBox(height: 8),
        Text(
          message,
          style: theme.textTheme.bodyMedium?.copyWith(
            color: theme.hintColor,
            fontSize: 14,
          ),
          textAlign: TextAlign.center,
        ),
        if (kind != ChannelEpisodesFailureKind.invalidRequest) ...[
          const SizedBox(height: 8),
          TextButton.icon(
            onPressed: () {
              ref
                  .read(channelEpisodesProvider(channel.collectionId).notifier)
                  .retry();
            },
            icon: const Icon(Icons.refresh_rounded),
            label: const Text('إعادة المحاولة'),
          ),
        ],
      ],
    );
  }

  Widget _buildEpisodesData(
    BuildContext context,
    WidgetRef ref,
    ThemeData theme,
    ChannelEpisodesState data,
  ) {
    if (data.episodes.isEmpty) {
      return Column(
        children: [
          Container(
            width: 64,
            height: 64,
            decoration: BoxDecoration(
              color: theme.primaryColor.withValues(alpha: 0.1),
              shape: BoxShape.circle,
            ),
            child: Icon(
              Icons.podcasts_rounded,
              size: 32,
              color: theme.primaryColor,
            ),
          ),
          const SizedBox(height: 16),
          Text(
            'لا توجد حلقات عربية متاحة لهذه القناة حالياً',
            style: theme.textTheme.titleMedium?.copyWith(
              fontWeight: FontWeight.w700,
              fontSize: 18,
            ),
            textAlign: TextAlign.center,
          ),
          const SizedBox(height: 8),
          Text(
            'تحقق مرة أخرى لاحقاً لمعرفة ما إذا كانت هناك حلقات جديدة.',
            style: theme.textTheme.bodyMedium?.copyWith(
              color: theme.hintColor,
              fontSize: 14,
            ),
            textAlign: TextAlign.center,
          ),
          const SizedBox(height: 8),
          TextButton.icon(
            onPressed: () {
              ref
                  .read(channelEpisodesProvider(channel.collectionId).notifier)
                  .retry();
            },
            icon: const Icon(Icons.refresh_rounded),
            label: const Text('تحديث الحلقات'),
          ),
        ],
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (data.isStale) ...[
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: theme.colorScheme.secondaryContainer.withValues(alpha: .5),
              borderRadius: BorderRadius.circular(16),
            ),
            child: Column(
              children: [
                Row(
                  children: [
                    Icon(
                      Icons.cloud_off_rounded,
                      size: 20,
                      color: theme.hintColor,
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        'تعذر تحديث الحلقات الآن',
                        style: theme.textTheme.titleSmall?.copyWith(
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 6),
                const Text(
                  'يتم عرض حلقات محفوظة من آخر تحقق عربي.',
                  style: TextStyle(fontSize: 13),
                ),
                const SizedBox(height: 4),
                TextButton.icon(
                  onPressed: () {
                    ref
                        .read(
                          channelEpisodesProvider(
                            channel.collectionId,
                          ).notifier,
                        )
                        .retry();
                  },
                  icon: const Icon(Icons.refresh_rounded),
                  label: const Text('إعادة المحاولة'),
                ),
              ],
            ),
          ),
          const SizedBox(height: 16),
        ],
        Text(
          'أحدث الحلقات المتاحة',
          style: theme.textTheme.titleMedium?.copyWith(
            fontWeight: FontWeight.w700,
            fontSize: 18,
          ),
        ),
        const SizedBox(height: 4),
        Text(
          'قد لا تمثل هذه القائمة كل حلقات البودكاست.',
          style: theme.textTheme.bodySmall?.copyWith(color: theme.hintColor),
        ),
        const SizedBox(height: 8),
        for (var index = 0; index < data.episodes.length; index++) ...[
          if (index > 0) Divider(height: 1, color: theme.dividerColor),
          _buildEpisodeTile(context, theme, data.episodes[index]),
        ],
      ],
    );
  }

  Widget _buildEpisodeTile(
    BuildContext context,
    ThemeData theme,
    PodcastModel episode,
  ) {
    final hasArtwork = episode.artworkUrl100.isNotEmpty;
    return Material(
      color: Colors.transparent,
      child: InkWell(
        borderRadius: BorderRadius.circular(16),
        onTap: () {
          Navigator.push(
            context,
            MaterialPageRoute<void>(
              builder: (_) => PlayerScreen(podcast: episode),
            ),
          );
        },
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 10),
          child: Row(
            children: [
              ClipRRect(
                borderRadius: BorderRadius.circular(12),
                child: SizedBox(
                  width: 64,
                  height: 64,
                  child: hasArtwork
                      ? Image.network(
                          episode.artworkUrl100,
                          fit: BoxFit.cover,
                          errorBuilder: (context, error, stackTrace) =>
                              _buildEpisodeArtworkPlaceholder(theme),
                        )
                      : _buildEpisodeArtworkPlaceholder(theme),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      episode.trackName,
                      style: theme.textTheme.titleSmall?.copyWith(
                        fontWeight: FontWeight.w700,
                        height: 1.35,
                      ),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
                    const SizedBox(height: 4),
                    Text(
                      episode.artistName,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: theme.hintColor,
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              Icon(
                Icons.play_circle_outline_rounded,
                color: theme.primaryColor,
                size: 28,
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildEpisodeArtworkPlaceholder(ThemeData theme) {
    return Container(
      color: theme.primaryColor.withValues(alpha: 0.1),
      child: Icon(Icons.podcasts_rounded, color: theme.primaryColor, size: 30),
    );
  }

  Widget _buildSubscriptionButton(
    ThemeData theme, {
    required String label,
    IconData? icon,
    bool loading = false,
    VoidCallback? onPressed,
  }) {
    return SizedBox(
      width: double.infinity,
      child: ElevatedButton.icon(
        onPressed: onPressed,
        icon: loading
            ? const SizedBox(
                width: 18,
                height: 18,
                child: CircularProgressIndicator(strokeWidth: 2),
              )
            : Icon(icon, size: 18),
        label: Text(label),
        style: ElevatedButton.styleFrom(
          backgroundColor: theme.primaryColor,
          foregroundColor: Colors.white,
          elevation: 0,
          padding: const EdgeInsets.symmetric(vertical: 14),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(32),
          ),
          textStyle: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600),
        ),
      ),
    );
  }
}
