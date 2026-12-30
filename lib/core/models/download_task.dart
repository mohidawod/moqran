const Object _unsetDownloadField = Object();

enum DownloadTaskStatus {
  queued,
  downloading,
  completed,
  failed,
  cancelling,
  cancelled,
}

enum DownloadTaskPhase {
  preparing,
  transferring,
  validating,
  promoting,
  persistingMetadata,
}

enum DownloadCancelResult {
  accepted,
  alreadyCancelling,
  alreadyCancelled,
  tooLate,
  noActiveTask,
}

class DownloadTaskFailure {
  const DownloadTaskFailure({
    required this.code,
    required this.message,
    required this.phase,
  });

  final String code;
  final String message;
  final DownloadTaskPhase phase;

  @override
  String toString() => 'DownloadTaskFailure($code, $message)';
}

class DownloadTaskSnapshot {
  const DownloadTaskSnapshot({
    required this.trackId,
    required this.url,
    required this.attempt,
    required this.status,
    required this.phase,
    required this.receivedBytes,
    required this.totalBytes,
    required this.updatedAt,
    this.finalPath,
    this.error,
  });

  final String trackId;
  final String url;
  final String? finalPath;
  final int attempt;
  final DownloadTaskStatus status;
  final DownloadTaskPhase phase;
  final int receivedBytes;
  final int? totalBytes;
  final DownloadTaskFailure? error;
  final DateTime updatedAt;

  bool get isTerminal =>
      status == DownloadTaskStatus.completed ||
      status == DownloadTaskStatus.failed ||
      status == DownloadTaskStatus.cancelled;

  double? get progress {
    final total = totalBytes;
    if (total == null || total <= 0) return null;
    return (receivedBytes / total).clamp(0.0, 1.0).toDouble();
  }

  DownloadTaskSnapshot copyWith({
    String? url,
    Object? finalPath = _unsetDownloadField,
    int? attempt,
    DownloadTaskStatus? status,
    DownloadTaskPhase? phase,
    int? receivedBytes,
    Object? totalBytes = _unsetDownloadField,
    Object? error = _unsetDownloadField,
    DateTime? updatedAt,
  }) {
    return DownloadTaskSnapshot(
      trackId: trackId,
      url: url ?? this.url,
      finalPath: identical(finalPath, _unsetDownloadField)
          ? this.finalPath
          : finalPath as String?,
      attempt: attempt ?? this.attempt,
      status: status ?? this.status,
      phase: phase ?? this.phase,
      receivedBytes: receivedBytes ?? this.receivedBytes,
      totalBytes: identical(totalBytes, _unsetDownloadField)
          ? this.totalBytes
          : totalBytes as int?,
      error: identical(error, _unsetDownloadField)
          ? this.error
          : error as DownloadTaskFailure?,
      updatedAt: updatedAt ?? this.updatedAt,
    );
  }
}

class DownloadTaskConflictException implements Exception {
  const DownloadTaskConflictException({
    required this.trackId,
    required this.activeUrl,
    required this.requestedUrl,
  });

  final String trackId;
  final String activeUrl;
  final String requestedUrl;

  @override
  String toString() =>
      'DownloadTaskConflictException: $trackId already has an active download '
      'for $activeUrl (requested $requestedUrl)';
}

class DownloadTaskCancelledException implements Exception {
  const DownloadTaskCancelledException(this.trackId, this.attempt);

  final String trackId;
  final int attempt;

  @override
  String toString() =>
      'DownloadTaskCancelledException: $trackId attempt $attempt cancelled';
}
