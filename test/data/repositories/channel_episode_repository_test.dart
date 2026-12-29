import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:moqran/data/models/channel_episodes.dart';
import 'package:moqran/data/models/podcast_model.dart';
import 'package:moqran/data/repositories/channel_repository.dart';

import '../../support/fakes.dart';

class _EpisodeRepositoryHarness {
  _EpisodeRepositoryHarness()
    : remote = FakeChannelRemoteDataSource(),
      local = FakeChannelLocalDataSource(),
      rss = FakeRssLanguageService() {
    repository = ChannelRepositoryImpl(
      remoteDataSource: remote,
      localDataSource: local,
      rssLanguageService: rss,
    );
  }

  final FakeChannelRemoteDataSource remote;
  final FakeChannelLocalDataSource local;
  final FakeRssLanguageService rss;
  late final ChannelRepositoryImpl repository;

  void seedCache(
    ChannelEpisodesCacheStatus status,
    List<PodcastModel> episodes,
  ) {
    final at = DateTime.now().subtract(
      status == ChannelEpisodesCacheStatus.stale
          ? const Duration(hours: 2)
          : const Duration(minutes: 10),
    );
    local.episodeCacheByChannelId['1200361736'] = switch (status) {
      ChannelEpisodesCacheStatus.fresh => ChannelEpisodesCacheSnapshot.fresh(
        episodes,
        at,
      ),
      ChannelEpisodesCacheStatus.stale => ChannelEpisodesCacheSnapshot.stale(
        episodes,
        at,
      ),
      ChannelEpisodesCacheStatus.error => ChannelEpisodesCacheSnapshot.error(
        StateError('bad cache'),
      ),
      ChannelEpisodesCacheStatus.miss => ChannelEpisodesCacheSnapshot.miss(),
    };
  }
}

ChannelEpisodesException _failure(ChannelEpisodesFailureKind kind) {
  return ChannelEpisodesException(kind, 'test failure');
}

Matcher _throwsEpisodeFailure(ChannelEpisodesFailureKind kind) {
  return throwsA(
    isA<ChannelEpisodesException>().having((error) => error.kind, 'kind', kind),
  );
}

