import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moqran/core/state/api_response.dart';
import 'package:moqran/data/models/podcast_model.dart';
import 'package:moqran/providers/app_providers.dart';
import 'package:moqran/view_models/podcast_view_model.dart';

import '../support/fakes.dart';

void main() {
  group('PodcastViewModel characterization', () {
    test(
      'a newer search result is kept when an older response arrives',
      () async {
        final repository = FakePodcastRepository();
        final firstResponse = Completer<List<PodcastModel>>();
        final secondResponse = Completer<List<PodcastModel>>();
        repository.onFetchPodcastResults = (query) {
          return query == 'first'
              ? firstResponse.future
              : secondResponse.future;
        };
        final container = ProviderContainer(
          overrides: [podcastRepositoryProvider.overrideWithValue(repository)],
        );
        final sessionKey = Object();
        container.listen(podcastSearchSessionProvider(sessionKey), (_, __) {});
        addTearDown(container.dispose);

        final notifier = container.read(
          podcastSearchSessionProvider(sessionKey).notifier,
        );
        final firstSearch = notifier.search('first');
        final secondSearch = notifier.search('second');

        secondResponse.complete([samplePodcast('second-result')]);
        await secondSearch;
        expect(
          container
              .read(podcastSearchSessionProvider(sessionKey))
              .data
              ?.single
              .trackId,
          'second-result',
        );

        firstResponse.complete([samplePodcast('first-result')]);
        await firstSearch;

        // The older response belongs to a superseded request generation.
        expect(
          container
              .read(podcastSearchSessionProvider(sessionKey))
              .data
              ?.single
              .trackId,
          'second-result',
        );
      },
    );

    test('Arabic repository errors currently become a generic error', () async {
      final repository = FakePodcastRepository()
        ..onFetchPodcastResults = (query) async {
          throw Exception('لا يوجد اتصال بالإنترنت، تأكد من شبكتك');
        };
      final container = ProviderContainer(
        overrides: [podcastRepositoryProvider.overrideWithValue(repository)],
      );
      final sessionKey = Object();
      container.listen(podcastSearchSessionProvider(sessionKey), (_, __) {});
      addTearDown(container.dispose);

      await container
          .read(podcastSearchSessionProvider(sessionKey).notifier)
          .search('moqran');
      final state = container.read(podcastSearchSessionProvider(sessionKey));

      expect(state.status, Status.error);
      expect(state.message, 'حدث خطأ غير متوقع، حاول مرة أخرى');
    });
  });

  group('HomeDataState.copyWith', () {
    test('clears an explicitly passed null error', () {
      final state = HomeDataState(
        topEpisodes: [samplePodcast('episode')],
        topChannels: [sampleChannel('channel')],
        recentlyPlayed: [samplePodcast('recent')],
        error: 'old error',
        isOffline: true,
      );

      final updated = state.copyWith(isLoading: true, error: null);

      expect(updated.isLoading, isTrue);
      expect(updated.error, isNull);
      expect(updated.topEpisodes, same(state.topEpisodes));
      expect(updated.topChannels, same(state.topChannels));
      expect(updated.recentlyPlayed, same(state.recentlyPlayed));
      expect(updated.isOffline, isTrue);
    });

    test('preserves an omitted error and other omitted fields', () {
      final state = HomeDataState(
        topEpisodes: [samplePodcast('episode')],
        error: 'old error',
        isOffline: true,
      );

      final updated = state.copyWith(isLoading: true);

      expect(updated.error, 'old error');
      expect(updated.isLoading, isTrue);
      expect(updated.isOffline, isTrue);
      expect(updated.topEpisodes, same(state.topEpisodes));
    });
  });
}
