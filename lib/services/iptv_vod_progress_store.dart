import 'dart:convert';
import 'package:shared_preferences/shared_preferences.dart';

/// Durable resume points for direct IPTV VOD streams. Kept separate from
/// Plex/offline watch-state storage because these items have no server id.
class IptvVodProgressStore {
  static const _key = 'vision_iptv_vod_progress_v1';

  Future<int> loadOffset(String itemId) async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_key);
    if (raw == null) return 0;
    try {
      final values = jsonDecode(raw) as Map<String, dynamic>;
      final entry = values[itemId];
      if (entry is! Map) return 0;
      final offset = (entry['offsetMs'] as num?)?.toInt() ?? 0;
      final duration = (entry['durationMs'] as num?)?.toInt() ?? 0;
      if (offset <= 0 || duration <= 0 || offset >= duration || offset / duration >= 0.9) return 0;
      return offset;
    } catch (_) {
      return 0;
    }
  }

  Future<({int offsetMs, int durationMs})> loadProgress(String itemId) async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_key);
    if (raw == null) return (offsetMs: 0, durationMs: 0);
    try {
      final values = jsonDecode(raw) as Map<String, dynamic>;
      final entry = values[itemId];
      if (entry is! Map) return (offsetMs: 0, durationMs: 0);
      final offset = (entry['offsetMs'] as num?)?.toInt() ?? 0;
      final duration = (entry['durationMs'] as num?)?.toInt() ?? 0;
      if (offset <= 0 || duration <= 0 || offset >= duration || offset / duration >= 0.9) {
        return (offsetMs: 0, durationMs: duration);
      }
      return (offsetMs: offset, durationMs: duration);
    } catch (_) {
      return (offsetMs: 0, durationMs: 0);
    }
  }

  Future<void> save(String itemId, int offsetMs, int durationMs) async {
    if (itemId.isEmpty || durationMs <= 0 || offsetMs <= 0) return;
    final prefs = await SharedPreferences.getInstance();
    Map<String, dynamic> values = {};
    try {
      final raw = prefs.getString(_key);
      if (raw != null) values = Map<String, dynamic>.from(jsonDecode(raw) as Map);
    } catch (_) {}
    if (offsetMs >= durationMs || offsetMs / durationMs >= 0.9) {
      values.remove(itemId);
    } else {
      values[itemId] = {'offsetMs': offsetMs, 'durationMs': durationMs, 'updatedAt': DateTime.now().millisecondsSinceEpoch};
    }
    await prefs.setString(_key, jsonEncode(values));
  }
}
