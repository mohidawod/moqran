import 'dart:async';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:just_audio/just_audio.dart';
import 'package:just_audio_background/just_audio_background.dart';
import 'package:moqran/core/services/audio_player_service.dart';
import 'package:moqran/core/services/hive_service.dart';
import 'package:moqran/data/models/podcast_model.dart';

class _PlaybackHiveService extends HiveService {
  final Map<String, PodcastModel> records = {};
  final List<String> historyWrites = [];
  final List<String> positionWrites = [];
  final List<String> failedHistoryRestores = [];
  Completer<void>? nextUpsertGate;
  int upsertCalls = 0;

  @override
  PodcastModel? getEpisode(String trackId) => records[trackId];

  @override
  Future<PodcastModel> upsertEpisode(
    PodcastModel episode, {
    int? lastPosition,
    String? cachedAudioPath,
    String? localFilePath,
    bool? isDownloaded,
    DateTime? lastPlayedAt,
    DateTime? downloadedAt,
  }) async {
    upsertCalls++;
    final gate = nextUpsertGate;
    if (gate != null) {
      nextUpsertGate = null;
      await gate.future;
    }
    final existing = records[episode.trackId];
    final base = existing ?? episode;
    final updated = base.copyWith(
      trackName: episode.trackName,
      artistName: episode.artistName,
      artworkUrl100: episode.artworkUrl100.isNotEmpty
          ? episode.artworkUrl100
          : base.artworkUrl100,
      previewUrl: episode.previewUrl.isNotEmpty
          ? episode.previewUrl
          : base.previewUrl,
      lastPosition: lastPosition ?? base.lastPosition,
      cachedAudioPath: cachedAudioPath ?? base.cachedAudioPath,
      localFilePath: localFilePath ?? base.localFilePath,
      isDownloaded: isDownloaded ?? base.isDownloaded,
      lastPlayedAt: lastPlayedAt ?? base.lastPlayedAt,
      downloadedAt: downloadedAt ?? base.downloadedAt,
      lastModified: DateTime.now(),
    );
    records[episode.trackId] = updated;
    if (lastPlayedAt != null) {
      historyWrites.add(episode.trackId);
    }
    return updated;
  }

  @override
  Future<void> updateLastPosition(String trackId, int position) async {
    positionWrites.add('$trackId:$position');
    final existing = records[trackId];
    if (existing != null) {
      records[trackId] = existing.copyWith(lastPosition: position);
    }
  }

  @override
  Future<void> restoreEpisodeAfterFailedPlayback(
    String trackId,
    PodcastModel? previousRecord,
  ) async {
    failedHistoryRestores.add(trackId);
    if (previousRecord == null) {
      records.remove(trackId);
    } else {
      records[trackId] = previousRecord;
    }
  }
}

class _FakeAudioPlayer implements AudioPlayer {
  final StreamController<Duration> _positions =
      StreamController<Duration>.broadcast(sync: true);
  final StreamController<PlayerState> _states =
      StreamController<PlayerState>.broadcast(sync: true);
  final StreamController<PlaybackEvent> _playbackEvents =
      StreamController<PlaybackEvent>.broadcast(sync: true);
  final Map<String, Completer<void>> sourceGates = {};
  final Set<String> failingSources = {};
  final List<AudioSource> setSourceCalls = [];
  final List<Duration?> initialPositions = [];
  final List<Duration> seekCalls = [];
  final List<Completer<void>> playSessions = [];
  final List<bool> sessionActivationResults = [];
  final List<Completer<bool>> sessionActivationGates = [];
  Completer<void>? playRejectionGate;
  int sessionActivationCalls = 0;
  int playCalls = 0;
  bool autoProgressOnPlay = true;
  int? noProgressOnPlayCall;
  bool _playing = false;
  Duration _position = Duration.zero;
  AudioSource? _currentSource;

  @override
  Stream<Duration> get positionStream => _positions.stream;

  @override
  Stream<PlayerState> get playerStateStream => _states.stream;

  @override
  Stream<PlaybackEvent> get playbackEventStream => _playbackEvents.stream;

