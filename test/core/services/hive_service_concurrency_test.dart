import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:moqran/core/services/hive_service.dart';
import 'package:moqran/data/models/podcast_model.dart';

import '../../support/fakes.dart';

class _InMemoryEpisodeHive extends HiveService {
  final Map<String, PodcastModel> records = {};
  final Set<String> favoriteClaims = {};
  final List<String> writeStarted = [];
  final List<String> writeCompleted = [];
  final Map<String, Completer<void>> _nextWriteGates = {};
  bool failNextWrite = false;

  void gateNextWrite(String trackId) {
    _nextWriteGates[trackId] = Completer<void>();
  }

  Completer<void> gateFor(String trackId) => _nextWriteGates[trackId]!;

  Future<void> waitForStartedWrites(int count) async {
    while (writeStarted.length < count) {
      await Future<void>.delayed(Duration.zero);
    }
  }

  @override
  PodcastModel? readEpisodeRecord(String trackId) => records[trackId];

  @override
  List<PodcastModel> readAllEpisodeRecords() => records.values.toList();

  @override
  bool hasFavoriteEpisodeClaim(String trackId) {
    return favoriteClaims.contains(trackId);
  }

  @override
  Future<void> writeEpisodeRecord(
    String trackId,
    PodcastModel record, {
    EpisodeMutationKind kind = EpisodeMutationKind.upsert,
  }) async {
    writeStarted.add('${kind.name}:$trackId');
    final gate = _nextWriteGates[trackId];
    if (gate != null) {
      await gate.future;
      _nextWriteGates.remove(trackId);
    }
    if (failNextWrite) {
      failNextWrite = false;
      throw StateError('injected write failure for $trackId');
    }
    records[trackId] = record;
    writeCompleted.add('${kind.name}:$trackId');
  }

  @override
  Future<void> deleteEpisodeRecord(String trackId) async {
    writeStarted.add('delete:$trackId');
    records.remove(trackId);
    writeCompleted.add('delete:$trackId');
  }
}

PodcastModel _episode(
  String id, {
  String title = 'Episode',
  int lastPosition = 0,
  DateTime? lastPlayedAt,
}) {
  return samplePodcast(id).copyWith(
    trackName: title,
    previewUrl: 'https://example.test/$id.mp3',
    lastPosition: lastPosition,
    lastPlayedAt: lastPlayedAt,
  );
}

