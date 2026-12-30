import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moqran/core/services/download_file_service.dart';
import 'package:moqran/core/services/hive_service.dart';
import 'package:moqran/data/data_sources/podcast_local_data_source.dart';
import 'package:moqran/data/data_sources/podcast_remote_data_source.dart';
import 'package:moqran/data/models/podcast_model.dart';
import 'package:moqran/data/repositories/podcast_repository.dart';
import 'package:moqran/providers/app_providers.dart';
import 'package:moqran/providers/download_provider.dart';
import 'package:moqran/providers/favorites_provider.dart';

import '../../support/fakes.dart';

class _CrossFeatureHive extends HiveService {
  final Map<String, PodcastModel> records = {};
  final Set<String> favoriteIds = {};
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
  bool hasFavoriteEpisodeClaim(String trackId) => favoriteIds.contains(trackId);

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

  // The production methods use a private Hive box for favorite IDs. These
  // overrides replace only that index storage; episode writes still execute
  // through the real generic upsert and shared coordinator above.
  @override
  Future<void> addToFavorites(PodcastModel podcast) async {
    await upsertEpisode(podcast);
    favoriteIds.add(podcast.trackId);
  }

  @override
  Future<void> removeFromFavorites(String trackId) async {
    favoriteIds.remove(trackId);
  }

  @override
  bool isFavorite(String trackId) => favoriteIds.contains(trackId);

  @override
  List<PodcastModel> getAllFavorites() {
    final favorites = favoriteIds
        .map(readEpisodeRecord)
        .whereType<PodcastModel>()
        .toList();
    favorites.sort((a, b) => b.lastModified.compareTo(a.lastModified));
    return favorites;
  }
}

class _MemoryDownloadFileSystem implements DownloadFileSystem {
  final Map<String, List<int>> files = {};
  int _temporarySequence = 0;

  @override
  Future<String> getApplicationDocumentsPath() async => '/app';

  @override
  Future<void> ensureDirectory(String path) async {}

  @override
  Future<String> reserveTemporaryPath(String finalPath) async {
    final path = '$finalPath.${_temporarySequence++}.part';
    files[path] = <int>[];
    return path;
  }

  @override
  Future<bool> exists(String path) async => files.containsKey(path);

  @override
  Future<int> length(String path) async => files[path]!.length;

  @override
  Future<List<int>> readPrefix(String path, int maxBytes) async {
    return files[path]!.take(maxBytes).toList();
  }

  @override
  Future<void> rename(String sourcePath, String destinationPath) async {
    files[destinationPath] = files.remove(sourcePath)!;
  }

  @override
  Future<void> deleteIfExists(String path) async {
    files.remove(path);
  }
}

class _MemoryDownloadTransfer implements DownloadTransferClient {
  _MemoryDownloadTransfer(this.fileSystem);

  final _MemoryDownloadFileSystem fileSystem;
  int calls = 0;

  @override
  Future<DownloadTransferResult> download({
    required String url,
    required String destinationPath,
    required CancelToken cancelToken,
    void Function(int received, int? total)? onReceiveProgress,
  }) async {
    calls++;
    final bytes = utf8.encode('audio-bytes-for-$url');
    fileSystem.files[destinationPath] = List<int>.of(bytes);
    onReceiveProgress?.call(bytes.length, bytes.length);
    return DownloadTransferResult(
      statusCode: 200,
      expectedContentLength: bytes.length,
      contentType: 'audio/mpeg',
    );
  }
}

PodcastModel _episode(String id, {int lastPosition = 0}) {
  return samplePodcast(id).copyWith(
    trackName: 'Episode $id',
    artistName: 'Podcast $id',
    previewUrl: 'https://example.test/$id.mp3',
    lastPosition: lastPosition,
  );
}

