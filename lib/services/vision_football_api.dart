import 'dart:convert';
import 'dart:io';
import 'package:http/http.dart' as http;
import 'package:flutter/foundation.dart' show debugPrint;
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'credential_vault.dart';

/// Personal API credential, outside the portable IPTV preference backup.
class VisionFootballApi {
  static const enabledPref = 'vision_iptv_football_scores_enabled';
  static int? remaining, limit;
  static bool _busy = false;
  static const testPref='vision_iptv_football_test_mode';
  static const interval=Duration(seconds:60);
  static List<VisionFootballFixture> _live=const [],_recent=const [];
  static DateTime? _lastAttempt,_recentAttempt,_quotaDay;
  static Future<List<VisionFootballFixture>>? _pending;
  static int _generation=0;
  static String _day(DateTime d)=>d.toUtc().toIso8601String().substring(0,10);
  static Future<({bool enabled,bool test})> settings()async{
    final p=await SharedPreferences.getInstance();
    return (enabled:p.getBool(enabledPref)??false,test:p.getBool(testPref)??false);
  }

  static Future<bool> _budget(bool Function() active)async{
    if(!active())return false;
    final now=DateTime.now();
    if(remaining==null||_quotaDay==null||_day(_quotaDay!)!=_day(now)){
      final data=await _get('/status',{},active:active);
      final account=data['response'];
      final requests=account is Map?account['requests']:null;
      if(requests is Map){
        final current=_number(requests['current']),max=_number(requests['limit_day']);
        if(max!=null){limit=max;if(current!=null)remaining=(max-current).clamp(0,max).toInt();}
      }
    }
    return active()&&remaining!=null&&remaining!>0;
  }

  static Future<List<VisionFootballFixture>> liveFixtures(bool Function() active)async{
    if(!active())return const [];
    if(_pending!=null)return _pending!;
    if(_lastAttempt!=null&&DateTime.now().difference(_lastAttempt!)<interval)return _live;
    if(_busy)return _live;
    final generation=_generation;
    final task=_fetchLive(()=>active()&&generation==_generation,generation);
    _pending=task;
    try{return await task;}finally{if(identical(_pending,task))_pending=null;}
  }
  static Future<List<VisionFootballFixture>> _fetchLive(bool Function() active,int generation)async{
    _lastAttempt=DateTime.now();
    try{
      if(!await _budget(active)){if(generation==_generation)_live=const [];return const [];}
      final data=await _get('/fixtures',{'live':'all'},active:active);
      if(generation!=_generation)return const [];
      final rows=data['response'];
      if(rows is! List)throw const VisionFootballError('Respuesta de partidos no reconocida.');
      final fixtures=<VisionFootballFixture>[];
      for(final row in rows.whereType<Map>()){
        final f=VisionFootballFixture.parse(row);
        if(f!=null&&f.live)fixtures.add(f);
      }
      fixtures.sort((a,b)=>a.id.compareTo(b.id));
      return _live=fixtures;
    }catch(_){if(generation==_generation)_live=const [];return const [];}
  }

  // Test only: one bounded query for yesterday's completed games if no live
  // match is available. Never use these results in normal EPG matching.
  static Future<VisionFootballFixture?> recentExample(bool Function() active)async{
    if(!active())return null;
    if(_recentAttempt!=null&&DateTime.now().difference(_recentAttempt!)<const Duration(minutes:10))return _recent.isEmpty?null:_recent.first;
    if(_busy||_pending!=null)return null;
    _recentAttempt=DateTime.now();
    final generation=_generation;
    bool valid()=>active()&&generation==_generation;
    _busy=true;
    try{
      if(!await _budget(valid))return null;
      final date=_day(DateTime.now().subtract(const Duration(days:1)));
      final data=await _get('/fixtures',{'date':date,'status':'FT-AET-PEN'},active:valid);
      if(generation!=_generation)return null;
      final rows=data['response'];
      if(rows is! List)return null;
      final fixtures=<VisionFootballFixture>[];
      for(final row in rows.whereType<Map>()){
        final f=VisionFootballFixture.parse(row);
        if(f!=null&&f.finished)fixtures.add(f);
      }
      fixtures.sort((a,b)=>b.kickoff.compareTo(a.kickoff));
      _recent=fixtures;
      return fixtures.isEmpty?null:fixtures.first;
    }catch(_){return null;}finally{_busy=false;}
  }

