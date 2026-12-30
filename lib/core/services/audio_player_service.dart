import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:just_audio/just_audio.dart';
import 'package:just_audio_background/just_audio_background.dart';
import 'package:audio_session/audio_session.dart';
import 'package:path_provider/path_provider.dart';
import 'package:dio/dio.dart';
import '../../data/models/podcast_model.dart';
import 'hive_service.dart';

enum PlaybackFailurePhase { sourceSwitch, playback, completion, control }

class PlaybackError {
  const PlaybackError({
    required this.phase,
    required this.message,
    required this.cause,
    this.stackTrace,
  });

  final PlaybackFailurePhase phase;
  final String message;
  final Object cause;
  final StackTrace? stackTrace;
}

class PlaybackSnapshot {
  const PlaybackSnapshot({
    required this.trackId,
    required this.podcast,
    required this.processingState,
    required this.playing,
    required this.position,
    required this.bufferedPosition,
    required this.duration,
    required this.error,
  });

  factory PlaybackSnapshot.idle() {
    return const PlaybackSnapshot(
      trackId: null,
      podcast: null,
      processingState: ProcessingState.idle,
      playing: false,
      position: Duration.zero,
      bufferedPosition: Duration.zero,
      duration: null,
      error: null,
    );
  }

  final String? trackId;
  final PodcastModel? podcast;
  final ProcessingState processingState;
  final bool playing;
  final Duration position;
  final Duration bufferedPosition;
  final Duration? duration;
  final PlaybackError? error;

  bool get isCompleted => processingState == ProcessingState.completed;
  bool get hasError => error != null;

  PlaybackSnapshot copyWith({
    String? trackId,
    PodcastModel? podcast,
    ProcessingState? processingState,
    bool? playing,
    Duration? position,
    Duration? bufferedPosition,
    Duration? duration,
    Object? error = _notProvided,
  }) {
    return PlaybackSnapshot(
      trackId: trackId ?? this.trackId,
      podcast: podcast ?? this.podcast,
      processingState: processingState ?? this.processingState,
      playing: playing ?? this.playing,
      position: position ?? this.position,
      bufferedPosition: bufferedPosition ?? this.bufferedPosition,
      duration: duration ?? this.duration,
      error: identical(error, _notProvided)
          ? this.error
          : error as PlaybackError?,
    );
  }

  @override
  String toString() {
    return 'PlaybackSnapshot(trackId=$trackId, processingState=$processingState, '
        'playing=$playing, position=$position, buffered=$bufferedPosition, '
        'duration=$duration, error=${error?.phase})';
  }
}

const Object _notProvided = Object();

class _CommittedPlayback {
  const _CommittedPlayback({
    required this.trackId,
    required this.sourceUrl,
    required this.uri,
    required this.mediaItemId,
    required this.title,
    required this.album,
    required this.podcast,
  });

  final String? trackId;
  final String sourceUrl;
  final Uri uri;
  final String mediaItemId;
  final String title;
  final String album;
  final PodcastModel? podcast;
}

class _PlaybackRestorePoint {
  const _PlaybackRestorePoint({
    required this.playback,
    required this.position,
    required this.wasPlaying,
    required this.committedAttempt,
  });

  final _CommittedPlayback playback;
  final Duration position;
  final bool wasPlaying;
  final _CommittedPlaybackAttempt? committedAttempt;
}

class _CommittedPlaybackAttempt {
  _CommittedPlaybackAttempt({
    required this.generation,
    required this.restorePoint,
    required this.trackId,
  });

  final int generation;
  final _PlaybackRestorePoint? restorePoint;
  final String? trackId;
  Object? lateError;
  StackTrace? lateStackTrace;
  bool lateFailureHandled = false;
  bool completionStarted = false;
  Object? completionError;
  StackTrace? completionStackTrace;
}

class _PlaybackRequestSuperseded implements Exception {
  const _PlaybackRequestSuperseded();
}

enum _PlaybackControlKind { pause, resume, seek }

class AudioPlayerService {
  final AudioPlayer _audioPlayer;
  final Dio _dio;
  final HiveService _hiveService;
  final Future<void> Function()? _audioSessionInitializer;
  final Future<bool> Function()? _audioSessionActivator;
  final Future<String?> Function(String url)? _audioCachePathLookup;
  final Future<String> Function(String url)? _audioCacheDownloader;
  AudioPlayer get player => _audioPlayer;

  String? _currentTrackId;
  bool _isSavingPosition = false;
  int _requestGeneration = 0;
  int _committedGeneration = 0;
  _CommittedPlayback? _committedPlayback;
  Duration _committedPosition = Duration.zero;
  bool _committedWasPlaying = false;
  bool _playerMayDifferFromCommitted = false;
  _CommittedPlaybackAttempt? _activeCommittedAttempt;
  final StreamController<int> _generationChanges =
      StreamController<int>.broadcast(sync: true);
  StreamSubscription<PlaybackEvent>? _playbackEventErrorSubscription;
  StreamSubscription<Duration>? _positionSubscription;
  final Set<StreamSubscription<dynamic>> _temporarySubscriptions = {};
  final Set<Timer> _activeTimers = {};
  bool _disposed = false;
  Future<void>? _positionSaveFuture;
  Future<void>? _bookkeepingFuture;
  int? _bookkeepingGeneration;
  final Duration _playbackStartTimeout;
  final ValueNotifier<PlaybackSnapshot> _playbackStateNotifier =
      ValueNotifier<PlaybackSnapshot>(PlaybackSnapshot.idle());
  StreamSubscription<PlayerState>? _committedPlayerStateSubscription;
  Future<void>? _replayInFlight;
  _CommittedPlaybackAttempt? _replayAttempt;
  int? _replayRequestGeneration;
  Future<void>? _controlOperation;
  _PlaybackControlKind? _controlKind;
  _CommittedPlaybackAttempt? _controlAttempt;
  int? _controlGeneration;

  String? get currentTrackId => _currentTrackId;
  PlaybackSnapshot get playbackSnapshot => _playbackStateNotifier.value;
  ValueListenable<PlaybackSnapshot> get playbackState => _playbackStateNotifier;

  /// [playbackStartTimeout] bounds the complete start handshake, including
  /// audio-session activation and waiting for progress.
  ///
  /// just_audio 0.9.46 has no authoritative native "playback started"
  /// acknowledgement. Its `playing` flag and extrapolated position stream may
  /// advance optimistically before native acceptance, so progress is only a
  /// practical start heuristic, not proof of audible output. Delayed play
  /// errors are monitored after commit and trigger rollback where possible.
  AudioPlayerService({
    required Dio dio,
    required HiveService hiveService,
    AudioPlayer? audioPlayer,
    Future<void> Function()? audioSessionInitializer,
    Future<bool> Function()? audioSessionActivator,
    Future<String?> Function(String url)? audioCachePathLookup,
    Future<String> Function(String url)? audioCacheDownloader,
    Duration playbackStartTimeout = const Duration(seconds: 5),
  }) : _dio = dio,
       _hiveService = hiveService,
       _audioPlayer =
           audioPlayer ?? AudioPlayer(handleAudioSessionActivation: false),
       _audioSessionInitializer = audioSessionInitializer,
       _audioSessionActivator = audioSessionActivator,
       _audioCachePathLookup = audioCachePathLookup,
       _audioCacheDownloader = audioCacheDownloader,
       _playbackStartTimeout = playbackStartTimeout {
    if (playbackStartTimeout <= Duration.zero) {
      throw ArgumentError.value(
        playbackStartTimeout,
        'playbackStartTimeout',
        'Playback start timeout must be positive.',
      );
    }
    unawaited(_initAudioSessionSafely());
    _setupPositionListener();
  }

