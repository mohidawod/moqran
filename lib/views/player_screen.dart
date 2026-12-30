import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:just_audio/just_audio.dart';
import 'package:moqran/core/services/audio_player_service.dart';
import 'package:moqran/providers/favorites_provider.dart';
import 'package:moqran/providers/download_provider.dart';
import 'package:moqran/providers/app_providers.dart';
import 'package:moqran/data/models/podcast_model.dart';
import 'package:moqran/view_models/podcast_view_model.dart';

class PlayerScreen extends ConsumerStatefulWidget {
  final PodcastModel podcast;

  const PlayerScreen({super.key, required this.podcast});

  @override
  ConsumerState<PlayerScreen> createState() => _PlayerScreenState();
}

class _PlayerScreenState extends ConsumerState<PlayerScreen> {
  AudioPlayerService get _audioPlayerService =>
      ref.read(audioPlayerServiceProvider);

  bool _isInitialized = false;
  bool _hasError = false;
  String _errorMessage = '';
  double? _sliderFraction;
  String? _sliderTrackId;

  @override
  void initState() {
    super.initState();
    _initPodcast();
  }

  Future<void> _initPodcast() async {
    try {
      if (mounted) {
        setState(() {
          _isInitialized = true;
          _hasError = false;
        });
      }
      
      Future.microtask(() {
        if (mounted) {
          _playCurrentPodcast();
        }
      });
    } catch (e) {
      debugPrint('❌ خطأ في التهيئة: $e');
      if (mounted) {
        setState(() {
          _isInitialized = true;
          _hasError = true;
          _errorMessage = 'فشل في تحميل بيانات الحلقة';
        });
      }
    }
  }

  Future<void> _playCurrentPodcast() async {
    if (!_isInitialized || _hasError || !mounted) return;
    final audioPlayerService = _audioPlayerService;
    final requestedPodcast = _resolveProvisionalPodcast(
      ref.read(downloadNotifierProvider),
    );

    String audioUrl = '';
    if (requestedPodcast.localFilePath != null &&
        requestedPodcast.localFilePath!.isNotEmpty) {
      audioUrl = requestedPodcast.localFilePath!;
    } else if (requestedPodcast.cachedAudioPath != null &&
        requestedPodcast.cachedAudioPath!.isNotEmpty) {
      audioUrl = requestedPodcast.cachedAudioPath!;
    } else {
      audioUrl = requestedPodcast.previewUrl.trim();
    }

    try {
      await audioPlayerService.playAudio(
        audioUrl,
        title: requestedPodcast.trackName,
        trackId: requestedPodcast.trackId,
        podcast: requestedPodcast,
      );
    } catch (e) {
      debugPrint("خطأ في تشغيل الصوت داخل الشاشة: $e");
    }
  }

  PodcastModel _resolveProvisionalPodcast(Iterable<PodcastModel?> downloads) {
    for (final downloaded in downloads) {
      if (downloaded?.trackId == widget.podcast.trackId) {
        return downloaded!;
      }
    }
    return widget.podcast;
  }

  Future<void> _runPlaybackControl(Future<void> Function() action) async {
    try {
      await action();
    } catch (error) {
      debugPrint('تعذر تنفيذ أمر التشغيل: $error');
    }
  }

  String _formatDuration(Duration? duration) {
    if (duration == null) return "0:00";
    String minutes = duration.inMinutes.toString().padLeft(2, '0');
    String seconds = (duration.inSeconds % 60).toString().padLeft(2, '0');
    return "$minutes:$seconds";
  }

  _PlaybackVisualStatus _visualStatusFor(
    _PlayerPlaybackViewState playbackView,
  ) {
    if (!playbackView.hasCommittedTrack) {
      return _PlaybackVisualStatus.loading;
    }
    switch (playbackView.processingState) {
      case ProcessingState.loading:
        return _PlaybackVisualStatus.loading;
      case ProcessingState.buffering:
        return playbackView.playing
            ? _PlaybackVisualStatus.buffering
            : _PlaybackVisualStatus.paused;
      case ProcessingState.completed:
        return _PlaybackVisualStatus.completed;
      case ProcessingState.ready:
        return playbackView.playing
            ? _PlaybackVisualStatus.playing
            : _PlaybackVisualStatus.paused;
      case ProcessingState.idle:
        return _PlaybackVisualStatus.paused;
    }
  }

