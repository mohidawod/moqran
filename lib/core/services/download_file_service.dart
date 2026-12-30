import 'dart:convert';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';

enum DownloadFileOutcome { downloaded, reused }

enum DownloadInterestCancelResult {
  detachedTransferContinues,
  cancelRequested,
  tooLate,
  notActive,
}

class DownloadValidationException implements Exception {
  const DownloadValidationException(this.message, {this.cause});

  final String message;
  final Object? cause;

  @override
  String toString() => 'DownloadValidationException: $message';
}

class DownloadTransferException implements Exception {
  const DownloadTransferException(this.message, {this.cause});

  final String message;
  final Object? cause;

  @override
  String toString() => 'DownloadTransferException: $message';
}

class DownloadCancelledException implements Exception {
  const DownloadCancelledException({this.cause});

  final Object? cause;

  @override
  String toString() => 'DownloadCancelledException: download cancelled';
}

class DownloadCleanupException implements Exception {
  const DownloadCleanupException({
    required this.originalError,
    required this.cleanupError,
  });

  final Object? originalError;
  final Object cleanupError;

  @override
  String toString() =>
      'DownloadCleanupException: $cleanupError (original: $originalError)';
}

class DownloadTransferResult {
  const DownloadTransferResult({
    required this.statusCode,
    this.expectedContentLength,
    this.contentType,
  });

  final int statusCode;
  final int? expectedContentLength;
  final String? contentType;
}

abstract interface class DownloadTransferClient {
  Future<DownloadTransferResult> download({
    required String url,
    required String destinationPath,
    required CancelToken cancelToken,
    void Function(int received, int? total)? onReceiveProgress,
  });
}

abstract interface class DownloadFileSystem {
  Future<String> getApplicationDocumentsPath();

  Future<void> ensureDirectory(String path);

  Future<String> reserveTemporaryPath(String finalPath);

  Future<bool> exists(String path);

  Future<int> length(String path);

  Future<List<int>> readPrefix(String path, int maxBytes);

  Future<void> rename(String sourcePath, String destinationPath);

  Future<void> deleteIfExists(String path);
}

String normalizeDownloadHttpUrl(String rawUrl) {
  final value = rawUrl.trim();
  if (value.isEmpty) {
    throw const DownloadValidationException(
      'رابط الحلقة فارغ، لا يمكن التحميل.',
    );
  }
  final uri = Uri.tryParse(value);
  final scheme = uri?.scheme.toLowerCase();
  if (uri == null ||
      (scheme != 'http' && scheme != 'https') ||
      uri.host.isEmpty) {
    throw const DownloadValidationException(
      'رابط التحميل غير صالح. يجب أن يكون رابط HTTP أو HTTPS.',
    );
  }
  return uri.toString();
}

class DioDownloadTransferClient implements DownloadTransferClient {
  DioDownloadTransferClient(this._dio);

  final Dio _dio;

  @override
  Future<DownloadTransferResult> download({
    required String url,
    required String destinationPath,
    required CancelToken cancelToken,
    void Function(int received, int? total)? onReceiveProgress,
  }) async {
    final response = await _dio.download(
      url,
      destinationPath,
      cancelToken: cancelToken,
      // DownloadFileService is the single cleanup owner. Dio closes its file
      // handle on cancellation; racing it with deleteOnError can spuriously
      // turn cancellation into a cleanup failure.
      deleteOnError: false,
      onReceiveProgress: (received, total) {
        onReceiveProgress?.call(received, total < 0 ? null : total);
      },
    );
    final headers = response.headers;
    final encoding = headers
        .value(Headers.contentEncodingHeader)
        ?.trim()
        .toLowerCase();
    int? expectedLength;
    if (encoding == null || encoding.isEmpty || encoding == 'identity') {
      final parsedLength = int.tryParse(
        headers.value(Headers.contentLengthHeader)?.trim() ?? '',
      );
      if (parsedLength != null && parsedLength >= 0) {
        expectedLength = parsedLength;
      }
    }
    return DownloadTransferResult(
      statusCode: response.statusCode ?? 0,
      expectedContentLength: expectedLength,
      contentType: headers.value(Headers.contentTypeHeader),
    );
  }
}

