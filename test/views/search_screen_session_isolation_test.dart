import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:just_audio/just_audio.dart';
import 'package:moqran/core/state/api_response.dart';
import 'package:moqran/core/services/audio_player_service.dart';
import 'package:moqran/data/models/channel_model.dart';
import 'package:moqran/data/models/podcast_model.dart';
import 'package:moqran/providers/app_providers.dart';
import 'package:moqran/view_models/channel_view_model.dart';
import 'package:moqran/view_models/podcast_view_model.dart';
import 'package:moqran/views/library_screen.dart';
import 'package:moqran/views/main_navigation_screen.dart';
import 'package:moqran/views/search_screen.dart';

import '../support/fakes.dart';

class _RecordingAudioPlayer implements AudioPlayer {
  @override
  Stream<PlayerState> get playerStateStream =>
      const Stream<PlayerState>.empty();

  @override
  Stream<Duration> get positionStream => const Stream<Duration>.empty();

  @override
  Duration? get duration => Duration.zero;

  @override
  Future<void> seek(final Duration? position, {int? index}) async {}

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeAudioPlayerService implements AudioPlayerService {
  final ValueNotifier<PlaybackSnapshot> playbackNotifier = ValueNotifier(
    PlaybackSnapshot.idle(),
  );
  final List<Completer<void>> playGates = [];
  final List<String?> playedTrackIds = [];
  int pauseCalls = 0;

  @override
  String? get currentTrackId => playbackNotifier.value.trackId;

  @override
  PlaybackSnapshot get playbackSnapshot => playbackNotifier.value;

  @override
  ValueListenable<PlaybackSnapshot> get playbackState => playbackNotifier;

  final _RecordingAudioPlayer _player = _RecordingAudioPlayer();

  @override
  AudioPlayer get player => _player;

  @override
  Future<void> playAudio(
    String url, {
    String? title,
    String? album,
    String? trackId,
    PodcastModel? podcast,
  }) async {
    playedTrackIds.add(trackId);
    if (playGates.isNotEmpty) {
      await playGates.removeAt(0).future;
    }
  }

  @override
  Future<void> savePositionNow() async {}

  @override
  Future<void> stopAudio() async {}

  @override
  Future<void> pauseAudio() async {
    pauseCalls++;
  }

  @override
  Future<void> resumeCurrentPlayback() async {}

  @override
  Future<void> seekCurrentPlayback(Duration position) async {}

  @override
  Future<void> replayCompletedTrack() async {}

  @override
  void dispose() {}
}

PlaybackSnapshot _committedSnapshot(
  PodcastModel podcast, {
  bool playing = true,
  bool completed = false,
  PlaybackError? error,
}) {
  return PlaybackSnapshot(
    trackId: podcast.trackId,
    podcast: podcast,
    processingState: completed
        ? ProcessingState.completed
        : ProcessingState.ready,
    playing: playing,
    position: Duration.zero,
    bufferedPosition: Duration.zero,
    duration: const Duration(minutes: 30),
    error: error,
  );
}

Finder _episodeActionIcon(String title, IconData icon) {
  final row = find.ancestor(
    of: find.text(title),
    matching: find.byType(InkWell),
  );
  return find.descendant(of: row, matching: find.byIcon(icon));
}

Future<_IsolationHarness> _pumpPlaybackSearch(
  WidgetTester tester,
  _FakeAudioPlayerService audio,
  List<PodcastModel> results,
) {
  return _pumpSearchRoot(
    tester,
    initialQuery: 'query',
    audioService: audio,
    onFetchPodcastResults: (_) async => results,
    onSearchChannels: (_) async => [],
  );
}

class _SearchSessionObserver extends ProviderObserver {
  final List<Object?> podcastKeys = [];
  final List<Object?> channelKeys = [];

  @override
  void didAddProvider(
    ProviderBase<Object?> provider,
    Object? value,
    ProviderContainer container,
  ) {
    if (provider.from == podcastSearchSessionProvider) {
      podcastKeys.add(provider.argument);
    } else if (provider.from == channelSearchSessionProvider) {
      channelKeys.add(provider.argument);
    }
  }
}

class _IsolationHarness {
  _IsolationHarness({
    required this.container,
    required this.podcasts,
    required this.channels,
    required this.channelLocal,
    required this.navigatorKey,
    required this.rootKey,
  });

  final ProviderContainer container;
  final FakePodcastRepository podcasts;
  final FakeChannelRepository channels;
  final FakeChannelLocalDataSource channelLocal;
  final GlobalKey<NavigatorState> navigatorKey;
  final Object rootKey;

  ApiResponse<List<PodcastModel>> podcastState(Object key) =>
      container.read(podcastSearchSessionProvider(key));

