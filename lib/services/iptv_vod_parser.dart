import 'dart:convert';

import '../models/iptv_vod_item.dart';

/// Converts VOD entries from provider responses into the isolated IPTV VOD
/// model. It deliberately does not depend on live-channel or EPG classes.
class IptvVodParser {
  IptvVodParser._();

  static const _videoExtensions = <String>{
    'mp4', 'mkv', 'avi', 'mov', 'm4v', 'wmv', 'webm', 'mpg', 'mpeg', 'ts',
  };
  static const _liveExtensions = <String>{'m3u8', 'aac', 'mp3', 'mpd'};

  static List<IptvVodItem> parseM3u(
    String content, {
    required String sourceId,
  }) {
    final lines = const LineSplitter().convert(content);
    final items = <IptvVodItem>[];
    String? pendingInfo;
    for (final raw in lines) {
      final line = raw.trim();
      if (line.isEmpty) continue;
      if (line.startsWith('#EXTINF:')) {
        pendingInfo = line;
        continue;
      }
      if (line.startsWith('#')) continue;
      final info = pendingInfo;
      pendingInfo = null;
      if (info == null) continue;
      final uri = Uri.tryParse(line);
      if (uri == null || !uri.hasScheme || !_isM3uVod(info, uri)) continue;
      final attrs = _attributes(info);
      final title = _displayTitle(info);
      if (title.isEmpty) continue;
      final id = attrs['tvg-id']?.trim().isNotEmpty == true
          ? attrs['tvg-id']!.trim()
          : line;
      final group = attrs['group-title'];
      items.add(IptvVodItem(
        id: id,
        sourceId: sourceId,
        sourceType: IptvVodSourceType.m3u,
        kind: _m3uKind(info),
        title: title,
        streamUrl: line,
        categoryName: group,
        posterUrl: attrs['tvg-logo'],
        containerExtension: _extension(uri),
      ));
    }
    return _deduplicate(items);
  }

  static IptvVodKind _m3uKind(String info) {
    final attrs = _attributes(info);
    final type = (attrs['type'] ?? '').toLowerCase();
    final group = (attrs['group-title'] ?? '').toLowerCase();
    return type == 'series' || group.contains('series')
        ? IptvVodKind.series
        : IptvVodKind.movie;
  }

  static bool _isM3uVod(String info, Uri uri) {
    final ext = _extension(uri);
    if (_liveExtensions.contains(ext)) return false;
    final type = (_attributes(info)['type'] ?? '').toLowerCase();
    if (type == 'movie' || type == 'vod' || type == 'series') return true;
    if (_videoExtensions.contains(ext)) return true;
    final group = (_attributes(info)['group-title'] ?? '').toLowerCase();
    return group.contains('película') ||
        group.contains('pelicula') ||
        group.contains('movie') ||
        group.contains('series') ||
        group.contains('vod');
  }

  static Map<String, String> _attributes(String line) {
    final result = <String, String>{};
    final pattern = RegExp(r'''([\w-]+)="([^"]*)"''');
    for (final match in pattern.allMatches(line)) {
      result[match.group(1)!.toLowerCase()] = match.group(2)!;
    }
    return result;
  }

  static String _displayTitle(String info) {
    final comma = info.indexOf(',');
    if (comma < 0 || comma == info.length - 1) return '';
    return info.substring(comma + 1).trim();
  }

  static String _extension(Uri uri) {
    final path = uri.path;
    final dot = path.lastIndexOf('.');
    return dot < 0 ? '' : path.substring(dot + 1).toLowerCase();
  }

  static List<IptvVodItem> parseXtreamMovies(
    List<dynamic> streams, {
    required String sourceId,
    required String baseUrl,
    required String username,
    required String password,
    Map<String, String> categories = const {},
  }) {
    return _parseXtreamStreams(
      streams,
      sourceId: sourceId,
      sourceType: IptvVodSourceType.xtream,
      baseUrl: baseUrl,
      username: username,
      password: password,
      categories: categories,
      kind: IptvVodKind.movie,
      path: 'movie',
    );
  }

  static List<IptvVodItem> parseXtreamSeries(
    List<dynamic> series, {
    required String sourceId,
    required String baseUrl,
    required String username,
    required String password,
    Map<String, String> categories = const {},
  }) {
    return _parseXtreamStreams(
      series,
      sourceId: sourceId,
      sourceType: IptvVodSourceType.xtream,
      baseUrl: baseUrl,
      username: username,
      password: password,
      categories: categories,
      kind: IptvVodKind.series,
      path: 'series',
    );
  }

