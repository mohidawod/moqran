import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moqran/data/models/channel_episodes.dart';
import 'package:moqran/providers/app_providers.dart';
import 'package:moqran/view_models/channel_episodes_view_model.dart';

import '../support/fakes.dart';

ChannelEpisodesResult _result(
  String trackId, {
  ChannelEpisodesResultSource source = ChannelEpisodesResultSource.remote,
  bool cacheReadFailed = false,
  bool cacheWriteFailed = false,
}) {
  return ChannelEpisodesResult(
    episodes: [samplePodcast(trackId)],
    source: source,
    cacheReadFailed: cacheReadFailed,
    cacheWriteFailed: cacheWriteFailed,
  );
}

ChannelEpisodesException _failure(ChannelEpisodesFailureKind kind) {
  return ChannelEpisodesException(kind, 'test failure');
}

class _ControllerHarness {
  _ControllerHarness({
    Future<ChannelEpisodesResult> Function(String, bool)? onGetChannelEpisodes,
  }) {
    repository.onGetChannelEpisodes = onGetChannelEpisodes;
    container = ProviderContainer(
      overrides: [channelRepositoryProvider.overrideWithValue(repository)],
    );
    subscription = container.listen(
      channelEpisodesProvider('1200361736'),
      (_, __) {},
    );
  }

  final FakeChannelRepository repository = FakeChannelRepository();
  late final ProviderContainer container;
  late final ProviderSubscription<AsyncValue<ChannelEpisodesState>>
  subscription;

  ChannelEpisodesController get controller =>
      container.read(channelEpisodesProvider('1200361736').notifier);

  AsyncValue<ChannelEpisodesState> get state =>
      container.read(channelEpisodesProvider('1200361736'));

  Future<void> dispose() async {
    subscription.close();
    container.dispose();
  }
}

