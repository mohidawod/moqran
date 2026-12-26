import 'package:flutter/foundation.dart';
import '../models/channel_model.dart';
import '../data_sources/channel_remote_data_source.dart';
import '../data_sources/channel_local_data_source.dart';

abstract class ChannelRepository {
  Future<List<ChannelModel>> searchChannels(String query);
  Future<List<ChannelModel>> getTopChannels();
  Future<void> subscribeToChannel(ChannelModel channel);
  Future<void> unsubscribeFromChannel(String collectionId);
  Future<bool> isSubscribed(String collectionId);
  Future<List<ChannelModel>> getSubscribedChannels();
  Future<Set<String>> getLegacySubscribedChannelIds();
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
}
