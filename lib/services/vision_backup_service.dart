import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'base_shared_preferences_service.dart';
import 'settings_service.dart';
import 'sensitive_prefs.dart';
import 'vision_smb.dart';
import 'vision_football_api.dart';

/// Both settings entry points use the same format, storage and restore path.
class VisionBackupService {
  static const fileName = 'PlezyVision_full_backup.json';
  static const publicDirectory = '/sdcard/Download/PlezyVision';
  static const _channel = MethodChannel('plezy/vision_backup');
  static const _smb = MethodChannel('plezy/vision_smb');
  static const _format = 'PlezyVision-full';
  static const _rounds = 210000;
  static const maxBytes = 10 * 1024 * 1024;

  static bool _validValue(Object? v) => v is String || v is bool || v is int ||
      v is double || v is List && v.every((e) => e is String);

  // Back up known settings rather than the entire credential-bearing store.
  // Never export/replace Plex identities, server registry, Plex tokens, or the vault key
  // or migration flags. The IPTV/Remote preferences are intentionally included.
  static final Set<String> _generalKeys = {
    for (final pref in SettingsService.portablePrefs) pref.key,
    ...SettingsService.legacyBoolPrefs.keys,
    SettingsService.crashReporting.key,
    SettingsService.showHeroFormatBadges.key,
    SettingsService.showAllMyMoviesDiscover.key,
    SettingsService.showAllMySeriesDiscover.key,
    SettingsService.discoverMoviesSort.key,
    SettingsService.discoverSeriesSort.key,
    SettingsService.mpvConfigText.key,
    SettingsService.mpvPresets.key,
    SettingsService.customShaderPresets.key,
    SettingsService.selectedExternalPlayer.key,
    SettingsService.customExternalPlayers.key,
    SettingsService.rememberedBrightnessLevel.key,
    SettingsService.refusedVideoCodecs.key,
    SettingsService.audioOutputDevice.key,
    SettingsService.watchPartyRelayUrl.key,
    SettingsService.customDownloadPath.key,
    SettingsService.customDownloadPathType.key,
    'hidden_libraries','library_filters','library_order','selected_library_key',
  };
  static final _libraryKey = RegExp(r'^(?:user_.+_)?(?:hidden_libraries|library_filters|library_order|selected_library_key|library_(?:filters|sort|grouping|tab)_.+)$');

  static bool isBackupPreference(String key) =>
      !isSensitivePrefKey(key) &&
      key != 'vision_iptv_backup_path' &&
      key != 'vision_remote_restore_enabled' &&
      key != 'vision_restore_epg_refresh_pending' &&
      (key.startsWith('vision_') || _generalKeys.contains(key) || _libraryKey.hasMatch(key));

  static bool _portableKey(String key) => isBackupPreference(key);

  // The VOD catalogue cache and fetched detail rows are derived data, not
  // configuration. They are rebuilt from the IPTV provider when needed, so
  // exclude them from backups and filter them out of older backups on import.
  // Keep the broader preference allowlist intact for real user configuration.
  static bool isBackupPayloadPreference(String key) =>
      _portableKey(key) &&
      !key.startsWith('vision_iptv_vod_cache_') &&
      !key.startsWith('vision_iptv_vod_details_');

  static Map<String, dynamic> _legacyValues(SharedPreferences prefs) => {
    for (final k in prefs.getKeys())
      if (isBackupPayloadPreference(k) && _validValue(prefs.get(k))) k: prefs.get(k),
  };
  static Map<String, dynamic> _cacheValues(SharedPreferencesWithCache prefs) => {
    for (final k in prefs.keys)
      if (isBackupPayloadPreference(k) && _validValue(prefs.get(k))) k: prefs.get(k),
  };

  static Map<String,dynamic> _map(Object? raw) {
    if (raw is! Map || raw.keys.any((k) => k is! String)) {
      throw const FormatException('Copia de seguridad no válida');
    }
    return Map<String,dynamic>.from(raw);
  }

