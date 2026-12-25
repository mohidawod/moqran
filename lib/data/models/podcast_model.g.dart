// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'podcast_model.dart';

// **************************************************************************
// TypeAdapterGenerator
// **************************************************************************

class PodcastModelAdapter extends TypeAdapter<PodcastModel> {
  @override
  final int typeId = 0;

  @override
  PodcastModel read(BinaryReader reader) {
    final numOfFields = reader.readByte();
    final fields = <int, dynamic>{
      for (int i = 0; i < numOfFields; i++) reader.readByte(): reader.read(),
    };
    return PodcastModel(
      trackId: fields[0] as String,
      trackName: fields[1] as String,
      artistName: fields[2] as String,
      artworkUrl100: fields[3] as String,
      previewUrl: fields[4] as String,
      localFilePath: fields[5] as String?,
      cachedAudioPath: fields[6] as String?,
      lastPosition: fields[7] as int,
      lastModified: fields[8] as DateTime?,
      isDownloaded: fields[9] as bool,
      lastPlayedAt: fields[10] as DateTime?,
      downloadedAt: fields[11] as DateTime?,
    );
  }

  @override
  void write(BinaryWriter writer, PodcastModel obj) {
    writer
      ..writeByte(12)
      ..writeByte(0)
      ..write(obj.trackId)
      ..writeByte(1)
      ..write(obj.trackName)
      ..writeByte(2)
      ..write(obj.artistName)
      ..writeByte(3)
      ..write(obj.artworkUrl100)
      ..writeByte(4)
      ..write(obj.previewUrl)
      ..writeByte(5)
      ..write(obj.localFilePath)
      ..writeByte(6)
      ..write(obj.cachedAudioPath)
      ..writeByte(7)
      ..write(obj.lastPosition)
      ..writeByte(8)
      ..write(obj.lastModified)
      ..writeByte(9)
      ..write(obj.isDownloaded)
      ..writeByte(10)
      ..write(obj.lastPlayedAt)
      ..writeByte(11)
      ..write(obj.downloadedAt);
  }

  @override
  int get hashCode => typeId.hashCode;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is PodcastModelAdapter &&
          runtimeType == other.runtimeType &&
          typeId == other.typeId;
}
