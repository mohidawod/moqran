import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moqran/data/data_sources/channel_remote_data_source.dart';
import 'package:moqran/data/models/channel_episodes.dart';

import '../../support/recording_http_client_adapter.dart';

const _collectionId = '1200361736';
const _feedUrl = 'https://feeds.simplecast.com/Sl5CSM3S';
const _collectionArtwork = 'https://example.test/collection-artwork-100.jpg';

Map<String, dynamic> _collection({
  Object? collectionId = _collectionId,
  String? feedUrl = _feedUrl,
}) {
  return {
    'wrapperType': 'track',
    'kind': 'podcast',
    'collectionId': collectionId,
    'trackId': collectionId,
    'collectionName': 'The Daily',
    'artistName': 'The New York Times',
    'artworkUrl100': _collectionArtwork,
    'feedUrl': ?feedUrl,
  };
}

Map<String, dynamic> _episode({
  Object? wrapperType = 'podcastEpisode',
  Object? kind = 'podcast-episode',
  Object? trackId = 1000809227485,
  Object? collectionId = _collectionId,
  String title = 'Episode title',
  String? episodeUrl = 'https://dts.podtrac.com/redirect.mp3/episode.mp3',
  String? previewUrl,
  String? artistName,
  String? artworkUrl100,
  String? artworkUrl600,
}) {
  final result = <String, dynamic>{
    'wrapperType': ?wrapperType,
    'kind': ?kind,
    'trackId': ?trackId,
    'collectionId': ?collectionId,
    'collectionName': 'The Daily',
    'trackName': title,
    'episodeUrl': ?episodeUrl,
    'previewUrl': ?previewUrl,
    'artistName': ?artistName,
    'artworkUrl100': ?artworkUrl100,
    'artworkUrl600': ?artworkUrl600,
    'trackViewUrl':
        'https://podcasts.apple.com/us/podcast/the-daily/id$_collectionId',
  };
  return result;
}

Dio _dio(RecordingHttpClientAdapter adapter) {
  final dio = Dio()..httpClientAdapter = adapter;
  addTearDown(dio.close);
  return dio;
}

Matcher _episodeFailure(ChannelEpisodesFailureKind kind) {
  return throwsA(
    isA<ChannelEpisodesException>().having((error) => error.kind, 'kind', kind),
  );
}

