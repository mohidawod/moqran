import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moqran/data/data_sources/rss_language_service.dart';
import 'package:moqran/data/models/channel_episodes.dart';

import '../../support/recording_http_client_adapter.dart';

String _rss(String channelBody) {
  return '<?xml version="1.0" encoding="UTF-8"?>'
      '<rss version="2.0"><channel>'
      '<title>Example Podcast</title>'
      '$channelBody'
      '<item><title>Episode</title></item>'
      '</channel></rss>';
}

void main() {
  group('classifyRssLanguage', () {
    for (final language in [
      'ar',
      'AR',
      'ar-SA',
      'ar-sa',
      'ar-EG',
      'ar-Arab',
      'ar-Arab-SA',
      'ar-001',
      'ar-u-nu-arab',
      ' ar-SA ',
      'ara',
      'arb',
    ]) {
      test('accepts Arabic identifier "$language"', () {
        expect(classifyRssLanguage(language), RssLanguageClassification.arabic);
      });
    }

    for (final language in ['en', 'en-SA', 'fr-FR', 'de', 'ur']) {
      test('classifies non-Arabic language "$language"', () {
        expect(
          classifyRssLanguage(language),
          RssLanguageClassification.nonArabic,
        );
      });
    }

    for (final language in [
      '',
      '   ',
      'arabic',
      'ar_SA',
      'ar-',
      'ar--SA',
      'ar-SA-',
      'ar-a',
      '123',
      'ar / en',
    ]) {
      test('rejects unidentified or malformed language "$language"', () {
        expect(
          classifyRssLanguage(language),
          RssLanguageClassification.invalid,
        );
      });
    }
  });

  group('RssLanguageServiceImpl', () {
    test('fetches RSS XML and returns an Arabic language result', () async {
      final adapter = RecordingHttpClientAdapter(
        (_) =>
            RecordingHttpClientAdapter.xml(_rss('<language>ar-SA</language>')),
      );
      final dio = Dio()..httpClientAdapter = adapter;
      addTearDown(dio.close);
      final service = RssLanguageServiceImpl(dio: dio);

      final result = await service.getFeedLanguage(
        'https://feeds.example.test/arabic.xml',
      );

      expect(result.rawLanguage, 'ar-SA');
      expect(result.classification, RssLanguageClassification.arabic);
      expect(adapter.requests, hasLength(1));
      expect(adapter.requests.single.method, 'GET');
      expect(
        adapter.requests.single.uri.toString(),
        'https://feeds.example.test/arabic.xml',
      );
      expect(adapter.requests.single.responseType, ResponseType.stream);
      expect(
        adapter.requests.single.connectTimeout,
        const Duration(seconds: 15),
      );
      expect(adapter.requests.single.sendTimeout, const Duration(seconds: 15));
      expect(
        adapter.requests.single.receiveTimeout,
        const Duration(seconds: 20),
      );
    });

    test(
      'returns nonArabic when the channel declares a non-Arabic language',
      () async {
        final dio = Dio()
          ..httpClientAdapter = RecordingHttpClientAdapter(
            (_) => RecordingHttpClientAdapter.xml(
              _rss('<language>en-US</language>'),
            ),
          );
        addTearDown(dio.close);

        final result = await RssLanguageServiceImpl(
          dio: dio,
        ).getFeedLanguage('https://example.test/english.xml');

        expect(result.rawLanguage, 'en-US');
        expect(result.classification, RssLanguageClassification.nonArabic);
      },
    );

    for (final channelBody in [
      '',
      '<language></language>',
      '<language>arabic</language>',
      '<language>ar_SA</language>',
      '<language>ar-SA</language><language>en</language>',
    ]) {
      test('treats RSS language "$channelBody" as unverified', () async {
        final dio = Dio()
          ..httpClientAdapter = RecordingHttpClientAdapter(
            (_) => RecordingHttpClientAdapter.xml(_rss(channelBody)),
          );
        addTearDown(dio.close);

        await expectLater(
          RssLanguageServiceImpl(
            dio: dio,
          ).getFeedLanguage('https://example.test/feed.xml'),
          throwsA(
            isA<ChannelEpisodesException>().having(
              (error) => error.kind,
              'kind',
              ChannelEpisodesFailureKind.rssLanguageUnverified,
            ),
          ),
        );
      });
    }

    test('rejects malformed XML as an RSS parsing error', () async {
      final dio = Dio()
        ..httpClientAdapter = RecordingHttpClientAdapter(
          (_) => RecordingHttpClientAdapter.xml(
            '<rss><channel><language>ar-SA</language>',
          ),
        );
      addTearDown(dio.close);

      await expectLater(
        RssLanguageServiceImpl(
          dio: dio,
        ).getFeedLanguage('https://example.test/broken.xml'),
        throwsA(
          isA<ChannelEpisodesException>().having(
            (error) => error.kind,
            'kind',
            ChannelEpisodesFailureKind.rssInvalid,
          ),
        ),
      );
    });

    test('rejects a non-RSS or channel-less XML document', () async {
      for (final document in [
        '<html><body>Not a feed</body></html>',
        '<rss version="2.0"><item></item></rss>',
      ]) {
        final dio = Dio()
          ..httpClientAdapter = RecordingHttpClientAdapter(
            (_) => RecordingHttpClientAdapter.xml(document),
          );
        addTearDown(dio.close);
        await expectLater(
          RssLanguageServiceImpl(
            dio: dio,
          ).getFeedLanguage('https://example.test/not-rss.xml'),
          throwsA(
            isA<ChannelEpisodesException>().having(
              (error) => error.kind,
              'kind',
              ChannelEpisodesFailureKind.rssInvalid,
            ),
          ),
        );
      }
    });

    test('maps an RSS network failure to remoteUnavailable', () async {
      final dio = Dio()
        ..httpClientAdapter = RecordingHttpClientAdapter((options) {
          throw DioException(
            requestOptions: options,
            type: DioExceptionType.connectionError,
            error: 'offline',
          );
        });
      addTearDown(dio.close);

      await expectLater(
        RssLanguageServiceImpl(
          dio: dio,
        ).getFeedLanguage('https://example.test/offline.xml'),
        throwsA(
          isA<ChannelEpisodesException>().having(
            (error) => error.kind,
            'kind',
            ChannelEpisodesFailureKind.remoteUnavailable,
          ),
        ),
      );
    });

    test('maps an RSS receive timeout to remoteUnavailable', () async {
      final dio = Dio()
        ..httpClientAdapter = RecordingHttpClientAdapter((options) {
          throw DioException(
            requestOptions: options,
            type: DioExceptionType.receiveTimeout,
            error: 'timed out',
          );
        });
      addTearDown(dio.close);

      await expectLater(
        RssLanguageServiceImpl(
          dio: dio,
        ).getFeedLanguage('https://example.test/stalled.xml'),
        throwsA(
          isA<ChannelEpisodesException>().having(
            (error) => error.kind,
            'kind',
            ChannelEpisodesFailureKind.remoteUnavailable,
          ),
        ),
      );
    });

    test('rejects an RSS response larger than the accepted bound', () async {
      final oversized =
          '<rss><channel><language>ar-SA</language></channel>'
          '${' ' * (2 * 1024 * 1024)}</rss>';
      final dio = Dio()
        ..httpClientAdapter = RecordingHttpClientAdapter(
          (_) => RecordingHttpClientAdapter.xml(
            oversized,
            contentLength: oversized.length,
          ),
        );
      addTearDown(dio.close);

      await expectLater(
        RssLanguageServiceImpl(
          dio: dio,
        ).getFeedLanguage('https://example.test/huge.xml'),
        throwsA(
          isA<ChannelEpisodesException>().having(
            (error) => error.kind,
            'kind',
            ChannelEpisodesFailureKind.rssInvalid,
          ),
        ),
      );
    });

    test('maps an RSS HTTP failure to remoteUnavailable', () async {
      final dio = Dio()
        ..httpClientAdapter = RecordingHttpClientAdapter(
          (_) => RecordingHttpClientAdapter.xml('unavailable', statusCode: 500),
        );
      addTearDown(dio.close);

      await expectLater(
        RssLanguageServiceImpl(
          dio: dio,
        ).getFeedLanguage('https://example.test/failing.xml'),
        throwsA(
          isA<ChannelEpisodesException>().having(
            (error) => error.kind,
            'kind',
            ChannelEpisodesFailureKind.remoteUnavailable,
          ),
        ),
      );
    });
  });
}