  static List<IptvVodItem> _parseXtreamStreams(
    List<dynamic> values, {
    required String sourceId,
    required IptvVodSourceType sourceType,
    required String baseUrl,
    required String username,
    required String password,
    required Map<String, String> categories,
    required IptvVodKind kind,
    required String path,
  }) {
    final root = baseUrl.replaceFirst(RegExp(r'/+$'), '');
    final items = <IptvVodItem>[];
    for (final value in values) {
      if (value is! Map) continue;
      final id = _string(value['stream_id'] ?? value['series_id'] ?? value['id']);
      final title = _string(value['name'] ?? value['title']);
      if (id.isEmpty || title.isEmpty) continue;
      final categoryId = _string(value['category_id']);
      final info = value['info'] is Map ? value['info'] as Map : const {};
      final ext = _string(value['container_extension']);
      final suffix = kind == IptvVodKind.movie && ext.isNotEmpty ? '.$ext' : '';
      final streamUrl = '$root/$path/$username/$password/$id$suffix';
      items.add(IptvVodItem(
        id: id,
        sourceId: sourceId,
        sourceType: sourceType,
        kind: kind,
        title: title,
        streamUrl: streamUrl,
        categoryId: categoryId.isEmpty ? null : categoryId,
        categoryName: categories[categoryId],
        posterUrl: _nullableString(value['cover'] ?? info['movie_image']),
        backdropUrl: _backdrop(info['backdrop_path']),
        plot: _nullableString(info['plot'] ?? value['plot']),
        year: _year(value['year'] ?? info['releasedate']),
        rating: _double(value['rating'] ?? info['rating']),
        durationSeconds: _duration(info['duration_secs'] ?? info['duration']),
        containerExtension: ext.isEmpty ? null : ext,
        updatedAt: _date(value['last_modified']),
      ));
    }
    return _deduplicate(items);
  }

  static List<IptvVodItem> parseXtreamEpisodes(
    Map<String, dynamic> seriesInfo, {
    required String sourceId,
    required String seriesId,
    required String seriesTitle,
    required String baseUrl,
    required String username,
    required String password,
  }) {
    final root = baseUrl.replaceFirst(RegExp(r'/+$'), '');
    final episodes = seriesInfo['episodes'];
    if (episodes is! Map) return const [];
    final result = <IptvVodItem>[];
    for (final seasonEntry in episodes.entries) {
      final season = int.tryParse('${seasonEntry.key}');
      final rows = seasonEntry.value;
      if (rows is! List) continue;
      for (final row in rows) {
        if (row is! Map) continue;
        final id = _string(row['id'] ?? row['episode_id']);
        if (id.isEmpty) continue;
        final ext = _string(row['container_extension']);
        final info = row['info'] is Map ? row['info'] as Map : const {};
        final episodeNumber = _int(row['episode_num']);
        result.add(IptvVodItem(
          id: id,
          sourceId: sourceId,
          sourceType: IptvVodSourceType.xtream,
          kind: IptvVodKind.episode,
          title: _string(row['title']).isEmpty
              ? 'Episodio ${episodeNumber ?? ''}'
              : _string(row['title']),
          streamUrl: '$root/series/$username/$password/$id${ext.isEmpty ? '' : '.$ext'}',
          posterUrl: _nullableString(info['movie_image'] ?? row['cover']),
          plot: _nullableString(info['plot']),
          durationSeconds: _duration(info['duration_secs'] ?? info['duration']),
          seriesId: seriesId,
          seriesTitle: seriesTitle,
          seasonNumber: season,
          episodeNumber: episodeNumber,
          containerExtension: ext.isEmpty ? null : ext,
        ));
      }
    }
    return _deduplicate(result);
  }

  static String _string(Object? value) => value == null ? '' : '$value'.trim();
  static String? _nullableString(Object? value) {
    final text = _string(value);
    return text.isEmpty ? null : text;
  }

  static int? _int(Object? value) {
    if (value is num) return value.toInt();
    return int.tryParse(_string(value));
  }

  static double? _double(Object? value) {
    if (value is num) return value.toDouble();
    return double.tryParse(_string(value));
  }

