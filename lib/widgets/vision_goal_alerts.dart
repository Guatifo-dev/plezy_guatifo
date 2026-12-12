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

/// The active screen supplies its actual viewing context, never the focused EPG card.
class VisionGoalContext {
  const VisionGoalContext(this.scope,{this.viewing,this.requiresViewing=false});
  const VisionGoalContext.blocked():scope='',viewing=null,requiresViewing=true;
  final String scope;
  final VisionGoalViewing? viewing;
  final bool requiresViewing;
  String get key=>'$scope|$requiresViewing|${viewing?.title}|${viewing?.start.millisecondsSinceEpoch}';
}

class _GoalRootObserver extends NavigatorObserver {
  final _routes=<Route<dynamic>>[];
  @override void didPush(Route<dynamic> route,Route<dynamic>? previousRoute){_routes.remove(route);_routes.add(route);}
  @override void didPop(Route<dynamic> route,Route<dynamic>? previousRoute){_routes.remove(route);}
  @override void didRemove(Route<dynamic> route,Route<dynamic>? previousRoute){_routes.remove(route);}
  @override void didReplace({Route<dynamic>? newRoute,Route<dynamic>? oldRoute}){
    final i=oldRoute==null?-1:_routes.indexOf(oldRoute);if(i>=0){if(newRoute==null){_routes.removeAt(i);}else{_routes[i]=newRoute;}}
    else if(newRoute!=null){_routes.add(newRoute);}
  }
  bool allows(ModalRoute<dynamic> route){
    if(_routes.isEmpty)return false;
    final top=_routes.last;
    if(top is PopupRoute<dynamic>)return false;
    return identical(top,route)||top.isFirst;
  }
}

/// Explicit screen registration avoids guessing from anonymous route names.
/// Only the root overlay polls ESPN; covered or offstage surfaces cannot claim it.
class VisionGoalSurface {
  static final _rootObserver=_GoalRootObserver();
  static NavigatorObserver get rootObserver=>_rootObserver;
  static final _surfaces=<Object,({int priority,BuildContext context,VisionGoalContext? Function() resolve})>{};
  static void register(Object owner,BuildContext context,int priority,VisionGoalContext? Function() resolve){
    _surfaces[owner]=(priority:priority,context:context,resolve:resolve);
  }
  static void unregister(Object owner)=>_surfaces.remove(owner);
  static VisionGoalContext? current(){
    final entries=_surfaces.values.toList()..sort((a,b)=>b.priority.compareTo(a.priority));
    for(final e in entries){
      if(!e.context.mounted)continue;
      try{
        final route=ModalRoute.of(e.context);
        if(route==null||!route.isCurrent||!_rootObserver.allows(route)||!TickerMode.of(e.context))continue;
        final v=e.resolve();if(v!=null)return v;
      }catch(_){return const VisionGoalContext.blocked();}
    }
    return null;
  }
}

