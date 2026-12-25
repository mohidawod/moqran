import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:moqran/data/models/podcast_model.dart';
import 'package:moqran/data/repositories/podcast_repository.dart';

import '../../support/fakes.dart';

void main() {
  group('PodcastRepositoryImpl characterization', () {
    test(
      'a cache hit returns cached episodes and refreshes in the background',
      () async {
        final cached = samplePodcast('cached');
        final refreshed = samplePodcast('refreshed');
        final remote = FakePodcastRemoteDataSource();
        final backgroundResponse = Completer<List<PodcastModel>>();
        remote.onGetPodcasts = (query) => backgroundResponse.future;
        final local = FakePodcastLocalDataSource()
          ..cachedPodcastsByQuery['moqran'] = [cached];
        final repository = PodcastRepositoryImpl(
          remoteDataSource: remote,
          localDataSource: local,
        );

        final results = await repository.fetchPodcastResults('moqran');

        expect(results.single.trackId, 'cached');
        expect(remote.podcastQueries, ['moqran']);
        expect(local.cacheQueries, isEmpty);

        backgroundResponse.complete([refreshed]);
        await pumpEventQueue();

        expect(local.cacheQueries, ['moqran']);
        expect(
          local.cachedPodcastsByQuery['moqran']?.single.trackId,
          'refreshed',
        );
      },
    );

    test('top episode failures are converted to an empty list', () async {
      final remote = FakePodcastRemoteDataSource()
        ..onFetchTopEpisodes = (limit) async {
          throw Exception('offline');
        };
      final repository = PodcastRepositoryImpl(
        remoteDataSource: remote,
        localDataSource: FakePodcastLocalDataSource(),
      );

      final results = await repository.getTopEpisodes();

      expect(results, isEmpty);
      expect(remote.topEpisodeLimits, [10]);
    });

    test('top channel failures are converted to an empty list', () async {
      final remote = FakePodcastRemoteDataSource()
        ..onFetchTopChannels = (limit) async {
          throw Exception('offline');
        };
      final repository = PodcastRepositoryImpl(
        remoteDataSource: remote,
        localDataSource: FakePodcastLocalDataSource(),
      );

      final results = await repository.getTopChannels();

      expect(results, isEmpty);
      expect(remote.topChannelLimits, [10]);
    });
  });
}
