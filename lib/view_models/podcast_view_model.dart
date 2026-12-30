import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../data/repositories/podcast_repository.dart';
import '../data/repositories/channel_repository.dart';
import '../data/models/channel_model.dart';
import '../data/models/podcast_model.dart';
import '../core/state/api_response.dart';
import '../core/services/audio_player_service.dart';
import '../core/services/network_service.dart';
import '../providers/app_providers.dart';

const Object _unset = Object();

// كلاس لحالة الصفحة الرئيسية
class HomeDataState {
  final List<PodcastModel> topEpisodes;
  final List<ChannelModel> topChannels;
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
    List<ChannelModel>? topChannels,
    List<PodcastModel>? recentlyPlayed,
    bool? isLoading,
    Object? error = _unset,
    bool? isOffline,
  }) {
    return HomeDataState(
      topEpisodes: topEpisodes ?? this.topEpisodes,
      topChannels: topChannels ?? this.topChannels,
      recentlyPlayed: recentlyPlayed ?? this.recentlyPlayed,
      isLoading: isLoading ?? this.isLoading,
      error: identical(error, _unset) ? this.error : error as String?,
      isOffline: isOffline ?? this.isOffline,
    );
  }
}

final podcastViewModelProvider =
    StateNotifierProvider<PodcastViewModel, ApiResponse<List<PodcastModel>>>((
      ref,
    ) {
      return PodcastViewModel(ref.watch(podcastRepositoryProvider));
    });

final podcastSearchSessionProvider = StateNotifierProvider.autoDispose
    .family<PodcastViewModel, ApiResponse<List<PodcastModel>>, Object>(
      (ref, _) => PodcastViewModel(ref.watch(podcastRepositoryProvider)),
    );

final homeDataProvider = StateNotifierProvider<HomeDataNotifier, HomeDataState>(
  (ref) {
    return HomeDataNotifier(
      ref.watch(podcastRepositoryProvider),
      ref.watch(channelRepositoryProvider),
      ref.watch(networkServiceProvider),
    );
  },
);

final networkStatusProvider = StreamProvider<bool>((ref) {
  return ref.watch(networkServiceProvider).connectionStream;
});

class HomeDataNotifier extends StateNotifier<HomeDataState> {
  final PodcastRepository _repository;
  final ChannelRepository _channelRepository;
  final NetworkService _networkService;

  HomeDataNotifier(
    this._repository,
    this._channelRepository,
    this._networkService,
  ) : super(HomeDataState()) {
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
      final (topEpisodes, topChannels, recentlyPlayed) = await (
        _repository.getTopEpisodes(limit: 10),
        _channelRepository.getTopChannels(),
        _repository.getRecentlyPlayed(),
      ).wait;

      await _repository.cacheHomeData(topEpisodes, topChannels);

      state = state.copyWith(
        topEpisodes: topEpisodes,
        topChannels: topChannels,
        recentlyPlayed: recentlyPlayed,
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

class PodcastViewModel extends StateNotifier<ApiResponse<List<PodcastModel>>> {
  final PodcastRepository _repository;
  int _requestGeneration = 0;

  PodcastViewModel(this._repository)
    : super(const ApiResponse<List<PodcastModel>>.completed(<PodcastModel>[]));

  String _getUserFriendlyMessage(String errorMessage) {
    if (errorMessage.contains('connection') ||
        errorMessage.contains('Network') ||
        errorMessage.contains('DioException')) {
      return 'لا يوجد اتصال بالإنترنت، تأكد من شبكتك وحاول مرة أخرى';
    } else if (errorMessage.contains('timeout')) {
      return 'الاتصال بطيء جداً، حاول مرة أخرى لاحقاً';
    } else if (errorMessage.contains('500') ||
        errorMessage.contains('server')) {
      return 'عذراً، الخادم لا يعمل حالياً، نحن نعمل على إصلاح المشكلة';
    } else if (errorMessage.contains('404')) {
      return 'لا توجد نتائج مطابقة للبحث';
    } else {
      return 'حدث خطأ غير متوقع، حاول مرة أخرى';
    }
  }

  Future<void> search(String query) async {
    final normalizedQuery = query.trim();
    if (normalizedQuery.isEmpty) {
      resetSearch();
      return;
    }
    final requestGeneration = ++_requestGeneration;
    state = const ApiResponse<List<PodcastModel>>.loading();
    try {
      debugPrint('جاري البحث عن البودكاست: $normalizedQuery');
      final results = await _repository.fetchPodcastResults(normalizedQuery);
      if (!mounted || requestGeneration != _requestGeneration) return;
      state = ApiResponse<List<PodcastModel>>.completed(results);
    } catch (e) {
      if (!mounted || requestGeneration != _requestGeneration) return;
      debugPrint('حدث خطأ أثناء جلب البيانات: $e');
      final friendlyMessage = _getUserFriendlyMessage(e.toString());
      state = ApiResponse<List<PodcastModel>>.error(friendlyMessage);
    }
  }

  void resetSearch() {
    _requestGeneration++;
    if (!mounted) return;
    state = const ApiResponse<List<PodcastModel>>.completed(<PodcastModel>[]);
  }
}

/// Read-only access to the service-owned committed playback notifier.
///
/// This provider does not subscribe to or copy the snapshot. Widgets own their
/// listeners (for example through a selector) and dispose them with the widget.
final playbackStateListenableProvider =
    Provider<ValueListenable<PlaybackSnapshot>>((ref) {
      return ref.watch(audioPlayerServiceProvider).playbackState;
    });
