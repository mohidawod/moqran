import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moqran/core/state/api_response.dart';
import 'package:moqran/data/models/channel_model.dart';
import 'package:moqran/data/models/podcast_model.dart';
import 'package:moqran/providers/app_providers.dart';
import 'package:moqran/view_models/channel_view_model.dart';
import 'package:moqran/view_models/podcast_view_model.dart';
import 'package:moqran/views/search_screen.dart';

import '../support/fakes.dart';

class _SearchHarness {
  _SearchHarness({
    required this.container,
    required this.podcasts,
    required this.channels,
    required this.sessionKey,
  });

  final ProviderContainer container;
  final FakePodcastRepository podcasts;
  final FakeChannelRepository channels;
  final Object sessionKey;

  ApiResponse<List<PodcastModel>> get podcastState =>
      container.read(podcastSearchSessionProvider(sessionKey));

  ApiResponse<List<ChannelModel>> get channelState =>
      container.read(channelSearchSessionProvider(sessionKey));
}

Future<_SearchHarness> _pumpSearchScreen(
  WidgetTester tester, {
  String initialQuery = '',
  Future<List<PodcastModel>> Function(String query)? onFetchPodcastResults,
  Future<List<ChannelModel>> Function(String query)? onSearchChannels,
}) async {
  final podcasts = FakePodcastRepository()
    ..onFetchPodcastResults = onFetchPodcastResults;
  final channels = FakeChannelRepository()..onSearch = onSearchChannels;
  final sessionKey = Object();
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

  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: MaterialApp(
        home: SearchScreen(
          initialQuery: initialQuery,
          searchSessionKey: sessionKey,
        ),
      ),
    ),
  );
  return _SearchHarness(
    container: container,
    podcasts: podcasts,
    channels: channels,
    sessionKey: sessionKey,
  );
}

