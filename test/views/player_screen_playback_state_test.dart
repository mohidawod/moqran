import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:just_audio/just_audio.dart';
import 'package:moqran/core/services/audio_player_service.dart';
import 'package:moqran/data/models/podcast_model.dart';
import 'package:moqran/providers/app_providers.dart';
import 'package:moqran/view_models/podcast_view_model.dart';
import 'package:moqran/views/player_screen.dart';

import '../support/fakes.dart';

class _CountingPlaybackNotifier extends ValueNotifier<PlaybackSnapshot> {
  _CountingPlaybackNotifier(super.value);

  int listenerCount = 0;

  @override
  void addListener(VoidCallback listener) {
    listenerCount++;
    super.addListener(listener);
  }

  @override
  void removeListener(VoidCallback listener) {
    listenerCount--;
    super.removeListener(listener);
  }
}

class _PlayerUiRawAudioPlayer implements AudioPlayer {
  int seekCalls = 0;
  int playCalls = 0;
  int pauseCalls = 0;
  Duration rawPosition = Duration.zero;
  Duration rawDuration = Duration.zero;

  @override
  Stream<Duration> get positionStream => const Stream<Duration>.empty();

  @override
  Duration? get duration => rawDuration;

  @override
  Duration get position => rawPosition;

  @override
  Future<void> seek(Duration? position, {int? index}) async {
    seekCalls++;
  }

  @override
  Future<void> play() async {
    playCalls++;
  }

  @override
  Future<void> pause() async {
    pauseCalls++;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _PlayerUiAudioService implements AudioPlayerService {
  _PlayerUiAudioService(PlaybackSnapshot initial)
    : primaryNotifier = _CountingPlaybackNotifier(initial) {
    _activePlaybackState = primaryNotifier;
  }

  final _CountingPlaybackNotifier primaryNotifier;
  late ValueListenable<PlaybackSnapshot> _activePlaybackState;
  final _PlayerUiRawAudioPlayer rawPlayer = _PlayerUiRawAudioPlayer();
  int playCalls = 0;
  int pauseCalls = 0;
  int resumeCalls = 0;
  int replayCalls = 0;
  final List<Duration> seekCalls = [];
  PlaybackSnapshot? pauseResult;
  PlaybackSnapshot? resumeResult;
  PlaybackSnapshot? replayResult;
  Object? pauseError;
  Object? resumeError;
  Object? replayError;

  @override
  AudioPlayer get player => rawPlayer;

  @override
  String? get currentTrackId => playbackSnapshot.trackId;

  @override
  PlaybackSnapshot get playbackSnapshot => _activePlaybackState.value;

  @override
  ValueListenable<PlaybackSnapshot> get playbackState => _activePlaybackState;

  void emit(PlaybackSnapshot snapshot) {
    primaryNotifier.value = snapshot;
  }

  void replaceListenable(ValueListenable<PlaybackSnapshot> next) {
    _activePlaybackState = next;
  }

  @override
  Future<void> playAudio(
    String url, {
    String? title,
    String? album,
    String? trackId,
    PodcastModel? podcast,
  }) async {
    playCalls++;
  }

  @override
  Future<void> savePositionNow() async {}

  @override
  Future<void> stopAudio() async {}

  @override
  Future<void> pauseAudio() async {
    pauseCalls++;
    final error = pauseError;
    if (error != null) throw error;
    final result = pauseResult;
    if (result != null) {
      primaryNotifier.value = result;
    }
  }

  @override
  Future<void> resumeCurrentPlayback() async {
    resumeCalls++;
    final error = resumeError;
    if (error != null) throw error;
    final result = resumeResult;
    if (result != null) {
      primaryNotifier.value = result;
    }
  }

  @override
  Future<void> seekCurrentPlayback(Duration position) async {
    seekCalls.add(position);
  }

  @override
  Future<void> replayCompletedTrack() async {
    replayCalls++;
    final result = replayResult;
    if (result != null) {
      primaryNotifier.value = result;
    }
    final error = replayError;
    if (error != null) throw error;
  }

  @override
  void dispose() {}
}

PodcastModel _episode(
  String id, {
  required String title,
  required String artist,
  String artworkUrl = '',
}) {
  return samplePodcast(
    id,
    name: title,
  ).copyWith(artistName: artist, artworkUrl100: artworkUrl);
}

PlaybackSnapshot _snapshotFor(
  PodcastModel podcast, {
  ProcessingState processingState = ProcessingState.ready,
  bool playing = false,
  PlaybackError? error,
  Duration position = Duration.zero,
}) {
  return PlaybackSnapshot(
    trackId: podcast.trackId,
    podcast: podcast,
    processingState: processingState,
    playing: playing,
    position: position,
    bufferedPosition: Duration.zero,
    duration: const Duration(minutes: 30),
    error: error,
  );
}

PlaybackError _error(PlaybackFailurePhase phase, String message) {
  return PlaybackError(
    phase: phase,
    message: message,
    cause: StateError(message),
  );
}

Future<void> _pumpPlayer(
  WidgetTester tester,
  _PlayerUiAudioService audio,
  PodcastModel routePodcast,
) async {
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        audioPlayerServiceProvider.overrideWithValue(audio),
        hiveServiceProvider.overrideWithValue(FakeHiveService()),
      ],
      child: MaterialApp(home: PlayerScreen(podcast: routePodcast)),
    ),
  );
  await tester.pump();
  await tester.pump();
}

