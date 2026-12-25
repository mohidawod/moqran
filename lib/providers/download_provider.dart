import 'dart:io';
import 'dart:convert';
import 'package:crypto/crypto.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';
import 'package:dio/dio.dart';
import '../core/services/hive_service.dart';
import '../data/models/podcast_model.dart';
import 'app_providers.dart';

final downloadNotifierProvider = StateNotifierProvider<DownloadNotifier, List<PodcastModel>>((ref) {
  return DownloadNotifier(
    hiveService: ref.watch(hiveServiceProvider),
    dio: ref.watch(dioProvider),
  );
});

// ماب لتتبع نسب التحميل الجارية (اختياري للربط مع الواجهة)
final downloadProgressProvider = StateProvider.family<double, String>((ref, trackId) => 0.0);

class DownloadNotifier extends StateNotifier<List<PodcastModel>> {
  final HiveService _hiveService;
  final Dio _dio;

  DownloadNotifier({
    required HiveService hiveService,
    required Dio dio,
  }) : _hiveService = hiveService,
       _dio = dio,
       super([]) {
    _loadDownloads();
  }

  void _loadDownloads() {
    try {
      state = _hiveService.getAllDownloads();
      debugPrint('📥 DownloadProvider: تم تحميل ${state.length} حلقة محملة');
    } catch (e) {
      debugPrint('⚠️ DownloadProvider: خطأ في تحميل التحميلات - $e');
      state = [];
    }
  }

  /// توليد اسم ملف ثابت وآمن باستخدام MD5 لضمان عدم ضياع الملفات المحملة
  String _fileNameForUrl(String url) {
    final digest = md5.convert(utf8.encode(url));
    return '$digest.mp3';
  }

  /// تحميل حلقة وحفظها محلياً وتحديثها في الصندوق الموحد
  Future<void> downloadEpisode(PodcastModel episode, {Function(double progress)? onProgress}) async {
    if (episode.previewUrl.isEmpty) {
      throw Exception("رابط الحلقة فارغ، لا يمكن التحميل.");
    }

    try {
      debugPrint('⬇️ بدء تحميل الحلقة: ${episode.trackName}');
      final Directory appDir = await getApplicationDocumentsDirectory();
      final String downloadsDir = '${appDir.path}/downloads';
      await Directory(downloadsDir).create(recursive: true);

      final String fileName = _fileNameForUrl(episode.previewUrl);
      final String filePath = '$downloadsDir/$fileName';

      final file = File(filePath);
      if (!await file.exists()) {
        await _dio.download(
          episode.previewUrl,
          filePath,
          onReceiveProgress: (received, total) {
            if (total != -1) {
              double progress = received / total;
              onProgress?.call(progress);
            }
          },
        );
        debugPrint('✅ تم حفظ ملف الصوت في المسار: $filePath');
      } else {
        debugPrint('ℹ️ الملف موجود مسبقاً محلياً');
        onProgress?.call(1.0);
      }

      // حفظ بيانات التحميل في الصندوق الموحد عبر HiveService
      await _hiveService.saveDownload(episode, localFilePath: filePath);

      // تحديث حالة الـ Provider فوراً لتنعكس في الواجهة
      state = _hiveService.getAllDownloads();
      debugPrint('📊 تم تحديث قائمة التحميلات بنجاح');
    } catch (e) {
      debugPrint('❌ خطأ أثناء تحميل الحلقة: $e');
      rethrow;
    }
  }

  /// حذف التحميل من الجهاز ومن قاعدة البيانات الموحدة
  Future<void> removeDownload(String trackId) async {
    try {
      final episode = _hiveService.getEpisode(trackId);
      if (episode?.localFilePath != null) {
        final file = File(episode!.localFilePath!);
        if (await file.exists()) {
          await file.delete();
          debugPrint('🗑️ تم حذف الملف المادي من الجهاز');
        }
      }

      await _hiveService.deleteDownload(trackId);
      state = _hiveService.getAllDownloads();
      debugPrint('📊 تم تحديث قائمة التحميلات بعد الحذف');
    } catch (e) {
      debugPrint('❌ خطأ أثناء حذف التحميل: $e');
    }
  }

  /// التحقق مما إذا كانت الحلقة محملة
  bool isDownloaded(String trackId) {
    return _hiveService.getEpisode(trackId)?.isDownloaded ?? false;
  }
}
