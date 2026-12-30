import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:just_audio/just_audio.dart';
import 'package:moqran/core/services/audio_player_service.dart';
import 'package:moqran/data/data_sources/podcast_local_data_source.dart';
import 'package:moqran/data/models/channel_model.dart';
import 'package:moqran/data/models/podcast_model.dart';
import 'package:moqran/data/repositories/channel_repository.dart';
import 'package:moqran/data/repositories/podcast_repository.dart';
import 'package:moqran/providers/app_providers.dart';
import 'package:moqran/view_models/podcast_view_model.dart';

import '../support/fakes.dart';

class _FakeAudioPlayerService implements AudioPlayerService {
  final ValueNotifier<PlaybackSnapshot> playbackNotifier = ValueNotifier(
    PlaybackSnapshot.idle(),
  );

  @override
  String? get currentTrackId => null;

  @override
  PlaybackSnapshot get playbackSnapshot => playbackNotifier.value;

  @override
  ValueListenable<PlaybackSnapshot> get playbackState => playbackNotifier;

  @override
  AudioPlayer get player => throw UnimplementedError();

  @override
  Future<void> playAudio(
    String url, {
    String? title,
    String? album,
    String? trackId,
    PodcastModel? podcast,
  }) async {}

  @override
  Future<void> savePositionNow() async {}

  @override
  Future<void> stopAudio() async {}

  @override
  Future<void> pauseAudio() async {}

  @override
  Future<void> resumeCurrentPlayback() async {}

  @override
  Future<void> seekCurrentPlayback(Duration position) async {}

  @override
  Future<void> replayCompletedTrack() async {}

  @override
  void dispose() {}
}