  static Future<File> _keyFile() async =>
      File('${(await getApplicationSupportDirectory()).path}/vision_football_key.enc');

  static Future<String> readKey() async {
    final file = await _keyFile();
    if (!await file.exists()) return '';
    return await CredentialVault.reveal(await file.readAsString()) ?? '';
  }

  static Future<void> saveKey(String value) async {
    final file = await _keyFile();
    final key = value.trim();
    if (key.isEmpty) {
      if (await file.exists()) await file.delete();
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool(enabledPref, false);
      await prefs.setBool(testPref, false);
    } else {
      if (!RegExp(r'^[A-Za-z0-9_-]{10,128}$').hasMatch(key)) {
        throw const FormatException('Formato de clave no válido');
      }
      final temp = File('${file.path}.tmp');
      await temp.writeAsString(await CredentialVault.protect(key), flush: true);
      await temp.rename(file.path);
    }
    _generation++;
    _live=const [];_recent=const [];
    _lastAttempt=null;_recentAttempt=null;_quotaDay=null;
    remaining = null;
    limit = null;
  }

  static int? _number(Object? v) => v is num ? v.toInt() : int.tryParse(v?.toString() ?? '');
  static String get quota => remaining == null || limit == null
      ? 'Sin comprobar'
      : '$remaining / $limit disponibles';

  static Future<Map<String,dynamic>> _get(String path, Map<String,String> query,{bool Function()? active}) async {
    final generation=_generation;
    final key = await readKey();
    if (key.isEmpty) throw const VisionFootballError('Introduce primero tu clave API.');
    if(generation!=_generation||active?.call()==false)throw const VisionFootballError('Consulta cancelada.');
    final client = http.Client();
    try {
      final request = http.Request('GET', Uri.https('v3.football.api-sports.io', path, query))
        ..followRedirects = false
        ..headers['x-apisports-key'] = key;
      final streamed = await client.send(request).timeout(const Duration(seconds: 15));
      final response = await http.Response.fromStream(streamed).timeout(const Duration(seconds: 15));
      if(generation!=_generation)throw const VisionFootballError('Consulta cancelada.');
      _quotaDay=DateTime.now();
      final reported=_number(response.headers['x-ratelimit-requests-remaining']);
      remaining=reported??(path=='/status'||remaining==null?remaining:(remaining!-1).clamp(0,remaining!).toInt());
      limit = _number(response.headers['x-ratelimit-requests-limit']) ?? limit;
      if (response.statusCode == 401 || response.statusCode == 403) {
        throw const VisionFootballError('Clave no válida o acceso no autorizado.');
      }
      if (response.statusCode == 429) {remaining=0;throw const VisionFootballError('Límite de consultas alcanzado. Inténtalo más tarde.');}
      if (response.statusCode != 200) throw VisionFootballError('Respuesta HTTP ${response.statusCode}.');
      final data = jsonDecode(response.body);
      if (data is! Map<String,dynamic>) throw const VisionFootballError('Respuesta de API no reconocida.');
      final errors = data['errors'];
      if ((errors is Map && errors.isNotEmpty) || (errors is List && errors.isNotEmpty)) {
        final fields = errors is Map ? errors.keys.join(' ').toLowerCase() : '';
        if (fields.contains('requests') || fields.contains('rate')) {
          remaining=0;throw const VisionFootballError('Cuota o frecuencia de consultas agotada.');
        }
        if (fields.contains('token') || fields.contains('key')) throw const VisionFootballError('Clave no válida.');
        if (fields.contains('plan') || fields.contains('season')) throw const VisionFootballError('Datos no disponibles para tu plan.');
        throw const VisionFootballError('La API rechazó la consulta. Revisa tu cuenta.');
      }
      return data;
    } on VisionFootballError {
      rethrow;
    } catch (_) {
      // Never show raw HTTP exceptions, response bodies, or headers.
      throw const VisionFootballError('No se pudo contactar con API-Football. Revisa la conexión.');
    } finally {
      client.close();
    }
  }