  @override
  Duration? get duration => const Duration(minutes: 30);

  @override
  Duration get position => _position;

  @override
  bool get playing => _playing;

  Uri? get currentUri => (_currentSource as UriAudioSource?)?.uri;

  String? get currentMediaItemId {
    final tag = (_currentSource as UriAudioSource?)?.tag;
    return tag is MediaItem ? tag.id : null;
  }

  Uri? get lastLoadedUri => setSourceCalls.isEmpty
      ? null
      : (setSourceCalls.last as UriAudioSource).uri;

  void emitPosition(Duration position) {
    _position = position;
    _positions.add(position);
  }

  Future<void> waitForSetSourceCalls(int count) async {
    while (setSourceCalls.length < count) {
      await Future<void>.delayed(Duration.zero);
    }
  }

  Future<bool> activateSession() async {
    sessionActivationCalls++;
    if (sessionActivationResults.isNotEmpty) {
      return sessionActivationResults.removeAt(0);
    }
    if (sessionActivationGates.isNotEmpty) {
      return sessionActivationGates.removeAt(0).future;
    }
    return true;
  }

  Future<void> waitForPlayCalls(int count) async {
    while (playCalls < count) {
      await Future<void>.delayed(Duration.zero);
    }
  }

  Future<void> waitForSessionActivationCalls(int count) async {
    while (sessionActivationCalls < count) {
      await Future<void>.delayed(Duration.zero);
    }
  }

  void failPlaySession(int index, Object error, {bool affectsPlayer = true}) {
    final session = playSessions[index];
    if (session.isCompleted) return;
    session.completeError(error);
    if (affectsPlayer) {
      _playing = false;
      _states.add(PlayerState(false, ProcessingState.ready));
    }
  }

  void emitPlaybackError(Object error) {
    _playbackEvents.addError(error, StackTrace.current);
  }

  @override
  Future<Duration?> setAudioSource(
    AudioSource source, {
    bool preload = true,
    int? initialIndex,
    Duration? initialPosition,
  }) async {
    setSourceCalls.add(source);
    initialPositions.add(initialPosition);
    _currentSource = source;
    _position = initialPosition ?? Duration.zero;
    final uri = (source as UriAudioSource).uri;
    final gate = sourceGates[uri.toString()];
    if (gate != null) {
      await gate.future;
    }
    if (failingSources.contains(uri.toString())) {
      throw Exception('failed to load ${uri.pathSegments.last}');
    }
    return const Duration(minutes: 30);
  }

  @override
  Future<void> seek(Duration? position, {int? index}) async {
    final target = position ?? Duration.zero;
    _position = target;
    seekCalls.add(target);
  }

  @override
  Future<void> play() {
    playCalls++;
    _playing = true;
    _states.add(PlayerState(true, ProcessingState.ready));
    final rejectionGate = playRejectionGate;
    if (rejectionGate != null) {
      playRejectionGate = null;
      final rejection = Completer<void>();
      unawaited(
        rejectionGate.future.then((_) {
          _playing = false;
          rejection.completeError(StateError('play request rejected'));
          _states.add(PlayerState(false, ProcessingState.ready));
        }),
      );
      return rejection.future;
    }
    final playedSource = _currentSource;
    final playedPosition = _position;
    final session = Completer<void>();
    playSessions.add(session);
    if (!autoProgressOnPlay || noProgressOnPlayCall == playCalls) {
      return session.future;
    }
    Future<void>.microtask(() {
      if (_playing && identical(_currentSource, playedSource)) {
        emitPosition(playedPosition + const Duration(milliseconds: 1));
      }
    });
    return session.future;
  }

