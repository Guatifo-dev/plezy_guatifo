/// IPTV video-on-demand entities. Kept separate from live-TV channel models:
/// VOD entries must never enter the EPG/channel zapping pipeline.
enum IptvVodKind { movie, series, episode }

enum IptvVodSourceType { m3u, xtream }

class IptvVodItem {
  const IptvVodItem({
    required this.id,
    required this.sourceId,
    required this.sourceType,
    required this.kind,
    required this.title,
    required this.streamUrl,
    this.categoryId,
    this.categoryName,
    this.posterUrl,
    this.backdropUrl,
    this.plot,
    this.year,
    this.rating,
    this.durationSeconds,
    this.seriesId,
    this.seriesTitle,
    this.seasonNumber,
    this.episodeNumber,
    this.containerExtension,
    this.updatedAt,
  });

  /// Stable within a source; never use a display title as an identity.
  final String id;
  final String sourceId;
  final IptvVodSourceType sourceType;
  final IptvVodKind kind;
  final String title;
  final String streamUrl;
  final String? categoryId;
  final String? categoryName;
  final String? posterUrl;
  final String? backdropUrl;
  final String? plot;
  final int? year;
  final double? rating;
  final int? durationSeconds;
  final String? seriesId;
  final String? seriesTitle;
  final int? seasonNumber;
  final int? episodeNumber;
  final String? containerExtension;
  final DateTime? updatedAt;

  IptvVodItem copyWith({String? backdropUrl, String? plot, int? year, double? rating, int? durationSeconds}) => IptvVodItem(
    id: id, sourceId: sourceId, sourceType: sourceType, kind: kind, title: title,
    streamUrl: streamUrl, categoryId: categoryId, categoryName: categoryName,
    posterUrl: posterUrl, backdropUrl: backdropUrl ?? this.backdropUrl,
    plot: plot ?? this.plot, year: year ?? this.year, rating: rating ?? this.rating, durationSeconds: durationSeconds ?? this.durationSeconds,
    seriesId: seriesId, seriesTitle: seriesTitle, seasonNumber: seasonNumber,
    episodeNumber: episodeNumber, containerExtension: containerExtension, updatedAt: updatedAt,
  );

  String get stableKey => '${sourceType.name}:$sourceId:$id';

  bool get isPlayable => streamUrl.trim().isNotEmpty;

  Map<String, Object?> toJson() => {
    'id': id,
    'sourceId': sourceId,
    'sourceType': sourceType.name,
    'kind': kind.name,
    'title': title,
    'streamUrl': streamUrl,
    'categoryId': categoryId,
    'categoryName': categoryName,
    'posterUrl': posterUrl,
    'backdropUrl': backdropUrl,
    'plot': plot,
    'year': year,
    'rating': rating,
    'durationSeconds': durationSeconds,
    'seriesId': seriesId,
    'seriesTitle': seriesTitle,
    'seasonNumber': seasonNumber,
    'episodeNumber': episodeNumber,
    'containerExtension': containerExtension,
    'updatedAt': updatedAt?.toIso8601String(),
  };

  factory IptvVodItem.fromJson(Map<String, Object?> json) {
    int? asInt(Object? value) => value is int ? value : int.tryParse('$value');
    double? asDouble(Object? value) =>
        value is num ? value.toDouble() : double.tryParse('$value');
    String? asString(Object? value) => value == null ? null : '$value';

    return IptvVodItem(
      id: asString(json['id']) ?? '',
      sourceId: asString(json['sourceId']) ?? '',
      sourceType: IptvVodSourceType.values.firstWhere(
        (value) => value.name == json['sourceType'],
        orElse: () => IptvVodSourceType.m3u,
      ),
      kind: IptvVodKind.values.firstWhere(
        (value) => value.name == json['kind'],
        orElse: () => IptvVodKind.movie,
      ),
      title: asString(json['title']) ?? '',
      streamUrl: asString(json['streamUrl']) ?? '',
      categoryId: asString(json['categoryId']),
      categoryName: asString(json['categoryName']),
      posterUrl: asString(json['posterUrl']),
      backdropUrl: asString(json['backdropUrl']),
      plot: asString(json['plot']),
      year: asInt(json['year']),
      rating: asDouble(json['rating']),
      durationSeconds: asInt(json['durationSeconds']),
      seriesId: asString(json['seriesId']),
      seriesTitle: asString(json['seriesTitle']),
      seasonNumber: asInt(json['seasonNumber']),
      episodeNumber: asInt(json['episodeNumber']),
      containerExtension: asString(json['containerExtension']),
      updatedAt: DateTime.tryParse(asString(json['updatedAt']) ?? ''),
    );
  }
}
