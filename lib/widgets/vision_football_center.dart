import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_svg/flutter_svg.dart';
import '../services/vision_football_api.dart';
import 'vision_football_match_detail.dart';
import '../screens/livetv/vision_iptv_screen.dart';

/// App-level results overlay. No timers initiate API traffic: refreshes are
/// explicit and competition navigation is debounced.
class VisionFootballCenter extends StatefulWidget {
  const VisionFootballCenter({super.key,required this.allowTune,this.canTuneChannel});
  final bool allowTune;
  final bool Function(VisionDiscoverChannel)? canTuneChannel;
  static final visibility=ValueNotifier<bool>(false);
  static bool get isOpen=>visibility.value;
  static bool closingToChannel=false;
  static Future<VisionDiscoverChannel?> open(BuildContext context,{required bool allowTune,bool Function(VisionDiscoverChannel)? canTuneChannel})async{
    if(isOpen)return null;
    final origin=FocusManager.instance.primaryFocus;
    final navigator=Navigator.of(context,rootNavigator:true);
    final route=DialogRoute<VisionDiscoverChannel>(context:context,barrierColor:Colors.black54,
      builder:(_)=>VisionFootballCenter(allowTune:allowTune,canTuneChannel:canTuneChannel));
    closingToChannel=false;
    visibility.value=true;
    try{
      final channel=await navigator.push(route);
      closingToChannel=channel!=null;
      // The pop result precedes the reverse transition and root focus
      // exclusion being lifted. Keep the underlying selection frozen until
      // the dialog's overlay is actually removed.
      await route.completed;
      return channel;
    }finally{
      visibility.value=false;
      if(!closingToChannel){
        WidgetsBinding.instance.addPostFrameCallback((_){
          final ctx=origin?.context;
          if(!isOpen&&origin!=null&&ctx!=null&&ctx.mounted&&origin.canRequestFocus&&
            (ModalRoute.of(ctx)?.isCurrent??true))origin.requestFocus();
        });
        WidgetsBinding.instance.ensureVisualUpdate();
      }
    }
  }
  static Future<void> configureFavorites(BuildContext context)async{
    final initial=await VisionFootballApi.favoriteLeagues();
    if(!context.mounted)return;
    final selected=initial.toSet();
    final saved=await showDialog<bool>(context:context,builder:(ctx)=>StatefulBuilder(builder:(ctx,refresh)=>AlertDialog(
      title:const Text('Competiciones favoritas'),
      content:SizedBox(width:480,height:330,child:ListView(children:[
        for(final e in VisionFootballApi.leagues.entries)CheckboxListTile(autofocus:e.key==initial.first,value:selected.contains(e.key),title:Text(e.value),onChanged:(v)=>refresh((){if(v==true){selected.add(e.key);}else{selected.remove(e.key);}})),
      ])),
      actions:[TextButton(onPressed:()=>Navigator.pop(ctx,false),child:const Text('Cancelar')),FilledButton(onPressed:selected.isEmpty?null:()=>Navigator.pop(ctx,true),child:const Text('Guardar'))],
    )));
    if(saved==true)await VisionFootballApi.saveFavoriteLeagues(VisionFootballApi.leagues.keys.where(selected.contains).toList());
  }
  @override State<VisionFootballCenter> createState()=>_VisionFootballCenterState();
}

