import 'dart:convert';
import 'package:dio/dio.dart';
import '../models/channel_model.dart';
import '../models/channel_episodes.dart';
import '../models/podcast_model.dart';

abstract class ChannelRemoteDataSource {
  Future<List<ChannelModel>> searchChannels(String searchTerm);
  Future<List<ChannelModel>> getTopChannels();
  Future<ChannelEpisodeLookup> getChannelEpisodeLookup(String collectionId);
}

class ChannelRemoteDataSourceImpl implements ChannelRemoteDataSource {
  final Dio _dio;

  ChannelRemoteDataSourceImpl({required Dio dio}) : _dio = dio;

  static const List<String> _artworkKeys = [
    'artworkUrl600',
    'artworkUrl512',
    'artworkUrl300',
    'artworkUrl160',
    'artworkUrl100',
    'artworkUrl60',
    'artworkUrl30',
  ];

  static final RegExp _numericId = RegExp(r'^\d+$');
  static const Duration _connectTimeout = Duration(seconds: 15);
  static const Duration _sendTimeout = Duration(seconds: 15);
  static const Duration _receiveTimeout = Duration(seconds: 20);

  String? _positiveNumericId(dynamic value) {
    if (value is int) return value > 0 ? value.toString() : null;
    if (value is String) {
      final normalized = value.trim();
      if (_numericId.hasMatch(normalized) &&
          BigInt.tryParse(normalized)! > BigInt.zero) {
        return normalized;
      }
    }
    return null;
  }

  String? _nonEmptyString(dynamic value) {
    if (value == null) return null;
    final normalized = value.toString().trim();
    return normalized.isEmpty ? null : normalized;
  }

  String? _artworkFrom(Map<String, dynamic> item) {
    for (final key in _artworkKeys) {
      final artwork = _nonEmptyString(item[key]);
      if (artwork != null) return artwork;
    }
    return null;
  }

  bool _isDirectEpisodeAudioUrl(String value) {
    final uri = Uri.tryParse(value.trim());
    if (uri == null || uri.host.isEmpty) return false;
    final scheme = uri.scheme.toLowerCase();
    if (scheme != 'http' && scheme != 'https') return false;
    final host = uri.host.toLowerCase();
    if (host == 'podcasts.apple.com' || host.endsWith('.podcasts.apple.com')) {
      return false;
    }
    final path = uri.path.toLowerCase();
    if (path.endsWith('.html') || path.endsWith('.htm')) return false;
    const audioExtensions = [
      '.mp3',
      '.m4a',
      '.aac',
      '.ogg',
      '.opus',
      '.wav',
      '.flac',
    ];
    return audioExtensions.any(path.endsWith);
  }

