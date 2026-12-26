import 'dart:convert';
import 'package:dio/dio.dart';
import '../models/channel_model.dart';

abstract class ChannelRemoteDataSource {
  Future<List<ChannelModel>> searchChannels(String searchTerm);
  Future<List<ChannelModel>> getTopChannels();
}

class ChannelRemoteDataSourceImpl implements ChannelRemoteDataSource {
  final Dio _dio;

  ChannelRemoteDataSourceImpl({required Dio dio}) : _dio = dio;

  String _getUserFriendlyErrorMessage(DioException e) {
    switch (e.type) {
      case DioExceptionType.connectionTimeout:
        return '⏱️ الاتصال بطيء جداً، تأكد من سرعة الإنترنت لديك';
      case DioExceptionType.sendTimeout:
        return '⏱️ انتهت مهلة الإرسال، حاول مرة أخرى';
      case DioExceptionType.receiveTimeout:
        return '⏱️ الخادم لا يستجيب، حاول لاحقاً';
      case DioExceptionType.connectionError:
        return '📡 لا يوجد اتصال بالإنترنت، تأكد من شبكتك';
      case DioExceptionType.cancel:
        return '🛑 تم إلغاء الطلب';
      case DioExceptionType.badResponse:
        return '⚠️ حدث خطأ في الخادم، حاول مرة أخرى';
      case DioExceptionType.unknown:
        return '❓ حدث خطأ غير متوقع، أعد المحاولة';
      default:
        return '🔁 تعذر الاتصال، تحقق من الإنترنت وحاول مجدداً';
    }
  }

  @override
  Future<List<ChannelModel>> searchChannels(String searchTerm) async {
    final String targetUrl =
        'https://itunes.apple.com/search'
        '?term=${Uri.encodeComponent(searchTerm)}'
        '&media=podcast'
        '&entity=podcast'
        '&limit=25';

    try {
      final response = await _dio.get(
        targetUrl,
        options: Options(
          headers: {
            'User-Agent':
                'Mozilla/5.0 (Linux; Android 10; K) AppleWebKit/537.36',
            'Accept': 'application/json',
          },
        ),
      );

      if (response.statusCode == 200) {
        final Map<String, dynamic> decodedData = response.data is String
            ? jsonDecode(response.data)
            : response.data;

        if (decodedData['results'] != null) {
          final List<dynamic> results = decodedData['results'];

          return results.map((json) => ChannelModel.fromJson(json)).toList();
        }

        return [];
      } else {
        throw Exception(
          '⚠️ السيرفر لا يعمل حالياً (كود ${response.statusCode})',
        );
      }
    } on DioException catch (e) {
      throw Exception(_getUserFriendlyErrorMessage(e));
    } catch (_) {
      throw Exception('🔁 تعذر الاتصال بالخادم، حاول مرة أخرى');
    }
  }

  @override
  Future<List<ChannelModel>> getTopChannels() async {
    const String targetUrl =
        'https://itunes.apple.com/search'
        '?term=podcast'
        '&media=podcast'
        '&entity=podcast'
        '&country=US'
        '&lang=en_us'
        '&limit=10';

    try {
      final response = await _dio.get(
        targetUrl,
        options: Options(
          headers: {
            'User-Agent':
                'Mozilla/5.0 (Linux; Android 10; K) AppleWebKit/537.36',
            'Accept': 'application/json',
          },
        ),
      );

      if (response.statusCode == 200) {
        final Map<String, dynamic> decodedData = response.data is String
            ? jsonDecode(response.data)
            : response.data;

        if (decodedData['results'] != null) {
          final List<dynamic> results = decodedData['results'];

          return results
              .map((json) => ChannelModel.fromJson(json))
              .where(
                (channel) =>
                    channel.collectionId.isNotEmpty &&
                    channel.artworkUrl100.isNotEmpty &&
                    channel.collectionName.isNotEmpty,
              )
              .toList();
        }

        return [];
      }

      return [];
    } catch (_) {
      return [];
    }
  }
}
