import 'dart:convert';
import 'dart:async';
import 'dart:io';
import 'package:http/http.dart' as http;
import 'package:flutter/foundation.dart' show debugPrint;
import 'package:flutter/material.dart' show Color;
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'credential_vault.dart';
import 'vision_hypermotion_calendar.dart';

/// Personal API credential, outside the portable IPTV preference backup.
class VisionFootballApi {
  static const enabledPref = 'vision_iptv_football_scores_enabled';
  static int? remaining, limit;
  static bool _busy = false;
  static const testPref='vision_iptv_football_test_mode';
  static const interval=Duration(seconds:60);
  static const favoritesPref='vision_iptv_football_leagues';
  static const lastLeaguePref='vision_iptv_football_last_league';
  static const leagues=<int,String>{140:'LaLiga EA Sports',141:'LaLiga Hypermotion',2:'Champions League',39:'Premier League',78:'Bundesliga',135:'Serie A',61:'Ligue 1',40:'Championship',88:'Eredivisie',94:'Primeira Liga',71:'Brasileirão',1:'Mundial',4:'Eurocopa'};
  static const dataCodes=<int,String>{140:'PD',2:'CL',39:'PL',78:'BL1',135:'SA',61:'FL1',40:'ELC',88:'DED',94:'PPL',71:'BSA',1:'WC',4:'EC'};
  static const espnPref='vision_iptv_football_espn_enabled';
  static const espnCodes=<int,String>{140:'esp.1',141:'esp.2',2:'uefa.champions',39:'eng.1',78:'ger.1',135:'ita.1',61:'fra.1',40:'eng.2',88:'ned.1',94:'por.1',71:'bra.1',1:'fifa.world',4:'uefa.euro',307:'ksa.1',3:'uefa.europa',143:'esp.copa_del_rey'};
  static Future<bool> espnEnabled()async=>(await SharedPreferences.getInstance()).getBool(espnPref)??true;
  static Future<void> setEspnEnabled(bool value)async{
    await (await SharedPreferences.getInstance()).setBool(espnPref,value);
    _espnGeneration++;_espnBoards.clear();_espnPending.clear();_espnRetryAfter=null;_espnLastError='';
    _dataRoundCache.removeWhere((_,r)=>isEspnRound(r));_dataSeasonCache.removeWhere((_,r)=>r.any(isEspnRound));_hyperKnown.clear();_espnCalendarDates.clear();
  }
  static int _espnGeneration=0;
  static DateTime? _espnRetryAfter;
  static String _espnLastError='';
  static String _espnDiagnostic='Todavía no se ha consultado ESPN.';
  static const translateDescriptionsPref='vision_football_translate_descriptions';
  static Future<bool> translateDescriptions()async=>(await SharedPreferences.getInstance()).getBool(translateDescriptionsPref)??true;
  static String get espnDiagnostic=>[_espnDiagnostic,..._espnHistory].join('\n');
  static final _espnBoards=<String,({DateTime at,List<({VisionFootballFixture fixture,int? week})> games})>{};
  static final _espnPending=<String,Future<List<({VisionFootballFixture fixture,int? week})>>>{};
  static Map _espnMap(Object? value)=>value is Map?value:const {};
  static List<Map> _espnList(Object? value)=>value is List?value.whereType<Map>().toList():const [];
  static String _espnText(Object? value)=>value?.toString()??'';
  static String _espnDate(DateTime value)=>_day(value).replaceAll('-','');
  static int? espnLeagueForCompetition(String competition){
    final n=VisionFootballFixture.normalize(competition);
    if(n.contains('hypermotion')||n.contains('segunda division')||n.contains('segunda de espana')||n.contains('laliga 2'))return 141;
    if(n.contains('ea sports')||n=='laliga'||n=='la liga'||n.contains('primera division'))return 140;
    if(n.contains('champions'))return 2;
    if(n.contains('europa league'))return 3;
    if(n.contains('premier league'))return 39;
    if(n.contains('championship'))return 40;
    if(n.contains('bundesliga'))return 78;
    if(n.contains('serie a'))return 135;
    if(n.contains('ligue 1'))return 61;
    if(n.contains('eredivisie'))return 88;
    if(n.contains('primeira liga')||n.contains('liga portugal'))return 94;
    if(n.contains('brasileirao'))return 71;
    if(n.contains('saudi')||n.contains('arabia'))return 307;
    if(n.contains('copa del rey'))return 143;
    if(n.contains('mundial'))return 1;
    if(n.contains('eurocopa'))return 4;
    return null;
  }
  static Future<Map<String,dynamic>> _espnGet(int league,String resource,Map<String,String> query,bool Function() active)async{
    final code=espnCodes[league],generation=_espnGeneration;
    if(code==null||!await espnEnabled())throw const VisionFootballError('Proveedor alternativo no disponible.');
    if(!active()||generation!=_espnGeneration)throw const VisionFootballError('Consulta cancelada.');
    if(_espnRetryAfter?.isAfter(DateTime.now())==true)throw const VisionFootballError('Proveedor alternativo temporalmente no disponible.');
    final uri=Uri.https('site.api.espn.com','/apis/site/v2/sports/soccer/$code/$resource',query);
    _espnDiagnostic='ESPN ${uri.path}?${uri.query}';
    final client=http.Client();
    try{
      final request=http.Request('GET',uri)..followRedirects=false;
      final streamed=await client.send(request).timeout(const Duration(seconds:15));
      final response=await http.Response.fromStream(streamed).timeout(const Duration(seconds:15));
      if(!active()||generation!=_espnGeneration)throw const VisionFootballError('Consulta cancelada.');
      _espnDiagnostic+=' · HTTP ${response.statusCode}';
      if(response.statusCode==429||response.statusCode==403){_espnRetryAfter=DateTime.now().add(const Duration(minutes:10));throw VisionFootballError('Proveedor alternativo: HTTP ${response.statusCode}.');}
      if(response.statusCode!=200)throw VisionFootballError('Proveedor alternativo: HTTP ${response.statusCode}.');
      final data=jsonDecode(response.body);
      if(data is! Map<String,dynamic>)throw const VisionFootballError('Respuesta alternativa no reconocida.');
      _espnLastError='';
      return data;
    }on VisionFootballError catch(e){_espnLastError=e.message;_espnDiagnostic+=' · ${e.message}';rethrow;}
    catch(_){_espnLastError='No se pudo contactar con el proveedor alternativo.';_espnDiagnostic+=' · $_espnLastError';throw VisionFootballError(_espnLastError);}
    finally{client.close();}
  }

