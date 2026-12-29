import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:moqran/core/services/audio_player_service.dart';
import 'package:moqran/core/services/hive_service.dart';
import 'package:moqran/core/services/network_service.dart';
import 'package:moqran/core/services/notification_service.dart';
import 'package:moqran/data/data_sources/channel_local_data_source.dart';
import 'package:moqran/data/data_sources/channel_remote_data_source.dart';
import 'package:moqran/data/data_sources/podcast_local_data_source.dart';
import 'package:moqran/data/data_sources/podcast_remote_data_source.dart';
import 'package:moqran/data/data_sources/rss_language_service.dart';
import 'package:moqran/data/repositories/channel_repository.dart';
import 'package:moqran/data/repositories/podcast_repository.dart';

/// Application-wide dependencies used by repositories, view models, and UI.
///
/// Each provider is overridable in tests. Production behavior remains the
/// existing implementations; this layer only centralizes their construction.
final dioProvider = Provider<Dio>((ref) {
  final dio = Dio();
  ref.onDispose(dio.close);
  return dio;
});

final hiveServiceProvider = Provider<HiveService>((ref) => HiveService());

final networkServiceProvider = Provider<NetworkService>(
  (ref) => NetworkService(),
);

final notificationServiceProvider = Provider<NotificationService>(
  (ref) => NotificationService(),
);

final audioPlayerServiceProvider = Provider<AudioPlayerService>((ref) {
  final service = AudioPlayerService(
    dio: ref.watch(dioProvider),
    hiveService: ref.watch(hiveServiceProvider),
  );
  ref.onDispose(service.dispose);
  return service;
});

final podcastRemoteDataSourceProvider = Provider<PodcastRemoteDataSource>(
  (ref) => PodcastRemoteDataSourceImpl(dio: ref.watch(dioProvider)),
);

final podcastLocalDataSourceProvider = Provider<PodcastLocalDataSource>(
  (ref) =>
      PodcastLocalDataSourceImpl(hiveService: ref.watch(hiveServiceProvider)),
);

final podcastRepositoryProvider = Provider<PodcastRepository>(
  (ref) => PodcastRepositoryImpl(
    remoteDataSource: ref.watch(podcastRemoteDataSourceProvider),
    localDataSource: ref.watch(podcastLocalDataSourceProvider),
  ),
);

final channelRemoteDataSourceProvider = Provider<ChannelRemoteDataSource>(
  (ref) => ChannelRemoteDataSourceImpl(dio: ref.watch(dioProvider)),
);

final rssLanguageServiceProvider = Provider<RssLanguageService>(
  (ref) => RssLanguageServiceImpl(dio: ref.watch(dioProvider)),
);

final channelLocalDataSourceProvider = Provider<ChannelLocalDataSource>(
  (ref) =>
      ChannelLocalDataSourceImpl(hiveService: ref.watch(hiveServiceProvider)),
);

final channelRepositoryProvider = Provider<ChannelRepository>(
  (ref) => ChannelRepositoryImpl(
    remoteDataSource: ref.watch(channelRemoteDataSourceProvider),
    localDataSource: ref.watch(channelLocalDataSourceProvider),
    rssLanguageService: ref.watch(rssLanguageServiceProvider),
  ),
);
