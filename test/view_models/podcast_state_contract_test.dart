import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moqran/core/state/api_response.dart';
import 'package:moqran/data/models/channel_model.dart';
import 'package:moqran/data/models/podcast_model.dart';
import 'package:moqran/providers/app_providers.dart';
import 'package:moqran/view_models/channel_view_model.dart';
import 'package:moqran/view_models/podcast_view_model.dart';
import 'package:moqran/views/player_screen.dart';

import '../support/fakes.dart';

void main() {
  test('podcast search session provider exposes typed episode state', () async {
    final repository = FakePodcastRepository()
      ..searchResults = [samplePodcast('typed-episode')];
    final container = ProviderContainer(
      overrides: [podcastRepositoryProvider.overrideWithValue(repository)],
    );
    final sessionKey = Object();
    container.listen(
      podcastSearchSessionProvider(sessionKey),
      (_, __) {},
    );
    addTearDown(container.dispose);

    final ApiResponse<List<PodcastModel>> initial =
        container.read(podcastSearchSessionProvider(sessionKey));
    expect(initial.status, Status.completed);
    expect(initial.data, isEmpty);

    await container
        .read(podcastSearchSessionProvider(sessionKey).notifier)
        .search('typed');

    final ApiResponse<List<PodcastModel>> state =
        container.read(podcastSearchSessionProvider(sessionKey));
    expect(state.status, Status.completed);
    expect(state.data, isA<List<PodcastModel>>());
    expect(state.data?.single.trackId, 'typed-episode');
  });

  test('channel search session provider exposes typed channel state', () {
    final container = ProviderContainer(
      overrides: [
        channelRepositoryProvider.overrideWithValue(FakeChannelRepository()),
        channelLocalDataSourceProvider.overrideWithValue(
          FakeChannelLocalDataSource(),
        ),
      ],
    );
    final sessionKey = Object();
    container.listen(
      channelSearchSessionProvider(sessionKey),
      (_, __) {},
    );
    addTearDown(container.dispose);

    final ApiResponse<List<ChannelModel>> state =
        container.read(channelSearchSessionProvider(sessionKey));
    expect(state.status, Status.completed);
    expect(state.data, isA<List<ChannelModel>>());
    expect(state.data, isEmpty);
  });

  test('current podcast provider stores a nullable PodcastModel', () {
    final container = ProviderContainer();
    addTearDown(container.dispose);

    final PodcastModel? initial = container.read(currentPodcastProvider);
    expect(initial, isNull);

    final episode = samplePodcast('current-episode');
    container.read(currentPodcastProvider.notifier).state = episode;
    final PodcastModel? current = container.read(currentPodcastProvider);
    expect(current, same(episode));

    container.read(currentPodcastProvider.notifier).state = null;
    expect(container.read(currentPodcastProvider), isNull);
  });

  test('PlayerScreen exposes the typed PodcastModel contract', () {
    final episode = samplePodcast('player-episode');
    final PlayerScreen screen = PlayerScreen(podcast: episode);

    expect(screen.podcast, same(episode));
  });
}
