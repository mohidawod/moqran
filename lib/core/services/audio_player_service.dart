import 'dart:convert';
import 'dart:io';
import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:just_audio/just_audio.dart';
import 'package:just_audio_background/just_audio_background.dart';
import 'package:audio_session/audio_session.dart';
import 'package:path_provider/path_provider.dart';
import 'package:dio/dio.dart';
import '../../data/models/podcast_model.dart';
import 'hive_service.dart';

class AudioPlayerService {
  final AudioPlayer _audioPlayer = AudioPlayer();
  final Dio _dio;
  final HiveService _hiveService;
  AudioPlayer get player => _audioPlayer;

  String? _currentTrackId;
  bool _isSavingPosition = false;

  AudioPlayerService({
    required Dio dio,
    required HiveService hiveService,
  }) : _dio = dio,
       _hiveService = hiveService {
    _initAudioSession();
    _setupPositionListener();
  }

  Future<void> _initAudioSession() async {
    final session = await AudioSession.instance;
    await session.configure(const AudioSessionConfiguration.music());
  }

  void _setupPositionListener() {
    _audioPlayer.positionStream.listen((position) {
      if (_currentTrackId != null && !_isSavingPosition) {
        _saveCurrentPosition(position.inSeconds);
      }
    });
  }

  Future<void> _saveCurrentPosition(int seconds) async {
    if (_currentTrackId == null) return;
    if (seconds % 5 != 0) return;

    _isSavingPosition = true;
    try {
      await _hiveService.updateLastPosition(_currentTrackId!, seconds);
    } catch (e) {
      debugPrint('خطأ في حفظ الموضع: $e');
    } finally {
      _isSavingPosition = false;
    }
  }

  /// اسم ملف ثابت ومستقر عبر إصدارات التطبيق (بدل الاعتماد على hashCode)
  String _fileNameForUrl(String url) {
    final digest = md5.convert(utf8.encode(url));
    return '$digest.mp3';
  }

  Future<String?> _getCachedAudioPath(String url) async {
    final String fileName = _fileNameForUrl(url);
    final Directory appDir = await getApplicationDocumentsDirectory();
    final File file = File('${appDir.path}/audio_cache/$fileName');

    if (await file.exists()) {
      return file.path;
    }
    return null;
  }

  Future<String> _cacheAudio(String url) async {
    final String fileName = _fileNameForUrl(url);
    final Directory appDir = await getApplicationDocumentsDirectory();
    final String cacheDir = '${appDir.path}/audio_cache';

    await Directory(cacheDir).create(recursive: true);

    final String filePath = '$cacheDir/$fileName';
    await _dio.download(url, filePath);
    debugPrint('تم تخزين الصوت في: $filePath');

    return filePath;
  }

  Future<void> playAudio(
    String url, {
    String? title,
    String? album,
    String? trackId,
    PodcastModel? podcast,
  }) async {
    if (url.isEmpty) {
      throw Exception("رابط فارغ.");
    }

    final isLocalFile = !url.startsWith('http://') && !url.startsWith('https://');
    final lowerUrl = url.toLowerCase();

    // تحقق من صحة الروابط فقط إذا كانت من الإنترنت
    if (!isLocalFile && (lowerUrl.contains('podcast.apple.com') || lowerUrl.contains('.html'))) {
      throw Exception("رابط غير صالح.");
    }

    try {
      _currentTrackId = trackId;

      // ✅ نضمن وجود سجل الحلقة في episodesBox قبل أي حفظ لاحق للموضع/الكاش،
      // وهذا يحل مشكلة أن الحلقات غير المفضلة لم تكن تُحفظ لها بيانات إطلاقاً.
      PodcastModel? episodeRecord;
      if (trackId != null) {
        episodeRecord = await _hiveService.upsertEpisode(
          podcast ??
              PodcastModel(
                trackId: trackId,
                trackName: title ?? '',
                artistName: album ?? '',
                artworkUrl100: '',
                previewUrl: url,
              ),
          lastPlayedAt: DateTime.now(),
        );
      }

      Uri finalUri;
      final downloadedPath =
          episodeRecord?.isDownloaded == true ? episodeRecord?.localFilePath : null;

      if (isLocalFile) {
        // إذا كان الرابط هو مسار لملف محلي
        final file = File(url);
        if (!await file.exists()) {
          throw Exception("الملف المحلي غير موجود.");
        }
        finalUri = Uri.file(url);
        debugPrint('التشغيل من مسار محلي مباشر');
      } else if (downloadedPath != null && await File(downloadedPath).exists()) {
        // إذا كانت الحلقة محملة مسبقاً عبر ميزة التحميل
        finalUri = Uri.file(downloadedPath);
        debugPrint('التشغيل من ملف محمَّل دائم (بدون إنترنت)');
      } else {
        // إذا كان رابط إنترنت، نتحقق من الكاش المؤقت أولاً
        String? cachedPath = await _getCachedAudioPath(url);

        if (cachedPath != null) {
          finalUri = Uri.file(cachedPath);
          debugPrint('التشغيل من الكاش المؤقت');
        } else {
          finalUri = Uri.parse(url);
          debugPrint('التشغيل من الإنترنت');

          // بدء التخزين المؤقت (Caching) في الخلفية
          _cacheAudio(url).then((path) async {
            if (trackId != null) {
              await _hiveService.updateLastPosition(trackId, episodeRecord?.lastPosition ?? 0);
              await _hiveService.upsertEpisode(
                episodeRecord ??
                    PodcastModel(
                      trackId: trackId,
                      trackName: title ?? '',
                      artistName: album ?? '',
                      artworkUrl100: '',
                      previewUrl: url,
                    ),
                cachedAudioPath: path,
              );
            }
          }).catchError((e) {
            debugPrint("خطأ في التخزين المؤقت: $e");
            return null;
          });
        }
      }

      // إعداد مصدر الصوت
      await _audioPlayer.setAudioSource(
        AudioSource.uri(
          finalUri,
          tag: MediaItem(
            id: trackId ?? url.hashCode.toString(),
            album: album ?? "Moqran",
            title: title ?? "جاري التشغيل",
          ),
        ),
      );

      // استعادة موضع التوقف من قاعدة البيانات الموحدة
      if (trackId != null) {
        final saved = _hiveService.getEpisode(trackId);
        if (saved != null && saved.lastPosition > 0) {
          await _audioPlayer.seek(Duration(seconds: saved.lastPosition));
          debugPrint('استئناف من ${saved.lastPosition} ثانية');
        }
      }

      await _audioPlayer.play();
    } catch (e) {
      debugPrint("خطأ في playAudio: $e");
      throw Exception(e.toString());
    }
  }

  Future<void> savePositionNow() async {
    if (_currentTrackId == null) return;
    try {
      final position = _audioPlayer.position.inSeconds;
      await _hiveService.updateLastPosition(_currentTrackId!, position);
      debugPrint('حفظ فوري: $position ثانية');
    } catch (e) {
      debugPrint('خطأ: $e');
    }
  }

  Future<void> stopAudio() async {
    await savePositionNow();
    await _audioPlayer.stop();
  }

  Future<void> pauseAudio() async {
    await savePositionNow();
    await _audioPlayer.pause();
  }

  void dispose() {
    savePositionNow();
    _audioPlayer.dispose();
  }
}
