import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moqran/core/state/api_response.dart';
import 'package:moqran/core/services/audio_player_service.dart';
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

  test('playback bridge exposes the same read-only listenable without a copy', () {
    final notifier = ValueNotifier<PlaybackSnapshot>(PlaybackSnapshot.idle());
    addTearDown(notifier.dispose);
    final container = ProviderContainer(
      overrides: [
        playbackStateListenableProvider.overrideWithValue(notifier),
      ],
    );
    addTearDown(container.dispose);

    final ValueListenable<PlaybackSnapshot> bridge = container.read(
      playbackStateListenableProvider,
    );
    expect(identical(bridge, notifier), isTrue);
    expect(bridge.value, same(notifier.value));
    expect(container.read(playbackStateListenableProvider), same(notifier));
  });

  test('PlayerScreen exposes the typed PodcastModel contract', () {
    final episode = samplePodcast('player-episode');
    final PlayerScreen screen = PlayerScreen(podcast: episode);

    expect(screen.podcast, same(episode));
  });
}