  Future<void> _initAudioSessionSafely() async {
    try {
      await _initAudioSession();
    } catch (error, stackTrace) {
      debugPrint('خطأ في تهيئة جلسة الصوت: $error');
      debugPrintStack(stackTrace: stackTrace);
    }
  }

  Future<void> _initAudioSession() async {
    final initializer = _audioSessionInitializer;
    if (initializer != null) {
      await initializer();
      return;
    }
    final session = await AudioSession.instance;
    if (_disposed) return;
    await session.configure(const AudioSessionConfiguration.music());
  }

  void _setupPositionListener() {
    _positionSubscription = _audioPlayer.positionStream.listen((position) {
      _handlePosition(position);
    });
    _committedPlayerStateSubscription = _audioPlayer.playerStateStream.listen(
      _handlePlayerState,
    );
  }

  void _trackTimer(Timer timer) {
    _activeTimers.add(timer);
  }

  void _releaseTimer(Timer timer) {
    _activeTimers.remove(timer);
    timer.cancel();
  }

  void _trackTemporarySubscription(StreamSubscription<dynamic> subscription) {
    _temporarySubscriptions.add(subscription);
  }

  Future<void> _releaseTemporarySubscription(
    StreamSubscription<dynamic> subscription,
  ) async {
    if (_temporarySubscriptions.remove(subscription)) {
      await _cancelSubscriptionSafely(subscription, 'مؤقت التشغيل');
    }
  }

  Future<void> _cancelSubscriptionSafely(
    StreamSubscription<dynamic> subscription,
    String label,
  ) async {
    try {
      await subscription.cancel();
    } catch (error, stackTrace) {
      debugPrint('تعذر إلغاء اشتراك $label: $error');
      debugPrintStack(stackTrace: stackTrace);
    }
  }

  void _handlePosition(Duration position) {
    if (_disposed) return;
    final trackId = _currentTrackId;
    if (trackId == null || _committedPlayback == null) return;
    if (_requestGeneration != _committedGeneration ||
        _playerMayDifferFromCommitted ||
        _activeCommittedAttempt?.completionStarted == true ||
        _activeCommittedAttempt?.lateFailureHandled == true) {
      return;
    }
    _committedPosition = position;
    _publishSnapshot(
      playbackSnapshot.copyWith(
        position: position,
        bufferedPosition: _audioPlayer.bufferedPosition,
        duration: _audioPlayer.duration,
      ),
    );
    if (!_isSavingPosition) {
      final save = _saveCurrentPosition(
        position.inSeconds,
        trackId,
        _activeCommittedAttempt,
      );
      _positionSaveFuture = save;
      unawaited(
        save.whenComplete(() {
          if (identical(_positionSaveFuture, save)) {
            _positionSaveFuture = null;
          }
        }),
      );
    }
  }

  void _handlePlayerState(PlayerState state) {
    if (_disposed) return;
    final attempt = _activeCommittedAttempt;
    if (attempt == null ||
        _committedPlayback == null ||
        !_isCurrentRequest(_committedGeneration) ||
        _requestGeneration != _committedGeneration ||
        _playerMayDifferFromCommitted ||
        !identical(_activeCommittedAttempt, attempt) ||
        attempt.lateFailureHandled ||
        attempt.completionStarted) {
      return;
    }
    // A queued stream event may belong to the source that was just replaced.
    // Only trust it when it still matches the player's current state.
    if (state != _audioPlayer.playerState) return;
    _publishSnapshot(
      _snapshotForCurrentCommittedSource(
        processingState: state.processingState,
        playing: state.playing,
      ),
    );
    if (state.processingState == ProcessingState.completed) {
      unawaited(_handlePlaybackCompletion(attempt, _committedGeneration));
    }
  }

  void _handleCommittedPlaybackEvent(
    int generation,
    _CommittedPlaybackAttempt attempt,
  ) {
    if (!_isCurrentRequest(generation) ||
        _committedGeneration != generation ||
        _playerMayDifferFromCommitted ||
        !identical(_activeCommittedAttempt, attempt) ||
        attempt.lateFailureHandled ||
        attempt.completionStarted) {
      return;
    }
    _publishSnapshot(
      _snapshotForCurrentCommittedSource(
        bufferedPosition: _audioPlayer.bufferedPosition,
        duration: _audioPlayer.duration,
      ),
    );
  }

  PlaybackSnapshot _snapshotForCurrentCommittedSource({
    ProcessingState? processingState,
    bool? playing,
    Duration? position,
    Duration? bufferedPosition,
    Duration? duration,
    Object? error = _notProvided,
  }) {
    final playback = _committedPlayback;
    return PlaybackSnapshot(
      trackId: _currentTrackId,
      podcast: playback?.podcast,
      processingState:
          processingState ??
          (_playerMayDifferFromCommitted
              ? PlaybackSnapshot.idle().processingState
              : _audioPlayer.processingState),
      playing: playing ?? _audioPlayer.playing,
      position: position ?? _committedPosition,
      bufferedPosition: bufferedPosition ?? _audioPlayer.bufferedPosition,
      duration: duration ?? _audioPlayer.duration,
      error: identical(error, _notProvided)
          ? playbackSnapshot.error
          : error as PlaybackError?,
    );
  }

  void _publishSnapshot(PlaybackSnapshot snapshot) {
    if (_disposed) return;
    _playbackStateNotifier.value = snapshot;
  }

  Future<void> _saveCurrentPosition(
    int seconds,
    String trackId,
    _CommittedPlaybackAttempt? attempt,
  ) async {
    if (_disposed) return;
    if (seconds % 5 != 0) return;

    _isSavingPosition = true;
    try {
      await _hiveService.updateLastPosition(
        trackId,
        seconds,
        writerToken: attempt,
        canWrite: () =>
            !_disposed &&
            (attempt == null || !_hasNewerSameTrackOwner(attempt)),
        shouldKeepWrite: () =>
            attempt == null || !_hasNewerSameTrackOwner(attempt),
      );
    } catch (e) {
      debugPrint('خطأ في حفظ الموضع: $e');
    } finally {
      _isSavingPosition = false;
    }
  }

  /// اسم ملف ثابت ومستقر عبر إصدارات التطبيق (بدل الاعتماد على hashCode)
  String _fileNameForUrl(String url) {
    final digest = md5.convert(utf8.encode(url));
    return '$digest.mp3';
  }

