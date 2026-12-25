import 'dart:convert'; 
import 'package:dio/dio.dart';
import '../models/podcast_model.dart';

abstract class PodcastRemoteDataSource {
  Future<List<PodcastModel>> getPodcastsFromApple(String searchTerm);
  Future<List<PodcastModel>> fetchTopEpisodes({int limit = 10});
  Future<List<PodcastModel>> fetchTopChannels({int limit = 10});
}

class PodcastRemoteDataSourceImpl implements PodcastRemoteDataSource {
  final Dio _dio;

  PodcastRemoteDataSourceImpl({required Dio dio}) : _dio = dio;

  String _getUserFriendlyErrorMessage(DioException e) {
    switch (e.type) {
      case DioExceptionType.connectionTimeout:
        return 'الاتصال بطيء جداً، تأكد من سرعة الإنترنت لديك';
      case DioExceptionType.sendTimeout:
        return 'انتهت مهلة الإرسال، حاول مرة أخرى';
      case DioExceptionType.receiveTimeout:
        return 'الخادم لا يستجيب، حاول لاحقاً';
      case DioExceptionType.connectionError:
        return 'لا يوجد اتصال بالإنترنت، تأكد من شبكتك';
      case DioExceptionType.cancel:
        return 'تم إلغاء الطلب';
      case DioExceptionType.badResponse:
        return 'حدث خطأ في الخادم، حاول مرة أخرى';
      case DioExceptionType.unknown:
        return 'حدث خطأ غير متوقع، أعد المحاولة';
      default:
        return 'تعذر الاتصال، تحقق من الإنترنت وحاول مجدداً';
    }
  }

  // Helper function updated to default to US storefront and English language
  String _buildUrl(String baseUrl) {
    if (baseUrl.contains('?')) {
      return '$baseUrl&country=us&lang=en_us';
    } else {
      return '$baseUrl?country=us&lang=en_us';
    }
  }

  @override
  Future<List<PodcastModel>> getPodcastsFromApple(String searchTerm) async {
    final String targetUrl = _buildUrl(
      'https://itunes.apple.com/search?term=${Uri.encodeComponent(searchTerm)}&media=podcast&entity=podcastEpisode&limit=25'
    );

    try {
      final response = await _dio.get(
        targetUrl,
        options: Options(
          headers: {
            'User-Agent': 'Mozilla/5.0 (Linux; Android 10; K) AppleWebKit/537.36',
            'Accept': 'application/json',
            'Accept-Language': 'en-US',
          },
        ),
      );

      if (response.statusCode == 200) {
        final Map<String, dynamic> decodedData = response.data is String 
            ? jsonDecode(response.data) 
            : response.data;
            
        if (decodedData['results'] != null) {
          final List<dynamic> results = decodedData['results'];
          
          final List<dynamic> cleanResults = results.where((item) {
            final String kind = (item['kind'] ?? '').toString().toLowerCase();
            final String actualAudioUrl = (item['episodeUrl'] ?? item['previewUrl'] ?? '').toString().toLowerCase();

            if (actualAudioUrl.isEmpty || kind != 'podcast-episode') return false;
            
            final bool isDirectAudio = actualAudioUrl.contains('.mp3') || 
                                       actualAudioUrl.contains('.m4a') || 
                                       actualAudioUrl.contains('.aac') ||
                                       actualAudioUrl.contains('.ogg') ||
                                       actualAudioUrl.contains('audio');

            if (!isDirectAudio) return false;
            if (actualAudioUrl.contains('podcast.apple.com') || actualAudioUrl.contains('.html')) return false;

            return true;
          }).map((item) {
            final Map<String, dynamic> modifiedItem = Map<String, dynamic>.from(item);
            modifiedItem['previewUrl'] = item['episodeUrl'] ?? item['previewUrl'];
            return modifiedItem;
          }).toList();

          return cleanResults.map((json) => PodcastModel.fromJson(json)).toList();
        }
        return [];
      } else {
        throw Exception('السيرفر لا يعمل حالياً (كود ${response.statusCode})');
      }
    } on DioException catch (e) {
      final friendlyMessage = _getUserFriendlyErrorMessage(e);
      throw Exception(friendlyMessage);
    } catch (e) {
      throw Exception('تعذر الاتصال بالخادم، حاول مرة أخرى');
    }
  }

