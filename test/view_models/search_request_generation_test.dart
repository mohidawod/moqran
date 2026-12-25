import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moqran/core/state/api_response.dart';
import 'package:moqran/data/models/channel_model.dart';
import 'package:moqran/data/models/podcast_model.dart';
import 'package:moqran/providers/app_providers.dart';
import 'package:moqran/view_models/channel_view_model.dart';
import 'package:moqran/view_models/podcast_view_model.dart';

import '../support/fakes.dart';

ProviderContainer _podcastContainer(FakePodcastRepository repository) {
  final container = ProviderContainer(
    overrides: [podcastRepositoryProvider.overrideWithValue(repository)],
  );
  addTearDown(container.dispose);
  return container;
}

ProviderContainer _channelContainer(FakeChannelRepository repository) {
  final container = ProviderContainer(
    overrides: [
      channelRepositoryProvider.overrideWithValue(repository),
      channelLocalDataSourceProvider.overrideWithValue(
        FakeChannelLocalDataSource(),
      ),
    ],
  );
  addTearDown(container.dispose);
  return container;
}

class _DeferredTopChannelsRepository extends FakeChannelRepository {
  _DeferredTopChannelsRepository(this.pendingTopChannels);

  final Completer<List<ChannelModel>> pendingTopChannels;

  @override
  Future<List<ChannelModel>> getTopChannels() => pendingTopChannels.future;
}

