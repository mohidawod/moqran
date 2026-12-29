// lib/data/data_sources/channel_local_data_source.dart
import 'package:hive/hive.dart';
import 'package:flutter/foundation.dart';
import '../models/channel_model.dart';
import '../models/channel_episodes.dart';
import '../models/podcast_model.dart';
import '../../core/services/hive_service.dart';

abstract class ChannelLocalDataSource {
  Future<void> init();
  Future<List<ChannelModel>> getCachedChannels(String query);
  Future<void> cacheChannels(List<ChannelModel> channels, String query);
  Future<void> saveSubscribedChannel(String channelId);
  Future<void> removeSubscribedChannel(String channelId);
  Future<bool> isSubscribed(String channelId);
  Future<ChannelEpisodesCacheSnapshot> readChannelEpisodesCache(
    String channelId,
  );

  /// Stores episodes only after their RSS language was verified as Arabic.
  Future<void> cacheChannelEpisodes(
    List<PodcastModel> episodes,
    String channelId,
  );
  Future<void> saveSubscribedChannelData(ChannelModel channel);
  Future<void> removeSubscribedChannelData(String channelId);
  Future<List<ChannelModel>> getSubscribedChannels();
  Future<Set<String>> getLegacySubscribedChannelIds();
}

class ChannelLocalDataSourceImpl implements ChannelLocalDataSource {
  final HiveService _hiveService;

  ChannelLocalDataSourceImpl({required HiveService hiveService})
    : _hiveService = hiveService;

  static const String _channelBoxName = 'channel_cache';
  static const String _subscribedChannelsDataBoxName =
      'subscribed_channels_data';
  static const Duration _cacheTTL = Duration(hours: 1);
  static const String _arabicVerificationKey = 'languageVerification';
  static const String _arabicVerificationValue = 'arabic-rss-v1';

  @override
  Future<void> init() async {
    if (!Hive.isBoxOpen(_channelBoxName)) {
      await Hive.openBox(_channelBoxName);
    }
  }

  Future<Box> _getChannelBox() async {
    if (!Hive.isBoxOpen(_channelBoxName)) {
      return await Hive.openBox(_channelBoxName);
    }
    return Hive.box(_channelBoxName);
  }

  @override
  Future<List<ChannelModel>> getCachedChannels(String query) async {
    try {
      final Box box = await _getChannelBox();
      final dynamic cachedEntry = box.get('channels_$query');

      if (cachedEntry != null && cachedEntry is Map) {
        final DateTime? timestamp = cachedEntry['timestamp'] as DateTime?;
        final List<dynamic> channelsRaw =
            cachedEntry['data'] as List<dynamic>? ?? [];

        if (timestamp != null &&
            DateTime.now().difference(timestamp) < _cacheTTL) {
          return channelsRaw.whereType<ChannelModel>().toList();
        }
      }
    } catch (e) {
      debugPrint('خطأ في جلب كاش القنوات: $e');
    }
    return [];
  }

  @override
  Future<void> cacheChannels(List<ChannelModel> channels, String query) async {
    try {
      final Box box = await _getChannelBox();
      await box.put('channels_$query', {
        'data': channels,
        'timestamp': DateTime.now(),
      });
    } catch (e) {
      debugPrint('خطأ في حفظ كاش القنوات: $e');
    }
  }

  @override
  Future<void> saveSubscribedChannel(String channelId) async {
    await _hiveService.subscribeToChannel(channelId);
  }

  @override
  Future<void> removeSubscribedChannel(String channelId) async {
    await _hiveService.unsubscribeFromChannel(channelId);
  }

  @override
  Future<bool> isSubscribed(String channelId) async {
    if (channelId.trim().isEmpty) return false;
    final box = await Hive.openBox<ChannelModel>(
      _subscribedChannelsDataBoxName,
    );
    return box.containsKey(channelId) || _hiveService.isSubscribed(channelId);
  }

  @override
  Future<ChannelEpisodesCacheSnapshot> readChannelEpisodesCache(
    String channelId,
  ) async {
    try {
      final Box box = await _getChannelBox();
      final dynamic cachedEntry = box.get(channelId);

      if (cachedEntry == null) {
        return ChannelEpisodesCacheSnapshot.miss();
      }
      if (cachedEntry is! Map) {
        return ChannelEpisodesCacheSnapshot.error(
          const FormatException('Cached channel episodes entry is not a map.'),
        );
      }
      if (cachedEntry[_arabicVerificationKey] != _arabicVerificationValue) {
        return ChannelEpisodesCacheSnapshot.miss();
      }
      final timestamp = cachedEntry['timestamp'];
      final episodesRaw = cachedEntry['data'];
      if (timestamp is! DateTime || episodesRaw is! List) {
        return ChannelEpisodesCacheSnapshot.error(
          const FormatException('Cached channel episodes entry is malformed.'),
        );
      }
      final episodes = episodesRaw.cast<PodcastModel>().toList();
      if (DateTime.now().difference(timestamp) < _cacheTTL) {
        return ChannelEpisodesCacheSnapshot.fresh(episodes, timestamp);
      }
      return ChannelEpisodesCacheSnapshot.stale(episodes, timestamp);
    } catch (error) {
      debugPrint('خطأ في جلب كاش حلقات القناة: $error');
      return ChannelEpisodesCacheSnapshot.error(error);
    }
  }

  @override
  Future<void> cacheChannelEpisodes(
    List<PodcastModel> episodes,
    String channelId,
  ) async {
    final Box box = await _getChannelBox();
    await box.put(channelId, {
      'data': List<PodcastModel>.of(episodes),
      'timestamp': DateTime.now(),
      _arabicVerificationKey: _arabicVerificationValue,
    });
  }

  @override
  Future<void> saveSubscribedChannelData(ChannelModel channel) async {
    if (channel.collectionId.trim().isEmpty) {
      throw ArgumentError.value(
        channel.collectionId,
        'collectionId',
        'Channel collectionId must not be empty',
      );
    }
    final box = await Hive.openBox<ChannelModel>(
      _subscribedChannelsDataBoxName,
    );
    await box.put(channel.collectionId, channel);
    debugPrint('✅ تم حفظ القناة: ${channel.collectionName}');
  }

  @override
  Future<void> removeSubscribedChannelData(String channelId) async {
    if (channelId.trim().isEmpty) {
      throw ArgumentError.value(
        channelId,
        'channelId',
        'Channel collectionId must not be empty',
      );
    }
    final box = await Hive.openBox<ChannelModel>(
      _subscribedChannelsDataBoxName,
    );
    await box.delete(channelId);
    debugPrint('✅ تم حذف القناة: $channelId');
  }

  @override
  Future<List<ChannelModel>> getSubscribedChannels() async {
    final box = await Hive.openBox<ChannelModel>(
      _subscribedChannelsDataBoxName,
    );
    final channels = box.values.toList();
    debugPrint('📦 تم جلب ${channels.length} قناة');
    return channels;
  }

  @override
  Future<Set<String>> getLegacySubscribedChannelIds() async {
    return _hiveService
        .getAllSubscribedIds()
        .where((id) => id.trim().isNotEmpty)
        .toSet();
  }
}
