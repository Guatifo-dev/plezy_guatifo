import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:plezy/services/vision_backup_service.dart';

void main() {
  test('backup names include local date, time and a unique collision suffix', () {
    final time=DateTime(2026,12,10,14,25,32);
    expect(VisionBackupService.backupName(time),'PlezyVision_backup_2026-12-10_14-25-32.json');
    expect(VisionBackupService.backupName(time,sequence:1),'PlezyVision_backup_2026-12-10_14-25-32_001.json');
    expect(VisionBackupService.backupName(time.add(const Duration(seconds:1))).compareTo(VisionBackupService.backupName(time)),greaterThan(0));
  });

  test('backup includes settings but never account identity or credentials', () {
    for (final key in [
      'theme_mode','vision_iptv_theme','vision_rec_max_total','vision_remote_secret',
      'show_all_my_movies_discover','discover_series_sort','plex_trailer_preview',
      'user_abc_library_order','mpv_config_text',
    ]) {
      expect(VisionBackupService.isBackupPreference(key),isTrue,reason:key);
    }
    for (final key in [
      'plex_token','credential_vault_key_v1','servers_list','client_identifier',
      'current_user_uuid','active_app_profile_id','profile_migration_v1_done',
      'server_endpoint_123','plex_home_users_123','trakt_session',
      'user_abc_seerr_session','vision_remote_restore_enabled',
    ]) {
      expect(VisionBackupService.isBackupPreference(key),isFalse,reason:key);
    }
  });

  test('backup omits rebuildable VOD caches and details but keeps selected groups', () {
    expect(VisionBackupService.isBackupPayloadPreference('vision_iptv_vod_cache_playlist1'),isFalse);
    expect(VisionBackupService.isBackupPayloadPreference('vision_iptv_vod_details_xtream%3Aplaylist%3A123'),isFalse);
    expect(VisionBackupService.isBackupPayloadPreference('vision_iptv_vod_group_selection'),isTrue);
    expect(VisionBackupService.isBackupPayloadPreference('vision_iptv_vod_progress_v1'),isTrue);
  });

  test('version 3 backups discard old VOD detail rows when decoded', () async {
    final root=<String,dynamic>{
      'format':'PlezyVision-full','version':3,
      'legacy':{
        'vision_iptv_vod_details_xtream%3Aplaylist%3A123':'{"plot":"cached synopsis"}',
        'vision_iptv_vod_progress_v1':'progress',
        'vision_iptv_vod_group_selection':'groups',
      },
      'preferences':{
        'vision_iptv_vod_details_xtream%3Aplaylist%3A456':'{"plot":"cached synopsis"}',
        'vision_iptv_vod_group_selection':'groups',
      },
      'smb':{},'native':{},
    };
    final decoded=await VisionBackupService.decode(root,'');
    expect(decoded['legacy'],{
      'vision_iptv_vod_progress_v1':'progress',
      'vision_iptv_vod_group_selection':'groups',
    });
    expect(decoded['preferences'],{'vision_iptv_vod_group_selection':'groups'});
  });

  test('legacy IPTV backups discard rebuildable VOD details', () async {
    final old={'version':1,'settings':{
      'vision_iptv_vod_details_xtream%3Aplaylist%3A123':'{"plot":"cached synopsis"}',
      'vision_iptv_favorites':'favorites',
    }};
    final decoded=await VisionBackupService.decode(old,'');
    expect(decoded['legacy'],{'vision_iptv_favorites':'favorites'});
  });

  test('new and old IPTV backup formats do not require a password', () async {
    final plain=<String,dynamic>{
      'format':'PlezyVision-full','version':3,
      'legacy':{'vision_iptv_theme':'test'},'preferences':{},
      'smb':{},'native':{},
    };
    final root=VisionBackupService.envelope(Uint8List.fromList(utf8.encode(jsonEncode(plain))));
    expect(VisionBackupService.needsPassword(root),isFalse);
    expect(await VisionBackupService.decode(root,''),plain);
    final old={'version':1,'settings':{'vision_iptv_theme':'test'}};
    expect(VisionBackupService.needsPassword(old),isFalse);
    expect((await VisionBackupService.decode(old,''))['version'],1);
    expect(VisionBackupService.needsPassword({'version':2}),isTrue);
  });

  test('accepts portable football API credentials without exporting the vault key', () async {
    final backup=<String,dynamic>{
      'format':'PlezyVision-full','version':3,
      'legacy':{},'preferences':{},'smb':{},'native':{},
      'footballCredentials':{
        'apiFootball':'api-football-test-key',
        'footballData':'football-data-test-key',
      },
    };
    final root=VisionBackupService.envelope(Uint8List.fromList(utf8.encode(jsonEncode(backup))));
    expect(await VisionBackupService.decode(root,''),backup);
    expect(VisionBackupService.isBackupPreference('credential_vault_key_v1'),isFalse);
  });

  test('rejects malformed football credentials in a plain backup', () async {
    final root=<String,dynamic>{
      'format':'PlezyVision-full','version':3,
      'legacy':{},'preferences':{},'smb':{},'native':{},
      'footballCredentials':{'apiFootball':42},
    };
    await expectLater(VisionBackupService.decode(root,''),throwsFormatException);
  });

  test('rejects credentials injected into a plain backup', () async {
    final root=<String,dynamic>{
      'format':'PlezyVision-full','version':3,
      'legacy':{},'preferences':{'plex_token':'not allowed'},
      'smb':{},'native':{},
    };
    await expectLater(VisionBackupService.decode(root,''),throwsFormatException);
  });
}