  static Map<String,dynamic> _prefsMap(Object? raw) {
    final map = _map(raw);
    if (map.entries.any((e) => !_validValue(e.value) || !_portableKey(e.key))) {
      throw const FormatException('Preferencias no válidas');
    }
    return map;
  }

  static Future<SecretKey> _key(String password, List<int> salt) =>
      Pbkdf2(macAlgorithm: Hmac.sha256(), iterations: _rounds, bits: 256)
          .deriveKey(secretKey: SecretKey(utf8.encode(password)), nonce: salt);

  static Future<Uint8List> create() async {
    final legacy = await SharedPreferences.getInstance();
    await legacy.reload();
    final cache = await BaseSharedPreferencesService.sharedCache();
    await cache.reloadCache();
    final smb = Platform.isAndroid ? _map(await _smb.invokeMethod<Map>('backupConfig')) : <String,dynamic>{};
    final native = Platform.isAndroid ? _map(await _channel.invokeMethod<Map>('nativeExport')) : <String,dynamic>{};
    // The full backup is a user-managed portable file: football keys are
    // intentionally included as values so a passwordless restore can re-seal
    // them with the destination installation's CredentialVault.
    final payload = {
      'format': _format, 'version': 3,
      'createdAt': DateTime.now().toUtc().toIso8601String(),
      'legacy': _legacyValues(legacy),
      'preferences': _cacheValues(cache),
      'smb': smb,
      'native': native,
      // API keys are exported as portable values, never with the source
      // installation's CredentialVault key/ciphertext.
      'footballCredentials': {
        'apiFootball': await VisionFootballApi.readKey(),
        'footballData': await VisionFootballApi.readDataKey(),
      },
    };
    final bytes = Uint8List.fromList(utf8.encode(jsonEncode(payload)));
    if (bytes.length > maxBytes) throw const FormatException('La copia supera 10 MB');
    return bytes;
  }

  static Map<String,dynamic> envelope(Uint8List bytes) {
    if (bytes.isEmpty || bytes.length > maxBytes) throw const FormatException('Tamaño de copia no válido');
    final root = _map(jsonDecode(utf8.decode(bytes)));
    if (root['format'] == _format && (root['version'] == 2 || root['version'] == 3)) return root;
    if (root['version'] == 1 && root['settings'] is Map) return root;
    throw const FormatException('Formato de copia no compatible');
  }

  static bool isLegacy(Map<String,dynamic> root) => root['version'] == 1;
  static bool needsPassword(Map<String,dynamic> root) => root['version'] == 2;

  static Future<Map<String,dynamic>> decode(Map<String,dynamic> root, String password) async {
    if (isLegacy(root)) {
      final values = _map(root['settings'])..remove('vision_iptv_backup_path');
      if (values.isEmpty || values.entries.any((e) => !e.key.startsWith('vision_iptv_') || !_validValue(e.value))) {
        throw const FormatException('Copia IPTV antigua no válida');
      }
      // Old IPTV backups may also contain the rebuildable VOD details cache.
      // Keep user data, but do not import thousands of derived metadata rows.
      values.removeWhere((key, value) => !isBackupPayloadPreference(key));
      return {'version':1, 'legacy':values};
    }
    if (root['version'] == 3) {
      _validate(root);
      // Sanitize backups created before derived VOD metadata was excluded.
      // The cache remains on-device; it is simply not portable backup data.
      final safe = Map<String, dynamic>.from(root);
      safe['legacy'] = _prefsMap(root['legacy'])
        ..removeWhere((key, value) => !isBackupPayloadPreference(key));
      safe['preferences'] = _prefsMap(root['preferences'])
        ..removeWhere((key, value) => !isBackupPayloadPreference(key));
      return safe;
    }
    try {
      final salt = base64Decode(root['salt'] as String);
      if (salt.length != 16) throw const FormatException('Sal inválida');
      final box = SecretBox(base64Decode(root['data'] as String),
          nonce: base64Decode(root['nonce'] as String), mac: Mac(base64Decode(root['mac'] as String)));
      final bytes = await AesGcm.with256bits().decrypt(box, secretKey:await _key(password,salt));
      final payload = _map(jsonDecode(utf8.decode(bytes)));
      if (payload['version'] != 2) throw const FormatException('Versión no válida');
      // Previously encrypted backups can still be imported, but never import
      // their identity rows or credential vault into the current installation.
      final safe = <String,dynamic>{
        'version':3,
        'legacy':_map(payload['legacy'])..removeWhere((k,v)=>!isBackupPayloadPreference(k)),
        'preferences':_map(payload['preferences'])..removeWhere((k,v)=>!isBackupPayloadPreference(k)),
        'smb':payload['smb'], 'native':payload['native'],
      };
      _validate(safe);
      return safe;
    } catch (_) {
      throw const FormatException('Contraseña incorrecta o copia dañada');
    }
  }

