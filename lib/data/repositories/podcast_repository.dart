import '../models/podcast_model.dart';
import '../models/channel_model.dart';
import '../data_sources/podcast_remote_data_source.dart';
import '../data_sources/podcast_local_data_source.dart';
import 'package:flutter/foundation.dart';

// استيراد الكلاس من الملف السابق
// CachedHomeData معرف بالفعل في podcast_local_data_source.dart

abstract class PodcastRepository {
  Future<List<PodcastModel>> fetchPodcastResults(String query);
  Future<List<PodcastModel>> getTopEpisodes({int limit = 10});
  Future<List<PodcastModel>> getTopChannels({int limit = 10});
  Future<List<PodcastModel>> getRecentlyPlayed();
  Future<void> saveRecentlyPlayed(PodcastModel podcast);
  Future<void> updateLastPosition(String trackId, int position);

  Future<CachedHomeData> getCachedHomeData(); // ✅ تغيير
  Future<void> cacheHomeData(
    List<PodcastModel> topEpisodes,
    List<ChannelModel> topChannels,
  );
}

class PodcastRepositoryImpl implements PodcastRepository {
  final PodcastRemoteDataSource remoteDataSource;
  final PodcastLocalDataSource localDataSource;

  PodcastRepositoryImpl({
    required this.remoteDataSource,
    required this.localDataSource,
  });

  @override
  Future<List<PodcastModel>> fetchPodcastResults(String query) async {
    final cached = await localDataSource.getCachedPodcasts(query);
    if (cached.isNotEmpty) {
      _updateBackground(query);
      return cached;
    }

    final remoteData = await remoteDataSource.getPodcastsFromApple(query);
    await localDataSource.cachePodcasts(remoteData, query);
    return remoteData;
  }

  Future<void> _updateBackground(String query) async {
    try {
      final remoteData = await remoteDataSource.getPodcastsFromApple(query);
      await localDataSource.cachePodcasts(remoteData, query);
    } catch (e) {
      debugPrint('فشل التحديث الخلفي: $e');
    }
  }

  @override
  Future<List<PodcastModel>> getTopEpisodes({int limit = 10}) async {
    try {
      return await remoteDataSource.fetchTopEpisodes(limit: limit);
    } catch (e) {
      debugPrint('فشل جلب أبرز الحلقات: $e');
      return [];
    }
  }

  @override
  Future<List<PodcastModel>> getTopChannels({int limit = 10}) async {
    try {
      return await remoteDataSource.fetchTopChannels(limit: limit);
    } catch (e) {
      debugPrint('فشل جلب أبرز القنوات: $e');
      return [];
    }
  }

  @override
  Future<List<PodcastModel>> getRecentlyPlayed() async {
    try {
      return await localDataSource.getRecentlyPlayed();
    } catch (e) {
      debugPrint('فشل جلب آخر الاستماع: $e');
      return [];
    }
  }

  @override
  Future<void> saveRecentlyPlayed(PodcastModel podcast) async {
    try {
      await localDataSource.saveRecentlyPlayed(podcast);
    } catch (e) {
      debugPrint('فشل حفظ الحلقة في آخر الاستماع: $e');
    }
  }

  @override
  Future<void> updateLastPosition(String trackId, int position) async {
    try {
      await localDataSource.updateLastPosition(trackId, position);
    } catch (e) {
      debugPrint('فشل تحديث موضع التوقف: $e');
    }
  }

  @override
  Future<CachedHomeData> getCachedHomeData() async {
    try {
      return await localDataSource.getCachedHomeData();
    } catch (e) {
      debugPrint('فشل جلب البيانات الرئيسية من الكاش: $e');
      return CachedHomeData(topEpisodes: [], topChannels: []);
    }
  }

  @override
  Future<void> cacheHomeData(
    List<PodcastModel> topEpisodes,
    List<ChannelModel> topChannels,
  ) async {
    try {
      await localDataSource.cacheHomeData(topEpisodes, topChannels);
    } catch (e) {
      debugPrint('فشل حفظ البيانات الرئيسية في الكاش: $e');
    }
  }
}
