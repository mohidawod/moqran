import 'podcast_model.dart';

class ChannelEpisodeLookup {
  ChannelEpisodeLookup({
    required this.feedUrl,
    required this.artistName,
    required this.artworkUrl100,
    required List<PodcastModel> episodes,
  }) : episodes = List.unmodifiable(episodes);

  final String feedUrl;
  final String artistName;
  final String artworkUrl100;
  final List<PodcastModel> episodes;
}

enum RssLanguageClassification { arabic, nonArabic, invalid }

class RssLanguageInfo {
  const RssLanguageInfo({
    required this.rawLanguage,
    required this.classification,
  });

  final String rawLanguage;
  final RssLanguageClassification classification;
}

enum ChannelEpisodesCacheStatus { miss, fresh, stale, error }

class ChannelEpisodesCacheSnapshot {
  ChannelEpisodesCacheSnapshot._({
    required this.status,
    List<PodcastModel> episodes = const [],
    this.cachedAt,
    this.error,
  }) : episodes = List.unmodifiable(episodes);

  factory ChannelEpisodesCacheSnapshot.miss() {
    return ChannelEpisodesCacheSnapshot._(
      status: ChannelEpisodesCacheStatus.miss,
    );
  }

  factory ChannelEpisodesCacheSnapshot.fresh(
    List<PodcastModel> episodes,
    DateTime cachedAt,
  ) {
    return ChannelEpisodesCacheSnapshot._(
      status: ChannelEpisodesCacheStatus.fresh,
      episodes: episodes,
      cachedAt: cachedAt,
    );
  }

  factory ChannelEpisodesCacheSnapshot.stale(
    List<PodcastModel> episodes,
    DateTime cachedAt,
  ) {
    return ChannelEpisodesCacheSnapshot._(
      status: ChannelEpisodesCacheStatus.stale,
      episodes: episodes,
      cachedAt: cachedAt,
    );
  }

  factory ChannelEpisodesCacheSnapshot.error(Object error) {
    return ChannelEpisodesCacheSnapshot._(
      status: ChannelEpisodesCacheStatus.error,
      error: error,
    );
  }

  final ChannelEpisodesCacheStatus status;
  final List<PodcastModel> episodes;
  final DateTime? cachedAt;
  final Object? error;
}

enum ChannelEpisodesResultSource { remote, freshCache, staleCache }

class ChannelEpisodesResult {
  ChannelEpisodesResult({
    required List<PodcastModel> episodes,
    required this.source,
    this.cacheReadFailed = false,
    this.cacheWriteFailed = false,
  }) : episodes = List.unmodifiable(episodes);

  final List<PodcastModel> episodes;
  final ChannelEpisodesResultSource source;
  final bool cacheReadFailed;
  final bool cacheWriteFailed;

  bool get isStale => source == ChannelEpisodesResultSource.staleCache;
}

enum ChannelEpisodesFailureKind {
  invalidRequest,
  remoteUnavailable,
  invalidAppleResponse,
  rssInvalid,
  rssLanguageUnverified,
  nonArabic,
}

class ChannelEpisodesException implements Exception {
  const ChannelEpisodesException(this.kind, this.message, {this.cause});

  final ChannelEpisodesFailureKind kind;
  final String message;
  final Object? cause;

  bool get canUseStale => kind == ChannelEpisodesFailureKind.remoteUnavailable;

  @override
  String toString() => 'ChannelEpisodesException($kind): $message';
}
