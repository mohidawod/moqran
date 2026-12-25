import 'package:hive/hive.dart';

part 'channel_model.g.dart';

@HiveType(typeId: 1)
class ChannelModel extends HiveObject {
  @HiveField(0)
  final String collectionId;

  @HiveField(1)
  final String collectionName;

  @HiveField(2)
  final String artistName;

  @HiveField(3)
  final String artworkUrl100;

  @HiveField(4)
  final String? feedUrl;

  @HiveField(5)
  final int? trackCount;

  @HiveField(6)
  final String? primaryGenreName;

  ChannelModel({
    required this.collectionId,
    required this.collectionName,
    required this.artistName,
    required this.artworkUrl100,
    this.feedUrl,
    this.trackCount,
    this.primaryGenreName,
  });

  factory ChannelModel.fromJson(Map<String, dynamic> json) {
    return ChannelModel(
      collectionId: json['collectionId']?.toString() ?? '',
      collectionName: json['collectionName']?.toString() ?? 'بدون اسم',
      artistName: json['artistName']?.toString() ?? 'غير معروف',
      artworkUrl100: json['artworkUrl100']?.toString() ?? '',
      feedUrl: json['feedUrl']?.toString(),
      trackCount: json['trackCount'],
      primaryGenreName: json['primaryGenreName']?.toString(),
    );
  }
}
