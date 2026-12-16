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
        Future<dynamic> api(String action) async {
          final uri=url.replace(path:'${url.path.replaceFirst(RegExp(r'/+$'), '')}/player_api.php',
            queryParameters:{'username':user,'password':password,'action':action});
          final response=await client.get(uri).timeout(const Duration(seconds:60));
          if(response.statusCode!=200) throw HttpException('HTTP ${response.statusCode}');
          return jsonDecode(response.body);
        }
        final movieCategories=await api('get_vod_categories');
        final seriesCategories=await api('get_series_categories');
        final movies=await api('get_vod_streams');
        final series=await api('get_series');
        Map<String,String> names(dynamic rows) {
          final result=<String,String>{};
          if(rows is List) for(final row in rows) { if(row is Map) result['${row['category_id']}']='${row['category_name']??''}'; }
          return result;
        }
        final movieNames=names(movieCategories), seriesNames=names(seriesCategories);
        final movieIds=movieNames.entries.where((e)=>(selected['movie']??const []).contains(e.value)).map((e)=>e.key).toSet();
        final seriesIds=seriesNames.entries.where((e)=>(selected['series']??const []).contains(e.value)).map((e)=>e.key).toSet();
        final filteredMovies=movies is List?movies.where((row)=>row is Map&&movieIds.contains('${row['category_id']}')).toList():<dynamic>[];
        final filteredSeries=series is List?series.where((row)=>row is Map&&seriesIds.contains('${row['category_id']}')).toList():<dynamic>[];
        return [
          ...IptvVodParser.parseXtreamMovies(filteredMovies,sourceId:source['id']??'',baseUrl:url.toString(),username:user,password:password,categories:movieNames),
          ...IptvVodParser.parseXtreamSeries(filteredSeries,sourceId:source['id']??'',baseUrl:url.toString(),username:user,password:password,categories:seriesNames),
        ];
      }
      final response=await client.get(url).timeout(const Duration(seconds:90));
      if(response.statusCode!=200) throw HttpException('HTTP ${response.statusCode}');
      return IptvVodParser.parseM3u(response.body,sourceId:source['id']??'',allowedGroups:(selected['movie']??const []).toSet()..addAll(selected['series']??const []));
    } finally { client.close(); }
  }
}
