import 'package:flutter_test/flutter_test.dart';
import 'package:moqran/core/state/api_response.dart';
import 'package:moqran/data/models/podcast_model.dart';

import '../../support/fakes.dart';

void main() {
  group('ApiResponse', () {
    test('supports const loading construction with empty data and message', () {
      const response = ApiResponse<List<PodcastModel>>.loading();

      expect(response.status, Status.loading);
      expect(response.data, isNull);
      expect(response.message, isNull);
    });

    test('supports const completed construction with typed data', () {
      const response = ApiResponse<List<PodcastModel>>.completed(
        <PodcastModel>[],
      );

      expect(response.status, Status.completed);
      expect(response.data, isA<List<PodcastModel>>());
      expect(response.data, isEmpty);
      expect(response.message, isNull);
    });

    test('completed keeps the provided typed collection', () {
      final episodes = [samplePodcast('episode-1')];
      final response = ApiResponse<List<PodcastModel>>.completed(episodes);

      expect(response.status, Status.completed);
      expect(response.data, same(episodes));
      expect(response.message, isNull);
    });

    test('supports const error construction with no data', () {
      const response = ApiResponse<List<PodcastModel>>.error('failed');

      expect(response.status, Status.error);
      expect(response.data, isNull);
      expect(response.message, 'failed');
    });
  });
}
