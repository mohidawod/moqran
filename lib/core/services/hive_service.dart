import 'package:hive_flutter/hive_flutter.dart';
import 'package:flutter/foundation.dart';
import 'package:moqran/data/models/channel_model.dart';
import 'package:moqran/data/models/podcast_model.dart';

/// خدمة مركزية للتخزين المحلي.
/// كل بيانات الحلقة (تشغيل / تحميل / مفضلة) تُخزَّن في مكان واحد: episodesBox.
/// الصناديق الأخرى (favorites_index) تحتفظ فقط بمعرّفات (trackId) كفهرس.
class HiveService {
  static const String _episodesBoxName = 'episodes_box';
  static const String _favoritesIndexBoxName = 'favorites_index';
  static const String _subscriptionsBoxName = 'subscribed_channels';
  static const String _settingsBoxName = 'settings';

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

  Box<bool> get _favoritesIndexBox {
    if (!Hive.isBoxOpen(_favoritesIndexBoxName)) {
      Hive.openBox<bool>(_favoritesIndexBoxName);
    }
    return Hive.box<bool>(_favoritesIndexBoxName);
  }

  /// يحفظ/يحدّث سجل حلقة، بدمج القيم الجديدة فوق أي سجل موجود مسبقاً.
  Future<PodcastModel> upsertEpisode(
    PodcastModel episode, {
    int? lastPosition,
    String? cachedAudioPath,
    String? localFilePath,
    bool? isDownloaded,
    DateTime? lastPlayedAt,
    DateTime? downloadedAt,
  }) async {
    final existing = episodesBox.get(episode.trackId);
    final base = existing ?? episode;

    final updated = base.copyWith(
      trackName: episode.trackName,
      artistName: episode.artistName,
      artworkUrl100:
          episode.artworkUrl100.isNotEmpty ? episode.artworkUrl100 : base.artworkUrl100,
      previewUrl: episode.previewUrl.isNotEmpty ? episode.previewUrl : base.previewUrl,
      lastPosition: lastPosition ?? base.lastPosition,
      cachedAudioPath: cachedAudioPath ?? base.cachedAudioPath,
      localFilePath: localFilePath ?? base.localFilePath,
      isDownloaded: isDownloaded ?? base.isDownloaded,
      lastPlayedAt: lastPlayedAt ?? base.lastPlayedAt,
      downloadedAt: downloadedAt ?? base.downloadedAt,
      lastModified: DateTime.now(),
    );

    await episodesBox.put(episode.trackId, updated);
    return updated;
  }

  PodcastModel? getEpisode(String trackId) => episodesBox.get(trackId);

  Future<void> updateLastPosition(String trackId, int position) async {
    final existing = episodesBox.get(trackId);
    if (existing == null) {
      debugPrint('تجاهل تحديث الموضع: لا يوجد سجل للحلقة $trackId بعد');
      return;
    }
    await episodesBox.put(
      trackId,
      existing.copyWith(lastPosition: position, lastModified: DateTime.now()),
    );
    debugPrint('تم تحديث موضع التوقف: $position ثانية');
  }

  /// Restores the exact episode record captured before a late playback failure.
  Future<void> restoreEpisodeAfterFailedPlayback(
    String trackId,
    PodcastModel? previousRecord,
  ) async {
    if (previousRecord == null) {
      await episodesBox.delete(trackId);
    } else {
      await episodesBox.put(trackId, previousRecord);
    }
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
          .map((id) => episodesBox.get(id))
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
      final played = episodesBox.values.where((e) => e.lastPlayedAt != null).toList();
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

  Future<void> saveDownload(PodcastModel episode, {required String localFilePath}) async {
    await upsertEpisode(
      episode,
      localFilePath: localFilePath,
      isDownloaded: true,
      downloadedAt: DateTime.now(),
    );
    debugPrint('تم حفظ التحميل: ${episode.trackName}');
  }

  Future<void> deleteDownload(String trackId) async {
    final existing = episodesBox.get(trackId);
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
    await episodesBox.put(trackId, cleared);
    debugPrint('تم حذف التحميل: $trackId');
  }

  List<PodcastModel> getAllDownloads() {
    try {
      final downloads = episodesBox.values.where((e) => e.isDownloaded).toList();
      downloads.sort((a, b) =>
          (b.downloadedAt ?? b.lastModified).compareTo(a.downloadedAt ?? a.lastModified));
      debugPrint('تم جلب ${downloads.length} تحميل');
      return downloads;
    } catch (e) {
      debugPrint('خطأ في جلب التحميلات: $e');
      return [];
    }
  }

  Future<bool> isDownloaded(String trackId) async {
    return episodesBox.get(trackId)?.isDownloaded ?? false;
  }
}