  static void _validate(Map<String,dynamic> data) {
    if (data['version'] != 3) throw const FormatException('Versión no válida');
    _prefsMap(data['legacy']);
    _prefsMap(data['preferences']);
    final smb = _map(data['smb']);
    if (smb.values.any((v) => v is! String)) throw const FormatException('SMB no válido');
    _map(data['native']);
    final football = data['footballCredentials'];
    if (football != null) {
      final credentials = _map(football);
      if (credentials.keys.any((key) => !{'apiFootball','footballData'}.contains(key)) ||
          credentials.values.any((value) => value is! String)) {
        throw const FormatException('Credenciales de fútbol no válidas');
      }
    }
  }

  static Future<File> _pendingFile() async => File('${(await getApplicationSupportDirectory()).path}/vision_restore_pending.json');
  static Future<File> _statusFile() async => File('${(await getApplicationSupportDirectory()).path}/vision_restore_status.txt');
  static Future<String?> lastRestoreStatus() async {
    final file = await _statusFile();
    if (!await file.exists()) return null;
    return file.readAsString();
  }

  static Future<bool> activeRecording() async =>
      Platform.isAndroid && await _channel.invokeMethod<bool>('activeRecording') == true;

  static Future<void> stageAndClose(Map<String,dynamic> data) async {
    if (await activeRecording()) throw const FormatException('Detén las grabaciones activas antes de restaurar');
    final file = await _pendingFile();
    await file.parent.create(recursive:true);
    final tmp = File('${file.path}.tmp');
    await tmp.writeAsString(jsonEncode(data),flush:true);
    await tmp.rename(file.path);
    try {
      await _channel.invokeMethod<bool>('closeForRestore');
    } catch (_) {
      await file.delete();
      rethrow;
    }
  }

  static Future<void> _writeLegacy(SharedPreferences prefs, String key, dynamic value) async {
    final bool ok;
    if (value is String) { ok=await prefs.setString(key,value); }
    else if (value is bool) { ok=await prefs.setBool(key,value); }
    else if (value is int) { ok=await prefs.setInt(key,value); }
    else if (value is double) { ok=await prefs.setDouble(key,value); }
    else { ok=await prefs.setStringList(key,(value as List).cast<String>()); }
    if (!ok) throw StateError('No se pudo guardar una preferencia');
  }

  static Future<void> _replaceLegacy(SharedPreferences prefs, Map<String,dynamic> values, {bool iptvOnly=false}) async {
    for (final key in prefs.getKeys().toList()) {
      if ((iptvOnly ? key.startsWith('vision_iptv_') && isBackupPayloadPreference(key) : isBackupPayloadPreference(key)) && !values.containsKey(key)) {
        if (!await prefs.remove(key)) throw StateError('No se pudo sustituir una preferencia');
      }
    }
    for (final e in values.entries) { await _writeLegacy(prefs,e.key,e.value); }
  }

