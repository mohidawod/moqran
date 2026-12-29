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

class _CommittedPlayback {
  const _CommittedPlayback({
    required this.trackId,
    required this.uri,
    required this.mediaItemId,
    required this.title,
    required this.album,
  });

  final String? trackId;
  final Uri uri;
  final String mediaItemId;
  final String title;
  final String album;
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
    required this.previousHistoryRecord,
  });

  final int generation;
  final _PlaybackRestorePoint? restorePoint;
  final String? trackId;
  final PodcastModel? previousHistoryRecord;
  Object? lateError;
  StackTrace? lateStackTrace;
  bool lateFailureHandled = false;
}

class _PlaybackRequestSuperseded implements Exception {
  const _PlaybackRequestSuperseded();
}

class AudioPlayerService {
  final AudioPlayer _audioPlayer;
  final Dio _dio;
  final HiveService _hiveService;
  final Future<void> Function()? _audioSessionInitializer;
  final Future<bool> Function()? _audioSessionActivator;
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
  Future<void>? _positionSaveFuture;
  Future<void>? _bookkeepingFuture;
  int? _bookkeepingGeneration;
  final Duration _playbackStartTimeout;
  final Map<String, Future<void>> _episodeWriteTails = {};

  String? get currentTrackId => _currentTrackId;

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
    Duration playbackStartTimeout = const Duration(seconds: 5),
  }) : _dio = dio,
       _hiveService = hiveService,
       _audioPlayer =
           audioPlayer ?? AudioPlayer(handleAudioSessionActivation: false),
       _audioSessionInitializer = audioSessionInitializer,
       _audioSessionActivator = audioSessionActivator,
       _playbackStartTimeout = playbackStartTimeout {
    if (playbackStartTimeout <= Duration.zero) {
      throw ArgumentError.value(
        playbackStartTimeout,
        'playbackStartTimeout',
        'Playback start timeout must be positive.',
      );
    }
    _initAudioSession();
    _setupPositionListener();
  }

  Future<void> _initAudioSession() async {
    final initializer = _audioSessionInitializer;
    if (initializer != null) {
      await initializer();
      return;
    }
    final session = await AudioSession.instance;
    await session.configure(const AudioSessionConfiguration.music());
  }

  void _setupPositionListener() {
    _audioPlayer.positionStream.listen((position) {
      _handlePosition(position);
    });
  }

  void _handlePosition(Duration position) {
    final trackId = _currentTrackId;
    if (trackId == null || _committedPlayback == null) return;
    if (_requestGeneration != _committedGeneration ||
        _playerMayDifferFromCommitted) {
      return;
    }
    _committedPosition = position;
    if (!_isSavingPosition) {
      final save = _saveCurrentPosition(position.inSeconds, trackId);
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

  Future<void> _saveCurrentPosition(int seconds, String trackId) async {
    if (seconds % 5 != 0) return;

    _isSavingPosition = true;
    try {
      await _withEpisodeWriteLock(
        trackId,
        () => _hiveService.updateLastPosition(trackId, seconds),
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
  }) async {
    final wasSettled =
        _requestGeneration == _committedGeneration &&
        !_playerMayDifferFromCommitted;
    if (wasSettled && _committedPlayback != null) {
      _committedPosition = _audioPlayer.position;
      _committedWasPlaying = _audioPlayer.playing;
    }
    final previous = _committedPlayback;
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
      unawaited(previousErrorSubscription.cancel());
    }
    _generationChanges.add(generation);

    Uri? resolvedUri;
    var shouldCacheRemote = false;
    PodcastModel? previousHistoryRecord;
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
      previousHistoryRecord = existingRecord;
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
      final savedPosition = Duration(
        seconds: existingRecord?.lastPosition ?? podcast?.lastPosition ?? 0,
      );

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
        final cachedPath = await _getCachedAudioPath(url);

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
        uri: resolvedUri,
        mediaItemId: trackId ?? url.hashCode.toString(),
        title: title ?? "جاري التشغيل",
        album: album ?? "Moqran",
      );
      final attempt = _CommittedPlaybackAttempt(
        generation: generation,
        restorePoint: restorePoint,
        trackId: trackId,
        previousHistoryRecord: previousHistoryRecord,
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
      _committedPosition = savedPosition;
      _committedWasPlaying = true;
      _committedGeneration = generation;
      _playerMayDifferFromCommitted = false;
      _activeCommittedAttempt = attempt;
      final bookkeeping = _recordSuccessfulStart(
        attempt: attempt,
        generation: generation,
        trackId: trackId,
        podcast: podcast,
        title: title,
        album: album,
        url: url,
        shouldCacheRemote: shouldCacheRemote,
      );
      _bookkeepingFuture = bookkeeping;
      _bookkeepingGeneration = generation;
      _playbackEventErrorSubscription = _audioPlayer.playbackEventStream.listen(
        (_) {},
        onError: (Object error, StackTrace stackTrace) {
          _reportLatePlaybackError(attempt, error, stackTrace);
        },
      );
      _maybeHandleLatePlaybackFailure(attempt);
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
  }) async {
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
    PodcastModel? storedRecord;
    if (trackId != null && historyRecord != null) {
      final normalizedHistoryRecord = historyRecord.trackId == trackId
          ? historyRecord
          : historyRecord.copyWith(trackId: trackId);
      try {
        storedRecord = await _withEpisodeWriteLock(trackId, () async {
          if (!_canWriteAttemptHistory(attempt)) return null;
          return _hiveService.upsertEpisode(
            normalizedHistoryRecord,
            lastPlayedAt: DateTime.now(),
          );
        });
      } catch (error) {
        debugPrint('خطأ في حفظ سجل التشغيل: $error');
      }
    }

    if (!shouldCacheRemote || !_isCurrentRequest(generation)) return;
    _cacheAudio(url)
        .then((path) async {
          if (trackId != null && storedRecord != null) {
            await _withEpisodeWriteLock(trackId, () async {
              // Keep the existing background-cache behavior unchanged in this batch.
              if (!_canWriteAttemptHistory(attempt)) return;
              await _hiveService.updateLastPosition(
                trackId,
                storedRecord!.lastPosition,
              );
              if (!_canWriteAttemptHistory(attempt)) {
                await _hiveService.restoreEpisodeAfterFailedPlayback(
                  trackId,
                  attempt.previousHistoryRecord,
                );
                return;
              }
              await _hiveService.upsertEpisode(
                storedRecord,
                cachedAudioPath: path,
              );
              if (!_canWriteAttemptHistory(attempt)) {
                await _hiveService.restoreEpisodeAfterFailedPlayback(
                  trackId,
                  attempt.previousHistoryRecord,
                );
              }
            });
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
    return !attempt.lateFailureHandled && !_hasNewerSameTrackOwner(attempt);
  }

  Future<T> _withEpisodeWriteLock<T>(
    String trackId,
    Future<T> Function() action,
  ) {
    final previous = _episodeWriteTails[trackId] ?? Future<void>.value();
    final result = Completer<T>();
    late final Future<void> tail;
    tail = previous.then<void>((_) async {
      try {
        result.complete(await action());
      } catch (error, stackTrace) {
        result.completeError(error, stackTrace);
      }
    });
    _episodeWriteTails[trackId] = tail;
    unawaited(
      tail.whenComplete(() {
        if (identical(_episodeWriteTails[trackId], tail)) {
          _episodeWriteTails.remove(trackId);
        }
      }),
    );
    return result.future;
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
  }) async {
    _ensureCurrentRequest(generation);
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
    final generationSubscription = _generationChanges.stream.listen((value) {
      if (value != generation) {
        rejectStart(const _PlaybackRequestSuperseded());
      }
    });
    final subscriptions = <StreamSubscription<dynamic>>[];
    try {
      final activated = await Future.any<bool>([
        _activateAudioSession(),
        aborted.future,
      ]);
      _ensureCurrentRequest(generation);
      if (!activated) {
        throw Exception('تعذر تنشيط جلسة الصوت.');
      }
      final playback = _audioPlayer.play();
      subscriptions.add(
        _audioPlayer.positionStream.listen((position) {
          if (!_isCurrentRequest(generation)) {
            rejectStart(const _PlaybackRequestSuperseded());
          } else if (position > startPosition) {
            confirmStarted();
          }
        }, onError: rejectStart),
      );
      subscriptions.add(
        _audioPlayer.playerStateStream.listen((state) {
          if (!_isCurrentRequest(generation)) {
            rejectStart(const _PlaybackRequestSuperseded());
          } else if (state.processingState == ProcessingState.completed &&
              state.playing) {
            confirmStarted();
          } else if (!state.playing) {
            rejectStart(Exception('توقف التشغيل قبل بدء الصوت.'));
          }
        }, onError: rejectStart),
      );
      unawaited(
        playback.then<void>(
          (_) {},
          onError: (Object error, StackTrace stackTrace) {
            debugPrint('خطأ أثناء التشغيل: $error');
            if (!confirmation.isCompleted) {
              rejectStart(error, stackTrace);
            } else if (attempt != null) {
              _reportLatePlaybackError(attempt, error, stackTrace);
            }
          },
        ),
      );

      await confirmation.future;
      _ensureCurrentRequest(generation);
    } finally {
      timeoutTimer.cancel();
      await generationSubscription.cancel();
      for (final subscription in subscriptions) {
        await subscription.cancel();
      }
    }
  }

  Future<bool> _activateAudioSession() async {
    final activator = _audioSessionActivator;
    if (activator != null) return activator();
    final session = await AudioSession.instance;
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
  }

  void _reportLatePlaybackError(
    _CommittedPlaybackAttempt attempt,
    Object error,
    StackTrace stackTrace,
  ) {
    if (attempt.lateError == null) {
      attempt.lateError = error;
      attempt.lateStackTrace = stackTrace;
      debugPrint('خطأ متأخر في التشغيل: $error');
    }
    _maybeHandleLatePlaybackFailure(attempt);
  }

  void _maybeHandleLatePlaybackFailure(_CommittedPlaybackAttempt attempt) {
    if (attempt.lateError == null || attempt.lateFailureHandled) return;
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
    unawaited(_recoverFromLatePlaybackFailure(attempt));
  }

  Future<void> _recoverFromLatePlaybackFailure(
    _CommittedPlaybackAttempt attempt,
  ) async {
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
        await errorSubscription.cancel();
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
        stillOwnsCurrentAttempt &&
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
    if (failedTrackId == null || restoredSameTrack) return;
    try {
      await _withEpisodeWriteLock(failedTrackId, () async {
        if (_hasNewerSameTrackOwner(attempt)) return;
        await _hiveService.restoreEpisodeAfterFailedPlayback(
          failedTrackId,
          attempt.previousHistoryRecord,
        );
      });
    } catch (error) {
      debugPrint('تعذر التراجع عن سجل التشغيل الفاشل: $error');
    }
  }

  bool _isCurrentRequest(int generation) => generation == _requestGeneration;

  void _ensureCurrentRequest(int generation) {
    if (!_isCurrentRequest(generation)) {
      throw const _PlaybackRequestSuperseded();
    }
  }

  Future<void> savePositionNow() async {
    final trackId = _currentTrackId;
    if (trackId == null) return;
    try {
      final position =
          (_requestGeneration == _committedGeneration &&
                      !_playerMayDifferFromCommitted
                  ? _audioPlayer.position
                  : _committedPosition)
              .inSeconds;
      await _withEpisodeWriteLock(
        trackId,
        () => _hiveService.updateLastPosition(trackId, position),
      );
      debugPrint('حفظ فوري: $position ثانية');
    } catch (e) {
      debugPrint('خطأ: $e');
    }
  }

  Future<void> stopAudio() async {
    await savePositionNow();
    await _audioPlayer.stop();
  }

  Future<void> pauseAudio() async {
    await savePositionNow();
    await _audioPlayer.pause();
  }

  void dispose() {
    savePositionNow();
    _audioPlayer.dispose();
  }
}
