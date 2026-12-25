import 'package:hive/hive.dart';

part 'podcast_model.g.dart';

const Object _unset = Object();

@HiveType(typeId: 0)
class PodcastModel {
  @HiveField(0)
  final String trackId;

  @HiveField(1)
  final String trackName;

  @HiveField(2)
  final String artistName;

  @HiveField(3)
  final String artworkUrl100;

  @HiveField(4)
  final String previewUrl;

  @HiveField(5)
  final String? localFilePath;

  @HiveField(6)
  final String? cachedAudioPath;

  @HiveField(7)
  final int lastPosition;

  @HiveField(8)
  final DateTime lastModified;

  @HiveField(9)
  final bool isDownloaded;

  @HiveField(10)
  final DateTime? lastPlayedAt;

  @HiveField(11)
  final DateTime? downloadedAt;

  PodcastModel({
    required this.trackId,
    required this.trackName,
    required this.artistName,
    required this.artworkUrl100,
    required this.previewUrl,
    this.localFilePath,
    this.cachedAudioPath,
    this.lastPosition = 0,
    DateTime? lastModified,
    this.isDownloaded = false,
    this.lastPlayedAt,
    this.downloadedAt,
  }) : lastModified = lastModified ?? DateTime.now();

  factory PodcastModel.fromJson(Map<String, dynamic> json) {
    return PodcastModel(
      trackId: json['trackId']?.toString() ?? '',

      trackName: json['trackName']?.toString() ??
          json['collectionName']?.toString() ??
          'بدون اسم',

      artistName: json['artistName']?.toString() ?? 'غير معروف',

      artworkUrl100:
          json['artworkUrl600']?.toString() ??
          json['artworkUrl512']?.toString() ??
          json['artworkUrl300']?.toString() ??
          json['artworkUrl160']?.toString() ??
          json['artworkUrl100']?.toString() ??
          json['artworkUrl60']?.toString() ??
          json['artworkUrl30']?.toString() ??
          '',

      previewUrl: (json['episodeUrl'] ??
              json['previewUrl'] ??
              '')
          .toString(),

      localFilePath: json['localFilePath']?.toString(),

      cachedAudioPath: json['cachedAudioPath']?.toString(),

      lastPosition: json['lastPosition'] is int
          ? json['lastPosition']
          : int.tryParse(json['lastPosition']?.toString() ?? '0') ?? 0,

      lastModified: json['lastModified'] != null
          ? DateTime.tryParse(json['lastModified'].toString())
          : null,

      isDownloaded: json['isDownloaded'] == true,

      lastPlayedAt: json['lastPlayedAt'] != null
          ? DateTime.tryParse(json['lastPlayedAt'].toString())
          : null,

      downloadedAt: json['downloadedAt'] != null
          ? DateTime.tryParse(json['downloadedAt'].toString())
          : null,
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'trackId': trackId,
      'trackName': trackName,
      'artistName': artistName,
      'artworkUrl100': artworkUrl100,
      'previewUrl': previewUrl,
      'localFilePath': localFilePath,
      'cachedAudioPath': cachedAudioPath,
      'lastPosition': lastPosition,
      'lastModified': lastModified.toIso8601String(),
      'isDownloaded': isDownloaded,
      'lastPlayedAt': lastPlayedAt?.toIso8601String(),
      'downloadedAt': downloadedAt?.toIso8601String(),
    };
  }

  PodcastModel copyWith({
    String? trackId,
    String? trackName,
    String? artistName,
    String? artworkUrl100,
    String? previewUrl,
    Object? localFilePath = _unset,
    Object? cachedAudioPath = _unset,
    int? lastPosition,
    DateTime? lastModified,
    bool? isDownloaded,
    Object? lastPlayedAt = _unset,
    Object? downloadedAt = _unset,
  }) {
    return PodcastModel(
      trackId: trackId ?? this.trackId,
      trackName: trackName ?? this.trackName,
      artistName: artistName ?? this.artistName,
      artworkUrl100: artworkUrl100 ?? this.artworkUrl100,
      previewUrl: previewUrl ?? this.previewUrl,
      localFilePath: identical(localFilePath, _unset)
          ? this.localFilePath
          : localFilePath as String?,
      cachedAudioPath: identical(cachedAudioPath, _unset)
          ? this.cachedAudioPath
          : cachedAudioPath as String?,
      lastPosition: lastPosition ?? this.lastPosition,
      lastModified: lastModified ?? this.lastModified,
      isDownloaded: isDownloaded ?? this.isDownloaded,
      lastPlayedAt: identical(lastPlayedAt, _unset)
          ? this.lastPlayedAt
          : lastPlayedAt as DateTime?,
      downloadedAt: identical(downloadedAt, _unset)
          ? this.downloadedAt
          : downloadedAt as DateTime?,
    );
  }
}