  Future<String?> _getCachedAudioPath(String url) async {
    final String fileName = _fileNameForUrl(url);
    final Directory appDir = await getApplicationDocumentsDirectory();
    final File file = File('${appDir.path}/audio_cache/$fileName');

    if (await file.exists()) {
      return file.path;
    }
    return null;
  }

  Future<String> _cacheAudio(String url) async {
    final String fileName = _fileNameForUrl(url);
    final Directory appDir = await getApplicationDocumentsDirectory();
    final String cacheDir = '${appDir.path}/audio_cache';

    await Directory(cacheDir).create(recursive: true);

    final String filePath = '$cacheDir/$fileName';
    await _dio.download(url, filePath);
    debugPrint('تم تخزين الصوت في: $filePath');

    return filePath;
  }

  Future<void> playAudio(
    String url, {
    String? title,
    String? album,
    String? trackId,
    PodcastModel? podcast,
  }) {
    return _playAudio(
      url,
      title: title,
      album: album,
      trackId: trackId,
      podcast: podcast,
    );
  }

  Future<void> _playAudio(
    String url, {
    String? title,
    String? album,
    String? trackId,
    PodcastModel? podcast,
    Duration? initialPositionOverride,
  }) async {
    if (_disposed) {
      throw StateError('تم إغلاق خدمة الصوت.');
    }
    final wasSettled =
        _requestGeneration == _committedGeneration &&
        !_playerMayDifferFromCommitted;
    if (wasSettled && _committedPlayback != null) {
      _committedPosition = _audioPlayer.position;
      _committedWasPlaying = _audioPlayer.playing;
    }
    final previous = _committedPlayback;
    final completingSameTrack =
        _activeCommittedAttempt?.completionStarted == true &&
        previous?.trackId == trackId;
    final restorePoint = previous == null
        ? null
        : _PlaybackRestorePoint(
            playback: previous,
            position: _committedPosition,
            wasPlaying: _committedWasPlaying,
            committedAttempt: _activeCommittedAttempt,
          );
    final generation = ++_requestGeneration;
    final previousErrorSubscription = _playbackEventErrorSubscription;
    _playbackEventErrorSubscription = null;
    if (previousErrorSubscription != null) {
      unawaited(
        _cancelSubscriptionSafely(
          previousErrorSubscription,
          'أخطاء التشغيل السابقة',
        ),
      );
    }
    _generationChanges.add(generation);

    Uri? resolvedUri;
    var shouldCacheRemote = false;
    try {
      if (url.isEmpty) {
        throw Exception("رابط فارغ.");
      }

      final isLocalFile =
          !url.startsWith('http://') && !url.startsWith('https://');
      final lowerUrl = url.toLowerCase();

      // تحقق من صحة الروابط فقط إذا كانت من الإنترنت
      if (!isLocalFile &&
          (lowerUrl.contains('podcast.apple.com') ||
              lowerUrl.contains('.html'))) {
        throw Exception("رابط غير صالح.");
      }

      final existingRecord = trackId == null
          ? null
          : _hiveService.getEpisode(trackId);
      final fallbackRecord = trackId == null
          ? null
          : PodcastModel(
              trackId: trackId,
              trackName: title ?? '',
              artistName: album ?? '',
              artworkUrl100: '',
              previewUrl: url,
            );
      final sourceRecord = existingRecord ?? podcast ?? fallbackRecord;
      final downloadedPath = sourceRecord?.isDownloaded == true
          ? sourceRecord?.localFilePath
          : null;
      var savedPosition = Duration(
        seconds: existingRecord?.lastPosition ?? podcast?.lastPosition ?? 0,
      );
      if (initialPositionOverride != null) {
        savedPosition = initialPositionOverride;
      } else if (completingSameTrack) {
        savedPosition = _committedPosition;
      }

      if (isLocalFile) {
        // إذا كان الرابط هو مسار لملف محلي
        final file = File(url);
        if (!await file.exists()) {
          throw Exception("الملف المحلي غير موجود.");
        }
        resolvedUri = Uri.file(url);
        debugPrint('التشغيل من مسار محلي مباشر');
      } else if (downloadedPath != null &&
          await File(downloadedPath).exists()) {
        // إذا كانت الحلقة محملة مسبقاً عبر ميزة التحميل
        resolvedUri = Uri.file(downloadedPath);
        debugPrint('التشغيل من ملف محمَّل دائم (بدون إنترنت)');
      } else {
        // إذا كان رابط إنترنت، نتحقق من الكاش المؤقت أولاً
        final cachedPath = await (_audioCachePathLookup ?? _getCachedAudioPath)(
          url,
        );

        if (cachedPath != null) {
          resolvedUri = Uri.file(cachedPath);
          debugPrint('التشغيل من الكاش المؤقت');
        } else {
          resolvedUri = Uri.parse(url);
          shouldCacheRemote = true;
          debugPrint('التشغيل من الإنترنت');
        }
      }
      _ensureCurrentRequest(generation);

      final committed = _CommittedPlayback(
        trackId: trackId,
        sourceUrl: url,
        uri: resolvedUri,
        mediaItemId: trackId ?? url.hashCode.toString(),
        title: title ?? "جاري التشغيل",
        album: album ?? "Moqran",
        podcast: podcast ?? existingRecord ?? fallbackRecord,
      );
      final attempt = _CommittedPlaybackAttempt(
        generation: generation,
        restorePoint: restorePoint,
        trackId: trackId,
      );

      // From this point on the shared player may temporarily differ from the
      // last committed source. Nothing is published until loading succeeds.
      _playerMayDifferFromCommitted = true;
      await _audioPlayer.setAudioSource(
        _audioSourceFor(committed),
        initialPosition: savedPosition > Duration.zero ? savedPosition : null,
      );
      _ensureCurrentRequest(generation);

      if (trackId != null && savedPosition > Duration.zero) {
        debugPrint('استئناف من ${savedPosition.inSeconds} ثانية');
      }

      await _startPlayback(
        generation: generation,
        startPosition: savedPosition,
        attempt: attempt,
      );
      _ensureCurrentRequest(generation);

      // Commit only after the latest request loaded and started its source.
      _currentTrackId = trackId;
      _committedPlayback = committed;
      _committedPosition = _audioPlayer.position;
      _committedWasPlaying = _audioPlayer.playing;
      _committedGeneration = generation;
      _playerMayDifferFromCommitted = false;
      _activeCommittedAttempt = attempt;
      if (_replayRequestGeneration == generation) {
        _replayAttempt = attempt;
      }
      _publishSnapshot(_snapshotForCurrentCommittedSource(error: null));
      if (_disposed) return;
      final bookkeeping = _recordSuccessfulStart(
        attempt: attempt,
        generation: generation,
        trackId: trackId,
        podcast: podcast,
        title: title,
        album: album,
        url: url,
        shouldCacheRemote: shouldCacheRemote,
        lastPositionOverride: completingSameTrack ? 0 : null,
      );
      _bookkeepingFuture = bookkeeping;
      _bookkeepingGeneration = generation;
      final playbackSubscription = _audioPlayer.playbackEventStream.listen(
        (_) => _handleCommittedPlaybackEvent(generation, attempt),
        onError: (Object error, StackTrace stackTrace) {
          _reportLatePlaybackError(attempt, error, stackTrace);
        },
      );
      if (_disposed) {
        unawaited(
          _cancelSubscriptionSafely(playbackSubscription, 'أحداث التشغيل'),
        );
        return;
      }
      _playbackEventErrorSubscription = playbackSubscription;
      _maybeHandleLatePlaybackFailure(attempt);
      if (_audioPlayer.processingState == ProcessingState.completed &&
          identical(_activeCommittedAttempt, attempt) &&
          !attempt.lateFailureHandled &&
          !attempt.completionStarted) {
        // An extremely short source can complete while the startup handshake
        // still owns the state listener. The committed listener is installed
        // now, so explicitly hand off that already-observed state.
        unawaited(_handlePlaybackCompletion(attempt, generation));
      }
      await bookkeeping;
    } on _PlaybackRequestSuperseded {
      // A newer request owns the player. Obsolete callers complete silently.
      return;
    } catch (error) {
      if (!_isCurrentRequest(generation)) return;
      if (restorePoint != null && _playerMayDifferFromCommitted) {
        await _restorePreviousPlayback(restorePoint, generation);
      } else if (_playerMayDifferFromCommitted) {
        await _clearFailedFirstStart(generation);
      } else if (!_playerMayDifferFromCommitted) {
        _resettleCommittedState(generation);
      }
      if (!_isCurrentRequest(generation)) return;
      debugPrint("خطأ في playAudio: $error");
      final restoredCompleted =
          !_playerMayDifferFromCommitted &&
          restorePoint?.committedAttempt?.completionStarted == true &&
          identical(_activeCommittedAttempt, restorePoint?.committedAttempt);
      _publishSnapshot(
        _snapshotForCurrentCommittedSource(
          processingState: restoredCompleted ? ProcessingState.completed : null,
          playing: restoredCompleted ? false : null,
          position: restoredCompleted ? Duration.zero : null,
          error: PlaybackError(
            phase: PlaybackFailurePhase.sourceSwitch,
            message: 'تعذر تبديل حلقة التشغيل.',
            cause: error,
          ),
        ),
      );
      final activeAttempt = _activeCommittedAttempt;
      if (_committedGeneration == generation &&
          _audioPlayer.processingState == ProcessingState.completed &&
          activeAttempt != null &&
          !activeAttempt.lateFailureHandled &&
          !activeAttempt.completionStarted) {
        unawaited(_handlePlaybackCompletion(activeAttempt, generation));
      }
      if (_replayRequestGeneration == generation) {
        _replayAttempt = null;
      }
      throw Exception(error.toString());
    }
  }

