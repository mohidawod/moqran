import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../data/models/channel_model.dart';
import '../data/repositories/channel_repository.dart';
import '../providers/app_providers.dart';

class ChannelSubscriptionState {
  ChannelSubscriptionState({
    List<ChannelModel> channels = const [],
    Set<String> legacyIds = const {},
    Set<String> pendingIds = const {},
  }) : channels = List.unmodifiable(channels),
       legacyIds = Set.unmodifiable(legacyIds),
       pendingIds = Set.unmodifiable(pendingIds);

  final List<ChannelModel> channels;
  final Set<String> legacyIds;
  final Set<String> pendingIds;

  bool isSubscribed(String collectionId) {
    if (collectionId.trim().isEmpty) return false;
    return legacyIds.contains(collectionId) ||
        channels.any((channel) => channel.collectionId == collectionId);
  }

  bool isPending(String collectionId) => pendingIds.contains(collectionId);

  ChannelSubscriptionState copyWith({
    List<ChannelModel>? channels,
    Set<String>? legacyIds,
    Set<String>? pendingIds,
  }) {
    return ChannelSubscriptionState(
      channels: channels ?? this.channels,
      legacyIds: legacyIds ?? this.legacyIds,
      pendingIds: pendingIds ?? this.pendingIds,
    );
  }
}

final channelSubscriptionProvider =
    StateNotifierProvider<
      ChannelSubscriptionController,
      AsyncValue<ChannelSubscriptionState>
    >(
      (ref) =>
          ChannelSubscriptionController(ref.watch(channelRepositoryProvider)),
    );

final subscribedChannelsProvider = Provider<AsyncValue<List<ChannelModel>>>(
  (ref) => ref
      .watch(channelSubscriptionProvider)
      .whenData((state) => state.channels),
);

class ChannelSubscriptionController
    extends StateNotifier<AsyncValue<ChannelSubscriptionState>> {
  ChannelSubscriptionController(this._repository)
    : super(const AsyncLoading()) {
    _initialLoad = reload();
  }

  final ChannelRepository _repository;
  final Map<String, Future<void>> _pendingOperations = {};
  late final Future<void> _initialLoad;

  Future<void> get ready => _initialLoad;

  bool isSubscribed(String collectionId) {
    return state.asData?.value.isSubscribed(collectionId) ?? false;
  }

  bool isPending(String collectionId) {
    return state.asData?.value.isPending(collectionId) ?? false;
  }

  Future<void> reload() async {
    if (!mounted) return;
    state = const AsyncLoading();
    try {
      final (channels, legacyIds) = await (
        _repository.getSubscribedChannels(),
        _repository.getLegacySubscribedChannelIds(),
      ).wait;
      if (!mounted) return;
      state = AsyncData(
        ChannelSubscriptionState(channels: channels, legacyIds: legacyIds),
      );
    } catch (error, stackTrace) {
      if (!mounted) return;
      state = AsyncError(error, stackTrace);
    }
  }

  Future<void> subscribeToChannel(ChannelModel channel) {
    _validateId(channel.collectionId);
    return _runOperation(
      channel.collectionId,
      action: () => _repository.subscribeToChannel(channel),
      onSuccess: (current) {
        final channels = List<ChannelModel>.of(current.channels);
        final index = channels.indexWhere(
          (item) => item.collectionId == channel.collectionId,
        );
        if (index == -1) {
          channels.add(channel);
        } else {
          channels[index] = channel;
        }
        return current.copyWith(channels: channels);
      },
    );
  }

  Future<void> unsubscribeFromChannel(String collectionId) {
    _validateId(collectionId);
    return _runOperation(
      collectionId,
      action: () => _repository.unsubscribeFromChannel(collectionId),
      onSuccess: (current) {
        return current.copyWith(
          channels: current.channels
              .where((channel) => channel.collectionId != collectionId)
              .toList(),
          legacyIds: Set<String>.of(current.legacyIds)..remove(collectionId),
        );
      },
    );
  }

  Future<void> _runOperation(
    String collectionId, {
    required Future<void> Function() action,
    required ChannelSubscriptionState Function(ChannelSubscriptionState current)
    onSuccess,
  }) {
    final existing = _pendingOperations[collectionId];
    if (existing != null) return existing;

    late final Future<void> operation;
    operation =
        _performOperation(
          collectionId,
          action: action,
          onSuccess: onSuccess,
        ).whenComplete(() {
          if (identical(_pendingOperations[collectionId], operation)) {
            _pendingOperations.remove(collectionId);
          }
        });
    _pendingOperations[collectionId] = operation;
    return operation;
  }

  Future<void> _performOperation(
    String collectionId, {
    required Future<void> Function() action,
    required ChannelSubscriptionState Function(ChannelSubscriptionState current)
    onSuccess,
  }) async {
    await _ensureLoaded();
    if (!mounted) return;
    final current = state.asData?.value;
    if (current == null) {
      throw StateError('Channel subscriptions are not available.');
    }
    state = AsyncData(
      current.copyWith(pendingIds: {...current.pendingIds, collectionId}),
    );

    try {
      await action();
    } catch (_) {
      if (mounted) {
        final latest = state.asData?.value ?? current;
        state = AsyncData(
          latest.copyWith(
            pendingIds: Set<String>.of(latest.pendingIds)..remove(collectionId),
          ),
        );
      }
      rethrow;
    }

    if (!mounted) return;
    final latest = state.asData?.value ?? current;
    final updated = onSuccess(latest);
    state = AsyncData(
      updated.copyWith(
        pendingIds: Set<String>.of(updated.pendingIds)..remove(collectionId),
      ),
    );
  }

  Future<void> _ensureLoaded() async {
    if (state.asData?.value != null) return;
    await _initialLoad;
    if (state.asData?.value == null) {
      throw StateError('Channel subscriptions could not be loaded.');
    }
  }

  void _validateId(String collectionId) {
    if (collectionId.trim().isEmpty) {
      throw ArgumentError.value(
        collectionId,
        'collectionId',
        'Channel collectionId must not be empty',
      );
    }
  }
}