  static Future<void> _replaceCache(SharedPreferencesWithCache prefs, Map<String,dynamic> values) async {
    for (final key in prefs.keys.toList()) {
      if (isBackupPayloadPreference(key) && !values.containsKey(key)) await prefs.remove(key);
    }
    for (final e in values.entries) {
      final v=e.value;
      if (v is String) { await prefs.setString(e.key,v); }
      else if (v is bool) { await prefs.setBool(e.key,v); }
      else if (v is int) { await prefs.setInt(e.key,v); }
      else if (v is double) { await prefs.setDouble(e.key,v); }
      else { await prefs.setStringList(e.key,(v as List).cast<String>()); }
    }
  }

  /// Applied once on a cold Android start, before any provider reads settings.
  /// Pending plaintext exists only in private app storage and is deleted.
  static Future<void> applyPending() async {
    File? file;
    try {
      file=await _pendingFile();
      if (!await file.exists()) return;
      final data=_map(jsonDecode(await file.readAsString()));
      if (await activeRecording()) throw const FormatException('Hay grabaciones activas');
      final legacy=await SharedPreferences.getInstance();
      await legacy.reload();
      final previousLegacy=_legacyValues(legacy);
      if (data['version']==1) {
        final values=_prefsMap(data['legacy']);
        if (values.keys.any((k)=>!k.startsWith('vision_iptv_'))) throw const FormatException('Copia IPTV no válida');
        try { await _replaceLegacy(legacy,values,iptvOnly:true); }
        catch (_) { await _replaceLegacy(legacy,previousLegacy); rethrow; }
      } else {
        _validate(data);
        final cache=await BaseSharedPreferencesService.sharedCache();
        await cache.reloadCache();
        final previousCache=_cacheValues(cache);
        final previousSmb=_map(await _smb.invokeMethod<Map>('backupConfig'));
        final previousNative=_map(await _channel.invokeMethod<Map>('nativeExport'));
        final previousFootballKey=await VisionFootballApi.readKey();
        final previousFootballDataKey=await VisionFootballApi.readDataKey();
        try {
          await _replaceLegacy(legacy,_prefsMap(data['legacy']));
          await _replaceCache(cache,_prefsMap(data['preferences']));
          await _smb.invokeMethod<bool>('restoreBackupConfig',_map(data['smb']));
          final native=_map(data['native']);
          await _channel.invokeMethod<bool>('nativeRestore',native);
          final football=_map(data['footballCredentials'] ?? const <String,dynamic>{});
          await VisionFootballApi.saveKey(football['apiFootball'] as String? ?? '');
          await VisionFootballApi.saveDataKey(football['footballData'] as String? ?? '');
          await legacy.setBool('vision_remote_restore_enabled',native['remoteEnabled']==true);
        } catch (_) {
          await VisionFootballApi.saveKey(previousFootballKey);
          await VisionFootballApi.saveDataKey(previousFootballDataKey);
          await _replaceLegacy(legacy,previousLegacy);
          await _replaceCache(cache,previousCache);
          await _smb.invokeMethod<bool>('restoreBackupConfig',previousSmb);
          await _channel.invokeMethod<bool>('nativeRestore',previousNative);
          await legacy.setBool('vision_remote_restore_enabled',previousNative['remoteEnabled']==true);
          rethrow;
        }
      }
      if (data['version'] != 1) {
        // Consumed by VisionIptvScreen only after the restored playlist
        // catalogue is ready, so EPG refresh cannot race startup providers.
        await legacy.setBool('vision_restore_epg_refresh_pending', true);
      }
      await (await _statusFile()).writeAsString('Configuración restaurada correctamente.');
    } catch (_) {
      try { await (await _statusFile()).writeAsString('No se pudo completar la restauración. Revisa la copia y vuelve a intentarlo.'); } catch (_) {}
    } finally {
      if (file!=null) { try { if (await file.exists()) await file.delete(); } catch (_) {} }
    }
  }

  static Future<bool> requestPublicPermission() async =>
      !Platform.isAndroid || await _channel.invokeMethod<bool>('publicPermission') == true;