class LocalDownloadFileSystem implements DownloadFileSystem {
  static int _temporarySequence = 0;

  @override
  Future<String> getApplicationDocumentsPath() async {
    final directory = await getApplicationDocumentsDirectory();
    return directory.path;
  }

  @override
  Future<void> ensureDirectory(String path) async {
    await Directory(path).create(recursive: true);
  }

  @override
  Future<String> reserveTemporaryPath(String finalPath) async {
    for (var attempt = 0; attempt < 20; attempt++) {
      final candidate =
          '$finalPath.${DateTime.now().microsecondsSinceEpoch}'
          '.${_temporarySequence++}.part';
      final file = File(candidate);
      try {
        await file.create(exclusive: true);
        return candidate;
      } on FileSystemException {
        // A different process/attempt owns this candidate; try another.
      }
    }
    throw const FileSystemException('تعذر حجز ملف مؤقت فريد للتحميل.');
  }

  @override
  Future<bool> exists(String path) => File(path).exists();

  @override
  Future<int> length(String path) => File(path).length();

  @override
  Future<List<int>> readPrefix(String path, int maxBytes) async {
    final file = await File(path).open();
    try {
      return await file.read(maxBytes);
    } finally {
      await file.close();
    }
  }

  @override
  Future<void> rename(String sourcePath, String destinationPath) async {
    await File(sourcePath).rename(destinationPath);
  }

  @override
  Future<void> deleteIfExists(String path) async {
    final file = File(path);
    for (var attempt = 0; attempt < 100; attempt++) {
      try {
        if (!await file.exists()) return;
        await file.delete();
        return;
      } on PathNotFoundException {
        return;
      } on FileSystemException {
        // Dio can report cancellation via Future.any before its at-the-time
        // pending file write/handle close finishes. Retry briefly so that a
        // transient sharing violation is not misreported as cleanup failure.
        if (attempt == 99) rethrow;
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
    }
  }
}

class DownloadFileSubscription {
  DownloadFileSubscription._(this._operation, this._interestToken);

  final _DownloadDestinationOperation _operation;
  final Object _interestToken;

  Future<DownloadFileOutcome> get future => _operation.future;

  DownloadInterestCancelResult cancelInterest() {
    return _operation.detachInterest(_interestToken);
  }
}

/// Validates and atomically promotes a single verified download file.
///
/// Size and basic HTML checks catch empty, truncated, and HTML error-page
/// responses. They do not prove that arbitrary bytes are valid playable audio.
class DownloadFileService {
  DownloadFileService({
    required DownloadTransferClient transferClient,
    required DownloadFileSystem fileSystem,
  }) : _transferClient = transferClient,
       _fileSystem = fileSystem;

  final DownloadTransferClient _transferClient;
  final DownloadFileSystem _fileSystem;
  final Map<String, _DownloadDestinationOperation> _destinationOperations = {};

  /// Starts or joins a destination operation for one interested task attempt.
  ///
  /// The returned subscription owns only that interest. Cancelling it never
  /// removes another interest's temp/final file.
  DownloadFileSubscription subscribe({
    required String rawUrl,
    required String finalPath,
    required Object interestToken,
    required void Function(int received, int? total) onProgress,
  }) {
    final url = normalizeDownloadHttpUrl(rawUrl);
    var operation = _destinationOperations[finalPath];
    if (operation != null &&
        (operation.isSettled || operation.isCancelRequested)) {
      _destinationOperations.remove(finalPath);
      operation = null;
    }
    if (operation != null && operation.url != url) {
      throw StateError(
        'Download destination conflict: $finalPath is owned by ${operation.url}',
      );
    }
    if (operation == null) {
      operation = _DownloadDestinationOperation(
        host: this,
        url: url,
        finalPath: finalPath,
      );
      _destinationOperations[finalPath] = operation;
      operation.start();
    }
    return operation.addInterest(
      interestToken: interestToken,
      onProgress: onProgress,
    );
  }

