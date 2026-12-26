import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter/foundation.dart';
import '../data/repositories/channel_repository.dart';
import '../data/models/channel_model.dart';
import '../core/state/api_response.dart';
import '../providers/app_providers.dart';

final channelViewModelProvider =
    StateNotifierProvider<ChannelViewModel, ApiResponse<List<ChannelModel>>>((
      ref,
    ) {
      return ChannelViewModel(ref.watch(channelRepositoryProvider));
    });

final channelSearchSessionProvider = StateNotifierProvider.autoDispose
    .family<ChannelViewModel, ApiResponse<List<ChannelModel>>, Object>(
      (ref, _) => ChannelViewModel(ref.watch(channelRepositoryProvider)),
    );

class ChannelViewModel extends StateNotifier<ApiResponse<List<ChannelModel>>> {
  final ChannelRepository _repository;
  int _requestGeneration = 0;

  ChannelViewModel(this._repository)
    : super(const ApiResponse<List<ChannelModel>>.completed(<ChannelModel>[]));

  String _getUserFriendlyMessage(String errorMessage) {
    if (errorMessage.contains('connection') ||
        errorMessage.contains('Network') ||
        errorMessage.contains('DioException')) {
      return '📡 لا يوجد اتصال بالإنترنت\nتأكد من شبكتك وحاول مرة أخرى';
    } else if (errorMessage.contains('timeout')) {
      return '⏱️ الاتصال بطيء جداً\nحاول مرة أخرى لاحقاً';
    } else if (errorMessage.contains('500') ||
        errorMessage.contains('server')) {
      return '⚠️ عذراً، الخادم لا يعمل حالياً\nنحن نعمل على إصلاح المشكلة';
    } else if (errorMessage.contains('404')) {
      return '🔍 لا توجد نتائج مطابقة للبحث';
    } else {
      return '❓ حدث خطأ غير متوقع\nحاول مرة أخرى';
    }
  }

  Future<void> searchChannels(String query) async {
    final normalizedQuery = query.trim();
    if (normalizedQuery.isEmpty) {
      resetSearch();
      return;
    }
    final requestGeneration = ++_requestGeneration;
    state = const ApiResponse<List<ChannelModel>>.loading();
    try {
      debugPrint('جاري البحث عن القنوات: $normalizedQuery');
      final results = await _repository.searchChannels(normalizedQuery);
      if (!mounted || requestGeneration != _requestGeneration) return;
      state = ApiResponse<List<ChannelModel>>.completed(results);
    } catch (e) {
      if (!mounted || requestGeneration != _requestGeneration) return;
      debugPrint('حدث خطأ أثناء جلب القنوات: $e');
      final friendlyMessage = _getUserFriendlyMessage(e.toString());
      state = ApiResponse<List<ChannelModel>>.error(friendlyMessage);
    }
  }

  Future<void> getTopChannels() async {
    final requestGeneration = ++_requestGeneration;
    state = const ApiResponse<List<ChannelModel>>.loading();
    try {
      final results = await _repository.getTopChannels();
      if (!mounted || requestGeneration != _requestGeneration) return;
      state = ApiResponse<List<ChannelModel>>.completed(results);
    } catch (e) {
      if (!mounted || requestGeneration != _requestGeneration) return;
      final friendlyMessage = _getUserFriendlyMessage(e.toString());
      state = ApiResponse<List<ChannelModel>>.error(friendlyMessage);
    }
  }

  void resetSearch() {
    _requestGeneration++;
    if (!mounted) return;
    state = const ApiResponse<List<ChannelModel>>.completed(<ChannelModel>[]);
  }
}
