import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter/foundation.dart';
import '../data/repositories/channel_repository.dart';
import '../data/data_sources/channel_local_data_source.dart';
import '../data/models/channel_model.dart';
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

final channelViewModelProvider = StateNotifierProvider<ChannelViewModel, ApiResponse<List<ChannelModel>>>((ref) {
  return ChannelViewModel(
    ref.watch(channelRepositoryProvider),
    ref.watch(channelLocalDataSourceProvider),
  );
});

final subscribedChannelsProvider = FutureProvider<List<ChannelModel>>((ref) async {
  final viewModel = ref.read(channelViewModelProvider.notifier);
  return await viewModel.getSubscribedChannelsList();
});

class ChannelViewModel extends StateNotifier<ApiResponse<List<ChannelModel>>> {
  final ChannelRepository _repository;
  final ChannelLocalDataSource _localDataSource;

  ChannelViewModel(this._repository, this._localDataSource)
    : super(ApiResponse.completed([]));

  String _getUserFriendlyMessage(String errorMessage) {
    if (errorMessage.contains('connection') || errorMessage.contains('Network') || errorMessage.contains('DioException')) {
      return '📡 لا يوجد اتصال بالإنترنت\nتأكد من شبكتك وحاول مرة أخرى';
    } else if (errorMessage.contains('timeout')) {
      return '⏱️ الاتصال بطيء جداً\nحاول مرة أخرى لاحقاً';
    } else if (errorMessage.contains('500') || errorMessage.contains('server')) {
      return '⚠️ عذراً، الخادم لا يعمل حالياً\nنحن نعمل على إصلاح المشكلة';
    } else if (errorMessage.contains('404')) {
      return '🔍 لا توجد نتائج مطابقة للبحث';
    } else {
      return '❓ حدث خطأ غير متوقع\nحاول مرة أخرى';
    }
  }

  Future<void> searchChannels(String query) async {
    state = ApiResponse.loading();
    try {
      debugPrint('جاري البحث عن القنوات: $query');
      final results = await _repository.searchChannels(query);
      state = ApiResponse.completed(results);
    } catch (e) {
      debugPrint('حدث خطأ أثناء جلب القنوات: $e');
      final friendlyMessage = _getUserFriendlyMessage(e.toString());
      state = ApiResponse.error(friendlyMessage);
    }
  }

  Future<void> getTopChannels() async {
    state = ApiResponse.loading();
    try {
      final results = await _repository.getTopChannels();
      state = ApiResponse.completed(results);
    } catch (e) {
      final friendlyMessage = _getUserFriendlyMessage(e.toString());
      state = ApiResponse.error(friendlyMessage);
    }
  }

  // ✅ تعديل: حفظ القناة كاملة بدلاً من الـ ID فقط
  Future<void> subscribeToChannel(ChannelModel channel) async {
    await _repository.subscribeToChannel(channel.collectionId);
    // نحتاج إلى حفظ بيانات القناة الكاملة في Hive
    await _localDataSource.saveSubscribedChannelData(channel);
  }

  Future<void> unsubscribeFromChannel(String collectionId) async {
    await _repository.unsubscribeFromChannel(collectionId);
    await _localDataSource.removeSubscribedChannelData(collectionId);
  }

  Future<bool> isSubscribed(String collectionId) async {
    return await _repository.isSubscribed(collectionId);
  }

  // ✅ جلب جميع القنوات المحفوظة كاملة
  Future<List<ChannelModel>> getSubscribedChannelsList() async {
    return _localDataSource.getSubscribedChannels();
  }
}
