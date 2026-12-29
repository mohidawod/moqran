import 'dart:async';

import 'package:moqran/core/services/hive_service.dart';
import 'package:moqran/core/services/network_service.dart';
import 'package:moqran/data/data_sources/channel_local_data_source.dart';
import 'package:moqran/data/data_sources/channel_remote_data_source.dart';
import 'package:moqran/data/data_sources/podcast_local_data_source.dart';
import 'package:moqran/data/data_sources/podcast_remote_data_source.dart';
import 'package:moqran/data/data_sources/rss_language_service.dart';
import 'package:moqran/data/models/channel_model.dart';
import 'package:moqran/data/models/channel_episodes.dart';
import 'package:moqran/data/models/podcast_model.dart';
import 'package:moqran/data/repositories/channel_repository.dart';
import 'package:moqran/data/repositories/podcast_repository.dart';

PodcastModel samplePodcast(String id, {String? name, DateTime? lastModified}) {
  return PodcastModel(
    trackId: id,
    trackName: name ?? 'Episode $id',
    artistName: 'Artist $id',
    artworkUrl100: '',
    previewUrl: 'https://example.test/audio/$id.mp3',
    lastModified: lastModified,
  );
}

ChannelModel sampleChannel(String id, {String? name}) {
  return ChannelModel(
    collectionId: id,
    collectionName: name ?? 'Channel $id',
    artistName: 'Publisher $id',
    artworkUrl100: '',
  );
}

class FakePodcastRepository implements PodcastRepository {
  final List<String> searchQueries = [];
  List<PodcastModel> searchResults = [];
  Future<List<PodcastModel>> Function(String query)? onFetchPodcastResults;
  List<PodcastModel> topEpisodes = [];
  List<PodcastModel> topChannels = [];
  List<PodcastModel> recentlyPlayed = [];
  CachedHomeData cachedHomeData = CachedHomeData(
    topEpisodes: [],
    topChannels: [],
  );
  int getCachedHomeDataCalls = 0;
  int cacheHomeDataCalls = 0;
  int saveRecentlyPlayedCalls = 0;
  List<ChannelModel> cachedTopChannels = [];

  @override
  Future<List<PodcastModel>> fetchPodcastResults(String query) {
    searchQueries.add(query);
    final handler = onFetchPodcastResults;
    if (handler != null) {
      return handler(query);
    }
    return Future.value(searchResults);
  }

  @override
  Future<List<PodcastModel>> getTopEpisodes({int limit = 10}) async {
    return topEpisodes;
  }

  @override
  Future<List<PodcastModel>> getTopChannels({int limit = 10}) async {
    return topChannels;
  }

  @override
  Future<List<PodcastModel>> getRecentlyPlayed() async {
    return recentlyPlayed;
  }

  @override
  Future<void> saveRecentlyPlayed(PodcastModel podcast) async {
    saveRecentlyPlayedCalls++;
  }

  @override
  Future<void> updateLastPosition(String trackId, int position) async {}

  @override
  Future<CachedHomeData> getCachedHomeData() async {
    getCachedHomeDataCalls++;
    return cachedHomeData;
  }

  @override
  Future<void> cacheHomeData(
    List<PodcastModel> topEpisodes,
    List<ChannelModel> topChannels,
  ) async {
    cacheHomeDataCalls++;
    cachedTopChannels = List.of(topChannels);
  }
}

class FakePodcastRemoteDataSource implements PodcastRemoteDataSource {
  final List<String> podcastQueries = [];
  final List<int> topEpisodeLimits = [];
  final List<int> topChannelLimits = [];
  List<PodcastModel> searchResults = [];
  List<PodcastModel> topEpisodes = [];
  List<PodcastModel> topChannels = [];
  Future<List<PodcastModel>> Function(String query)? onGetPodcasts;
  Future<List<PodcastModel>> Function(int limit)? onFetchTopEpisodes;
  Future<List<PodcastModel>> Function(int limit)? onFetchTopChannels;

  @override
  Future<List<PodcastModel>> getPodcastsFromApple(String searchTerm) {
    podcastQueries.add(searchTerm);
    return onGetPodcasts?.call(searchTerm) ?? Future.value(searchResults);
  }

  @override
  Future<List<PodcastModel>> fetchTopEpisodes({int limit = 10}) {
    topEpisodeLimits.add(limit);
    return onFetchTopEpisodes?.call(limit) ?? Future.value(topEpisodes);
  }

  @override
  Future<List<PodcastModel>> fetchTopChannels({int limit = 10}) {
    topChannelLimits.add(limit);
    return onFetchTopChannels?.call(limit) ?? Future.value(topChannels);
  }
}

class FakePodcastLocalDataSource implements PodcastLocalDataSource {
  final Map<String, List<PodcastModel>> cachedPodcastsByQuery = {};
  final List<String> cacheQueries = [];
  final List<String> positionUpdates = [];
  List<PodcastModel> recentlyPlayed = [];
  CachedHomeData cachedHomeData = CachedHomeData(
    topEpisodes: [],
    topChannels: [],
  );
  int cacheHomeDataCalls = 0;