  Future<void> _recordSuccessfulStart({
    required _CommittedPlaybackAttempt attempt,
    required int generation,
    required String? trackId,
    required PodcastModel? podcast,
    required String? title,
    required String? album,
    required String url,
    required bool shouldCacheRemote,
    int? lastPositionOverride,
  }) async {
    if (_disposed) return;
    final historyRecord =
        podcast ??
        (trackId == null
            ? null
            : PodcastModel(
                trackId: trackId,
                trackName: title ?? '',
                artistName: album ?? '',
                artworkUrl100: '',
                previewUrl: url,
              ));
    if (trackId != null && historyRecord != null) {
      final normalizedHistoryRecord = historyRecord.trackId == trackId
          ? historyRecord
          : historyRecord.copyWith(trackId: trackId);
      try {
        await _hiveService.recordPlaybackHistory(
          normalizedHistoryRecord,
          ownerToken: attempt,
          lastPositionOverride: lastPositionOverride,
          canWrite: () => _canWriteAttemptHistory(attempt),
        );
      } catch (error) {
        debugPrint('خطأ في حفظ سجل التشغيل: $error');
      }
    }

    if (!shouldCacheRemote || !_isCurrentRequest(generation)) return;
    (_audioCacheDownloader ?? _cacheAudio)(url)
        .then((path) async {
          if (trackId != null) {
            await _hiveService.updateCachedAudioPath(
              trackId,
              path,
              playbackOwnerToken: attempt,
              canWrite: () => _canWriteCacheMetadata(attempt),
            );
          }
        })
        .catchError((e) {
          debugPrint("خطأ في التخزين المؤقت: $e");
          return null;
        });
  }

  bool _hasNewerSameTrackOwner(_CommittedPlaybackAttempt attempt) {
    final active = _activeCommittedAttempt;
    return active != null &&
        !identical(active, attempt) &&
        active.generation > attempt.generation &&
        active.trackId == attempt.trackId;
  }

  bool _canWriteAttemptHistory(_CommittedPlaybackAttempt attempt) {
    return !_disposed &&
        !attempt.lateFailureHandled &&
        !_hasNewerSameTrackOwner(attempt);
  }

  bool _canWriteCacheMetadata(_CommittedPlaybackAttempt attempt) {
    return _canWriteAttemptHistory(attempt) && !attempt.completionStarted;
  }

  AudioSource _audioSourceFor(_CommittedPlayback playback) {
    return AudioSource.uri(
      playback.uri,
      tag: MediaItem(
        id: playback.mediaItemId,
        album: playback.album,
        title: playback.title,
      ),
    );
  }