void main() {
  group('application dependency providers', () {
    test('return stable instances within one provider container', () {
      final container = ProviderContainer();
      addTearDown(container.dispose);

      expect(
        identical(container.read(dioProvider), container.read(dioProvider)),
        isTrue,
      );
      expect(
        identical(
          container.read(hiveServiceProvider),
          container.read(hiveServiceProvider),
        ),
        isTrue,
      );
      expect(
        identical(
          container.read(networkServiceProvider),
          container.read(networkServiceProvider),
        ),
        isTrue,
      );
      expect(
        container.read(podcastRepositoryProvider),
        isA<PodcastRepositoryImpl>(),
      );
      expect(
        identical(
          container.read(podcastRepositoryProvider),
          container.read(podcastRepositoryProvider),
        ),
        isTrue,
      );
      expect(
        container.read(channelRepositoryProvider),
        isA<ChannelRepositoryImpl>(),
      );
      expect(
        identical(
          container.read(channelRepositoryProvider),
          container.read(channelRepositoryProvider),
        ),
        isTrue,
      );
    });

    test('audio service provider can be replaced by a fake', () {
      final fake = _FakeAudioPlayerService();
      final container = ProviderContainer(
        overrides: [audioPlayerServiceProvider.overrideWithValue(fake)],
      );
      addTearDown(container.dispose);

      expect(container.read(audioPlayerServiceProvider), same(fake));
    });

    test(
      'playback bridge exposes the service-owned listenable without a copy',
      () {
        final fake = _FakeAudioPlayerService();
        final container = ProviderContainer(
          overrides: [audioPlayerServiceProvider.overrideWithValue(fake)],
        );
        addTearDown(container.dispose);

        final ValueListenable<PlaybackSnapshot> bridge = container.read(
          playbackStateListenableProvider,
        );
        expect(identical(bridge, fake.playbackNotifier), isTrue);

        final committed = PlaybackSnapshot.idle().copyWith(
          trackId: 'committed-episode',
        );
        fake.playbackNotifier.value = committed;
        expect(bridge.value, same(committed));
        expect(container.read(playbackStateListenableProvider), same(bridge));
      },
    );

    test('playback bridge can be overridden with a test listenable', () {
      final notifier = ValueNotifier<PlaybackSnapshot>(PlaybackSnapshot.idle());
      addTearDown(notifier.dispose);
      final container = ProviderContainer(
        overrides: [
          playbackStateListenableProvider.overrideWithValue(notifier),
        ],
      );
      addTearDown(container.dispose);

      expect(container.read(playbackStateListenableProvider), same(notifier));
    });

    test(
      'podcast repository provider composes overridden data sources',
      () async {
        final remote = FakePodcastRemoteDataSource()
          ..searchResults = [samplePodcast('remote-1')];
        final local = FakePodcastLocalDataSource();
        final container = ProviderContainer(
          overrides: [
            podcastRemoteDataSourceProvider.overrideWithValue(remote),
            podcastLocalDataSourceProvider.overrideWithValue(local),
          ],
        );
        addTearDown(container.dispose);

        final repository = container.read(podcastRepositoryProvider);
        final results = await repository.fetchPodcastResults('moqran');

        expect(results.map((item) => item.trackId), ['remote-1']);
        expect(remote.podcastQueries, ['moqran']);
        expect(local.cacheQueries, ['moqran']);
        expect(
          local.cachedPodcastsByQuery['moqran']?.single.trackId,
          'remote-1',
        );
      },
    );

    test(
      'channel repository provider composes overridden data sources',
      () async {
        final remote = FakeChannelRemoteDataSource()
          ..searchResults = [sampleChannel('channel-1')];
        final local = FakeChannelLocalDataSource();
        final container = ProviderContainer(
          overrides: [
            channelRemoteDataSourceProvider.overrideWithValue(remote),
            channelLocalDataSourceProvider.overrideWithValue(local),
          ],
        );
        addTearDown(container.dispose);

        final repository = container.read(channelRepositoryProvider);
        final results = await repository.searchChannels('history');
        final channel = sampleChannel('channel-1');
        await repository.subscribeToChannel(channel);

        expect(results.map((item) => item.collectionId), ['channel-1']);
        expect(
          local.cachedChannelsByQuery['history']?.single.collectionId,
          'channel-1',
        );
        expect(local.subscribedChannelData['channel-1'], same(channel));
        expect(local.subscribedIds, isEmpty);
        expect(await repository.isSubscribed('channel-1'), isTrue);
      },
    );

    test(
      'home state notifier receives the overridden repositories and network',
      () async {
        final repository = FakePodcastRepository()
          ..topEpisodes = [samplePodcast('episode-1')]
          ..recentlyPlayed = [samplePodcast('recent-1')];
        final channelRepository = FakeChannelRepository()
          ..topChannels = [sampleChannel('channel-1', name: 'Channel One')];
        final network = FakeNetworkService();
        final container = ProviderContainer(
          overrides: [
            podcastRepositoryProvider.overrideWithValue(repository),
            channelRepositoryProvider.overrideWithValue(channelRepository),
            networkServiceProvider.overrideWithValue(network),
          ],
        );
        addTearDown(container.dispose);
        addTearDown(network.dispose);

        container.read(homeDataProvider);
        await pumpEventQueue();

        final state = container.read(homeDataProvider);
        expect(network.initializeCalls, 1);
        expect(network.checkConnectionCalls, 1);
        expect(repository.cacheHomeDataCalls, 1);
        expect(channelRepository.getTopChannelsCalls, 1);
        expect(repository.cachedTopChannels.single, isA<ChannelModel>());
        expect(state.topEpisodes.single.trackId, 'episode-1');
        expect(state.topChannels.single, isA<ChannelModel>());
        expect(state.topChannels.single.collectionId, 'channel-1');
        expect(state.topChannels.single.collectionName, 'Channel One');
        expect(state.recentlyPlayed.single.trackId, 'recent-1');
        expect(state.isLoading, isFalse);
        expect(state.isOffline, isFalse);
      },
    );

    test(
      'home state falls back to typed cached channels while offline',
      () async {
        final cachedChannel = sampleChannel(
          'cached-channel',
          name: 'Cached Channel',
        );
        final repository = FakePodcastRepository()
          ..recentlyPlayed = [samplePodcast('recent-1')]
          ..cachedHomeData = CachedHomeData(
            topEpisodes: [samplePodcast('cached-episode')],
            topChannels: [cachedChannel],
          );
        final channelRepository = FakeChannelRepository()
          ..topChannels = [sampleChannel('online-channel')];
        final network = FakeNetworkService(connected: false);
        final container = ProviderContainer(
          overrides: [
            podcastRepositoryProvider.overrideWithValue(repository),
            channelRepositoryProvider.overrideWithValue(channelRepository),
            networkServiceProvider.overrideWithValue(network),
          ],
        );
        addTearDown(container.dispose);
        addTearDown(network.dispose);

        container.read(homeDataProvider);
        await pumpEventQueue();

        final state = container.read(homeDataProvider);
        expect(state.isOffline, isTrue);
        expect(state.topEpisodes.single.trackId, 'cached-episode');
        expect(state.topChannels.single, same(cachedChannel));
        expect(state.topChannels.single.collectionName, 'Cached Channel');
        expect(state.recentlyPlayed.single.trackId, 'recent-1');
        expect(channelRepository.getTopChannelsCalls, 0);
        expect(repository.cacheHomeDataCalls, 0);
      },
    );
  });
}