  static int? _duration(Object? value) {
    final direct = _int(value);
    if (direct != null) return direct;
    final match = RegExp(r'^(?:(\d+):)?(\d{1,2}):(\d{1,2})
        .firstMatch(_string(value));
    if (match == null) return null;
    return (int.tryParse(match.group(1) ?? '0') ?? 0) * 3600 +
        (int.tryParse(match.group(2) ?? '0') ?? 0) * 60 +
        (int.tryParse(match.group(3) ?? '0') ?? 0);
  }

  static int? _year(Object? value) {
    final match = RegExp(r'(19|20)\d{2}').firstMatch(_string(value));
    return match == null ? null : int.tryParse(match.group(0)!);
  }

  static DateTime? _date(Object? value) {
    final seconds = _int(value);
    if (seconds != null && seconds > 0) {
      return DateTime.fromMillisecondsSinceEpoch(seconds * 1000, isUtc: true);
    }
    return DateTime.tryParse(_string(value));
  }

  static String? _backdrop(Object? value) {
    if (value is List && value.isNotEmpty) return _nullableString(value.first);
    return _nullableString(value);
  }

  static List<IptvVodItem> _deduplicate(List<IptvVodItem> items) {
    final seen = <String>{};
    return items.where((item) => seen.add(item.id)).toList(growable: false);
  }
}
)
        .firstMatch(_string(value));
    if (match == null) return null;
    return (int.tryParse(match.group(1) ?? '0') ?? 0) * 3600 +
        (int.tryParse(match.group(2) ?? '0') ?? 0) * 60 +
        (int.tryParse(match.group(3) ?? '0') ?? 0);
  }

  static int? _year(Object? value) {
    final match = RegExp(r'(19|20)\d{2}').firstMatch(_string(value));
    return match == null ? null : int.tryParse(match.group(0)!);
  }

  static DateTime? _date(Object? value) {
    final seconds = _int(value);
    if (seconds != null && seconds > 0) {
      return DateTime.fromMillisecondsSinceEpoch(seconds * 1000, isUtc: true);
    }
    return DateTime.tryParse(_string(value));
  }

  static String? _backdrop(Object? value) {
    if (value is List && value.isNotEmpty) return _nullableString(value.first);
    return _nullableString(value);
  }

  static List<IptvVodItem> _deduplicate(List<IptvVodItem> items) {
    final seen = <String>{};
    return items.where((item) => seen.add(item.id)).toList(growable: false);
  }
}
)
        .firstMatch(_string(value));
    if (match == null) return null;
    return (int.tryParse(match.group(1) ?? '0') ?? 0) * 3600 +
        (int.tryParse(match.group(2) ?? '0') ?? 0) * 60 +
        (int.tryParse(match.group(3) ?? '0') ?? 0);
  }

  static int? _year(Object? value) {
    final match = RegExp(r'(19|20)\d{2}').firstMatch(_string(value));
    return match == null ? null : int.tryParse(match.group(0)!);
  }

  static DateTime? _date(Object? value) {
    final seconds = _int(value);
    if (seconds != null && seconds > 0) {
      return DateTime.fromMillisecondsSinceEpoch(seconds * 1000, isUtc: true);
    }
    return DateTime.tryParse(_string(value));
  }

  static String? _backdrop(Object? value) {
    if (value is List && value.isNotEmpty) return _nullableString(value.first);
    return _nullableString(value);
  }

  static List<IptvVodItem> _deduplicate(List<IptvVodItem> items) {
    final seen = <String>{};
    return items.where((item) => seen.add(item.id)).toList(growable: false);
  }
}
)
        .firstMatch(_string(value));
    if (match == null) return null;
    return (int.tryParse(match.group(1) ?? '0') ?? 0) * 3600 +
        (int.tryParse(match.group(2) ?? '0') ?? 0) * 60 +
        (int.tryParse(match.group(3) ?? '0') ?? 0);
  }

  static int? _year(Object? value) {
    final match = RegExp(r'(19|20)\d{2}').firstMatch(_string(value));
    return match == null ? null : int.tryParse(match.group(0)!);
  }

  static DateTime? _date(Object? value) {
    final seconds = _int(value);
    if (seconds != null && seconds > 0) {
      return DateTime.fromMillisecondsSinceEpoch(seconds * 1000, isUtc: true);
    }
    return DateTime.tryParse(_string(value));
  }

  static String? _backdrop(Object? value) {
    if (value is List && value.isNotEmpty) return _nullableString(value.first);
    return _nullableString(value);
  }

  static List<IptvVodItem> _deduplicate(List<IptvVodItem> items) {
    final seen = <String>{};
    return items.where((item) => seen.add(item.id)).toList(growable: false);
  }
}