  String _statusLabelFor(_PlaybackVisualStatus status) {
    switch (status) {
      case _PlaybackVisualStatus.loading:
        return 'جارٍ تحميل الحلقة…';
      case _PlaybackVisualStatus.buffering:
        return 'جارٍ تحميل جزء من الصوت…';
      case _PlaybackVisualStatus.playing:
        return 'قيد التشغيل';
      case _PlaybackVisualStatus.paused:
        return 'متوقف مؤقتًا';
      case _PlaybackVisualStatus.completed:
        return 'انتهت الحلقة';
    }
  }

  String? _playbackNoticeFor(_PlayerPlaybackViewState playbackView) {
    final error = playbackView.error;
    if (error == null || !playbackView.hasCommittedTrack) return null;
    switch (error.phase) {
      case PlaybackFailurePhase.sourceSwitch:
      case PlaybackFailurePhase.playback:
        return 'تعذر تشغيل الحلقة الجديدة، وتمت العودة إلى الحلقة السابقة.';
      case PlaybackFailurePhase.completion:
      case PlaybackFailurePhase.control:
        return error.message;
    }
  }

  Widget _buildPlaybackControlIcon(
    _PlaybackVisualStatus status,
    bool isPlaying,
  ) {
    if (status == _PlaybackVisualStatus.loading ||
        status == _PlaybackVisualStatus.buffering) {
      return const SizedBox(
        width: 32,
        height: 32,
        child: CircularProgressIndicator(
          key: ValueKey('playback-control-progress'),
          strokeWidth: 3,
          color: Colors.white,
        ),
      );
    }
    if (status == _PlaybackVisualStatus.completed) {
      return const Icon(
        Icons.replay_rounded,
        key: ValueKey('playback-control-replay'),
        color: Colors.white,
        size: 44,
      );
    }
    return Icon(
      isPlaying ? Icons.pause_rounded : Icons.play_arrow_rounded,
      color: Colors.white,
      size: 48,
    );
  }