class _VisionFootballCenterState extends State<VisionFootballCenter>{
  final _focus=FocusNode();
  final _scroll=ScrollController();
  static const _matchExtent=48.0;
  VisionIptvMenuColors _colors=visionIptvMenuColors;
  List<int> _leagues=const [];
  List<VisionDiscoverSport> _tv=const [];
  int _leagueIndex=0,_index=-3,_generation=0;
  bool _loading=true,_enabled=false;
  String _message='';
  VisionFootballRound? _round;
  Timer? _debounce,_clock;
  bool _selectDown=false,_detailsOpen=false,_tvFocus=false;
  List<VisionFootballFixture> get _games=>_round==null?const []:VisionFootballApi.mergeLive(_round!);
  int? get _league=>_leagues.isEmpty?null:_leagues[_leagueIndex];
  @override void initState(){
    super.initState();
    unawaited(_initialize());
    unawaited(_loadMenuColors());
    _clock=Timer.periodic(const Duration(seconds:15),(_){if(mounted)setState((){});});
  }
  Future<void> _loadMenuColors()async{
    final colors=await loadVisionIptvMenuColors();
    if(mounted)setState(()=>_colors=colors);
  }
  Future<void> _initialize()async{
    try{
      final dataKey=await VisionFootballApi.readDataKey();
      final leagues=await VisionFootballApi.favoriteLeagues();
      final espn=await VisionFootballApi.espnEnabled();
      final last=await VisionFootballApi.lastLeague();
      if(!mounted)return;
      setState((){
        _enabled=dataKey.isNotEmpty||espn;
        _leagues=leagues;
        _leagueIndex=leagues.contains(last)?leagues.indexOf(last):0;
        _loading=false;
        if(!_enabled)_message='Introduce la clave de Football-Data.org en Ajustes IPTV → Deportes → Marcadores de fútbol.';
      });
      if(_enabled){
        unawaited(_loadTv());
        await _load();
      }
    }catch(_){if(mounted)setState((){_loading=false;_message='No se pudo abrir el centro de resultados.';});}
  }
  Future<void> _loadTv()async{
    try{
      final sports=await loadVisionDiscoverSports(ignoreCompetitionFilter:true,selectedSports:const {'futbol'});
      if(mounted)setState(()=>_tv=sports.where((e)=>VisionFootballFixture.normalize(e.sport)=='futbol').toList());
    }catch(_){}
  }
  VisionDiscoverSport? _broadcast(VisionFootballFixture game){
    if(!widget.allowTune||!game.live)return null;
    final matches=_tv.where((e)=>e.live&&VisionFootballFixture.match([game],epgPlainText(e.channel.programme),e.channel.start!,e.channel.stop!,recordDiagnostic:false)!=null).toList();
    final eligible=matches.where((e)=>widget.canTuneChannel?.call(e.channel)??true).toList();
    return eligible.length==1?eligible.single:null;
  }
  void _tune(VisionFootballFixture game){
    final tv=_broadcast(game);if(tv==null||!mounted||_detailsOpen)return;
    Navigator.pop(context,tv.channel);
  }
  Future<void> _load({bool keepRound=false})async{
    final league=_league;
    if(!_enabled||league==null||!mounted)return;
    final generation=++_generation;
    bool active()=>mounted&&generation==_generation&&_league==league&&ModalRoute.of(context)?.isCurrent==true;
    final selected=keepRound?_round:null;
    setState((){_round=selected??VisionFootballApi.cachedRound(league);_loading=true;_message='';});
    try{
      await VisionFootballApi.rememberLeague(league);
      if(!active())return;
      final data=selected!=null&&VisionFootballApi.isEspnRound(selected)?await VisionFootballApi.refreshEspnRound(selected,active):await VisionFootballApi.currentRound(league,active);
      if(active())setState((){_round=selected==null?data:VisionFootballApi.retainedRound(selected)??data;_message=_round!.games.isEmpty?'No hay partidos disponibles en esta jornada.':'';});
      // Only explicit open, refresh or competition selection can recover
      // historical scores; cached matchday navigation remains network-free.
      if(active()&&_round!=null){
        await VisionFootballApi.recoverFinals(_round!,active);
        if(active())setState((){});
      }
      // Only a deliberate opening/refresh/league selection may use live quota.
      // The clock timer below never makes requests.
      if(active()&&!VisionFootballApi.isEspnRound(data)&&data.games.any((f)=>!f.finished&&DateTime.now().difference(f.kickoff).inMinutes>=-10&&DateTime.now().difference(f.kickoff).inMinutes<=180)){
        final settings=await VisionFootballApi.settings();
        if(settings.enabled&&active()){await VisionFootballApi.liveFixtures(active);if(active())setState((){});}
      }
      if(active()&&_round!=null){await VisionFootballApi.refreshEspnMissing(_round!,active);if(active())setState((){});}
    }on VisionFootballError catch(e){
      if(active())setState(()=>_message=e.message);
    }catch(_){
      if(active())setState(()=>_message='No se pudo obtener la jornada.');
    }finally{
      if(mounted&&generation==_generation)setState(()=>_loading=false);
    }
  }
  void _changeLeague(int delta){
    if(!_enabled||_leagues.length<2)return;
    _debounce?.cancel();
    _generation++;
    setState((){_leagueIndex=(_leagueIndex+delta+_leagues.length)%_leagues.length;_index=-3;_tvFocus=false;_round=VisionFootballApi.cachedRound(_league!);_message='';_loading=true;});
    if(_scroll.hasClients)_scroll.jumpTo(0);
    _debounce=Timer(const Duration(milliseconds:700),()=>unawaited(_load()));
  }
  Future<void> _changeRound(int delta)async{
    final round=_round;if(round==null||_loading)return;
    final next=VisionFootballApi.adjacentRound(round,delta);
    if(next!=null){setState((){_round=next;_index=-2;_message='';});if(_scroll.hasClients)_scroll.jumpTo(0);return;}
    if(!VisionFootballApi.canLoadEspnRound(round,delta))return;
    final generation=++_generation;
    bool active()=>mounted&&generation==_generation&&_league==round.league&&ModalRoute.of(context)?.isCurrent==true;
    setState((){_loading=true;_index=-2;_message='';});
    try{final data=await VisionFootballApi.loadEspnAdjacent(round,delta,active);if(active()){setState((){_round=data;_message=data.games.isEmpty?'No hay partidos en estas fechas.':'';});if(_scroll.hasClients)_scroll.jumpTo(0);}}
    on VisionFootballError catch(e){if(active())setState(()=>_message=e.message);}
    catch(_){if(active())setState(()=>_message='No se pudo obtener la jornada.');}
    finally{if(mounted&&generation==_generation)setState(()=>_loading=false);}
  }
  void _move(int delta){
    final options=[-1,-3,if(_round!=null)-2,for(var i=0;i<_games.length;i++)i];
    final current=options.indexOf(_index);
    setState((){_tvFocus=false;_index=options[(current<0?0:current+delta).clamp(0,options.length-1).toInt()];});
    if(_index>=0&&_scroll.hasClients){
      final pos=_scroll.position;
      final top=_index*_matchExtent,bottom=top+_matchExtent;
      final offset=(top<pos.pixels?top:bottom>pos.pixels+pos.viewportDimension?bottom-pos.viewportDimension:pos.pixels).clamp(0.0,pos.maxScrollExtent).toDouble();
      if(offset!=pos.pixels)_scroll.animateTo(offset,duration:const Duration(milliseconds:100),curve:Curves.easeOut);
    }
  }
  String _time(VisionFootballFixture f){
    if(f.live||f.finished)return f.breakTime?f.stateLabel:f.finished?f.stateLabel:f.clock;
    if(f.provider=='RFEF')return f.kickoff.isBefore(DateTime.now().subtract(const Duration(days:2)))?'Sin datos':'Horario sin confirmar';
    if(f.status!='NS')return f.stateLabel;
    final t=f.kickoff.toLocal();
    String pad(int n)=>n.toString().padLeft(2,'0');
    return '${pad(t.day)}/${pad(t.month)} · ${pad(t.hour)}:${pad(t.minute)}';
  }
  Future<void> _details(VisionFootballFixture f)async{
    if(_detailsOpen||!mounted||f.provider=='RFEF')return;
    _detailsOpen=true;
    final channel=_broadcast(f);
    try{
      final route=DialogRoute<bool>(context:context,barrierColor:Colors.black54,builder:(_)=>VisionFootballMatchDetailDialog(
        fixture:f,roundLabel:_round?.round??'',broadcast:channel==null?null:'${channel.sourceName.isEmpty?channel.channel.name:channel.sourceName}',allowTune:widget.allowTune,
      ));
      final tune=await Navigator.of(context,rootNavigator:true).push(route);
      await route.completed;
      if(!mounted)return;
      if(tune==true&&channel!=null){Navigator.pop(context,channel.channel);return;}
      _focus.requestFocus();
      setState((){});
    }finally{_detailsOpen=false;}
  }
  void _activate(){
    if(_index==-3)return;
    if(_index==-2){_tvFocus=false;final league=_league;if(league!=null)setState(()=>_round=VisionFootballApi.cachedRound(league)??_round);return;}
    if(_index==-1){if(!_loading)unawaited(_load(keepRound:true));return;}
    final games=_games;
    if(_index>=0&&_index<games.length&&_tvFocus&&_broadcast(games[_index])==null){setState(()=>_tvFocus=false);return;}
    if(_index>=0&&_index<games.length){if(_tvFocus){_tune(games[_index]);}else{unawaited(_details(games[_index]));}}
  }
  KeyEventResult _key(FocusNode _,KeyEvent e){
    final k=e.logicalKey;
    if(k==LogicalKeyboardKey.select||k==LogicalKeyboardKey.enter||k==LogicalKeyboardKey.numpadEnter){
      if(e is KeyDownEvent)_selectDown=true;
      if(e is KeyUpEvent&&_selectDown){_selectDown=false;_activate();}
      return KeyEventResult.handled;
    }
    if(k==LogicalKeyboardKey.goBack||k==LogicalKeyboardKey.escape||k==LogicalKeyboardKey.browserBack){
      if(e is KeyUpEvent)Navigator.pop(context);
      return KeyEventResult.handled;
    }
    if(e is KeyDownEvent||e is KeyRepeatEvent){
      if(k==LogicalKeyboardKey.arrowLeft){if(_index==-1)setState(()=>_index=-3);else if(_index==-2)unawaited(_changeRound(-1));else if(_index==-3)_changeLeague(-1);else if(_tvFocus)setState(()=>_tvFocus=false);return KeyEventResult.handled;}
      if(k==LogicalKeyboardKey.arrowRight){if(_index==-2)unawaited(_changeRound(1));else if(_index==-3)_changeLeague(1);else if(_index>=0&&_index<_games.length&&_broadcast(_games[_index])!=null)setState(()=>_tvFocus=true);return KeyEventResult.handled;}
      if(k==LogicalKeyboardKey.arrowUp){_move(-1);return KeyEventResult.handled;}
      if(k==LogicalKeyboardKey.arrowDown){_move(1);return KeyEventResult.handled;}
    }
    return KeyEventResult.ignored;
  }
  Widget _crest(String url,int? id)=>SizedBox(width:30,height:30,child:!url.startsWith('https://')?Icon(Icons.shield_outlined,color:_colors.secondary,size:23):Uri.tryParse(url)?.path.toLowerCase().endsWith('.svg')==true?SvgPicture.network(url,key:ValueKey('round-svg:$id:$url'),fit:BoxFit.contain,placeholderBuilder:(_)=>Icon(Icons.shield_outlined,color:_colors.secondary,size:23)):Image.network(url,key:ValueKey('round-crest:$id:$url'),fit:BoxFit.contain,cacheWidth:96,errorBuilder:(_,__,___)=>Icon(Icons.shield_outlined,color:_colors.secondary,size:23)));
  @override void dispose(){_generation++;_debounce?.cancel();_clock?.cancel();_scroll.dispose();_focus.dispose();super.dispose();}
  @override Widget build(BuildContext context){
    final games=_games;
    final league=_league;
    final name=VisionFootballApi.leagues[league]??'Marcadores de fútbol';
    final colors=_colors,screen=MediaQuery.sizeOf(context);
    Color fg(bool selected)=>selected?colors.focusedText:colors.text;
    BoxDecoration surface(bool selected)=>BoxDecoration(color:selected?colors.focus:colors.button,borderRadius:BorderRadius.circular(7));
    Widget selector({required int index,required String label,required VoidCallback previous,required VoidCallback next,bool previousEnabled=true,bool nextEnabled=true,double fontSize=15}){
      final selected=_index==index;
      return GestureDetector(onTap:()=>setState((){_index=index;_tvFocus=false;}),child:Container(
        height:32,padding:const EdgeInsets.symmetric(horizontal:8),
        decoration:surface(selected),child:Row(children:[
          GestureDetector(onTap:previousEnabled?previous:null,child:Icon(Icons.chevron_left,size:20,color:previousEnabled?fg(selected):fg(selected).withAlpha(85))),
          Expanded(child:Text(label,textAlign:TextAlign.center,maxLines:1,overflow:TextOverflow.ellipsis,style:TextStyle(color:fg(selected),fontSize:fontSize,fontWeight:FontWeight.w600))),
          GestureDetector(onTap:nextEnabled?next:null,child:Icon(Icons.chevron_right,size:20,color:nextEnabled?fg(selected):fg(selected).withAlpha(85))),
        ])));
    }
    final round=_round;
    final refreshFocused=_index==-1;
    return Dialog(
      backgroundColor:colors.panel,shape:RoundedRectangleBorder(borderRadius:BorderRadius.circular(10)),
      insetPadding:const EdgeInsets.symmetric(horizontal:24,vertical:10),
      child:Focus(focusNode:_focus,autofocus:true,onKeyEvent:_key,child:ConstrainedBox(
        constraints:BoxConstraints(maxWidth:840,maxHeight:screen.height*.94),
        child:Padding(padding:const EdgeInsets.symmetric(horizontal:12,vertical:10),child:Column(mainAxisSize:MainAxisSize.min,crossAxisAlignment:CrossAxisAlignment.stretch,children:[
          Row(children:[
            Icon(Icons.sports_soccer,color:colors.accent,size:17),const SizedBox(width:6),
            Expanded(child:Text('Marcadores de fútbol',maxLines:1,overflow:TextOverflow.ellipsis,style:TextStyle(color:colors.text,fontSize:16,fontWeight:FontWeight.w600))),
            GestureDetector(onTap:(){setState((){_index=-1;_tvFocus=false;});if(!_loading)unawaited(_load(keepRound:true));},child:Container(
              height:30,padding:const EdgeInsets.symmetric(horizontal:10),decoration:surface(refreshFocused),
              child:Row(mainAxisSize:MainAxisSize.min,children:[
                Icon(Icons.refresh,size:15,color:fg(refreshFocused)),const SizedBox(width:5),
                Text(_loading?'Consultando…':'Actualizar jornada',style:TextStyle(color:fg(refreshFocused),fontSize:12,fontWeight:FontWeight.w600)),
              ]))),
          ]),
          const SizedBox(height:5),
          selector(index:-3,label:name,previous:()=>_changeLeague(-1),next:()=>_changeLeague(1),previousEnabled:_leagues.length>1,nextEnabled:_leagues.length>1,fontSize:17),
          if(round!=null)...[
            const SizedBox(height:3),
            selector(index:-2,label:'${round.round} · ${round.season}/${(round.season+1)%100}',previous:()=>unawaited(_changeRound(-1)),next:()=>unawaited(_changeRound(1)),
              previousEnabled:VisionFootballApi.adjacentRound(round,-1)!=null||VisionFootballApi.canLoadEspnRound(round,-1),
              nextEnabled:VisionFootballApi.adjacentRound(round,1)!=null||VisionFootballApi.canLoadEspnRound(round,1),fontSize:13),
          ],
          if(_loading)LinearProgressIndicator(minHeight:2,color:colors.accent,backgroundColor:colors.button),
          if(_message.isNotEmpty)Padding(padding:const EdgeInsets.symmetric(vertical:4),child:Text(_message,style:const TextStyle(color:Colors.amber,fontSize:12))),
          const SizedBox(height:4),
          Flexible(child:Scrollbar(controller:_scroll,child:ListView.builder(
            shrinkWrap:true,controller:_scroll,itemExtent:_matchExtent,itemCount:games.length,itemBuilder:(_,i){
              final game=games[i],tv=_broadcast(game)!=null;
              final focused=_index==i&&(!_tvFocus||!tv),tvFocused=_index==i&&_tvFocus&&tv;
              final textColor=fg(focused);
              final teamStyle=TextStyle(color:textColor,fontSize:14,height:1.05);
              return GestureDetector(onTap:(){setState((){_index=i;_tvFocus=false;});unawaited(_details(game));},child:Container(
                margin:const EdgeInsets.only(bottom:3),padding:const EdgeInsets.symmetric(horizontal:8),decoration:surface(focused),
                child:Row(children:[
                  const SizedBox(width:28),
                  Expanded(child:Row(children:[
                    Expanded(child:Text(game.home,maxLines:2,overflow:TextOverflow.ellipsis,textAlign:TextAlign.end,style:teamStyle)),
                    const SizedBox(width:6),_crest(game.homeLogo,game.homeId),
                  ])),
                  SizedBox(width:100,child:Column(mainAxisAlignment:MainAxisAlignment.center,children:[
                    Text(game.scoreText,style:TextStyle(color:textColor,fontSize:18,fontWeight:FontWeight.bold,height:1.05)),
                    Text(_time(game),maxLines:1,overflow:TextOverflow.ellipsis,style:TextStyle(color:focused?colors.focusedText:game.statusColor,fontSize:10,height:1.1)),
                  ])),
                  Expanded(child:Row(children:[
                    _crest(game.awayLogo==game.homeLogo?'':game.awayLogo,game.awayId),const SizedBox(width:6),
                    Expanded(child:Text(game.away,maxLines:2,overflow:TextOverflow.ellipsis,style:teamStyle)),
                  ])),
                  SizedBox(width:28,child:tv?GestureDetector(onTap:()=>_tune(game),child:Container(
                    height:28,alignment:Alignment.center,decoration:BoxDecoration(color:tvFocused?colors.focus:Colors.transparent,borderRadius:BorderRadius.circular(7)),
                    child:Icon(Icons.tv,size:17,color:tvFocused||focused?colors.focusedText:colors.accent))):null),
                ])));
            }))),
          Divider(height:8,thickness:1,color:colors.secondary.withAlpha(55)),
          Row(children:[
            Expanded(child:Text(round==null?'': 'Jornada · Actualizado hace ${DateTime.now().difference(round.updatedAt).inMinutes.clamp(0,9999)} min',maxLines:1,overflow:TextOverflow.ellipsis,style:TextStyle(color:colors.secondary,fontSize:11))),
            const SizedBox(width:8),
            Text('FD: ${VisionFootballApi.dataQuota}',style:TextStyle(color:colors.secondary,fontSize:11)),
          ]),
        ])),
      )),
    );
  }
}
