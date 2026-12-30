import 'dart:async';
import 'dart:io';
import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import '../models/iptv_vod_item.dart';
import '../media/media_item.dart';
import '../media/media_kind.dart';
import 'iptv_vod_parser.dart';

/// Provider-backed series metadata in the same neutral shape consumed by
/// the shared Plex/IPTV detail screen.
class IptvVodSeriesDetails {
  const IptvVodSeriesDetails({
    required this.metadata,
    required this.seasons,
    required this.episodesBySeason,
  });

  final MediaItem metadata;
  final List<MediaItem> seasons;
  final Map<String, List<MediaItem>> episodesBySeason;
}

/// Loads IPTV VOD separately from live TV and Plex.
class IptvVodCatalogService {
  static const _cachePrefix = 'vision_iptv_vod_cache_';
  static const selectionKey = 'vision_iptv_vod_group_selection';

  static const _lastRefreshKey = 'vision_iptv_vod_last_background_refresh';

  /// Refreshes the provider cache at most once every 24 hours. Returns true
  /// only when a refresh completed and the caller should reload its view.
  Future<bool> refreshIfDue() async {
    final prefs = await SharedPreferences.getInstance();
    final now = DateTime.now().millisecondsSinceEpoch;
    final last = prefs.getInt(_lastRefreshKey) ?? 0;
    const intervalMs = 24 * 60 * 60 * 1000;
    if (now - last < intervalMs) return false;
    // A cold first load has just fetched the provider already; do not
    // immediately repeat that same network work in the background.
    final sources = _sources(prefs);
    final selections = _selections(prefs);
    final hasCompleteCache = sources
        .where((source) => (source['id'] ?? '').isNotEmpty && selections.containsKey(source['id']))
        .every((source) => prefs.getString('$_cachePrefix${source['id']}') != null);
    if (!hasCompleteCache) {
      await prefs.setInt(_lastRefreshKey, now);
      return false;
    }
    await load(refresh: true);
    await prefs.setInt(_lastRefreshKey, now);
    return true;
  }

  Future<List<IptvVodItem>> load({bool refresh = false}) async {
    final prefs = await SharedPreferences.getInstance();
    final sources = _sources(prefs);
    final selections = _selections(prefs);
    final all = <IptvVodItem>[];
    for (final source in sources) {
      final id = source['id'] ?? '';
      if (id.isEmpty) continue;
      final selected = selections[id];
      // Never import a provider's entire VOD catalogue implicitly.
      if (selected == null) continue;
      final cacheKey = '$_cachePrefix$id';
      List<IptvVodItem> parsed;
      if (!refresh) {
        final cached = prefs.getString(cacheKey);
        try {
          parsed = cached == null ? await _loadSource(source, selected) :
            (jsonDecode(cached) as List).map((row) =>
              IptvVodItem.fromJson(Map<String, Object?>.from(row as Map))).toList();
        } catch (_) {
          parsed = await _loadSource(source, selected);
        }
      } else {
        parsed = await _loadSource(source, selected);
      }
      final filtered = _filter(parsed, selected);
      await prefs.setString(cacheKey, jsonEncode(filtered.map((item)=>item.toJson()).toList()));
      all.addAll(filtered);
    }
    return all;
  }


