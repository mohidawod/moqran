import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';
import 'package:moqran/core/services/hive_service.dart';
import 'package:moqran/data/data_sources/channel_local_data_source.dart';
import 'package:moqran/data/models/channel_episodes.dart';
import 'package:moqran/data/models/podcast_model.dart';
import 'package:moqran/data/repositories/channel_repository.dart';

import '../../support/fakes.dart';

const _verificationKey = 'languageVerification';
const _verificationValue = 'arabic-rss-v1';

void main() {
  late Directory tempDirectory;
  late ChannelLocalDataSourceImpl local;

  setUp(() async {
    tempDirectory = await Directory.systemTemp.createTemp(
      'moqran_channel_episodes_',
    );
    Hive.init(tempDirectory.path);
    if (!Hive.isAdapterRegistered(0)) {
      Hive.registerAdapter(PodcastModelAdapter());
    }
    local = ChannelLocalDataSourceImpl(hiveService: HiveService());
  });

  tearDown(() async {
    await Hive.close();
    if (await tempDirectory.exists()) {
      await tempDirectory.delete(recursive: true);
    }
  });

  PodcastModel episode(String id) => samplePodcast(id, name: 'Episode $id');

  test('reports a miss when no numeric-keyed cache entry exists', () async {
    await local.init();
    final snapshot = await local.readChannelEpisodesCache('1200361736');
    expect(snapshot.status, ChannelEpisodesCacheStatus.miss);
    expect(snapshot.episodes, isEmpty);
    expect(snapshot.cachedAt, isNull);
  });

  test(
    'writes the existing map layout under the numeric collection key',
    () async {
      final first = episode('1001');
      final second = episode('1002');

      await local.cacheChannelEpisodes([first, second], '1200361736');

      final box = Hive.box('channel_cache');
      final raw = box.get('1200361736');
      expect(raw, isA<Map>());
      expect(raw.keys.toSet(), {'data', 'timestamp', _verificationKey});
      expect(raw['timestamp'], isA<DateTime>());
      expect(raw['data'], isA<List>());
      expect(raw[_verificationKey], _verificationValue);
      expect((raw['data'] as List).cast<PodcastModel>().map((e) => e.trackId), [
        '1001',
        '1002',
      ]);

      final snapshot = await local.readChannelEpisodesCache('1200361736');
      expect(snapshot.status, ChannelEpisodesCacheStatus.fresh);
      expect(snapshot.cachedAt, raw['timestamp']);
      expect(snapshot.episodes.map((e) => e.trackId), ['1001', '1002']);
    },
  );

  test('a fresh empty list is data, distinct from a miss', () async {
    await local.cacheChannelEpisodes([], '1200361736');

    final snapshot = await local.readChannelEpisodesCache('1200361736');
    expect(snapshot.status, ChannelEpisodesCacheStatus.fresh);
    expect(snapshot.episodes, isEmpty);
    expect(snapshot.cachedAt, isNotNull);
  });

  test('returns stale data after the existing one-hour TTL', () async {
    final box = await Hive.openBox('channel_cache');
    final cachedAt = DateTime.now().subtract(const Duration(hours: 2));
    await box.put('1200361736', {
      'data': [episode('1001')],
      'timestamp': cachedAt,
      _verificationKey: _verificationValue,
    });

    final snapshot = await local.readChannelEpisodesCache('1200361736');

    expect(snapshot.status, ChannelEpisodesCacheStatus.stale);
    expect(snapshot.episodes.single.trackId, '1001');
    expect(snapshot.cachedAt, cachedAt);
  });

  test('reports malformed cache entries as read errors, not misses', () async {
    final box = await Hive.openBox('channel_cache');
    await box.put('bad-map', 'not a map');
    await box.put('bad-timestamp', {
      'data': [episode('1001')],
      'timestamp': 'yesterday',
      _verificationKey: _verificationValue,
    });
    await box.put('bad-data', {
      'data': ['not a podcast'],
      'timestamp': DateTime.now(),
      _verificationKey: _verificationValue,
    });

    for (final id in ['bad-map', 'bad-timestamp', 'bad-data']) {
      final snapshot = await local.readChannelEpisodesCache(id);
      expect(snapshot.status, ChannelEpisodesCacheStatus.error, reason: id);
      expect(snapshot.error, isNotNull, reason: id);
    }
  });

  test('episode cache survives Hive close and reopen', () async {
    await local.cacheChannelEpisodes([episode('1001')], '1200361736');
    await Hive.close();

    final snapshot = await ChannelLocalDataSourceImpl(
      hiveService: HiveService(),
    ).readChannelEpisodesCache('1200361736');

    expect(snapshot.status, ChannelEpisodesCacheStatus.fresh);
    expect(snapshot.episodes.single.trackId, '1001');
  });

  test(
    'legacy record without verification marker is an unverified miss',
    () async {
      final box = await Hive.openBox('channel_cache');
      await box.put('1200361736', {
        'data': [episode('legacy')],
        'timestamp': DateTime.now(),
      });

      final snapshot = await local.readChannelEpisodesCache('1200361736');

      expect(snapshot.status, ChannelEpisodesCacheStatus.miss);
      expect(snapshot.episodes, isEmpty);
      expect(snapshot.cachedAt, isNull);
    },
  );

  test(
    'missing or incorrect verification markers are unverified misses',
    () async {
      final box = await Hive.openBox('channel_cache');
      final invalidMarkers = <String, Object?>{
        'null-marker': null,
        'older-version': 'arabic-rss-v0',
        'english-marker': 'english-rss-v1',
        'boolean-marker': true,
        'numeric-marker': 1,
        'empty-marker': '',
      };
      for (final entry in invalidMarkers.entries) {
        await box.put(entry.key, {
          'data': [episode(entry.key)],
          'timestamp': DateTime.now(),
          _verificationKey: entry.value,
        });
      }

      for (final id in invalidMarkers.keys) {
        final snapshot = await local.readChannelEpisodesCache(id);
        expect(snapshot.status, ChannelEpisodesCacheStatus.miss, reason: id);
        expect(snapshot.episodes, isEmpty, reason: id);
      }
    },
  );

  test(
    'network failure never falls back to unverified legacy cached episodes',
    () async {
      final box = await Hive.openBox('channel_cache');
      await box.put('1200361736', {
        'data': [episode('legacy-unverified')],
        'timestamp': DateTime.now().subtract(const Duration(hours: 2)),
      });
      final remote = FakeChannelRemoteDataSource()
        ..onGetChannelEpisodeLookup = (_) async {
          throw const ChannelEpisodesException(
            ChannelEpisodesFailureKind.remoteUnavailable,
            'offline',
          );
        };
      final repository = ChannelRepositoryImpl(
        remoteDataSource: remote,
        localDataSource: local,
        rssLanguageService: FakeRssLanguageService(),
      );

      await expectLater(
        repository.getChannelEpisodes('1200361736'),
        throwsA(
          isA<ChannelEpisodesException>().having(
            (error) => error.kind,
            'kind',
            ChannelEpisodesFailureKind.remoteUnavailable,
          ),
        ),
      );
      expect(remote.episodeLookupRequests, ['1200361736']);
    },
  );
}
