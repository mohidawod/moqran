import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter/foundation.dart';
import 'package:moqran/core/services/hive_service.dart';
import 'package:moqran/data/models/podcast_model.dart';
import 'app_providers.dart';

final favoritesNotifierProvider = StateNotifierProvider<FavoritesNotifier, List<PodcastModel>>((ref) {
  return FavoritesNotifier(hiveService: ref.watch(hiveServiceProvider));
});

class FavoritesNotifier extends StateNotifier<List<PodcastModel>> {
  final HiveService _hiveService;

  FavoritesNotifier({required HiveService hiveService}) : _hiveService = hiveService, super([]) {
    _loadFavorites();
  }

  void _loadFavorites() {
    try {
      state = _hiveService.getAllFavorites();
      debugPrint('🔄 Provider: تم تحميل ${state.length} عنصر من المفضلة');
    } catch (e) {
      debugPrint('⚠️ Provider: خطأ في تحميل المفضلة - $e');
      state = [];
    }
  }

  Future<void> toggleFavorite(PodcastModel podcast) async {
    debugPrint('🔄 بدء تبديل حالة الإعجاب: ${podcast.trackName}');
    
    if (_hiveService.isFavorite(podcast.trackId)) {
      debugPrint('❌ إزالة من المفضلة');
      await _hiveService.removeFromFavorites(podcast.trackId);
    } else {
      debugPrint('✅ إضافة إلى المفضلة');
      await _hiveService.addToFavorites(podcast);
    }
    
    // تحديث الحالة مباشرة بعد إتمام الكتابة في Hive (تمت إزالة التأخير الزائد)
    state = _hiveService.getAllFavorites();
    debugPrint('📊 Provider: تم تحديث الحالة - الآن ${state.length} عنصر');
  }

  bool isPodcastFavorite(String trackId) {
    return _hiveService.isFavorite(trackId);
  }
}
