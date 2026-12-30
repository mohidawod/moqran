import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:just_audio/just_audio.dart';
import 'package:moqran/core/services/audio_player_service.dart';
import 'package:moqran/data/models/channel_episodes.dart';
import 'package:moqran/data/models/channel_model.dart';
import 'package:moqran/data/models/podcast_model.dart';
import 'package:moqran/providers/app_providers.dart';
import 'package:moqran/views/channel_detail_screen.dart';
import 'package:moqran/views/player_screen.dart';

import '../support/fakes.dart';

class _RecordingAudioPlayer implements AudioPlayer {
  @override
  Stream<PlayerState> get playerStateStream =>
      const Stream<PlayerState>.empty();

  @override
  Stream<Duration> get positionStream => const Stream<Duration>.empty();

  @override
  Duration? get duration => Duration.zero;

  @override
  Future<void> seek(final Duration? position, {int? index}) async {}

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _RecordingAudioService implements AudioPlayerService {
  @override
  String? get currentTrackId => lastTrackId;

  @override
  PlaybackSnapshot get playbackSnapshot => PlaybackSnapshot.idle();

  @override
  ValueListenable<PlaybackSnapshot> get playbackState =>
      ValueNotifier(PlaybackSnapshot.idle());

  @override
  final AudioPlayer player = _RecordingAudioPlayer();
  int playCalls = 0;
  String? lastUrl;
  String? lastTitle;
  String? lastTrackId;
  PodcastModel? lastPodcast;

  @override
  Future<void> playAudio(
    String url, {
    String? title,
    String? album,
    String? trackId,
    PodcastModel? podcast,
  }) async {
    playCalls++;
    lastUrl = url;
    lastTitle = title;
    lastTrackId = trackId;
    lastPodcast = podcast;
  }

  @override
  Future<void> pauseAudio() async {}

  @override
  Future<void> resumeCurrentPlayback() async {}

  @override
  Future<void> seekCurrentPlayback(Duration position) async {}

  @override
  Future<void> replayCompletedTrack() async {}

  @override
  Future<void> savePositionNow() async {}

  @override
  Future<void> stopAudio() async {}

  @override
  void dispose() {}
}

final _channel = ChannelModel(
  collectionId: '1200361736',
  collectionName: 'قناة عربية للبودكاست',
  artistName: 'ناشر القناة',
  artworkUrl100: '',
  feedUrl: 'https://example.test/arabic.xml',
);

PodcastModel _episode(String id, String title) {
  return PodcastModel(
    trackId: id,
    trackName: title,
    artistName: 'ناشر القناة',
    artworkUrl100: '',
    previewUrl: 'https://example.test/audio/$id.mp3',
  );
}

ChannelEpisodesResult _remote(List<PodcastModel> episodes) {
  return ChannelEpisodesResult(
    episodes: episodes,
    source: ChannelEpisodesResultSource.remote,
  );
}

class _DetailHarness {
  _DetailHarness({
    required this.container,
    required this.repository,
    required this.audio,
  });

  final ProviderContainer container;
  final FakeChannelRepository repository;
  final _RecordingAudioService audio;
}

Future<_DetailHarness> _pumpChannelDetail(
  WidgetTester tester, {
  Future<ChannelEpisodesResult> Function(String, bool)? onGetChannelEpisodes,
  bool settle = true,
}) async {
  final repository = FakeChannelRepository()
    ..onGetChannelEpisodes = onGetChannelEpisodes;
  final audio = _RecordingAudioService();
  final container = ProviderContainer(
    overrides: [
      channelRepositoryProvider.overrideWithValue(repository),
      hiveServiceProvider.overrideWithValue(FakeHiveService()),
      audioPlayerServiceProvider.overrideWithValue(audio),
    ],
  );
  addTearDown(container.dispose);
  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: MaterialApp(
        builder: (context, child) =>
            Directionality(textDirection: TextDirection.rtl, child: child!),
        home: ChannelDetailScreen(channel: _channel),
      ),
    ),
  );
  if (settle) {
    await tester.pumpAndSettle();
  } else {
    await tester.pump();
  }
  return _DetailHarness(
    container: container,
    repository: repository,
    audio: audio,
  );
}

