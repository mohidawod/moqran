import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';
import 'package:moqran/core/services/hive_service.dart';
import 'package:moqran/data/data_sources/podcast_local_data_source.dart';
import 'package:moqran/data/models/channel_model.dart';
import 'package:moqran/data/models/podcast_model.dart';

import '../../support/fakes.dart';

void main() {
  late Directory tempDirectory;

  setUp(() async {
    tempDirectory = await Directory.systemTemp.createTemp(
      'moqran_home_cache_test_',
    );
    Hive.init(tempDirectory.path);
    if (!Hive.isAdapterRegistered(0)) {
      Hive.registerAdapter(PodcastModelAdapter());
    }
    if (!Hive.isAdapterRegistered(1)) {
      Hive.registerAdapter(ChannelModelAdapter());
    }
  });

  tearDown(() async {
    await Hive.close();
    if (await tempDirectory.exists()) {
      await tempDirectory.delete(recursive: true);
    }
  });

  test(
    'legacy podcast-shaped top channels are ignored without touching other cache entries',
    () async {
      final box = await Hive.openBox('cached_home_data');
      final timestamp = DateTime.now().subtract(const Duration(minutes: 5));
      final episode = samplePodcast('episode-1', name: 'Episode One');
      final legacyChannel = samplePodcast(
        'legacy-channel',
        name: 'Legacy Channel',
      );
      await box.put('top_episodes', [episode]);
      await box.put('top_channels', [legacyChannel]);
      await box.put('home_data_timestamp', timestamp);
      final dataSource = PodcastLocalDataSourceImpl(hiveService: HiveService());

      final cached = await dataSource.getCachedHomeData();

      expect(cached.topEpisodes.single.trackId, 'episode-1');
      expect(cached.topChannels, isEmpty);
      expect((box.get('top_episodes') as List).single, isA<PodcastModel>());
      expect((box.get('top_channels') as List).single, isA<PodcastModel>());
      expect(box.get('home_data_timestamp'), timestamp);
      expect(box.keys.toSet(), {
        'top_episodes',
        'top_channels',
        'home_data_timestamp',
      });
    },
  );

  test('newly cached top channels are ChannelModel values', () async {
    final box = await Hive.openBox('cached_home_data');
    final dataSource = PodcastLocalDataSourceImpl(hiveService: HiveService());
    final episode = samplePodcast('episode-1', name: 'Episode One');
    final channel = sampleChannel('channel-1', name: 'Channel One');

    await dataSource.cacheHomeData([episode], [channel]);

    final rawChannels = box.get('top_channels') as List;
    expect(rawChannels.single, isA<ChannelModel>());
    final cached = await dataSource.getCachedHomeData();
    expect(cached.topEpisodes.single.trackId, 'episode-1');
    expect(cached.topChannels.single, isA<ChannelModel>());
    expect(cached.topChannels.single.collectionId, 'channel-1');
    expect(cached.topChannels.single.collectionName, 'Channel One');
    expect(box.get('home_data_timestamp'), isA<DateTime>());
    expect(box.keys.toSet(), {
      'top_episodes',
      'top_channels',
      'home_data_timestamp',
    });
  });
}
