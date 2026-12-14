import 'dart:async';
import 'dart:convert';
import 'package:crypto/crypto.dart';
import 'package:path_provider/path_provider.dart';
import '../services/image_cache_service.dart';
import 'dart:io';
import 'dart:typed_data' show ByteData;
import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import '../media/media_server_client.dart';
import '../utils/media_image_helper.dart';

/// Persist only the calculated ARGB value, never the artwork or credentials.
/// The cache identity includes the server and artwork revision/path.
class AmbientArtworkPalette {
  static final Map<String, Color> _cache = <String, Color>{};
  static const int maxEntries = 160;
  static const int _diskLimit = 3000;
  static final Map<String,int> _stored=<String,int>{};
  static final Map<String,Future<Color?>> _pending=<String,Future<Color?>>{};
  static Future<void>? _initializing;
  static Future<void> _writes=Future<void>.value();
  static File? _file;

  static String _key(String path,MediaServerClient? client,String? localPath)=>
      sha1.convert(utf8.encode(jsonEncode([1,client?.serverId.toString(),redactArtworkUrl(path),localPath]))).toString();

  static Future<void> initialize()=>_initializing??=_load();
  static Future<void> _load()async{
    try{
      final dir=await getApplicationSupportDirectory();
      _file=File(dir.path+'/vision_ambient_colors_v1.json');
      if(!await _file!.exists())return;
      final data=jsonDecode(await _file!.readAsString());
      if(data is! Map)return;
      for(final entry in data.entries){
        if(entry.key is String&&entry.value is int){
          _stored[entry.key as String]=entry.value as int;
          if(_stored.length>_diskLimit)_stored.remove(_stored.keys.first);
        }
      }
    }catch(_){}
  }

  static void _remember(String key,Color color){
    _cache.remove(key);
    if(_cache.length>=maxEntries)_cache.remove(_cache.keys.first);
    _cache[key]=color;
  }

  static void _persist(String key,Color color){
    _stored.remove(key);
    _stored[key]=color.toARGB32();
    if(_stored.length>_diskLimit)_stored.remove(_stored.keys.first);
    // Serialize atomic writes; a failed write cannot break image display.
    _writes=_writes.then((_)async{
      final file=_file;
      if(file==null)return;
      final temp=File(file.path+'.tmp');
      await temp.writeAsString(jsonEncode(_stored),flush:true);
      await temp.rename(file.path);
    }).catchError((Object _){});
  }

  static Color? cachedColor(String path,{MediaServerClient? client,String? localPath}){
    final key=_key(path,client,localPath);
    final hot=_cache[key];
    if(hot!=null)return hot;
    final value=_stored[key];
    if(value==null)return null;
    final color=Color(value);
    _remember(key,color);
    return color;
  }

  static Future<Color?> resolve({
    required String path,
    required MediaServerClient? client,
    required bool allowNetwork,
    String? localPath,
  }) async {
    await initialize();
    final key=_key(path,client,localPath);
    final cached=cachedColor(path,client:client,localPath:localPath);
    if(cached!=null)return cached;
    if(!allowNetwork&&localPath==null)return null;
    final existing=_pending[key];
    if(existing!=null)return existing;
    final task=_calculate(path:path,client:client,allowNetwork:allowNetwork,localPath:localPath);
    _pending[key]=task;
    try{
      final color=await task;
      if(color!=null){_remember(key,color);_persist(key,color);}
      return color;
    }finally{_pending.remove(key);}
  }

  static Future<Color?> _calculate({
    required String path,
    required MediaServerClient? client,
    required bool allowNetwork,
    String? localPath,
  })async{
    try{
      final ImageProvider provider;
      if (localPath != null && await File(localPath).exists()) {
        provider = ResizeImage(FileImage(File(localPath)), width: 40, height: 40);
      } else {
        if (!allowNetwork) return null;
        final url = MediaImageHelper.getOptimizedImageUrl(
          client: client,
          thumbPath: path,
          maxWidth: 40,
          maxHeight: 40,
          pixelRatio: 1,
          imageType: ImageType.art,
        );
        if (url.isEmpty) return null;
        provider = MediaImageHelper.serverArtworkProvider(
          imageUrl: url, memWidth: 40, memHeight: 40,
        );
      }
      final stream = provider.resolve(const ImageConfiguration());
      final completer = Completer<ImageInfo>();
      final listener = ImageStreamListener(
        (info, _) {
          if (!completer.isCompleted) {completer.complete(info);} else {info.dispose();}
        },
        onError: (Object error, StackTrace? trace) {
          if (!completer.isCompleted) completer.completeError(error, trace);
        },
      );
      stream.addListener(listener);
      final ByteData? data;
      try{
        final info=await completer.future.timeout(const Duration(seconds:4));
        try{data=await info.image.toByteData(format:ui.ImageByteFormat.rawRgba);}
        finally{info.dispose();}
      }finally{stream.removeListener(listener);}
      if (data == null) return null;
      final bytes = data.buffer.asUint8List();
      final buckets = <int, (double, double, double, double)>{};
      for (var i = 0; i + 3 < bytes.length; i += 4) {
        if (bytes[i + 3] < 180) continue;
        final r = bytes[i], g = bytes[i + 1], b = bytes[i + 2];
        final max = [r, g, b].reduce((a, b) => a > b ? a : b);
        final min = [r, g, b].reduce((a, b) => a < b ? a : b);
        if (max < 45 || min > 220 || max - min < 22) continue;
        final key = ((r ~/ 32) << 6) | ((g ~/ 32) << 3) | (b ~/ 32);
        final previous = buckets[key];
        // Prefer saturated, luminous colors that occupy substantial regions.
        // Do not let a tiny vivid highlight dominate the whole background.
        final saturation = (max - min) / (max == 0 ? 1 : max);
        final luminance = (r * 0.2126 + g * 0.7152 + b * 0.0722) / 255;
        final weight = (0.45 + saturation * 0.55) *
            (luminance < 0.12 || luminance > 0.88 ? 0.35 : 1.0);
        buckets[key] = (
          (previous?.$1 ?? 0) + weight,
          (previous?.$2 ?? 0) + r * weight,
          (previous?.$3 ?? 0) + g * weight,
          (previous?.$4 ?? 0) + b * weight,
        );
      }
      if (buckets.isEmpty) return null;
      final best = buckets.values.reduce((a, b) => a.$1 > b.$1 ? a : b);
      final color = Color.fromARGB(255,
        (best.$2 / best.$1).round().clamp(0, 255),
        (best.$3 / best.$1).round().clamp(0, 255),
        (best.$4 / best.$1).round().clamp(0, 255));
      return color;
    } catch (_) {
      return null;
    }
  }
}