  /// Parse a scoreboard event or summary header. Provider IDs never cross
  /// namespaces. Scheduled zero scores are not results.
  static VisionFootballFixture? parseEspnFixture(Map event,int league,{DateTime? observedAt}){
    final competitions=_espnList(event['competitions']);
    if(competitions.isEmpty)return null;
    final comp=competitions.first;
    final teams=_espnList(comp['competitors']);
    final h=teams.where((v)=>v['homeAway']=='home').firstOrNull,a=teams.where((v)=>v['homeAway']=='away').firstOrNull;
    final id=_number(event['id']??comp['id']),kickoff=DateTime.tryParse(_espnText(event['date']??comp['date']));
    if(h==null||a==null||id==null||kickoff==null)return null;
    final ht=_espnMap(h['team']),at=_espnMap(a['team']);
    String name(Map team)=>_espnText(team['displayName']??team['name']??team['shortDisplayName']);
    String logo(Map team)=>_espnText(team['logo']??_espnList(team['logos']).firstOrNull?['href']);
    if(name(ht).isEmpty||name(at).isEmpty)return null;
    final status=_espnMap(comp['status']??event['status']),type=_espnMap(status['type']);
    final code=_espnText(type['name']),state=_espnText(type['state']),description=_espnText(type['description']).toLowerCase();
    final phase=switch(code){
      'STATUS_HALFTIME'=>'HT','STATUS_FIRST_HALF'=>'1H','STATUS_SECOND_HALF'=>'2H','STATUS_EXTRA_TIME'=>'ET',
      'STATUS_FINAL'||'STATUS_FULL_TIME'=>'FT','STATUS_FINAL_PEN'||'STATUS_FINAL_PENALTIES'=>'PEN','STATUS_FINAL_AET'=>'AET',
      'STATUS_POSTPONED'=>'PST','STATUS_CANCELED'||'STATUS_CANCELLED'=>'CANC','STATUS_SUSPENDED'=>'SUSP',
      _=>state=='post'&&type['completed']==true?'FT':state=='in'?(description.contains('half time')?'HT':'LIVE'):'NS'
    };
    final clock=_espnText(status['displayClock']??type['shortDetail']);
    final m=RegExp(r'^(\d+)(?:\+(\d+))?').firstMatch(clock);
    int? score(Map team){final v=team['score'];return _number(v is Map?v['value']??v['displayValue']:v);}
    final scored=!const {'NS','PST','CANC','TBD'}.contains(phase);
    return VisionFootballFixture(id:id,home:name(ht),away:name(at),homeShort:_espnText(ht['shortDisplayName']??ht['abbreviation']),awayShort:_espnText(at['shortDisplayName']??at['abbreviation']),homeLogo:logo(ht),awayLogo:logo(at),kickoff:kickoff,
      homeGoals:scored?score(h):null,awayGoals:scored?score(a):null,status:phase,minute:state=='in'?_number(m?.group(1)):null,extra:state=='in'?_number(m?.group(2)):null,
      homeId:_number(ht['id']??h['id']),awayId:_number(at['id']??a['id']),league:leagues[league]??espnCodes[league]??'',leagueId:league,updatedAt:observedAt??DateTime.now(),provider:'ESPN');
  }
  static Future<List<({VisionFootballFixture fixture,int? week})>> _espnBoard(int league,String dates,bool Function() active,{Duration freshness=interval,int limit=100})async{
    if(!active()||!await espnEnabled())return const [];
    final key='$league:$dates:$limit',now=DateTime.now();
    final cache=_espnBoards[key];
    if(cache!=null&&now.difference(cache.at)<freshness)return cache.games;
    final pending=_espnPending[key];if(pending!=null)return pending;
    final generation=_espnGeneration;
    bool valid()=>active()&&generation==_espnGeneration;
    final task=()async{
      final data=await _espnGet(league,'scoreboard',{'dates':dates,'limit':'$limit'},valid);
      for(final meta in _espnList(data['leagues'])){final values=meta['calendar'];if(meta['calendarIsWhitelist']==true&&values is List){final days=<String>{};for(final value in values){final parsed=DateTime.tryParse(value.toString());if(parsed!=null)days.add(_day(parsed).replaceAll('-',''));}if(days.isNotEmpty)_espnCalendarDates[league]=days;}}
      final rows=data['events'];if(rows is! List)throw const VisionFootballError('Calendario alternativo no reconocido.');
      final games=<({VisionFootballFixture fixture,int? week})>[];
      for(final row in rows.whereType<Map>()){
        final f=parseEspnFixture(row,league);if(f==null)continue;
        final week=_number(_espnMap(row['week'])['number']??row['matchday']);
        games.add((fixture:f,week:week));
      }
      if(!valid())throw const VisionFootballError('Consulta cancelada.');
      _espnDiagnostic+=' · ${games.length} partidos válidos';
      _espnBoards[key]=(at:DateTime.now(),games:games);
      if(_espnBoards.length>35){final keys=_espnBoards.keys.toList()..sort((a,b)=>_espnBoards[b]!.at.compareTo(_espnBoards[a]!.at));for(final k in keys.skip(35)){_espnBoards.remove(k);}}
      if(league==141)await _learnHyperClubs(games.map((v)=>v.fixture));
      await _rememberFinalResults(games.map((v)=>v.fixture));
      return games;
    }();
    _espnPending[key]=task;
    try{return await task;}finally{if(identical(_espnPending[key],task))_espnPending.remove(key);}
  }
  /// The opt-in goal overlay uses only the shared ESPN scoreboard cache.
  /// Unlike espnDay, propagate errors so an unsuccessful read never resets a baseline.
  static Future<List<VisionFootballFixture>> goalAlertFixtures(int league,DateTime day,bool Function() active)async{
    return (await _espnBoard(league,_espnDate(day),active,freshness:const Duration(seconds:30))).map((v)=>v.fixture).toList();
  }
  static Future<List<VisionFootballFixture>> espnDay(int league,DateTime day,bool Function() active)async{
    try{return (await _espnBoard(league,_espnDate(day),active)).map((v)=>v.fixture).toList();}
    catch(_){return const [];}
  }
  static Future<void> refreshEspnMissing(VisionFootballRound round,bool Function() active)async{
    if(!active()||!await espnEnabled()||!espnCodes.containsKey(round.league)||isEspnRound(round))return;
    final now=DateTime.now();
    final missing=mergeLive(round).where((f)=>!f.finished&&now.difference(f.kickoff).inMinutes>=0&&now.difference(f.kickoff).inHours<24&&(!f.hasScore||f.provider!='API-Football'));
    final dates=<String,DateTime>{for(final f in missing)_day(f.kickoff):f.kickoff};
    for(final day in dates.values.take(2)){if(!active())return;await espnDay(round.league,day,active);}
  }
  // ESPN accepts individual dates, but range queries can return HTTP 400.
  // Use explicit calendar blocks and retain historical completed days.
  static final _espnDayComplete=<String,DateTime>{};
  static final _espnDayCounts=<String,int>{};
  static final _espnHistory=<String>[];
  static final _espnCalendarDates=<int,Set<String>>{};
  static Future<void>? _espnDayLoad;
  static Future<void> _espnDayWrite=Future<void>.value();
  static Future<File> _espnDayFile()async=>File('${(await getApplicationSupportDirectory()).path}/vision_football_espn_days_v1.json');
  static String _espnDayKey(int league,DateTime date)=>'$league:${_calendarDate(date)}';
  static String _calendarDate(DateTime date)=>'${date.year.toString().padLeft(4,'0')}${date.month.toString().padLeft(2,'0')}${date.day.toString().padLeft(2,'0')}';
  static DateTime espnBlockStart(DateTime date){
    final local=date.toLocal(),day=DateTime(local.year,local.month,local.day);
    final offset=switch(day.weekday){DateTime.friday=>0,DateTime.saturday=>1,DateTime.sunday=>2,DateTime.monday=>3,DateTime.tuesday=>0,DateTime.wednesday=>1,_=>2};
    return DateTime(day.year,day.month,day.day-offset);
  }
  static DateTime espnAdjacentBlock(DateTime date,int delta){
    final start=espnBlockStart(date);
    return DateTime(start.year,start.month,start.day+(delta>0?(start.weekday==DateTime.friday?4:3):-(start.weekday==DateTime.friday?3:4)));
  }
  static String _espnBlockLabel(DateTime day)=>'${day.day.toString().padLeft(2,'0')}/${day.month.toString().padLeft(2,'0')}/${day.year}';
  static DateTime? _espnRoundStart(VisionFootballRound round){
    final parts=round.round.split('/');
    if(parts.length!=3)return null;
    final d=int.tryParse(parts[0]),m=int.tryParse(parts[1]),y=int.tryParse(parts[2]);
    if(d==null||m==null||y==null)return null;
    return DateTime(y,m,d);
  }
  static bool isEspnRound(VisionFootballRound round)=>_officialHyper(round)||_espnRoundStart(round)!=null;
  static bool canLoadEspnRound(VisionFootballRound round,int delta){
    if(_officialHyper(round)){final n=VisionHypermotionCalendar.number(round.round)!+delta;return n>=1&&n<=42;}
    final start=_espnRoundStart(round);
    if(start==null||!espnCodes.containsKey(round.league))return false;
    final next=espnAdjacentBlock(start,delta),season=currentEuropeanSeason;
    return !next.isBefore(DateTime(season,7,1))&&!next.isAfter(DateTime(season+1,6,30));
  }
  static Future<void> _loadEspnDays()=>_espnDayLoad??=()async{
    try{
      final file=await _espnDayFile();if(!await file.exists())return;
      final rows=jsonDecode(await file.readAsString());if(rows is! Map)return;
      final cutoff=DateTime.now().subtract(const Duration(days:400));
      for(final entry in rows.entries){final row=entry.value;if(row is! Map)continue;final at=DateTime.tryParse(row['at']?.toString()??''),count=_number(row['count']);if(at!=null&&at.isAfter(cutoff)&&count!=null){_espnDayComplete[entry.key.toString()]=at;_espnDayCounts[entry.key.toString()]=count;}}
    }catch(_){}
  }();
  static Future<void> _saveEspnDays()async{
    _espnDayComplete.removeWhere((_,at)=>at.isBefore(DateTime.now().subtract(const Duration(days:400))));
    if(_espnDayComplete.length>600){final keys=_espnDayComplete.keys.toList()..sort((a,b)=>_espnDayComplete[b]!.compareTo(_espnDayComplete[a]!));for(final k in keys.skip(600)){_espnDayComplete.remove(k);}}
    _espnDayCounts.removeWhere((k,_)=>!_espnDayComplete.containsKey(k));
    _espnDayWrite=_espnDayWrite.then((_)async{
      try{final file=await _espnDayFile(),temp=File('${file.path}.tmp');await temp.writeAsString(jsonEncode(_espnDayComplete.map((k,v)=>MapEntry(k,{'at':v.toIso8601String(),'count':_espnDayCounts[k]}))),flush:true);await temp.rename(file.path);}catch(_){}
    });
    await _espnDayWrite;
  }
  static void _logEspnDay(String line){_espnHistory.insert(0,line);if(_espnHistory.length>24)_espnHistory.removeLast();}
  static Future<List<VisionFootballFixture>> _espnCalendarDay(int league,DateTime day,bool Function() active)async{
    await _loadEspnDays();await loadFinalResults();
    final key=_espnDayKey(league,day),date=_calendarDate(day);
    final old=_finalResults.values.where((f)=>f.provider=='ESPN'&&f.leagueId==league&&_calendarDate(f.kickoff.toLocal())==date).toList();
    // Only completed days at least 48 hours old can be reused indefinitely.
    // Empty past days are cached as well, so weekday gaps cost no requests.
    if(_espnDayComplete.containsKey(key)&&old.length==_espnDayCounts[key]){
      _logEspnDay('$date · caché histórica · ${old.length} partidos');return old;
    }
    try{
      final rows=await _espnBoard(league,date,active);
      if(!active())throw const VisionFootballError('Consulta cancelada.');
      final fixtures=rows.map((r)=>r.fixture).where((f)=>_calendarDate(f.kickoff.toLocal())==date).toList();
      final merged=<int,VisionFootballFixture>{for(final f in old)f.id:f,for(final f in fixtures)f.id:preferScore(old.where((v)=>v.id==f.id).firstOrNull,f)??f};
      final result=merged.values.toList();
      _logEspnDay('$date · ${rows.length} recibidos · ${result.length} en fecha · ${result.where((f)=>f.finished).length} finalizados');
      if(DateTime.now().difference(DateTime(day.year,day.month,day.day+1))>=const Duration(hours:48)&&result.every((f)=>f.finished&&f.hasScore)){
        _espnDayComplete[key]=DateTime.now();_espnDayCounts[key]=result.length;await _saveEspnDays();
      }
      return result;
    }on VisionFootballError catch(e){
      _logEspnDay('$date · ${e.message} · ${old.length} conservados');
      if(!active())rethrow;
      if(old.isNotEmpty)return old;
      rethrow;
    }
  }
  static Future<VisionFootballRound> _loadEspnBlock(int league,DateTime start,bool Function() active)async{
    if(!await espnEnabled())throw const VisionFootballError('Competición no disponible. Activa ESPN en Ajustes IPTV.');
    final length=start.weekday==DateTime.friday?4:3;
    final label=_espnBlockLabel(start),season=currentEuropeanSeason;
    final games=<int,VisionFootballFixture>{};
    final prior=_dataSeasonCache[league]?.where((r)=>r.round==label&&r.season==season).firstOrNull;
    if(prior!=null){for(final f in prior.games){games[f.id]=f;}}
    var failures=0;
    for(var i=0;i<length;i++){
      if(!active())throw const VisionFootballError('Consulta cancelada.');
      final date=DateTime(start.year,start.month,start.day+i);
      try{for(final f in await _espnCalendarDay(league,date,active)){games[f.id]=preferScore(games[f.id],f)??f;}}
      on VisionFootballError{if(!active())rethrow;failures++;}
      if(_espnRetryAfter?.isAfter(DateTime.now())==true)break;
    }
    if(!active())throw const VisionFootballError('Consulta cancelada.');
    if(games.isEmpty&&failures>0)throw const VisionFootballError('No se pudo recuperar el calendario de estas fechas.');
    final sorted=games.values.toList()..sort((a,b)=>a.kickoff.compareTo(b.kickoff));
    final round=VisionFootballRound(league,label,season,List.unmodifiable(sorted),DateTime.now());
    final rounds=(_dataSeasonCache[league]??const <VisionFootballRound>[]).where((r)=>r.round!=label||r.season!=season).toList()..add(round);
    rounds.sort((a,b)=>(_espnRoundStart(a)??DateTime(1970)).compareTo(_espnRoundStart(b)??DateTime(1970)));
    if(rounds.length>70)rounds.removeAt(0);
    _dataSeasonCache[league]=rounds;
    _logEspnDay('$label · ${sorted.length} partidos · $failures días con error');
    return round;
  }
  static Future<VisionFootballRound> loadEspnAdjacent(VisionFootballRound round,int delta,bool Function() active)async{
    if(!canLoadEspnRound(round,delta))return round;
    if(_officialHyper(round))return _officialHyperRound(VisionHypermotionCalendar.number(round.round)!+delta,active);
    var start=espnAdjacentBlock(_espnRoundStart(round)!,delta);
    // Skip empty midweek blocks, not actual matchdays. Limit each key action
    // to three blocks; users can continue navigating from an empty block.
    VisionFootballRound? result;
    for(var i=0;i<3;i++){
      if(!active())throw const VisionFootballError('Consulta cancelada.');
      result=await _loadEspnBlock(round.league,start,active);
      if(result.games.isNotEmpty||!canLoadEspnRound(result,delta))return result;
      start=espnAdjacentBlock(start,delta);
    }
    return result!;
  }
  static Future<VisionFootballRound> refreshEspnRound(VisionFootballRound round,bool Function() active)async{
    if(_officialHyper(round)){final data=await _officialHyperRound(VisionHypermotionCalendar.number(round.round)!,active);if(_dataRoundCache[141]?.round==round.round)_dataRoundCache[141]=data;return data;}
    final start=_espnRoundStart(round);
    if(start==null)return currentRound(round.league,active);
    final data=await _loadEspnBlock(round.league,start,active);
    if(_dataRoundCache[round.league]?.round==round.round)_dataRoundCache[round.league]=data;
    return data;
  }
  static bool _officialHyper(VisionFootballRound round)=>round.league==141&&round.season==VisionHypermotionCalendar.season&&VisionHypermotionCalendar.number(round.round)!=null;
  static const _hyperAliases=<List<String>>[
    ['albacete balompie','albacete','albacete bp'],['ud almeria','almeria'],['fc andorra','andorra'],['burgos cf','burgos'],['cadiz cf','cadiz'],['cd castellon','castellon'],['rc celta fortuna','celta fortuna','celta vigo b','celta b','celta de vigo b'],['ad ceuta fc','ceuta','ad ceuta'],['cordoba cf','cordoba'],['sd eibar','eibar'],['cd eldense','eldense'],['girona fc','girona'],['granada cf','granada'],['cd leganes','leganes'],['ud las palmas','las palmas'],['rcd mallorca','mallorca','real mallorca'],['real oviedo','oviedo'],['real sociedad b','real sociedad de futbol b','real sociedad ii','sociedad b'],['ce sabadell fc','ce sabadell','cd sabadell','cd sabadell fc','sabadell fc','sabadell'],['real sporting de gijon','sporting gijon','sporting de gijon','real sporting','sporting'],['cd tenerife','tenerife'],['real valladolid cf','real valladolid','valladolid']
  ];
  // One bounded, persistent registry for the 22 official clubs. Never
  // associate an ID by position in a fixture or by guessing a crest URL.
  static final _hyperClubs=<int,({int? id,String logo})>{};
  static Future<void>? _hyperClubLoad;
  static Future<void> _hyperClubWrite=Future<void>.value();
  static Future<File> _hyperClubFile()async=>File('${(await getApplicationSupportDirectory()).path}/vision_football_hyper_clubs_v1.json');
  static String _safeHyperLogo(String url){
    final uri=Uri.tryParse(url);
    if(uri==null||uri.host.isEmpty||!const {'http','https'}.contains(uri.scheme)||!const {'a.espncdn.com','a1.espncdn.com','a2.espncdn.com','a3.espncdn.com','a4.espncdn.com','a5.espncdn.com','a6.espncdn.com','a7.espncdn.com','a8.espncdn.com','a9.espncdn.com','espncdn.com'}.contains(uri.host.toLowerCase()))return '';
    return uri.replace(scheme:'https').toString();
  }
  static Future<void> _loadHyperClubs()=>_hyperClubLoad??=()async{
    try{
      final file=await _hyperClubFile();if(!await file.exists())return;
      final data=jsonDecode(await file.readAsString());if(data is! Map||data['season']!=VisionHypermotionCalendar.season||data['clubs'] is! Map)return;
      final clubs=data['clubs'] as Map;
      final ids=<int>{};
      for(final entry in clubs.entries){
        final key=int.tryParse(entry.key.toString()),row=entry.value;
        if(key==null||key<0||key>=_hyperAliases.length||row is! Map)continue;
        final id=_number(row['id']),logo=_safeHyperLogo(_espnText(row['logo']));
        if(id!=null&&(id<=0||!ids.add(id)))continue;
        _hyperClubs[key]=(id:id,logo:logo);
      }
    }catch(_){}
  }();
  static Future<void> _saveHyperClubs()async{
    _hyperClubWrite=_hyperClubWrite.then((_)async{
      try{
        final file=await _hyperClubFile(),temp=File('${file.path}.tmp');await file.parent.create(recursive:true);
        await temp.writeAsString(jsonEncode({'season':VisionHypermotionCalendar.season,'clubs':_hyperClubs.map((k,v)=>MapEntry(k.toString(),{'id':v.id,'logo':v.logo}))}),flush:true);await temp.rename(file.path);
      }catch(_){}
    });
    await _hyperClubWrite;
  }
  static int? _hyperTeam(String full,String short,{int? espnId}){
    final a=VisionFootballFixture.normalize(full),b=VisionFootballFixture.normalize(short);
    final hits=<int>[for(var i=0;i<_hyperAliases.length;i++)if(_hyperAliases[i].contains(a)||_hyperAliases[i].contains(b))i];
    final ids=espnId==null?const <int>[]:_hyperClubs.entries.where((e)=>e.value.id==espnId).map((e)=>e.key).toList();
    // Reject a conflict rather than silently attaching the wrong club.
    if(hits.length>1||ids.length>1||hits.length==1&&ids.length==1&&hits.single!=ids.single)return null;
    return hits.firstOrNull??ids.firstOrNull;
  }
  static int? _hyperSide(VisionFootballFixture f,bool home)=>_hyperTeam(home?f.home:f.away,home?f.homeShort:f.awayShort,espnId:f.provider=='ESPN'?(home?f.homeId:f.awayId):null);
  static Future<void> _learnHyperClubs(Iterable<VisionFootballFixture> fixtures)async{
    await _loadHyperClubs();
    var changed=false;
    for(final f in fixtures){
      if(f.provider!='ESPN'||f.leagueId!=141||f.kickoff.isBefore(DateTime(VisionHypermotionCalendar.season,7,1))||!f.kickoff.isBefore(DateTime(VisionHypermotionCalendar.season+1,7,1)))continue;
      for(final home in [true,false]){
        final index=_hyperSide(f,home),id=home?f.homeId:f.awayId;
        if(index==null||id!=null&&id<=0)continue;
        final old=_hyperClubs[index],logo=_safeHyperLogo(home?f.homeLogo:f.awayLogo);
        if(id!=null&&((old?.id!=null&&old!.id!=id)||_hyperClubs.entries.any((e)=>e.key!=index&&e.value.id==id)))continue;
        final next=(id:id??old?.id,logo:logo.isNotEmpty?logo:old?.logo??'');
        if(next.id!=old?.id||next.logo!=old?.logo){_hyperClubs[index]=next;changed=true;}
      }
    }
    if(changed)await _saveHyperClubs();
  }
  static VisionFootballFixture _withHyperCrests(VisionFootballFixture f){
    if(f.leagueId!=141)return f;
    final h=_hyperSide(f,true),a=_hyperSide(f,false);
    final home=_safeHyperLogo(f.homeLogo),away=_safeHyperLogo(f.awayLogo);
    final hl=home.isNotEmpty?home:h==null?f.homeLogo:_hyperClubs[h]?.logo??f.homeLogo;
    final al=away.isNotEmpty?away:a==null?f.awayLogo:_hyperClubs[a]?.logo??f.awayLogo;
    if(hl==f.homeLogo&&al==f.awayLogo)return f;
    return VisionFootballFixture(id:f.id,home:f.home,away:f.away,homeShort:f.homeShort,awayShort:f.awayShort,homeLogo:hl,awayLogo:al,homeId:f.homeId,awayId:f.awayId,kickoff:f.kickoff,homeGoals:f.homeGoals,awayGoals:f.awayGoals,status:f.status,minute:f.minute,extra:f.extra,league:f.league,leagueId:f.leagueId,updatedAt:f.updatedAt,sourceUpdatedAt:f.sourceUpdatedAt,provider:f.provider);
  }
  static int? hyperMatchday(VisionFootballFixture f){
    if(f.leagueId!=141)return null;
    final h=_hyperSide(f,true),a=_hyperSide(f,false);
    if(h==null||a==null)return null;
    for(var i=1;i<=42;i++){if(VisionHypermotionCalendar.games(i).any((p)=>p[0]==h&&p[1]==a))return i;}
    return null;
  }
  static final _hyperKnown=<String,VisionFootballFixture>{};
  static String? _hyperPair(VisionFootballFixture f){
    final h=_hyperSide(f,true),a=_hyperSide(f,false);
    return h==null||a==null?null:'$h:$a';
  }
  static Future<VisionFootballRound> _officialHyperRound(int number,bool Function() active)async{
    if(!await espnEnabled())throw const VisionFootballError('Activa ESPN en Ajustes IPTV.');
    await loadFinalResults();
    await _loadHyperClubs();
    await _learnHyperClubs(_finalResults.values);
    final nominal=VisionHypermotionCalendar.date(number);
    final season=VisionHypermotionCalendar.season,now=DateTime.now();
    // In the regular season all official dates are Sundays. Query the
    // weekend, plus Tue–Thu when ESPN's calendar has a listed moved game.
    final first=DateTime(nominal.year,nominal.month,nominal.day-2);
    for(final f in _finalResults.values.where((f)=>f.provider=='ESPN'&&f.leagueId==141&&!f.kickoff.isBefore(DateTime(season,7,1))&&f.kickoff.isBefore(DateTime(season+1,7,1)))){
      final k=_hyperPair(f);if(k!=null)_hyperKnown[k]=preferScore(_hyperKnown[k],f)??f;
    }
    void remember(VisionFootballFixture f){
      final k=_hyperPair(f);
      if(k==null||hyperMatchday(f)==null){_logEspnDay('No asociado: ${f.home} (${f.homeShort}, ID ${f.homeId}) - ${f.away} (${f.awayShort}, ID ${f.awayId}) · ${_day(f.kickoff)}');return;}
      final old=_hyperKnown[k];
      _hyperKnown[k]=old==null||!old.hasScore&&!f.hasScore?f:preferScore(old,f)??f;
    }
    for(var i=0;i<7;i++){
      if(!active())throw const VisionFootballError('Consulta cancelada.');
      final day=DateTime(first.year,first.month,first.day+i);
      if(i>=4&&!(_espnCalendarDates[141]?.contains(_calendarDate(day))??false))continue;
      // Do not skip unconfirmed future weekend dates.
      if(day.isBefore(DateTime(now.year,now.month,now.day))&&_espnCalendarDates[141]?.isNotEmpty==true&&!_espnCalendarDates[141]!.contains(_calendarDate(day)))continue;
      try{for(final f in await _espnCalendarDay(141,day,active)){remember(f);}}on VisionFootballError{if(!active())rethrow;}
      if(_espnRetryAfter?.isAfter(DateTime.now())==true)break;
    }
    if(!active())throw const VisionFootballError('Consulta cancelada.');
    final teams=VisionHypermotionCalendar.teams,games=<VisionFootballFixture>[];
    for(final p in VisionHypermotionCalendar.games(number)){
      final known=_hyperKnown['${p[0]}:${p[1]}'];
      if(known!=null){games.add(_withHyperCrests(known));continue;}
      _logEspnDay('Sin datos Jornada $number: ${teams[p[0]]} - ${teams[p[1]]}');
      // An official pairing is not a confirmed kickoff. Never invent
      // scores, ESPN IDs or hours for a match not yet returned by ESPN.
      games.add(VisionFootballFixture(id:-(number*1000+p[0]*22+p[1]+1),home:teams[p[0]],away:teams[p[1]],homeLogo:_hyperClubs[p[0]]?.logo??'',awayLogo:_hyperClubs[p[1]]?.logo??'',homeId:null,awayId:null,kickoff:nominal,status:'TBD',homeGoals:null,awayGoals:null,league:'LaLiga Hypermotion',leagueId:141,updatedAt:now,provider:'RFEF'));
    }
    games.sort((a,b){if(a.provider=='RFEF'&&b.provider!='RFEF')return 1;if(b.provider=='RFEF'&&a.provider!='RFEF')return -1;return a.kickoff.compareTo(b.kickoff);});
    final round=VisionFootballRound(141,'Jornada $number',season,List.unmodifiable(games),now);
    _logEspnDay('Identidades de clubes ESPN verificadas: ${_hyperClubs.values.where((c)=>c.id!=null).length}/22 · Escudos: ${_hyperClubs.values.where((c)=>c.logo.isNotEmpty).length}/22');
    final all=(_dataSeasonCache[141]??const <VisionFootballRound>[]).where((r)=>r.round!=round.round||r.season!=season).toList()..add(round);
    _dataSeasonCache[141]=all;
    _logEspnDay('RFEF Jornada $number · ${games.where((f)=>f.provider!='RFEF').length}/11 asociados · ${games.where((f)=>f.provider=='RFEF').length} pendientes de datos');
    return round;
  }
  static Future<VisionFootballRound> _espnRound(int league,bool Function() active)async{
    if(!await espnEnabled())throw const VisionFootballError('Competición no disponible. Activa ESPN en Ajustes IPTV.');
    final cached=_dataRoundCache[league];
    if(league==141&&currentEuropeanSeason==VisionHypermotionCalendar.season){
      final number=VisionHypermotionCalendar.current(DateTime.now());
      if(cached!=null&&cached.round=='Jornada $number'&&DateTime.now().difference(cached.updatedAt)<interval)return cached;
      final data=await _officialHyperRound(number,active);if(active())_dataRoundCache[141]=data;return data;
    }
    if(cached!=null&&_espnRoundStart(cached)!=null&&DateTime.now().difference(cached.updatedAt)<interval)return cached;
    final today=espnBlockStart(DateTime.now());
    var data=await _loadEspnBlock(league,today,active);
    if(data.games.isEmpty&&canLoadEspnRound(data,-1))data=await loadEspnAdjacent(data,-1,active);
    if(active())_dataRoundCache[league]=data;
    return data;
  }

