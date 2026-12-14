import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_svg/flutter_svg.dart';
import '../services/vision_football_api.dart';
import '../services/vision_football_spanish.dart';

/// TV-first match detail. Only opening it and the Refresh button can query.
class VisionFootballMatchDetailDialog extends StatefulWidget{
  const VisionFootballMatchDetailDialog({super.key,required this.fixture,required this.roundLabel,this.broadcast,required this.allowTune});
  final VisionFootballFixture fixture;
  final String roundLabel;
  final String? broadcast;
  final bool allowTune;
  @override State<VisionFootballMatchDetailDialog> createState()=>_VisionFootballMatchDetailDialogState();
}
class _VisionFootballMatchDetailDialogState extends State<VisionFootballMatchDetailDialog>{
  static const _accent=Color(0xFF90CAF9),_panel=Color(0xF51B202A),_button=Color(0xFF242A36),_focusColor=Color(0xFF303E51);
  final _focus=FocusNode();
  final _scroll=ScrollController();
  VisionFootballMatchDetail? _data;
  String _message='';
  bool _loading=true,_selectDown=false,_translate=true;
  int _tab=0,_zone=0,_buttonIndex=0,_generation=0;
  static const _tabs=['Incidencias','Estadísticas','Alineaciones'];
  bool get _canTune=>widget.broadcast!=null&&widget.allowTune;
  int get _buttonCount=>_canTune?3:2;
  VisionFootballFixture get _score=>VisionFootballApi.preferScore(widget.fixture,_data?.fixture)??widget.fixture;
  @override void initState(){super.initState();WidgetsBinding.instance.addPostFrameCallback((_) {if(mounted)unawaited(_load());});}
  @override void dispose(){_generation++;_scroll.dispose();_focus.dispose();super.dispose();}
  Future<void> _load({bool refresh=false})async{
    final generation=++_generation;
    bool active()=>mounted&&generation==_generation&&ModalRoute.of(context)?.isCurrent==true;
    if(!active())return;
    setState((){_loading=true;_message='';});
    try{
      final translate=await VisionFootballApi.translateDescriptions();if(active())setState(()=>_translate=translate);
      final cached=await VisionFootballApi.cachedMatchDetail(widget.fixture);
      if(!active())return;
      if(cached!=null)setState(()=>_data=cached);
      final result=await VisionFootballApi.matchDetail(widget.fixture,active,refresh:refresh);
      if(active())setState(()=>_data=result);
    }on VisionFootballError catch(e){if(active())setState(()=>_message=e.message);}
    catch(_){if(active())setState(()=>_message='No se pudieron cargar los detalles del partido.');}
    finally{if(mounted&&generation==_generation)setState(()=>_loading=false);}
  }
  void _selectTab(int tab){
    if(_tab==tab)return;
    setState(()=>_tab=tab);
    if(_scroll.hasClients)_scroll.jumpTo(0);
  }
  void _scrollBy(double delta){
    if(!_scroll.hasClients)return;
    final p=_scroll.position;
    _scroll.jumpTo((p.pixels+delta).clamp(0.0,p.maxScrollExtent).toDouble());
  }
  void _activate(){
    if(_zone!=2)return;
    if(_buttonIndex==0){if(!_loading)unawaited(_load(refresh:true));}
    else if(_buttonIndex==1){Navigator.pop(context,false);}
    else if(_canTune){Navigator.pop(context,true);}
  }
  KeyEventResult _key(FocusNode _,KeyEvent event){
    final k=event.logicalKey;
    if(k==LogicalKeyboardKey.goBack||k==LogicalKeyboardKey.escape||k==LogicalKeyboardKey.browserBack){
      if(event is KeyUpEvent)Navigator.pop(context,false);
      return KeyEventResult.handled;
    }
    if(k==LogicalKeyboardKey.select||k==LogicalKeyboardKey.enter||k==LogicalKeyboardKey.numpadEnter||k==LogicalKeyboardKey.space){
      if(event is KeyDownEvent)_selectDown=true;
      if(event is KeyUpEvent&&_selectDown){_selectDown=false;_activate();}
      return KeyEventResult.handled;
    }
    if(event is! KeyDownEvent&&event is! KeyRepeatEvent)return KeyEventResult.ignored;
    if(k==LogicalKeyboardKey.arrowLeft||k==LogicalKeyboardKey.arrowRight){
      final delta=k==LogicalKeyboardKey.arrowLeft?-1:1;
      if(_zone==0){_selectTab((_tab+delta).clamp(0,2).toInt());}
      else if(_zone==1){setState(()=>_zone=delta<0?0:2);}
      else{setState(()=>_buttonIndex=(_buttonIndex+delta).clamp(0,_buttonCount-1).toInt());}
      return KeyEventResult.handled;
    }
    if(k==LogicalKeyboardKey.arrowUp){
      if(_zone==0){setState(()=>_zone=2);}
      else if(_zone==2){setState(()=>_zone=1);}
      else if(!_scroll.hasClients||_scroll.position.pixels<=1){setState(()=>_zone=0);}
      else{_scrollBy(-84);}
      return KeyEventResult.handled;
    }
    if(k==LogicalKeyboardKey.arrowDown){
      if(_zone==0){setState(()=>_zone=1);}
      else if(_zone==2){setState(()=>_zone=0);}
      else if(!_scroll.hasClients||_scroll.position.pixels>=_scroll.position.maxScrollExtent-1){setState(()=>_zone=2);}
      else{_scrollBy(84);}
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }
  static Map _map(Object? o)=>o is Map?o:const {};
  static String _str(Object? o)=>o?.toString()??'';
  static int? _int(Object? o)=>o is num?o.toInt():int.tryParse(_str(o));
  Widget _crest(String url,int? id)=>SizedBox(width:64,height:64,child:!url.startsWith('https://')?const Icon(Icons.shield_outlined,color:Colors.white38,size:42):
    Uri.tryParse(url)?.path.toLowerCase().endsWith('.svg')==true
      ?SvgPicture.network(url,key:ValueKey('detail-svg:$id:$url'),fit:BoxFit.contain,placeholderBuilder:(_)=>const Icon(Icons.shield_outlined,color:Colors.white38))
      :Image.network(url,key:ValueKey('detail-crest:$id:$url'),fit:BoxFit.contain,cacheWidth:180,errorBuilder:(_,__,___)=>const Icon(Icons.shield_outlined,color:Colors.white38,size:42)));
  String _kickoff(VisionFootballFixture f){
    final t=f.kickoff.toLocal();
    String pad(int n)=>n.toString().padLeft(2,'0');
    return '${pad(t.day)}/${pad(t.month)}/${t.year} · ${pad(t.hour)}:${pad(t.minute)}';
  }
  Widget _team(String name,String url,int? id)=>Expanded(child:Column(mainAxisSize:MainAxisSize.min,children:[
    _crest(url,id),const SizedBox(height:6),
    Text(name,textAlign:TextAlign.center,maxLines:2,overflow:TextOverflow.ellipsis,style:const TextStyle(color:Colors.white,fontSize:17,fontWeight:FontWeight.w700)),
  ]));
  Widget _header(){
    final f=_score;
    final details=_data?.fixture;
    final homeLogo=f.homeLogo.isNotEmpty?f.homeLogo:details?.homeLogo??'';
    final awayLogo=f.awayLogo.isNotEmpty?f.awayLogo:details?.awayLogo??'';
    return Column(children:[
      Text([widget.fixture.league,widget.roundLabel].where((s)=>s.isNotEmpty).join(' · '),textAlign:TextAlign.center,style:const TextStyle(color:_accent,fontSize:14,fontWeight:FontWeight.w600)),
      const SizedBox(height:6),
      Row(children:[
        _team(widget.fixture.home,homeLogo,f.homeId),
        SizedBox(width:150,child:Column(children:[
          Text(f.statusLabel,textAlign:TextAlign.center,style:TextStyle(color:f.statusColor,fontSize:12,fontWeight:FontWeight.bold)),
          Text(f.scoreText,style:const TextStyle(color:Colors.white,fontSize:40,fontWeight:FontWeight.w800)),
          Text(f.live?f.clock:_kickoff(f),textAlign:TextAlign.center,style:TextStyle(color:f.statusColor,fontSize:12)),
        ])),
        _team(widget.fixture.away,awayLogo==homeLogo?'':awayLogo,f.awayId),
      ]),
      if(widget.broadcast!=null)Padding(padding:const EdgeInsets.only(top:6),child:Text('TV · ${widget.broadcast}${_canTune?'':' · Disponible en IPTV'}',maxLines:1,overflow:TextOverflow.ellipsis,style:const TextStyle(color:_accent,fontSize:12))),
    ]);
  }
  Widget _control(String label,bool focused,{bool selected=false,required VoidCallback onTap})=>GestureDetector(onTap:onTap,child:Container(
    padding:const EdgeInsets.symmetric(horizontal:14,vertical:9),
    alignment:Alignment.center,
    decoration:BoxDecoration(color:focused?_focusColor:selected?_accent:_button,border:Border.all(color:focused?_accent:Colors.transparent,width:2),borderRadius:BorderRadius.circular(7)),
    child:Text(label,maxLines:1,overflow:TextOverflow.ellipsis,style:TextStyle(color:selected&&!focused?Colors.black:Colors.white,fontWeight:FontWeight.w600,fontSize:13)),
  ));
  Widget _empty(String label)=>Padding(padding:const EdgeInsets.all(24),child:Center(child:Text(label,textAlign:TextAlign.center,style:const TextStyle(color:Colors.white60,fontSize:15))));
  Widget _eventContent(Map e,{required String teamName,int? elapsed,int? extra}){
    final type=_str(e['type']),detail=_str(e['detail']),player=_str(_map(e['player'])['name']),assist=_str(_map(e['assist'])['name']);
    final lower=type.toLowerCase(),kind=detail.toLowerCase();
    final red=lower=='card'&&RegExp(r'\bred card\b').hasMatch(kind)&&!RegExp(r'\byellow\b').hasMatch(kind);
    final yellow=lower=='card'&&RegExp(r'\byellow\b').hasMatch(kind);
    final missed=lower=='goal'&&kind=='missed penalty';
    final icon=missed?Icons.cancel_outlined:lower=='goal'?Icons.sports_soccer:lower=='card'?Icons.square:lower=='subst'?Icons.swap_vert:lower=='var'?Icons.videocam_outlined:Icons.info_outline;
    final color=red?Colors.redAccent:yellow?Colors.amber:lower=='subst'?Colors.greenAccent:_accent;
    if(lower=='subst'&&e['_espnEventVersion']==2&&player.isNotEmpty){
      Widget participant(String name,bool incoming)=>Row(children:[
        Icon(incoming?Icons.arrow_upward:Icons.arrow_downward,color:incoming?Colors.greenAccent:Colors.redAccent,size:17),
        const SizedBox(width:5),
        Expanded(child:Text((incoming?(_translate?'Entra: ':'In: '):(_translate?'Sale: ':'Out: '))+name,style:TextStyle(color:incoming?Colors.greenAccent:Colors.redAccent,fontSize:14,fontWeight:FontWeight.w600))),
      ]);
      final source=_str(e['sourceText']);
      return Row(crossAxisAlignment:CrossAxisAlignment.start,children:[
        Icon(Icons.swap_vert,color:Colors.greenAccent,size:18),const SizedBox(width:6),
        Expanded(child:Column(crossAxisAlignment:CrossAxisAlignment.start,mainAxisSize:MainAxisSize.min,children:[
          Text(_translate?'Sustitución':'Substitution',style:const TextStyle(color:Colors.white60,fontSize:11)),
          participant(player,true),
          if(assist.isNotEmpty)participant(assist,false),
          if(source.isNotEmpty&&(!_translate||assist.isEmpty))Text(_translate?VisionFootballSpanish.description(source):source,style:const TextStyle(color:Colors.white60,fontSize:11)),
        ])),
      ]);
    }
    final presentation=VisionFootballSpanish.eventPresentation(type:type,detail:detail,player:player,assist:assist,sourceType:_str(e['sourceType']),sourceText:_str(e['sourceText']),translate:_translate,team:teamName,elapsed:elapsed,extra:extra);
    final title=presentation.title,secondary=presentation.secondary;
    return Row(children:[
      Icon(icon,color:color,size:18),const SizedBox(width:6),
      Expanded(child:Column(crossAxisAlignment:CrossAxisAlignment.start,mainAxisSize:MainAxisSize.min,children:[
        Text(title,style:const TextStyle(color:Colors.white,fontSize:14,fontWeight:FontWeight.w600)),
        if(secondary.isNotEmpty)Text(secondary,style:const TextStyle(color:Colors.white60,fontSize:11)),
      ])),
    ]);
  }
  Widget _events(){
    final d=_data;
    if(d==null||d.events.isEmpty)return _empty(_loading?'Consultando incidencias…':'No hay incidencias disponibles para este partido.');
    final events=d.events.reversed.toList();
    return Column(children:[
      for(final e in events)Builder(builder:(_){
        final time=_map(e['time']),elapsed=_int(time['elapsed']),extra=_int(time['extra']),team=_int(_map(e['team'])['id']);
        final min=elapsed==null?'–':extra!=null&&extra>0?'$elapsed+$extra′':'$elapsed′';
        final home=team!=null&&team==d.fixture.homeId,away=team!=null&&team==d.fixture.awayId;
        return Container(padding:const EdgeInsets.symmetric(horizontal:8,vertical:8),decoration:const BoxDecoration(border:Border(bottom:BorderSide(color:Colors.white12))),child:Row(children:[
          Expanded(child:home||!away?_eventContent(e,teamName:home?d.fixture.home:'',elapsed:elapsed,extra:extra):const SizedBox()),
          SizedBox(width:64,child:Text(min,textAlign:TextAlign.center,style:const TextStyle(color:_accent,fontWeight:FontWeight.bold))),
          Expanded(child:away?_eventContent(e,teamName:d.fixture.away,elapsed:elapsed,extra:extra):const SizedBox()),
        ]));
      }),
    ]);
  }
  static const _statLabels={'Ball Possession':'Posesión','Total Shots':'Disparos','Shots on Goal':'Disparos a puerta','Shots off Goal':'Disparos fuera','Blocked Shots':'Disparos bloqueados','Shots insidebox':'Disparos dentro del área','Shots outsidebox':'Disparos fuera del área','Corner Kicks':'Córneres','Fouls':'Faltas','Offsides':'Fueras de juego','Yellow Cards':'Tarjetas amarillas','Red Cards':'Tarjetas rojas','Goalkeeper Saves':'Paradas','Total passes':'Pases','Passes accurate':'Pases acertados','Passes %':'Precisión de pase','expected_goals':'Goles esperados (xG)','goals_prevented':'Goles evitados','Possession':'Posesión','Shots':'Disparos','Shots on Target':'Disparos a puerta','Shots off Target':'Disparos fuera','Corners':'Córneres','Saves':'Paradas','Fouls Committed':'Faltas cometidas','Pass Accuracy':'Precisión de pase','Total Passes':'Pases','Accurate Passes':'Pases acertados'};
  Map<String,Object?> _statsFor(int? id){
    if(id==null)return {};
    final result=<String,Object?>{};
    for(final team in _data?.statistics??const <Map<String,dynamic>>[]){
      if(_int(_map(team['team'])['id'])!=id)continue;
      for(final stat in VisionFootballMatchDetail.rows(team['statistics'])){
        final type=_str(stat['type']);if(type.isNotEmpty)result[type]=stat['value'];
      }
    }
    return result;
  }
  double? _numeric(Object? value)=>double.tryParse(_str(value).replaceAll('%',''));
  Widget _statistics(){
    final d=_data;
    final home=_statsFor(d?.fixture.homeId),away=_statsFor(d?.fixture.awayId);
    final keys=<String>{..._statLabels.keys.where((k)=>home.containsKey(k)||away.containsKey(k)),...home.keys,...away.keys}.toList();
    if(keys.isEmpty)return _empty(_loading?'Consultando estadísticas…':'No hay estadísticas disponibles para este partido.');
    return Column(children:[for(final k in keys)Builder(builder:(_){
      final a=home[k],b=away[k],n=_numeric(a),m=_numeric(b);
      final valid=n!=null&&m!=null&&n.isFinite&&m.isFinite&&n>=0&&m>=0&&n+m>0;
      final fraction=valid?n!/(n!+m!):.5;
      return Padding(padding:const EdgeInsets.symmetric(horizontal:14,vertical:6),child:Column(children:[
        Row(children:[SizedBox(width:70,child:Text(a?.toString()??'–',style:const TextStyle(color:Colors.white,fontWeight:FontWeight.bold))),Expanded(child:Text(_statLabels[k]??k,textAlign:TextAlign.center,style:const TextStyle(color:Colors.white70,fontSize:13))),SizedBox(width:70,child:Text(b?.toString()??'–',textAlign:TextAlign.right,style:const TextStyle(color:Colors.white,fontWeight:FontWeight.bold)))]),
        const SizedBox(height:5),
        if(valid)LayoutBuilder(builder:(_,constraints)=>Row(children:[Container(width:constraints.maxWidth*fraction,height:5,color:_accent),Expanded(child:Container(height:5,color:Colors.white38))])),
      ]));
    })]);
  }
  Map _lineup(int? id){
    if(id==null)return {};
    for(final team in _data?.lineups??const <Map<String,dynamic>>[]){if(_int(_map(team['team'])['id'])==id)return team;}
    return {};
  }
  Widget _lineupColumn(String name,Map lineup){
    final starters=VisionFootballMatchDetail.rows(lineup['startXI']),subs=VisionFootballMatchDetail.rows(lineup['substitutes']),coach=_str(_map(lineup['coach'])['name']),formation=_str(lineup['formation']);
    Widget player(Map row){
      final p=_map(row['player']);
      return Padding(padding:const EdgeInsets.symmetric(vertical:3),child:Row(children:[
        SizedBox(width:30,child:Text(_str(p['number']),style:const TextStyle(color:_accent,fontWeight:FontWeight.w600))),
        Expanded(child:Text(_str(p['name']),style:const TextStyle(color:Colors.white,fontSize:13))),
        Text(VisionFootballSpanish.position(_str(p['pos'])),style:const TextStyle(color:Colors.white54,fontSize:11)),
      ]));
    }
    return Expanded(child:Padding(padding:const EdgeInsets.symmetric(horizontal:12),child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
      Text(name,style:const TextStyle(color:Colors.white,fontWeight:FontWeight.bold,fontSize:16)),
      if(formation.isNotEmpty)Text('Sistema: $formation',style:const TextStyle(color:_accent,fontSize:13)),
      if(coach.isNotEmpty)Text('Entrenador: $coach',style:const TextStyle(color:Colors.white70,fontSize:12)),
      if(starters.isEmpty&&subs.isEmpty)const Padding(padding:EdgeInsets.only(top:12),child:Text('Sin alineación disponible',style:TextStyle(color:Colors.white54))),
      if(starters.isNotEmpty)...[const SizedBox(height:10),const Text('TITULARES',style:TextStyle(color:_accent,fontWeight:FontWeight.bold,fontSize:12)),for(final row in starters)player(row)],
      if(subs.isNotEmpty)...[const SizedBox(height:10),const Text('SUPLENTES',style:TextStyle(color:_accent,fontWeight:FontWeight.bold,fontSize:12)),for(final row in subs)player(row)],
    ])));
  }
  Widget _lineups(){
    final d=_data;
    if(d==null||d.lineups.isEmpty)return _empty(_loading?'Consultando alineaciones…':'No hay alineaciones disponibles para este partido.');
    return Row(crossAxisAlignment:CrossAxisAlignment.start,children:[_lineupColumn(widget.fixture.home,_lineup(d.fixture.homeId)),Container(width:1,height:180,color:Colors.white12),_lineupColumn(widget.fixture.away,_lineup(d.fixture.awayId))]);
  }
  @override Widget build(BuildContext context){
    final size=MediaQuery.sizeOf(context),d=_data;
    final age=d==null?null:DateTime.now().difference(d.fetchedAt).inMinutes.clamp(0,999999);
    final labels=[_loading?'Consultando…':'Actualizar','Volver',if(_canTune)'Ver partido'];
    return Dialog(backgroundColor:_panel,insetPadding:const EdgeInsets.symmetric(horizontal:28,vertical:16),shape:RoundedRectangleBorder(borderRadius:BorderRadius.circular(10)),
      child:Focus(focusNode:_focus,autofocus:true,onKeyEvent:_key,child:SizedBox(width:(size.width*.84).clamp(360.0,860.0).toDouble(),height:(size.height*.88).clamp(310.0,690.0).toDouble(),child:Padding(padding:const EdgeInsets.all(16),child:Column(children:[
        _header(),const SizedBox(height:10),
        Row(children:[for(var i=0;i<3;i++)Expanded(child:Padding(padding:const EdgeInsets.symmetric(horizontal:3),child:_control(_tabs[i],_zone==0&&_tab==i,selected:_tab==i,onTap:(){setState(()=>_zone=0);_selectTab(i);}))) ]),
        if(_loading)const LinearProgressIndicator(minHeight:2),
        if(_message.isNotEmpty)Padding(padding:const EdgeInsets.symmetric(vertical:4),child:Text(_message,maxLines:2,overflow:TextOverflow.ellipsis,style:const TextStyle(color:Colors.amber,fontSize:12))),
        const SizedBox(height:5),
        Expanded(child:Container(decoration:BoxDecoration(border:Border.all(color:_zone==1?_accent:Colors.white12),borderRadius:BorderRadius.circular(7)),child:Scrollbar(controller:_scroll,child:SingleChildScrollView(controller:_scroll,padding:const EdgeInsets.all(8),child:switch(_tab){0=>_events(),1=>_statistics(),_=>_lineups()})))),
        const SizedBox(height:8),
        Row(children:[Expanded(child:Text(age==null?_score.ageLabel:age==0?'Actualizado ahora':'Actualizado hace $age min',style:const TextStyle(color:Colors.white54,fontSize:11))),
          for(var i=0;i<labels.length;i++)Padding(padding:const EdgeInsets.only(left:6),child:_control(labels[i],_zone==2&&_buttonIndex==i,onTap:(){setState((){_zone=2;_buttonIndex=i;});_activate();})),
        ]),
        const SizedBox(height:5),
        const Text('← → Pestañas / botones · ↑ ↓ Recorrer pestañas, contenido y botones · ATRÁS Volver',textAlign:TextAlign.center,style:TextStyle(color:Colors.white54,fontSize:11)),
      ])))));
  }
}