  Widget _buildInitialPlaybackError(
    BuildContext context,
    ThemeData theme,
    PodcastModel provisionalPodcast,
  ) {
    return Scaffold(
      backgroundColor: theme.scaffoldBackgroundColor,
      appBar: AppBar(
        backgroundColor: Colors.transparent,
        elevation: 0,
        leading: IconButton(
          icon: const Icon(Icons.expand_more_rounded, size: 28),
          onPressed: () => Navigator.pop(context),
        ),
      ),
      body: Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(
                Icons.error_outline_rounded,
                size: 64,
                color: theme.colorScheme.error,
              ),
              const SizedBox(height: 16),
              Text(
                'تعذر تشغيل هذه الحلقة. تحقق من توفر الصوت ثم أعد المحاولة.',
                key: const ValueKey('playback-initial-error'),
                style: theme.textTheme.titleMedium,
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 12),
              Text(
                'الحلقة المطلوبة: ${provisionalPodcast.trackName}',
                key: const ValueKey('playback-provisional-context'),
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.hintColor,
                ),
                textAlign: TextAlign.center,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
              ),
              const SizedBox(height: 24),
              ElevatedButton(
                onPressed: () => Navigator.pop(context),
                child: const Text('عودة'),
              ),
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    if (!_isInitialized) {
      return Scaffold(
        backgroundColor: theme.scaffoldBackgroundColor,
        body: const Center(child: CircularProgressIndicator.adaptive()),
      );
    }

    if (_hasError) {
      return Scaffold(
        backgroundColor: theme.scaffoldBackgroundColor,
        appBar: AppBar(
          backgroundColor: Colors.transparent,
          elevation: 0,
          leading: IconButton(
            icon: const Icon(Icons.expand_more_rounded, size: 28),
            onPressed: () => Navigator.pop(context),
          ),
        ),
        body: Center(
          child: Padding(
            padding: const EdgeInsets.all(24.0),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Icon(Icons.error_outline_rounded, size: 64, color: theme.colorScheme.error),
                const SizedBox(height: 16),
                Text(_errorMessage, style: theme.textTheme.titleMedium),
                const SizedBox(height: 24),
                ElevatedButton(
                  onPressed: () => Navigator.pop(context),
                  child: const Text('عودة'),
                ),
              ],
            ),
          ),
        ),
      );
    }
    
    final favoritesList = ref.watch(favoritesNotifierProvider);
    final downloadsList = ref.watch(downloadNotifierProvider);
    final playbackListenable = ref.watch(playbackStateListenableProvider);

    return _PlaybackViewBuilder(
      valueListenable: playbackListenable,
      builder: (context, playbackView) {
        final committedPodcast = playbackView.committedPodcast;
        final displayPodcast =
            committedPodcast ?? _resolveProvisionalPodcast(downloadsList);
        final isFavorite = favoritesList.any(
          (podcast) => podcast.trackId == displayPodcast.trackId,
        );
        final downloadedItem = downloadsList.cast<PodcastModel?>().firstWhere(
          (podcast) => podcast?.trackId == displayPodcast.trackId,
          orElse: () => null,
        );
        final isDownloaded = downloadedItem != null;
        final visualStatus = _visualStatusFor(playbackView);
        final isPlaying = playbackView.playing;
        final notice = _playbackNoticeFor(playbackView);
        final canSeek =
            playbackView.hasCommittedTrack &&
            playbackView.processingState == ProcessingState.ready;
        final canPause =
            canSeek &&
            visualStatus == _PlaybackVisualStatus.playing;
        final canResume =
            playbackView.hasCommittedTrack &&
            !playbackView.playing &&
            (playbackView.processingState == ProcessingState.ready ||
                playbackView.processingState == ProcessingState.buffering);
        final canReplay = visualStatus == _PlaybackVisualStatus.completed;
        final canUsePrimaryControl = canPause || canResume || canReplay;

        if (committedPodcast == null && playbackView.error != null) {
          return _buildInitialPlaybackError(context, theme, displayPodcast);
        }

        final screenWidth = MediaQuery.of(context).size.width;
        final artworkSize = screenWidth * 0.82;

        return Scaffold(
          backgroundColor: theme.scaffoldBackgroundColor,
          appBar: AppBar(
            backgroundColor: Colors.transparent,
            elevation: 0,
            leading: IconButton(
              icon: const Icon(Icons.expand_more_rounded, size: 28),
              onPressed: () => Navigator.pop(context),
            ),
            title: Text(
              'مشغل البودكاست',
              style: TextStyle(
                fontSize: 14,
                fontWeight: FontWeight.w500,
                letterSpacing: 0.5,
                color: theme.hintColor,
              ),
            ),
            centerTitle: true,
          ),
          body: SafeArea(
            child: SingleChildScrollView(
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 20.0, vertical: 8.0),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.center,
                  children: [
                    const SizedBox(height: 16),
                    
                    // ========== ARTWORK ==========
                    Container(
                      width: artworkSize,
                      height: artworkSize,
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(24),
                        boxShadow: [
                          BoxShadow(
                            color: Colors.black.withValues(alpha: 0.12),
                            blurRadius: 24,
                            offset: const Offset(0, 8),
                          ),
                          BoxShadow(
                            color: Colors.black.withValues(alpha: 0.06),
                            blurRadius: 8,
                            offset: const Offset(0, 2),
                          ),
                        ],
                      ),
                      child: ClipRRect(
                        borderRadius: BorderRadius.circular(24),
                        child: displayPodcast.artworkUrl100.isNotEmpty
                            ? Image.network(
                                displayPodcast.artworkUrl100,
                                width: artworkSize,
                                height: artworkSize,
                                fit: BoxFit.cover,
                                errorBuilder: (context, error, stackTrace) => Container(
                                  width: artworkSize,
                                  height: artworkSize,
                                  color: theme.cardColor,
                                  child: Icon(
                                    Icons.podcasts_rounded, 
                                    size: 80, 
                                    color: theme.hintColor,
                                  ),
                                ),
                              )
                            : Container(
                                width: artworkSize,
                                height: artworkSize,
                                color: theme.cardColor,
                                child: Icon(
                                  Icons.podcasts_rounded, 
                                  size: 80, 
                                  color: theme.hintColor,
                                ),
                              ),
                      ),
                    ),
                    
                    const SizedBox(height: 28),

                    // ========== TITLE & ARTIST SECTION ==========
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                displayPodcast.trackName,
                                style: theme.textTheme.titleLarge?.copyWith(
                                  fontSize: 22,
                                  fontWeight: FontWeight.w700,
                                  height: 1.3,
                                ) ?? const TextStyle(
                                  fontSize: 22,
                                  fontWeight: FontWeight.w700,
                                  height: 1.3,
                                ),
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                              ),
                              const SizedBox(height: 10),
                              Text(
                                displayPodcast.artistName,
                                style: TextStyle(
                                  color: theme.hintColor,
                                  fontSize: 15,
                                  fontWeight: FontWeight.w400,
                                  letterSpacing: 0.3,
                                ),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ],
                          ),
                        ),
                        Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            IconButton(
                              icon: Icon(
                                isDownloaded ? Icons.download_done_rounded : Icons.download_rounded,
                                color: isDownloaded ? theme.primaryColor : theme.iconTheme.color,
                                size: 26,
                              ),
                              onPressed: isDownloaded
                                  ? null
                                  : () async {
                                      try {
                                        await ref
                                            .read(
                                              downloadNotifierProvider.notifier,
                                            )
                                            .downloadEpisode(displayPodcast);
                                        if (!context.mounted) return;
                                        ScaffoldMessenger.of(
                                          context,
                                        ).showSnackBar(
                                          const SnackBar(
                                            content: Text(
                                              'تم حفظ الحلقة في التحميلات.',
                                            ),
                                          ),
                                        );
                                      } catch (error) {
                                        debugPrint(
                                          'تعذر تنزيل الحلقة: $error',
                                        );
                                        if (!context.mounted) return;
                                        ScaffoldMessenger.of(
                                          context,
                                        ).showSnackBar(
                                          const SnackBar(
                                            content: Text(
                                              'تعذر تنزيل الحلقة. حاول مرة أخرى.',
                                            ),
                                          ),
                                        );
                                      }
                                    },
                            ),
                            IconButton(
                              icon: Icon(
                                isFavorite ? Icons.favorite_rounded : Icons.favorite_border_rounded,
                                color: isFavorite ? theme.colorScheme.error : theme.iconTheme.color,
                                size: 26,
                              ),
                              onPressed: () {
                                ref.read(favoritesNotifierProvider.notifier).toggleFavorite(displayPodcast);
                              },
                            ),
                          ],
                        )
                      ],
                    ),
                    
                    const SizedBox(height: 16),
                    Text(
                      _statusLabelFor(visualStatus),
                      key: const ValueKey('playback-status-label'),
                      style: theme.textTheme.labelLarge?.copyWith(
                        color: visualStatus == _PlaybackVisualStatus.playing
                            ? theme.primaryColor
                            : theme.hintColor,
                        fontWeight: FontWeight.w600,
                      ),
                      textAlign: TextAlign.center,
                    ),
                    if (notice != null) ...[
                      const SizedBox(height: 16),
                      Container(
                        width: double.infinity,
                        padding: const EdgeInsets.symmetric(
                          horizontal: 14,
                          vertical: 10,
                        ),
                        decoration: BoxDecoration(
                          color: theme.colorScheme.error.withValues(alpha: 0.08),
                          borderRadius: BorderRadius.circular(12),
                        ),
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Icon(
                              Icons.info_outline_rounded,
                              size: 20,
                              color: theme.colorScheme.error,
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Text(
                                notice,
                                key: const ValueKey('playback-notice'),
                                style: theme.textTheme.bodySmall?.copyWith(
                                  color: theme.hintColor,
                                  height: 1.4,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                    const SizedBox(height: 32),

                    // ========== PROGRESS SECTION ==========
                    StreamBuilder<Duration>(
                      stream: _audioPlayerService.player.positionStream,
                      builder: (context, snapshot) {
                        final position = snapshot.data ?? Duration.zero;
                        final duration = _audioPlayerService.player.duration ?? Duration.zero;
                        
                        double sliderValue = 0.0;
                        if (duration.inMilliseconds > 0) {
                          sliderValue = position.inMilliseconds / duration.inMilliseconds;
                          if (sliderValue > 1.0) sliderValue = 1.0;
                        }
                        if (!canSeek ||
                            (_sliderTrackId != null &&
                                _sliderTrackId != playbackView.trackId)) {
                          _sliderFraction = null;
                          _sliderTrackId = null;
                        }
                        final displayedSliderValue = canSeek
                            ? (_sliderFraction ?? sliderValue)
                            : sliderValue;

                        return Column(
                          children: [
                            SliderTheme(
                              data: SliderTheme.of(context).copyWith(
                                activeTrackColor: theme.primaryColor,
                                inactiveTrackColor: theme.hintColor.withValues(alpha: 0.2),
                                thumbColor: theme.primaryColor,
                                overlayColor: theme.primaryColor.withValues(alpha: 0.15),
                                trackHeight: 4,
                                thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 8),
                                overlayShape: const RoundSliderOverlayShape(overlayRadius: 20),
                              ),
                              child: Slider(
                                value: displayedSliderValue,
                                onChanged: canSeek
                                    ? (value) {
                                        setState(() {
                                          _sliderFraction = value;
                                          _sliderTrackId =
                                              playbackView.trackId;
                                        });
                                      }
                                    : null,
                                onChangeEnd: canSeek
                                    ? (value) {
                                        final target = Duration(
                                          milliseconds:
                                              (value * duration.inMilliseconds)
                                                  .toInt(),
                                        );
                                        setState(() {
                                          _sliderFraction = null;
                                          _sliderTrackId = null;
                                        });
                                        _runPlaybackControl(
                                          () => _audioPlayerService
                                              .seekCurrentPlayback(target),
                                        );
                                      }
                                    : null,
                              ),
                            ),
                            Padding(
                              padding: const EdgeInsets.symmetric(horizontal: 8.0),
                              child: Row(
                                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                children: [
                                  Text(
                                    _formatDuration(position),
                                    style: TextStyle(color: theme.hintColor, fontSize: 13, fontWeight: FontWeight.w500),
                                  ),
                                  Text(
                                    _formatDuration(duration),
                                    style: TextStyle(color: theme.hintColor, fontSize: 13, fontWeight: FontWeight.w500),
                                  ),
                                ],
                              ),
                            ),
                          ],
                        );
                      }
                    ),

                    const SizedBox(height: 36),

                    // ========== PLAYBACK CONTROLS ==========
                    Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      crossAxisAlignment: CrossAxisAlignment.center,
                      children: [
                        Container(
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            color: theme.cardColor.withValues(alpha: 0.5),
                          ),
                          child: IconButton(
                            icon: Icon(Icons.replay_10_rounded, color: theme.iconTheme.color, size: 38),
                            onPressed: canSeek
                                ? () {
                                    final currentPos =
                                        _audioPlayerService.player.position;
                                    final newPos =
                                        currentPos - const Duration(seconds: 10);
                                    _runPlaybackControl(
                                      () => _audioPlayerService
                                          .seekCurrentPlayback(
                                            newPos < Duration.zero
                                                ? Duration.zero
                                                : newPos,
                                          ),
                                    );
                                  }
                                : null,
                            padding: const EdgeInsets.all(12),
                            constraints: const BoxConstraints(minWidth: 56, minHeight: 56),
                          ),
                        ),
                        
                        const SizedBox(width: 24),
                        
                        GestureDetector(
                          onTap: canUsePrimaryControl
                              ? () => _runPlaybackControl(() {
                                    if (canReplay) {
                                      return _audioPlayerService
                                          .replayCompletedTrack();
                                    }
                                    if (canPause) {
                                      return _audioPlayerService.pauseAudio();
                                    }
                                    return _audioPlayerService
                                        .resumeCurrentPlayback();
                                  })
                              : null,
                          child: Container(
                            height: 80,
                            width: 80,
                            decoration: BoxDecoration(
                              color: theme.primaryColor,
                              shape: BoxShape.circle,
                              boxShadow: [
                                BoxShadow(
                                  color: theme.primaryColor.withValues(alpha: 0.3),
                                  blurRadius: 16,
                                  offset: const Offset(0, 4),
                                ),
                              ],
                            ),
                            child: _buildPlaybackControlIcon(
                              visualStatus,
                              isPlaying,
                            ),
                          ),
                        ),
                        
                        const SizedBox(width: 24),
                        
                        Container(
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            color: theme.cardColor.withValues(alpha: 0.5),
                          ),
                          child: IconButton(
                            icon: Icon(Icons.forward_10_rounded, color: theme.iconTheme.color, size: 38),
                            onPressed: canSeek
                                ? () {
                                    final currentPos =
                                        _audioPlayerService.player.position;
                                    final duration =
                                        _audioPlayerService.player.duration ??
                                        Duration.zero;
                                    final newPos =
                                        currentPos + const Duration(seconds: 10);
                                    _runPlaybackControl(
                                      () => _audioPlayerService
                                          .seekCurrentPlayback(
                                            newPos > duration
                                                ? duration
                                                : newPos,
                                          ),
                                    );
                                  }
                                : null,
                            padding: const EdgeInsets.all(12),
                            constraints: const BoxConstraints(minWidth: 56, minHeight: 56),
                          ),
                        ),
                      ],
                    ),
                    
                    const SizedBox(height: 24),
                  ],
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}

