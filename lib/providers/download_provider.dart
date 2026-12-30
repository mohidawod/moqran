import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/models/download_task.dart';
import '../core/services/download_file_service.dart';
import '../core/services/hive_service.dart';
import '../data/models/podcast_model.dart';
import 'app_providers.dart';

final downloadNotifierProvider =
    StateNotifierProvider<DownloadNotifier, List<PodcastModel>>((ref) {
      return DownloadNotifier(
        hiveService: ref.watch(hiveServiceProvider),
        dio: ref.watch(dioProvider),
      );
    });

// Kept for source compatibility. Task progress is carried by the immutable
// DownloadTaskSnapshot exposed through DownloadNotifier.taskListenable.
final downloadProgressProvider = StateProvider.family<double, String>(
  (ref, trackId) => 0.0,
);

class _DownloadAttempt {
  _DownloadAttempt({
    required this.generation,
    required this.episode,
    required this.normalizedUrl,
    required this.completion,
    this.onProgress,
  });

  final int generation;
  final PodcastModel episode;
  final String normalizedUrl;
  final Completer<void> completion;
  final void Function(double progress)? onProgress;
  DownloadFileSubscription? subscription;
  bool cancelRequested = false;
}

class DownloadNotifier extends StateNotifier<List<PodcastModel>> {
  final HiveService _hiveService;
  final Dio _dio;
  final DateTime Function() _clock;
  late final DownloadFileSystem _fileSystem;
  late final DownloadFileService _downloadFiles;
  final Map<String, _DownloadAttempt> _activeAttempts = {};
  final Map<String, int> _attemptSequence = {};
  final ValueNotifier<Map<String, DownloadTaskSnapshot>> _taskSnapshots =
      ValueNotifier<Map<String, DownloadTaskSnapshot>>(const {});
  bool _disposed = false;

  DownloadNotifier({
    required HiveService hiveService,
    required Dio dio,
    DownloadTransferClient? transferClient,
    DownloadFileSystem? fileSystem,
    DateTime Function()? clock,
  }) : _hiveService = hiveService,
       _dio = dio,
       _clock = clock ?? DateTime.now,
       super([]) {
    _fileSystem = fileSystem ?? LocalDownloadFileSystem();
    _downloadFiles = DownloadFileService(
      transferClient: transferClient ?? DioDownloadTransferClient(_dio),
      fileSystem: _fileSystem,
    );
    _loadDownloads();
  }

  /// App-root observable immutable snapshots. Screen disposal never cancels.
  ValueListenable<Map<String, DownloadTaskSnapshot>> get taskListenable =>
      _taskSnapshots;

  Map<String, DownloadTaskSnapshot> get tasks => _taskSnapshots.value;

  DownloadTaskSnapshot? taskFor(String trackId) =>
      _taskSnapshots.value[trackId];

  void _loadDownloads() {
    try {
      state = _hiveService.getAllDownloads();
      debugPrint('📥 DownloadProvider: تم تحميل ${state.length} حلقة محملة');
    } catch (e) {
      debugPrint('⚠️ DownloadProvider: خطأ في تحميل التحميلات - $e');
      state = [];
    }
  }

  /// Deterministic URL-based storage names. MD5 here is naming, not integrity.
  String _fileNameForUrl(String url) {
    final digest = md5.convert(utf8.encode(url));
    return '$digest.mp3';
  }

  DateTime _now() => _clock();

  void _publish(DownloadTaskSnapshot snapshot) {
    if (_disposed) return;
    _taskSnapshots.value = Map<String, DownloadTaskSnapshot>.unmodifiable({
      ..._taskSnapshots.value,
      snapshot.trackId: snapshot,
    });
  }

  bool _isCurrent(_DownloadAttempt attempt) {
    return !_disposed &&
        identical(_activeAttempts[attempt.episode.trackId], attempt) &&
        _taskSnapshots.value[attempt.episode.trackId]?.attempt ==
            attempt.generation;
  }