  ChannelEpisodeLookup _parseChannelEpisodeLookup(
    String collectionId,
    Object? body,
  ) {
    final Object? decoded;
    if (body is String) {
      try {
        decoded = jsonDecode(body);
      } catch (error) {
        throw ChannelEpisodesException(
          ChannelEpisodesFailureKind.invalidAppleResponse,
          'Apple Lookup returned malformed JSON.',
          cause: error,
        );
      }
    } else {
      decoded = body;
    }

    if (decoded is! Map) {
      throw const ChannelEpisodesException(
        ChannelEpisodesFailureKind.invalidAppleResponse,
        'Apple Lookup response is not an object.',
      );
    }
    final data = Map<String, dynamic>.from(decoded);
    final rawResults = data['results'];
    if (rawResults is! List) {
      throw const ChannelEpisodesException(
        ChannelEpisodesFailureKind.invalidAppleResponse,
        'Apple Lookup response has no results list.',
      );
    }
    final results = rawResults
        .whereType<Map>()
        .map((item) => Map<String, dynamic>.from(item))
        .toList();

    Map<String, dynamic>? collection;
    for (final item in results) {
      if (item['wrapperType'] == 'track' &&
          item['kind'] == 'podcast' &&
          _nonEmptyString(item['collectionId']) == collectionId) {
        collection = item;
        break;
      }
    }
    if (collection == null) {
      throw const ChannelEpisodesException(
        ChannelEpisodesFailureKind.invalidAppleResponse,
        'Apple Lookup response has no matching podcast collection.',
      );
    }

    final feedUrl = _nonEmptyString(collection['feedUrl']);
    final feedUri = feedUrl == null ? null : Uri.tryParse(feedUrl);
    if (feedUrl == null ||
        feedUri == null ||
        feedUri.host.isEmpty ||
        (feedUri.scheme != 'http' && feedUri.scheme != 'https')) {
      throw const ChannelEpisodesException(
        ChannelEpisodesFailureKind.invalidAppleResponse,
        'Apple Lookup collection has no usable RSS feedUrl.',
      );
    }

    final artistFallback =
        _nonEmptyString(collection['artistName']) ??
        _nonEmptyString(collection['collectionName']);
    final artworkFallback = _artworkFrom(collection);
    final seenTrackIds = <String>{};
    final episodes = <PodcastModel>[];

    for (final item in results) {
      if (item['wrapperType'] != 'podcastEpisode' ||
          item['kind'] != 'podcast-episode') {
        continue;
      }
      final trackId = _positiveNumericId(item['trackId']);
      if (trackId == null) continue;
      if (_nonEmptyString(item['collectionId']) != collectionId) continue;

      final episodeUrl = _nonEmptyString(item['episodeUrl']);
      if (episodeUrl == null || !_isDirectEpisodeAudioUrl(episodeUrl)) {
        continue;
      }
      if (!seenTrackIds.add(trackId)) continue;

      final normalized = Map<String, dynamic>.from(item);
      normalized['previewUrl'] = episodeUrl;
      if (_nonEmptyString(normalized['artistName']) == null &&
          artistFallback != null) {
        normalized['artistName'] = artistFallback;
      }
      if (_artworkFrom(normalized) == null && artworkFallback != null) {
        normalized['artworkUrl100'] = artworkFallback;
      }
      episodes.add(PodcastModel.fromJson(normalized));
    }

    return ChannelEpisodeLookup(
      feedUrl: feedUrl,
      artistName: artistFallback ?? '',
      artworkUrl100: artworkFallback ?? '',
      episodes: episodes,
    );
  }

  @override
  Future<ChannelEpisodeLookup> getChannelEpisodeLookup(
    String collectionId,
  ) async {
    final normalizedId = _positiveNumericId(collectionId);
    if (normalizedId == null) {
      throw ChannelEpisodesException(
        ChannelEpisodesFailureKind.invalidRequest,
        'Channel collectionId must be a positive numeric identifier: '
        '"$collectionId".',
      );
    }

    Response<dynamic> response;
    try {
      response = await _dio.get<dynamic>(
        'https://itunes.apple.com/lookup',
        queryParameters: {
          'id': normalizedId,
          'entity': 'podcastEpisode',
          'limit': 200,
          'country': 'SA',
        },
        options: Options(
          connectTimeout: _connectTimeout,
          sendTimeout: _sendTimeout,
          receiveTimeout: _receiveTimeout,
          headers: {
            'User-Agent':
                'Mozilla/5.0 (Linux; Android 10; K) AppleWebKit/537.36',
            'Accept': 'application/json',
          },
        ),
      );
    } on DioException catch (error) {
      throw ChannelEpisodesException(
        ChannelEpisodesFailureKind.remoteUnavailable,
        'Unable to reach Apple Lookup.',
        cause: error,
      );
    }

    if (response.statusCode != 200) {
      throw ChannelEpisodesException(
        ChannelEpisodesFailureKind.remoteUnavailable,
        'Apple Lookup returned HTTP ${response.statusCode}.',
      );
    }

    return _parseChannelEpisodeLookup(normalizedId, response.data);
  }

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