enum _PlaybackVisualStatus { loading, buffering, playing, paused, completed }

class _PlayerPlaybackViewState {
  const _PlayerPlaybackViewState({
    required this.trackId,
    required this.podcast,
    required this.processingState,
    required this.playing,
    required this.error,
  });

  factory _PlayerPlaybackViewState.fromSnapshot(PlaybackSnapshot snapshot) {
    return _PlayerPlaybackViewState(
      trackId: snapshot.trackId,
      podcast: snapshot.podcast,
      processingState: snapshot.processingState,
      playing: snapshot.playing,
      error: snapshot.error,
    );
  }

  final String? trackId;
  final PodcastModel? podcast;
  final ProcessingState processingState;
  final bool playing;
  final PlaybackError? error;

  bool get hasCommittedTrack => trackId != null && podcast != null;
  PodcastModel? get committedPodcast => hasCommittedTrack ? podcast : null;

  @override
  bool operator ==(Object other) {
    return other is _PlayerPlaybackViewState &&
        other.trackId == trackId &&
        identical(other.podcast, podcast) &&
        other.processingState == processingState &&
        other.playing == playing &&
        identical(other.error, error);
  }

  @override
  int get hashCode =>
      Object.hash(trackId, podcast, processingState, playing, error);
}

class _PlaybackViewBuilder extends StatefulWidget {
  const _PlaybackViewBuilder({
    required this.valueListenable,
    required this.builder,
  });

