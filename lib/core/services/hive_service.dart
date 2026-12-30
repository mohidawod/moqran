import 'dart:async';

import 'package:hive_flutter/hive_flutter.dart';
import 'package:flutter/foundation.dart';
import 'package:moqran/data/models/channel_model.dart';
import 'package:moqran/data/models/podcast_model.dart';

enum EpisodeMutationKind {
  upsert,
  playbackHistory,
  position,
  positionRollback,
  cachedAudioPath,
  cachedAudioPathRollback,
  rollback,
  deleteDownload,
  deleteRecord,
}

class _PlaybackHistoryFrame {
  _PlaybackHistoryFrame({required this.ownerToken, required this.previous});

  Object ownerToken;
  final PodcastModel? previous;
  bool deferredRollback = false;
}

/// خدمة مركزية للتخزين المحلي.
/// كل بيانات الحلقة (تشغيل / تحميل / مفضلة) تُخزَّن في مكان واحد: episodesBox.
/// الصناديق الأخرى (favorites_index) تحتفظ فقط بمعرّفات (trackId) كفهرس.
class HiveService {
  static const String _episodesBoxName = 'episodes_box';
  static const String _favoritesIndexBoxName = 'favorites_index';
  static const String _subscriptionsBoxName = 'subscribed_channels';
  static const String _settingsBoxName = 'settings';

  final Map<String, Future<void>> _episodeWriteTails = {};
  final Map<String, List<_PlaybackHistoryFrame>> _playbackHistoryOwners = {};
  final Map<String, Object?> _lastPositionWriter = {};
  final Set<String> _nonPlaybackRecordClaims = {};

  _PlaybackHistoryFrame? _currentHistoryFrame(String trackId) {
    final frames = _playbackHistoryOwners[trackId];
    return frames == null || frames.isEmpty ? null : frames.last;
  }

  static Future<void> init() async {
    await Hive.initFlutter();

    if (!Hive.isAdapterRegistered(0)) {
      Hive.registerAdapter(PodcastModelAdapter());
    }

    await Hive.openBox<PodcastModel>(_episodesBoxName);
    await Hive.openBox<bool>(_favoritesIndexBoxName);
    await Hive.openBox<String>(_subscriptionsBoxName);
    await Hive.openBox(_settingsBoxName);
  }

  Future<void> initialize() => init();

  Future<void> initChannelModel() async {
    if (!Hive.isAdapterRegistered(1)) {
      Hive.registerAdapter(ChannelModelAdapter());
    }
    await Hive.openBox<ChannelModel>('subscribed_channels_data');
  }

  Box get _settingsBox {
    if (!Hive.isBoxOpen(_settingsBoxName)) {
      Hive.openBox(_settingsBoxName);
    }
    return Hive.box(_settingsBoxName);
  }

  Future<void> saveLastSearch(String query) async {
    await _settingsBox.put('last_search', query);
    debugPrint('تم حفظ آخر بحث: $query');
  }

  String? getLastSearch() {
    final lastSearch = _settingsBox.get('last_search');
    debugPrint('تم استرجاع آخر بحث: $lastSearch');
    return lastSearch;
  }

  // ==================== [ الصندوق الأساسي: الحلقات ] ====================

  Box<PodcastModel> get episodesBox {
    if (!Hive.isBoxOpen(_episodesBoxName)) {
      Hive.openBox<PodcastModel>(_episodesBoxName);
    }
    return Hive.box<PodcastModel>(_episodesBoxName);
  }

  /// Storage hooks keep the coordinator and semantic merge logic testable.
  @protected
  PodcastModel? readEpisodeRecord(String trackId) {
    return episodesBox.get(trackId);
  }

  @protected
  List<PodcastModel> readAllEpisodeRecords() {
    return episodesBox.values.toList();
  }

  @protected
  Future<void> writeEpisodeRecord(
    String trackId,
    PodcastModel record, {
    EpisodeMutationKind kind = EpisodeMutationKind.upsert,
  }) {
    return episodesBox.put(trackId, record);
  }

