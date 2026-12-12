import 'dart:convert';
import 'dart:async';
import 'dart:io';
import 'package:http/http.dart' as http;
import 'package:flutter/foundation.dart' show debugPrint;
import 'package:flutter/material.dart' show Color;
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
  static const favoritesPref='vision_iptv_football_leagues';
  static const lastLeaguePref='vision_iptv_football_last_league';
  static const leagues=<int,String>{140:'LaLiga EA Sports',2:'Champions League',39:'Premier League',78:'Bundesliga',135:'Serie A',61:'Ligue 1',40:'Championship',88:'Eredivisie',94:'Primeira Liga',71:'Brasileirão',1:'Mundial',4:'Eurocopa'};
  static const dataCodes=<int,String>{140:'PD',2:'CL',39:'PL',78:'BL1',135:'SA',61:'FL1',40:'ELC',88:'DED',94:'PPL',71:'BSA',1:'WC',4:'EC'};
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
    final i=rounds.indexWhere((r)=>r.season==round.season&&r.round==round.round);
    final next=i+delta;return i<0||next<0||next>=rounds.length?null:rounds[next];
  }
  static VisionFootballRound? retainedRound(VisionFootballRound round)=>_dataSeasonCache[round.league]?.where((r)=>r.season==round.season&&r.round==round.round).firstOrNull;
  static Future<List<int>> favoriteLeagues()async{
    final p=await SharedPreferences.getInstance();
    final saved=p.getStringList(favoritesPref);
    if(saved==null)return leagues.keys.toList();
    final ids=saved.map(int.tryParse).whereType<int>().where(leagues.containsKey).toSet().toList();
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
  static List<VisionFootballFixture> mergeLive(VisionFootballRound round)=>[for(final f in round.games) _mergeDataMatch(f,round.league)];
  static VisionFootballFixture _mergeDataMatch(VisionFootballFixture base,int league){
    final remembered=_withFinalResult(base);
    if(remembered.finished&&remembered.hasScore)return remembered;
    if(DateTime.now().isBefore(base.kickoff.subtract(const Duration(minutes:10))))return base;
    bool same(VisionFootballFixture f)=>f.leagueId==league&&f.kickoff.difference(base.kickoff).inMinutes.abs()<=20&&VisionFootballFixture.sameTeams(f,base);
    final data=_dataFallback.where(same).toList();
    final alternative=data.length==1?preferScore(base,data.single)??base:base;
    final primary={for(final f in _primaryHistory.values.where(same))f.id:f,for(final f in _finishedCache.values.where(same))f.id:f};
    if(primary.length!=1)return alternative;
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
    if(code==null)throw const VisionFootballError('Competición no disponible en Football-Data.org.');
    final cached=_dataRoundCache[league];
    if(cached!=null&&DateTime.now().difference(cached.updatedAt)<interval)return cached;
    final data=await _dataGet('competitions/$code/matches',{},active);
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
    if(!active())return;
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
  static final _detailCache=<int,VisionFootballMatchDetail>{};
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
        if(detail!=null&&detail.fixture.finished&&detail.hasData)_detailCache[detail.fixture.id]=detail;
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
    return matches.length==1?matches.single:null;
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
      final complete=cached.fixture.finished&&cached.hasData;
      if(age<interval||(!refresh&&complete)||(!refresh&&cached.fixture.finished&&age<const Duration(minutes:30))){
        report.add('Ficha desde caché: API-Football ID ${cached.fixture.id} · ${cached.events.length} incidencias, ${cached.statistics.length} equipos con estadísticas, ${cached.lineups.length} alineaciones. Sin consulta nueva.');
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
      int? id;
      if(cached!=null){id=cached.fixture.id;report.add('ID obtenido de la ficha almacenada: $id');}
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
        final result=detail.withPrevious(cached);
        _detailCache[id!]=result;
        if(_detailCache.length>300){
          final keys=_detailCache.keys.toList()..sort((a,b)=>_detailCache[b]!.fetchedAt.compareTo(_detailCache[a]!.fetchedAt));
          for(final key in keys.skip(300)){_detailCache.remove(key);}
        }
        if(result.fixture.finished){
          await _rememberFinalResults([result.fixture]);
          if(result.hasData)await _saveDetails();
        }else if(result.fixture.live){_primaryHistory[result.fixture.id]=result.fixture;}
        report.add('Ficha recibida: ${result.fixture.status} · ${result.fixture.scoreText} · ${result.events.length} incidencias, ${result.statistics.length} equipos con estadísticas, ${result.lineups.length} alineaciones.');
        return result;
      }
      throw const VisionFootballError('La API no ha devuelto detalles para este partido.');
    }on VisionFootballError catch(e){report.add('Resultado de la ficha: ${e.message}');rethrow;}
    catch(_){report.add('Error al procesar la ficha.');rethrow;}
    finally{_busy=false;_recordDetailReport(report);}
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

  static Future<VisionFootballFixture?> scoreForEvent(List<VisionFootballFixture> primary,String title,DateTime start,DateTime stop,VisionFootballFixture? prior,bool Function() active)async{
    if(!active())return null;
    await loadFinalResults();
    if(!active())return null;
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
    final relevant=<String,dynamic>{for(final key in ['fixture','teams','goals','league','score','events','statistics','lineups'])if(row.containsKey(key))key:row[key]};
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
      if(teamId!=null&&teamId>0&&(duplicate||provided.isEmpty))return 'https://media.api-sports.io/football/teams/$teamId.png';
      if(duplicate)return '';
      return provided;
    }
    final competition=row['league'];
    final league=competition is Map?competition['name']?.toString()??'':'';
    if(duplicate)debugPrint('[VisionFootball] Fixture $id: API returned same crest URL for teams $homeId / $awayId; resolving by team ID');
    return VisionFootballFixture(id:id,home:home,away:away,homeLogo:logo(homeRaw,homeId),awayLogo:logo(awayRaw,awayId),homeId:homeId,awayId:awayId,league:league,leagueId:competition is Map?VisionFootballApi._number(competition['id']):null,updatedAt:observedAt??DateTime.now(),kickoff:DateTime.fromMillisecondsSinceEpoch(stamp*1000,isUtc:true),homeGoals:hg,awayGoals:ag,status:status,minute:VisionFootballApi._number(st['elapsed']),extra:VisionFootballApi._number(st['extra']));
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
      'espanyol':['espanol','rcd espanyol'],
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
