import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:xml/xml.dart';

import '../models/channel_episodes.dart';

final RegExp _bcp47LanguageTag = RegExp(
  r'^[A-Za-z]{2,3}'
  r'(?:-[A-Za-z]{4})?'
  r'(?:-(?:[A-Za-z]{2}|\d{3}))?'
  r'(?:-(?:[A-Za-z0-9]{5,8}|\d[A-Za-z0-9]{3}))*'
  r'(?:-[0-9A-WY-Za-wy-z](?:-[A-Za-z0-9]{2,8})+)*'
  r'(?:-x(?:-[A-Za-z0-9]{1,8})+)?$',
  caseSensitive: false,
);

const Set<String> _arabicLanguageSubtags = {'ar', 'ara', 'arb'};

RssLanguageClassification classifyRssLanguage(String value) {
  final tag = value.trim();
  if (tag.isEmpty || !_bcp47LanguageTag.hasMatch(tag)) {
    return RssLanguageClassification.invalid;
  }
  final primary = tag.split('-').first.toLowerCase();
  return _arabicLanguageSubtags.contains(primary)
      ? RssLanguageClassification.arabic
      : RssLanguageClassification.nonArabic;
}

abstract class RssLanguageService {
  Future<RssLanguageInfo> getFeedLanguage(String feedUrl);
}

class RssLanguageServiceImpl implements RssLanguageService {
  RssLanguageServiceImpl({required Dio dio}) : _dio = dio;

  final Dio _dio;

  static const Duration _connectTimeout = Duration(seconds: 15);
  static const Duration _sendTimeout = Duration(seconds: 15);
  static const Duration _receiveTimeout = Duration(seconds: 20);
  static const int _maxFeedBytes = 2 * 1024 * 1024;

  @override
  Future<RssLanguageInfo> getFeedLanguage(String feedUrl) async {
    final uri = Uri.tryParse(feedUrl.trim());
    if (uri == null ||
        !uri.hasScheme ||
        (uri.scheme != 'http' && uri.scheme != 'https') ||
        uri.host.isEmpty) {
      throw ChannelEpisodesException(
        ChannelEpisodesFailureKind.rssInvalid,
        'RSS feed URL is not a valid HTTP(S) URL: $feedUrl',
      );
    }

    Response<ResponseBody> response;
    try {
      response = await _dio.getUri<ResponseBody>(
        uri,
        options: Options(
          responseType: ResponseType.stream,
          followRedirects: true,
          connectTimeout: _connectTimeout,
          sendTimeout: _sendTimeout,
          receiveTimeout: _receiveTimeout,
          headers: {
            'Accept': 'application/rss+xml, application/xml, text/xml, */*',
            'User-Agent':
                'Mozilla/5.0 (Linux; Android 10; K) AppleWebKit/537.36',
          },
        ),
      );
    } on DioException catch (error) {
      throw ChannelEpisodesException(
        ChannelEpisodesFailureKind.remoteUnavailable,
        'Unable to fetch the RSS feed.',
        cause: error,
      );
    }

    if (response.statusCode != 200) {
      throw ChannelEpisodesException(
        ChannelEpisodesFailureKind.remoteUnavailable,
        'RSS feed returned HTTP ${response.statusCode}.',
      );
    }

    final responseBody = response.data;
    if (responseBody == null) {
      throw const ChannelEpisodesException(
        ChannelEpisodesFailureKind.rssInvalid,
        'RSS feed response was empty.',
      );
    }
    final builder = BytesBuilder(copy: false);
    try {
      await for (final chunk in responseBody.stream) {
        if (builder.length + chunk.length > _maxFeedBytes) {
          throw const ChannelEpisodesException(
            ChannelEpisodesFailureKind.rssInvalid,
            'RSS feed exceeds the maximum accepted size.',
          );
        }
        builder.add(chunk);
      }
    } on ChannelEpisodesException {
      rethrow;
    } on DioException catch (error) {
      throw ChannelEpisodesException(
        ChannelEpisodesFailureKind.remoteUnavailable,
        'Unable to read the RSS feed response.',
        cause: error,
      );
    } catch (error) {
      throw ChannelEpisodesException(
        ChannelEpisodesFailureKind.rssInvalid,
        'Unable to read the RSS feed response.',
        cause: error,
      );
    }

    final bytes = builder.takeBytes();
    if (bytes.isEmpty) {
      throw const ChannelEpisodesException(
        ChannelEpisodesFailureKind.rssInvalid,
        'RSS feed response was empty.',
      );
    }
    final String body;
    try {
      body = utf8.decode(bytes);
    } on FormatException catch (error) {
      throw ChannelEpisodesException(
        ChannelEpisodesFailureKind.rssInvalid,
        'RSS feed is not valid UTF-8 XML.',
        cause: error,
      );
    }
    if (body.trim().isEmpty) {
      throw const ChannelEpisodesException(
        ChannelEpisodesFailureKind.rssInvalid,
        'RSS feed response was empty.',
      );
    }

    XmlDocument document;
    try {
      document = XmlDocument.parse(body);
    } on XmlException catch (error) {
      throw ChannelEpisodesException(
        ChannelEpisodesFailureKind.rssInvalid,
        'RSS feed is not valid XML.',
        cause: error,
      );
    }

    final root = document.rootElement;
    if (root.name.local.toLowerCase() != 'rss') {
      throw const ChannelEpisodesException(
        ChannelEpisodesFailureKind.rssInvalid,
        'RSS document root is not <rss>.',
      );
    }

    XmlElement? channel;
    for (final child in root.childElements) {
      if (child.name.local.toLowerCase() == 'channel') {
        channel = child;
        break;
      }
    }
    if (channel == null) {
      throw const ChannelEpisodesException(
        ChannelEpisodesFailureKind.rssInvalid,
        'RSS document has no <channel>.',
      );
    }

    final languageElements = channel.childElements
        .where((element) => element.name.local.toLowerCase() == 'language')
        .toList();
    if (languageElements.length != 1) {
      throw const ChannelEpisodesException(
        ChannelEpisodesFailureKind.rssLanguageUnverified,
        'RSS channel must contain exactly one <language> element.',
      );
    }

    final rawLanguage = languageElements.single.innerText.trim();
    final classification = classifyRssLanguage(rawLanguage);
    if (classification == RssLanguageClassification.invalid) {
      throw ChannelEpisodesException(
        ChannelEpisodesFailureKind.rssLanguageUnverified,
        'RSS channel language is missing or invalid: "$rawLanguage".',
      );
    }

    return RssLanguageInfo(
      rawLanguage: rawLanguage,
      classification: classification,
    );
  }
}