  @override
  Future<List<PodcastModel>> getCachedPodcasts(String query) async {
    return cachedPodcastsByQuery[query] ?? [];
  }

  @override
  Future<void> cachePodcasts(List<PodcastModel> podcasts, String query) async {
    cacheQueries.add(query);
    cachedPodcastsByQuery[query] = List.of(podcasts);
  }

  @override
  Future<List<PodcastModel>> getRecentlyPlayed() async {
    return recentlyPlayed;
  }

  @override
  Future<void> saveRecentlyPlayed(PodcastModel podcast) async {}

  @override
  Future<void> updateLastPosition(String trackId, int position) async {
    positionUpdates.add('$trackId:$position');
  }

  @override
  Future<void> cacheHomeData(
    List<PodcastModel> topEpisodes,
    List<ChannelModel> topChannels,
  ) async {
    cacheHomeDataCalls++;
    cachedHomeData = CachedHomeData(
      topEpisodes: List.of(topEpisodes),
      topChannels: List.of(topChannels),
    );
  }

  @override
  Future<CachedHomeData> getCachedHomeData() async {
    return cachedHomeData;
  }
}

class FakeChannelRepository implements ChannelRepository {
  FakeChannelRepository({List<String>? events}) : events = events ?? [];

  final List<String> events;
  final List<String> searchQueries = [];
  final Set<String> subscribedIds = {};
  final Map<String, ChannelModel> subscribedChannelData = {};
  List<ChannelModel> searchResults = [];
  List<ChannelModel> topChannels = [];
  int getTopChannelsCalls = 0;
  Future<List<ChannelModel>> Function(String query)? onSearch;
  int getChannelEpisodesCalls = 0;
  final List<String> episodeCollectionRequests = [];
  final List<bool> episodeForceRefreshRequests = [];
  Future<ChannelEpisodesResult> Function(
    String collectionId,
    bool forceRefresh,
  )?
  onGetChannelEpisodes;

  @override
  Future<List<ChannelModel>> searchChannels(String query) {
    searchQueries.add(query);
    return onSearch?.call(query) ?? Future.value(searchResults);
  }

  @override
  Future<List<ChannelModel>> getTopChannels() async {
    getTopChannelsCalls++;
    return topChannels;
  }

  @override
  Future<void> subscribeToChannel(ChannelModel channel) async {
    subscribedChannelData[channel.collectionId] = channel;
    events.add('repository.subscribe:${channel.collectionId}');
  }

  @override
  Future<void> unsubscribeFromChannel(String collectionId) async {
    subscribedIds.remove(collectionId);
    subscribedChannelData.remove(collectionId);
    events.add('repository.unsubscribe:$collectionId');
  }

  @override
  Future<bool> isSubscribed(String collectionId) async {
    return subscribedIds.contains(collectionId) ||
        subscribedChannelData.containsKey(collectionId);
  }

  @override
  Future<List<ChannelModel>> getSubscribedChannels() async {
    return subscribedChannelData.values.toList();
  }

  @override
  Future<Set<String>> getLegacySubscribedChannelIds() async {
    return Set<String>.of(subscribedIds);
  }

  @override
  Future<ChannelEpisodesResult> getChannelEpisodes(
    String collectionId, {
    bool forceRefresh = false,
  }) async {
    getChannelEpisodesCalls++;
    episodeCollectionRequests.add(collectionId);
    episodeForceRefreshRequests.add(forceRefresh);
    final callback = onGetChannelEpisodes;
    if (callback != null) {
      return callback(collectionId, forceRefresh);
    }
    return ChannelEpisodesResult(
      episodes: const [],
      source: ChannelEpisodesResultSource.remote,
    );
  }
}

class FakeChannelRemoteDataSource implements ChannelRemoteDataSource {
  final List<String> searchQueries = [];
  List<ChannelModel> searchResults = [];
  List<ChannelModel> topChannels = [];
  Future<List<ChannelModel>> Function(String query)? onSearch;
  Future<List<ChannelModel>> Function()? onGetTopChannels;
  final List<String> episodeLookupRequests = [];
  Future<ChannelEpisodeLookup> Function(String collectionId)?
  onGetChannelEpisodeLookup;

  @override
  Future<List<ChannelModel>> searchChannels(String searchTerm) {
    searchQueries.add(searchTerm);
    return onSearch?.call(searchTerm) ?? Future.value(searchResults);
  }

  @override
  Future<List<ChannelModel>> getTopChannels() {
    return onGetTopChannels?.call() ?? Future.value(topChannels);
  }

  @override
  Future<ChannelEpisodeLookup> getChannelEpisodeLookup(String collectionId) {
    episodeLookupRequests.add(collectionId);
    final callback = onGetChannelEpisodeLookup;
    if (callback != null) return callback(collectionId);
    return Future.value(
      ChannelEpisodeLookup(
        feedUrl: 'https://example.test/$collectionId.xml',
        artistName: 'Publisher',
        artworkUrl100: '',
        episodes: const [],
      ),
    );
  }
}

class FakeChannelLocalDataSource implements ChannelLocalDataSource {
  FakeChannelLocalDataSource({List<String>? events}) : events = events ?? [];