void main() {
  late _CrossFeatureHive hive;
  late _MemoryDownloadFileSystem fileSystem;
  late _MemoryDownloadTransfer transfer;
  late Dio dio;
  late DownloadNotifier downloads;
  late FavoritesNotifier favorites;

  setUp(() {
    hive = _CrossFeatureHive();
    fileSystem = _MemoryDownloadFileSystem();
    transfer = _MemoryDownloadTransfer(fileSystem);
    dio = Dio();
    downloads = DownloadNotifier(
      hiveService: hive,
      dio: dio,
      transferClient: transfer,
      fileSystem: fileSystem,
    );
    favorites = FavoritesNotifier(hiveService: hive);
  });

  tearDown(() {
    downloads.dispose();
    favorites.dispose();
    dio.close();
  });

  test(
    '1 download metadata and playback position merge on same track',
    () async {
      final episode = _episode('download-position');
      hive.gateNextWrite(episode.trackId);
      final download = downloads.downloadEpisode(episode);
      await hive.waitForStartedWrites(1);
      final position = hive.updateLastPosition(episode.trackId, 44);
      await Future<void>.delayed(Duration.zero);

      expect(hive.writeStarted, ['upsert:download-position']);
      expect(hive.records, isEmpty);
      hive.gateFor(episode.trackId).complete();
      await Future.wait([download, position]);

      expect(hive.writeCompleted, [
        'upsert:download-position',
        'position:download-position',
      ]);
      final record = hive.records['download-position']!;
      expect(record.isDownloaded, isTrue);
      expect(record.localFilePath, isNotNull);
      expect(record.downloadedAt, isNotNull);
      expect(record.lastPosition, 44);
      expect(downloads.state.single.localFilePath, record.localFilePath);
    },
  );

  test(
    '2 download metadata preserves playback history on same track',
    () async {
      final episode = _episode('download-history');
      final token = Object();
      hive.gateNextWrite(episode.trackId);
      final history = hive.recordPlaybackHistory(episode, ownerToken: token);
      await hive.waitForStartedWrites(1);
      final download = downloads.downloadEpisode(episode);
      await Future<void>.delayed(Duration.zero);

      expect(hive.writeStarted, ['playbackHistory:download-history']);
      hive.gateFor(episode.trackId).complete();
      await Future.wait([history, download]);

      expect(hive.writeCompleted, [
        'playbackHistory:download-history',
        'upsert:download-history',
      ]);
      final record = hive.records['download-history']!;
      expect(record.isDownloaded, isTrue);
      expect(record.localFilePath, isNotNull);
      expect(record.lastPlayedAt, isNotNull);
      expect(record.lastPosition, 0);
    },
  );

  test(
    '3 favorite toggle queues with playback history and preserves metadata',
    () async {
      final episode = _episode('favorite-history', lastPosition: 12);
      await hive.saveDownload(
        episode,
        localFilePath: '/downloads/favorite.mp3',
      );
      hive.writeStarted.clear();
      hive.writeCompleted.clear();
      final token = Object();
      hive.gateNextWrite(episode.trackId);
      final history = hive.recordPlaybackHistory(episode, ownerToken: token);
      await hive.waitForStartedWrites(1);
      final favorite = favorites.toggleFavorite(
        episode.copyWith(trackName: 'Favorite metadata refresh'),
      );
      await Future<void>.delayed(Duration.zero);

      expect(hive.writeStarted, ['playbackHistory:favorite-history']);
      hive.gateFor(episode.trackId).complete();
      await Future.wait([history, favorite]);

      expect(hive.writeCompleted, [
        'playbackHistory:favorite-history',
        'upsert:favorite-history',
      ]);
      final record = hive.records['favorite-history']!;
      expect(hive.isFavorite(episode.trackId), isTrue);
      expect(favorites.state.single.trackId, episode.trackId);
      expect(record.lastPlayedAt, isNotNull);
      expect(record.lastPosition, 12);
      expect(record.isDownloaded, isTrue);
      expect(record.localFilePath, '/downloads/favorite.mp3');
      expect(record.trackName, 'Favorite metadata refresh');
    },
  );

  test(
    '4 download deletion clears download fields and keeps playback/favorite',
    () async {
      final tempDirectory = await Directory.systemTemp.createTemp(
        'moqran_cross_feature_',
      );
      addTearDown(() => tempDirectory.delete(recursive: true));
      final episode = _episode('delete-download');
      final file = File(
        '${tempDirectory.path}${Platform.pathSeparator}episode.mp3',
      );
      await file.writeAsBytes([1, 2, 3]);
      await hive.saveDownload(episode, localFilePath: file.path);
      final token = Object();
      await hive.recordPlaybackHistory(episode, ownerToken: token);
      await hive.updateLastPosition(episode.trackId, 37);
      await hive.updateCachedAudioPath(
        episode.trackId,
        '/cache/delete-download.mp3',
        playbackOwnerToken: token,
        canWrite: () => true,
      );
      await favorites.toggleFavorite(episode);
      expect(hive.records[episode.trackId]!.isDownloaded, isTrue);
      expect(await file.exists(), isTrue);

      await downloads.removeDownload(episode.trackId);

      final record = hive.records[episode.trackId]!;
      expect(await file.exists(), isFalse);
      expect(record.isDownloaded, isFalse);
      expect(record.localFilePath, isNull);
      expect(record.downloadedAt, isNull);
      expect(record.lastPosition, 37);
      expect(record.lastPlayedAt, isNotNull);
      expect(record.cachedAudioPath, '/cache/delete-download.mp3');
      expect(hive.isFavorite(episode.trackId), isTrue);
      expect(favorites.state.single.trackId, episode.trackId);
      expect(downloads.state, isEmpty);
    },
  );

  test(
    '5 failed rollback retains download favorite cache and newer position',
    () async {
      final episode = _episode('failed-rollback');
      final token = Object();
      await hive.recordPlaybackHistory(episode, ownerToken: token);
      await downloads.downloadEpisode(episode);
      await favorites.toggleFavorite(episode);
      await hive.updateCachedAudioPath(
        episode.trackId,
        '/cache/failed-rollback.mp3',
        playbackOwnerToken: token,
        canWrite: () => true,
      );
      await hive.updateLastPosition(episode.trackId, 29);

      final rolledBack = await hive.rollbackPlaybackHistory(
        episode.trackId,
        ownerToken: token,
      );

      expect(rolledBack, isTrue);
      final record = hive.records[episode.trackId]!;
      expect(record.lastPlayedAt, isNull);
      expect(record.lastPosition, 29);
      expect(record.isDownloaded, isTrue);
      expect(record.localFilePath, isNotNull);
      expect(record.cachedAudioPath, '/cache/failed-rollback.mp3');
      expect(hive.isFavorite(episode.trackId), isTrue);
      expect(favorites.state.single.trackId, episode.trackId);
      expect(downloads.state.single.trackId, episode.trackId);
    },
  );

  test(
    '7 cache path, download metadata and position preserve all fields',
    () async {
      final episode = _episode('cache-interleave', lastPosition: 9);
      final token = Object();
      await hive.recordPlaybackHistory(episode, ownerToken: token);
      hive.writeStarted.clear();
      hive.writeCompleted.clear();
      hive.gateNextWrite(episode.trackId);
      final cacheWrite = hive.updateCachedAudioPath(
        episode.trackId,
        '/cache/cache-interleave.mp3',
        playbackOwnerToken: token,
        canWrite: () => true,
      );
      await hive.waitForStartedWrites(1);
      final download = downloads.downloadEpisode(episode);
      final position = hive.updateLastPosition(episode.trackId, 55);
      await Future<void>.delayed(Duration.zero);

      expect(hive.writeStarted.last, 'cachedAudioPath:cache-interleave');
      hive.gateFor(episode.trackId).complete();
      expect(await cacheWrite, isTrue);
      await Future.wait([download, position]);

      expect(hive.writeCompleted, [
        'cachedAudioPath:cache-interleave',
        'position:cache-interleave',
        'upsert:cache-interleave',
      ]);
      final record = hive.records['cache-interleave']!;
      expect(record.cachedAudioPath, '/cache/cache-interleave.mp3');
      expect(record.isDownloaded, isTrue);
      expect(record.localFilePath, isNotNull);
      expect(record.lastPosition, 55);
      expect(record.lastPlayedAt, isNotNull);
    },
  );

  test(
    '10 failed download metadata releases queue for favorite then retry',
    () async {
      final episode = _episode('error-recovery');
      hive.failNextWrite = true;

      await expectLater(
        downloads.downloadEpisode(episode),
        throwsA(isA<StateError>()),
      );
      expect(hive.records, isEmpty);
      expect(downloads.state, isEmpty);
      expect(transfer.calls, 1);

      await favorites.toggleFavorite(episode);
      expect(hive.isFavorite(episode.trackId), isTrue);
      expect(hive.records[episode.trackId]?.isDownloaded, isNot(isTrue));

      await downloads.downloadEpisode(episode);
      final record = hive.records[episode.trackId]!;
      expect(transfer.calls, 1);
      expect(record.isDownloaded, isTrue);
      expect(record.localFilePath, isNotNull);
      expect(record.trackId, episode.trackId);
      expect(hive.isFavorite(episode.trackId), isTrue);
      expect(downloads.state.single.trackId, episode.trackId);
      expect(favorites.state.single.trackId, episode.trackId);
    },
  );

  test('11 root providers use one injected HiveService coordinator', () async {
    final episode = _episode('providers');
    await hive.saveDownload(episode, localFilePath: '/downloads/providers.mp3');
    hive.writeStarted.clear();
    hive.writeCompleted.clear();
    final container = ProviderContainer(
      overrides: [hiveServiceProvider.overrideWithValue(hive)],
    );
    addTearDown(container.dispose);

    expect(identical(container.read(hiveServiceProvider), hive), isTrue);
    final providerDownloads = container.read(downloadNotifierProvider.notifier);
    final providerFavorites = container.read(
      favoritesNotifierProvider.notifier,
    );
    final repository = container.read(podcastRepositoryProvider);
    expect(providerDownloads.isDownloaded(episode.trackId), isTrue);

    final token = Object();
    hive.gateNextWrite(episode.trackId);
    final history = hive.recordPlaybackHistory(episode, ownerToken: token);
    await hive.waitForStartedWrites(1);
    final position = repository.updateLastPosition(episode.trackId, 61);
    final favorite = providerFavorites.toggleFavorite(episode);
    await Future<void>.delayed(Duration.zero);
    expect(hive.writeStarted, ['playbackHistory:providers']);
    hive.gateFor(episode.trackId).complete();
    await Future.wait([history, position, favorite]);

    expect(hive.writeCompleted, [
      'playbackHistory:providers',
      'position:providers',
      'upsert:providers',
    ]);
    final record = hive.records[episode.trackId]!;
    expect(record.isDownloaded, isTrue);
    expect(record.localFilePath, '/downloads/providers.mp3');
    expect(record.lastPosition, 61);
    expect(record.lastPlayedAt, isNotNull);
    expect(hive.isFavorite(episode.trackId), isTrue);
    expect(providerFavorites.state.single.trackId, episode.trackId);
  });

  test(
    '12 legacy repository position and history wait on shared FIFO',
    () async {
      final episode = _episode('legacy');
      final remoteDio = Dio();
      addTearDown(remoteDio.close);
      final localDataSource = PodcastLocalDataSourceImpl(hiveService: hive);
      final repository = PodcastRepositoryImpl(
        remoteDataSource: PodcastRemoteDataSourceImpl(dio: remoteDio),
        localDataSource: localDataSource,
      );
      await hive.saveDownload(episode, localFilePath: '/downloads/legacy.mp3');
      hive.writeStarted.clear();
      hive.writeCompleted.clear();
      final token = Object();
      hive.gateNextWrite(episode.trackId);
      final history = hive.recordPlaybackHistory(episode, ownerToken: token);
      await hive.waitForStartedWrites(1);

      final position = repository.updateLastPosition(episode.trackId, 52);
      final recent = repository.saveRecentlyPlayed(
        episode.copyWith(trackName: 'Legacy history refresh'),
      );
      await Future<void>.delayed(Duration.zero);
      expect(hive.writeStarted, ['playbackHistory:legacy']);

      hive.gateFor(episode.trackId).complete();
      await Future.wait([history, position, recent]);

      expect(hive.writeCompleted, [
        'playbackHistory:legacy',
        'position:legacy',
        'upsert:legacy',
      ]);
      final record = hive.records[episode.trackId]!;
      expect(record.lastPosition, 52);
      expect(record.lastPlayedAt, isNotNull);
      expect(record.trackName, 'Legacy history refresh');
      expect(record.isDownloaded, isTrue);
      expect(record.localFilePath, '/downloads/legacy.mp3');
      expect(
        (await repository.getRecentlyPlayed()).single.trackId,
        episode.trackId,
      );
    },
  );
}
