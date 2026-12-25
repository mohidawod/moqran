import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:just_audio/just_audio.dart';
import 'package:moqran/core/services/audio_player_service.dart';
import 'package:moqran/providers/favorites_provider.dart';
import 'package:moqran/providers/download_provider.dart';
import 'package:moqran/providers/app_providers.dart';
import 'package:moqran/data/models/podcast_model.dart';

class PlayerScreen extends ConsumerStatefulWidget {
  final dynamic podcast;

  const PlayerScreen({super.key, required this.podcast});

  @override
  ConsumerState<PlayerScreen> createState() => _PlayerScreenState();
}

class _PlayerScreenState extends ConsumerState<PlayerScreen> {
  AudioPlayerService get _audioPlayerService =>
      ref.read(audioPlayerServiceProvider);

  late PodcastModel _currentPodcastModel;
  bool _isInitialized = false;
  bool _hasError = false;
  String _errorMessage = '';

  @override
  void initState() {
    super.initState();
    _initPodcast();
  }

  Future<void> _initPodcast() async {
    try {
      if (widget.podcast is PodcastModel) {
        _currentPodcastModel = widget.podcast;
      } else if (widget.podcast is Map<String, dynamic>) {
        _currentPodcastModel = PodcastModel.fromJson(widget.podcast);
      } else {
        throw Exception('نوع البيانات المرسلة للمشغل غير مدعوم');
      }
      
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
    
    // التحقق من وجود نسخة محملة مسبقاً وتحديث النموذج إن وجدت
    final downloads = ref.read(downloadNotifierProvider);
    final downloadedMatch = downloads.cast<PodcastModel?>().firstWhere(
      (p) => p?.trackId == _currentPodcastModel.trackId,
      orElse: () => null,
    );

    if (downloadedMatch != null) {
      _currentPodcastModel = downloadedMatch;
    }

    String audioUrl = '';
    if (_currentPodcastModel.localFilePath != null && _currentPodcastModel.localFilePath!.isNotEmpty) {
      audioUrl = _currentPodcastModel.localFilePath!;
    } else if (_currentPodcastModel.cachedAudioPath != null && _currentPodcastModel.cachedAudioPath!.isNotEmpty) {
      audioUrl = _currentPodcastModel.cachedAudioPath!;
    } else {
      audioUrl = _currentPodcastModel.previewUrl.trim();
    }
    
    if (audioUrl.isEmpty) {
      _showErrorDialog('رابط الصوت غير متوفر لهذه الحلقة');
      return;
    }

    try {
      await _audioPlayerService.playAudio(
        audioUrl,
        title: _currentPodcastModel.trackName,
        trackId: _currentPodcastModel.trackId,
        podcast: _currentPodcastModel,
      );
      
      if (_currentPodcastModel.lastPosition > 0) {
        await _audioPlayerService.player.seek(Duration(seconds: _currentPodcastModel.lastPosition));
        debugPrint('تم استعادة موضع التوقف: ${_currentPodcastModel.lastPosition} ثانية');
      }
    } catch (e) {
      debugPrint("خطأ في تشغيل الصوت داخل الشاشة: $e");
      _showErrorDialog('حدث خطأ في تشغيل الصوت. تأكد من اتصالك بالإنترنت.');
    }
  }

  void _showErrorDialog(String message) {
    if (!mounted) return;
    showDialog(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('خطأ'),
        content: Text(message),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('حسناً'),
          ),
        ],
      ),
    );
  }

  String _formatDuration(Duration? duration) {
    if (duration == null) return "0:00";
    String minutes = duration.inMinutes.toString().padLeft(2, '0');
    String seconds = (duration.inSeconds % 60).toString().padLeft(2, '0');
    return "$minutes:$seconds";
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
    
    // مراقبة القوائم لتحديث الحالة تفاعلياً
    final favoritesList = ref.watch(favoritesNotifierProvider);
    final isFavorite = favoritesList.any((p) => p.trackId == _currentPodcastModel.trackId);
    
    final downloadsList = ref.watch(downloadNotifierProvider);
    final downloadedItem = downloadsList.cast<PodcastModel?>().firstWhere(
      (p) => p?.trackId == _currentPodcastModel.trackId,
      orElse: () => null,
    );

    // تحديث المرجع المحلي إذا تغير مسار التحميل
    if (downloadedItem != null) {
      _currentPodcastModel = downloadedItem;
    }
    final isDownloaded = downloadedItem != null;

    final screenWidth = MediaQuery.of(context).size.width;
    final artworkSize = screenWidth * 0.82;

    return StreamBuilder<PlayerState>(
      stream: _audioPlayerService.player.playerStateStream,
      builder: (context, playerStateSnapshot) {
        final playerState = playerStateSnapshot.data;
        final isPlaying = playerState?.playing ?? false;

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
                        child: _currentPodcastModel.artworkUrl100.isNotEmpty
                            ? Image.network(
                                _currentPodcastModel.artworkUrl100,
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
                                _currentPodcastModel.trackName,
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
                                _currentPodcastModel.artistName,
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
                                  : () {
                                      ref.read(downloadNotifierProvider.notifier).downloadEpisode(_currentPodcastModel);
                                      ScaffoldMessenger.of(context).showSnackBar(
                                        const SnackBar(content: Text('جاري بدء التحميل...')),
                                      );
                                    },
                            ),
                            IconButton(
                              icon: Icon(
                                isFavorite ? Icons.favorite_rounded : Icons.favorite_border_rounded,
                                color: isFavorite ? theme.colorScheme.error : theme.iconTheme.color,
                                size: 26,
                              ),
                              onPressed: () {
                                ref.read(favoritesNotifierProvider.notifier).toggleFavorite(_currentPodcastModel);
                              },
                            ),
                          ],
                        )
                      ],
                    ),
                    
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
                                value: sliderValue,
                                onChanged: (value) {
                                  final newPosition = Duration(milliseconds: (value * duration.inMilliseconds).toInt());
                                  _audioPlayerService.player.seek(newPosition);
                                },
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
                            onPressed: () {
                              final currentPos = _audioPlayerService.player.position;
                              final newPos = currentPos - const Duration(seconds: 10);
                              _audioPlayerService.player.seek(newPos < Duration.zero ? Duration.zero : newPos);
                            },
                            padding: const EdgeInsets.all(12),
                            constraints: const BoxConstraints(minWidth: 56, minHeight: 56),
                          ),
                        ),
                        
                        const SizedBox(width: 24),
                        
                        GestureDetector(
                          onTap: () async {
                            if (isPlaying) {
                              try {
                                await _audioPlayerService.player.pause();
                              } catch (e) {
                                await _audioPlayerService.pauseAudio();
                              }
                            } else {
                              await _audioPlayerService.player.play();
                            }
                          },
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
                            child: Icon(
                              isPlaying ? Icons.pause_rounded : Icons.play_arrow_rounded,
                              color: Colors.white,
                              size: 48,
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
                            onPressed: () {
                              final currentPos = _audioPlayerService.player.position;
                              final duration = _audioPlayerService.player.duration ?? Duration.zero;
                              final newPos = currentPos + const Duration(seconds: 10);
                              _audioPlayerService.player.seek(newPos > duration ? duration : newPos);
                            },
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
