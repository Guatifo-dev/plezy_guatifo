import 'dart:typed_data';
import 'package:flutter/services.dart';
class VisionSmb {
  static const _channel = MethodChannel('plezy/vision_smb');
  static Future<Map<String,dynamic>> config() async =>
      Map<String,dynamic>.from(await _channel.invokeMethod<Map>('config') ?? {});
  static Future<void> save(Map<String,dynamic> config) async { await _channel.invokeMethod<bool>('saveConfig',config); }
  static Future<List<String>> shares() async => (await _channel.invokeListMethod<String>('shares')) ?? [];
  static Future<List<String>> folders(String share,String path) async => (await _channel.invokeListMethod<String>('folders',{'share':share,'path':path})) ?? [];
  static Future<void> mkdir(String share,String path) async { await _channel.invokeMethod<bool>('mkdir',{'share':share,'path':path}); }
  static Future<void> setFolder(String kind,String share,String path) async { await _channel.invokeMethod<bool>('setFolder',{'kind':kind,'share':share,'path':path}); }
  static Future<void> test() async { await _channel.invokeMethod<bool>('test'); }
  static Future<List<String>> list() async => (await _channel.invokeListMethod<String>('list')) ?? [];
  static Future<List<String>> backupsNewestFirst() async => (await _channel.invokeListMethod<String>('backupListNewest')) ?? [];
  static Future<void> deleteBackup(String name) async { await _channel.invokeMethod<bool>('deleteBackup',{'name':name}); }
  static Future<bool> exists(String name) async => await _channel.invokeMethod<bool>('exists',{'name':name}) ?? false;
  static Future<Uint8List> read(String name) async => (await _channel.invokeMethod<Uint8List>('read',{'name':name}))!;
  static Future<void> write(String name,Uint8List bytes,{required bool overwrite}) async {
    await _channel.invokeMethod<bool>('write',{'name':name,'data':bytes,'overwrite':overwrite});
  }
}