void main() {
  late _InMemoryEpisodeHive hive;
  late Object attemptToken;

  setUp(() {
    hive = _InMemoryEpisodeHive();
    attemptToken = Object();
  });

  test(
    'failed first playback rollback keeps download metadata created afterward',
    () async {
      final episode = _episode('episode-a', lastPosition: 7);
      await hive.recordPlaybackHistory(episode, ownerToken: attemptToken);
      expect(hive.records['episode-a']?.lastPlayedAt, isNotNull);

      final downloadedAt = DateTime(2026, 2, 3, 4, 5);
      await hive.saveDownload(
        episode.copyWith(trackName: 'Downloaded title'),
        localFilePath: '/downloads/episode-a.mp3',
      );
      hive.records['episode-a'] = hive.records['episode-a']!.copyWith(
        downloadedAt: downloadedAt,
      );

      final rolledBack = await hive.rollbackPlaybackHistory(
        'episode-a',
        ownerToken: attemptToken,
      );

      expect(rolledBack, isTrue);
      final retained = hive.records['episode-a'];
      expect(retained, isNotNull);
      expect(retained!.isDownloaded, isTrue);
      expect(retained.localFilePath, '/downloads/episode-a.mp3');
      expect(retained.downloadedAt, downloadedAt);
      expect(retained.trackName, 'Downloaded title');
      expect(retained.lastPosition, 7);
      expect(retained.lastPlayedAt, isNull);
      expect(hive.writeCompleted.last, 'rollback:episode-a');
    },
  );

  test(
    'failed rollback keeps newer download cache and externally written position',
    () async {
      final previous = _episode(
        'episode-b',
        title: 'Old title',
        lastPosition: 5,
        lastPlayedAt: DateTime(2026, 1, 1),
      );
      hive.records['episode-b'] = previous;
      await hive.recordPlaybackHistory(
        previous.copyWith(trackName: 'Playback title'),
        ownerToken: attemptToken,
      );

      final downloadedAt = DateTime(2026, 2, 3);
      await hive.saveDownload(
        previous.copyWith(trackName: 'Download title'),
        localFilePath: '/downloads/episode-b.mp3',
      );
      await hive.updateCachedAudioPath(
        'episode-b',
        '/cache/episode-b.mp3',
        playbackOwnerToken: attemptToken,
        canWrite: () => true,
      );
      // External/legacy position writer: not owned by the failed attempt.
      await hive.updateLastPosition('episode-b', 37);

      final rolledBack = await hive.rollbackPlaybackHistory(
        'episode-b',
        ownerToken: attemptToken,
      );

      expect(rolledBack, isTrue);
      final latest = hive.records['episode-b']!;
      expect(latest.isDownloaded, isTrue);
      expect(latest.localFilePath, '/downloads/episode-b.mp3');
      expect(latest.cachedAudioPath, '/cache/episode-b.mp3');
      expect(latest.lastPosition, 37);
      expect(latest.trackName, 'Download title');
      expect(latest.lastPlayedAt, previous.lastPlayedAt);
      expect(latest.downloadedAt, isNotNull);
      expect(latest.downloadedAt, isNot(downloadedAt));
    },
  );

  test(
    'late rollback cannot erase newer successful playback history',
    () async {
      final first = _episode('episode-c', title: 'Old playback');
      final second = _episode('episode-c', title: 'New successful playback');
      final newerToken = Object();
      await hive.recordPlaybackHistory(first, ownerToken: attemptToken);
      await hive.saveDownload(first, localFilePath: '/downloads/episode-c.mp3');
      await hive.recordPlaybackHistory(
        second,
        ownerToken: newerToken,
        lastPositionOverride: 22,
      );
      final beforeRollback = hive.records['episode-c']!;

      final oldRollback = await hive.rollbackPlaybackHistory(
        'episode-c',
        ownerToken: attemptToken,
      );

      expect(oldRollback, isFalse);
      expect(hive.records['episode-c'], same(beforeRollback));
      expect(hive.records['episode-c']!.trackName, 'New successful playback');
      expect(hive.records['episode-c']!.lastPosition, 22);
      expect(hive.records['episode-c']!.isDownloaded, isTrue);
      expect(hive.records['episode-c']!.lastPlayedAt, isNotNull);

      final currentRollback = await hive.rollbackPlaybackHistory(
        'episode-c',
        ownerToken: newerToken,
      );
      expect(currentRollback, isTrue);
      expect(hive.records['episode-c']!.lastPosition, first.lastPosition);
      expect(hive.records['episode-c']!.isDownloaded, isTrue);
    },
  );

  test(
    'current owner rollback uses history baseline captured inside its lock',
    () async {
      final firstToken = Object();
      final successful = _episode(
        'episode-c2',
        title: 'Successful prior history',
        lastPosition: 18,
      );
      await hive.recordPlaybackHistory(successful, ownerToken: firstToken);
      await hive.updateLastPosition('episode-c2', 31, writerToken: firstToken);
      final beforeFailedWrite = hive.records['episode-c2']!;
      expect(beforeFailedWrite.lastPosition, 31);

      await hive.recordPlaybackHistory(
        _episode('episode-c2', title: 'Failed later attempt'),
        ownerToken: attemptToken,
      );
      final rolledBack = await hive.rollbackPlaybackHistory(
        'episode-c2',
        ownerToken: attemptToken,
      );

      expect(rolledBack, isTrue);
      expect(
        hive.records['episode-c2']!.lastPlayedAt,
        beforeFailedWrite.lastPlayedAt,
      );
      expect(
        hive.records['episode-c2']!.lastPosition,
        beforeFailedWrite.lastPosition,
      );
    },
  );

  test(
    'same-track rollback restores prior history ownership to active attempt',
    () async {
      final olderToken = Object();
      final episode = _episode('episode-c3', lastPosition: 8);
      await hive.recordPlaybackHistory(episode, ownerToken: olderToken);
      final olderRecord = hive.records['episode-c3']!;
      await hive.updateLastPosition('episode-c3', 16, writerToken: olderToken);
      await hive.recordPlaybackHistory(
        _episode('episode-c3', title: 'Failed same-track replay'),
        ownerToken: attemptToken,
        lastPositionOverride: 0,
      );

      final rolledBack = await hive.rollbackPlaybackHistory(
        'episode-c3',
        ownerToken: attemptToken,
        restoreOwnerToken: olderToken,
      );

      expect(rolledBack, isTrue);
      expect(
        hive.records['episode-c3']!.lastPlayedAt,
        olderRecord.lastPlayedAt,
      );
      expect(hive.records['episode-c3']!.lastPosition, 16);
      await hive.updateLastPosition('episode-c3', 19, writerToken: olderToken);
      expect(hive.records['episode-c3']!.lastPosition, 19);
      expect(hive.writeCompleted.last, 'position:episode-c3');
    },
  );

  test(
    'rollback unwinds a deferred failed frame before restoring active owner',
    () async {
      final activeToken = Object();
      final failedToken = Object();
      final newerToken = Object();
      final episode = _episode('episode-c4', lastPosition: 6);
      await hive.recordPlaybackHistory(episode, ownerToken: activeToken);
      final activeRecord = hive.records['episode-c4']!;
      await hive.recordPlaybackHistory(
        _episode('episode-c4', title: 'Failed middle attempt'),
        ownerToken: failedToken,
        lastPositionOverride: 14,
      );
      await hive.recordPlaybackHistory(
        _episode('episode-c4', title: 'Newer attempt'),
        ownerToken: newerToken,
        lastPositionOverride: 21,
      );

      final fencedCleanup = await hive.rollbackPlaybackHistory(
        'episode-c4',
        ownerToken: failedToken,
      );
      expect(fencedCleanup, isFalse);
      expect(hive.records['episode-c4']!.lastPosition, 21);

      final rolledBack = await hive.rollbackPlaybackHistory(
        'episode-c4',
        ownerToken: newerToken,
        restoreOwnerToken: activeToken,
      );

      expect(rolledBack, isTrue);
      expect(
        hive.records['episode-c4']!.lastPlayedAt,
        activeRecord.lastPlayedAt,
      );
      expect(hive.records['episode-c4']!.lastPosition, 6);
      await hive.updateLastPosition('episode-c4', 27, writerToken: activeToken);
      expect(hive.records['episode-c4']!.lastPosition, 27);
      expect(hive.writeCompleted.last, 'position:episode-c4');
    },
  );

  test(
    'same-track playback and download mutations use one FIFO lock',
    () async {
      final episode = _episode('episode-d', lastPosition: 11);
      hive.gateNextWrite('episode-d');
      final history = hive.recordPlaybackHistory(
        episode,
        ownerToken: attemptToken,
      );
      await hive.waitForStartedWrites(1);

      final download = hive.saveDownload(
        episode.copyWith(trackName: 'Download title'),
        localFilePath: '/downloads/episode-d.mp3',
      );
      await Future<void>.delayed(Duration.zero);
      expect(hive.writeStarted, ['playbackHistory:episode-d']);
      expect(hive.records.containsKey('episode-d'), isFalse);

      hive.gateFor('episode-d').complete();
      final written = await Future.wait<Object?>([history, download]);
      expect(written, hasLength(2));
      expect(hive.writeStarted, [
        'playbackHistory:episode-d',
        'upsert:episode-d',
      ]);
      expect(hive.writeCompleted, [
        'playbackHistory:episode-d',
        'upsert:episode-d',
      ]);
      final latest = hive.records['episode-d']!;
      expect(latest.lastPlayedAt, isNotNull);
      expect(latest.lastPosition, 11);
      expect(latest.isDownloaded, isTrue);
      expect(latest.localFilePath, '/downloads/episode-d.mp3');
      expect(latest.trackName, 'Download title');
    },
  );

  test('different track IDs remain independently writable', () async {
    final first = _episode('episode-e');
    final second = _episode('episode-f');
    hive.gateNextWrite('episode-e');
    final blocked = hive.recordPlaybackHistory(first, ownerToken: attemptToken);
    await hive.waitForStartedWrites(1);

    await hive.saveDownload(second, localFilePath: '/downloads/episode-f.mp3');
    expect(hive.records.containsKey('episode-e'), isFalse);
    expect(hive.records['episode-f']?.isDownloaded, isTrue);
    expect(hive.writeCompleted, ['upsert:episode-f']);

    hive.gateFor('episode-e').complete();
    await blocked;
    expect(hive.records['episode-e']?.lastPlayedAt, isNotNull);
    expect(hive.writeCompleted, [
      'upsert:episode-f',
      'playbackHistory:episode-e',
    ]);
  });

  test(
    'failed same-track write releases FIFO queue for next mutation',
    () async {
      final episode = _episode('episode-g', title: 'Failed history');
      hive.gateNextWrite('episode-g');
      final failed = hive.recordPlaybackHistory(
        episode,
        ownerToken: attemptToken,
      );
      await hive.waitForStartedWrites(1);
      final next = hive.saveDownload(
        _episode('episode-g', title: 'Successful download'),
        localFilePath: '/downloads/episode-g.mp3',
      );
      hive.failNextWrite = true;
      hive.gateFor('episode-g').complete();

      await expectLater(failed, throwsA(isA<StateError>()));
      await next;
      expect(hive.writeStarted, [
        'playbackHistory:episode-g',
        'upsert:episode-g',
      ]);
      final latest = hive.records['episode-g']!;
      expect(latest.trackName, 'Successful download');
      expect(latest.isDownloaded, isTrue);
      expect(latest.lastPlayedAt, isNull);

      await hive.updateLastPosition('episode-g', 44);
      expect(hive.records['episode-g']?.lastPosition, 44);
      expect(hive.writeCompleted.last, 'position:episode-g');
    },
  );

  test('stale cache path completion is fenced after rollback', () async {
    final episode = _episode('episode-h');
    await hive.recordPlaybackHistory(episode, ownerToken: attemptToken);
    await hive.rollbackPlaybackHistory('episode-h', ownerToken: attemptToken);
    expect(hive.records.containsKey('episode-h'), isFalse);

    final updated = await hive.updateCachedAudioPath(
      'episode-h',
      '/cache/obsolete.mp3',
      playbackOwnerToken: attemptToken,
      canWrite: () => true,
    );
    expect(updated, isFalse);
    expect(hive.records.containsKey('episode-h'), isFalse);
    expect(
      hive.writeStarted.where((item) => item.startsWith('cached')),
      isEmpty,
    );
  });
}