  void _removeOperation(
    String finalPath,
    _DownloadDestinationOperation operation,
  ) {
    if (identical(_destinationOperations[finalPath], operation)) {
      _destinationOperations.remove(finalPath);
    }
  }

  /// Compatibility wrapper for callers that do not need cancellation.
  Future<DownloadFileOutcome> ensureDownloaded({
    required String rawUrl,
    required String finalPath,
    void Function(double progress)? onProgress,
    void Function(int received, int? total)? onReceiveProgress,
  }) {
    final subscription = subscribe(
      rawUrl: rawUrl,
      finalPath: finalPath,
      interestToken: Object(),
      onProgress: (received, total) {
        onReceiveProgress?.call(received, total);
        if (total != null && total > 0) {
          onProgress?.call((received / total).clamp(0.0, 1.0).toDouble());
        }
      },
    );
    return subscription.future.then((outcome) {
      onProgress?.call(1.0);
      return outcome;
    });
  }

  Future<bool> _isUsableExistingFile(String path) async {
    if (!await _fileSystem.exists(path)) return false;
    final length = await _fileSystem.length(path);
    if (length <= 0) return false;
    return !_looksLikeHtml(await _fileSystem.readPrefix(path, 512));
  }

  static bool _isHtmlContentType(String? value) {
    if (value == null) return false;
    final normalized = value.split(';').first.trim().toLowerCase();
    return normalized == 'text/html' || normalized == 'application/xhtml+xml';
  }

  static bool _looksLikeHtml(List<int> bytes) {
    if (bytes.isEmpty) return false;
    var contentBytes = bytes;
    if (contentBytes.length >= 3 &&
        contentBytes[0] == 0xEF &&
        contentBytes[1] == 0xBB &&
        contentBytes[2] == 0xBF) {
      contentBytes = contentBytes.sublist(3);
    }
    var text = utf8.decode(contentBytes, allowMalformed: true);
    if (text.startsWith('\uFEFF')) text = text.substring(1);
    final normalized = text.trimLeft().toLowerCase();
    return normalized.startsWith('<!doctype html') ||
        normalized.startsWith('<html');
  }
}

class _DownloadDestinationOperation {
  _DownloadDestinationOperation({
    required this.host,
    required this.url,
    required this.finalPath,
  });

  final DownloadFileService host;
  final String url;
  final String finalPath;
  final CancelToken cancelToken = CancelToken();
  final Map<Object, void Function(int received, int? total)> _interests = {};

  late Future<DownloadFileOutcome> future;
  bool _started = false;
  bool _settled = false;
  bool _cancelRequested = false;
  bool _committed = false;

  bool get isSettled => _settled;
  bool get isCancelRequested => _cancelRequested;

  DownloadFileSubscription addInterest({
    required Object interestToken,
    required void Function(int received, int? total) onProgress,
  }) {
    if (_interests.containsKey(interestToken)) {
      throw StateError('Duplicate download interest: $interestToken');
    }
    _interests[interestToken] = onProgress;
    return DownloadFileSubscription._(this, interestToken);
  }

  void start() {
    if (_started) throw StateError('Download destination already started.');
    _started = true;
    late final Future<DownloadFileOutcome> tracked;
    tracked = _run().whenComplete(() {
      _settled = true;
      host._removeOperation(finalPath, this);
    });
    future = tracked;
  }

  DownloadInterestCancelResult detachInterest(Object interestToken) {
    if (!_interests.containsKey(interestToken)) {
      if (_cancelRequested && !_settled) {
        return DownloadInterestCancelResult.cancelRequested;
      }
      return DownloadInterestCancelResult.notActive;
    }
    if (_committed) return DownloadInterestCancelResult.tooLate;
    if (_settled) return DownloadInterestCancelResult.notActive;

    _interests.remove(interestToken);
    if (_interests.isEmpty) {
      _cancelRequested = true;
      if (!cancelToken.isCancelled) {
        cancelToken.cancel('No interested download task remains.');
      }
      return DownloadInterestCancelResult.cancelRequested;
    }
    return DownloadInterestCancelResult.detachedTransferContinues;
  }