  static Future<String> diagnose({bool live = false}) async {
    if (_busy) return 'Ya hay una comprobación en curso.';
    _busy = true;
    try {
      if (live) {
        if (remaining == 0 && _quotaDay!=null && _day(_quotaDay!)==_day(DateTime.now())) return 'Cuota diaria agotada. Comprueba el estado de la cuenta.';
        final data = await _get('/fixtures', {'live':'all'});
        final raw = data['response'];
        if (raw is! List) throw const VisionFootballError('Respuesta de partidos no reconocida.');
        final lines = <String>[];
        for (final item in raw.take(5).whereType<Map>()) {
          final teams = item['teams'], goals = item['goals'], fixture = item['fixture'];
          if (teams is! Map || goals is! Map || fixture is! Map) continue;
          final home = teams['home'], away = teams['away'], status = fixture['status'];
          if (home is! Map || away is! Map) continue;
          final minute = status is Map ? status['elapsed'] : null;
          if(home['logo']!=null&&home['logo']==away['logo'])debugPrint('[VisionFootball] Duplicated crest URL: teams ${home['id']} / ${away['id']}');
          lines.add('${home['name']} ${goals['home'] ?? '–'} - ${goals['away'] ?? '–'} ${away['name']}${minute == null ? '' : ' · $minute min'}');
        }
        return 'Partidos devueltos en directo: ${raw.length}\nCuota: $quota${lines.isEmpty ? '' : '\n\n${lines.join('\n')}'}';
      }
      final data = await _get('/status', {});
      final status = data['response'];
      if (status is! Map || status['requests'] is! Map) throw const VisionFootballError('Respuesta de estado no reconocida.');
      final requests = status['requests'] as Map;
      final subscription = status['subscription'];
      final current = _number(requests['current']);
      limit = _number(requests['limit_day']) ?? limit;
      final max = limit;
      if (current != null && max != null) remaining = (max-current).clamp(0,max).toInt();
      final plan = subscription is Map ? subscription['plan'] : null;
      final active = subscription is Map ? subscription['active'] : null;
      return 'Conexión correcta\nPlan: ${plan ?? 'No indicado'}${active == false ? ' (inactivo)' : ''}\nCuota diaria: $quota';
    } on VisionFootballError catch(e) {
      return e.message;
    } catch (_) {
      return 'No se pudo completar la comprobación.';
    } finally {
      _busy = false;
    }
  }
}

class VisionFootballError implements Exception {
  const VisionFootballError(this.message);
  final String message;
}


