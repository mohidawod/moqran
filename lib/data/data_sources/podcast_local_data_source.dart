// lib/data/data_sources/podcast_local_data_source.dart
import 'package:hive/hive.dart';
import 'package:flutter/foundation.dart';
import '../models/podcast_model.dart';
import '../models/channel_model.dart';
import '../../core/services/hive_service.dart';

class CachedHomeData {
  final List<PodcastModel> topEpisodes;
  final List<ChannelModel> topChannels;

  CachedHomeData({required this.topEpisodes, required this.topChannels});
}

abstract class PodcastLocalDataSource {
  Future<List<PodcastModel>> getCachedPodcasts(String query);
  Future<void> cachePodcasts(List<PodcastModel> podcasts, String query);
  Future<List<PodcastModel>> getRecentlyPlayed();
  Future<void> saveRecentlyPlayed(PodcastModel podcast);
  Future<void> updateLastPosition(String trackId, int position);
  Future<void> cacheHomeData(
    List<PodcastModel> topEpisodes,
    List<ChannelModel> topChannels,
  );
  Future<CachedHomeData> getCachedHomeData();
}

class PodcastLocalDataSourceImpl implements PodcastLocalDataSource {
  final HiveService _hiveService;

  PodcastLocalDataSourceImpl({required HiveService hiveService})
    : _hiveService = hiveService;

  static const String _podcastsBox = 'podcasts_cache';
  static const String _homeDataBox = 'cached_home_data';
  static const String _cachedTopEpisodesKey = 'top_episodes';
  static const String _cachedTopChannelsKey = 'top_channels';
  static const String _homeDataTimestampKey = 'home_data_timestamp';
  static const Duration _cacheTTL = Duration(hours: 1);

  Future<Box> _getPodcastsBox() async {
    if (!Hive.isBoxOpen(_podcastsBox)) {
      return await Hive.openBox(_podcastsBox);
    }
    return Hive.box(_podcastsBox);
  }

  Future<Box> _getHomeDataBox() async {
    if (!Hive.isBoxOpen(_homeDataBox)) {
      return await Hive.openBox(_homeDataBox);
    }
    return Hive.box(_homeDataBox);
  }

  @override
  Future<List<PodcastModel>> getCachedPodcasts(String query) async {
    try {
      final Box box = await _getPodcastsBox();
      final dynamic cachedEntry = box.get(query);

      if (cachedEntry != null && cachedEntry is Map) {
        final DateTime? timestamp = cachedEntry['timestamp'] as DateTime?;
        final List<dynamic> podcastsRaw =
            cachedEntry['data'] as List<dynamic>? ?? [];

        if (timestamp != null &&
            DateTime.now().difference(timestamp) < _cacheTTL) {
          return podcastsRaw.whereType<PodcastModel>().toList();
        }
      }
    } catch (e) {
      debugPrint('خطأ في جلب كاش الحلقات: $e');
    }
    return [];
  }

  @override
  Future<void> cachePodcasts(List<PodcastModel> podcasts, String query) async {
    try {
      final Box box = await _getPodcastsBox();
      await box.put(query, {'data': podcasts, 'timestamp': DateTime.now()});
    } catch (e) {
      debugPrint('خطأ في حفظ كاش الحلقات: $e');
    }
  }

  @override
  Future<List<PodcastModel>> getRecentlyPlayed() async {
    return _hiveService.getRecentlyPlayed();
  }

  @override
  Future<void> saveRecentlyPlayed(PodcastModel podcast) async {
    await _hiveService.saveRecentlyPlayed(podcast);
  }

  @override
  Future<void> updateLastPosition(String trackId, int position) async {
    await _hiveService.updateLastPosition(trackId, position);
  }

  @override
  Future<void> cacheHomeData(
    List<PodcastModel> topEpisodes,
    List<ChannelModel> topChannels,
  ) async {
    try {
      final Box box = await _getHomeDataBox();
      await box.put(_cachedTopEpisodesKey, topEpisodes);
      await box.put(_cachedTopChannelsKey, topChannels);
      await box.put(_homeDataTimestampKey, DateTime.now());
    } catch (e) {
      debugPrint('خطأ في حفظ البيانات الرئيسية: $e');
    }
  }

  @override
  Future<CachedHomeData> getCachedHomeData() async {
    try {
      final Box box = await _getHomeDataBox();
      final DateTime? timestamp = box.get(_homeDataTimestampKey) as DateTime?;

      if (timestamp == null ||
          DateTime.now().difference(timestamp) > _cacheTTL) {
        return CachedHomeData(topEpisodes: [], topChannels: []);
      }

      final dynamic topEpisodesRaw = box.get(_cachedTopEpisodesKey);
      final dynamic topChannelsRaw = box.get(_cachedTopChannelsKey);

      List<PodcastModel> topEpisodes = [];
      List<ChannelModel> topChannels = [];

      if (topEpisodesRaw is List) {
        topEpisodes = topEpisodesRaw.whereType<PodcastModel>().toList();
      }
      if (topChannelsRaw is List) {
        topChannels = topChannelsRaw.whereType<ChannelModel>().toList();
      }

      return CachedHomeData(topEpisodes: topEpisodes, topChannels: topChannels);
    } catch (e) {
      debugPrint('خطأ في جلب البيانات الرئيسية: $e');
      return CachedHomeData(topEpisodes: [], topChannels: []);
    }
  }
}