  void _notifyProgress(int received, int? total) {
    if (_cancelRequested) return;
    for (final listener in List.of(_interests.values)) {
      try {
        listener(received, total);
      } catch (error) {
        debugPrint('تعذر تحديث تقدم التحميل: $error');
      }
    }
  }

  void _ensureNotCancelled() {
    if (_cancelRequested) throw const DownloadCancelledException();
  }

  Future<DownloadFileOutcome> _run() async {
    String? temporaryPath;
    var promoted = false;
    DownloadFileOutcome? outcome;
    Object? failure;
    StackTrace? failureStack;
    Object? cleanupFailure;
    try {
      _ensureNotCancelled();
      if (await host._isUsableExistingFile(finalPath)) {
        _ensureNotCancelled();
        // The final file is already verified. From here metadata persistence
        // must finish and cancellation is too late.
        _committed = true;
        outcome = DownloadFileOutcome.reused;
      } else {
        _ensureNotCancelled();
        temporaryPath = await host._fileSystem.reserveTemporaryPath(finalPath);
        _ensureNotCancelled();
        final result = await host._transferClient.download(
          url: url,
          destinationPath: temporaryPath,
          cancelToken: cancelToken,
          onReceiveProgress: _notifyProgress,
        );
        _ensureNotCancelled();
        if (result.statusCode < 200 || result.statusCode >= 300) {
          throw DownloadTransferException(
            'فشل خادم التحميل بحالة HTTP ${result.statusCode}.',
          );
        }
        if (DownloadFileService._isHtmlContentType(result.contentType)) {
          throw const DownloadValidationException(
            'استجابة التحميل صفحة HTML وليست ملفاً صوتياً.',
          );
        }

        final actualLength = await host._fileSystem.length(temporaryPath);
        if (actualLength <= 0) {
          throw const DownloadValidationException(
            'ملف التحميل فارغ ولا يمكن اعتماده.',
          );
        }
        final expectedLength = result.expectedContentLength;
        if (expectedLength != null && actualLength != expectedLength) {
          throw DownloadValidationException(
            'حجم الملف المحمّل ($actualLength) لا يطابق الحجم المتوقع '
            '($expectedLength).',
          );
        }
        if (DownloadFileService._looksLikeHtml(
          await host._fileSystem.readPrefix(temporaryPath, 512),
        )) {
          throw const DownloadValidationException(
            'محتوى التحميل يبدو صفحة HTML وليس ملفاً صوتياً.',
          );
        }

        _ensureNotCancelled();
        // Exact commit boundary: cancellation is accepted up to this synchronous
        // assignment. Once set, rename is allowed to finish and no cancel path
        // may delete the promoted final or its temp.
        _committed = true;
        await host._fileSystem.rename(temporaryPath, finalPath);
        promoted = true;
        outcome = DownloadFileOutcome.downloaded;
      }
    } catch (error, stackTrace) {
      failure = error;
      failureStack = stackTrace;
    } finally {
      if (!promoted && temporaryPath != null) {
        try {
          // Only this operation's unique temp path is owned here. A cancelled
          // interest never invokes this cleanup on another operation's files.
          await host._fileSystem.deleteIfExists(temporaryPath);
        } catch (error) {
          cleanupFailure = error;
        }
      }
      _settled = true;
    }

    if (cleanupFailure != null) {
      throw DownloadCleanupException(
        originalError: failure,
        cleanupError: cleanupFailure,
      );
    }
    if (failure != null) {
      if (_cancelRequested && !_committed) {
        throw DownloadCancelledException(cause: failure);
      }
      Error.throwWithStackTrace(failure, failureStack!);
    }
    return outcome!;
  }
}
