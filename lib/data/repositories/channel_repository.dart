import 'package:flutter/foundation.dart';
import '../models/channel_model.dart';
import '../models/channel_episodes.dart';
import '../data_sources/channel_remote_data_source.dart';
import '../data_sources/channel_local_data_source.dart';
import '../data_sources/rss_language_service.dart';

abstract class ChannelRepository {
  Future<List<ChannelModel>> searchChannels(String query);
  Future<List<ChannelModel>> getTopChannels();
  Future<void> subscribeToChannel(ChannelModel channel);
  Future<void> unsubscribeFromChannel(String collectionId);
  Future<bool> isSubscribed(String collectionId);
  Future<List<ChannelModel>> getSubscribedChannels();
  Future<Set<String>> getLegacySubscribedChannelIds();
  Future<ChannelEpisodesResult> getChannelEpisodes(
    String collectionId, {
    bool forceRefresh = false,
  });
}

class ChannelRepositoryImpl implements ChannelRepository {
  final ChannelRemoteDataSource remoteDataSource;
  final ChannelLocalDataSource localDataSource;
  final RssLanguageService rssLanguageService;
  final Map<String, Object> _latestEpisodeRequestTokens = {};

  ChannelRepositoryImpl({
    required this.remoteDataSource,
    required this.localDataSource,
    required this.rssLanguageService,
  });

  @override
  Future<List<ChannelModel>> searchChannels(String query) async {
    // 1. حاول من الكاش
    final cached = await localDataSource.getCachedChannels(query);
    if (cached.isNotEmpty) {
      _updateBackground(query);
      return cached;
    }

    // 2. من API
    final remoteData = await remoteDataSource.searchChannels(query);
    await localDataSource.cacheChannels(remoteData, query);
    return remoteData;
  }

  Future<void> _updateBackground(String query) async {
    try {
      final remoteData = await remoteDataSource.searchChannels(query);
      await localDataSource.cacheChannels(remoteData, query);
    } catch (e) {
      debugPrint('⚠️ فشل التحديث الخلفي للقنوات: $e');
    }
  }

  @override
  Future<List<ChannelModel>> getTopChannels() async {
    return await remoteDataSource.getTopChannels();
  }

  @override
  Future<ChannelEpisodesResult> getChannelEpisodes(
    String collectionId, {
    bool forceRefresh = false,
  }) async {
    final normalizedId = _normalizeEpisodeCollectionId(collectionId);
    ChannelEpisodesCacheSnapshot cache;
    try {
      cache = await localDataSource.readChannelEpisodesCache(normalizedId);
    } catch (error) {
      cache = ChannelEpisodesCacheSnapshot.error(error);
    }
    final cacheReadFailed = cache.status == ChannelEpisodesCacheStatus.error;
    if (!forceRefresh && cache.status == ChannelEpisodesCacheStatus.fresh) {
      return ChannelEpisodesResult(
        episodes: cache.episodes,
        source: ChannelEpisodesResultSource.freshCache,
      );
    }

    final requestToken = Object();
    _latestEpisodeRequestTokens[normalizedId] = requestToken;
    try {
      final lookup = await remoteDataSource.getChannelEpisodeLookup(
        normalizedId,
      );
      final language = await rssLanguageService.getFeedLanguage(lookup.feedUrl);
      if (language.classification == RssLanguageClassification.nonArabic) {
        throw ChannelEpisodesException(
          ChannelEpisodesFailureKind.nonArabic,
          'RSS feed language "${language.rawLanguage}" is not Arabic.',
        );
      }
      if (language.classification != RssLanguageClassification.arabic) {
        throw ChannelEpisodesException(
          ChannelEpisodesFailureKind.rssLanguageUnverified,
          'RSS feed language could not be identified as Arabic: '
          '"${language.rawLanguage}".',
        );
      }

      var cacheWriteFailed = false;
      if (identical(_latestEpisodeRequestTokens[normalizedId], requestToken)) {
        try {
          await localDataSource.cacheChannelEpisodes(
            lookup.episodes,
            normalizedId,
          );
        } catch (error) {
          cacheWriteFailed = true;
          debugPrint('تعذر حفظ كاش حلقات القناة: $error');
        }
      }
      return ChannelEpisodesResult(
        episodes: lookup.episodes,
        source: ChannelEpisodesResultSource.remote,
        cacheReadFailed: cacheReadFailed,
        cacheWriteFailed: cacheWriteFailed,
      );
    } on ChannelEpisodesException catch (error) {
      if (error.canUseStale && cache.episodes.isNotEmpty) {
        return ChannelEpisodesResult(
          episodes: cache.episodes,
          source: ChannelEpisodesResultSource.staleCache,
          cacheReadFailed: cacheReadFailed,
        );
      }
      rethrow;
    } catch (error) {
      throw ChannelEpisodesException(
        ChannelEpisodesFailureKind.invalidAppleResponse,
        'Unable to load verified channel episodes.',
        cause: error,
      );
    }
  }

  @override
  Future<void> subscribeToChannel(ChannelModel channel) async {
    _validateChannelId(channel.collectionId);
    await localDataSource.saveSubscribedChannelData(channel);
  }

  @override
  Future<void> unsubscribeFromChannel(String collectionId) async {
    _validateChannelId(collectionId);
    await localDataSource.removeSubscribedChannel(collectionId);
    await localDataSource.removeSubscribedChannelData(collectionId);
  }

  @override
  Future<bool> isSubscribed(String collectionId) async {
    if (collectionId.trim().isEmpty) return false;
    return await localDataSource.isSubscribed(collectionId);
  }

  @override
  Future<List<ChannelModel>> getSubscribedChannels() {
    return localDataSource.getSubscribedChannels();
  }

  @override
  Future<Set<String>> getLegacySubscribedChannelIds() {
    return localDataSource.getLegacySubscribedChannelIds();
  }

  void _validateChannelId(String collectionId) {
    if (collectionId.trim().isEmpty) {
      throw ArgumentError.value(
        collectionId,
        'collectionId',
        'Channel collectionId must not be empty',
      );
    }
  }

  String _normalizeEpisodeCollectionId(String collectionId) {
    final normalized = collectionId.trim();
    if (!RegExp(r'^\d+$').hasMatch(normalized) ||
        BigInt.parse(normalized) <= BigInt.zero) {
      throw ChannelEpisodesException(
        ChannelEpisodesFailureKind.invalidRequest,
        'Channel collectionId must be a positive numeric identifier: '
        '"$collectionId".',
      );
    }
    return normalized;
  }
}
