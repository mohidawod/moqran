import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moqran/providers/app_providers.dart';
import 'package:moqran/views/podcast_view.dart';

import '../support/fakes.dart';

void main() {
  testWidgets('PodcastView initializes home data exactly once', (tester) async {
    final repository = FakePodcastRepository();
    final channelRepository = FakeChannelRepository();
    final network = FakeNetworkService();
    addTearDown(network.dispose);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          podcastRepositoryProvider.overrideWithValue(repository),
          channelRepositoryProvider.overrideWithValue(channelRepository),
          networkServiceProvider.overrideWithValue(network),
        ],
        child: const MaterialApp(home: PodcastView()),
      ),
    );
    await tester.pumpAndSettle();

    expect(network.initializeCalls, 1);
    expect(network.checkConnectionCalls, 1);
    expect(repository.cacheHomeDataCalls, 1);
  });
}
