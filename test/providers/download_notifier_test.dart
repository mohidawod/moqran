import 'dart:async';
import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moqran/core/services/download_file_service.dart';
import 'package:moqran/core/services/hive_service.dart';
import 'package:moqran/data/models/podcast_model.dart';
import 'package:moqran/providers/download_provider.dart';

import '../support/fakes.dart';

class _FakeDownloadFileSystem implements DownloadFileSystem {
  final Map<String, List<int>> files = {};
  final List<String> deletedPaths = [];
  final List<String> renamedSources = [];
  final List<String> renamedDestinations = [];
  Object? renameError;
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
  Future<int> length(String path) async {
    final value = files[path];
    if (value == null) throw StateError('missing file $path');
    return value.length;
  }

  @override
  Future<List<int>> readPrefix(String path, int maxBytes) async {
    final value = files[path];
    if (value == null) throw StateError('missing file $path');
    return value.take(maxBytes).toList();
  }

  @override
  Future<void> rename(String sourcePath, String destinationPath) async {
    final error = renameError;
    if (error != null) {
      renameError = null;
      throw error;
    }
    final bytes = files.remove(sourcePath);
    if (bytes == null) throw StateError('missing file $sourcePath');
    files[destinationPath] = bytes;
    renamedSources.add(sourcePath);
    renamedDestinations.add(destinationPath);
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
      void Function(int received, int? total)? onReceiveProgress,
    );

class _FakeDownloadTransferClient implements DownloadTransferClient {
  _FakeDownloadTransferClient(this._fileSystem, this._handler);

  final _FakeDownloadFileSystem _fileSystem;
  final _TransferHandler _handler;
  int calls = 0;
  final List<String> urls = [];
  final List<String> destinations = [];

  @override
  Future<DownloadTransferResult> download({
    required String url,
    required String destinationPath,
    required CancelToken cancelToken,
    void Function(int received, int? total)? onReceiveProgress,
  }) {
    calls++;
    urls.add(url);
    destinations.add(destinationPath);
    return _handler(url, destinationPath, onReceiveProgress);
  }

  Future<DownloadTransferResult> writeBytes(
    String destinationPath,
    List<int> bytes, {
    int? expectedLength,
    int statusCode = 200,
    String? contentType = 'audio/mpeg',
    void Function(int received, int? total)? onReceiveProgress,
  }) async {
    _fileSystem.files[destinationPath] = List<int>.of(bytes);
    onReceiveProgress?.call(bytes.length, expectedLength);
    return DownloadTransferResult(
      statusCode: statusCode,
      expectedContentLength: expectedLength,
      contentType: contentType,
    );
  }
}

class _DownloadTestHive extends HiveService {
  final Map<String, PodcastModel> records = {};
  int saveCalls = 0;
  Object? nextSaveError;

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
      final error = nextSaveError;
      if (error != null) {
        nextSaveError = null;
        throw error;
      }
    }
    records[trackId] = record;
  }
}

const _urlA = 'https://example.test/audio/a.mp3';
const _urlB = 'https://example.test/audio/b.mp3';

String _finalPathFor(String url) {
  final digest = md5.convert(utf8.encode(Uri.parse(url).toString()));
  return '/app/downloads/$digest.mp3';
}

PodcastModel _episode(String id, String url) {
  return samplePodcast(id).copyWith(previewUrl: url);
}