void main() {
  test(
    'fresh cached episodes are returned without remote or RSS requests',
    () async {
      final harness = _EpisodeRepositoryHarness();
      final cached = samplePodcast('cached');
      harness.seedCache(ChannelEpisodesCacheStatus.fresh, [cached]);

      final result = await harness.repository.getChannelEpisodes('1200361736');

      expect(result.episodes.single.trackId, 'cached');
      expect(result.source, ChannelEpisodesResultSource.freshCache);
      expect(result.isStale, isFalse);
      expect(harness.remote.episodeLookupRequests, isEmpty);
      expect(harness.rss.feedUrlRequests, isEmpty);
      expect(harness.local.episodeCacheWrites, isEmpty);
    },
  );

  test('fresh empty cache is successful data and not a miss', () async {
    final harness = _EpisodeRepositoryHarness();
    harness.seedCache(ChannelEpisodesCacheStatus.fresh, []);

    final result = await harness.repository.getChannelEpisodes('1200361736');

    expect(result.episodes, isEmpty);
    expect(result.source, ChannelEpisodesResultSource.freshCache);
    expect(harness.remote.episodeLookupRequests, isEmpty);
    expect(harness.local.episodeCacheReads, ['1200361736']);
  });

  test(
    'miss fetches Apple then RSS, verifies Arabic, and caches episodes',
    () async {
      final harness = _EpisodeRepositoryHarness();
      final remoteEpisode = samplePodcast('remote');
      harness.remote.onGetChannelEpisodeLookup = (_) async {
        return ChannelEpisodeLookup(
          feedUrl: 'https://example.test/arabic.xml',
          artistName: 'Publisher',
          artworkUrl100: '',
          episodes: [remoteEpisode],
        );
      };
      harness.rss.onGetFeedLanguage = (url) async {
        expect(url, 'https://example.test/arabic.xml');
        return const RssLanguageInfo(
          rawLanguage: 'ar-SA',
          classification: RssLanguageClassification.arabic,
        );
      };

      final result = await harness.repository.getChannelEpisodes('1200361736');

      expect(result.episodes.single, same(remoteEpisode));
      expect(result.source, ChannelEpisodesResultSource.remote);
      expect(result.isStale, isFalse);
      expect(result.cacheReadFailed, isFalse);
      expect(result.cacheWriteFailed, isFalse);
      expect(harness.local.episodeCacheWrites, ['1200361736']);
      expect(
        harness.local.episodeCacheByChannelId['1200361736']?.episodes.single,
        same(remoteEpisode),
      );
    },
  );

  test(
    'verified Arabic remote empty result is cached as fresh empty',
    () async {
      final harness = _EpisodeRepositoryHarness();
      harness.remote.onGetChannelEpisodeLookup = (_) async {
        return ChannelEpisodeLookup(
          feedUrl: 'https://example.test/arabic.xml',
          artistName: 'Publisher',
          artworkUrl100: '',
          episodes: const [],
        );
      };

      final result = await harness.repository.getChannelEpisodes('1200361736');

      expect(result.episodes, isEmpty);
      expect(result.source, ChannelEpisodesResultSource.remote);
      expect(harness.local.episodeCacheWrites, ['1200361736']);
      expect(
        harness.local.episodeCacheByChannelId['1200361736']?.status,
        ChannelEpisodesCacheStatus.fresh,
      );
      expect(
        harness.local.episodeCacheByChannelId['1200361736']?.episodes,
        isEmpty,
      );
    },
  );

  test(
    'an older overlapping request cannot overwrite the newer cache entry',
    () async {
      final harness = _EpisodeRepositoryHarness();
      final oldGate = Completer<ChannelEpisodeLookup>();
      final newGate = Completer<ChannelEpisodeLookup>();
      var calls = 0;
      harness.remote.onGetChannelEpisodeLookup = (_) {
        calls++;
        return calls == 1 ? oldGate.future : newGate.future;
      };
      ChannelEpisodeLookup lookup(List<PodcastModel> episodes) {
        return ChannelEpisodeLookup(
          feedUrl: 'https://example.test/arabic.xml',
          artistName: 'Publisher',
          artworkUrl100: '',
          episodes: episodes,
        );
      }

      final oldRequest = harness.repository.getChannelEpisodes('1200361736');
      final newRequest = harness.repository.getChannelEpisodes(
        '1200361736',
        forceRefresh: true,
      );
      await Future<void>.delayed(Duration.zero);

      newGate.complete(lookup([samplePodcast('newer')]));
      final newer = await newRequest;
      expect(newer.episodes.single.trackId, 'newer');
      expect(harness.local.episodeCacheWrites, ['1200361736']);

      oldGate.complete(lookup([samplePodcast('older')]));
      final older = await oldRequest;
      expect(older.episodes.single.trackId, 'older');
      expect(harness.local.episodeCacheWrites, ['1200361736']);
      expect(
        harness
            .local
            .episodeCacheByChannelId['1200361736']
            ?.episodes
            .single
            .trackId,
        'newer',
      );
    },
  );

  test('forceRefresh bypasses fresh cache and refreshes remote data', () async {
    final harness = _EpisodeRepositoryHarness();
    harness.seedCache(ChannelEpisodesCacheStatus.fresh, [
      samplePodcast('cached'),
    ]);
    final fresh = samplePodcast('fresh');
    harness.remote.onGetChannelEpisodeLookup = (_) async {
      return ChannelEpisodeLookup(
        feedUrl: 'https://example.test/arabic.xml',
        artistName: 'Publisher',
        artworkUrl100: '',
        episodes: [fresh],
      );
    };

    final result = await harness.repository.getChannelEpisodes(
      '1200361736',
      forceRefresh: true,
    );

    expect(result.source, ChannelEpisodesResultSource.remote);
    expect(result.episodes.single, same(fresh));
    expect(harness.remote.episodeLookupRequests, ['1200361736']);
    expect(harness.rss.feedUrlRequests, ['https://example.test/arabic.xml']);
  });

  test(
    'stale episodes are refreshed from remote and cache rewritten',
    () async {
      final harness = _EpisodeRepositoryHarness();
      harness.seedCache(ChannelEpisodesCacheStatus.stale, [
        samplePodcast('stale'),
      ]);
      final fresh = samplePodcast('fresh');
      harness.remote.onGetChannelEpisodeLookup = (_) async {
        return ChannelEpisodeLookup(
          feedUrl: 'https://example.test/arabic.xml',
          artistName: 'Publisher',
          artworkUrl100: '',
          episodes: [fresh],
        );
      };

      final result = await harness.repository.getChannelEpisodes('1200361736');

      expect(result.source, ChannelEpisodesResultSource.remote);
      expect(result.isStale, isFalse);
      expect(result.episodes.single.trackId, 'fresh');
      expect(harness.local.episodeCacheWrites, ['1200361736']);
    },
  );

  test('Apple remote failure falls back to stale non-empty episodes', () async {
    final harness = _EpisodeRepositoryHarness();
    harness.seedCache(ChannelEpisodesCacheStatus.stale, [
      samplePodcast('stale'),
    ]);
    harness.remote.onGetChannelEpisodeLookup = (_) async {
      throw _failure(ChannelEpisodesFailureKind.remoteUnavailable);
    };

    final result = await harness.repository.getChannelEpisodes('1200361736');

    expect(result.source, ChannelEpisodesResultSource.staleCache);
    expect(result.isStale, isTrue);
    expect(result.episodes.single.trackId, 'stale');
    expect(result.cacheReadFailed, isFalse);
    expect(result.cacheWriteFailed, isFalse);
    expect(harness.rss.feedUrlRequests, isEmpty);
    expect(harness.local.episodeCacheWrites, isEmpty);
  });

  test('RSS network failure falls back to stale non-empty episodes', () async {
    final harness = _EpisodeRepositoryHarness();
    harness.seedCache(ChannelEpisodesCacheStatus.stale, [
      samplePodcast('stale'),
    ]);
    harness.remote.onGetChannelEpisodeLookup = (_) async {
      return ChannelEpisodeLookup(
        feedUrl: 'https://example.test/arabic.xml',
        artistName: 'Publisher',
        artworkUrl100: '',
        episodes: const [],
      );
    };
    harness.rss.onGetFeedLanguage = (_) async {
      throw _failure(ChannelEpisodesFailureKind.remoteUnavailable);
    };

    final result = await harness.repository.getChannelEpisodes('1200361736');

    expect(result.source, ChannelEpisodesResultSource.staleCache);
    expect(result.isStale, isTrue);
    expect(result.episodes.single.trackId, 'stale');
  });

  test(
    'force refresh failure keeps non-empty cached episodes as fallback',
    () async {
      final harness = _EpisodeRepositoryHarness();
      harness.seedCache(ChannelEpisodesCacheStatus.fresh, [
        samplePodcast('cached'),
      ]);
      harness.remote.onGetChannelEpisodeLookup = (_) async {
        throw _failure(ChannelEpisodesFailureKind.remoteUnavailable);
      };

      final result = await harness.repository.getChannelEpisodes(
        '1200361736',
        forceRefresh: true,
      );

      expect(result.source, ChannelEpisodesResultSource.staleCache);
      expect(result.isStale, isTrue);
      expect(result.episodes.single.trackId, 'cached');
    },
  );

  test(
    'remote failure with no usable cached episodes surfaces the error',
    () async {
      final harness = _EpisodeRepositoryHarness();
      harness.seedCache(ChannelEpisodesCacheStatus.stale, []);
      harness.remote.onGetChannelEpisodeLookup = (_) async {
        throw _failure(ChannelEpisodesFailureKind.remoteUnavailable);
      };

      await expectLater(
        harness.repository.getChannelEpisodes('1200361736'),
        _throwsEpisodeFailure(ChannelEpisodesFailureKind.remoteUnavailable),
      );
    },
  );

  test(
    'non-Arabic RSS never exposes or falls back to cached episodes',
    () async {
      final harness = _EpisodeRepositoryHarness();
      harness.seedCache(ChannelEpisodesCacheStatus.stale, [
        samplePodcast('stale'),
      ]);
      harness.remote.onGetChannelEpisodeLookup = (_) async {
        return ChannelEpisodeLookup(
          feedUrl: 'https://example.test/english.xml',
          artistName: 'Publisher',
          artworkUrl100: '',
          episodes: [samplePodcast('remote')],
        );
      };
      harness.rss.onGetFeedLanguage = (_) async {
        return const RssLanguageInfo(
          rawLanguage: 'en-US',
          classification: RssLanguageClassification.nonArabic,
        );
      };

      await expectLater(
        harness.repository.getChannelEpisodes('1200361736'),
        _throwsEpisodeFailure(ChannelEpisodesFailureKind.nonArabic),
      );
      expect(harness.local.episodeCacheWrites, isEmpty);
    },
  );

  for (final kind in [
    ChannelEpisodesFailureKind.rssInvalid,
    ChannelEpisodesFailureKind.rssLanguageUnverified,
    ChannelEpisodesFailureKind.invalidAppleResponse,
  ]) {
    test('${kind.name} never falls back to cached episodes', () async {
      final harness = _EpisodeRepositoryHarness();
      harness.seedCache(ChannelEpisodesCacheStatus.stale, [
        samplePodcast('stale'),
      ]);
      if (kind == ChannelEpisodesFailureKind.invalidAppleResponse) {
        harness.remote.onGetChannelEpisodeLookup = (_) async {
          throw _failure(kind);
        };
      } else {
        harness.remote.onGetChannelEpisodeLookup = (_) async {
          return ChannelEpisodeLookup(
            feedUrl: 'https://example.test/unknown.xml',
            artistName: 'Publisher',
            artworkUrl100: '',
            episodes: const [],
          );
        };
        harness.rss.onGetFeedLanguage = (_) async {
          if (kind == ChannelEpisodesFailureKind.rssInvalid) {
            throw _failure(kind);
          }
          return const RssLanguageInfo(
            rawLanguage: 'arabic',
            classification: RssLanguageClassification.invalid,
          );
        };
      }

      await expectLater(
        harness.repository.getChannelEpisodes('1200361736'),
        _throwsEpisodeFailure(kind),
      );
      expect(harness.local.episodeCacheWrites, isEmpty);
    });
  }

  test(
    'cache write failure does not discard successful remote episodes',
    () async {
      final harness = _EpisodeRepositoryHarness();
      final remoteEpisode = samplePodcast('remote');
      harness.local.episodeCacheWriteError = StateError('disk full');
      harness.remote.onGetChannelEpisodeLookup = (_) async {
        return ChannelEpisodeLookup(
          feedUrl: 'https://example.test/arabic.xml',
          artistName: 'Publisher',
          artworkUrl100: '',
          episodes: [remoteEpisode],
        );
      };

      final result = await harness.repository.getChannelEpisodes('1200361736');

      expect(result.episodes.single, same(remoteEpisode));
      expect(result.source, ChannelEpisodesResultSource.remote);
      expect(result.cacheWriteFailed, isTrue);
      expect(harness.local.episodeCacheWrites, ['1200361736']);
    },
  );

  test(
    'cache read error is flagged but remote results remain available',
    () async {
      final harness = _EpisodeRepositoryHarness();
      final remoteEpisode = samplePodcast('remote');
      harness.local.episodeCacheReadError = StateError('cache unavailable');
      harness.remote.onGetChannelEpisodeLookup = (_) async {
        return ChannelEpisodeLookup(
          feedUrl: 'https://example.test/arabic.xml',
          artistName: 'Publisher',
          artworkUrl100: '',
          episodes: [remoteEpisode],
        );
      };

      final result = await harness.repository.getChannelEpisodes('1200361736');

      expect(result.episodes.single, same(remoteEpisode));
      expect(result.cacheReadFailed, isTrue);
      expect(result.cacheWriteFailed, isFalse);
    },
  );

  test(
    'cache read error plus remote failure surfaces the remote error',
    () async {
      final harness = _EpisodeRepositoryHarness();
      harness.local.episodeCacheReadError = StateError('cache unavailable');
      harness.remote.onGetChannelEpisodeLookup = (_) async {
        throw _failure(ChannelEpisodesFailureKind.remoteUnavailable);
      };

      await expectLater(
        harness.repository.getChannelEpisodes('1200361736'),
        _throwsEpisodeFailure(ChannelEpisodesFailureKind.remoteUnavailable),
      );
    },
  );

  for (final invalid in ['', ' ', 'abc', '0', '-1']) {
    test(
      'rejects invalid collectionId "$invalid" before cache or remote',
      () async {
        final harness = _EpisodeRepositoryHarness();
        await expectLater(
          harness.repository.getChannelEpisodes(invalid),
          _throwsEpisodeFailure(ChannelEpisodesFailureKind.invalidRequest),
        );
        expect(harness.local.episodeCacheReads, isEmpty);
        expect(harness.remote.episodeLookupRequests, isEmpty);
        expect(harness.rss.feedUrlRequests, isEmpty);
      },
    );
  }
}
