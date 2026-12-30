import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:just_audio/just_audio.dart';
import 'package:moqran/core/services/audio_player_service.dart';
import 'package:moqran/data/models/podcast_model.dart';
import 'package:moqran/providers/app_providers.dart';
import 'package:moqran/views/player_screen.dart';

import '../support/fakes.dart';

class _RecordingAudioPlayer implements AudioPlayer {
  int seekCalls = 0;

  @override
  Stream<PlayerState> get playerStateStream =>
      const Stream<PlayerState>.empty();

  @override
  Stream<Duration> get positionStream => const Stream<Duration>.empty();

  @override
  Duration? get duration => Duration.zero;

  @override
  Future<void> seek(final Duration? position, {int? index}) async {
    seekCalls++;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _PendingAudioPlayerService implements AudioPlayerService {
  @override
  String? get currentTrackId => null;

  @override
  PlaybackSnapshot get playbackSnapshot => PlaybackSnapshot.idle();

  @override
  ValueListenable<PlaybackSnapshot> get playbackState =>
      ValueNotifier(PlaybackSnapshot.idle());

  final _RecordingAudioPlayer _player = _RecordingAudioPlayer();
  final Completer<void> _playGate = Completer<void>();
  int playCalls = 0;

  @override
  AudioPlayer get player => _player;

  int get seekCalls => _player.seekCalls;

  @override
  Future<void> playAudio(
    String url, {
    String? title,
    String? album,
    String? trackId,
    PodcastModel? podcast,
  }) {
    playCalls++;
    return _playGate.future;
  }

  void completePlaybackPreparation() {
    _playGate.complete();
  }

  @override
  Future<void> savePositionNow() async {}

  @override
  Future<void> stopAudio() async {}

  @override
  Future<void> pauseAudio() async {}

  @override
  Future<void> resumeCurrentPlayback() async {}

  @override
  Future<void> seekCurrentPlayback(Duration position) async {}

  @override
  Future<void> replayCompletedTrack() async {}

  @override
  void dispose() {}
}

void main() {
  testWidgets(
    'a disposed PlayerScreen does not seek after pending playback preparation completes',
    (tester) async {
      final audioService = _PendingAudioPlayerService();
      final hive = FakeHiveService();
      final episode = samplePodcast(
        'pending-episode',
      ).copyWith(lastPosition: 30);

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            audioPlayerServiceProvider.overrideWithValue(audioService),
            hiveServiceProvider.overrideWithValue(hive),
          ],
          child: MaterialApp(home: PlayerScreen(podcast: episode)),
        ),
      );
      await tester.pump();

      expect(audioService.playCalls, 1);
      expect(audioService.seekCalls, 0);

      await tester.pumpWidget(const SizedBox.shrink());
      audioService.completePlaybackPreparation();
      await tester.pump();
      await tester.pump();

      expect(tester.takeException(), isNull);
      expect(audioService.seekCalls, 0);
    },
  );

  testWidgets(
    'PlayerScreen performs no second seek after playAudio completes',
    (tester) async {
      final audioService = _PendingAudioPlayerService()
        ..completePlaybackPreparation();
      final hive = FakeHiveService();
      final episode = samplePodcast(
        'resumed-episode',
      ).copyWith(lastPosition: 30);

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            audioPlayerServiceProvider.overrideWithValue(audioService),
            hiveServiceProvider.overrideWithValue(hive),
          ],
          child: MaterialApp(home: PlayerScreen(podcast: episode)),
        ),
      );
      await tester.pump();
      await tester.pump();

      expect(audioService.playCalls, 1);
      expect(audioService.seekCalls, 0);
      expect(tester.takeException(), isNull);
    },
  );
}