void main() {
  group('PodcastViewModel request generations', () {
    test('a stale success cannot overwrite a newer success', () async {
      final first = Completer<List<PodcastModel>>();
      final second = Completer<List<PodcastModel>>();
      final repository = FakePodcastRepository()
        ..onFetchPodcastResults = (query) {
          return query == 'first' ? first.future : second.future;
        };
      final container = _podcastContainer(repository);
      final notifier = container.read(podcastViewModelProvider.notifier);

      final firstSearch = notifier.search('first');
      final secondSearch = notifier.search('second');
      second.complete([samplePodcast('second')]);
      await secondSearch;
      first.complete([samplePodcast('first')]);
      await firstSearch;

      final state = container.read(podcastViewModelProvider);
      expect(state.status, Status.completed);
      expect(state.data?.single.trackId, 'second');
    });

    test('a stale error cannot overwrite a newer success', () async {
      final first = Completer<List<PodcastModel>>();
      final second = Completer<List<PodcastModel>>();
      final repository = FakePodcastRepository()
        ..onFetchPodcastResults = (query) {
          return query == 'first' ? first.future : second.future;
        };
      final container = _podcastContainer(repository);
      final notifier = container.read(podcastViewModelProvider.notifier);

      final firstSearch = notifier.search('first');
      final secondSearch = notifier.search('second');
      second.complete([samplePodcast('second')]);
      await secondSearch;
      first.completeError(Exception('offline'));
      await firstSearch;

      final state = container.read(podcastViewModelProvider);
      expect(state.status, Status.completed);
      expect(state.data?.single.trackId, 'second');
    });

    test('reset invalidates a pending success', () async {
      final pending = Completer<List<PodcastModel>>();
      final repository = FakePodcastRepository()
        ..onFetchPodcastResults = (_) => pending.future;
      final container = _podcastContainer(repository);
      final notifier = container.read(podcastViewModelProvider.notifier);

      final search = notifier.search('pending');
      expect(container.read(podcastViewModelProvider).status, Status.loading);
      notifier.resetSearch();
      expect(container.read(podcastViewModelProvider).status, Status.completed);
      expect(container.read(podcastViewModelProvider).data, isEmpty);

      pending.complete([samplePodcast('late')]);
      await search;

      final state = container.read(podcastViewModelProvider);
      expect(state.status, Status.completed);
      expect(state.data, isEmpty);
    });

    test('empty and whitespace queries reset without repository requests', () async {
      final repository = FakePodcastRepository()
        ..searchResults = [samplePodcast('seed')];
      final container = _podcastContainer(repository);
      final notifier = container.read(podcastViewModelProvider.notifier);

      await notifier.search('  seed  ');
      expect(repository.searchQueries, ['seed']);
      expect(container.read(podcastViewModelProvider).data, hasLength(1));

      await notifier.search('   ');
      expect(container.read(podcastViewModelProvider).status, Status.completed);
      expect(container.read(podcastViewModelProvider).data, isEmpty);

      await notifier.search('\t\n');
      await notifier.search('');
      expect(repository.searchQueries, ['seed']);
      expect(container.read(podcastViewModelProvider).data, isEmpty);
    });
  });

  group('ChannelViewModel request generations', () {
    test('a stale success cannot overwrite a newer success', () async {
      final first = Completer<List<ChannelModel>>();
      final second = Completer<List<ChannelModel>>();
      final repository = FakeChannelRepository()
        ..onSearch = (query) {
          return query == 'first' ? first.future : second.future;
        };
      final container = _channelContainer(repository);
      final notifier = container.read(channelViewModelProvider.notifier);

      final firstSearch = notifier.searchChannels('first');
      final secondSearch = notifier.searchChannels('second');
      second.complete([sampleChannel('second')]);
      await secondSearch;
      first.complete([sampleChannel('first')]);
      await firstSearch;

      final state = container.read(channelViewModelProvider);
      expect(state.status, Status.completed);
      expect(state.data?.single.collectionId, 'second');
    });

    test('a stale error cannot overwrite a newer success', () async {
      final first = Completer<List<ChannelModel>>();
      final second = Completer<List<ChannelModel>>();
      final repository = FakeChannelRepository()
        ..onSearch = (query) {
          return query == 'first' ? first.future : second.future;
        };
      final container = _channelContainer(repository);
      final notifier = container.read(channelViewModelProvider.notifier);

      final firstSearch = notifier.searchChannels('first');
      final secondSearch = notifier.searchChannels('second');
      second.complete([sampleChannel('second')]);
      await secondSearch;
      first.completeError(Exception('offline'));
      await firstSearch;

      final state = container.read(channelViewModelProvider);
      expect(state.status, Status.completed);
      expect(state.data?.single.collectionId, 'second');
    });

    test('reset invalidates a pending success', () async {
      final pending = Completer<List<ChannelModel>>();
      final repository = FakeChannelRepository()
        ..onSearch = (_) => pending.future;
      final container = _channelContainer(repository);
      final notifier = container.read(channelViewModelProvider.notifier);

      final search = notifier.searchChannels('pending');
      expect(container.read(channelViewModelProvider).status, Status.loading);
      notifier.resetSearch();
      expect(container.read(channelViewModelProvider).status, Status.completed);
      expect(container.read(channelViewModelProvider).data, isEmpty);

      pending.complete([sampleChannel('late')]);
      await search;

      final state = container.read(channelViewModelProvider);
      expect(state.status, Status.completed);
      expect(state.data, isEmpty);
    });

    test('empty and whitespace queries reset without repository requests', () async {
      final repository = FakeChannelRepository()
        ..searchResults = [sampleChannel('seed')];
      final container = _channelContainer(repository);
      final notifier = container.read(channelViewModelProvider.notifier);

      await notifier.searchChannels('  seed  ');
      expect(repository.searchQueries, ['seed']);
      expect(container.read(channelViewModelProvider).data, hasLength(1));

      await notifier.searchChannels('   ');
      expect(container.read(channelViewModelProvider).status, Status.completed);
      expect(container.read(channelViewModelProvider).data, isEmpty);

      await notifier.searchChannels('\t\n');
      await notifier.searchChannels('');
      expect(repository.searchQueries, ['seed']);
      expect(container.read(channelViewModelProvider).data, isEmpty);
    });

    test('a new search invalidates a pending top-channels response', () async {
      final top = Completer<List<ChannelModel>>();
      final repository = _DeferredTopChannelsRepository(top)
        ..searchResults = [sampleChannel('search')];
      final container = _channelContainer(repository);
      final notifier = container.read(channelViewModelProvider.notifier);

      final topSearch = notifier.getTopChannels();
      await notifier.searchChannels('query');
      top.complete([sampleChannel('top')]);
      await topSearch;

      final state = container.read(channelViewModelProvider);
      expect(state.status, Status.completed);
      expect(state.data?.single.collectionId, 'search');
    });
  });
}