void main() {
  testWidgets(
    'shows Arabic loading then latest episodes while preserving channel controls',
    (tester) async {
      final gate = Completer<ChannelEpisodesResult>();
      final harness = await _pumpChannelDetail(
        tester,
        onGetChannelEpisodes: (_, __) => gate.future,
        settle: false,
      );
      await tester.pump();
      await tester.pump();

      expect(
        find.text('جارٍ التحقق من حلقات القناة باللغة العربية...'),
        findsOneWidget,
      );
      expect(find.text('قناة عربية للبودكاست'), findsWidgets);
      expect(find.text('ناشر القناة'), findsOneWidget);
      expect(find.text('متابعة القناة'), findsOneWidget);
      expect(find.text('قريباً'), findsNothing);
      expect(
        Directionality.of(
          tester.element(
            find.text('جارٍ التحقق من حلقات القناة باللغة العربية...'),
          ),
        ),
        TextDirection.rtl,
      );

      gate.complete(_remote([_episode('101', 'حلقة عربية أولى')]));
      await tester.pumpAndSettle();

      expect(find.text('أحدث الحلقات المتاحة'), findsOneWidget);
      expect(
        find.text('قد لا تمثل هذه القائمة كل حلقات البودكاست.'),
        findsOneWidget,
      );
      expect(find.text('حلقة عربية أولى'), findsOneWidget);
      expect(find.text('متابعة القناة'), findsOneWidget);
      expect(find.text('رجوع'), findsOneWidget);
      expect(harness.repository.episodeCollectionRequests, ['1200361736']);
      expect(harness.repository.episodeForceRefreshRequests, [false]);
    },
  );

  testWidgets('empty result is distinct and its retry forces a refresh', (
    tester,
  ) async {
    var calls = 0;
    final harness = await _pumpChannelDetail(
      tester,
      onGetChannelEpisodes: (_, forceRefresh) async {
        calls++;
        if (calls == 1) return _remote([]);
        return _remote([_episode('201', 'حلقة بعد التحديث')]);
      },
    );

    expect(
      find.text('لا توجد حلقات عربية متاحة لهذه القناة حالياً'),
      findsOneWidget,
    );
    expect(find.text('قريباً'), findsNothing);

    final refreshButton = find.text('تحديث الحلقات');
    await tester.ensureVisible(refreshButton);
    await tester.pumpAndSettle();
    await tester.tap(refreshButton);
    await tester.pumpAndSettle();

    expect(find.text('حلقة بعد التحديث'), findsOneWidget);
    expect(
      find.text('لا توجد حلقات عربية متاحة لهذه القناة حالياً'),
      findsNothing,
    );
    expect(harness.repository.episodeForceRefreshRequests, [false, true]);
  });

  testWidgets('unverified RSS language shows retryable error, not episodes', (
    tester,
  ) async {
    var calls = 0;
    final harness = await _pumpChannelDetail(
      tester,
      onGetChannelEpisodes: (_, forceRefresh) async {
        calls++;
        if (calls == 1) {
          throw const ChannelEpisodesException(
            ChannelEpisodesFailureKind.rssLanguageUnverified,
            'language missing',
          );
        }
        return _remote([_episode('301', 'حلقة مؤكدة')]);
      },
    );

    expect(
      find.text('تعذر التحقق من أن الحلقات باللغة العربية'),
      findsOneWidget,
    );
    expect(
      find.text(
        'لغة خلاصة البودكاست غير محددة أو غير صالحة. أعد المحاولة لاحقاً.',
      ),
      findsOneWidget,
    );
    expect(find.text('حلقة مؤكدة'), findsNothing);
    expect(find.text('متابعة القناة'), findsOneWidget);

    final retryButton = find.text('إعادة المحاولة');
    await tester.ensureVisible(retryButton);
    await tester.pumpAndSettle();
    await tester.tap(retryButton);
    await tester.pumpAndSettle();

    expect(find.text('حلقة مؤكدة'), findsOneWidget);
    expect(harness.repository.episodeForceRefreshRequests, [false, true]);
  });

  testWidgets('non-Arabic feed is never displayed as an episode list', (
    tester,
  ) async {
    await _pumpChannelDetail(
      tester,
      onGetChannelEpisodes: (_, __) async {
        throw const ChannelEpisodesException(
          ChannelEpisodesFailureKind.nonArabic,
          'English feed',
        );
      },
    );

    expect(find.text('هذا البودكاست ليس باللغة العربية'), findsOneWidget);
    expect(
      find.text(
        'لا يتم عرض الحلقات إلا بعد التحقق من أن لغة خلاصة البودكاست عربية.',
      ),
      findsOneWidget,
    );
    expect(find.text('أحدث الحلقات المتاحة'), findsNothing);
    expect(find.text('إعادة المحاولة'), findsOneWidget);
    expect(find.text('متابعة القناة'), findsOneWidget);
  });

  testWidgets(
    'stale cached episodes show an offline notice and retry refreshes',
    (tester) async {
      var calls = 0;
      final harness = await _pumpChannelDetail(
        tester,
        onGetChannelEpisodes: (_, forceRefresh) async {
          calls++;
          if (calls == 1) {
            return ChannelEpisodesResult(
              episodes: [_episode('401', 'حلقة محفوظة')],
              source: ChannelEpisodesResultSource.staleCache,
            );
          }
          return _remote([_episode('402', 'حلقة محدثة')]);
        },
      );

      expect(find.text('تعذر تحديث الحلقات الآن'), findsOneWidget);
      expect(
        find.text('يتم عرض حلقات محفوظة من آخر تحقق عربي.'),
        findsOneWidget,
      );
      expect(find.text('حلقة محفوظة'), findsOneWidget);
      expect(find.text('أحدث الحلقات المتاحة'), findsOneWidget);

      final retryButton = find.text('إعادة المحاولة');
      await tester.ensureVisible(retryButton);
      await tester.pumpAndSettle();
      await tester.tap(retryButton);
      await tester.pumpAndSettle();

      expect(find.text('حلقة محدثة'), findsOneWidget);
      expect(find.text('حلقة محفوظة'), findsNothing);
      expect(find.text('تعذر تحديث الحلقات الآن'), findsNothing);
      expect(harness.repository.episodeForceRefreshRequests, [false, true]);
    },
  );

  testWidgets(
    'tapping an episode opens existing PlayerScreen with PodcastModel',
    (tester) async {
      final episode = _episode('501', 'حلقة قابلة للتشغيل');
      final harness = await _pumpChannelDetail(
        tester,
        onGetChannelEpisodes: (_, __) async => _remote([episode]),
      );

      await tester.tap(find.text('حلقة قابلة للتشغيل'));
      await tester.pump();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));

      expect(find.byType(PlayerScreen), findsOneWidget);
      expect(harness.audio.playCalls, 1);
      expect(harness.audio.lastUrl, episode.previewUrl);
      expect(harness.audio.lastTrackId, '501');
      expect(harness.audio.lastTitle, 'حلقة قابلة للتشغيل');
      expect(harness.audio.lastPodcast, same(episode));
    },
  );
}