  void _updateCurrent(
    _DownloadAttempt attempt,
    DownloadTaskSnapshot Function(DownloadTaskSnapshot current) update,
  ) {
    if (!_isCurrent(attempt)) return;
    final current = _taskSnapshots.value[attempt.episode.trackId]!;
    _publish(update(current).copyWith(updatedAt: _now()));
  }

  /// Starts, joins, or explicitly retries a track-scoped download task.
  ///
  /// Same track + same normalized URL joins the active task. A different URL
  /// for an active track throws [DownloadTaskConflictException] without
  /// changing or cancelling the active task.
  Future<void> downloadEpisode(
    PodcastModel episode, {
    Function(double progress)? onProgress,
  }) {
    if (episode.trackId.trim().isEmpty) {
      throw const DownloadValidationException(
        'معرّف الحلقة فارغ، لا يمكن حفظ التحميل.',
      );
    }
    final normalizedUrl = normalizeDownloadHttpUrl(episode.previewUrl);
    final active = _activeAttempts[episode.trackId];
    if (active != null) {
      if (active.normalizedUrl != normalizedUrl) {
        throw DownloadTaskConflictException(
          trackId: episode.trackId,
          activeUrl: active.normalizedUrl,
          requestedUrl: normalizedUrl,
        );
      }
      return active.completion.future;
    }

    final generation = (_attemptSequence[episode.trackId] ?? 0) + 1;
    _attemptSequence[episode.trackId] = generation;
    final attempt = _DownloadAttempt(
      generation: generation,
      episode: episode,
      normalizedUrl: normalizedUrl,
      completion: Completer<void>(),
      onProgress: onProgress,
    );
    _activeAttempts[episode.trackId] = attempt;
    _publish(
      DownloadTaskSnapshot(
        trackId: episode.trackId,
        url: normalizedUrl,
        attempt: generation,
        status: DownloadTaskStatus.queued,
        phase: DownloadTaskPhase.preparing,
        receivedBytes: 0,
        totalBytes: null,
        updatedAt: _now(),
      ),
    );
    unawaited(_runAttempt(attempt));
    return attempt.completion.future;
  }

  /// Explicit retry entry point. Only terminal tasks can start a new attempt;
  /// active same-URL calls simply join the existing task.
  Future<void> retryDownload(PodcastModel episode) => downloadEpisode(episode);

  Future<void> _runAttempt(_DownloadAttempt attempt) async {
    if (!_isCurrent(attempt)) return;
    _updateCurrent(
      attempt,
      (current) => current.copyWith(
        status: DownloadTaskStatus.downloading,
        phase: DownloadTaskPhase.preparing,
        error: null,
      ),
    );
    try {
      final appDir = await _fileSystem.getApplicationDocumentsPath();
      if (!_isCurrent(attempt)) return;
      final downloadsDir = '$appDir/downloads';
      await _fileSystem.ensureDirectory(downloadsDir);
      if (!_isCurrent(attempt)) return;

      final filePath =
          '$downloadsDir/${_fileNameForUrl(attempt.normalizedUrl)}';
      _updateCurrent(
        attempt,
        (current) => current.copyWith(
          status: DownloadTaskStatus.downloading,
          phase: DownloadTaskPhase.transferring,
          finalPath: filePath,
        ),
      );
      if (!_isCurrent(attempt)) return;

      final subscription = _downloadFiles.subscribe(
        rawUrl: attempt.normalizedUrl,
        finalPath: filePath,
        interestToken: attempt,
        onProgress: (received, total) {
          if (!_isCurrent(attempt)) return;
          _updateCurrent(
            attempt,
            (current) => current.copyWith(
              status: DownloadTaskStatus.downloading,
              phase: DownloadTaskPhase.transferring,
              receivedBytes: received,
              totalBytes: total,
              error: null,
            ),
          );
          final progress = attempt.onProgress;
          if (progress != null && total != null && total > 0) {
            progress((received / total).clamp(0.0, 1.0).toDouble());
          }
        },
      );
      attempt.subscription = subscription;

      final outcome = await subscription.future;
      if (!_isCurrent(attempt)) return;
      _updateCurrent(
        attempt,
        (current) => current.copyWith(
          status: DownloadTaskStatus.downloading,
          phase: DownloadTaskPhase.persistingMetadata,
          error: null,
        ),
      );

      try {
        await _hiveService.saveDownload(
          attempt.episode,
          localFilePath: filePath,
        );
      } catch (error) {
        if (!_isCurrent(attempt)) return;
        _completeFailed(
          attempt,
          DownloadTaskFailure(
            code: 'metadata',
            message: error.toString(),
            phase: DownloadTaskPhase.persistingMetadata,
          ),
          error,
        );
        return;
      }
      if (!_isCurrent(attempt)) return;

      final progress = attempt.onProgress;
      progress?.call(1.0);
      _complete(attempt, outcome);
    } catch (error) {
      if (!_isCurrent(attempt)) return;
      if (attempt.cancelRequested || error is DownloadCancelledException) {
        if (error is DownloadCleanupException) {
          _completeFailed(
            attempt,
            _failureFor(error, DownloadTaskPhase.transferring),
            error,
          );
        } else {
          _completeCancelled(attempt);
        }
        return;
      }
      _completeFailed(
        attempt,
        _failureFor(error, DownloadTaskPhase.transferring),
        error,
      );
    }
  }

