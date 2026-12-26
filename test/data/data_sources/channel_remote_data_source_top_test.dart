import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moqran/data/data_sources/channel_remote_data_source.dart';

class _RecordingHttpClientAdapter implements HttpClientAdapter {
  _RecordingHttpClientAdapter(this.results);

  final List<Map<String, dynamic>> results;
  RequestOptions? lastOptions;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    lastOptions = options;
    return ResponseBody.fromString(
      jsonEncode({'results': results}),
      200,
      headers: {
        Headers.contentTypeHeader: ['application/json; charset=utf-8'],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}

void main() {
  test(
    'getTopChannels preserves the home request contract and filters results',
    () async {
      final adapter = _RecordingHttpClientAdapter([
        {
          'collectionId': 12345,
          'collectionName': 'Valid Channel',
          'artistName': 'Publisher',
          'artworkUrl100': 'https://example.test/valid.jpg',
        },
        {
          'collectionId': '',
          'collectionName': 'Missing Id',
          'artistName': 'Publisher',
          'artworkUrl100': 'https://example.test/no-id.jpg',
        },
        {
          'collectionId': 'missing-name',
          'collectionName': '',
          'artistName': 'Publisher',
          'artworkUrl100': 'https://example.test/no-name.jpg',
        },
        {
          'collectionId': 'missing-art',
          'collectionName': 'Missing Art',
          'artistName': 'Publisher',
          'artworkUrl100': '',
        },
      ]);
      final dio = Dio()..httpClientAdapter = adapter;
      addTearDown(dio.close);
      final remote = ChannelRemoteDataSourceImpl(dio: dio);

      final channels = await remote.getTopChannels();

      final uri = adapter.lastOptions!.uri;
      expect(uri.host, 'itunes.apple.com');
      expect(uri.path, '/search');
      expect(uri.queryParameters['term'], 'podcast');
      expect(uri.queryParameters['limit'], '10');
      expect(uri.queryParameters['media'], 'podcast');
      expect(uri.queryParameters['entity'], 'podcast');
      expect(channels, hasLength(1));
      expect(channels.single.collectionId, '12345');
      expect(channels.single.collectionName, 'Valid Channel');
      expect(channels.single.artistName, 'Publisher');
    },
  );
}
