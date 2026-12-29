import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../data/models/channel_episodes.dart';
import '../data/models/podcast_model.dart';
import '../data/repositories/channel_repository.dart';
import '../providers/app_providers.dart';

class ChannelEpisodesState {
  ChannelEpisodesState({
    required List<PodcastModel> episodes,
    required this.source,
    required this.isStale,
    required this.cacheReadFailed,
    required this.cacheWriteFailed,
  }) : episodes = List.unmodifiable(episodes);

  factory ChannelEpisodesState.fromResult(ChannelEpisodesResult result) {
    return ChannelEpisodesState(
      episodes: result.episodes,
      source: result.source,
      isStale: result.isStale,
      cacheReadFailed: result.cacheReadFailed,
      cacheWriteFailed: result.cacheWriteFailed,
    );
  }

  final List<PodcastModel> episodes;
  final ChannelEpisodesResultSource source;
  final bool isStale;
  final bool cacheReadFailed;
  final bool cacheWriteFailed;
}

final channelEpisodesProvider = StateNotifierProvider.autoDispose
    .family<
      ChannelEpisodesController,
      AsyncValue<ChannelEpisodesState>,
      String
    >(
      (ref, collectionId) => ChannelEpisodesController(
        ref.watch(channelRepositoryProvider),
        collectionId,
      ),
    );

class ChannelEpisodesController
    extends StateNotifier<AsyncValue<ChannelEpisodesState>> {
  ChannelEpisodesController(this._repository, String collectionId)
    : collectionId = collectionId.trim(),
      super(const AsyncLoading()) {
    _initialRequest = load();
  }

  final ChannelRepository _repository;
  final String collectionId;
  late final Future<void> _initialRequest;
  Future<void>? _inFlight;
  bool _inFlightForceRefresh = false;
  int _requestGeneration = 0;

  Future<void> get ready => _initialRequest;

  Future<void> load({bool forceRefresh = false}) {
    if (!mounted) return Future<void>.value();
    final active = _inFlight;
    if (active != null && (!forceRefresh || _inFlightForceRefresh)) {
      return active;
    }

    final generation = ++_requestGeneration;
    _inFlightForceRefresh = forceRefresh;
    state = const AsyncLoading();

    late final Future<void> operation;
    operation = _load(generation, forceRefresh).whenComplete(() {
      if (identical(_inFlight, operation)) {
        _inFlight = null;
        _inFlightForceRefresh = false;
      }
    });
    _inFlight = operation;
    return operation;
  }

  Future<void> retry() => load(forceRefresh: true);

  Future<void> _load(int generation, bool forceRefresh) async {
    try {
      final result = await _repository.getChannelEpisodes(
        collectionId,
        forceRefresh: forceRefresh,
      );
      if (!mounted || generation != _requestGeneration) return;
      state = AsyncData(ChannelEpisodesState.fromResult(result));
    } on ChannelEpisodesException catch (error, stackTrace) {
      if (!mounted || generation != _requestGeneration) return;
      state = AsyncError(error, stackTrace);
    } catch (error, stackTrace) {
      if (!mounted || generation != _requestGeneration) return;
      state = AsyncError(
        ChannelEpisodesException(
          ChannelEpisodesFailureKind.invalidAppleResponse,
          'Unable to load verified channel episodes.',
          cause: error,
        ),
        stackTrace,
      );
    }
  }
}
