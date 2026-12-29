import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moqran/data/models/channel_model.dart';
import 'package:moqran/data/repositories/channel_repository.dart';
import 'package:moqran/providers/app_providers.dart';
import 'package:moqran/view_models/channel_subscription_view_model.dart';
import 'package:moqran/view_models/channel_view_model.dart';

import '../support/fakes.dart';

class _ControllableLocalDataSource extends FakeChannelLocalDataSource {
  bool failRead = false;
  bool failCanonicalWrite = false;
  bool failLegacyDelete = false;
  bool failCanonicalDelete = false;
  int canonicalWriteCalls = 0;
  int legacyDeleteCalls = 0;
  int canonicalDeleteCalls = 0;
  Completer<void>? saveGate;

  @override
  Future<List<ChannelModel>> getSubscribedChannels() async {
    if (failRead) throw StateError('read failed');
    return super.getSubscribedChannels();
  }

  @override
  Future<void> saveSubscribedChannelData(ChannelModel channel) async {
    canonicalWriteCalls++;
    if (saveGate != null) await saveGate!.future;
    if (failCanonicalWrite) throw StateError('canonical write failed');
    await super.saveSubscribedChannelData(channel);
  }

  @override
  Future<void> removeSubscribedChannel(String channelId) async {
    legacyDeleteCalls++;
    if (failLegacyDelete) throw StateError('legacy delete failed');
    await super.removeSubscribedChannel(channelId);
  }

  @override
  Future<void> removeSubscribedChannelData(String channelId) async {
    canonicalDeleteCalls++;
    if (failCanonicalDelete) throw StateError('canonical delete failed');
    await super.removeSubscribedChannelData(channelId);
  }
}

class _Harness {
  _Harness({
    required this.container,
    required this.controller,
    required this.local,
    required this.repository,
  });

  final ProviderContainer container;
  final ChannelSubscriptionController controller;
  final _ControllableLocalDataSource local;
  final ChannelRepositoryImpl repository;
}

Future<_Harness> _buildHarness({
  void Function(_ControllableLocalDataSource local)? seed,
}) async {
  final local = _ControllableLocalDataSource();
  seed?.call(local);
  final repository = ChannelRepositoryImpl(
    remoteDataSource: FakeChannelRemoteDataSource(),
    localDataSource: local,
    rssLanguageService: FakeRssLanguageService(),
  );
  final container = ProviderContainer(
    overrides: [channelRepositoryProvider.overrideWithValue(repository)],
  );
  addTearDown(container.dispose);
  final controller = container.read(channelSubscriptionProvider.notifier);
  await controller.ready;
  return _Harness(
    container: container,
    controller: controller,
    local: local,
    repository: repository,
  );
}

ChannelModel _channel(String id) {
  return ChannelModel(
    collectionId: id,
    collectionName: 'Channel $id',
    artistName: 'Publisher $id',
    artworkUrl100: 'https://example.test/$id.jpg',
  );
}