  DownloadTaskFailure _failureFor(Object error, DownloadTaskPhase phase) {
    if (error is DownloadCleanupException) {
      return DownloadTaskFailure(
        code: 'cleanup',
        message: error.toString(),
        phase: phase,
      );
    }
    if (error is DownloadValidationException) {
      return DownloadTaskFailure(
        code: 'validation',
        message: error.message,
        phase: phase,
      );
    }
    if (error is DownloadTransferException) {
      return DownloadTaskFailure(
        code: 'transfer',
        message: error.message,
        phase: phase,
      );
    }
    if (error is DioException) {
      return DownloadTaskFailure(
        code: CancelToken.isCancel(error) ? 'cancelled' : 'network',
        message: error.toString(),
        phase: phase,
      );
    }
    if (error is FileSystemException) {
      return DownloadTaskFailure(
        code: 'filesystem',
        message: error.toString(),
        phase: phase,
      );
    }
    return DownloadTaskFailure(
      code: phase == DownloadTaskPhase.persistingMetadata
          ? 'metadata'
          : 'unexpected',
      message: error.toString(),
      phase: phase,
    );
  }

  void _complete(_DownloadAttempt attempt, DownloadFileOutcome outcome) {
    if (!_publishTerminal(
      attempt,
      (current) => current.copyWith(
        status: DownloadTaskStatus.completed,
        phase: DownloadTaskPhase.persistingMetadata,
        error: null,
      ),
    )) {
      return;
    }
    state = _hiveService.getAllDownloads();
    if (!attempt.completion.isCompleted) attempt.completion.complete();
    debugPrint('📊 تم تحديث قائمة التحميلات بنجاح: $outcome');
  }

  bool _publishTerminal(
    _DownloadAttempt attempt,
    DownloadTaskSnapshot Function(DownloadTaskSnapshot current) update,
  ) {
    if (!_isCurrent(attempt)) return false;
    final current = _taskSnapshots.value[attempt.episode.trackId]!;
    final terminal = update(current).copyWith(updatedAt: _now());
    // Release ownership before listeners run: a synchronous listener may
    // immediately call retryDownload/start another attempt for this track.
    _activeAttempts.remove(attempt.episode.trackId);
    _publish(terminal);
    return true;
  }

  void _completeFailed(
    _DownloadAttempt attempt,
    DownloadTaskFailure failure,
    Object error,
  ) {
    if (!_publishTerminal(
      attempt,
      (current) => current.copyWith(
        status: DownloadTaskStatus.failed,
        phase: failure.phase,
        error: failure,
      ),
    )) {
      return;
    }
    if (!attempt.completion.isCompleted) {
      attempt.completion.completeError(error);
    }
    debugPrint('❌ خطأ أثناء تحميل الحلقة: $error');
  }

