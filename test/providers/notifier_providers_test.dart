import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moqran/providers/app_providers.dart';
import 'package:moqran/providers/download_provider.dart';
import 'package:moqran/providers/favorites_provider.dart';
import 'package:moqran/view_models/channel_subscription_view_model.dart';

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
      'global subscription controller persists canonical records and updates state',
      () async {
        final events = <String>[];
        final repository = FakeChannelRepository(events: events);
        final container = ProviderContainer(
          overrides: [channelRepositoryProvider.overrideWithValue(repository)],
        );
        addTearDown(container.dispose);

        final controller = container.read(channelSubscriptionProvider.notifier);
        await controller.ready;
        final channel = sampleChannel('channel-1');
        await controller.subscribeToChannel(channel);

        expect(events, ['repository.subscribe:channel-1']);
        expect(repository.subscribedChannelData['channel-1'], same(channel));
        expect(repository.subscribedIds, isEmpty);
        expect(controller.isSubscribed('channel-1'), isTrue);
        expect(
          container
              .read(subscribedChannelsProvider)
              .asData
              ?.value
              .single
              .collectionId,
          'channel-1',
        );

        await controller.unsubscribeFromChannel('channel-1');
        expect(repository.subscribedChannelData, isEmpty);
        expect(controller.isSubscribed('channel-1'), isFalse);
        expect(
          container.read(subscribedChannelsProvider).asData?.value,
          isEmpty,
        );
      },
    );

    test(
      'subscribedChannelsProvider reacts to subscribe and unsubscribe',
      () async {
        final repository = FakeChannelRepository();
        final container = ProviderContainer(
          overrides: [channelRepositoryProvider.overrideWithValue(repository)],
        );
        addTearDown(container.dispose);
        final controller = container.read(channelSubscriptionProvider.notifier);
        await controller.ready;
        expect(
          container.read(subscribedChannelsProvider).asData?.value,
          isEmpty,
        );

        final channel = sampleChannel('channel-2');
        await controller.subscribeToChannel(channel);
        expect(
          container
              .read(subscribedChannelsProvider)
              .asData
              ?.value
              .single
              .collectionId,
          'channel-2',
        );

        await controller.unsubscribeFromChannel('channel-2');
        expect(
          container.read(subscribedChannelsProvider).asData?.value,
          isEmpty,
        );
      },
    );
  });
}