  ApiResponse<List<ChannelModel>> channelState(Object key) =>
      container.read(channelSearchSessionProvider(key));
}

Future<_IsolationHarness> _pumpSearchRoot(
  WidgetTester tester, {
  String initialQuery = '',
  Future<List<PodcastModel>> Function(String query)? onFetchPodcastResults,
  Future<List<ChannelModel>> Function(String query)? onSearchChannels,
  bool injectSessionKey = true,
  ProviderObserver? observer,
  AudioPlayerService? audioService,
}) async {
  final podcasts = FakePodcastRepository()
    ..onFetchPodcastResults =
        onFetchPodcastResults ??
        (query) async => [
          samplePodcast('episode-$query', name: 'Episode $query'),
        ];
  final channels = FakeChannelRepository()
    ..onSearch =
        onSearchChannels ??
        (query) async => [
          sampleChannel('channel-$query', name: 'Channel $query'),
        ];
  final channelLocal = FakeChannelLocalDataSource();
  final navigatorKey = GlobalKey<NavigatorState>();
  final rootKey = Object();
  final container = ProviderContainer(
    observers: [if (observer != null) observer],
    overrides: [
      podcastRepositoryProvider.overrideWithValue(podcasts),
      channelRepositoryProvider.overrideWithValue(channels),
      channelLocalDataSourceProvider.overrideWithValue(channelLocal),
      audioPlayerServiceProvider.overrideWithValue(
        audioService ?? _FakeAudioPlayerService(),
      ),
      hiveServiceProvider.overrideWithValue(FakeHiveService()),
    ],
  );
  addTearDown(container.dispose);

  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: MaterialApp(
        navigatorKey: navigatorKey,
        home: SearchScreen(
          initialQuery: initialQuery,
          searchSessionKey: injectSessionKey ? rootKey : null,
        ),
      ),
    ),
  );
  return _IsolationHarness(
    container: container,
    podcasts: podcasts,
    channels: channels,
    channelLocal: channelLocal,
    navigatorKey: navigatorKey,
    rootKey: rootKey,
  );
}

Future<void> _pushSearch(
  WidgetTester tester,
  _IsolationHarness harness, {
  Object? sessionKey,
  required String initialQuery,
}) async {
  harness.navigatorKey.currentState!.push(
    MaterialPageRoute<void>(
      builder: (_) => SearchScreen(
        initialQuery: initialQuery,
        searchSessionKey: sessionKey,
      ),
    ),
  );
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 400));
}

Future<void> _popSearch(WidgetTester tester, _IsolationHarness harness) async {
  harness.navigatorKey.currentState!.pop();
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 500));
  await tester.pump();
  await tester.pump();
}

class _MainNavigationHarness {
  _MainNavigationHarness({
    required this.container,
    required this.podcasts,
    required this.channels,
    required this.observer,
  });

  final ProviderContainer container;
  final FakePodcastRepository podcasts;
  final FakeChannelRepository channels;
  final _SearchSessionObserver observer;

  Object get podcastKey => observer.podcastKeys.single!;
  Object get channelKey => observer.channelKeys.single!;

  ApiResponse<List<PodcastModel>> get podcastState =>
      container.read(podcastSearchSessionProvider(podcastKey));

  ApiResponse<List<ChannelModel>> get channelState =>
      container.read(channelSearchSessionProvider(channelKey));
}

Future<_MainNavigationHarness> _pumpMainNavigation(WidgetTester tester) async {
  final podcasts = FakePodcastRepository()
    ..onFetchPodcastResults = (query) async => [
      samplePodcast('episode-$query', name: 'Episode $query'),
    ];
  final channels = FakeChannelRepository()
    ..onSearch = (query) async => [
      sampleChannel('channel-$query', name: 'Channel $query'),
    ];
  final observer = _SearchSessionObserver();
  final network = FakeNetworkService();
  final container = ProviderContainer(
    observers: [observer],
    overrides: [
      podcastRepositoryProvider.overrideWithValue(podcasts),
      networkServiceProvider.overrideWithValue(network),
      channelRepositoryProvider.overrideWithValue(channels),
      channelLocalDataSourceProvider.overrideWithValue(
        FakeChannelLocalDataSource(),
      ),
      audioPlayerServiceProvider.overrideWithValue(_FakeAudioPlayerService()),
      hiveServiceProvider.overrideWithValue(FakeHiveService()),
    ],
  );
  addTearDown(container.dispose);
  addTearDown(network.dispose);

  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: const MaterialApp(home: MainNavigationScreen()),
    ),
  );
  await tester.pumpAndSettle();
  return _MainNavigationHarness(
    container: container,
    podcasts: podcasts,
    channels: channels,
    observer: observer,
  );
}