  /// Real on-disk sizes only; no network activity and no credential changes.
  static Future<({int resultBytes,int detailBytes,int calendarBytes,int results,int details,int days})> sportsStorage()async{
    await loadFinalResults();await _loadDetails();await _loadEspnDays();await _loadHyperClubs();
    Future<int> bytes(Future<File> source)async{try{final f=await source;return await f.exists()?await f.length():0;}catch(_){return 0;}}
    return (resultBytes:await bytes(_finalFile()),detailBytes:await bytes(_detailFile()),calendarBytes:(await bytes(_espnDayFile()))+(await bytes(_hyperClubFile())),results:_finalResults.length,details:_detailCache.values.where((d)=>d.fixture.finished&&d.hasData).length,days:_espnDayComplete.length);
  }
  static Future<void> clearSportsStorage({required bool results})async{
    if(results){
      await loadFinalResults();await _loadEspnDays();await _loadHyperClubs();
      _espnGeneration++;_espnPending.clear();_espnBoards.clear();_espnDayComplete.clear();_espnDayCounts.clear();_hyperKnown.clear();_espnCalendarDates.clear();
      _dataGeneration++;_dataRoundCache.clear();_dataSeasonCache.clear();_dataFallback=const [];_dataFallbackAttempt=null;_dataFallbackPending=null;
      _generation++;_primaryHistory.clear();_finishedCache.clear();_finishedAttempts.clear();_live=const [];_recent=const [];_lastAttempt=null;_recentAttempt=null;_lastLiveSuccess=null;
      _directFinalAttempts.clear();_dateFinalAttempts.clear();_detailDates.clear();
      _finalResults.clear();_hyperClubs.clear();
      await _finalWrite;await _espnDayWrite;await _hyperClubWrite;
      final clubs=await _hyperClubFile();if(await clubs.exists())await clubs.delete();
      final f=await _finalFile(),d=await _espnDayFile();if(await f.exists())await f.delete();if(await d.exists())await d.delete();
    }else{
      await _loadDetails();_generation++;_detailCache.clear();await _detailWrite;
      final f=await _detailFile();if(await f.exists())await f.delete();
    }
  }

  static int? dataRemaining;
  static DateTime? _dataRetryAfter;
  static int _dataGeneration=0;
  static Future<void> _dataQueue=Future<void>.value();
  static String get dataQuota=>dataRemaining==null?'10/min':'$dataRemaining disponibles/min';
  static Future<File> _dataKeyFile()async=>File('${(await getApplicationSupportDirectory()).path}/vision_football_data_key.enc');
  static Future<String> readDataKey()async{final f=await _dataKeyFile();return await f.exists()?await CredentialVault.reveal(await f.readAsString())??'':'';}
  static Future<void> saveDataKey(String value)async{
    final f=await _dataKeyFile();final key=value.trim();
    if(key.isEmpty){if(await f.exists())await f.delete();}else{
      if(!RegExp(r'^[A-Za-z0-9_-]{10,128}$').hasMatch(key))throw const FormatException('Clave no válida');
      final temp=File('${f.path}.tmp');await temp.writeAsString(await CredentialVault.protect(key),flush:true);await temp.rename(f.path);
    }
    _dataGeneration++;_directFinalAttempts.clear();_finalDiagnostic='Todavía no se han recuperado resultados pendientes.';_dataRoundCache.clear();_dataSeasonCache.clear();_dataFallback=const [];_dataFallbackAttempt=null;_dataFallbackPending=null;_fallbackDiagnostic='Sin consultas alternativas.';dataRemaining=null;_dataRetryAfter=null;
  }
  static final _dataRoundCache=<int,VisionFootballRound>{};
  static final _dataSeasonCache=<int,List<VisionFootballRound>>{};
  static VisionFootballRound? adjacentRound(VisionFootballRound round,int delta){
    final rounds=_dataSeasonCache[round.league];if(rounds==null)return null;
    if(isEspnRound(round))return null;
    final i=rounds.indexWhere((r)=>r.season==round.season&&r.round==round.round);
    final next=i+delta;return i<0||next<0||next>=rounds.length?null:rounds[next];
  }
  static VisionFootballRound? retainedRound(VisionFootballRound round)=>_dataSeasonCache[round.league]?.where((r)=>r.season==round.season&&r.round==round.round).firstOrNull;
  static Future<List<int>> favoriteLeagues()async{
    final p=await SharedPreferences.getInstance();
    final saved=p.getStringList(favoritesPref);
    if(saved==null)return leagues.keys.toList();
    final ids=saved.map(int.tryParse).whereType<int>().where(leagues.containsKey).toSet().toList();
    if(p.getBool('vision_espn_hypermotion_migrated')!=true){if(!ids.contains(141))ids.add(141);await p.setStringList(favoritesPref,ids.map((id)=>id.toString()).toList());await p.setBool('vision_espn_hypermotion_migrated',true);}
    return ids.isEmpty?[140]:ids;
  }
  static Future<void> saveFavoriteLeagues(List<int> ids)async{final p=await SharedPreferences.getInstance();await p.setStringList(favoritesPref,ids.where(leagues.containsKey).map((id)=>id.toString()).toList());}
  static Future<int> lastLeague()async{final p=await SharedPreferences.getInstance();return p.getInt(lastLeaguePref)??140;}
  static Future<void> rememberLeague(int id)async{final p=await SharedPreferences.getInstance();await p.setInt(lastLeaguePref,id);}
  static int get currentEuropeanSeason{final now=DateTime.now();return now.month>=7?now.year:now.year-1;}
  static VisionFootballRound? cachedRound(int league)=>_dataRoundCache[league];
  static Future<File> _finalFile()async=>File('${(await getApplicationSupportDirectory()).path}/vision_football_final_results_v1.json');
  static final _finalResults=<String,VisionFootballFixture>{};
  static Future<void>? _finalLoad;
  static Future<void> _finalWrite=Future<void>.value();
  static String _finalKey(VisionFootballFixture f)=>'${f.provider}:${f.id}';
  static bool _sameResult(VisionFootballFixture a,VisionFootballFixture b){
    if(a.leagueId==null||a.leagueId!=b.leagueId)return false;
    if(a.provider==b.provider&&a.id==b.id)return true;
    return a.kickoff.difference(b.kickoff).inMinutes.abs()<=20&&VisionFootballFixture.sameTeams(a,b);
  }
  static Future<void> loadFinalResults()=>_finalLoad??=_readFinalResults();
  static Future<void> _readFinalResults()async{
    try{
      final file=await _finalFile();
      if(!await file.exists())return;
      final rows=jsonDecode(await file.readAsString());
      if(rows is! List)return;
      final cutoff=DateTime.now().subtract(const Duration(days:400));
      for(final row in rows.whereType<Map>()){
        final f=VisionFootballFixture.fromFinalCache(row);
        if(f!=null&&!f.kickoff.isBefore(cutoff))_finalResults[_finalKey(f)]=f;
      }
    }catch(_){}
  }
  static Future<void> _rememberFinalResults(Iterable<VisionFootballFixture> fixtures)async{
    await loadFinalResults();
    var changed=false;
    final cutoff=DateTime.now().subtract(const Duration(days:400));
    for(final f in fixtures){
      if(!f.finished||!f.hasScore||f.leagueId==null||f.kickoff.isBefore(cutoff))continue;
      final key=_finalKey(f),old=_finalResults[key];
      if(old!=null){
        if(!identical(preferScore(old,f),f))continue;
        if(old.homeGoals==f.homeGoals&&old.awayGoals==f.awayGoals&&old.status==f.status&&old.sourceUpdatedAt==f.sourceUpdatedAt)continue;
      }
      _finalResults[key]=f;changed=true;
    }
    if(!changed)return;
    _finalResults.removeWhere((_,f)=>f.kickoff.isBefore(cutoff));
    if(_finalResults.length>6000){
      final keys=_finalResults.keys.toList()..sort((a,b)=>_finalResults[b]!.kickoff.compareTo(_finalResults[a]!.kickoff));
      for(final key in keys.skip(6000)){_finalResults.remove(key);}
    }
    _finalWrite=_finalWrite.then((_)async{
      try{
        final file=await _finalFile();
        await file.parent.create(recursive:true);
        final temp=File('${file.path}.tmp');
        await temp.writeAsString(jsonEncode(_finalResults.values.map((f)=>f.toFinalCache()).toList()),flush:true);
        await temp.rename(file.path);
      }catch(_){}
    });
    await _finalWrite;
  }
  static VisionFootballFixture _withFinalResult(VisionFootballFixture base){
    if(base.leagueId==null)return base;
    var selected=base;
    // Provider-specific IDs are never compared across providers.
    final exact=_finalResults[_finalKey(base)];
    if(exact!=null)selected=preferScore(selected,exact)??selected;
    for(final f in _finalResults.values){
      if(f.provider!=base.provider&&_sameResult(f,base))selected=preferScore(selected,f)??selected;
    }
    return selected;
  }
  static List<VisionFootballFixture> mergeLive(VisionFootballRound round)=>[for(final f in round.games) _withHyperCrests(_mergeDataMatch(f,round.league))];
  static VisionFootballFixture _mergeDataMatch(VisionFootballFixture base,int league){
    if(base.provider=='RFEF'){final key=_hyperPair(base);final known=key==null?null:_hyperKnown[key];return _withHyperCrests(known??base);}
    final remembered=_withFinalResult(base);
    if(remembered.finished&&remembered.hasScore)return remembered;
    if(DateTime.now().isBefore(base.kickoff.subtract(const Duration(minutes:10))))return base;
    bool same(VisionFootballFixture f)=>f.leagueId==league&&f.kickoff.difference(base.kickoff).inMinutes.abs()<=20&&VisionFootballFixture.sameTeams(f,base);
    final secondary={for(final f in _dataFallback.where(same))f.id:f};
    final espn={for(final f in _espnBoards.values.where((b)=>DateTime.now().difference(b.at)<interval).expand((b)=>b.games.map((g)=>g.fixture)).where(same))f.id:f};
    var alternative=secondary.length==1?preferScore(base,secondary.values.single)??base:base;
    if(espn.length==1)alternative=preferScore(alternative,espn.values.single)??alternative;
    final primary={for(final f in _primaryHistory.values.where(same))f.id:f,for(final f in _finishedCache.values.where(same))f.id:f};
    if(primary.length!=1||base.leagueId==141&&base.provider=='ESPN')return alternative;
    final cached=primary.values.single;
    final f=preferScore(cached,alternative)??alternative;
    if(f.provider!='API-Football')return f;
    return VisionFootballFixture(id:base.id,home:base.home,away:base.away,homeShort:base.homeShort,awayShort:base.awayShort,homeLogo:f.homeLogo.isNotEmpty?f.homeLogo:base.homeLogo,awayLogo:f.awayLogo.isNotEmpty?f.awayLogo:base.awayLogo,kickoff:base.kickoff,homeGoals:f.homeGoals,awayGoals:f.awayGoals,status:f.status,minute:f.minute,extra:f.extra,homeId:base.homeId,awayId:base.awayId,league:base.league,leagueId:league,updatedAt:f.updatedAt,sourceUpdatedAt:f.sourceUpdatedAt,provider:f.provider);
  }
  static Future<Map<String,dynamic>> _dataGet(String path,Map<String,String> query,bool Function() active)async{
    final generation=_dataGeneration;
    final key=await readDataKey();
    if(key.isEmpty)throw const VisionFootballError('Introduce la clave de Football-Data.org en Ajustes IPTV → Deportes → Marcadores de fútbol.');
    final previous=_dataQueue;
    final gate=Completer<void>();
    _dataQueue=gate.future;
    await previous;
    try{
      if(!active()||generation!=_dataGeneration)throw const VisionFootballError('Consulta cancelada.');
      if(_dataRetryAfter?.isAfter(DateTime.now())==true)throw const VisionFootballError('Límite de Football-Data.org. Espera un minuto.');
      final client=http.Client();
      try{
        final request=http.Request('GET',Uri.https('api.football-data.org','/v4/$path',query))..followRedirects=false..headers['X-Auth-Token']=key;
        final streamed=await client.send(request).timeout(const Duration(seconds:15));
        final response=await http.Response.fromStream(streamed).timeout(const Duration(seconds:15));
        if(generation!=_dataGeneration)throw const VisionFootballError('Consulta cancelada.');
        dataRemaining=_number(response.headers['x-requestsavailable'])??_number(response.headers['x-requests-available-minute']);
        if(response.statusCode==429){_dataRetryAfter=DateTime.now().add(Duration(seconds:(_number(response.headers['x-requestcounter-reset'])??60).clamp(1,120).toInt()));throw const VisionFootballError('Límite de Football-Data.org. Espera un minuto.');}
        if(response.statusCode==401||response.statusCode==403)throw const VisionFootballError('Clave no válida o competición no incluida en Football-Data.org.');
        if(response.statusCode!=200)throw VisionFootballError('Football-Data.org: HTTP ${response.statusCode}.');
        final data=jsonDecode(response.body);
        if(data is! Map<String,dynamic>)throw const VisionFootballError('Respuesta de Football-Data.org no reconocida.');
        return data;
      }on VisionFootballError{rethrow;}catch(_){throw const VisionFootballError('No se pudo contactar con Football-Data.org.');}finally{client.close();}
    }finally{gate.complete();}
  }
  static Future<String> diagnoseData()async{
    try{
      final data=await _dataGet('competitions',{},()=>true);
      final rows=data['competitions'];
      if(rows is! List)throw const VisionFootballError('Respuesta de competiciones no reconocida.');
      final names=rows.whereType<Map>().map((e)=>e['name']?.toString()??'').where((e)=>e.isNotEmpty).join(', ');
      return 'Conexión correcta\nFootball-Data.org · ${rows.length} competiciones\n$dataQuota\n\n$names\n\nRECUPERACIÓN DE RESULTADOS\n$_finalDiagnostic';
    }on VisionFootballError catch(e){return e.message;}catch(_){return 'No se pudo completar la comprobación.';}
  }
  static Future<VisionFootballRound> currentRound(int league,bool Function() active)async{
    await loadFinalResults();
    final code=dataCodes[league];
    if(code==null||((await readDataKey()).isEmpty&&await espnEnabled()))return _espnRound(league,active);
    final cached=_dataRoundCache[league];
    if(cached!=null&&DateTime.now().difference(cached.updatedAt)<interval)return cached;
    Map<String,dynamic> data;
    try{data=await _dataGet('competitions/$code/matches',{},active);}on VisionFootballError{if(active()&&await espnEnabled()&&espnCodes.containsKey(league))return _espnRound(league,active);rethrow;}
    if(!active())throw const VisionFootballError('Consulta cancelada.');
    final rows=data['matches'];
    if(rows is! List||rows.isEmpty)throw const VisionFootballError('No hay partidos de la temporada actual disponibles.');
    final groups=<({String stage,int? day,int season}),List<VisionFootballFixture>>{};
    for(final row in rows.whereType<Map>()){
      final f=VisionFootballFixture.parseData(row,league);
      if(f==null)continue;
      final season=row['season'];
      final year=season is Map?DateTime.tryParse(season['startDate']?.toString()??'')?.year:null;
      groups.putIfAbsent((stage:row['stage']?.toString()??'',day:_number(row['matchday']),season:year??currentEuropeanSeason),()=>[]).add(f);
    }
    if(groups.isEmpty)throw const VisionFootballError('No hay partidos válidos.');
    await _rememberFinalResults(groups.values.expand((games)=>games));
    if(!active())throw const VisionFootballError('Consulta cancelada.');
    final now=DateTime.now();
    // Use the main cluster of fixtures, rather than the provider matchday
    // counter or a single rescheduled fixture.
    final entries=<({VisionFootballRound round,DateTime first,DateTime last,int count})>[];
    for(final e in groups.entries){
      final k=e.key,games=e.value..sort((a,b)=>a.kickoff.compareTo(b.kickoff));
      final dated=games.where((f)=>!const {'PST','CANC','TBD','ABD'}.contains(f.status)).toList();
      final dates=dated.isEmpty?games:dated;
      var bestStart=0,bestEnd=0;
      for(var left=0,right=0;left<dates.length;left++){
        if(right<left)right=left;
        while(right+1<dates.length&&dates[right+1].kickoff.difference(dates[left].kickoff)<=const Duration(hours:96)){right++;}
        if(right-left>bestEnd-bestStart||
          (right-left==bestEnd-bestStart&&dates[right].kickoff.difference(dates[left].kickoff)<dates[bestEnd].kickoff.difference(dates[bestStart].kickoff))){
          bestStart=left;bestEnd=right;
        }
      }
      final stageLabel=switch(k.stage){'REGULAR_SEASON'=>'','LEAGUE_STAGE'=>'Fase liga','GROUP_STAGE'=>'Fase de grupos','ROUND_OF_16'=>'Octavos','QUARTER_FINALS'=>'Cuartos','SEMI_FINALS'=>'Semifinales','FINAL'=>'Final','PLAYOFFS'=>'Playoffs',_=>k.stage.replaceAll('_',' ')};
      final label=[if(stageLabel.isNotEmpty)stageLabel,if(k.day!=null)'Jornada ${k.day}'].join(' · ');
      final round=VisionFootballRound(league,label.isEmpty?'Fase actual':label,k.season,List.unmodifiable(games),now);
      entries.add((round:round,first:dates[bestStart].kickoff,last:dates[bestEnd].kickoff,count:bestEnd-bestStart+1));
    }
    entries.sort((a,b)=>a.first.compareTo(b.first));
    int distance(DateTime first,DateTime last){
      final end=last.add(const Duration(hours:3));
      if(now.isBefore(first))return first.difference(now).inMinutes;
      if(now.isAfter(end))return now.difference(end).inMinutes;
      return 0;
    }
    final ranked=List.of(entries)..sort((a,b){
      final ad=distance(a.first,a.last),bd=distance(b.first,b.last);
      if(ad!=bd)return ad.compareTo(bd);
      if(a.count!=b.count)return b.count.compareTo(a.count);
      return a.first.compareTo(b.first);
    });
    final result=ranked.first.round;
    if(active()){
      _dataSeasonCache[league]=entries.map((e)=>e.round).toList(growable:false);
      _dataRoundCache[league]=result;
    }
    return result;
  }
  static final _directFinalAttempts=<int,DateTime>{};
  static final _dateFinalAttempts=<String,DateTime>{};
  static String _finalDiagnostic='Todavía no se han recuperado resultados pendientes.';
  static String get finalDiagnostic=>_finalDiagnostic;
  static bool needsFinalRecovery(VisionFootballFixture f,DateTime now){
    final age=now.difference(f.kickoff);
    return age>=const Duration(minutes:150)&&age<=const Duration(days:7)&&
      !(f.finished&&f.hasScore)&&const {'NS','1H','2H','HT','LIVE','ET','BT','P','FT','AET','PEN'}.contains(f.status);
  }
  static String _describeResult(VisionFootballFixture f)=>'${f.home} - ${f.away} · ${_localTime(f.kickoff)} · ${f.status} · ${f.scoreText}';