  @override
  Future<List<PodcastModel>> fetchTopEpisodes({int limit = 10}) async {
    final String targetUrl = _buildUrl(
      'https://itunes.apple.com/search?term=${Uri.encodeComponent('podcast')}&media=podcast&entity=podcastEpisode&limit=$limit'
    );

    try {
      final response = await _dio.get(
        targetUrl,
        options: Options(
          headers: {
            'User-Agent': 'Mozilla/5.0 (Linux; Android 10; K) AppleWebKit/537.36',
            'Accept': 'application/json',
            'Accept-Language': 'en-US',
          },
        ),
      );

      if (response.statusCode == 200) {
        final Map<String, dynamic> decodedData = response.data is String 
            ? jsonDecode(response.data) 
            : response.data;
            
        if (decodedData['results'] != null) {
          final List<dynamic> results = decodedData['results'];
          
          final List<dynamic> cleanResults = results.where((item) {
            final String kind = (item['kind'] ?? '').toString().toLowerCase();
            final String actualAudioUrl = (item['episodeUrl'] ?? item['previewUrl'] ?? '').toString().toLowerCase();

            if (actualAudioUrl.isEmpty || kind != 'podcast-episode') return false;
            
            final bool isDirectAudio = actualAudioUrl.contains('.mp3') || 
                                       actualAudioUrl.contains('.m4a') || 
                                       actualAudioUrl.contains('.aac') ||
                                       actualAudioUrl.contains('.ogg') ||
                                       actualAudioUrl.contains('audio');

            if (!isDirectAudio) return false;
            if (actualAudioUrl.contains('podcast.apple.com') || actualAudioUrl.contains('.html')) return false;

            return true;
          }).map((item) {
            final Map<String, dynamic> modifiedItem = Map<String, dynamic>.from(item);
            modifiedItem['previewUrl'] = item['episodeUrl'] ?? item['previewUrl'];
            return modifiedItem;
          }).toList();

          return cleanResults.map((json) => PodcastModel.fromJson(json)).toList();
        }
        return [];
      } else {
        throw Exception('فشل جلب أبرز الحلقات (كود ${response.statusCode})');
      }
    } on DioException catch (e) {
      final friendlyMessage = _getUserFriendlyErrorMessage(e);
      throw Exception(friendlyMessage);
    } catch (e) {
      throw Exception('تعذر جلب أبرز الحلقات، حاول مرة أخرى');
    }
  }

  @override
  Future<List<PodcastModel>> fetchTopChannels({int limit = 10}) async {
    final String targetUrl = _buildUrl(
      'https://itunes.apple.com/search?term=${Uri.encodeComponent('podcast')}&media=podcast&entity=podcast&limit=$limit'
    );

    try {
      final response = await _dio.get(
        targetUrl,
        options: Options(
          headers: {
            'User-Agent': 'Mozilla/5.0 (Linux; Android 10; K) AppleWebKit/537.36',
            'Accept': 'application/json',
            'Accept-Language': 'en-US',
          },
        ),
      );

      if (response.statusCode == 200) {
        final Map<String, dynamic> decodedData = response.data is String 
            ? jsonDecode(response.data) 
            : response.data;
            
        if (decodedData['results'] != null) {
          final List<dynamic> results = decodedData['results'];
          
          return results.map((json) => PodcastModel(
            trackId: json['trackId']?.toString() ?? '',
            trackName: json['trackName']?.toString() ?? 'بدون اسم',
            artistName: json['artistName']?.toString() ?? 'غير معروف',
            artworkUrl100: json['artworkUrl100']?.toString() ?? json['artworkUrl600']?.toString() ?? '',
            previewUrl: '',
            localFilePath: null,
            cachedAudioPath: null,
            lastPosition: 0,
          )).toList();
        }
        return [];
      } else {
        throw Exception('فشل جلب أبرز القنوات (كود ${response.statusCode})');
      }
    } on DioException catch (e) {
      final friendlyMessage = _getUserFriendlyErrorMessage(e);
      throw Exception(friendlyMessage);
    } catch (e) {
      throw Exception('تعذر جلب أبرز القنوات، حاول مرة أخرى');
    }
  }
}