  Future<void> _startPlayback({
    required int generation,
    required Duration startPosition,
    _CommittedPlaybackAttempt? attempt,
    void Function(Object error, StackTrace stackTrace)? onLateError,
    bool Function()? isStillExpected,
  }) async {
    void ensureExpectedOwner() {
      _ensureCurrentRequest(generation);
      if (isStillExpected != null && !isStillExpected()) {
        throw const _PlaybackRequestSuperseded();
      }
    }

    ensureExpectedOwner();
    final confirmation = Completer<void>();
    final aborted = Completer<Never>();

    void confirmStarted() {
      if (!confirmation.isCompleted) confirmation.complete();
    }

    void rejectStart(Object error, [StackTrace? stackTrace]) {
      if (!confirmation.isCompleted) {
        confirmation.completeError(error, stackTrace);
      }
    }

    unawaited(
      confirmation.future.then<void>(
        (_) {},
        onError: (Object error, StackTrace stackTrace) {
          if (!aborted.isCompleted) {
            aborted.completeError(error, stackTrace);
          }
        },
      ),
    );
    final timeoutTimer = Timer(_playbackStartTimeout, () {
      rejectStart(
        TimeoutException(
          'Timed out waiting for playback to start.',
          _playbackStartTimeout,
        ),
      );
    });
    _trackTimer(timeoutTimer);
    final generationSubscription = _generationChanges.stream.listen((value) {
      if (value != generation) {
        rejectStart(const _PlaybackRequestSuperseded());
      }
    });
    _trackTemporarySubscription(generationSubscription);
    final subscriptions = <StreamSubscription<dynamic>>[generationSubscription];
    try {
      final activated = await Future.any<bool>([
        _activateAudioSession(),
        aborted.future,
      ]);
      ensureExpectedOwner();
      if (!activated) {
        throw Exception('تعذر تنشيط جلسة الصوت.');
      }
      ensureExpectedOwner();
      final playback = _audioPlayer.play();
      final positionSubscription = _audioPlayer.positionStream.listen((
        position,
      ) {
        if (!_isCurrentRequest(generation)) {
          rejectStart(const _PlaybackRequestSuperseded());
        } else if (position > startPosition) {
          confirmStarted();
        }
      }, onError: rejectStart);
      subscriptions.add(positionSubscription);
      _trackTemporarySubscription(positionSubscription);
      final stateSubscription = _audioPlayer.playerStateStream.listen((state) {
        if (!_isCurrentRequest(generation)) {
          rejectStart(const _PlaybackRequestSuperseded());
        } else if (state.processingState == ProcessingState.completed &&
            state.playing) {
          confirmStarted();
        } else if (!state.playing) {
          rejectStart(Exception('توقف التشغيل قبل بدء الصوت.'));
        }
      }, onError: rejectStart);
      subscriptions.add(stateSubscription);
      _trackTemporarySubscription(stateSubscription);
      unawaited(
        playback.then<void>(
          (_) {},
          onError: (Object error, StackTrace stackTrace) {
            debugPrint('خطأ أثناء التشغيل: $error');
            if (!confirmation.isCompleted) {
              rejectStart(error, stackTrace);
            } else if (attempt != null) {
              _reportLatePlaybackError(attempt, error, stackTrace);
            } else {
              onLateError?.call(error, stackTrace);
            }
          },
        ),
      );

      await confirmation.future;
      ensureExpectedOwner();
    } finally {
      _releaseTimer(timeoutTimer);
      for (final subscription in subscriptions) {
        await _releaseTemporarySubscription(subscription);
      }
    }
  }

  Future<bool> _activateAudioSession() async {
    final activator = _audioSessionActivator;
    if (activator != null) return activator();
    final session = await AudioSession.instance;
    if (_disposed) return false;
    return session.setActive(true);
  }

  void _resettleCommittedState(int generation) {
    _committedGeneration = generation;
    if (_committedPlayback != null) {
      _committedPosition = _audioPlayer.position;
      _committedWasPlaying = _audioPlayer.playing;
    }
  }

  Future<bool> _restorePreviousPlayback(
    _PlaybackRestorePoint restorePoint,
    int generation,
  ) async {
    if (!_isCurrentRequest(generation)) return false;
    final previous = restorePoint.playback;
    try {
      await _audioPlayer.setAudioSource(
        _audioSourceFor(previous),
        initialPosition: restorePoint.position > Duration.zero
            ? restorePoint.position
            : null,
      );
      if (!_isCurrentRequest(generation)) return false;

      if (restorePoint.wasPlaying) {
        await _startPlayback(
          generation: generation,
          startPosition: restorePoint.position,
        );
        if (!_isCurrentRequest(generation)) return false;
      } else if (_audioPlayer.playing) {
        await _audioPlayer.pause();
        if (!_isCurrentRequest(generation)) return false;
      }

      _currentTrackId = previous.trackId;
      _committedPlayback = previous;
      _committedPosition = restorePoint.position;
      _committedWasPlaying = restorePoint.wasPlaying;
      _committedGeneration = generation;
      _playerMayDifferFromCommitted = false;
      _activeCommittedAttempt = restorePoint.committedAttempt;
      final restoredCompleted =
          restorePoint.committedAttempt?.completionStarted == true;
      _publishSnapshot(
        _snapshotForCurrentCommittedSource(
          processingState: restoredCompleted ? ProcessingState.completed : null,
          playing: restoredCompleted ? false : null,
          position: restoredCompleted ? Duration.zero : null,
          error: playbackSnapshot.error,
        ),
      );
      final restoredAttempt = restorePoint.committedAttempt;
      if (_audioPlayer.processingState == ProcessingState.completed &&
          restoredAttempt != null &&
          identical(_activeCommittedAttempt, restoredAttempt) &&
          !restoredAttempt.lateFailureHandled &&
          !restoredAttempt.completionStarted) {
        unawaited(_handlePlaybackCompletion(restoredAttempt, generation));
      }
      debugPrint('تمت استعادة التشغيل السابق بعد فشل التبديل.');
      return true;
    } catch (error) {
      debugPrint('تعذرت استعادة التشغيل السابق: $error');
      return false;
    }
  }

  Future<void> _clearFailedFirstStart(int generation) async {
    try {
      await _audioPlayer.pause();
    } catch (error) {
      debugPrint('تعذر إيقاف المصدر الفاشل مؤقتاً: $error');
    }
    if (!_isCurrentRequest(generation)) return;
    _currentTrackId = null;
    _committedPlayback = null;
    _committedPosition = Duration.zero;
    _committedWasPlaying = false;
    _committedGeneration = generation;
    _playerMayDifferFromCommitted = false;
    _activeCommittedAttempt = null;
    _publishSnapshot(
      PlaybackSnapshot.idle().copyWith(error: playbackSnapshot.error),
    );
  }

  void _reportLatePlaybackError(
    _CommittedPlaybackAttempt attempt,
    Object error,
    StackTrace stackTrace,
  ) {
    if (_disposed) return;
    if (attempt.lateError == null) {
      attempt.lateError = error;
      attempt.lateStackTrace = stackTrace;
      debugPrint('خطأ متأخر في التشغيل: $error');
    }
    _maybeHandleLatePlaybackFailure(attempt);
  }

  void _maybeHandleLatePlaybackFailure(_CommittedPlaybackAttempt attempt) {
    if (attempt.lateError == null || attempt.lateFailureHandled) return;
    if (attempt.completionStarted) return;
    if (!_isCurrentRequest(attempt.generation) ||
        _committedGeneration != attempt.generation ||
        !identical(_activeCommittedAttempt, attempt)) {
      return;
    }
    attempt.lateFailureHandled = true;
    // Publish the previous committed state immediately so a request arriving
    // during asynchronous recovery can never inherit the failed track as its
    // rollback baseline.
    final previous = attempt.restorePoint;
    _activeCommittedAttempt = previous?.committedAttempt;
    _currentTrackId = previous?.playback.trackId;
    _committedPlayback = previous?.playback;
    _committedPosition = previous?.position ?? Duration.zero;
    _committedWasPlaying = previous?.wasPlaying ?? false;
    _committedGeneration = attempt.generation;
    _playerMayDifferFromCommitted = true;
    _publishSnapshot(
      PlaybackSnapshot(
        trackId: previous?.playback.trackId,
        podcast: previous?.playback.podcast,
        processingState: previous == null
            ? ProcessingState.idle
            : ProcessingState.ready,
        playing: previous?.wasPlaying ?? false,
        position: previous?.position ?? Duration.zero,
        bufferedPosition: Duration.zero,
        duration: null,
        error: PlaybackError(
          phase: PlaybackFailurePhase.playback,
          message: 'فشل تشغيل الحلقة الجديدة وتمت استعادة الحلقة السابقة.',
          cause: attempt.lateError!,
          stackTrace: attempt.lateStackTrace,
        ),
      ),
    );
    unawaited(_recoverFromLatePlaybackFailure(attempt));
  }

