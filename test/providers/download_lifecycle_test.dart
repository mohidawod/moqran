import 'dart:async';
import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moqran/core/models/download_task.dart';
import 'package:moqran/core/services/download_file_service.dart';
import 'package:moqran/core/services/hive_service.dart';
import 'package:moqran/data/models/podcast_model.dart';
import 'package:moqran/providers/download_provider.dart';

import '../support/fakes.dart';

class _LifecycleFileSystem implements DownloadFileSystem {
  final Map<String, List<int>> files = {};
  final List<String> deletedPaths = [];
  int _temporarySequence = 0;
  Completer<void>? pathGate;
  Completer<void>? prefixGate;
  Completer<void>? prefixStarted;
  Completer<void>? renameGate;
  Completer<void>? renameStarted;

  @override
  Future<String> getApplicationDocumentsPath() async {
    final gate = pathGate;
    if (gate != null) {
      pathGate = null;
      await gate.future;
    }
    return '/app';
  }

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
    final gate = prefixGate;
    if (gate != null) {
      prefixGate = null;
      prefixStarted?.complete();
      await gate.future;
    }
    return files[path]!.take(maxBytes).toList();
  }

  @override
  Future<void> rename(String sourcePath, String destinationPath) async {
    final gate = renameGate;
    if (gate != null) {
      renameGate = null;
      renameStarted?.complete();
      await gate.future;
    }
    files[destinationPath] = files.remove(sourcePath)!;
  }

  @override
  Future<void> deleteIfExists(String path) async {
    if (files.remove(path) != null) deletedPaths.add(path);
  }
}

typedef _TransferHandler =
    Future<DownloadTransferResult> Function(
      String url,
      String destinationPath,
      CancelToken cancelToken,
      void Function(int received, int? total)? onReceiveProgress,
    );

class _LifecycleTransfer implements DownloadTransferClient {
  _LifecycleTransfer(this.fileSystem, this.handler);

  final _LifecycleFileSystem fileSystem;
  _TransferHandler handler;
  final List<String> urls = [];
  final List<String> destinations = [];
  final List<CancelToken> tokens = [];
  final List<void Function(int received, int? total)?> progressCallbacks = [];

  int get calls => urls.length;

  @override
  Future<DownloadTransferResult> download({
    required String url,
    required String destinationPath,
    required CancelToken cancelToken,
    void Function(int received, int? total)? onReceiveProgress,
  }) {
    urls.add(url);
    destinations.add(destinationPath);
    tokens.add(cancelToken);
    progressCallbacks.add(onReceiveProgress);
    return handler(url, destinationPath, cancelToken, onReceiveProgress);
  }
}

class _LifecycleHive extends HiveService {
  final Map<String, PodcastModel> records = {};
  int saveCalls = 0;
  Completer<void>? saveGate;
  Completer<void>? saveStarted;
  bool failNextSave = false;

  @override
  PodcastModel? readEpisodeRecord(String trackId) => records[trackId];

  @override
  List<PodcastModel> readAllEpisodeRecords() => records.values.toList();

  @override
  Future<void> writeEpisodeRecord(
    String trackId,
    PodcastModel record, {
    EpisodeMutationKind kind = EpisodeMutationKind.upsert,
  }) async {
    if (kind == EpisodeMutationKind.upsert && record.isDownloaded) {
      saveCalls++;
      final gate = saveGate;
      if (gate != null) {
        saveGate = null;
        saveStarted?.complete();
        await gate.future;
      }
      if (failNextSave) {
        failNextSave = false;
        throw StateError('injected Hive metadata failure');
      }
    }
    records[trackId] = record;
  }
}

const _urlA = 'https://example.test/lifecycle-a.mp3';
const _urlB = 'https://example.test/lifecycle-b.mp3';

PodcastModel _episode(String id, String url) {
  return samplePodcast(id).copyWith(trackName: 'Episode $id', previewUrl: url);
}

String _finalFor(String url) {
  return '/app/downloads/${md5.convert(utf8.encode(url))}.mp3';
}

