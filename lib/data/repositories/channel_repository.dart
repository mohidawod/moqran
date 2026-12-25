import 'package:flutter/foundation.dart';
import '../models/channel_model.dart';
import '../data_sources/channel_remote_data_source.dart';
import '../data_sources/channel_local_data_source.dart';

abstract class ChannelRepository {
  Future<List<ChannelModel>> searchChannels(String query);
  Future<List<ChannelModel>> getTopChannels();
  Future<void> subscribeToChannel(String collectionId);
  Future<void> unsubscribeFromChannel(String collectionId);
  Future<bool> isSubscribed(String collectionId);
}

class ChannelRepositoryImpl implements ChannelRepository {
  final ChannelRemoteDataSource remoteDataSource;
  final ChannelLocalDataSource localDataSource;

  ChannelRepositoryImpl({
    required this.remoteDataSource,
    required this.localDataSource,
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
  Future<void> subscribeToChannel(String collectionId) async {
    await localDataSource.saveSubscribedChannel(collectionId);
  }

  @override
  Future<void> unsubscribeFromChannel(String collectionId) async {
    await localDataSource.removeSubscribedChannel(collectionId);
  }

  @override
  Future<bool> isSubscribed(String collectionId) async {
    return await localDataSource.isSubscribed(collectionId);
  }
}
