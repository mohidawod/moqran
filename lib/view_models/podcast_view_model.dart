import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:just_audio/just_audio.dart';
import '../data/repositories/podcast_repository.dart';
import '../data/models/podcast_model.dart';
import '../core/services/network_service.dart';
import '../providers/app_providers.dart';

enum Status { loading, error, completed }

class ApiResponse<T> {
  Status status;
  T? data;
  String? message;

  ApiResponse.loading() : status = Status.loading;
  ApiResponse.completed(this.data) : status = Status.completed;
  ApiResponse.error(this.message) : status = Status.error;
}

// كلاس لحالة الصفحة الرئيسية
class HomeDataState {
  final List<PodcastModel> topEpisodes;
  final List<PodcastModel> topChannels;
  final List<PodcastModel> recentlyPlayed;
  final bool isLoading;
  final String? error;
  final bool isOffline;

  HomeDataState({
    this.topEpisodes = const [],
    this.topChannels = const [],
    this.recentlyPlayed = const [],
    this.isLoading = false,
    this.error,
    this.isOffline = false,
  });

  HomeDataState copyWith({
    List<PodcastModel>? topEpisodes,
    List<PodcastModel>? topChannels,
    List<PodcastModel>? recentlyPlayed,
    bool? isLoading,
    String? error,
    bool? isOffline,
  }) {
    return HomeDataState(
      topEpisodes: topEpisodes ?? this.topEpisodes,
      topChannels: topChannels ?? this.topChannels,
      recentlyPlayed: recentlyPlayed ?? this.recentlyPlayed,
      isLoading: isLoading ?? this.isLoading,
      error: error ?? this.error,
      isOffline: isOffline ?? this.isOffline,
    );
  }
}

final podcastViewModelProvider = StateNotifierProvider<PodcastViewModel, ApiResponse<List<dynamic>>>((ref) {
  return PodcastViewModel(ref.watch(podcastRepositoryProvider));
});

final homeDataProvider = StateNotifierProvider<HomeDataNotifier, HomeDataState>((ref) {
  return HomeDataNotifier(
    ref.watch(podcastRepositoryProvider),
    ref.watch(networkServiceProvider),
  );
});

final networkStatusProvider = StreamProvider<bool>((ref) {
  return ref.watch(networkServiceProvider).connectionStream;
});

class HomeDataNotifier extends StateNotifier<HomeDataState> {
  final PodcastRepository _repository;
  final NetworkService _networkService;

  HomeDataNotifier(this._repository, this._networkService) : super(HomeDataState()) {
    _init();
  }

  Future<void> _init() async {
    await _networkService.initialize();
    await loadHomeData();
  }

  Future<void> loadHomeData({bool forceRefresh = false}) async {
    state = state.copyWith(isLoading: true, error: null);
    
    final isConnected = await _networkService.checkConnection();
    
    if (!isConnected && !forceRefresh) {
      debugPrint('وضع غير متصل - جلب البيانات من الكاش');
      final cachedData = await _repository.getCachedHomeData();
      final recentlyPlayed = await _repository.getRecentlyPlayed();
      
      state = state.copyWith(
        topEpisodes: cachedData.topEpisodes,
        topChannels: cachedData.topChannels,
        recentlyPlayed: recentlyPlayed,
        isLoading: false,
        isOffline: true,
      );
      return;
    }
    
    try {
      debugPrint('وضع متصل - جلب البيانات من الإنترنت');
      final results = await Future.wait([
        _repository.getTopEpisodes(limit: 10),
        _repository.getTopChannels(limit: 10),
        _repository.getRecentlyPlayed(),
      ]);
      
      await _repository.cacheHomeData(results[0], results[1]);
      
      state = state.copyWith(
        topEpisodes: results[0],
        topChannels: results[1],
        recentlyPlayed: results[2],
        isLoading: false,
        isOffline: false,
      );
    } catch (e) {
      debugPrint('فشل جلب البيانات: $e - استخدام الكاش');
      final cachedData = await _repository.getCachedHomeData();
      final recentlyPlayed = await _repository.getRecentlyPlayed();
      
      state = state.copyWith(
        topEpisodes: cachedData.topEpisodes,
        topChannels: cachedData.topChannels,
        recentlyPlayed: recentlyPlayed,
        isLoading: false,
        error: cachedData.topEpisodes.isEmpty ? 'لا توجد بيانات مخزنة' : null,
        isOffline: true,
      );
    }
  }

  Future<void> refresh() async {
    await loadHomeData(forceRefresh: true);
  }
  
  Future<void> saveToRecentlyPlayed(PodcastModel podcast) async {
    await _repository.saveRecentlyPlayed(podcast);
    await loadHomeData();
  }
  
  Future<void> updatePlaybackPosition(String trackId, int position) async {
    await _repository.updateLastPosition(trackId, position);
  }
}

class PodcastViewModel extends StateNotifier<ApiResponse<List<dynamic>>> {
  final PodcastRepository _repository;

  PodcastViewModel(this._repository) : super(ApiResponse.completed([]));

  String _getUserFriendlyMessage(String errorMessage) {
    if (errorMessage.contains('connection') || errorMessage.contains('Network') || errorMessage.contains('DioException')) {
      return 'لا يوجد اتصال بالإنترنت، تأكد من شبكتك وحاول مرة أخرى';
    } else if (errorMessage.contains('timeout')) {
      return 'الاتصال بطيء جداً، حاول مرة أخرى لاحقاً';
    } else if (errorMessage.contains('500') || errorMessage.contains('server')) {
      return 'عذراً، الخادم لا يعمل حالياً، نحن نعمل على إصلاح المشكلة';
    } else if (errorMessage.contains('404')) {
      return 'لا توجد نتائج مطابقة للبحث';
    } else {
      return 'حدث خطأ غير متوقع، حاول مرة أخرى';
    }
  }

  Future<void> search(String query) async {
    state = ApiResponse.loading();
    try {
      debugPrint('جاري البحث عن البودكاست: $query');
      final results = await _repository.fetchPodcastResults(query);
      state = ApiResponse.completed(results);
    } catch (e) {
      debugPrint('حدث خطأ أثناء جلب البيانات: $e');
      final friendlyMessage = _getUserFriendlyMessage(e.toString());
      state = ApiResponse.error(friendlyMessage);
    }
  }
}

final currentPodcastProvider = StateProvider<dynamic>((ref) => null);

final playerStateStreamProvider = StreamProvider<PlayerState>((ref) {
  return ref.watch(audioPlayerServiceProvider).player.playerStateStream;
});