  // Explicit results-centre activity only. First try the exact match resource,
  // then one primary request per UTC date shared across all competitions.
  // No per-match API-Football requests and no polling in the background.
  static Future<void> recoverFinals(VisionFootballRound round,bool Function() active)async{
    await loadFinalResults();
    if(!active()||isEspnRound(round))return;
    final now=DateTime.now();
    final pending=mergeLive(round).where((f)=>needsFinalRecovery(f,now)).toList()
      ..sort((a,b)=>b.kickoff.compareTo(a.kickoff));
    if(pending.isEmpty)return;
    final report=<String>['Recuperación de resultados · ${_localTime(now)} · ${leagues[round.league]??round.league} · ${round.round}'];
    final dataGeneration=_dataGeneration,primaryGeneration=_generation;
    bool valid()=>active()&&dataGeneration==_dataGeneration&&primaryGeneration==_generation;
    _directFinalAttempts.removeWhere((_,d)=>now.difference(d)>const Duration(days:1));
    _dateFinalAttempts.removeWhere((_,d)=>now.difference(d)>const Duration(days:1));
    try{
      for(final f in pending){
        final base=round.games.where((b)=>_sameResult(b,f)).firstOrNull;
        report.add('Temporada Football-Data.org: ${_describeResult(base??f)}');
      }
      var directCount=0;
      for(final f in pending){
        if(!valid())return;
        if(_withFinalResult(f).finished&&_withFinalResult(f).hasScore)continue;
        final base=round.games.where((b)=>_sameResult(b,f)&&b.provider=='Football-Data.org'&&b.id<0).firstOrNull;
        if(base==null)continue;
        final tried=_directFinalAttempts[base.id];
        if(tried!=null&&now.difference(tried)<const Duration(minutes:30)){report.add('Football-Data.org individual: caché de intento reciente · ${base.home} - ${base.away}');continue;}
        if(directCount>=3)break;
        directCount++;
        _directFinalAttempts[base.id]=DateTime.now();
        try{
          final row=await _dataGet('matches/${-base.id}',{},valid);
          if(!valid())return;
          final result=VisionFootballFixture.parseData(row,round.league);
          if(result==null){report.add('Football-Data.org individual: respuesta sin partido válido · ${base.home} - ${base.away}');continue;}
          report.add('Football-Data.org individual: ${_describeResult(result)}');
          if(result.id==base.id&&_sameResult(base,result)&&result.finished&&result.hasScore)await _rememberFinalResults([result]);
        }on VisionFootballError catch(e){report.add('Football-Data.org individual: ${base.home} - ${base.away} · ${e.message}');}
        catch(_){report.add('Football-Data.org individual: error al procesar el partido.');}
      }
      if(!valid())return;
      final unresolved=mergeLive(round).where((f)=>needsFinalRecovery(f,DateTime.now())).toList();
      final dates=unresolved.map((f)=>_day(f.kickoff)).toSet().toList()..sort((a,b)=>b.compareTo(a));
      for(final date in dates.take(2)){
        if(!valid())return;
        final targets=unresolved.where((f)=>_day(f.kickoff)==date).toList();
        if(targets.every((f)=>!needsFinalRecovery(_withFinalResult(f),DateTime.now())))continue;
        final tried=_dateFinalAttempts[date];
        if(tried!=null&&now.difference(tried)<const Duration(minutes:30)){report.add('API-Football $date: consulta reciente, no se repite.');continue;}
        if(_busy||_pending!=null){report.add('API-Football $date: otra consulta en curso.');break;}
        _busy=true;
        try{
          if(!await _budget(valid)){report.add('API-Football $date: cuota no disponible.');break;}
          if(!valid())return;
          _dateFinalAttempts[date]=DateTime.now();
          final response=await _get('/fixtures',{'date':date},active:valid);
          if(!valid())return;
          final rows=response['response'];
          if(rows is! List){report.add('API-Football $date: respuesta no reconocida.');continue;}
          final parsed=<VisionFootballFixture>[],finals=<VisionFootballFixture>[];
          for(final row in rows.whereType<Map>()){
            final f=VisionFootballFixture.parse(row,allowUnplayed:true);
            if(f==null)continue;
            parsed.add(f);
            if(f.finished&&f.hasScore)finals.add(f);
          }
          _detailDates[date]=(at:DateTime.now(),fixtures:parsed);
          await _rememberFinalResults(finals);
          report.add('API-Football $date: ${rows.length} partidos · ${finals.length} resultados finales guardables.');
          for(final target in targets){
            final matches=parsed.where((f)=>_sameResult(f,target)).toList();
            if(matches.length==1){report.add('API-Football: ${_describeResult(matches.single)}');}
            else if(matches.isEmpty){
              final near=parsed.where((f)=>f.leagueId==target.leagueId&&f.kickoff.difference(target.kickoff).inMinutes.abs()<=20).toList();
              report.add('API-Football: ${target.home} - ${target.away} · sin coincidencia única${near.isEmpty?'':' · candidatos: ${near.map(_describeResult).join(' / ')}'}');
            }else{report.add('API-Football: ${target.home} - ${target.away} · coincidencia ambigua.');}
          }
        }on VisionFootballError catch(e){report.add('API-Football $date: ${e.message}');}
        catch(_){report.add('API-Football $date: error al procesar resultados.');}
        finally{_busy=false;}
      }
      if(valid()){
        for(final f in mergeLive(round).where((f)=>pending.any((p)=>_sameResult(p,f)))){
          report.add('Resultado mostrado: ${_describeResult(f)} · ${f.provider}');
        }
      }
    }finally{if(dataGeneration==_dataGeneration&&primaryGeneration==_generation)_finalDiagnostic=report.join('\n');}
  }

