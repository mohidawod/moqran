import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';
import 'package:moqran/core/services/hive_service.dart';
import 'package:moqran/data/data_sources/channel_local_data_source.dart';
import 'package:moqran/data/models/channel_model.dart';
import 'package:moqran/data/repositories/channel_repository.dart';
import 'package:moqran/view_models/channel_subscription_view_model.dart';

import '../../support/fakes.dart';

void main() {
  late Directory tempDirectory;
  late HiveService hiveService;
  late ChannelLocalDataSourceImpl local;
  late ChannelRepositoryImpl repository;

  setUp(() async {
    tempDirectory = await Directory.systemTemp.createTemp(
      'moqran_channel_subscriptions_',
    );
    Hive.init(tempDirectory.path);
    if (!Hive.isAdapterRegistered(1)) {
      Hive.registerAdapter(ChannelModelAdapter());
    }
    await Hive.openBox<String>('subscribed_channels');
    hiveService = HiveService();
    local = ChannelLocalDataSourceImpl(hiveService: hiveService);
    repository = ChannelRepositoryImpl(
      remoteDataSource: FakeChannelRemoteDataSource(),
      localDataSource: local,
      rssLanguageService: FakeRssLanguageService(),
    );
  });

  tearDown(() async {
    await Hive.close();
    if (await tempDirectory.exists()) {
      await tempDirectory.delete(recursive: true);
    }
  });

  ChannelModel buildChannel(String id, {String? name}) {
    return ChannelModel(
      collectionId: id,
      collectionName: name ?? 'Channel $id',
      artistName: 'Publisher $id',
      artworkUrl100: 'https://example.test/$id.jpg',
      feedUrl: 'https://example.test/$id.xml',
      trackCount: 12,
      primaryGenreName: 'Technology',
    );
  }

  test(
    'subscribe persists the exact ChannelModel and round-trips after reopen',
    () async {
      final channel = buildChannel('channel-1', name: 'Channel One');
      final controller = ChannelSubscriptionController(repository);
      addTearDown(controller.dispose);
      await controller.ready;

      await controller.subscribeToChannel(channel);

      final box = Hive.box<ChannelModel>('subscribed_channels_data');
      final stored = box.get('channel-1')!;
      expect(stored.collectionId, channel.collectionId);
      expect(stored.collectionName, channel.collectionName);
      expect(stored.artistName, channel.artistName);
      expect(stored.artworkUrl100, channel.artworkUrl100);
      expect(stored.feedUrl, channel.feedUrl);
      expect(stored.trackCount, channel.trackCount);
      expect(stored.primaryGenreName, channel.primaryGenreName);
      expect(Hive.box<String>('subscribed_channels').isEmpty, isTrue);
      expect(controller.isSubscribed('channel-1'), isTrue);
      expect(controller.state.asData?.value.channels.single, same(channel));

      await Hive.close();
      final reopened = await Hive.openBox<ChannelModel>(
        'subscribed_channels_data',
      );
      final persisted = reopened.get('channel-1')!;
      expect(persisted.collectionName, 'Channel One');
      expect(persisted.feedUrl, channel.feedUrl);
      expect(persisted.trackCount, 12);
      expect(persisted.primaryGenreName, 'Technology');
    },
  );

  test('duplicate subscriptions overwrite one canonical record', () async {
    final controller = ChannelSubscriptionController(repository);
    addTearDown(controller.dispose);
    await controller.ready;

    await controller.subscribeToChannel(
      buildChannel('channel-1', name: 'First'),
    );
    await controller.subscribeToChannel(
      buildChannel('channel-1', name: 'Updated'),
    );

    final box = Hive.box<ChannelModel>('subscribed_channels_data');
    expect(box.length, 1);
    expect(box.get('channel-1')?.collectionName, 'Updated');
    expect(controller.state.asData?.value.channels, hasLength(1));
    expect(
      controller.state.asData?.value.channels.single.collectionName,
      'Updated',
    );
  });

  test(
    'legacy ID-only subscriptions remain subscribed and preserved',
    () async {
      await Hive.box<String>(
        'subscribed_channels',
      ).put('legacy-channel', 'legacy-channel');
      final controller = ChannelSubscriptionController(repository);
      addTearDown(controller.dispose);
      await controller.ready;

      expect(controller.isSubscribed('legacy-channel'), isTrue);
      expect(controller.state.asData?.value.channels, isEmpty);
      expect(
        controller.state.asData?.value.legacyIds,
        contains('legacy-channel'),
      );
      expect(
        Hive.box<String>('subscribed_channels').containsKey('legacy-channel'),
        isTrue,
      );
      expect(
        Hive.box<ChannelModel>(
          'subscribed_channels_data',
        ).containsKey('legacy-channel'),
        isFalse,
      );
    },
  );

  test(
    'unsubscribe removes both legacy and canonical records and is idempotent',
    () async {
      final channel = buildChannel('channel-1');
      await local.saveSubscribedChannelData(channel);
      await Hive.box<String>(
        'subscribed_channels',
      ).put('channel-1', 'channel-1');
      final controller = ChannelSubscriptionController(repository);
      addTearDown(controller.dispose);
      await controller.ready;
      expect(controller.isSubscribed('channel-1'), isTrue);

      await controller.unsubscribeFromChannel('channel-1');

      expect(
        Hive.box<ChannelModel>(
          'subscribed_channels_data',
        ).containsKey('channel-1'),
        isFalse,
      );
      expect(
        Hive.box<String>('subscribed_channels').containsKey('channel-1'),
        isFalse,
      );
      expect(controller.isSubscribed('channel-1'), isFalse);
      expect(controller.state.asData?.value.channels, isEmpty);
      expect(controller.state.asData?.value.legacyIds, isEmpty);
      await controller.unsubscribeFromChannel('channel-1');
      expect(controller.state.asData?.value.pendingIds, isEmpty);
    },
  );

  test('empty IDs are rejected without mutating storage or state', () async {
    final controller = ChannelSubscriptionController(repository);
    addTearDown(controller.dispose);
    await controller.ready;

    expect(
      () => controller.subscribeToChannel(buildChannel('')),
      throwsArgumentError,
    );
    expect(() => controller.unsubscribeFromChannel('   '), throwsArgumentError);
    expect(await repository.isSubscribed(''), isFalse);
    expect(Hive.box<ChannelModel>('subscribed_channels_data').isEmpty, isTrue);
    expect(Hive.box<String>('subscribed_channels').isEmpty, isTrue);
    expect(controller.state.asData?.value.pendingIds, isEmpty);
  });
}
