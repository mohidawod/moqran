import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../data/models/channel_model.dart';
import '../view_models/channel_subscription_view_model.dart';

class ChannelDetailScreen extends ConsumerWidget {
  final ChannelModel channel;

  const ChannelDetailScreen({super.key, required this.channel});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final subscriptionState = ref.watch(channelSubscriptionProvider);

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

                Container(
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
                  child: Column(
                    children: [
                      Container(
                        width: 64,
                        height: 64,
                        decoration: BoxDecoration(
                          color: theme.primaryColor.withValues(alpha: 0.1),
                          shape: BoxShape.circle,
                        ),
                        child: Icon(
                          Icons.construction_rounded,
                          size: 32,
                          color: theme.primaryColor,
                        ),
                      ),
                      const SizedBox(height: 16),
                      Text(
                        'قريباً',
                        style: theme.textTheme.titleMedium?.copyWith(
                          fontWeight: FontWeight.w700,
                          fontSize: 18,
                        ),
                      ),
                      const SizedBox(height: 8),
                      Text(
                        'سيتم إضافة حلقات هذه القناة وتحديثها قريباً',
                        style: theme.textTheme.bodyMedium?.copyWith(
                          color: theme.hintColor,
                          fontSize: 14,
                        ),
                        textAlign: TextAlign.center,
                      ),
                    ],
                  ),
                ),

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