  // Details are requested only by opening a match or selecting Refresh.
  static final _detailCache=<String,VisionFootballMatchDetail>{};
  static final _detailPlanRejections=<String,({DateTime at,String message})>{};
  static final _detailReports=<String>[];
  static String get detailDiagnostic=>_detailReports.isEmpty?'Todavía no se ha consultado ninguna ficha en esta sesión.':_detailReports.join('\n\n');
  static const detailPlanRetry=Duration(hours:6);
  static void _recordDetailReport(List<String> lines){
    _detailReports.insert(0,lines.join('\n'));
    if(_detailReports.length>8)_detailReports.removeLast();
  }
  static Future<Map<String,dynamic>> _detailRequest(Map<String,String> query,bool Function() active,List<String> report)async{
    final endpoint=Uri(path:'/fixtures',queryParameters:query).toString();
    final now=DateTime.now();
    _detailPlanRejections.removeWhere((_,entry)=>now.difference(entry.at)>=detailPlanRetry);
    final rejected=_detailPlanRejections[endpoint];
    if(rejected!=null){
      report.add('API-Football $endpoint · bloqueado por rechazo previo del plan (${_localTime(rejected.at)}). Sin consulta nueva.');
      throw VisionFootballError(rejected.message,planRestricted:true,diagnostic:'Rechazo guardado: $endpoint');
    }
    report.add('API-Football $endpoint · cuota antes: $quota');
    final meta=<String>[];
    try{
      if(remaining==null||_quotaDay==null||_day(_quotaDay!)!=_day(DateTime.now()))report.add('Comprobación de cuota previa: /status');
      if(!await _budget(active))throw const VisionFootballError('Cuota de API-Football no disponible.');
      final response=await _get('/fixtures',query,active:active,diagnostic:meta.add);
      report.addAll(meta);
      final rows=response['response'];
      report.add('Respuesta: ${rows is List?rows.length:'?'} partidos · cuota después: $quota');
      return response;
    }on VisionFootballError catch(e){
      report.addAll(meta);
      report.add('Error: ${e.message}${e.diagnostic.isEmpty?'':' · ${e.diagnostic}'} · cuota después: $quota');
      if(e.planRestricted)_detailPlanRejections[endpoint]=(at:DateTime.now(),message:e.message);
      rethrow;
    }
  }
  static final _detailDates=<String,({DateTime at,List<VisionFootballFixture> fixtures})>{};
  static Future<void>? _detailLoad;
  static Future<void> _detailWrite=Future<void>.value();
  static Future<File> _detailFile()async=>File('${(await getApplicationSupportDirectory()).path}/vision_football_match_details_v1.json');
  static Future<void> _loadDetails()=>_detailLoad??=_readDetails();
  static Future<void> _readDetails()async{
    try{
      final file=await _detailFile();
      if(!await file.exists())return;
      final rows=jsonDecode(await file.readAsString());
      if(rows is! List)return;
      for(final entry in rows.whereType<Map>()){
        final row=entry['row'],at=DateTime.tryParse(entry['at']?.toString()??'');
        if(row is! Map||at==null)continue;
        final detail=VisionFootballMatchDetail.parse(row,at);
        if(detail!=null&&detail.fixture.finished&&detail.hasData){
          // Older ESPN event labels may contain false red cards.
          // Refresh these sheets on demand, without fetching at startup.
          if(detail.fixture.provider=='ESPN'&&detail.events.any((e)=>e['_espnEventVersion']!=2))continue;
          _detailCache[_finalKey(detail.fixture)]=detail;
        }
      }
    }catch(_){}
  }
  static Future<void> _saveDetails()async{
    _detailWrite=_detailWrite.then((_)async{
      try{
        final file=await _detailFile();
        await file.parent.create(recursive:true);
        final temp=File('${file.path}.tmp');
        final finals=_detailCache.values.where((d)=>d.fixture.finished&&d.hasData).toList()
          ..sort((a,b)=>b.fetchedAt.compareTo(a.fetchedAt));
        await temp.writeAsString(jsonEncode(finals.take(250).map((d)=>{'at':d.fetchedAt.toIso8601String(),'row':d.row}).toList()),flush:true);
        await temp.rename(file.path);
      }catch(_){}
    });
    await _detailWrite;
  }
  static VisionFootballMatchDetail? _cachedDetail(VisionFootballFixture base){
    final matches=_detailCache.values.where((d)=>_sameResult(d.fixture,base)).toList();
    if(matches.isEmpty)return null;
    matches.sort((a,b){final ap=a.fixture.provider=='API-Football'?0:1,bp=b.fixture.provider=='API-Football'?0:1;return ap!=bp?ap.compareTo(bp):b.fetchedAt.compareTo(a.fetchedAt);});
    return matches.first;
  }
  static Future<VisionFootballMatchDetail?> cachedMatchDetail(VisionFootballFixture base)async{
    await _loadDetails();
    return _cachedDetail(base);
  }
  static Future<VisionFootballMatchDetail> matchDetail(VisionFootballFixture base,bool Function() active,{bool refresh=false})async{
    await _loadDetails();
    await loadFinalResults();
    if(!active())throw const VisionFootballError('Consulta cancelada.');
    final report=<String>['${_localTime(DateTime.now())} · ${base.home} - ${base.away} · ${_localTime(base.kickoff)}','Origen del marcador: ${base.provider} · ID ${base.id} · ${base.status} · ${base.scoreText}'];
    final cached=_cachedDetail(base);
    if(cached!=null){
      final age=DateTime.now().difference(cached.fetchedAt);
      final oldSubstitutions=cached.fixture.provider=='ESPN'&&cached.events.any((e)=>e['type']=='subst'&&e['_espnSubstitutionVersion']!=2&&_espnText(_espnMap(e['assist'])['name']).trim().isEmpty);
      final complete=cached.fixture.finished&&cached.hasData&&!oldSubstitutions;
      if(age<interval||(!refresh&&complete)||(!refresh&&!oldSubstitutions&&cached.fixture.finished&&age<const Duration(minutes:30))){
        report.add('Ficha desde caché: ${cached.fixture.provider} ID ${cached.fixture.id} · ${cached.events.length} incidencias, ${cached.statistics.length} equipos con estadísticas, ${cached.lineups.length} alineaciones. Sin consulta nueva.');
        _recordDetailReport(report);return cached;
      }
    }
    final running=_pending;
    if(running!=null)await running;
    if(!active())throw const VisionFootballError('Consulta cancelada.');
    if(_busy){report.add('Otra consulta en curso. Sin consulta nueva.');_recordDetailReport(report);throw const VisionFootballError('Hay otra consulta en curso. Pulsa Actualizar para intentarlo de nuevo.');}
    _busy=true;
    final generation=_generation;
    bool valid()=>active()&&generation==_generation;
    try{
      if((base.provider=='ESPN'||base.leagueId==141||cached?.fixture.provider=='ESPN')&&await espnEnabled()){
        try{return await _espnDetail(base,valid,report,cached);}on VisionFootballError catch(e){report.add('ESPN: ${e.message}');if(!valid())rethrow;}
      }
      int? id;
      if(cached!=null&&cached.fixture.provider=='API-Football'){id=cached.fixture.id;report.add('ID obtenido de la ficha almacenada: $id');}
      else if(base.provider=='API-Football'&&base.id>0){id=base.id;report.add('ID obtenido del marcador API-Football: $id');}
      else{
        final candidates=<int,VisionFootballFixture>{
          for(final f in [..._primaryHistory.values,..._finishedCache.values,..._finalResults.values,..._recent])
            if(f.provider=='API-Football'&&f.id>0&&_sameResult(f,base))f.id:f
        };
        if(candidates.length==1){id=candidates.keys.single;report.add('ID obtenido de la caché de resultados: $id');}
        if(id==null){
          final date=_day(base.kickoff);
          var day=_detailDates[date];
          if(day==null||DateTime.now().difference(day.at)>=const Duration(minutes:10)){
            final response=await _detailRequest({'date':date},valid,report);
            if(!valid())throw const VisionFootballError('Consulta cancelada.');
            final rows=response['response'];
            if(rows is! List)throw const VisionFootballError('Respuesta de partidos no reconocida.');
            final fixtures=<VisionFootballFixture>[];
            for(final row in rows.whereType<Map>()){
              final f=VisionFootballFixture.parse(row,allowUnplayed:true);
              if(f!=null)fixtures.add(f);
            }
            day=(at:DateTime.now(),fixtures:fixtures);
            _detailDates[date]=day;
            _detailDates.removeWhere((_,d)=>DateTime.now().difference(d.at)>const Duration(minutes:10));
            await _rememberFinalResults(fixtures);
          }
          final matches=day.fixtures.where((f)=>_sameResult(f,base)).toList();
          report.add('Búsqueda por fecha $date: ${matches.length} coincidencias entre ${day.fixtures.length} partidos válidos.');
          if(matches.length!=1)throw const VisionFootballError('No se ha podido identificar este partido de forma inequívoca en API-Football.');
          id=matches.single.id;
          report.add('ID identificado por fecha: $id');
        }
      }
      if(!valid())throw const VisionFootballError('Consulta cancelada.');
      final response=await _detailRequest({'id':'$id'},valid,report);
      if(!valid())throw const VisionFootballError('Consulta cancelada.');
      final rows=response['response'];
      if(rows is! List)throw const VisionFootballError('Respuesta de detalles no reconocida.');
      for(final row in rows.whereType<Map>()){
        final detail=VisionFootballMatchDetail.parse(row,DateTime.now());
        if(detail==null||detail.fixture.id!=id||!_sameResult(detail.fixture,base))continue;
        // A temporary empty response must not erase previously available data.
        final result=detail.withPrevious(cached?.fixture.provider=='API-Football'?cached:null);
        _detailCache[_finalKey(result.fixture)]=result;
        if(_detailCache.length>300){
          final keys=_detailCache.keys.toList()..sort((a,b)=>_detailCache[b]!.fetchedAt.compareTo(_detailCache[a]!.fetchedAt));
          for(final key in keys.skip(300)){_detailCache.remove(key);}
        }
        if(result.fixture.finished){
          await _rememberFinalResults([result.fixture]);
          if(result.hasData)await _saveDetails();
        }else if(result.fixture.live){_primaryHistory[result.fixture.id]=result.fixture;}
        report.add('Ficha recibida: ${result.fixture.status} · ${result.fixture.scoreText} · ${result.events.length} incidencias, ${result.statistics.length} equipos con estadísticas, ${result.lineups.length} alineaciones.');
        if(!result.hasData&&await espnEnabled()&&base.leagueId!=null&&espnCodes.containsKey(base.leagueId)&&base.provider!='ESPN'&&base.leagueId!=141){
          try{return await _espnDetail(base,valid,report,cached);}on VisionFootballError catch(e){report.add('ESPN: ${e.message}');}
        }
        return result;
      }
      throw const VisionFootballError('La API no ha devuelto detalles para este partido.');
    }on VisionFootballError catch(e){
      report.add('API-Football: ${e.message}');
      if(valid()&&await espnEnabled()&&base.leagueId!=null&&espnCodes.containsKey(base.leagueId)&&base.provider!='ESPN'&&base.leagueId!=141&&cached?.fixture.provider!='ESPN'){
        try{return await _espnDetail(base,valid,report,cached);}on VisionFootballError catch(other){report.add('ESPN: ${other.message}');}
      }
      report.add('Resultado de la ficha: ${e.message}');rethrow;
    }catch(_){report.add('Error al procesar la ficha.');rethrow;}
    finally{_busy=false;_recordDetailReport(report);}
  }

  static Future<VisionFootballMatchDetail> _espnDetail(VisionFootballFixture base,bool Function() active,List<String> report,VisionFootballMatchDetail? cached)async{
    final league=base.leagueId;
    if(league==null||!espnCodes.containsKey(league))throw const VisionFootballError('Competición no disponible en el proveedor alternativo.');
    VisionFootballFixture? match;
    if(base.provider=='ESPN')match=base;
    else if(cached?.fixture.provider=='ESPN')match=cached!.fixture;
    else{
      final known=<int,VisionFootballFixture>{for(final f in _finalResults.values)if(f.provider=='ESPN'&&_sameResult(f,base))f.id:f,for(final e in _espnBoards.values.expand((b)=>b.games))if(_sameResult(e.fixture,base))e.fixture.id:e.fixture};
      if(known.length==1)match=known.values.single;
      if(match==null){
        final date=_espnDate(base.kickoff);
        report.add('ESPN ${espnCodes[league]}/scoreboard?dates=$date');
        final candidates=(await _espnBoard(league,date,active,freshness:const Duration(minutes:10))).where((e)=>_sameResult(e.fixture,base)).toList();
        if(candidates.length!=1)throw const VisionFootballError('No se pudo asociar el partido inequívocamente en el proveedor alternativo.');
        match=candidates.single.fixture;
      }
    }
    if(!active())throw const VisionFootballError('Consulta cancelada.');
    report.add('ESPN ${espnCodes[league]}/summary?event=${match.id}');
    final data=await _espnGet(league,'summary',{'event':'${match.id}'},active);
    report.add(_espnDiagnostic);
    final header=_espnMap(data['header']);
    final returnedId=_number(header['id']??_espnList(header['competitions']).firstOrNull?['id']);
    if(returnedId!=match.id)throw const VisionFootballError('Identificador del partido alternativo no confirmado.');
    final parsed=parseEspnFixture(header,league);
    if(parsed!=null&&!_sameResult(parsed,base))throw const VisionFootballError('El partido alternativo no coincide.');
    final f=parsed??match;
    final detail=normalizeEspnDetail(data,f,DateTime.now()).withPrevious(cached?.fixture.provider=='ESPN'?cached:null);
    _detailCache[_finalKey(detail.fixture)]=detail;
    if(_detailCache.length>300){final keys=_detailCache.keys.toList()..sort((a,b)=>_detailCache[b]!.fetchedAt.compareTo(_detailCache[a]!.fetchedAt));for(final key in keys.skip(300)){_detailCache.remove(key);}}
    if(detail.fixture.finished){await _rememberFinalResults([detail.fixture]);if(detail.hasData)await _saveDetails();}
    report.add('ESPN: ${detail.events.length} incidencias, ${detail.statistics.length} equipos con estadísticas, ${detail.lineups.length} alineaciones.');
    if(!detail.hasData)throw const VisionFootballError('El proveedor alternativo no ha devuelto información ampliada.');
    return detail;
  }

  /// Match whole event words, never "red" inside "scored".
  static ({String type,String detail}) classifyEspnEvent(String kind,{bool scoring=false,bool redCard=false,bool yellowCard=false}){
    final n=kind.toLowerCase().trim();
    bool has(String pattern)=>RegExp(pattern).hasMatch(n);
    final penalty=has(r'\bpenalt(?:y|ies)\b'),goal=has(r'\bgoal\b');
    final missed=has(r'\b(?:missed|miss|saved|failed|not scored)\b');
    final cancelled=has(r'\b(?:cancelled|canceled|disallowed|overturned)\b');
    final confirmed=has(r'\bconfirmed\b');
    if(has(r'\bvar\b')||((goal||penalty)&&(cancelled||confirmed))){
      return (type:'Var',detail:penalty&&cancelled?'Penalty Cancelled':goal&&cancelled?'Goal Cancelled':penalty&&confirmed?'Penalty Confirmed':goal&&confirmed?'Goal Confirmed':kind);
    }
    if(has(r'\bsubstitution\b'))return (type:'subst',detail:'Substitution');
    if(has(r'\b(?:second yellow|yellow[ -]red)(?: card)?\b'))return (type:'Card',detail:'Second Yellow Card');
    if(redCard||has(r'\bred card\b'))return (type:'Card',detail:'Red Card');
    if(yellowCard||has(r'\byellow card\b'))return (type:'Card',detail:'Yellow Card');
    if(has(r'\bcard\b'))return (type:'Card',detail:kind);
    if(penalty&&missed)return (type:'Goal',detail:'Missed Penalty');
    if(penalty&&(scoring||has(r'\b(?:scored|converted|goal)\b')||n=='penalty'))return (type:'Goal',detail:'Penalty');
    if(has(r'\bown goal\b'))return (type:'Goal',detail:'Own Goal');
    if(scoring||goal)return (type:'Goal',detail:'Normal Goal');
    if(penalty)return (type:'Other',detail:kind);
    return (type:'',detail:kind);
  }