  @override
  Future<void> pause() async {
    _playing = false;
    _states.add(PlayerState(false, ProcessingState.ready));
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

PodcastModel _model(String id, String path, {int lastPosition = 0}) {
  return PodcastModel(
    trackId: id,
    trackName: 'Episode $id',
    artistName: 'Publisher',
    artworkUrl100: '',
    previewUrl: path,
    lastPosition: lastPosition,
  );
}

void main() {
  late Directory tempDirectory;
  late String pathA;
  late String pathB;
  late String pathC;
  late Uri uriA;
  late Uri uriB;
  late Uri uriC;
  late _FakeAudioPlayer audio;
  late _PlaybackHiveService hive;
  late AudioPlayerService service;
  late Dio dio;

  setUp(() async {
    tempDirectory = await Directory.systemTemp.createTemp('moqran_playback_');
    pathA = '${tempDirectory.path}${Platform.pathSeparator}a.mp3';
    pathB = '${tempDirectory.path}${Platform.pathSeparator}b.mp3';
    pathC = '${tempDirectory.path}${Platform.pathSeparator}c.mp3';
    await File(pathA).writeAsBytes([0]);
    await File(pathB).writeAsBytes([0]);
    await File(pathC).writeAsBytes([0]);
    uriA = Uri.file(pathA);
    uriB = Uri.file(pathB);
    uriC = Uri.file(pathC);
    audio = _FakeAudioPlayer();
    hive = _PlaybackHiveService();
    dio = Dio();
    service = AudioPlayerService(
      dio: dio,
      hiveService: hive,
      audioPlayer: audio,
      audioSessionInitializer: () async {},
      audioSessionActivator: audio.activateSession,
    );
  });

  tearDown(() async {
    dio.close();
    await tempDirectory.delete(recursive: true);
  });

  Future<void> play(String id, String path, {int savedPosition = 0}) {
    return service.playAudio(
      path,
      title: 'Episode $id',
      trackId: id,
      podcast: _model(id, path, lastPosition: savedPosition),
    );
  }

  test('commits identity and history only after load, restore, and start; '
      'returns while playback session is still active', () async {
    final loadGate = Completer<void>();
    audio.sourceGates[uriA.toString()] = loadGate;
    final request = play('A', pathA);
    await audio.waitForSetSourceCalls(1);

    expect(service.currentTrackId, isNull);
    expect(audio.currentUri, uriA);
    expect(hive.records, isEmpty);
    expect(hive.historyWrites, isEmpty);
    expect(audio.playCalls, 0);

    loadGate.complete();
    await request;

    expect(service.currentTrackId, 'A');
    expect(audio.currentMediaItemId, 'A');
    expect(audio.playing, isTrue);
    expect(audio.playCalls, 1);
    expect(hive.historyWrites, ['A']);
    expect(hive.records['A']?.lastPlayedAt, isNotNull);
    expect(audio.playSessions.single.isCompleted, isFalse);
  });

  test(
    'failed switch restores previous source and position and does not record B',
    () async {
      await play('A', pathA);
      audio.emitPosition(const Duration(seconds: 42));
      hive.positionWrites.clear();
      audio.initialPositions.clear();
      audio.failingSources.add(uriB.toString());

      await expectLater(play('B', pathB, savedPosition: 7), throwsException);

      expect(service.currentTrackId, 'A');
      expect(audio.currentUri, uriA);
      expect(audio.currentMediaItemId, 'A');
      expect(audio.playing, isTrue);
      expect(audio.position, greaterThanOrEqualTo(const Duration(seconds: 42)));
      expect(audio.seekCalls, isEmpty);
      expect(audio.initialPositions, [
        const Duration(seconds: 7),
        const Duration(seconds: 42),
      ]);
      expect(
        audio.setSourceCalls
            .map((source) => (source as UriAudioSource).uri)
            .toList(),
        [uriA, uriB, uriA],
      );
      expect(hive.historyWrites, ['A']);
      expect(hive.records['A']?.lastPlayedAt, isNotNull);
      expect(hive.records['B'], isNull);
      expect(hive.positionWrites, isEmpty);

      await service.savePositionNow();
      expect(hive.positionWrites, ['A:42']);
    },
  );

  test('failed switch leaves an existing B history record untouched', () async {
    await play('A', pathA);
    final oldB = _model('B', pathB, lastPosition: 7);
    hive.records['B'] = oldB;
    audio.failingSources.add(uriB.toString());

    await expectLater(play('B', pathB, savedPosition: 7), throwsException);

    expect(service.currentTrackId, 'A');
    expect(hive.records['B'], same(oldB));
    expect(hive.records['B']?.lastPlayedAt, isNull);
    expect(hive.historyWrites, ['A']);
  });

  test('a paused previous track stays paused after a failed switch', () async {
    await play('A', pathA);
    audio.emitPosition(const Duration(seconds: 12));
    await audio.pause();
    final playCallsBeforeFailure = audio.playCalls;
    audio.failingSources.add(uriB.toString());

    await expectLater(play('B', pathB), throwsException);

    expect(service.currentTrackId, 'A');
    expect(audio.currentUri, uriA);
    expect(audio.playing, isFalse);
    expect(audio.playCalls, playCallsBeforeFailure);
    expect(audio.position, const Duration(seconds: 12));
  });

  test('A then B overlap: obsolete A cannot commit over latest B', () async {
    final gateA = Completer<void>();
    audio.sourceGates[uriA.toString()] = gateA;

    final requestA = play('A', pathA);
    await audio.waitForSetSourceCalls(1);
    final requestB = play('B', pathB);
    await requestB;

    expect(service.currentTrackId, 'B');
    expect(audio.currentUri, uriB);
    gateA.complete();
    await requestA;

    expect(service.currentTrackId, 'B');
    expect(audio.currentUri, uriB);
    expect(audio.currentMediaItemId, 'B');
    expect(hive.historyWrites, ['B']);
    expect(hive.records['A'], isNull);
    expect(hive.records['B']?.lastPlayedAt, isNotNull);
  });

  test('A then B then C overlap: only latest C commits', () async {
    final gateA = Completer<void>();
    final gateB = Completer<void>();
    audio.sourceGates[uriA.toString()] = gateA;
    audio.sourceGates[uriB.toString()] = gateB;

    final requestA = play('A', pathA);
    await audio.waitForSetSourceCalls(1);
    final requestB = play('B', pathB);
    await audio.waitForSetSourceCalls(2);
    final requestC = play('C', pathC);
    await requestC;

    expect(service.currentTrackId, 'C');
    expect(audio.currentUri, uriC);
    gateA.complete();
    gateB.complete();
    await Future.wait([requestA, requestB]);

    expect(service.currentTrackId, 'C');
    expect(audio.currentUri, uriC);
    expect(audio.currentMediaItemId, 'C');
    expect(hive.historyWrites, ['C']);
    expect(hive.records.containsKey('A'), isFalse);
    expect(hive.records.containsKey('B'), isFalse);
    expect(hive.records['C']?.lastPlayedAt, isNotNull);
  });

  test(
    'new track restores only its own saved position, never old A position',
    () async {
      hive.records['A'] = _model('A', pathA, lastPosition: 42);
      hive.records['B'] = _model('B', pathB, lastPosition: 7);

      await play('A', pathA, savedPosition: 42);
      expect(audio.initialPositions, [const Duration(seconds: 42)]);
      audio.emitPosition(const Duration(seconds: 48));
      audio.initialPositions.clear();

      await play('B', pathB, savedPosition: 7);

      expect(audio.initialPositions, [const Duration(seconds: 7)]);
      expect(audio.seekCalls, isEmpty);
      expect(audio.position, greaterThanOrEqualTo(const Duration(seconds: 7)));
      expect(service.currentTrackId, 'B');
    },
  );

  test(
    'position ticks during an uncommitted switch are not persisted',
    () async {
      await play('A', pathA);
      audio.emitPosition(const Duration(seconds: 42));
      hive.positionWrites.clear();
      final gateB = Completer<void>();
      audio.sourceGates[uriB.toString()] = gateB;

      final requestB = play('B', pathB, savedPosition: 7);
      await audio.waitForSetSourceCalls(2);
      audio.emitPosition(const Duration(seconds: 55));
      await service.savePositionNow();

      expect(hive.positionWrites, ['A:42']);
      expect(
        hive.positionWrites.where((write) => write.startsWith('B:')),
        isEmpty,
      );
      gateB.complete();
      await requestB;
      expect(service.currentTrackId, 'B');
    },
  );

  test(
    'an asynchronous play rejection restores previous track and position',
    () async {
      await play('A', pathA);
      audio.emitPosition(const Duration(seconds: 42));
      audio.initialPositions.clear();
      final rejectionGate = Completer<void>();
      audio.playRejectionGate = rejectionGate;

      final requestB = play('B', pathB, savedPosition: 7);
      await audio.waitForPlayCalls(2);
      rejectionGate.complete();
      await expectLater(requestB, throwsException);

      expect(service.currentTrackId, 'A');
      expect(audio.currentUri, uriA);
      expect(audio.currentMediaItemId, 'A');
      expect(audio.playing, isTrue);
      expect(audio.position, greaterThanOrEqualTo(const Duration(seconds: 42)));
      expect(audio.initialPositions, [
        const Duration(seconds: 7),
        const Duration(seconds: 42),
      ]);
      expect(hive.historyWrites, ['A']);
      expect(hive.records['B'], isNull);
    },
  );

  test(
    'audio-session activation rejection restores previous playback',
    () async {
      await play('A', pathA);
      audio.emitPosition(const Duration(seconds: 42));
      audio.initialPositions.clear();
      audio.sessionActivationResults.add(false);

      await expectLater(play('B', pathB, savedPosition: 7), throwsException);

      expect(service.currentTrackId, 'A');
      expect(audio.currentUri, uriA);
      expect(audio.playing, isTrue);
      expect(audio.position, greaterThanOrEqualTo(const Duration(seconds: 42)));
      expect(audio.initialPositions, [
        const Duration(seconds: 7),
        const Duration(seconds: 42),
      ]);
      expect(hive.historyWrites, ['A']);
      expect(hive.records['B'], isNull);
    },
  );

  test(
    'obsolete request suspended at audio-session activation cannot start restored paused A',
    () async {
      await play('A', pathA);
      audio.emitPosition(const Duration(seconds: 42));
      await audio.pause();
      final activationGate = Completer<bool>();
      audio.sessionActivationGates.add(activationGate);
      final callsBeforeB = audio.sessionActivationCalls;

      final requestB = play('B', pathB, savedPosition: 7);
      await audio.waitForSessionActivationCalls(callsBeforeB + 1);
      audio.failingSources.add(uriC.toString());
      await expectLater(play('C', pathC), throwsException);

      expect(service.currentTrackId, 'A');
      expect(audio.currentUri, uriA);
      expect(audio.playing, isFalse);

      activationGate.complete(true);
      await requestB;

      expect(service.currentTrackId, 'A');
      expect(audio.currentUri, uriA);
      expect(audio.playing, isFalse);
      expect(audio.playCalls, 1);
      expect(hive.historyWrites, ['A']);
      expect(hive.records['B'], isNull);
      expect(hive.records['C'], isNull);
    },
  );

  test(
    'a preflight failure re-settles the active track before a later failed switch',
    () async {
      await play('A', pathA);
      audio.emitPosition(const Duration(seconds: 42));
      hive.positionWrites.clear();

      await expectLater(
        service.playAudio('', title: 'Bad', trackId: 'bad'),
        throwsException,
      );

      expect(service.currentTrackId, 'A');
      expect(audio.currentUri, uriA);
      expect(audio.playing, isTrue);

      audio.emitPosition(const Duration(seconds: 61));
      await service.savePositionNow();
      expect(hive.positionWrites, ['A:61']);
      await audio.pause();
      audio.failingSources.add(uriC.toString());
      audio.initialPositions.clear();

      await expectLater(play('C', pathC), throwsException);

      expect(service.currentTrackId, 'A');
      expect(audio.currentUri, uriA);
      expect(audio.position, const Duration(seconds: 61));
      expect(audio.initialPositions, [null, const Duration(seconds: 61)]);
      expect(audio.playing, isFalse);
      expect(hive.historyWrites, ['A']);
    },
  );

  test(
    'playback-start confirmation timeout is finite and rolls back first start',
    () async {
      final timeoutAudio = _FakeAudioPlayer()..autoProgressOnPlay = false;
      final timeoutHive = _PlaybackHiveService();
      final timeoutDio = Dio();
      addTearDown(timeoutDio.close);
      final timeoutService = AudioPlayerService(
        dio: timeoutDio,
        hiveService: timeoutHive,
        audioPlayer: timeoutAudio,
        audioSessionInitializer: () async {},
        audioSessionActivator: timeoutAudio.activateSession,
        playbackStartTimeout: const Duration(milliseconds: 20),
      );

      await expectLater(
        timeoutService.playAudio(
          pathA,
          title: 'Episode slow',
          trackId: 'slow',
          podcast: _model('slow', pathA),
        ),
        throwsA(
          isA<Exception>().having(
            (error) => error.toString(),
            'message',
            contains('Timed out waiting for playback to start.'),
          ),
        ),
      );

      expect(timeoutService.currentTrackId, isNull);
      expect(timeoutAudio.playing, isFalse);
      expect(timeoutAudio.playCalls, 1);
      expect(timeoutHive.records, isEmpty);
      expect(timeoutHive.historyWrites, isEmpty);
    },
  );

  test('rejects a non-positive playback-start timeout', () {
    expect(
      () => AudioPlayerService(
        dio: dio,
        hiveService: hive,
        audioPlayer: audio,
        audioSessionInitializer: () async {},
        playbackStartTimeout: Duration.zero,
      ),
      throwsArgumentError,
    );
  });

  test(
    'a late play rejection after commit restores previous track and removes failed history',
    () async {
      await play('A', pathA);
      audio.emitPosition(const Duration(seconds: 42));
      await play('B', pathB, savedPosition: 7);
      expect(hive.historyWrites, ['A', 'B']);
      expect(hive.records['B']?.lastPlayedAt, isNotNull);
      audio.initialPositions.clear();

      audio.failPlaySession(1, StateError('late native play rejection'));
      await pumpEventQueue(times: 50);

      expect(service.currentTrackId, 'A');
      expect(audio.currentUri, uriA);
      expect(audio.currentMediaItemId, 'A');
      expect(audio.playing, isTrue);
      expect(audio.position, greaterThanOrEqualTo(const Duration(seconds: 42)));
      expect(audio.initialPositions, [const Duration(seconds: 42)]);
      expect(hive.failedHistoryRestores, ['B']);
      expect(hive.records.containsKey('B'), isFalse);
      expect(hive.historyWrites, ['A', 'B']);
    },
  );

  test(
    'a late playback-event error after commit restores previous pause state',
    () async {
      await play('A', pathA);
      audio.emitPosition(const Duration(seconds: 42));
      await audio.pause();
      await play('B', pathB, savedPosition: 7);
      audio.initialPositions.clear();

      audio.emitPlaybackError(StateError('late playback event error'));
      await pumpEventQueue(times: 50);

      expect(service.currentTrackId, 'A');
      expect(audio.currentUri, uriA);
      expect(audio.playing, isFalse);
      expect(audio.position, const Duration(seconds: 42));
      expect(audio.playCalls, 2);
      expect(hive.failedHistoryRestores, ['B']);
      expect(hive.records.containsKey('B'), isFalse);
    },
  );

  test(
    'late rejection with no previous track clears identity and history',
    () async {
      await play('A', pathA);
      expect(service.currentTrackId, 'A');
      expect(hive.records['A']?.lastPlayedAt, isNotNull);

      audio.failPlaySession(0, StateError('late first-track rejection'));
      await pumpEventQueue(times: 50);

      expect(service.currentTrackId, isNull);
      expect(audio.playing, isFalse);
      expect(hive.failedHistoryRestores, ['A']);
      expect(hive.records.containsKey('A'), isFalse);
    },
  );

  test(
    'a late error from a superseded generation does not roll back latest C',
    () async {
      await play('A', pathA);
      await play('B', pathB);
      await play('C', pathC);
      expect(service.currentTrackId, 'C');

      audio.failPlaySession(
        1,
        StateError('late obsolete B rejection'),
        affectsPlayer: false,
      );
      await pumpEventQueue(times: 30);

      expect(service.currentTrackId, 'C');
      expect(audio.currentUri, uriC);
      expect(audio.playing, isTrue);
      expect(hive.records['C']?.lastPlayedAt, isNotNull);
      expect(hive.failedHistoryRestores, isEmpty);
    },
  );

  test(
    'a newer request during late-failure bookkeeping inherits A and cleanup survives',
    () async {
      await play('A', pathA);
      final historyGate = Completer<void>();
      hive.nextUpsertGate = historyGate;
      final requestB = play('B', pathB);
      await audio.waitForPlayCalls(2);
      await pumpEventQueue(times: 5);

      audio.failPlaySession(1, StateError('late B rejection while recording'));
      await pumpEventQueue(times: 5);
      expect(service.currentTrackId, 'A');

      final requestC = play('C', pathC);
      await requestC;
      expect(service.currentTrackId, 'C');
      historyGate.complete();
      await requestB;
      await pumpEventQueue(times: 50);

      expect(service.currentTrackId, 'C');
      expect(audio.currentUri, uriC);
      expect(audio.playing, isTrue);
      expect(hive.records['C']?.lastPlayedAt, isNotNull);
      expect(hive.records.containsKey('B'), isFalse);
      expect(hive.failedHistoryRestores, ['B']);
    },
  );

  test(
    'delayed failed history write cannot overwrite newer same-track success',
    () async {
      await play('A', pathA);
      final historyGate = Completer<void>();
      hive.nextUpsertGate = historyGate;
      final requestB = service.playAudio(
        pathB,
        title: 'Episode X',
        trackId: 'X',
        podcast: _model('X', pathB, lastPosition: 7),
      );
      await audio.waitForPlayCalls(2);
      await pumpEventQueue(times: 5);
      audio.failPlaySession(1, StateError('late failure for track X'));
      await pumpEventQueue(times: 5);
      expect(service.currentTrackId, 'A');

      final requestC = service.playAudio(
        pathC,
        title: 'Episode X',
        trackId: 'X',
        podcast: _model('X', pathC, lastPosition: 9),
      );
      await pumpEventQueue(times: 30);
      expect(service.currentTrackId, 'X');
      expect(audio.currentUri, uriC);
      historyGate.complete();
      await Future.wait([requestB, requestC]);
      await pumpEventQueue(times: 50);

      expect(service.currentTrackId, 'X');
      expect(audio.currentUri, uriC);
      expect(audio.playing, isTrue);
      expect(hive.records['X']?.previewUrl, pathC);
      expect(hive.records['X']?.lastPlayedAt, isNotNull);
      expect(hive.failedHistoryRestores, isEmpty);
    },
  );

  test(
    'late error from a timed-out B cannot resume or rewind restored paused A',
    () async {
      final timeoutService = AudioPlayerService(
        dio: dio,
        hiveService: hive,
        audioPlayer: audio,
        audioSessionInitializer: () async {},
        audioSessionActivator: audio.activateSession,
        playbackStartTimeout: const Duration(milliseconds: 20),
      );
      await timeoutService.playAudio(
        pathA,
        title: 'Episode A',
        trackId: 'A',
        podcast: _model('A', pathA),
      );
      audio.emitPosition(const Duration(seconds: 42));
      audio.noProgressOnPlayCall = 2;

      await expectLater(
        timeoutService.playAudio(
          pathB,
          title: 'Episode B',
          trackId: 'B',
          podcast: _model('B', pathB, lastPosition: 7),
        ),
        throwsA(isA<Exception>()),
      );
      expect(timeoutService.currentTrackId, 'A');
      await audio.pause();
      expect(audio.playing, isFalse);
      final playCallsBeforeLateError = audio.playCalls;

      audio.failPlaySession(
        1,
        StateError('late error from already timed-out B'),
        affectsPlayer: false,
      );
      await pumpEventQueue(times: 30);

      expect(timeoutService.currentTrackId, 'A');
      expect(audio.currentUri, uriA);
      expect(audio.playing, isFalse);
      expect(audio.playCalls, playCallsBeforeLateError);
      expect(audio.position, greaterThanOrEqualTo(const Duration(seconds: 42)));
      expect(hive.historyWrites, ['A']);
      expect(hive.failedHistoryRestores, isEmpty);
    },
  );
}