Finder _artworkUrl(String url) {
  return find.byWidgetPredicate(
    (widget) =>
        widget is Image &&
        widget.image is NetworkImage &&
        (widget.image as NetworkImage).url == url,
  );
}

void _useTallPlayerSurface(WidgetTester tester) {
  tester.view.physicalSize = const Size(800, 1400);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
}

void main() {
  const statusKey = ValueKey('playback-status-label');
  const progressKey = ValueKey('playback-control-progress');
  const replayKey = ValueKey('playback-control-replay');
  const noticeKey = ValueKey('playback-notice');
  const initialErrorKey = ValueKey('playback-initial-error');

  testWidgets(
    'opens with provisional route metadata and no committed snapshot',
    (tester) async {
      final route = _episode('route', title: 'حلقة مؤقتة', artist: 'فنان مؤقت');
      final audio = _PlayerUiAudioService(PlaybackSnapshot.idle());

      await _pumpPlayer(tester, audio, route);

      expect(find.text('حلقة مؤقتة'), findsOneWidget);
      expect(find.text('فنان مؤقت'), findsOneWidget);
      expect(find.text('جارٍ تحميل الحلقة…'), findsOneWidget);
      expect(find.byKey(progressKey), findsOneWidget);
      expect(find.byKey(replayKey), findsNothing);
      expect(find.byIcon(Icons.pause_rounded), findsNothing);
      expect(find.byKey(initialErrorKey), findsNothing);
      expect(audio.playCalls, 1);
    },
  );

  testWidgets('committed snapshot A replaces provisional route metadata', (
    tester,
  ) async {
    final route = _episode(
      'route',
      title: 'الحلقة المطلوبة مؤقتًا',
      artist: 'فنان الطلب',
    );
    final a = _episode(
      'A',
      title: 'الحلقة أ',
      artist: 'الفنان أ',
      artworkUrl: 'https://example.test/art/a.jpg',
    );
    final audio = _PlayerUiAudioService(PlaybackSnapshot.idle());

    await _pumpPlayer(tester, audio, route);
    expect(find.text('الحلقة المطلوبة مؤقتًا'), findsOneWidget);

    audio.emit(_snapshotFor(a, playing: true));
    await tester.pump();

    expect(find.text('الحلقة أ'), findsOneWidget);
    expect(find.text('الفنان أ'), findsOneWidget);
    expect(_artworkUrl(a.artworkUrl100), findsOneWidget);
    expect(find.text('الحلقة المطلوبة مؤقتًا'), findsNothing);
    expect(find.text('فنان الطلب'), findsNothing);
    expect(find.text('قيد التشغيل'), findsOneWidget);
    expect(find.byIcon(Icons.pause_rounded), findsOneWidget);
  });

  testWidgets('successful A to B transition updates title artist and artwork', (
    tester,
  ) async {
    final a = _episode(
      'A',
      title: 'الحلقة أ',
      artist: 'الفنان أ',
      artworkUrl: 'https://example.test/art/a.jpg',
    );
    final b = _episode(
      'B',
      title: 'الحلقة ب',
      artist: 'الفنان ب',
      artworkUrl: 'https://example.test/art/b.jpg',
    );
    final audio = _PlayerUiAudioService(_snapshotFor(a, playing: true));

    await _pumpPlayer(tester, audio, a);
    expect(find.text('الحلقة أ'), findsOneWidget);

    audio.emit(_snapshotFor(b, playing: true));
    await tester.pump();

    expect(find.text('الحلقة ب'), findsOneWidget);
    expect(find.text('الفنان ب'), findsOneWidget);
    expect(_artworkUrl(b.artworkUrl100), findsOneWidget);
    expect(find.text('الحلقة أ'), findsNothing);
    expect(find.text('الفنان أ'), findsNothing);
    expect(_artworkUrl(a.artworkUrl100), findsNothing);
    expect(find.text('قيد التشغيل'), findsOneWidget);
  });

  testWidgets('failed candidate B with restored snapshot A displays only A', (
    tester,
  ) async {
    final a = _episode(
      'A',
      title: 'الحلقة أ المستعادة',
      artist: 'الفنان أ',
      artworkUrl: 'https://example.test/art/a.jpg',
    );
    final b = _episode(
      'B',
      title: 'الحلقة ب الفاشلة',
      artist: 'الفنان ب',
      artworkUrl: 'https://example.test/art/b.jpg',
    );
    final audio = _PlayerUiAudioService(PlaybackSnapshot.idle());

    await _pumpPlayer(tester, audio, b);
    audio.emit(
      _snapshotFor(
        a,
        error: _error(PlaybackFailurePhase.sourceSwitch, 'failed switch'),
      ),
    );
    await tester.pump();

    expect(find.text('الحلقة أ المستعادة'), findsOneWidget);
    expect(find.text('الفنان أ'), findsOneWidget);
    expect(_artworkUrl(a.artworkUrl100), findsOneWidget);
    expect(find.text('الحلقة ب الفاشلة'), findsNothing);
    expect(find.text('الفنان ب'), findsNothing);
    expect(_artworkUrl(b.artworkUrl100), findsNothing);
    expect(find.byKey(initialErrorKey), findsNothing);
    expect(find.text('متوقف مؤقتًا'), findsOneWidget);
    expect(find.textContaining('تعذر تشغيل الحلقة الجديدة'), findsOneWidget);
  });

  testWidgets('rollback notice appears only for restored failure state', (
    tester,
  ) async {
    final a = _episode('A', title: 'الحلقة أ', artist: 'الفنان أ');
    final audio = _PlayerUiAudioService(_snapshotFor(a, playing: true));

    await _pumpPlayer(tester, audio, a);
    expect(find.byKey(noticeKey), findsNothing);

    audio.emit(
      _snapshotFor(
        a,
        playing: true,
        error: _error(PlaybackFailurePhase.playback, 'late rollback'),
      ),
    );
    await tester.pump();
    expect(
      find.text('تعذر تشغيل الحلقة الجديدة، وتمت العودة إلى الحلقة السابقة.'),
      findsOneWidget,
    );

    audio.emit(
      _snapshotFor(
        a,
        playing: false,
        error: _error(
          PlaybackFailurePhase.completion,
          'تعذر حفظ بداية الحلقة بعد انتهائها.',
        ),
      ),
    );
    await tester.pump();
    expect(
      find.text('تعذر تشغيل الحلقة الجديدة، وتمت العودة إلى الحلقة السابقة.'),
      findsNothing,
    );
    expect(find.text('تعذر حفظ بداية الحلقة بعد انتهائها.'), findsOneWidget);
  });

  testWidgets('loading and buffering have distinct labels and no pause icon', (
    tester,
  ) async {
    final route = _episode('A', title: 'الحلقة أ', artist: 'الفنان أ');
    final audio = _PlayerUiAudioService(PlaybackSnapshot.idle());

    await _pumpPlayer(tester, audio, route);
    expect(find.text('جارٍ تحميل الحلقة…'), findsOneWidget);
    expect(find.byKey(progressKey), findsOneWidget);
    expect(find.byIcon(Icons.pause_rounded), findsNothing);

    audio.emit(
      _snapshotFor(
        route,
        processingState: ProcessingState.buffering,
        playing: true,
      ),
    );
    await tester.pump();

    expect(find.text('جارٍ تحميل الحلقة…'), findsNothing);
    expect(find.text('جارٍ تحميل جزء من الصوت…'), findsOneWidget);
    expect(find.byKey(progressKey), findsOneWidget);
    expect(find.byIcon(Icons.pause_rounded), findsNothing);
  });

  testWidgets('playing and paused states are distinguishable', (tester) async {
    final a = _episode('A', title: 'الحلقة أ', artist: 'الفنان أ');
    final audio = _PlayerUiAudioService(_snapshotFor(a, playing: true));

    await _pumpPlayer(tester, audio, a);
    expect(find.text('قيد التشغيل'), findsOneWidget);
    expect(find.byIcon(Icons.pause_rounded), findsOneWidget);
    expect(find.text('متوقف مؤقتًا'), findsNothing);

    audio.emit(_snapshotFor(a, playing: false));
    await tester.pump();

    expect(find.text('متوقف مؤقتًا'), findsOneWidget);
    expect(find.byIcon(Icons.play_arrow_rounded), findsOneWidget);
    expect(find.byIcon(Icons.pause_rounded), findsNothing);
    expect(find.byKey(progressKey), findsNothing);
  });

  testWidgets('completed state is neither paused nor shown with pause icon', (
    tester,
  ) async {
    final a = _episode('A', title: 'الحلقة أ', artist: 'الفنان أ');
    final audio = _PlayerUiAudioService(
      _snapshotFor(a, processingState: ProcessingState.completed),
    );

    await _pumpPlayer(tester, audio, a);

    expect(find.text('انتهت الحلقة'), findsOneWidget);
    expect(find.text('متوقف مؤقتًا'), findsNothing);
    expect(find.byKey(replayKey), findsOneWidget);
    expect(find.byIcon(Icons.replay_rounded), findsOneWidget);
    expect(find.byIcon(Icons.pause_rounded), findsNothing);
    expect(find.byKey(progressKey), findsNothing);
  });

  testWidgets('initial error is shown with clearly provisional route context', (
    tester,
  ) async {
    final route = _episode(
      'unavailable',
      title: 'الحلقة غير المتاحة',
      artist: 'الفنان',
    );
    final audio = _PlayerUiAudioService(
      PlaybackSnapshot.idle().copyWith(
        error: _error(PlaybackFailurePhase.sourceSwitch, 'initial failure'),
      ),
    );

    await _pumpPlayer(tester, audio, route);

    expect(
      find.text('تعذر تشغيل هذه الحلقة. تحقق من توفر الصوت ثم أعد المحاولة.'),
      findsOneWidget,
    );
    expect(find.byKey(initialErrorKey), findsOneWidget);
    expect(find.text('الحلقة المطلوبة: الحلقة غير المتاحة'), findsOneWidget);
    expect(find.textContaining('تأكد من اتصالك'), findsNothing);
    expect(find.byKey(ValueKey('playback-status-label')), findsNothing);
    expect(find.byIcon(Icons.pause_rounded), findsNothing);
  });

  testWidgets('replacing the playback listenable swaps listeners safely', (
    tester,
  ) async {
    final a = _episode('A', title: 'الحلقة أ', artist: 'الفنان أ');
    final audio = _PlayerUiAudioService(PlaybackSnapshot.idle());
    final replacement = _CountingPlaybackNotifier(PlaybackSnapshot.idle());

    await _pumpPlayer(tester, audio, a);
    expect(audio.primaryNotifier.listenerCount, 1);
    expect(replacement.listenerCount, 0);

    audio.replaceListenable(replacement);
    final container = ProviderScope.containerOf(
      tester.element(find.byType(PlayerScreen)),
    );
    container.invalidate(playbackStateListenableProvider);
    await tester.pump();
    await tester.pump();

    expect(audio.primaryNotifier.listenerCount, 0);
    expect(replacement.listenerCount, 1);

    replacement.value = _snapshotFor(a, playing: true);
    await tester.pump();
    expect(find.text('قيد التشغيل'), findsOneWidget);

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
    expect(replacement.listenerCount, 0);
    replacement.value = _snapshotFor(a, playing: false);
    await tester.pump();
    expect(tester.takeException(), isNull);

    replacement.dispose();
    audio.primaryNotifier.dispose();
  });

  testWidgets(
    'position-only snapshot update does not rebuild the full screen',
    (tester) async {
      final a = _episode('A', title: 'الحلقة أ', artist: 'الفنان أ');
      final audio = _PlayerUiAudioService(
        _snapshotFor(a, playing: true, position: const Duration(seconds: 1)),
      );

      await _pumpPlayer(tester, audio, a);
      expect(tester.binding.hasScheduledFrame, isFalse);

      audio.emit(
        _snapshotFor(a, playing: true, position: const Duration(seconds: 2)),
      );
      expect(tester.binding.hasScheduledFrame, isFalse);

      audio.emit(_snapshotFor(a, playing: false));
      expect(tester.binding.hasScheduledFrame, isTrue);
      await tester.pump();
      expect(find.text('متوقف مؤقتًا'), findsOneWidget);
      expect(find.byKey(statusKey), findsOneWidget);
    },
  );

  testWidgets(
    'completed replay tap uses service replay and renders the new snapshot',
    (tester) async {
      _useTallPlayerSurface(tester);
      final a = _episode('A', title: 'الحلقة أ', artist: 'الفنان أ');
      final audio = _PlayerUiAudioService(
        _snapshotFor(a, processingState: ProcessingState.completed),
      )..replayResult = _snapshotFor(a, playing: true);

      await _pumpPlayer(tester, audio, a);
      expect(find.byKey(replayKey), findsOneWidget);
      expect(
        tester
            .widget<IconButton>(
              find.widgetWithIcon(IconButton, Icons.replay_10_rounded),
            )
            .onPressed,
        isNull,
      );
      expect(tester.widget<Slider>(find.byType(Slider)).onChanged, isNull);

      await tester.tap(find.byKey(replayKey));
      await tester.pump();

      expect(audio.replayCalls, 1);
      expect(audio.rawPlayer.playCalls, 0);
      expect(audio.rawPlayer.pauseCalls, 0);
      expect(audio.rawPlayer.seekCalls, 0);
      expect(audio.playCalls, 1);
      expect(audio.playbackSnapshot.playing, isTrue);
      expect(audio.playbackSnapshot.position, Duration.zero);
      expect(find.text('قيد التشغيل'), findsOneWidget);
      expect(find.byIcon(Icons.pause_rounded), findsOneWidget);
      expect(find.byKey(replayKey), findsNothing);
      expect(find.text('الحلقة أ'), findsOneWidget);
    },
  );

  testWidgets('pause and resume taps delegate only to the service', (
    tester,
  ) async {
    _useTallPlayerSurface(tester);
    final a = _episode('A', title: 'الحلقة أ', artist: 'الفنان أ');
    final audio = _PlayerUiAudioService(_snapshotFor(a, playing: true))
      ..pauseResult = _snapshotFor(a, playing: false)
      ..resumeResult = _snapshotFor(a, playing: true);

    await _pumpPlayer(tester, audio, a);
    await tester.tap(find.byIcon(Icons.pause_rounded));
    await tester.pump();

    expect(audio.pauseCalls, 1);
    expect(audio.rawPlayer.pauseCalls, 0);
    expect(audio.rawPlayer.playCalls, 0);
    expect(audio.playbackSnapshot.playing, isFalse);
    expect(find.text('متوقف مؤقتًا'), findsOneWidget);
    expect(find.byIcon(Icons.play_arrow_rounded), findsOneWidget);

    await tester.tap(find.byIcon(Icons.play_arrow_rounded));
    await tester.pump();

    expect(audio.resumeCalls, 1);
    expect(audio.rawPlayer.pauseCalls, 0);
    expect(audio.rawPlayer.playCalls, 0);
    expect(audio.playbackSnapshot.playing, isTrue);
    expect(find.text('قيد التشغيل'), findsOneWidget);
    expect(find.byIcon(Icons.pause_rounded), findsOneWidget);
    expect(find.text('الحلقة أ'), findsOneWidget);

    audio.emit(
      _snapshotFor(
        a,
        processingState: ProcessingState.buffering,
        playing: false,
      ),
    );
    await tester.pump();
    expect(find.text('متوقف مؤقتًا'), findsOneWidget);
    expect(find.byIcon(Icons.play_arrow_rounded), findsOneWidget);
    expect(find.byKey(progressKey), findsNothing);

    await tester.tap(find.byIcon(Icons.play_arrow_rounded));
    await tester.pump();
    expect(audio.resumeCalls, 2);
    expect(audio.rawPlayer.playCalls, 0);
    expect(find.text('قيد التشغيل'), findsOneWidget);
  });

  testWidgets('slider and skip taps use clamped service seeks only', (
    tester,
  ) async {
    _useTallPlayerSurface(tester);
    final a = _episode('A', title: 'الحلقة أ', artist: 'الفنان أ');
    final audio = _PlayerUiAudioService(_snapshotFor(a, playing: true));
    audio.rawPlayer
      ..rawPosition = const Duration(seconds: 20)
      ..rawDuration = const Duration(minutes: 30);

    await _pumpPlayer(tester, audio, a);
    var slider = tester.widget<Slider>(find.byType(Slider));
    expect(slider.onChanged, isNotNull);
    slider.onChanged!(0.5);
    await tester.pump();
    slider = tester.widget<Slider>(find.byType(Slider));
    expect(slider.value, 0.5);
    expect(audio.seekCalls, isEmpty);
    expect(audio.rawPlayer.seekCalls, 0);

    audio.emit(
      _snapshotFor(
        a,
        processingState: ProcessingState.buffering,
        playing: true,
      ),
    );
    await tester.pump();
    slider = tester.widget<Slider>(find.byType(Slider));
    expect(slider.onChanged, isNull);
    expect(slider.value, 0);

    audio.emit(_snapshotFor(a, playing: true));
    await tester.pump();
    slider = tester.widget<Slider>(find.byType(Slider));
    expect(slider.onChanged, isNotNull);
    expect(slider.value, 0);
    slider.onChanged!(0.5);
    await tester.pump();
    slider = tester.widget<Slider>(find.byType(Slider));
    expect(slider.value, 0.5);

    slider.onChangeEnd!(0.5);
    await tester.pump();
    expect(audio.seekCalls, [const Duration(minutes: 15)]);
    expect(audio.rawPlayer.seekCalls, 0);

    await tester.tap(find.byIcon(Icons.replay_10_rounded));
    await tester.pump();
    expect(audio.seekCalls.last, const Duration(seconds: 10));

    await tester.tap(find.byIcon(Icons.forward_10_rounded));
    await tester.pump();
    expect(audio.seekCalls.last, const Duration(seconds: 30));
    expect(audio.rawPlayer.seekCalls, 0);
    expect(audio.playbackSnapshot.trackId, 'A');
    expect(audio.playbackSnapshot.playing, isTrue);
  });
}