  // Match a replacement explicitly reported in the existing summary.
  static ({String incoming,String outgoing,String team})? _espnSubstitutionText(String text){
    final m=RegExp(r'^Substitution,\s*(.+?)\.\s+(.+?)\s+replaces\s+(.+?)(?:\s+because of an injury)?[.]?$',caseSensitive:false).firstMatch(text.trim());
    if(m==null)return null;
    final incoming=m.group(2)!.trim(),outgoing=m.group(3)!.trim();
    if(incoming.isEmpty||outgoing.isEmpty||VisionFootballFixture.normalize(incoming)==VisionFootballFixture.normalize(outgoing))return null;
    return (incoming:incoming,outgoing:outgoing,team:m.group(1)!.trim());
  }
  static (int?,int?) _espnEventMinute(Object? value){
    final clock=value is Map?_espnText(value['displayValue']??value['displayClock']):_espnText(value);
    final m=RegExp(r"^\s*(\d+)(?:['′]?\s*\+\s*(\d+))?").firstMatch(clock);
    return (_number(m?.group(1)),_number(m?.group(2)));
  }
  static ({String incoming,String outgoing,String narration})? _espnFindSubstitution(Map event,Map data,VisionFootballFixture f,int team,String player,(int?,int?) minute){
    bool sameName(String a,String b)=>VisionFootballFixture.normalize(a)==VisionFootballFixture.normalize(b);
    final home=team==f.homeId;
    bool sameTeam(String name)=>[home?f.home:f.away,home?f.homeShort:f.awayShort].any((n)=>n.isNotEmpty&&sameName(n,name));
    final result=<String,({String incoming,String outgoing,String narration})>{};
    void consider(String source,{required bool direct,int? commentaryTeam}){
      final pair=_espnSubstitutionText(source);
      if(pair==null||commentaryTeam!=null&&commentaryTeam!=team)return;
      if(!direct){
        if(player.isNotEmpty&&!sameName(player,pair.incoming))return;
        if(commentaryTeam==null&&!sameTeam(pair.team)&&player.isEmpty)return;
        final opposite=[home?f.away:f.home,home?f.awayShort:f.homeShort];
        if(opposite.any((n)=>n.isNotEmpty&&sameName(n,pair.team)))return;
      }
      final key=VisionFootballFixture.normalize(pair.incoming)+'|'+VisionFootballFixture.normalize(pair.outgoing);
      result[key]=(incoming:pair.incoming,outgoing:pair.outgoing,narration:source);
    }
    for(final field in ['text','shortText','description'])consider(_espnText(event[field]),direct:true);
    if(result.length==1)return result.values.single;
    if(result.isNotEmpty||minute.$1==null)return null;
    final commentary=data['commentary'];
    final rows=<Map>[
      ..._espnList(commentary),
      ..._espnList(_espnMap(commentary)['items']),
      ..._espnList(_espnMap(commentary)['plays']),
      ..._espnList(data['plays']),
    ];
    for(final entry in rows){
      final play=_espnMap(entry['play']);
      final time=_espnEventMinute(entry['time']??entry['clock']??play['clock']??play['time']);
      if(time.$1!=minute.$1||(time.$2??0)!=(minute.$2??0))continue;
      final id=_number(_espnMap(entry['team'])['id']??_espnMap(play['team'])['id']);
      for(final source in [entry['text'],entry['shortText'],entry['description'],play['text'],play['shortText'],play['description']]){
        consider(_espnText(source),direct:false,commentaryTeam:id);
      }
    }
    return result.length==1?result.values.single:null;
  }

  static String _espnParticipantName(Map? v){
    final nested=_espnMap(v?['athlete']);
    for(final name in [v?['displayName'],nested['displayName'],v?['fullName'],nested['fullName'],v?['name'],nested['name']]){
      final value=_espnText(name);if(value.trim().isNotEmpty)return value;
    }
    return '';
  }
  static String _espnParticipantId(Map? v)=>_espnText(_espnMap(v?['athlete'])['id']??v?['id']);

  // In ESPN summary keyEvents, participants[0] enters and participants[1]
  // leaves. Verify the direction against the same team's roster when
  // explicit replacement links exist. A player can enter and later leave.
  static ({String incoming,String outgoing})? _espnRosterSubstitution(Map data,int team,List<Map> participants){
    final ids=participants.map(_espnParticipantId).where((id)=>id.isNotEmpty).toSet();
    if(ids.isEmpty||ids.length>2)return null;
    final first=_espnParticipantId(participants.firstOrNull);
    final pairs=<String,({String incoming,String outgoing})>{};
    void add(Map incoming,Map outgoing){
      final inId=_espnParticipantId(incoming),outId=_espnParticipantId(outgoing);
      if(inId.isEmpty||outId.isEmpty||inId==outId)return;
      if(ids.length==2&&(!ids.contains(inId)||!ids.contains(outId)))return;
      // With only one participant, the summary identifies the incoming
      // athlete. Do not select their later exit if they were subbed twice.
      if(ids.length==1&&inId!=first)return;
      final inName=_espnParticipantName(incoming),outName=_espnParticipantName(outgoing);
      if(inName.trim().isEmpty||outName.trim().isEmpty)return;
      pairs['$inId:$outId']=(incoming:inName,outgoing:outName);
    }
    for(final roster in _espnList(data['rosters'])){
      if(_number(_espnMap(roster['team'])['id'])!=team)continue;
      for(final entry in _espnList(roster['roster'])){
        final inFor=_espnMap(entry['subbedInFor']),outFor=_espnMap(entry['subbedOutFor']);
        if(inFor.isNotEmpty)add(entry,inFor);
        if(outFor.isNotEmpty)add(outFor,entry);
      }
    }
    return pairs.length==1?pairs.values.single:null;
  }

  /// Adapt ESPN's documented summary fields to the existing detail model.
  /// Only explicitly reported events/players/stats are included.
  static VisionFootballMatchDetail normalizeEspnDetail(Map data,VisionFootballFixture f,DateTime at){
    final events=<Map<String,dynamic>>[],stats=<Map<String,dynamic>>[],lineups=<Map<String,dynamic>>[];
    for(final e in _espnList(data['keyEvents'])){
      final kind=_espnText(_espnMap(e['type'])['text']),text=_espnText(e['text']),team=_number(_espnMap(e['team'])['id']);
      var sourceText=text.trim().isNotEmpty?text:_espnText(e['shortText']);
      if(team==null||(team!=f.homeId&&team!=f.awayId))continue;
      final classification=classifyEspnEvent(kind.isEmpty?sourceText:kind,scoring:e['scoringPlay']==true,redCard:e['redCard']==true,yellowCard:e['yellowCard']==true);
      final type=classification.type;
      if(type.isEmpty)continue;
      final minute=_espnEventMinute(e['clock']);
      final participants=_espnList(e['participants']),athletes=_espnList(e['athletesInvolved']);
      final structured=participants.isNotEmpty?participants:athletes;
      var player=_espnParticipantName(structured.firstOrNull);
      if(player.isEmpty)player=_espnParticipantName(athletes.firstOrNull);
      var other=type=='subst'&&structured.length>1?_espnParticipantName(structured[1]):'';
      if(type=='subst'){
        final rosterPair=_espnRosterSubstitution(data,team,structured);
        if(rosterPair!=null){
          player=rosterPair.incoming;other=rosterPair.outgoing;
        }else if(participants.length<2||player.isEmpty||other.isEmpty){
          final pair=_espnFindSubstitution(e,data,f,team,player,minute);
          if(pair!=null){player=pair.incoming;other=pair.outgoing;sourceText=pair.narration;}
          else if(other.isEmpty&&athletes.length>1&&_espnParticipantName(athletes.firstOrNull)==player)other=_espnParticipantName(athletes[1]);
        }
      }
      final detail=classification.detail;
      events.add({'_espnEventVersion':2,if(type=='subst')'_espnSubstitutionVersion':2,'sourceType':kind,'sourceText':sourceText,'time':{'elapsed':minute.$1,'extra':minute.$2},'team':{'id':team},'type':type,'detail':detail,'player':{'name':player},'assist':{'name':other}});
    }
    events.sort((a,b)=>(_number(_espnMap(a['time'])['elapsed'])??0).compareTo(_number(_espnMap(b['time'])['elapsed'])??0));
    const statNames={'possessionPct':'Ball Possession','totalShots':'Total Shots','shotsOnTarget':'Shots on Goal','shotsOffTarget':'Shots off Goal','cornerKicks':'Corner Kicks','foulsCommitted':'Fouls','offsides':'Offsides','yellowCards':'Yellow Cards','redCards':'Red Cards','saves':'Goalkeeper Saves','totalPasses':'Total passes','accuratePasses':'Passes accurate','passPct':'Passes %'};
    for(final team in _espnList(_espnMap(data['boxscore'])['teams'])){
      final id=_number(_espnMap(team['team'])['id']);if(id==null||(id!=f.homeId&&id!=f.awayId))continue;
      final rows=<Map<String,dynamic>>[];
      for(final v in _espnList(team['statistics'])){
        final name=_espnText(v['name']),label=statNames[name]??_espnText(v['label']??v['displayName']??name);
        final value=v['displayValue']??v['value'];if(label.isNotEmpty&&value!=null)rows.add({'type':label,'value':value});
      }
      if(rows.isNotEmpty)stats.add({'team':{'id':id},'statistics':rows});
    }
    for(final team in _espnList(data['rosters'])){
      final id=_number(_espnMap(team['team'])['id']);if(id==null||(id!=f.homeId&&id!=f.awayId))continue;
      final starters=<Map<String,dynamic>>[],subs=<Map<String,dynamic>>[];
      for(final v in _espnList(team['roster'])){
        final name=_espnText(_espnMap(v['athlete'])['displayName']);if(name.isEmpty||v['starter'] is! bool)continue;
        final player={'player':{'name':name,'number':v['jersey'],'pos':_espnMap(v['position'])['abbreviation']}};
        (v['starter']==true?starters:subs).add(player);
      }
      if(starters.isNotEmpty||subs.isNotEmpty)lineups.add({'team':{'id':id},'formation':team['formation'] is String?team['formation']:'','coach':{'name':_espnMap(team['coach'])['displayName']},'startXI':starters,'substitutes':subs});
    }
    final row=<String,dynamic>{'_provider':'ESPN','fixture':{'id':f.id,'timestamp':f.kickoff.millisecondsSinceEpoch~/1000,'status':{'short':f.status,'elapsed':f.minute,'extra':f.extra}},'teams':{'home':{'id':f.homeId,'name':f.home,'logo':f.homeLogo},'away':{'id':f.awayId,'name':f.away,'logo':f.awayLogo}},'goals':{'home':f.homeGoals,'away':f.awayGoals},'league':{'id':f.leagueId,'name':f.league},'events':events,'statistics':stats,'lineups':lineups};
    return VisionFootballMatchDetail(fixture:f,fetchedAt:at,row:row);
  }

  static List<VisionFootballFixture> _dataFallback=const [];
  static DateTime? _dataFallbackAttempt;
  static Future<List<VisionFootballFixture>>? _dataFallbackPending;
  static String _fallbackDiagnostic='Sin consultas alternativas.';
  static final _primaryHistory=<int,VisionFootballFixture>{};
  static DateTime? _primaryRetryAfter;

  // One shared date-window request, only on an explicit/active consumer's
  // request. The previous UTC day also covers matches crossing midnight.
  static Future<List<VisionFootballFixture>> fallbackFixtures(bool Function() active)async{
    if(!active())return const [];
    final pending=_dataFallbackPending;
    if(pending!=null)return pending;
    final attempt=_dataFallbackAttempt;
    if(attempt!=null&&DateTime.now().difference(attempt)<interval)return _dataFallback;
    final generation=_dataGeneration;
    final task=_fetchFallback(()=>active()&&generation==_dataGeneration,generation);
    _dataFallbackPending=task;
    try{return await task;}finally{if(identical(_dataFallbackPending,task))_dataFallbackPending=null;}
  }
  static Future<List<VisionFootballFixture>> _fetchFallback(bool Function() active,int generation)async{
    _dataFallbackAttempt=DateTime.now();
    try{
      if((await readDataKey()).isEmpty){
        if(generation==_dataGeneration)_fallbackDiagnostic='Football-Data.org: clave no configurada.';
        return const [];
      }
      if(!active())return const [];
      final now=DateTime.now().toUtc();
      final data=await _dataGet('matches',{'dateFrom':_day(now.subtract(const Duration(days:1))),'dateTo':_day(now.add(const Duration(days:1)))},active);
      if(generation!=_dataGeneration)return const [];
      final rows=data['matches'];
      if(rows is! List)throw const VisionFootballError('Respuesta alternativa no reconocida.');
      final ids={for(final e in dataCodes.entries)e.value:e.key};
      final fixtures=<VisionFootballFixture>[];
      for(final row in rows.whereType<Map>()){
        final competition=row['competition'];
        final league=competition is Map?ids[competition['code']?.toString()]:null;
        if(league==null)continue;
        final f=VisionFootballFixture.parseData(row,league);
        if(f!=null&&(f.live||f.finished)&&f.hasScore)fixtures.add(f);
      }
      await _rememberFinalResults(fixtures);
      if(generation!=_dataGeneration)return const [];
      _fallbackDiagnostic='Football-Data.org · ${_localTime(DateTime.now())} · ${fixtures.length} marcadores válidos.';
      return _dataFallback=List.unmodifiable(fixtures);
    }on VisionFootballError catch(e){
      if(generation==_dataGeneration)_fallbackDiagnostic=e.message;
    }catch(_){
      if(generation==_dataGeneration)_fallbackDiagnostic='Error en la consulta alternativa.';
    }
    return generation==_dataGeneration?_dataFallback:const [];
  }

  // Fetch timestamps are useful for cache age, but the secondary provider's
  // lastUpdated is used to avoid replacing a recent primary score by old data.
  static VisionFootballFixture? preferScore(VisionFootballFixture? previous,VisionFootballFixture? candidate){
    if(previous==null)return candidate;
    if(candidate==null||!candidate.hasScore)return previous;
    if(!previous.hasScore)return candidate;
    if(previous.finished&&!candidate.finished)return previous;
    // A confirmed final takes precedence over an incomplete phase.
    if(candidate.finished&&!previous.finished)return candidate;
    if(previous.live&&!candidate.live&&!candidate.finished)return previous;
    if(previous.provider==candidate.provider){
      final old=previous.sourceUpdatedAt??previous.updatedAt;
      final next=candidate.sourceUpdatedAt??candidate.updatedAt;
      return next.isBefore(old)?previous:candidate;
    }
    final old=previous.sourceUpdatedAt??previous.updatedAt;
    final next=candidate.sourceUpdatedAt??candidate.updatedAt;
    if(next.isBefore(old))return previous;
    // Do not roll back goals or a known match phase on a provider switch.
    if(!candidate.finished&&(candidate.homeGoals!<previous.homeGoals!||candidate.awayGoals!<previous.awayGoals!))return previous;
    int phase(String status)=>switch(status){'1H'=>1,'HT'=>2,'2H'=>3,'ET'=>4,'BT'=>5,'P'=>6,'FT'||'AET'||'PEN'=>7,_=>0};
    final a=phase(previous.status),b=phase(candidate.status);
    if(a>0&&b>0&&b<a)return previous;
    if(candidate.live&&previous.live&&candidate.minute!=null&&previous.minute!=null&&candidate.minute!<previous.minute!&&b<=a)return previous;
    return candidate;
  }

  /// Read existing scoreboards only. This never starts a provider request,
  /// loads a file, or updates a cache timestamp/diagnostic.
  static VisionFootballFixture? cachedScoreForEvent(String title,DateTime start,DateTime stop,{int? league,bool includeEspn=true}){
    return matchCachedScores([
      ..._live,..._primaryHistory.values,..._finishedCache.values,..._finalResults.values,
      ..._dataFallback,
      ..._dataSeasonCache.values.expand((rounds)=>rounds).expand((round)=>round.games),
      if(includeEspn)..._espnBoards.values.expand((board)=>board.games.map((game)=>game.fixture)),
    ],title,start,stop,league:league,includeEspn:includeEspn);
  }