void main() {
  late _FakeDownloadFileSystem fileSystem;
  late _FakeDownloadTransferClient transfer;
  late _DownloadTestHive hive;
  late DownloadNotifier notifier;

  void setUpNotifier({_TransferHandler? handler, Object? transferError}) {
    transfer = _FakeDownloadTransferClient(
      fileSystem,
      handler ??
          (url, destination, onProgress) async {
            if (transferError != null) throw transferError;
            final bytes = utf8.encode('valid-audio-$url');
            return transfer.writeBytes(
              destination,
              bytes,
              expectedLength: bytes.length,
              onReceiveProgress: onProgress,
            );
          },
    );
    hive = _DownloadTestHive();
    notifier = DownloadNotifier(
      hiveService: hive,
      dio: Dio(),
      transferClient: transfer,
      fileSystem: fileSystem,
    );
  }

  setUp(() {
    fileSystem = _FakeDownloadFileSystem();
  });

  tearDown(() {
    notifier.dispose();
  });

  test('rejects empty, non-http, and missing-host URLs before starting', () {
    setUpNotifier();
    for (final url in [
      '',
      '   ',
      'ftp://example.test/a.mp3',
      '/local/a.mp3',
      'https:///a.mp3',
    ]) {
      expect(
        () => notifier.downloadEpisode(_episode('episode', url)),
        throwsA(isA<DownloadValidationException>()),
        reason: url,
      );
    }
    expect(
      () => notifier.downloadEpisode(_episode('  ', _urlA)),
      throwsA(isA<DownloadValidationException>()),
    );
    expect(transfer.calls, 0);
    expect(hive.records, isEmpty);
  });

  test(
    'concurrent duplicate requests share one transfer and metadata save',
    () async {
      final started = Completer<void>();
      final gate = Completer<void>();
      setUpNotifier(
        handler: (url, destination, onProgress) async {
          started.complete();
          await gate.future;
          final bytes = utf8.encode('complete-audio');
          return transfer.writeBytes(
            destination,
            bytes,
            expectedLength: bytes.length,
            onReceiveProgress: onProgress,
          );
        },
      );
      final episode = _episode('episode-a', _urlA);
      final first = notifier.downloadEpisode(episode);
      await started.future;
      final second = notifier.downloadEpisode(episode);
      final third = notifier.downloadEpisode(episode);

      expect(identical(first, second), isTrue);
      expect(identical(first, third), isTrue);
      expect(transfer.calls, 1);
      gate.complete();
      await Future.wait([first, second, third]);

      final finalPath = _finalPathFor(_urlA);
      expect(transfer.calls, 1);
      expect(fileSystem.files[finalPath], utf8.encode('complete-audio'));
      expect(
        fileSystem.files.keys.where((path) => path.endsWith('.part')),
        isEmpty,
      );
      expect(hive.saveCalls, 1);
      expect(hive.records['episode-a']?.isDownloaded, isTrue);
      expect(hive.records['episode-a']?.localFilePath, finalPath);
      expect(notifier.state.map((item) => item.trackId), ['episode-a']);
      expect(notifier.state.single.localFilePath, finalPath);
    },
  );

  test(
    'same destination is single-flight across different episode identities',
    () async {
      final gate = Completer<void>();
      final started = Completer<void>();
      setUpNotifier(
        handler: (url, destination, onProgress) async {
          started.complete();
          await gate.future;
          final bytes = utf8.encode('shared-url-audio');
          return transfer.writeBytes(
            destination,
            bytes,
            expectedLength: bytes.length,
            onReceiveProgress: onProgress,
          );
        },
      );
      final first = notifier.downloadEpisode(_episode('episode-a', _urlA));
      await started.future;
      final second = notifier.downloadEpisode(_episode('episode-b', _urlA));
      expect(identical(first, second), isFalse);
      gate.complete();
      await Future.wait([first, second]);

      final path = _finalPathFor(_urlA);
      expect(transfer.calls, 1);
      expect(hive.saveCalls, 2);
      expect(hive.records['episode-a']?.localFilePath, path);
      expect(hive.records['episode-b']?.localFilePath, path);
      expect(notifier.state, hasLength(2));
      expect(
        fileSystem.files.keys.where((item) => item.endsWith('.part')),
        isEmpty,
      );
    },
  );

  test(
    'zero-byte result is rejected and retry succeeds with one clean transfer',
    () async {
      setUpNotifier(
        handler: (url, destination, onProgress) async {
          if (transfer.calls == 1) {
            return transfer.writeBytes(destination, <int>[]);
          }
          final bytes = utf8.encode('retry-audio');
          return transfer.writeBytes(
            destination,
            bytes,
            expectedLength: bytes.length,
            onReceiveProgress: onProgress,
          );
        },
      );
      final episode = _episode('episode-a', _urlA);
      await expectLater(
        notifier.downloadEpisode(episode),
        throwsA(isA<DownloadValidationException>()),
      );

      final finalPath = _finalPathFor(_urlA);
      expect(fileSystem.files.containsKey(finalPath), isFalse);
      expect(
        fileSystem.files.keys.where((path) => path.endsWith('.part')),
        isEmpty,
      );
      expect(hive.saveCalls, 0);
      expect(notifier.state, isEmpty);

      await notifier.downloadEpisode(episode);
      expect(transfer.calls, 2);
      expect(fileSystem.files[finalPath], utf8.encode('retry-audio'));
      expect(hive.saveCalls, 1);
      expect(notifier.state.single.trackId, 'episode-a');
    },
  );

  test(
    'known Content-Length mismatch rejects and removes only its temp file',
    () async {
      setUpNotifier(
        handler: (url, destination, onProgress) async {
          return transfer.writeBytes(
            destination,
            utf8.encode('short'),
            expectedLength: 20,
            onReceiveProgress: onProgress,
          );
        },
      );
      final finalPath = _finalPathFor(_urlA);
      fileSystem.files[finalPath] = utf8.encode('<html>old error</html>');

      await expectLater(
        notifier.downloadEpisode(_episode('episode-a', _urlA)),
        throwsA(isA<DownloadValidationException>()),
      );

      expect(
        fileSystem.files[finalPath],
        utf8.encode('<html>old error</html>'),
      );
      expect(
        fileSystem.files.keys.where((path) => path.endsWith('.part')),
        isEmpty,
      );
      expect(fileSystem.deletedPaths, hasLength(1));
      expect(fileSystem.deletedPaths.single, endsWith('.part'));
      expect(hive.saveCalls, 0);
      expect(notifier.state, isEmpty);
    },
  );

  test('HTML header or body is rejected as unsupported response', () async {
    var attempt = 0;
    setUpNotifier(
      handler: (url, destination, onProgress) async {
        attempt++;
        if (attempt == 1) {
          return transfer.writeBytes(
            destination,
            utf8.encode('<html><body>error</body></html>'),
            expectedLength: 31,
            contentType: 'text/html; charset=utf-8',
          );
        }
        return transfer.writeBytes(
          destination,
          utf8.encode(' \n<!DOCTYPE html><html>proxy error</html>'),
          expectedLength: null,
          contentType: 'application/octet-stream',
        );
      },
    );
    final episode = _episode('episode-a', _urlA);
    await expectLater(
      notifier.downloadEpisode(episode),
      throwsA(isA<DownloadValidationException>()),
    );
    await expectLater(
      notifier.downloadEpisode(episode),
      throwsA(isA<DownloadValidationException>()),
    );
    expect(fileSystem.files.containsKey(_finalPathFor(_urlA)), isFalse);
    expect(
      fileSystem.files.keys.where((path) => path.endsWith('.part')),
      isEmpty,
    );
    expect(hive.saveCalls, 0);
  });

  test(
    'interrupted transfer cleans partial temp and leaves prior metadata safe',
    () async {
      final previous = samplePodcast('episode-a').copyWith(
        localFilePath: '/app/downloads/old.mp3',
        isDownloaded: true,
        downloadedAt: DateTime(2026, 1, 1),
      );
      setUpNotifier(
        handler: (url, destination, onProgress) async {
          fileSystem.files[destination] = utf8.encode('partial bytes');
          onProgress?.call(13, 100);
          throw const DownloadTransferException('connection interrupted');
        },
      );
      hive.records['episode-a'] = previous;

      await expectLater(
        notifier.downloadEpisode(_episode('episode-a', _urlB)),
        throwsA(isA<DownloadTransferException>()),
      );

      expect(fileSystem.files.containsKey(_finalPathFor(_urlB)), isFalse);
      expect(
        fileSystem.files.keys.where((path) => path.endsWith('.part')),
        isEmpty,
      );
      expect(fileSystem.deletedPaths.single, endsWith('.part'));
      expect(hive.saveCalls, 0);
      expect(hive.records['episode-a'], same(previous));
    },
  );

  test('HTML hidden behind a UTF-8 BOM and octet-stream is rejected', () async {
    final bytes = utf8.encode('\uFEFF<html>proxy error</html>');
    setUpNotifier(
      handler: (url, destination, onProgress) async {
        return transfer.writeBytes(
          destination,
          bytes,
          expectedLength: bytes.length,
          contentType: 'application/octet-stream',
          onReceiveProgress: onProgress,
        );
      },
    );

    await expectLater(
      notifier.downloadEpisode(_episode('episode-bom', _urlA)),
      throwsA(isA<DownloadValidationException>()),
    );

    expect(fileSystem.files.containsKey(_finalPathFor(_urlA)), isFalse);
    expect(
      fileSystem.files.keys.where((path) => path.endsWith('.part')),
      isEmpty,
    );
    expect(hive.saveCalls, 0);
    expect(notifier.state, isEmpty);
  });

  test(
    'non-success HTTP status is rejected without promotion or metadata',
    () async {
      setUpNotifier(
        handler: (url, destination, onProgress) async {
          return transfer.writeBytes(
            destination,
            utf8.encode('server error page that is not audio'),
            expectedLength: 43,
            statusCode: 503,
            contentType: 'application/octet-stream',
            onReceiveProgress: onProgress,
          );
        },
      );

      await expectLater(
        notifier.downloadEpisode(_episode('episode-503', _urlA)),
        throwsA(isA<DownloadTransferException>()),
      );

      expect(fileSystem.files.containsKey(_finalPathFor(_urlA)), isFalse);
      expect(
        fileSystem.files.keys.where((path) => path.endsWith('.part')),
        isEmpty,
      );
      expect(hive.saveCalls, 0);
      expect(notifier.state, isEmpty);
    },
  );

  test(
    'rename failure leaves existing final untouched and deletes temp only',
    () async {
      setUpNotifier();
      final finalPath = _finalPathFor(_urlA);
      final oldBytes = utf8.encode('<html>old invalid response</html>');
      fileSystem.files[finalPath] = oldBytes;
      fileSystem.renameError = StateError('rename failed');

      await expectLater(
        notifier.downloadEpisode(_episode('episode-a', _urlA)),
        throwsA(isA<StateError>()),
      );

      expect(fileSystem.files[finalPath], oldBytes);
      expect(
        fileSystem.files.keys.where((path) => path.endsWith('.part')),
        isEmpty,
      );
      expect(fileSystem.renamedDestinations, isEmpty);
      expect(hive.saveCalls, 0);
      expect(notifier.state, isEmpty);
    },
  );

  test(
    'metadata save failure retry reuses verified final without redownload',
    () async {
      setUpNotifier();
      hive.nextSaveError = StateError('metadata store failed');
      final episode = _episode('episode-a', _urlA);

      await expectLater(
        notifier.downloadEpisode(episode),
        throwsA(isA<StateError>()),
      );
      final finalPath = _finalPathFor(_urlA);
      expect(fileSystem.files[finalPath], utf8.encode('valid-audio-$_urlA'));
      expect(hive.records, isEmpty);
      expect(notifier.state, isEmpty);
      expect(
        fileSystem.files.keys.where((path) => path.endsWith('.part')),
        isEmpty,
      );

      await notifier.downloadEpisode(episode);
      expect(transfer.calls, 1);
      expect(hive.saveCalls, 2);
      expect(hive.records['episode-a']?.isDownloaded, isTrue);
      expect(hive.records['episode-a']?.localFilePath, finalPath);
      expect(notifier.state.single.trackId, 'episode-a');
    },
  );

  test(
    'existing valid final is reused, while zero/HTML final is replaced',
    () async {
      setUpNotifier();
      final episode = _episode('episode-a', _urlA);
      final finalPath = _finalPathFor(_urlA);
      fileSystem.files[finalPath] = utf8.encode('already-complete-audio');

      await notifier.downloadEpisode(episode);
      expect(transfer.calls, 0);
      expect(
        fileSystem.files[finalPath],
        utf8.encode('already-complete-audio'),
      );
      expect(hive.saveCalls, 1);

      final secondUrl = _urlB;
      final secondPath = _finalPathFor(secondUrl);
      fileSystem.files[secondPath] = utf8.encode('<html>previous error</html>');
      await notifier.downloadEpisode(_episode('episode-b', secondUrl));
      expect(transfer.calls, 1);
      expect(
        fileSystem.files[secondPath],
        utf8.encode('valid-audio-$secondUrl'),
      );
      expect(fileSystem.renamedDestinations.single, secondPath);
    },
  );
}