void main() {
  test(
    'auto-dispose removes only the closed session and recreates it empty',
    () async {
      final podcasts = FakePodcastRepository()
        ..onFetchPodcastResults = (query) async => [
          samplePodcast('$query-episode', name: 'Episode $query'),
        ];
      final channels = FakeChannelRepository()
        ..onSearch = (query) async => [
          sampleChannel('$query-channel', name: 'Channel $query'),
        ];
      final container = ProviderContainer(
        overrides: [
          podcastRepositoryProvider.overrideWithValue(podcasts),
          channelRepositoryProvider.overrideWithValue(channels),
          channelLocalDataSourceProvider.overrideWithValue(
            FakeChannelLocalDataSource(),
          ),
        ],
      );
      addTearDown(container.dispose);

      final keyA = Object();
      final keyB = Object();
      final podcastSubA = container.listen(
        podcastSearchSessionProvider(keyA),
        (_, __) {},
      );
      final channelSubA = container.listen(
        channelSearchSessionProvider(keyA),
        (_, __) {},
      );
      final podcastSubB = container.listen(
        podcastSearchSessionProvider(keyB),
        (_, __) {},
      );
      final channelSubB = container.listen(
        channelSearchSessionProvider(keyB),
        (_, __) {},
      );
      final podcastA = container.read(
        podcastSearchSessionProvider(keyA).notifier,
      );
      final channelA = container.read(
        channelSearchSessionProvider(keyA).notifier,
      );
      final podcastB = container.read(
        podcastSearchSessionProvider(keyB).notifier,
      );
      final channelB = container.read(
        channelSearchSessionProvider(keyB).notifier,
      );

      expect(identical(podcastA, podcastB), isFalse);
      expect(identical(channelA, channelB), isFalse);
      await podcastA.search('alpha');
      await channelA.searchChannels('alpha');
      await podcastB.search('beta');
      await channelB.searchChannels('beta');

      final repositoryBefore = container.read(podcastRepositoryProvider);
      final channelRepositoryBefore = container.read(channelRepositoryProvider);
      podcastSubA.close();
      channelSubA.close();
      await container.pump();

      expect(podcastA.mounted, isFalse);
      expect(channelA.mounted, isFalse);
      expect(podcastB.mounted, isTrue);
      expect(channelB.mounted, isTrue);
      expect(
        container.read(podcastSearchSessionProvider(keyB)).data?.single.trackId,
        'beta-episode',
      );
      expect(
        container
            .read(channelSearchSessionProvider(keyB))
            .data
            ?.single
            .collectionId,
        'beta-channel',
      );
      expect(
        identical(container.read(podcastRepositoryProvider), repositoryBefore),
        isTrue,
      );
      expect(
        identical(
          container.read(channelRepositoryProvider),
          channelRepositoryBefore,
        ),
        isTrue,
      );

      final freshPodcast = container.read(
        podcastSearchSessionProvider(keyA).notifier,
      );
      final freshChannel = container.read(
        channelSearchSessionProvider(keyA).notifier,
      );
      expect(identical(freshPodcast, podcastA), isFalse);
      expect(identical(freshChannel, channelA), isFalse);
      expect(container.read(podcastSearchSessionProvider(keyA)).data, isEmpty);
      expect(container.read(channelSearchSessionProvider(keyA)).data, isEmpty);
      expect(podcastSubB, isNotNull);
      expect(channelSubB, isNotNull);
    },
  );

  testWidgets('mounted screens keep independent episode and channel results', (
    tester,
  ) async {
    final harness = await _pumpSearchRoot(tester, initialQuery: 'alpha');
    await tester.pumpAndSettle();
    final keyB = Object();
    await _pushSearch(tester, harness, sessionKey: keyB, initialQuery: 'beta');
    await tester.pumpAndSettle();

    expect(harness.podcasts.searchQueries, ['alpha', 'beta']);
    expect(harness.channels.searchQueries, ['alpha', 'beta']);
    expect(
      harness.podcastState(harness.rootKey).data?.single.trackName,
      'Episode alpha',
    );
    expect(harness.podcastState(keyB).data?.single.trackName, 'Episode beta');
    expect(
      harness.channelState(harness.rootKey).data?.single.collectionName,
      'Channel alpha',
    );
    expect(
      harness.channelState(keyB).data?.single.collectionName,
      'Channel beta',
    );
    expect(find.text('Episode beta'), findsOneWidget);

    await _popSearch(tester, harness);
    expect(
      harness.podcastState(harness.rootKey).data?.single.trackName,
      'Episode alpha',
    );
    expect(
      harness.channelState(harness.rootKey).data?.single.collectionName,
      'Channel alpha',
    );
    expect(find.text('Episode alpha'), findsOneWidget);
    expect(find.text('Episode beta'), findsNothing);
  });

  testWidgets('searching and clearing one screen leave the other unchanged', (
    tester,
  ) async {
    final harness = await _pumpSearchRoot(tester, initialQuery: 'alpha');
    await tester.pumpAndSettle();
    final keyB = Object();
    await _pushSearch(tester, harness, sessionKey: keyB, initialQuery: 'beta');
    await tester.pumpAndSettle();

    final rootPodcastBefore = harness.podcastState(harness.rootKey);
    final rootChannelBefore = harness.channelState(harness.rootKey);
    await tester.enterText(find.byType(TextField), 'gamma');
    await tester.pump(const Duration(milliseconds: 500));
    await tester.pumpAndSettle();
    expect(harness.podcasts.searchQueries, ['alpha', 'beta', 'gamma']);
    expect(harness.podcastState(keyB).data?.single.trackName, 'Episode gamma');
    expect(
      harness.channelState(keyB).data?.single.collectionName,
      'Channel gamma',
    );
    expect(
      harness.podcastState(harness.rootKey).data,
      same(rootPodcastBefore.data),
    );
    expect(
      harness.channelState(harness.rootKey).data,
      same(rootChannelBefore.data),
    );

    await tester.tap(find.byIcon(Icons.close));
    await tester.pumpAndSettle();
    expect(harness.podcastState(keyB).status, Status.completed);
    expect(harness.podcastState(keyB).data, isEmpty);
    expect(harness.channelState(keyB).status, Status.completed);
    expect(harness.channelState(keyB).data, isEmpty);
    expect(
      harness.podcastState(harness.rootKey).data?.single.trackName,
      'Episode alpha',
    );
    expect(
      harness.channelState(harness.rootKey).data?.single.collectionName,
      'Channel alpha',
    );

    await _popSearch(tester, harness);
    final field = tester.widget<TextField>(find.byType(TextField));
    expect(field.controller?.text, 'alpha');
    expect(find.text('Episode alpha'), findsOneWidget);
  });

  testWidgets('popping a pending session ignores its late responses', (
    tester,
  ) async {
    final latePodcasts = Completer<List<PodcastModel>>();
    final lateChannels = Completer<List<ChannelModel>>();
    final harness = await _pumpSearchRoot(
      tester,
      initialQuery: 'alpha',
      onFetchPodcastResults: (query) {
        if (query == 'beta') return latePodcasts.future;
        return Future.value([
          samplePodcast('episode-$query', name: 'Episode $query'),
        ]);
      },
      onSearchChannels: (query) {
        if (query == 'beta') return lateChannels.future;
        return Future.value([
          sampleChannel('channel-$query', name: 'Channel $query'),
        ]);
      },
    );
    await tester.pumpAndSettle();
    final keyB = Object();
    await _pushSearch(tester, harness, sessionKey: keyB, initialQuery: 'beta');
    await tester.pump();

    final rootPodcastNotifier = harness.container.read(
      podcastSearchSessionProvider(harness.rootKey).notifier,
    );
    final rootChannelNotifier = harness.container.read(
      channelSearchSessionProvider(harness.rootKey).notifier,
    );
    final topPodcastNotifier = harness.container.read(
      podcastSearchSessionProvider(keyB).notifier,
    );
    final topChannelNotifier = harness.container.read(
      channelSearchSessionProvider(keyB).notifier,
    );
    expect(topPodcastNotifier.mounted, isTrue);
    expect(topChannelNotifier.mounted, isTrue);

    await _popSearch(tester, harness);
    expect(topPodcastNotifier.mounted, isFalse);
    expect(topChannelNotifier.mounted, isFalse);
    expect(rootPodcastNotifier.mounted, isTrue);
    expect(rootChannelNotifier.mounted, isTrue);
    expect(
      harness.podcastState(harness.rootKey).data?.single.trackName,
      'Episode alpha',
    );
    expect(
      harness.channelState(harness.rootKey).data?.single.collectionName,
      'Channel alpha',
    );

    latePodcasts.complete([samplePodcast('late-podcast')]);
    lateChannels.complete([sampleChannel('late-channel')]);
    await tester.pump();
    await tester.pump();

    expect(tester.takeException(), isNull);
    expect(
      harness.podcastState(harness.rootKey).data?.single.trackName,
      'Episode alpha',
    );
    expect(
      harness.channelState(harness.rootKey).data?.single.collectionName,
      'Channel alpha',
    );
    expect(find.text('Episode alpha'), findsOneWidget);
  });

  testWidgets('identical initial queries keep independent session results', (
    tester,
  ) async {
    final podcastRequests = <Completer<List<PodcastModel>>>[];
    final channelRequests = <Completer<List<ChannelModel>>>[];
    final harness = await _pumpSearchRoot(
      tester,
      initialQuery: 'same',
      onFetchPodcastResults: (_) {
        final pending = Completer<List<PodcastModel>>();
        podcastRequests.add(pending);
        return pending.future;
      },
      onSearchChannels: (_) {
        final pending = Completer<List<ChannelModel>>();
        channelRequests.add(pending);
        return pending.future;
      },
    );
    expect(podcastRequests, hasLength(1));
    expect(channelRequests, hasLength(1));
    final keyB = Object();
    await _pushSearch(tester, harness, sessionKey: keyB, initialQuery: 'same');
    expect(podcastRequests, hasLength(2));
    expect(channelRequests, hasLength(2));
    expect(harness.podcasts.searchQueries, ['same', 'same']);
    expect(harness.channels.searchQueries, ['same', 'same']);

    podcastRequests[0].complete([samplePodcast('root-episode')]);
    await tester.pump();
    expect(
      harness.podcastState(harness.rootKey).data?.single.trackId,
      'root-episode',
    );
    expect(harness.podcastState(keyB).status, Status.loading);

    podcastRequests[1].complete([samplePodcast('pushed-episode')]);
    channelRequests[0].complete([sampleChannel('root-channel')]);
    channelRequests[1].complete([sampleChannel('pushed-channel')]);
    await tester.pumpAndSettle();

    expect(
      harness.podcastState(harness.rootKey).data?.single.trackId,
      'root-episode',
    );
    expect(harness.podcastState(keyB).data?.single.trackId, 'pushed-episode');
    expect(
      harness.channelState(harness.rootKey).data?.single.collectionId,
      'root-channel',
    );
    expect(
      harness.channelState(keyB).data?.single.collectionId,
      'pushed-channel',
    );
  });

  testWidgets('two pushed sessions and the persistent tab remain isolated', (
    tester,
  ) async {
    final harness = await _pumpSearchRoot(tester, initialQuery: 'root');
    await tester.pumpAndSettle();
    final keyB = Object();
    final keyC = Object();
    await _pushSearch(tester, harness, sessionKey: keyB, initialQuery: 'beta');
    await tester.pumpAndSettle();
    await _pushSearch(tester, harness, sessionKey: keyC, initialQuery: 'gamma');
    await tester.pumpAndSettle();

    for (final (key, expected) in [
      (harness.rootKey, 'root'),
      (keyB, 'beta'),
      (keyC, 'gamma'),
    ]) {
      expect(
        harness.podcastState(key).data?.single.trackName,
        'Episode $expected',
      );
      expect(
        harness.channelState(key).data?.single.collectionName,
        'Channel $expected',
      );
    }
    final rootPodcastNotifier = harness.container.read(
      podcastSearchSessionProvider(harness.rootKey).notifier,
    );
    final rootChannelNotifier = harness.container.read(
      channelSearchSessionProvider(harness.rootKey).notifier,
    );
    final bPodcastNotifier = harness.container.read(
      podcastSearchSessionProvider(keyB).notifier,
    );
    final bChannelNotifier = harness.container.read(
      channelSearchSessionProvider(keyB).notifier,
    );
    final cPodcastNotifier = harness.container.read(
      podcastSearchSessionProvider(keyC).notifier,
    );
    final cChannelNotifier = harness.container.read(
      channelSearchSessionProvider(keyC).notifier,
    );

    await _popSearch(tester, harness);
    expect(cPodcastNotifier.mounted, isFalse);
    expect(cChannelNotifier.mounted, isFalse);
    expect(bPodcastNotifier.mounted, isTrue);
    expect(bChannelNotifier.mounted, isTrue);
    expect(rootPodcastNotifier.mounted, isTrue);
    expect(rootChannelNotifier.mounted, isTrue);
    expect(harness.podcastState(keyB).data?.single.trackName, 'Episode beta');
    expect(
      harness.channelState(keyB).data?.single.collectionName,
      'Channel beta',
    );

    await _popSearch(tester, harness);
    expect(bPodcastNotifier.mounted, isFalse);
    expect(bChannelNotifier.mounted, isFalse);
    expect(rootPodcastNotifier.mounted, isTrue);
    expect(rootChannelNotifier.mounted, isTrue);
    expect(
      harness.podcastState(harness.rootKey).data?.single.trackName,
      'Episode root',
    );
    expect(find.text('Episode root'), findsOneWidget);
  });

  testWidgets('switching tabs neither adds requests nor resets search state', (
    tester,
  ) async {
    final harness = await _pumpSearchRoot(tester, initialQuery: 'alpha');
    await tester.pumpAndSettle();
    expect(harness.podcasts.searchQueries, ['alpha']);
    expect(harness.channels.searchQueries, ['alpha']);
    final episodeData = harness.podcastState(harness.rootKey).data;
    final channelData = harness.channelState(harness.rootKey).data;

    await tester.tap(find.text('القنوات'));
    await tester.pumpAndSettle();
    expect(find.text('Channel alpha'), findsOneWidget);
    expect(harness.podcasts.searchQueries, ['alpha']);
    expect(harness.channels.searchQueries, ['alpha']);
    expect(harness.podcastState(harness.rootKey).data, same(episodeData));
    expect(harness.channelState(harness.rootKey).data, same(channelData));

    await tester.tap(find.text('الحلقات'));
    await tester.pumpAndSettle();
    expect(find.text('Episode alpha'), findsOneWidget);
    expect(harness.podcasts.searchQueries, ['alpha']);
    expect(harness.channels.searchQueries, ['alpha']);
  });

  testWidgets('search sessions do not write to legacy global providers', (
    tester,
  ) async {
    final harness = await _pumpSearchRoot(tester, initialQuery: 'alpha');
    await tester.pumpAndSettle();

    expect(
      harness.podcastState(harness.rootKey).data?.single.trackName,
      'Episode alpha',
    );
    expect(
      harness.channelState(harness.rootKey).data?.single.collectionName,
      'Channel alpha',
    );
    expect(
      harness.container.read(podcastViewModelProvider).status,
      Status.completed,
    );
    expect(harness.container.read(podcastViewModelProvider).data, isEmpty);
    expect(
      harness.container.read(channelViewModelProvider).status,
      Status.completed,
    );
    expect(harness.container.read(channelViewModelProvider).data, isEmpty);
  });

  testWidgets('LibraryScreen still reads global subscribed channels', (
    tester,
  ) async {
    final subscribed = sampleChannel(
      'subscribed-channel',
      name: 'Subscribed Channel',
    );
    final repository = FakeChannelRepository()
      ..subscribedChannelData[subscribed.collectionId] = subscribed;
    final container = ProviderContainer(
      overrides: [
        channelRepositoryProvider.overrideWithValue(repository),
        hiveServiceProvider.overrideWithValue(FakeHiveService()),
      ],
    );
    addTearDown(container.dispose);

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const MaterialApp(home: LibraryScreen()),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('القنوات'));
    await tester.pumpAndSettle();

    expect(find.text('Subscribed Channel'), findsOneWidget);
  });

  testWidgets(
    'default session keys isolate identical searches and survive rebuilds',
    (tester) async {
      final podcastRequests = <Completer<List<PodcastModel>>>[];
      final channelRequests = <Completer<List<ChannelModel>>>[];
      final observer = _SearchSessionObserver();
      final harness = await _pumpSearchRoot(
        tester,
        initialQuery: 'same',
        onFetchPodcastResults: (_) {
          final pending = Completer<List<PodcastModel>>();
          podcastRequests.add(pending);
          return pending.future;
        },
        onSearchChannels: (_) {
          final pending = Completer<List<ChannelModel>>();
          channelRequests.add(pending);
          return pending.future;
        },
        injectSessionKey: false,
        observer: observer,
      );

      expect(podcastRequests, hasLength(1));
      expect(channelRequests, hasLength(1));
      expect(observer.podcastKeys, hasLength(1));
      expect(observer.channelKeys, hasLength(1));

      await _pushSearch(tester, harness, initialQuery: 'same');
      expect(podcastRequests, hasLength(2));
      expect(channelRequests, hasLength(2));
      expect(harness.podcasts.searchQueries, ['same', 'same']);
      expect(harness.channels.searchQueries, ['same', 'same']);
      expect(observer.podcastKeys, hasLength(2));
      expect(observer.channelKeys, hasLength(2));
      expect(
        identical(observer.podcastKeys[0], observer.podcastKeys[1]),
        isFalse,
      );
      expect(observer.channelKeys, unorderedEquals(observer.podcastKeys));

      final rootPodcastKey = observer.podcastKeys[0]!;
      final pushedPodcastKey = observer.podcastKeys[1]!;
      final rootChannelKey = observer.channelKeys[0]!;
      final pushedChannelKey = observer.channelKeys[1]!;
      final rootPodcastNotifier = harness.container.read(
        podcastSearchSessionProvider(rootPodcastKey).notifier,
      );
      final pushedPodcastNotifier = harness.container.read(
        podcastSearchSessionProvider(pushedPodcastKey).notifier,
      );
      final rootChannelNotifier = harness.container.read(
        channelSearchSessionProvider(rootChannelKey).notifier,
      );
      final pushedChannelNotifier = harness.container.read(
        channelSearchSessionProvider(pushedChannelKey).notifier,
      );

      podcastRequests[0].complete([
        samplePodcast('root-episode', name: 'Root episode'),
      ]);
      channelRequests[0].complete([
        sampleChannel('root-channel', name: 'Root channel'),
      ]);
      await tester.pump();
      await tester.pump();
      expect(
        harness.podcastState(rootPodcastKey).data?.single.trackName,
        'Root episode',
      );
      expect(harness.podcastState(pushedPodcastKey).status, Status.loading);

      podcastRequests[1].complete([
        samplePodcast('pushed-episode', name: 'Pushed episode'),
      ]);
      channelRequests[1].complete([
        sampleChannel('pushed-channel', name: 'Pushed channel'),
      ]);
      await tester.pumpAndSettle();
      expect(
        harness.podcastState(pushedPodcastKey).data?.single.trackName,
        'Pushed episode',
      );
      expect(
        harness.channelState(rootChannelKey).data?.single.collectionName,
        'Root channel',
      );
      expect(
        harness.channelState(pushedChannelKey).data?.single.collectionName,
        'Pushed channel',
      );
      expect(find.text('Pushed episode'), findsOneWidget);

      final searchElements = find
          .byType(SearchScreen, skipOffstage: false)
          .evaluate()
          .toList();
      expect(searchElements, hasLength(2));
      for (final element in searchElements) {
        element.markNeedsBuild();
      }
      await tester.pump();
      await tester.pump();

      expect(harness.podcasts.searchQueries, ['same', 'same']);
      expect(harness.channels.searchQueries, ['same', 'same']);
      expect(
        identical(
          harness.container.read(
            podcastSearchSessionProvider(rootPodcastKey).notifier,
          ),
          rootPodcastNotifier,
        ),
        isTrue,
      );
      expect(
        identical(
          harness.container.read(
            podcastSearchSessionProvider(pushedPodcastKey).notifier,
          ),
          pushedPodcastNotifier,
        ),
        isTrue,
      );
      expect(
        identical(
          harness.container.read(
            channelSearchSessionProvider(rootChannelKey).notifier,
          ),
          rootChannelNotifier,
        ),
        isTrue,
      );
      expect(
        identical(
          harness.container.read(
            channelSearchSessionProvider(pushedChannelKey).notifier,
          ),
          pushedChannelNotifier,
        ),
        isTrue,
      );
      expect(
        harness.podcastState(pushedPodcastKey).data?.single.trackName,
        'Pushed episode',
      );

      await tester.tap(find.text('القنوات'));
      await tester.pumpAndSettle();
      expect(find.text('Pushed channel'), findsOneWidget);

      await _popSearch(tester, harness);
      expect(
        tester.widget<TextField>(find.byType(TextField)).controller?.text,
        'same',
      );
      expect(find.text('Root episode'), findsOneWidget);

      await tester.tap(find.text('القنوات'));
      await tester.pumpAndSettle();
      expect(find.text('Root channel'), findsOneWidget);
    },
  );

  testWidgets(
    'real MainNavigationScreen keeps its search session across tabs',
    (tester) async {
      final harness = await _pumpMainNavigation(tester);
      expect(harness.observer.podcastKeys, hasLength(1));
      expect(harness.observer.channelKeys, hasLength(1));
      expect(identical(harness.podcastKey, harness.channelKey), isTrue);
      final podcastNotifier = harness.container.read(
        podcastSearchSessionProvider(harness.podcastKey).notifier,
      );
      final channelNotifier = harness.container.read(
        channelSearchSessionProvider(harness.channelKey).notifier,
      );
      final searchState = tester.state(
        find.byType(SearchScreen, skipOffstage: false),
      );
      expect(searchState.mounted, isTrue);

      await tester.tap(find.text('البحث'));
      await tester.pumpAndSettle();
      expect(
        tester.state(find.byType(SearchScreen, skipOffstage: false)),
        same(searchState),
      );
      expect(
        identical(
          harness.container.read(
            podcastSearchSessionProvider(harness.podcastKey).notifier,
          ),
          podcastNotifier,
        ),
        isTrue,
      );
      expect(
        identical(
          harness.container.read(
            channelSearchSessionProvider(harness.channelKey).notifier,
          ),
          channelNotifier,
        ),
        isTrue,
      );

      await tester.enterText(find.byType(TextField), 'persist');
      await tester.pump(const Duration(milliseconds: 500));
      await tester.pumpAndSettle();
      expect(harness.podcasts.searchQueries, ['persist']);
      expect(harness.channels.searchQueries, ['persist']);
      final podcastData = harness.podcastState.data;
      final channelData = harness.channelState.data;
      expect(podcastData?.single.trackName, 'Episode persist');
      expect(channelData?.single.collectionName, 'Channel persist');
      expect(find.text('Episode persist'), findsOneWidget);

      for (final tabLabel in ['الرئيسية', 'المكتبة']) {
        await tester.tap(find.text(tabLabel));
        await tester.pumpAndSettle();
        expect(
          tester.state(find.byType(SearchScreen, skipOffstage: false)),
          same(searchState),
        );
        expect(
          identical(
            harness.container.read(
              podcastSearchSessionProvider(harness.podcastKey).notifier,
            ),
            podcastNotifier,
          ),
          isTrue,
        );
        expect(
          identical(
            harness.container.read(
              channelSearchSessionProvider(harness.channelKey).notifier,
            ),
            channelNotifier,
          ),
          isTrue,
        );
        expect(podcastNotifier.mounted, isTrue);
        expect(channelNotifier.mounted, isTrue);
        expect(harness.podcasts.searchQueries, ['persist']);
        expect(harness.channels.searchQueries, ['persist']);
        expect(harness.podcastState.data, same(podcastData));
        expect(harness.channelState.data, same(channelData));
        expect(harness.observer.podcastKeys, hasLength(1));
        expect(harness.observer.channelKeys, hasLength(1));
      }

      await tester.tap(find.text('البحث'));
      await tester.pumpAndSettle();
      expect(
        tester.state(find.byType(SearchScreen, skipOffstage: false)),
        same(searchState),
      );
      expect(podcastNotifier.mounted, isTrue);
      expect(channelNotifier.mounted, isTrue);
      expect(
        identical(
          harness.container.read(
            podcastSearchSessionProvider(harness.podcastKey).notifier,
          ),
          podcastNotifier,
        ),
        isTrue,
      );
      expect(
        identical(
          harness.container.read(
            channelSearchSessionProvider(harness.channelKey).notifier,
          ),
          channelNotifier,
        ),
        isTrue,
      );
      expect(harness.podcasts.searchQueries, ['persist']);
      expect(harness.channels.searchQueries, ['persist']);
      expect(harness.podcastState.data, same(podcastData));
      expect(harness.channelState.data, same(channelData));
      expect(
        tester.widget<TextField>(find.byType(TextField)).controller?.text,
        'persist',
      );
      expect(find.text('Episode persist'), findsOneWidget);
    },
  );

  testWidgets(
    'Search reads committed playback identity from the snapshot bridge',
    (tester) async {
      final a = samplePodcast('episode-A', name: 'Episode A');
      final b = samplePodcast('episode-B', name: 'Episode B');
      final audio = _FakeAudioPlayerService()
        ..playbackNotifier.value = _committedSnapshot(a);

      await _pumpPlaybackSearch(tester, audio, [a, b]);
      await tester.pumpAndSettle();

      expect(
        _episodeActionIcon('Episode A', Icons.pause_rounded),
        findsOneWidget,
      );
      expect(
        _episodeActionIcon('Episode A', Icons.play_arrow_rounded),
        findsNothing,
      );
      expect(
        _episodeActionIcon('Episode B', Icons.play_arrow_rounded),
        findsOneWidget,
      );

      audio.playbackNotifier.value = _committedSnapshot(b);
      await tester.pump();

      expect(
        _episodeActionIcon('Episode B', Icons.pause_rounded),
        findsOneWidget,
      );
      expect(
        _episodeActionIcon('Episode A', Icons.play_arrow_rounded),
        findsOneWidget,
      );
    },
  );

  testWidgets(
    'tapping play waits for commit before marking a candidate current',
    (tester) async {
      final a = samplePodcast('episode-A', name: 'Episode A');
      final b = samplePodcast('episode-B', name: 'Episode B');
      final audio = _FakeAudioPlayerService();
      final playGate = Completer<void>();
      audio.playGates.add(playGate);

      await _pumpPlaybackSearch(tester, audio, [a, b]);
      await tester.pumpAndSettle();
      expect(
        _episodeActionIcon('Episode A', Icons.play_arrow_rounded),
        findsOneWidget,
      );

      await tester.tap(
        _episodeActionIcon('Episode B', Icons.play_arrow_rounded),
      );
      await tester.pump();

      expect(audio.playedTrackIds, ['episode-B']);
      expect(audio.playbackSnapshot.trackId, isNull);
      expect(
        _episodeActionIcon('Episode B', Icons.pause_rounded),
        findsNothing,
      );
      expect(
        _episodeActionIcon('Episode B', Icons.play_arrow_rounded),
        findsOneWidget,
      );

      audio.playbackNotifier.value = _committedSnapshot(b);
      await tester.pump();
      expect(
        _episodeActionIcon('Episode B', Icons.pause_rounded),
        findsOneWidget,
      );
      expect(
        _episodeActionIcon('Episode A', Icons.play_arrow_rounded),
        findsOneWidget,
      );

      playGate.complete();
      await tester.pump();
      expect(audio.playbackSnapshot.trackId, 'episode-B');
    },
  );

  testWidgets(
    'a failed candidate keeps the previous committed podcast current',
    (tester) async {
      final a = samplePodcast('episode-A', name: 'Episode A');
      final b = samplePodcast('episode-B', name: 'Episode B');
      final audio = _FakeAudioPlayerService()
        ..playbackNotifier.value = _committedSnapshot(a);
      final playGate = Completer<void>();
      audio.playGates.add(playGate);

      await _pumpPlaybackSearch(tester, audio, [a, b]);
      await tester.pumpAndSettle();
      await tester.tap(
        _episodeActionIcon('Episode B', Icons.play_arrow_rounded),
      );
      await tester.pump();
      expect(audio.playbackSnapshot.trackId, 'episode-A');

      audio.playbackNotifier.value = _committedSnapshot(
        a,
        error: PlaybackError(
          phase: PlaybackFailurePhase.sourceSwitch,
          message: 'failed switch',
          cause: StateError('B failed'),
        ),
      );
      await tester.pump();
      playGate.completeError(StateError('B failed'));
      await tester.pump();

      expect(tester.takeException(), isNull);
      expect(audio.playedTrackIds, ['episode-B']);
      expect(audio.playbackSnapshot.trackId, 'episode-A');
      expect(
        _episodeActionIcon('Episode A', Icons.pause_rounded),
        findsOneWidget,
      );
      expect(
        _episodeActionIcon('Episode B', Icons.play_arrow_rounded),
        findsOneWidget,
      );
      expect(
        _episodeActionIcon('Episode B', Icons.pause_rounded),
        findsNothing,
      );
    },
  );

  testWidgets('rollback to a previous track is reflected in Search', (
    tester,
  ) async {
    final a = samplePodcast('episode-A', name: 'Episode A');
    final b = samplePodcast('episode-B', name: 'Episode B');
    final audio = _FakeAudioPlayerService()
      ..playbackNotifier.value = _committedSnapshot(b);

    await _pumpPlaybackSearch(tester, audio, [a, b]);
    await tester.pumpAndSettle();
    expect(
      _episodeActionIcon('Episode B', Icons.pause_rounded),
      findsOneWidget,
    );

    audio.playbackNotifier.value = _committedSnapshot(
      a,
      error: PlaybackError(
        phase: PlaybackFailurePhase.playback,
        message: 'late failure rolled back',
        cause: StateError('late B failure'),
      ),
    );
    await tester.pump();

    expect(
      _episodeActionIcon('Episode A', Icons.pause_rounded),
      findsOneWidget,
    );
    expect(
      _episodeActionIcon('Episode B', Icons.play_arrow_rounded),
      findsOneWidget,
    );
    expect(_episodeActionIcon('Episode B', Icons.pause_rounded), findsNothing);
  });

  testWidgets(
    'stale completion cannot overwrite Search newest committed snapshot',
    (tester) async {
      final a = samplePodcast('episode-A', name: 'Episode A');
      final b = samplePodcast('episode-B', name: 'Episode B');
      final c = samplePodcast('episode-C', name: 'Episode C');
      final audio = _FakeAudioPlayerService()
        ..playbackNotifier.value = _committedSnapshot(a);
      final gateB = Completer<void>();
      final gateC = Completer<void>();
      audio.playGates.addAll([gateB, gateC]);

      await _pumpPlaybackSearch(tester, audio, [a, b, c]);
      await tester.pumpAndSettle();
      await tester.tap(
        _episodeActionIcon('Episode B', Icons.play_arrow_rounded),
      );
      await tester.pump();
      expect(audio.playedTrackIds, ['episode-B']);
      expect(audio.playbackSnapshot.trackId, 'episode-A');

      await tester.tap(
        _episodeActionIcon('Episode C', Icons.play_arrow_rounded),
      );
      await tester.pump();
      expect(audio.playedTrackIds, ['episode-B', 'episode-C']);
      expect(audio.playbackSnapshot.trackId, 'episode-A');

      audio.playbackNotifier.value = _committedSnapshot(c);
      await tester.pump();
      gateC.complete();
      await tester.pump();
      expect(
        _episodeActionIcon('Episode C', Icons.pause_rounded),
        findsOneWidget,
      );

      gateB.complete();
      await tester.pump();

      expect(audio.playbackSnapshot.trackId, 'episode-C');
      expect(
        _episodeActionIcon('Episode C', Icons.pause_rounded),
        findsOneWidget,
      );
      expect(
        _episodeActionIcon('Episode B', Icons.play_arrow_rounded),
        findsOneWidget,
      );
      expect(
        _episodeActionIcon('Episode B', Icons.pause_rounded),
        findsNothing,
      );
    },
  );

  testWidgets('disposing Search removes its playback selector listeners', (
    tester,
  ) async {
    final a = samplePodcast('episode-A', name: 'Episode A');
    final audio = _FakeAudioPlayerService()
      ..playbackNotifier.value = _committedSnapshot(a);

    await _pumpPlaybackSearch(tester, audio, [a]);
    await tester.pumpAndSettle();
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();

    audio.playbackNotifier.value = _committedSnapshot(a, playing: false);
    await tester.pump();
    expect(tester.takeException(), isNull);
  });
}