  /// Keep provider identifiers separate; require all candidates to describe
  /// the same fixture before using the existing score precedence rules.
  static VisionFootballFixture? matchCachedScores(Iterable<VisionFootballFixture> candidates,String title,DateTime start,DateTime stop,{int? league,bool includeEspn=true}){
    final matches=<String,VisionFootballFixture>{};
    for(final f in candidates){
      if(!f.hasScore||(!includeEspn&&f.provider=='ESPN')||(league!=null&&f.leagueId!=league))continue;
      if(VisionFootballFixture._matchReason(f,title,start,stop,allowFinished:true)!='Coincidencia válida')continue;
      final key='${f.provider}:${f.id}';
      matches[key]=preferScore(matches[key],f)!;
    }
    if(matches.isEmpty)return null;
    final first=matches.values.first;
    if(matches.values.any((f)=>!identical(f,first)&&!_sameResult(first,f)))return null;
    VisionFootballFixture? result;
    for(final f in matches.values){result=preferScore(result,f);}
    return result;
  }

  /// The debounce is only for network work. A recent score keeps its real
  /// expiry, including when the remote moves away and comes back.
  static Duration cachedScoreRefreshDelay(VisionFootballFixture? score,DateTime now){
    const debounce=Duration(seconds:1);
    if(score==null)return debounce;
    final left=interval-now.difference(score.updatedAt);
    if(left<debounce)return debounce;
    return left>interval?interval:left;
  }

  static Future<VisionFootballFixture?> scoreForEvent(List<VisionFootballFixture> primary,String title,DateTime start,DateTime stop,VisionFootballFixture? prior,bool Function() active,{int? espnLeague})async{
    if(!active())return null;
    await loadFinalResults();
    if(!active())return null;
    if(espnLeague==141&&await espnEnabled()){
      final games=await espnDay(141,start,active);
      if(!active())return null;
      final f=VisionFootballFixture.match(games,title,start,stop,recordDiagnostic:false,allowFinished:true);
      if(f!=null){_lastMatchReport='ESPN · ${_describeResult(f)}';return preferScore(prior,f);}
      if(primary.isEmpty)primary=await liveFixtures(active);
    }
    final match=VisionFootballFixture.match(primary,title,start,stop);
    final remembered=VisionFootballFixture.match(_primaryHistory.values.toList(),title,start,stop,recordDiagnostic:false,allowFinished:true);
    final cachedMatches=_finalResults.values.where((f)=>f.kickoff.isAfter(start.subtract(const Duration(hours:2)))&&f.kickoff.isBefore(stop)&&VisionFootballFixture._matchReason(f,title,start,stop,allowFinished:true)=='Coincidencia válida').toList();
    VisionFootballFixture? stored;
    if(cachedMatches.isNotEmpty&&cachedMatches.every((f)=>_sameResult(f,cachedMatches.first))){
      for(final f in cachedMatches){stored=preferScore(stored,f);}
    }
    final previous=preferScore(preferScore(prior,remembered),stored);
    if(match!=null){
      final selected=preferScore(previous,match);
      _lastMatchReport+='\nFuente seleccionada: ${selected?.provider??match.provider}';
      return selected;
    }
    if(previous?.finished==true){
      _lastMatchReport+='\nMarcador final conservado: ${previous!.provider}';
      return previous;
    }
    // Preserve the existing completion-query policy: only an already displayed
    // primary fixture may cause an additional ID lookup.
    if(prior!=null&&prior.id>0&&prior.provider=='API-Football'){
      final completed=await completedFixture(prior.id,active);
      if(!active())return null;
      if(completed!=null){
        _lastMatchReport+='\nFuente seleccionada: API-Football (finalizado)';
        return completed;
      }
    }
    // A season fetch in the results centre can already contain the result.
    final recentSeason=_dataSeasonCache.values.expand((rounds)=>rounds)
      .where((r)=>DateTime.now().difference(r.updatedAt)<interval)
      .expand((r)=>r.games).where((f)=>f.hasScore).toList();
    var alternative=VisionFootballFixture.match(recentSeason,title,start,stop,recordDiagnostic:false,allowFinished:true);
    if(alternative==null){
      final fixtures=await fallbackFixtures(active);
      if(!active())return null;
      alternative=VisionFootballFixture.match(fixtures,title,start,stop,recordDiagnostic:false,allowFinished:true);
      _lastMatchReport+='\nAlternativa: ${VisionFootballFixture._report(fixtures,title,start,stop,allowFinished:true)}';
    }
    if(alternative==null&&espnLeague!=null&&espnLeague!=141&&await espnEnabled()){
      final games=await espnDay(espnLeague,start,active);
      if(!active())return null;
      alternative=VisionFootballFixture.match(games,title,start,stop,recordDiagnostic:false,allowFinished:true);
      _lastMatchReport+='\nESPN: ${games.length} partidos · ${alternative==null?'Sin coincidencia':_describeResult(alternative)}';
    }
    final selected=preferScore(previous,alternative);
    _lastMatchReport+='\nFuente seleccionada: ${selected?.provider??'Ninguna'}${selected!=null&&identical(selected,previous)?' (marcador conservado)':''}';
    return selected;
  }

  static List<VisionFootballFixture> _live=const [],_recent=const [];
  static ({String title,DateTime start,DateTime stop})? _lastEpg;
  static String _lastMatchReport='';
  static String _liveDiagnostic='Todavía no se ha consultado desde Discover.';
  static String _localTime(DateTime d){final l=d.toLocal();return '${l.day.toString().padLeft(2,'0')}/${l.month.toString().padLeft(2,'0')} ${l.hour.toString().padLeft(2,'0')}:${l.minute.toString().padLeft(2,'0')}';}
  static DateTime? _lastAttempt,_recentAttempt,_quotaDay,_lastLiveSuccess;
  static final _finishedCache=<int,VisionFootballFixture>{};
  static final _finishedAttempts=<int,DateTime>{};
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
    if(_primaryRetryAfter?.isAfter(now)==true)return false;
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
    if(!active()){_liveDiagnostic='Consulta cancelada (foco o actividad).';return const [];}
    if(_pending!=null){_liveDiagnostic='Reutilizando consulta en curso.';return _pending!;}
    if(_lastAttempt!=null&&DateTime.now().difference(_lastAttempt!)<interval){_liveDiagnostic='Caché de 60 s · ${_live.length} partidos válidos.';return _live;}
    if(_busy){_liveDiagnostic='Otra consulta en curso.';return _live;}
    final generation=_generation;
    final task=_fetchLive(()=>active()&&generation==_generation,generation);
    _pending=task;
    try{return await task;}finally{if(identical(_pending,task))_pending=null;}
  }
  static Future<List<VisionFootballFixture>> _fetchLive(bool Function() active,int generation)async{
    _lastAttempt=DateTime.now();
    try{
      if(!await _budget(active)){if(generation==_generation){_live=const [];_liveDiagnostic='Consulta bloqueada: cuota no disponible o foco perdido.';}return const [];}
      final data=await _get('/fixtures',{'live':'all'},active:active);
      if(generation!=_generation)return const [];
      final rows=data['response'];
      if(rows is! List)throw const VisionFootballError('Respuesta de partidos no reconocida.');
      final fixtures=<VisionFootballFixture>[],finals=<VisionFootballFixture>[];
      for(final row in rows.whereType<Map>()){
        final f=VisionFootballFixture.parse(row);
        if(f!=null&&f.live)fixtures.add(f);
        if(f!=null&&f.finished)finals.add(f);
      }
      if(finals.isNotEmpty)await _rememberFinalResults(finals);
      if(generation!=_generation)return const [];
      fixtures.sort((a,b)=>a.id.compareTo(b.id));
      _lastLiveSuccess=DateTime.now();
      _primaryHistory.removeWhere((_,f)=>DateTime.now().difference(f.kickoff)>const Duration(days:2));
      for(final f in fixtures){_primaryHistory[f.id]=f;}
      _liveDiagnostic='API-Football ${_localTime(_lastLiveSuccess!)} · ${rows.length} devueltos · ${fixtures.length} válidos.';
      return _live=fixtures;
    }on VisionFootballError catch(e){if(generation==_generation){_live=const [];_liveDiagnostic=e.message;}return const [];}
    catch(_){if(generation==_generation){_live=const [];_liveDiagnostic='Error al procesar los partidos.';}return const [];}
  }

  // A disappearing live fixture can be finished, not a 0-0 or an error.
  // Ask for its known ID only after a successful live-list refresh and only
  // while the same event remains selected and the remote is active.
  static Future<VisionFootballFixture?> completedFixture(int id,bool Function() active)async{
    if(!active()||id<=0)return null;
    final cached=_finishedCache[id];
    if(cached!=null)return cached;
    final success=_lastLiveSuccess;
    if(success==null||DateTime.now().difference(success)>=interval||_live.any((f)=>f.id==id)||_busy||_pending!=null)return null;
    final tried=_finishedAttempts[id];
    if(tried!=null&&DateTime.now().difference(tried)<const Duration(minutes:10))return null;
    _finishedAttempts[id]=DateTime.now();
    _busy=true;
    final generation=_generation;
    bool valid()=>active()&&generation==_generation;
    try{
      if(!await _budget(valid))return null;
      final data=await _get('/fixtures',{'id':'$id'},active:valid);
      if(!valid())return null;
      final rows=data['response'];
      if(rows is List){
        for(final row in rows.whereType<Map>()){
          final f=VisionFootballFixture.parse(row);
          if(f!=null&&f.id==id&&f.finished){_primaryHistory[id]=f;_finishedCache[id]=f;await _rememberFinalResults([f]);return f;}
        }
      }
      return null;
    }catch(_){return null;}finally{_busy=false;}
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
      await _rememberFinalResults(fixtures);
      if(generation!=_generation)return null;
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
    _dateFinalAttempts.clear();_detailDates.clear();_detailPlanRejections.clear();_detailReports.clear();_finalDiagnostic='Todavía no se han recuperado resultados pendientes.';
    _live=const [];_recent=const [];
    _lastAttempt=null;_recentAttempt=null;_quotaDay=null;_primaryRetryAfter=null;_primaryHistory.clear();
    _finishedCache.clear();_finishedAttempts.clear();_lastLiveSuccess=null;
    _lastEpg=null;_lastMatchReport='';_liveDiagnostic='Todavía no se ha consultado desde Discover.';
    remaining = null;
    limit = null;
  }

  static int? _number(Object? v) => v is num ? v.toInt() : int.tryParse(v?.toString() ?? '');
  static String get quota => remaining == null || limit == null
      ? 'Sin comprobar'
      : '$remaining / $limit disponibles';

  static Future<Map<String,dynamic>> _get(String path, Map<String,String> query,{bool Function()? active,void Function(String)? diagnostic}) async {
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
      diagnostic?.call('HTTP ${response.statusCode}');
      _quotaDay=DateTime.now();
      final reported=_number(response.headers['x-ratelimit-requests-remaining']);
      remaining=reported??(path=='/status'||remaining==null?remaining:(remaining!-1).clamp(0,remaining!).toInt());
      limit = _number(response.headers['x-ratelimit-requests-limit']) ?? limit;
      if (response.statusCode == 401 || response.statusCode == 403) {
        throw const VisionFootballError('Clave no válida o acceso no autorizado.');
      }
      if (response.statusCode == 429) {if(remaining!=0)_primaryRetryAfter=DateTime.now().add(const Duration(minutes:1));throw const VisionFootballError('Límite de consultas alcanzado. Inténtalo más tarde.');}
      if (response.statusCode != 200) throw VisionFootballError('Respuesta HTTP ${response.statusCode}.');
      final data = jsonDecode(response.body);
      if (data is! Map<String,dynamic>) throw const VisionFootballError('Respuesta de API no reconocida.');
      final errors = data['errors'];
      if ((errors is Map && errors.isNotEmpty) || (errors is List && errors.isNotEmpty)) {
        final fields = errors is Map ? errors.keys.join(' ').toLowerCase() : '';
        if (fields.contains('requests') || fields.contains('rate')) {
          if(fields.contains('requests')){remaining=0;}else{_primaryRetryAfter=DateTime.now().add(const Duration(minutes:1));}throw const VisionFootballError('Cuota o frecuencia de consultas agotada.');
        }
        if (fields.contains('token') || fields.contains('key')) throw const VisionFootballError('Clave no válida.');
        if (fields.contains('plan') || fields.contains('season')) {
          // Only fixed, safe categories are logged; never raw provider bodies,
          // credentials or headers, including when an error echoes a key.
          final category=fields.contains('plan')?'plan':'season';
          throw VisionFootballError('Datos no disponibles para tu plan.',planRestricted:true,diagnostic:'Campo de error del proveedor: $category');
        }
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
        if (remaining == 0 && _quotaDay!=null && _day(_quotaDay!)==_day(DateTime.now())) return 'Cuota diaria agotada. Comprueba el estado de la cuenta.\n\nÚltima consulta automática: $_liveDiagnostic\nAlternativa: $_fallbackDiagnostic\n$_lastMatchReport\n\nRECUPERACIÓN DE RESULTADOS\n$_finalDiagnostic';
        final data = await _get('/fixtures', {'live':'all'});
        final raw = data['response'];
        if (raw is! List) throw const VisionFootballError('Respuesta de partidos no reconocida.');
        final lines=<String>[];
        final fixtures=<VisionFootballFixture>[];
        final epg=_lastEpg;
        for(var i=0;i<raw.length;i++){
          final item=raw[i];
          if(item is! Map){lines.add('${i+1}. Datos no reconocidos');continue;}
          final teams=item['teams'],goals=item['goals'],fixture=item['fixture'],league=item['league'];
          final home=teams is Map?teams['home']:null,away=teams is Map?teams['away']:null;
          final status=fixture is Map?fixture['status']:null;
          final minute=status is Map?status['elapsed']:null;
          final stamp=fixture is Map?_number(fixture['timestamp']):null;
          final parsed=VisionFootballFixture.parse(item);
          if(parsed!=null&&parsed.live)fixtures.add(parsed);
          final reason=parsed==null?'Descartado: datos incompletos o marcador no disponible':!parsed.live?'Descartado: estado no activo':epg==null?'':VisionFootballFixture._matchReason(parsed,epg.title,epg.start,epg.stop);
          lines.add('${i+1}. ${home is Map?home['name']??'Local':'Local'} ${goals is Map?goals['home']??'–':'–'} - ${goals is Map?goals['away']??'–':'–'} ${away is Map?away['name']??'Visitante':'Visitante'}'
            '\n${league is Map?league['name']??'Competición desconocida':'Competición desconocida'} · ${stamp==null?'Sin hora':_localTime(DateTime.fromMillisecondsSinceEpoch(stamp*1000,isUtc:true))} · ${status is Map?status['short']??'–':'–'}${minute==null?'':' · $minute min'}${reason.isEmpty?'':'\n$reason'}');
        }
        final evaluation=epg==null?'Sin evento de Discover evaluado en esta sesión.':VisionFootballFixture._report(fixtures,epg.title,epg.start,epg.stop);
        return 'Partidos devueltos en directo: ${raw.length}\nVálidos: ${fixtures.length} · Cuota: $quota\n\nÚltima consulta automática: $_liveDiagnostic\nAlternativa: $_fallbackDiagnostic\n${_lastMatchReport.isEmpty?'': 'Última asociación en Discover:\n$_lastMatchReport\n\n'}Evaluación del último evento con esta consulta:\n$evaluation\n\nRECUPERACIÓN DE RESULTADOS\n$_finalDiagnostic\n\nLISTADO COMPLETO\n\n${lines.join('\n\n')}';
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
      return 'Conexión correcta\nPlan: ${plan ?? 'No indicado'}${active == false ? ' (inactivo)' : ''}\nCuota diaria: $quota\n\nRECUPERACIÓN DE RESULTADOS\n$_finalDiagnostic';
    } on VisionFootballError catch(e) {
      return e.message;
    } catch (_) {
      return 'No se pudo completar la comprobación.';
    } finally {
      _busy = false;
    }
  }
}