  Future<void> _recoverFromLatePlaybackFailure(
    _CommittedPlaybackAttempt attempt,
  ) async {
    if (_disposed) return;
    final generation = attempt.generation;
    if (_bookkeepingGeneration == generation) {
      final bookkeeping = _bookkeepingFuture;
      if (bookkeeping != null) {
        try {
          await bookkeeping;
        } catch (error) {
          debugPrint('خطأ في إكمال تسجيل التشغيل: $error');
        }
      }
    }
    final positionSave = _positionSaveFuture;
    if (positionSave != null) {
      await positionSave;
    }
    final previous = attempt.restorePoint;
    var stillOwnsCurrentAttempt =
        _isCurrentRequest(generation) &&
        _committedGeneration == generation &&
        _playerMayDifferFromCommitted;
    var restored = false;
    if (stillOwnsCurrentAttempt) {
      final errorSubscription = _playbackEventErrorSubscription;
      _playbackEventErrorSubscription = null;
      if (errorSubscription != null) {
        await _cancelSubscriptionSafely(errorSubscription, 'أخطاء التشغيل');
      }
      if (previous != null) {
        restored = await _restorePreviousPlayback(previous, generation);
        stillOwnsCurrentAttempt =
            _isCurrentRequest(generation) &&
            _committedGeneration == generation &&
            !_playerMayDifferFromCommitted;
      } else {
        await _clearFailedFirstStart(generation);
        stillOwnsCurrentAttempt =
            _isCurrentRequest(generation) && _committedGeneration == generation;
      }
    }

    final restoredSameTrack =
        restored &&
        _isCurrentRequest(generation) &&
        _committedGeneration == generation &&
        identical(_activeCommittedAttempt, previous?.committedAttempt) &&
        previous?.playback.trackId == attempt.trackId;
    await _cleanupFailedAttemptHistory(
      attempt,
      restoredSameTrack: restoredSameTrack,
    );
    debugPrint('تمت معالجة خطأ التشغيل المتأخر للطلب $generation.');
  }

  Future<void> _cleanupFailedAttemptHistory(
    _CommittedPlaybackAttempt attempt, {
    required bool restoredSameTrack,
  }) async {
    final failedTrackId = attempt.trackId;
    if (failedTrackId == null) return;
    try {
      await _hiveService.rollbackPlaybackHistory(
        failedTrackId,
        ownerToken: attempt,
        restoreOwnerToken: restoredSameTrack ? _activeCommittedAttempt : null,
        canWrite: () => !_disposed && !_hasNewerSameTrackOwner(attempt),
      );
    } catch (error) {
      debugPrint('تعذر التراجع عن سجل التشغيل الفاشل: $error');
    }
  }

  Future<void> _handlePlaybackCompletion(
    _CommittedPlaybackAttempt attempt,
    int generation,
  ) async {
    if (_disposed) return;
    if (attempt.completionStarted) return;
    attempt.completionStarted = true;
    final trackId = _currentTrackId;
    final playback = _committedPlayback;
    _committedPosition = Duration.zero;
    _committedWasPlaying = false;
    _playerMayDifferFromCommitted = true;
    final priorError = playbackSnapshot.error;
    _publishSnapshot(
      PlaybackSnapshot(
        trackId: trackId,
        podcast: playback?.podcast,
        processingState: ProcessingState.completed,
        playing: false,
        position: Duration.zero,
        bufferedPosition: _audioPlayer.bufferedPosition,
        duration: _audioPlayer.duration,
        error: priorError,
      ),
    );
    final zeroPersistence = _persistCompletedPosition(attempt, trackId);
    // Do not call back into the player synchronously from its state stream.
    await Future<void>.microtask(() {});
    if (!_isCurrentRequest(generation) ||
        _committedGeneration != generation ||
        !identical(_activeCommittedAttempt, attempt)) {
      // A newer request owns the player. Only the old track's fenced zero
      // persistence may continue.
      await zeroPersistence;
      return;
    }
    final failures = <PlaybackError>[];
    var pauseFailed = false;
    var seekSucceeded = false;
    try {
      await _audioPlayer.pause();
    } catch (error, stackTrace) {
      pauseFailed = true;
      failures.add(
        PlaybackError(
          phase: PlaybackFailurePhase.completion,
          message: 'تعذر إيقاف التشغيل بعد انتهاء الحلقة.',
          cause: error,
          stackTrace: stackTrace,
        ),
      );
    }

    final stillOwnsPlayer =
        _isCurrentRequest(generation) &&
        _committedGeneration == generation &&
        identical(_activeCommittedAttempt, attempt);
    if (stillOwnsPlayer) {
      try {
        await _audioPlayer.seek(Duration.zero);
        seekSucceeded = true;
      } catch (error, stackTrace) {
        failures.add(
          PlaybackError(
            phase: PlaybackFailurePhase.completion,
            message: 'تعذر إعادة موضع التشغيل إلى الصفر بعد انتهاء الحلقة.',
            cause: error,
            stackTrace: stackTrace,
          ),
        );
      }
    }

    final persistenceFailure = await zeroPersistence;
    if (persistenceFailure != null) failures.add(persistenceFailure);
    if (!_isCurrentRequest(generation) ||
        _committedGeneration != generation ||
        !identical(_activeCommittedAttempt, attempt)) {
      // A newer committed attempt owns publication. The old track's zero write
      // was still fenced by its per-track lock above.
      return;
    }

    final playerCoherent = !pauseFailed && seekSucceeded;
    _playerMayDifferFromCommitted = !playerCoherent;
    _committedPosition = seekSucceeded ? Duration.zero : _audioPlayer.position;
    _committedWasPlaying = false;
    if (failures.isNotEmpty) {
      attempt.completionError = failures.first.cause;
      attempt.completionStackTrace = failures.first.stackTrace;
    }
    _publishSnapshot(
      PlaybackSnapshot(
        trackId: trackId,
        podcast: playback?.podcast,
        processingState: ProcessingState.completed,
        playing: _audioPlayer.playing,
        position: seekSucceeded ? Duration.zero : _audioPlayer.position,
        bufferedPosition: _audioPlayer.bufferedPosition,
        duration: _audioPlayer.duration,
        error: failures.isEmpty ? priorError : failures.first,
      ),
    );
  }

  Future<PlaybackError?> _persistCompletedPosition(
    _CommittedPlaybackAttempt attempt,
    String? trackId,
  ) async {
    if (trackId == null) return null;
    try {
      await _hiveService.updateLastPosition(
        trackId,
        0,
        writerToken: attempt,
        canWrite: () => !_disposed && !_hasNewerSameTrackOwner(attempt),
      );
      return null;
    } catch (error, stackTrace) {
      return PlaybackError(
        phase: PlaybackFailurePhase.completion,
        message: 'تعذر حفظ بداية الحلقة بعد انتهائها.',
        cause: error,
        stackTrace: stackTrace,
      );
    }
  }

