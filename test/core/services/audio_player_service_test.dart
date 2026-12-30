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
  Completer<void>? nextPositionUpdateGate;
  Completer<void>? nextCachePathGate;
  Object? nextPositionUpdateError;
  int upsertCalls = 0;

  @override
  PodcastModel? readEpisodeRecord(String trackId) => records[trackId];

  @override
  List<PodcastModel> readAllEpisodeRecords() => records.values.toList();

  @override
  bool hasFavoriteEpisodeClaim(String trackId) => false;

  @override
  Future<void> writeEpisodeRecord(
    String trackId,
    PodcastModel record, {
    EpisodeMutationKind kind = EpisodeMutationKind.upsert,
  }) async {
    if (kind == EpisodeMutationKind.playbackHistory ||
        kind == EpisodeMutationKind.upsert) {
      upsertCalls++;
      final gate = nextUpsertGate;
      if (gate != null) {
        nextUpsertGate = null;
        await gate.future;
      }
      if (kind == EpisodeMutationKind.playbackHistory) {
        historyWrites.add(trackId);
      }
    }
    if (kind == EpisodeMutationKind.position) {
      positionWrites.add('$trackId:${record.lastPosition}');
      final gate = nextPositionUpdateGate;
      if (gate != null) {
        nextPositionUpdateGate = null;
        await gate.future;
      }
      final error = nextPositionUpdateError;
      if (error != null) {
        nextPositionUpdateError = null;
        throw error;
      }
    }
    if (kind == EpisodeMutationKind.cachedAudioPath) {
      final gate = nextCachePathGate;
      if (gate != null) {
        nextCachePathGate = null;
        await gate.future;
      }
    }
    records[trackId] = record;
  }

  @override
  Future<void> deleteEpisodeRecord(String trackId) async {
    records.remove(trackId);
  }

  @override
  Future<bool> rollbackPlaybackHistory(
    String trackId, {
    required Object ownerToken,
    bool Function()? canWrite,
    Object? restoreOwnerToken,
  }) async {
    final rolledBack = await super.rollbackPlaybackHistory(
      trackId,
      ownerToken: ownerToken,
      canWrite: canWrite,
      restoreOwnerToken: restoreOwnerToken,
    );
    if (rolledBack) failedHistoryRestores.add(trackId);
    return rolledBack;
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
  Uri? failOnceSource;
  final List<AudioSource> setSourceCalls = [];
  final List<Duration?> initialPositions = [];
  final List<Duration> seekCalls = [];
  final List<Completer<void>> playSessions = [];
  final List<bool> sessionActivationResults = [];
  final List<Completer<bool>> sessionActivationGates = [];
  Completer<void>? playRejectionGate;
  int sessionActivationCalls = 0;
  int playCalls = 0;
  int pauseCalls = 0;
  int stopCalls = 0;
  bool autoProgressOnPlay = true;
  bool completeOnPlay = false;
  int? noProgressOnPlayCall;
  Object? nextPauseError;
  Object? nextSeekError;
  Completer<void>? pauseGate;
  int disposeCalls = 0;
  Completer<void>? disposeGate;
  Object? disposeError;
  bool _playing = false;
  Duration _position = Duration.zero;
  Duration _bufferedPosition = Duration.zero;
  final Duration _duration = const Duration(minutes: 30);
  ProcessingState _processingState = ProcessingState.idle;
  AudioSource? _currentSource;

  @override
  Stream<Duration> get positionStream => _positions.stream;

  @override
  Stream<PlayerState> get playerStateStream => _states.stream;

  @override
  Stream<PlaybackEvent> get playbackEventStream => _playbackEvents.stream;

  @override
  Duration? get duration => _duration;

  @override
  Duration get bufferedPosition => _bufferedPosition;

  @override
  Duration get position => _position;

  @override
  bool get playing => _playing;

  @override
  ProcessingState get processingState => _processingState;

  @override
  PlayerState get playerState => PlayerState(_playing, _processingState);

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
    _bufferedPosition = position;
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

  void completePlayback({bool duplicate = false}) {
    _position = _duration;
    _bufferedPosition = _duration;
    _playing = true;
    _processingState = ProcessingState.completed;
    final session = playSessions.isEmpty ? null : playSessions.last;
    if (session != null && !session.isCompleted) {
      session.complete();
    }
    _states.add(PlayerState(true, ProcessingState.completed));
    if (duplicate) {
      _states.add(PlayerState(true, ProcessingState.completed));
    }
  }

  void emitStaleCompletedEvent() {
    _states.add(PlayerState(true, ProcessingState.completed));
  }

  void emitBuffering() {
    _playing = true;
    _processingState = ProcessingState.buffering;
    _states.add(PlayerState(true, ProcessingState.buffering));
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
    _bufferedPosition = Duration.zero;
    _processingState = ProcessingState.loading;
    final uri = (source as UriAudioSource).uri;
    final gate = sourceGates[uri.toString()];
    if (gate != null) {
      await gate.future;
    }
    if (failingSources.contains(uri.toString()) || failOnceSource == uri) {
      failOnceSource = null;
      throw Exception('failed to load ${uri.pathSegments.last}');
    }
    _processingState = ProcessingState.ready;
    return _duration;
  }

  @override
  Future<void> seek(Duration? position, {int? index}) async {
    final error = nextSeekError;
    if (error != null) {
      nextSeekError = null;
      throw error;
    }
    final target = position ?? Duration.zero;
    _position = target;
    seekCalls.add(target);
    _positions.add(target);
  }

  @override
  Future<void> play() {
    playCalls++;
    _playing = true;
    _processingState = ProcessingState.ready;
    _states.add(PlayerState(true, ProcessingState.ready));
    if (completeOnPlay) {
      final completedSession = Completer<void>()..complete();
      playSessions.add(completedSession);
      Future<void>.microtask(() {
        _position = _duration;
        _bufferedPosition = _duration;
        _processingState = ProcessingState.completed;
        _states.add(PlayerState(true, ProcessingState.completed));
      });
      return completedSession.future;
    }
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
    pauseCalls++;
    final gate = pauseGate;
    if (gate != null) {
      pauseGate = null;
      await gate.future;
    }
    final error = nextPauseError;
    if (error != null) {
      nextPauseError = null;
      throw error;
    }
    _playing = false;
    _states.add(PlayerState(false, _processingState));
  }

  @override
  Future<void> stop() async {
    stopCalls++;
    _playing = false;
    _processingState = ProcessingState.idle;
    _states.add(PlayerState(false, ProcessingState.idle));
  }

  @override
  Future<void> dispose() async {
    disposeCalls++;
    final gate = disposeGate;
    if (gate != null) {
      disposeGate = null;
      await gate.future;
    }
    final error = disposeError;
    if (error != null) {
      disposeError = null;
      throw error;
    }
    if (!_positions.isClosed) await _positions.close();
    if (!_states.isClosed) await _states.close();
    if (!_playbackEvents.isClosed) await _playbackEvents.close();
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

  Future<void> waitForCommittedTrack(String trackId) async {
    while (service.currentTrackId != trackId) {
      await Future<void>.delayed(Duration.zero);
    }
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
      await waitForCommittedTrack('X');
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

  test(
    'completion from a nonzero position publishes completed and resets once',
    () async {
      await play('A', pathA);
      audio.emitPosition(const Duration(seconds: 42));
      expect(service.playbackSnapshot.playing, isTrue);
      expect(service.playbackSnapshot.position, const Duration(seconds: 42));

      audio.completePlayback();
      await pumpEventQueue(times: 50);

      final snapshot = service.playbackSnapshot;
      expect(snapshot.trackId, 'A');
      expect(snapshot.podcast?.trackId, 'A');
      expect(snapshot.podcast?.trackName, 'Episode A');
      expect(snapshot.processingState, ProcessingState.completed);
      expect(snapshot.playing, isFalse);
      expect(snapshot.position, Duration.zero);
      expect(snapshot.bufferedPosition, const Duration(minutes: 30));
      expect(snapshot.duration, const Duration(minutes: 30));
      expect(snapshot.error, isNull);
      expect(service.currentTrackId, 'A');
      expect(audio.processingState, ProcessingState.completed);
      expect(audio.playing, isFalse);
      expect(audio.position, Duration.zero);
      expect(audio.playCalls, 1, reason: 'completion must not replay');
      expect(hive.records['A']?.lastPosition, 0);
      expect(
        hive.positionWrites.where((write) => write == 'A:0'),
        hasLength(1),
      );
    },
  );

  test('duplicate completion events are idempotent', () async {
    await play('A', pathA);
    audio.emitPosition(const Duration(seconds: 42));

    audio.completePlayback(duplicate: true);
    await pumpEventQueue(times: 50);

    expect(service.playbackSnapshot.processingState, ProcessingState.completed);
    expect(service.playbackSnapshot.playing, isFalse);
    expect(service.playbackSnapshot.position, Duration.zero);
    expect(service.playbackSnapshot.error, isNull);
    expect(audio.playCalls, 1);
    expect(hive.positionWrites.where((write) => write == 'A:0'), hasLength(1));
  });

  test(
    'manual replay is coalesced, starts from zero, and clears the completed state',
    () async {
      await play('A', pathA);
      audio.emitPosition(const Duration(seconds: 42));
      audio.completePlayback();
      await pumpEventQueue(times: 50);
      expect(service.playbackSnapshot.isCompleted, isTrue);

      final first = service.replayCompletedTrack();
      final second = service.replayCompletedTrack();
      expect(identical(first, second), isTrue);
      await Future.wait([first, second]);
      await pumpEventQueue(times: 20);

      final snapshot = service.playbackSnapshot;
      expect(audio.setSourceCalls, hasLength(2));
      expect(audio.initialPositions.last, isNull);
      expect(audio.playCalls, 2);
      expect(audio.position, const Duration(milliseconds: 1));
      expect(snapshot.trackId, 'A');
      expect(snapshot.processingState, ProcessingState.ready);
      expect(snapshot.playing, isTrue);
      expect(snapshot.position, const Duration(milliseconds: 1));
      expect(snapshot.error, isNull);
      expect(hive.records['A']?.lastPosition, 0);
      expect(
        hive.positionWrites.where((write) => write == 'A:0'),
        hasLength(1),
      );
    },
  );

  test(
    'a stale completed event cannot affect a newer committed track',
    () async {
      await play('A', pathA);
      audio.emitPosition(const Duration(seconds: 42));
      await play('B', pathB);
      expect(service.currentTrackId, 'B');
      expect(service.playbackSnapshot.playing, isTrue);

      audio.emitStaleCompletedEvent();
      await pumpEventQueue(times: 30);

      final snapshot = service.playbackSnapshot;
      expect(snapshot.trackId, 'B');
      expect(snapshot.processingState, ProcessingState.ready);
      expect(snapshot.playing, isTrue);
      expect(snapshot.position, const Duration(milliseconds: 1));
      expect(snapshot.error, isNull);
      expect(audio.currentUri, uriB);
      expect(audio.playCalls, 2);
      expect(audio.position, const Duration(milliseconds: 1));
      expect(hive.positionWrites, isEmpty);
      expect(hive.records['A']?.lastPosition, 0);
      expect(hive.records['B']?.lastPosition, 0);
    },
  );

  test(
    'completion racing a new playback keeps the new track and its saved position',
    () async {
      await play('A', pathA);
      await play('B', pathB, savedPosition: 7);
      await play('A', pathA);
      final zeroWriteGate = Completer<void>();
      hive.nextPositionUpdateGate = zeroWriteGate;
      audio.emitPosition(const Duration(seconds: 42));

      audio.completePlayback();
      final requestB = play('B', pathB, savedPosition: 7);
      await requestB;
      expect(service.currentTrackId, 'B');
      expect(service.playbackSnapshot.trackId, 'B');

      zeroWriteGate.complete();
      await pumpEventQueue(times: 50);

      final snapshot = service.playbackSnapshot;
      expect(snapshot.trackId, 'B');
      expect(snapshot.processingState, ProcessingState.ready);
      expect(snapshot.playing, isTrue);
      expect(snapshot.position, const Duration(milliseconds: 7001));
      expect(snapshot.error, isNull);
      expect(audio.currentUri, uriB);
      expect(audio.playing, isTrue);
      expect(audio.position, const Duration(milliseconds: 7001));
      expect(hive.records['A']?.lastPosition, 0);
      expect(hive.records['B']?.lastPosition, 7);
      expect(hive.positionWrites.where((write) => write == 'B:0'), isEmpty);
    },
  );

  test(
    'completion persistence failure is reported without claiming full success',
    () async {
      await play('A', pathA, savedPosition: 12);
      audio.emitPosition(const Duration(seconds: 42));
      hive.nextPositionUpdateError = StateError('position store unavailable');

      audio.completePlayback();
      await pumpEventQueue(times: 50);

      final snapshot = service.playbackSnapshot;
      expect(snapshot.processingState, ProcessingState.completed);
      expect(snapshot.playing, isFalse);
      expect(snapshot.position, Duration.zero);
      expect(snapshot.error?.phase, PlaybackFailurePhase.completion);
      expect(
        snapshot.error?.cause,
        isA<StateError>().having(
          (error) => error.message,
          'message',
          'position store unavailable',
        ),
      );
      expect(audio.position, Duration.zero);
      expect(hive.records['A']?.lastPosition, 12);
    },
  );

  test(
    'failed manual replay restores the completed track at zero paused',
    () async {
      await play('A', pathA);
      audio.emitPosition(const Duration(seconds: 42));
      audio.completePlayback();
      await pumpEventQueue(times: 50);
      audio.failOnceSource = uriA;

      await expectLater(service.replayCompletedTrack(), throwsException);
      await pumpEventQueue(times: 30);

      final snapshot = service.playbackSnapshot;
      expect(snapshot.trackId, 'A');
      expect(snapshot.podcast?.trackId, 'A');
      expect(snapshot.processingState, ProcessingState.completed);
      expect(snapshot.playing, isFalse);
      expect(snapshot.position, Duration.zero);
      expect(snapshot.error?.phase, PlaybackFailurePhase.sourceSwitch);
      expect(service.currentTrackId, 'A');
      expect(audio.currentUri, uriA);
      expect(audio.playing, isFalse);
      expect(audio.position, Duration.zero);
      expect(audio.playCalls, 1);
    },
  );

  test(
    'failed switch restores a completed track at zero and replay remains available',
    () async {
      await play('A', pathA);
      audio.emitPosition(const Duration(seconds: 42));
      audio.completePlayback();
      await pumpEventQueue(times: 50);
      expect(service.playbackSnapshot.isCompleted, isTrue);
      audio.failingSources.add(uriB.toString());

      await expectLater(play('B', pathB), throwsException);
      await pumpEventQueue(times: 30);

      var snapshot = service.playbackSnapshot;
      expect(snapshot.trackId, 'A');
      expect(snapshot.processingState, ProcessingState.completed);
      expect(snapshot.playing, isFalse);
      expect(snapshot.position, Duration.zero);
      expect(snapshot.error?.phase, PlaybackFailurePhase.sourceSwitch);
      expect(service.currentTrackId, 'A');
      expect(audio.currentUri, uriA);
      expect(audio.playCalls, 1);

      await service.replayCompletedTrack();
      await pumpEventQueue(times: 20);
      snapshot = service.playbackSnapshot;
      expect(snapshot.trackId, 'A');
      expect(snapshot.processingState, ProcessingState.ready);
      expect(snapshot.playing, isTrue);
      expect(snapshot.position, const Duration(milliseconds: 1));
      expect(snapshot.error, isNull);
      expect(audio.playCalls, 2);
    },
  );

  test(
    'completion during startup confirmation is committed and handled once',
    () async {
      audio.completeOnPlay = true;

      await play('A', pathA);
      await pumpEventQueue(times: 50);

      final snapshot = service.playbackSnapshot;
      expect(snapshot.trackId, 'A');
      expect(snapshot.processingState, ProcessingState.completed);
      expect(snapshot.playing, isFalse);
      expect(snapshot.position, Duration.zero);
      expect(snapshot.error, isNull);
      expect(service.currentTrackId, 'A');
      expect(audio.processingState, ProcessingState.completed);
      expect(audio.playing, isFalse);
      expect(audio.position, Duration.zero);
      expect(audio.playCalls, 1);
      expect(hive.records['A']?.lastPosition, 0);
      expect(
        hive.positionWrites.where((write) => write == 'A:0'),
        hasLength(1),
      );
    },
  );

  test(
    'a late playback-event error cannot roll back or clear a completed track',
    () async {
      await play('A', pathA);
      audio.emitPosition(const Duration(seconds: 42));
      audio.completePlayback();
      await pumpEventQueue(times: 50);
      expect(service.playbackSnapshot.isCompleted, isTrue);

      audio.emitPlaybackError(StateError('error after natural completion'));
      await pumpEventQueue(times: 30);

      final snapshot = service.playbackSnapshot;
      expect(snapshot.trackId, 'A');
      expect(snapshot.processingState, ProcessingState.completed);
      expect(snapshot.playing, isFalse);
      expect(snapshot.position, Duration.zero);
      expect(service.currentTrackId, 'A');
      expect(audio.currentUri, uriA);
      expect(audio.playCalls, 1);
      expect(hive.records.containsKey('A'), isTrue);
      expect(hive.records['A']?.lastPosition, 0);
      expect(hive.failedHistoryRestores, isEmpty);
    },
  );

  test(
    'same-track replay keeps zero baseline when old completion zero is skipped',
    () async {
      await play('A', pathA, savedPosition: 12);
      final positionGate = Completer<void>();
      hive.nextPositionUpdateGate = positionGate;
      audio.emitPosition(const Duration(seconds: 10));
      while (hive.nextPositionUpdateGate != null) {
        await Future<void>.delayed(Duration.zero);
      }
      audio.emitPosition(const Duration(seconds: 42));

      audio.completePlayback();
      final replay = service.replayCompletedTrack();
      await audio.waitForPlayCalls(2);
      positionGate.complete();
      await replay;
      await pumpEventQueue(times: 30);

      final snapshot = service.playbackSnapshot;
      expect(snapshot.trackId, 'A');
      expect(snapshot.processingState, ProcessingState.ready);
      expect(snapshot.playing, isTrue);
      expect(snapshot.position, const Duration(milliseconds: 1));
      expect(snapshot.error, isNull);
      expect(audio.playCalls, 2);
      expect(hive.records['A']?.lastPosition, 0);
      expect(hive.positionWrites, contains('A:10'));
      expect(hive.positionWrites, isNot(contains('A:0')));
    },
  );

  test(
    'seek failure is reported and later saves cannot undo completed zero',
    () async {
      await play('A', pathA, savedPosition: 12);
      audio.emitPosition(const Duration(seconds: 42));
      audio.nextSeekError = StateError('seek to start failed');

      audio.completePlayback();
      await pumpEventQueue(times: 50);

      var snapshot = service.playbackSnapshot;
      expect(snapshot.processingState, ProcessingState.completed);
      expect(snapshot.playing, isFalse);
      expect(snapshot.position, const Duration(minutes: 30));
      expect(snapshot.error?.phase, PlaybackFailurePhase.completion);
      expect(
        snapshot.error?.cause,
        isA<StateError>().having(
          (error) => error.message,
          'message',
          'seek to start failed',
        ),
      );
      expect(audio.position, const Duration(minutes: 30));
      expect(hive.records['A']?.lastPosition, 0);
      expect(
        hive.positionWrites.where((write) => write == 'A:0'),
        hasLength(1),
      );

      await service.savePositionNow();
      snapshot = service.playbackSnapshot;
      expect(hive.records['A']?.lastPosition, 0);
      expect(hive.positionWrites, isNot(contains('A:1800')));
      expect(snapshot.error?.phase, PlaybackFailurePhase.completion);
    },
  );

  test(
    'pause failure is reported while seek still resets the player position',
    () async {
      await play('A', pathA);
      audio.emitPosition(const Duration(seconds: 42));
      audio.nextPauseError = StateError('pause after completion failed');

      audio.completePlayback();
      await pumpEventQueue(times: 50);

      final snapshot = service.playbackSnapshot;
      expect(snapshot.processingState, ProcessingState.completed);
      expect(snapshot.playing, isTrue);
      expect(snapshot.position, Duration.zero);
      expect(snapshot.error?.phase, PlaybackFailurePhase.completion);
      expect(
        snapshot.error?.cause,
        isA<StateError>().having(
          (error) => error.message,
          'message',
          'pause after completion failed',
        ),
      );
      expect(audio.playing, isTrue);
      expect(audio.position, Duration.zero);
      expect(hive.records['A']?.lastPosition, 0);
    },
  );

  test(
    'pause preserves committed identity and stores the current position',
    () async {
      await play('A', pathA);
      audio.emitPosition(const Duration(seconds: 12));
      final before = service.playbackSnapshot;

      await service.pauseAudio();

      final snapshot = service.playbackSnapshot;
      expect(service.currentTrackId, 'A');
      expect(snapshot.trackId, 'A');
      expect(snapshot.podcast, same(before.podcast));
      expect(snapshot.processingState, ProcessingState.ready);
      expect(snapshot.playing, isFalse);
      expect(snapshot.position, const Duration(seconds: 12));
      expect(snapshot.error, isNull);
      expect(audio.playing, isFalse);
      expect(audio.setSourceCalls, hasLength(1));
      expect(audio.playCalls, 1);
      expect(audio.pauseCalls, 1);
      expect(hive.records['A']?.lastPosition, 12);
    },
  );

  test(
    'resume continues the same committed track without replacing its source',
    () async {
      await play('A', pathA);
      audio.emitPosition(const Duration(seconds: 12));
      await service.pauseAudio();
      final paused = service.playbackSnapshot;

      await service.resumeCurrentPlayback();
      await pumpEventQueue(times: 20);

      final snapshot = service.playbackSnapshot;
      expect(service.currentTrackId, 'A');
      expect(snapshot.trackId, 'A');
      expect(snapshot.podcast, same(paused.podcast));
      expect(snapshot.processingState, ProcessingState.ready);
      expect(snapshot.playing, isTrue);
      expect(snapshot.position, const Duration(seconds: 12, milliseconds: 1));
      expect(snapshot.error, isNull);
      expect(audio.setSourceCalls, hasLength(1));
      expect(audio.playCalls, 2);
      expect(audio.currentUri, uriA);
      expect(audio.playing, isTrue);
    },
  );

  test(
    'committed buffering playback can still be paused by the service',
    () async {
      await play('A', pathA);
      audio.emitBuffering();
      await pumpEventQueue(times: 10);
      expect(
        service.playbackSnapshot.processingState,
        ProcessingState.buffering,
      );
      expect(service.playbackSnapshot.playing, isTrue);

      await service.pauseAudio();

      final snapshot = service.playbackSnapshot;
      expect(service.currentTrackId, 'A');
      expect(snapshot.trackId, 'A');
      expect(snapshot.processingState, ProcessingState.buffering);
      expect(snapshot.playing, isFalse);
      expect(snapshot.error, isNull);
      expect(audio.playing, isFalse);
      expect(audio.pauseCalls, 1);
      expect(audio.setSourceCalls, hasLength(1));

      await service.resumeCurrentPlayback();
      await pumpEventQueue(times: 20);
      final resumed = service.playbackSnapshot;
      expect(service.currentTrackId, 'A');
      expect(resumed.trackId, 'A');
      expect(resumed.processingState, ProcessingState.ready);
      expect(resumed.playing, isTrue);
      expect(resumed.error, isNull);
      expect(audio.setSourceCalls, hasLength(1));
      expect(audio.playCalls, 2);
    },
  );

  test('duplicate pause and duplicate resume requests are coalesced', () async {
    await play('A', pathA);
    final firstPause = service.pauseAudio();
    final secondPause = service.pauseAudio();
    expect(identical(firstPause, secondPause), isTrue);
    await Future.wait([firstPause, secondPause]);
    expect(audio.pauseCalls, 1);

    final firstResume = service.resumeCurrentPlayback();
    final secondResume = service.resumeCurrentPlayback();
    expect(identical(firstResume, secondResume), isTrue);
    await Future.wait([firstResume, secondResume]);
    await pumpEventQueue(times: 20);
    expect(audio.playCalls, 2);
    expect(service.playbackSnapshot.playing, isTrue);
  });

  test(
    'pause failure publishes a control error and a retry clears it',
    () async {
      await play('A', pathA);
      audio.emitPosition(const Duration(seconds: 12));
      audio.nextPauseError = StateError('pause failed');

      await expectLater(service.pauseAudio(), throwsA(isA<StateError>()));
      await pumpEventQueue(times: 10);

      var snapshot = service.playbackSnapshot;
      expect(service.currentTrackId, 'A');
      expect(snapshot.trackId, 'A');
      expect(snapshot.playing, isTrue);
      expect(snapshot.position, const Duration(seconds: 12));
      expect(snapshot.error?.phase, PlaybackFailurePhase.control);
      expect(snapshot.error?.message, 'تعذر إيقاف التشغيل مؤقتًا.');
      expect(audio.playing, isTrue);
      expect(audio.setSourceCalls, hasLength(1));

      await service.pauseAudio();
      snapshot = service.playbackSnapshot;
      expect(snapshot.playing, isFalse);
      expect(snapshot.error, isNull);
      expect(service.currentTrackId, 'A');
    },
  );

  test(
    'resume activation failure keeps identity/position and can be retried',
    () async {
      await play('A', pathA);
      audio.emitPosition(const Duration(seconds: 12));
      await service.pauseAudio();
      audio.sessionActivationResults.add(false);

      await expectLater(
        service.resumeCurrentPlayback(),
        throwsA(isA<Exception>()),
      );
      await pumpEventQueue(times: 10);

      var snapshot = service.playbackSnapshot;
      expect(service.currentTrackId, 'A');
      expect(snapshot.trackId, 'A');
      expect(snapshot.processingState, ProcessingState.ready);
      expect(snapshot.playing, isFalse);
      expect(snapshot.position, const Duration(seconds: 12));
      expect(snapshot.error?.phase, PlaybackFailurePhase.control);
      expect(snapshot.error?.message, 'تعذر متابعة التشغيل.');
      expect(audio.setSourceCalls, hasLength(1));
      expect(audio.playCalls, 1);

      await service.resumeCurrentPlayback();
      await pumpEventQueue(times: 20);
      snapshot = service.playbackSnapshot;
      expect(snapshot.trackId, 'A');
      expect(snapshot.playing, isTrue);
      expect(snapshot.error, isNull);
      expect(audio.playCalls, 2);
    },
  );

  test(
    'late resume rejection reports a control error without changing track',
    () async {
      await play('A', pathA);
      audio.emitPosition(const Duration(seconds: 12));
      await service.pauseAudio();
      await service.resumeCurrentPlayback();
      audio.failPlaySession(1, StateError('resume rejected late'));
      await pumpEventQueue(times: 30);

      final snapshot = service.playbackSnapshot;
      expect(service.currentTrackId, 'A');
      expect(snapshot.trackId, 'A');
      expect(snapshot.processingState, ProcessingState.ready);
      expect(snapshot.playing, isFalse);
      expect(snapshot.error?.phase, PlaybackFailurePhase.control);
      expect(snapshot.error?.message, 'تعذر استمرار التشغيل.');
      expect(audio.setSourceCalls, hasLength(1));
      expect(audio.playCalls, 2);
    },
  );

  test(
    'seek clamps to track bounds, updates snapshot, and reports failure',
    () async {
      await play('A', pathA);
      await service.seekCurrentPlayback(const Duration(seconds: 20));

      var snapshot = service.playbackSnapshot;
      expect(audio.seekCalls.last, const Duration(seconds: 20));
      expect(snapshot.position, const Duration(seconds: 20));
      expect(snapshot.playing, isTrue);
      expect(service.currentTrackId, 'A');
      expect(snapshot.error, isNull);

      await service.seekCurrentPlayback(const Duration(seconds: -2));
      snapshot = service.playbackSnapshot;
      expect(audio.seekCalls.last, Duration.zero);
      expect(snapshot.position, Duration.zero);

      await service.seekCurrentPlayback(const Duration(minutes: 45));
      snapshot = service.playbackSnapshot;
      expect(audio.seekCalls.last, const Duration(minutes: 30));
      expect(snapshot.position, const Duration(minutes: 30));

      audio.nextSeekError = StateError('seek failed');
      await expectLater(
        service.seekCurrentPlayback(const Duration(seconds: 15)),
        throwsA(isA<StateError>()),
      );
      snapshot = service.playbackSnapshot;
      expect(snapshot.position, const Duration(minutes: 30));
      expect(snapshot.error?.phase, PlaybackFailurePhase.control);
      expect(snapshot.error?.message, 'تعذر تغيير موضع التشغيل.');
      expect(service.currentTrackId, 'A');
      expect(audio.setSourceCalls, hasLength(1));

      await service.seekCurrentPlayback(const Duration(seconds: 15));
      snapshot = service.playbackSnapshot;
      expect(snapshot.position, const Duration(seconds: 15));
      expect(snapshot.error, isNull);
    },
  );

  test(
    'controls reject completed playback without changing snapshot',
    () async {
      await play('A', pathA);
      audio.completePlayback();
      await pumpEventQueue(times: 50);
      final completed = service.playbackSnapshot;
      final seekCalls = audio.seekCalls.length;
      final pauseCalls = audio.pauseCalls;

      expect(() => service.pauseAudio(), throwsStateError);
      expect(() => service.resumeCurrentPlayback(), throwsStateError);
      expect(
        () => service.seekCurrentPlayback(const Duration(seconds: 1)),
        throwsStateError,
      );
      await pumpEventQueue(times: 10);

      final snapshot = service.playbackSnapshot;
      expect(snapshot, same(completed));
      expect(snapshot.processingState, ProcessingState.completed);
      expect(snapshot.playing, isFalse);
      expect(snapshot.position, Duration.zero);
      expect(snapshot.error, isNull);
      expect(service.currentTrackId, 'A');
      expect(audio.seekCalls, hasLength(seekCalls));
      expect(audio.pauseCalls, pauseCalls);
    },
  );

  test(
    'controls are rejected while another committed source is pending',
    () async {
      await play('A', pathA);
      final gate = Completer<void>();
      audio.sourceGates[uriB.toString()] = gate;
      final requestB = service.playAudio(
        pathB,
        title: 'Episode B',
        trackId: 'B',
        podcast: _model('B', pathB),
      );
      await audio.waitForSetSourceCalls(2);
      final before = service.playbackSnapshot;

      expect(() => service.pauseAudio(), throwsStateError);
      expect(
        () => service.seekCurrentPlayback(const Duration(seconds: 1)),
        throwsStateError,
      );
      expect(service.playbackSnapshot, same(before));
      expect(service.currentTrackId, 'A');

      gate.complete();
      await requestB;
      await pumpEventQueue(times: 20);
      expect(service.currentTrackId, 'B');
      expect(service.playbackSnapshot.trackId, 'B');
    },
  );

  test('replay is rejected while a newer source request is pending', () async {
    await play('A', pathA);
    audio.completePlayback();
    await pumpEventQueue(times: 50);
    expect(service.playbackSnapshot.isCompleted, isTrue);

    final gate = Completer<void>();
    audio.sourceGates[uriB.toString()] = gate;
    final requestB = service.playAudio(
      pathB,
      title: 'Episode B',
      trackId: 'B',
      podcast: _model('B', pathB),
    );
    await audio.waitForSetSourceCalls(2);
    final completedA = service.playbackSnapshot;
    expect(completedA.trackId, 'A');
    expect(completedA.processingState, ProcessingState.completed);

    await expectLater(
      service.replayCompletedTrack(),
      throwsA(isA<StateError>()),
    );
    expect(audio.setSourceCalls, hasLength(2));
    expect(service.playbackSnapshot, same(completedA));

    gate.complete();
    await requestB;
    await pumpEventQueue(times: 20);
    expect(service.currentTrackId, 'B');
    expect(service.playbackSnapshot.trackId, 'B');
    expect(service.playbackSnapshot.error, isNull);
  });

  test(
    'dispose is idempotent and releases every owned subscription once',
    () async {
      await play('A', pathA);
      final lastSnapshot = service.playbackSnapshot;
      final disposeGate = Completer<void>();
      audio.disposeGate = disposeGate;

      expect(audio._positions.hasListener, isTrue);
      expect(audio._states.hasListener, isTrue);
      expect(audio._playbackEvents.hasListener, isTrue);

      service.dispose();
      service.dispose();
      await pumpEventQueue(times: 10);

      expect(audio.disposeCalls, 1);
      expect(audio._positions.hasListener, isFalse);
      expect(audio._states.hasListener, isFalse);
      expect(audio._playbackEvents.hasListener, isFalse);

      audio._positions.add(const Duration(seconds: 99));
      audio._states.add(PlayerState(true, ProcessingState.ready));
      audio._playbackEvents.addError(StateError('late event after disposal'));
      await pumpEventQueue(times: 10);
      expect(service.playbackSnapshot, same(lastSnapshot));

      disposeGate.complete();
      await pumpEventQueue(times: 10);
      expect(audio.disposeCalls, 1);
    },
  );

  test(
    'new source and control operations are rejected after disposal',
    () async {
      await play('A', pathA);
      audio.disposeGate = Completer<void>()..complete();
      service.dispose();
      final lastSnapshot = service.playbackSnapshot;
      await pumpEventQueue(times: 10);

      expect(() => service.pauseAudio(), throwsStateError);
      expect(() => service.resumeCurrentPlayback(), throwsStateError);
      expect(
        () => service.seekCurrentPlayback(const Duration(seconds: 1)),
        throwsStateError,
      );
      expect(() => service.replayCompletedTrack(), throwsStateError);
      await expectLater(
        service.playAudio(
          pathA,
          title: 'Episode A',
          trackId: 'A',
          podcast: _model('A', pathA),
        ),
        throwsStateError,
      );
      await expectLater(service.stopAudio(), throwsStateError);
      expect(service.playbackSnapshot, same(lastSnapshot));
      expect(service.currentTrackId, 'A');
      expect(audio.disposeCalls, 1);
    },
  );

  test(
    'pending start confirmation is aborted when service is disposed',
    () async {
      final activation = Completer<bool>();
      audio.sessionActivationGates.add(activation);
      final request = service.playAudio(
        pathA,
        title: 'Episode A',
        trackId: 'A',
        podcast: _model('A', pathA),
      );
      await audio.waitForSessionActivationCalls(1);
      expect(audio.playCalls, 0);
      expect(service.playbackSnapshot.trackId, isNull);

      service.dispose();
      await expectLater(request, completes);
      await pumpEventQueue(times: 10);
      activation.complete(true);
      await pumpEventQueue(times: 10);

      expect(audio.playCalls, 0);
      expect(service.playbackSnapshot.trackId, isNull);
      expect(hive.historyWrites, isEmpty);
      expect(audio.disposeCalls, 1);
    },
  );

  test('pending source load finishing after disposal is ignored', () async {
    final loadGate = Completer<void>();
    audio.sourceGates[uriA.toString()] = loadGate;
    final request = service.playAudio(
      pathA,
      title: 'Episode A',
      trackId: 'A',
      podcast: _model('A', pathA),
    );
    await audio.waitForSetSourceCalls(1);

    service.dispose();
    await pumpEventQueue(times: 10);
    loadGate.complete();
    await expectLater(request, completes);
    await pumpEventQueue(times: 20);

    expect(audio.playCalls, 0);
    expect(service.playbackSnapshot.trackId, isNull);
    expect(hive.historyWrites, isEmpty);
    expect(audio.disposeCalls, 1);
  });

  test(
    'pending pause finishing after disposal does not publish or persist',
    () async {
      await play('A', pathA);
      audio.emitPosition(const Duration(seconds: 12));
      final lastSnapshot = service.playbackSnapshot;
      final pauseGate = Completer<void>();
      audio.pauseGate = pauseGate;
      final pause = service.pauseAudio();
      await pumpEventQueue(times: 5);
      expect(audio.pauseCalls, 1);

      final disposeGate = Completer<void>();
      audio.disposeGate = disposeGate;
      service.dispose();
      await pumpEventQueue(times: 10);
      audio.emitPosition(const Duration(seconds: 15));
      pauseGate.complete();
      await expectLater(pause, completes);
      await pumpEventQueue(times: 20);

      expect(service.playbackSnapshot, same(lastSnapshot));
      expect(service.playbackSnapshot.playing, isTrue);
      expect(service.playbackSnapshot.error, isNull);
      // Disposal saves the captured committed position (12). The paused control
      // must not persist the later raw position (15) after disposal.
      expect(hive.records['A']?.lastPosition, 12);
      expect(audio.disposeCalls, 1);
      disposeGate.complete();
      await pumpEventQueue(times: 10);
    },
  );

  test(
    'completion persistence finishing after disposal does not write zero',
    () async {
      await play('A', pathA, savedPosition: 12);
      final holdWrite = Completer<void>();
      hive.nextPositionUpdateGate = holdWrite;
      audio.emitPosition(const Duration(seconds: 10));
      await pumpEventQueue(times: 5);
      audio.completePlayback();
      await pumpEventQueue(times: 5);
      final completedSnapshot = service.playbackSnapshot;
      expect(completedSnapshot.processingState, ProcessingState.completed);
      expect(hive.records['A']?.lastPosition, 12);

      service.dispose();
      await pumpEventQueue(times: 10);
      holdWrite.complete();
      await pumpEventQueue(times: 30);

      expect(hive.records['A']?.lastPosition, 10);
      expect(hive.records['A']?.lastPosition, isNot(0));
      expect(service.playbackSnapshot, same(completedSnapshot));
      expect(audio.disposeCalls, 1);
    },
  );

  test(
    'dispose cleanup failure does not hide the primary control failure',
    () async {
      await play('A', pathA);
      final primaryError = StateError('primary pause failure');
      audio.nextPauseError = primaryError;
      audio.disposeError = StateError('cleanup dispose failure');

      await expectLater(service.pauseAudio(), throwsA(same(primaryError)));
      final failedSnapshot = service.playbackSnapshot;
      expect(failedSnapshot.error?.phase, PlaybackFailurePhase.control);
      expect(failedSnapshot.error?.cause, same(primaryError));

      service.dispose();
      await pumpEventQueue(times: 20);

      expect(audio.disposeCalls, 1);
      expect(service.playbackSnapshot, same(failedSnapshot));
      expect(service.playbackSnapshot.error?.cause, same(primaryError));
    },
  );

  test('audio-session initialization failure is contained safely', () async {
    final initializationAudio = _FakeAudioPlayer();
    final initializationService = AudioPlayerService(
      dio: dio,
      hiveService: hive,
      audioPlayer: initializationAudio,
      audioSessionInitializer: () async {
        throw StateError('session initialization failed');
      },
    );

    await pumpEventQueue(times: 20);
    expect(
      initializationService.playbackSnapshot.processingState,
      ProcessingState.idle,
    );

    initializationService.dispose();
    await pumpEventQueue(times: 20);
    expect(initializationAudio.disposeCalls, 1);
  });

  test('disposal during cache metadata write compensates stale path', () async {
    const remoteUrl = 'https://example.test/remote-r.mp3';
    final metadataGate = Completer<void>();
    hive.nextCachePathGate = metadataGate;
    final remoteService = AudioPlayerService(
      dio: dio,
      hiveService: hive,
      audioPlayer: audio,
      audioSessionInitializer: () async {},
      audioSessionActivator: audio.activateSession,
      audioCachePathLookup: (_) async => null,
      audioCacheDownloader: (_) async => 'cached/r.mp3',
    );
    await remoteService.playAudio(
      remoteUrl,
      title: 'Episode R',
      trackId: 'R',
      podcast: _model('R', remoteUrl, lastPosition: 12),
    );
    while (hive.nextCachePathGate != null) {
      await Future<void>.delayed(Duration.zero);
    }
    expect(hive.records['R']?.lastPosition, 12);

    remoteService.dispose();
    await pumpEventQueue(times: 10);
    metadataGate.complete();
    await pumpEventQueue(times: 30);

    expect(hive.records.containsKey('R'), isTrue);
    expect(hive.records['R']?.lastPosition, 12);
    expect(hive.records['R']?.cachedAudioPath, isNull);
    expect(hive.failedHistoryRestores, isEmpty);
    expect(hive.positionWrites, ['R:12']);
    expect(audio.disposeCalls, 1);
  });

  test(
    'in-flight stopAudio does not call player stop after disposal',
    () async {
      await play('A', pathA);
      final lastSnapshot = service.playbackSnapshot;
      final saveGate = Completer<void>();
      hive.nextPositionUpdateGate = saveGate;
      final stop = service.stopAudio();
      await pumpEventQueue(times: 5);
      expect(audio.stopCalls, 0);

      service.dispose();
      await pumpEventQueue(times: 10);
      saveGate.complete();
      await expectLater(stop, completes);
      await pumpEventQueue(times: 20);

      expect(audio.stopCalls, 0);
      expect(service.playbackSnapshot, same(lastSnapshot));
      expect(audio.disposeCalls, 1);
    },
  );

  test(
    'automatic cache completion preserves newer progress and download fields',
    () async {
      const remoteUrl = 'https://example.test/remote-preserve.mp3';
      final cacheGate = Completer<String>();
      final cacheStarted = Completer<void>();
      final downloadedAt = DateTime(2026, 2, 3, 4, 5);
      hive.records['R'] = _model('R', remoteUrl, lastPosition: 12).copyWith(
        localFilePath: '/downloads/R.mp3',
        isDownloaded: true,
        downloadedAt: downloadedAt,
      );
      final remoteService = AudioPlayerService(
        dio: dio,
        hiveService: hive,
        audioPlayer: audio,
        audioSessionInitializer: () async {},
        audioSessionActivator: audio.activateSession,
        audioCachePathLookup: (_) async => null,
        audioCacheDownloader: (_) {
          cacheStarted.complete();
          return cacheGate.future;
        },
      );

      await remoteService.playAudio(
        remoteUrl,
        title: 'Episode R',
        trackId: 'R',
        podcast: _model('R', remoteUrl, lastPosition: 12),
      );
      await cacheStarted.future;
      audio.emitPosition(const Duration(seconds: 30));
      await pumpEventQueue(times: 30);
      expect(hive.records['R']?.lastPosition, 30);
      expect(hive.records['R']?.cachedAudioPath, isNull);

      cacheGate.complete('cached/preserved-r.mp3');
      await pumpEventQueue(times: 50);

      final latest = hive.records['R']!;
      expect(latest.cachedAudioPath, 'cached/preserved-r.mp3');
      expect(latest.lastPosition, 30);
      expect(latest.lastPlayedAt, isNotNull);
      expect(latest.isDownloaded, isTrue);
      expect(latest.localFilePath, '/downloads/R.mp3');
      expect(latest.downloadedAt, downloadedAt);
      expect(hive.failedHistoryRestores, isEmpty);
      remoteService.dispose();
      await pumpEventQueue(times: 20);
    },
  );

  test('cache completed after disposal cannot publish a cached path', () async {
    const remoteUrl = 'https://example.test/remote-disposed.mp3';
    final cacheGate = Completer<String>();
    final cacheStarted = Completer<void>();
    final remoteService = AudioPlayerService(
      dio: dio,
      hiveService: hive,
      audioPlayer: audio,
      audioSessionInitializer: () async {},
      audioSessionActivator: audio.activateSession,
      audioCachePathLookup: (_) async => null,
      audioCacheDownloader: (_) {
        cacheStarted.complete();
        return cacheGate.future;
      },
    );
    await remoteService.playAudio(
      remoteUrl,
      title: 'Episode R',
      trackId: 'R',
      podcast: _model('R', remoteUrl, lastPosition: 12),
    );
    await cacheStarted.future;
    expect(hive.records['R']?.lastPlayedAt, isNotNull);

    remoteService.dispose();
    await pumpEventQueue(times: 20);
    cacheGate.complete('cached/obsolete-disposed-r.mp3');
    await pumpEventQueue(times: 50);

    expect(hive.records['R']?.cachedAudioPath, isNull);
    expect(hive.records['R']?.lastPosition, 12);
    expect(hive.records['R']?.lastPlayedAt, isNotNull);
    expect(hive.failedHistoryRestores, isEmpty);
  });

  test(
    'failed same-track replay returns history ownership to restored attempt',
    () async {
      await play('A', pathA, savedPosition: 8);
      final firstHistory = hive.records['A']!;
      expect(hive.historyWrites, ['A']);

      await service.playAudio(
        pathB,
        title: 'Episode A replay',
        trackId: 'A',
        podcast: _model('A', pathB, lastPosition: 8),
      );
      expect(hive.historyWrites, ['A', 'A']);
      expect(hive.failedHistoryRestores, isEmpty);

      audio.failPlaySession(1, StateError('late same-track replay failure'));
      await pumpEventQueue(times: 50);

      expect(service.currentTrackId, 'A');
      expect(audio.currentUri, uriA);
      expect(hive.failedHistoryRestores, ['A']);
      expect(hive.records['A']?.lastPlayedAt, firstHistory.lastPlayedAt);
      expect(hive.records['A']?.lastPosition, 8);

      await service.savePositionNow();
      expect(hive.positionWrites, isNotEmpty);
      expect(hive.positionWrites.last, 'A:8');
      expect(hive.records['A']?.lastPosition, 8);
      expect(hive.records['A']?.lastPlayedAt, isNotNull);
    },
  );

  test(
    'queued periodic position is compensated when newer same-track attempt activates',
    () async {
      await play('A', pathA);
      final positionGate = Completer<void>();
      hive.nextPositionUpdateGate = positionGate;
      audio.emitPosition(const Duration(seconds: 10));
      while (hive.nextPositionUpdateGate != null) {
        await Future<void>.delayed(Duration.zero);
      }
      final explicitSave = service.savePositionNow();
      // P_A owns the Hive lock but is waiting on its backend write. B can
      // become the active playback attempt while its history write queues.
      final requestB = service.playAudio(
        pathB,
        title: 'Episode A newer attempt',
        trackId: 'A',
        podcast: _model('A', pathB),
      );
      await audio.waitForPlayCalls(2);
      await pumpEventQueue(times: 10);

      positionGate.complete();
      await Future.wait([explicitSave, requestB]);
      await pumpEventQueue(times: 40);

      final latest = hive.records['A']!;
      expect(hive.positionWrites, contains('A:10'));
      expect(
        hive.positionWrites.where((write) => write == 'A:10'),
        hasLength(1),
      );
      expect(latest.lastPosition, isNot(10));
      expect(latest.lastPosition, 0);
      expect(latest.lastPlayedAt, isNotNull);
    },
  );

  test(
    'cache completed after late playback failure cannot publish or restore data',
    () async {
      const remoteUrl = 'https://example.test/remote-failed.mp3';
      final cacheGate = Completer<String>();
      final cacheStarted = Completer<void>();
      final remoteService = AudioPlayerService(
        dio: dio,
        hiveService: hive,
        audioPlayer: audio,
        audioSessionInitializer: () async {},
        audioSessionActivator: audio.activateSession,
        audioCachePathLookup: (_) async => null,
        audioCacheDownloader: (_) {
          cacheStarted.complete();
          return cacheGate.future;
        },
      );
      await remoteService.playAudio(
        remoteUrl,
        title: 'Episode R',
        trackId: 'R',
        podcast: _model('R', remoteUrl, lastPosition: 12),
      );
      await cacheStarted.future;
      expect(hive.records['R']?.lastPlayedAt, isNotNull);

      audio.failPlaySession(0, StateError('late failure after cache started'));
      await pumpEventQueue(times: 50);
      expect(hive.failedHistoryRestores, ['R']);
      expect(hive.records.containsKey('R'), isFalse);

      cacheGate.complete('cached/obsolete-failed-r.mp3');
      await pumpEventQueue(times: 50);

      expect(hive.records.containsKey('R'), isFalse);
      expect(hive.failedHistoryRestores, ['R']);
      remoteService.dispose();
      await pumpEventQueue(times: 20);
    },
  );
}