class VisionFootballFixture {
  const VisionFootballFixture({required this.id,required this.home,required this.away,required this.homeLogo,required this.awayLogo,required this.kickoff,required this.homeGoals,required this.awayGoals,required this.status,this.minute,this.extra,required this.homeId,required this.awayId,required this.league});
  final int id,homeGoals,awayGoals;
  final int? homeId,awayId;
  final int? minute,extra;
  final String home,away,homeLogo,awayLogo,status,league;
  String get stateLabel=>switch(status){'1H'=>'Primera parte','2H'=>'Segunda parte','HT'=>'Descanso','ET'=>'Prórroga','BT'=>'Descanso prórroga','P'=>'Penaltis','SUSP'||'INT'=>'Interrumpido','FT'=>'Finalizado','AET'=>'Finalizado · Prórroga','PEN'=>'Finalizado · Penaltis',_=>'En directo'};
  final DateTime kickoff;
  bool get live=>const {'1H','HT','2H','ET','BT','P','LIVE','SUSP','INT'}.contains(status);
  bool get finished=>const {'FT','AET','PEN'}.contains(status);
  String get clock {
    if(finished)return 'Finalizado';
    if(status=='HT')return 'Descanso';
    if(status=='BT')return 'Descanso prórroga';
    if(status=='P')return 'Penaltis';
    if(status=='SUSP'||status=='INT')return 'Interrumpido';
    if(minute==null)return 'En directo';
    return extra!=null&&extra!>0?"$minute+$extra′":"$minute′";
  }
  static VisionFootballFixture? parse(Map row){
    final f=row['fixture'],t=row['teams'],g=row['goals'];
    if(f is! Map||t is! Map||g is! Map)return null;
    final h=t['home'],a=t['away'],st=f['status'];
    if(h is! Map||a is! Map||st is! Map)return null;
    final id=VisionFootballApi._number(f['id']),stamp=VisionFootballApi._number(f['timestamp']);
    final hg=VisionFootballApi._number(g['home']),ag=VisionFootballApi._number(g['away']);
    final status=st['short']?.toString()??'';
    if(id==null||stamp==null||hg==null||ag==null)return null;
    final home=h['name']?.toString()??'',away=a['name']?.toString()??'';
    if(home.isEmpty||away.isEmpty)return null;
    final homeId=VisionFootballApi._number(h['id']),awayId=VisionFootballApi._number(a['id']);
    if(homeId!=null&&homeId==awayId)return null;
    final homeRaw=h['logo']?.toString()??'',awayRaw=a['logo']?.toString()??'';
    final duplicate=homeRaw.isNotEmpty&&homeRaw==awayRaw;
    String logo(String provided,int? teamId){
      if(teamId!=null&&teamId>0&&(duplicate||provided.isEmpty))return 'https://media.api-sports.io/football/teams/$teamId.png';
      if(duplicate)return '';
      return provided;
    }
    final competition=row['league'];
    final league=competition is Map?competition['name']?.toString()??'':'';
    if(duplicate)debugPrint('[VisionFootball] Fixture $id: API returned same crest URL for teams $homeId / $awayId; resolving by team ID');
    return VisionFootballFixture(id:id,home:home,away:away,homeLogo:logo(homeRaw,homeId),awayLogo:logo(awayRaw,awayId),homeId:homeId,awayId:awayId,league:league,kickoff:DateTime.fromMillisecondsSinceEpoch(stamp*1000,isUtc:true),homeGoals:hg,awayGoals:ag,status:status,minute:VisionFootballApi._number(st['elapsed']),extra:VisionFootballApi._number(st['extra']));
  }
  static String normalize(String text){
    var value=text.toLowerCase();
    const accents={'á':'a','à':'a','ä':'a','â':'a','é':'e','è':'e','ë':'e','ê':'e','í':'i','ì':'i','ï':'i','î':'i','ó':'o','ò':'o','ö':'o','ô':'o','ú':'u','ù':'u','ü':'u','û':'u','ñ':'n','ç':'c','ß':'ss'};
    accents.forEach((a,b)=>value=value.replaceAll(a,b));
    return value.replaceAll(RegExp(r'[^a-z0-9]+'),' ').trim();
  }
  static Iterable<String> _names(String name)sync*{
    final n=normalize(name);
    if(n.isEmpty)return;
    yield n;
    final simplified=n.replaceFirst(RegExp(r'^(fc|cf|cd|ud|sd|sc|ac|rc|rcd|afc|ssc|as) '),'').replaceFirst(RegExp(r' (fc|cf|cd|ud|sd|sc|ac|afc)$'),'');
    if(simplified.length>=4&&simplified!=n)yield simplified;
    const aliases={
      'atletico madrid':['atletico de madrid','at madrid'],
      'athletic club':['athletic bilbao','athletic de bilbao','athletic'],
      'athletic bilbao':['athletic club','athletic de bilbao','athletic'],
      'bayern munchen':['bayern munich','bayern de munich'],
      'bayern munich':['bayern munchen','bayern de munich'],
      'inter':['inter de milan','inter milan','internazionale'],
      'inter milan':['inter de milan','internazionale'],
      'ac milan':['milan'],
      'paris saint germain':['psg','paris sg'],
      'manchester united':['man united','man utd'],
      'manchester city':['man city'],
      'borussia dortmund':['dortmund'],
      'real betis':['betis'],
      'celta vigo':['celta de vigo','celta'],
      'espanyol':['espanol','rcd espanyol'],
      'deportivo la coruna':['deportivo de la coruna','deportivo'],
      'sporting gijon':['sporting de gijon','sporting'],
    };
    yield* aliases[n]??aliases[simplified]??const <String>[];
  }
  static VisionFootballFixture? match(List<VisionFootballFixture> fixtures,String title,DateTime start,DateTime stop){
    final text=' ${normalize(title)} ';
    final matches=<VisionFootballFixture>[];
    for(final f in fixtures){
      if(!f.live||f.kickoff.isBefore(start.subtract(const Duration(minutes:40)))||
         f.kickoff.isAfter(start.add(const Duration(minutes:75)))||!f.kickoff.isBefore(stop))continue;
      bool both=false;
      for(final h in _names(f.home)){
        for(final a in _names(f.away)){
          if(h==a)continue;
          final hi=text.indexOf(' $h '),ai=text.indexOf(' $a ');
          if(hi>=0&&ai>=0&&(hi+h.length<ai||ai+a.length<hi)){both=true;break;}
        }
        if(both)break;
      }
      if(both&&!matches.any((m)=>m.id==f.id))matches.add(f);
    }
    return matches.length==1?matches.single:null;
  }
}
