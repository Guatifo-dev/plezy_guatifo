import 'dart:io';
import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import '../models/iptv_vod_item.dart';
import 'iptv_vod_parser.dart';

/// Loads and caches VOD independently of the live-channel snapshot and EPG.
class IptvVodCatalogService {
  static const _cachePrefix = 'vision_iptv_vod_cache_';

  Future<List<IptvVodItem>> load({bool refresh = false}) async {
    final prefs = await SharedPreferences.getInstance();
    final sources = _sources(prefs);
    final all = <IptvVodItem>[];
    for (final source in sources) {
      final id = source['id'] ?? '';
      if (id.isEmpty) continue;
      final cacheKey = '$_cachePrefix$id';
      if (!refresh) {
        final cached = prefs.getString(cacheKey);
        if (cached != null) {
          try {
            final rows = jsonDecode(cached) as List;
            all.addAll(rows.map((row) =>
                IptvVodItem.fromJson(Map<String, Object?>.from(row as Map))));
            continue;
          } catch (_) {}
        }
      }
      try {
        final parsed = await _loadSource(source);
        await prefs.setString(cacheKey,
            jsonEncode(parsed.map((item) => item.toJson()).toList()));
        all.addAll(parsed);
      } catch (_) {
        final cached = prefs.getString(cacheKey);
        if (cached == null) rethrow;
        final rows = jsonDecode(cached) as List;
        all.addAll(rows.map((row) =>
            IptvVodItem.fromJson(Map<String, Object?>.from(row as Map))));
      }
    }
    return all;
  }

  List<Map<String, String>> _sources(SharedPreferences prefs) {
    try {
      final raw = jsonDecode(prefs.getString('vision_iptv_lists') ?? '[]') as List;
      return raw.map((entry) => Map<String, String>.from(entry as Map))
          .where((entry) => entry['active'] != 'false').toList();
    } catch (_) {
      final url = prefs.getString('vision_iptv_url') ?? '';
      return url.isEmpty ? [] : [
        {'url': url, 'id': url.hashCode.toString(), 'type': 'm3u'}
      ];
    }
  }

  Future<List<IptvVodItem>> _loadSource(Map<String, String> source) async {
    final url = Uri.parse(source['url'] ?? '');
    final client = http.Client();
    try {
      if (source['type'] == 'xc') {
        final user = source['user'] ?? '';
        final password = source['password'] ?? '';
        if (user.isEmpty || password.isEmpty) return const [];
        Future<dynamic> api(String action) async {
          final uri = url.replace(path:
              '${url.path.replaceFirst(RegExp(r'/+$'), '')}/player_api.php',
              queryParameters: {'username': user, 'password': password, 'action': action});
          final response = await client.get(uri).timeout(const Duration(seconds: 60));
          if (response.statusCode != 200) throw HttpException('HTTP ${response.statusCode}');
          return jsonDecode(response.body);
        }
        final movieCategories = await api('get_vod_categories');
        final seriesCategories = await api('get_series_categories');
        final movies = await api('get_vod_streams');
        final series = await api('get_series');
        Map<String, String> names(dynamic rows) {
          final result = <String, String>{};
          if (rows is List) for (final row in rows) {
            if (row is Map) result['${row['category_id']}'] =
                '${row['category_name'] ?? ''}';
          }
          return result;
        }
        return [
          ...IptvVodParser.parseXtreamMovies(movies is List ? movies : [],
              sourceId: source['id'] ?? '', baseUrl: url.toString(),
              username: user, password: password,
              categories: names(movieCategories)),
          ...IptvVodParser.parseXtreamSeries(series is List ? series : [],
              sourceId: source['id'] ?? '', baseUrl: url.toString(),
              username: user, password: password,
              categories: names(seriesCategories)),
        ];
      }
      final response = await client.get(url).timeout(const Duration(seconds: 90));
      if (response.statusCode != 200) throw HttpException('HTTP ${response.statusCode}');
      return IptvVodParser.parseM3u(response.body, sourceId: source['id'] ?? '');
    } finally {
      client.close();
    }
  }
}