void main() {
  test(
    'starts loading, exposes data, and propagates repository flags',
    () async {
      final gate = Completer<ChannelEpisodesResult>();
      final harness = _ControllerHarness(
        onGetChannelEpisodes: (_, __) => gate.future,
      );
      addTearDown(harness.dispose);

      final controller = harness.controller;
      expect(harness.state.isLoading, isTrue);

      gate.complete(
        _result(
          'episode-1',
          source: ChannelEpisodesResultSource.freshCache,
          cacheReadFailed: true,
          cacheWriteFailed: true,
        ),
      );
      await controller.ready;
      await harness.container.pump();

      final state = harness.state.requireValue;
      expect(state.episodes.single.trackId, 'episode-1');
      expect(state.source, ChannelEpisodesResultSource.freshCache);
      expect(state.isStale, isFalse);
      expect(state.cacheReadFailed, isTrue);
      expect(state.cacheWriteFailed, isTrue);
      expect(harness.repository.episodeForceRefreshRequests, [false]);
    },
  );

  test(
    'maps repository failure to AsyncError and retry forces refresh',
    () async {
      var calls = 0;
      final harness = _ControllerHarness(
        onGetChannelEpisodes: (_, forceRefresh) async {
          calls++;
          if (calls == 1) {
            throw _failure(ChannelEpisodesFailureKind.rssLanguageUnverified);
          }
          return _result('recovered');
        },
      );
      addTearDown(harness.dispose);

      final controller = harness.controller;
      await controller.ready;
      await harness.container.pump();
      expect(harness.state.hasError, isTrue);
      expect(
        (harness.state.error as ChannelEpisodesException).kind,
        ChannelEpisodesFailureKind.rssLanguageUnverified,
      );

      await controller.retry();
      await harness.container.pump();

      expect(harness.state.requireValue.episodes.single.trackId, 'recovered');
      expect(harness.repository.episodeForceRefreshRequests, [false, true]);
      expect(calls, 2);
    },
  );

  test(
    'same-ID concurrent load requests return the same in-flight future',
    () async {
      final harness = _ControllerHarness();
      addTearDown(harness.dispose);
      harness.repository.onGetChannelEpisodes = (_, __) async =>
          _result('initial');
      final controller = harness.controller;
      await controller.ready;
      await harness.container.pump();

      final gate = Completer<ChannelEpisodesResult>();
      harness.repository.onGetChannelEpisodes = (_, __) => gate.future;
      final first = controller.load();
      final second = controller.load();

      expect(identical(first, second), isTrue);
      expect(harness.state.isLoading, isTrue);
      expect(harness.repository.getChannelEpisodesCalls, 2);
      expect(
        identical(
          harness.container.read(
            channelEpisodesProvider('1200361736').notifier,
          ),
          controller,
        ),
        isTrue,
      );

      gate.complete(_result('refreshed'));
      await first;
      await harness.container.pump();
      expect(harness.state.requireValue.episodes.single.trackId, 'refreshed');
      expect(harness.repository.getChannelEpisodesCalls, 2);
    },
  );

  test(
    'forced retry supersedes an in-flight load and ignores its stale result',
    () async {
      final harness = _ControllerHarness();
      addTearDown(harness.dispose);
      harness.repository.onGetChannelEpisodes = (_, __) async =>
          _result('initial');
      final controller = harness.controller;
      await controller.ready;
      await harness.container.pump();

      final oldGate = Completer<ChannelEpisodesResult>();
      final newGate = Completer<ChannelEpisodesResult>();
      var extraCalls = 0;
      harness.repository.onGetChannelEpisodes = (_, __) {
        extraCalls++;
        return extraCalls == 1 ? oldGate.future : newGate.future;
      };

      final oldRequest = controller.load();
      final forcedRequest = controller.retry();
      expect(identical(oldRequest, forcedRequest), isFalse);
      expect(harness.repository.episodeForceRefreshRequests, [
        false,
        false,
        true,
      ]);

      newGate.complete(_result('new'));
      await forcedRequest;
      await harness.container.pump();
      expect(harness.state.requireValue.episodes.single.trackId, 'new');

      oldGate.complete(_result('stale'));
      await oldRequest;
      await harness.container.pump();
      expect(harness.state.requireValue.episodes.single.trackId, 'new');
    },
  );

  test(
    'two collectionIds have independent family state and completion order',
    () async {
      final harness = _ControllerHarness();
      addTearDown(harness.dispose);
      final firstGate = Completer<ChannelEpisodesResult>();
      final secondGate = Completer<ChannelEpisodesResult>();
      harness.repository.onGetChannelEpisodes = (id, __) {
        return id == '111' ? firstGate.future : secondGate.future;
      };
      final firstSubscription = harness.container.listen(
        channelEpisodesProvider('111'),
        (_, __) {},
      );
      final secondSubscription = harness.container.listen(
        channelEpisodesProvider('222'),
        (_, __) {},
      );
      addTearDown(firstSubscription.close);
      addTearDown(secondSubscription.close);
      final first = harness.container.read(
        channelEpisodesProvider('111').notifier,
      );
      final second = harness.container.read(
        channelEpisodesProvider('222').notifier,
      );

      firstGate.complete(_result('first'));
      await first.ready;
      await harness.container.pump();
      expect(
        harness.container
            .read(channelEpisodesProvider('111'))
            .requireValue
            .episodes
            .single
            .trackId,
        'first',
      );
      expect(
        harness.container.read(channelEpisodesProvider('222')).isLoading,
        isTrue,
      );

      secondGate.complete(_result('second'));
      await second.ready;
      await harness.container.pump();
      expect(
        harness.container
            .read(channelEpisodesProvider('222'))
            .requireValue
            .episodes
            .single
            .trackId,
        'second',
      );
    },
  );

  test(
    'autoDispose releases the keyed controller when the last listener leaves',
    () async {
      final repository = FakeChannelRepository();
      repository.onGetChannelEpisodes = (_, __) async => _result('episode');
      final container = ProviderContainer(
        overrides: [channelRepositoryProvider.overrideWithValue(repository)],
      );
      addTearDown(container.dispose);
      final subscription = container.listen(
        channelEpisodesProvider('1200361736'),
        (_, __) {},
      );
      final firstController = container.read(
        channelEpisodesProvider('1200361736').notifier,
      );
      await firstController.ready;
      await container.pump();
      expect(repository.getChannelEpisodesCalls, 1);

      subscription.close();
      await container.pump();
      final secondSubscription = container.listen(
        channelEpisodesProvider('1200361736'),
        (_, __) {},
      );
      addTearDown(secondSubscription.close);
      final secondController = container.read(
        channelEpisodesProvider('1200361736').notifier,
      );
      await secondController.ready;
      await container.pump();

      expect(identical(firstController, secondController), isFalse);
      expect(repository.getChannelEpisodesCalls, 2);
    },
  );

  test(
    'disposing while loading ignores a late repository completion',
    () async {
      final repository = FakeChannelRepository();
      final gate = Completer<ChannelEpisodesResult>();
      repository.onGetChannelEpisodes = (_, __) => gate.future;
      final container = ProviderContainer(
        overrides: [channelRepositoryProvider.overrideWithValue(repository)],
      );
      final subscription = container.listen(
        channelEpisodesProvider('1200361736'),
        (_, __) {},
      );
      final controller = container.read(
        channelEpisodesProvider('1200361736').notifier,
      );
      final initial = controller.ready;

      subscription.close();
      container.dispose();
      gate.complete(_result('late'));
      await initial;
      expect(controller.mounted, isFalse);
    },
  );
}
