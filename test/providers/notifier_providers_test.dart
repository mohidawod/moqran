import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moqran/providers/app_providers.dart';
import 'package:moqran/providers/download_provider.dart';
import 'package:moqran/providers/favorites_provider.dart';
import 'package:moqran/view_models/channel_view_model.dart';

import '../support/fakes.dart';

void main() {
  group('state notifier providers use injected dependencies', () {
    test(
      'favorites load and toggle through the injected Hive service',
      () async {
        final hive = FakeHiveService();
        final existing = samplePodcast('existing');
        await hive.addToFavorites(existing);
        final container = ProviderContainer(
          overrides: [hiveServiceProvider.overrideWithValue(hive)],
        );
        addTearDown(container.dispose);

        expect(
          container.read(favoritesNotifierProvider).single.trackId,
          'existing',
        );

        final added = samplePodcast('added');
        final notifier = container.read(favoritesNotifierProvider.notifier);
        await notifier.toggleFavorite(added);

        expect(hive.isFavorite('added'), isTrue);
        expect(
          container
              .read(favoritesNotifierProvider)
              .map((podcast) => podcast.trackId),
          containsAll(['existing', 'added']),
        );

        await notifier.toggleFavorite(added);
        expect(hive.isFavorite('added'), isFalse);
        expect(
          container
              .read(favoritesNotifierProvider)
              .map((podcast) => podcast.trackId),
          isNot(contains('added')),
        );
      },
    );

    test('downloads initialize from the injected Hive service', () {
      final hive = FakeHiveService()
        ..downloads.add(samplePodcast('downloaded-1'));
      final dio = Dio();
      final container = ProviderContainer(
        overrides: [
          hiveServiceProvider.overrideWithValue(hive),
          dioProvider.overrideWithValue(dio),
        ],
      );
      addTearDown(container.dispose);
      addTearDown(dio.close);

      final downloads = container.read(downloadNotifierProvider);
      expect(downloads.map((podcast) => podcast.trackId), ['downloaded-1']);
    });

    test(
      'channel subscriptions write the identifier and full data separately',
      () async {
        final events = <String>[];
        final repository = FakeChannelRepository(events: events);
        final local = FakeChannelLocalDataSource(events: events);
        final container = ProviderContainer(
          overrides: [
            channelRepositoryProvider.overrideWithValue(repository),
            channelLocalDataSourceProvider.overrideWithValue(local),
          ],
        );
        addTearDown(container.dispose);

        final channel = sampleChannel('channel-1');
        final notifier = container.read(channelViewModelProvider.notifier);
        await notifier.subscribeToChannel(channel);

        expect(events, [
          'repository.subscribe:channel-1',
          'local.saveFull:channel-1',
        ]);
        expect(repository.subscribedIds, contains('channel-1'));
        expect(local.subscribedChannelData['channel-1'], same(channel));
        expect(await notifier.isSubscribed('channel-1'), isTrue);
        expect(
          (await notifier.getSubscribedChannelsList()).single.collectionId,
          'channel-1',
        );

        await notifier.unsubscribeFromChannel('channel-1');
        expect(repository.subscribedIds, isEmpty);
        expect(local.subscribedChannelData, isEmpty);
        expect(await notifier.isSubscribed('channel-1'), isFalse);
      },
    );

    test(
      'characterizes cached subscribedChannelsProvider after a subscription',
      () async {
        final repository = FakeChannelRepository();
        final local = FakeChannelLocalDataSource();
        final container = ProviderContainer(
          overrides: [
            channelRepositoryProvider.overrideWithValue(repository),
            channelLocalDataSourceProvider.overrideWithValue(local),
          ],
        );
        addTearDown(container.dispose);

        final notifier = container.read(channelViewModelProvider.notifier);
        expect(
          await container.read(subscribedChannelsProvider.future),
          isEmpty,
        );

        final channel = sampleChannel('channel-2');
        await notifier.subscribeToChannel(channel);

        // Current behavior: the FutureProvider is cached until invalidated.
        expect(
          await container.read(subscribedChannelsProvider.future),
          isEmpty,
        );
        expect(local.subscribedChannelData, contains('channel-2'));
      },
    );
  });
}
