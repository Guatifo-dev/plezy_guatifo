import 'dart:convert';

import '../models/iptv_vod_item.dart';

/// Converts provider VOD responses into isolated IPTV VOD entities.
/// It never creates live-channel or EPG models.
class IptvVodParser {
  IptvVodParser._();

  static const _videoExtensions = <String>{
    'mp4', 'mkv', 'avi', 'mov', 'm4v', 'wmv', 'webm', 'mpg', 'mpeg', 'ts',
  };
  static const _liveExtensions = <String>{'m3u8', 'aac', 'mp3', 'mpd'};

  static List<IptvVodItem> parseM3u(String content, {required String sourceId, Set<String>? allowedGroups}) {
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
      final group = attrs['group-title'] ?? '';
      if (allowedGroups != null && !allowedGroups.contains(group)) continue;
      final title = _displayTitle(info);
      if (title.isEmpty) continue;
      final id = attrs['tvg-id']?.trim().isNotEmpty == true
          ? attrs['tvg-id']!.trim()
          : line;
      items.add(IptvVodItem(
        id: id,
        sourceId: sourceId,
        sourceType: IptvVodSourceType.m3u,
        kind: _m3uKind(info),
        title: title,
        streamUrl: line,
        categoryName: _nullableString(attrs['group-title']),
        posterUrl: _nullableString(attrs['tvg-logo']),
        year: _year(title),
        containerExtension: _extension(uri),
      ));
    }
    return _deduplicate(items);
  }


  /// Returns M3U VOD groups separately for movies and series.
  static Map<String, List<String>> parseM3uGroups(String content) {
    final movies = <String>{};
    final series = <String>{};
    String? pendingInfo;
    for (final raw in const LineSplitter().convert(content)) {
      final line = raw.trim();
      if (line.startsWith('#EXTINF:')) {
        pendingInfo = line;
      } else if (line.isNotEmpty && !line.startsWith('#') && pendingInfo != null) {
        final info = pendingInfo!;
        pendingInfo = null;
        final uri = Uri.tryParse(line);
        if (uri == null || !uri.hasScheme || !_isM3uVod(info, uri)) continue;
        final group = _nullableString(_attributes(info)['group-title']);
        if (group == null) continue;
        if (_m3uKind(info) == IptvVodKind.series) {
          series.add(group);
        } else {
          movies.add(group);
        }
      }
    }
    List<String> sorted(Set<String> values) => values.toList()
      ..sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase()));
    return {'movie': sorted(movies), 'series': sorted(series)};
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
    final attrs = _attributes(info);
    final type = (attrs['type'] ?? '').toLowerCase();
    if (type == 'movie' || type == 'vod' || type == 'series') return true;
    if (_videoExtensions.contains(ext)) return true;
    final group = (attrs['group-title'] ?? '').toLowerCase();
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
  }) => _parseXtreamStreams(
    streams, sourceId: sourceId, baseUrl: baseUrl, username: username,
    password: password, categories: categories,
    kind: IptvVodKind.movie, path: 'movie',
  );

  static List<IptvVodItem> parseXtreamSeries(
    List<dynamic> series, {
    required String sourceId,
    required String baseUrl,
    required String username,
    required String password,
    Map<String, String> categories = const {},
  }) => _parseXtreamStreams(
    series, sourceId: sourceId, baseUrl: baseUrl, username: username,
    password: password, categories: categories,
    kind: IptvVodKind.series, path: 'series',
  );

  static List<IptvVodItem> _parseXtreamStreams(
    List<dynamic> values, {
    required String sourceId,
    required String baseUrl,
    required String username,
    required String password,
    required Map<String, String> categories,
    required IptvVodKind kind,
    required String path,
  }) {
    final root = _baseRoot(baseUrl);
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
        id: id, sourceId: sourceId, sourceType: IptvVodSourceType.xtream,
        kind: kind, title: title, streamUrl: streamUrl,
        categoryId: categoryId.isEmpty ? null : categoryId,
        categoryName: categories[categoryId],
        posterUrl: _firstNonEmptyString([
          value['stream_icon'],
          value['cover'],
          value['cover_big'],
          value['cover_tmdb'],
          value['movie_image'],
          info['movie_image'],
          info['cover_big'],
          info['cover_tmdb'],
          info['cover'],
          info['cover_url'],
          info['poster'],
          info['poster_path'],
        ]),
        backdropUrl: _firstBackdrop([
          info['backdrop_path'], value['backdrop_path'],
          info['backdrop'], value['backdrop'],
          info['backdrop_url'], value['backdrop_url'],
          info['movie_backdrop'], value['movie_backdrop'],
        ]),
        plot: _firstNonEmptyString([
          info['plot'], value['plot'], info['description'], value['description'],
          info['overview'], value['overview'], info['synopsis'], value['synopsis'],
        ]),
        year: _year(value['year'] ?? info['releasedate'] ?? title),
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
    final root = _baseRoot(baseUrl);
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
        final episodeNumber = _int(row['episode_num'] ?? info['episode_num'] ?? row['episode_number']);
        final title = _string(row['title'] ?? row['name']);
        result.add(IptvVodItem(
          id: id, sourceId: sourceId, sourceType: IptvVodSourceType.xtream,
          kind: IptvVodKind.episode,
          title: title.isEmpty
              ? 'Episodio ${episodeNumber ?? ''}'
              : _episodeDisplayTitle(
                  title,
                  seriesTitle: seriesTitle,
                  seasonNumber: season,
                  episodeNumber: episodeNumber,
                ),
          streamUrl: '$root/series/$username/$password/$id${ext.isEmpty ? '' : '.$ext'}',
          posterUrl: _firstNonEmptyString([
             info['movie_image'], info['cover'], info['cover_big'], info['cover_tmdb'],
             info['cover_url'], info['poster'], info['poster_path'],
             row['movie_image'], row['cover'], row['cover_big'], row['cover_tmdb'],
             row['cover_url'], row['poster'], row['poster_path'],
             imageUrlFromValue(info['plot']), imageUrlFromValue(row['plot']),
           ]),
           plot: descriptionText(info['plot']) ??
               descriptionText(info['description']) ??
               descriptionText(info['overview']) ??
               descriptionText(row['plot']) ??
               descriptionText(row['description']) ??
               descriptionText(row['overview']),
          durationSeconds: _duration(info['duration_secs'] ?? info['duration']),
          seriesId: seriesId, seriesTitle: seriesTitle,
          seasonNumber: season, episodeNumber: episodeNumber,
          containerExtension: ext.isEmpty ? null : ext,
        ));
      }
    }
    return _deduplicate(result);
  }

  /// Removes the provider's repeated series name and technical episode
  /// code, leaving only the actual episode title for detail and poster cards.
  static String _episodeDisplayTitle(
    String rawTitle, {
    required String seriesTitle,
    int? seasonNumber,
    int? episodeNumber,
  }) {
    var value = rawTitle.trim();

    // Provider titles commonly prepend a localized series name which may
    // differ from the normalized series title, then append SxxExx and the
    // actual episode title. Prefer the explicit episode marker as boundary.
    final marker = RegExp(
      r'^.*?\\bS\\d+\\s*E\\d+\\b\\s*[-–—:|.]?\\s*',
      caseSensitive: false,
    );
    if (marker.hasMatch(value)) {
      value = value.replaceFirst(marker, '');
    } else {
      final series = seriesTitle.trim();
      if (series.isNotEmpty &&
          value.toLowerCase().startsWith(series.toLowerCase())) {
        value = value.substring(series.length);
      }
    }

    value = value.replaceFirst(RegExp(r'^[\\s\\-–—:|.]+'), '').trim();
    return value.isEmpty
        ? (episodeNumber == null ? 'Episodio' : 'Episodio $episodeNumber')
        : value;
  }

  static String _baseRoot(String value) {
    final uri = Uri.tryParse(value.trim());
    if (uri == null) return value.replaceFirst(RegExp(r'/+$'), '');
    final path = uri.path.replaceFirst(RegExp(r'/+$'), '');
    return uri.replace(path: path, query: null, fragment: null).toString()
        .replaceFirst(RegExp(r'/+$'), '');
  }

  static String _string(Object? value) => value == null ? '' : '$value'.trim();
  static String? _nullableString(Object? value) {
    final text = _string(value);
    return text.isEmpty ? null : text;
  }
  /// Xtream may return artwork URLs in either `plot` or dedicated artwork fields.
  /// Expose it as artwork, never as the episode synopsis.
  static String? imageUrlFromValue(Object? value) {
    final text = _nullableString(value);
    if (text == null) return null;
    final uri = Uri.tryParse(text);
    if (uri == null || (uri.scheme != 'http' && uri.scheme != 'https') || uri.host.isEmpty) {
      return null;
    }
    const imageExtensions = {'jpg', 'jpeg', 'png', 'webp', 'gif', 'avif'};
    final extension = uri.pathSegments.isEmpty
        ? ''
        : uri.pathSegments.last.split('.').last.toLowerCase();
    return imageExtensions.contains(extension) ? text : null;
  }

  /// Reject URL-like values from human-readable plot/description fields.
  static String? descriptionText(Object? value) {
    final text = _nullableString(value);
    if (text == null || Uri.tryParse(text)?.hasScheme == true) return null;
    return text;
  }

  static String? _firstNonEmptyString(Iterable<Object?> values) {
    for (final value in values) {
      final text = _nullableString(value);
      if (text != null) return text;
    }
    return null;
  }
  static int? _int(Object? value) {
    if (value is num) return value.toInt();
    return int.tryParse(_string(value));
  }
  static double? _double(Object? value) {
    if (value is num) return value.toDouble();
    return double.tryParse(_string(value).replaceAll(',', '.'));
  }
  static int? _duration(Object? value) {
    final direct = _int(value);
    if (direct != null) return direct < 0 ? null : direct;
    final match = RegExp(r'^(?:(\d+):)?(\d{1,2}):(\d{1,2})$')
        .firstMatch(_string(value));
    if (match == null) return null;
    final hours = int.tryParse(match.group(1) ?? '0') ?? 0;
    final minutes = int.tryParse(match.group(2) ?? '0') ?? 0;
    final seconds = int.tryParse(match.group(3) ?? '0') ?? 0;
    if (minutes > 59 || seconds > 59) return null;
    return hours * 3600 + minutes * 60 + seconds;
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
  static String? _firstBackdrop(Iterable<Object?> values) {
    for (final value in values) {
      final result = _backdrop(value);
      if (result != null) return result;
    }
    return null;
  }

  static String? _backdrop(Object? value) {
    if (value is List) {
      for (final entry in value) {
        final result = _nullableString(entry);
        if (result != null) return result;
      }
      return null;
    }
    return _nullableString(value);
  }
  static List<IptvVodItem> _deduplicate(List<IptvVodItem> items) {
    final seen = <String>{};
    return items.where((item) => seen.add(item.id)).toList(growable: false);
  }
}
