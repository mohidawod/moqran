import 'package:flutter_test/flutter_test.dart';
import 'package:moqran/data/models/podcast_model.dart';

PodcastModel _fullyPopulatedEpisode() {
  return PodcastModel(
    trackId: 'episode-1',
    trackName: 'Episode',
    artistName: 'Artist',
    artworkUrl100: 'https://example.test/artwork.jpg',
    previewUrl: 'https://example.test/audio.mp3',
    localFilePath: '/downloads/episode.mp3',
    cachedAudioPath: '/cache/episode.mp3',
    lastPosition: 42,
    lastModified: DateTime(2026, 1, 1),
    isDownloaded: true,
    lastPlayedAt: DateTime(2026, 1, 2),
    downloadedAt: DateTime(2026, 1, 3),
  );
}

void main() {
  group('PodcastModel.copyWith nullable semantics', () {
    test('preserves every omitted nullable field and unrelated fields', () {
      final original = _fullyPopulatedEpisode();

      final updated = original.copyWith(trackName: 'Renamed');

      expect(updated.trackName, 'Renamed');
      expect(updated.localFilePath, original.localFilePath);
      expect(updated.cachedAudioPath, original.cachedAudioPath);
      expect(updated.lastPlayedAt, original.lastPlayedAt);
      expect(updated.downloadedAt, original.downloadedAt);
      expect(updated.lastPosition, original.lastPosition);
      expect(updated.lastModified, original.lastModified);
      expect(updated.isDownloaded, original.isDownloaded);
    });

    test('clears localFilePath when explicitly passed null', () {
      final original = _fullyPopulatedEpisode();

      final updated = original.copyWith(localFilePath: null);

      expect(updated.localFilePath, isNull);
      expect(updated.cachedAudioPath, original.cachedAudioPath);
      expect(updated.lastPlayedAt, original.lastPlayedAt);
      expect(updated.downloadedAt, original.downloadedAt);
      expect(updated.isDownloaded, original.isDownloaded);
    });

    test('clears cachedAudioPath when explicitly passed null', () {
      final original = _fullyPopulatedEpisode();

      final updated = original.copyWith(cachedAudioPath: null);

      expect(updated.cachedAudioPath, isNull);
      expect(updated.localFilePath, original.localFilePath);
      expect(updated.lastPlayedAt, original.lastPlayedAt);
      expect(updated.downloadedAt, original.downloadedAt);
      expect(updated.lastPosition, original.lastPosition);
    });

    test('clears lastPlayedAt when explicitly passed null', () {
      final original = _fullyPopulatedEpisode();

      final updated = original.copyWith(lastPlayedAt: null);

      expect(updated.lastPlayedAt, isNull);
      expect(updated.localFilePath, original.localFilePath);
      expect(updated.cachedAudioPath, original.cachedAudioPath);
      expect(updated.downloadedAt, original.downloadedAt);
      expect(updated.isDownloaded, original.isDownloaded);
    });

    test('clears downloadedAt when explicitly passed null', () {
      final original = _fullyPopulatedEpisode();

      final updated = original.copyWith(downloadedAt: null);

      expect(updated.downloadedAt, isNull);
      expect(updated.localFilePath, original.localFilePath);
      expect(updated.cachedAudioPath, original.cachedAudioPath);
      expect(updated.lastPlayedAt, original.lastPlayedAt);
      expect(updated.isDownloaded, original.isDownloaded);
    });

    test('replaces a nullable value while preserving the others', () {
      final original = _fullyPopulatedEpisode();
      final newDate = DateTime(2026, 2, 1);

      final updated = original.copyWith(cachedAudioPath: '/new/cache.mp3');

      expect(updated.cachedAudioPath, '/new/cache.mp3');
      expect(updated.localFilePath, original.localFilePath);
      expect(updated.lastPlayedAt, original.lastPlayedAt);
      expect(updated.downloadedAt, original.downloadedAt);

      final played = original.copyWith(lastPlayedAt: newDate);
      expect(played.lastPlayedAt, newDate);
      expect(played.downloadedAt, original.downloadedAt);
    });
  });
}
