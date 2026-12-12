import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../services/vision_football_api.dart';

class VisionGoalViewing {
  const VisionGoalViewing({required this.title,required this.start,required this.stop,required this.possiblyFootball});
  final String title;
  final DateTime start,stop;
  final bool possiblyFootball;
}

/// Mounted exclusively inside the IPTV player, never opens a route or takes focus.
/// One shared ESPN scoreboard per selected competition and date; no paid API calls.
class VisionGoalAlerts extends StatefulWidget {
  const VisionGoalAlerts({super.key,required this.eligible,required this.viewing});
  final bool Function() eligible;
  final VisionGoalViewing? Function() viewing;
  static const enabledPref='vision_football_goal_alerts',intervalPref='vision_football_goal_interval',durationPref='vision_football_goal_duration',excludePref='vision_football_goal_exclude',soundPref='vision_football_goal_sound',leaguesPref='vision_football_goal_leagues';
  static const soundTypePref='vision_football_goal_sound_type',volumePref='vision_football_goal_sound_volume';
  static final settingsChanged=ValueNotifier<int>(0);
  static String soundType(SharedPreferences p)=>p.getString(soundTypePref)=='chime'?'chime':'whistle';
  static int soundVolume(SharedPreferences p){final n=p.getInt(volumePref)??0;return n.clamp(0,2).toInt();}
  static Future<bool> playSound(String type,int volume)async{
    try{return await const MethodChannel('com.plezy/vision_goal_sound').invokeMethod<bool>('play',{'type':type,'volume':volume})==true;}catch(_){return false;}
  }
  static int intervalSeconds(SharedPreferences p){final n=p.getInt(intervalPref)??120;return const [30,60,120,180,300].contains(n)?n:120;}
  static int durationSeconds(SharedPreferences p){final n=p.getInt(durationPref)??6;return const [4,6,8,10].contains(n)?n:6;}
  static List<int> selectedLeagues(SharedPreferences p)=>(p.getStringList(leaguesPref)??const ['140','141']).map(int.tryParse).whereType<int>().where(VisionFootballApi.espnCodes.containsKey).toSet().toList();
  @override State<VisionGoalAlerts> createState()=>_VisionGoalAlertsState();
}