void main() {
  test(
    'requests the verified Saudi lookup and maps only strict episode fields',
    () async {
      final firstUrl =
          'https://dts.podtrac.com/redirect.mp3/path/first-episode.mp3';
      final secondUrl =
          'https://dts.podtrac.com/redirect.mp3/path/second-episode.m4a';
      final firstArtwork = 'https://example.test/episode-one-600.jpg';
      final adapter = RecordingHttpClientAdapter(
        (_) => RecordingHttpClientAdapter.json({
          'resultCount': 3,
          'results': [
            _collection(),
            _episode(
              trackId: 1000809227485,
              title: 'First episode',
              episodeUrl: firstUrl,
              previewUrl: 'https://example.test/should-not-be-used.mp3',
              artworkUrl600: firstArtwork,
            ),
            _episode(
              trackId: '1000809051858',
              title: 'Second episode',
              episodeUrl: secondUrl,
            ),
          ],
        }),
      );
      final remote = ChannelRemoteDataSourceImpl(dio: _dio(adapter));

      final lookup = await remote.getChannelEpisodeLookup(_collectionId);

      final request = adapter.requests.single;
      expect(request.method, 'GET');
      expect(request.uri.host, 'itunes.apple.com');
      expect(request.uri.path, '/lookup');
      expect(request.uri.queryParameters['id'], _collectionId);
      expect(request.uri.queryParameters['entity'], 'podcastEpisode');
      expect(request.uri.queryParameters['limit'], '200');
      expect(request.uri.queryParameters['country'], 'SA');
      expect(request.uri.queryParameters.containsKey('lang'), isFalse);
      expect(request.uri.queryParameters.containsKey('media'), isFalse);
      expect(request.headers['Accept'], 'application/json');
      expect(request.connectTimeout, const Duration(seconds: 15));
      expect(request.sendTimeout, const Duration(seconds: 15));
      expect(request.receiveTimeout, const Duration(seconds: 20));

      expect(lookup.feedUrl, _feedUrl);
      expect(lookup.artistName, 'The New York Times');
      expect(lookup.artworkUrl100, _collectionArtwork);
      expect(lookup.episodes, hasLength(2));

      final first = lookup.episodes[0];
      expect(first.trackId, '1000809227485');
      expect(first.trackName, 'First episode');
      expect(first.artistName, 'The New York Times');
      expect(first.artworkUrl100, firstArtwork);
      expect(first.previewUrl, firstUrl);

      final second = lookup.episodes[1];
      expect(second.trackId, '1000809051858');
      expect(second.trackName, 'Second episode');
      expect(second.artistName, 'The New York Times');
      expect(second.artworkUrl100, _collectionArtwork);
      expect(second.previewUrl, secondUrl);
    },
  );

  test(
    'filters malformed, mismatched, and preview-only episode records',
    () async {
      final adapter = RecordingHttpClientAdapter(
        (_) => RecordingHttpClientAdapter.json({
          'resultCount': 16,
          'results': [
            _collection(),
            _episode(trackId: 101, title: 'Valid one'),
            _episode(
              trackId: 102,
              title: 'Preview only',
              episodeUrl: null,
              previewUrl: 'https://example.test/preview.mp3',
            ),
            _episode(trackId: 0, title: 'Zero id'),
            _episode(trackId: -2, title: 'Negative id'),
            _episode(trackId: 'not-a-number', title: 'Text id'),
            _episode(trackId: null, title: 'Missing id'),
            _episode(trackId: 103, collectionId: '999', title: 'Wrong show'),
            _episode(trackId: 104, collectionId: null, title: 'No show'),
            _episode(
              trackId: 105,
              title: 'HTML page',
              episodeUrl: 'https://podcasts.apple.com/us/podcast/page.html',
            ),
            _episode(
              trackId: 106,
              title: 'Wrong scheme',
              episodeUrl: 'ftp://example.test/audio.mp3',
            ),
            _episode(
              trackId: 107,
              title: 'No audio extension',
              episodeUrl: 'https://example.test/episode',
            ),
            _episode(
              trackId: 108,
              title: 'Wrong wrapper',
              wrapperType: 'track',
            ),
            _episode(trackId: 109, title: 'Wrong kind', kind: 'podcast'),
            _episode(trackId: 101, title: 'Duplicate id'),
            _episode(
              trackId: 110,
              title: 'Valid two',
              artistName: 'Own Artist',
              artworkUrl100: 'https://example.test/own.jpg',
            ),
          ],
        }),
      );
      final remote = ChannelRemoteDataSourceImpl(dio: _dio(adapter));

      final lookup = await remote.getChannelEpisodeLookup(_collectionId);

      expect(lookup.episodes.map((episode) => episode.trackId), ['101', '110']);
      expect(lookup.episodes[0].trackName, 'Valid one');
      expect(lookup.episodes[1].artistName, 'Own Artist');
      expect(lookup.episodes[1].artworkUrl100, 'https://example.test/own.jpg');
    },
  );

  test('does not use previewUrl when episodeUrl is missing', () async {
    final adapter = RecordingHttpClientAdapter(
      (_) => RecordingHttpClientAdapter.json({
        'resultCount': 2,
        'results': [
          _collection(),
          _episode(
            trackId: 201,
            episodeUrl: null,
            previewUrl: 'https://example.test/preview.mp3',
          ),
        ],
      }),
    );
    final remote = ChannelRemoteDataSourceImpl(dio: _dio(adapter));

    final lookup = await remote.getChannelEpisodeLookup(_collectionId);

    expect(lookup.episodes, isEmpty);
  });

  test(
    'returns an empty episode list for an Arabic feed with no episodes',
    () async {
      final adapter = RecordingHttpClientAdapter(
        (_) => RecordingHttpClientAdapter.json({
          'resultCount': 1,
          'results': [_collection()],
        }),
      );
      final remote = ChannelRemoteDataSourceImpl(dio: _dio(adapter));

      final lookup = await remote.getChannelEpisodeLookup(_collectionId);

      expect(lookup.feedUrl, _feedUrl);
      expect(lookup.episodes, isEmpty);
    },
  );

  group('response validation', () {
    for (final entry in <String, Object?>{
      'empty result': {'resultCount': 0, 'results': []},
      'missing results': {'resultCount': 0},
      'results not list': {'resultCount': 1, 'results': 'no'},
      'missing collection': {
        'resultCount': 1,
        'results': [_episode(trackId: 301)],
      },
      'wrong collection': {
        'resultCount': 1,
        'results': [_collection(collectionId: '999')],
      },
      'missing feedUrl': {
        'resultCount': 1,
        'results': [_collection(feedUrl: null)],
      },
      'invalid feedUrl': {
        'resultCount': 1,
        'results': [_collection(feedUrl: 'ftp://example.test/feed.xml')],
      },
    }.entries) {
      test('rejects ${entry.key} as invalidAppleResponse', () async {
        final adapter = RecordingHttpClientAdapter(
          (_) => RecordingHttpClientAdapter.json(entry.value),
        );
        final remote = ChannelRemoteDataSourceImpl(dio: _dio(adapter));
        await expectLater(
          remote.getChannelEpisodeLookup(_collectionId),
          _episodeFailure(ChannelEpisodesFailureKind.invalidAppleResponse),
        );
      });
    }

    test('rejects malformed JSON as invalidAppleResponse', () async {
      final adapter = RecordingHttpClientAdapter(
        (_) => RecordingHttpClientAdapter.json('{"results": [broken}'),
      );
      final remote = ChannelRemoteDataSourceImpl(dio: _dio(adapter));
      await expectLater(
        remote.getChannelEpisodeLookup(_collectionId),
        _episodeFailure(ChannelEpisodesFailureKind.invalidAppleResponse),
      );
    });

    for (final invalidId in ['', '   ', 'abc', '0', '-5', '12x']) {
      test(
        'rejects local collectionId "$invalidId" without a request',
        () async {
          final adapter = RecordingHttpClientAdapter(
            (_) => RecordingHttpClientAdapter.json({
              'resultCount': 0,
              'results': [],
            }),
          );
          final remote = ChannelRemoteDataSourceImpl(dio: _dio(adapter));
          await expectLater(
            remote.getChannelEpisodeLookup(invalidId),
            _episodeFailure(ChannelEpisodesFailureKind.invalidRequest),
          );
          expect(adapter.requests, isEmpty);
        },
      );
    }

    test('maps HTTP failures to remoteUnavailable', () async {
      final adapter = RecordingHttpClientAdapter(
        (_) => RecordingHttpClientAdapter.json({
          'errorMessage': 'temporarily unavailable',
        }, statusCode: 503),
      );
      final remote = ChannelRemoteDataSourceImpl(dio: _dio(adapter));
      await expectLater(
        remote.getChannelEpisodeLookup(_collectionId),
        _episodeFailure(ChannelEpisodesFailureKind.remoteUnavailable),
      );
    });

    test('maps network failures to remoteUnavailable', () async {
      final adapter = RecordingHttpClientAdapter((options) {
        throw DioException(
          requestOptions: options,
          type: DioExceptionType.connectionError,
          error: 'offline',
        );
      });
      final remote = ChannelRemoteDataSourceImpl(dio: _dio(adapter));
      await expectLater(
        remote.getChannelEpisodeLookup(_collectionId),
        _episodeFailure(ChannelEpisodesFailureKind.remoteUnavailable),
      );
    });
  });
}
