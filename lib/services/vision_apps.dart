import 'dart:typed_data';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

class VisionApp {
  const VisionApp(this.package, this.name, this.art);
  final String package;
  final String name;
  final Uint8List? art;
}

class VisionApps {
  static const _channel = MethodChannel('plezy/vision_apps');
  static final changed = ChangeNotifier();
  static List<VisionApp> installed = const [];
  static bool enabled = false;
  static bool first = false;
  static List<String> selected = [];
  static Future<void>? _loading;
  static bool _loaded = false;
  static List<VisionApp> get visible => !enabled ? [] : [
    for (final id in selected) for (final app in installed) if (app.package == id) app,
  ];
  static VisionApp? find(String id) {
    for (final app in installed) { if ('vision-app:${app.package}' == id) return app; }
    return null;
  }
  static Future<void> load({bool refresh = false}) async {
    if (_loading != null) { await _loading; return; }
    if (_loaded && !refresh) return;
    final task = _load();
    _loading = task;
    try { await task; } finally { _loading = null; }
  }
  static Future<void> _load() async {
    final prefs = await SharedPreferences.getInstance();
    enabled = prefs.getBool('vision_apps_enabled') ?? false;
    first = prefs.getBool('vision_apps_first') ?? false;
    selected = prefs.getStringList('vision_apps_selected') ?? [];
    final rows = await _channel.invokeListMethod<dynamic>('list') ?? [];
    installed = [for (final row in rows) if (row is Map)
      VisionApp(row['package'] as String, row['name'] as String, row['art'] as Uint8List?)];
    _loaded = true;
    changed.notifyListeners();
  }
  static Future<void> save() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool('vision_apps_enabled', enabled);
    await prefs.setBool('vision_apps_first', first);
    await prefs.setStringList('vision_apps_selected', List.of(selected));
    changed.notifyListeners();
  }
  static Future<bool> open(VisionApp app) async =>
    await _channel.invokeMethod<bool>('open', {'package': app.package}) ?? false;
}
