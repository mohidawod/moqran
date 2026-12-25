import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moqran/data/models/podcast_model.dart';
import 'package:moqran/providers/app_providers.dart';
import 'package:moqran/view_models/podcast_view_model.dart';

import '../support/fakes.dart';

void main() {
  group('PodcastViewModel characterization', () {
    test('an older search response can overwrite a newer result', () async {
      final repository = FakePodcastRepository();
      final firstResponse = Completer<List<PodcastModel>>();
      final secondResponse = Completer<List<PodcastModel>>();
      repository.onFetchPodcastResults = (query) {
        return query == 'first' ? firstResponse.future : secondResponse.future;
      };
      final container = ProviderContainer(
        overrides: [podcastRepositoryProvider.overrideWithValue(repository)],
      );
      addTearDown(container.dispose);

      final notifier = container.read(podcastViewModelProvider.notifier);
      final firstSearch = notifier.search('first');
      final secondSearch = notifier.search('second');

      secondResponse.complete([samplePodcast('second-result')]);
      await secondSearch;
      expect(
        container.read(podcastViewModelProvider).data?.single.trackId,
        'second-result',
      );

      firstResponse.complete([samplePodcast('first-result')]);
      await firstSearch;

      // Current behavior: the stale response wins because responses have no
      // request-generation or cancellation guard.
      expect(
        container.read(podcastViewModelProvider).data?.single.trackId,
        'first-result',
      );
    });

    test('Arabic repository errors currently become a generic error', () async {
      final repository = FakePodcastRepository()
        ..onFetchPodcastResults = (query) async {
          throw Exception('لا يوجد اتصال بالإنترنت، تأكد من شبكتك');
        };
      final container = ProviderContainer(
        overrides: [podcastRepositoryProvider.overrideWithValue(repository)],
      );
      addTearDown(container.dispose);

      await container.read(podcastViewModelProvider.notifier).search('moqran');
      final state = container.read(podcastViewModelProvider);

      expect(state.status, Status.error);
      expect(state.message, 'حدث خطأ غير متوقع، حاول مرة أخرى');
    });
  });

  test('HomeDataState.copyWith currently retains a previous error', () {
    final state = HomeDataState(error: 'old error');

    final updated = state.copyWith(isLoading: true, error: null);

    expect(updated.isLoading, isTrue);
    expect(updated.error, 'old error');
  });
}