/// The three embedded blocks from a single fixture-ID response.
class VisionFootballMatchDetail{
  const VisionFootballMatchDetail({required this.fixture,required this.fetchedAt,required this.row});
  final VisionFootballFixture fixture;
  final DateTime fetchedAt;
  final Map<String,dynamic> row;
  static List<Map<String,dynamic>> rows(Object? value)=>value is List?value.whereType<Map>().map((m)=>Map<String,dynamic>.from(m)).toList():const [];
  List<Map<String,dynamic>> get events=>rows(row['events']);
  List<Map<String,dynamic>> get statistics=>rows(row['statistics']);
  List<Map<String,dynamic>> get lineups=>rows(row['lineups']);
  bool get hasData=>events.isNotEmpty||statistics.isNotEmpty||lineups.isNotEmpty;
  static VisionFootballMatchDetail? parse(Map row,DateTime at){
    final fixture=VisionFootballFixture.parse(row,allowUnplayed:true,observedAt:at);
    if(fixture==null)return null;
    final relevant=<String,dynamic>{for(final key in ['_provider','fixture','teams','goals','league','score','events','statistics','lineups'])if(row.containsKey(key))key:row[key]};
    return VisionFootballMatchDetail(fixture:fixture,fetchedAt:at,row:relevant);
  }
  VisionFootballMatchDetail withPrevious(VisionFootballMatchDetail? previous){
    if(previous==null)return this;
    final merged=Map<String,dynamic>.of(row);
    for(final key in ['events','statistics','lineups']){
      if(rows(merged[key]).isEmpty&&rows(previous.row[key]).isNotEmpty)merged[key]=previous.row[key];
    }
    final preferred=VisionFootballApi.preferScore(previous.fixture,fixture)??fixture;
    if(identical(preferred,previous.fixture)){
      for(final key in ['fixture','teams','goals','league','score']){merged[key]=previous.row[key];}
    }
    return VisionFootballMatchDetail(fixture:preferred,fetchedAt:fetchedAt,row:merged);
  }
}

class VisionFootballError implements Exception {
  const VisionFootballError(this.message,{this.planRestricted=false,this.diagnostic=''});
  final String message,diagnostic;
  final bool planRestricted;
}


class VisionFootballFixture {
  const VisionFootballFixture({required this.id,required this.home,required this.away,required this.homeLogo,required this.awayLogo,required this.kickoff,required this.homeGoals,required this.awayGoals,required this.status,this.minute,this.extra,required this.homeId,required this.awayId,required this.league,required this.updatedAt,this.sourceUpdatedAt,this.leagueId,this.provider='API-Football',this.homeShort='',this.awayShort=''});
  final int id;
  final int? homeGoals,awayGoals;
  final int? homeId,awayId,leagueId;
  final String provider,homeShort,awayShort;
  final int? minute,extra;
  final String home,away,homeLogo,awayLogo,status,league;
  String get stateLabel=>switch(status){'1H'=>'Primera parte','2H'=>'Segunda parte','HT'=>'Descanso','ET'=>'Prórroga','BT'=>'Descanso prórroga','P'=>'Penaltis','SUSP'||'INT'=>'Interrumpido','FT'=>'Finalizado','AET'=>'Finalizado · Prórroga','PEN'=>'Finalizado · Penaltis','NS'=>'Pendiente','TBD'=>'Hora por confirmar','PST'=>'Aplazado','CANC'=>'Cancelado','ABD'=>'Abandonado','AWD'=>'Resultado técnico','WO'=>'Incomparecencia',_=>'En directo'};
  final DateTime kickoff,updatedAt;
  final DateTime? sourceUpdatedAt;
  bool get hasScore=>homeGoals!=null&&awayGoals!=null;
  bool get breakTime=>status=='HT'||status=='BT';
  String get statusLabel=>finished?'FINALIZADO':breakTime?stateLabel.toUpperCase():live?(status=='SUSP'||status=='INT'?'INTERRUMPIDO':'● EN DIRECTO'):stateLabel.toUpperCase();
  Color get statusColor=>finished?const Color(0xFFAAAAAA):breakTime||status=='SUSP'||status=='INT'?const Color(0xFFFFCA28):live?const Color(0xFF81C784):const Color(0xFF90CAF9);
  String get ageLabel{final n=DateTime.now().difference(updatedAt).inMinutes;return n<=0?'Actualizado ahora':'Actualizado hace $n min';}
  String get scoreText=>homeGoals==null||awayGoals==null?'–':'$homeGoals – $awayGoals';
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
  static VisionFootballFixture? parse(Map row,{bool allowUnplayed=false,DateTime? observedAt}){
    final f=row['fixture'],t=row['teams'],g=row['goals'];
    if(f is! Map||t is! Map||g is! Map)return null;
    final h=t['home'],a=t['away'],st=f['status'];
    if(h is! Map||a is! Map||st is! Map)return null;
    final id=VisionFootballApi._number(f['id']),stamp=VisionFootballApi._number(f['timestamp']);
    final hg=VisionFootballApi._number(g['home']),ag=VisionFootballApi._number(g['away']);
    final status=st['short']?.toString()??'';
    if(id==null||stamp==null||(!allowUnplayed&&(hg==null||ag==null)))return null;
    final home=h['name']?.toString()??'',away=a['name']?.toString()??'';
    if(home.isEmpty||away.isEmpty)return null;
    final homeId=VisionFootballApi._number(h['id']),awayId=VisionFootballApi._number(a['id']);
    if(homeId!=null&&homeId==awayId)return null;
    final homeRaw=h['logo']?.toString()??'',awayRaw=a['logo']?.toString()??'';
    final duplicate=homeRaw.isNotEmpty&&homeRaw==awayRaw;
    String logo(String provided,int? teamId){
      if(row['_provider']!='ESPN'&&teamId!=null&&teamId>0&&(duplicate||provided.isEmpty))return 'https://media.api-sports.io/football/teams/$teamId.png';
      if(duplicate)return '';
      return provided;
    }
    final competition=row['league'];
    final league=competition is Map?competition['name']?.toString()??'':'';
    if(duplicate)debugPrint('[VisionFootball] Fixture $id: API returned same crest URL for teams $homeId / $awayId; resolving by team ID');
    return VisionFootballFixture(id:id,home:home,away:away,homeLogo:logo(homeRaw,homeId),awayLogo:logo(awayRaw,awayId),homeId:homeId,awayId:awayId,league:league,leagueId:competition is Map?VisionFootballApi._number(competition['id']):null,updatedAt:observedAt??DateTime.now(),provider:row['_provider']=='ESPN'?'ESPN':'API-Football',kickoff:DateTime.fromMillisecondsSinceEpoch(stamp*1000,isUtc:true),homeGoals:hg,awayGoals:ag,status:status,minute:VisionFootballApi._number(st['elapsed']),extra:VisionFootballApi._number(st['extra']));
  }
  Map<String,dynamic> toFinalCache()=>{
    'id':id,'home':home,'away':away,'homeShort':homeShort,'awayShort':awayShort,
    'homeLogo':homeLogo,'awayLogo':awayLogo,'homeId':homeId,'awayId':awayId,
    'league':league,'leagueId':leagueId,'kickoff':kickoff.toIso8601String(),
    'updatedAt':updatedAt.toIso8601String(),'sourceUpdatedAt':sourceUpdatedAt?.toIso8601String(),
    'homeGoals':homeGoals,'awayGoals':awayGoals,'status':status,'provider':provider,
  };
  static VisionFootballFixture? fromFinalCache(Map row){
    final id=VisionFootballApi._number(row['id']),leagueId=VisionFootballApi._number(row['leagueId']);
    final kickoff=DateTime.tryParse(row['kickoff']?.toString()??''),updated=DateTime.tryParse(row['updatedAt']?.toString()??'');
    final hg=VisionFootballApi._number(row['homeGoals']),ag=VisionFootballApi._number(row['awayGoals']);
    final home=row['home']?.toString()??'',away=row['away']?.toString()??'',status=row['status']?.toString()??'';
    if(id==null||leagueId==null||kickoff==null||updated==null||hg==null||ag==null||home.isEmpty||away.isEmpty||!const {'FT','AET','PEN'}.contains(status))return null;
    return VisionFootballFixture(id:id,leagueId:leagueId,home:home,away:away,homeShort:row['homeShort']?.toString()??'',awayShort:row['awayShort']?.toString()??'',homeLogo:row['homeLogo']?.toString()??'',awayLogo:row['awayLogo']?.toString()??'',homeId:VisionFootballApi._number(row['homeId']),awayId:VisionFootballApi._number(row['awayId']),league:row['league']?.toString()??'',kickoff:kickoff,updatedAt:updated,sourceUpdatedAt:DateTime.tryParse(row['sourceUpdatedAt']?.toString()??''),homeGoals:hg,awayGoals:ag,status:status,provider:row['provider']?.toString()??'Football-Data.org');
  }
  static VisionFootballFixture? parseData(Map row,int leagueId){
    final h=row['homeTeam'],a=row['awayTeam'],score=row['score'],competition=row['competition'];
    if(h is! Map||a is! Map)return null;
    final id=VisionFootballApi._number(row['id']),kickoff=DateTime.tryParse(row['utcDate']?.toString()??'');
    final home=h['name']?.toString()??'',away=a['name']?.toString()??'';
    if(id==null||kickoff==null||home.isEmpty||away.isEmpty)return null;
    final status=switch(row['status']){'IN_PLAY'=>'LIVE','PAUSED'=>'HT','FINISHED'=>'FT','SUSPENDED'=>'SUSP','POSTPONED'=>'PST','CANCELLED'=>'CANC','AWARDED'=>'AWD','LIVE'=>'LIVE',_=>'NS'};
    final goals=score is Map?score['fullTime']:null;
    return VisionFootballFixture(id:-id,home:home,away:away,homeShort:h['shortName']?.toString()??'',awayShort:a['shortName']?.toString()??'',homeLogo:h['crest']?.toString()??'',awayLogo:a['crest']?.toString()??'',homeId:VisionFootballApi._number(h['id']),awayId:VisionFootballApi._number(a['id']),league:VisionFootballApi.leagues[leagueId]??(competition is Map?competition['name']?.toString()??'':''),leagueId:leagueId,updatedAt:DateTime.now(),sourceUpdatedAt:DateTime.tryParse(row['lastUpdated']?.toString()??''),kickoff:kickoff,homeGoals:goals is Map?VisionFootballApi._number(goals['home']):null,awayGoals:goals is Map?VisionFootballApi._number(goals['away']):null,status:status,minute:VisionFootballApi._number(row['minute']),extra:VisionFootballApi._number(row['injuryTime']),provider:'Football-Data.org');
  }
  static bool sameTeams(VisionFootballFixture a,VisionFootballFixture b){
    Set<String> names(String name,String short)=>{..._names(name),..._names(short)};
    return names(a.home,a.homeShort).intersection(names(b.home,b.homeShort)).isNotEmpty&&names(a.away,a.awayShort).intersection(names(b.away,b.awayShort)).isNotEmpty;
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
      'espanyol':['espanol','rcd espanyol','espanyol de barcelona','rcd espanyol de barcelona'],
      'alaves':['deportivo alaves','alaves cf'],
      'cadiz':['cadiz cf'],
      'sabadell':['ce sabadell fc','ce sabadell','cd sabadell','cd sabadell fc','sabadell fc'],
      'zaragoza':['real zaragoza'],
      'racing santander':['racing de santander','real racing club','racing club de santander'],
      'real valladolid':['valladolid'],
      'deportivo la coruna':['deportivo de la coruna','deportivo'],
      'sporting gijon':['sporting de gijon','sporting'],
      'al kholood':['al kholoud','al khulood','al khuloud','alkholood','alkholoud','al kholood club'],
      'al hilal':['alhilal','al hilal saudi','al hilal saudi fc','al hilal riyadh','al hilal sfc'],
    };
    yield* aliases[n]??aliases[simplified]??const <String>[];
    // Resolve known variants in either direction, without fuzzy matching unrelated teams.
    for(final entry in aliases.entries){
      if(entry.value.contains(n)||entry.value.contains(simplified)){
        yield entry.key;
        yield* entry.value.where((v)=>v.length>=4);
      }
    }
  }
  static String _matchReason(VisionFootballFixture f,String title,DateTime start,DateTime stop,{bool allowFinished=false}){
    final text=' ${normalize(title)} ';
    final homes={..._names(f.home),..._names(f.homeShort)};
    final aways={..._names(f.away),..._names(f.awayShort)};
    final hFound=homes.any((h)=>text.contains(' $h '));
    final aFound=aways.any((a)=>text.contains(' $a '));
    if(!hFound||!aFound)return !hFound&&!aFound?'No coinciden los equipos':!hFound?'No coincide el local: ${f.home}':'No coincide el visitante: ${f.away}';
    var both=false;
    for(final h in homes){
      for(final a in aways){
        if(h==a)continue;
        final hi=text.indexOf(' $h '),ai=text.indexOf(' $a ');
        if(hi>=0&&ai>=0&&(hi+h.length<ai||ai+a.length<hi)){both=true;break;}
      }
      if(both)break;
    }
    if(!both)return 'Nombres ambiguos o solapados';
    if(!f.live&&!(allowFinished&&f.finished))return 'Partido no activo';
    if(f.kickoff.isBefore(start.subtract(const Duration(minutes:40)))||f.kickoff.isAfter(start.add(const Duration(minutes:75)))||!f.kickoff.isBefore(stop))return 'Equipos coinciden, horario fuera de margen (${f.kickoff.difference(start).inMinutes} min respecto a la EPG)';
    return 'Coincidencia válida';
  }
  static String _report(List<VisionFootballFixture> fixtures,String title,DateTime start,DateTime stop,{bool allowFinished=false}){
    final matched=fixtures.where((f)=>_matchReason(f,title,start,stop,allowFinished:allowFinished)=='Coincidencia válida').map((f)=>f.id).toSet();
    final close=<String>[];
    for(final f in fixtures){
      final reason=_matchReason(f,title,start,stop,allowFinished:allowFinished);
      if(reason!='No coinciden los equipos')close.add('${f.home} - ${f.away} · ${VisionFootballApi._localTime(f.kickoff)}: $reason');
    }
    final result=matched.length==1?'Asociado correctamente':matched.length>1?'No asociado: varias coincidencias válidas':'No asociado: ninguna coincidencia válida';
    return '$title\nEPG: ${VisionFootballApi._localTime(start)} – ${VisionFootballApi._localTime(stop)}\n$result · ${fixtures.length} candidatos${close.isEmpty?'':'\n${close.join('\n')}'}';
  }
  static VisionFootballFixture? match(List<VisionFootballFixture> fixtures,String title,DateTime start,DateTime stop,{bool recordDiagnostic=true,bool allowFinished=false}){
    final matches=<int,VisionFootballFixture>{};
    for(final f in fixtures){
      if(_matchReason(f,title,start,stop,allowFinished:allowFinished)=='Coincidencia válida')matches[f.id]=f;
    }
    if(recordDiagnostic){
      VisionFootballApi._lastEpg=(title:title,start:start,stop:stop);
      VisionFootballApi._lastMatchReport=_report(fixtures,title,start,stop,allowFinished:allowFinished);
    }
    return matches.length==1?matches.values.single:null;
  }
}

class VisionFootballRound {
  const VisionFootballRound(this.league,this.round,this.season,this.games,this.updatedAt);
  final int league,season;
  final String round;
  final List<VisionFootballFixture> games;
  final DateTime updatedAt;
}