void main() {
  testWidgets('typing A then B within the debounce interval only searches B', (
    tester,
  ) async {
    final harness = await _pumpSearchScreen(tester);
    final field = find.byType(TextField);

    await tester.enterText(field, 'alpha');
    await tester.pump(const Duration(milliseconds: 250));
    await tester.enterText(field, 'beta');
    await tester.pump(const Duration(milliseconds: 499));

    expect(harness.podcasts.searchQueries, isEmpty);
    expect(harness.channels.searchQueries, isEmpty);

    await tester.pump(const Duration(milliseconds: 1));
    await tester.pump();
    expect(harness.podcasts.searchQueries, ['beta']);
    expect(harness.channels.searchQueries, ['beta']);

    await tester.pump(const Duration(milliseconds: 500));
    expect(harness.podcasts.searchQueries, ['beta']);
    expect(harness.channels.searchQueries, ['beta']);
  });

  testWidgets('submitting before the debounce expires does not duplicate search', (
    tester,
  ) async {
    final harness = await _pumpSearchScreen(tester);
    final field = find.byType(TextField);

    await tester.enterText(field, 'alpha');
    await tester.pump(const Duration(milliseconds: 100));
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pump();

    expect(harness.podcasts.searchQueries, ['alpha']);
    expect(harness.channels.searchQueries, ['alpha']);

    await tester.pump(const Duration(milliseconds: 600));
    expect(harness.podcasts.searchQueries, ['alpha']);
    expect(harness.channels.searchQueries, ['alpha']);
  });

  testWidgets('clearing while a request is pending keeps results cleared', (
    tester,
  ) async {
    final pending = Completer<List<PodcastModel>>();
    final harness = await _pumpSearchScreen(
      tester,
      onFetchPodcastResults: (_) => pending.future,
    );
    final field = find.byType(TextField);

    await tester.enterText(field, 'pending');
    await tester.pump(const Duration(milliseconds: 500));
    await tester.pump();
    expect(harness.podcasts.searchQueries, ['pending']);
    expect(harness.podcastState.status, Status.loading);
    expect(find.byIcon(Icons.close), findsOneWidget);

    await tester.tap(find.byIcon(Icons.close));
    await tester.pump();

    expect(tester.widget<TextField>(field).controller?.text, isEmpty);
    expect(find.byIcon(Icons.close), findsNothing);
    expect(harness.podcastState.status, Status.completed);
    expect(harness.podcastState.data, isEmpty);
    expect(harness.channelState.status, Status.completed);
    expect(harness.channelState.data, isEmpty);

    pending.complete([samplePodcast('late')]);
    await tester.pump();
    await tester.pump();

    expect(harness.podcastState.status, Status.completed);
    expect(harness.podcastState.data, isEmpty);
    expect(tester.takeException(), isNull);
  });

  testWidgets('clear affordance follows the field and whitespace does not search', (
    tester,
  ) async {
    final harness = await _pumpSearchScreen(tester);
    final field = find.byType(TextField);

    expect(find.byIcon(Icons.close), findsNothing);

    await tester.enterText(field, 'alpha');
    await tester.pump();
    expect(find.byIcon(Icons.close), findsOneWidget);

    await tester.tap(find.byIcon(Icons.close));
    await tester.pump();
    expect(tester.widget<TextField>(field).controller?.text, isEmpty);
    expect(find.byIcon(Icons.close), findsNothing);

    await tester.pump(const Duration(milliseconds: 600));
    expect(harness.podcasts.searchQueries, isEmpty);
    expect(harness.channels.searchQueries, isEmpty);

    await tester.enterText(field, '   ');
    await tester.pump();
    expect(find.byIcon(Icons.close), findsOneWidget);

    await tester.pump(const Duration(milliseconds: 600));
    expect(harness.podcasts.searchQueries, isEmpty);
    expect(harness.channels.searchQueries, isEmpty);
    expect(harness.podcastState.data, isEmpty);
    expect(harness.channelState.data, isEmpty);
  });

  testWidgets('disposing with an initial-query request pending is safe', (
    tester,
  ) async {
    final pending = Completer<List<PodcastModel>>();
    final harness = await _pumpSearchScreen(
      tester,
      initialQuery: 'initial',
      onFetchPodcastResults: (_) => pending.future,
    );

    expect(harness.podcasts.searchQueries, ['initial']);
    expect(harness.podcastState.status, Status.loading);

    await tester.pumpWidget(const SizedBox.shrink());
    pending.complete([samplePodcast('late')]);
    await tester.pump();
    await tester.pump();

    expect(find.byType(SearchScreen), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('episode and channel tab states remain independent', (
    tester,
  ) async {
    final pendingEpisodes = Completer<List<PodcastModel>>();
    final pendingChannels = Completer<List<ChannelModel>>();
    final harness = await _pumpSearchScreen(
      tester,
      onFetchPodcastResults: (_) => pendingEpisodes.future,
      onSearchChannels: (_) => pendingChannels.future,
    );

    await tester.enterText(find.byType(TextField), '  mixed  ');
    await tester.pump(const Duration(milliseconds: 500));
    await tester.pump();
    expect(harness.podcasts.searchQueries, ['mixed']);
    expect(harness.channels.searchQueries, ['mixed']);

    pendingEpisodes.complete([]);
    await tester.pump();
    await tester.pump();
    expect(find.text('لا توجد نتائج'), findsOneWidget);
    expect(find.textContaining('حدث خطأ غير متوقع'), findsNothing);

    pendingChannels.completeError(Exception('boom'));
    await tester.pump();
    await tester.pump();
    expect(harness.podcastState.status, Status.completed);
    expect(harness.podcastState.data, isEmpty);
    expect(harness.channelState.status, Status.error);

    await tester.tap(find.text('القنوات'));
    await tester.pumpAndSettle();
    expect(find.textContaining('حدث خطأ غير متوقع'), findsOneWidget);
    expect(harness.podcasts.searchQueries, ['mixed']);
    expect(harness.channels.searchQueries, ['mixed']);
  });
}