  /// Loads Xtream series metadata, season rows and playable episodes without
  /// routing IPTV data through a Plex/Jellyfin media-server client.
  Future<IptvVodSeriesDetails> loadSeriesDetails(IptvVodItem item) async {
    String? stringValue(Object? value) {
      final text = value == null ? '' : '$value'.trim();
      return text.isEmpty ? null : text;
    }
    int? intValue(Object? value) {
      if (value is num) return value.toInt();
      final text = stringValue(value);
      if (text == null) return null;
      final yearMatch = RegExp(r'(19|20)\d{2}').firstMatch(text);
      return int.tryParse(yearMatch?.group(0) ?? text);
    }
    double? doubleValue(Object? value) {
      if (value is num) return value.toDouble();
      return double.tryParse('${value ?? ''}'.replaceAll(',', '.'));
    }
    String? firstValue(Iterable<Object?> values) {
      for (final value in values) {
        if (value is List) {
          final nested = firstValue(value);
          if (nested != null) return nested;
        } else {
          final result = stringValue(value);
          if (result != null) return result;
        }
      }
      return null;
    }
    List<String>? genreValues(Object? value) {
      if (value is List) {
        final values = value.map((entry) => '$entry'.trim()).where((entry) => entry.isNotEmpty).toList();
        return values.isEmpty ? null : values;
      }
      final text = stringValue(value);
      if (text == null) return null;
      final values = text.split(RegExp(r'[,|]')).map((entry) => entry.trim()).where((entry) => entry.isNotEmpty).toList();
      return values.isEmpty ? null : values;
    }
    String trimTrailingSlashes(String value) {
      var result = value;
      while (result.endsWith('/')) {
        result = result.substring(0, result.length - 1);
      }
      return result;
    }

    final showId = 'iptv:${item.stableKey}';
    if (item.sourceType != IptvVodSourceType.xtream) {
      final seasonId = '$showId:season:1';
      final show = MediaItem.plex(
        id: showId, kind: MediaKind.show, title: item.title,
        summary: item.plot, year: item.year, rating: item.rating,
        thumbPath: item.posterUrl, artPath: item.backdropUrl,
        backdropPaths: item.backdropUrl == null ? null : [item.backdropUrl!],
      );
      final season = MediaItem.plex(
        id: seasonId, kind: MediaKind.season, title: 'Episodios',
        parentId: showId, parentTitle: item.title, index: 1,
        thumbPath: item.posterUrl, leafCount: 1,
      );
      final episode = MediaItem.plex(
        id: '$showId:episode:${item.id}', kind: MediaKind.episode,
        title: item.title, parentId: seasonId, parentTitle: 'Episodios',
        parentIndex: 1, grandparentId: showId, grandparentTitle: item.title,
        index: 1, thumbPath: item.posterUrl, summary: item.plot,
        durationMs: item.durationSeconds == null ? null : item.durationSeconds! * 1000,
        raw: {'iptvStreamUrl': item.streamUrl},
      );
      return IptvVodSeriesDetails(
        metadata: show, seasons: [season], episodesBySeason: {seasonId: [episode]},
      );
    }

    final prefs = await SharedPreferences.getInstance();
    final source = _sources(prefs).where((row) => row['id'] == item.sourceId).firstOrNull;
    if (source == null) throw StateError('No se encuentra la fuente IPTV de esta serie.');
    final base = Uri.tryParse(source['url'] ?? '');
    final username = source['user'] ?? '';
    final password = source['password'] ?? '';
    if (base == null || username.isEmpty || password.isEmpty) {
      throw StateError('La fuente Xtream no tiene credenciales válidas.');
    }
    final uri = base.replace(
      path: '${trimTrailingSlashes(base.path)}/player_api.php',
      queryParameters: {
        'username': username,
        'password': password,
        'action': 'get_series_info',
        'series_id': item.id,
      },
    );
    final client = http.Client();
    try {
      final response = await client.get(uri).timeout(const Duration(seconds: 30));
      if (response.statusCode != 200) {
        throw HttpException('HTTP ${response.statusCode} al cargar la serie IPTV');
      }
      final decodedValue = jsonDecode(response.body);
      if (decodedValue is! Map) throw const FormatException('Respuesta de serie IPTV no válida.');
      final decoded = Map<String, dynamic>.from(decodedValue);
      final infoValue = decoded['info'];
      final info = infoValue is Map ? Map<String, dynamic>.from(infoValue) : <String, dynamic>{};
      final title = firstValue([info['name'], info['title'], item.title])!;
      final backdrop = firstValue([
        info['backdrop_path'], info['backdrop'], info['backdrop_url'],
      ]);
      // Prefer the exact artwork already used by the VOD catalogue. Some
      // Xtream get_series_info cover fields are stale CDN URLs even when the
      // catalogue's poster URL is still valid.
      final poster = firstValue([
        item.posterUrl,
        info['cover'], info['cover_big'], info['cover_tmdb'],
        info['movie_image'], info['stream_icon'], info['poster'], info['poster_path'],
        decoded['cover'], decoded['cover_big'], decoded['cover_tmdb'],
        decoded['movie_image'], decoded['stream_icon'], decoded['cover_url'],
        decoded['poster'], decoded['poster_path'],
        IptvVodParser.imageUrlFromValue(info['plot']),
        IptvVodParser.imageUrlFromValue(decoded['plot']),
        item.posterUrl,
      ]);
      final plot = IptvVodParser.descriptionText(info['plot']) ??
          IptvVodParser.descriptionText(info['description']) ??
          IptvVodParser.descriptionText(info['overview']) ?? IptvVodParser.descriptionText(item.plot);
      final show = MediaItem.plex(
        id: showId,
        kind: MediaKind.show,
        title: title,
        summary: plot,
        year: intValue(info['year'] ?? info['releaseDate'] ?? info['releasedate']) ?? item.year,
        rating: doubleValue(info['rating'] ?? info['rating_5based']) ?? item.rating,
        genres: genreValues(info['genre'] ?? info['genres']),
        thumbPath: poster,
        artPath: backdrop ?? item.backdropUrl,
        backdropPaths: (backdrop ?? item.backdropUrl) == null
            ? null : [backdrop ?? item.backdropUrl!],
      );

      final parsedEpisodes = IptvVodParser.parseXtreamEpisodes(
        decoded,
        sourceId: item.sourceId,
        seriesId: item.id,
        seriesTitle: title,
        baseUrl: base.toString(),
        username: username,
        password: password,
      );
      final rawSeasonRows = decoded['seasons'];
      final seasonInfo = <int, Map<String, dynamic>>{};
      if (rawSeasonRows is List) {
        for (final row in rawSeasonRows.whereType<Map>()) {
          final map = Map<String, dynamic>.from(row);
          final number = intValue(map['season_number'] ?? map['season']);
          if (number != null) seasonInfo[number] = map;
        }
      }
      final seasonNumbers = <int>{
        ...seasonInfo.keys,
        for (final episode in parsedEpisodes) episode.seasonNumber ?? 0,
      }.where((number) =>
          number != 0 || parsedEpisodes.any((episode) => (episode.seasonNumber ?? 0) == 0))
       .toList()..sort();
      final seasons = <MediaItem>[];
      final episodesBySeason = <String, List<MediaItem>>{};
      for (final number in seasonNumbers) {
        final seasonMetadata = seasonInfo[number] ?? const <String, dynamic>{};
        final seasonId = '$showId:season:$number';
        final seasonTitle = firstValue([seasonMetadata['name'], seasonMetadata['title']]) ??
            (number == 0 ? 'Especiales' : 'Temporada $number');
        final seasonEpisodes = parsedEpisodes
            .where((episode) => (episode.seasonNumber ?? 0) == number)
            .toList()
          ..sort((a, b) => (a.episodeNumber ?? 0).compareTo(b.episodeNumber ?? 0));
        final season = MediaItem.plex(
          id: seasonId,
          kind: MediaKind.season,
          title: seasonTitle,
          summary: stringValue(seasonMetadata['overview']),
          parentId: showId,
          parentTitle: title,
          index: number,
          thumbPath: firstValue([
            seasonMetadata['cover'], seasonMetadata['cover_big'], seasonMetadata['cover_tmdb'],
            seasonMetadata['movie_image'], seasonMetadata['poster'], seasonMetadata['poster_path'],
          ]) ?? poster,
          leafCount: intValue(seasonMetadata['episode_count']) ?? seasonEpisodes.length,
        );
        seasons.add(season);
        episodesBySeason[seasonId] = seasonEpisodes.map((episode) => MediaItem.plex(
          id: '$showId:episode:${episode.id}',
          kind: MediaKind.episode,
          title: episode.title,
          summary: episode.plot,
          parentId: seasonId,
          parentTitle: seasonTitle,
          parentIndex: number,
          grandparentId: showId,
          grandparentTitle: title,
          grandparentThumbPath: poster,
          index: episode.episodeNumber,
          thumbPath: episode.posterUrl ?? season.thumbPath,
          durationMs: episode.durationSeconds == null ? null : episode.durationSeconds! * 1000,
          raw: {'iptvStreamUrl': episode.streamUrl},
        )).toList(growable: false);
      }
      return IptvVodSeriesDetails(
        metadata: show,
        seasons: seasons,
        episodesBySeason: episodesBySeason,
      );
    } finally {
      client.close();
    }
  }