  /// Human-readable local time, with a suffix if two saves share a second.
  static String backupName(DateTime date,{int sequence=0}) {
    final local=date.toLocal();
    String two(int v)=>v.toString().padLeft(2,'0');
    final stamp='${local.year}-${two(local.month)}-${two(local.day)}_${two(local.hour)}-${two(local.minute)}-${two(local.second)}';
    final suffix=sequence==0?'':'_${sequence.toString().padLeft(3,'0')}';
    return 'PlezyVision_backup_$stamp$suffix.json';
  }

  static Future<File> publicFile([String name=fileName]) async {
    if (Platform.isAndroid) return File('$publicDirectory/$name');
    final dir=await getDownloadsDirectory();
    if (dir==null) throw const FileSystemException('No hay carpeta Descargas');
    return File('${dir.path}/PlezyVision/$name');
  }

  static Future<List<File>> localBackups() async {
    final target=await publicFile();
    final files=<File>[];
    try {
      if (await target.parent.exists()) {
        await for (final entry in target.parent.list()) {
          if (entry is File && entry.path.toLowerCase().endsWith('.json')) files.add(entry);
        }
      }
    } catch (_) {}
    // Legacy private copies may be imported while the old installation still exists.
    final external=Platform.isAndroid?await getExternalStorageDirectory():null;
    final docs=await getApplicationDocumentsDirectory();
    final prefs=await SharedPreferences.getInstance();
    final saved=prefs.getString('vision_iptv_backup_path');
    for (final candidate in [
      if (saved!=null) File(saved),
      if (external!=null) File('${external.path}/IPTV_backup.json'),
      File('${docs.path}/IPTV_backup.json'),
    ]) {
      if (await candidate.exists() && !files.any((f)=>f.path==candidate.path)) files.add(candidate);
    }
    final times=<String,int>{};
    for(final file in files){
      try{times[file.path]=(await file.lastModified()).millisecondsSinceEpoch;}catch(_){times[file.path]=0;}
    }
    files.sort((a,b){final byDate=(times[b.path]??0).compareTo(times[a.path]??0);return byDate!=0?byDate:b.path.compareTo(a.path);});
    return files;
  }

  static Future<Uint8List> readLocal(File file) async {
    if (await file.length()>maxBytes) throw const FormatException('La copia supera 10 MB');
    return file.readAsBytes();
  }

  static Future<File> nextLocalFile(DateTime date) async {
    for(var i=0;i<1000;i++){
      final file=await publicFile(backupName(date,sequence:i));
      if(!await file.exists())return file;
    }
    throw const FileSystemException('No se pudo asignar un nombre único');
  }

  static Future<void> writeLocal(File file, Uint8List bytes) async {
    await file.parent.create(recursive:true);
    final temp=File('${file.path}.${Random.secure().nextInt(0x7fffffff)}.tmp');
    var reserved=false,done=false;
    try {
      await temp.create(exclusive:true);
      await temp.writeAsBytes(bytes,flush:true);
      // Reserve the destination exclusively; never replace an existing backup.
      await file.create(exclusive:true);
      reserved=true;
      await temp.rename(file.path);
      done=true;
    } finally {
      if (await temp.exists()) await temp.delete();
      if(reserved&&!done&&await file.exists())await file.delete();
    }
  }

  static Future<void> deleteLocal(String path) async {
    final file=File(path);
    envelope(await readLocal(file)); // Never delete an unrelated JSON file.
    await file.delete();
  }

  static Future<List<String>> networkBackups()=>VisionSmb.backupsNewestFirst();
  static Future<Uint8List> readNetwork(String name)=>VisionSmb.read(name);

  static Future<String> nextNetworkName(DateTime date) async {
    final names=(await networkBackups()).map((n)=>n.toLowerCase()).toSet();
    for(var i=0;i<1000;i++){
      final name=backupName(date,sequence:i);
      if(!names.contains(name.toLowerCase()))return name;
    }
    throw const FormatException('No se pudo asignar un nombre único');
  }
  static Future<void> writeNetwork(String name,Uint8List bytes)=>
      VisionSmb.write(name,bytes,overwrite:false);
  static Future<void> deleteNetwork(String name) async {
    envelope(await readNetwork(name));
    await VisionSmb.deleteBackup(name);
  }
}