void main() {
  test(
    'canonical write failure preserves state and surfaces the error',
    () async {
      final harness = await _buildHarness();
      final channel = _channel('channel-1');
      final before = harness.controller.state.asData!.value;
      harness.local.failCanonicalWrite = true;

      await expectLater(
        harness.controller.subscribeToChannel(channel),
        throwsStateError,
      );

      final after = harness.controller.state.asData!.value;
      expect(after.channels, equals(before.channels));
      expect(after.legacyIds, unorderedEquals(before.legacyIds));
      expect(after.pendingIds, isEmpty);
      expect(harness.controller.isSubscribed(channel.collectionId), isFalse);
      expect(harness.local.subscribedChannelData, isEmpty);
    },
  );

  test(
    'legacy delete failure during unsubscribe preserves canonical state',
    () async {
      final channel = _channel('channel-1');
      final harness = await _buildHarness(
        seed: (local) {
          local.subscribedChannelData[channel.collectionId] = channel;
          local.subscribedIds.add(channel.collectionId);
        },
      );
      final before = harness.controller.state.asData!.value;
      harness.local.failLegacyDelete = true;

      await expectLater(
        harness.controller.unsubscribeFromChannel(channel.collectionId),
        throwsStateError,
      );

      final after = harness.controller.state.asData!.value;
      expect(after.channels, equals(before.channels));
      expect(after.legacyIds, unorderedEquals(before.legacyIds));
      expect(after.pendingIds, isEmpty);
      expect(harness.controller.isSubscribed(channel.collectionId), isTrue);
      expect(
        harness.local.subscribedChannelData,
        contains(channel.collectionId),
      );
      expect(harness.local.subscribedIds, contains(channel.collectionId));
      expect(harness.local.legacyDeleteCalls, 1);
      expect(harness.local.canonicalDeleteCalls, 0);

      harness.local.failLegacyDelete = false;
      await harness.controller.unsubscribeFromChannel(channel.collectionId);
      expect(harness.controller.isSubscribed(channel.collectionId), isFalse);
      expect(harness.local.subscribedChannelData, isEmpty);
      expect(harness.local.subscribedIds, isEmpty);
    },
  );

  test(
    'canonical delete failure after legacy deletion preserves state and retry',
    () async {
      final channel = _channel('channel-1');
      final harness = await _buildHarness(
        seed: (local) {
          local.subscribedChannelData[channel.collectionId] = channel;
          local.subscribedIds.add(channel.collectionId);
        },
      );
      final before = harness.controller.state.asData!.value;
      harness.local.failCanonicalDelete = true;

      await expectLater(
        harness.controller.unsubscribeFromChannel(channel.collectionId),
        throwsStateError,
      );

      final after = harness.controller.state.asData!.value;
      expect(after.channels, equals(before.channels));
      expect(after.legacyIds, unorderedEquals(before.legacyIds));
      expect(after.pendingIds, isEmpty);
      expect(harness.controller.isSubscribed(channel.collectionId), isTrue);
      expect(
        harness.local.subscribedIds,
        isNot(contains(channel.collectionId)),
      );
      expect(
        harness.local.subscribedChannelData,
        contains(channel.collectionId),
      );
      expect(harness.local.legacyDeleteCalls, 1);
      expect(harness.local.canonicalDeleteCalls, 1);

      harness.local.failCanonicalDelete = false;
      await harness.controller.unsubscribeFromChannel(channel.collectionId);
      expect(harness.controller.isSubscribed(channel.collectionId), isFalse);
      expect(harness.local.subscribedIds, isEmpty);
      expect(harness.local.subscribedChannelData, isEmpty);
      expect(harness.local.legacyDeleteCalls, 2);
      expect(harness.local.canonicalDeleteCalls, 2);
    },
  );

  test(
    'concurrent duplicate operations are coalesced and expose pending state',
    () async {
      final harness = await _buildHarness();
      final channel = _channel('channel-1');
      final gate = Completer<void>();
      harness.local.saveGate = gate;

      final first = harness.controller.subscribeToChannel(channel);
      await pumpEventQueue();
      expect(harness.controller.isPending(channel.collectionId), isTrue);
      final second = harness.controller.subscribeToChannel(channel);
      expect(identical(first, second), isTrue);

      gate.complete();
      await Future.wait([first, second]);

      expect(harness.local.canonicalWriteCalls, 1);
      expect(harness.controller.isPending(channel.collectionId), isFalse);
      expect(harness.controller.state.asData!.value.channels, hasLength(1));
    },
  );

  test('initial load error is exposed and reload recovers', () async {
    final harness = await _buildHarness(seed: (local) => local.failRead = true);
    expect(harness.controller.state.hasError, isTrue);
    expect(harness.controller.state.asData?.value, isNull);

    harness.local.failRead = false;
    await harness.controller.reload();
    final state = harness.controller.state.asData!.value;
    expect(state.channels, isEmpty);
    expect(state.pendingIds, isEmpty);
  });

  test(
    'subscription mutations do not alter auto-disposed search sessions',
    () async {
      final channel = sampleChannel('channel-1');
      final repository = FakeChannelRepository()
        ..searchResults = [sampleChannel('search-result')];
      final container = ProviderContainer(
        overrides: [channelRepositoryProvider.overrideWithValue(repository)],
      );
      addTearDown(container.dispose);
      final sessionKey = Object();
      container.listen(channelSearchSessionProvider(sessionKey), (_, __) {});
      final sessionNotifier = container.read(
        channelSearchSessionProvider(sessionKey).notifier,
      );
      await sessionNotifier.searchChannels('query');
      final searchStateBefore = container.read(
        channelSearchSessionProvider(sessionKey),
      );
      final controller = container.read(channelSubscriptionProvider.notifier);
      await controller.ready;

      await controller.subscribeToChannel(channel);

      expect(controller.isSubscribed(channel.collectionId), isTrue);
      expect(
        identical(
          container.read(channelSearchSessionProvider(sessionKey).notifier),
          sessionNotifier,
        ),
        isTrue,
      );
      expect(
        container.read(channelSearchSessionProvider(sessionKey)),
        same(searchStateBefore),
      );
      expect(sessionNotifier.mounted, isTrue);
      expect(repository.searchQueries, ['query']);
      expect(
        container
            .read(channelSearchSessionProvider(sessionKey))
            .data
            ?.single
            .collectionId,
        'search-result',
      );
    },
  );
}