  final ValueListenable<PlaybackSnapshot> valueListenable;
  final Widget Function(
    BuildContext context,
    _PlayerPlaybackViewState playbackView,
  ) builder;

  @override
  State<_PlaybackViewBuilder> createState() => _PlaybackViewBuilderState();
}

class _PlaybackViewBuilderState extends State<_PlaybackViewBuilder> {
  late _PlayerPlaybackViewState _selected;

  @override
  void initState() {
    super.initState();
    _selected = _PlayerPlaybackViewState.fromSnapshot(
      widget.valueListenable.value,
    );
    widget.valueListenable.addListener(_handleSnapshotChanged);
  }

  @override
  void didUpdateWidget(covariant _PlaybackViewBuilder oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.valueListenable, widget.valueListenable)) {
      oldWidget.valueListenable.removeListener(_handleSnapshotChanged);
      widget.valueListenable.addListener(_handleSnapshotChanged);
    }
    _selected = _PlayerPlaybackViewState.fromSnapshot(
      widget.valueListenable.value,
    );
  }

  void _handleSnapshotChanged() {
    final next = _PlayerPlaybackViewState.fromSnapshot(
      widget.valueListenable.value,
    );
    if (next == _selected) return;
    setState(() => _selected = next);
  }

  @override
  void dispose() {
    widget.valueListenable.removeListener(_handleSnapshotChanged);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.builder(context, _selected);
}