  @protected
  Future<void> deleteEpisodeRecord(String trackId) {
    return episodesBox.delete(trackId);
  }

  @protected
  bool hasFavoriteEpisodeClaim(String trackId) {
    return _favoritesIndexBox.containsKey(trackId);
  }

  /// Shared FIFO chain for every episode mutation on this HiveService instance.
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

  Box<bool> get _favoritesIndexBox {
    if (!Hive.isBoxOpen(_favoritesIndexBoxName)) {
      Hive.openBox<bool>(_favoritesIndexBoxName);
    }
    return Hive.box<bool>(_favoritesIndexBoxName);
  }

  PodcastModel _mergeEpisode(
    PodcastModel episode,
    PodcastModel? existing, {
    int? lastPosition,
    String? cachedAudioPath,
    String? localFilePath,
    bool? isDownloaded,
    DateTime? lastPlayedAt,
    DateTime? downloadedAt,
  }) {
    final base = existing ?? episode;
    return base.copyWith(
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
  }

  Future<PodcastModel> _upsertEpisodeUnlocked(
    PodcastModel episode, {
    int? lastPosition,
    String? cachedAudioPath,
    String? localFilePath,
    bool? isDownloaded,
    DateTime? lastPlayedAt,
    DateTime? downloadedAt,
    EpisodeMutationKind kind = EpisodeMutationKind.upsert,
  }) async {
    final updated = _mergeEpisode(
      episode,
      readEpisodeRecord(episode.trackId),
      lastPosition: lastPosition,
      cachedAudioPath: cachedAudioPath,
      localFilePath: localFilePath,
      isDownloaded: isDownloaded,
      lastPlayedAt: lastPlayedAt,
      downloadedAt: downloadedAt,
    );
    await writeEpisodeRecord(episode.trackId, updated, kind: kind);
    return updated;
  }

  /// يحفظ/يحدّث سجل حلقة، بدمج القيم الجديدة فوق أحدث سجل تحت قفل المسار.
  Future<PodcastModel> upsertEpisode(
    PodcastModel episode, {
    int? lastPosition,
    String? cachedAudioPath,
    String? localFilePath,
    bool? isDownloaded,
    DateTime? lastPlayedAt,
    DateTime? downloadedAt,
  }) {
    return _withEpisodeWriteLock(episode.trackId, () async {
      final updated = await _upsertEpisodeUnlocked(
        episode,
        lastPosition: lastPosition,
        cachedAudioPath: cachedAudioPath,
        localFilePath: localFilePath,
        isDownloaded: isDownloaded,
        lastPlayedAt: lastPlayedAt,
        downloadedAt: downloadedAt,
      );
      _nonPlaybackRecordClaims.add(episode.trackId);
      if (lastPosition != null) {
        _lastPositionWriter[episode.trackId] = null;
      }
      if (lastPlayedAt != null) {
        // A newer non-attempt history update owns the history fields now.
        _playbackHistoryOwners.remove(episode.trackId);
      }
      return updated;
    });
  }

  PodcastModel? getEpisode(String trackId) => readEpisodeRecord(trackId);

  Future<void> updateLastPosition(
    String trackId,
    int position, {
    Object? writerToken,
    bool Function()? canWrite,
    bool Function()? shouldKeepWrite,
  }) {
    return _withEpisodeWriteLock(trackId, () async {
      if (writerToken != null &&
          !identical(_currentHistoryFrame(trackId)?.ownerToken, writerToken)) {
        return;
      }
      if (canWrite != null && !canWrite()) return;
      final existing = readEpisodeRecord(trackId);
      if (existing == null) {
        debugPrint('تجاهل تحديث الموضع: لا يوجد سجل للحلقة $trackId بعد');
        return;
      }
      await writeEpisodeRecord(
        trackId,
        existing.copyWith(lastPosition: position, lastModified: DateTime.now()),
        kind: EpisodeMutationKind.position,
      );
      if (shouldKeepWrite != null && !shouldKeepWrite()) {
        // A newer same-track attempt became active while this backend write was
        // pending. Restore the whole prior record while still under the lock.
        await writeEpisodeRecord(
          trackId,
          existing,
          kind: EpisodeMutationKind.positionRollback,
        );
        return;
      }
      // Null represents an external/legacy writer. Audio attempts use their
      // unique token so rollback only reverts positions written by that attempt.
      _lastPositionWriter[trackId] = writerToken;
      debugPrint('تم تحديث موضع التوقف: $position ثانية');
    });
  }

  /// Writes playback history and returns ownership of the history fields.
  Future<PodcastModel?> recordPlaybackHistory(
    PodcastModel episode, {
    required Object ownerToken,
    int? lastPositionOverride,
    bool Function()? canWrite,
  }) {
    return _withEpisodeWriteLock(episode.trackId, () async {
      if (canWrite != null && !canWrite()) return null;
      final previous = readEpisodeRecord(episode.trackId);
      final updated = await _upsertEpisodeUnlocked(
        episode,
        lastPlayedAt: DateTime.now(),
        lastPosition: lastPositionOverride,
        kind: EpisodeMutationKind.playbackHistory,
      );
      (_playbackHistoryOwners[episode.trackId] ??= []).add(
        _PlaybackHistoryFrame(ownerToken: ownerToken, previous: previous),
      );
      if (lastPositionOverride != null) {
        _lastPositionWriter[episode.trackId] = ownerToken;
      }
      return updated;
    });
  }

  /// Updates only the cache path on the latest record, never lastPosition.
  Future<bool> updateCachedAudioPath(
    String trackId,
    String cachedAudioPath, {
    required bool Function() canWrite,
    required Object playbackOwnerToken,
  }) {
    return _withEpisodeWriteLock(trackId, () async {
      if (!identical(
            _currentHistoryFrame(trackId)?.ownerToken,
            playbackOwnerToken,
          ) ||
          !canWrite()) {
        return false;
      }
      final existing = readEpisodeRecord(trackId);
      if (existing == null) return false;
      final updated = existing.copyWith(
        cachedAudioPath: cachedAudioPath,
        lastModified: DateTime.now(),
      );
      await writeEpisodeRecord(
        trackId,
        updated,
        kind: EpisodeMutationKind.cachedAudioPath,
      );
      if (!canWrite()) {
        // Disposal/failure can happen while the backend write is in flight.
        // The lock still excludes newer owners, so compensating to the previous
        // cache path cannot overwrite another same-track mutation.
        await writeEpisodeRecord(
          trackId,
          existing.copyWith(cachedAudioPath: existing.cachedAudioPath),
          kind: EpisodeMutationKind.cachedAudioPathRollback,
        );
        return false;
      }
      return true;
    });
  }

  /// Reverts only fields still owned by the failed playback attempt.
  Future<bool> rollbackPlaybackHistory(
    String trackId, {
    required Object ownerToken,
    bool Function()? canWrite,
    Object? restoreOwnerToken,
  }) {
    return _withEpisodeWriteLock(trackId, () async {
      final frames = _playbackHistoryOwners[trackId];
      if (frames == null || frames.isEmpty) return false;
      final ownerIndex = frames.indexWhere(
        (item) => identical(item.ownerToken, ownerToken),
      );
      if (ownerIndex < 0) return false;
      if (ownerIndex != frames.length - 1) {
        // This failed attempt was superseded before it could restore. Keep
        // its frame so the next rollback can unwind it in stack order.
        frames[ownerIndex].deferredRollback = true;
        return false;
      }
      final frame = frames.last;
      final latest = readEpisodeRecord(trackId);
      if (latest == null) return false;
      if (canWrite != null && !canWrite()) {
        frame.deferredRollback = true;
        return false;
      }

      if (restoreOwnerToken != null && frames.length == 1) {
        // The restored same-track attempt never recorded its own frame. Hand
        // ownership back without discarding a still-useful history record.
        frame.ownerToken = restoreOwnerToken;
        if (_lastPositionWriter.containsKey(trackId) &&
            identical(_lastPositionWriter[trackId], ownerToken)) {
          _lastPositionWriter[trackId] = restoreOwnerToken;
        }
        return true;
      }

      Future<void> revertTopFrame() async {
        final current = readEpisodeRecord(trackId);
        if (current == null) return;
        final reverting = frames.last;
        final previousRecord = reverting.previous;
        final positionOwned =
            _lastPositionWriter.containsKey(trackId) &&
            identical(_lastPositionWriter[trackId], reverting.ownerToken);
        final claimedByOtherFeature =
            _nonPlaybackRecordClaims.contains(trackId) ||
            current.isDownloaded ||
            current.localFilePath != null ||
            current.cachedAudioPath != null ||
            hasFavoriteEpisodeClaim(trackId) ||
            (_lastPositionWriter.containsKey(trackId) && !positionOwned);

        if (previousRecord == null && !claimedByOtherFeature) {
          await deleteEpisodeRecord(trackId);
        } else {
          var restored = current.copyWith(
            lastPlayedAt: previousRecord?.lastPlayedAt,
          );
          if (positionOwned) {
            restored = restored.copyWith(
              lastPosition: previousRecord?.lastPosition ?? 0,
            );
          }
          await writeEpisodeRecord(
            trackId,
            restored,
            kind: EpisodeMutationKind.rollback,
          );
        }
        frames.removeLast();
        if (frames.isEmpty) {
          _playbackHistoryOwners.remove(trackId);
        }
        if (positionOwned) {
          if (frames.isEmpty) {
            _lastPositionWriter.remove(trackId);
          } else {
            // The previous frame owns the history state now exposed.
            _lastPositionWriter[trackId] = frames.last.ownerToken;
          }
        }
      }

      await revertTopFrame();
      while (frames.isNotEmpty && frames.last.deferredRollback) {
        if (canWrite != null && !canWrite()) break;
        await revertTopFrame();
      }

      if (restoreOwnerToken != null &&
          frames.isEmpty &&
          readEpisodeRecord(trackId) != null) {
        // A restored same-track attempt had no surviving frame. Retain a
        // conservative ownership frame so its later position saves are valid.
        final current = readEpisodeRecord(trackId);
        frames.add(
          _PlaybackHistoryFrame(
            ownerToken: restoreOwnerToken,
            previous: current,
          ),
        );
        _playbackHistoryOwners[trackId] = frames;
        if (!_lastPositionWriter.containsKey(trackId)) {
          _lastPositionWriter[trackId] = restoreOwnerToken;
        }
      }
      return true;
    });
  }

  // ==================== [ قسم المفضلة ] ====================

  Future<void> addToFavorites(PodcastModel podcast) async {
    await upsertEpisode(podcast);
    await _favoritesIndexBox.put(podcast.trackId, true);
    debugPrint('تمت الإضافة: ${podcast.trackName}');
  }

  Future<void> removeFromFavorites(String trackId) async {
    await _favoritesIndexBox.delete(trackId);
    debugPrint('تمت الإزالة: $trackId');
  }

  bool isFavorite(String trackId) => _favoritesIndexBox.containsKey(trackId);

  List<PodcastModel> getAllFavorites() {
    try {
      final ids = _favoritesIndexBox.keys.cast<String>();
      final favorites = ids
          .map(readEpisodeRecord)
          .whereType<PodcastModel>()
          .toList();
      favorites.sort((a, b) => b.lastModified.compareTo(a.lastModified));
      debugPrint('تم جلب ${favorites.length} عنصر من المفضلة');
      return favorites;
    } catch (e) {
      debugPrint('خطأ في جلب المفضلة: $e');
      return [];
    }
  }

  // ==================== [ قسم اشتراكات القنوات ] ==================== (بدون تغيير)

  Box<String> get _subscriptionsBox {
    if (!Hive.isBoxOpen(_subscriptionsBoxName)) {
      Hive.openBox<String>(_subscriptionsBoxName);
    }
    return Hive.box<String>(_subscriptionsBoxName);
  }

  Future<void> subscribeToChannel(String collectionId) async {
    await _subscriptionsBox.put(collectionId, collectionId);
  }

  Future<void> unsubscribeFromChannel(String collectionId) async {
    await _subscriptionsBox.delete(collectionId);
  }

  bool isSubscribed(String collectionId) {
    return _subscriptionsBox.containsKey(collectionId);
  }

  List<String> getAllSubscribedIds() {
    return _subscriptionsBox.values.toList();
  }

  // ==================== [ قسم آخر الاستماع ] ====================
  // لم يعد صندوقاً منفصلاً — مجرد فلترة على episodesBox حسب lastPlayedAt

  Future<void> saveRecentlyPlayed(PodcastModel podcast) async {
    await upsertEpisode(podcast, lastPlayedAt: DateTime.now());
    debugPrint('تم حفظ حلقة في آخر الاستماع: ${podcast.trackName}');
  }

  List<PodcastModel> getRecentlyPlayed() {
    try {
      final played = readAllEpisodeRecords()
          .where((e) => e.lastPlayedAt != null)
          .toList();
      played.sort((a, b) => b.lastPlayedAt!.compareTo(a.lastPlayedAt!));
      debugPrint('تم جلب ${played.length} حلقة من آخر الاستماع');
      return played.take(10).toList();
    } catch (e) {
      debugPrint('خطأ في جلب آخر الاستماع: $e');
      return [];
    }
  }

  // ==================== [ قسم التحميلات ] ====================
  // لم يعد صندوقاً منفصلاً — مجرد فلترة على episodesBox حسب isDownloaded

  Future<void> saveDownload(
    PodcastModel episode, {
    required String localFilePath,
  }) async {
    await upsertEpisode(
      episode,
      localFilePath: localFilePath,
      isDownloaded: true,
      downloadedAt: DateTime.now(),
    );
    debugPrint('تم حفظ التحميل: ${episode.trackName}');
  }

  Future<void> deleteDownload(String trackId) {
    return _withEpisodeWriteLock(trackId, () async {
      final existing = readEpisodeRecord(trackId);
      if (existing == null) return;

      // نبني سجلاً جديداً مباشرة (وليس copyWith) لأننا نحتاج تفريغ localFilePath فعلياً
      final cleared = PodcastModel(
        trackId: existing.trackId,
        trackName: existing.trackName,
        artistName: existing.artistName,
        artworkUrl100: existing.artworkUrl100,
        previewUrl: existing.previewUrl,
        localFilePath: null,
        cachedAudioPath: existing.cachedAudioPath,
        lastPosition: existing.lastPosition,
        lastModified: DateTime.now(),
        isDownloaded: false,
        lastPlayedAt: existing.lastPlayedAt,
        downloadedAt: null,
      );
      await writeEpisodeRecord(
        trackId,
        cleared,
        kind: EpisodeMutationKind.deleteDownload,
      );
      debugPrint('تم حذف التحميل: $trackId');
    });
  }

  List<PodcastModel> getAllDownloads() {
    try {
      final downloads = readAllEpisodeRecords()
          .where((e) => e.isDownloaded)
          .toList();
      downloads.sort(
        (a, b) => (b.downloadedAt ?? b.lastModified).compareTo(
          a.downloadedAt ?? a.lastModified,
        ),
      );
      debugPrint('تم جلب ${downloads.length} تحميل');
      return downloads;
    } catch (e) {
      debugPrint('خطأ في جلب التحميلات: $e');
      return [];
    }
  }

  Future<bool> isDownloaded(String trackId) async {
    return readEpisodeRecord(trackId)?.isDownloaded ?? false;
  }
}