  void _completeCancelled(_DownloadAttempt attempt) {
    if (!_isCurrent(attempt)) return;
    final failure = DownloadTaskFailure(
      code: 'cancelled',
      message: 'تم إلغاء التحميل.',
      phase: _taskSnapshots.value[attempt.episode.trackId]!.phase,
    );
    if (!_publishTerminal(
      attempt,
      (current) => current.copyWith(
        status: DownloadTaskStatus.cancelled,
        error: failure,
      ),
    )) {
      return;
    }
    if (!attempt.completion.isCompleted) {
      attempt.completion.completeError(
        DownloadTaskCancelledException(
          attempt.episode.trackId,
          attempt.generation,
        ),
      );
    }
  }

  /// Attempt-scoped, idempotent cancellation request.
  DownloadCancelResult cancelDownload(String trackId) {
    final attempt = _activeAttempts[trackId];
    if (attempt == null) {
      final snapshot = taskFor(trackId);
      if (snapshot == null) return DownloadCancelResult.noActiveTask;
      if (snapshot.status == DownloadTaskStatus.cancelled) {
        return DownloadCancelResult.alreadyCancelled;
      }
      if (snapshot.status == DownloadTaskStatus.completed) {
        return DownloadCancelResult.tooLate;
      }
      return DownloadCancelResult.noActiveTask;
    }
    if (attempt.cancelRequested) {
      final status = taskFor(trackId)?.status;
      return status == DownloadTaskStatus.cancelled
          ? DownloadCancelResult.alreadyCancelled
          : DownloadCancelResult.alreadyCancelling;
    }

    final subscription = attempt.subscription;
    if (subscription == null) {
      // Still queued/preparing: no temp or transfer ownership exists.
      attempt.cancelRequested = true;
      _completeCancelled(attempt);
      return DownloadCancelResult.accepted;
    }

    final result = subscription.cancelInterest();
    switch (result) {
      case DownloadInterestCancelResult.detachedTransferContinues:
        attempt.cancelRequested = true;
        _completeCancelled(attempt);
        return DownloadCancelResult.accepted;
      case DownloadInterestCancelResult.cancelRequested:
        attempt.cancelRequested = true;
        _updateCurrent(
          attempt,
          (current) => current.copyWith(
            status: DownloadTaskStatus.cancelling,
            error: null,
          ),
        );
        return DownloadCancelResult.accepted;
      case DownloadInterestCancelResult.tooLate:
        return DownloadCancelResult.tooLate;
      case DownloadInterestCancelResult.notActive:
        return DownloadCancelResult.noActiveTask;
    }
  }

  /// Deletion behavior is unchanged in this lifecycle batch.
  Future<void> removeDownload(String trackId) async {
    try {
      final episode = _hiveService.getEpisode(trackId);
      if (episode?.localFilePath != null) {
        final file = File(episode!.localFilePath!);
        if (await file.exists()) {
          await file.delete();
          debugPrint('🗑️ تم حذف الملف المادي من الجهاز');
        }
      }

      await _hiveService.deleteDownload(trackId);
      state = _hiveService.getAllDownloads();
      debugPrint('📊 تم تحديث قائمة التحميلات بعد الحذف');
    } catch (e) {
      debugPrint('❌ خطأ أثناء حذف التحميل: $e');
    }
  }

  bool isDownloaded(String trackId) {
    return _hiveService.getEpisode(trackId)?.isDownloaded ?? false;
  }

  @override
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    for (final attempt in List<_DownloadAttempt>.of(_activeAttempts.values)) {
      attempt.cancelRequested = true;
      attempt.subscription?.cancelInterest();
      if (!attempt.completion.isCompleted) {
        attempt.completion.completeError(
          DownloadTaskCancelledException(
            attempt.episode.trackId,
            attempt.generation,
          ),
        );
      }
    }
    _activeAttempts.clear();
    _taskSnapshots.dispose();
    super.dispose();
  }
}
