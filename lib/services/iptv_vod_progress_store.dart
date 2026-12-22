import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Durable resume points for direct IPTV VOD streams. Kept separate from
/// Plex/offline watch-state storage because these items have no server id.
class IptvVodProgressStore {
  static const _key = 'vision_iptv_vod_progress_v1';

  // Position events are intentionally persisted asynchronously by the player.
  // Serialize read/modify/write operations so overlapping 5-second saves
  // cannot overwrite a newer offset with an older snapshot. Readers wait for
  // all writes already queued before taking their snapshot.
  static Future<void> _pendingWrites = Future<void>.value();

  Future<void> _waitForPendingWrites() => _pendingWrites;

  /// Snapshot of all locally stored IPTV VOD offsets, keyed by media item id.
  /// Used to derive the series-level Continue Watching group without server calls.
  Future<Map<String, ({int offsetMs, int durationMs})>> loadAllProgress() async {
    await _waitForPendingWrites();
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_key);
    if (raw == null) return const {};
    try {
      final values = jsonDecode(raw) as Map<String, dynamic>;
      return {
        for (final entry in values.entries)
          if (entry.value is Map)
            entry.key: (
              offsetMs: ((entry.value as Map)['offsetMs'] as num?)?.toInt() ?? 0,
              durationMs: ((entry.value as Map)['durationMs'] as num?)?.toInt() ?? 0,
            ),
      };
    } catch (error, stack) {
      debugPrint('[IPTV VOD DIAG] LOAD_ALL_PROGRESS ERROR=$error $stack');
      return const {};
    }
  }

  Future<int> loadOffset(String itemId) async {
    await _waitForPendingWrites();
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_key);
    if (raw == null) {
      debugPrint('[IPTV VOD DIAG] LOAD_OFFSET id=$itemId result=NO_STORE');
      return 0;
    }
    try {
      final values = jsonDecode(raw) as Map<String, dynamic>;
      final entry = values[itemId];
      if (entry is! Map) {
        debugPrint('[IPTV VOD DIAG] LOAD_OFFSET id=$itemId result=ID_NOT_FOUND storedIds=${values.keys.toList()}');
        return 0;
      }
      final offset = (entry['offsetMs'] as num?)?.toInt() ?? 0;
      final duration = (entry['durationMs'] as num?)?.toInt() ?? 0;
      final valid = offset > 0 && duration >= 0 &&
          !(duration > 0 && (offset >= duration || offset / duration >= 0.9));
      debugPrint('[IPTV VOD DIAG] LOAD_OFFSET id=$itemId offsetMs=$offset durationMs=$duration valid=$valid');
      if (!valid) return 0;
      return offset;
    } catch (error, stack) {
      debugPrint('[IPTV VOD DIAG] LOAD_OFFSET id=$itemId ERROR=$error $stack');
      return 0;
    }
  }

  Future<({int offsetMs, int durationMs})> loadProgress(String itemId) async {
    await _waitForPendingWrites();
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_key);
    if (raw == null) {
      debugPrint('[IPTV VOD DIAG] LOAD_PROGRESS id=$itemId result=NO_STORE');
      return (offsetMs: 0, durationMs: 0);
    }
    try {
      final values = jsonDecode(raw) as Map<String, dynamic>;
      final entry = values[itemId];
      if (entry is! Map) {
        debugPrint('[IPTV VOD DIAG] LOAD_PROGRESS id=$itemId result=ID_NOT_FOUND storedIds=${values.keys.toList()}');
        return (offsetMs: 0, durationMs: 0);
      }
      final offset = (entry['offsetMs'] as num?)?.toInt() ?? 0;
      final duration = (entry['durationMs'] as num?)?.toInt() ?? 0;
      // Keep near-complete offsets available to the thumbnail UI so it can
      // render the watched check. Resume lookup applies its own 90% cutoff.
      final valid = offset > 0 && duration >= 0;
      debugPrint('[IPTV VOD DIAG] LOAD_PROGRESS id=$itemId offsetMs=$offset durationMs=$duration valid=$valid');
      if (!valid) return (offsetMs: 0, durationMs: duration);
      return (offsetMs: offset, durationMs: duration);
    } catch (error, stack) {
      debugPrint('[IPTV VOD DIAG] LOAD_PROGRESS id=$itemId ERROR=$error $stack');
      return (offsetMs: 0, durationMs: 0);
    }
  }

  Future<void> save(String itemId, int offsetMs, int durationMs) {
    if (itemId.isEmpty || durationMs < 0 || offsetMs <= 0) {
      debugPrint('[IPTV VOD DIAG] SAVE_SKIPPED id=$itemId offsetMs=$offsetMs durationMs=$durationMs');
      return Future<void>.value();
    }

    final write = _pendingWrites.then((_) async {
      final prefs = await SharedPreferences.getInstance();
      Map<String, dynamic> values = {};
      try {
        final raw = prefs.getString(_key);
        if (raw != null) values = Map<String, dynamic>.from(jsonDecode(raw) as Map);
      } catch (_) {}
      // Retain the final offset for the watched-check UI. loadOffset()
      // independently suppresses resume points at or above 90%.
      values[itemId] = {
        'offsetMs': offsetMs,
        'durationMs': durationMs,
        'updatedAt': DateTime.now().millisecondsSinceEpoch,
      };
      final persisted = await prefs.setString(_key, jsonEncode(values));
      debugPrint('[IPTV VOD DIAG] SAVE id=$itemId offsetMs=$offsetMs durationMs=$durationMs persisted=$persisted storedIds=${values.keys.toList()}');
    });

    // Keep the queue usable after an individual storage failure while still
    // returning the original error to callers that choose to await this save.
    _pendingWrites = write.then<void>((_) {}, onError: (Object error, StackTrace stack) {});
    return write;
  }

  /// Mark several IPTV episodes watched in one serialized preferences write.
  /// Each entry stores a terminal offset so the existing watched indicator
  /// treats it exactly like an individually completed episode.
  Future<void> saveMany(Map<String, int> durationsByItemId) {
    final entries = durationsByItemId.entries
        .where((entry) => entry.key.isNotEmpty)
        .toList(growable: false);
    if (entries.isEmpty) return Future<void>.value();

    final write = _pendingWrites.then((_) async {
      final prefs = await SharedPreferences.getInstance();
      Map<String, dynamic> values = {};
      try {
        final raw = prefs.getString(_key);
        if (raw != null) values = Map<String, dynamic>.from(jsonDecode(raw) as Map);
      } catch (_) {}
      final updatedAt = DateTime.now().millisecondsSinceEpoch;
      for (final entry in entries) {
        final duration = entry.value > 0 ? entry.value : 1;
        values[entry.key] = {
          'offsetMs': duration,
          'durationMs': duration,
          'updatedAt': updatedAt,
        };
      }
      await prefs.setString(_key, jsonEncode(values));
      debugPrint('[IPTV VOD DIAG] SAVE_MANY count=${entries.length}');
    });

    _pendingWrites = write.then<void>((_) {}, onError: (Object error, StackTrace stack) {});
    return write;
  }

  /// Remove several local IPTV episode progress entries in one serialized write.
  Future<void> removeMany(Iterable<String> itemIds) {
    final ids = itemIds.where((id) => id.isNotEmpty).toSet();
    if (ids.isEmpty) return Future<void>.value();

    final write = _pendingWrites.then((_) async {
      final prefs = await SharedPreferences.getInstance();
      Map<String, dynamic> values = {};
      try {
        final raw = prefs.getString(_key);
        if (raw != null) values = Map<String, dynamic>.from(jsonDecode(raw) as Map);
      } catch (_) {}
      var changed = false;
      for (final id in ids) {
        changed = values.remove(id) != null || changed;
      }
      if (!changed) return;
      if (values.isEmpty) {
        await prefs.remove(_key);
      } else {
        await prefs.setString(_key, jsonEncode(values));
      }
      debugPrint('[IPTV VOD DIAG] REMOVE_MANY count=${ids.length}');
    });

    _pendingWrites = write.then<void>((_) {}, onError: (Object error, StackTrace stack) {});
    return write;
  }

  /// Remove a local IPTV episode's progress, used when explicitly marking it
  /// unwatched. Writes share the same queue as playback checkpoints so a
  /// late checkpoint cannot restore progress after the user's menu action.
  Future<void> remove(String itemId) {
    if (itemId.isEmpty) return Future<void>.value();

    final write = _pendingWrites.then((_) async {
      final prefs = await SharedPreferences.getInstance();
      Map<String, dynamic> values = {};
      try {
        final raw = prefs.getString(_key);
        if (raw != null) values = Map<String, dynamic>.from(jsonDecode(raw) as Map);
      } catch (_) {}
      final removed = values.remove(itemId) != null;
      if (!removed) return;
      if (values.isEmpty) {
        await prefs.remove(_key);
      } else {
        await prefs.setString(_key, jsonEncode(values));
      }
      debugPrint('[IPTV VOD DIAG] REMOVE_PROGRESS id=$itemId remainingIds=${values.keys.toList()}');
    });

    _pendingWrites = write.then<void>((_) {}, onError: (Object error, StackTrace stack) {});
    return write;
  }
}