  final List<String> events;
  final Set<String> subscribedIds = {};
  final Map<String, ChannelModel> subscribedChannelData = {};
  final Map<String, List<ChannelModel>> cachedChannelsByQuery = {};
  final Map<String, ChannelEpisodesCacheSnapshot> episodeCacheByChannelId = {};
  final List<String> episodeCacheReads = [];
  final List<String> episodeCacheWrites = [];
  Object? episodeCacheReadError;
  Object? episodeCacheWriteError;
  int initCalls = 0;

  @override
  Future<void> init() async {
    initCalls++;
  }

  @override
  Future<List<ChannelModel>> getCachedChannels(String query) async {
    return cachedChannelsByQuery[query] ?? [];
  }

  @override
  Future<void> cacheChannels(List<ChannelModel> channels, String query) async {
    cachedChannelsByQuery[query] = List.of(channels);
  }

  @override
  Future<void> saveSubscribedChannel(String channelId) async {
    subscribedIds.add(channelId);
    events.add('local.subscribeId:$channelId');
  }

  @override
  Future<void> removeSubscribedChannel(String channelId) async {
    subscribedIds.remove(channelId);
    events.add('local.unsubscribeId:$channelId');
  }

  @override
  Future<bool> isSubscribed(String channelId) async {
    return subscribedIds.contains(channelId) ||
        subscribedChannelData.containsKey(channelId);
  }

  @override
  Future<ChannelEpisodesCacheSnapshot> readChannelEpisodesCache(
    String channelId,
  ) async {
    episodeCacheReads.add(channelId);
    final error = episodeCacheReadError;
    if (error != null) throw error;
    return episodeCacheByChannelId[channelId] ??
        ChannelEpisodesCacheSnapshot.miss();
  }

  @override
  Future<void> cacheChannelEpisodes(
    List<PodcastModel> episodes,
    String channelId,
  ) async {
    episodeCacheWrites.add(channelId);
    final error = episodeCacheWriteError;
    if (error != null) throw error;
    episodeCacheByChannelId[channelId] = ChannelEpisodesCacheSnapshot.fresh(
      List.of(episodes),
      DateTime.now(),
    );
  }

  @override
  Future<void> saveSubscribedChannelData(ChannelModel channel) async {
    subscribedChannelData[channel.collectionId] = channel;
    events.add('local.saveFull:${channel.collectionId}');
  }

  @override
  Future<void> removeSubscribedChannelData(String channelId) async {
    subscribedChannelData.remove(channelId);
    events.add('local.removeFull:$channelId');
  }

  @override
  Future<List<ChannelModel>> getSubscribedChannels() async {
    return subscribedChannelData.values.toList();
  }

  @override
  Future<Set<String>> getLegacySubscribedChannelIds() async {
    return Set<String>.of(subscribedIds);
  }
}

class FakeRssLanguageService implements RssLanguageService {
  final List<String> feedUrlRequests = [];
  Future<RssLanguageInfo> Function(String feedUrl)? onGetFeedLanguage;

  @override
  Future<RssLanguageInfo> getFeedLanguage(String feedUrl) {
    feedUrlRequests.add(feedUrl);
    final callback = onGetFeedLanguage;
    if (callback != null) return callback(feedUrl);
    return Future.value(
      const RssLanguageInfo(
        rawLanguage: 'ar-SA',
        classification: RssLanguageClassification.arabic,
      ),
    );
  }
}

class FakeHiveService extends HiveService {
  final List<PodcastModel> favoriteEpisodes = [];
  final Set<String> favoriteIds = {};
  final List<PodcastModel> downloads = [];

  @override
  bool isFavorite(String trackId) => favoriteIds.contains(trackId);

  @override
  Future<void> addToFavorites(PodcastModel podcast) async {
    favoriteIds.add(podcast.trackId);
    favoriteEpisodes.removeWhere((item) => item.trackId == podcast.trackId);
    favoriteEpisodes.add(podcast);
  }

  @override
  Future<void> removeFromFavorites(String trackId) async {
    favoriteIds.remove(trackId);
  }

  @override
  List<PodcastModel> getAllFavorites() {
    final favorites = favoriteEpisodes
        .where((episode) => favoriteIds.contains(episode.trackId))
        .toList();
    favorites.sort((a, b) => b.lastModified.compareTo(a.lastModified));
    return favorites;
  }

  @override
  List<PodcastModel> getAllDownloads() {
    return List.of(downloads);
  }
}

class FakeNetworkService implements NetworkService {
  FakeNetworkService({this.connected = true});

  final StreamController<bool> _connectionController =
      StreamController<bool>.broadcast();
  int initializeCalls = 0;
  int checkConnectionCalls = 0;
  bool connected;

  @override
  Stream<bool> get connectionStream => _connectionController.stream;

  @override
  bool get isConnected => connected;

  @override
  Future<void> initialize() async {
    initializeCalls++;
  }

  @override
  Future<bool> checkConnection() async {
    checkConnectionCalls++;
    return connected;
  }

  @override
  void dispose() {
    _connectionController.close();
  }
}