/// One root overlay and one shared ESPN scoreboard session across the app.
class VisionGoalAlerts extends StatefulWidget {
  const VisionGoalAlerts({super.key});
  static const scopesPref='vision_football_goal_scopes';
  static const scopes=<String,String>{
    'iptv':'IPTV a pantalla completa','epg':'Guías EPG','discover':'Discover',
    'browse':'Navegación por películas y series','playback':'Reproducción de películas y series',
  };
  static Set<String> selectedScopes(SharedPreferences p)=>(p.getStringList(scopesPref)??const ['iptv']).where(scopes.containsKey).toSet();
  static const enabledPref='vision_football_goal_alerts',intervalPref='vision_football_goal_interval',durationPref='vision_football_goal_duration',excludePref='vision_football_goal_exclude',soundPref='vision_football_goal_sound',leaguesPref='vision_football_goal_leagues';
  static const soundTypePref='vision_football_goal_sound_type',volumePref='vision_football_goal_sound_volume';
  static final settingsChanged=ValueNotifier<int>(0);
  static final _diagnosticHistory=<String>[];
  static String _diagnosticState='Inicializando';
  static String _diagnosticMatch='Sin evaluar';
  static String _diagnosticNext='Sin consulta prevista';
  static String _diagnosticLast='Sin consultas';
  static int _diagnosticMatches=0,_diagnosticGoals=0,_diagnosticShown=0,_diagnosticDropped=0;
  static String _stamp(DateTime at)=>at.toLocal().toString().substring(0,19);
  static void _log(String message){
    final entry='${_stamp(DateTime.now())} · $message';
    _diagnosticHistory.add(entry);
    if(_diagnosticHistory.length>500)_diagnosticHistory.removeAt(0);
    debugPrint('VisionGoalAlerts: $entry');
  }
  static void _state(String state){
    if(_diagnosticState==state)return;
    _diagnosticState=state;_log('Estado: $state');
  }
  static void _match(String state){
    if(_diagnosticMatch==state)return;
    _diagnosticMatch=state;_log('Antispoiler: $state');
  }
  static String get diagnostic=>[
    'Estado: $_diagnosticState',
    'Identificación: $_diagnosticMatch',
    'Última consulta: $_diagnosticLast',
    'Próxima consulta: $_diagnosticNext',
    'Partidos en marcadores: $_diagnosticMatches',
    'Goles detectados: $_diagnosticGoals · Avisos mostrados: $_diagnosticShown · Descartados: $_diagnosticDropped',
    'Historial de esta sesión (máximo 500 entradas, más recientes primero)',
    ..._diagnosticHistory.reversed,
  ].join('\n');
  static void clearDiagnostic(){
    _diagnosticHistory.clear();_diagnosticGoals=0;_diagnosticShown=0;_diagnosticDropped=0;
    _log('Historial y contadores reiniciados');
  }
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

class _VisionGoalAlertsState extends State<VisionGoalAlerts> with WidgetsBindingObserver{
  Timer? _timer,_hide,_surfaceTimer;
  Set<String> _scopes=const {};
  VisionGoalContext? _surface;
  bool _foreground=true;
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
  @override void initState(){super.initState();WidgetsBinding.instance.addObserver(this);_foreground=WidgetsBinding.instance.lifecycleState==null||WidgetsBinding.instance.lifecycleState==AppLifecycleState.resumed;VisionGoalAlerts.settingsChanged.addListener(_configure);unawaited(_configure());}
  @override void didChangeAppLifecycleState(AppLifecycleState state){_foreground=state==AppLifecycleState.resumed;_syncSurface();}
  void _syncSurface(){
    if(!mounted)return;
    final next=_foreground&&_enabled?VisionGoalSurface.current():null;
    if(next?.key!=_surface?.key){_discardQueue('Cambio de pantalla o programa');_surface=next;_hide?.cancel();if(_notice!=null)setState(()=>_notice=null);}
    else{_surface=next;}
  }
  Future<void> _configure()async{
    final generation=++_generation;
    _enabled=false;_timer?.cancel();_timer=null;_surfaceTimer?.cancel();_surfaceTimer=null;_surface=null;_reset();
    final p=await SharedPreferences.getInstance();
    if(!mounted||generation!=_generation)return;
    _enabled=(p.getBool(VisionGoalAlerts.enabledPref)??false)&&(p.getBool(VisionFootballApi.espnPref)??true);
    _exclude=p.getBool(VisionGoalAlerts.excludePref)??true;_sound=p.getBool(VisionGoalAlerts.soundPref)??false;
    _soundType=VisionGoalAlerts.soundType(p);_volume=VisionGoalAlerts.soundVolume(p);
    _interval=VisionGoalAlerts.intervalSeconds(p);_duration=VisionGoalAlerts.durationSeconds(p);
    _leagues=VisionGoalAlerts.selectedLeagues(p);_scopes=VisionGoalAlerts.selectedScopes(p);
    VisionGoalAlerts._state(!_enabled?'Avisos o ESPN desactivados':_leagues.isEmpty?'Sin competiciones seleccionadas':_scopes.isEmpty?'Sin pantallas seleccionadas':'Configurado');
    VisionGoalAlerts._log('Configuración: competiciones ${_leagues.map(_leagueName).join(", ")} · pantallas ${_scopes.join(", ")} · intervalo $_interval s · antiespoiler $_exclude');
    if(_enabled&&_leagues.isNotEmpty&&_scopes.isNotEmpty){_syncSurface();_surfaceTimer=Timer.periodic(const Duration(milliseconds:250),(_)=>_syncSurface());_timer=Timer.periodic(const Duration(seconds:5),(_)=>unawaited(_tick()));unawaited(_tick());}
  }
  void _discardQueue(String reason){
    for(final f in _queue){_drop(f,reason);}
    _queue.clear();
  }
  String _leagueName(int league)=>VisionFootballApi.leagues[league]??'$league';
  String _describe(VisionFootballFixture f)=>'${f.home} - ${f.away} · ${f.scoreText} · ${f.league} · id ${f.id}';
  void _drop(VisionFootballFixture f,String reason){
    VisionGoalAlerts._diagnosticDropped++;
    VisionGoalAlerts._log('DESCARTADO: ${_describe(f)} · $reason');
  }
  void _reset(){
    _discardQueue('Reconfiguración');
    _sessionActive=false;_due.clear();_seen.clear();_boards.clear();_viewingKey=null;
    VisionGoalAlerts._diagnosticNext='Sin consulta prevista';VisionGoalAlerts._diagnosticMatches=0;
    _hide?.cancel();_hide=null;
    if(_notice!=null&&mounted)setState(()=>_notice=null);
  }
  void _pause(){
    // Preserve scheduled ESPN reads across route changes; discard stale goal
    // baselines so a returning user never receives missed goals as new.
    _discardQueue('Seguimiento suspendido');
    _sessionActive=false;_seen.clear();_viewingKey=null;
    VisionGoalAlerts._log('Seguimiento suspendido: se descarta la referencia anterior para no anunciar goles atrasados');
    _hide?.cancel();_hide=null;
    if(_notice!=null&&mounted)setState(()=>_notice=null);
  }
  bool get _active=>mounted&&_foreground&&_enabled&&_surface!=null&&_scopes.contains(_surface!.scope);
  String _key(VisionFootballFixture f)=>'${f.leagueId}:${f.id}';
  String _day(DateTime d)=>'${d.year}-${d.month}-${d.day}';
  String _viewKey(VisionGoalViewing? v)=>v==null?'': '${v.title}|${v.start.millisecondsSinceEpoch}';
  VisionFootballFixture? _currentMatch(VisionGoalViewing v){
    final all=<VisionFootballFixture>[for(final b in _boards.values)...b];
    return VisionFootballFixture.match(all,v.title,v.start,v.stop,allowFinished:true,recordDiagnostic:false);
  }
  String? _suppression(VisionFootballFixture f){
    if(!_active)return 'Pantalla no habilitada o aplicación inactiva';
    if(!_exclude)return null;
    final v=_surface?.viewing;
    if(v==null)return _surface?.requiresViewing==false?null:'Sin EPG válida del programa en reproducción';
    final current=_currentMatch(v);
    if(current!=null)return _key(current)!=_key(f)?null:'Coincide con partido en reproducción: ${_describe(current)} · EPG: ${v.title}';
    if(v.possiblyFootball)return 'Posible fútbol sin identificación segura: ${v.title}';
    return VisionFootballFixture.match([f],v.title,v.start,v.stop,allowFinished:true,recordDiagnostic:false)==null?null:'Coincidencia directa con programa: ${v.title}';
  }
  bool _safe(VisionFootballFixture f)=>_suppression(f)==null;
  void _reportIdentification(){
    if(!_exclude){VisionGoalAlerts._match('Protección desactivada');return;}
    final v=_surface?.viewing;
    if(v==null){VisionGoalAlerts._match(_surface?.requiresViewing==true?'Sin EPG válida; avisos bloqueados':'No se requiere identificar un partido');return;}
    final m=_currentMatch(v);
    VisionGoalAlerts._match(m!=null?'EPG: ${v.title} · identificado: ${_describe(m)}': 'EPG: ${v.title} · ${v.possiblyFootball?"Posible fútbol sin coincidencia; todos los avisos bloqueados":"No identificado como fútbol; avisos permitidos"}');
  }
  Future<void> _tick()async{
    _syncSurface();
    if(!_active){
      VisionGoalAlerts._state(!_foreground?'Aplicación en segundo plano':_surface==null?'Sin pantalla activa identificada':_surface!.scope.isEmpty?'Pantalla o estado temporalmente bloqueado':'Pantalla no seleccionada: ${_surface!.scope}');
      if(_sessionActive){_generation++;_pause();}
      return;
    }
    if(_busy)return;
    final view=_surface?.viewing;
    if(_exclude&&view==null&&_surface?.requiresViewing==true){VisionGoalAlerts._state('Bloqueado: sin EPG válida en ${_surface!.scope}');_reportIdentification();if(_sessionActive){_generation++;_pause();}return;}
    VisionGoalAlerts._state('Activo · ${_surface!.scope}');
    final viewKey=_viewKey(view);
    if(viewKey!=_viewingKey){_viewingKey=viewKey;_discardQueue('Cambio del programa en reproducción');_hide?.cancel();if(_notice!=null&&mounted)setState(()=>_notice=null);}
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
            VisionGoalAlerts._diagnosticLast='${VisionGoalAlerts._stamp(DateTime.now())} · ${_leagueName(league)} · ${games.length} partidos';
            VisionGoalAlerts._log('ESPN lectura correcta (red o caché compartida): ${_leagueName(league)} · ${_day(day)} · ${games.length} partidos · ${games.where((f)=>f.live).length} en directo');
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
                if(now.difference(f.kickoff).inMinutes>=0&&now.difference(f.kickoff).inMinutes<=180){
                  newGoals.add(f);VisionGoalAlerts._diagnosticGoals++;
                  VisionGoalAlerts._log('GOL DETECTADO: ${_describe(f)} · anterior ${old.home}-${old.away}');
                }else{VisionGoalAlerts._log('Cambio fuera de ventana de 180 min: ${_describe(f)}');}
              }
              if(old==null&&(f.live||h>0||a>0))VisionGoalAlerts._log('Referencia inicial sin aviso: ${_describe(f)}');
              else if(old!=null&&(h<old.home||a<old.away))VisionGoalAlerts._log('Corrección a la baja sin aviso: ${_describe(f)} · anterior ${old.home}-${old.away}');
              _seen[k]=(home:old==null||h>old.home?h:old.home,away:old==null||a>old.away?a:old.away,finished:f.finished||old?.finished==true);
            }
            final playing=games.any((f)=>f.live||!f.finished&&f.status=='NS'&&now.difference(f.kickoff).inMinutes>=-10&&now.difference(f.kickoff).inMinutes<=180);
            var next=now.add(Duration(seconds:playing?_interval:1800));
            for(final f in games.where((f)=>!f.finished&&f.status=='NS'&&f.kickoff.isAfter(now))){
              final start=f.kickoff.subtract(const Duration(minutes:5));
              if(start.isAfter(now)&&start.isBefore(next))next=start;
            }
            _due[key]=next;
          }on VisionFootballError catch(e){
            VisionGoalAlerts._diagnosticLast='${VisionGoalAlerts._stamp(DateTime.now())} · ${_leagueName(league)} · ERROR';
            VisionGoalAlerts._log('ERROR ESPN ${_leagueName(league)}: ${e.message} · siguiente intento en 5 minutos');
            _due[key]=now.add(const Duration(minutes:5));
            // No replay of missed goals after an unsuccessful poll.
            for(final f in _boards[key]??const <VisionFootballFixture>[]){_seen.remove(_key(f));}
          }
        }
      }
      if(!valid())return;
      // Suppression is evaluated against every selected board, not only the
      // league which returned the goal, and again before displaying it.
      VisionGoalAlerts._diagnosticMatches=_boards.values.fold<int>(0,(n,b)=>n+b.length);
      final due=_due.values.toList()..sort();
      VisionGoalAlerts._diagnosticNext=due.isEmpty?'Sin consulta prevista':VisionGoalAlerts._stamp(due.first);
      _reportIdentification();
      for(final f in newGoals){
        final reason=_suppression(f);
        if(reason!=null){_drop(f,reason);}
        else if(_queue.length>=5){_drop(f,'Cola de avisos llena');}
        else{_queue.add(f);VisionGoalAlerts._log('En cola: ${_describe(f)}');}
      }
      _seen.removeWhere((k,_)=>!_boards.values.any((b)=>b.any((f)=>_key(f)==k)));
      _showNext();
    }catch(e){if(valid()){VisionGoalAlerts._log('ERROR de seguimiento: $e');_seen.clear();_due.clear();for(final k in _boards.keys)_due[k]=DateTime.now().add(const Duration(minutes:5));}}
    finally{_busy=false;}
  }
  void _showNext(){
    _syncSurface();
    if(!mounted||_notice!=null||!_active)return;
    while(_queue.isNotEmpty){
      final f=_queue.removeAt(0);final reason=_suppression(f);if(reason!=null){_drop(f,reason);continue;}
      setState(()=>_notice=f);
      VisionGoalAlerts._diagnosticShown++;
      VisionGoalAlerts._log('AVISO MOSTRADO: ${_describe(f)} · ${_surface?.scope}');
      if(_sound)unawaited(VisionGoalAlerts.playSound(_soundType,_volume).then((ok){VisionGoalAlerts._log('Sonido ${ok?"reproducido":"fallido"}: ${_describe(f)}');}));
      _hide?.cancel();_hide=Timer(Duration(seconds:_duration),(){if(mounted){setState(()=>_notice=null);_showNext();}});
      return;
    }
  }
  @override void dispose(){_generation++;WidgetsBinding.instance.removeObserver(this);VisionGoalAlerts.settingsChanged.removeListener(_configure);_timer?.cancel();_surfaceTimer?.cancel();_hide?.cancel();super.dispose();}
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