  /// Replays only the track whose committed playback is currently completed.
  ///
  /// Concurrent calls share one operation. Replay uses the normal transactional
  /// start path with an explicit zero starting position, so startup failures
  /// restore the completed track at the beginning and never auto-restart it.
  Future<void> replayCompletedTrack() {
    if (_disposed) {
      throw StateError('تم إغلاق خدمة الصوت.');
    }
    if (_controlOperation != null) {
      throw StateError('هناك عملية تحكم قيد التنفيذ.');
    }
    final completedAttempt = _activeCommittedAttempt;
    final inFlight = _replayInFlight;
    final replayGeneration = _replayRequestGeneration;
    final replayAttempt = _replayAttempt;
    if (inFlight != null &&
        replayGeneration != null &&
        _isCurrentRequest(replayGeneration) &&
        replayAttempt != null &&
        !replayAttempt.lateFailureHandled &&
        identical(_activeCommittedAttempt, replayAttempt)) {
      return inFlight;
    }
    final replayFuture = _replayCompletedTrack();
    _replayRequestGeneration = _requestGeneration;
    late final Future<void> operation;
    operation = replayFuture.whenComplete(() {
      if (identical(_replayInFlight, operation)) {
        _replayInFlight = null;
        _replayAttempt = null;
        _replayRequestGeneration = null;
      }
    });
    _replayInFlight = operation;
    _replayAttempt = completedAttempt;
    return operation;
  }

  Future<void> _replayCompletedTrack() async {
    final attempt = _activeCommittedAttempt;
    final playback = _committedPlayback;
    if (attempt == null ||
        playback == null ||
        !attempt.completionStarted ||
        !playbackSnapshot.isCompleted ||
        _requestGeneration != _committedGeneration ||
        !_isCurrentRequest(_committedGeneration)) {
      throw StateError('لا توجد حلقة منتهية جاهزة لإعادة تشغيلها.');
    }
    await _playAudio(
      playback.sourceUrl,
      title: playback.title,
      album: playback.album,
      trackId: playback.trackId,
      podcast: playback.podcast,
      initialPositionOverride: Duration.zero,
    );
  }

  bool _isCurrentRequest(int generation) =>
      !_disposed && generation == _requestGeneration;

  void _ensureCurrentRequest(int generation) {
    if (!_isCurrentRequest(generation)) {
      throw const _PlaybackRequestSuperseded();
    }
  }

  Future<void> savePositionNow() {
    return _savePositionNow();
  }

  Future<void> _savePositionNow({bool allowAfterDisposal = false}) async {
    if (_disposed && !allowAfterDisposal) return;
    if (_activeCommittedAttempt?.completionStarted == true) return;
    final trackId = _currentTrackId;
    if (trackId == null) return;
    final attempt = _activeCommittedAttempt;
    try {
      final position =
          (_requestGeneration == _committedGeneration &&
                      !_playerMayDifferFromCommitted
                  ? _audioPlayer.position
                  : _committedPosition)
              .inSeconds;
      await _hiveService.updateLastPosition(
        trackId,
        position,
        writerToken: attempt,
        canWrite: () =>
            !(_disposed && !allowAfterDisposal) &&
            (attempt == null || !_hasNewerSameTrackOwner(attempt)),
        shouldKeepWrite: () =>
            attempt == null || !_hasNewerSameTrackOwner(attempt),
      );
      debugPrint('حفظ فوري: $position ثانية');
    } catch (e) {
      debugPrint('خطأ: $e');
    }
  }

  Future<void> stopAudio() async {
    if (_disposed) {
      throw StateError('تم إغلاق خدمة الصوت.');
    }
    await savePositionNow();
    if (_disposed) return;
    try {
      await _audioPlayer.stop();
    } catch (error) {
      if (_disposed) return;
      rethrow;
    }
  }

  Future<void> pauseAudio() {
    return _runControl(_PlaybackControlKind.pause, _pauseCommittedPlayback);
  }

  Future<void> resumeCurrentPlayback() {
    return _runControl(_PlaybackControlKind.resume, _resumeCommittedPlayback);
  }

  Future<void> seekCurrentPlayback(Duration position) {
    return _runControl(
      _PlaybackControlKind.seek,
      (attempt, generation) =>
          _seekCommittedPlayback(attempt, generation, position),
    );
  }

  _CommittedPlaybackAttempt? _liveControlAttempt() {
    final attempt = _activeCommittedAttempt;
    if (attempt == null ||
        _committedPlayback == null ||
        _requestGeneration != _committedGeneration ||
        !_isCurrentRequest(_committedGeneration) ||
        _playerMayDifferFromCommitted ||
        attempt.lateFailureHandled ||
        attempt.completionStarted) {
      return null;
    }
    return attempt;
  }

  bool _isControlOwner(_CommittedPlaybackAttempt attempt, int generation) {
    return _isCurrentRequest(generation) &&
        _committedGeneration == generation &&
        identical(_activeCommittedAttempt, attempt) &&
        !attempt.lateFailureHandled &&
        !attempt.completionStarted &&
        !_playerMayDifferFromCommitted;
  }

  Future<void> _runControl(
    _PlaybackControlKind kind,
    Future<void> Function(_CommittedPlaybackAttempt attempt, int generation)
    action,
  ) {
    final attempt = _liveControlAttempt();
    if (attempt == null) {
      throw StateError('لا يوجد تشغيل مستقر يمكن التحكم به الآن.');
    }
    final generation = _committedGeneration;
    final inFlight = _controlOperation;
    if (inFlight != null) {
      if (_controlKind == kind &&
          identical(_controlAttempt, attempt) &&
          _controlGeneration == generation &&
          _isCurrentRequest(generation)) {
        return inFlight;
      }
      throw StateError('هناك عملية تحكم أخرى قيد التنفيذ.');
    }
    if (_replayInFlight != null) {
      throw StateError('هناك عملية إعادة تشغيل قيد التنفيذ.');
    }

    final completer = Completer<void>();
    final operation = completer.future;
    _controlOperation = operation;
    _controlKind = kind;
    _controlAttempt = attempt;
    _controlGeneration = generation;
    unawaited(_executeControl(action, attempt, generation, completer));
    return operation;
  }

  Future<void> _executeControl(
    Future<void> Function(_CommittedPlaybackAttempt attempt, int generation)
    action,
    _CommittedPlaybackAttempt attempt,
    int generation,
    Completer<void> completer,
  ) async {
    try {
      await action(attempt, generation);
      completer.complete();
    } catch (error, stackTrace) {
      if (_disposed) {
        completer.complete();
      } else {
        completer.completeError(error, stackTrace);
      }
    } finally {
      if (identical(_controlOperation, completer.future)) {
        _controlOperation = null;
        _controlKind = null;
        _controlAttempt = null;
        _controlGeneration = null;
      }
    }
  }