class _VisionGoalAlertsState extends State<VisionGoalAlerts>{
  Timer? _timer,_hide;
  bool _enabled=false,_exclude=true,_sound=false,_busy=false,_sessionActive=false;
  int _interval=120,_duration=6,_generation=0,_volume=0;
  String _soundType='whistle';
  List<int> _leagues=const [];
  final _boards=<String,List<VisionFootballFixture>>{};
  final _due=<String,DateTime>{};
  final _seen=<String,({int home,int away,bool finished})>{};
  final _queue=<VisionFootballFixture>[];
  VisionFootballFixture? _notice;
  String? _viewingKey;
  @override void initState(){super.initState();VisionGoalAlerts.settingsChanged.addListener(_configure);unawaited(_configure());}
  Future<void> _configure()async{
    final generation=++_generation;
    _enabled=false;_timer?.cancel();_timer=null;_reset();
    final p=await SharedPreferences.getInstance();
    if(!mounted||generation!=_generation)return;
    _enabled=(p.getBool(VisionGoalAlerts.enabledPref)??false)&&(p.getBool(VisionFootballApi.espnPref)??true);
    _exclude=p.getBool(VisionGoalAlerts.excludePref)??true;_sound=p.getBool(VisionGoalAlerts.soundPref)??false;
    _soundType=VisionGoalAlerts.soundType(p);_volume=VisionGoalAlerts.soundVolume(p);
    _interval=VisionGoalAlerts.intervalSeconds(p);_duration=VisionGoalAlerts.durationSeconds(p);
    _leagues=VisionGoalAlerts.selectedLeagues(p);
    if(_enabled&&_leagues.isNotEmpty){_timer=Timer.periodic(const Duration(seconds:5),(_)=>unawaited(_tick()));unawaited(_tick());}
  }
  void _reset(){
    _sessionActive=false;_due.clear();_seen.clear();_boards.clear();_queue.clear();_viewingKey=null;
    _hide?.cancel();_hide=null;
    if(_notice!=null&&mounted)setState(()=>_notice=null);
  }
  bool get _active=>mounted&&_enabled&&widget.eligible();
  String _key(VisionFootballFixture f)=>'${f.leagueId}:${f.id}';
  String _day(DateTime d)=>'${d.year}-${d.month}-${d.day}';
  String _viewKey(VisionGoalViewing? v)=>v==null?'': '${v.title}|${v.start.millisecondsSinceEpoch}';
  bool _safe(VisionFootballFixture f){
    if(!_active)return false;
    if(!_exclude)return true;
    final v=widget.viewing();if(v==null)return false;
    // Match the exact current programme before permitting any goal alert.
    final all=<VisionFootballFixture>[for(final b in _boards.values)...b];
    final current=VisionFootballFixture.match(all,v.title,v.start,v.stop,allowFinished:true,recordDiagnostic:false);
    if(current!=null)return _key(current)!=_key(f);
    // If a sporting programme cannot be matched with confidence, do not
    // announce any goals. No guess based on a channel name alone.
    if(v.possiblyFootball)return false;
    return VisionFootballFixture.match([f],v.title,v.start,v.stop,allowFinished:true,recordDiagnostic:false)==null;
  }
  Future<void> _tick()async{
    if(!_active){
      if(_sessionActive){_generation++;_reset();}
      return;
    }
    if(_busy)return;
    final view=widget.viewing();
    if(_exclude&&view==null){if(_sessionActive){_generation++;_reset();}return;}
    final viewKey=_viewKey(view);
    if(viewKey!=_viewingKey){_viewingKey=viewKey;_queue.clear();_hide?.cancel();if(_notice!=null&&mounted)setState(()=>_notice=null);}
    if(_notice!=null&&!_safe(_notice!)){_hide?.cancel();setState(()=>_notice=null);}
    _sessionActive=true;_busy=true;
    final generation=_generation;
    bool valid()=>_active&&generation==_generation;
    try{
      final now=DateTime.now().toUtc(),today=DateTime.utc(now.year,now.month,now.day);
      final days=[today,if(now.hour<4)today.subtract(const Duration(days:1))];
      final keys=<String>{for(final league in _leagues)for(final day in days)'$league:${_day(day)}'};
      _boards.removeWhere((k,_)=>!keys.contains(k));_due.removeWhere((k,_)=>!keys.contains(k));
      final newGoals=<VisionFootballFixture>[];
      for(final league in _leagues){
        for(final day in days){
          if(!valid())return;
          final key='$league:${_day(day)}';
          if(_due[key]?.isAfter(now)==true)continue;
          try{
            final games=await VisionFootballApi.goalAlertFixtures(league,day,valid);
            if(!valid())return;
            _boards[key]=games;
            // An initial read establishes the day's baseline. Empty or idle
            // calendars are rechecked only every 30 minutes, or just before
            // the next scheduled kickoff; live matches use the chosen rate.
            final baseline=<String>{for(final f in games)if(_seen.containsKey(_key(f)))_key(f)};
            for(final f in games){
              final k=_key(f),old=_seen[k];
              if(!f.hasScore&&!f.finished&&!f.live){_seen.putIfAbsent(k,()=>(home:0,away:0,finished:false));continue;}
              if(!f.hasScore)continue;
              final h=f.homeGoals!,a=f.awayGoals!;
              if(old!=null&&!old.finished&&baseline.contains(k)&&(f.live||f.finished)&&h>=old.home&&a>=old.away&&(h>old.home||a>old.away)){
                // Never announce a historical game from a newly loaded board.
                if(now.difference(f.kickoff).inMinutes>=0&&now.difference(f.kickoff).inMinutes<=180)newGoals.add(f);
              }
              _seen[k]=(home:old==null||h>old.home?h:old.home,away:old==null||a>old.away?a:old.away,finished:f.finished||old?.finished==true);
            }
            final playing=games.any((f)=>f.live||!f.finished&&f.status=='NS'&&now.difference(f.kickoff).inMinutes>=-10&&now.difference(f.kickoff).inMinutes<=180);
            var next=now.add(Duration(seconds:playing?_interval:1800));
            for(final f in games.where((f)=>!f.finished&&f.status=='NS'&&f.kickoff.isAfter(now))){
              final start=f.kickoff.subtract(const Duration(minutes:5));
              if(start.isAfter(now)&&start.isBefore(next))next=start;
            }
            _due[key]=next;
          }on VisionFootballError{
            _due[key]=now.add(const Duration(minutes:5));
            // No replay of missed goals after an unsuccessful poll.
            for(final f in _boards[key]??const <VisionFootballFixture>[]){_seen.remove(_key(f));}
          }
        }
      }
      if(!valid())return;
      // Suppression is evaluated against every selected board, not only the
      // league which returned the goal, and again before displaying it.
      for(final f in newGoals){if(_safe(f)&&_queue.length<5)_queue.add(f);}
      _seen.removeWhere((k,_)=>!_boards.values.any((b)=>b.any((f)=>_key(f)==k)));
      _showNext();
    }catch(_){if(valid()){_seen.clear();_due.clear();for(final k in _boards.keys)_due[k]=DateTime.now().add(const Duration(minutes:5));}}
    finally{_busy=false;}
  }
  void _showNext(){
    if(!mounted||_notice!=null||!_active)return;
    while(_queue.isNotEmpty){
      final f=_queue.removeAt(0);if(!_safe(f))continue;
      setState(()=>_notice=f);
      if(_sound)unawaited(VisionGoalAlerts.playSound(_soundType,_volume));
      _hide?.cancel();_hide=Timer(Duration(seconds:_duration),(){if(mounted){setState(()=>_notice=null);_showNext();}});
      return;
    }
  }
  @override void dispose(){_generation++;VisionGoalAlerts.settingsChanged.removeListener(_configure);_timer?.cancel();_hide?.cancel();super.dispose();}
  Widget _crest(String url)=>SizedBox(width:27,height:27,child:url.startsWith('http')?Image.network(url.replaceFirst('http:','https:'),fit:BoxFit.contain,errorBuilder:(_,__,___)=>const Icon(Icons.shield_outlined,color:Colors.white54,size:20)):const Icon(Icons.shield_outlined,color:Colors.white54,size:20));
  Widget _team(String name,String logo)=>Expanded(child:Column(mainAxisSize:MainAxisSize.min,children:[_crest(logo),const SizedBox(height:3),Text(name,maxLines:1,overflow:TextOverflow.ellipsis,textAlign:TextAlign.center,style:const TextStyle(color:Colors.white,fontSize:10,fontWeight:FontWeight.w500))]));
  @override Widget build(BuildContext context){
    final f=_notice;
    if(f==null||!_safe(f))return const SizedBox.shrink();
    return IgnorePointer(child:Container(width:260,padding:const EdgeInsets.fromLTRB(11,8,11,8),decoration:BoxDecoration(color:const Color(0xEB151A22),border:Border.all(color:Colors.white24),borderRadius:BorderRadius.circular(9)),child:Column(mainAxisSize:MainAxisSize.min,children:[
      Row(children:[const Icon(Icons.sports_soccer,size:15,color:Color(0xFF81C784)),const SizedBox(width:5),Text('¡GOL!${f.minute==null?'':' · ${f.clock}'}',style:const TextStyle(color:Color(0xFF81C784),fontSize:12,fontWeight:FontWeight.bold)),const SizedBox(width:6),Expanded(child:Text(f.league,maxLines:1,overflow:TextOverflow.ellipsis,textAlign:TextAlign.end,style:const TextStyle(color:Colors.white60,fontSize:10)))]),
      const SizedBox(height:6),
      Row(children:[_team(f.home,f.homeLogo),Text(f.scoreText,style:const TextStyle(color:Colors.white,fontSize:23,fontWeight:FontWeight.w800)),_team(f.away,f.awayLogo)]),
    ])));
  }
}
