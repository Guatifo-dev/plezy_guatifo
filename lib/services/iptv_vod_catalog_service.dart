import 'dart:async';
import 'dart:io';
import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import '../models/iptv_vod_item.dart';
import 'iptv_vod_parser.dart';

/// Loads IPTV VOD separately from live TV and Plex.
class IptvVodCatalogService {
  static const _cachePrefix = 'vision_iptv_vod_cache_';
  static const selectionKey = 'vision_iptv_vod_group_selection';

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

  /// Loads full metadata only for the item currently highlighted by the user.
  Future<IptvVodItem> loadDetails(IptvVodItem item) async {
    if (item.sourceType != IptvVodSourceType.xtream) return item;
    final prefs = await SharedPreferences.getInstance();
    final source = _sources(prefs).where((row) => row['id'] == item.sourceId).firstOrNull;
    if (source == null) return item;
    final base = Uri.tryParse(source['url'] ?? '');
    final username = source['user'] ?? '';
    final password = source['password'] ?? '';
    if (base == null || username.isEmpty || password.isEmpty) return item;
    final movie = item.kind == IptvVodKind.movie;
    final uri = base.replace(
      path: '${base.path.replaceFirst(RegExp(r'/+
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
), '')}/player_api.php',
      queryParameters: {
        'username': username, 'password': password,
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
      return item.copyWith(backdropUrl: backdrop, plot: plot);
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