  static const _detailsCachePrefix = 'vision_iptv_vod_details_';
  static final Map<String, Future<IptvVodItem>> _detailsInFlight = {};

  /// Loads Xtream metadata, reusing a small persistent metadata-only cache.
  /// The cache deliberately excludes stream URLs and credentials.
  Future<IptvVodItem> loadDetails(IptvVodItem item) async {
    if (item.sourceType != IptvVodSourceType.xtream) return item;
    final cacheKey = '$_detailsCachePrefix${Uri.encodeComponent(item.stableKey)}';
    final pending = _detailsInFlight[cacheKey];
    if (pending != null) return pending;

    final future = _loadDetailsUncached(item, cacheKey);
    _detailsInFlight[cacheKey] = future;
    try {
      return await future;
    } finally {
      if (identical(_detailsInFlight[cacheKey], future)) {
        _detailsInFlight.remove(cacheKey);
      }
    }
  }

  Future<IptvVodItem> _loadDetailsUncached(IptvVodItem item, String cacheKey) async {
    final prefs = await SharedPreferences.getInstance();
    final cached = prefs.getString(cacheKey);
    if (cached != null) {
      try {
        final value = jsonDecode(cached);
        if (value is Map) {
          final data = Map<String, dynamic>.from(value);
          return item.copyWith(
            backdropUrl: data['backdropUrl'] as String?,
            plot: data['plot'] as String?,
            year: data['year'] as int?,
            rating: (data['rating'] as num?)?.toDouble(),
            durationSeconds: data['durationSeconds'] as int?,
          );
        }
      } catch (_) {
        await prefs.remove(cacheKey);
      }
    }

    final source = _sources(prefs).where((row) => row['id'] == item.sourceId).firstOrNull;
    if (source == null) return item;
    final base = Uri.tryParse(source['url'] ?? '');
    final username = source['user'] ?? '';
    final password = source['password'] ?? '';
    if (base == null || username.isEmpty || password.isEmpty) return item;
    final movie = item.kind == IptvVodKind.movie;
    final uri = base.replace(
      path: base.path.replaceFirst(RegExp(r'/+
  /// Retrieves category names only, without importing movie/show entries.
  Future<Map<String, Map<String, List<String>>>> loadGroups() async {
    final prefs = await SharedPreferences.getInstance();
    final result = <String, Map<String, List<String>>>{};
    for (final source in _sources(prefs)) {
      final id = source['id'] ?? '';
      if (id.isEmpty) continue;
      try {
        result[id] = await _loadSourceGroups(source);
      } catch (_) {
        result[id] = {'movie': <String>[], 'series': <String>[]};
      }
    }
    return result;
  }

  Future<void> saveSelections(Map<String, Map<String, List<String>>> value) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(selectionKey, jsonEncode(value));
    for (final source in _sources(prefs)) {
      final id = source['id'] ?? '';
      if (id.isNotEmpty) await prefs.remove('$_cachePrefix$id');
    }
  }

  Map<String, Map<String, List<String>>> _selections(SharedPreferences prefs) {
    try {
      final raw = jsonDecode(prefs.getString(selectionKey) ?? '{}') as Map;
      return raw.map((key, value) {
        final map = value as Map;
        return MapEntry('$key', {
          'movie': (map['movie'] as List? ?? const []).whereType<String>().toList(),
          'series': (map['series'] as List? ?? const []).whereType<String>().toList(),
        });
      });
    } catch (_) { return {}; }
  }

  List<IptvVodItem> _filter(List<IptvVodItem> items, Map<String,List<String>> selected) =>
    items.where((item) => (selected[item.kind == IptvVodKind.movie ? 'movie' : 'series'] ?? const [])
      .contains(item.categoryName ?? '')).toList(growable:false);

  List<Map<String, String>> _sources(SharedPreferences prefs) {
    try {
      final raw = jsonDecode(prefs.getString('vision_iptv_lists') ?? '[]') as List;
      return raw.map((entry) => Map<String, String>.from(entry as Map))
          .where((entry) => entry['active'] != 'false').toList();
    } catch (_) {
      final url = prefs.getString('vision_iptv_url') ?? '';
      return url.isEmpty ? [] : [{'url': url, 'id': url.hashCode.toString(), 'type': 'm3u'}];
    }
  }

  Future<Map<String,List<String>>> _loadSourceGroups(Map<String,String> source) async {
    final url = Uri.parse(source['url'] ?? '');
    final client = http.Client();
    try {
      if (source['type'] == 'xc') {
        final user=source['user']??'', password=source['password']??'';
        if(user.isEmpty||password.isEmpty) throw StateError('Credenciales Xtream incompletas');
        Future<dynamic> api(String action) async {
          final uri=url.replace(path:'${url.path.replaceFirst(RegExp(r'/+$'), '')}/player_api.php',
            queryParameters:{'username':user,'password':password,'action':action});
          final response=await client.get(uri).timeout(const Duration(seconds:45));
          if(response.statusCode!=200) throw HttpException('HTTP ${response.statusCode}');
          return jsonDecode(response.body);
        }
        List<String> names(dynamic rows) {
          if (rows is! List) return <String>[];
          final result = rows.whereType<Map>()
              .map((row) => '${row['category_name'] ?? ''}'.trim())
              .where((value) => value.isNotEmpty).toSet().toList();
          result.sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase()));
          return result;
        }
        final movies=names(await api('get_vod_categories'));
        final series=names(await api('get_series_categories'));
        return {'movie':movies,'series':series};
      }
      final response=await client.get(url).timeout(const Duration(seconds:90));
      if(response.statusCode!=200) throw HttpException('HTTP ${response.statusCode}');
      return IptvVodParser.parseM3uGroups(response.body);
    } finally { client.close(); }
  }

  Future<List<IptvVodItem>> _loadSource(Map<String, String> source, Map<String,List<String>> selected) async {
    final url = Uri.parse(source['url'] ?? '');
    final client = http.Client();
    try {
      if (source['type'] == 'xc') {
        final user=source['user']??'', password=source['password']??'';
        if(user.isEmpty||password.isEmpty)return const [];
        Future<dynamic> api(String action, {String? categoryId}) async {
          final uri=url.replace(path:'${url.path.replaceFirst(RegExp(r'/+$'), '')}/player_api.php',
            queryParameters:{
              'username':user,'password':password,'action':action,
              if(categoryId!=null) 'category_id':categoryId,
            });
          final response=await client.get(uri).timeout(
            const Duration(seconds:60),
            onTimeout: () => throw TimeoutException(
              'Tiempo agotado al consultar $action (categoría ${categoryId ?? 'sin categoría'})',
              const Duration(seconds:60),
            ),
          );
          if(response.statusCode!=200) throw HttpException('HTTP ${response.statusCode} en $action');
          return jsonDecode(response.body);
        }

        Map<String,String> names(dynamic rows) {
          final result=<String,String>{};
          if(rows is List) {
            for(final row in rows) {
              if(row is Map) {
                final id='${row['category_id']??''}'.trim();
                final name='${row['category_name']??''}'.trim();
                if(id.isNotEmpty&&name.isNotEmpty) result[id]=name;
              }
            }
          }
          return result;
        }

        // Category metadata is small. Never request the provider's full VOD
        // catalogue: fetch only the category IDs explicitly selected by user.
        final movieNames=names(await api('get_vod_categories'));
        final seriesNames=names(await api('get_series_categories'));
        final selectedMovieIds=movieNames.entries
          .where((e)=>(selected['movie']??const <String>[]).contains(e.value))
          .map((e)=>e.key).toList(growable:false);
        final selectedSeriesIds=seriesNames.entries
          .where((e)=>(selected['series']??const <String>[]).contains(e.value))
          .map((e)=>e.key).toList(growable:false);

        Future<List<dynamic>> loadSelected(String action,List<String> ids) async {
          final result=<dynamic>[];
          // Keep concurrency bounded so providers with connection limits are
          // not overwhelmed, while allowing independent categories to load.
          for(var offset=0;offset<ids.length;offset+=3) {
            final batch=ids.skip(offset).take(3);
            final responses=await Future.wait(batch.map((id)=>api(action,categoryId:id)));
            for(final response in responses) {
              if(response is List) result.addAll(response);
              else throw FormatException('Respuesta no válida en $action');
            }
          }
          return result;
        }

        final movieRows=await loadSelected('get_vod_streams',selectedMovieIds);
        final seriesRows=await loadSelected('get_series',selectedSeriesIds);
        return [
          ...IptvVodParser.parseXtreamMovies(movieRows,sourceId:source['id']??'',baseUrl:url.toString(),username:user,password:password,categories:movieNames),
          ...IptvVodParser.parseXtreamSeries(seriesRows,sourceId:source['id']??'',baseUrl:url.toString(),username:user,password:password,categories:seriesNames),
        ];
      }
      final response=await client.get(url).timeout(const Duration(seconds:90));
      if(response.statusCode!=200) throw HttpException('HTTP ${response.statusCode}');
      return IptvVodParser.parseM3u(response.body,sourceId:source['id']??'',allowedGroups:(selected['movie']??const []).toSet()..addAll(selected['series']??const []));
    } finally { client.close(); }
  }
}
), '') + '/player_api.php',
      queryParameters: {
        'username': username,
        'password': password,
        'action': movie ? 'get_vod_info' : 'get_series_info',
        movie ? 'vod_id' : 'series_id': item.id,
      },
    );
    final client = http.Client();
    try {
      final response = await client.get(uri).timeout(const Duration(seconds: 20));
      if (response.statusCode != 200) return item;
      final decoded = jsonDecode(response.body);
      if (decoded is! Map || decoded['info'] is! Map) return item;
      final info = decoded['info'] as Map;
      final rawBackdrop = info['backdrop_path'] ?? info['backdrop'] ?? info['backdrop_url'];
      String? backdrop;
      if (rawBackdrop is List) {
        for (final entry in rawBackdrop) {
          final value = '${entry ?? ''}'.trim();
          if (value.isNotEmpty) { backdrop = value; break; }
        }
      } else if (rawBackdrop != null && '$rawBackdrop'.trim().isNotEmpty) {
        backdrop = '$rawBackdrop'.trim();
      }
      final rawPlot = info['plot'] ?? info['description'] ?? info['overview'] ?? info['synopsis'];
      final plot = rawPlot == null || '$rawPlot'.trim().isEmpty ? null : '$rawPlot'.trim();
      final rawYear = info['year'] ?? info['releasedate'] ?? info['release_date'];
      final yearText = '${rawYear ?? ''}'.trim();
      final year = int.tryParse(yearText.length >= 4 ? yearText.substring(0, 4) : yearText);
      final rating = double.tryParse('${info['rating'] ?? info['rating_5based'] ?? ''}');
      int? durationSeconds = int.tryParse('${info['duration_secs'] ?? ''}');
      final rawDuration = info['duration'];
      if (durationSeconds == null && rawDuration is String) {
        final parts = rawDuration.split(':').map((part) => int.tryParse(part)).toList();
        if (parts.length == 3 && parts.every((part) => part != null)) {
          durationSeconds = parts[0]! * 3600 + parts[1]! * 60 + parts[2]!;
        }
      }
      final enriched = item.copyWith(
        backdropUrl: backdrop, plot: plot, year: year, rating: rating,
        durationSeconds: durationSeconds,
      );
      // Store only metadata fields. Do not cache credentials or stream URLs.
      if ((plot?.isNotEmpty == true) || backdrop != null || year != null ||
          rating != null || durationSeconds != null) {
        await prefs.setString(cacheKey, jsonEncode({
          'backdropUrl': backdrop,
          'plot': plot,
          'year': year,
          'rating': rating,
          'durationSeconds': durationSeconds,
        }));
      }
      return enriched;
    } catch (_) {
      return item;
    } finally {
      client.close();
    }
  }
  /// Retrieves category names only, without importing movie/show entries.
  Future<Map<String, Map<String, List<String>>>> loadGroups() async {
    final prefs = await SharedPreferences.getInstance();
    final result = <String, Map<String, List<String>>>{};
    for (final source in _sources(prefs)) {
      final id = source['id'] ?? '';
      if (id.isEmpty) continue;
      try {
        result[id] = await _loadSourceGroups(source);
      } catch (_) {
        result[id] = {'movie': <String>[], 'series': <String>[]};
      }
    }
    return result;
  }

  Future<void> saveSelections(Map<String, Map<String, List<String>>> value) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(selectionKey, jsonEncode(value));
    for (final source in _sources(prefs)) {
      final id = source['id'] ?? '';
      if (id.isNotEmpty) await prefs.remove('$_cachePrefix$id');
    }
  }

  Map<String, Map<String, List<String>>> _selections(SharedPreferences prefs) {
    try {
      final raw = jsonDecode(prefs.getString(selectionKey) ?? '{}') as Map;
      return raw.map((key, value) {
        final map = value as Map;
        return MapEntry('$key', {
          'movie': (map['movie'] as List? ?? const []).whereType<String>().toList(),
          'series': (map['series'] as List? ?? const []).whereType<String>().toList(),
        });
      });
    } catch (_) { return {}; }
  }

  List<IptvVodItem> _filter(List<IptvVodItem> items, Map<String,List<String>> selected) =>
    items.where((item) => (selected[item.kind == IptvVodKind.movie ? 'movie' : 'series'] ?? const [])
      .contains(item.categoryName ?? '')).toList(growable:false);

  List<Map<String, String>> _sources(SharedPreferences prefs) {
    try {
      final raw = jsonDecode(prefs.getString('vision_iptv_lists') ?? '[]') as List;
      return raw.map((entry) => Map<String, String>.from(entry as Map))
          .where((entry) => entry['active'] != 'false').toList();
    } catch (_) {
      final url = prefs.getString('vision_iptv_url') ?? '';
      return url.isEmpty ? [] : [{'url': url, 'id': url.hashCode.toString(), 'type': 'm3u'}];
    }
  }

  Future<Map<String,List<String>>> _loadSourceGroups(Map<String,String> source) async {
    final url = Uri.parse(source['url'] ?? '');
    final client = http.Client();
    try {
      if (source['type'] == 'xc') {
        final user=source['user']??'', password=source['password']??'';
        if(user.isEmpty||password.isEmpty) throw StateError('Credenciales Xtream incompletas');
        Future<dynamic> api(String action) async {
          final uri=url.replace(path:'${url.path.replaceFirst(RegExp(r'/+$'), '')}/player_api.php',
            queryParameters:{'username':user,'password':password,'action':action});
          final response=await client.get(uri).timeout(const Duration(seconds:45));
          if(response.statusCode!=200) throw HttpException('HTTP ${response.statusCode}');
          return jsonDecode(response.body);
        }
        List<String> names(dynamic rows) {
          if (rows is! List) return <String>[];
          final result = rows.whereType<Map>()
              .map((row) => '${row['category_name'] ?? ''}'.trim())
              .where((value) => value.isNotEmpty).toSet().toList();
          result.sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase()));
          return result;
        }
        final movies=names(await api('get_vod_categories'));
        final series=names(await api('get_series_categories'));
        return {'movie':movies,'series':series};
      }
      final response=await client.get(url).timeout(const Duration(seconds:90));
      if(response.statusCode!=200) throw HttpException('HTTP ${response.statusCode}');
      return IptvVodParser.parseM3uGroups(response.body);
    } finally { client.close(); }
  }

  Future<List<IptvVodItem>> _loadSource(Map<String, String> source, Map<String,List<String>> selected) async {
    final url = Uri.parse(source['url'] ?? '');
    final client = http.Client();
    try {
      if (source['type'] == 'xc') {
        final user=source['user']??'', password=source['password']??'';
        if(user.isEmpty||password.isEmpty)return const [];
        Future<dynamic> api(String action, {String? categoryId}) async {
          final uri=url.replace(path:'${url.path.replaceFirst(RegExp(r'/+$'), '')}/player_api.php',
            queryParameters:{
              'username':user,'password':password,'action':action,
              if(categoryId!=null) 'category_id':categoryId,
            });
          final response=await client.get(uri).timeout(
            const Duration(seconds:60),
            onTimeout: () => throw TimeoutException(
              'Tiempo agotado al consultar $action (categoría ${categoryId ?? 'sin categoría'})',
              const Duration(seconds:60),
            ),
          );
          if(response.statusCode!=200) throw HttpException('HTTP ${response.statusCode} en $action');
          return jsonDecode(response.body);
        }

        Map<String,String> names(dynamic rows) {
          final result=<String,String>{};
          if(rows is List) {
            for(final row in rows) {
              if(row is Map) {
                final id='${row['category_id']??''}'.trim();
                final name='${row['category_name']??''}'.trim();
                if(id.isNotEmpty&&name.isNotEmpty) result[id]=name;
              }
            }
          }
          return result;
        }

        // Category metadata is small. Never request the provider's full VOD
        // catalogue: fetch only the category IDs explicitly selected by user.
        final movieNames=names(await api('get_vod_categories'));
        final seriesNames=names(await api('get_series_categories'));
        final selectedMovieIds=movieNames.entries
          .where((e)=>(selected['movie']??const <String>[]).contains(e.value))
          .map((e)=>e.key).toList(growable:false);
        final selectedSeriesIds=seriesNames.entries
          .where((e)=>(selected['series']??const <String>[]).contains(e.value))
          .map((e)=>e.key).toList(growable:false);

        Future<List<dynamic>> loadSelected(String action,List<String> ids) async {
          final result=<dynamic>[];
          // Keep concurrency bounded so providers with connection limits are
          // not overwhelmed, while allowing independent categories to load.
          for(var offset=0;offset<ids.length;offset+=3) {
            final batch=ids.skip(offset).take(3);
            final responses=await Future.wait(batch.map((id)=>api(action,categoryId:id)));
            for(final response in responses) {
              if(response is List) result.addAll(response);
              else throw FormatException('Respuesta no válida en $action');
            }
          }
          return result;
        }

        final movieRows=await loadSelected('get_vod_streams',selectedMovieIds);
        final seriesRows=await loadSelected('get_series',selectedSeriesIds);
        return [
          ...IptvVodParser.parseXtreamMovies(movieRows,sourceId:source['id']??'',baseUrl:url.toString(),username:user,password:password,categories:movieNames),
          ...IptvVodParser.parseXtreamSeries(seriesRows,sourceId:source['id']??'',baseUrl:url.toString(),username:user,password:password,categories:seriesNames),
        ];
      }
      final response=await client.get(url).timeout(const Duration(seconds:90));
      if(response.statusCode!=200) throw HttpException('HTTP ${response.statusCode}');
      return IptvVodParser.parseM3u(response.body,sourceId:source['id']??'',allowedGroups:(selected['movie']??const []).toSet()..addAll(selected['series']??const []));
    } finally { client.close(); }
  }
}