  void _reportControlFailure(
    _CommittedPlaybackAttempt attempt,
    int generation,
    String message,
    Object error,
    StackTrace stackTrace,
  ) {
    if (!_isControlOwner(attempt, generation)) return;
    _publishSnapshot(
      _snapshotForCurrentCommittedSource(
        error: PlaybackError(
          phase: PlaybackFailurePhase.control,
          message: message,
          cause: error,
          stackTrace: stackTrace,
        ),
      ),
    );
  }

  Future<void> _pauseCommittedPlayback(
    _CommittedPlaybackAttempt attempt,
    int generation,
  ) async {
    if (!_isControlOwner(attempt, generation) ||
        !_audioPlayer.playing ||
        (_audioPlayer.processingState != ProcessingState.ready &&
            _audioPlayer.processingState != ProcessingState.buffering)) {
      throw StateError('لا يمكن إيقاف التشغيل في هذه الحالة.');
    }
    final priorError = playbackSnapshot.error;
    try {
      await _audioPlayer.pause();
    } catch (error, stackTrace) {
      if (_disposed) return;
      _reportControlFailure(
        attempt,
        generation,
        'تعذر إيقاف التشغيل مؤقتًا.',
        error,
        stackTrace,
      );
      Error.throwWithStackTrace(error, stackTrace);
    }
    if (!_isControlOwner(attempt, generation)) return;
    _committedPosition = _audioPlayer.position;
    _committedWasPlaying = false;
    final currentError = playbackSnapshot.error;
    final nextError =
        identical(currentError, priorError) &&
            currentError?.phase == PlaybackFailurePhase.control
        ? null
        : currentError;
    _publishSnapshot(
      _snapshotForCurrentCommittedSource(
        playing: false,
        position: _committedPosition,
        error: nextError,
      ),
    );
    await savePositionNow();
  }

  Future<void> _resumeCommittedPlayback(
    _CommittedPlaybackAttempt attempt,
    int generation,
  ) async {
    if (!_isControlOwner(attempt, generation) ||
        _audioPlayer.playing ||
        (_audioPlayer.processingState != ProcessingState.ready &&
            _audioPlayer.processingState != ProcessingState.buffering)) {
      throw StateError('لا يمكن متابعة التشغيل في هذه الحالة.');
    }
    final startPosition = _audioPlayer.position;
    _committedPosition = startPosition;
    final priorError = playbackSnapshot.error;
    try {
      await _startPlayback(
        generation: generation,
        startPosition: startPosition,
        isStillExpected: () => _isControlOwner(attempt, generation),
        onLateError: (error, stackTrace) {
          _reportControlFailure(
            attempt,
            generation,
            'تعذر استمرار التشغيل.',
            error,
            stackTrace,
          );
        },
      );
    } on _PlaybackRequestSuperseded {
      return;
    } catch (error, stackTrace) {
      if (_disposed) return;
      _reportControlFailure(
        attempt,
        generation,
        'تعذر متابعة التشغيل.',
        error,
        stackTrace,
      );
      Error.throwWithStackTrace(error, stackTrace);
    }
    if (!_isControlOwner(attempt, generation)) return;
    _committedPosition = _audioPlayer.position;
    _committedWasPlaying = _audioPlayer.playing;
    final currentError = playbackSnapshot.error;
    final nextError =
        identical(currentError, priorError) &&
            currentError?.phase == PlaybackFailurePhase.control
        ? null
        : currentError;
    _publishSnapshot(
      _snapshotForCurrentCommittedSource(
        playing: _committedWasPlaying,
        position: _committedPosition,
        error: nextError,
      ),
    );
  }

  Future<void> _seekCommittedPlayback(
    _CommittedPlaybackAttempt attempt,
    int generation,
    Duration requested,
  ) async {
    if (!_isControlOwner(attempt, generation) ||
        _audioPlayer.processingState != ProcessingState.ready) {
      throw StateError('لا يمكن تغيير موضع التشغيل في هذه الحالة.');
    }
    var target = requested < Duration.zero ? Duration.zero : requested;
    final duration = _audioPlayer.duration;
    if (duration != null && target > duration) target = duration;
    final priorError = playbackSnapshot.error;
    try {
      await _audioPlayer.seek(target);
    } catch (error, stackTrace) {
      if (_disposed) return;
      _reportControlFailure(
        attempt,
        generation,
        'تعذر تغيير موضع التشغيل.',
        error,
        stackTrace,
      );
      Error.throwWithStackTrace(error, stackTrace);
    }
    if (!_isControlOwner(attempt, generation)) return;
    _committedPosition = _audioPlayer.position;
    _committedWasPlaying = _audioPlayer.playing;
    final currentError = playbackSnapshot.error;
    final nextError =
        identical(currentError, priorError) &&
            currentError?.phase == PlaybackFailurePhase.control
        ? null
        : currentError;
    _publishSnapshot(
      _snapshotForCurrentCommittedSource(
        position: _committedPosition,
        playing: _committedWasPlaying,
        error: nextError,
      ),
    );
  }

  void dispose() {
    if (_disposed) return;
    // Start the final save before marking disposed so it captures the current
    // committed position without reading the player after disposal begins.
    unawaited(_savePositionNow(allowAfterDisposal: true));
    _disposed = true;
    _requestGeneration++;
    if (!_generationChanges.isClosed) {
      _generationChanges.add(_requestGeneration);
    }

    final positionSubscription = _positionSubscription;
    _positionSubscription = null;
    if (positionSubscription != null) {
      unawaited(
        _cancelSubscriptionSafely(positionSubscription, 'تحديث الموضع'),
      );
    }
    final stateSubscription = _committedPlayerStateSubscription;
    _committedPlayerStateSubscription = null;
    if (stateSubscription != null) {
      unawaited(_cancelSubscriptionSafely(stateSubscription, 'حالة المشغل'));
    }
    final playbackEventSubscription = _playbackEventErrorSubscription;
    _playbackEventErrorSubscription = null;
    if (playbackEventSubscription != null) {
      unawaited(
        _cancelSubscriptionSafely(playbackEventSubscription, 'أحداث التشغيل'),
      );
    }
    for (final subscription in List.of(_temporarySubscriptions)) {
      _temporarySubscriptions.remove(subscription);
      unawaited(_cancelSubscriptionSafely(subscription, 'مؤقت التشغيل'));
    }
    for (final timer in List.of(_activeTimers)) {
      _activeTimers.remove(timer);
      timer.cancel();
    }
    if (!_generationChanges.isClosed) {
      unawaited(
        _generationChanges.close().catchError((Object error, StackTrace st) {
          debugPrint('تعذر إغلاق قناة أجيال التشغيل: $error');
        }),
      );
    }
    _playbackStateNotifier.dispose();
    unawaited(_disposePlayerSafely());
  }

  Future<void> _disposePlayerSafely() async {
    try {
      await _audioPlayer.dispose();
    } catch (error, stackTrace) {
      debugPrint('تعذر إغلاق مشغل الصوت: $error');
      debugPrintStack(stackTrace: stackTrace);
    }
  }
}