void main() {
  late _LifecycleFileSystem fileSystem;
  late _LifecycleTransfer transfer;
  late _LifecycleHive hive;
  late DownloadNotifier notifier;

  Future<DownloadTransferResult> writeBytes(
    String destinationPath,
    String value, {
    int? expectedLength,
    int statusCode = 200,
    void Function(int received, int? total)? onReceiveProgress,
  }) async {
    final bytes = utf8.encode(value);
    fileSystem.files[destinationPath] = List<int>.of(bytes);
    onReceiveProgress?.call(bytes.length, expectedLength);
    return DownloadTransferResult(
      statusCode: statusCode,
      expectedContentLength: expectedLength,
      contentType: 'audio/mpeg',
    );
  }

  Future<DownloadTransferResult> defaultDownload(
    String url,
    String destinationPath,
    CancelToken token,
    void Function(int received, int? total)? progress,
  ) {
    final bytes = utf8.encode('lifecycle-audio-$url');
    return writeBytes(
      destinationPath,
      'lifecycle-audio-$url',
      expectedLength: bytes.length,
      onReceiveProgress: progress,
    );
  }

  setUp(() {
    fileSystem = _LifecycleFileSystem();
    transfer = _LifecycleTransfer(fileSystem, defaultDownload);
    hive = _LifecycleHive();
    var tick = 0;
    notifier = DownloadNotifier(
      hiveService: hive,
      dio: Dio(),
      transferClient: transfer,
      fileSystem: fileSystem,
      clock: () => DateTime(2026, 3, 1).add(Duration(seconds: tick++)),
    );
  });

  tearDown(() {
    notifier.dispose();
  });

  Future<void> waitUntil(bool Function() condition) async {
    var checks = 0;
    while (!condition()) {
      await Future<void>.delayed(Duration.zero);
      checks++;
      if (checks > 10000) {
        throw StateError('Controlled condition was not reached.');
      }
    }
  }

  Future<void> expectCancelled(Future<void> future) {
    return expectLater(future, throwsA(isA<DownloadTaskCancelledException>()));
  }

  test(
    '1 initial task emits queued then downloading with stable identity',
    () async {
      final started = Completer<void>();
      final gate = Completer<void>();
      final episode = _episode('initial', _urlA);
      transfer.handler = (url, destination, token, progress) async {
        started.complete();
        await gate.future;
        return writeBytes(
          destination,
          'initial-audio',
          expectedLength: utf8.encode('initial-audio').length,
          onReceiveProgress: progress,
        );
      };
      final observed = <DownloadTaskSnapshot>[];
      notifier.taskListenable.addListener(() {
        final snapshot = notifier.taskFor('initial');
        if (snapshot != null &&
            (observed.isEmpty ||
                observed.last.status != snapshot.status ||
                observed.last.phase != snapshot.phase ||
                observed.last.attempt != snapshot.attempt)) {
          observed.add(snapshot);
        }
      });

      final future = notifier.downloadEpisode(episode);
      await started.future;
      expect(observed.first.status, DownloadTaskStatus.queued);
      expect(observed[1].status, DownloadTaskStatus.downloading);
      expect(observed[1].phase, DownloadTaskPhase.preparing);
      final active = notifier.taskFor('initial')!;
      expect(active.attempt, 1);
      expect(active.url, _urlA);
      expect(active.finalPath, _finalFor(_urlA));
      expect(active.status, DownloadTaskStatus.downloading);
      expect(active.phase, DownloadTaskPhase.transferring);

      gate.complete();
      await future;
      expect(
        observed.map((item) => item.status).toSet(),
        containsAll([
          DownloadTaskStatus.queued,
          DownloadTaskStatus.downloading,
        ]),
      );
      expect(notifier.taskFor('initial')?.status, DownloadTaskStatus.completed);
    },
  );

  test(
    '2 same track same normalized URL joins the identical active task',
    () async {
      final started = Completer<void>();
      final gate = Completer<void>();
      transfer.handler = (url, destination, token, progress) async {
        started.complete();
        await gate.future;
        return writeBytes(
          destination,
          'joined-audio',
          onReceiveProgress: progress,
        );
      };
      final episode = _episode('join', _urlA);
      final first = notifier.downloadEpisode(episode);
      await started.future;
      final second = notifier.downloadEpisode(episode);

      expect(identical(first, second), isTrue);
      expect(transfer.calls, 1);
      expect(notifier.taskFor('join')?.attempt, 1);
      gate.complete();
      await Future.wait([first, second]);
      expect(notifier.taskFor('join')?.status, DownloadTaskStatus.completed);
    },
  );

  test('3 same track different normalized URL is a typed conflict', () async {
    final started = Completer<void>();
    final gate = Completer<void>();
    transfer.handler = (url, destination, token, progress) async {
      started.complete();
      await gate.future;
      return writeBytes(
        destination,
        'conflict-audio',
        onReceiveProgress: progress,
      );
    };
    final first = notifier.downloadEpisode(_episode('conflict', _urlA));
    await started.future;
    expect(
      () => notifier.downloadEpisode(_episode('conflict', _urlB)),
      throwsA(
        isA<DownloadTaskConflictException>()
            .having((error) => error.activeUrl, 'activeUrl', _urlA)
            .having((error) => error.requestedUrl, 'requestedUrl', _urlB),
      ),
    );
    expect(transfer.calls, 1);
    expect(notifier.taskFor('conflict')?.url, _urlA);
    expect(notifier.taskFor('conflict')?.attempt, 1);
    expect(
      notifier.taskFor('conflict')?.status,
      DownloadTaskStatus.downloading,
    );
    gate.complete();
    await first;
    expect(notifier.taskFor('conflict')?.status, DownloadTaskStatus.completed);
  });

  test(
    '4 progress exposes bytes, percentage and indeterminate unknown total',
    () async {
      final knownGate = Completer<void>();
      final knownProgressSent = Completer<void>();
      final known = _episode('known-progress', _urlA);
      transfer.handler = (url, destination, token, progress) async {
        progress!(50, 100);
        knownProgressSent.complete();
        await knownGate.future;
        return writeBytes(
          destination,
          'k' * 100,
          expectedLength: 100,
          onReceiveProgress: progress,
        );
      };
      final knownFuture = notifier.downloadEpisode(known);
      await knownProgressSent.future;
      var snapshot = notifier.taskFor('known-progress')!;
      expect(snapshot.status, DownloadTaskStatus.downloading);
      expect(snapshot.receivedBytes, 50);
      expect(snapshot.totalBytes, 100);
      expect(snapshot.progress, 0.5);
      knownGate.complete();
      await knownFuture;
      expect(
        notifier.taskFor('known-progress')?.status,
        DownloadTaskStatus.completed,
      );

      final unknownGate = Completer<void>();
      final unknownProgressSent = Completer<void>();
      transfer.handler = (url, destination, token, progress) async {
        progress!(40, null);
        unknownProgressSent.complete();
        await unknownGate.future;
        return writeBytes(
          destination,
          'u' * 40,
          expectedLength: null,
          onReceiveProgress: progress,
        );
      };
      final unknownFuture = notifier.downloadEpisode(
        _episode('unknown-progress', _urlB),
      );
      await unknownProgressSent.future;
      snapshot = notifier.taskFor('unknown-progress')!;
      expect(snapshot.receivedBytes, 40);
      expect(snapshot.totalBytes, isNull);
      expect(snapshot.progress, isNull);
      expect(snapshot.status, DownloadTaskStatus.downloading);
      unknownGate.complete();
      await unknownFuture;
      expect(
        notifier.taskFor('unknown-progress')?.status,
        DownloadTaskStatus.completed,
      );
    },
  );

  test(
    '5 completed only after verified promotion and Hive persistence',
    () async {
      final episode = _episode('commit', _urlA);
      final saveGate = Completer<void>();
      hive.saveGate = saveGate;
      hive.saveStarted = Completer<void>();
      final future = notifier.downloadEpisode(episode);
      await hive.saveStarted!.future;

      final finalPath = _finalFor(_urlA);
      final duringSave = notifier.taskFor('commit')!;
      expect(duringSave.status, DownloadTaskStatus.downloading);
      expect(duringSave.phase, DownloadTaskPhase.persistingMetadata);
      expect(fileSystem.files.containsKey(finalPath), isTrue);
      expect(
        fileSystem.files.keys.where((path) => path.endsWith('.part')),
        isEmpty,
      );
      expect(hive.records, isEmpty);
      expect(notifier.state, isEmpty);

      saveGate.complete();
      await future;
      expect(notifier.taskFor('commit')?.status, DownloadTaskStatus.completed);
      expect(notifier.taskFor('commit')?.error, isNull);
      expect(hive.records['commit']?.isDownloaded, isTrue);
      expect(notifier.state.single.trackId, 'commit');
    },
  );

  test(
    '6 metadata failure retains verified final and retry reuses it',
    () async {
      final episode = _episode('metadata-retry', _urlA);
      hive.failNextSave = true;
      final first = notifier.downloadEpisode(episode);
      final firstExpectation = expectLater(first, throwsA(isA<StateError>()));
      await firstExpectation;

      final finalPath = _finalFor(_urlA);
      var snapshot = notifier.taskFor('metadata-retry')!;
      expect(snapshot.status, DownloadTaskStatus.failed);
      expect(snapshot.error?.code, 'metadata');
      expect(snapshot.error?.phase, DownloadTaskPhase.persistingMetadata);
      expect(snapshot.attempt, 1);
      expect(fileSystem.files.containsKey(finalPath), isTrue);
      expect(hive.records, isEmpty);
      expect(notifier.state, isEmpty);
      expect(transfer.calls, 1);

      await notifier.retryDownload(episode);
      snapshot = notifier.taskFor('metadata-retry')!;
      expect(snapshot.status, DownloadTaskStatus.completed);
      expect(snapshot.attempt, 2);
      expect(snapshot.error, isNull);
      expect(transfer.calls, 1);
      expect(hive.records['metadata-retry']?.localFilePath, finalPath);
      expect(notifier.state.single.trackId, 'metadata-retry');
    },
  );

  test(
    '7 cancellation while queued publishes cancelled and starts no transfer',
    () async {
      final episode = _episode('queued-cancel', _urlA);
      DownloadCancelResult? cancelResult;
      var cancelledFromListener = false;
      notifier.taskListenable.addListener(() {
        final snapshot = notifier.taskFor('queued-cancel');
        if (!cancelledFromListener &&
            snapshot?.status == DownloadTaskStatus.queued) {
          cancelledFromListener = true;
          cancelResult = notifier.cancelDownload('queued-cancel');
        }
      });

      final future = notifier.downloadEpisode(episode);
      final expectation = expectCancelled(future);
      await expectation;
      expect(cancelResult, DownloadCancelResult.accepted);
      expect(
        notifier.taskFor('queued-cancel')?.status,
        DownloadTaskStatus.cancelled,
      );
      expect(notifier.taskFor('queued-cancel')?.attempt, 1);
      expect(transfer.calls, 0);
      expect(fileSystem.files, isEmpty);
      expect(hive.saveCalls, 0);
    },
  );

  test(
    '8 cancellation during transfer cleans temp, is idempotent and terminal',
    () async {
      final started = Completer<void>();
      final cancelSeen = Completer<void>();
      final allowCancelledSettle = Completer<void>();
      transfer.handler = (url, destination, token, progress) async {
        started.complete();
        await token.whenCancel;
        cancelSeen.complete();
        await allowCancelledSettle.future;
        throw DioException.requestCancelled(
          requestOptions: RequestOptions(path: url),
          reason: 'controlled cancellation',
        );
      };
      final future = notifier.downloadEpisode(
        _episode('cancel-transfer', _urlA),
      );
      final expectation = expectCancelled(future);
      await started.future;
      expect(
        notifier.taskFor('cancel-transfer')?.status,
        DownloadTaskStatus.downloading,
      );

      expect(
        notifier.cancelDownload('cancel-transfer'),
        DownloadCancelResult.accepted,
      );
      await cancelSeen.future;
      expect(
        notifier.taskFor('cancel-transfer')?.status,
        DownloadTaskStatus.cancelling,
      );
      expect(
        notifier.cancelDownload('cancel-transfer'),
        DownloadCancelResult.alreadyCancelling,
      );
      expect(transfer.tokens.single.isCancelled, isTrue);
      allowCancelledSettle.complete();
      await expectation;

      final snapshot = notifier.taskFor('cancel-transfer')!;
      expect(snapshot.status, DownloadTaskStatus.cancelled);
      expect(snapshot.error?.code, 'cancelled');
      expect(fileSystem.files, isEmpty);
      expect(hive.saveCalls, 0);
      expect(
        notifier.cancelDownload('cancel-transfer'),
        DownloadCancelResult.alreadyCancelled,
      );
    },
  );

  test(
    '9 cancelling one shared destination interest leaves physical transfer',
    () async {
      final started = Completer<void>();
      final gate = Completer<void>();
      transfer.handler = (url, destination, token, progress) async {
        started.complete();
        await gate.future;
        return writeBytes(
          destination,
          'shared-success',
          expectedLength: utf8.encode('shared-success').length,
          onReceiveProgress: progress,
        );
      };
      final futureA = notifier.downloadEpisode(_episode('shared-a', _urlA));
      final expectationA = expectCancelled(futureA);
      await started.future;
      final futureB = notifier.downloadEpisode(_episode('shared-b', _urlA));
      await waitUntil(
        () =>
            notifier.taskFor('shared-b')?.phase ==
            DownloadTaskPhase.transferring,
      );
      expect(transfer.calls, 1);

      expect(
        notifier.cancelDownload('shared-a'),
        DownloadCancelResult.accepted,
      );
      await expectationA;
      expect(transfer.tokens.single.isCancelled, isFalse);
      expect(
        notifier.taskFor('shared-a')?.status,
        DownloadTaskStatus.cancelled,
      );
      expect(
        notifier.taskFor('shared-b')?.status,
        DownloadTaskStatus.downloading,
      );

      gate.complete();
      await futureB;
      expect(
        notifier.taskFor('shared-b')?.status,
        DownloadTaskStatus.completed,
      );
      expect(
        notifier.taskFor('shared-a')?.status,
        DownloadTaskStatus.cancelled,
      );
      expect(notifier.state.map((item) => item.trackId), ['shared-b']);
      expect(hive.saveCalls, 1);
      expect(fileSystem.files.containsKey(_finalFor(_urlA)), isTrue);
    },
  );

  test(
    '10 last shared interest cancellation aborts transfer before promotion',
    () async {
      final started = Completer<void>();
      final cancelSeen = Completer<void>();
      final allowSettle = Completer<void>();
      transfer.handler = (url, destination, token, progress) async {
        started.complete();
        await token.whenCancel;
        cancelSeen.complete();
        await allowSettle.future;
        throw DioException.requestCancelled(
          requestOptions: RequestOptions(path: url),
          reason: 'controlled cancellation',
        );
      };
      final futureA = notifier.downloadEpisode(_episode('last-a', _urlA));
      final expectationA = expectCancelled(futureA);
      await started.future;
      final futureB = notifier.downloadEpisode(_episode('last-b', _urlA));
      final expectationB = expectCancelled(futureB);
      await waitUntil(
        () =>
            notifier.taskFor('last-b')?.phase == DownloadTaskPhase.transferring,
      );
      expect(notifier.cancelDownload('last-a'), DownloadCancelResult.accepted);
      await expectationA;
      expect(transfer.tokens.single.isCancelled, isFalse);
      expect(notifier.cancelDownload('last-b'), DownloadCancelResult.accepted);
      await cancelSeen.future;
      expect(transfer.tokens.single.isCancelled, isTrue);
      expect(notifier.taskFor('last-b')?.status, DownloadTaskStatus.cancelling);
      expect(notifier.taskFor('last-a')?.status, DownloadTaskStatus.cancelled);
      allowSettle.complete();
      await expectationB;

      expect(notifier.taskFor('last-b')?.status, DownloadTaskStatus.cancelled);
      expect(fileSystem.files, isEmpty);
      expect(hive.saveCalls, 0);
      expect(transfer.calls, 1);
    },
  );

  test(
    '11 cancellation during validation before promotion cleans own temp',
    () async {
      final prefixGate = Completer<void>();
      fileSystem.prefixGate = prefixGate;
      fileSystem.prefixStarted = Completer<void>();
      final future = notifier.downloadEpisode(
        _episode('validation-cancel', _urlA),
      );
      final expectation = expectCancelled(future);
      await fileSystem.prefixStarted!.future;
      expect(
        notifier.taskFor('validation-cancel')?.phase,
        DownloadTaskPhase.transferring,
      );
      expect(
        notifier.cancelDownload('validation-cancel'),
        DownloadCancelResult.accepted,
      );
      expect(
        notifier.taskFor('validation-cancel')?.status,
        DownloadTaskStatus.cancelling,
      );
      prefixGate.complete();
      await expectation;

      expect(
        notifier.taskFor('validation-cancel')?.status,
        DownloadTaskStatus.cancelled,
      );
      expect(fileSystem.files, isEmpty);
      expect(hive.saveCalls, 0);
    },
  );

  test(
    '12 cancellation after promotion is too late and metadata persists',
    () async {
      final saveGate = Completer<void>();
      hive.saveGate = saveGate;
      hive.saveStarted = Completer<void>();
      final future = notifier.downloadEpisode(_episode('too-late', _urlA));
      await hive.saveStarted!.future;
      expect(
        notifier.taskFor('too-late')?.phase,
        DownloadTaskPhase.persistingMetadata,
      );
      expect(notifier.cancelDownload('too-late'), DownloadCancelResult.tooLate);
      expect(
        notifier.taskFor('too-late')?.status,
        DownloadTaskStatus.downloading,
      );
      expect(fileSystem.files.containsKey(_finalFor(_urlA)), isTrue);

      saveGate.complete();
      await future;
      expect(
        notifier.taskFor('too-late')?.status,
        DownloadTaskStatus.completed,
      );
      expect(fileSystem.files.containsKey(_finalFor(_urlA)), isTrue);
      expect(hive.records['too-late']?.isDownloaded, isTrue);
      expect(notifier.cancelDownload('too-late'), DownloadCancelResult.tooLate);
    },
  );

  test('13 commit boundary is fixed before awaiting rename', () async {
    final renameGate = Completer<void>();
    fileSystem.renameGate = renameGate;
    fileSystem.renameStarted = Completer<void>();
    final future = notifier.downloadEpisode(_episode('rename-commit', _urlA));
    await fileSystem.renameStarted!.future;
    expect(
      notifier.cancelDownload('rename-commit'),
      DownloadCancelResult.tooLate,
    );
    renameGate.complete();
    await future;
    expect(
      notifier.taskFor('rename-commit')?.status,
      DownloadTaskStatus.completed,
    );
    expect(fileSystem.files.containsKey(_finalFor(_urlA)), isTrue);
  });

  test(
    '14 retry after cancellation has fresh attempt and ignores stale progress',
    () async {
      final firstStarted = Completer<void>();
      final allowFirstCancel = Completer<void>();
      final secondStarted = Completer<void>();
      final secondGate = Completer<void>();
      transfer.handler = (url, destination, token, progress) async {
        if (transfer.calls == 1) {
          firstStarted.complete();
          await token.whenCancel;
          await allowFirstCancel.future;
          throw DioException.requestCancelled(
            requestOptions: RequestOptions(path: url),
            reason: 'controlled retry cancellation',
          );
        }
        secondStarted.complete();
        await secondGate.future;
        return writeBytes(
          destination,
          'retry-cancelled-audio',
          expectedLength: utf8.encode('retry-cancelled-audio').length,
          onReceiveProgress: progress,
        );
      };
      final episode = _episode('retry-cancel', _urlA);
      final first = notifier.downloadEpisode(episode);
      final firstExpectation = expectCancelled(first);
      await firstStarted.future;
      expect(
        notifier.cancelDownload('retry-cancel'),
        DownloadCancelResult.accepted,
      );
      allowFirstCancel.complete();
      await firstExpectation;
      expect(notifier.taskFor('retry-cancel')?.attempt, 1);
      expect(
        notifier.taskFor('retry-cancel')?.status,
        DownloadTaskStatus.cancelled,
      );
      final oldToken = transfer.tokens[0];

      final second = notifier.downloadEpisode(episode);
      await secondStarted.future;
      final newToken = transfer.tokens[1];
      expect(identical(oldToken, newToken), isFalse);
      expect(oldToken.isCancelled, isTrue);
      expect(newToken.isCancelled, isFalse);
      expect(notifier.taskFor('retry-cancel')?.attempt, 2);
      expect(
        notifier.taskFor('retry-cancel')?.status,
        DownloadTaskStatus.downloading,
      );
      expect(notifier.taskFor('retry-cancel')?.receivedBytes, 0);

      // Late progress held by the cancelled physical attempt must not touch the
      // current task attempt.
      transfer.progressCallbacks[0]!(77, 100);
      expect(notifier.taskFor('retry-cancel')?.receivedBytes, 0);
      expect(notifier.taskFor('retry-cancel')?.totalBytes, isNull);
      transfer.progressCallbacks[1]!(10, 100);
      expect(notifier.taskFor('retry-cancel')?.receivedBytes, 10);
      expect(notifier.taskFor('retry-cancel')?.totalBytes, 100);
      expect(notifier.taskFor('retry-cancel')?.progress, 0.1);

      secondGate.complete();
      await second;
      expect(notifier.taskFor('retry-cancel')?.attempt, 2);
      expect(
        notifier.taskFor('retry-cancel')?.status,
        DownloadTaskStatus.completed,
      );
      expect(transfer.calls, 2);
      expect(hive.saveCalls, 1);
    },
  );

  test(
    '15 stale completion from shared old attempt cannot overwrite retry',
    () async {
      final startedA = Completer<void>();
      final gateA = Completer<void>();
      final startedB = Completer<void>();
      final gateB = Completer<void>();
      transfer.handler = (url, destination, token, progress) async {
        if (url == _urlA) {
          startedA.complete();
          await gateA.future;
          return writeBytes(
            destination,
            'old-shared-audio',
            expectedLength: utf8.encode('old-shared-audio').length,
            onReceiveProgress: progress,
          );
        }
        startedB.complete();
        await gateB.future;
        return writeBytes(
          destination,
          'new-url-audio',
          expectedLength: utf8.encode('new-url-audio').length,
          onReceiveProgress: progress,
        );
      };
      final oldFuture = notifier.downloadEpisode(
        _episode('stale-complete', _urlA),
      );
      final oldExpectation = expectCancelled(oldFuture);
      await startedA.future;
      final peerFuture = notifier.downloadEpisode(
        _episode('stale-peer', _urlA),
      );
      await waitUntil(
        () =>
            notifier.taskFor('stale-peer')?.phase ==
            DownloadTaskPhase.transferring,
      );
      expect(
        notifier.cancelDownload('stale-complete'),
        DownloadCancelResult.accepted,
      );
      await oldExpectation;
      final retryFuture = notifier.downloadEpisode(
        _episode('stale-complete', _urlB),
      );
      await startedB.future;
      expect(transfer.calls, 2);
      expect(notifier.taskFor('stale-complete')?.attempt, 2);
      expect(notifier.taskFor('stale-complete')?.url, _urlB);
      expect(
        notifier.taskFor('stale-complete')?.status,
        DownloadTaskStatus.downloading,
      );

      transfer.progressCallbacks[0]!(99, 100);
      expect(notifier.taskFor('stale-complete')?.receivedBytes, 0);
      gateA.complete();
      await peerFuture;
      expect(
        notifier.taskFor('stale-peer')?.status,
        DownloadTaskStatus.completed,
      );
      expect(notifier.taskFor('stale-complete')?.attempt, 2);
      expect(
        notifier.taskFor('stale-complete')?.status,
        DownloadTaskStatus.downloading,
      );
      expect(notifier.taskFor('stale-complete')?.url, _urlB);

      gateB.complete();
      await retryFuture;
      expect(notifier.taskFor('stale-complete')?.attempt, 2);
      expect(
        notifier.taskFor('stale-complete')?.status,
        DownloadTaskStatus.completed,
      );
      expect(notifier.taskFor('stale-complete')?.url, _urlB);
      expect(hive.records.containsKey('stale-peer'), isTrue);
      expect(hive.records.containsKey('stale-complete'), isTrue);
    },
  );

  test(
    '16 stale error from shared old attempt cannot fail newer retry',
    () async {
      final startedA = Completer<void>();
      final gateA = Completer<void>();
      final startedB = Completer<void>();
      final gateB = Completer<void>();
      transfer.handler = (url, destination, token, progress) async {
        if (url == _urlA) {
          startedA.complete();
          await gateA.future;
          throw const DownloadTransferException('old shared attempt failed');
        }
        startedB.complete();
        await gateB.future;
        return writeBytes(
          destination,
          'new-retry-audio',
          expectedLength: utf8.encode('new-retry-audio').length,
          onReceiveProgress: progress,
        );
      };
      final oldFuture = notifier.downloadEpisode(
        _episode('stale-error', _urlA),
      );
      final oldExpectation = expectCancelled(oldFuture);
      await startedA.future;
      final peerFuture = notifier.downloadEpisode(
        _episode('stale-error-peer', _urlA),
      );
      final peerExpectation = expectLater(
        peerFuture,
        throwsA(isA<DownloadTransferException>()),
      );
      await waitUntil(
        () =>
            notifier.taskFor('stale-error-peer')?.phase ==
            DownloadTaskPhase.transferring,
      );
      expect(
        notifier.cancelDownload('stale-error'),
        DownloadCancelResult.accepted,
      );
      await oldExpectation;
      final retryFuture = notifier.downloadEpisode(
        _episode('stale-error', _urlB),
      );
      await startedB.future;
      gateA.complete();
      await peerExpectation;
      expect(
        notifier.taskFor('stale-error-peer')?.status,
        DownloadTaskStatus.failed,
      );
      expect(notifier.taskFor('stale-error')?.attempt, 2);
      expect(
        notifier.taskFor('stale-error')?.status,
        DownloadTaskStatus.downloading,
      );
      expect(notifier.taskFor('stale-error')?.error, isNull);
      expect(notifier.taskFor('stale-error')?.url, _urlB);

      gateB.complete();
      await retryFuture;
      expect(notifier.taskFor('stale-error')?.attempt, 2);
      expect(
        notifier.taskFor('stale-error')?.status,
        DownloadTaskStatus.completed,
      );
      expect(hive.records.containsKey('stale-error-peer'), isFalse);
      expect(hive.records['stale-error']?.isDownloaded, isTrue);
    },
  );

  test(
    '17 different tracks sharing destination transfer once and both finish',
    () async {
      final gate = Completer<void>();
      transfer.handler = (url, destination, token, progress) async {
        await gate.future;
        return writeBytes(
          destination,
          'both-complete',
          expectedLength: utf8.encode('both-complete').length,
          onReceiveProgress: progress,
        );
      };
      final first = notifier.downloadEpisode(_episode('both-a', _urlA));
      final second = notifier.downloadEpisode(_episode('both-b', _urlA));
      await waitUntil(
        () =>
            notifier.taskFor('both-a')?.phase ==
                DownloadTaskPhase.transferring &&
            notifier.taskFor('both-b')?.phase == DownloadTaskPhase.transferring,
      );
      expect(transfer.calls, 1);
      gate.complete();
      await Future.wait([first, second]);
      expect(notifier.taskFor('both-a')?.status, DownloadTaskStatus.completed);
      expect(notifier.taskFor('both-b')?.status, DownloadTaskStatus.completed);
      expect(notifier.taskFor('both-a')?.attempt, 1);
      expect(notifier.taskFor('both-b')?.attempt, 1);
      expect(hive.records.length, 2);
      expect(transfer.calls, 1);
      expect(hive.saveCalls, 2);
    },
  );

  test(
    '18 failed transfer releases registries and retry gets a new transfer',
    () async {
      final firstStarted = Completer<void>();
      transfer.handler = (url, destination, token, progress) async {
        if (transfer.calls == 1) {
          firstStarted.complete();
          fileSystem.files[destination] = utf8.encode('partial');
          throw const DownloadTransferException('network interrupted');
        }
        return writeBytes(
          destination,
          'retry-transfer-audio',
          expectedLength: utf8.encode('retry-transfer-audio').length,
          onReceiveProgress: progress,
        );
      };
      final episode = _episode('transfer-retry', _urlA);
      final first = notifier.downloadEpisode(episode);
      final firstExpectation = expectLater(
        first,
        throwsA(isA<DownloadTransferException>()),
      );
      await firstStarted.future;
      await firstExpectation;

      var snapshot = notifier.taskFor('transfer-retry')!;
      expect(snapshot.status, DownloadTaskStatus.failed);
      expect(snapshot.attempt, 1);
      expect(snapshot.error?.code, 'transfer');
      expect(fileSystem.files, isEmpty);
      expect(hive.records, isEmpty);
      expect(transfer.calls, 1);

      await notifier.retryDownload(episode);
      snapshot = notifier.taskFor('transfer-retry')!;
      expect(snapshot.status, DownloadTaskStatus.completed);
      expect(snapshot.attempt, 2);
      expect(transfer.calls, 2);
      expect(identical(transfer.tokens[0], transfer.tokens[1]), isFalse);
      expect(transfer.destinations[0], isNot(transfer.destinations[1]));
      expect(fileSystem.files.containsKey(_finalFor(_urlA)), isTrue);
      expect(hive.records['transfer-retry']?.isDownloaded, isTrue);
    },
  );

  test(
    '19 new same-URL task during cancelling starts a fresh operation',
    () async {
      final firstStarted = Completer<void>();
      final cancelSeen = Completer<void>();
      final allowOldCancelToSettle = Completer<void>();
      final secondStarted = Completer<void>();
      final secondGate = Completer<void>();
      transfer.handler = (url, destination, token, progress) async {
        if (transfer.calls == 1) {
          firstStarted.complete();
          await token.whenCancel;
          cancelSeen.complete();
          await allowOldCancelToSettle.future;
          throw DioException.requestCancelled(
            requestOptions: RequestOptions(path: url),
            reason: 'old operation cancellation cleanup',
          );
        }
        secondStarted.complete();
        await secondGate.future;
        return writeBytes(
          destination,
          'fresh-operation-audio',
          expectedLength: utf8.encode('fresh-operation-audio').length,
          onReceiveProgress: progress,
        );
      };
      final oldFuture = notifier.downloadEpisode(
        _episode('old-cancelling', _urlA),
      );
      final oldExpectation = expectCancelled(oldFuture);
      await firstStarted.future;
      expect(
        notifier.cancelDownload('old-cancelling'),
        DownloadCancelResult.accepted,
      );
      await cancelSeen.future;
      expect(
        notifier.taskFor('old-cancelling')?.status,
        DownloadTaskStatus.cancelling,
      );

      final freshFuture = notifier.downloadEpisode(
        _episode('fresh-during-cancel', _urlA),
      );
      await secondStarted.future;
      expect(transfer.calls, 2);
      expect(identical(transfer.tokens[0], transfer.tokens[1]), isFalse);
      expect(transfer.tokens[0].isCancelled, isTrue);
      expect(transfer.tokens[1].isCancelled, isFalse);
      expect(
        notifier.taskFor('fresh-during-cancel')?.status,
        DownloadTaskStatus.downloading,
      );

      allowOldCancelToSettle.complete();
      await oldExpectation;
      expect(
        notifier.taskFor('old-cancelling')?.status,
        DownloadTaskStatus.cancelled,
      );
      expect(
        notifier.taskFor('fresh-during-cancel')?.status,
        DownloadTaskStatus.downloading,
      );
      expect(transfer.tokens[1].isCancelled, isFalse);

      secondGate.complete();
      await freshFuture;
      expect(
        notifier.taskFor('fresh-during-cancel')?.status,
        DownloadTaskStatus.completed,
      );
      expect(notifier.taskFor('fresh-during-cancel')?.attempt, 1);
      expect(fileSystem.files.containsKey(_finalFor(_urlA)), isTrue);
      expect(hive.records.containsKey('fresh-during-cancel'), isTrue);
      expect(hive.saveCalls, 1);
    },
  );

  test('20 terminal listener can immediately retry a failed task', () async {
    transfer.handler = (url, destination, token, progress) async {
      if (transfer.calls == 1) {
        throw const DownloadTransferException('first attempt failed');
      }
      return writeBytes(
        destination,
        'reentrant-retry-audio',
        expectedLength: utf8.encode('reentrant-retry-audio').length,
        onReceiveProgress: progress,
      );
    };
    final episode = _episode('reentrant-retry', _urlA);
    final first = notifier.downloadEpisode(episode);
    final firstExpectation = expectLater(
      first,
      throwsA(isA<DownloadTransferException>()),
    );
    Future<void>? retryFuture;
    var retried = false;
    notifier.taskListenable.addListener(() {
      final snapshot = notifier.taskFor('reentrant-retry');
      if (!retried &&
          snapshot?.status == DownloadTaskStatus.failed &&
          snapshot?.attempt == 1) {
        retried = true;
        retryFuture = notifier.retryDownload(episode);
      }
    });

    await firstExpectation;
    expect(retried, isTrue);
    expect(retryFuture, isNotNull);
    await retryFuture;
    final snapshot = notifier.taskFor('reentrant-retry')!;
    expect(snapshot.attempt, 2);
    expect(snapshot.status, DownloadTaskStatus.completed);
    expect(transfer.calls, 2);
    expect(hive.records['reentrant-retry']?.isDownloaded, isTrue);
    expect(notifier.state.single.trackId, 'reentrant-retry');
  });
}
