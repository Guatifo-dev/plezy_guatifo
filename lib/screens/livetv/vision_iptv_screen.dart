import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data' show BytesBuilder, Uint8List;
import 'package:flutter/foundation.dart';
import 'package:xml/xml.dart';
import 'package:xml/xml_events.dart';
import 'package:sqlite3/sqlite3.dart' show sqlite3, OpenMode;
import 'package:path_provider/path_provider.dart';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import '../../mixins/refreshable.dart';
import '../../mpv/mpv.dart';
import '../../mpv/player/platform/player_android.dart';
import '../../providers/multi_server_provider.dart';
import '../../services/playback_coordinator.dart';
import '../../services/vision_smb.dart';
import '../../services/vision_epg_match.dart';
import '../../services/vision_football_api.dart';
import '../../widgets/vision_football_center.dart';
import '../../widgets/vision_goal_alerts.dart';
import '../settings/vision_smb_settings_screen.dart';
import '../settings/vision_backup_screen.dart';
import 'package:crypto/crypto.dart';
import 'package:qr_flutter/qr_flutter.dart';
import '../video_player/player_output_format.dart';
import 'package:provider/provider.dart';
import 'live_tv_screen.dart';
import '../iptv_vod_screen.dart';

import '../../widgets/plex_trailer_preview.dart';
import '../video_player/wakelock_controller.dart';

final _visionRecorder = _VisionRecorder();
int _visionSeekSeconds=30;
const _visionSeekChoices=[10,15,30,60];
class _VisionPalette {
  const _VisionPalette(this.name,this.colors);
  final String name;
  final List<Color> colors;
  Color get background=>colors[0];
  Color get panel=>colors[1];
  Color get button=>colors[2];
  Color get text=>colors[3];
  Color get secondary=>colors[4];
  Color get focus=>colors[5];
  Color get focusedText=>colors[6];
  Color get accent=>colors[7];
  static const labels=['Fondo general','Fondo de ventanas','Fondo de botones','Texto principal','Texto secundario','Fondo con foco','Texto con foco','Barras e indicadores'];
  static const presets=[
    _VisionPalette('Original',[Color(0xFF10151D),Color(0xFF1B202A),Color(0xFF242A36),Colors.white,Colors.white70,Color(0xFF90CAF9),Colors.black,Color(0xFF90CAF9)]),
    _VisionPalette('Negro AMOLED',[Colors.black,Color(0xFF151515),Color(0xFF252525),Colors.white,Color(0xFFBBBBBB),Colors.white,Colors.black,Color(0xFFDDDDDD)]),
    _VisionPalette('Azul noche',[Color(0xFF081322),Color(0xFF142A44),Color(0xFF203954),Color(0xFFE8F0FF),Color(0xFFB8CBE5),Color(0xFF4285F4),Colors.black,Color(0xFF82B1FF)]),
    _VisionPalette('Naranja Vision',[Color(0xFF141210),Color(0xFF29231F),Color(0xFF3C3028),Colors.white,Color(0xFFCEC1B8),Color(0xFFFF9138),Color(0xFF151515),Color(0xFFFF9138)]),
    _VisionPalette('Grafito',[Color(0xFF1B1B1B),Color(0xFF303030),Color(0xFF414141),Colors.white,Color(0xFFCCCCCC),Color(0xFFB0BEC5),Color(0xFF111111),Color(0xFFB0BEC5)]),
    _VisionPalette('Verde esmeralda',[Color(0xFF091713),Color(0xFF172D26),Color(0xFF254238),Color(0xFFF1FFF8),Color(0xFFBCD7CA),Color(0xFF4ADE80),Color(0xFF071710),Color(0xFF4ADE80)]),
    _VisionPalette('Violeta',[Color(0xFF151023),Color(0xFF251B38),Color(0xFF38294F),Color(0xFFF6EEFF),Color(0xFFCFC1E5),Color(0xFFC4A5FF),Color(0xFF201235),Color(0xFFC4A5FF)]),
    _VisionPalette('Cian océano',[Color(0xFF071C24),Color(0xFF10313B),Color(0xFF20454F),Color(0xFFE9FCFF),Color(0xFFB0D5DD),Color(0xFF67E8F9),Color(0xFF08232A),Color(0xFF67E8F9)]),
    _VisionPalette('Rojo rubí',[Color(0xFF1E0F14),Color(0xFF351B25),Color(0xFF502A37),Color(0xFFFFF1F4),Color(0xFFE1BEC7),Color(0xFFFF829D),Color(0xFF310B15),Color(0xFFFF829D)]),
    _VisionPalette('Ámbar',[Color(0xFF1C170E),Color(0xFF30271A),Color(0xFF473B27),Color(0xFFFFF7E5),Color(0xFFE3D0A9),Color(0xFFFBBF24),Color(0xFF241A08),Color(0xFFFBBF24)]),
    _VisionPalette('Azul eléctrico',[Color(0xFF080F24),Color(0xFF162044),Color(0xFF25335D),Color(0xFFEEF3FF),Color(0xFFB9C9EF),Color(0xFF7DA5FF),Color(0xFF09142E),Color(0xFF7DA5FF)]),
    _VisionPalette('Menta',[Color(0xFF10211D),Color(0xFF1C3730),Color(0xFF2C4A40),Color(0xFFF0FFF8),Color(0xFFBBDDD0),Color(0xFF9AF0CB),Color(0xFF0D2920),Color(0xFF9AF0CB)]),
    _VisionPalette('Rosa neón',[Color(0xFF201020),Color(0xFF341B35),Color(0xFF4C284B),Color(0xFFFFF0FF),Color(0xFFE7BDDE),Color(0xFFFF94DB),Color(0xFF32102A),Color(0xFFFF94DB)]),
    _VisionPalette('Pizarra',[Color(0xFF11191F),Color(0xFF202C34),Color(0xFF34454F),Color(0xFFF2F7FA),Color(0xFFBCCBD4),Color(0xFFA8C9DD),Color(0xFF14232D),Color(0xFFA8C9DD)])
  ];
  static const key='vision_iptv_theme';
  static _VisionPalette read(SharedPreferences prefs){
    try{
      final raw=jsonDecode(prefs.getString(key)??'') as Map;
      final values=(raw['colors'] as List).map((v)=>Color(v as int)).toList();
      if(values.length==8)return _VisionPalette(raw['name'] as String,values);
    }catch(_){}
    return presets.first;
  }
  Future<void> save(SharedPreferences prefs)async{await prefs.setString(key,jsonEncode({'name':name,'colors':colors.map((c)=>c.value).toList()}));}
}

final _visionPalette=ValueNotifier<_VisionPalette>(_VisionPalette.presets.first);
_VisionPalette get _iptvColors=>_visionPalette.value;
// Public, read-only snapshot for standalone IPTV consultation dialogs.
typedef VisionIptvMenuColors=({Color panel,Color button,Color text,Color secondary,Color focus,Color focusedText,Color accent});
VisionIptvMenuColors _menuColors(_VisionPalette p)=>(panel:p.panel,button:p.button,text:p.text,secondary:p.secondary,focus:p.focus,focusedText:p.focusedText,accent:p.accent);
VisionIptvMenuColors get visionIptvMenuColors=>_menuColors(_iptvColors);
Future<VisionIptvMenuColors> loadVisionIptvMenuColors()async{
  try{return _menuColors(_VisionPalette.read(await SharedPreferences.getInstance()));}
  catch(_){return visionIptvMenuColors;}
}
Color _iptvLegacy(Color original,Color replacement)=>_iptvColors.name=='Original'?original:replacement;
ThemeData _iptvTheme(ThemeData base,_VisionPalette p){
  if(p.name=='Original')return base;
  final scheme=base.colorScheme.copyWith(primary:p.accent,onPrimary:p.focusedText,surface:p.panel,onSurface:p.text,onSurfaceVariant:p.secondary,secondary:p.focus,onSecondary:p.focusedText);
  final buttons=ButtonStyle(
    foregroundColor:WidgetStateProperty.resolveWith((states)=>states.contains(WidgetState.focused)?p.focusedText:p.text),
    backgroundColor:WidgetStateProperty.resolveWith((states)=>states.contains(WidgetState.focused)?p.focus:p.button));
  return base.copyWith(colorScheme:scheme,scaffoldBackgroundColor:p.background,
    textTheme:base.textTheme.apply(bodyColor:p.text,displayColor:p.text),
    iconTheme:base.iconTheme.copyWith(color:p.text),
    dialogTheme:base.dialogTheme.copyWith(backgroundColor:p.panel),
    textButtonTheme:TextButtonThemeData(style:buttons),filledButtonTheme:FilledButtonThemeData(style:buttons),
    progressIndicatorTheme:base.progressIndicatorTheme.copyWith(color:p.accent),
    inputDecorationTheme:base.inputDecorationTheme.copyWith(fillColor:p.button));
}

class _VisionThemeEditor extends StatefulWidget {
  const _VisionThemeEditor({required this.initial,required this.saved});
  final Map<String,_VisionPalette> saved;
  final _VisionPalette initial;
  @override State<_VisionThemeEditor> createState()=>_VisionThemeEditorState();
}
class _VisionThemeEditorState extends State<_VisionThemeEditor>{
  late _VisionPalette draft=widget.initial;
  late final Map<String,_VisionPalette> themes={...widget.saved,widget.initial.name:widget.initial};
  static const choices=[Color(0xFF000000),Color(0xFF10151D),Color(0xFF1B202A),Color(0xFF242A36),Color(0xFF374151),Color(0xFFFFFFFF),Color(0xFFB0B8C5),Color(0xFF90CAF9),Color(0xFF2563EB),Color(0xFF00BCD4),Color(0xFF14B8A6),Color(0xFF4ADE80),Color(0xFFFACC15),Color(0xFFFF9138),Color(0xFFEF4444),Color(0xFFEC4899),Color(0xFFA78BFA),Color(0xFF7C3AED)];
  Future<void> _edit(int index)async{
    final result=await showDialog<Color>(context:context,builder:(ctx)=>AlertDialog(
      title:Text(_VisionPalette.labels[index]),
      content:SizedBox(width:420,child:Wrap(spacing:8,runSpacing:8,children:[
        for(final color in choices) OutlinedButton(onPressed:()=>Navigator.pop(ctx,color),style:ButtonStyle(backgroundColor:WidgetStatePropertyAll(color),minimumSize:const WidgetStatePropertyAll(Size(52,42)),side:WidgetStateProperty.resolveWith((states)=>BorderSide(color:states.contains(WidgetState.focused)?Colors.white:Colors.grey,width:states.contains(WidgetState.focused)?4:1))),child:Icon(draft.colors[index]==color?Icons.check:Icons.circle,size:16,color:color.computeLuminance()>.45?Colors.black:Colors.white))
      ])),
      actions:[TextButton(onPressed:()=>Navigator.pop(ctx),child:const Text('Cancelar'))]));
    if(result!=null&&mounted)setState((){final colors=List<Color>.of(draft.colors);colors[index]=result;draft=_VisionPalette(draft.name,colors);themes[draft.name]=draft;});
  }
  @override Widget build(BuildContext context)=>AlertDialog(
    backgroundColor:draft.panel,
    title:Text('Tema IPTV',style:TextStyle(color:draft.text)),
    content:SizedBox(width:650,height:(MediaQuery.sizeOf(context).height-170).clamp(170.0,430.0).toDouble(),child:Row(crossAxisAlignment:CrossAxisAlignment.stretch,children:[
      Expanded(child:ListView(children:[
        for(final preset in [..._VisionPalette.presets,if(themes.containsKey('Personalizado'))themes['Personalizado']!]) TextButton(key:ValueKey(preset.name),autofocus:preset.name==widget.initial.name,onPressed:()=>setState(()=>draft=themes[preset.name]??preset),child:Align(alignment:Alignment.centerLeft,child:Text(preset.name+(preset.name==draft.name?' ✓':'')))),
        const Divider(),
        Padding(padding:const EdgeInsets.all(8),child:Text('Personalizar: ${draft.name}',style:TextStyle(color:draft.text,fontWeight:FontWeight.bold))),
        for(var i=0;i<8;i++)TextButton(onPressed:()=>_edit(i),child:Row(children:[Container(width:22,height:22,decoration:BoxDecoration(color:draft.colors[i],border:Border.all(color:Colors.grey),borderRadius:BorderRadius.circular(4))),const SizedBox(width:8),Expanded(child:Text(_VisionPalette.labels[i]))]))
      ])),
      const SizedBox(width:16),
      Expanded(child:Container(padding:const EdgeInsets.all(14),decoration:BoxDecoration(color:draft.background,borderRadius:BorderRadius.circular(10)),child:Column(mainAxisAlignment:MainAxisAlignment.center,crossAxisAlignment:CrossAxisAlignment.stretch,children:[
        Text('Vista previa',style:TextStyle(color:draft.text,fontWeight:FontWeight.bold,fontSize:18)),
        const SizedBox(height:10),
        Container(padding:const EdgeInsets.all(10),decoration:BoxDecoration(color:draft.panel,borderRadius:BorderRadius.circular(8)),child:Column(crossAxisAlignment:CrossAxisAlignment.stretch,children:[
          Text(draft.name,style:TextStyle(color:draft.secondary)),
          const SizedBox(height:8),
          Container(padding:const EdgeInsets.all(9),color:draft.button,child:Text('General',style:TextStyle(color:draft.text))),
          const SizedBox(height:4),
          Container(padding:const EdgeInsets.all(9),color:draft.focus,child:Text('Apariencia',style:TextStyle(color:draft.focusedText))),
          const SizedBox(height:12),LinearProgressIndicator(value:.65,color:draft.accent,backgroundColor:draft.button)
        ]))
      ])))
    ])),
    actions:[TextButton(onPressed:()=>setState((){draft=_VisionPalette.presets.where((p)=>p.name==draft.name).firstOrNull??_VisionPalette.presets.first;themes[draft.name]=draft;}),child:const Text('Restablecer')),TextButton(onPressed:()=>Navigator.pop(context),child:const Text('Cancelar')),FilledButton(onPressed:()=>Navigator.pop(context,(draft,themes)),child:const Text('Guardar'))]);
}


// Read-only HLS EVENT view of a growing recording. No additional capture or disk copy.
// Seekable loopback HTTP bridge; no video cache on the device.
class _VisionSmbPlayback {
  _VisionSmbPlayback(this.job);
  final Map job;
  static const _channel=MethodChannel('plezy/vision_smb');
  HttpServer? _server;
  String? _id;
  int _size=0;
  bool _closed=false;
  final String _token=DateTime.now().microsecondsSinceEpoch.toRadixString(36);
  bool get _mkv=>job['smbFile'].toString().toLowerCase().endsWith('.mkv');
  String get _fileRoute=>'/$_token.${_mkv?'mkv':'ts'}';
  String get url=>'http://127.0.0.1:${_server!.port}$_fileRoute';
  Future<void> start()async{
    try{
      final info=await _channel.invokeMapMethod<String,dynamic>('recordingOpen',{'name':job['smbFile'],'target':jsonEncode(job['smbTarget'])});
      _id=info?['id'] as String?;_size=(info?['size'] as num?)?.toInt()??0;
      if(_id==null||_size<=0)throw StateError('Grabación SMB no disponible');
      _server=await HttpServer.bind(InternetAddress.loopbackIPv4,0);
      _server!.listen((request)=>unawaited(_serve(request)));
    }catch(_){await close();rethrow;}
  }
  Future<void> _serve(HttpRequest request)async{
    final res=request.response;
    try{
      if(_closed||request.uri.path!=_fileRoute||!['GET','HEAD'].contains(request.method)){res.statusCode=404;return;}
      var start=0,end=_size-1;
      final range=request.headers.value(HttpHeaders.rangeHeader);
      if(range!=null){
        final m=RegExp(r'^bytes=(\d*)-(\d*)$').firstMatch(range);
        if(m==null||(m.group(1)!.isEmpty&&m.group(2)!.isEmpty)){res.statusCode=416;res.headers.set('Content-Range','bytes */$_size');return;}
        if(m.group(1)!.isEmpty){
          final suffix=int.tryParse(m.group(2)!)??0;
          if(suffix<=0){res.statusCode=416;res.headers.set('Content-Range','bytes */$_size');return;}
          start=(_size-suffix).clamp(0,_size-1).toInt();
        }else{
          start=int.tryParse(m.group(1)!)??_size;
          if(m.group(2)!.isNotEmpty)end=(int.tryParse(m.group(2)!)??-1).clamp(-1,_size-1).toInt();
        }
        if(start>=_size||end<start){res.statusCode=416;res.headers.set('Content-Range','bytes */$_size');return;}
        res.statusCode=206;res.headers.set('Content-Range','bytes $start-$end/$_size');
      }
      res.headers.set('Accept-Ranges','bytes');
      res.headers.set('Cache-Control','no-store');
      res.headers.contentType=_mkv?ContentType('video','x-matroska'):ContentType('video','mp2t');
      res.contentLength=end-start+1;
      if(request.method=='HEAD')return;
      for(var offset=start;offset<=end&&!_closed;){
        final count=(end-offset+1).clamp(1,524288).toInt();
        final bytes=await _channel.invokeMethod<Uint8List>('recordingRead',{'id':_id,'offset':offset,'count':count});
        if(bytes==null||bytes.isEmpty)throw StateError('Lectura SMB incompleta');
        if(_closed)break;
        res.add(bytes);await res.flush();offset+=bytes.length;
      }
    }catch(e){if(!_closed)debugPrint('[VisionSMB] playback: ${e.runtimeType}');}
    finally{try{await res.close();}catch(_){}}
  }
  Future<void> close()async{
    if(_closed)return;_closed=true;
    try{await _server?.close(force:true);}catch(_){}
    final id=_id;_id=null;
    if(id!=null){try{await _channel.invokeMethod<void>('recordingClose',{'id':id});}catch(_){}}
  }
}
class _VisionGrowingSmb {
  _VisionGrowingSmb(this.key,this.name);
  final String key,name;
  static const _channel=MethodChannel('plezy/vision_smb');
  String? _id;
  bool _closed=false;
  Future<void> open()async{
    final job=_visionRecorder.jobs[key];
    if(job==null)throw StateError('Grabación no disponible');
    final info=await _channel.invokeMapMethod<String,dynamic>('recordingOpen',{'name':job['smbFile']??job['smbPartial']??name,'target':jsonEncode(job['smbTarget']),'growing':true});
    final id=info?['id'] as String?;
    if(id==null)throw StateError('No se pudo abrir la grabación SMB');
    if(_closed){await _channel.invokeMethod<void>('recordingClose',{'id':id});throw StateError('Sesión cerrada');}
    _id=id;
  }
  Future<int> length()async{
    final id=_id;if(id==null)throw StateError('Sesión cerrada');
    return await _channel.invokeMethod<int>('recordingLength',{'id':id})??0;
  }
  Future<Uint8List> read(int offset,int count)async{
    final id=_id;if(id==null||_closed)throw StateError('Sesión cerrada');
    return await _channel.invokeMethod<Uint8List>('recordingRead',{'id':id,'offset':offset,'count':count})??Uint8List(0);
  }
  Stream<List<int>> range(int start,int end)async*{
    while(start<end&&!_closed){
      final data=await read(start,(end-start).clamp(1,524288).toInt());
      if(data.isEmpty)throw StateError('Lectura SMB incompleta');
      yield data;start+=data.length;
    }
  }
  Future<void> close()async{
    _closed=true;final id=_id;_id=null;
    if(id!=null){try{await _channel.invokeMethod<void>('recordingClose',{'id':id});}catch(_){}}
  }
}
class _VisionChasePlayback {
  _VisionChasePlayback(this.key,this.partial,{this.nearLive=false,this.remote=false});
  final bool remote;
  _VisionGrowingSmb? _smb;
  Future<int> _length()async=>remote?await _smb!.length():await _file.length();
  final bool nearLive;
  int _lastManifestLog=0;
  int? _liveFirst;
  final String key,partial;
  HttpServer? _server;
  Timer? _timer;
  bool _closed=false,_scanning=false,ended=false;
  String? error;
  int _offset=0,_start=0;
  int? _firstPcr,_lastPcr,_pcrPid,_pmtPid;
  Uint8List? _pat,_pmt;
  final List<(int,int,double,Uint8List?,Uint8List?)> _segments=[];
  double get seconds=>_segments.fold<double>(0,(n,s)=>n+s.$3);
  String get url=>'http://127.0.0.1:${_server!.port}/recording.m3u8';
  bool get available=>_segments.isNotEmpty;
  bool get recording=>!ended&&error==null;
  File get _file {
    final path=_visionRecorder.jobs[key]?['path'];
    if(path is String&&File(path).existsSync())return File(path);
    final f=File(partial);
    if(f.existsSync())return f;
    return File(partial.endsWith('.part')?partial.substring(0,partial.length-5):partial);
  }
  Future<void> start() async {
    _server=await HttpServer.bind(InternetAddress.loopbackIPv4,0);
    if(_closed){await _server!.close(force:true);throw StateError('Sesión cerrada');}
    _server!.listen((r)=>unawaited(_serve(r)));
    if(remote){_smb=_VisionGrowingSmb(key,partial);await _smb!.open();}
    if(nearLive){
      // MPEG-TS captures are packet-aligned. Read only the recent tail when
      // rejoining a long recording; Chase Play still indexes from byte zero.
      final length=await _length();
      if(length>16*1024*1024){_offset=((length-16*1024*1024)~/188)*188;_start=_offset;}
    }
    await _scan();
    if(nearLive){
      // Catch up to the growing file before exposing a live playlist. Each scan
      // is bounded, but reopening a long recording may need multiple passes.
      final clock=Stopwatch()..start();
      while(!_closed&&!ended&&error==null&&clock.elapsedMilliseconds<20000){
        final length=await _length();
        if(length-_offset<256*1024)break;
        final previous=_offset;
        await _scan();
        if(_offset==previous)break;
      }
      if(!_closed&&!ended&&error==null&&(await _length())-_offset>=256*1024)throw StateError('No se pudo alcanzar el directo grabado');
    }
    if(_closed)return;
    _timer=Timer.periodic(Duration(milliseconds:nearLive?300:700),(_)=>unawaited(_scan()));
    final wait=Stopwatch()..start();
    while(!available&&!ended&&error==null&&!_closed&&wait.elapsedMilliseconds<20000){
      await Future<void>.delayed(const Duration(milliseconds:200));
    }
    if(!available)throw StateError(error??'Aún no hay suficiente vídeo grabado');
  }
  double _duration(){
    if(_firstPcr!=null&&_lastPcr!=null){
      final ticks=(_lastPcr!-_firstPcr!+(1<<33))%(1<<33);
      if(ticks>0&&ticks<20*90000)return ticks/90000;
    }
    return 0;
  }
  void _publish(int end,double duration){
    if(end-_start<188)return;
    _segments.add((_start,end,duration.clamp(0.1,15.0).toDouble(),_pat,_pmt));
    _start=end;_firstPcr=_lastPcr;
  }
  Future<void> _scan() async {
    if(_closed||_scanning||ended||error!=null)return;
    _scanning=true;
    RandomAccessFile? reader;
    try{
      final j=_visionRecorder.jobs[key];
      final finished=j!=null&&!['recording','stopping','scheduled'].contains(j['state']);
      int length;
      if(remote){length=await _smb!.length();}
      else{
        final f=_file;
        if(!await f.exists()){if(finished)throw StateError('Archivo no disponible');return;}
        reader=await f.open();length=await reader.length();
        await reader.setPosition(_offset);
      }
      // Bound each pass, even when opening a long recording on low-RAM devices.
      final limit=(_offset+16*1024*1024).clamp(0,length).toInt();
      while(!_closed&&_offset+188<=limit){
        final count=((limit-_offset).clamp(0,188*1024).toInt()~/188)*188;
        if(count==0)break;
        final data=remote?await _smb!.read(_offset,count):await reader!.read(count);
        if(data.length<188)break;
        var at=0;
        while(at+188<=data.length){
          if(data[at]!=0x47)throw StateError('MPEG-TS no sincronizado');
          final pid=((data[at+1]&31)<<8)|data[at+2];
          final payloadStart=(data[at+1]&64)!=0;
          final af=(data[at+3]>>4)&3;
          final flags=(af==2||af==3)&&data[at+4]>0?data[at+5]:0;
          if((af==2||af==3)&&data[at+4]>=7&&(flags&16)!=0){
            _pcrPid??=pid;
            if(pid==_pcrPid){
              final pcr=(data[at+6]<<25)|(data[at+7]<<17)|(data[at+8]<<9)|(data[at+9]<<1)|(data[at+10]>>7);
              _firstPcr??=pcr;_lastPcr=pcr;
            }
          }
          if(payloadStart&&(af==1||af==3)){
            final payload=at+(af==3?5+data[at+4]:4);
            if(payload<at+188){
              final table=payload+1+data[payload];
              if(pid==0&&table+12<=at+188&&data[table]==0){
                _pat=Uint8List.fromList(data.sublist(at,at+188));
                final end=(table+3+(((data[table+1]&15)<<8)|data[table+2])-4).clamp(at,at+188).toInt();
                for(var pos=table+8;pos+4<=end;pos+=4){
                  if(data[pos]!=0||data[pos+1]!=0){_pmtPid=((data[pos+2]&31)<<8)|data[pos+3];break;}
                }
              }else if(pid==_pmtPid){_pmt=Uint8List.fromList(data.sublist(at,at+188));}
            }
          }
          final pos=_offset+at,elapsed=_duration();
          if(pos-_start>=377&&((elapsed>=4&&(flags&64)!=0&&payloadStart)||elapsed>=8||pos-_start>=12*1024*1024)){
            if(elapsed<=0)throw StateError('No se pudo determinar el tiempo MPEG-TS');
            _publish(pos,elapsed);
          }
          at+=188;
        }
        _offset+=at;
        if(!remote&&at!=data.length)await reader!.setPosition(_offset);
        // Yield regularly so the TV interface and recorder polling stay responsive.
        await Future<void>.delayed(Duration.zero);
      }
      if(finished&&_offset+188>length){
        if(_offset>_start)_publish(_offset,_duration()>0?_duration():0.1);
        ended=true;_timer?.cancel();
      }
    }catch(e){
      if(!_closed){error='No se pudo indexar la grabación: ${e.runtimeType}';ended=true;_timer?.cancel();debugPrint('[VisionChase] $e');}
    }finally{try{await reader?.close();}catch(_){}_scanning=false;}
  }
  Future<void> _serve(HttpRequest request) async {
    final response=request.response;
    try{
      if(_closed||request.method!='GET'){response.statusCode=404;return;}
      response.headers.set('Cache-Control','no-store');
      if(request.uri.path=='/recording.m3u8'){
        response.headers.contentType=ContentType('application','vnd.apple.mpegurl');
        // Start near the edge; subsequently retain a safe live window so
        // slower playlist reloads cannot discard segments still being played.
        var first=0;
        if(nearLive){
          first=_liveFirst??(_segments.length-3).clamp(0,_segments.length).toInt();
          var remaining=_segments.skip(first).fold<double>(0,(n,s)=>n+s.$3);
          while(first<_segments.length-3&&remaining-_segments[first].$3>=45){remaining-=_segments[first].$3;first++;}
          _liveFirst=first;
        }
        final lines=['#EXTM3U','#EXT-X-VERSION:3','#EXT-X-TARGETDURATION:15','#EXT-X-MEDIA-SEQUENCE:$first',if(!nearLive)'#EXT-X-PLAYLIST-TYPE:EVENT',if(!nearLive)'#EXT-X-START:TIME-OFFSET=0.0,PRECISE=YES'];
        if(nearLive){final now=DateTime.now().millisecondsSinceEpoch;if(now-_lastManifestLog>=10000){_lastManifestLog=now;debugPrint('[VisionChase] shared manifest first=$first last=${_segments.length-1} duration=${seconds.toStringAsFixed(1)} ended=$ended');}}
        for(var i=first;i<_segments.length;i++){lines.add('#EXTINF:${_segments[i].$3.toStringAsFixed(3)},');lines.add('segment_$i.ts');}
        if(ended)lines.add('#EXT-X-ENDLIST');
        response.write(lines.join('\n')+'\n');
      }else{
        final match=RegExp(r'^/segment_(\d+)\.ts$').firstMatch(request.uri.path);
        final i=match==null?-1:int.parse(match.group(1)!);
        if(i<0||i>=_segments.length){response.statusCode=404;return;}
        final seg=_segments[i];
        response.headers.contentType=ContentType('video','mp2t');
        response.contentLength=seg.$2-seg.$1+(seg.$4?.length??0)+(seg.$5?.length??0);
        if(seg.$4!=null)response.add(seg.$4!);
        if(seg.$5!=null)response.add(seg.$5!);
        await response.addStream(remote?_smb!.range(seg.$1,seg.$2):_file.openRead(seg.$1,seg.$2));
      }
    }catch(e){if(!_closed&&nearLive)debugPrint('[VisionChase] shared HTTP: ${e.runtimeType}');}finally{try{await response.close();}catch(_){}}
  }
  Future<void> close() async {
    _closed=true;_timer?.cancel();
    try{await _server?.close(force:true);}catch(_){}
    await _smb?.close();
  }
}

class _VisionTimeshiftBuffer {
  static const int localMaxBytes=512*1024*1024;
  final int maxBytes;
  final bool remote;
  static const _smb=MethodChannel('plezy/vision_smb');
  String? _remoteId;
  Future<int> free()async=>await _smb.invokeMethod<int>('tsFree',{'id':_remoteId})??0;
  Stream<List<int>> _remoteRange(int index,int length)async*{
    var offset=0;
    while(offset<length&&!_closed){
      final data=await _smb.invokeMethod<Uint8List>('tsRead',{'id':_remoteId,'index':index,'offset':offset,'count':(length-offset).clamp(1,524288).toInt()});
      if(data==null||data.isEmpty)throw StateError('Segmento SMB incompleto');
      yield data;offset+=data.length;
    }
  }
  static const int reserveBytes=500*1024*1024;
  final String source;
  final Future<bool> Function() canContinue;
  final void Function() changed;
  _VisionTimeshiftBuffer(this.source,{required this.canContinue,required this.changed,this.remote=false,this.maxBytes=localMaxBytes});
  final HttpClient _client=HttpClient()..connectionTimeout=const Duration(seconds:12);
  HttpServer? _server;
  Directory? _dir;
  StreamIterator<List<int>>? _input;
  Future<void>? _task;
  final _attached=Completer<bool>();
  Future<bool> get attached=>_attached.future;
  bool _closed=false,_ending=false;
  bool ended=false;
  String reason='';
  int bytes=0;
  final List<(File?,double,int)> _segments=[];
  double get seconds=>_segments.fold<double>(0,(n,s)=>n+s.$2);
  bool get available=>_segments.isNotEmpty;
  String get url=>'http://127.0.0.1:${_server!.port}/timeshift.m3u8';
  Future<void> start() async {
    if(remote){
      final id=await _smb.invokeMethod<String>('tsOpen');
      if(id==null)throw StateError('Timeshift SMB no disponible');
      if(_closed){await _smb.invokeMethod<void>('tsClose',{'id':id});throw StateError('Timeshift cerrado');}
      _remoteId=id;
    }else{
      final cache=await getTemporaryDirectory();
      if(_closed)throw StateError('Timeshift cerrado');
      final root=Directory('${cache.path}/vision_timeshift');
      await root.create(recursive:true);
      if(_closed)throw StateError('Timeshift cerrado');
      _dir=await root.createTemp('session_');
      if(_closed){await _dir!.delete(recursive:true);throw StateError('Timeshift cerrado');}
    }
    _server=await HttpServer.bind(InternetAddress.loopbackIPv4,0);
    if(_closed){await _server!.close(force:true);throw StateError('Timeshift cerrado');}
    _server!.listen((request){unawaited(_serve(request));});
    _task=_capture();
  }
  Future<void> _serve(HttpRequest request) async {
    final response=request.response;
    try{
      if(_closed||request.method!='GET'){response.statusCode=404;return;}
      if(request.uri.path=='/timeshift.m3u8'){
        response.headers.contentType=ContentType('application','vnd.apple.mpegurl');
        response.headers.set('Cache-Control','no-store');
        final lines=['#EXTM3U','#EXT-X-VERSION:3','#EXT-X-TARGETDURATION:12','#EXT-X-MEDIA-SEQUENCE:0','#EXT-X-PLAYLIST-TYPE:EVENT','#EXT-X-START:TIME-OFFSET=0.0'];
        for(var i=0;i<_segments.length;i++){lines.add('#EXTINF:${_segments[i].$2.toStringAsFixed(3)},');lines.add('segment_$i.ts');}
        if(ended)lines.add('#EXT-X-ENDLIST');
        response.write(lines.join('\n')+'\n');
      }else{
        final match=RegExp(r'^/segment_(\d+)\.ts$').firstMatch(request.uri.path);
        final i=match==null?-1:int.parse(match.group(1)!);
        if(i<0||i>=_segments.length){response.statusCode=404;return;}
        final seg=_segments[i];
        response.headers.contentType=ContentType('video','mp2t');
        response.contentLength=seg.$3;
        await response.addStream(remote?_remoteRange(i,seg.$3):seg.$1!.openRead());
      }
    }catch(_){}finally{try{await response.close();}catch(_){}}
  }
  Future<void> _capture() async {
    var segment=BytesBuilder();
    var pending=Uint8List(0);
    final wall=Stopwatch()..start();
    var lastCheck=0,segmentAt=0;
    int? firstPcr,lastPcr,pcrPid,pmtPid;
    Uint8List? pat,pmt;
    bool aligned=false;
    double elapsed(){
      if(firstPcr!=null&&lastPcr!=null){
        final ticks=(lastPcr!-firstPcr!+(1<<33))%(1<<33);
        if(ticks>0&&ticks<12*90000)return ticks/90000;
      }
      return (wall.elapsedMilliseconds-segmentAt)/1000;
    }
    Future<void> flush() async {
      if(segment.length<377||_closed)return;
      final data=segment.takeBytes();
      final duration=elapsed().clamp(0.1,12.0).toDouble();
      if(bytes+data.length>maxBytes){reason='Límite de búfer alcanzado';_ending=true;return;}
      File? file;
      if(remote){
        final ok=await _smb.invokeMethod<bool>('tsWrite',{'id':_remoteId,'index':_segments.length,'data':data});
        if(ok!=true)throw StateError('No se pudo escribir el segmento SMB');
      }else{
        file=File('${_dir!.path}/segment_${_segments.length}.ts');
        await file.writeAsBytes(data,flush:false);
      }
      bytes+=data.length;_segments.add((file,duration,data.length));
      if(_segments.length<=5||_segments.length%15==0)debugPrint('[VisionTS] segment ${_segments.length} duration=${duration.toStringAsFixed(3)}s media=${seconds.toStringAsFixed(3)}s wall=${wall.elapsedMilliseconds}ms PCR=${firstPcr!=null&&lastPcr!=null}');
      changed();
      segment=BytesBuilder();
      if(pat!=null)segment.add(pat!);
      if(pmt!=null)segment.add(pmt!);
      segmentAt=wall.elapsedMilliseconds;firstPcr=lastPcr;
    }
    try{
      final req=await _client.getUrl(Uri.parse(source));
      final response=await req.close().timeout(const Duration(seconds:20));
      if(response.statusCode!=200)throw StateError('HTTP ${response.statusCode}');
      final type=response.headers.contentType?.mimeType.toLowerCase()??'';
      if(['mpegurl','dash','html','json'].any(type.contains))throw StateError('Formato no compatible');
      _input=StreamIterator(response.timeout(const Duration(seconds:20)));
      if(!_attached.isCompleted)_attached.complete(true);
      while(!_closed&&!_ending&&await _input!.moveNext()){
        if(wall.elapsedMilliseconds-lastCheck>=1000||lastCheck==0){
          lastCheck=wall.elapsedMilliseconds;
          if(!await canContinue()){reason='Búfer detenido: espacio o conexión reservada';break;}
        }
        final chunk=_input!.current;
        final data=Uint8List(pending.length+chunk.length);
        data.setAll(0,pending);data.setAll(pending.length,chunk);
        var at=0;
        if(!aligned){
          while(at+376<data.length&&!(data[at]==0x47&&data[at+188]==0x47&&data[at+376]==0x47))at++;
          if(at+376>=data.length){
            if(wall.elapsedMilliseconds>10000)throw StateError('No es MPEG-TS');
            pending=Uint8List.fromList(data.sublist(at));continue;
          }
          aligned=true;segmentAt=wall.elapsedMilliseconds;
        }
        while(at+188<=data.length&&!_closed&&!_ending){
          if(data[at]!=0x47)throw StateError('Sincronización MPEG-TS perdida');
          final packet=Uint8List.sublistView(data,at,at+188);at+=188;
          final pid=((packet[1]&31)<<8)|packet[2];
          final payloadStart=(packet[1]&64)!=0;
          final af=(packet[3]>>4)&3;
          final adaptation=af==2||af==3;
          final flags=adaptation&&packet[4]>0?packet[5]:0;
          if(adaptation&&packet[4]>=7&&(flags&16)!=0){
            pcrPid??=pid;
            if(pid==pcrPid){
              final pcr=(packet[6]<<25)|(packet[7]<<17)|(packet[8]<<9)|(packet[9]<<1)|(packet[10]>>7);
              firstPcr??=pcr;lastPcr=pcr;
            }
          }
          if(payloadStart&&(af==1||af==3)){
            final payload=af==3?5+packet[4]:4;
            if(payload<188){
              final table=payload+1+packet[payload];
              if(pid==0&&table+12<=188&&packet[table]==0){
                pat=Uint8List.fromList(packet);
                final end=(table+3+(((packet[table+1]&15)<<8)|packet[table+2])-4).clamp(0,188).toInt();
                for(var pos=table+8;pos+4<=end;pos+=4){
                  if(packet[pos]!=0||packet[pos+1]!=0){pmtPid=((packet[pos+2]&31)<<8)|packet[pos+3];break;}
                }
              }else if(pid==pmtPid){pmt=Uint8List.fromList(packet);}
            }
          }
          final time=elapsed();
          // Publish the first segment as early as possible at a random-access point.
          // Keep the normal segment cadence for the rest of the session.
          final firstSegment=_segments.isEmpty;
          final minSeconds=firstSegment?0.5:4.0;
          final maxSeconds=firstSegment?2.0:8.0;
          if(segment.length>377&&((time>=minSeconds&&(flags&64)!=0&&payloadStart)||time>=maxSeconds||segment.length>=12*1024*1024)){
            if(!await canContinue()){reason='Búfer detenido: espacio o conexión reservada';_ending=true;break;}
            await flush();
            if(bytes>=maxBytes-12*1024*1024){reason='Límite de búfer alcanzado';_ending=true;}
          }
          if(!_ending)segment.add(packet);
        }
        pending=Uint8List.fromList(data.sublist(at));
      }
      if(!_closed&&!_ending&&reason.isEmpty){if(await canContinue())await flush();if(reason.isEmpty)reason='La fuente dejó de emitir';}
    }catch(e){if(!_closed&&reason.isEmpty)reason='Error de Timeshift: ${e.runtimeType}';}
    finally{
      _client.close(force:true);
      try{await _input?.cancel();}catch(_){}
      if(!_attached.isCompleted)_attached.complete(false);
      ended=true;
      if(!_closed)changed();
    }
  }
  Future<void> close() async {
    if(_closed)return;_closed=true;_ending=true;
    _client.close(force:true);
    try{await _input?.cancel();}catch(_){}
    try{await _server?.close(force:true);}catch(_){}
    try{await _task;}catch(_){}
    try{await _dir?.delete(recursive:true);}catch(_){}
    final id=_remoteId;_remoteId=null;
    if(id!=null){try{await _smb.invokeMethod<void>('tsClose',{'id':id});}catch(e){debugPrint('[VisionTS] SMB cleanup: ${e.runtimeType}');}}
  }
}


Future<Map<String,dynamic>?> _visionFetchListAccount(Map<String,String> list) async{
    final uri=Uri.tryParse(list['url']??'');if(uri==null||!['http','https'].contains(uri.scheme)||uri.host.isEmpty)return null;
    final user=_isXtream(list)?list['user']:uri.queryParameters['username'];
    final password=_isXtream(list)?list['password']:uri.queryParameters['password'];
    if(user==null||password==null||user.isEmpty||password.isEmpty)return null;
    final base=_isXtream(list)?uri:uri.replace(path:uri.path.substring(0,uri.path.lastIndexOf('/')+1),query:'',fragment:'');
    final client=http.Client();
    try{
      final response=await client.get(_xcEndpoint(base,'player_api.php',{'username':user,'password':password})).timeout(const Duration(seconds:12));
      if(response.statusCode!=200)throw StateError('Respuesta no disponible');
      final decoded=await compute(_decodeXtreamJson,response.bodyBytes);
      if(decoded is! Map||decoded['user_info'] is! Map)throw StateError('Respuesta no disponible');
      return Map<String,dynamic>.from(decoded['user_info'] as Map);
    }finally{client.close();}
  }

class _VisionRecorder {
  final Map<String,Map<String,dynamic>> jobs={};
  final Map<String,HttpClient> clients={};
  Future<void>? _loading;
  Timer? _timer;
  bool _busy=false;
  static const _native=MethodChannel('plezy/vision_recording');
  bool exactAlarm=true;
  bool _refreshingNative=false;
  String _lastNative='';
  void _applyNative(String raw){
    if(raw==_lastNative)return;
    final decoded=jsonDecode(raw) as Map;
    jobs.clear();writing.clear();
    for(final e in decoded.entries){final j=Map<String,dynamic>.from(e.value as Map);jobs[e.key.toString()]=j;if(j['writing']==true&&['recording','stopping'].contains(j['state']))writing.add(e.key.toString());}
    _lastNative=raw;changes.value++;
  }
  Future<void> _nativeSnapshot() async {
    if(_refreshingNative)return;_refreshingNative=true;
    try{final raw=await _native.invokeMethod<String>('snapshot');if(raw!=null)_applyNative(raw);}catch(e){debugPrint('[VisionREC] snapshot: ${e.runtimeType}');}finally{_refreshingNative=false;}
  }
  Future<void> _refreshAlarm() async{if(!Platform.isAndroid)return;final value=await _native.invokeMethod<bool>('exact')??false;if(value!=exactAlarm){exactAlarm=value;changes.value++;}}
  Future<Map<String,dynamic>> storage() async {await initialize();return Map<String,dynamic>.from(jsonDecode(await _native.invokeMethod<String>('storage')??'{}') as Map);}
  Future<String> diagnostics() async=>await _native.invokeMethod<String>('diagnostics')??'';
  Future<String> analyzeTs(Map job) async=>await _native.invokeMethod<String>('analyzeTs',{'job':jsonEncode(job)})??'Sin datos';
  Future<String> repairTs(Map job) async=>await _native.invokeMethod<String>('repairTs',{'job':jsonEncode(job)})??'Sin datos';
  Future<Map<String,dynamic>> repairTsProgress() async=>await _native.invokeMapMethod<String,dynamic>('repairTsProgress')??{};
  Future<void> repairTsCancel() async=>await _native.invokeMethod<void>('repairTsCancel');
  bool autoRepairTs=false;
  Future<void> loadAutoRepairTs() async{if(Platform.isAndroid)autoRepairTs=await _native.invokeMethod<bool>('autoRepairTs')??false;}
  Future<void> toggleAutoRepairTs() async{autoRepairTs=await _native.invokeMethod<bool>('autoRepairTs',{'enabled':!autoRepairTs})??false;}
  Future<void> cancelAutoRepairTs(String key) async=>await _native.invokeMethod<void>('cancelAutoRepairTs',{'key':key});
  Future<void> purgeEmpty(bool remote) async {final raw=await _native.invokeMethod<String>('purgeEmpty',{'remote':remote});if(raw!=null)_applyNative(raw);}
  Future<void> manageFile(String name,{required bool recover}) async {final raw=await _native.invokeMethod<String>(recover?'recoverFile':'removeFile',{'name':name});if(raw!=null)_applyNative(raw);}
  Future<void> alarmSettings() async{if(!Platform.isAndroid)return;await _native.invokeMethod<void>('alarmSettings');await _refreshAlarm();}
  int before=0,after=0,maxTotal=2,maxProvider=1;
  final Map<String,int> _providerLimits={};
  final Map<String,int> _detectedLimits={};
  Future<void>? _providerRefresh;
  int providerLimit(String url)=>_providerLimits[provider(url)]??maxProvider;
  int channelLimit(_Channel c)=>_providerLimits['list:${c.source}']??providerLimit(c.url);
  Future<void> refreshProviderLimits({bool force=false}) {
    return _providerRefresh??=_refreshProviderLimits(force).whenComplete(()=>_providerRefresh=null);
  }
  Future<void> _refreshProviderLimits(bool force) async {
    final prefs=await SharedPreferences.getInstance();
    final lists=_iptvLists(prefs);
    final cache=<String,dynamic>{};
    try{cache.addAll(Map<String,dynamic>.from(jsonDecode(prefs.getString('vision_iptv_connection_cache')??'{}') as Map));}catch(_){}
    final now=DateTime.now().millisecondsSinceEpoch;
    final next=<String,int>{};
    final detected=<String,int>{};
    final entries=await Future.wait(lists.where((l)=>l['active']=='true').map((list)async{
      final host=provider(list['url']??'');
      final key=_playlistKey(list);
      final cached=cache[key];
      int? limit=cached is Map?(cached['limit'] as num?)?.toInt():null;
      final age=cached is Map?now-((cached['time'] as num?)?.toInt()??0):now;
      final manual=int.tryParse(list['connectionLimit']??'');
      if(force||age>21600000||cached==null){
        try{
          final account=await _visionFetchListAccount(list);
          final reported=int.tryParse(account?['max_connections']?.toString()??'');
          if(reported!=null&&reported>0)limit=reported;
          cache[key]={'limit':limit,'time':now};
        }catch(_){}
      }
      return (host,manual!=null&&manual>0?manual:limit,limit,list['id']??'');
    }));
    for(final entry in entries){
      final (host,limit,auto,source)=entry;
      if(host.isEmpty)continue;
      if(auto!=null&&auto>0)detected[host]=auto;
      final effective=limit??maxProvider;
      if(source.isNotEmpty){next['list:$source']=effective;if(auto!=null&&auto>0)detected['list:$source']=auto;}
      final old=next[host];
      next[host]=old==null||effective<old?effective:old;
    }
    await prefs.setString('vision_iptv_connection_cache',jsonEncode(cache));
    if(Platform.isAndroid)await _native.invokeMethod<void>('limits',{'total':maxTotal,'provider':maxProvider,'providerLimits':jsonEncode(next)});
    _providerLimits..clear()..addAll(next);
    _detectedLimits..clear()..addAll(detected);
    changes.value++;
  }
  bool notifyStart=true;
  bool useSmb=false;
  static const _smbChannel=MethodChannel('plezy/vision_smb');
  final Map<String,Map<String,dynamic>> networkCatalog={};
  bool catalogUnavailable=false;
  bool _sameRemote(Map a,Map b){
    final x=a['smbTarget'],y=b['smbTarget'];
    return a['smbFile']!=null&&a['smbFile']==b['smbFile']&&x is Map&&y is Map&&['host','share','dir'].every((k)=>x[k]==y[k]);
  }
  Iterable<MapEntry<String,Map<String,dynamic>>> get completedEntries sync*{
    yield* jobs.entries.where((e)=>!active(e.value));
    yield* networkCatalog.entries.where((e)=>!jobs.values.any((j)=>_sameRemote(j,e.value)));
  }
  Future<void> refreshNetworkCatalog()async{
    if(!Platform.isAndroid)return;
    try{
      final raw=await _smbChannel.invokeMethod<String>('recordingCatalog');
      final decoded=jsonDecode(raw??'{}') as Map;
      networkCatalog.clear();
      for(final e in decoded.entries){networkCatalog[e.key.toString()]=Map<String,dynamic>.from(e.value as Map);}
      catalogUnavailable=false;
    }catch(_){networkCatalog.clear();catalogUnavailable=useSmb;}
  }
  Future<void> setStorage(bool smb) async {
    if(smb){if(!Platform.isAndroid)throw StateError('SMB requiere Android');await _smbChannel.invokeMethod<bool>('testRecording');}
    final prefs=await SharedPreferences.getInstance();await prefs.setBool('vision_rec_use_smb',smb);useSmb=smb;changes.value++;
  }
  Future<void> toggleNotice() async {notifyStart=!notifyStart;final prefs=await SharedPreferences.getInstance();await prefs.setBool('vision_rec_notify_start',notifyStart);changes.value++;}
  final changes=ValueNotifier<int>(0);
  final Set<String> writing={};
  int get recordingCount=>writing.length;
  static const _key='vision_rec_jobs_v1';
  Future<Directory> directory() async {
    final base=await getApplicationDocumentsDirectory();
    return Directory('${base.path}/Recordings').create(recursive:true);
  }
  Future<void> initialize()=>_loading??=_initialize();
  Future<void> _initialize() async {
    final prefs=await SharedPreferences.getInstance();
    notifyStart=prefs.getBool('vision_rec_notify_start')??true;
    useSmb=Platform.isAndroid&&(prefs.getBool('vision_rec_use_smb')??false);
    maxTotal=prefs.getInt('vision_rec_max_total')??2;maxProvider=prefs.getInt('vision_rec_max_provider')??1;
    before=prefs.getInt('vision_rec_before')??0;after=prefs.getInt('vision_rec_after')??0;
    if(Platform.isAndroid){
      final dir=await directory();
      final raw=await _native.invokeMethod<String>('initialize',{'jobs':prefs.getString(_key)??'{}','directory':dir.path,'total':maxTotal,'provider':maxProvider});
      if(raw!=null)_applyNative(raw);
      await _refreshAlarm();
      unawaited(refreshProviderLimits().catchError((Object e){debugPrint('[VisionREC] provider limits: ${e.runtimeType}');}));
      _timer=Timer.periodic(const Duration(seconds:2),(_)=>unawaited(_nativeSnapshot()));
      return;
    }
    try {
      final raw=jsonDecode(prefs.getString(_key)??'{}') as Map;
      for(final e in raw.entries){
        final job=Map<String,dynamic>.from(e.value as Map);
        if(job['state']=='recording'||job['state']=='stopping')job['state']='interrupted';
        job['programmeId']??=e.key.toString();
        jobs[e.key.toString()]=job;
      }
    }catch(_){}
    await _save();
    _timer=Timer.periodic(const Duration(seconds:2),(_)=>unawaited(_tick()));
    unawaited(_tick());
  }
  Future<void> _save() async {
    final prefs=await SharedPreferences.getInstance();
    await prefs.setString(_key,jsonEncode(jobs));
    changes.value++;
  }
  Future<void> margins({int? pre,int? post}) async {
    final prefs=await SharedPreferences.getInstance();
    if(pre!=null){before=pre;await prefs.setInt('vision_rec_before',pre);}
    if(post!=null){after=post;await prefs.setInt('vision_rec_after',post);}
  }
  String id(_Channel c,_Programme p)=>jsonEncode([c.favoriteId,p.start.millisecondsSinceEpoch]);
  bool active(Map j)=>['scheduled','recording','stopping'].contains(j['state']);
  String? activeId(_Channel c,_Programme p){
    final base=id(c,p);
    for(final e in jobs.entries){if(e.value['programmeId']==base&&active(e.value))return e.key;}
    return null;
  }
  Future<int> fileSize(Map j) async {
    if(j['storage']=='smb')return (j['bytes'] as num?)?.toInt()??0;
    final path=j['path']??j['partial'];if(path is! String)return 0;
    try{return await File(path).length();}catch(_){return 0;}
  }
  Future<void> delete(String key) async {
    final j=jobs[key]??networkCatalog[key];if(j==null||active(j))return;
    if(j['storage']=='smb'){
      final name=j['smbFile']??j['smbPartial'];
      if(name is String){
        await _smbChannel.invokeMethod<bool>('recordingDelete',{'name':name,'target':jsonEncode(j['smbTarget'])});
        networkCatalog.removeWhere((_,v)=>_sameRemote(j,v));
      }
      if(!jobs.containsKey(key))return;
    }
    if(Platform.isAndroid){final raw=await _native.invokeMethod<String>('delete',{'key':key});if(raw!=null)_applyNative(raw);return;}
    final path=j['path'];
    if(path is String){final f=File(path);if(await f.exists())await f.delete();}
    jobs.remove(key);await _save();
  }
  bool supported(_Channel c){
    final uri=Uri.tryParse(c.url);
    return uri!=null&&['http','https'].contains(uri.scheme)&&uri.host.isNotEmpty&&(c.drmType??'').isEmpty&&(c.drmLicense??'').isEmpty&&!uri.path.toLowerCase().endsWith('.m3u8')&&!uri.path.toLowerCase().endsWith('.mpd')&&!['hls','dash','mpd'].contains((c.manifestType??'').toLowerCase());
  }
  String provider(String url)=>Uri.tryParse(url)?.host.toLowerCase()??'';
  List<String> connectionBlockers(_Channel channel,{bool reserveSoon=false}){
    final now=DateTime.now().millisecondsSinceEpoch;
    final same=jobs.entries.where((e)=>provider(e.value['url'] as String)==provider(channel.url)&&(['recording','stopping'].contains(e.value['state'])||(reserveSoon&&e.value['state']=='scheduled'&&(e.value['start'] as int)<=now+15000&&(e.value['stop'] as int)>now))).map((e)=>e.key).toList();
    final limit=channelLimit(channel);
    final other=same.where((key)=>jobs[key]?['url']!=channel.url).toList();
    final distinct=other.map((key)=>jobs[key]?['url']).toSet();
    if(same.any((key)=>jobs[key]?['url']==channel.url)&&supported(channel))return <String>[];
    if(distinct.length<limit)return <String>[];
    final blocked=distinct.take(distinct.length-limit+1).toSet();
    return other.where((key)=>blocked.contains(jobs[key]?['url'])).toList();
  }
  Future<void> refreshConnections() async {await initialize();if(Platform.isAndroid)await _nativeSnapshot();}
  Future<void> limits({int? total,int? perProvider}) async{
    final prefs=await SharedPreferences.getInstance();
    if(total!=null){maxTotal=total;await prefs.setInt('vision_rec_max_total',total);}
    if(perProvider!=null){maxProvider=perProvider;await prefs.setInt('vision_rec_max_provider',perProvider);}
    await refreshProviderLimits();
    changes.value++;
  }
  List<MapEntry<String,Map<String,dynamic>>> conflicts(_Channel c,_Programme p){
    final now=DateTime.now().millisecondsSinceEpoch;
    final start=p.start.subtract(Duration(minutes:before)).millisecondsSinceEpoch;
    final from=start<now?now:start;
    final stop=p.stop.add(Duration(minutes:after)).millisecondsSinceEpoch;
    final overlaps=jobs.entries.where((e)=>active(e.value)&&e.value['state']!='stopping'&&(e.value['stop'] as int)>from&&(e.value['start'] as int)<stop).toList();
    final blocked=<String,MapEntry<String,Map<String,dynamic>>>{};
    final points=<int>{from,for(final e in overlaps) if((e.value['start'] as int)>from)e.value['start'] as int};
    for(final at in points){
      final concurrent=overlaps.where((e)=>(e.value['start'] as int)<=at&&(e.value['stop'] as int)>at).toList();
      final same=concurrent.where((e)=>provider(e.value['url'] as String)==provider(c.url)).toList();
      if(concurrent.length>=maxTotal){for(final e in concurrent)blocked[e.key]=e;}
      if(same.map((e)=>e.value['url']).where((url)=>url!=c.url).toSet().length >=channelLimit(c)){for(final e in same)blocked[e.key]=e;}
    }
    return blocked.values.toList();
  }
  String marker(_Channel c,_Programme p){
    final key=activeId(c,p);
    if(key==null)return '';
    if(writing.contains(key))return 'rec';
    return jobs[key]?['state']=='scheduled'?'scheduled':'';
  }
  Future<void> schedule(_Channel c,_Programme p,String name,{required String displayLogo,_Channel? captureSource,List<_Channel> candidates=const []}) async {
    await initialize();
    final source=captureSource??c;
    if(!supported(source)||!p.stop.isAfter(DateTime.now()))return;
    if(activeId(c,p)!=null||conflicts(source,p).isNotEmpty)return;
    final base=id(c,p),key=jsonEncode([base,DateTime.now().microsecondsSinceEpoch]);
    final start=p.start.subtract(Duration(minutes:before)).millisecondsSinceEpoch;
    final stop=p.stop.add(Duration(minutes:after)).millisecondsSinceEpoch;
    final job=<String,dynamic>{'programmeId':base,'year':p.year??_visionYearFromDescription(p.displayDescription),'poster':p.poster,'logo':displayLogo,'displayLogo':displayLogo,'coloredTitle':p.title,'subtitle':p.subtitle,'sourceLabel':'Fuente: ${source.sourceName} / ${source.group}','programmeStart':p.start.millisecondsSinceEpoch,'programmeStop':p.stop.millisecondsSinceEpoch,'description':p.displayDescription,'title':epgPlainText(p.title),'name':name,'url':source.url,'sourceId':source.source,'start':start,'stop':stop,'state':'scheduled','storage':useSmb?'smb':'local'};
    if(start>DateTime.now().millisecondsSinceEpoch&&candidates.isNotEmpty)job['captureCandidates']=[for(final item in candidates) {'id':item.favoriteId,'url':item.url,'sourceId':item.source,'sourceLabel':'Fuente: ${item.sourceName} / ${item.group}'}];
    if(Platform.isAndroid){final raw=await _native.invokeMethod<String>('schedule',{'key':key,'job':jsonEncode(job)});if(raw!=null)_applyNative(raw);return;}
    jobs[key]=job;await _save();unawaited(_tick());
  }
  Future<void> cancel(String key) async {
    final j=jobs[key];if(j==null)return;
    if(Platform.isAndroid){final raw=await _native.invokeMethod<String>('cancel',{'key':key});if(raw!=null)_applyNative(raw);return;}
    if(j['state']=='scheduled'){jobs.remove(key);}
    else if(j['state']=='recording'){j['state']='stopping';clients[key]?.close(force:true);}
    await _save();
  }
  Future<void> _tick() async {
    if(_busy)return;_busy=true;
    try {
      final now=DateTime.now().millisecondsSinceEpoch;
      for(final e in jobs.entries.toList()){
        final j=e.value;
        if(j['state']!='scheduled')continue;
        if(now>=(j['stop'] as int)){j['state']='missed';await _save();continue;}
        if(now>=(j['start'] as int)&&clients.length<maxTotal&&clients.keys.where((key)=>provider(jobs[key]!['url'] as String)==provider(j['url'] as String)).length<providerLimit(j['url'] as String)){
          j['state']='recording';j['captureStart']=now;
          final client=HttpClient()..connectionTimeout=const Duration(seconds:12);
          clients[e.key]=client;
          await _save();unawaited(_capture(e.key,j,client));
        }
      }
    }finally{_busy=false;}
  }
  Future<void> _capture(String key,Map<String,dynamic> j,HttpClient client) async {
    RandomAccessFile? output;
    File? partial;
    int bytes=0;
    Timer? deadline;
    bool complete=false;
    try {
      final remaining=(j['stop'] as int)-DateTime.now().millisecondsSinceEpoch;
      if(remaining<=0)throw StateError('expired');
      deadline=Timer(Duration(milliseconds:remaining),(){complete=true;client.close(force:true);});
      final request=await client.getUrl(Uri.parse(j['url'] as String));
      final response=await request.close().timeout(const Duration(seconds:15));
      if(response.statusCode!=200)throw StateError('HTTP ${response.statusCode}');
      final type=response.headers.contentType?.mimeType.toLowerCase()??'';
      if(type.contains('mpegurl')||type.contains('dash')||type.contains('html')||type.contains('json'))throw StateError('unsupported stream');
      final dir=await directory();
      final name=(j['title'] as String).replaceAll(RegExp(r'[^a-zA-Z0-9 _-]'),'_').trim();
      final safe=name.isEmpty?'Programa':name.substring(0,name.length>90?90:name.length);
      partial=File('${dir.path}/${DateTime.now().millisecondsSinceEpoch}_$safe.ts.part');
      final probe=<int>[];
      await for(final chunk in response.timeout(const Duration(seconds:20))){
        if(j['state']=='stopping'||complete)break;
        if(output==null){
          probe.addAll(chunk);
          if(probe.length<377)continue;
          if(probe[0]!=0x47||probe[188]!=0x47||probe[376]!=0x47)throw StateError('not MPEG-TS');
          output=await partial.open(mode:FileMode.write);
          await output.writeFrom(probe);bytes+=probe.length;probe.clear();writing.add(key);changes.value++;
        }else{await output.writeFrom(chunk);bytes+=chunk.length;}
      }
      if(!complete&&j['state']!='stopping')throw StateError('stream ended');
    }catch(_){
      if(!complete&&j['state']!='stopping')j['state']='failed';
    }finally{
      deadline?.cancel();client.close(force:true);j['captureEnd']=DateTime.now().millisecondsSinceEpoch;
      try {
        await output?.close();
        if(partial!=null&&bytes>0){
          final file=await partial.rename(partial.path.substring(0,partial.path.length-5));
          j['path']=file.path;j['bytes']=bytes;
        }
      }catch(_){j['state']='failed';}
      if(j['state']!='failed')j['state']=bytes==0?'failed':complete?'completed':j['state']=='stopping'?'stopped':'failed';
      writing.remove(key);clients.remove(key);await _save();
    }
  }
}

Future<void> _showIptvRemoteHelp(BuildContext context) async {
  await showDialog<void>(
    context: context,
    useRootNavigator: false,
    builder: (_) => const _IptvRemoteHelp(),
  );
}

class _IptvRemoteHelp extends StatefulWidget {
  const _IptvRemoteHelp();
  @override
  State<_IptvRemoteHelp> createState() => _IptvRemoteHelpState();
}

class _IptvRemoteHelpState extends State<_IptvRemoteHelp> {
  static const _pages = <(String, IconData, List<(String, String)>)>[
    ('Pantalla completa', Icons.tv, [
      ('↑ / ↓', 'Siguiente / anterior canal del grupo actual.'),
      ('OK', 'Mostrar la barra de información del canal.'),
      ('←', 'Abrir la EPG por columnas si la barra está oculta.'),
      ('→', 'Volver al último canal si la barra está oculta.'),
      ('← / →', 'Con la barra visible: programa anterior / siguiente.'),
      ('MENU', 'Abrir opciones del canal.'),
      ('Atrás', 'Ocultar la barra; con la barra oculta, abrir la EPG clásica.'),
      ('Atrás largo', 'Salir de TV en vivo (650 ms).'),
    ]),
    ('EPG clásica', Icons.calendar_today, [
      ('↑ / ↓', 'Recorrer canales o grupos, según el foco. Mantener para avanzar rápidamente.'),
      ('← / →', 'Recorrer programas; desde el programa actual, izquierda vuelve al canal, grupos y menú.'),
      ('← largo', 'Retroceder al programa anterior (600 ms).'),
      ('OK', 'Sintonizar en vista previa; si ya está sintonizado, ampliar a pantalla completa.'),
      ('OK / programa', 'Si está en emisión, sintonizar o ampliar; si es pasado o futuro, abrir su menú.'),
      ('MENU / OK largo', 'Abrir el menú del canal o programa (OK largo: 600 ms).'),
      ('Atrás', 'Regresar a la hora actual si se consultan otros programas o grupos; después, pantalla completa.'),
    ]),
    ('EPG por columnas', Icons.view_column, [
      ('← / →', 'Mover el foco entre menú, grupos, canales, programas y sinopsis.'),
      ('↑ / ↓', 'Recorrer los elementos de la columna activa; en sinopsis, desplazar el texto.'),
      ('OK', 'Abrir menú o grupo; sintonizar canal en vista previa o ampliar si ya está sintonizado.'),
      ('OK / programa', 'En emisión: sintonizar o ampliar. Pasado o futuro: abrir menú del programa.'),
      ('MENU / OK largo', 'Abrir menú contextual del canal o programa (600 ms).'),
      ('Atrás', 'Volver a pantalla completa.'),
    ]),
    ('Información del programa', Icons.info_outline, [
      ('← / →', 'Consultar el programa anterior o siguiente.'),
      ('↑ / ↓', 'Desplazar la sinopsis.'),
      ('Atrás / OK', 'Volver a la guía en el último programa consultado.'),
    ]),
    ('Menús contextuales', Icons.list, [
      ('↑ / ↓', 'Seleccionar una opción.'),
      ('OK', 'Confirmar la opción seleccionada.'),
      ('Atrás', 'Cerrar el menú sin elegir una opción.'),
      ('OK largo', 'Al abrir un menú, soltar OK antes de volver a pulsarlo.'),
    ]),
    ('Menú principal IPTV', Icons.menu, [
      ('↑ / ↓', 'Recorrer guía, favoritos, últimos canales, actualización, ajustes y salida.'),
      ('OK', 'Abrir la opción seleccionada.'),
      ('→', 'Regresar a la guía o pasar a la columna de grupos.'),
      ('Atrás', 'Cerrar el menú en la EPG clásica; en columnas, volver al vídeo.'),
    ]),
    ('Ajustes IPTV', Icons.settings, [
      ('↑ / ↓', 'Recorrer secciones y opciones.'),
      ('OK', 'Abrir una sección o cambiar la opción seleccionada.'),
      ('← / Atrás', 'Volver al nivel anterior de ajustes.'),
      ('Inactividad', 'Los ajustes y formularios no se cierran automáticamente.'),
    ]),
  ];
  int _page = -1;
  int _selected = 0;
  final _scroll = ScrollController();
  final _focus = FocusNode();
  void _changePage(int page) {
    setState(() => _page = page);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _scroll.hasClients) _scroll.jumpTo(0);
    });
  }
  @override
  void dispose() {
    _scroll.dispose();
    _focus.dispose();
    super.dispose();
  }
  @override
  Widget build(BuildContext context) {
    const blue = Color(0xFF90CAF9);
    final detail = _page >= 0;
    return Dialog(
      backgroundColor: const Color(0xFF1B202A),
      insetPadding: const EdgeInsets.symmetric(horizontal: 30, vertical: 24),
      child: Focus(
        focusNode: _focus,
        autofocus: true,
        onKeyEvent: (_, event) {
          final key = event.logicalKey;
          if (event is KeyUpEvent) return KeyEventResult.handled;
          if (key == LogicalKeyboardKey.goBack || key == LogicalKeyboardKey.escape || key == LogicalKeyboardKey.browserBack) {
            if (event is KeyDownEvent) {
              if (detail) { _changePage(-1); } else { Navigator.of(context).pop(); }
            }
            return KeyEventResult.handled;
          }
          if (key == LogicalKeyboardKey.arrowUp || key == LogicalKeyboardKey.arrowDown) {
            final delta = key == LogicalKeyboardKey.arrowDown ? 1 : -1;
            if (detail) {
              if (_scroll.hasClients) {
                _scroll.jumpTo((_scroll.offset + delta * 55).clamp(0.0, _scroll.position.maxScrollExtent).toDouble());
              }
            } else {
              setState(() => _selected = (_selected + delta).clamp(0, _pages.length - 1).toInt());
              if (_scroll.hasClients) {
                _scroll.jumpTo((_selected * 46.0 - _scroll.position.viewportDimension / 2 + 23).clamp(0.0, _scroll.position.maxScrollExtent).toDouble());
              }
            }
            return KeyEventResult.handled;
          }
          if (event is KeyDownEvent) {
            if (key == LogicalKeyboardKey.select || key == LogicalKeyboardKey.enter || key == LogicalKeyboardKey.arrowRight) {
              if (!detail) _changePage(_selected);
              return KeyEventResult.handled;
            }
            if (key == LogicalKeyboardKey.arrowLeft && detail) {
              _changePage(-1);
              return KeyEventResult.handled;
            }
          }
          return KeyEventResult.handled;
        },
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 760, maxHeight: 470),
          child: Padding(
            padding: const EdgeInsets.all(20),
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              const Text('Guía de uso del mando', style: TextStyle(color: Colors.white, fontSize: 23, fontWeight: FontWeight.bold)),
              const SizedBox(height: 6),
              Text(detail ? _pages[_page].$1 : 'Selecciona una pantalla para consultar sus controles.', style: const TextStyle(color: blue, fontSize: 16)),
              const Divider(color: Colors.white24),
              Expanded(child: detail
                ? ListView.separated(
                    controller: _scroll,
                    itemCount: _pages[_page].$3.length,
                    separatorBuilder: (_, __) => const Divider(color: Colors.white12, height: 12),
                    itemBuilder: (_, i) {
                      final item = _pages[_page].$3[i];
                      return Row(crossAxisAlignment: CrossAxisAlignment.center, children: [
                        Container(
                          width: 124,
                          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 8),
                          decoration: BoxDecoration(color: const Color(0xFF303B4D), borderRadius: BorderRadius.circular(6)),
                          child: Text(item.$1, textAlign: TextAlign.center, style: const TextStyle(color: blue, fontSize: 14, fontWeight: FontWeight.bold)),
                        ),
                        const SizedBox(width: 14),
                        Expanded(child: Text(item.$2, style: const TextStyle(color: Colors.white, fontSize: 15))),
                      ]);
                    })
                : ListView.builder(
                    controller: _scroll,
                    itemExtent: 46,
                    itemCount: _pages.length,
                    itemBuilder: (_, i) {
                      final focused = i == _selected;
                      final fg = focused ? Colors.black : Colors.white;
                      return Container(
                        margin: const EdgeInsets.only(bottom: 4),
                        padding: const EdgeInsets.symmetric(horizontal: 12),
                        decoration: BoxDecoration(color: focused ? blue : const Color(0xFF242A36), borderRadius: BorderRadius.circular(7)),
                        child: Row(children: [
                          Icon(_pages[i].$2, color: fg, size: 20),
                          const SizedBox(width: 12),
                          Expanded(child: Text(_pages[i].$1, style: TextStyle(color: fg, fontSize: 15))),
                          Icon(Icons.chevron_right, color: fg),
                        ]),
                      );
                    })),
              const Divider(color: Colors.white24),
              const Text('Tras 60 s sin usar el mando, las pantallas de consulta vuelven al vídeo si hay un canal sintonizado. Los ajustes están excluidos.', style: TextStyle(color: blue, fontSize: 12)),
              const SizedBox(height: 8),
              Text(detail ? '↑ / ↓: desplazar · ← / Atrás: volver al tutorial' : '↑ / ↓: seleccionar · OK: abrir · Atrás: cerrar', style: const TextStyle(color: Colors.white70, fontSize: 12)),
            ]),
          ),
        ),
      ),
    );
  }
}

class _Channel {
  _Channel(this.name, this.group, this.url, this.logo, {this.drmType, this.drmLicense, this.manifestType, this.tvgId = '', this.source = '', this.sourceName = '', this.epgSource = ''});
  final String name, group, url, logo;
  final String? drmType, drmLicense, manifestType;
  final String tvgId, source, sourceName, epgSource;
  late final String legacyId = jsonEncode([group, name, tvgId]);
  late final String favoriteId = jsonEncode([source, group, name, tvgId]);
  Map<String,dynamic> toResumeJson() => {'name':name,'group':group,'url':url,'logo':logo,'drm':drmType,'license':drmLicense,'manifest':manifestType,'tvg':tvgId,'source':source,'sourceName':sourceName,'epg':epgSource};
  static _Channel? fromResumeJson(String? raw) {
    if (raw == null || raw.isEmpty) return null;
    try {
      final m = Map<String,dynamic>.from(jsonDecode(raw) as Map);
      final uri = Uri.tryParse(m['url'] as String? ?? '');
      if (uri == null || !['http','https'].contains(uri.scheme) || uri.host.isEmpty) return null;
      return _Channel(m['name'] as String,m['group'] as String,uri.toString(),m['logo'] as String? ?? '',
        drmType:m['drm'] as String?,drmLicense:m['license'] as String?,manifestType:m['manifest'] as String?,
        tvgId:m['tvg'] as String? ?? '',source:m['source'] as String? ?? '',sourceName:m['sourceName'] as String? ?? '',epgSource:m['epg'] as String? ?? '');
    } catch (_) { return null; }
  }
  _Channel withSource(String id, String label, String epg) => _Channel(name, group, url, logo, drmType: drmType, drmLicense: drmLicense, manifestType: manifestType, tvgId: tvgId, source: id, sourceName: label, epgSource: epg);
}

Map<String,String> _iptvAssociationPrincipals(Map<String,dynamic> custom){
  final result=<String,String>{};
  final raw=custom['sourceAssociations'];
  if(raw is List){for(final group in raw.whereType<List>()){
    final ids=group.whereType<String>().toList();
    if(ids.length>1){final anchors=custom['sourceIdentityAnchors'];final saved=anchors is Map?anchors[ids.first]:null;final anchor=saved is String&&ids.contains(saved)?saved:ids.first;for(final id in ids){result.putIfAbsent(id,()=>anchor);}}
  }}
  return result;
}

Future<void> _writePlaylistSnapshot((String, List<_Channel>, String, int) input) async {
  final db = sqlite3.open(input.$1);
  try {
    db.execute('CREATE TABLE metadata(epg TEXT, vod INTEGER)');
    db.execute('CREATE TABLE channels(name TEXT, grp TEXT, url TEXT, logo TEXT, drm TEXT, license TEXT, manifest TEXT, tvg TEXT)');
    db.execute('INSERT INTO metadata VALUES (?,?)', [input.$3,input.$4]);
    final insert = db.prepare('INSERT INTO channels VALUES (?,?,?,?,?,?,?,?)');
    try {
      db.execute('BEGIN');
      for (final c in input.$2) { insert.execute([c.name,c.group,c.url,c.logo,c.drmType,c.drmLicense,c.manifestType,c.tvgId]); }
      db.execute('COMMIT');
      db.execute('CREATE INDEX channel_group ON channels(grp)');
    } finally { insert.dispose(); }
  } finally { db.dispose(); }
}

class _PlaylistSnapshot {
  _PlaylistSnapshot(this.channels,this.epg,this.vod,this.total,this.groups);
  final List<_Channel> channels;
  final String epg;
  final int vod,total;
  final List<String> groups;
}
_PlaylistSnapshot _readPlaylistSnapshot((String,String,Set<String>,Set<String>) input) {
  final db = sqlite3.open(input.$1, mode: OpenMode.readOnly);
  try {
    final meta = db.select('SELECT epg,vod FROM metadata').first;
    final groups = [for (final row in db.select('SELECT DISTINCT grp FROM channels ORDER BY grp COLLATE NOCASE')) row['grp'] as String];
    final total = db.select('SELECT COUNT(*) AS n FROM channels').first['n'] as int;
    final channels = <(int,_Channel)>[];
    final query = db.prepare('SELECT rowid AS seq,* FROM channels WHERE grp=? ORDER BY rowid');
    try {
      for (final group in groups) {
        // Hidden groups are not loaded at all, except previously favourited channels.
        if (input.$3.contains(group) && input.$4.isEmpty) continue;
        for (final row in query.select([group])) {
          if (input.$3.contains(group) && !input.$4.contains(jsonEncode([input.$2,group,row['name'],row['tvg']]))) continue;
          channels.add((row['seq'] as int,_Channel(row['name'] as String,group,row['url'] as String,row['logo'] as String,
            drmType: row['drm'] as String?,drmLicense: row['license'] as String?,manifestType: row['manifest'] as String?,tvgId: row['tvg'] as String)));
        }
      }
    } finally { query.dispose(); }
    if (channels.isEmpty && total > 0) {
      final row = db.select('SELECT rowid AS seq,* FROM channels ORDER BY rowid LIMIT 1').first;
      channels.add((row['seq'] as int,_Channel(row['name'] as String,row['grp'] as String,row['url'] as String,row['logo'] as String,drmType: row['drm'] as String?,drmLicense: row['license'] as String?,manifestType: row['manifest'] as String?,tvgId: row['tvg'] as String)));
    }
    channels.sort((a,b) => a.$1.compareTo(b.$1));
    return _PlaylistSnapshot(channels.map((c) => c.$2).toList(),meta['epg'] as String,meta['vod'] as int,total,groups);
  } finally { db.dispose(); }
}

Future<(List<_Channel>, String, int)> _decodePlaylist((String, String, bool) input) async {
  final base = Uri.parse(input.$2);
  String autoEpg = '';
  int excluded = 0;
  bool vod = false;
  final attr = RegExp(r'(?:^|\s)(?:tvg-type|stream-type|type)="?(vod|movie|series|video)"?(?:\s|,|$)', caseSensitive: false);
  final vodGroup = RegExp(r'^(?:VOD|MOVIES|PELICULAS|PELÍCULAS|SERIES|FILMS)(?:\s*[:|/–-]|\s*$)', caseSensitive: false);
  final vodPath = RegExp(r'/(?:movie|series|vod)/', caseSensitive: false);
  final vodFile = RegExp(r'\.(?:mp4|mkv|avi|mov|m4v|webm)$', caseSensitive: false);
  final tvgIdPattern = RegExp(r'tvg-id="([^"]*)"');
  final groupPattern = RegExp(r'group-title="([^"]*)"');
  final logoPattern = RegExp(r'tvg-logo="([^"]*)"');
  final headerPattern = RegExp(r'(?:x-tvg-url|url-tvg|tvg-url)="([^"]+)"', caseSensitive: false);
  final channels = <_Channel>[];
  String? name;
  String group = 'Otros', logo = '', tvgId = '';
  String? drmType, drmLicense, manifestType;
  await for (final raw in File(input.$1).openRead().transform(const Utf8Decoder(allowMalformed: true)).transform(const LineSplitter())) {
    final line = raw.trim();
    if (line.startsWith('#EXTM3U')) {
      final auto = headerPattern.firstMatch(line)?.group(1);
      if (auto != null) autoEpg = base.resolve(auto.split(',').first.trim()).toString();
    } else if (line.startsWith('#EXTINF:')) {
      drmType = null;
      drmLicense = null;
      manifestType = null;
      tvgId = tvgIdPattern.firstMatch(line)?.group(1) ?? '';
      final comma = line.indexOf(',');
      name = comma < 0 ? 'Canal' : line.substring(comma + 1).trim();
      group = groupPattern.firstMatch(line)?.group(1) ?? 'Otros';
      logo = logoPattern.firstMatch(line)?.group(1) ?? '';
      vod = attr.hasMatch(line) || (tvgId.isEmpty && group.trim().toUpperCase().startsWith('VOD') && vodGroup.hasMatch(group.trim()));
    } else if (name != null && line.toUpperCase().startsWith('#KODIPROP:')) {
      final equals = line.indexOf('=');
      if (equals < 0) continue;
      final property = line.substring(10, equals).trim().toLowerCase();
      final value = line.substring(equals + 1).trim();
      if (value.isEmpty) continue;
      switch (property) {
        case 'inputstream.adaptive.license_type':
          drmType = value.toLowerCase();
          break;
        case 'inputstream.adaptive.license_key':
          drmLicense = value;
          break;
        case 'inputstream.adaptive.manifest_type':
          manifestType = value.toLowerCase();
          break;
      }
    } else if (line.isNotEmpty && !line.startsWith('#') && name != null) {
      final uri = base.resolve(line);
      if (input.$3 && (vod || vodPath.hasMatch(uri.path) || vodFile.hasMatch(uri.path))) { excluded++; }
      else if (uri.scheme == 'http' || uri.scheme == 'https') {
        channels.add(_Channel(name, group.isEmpty ? 'Otros' : group, uri.toString(), logo,
          drmType: drmType, drmLicense: drmLicense, manifestType: manifestType, tvgId: tvgId));
      }
      name = null;
      drmType = null;
      drmLicense = null;
      manifestType = null;
    }
  }
  return (channels, autoEpg, excluded);
}

final _iptvSettingsChanged = ValueNotifier<int>(0);

void notifyVisionIptvSettingsChanged() { _iptvSettingsChanged.value++; visionDiscoverIptvChanged.value++; }

// XMLTV providers may embed Kodi-style colour tags in otherwise plain text.
final _epgColorTag = RegExp(r'\[COLOR\s+([^\]]+)\]|\[/COLOR\]', caseSensitive: false);
const _epgNamedColors = <String, int>{
  'teal': 0x008080, 'tomato': 0xFF6347, 'goldenrod': 0xDAA520,
  'slateblue': 0x6A5ACD, 'cadetblue': 0x5F9EA0, 'lime': 0x00FF00,
  'gold': 0xFFD700, 'white': 0xFFFFFF, 'black': 0x000000,
  'red': 0xFF0000, 'green': 0x008000, 'blue': 0x0000FF,
  'yellow': 0xFFFF00, 'orange': 0xFFA500, 'cyan': 0x00FFFF,
  'aqua': 0x00FFFF, 'magenta': 0xFF00FF, 'fuchsia': 0xFF00FF,
  'gray': 0x808080, 'grey': 0x808080, 'silver': 0xC0C0C0,
  'purple': 0x800080, 'pink': 0xFFC0CB, 'navy': 0x000080,
  'maroon': 0x800000, 'olive': 0x808000, 'lightblue': 0xADD8E6,
  'lightgreen': 0x90EE90, 'lightgray': 0xD3D3D3, 'lightgrey': 0xD3D3D3,
  'darkgray': 0xA9A9A9, 'darkgrey': 0xA9A9A9, 'darkorange': 0xFF8C00,
  'deepskyblue': 0x00BFFF, 'dodgerblue': 0x1E90FF, 'skyblue': 0x87CEEB,
  'yellowgreen': 0x9ACD32, 'limegreen': 0x32CD32, 'coral': 0xFF7F50,
  'salmon': 0xFA8072, 'violet': 0xEE82EE, 'orchid': 0xDA70D6,
  'turquoise': 0x40E0D0, 'khaki': 0xF0E68C, 'brown': 0xA52A2A,
  'darkred': 0x8B0000, 'darkgreen': 0x006400, 'darkblue': 0x00008B,
};
Color? _epgColor(String raw) {
  final name = raw.trim().toLowerCase();
  final named = _epgNamedColors[name];
  if (named != null) return Color(0xFF000000 | named);
  var hex = name.startsWith('#') ? name.substring(1) : name.startsWith('0x') ? name.substring(2) : name;
  if (!RegExp(r'^(?:[0-9a-f]{6}|[0-9a-f]{8})$').hasMatch(hex)) return null;
  if (hex.length == 6) hex = 'ff$hex';
  return Color(int.parse(hex, radix: 16));
}
String epgPlainText(String value) => value.replaceAll(_epgColorTag, '');
class EpgColorText extends StatelessWidget {
  const EpgColorText(this.value, {super.key, this.style, this.maxLines, this.overflow, this.textAlign});
  final String value;
  final TextStyle? style;
  final int? maxLines;
  final TextOverflow? overflow;
  final TextAlign? textAlign;
  @override
  Widget build(BuildContext context) {
    if (!value.contains('[')) return Text(value, style: style, maxLines: maxLines, overflow: overflow, textAlign: textAlign);
    final spans = <TextSpan>[];
    final colors = <Color?>[];
    var offset = 0;
    void append(String content) {
      if (content.isEmpty) return;
      final color = colors.isEmpty ? null : colors.last;
      spans.add(TextSpan(text: content, style: color == null ? null : TextStyle(color: color)));
    }
    for (final match in _epgColorTag.allMatches(value)) {
      append(value.substring(offset, match.start));
      final token = match.group(1);
      if (token != null) {
        colors.add(_epgColor(token) ?? (colors.isEmpty ? null : colors.last));
      } else if (colors.isNotEmpty) {
        colors.removeLast();
      }
      offset = match.end;
    }
    if (offset == 0) return Text(value, style: style, maxLines: maxLines, overflow: overflow, textAlign: textAlign);
    append(value.substring(offset));
    return Text.rich(TextSpan(children: spans), style: style, maxLines: maxLines, overflow: overflow, textAlign: textAlign);
  }
}

// Only split a trailing episode block when the provider explicitly marks it.
(String, String) _splitEpgTitle(String raw) {
  final blocks = RegExp(r'\[COLOR\s+(tomato|goldenrod)\]([^\[]*)\[/COLOR\]', caseSensitive: false).allMatches(raw).toList();
  for (final block in blocks) {
    final prefix = raw.substring(0, block.start).trimRight();
    if (prefix.isEmpty) continue;
    final token = (block.group(2) ?? '').trim();
    final color = block.group(1)!.toLowerCase();
    final numbered = RegExp(r'^(?:T\s*\d+|E\s*\d+|S\s*\d+|Temporada\s+\d+|Episodio\s+\d+|Cap[ií]tulo\s+\d+)', caseSensitive: false).hasMatch(token);
    if (color == 'goldenrod' || numbered) {
      final suffix = raw.substring(block.start).trim();
      final remainder = suffix.replaceAll(RegExp(r'\[COLOR\s+[^\]]+\][^\[]*\[/COLOR\]', caseSensitive: false), '').trim();
      if (remainder.isEmpty) return (prefix, suffix);
    }
  }
  return (raw, '');
}
String epgDescriptionWithEpisode(String episode, String description) =>
    episode.isEmpty ? description : description.isEmpty ? episode : '$episode\n$description';

int? _visionProgrammeYear(String value){final match=RegExp(r'^\s*(\d{4})(?:\D|\d{2}|$)').firstMatch(value);final year=int.tryParse(match?.group(1)??'');return year!=null&&year>=1880&&year<=DateTime.now().year+1?year:null;}

int? _visionYearFromDescription(String value){
  final spans=RegExp(r'\[COLOR\s+([^\]]+)\]\s*([^[]*?)\s*\[/COLOR\]',caseSensitive:false);
  for(final m in spans.allMatches(value)){
    final raw=m.group(2)??'';
    final match=RegExp(r'^\s*[\[(]?\s*(?:año\s*:?\s*)?(\d{4})\s*[\])]?\s*$',caseSensitive:false).firstMatch(raw);
    final year=_visionProgrammeYear(match?.group(1)??'');if(year!=null)return year;
  }
  final plain=epgPlainText(value);
  final match=RegExp(r'\b(?:año(?: de producción)?\s*:\s*|producción\s*:\s*)(\d{4})\b',caseSensitive:false).firstMatch(plain);
  return _visionProgrammeYear(match?.group(1)??'');
}

class _Programme {
  const _Programme(this.rawTitle, this.start, this.stop, this.description, {this.poster = '', this.subtitle = '',this.year});
  final int? year;
  final String poster, subtitle;
  final String rawTitle, description;
  String get title => _splitEpgTitle(rawTitle).$1;
  String get episode => _splitEpgTitle(rawTitle).$2;
  String get displayDescription => epgDescriptionWithEpisode(episode, description);
  final DateTime start, stop;
}

DateTime? _xmltvDate(String? input) {
  if (input == null) return null;
  final m = RegExp(r'^(\d{4})(\d{2})(\d{2})(\d{2})(\d{2})(\d{2})(?:\s*([+-]\d{4}|Z))?').firstMatch(input);
  if (m == null) return null;
  final zone = m[7] ?? 'Z';
  final offset = zone == 'Z' ? 'Z' : '${zone.substring(0, 3)}:${zone.substring(3)}';
  return DateTime.tryParse('${m[1]}-${m[2]}-${m[3]}T${m[4]}:${m[5]}:${m[6]}$offset');
}

class _GuideData {
  const _GuideData(this.programmes, this.names, this.logos);
  final Map<String, String> logos;
  final Map<String, List<_Programme>> programmes;
  final Map<String, String> names;
}

// Shared, bounded RAM cache: stores raw XMLTV ids (not channel assignments).
// A new player can reuse the last guide page without reopening the database.
class _VisionGuideRamSource {
  _VisionGuideRamSource(this.path,this.stamp);
  final String path,stamp;
  _GuideData? catalogue;
  Future<_GuideData>? catalogueTask;
  final pages=<String,List<_Programme>>{};
}
final _visionGuideRam=<String,_VisionGuideRamSource>{};
final _visionGuideRamOrder=<String,(String,String)>{};
final _visionGuidePrincipalRam=<String,_Channel>{};
String? _visionGuidePrincipalSignature;
const _visionGuideRamChannels=96;
const _visionGuideRamProgrammes=12000;
void _forgetGuideRam(String source){
  _visionGuideRam.remove(source);
  _visionGuideRamOrder.removeWhere((_,v)=>v.$1==source);
}
Future<_VisionGuideRamSource?> _guideRamSource(String source,String path)async{
  try{
    final stat=await File(path).stat();
    if(stat.type!=FileSystemEntityType.file){_forgetGuideRam(source);return null;}
    final stamp='${stat.modified.microsecondsSinceEpoch}:${stat.changed.microsecondsSinceEpoch}:${stat.size}';
    final cached=_visionGuideRam[source];
    if(cached!=null&&cached.path==path&&cached.stamp==stamp)return cached;
    _forgetGuideRam(source);
    final next=_VisionGuideRamSource(path,stamp);
    _visionGuideRam[source]=next;
    while(_visionGuideRam.length>8){_forgetGuideRam(_visionGuideRam.keys.first);}
    return next;
  }catch(_){_forgetGuideRam(source);return null;}
}
Future<_GuideData> _guideRamCatalogue(String source,_VisionGuideRamSource ram)async{
  if(ram.catalogue!=null)return ram.catalogue!;
  final task=ram.catalogueTask??=compute(_readIndexedGuide,(ram.path,<String>[],true));
  try{
    final data=await task;
    if(identical(_visionGuideRam[source],ram))ram.catalogue=data;
    return data;
  }finally{if(identical(ram.catalogueTask,task))ram.catalogueTask=null;}
}
void _touchGuideRam(String source,String id){
  final key=_epgKey(source,id);
  _visionGuideRamOrder.remove(key);
  _visionGuideRamOrder[key]=(source,id);
}
void _storeGuideRam(String source,_VisionGuideRamSource ram,Map<String,List<_Programme>> pages){
  if(!identical(_visionGuideRam[source],ram))return;
  for(final p in pages.entries){ram.pages[p.key]=p.value;_touchGuideRam(source,p.key);}
  var total=_visionGuideRam.values.fold<int>(0,(n,v)=>n+v.pages.values.fold<int>(0,(m,p)=>m+p.length));
  while(_visionGuideRamOrder.length>_visionGuideRamChannels||total>_visionGuideRamProgrammes){
    if(_visionGuideRamOrder.isEmpty)break;
    final key=_visionGuideRamOrder.keys.first,old=_visionGuideRamOrder.remove(key)!;
    total-=_visionGuideRam[old.$1]?.pages.remove(old.$2)?.length??0;
  }
}

// Import one XML element at a time into a disk-backed index. Never build a
// document tree or retain the whole decompressed XMLTV in the Dart heap.
Future<int> _indexGuide((String, String) input) async {
  final file = File(input.$1);
  final db = sqlite3.open(input.$2);
  try {
    db.execute('CREATE TABLE channels(id TEXT PRIMARY KEY, name TEXT NOT NULL, logo TEXT NOT NULL)');
    db.execute('CREATE TABLE programmes(channel TEXT, start INTEGER, stop INTEGER, title TEXT, description TEXT, poster TEXT, subtitle TEXT, year INTEGER, categories TEXT)');
    final channel = db.prepare('INSERT OR REPLACE INTO channels VALUES (?, ?, ?)');
    final programme = db.prepare('INSERT INTO programmes VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?)');
    final now = DateTime.now();
    final earliest = now.subtract(const Duration(days: 1));
    final latest = DateTime(now.year,now.month,now.day+7);
    int count = 0;
    try {
      final signature = await file.openRead(0, 2).expand((x) => x).toList();
      Stream<List<int>> bytes = file.openRead();
      if (signature.length == 2 && signature[0] == 31 && signature[1] == 139) bytes = gzip.decoder.bind(bytes);
      db.execute('BEGIN');
      await for (final nodes in bytes.transform(const Utf8Decoder(allowMalformed: true))
          .toXmlEvents().selectSubtreeEvents((event) => event.name == 'channel' || event.name == 'programme').toXmlNodes()) {
        for (final node in nodes.whereType<XmlElement>()) {
          if (node.name.local == 'channel') {
            final id = node.getAttribute('id');
            if (id == null) continue;
            channel.execute([id, node.getElement('display-name')?.innerText ?? id, node.getElement('icon')?.getAttribute('src') ?? '']);
          } else if (node.name.local == 'programme') {
            final id = node.getAttribute('channel');
            final start = _xmltvDate(node.getAttribute('start')), stop = _xmltvDate(node.getAttribute('stop'));
            if (id == null || start == null || stop == null || stop.isBefore(earliest) || start.isAfter(latest)) continue;
            final title = node.getElement('title')?.innerText ?? '';
            final desc = node.getElement('desc')?.innerText ?? '';
            final subtitle = node.getElement('sub-title')?.innerText ?? '';
            programme.execute([id, start.millisecondsSinceEpoch, stop.millisecondsSinceEpoch,
              title, desc, node.getElement('icon')?.getAttribute('src') ?? '', subtitle,_visionProgrammeYear(node.getElement('date')?.innerText??''),jsonEncode(node.findElements('category').map((v)=>v.innerText.trim()).toList())]);
            count++;
          }
        }
      }
      db.execute('COMMIT');
      db.execute('CREATE INDEX programme_channel_start ON programmes(channel, start)');
      db.execute('PRAGMA user_version=2');
      db.execute("INSERT OR IGNORE INTO channels SELECT DISTINCT channel, channel, '' FROM programmes");
      return count;
    } finally {
      channel.dispose(); programme.dispose();
    }
  } finally { db.dispose(); }
}

_GuideData _readIndexedGuide((String, List<String>, bool) input) {
  final db = sqlite3.open(input.$1, mode: OpenMode.readOnly);
  try {
    final names = <String, String>{if (input.$3) for (final row in db.select('SELECT id,name FROM channels ORDER BY name COLLATE NOCASE')) row['id'] as String: row['name'] as String};
    final logos = <String, String>{if (input.$3) for (final row in db.select("SELECT id,logo FROM channels WHERE logo <> ''")) row['id'] as String: row['logo'] as String};
    final result = <String, List<_Programme>>{};
    final hasSubtitle = db.select('PRAGMA table_info(programmes)').any((row) => row['name'] == 'subtitle');
    final subtitleColumn = hasSubtitle ? 'subtitle' : "'' AS subtitle";
    final yearColumn=db.select('PRAGMA table_info(programmes)').any((r)=>r['name']=='year')?'year':'NULL AS year';
    final query = db.prepare('SELECT start,stop,title,description,poster,$subtitleColumn,$yearColumn FROM programmes WHERE channel=? ORDER BY start');
    try {
      for (final id in input.$2.toSet()) {
        if (id.isEmpty) continue;
        result[id] = [for (final p in query.select([id])) _Programme(p['title'] as String,
          DateTime.fromMillisecondsSinceEpoch(p['start'] as int, isUtc: true),
          DateTime.fromMillisecondsSinceEpoch(p['stop'] as int, isUtc: true), p['description'] as String, poster: p['poster'] as String, subtitle: p['subtitle'] as String? ?? '',year:p['year'] as int?)];
      }
    } finally { query.dispose(); }
    return _GuideData(result, names, logos);
  } finally { db.dispose(); }
}

String _normalizeIptvSearch(String input){
  var result=input.toLowerCase().replaceAll('n\u0303','ñ');
  const accents=<String,String>{
    'áàâäãå':'a',
    'éèêë':'e',
    'íìîï':'i',
    'óòôöõ':'o',
    'úùûü':'u',
    'ýÿ':'y',
  };
  for(final e in accents.entries){for(final c in e.key.split('')){result=result.replaceAll(c,e.value);}}
  return result.replaceAll(RegExp(r'[\u0300\u0301\u0302\u0308\u030a]'),'');
}
List<(String,_Programme)> _searchIptvGuide((String,String) input){
  final db=sqlite3.open(input.$1,mode:OpenMode.readOnly);
  try{
    final subtitle=db.select('PRAGMA table_info(programmes)').any((r)=>r['name']=='subtitle')?'subtitle':"'' AS subtitle";
    final terms=_normalizeIptvSearch(input.$2).trim().split(RegExp(r'\s+')).where((t)=>t.isNotEmpty).toList();
    if(terms.isEmpty)return [];
    final result=<(String,_Programme)>[];
    final yearColumn=db.select('PRAGMA table_info(programmes)').any((r)=>r['name']=='year')?'year':'NULL AS year';
    final stmt=db.prepare('SELECT channel,start,stop,title,description,poster,$subtitle,$yearColumn FROM programmes WHERE stop>=? ORDER BY start');
    try{
      final cursor=stmt.selectCursor([DateTime.now().millisecondsSinceEpoch]);
      while(cursor.moveNext()){
        final p=cursor.current;
        final title=p['title'] as String;
        final normalized=_normalizeIptvSearch(epgPlainText(title));
        if(!terms.every(normalized.contains))continue;
        result.add((p['channel'] as String,_Programme(title,DateTime.fromMillisecondsSinceEpoch(p['start'] as int,isUtc:true),DateTime.fromMillisecondsSinceEpoch(p['stop'] as int,isUtc:true),p['description'] as String,poster:p['poster'] as String,subtitle:p['subtitle'] as String? ?? '',year:p['year'] as int?)));
        if(result.length>=1500)break;
      }
    }finally{stmt.dispose();}
    return result;
  }finally{db.dispose();}
}
List<String> _nameCriteria(Map r,String plural,String legacy){
  final raw=r[plural];
  if(raw is List)return raw.whereType<String>().where((v)=>v.isNotEmpty).toList();
  final old=r[legacy]?.toString()??'';
  return old.isEmpty?<String>[]:[old];
}
List<Map<String,String>> _nameReplacements(Map r){
  final raw=r['replacements'];
  if(raw is List)return [for(final item in raw.whereType<Map>())if((item['find']?.toString()??'').isNotEmpty){'find':item['find'].toString(),'replace':item['replace']?.toString()??''}];
  final find=r['find']?.toString()??'';
  return find.isEmpty?<Map<String,String>>[]:[{'find':find,'replace':r['replace']?.toString()??''}];
}
String _applyIptvNameRules(String name,_Channel c,Map<String,dynamic> custom,{String? skip}){
  final rules=custom['nameRules'] as Map?;
  for(final key in [jsonEncode([c.source,null]),jsonEncode([c.source,c.group])]){
    if(key==skip)continue;
    final r=rules?[key];if(r is! Map)continue;
    final original=name;
    for(final prefix in _nameCriteria(r,'prefixes','prefix')){
      if(name.startsWith(prefix))name=name.substring(prefix.length).trimLeft();
    }
    for(final suffix in _nameCriteria(r,'suffixes','suffix')){
      if(name.endsWith(suffix))name=name.substring(0,name.length-suffix.length).trimRight();
    }
    for(final pair in _nameReplacements(r)){name=name.replaceAll(pair['find']!,pair['replace']!);}
    name=name.trim().replaceAll(RegExp(r'\s+'),' ');
    if(name.isEmpty)name=original;
  }
  return name;
}
class _IptvSearchHit{
  const _IptvSearchHit(this.channel,[this.programme]);
  final _Channel channel;
  final _Programme? programme;
}
const _visionDefaultEpg = 'https://raw.githubusercontent.com/davidmuma/EPG_dobleM/master/guiatv_color.xml.gz';
String _defaultEpgUrl(SharedPreferences prefs) =>
    prefs.getString('vision_iptv_default_epg') ?? prefs.getString('vision_iptv_epg') ?? _visionDefaultEpg;

String _epgKey(String source, String id) => jsonEncode([source, id]);
String _sourceId(String url) => sha256.convert(utf8.encode(url)).toString();
Set<String> _hiddenChannels(Map<String,String> list) {
  try { return (jsonDecode(list['hiddenChannels'] ?? '[]') as List).whereType<String>().toSet(); } catch (_) { return {}; }
}
int _listInterval(SharedPreferences prefs, Map<String,String> list) {
  final hours = int.tryParse(list['refreshHours'] ?? '');
  return _listRefreshChoices.contains(hours) ? hours! : _refreshHours(prefs,false);
}
Set<String> _hiddenGroups(Map<String,String> list) {
  try { return (jsonDecode(list['hiddenGroups'] ?? '[]') as List).whereType<String>().toSet(); } catch (_) { return {}; }
}

class _ListStatus {
  const _ListStatus(this.state, {this.channels = 0, this.groups = 0, this.vod = 0, this.updated, this.detail = ''});
  final String state, detail;
  final int channels, groups, vod;
  final DateTime? updated;
  String get label => state == 'Cargada' ? '$channels canales · $groups grupos' : detail.isEmpty ? state : '$state · $detail';
}
bool _isXtream(Map<String,String> list) => list['type'] == 'xc';
bool _excludeVod(Map<String,String> list) => list['excludeVod'] != 'false';
String _playlistKey(Map<String,String> list) => _sourceId(jsonEncode([list['url'], list['type'] ?? 'm3u', list['user'] ?? '', list['password'] ?? '', _excludeVod(list)]));
Uri _xcEndpoint(Uri base, String endpoint, Map<String,String> query) => base.replace(
  path: '${base.path.replaceFirst(RegExp(r'/+$'), '')}/$endpoint', queryParameters: query, fragment: '');
Uri _xcStream(Uri base, String kind, String user, String password, String id, String ext) => base.replace(
  pathSegments: [...base.pathSegments.where((p) => p.isNotEmpty), kind, user, password, '$id.$ext'], query: null, fragment: '');
class _XtreamError implements Exception {
  const _XtreamError(this.message);
  final String message;
}
Future<(List<_Channel>, String, int)> _fetchXtream(http.Client client, Uri base, Map<String,String> list, void Function() processing) async {
  final user = list['user'] ?? '', password = list['password'] ?? '';
  if (user.isEmpty || password.isEmpty) throw const _XtreamError('Faltan usuario o contraseña');
  final credentials = {'username': user, 'password': password};
  Future<dynamic> request([String? action]) async {
    final uri = _xcEndpoint(base, 'player_api.php', {...credentials, if (action != null) 'action': action});
    final response = await client.get(uri).timeout(const Duration(seconds: 120));
    if (response.statusCode != 200) throw _PlaylistHttpError(response.statusCode);
    return compute(_decodeXtreamJson, response.bodyBytes);
  }
  final account = await request();
  if (account is! Map || account['user_info'] is! Map || account['user_info']['auth'].toString() != '1') {
    throw const _XtreamError('Autenticación rechazada');
  }
  final categories = await request('get_live_categories');
  final streams = await request('get_live_streams');
  if (streams is! List) throw const _XtreamError('Respuesta de canales no válida');
  processing();
  final groups = <String,String>{};
  if (categories is List) {
    for (final c in categories) {
      if (c is Map) groups[c['category_id'].toString()] = (c['category_name'] ?? 'Otros').toString();
    }
  }
  final channels = <_Channel>[];
  final formats = account['user_info']['allowed_output_formats'];
  final ext = formats is List && !formats.contains('ts') && formats.contains('m3u8') ? 'm3u8' : 'ts';
  for (final c in streams) {
    if (c is! Map || c['stream_id'] == null) continue;
    final id = c['stream_id'].toString();
    if (id.isEmpty) continue;
    channels.add(_Channel((c['name'] ?? 'Canal').toString(), groups[c['category_id'].toString()] ?? 'Otros',
      _xcStream(base, 'live', user, password, id, ext).toString(), (c['stream_icon'] ?? '').toString(),
      tvgId: (c['epg_channel_id'] ?? '').toString()));
  }
  // IPTV is a live-TV interface. Never fetch film/series catalogues through Xtream.
  final epg = _xcEndpoint(base, 'xmltv.php', credentials).toString();
  return (channels, epg, 0);
}
dynamic _decodeXtreamJson(List<int> bytes) => jsonDecode(utf8.decode(bytes, allowMalformed: true));
Future<void> _downloadPlaylistSnapshot((Map<String,String>,String,String) input) async {
  final (list,pending,temp) = input;
  final uri = Uri.parse(list['url'] ?? '');
  final client = http.Client();
  try {
    final (List<_Channel>,String,int) parsed;
    if (_isXtream(list)) {
      parsed = await _fetchXtream(client,uri,list,(){});
    } else {
      final response = await client.send(http.Request('GET',uri)).timeout(const Duration(seconds:120));
      if (response.statusCode != 200) throw _PlaylistHttpError(response.statusCode);
      await response.stream.timeout(const Duration(seconds:120)).pipe(File(temp).openWrite()).timeout(const Duration(seconds:120));
      parsed = await _decodePlaylist((temp,uri.toString(),_excludeVod(list)));
    }
    if (parsed.$1.isEmpty) throw const FormatException('Sin canales en directo');
    await _writePlaylistSnapshot((pending,parsed.$1,parsed.$2,parsed.$3));
  } finally {
    client.close();
    try { final file = File(temp); if (await file.exists()) await file.delete(); } catch (_) {}
  }
}
const _listRefreshChoices = [0,6,12,24,48,168];
const _epgRefreshChoices = [0,1,3,6,12,24];
int _refreshHours(SharedPreferences prefs,bool epg) {
  final choices = epg ? _epgRefreshChoices : _listRefreshChoices;
  final value = prefs.getInt(epg?'vision_iptv_epg_refresh_hours':'vision_iptv_list_refresh_hours') ?? (epg?6:24);
  return choices.contains(value)?value:(epg?6:24);
}
String _refreshLabel(int hours) => hours==0?'Nunca':hours==168?'7 días':hours==1?'1 hora':'$hours horas';

class _PlaylistHttpError implements Exception {
  const _PlaylistHttpError(this.status);
  final int status;
}

List<Map<String, String>> _iptvLists(SharedPreferences prefs) {
  final legacy = prefs.getString('vision_iptv_url') ?? '';
  List<Map<String, String>> lists = [];
  try { lists = (jsonDecode(prefs.getString('vision_iptv_lists') ?? '[]') as List).map((v) => Map<String, String>.from(v as Map)).toList(); } catch (_) {}
  if (legacy.isNotEmpty && !lists.any((v) => v['url'] == legacy)) lists.insert(0, {'name': 'Lista actual', 'url': legacy, 'epg': prefs.getString('vision_iptv_epg') ?? ''});
  for (final list in lists) { list['active'] ??= list['url'] == legacy ? 'true' : 'false'; list['id'] ??= _sourceId(list['url'] ?? ''); }
  return lists;
}

String _programmeLine(Map<String, List<_Programme>> guide, _Channel channel) {
  final now = DateTime.now();
  final entries = guide[channel.tvgId] ?? const <_Programme>[];
  for (final p in entries) {
    if (!now.isBefore(p.start) && now.isBefore(p.stop)) {
      final start = p.start.toLocal(), stop = p.stop.toLocal();
      String hm(DateTime d) => '${d.hour.toString().padLeft(2, '0')}:${d.minute.toString().padLeft(2, '0')}';
      return '${hm(start)}–${hm(stop)}  ${epgPlainText(p.title)}';
    }
  }
  return '';
}

// Discover reads only the five recent channel IDs from the local indexed lists.

class VisionDiscoverRecording {
  VisionDiscoverRecording(this.id,this.job,this.positionMs,this.durationMs);
  final String id;
  final Map<String,dynamic> job;
  final int positionMs,durationMs;
  int? get year=>_visionProgrammeYear(job['year']?.toString()??'')??_visionYearFromDescription(description);
  String get title=>job['coloredTitle']?.toString()??job['title']?.toString()??'Grabación';
  String get poster=>job['poster']?.toString()??'';
  String get logo=>job['displayLogo']?.toString()??job['logo']?.toString()??'';
  String get name=>job['name']?.toString()??'';
  String get description=>job['description']?.toString()??'';
  String get subtitle=>job['subtitle']?.toString()??'';
  bool get growing=>['recording','stopping'].contains(job['state']);
  String get date {final ms=(job['programmeStart']??job['start']) as num?;if(ms==null)return '';final d=DateTime.fromMillisecondsSinceEpoch(ms.toInt());return '${d.day}/${d.month}/${d.year} · ${d.hour.toString().padLeft(2,'0')}:${d.minute.toString().padLeft(2,'0')}';}
  String get schedule=>'$date · ${growing?'Grabando':'Grabación realizada'}';
  String get signature=>jsonEncode([id,title,poster,logo,name,description,subtitle,schedule,positionMs,durationMs,year]);
}
const _discoverRecordingPref='vision_iptv_discover_recordings';
bool _discoverRecordingEnabled=true;
ValueNotifier<int> get visionDiscoverRecordingsChanged=>_visionRecorder.changes;
String _recordingProgressKey(String id)=>'vision_discover_recording_progress_$id';
Future<List<VisionDiscoverRecording>> loadVisionDiscoverRecordings({bool refreshNetwork=false}) async {
  final prefs=await SharedPreferences.getInstance();
  _discoverRecordingEnabled=prefs.getBool(_discoverRecordingPref)??true;
  if(!_discoverRecordingEnabled)return [];
  await _visionRecorder.initialize();
  if(refreshNetwork)await _visionRecorder.refreshNetworkCatalog();
  final entries=[..._visionRecorder.completedEntries,..._visionRecorder.jobs.entries.where((e)=>['recording','stopping'].contains(e.value['state']))];
  entries.sort((a,b)=>((b.value['start'] as num?)??0).compareTo((a.value['start'] as num?)??0));
  final result=<VisionDiscoverRecording>[];
  for(final e in entries){
    final j=Map<String,dynamic>.from(e.value),growing=['recording','stopping'].contains(j['state']),remote=j['storage']=='smb';
    if(growing&&!(prefs.getBool('vision_iptv_exo')??true))continue;
    final path=remote?(growing?j['smbPartial']:j['smbFile']??j['smbPartial']):(growing?j['partial']:j['path']??j['partial']);
    if(path is! String||path.isEmpty)continue;
    if(await _visionRecorder.fileSize(j)<=0)continue;
    final progress=prefs.getStringList(_recordingProgressKey(e.key))??[];
    result.add(VisionDiscoverRecording(e.key,j,progress.isNotEmpty?(int.tryParse(progress[0])??0):0,progress.length>1?(int.tryParse(progress[1])??0):0));
  }
  return result;
}
// A temporary playback-only override: never mutate recording metadata or files.
Future<String?> _chooseRecordingPath(BuildContext context,Map job,String original)async{
  if(!original.toLowerCase().endsWith('.ts'))return original;
  final stem=original.substring(0,original.length-3);
  final mkv=stem+'.mkv',repaired=stem+'-reparado.ts';
  Future<bool> exists(String candidate)async{
    if(job['storage']=='smb'){
      final channel=MethodChannel('plezy/vision_smb');
      String? id;
      try{
        final info=await channel.invokeMapMethod<String,dynamic>('recordingOpen',{'name':candidate,'target':jsonEncode(job['smbTarget'])});
        id=info?['id'] as String?;
        return id!=null&&((info?['size'] as num?)??0)>0;
      }catch(_){return false;}finally{if(id!=null){try{await channel.invokeMethod<void>('recordingClose',{'id':id});}catch(_){}}}
    }
    try{return await File(candidate).length()>0;}catch(_){return false;}
  }
  final hasRepair=await exists(repaired),hasMkv=await exists(mkv);
  if(!context.mounted)return null;
  if(!hasRepair&&!hasMkv)return original;
  final result=await showDialog<int>(context:context,builder:(_)=>_VisionReminderMenu(title:'Formato de reproducción',subtitle:'Elegir archivo',rows:[(0,'Reproducir TS original','Original',Icons.play_arrow),if(hasRepair)(2,'Reproducir TS reparado','Copia con relojes corregidos',Icons.play_circle_outline),if(hasMkv)(1,'Reproducir MKV','Archivo alternativo',Icons.play_circle_outline),(-1,'Cancelar','',Icons.close)]));
  return result==0?original:result==1?mkv:result==2?repaired:null;
}
class _DiscoverRecordingSource {
  _DiscoverRecordingSource(this.recording,{this.playbackPath});
  final VisionDiscoverRecording recording;
  final String? playbackPath;
  Map get playbackJob=>playbackPath!=null&&recording.job['storage']=='smb'?{...recording.job,'smbFile':playbackPath}:recording.job;
  _VisionChasePlayback? chase;
  _VisionSmbPlayback? smb;
  String? url;
  Future<void> start()async{
    final j=playbackJob,remote=j['storage']=='smb';
    final path=playbackPath??((remote?(recording.growing?j['smbPartial']:j['smbFile']??j['smbPartial']):(recording.growing?j['partial']:j['path']??j['partial'])) as String);
    if(recording.growing){chase=_VisionChasePlayback(recording.id,path,remote:remote);await chase!.start();url=chase!.url;}
    else if(remote){smb=_VisionSmbPlayback(j);await smb!.start();url=smb!.url;}
    else{url=Uri.file(path).toString();}
  }
  Future<void> close()async{await chase?.close();await smb?.close();}
}
bool _canAnalyzeRecordingTs(Map job){
  if(!Platform.isAndroid||_visionRecorder.active(job))return false;
  final name=(job['storage']=='smb'?(job['smbFile']??job['smbPartial']):(job['path']??job['partial']))?.toString()??'';
  return name.endsWith('.ts')||name.endsWith('.ts.part');
}
bool _canRepairRecordingTs(Map job){
  if(!_canAnalyzeRecordingTs(job))return false;
  final name=(job['storage']=='smb'?job['smbFile']:job['path'])?.toString()??'';
  return name.endsWith('.ts')&&!name.endsWith('-reparado.ts');
}
Future<void> _repairRecordingTs(BuildContext context,Map job) async{
  final ok=await showDialog<int>(context:context,builder:(_)=>_VisionReminderMenu(title:'Reparar índice temporal',subtitle:'Experimental · crea una copia completa; conserva el original',rows:const [(1,'Crear copia reparada','Requiere espacio libre equivalente al original',Icons.build),(-1,'Cancelar','',Icons.close)]));
  if(ok!=1||!context.mounted)return;
  await showDialog<void>(context:context,barrierDismissible:false,builder:(_)=>_VisionTsRepairDialog(job:job));
}
class _VisionTsRepairDialog extends StatefulWidget{
  const _VisionTsRepairDialog({required this.job});
  final Map job;
  @override State<_VisionTsRepairDialog> createState()=>_VisionTsRepairDialogState();
}
class _VisionTsRepairDialogState extends State<_VisionTsRepairDialog>{
  Timer? _timer;
  Map<String,dynamic> _progress={};
  String? _report;
  bool _failed=false,_cancel=false,_polling=false;
  @override void initState(){
    super.initState();
    _timer=Timer.periodic(const Duration(milliseconds:500),(_)=>_poll());
    unawaited(_run());
  }
  Future<void> _poll()async{
    if(_polling||_report!=null)return;
    _polling=true;
    try{final p=await _visionRecorder.repairTsProgress();if(mounted)setState(()=>_progress=p);}catch(_){}finally{_polling=false;}
  }
  Future<void> _run()async{
    String report;
    try{report=await _visionRecorder.repairTs(widget.job);}catch(e){_failed=true;report=_cancel?'Reparación cancelada':e is PlatformException?e.message??'Error de reparación':'Error de reparación';}
    _timer?.cancel();
    for(final line in report.split('\n'))debugPrint('[VisionTSRepair] $line');
    if(mounted)setState(()=>_report=report);
  }
  @override void dispose(){_timer?.cancel();super.dispose();}
  @override Widget build(BuildContext context){
    final report=_report;
    if(report!=null){
      final lines=report.split('\n');
      return _VisionReminderMenu(title:_failed?'Reparación no completada':'Copia reparada creada',subtitle:'El original no se modifica',rows:[for(var i=0;i<lines.length;i++)(i,lines[i],'',Icons.info_outline),(-1,'Volver','',Icons.arrow_back)]);
    }
    final total=(_progress['total'] as num?)??0,bytes=(_progress['bytes'] as num?)??0,speed=(_progress['mbps'] as num?)??0;
    final fraction=total>0?(bytes/total).clamp(0.0,1.0).toDouble():null;
    return PopScope(canPop:false,child:AlertDialog(title:const Text('Reparando índice temporal'),content: SizedBox(width:440,child:Column(mainAxisSize:MainAxisSize.min,crossAxisAlignment:CrossAxisAlignment.start,children:[
      Text(_cancel?'Cancelando y eliminando la copia temporal…':fraction==null?'Abriendo archivo…':'${(fraction*100).toStringAsFixed(1)} % · ${speed.toStringAsFixed(1)} MB/s'),
      const SizedBox(height:12),LinearProgressIndicator(value:fraction),
      const SizedBox(height:12),Text('${(bytes/1000000).toStringAsFixed(0)} / ${(total/1000000).toStringAsFixed(0)} MB'),
      const SizedBox(height:8),const Text('Una pasada · El original permanece intacto.')
    ])),actions:[TextButton(autofocus:true,onPressed:_cancel?null:()async{setState(()=>_cancel=true);try{await _visionRecorder.repairTsCancel();}catch(_){}},child:const Text('Cancelar'))]));
  }
}
Future<void> _analyzeRecordingTs(BuildContext context,Map job) async{
  final future=_visionRecorder.analyzeTs(job);
  await showDialog<void>(context:context,builder:(ctx)=>FutureBuilder<String>(
    future:future,builder:(_,snapshot){
      if(snapshot.connectionState!=ConnectionState.done){
        return const PopScope(canPop:false,child:AlertDialog(title:Text('Analizando índice temporal'),content:Row(children:[CircularProgressIndicator(),SizedBox(width:16),Expanded(child:Text('Leyendo muestras del archivo MPEG-TS…'))])));
      }
      final report=snapshot.hasError?'No se pudo analizar el archivo. Comprueba que está disponible.':snapshot.data??'Sin datos';
      if(!snapshot.hasError)for(final line in report.split('\n'))debugPrint('[VisionTSIndex] $line',wrapWidth:1200);
      final lines=report.split('\n').where((line)=>line.trim().isNotEmpty).toList();
      return _VisionReminderMenu(title:'Diagnóstico temporal MPEG-TS',subtitle:'Solo lectura · muestreo del archivo',rows:[for(var i=0;i<lines.length;i++)(i,lines[i],'',Icons.info_outline),(-1,'Volver','',Icons.arrow_back)]);
    }
  ));
}
Future<void> manageVisionDiscoverRecording(BuildContext context,VisionDiscoverRecording r)async{
  final choice=await showDialog<int>(context:context,builder:(_)=>_VisionReminderMenu(title:r.title,subtitle:r.schedule,poster:r.poster,logo:r.logo,description:r.description,programmeAlert:true,recordingInfo:true,rows:[if(!r.growing&&_canAnalyzeRecordingTs(r.job))(4,'Analizar índice temporal','',Icons.analytics_outlined),if(!r.growing&&_canRepairRecordingTs(r.job))(5,'Reparar índice temporal','',Icons.build),if(!r.growing)(1,'Eliminar','',Icons.delete_outline),if(r.growing)(2,'Detener grabación','',Icons.stop),(0,'Volver','',Icons.arrow_back)]));
  if(!context.mounted||choice==null||choice==0)return;
  if(choice==4){await _analyzeRecordingTs(context,r.job);return;}
  if(choice==5){await _repairRecordingTs(context,r.job);return;}
  final confirm=await showDialog<int>(context:context,builder:(_)=>_VisionReminderMenu(title:choice==1?'Confirmar eliminación':'Confirmar detención',subtitle:r.title,rows:const [(1,'OK','',Icons.check)]));
  if(confirm!=1)return;
  try{if(choice==1){await _visionRecorder.delete(r.id);await (await SharedPreferences.getInstance()).remove(_recordingProgressKey(r.id));}else{await _visionRecorder.cancel(r.id);}visionDiscoverIptvChanged.value++;}catch(_){if(context.mounted)ScaffoldMessenger.maybeOf(context)?.showSnackBar(const SnackBar(content:Text('No se pudo gestionar la grabación')));}
}
Future<void> openVisionDiscoverRecording(BuildContext context,VisionDiscoverRecording r)async{
  await PlexTrailerPreview.stop();
  if(!context.mounted)return;
  String? selected;
  if(!r.growing){final original=(r.job['storage']=='smb'?(r.job['smbFile']??r.job['smbPartial']):(r.job['path']??r.job['partial'])) as String?;if(original==null)return;selected=await _chooseRecordingPath(context,r.job,original);if(selected==null||!context.mounted)return;}
  await Navigator.of(context).push(MaterialPageRoute<void>(builder:(_)=>_DiscoverRecordingRoute(recording:r,playbackPath:selected)));
}
class _DiscoverRecordingRoute extends StatefulWidget {
  const _DiscoverRecordingRoute({required this.recording,this.playbackPath});
  final VisionDiscoverRecording recording;
  final String? playbackPath;
  @override State<_DiscoverRecordingRoute> createState()=>_DiscoverRecordingRouteState();
}
class _DiscoverRecordingRouteState extends State<_DiscoverRecordingRoute>{
  final _recordingWakelock=WakelockController();
  Player? _player;
  _DiscoverRecordingSource? _source;
  StreamSubscription<dynamic>? _errors,_frames;
  final _status=ValueNotifier<String>('Abriendo grabación…');
  bool _ready=false,_closed=false,_pass=false;
  int _seconds=4,_opacity=93;
  bool _poster=true,_technical=true;
  late Future<void> _opening;
  final _video=GlobalKey();
  @override void initState(){super.initState();unawaited(_recordingWakelock.setEnabled(true));_opening=_start();}
  void _resize(){WidgetsBinding.instance.addPostFrameCallback((_){if(!mounted||_closed||_player==null)return;final b=_video.currentContext?.findRenderObject();if(b is! RenderBox||!b.hasSize)return;final pos=b.localToGlobal(Offset.zero),dpr=MediaQuery.devicePixelRatioOf(context);unawaited(MethodChannel(_player is PlayerAndroid?'com.plezy/exo_player':'com.plezy/mpv_player').invokeMethod<void>('setIptvBounds',{'left':(pos.dx*dpr).round(),'top':(pos.dy*dpr).round(),'width':(b.size.width*dpr).round(),'height':(b.size.height*dpr).round()}).catchError((Object _){}));});}
  Future<void> _start()async{
    try{
      final prefs=await SharedPreferences.getInstance();if(_closed)return;
      _pass=prefs.getBool('vision_iptv_passthrough')??false;_seconds=prefs.getInt('vision_iptv_banner_seconds')??4;_opacity=prefs.getInt('vision_iptv_banner_opacity')??93;_poster=prefs.getBool('vision_iptv_banner_poster')??true;_technical=prefs.getBool('vision_iptv_banner_technical')??true;
      final seek=prefs.getInt('vision_iptv_seek_seconds')??30;_visionSeekSeconds=_visionSeekChoices.contains(seek)?seek:30;
      await PlaybackCoordinator.instance.claimVideo();if(_closed)return;
      final p=Player(useExoPlayer:prefs.getBool('vision_iptv_exo')??true,hardwareDecoding:true);_player=p;
      _source=_DiscoverRecordingSource(widget.recording,playbackPath:widget.playbackPath);
      _errors=p.streams.error.listen((_){if(!_closed)_status.value='No se pudo reproducir el archivo';});
      _frames=p.streams.playbackRestart.listen((_){if(!_closed){_status.value='';_resize();}});
      if(mounted)setState((){});
      await p.setAudioPassthrough(_pass);if(_closed)return;
      await _source!.start();if(_closed)return;
      await p.open(Media(_source!.url!),isLive:_source!.chase!=null,play:false).timeout(const Duration(seconds:20));
      if(_closed)return;
      if(mounted)setState(()=>_ready=true);
      final r=widget.recording;if(!r.growing&&r.positionMs>0&&r.positionMs<r.durationMs-10000){try{await p.seek(Duration(milliseconds:r.positionMs));}catch(_){}}
      if(!_closed)await p.play();_resize();
    }catch(_){if(!_closed){_status.value='No se pudo reproducir el archivo';if(mounted)setState(()=>_ready=_player!=null);}}
  }
  Future<void> _reopen(int position)async{
    await _opening;final p=_player;if(_closed||p==null)throw StateError('Reproductor cerrado');
    await p.stop();final source=_source!;if(source.smb!=null){await source.smb!.close();source.smb=_VisionSmbPlayback(source.playbackJob);await source.smb!.start();source.url=source.smb!.url;}
    await p.open(Media(source.url!),isLive:source.chase!=null,play:false).timeout(const Duration(seconds:20));
    if(position>0)await p.seek(Duration(milliseconds:position));await p.play();_resize();
  }
  @override void dispose(){
    _closed=true;
    unawaited(_recordingWakelock.setEnabled(false));
    final p=_player,r=widget.recording;
    final pos=p?.state.position.inMilliseconds??0,duration=p?.state.duration.inMilliseconds??0;
    unawaited(()async{
      await _opening;await _errors?.cancel();await _frames?.cancel();
      if(_player!=null){try{await _player!.dispose();}catch(_){}}
      await _source?.close();_status.dispose();
      if(!r.growing&&duration>0){final prefs=await SharedPreferences.getInstance();await prefs.setStringList(_recordingProgressKey(r.id),['${pos>=duration-10000?0:pos}','$duration']);}
      visionDiscoverIptvChanged.value++;
    }());
    super.dispose();
  }
  @override Widget build(BuildContext context){
    _resize();final p=_player,r=widget.recording;
    return Theme(data:_iptvTheme(Theme.of(context),_visionPalette.value),child:Scaffold(backgroundColor:Colors.transparent,body:Stack(fit:StackFit.expand,children:[
      if(p!=null)SizedBox(key:_video,child:Video(player:p)),
      if(_ready&&p!=null)_VisionRecordingPlayback(chase:_source?.chase,player:p,reopen:_reopen,passthrough:_pass,title:r.title,status:_status,poster:r.poster,logo:r.logo,description:r.description,channel:r.name,date:r.date,subtitle:r.subtitle,source:r.job['sourceLabel']?.toString()??'',seconds:_seconds,opacity:_opacity,showPoster:_poster,showTechnical:_technical),
      if(!_ready)const Center(child:CircularProgressIndicator()),
    ])));
  }
}
class VisionDiscoverRecordingPreview extends StatefulWidget{
  const VisionDiscoverRecordingPreview({super.key,required this.recording});
  final VisionDiscoverRecording recording;
  @override State<VisionDiscoverRecordingPreview> createState()=>_VisionDiscoverRecordingPreviewState();
}
class _VisionDiscoverRecordingPreviewState extends State<VisionDiscoverRecordingPreview>{
  final _video=GlobalKey();
  Player? _player;
  _DiscoverRecordingSource? _source;
  StreamSubscription<dynamic>? _frames,_errors;
  Timer? _delay;
  bool _closed=false,_ready=false;
  @override void initState(){super.initState();_delay=Timer(const Duration(milliseconds:200),(){_VisionDiscoverPreviewState._queue=_VisionDiscoverPreviewState._queue.then((_)=>_start()).catchError((Object _){});});}
  Future<void> _start()async{
    try{
      if(_closed)return;await PlexTrailerPreview.stop();if(_closed)return;
      final prefs=await SharedPreferences.getInstance();if(_closed)return;
      final p=Player(useExoPlayer:prefs.getBool('vision_iptv_exo')??true,hardwareDecoding:true);_player=p;
      _source=_DiscoverRecordingSource(widget.recording);
      _frames=p.streams.playbackRestart.listen((_){if(mounted&&!_closed){setState(()=>_ready=true);_resize();}});
      _errors=p.streams.error.listen((_){if(mounted&&!_closed)setState(()=>_ready=false);});
      if(mounted)setState((){});
      await _source!.start();if(_closed)return;
      await p.open(Media(_source!.url!),isLive:_source!.chase!=null).timeout(const Duration(seconds:15));_resize();
    }catch(_){if(mounted&&!_closed)setState(()=>_ready=false);}
  }
  void _resize(){WidgetsBinding.instance.addPostFrameCallback((_){if(!mounted||_closed||_player==null)return;final b=_video.currentContext?.findRenderObject();if(b is! RenderBox||!b.hasSize)return;final pos=b.localToGlobal(Offset.zero),dpr=MediaQuery.devicePixelRatioOf(context);unawaited(MethodChannel(_player is PlayerAndroid?'com.plezy/exo_player':'com.plezy/mpv_player').invokeMethod<void>('setIptvBounds',{'left':(pos.dx*dpr).round(),'top':(pos.dy*dpr).round(),'width':(b.size.width*dpr).round(),'height':(b.size.height*dpr).round()}).catchError((Object _){}));});}
  @override void dispose(){_closed=true;_delay?.cancel();_VisionDiscoverPreviewState._queue=_VisionDiscoverPreviewState._queue.then((_)async{await _frames?.cancel();await _errors?.cancel();try{await _player?.dispose();}catch(_){}await _source?.close();}).catchError((Object _){});super.dispose();}
  @override Widget build(BuildContext context){_resize();return ClipRRect(borderRadius:BorderRadius.circular(12),child:Stack(fit:StackFit.expand,children:[if(_ready)CustomPaint(painter:_DiscoverVideoHole(Theme.of(context).scaffoldBackgroundColor)),if(_player!=null)SizedBox(key:_video,child:Opacity(opacity:_ready?1:0,child:Video(player:_player!))),if(!_ready)VisionDiscoverRecordingPoster(recording:widget.recording)]));}
}
class VisionDiscoverRecordingPoster extends StatelessWidget{
  const VisionDiscoverRecordingPoster({super.key,required this.recording});
  final VisionDiscoverRecording recording;
  @override Widget build(BuildContext context)=>Center(child:recording.poster.startsWith('http')?Image.network(recording.poster,fit:BoxFit.contain,errorBuilder:(_,__,___)=>const Icon(Icons.video_library,color:Colors.white70,size:42)):const Icon(Icons.video_library,color:Colors.white70,size:42));
}

class VisionDiscoverChannel {
  const VisionDiscoverChannel(this._channel, this.name, this.logo, this.programme, this.description, this.schedule, this.poster, this.subtitle, {this.start, this.stop, this.sources = const []});
  final List<_Channel> sources;
  final DateTime? start, stop;
  double get progress { final a=start,z=stop; if(a==null||z==null||!z.isAfter(a))return 0; return (DateTime.now().difference(a).inMilliseconds/z.difference(a).inMilliseconds).clamp(0.0,1.0).toDouble(); }
  final _Channel _channel;
  final String name, logo, programme, description, schedule, poster, subtitle;
  String get id => _channel.favoriteId;
}

VisionGoalViewing? visionGoalViewingForDiscover(VisionDiscoverChannel c){
  final start=c.start,stop=c.stop,now=DateTime.now();
  if(start==null||stop==null||now.isBefore(start)||!now.isBefore(stop))return null;
  final title=epgPlainText(c.programme);
  final competition=_sportCompetition(_Programme(c.programme,start,stop,c.description,subtitle:c.subtitle),'Fútbol');
  final normalized=VisionFootballFixture.normalize('$title ${c.subtitle} $competition ${c.name} ${c._channel.name} ${c._channel.group}');
  final maybeFootball=VisionFootballApi.espnLeagueForCompetition(competition)!=null||
    RegExp(r'\b(futbol|football|soccer|laliga|la liga|hypermotion|champions|premier|serie a|bundesliga|ligue 1|partido|directo|deportes|sports|dazn|gol)\b').hasMatch(normalized)||
    RegExp(r'\s(?:[-–—]|vs\.?|contra)\s',caseSensitive:false).hasMatch(title);
  return VisionGoalViewing(title:title,start:start,stop:stop,possiblyFootball:maybeFootball);
}

final visionDiscoverIptvChanged = ValueNotifier<int>(0);

// Short-lived, single-owner transfer from full IPTV to Discover.
// Never persist the player or leave it alive if Discover cannot claim it.
class _VisionDiscoverHandoff {
  _VisionDiscoverHandoff(this.id,this.source,this.player,this.afr);
  final String id;
  final _Channel source;
  final Player player;
  final bool afr;
  Future<void> close()async{
    if(afr){try{await player.clearVideoFrameRate();}catch(_){}}
    try{await player.dispose();}catch(_){}
  }
}
_VisionDiscoverHandoff? _discoverHandoff;
String? _discoverReturnId;
Timer? _discoverReturnExpiry;
String? get visionDiscoverReturnId=>_discoverReturnId;
Future<bool> Function(String)? visionPrepareDiscoverReturn;
VoidCallback? visionWarmDiscover;
_VisionDiscoverHandoff? _fullscreenHandoff;
Future<bool> transferVisionDiscoverToFullscreen(String id)async{
  final preview=_VisionDiscoverPreviewState._active;
  if(preview==null||preview.widget.channel.id!=id)return false;
  return preview._transferFullscreen();
}
Future<void> _discardFullscreenHandoff()async{final p=_fullscreenHandoff;_fullscreenHandoff=null;await p?.close();}
void consumeVisionDiscoverReturn(String id){
  if(_discoverReturnId==id)_discoverReturnId=null;
}
void _publishDiscoverReturn(String id,_VisionDiscoverHandoff? handoff){
  _discoverReturnExpiry?.cancel();
  final old=_discoverHandoff;
  _discoverHandoff=handoff;_discoverReturnId=id;
  if(old!=null)unawaited(old.close());
  _discoverReturnExpiry=Timer(const Duration(seconds:15),(){
    final unused=_discoverHandoff;_discoverHandoff=null;_discoverReturnId=null;
    if(unused!=null)unawaited(unused.close());
  });
}
_VisionDiscoverHandoff? _takeDiscoverHandoff(String id){
  final pending=_discoverHandoff;
  if(pending==null||pending.id!=id)return null;
  _discoverHandoff=null;return pending;
}
Future<void> discardVisionDiscoverHandoff()async{
  _discoverReturnExpiry?.cancel();_discoverReturnId=null;
  final pending=_discoverHandoff;_discoverHandoff=null;
  await pending?.close();
}

const _discoverIptvPref = 'vision_iptv_discover_favorites';
const _discoverAutoPref = 'vision_iptv_discover_auto';
const _discoverProgrammePref='vision_iptv_discover_programme';
Future<bool> visionDiscoverProgramme() async => (await SharedPreferences.getInstance()).getBool(_discoverProgrammePref) ?? true;
Future<void> setVisionDiscoverProgramme(bool value) async {await (await SharedPreferences.getInstance()).setBool(_discoverProgrammePref,value);visionDiscoverIptvChanged.value++;}
Future<bool> visionDiscoverAuto() async => (await SharedPreferences.getInstance()).getBool(_discoverAutoPref) ?? true;
Future<void> setVisionDiscoverAuto(bool value) async { await (await SharedPreferences.getInstance()).setBool(_discoverAutoPref, value); visionDiscoverIptvChanged.value++; }
Future<bool> visionDiscoverAvailable() async {
  final prefs = await SharedPreferences.getInstance();
  final dir = await getApplicationSupportDirectory();
  for (final list in _iptvLists(prefs).where((l) => l['active'] == 'true')) {
    final file = File('${dir.path}/vision_playlist_${_playlistKey(list)}.sqlite');
    if (!await file.exists()) continue;
    try { final db = sqlite3.open(file.path, mode: OpenMode.readOnly); try { if (db.select('SELECT 1 FROM channels LIMIT 1').isNotEmpty) return true; } finally { db.dispose(); } } catch (_) {}
  }
  if (prefs.getBool(_discoverIptvPref) == true) await prefs.setBool(_discoverIptvPref, false);
  return false;
}
Future<void> setVisionDiscoverEnabled(bool value) async { final prefs = await SharedPreferences.getInstance(); await prefs.setBool(_discoverIptvPref, value && await visionDiscoverAvailable()); visionDiscoverIptvChanged.value++; }
Future<bool> visionDiscoverIptvEnabled() async =>
    (await SharedPreferences.getInstance()).getBool(_discoverIptvPref) ?? false;

List<_Channel> _readDiscoverRecent((String, String, String, String, List<String>) input) {
  final db = sqlite3.open(input.$1, mode: OpenMode.readOnly);
  try {
    final result = <_Channel>[];
    final metadata = db.select('SELECT epg FROM metadata LIMIT 1');
    final epg = input.$4.isNotEmpty ? input.$4 : (metadata.isEmpty ? '' : metadata.first['epg'] as String? ?? '');
    final query = db.prepare('SELECT * FROM channels WHERE grp=? AND name=? AND tvg=? LIMIT 1');
    try {
      for (final id in input.$5) {
        final parts = jsonDecode(id) as List;
        if (parts.length != 4 || parts[0] != input.$2) continue;
        for (final row in query.select([parts[1], parts[2], parts[3]])) {
          result.add(_Channel(row['name'] as String, row['grp'] as String, row['url'] as String, row['logo'] as String,
            drmType: row['drm'] as String?, drmLicense: row['license'] as String?, manifestType: row['manifest'] as String?, tvgId: row['tvg'] as String)
            .withSource(input.$2, input.$3, epg));
        }
      }
    } finally { query.dispose(); }
    return result;
  } finally { db.dispose(); }
}

Future<List<VisionDiscoverChannel>> loadVisionDiscoverChannels() async {
  final prefs = await SharedPreferences.getInstance();
  if (!(prefs.getBool(_discoverIptvPref) ?? false) || !await visionDiscoverAvailable()) return [];
  final ids = prefs.getStringList('vision_iptv_favorites') ?? <String>[];
  final resume = _Channel.fromResumeJson(prefs.getString('vision_iptv_resume_channel'));
  if (ids.isEmpty) return [];
  final support = await getApplicationSupportDirectory();
  final cache = await getApplicationCacheDirectory();
  final found = <String, _Channel>{};
  final custom = _readIptvMap(prefs.getString('vision_iptv_custom_multi_v1'));
  final principals=_iptvAssociationPrincipals(custom);
  final groups=<List<String>>[];
  final rawGroups=custom['sourceAssociations'];
  if(rawGroups is List){
    final used=<String>{};
    for(final group in rawGroups.whereType<List>()){
      final members=group.whereType<String>().where(used.add).toList();
      if(members.length>1)groups.add(members);
    }
  }
  final lookupIds=<String>{...ids,for(final id in ids)if(principals[id]!=null)principals[id]!,for(final group in groups)if(group.any(ids.contains))...group}.toList();
  final active = _iptvLists(prefs).where((l) => l['active'] == 'true').toList();
  for (final list in active) {
    final id = list['id']!;
    final disk = File('${support.path}/vision_playlist_${_playlistKey(list)}.sqlite');
    if (!await disk.exists()) continue;
    try {
      var epg = list['epg'] ?? '';
      if (epg.isEmpty) epg = _defaultEpgUrl(prefs);
      if (epg.isEmpty && resume?.source == id) epg = resume!.epgSource;
      final channels = await compute(_readDiscoverRecent, (disk.path, id, list['name'] ?? 'Lista IPTV', epg, lookupIds));
      for (final c in channels) {
        if (!_hiddenChannels(list).contains(c.favoriteId)) found[c.favoriteId] = c;
      }
    } catch (_) {}
  }
  final overrides = _readIptvMap(prefs.getString('vision_iptv_epg_overrides'));
  final result = <VisionDiscoverChannel>[];
  final now = DateTime.now();
  String clock(DateTime d) => '${d.toLocal().hour.toString().padLeft(2, '0')}:${d.toLocal().minute.toString().padLeft(2, '0')}';
  for (final id in ids) {
    final c = found[id];
    if (c == null) continue;
    final principal=found[principals[id]]??c;
    var name = (custom['names'] as Map?)?[principal.favoriteId] as String? ?? principal.name;
    var logo = principal.logo;
    _Programme? programme;
    if (principal.epgSource.isNotEmpty) {
      final disk = File('${cache.path}/vision_epg_${_sourceId(principal.epgSource)}.sqlite');
      if (await disk.exists()) {
        try {
          final epgId = overrides[principal.favoriteId] as String? ?? principal.tvgId;
          final data = await compute(_readIndexedGuide, (disk.path, [epgId], true));
          if (prefs.getBool('vision_iptv_use_epg_names') == true && (custom['names'] as Map?)?[principal.favoriteId] == null) name = data.names[epgId] ?? name;
          final source = (custom['logos'] as Map?)?[principal.favoriteId] ?? prefs.getString('vision_iptv_logo_source') ?? 'epg';
          if (source != 'm3u' || logo.isEmpty) logo = data.logos[epgId] ?? logo;
          for (final p in data.programmes[epgId] ?? const <_Programme>[]) {
            if (!now.isBefore(p.start) && now.isBefore(p.stop)) { programme = p; break; }
          }
        } catch (_) {}
      }
    }
    name=_applyIptvNameRules(name,principal,custom);
    result.add(VisionDiscoverChannel(c, name, logo, programme?.title ?? 'Sin información EPG', programme?.displayDescription ?? '', programme == null ? '' : '${clock(programme.start)} – ${clock(programme.stop)} · En emisión', programme?.poster ?? '', programme?.subtitle ?? '',start:programme?.start,stop:programme?.stop,sources:[for(final member in groups.firstWhere((g)=>g.contains(id),orElse:()=>[id]))if(found.containsKey(member))found[member]!]));
  }
  return result;
}


const _sportsPref='vision_iptv_discover_sports';
const _sportsEnabledPref='vision_iptv_discover_sports_enabled';
const _sportsDaysPref='vision_iptv_discover_sports_days';
const _sportsCompetitionPref='vision_iptv_discover_sports_competitions_v1';
const _unclassifiedCompetition='Sin clasificar';
int _sportsDays(SharedPreferences prefs){final n=prefs.getInt(_sportsDaysPref)??3;return const [1,3,5,7].contains(n)?n:3;}
Future<int> visionDiscoverSportsDays()async=>_sportsDays(await SharedPreferences.getInstance());
const _sportsReminderPref='vision_iptv_programme_reminders';
const _sportsDefaults=['Fútbol','Baloncesto','Tenis','Pádel','Fórmula 1','Motociclismo','Motor','Ciclismo','Balonmano','Rugby','Golf','Atletismo','Boxeo','Snooker','Deportes de invierno','Fútbol americano','Hípica','Artes marciales mixtas','Vela','Esquí alpino','Esquí de fondo','Luge','Snowboard','Patinaje artístico','Saltos de esquí'];
String _sportKey(String v)=>_normalizeIptvSearch(v.trim());
bool _sportsIndexReady(String path){
  try{final db=sqlite3.open(path,mode:OpenMode.readOnly);try{return db.select('PRAGMA table_info(programmes)').any((r)=>r['name']=='categories')&&db.select('PRAGMA user_version').first.values.first==2;}finally{db.dispose();}}catch(_){return false;}
}
List<String> _sportsCategories(String raw){
  try{
    final result=<String>[];
    for(final category in (jsonDecode(raw) as List).whereType<String>()){
      final parts=category.split(',').map((s)=>s.trim()).where((s)=>s.isNotEmpty).toList();
      if(parts.isEmpty||_sportKey(parts.first)!='deportes'||parts.any((s)=>_sportKey(s).startsWith('programa')))continue;
      for(final part in parts.skip(1)){
        if(!const {'otros','otros deportes','deporte','deportes'}.contains(_sportKey(part)))result.add(part);
      }
    }
    return result;
  }catch(_){return [];}
}
List<String> _readSportsCategories(String path){
  if(!_sportsIndexReady(path))return [];
  final db=sqlite3.open(path,mode:OpenMode.readOnly);
  try{return [for(final r in db.select("SELECT DISTINCT categories FROM programmes WHERE categories IS NOT NULL"))..._sportsCategories(r['categories'] as String)];}finally{db.dispose();}
}
Future<List<String>> _discoverSportOptions(SharedPreferences prefs)async{
  final options=<String,String>{for(final s in _sportsDefaults)_sportKey(s):s};
  final cache=await getApplicationCacheDirectory();
  final support=await getApplicationSupportDirectory();
  final paths=<String>{};
  for(final list in _iptvLists(prefs).where((l)=>l['active']=='true')){
    var epg=list['epg']??'';
    if(epg.isEmpty)epg=_defaultEpgUrl(prefs);
    if(epg.isEmpty){
      final file=File('${support.path}/vision_playlist_${_playlistKey(list)}.sqlite');
      if(await file.exists())try{final db=sqlite3.open(file.path,mode:OpenMode.readOnly);try{epg=db.select('SELECT epg FROM metadata LIMIT 1').first['epg'] as String;}finally{db.dispose();}}catch(_){}
    }
    if(epg.isNotEmpty)paths.add('${cache.path}/vision_epg_${_sourceId(epg)}.sqlite');
  }
  for(final path in paths){try{if(await File(path).exists())for(final s in await compute(_readSportsCategories,path)){options.putIfAbsent(_sportKey(s),()=>s);}}catch(_){}}
  for(final s in prefs.getStringList(_sportsPref)??const <String>[]){options.putIfAbsent(_sportKey(s),()=>s);}
  return options.values.toList()..sort((a,b)=>_sportKey(a).compareTo(_sportKey(b)));
}
// Read the provider's metadata header, not guessed teams or API results.
String _sportCompetition(_Programme p,String sport){
  String clean(String v)=>epgPlainText(v).replaceAll(RegExp(r'\s+'),' ').trim();
  String valid(String v){
    final value=clean(v).replaceFirst(RegExp(r'^[\s·|,;:–—-]+'),'').replaceFirst(RegExp(r'[\s·|,;:–—-]+$'),'').trim();
    final key=_sportKey(value);
    if(value.isEmpty||value.length>100||key==_sportKey(sport)||key=='deportes'||RegExp(r'^(?:temporada|episodio|cap[ií]tulo|jornada|T\s*\d|E\s*\d)\b',caseSensitive:false).hasMatch(value)||RegExp(r'^\d+(?:[/.-]\d+)*$').hasMatch(value))return '';
    return value;
  }
  // DobleM plain titles: DIRECTO ... T26/27 · Premier League.
  // The colored variant can split season and competition into separate spans.
  final season=RegExp(r'\b(?:Temporada\s*:?\s*|T\s*)(?:\d{4}|\d{1,2})(?:\s*[/–-]\s*\d{2,4})?(?:\s+E\s*\d+)?\b',caseSensitive:false);
  final fields=[p.rawTitle,p.episode,p.subtitle,...p.description.split('\n').take(4)];
  for(final raw in fields){
    final line=clean(raw);
    final m=season.firstMatch(line);
    if(m==null)continue;
    final tail=line.substring(m.end).trim().replaceFirst(RegExp(r'^[\s·|,;:–—-]+'),'');
    final value=valid(tail.split(RegExp(r'\s+[·|]\s+')).first);
    if(value.isNotEmpty)return value;
  }
  final spans=RegExp(r'\[COLOR\s+[^\]]+\]([^\[]*)\[/COLOR\]',caseSensitive:false).allMatches(fields.join('\n')).map((m)=>clean(m.group(1)??'')).toList();
  for(var i=0;i+1<spans.length;i++){
    final match=season.firstMatch(spans[i]);
    if(match!=null&&spans[i].substring(match.end).trim().isEmpty){
      final value=valid(spans[i+1]);
      if(value.isNotEmpty)return value;
    }
  }
  return _unclassifiedCompetition;
}
class VisionDiscoverSport {
  const VisionDiscoverSport(this.channel,this.sport,this.id,{this.reminded=false,this.sourceName='',this.sourceLogo='',this.sourceList='',this.sourceGroup='',this.sourceCount=1,this.favorite=false,this.competition=_unclassifiedCompetition});
  final String competition;
  final bool reminded,favorite;
  final String sourceName,sourceLogo,sourceList,sourceGroup;
  final int sourceCount;
  String get sourceSignature=>jsonEncode([sourceName,sourceLogo,sourceList,sourceGroup,sourceCount,favorite]);
  final VisionDiscoverChannel channel;
  final String sport,id;
  bool get live=>!DateTime.now().isBefore(channel.start!)&&DateTime.now().isBefore(channel.stop!);
}
List<(String,_Programme,String)> _readSportsProgrammes((String,Set<String>,int,int) input){
  if(!_sportsIndexReady(input.$1))return [];
  final db=sqlite3.open(input.$1,mode:OpenMode.readOnly);
  try{
    final result=<(String,_Programme,String)>[];
    final q=db.prepare("SELECT channel,start,stop,title,description,poster,subtitle,year,categories FROM programmes WHERE stop>? AND start<? AND categories IS NOT NULL ORDER BY start");
    try{for(final r in q.select([input.$3,input.$4])){
      final title=r['title'] as String, plain=_sportKey(epgPlainText(title));
      if(!RegExp(r'^directo(?:\s|:|$)').hasMatch(plain))continue;
      if(RegExp(r'\b(previa|resumen(?:es)?|repeticion|sorteo|tertulia|documental|diferido|postpartido)\b').hasMatch(plain))continue;
      final matches=_sportsCategories(r['categories'] as String).where((s)=>input.$2.contains(_sportKey(s)));
      if(matches.isEmpty)continue;
      result.add((r['channel'] as String,_Programme(title,DateTime.fromMillisecondsSinceEpoch(r['start'] as int,isUtc:true),DateTime.fromMillisecondsSinceEpoch(r['stop'] as int,isUtc:true),r['description'] as String,poster:r['poster'] as String,subtitle:r['subtitle'] as String? ?? '',year:r['year'] as int?),matches.first));
    }}finally{q.dispose();}
    return result;
  }finally{db.dispose();}
}
Future<List<VisionDiscoverSport>> loadVisionDiscoverSports({bool ignoreCompetitionFilter=false,Set<String>? selectedSports,int? horizonDays})async{
  final prefs=await SharedPreferences.getInstance();
  final selected=selectedSports??(prefs.getStringList(_sportsPref)??const <String>[]).map(_sportKey).toSet();
  if((!ignoreCompetitionFilter&&!(prefs.getBool(_sportsEnabledPref)??true))||selected.isEmpty)return [];
  final exclusions=_readIptvMap(prefs.getString(_sportsCompetitionPref));
  final now=DateTime.now();
  final midnight=DateTime(now.year,now.month,now.day),tomorrow=DateTime(now.year,now.month,now.day+(horizonDays??_sportsDays(prefs)));
  final support=await getApplicationSupportDirectory(),cache=await getApplicationCacheDirectory();
  final favorites=(prefs.getStringList('vision_iptv_favorites')??const <String>[]).toSet();
  final custom=_readIptvMap(prefs.getString('vision_iptv_custom_multi_v1'));
  final overrides=_readIptvMap(prefs.getString('vision_iptv_epg_overrides'));
  final principals=_iptvAssociationPrincipals(custom);
  final favoriteGroups=favorites.map((id)=>principals[id]??id).toSet();
  final reminders=_readIptvMap(prefs.getString(_sportsReminderPref));
  final associationOrder=<String,int>{};
  final associationMembers=<String,List<String>>{};
  final rawGroups=custom['sourceAssociations'];
  if(rawGroups is List){
    final used=<String>{};
    for(final g in rawGroups.whereType<List>()){
      final ids=g.whereType<String>().where(used.add).toList();
      if(ids.length<2)continue;
      for(var i=0;i<ids.length;i++){associationOrder[ids[i]]=i;associationMembers[ids[i]]=ids;}
    }
  }
  final channels=<_Channel>[];
  for(final list in _iptvLists(prefs).where((l)=>l['active']=='true')){
    final id=list['id']!,disk=File('${support.path}/vision_playlist_${_playlistKey(list)}.sqlite');
    if(!await disk.exists())continue;
    try{
      final snapshot=await compute(_readPlaylistSnapshot,(disk.path,id,_hiddenGroups(list),favorites));
      var epg=list['epg']??'';if(epg.isEmpty)epg=_defaultEpgUrl(prefs);if(epg.isEmpty)epg=snapshot.epg;
      final hidden=_hiddenChannels(list),groups=_hiddenGroups(list);
      for(final raw in snapshot.channels){
        final c=raw.withSource(id,list['name']??'Lista IPTV',epg);
        if(!hidden.contains(c.favoriteId)&&(!groups.contains(c.group)||favorites.contains(c.favoriteId)))channels.add(c);
      }
    }catch(_){}
  }
  final byId={for(final c in channels)c.favoriteId:c};
  final last=custom['lastWorkingSources'];
  final preferLast=custom['failoverEnabled']!=false&&custom['preferLastSource']==true;
  final logoCatalogues=<String,Map<String,String>>{};
  Future<Map<String,String>> logoCatalogue(String url)async{
    if(url.isEmpty)return const {};
    if(logoCatalogues.containsKey(url))return logoCatalogues[url]!;
    final path='${cache.path}/vision_epg_${_sourceId(url)}.sqlite';
    try{
      final ram=await _guideRamSource(url,path);
      if(ram!=null)return logoCatalogues[url]=(await _guideRamCatalogue(url,ram)).logos;
    }catch(_){}
    return logoCatalogues[url]=const {};
  }
  Future<String> sportSourceLogo(_Channel source,_Channel logical)async{
    final principal=byId[principals[logical.favoriteId]]??logical;
    final choices=custom['logos'] as Map?;
    final choice=choices?[source.favoriteId] as String? ?? choices?[principal.favoriteId] as String? ?? prefs.getString('vision_iptv_logo_source')??'epg';
    if(choice=='m3u'&&source.logo.isNotEmpty)return source.logo;
    final sourceId=overrides[source.favoriteId] as String? ?? source.tvgId;
    var epg=(await logoCatalogue(source.epgSource))[sourceId]??'';
    if(epg.isEmpty){
      final id=overrides[principal.favoriteId] as String? ?? principal.tvgId;
      epg=(await logoCatalogue(principal.epgSource))[id]??'';
    }
    return epg.isNotEmpty?epg:source.logo;
  }
  // Match IPTV's source order and remembered-source preference without
  // changing the logical channel used by the EPG or persisted reminders.
  _Channel initialSource(_Channel c){
    final ids=associationMembers[c.favoriteId]??[c.favoriteId];
    final sources=ids.map((id)=>byId[id]).whereType<_Channel>().toList();
    if(sources.isEmpty)return c;
    final recording=sources.where((source)=>_visionRecorder.jobs.values.any((j)=>j['url']==source.url&&j['state']=='recording')).firstOrNull;
    if(recording!=null)return recording;
    final anchor=principals[c.favoriteId]??c.favoriteId;
    final remembered=last is Map?last[anchor]??last[c.favoriteId]:null;
    return (preferLast?sources.where((source)=>source.favoriteId==remembered).firstOrNull:null)??sources.first;
  }
  final mapping=<String,Map<String,List<_Channel>>>{};
  for(final c in channels){
    final p=byId[principals[c.favoriteId]]??c;
    final id=overrides[p.favoriteId] as String? ?? p.tvgId;
    if(id.isEmpty||p.epgSource.isEmpty)continue;
    mapping.putIfAbsent(p.epgSource,()=>{}).putIfAbsent(id,()=>[]).add(c);
  }
  int rank(_Channel c)=>favorites.contains(c.favoriteId)?0:favoriteGroups.contains(principals[c.favoriteId]??c.favoriteId)?1:2;
  final candidates=<(_Channel,_Programme,String,int)>[];
  for(final e in mapping.entries){
    final file=File('${cache.path}/vision_epg_${_sourceId(e.key)}.sqlite');
    if(!await file.exists())continue;
    try{
      final rows=await compute(_readSportsProgrammes,(file.path,selected,midnight.millisecondsSinceEpoch,tomorrow.millisecondsSinceEpoch));
      for(final row in rows){for(final c in e.value[row.$1]??const <_Channel>[]){candidates.add((c,row.$2,row.$3,rank(c)));}}
    }catch(_){}
  }
  candidates.sort((a,b){final n=a.$2.start.compareTo(b.$2.start);return n!=0?n:a.$4.compareTo(b.$4);});
  final groups=<List<(_Channel,_Programme,String,int)>>[];
  String key(_Programme p)=>_sportKey(epgPlainText(p.rawTitle)).replaceAll(RegExp(r'\s+'),' ').trim();
  final byTitle=<String,List<List<(_Channel,_Programme,String,int)>>>{};
  for(final c in candidates){
    final p=c.$2,k=key(p);
    final bucket=byTitle.putIfAbsent(k,()=>[]);
    final existing=bucket.where((g)=>g.first.$2.start.difference(p.start).inMinutes.abs()<=15).firstOrNull;
    if(existing!=null){existing.add(c);continue;}
    if(p.poster.isNotEmpty&&RegExp(r'\s[-–]\s').hasMatch(k)&&bucket.any((g)=>g.any((v)=>v.$2.poster==p.poster&&v.$1.favoriteId==c.$1.favoriteId)))continue;
    final group=[c];bucket.add(group);groups.add(group);
  }
  String clock(DateTime d)=>'${d.toLocal().hour.toString().padLeft(2,'0')}:${d.toLocal().minute.toString().padLeft(2,'0')}';
  final result=<VisionDiscoverSport>[];
  for(final g in groups){
    final first=g.first.$2;
    final available=g.where((v)=>v.$2.stop.isAfter(now)).toList();
    if(available.isEmpty)continue;
    available.sort((a,b){final al=!now.isBefore(a.$2.start),bl=!now.isBefore(b.$2.start);if(al!=bl)return al?-1:1;final ag=principals[a.$1.favoriteId]??a.$1.favoriteId,bg=principals[b.$1.favoriteId]??b.$1.favoriteId;if(ag==bg)return (associationOrder[a.$1.favoriteId]??0).compareTo(associationOrder[b.$1.favoriteId]??0);final ar=favoriteGroups.contains(ag)?0:2,br=favoriteGroups.contains(bg)?0:2;return ar!=br?ar.compareTo(br):a.$4.compareTo(b.$4);});
    final c=available.first.$1,p=available.first.$2;
    final sport=available.first.$3;
    final competition=_sportCompetition(p,sport);
    final excluded=exclusions[_sportKey(sport)];
    if(!ignoreCompetitionFilter&&excluded is List&&excluded.contains(_sportKey(competition)))continue;
    final name=_applyIptvNameRules((custom['names'] as Map?)?[c.favoriteId] as String? ?? c.name,c,custom);
    final isLive=!now.isBefore(p.start);
    final local=p.start.toLocal();
    final date=local.year==now.year&&local.month==now.month&&local.day==now.day?'Hoy':'${local.day}/${local.month}';
    final channel=VisionDiscoverChannel(c,name,c.logo,p.title,p.displayDescription,'${isLive?'EN DIRECTO · ':''}$date · ${clock(p.start)} – ${clock(p.stop)}',p.poster,p.subtitle,start:p.start,stop:p.stop);
    final eventId='${key(first)}|${first.start.millisecondsSinceEpoch}';
    final reminded=reminders.values.whereType<Map>().any((r)=>r['sportEvent']==eventId||g.any((v)=>r['channel']==v.$1.favoriteId&&r['start']==v.$2.start.millisecondsSinceEpoch));
    final source=initialSource(c);
    final ids=associationMembers[c.favoriteId]??[c.favoriteId];
    result.add(VisionDiscoverSport(channel,sport,eventId,reminded:reminded,competition:competition,
      sourceName:source.name,sourceLogo:await sportSourceLogo(source,c),sourceList:source.sourceName,sourceGroup:source.group,
      sourceCount:ids.length,favorite:ids.any(favorites.contains)));
  }
  result.sort((a,b){if(a.live!=b.live)return a.live?-1:1;return a.channel.start!.compareTo(b.channel.start!);});
  return result;
}


String _sportReminderId(VisionDiscoverChannel c)=>jsonEncode([c.id,c.start!.millisecondsSinceEpoch]);

// Use the same persisted reminders as the IPTV guide; never persist a stream URL.
Future<void> editVisionSportReminder(BuildContext context,VisionDiscoverSport event)async{
  // Await the actual route removal, not merely the pop result, so the
  // Discover caller can keep its existing player and selection throughout.
  Future<int?> menuDialog(WidgetBuilder builder)async{
    if(!context.mounted)return null;
    final route=DialogRoute<int>(context:context,builder:builder);
    final value=await Navigator.of(context,rootNavigator:true).push(route);
    await route.completed;
    return value;
  }
  final c=event.channel,prefs=await SharedPreferences.getInstance();
  if(!context.mounted||!c.start!.isAfter(DateTime.now()))return;
  final reminders=_readIptvMap(prefs.getString(_sportsReminderPref));
  final id=_sportReminderId(c);
  final existing=reminders.entries.where((e)=>e.key==id||(e.value is Map&&e.value['sportEvent']==event.id)).firstOrNull;
  var minutes=(existing?.value as Map?)?['minutes'] as int? ?? prefs.getInt('vision_iptv_reminder_minutes')??5;
  var automatic=(existing?.value as Map?)?['auto'] as bool? ?? prefs.getBool('vision_iptv_reminder_auto')??false;
  while(context.mounted){
    final choice=await menuDialog((_)=>_VisionReminderMenu(title:epgPlainText(c.programme),subtitle:'${c.name} · ${c.schedule}',rows:[
      (1,'Antelación del aviso',minutes==0?'Al comenzar':'$minutes min',Icons.timer),
      (2,'Cambiar automáticamente al comenzar',automatic?'Sí':'No',Icons.swap_horiz),
      (3,existing==null?'Guardar recordatorio':'Guardar cambios','',Icons.notifications_active),
      if(existing!=null)(4,'Cancelar recordatorio','',Icons.notifications_off),
      (0,'Cerrar','',Icons.close),
    ],submenuIds:const {1}));
    if(!context.mounted||choice==null||choice==0)return;
    if(choice==1){
      final value=await menuDialog((_)=>_VisionReminderMenu(title:'Antelación del aviso',rows:[
        for(final n in [0,5,10,20])(n,n==0?'Al comenzar':'$n minutos',n==minutes?'Actual':'',Icons.timer),
        (-1,'Personalizada','',Icons.edit),
      ],submenuIds:const {-1}));
      if(!context.mounted)return;
      if(value==-1){final n=await menuDialog((_)=>_VisionReminderMinutes(initial:minutes));if(n!=null)minutes=n;}
      else if(value!=null)minutes=value;
      continue;
    }
    if(choice==2){automatic=!automatic;continue;}
    final current=_readIptvMap(prefs.getString(_sportsReminderPref));
    if(existing!=null)current.remove(existing.key);
    if(choice==3&&c.start!.isAfter(DateTime.now())){
      current[id]={'channel':c.id,'name':c.name,'title':c.programme,'poster':c.poster,'description':c.description,'logo':c.logo,'start':c.start!.millisecondsSinceEpoch,'stop':c.stop!.millisecondsSinceEpoch,'minutes':minutes,'auto':automatic,'notified':false,'sportEvent':event.id};
    }
    await prefs.setString(_sportsReminderPref,jsonEncode(current));
    visionDiscoverIptvChanged.value++;
    return;
  }
}

// Resolve the logical channel using current associations and list snapshots,
// so changes to the source priority after scheduling are respected by IPTV.
Future<VisionDiscoverChannel?> _resolveDiscoverReminder(Map r)async{
  final id=r['channel'] as String?;
  if(id==null)return null;
  final prefs=await SharedPreferences.getInstance();
  final custom=_readIptvMap(prefs.getString('vision_iptv_custom_multi_v1'));
  final groups=custom['sourceAssociations'];
  final ids=<String>[id];
  if(groups is List){for(final g in groups.whereType<List>()){if(g.contains(id)){ids.addAll(g.whereType<String>().where((v)=>v!=id));break;}}}
  final support=await getApplicationSupportDirectory();
  final found=<String,_Channel>{};
  for(final list in _iptvLists(prefs).where((l)=>l['active']=='true')){
    final listId=list['id']!,disk=File('${support.path}/vision_playlist_${_playlistKey(list)}.sqlite');
    if(!await disk.exists())continue;
    try{
      var epg=list['epg']??'';if(epg.isEmpty)epg=_defaultEpgUrl(prefs);
      final channels=await compute(_readDiscoverRecent,(disk.path,listId,list['name']??'Lista IPTV',epg,ids));
      final hidden=_hiddenChannels(list);
      for(final c in channels){if(!hidden.contains(c.favoriteId))found[c.favoriteId]=c;}
    }catch(_){}
  }
  final favorites=(prefs.getStringList('vision_iptv_favorites')??const <String>[]).toSet();
  final c=found[id]??ids.map((v)=>found[v]).whereType<_Channel>().where((v)=>favorites.contains(v.favoriteId)).firstOrNull??ids.map((v)=>found[v]).whereType<_Channel>().firstOrNull;
  if(c==null)return null;
  return VisionDiscoverChannel(c,r['name'] as String? ?? c.name,r['logo'] as String? ?? c.logo,r['title'] as String? ?? '',r['description'] as String? ?? '', '',r['poster'] as String? ?? '', '',start:DateTime.fromMillisecondsSinceEpoch(r['start'] as int),stop:DateTime.fromMillisecondsSinceEpoch(r['stop'] as int));
}

bool _discoverReminderChecking=false;
Future<VisionDiscoverChannel?> checkVisionDiscoverReminders(BuildContext context)async{
  if(_discoverReminderChecking||!context.mounted||ModalRoute.of(context)?.isCurrent!=true)return null;
  _discoverReminderChecking=true;
  try{
    final prefs=await SharedPreferences.getInstance();
    final reminders=_readIptvMap(prefs.getString(_sportsReminderPref));
    final now=DateTime.now().millisecondsSinceEpoch;
    final entries=reminders.entries.where((e)=>e.value is Map&&e.value['sportEvent']!=null).toList()..sort((a,b)=>(a.value['start'] as int).compareTo(b.value['start'] as int));
    Future<void> save(String id,Map? value)async{
      final current=_readIptvMap(prefs.getString(_sportsReminderPref));
      if(!current.containsKey(id))return;
      if(value==null){current.remove(id);}else{current[id]=value;}
      await prefs.setString(_sportsReminderPref,jsonEncode(current));visionDiscoverIptvChanged.value++;
    }
    for(final e in entries){
      final r=Map<String,dynamic>.from(e.value as Map),start=r['start'] as int,stop=r['stop'] as int;
      if(now>=stop){await save(e.key,null);continue;}
      if(!context.mounted||ModalRoute.of(context)?.isCurrent!=true)return null;
      if(now>=start&&r['auto']==true){
        final channel=await _resolveDiscoverReminder(r);
        if(channel!=null){await save(e.key,null);return channel;}
        continue;
      }
      if(r['notified']==true||now<start-(r['minutes'] as int? ?? 5)*60000)continue;
      r['notified']=true;await save(e.key,r);
      if(!context.mounted||ModalRoute.of(context)?.isCurrent!=true)return null;
      ModalRoute<dynamic>? route;
      final timer=Timer.periodic(const Duration(seconds:1),(_){
        if(r['auto']==true&&DateTime.now().millisecondsSinceEpoch>=start&&route?.isCurrent==true)route?.navigator?.pop(3);
      });
      int? choice;
      try{
        choice=await showDialog<int>(context:context,barrierDismissible:false,builder:(ctx){
          route=ModalRoute.of(ctx);
          return _VisionReminderMenu(title:epgPlainText(r['title'] as String),subtitle:r['name'] as String? ?? '',programmeAlert:true,poster:r['poster'] as String? ?? '',description:r['description'] as String? ?? '',logo:r['logo'] as String? ?? '',automatic:r['auto']==true,
            rows:const [(4,'Ir al canal','',Icons.play_arrow),(1,'Cambiar al comenzar','',Icons.swap_horiz),(0,'Cerrar aviso','',Icons.check),(2,'Cancelar recordatorio','',Icons.notifications_off)]);
        });
      }finally{timer.cancel();}
      if(choice==3||choice==4){
        final channel=await _resolveDiscoverReminder(r);
        if(channel!=null){await save(e.key,null);return channel;}
      }else if(choice==1){r['auto']=true;await save(e.key,r);}
      else if(choice==2||r['auto']!=true){await save(e.key,null);}
      return null;
    }
    return null;
  }finally{_discoverReminderChecking=false;}
}

/// Capture the current IPTV owner before opening the root scoreboard dialog.
({bool Function(VisionDiscoverChannel) canTune,Future<void> Function(VisionDiscoverChannel) tune})? captureVisionIptvFootballTuner(){
  final owner=_IptvPlayerState._footballTuneOwner;
  if(owner==null||!owner._footballTuneAvailable)return null;
  return (canTune:owner._footballChannelAvailable,tune:owner._tuneFootballChannel);
}

Future<void> openVisionDiscoverChannel(BuildContext context, VisionDiscoverChannel channel) async {
  await PlexTrailerPreview.stop();
  if (!context.mounted) return;
  final transfer=_fullscreenHandoff;
  if(transfer!=null&&transfer.id==channel.id){
    try{
      await MethodChannel(transfer.player is PlayerAndroid?'com.plezy/exo_player':'com.plezy/mpv_player').invokeMethod<void>('setIptvBounds',{'left':0,'top':0,'width':0,'height':0});
    }catch(_){}
  }
  if(!context.mounted){await _discardFullscreenHandoff();return;}
  try{
    await Navigator.of(context).push(PageRouteBuilder<void>(pageBuilder:(routeContext,_,__) => VisionIptvScreen(
      discoverChannel: channel,
      onExit: () { if (routeContext.mounted) Navigator.of(routeContext).pop(); },
    ),transitionDuration:Duration.zero,reverseTransitionDuration:Duration.zero));
  }finally{await _discardFullscreenHandoff();}
}

bool _visionSplitEligible(_Channel channel,bool useExo,bool forceHls)=>Platform.isAndroid&&useExo&&!forceHls&&_visionRecorder.supported(channel);
Future<String> _visionSplitUrl(String source) async {
  final url=await const MethodChannel('plezy/vision_recording').invokeMethod<String>('splitUrl',{'url':source});
  if(url==null)throw StateError('Distribuidor MPEG-TS no disponible');
  return url;
}
(String?,String?) _visionClearKeyLicense(String? license) {
  String? localLicense,licenseUrl;
          if (license == null || license.isEmpty) throw StateError('Missing ClearKey license');
          final input = license.trim();
          // Match a hexadecimal pair before attempting to interpret it as a URI or JSON.
          // Kodi-style playlists may wrap the pair in braces.
          final pairPattern = RegExp(r'^([0-9a-fA-F]{32})\s*:\s*([0-9a-fA-F]{32})$');
          final bare = input.startsWith('{') && input.endsWith('}')
              ? input.substring(1, input.length - 1).trim() : input;
          final pair = pairPattern.firstMatch(bare);
          if (pair != null) {
            String encodeHex(String hex) {
              final bytes = List<int>.generate(16, (i) => int.parse(hex.substring(i * 2, i * 2 + 2), radix: 16));
              // Match the unpadded Base64 representation used by existing working JSON licenses.
              return base64Encode(bytes).replaceAll('=', '');
            }
            localLicense = jsonEncode({'keys': [{'kty': 'oct', 'kid': encodeHex(pair.group(1)!), 'k': encodeHex(pair.group(2)!)}], 'type': 'temporary'});
          } else if (input.startsWith('{')) {
            final decoded = jsonDecode(input);
            if (decoded is! Map || decoded.isEmpty) throw StateError('Invalid ClearKey license');
            if (decoded['keys'] is List) {
              localLicense = jsonEncode(decoded);
            } else {
              final hex = RegExp(r'^[0-9a-fA-F]{32}$');
              String encodeHex(String value) => base64UrlEncode(List<int>.generate(16,
                (i) => int.parse(value.substring(i * 2, i * 2 + 2), radix: 16))).replaceAll('=', '');
              final keys = <Map<String,String>>[];
              for (final entry in decoded.entries) {
                final kid = entry.key, key = entry.value;
                if (kid is! String || key is! String || !hex.hasMatch(kid) || !hex.hasMatch(key)) {
                  throw StateError('Invalid ClearKey license');
                }
                keys.add({'kty':'oct','kid':encodeHex(kid),'k':encodeHex(key)});
              }
              localLicense = jsonEncode({'keys':keys,'type':'temporary'});
            }
          } else {
            final licenseUri = Uri.tryParse(input);
            if (licenseUri != null && ['http', 'https'].contains(licenseUri.scheme) && licenseUri.host.isNotEmpty) {
              licenseUrl = input;
            } else {
              throw StateError('Unsupported ClearKey license');
            }
          }
  return (localLicense,licenseUrl);
}

Future<void> _openVisionIptvMedia(Player player, _Channel channel, bool useExo, bool forceHls) async {
      final path = Uri.parse(channel.url).path.toLowerCase();
      final isDash = path.endsWith('.mpd') || channel.manifestType == 'mpd' || channel.manifestType == 'dash';
      // Media3 infers DASH from the manifest URI when no HLS MIME is forced.
      final forceLiveHls = !useExo ||
          (!isDash && (forceHls || path.endsWith('.m3u8')));
      if (useExo) {
        final format = isDash ? 'DASH' : (forceLiveHls ? 'HLS' : 'Auto');
        debugPrint('[VisionIPTV] Exo format: $format');
      }
      debugPrint('[VisionDRM] preparing playback');
      final drmType = channel.drmType;
      final license = channel.drmLicense;
      final clearKey = drmType == 'clearkey' || drmType == 'org.w3.clearkey';
      debugPrint('[VisionDRM] DASH=$isDash DRM recognized=$clearKey license present=${license != null && license.isNotEmpty}');
      if (useExo && player is PlayerAndroid && (isDash || clearKey)) {
        String? localLicense;
        String? licenseUrl;
        if (clearKey) {
          (localLicense,licenseUrl)=_visionClearKeyLicense(license);
        }
        debugPrint('[VisionDRM] invoking native player');
        await player.open(Media(channel.url), isLive: false, dashManifest: true,
          clearKeyLicense: localLicense, clearKeyLicenseUrl: licenseUrl);
      } else {
        final url=_visionSplitEligible(channel,useExo,forceHls)?await _visionSplitUrl(channel.url):channel.url;
        await player.open(Media(url), isLive: forceLiveHls);
      }
      debugPrint('[VisionDRM] open returned');
}

class VisionDiscoverPreview extends StatefulWidget {
  const VisionDiscoverPreview({super.key, required this.channel,this.visible=true});
  final VisionDiscoverChannel channel;
  final bool visible;
  @override
  State<VisionDiscoverPreview> createState() => _VisionDiscoverPreviewState();
}
class _VisionDiscoverPreviewState extends State<VisionDiscoverPreview> {
  static Future<void> _queue = Future<void>.value();
  static Future<void> get settled => _queue;
  static _VisionDiscoverPreviewState? _active;
  final _video = GlobalKey();
  Player? _player;
  _VisionDiscoverHandoff? _adopted;
  final _firstFrame=ValueNotifier<bool>(false);
  StreamSubscription<void>? _frames;
  StreamSubscription<dynamic>? _previewErrors;
  bool _ready = false, _failed = false, _cancelled = false, _recordingBlocked=false, _checkingConnections=false;
  Timer? _delay,_connectionTimer,_sourceDeadline,_retry;
  StreamSubscription<bool>? _buffering;
  _Channel? _actualSource;
  List<_Channel> _sources=[];
  final Set<String> _attempted={};
  bool _failover=true,_preferLast=false,_blackDetect=true,_probeBusy=false,_validated=false,_retryPending=false,_opening=false;
  int _seconds=10,_blackSeconds=10,_generation=0;
  DateTime? _blackSince;
  bool get _alive=>mounted&&!_cancelled;
  bool get _canFailover=>_failover&&_sources.length>1;
  bool get _canProbe=>_canFailover&&_blackDetect&&_player is PlayerAndroid&&(_actualSource?.drmType??'').isEmpty&&(_actualSource?.drmLicense??'').isEmpty;
  Future<void> _configureSources() async {
    final prefs=await SharedPreferences.getInstance();
    if(!_alive)return;
    final custom=_readIptvMap(prefs.getString('vision_iptv_custom_multi_v1'));
    _failover=custom['failoverEnabled']!=false;
    _preferLast=custom['preferLastSource']==true;
    _blackDetect=custom['failoverBlackDetect']!=false;
    final seconds=custom['failoverSeconds'],black=custom['failoverBlackSeconds'];
    _seconds=seconds is int&&[3,5,10,15].contains(seconds)?seconds:10;
    _blackSeconds=black is int&&[5,10,15,20,30].contains(black)?black:10;
    _sources=widget.channel.sources.isEmpty?[widget.channel._channel]:List<_Channel>.of(widget.channel.sources);
    final last=custom['lastWorkingSources'];
    final anchor=_iptvAssociationPrincipals(custom)[widget.channel.id]??widget.channel.id;
    final remembered=last is Map?(last[anchor]??last[widget.channel.id]):null;
    _actualSource??=(_failover&&_preferLast?_sources.where((c)=>c.favoriteId==remembered).firstOrNull:null)??_sources.first;
  }
  Future<void> _rememberSource() async {
    final source=_actualSource;
    if(!_alive||source==null||_sources.length<2||_validated)return;
    _validated=true;_attempted.clear();
    final prefs=await SharedPreferences.getInstance();
    if(!_alive||!identical(source,_actualSource))return;
    final custom=_readIptvMap(prefs.getString('vision_iptv_custom_multi_v1'));
    final raw=custom['lastWorkingSources'];
    final last=raw is Map?Map<String,dynamic>.from(raw):<String,dynamic>{};
    if(_sources.every((c)=>last[c.favoriteId]==source.favoriteId))return;
    for(final c in _sources){last[c.favoriteId]=source.favoriteId;}
    custom['lastWorkingSources']=last;
    await prefs.setString('vision_iptv_custom_multi_v1',jsonEncode(custom));
  }
  void _armDeadline(){
    _sourceDeadline?.cancel();
    if(!_alive||!_canFailover)return;
    final gen=_generation;
    _sourceDeadline=Timer(Duration(seconds:_seconds),(){if(_alive&&gen==_generation)_sourceFailed();});
  }
  void _sourceFailed({bool delayed=false}){
    if(!_alive||_retryPending)return;
    _sourceDeadline?.cancel();
    setState(()=>_failed=true);
    if(!_canFailover)return;
    _retryPending=true;
    final gen=_generation;
    _retry=Timer(Duration(milliseconds:delayed?_seconds*1000:150),(){
      if(!_alive||gen!=_generation)return;
      _queue=_queue.then((_)async{
        if(!_alive||gen!=_generation)return;
        _retryPending=false;
        final current=_actualSource;
        if(current!=null)_attempted.add(current.favoriteId);
        final index=_sources.indexWhere((c)=>c.favoriteId==current?.favoriteId);
        final ordered=index<0?_sources:[..._sources.skip(index+1),..._sources.take(index+1)];
        await _visionRecorder.refreshConnections();
        if(!_alive||gen!=_generation)return;
        final next=ordered.where((c)=>!_attempted.contains(c.favoriteId)&&_visionRecorder.connectionBlockers(c,reserveSoon:true).isEmpty).firstOrNull;
        if(next==null)return;
        await _releasePreview();
        if(!_alive)return;
        _actualSource=next;
        await _start();
      }).catchError((Object _){});
    });
  }
  void _listen(Player p){
    _previewErrors=p.streams.error.listen((_){if(_alive&&identical(p,_player))_sourceFailed();});
    _buffering=p.streams.buffering.listen((busy){
      if(!_alive||!identical(p,_player)||!_ready||_retryPending)return;
      if(busy){_armDeadline();}else{_sourceDeadline?.cancel();}
    });
    _frames=p.streams.playbackRestart.listen((_){
      if(!_alive||!identical(p,_player))return;
      _sourceDeadline?.cancel();_retry?.cancel();_retryPending=false;
      _firstFrame.value=true;setState((){_ready=true;_failed=false;});_resize();
      if(!_canProbe)unawaited(_rememberSource());
    });
  }
  Future<void> _probeSignal() async {
    if(!_alive||!widget.visible||!_ready||_failed||_opening||_retryPending||_probeBusy||!_canProbe)return;
    final p=_player,gen=_generation;
    _probeBusy=true;
    try{
      final sample=await const MethodChannel('com.plezy/exo_player').invokeMapMethod<String,dynamic>('sampleVisionSignal').timeout(const Duration(seconds:2));
      if(!_alive||gen!=_generation||!identical(p,_player)||_failed||!widget.visible)return;
      if(sample==null||sample['black'] is! bool){_blackSince=null;return;}
      if(sample['black']==false||sample['silent']==false){_blackSince=null;unawaited(_rememberSource());return;}
      if(sample['silent']!=true){_blackSince=null;return;}
      _blackSince??=DateTime.now();
      if(DateTime.now().difference(_blackSince!).inSeconds>=_blackSeconds){
        _blackSince=null;_sourceFailed(delayed:true);
      }
    }catch(_){_blackSince=null;}finally{_probeBusy=false;}
  }
  void _cancelFailover(){
    ++_generation;_sourceDeadline?.cancel();_retry?.cancel();_retryPending=false;_blackSince=null;
  }
  Future<bool> _transferFullscreen()async{
    final p=_player;
    if(p==null||!_ready||_failed||_recordingBlocked||_cancelled)return false;
    _cancelled=true;_delay?.cancel();_connectionTimer?.cancel();_cancelFailover();
    await _frames?.cancel();await _previewErrors?.cancel();await _buffering?.cancel();_frames=null;_previewErrors=null;_buffering=null;
    if(!mounted||!identical(_player,p)){return false;}
    final handoff=_adopted??_VisionDiscoverHandoff(widget.channel.id,_actualSource??widget.channel._channel,p,false);
    _player=null;_adopted=null;
    await _discardFullscreenHandoff();_fullscreenHandoff=handoff;
    debugPrint('[VisionIPTV] Preview transferred to fullscreen');
    return true;
  }
  Future<void> _releasePreview() async {
    _cancelFailover();
    await _frames?.cancel();await _previewErrors?.cancel();await _buffering?.cancel();_frames=null;_previewErrors=null;_buffering=null;
    final player=_player;_player=null;
    final adopted=_adopted;_adopted=null;
    if(mounted&&!_cancelled){_firstFrame.value=false;setState(()=>_ready=false);}
    if(adopted!=null){await adopted.close();}else if(player!=null){try{await player.dispose();}catch(_){}}
  }
  Future<void> _checkConnections() async {
    if(_cancelled||!mounted||_checkingConnections)return;
    _checkingConnections=true;
    try{
      await _visionRecorder.refreshConnections();
      if(_cancelled||!mounted)return;
      final blocked=_visionRecorder.connectionBlockers(_actualSource??widget.channel._channel,reserveSoon:true).isNotEmpty;
      if(blocked==_recordingBlocked)return;
      setState(()=>_recordingBlocked=blocked);
      _queue=_queue.then((_)async{if(_cancelled||!mounted)return;if(_recordingBlocked){await _releasePreview();}else if(_player==null){await _start();}}).catchError((Object _){});
    }catch(_){}finally{_checkingConnections=false;}
  }
  @override
  void initState() {
    super.initState();
    _active=this;
    _connectionTimer=Timer.periodic(const Duration(seconds:1),(_){unawaited(_checkConnections());unawaited(_probeSignal());});
    _adopted=_takeDiscoverHandoff(widget.channel.id);
    if(_adopted!=null){
      final p=_adopted!.player;_player=p;_ready=true;_firstFrame.value=true;
      _actualSource=_adopted!.source;
      _listen(p);
      unawaited(_configureSources().then((_) {if(_alive&&identical(p,_player)&&!_canProbe)unawaited(_rememberSource());}));
      _resize();unawaited(_checkConnections());
      debugPrint('[VisionIPTV] Discover adopted existing live player');
      return;
    }
    _delay = Timer(const Duration(milliseconds: 200), () {
      _queue = _queue.then((_) => _start()).catchError((Object _) {});
    });
  }
  Future<void> _start() async {
    if (_cancelled || !mounted) return;
    try {
      await PlexTrailerPreview.stop();
      if (_cancelled || !mounted) return;
      final prefs = await SharedPreferences.getInstance();
      if (_cancelled || !mounted) return;
      final useExo = prefs.getBool('vision_iptv_exo') ?? true;
      await _configureSources();
      if(!_alive)return;
      final c = _actualSource??widget.channel._channel;
      _validated=false;_blackSince=null;_opening=true;
      await _visionRecorder.refreshConnections();
      if(_cancelled||!mounted)return;
      if(_visionRecorder.connectionBlockers(c,reserveSoon:true).isNotEmpty){setState(()=>_recordingBlocked=true);return;}
      if(_recordingBlocked)setState(()=>_recordingBlocked=false);
      if(_player!=null)return;
      final player = Player(useExoPlayer: useExo, hardwareDecoding: true);
      _player = player;
      _listen(player);
      setState(() {});
      try {
        if (useExo) await player.setProperty('tunneled-playback', 'no');
        await player.setProperty('hwdec', 'mediacodec,mediacodec-copy');
      } catch (_) {}
      if (_cancelled || !mounted) return;
      if(_recordingBlocked||_visionRecorder.connectionBlockers(c,reserveSoon:true).isNotEmpty){setState(()=>_recordingBlocked=true);await _releasePreview();return;}
      _armDeadline();
      await _openVisionIptvMedia(player, c, useExo, prefs.getBool('vision_iptv_force_hls') ?? false);
      if (!_cancelled && mounted) _resize();
    } catch (_) {
      if (_alive) _sourceFailed();
    } finally {_opening=false;}
  }
  void _resize() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || _cancelled || _player == null || !widget.visible || ModalRoute.of(context)?.isCurrent!=true) return;
      final box = _video.currentContext?.findRenderObject();
      if (box is! RenderBox || !box.hasSize) return;
      final pos = box.localToGlobal(Offset.zero), dpr = MediaQuery.devicePixelRatioOf(context);
      final channel = MethodChannel(_player is PlayerAndroid ? 'com.plezy/exo_player' : 'com.plezy/mpv_player');
      unawaited(channel.invokeMethod<void>('setIptvBounds', {'left':(pos.dx*dpr).round(),'top':(pos.dy*dpr).round(),'width':(box.size.width*dpr).round(),'height':(box.size.height*dpr).round()}).catchError((Object _) {}));
    });
  }
  @override
  void dispose() {
    _cancelled = true;
    if(identical(_active,this))_active=null;
    _delay?.cancel();_connectionTimer?.cancel();_cancelFailover();
    _queue = _queue.then((_) async {
      await _frames?.cancel();
      await _previewErrors?.cancel();await _buffering?.cancel();
      final player = _player;
      _player = null;
      final adopted=_adopted;_adopted=null;
      if(adopted!=null){await adopted.close();}else if (player != null) { try { await player.dispose(); } catch (_) {} }
      _firstFrame.dispose();
    }).catchError((Object _) {});
    super.dispose();
  }
  @override
  Widget build(BuildContext context) {
    _resize();
    return ClipRRect(borderRadius: BorderRadius.circular(12), child: Stack(fit: StackFit.expand, children: [
      if (_ready && !_failed && !_recordingBlocked) CustomPaint(painter: _DiscoverVideoHole(Theme.of(context).scaffoldBackgroundColor)),
      if (_player != null) SizedBox(key: _video, child: Opacity(
        opacity: _ready && !_failed && !_recordingBlocked ? 1.0 : 0.0,
        child: Video(player: _player!,hasFirstFrame:_firstFrame),
      )),
      if (!_ready || _failed) VisionDiscoverPoster(channel: widget.channel),
      if(_recordingBlocked)const ColoredBox(color:Color(0xFF10151D),child:Center(child:Column(mainAxisSize:MainAxisSize.min,children:[Icon(Icons.fiber_manual_record,color:Colors.redAccent,size:24),SizedBox(height:8),Text('Grabación en curso',style:TextStyle(color:Colors.white,fontWeight:FontWeight.bold)),SizedBox(height:4),Text('Vista previa no disponible',style:TextStyle(color:Colors.white70))]))),
    ]));
  }
}
class VisionDiscoverPoster extends StatelessWidget {
  const VisionDiscoverPoster({super.key, required this.channel});
  final VisionDiscoverChannel channel;
  @override
  Widget build(BuildContext context) {
    Widget fallback() => Center(child: channel.logo.startsWith('http')
      ? Padding(padding: const EdgeInsets.all(24), child: Image.network(channel.logo, fit: BoxFit.contain,
          errorBuilder: (_, __, ___) => const Icon(Icons.tv, color: Colors.white70, size: 42)))
      : const Icon(Icons.tv, color: Colors.white70, size: 42));
    return LayoutBuilder(builder: (context, bounds) => Center(child: channel.poster.startsWith('http')
      ? ClipRRect(borderRadius: BorderRadius.circular(12), child: Image.network(channel.poster, height: bounds.maxHeight, fit: BoxFit.contain, errorBuilder: (_, __, ___) => fallback()))
      : fallback()));
  }
}
class _DiscoverVideoHole extends CustomPainter {
  const _DiscoverVideoHole(this.background);
  final Color background;
  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    final rounded = RRect.fromRectAndRadius(rect, const Radius.circular(12));
    canvas.drawRRect(rounded, Paint()..blendMode = BlendMode.clear);
    final outside = Path.combine(PathOperation.difference, Path()..addRect(rect), Path()..addRRect(rounded));
    canvas.drawPath(outside, Paint()..color = background);
  }
  @override
  bool shouldRepaint(covariant _DiscoverVideoHole oldDelegate) => oldDelegate.background != background;
}
Future<void> waitVisionDiscoverPreviewClosed() => _VisionDiscoverPreviewState.settled;

class VisionIptvScreen extends StatefulWidget {
  const VisionIptvScreen({super.key, this.settingsOnly = false, this.onExit, this.discoverChannel, this.pipSelectionOnly = false, this.pipAlreadyActive = false});
  final VisionDiscoverChannel? discoverChannel;
  final VoidCallback? onExit;
  final bool settingsOnly;
  final bool pipSelectionOnly;
  final bool pipAlreadyActive;
  @override
  State<VisionIptvScreen> createState() => _VisionIptvScreenState();
}

class _VisionIptvScreenState extends State<VisionIptvScreen> implements FocusableTab, ManualRefreshable {
  final _entry = FocusNode();
  final _url = TextEditingController();
  List<_Channel> _channels = [];
  String? _error;
  bool _loading = false;
  bool _useExoPlayer = true;
  bool _tunneling = false;
  String _buffer = 'minimum';
  bool _forceHls = false;
  String _epgUrl = '', _epgStatus = '';
  List<Map<String, String>> _lists = [];
  final Map<String, String> _guidePaths = {};
  final _listStatuses = ValueNotifier<Map<String,_ListStatus>>({});
  final Map<String,List<String>> _playlistGroups = {};
  Map<String,Set<String>> _hiddenBySource = {};
  Map<String,Set<String>> _hiddenChannelsBySource = {};
  bool _individuallyHidden(_Channel c) => _hiddenChannelsBySource[c.source]?.contains(c.favoriteId) ?? false;
  bool _hidden(_Channel c) => _individuallyHidden(c) || (_hiddenBySource[c.source]?.contains(c.group) ?? false);
  void _setListStatus(String id, _ListStatus status) {
    if (mounted) _listStatuses.value = {..._listStatuses.value, id: _manualRefreshQueue.contains(id) ? _ListStatus('Pendiente',detail:'Actualización en segundo plano',channels:status.channels,groups:status.groups,vod:status.vod,updated:status.updated ?? _listStatuses.value[id]?.updated) : status};
  }
  List<String> _listGroups(Map<String,String> list) => _playlistGroups[_playlistKey(list)] ?? const <String>[];
  final Map<String, Map<String, String>> _epgCatalogues = {};
  String get _listSignature => jsonEncode([_epgUrl, _lists.where((v) => v['active'] == 'true').toList()]);
  Map<String,String> _associationPrincipals={};
  Map<String,_Channel> _associationCatalog={};
  void _setAssociationPrincipals(Map<String,dynamic> custom){
    _associationPrincipals=_iptvAssociationPrincipals(custom);
  }
  _Channel _epgPrincipal(_Channel c)=>_associationCatalog[_associationPrincipals[c.favoriteId]]??c;
  String _rawEpgId(_Channel c) {final p=_epgPrincipal(c);return _epgOverrides[p.favoriteId]??p.tvgId;}
  String _resolvedEpgId(_Channel c) => _epgKey(_epgPrincipal(c).epgSource, _rawEpgId(c));
  Map<String, List<_Programme>> _guide = {};
  final _guideNotifier = ValueNotifier<Map<String, List<_Programme>>>({});
  Timer? _guideTimer;
  bool _guideLoading = false;
  bool _autoRefreshing = false;
  final Set<String> _manualRefreshQueue = {};
  bool _manualGuideQueued = false;
  bool get _hasManualRefresh => _manualRefreshQueue.isNotEmpty || _manualGuideQueued;
  void _queueManualList(String id) { _manualRefreshQueue.add(id); final previous = _listStatuses.value[id]; _setListStatus(id,_ListStatus('Pendiente',detail:'Actualización en segundo plano',channels:previous?.channels??0,groups:previous?.groups??0,vod:previous?.vod??0,updated:previous?.updated)); }
  void _queueManualGuide() { _manualGuideQueued = true; if (mounted) setState(()=>_epgStatus='Actualización en segundo plano pendiente'); }
  final Map<String,DateTime> _autoAttempts = {};
  final Map<String,DateTime> _epgAttempts = {};
  String _epgUpdatedLabel = 'Sin actualizar';
  String? _loadedPlaylist;
  int _guideGeneration = 0;
  bool _restoring = false;
  bool _restoredGuideRefreshRunning = false;
  SharedPreferences? _settingsPrefs;
  Set<String> _favorites = {};
  List<String> _recent = [];
  Map<String, String> _epgNames = {}, _epgOverrides = {}, _epgLogos = {};
  bool _passthrough = false, _afr = false;
  String get _customKey => 'vision_iptv_custom_multi_v1';
  int _bannerSeconds = 4;


  @override
  void initState() {
    super.initState();
    if (!widget.settingsOnly) {
      _iptvSettingsChanged.addListener(_settingsUpdated);
      _guideTimer = Timer.periodic(const Duration(minutes: 1), (_) {
        if (mounted) setState(() {});
      });
    }
    if (widget.discoverChannel != null) { _openWhenLoaded = true; if(_enteringWithLivePlayer)debugPrint('[VisionIPTV] Direct fullscreen entry with active player'); }
    unawaited(_restore());
  }

  Future<void> _restore() async {
    if (_restoring) return;
    _restoring = true;
    final prefs = await SharedPreferences.getInstance();
    if (!mounted) return;
    _url.text = prefs.getString('vision_iptv_url') ?? '';
    _lists = _iptvLists(prefs);
    _setAssociationPrincipals(_readIptvMap(prefs.getString(_customKey)));
    _hiddenChannelsBySource = {for (final l in _lists) l['id']!: _hiddenChannels(l)};
    setState(() {
      _lastChannel = prefs.getString('vision_iptv_last_fullscreen');
      _resumeChannel = widget.discoverChannel?._channel ?? _Channel.fromResumeJson(prefs.getString('vision_iptv_resume_channel'));
      _quickStart = widget.discoverChannel != null || (prefs.getBool('vision_iptv_quick_start') ?? true);
      _resumeInvalid = false;
      _recent = prefs.getStringList('vision_iptv_recent') ?? [];
      _bannerSeconds = prefs.getInt('vision_iptv_banner_seconds') ?? 4;
      try { _epgOverrides = Map<String, String>.from(jsonDecode(prefs.getString('vision_iptv_epg_overrides') ?? '{}') as Map); } catch (_) { _epgOverrides = {}; }
      _favorites = (prefs.getStringList('vision_iptv_favorites') ?? []).toSet();
      _epgUrl = _defaultEpgUrl(prefs);
      _useExoPlayer = prefs.getBool('vision_iptv_exo') ?? true;
      _tunneling = prefs.getBool('vision_iptv_tunneling') ?? false;
      _buffer = prefs.getString('vision_iptv_buffer') ?? 'minimum';
      _forceHls = prefs.getBool('vision_iptv_force_hls') ?? false;
      _passthrough = prefs.getBool('vision_iptv_passthrough') ?? false;
      _afr = prefs.getBool('vision_iptv_afr') ?? false;
    });
    final resume = _resumeChannel;
    if (resume != null && (_individuallyHidden(resume) || !_lists.any((l) => l['id'] == resume.source && l['active'] == 'true'))) {
      await _clearResume(prefs);
    } else if (resume != null) {
      final list = _lists.where((l) => l['id'] == resume.source).firstOrNull;
      final individual = list?['epg'] ?? '';
      final effective = individual.isNotEmpty ? individual : _epgUrl;
      if (effective.isNotEmpty && effective != resume.epgSource) _resumeChannel = resume.withSource(resume.source, resume.sourceName, effective);
    }
    if(!widget.settingsOnly){
      // Warm start only touches files whose guide was already in RAM.
      await _restoreWarmGuide();
      if(!mounted)return;
    }
    _restoring = false;
    if (widget.pipSelectionOnly) {
      await _ensureCatalog();
      if (!mounted) return;
      await _pickPlexPipChannel();
      return;
    }
    if (widget.settingsOnly) { if (mounted) setState(() => _settingsPrefs = prefs); return; }
    if (!widget.settingsOnly && _openWhenLoaded && !_guideOpen) { _scheduleEntry(); return; }
    if (!widget.settingsOnly) {
      if (_quickStart && _resumeChannel != null && _channels.isEmpty && !_guideOpen) {
        if (_openWhenLoaded) unawaited(_openUnifiedGuide());
      } else if (_loadedPlaylist != _listSignature || _channels.isEmpty) { await _ensureCatalog(); }
      else { await _loadGuide(cacheOnly:true); }
      unawaited(_refreshRestoredGuideIfPending());
    }
  }

  /// A unified restore is applied before IPTV providers exist. Consume its
  /// one-shot refresh only after the restored playlist has produced channels.
  /// _loadGuide stages downloads/indexes in temporary files, so failed updates
  /// leave the last known-good SQLite guide untouched.
  Future<void> _refreshRestoredGuideIfPending() async {
    if (!mounted || widget.settingsOnly || _restoredGuideRefreshRunning || _channels.isEmpty ||
        !_lists.any((list) => list['active'] == 'true')) return;
    final prefs = await SharedPreferences.getInstance();
    if (prefs.getBool('vision_restore_epg_refresh_pending') != true) return;
    if (!_channels.any((channel) => _epgPrincipal(channel).epgSource.isNotEmpty)) return;
    _restoredGuideRefreshRunning = true;
    try {
      while (mounted && (_loading || _guideLoading || _autoRefreshing)) {
        await Future<void>.delayed(const Duration(milliseconds:200));
      }
      if (!mounted || _channels.isEmpty || _loadedPlaylist != _listSignature ||
          prefs.getBool('vision_restore_epg_refresh_pending') != true) return;
      await _loadGuide(force:true);
      if (mounted) await prefs.remove('vision_restore_epg_refresh_pending');
    } catch (error) {
      debugPrint('[VisionIPTV] restored EPG refresh failed: ${error.runtimeType}');
    } finally {
      _restoredGuideRefreshRunning = false;
    }
  }

  void _settingsUpdated() => unawaited(_restore());

  Future<void> _bulkFavorites(Set<String> scope,Set<String> selected) async {
    if(!mounted)return;
    setState((){_favorites.removeWhere((id)=>scope.contains(id)&&!selected.contains(id));_favorites.addAll(selected);});
    final prefs=await SharedPreferences.getInstance();
    await prefs.setStringList('vision_iptv_favorites',_favorites.toList());
    visionDiscoverIptvChanged.value++;
  }
  Future<void> _toggleFavorite(_Channel channel) async {
    setState(() {
      if (!_favorites.remove(channel.favoriteId)) _favorites.add(channel.favoriteId);
    });
    final prefs = await SharedPreferences.getInstance();
    await prefs.setStringList('vision_iptv_favorites', _favorites.toList()); visionDiscoverIptvChanged.value++;
  }

  String? _lastChannel;
  _Channel? _resumeChannel;
  bool _quickStart = true;
  bool _resumeInvalid = false;
  Future<void>? _catalogTask;
  Future<void> _ensureCatalog() {
    if (_catalogTask != null) return _catalogTask!;
    if (_loadedPlaylist == _listSignature && _channels.isNotEmpty) return Future<void>.value();
    final task = _load(reuse:true);
    _catalogTask = task;
    return task.whenComplete(() { if (identical(_catalogTask,task)) _catalogTask = null; });
  }
  Future<void> _pickPlexPipChannel() async {
    final prefs = await SharedPreferences.getInstance();
    if (!mounted) return;
    final custom = _readIptvMap(prefs.getString(_customKey));
    final ordered = _orderedChannels(custom);
    final visible = ordered.where((c) => !_individuallyHidden(c) && (!_hidden(c) || _favorites.contains(c.favoriteId))).toList();
    if (visible.isEmpty) {
      await showDialog<void>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('Canales IPTV no disponibles'),
          content: const Text('No hay canales visibles en las listas IPTV activas. Revisa los ajustes de IPTV.'),
          actions: [TextButton(autofocus: true, onPressed: () => Navigator.pop(ctx), child: const Text('Cerrar'))],
        ),
      );
      if (mounted) Navigator.of(context).pop();
      return;
    }

    final byFavorite = <String, _Channel>{for (final c in visible) c.favoriteId: c};
    final groups = <String, List<_Channel>>{};
    final favorites = <_Channel>[
      for (final id in _favorites)
        if (byFavorite[id] != null) byFavorite[id]!,
    ];
    if (favorites.isNotEmpty) groups['Favoritos'] = favorites;
    final recent = <_Channel>[
      for (final id in _recent)
        if (byFavorite[id] != null) byFavorite[id]!,
    ];
    if (recent.isNotEmpty) groups['Últimos canales'] = recent;
    for (final c in visible) {
      final source = c.sourceName.isNotEmpty ? c.sourceName : c.source;
      final key = '$source / ${c.group}';
      groups.putIfAbsent(key, () => <_Channel>[]).add(c);
    }
    final names = groups.keys.toList();

    while (mounted) {
      final choice = await showDialog<int>(
        context: context,
        builder: (_) => _VisionReminderMenu(
          title: 'Seleccionar grupo PiP',
          rows: [
            if (widget.pipAlreadyActive) (-3, 'Cerrar PiP', 'Cerrar la ventana secundaria', Icons.close),
            (-2, 'Buscar canal', 'Todas las listas', Icons.search),
            for (var i = 0; i < names.length; i++) (i, names[i], '${groups[names[i]]!.length} canales', Icons.folder),
          ],
        ),
      );
      if (!mounted) return;
      if (choice == null) {
        Navigator.of(context).pop();
        return;
      }
      if (choice == -3) {
        Navigator.of(context).pop<Map<String, dynamic>>({'action': 'close'});
        return;
      }

      List<_Channel> rows;
      if (choice == -2) {
        final controller = TextEditingController();
        final query = await showDialog<String>(
          context: context,
          builder: (ctx) => AlertDialog(
            title: const Text('Buscar canal PiP'),
            content: TextField(
              controller: controller,
              autofocus: true,
              onSubmitted: (value) => Navigator.pop(ctx, value),
            ),
            actions: [
              TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancelar')),
              FilledButton(onPressed: () => Navigator.pop(ctx, controller.text), child: const Text('Buscar')),
            ],
          ),
        );
        controller.dispose();
        if (!mounted) return;
        if (query == null || query.trim().isEmpty) continue;
        final normalized = query.trim().toLowerCase();
        rows = visible.where((c) => c.name.toLowerCase().contains(normalized)).toList();
      } else {
        if (choice < 0 || choice >= names.length) continue;
        rows = groups[names[choice]]!;
      }
      if (rows.isEmpty) continue;

      final selectedIndex = await showDialog<int>(
        context: context,
        builder: (_) => _VisionReminderMenu(
          title: 'Seleccionar canal PiP',
          rows: [
            for (var i = 0; i < rows.length; i++)
              (i, rows[i].name, '${rows[i].sourceName} / ${rows[i].group}', Icons.tv),
          ],
        ),
      );
      if (!mounted) return;
      if (selectedIndex == null || selectedIndex < 0 || selectedIndex >= rows.length) continue;

      final channel = rows[selectedIndex];
      await _visionRecorder.refreshConnections();
      if (!mounted) return;
      final provider = _visionRecorder.provider(channel.url);
      final usedConnections = <String>{channel.url};
      for (final job in _visionRecorder.jobs.values) {
        final jobUrl = job['url'];
        final state = job['state'];
        if (jobUrl is String &&
            _visionRecorder.provider(jobUrl) == provider &&
            (state == 'recording' ||
                state == 'stopping' ||
                (state == 'scheduled' &&
                    (job['start'] as num? ?? 0) <= DateTime.now().millisecondsSinceEpoch + 15000))) {
          usedConnections.add(jobUrl);
        }
      }
      if (usedConnections.length > _visionRecorder.channelLimit(channel)) {
        await showDialog<void>(
          context: context,
          builder: (ctx) => AlertDialog(
            title: const Text('Conexiones insuficientes para PiP'),
            content: const Text('Las grabaciones y las conexiones existentes tienen prioridad.'),
            actions: [TextButton(autofocus: true, onPressed: () => Navigator.pop(ctx), child: const Text('OK'))],
          ),
        );
        if (!mounted) return;
        continue;
      }
      String? license;
      String? licenseUrl;
      if (['clearkey', 'org.w3.clearkey'].contains(channel.drmType)) {
        (license, licenseUrl) = _visionClearKeyLicense(channel.drmLicense);
      }
      final dash = Uri.parse(channel.url).path.toLowerCase().endsWith('.mpd') ||
          ['dash', 'mpd'].contains(channel.manifestType);
      final url = _visionSplitEligible(channel, true, false) ? await _visionSplitUrl(channel.url) : channel.url;
      if (!mounted) return;

      // Keep the selected group as the PiP zap list. Prepare only channels
      // whose provider still has an available connection; the current PiP
      // stream is replaced, not added as a second connection.
      final zapChannels = <Map<String, dynamic>>[];
      for (final candidate in rows) {
        final candidateProvider = _visionRecorder.provider(candidate.url);
        final candidateConnections = <String>{candidate.url};
        for (final job in _visionRecorder.jobs.values) {
          final jobUrl = job['url'];
          final state = job['state'];
          if (jobUrl is String &&
              _visionRecorder.provider(jobUrl) == candidateProvider &&
              (state == 'recording' ||
                  state == 'stopping' ||
                  (state == 'scheduled' &&
                      (job['start'] as num? ?? 0) <= DateTime.now().millisecondsSinceEpoch + 15000))) {
            candidateConnections.add(jobUrl);
          }
        }
        if (candidateConnections.length > _visionRecorder.channelLimit(candidate)) continue;
        try {
          String? candidateLicense;
          String? candidateLicenseUrl;
          if (['clearkey', 'org.w3.clearkey'].contains(candidate.drmType)) {
            (candidateLicense, candidateLicenseUrl) = _visionClearKeyLicense(candidate.drmLicense);
          }
          final candidateDash = Uri.parse(candidate.url).path.toLowerCase().endsWith('.mpd') ||
              ['dash', 'mpd'].contains(candidate.manifestType);
          zapChannels.add({
            'favoriteId': candidate.favoriteId,
            'name': candidate.name,
            'url': candidate.url,
            'split': _visionSplitEligible(candidate, true, false),
            'dash': candidateDash,
            'license': candidateLicense,
            'licenseUrl': candidateLicenseUrl,
          });
        } catch (_) {
          // A malformed DRM entry is skipped rather than breaking PiP playback.
        }
      }
      final zapIndex = zapChannels.indexWhere((item) => item['favoriteId'] == channel.favoriteId);
      Navigator.of(context).pop<Map<String, dynamic>>({
        'action': 'open',
        'name': channel.name,
        'url': url,
        'dash': dash,
        'license': license,
        'licenseUrl': licenseUrl,
        'zapChannels': zapChannels,
        'zapIndex': zapIndex,
      });
      return;
    }
  }

  Future<void> _clearResume(SharedPreferences prefs) async {
    _lastChannel = null; _resumeChannel = null; _resumeInvalid = true;
    await prefs.remove('vision_iptv_resume_channel');
    await prefs.remove('vision_iptv_last_fullscreen');
  }
  bool _activeChannelSource(SharedPreferences prefs, _Channel c) =>
      _iptvLists(prefs).any((l) => l['id'] == c.source && l['active'] == 'true');
  Future<void> _rememberChannel(_Channel c) async {
    final prefs = await SharedPreferences.getInstance();
    if (!_activeChannelSource(prefs, c) || _individuallyHidden(c)) return;
    if (_resumeInvalid && c.favoriteId == _resumeChannel?.favoriteId) return;
    _resumeInvalid = false;
    _lastChannel = c.favoriteId;
    _resumeChannel = c;
    await prefs.setString('vision_iptv_last_fullscreen',c.favoriteId);
    await prefs.setString('vision_iptv_resume_channel',jsonEncode(c.toResumeJson()));
  }
  Future<List<_Channel>> _prepareResumeCatalog(_Channel playing, Map<String,dynamic> custom) async {
    await _ensureCatalog();
    if (!mounted) return [];
    unawaited(_refreshRestoredGuideIfPending());
    if (!_guideLoading && _guidePaths.isEmpty) unawaited(_loadGuide(cacheOnly:true));
    final ordered = _orderedChannels(custom);
    final active = _lists.any((l) => l['id'] == playing.source && l['active'] == 'true');
    final match = ordered.indexWhere((c) => c.favoriteId == playing.favoriteId && (!_individuallyHidden(c) && (!_hidden(c) || _favorites.contains(c.favoriteId))));
    if (!active || (_loadedPlaylist == _listSignature && _error == null && match < 0)) {
      _resumeInvalid = true;
      if (_resumeChannel?.favoriteId == playing.favoriteId) {
        final prefs = await SharedPreferences.getInstance();
        await prefs.remove('vision_iptv_resume_channel');
        await prefs.remove('vision_iptv_last_fullscreen');
        _lastChannel = null;
      }
    }
    return ordered;
  }
  bool _guideOpen = false;
  Future<void> _openInitialSettings() async {
    if (!mounted || _guideOpen) return;
    _guideOpen=true; _openWhenLoaded=false;
    try { await Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const VisionIptvScreen(settingsOnly:true))); }
    finally { _guideOpen=false; }
    if (!mounted) return;
    final prefs=await SharedPreferences.getInstance();
    if (!mounted) return;
    final active=_iptvLists(prefs).any((l)=>l['active']=='true');
    _openWhenLoaded=active;
    await _restore();
    if(!mounted)return;
    if(active){_scheduleEntry();}else{widget.onExit?.call();}
  }
  bool _openWhenLoaded = false;
  late final bool _enteringWithLivePlayer=widget.discoverChannel!=null&&_fullscreenHandoff?.id==widget.discoverChannel!.id;
  void _scheduleEntry() { WidgetsBinding.instance.addPostFrameCallback((_) { if (mounted && _openWhenLoaded && !_guideOpen) unawaited(_openUnifiedGuide()); }); WidgetsBinding.instance.ensureVisualUpdate(); }
  Future<void> _openUnifiedGuide() async {
    if (!mounted || _guideOpen) return;
    if (_restoring) { _openWhenLoaded = true; return; }
    if (_lists.isEmpty) { await _openInitialSettings(); return; }
    if (_channels.isEmpty && !(_quickStart && _resumeChannel != null)) { _openWhenLoaded = true; await _ensureCatalog(); if (!mounted || _guideOpen || !_openWhenLoaded) return; if (_channels.isEmpty) { setState(()=>_openWhenLoaded=false); _entry.requestFocus(); return; } }
    unawaited(_refreshRestoredGuideIfPending());
    _guideOpen = true;
    _openWhenLoaded = false;
    try {
      final prefs = await SharedPreferences.getInstance();
      final custom = _readIptvMap(prefs.getString(_customKey));
      final resume = _quickStart ? _resumeChannel : null;
      final fast = resume != null;
      final ordered = resume != null ? <_Channel>[resume] : _orderedChannels(custom);
      if (!mounted || ordered.isEmpty) return;
      final first = ordered.indexWhere((c) => !_individuallyHidden(c) && (!_hidden(c) || _favorites.contains(c.favoriteId)));
      if (first < 0) { setState(() { _error = 'No hay canales visibles. Revisa los ajustes IPTV.'; }); return; }
      final index = fast ? 0 : ordered.indexWhere((c) => c.favoriteId == _lastChannel && (!_individuallyHidden(c) && (!_hidden(c) || _favorites.contains(c.favoriteId))));
      await Navigator.of(context).push(PageRouteBuilder<void>(
        pageBuilder: (_,__,___) => _configuredPlayer(prefs, custom, ordered, index, first, resume: resume),transitionDuration:Duration.zero,reverseTransitionDuration:Duration.zero));
    } finally {
      _guideOpen = false;
      if (mounted) unawaited(_restore());
      if (mounted) { if (widget.onExit != null && _lists.any((l) => l['active'] == 'true')) { widget.onExit!(); } else { _entry.requestFocus(); } }
    }
  }

  Widget _configuredPlayer(SharedPreferences prefs, Map<String,dynamic> custom, List<_Channel> ordered, int index, int first, {_Channel? resume, bool settingsOnly = false}) =>
      ValueListenableBuilder<_VisionPalette>(valueListenable:_visionPalette,builder:(context,p,child)=>Theme(data:_iptvTheme(Theme.of(context),p),child:child!),child:_IptvPlayer(settingsOnly: settingsOnly, fromDiscover:widget.discoverChannel!=null, startFullscreen: !settingsOnly && _quickStart && index >= 0, quickStart: _quickStart, showLoadingIndicator: prefs.getBool('vision_iptv_show_loading_indicator') ?? false, showGuidePreview: prefs.getBool('vision_iptv_guide_preview') ?? true, bannerOpacity: prefs.getInt('vision_iptv_banner_opacity') ?? 93, showBannerPoster: prefs.getBool('vision_iptv_banner_poster') ?? true, showBannerTechnical: prefs.getBool('vision_iptv_banner_technical') ?? false, showRecent: prefs.getBool('vision_iptv_show_recent') ?? true, recentLimit: prefs.getInt('vision_iptv_recent_limit') ?? 30, showAllGroups: prefs.getBool('vision_iptv_show_all_groups') ?? true, onAutomaticRefresh:_automaticRefresh, hasManualRefresh:()=>_hasManualRefresh, queueManualList:_queueManualList, queueManualGuide:_queueManualGuide, epgUpdatedLabel:()=>_epgUpdatedLabel, prepareCatalog: !settingsOnly && resume != null ? () => _prepareResumeCatalog(resume,custom) : null, channel: settingsOnly || ordered.isEmpty ? null : index >= 0 ? ordered[index] : ordered[first < 0 ? 0 : first], channels: ordered,
          guide: _guide, guideSource: _guideNotifier, allChannels: ordered,
          favoriteOrder: () => _favorites.toList(), onFavoriteOrder: _reorderFavorites, onBulkFavorites: _bulkFavorites, onReloadLists: _reloadListsInPlayer,
          listStatuses: _listStatuses, listGroups: _listGroups, isHidden: _hidden, isIndividuallyHidden: _individuallyHidden, listError: () => _error,
          custom: custom, customKey: _customKey, epgLogos: () => _epgLogos, logoSource: prefs.getString('vision_iptv_logo_source') ?? 'epg', useEpgNames: prefs.getBool('vision_iptv_use_epg_names') ?? false, passthrough: _passthrough, afr: _afr,
          onFavorite: _toggleFavorite, isFavorite: (c) => _favorites.contains(c.favoriteId), onFullscreen: _rememberChannel,
          recent: () => List.unmodifiable(_recent), onTuned: (c) async { await _rememberChannel(c); final prefs = await SharedPreferences.getInstance(); if (!_activeChannelSource(prefs, c)) return; _recent = [c.favoriteId, ..._recent.where((id) => id != c.favoriteId)].take(50).toList(); await prefs.setStringList('vision_iptv_recent', _recent); visionDiscoverIptvChanged.value++; },
          onRefreshGuide: _refreshGuideNow, guideStatus: () => _epgStatus, onGuidePage: _requestGuidePage, onProgrammeSearch:_searchProgrammes,
          bannerSeconds: _bannerSeconds, epgNames: (c) => _epgCatalogues[_epgPrincipal(c).epgSource] ?? {}, rawEpgId: _rawEpgId, epgId: _resolvedEpgId,
          onAssociationsChanged: () async {_setAssociationPrincipals(custom);await _requestGuidePage(_requestedGuideChannels);},
          epgPrincipal: _epgPrincipal,
          onBulkAssignEpg: _bulkAssignEpg,
          onAssignEpg: (c, id) async { c=_epgPrincipal(c); if (id == null) { _epgOverrides.remove(c.favoriteId); } else { _epgOverrides[c.favoriteId] = id; } final prefs = await SharedPreferences.getInstance(); await prefs.setString('vision_iptv_epg_overrides', jsonEncode(_epgOverrides)); await _requestGuidePage(_requestedGuideChannels); visionDiscoverIptvChanged.value++; },
          useExoPlayer: _useExoPlayer, tunneling: _tunneling, buffer: _buffer, forceHls: _forceHls ));

  Future<int> _bulkAssignEpg(Map<_Channel,String> assignments) async {
    final updated=Map<String,String>.of(_epgOverrides);
    var count=0;
    for(final entry in assignments.entries){
      final c=_epgPrincipal(entry.key);
      final names=_epgCatalogues[c.epgSource];
      if(names==null||!names.containsKey(entry.value))continue;
      final current=updated[c.favoriteId]??c.tvgId;
      if(names.containsKey(current))continue;
      updated[c.favoriteId]=entry.value;
      count++;
    }
    if(count==0)return 0;
    final prefs=await SharedPreferences.getInstance();
    if(!await prefs.setString('vision_iptv_epg_overrides',jsonEncode(updated))){
      throw StateError('No se pudieron guardar las asignaciones EPG');
    }
    _epgOverrides=updated;
    await _requestGuidePage(_requestedGuideChannels);
    visionDiscoverIptvChanged.value++;
    return count;
  }

  List<_Channel> _orderedChannels(Map<String,dynamic> custom) {
      final ordered = List<_Channel>.of(_channels);
      final order = (custom['order'] as List?)?.whereType<String>().toList() ?? <String>[];
      if (order.isEmpty) return ordered;
      final rank = {for (var i = 0; i < order.length; i++) order[i]: i};
      final original = {for (var i = 0; i < ordered.length; i++) ordered[i]: i};
      ordered.sort((a,b) => (rank[a.favoriteId] ?? order.length + original[a]!).compareTo(rank[b.favoriteId] ?? order.length + original[b]!));
      return ordered;
  }

  Future<void> _reorderFavorites(List<String> visibleOrder) async {
    final visible=visibleOrder.toSet();
    var pos=0;
    _favorites = [for (final id in _favorites) if (visible.contains(id)) visibleOrder[pos++] else id].toSet();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setStringList('vision_iptv_favorites', _favorites.toList()); visionDiscoverIptvChanged.value++;
  }

  Future<List<_Channel>?> _reloadListsInPlayer(Set<String> refreshIds) async {
    if (!mounted) return null;
    final prefs = await SharedPreferences.getInstance();
    final configured = _iptvLists(prefs);
    if (!configured.any((l) => l['active'] == 'true')) {
      _lists = configured;
      _url.text = prefs.getString('vision_iptv_url') ?? '';
      await _clearResume(prefs);
      await prefs.remove('vision_iptv_recent');
      if (!mounted) return null;
      setState(() { _channels = []; _recent = []; _guide = {}; _error = 'Activa una lista IPTV en Ajustes.'; });
      _loadedPlaylist = _listSignature; _hiddenBySource = {}; _guidePaths.clear(); _guideGeneration++;
      _guideNotifier.value = {};
      _manualRefreshQueue.clear(); _manualGuideQueued = false;
      visionDiscoverIptvChanged.value++;
      return <_Channel>[];
    }
    if (refreshIds.isNotEmpty) {
      while (mounted && (_loading || _autoRefreshing || _guideLoading)) { await Future<void>.delayed(const Duration(milliseconds:200)); }
      if (!mounted) return null;
      _manualRefreshQueue.removeAll(refreshIds);
    } else if (_loading || _autoRefreshing) return null;
    _url.text = prefs.getString('vision_iptv_url') ?? '';
    _lists = _iptvLists(prefs);
    final previousEpg = _epgUrl;
    _epgUrl = _defaultEpgUrl(prefs);
    if (_loadedPlaylist != _listSignature || refreshIds.isNotEmpty) await _load(reuse: true, refreshIds: refreshIds, background: refreshIds.isNotEmpty && _loadedPlaylist == _listSignature);
    if (previousEpg != _epgUrl) { _manualGuideQueued = true; visionDiscoverIptvChanged.value++; }
    if (!mounted || _loadedPlaylist != _listSignature) return null;
    return _orderedChannels(_readIptvMap(prefs.getString(_customKey)));
  }

  Future<List<_Channel>?> _automaticRefresh(bool entering, bool periodic, bool Function() quiet) async {
    if (!mounted || !_guideOpen || _autoRefreshing || _loading || _guideLoading || !quiet()) return null;
    _autoRefreshing = true;
    try {
      final prefs = await SharedPreferences.getInstance();
      final currentLists = _iptvLists(prefs);
      if (jsonEncode(currentLists.where((v)=>v['active']=='true').toList()) != jsonEncode(_lists.where((v)=>v['active']=='true').toList())) return null;
      // The restore-triggered refresh takes precedence over normal entry or
      // periodic refresh. If another refresh already owns the guide, let its
      // owner consume the pending marker instead of issuing a duplicate fetch.
      if (prefs.getBool('vision_restore_epg_refresh_pending') == true) {
        if (!_loading && !_guideLoading && _channels.any((c) => _epgPrincipal(c).epgSource.isNotEmpty)) {
          await _loadGuide(force:true);
          if (mounted) await prefs.remove('vision_restore_epg_refresh_pending');
        }
        return null;
      }
      _manualRefreshQueue.removeWhere((id)=>!_lists.any((l)=>l['id']==id && l['active']=='true'));
      if (!quiet() || !mounted || !_guideOpen || _loading || _guideLoading) return null;
      if (_manualRefreshQueue.isNotEmpty) {
        final id = _manualRefreshQueue.first;
        _manualRefreshQueue.remove(id);
        _autoAttempts[id] = DateTime.now();
        await _load(reuse:true,refreshIds:{id},background:true);
        // Reading another cached list must not erase its queued status.
        for (final queued in _manualRefreshQueue.toList()) { _queueManualList(queued); }
        if (!mounted || _loadedPlaylist != _listSignature) return null;
        return _orderedChannels(_readIptvMap(prefs.getString(_customKey)));
      }
      if (_manualGuideQueued) {
        _manualGuideQueued = false;
        await _loadGuide(force:true);
        return null;
      }
      final epgHours = _refreshHours(prefs,true);
      final listOnEntry = prefs.getBool('vision_iptv_list_refresh_entry') ?? true;
      final epgOnEntry = prefs.getBool('vision_iptv_epg_refresh_entry') ?? true;
      final now = DateTime.now();
      if (periodic || (entering && listOnEntry)) {
        final dir = await getApplicationSupportDirectory();
        for (final list in _lists.where((v)=>v['active']=='true')) {
          final listHours = _listInterval(prefs,list);
          if (listHours == 0) continue;
          final id = list['id']!;
          final last = _autoAttempts[id];
          if (last != null && now.difference(last)<const Duration(minutes:15)) continue;
          final disk = File('${dir.path}/vision_playlist_${_playlistKey(list)}.sqlite');
          if (await disk.exists() && now.difference(await disk.lastModified())<Duration(hours:listHours)) continue;
          if (!mounted || !_guideOpen || !quiet() || _loading || _guideLoading) return null;
          _autoAttempts[id] = now;
          await _load(reuse:true,refreshIds:{id},background:true);
          if (!mounted || _loadedPlaylist != _listSignature) return null;
          return _orderedChannels(_readIptvMap(prefs.getString(_customKey)));
        }
      }
      if (!quiet() || !mounted || !_guideOpen) return null;
      // Always fetch missing EPG data on initial use; cached sources obey independent refresh settings.
      if (epgHours > 0 && (periodic || (entering && epgOnEntry))) {
        await _loadGuide(automatic:true);
      } else if (entering && _channels.any((c)=>c.epgSource.isNotEmpty && !_guidePaths.containsKey(c.epgSource))) {
        await _loadGuide();
      }
      return null;
    } catch (_) { return null; }
    finally { _autoRefreshing = false; }
  }

  Future<void> _configureEpg() async {
    final controller = TextEditingController(text: _epgUrl);
    final value = await showDialog<String>(context: context, builder: (ctx) => AlertDialog(
      title: const Text('URL EPG (XMLTV)'),
      content: TextField(controller: controller, autofocus: true, keyboardType: TextInputType.url,
        decoration: const InputDecoration(hintText: 'Vacío: detección automática'), onSubmitted: (v) => Navigator.pop(ctx, v)),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancelar')),
        FilledButton(onPressed: () => Navigator.pop(ctx, controller.text), child: const Text('Guardar')),
      ],
    ));
    controller.dispose();
    if (!mounted || value == null) return;
    final prefs = await SharedPreferences.getInstance();
    if (!mounted) return;
    setState(() => _epgUrl = value.trim());
    await prefs.setString('vision_iptv_default_epg', _epgUrl);
    if (!widget.settingsOnly && mounted) { await _ensureCatalog(); if (mounted) await _loadGuide(force: true); }
    visionDiscoverIptvChanged.value++;
  }

  List<_Channel> _requestedGuideChannels = [];
  bool _readingGuidePage = false, _guidePagePending = false;
  int _guidePageVersion = 0;
  Future<List<_IptvSearchHit>> _searchProgrammes(String query) async {
    final byKey=<String,_Channel>{};
    for(final c in _channels){if(!_individuallyHidden(c)&&(!_hidden(c)||_favorites.contains(c.favoriteId)))byKey.putIfAbsent(_resolvedEpgId(c),()=>c);}
    final hits=<_IptvSearchHit>[];
    for(final entry in _guidePaths.entries.toList()){
      try{
        final found=await compute(_searchIptvGuide,(entry.value,query));
        for(final hit in found){final c=byKey[_epgKey(entry.key,hit.$1)];if(c!=null)hits.add(_IptvSearchHit(c,hit.$2));}
      }catch(_){}
    }
    hits.sort((a,b)=>a.programme!.start.compareTo(b.programme!.start));
    return hits.take(300).toList();
  }
  Future<void> _restoreWarmGuide()async{
    if(_visionGuideRam.isEmpty||!mounted)return;
    final sources=<String>{for(final c in _channels)c.epgSource,if(_resumeChannel!=null)_resumeChannel!.epgSource,
      for(final l in _lists.where((v)=>v['active']=='true')) (l['epg']??'').isNotEmpty?l['epg']!:_epgUrl}..remove('');
    if(_associationCatalog.isEmpty&&_visionGuidePrincipalSignature==_listSignature){
      _associationCatalog={..._visionGuidePrincipalRam};
    }
    if(widget.discoverChannel!=null){
      for(final c in widget.discoverChannel!.sources){_associationCatalog.putIfAbsent(c.favoriteId,()=>c);}
    }
    final programmes=<String,List<_Programme>>{},logos=<String,String>{};
    final catalogues=<String,Map<String,String>>{};
    final generation=_guideGeneration;
    for(final source in sources){
      final cached=_visionGuideRam[source];
      if(cached==null)continue;
      final ram=await _guideRamSource(source,cached.path);
      if(!mounted||generation!=_guideGeneration)return;
      if(ram==null||!identical(ram,cached))continue;
      _guidePaths[source]=ram.path;
      if(ram.catalogue!=null){
        catalogues[source]=ram.catalogue!.names;
        for(final e in ram.catalogue!.logos.entries){logos[_epgKey(source,e.key)]=e.value;}
      }
      for(final e in ram.pages.entries){programmes[_epgKey(source,e.key)]=e.value;}
    }
    if(!mounted||generation!=_guideGeneration)return;
    if(catalogues.isNotEmpty){_epgCatalogues.addAll(catalogues);_epgLogos={..._epgLogos,...logos};}
    if(programmes.isNotEmpty&&_guide.isEmpty){_guide=programmes;_guideNotifier.value=programmes;}
  }

  Future<void> _requestGuidePage(List<_Channel> channels) async {
    _requestedGuideChannels = channels.take(32).toList();
    if(_visionGuidePrincipalSignature!=_listSignature){_visionGuidePrincipalRam.clear();_visionGuidePrincipalSignature=_listSignature;}
    for(final c in _requestedGuideChannels){
      final p=_epgPrincipal(c);
      if(_associationPrincipals[c.favoriteId]==p.favoriteId){
        _visionGuidePrincipalRam.remove(p.favoriteId);_visionGuidePrincipalRam[p.favoriteId]=p;
      }
    }
    while(_visionGuidePrincipalRam.length>96){_visionGuidePrincipalRam.remove(_visionGuidePrincipalRam.keys.first);}
    _guidePageVersion++;
    _guidePagePending = true;
    if (_readingGuidePage) return;
    _readingGuidePage = true;
    try {
      while (mounted && _guidePagePending) {
        _guidePagePending = false;
        final generation = _guideGeneration, version = _guidePageVersion;
        final bySource = <String,Set<String>>{};
        for (final c in _requestedGuideChannels) {
          final principal=_epgPrincipal(c);
          if (principal.epgSource.isNotEmpty) (bySource[principal.epgSource] ??= {}).add(_rawEpgId(c));
        }
        final programmes = <String,List<_Programme>>{};
        // Publish hits before disk I/O, then fetch only the missing XMLTV ids.
        for(final entry in bySource.entries){
          final ram=_visionGuideRam[entry.key];
          if(ram==null||ram.path!=_guidePaths[entry.key])continue;
          for(final id in entry.value){
            final page=ram.pages[id];
            if(page!=null){programmes[_epgKey(entry.key,id)]=page;_touchGuideRam(entry.key,id);}
          }
        }
        if(programmes.isNotEmpty&&mounted&&generation==_guideGeneration&&version==_guidePageVersion){
          _guide=programmes;_guideNotifier.value=Map.of(programmes);
        }
        for (final entry in bySource.entries) {
          final path = _guidePaths[entry.key];
          if (path == null) continue;
          try {
            final ram=await _guideRamSource(entry.key,path);
            if(!mounted||generation!=_guideGeneration||version!=_guidePageVersion)break;
            if(ram==null){for(final id in entry.value){programmes.remove(_epgKey(entry.key,id));}continue;}
            final missing=<String>[];
            for(final id in entry.value){
              final key=_epgKey(entry.key,id),page=ram.pages[id];
              if(page==null){programmes.remove(key);missing.add(id);}
              else{programmes[key]=page;_touchGuideRam(entry.key,id);}
            }
            if(missing.isNotEmpty){
              final data=await compute(_readIndexedGuide,(path,missing,false));
              if(identical(_visionGuideRam[entry.key],ram)){
                _storeGuideRam(entry.key,ram,data.programmes);
                for(final p in data.programmes.entries)programmes[_epgKey(entry.key,p.key)]=p.value;
              }
            }
          } catch (_) {}
          if (!mounted || generation != _guideGeneration || version != _guidePageVersion) break;
        }
        if (!mounted) return;
        if (generation == _guideGeneration && version == _guidePageVersion) {
          _guide = programmes;
          _guideNotifier.value = programmes;
        }
      }
    } finally { _readingGuidePage = false; }
  }

  Future<void> _reloadIndexedGuide() async {
    if (!mounted) return;
    final generation = ++_guideGeneration;
    final logos = <String,String>{};
    final catalogues = <String,Map<String,String>>{};
    for (final entry in _guidePaths.entries.toList()) {
      try {
        final ram=await _guideRamSource(entry.key,entry.value);
        if(ram==null)continue;
        final data=await _guideRamCatalogue(entry.key,ram);
        if (!mounted || generation != _guideGeneration) return;
        catalogues[entry.key] = data.names;
        for (final l in data.logos.entries) logos[_epgKey(entry.key,l.key)] = l.value;
      } catch (_) {}
    }
    if (!mounted || generation != _guideGeneration) return;
    _epgLogos = logos; _epgCatalogues..clear()..addAll(catalogues);
    await _requestGuidePage(_requestedGuideChannels);
  }

  Future<void> _refreshGuideNow() async {
    while (mounted && (_guideLoading || _loading || _autoRefreshing)) { await Future<void>.delayed(const Duration(milliseconds:200)); }
    if (!mounted) return;
    _manualGuideQueued=false;
    await _loadGuide(force:true);
  }

  Future<void> _loadGuide({bool force = false, bool automatic = false, bool cacheOnly = false}) async {
    if (_guideLoading || !mounted) return;
    final sources = _channels.where((c) => !_hidden(c) || _favorites.contains(c.favoriteId)).map((c) => _epgPrincipal(c).epgSource).where((u) => u.isNotEmpty).toSet();
    if (sources.isEmpty) return;
    _guideLoading = true;
    final signature = _loadedPlaylist;
    bool failed = false, changed = false;
    try {
      final dir = await getApplicationCacheDirectory();
      final prefs = await SharedPreferences.getInstance();
      for (final url in sources) {
        final cache = File('${dir.path}/vision_epg_${_sourceId(url)}.sqlite');
        if (await cache.exists()) _guidePaths[url] = cache.path;
      }
      if (!automatic && mounted && signature == _loadedPlaylist && _guidePaths.isNotEmpty) await _reloadIndexedGuide();
      final hours = _refreshHours(prefs,true);
      for (final url in sources) {
        if (!mounted || signature != _loadedPlaylist) return;
        final uri = Uri.tryParse(url);
        if (uri == null || !['http','https'].contains(uri.scheme) || uri.host.isEmpty) { failed = true; continue; }
        final hash = _sourceId(url);
        final cache = File('${dir.path}/vision_epg_$hash.sqlite');
        final temp = File('${cache.path}.tmp');
        final xml = File('${cache.path}.xml');
        try {
          if (!await cache.exists() && prefs.getString('vision_epg_index_source_v2') == url) {
            final legacy = File('${dir.path}/vision_epg_index_v2.sqlite');
            if (await legacy.exists()) await legacy.rename(cache.path);
          }
          if (await cache.exists()) {
            if (_guidePaths[url] != cache.path) changed = true;
            _guidePaths[url] = cache.path;
            final updated = await cache.lastModified();
            if(cacheOnly)continue;
            final needsSportsIndex=(prefs.getStringList(_sportsPref)??const <String>[]).isNotEmpty && !await compute(_sportsIndexReady,cache.path);
            if (!force && !needsSportsIndex && (!automatic || hours == 0 || DateTime.now().difference(updated) < Duration(hours:hours))) continue;
          }
          if (cacheOnly) continue;
          if (automatic) { final last = _epgAttempts[url]; if (last != null && DateTime.now().difference(last) < const Duration(minutes:15)) continue; _epgAttempts[url] = DateTime.now(); }
          if (mounted) setState(() => _epgStatus = 'Descargando programación…');
          final client = http.Client();
          try {
            final response = await client.send(http.Request('GET', uri)).timeout(const Duration(seconds: 45));
            if (response.statusCode != 200) throw StateError('EPG HTTP');
            await response.stream.timeout(const Duration(seconds: 45)).pipe(xml.openWrite());
          } finally { client.close(); }
          if (await temp.exists()) await temp.delete();
          if (mounted) setState(() => _epgStatus = 'Indexando programación…');
          final count = await compute(_indexGuide, (xml.path, temp.path));
          debugPrint('[VisionIPTV] indexed $count programmes');
          await temp.rename(cache.path);
          _forgetGuideRam(url);
          if (!mounted || signature != _loadedPlaylist) return;
          _guidePaths[url] = cache.path;
          changed = true;
        } catch (e) { failed = true; debugPrint('[VisionIPTV] EPG error: ${e.runtimeType}'); }
        finally {
          if (await xml.exists()) await xml.delete();
          if (await temp.exists()) await temp.delete();
        }
        if (automatic) break;
      }
      if (mounted && signature == _loadedPlaylist) {
        if (changed || (!automatic && _guidePaths.isNotEmpty && _epgCatalogues.isEmpty)) await _reloadIndexedGuide();
        if(changed)visionDiscoverIptvChanged.value++;
        DateTime? oldest;
        for (final url in sources) { final path = _guidePaths[url]; if (path == null) continue; try { final updated = await File(path).lastModified(); if (oldest == null || updated.isBefore(oldest)) oldest = updated; } catch (_) {} }
        if (oldest != null) { final d = oldest.toLocal(); _epgUpdatedLabel = '${d.day}/${d.month}/${d.year} ${d.hour.toString().padLeft(2,'0')}:${d.minute.toString().padLeft(2,'0')}'; }
        if (mounted) setState(() => _epgStatus = failed ? 'Alguna EPG no se pudo actualizar' : 'Guía disponible');
      }
    } finally {
      _guideLoading = false;
      if (mounted && signature != _loadedPlaylist) unawaited(_loadGuide(cacheOnly:true));
    }
  }

  @override
  void focusActiveTabIfReady() {
    _entry.requestFocus();
    if (!widget.settingsOnly && !_guideOpen) {
      _openWhenLoaded = true;
      _scheduleEntry();
    }
  }
  @override
  void manualRefresh() => unawaited(_load());

  Future<void> _toggleFormat() async {
    setState(() => _forceHls = !_forceHls);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool('vision_iptv_force_hls', _forceHls);
  }

  Future<void> _toggleTunneling() async {
    setState(() => _tunneling = !_tunneling);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool('vision_iptv_tunneling', _tunneling);
  }

  String get _bufferLabel => _buffer == 'normal' ? 'Normal' : _buffer == 'small' ? 'Pequeño' : 'Mínimo (0)';

  Future<void> _selectBuffer() async {
    final value = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Búfer IPTV (MPV)'),
        actions: [
          for (final entry in const {'minimum': 'Mínimo (0)', 'small': 'Pequeño', 'normal': 'Normal'}.entries)
            TextButton(autofocus: _buffer == entry.key, onPressed: () => Navigator.pop(ctx, entry.key), child: Text(entry.value)),
        ],
      ),
    );
    if (!mounted || value == null) return;
    setState(() => _buffer = value);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('vision_iptv_buffer', value);
  }

  Future<void> _selectPlayer() async {
    final value = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Reproductor IPTV'),
        actions: [
          TextButton(autofocus: _useExoPlayer, onPressed: () => Navigator.pop(ctx, true), child: const Text('ExoPlayer')),
          TextButton(autofocus: !_useExoPlayer, onPressed: () => Navigator.pop(ctx, false), child: const Text('MPV')),
        ],
      ),
    );
    if (!mounted || value == null) return;
    setState(() => _useExoPlayer = value);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool('vision_iptv_exo', value);
  }

  Future<void> _configure() async {
    final controller = TextEditingController(text: _url.text);
    final value = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Lista IPTV M3U'),
        content: TextField(controller: controller, autofocus: true, keyboardType: TextInputType.url,
          decoration: const InputDecoration(labelText: 'URL de la lista'), onSubmitted: (v) => Navigator.pop(ctx, v)),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancelar')),
          FilledButton(onPressed: () => Navigator.pop(ctx, controller.text), child: const Text('Guardar')),
        ],
      ),
    );
    controller.dispose();
    if (!mounted || value == null) return;
    _url.text = value.trim();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('vision_iptv_url', _url.text);
    _lists = _iptvLists(prefs);
    if (mounted && !widget.settingsOnly) await _load();
  }

  Future<void> _load({bool reuse = false, Set<String> refreshIds = const {}, bool background = false}) async {
    if (_loading || !mounted) return;
    final active = _lists.where((v) => v['active'] == 'true').toList();
    final signature = _listSignature;
    final hidden = {for (final list in active) list['id']!: _hiddenGroups(list)};
    final hiddenChannels = {for (final list in active) list['id']!: _hiddenChannels(list)};
    if (active.isEmpty) {
      final prefs = await SharedPreferences.getInstance();
      await _clearResume(prefs);
      await prefs.remove('vision_iptv_recent');
      if (!mounted) return;
      setState(() { _channels = []; _recent = []; _guide = {}; _error = 'Activa una lista IPTV en Ajustes.'; });
      _manualRefreshQueue.clear(); _manualGuideQueued = false;
      visionDiscoverIptvChanged.value++;
      _loadedPlaylist = signature; _hiddenBySource = {}; _guidePaths.clear(); _guideGeneration++;
      _guideNotifier.value = {};
      return;
    }
    setState(() { _loading = true; if (!background) _error = null; });
    final channels = <_Channel>[];
    int failures = 0;
    try {
      for (final list in active) {
        final id = list['id']!;
        final uri = Uri.tryParse(list['url'] ?? '');
        if (uri == null || !['http','https'].contains(uri.scheme) || uri.host.isEmpty) {
          failures++; _setListStatus(id, const _ListStatus('Error', detail: 'URL no válida')); continue;
        }
        final key = _playlistKey(list);
        final dir = await getApplicationSupportDirectory();
        final disk = File('${dir.path}/vision_playlist_$key.sqlite');
        final pending = File('${disk.path}.tmp');
        final hiddenGroups = hidden[id] ?? <String>{};
        final savedFavorites = _favorites.where((fav) {
          try { return (jsonDecode(fav) as List).first == id; } catch (_) { return false; }
        }).toSet();
        _PlaylistSnapshot? data;
        DateTime? updated;
        bool downloadFailed = false;
        if (reuse && !refreshIds.contains(id) && await disk.exists()) {
          try {
            _setListStatus(id, const _ListStatus('Leyendo caché…'));
            data = await compute(_readPlaylistSnapshot,(disk.path,id,hiddenGroups,savedFavorites));
            updated = await disk.lastModified();
          } catch (_) { try { await disk.delete(); } catch (_) {} }
        }
        if (data == null) {
          File? temp;
          try {
            final previous = _listStatuses.value[id];
            _setListStatus(id, _ListStatus('Descargando…',channels:previous?.channels??0,groups:previous?.groups??0,vod:previous?.vod??0,updated:previous?.updated));
            final cacheDir = await getApplicationCacheDirectory();
            temp = File('${cacheDir.path}/vision_m3u_$key.tmp');
            if (await pending.exists()) await pending.delete();
            await compute(_downloadPlaylistSnapshot,(Map<String,String>.of(list),pending.path,temp.path));
            if (background && (!mounted || signature != _listSignature)) return;
            await pending.rename(disk.path);
            data = await compute(_readPlaylistSnapshot,(disk.path,id,hiddenGroups,savedFavorites));
            updated = await disk.lastModified();
          } catch (e) {
            failures++; downloadFailed = true;
            final reason = e is TimeoutException ? 'Tiempo de descarga agotado' : e is _PlaylistHttpError ? 'HTTP ${e.status}' : e is _XtreamError ? e.message : e is FormatException ? 'Respuesta no válida o sin canales en directo' : 'Fallo de red o lectura (${e.runtimeType})';
            debugPrint('[VisionIPTV] playlist error: $reason');
            if (await disk.exists()) {
              try { data = await compute(_readPlaylistSnapshot,(disk.path,id,hiddenGroups,savedFavorites)); updated = await disk.lastModified(); } catch (_) {}
            }
            _setListStatus(id, _ListStatus('Error', detail: data == null ? reason : '$reason · conservando copia anterior', channels: data?.total ?? 0, groups: data?.groups.length ?? 0, vod: data?.vod ?? 0, updated: updated));
          } finally {
            if (temp != null) { try { if (await temp.exists()) await temp.delete(); } catch (_) {} }
            try { if (await pending.exists()) await pending.delete(); } catch (_) {}
          }
        }
        if (data == null) continue;
        _playlistGroups[key] = data.groups;
        final items = data.channels, autoEpg = data.epg;
        if (!downloadFailed) _setListStatus(id, _ListStatus('Cargada', channels: data.total, groups: data.groups.length, vod: data.vod, updated: updated));
        final customEpg = list['epg'] ?? '';
        final epg = customEpg.isNotEmpty ? customEpg : _epgUrl.isNotEmpty ? _epgUrl : autoEpg;
        channels.addAll(items.map((c) => c.withSource(id, list['name'] ?? 'Lista IPTV', epg)));
      }
      if (!mounted || (background && signature != _listSignature)) return;
      if (channels.isEmpty && failures > 0) throw StateError('Empty');
      final prefs = await SharedPreferences.getInstance();
      await _migrateIptvSettings(prefs, channels);
      if (!mounted) return;
      setState(() { _channels = channels; _hiddenBySource = hidden; _hiddenChannelsBySource = hiddenChannels; _error = failures > 0 ? 'Alguna lista no se pudo cargar · revisa Listas IPTV' : null; });
      _associationCatalog={for(final c in channels)c.favoriteId:c};
      _loadedPlaylist = signature; _guideGeneration++;
      final sources = channels.map((c) => c.epgSource).toSet();
      _guidePaths.removeWhere((k,v) => !sources.contains(k));
      _playlistGroups.removeWhere((k,v) => !active.any((l) => _playlistKey(l) == k));
      if (!background) {
        // Keep only raw cached pages from active sources; assignments are
        // resolved anew against the current channel catalogue.
        final validKeys=<String>{for(final c in channels)_resolvedEpgId(c)};
        _guide=Map.of(_guide)..removeWhere((k,_)=>!validKeys.contains(k));
        _guideNotifier.value=_guide;
        _epgCatalogues.removeWhere((k,_)=>!sources.contains(k));
        await _restoreWarmGuide();
        if(!mounted)return;
      }
      if (_openWhenLoaded && !_guideOpen) _scheduleEntry();
      if (!background) unawaited(_loadGuide(cacheOnly:true));
    } catch (_) {
      if (mounted) setState(() => _error = 'No se pudo cargar ninguna lista IPTV.');
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _migrateIptvSettings(SharedPreferences prefs, List<_Channel> channels) async {
    final custom = _readIptvMap(prefs.getString(_customKey));
    final names = Map<String,dynamic>.from(custom['names'] as Map? ?? {});
    final logos = Map<String,dynamic>.from(custom['logos'] as Map? ?? {});
    final order = (custom['order'] as List?)?.whereType<String>().toList() ?? <String>[];
    final migrated = (prefs.getStringList('vision_iptv_migrated_sources') ?? []).toSet();
    bool changed = false;
    for (final list in _lists.where((v) => v['active'] == 'true')) {
      final source = list['id'] ?? _sourceId(list['url'] ?? '');
      if (migrated.contains(source)) continue;
      final items = channels.where((c) => c.source == source).toList();
      if (items.isEmpty) continue;
      final ids = {for (final c in items) c.legacyId: c.favoriteId};
      final legacy = _readIptvMap(prefs.getString('vision_iptv_custom_${list['url']}'));
      for (final key in ['names','logos']) {
        final target = key == 'names' ? names : logos;
        final values = legacy[key];
        if (values is Map) { for (final e in values.entries) { final id = ids[e.key]; if (id != null) target.putIfAbsent(id, () => e.value); } }
      }
      final oldOrder = legacy['order'];
      if (oldOrder is List) { for (final id in oldOrder) { final next = ids[id]; if (next != null && !order.contains(next)) order.add(next); } }
      // Legacy favourites and overrides were global; migrate them only for
      // the original active list to avoid assigning them to duplicates.
      if (list['url'] == _url.text) {
        _favorites = _favorites.map((id) => ids[id] ?? id).toSet();
        _recent = _recent.map((id) => ids[id] ?? id).toList();
        _lastChannel = ids[_lastChannel] ?? _lastChannel;
        _epgOverrides = {for (final e in _epgOverrides.entries) ids[e.key] ?? e.key: e.value};
      }
      migrated.add(source); changed = true;
    }
    if (!changed) return;
    custom['names'] = names; custom['logos'] = logos; custom['order'] = order;
    await prefs.setString(_customKey, jsonEncode(custom));
    await prefs.setStringList('vision_iptv_migrated_sources', migrated.toList());
    await prefs.setStringList('vision_iptv_favorites', _favorites.toList()); visionDiscoverIptvChanged.value++;
    await prefs.setStringList('vision_iptv_recent', _recent);
    if (_lastChannel != null) await prefs.setString('vision_iptv_last_fullscreen', _lastChannel!);
    await prefs.setString('vision_iptv_epg_overrides', jsonEncode(_epgOverrides));
  }

  @override
  void dispose() {
    if (!widget.settingsOnly) _iptvSettingsChanged.removeListener(_settingsUpdated);
    _guideTimer?.cancel();
    _guideNotifier.dispose();
    _listStatuses.dispose();
    _entry.dispose();
    _url.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (widget.pipSelectionOnly) {
      return Scaffold(backgroundColor: _iptvColors.background, body: const Center(child: CircularProgressIndicator()));
    }
    if (widget.settingsOnly) {
      final prefs = _settingsPrefs;
      if (prefs == null) return const Scaffold(body: Center(child: CircularProgressIndicator()));
      return _configuredPlayer(prefs, _readIptvMap(prefs.getString(_customKey)), <_Channel>[], -1, -1, settingsOnly: true);
    }
    // An already-playing native surface fills the screen during catalogue
    // bootstrap; do not paint the ordinary loading page over it.
    if(_enteringWithLivePlayer&&(_fullscreenHandoff!=null||_guideOpen)){
      return const Scaffold(backgroundColor:Colors.transparent,body:SizedBox.expand());
    }
    return Scaffold(body: SafeArea(child: Center(child: Column(mainAxisSize: MainAxisSize.min, children: [
      if (_channels.isEmpty && !_restoring && !_openWhenLoaded && !_loading && _error != null) Text('TV en directo · IPTV', style: Theme.of(context).textTheme.headlineSmall),
      const SizedBox(height: 14),
      if (_loading || _restoring || _openWhenLoaded) const Text('Cargando TV en vivo…',style:TextStyle(color:Colors.white,fontSize:22,fontWeight:FontWeight.w600)),
      if (_error != null) Text(_error!),
      if (_channels.any((c)=>!_individuallyHidden(c)&&(!_hidden(c)||_favorites.contains(c.favoriteId))) || (_quickStart && _resumeChannel != null))
        Focus(focusNode: _entry, autofocus: true, onFocusChange: (focused) { if (focused && !_guideOpen && _openWhenLoaded) WidgetsBinding.instance.addPostFrameCallback((_) { if (mounted) unawaited(_openUnifiedGuide()); }); }, onKeyEvent: (_, event) { if (event is KeyDownEvent && (event.logicalKey == LogicalKeyboardKey.select || event.logicalKey == LogicalKeyboardKey.enter)) { unawaited(_openUnifiedGuide()); return KeyEventResult.handled; } return KeyEventResult.ignored; }, child: const SizedBox.shrink())
      else if (!_loading && !_restoring && !_openWhenLoaded)
        FilledButton(focusNode: _entry, onPressed: () async {
          await Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const VisionIptvScreen(settingsOnly: true)));
          if (mounted) {
            final prefs = await SharedPreferences.getInstance();
            if (!mounted) return;
            _openWhenLoaded = _iptvLists(prefs).any((l) => l['active'] == 'true');
            notifyVisionIptvSettingsChanged();
          }
        }, child: const Text('Ajustes IPTV')),
      if (context.watch<MultiServerProvider>().hasLiveTv)
        TextButton(onPressed: () => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const Scaffold(body: LiveTvScreen()))), child: const Text('TV de Plex')),
    ]))));
  }

}

class _IptvPlayer extends StatefulWidget {
  const _IptvPlayer({this.settingsOnly = false, this.fromDiscover=false, required this.startFullscreen, required this.quickStart, required this.showLoadingIndicator, required this.showGuidePreview, required this.bannerOpacity, required this.showBannerPoster, required this.showBannerTechnical, required this.showRecent, required this.recentLimit, required this.showAllGroups, required this.onAutomaticRefresh, required this.hasManualRefresh, required this.queueManualList, required this.queueManualGuide, required this.epgUpdatedLabel, this.prepareCatalog, required this.favoriteOrder, required this.onFavoriteOrder, required this.onBulkFavorites, required this.onReloadLists, required this.listStatuses, required this.listGroups, required this.isHidden, required this.isIndividuallyHidden, required this.listError, required this.onFullscreen, required this.bannerSeconds, required this.epgNames, required this.rawEpgId, required this.epgId, required this.onAssignEpg, required this.epgPrincipal, required this.onBulkAssignEpg, required this.onAssociationsChanged, required this.recent, required this.onTuned, required this.onRefreshGuide, required this.onGuidePage, required this.onProgrammeSearch, required this.guideStatus, required this.channel, required this.channels, required this.guide, required this.guideSource, required this.allChannels, required this.onFavorite, required this.isFavorite, required this.useExoPlayer, required this.tunneling, required this.buffer, required this.forceHls, required this.custom, required this.customKey, required this.epgLogos, required this.logoSource, required this.useEpgNames, required this.passthrough, required this.afr});
  final Map<String, dynamic> custom;
  final String customKey, logoSource;
  final bool useEpgNames;
  final Map<String, String> Function() epgLogos;
  final bool passthrough, afr;
  final bool settingsOnly, fromDiscover, startFullscreen, quickStart, showLoadingIndicator;
  final bool showGuidePreview, showBannerPoster, showBannerTechnical, showRecent, showAllGroups;
  final int bannerOpacity, recentLimit;
  final Future<List<_Channel>> Function()? prepareCatalog;
  final Future<List<_Channel>?> Function(bool,bool,bool Function()) onAutomaticRefresh;
  final bool Function() hasManualRefresh;
  final void Function(String) queueManualList;
  final VoidCallback queueManualGuide;
  final String Function() epgUpdatedLabel;
  final List<String> Function() favoriteOrder;
  final Future<void> Function(List<String>) onFavoriteOrder;
  final Future<void> Function(Set<String>,Set<String>) onBulkFavorites;
  final Future<List<_Channel>?> Function(Set<String>) onReloadLists;
  final ValueNotifier<Map<String,_ListStatus>> listStatuses;
  final List<String> Function(Map<String,String>) listGroups;
  final bool Function(_Channel) isHidden, isIndividuallyHidden;
  final String? Function() listError;
  final Future<void> Function(_Channel) onFullscreen;
  final int bannerSeconds;
  final Map<String, String> Function(_Channel) epgNames;
  final String Function(_Channel) rawEpgId;
  final String Function(_Channel) epgId;
  final Future<void> Function(_Channel, String?) onAssignEpg;
  final _Channel Function(_Channel) epgPrincipal;
  final Future<int> Function(Map<_Channel,String>) onBulkAssignEpg;
  final Future<void> Function() onAssociationsChanged;
  final List<String> Function() recent;
  final Future<void> Function(_Channel) onTuned;
  final Future<void> Function() onRefreshGuide;
  final Future<void> Function(List<_Channel>) onGuidePage;
  final Future<List<_IptvSearchHit>> Function(String) onProgrammeSearch;
  final String Function() guideStatus;
  final bool forceHls;
  final String buffer;
  final bool tunneling;
  final bool useExoPlayer;
  final _Channel? channel;
  final List<_Channel> channels;
  final Map<String, List<_Programme>> guide;
  final ValueNotifier<Map<String, List<_Programme>>> guideSource;
  final List<_Channel> allChannels;
  final Future<void> Function(_Channel) onFavorite;
  final bool Function(_Channel) isFavorite;
  @override
  State<_IptvPlayer> createState() => _IptvPlayerState();
}

class _IptvPlayerState extends State<_IptvPlayer> with WidgetsBindingObserver {
  static _IptvPlayerState? _footballTuneOwner;
  bool get _footballTuneAvailable=>mounted&&!widget.settingsOnly&&!_exiting&&!_backgrounded&&!_screenOff&&!_preparingCatalog&&!_switching&&!_dialogBusy&&!_settingsOpen&&!_recordingPlayback&&_closing==null&&(ModalRoute.of(context)?.isCurrent??false);
  int? _footballChannelIndex(VisionDiscoverChannel target){
    final id=target.id;
    final index=_channelIndices[id];
    if(index!=null&&index>=0&&index<widget.channels.length){
      final c=widget.channels[index];
      if(!widget.isIndividuallyHidden(c)&&(!widget.isHidden(c)||widget.isFavorite(c)))return index;
    }
    return null;
  }
  bool _footballChannelAvailable(VisionDiscoverChannel target)=>mounted&&!_exiting&&_footballChannelIndex(target)!=null;
  Future<void> _tuneFootballChannel(VisionDiscoverChannel target)async{
    if(!_footballTuneAvailable)return;
    final index=_footballChannelIndex(target);
    if(index==null)return;
    // The existing guide switch handles connection limits, recording
    // conflicts, timeshift confirmation, PiP and preferred/failover sources.
    await _switchChannel(index);
    if(!mounted||_channelIndex!=index||_closing!=null||_failed)return;
    if(_verticalGuide)_closeVerticalGuide();
    if(_preview)_finishPreview(false);
    if(mounted){setState(()=>_showChannels=false);_playerFocus.requestFocus();}
  }
  bool get _goalAlertEligible=>mounted&&!_backgrounded&&!_screenOff&&!_lifecycleInBackground&&!_exiting&&_closing==null&&_tuned&&_ready&&!_failed&&!_switching&&!_sourceOpening&&!_sourceFailurePending&&!_settingsOpen&&!_menuOpen&&!_showChannels&&!_dialogBusy&&!_recordingPlayback&&!_associationTesting&&!_zooming&&!_liveReleasedForRecording&&_pipChannel==null&&_tsBuffer==null&&_sharedRecording==null&&!VisionFootballCenter.isOpen&&(ModalRoute.of(context)?.isCurrent??false);
  VisionGoalContext _goalContext(){
    if(!_goalAlertEligible)return const VisionGoalContext.blocked();
    return VisionGoalContext(_preview||_verticalGuide?'epg':'iptv',viewing:_goalViewing(),requiresViewing:true);
  }
  VisionGoalViewing? _goalViewing(){
    if(!_goalAlertEligible)return null;
    final p=_currentProgramme;
    if(p==null)return null; // No safe identification without an EPG.
    final title=epgPlainText(p.rawTitle);
    final competition=_sportCompetition(p,'Fútbol');
    final n=VisionFootballFixture.normalize('$title ${p.subtitle} $competition');
    final channel=VisionFootballFixture.normalize('${_name(_channel)} ${_channel.group}');
    final maybeFootball=VisionFootballApi.espnLeagueForCompetition(competition)!=null||
      RegExp(r'\b(futbol|football|soccer|laliga|la liga|hypermotion|champions|premier league|serie a|bundesliga|ligue 1|partido|directo)\b').hasMatch(n)||
      RegExp(r'\b(deportes|sports|futbol|football|soccer|laliga|liga|dazn|gol|champions)\b').hasMatch(channel)||
      RegExp(r'\s(?:[-–—]|vs\.?|contra)\s',caseSensitive:false).hasMatch(title);
    return VisionGoalViewing(title:title,start:p.start,stop:p.stop,possiblyFootball:maybeFootball);
  }
  static const _nativeRemote=MethodChannel('com.plezy/vision_remote_probe');
  Timer? _remoteCatalogTimer;
  Timer? _remoteCommandTimer;
  bool _remoteCommandBusy=false;
  Future<void> _pollRemoteCommand() async {
    if(_remoteCommandBusy||!_footballTuneAvailable)return;
    _remoteCommandBusy=true;
    try{
      final raw=await _nativeRemote.invokeMethod<String>('nextCommand');
      if(raw==null||raw.isEmpty)return;
      final command=jsonDecode(raw) as Map<String,dynamic>;
      final id=command['id'] as String?;
      if(id==null||id.isEmpty)return;
      if(command['type']=='tune'){
        final channelId=command['channelId'] as String? ?? '';
        // Remote catalogue IDs are SHA-256 hashes of favoriteId. The local
        // _channelIndices map uses the original favoriteId, not this hash.
        final index=widget.channels.indexWhere((channel)=>_remoteChannelId(channel)==channelId);
        if(index<0){
          debugPrint('[PlezyVoice] channel no longer exists in the IPTV catalogue');
          await _nativeRemote.invokeMethod<bool>('ackCommand',{'id':id});
          return;
        }
        await _switchChannel(index);
        if(!mounted||_channelIndex!=index||_closing!=null||_failed)return;
        if(_verticalGuide)_closeVerticalGuide();
        if(_preview)_finishPreview(false);
        if(mounted){setState(()=>_showChannels=false);_playerFocus.requestFocus();}
        await _nativeRemote.invokeMethod<bool>('ackCommand',{'id':id});
      }
      // Scoreboard commands are deliberately left queued until their UI handler
      // is connected; never acknowledge an action the TV has not performed.
    }catch(e){debugPrint('[PlezyVoice] command poll failed: ${e.runtimeType}');}
    finally{_remoteCommandBusy=false;}
  }
  static Future<void> _remoteCatalogQueue=Future<void>.value();
  String? _remoteCatalogSignature;
  String _remoteSettingsSignature()=>jsonEncode([widget.favoriteOrder(),_logoSource,_useEpgNames,for(final k in ['names','logos','order','sourceOrder','groupOrder','nameRules','sourceAssociations','sourceIdentityAnchors','failoverEnabled','failoverSeconds','failoverNotice'])widget.custom[k]]);
  void _queueRemoteCatalog(){
    if(!mounted||!Platform.isAndroid||widget.settingsOnly||_preparingCatalog||_exiting)return;
    _remoteCatalogTimer?.cancel();
    _remoteCatalogTimer=Timer(const Duration(milliseconds:500),()=>unawaited(_refreshRemoteCatalog()));
  }
  Future<void> _refreshRemoteCatalog()async{
    if(!mounted||widget.settingsOnly||_preparingCatalog)return;
    try{
      final prefs=await SharedPreferences.getInstance();
      final restoring=prefs.getBool('vision_remote_restore_enabled')==true;
      if(await _nativeRemote.invokeMethod<bool>('enabled')!=true&&!restoring)return;
      if(!mounted)return;
      final signature=_remoteSettingsSignature();
      if(restoring){
        final key=prefs.getString('vision_remote_secret')??'';
        if(key.isEmpty||widget.channels.isEmpty)return;
        final path=await _writeRemoteCatalog(List<_Channel>.of(widget.channels));
        if(await _nativeRemote.invokeMethod<bool>('start',{'secret':key,'catalog':path})==true){
          await prefs.remove('vision_remote_restore_enabled');
          _remoteCatalogSignature=signature;
          await _readNativeRemoteState();
        }
        return;
      }
      if(signature==_remoteCatalogSignature)return;
      await _writeRemoteCatalog(List<_Channel>.of(widget.channels));
      _remoteCatalogSignature=signature;
    }catch(e){debugPrint('[VisionRemote] Catalogue update failed: '+e.runtimeType.toString());}
  }
  Future<String> _writeRemoteCatalog(List<_Channel> channels)async{
    final previous=_remoteCatalogQueue;
    final completion=Completer<void>();
    _remoteCatalogQueue=completion.future;
    await previous;
    try{return await _writeRemoteCatalogFile(channels);}
    finally{completion.complete();}
  }
  Future<String> _writeRemoteCatalogFile(List<_Channel> channels)async{
        final order=widget.favoriteOrder();
        final ranks={for(var i=0;i<order.length;i++)order[i]:i+1};
        final visible=channels.where((c)=>!widget.isIndividuallyHidden(c)&&(!widget.isHidden(c)||ranks.containsKey(c.favoriteId))).toList();
        final channelOrder=(widget.custom['order'] as List?)?.whereType<String>().toList()??<String>[];
        final sourceOrder=(widget.custom['sourceOrder'] as List?)?.whereType<String>().toList()??<String>[];
        final groupOrder=widget.custom['groupOrder'] as Map?;
        final channelRanks={for(var i=0;i<channelOrder.length;i++)channelOrder[i]:i};
        final sourceRanks={for(var i=0;i<sourceOrder.length;i++)sourceOrder[i]:i};
        final groupRanks=<String,Map<String,int>>{};
        for(final source in visible.map((c)=>c.source).toSet()){final groups=(groupOrder?[source] as List?)?.whereType<String>().toList()??<String>[];groupRanks[source]={for(var i=0;i<groups.length;i++)groups[i]:i};}
        final original={for(var i=0;i<visible.length;i++)visible[i]:i};
        visible.sort((a,b){int cmp=(sourceRanks[a.source]??sourceOrder.length).compareTo(sourceRanks[b.source]??sourceOrder.length);if(cmp!=0)return cmp;if(a.source==b.source){final g=groupRanks[a.source]!;cmp=(g[a.group]??g.length).compareTo(g[b.group]??g.length);if(cmp!=0)return cmp;}cmp=(channelRanks[a.favoriteId]??channelOrder.length).compareTo(channelRanks[b.favoriteId]??channelOrder.length);return cmp!=0?cmp:original[a]!.compareTo(original[b]!);});
        final byId={for(final c in channels)c.favoriteId:c};
        final associations={for(final g in _sourceAssociations)for(final id in g)id:g};
        final principals=_iptvAssociationPrincipals(widget.custom);
        _Channel identity(_Channel c)=>byId[principals[c.favoriteId]]??c;
        String displayName(_Channel c){final p=identity(c);return _applyIptvNameRules(_baseChannelName(p),p,widget.custom);}
        String displayLogo(_Channel c){final p=identity(c);final choice=(widget.custom['logos'] as Map?)?[p.favoriteId] as String? ?? _logoSource;final epg=widget.epgLogos()[widget.epgId(p)]??'';return choice=='m3u'?(p.logo.isNotEmpty?p.logo:epg):(epg.isNotEmpty?epg:p.logo);}
        List<_Channel> candidates(_Channel c)=>[for(final id in associations[c.favoriteId]??[c.favoriteId])if(byId.containsKey(id)&&_visionRecorder.supported(byId[id]!))byId[id]!];
        Map<String,dynamic> remoteSource(_Channel c){
          final license=c.drmLicense?.trim()??'';
          final uri=Uri.tryParse(license);
          var licensedUrl=uri!=null&&['http','https'].contains(uri.scheme)&&uri.host.isNotEmpty?license:'';
          String localLicense='';
          if(c.drmType=='clearkey'||c.drmType=='org.w3.clearkey'){
            try{final normalized=_visionClearKeyLicense(license);localLicense=normalized.$1??'';licensedUrl=normalized.$2??'';}catch(_){}
          }
          return {'id':_remoteChannelId(c),'url':c.url,'manifest':c.manifestType??'','drm':c.drmType??'','protected':(c.drmType??'').isNotEmpty||license.isNotEmpty,'licenseUrl':licensedUrl,'localLicense':localLicense,'sourceId':c.source,'label':'${c.sourceName} / ${c.group}'};
        }
        List<Map<String,dynamic>> remoteSources(_Channel c){
          final ids=associations[c.favoriteId]??[c.favoriteId];
          return [for(final id in ids)if(byId.containsKey(id))remoteSource(byId[id]!)];
        }
        final dir=await getApplicationSupportDirectory();
        final file=File('${dir.path}/vision_remote_channels.json');
        final temp=File('${file.path}.tmp');
        final sink=temp.openWrite();
        try{
          sink.write('[');var count=0;
          for(final c in visible){
            if(count>0)sink.write(',');
            sink.write(jsonEncode({'id':_remoteChannelId(c),'name':displayName(c),'group':c.group,'source':c.sourceName,'sourceId':c.source,'logo':displayLogo(c),'favorite':ranks.containsKey(c.favoriteId),'favoriteRank':ranks[c.favoriteId],'recordable':_visionRecorder.supported(c),'epgKey':widget.epgId(c),'recordUrl':c.url,'favoriteId':c.favoriteId,'playManifest':c.manifestType??'','playDrm':(c.drmType??'').isNotEmpty||(c.drmLicense??'').isNotEmpty,'recordCandidates':[for(final item in candidates(c)) {'id':item.favoriteId,'url':item.url,'sourceId':item.source,'sourceLabel':'Fuente: ${item.sourceName} / ${item.group}'}],'playSources':remoteSources(c),'playPrimary':remoteSource(c),'failover':_failoverEnabled,'failoverSeconds':_failoverSeconds,'failoverNotice':_failoverNotice}));
            if(++count%100==0){await sink.flush();await Future<void>.delayed(Duration.zero);}
          }
          sink.write(']');await sink.flush();
        }finally{await sink.close();}
        await temp.rename(file.path);

    return file.path;
  }
  String _nativeRemoteState='unknown';
  Future<void> _readNativeRemoteState() async {
    if(!Platform.isAndroid)return;
    try {
      final state=await _nativeRemote.invokeMethod<String>('status')??'unknown';
      if(mounted)setState(()=>_nativeRemoteState=state);
    }catch(_){}
  }
  bool _remotePrivate(String ip){
    final a=ip.split('.').map(int.tryParse).toList();
    return a.length==4&&(a[0]==10||a[0]==192&&a[1]==168||a[0]==172&&(a[1]??0)>=16&&(a[1]??0)<=31);
  }
  String _remoteChannelId(_Channel c)=>sha256.convert(utf8.encode(c.favoriteId)).toString();
  Future<void> _remoteSetup()async{
    if(!Platform.isAndroid||widget.settingsOnly){await _consultationDialog<int>(builder:(_)=>const _VisionReminderMenu(title:'PlezyVision Remote',subtitle:'Abre TV en vivo en el Fire TV y entra en sus ajustes para activar Remote.',rows:[(0,'OK','',Icons.check)]));return;}
    try{
      final prefs=await SharedPreferences.getInstance();
      final enabled=await _nativeRemote.invokeMethod<bool>('enabled')==true;
      final running=await _nativeRemote.invokeMethod<String>('status')=='running';
      final interfaces=await NetworkInterface.list(type:InternetAddressType.IPv4,includeLoopback:false);
      final ips=interfaces.expand((i)=>i.addresses).where((ip)=>_remotePrivate(ip.address)).toList();
      final host=ips.isEmpty?'':ips.first.address;
      final secret=prefs.getString('vision_remote_secret')??'';
      if(!mounted)return;
      final paired=host.isNotEmpty&&secret.isNotEmpty;
      final choice=await _consultationDialog<int>(builder:(_)=>_VisionReminderMenu(title:'PlezyVision Remote',subtitle:enabled?(running?'Servidor activo':'Servidor habilitado · sin conexión')+(paired?' · $host:8766\nClave: $secret\nSolo en una red local de confianza.':' · puerto 8766'):'Servidor desactivado · puerto 8766',rows:[(1,enabled?'Actualizar catálogo e iniciar':'Activar Remote','',Icons.play_arrow),if(enabled&&paired)(3,'Mostrar QR','',Icons.qr_code),if(enabled)(2,'Desactivar Remote','',Icons.stop),(0,'Volver','',Icons.arrow_back)]));
      if(!mounted||choice==null||choice==0)return;
      if(choice==3){
        await showDialog<void>(context:context,builder:(ctx)=>AlertDialog(title:const Text('Escanea con PlezyVision Remote'),content:Column(mainAxisSize:MainAxisSize.min,children:[SizedBox(width:240,height:240,child:QrImageView(data:jsonEncode({'host':host,'secret':secret}),backgroundColor:Colors.white)),const Text('Solo en una red local de confianza.')]),actions:[TextButton(autofocus:true,onPressed:()=>Navigator.pop(ctx),child:const Text('Cerrar'))]));
        if(mounted)await _remoteSetup();return;
      }
      if(choice==1){
        if(_preparingCatalog)throw StateError('Espera a que termine de cargar el catálogo IPTV');
        if(host.isEmpty)throw StateError('Sin dirección IPv4 local');
        await _visionRecorder.initialize();
        final random=math.Random.secure();
        final key=secret.isNotEmpty?secret:List.generate(16,(_)=>random.nextInt(256).toRadixString(16).padLeft(2,'0')).join();
        await prefs.setString('vision_remote_secret',key);
        final signature=_remoteSettingsSignature();
        final path=await _writeRemoteCatalog(List<_Channel>.of(widget.channels));
        _remoteCatalogSignature=signature;
        if(!running&&await _nativeRemote.invokeMethod<bool>('start',{'secret':key,'catalog':path})!=true)throw StateError('Servidor no disponible');
      }else if(choice==2){await _nativeRemote.invokeMethod<bool>('stop');}else{return;}
      await _readNativeRemoteState();
      if(mounted)await _consultationDialog<int>(builder:(_)=>_VisionReminderMenu(title:choice==1?(running?'Catálogo actualizado correctamente':'Servidor Remote iniciado'):'Remote desactivado',subtitle:choice==1?'Puerto 8766 · inicio automático habilitado.':'Inicio automático deshabilitado.',rows:const [(0,'OK','',Icons.check)]));
      if(choice==1&&mounted)await _remoteSetup();
    }catch(e){if(mounted)await _consultationDialog<int>(builder:(_)=>_VisionReminderMenu(title:'Error de servidor Remote',subtitle:e.toString(),rows:const [(0,'OK','',Icons.check)]));}
  }
  _VisionPalette get _palette=>_iptvColors;
  bool _autoBoot=false,_autoWake=false;
  static const _autoStartChannel=MethodChannel('com.plezy/vision_autostart');
  Future<void> _toggleAutoStart(bool boot) async {
    final prefs=await SharedPreferences.getInstance();if(!mounted)return;
    final key=boot?'vision_iptv_auto_boot':'vision_iptv_auto_wake';
    final next=!(prefs.getBool(key)??false);
    await prefs.setBool(key,next);
    try{final ok=await _autoStartChannel.invokeMethod<bool>('sync');if(ok!=true&&!boot&&next)throw StateError('Servicio no disponible');}
    catch(e){if(!boot&&next){await prefs.setBool(key,false);if(mounted)setState(()=>_menuStatus='No se pudo activar la detección de suspensión');}}
    if(mounted)setState((){_autoBoot=prefs.getBool('vision_iptv_auto_boot')??false;_autoWake=prefs.getBool('vision_iptv_auto_wake')??false;});
  }

  Future<void> _loadPalette()async{final prefs=await SharedPreferences.getInstance();if(mounted)setState((){_visionPalette.value=_VisionPalette.read(prefs);final seek=prefs.getInt('vision_iptv_seek_seconds')??30;_visionSeekSeconds=_visionSeekChoices.contains(seek)?seek:30;final rows=prefs.getInt('vision_iptv_guide_rows')??7;_guideRows=_guideRowChoices.contains(rows)?rows:7;});}
  Future<void> _editPalette()async{final prefs=await SharedPreferences.getInstance();if(!mounted)return;final saved=<String,_VisionPalette>{};try{final raw=jsonDecode(prefs.getString('vision_iptv_theme_customizations')??'{}') as Map;for(final entry in raw.entries){final colors=(entry.value as List).map((v)=>Color(v as int)).toList();if(colors.length==8)saved[entry.key as String]=_VisionPalette(entry.key as String,colors);}}catch(_){}final result=await showDialog<(_VisionPalette,Map<String,_VisionPalette>)>(context:context,builder:(_)=>_VisionThemeEditor(initial:_palette,saved:saved));if(result==null||!mounted)return;await prefs.setString('vision_iptv_theme_customizations',jsonEncode(result.$2.map((k,v)=>MapEntry(k,v.colors.map((c)=>c.value).toList()))));await result.$1.save(prefs);if(mounted)setState(()=>_visionPalette.value=result.$1);}

  final _wakelock = WakelockController();
  final _startup = Stopwatch();
  Player? _player;
  StreamSubscription<PlayerError>? _errors;
  StreamSubscription<void>? _frames;
  bool _failed = false, _ready = false, _showName = true;
  bool _pendingTuneBanner = false;
  Timer? _timer;
  String _technical = '';
  bool _readingStats = false;
  Future<void>? _closing;
  Future<void>? _backgroundRelease;
  bool _backgrounded=false,_resumingLive=false;
  bool _screenOff=false,_screenActivityStarted=true,_lifecycleInBackground=false;
  static const _screenNative=MethodChannel('com.plezy/vision_screen');
  late int _channelIndex;
  late int _highlightIndex;
  bool _switching = false, _showChannels = false, _preview = true, _tuned = false;
  bool _verticalGuide = false;
  int _verticalColumn = 0, _verticalProgrammeIndex = -1;
  int? _verticalChannelIndex;
  DateTime? _verticalProgrammeStart;
  final _verticalChannelsScroll = ScrollController(), _verticalProgrammesScroll = ScrollController(), _verticalSynopsisScroll = ScrollController();
  double _verticalChannelExtent = 46, _verticalProgrammeExtent = 42;
  String? _verticalGroupKey, _verticalGroupFocus;
  final _verticalGroupsScroll = ScrollController();
  double _verticalGroupExtent = 38;
  List<String> get _verticalGroups => ['Favoritos',if(_showAllGroups)'Todos',if(_showRecent)'Últimos canales',..._groups.skip(2).where(_groupVisible)];
  void _scrollVerticalGroups() { WidgetsBinding.instance.addPostFrameCallback((_) { if (!mounted || !_verticalGuide || !_verticalGroupsScroll.hasClients) return; final i = _verticalGroups.indexOf(_verticalGroupFocus ?? 'Todos'); final p = _verticalGroupsScroll.position; if (i>=0) _verticalGroupsScroll.jumpTo((i*_verticalGroupExtent-p.viewportDimension/2+_verticalGroupExtent/2).clamp(0.0,p.maxScrollExtent).toDouble()); }); }
  void _openVerticalGroups() { setState(() { final key = _verticalGroupKey ?? _groupKey(_channel.source,_channel.group); final parts = _groupParts(key); if (parts != null && parts[1] != null) { _expandedSources.add(parts[0] as String); _groupTree = null; } _verticalGroupFocus = _verticalGroups.contains(key)?key:_fallbackGroup; _verticalColumn = -1; }); _scrollVerticalGroups(); }
  void _moveVerticalGroup(int delta) { final groups = _verticalGroups; final i = groups.indexOf(_verticalGroupFocus ?? 'Todos'); final next = (i+delta).clamp(0,groups.length-1).toInt(); if (next==i) return; setState(()=>_verticalGroupFocus=groups[next]); _chooseVerticalGroup(focusOnly:true); _scrollVerticalGroups(); }
  void _chooseVerticalGroup({bool enterChannels=false,bool focusOnly=false}) { final key = _verticalGroupFocus ?? _fallbackGroup; final parts = _groupParts(key); if (!focusOnly && !enterChannels && parts != null && parts[1]==null) { setState(() { final source=parts[0] as String; if (!_expandedSources.remove(source)) _expandedSources.add(source); _groupTree=null; widget.custom['expanded']=_expandedSources.toList(); }); unawaited(_saveCustom()); _scrollVerticalGroups(); return; } final previous = _verticalSelected; setState(() { _verticalGroupKey=key; final rows=_verticalRows; if (rows.isNotEmpty) { final next=rows.contains(previous)?previous:rows.first; if (next!=previous) { _verticalChannelIndex=next; _verticalProgrammeStart=null; _syncVerticalProgramme(reset:true); } } if (enterChannels) _verticalColumn=0; }); _scheduleGuidePage(); _scrollVerticalBoth(); }

  int _groupIndex = 0, _programmeIndex = -1, _timeShift = 0;
  bool _groupFocus = false;
  bool _menuOpen = false, _recentOnly = false;
  bool _settingsOpen = false, _settingsDirty = false, _listsDirty = false, _applyingLists = false;
  bool _canBackup = false;
  final Set<String> _refreshListIds = {};
  late int _bannerSeconds = widget.bannerSeconds;
  late bool _showGuidePreview = widget.showGuidePreview;
  static const _guideRowChoices=[5,6,7,8,9,10];
  int _guideRows=7;
  double _previewRowExtent=54;
  bool _previewAlignPending=false;
  late int _bannerOpacity = widget.bannerOpacity.clamp(0,100).toInt();
  late bool _showBannerPoster = widget.showBannerPoster, _showBannerTechnical = widget.showBannerTechnical;
  late bool _showRecent = widget.showRecent, _showAllGroups = widget.showAllGroups;
  static const _recentChoices = [5,10,15,20,30,50];
  late int _recentLimit = _recentChoices.contains(widget.recentLimit) ? widget.recentLimit : 30;
  List<String> get _displayRecent => widget.recent().take(_recentLimit).toList();
  _Programme? _bannerProgramme;
  String? _bannerChannelId;
  int get _bannerIndex => _bannerChannelId==null?_channelIndex:(_channelIndices[_bannerChannelId]??_channelIndex);
  _Channel get _bannerChannel=>widget.channels[_bannerIndex];
  _Programme? get _bannerCurrent {final now=DateTime.now();return (_guide[widget.epgId(_bannerChannel)]??const <_Programme>[]).where((p)=>!now.isBefore(p.start)&&now.isBefore(p.stop)).firstOrNull;}
  void _stepBannerChannel(int delta){final rows=_visibleIndices;if(rows.isEmpty)return;final pos=rows.indexOf(_bannerIndex);final i=rows[(pos+delta+rows.length)%rows.length];setState((){_bannerChannelId=widget.channels[i].favoriteId;_bannerProgramme=null;});_scheduleGuidePage();_hideLater();}
  bool _zooming = false;
  int _zoomGeneration = 0;
  bool _fastScroll = false;
  LogicalKeyboardKey? _pendingChannelWrap;
  void _guideChannelArrow(KeyEvent event, {required bool vertical}) {
    final key = event.logicalKey;
    final delta = key == LogicalKeyboardKey.arrowDown ? 1 : -1;
    final rows = vertical ? _verticalRows : _visibleIndices;
    final index = rows.indexOf(vertical ? _verticalSelected : _highlightIndex);
    void move(bool wrap) { if (vertical) { _moveVertical(delta,wrap:wrap); } else { _moveRow(delta,wrap:wrap); } }
    if (event is KeyDownEvent) {
      _pendingChannelWrap = null;
      if (index >= 0 && (index + delta < 0 || index + delta >= rows.length)) { _pendingChannelWrap = key; } else { move(false); }
    } else if (event is KeyRepeatEvent) {
      _pendingChannelWrap = null;
      if (!_fastScroll) setState(() => _fastScroll = true);
      move(false);
    } else if (event is KeyUpEvent) {
      final wrap = _pendingChannelWrap == key && !_fastScroll;
      _pendingChannelWrap = null;
      if (_fastScroll) setState(() => _fastScroll = false);
      if (wrap) move(true);
    }
  }
  bool _guideSelectDown = false, _contextSelectDown = false, _favoriteLong = false;
  Timer? _favoriteHold, _statusTimer;
  DateTime? _guideAnchor;
  bool _dialogBusy = false;
  PhysicalKeyboardKey? _blockedGuideOk;
  Timer? _consultationIdle;
  ModalRoute<dynamic>? _consultationRoute;
  ModalRoute<dynamic>? _searchContextRoute;
  PhysicalKeyboardKey? _searchBackKey;
  ModalRoute<dynamic>? _listEditorRoute;
  PhysicalKeyboardKey? _listEditorBackKey;
  bool _idleClosing = false;
  bool _epgBatchReview=false;
  bool _sportsSettingsActive=false,_sportsEditingKey=false;
  PhysicalKeyboardKey? _sportsBackKey;
  ModalRoute<dynamic>? _sportsBackRoute;
  ModalRoute<dynamic>? _epgManualRoute;
  PhysicalKeyboardKey? _epgManualBackKey;

  KeyEventResult _iptvEarlyKey(KeyEvent event) {
    if (!mounted || _exiting) return KeyEventResult.ignored;
    _lastInteraction = DateTime.now();
    if(_searchBackKey==event.physicalKey){
      if(event is KeyUpEvent){
        _searchBackKey=null;
        final route=_searchContextRoute;
        if(route!=null&&route.isCurrent)route.navigator?.pop();
      }
      return KeyEventResult.handled;
    }
    final back=event.logicalKey==LogicalKeyboardKey.goBack||event.logicalKey==LogicalKeyboardKey.escape||event.logicalKey==LogicalKeyboardKey.browserBack;
    if(_sportsBackKey==event.physicalKey){
      if(event is KeyUpEvent){
        final route=_sportsBackRoute;_sportsBackKey=null;_sportsBackRoute=null;
        if(route?.isCurrent==true)route!.navigator?.pop();
      }
      return KeyEventResult.handled;
    }
    if(back&&_sportsSettingsActive&&!_sportsEditingKey&&_consultationRoute?.isCurrent==true){
      if(event is KeyDownEvent){_sportsBackKey=event.physicalKey;_sportsBackRoute=_consultationRoute;}
      return KeyEventResult.handled;
    }
    if(_epgManualBackKey==event.physicalKey){
      if(event is KeyUpEvent){
        _epgManualBackKey=null;
        final route=_epgManualRoute;
        if(route!=null&&route.isCurrent)route.navigator?.pop();
      }
      return KeyEventResult.handled;
    }
    if(back&&_epgManualRoute?.isCurrent==true){
      if(event is KeyDownEvent)_epgManualBackKey=event.physicalKey;
      return KeyEventResult.handled;
    }
    if(_listEditorBackKey==event.physicalKey){
      if(event is KeyUpEvent){
        _listEditorBackKey=null;
        final route=_listEditorRoute;
        if(route!=null&&route.isActive)unawaited(route.navigator!.maybePop());
      }
      return KeyEventResult.handled;
    }
    if(back&&_listEditorRoute?.isActive==true){
      if(event is KeyDownEvent)_listEditorBackKey=event.physicalKey;
      return KeyEventResult.handled;
    }
    if(back&&_searchContextRoute?.isCurrent==true){
      if(event is KeyDownEvent)_searchBackKey=event.physicalKey;
      return KeyEventResult.handled;
    }
    if (_blockedGuideOk == event.physicalKey) {
      if (event is KeyUpEvent) {
        _blockedGuideOk = null;
        _guideSelectDown = false;
        _favoriteLong = false;
      }
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  Future<T?> _consultationDialog<T>({required WidgetBuilder builder, Color barrierColor = Colors.black54}) async {
    final previous=_consultationRoute;
    if(_sportsSettingsActive){
      final origin=FocusManager.instance.primaryFocus;
      if(barrierColor!=Colors.transparent)await _pipVisible(false);
      if(!mounted)return null;
      final route=DialogRoute<T>(context:context,barrierColor:barrierColor,barrierDismissible:false,builder:builder);
      _consultationRoute=route;
      try{
        final result=await Navigator.of(context,rootNavigator:true).push(route);
        await route.completed;
        return result;
      }finally{
        _consultationRoute=previous;
        if(mounted){
          if(previous==null)await _pipVisible(!_smallVideo&&!_settingsOpen);
          final ctx=origin?.context;
          if(origin!=null&&ctx!=null&&ctx.mounted&&origin.canRequestFocus&&(ModalRoute.of(ctx)?.isCurrent??true))origin.requestFocus();
        }
      }
    }
    if(barrierColor!=Colors.transparent)await _pipVisible(false);
    try {
      return await showDialog<T>(context: context, barrierColor: barrierColor, builder: (ctx) {
        _consultationRoute = ModalRoute.of(ctx);
        return builder(ctx);
      });
    } finally {
      _consultationRoute = previous;
      if(mounted&&previous==null)await _pipVisible(!_smallVideo&&!_settingsOpen);
    }
  }

  void _checkConsultationIdle() {
    if(_epgBatchReview){_lastInteraction=DateTime.now();return;}
    if(_tsConfirming||_tsBuffer!=null||_editingChannelOrder||_editingGroupOrder||_checkingReminders||_reminderAlertId!=null||_recordingsOpen||_recordingPlayback)return;
    if (!mounted || _exiting || _idleClosing) return;
    final route = _consultationRoute;
    if (_settingsOpen || _applyingLists || (_dialogBusy && route == null)) {
      _lastInteraction = DateTime.now();
      return;
    }
    if (!_tuned || !_ready || _failed || _switching || _zooming || _player == null) return;
    if (DateTime.now().difference(_lastInteraction) < const Duration(seconds: 60)) return;
    if (route != null) {
      if (!route.isCurrent) return;
      _idleClosing = true;
      route.navigator?.pop();
      return;
    }
    if (ModalRoute.of(context)?.isCurrent != true) return;
    _returnFromConsultation();
  }

  void _returnFromConsultation() {
    if (!mounted || _exiting || _settingsOpen || !_tuned || !_ready || _failed || _switching || _player == null) return;
    if (_verticalGuide) {
      _closeVerticalGuide();
    } else if (_preview) {
      _finishPreview(false);
    } else if (_showChannels || _menuOpen) {
      _timer?.cancel();
      final showTune = _pendingTuneBanner;
      _pendingTuneBanner = false;
      setState(() { _showChannels = false; _menuOpen = false; _showName = showTune; _bannerProgramme = null; _bannerChannelId=null; });
      if (showTune) _hideLater();
      _playerFocus.requestFocus();
    }
    _lastInteraction = DateTime.now();
  }
  bool _menuSelectDown = false, _settingsSelectDown = false;
  Timer? _quickAccessOkHold;
  bool _quickAccessOkDown=false,_quickAccessLong=false;
  static const _bannerChoices = [2, 3, 4, 5, 7, 10, 15, 0];
  int _settingsIndex = 0;
  String? _settingsSection;
  static final _settingsSections = ['section_lists','section_guide','sports_today','section_reminders','section_recordings','remote_setup','section_appearance','section_playback','section_behavior','section_backup',if(Platform.isAndroid)'section_smb','section_remote_help'];
  static const _settingsSectionLabels = <String,String>{'section_lists':'Listas IPTV','section_guide':'Guía de programación','section_reminders':'Recordatorios','section_recordings':'Grabaciones','section_appearance':'Interfaz y apariencia','section_playback':'Reproducción','section_behavior':'Comportamiento','section_backup':'Copia de seguridad','section_smb':'Almacenamiento en red','section_remote_help':'Guía de uso del mando'};
  void _resetSettingsScroll() { if (_settingsScroll.hasClients) _settingsScroll.jumpTo(0); }
  void _leaveSettingsSection() { final section = _settingsSection; setState(() { _settingsSection = null; _settingsIndex = _settingsSections.indexOf(section ?? '').clamp(0,_settingsSections.length-1).toInt(); }); WidgetsBinding.instance.addPostFrameCallback((_) { if (!mounted || !_settingsOpen || !_settingsScroll.hasClients) return; final p = _settingsScroll.position; _settingsScroll.jumpTo((_settingsIndex*44.0-p.viewportDimension/2+22).clamp(0.0,p.maxScrollExtent).toDouble()); }); }
  String _settingsUrl = '', _settingsEpg = '', _settingsBuffer = 'minimum';
  bool _settingsExo = true, _settingsHls = false, _settingsTunnel = false;
  bool _settingsPassthrough = false, _settingsAfr = false;
  bool _settingsTimeshift=false,_timeshiftSmb=false;
  int _timeshiftGb=5;
  static const _timeshiftSizes=[1,2,5,10,20,50];
  late String _logoSource = widget.logoSource;
  late bool _useEpgNames = widget.useEpgNames;
  late bool _quickStartSetting = widget.quickStart;
  late bool _showLoadingIndicator = widget.showLoadingIndicator;
  bool _listRefreshEntry = true, _epgRefreshEntry = true;
  int _listRefreshHours = 24, _epgRefreshHours = 6;
  late bool _preparingCatalog = widget.prepareCatalog != null;
  bool _catalogStarted = false;
  String? _catalogError;
  Timer? _catalogFallback, _autoRefreshTimer;
  bool _autoRunning = false, _autoEntryPending = true;
  DateTime _lastInteraction = DateTime.now();
  DateTime? _autoFirstReady, _lastAutoCheck;
  Timer? _discoverWarmTimer;
  void _scheduleDiscoverWarm(){
    _discoverWarmTimer??=Timer(const Duration(seconds:5),(){if(mounted&&!_exiting)visionWarmDiscover?.call();});
  }
  List<_Channel>? _pendingAutoChannels;
  bool get _autoQuiet => mounted && _tsBuffer==null && !_tsBusy && !_editingChannelOrder && !_editingGroupOrder && !_exiting && !_preparingCatalog && !_switching && !_zooming && !_afrSwitching && !_dialogBusy && !_applyingLists && !_settingsOpen && !_menuOpen && !_fastScroll && !_listsDirty && _ready && !_failed && DateTime.now().difference(_lastInteraction)>=const Duration(seconds:8) && (_autoFirstReady == null || DateTime.now().difference(_autoFirstReady!)>=const Duration(seconds:10));
  Future<void> _runAutomaticRefresh() async {
    if (_autoRunning || !_autoQuiet) return;
    if (_pendingAutoChannels != null) { final next = _pendingAutoChannels!; _pendingAutoChannels = null; _integrateAutoChannels(next); return; }
    _autoRunning = true;
    final entering = _autoEntryPending;
    final periodic = _autoFirstReady != null && DateTime.now().difference(_autoFirstReady!) >= const Duration(minutes:2);
    if (!widget.hasManualRefresh() && !entering && (!periodic || (_lastAutoCheck != null && DateTime.now().difference(_lastAutoCheck!)<const Duration(minutes:1)))) { _autoRunning = false; return; }
    _lastAutoCheck = DateTime.now();
    try {
      final next = await widget.onAutomaticRefresh(entering,periodic,()=>_autoQuiet);
      if (!mounted || _exiting) return;
      if (next != null && next.isNotEmpty) { _pendingAutoChannels = next; if (_autoQuiet) { _pendingAutoChannels = null; _integrateAutoChannels(next); } }
      else if (_autoQuiet) _autoEntryPending = false;
    } finally { _autoRunning = false; }
  }
  void _integrateAutoChannels(List<_Channel> next) {
    if (next.isEmpty || !_autoQuiet) return;
    final playing = _channel, highlighted = widget.channels[_highlightIndex];
    final vertical = widget.channels[_verticalSelected];
    final group = _selectedGroup;
    final playingIndex = next.indexWhere((c)=>c.favoriteId==playing.favoriteId && c.url==playing.url);
    final stale = playingIndex<0;
    final retained = stale ? [...next,playing] : next;
    final selection = retained.indexWhere((c)=>c.favoriteId==highlighted.favoriteId);
    final verticalSelection = retained.indexWhere((c)=>c.favoriteId==vertical.favoriteId);
    final anchor = _selectedProgramme?.start ?? _guideAnchor;
    setState(() {
      widget.channels..clear()..addAll(retained);
      _rebuildChannelIndices();
      if (stale) {
        final i = retained.length-1;
        for (final rows in _groupRows.values) { rows.remove(i); }
        _channelIndices.remove(playing.favoriteId);
        final replacement = next.indexWhere((c)=>c.favoriteId==playing.favoriteId);
        if (replacement>=0) _channelIndices[playing.favoriteId]=replacement;
      }
      _channelIndex = stale?retained.length-1:playingIndex;
      final g = _groups.indexOf(group); _groupIndex = g<0?_groups.indexOf(_fallbackGroup).clamp(0,_groups.length-1).toInt():g;
      final rows = _visibleIndices;
      _highlightIndex = selection>=0 && rows.contains(selection)?selection:rows.contains(_channelIndex)?_channelIndex:rows.isNotEmpty?rows.first:_channelIndex;
      if (_preview) { final at = anchor??DateTime.now(); _programmeIndex = _programmes(_highlightIndex).indexWhere((p)=>!at.isBefore(p.start)&&at.isBefore(p.stop)); }
      if (_verticalGuide) { final vr = _verticalRows; _verticalChannelIndex = verticalSelection>=0&&vr.contains(verticalSelection)?verticalSelection:vr.contains(_channelIndex)?_channelIndex:vr.isNotEmpty?vr.first:_channelIndex; _syncVerticalProgramme(); }
    });
    _remoteCatalogSignature=null;_queueRemoteCatalog();
    _scheduleGuidePage();
    if (_preview) { _scrollPreview(); _scrollGroup(); }
    if (_verticalGuide) _scrollVerticalBoth();
  }
  int _afrGeneration = 0;
  bool _afrSwitching = false, _externalPicker = false;
  void _beginCatalog() {
    if (!_preparingCatalog || _catalogStarted || !mounted || _exiting) return;
    _catalogStarted = true;
    _catalogFallback?.cancel();
    unawaited(_completeCatalog());
  }
  Future<void> _completeCatalog() async {
    final playing = _channel;
    try {
      final next = await widget.prepareCatalog!();
      if (!mounted || _exiting) return;
      if (next.isEmpty) {
        setState(() { _preparingCatalog = false; _catalogError = widget.listError() ?? 'No hay canales disponibles'; _groupFocus = true; });
        return;
      }
      final index = next.indexWhere((c) => c.favoriteId == playing.favoriteId && c.url == playing.url);
      // Keep the currently open stream even if it disappeared or changed URL in the list.
      // It is not inserted into visible groups unless it is still in the catalogue.
      final retained = index >= 0 ? next : [...next,playing];
      setState(() {
        widget.channels..clear()..addAll(retained);
        _rebuildChannelIndices();
        if (index < 0) {
          final stale = retained.length - 1;
          for (final rows in _groupRows.values) { rows.remove(stale); }
          _channelIndices.remove(playing.favoriteId);
          final replacement = next.indexWhere((c) => c.favoriteId == playing.favoriteId);
          if (replacement >= 0) _channelIndices[playing.favoriteId] = replacement;
        }
        _channelIndex = index >= 0 ? index : retained.length - 1;
        _restoreTuneContext();
        if(!_showAllGroups && !_groupVisible(_selectedGroup))_groupIndex=_groups.indexOf(_fallbackGroup).clamp(0,_groups.length-1).toInt();
        final rows = _visibleIndices;
        _highlightIndex = rows.contains(_channelIndex) || rows.isEmpty ? _channelIndex : rows.first;
        _programmeIndex = -1;
        if (_preview) _stepProgramme(0);
        _preparingCatalog = false;
        if (_verticalGuide) { _verticalChannelIndex = _channelIndex; _verticalGroupKey=_tunedGroup??_verticalGroupKey??_groupKey(_channel.source,_channel.group); _syncVerticalProgramme(reset:true); }
      });
      _queueRemoteCatalog();
      _scheduleGuidePage();
      _scrollPreview();
      if (_verticalGuide) _scrollVerticalBoth();
    } catch (_) {
      if (mounted) setState(() { _preparingCatalog = false; _catalogError = 'No se pudo preparar la guía'; _groupFocus = true; });
    }
  }
  _Channel _identityChannel(_Channel c){final id=_iptvAssociationPrincipals(widget.custom)[c.favoriteId];if(id==null||id==c.favoriteId)return c;return widget.channels.where((v)=>v.favoriteId==id).firstOrNull??c;}
  String _name(_Channel c){final identity=_identityChannel(c);return _applyIptvNameRules(_baseChannelName(identity),identity,widget.custom);}
  String _baseChannelName(_Channel c) {
    final custom = (widget.custom['names'] as Map?)?[c.favoriteId] as String?;
    if (custom != null && custom.trim().isNotEmpty) return custom;
    if (_useEpgNames) {
      final id = widget.rawEpgId(c);
      final name = id.isEmpty ? null : widget.epgNames(c)[id]?.trim();
      if (name != null && name.isNotEmpty) return name;
    }
    return c.name;
  }
  String _logo(_Channel c) {
    c=_identityChannel(c);
    final choice = (widget.custom['logos'] as Map?)?[c.favoriteId] as String? ?? _logoSource;
    final epg = widget.epgLogos()[widget.epgId(c)] ?? '';
    return choice == 'm3u' ? (c.logo.isNotEmpty ? c.logo : epg) : (epg.isNotEmpty ? epg : c.logo);
  }
  Future<void> _saveCustom() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(widget.customKey, jsonEncode(widget.custom));
    _queueRemoteCatalog();
  }
  final _settingsScroll = ScrollController();
  int _menuIndex = 0;
  String _status = '';
  String get _menuStatus => _status;
  set _menuStatus(String value) {
    _statusTimer?.cancel();
    _status = value;
    if (value.isNotEmpty && value != 'Actualizando…' && value != 'Aplicando listas…') {
      _statusTimer = Timer(const Duration(seconds: 4), () { if (mounted) setState(() => _status = ''); });
    }
  }
  static const _menuLabels = ['Guía de televisión', 'Favoritos', 'Últimos canales', 'Actualizar programación', 'Ajustes IPTV', 'Salir de IPTV', 'Buscar', 'Grabaciones'];
  static const _menuIcons = [Icons.calendar_today, Icons.star_border, Icons.history, Icons.refresh, Icons.settings, Icons.exit_to_app, Icons.search, Icons.video_library];
  List<int> get _visibleMenuIndices => [0,1,if(_showRecent)2,7,6,4,5];
  void _moveMenu(int delta) { final indices=_visibleMenuIndices; _menuIndex=indices[(indices.indexOf(_menuIndex)+delta).clamp(0,indices.length-1).toInt()]; }
  bool _inProgrammes = true;
  Timer? _leftHold, _programmeRepeat, _backHold;
  LogicalKeyboardKey? _programmeHeldKey;
  bool _programmeLong=false,_backLong = false;

  bool get _programmeHoldAllowed=>mounted&&_preview&&!_verticalGuide&&!_settingsOpen&&!_menuOpen&&!_dialogBusy&&!_editingChannelOrder&&!_editingGroupOrder&&!_zooming&&!_applyingLists&&!_backgrounded&&!_exiting&&!_preparingCatalog&&_playerFocus.hasFocus&&(ModalRoute.of(context)?.isCurrent??false);

  void _cancelProgrammeHold({bool rebuild=true}){
    _leftHold?.cancel();_leftHold=null;
    _programmeRepeat?.cancel();_programmeRepeat=null;
    final wasHolding=_programmeHeldKey!=null;
    _programmeHeldKey=null;_programmeLong=false;
    if(wasHolding&&_fastScroll){
      if(rebuild&&mounted)setState(()=>_fastScroll=false);else _fastScroll=false;
    }
  }

  void _stopProgrammeRepeat(){
    _programmeRepeat?.cancel();_programmeRepeat=null;
    if(_fastScroll&&mounted)setState(()=>_fastScroll=false);
  }

  void _repeatProgramme(LogicalKeyboardKey key){
    if(_programmeHeldKey!=key||!_programmeHoldAllowed||!HardwareKeyboard.instance.logicalKeysPressed.contains(key)){
      _cancelProgrammeHold();return;
    }
    if(_groupFocus){_stopProgrammeRepeat();return;}
    final delta=key==LogicalKeyboardKey.arrowRight?1:-1;
    var moved=false;
    _lastInteraction=DateTime.now();
    setState((){
      _inProgrammes=true;
      _fastScroll=true;
      moved=_stepProgramme(delta);
    });
    final entries=_guide[widget.epgId(widget.channels[_highlightIndex])]??const <_Programme>[];
    final current=_selectedProgramme;
    if(!moved||entries.isEmpty||current==(delta<0?entries.first:entries.last))_stopProgrammeRepeat();
  }

  KeyEventResult _guideHorizontalArrow(KeyEvent event){
    final key=event.logicalKey,right=key==LogicalKeyboardKey.arrowRight;
    if(event is KeyDownEvent){
      _cancelProgrammeHold();
      _programmeHeldKey=key;
      final startedInGroups=_groupFocus;
      if(right){
        setState((){
          if(_groupFocus){
            if(_visibleIndices.isNotEmpty){_groupFocus=false;_inProgrammes=true;_programmeIndex=-1;_stepProgramme(0);}
          }else if(!_inProgrammes){_inProgrammes=true;_stepProgramme(0);}
          else{_stepProgramme(1);}
        });
      }
      _leftHold=Timer(const Duration(milliseconds:400),(){
        _leftHold=null;
        if(_programmeHeldKey!=key||!_programmeHoldAllowed||!HardwareKeyboard.instance.logicalKeysPressed.contains(key)){_cancelProgrammeHold();return;}
        _programmeLong=true;
        if(startedInGroups||_groupFocus)return;
        // A single timer owns repetition; native KeyRepeatEvents are consumed.
        _programmeRepeat=Timer.periodic(const Duration(milliseconds:200),(_)=>_repeatProgramme(key));
        _repeatProgramme(key);
      });
    }else if(event is KeyUpEvent&&_programmeHeldKey==key){
      final short=!_programmeLong;
      _cancelProgrammeHold();
      if(!right&&short&&_programmeHoldAllowed){
        if(_groupFocus){setState((){_menuOpen=true;_menuStatus='';});}
        else if(!_inProgrammes||_onCurrentProgramme){setState(()=>_groupFocus=true);_scrollGroup();}
        else{setState(()=>_stepProgramme(-1));}
      }
    }
    return KeyEventResult.handled;
  }
  bool _exiting = false;
  final _videoKey = GlobalKey();
  Rect? _zoomRect;
  bool get _smallVideo => _preview || _verticalGuide;
  Future<void> _resizeVideo() async {
    if(_associationTesting)return;
    if (!mounted || _player == null || _closing != null || _zooming) return;
    final box = _videoKey.currentContext?.findRenderObject();
    if (box is! RenderBox || !box.hasSize) return;
    final dpr = MediaQuery.devicePixelRatioOf(context);
    final pos = box.localToGlobal(Offset.zero);
    try {
      final player = _player!;
      if (player is PlayerAndroid) {
        await const MethodChannel('com.plezy/exo_player').invokeMethod('setIptvBounds', {'left': _smallVideo ? (pos.dx*dpr).round() : 0, 'top': _smallVideo ? (pos.dy*dpr).round() : 0, 'width': _smallVideo ? (box.size.width*dpr).round() : 0, 'height': _smallVideo ? (box.size.height*dpr).round() : 0});
      } else {
        await const MethodChannel('com.plezy/mpv_player').invokeMethod('setIptvBounds', {'left': _smallVideo ? (pos.dx*dpr).round() : 0, 'top': _smallVideo ? (pos.dy*dpr).round() : 0, 'width': _smallVideo ? (box.size.width*dpr).round() : 0, 'height': _smallVideo ? (box.size.height*dpr).round() : 0});
      }
    } catch (e) { debugPrint('[VisionIPTV] resize failed: ${e.runtimeType}'); }
  }
  void _scheduleResize() => WidgetsBinding.instance.addPostFrameCallback((_) { if (mounted) unawaited(_resizeVideo()); });
  _Programme? get _selectedProgramme {
    final entries = _programmes(_highlightIndex);
    return _programmeIndex >= 0 && _programmeIndex < entries.length ? entries[_programmeIndex] : null;
  }
  bool get _onCurrentProgramme {
    final p = _selectedProgramme;
    final now = DateTime.now();
    return p == null ? _timeShift == 0 && _guideAnchor == null : !now.isBefore(p.start) && now.isBefore(p.stop);
  }
  void _resetGuideToNow() {
    setState(() {
      _timeShift = 0;
      _menuOpen = false;
      _groupFocus = false;
      _inProgrammes = true;
      if (_tuned) {
        _highlightIndex = _channelIndex;
        _restoreTuneContext();
        if (!_visibleIndices.contains(_channelIndex)) { _recentOnly = false; _groupIndex = _groups.indexOf(_fallbackGroup).clamp(0,_groups.length-1).toInt(); }
      }
      _programmeIndex = -1;
      _stepProgramme(0);
    });
    _scrollPreview();
  }
  void _backShort() {
    if(_editingGroupOrder){_finishGroupOrder();return;}
    if(_editingChannelOrder){_finishChannelOrder();return;}
    if (_zooming || _applyingLists) return;
    if(_tsBuffer!=null&&!_preview&&!_verticalGuide&&!_settingsOpen){if(_tsPanel)_tsHidePanel();else _previewMode(true);return;}
    if (_verticalGuide) { if (_settingsOpen) { _closeSettings(); } else { _closeVerticalGuide(); } return; }
    if (_preparingCatalog && !_preview) { _beginCatalog(); _previewMode(true); return; }
    if (_preparingCatalog && _preview) { _previewMode(false); return; }
    if (!_preview) { if (_showName) { _timer?.cancel(); setState(() { _showName = false; _bannerProgramme = null; _bannerChannelId=null; }); } else { _previewMode(true); } return; }
    if (_settingsOpen) { _closeSettings(); return; }
    if (_menuOpen) { _closeMenu(); return; }
    if (_groupFocus || _timeShift != 0 || !_onCurrentProgramme) { _resetGuideToNow(); return; }
    if (_tuned) { _previewMode(false); } else { unawaited(_confirmGuide()); }
  }
  Future<void> _exitIptv() async {
    if (_exiting || !mounted) return;
    if(!await _tsConfirmEnd())return;
    if(!mounted||_exiting)return;
    if(_editingGroupOrder)_finishGroupOrder();
    if(_editingChannelOrder)_finishChannelOrder();
    _exiting=true;
    if(!widget.settingsOnly&&Platform.isAndroid){
      final prefs=await SharedPreferences.getInstance();
      if(mounted&&_tuned&&(prefs.getBool(_discoverIptvPref)??false)&&!_recordingPlayback&&!_listsDirty){
        final favorites=widget.favoriteOrder();
        final id=_channel.favoriteId;
        final associations=_iptvAssociationPrincipals(widget.custom);
        final principal=associations[id]??id;
        final favorite=favorites.contains(id)?id:favorites.where((f)=>(associations[f]??f)==principal).firstOrNull;
        if(favorite!=null){
          _VisionDiscoverHandoff? transfer;
          final p=_player;
          if(p!=null&&_ready&&!_failed&&!_switching&&!_sourceOpening&&!_sourceFailurePending&&!_associationTesting&&!_sharedTransition&&!_sharedWaiting&&_sharedRecording==null&&!_liveReleasedForRecording&&_tsBuffer==null&&_pipChannel==null&&!_afrSwitching&&_closing==null&&!_backgrounded){
            final source=_playingSource;
            if(_visionRecorder.connectionBlockers(source,reserveSoon:true).isEmpty){
              _sourceGeneration++;_afrGeneration++;_sourceDeadline?.cancel();_sourceRetry?.cancel();
              await _errors?.cancel();await _frames?.cancel();await _sourceBuffering?.cancel();
              _errors=null;_frames=null;_sourceBuffering=null;
              if(mounted&&identical(_player,p)&&_closing==null){
                _player=null;
                transfer=_VisionDiscoverHandoff(favorite,source,p,widget.afr);
              }
            }
          }
          _publishDiscoverReturn(favorite,transfer);
          if(transfer!=null){
            // Prepare the hidden Discover rail and video surface while IPTV
            // still covers it. The stream remains owned by the handoff.
            try{await visionPrepareDiscoverReturn?.call(favorite).timeout(const Duration(seconds:2));}catch(_){}
          }
        }
      }
    }
    if (!widget.settingsOnly) await _close();
    if (mounted){setState((){});Navigator.of(context).pop();}
  }
  bool _stepProgramme(int delta) {
    final entries = _guide[widget.epgId(widget.channels[_highlightIndex])] ?? const <_Programme>[];
    if (entries.isEmpty) { _programmeIndex = -1; if (delta == 0) _guideAnchor = null; return false; }
    final visible = _programmes(_highlightIndex);
    final selected = _programmeIndex >= 0 && _programmeIndex < visible.length ? visible[_programmeIndex] : null;
    final now = DateTime.now();
    if (delta == 0) {
      _guideAnchor = null;
      _programmeIndex = visible.indexWhere((p) => !now.isBefore(p.start) && now.isBefore(p.stop));
      return _programmeIndex>=0;
    }
    final anchor = _guideAnchor ?? now;
    var index = selected == null ? entries.indexWhere((p) => p.stop.isAfter(anchor)) : entries.indexOf(selected) + delta;
    if (selected == null && delta < 0) index--;
    if (selected == null && index < 0 && delta < 0) index = entries.length - 1;
    if (index < 0 || index >= entries.length) return false;
    final target = entries[index];
    final start = _windowStart;
    if (!target.stop.isAfter(start) || !target.start.isBefore(start.add(const Duration(hours: 2)))) {
      final now = DateTime.now();
      final base = DateTime(now.year, now.month, now.day, now.hour, now.minute < 30 ? 0 : 30);
      _timeShift = (target.start.difference(base).inSeconds / 1800).floor();
    }
    _programmeIndex = _programmes(_highlightIndex).indexOf(target);
    _guideAnchor = !now.isBefore(target.start) && now.isBefore(target.stop) ? null : target.start;
    return _programmeIndex>=0;
  }
  Map<String, List<_Programme>> get _guide => widget.guideSource.value;
  Map<String,String> _sourceLabels = {};
  Map<String,List<String>> _sourceGroups = {};
  Map<String,List<int>> _groupRows = {};
  Map<String,int> _channelIndices = {};
  List<String>? _groupTree;
  void _rebuildChannelIndices() {
    final labels = <String,String>{};
    final groups = <String,Set<String>>{};
    final rows = <String,List<int>>{'Todos': []};
    final indices = <String,int>{};
    for (var i = 0; i < widget.channels.length; i++) {
      final c = widget.channels[i];
      if (!widget.isIndividuallyHidden(c)) indices[c.favoriteId] = i;
      labels[c.source] = c.sourceName;
      groups.putIfAbsent(c.source, () => <String>{});
      if (widget.isHidden(c)) continue;
      groups[c.source]!.add(c.group);
      rows['Todos']!.add(i);
      for (final key in [_groupKey(c.source,null),_groupKey(c.source,''),_groupKey(c.source,c.group)].toSet()) {
        (rows[key] ??= <int>[]).add(i);
      }
    }
    final sourceOrder=(widget.custom['sourceOrder'] as List?)?.whereType<String>()??const <String>[];
    _sourceLabels={for(final id in _mergeIptvOrder(sourceOrder,labels.keys))id:labels[id]!};
    final groupOrder=widget.custom['groupOrder'] as Map?;
    _sourceGroups={for(final e in groups.entries)e.key:_mergeIptvOrder((groupOrder?[e.key] as List?)?.whereType<String>()??const <String>[],e.value)};
    _groupRows = rows; _channelIndices = indices; _groupTree = null;
  }
  late final Set<String> _expandedSources = ((widget.custom['expanded'] as List?)?.whereType<String>() ?? _sourceLabels.keys.take(1)).toSet();
  List<String> get _groups => _groupTree ??= ['Todos', 'Favoritos', for (final source in _sourceLabels.keys) ...[
    _groupKey(source, null), if (_expandedSources.contains(source)) ...[_groupKey(source, ''), for (final group in _sourceGroups[source]!) _groupKey(source, group)]
  ]];
  String _groupKey(String source, String? group) => jsonEncode([source, group]);
  List<dynamic>? _groupParts(String key) => key.startsWith('[') ? jsonDecode(key) as List : null;
  String _groupLabel(String key) {
    final p = _groupParts(key);
    if (p == null) return key == 'Todos' ? 'Todos los canales' : key;
    return p[1] == null ? _sourceLabels[p[0]] ?? 'Lista IPTV' : p[1] == '' ? 'Todos' : p[1] as String;
  }
  String get _selectedGroup => _groups[_groupIndex.clamp(0, _groups.length - 1).toInt()];
  bool _groupVisible(String key) { final p=_groupParts(key); return _showAllGroups || (key!='Todos' && (p==null || p[1]!='')); }
  List<int> get _visibleGroupIndices => [1,if(_showAllGroups)0,for(var i=2;i<_groups.length;i++)if(_groupVisible(_groups[i]))i];
  String get _fallbackGroup { if (_showAllGroups) return 'Todos'; final key=_groupKey(_channel.source,null); return _groups.contains(key)?key:'Favoritos'; }
  void _fixGroupVisibility() {
    if (!_showRecent && _recentOnly) { _recentOnly=false; _groupIndex=_groups.indexOf(_fallbackGroup).clamp(0,_groups.length-1).toInt(); }
    if (!_groupVisible(_selectedGroup)) _groupIndex=_groups.indexOf(_fallbackGroup).clamp(0,_groups.length-1).toInt();
    if (_verticalGuide && (!_verticalGroups.contains(_verticalGroupKey))) { _verticalGroupKey=_fallbackGroup; _verticalGroupFocus=_verticalGroupKey; final rows=_verticalRows; if(rows.isNotEmpty&&!rows.contains(_verticalSelected))_verticalChannelIndex=rows.first; _syncVerticalProgramme(reset:true); }
  }
  List<int> get _visibleIndices {
    if(_editingChannelOrder&&!_orderVertical)return _orderRows;
    if(_editingGroupOrder&&!_verticalGuide&&_groupOrderPreviewKey!=null){final key=_groupOrderPreviewKey!;if(key!='Favoritos')return _groupRows[key]??const <int>[];}
    if (_recentOnly || _selectedGroup == 'Favoritos') {
      return [for (final id in (_recentOnly ? _displayRecent : widget.favoriteOrder())) if (_channelIndices.containsKey(id) && (!_recentOnly || !widget.isHidden(widget.channels[_channelIndices[id]!]) || widget.isFavorite(widget.channels[_channelIndices[id]!])) ) _channelIndices[id]!];
    }
    return _groupRows[_selectedGroup] ?? const <int>[];
  }
  bool _toggleGroupHeader() {
    final p = _groupParts(_selectedGroup);
    if (p == null || p[1] != null) return false;
    final id = p[0] as String;
    final key = _selectedGroup;
    setState(() {
      if (!_expandedSources.remove(id)) _expandedSources.add(id);
      widget.custom['expanded'] = _expandedSources.toList();
      _groupTree = null;
      _groupIndex = _groups.indexOf(key);
    });
    unawaited(_saveCustom());
    _scrollGroup();
    return true;
  }

  void _closeMenu() {
    setState(() { _menuOpen = false; _groupFocus = true; });
    _scrollGroup();
    _playerFocus.requestFocus();
  }

  void _scrollGroup() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_groupScroll.hasClients) return;
      final p = _groupScroll.position;
      _groupScroll.jumpTo(((_groupIndex - 2) * 38.0 - p.viewportDimension / 2 + 19).clamp(0.0, p.maxScrollExtent).toDouble());
    });
  }

  Future<void> _openIptvSearch() async {
    if(_preparingCatalog)return;
    final hit=await _consultationDialog<_IptvSearchHit>(builder:(_)=>_IptvSearchDialog(
      search:(q,programmes) async {
        if(programmes)return widget.onProgrammeSearch(q);
        final terms=_normalizeIptvSearch(q).trim().split(RegExp(r'\s+')).where((t)=>t.isNotEmpty).toList();
        return [for(final c in widget.channels)if(!widget.isIndividuallyHidden(c)&&(!widget.isHidden(c)||widget.isFavorite(c))&&terms.every((t)=>_normalizeIptvSearch('${_name(c)} ${c.name}').contains(t)))_IptvSearchHit(c)].take(500).toList();
      },name:_name,logo:_logo,associated:(c)=>_associatedIds(c.favoriteId).length>1,
      editQuery:(q)=>_askListField('Buscar',q,isUrl:false),blockRelease:(key)=>_blockedGuideOk=key,
      onContext:(c) async {
        String? action;
        try{action=await showDialog<String>(context:context,builder:(ctx){_searchContextRoute=ModalRoute.of(ctx);return AlertDialog(title:Text(_name(c)),content:Column(mainAxisSize:MainAxisSize.min,children:[
          TextButton(autofocus:true,style:_iptvDialogButtonStyle,onPressed:()=>Navigator.pop(ctx,'favorite'),child:Text(widget.isFavorite(c)?'Quitar de favoritos':'Añadir a favoritos')),
          TextButton(style:_iptvDialogButtonStyle,onPressed:()=>Navigator.pop(ctx,'sources'),child:Text('Gestionar fuentes alternativas')),
          if(_canAddToSourceGroup(c))TextButton(style:_iptvDialogButtonStyle,onPressed:()=>Navigator.pop(ctx,'addSourceGroup'),child:Text('Añadir a grupo de fuentes alternativas')),
          TextButton(style:_iptvDialogButtonStyle,onPressed:()=>Navigator.pop(ctx),child:Text('Cancelar')),
        ]));});}finally{_searchContextRoute=null;}
        if(action=='favorite')await widget.onFavorite(c);
        if(action=='sources')await _manageSources(c);
        if(action=='addSourceGroup')await _addToSourceGroup(c);
      },onProgramme:(hit) async {
        final p=hit.programme!;
        await showDialog<void>(context:context,builder:(ctx)=>AlertDialog(title:Text(epgPlainText(p.title)),content:SingleChildScrollView(child:Column(mainAxisSize:MainAxisSize.min,crossAxisAlignment:CrossAxisAlignment.start,children:[Text('${_name(hit.channel)} · ${_dateLabel(p.start)} ${_clock(p.start)} – ${_clock(p.stop)}'),SizedBox(height:10),if(p.poster.startsWith('http'))Image.network(p.poster,height:100,errorBuilder:(_,__,___)=>SizedBox.shrink()),Text(epgPlainText(p.displayDescription))])),actions:[TextButton(autofocus:true,style:_iptvDialogButtonStyle,onPressed:()=>Navigator.pop(ctx),child:Text('Cerrar'))]));
      },
    ));
    if(hit==null||!mounted)return;
    final index=_channelIndices[hit.channel.favoriteId];if(index==null)return;
    final c=widget.channels[index];
    setState((){
      _expandedSources.add(c.source);_groupTree=null;
      final key=widget.isHidden(c)&&widget.isFavorite(c)?'Favoritos':_groupKey(c.source,c.group);
      _groupIndex=_groups.indexOf(key).clamp(0,_groups.length-1).toInt();_recentOnly=false;
      _menuOpen=false;_groupFocus=false;_highlightIndex=index;_verticalGuide=false;_verticalGroupKey=null;
    });
    if(!_tuned){await _confirmGuide();}
    else if(index!=_channelIndex||_failed){await _switchChannel(index);}
    else{_rememberTuneContext();if(_ready&&!_failed&&(!_signalEnabled||_signalValidated))unawaited(_saveTuneContext());}
    if(mounted&&_preview)_previewMode(false);
  }
  Future<void> _activateMenu() async {
    switch (_menuIndex) {
      case 0:
      case 1:
      case 2:
        setState(() {
          _recentOnly = _menuIndex == 2;
          _groupIndex = _menuIndex == 1 ? 1 : _groups.indexOf(_fallbackGroup).clamp(0,_groups.length-1).toInt();
          _menuOpen = false;
          _groupFocus = false;
          _timeShift = 0;
          final rows = _visibleIndices;
          if (rows.isNotEmpty) _highlightIndex = rows.contains(_channelIndex) ? _channelIndex : rows.first;
          _programmeIndex = -1;
          _stepProgramme(0);
        });
        _scrollPreview();
        break;
      case 3:
        await _refreshGuideWithProgress();
        break;
      case 4:
        await _openSettings();
        break;
      case 7:
        await _withDialog(_manageRecordings);
        break;
      case 6:
        await _withDialog(_openIptvSearch);
        break;
      case 5:
        await _exitIptv();
        break;
    }
  }

  Future<void> _openSettings() async {
    unawaited(_readNativeRemoteState());
    final prefs = await SharedPreferences.getInstance();
    if (!mounted || (!widget.settingsOnly && !_menuOpen && !(_verticalGuide && _verticalColumn==-2)) || _exiting) return;
    setState(() {
      final rows=prefs.getInt('vision_iptv_guide_rows')??7;_guideRows=_guideRowChoices.contains(rows)?rows:7;
      _reminderMinutes=prefs.getInt('vision_iptv_reminder_minutes')??5;
      _reminderAuto=prefs.getBool('vision_iptv_reminder_auto')??false;
      _reminders..clear()..addAll(_readIptvMap(prefs.getString(_reminderPref)));
      _canBackup = _iptvLists(prefs).isNotEmpty;
      _settingsUrl = prefs.getString('vision_iptv_url') ?? '';
      _settingsEpg = _defaultEpgUrl(prefs);
      _settingsExo = prefs.getBool('vision_iptv_exo') ?? true;
      _useEpgNames = prefs.getBool('vision_iptv_use_epg_names') ?? false;
      _visionPalette.value=_VisionPalette.read(prefs);
      _quickStartSetting = prefs.getBool('vision_iptv_quick_start') ?? true;
      _autoBoot=prefs.getBool('vision_iptv_auto_boot')??false;
      _autoWake=prefs.getBool('vision_iptv_auto_wake')??false;
      _showLoadingIndicator = prefs.getBool('vision_iptv_show_loading_indicator') ?? false;
      _listRefreshEntry = prefs.getBool('vision_iptv_list_refresh_entry') ?? true;
      _epgRefreshEntry = prefs.getBool('vision_iptv_epg_refresh_entry') ?? true;
      _listRefreshHours = _refreshHours(prefs,false); _epgRefreshHours = _refreshHours(prefs,true);
      _settingsHls = prefs.getBool('vision_iptv_force_hls') ?? false;
      _settingsTunnel = prefs.getBool('vision_iptv_tunneling') ?? false;
      _settingsPassthrough = prefs.getBool('vision_iptv_passthrough') ?? false;
      _settingsAfr = prefs.getBool('vision_iptv_afr') ?? false;
      _settingsTimeshift=prefs.getBool('vision_iptv_timeshift')??false;
      _timeshiftSmb=Platform.isAndroid&&(prefs.getBool('vision_iptv_timeshift_smb')??false);
      final gb=prefs.getInt('vision_iptv_timeshift_gb')??5;_timeshiftGb=_timeshiftSizes.contains(gb)?gb:5;
      _settingsBuffer = prefs.getString('vision_iptv_buffer') ?? 'minimum';
      _settingsSection = null;
      _settingsIndex = 0;
      _settingsOpen = true;
    });
  }

  void _closeSettings() {
    if (_applyingLists) return;
    if (_settingsSection != null) { _leaveSettingsSection(); return; }
    if (widget.settingsOnly) {
      if (_listsDirty) { unawaited(_applyListChanges()); } else { unawaited(_exitIptv()); }
      return;
    }
    if (_listsDirty) { unawaited(_applyListChanges()); return; }
    setState(() { _settingsOpen = false; if (_settingsDirty) _menuStatus = 'Ajustes guardados'; });
    if(_preview&&!_verticalGuide)_queuePreviewAlignment();
    _playerFocus.requestFocus();
  }

  Future<void> _applyListChanges({bool keepSettings = false}) async {
    if (_applyingLists || _switching) return;
    if(!await _tsEndForOtherPlayback())return;
    _pendingAutoChannels = null;
    setState(() { _applyingLists = true; _menuStatus = 'Aplicando listas…'; });
    try {
      if (widget.settingsOnly) {
        final next = await widget.onReloadLists(Set.of(_refreshListIds));
        if (!mounted || _exiting) return;
        if (next == null) { setState(() => _menuStatus = widget.listError() ?? 'No se pudieron aplicar las listas'); return; }
        setState(() { _listsDirty = false; _refreshListIds.clear(); _menuStatus = widget.listError() ?? 'Listas actualizadas'; });
        if (!keepSettings) await _exitIptv();
        return;
      }
      final playing = _channel;
      final selected = widget.channels[_highlightIndex];
      final group = _selectedGroup;
      final next = await widget.onReloadLists(Set.of(_refreshListIds));
      if (!mounted || _exiting) return;
      if (next == null) { setState(() => _menuStatus = 'No se pudieron aplicar las listas'); return; }
      if (next.isEmpty) { if(Platform.isAndroid&&await _nativeRemote.invokeMethod<bool>('enabled')==true)await _writeRemoteCatalog(next); _listsDirty = false; _refreshListIds.clear(); await _exitIptv(); return; }
      final playingIndex = next.indexWhere((c) => c.favoriteId == playing.favoriteId && c.url == playing.url && (!widget.isIndividuallyHidden(c) && (!widget.isHidden(c) || widget.isFavorite(c))));
      final firstVisible = next.indexWhere((c) => !widget.isHidden(c) || widget.isFavorite(c));
      final retainedIndex = next.indexWhere((c) => c.favoriteId == playing.favoriteId && c.url == playing.url);
      final selectedIndex = next.indexWhere((c) => c.favoriteId == selected.favoriteId);
      setState(() {
        widget.channels..clear()..addAll(next);
        _rebuildChannelIndices();
        _groupIndex = _groups.indexOf(group);
        if (_groupIndex < 0 || !_groupVisible(_selectedGroup)) _groupIndex = _groups.indexOf(_fallbackGroup).clamp(0,_groups.length-1).toInt();
        _channelIndex = playingIndex >= 0 ? playingIndex : firstVisible >= 0 ? firstVisible : retainedIndex >= 0 ? retainedIndex : 0;
        _highlightIndex = selectedIndex >= 0 ? selectedIndex : _channelIndex;
        if (_verticalGuide) { final vr=_verticalRows; _verticalChannelIndex=vr.contains(_channelIndex)?_channelIndex:vr.isNotEmpty?vr.first:_channelIndex; _syncVerticalProgramme(reset:true); }
        final rows = _visibleIndices;
        if (rows.isNotEmpty && !rows.contains(_highlightIndex)) _highlightIndex = rows.first;
        _timeShift = 0; _programmeIndex = -1; _stepProgramme(0);
        _catalogError = null;
        _listsDirty = false; _refreshListIds.clear(); if (!keepSettings) _settingsOpen = false;
        _menuStatus = widget.listError() ?? 'Listas actualizadas';
      });
      if (playingIndex < 0 && firstVisible >= 0 && _tuned && _player != null) {
        _failed = true;
        await _switchChannel(_channelIndex);
      }
      _remoteCatalogSignature=null;_queueRemoteCatalog();
      _scrollPreview(); _scrollGroup(); if (_verticalGuide) _scrollVerticalBoth(); _scheduleResize();
    } catch (_) { if (mounted) setState(() => _menuStatus = 'No se pudieron aplicar las listas'); }
    finally { if (mounted) { setState(() => _applyingLists = false); _playerFocus.requestFocus(); } }
  }

  List<String> get _settingKeys {
    switch (_settingsSection) {
      case 'section_lists': return ['lists','refresh_all','list_refresh_entry','list_refresh_hours','show_recent',if(_showRecent)'recent_limit','show_all_groups','back'];
      case 'section_reminders': return ['reminder_minutes','reminder_auto','reminders','back'];
      case 'section_recordings': return ['discover_recordings','rec_storage',if(Platform.isAndroid)'rec_files',if(Platform.isAndroid)'rec_diagnostics',if(Platform.isAndroid)'rec_auto_repair','rec_before','rec_after','rec_total','rec_provider','rec_notice',if(Platform.isAndroid&&!_visionRecorder.exactAlarm)'rec_alarm','back'];
      case 'section_guide': return ['guide_preview','guide_rows','epg','epg_refresh_entry','epg_refresh_hours','epg_updated','refresh','back'];
      case 'section_appearance': return ['theme','logos','epg_names','banner','banner_opacity','banner_poster','banner_technical','loading_indicator','back'];
      case 'section_playback': return ['failover','seek_seconds','player',if (_settingsExo) ...['format','tunnel','timeshift',if(_settingsTimeshift&&Platform.isAndroid)'ts_storage',if(_settingsTimeshift&&_timeshiftSmb)'ts_size'] else 'buffer','passthrough','afr','back'];
      case 'section_behavior': return ['quick_start',if(Platform.isAndroid)...['auto_boot','auto_wake'],'back'];
      case 'section_backup': return [if(_canBackup)'backup','restore',if(Platform.isAndroid)...[if(_canBackup)'smb_backup','smb_restore'],'back'];
      case 'section_smb': return ['smb_config','smb_test','back'];
      default: return [..._settingsSections,'back'];
    }
  }

  Future<String?> _askListField(String label, String initial, {required bool isUrl, bool secret = false}) async {
    final controller = TextEditingController(text: initial);
    final result = await showDialog<String>(context: context, barrierColor: Colors.black26, builder: (ctx) => AlertDialog(
      backgroundColor: _iptvColors.button, title: Text(label),
      content: SizedBox(width: 420, child: TextField(controller: controller, autofocus: true,
        keyboardType: TextInputType.text, obscureText: secret, autocorrect: !secret, enableSuggestions: !secret, textInputAction: TextInputAction.done,
        onSubmitted: (v) => Navigator.pop(ctx, v))),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx), child: Text('Cancelar')),
        FilledButton(onPressed: () => Navigator.pop(ctx, controller.text), child: Text('Guardar')),
      ],
    ));
    unawaited(Future<void>.delayed(const Duration(milliseconds: 350), controller.dispose));
    return result;
  }

  Future<void> _refreshGuideWithProgress() async {
    if(!mounted||_applyingLists)return;
    if(_listsDirty){await _applyListChanges(keepSettings:true);if(!mounted||_listsDirty)return;}
    final done=ValueNotifier<bool>(false);
    final status=ValueNotifier<String>('Preparando actualización…');
    final poll=Timer.periodic(const Duration(milliseconds:300),(_){status.value=widget.guideStatus();});
    final task=(()async{try{if(widget.settingsOnly)await widget.onReloadLists(<String>{});await widget.onRefreshGuide();status.value=widget.guideStatus();}catch(_){status.value='No se pudo actualizar la EPG';}finally{done.value=true;}})();
    await showDialog<void>(context:context,barrierDismissible:false,builder:(ctx)=>ValueListenableBuilder<bool>(valueListenable:done,builder:(_,finished,__)=>PopScope(canPop:finished,child:AlertDialog(title:Text('Actualizar programación'),content:ValueListenableBuilder<String>(valueListenable:status,builder:(_,label,__)=>Column(mainAxisSize:MainAxisSize.min,children:[Text(label),if(!finished)Padding(padding:EdgeInsets.only(top:16),child:LinearProgressIndicator())])),actions:[TextButton(autofocus:finished,onPressed:finished?()=>Navigator.pop(ctx):null,child:Text('Cerrar'))]))));
    await task;poll.cancel();if(mounted)setState(()=>_menuStatus=status.value);done.dispose();status.dispose();
  }

  Future<void> _refreshListNow(Map<String,String> item) => _refreshListsNow({item['id']!},item['name']??'Actualizar lista');

  Future<void> _refreshListsNow(Set<String> ids,String title) async {
    if (!mounted || _applyingLists || _switching || ids.isEmpty) return;
    _refreshListIds.addAll(ids); _listsDirty = true;
    final done = ValueNotifier<bool>(false);
    final task = _applyListChanges(keepSettings: true).whenComplete(() { done.value = true; });
    await showDialog<void>(context: context, barrierDismissible: false, builder: (ctx) => ValueListenableBuilder<bool>(
      valueListenable: done, builder: (_, finished, __) => PopScope(canPop: finished,
        child: ValueListenableBuilder<Map<String,_ListStatus>>(valueListenable: widget.listStatuses, builder: (_, states, __) {
          return AlertDialog(backgroundColor: _iptvColors.panel, title: Text(title),
            content: SizedBox(width: 400, child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
              for(final id in ids) Padding(padding:const EdgeInsets.only(bottom:8),child:Text('${ids.length>1?(_sourceLabels[id]??'Lista IPTV')+' · ':''}${states[id]?.label??'Conectando…'}')),
              if (!finished) Padding(padding: EdgeInsets.only(top: 16), child: LinearProgressIndicator()),
              if(finished) Text(_menuStatus),
            ])),
            actions: [TextButton(autofocus: finished, style: _iptvDialogButtonStyle, onPressed: finished ? () => Navigator.pop(ctx) : null, child: Text('Cerrar'))]);
        }))));
    await task;
    done.dispose();
  }

  ButtonStyle get _listPanelButton => ButtonStyle(
    alignment: Alignment.centerLeft,
    padding: const WidgetStatePropertyAll(EdgeInsets.symmetric(horizontal:14,vertical:8)),
    shape: WidgetStatePropertyAll(RoundedRectangleBorder(borderRadius:BorderRadius.circular(8))),
    backgroundColor: WidgetStateProperty.resolveWith((states)=>states.contains(WidgetState.focused)?_iptvColors.focus:_iptvColors.button),
    foregroundColor: WidgetStateProperty.resolveWith((states)=>states.contains(WidgetState.focused)? _iptvLegacy(const Color(0xFF10151D),_iptvColors.focusedText) :_iptvColors.text),
  );

  Widget _listEditorRow(String label,String value,VoidCallback action,{IconData icon=Icons.edit,FocusNode? focusNode,bool autofocus=false,bool opens=true}) =>
    Focus(onKeyEvent:(_,event){if(event.logicalKey!=LogicalKeyboardKey.arrowRight)return KeyEventResult.ignored;if(event is KeyUpEvent&&opens)action();return KeyEventResult.handled;},child:Padding(padding:const EdgeInsets.only(bottom:5),child:TextButton(
      focusNode:focusNode,autofocus:autofocus,style:_listPanelButton,onPressed:action,
      child:Row(children:[Icon(icon,size:18),SizedBox(width:12),Expanded(child:Text(label,maxLines:1,overflow:TextOverflow.ellipsis)),Flexible(child:Text(value,maxLines:1,overflow:TextOverflow.ellipsis,textAlign:TextAlign.end,style:TextStyle(fontSize:13))),SizedBox(width:10),if(opens)Icon(Icons.chevron_right,size:18) else SizedBox(width:18)]))));

  Future<void> _manageLists() async {
    final prefs = await SharedPreferences.getInstance();
    if (!mounted) return;
    final lists = _iptvLists(prefs);
    var last = -1;
    while (mounted) {
      final entries=<int>[-1,if(lists.length>1)-3,if(lists.any((l)=>l['active']=='true'))-2,for(var i=0;i<lists.length;i++)i,-4];
      var focused=entries.contains(last)?entries.indexOf(last):0;
      final scroll=ScrollController();
      final rowKeys={for(final id in entries)id:GlobalKey()};
      final action=await showDialog<int>(context:context,barrierColor:Colors.black26,builder:(ctx)=>StatefulBuilder(builder:(ctx,update){
        void select(int next){
          update(()=>focused=next.clamp(0,entries.length-1).toInt());
          final target=rowKeys[entries[focused]]?.currentContext;
          if(target!=null)unawaited(Scrollable.ensureVisible(target,alignment:.5,duration:Duration.zero));
        }
        void activate(int id)=>Navigator.pop(ctx,id==-4?null:id);
        Widget row(int id,Widget child){
          final active=entries[focused]==id;
          return GestureDetector(key:rowKeys[id],onTap:()=>activate(id),child:Container(
            margin:const EdgeInsets.only(bottom:5),padding:const EdgeInsets.symmetric(horizontal:14,vertical:10),
            decoration:BoxDecoration(color:active?_iptvColors.focus:_iptvColors.button,borderRadius:BorderRadius.circular(8)),
            child:DefaultTextStyle.merge(style:TextStyle(color:active?_iptvColors.focusedText:_iptvColors.text),child:IconTheme.merge(data:IconThemeData(color:active?_iptvColors.focusedText:_iptvColors.text),child:child))));
        }
        Widget simple(int id,String label,IconData icon)=>row(id,Row(children:[Icon(icon,size:20),const SizedBox(width:12),Expanded(child:Text(label)),if(id!=-4)const Icon(Icons.chevron_right,size:18)]));
        return Dialog(backgroundColor:_iptvColors.panel,shape:RoundedRectangleBorder(borderRadius:BorderRadius.circular(14)),child:SizedBox(width:620,height:(MediaQuery.sizeOf(ctx).height-64).clamp(240.0,560.0).toDouble(),child:Padding(padding:const EdgeInsets.all(18),child:Focus(autofocus:true,onKeyEvent:(_,event){
          final k=event.logicalKey;
          if(k==LogicalKeyboardKey.arrowUp||k==LogicalKeyboardKey.arrowDown){if(event is! KeyUpEvent)select(focused+(k==LogicalKeyboardKey.arrowDown?1:-1));return KeyEventResult.handled;}
          if(k==LogicalKeyboardKey.select||k==LogicalKeyboardKey.enter||k==LogicalKeyboardKey.numpadEnter||k==LogicalKeyboardKey.space||k==LogicalKeyboardKey.arrowRight){if(event is KeyUpEvent)activate(entries[focused]);return KeyEventResult.handled;}
          return KeyEventResult.ignored;
        },child:Column(crossAxisAlignment:CrossAxisAlignment.stretch,children:[
          Row(children:[Icon(Icons.list_alt,color:_iptvColors.focus),const SizedBox(width:10),Expanded(child:Text('Listas IPTV',style:TextStyle(fontSize:21,fontWeight:FontWeight.bold))),Text('${lists.where((l)=>l['active']=='true').length} activas · ${lists.length} listas',style:TextStyle(fontSize:12,color:_iptvColors.secondary))]),
          const SizedBox(height:12),
          Expanded(child:SingleChildScrollView(controller:scroll,child:Column(crossAxisAlignment:CrossAxisAlignment.stretch,children:[
            simple(-1,'Añadir nueva lista',Icons.add),
            if(entries.contains(-3))simple(-3,'Ordenar listas',Icons.swap_vert),
            if(entries.contains(-2))simple(-2,'Actualizar todas las listas',Icons.refresh),
            for(var i=0;i<lists.length;i++)ValueListenableBuilder<Map<String,_ListStatus>>(valueListenable:widget.listStatuses,builder:(_,states,__){
              final item=lists[i],active=item['active']=='true',status=states[item['id']],updated=status?.updated;
              final info=active?status?.label??'Pendiente de carga':'Inactiva';
              return row(i,Row(children:[Icon(active?Icons.check_circle:Icons.pause_circle_outline,size:23),const SizedBox(width:12),Expanded(child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
                Row(children:[Expanded(child:Text(item['name']??'Lista IPTV',maxLines:1,overflow:TextOverflow.ellipsis,style:TextStyle(fontSize:16,fontWeight:FontWeight.bold))),Text(_isXtream(item)?'Xtream Codes':'M3U',style:TextStyle(fontSize:12))]),
                const SizedBox(height:3),Text('${active?'Activa · ':''}$info',maxLines:2,overflow:TextOverflow.ellipsis,style:TextStyle(fontSize:13)),
                if(active&&updated!=null)Text('Actualizada: ${updated.day}/${updated.month}/${updated.year} ${_clock(updated)}',style:TextStyle(fontSize:11)),
                if(active&&status!=null&&status.vod>0)Text('${status.vod} VOD descartados',style:TextStyle(fontSize:11)),
              ])),const SizedBox(width:12),const Icon(Icons.chevron_right,size:20)]));
            }),
          ]))),
          const SizedBox(height:8),simple(-4,'Cerrar',Icons.close),
        ])))));
      }));
      unawaited(Future<void>.delayed(const Duration(milliseconds:350),scroll.dispose));
      if (!mounted || action==null) break;
      last=action;
      await Future<void>.delayed(const Duration(milliseconds:200));
      if (!mounted) return;
      if (action == -2) { await _refreshAllLists(lists); continue; }
       if(action==-3){
         final order=await _editOrder('Ordenar listas',[for(final l in lists)l['name']??'Lista IPTV']);
         if(order!=null&&mounted){
           final next=[for(final i in order)lists[i]];lists..clear()..addAll(next);
           widget.custom['sourceOrder']=[for(final l in lists)l['id']!];
           await _saveCustom();await _saveLists(prefs,lists);
         }
         continue;
       }
      await _editListPanel(prefs,lists,action);
    }
    if(mounted){_playerFocus.requestFocus();_scheduleResize();}
  }

  Future<void> _refreshAllLists(List<Map<String,String>> lists) async {
    final ids = lists.where((l)=>l['active']=='true').map((l)=>l['id']!).toSet();
    if (ids.isEmpty) return;
    await _refreshListsNow(ids, 'Actualizar todas las listas');
  }

  Future<void> _editNames(String source,String? group,{Map<String,String>? list}) async{
    final key=jsonEncode([source,group]);
    final rules=Map<String,dynamic>.from(widget.custom['nameRules'] as Map? ?? {});
    final draft=Map<String,dynamic>.from(rules[key] as Map? ?? {});
    // Preserve previously saved multi-criteria rules unless that field is edited.
    for(final pair in [('prefixes','prefix'),('suffixes','suffix')]){
      final values=_nameCriteria(draft,pair.$1,pair.$2);
      if(values.isNotEmpty)draft[pair.$2]=values.first;
    }
    final pairs=_nameReplacements(draft);
    if(pairs.isNotEmpty){draft['find']=pairs.first['find'];draft['replace']=pairs.first['replace'];}
    var channels=widget.channels.where((c)=>c.source==source&&(group==null||c.group==group)).toList();
    if(channels.isEmpty&&list!=null){
      try{
        final dir=await getApplicationSupportDirectory();
        final file=File('${dir.path}/vision_playlist_${_playlistKey(list)}.sqlite');
        if(await file.exists()){
          final snapshot=await compute(_readPlaylistSnapshot,(file.path,source,<String>{},<String>{}));
          channels=snapshot.channels.map((c)=>c.withSource(source,list['name']??'Lista IPTV',list['epg']??'')).where((c)=>group==null||c.group==group).toList();
        }
      }catch(_){}
    }
    if(!mounted)return;
    final result=await showDialog<String>(context:context,builder:(ctx)=>StatefulBuilder(builder:(ctx,update){
      String value(String k)=>draft[k]?.toString()??'';
      Future<void> edit(String k,String label)async{final v=await _askListField(label,value(k),isUrl:false);if(v!=null&&ctx.mounted)update((){
        draft[k]=v;
        if(k=='prefix')draft.remove('prefixes');
        if(k=='suffix')draft.remove('suffixes');
        if(k=='find'||k=='replace')draft.remove('replacements');
      });}
      final preview={...widget.custom,'nameRules':{...rules,key:draft}};
      final changed=channels.where((c)=>_name(c)!=_applyIptvNameRules(_baseChannelName(c),c,preview)).take(4).toList();
      return AlertDialog(backgroundColor:_iptvColors.panel,title:Text('Editar nombres · ${group??list?['name']??_sourceLabels[source]??'Lista IPTV'}'),content:SizedBox(width:580,child:SingleChildScrollView(child:Column(mainAxisSize:MainAxisSize.min,crossAxisAlignment:CrossAxisAlignment.stretch,children:[
        _listEditorRow('Eliminar prefijo',value('prefix'),()=>unawaited(edit('prefix','Eliminar prefijo')),autofocus:true),
        _listEditorRow('Eliminar sufijo',value('suffix'),()=>unawaited(edit('suffix','Eliminar sufijo'))),
        _listEditorRow('Buscar texto',value('find'),()=>unawaited(edit('find','Buscar texto'))),
        _listEditorRow('Reemplazar por',value('replace'),()=>unawaited(edit('replace','Reemplazar por'))),
        SizedBox(height:8),Text(channels.isEmpty?'Vista previa no disponible hasta cargar la lista':'Vista previa · ${channels.length} canales'),
        for(final c in changed)Padding(padding:const EdgeInsets.only(top:4),child:Text('${_name(c)} → ${_applyIptvNameRules(_baseChannelName(c),c,preview)}',maxLines:2,overflow:TextOverflow.ellipsis,style:TextStyle(color:_iptvColors.focus))),
        if(channels.isNotEmpty&&changed.isEmpty)Text('Sin cambios en los nombres actuales',style:TextStyle(color:_iptvColors.secondary)),
      ]))),actions:[
        TextButton(style:_iptvDialogButtonStyle,onPressed:()=>Navigator.pop(ctx,'reset'),child:Text('Restaurar originales')),
        TextButton(style:_iptvDialogButtonStyle,onPressed:()=>Navigator.pop(ctx),child:Text('Cancelar')),
        TextButton(style:_iptvDialogButtonStyle,onPressed:()=>Navigator.pop(ctx,'save'),child:Text('Aplicar cambios')),
      ]);
    }));
    if(result==null||!mounted)return;
    if(result=='reset'||draft.values.every((v)=>v.toString().isEmpty)){rules.remove(key);}else{rules[key]=draft;}
    setState(()=>widget.custom['nameRules']=rules);await _saveCustom();visionDiscoverIptvChanged.value++;
  }

  Future<Map<String,dynamic>?> _fetchListAccount(Map<String,String> list) async{
    final account=await _visionFetchListAccount(list);
    await _visionRecorder.refreshProviderLimits(force:true);
    return account;
  }
  Future<void> _showListAccount(Map<String,String> list) async{
    Future<Map<String,dynamic>?> task=_fetchListAccount(list);
    await showDialog<void>(context:context,builder:(ctx)=>StatefulBuilder(builder:(ctx,update)=>AlertDialog(
      backgroundColor:_iptvColors.panel,title:Text('Información · ${list['name']??'Lista IPTV'}'),
      content:SizedBox(width:460,child:FutureBuilder<Map<String,dynamic>?>(future:task,builder:(_,snap){
        if(snap.connectionState!=ConnectionState.done)return Center(heightFactor:2,child:CircularProgressIndicator());
        if(snap.hasError)return Text('No se pudo consultar la información del servidor.');
        final m=snap.data;if(m==null)return Text('Esta lista no proporciona información de cuenta Xtream compatible.');
        DateTime? date(String k){final n=int.tryParse(m[k]?.toString()??'');return n==null||n<=0?null:DateTime.fromMillisecondsSinceEpoch(n*1000);}
        String fmt(DateTime? d)=>d==null?'No informado':'${d.day}/${d.month}/${d.year}';
        String value(String k)=>m[k]?.toString()??'No informado';
        final expiry=date('exp_date'),remaining=expiry?.difference(DateTime.now()).inDays,max=int.tryParse(value('max_connections')),active=int.tryParse(value('active_cons'));
        Widget row(String label,String v,{Color? color})=>Padding(padding:const EdgeInsets.symmetric(vertical:5),child:Row(children:[Expanded(child:Text(label)),Text(v,style:TextStyle(color:color,fontWeight:FontWeight.w600))]));
        return Column(mainAxisSize:MainAxisSize.min,children:[
          row('Estado',value('status')),row('Fecha de creación',fmt(date('created_at'))),row('Caducidad',fmt(expiry),color:remaining==null?null:remaining<7?Colors.redAccent:remaining<30?Colors.amber:null),
          row('Días restantes',remaining==null?'No informado':remaining<0?'Caducada':'$remaining'),
          Divider(),row('Conexiones máximas',value('max_connections')),row('Conexiones activas',value('active_cons')),row('Conexiones disponibles',max==null||active==null||max<=0?'No informado':'${(max-active).clamp(0,max)}'),row('Tipo de cuenta',value('is_trial')=='1'?'Prueba':value('is_trial')=='0'?'Suscripción':'No informado'),
        ]);
      })),actions:[TextButton(autofocus:true,style:_iptvDialogButtonStyle,onPressed:()=>update(()=>task=_fetchListAccount(list)),child:Text('Actualizar información')),TextButton(style:_iptvDialogButtonStyle,onPressed:()=>Navigator.pop(ctx),child:Text('Cerrar'))],
    )));
  }

  Future<void> _editListPanel(SharedPreferences prefs,List<Map<String,String>> lists,int index) async {
    final fresh=index<0;
    final original=fresh?<String,String>{}:Map<String,String>.of(lists[index]);
    final draft=<String,String>{'type':'m3u','active':'true','excludeVod':'true',...original};
    final rowKeys=<String,GlobalKey>{};
    final actions=<String,VoidCallback>{};
    String selected='name';
    StateSetter? repaint;
    List<String> fieldOrder()=>['name',if(fresh)'type','url',if(_isXtream(draft))...['user','password'],'epg','connectionLimit','active','interval',if(!_isXtream(draft))'excludeVod',if(!fresh)...['names','account','groups','hiddenChannels',if(original['active']=='true')'refresh','delete']];
    void restoreField(String key){
      if(!mounted||_listEditorRoute?.isCurrent!=true)return;
      repaint?.call(()=>selected=key);
      WidgetsBinding.instance.addPostFrameCallback((_){
        if(!mounted||_listEditorRoute?.isCurrent!=true)return;
        final target=rowKeys[key]?.currentContext;
        if(target!=null)unawaited(Scrollable.ensureVisible(target,alignment:.5,duration:Duration.zero));
      });
    }
    String error='';
    bool busy=false;
    String configured(String key)=>(draft[key]??'').isEmpty?'Sin configurar':'••••••••';
    String? validate(){
      final uri=Uri.tryParse(draft['url']??'');
      if(uri==null||!['http','https'].contains(uri.scheme)||uri.host.isEmpty)return 'Introduce una URL válida.';
      if(_isXtream(draft)&&((draft['user']??'').isEmpty||(draft['password']??'').isEmpty))return 'Introduce el usuario y la contraseña.';
      final epg=draft['epg']??'';
      if(epg.isNotEmpty){final u=Uri.tryParse(epg);if(u==null||!['http','https'].contains(u.scheme)||u.host.isEmpty)return 'Introduce una URL EPG válida o déjala vacía.';}
      if(lists.asMap().entries.any((e)=>e.key!=index&&_playlistKey(e.value)==_playlistKey(draft)))return 'La lista ya existe.';
      return null;
    }
    final previousEditor=_listEditorRoute;
    final result=await showDialog<String>(context:context,barrierDismissible:false,builder:(ctx){
      _listEditorRoute=ModalRoute.of(ctx);
      return StatefulBuilder(builder:(ctx,update){
      repaint=update;
      Future<void> edit(String key,String label,{bool url=false,bool secret=false}) async {
        if(busy)return;busy=true;
        final value=await _askListField(label,draft[key]??'',isUrl:url,secret:secret);
        busy=false;if(!ctx.mounted)return;
        if(value!=null)update((){draft[key]=key=='password'?value:value.trim();error='';});
        restoreField(key);
      }
      Widget field(String key,String label,String value,VoidCallback action,{IconData icon=Icons.edit,bool autofocus=false}){
        actions[key]=action;
        final active=selected==key;
        final color=active?_iptvColors.focusedText:_iptvColors.text;
        final opens=!const {'type','active','interval','excludeVod','refresh','delete'}.contains(key);
        return GestureDetector(key:rowKeys.putIfAbsent(key,()=>GlobalKey()),onTap:(){restoreField(key);action();},child:Container(
          margin:const EdgeInsets.only(bottom:5),padding:const EdgeInsets.symmetric(horizontal:14,vertical:10),
          decoration:BoxDecoration(color:active?_iptvColors.focus:_iptvColors.button,borderRadius:BorderRadius.circular(8)),
          child:Row(children:[Icon(icon,size:18,color:color),const SizedBox(width:12),Expanded(child:Text(label,maxLines:1,overflow:TextOverflow.ellipsis,style:TextStyle(color:color))),Flexible(child:Text(value,maxLines:1,overflow:TextOverflow.ellipsis,textAlign:TextAlign.end,style:TextStyle(color:color,fontSize:13))),const SizedBox(width:10),if(opens)Icon(Icons.chevron_right,size:18,color:color)else const SizedBox(width:18)])));
      }
      void save(){final problem=validate();if(problem!=null){update(()=>error=problem);return;}Navigator.pop(ctx,'save');}
      void activate(){if(busy)return;if(selected=='footerCancel'){Navigator.pop(ctx);return;}if(selected=='footerSave'){save();return;}actions[selected]?.call();}
      KeyEventResult navigate(FocusNode _,KeyEvent event){
        if(_listEditorRoute?.isCurrent!=true)return KeyEventResult.ignored;
        final k=event.logicalKey,footer=selected=='footerCancel'||selected=='footerSave';
        if(k==LogicalKeyboardKey.arrowUp||k==LogicalKeyboardKey.arrowDown){
          if(event is! KeyUpEvent){
            final order=fieldOrder(),i=order.indexOf(selected);
            if(footer){if(k==LogicalKeyboardKey.arrowUp)restoreField(order.last);}
            else if(k==LogicalKeyboardKey.arrowUp){restoreField(order[(i-1).clamp(0,order.length-1).toInt()]);}
            else if(i>=order.length-1){update(()=>selected='footerSave');}
            else{restoreField(order[(i+1).clamp(0,order.length-1).toInt()]);}
          }return KeyEventResult.handled;
        }
        if(footer&&(k==LogicalKeyboardKey.arrowLeft||k==LogicalKeyboardKey.arrowRight)){
          if(event is! KeyUpEvent)update(()=>selected=k==LogicalKeyboardKey.arrowLeft?'footerCancel':'footerSave');return KeyEventResult.handled;
        }
        if(k==LogicalKeyboardKey.select||k==LogicalKeyboardKey.enter||k==LogicalKeyboardKey.numpadEnter||k==LogicalKeyboardKey.space||k==LogicalKeyboardKey.arrowRight){
          if(event is KeyUpEvent&&(k!=LogicalKeyboardKey.arrowRight||!const {'type','active','interval','excludeVod','refresh','delete'}.contains(selected)))activate();return KeyEventResult.handled;
        }
        return KeyEventResult.ignored;
      }
      Widget footer(String key,String label,VoidCallback action)=>Expanded(child:GestureDetector(onTap:action,child:Container(
        padding:const EdgeInsets.symmetric(vertical:12),alignment:Alignment.center,
        decoration:BoxDecoration(color:selected==key?_iptvColors.focus:_iptvColors.button,borderRadius:BorderRadius.circular(8)),
        child:Text(label,style:TextStyle(color:selected==key?_iptvColors.focusedText:_iptvColors.text,fontWeight:FontWeight.bold)))));
      return Dialog(backgroundColor:_iptvColors.panel,shape:RoundedRectangleBorder(borderRadius:BorderRadius.circular(14)),child:SizedBox(width:620,height:(MediaQuery.sizeOf(ctx).height-64).clamp(240.0,560.0).toDouble(),child:Padding(padding:const EdgeInsets.all(18),child:Focus(autofocus:true,onKeyEvent:navigate,child:Column(crossAxisAlignment:CrossAxisAlignment.stretch,children:[
        Text(fresh?'Nueva lista IPTV':'Editar lista IPTV',style:TextStyle(fontSize:21,fontWeight:FontWeight.bold)),
        if(!fresh) Padding(padding:const EdgeInsets.only(top:4),child:Text(_isXtream(draft)?'Xtream Codes':'M3U',style:TextStyle(color:_iptvColors.focus,fontSize:13))),
        SizedBox(height:12),
        Expanded(child:SingleChildScrollView(child:Column(crossAxisAlignment:CrossAxisAlignment.stretch,children:[
          field('name','Nombre',(draft['name']??'').isEmpty?'Sin configurar':draft['name']!,()=>unawaited(edit('name','Nombre de la lista')),autofocus:true),
          if(fresh)field('type','Tipo',_isXtream(draft)?'Xtream Codes':'M3U',()=>update((){draft['type']=_isXtream(draft)?'m3u':'xc';if(_isXtream(draft))draft['excludeVod']='true';error='';}),icon:Icons.swap_horiz),
          field('url',_isXtream(draft)?'URL servidor':'URL M3U',configured('url'),()=>unawaited(edit('url',_isXtream(draft)?'URL del servidor Xtream':'URL M3U',url:true))),
          if(_isXtream(draft))...[
            field('user','Usuario',configured('user'),()=>unawaited(edit('user','Usuario',secret:true))),
            field('password','Contraseña',configured('password'),()=>unawaited(edit('password','Contraseña',secret:true))),
          ],
          field('epg','URL EPG',(draft['epg']??'').isEmpty?'Automática / predeterminada':'Configurada',()=>unawaited(edit('epg','URL EPG (vacía = predeterminada)',url:true))),
          field('connectionLimit','Conexiones permitidas',draft['connectionLimit']==null?'Automático · ${_visionRecorder._detectedLimits['list:${draft['id']??''}']??_visionRecorder.maxProvider}':draft['connectionLimit']!,()async{
            if(busy)return;busy=true;
            final value=await _askListField('Conexiones (vacío = automático)',draft['connectionLimit']??'',isUrl:false);
            busy=false;if(!ctx.mounted)return;
            if(value!=null)update((){final n=int.tryParse(value.trim());if(value.trim().isEmpty){draft.remove('connectionLimit');error='';}else if(n!=null&&n>0){draft['connectionLimit']='$n';error='';}else{error='Introduce un número positivo o deja vacío.';}});
            restoreField('connectionLimit');
          },icon:Icons.dns),
          field('active','Estado',draft['active']=='true'?'Activa':'Inactiva',()=>update(()=>draft['active']=draft['active']=='true'?'false':'true'),icon:Icons.power_settings_new),
          field('interval','Intervalo de actualización',draft['refreshHours']==null?'Predeterminado · ${_refreshLabel(_refreshHours(prefs,false))}':_refreshLabel(_listInterval(prefs,draft)),()=>update((){
            final values = <int>[-1,..._listRefreshChoices];
            final current = int.tryParse(draft['refreshHours']??'')??-1;
            final next = values[(values.indexOf(current)+1)%values.length];
            if(next<0){draft.remove('refreshHours');}else{draft['refreshHours']='$next';}
          }),icon:Icons.timer),
          if(!_isXtream(draft))field('excludeVod','Excluir VOD',_excludeVod(draft)?'Sí':'No',()=>update(()=>draft['excludeVod']=_excludeVod(draft)?'false':'true'),icon:Icons.video_library),
          if(!fresh)...[
            field('names','Editar nombres de canales','Prefijos y sufijos',()async{if(busy)return;busy=true;await _editNames(original['id']!,null,list:original);busy=false;if(ctx.mounted)restoreField('names');},icon:Icons.edit),
            field('account','Información de la lista','Caducidad y conexiones',()async{if(busy)return;busy=true;await _showListAccount(original);busy=false;if(ctx.mounted)restoreField('account');},icon:Icons.info_outline),
            field('groups','Gestionar grupos','${_hiddenGroups(draft).length} ocultos',()async{
              if(busy)return;busy=true;
              try{
                final result=await _manageListGroups(draft,widget.listGroups(original));
                if(result!=null&&ctx.mounted){
                  final encoded=jsonEncode(result.$1.toList());
                  original['hiddenGroups']=encoded;
                  lists[index]=Map<String,String>.of(original);
                  await _commitGroupOrder(original['id']!,result.$2);
                  await _saveLists(prefs,lists);
                  if(ctx.mounted)update(()=>draft['hiddenGroups']=encoded);
                }
              }finally{busy=false;if(ctx.mounted)restoreField('groups');}
            },icon:Icons.folder_open),
            field('hiddenChannels','Canales ocultos','${_hiddenChannels(draft).length}',()async{
              if(busy)return;busy=true;
              final hidden=await _manageHiddenChannels(draft);
              busy=false;if(!ctx.mounted)return;
              if(hidden!=null){final encoded=jsonEncode(hidden.toList()); original['hiddenChannels']=encoded; lists[index]=Map<String,String>.of(original); await _saveLists(prefs,lists); if(ctx.mounted)update(()=>draft['hiddenChannels']=encoded);}
              if(ctx.mounted)restoreField('hiddenChannels');
            },icon:Icons.visibility_off),
            if(original['active']=='true')field('refresh','Actualizar lista','Ahora',()async{
              if(busy)return;busy=true;await _refreshListNow(original);busy=false;if(ctx.mounted)restoreField('refresh');
            },icon:Icons.refresh),
            field('delete','Eliminar lista','',()async{
              final yes=await showDialog<bool>(context:ctx,builder:(confirm)=>AlertDialog(title:Text('Eliminar lista IPTV'),content:Text('¿Eliminar ${original['name']??'esta lista'}?'),actions:[
                TextButton(autofocus:true,style:_iptvDialogButtonStyle,onPressed:()=>Navigator.pop(confirm,true),child:Text('OK')),
              ]));
              if(ctx.mounted&&yes==true)Navigator.pop(ctx,'delete');
              else if(ctx.mounted)restoreField('delete');
            },icon:Icons.delete_outline),
          ],
        ]))),
        if(error.isNotEmpty) Padding(padding:const EdgeInsets.only(top:5),child:Text(error,style:TextStyle(color:_iptvColors.focus,fontSize:12))),
        SizedBox(height:8),
        Row(mainAxisAlignment:MainAxisAlignment.end,children:[
          footer('footerCancel','Cancelar',()=>Navigator.pop(ctx)),
          const SizedBox(width:8),
          footer('footerSave',fresh?'Guardar lista':'Guardar cambios',save),
        ]),
      ])))));
    });});
    _listEditorRoute=previousEditor;
    _listEditorBackKey=null;
    repaint=null;
    if(!mounted||result==null)return;
    if(result=='delete'){lists.removeAt(index);await _saveLists(prefs,lists);return;}
    if(result!='save')return;
    if((draft['name']??'').isEmpty)draft['name']='Lista IPTV';
    if(!_isXtream(draft)){draft.remove('user');draft.remove('password');}
    draft['id']??=_playlistKey(draft);
    if(!fresh&&mapEquals(original,draft))return;
    // Legacy lists may not store explicit defaults; saving unchanged must not reload.
    if(!fresh&&mapEquals(<String,String>{'type':'m3u','active':'true','excludeVod':'true',...original},draft))return;
    final needsDownload=fresh||_playlistKey(original)!=_playlistKey(draft);
    if(fresh){lists.add(draft);}else{lists[index]=draft;}
    await _saveLists(prefs,lists);
    if(draft['active']=='true'&&needsDownload)await _refreshListNow(draft);
  }

  Future<Set<String>?> _manageHiddenChannels(Map<String,String> item) async {
    final hidden = _hiddenChannels(item);
    String label(String id) {
      try { final parts=jsonDecode(id) as List; return '${parts[2]} · ${parts[1]}'; } catch (_) { return id; }
    }
    final ids=hidden.toList();
    return showDialog<Set<String>>(context:context,builder:(ctx)=>StatefulBuilder(builder:(ctx,update)=>AlertDialog(
      backgroundColor:_iptvColors.panel,title:Text('Recuperar canales ocultos'),
      content:SizedBox(width:480,height:300,child:Column(children:[
        TextButton(autofocus:true,style:_iptvDialogButtonStyle,onPressed:()=>update(()=>hidden.clear()),child:Text('Mostrar todos')),
        Expanded(child:ListView.builder(itemCount:ids.length,itemBuilder:(_,i)=>TextButton.icon(style:_iptvDialogButtonStyle,
          icon:Icon(hidden.contains(ids[i])?Icons.visibility_off:Icons.visibility),label:Text(label(ids[i]),maxLines:2,overflow:TextOverflow.ellipsis),
          onPressed:()=>update((){if(!hidden.remove(ids[i]))hidden.add(ids[i]);})))),
      ])),
      actions:[TextButton(style:_iptvDialogButtonStyle,onPressed:()=>Navigator.pop(ctx),child:Text('Cancelar')),
        TextButton(style:_iptvDialogButtonStyle,onPressed:()=>Navigator.pop(ctx,hidden),child:Text('Guardar'))],
    )));
  }

  Future<(Set<String>,List<String>)?> _manageListGroups(Map<String,String> item,List<String> groups,{String? initial}) async {
    if(groups.isEmpty){
      await _consultationDialog<void>(builder:(ctx)=>AlertDialog(title:Text('Grupos de IPTV'),content:Text('La lista todavía no tiene grupos cargados.'),actions:[TextButton(autofocus:true,style:_iptvDialogButtonStyle,onPressed:()=>Navigator.pop(ctx),child:Text('OK'))]));
      return null;
    }
    final map=widget.custom['groupOrder'] as Map? ?? {};
    final names=_mergeIptvOrder((map[item['id']] as List?)?.whereType<String>()??const <String>[],groups);
    return _consultationDialog<(Set<String>,List<String>)>(builder:(_)=>_VisionGroupManager(title:'Gestionar grupos · ${item['name']??'Lista IPTV'}',groups:names,hidden:_hiddenGroups(item),initial:initial));
  }

  Future<void> _commitGroupOrder(String source,List<String> names)async{
    final map=Map<String,dynamic>.from(widget.custom['groupOrder'] as Map? ?? {});
    map[source]=[...names,...(map[source] as List? ?? []).whereType<String>().where((g)=>!names.contains(g))];
    final current=_selectedGroup;
    setState((){widget.custom['groupOrder']=map;_rebuildChannelIndices();_groupIndex=_groups.indexOf(current).clamp(0,_groups.length-1).toInt();});
    await _saveCustom();
  }

  Future<void> _manageGroupsFromGuide(String source,String? initial)async{
    final prefs=await SharedPreferences.getInstance();
    final lists=_iptvLists(prefs);
    final index=lists.indexWhere((l)=>l['id']==source);
    if(!mounted||index<0)return;
    final item=lists[index];
    final result=await _manageListGroups(item,widget.listGroups(item),initial:initial);
    if(!mounted||result==null)return;
    final oldHidden=_hiddenGroups(item);
    await _commitGroupOrder(source,result.$2);
    if(!setEquals(oldHidden,result.$1)){
      item['hiddenGroups']=jsonEncode(result.$1.toList());
      await _saveLists(prefs,lists);
      if(!mounted)return;
      await _applyListChanges(keepSettings:true);
    }
    if(!mounted||_exiting)return;
    setState((){
      if(_verticalGuide){
        if(!_verticalGroups.contains(_verticalGroupKey)||_verticalRows.isEmpty)_verticalGroupKey=_fallbackGroup;
        _verticalGroupFocus=_verticalGroupKey;
        _syncVerticalProgramme(reset:true);
      }
    });
    _scrollGroup();_scrollPreview();if(_verticalGuide){_scrollVerticalGroups();_scrollVerticalBoth();}
    visionDiscoverIptvChanged.value++;
  }

  Future<void> _saveLists(SharedPreferences prefs, List<Map<String,String>> lists) async {
    final active = lists.where((l) => l['active'] == 'true').toList();
    final m3u = active.where((l) => !_isXtream(l)).toList();
    // Clear the legacy URL first so the removed last list cannot be resurrected.
    await prefs.setString('vision_iptv_url', m3u.isEmpty ? '' : m3u.first['url'] ?? '');
    await prefs.setString('vision_iptv_lists', jsonEncode(lists));
    unawaited(_visionRecorder.initialize().then((_)=>_visionRecorder.refreshProviderLimits(force:true)).catchError((Object e){debugPrint('[VisionREC] provider limits: ${e.runtimeType}');}));
    if (active.isEmpty) {
      await prefs.remove('vision_iptv_resume_channel');
      await prefs.remove('vision_iptv_last_fullscreen');
      await prefs.remove('vision_iptv_recent');
      visionDiscoverIptvChanged.value++;
    }
    if (mounted) setState(() { _canBackup=lists.isNotEmpty; _settingsUrl = active.isEmpty ? '' : active.first['url'] ?? ''; _listsDirty = true; _menuStatus = '${active.length} listas activas'; });
  }

  Future<void> _editSettingsUrl(bool epg) async {
    final controller = TextEditingController(text: epg ? _settingsEpg : _settingsUrl);
    final result = await showDialog<String>(context: context, barrierColor: Colors.black26, builder: (ctx) => AlertDialog(
      backgroundColor: _iptvColors.button,
      title: Text(epg ? 'EPG predeterminada (XMLTV)' : 'Lista IPTV M3U'),
      content: TextField(controller: controller, autofocus: true, keyboardType: TextInputType.url,
        decoration: InputDecoration(hintText: epg ? 'Vacío: detección automática' : 'URL de la lista'),
        onSubmitted: (v) => Navigator.pop(ctx, v)),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx), child: Text('Cancelar')),
        FilledButton(onPressed: () => Navigator.pop(ctx, controller.text), child: Text('Guardar')),
      ],
    ));
    controller.dispose();
    if (!mounted) return;
    if (result != null) {
      final value = result.trim();
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(epg ? 'vision_iptv_default_epg' : 'vision_iptv_url', value);
      if (mounted) setState(() { if (epg) { _settingsEpg = value; } else { _settingsUrl = value; } _listsDirty = true; });
    }
    if (mounted) { _playerFocus.requestFocus(); _scheduleResize(); }
  }


  Future<void> _competitionSettings(Set<String> selected,int days)async{
    final prefs=await SharedPreferences.getInstance();
    if(!mounted)return;
    if(selected.isEmpty){await _consultationDialog<int>(builder:(_)=>const _VisionReminderMenu(title:'Selecciona algún deporte primero',rows:[(0,'OK','',Icons.check)]));return;}
    final events=await loadVisionDiscoverSports(ignoreCompetitionFilter:true,selectedSports:selected,horizonDays:days);
    if(!mounted)return;
    final options=<String,Map<String,({String name,int count})>>{};
    final names=<String,String>{};
    for(final e in events){
      final key=_sportKey(e.sport),ck=_sportKey(e.competition);
      names[key]=e.sport;
      final group=options.putIfAbsent(key,()=>{});
      group[ck]=(name:e.competition,count:(group[ck]?.count??0)+1);
    }
    final original=_readIptvMap(prefs.getString(_sportsCompetitionPref));
    final exclusions=<String,Set<String>>{for(final e in original.entries)if(e.value is List)e.key:(e.value as List).whereType<String>().toSet()};
    for(final key in selected){
      options.putIfAbsent(key,()=>{});
      names.putIfAbsent(key,()=>_sportsDefaults.where((s)=>_sportKey(s)==key).firstOrNull??key);
    }
    final keys=options.keys.toList()..sort();
    final saved=await _consultationDialog<bool>(builder:(_)=>_VisionSportsSettingsMenu(
      title:'Competiciones en Discover',subtitle:'Selecciona un deporte para configurar sus competiciones',
      rows:()=>[
        for(final key in keys)_VisionSportsSettingsRow(
          title:names[key]??key,subtitle:'${options[key]!.length} competiciones · ${exclusions[key]?.length??0} excluidas',
          icon:Icons.emoji_events_outlined,
          action:()async{
            final catalogue=options[key]!;
            final hidden=<String>{...?exclusions[key]};
            final visibleKeys=catalogue.keys.toList()..sort();
            final confirmed=await _consultationDialog<bool>(builder:(_)=>_VisionSportsSettingsMenu(
              title:names[key]??key,subtitle:visibleKeys.isEmpty?'No hay competiciones actuales en la EPG.':'Desmarca solo las competiciones que no quieras mostrar.',
              rows:()=>[
                _VisionSportsSettingsRow(title:'Todas las competiciones',checked:hidden.isEmpty,
                  action:()async{if(hidden.isEmpty&&visibleKeys.isNotEmpty){hidden.addAll(visibleKeys);}else{hidden.clear();}}),
                for(final ck in visibleKeys)_VisionSportsSettingsRow(title:catalogue[ck]!.name,subtitle:'${catalogue[ck]!.count} eventos',checked:!hidden.contains(ck),
                  action:()async{if(!hidden.remove(ck))hidden.add(ck);}),
              ],
            ));
            if(confirmed==true){if(hidden.isEmpty){exclusions.remove(key);}else{exclusions[key]=hidden;}}
          },
        ),
      ],
    ));
    if(saved==true){
      await prefs.setString(_sportsCompetitionPref,jsonEncode({for(final e in exclusions.entries)if(e.value.isNotEmpty)e.key:e.value.toList()}));
      visionDiscoverIptvChanged.value++;
    }
  }

  Future<void> _footballSettings() async {
    final prefs=await SharedPreferences.getInstance();
    if(!mounted)return;
    var selected=0;
    while(mounted){
      String key='',dataKey='';
      try{key=await VisionFootballApi.readKey();}catch(_){}
      try{dataKey=await VisionFootballApi.readDataKey();}catch(_){}
      if(!mounted)return;
      final enabled=prefs.getBool(VisionFootballApi.enabledPref)??false;
      final choice=await _consultationDialog<int>(builder:(_)=>_VisionReminderMenu(
        title:'Marcadores de fútbol',subtitle:'API-Football · Football-Data.org · ESPN',initialIndex:selected,submenuIds:const {1,2,3,5,6,7,8,10,11,13},
        rows:[
          (0,'Activar marcadores',enabled?'Sí':'No',Icons.sports_soccer),
          (1,'Clave API-Football',key.isEmpty?'Sin configurar':'Guardada · ••••••••',Icons.key),
          (2,'Comprobar conexión API',VisionFootballApi.quota,Icons.cloud_done),
          (3,'Probar partidos en directo','Una consulta a la API',Icons.scoreboard),
          (4,'Modo de prueba con datos reales',(prefs.getBool(VisionFootballApi.testPref)??false)?'Activado':'Desactivado',Icons.science_outlined),
          (5,'Competiciones favoritas','Centro de resultados · MENÚ prolongado',Icons.emoji_events_outlined),
          (6,'Clave Football-Data.org',dataKey.isEmpty?'Sin configurar':'Guardada · ••••••••',Icons.key),
          (7,'Comprobar Football-Data.org',VisionFootballApi.dataQuota,Icons.cloud_done),
          (8,'Diagnóstico de fichas de partidos','Últimas consultas · sin consumo de API',Icons.info_outline),
          (9,'Activar ESPN',(prefs.getBool(VisionFootballApi.espnPref)??true)?'Sí':'No',Icons.sports_soccer),
          (10,'Diagnóstico ESPN','Historial de consultas · sin consumo de API',Icons.info_outline),
          (11,'Almacenamiento de datos deportivos','Espacio ocupado y limpieza',Icons.storage),
          (12,'Traducir descripciones de incidencias',(prefs.getBool(VisionFootballApi.translateDescriptionsPref)??true)?'Sí':'No',Icons.translate),
          (13,'Avisos de goles',(prefs.getBool(VisionGoalAlerts.enabledPref)??false)?'Activados':'Desactivados',Icons.notifications_active_outlined),
        ]));
      if(choice==null||!mounted)return;
      selected=choice;
      if(choice==0){
        if(!enabled&&key.isEmpty){
          await _consultationDialog<int>(builder:(_)=>const _VisionReminderMenu(title:'Introduce la clave API primero',rows:[(0,'OK','',Icons.check)]));
        }else{
          await prefs.setBool(VisionFootballApi.enabledPref,!enabled);
          visionDiscoverIptvChanged.value++;
        }
      }else if(choice==1){
        final value=await _sportsApiKey('Clave API-Football',key.isNotEmpty);
        if(!mounted)return;
        if(value!=null){
          if(value.isEmpty&&key.isEmpty)continue;
          if(value.isEmpty){
            final confirm=await _consultationDialog<int>(builder:(_)=>const _VisionReminderMenu(title:'Eliminar la clave guardada',subtitle:'Se desactivarán los marcadores.',rows:[(1,'OK','',Icons.check)]));
            if(confirm!=1)continue;
          }
          try{await VisionFootballApi.saveKey(value);visionDiscoverIptvChanged.value++;}
          catch(_){if(mounted)await _consultationDialog<int>(builder:(_)=>const _VisionReminderMenu(title:'No se pudo guardar la clave',subtitle:'Comprueba el formato de la clave API.',rows:[(0,'OK','',Icons.check)]));}
        }
      }else if(choice==6){
        final value=await _sportsApiKey('Clave Football-Data.org',dataKey.isNotEmpty);
        if(!mounted)return;
        if(value!=null){
          if(value.isEmpty&&dataKey.isEmpty)continue;
          if(value.isEmpty){
            final confirm=await _consultationDialog<int>(builder:(_)=>const _VisionReminderMenu(title:'Eliminar clave Football-Data.org',subtitle:'El centro de resultados dejará de estar disponible.',rows:[(1,'OK','',Icons.check)]));
            if(confirm!=1)continue;
          }
          try{await VisionFootballApi.saveDataKey(value);}
          catch(_){if(mounted)await _consultationDialog<int>(builder:(_)=>const _VisionReminderMenu(title:'No se pudo guardar la clave',subtitle:'Comprueba el formato de la clave API.',rows:[(0,'OK','',Icons.check)]));}
        }
      }else if(choice==7){
        final future=VisionFootballApi.diagnoseData();
        await _consultationDialog<int>(builder:(_)=>_VisionSportsDiagnosticMenu(title:'Football-Data.org',result:future));
      }else if(choice==5){
        final initial=await VisionFootballApi.favoriteLeagues();
        if(!mounted)return;
        final chosen=initial.toSet();
        final saved=await _consultationDialog<bool>(builder:(_)=>_VisionSportsSettingsMenu(title:'Competiciones favoritas',subtitle:'Centro de resultados · selecciona al menos una',canSave:()=>chosen.isNotEmpty,rows:()=>[
          for(final e in VisionFootballApi.leagues.entries)_VisionSportsSettingsRow(title:e.value,checked:chosen.contains(e.key),action:()async{if(!chosen.remove(e.key))chosen.add(e.key);}),
        ]));
        if(saved==true)await VisionFootballApi.saveFavoriteLeagues(VisionFootballApi.leagues.keys.where(chosen.contains).toList());
      }else if(choice==4){
        if(key.isEmpty){await _consultationDialog<int>(builder:(_)=>const _VisionReminderMenu(title:'Introduce la clave API primero',rows:[(0,'OK','',Icons.check)]));}
        else{final testing=!(prefs.getBool(VisionFootballApi.testPref)??false);await prefs.setBool(VisionFootballApi.testPref,testing);if(testing)await prefs.setBool(VisionFootballApi.enabledPref,true);visionDiscoverIptvChanged.value++;}
      }else if(choice==9){
        await VisionFootballApi.setEspnEnabled(!(prefs.getBool(VisionFootballApi.espnPref)??true));VisionGoalAlerts.settingsChanged.value++;
      }else if(choice==10){
        await _consultationDialog<int>(builder:(_)=>_VisionSportsDiagnosticMenu(title:'Diagnóstico ESPN',result:Future.value(VisionFootballApi.espnDiagnostic)));
      }else if(choice==13){
        await _goalAlertSettings();
      }else if(choice==12){
        await prefs.setBool(VisionFootballApi.translateDescriptionsPref,!(prefs.getBool(VisionFootballApi.translateDescriptionsPref)??true));
      }else if(choice==11){
        await _footballStorageSettings();
      }else if(choice==2||choice==3||choice==8){
        if(!mounted)return;
        final future=choice==8?Future<String>.value(VisionFootballApi.detailDiagnostic):VisionFootballApi.diagnose(live:choice==3);
        await _consultationDialog<int>(builder:(_)=>_VisionSportsDiagnosticMenu(title:choice==8?'Diagnóstico de fichas de partidos':choice==3?'Partidos de fútbol en directo':'Comprobar conexión API',result:future));
      }
    }
  }

  Future<String?> _sportsApiKey(String title,bool existing)async{
    final controller=TextEditingController();
    _sportsEditingKey=true;
    try{
      return await _consultationDialog<String>(builder:(ctx)=>Dialog(
        backgroundColor:_iptvColors.panel,shape:RoundedRectangleBorder(borderRadius:BorderRadius.circular(10)),
        child:ConstrainedBox(constraints:const BoxConstraints(maxWidth:570),child:Padding(padding:const EdgeInsets.all(16),child:Column(mainAxisSize:MainAxisSize.min,crossAxisAlignment:CrossAxisAlignment.stretch,children:[
          Text(title,style:TextStyle(color:_iptvColors.text,fontSize:20,fontWeight:FontWeight.bold)),
          const SizedBox(height:12),
          TextField(controller:controller,autofocus:true,obscureText:true,autocorrect:false,enableSuggestions:false,textInputAction:TextInputAction.done,
            style:TextStyle(color:_iptvColors.text),decoration:InputDecoration(hintText:existing?'Introduce una nueva clave':'Introduce tu clave',hintStyle:TextStyle(color:_iptvColors.secondary),filled:true,fillColor:_iptvColors.button,focusedBorder:OutlineInputBorder(borderSide:BorderSide(color:_iptvColors.focus,width:2))),
            onSubmitted:(v){if(ModalRoute.of(ctx)?.isCurrent==true)Navigator.pop(ctx,v.trim());}),
          const SizedBox(height:12),
          Wrap(alignment:WrapAlignment.end,spacing:8,children:[
            if(existing)TextButton(style:_iptvDialogButtonStyle,onPressed:()=>Navigator.pop(ctx,''),child:const Text('Eliminar clave')),
            TextButton(style:_iptvDialogButtonStyle,onPressed:()=>Navigator.pop(ctx),child:const Text('Cancelar')),
            TextButton(style:_iptvDialogButtonStyle,onPressed:()=>Navigator.pop(ctx,controller.text.trim()),child:const Text('Guardar')),
          ]),
        ])))));
    }finally{_sportsEditingKey=false;controller.dispose();}
  }

  Future<void> _goalAlertSettings()async{
    final prefs=await SharedPreferences.getInstance();
    var selected=0;
    while(mounted){
      final enabled=prefs.getBool(VisionGoalAlerts.enabledPref)??false;
      final seconds=VisionGoalAlerts.intervalSeconds(prefs),duration=VisionGoalAlerts.durationSeconds(prefs);
      final sound=prefs.getBool(VisionGoalAlerts.soundPref)??false,exclude=prefs.getBool(VisionGoalAlerts.excludePref)??true;
      final leagues=VisionGoalAlerts.selectedLeagues(prefs);
      final soundType=VisionGoalAlerts.soundType(prefs),volume=VisionGoalAlerts.soundVolume(prefs);
      final choice=await _consultationDialog<int>(builder:(_)=>_VisionReminderMenu(title:'Avisos de goles',subtitle:'Pantallas seleccionadas · ESPN · Sin cuota de las otras API',initialIndex:selected,submenuIds:const {1,2,5,7,9,10},rows:[
        (0,'Mostrar avisos',enabled?'Sí':'No',Icons.notifications_active_outlined),
        (1,'Frecuencia de actualización',seconds<60?'$seconds s':'${seconds~/60} min',Icons.timer),
        (2,'Duración en pantalla','$duration s',Icons.visibility),
        (3,'Excluir partido que estoy viendo',exclude?'Sí · Sin spoilers':'No',Icons.shield_outlined),
        (4,'Sonido de aviso',sound?'Sí':'No',Icons.volume_up),
        (5,'Competiciones para los avisos','${leagues.length} seleccionadas',Icons.emoji_events_outlined),
        (6,'Tipo de sonido',soundType=='whistle'?'Silbato de árbitro':'Campanilla',Icons.music_note),
        (7,'Volumen del aviso',const ['Bajo','Medio','Alto'][volume],Icons.volume_down),
        (8,'Probar sonido','Sin consultar ESPN',Icons.play_circle_outline),
        (9,'Mostrar avisos en','${VisionGoalAlerts.selectedScopes(prefs).length} pantallas seleccionadas',Icons.monitor),
        (10,'Diagnóstico de avisos de goles','Historial y motivos de descarte',Icons.bug_report_outlined),
        (11,'Volver','',Icons.arrow_back),
      ]));
      if(choice==null||choice==11||!mounted)return;
      selected=choice;
      if(choice==10){await _goalDiagnosticSettings();continue;}
      if(choice==9){await _goalScopeSettings(prefs);}
      if(choice==0)await prefs.setBool(VisionGoalAlerts.enabledPref,!enabled);
      if(choice==6)await prefs.setString(VisionGoalAlerts.soundTypePref,soundType=='whistle'?'chime':'whistle');
      if(choice==7){final v=await _consultationDialog<int>(builder:(_)=>_VisionReminderMenu(title:'Volumen del aviso',initialIndex:volume,rows:const [(0,'Bajo','Discreto',Icons.volume_down),(1,'Medio','',Icons.volume_up),(2,'Alto','',Icons.volume_up)]));if(v!=null)await prefs.setInt(VisionGoalAlerts.volumePref,v);}
      if(choice==8){final ok=await VisionGoalAlerts.playSound(soundType,volume);if(!ok&&mounted)await _consultationDialog<int>(builder:(_)=>const _VisionReminderMenu(title:'No se pudo reproducir el aviso',subtitle:'Comprueba la salida de audio del dispositivo.',rows:[(0,'Volver','',Icons.arrow_back)]));continue;}
      if(choice==1){
        const values=[30,60,120,180,300];
        final v=await _consultationDialog<int>(builder:(_)=>_VisionReminderMenu(title:'Frecuencia de actualización',subtitle:'Las consultas solo usan ESPN.',initialIndex:values.indexOf(seconds).clamp(0,values.length-1).toInt(),rows:[for(final n in values)(n,n<60?'$n segundos':'${n~/60} min','${3600~/n} consultas/hora por competición activa',Icons.timer)]));
        if(v!=null)await prefs.setInt(VisionGoalAlerts.intervalPref,v);
      }
      if(choice==2){
        const values=[4,6,8,10];
        final v=await _consultationDialog<int>(builder:(_)=>_VisionReminderMenu(title:'Duración del aviso',initialIndex:values.indexOf(duration).clamp(0,values.length-1).toInt(),rows:[for(final n in values)(n,'$n segundos','',Icons.timer)]));
        if(v!=null)await prefs.setInt(VisionGoalAlerts.durationPref,v);
      }
      if(choice==3)await prefs.setBool(VisionGoalAlerts.excludePref,!exclude);
      if(choice==4)await prefs.setBool(VisionGoalAlerts.soundPref,!sound);
      if(choice==5){
        final chosen=leagues.toSet();
        final saved=await _consultationDialog<bool>(builder:(_)=>_VisionSportsSettingsMenu(title:'Competiciones para los avisos',subtitle:'Selecciona las competiciones que deseas monitorizar',rows:()=>[
          for(final entry in VisionFootballApi.espnCodes.entries)_VisionSportsSettingsRow(title:VisionFootballApi.leagues[entry.key]??entry.value,checked:chosen.contains(entry.key),action:()async{if(!chosen.remove(entry.key))chosen.add(entry.key);}),
        ]));
        if(saved==true)await prefs.setStringList(VisionGoalAlerts.leaguesPref,chosen.map((n)=>n.toString()).toList());
      }
      VisionGoalAlerts.settingsChanged.value++;
    }
  }

  Future<void> _goalDiagnosticSettings()async{
    while(mounted){
      final result=Future<String>.value(VisionGoalAlerts.diagnostic);
      final choice=await _consultationDialog<int>(builder:(_)=>_VisionSportsDiagnosticMenu(title:'Diagnóstico de avisos de goles',result:result,actions:const [(1,'Borrar historial'),(2,'Actualizar'),(0,'Cerrar')]));
      if(choice==null||choice==0||!mounted)return;
      if(choice==1){
        final confirmed=await _consultationDialog<int>(builder:(_)=>const _VisionReminderMenu(title:'Borrar historial de avisos',subtitle:'Se reiniciarán también los contadores.',rows:[(0,'Cancelar','',Icons.close),(1,'Borrar','',Icons.delete_outline)]));
        if(confirmed==1)VisionGoalAlerts.clearDiagnostic();
      }
    }
  }

  Future<void> _goalScopeSettings(SharedPreferences prefs)async{
    final entries=VisionGoalAlerts.scopes.entries.toList();
    final selected=VisionGoalAlerts.selectedScopes(prefs);var index=0;
    while(mounted){
      final choice=await _consultationDialog<int>(builder:(_)=>_VisionReminderMenu(title:'Mostrar avisos de goles en',subtitle:'OK para marcar o desmarcar · Los cambios se guardan automáticamente',initialIndex:index,rows:[
        for(var i=0;i<entries.length;i++)(i,entries[i].value,selected.contains(entries[i].key)?'Sí':'No',selected.contains(entries[i].key)?Icons.check_box:Icons.check_box_outline_blank),
        (entries.length,'Volver','',Icons.arrow_back),
      ]));
      if(choice==null||choice==entries.length||!mounted)return;
      index=choice;final key=entries[choice].key;
      if(!selected.remove(key))selected.add(key);
      await prefs.setStringList(VisionGoalAlerts.scopesPref,selected.toList());
      VisionGoalAlerts.settingsChanged.value++;
    }
  }

  Future<void> _footballStorageSettings()async{
    var selected=0;
    String size(int bytes)=>bytes<1024?'$bytes B':bytes<1048576?'${(bytes/1024).toStringAsFixed(1)} KB':'${(bytes/1048576).toStringAsFixed(2)} MB';
    while(mounted){
      final data=await VisionFootballApi.sportsStorage();
      if(!mounted)return;
      final choice=await _consultationDialog<int>(builder:(_)=>_VisionReminderMenu(title:'Almacenamiento de datos deportivos',subtitle:'Total en disco: ${size(data.resultBytes+data.detailBytes+data.calendarBytes)} · No incluye escudos',initialIndex:selected,rows:[
        (0,'Borrar caché de resultados','${data.results} partidos · ${size(data.resultBytes)}',Icons.delete_outline),
        (1,'Borrar caché de fichas ampliadas','${data.details} fichas · ${size(data.detailBytes)}',Icons.delete_outline),
        (2,'Volver','Calendario: ${data.days} días · ${size(data.calendarBytes)}',Icons.arrow_back),
      ]));
      if(choice==null||choice==2||!mounted)return;
      selected=choice;
      final confirm=await _consultationDialog<int>(builder:(_)=>_VisionReminderMenu(title:choice==0?'Borrar resultados y calendario':'Borrar fichas ampliadas',subtitle:'No se modificarán tus claves, listas ni ajustes IPTV.',rows:[(0,'Cancelar','',Icons.close),(1,'Borrar','',Icons.delete_outline)]));
      if(confirm!=1||!mounted)continue;
      try{await VisionFootballApi.clearSportsStorage(results:choice==0);}
      catch(_){if(mounted)await _consultationDialog<int>(builder:(_)=>const _VisionReminderMenu(title:'No se pudo borrar la caché',rows:[(0,'OK','',Icons.check)]));}
    }
  }

  bool _settingOpens(String key) => _settingsSections.contains(key) || const {'sports_today','failover','remote_setup','theme','ts_storage','ts_size','seek_seconds','guide_rows','rec_storage','rec_files','rec_diagnostics','rec_total','rec_provider','rec_before','rec_after','rec_manage','reminder_minutes','reminders','lists','m3u','epg','smb_config'}.contains(key);
  Future<void> _activateSetting() async {
    final key = _settingKeys[_settingsIndex];
    if(key=='guide_rows'){
      final value=await _consultationDialog<int>(builder:(_)=>_VisionReminderMenu(title:'Número de filas visibles',subtitle:'Solo guía EPG normal',initialIndex:_guideRowChoices.indexOf(_guideRows),rows:[for(final n in _guideRowChoices)(n,'$n filas',n==_guideRows?'Actual':'',Icons.view_list),(-1,'Volver','',Icons.arrow_back)]));
      if(value!=null&&_guideRowChoices.contains(value)&&mounted){
        final prefs=await SharedPreferences.getInstance();
        await prefs.setInt('vision_iptv_guide_rows',value);
        if(mounted){setState(()=>_guideRows=value);if(_preview&&!_verticalGuide)_queuePreviewAlignment();}
      }
      return;
    }
    if(key=='sports_today'){
      final prefs=await SharedPreferences.getInstance();
      final options=await _discoverSportOptions(prefs);
      if(!mounted)return;
      final selected=(prefs.getStringList(_sportsPref)??const <String>[]).map(_sportKey).toSet();
      var enabled=prefs.getBool(_sportsEnabledPref)??true;
      var days=_sportsDays(prefs);
      final previousReview=_epgBatchReview;
      _epgBatchReview=true;_sportsSettingsActive=true;
      bool? saved;
      try{
        saved=await _consultationDialog<bool>(builder:(_)=>_VisionSportsSettingsMenu(
          title:'Deportes',subtitle:'Personaliza la fila de deportes de Discover',
          rows:()=>[
            _VisionSportsSettingsRow(title:'Mostrar fila en Discover',checked:enabled,action:()async{enabled=!enabled;}),
            _VisionSportsSettingsRow(title:'Días de programación',subtitle:days==1?'Solo hoy':'$days días (incluido hoy)',icon:Icons.calendar_today,action:()async{
              final choice=await _consultationDialog<int>(builder:(_)=>_VisionReminderMenu(title:'Días de programación',rows:[for(final n in [1,3,5,7])(n,n==1?'Solo hoy':'$n días (incluido hoy)',n==days?'Actual':'',Icons.calendar_today)]));
              if(choice!=null)days=choice;
            }),
            _VisionSportsSettingsRow(title:'Marcadores de fútbol',icon:Icons.scoreboard_outlined,action:_footballSettings),
            _VisionSportsSettingsRow(title:'Competiciones en Discover',icon:Icons.emoji_events_outlined,action:()async{await _competitionSettings(selected,days);}),
            for(final sport in options)_VisionSportsSettingsRow(title:sport,checked:selected.contains(_sportKey(sport)),action:()async{final key=_sportKey(sport);if(!selected.remove(key))selected.add(key);}),
          ],
        ));
      }finally{_epgBatchReview=previousReview;_sportsSettingsActive=false;_sportsBackKey=null;_sportsBackRoute=null;}
      if(saved==true){
        await prefs.setStringList(_sportsPref,options.where((s)=>selected.contains(_sportKey(s))).toList());
        await prefs.setBool(_sportsEnabledPref,enabled);
        await prefs.setInt(_sportsDaysPref,days);
        visionDiscoverIptvChanged.value++;
        if(mounted){setState(()=>_menuStatus='Deportes guardados. Actualiza la EPG si aún no aparecen.');}
      }
      return;
    }
    if(key=='remote_setup'){await _remoteSetup();await _readNativeRemoteState();return;}
    if(key=='theme'){await _editPalette();return;}
    if(key=='failover'){await _openFailoverSettings();return;}

    if(key=='seek_seconds'){
      final value=await _consultationDialog<int>(builder:(_)=>_VisionReminderMenu(title:'Salto de avance y retroceso',subtitle:'Grabaciones, Chase Play y Timeshift',rows:[for(final n in _visionSeekChoices)(n,n>=60?'${n~/60} min${n%60==0?'':' ${n%60} s'}':'$n s',n==_visionSeekSeconds?'Actual':'',Icons.fast_forward),(-1,'Volver','',Icons.arrow_back)]));
      if(value!=null&&value>0&&mounted){final prefs=await SharedPreferences.getInstance();await prefs.setInt('vision_iptv_seek_seconds',value);if(mounted)setState(()=>_visionSeekSeconds=value);}
      return;
    }
    if(key=='auto_boot'||key=='auto_wake'){await _toggleAutoStart(key=='auto_boot');return;}
    if(key=='section_recordings'){await _visionRecorder.initialize();await _visionRecorder.loadAutoRepairTs();final prefs=await SharedPreferences.getInstance();_discoverRecordingEnabled=prefs.getBool(_discoverRecordingPref)??true;if(!mounted)return;}
    if(key=='discover_recordings'){final prefs=await SharedPreferences.getInstance();if(!mounted)return;setState(()=>_discoverRecordingEnabled=!_discoverRecordingEnabled);await prefs.setBool(_discoverRecordingPref,_discoverRecordingEnabled);visionDiscoverIptvChanged.value++;return;}
    if(key=='rec_storage'){
      await _visionRecorder.initialize();if(!mounted)return;
      final choice=await _consultationDialog<int>(builder:(_)=>_VisionReminderMenu(title:'Almacenamiento de grabaciones',subtitle:'Las nuevas grabaciones usarán el destino elegido.',rows:[
        (0,'Almacenamiento local',!_visionRecorder.useSmb?'Actual':'',Icons.storage),
        if(Platform.isAndroid)(1,'Carpeta de red SMB',_visionRecorder.useSmb?'Actual':'Probar lectura y escritura',Icons.folder_shared),
        (-1,'Volver','',Icons.arrow_back)]));
      if(choice!=null&&choice>=0&&mounted){
        try{setState(()=>_menuStatus='Comprobando almacenamiento…');await _visionRecorder.setStorage(choice==1);if(mounted)setState(()=>_menuStatus=choice==1?'SMB correcto · Grabaciones en red':'Grabaciones locales');}
        catch(_){if(mounted)setState(()=>_menuStatus='Error SMB: comprueba servidor, carpeta, permisos y espacio libre');}
      }
      return;
    }
    if(key=='ts_storage'||key=='ts_size'){
      final storage=key=='ts_storage';
      final value=await _consultationDialog<int>(builder:(_)=>_VisionReminderMenu(title:storage?'Almacenamiento Timeshift':'Tamaño máximo del búfer SMB',rows:storage?[(0,'Local','512 MB',Icons.storage),(1,'SMB','Carpeta Timeshift de red',Icons.folder_shared),(-1,'Volver','',Icons.arrow_back)]:[for(final n in _timeshiftSizes)(n,'$n GB',n==_timeshiftGb?'Actual':'',Icons.storage),(-1,'Volver','',Icons.arrow_back)]));
      if(value!=null&&value>=0&&mounted){
        final prefs=await SharedPreferences.getInstance();
        if(storage){await prefs.setBool('vision_iptv_timeshift_smb',value==1);if(mounted)setState(()=>_timeshiftSmb=value==1);}
        else if(value>0){await prefs.setInt('vision_iptv_timeshift_gb',value);if(mounted)setState(()=>_timeshiftGb=value);}
      }
      return;
    }
    if(key=='timeshift'){final prefs=await SharedPreferences.getInstance();if(!mounted)return;setState(()=>_settingsTimeshift=!_settingsTimeshift);await prefs.setBool('vision_iptv_timeshift',_settingsTimeshift);return;}
    if(key=='rec_files'){await _manageRecordingStorage();return;}
    if(key=='rec_diagnostics'){await _showRecordingDiagnostics();return;}
    if(key=='rec_auto_repair'){await _visionRecorder.toggleAutoRepairTs();if(mounted)setState((){});return;}
    if(key=='rec_alarm'){
      final choice=await _consultationDialog<int>(builder:(_)=>_VisionReminderMenu(title:'Permiso para iniciar grabaciones programadas',subtitle:'Permite iniciar grabaciones a su hora incluso con Plezy Vision cerrado o en suspensión.',rows:const [(1,'Conceder permiso','Abrir ajustes del dispositivo',Icons.schedule),(-1,'Volver','',Icons.arrow_back)]));
      if(choice==1){try{await _visionRecorder.alarmSettings();}catch(_){if(mounted)await _consultationDialog<int>(builder:(_)=>_VisionReminderMenu(title:'Permiso de grabaciones',subtitle:'El sistema no ofrece este ajuste',rows:const [(0,'Volver','',Icons.arrow_back)]));}}
      if(mounted)setState(()=>_settingsIndex=_settingsIndex.clamp(0,_settingKeys.length-1).toInt());
      return;
    }
    if(key=='rec_notice'){await _visionRecorder.toggleNotice();if(mounted)setState((){});return;}
    if(key=='rec_total'||key=='rec_provider'){
      final total=key=='rec_total';
      final limit=await _consultationDialog<int>(builder:(_)=>_VisionReminderMenu(title:total?'Grabaciones simultáneas':'Conexiones si no se detectan',rows:[for(final n in [1,2,3,4])(n,'$n',n==(total?_visionRecorder.maxTotal:_visionRecorder.maxProvider)?'Actual':'',Icons.fiber_manual_record),(-1,'Volver','',Icons.arrow_back)]));
      if(limit!=null&&limit>0){await _visionRecorder.limits(total:total?limit:null,perProvider:total?null:limit);if(mounted)setState((){});}
      return;
    }
    if(key=='rec_before'||key=='rec_after'){await _chooseRecMargin(key=='rec_before');return;}
    if(key=='rec_manage'){await _manageRecordings();return;}
    if (key == 'section_backup' && Platform.isAndroid) {
      _externalPicker=true;
      try { await Navigator.of(context).push(MaterialPageRoute(builder:(_)=>const VisionBackupScreen())); }
      finally { _externalPicker=false; if(mounted)_playerFocus.requestFocus(); }
      return;
    }
    if (key == 'section_remote_help') { await _showIptvRemoteHelp(context); return; }
    if (_settingsSections.contains(key)) { setState(() { _settingsSection = key; _settingsIndex = 0; }); _resetSettingsScroll(); return; }
    if (key == 'back') { _closeSettings(); return; }
    if (key == 'reminder_minutes') { await _chooseReminderMinutes(); if(mounted)_playerFocus.requestFocus(); return; }
    if (key == 'reminder_auto') { await _setReminderDefaults(automatic:!_reminderAuto); return; }
    if (key == 'reminders') { await _manageReminders(); return; }
    if (key == 'lists') { await _manageLists(); return; }
    if (key == 'refresh_all') { await _refreshAllLists(_iptvLists(await SharedPreferences.getInstance())); return; }
    if (key == 'epg_updated') return;
    if (key == 'smb_config' || key == 'smb_test' || key == 'smb_backup' || key == 'smb_restore') { await _networkStorageAction(key); return; }
    if (key == 'backup' || key == 'restore') { await _configurationBackup(key == 'restore'); return; }
    if (key == 'banner') { final prefs = await SharedPreferences.getInstance(); if (!mounted) return; setState(() => _bannerSeconds = _bannerChoices[(_bannerChoices.indexOf(_bannerSeconds) + 1) % _bannerChoices.length]); await prefs.setInt('vision_iptv_banner_seconds', _bannerSeconds); return; }
    if (key == 'm3u' || key == 'epg') { await _editSettingsUrl(key == 'epg'); return; }
    if (key == 'refresh') {
      await _refreshGuideWithProgress();
      return;
    }
    final prefs = await SharedPreferences.getInstance();
    if (!mounted || !_settingsOpen) return;
    setState(() {
      _settingsDirty = true;
      switch (key) {
        case 'guide_preview': _showGuidePreview = !_showGuidePreview; break;
        case 'banner_opacity': _bannerOpacity = _bannerOpacity>=100 ? 0 : ((_bannerOpacity~/10+1)*10).clamp(0,100).toInt(); break;
        case 'banner_poster': _showBannerPoster = !_showBannerPoster; break;
        case 'banner_technical': _showBannerTechnical = !_showBannerTechnical; break;
        case 'show_recent': _showRecent = !_showRecent; if(!widget.settingsOnly)_fixGroupVisibility(); break;
        case 'recent_limit': _recentLimit = _recentChoices[(_recentChoices.indexOf(_recentLimit)+1)%_recentChoices.length]; break;
        case 'show_all_groups': _showAllGroups = !_showAllGroups; if(!widget.settingsOnly)_fixGroupVisibility(); break;
        case 'player': _settingsExo = !_settingsExo; break;
        case 'passthrough': _settingsPassthrough = !_settingsPassthrough; break;
        case 'afr': _settingsAfr = !_settingsAfr; break;
        case 'logos': _logoSource = _logoSource == 'epg' ? 'm3u' : 'epg'; break;
        case 'epg_names': _useEpgNames = !_useEpgNames; break;
        case 'quick_start': _quickStartSetting = !_quickStartSetting; break;
        case 'loading_indicator': _showLoadingIndicator = !_showLoadingIndicator; break;
        case 'list_refresh_entry': _listRefreshEntry = !_listRefreshEntry; break;
        case 'epg_refresh_entry': _epgRefreshEntry = !_epgRefreshEntry; break;
        case 'list_refresh_hours': _listRefreshHours = _listRefreshChoices[(_listRefreshChoices.indexOf(_listRefreshHours)+1)%_listRefreshChoices.length]; break;
        case 'epg_refresh_hours': _epgRefreshHours = _epgRefreshChoices[(_epgRefreshChoices.indexOf(_epgRefreshHours)+1)%_epgRefreshChoices.length]; break;
        case 'format': _settingsHls = !_settingsHls; break;
        case 'tunnel': _settingsTunnel = !_settingsTunnel; break;
        case 'buffer': _settingsBuffer = _settingsBuffer == 'minimum' ? 'small' : _settingsBuffer == 'small' ? 'normal' : 'minimum'; break;
      }
      _settingsIndex = _settingsIndex.clamp(0, _settingKeys.length - 1).toInt();
    });
    switch (key) {
      case 'guide_preview': await prefs.setBool('vision_iptv_guide_preview', _showGuidePreview); _scheduleResize(); break;
      case 'banner_opacity': await prefs.setInt('vision_iptv_banner_opacity',_bannerOpacity); break;
      case 'banner_poster': await prefs.setBool('vision_iptv_banner_poster',_showBannerPoster); break;
      case 'banner_technical': await prefs.setBool('vision_iptv_banner_technical',_showBannerTechnical); break;
      case 'show_recent': await prefs.setBool('vision_iptv_show_recent',_showRecent); break;
      case 'recent_limit': await prefs.setInt('vision_iptv_recent_limit',_recentLimit); break;
      case 'show_all_groups': await prefs.setBool('vision_iptv_show_all_groups',_showAllGroups); break;
      case 'player': await prefs.setBool('vision_iptv_exo', _settingsExo); break;
      case 'passthrough': await prefs.setBool('vision_iptv_passthrough', _settingsPassthrough); break;
      case 'afr': await prefs.setBool('vision_iptv_afr', _settingsAfr); break;
      case 'logos': await prefs.setString('vision_iptv_logo_source', _logoSource); _queueRemoteCatalog(); break;
      case 'epg_names': await prefs.setBool('vision_iptv_use_epg_names', _useEpgNames); _queueRemoteCatalog(); break;
      case 'quick_start': await prefs.setBool('vision_iptv_quick_start', _quickStartSetting); break;
      case 'loading_indicator': await prefs.setBool('vision_iptv_show_loading_indicator', _showLoadingIndicator); break;
      case 'list_refresh_entry': await prefs.setBool('vision_iptv_list_refresh_entry',_listRefreshEntry); break;
      case 'epg_refresh_entry': await prefs.setBool('vision_iptv_epg_refresh_entry',_epgRefreshEntry); break;
      case 'list_refresh_hours': await prefs.setInt('vision_iptv_list_refresh_hours',_listRefreshHours); break;
      case 'epg_refresh_hours': await prefs.setInt('vision_iptv_epg_refresh_hours',_epgRefreshHours); break;
      case 'format': await prefs.setBool('vision_iptv_force_hls', _settingsHls); break;
      case 'tunnel': await prefs.setBool('vision_iptv_tunneling', _settingsTunnel); break;
      case 'buffer': await prefs.setString('vision_iptv_buffer', _settingsBuffer); break;
    }
  }

  Future<void> _networkStorageAction(String key) async {
    _externalPicker = true;
    try {
      if (key == 'smb_config') {
        await Navigator.of(context).push(MaterialPageRoute(builder:(_)=>const VisionSmbSettingsScreen()));
        return;
      }
      if(key=='smb_test'){
        if(mounted)setState(()=>_menuStatus='Comprobando conexión SMB…');
        await VisionSmb.test();
        if(mounted)setState(()=>_menuStatus='SMB correcto: lectura y escritura');
        return;
      }
      final prefs=await SharedPreferences.getInstance();
      if(key=='smb_backup'){
        if(_iptvLists(prefs).isEmpty||!mounted)return;
        final name=await _askListField('Nombre de copia (sin .json)','IPTV_backup_4K',isUrl:false);
        if(name==null||!mounted)return;
        final filename='${name.trim()}.json';
        if(!RegExp(r'^[A-Za-z0-9_-]{1,80}$').hasMatch(name.trim()))throw const FormatException('Nombre no válido');
        final exists=await VisionSmb.exists(filename);
        if(!mounted)return;
        if(exists){
          final yes=await showDialog<bool>(context:context,builder:(ctx)=>AlertDialog(title:Text('Sobrescribir copia en red'),content:Text(filename),actions:[TextButton(autofocus:true,onPressed:()=>Navigator.pop(ctx,true),child:Text('OK'))]));
          if(yes!=true||!mounted)return;
        }
        final values=<String,dynamic>{for(final k in prefs.getKeys())if(k.startsWith('vision_iptv_')&&k!='vision_iptv_backup_path')k:prefs.get(k)};
        await VisionSmb.write(filename,Uint8List.fromList(utf8.encode(jsonEncode({'version':1,'settings':values}))),overwrite:exists);
        if(mounted)setState(()=>_menuStatus='Copia SMB guardada: $filename');
        return;
      }
      final files=await VisionSmb.list();
      if(!mounted)return;
      if(files.isEmpty){setState(()=>_menuStatus='No hay copias en el directorio SMB');return;}
      final chosen=await showDialog<String>(context:context,builder:(ctx)=>AlertDialog(title:Text('Restaurar copia desde red'),content:SizedBox(width:480,height:300,child:ListView.builder(itemCount:files.length,itemBuilder:(_,i)=>TextButton(autofocus:i==0,style:_iptvDialogButtonStyle,onPressed:()=>Navigator.pop(ctx,files[i]),child:Text(files[i])))),actions:[TextButton(onPressed:()=>Navigator.pop(ctx),child:Text('Cancelar'))]));
      if(chosen==null||!mounted)return;
      final bytes=await VisionSmb.read(chosen);
      final decoded=jsonDecode(utf8.decode(bytes));
      if(decoded is! Map||decoded['version']!=1||decoded['settings'] is! Map)throw const FormatException('Copia no válida');
      final values=Map<String,dynamic>.from(decoded['settings'] as Map)..remove('vision_iptv_backup_path');
      if(values.isEmpty||values.entries.any((e)=>!e.key.startsWith('vision_iptv_')||!(e.value is String||e.value is bool||e.value is int||e.value is List&&(e.value as List).every((v)=>v is String))))throw const FormatException('Ajustes no válidos');
      if(!mounted)return;
      final yes=await showDialog<bool>(context:context,builder:(ctx)=>AlertDialog(title:Text('Restaurar configuración IPTV'),content:Text('Se sustituirán los ajustes actuales por $chosen.'),actions:[TextButton(autofocus:true,onPressed:()=>Navigator.pop(ctx,true),child:Text('OK'))]));
      if(yes!=true||!mounted)return;
      for(final k in prefs.getKeys().where((k)=>k.startsWith('vision_iptv_')&&k!='vision_iptv_backup_path')){await prefs.remove(k);}
      for(final e in values.entries){final v=e.value;if(v is String){await prefs.setString(e.key,v);}else if(v is bool){await prefs.setBool(e.key,v);}else if(v is int){await prefs.setInt(e.key,v);}else if(v is List){await prefs.setStringList(e.key,v.cast<String>());}}
      visionDiscoverIptvChanged.value++;
      if(mounted)await _exitIptv();
    }catch(e){if(mounted)setState(()=>_menuStatus='Error SMB: ${e is PlatformException?e.message??e.code:e is FormatException?e.message:e.runtimeType}');}
    finally{_externalPicker=false;if(mounted)_playerFocus.requestFocus();}
  }

  Future<File> _iptvBackupFile(SharedPreferences prefs, {required bool restore}) async {
    final saved = prefs.getString('vision_iptv_backup_path');
    final fallback = File('${(await getApplicationDocumentsDirectory()).path}/IPTV_backup.json');
    final external = Platform.isAndroid ? await getExternalStorageDirectory() : null;
    final files = [if (saved != null) File(saved), if (Platform.isAndroid) File('/sdcard/Download/PlezyVision/IPTV_backup.json'), if (external != null) File('${external.path}/IPTV_backup.json'), fallback];
    for (final file in files) {
      try {
        if (restore) { if (await file.exists()) return file; continue; }
        await file.parent.create(recursive: true);
        final probe = File('${file.path}.probe');
        await probe.writeAsString(''); await probe.delete();
        return file;
      } catch (_) {}
    }
    return fallback;
  }

  Future<void> _configurationBackup(bool restore) async {
    _externalPicker = true;
    try {
      final prefs = await SharedPreferences.getInstance();
      if (!restore && _iptvLists(prefs).isEmpty) return;
      final backup = await _iptvBackupFile(prefs, restore: restore);
      if (!restore) {
        if (await backup.exists()) {
          if (!mounted) return;
          final yes = await showDialog<bool>(context: context, builder: (ctx) => AlertDialog(
            backgroundColor: _iptvColors.panel, title: Text('Sobrescribir copia de seguridad'),
            content: Text(backup.path), actions: [
              TextButton(autofocus: true, style: _iptvDialogButtonStyle, onPressed: () => Navigator.pop(ctx,true), child: Text('OK'))]));
          if (yes != true) return;
        }
        final values = <String, dynamic>{for (final key in prefs.getKeys()) if (key.startsWith('vision_iptv_')) key: prefs.get(key)};
        final bytes = Uint8List.fromList(utf8.encode(jsonEncode({'version': 1, 'settings': values})));
        final temp = File('${backup.path}.tmp');
        await temp.writeAsBytes(bytes, flush: true);
        await temp.rename(backup.path);
        await prefs.setString('vision_iptv_backup_path', backup.path);
        if (mounted) setState(() => _menuStatus = 'Copia guardada: ${backup.path}');
        return;
      }
      if (!await backup.exists()) { if (mounted) setState(() => _menuStatus = 'No existe copia de seguridad: ${backup.path}'); return; }
      if (await backup.length() > 10 * 1024 * 1024) throw const FormatException('Invalid backup');
      final bytes = await backup.readAsBytes();
      final decoded = jsonDecode(utf8.decode(bytes));
      if (decoded is! Map || decoded['version'] != 1 || decoded['settings'] is! Map) throw const FormatException('Invalid backup');
      final values = Map<String, dynamic>.from(decoded['settings'] as Map);
      if (values.isEmpty || values.entries.any((e) => !e.key.startsWith('vision_iptv_') ||
          !(e.value is String || e.value is bool || e.value is int || e.value is List && (e.value as List).every((v) => v is String)))) throw const FormatException('Invalid settings');
      if (!mounted) return;
      final yes = await showDialog<bool>(context: context, builder: (ctx) => AlertDialog(
        backgroundColor: _iptvColors.panel, title: Text('Restaurar configuración IPTV'),
        content: Text('Se sustituirán las listas, favoritos y ajustes actuales.'),
        actions: [TextButton(style: _iptvDialogButtonStyle, autofocus: true, onPressed: () => Navigator.pop(ctx, true), child: Text('OK'))]));
      if (yes != true || !mounted) return;
      for (final key in prefs.getKeys().where((k) => k.startsWith('vision_iptv_'))) { await prefs.remove(key); }
      for (final e in values.entries) {
        final v = e.value;
        if (v is String) { await prefs.setString(e.key, v); }
        else if (v is bool) { await prefs.setBool(e.key, v); }
        else if (v is int) { await prefs.setInt(e.key, v); }
        else if (v is List) { await prefs.setStringList(e.key, v.cast<String>()); }
      }
      await prefs.setString('vision_iptv_backup_path', backup.path);
      visionDiscoverIptvChanged.value++;
      if (mounted) await _exitIptv();
    } catch (_) { if (mounted) setState(() => _menuStatus = 'No se pudo completar la copia o restauración'); }
    finally { _externalPicker = false; }
  }

  void _moveSetting(int delta) {
    setState(() => _settingsIndex = (_settingsIndex + delta).clamp(0, _settingKeys.length - 1).toInt());
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_settingsScroll.hasClients) return;
      final p = _settingsScroll.position;
      _settingsScroll.jumpTo((_settingsIndex * 44.0 - p.viewportDimension / 2 + 22).clamp(0.0, p.maxScrollExtent).toDouble());
    });
  }

  Widget _standaloneSettings() {
    return PopScope(
      canPop: _exiting,
      onPopInvokedWithResult: (didPop, _) { if (!didPop && !_exiting && !_dialogBusy) _closeSettings(); },
      child: Scaffold(backgroundColor: _palette.background, body: SafeArea(
        child: Focus(focusNode: _playerFocus, autofocus: true, onKeyEvent: (_, event) {
          if (_dialogBusy) return KeyEventResult.ignored;
          if (_applyingLists || !_settingsOpen) return KeyEventResult.handled;
          final key = event.logicalKey;
          if (key == LogicalKeyboardKey.goBack || key == LogicalKeyboardKey.escape || key == LogicalKeyboardKey.browserBack) {
            if (event is KeyUpEvent) _closeSettings();
            return KeyEventResult.handled;
          }
          if (key == LogicalKeyboardKey.arrowRight) {
            if(event is KeyUpEvent && _settingOpens(_settingKeys[_settingsIndex])) unawaited(_withDialog(_activateSetting));
            return KeyEventResult.handled;
          }
          if (key == LogicalKeyboardKey.select || key == LogicalKeyboardKey.enter) {
            if (event is KeyDownEvent) _settingsSelectDown = true;
            if (event is KeyUpEvent && _settingsSelectDown) { _settingsSelectDown = false; unawaited(_withDialog(_activateSetting)); }
            return KeyEventResult.handled;
          }
          if (event is KeyDownEvent || event is KeyRepeatEvent) {
            if (key == LogicalKeyboardKey.arrowUp || key == LogicalKeyboardKey.arrowDown) {
              _moveSetting(key == LogicalKeyboardKey.arrowDown ? 1 : -1);
              return KeyEventResult.handled;
            }
            if (key == LogicalKeyboardKey.arrowLeft) { _closeSettings(); return KeyEventResult.handled; }
          }
          return KeyEventResult.ignored;
        }, child: Center(child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 820),
          child: Padding(padding: const EdgeInsets.all(20), child: _settingsOpen ? _iptvSettingsPanel() : Center(child: CircularProgressIndicator()))))),
      )),
    );
  }

  Widget _iptvSettingsPanel() {
    final labels = <String, String>{..._settingsSectionLabels,'sports_today':'Deportes','remote_setup':'PlezyVision Remote','ts_storage':'Almacenamiento Timeshift','ts_size':'Tamaño máximo del búfer','seek_seconds':'Salto de avance y retroceso','failover':'Failover automático','auto_boot':'Iniciar al arrancar el dispositivo','auto_wake':'Iniciar al salir de suspensión','theme':'Tema','timeshift':'Timeshift', 'discover_recordings':'Mostrar Grabaciones en Discover','rec_storage':'Carpeta de grabaciones','rec_before':'Margen antes','rec_after':'Margen después','rec_manage':'Gestionar grabaciones','rec_total':'Máximo de grabaciones simultáneas','rec_provider':'Límite si no se detecta','rec_notice':'Avisar al iniciar grabación','rec_alarm':'Permiso para iniciar grabaciones programadas','rec_files':'Gestionar almacenamiento','rec_diagnostics':'Diagnóstico de grabaciones','rec_auto_repair':'Reparar automáticamente índice temporal','reminders':'Gestionar recordatorios','reminder_minutes':'Antelación del aviso','reminder_auto':'Cambio automático de canal', 'guide_preview':'Mostrar vista previa', 'guide_rows':'Filas visibles (EPG normal)', 'banner_opacity':'Transparencia del panel de información', 'banner_poster':'Mostrar póster en panel de información', 'banner_technical':'Mostrar propiedades de vídeo y audio', 'show_recent':'Mostrar canales recientes', 'recent_limit':'Número de canales recientes', 'show_all_groups':'Mostrar Todos los canales', 'loading_indicator':'Mostrar indicador de carga', 'list_refresh_entry':'Actualizar al iniciar TV en vivo','epg_refresh_entry':'Actualizar al iniciar TV en vivo','list_refresh_hours':'Intervalo predeterminado', 'refresh_all':'Actualizar todas las listas','epg_refresh_hours':'Intervalo de actualización','epg_updated':'Última actualización EPG', 'm3u': 'Lista M3U activa', 'epg': 'EPG predeterminada', 'lists': 'Listas IPTV', 'quick_start': 'Inicio rápido en último canal', 'banner': 'Duración barra de información', 'player': 'Reproductor IPTV', 'format': 'Formato', 'tunnel': 'Tunneling', 'buffer': 'Búfer MPV', 'passthrough': 'Audio passthrough', 'afr': 'AFR', 'logos': 'Origen de logotipos', 'epg_names': 'Renombrar canales según EPG', 'backup': 'Guardar copia local', 'restore': 'Restaurar copia local','smb_config':'Configurar servidor SMB','smb_test':'Comprobar conexión SMB','smb_backup':'Guardar copia en red','smb_restore':'Restaurar copia desde red', 'refresh': 'Actualizar programación', 'back': 'Volver al menú'};
    final values = <String, String>{'remote_setup':_nativeRemoteState=='running'?'Activo · 8766':_nativeRemoteState=='enabled'?'Habilitado · sin conexión':_nativeRemoteState=='unknown'&&Platform.isAndroid?'Comprobando…':'Desactivado','ts_storage':_timeshiftSmb?'SMB':'Local','ts_size':'$_timeshiftGb GB','seek_seconds':'$_visionSeekSeconds s','failover':_failoverEnabled?'Sí':'No','auto_boot':_autoBoot?'Sí':'No','auto_wake':_autoWake?'Sí':'No','theme':_palette.name,'timeshift':_settingsTimeshift?'Sí':'No','rec_files':'','rec_diagnostics':'','rec_auto_repair':_visionRecorder.autoRepairTs?'Sí':'No','section_recordings':'REC MPEG-TS','discover_recordings':_discoverRecordingEnabled?'Sí':'No','rec_storage':_visionRecorder.useSmb?'SMB':'Local','rec_before':'${_visionRecorder.before} min','rec_after':'${_visionRecorder.after} min','rec_manage':'${_visionRecorder.jobs.length}','rec_total':'${_visionRecorder.maxTotal}','rec_provider':'${_visionRecorder.maxProvider}','rec_notice':_visionRecorder.notifyStart?'Sí':'No','rec_alarm':_visionRecorder.exactAlarm?'Disponible':'Conceder permiso','section_reminders':'Avisos y cambio de canal','reminder_minutes':_reminderMinutes==0?'Al comenzar':'$_reminderMinutes min','reminder_auto':_reminderAuto?'Sí':'No','reminders':'${_reminders.length}','section_lists':'Listas y grupos', 'section_guide':'EPG y actualización', 'section_appearance':'Aspecto e información', 'section_playback':'Motor y opciones de vídeo/audio', 'section_behavior':'Arranque', 'section_backup':'Guardar y restaurar','section_smb':'SMB2 / SMB3','smb_config':'','smb_test':'','smb_backup':'','smb_restore':'', 'section_remote_help':'Tutorial', 'guide_preview':_showGuidePreview?'Sí':'No', 'guide_rows':'$_guideRows', 'banner_opacity':'${100-_bannerOpacity}%', 'banner_poster':_showBannerPoster?'Sí':'No', 'banner_technical':_showBannerTechnical?'Sí':'No', 'show_recent':_showRecent?'Sí':'No', 'recent_limit':'$_recentLimit', 'show_all_groups':_showAllGroups?'Sí':'No', 'loading_indicator':_showLoadingIndicator ? 'Sí' : 'No', 'list_refresh_entry':_listRefreshEntry?'Sí':'No','epg_refresh_entry':_epgRefreshEntry?'Sí':'No','list_refresh_hours':_refreshLabel(_listRefreshHours), 'refresh_all':'','epg_refresh_hours':_refreshLabel(_epgRefreshHours),'epg_updated':widget.epgUpdatedLabel(), 'm3u': _settingsUrl.isEmpty ? 'Sin configurar' : 'Configurada', 'epg': _settingsEpg.isEmpty ? 'Automática desde M3U' : 'Manual', 'lists': 'Gestionar', 'quick_start': _quickStartSetting ? 'Sí' : 'No', 'banner': _bannerSeconds == 0 ? 'Permanente' : '${_bannerSeconds} s', 'player': _settingsExo ? 'ExoPlayer' : 'MPV', 'format': _settingsHls ? 'HLS' : 'Auto', 'tunnel': _settingsTunnel ? 'Sí' : 'No', 'buffer': _settingsBuffer == 'minimum' ? 'Mínimo (0)' : _settingsBuffer == 'small' ? 'Pequeño' : 'Normal', 'passthrough': _settingsPassthrough ? 'Sí' : 'No', 'afr': _settingsAfr ? 'Sí' : 'No', 'logos': _logoSource == 'epg' ? 'EPG' : 'M3U', 'epg_names': _useEpgNames ? 'Sí' : 'No', 'backup': '', 'restore': '', 'refresh': widget.guideStatus(), 'back': ''};
    final icons = <String, IconData>{'sports_today':Icons.sports_soccer,'remote_setup':Icons.phone_android,'ts_storage':Icons.folder_shared,'ts_size':Icons.storage,'seek_seconds':Icons.fast_forward,'failover':Icons.swap_horiz,'auto_boot':Icons.power_settings_new,'auto_wake':Icons.wb_sunny_outlined,'theme':Icons.palette,'timeshift':Icons.pause_circle_outline,'section_recordings':Icons.fiber_manual_record,'discover_recordings':Icons.video_library,'rec_storage':Icons.folder,'rec_before':Icons.timer,'rec_after':Icons.timer,'rec_manage':Icons.video_library,'rec_total':Icons.fiber_manual_record,'rec_provider':Icons.dns,'rec_notice':Icons.notifications,'rec_alarm':Icons.schedule,'rec_files':Icons.storage,'rec_diagnostics':Icons.description,'rec_auto_repair':Icons.build,'section_reminders':Icons.notifications,'reminder_minutes':Icons.timer,'reminder_auto':Icons.swap_horiz,'reminders':Icons.notifications,'section_lists':Icons.list, 'section_guide':Icons.calendar_today, 'section_appearance':Icons.monitor, 'section_playback':Icons.play_circle_outline, 'section_behavior':Icons.flash_on, 'section_backup':Icons.save,'section_smb':Icons.folder_shared,'smb_config':Icons.settings,'smb_test':Icons.network_check,'smb_backup':Icons.cloud_upload,'smb_restore':Icons.cloud_download, 'section_remote_help':Icons.help_outline, 'guide_preview':Icons.tv, 'guide_rows':Icons.view_list, 'banner_opacity':Icons.opacity, 'banner_poster':Icons.image, 'banner_technical':Icons.info_outline, 'show_recent':Icons.history, 'recent_limit':Icons.format_list_numbered, 'show_all_groups':Icons.list, 'loading_indicator':Icons.hourglass_empty, 'list_refresh_entry':Icons.flash_on,'epg_refresh_entry':Icons.flash_on,'list_refresh_hours':Icons.timer, 'refresh_all':Icons.refresh,'epg_refresh_hours':Icons.timer,'epg_updated':Icons.calendar_today, 'm3u': Icons.list, 'epg': Icons.calendar_today, 'lists': Icons.playlist_add, 'quick_start': Icons.flash_on, 'banner': Icons.timer, 'player': Icons.play_circle_outline, 'format': Icons.video_settings, 'tunnel': Icons.settings_ethernet, 'buffer': Icons.memory, 'passthrough': Icons.volume_up, 'afr': Icons.monitor, 'logos': Icons.image, 'epg_names': Icons.edit, 'backup': Icons.save, 'restore': Icons.folder_open, 'refresh': Icons.refresh, 'back': Icons.arrow_back};
    final keys = _settingKeys;
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(color: _palette.panel, borderRadius: BorderRadius.circular(10)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(_settingsSection == null ? 'Ajustes IPTV' : 'Ajustes IPTV · ${_settingsSectionLabels[_settingsSection]}', style: TextStyle(color: _palette.text, fontSize: 20, fontWeight: FontWeight.bold)),
        SizedBox(height: 8),
        Expanded(child: ListView.builder(controller: _settingsScroll, itemExtent: 44, itemCount: keys.length, itemBuilder: (_, i) {
          final key = keys[i], focused = i == _settingsIndex;
          final fg = focused ? _palette.focusedText : _palette.text;
          return Container(margin: const EdgeInsets.only(bottom: 4), padding: const EdgeInsets.symmetric(horizontal: 12),
            decoration: BoxDecoration(color: focused ? _palette.focus : _palette.button, borderRadius: BorderRadius.circular(7)),
            child: Row(children: [
              Icon(icons[key], size: 19, color: fg),
              SizedBox(width: 10),
              Expanded(child: Text(key == 'back' ? (_settingsSection != null ? 'Volver a ajustes IPTV' : widget.settingsOnly ? 'Salir de ajustes' : labels[key]!) : labels[key]!, maxLines:1,overflow:TextOverflow.ellipsis, style: TextStyle(color: fg, fontSize: 14))),
              Text(values[key] ?? '', style: TextStyle(color: focused ? _palette.focusedText : _palette.secondary, fontSize: 13)),
              SizedBox(width: 8),
              if(_settingOpens(key)) Icon(Icons.chevron_right, color: fg, size: 18) else SizedBox(width:18),
            ]));
        })),
        SizedBox(height: 4),
        Text(_applyingLists ? 'Aplicando listas…' : _listsDirty ? 'Los cambios de listas se aplican al salir de ajustes' : (_settingsSection == null ? 'OK: abrir sección · Atrás: volver al menú' : 'OK: cambiar · Atrás: volver a ajustes'), maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(color: _palette.secondary, fontSize: 12)),
        if (_menuStatus.isNotEmpty) Text(_menuStatus, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(color: _palette.secondary, fontSize: 11)),
      ]),
    );
  }

  Widget _iptvMenu() {
    return Container(width: 224, padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(color: _palette.panel, borderRadius: BorderRadius.circular(10)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Padding(padding: const EdgeInsets.all(8), child: Text('IPTV', style: TextStyle(color: _palette.text, fontSize: 18, fontWeight: FontWeight.bold))),
        Expanded(child: ListView.builder(itemCount: _visibleMenuIndices.length, itemBuilder: (_, row) {
          final i=_visibleMenuIndices[row];
          final focused = !_settingsOpen && i == _menuIndex;
          final foreground = focused ? _palette.focusedText : _palette.text;
          return Container(height: 36, margin: const EdgeInsets.only(bottom: 2),
            padding: const EdgeInsets.symmetric(horizontal: 9),
            decoration: BoxDecoration(color: focused ? _palette.focus : Colors.transparent, borderRadius: BorderRadius.circular(7)),
            child: Row(children: [
              Icon(_menuIcons[i], size: 19, color: foreground),
              SizedBox(width: 9),
              Expanded(child: Text(_menuLabels[i], maxLines: 2, overflow: TextOverflow.ellipsis, style: TextStyle(color: foreground, fontSize: 13))),
              if(i==7&&_visionRecorder.recordingCount>0)Text('● ${_visionRecorder.recordingCount}',style:TextStyle(color:Colors.redAccent,fontSize:12)),
            ]));
        })),
        if (_menuStatus.isNotEmpty) Padding(padding: const EdgeInsets.all(6), child: Text(_menuStatus, maxLines: 3, overflow: TextOverflow.ellipsis, style: TextStyle(color: _iptvColors.secondary, fontSize: 11))),
      ]));
  }
  DateTime get _windowStart {
    final now = DateTime.now();
    return DateTime(now.year, now.month, now.day, now.hour, now.minute < 30 ? 0 : 30).add(Duration(minutes: 30 * _timeShift));
  }
  List<_Programme> _programmes(int index) {
    final start = _windowStart, end = start.add(const Duration(hours: 2));
    List<_Programme> read()=> (_guide[widget.epgId(widget.channels[index])] ?? const <_Programme>[]).where((p) => p.start.isBefore(end) && p.stop.isAfter(start)).toList();
    if(!_editingChannelOrder)return read();
    if(_orderCacheWindow!=start){_orderProgrammeCache.clear();_orderCacheWindow=start;}
    return _orderProgrammeCache.putIfAbsent(index,read);
  }
  Timer? _guidePageTimer;
  void _scheduleGuidePage() {
    _guidePageTimer?.cancel();
    _guidePageTimer = Timer(const Duration(milliseconds: 120), () {
      if (!mounted || _exiting) return;
      final rows = _verticalGuide ? _verticalRows : _visibleIndices;
      final selected = _verticalGuide ? (_verticalChannelIndex ?? _channelIndex) : _highlightIndex;
      final pos = rows.indexOf(selected);
      final start = (pos - 12).clamp(0, rows.length).toInt();
      final end = (start + 28).clamp(0, rows.length).toInt();
      final indices = _verticalGuide ? <int>{_channelIndex,selected, for (var i = start; i < end; i++) rows[i]} : <int>{_channelIndex,_highlightIndex, for (var i = start; i < end; i++) rows[i]};
      if(_showName)indices.add(_bannerIndex);
      unawaited(widget.onGuidePage([for (final i in indices) if (i >= 0 && i < widget.channels.length) widget.channels[i]]));
    });
  }
  void _guideChanged() {
    if (!mounted) return;
    _orderProgrammeCache.clear();
    setState(() {
      if (_verticalGuide) _syncVerticalProgramme();
      if (_preview) {
        final at = _guideAnchor ?? DateTime.now();
        _programmeIndex = _programmes(_highlightIndex).indexWhere((p) => !at.isBefore(p.start) && at.isBefore(p.stop));
      }
      if (_bannerProgramme != null) {
        final old = _bannerProgramme!;
        final entries = _guide[widget.epgId(_bannerChannel)] ?? const <_Programme>[];
        final i = entries.indexWhere((p) => p.start == old.start && p.stop == old.stop);
        _bannerProgramme = i < 0 ? null : entries[i];
      }
    });
    if (_verticalGuide) _scrollVertical(_verticalProgrammesScroll,_verticalProgrammeIndex,_verticalProgrammeExtent);
  }
  void _selectGroup(int index) {
    final visual = _visibleGroupIndices;
    final target = visual[(visual.indexOf(_groupIndex) + (index - _groupIndex)).clamp(0, visual.length - 1).toInt()];
    index = target;
    if (index == _groupIndex) return;
    setState(() { _recentOnly = false; _groupIndex = index.clamp(0, _groups.length - 1).toInt(); final rows = _visibleIndices; if (rows.isNotEmpty) _highlightIndex = rows.first; _programmeIndex = -1; _guideAnchor = null; _timeShift = 0; if (rows.isNotEmpty) _stepProgramme(0); });
    _scrollPreview();
    WidgetsBinding.instance.addPostFrameCallback((_) { if (mounted && _groupScroll.hasClients) { final p = _groupScroll.position; _groupScroll.jumpTo(((_groupIndex - 2) * 38.0 - p.viewportDimension / 2 + 19).clamp(0.0, p.maxScrollExtent).toDouble()); } });
  }
  void _moveRow(int delta, {bool wrap = true}) {
    final rows = _visibleIndices;
    if (rows.isEmpty) return;
    final position = rows.indexOf(_highlightIndex);
    if (!wrap && position >= 0 && (position + delta < 0 || position + delta >= rows.length)) return;
    final now = DateTime.now();
    final selected = _selectedProgramme;
    final current = selected != null ? !now.isBefore(selected.start) && now.isBefore(selected.stop) : _guideAnchor == null && _timeShift == 0;
    final selectedTime = current ? now : (_guideAnchor ?? selected?.start ?? _windowStart);
    setState(() {
      final pos = rows.indexOf(_highlightIndex);
      final row = pos < 0 ? (delta < 0 ? rows.length - 1 : 0) : (pos + delta + rows.length) % rows.length;
      _highlightIndex = rows[row];
      final programmes = _programmes(_highlightIndex);
      _guideAnchor = current ? null : selectedTime;
      _programmeIndex = programmes.indexWhere((p) => !selectedTime.isBefore(p.start) && selectedTime.isBefore(p.stop));
    });
    _scrollPreview();
  }
  bool _isOnAir(_Programme p) { final now=DateTime.now(); return !now.isBefore(p.start)&&now.isBefore(p.stop); }
  Future<void> _confirmGuideSelection() async {
    final p=_programmeHasFocus?_selectedProgramme:null;
    if(p!=null&&!_isOnAir(p)){await _withDialog(_programmeContext);return;}
    await _confirmGuide();
  }
  KeyEventResult _guideOk(KeyEvent event, {required bool vertical}) {
    if(event is KeyDownEvent){
      _guideSelectDown=true;_favoriteLong=false;_favoriteHold?.cancel();
      _favoriteHold=Timer(const Duration(milliseconds:400),(){
        if (!mounted || !_guideSelectDown || _dialogBusy || _settingsOpen || _exiting) return;
        final programme = _programmeHasFocus;
        final channel = vertical ? _verticalGuide && _verticalColumn == 0 && _verticalRows.isNotEmpty : _preview && !_groupFocus && _visibleIndices.isNotEmpty;
        final group = _groupHasFocus;
        if (!programme && !channel && !group) return;
        _favoriteLong = true;
        _blockedGuideOk = event.physicalKey;
        unawaited(_withDialog(group ? _groupContext : programme ? _programmeContext : _channelContext));
      });
    }
    if(event is KeyUpEvent){
      _favoriteHold?.cancel();
      final pressed=_guideSelectDown,long=_favoriteLong;
      _guideSelectDown=false;_favoriteLong=false;
      if(pressed){
        if (!long) {
          if(vertical){unawaited(_confirmVertical());}
          else{unawaited(_confirmGuideSelection());}
        }
      }
    }
    return KeyEventResult.handled;
  }
  Future<void> _confirmGuide() async {
    if (_groupFocus) { if (_toggleGroupHeader()) return; if (_visibleIndices.isNotEmpty) setState(() { _groupFocus = false; _inProgrammes=true; _programmeIndex = -1; _stepProgramme(0); }); return; }
    if (_visibleIndices.isEmpty || _switching) return;
    if (!_tuned) {
      setState(() { _channelIndex = _highlightIndex; _tuned = true; _switching = true; _pendingTuneBanner = true; _showName = false; });
      await _start();
    } else if (_highlightIndex == _channelIndex && !_failed) { _previewMode(false); }
    else { await _switchChannel(_highlightIndex); }
  }
  Timer? _vodLongPressTimer;
  LogicalKeyboardKey? _vodHeldArrow;
  bool _vodLongPressTriggered = false;
  bool _vodCatalogOpening = false;
  int? _vodOriginChannelIndex;
  Future<void> _openVodCatalogFromLiveTv(int initialTab, {int? restoreChannelIndex}) async {
    if (!mounted || _vodCatalogOpening || _exiting || _closing != null) return;
    _vodCatalogOpening = true;
    _vodLongPressTimer?.cancel();
    _vodLongPressTimer = null;
    try {
      // Let an in-flight channel tune finish before retiring its native owner.
      for (var attempt = 0; attempt < 60 && _switching; attempt++) {
        await Future<void>.delayed(const Duration(milliseconds: 100));
        if (!mounted || _exiting) return;
      }
      if (!mounted || _exiting || _closing != null) return;
      // The initial KeyDown zaps immediately. When the hold is recognized,
      // restore the channel that was active before that provisional zap.
      if (restoreChannelIndex != null &&
          restoreChannelIndex >= 0 &&
          restoreChannelIndex < widget.channels.length &&
          _channelIndex != restoreChannelIndex) {
        await _switchChannel(restoreChannelIndex);
        for (var attempt = 0; attempt < 60 && _switching; attempt++) {
          await Future<void>.delayed(const Duration(milliseconds: 100));
          if (!mounted || _exiting) return;
        }
      }
      if (!mounted || _exiting || _closing != null || _switching) return;
      if (_tsBuffer != null && !await _tsEndForOtherPlayback()) return;
      setState(() {
        _switching = true;
        _ready = false;
        _showName = false;
        _showChannels = false;
      });
      // Dispose the real native player before opening the catalogue.
      await _close();
      if (!mounted || _exiting) return;
      await Navigator.of(context).push<void>(
        MaterialPageRoute<void>(
          builder: (_) => IptvVodScreen(initialTab: initialTab),
        ),
      );
      if (!mounted || _exiting) return;
      // Recreate playback on the same logical channel, fullscreen.
      _closing = null;
      _backgroundRelease = null;
      _switching = true;
      _sourceOpening = false;
      _sourceFailurePending = false;
      _sharedTransition = false;
      _sharedWaiting = false;
      _attemptedSources.clear();
      _sourceCycleAfterSuccess = false;
      _startup..reset()..start();
      setState(() {
        _tuned = true;
        _preview = false;
        _ready = false;
        _failed = false;
        _technical = '';
        _compactTechnical = '';
        _statsAttempts = 0;
        _showName = false;
      });
      await _start();
      if (mounted && !_exiting && _closing == null) {
        _scheduleResize();
        _playerFocus.requestFocus();
      }
    } finally {
      _vodLongPressTimer?.cancel();
      _vodLongPressTimer = null;
      _vodHeldArrow = null;
      _vodOriginChannelIndex = null;
      _vodLongPressTriggered = false;
      _vodCatalogOpening = false;
      if (mounted && !_exiting && _closing == null) _playerFocus.requestFocus();
    }
  }

  final _playerFocus = FocusNode();
  final _previewScroll = ScrollController();
  final _groupScroll = ScrollController();
  Timer? _clockTimer;
  bool _technicalVisible = false;
  _Programme? get _currentProgramme {
    final now = DateTime.now();
    for (final p in _guide[widget.epgId(_channel)] ?? const <_Programme>[]) {
      if (!now.isBefore(p.start) && now.isBefore(p.stop)) return p;
    }
    return null;
  }
  _Programme? get _nextProgramme {
    final now = DateTime.now();
    for (final p in _guide[widget.epgId(_channel)] ?? const <_Programme>[]) {
      if (p.start.isAfter(now)) return p;
    }
    return null;
  }
  String _clock(DateTime date) {
    final d = date.toLocal();
    return '${d.hour.toString().padLeft(2, '0')}:${d.minute.toString().padLeft(2, '0')}';
  }
  void _previewMode(bool value) {
    if(value)unawaited(_pipVisible(false));
    if (_zooming || value == _preview) return;
    if(_tsBuffer!=null){_tsHidePanel();_finishPreview(value);return;}
    if (_showGuidePreview && _player != null && _ready && !_failed && !_switching) { unawaited(_animatePreview(value)); return; }
    _finishPreview(value);
  }

  void _finishPreview(bool value) {
    _cancelProgrammeHold();
    _timer?.cancel();
    final showTune = !value && _pendingTuneBanner;
    if (showTune) _pendingTuneBanner = false;
    setState(() { _zooming = false; _zoomRect = null; _bannerProgramme = null; _bannerChannelId=null; _preview = value; _menuOpen = false; _showChannels = false; _highlightIndex = _channelIndex; _programmeIndex = -1; _inProgrammes = true; _timeShift = 0; _groupFocus = false; _showName = showTune; if(value)_restoreTuneContext(); if (!_visibleIndices.contains(_channelIndex)) { _recentOnly = false; _groupIndex = _groups.indexOf(_fallbackGroup).clamp(0,_groups.length-1).toInt(); } if (value) _stepProgramme(0); });
    _scheduleResize();
    unawaited(_pipVisible(!value));
    if (value) {
      _timer?.cancel();
      _scrollPreview();
    } else { _scheduleGuidePage(); if (_ready) unawaited(widget.onFullscreen(_channel)); if (showTune) _hideLater(); }
    _playerFocus.requestFocus();
  }
  Future<void> _animatePreview(bool value) async {
    final box = _videoKey.currentContext?.findRenderObject();
    if (box is! RenderBox || !box.hasSize) { _finishPreview(value); return; }
    final size = MediaQuery.sizeOf(context);
    final full = Offset.zero & size;
    const small = Rect.fromLTWH(20, 16, 288, 162);
    final start = _preview ? small : full, end = value ? small : full;
    final dpr = MediaQuery.devicePixelRatioOf(context);
    final player = _player;
    final channel = MethodChannel(player is PlayerAndroid ? 'com.plezy/exo_player' : 'com.plezy/mpv_player');
    final generation = ++_zoomGeneration;
    _timer?.cancel();
    setState(() { _zooming = true; _zoomRect = start; _showName = false; });
    final clock = Stopwatch()..start();
    try {
      while (mounted && !_exiting && generation == _zoomGeneration) {
        final t = (clock.elapsedMilliseconds / 250).clamp(0.0, 1.0).toDouble();
        final rect = Rect.lerp(start, end, Curves.easeInOut.transform(t))!;
        setState(() => _zoomRect = rect);
        await channel.invokeMethod('setIptvBounds', {'left': (rect.left * dpr).round(), 'top': (rect.top * dpr).round(), 'width': (rect.width * dpr).round(), 'height': (rect.height * dpr).round()});
        if (t >= 1) break;
        await Future<void>.delayed(const Duration(milliseconds: 20));
      }
    } catch (_) {
      // Fall back to the normal instant resize if the native backend rejects intermediate bounds.
    }
    if (mounted && !_exiting && generation == _zoomGeneration) _finishPreview(value);
  }

  void _alignPreviewRows(int index){
    if(!_preview||_verticalGuide||_settingsOpen||!_previewScroll.hasClients||_previewRowExtent<=0)return;
    final p=_previewScroll.position;
    if(!p.hasContentDimensions)return;
    final maxFirst=(_visibleIndices.length-_guideRows).clamp(0,_visibleIndices.length).toInt();
    var first=(p.pixels/_previewRowExtent).round().clamp(0,maxFirst).toInt();
    if(index>=0){
      if(index<first)first=index;
      if(index>=first+_guideRows)first=index-_guideRows+1;
    }
    final target=(first.clamp(0,maxFirst)*_previewRowExtent).clamp(0.0,p.maxScrollExtent).toDouble();
    if((p.pixels-target).abs()>.01)_previewScroll.jumpTo(target);
  }

  void _queuePreviewAlignment(){
    if(_previewAlignPending)return;
    _previewAlignPending=true;
    WidgetsBinding.instance.addPostFrameCallback((_){
      _previewAlignPending=false;
      if(!mounted)return;
      _alignPreviewRows(_editingChannelOrder&&!_orderVertical?_orderPosition:_visibleIndices.indexOf(_highlightIndex));
    });
  }

  void _scrollPreview() {
    _scheduleGuidePage();
    _queuePreviewAlignment();
  }
  Future<void> _withDialog(Future<void> Function() action) async {
    if (_dialogBusy) return;
    _cancelProgrammeHold();
    _dialogBusy = true;
    _backHold?.cancel(); _backHold = null;
    _favoriteHold?.cancel(); _guideSelectDown = false;
    try { await action(); }
    finally {
      await Future<void>.delayed(const Duration(milliseconds: 300));
      _dialogBusy = false;
      if (mounted) {
        _playerFocus.requestFocus();
        if (_idleClosing) {
          _idleClosing = false;
          _returnFromConsultation();
        }
      }
    }
  }

  Future<void> _renameChannel(_Channel c) async {
    c=_identityChannel(c);
    final controller = TextEditingController(text: _name(c));
    final value = await showDialog<String>(context: context, builder: (ctx) => AlertDialog(
      backgroundColor: _iptvColors.panel, title: Text('Renombrar canal'),
      content: TextField(controller: controller, autofocus: true, onSubmitted: (v) => Navigator.pop(ctx, v)),
      actions: [TextButton(style: _iptvDialogButtonStyle, onPressed: () => Navigator.pop(ctx), child: Text('Cancelar')),
        TextButton(style: _iptvDialogButtonStyle, onPressed: () => Navigator.pop(ctx, ''), child: Text('Nombre original')),
        TextButton(style: _iptvDialogButtonStyle, onPressed: () => Navigator.pop(ctx, controller.text), child: Text('Guardar'))]));
    unawaited(Future<void>.delayed(const Duration(milliseconds: 350), controller.dispose));
    if (value == null || !mounted) return;
    final names = Map<String, dynamic>.from(widget.custom['names'] as Map? ?? {});
    if (value.trim().isEmpty || value.trim() == c.name) { names.remove(c.favoriteId); } else { names[c.favoriteId] = value.trim(); }
    setState(() => widget.custom['names'] = names);
    await _saveCustom();
  }

  Future<void> _chooseLogo(_Channel c) async {
    c=_identityChannel(c);
    final choice = await showDialog<String>(context: context, builder: (ctx) => AlertDialog(
      backgroundColor: _iptvColors.panel, title: Text('Origen del logotipo'),
      actions: [for (final entry in const {'': 'Predeterminado', 'epg': 'EPG', 'm3u': 'Lista M3U'}.entries)
        TextButton(style: _iptvDialogButtonStyle, onPressed: () => Navigator.pop(ctx, entry.key), child: Text(entry.value))]));
    if (choice == null || !mounted) return;
    final logos = Map<String, dynamic>.from(widget.custom['logos'] as Map? ?? {});
    if (choice.isEmpty) { logos.remove(c.favoriteId); } else { logos[c.favoriteId] = choice; }
    setState(() => widget.custom['logos'] = logos);
    await _saveCustom();
  }

  Future<void> _toggleGuideFavorite(_Channel c) async {
    final vertical = _verticalGuide;
    final previous = vertical ? _verticalRows : _visibleIndices;
    final position = previous.indexOf(vertical ? _verticalSelected : _highlightIndex);
    await widget.onFavorite(c);
    if (!mounted) return;
    setState(() {
      final rows = vertical ? _verticalRows : _visibleIndices;
      if (vertical) { if (rows.isNotEmpty && !rows.contains(_verticalSelected)) { _verticalChannelIndex=rows[position.clamp(0,rows.length-1).toInt()]; _syncVerticalProgramme(reset:true); } } else if (rows.isNotEmpty && !rows.contains(_highlightIndex)) {
        _highlightIndex = rows[position.clamp(0, rows.length - 1).toInt()];
        _stepProgramme(0);
      }
    });
    if (vertical) { _scrollVerticalBoth(); _scheduleGuidePage(); } else { _scrollPreview(); }
  }

  Future<List<int>?> _editOrder(String title,List<String> names,{int initial=0,List<String>? logos,List<int>? reset,Set<int>? linked}) async {
    if(names.length<2)return null;
    return _consultationDialog<List<int>>(builder:(_)=>_IptvBatchDialog(title:title,names:names,logos:logos,initial:initial,reset:reset,linked:linked,cyclic:linked!=null));
  }
  Future<void> _orderGroups(String source,List<String> available) async {
    final map=Map<String,dynamic>.from(widget.custom['groupOrder'] as Map? ?? {});
    final names=_mergeIptvOrder((map[source] as List?)?.whereType<String>()??const <String>[],available);
    final order=await _editOrder('Ordenar grupos · ${_sourceLabels[source]??'Lista IPTV'}',names,reset:[for(final g in available)names.indexOf(g)]);
    if(order==null||!mounted)return;
    map[source]=[for(final i in order)names[i],...(map[source] as List? ?? []).whereType<String>().where((g)=>!names.contains(g))];
    final current=_selectedGroup;
    setState((){widget.custom['groupOrder']=map;_rebuildChannelIndices();_groupIndex=_groups.indexOf(current).clamp(0,_groups.length-1).toInt();});
    await _saveCustom();
    if(!widget.settingsOnly){_scrollGroup();if(_verticalGuide)_scrollVerticalGroups();}
  }
  bool _editingGroupOrder=false,_groupOrderPicked=false,_groupOrderOkDown=false,_groupOrderBackDown=false;
  String? _groupOrderSource,_groupOrderPreviewKey;
  List<String> _groupOrderNames=[];
  int _groupOrderPosition=0;
  bool _groupOrderDirty=false;
  Timer? _groupOrderSaveTimer;
  String get _groupOrderHint=>_groupOrderPicked?'↑ ↓ Mover · ← Inicio · → Final · OK Soltar · ATRÁS Salir':'↑ ↓ Elegir · OK Mover · ATRÁS Salir';
  void _beginGroupOrder(String key){
    if(_preparingCatalog)return;
    final parts=_groupParts(key);
    if(parts==null)return;
    final source=parts[0] as String;
    final names=List<String>.of(_sourceGroups[source]??const <String>[]);
    if(names.length<2)return;
    final pos=names.indexOf(parts[1] as String? ?? '');
    final current=_selectedGroup;
    setState((){
      _editingGroupOrder=true;_groupOrderPicked=true;_groupOrderOkDown=false;_groupOrderBackDown=false;_groupOrderDirty=false;
      _groupOrderSource=source;_groupOrderPreviewKey=current;_groupOrderNames=names;_groupOrderPosition=pos<0?0:pos;
      _expandedSources.add(source);_groupTree=null;
      _groupIndex=_groups.indexOf(current).clamp(0,_groups.length-1).toInt();
      _focusGroupOrder();
    });
    _playerFocus.requestFocus();
    _scrollGroupOrder();
  }
  void _focusGroupOrder(){
    final key=_groupKey(_groupOrderSource!,_groupOrderNames[_groupOrderPosition]);
    if(_verticalGuide){_verticalColumn=-1;_verticalGroupFocus=key;}
    else{_groupFocus=true;_menuOpen=false;_groupIndex=_groups.indexOf(key).clamp(0,_groups.length-1).toInt();}
  }
  void _scrollGroupOrder(){if(_verticalGuide){_scrollVerticalGroups();}else{_scrollGroup();}}
  void _persistGroupOrder(){
    _groupOrderSaveTimer?.cancel();
    if(!_groupOrderDirty)return;
    _groupOrderDirty=false;
    final source=_groupOrderSource!;
    final map=Map<String,dynamic>.from(widget.custom['groupOrder'] as Map? ?? {});
    final names=_groupOrderNames.toSet();
    map[source]=[..._groupOrderNames,...(map[source] as List? ?? []).whereType<String>().where((g)=>!names.contains(g))];
    widget.custom['groupOrder']=map;
    widget.custom['expanded']=_expandedSources.toList();
    unawaited(_saveCustom());
  }
  void _applyGroupOrder(){
    if(!_editingGroupOrder)return;
    _persistGroupOrder();
    _editingGroupOrder=false;_groupOrderPicked=false;_groupOrderOkDown=false;_groupOrderBackDown=false;
    _groupOrderNames=[];_groupOrderSource=null;_groupOrderPreviewKey=null;
  }
  void _finishGroupOrder(){
    if(!_editingGroupOrder)return;
    setState(_applyGroupOrder);
    _lastInteraction=DateTime.now();
    if(_verticalGuide){_chooseVerticalGroup(focusOnly:true);_scrollVerticalGroups();}
    else{
      setState((){final rows=_visibleIndices;if(rows.isNotEmpty&&!rows.contains(_highlightIndex))_highlightIndex=rows.first;_programmeIndex=-1;_guideAnchor=null;_timeShift=0;if(rows.isNotEmpty)_stepProgramme(0);});
      _scrollPreview();_scrollGroup();
    }
    _playerFocus.requestFocus();
  }
  void _stepGroupOrder(int delta,{bool edge=false}){
    if(_groupOrderNames.length<2||edge&&!_groupOrderPicked)return;
    final next=edge?(delta<0?0:_groupOrderNames.length-1):(_groupOrderPosition+delta+_groupOrderNames.length)%_groupOrderNames.length;
    if(next==_groupOrderPosition)return;
    setState((){
      if(_groupOrderPicked){
        _groupOrderNames.insert(next,_groupOrderNames.removeAt(_groupOrderPosition));
        _sourceGroups[_groupOrderSource!]=List<String>.of(_groupOrderNames);
        _groupTree=null;_groupOrderDirty=true;
      }
      _groupOrderPosition=next;_focusGroupOrder();
    });
    if(_groupOrderPicked){
      _groupOrderSaveTimer?.cancel();
      _groupOrderSaveTimer=Timer(const Duration(milliseconds:900),(){if(mounted&&_editingGroupOrder)_persistGroupOrder();});
    }
    _scrollGroupOrder();
  }
  KeyEventResult _groupOrderKey(KeyEvent event){
    final k=event.logicalKey;
    if(k==LogicalKeyboardKey.goBack||k==LogicalKeyboardKey.escape||k==LogicalKeyboardKey.browserBack||k==LogicalKeyboardKey.contextMenu){
      if(event is KeyDownEvent)_groupOrderBackDown=true;
      if(event is KeyUpEvent&&_groupOrderBackDown)_finishGroupOrder();
    }else if(k==LogicalKeyboardKey.select||k==LogicalKeyboardKey.enter||k==LogicalKeyboardKey.numpadEnter||k==LogicalKeyboardKey.space){
      if(event is KeyDownEvent)_groupOrderOkDown=true;
      if(event is KeyUpEvent&&_groupOrderOkDown){if(_groupOrderPicked)_persistGroupOrder();setState((){_groupOrderOkDown=false;_groupOrderPicked=!_groupOrderPicked;});}
    }else if(k==LogicalKeyboardKey.arrowUp||k==LogicalKeyboardKey.arrowDown){
      if(event is KeyDownEvent||event is KeyRepeatEvent)_stepGroupOrder(k==LogicalKeyboardKey.arrowDown?1:-1);
    }else if(k==LogicalKeyboardKey.arrowLeft||k==LogicalKeyboardKey.arrowRight){
      if(event is KeyDownEvent)_stepGroupOrder(k==LogicalKeyboardKey.arrowRight?1:-1,edge:true);
    }
    return KeyEventResult.handled;
  }
  Future<void> _batchFavorites(String key) async {
    final rows=key=='Favoritos'?[for(final id in widget.favoriteOrder())if(_channelIndices.containsKey(id))_channelIndices[id]!]:(_groupRows[key]??const <int>[]);
    final channels=[for(final i in rows)widget.channels[i]];
    if(channels.isEmpty)return;
    final selected=await _consultationDialog<List<int>>(builder:(_)=>_IptvBatchDialog(title:'Gestionar favoritos · ${_groupLabel(key)}',names:[for(final c in channels)_name(c)],logos:[for(final c in channels)_logo(c)],selected:{for(var i=0;i<channels.length;i++)if(widget.isFavorite(channels[i]))i}));
    if(selected==null||!mounted)return;
    await widget.onBulkFavorites(channels.map((c)=>c.favoriteId).toSet(),{for(final i in selected)channels[i].favoriteId});
    if(!mounted)return;
    setState((){
      final rows=_visibleIndices;if(rows.isNotEmpty&&!rows.contains(_highlightIndex))_highlightIndex=rows.contains(_channelIndex)?_channelIndex:rows.first;
      if(_verticalGuide){final vr=_verticalRows;if(vr.isNotEmpty&&!vr.contains(_verticalSelected))_verticalChannelIndex=vr.first;_syncVerticalProgramme(reset:true);}
      if(rows.isNotEmpty)_stepProgramme(0);
    });
    _scheduleGuidePage();_scrollPreview();if(_verticalGuide)_scrollVerticalBoth();
  }
  bool _editingChannelOrder=false,_channelOrderPicked=false,_channelOrderOkDown=false,_channelOrderBackDown=false;
  bool _orderVertical=false,_orderDirty=false;
  List<int> _orderRows=[],_orderOriginalRows=[];
  int _orderPosition=0;
  Timer? _orderSaveTimer;
  bool _orderScrollPending=false;
  final Map<int,List<_Programme>> _orderProgrammeCache={};
  DateTime? _orderCacheWindow;
  String get _channelOrderHint=>_channelOrderPicked?'↑ ↓ Mover · ← Inicio · → Final · OK Soltar · ATRÁS Salir':'↑ ↓ Elegir · OK Mover · ATRÁS Salir';
  Future<void> _moveChannel(_Channel c) async {
    if(_preparingCatalog)return;
    final vertical=_verticalGuide;
    final rows=vertical?_verticalRows:_visibleIndices;
    if((vertical?_verticalGroupKey=='Últimos canales':_recentOnly)||rows.length<2)return;
    final index=widget.channels.indexOf(c),pos=rows.indexOf(index);
    if(pos<0)return;
    _favoriteHold?.cancel();_cancelProgrammeHold();
    _pendingChannelWrap=null;
    setState((){
      _orderRows=List<int>.of(rows);_orderOriginalRows=List<int>.of(rows);_orderPosition=pos;_orderDirty=false;
      _orderProgrammeCache.clear();_orderCacheWindow=null;
      _editingChannelOrder=true;_channelOrderPicked=true;_channelOrderOkDown=false;_channelOrderBackDown=false;_orderVertical=vertical;_fastScroll=false;
      if(vertical){_verticalColumn=0;_verticalChannelIndex=index;_syncVerticalProgramme(reset:true);}
      else{_menuOpen=false;_groupFocus=false;_inProgrammes=true;_highlightIndex=index;_stepProgramme(0);}
    });
    _playerFocus.requestFocus();
    _scrollOrderRows();
    _scheduleGuidePage();
  }
  bool get _orderingFavorites=>_orderVertical?_verticalGroupKey=='Favoritos':_selectedGroup=='Favoritos'&&!_recentOnly;
  void _persistChannelOrder(){
    _orderSaveTimer?.cancel();
    if(!_orderDirty)return;
    _orderDirty=false;
    if(_orderingFavorites){
      unawaited(widget.onFavoriteOrder([for(final i in _orderRows)widget.channels[i].favoriteId]));
    }else{
      final ids=[for(final c in widget.channels)c.favoriteId];
      for(var i=0;i<_orderRows.length;i++){ids[_orderOriginalRows[i]]=widget.channels[_orderRows[i]].favoriteId;}
      final idSet=ids.toSet();
      widget.custom['order']=[...ids,...(widget.custom['order'] as List? ?? []).whereType<String>().where((id)=>!idSet.contains(id))];
      unawaited(_saveCustom());
    }
  }
  void _applyChannelOrder(){
    if(!_editingChannelOrder)return;
    _persistChannelOrder();
    if(!_orderingFavorites){
      final playing=_channel,highlighted=widget.channels[_highlightIndex],verticalSelected=widget.channels[_verticalSelected];
      final group=_selectedGroup;
      final ordered=[for(final i in _orderRows)widget.channels[i]];
      for(var i=0;i<_orderOriginalRows.length;i++){widget.channels[_orderOriginalRows[i]]=ordered[i];}
      _rebuildChannelIndices();
      _channelIndex=widget.channels.indexOf(playing);
      _highlightIndex=widget.channels.indexOf(highlighted);
      if(_verticalChannelIndex!=null)_verticalChannelIndex=widget.channels.indexOf(verticalSelected);
      _groupIndex=_groups.indexOf(group).clamp(0,_groups.length-1).toInt();
    }
    _editingChannelOrder=false;_channelOrderPicked=false;_channelOrderOkDown=false;_channelOrderBackDown=false;_fastScroll=false;
    _orderRows=[];_orderOriginalRows=[];_orderProgrammeCache.clear();_orderCacheWindow=null;
  }
  void _finishChannelOrder(){
    if(!_editingChannelOrder)return;
    setState(_applyChannelOrder);
    _lastInteraction=DateTime.now();
    _playerFocus.requestFocus();
    _scheduleGuidePage();
  }
  void _scrollOrderRows(){
    if(_orderScrollPending)return;
    _orderScrollPending=true;
    WidgetsBinding.instance.addPostFrameCallback((_){
      _orderScrollPending=false;
      if(!mounted||!_editingChannelOrder)return;
      if(!_orderVertical){_alignPreviewRows(_orderPosition);return;}
      final controller=_verticalChannelsScroll;
      final extent=_verticalChannelExtent;
      if(!controller.hasClients)return;
      final p=controller.position;
      final target=(_orderPosition*extent-p.viewportDimension/2+extent/2).clamp(0.0,p.maxScrollExtent).toDouble();
      if((p.pixels-target).abs()>.5)controller.jumpTo(target);
    });
  }
  void _stepChannelOrder(int delta,{bool edge=false}){
    if(_orderRows.length<2||edge&&!_channelOrderPicked)return;
    final next=edge?(delta<0?0:_orderRows.length-1):(_orderPosition+delta+_orderRows.length)%_orderRows.length;
    if(next==_orderPosition)return;
    final picked=_channelOrderPicked;
    setState((){
      if(picked){_orderRows.insert(next,_orderRows.removeAt(_orderPosition));_orderDirty=true;}
      _orderPosition=next;
      if(!picked){
        if(_orderVertical){_verticalChannelIndex=_orderRows[next];_verticalProgrammeStart=null;_syncVerticalProgramme(reset:true);}
        else{_highlightIndex=_orderRows[next];final at=_guideAnchor??DateTime.now();_programmeIndex=_programmes(_highlightIndex).indexWhere((p)=>!at.isBefore(p.start)&&at.isBefore(p.stop));}
      }
    });
    if(picked){
      _orderSaveTimer?.cancel();
      _orderSaveTimer=Timer(const Duration(milliseconds:900),(){if(mounted&&_editingChannelOrder)_persistChannelOrder();});
    }else if(_orderVertical){_scrollVertical(_verticalProgrammesScroll,_verticalProgrammeIndex,_verticalProgrammeExtent);}
    _scrollOrderRows();
    _scheduleGuidePage();
  }
  KeyEventResult _channelOrderKey(KeyEvent event){
    final k=event.logicalKey;
    final back=k==LogicalKeyboardKey.goBack||k==LogicalKeyboardKey.escape||k==LogicalKeyboardKey.browserBack||k==LogicalKeyboardKey.contextMenu;
    if(back){
      if(event is KeyDownEvent)_channelOrderBackDown=true;
      if(event is KeyUpEvent&&_channelOrderBackDown)_finishChannelOrder();
      return KeyEventResult.handled;
    }
    if(k==LogicalKeyboardKey.select||k==LogicalKeyboardKey.enter||k==LogicalKeyboardKey.numpadEnter||k==LogicalKeyboardKey.space){
      if(event is KeyDownEvent)_channelOrderOkDown=true;
      if(event is KeyUpEvent&&_channelOrderOkDown){
        if(_channelOrderPicked)_persistChannelOrder();
        setState((){_channelOrderOkDown=false;_channelOrderPicked=!_channelOrderPicked;});
      }
      return KeyEventResult.handled;
    }
    if(k==LogicalKeyboardKey.arrowUp||k==LogicalKeyboardKey.arrowDown){
      if(event is KeyDownEvent||event is KeyRepeatEvent)_stepChannelOrder(k==LogicalKeyboardKey.arrowDown?1:-1);
      return KeyEventResult.handled;
    }
    if(k==LogicalKeyboardKey.arrowLeft||k==LogicalKeyboardKey.arrowRight){
      if(event is KeyDownEvent)_stepChannelOrder(k==LogicalKeyboardKey.arrowRight?1:-1,edge:true);
      return KeyEventResult.handled;
    }
    return KeyEventResult.handled;
  }

  bool get _programmeHasFocus => _verticalGuide ? _verticalColumn==1 && _verticalProgramme!=null : _preview && !_groupFocus && _inProgrammes && _selectedProgramme!=null;
  static const _reminderPref='vision_iptv_programme_reminders';
  final Map<String,dynamic> _reminders={};
  Timer? _reminderTimer;
  bool _checkingReminders=false;
  String _reminderId(_Channel c,_Programme p)=>jsonEncode([c.favoriteId,p.start.millisecondsSinceEpoch]);
  Future<void> _loadReminders() async {
    final prefs=await SharedPreferences.getInstance();
    if(!mounted)return;
    setState((){_reminders..clear()..addAll(_readIptvMap(prefs.getString(_reminderPref)));});
  }
  Future<void> _saveReminders() async {
    final prefs=await SharedPreferences.getInstance();
    await prefs.setString(_reminderPref,jsonEncode(_reminders));
    visionDiscoverIptvChanged.value++;
  }
  int _reminderMinutes=5;
  bool _reminderAuto=false;
  Future<void> _editReminder(_Channel c,_Programme p) async {
    final id=_reminderId(c,p);
    if(_reminders.containsKey(id)){
      setState(()=>_reminders.remove(id));await _saveReminders();return;
    }
    final prefs=await SharedPreferences.getInstance();
    if(!mounted||!p.start.isAfter(DateTime.now()))return;
    setState(()=>_reminders[id]={'channel':c.favoriteId,'name':_name(c),'title':p.title,'poster':p.poster,'description':p.displayDescription,'logo':_logo(c),'start':p.start.millisecondsSinceEpoch,'stop':p.stop.millisecondsSinceEpoch,'minutes':prefs.getInt('vision_iptv_reminder_minutes')??5,'auto':prefs.getBool('vision_iptv_reminder_auto')??false,'notified':false});
    await _saveReminders();
  }
  Future<void> _setReminderDefaults({int? minutes,bool? automatic}) async {
    final prefs=await SharedPreferences.getInstance();
    if(!mounted)return;
    if(minutes!=null)await prefs.setInt('vision_iptv_reminder_minutes',minutes);
    if(automatic!=null)await prefs.setBool('vision_iptv_reminder_auto',automatic);
    if(!mounted)return;
    setState((){
      if(minutes!=null)_reminderMinutes=minutes;
      if(automatic!=null)_reminderAuto=automatic;
      for(final value in _reminders.values){
        if(value is Map&&value['notified']!=true){
          if(minutes!=null)value['minutes']=minutes;
          if(automatic!=null)value['auto']=automatic;
        }
      }
    });
    await _saveReminders();
  }
  Future<void> _chooseReminderMinutes() async {
    final choice=await _consultationDialog<int>(builder:(_)=>_VisionReminderMenu(title:'Antelación del aviso',submenuIds:const {-1},rows:[
      for(final m in [0,5,10,20]) (m,m==0?'Al comenzar':'$m minutos',m==_reminderMinutes?'Actual':'',Icons.timer),
      (-1,'Personalizada','',Icons.edit),
      (-2,'Cancelar','',Icons.arrow_back),
    ]));
    if(!mounted||choice==null||choice==-2)return;
    if(choice>=0){await _setReminderDefaults(minutes:choice);return;}
    final custom=await _consultationDialog<int>(builder:(_)=>_VisionReminderMinutes(initial:_reminderMinutes));
    if(mounted&&custom!=null)await _setReminderDefaults(minutes:custom);
  }
  Future<void> _manageReminders() async {
    await _loadReminders();
    while(mounted){
      final entries=_reminders.entries.toList()..sort((a,b)=>(a.value['start'] as int).compareTo(b.value['start'] as int));
      final choice=await _consultationDialog<int>(builder:(_)=>_VisionReminderMenu(title:'Gestionar recordatorios',submenuIds:{for(var i=0;i<entries.length;i++)i},rows:[
        for(var i=0;i<entries.length;i++)(i,epgPlainText(entries[i].value['title'] as String),'${entries[i].value['name']} · ${_dateLabel(DateTime.fromMillisecondsSinceEpoch(entries[i].value['start'] as int))} ${_clock(DateTime.fromMillisecondsSinceEpoch(entries[i].value['start'] as int))}',Icons.notifications),
        (-1,'Volver','',Icons.arrow_back),
      ]));
      if(!mounted||choice==null||choice<0)return;
      final selected=entries[choice];
      final confirm=await _consultationDialog<int>(builder:(_)=>_VisionReminderMenu(title:epgPlainText(selected.value['title'] as String),rows:const [(1,'Cancelar recordatorio','',Icons.notifications_off),(0,'Volver','',Icons.arrow_back)]));
      if(!mounted)return;
      if(confirm==1){setState(()=>_reminders.remove(selected.key));await _saveReminders();}
    }
  }
  String? _reminderAlertId;
  ModalRoute<dynamic>? _reminderAlertRoute;

  Future<void> _showReminderAlert(String id,Map r) async {
    if(!mounted||_reminderAlertId!=null)return;
    _reminderAlertId=id;
    final start=r['start'] as int;
    try {
      final index=_channelIndices[r['channel']];
      final channel=index==null?null:widget.channels[index];
      _Programme? programme;
      if(channel!=null){
        for(final p in _guide[widget.epgId(channel)]??const <_Programme>[]){
          if(p.start.millisecondsSinceEpoch==start){programme=p;break;}
        }
      }
      final choice=await showDialog<int>(context:context,barrierDismissible:false,barrierColor:Colors.black54,builder:(ctx){
        _reminderAlertRoute=ModalRoute.of(ctx);
        return _VisionReminderMenu(title:epgPlainText(r['title'] as String),
          subtitle:'${r['name']} · ${_dateLabel(DateTime.fromMillisecondsSinceEpoch(start))} · ${_clock(DateTime.fromMillisecondsSinceEpoch(start))}',
          programmeAlert:true,poster:programme?.poster??(r['poster'] as String? ?? ''),
          description:programme?.displayDescription??(r['description'] as String? ?? ''),
          logo:channel==null?(r['logo'] as String? ?? ''):_logo(channel),automatic:r['auto']==true,
          rows:const [(4,'Ir al canal','',Icons.play_arrow),(1,'Cambiar al comenzar','',Icons.swap_horiz),(0,'Cerrar aviso','',Icons.check),(2,'Cancelar recordatorio','',Icons.notifications_off)]);
      });
      if(!mounted||!identical(_reminders[id],r))return;
      if(choice==4){
        final target=_channelIndices[r['channel']];
        setState(()=>_reminders.remove(id));
        await _saveReminders();
        if(!mounted||target==null||_closing!=null||_exiting)return;
        if(!_tuned){
          setState((){_channelIndex=target;_highlightIndex=target;_tuned=true;});
          await _start();
        }else{await _switchChannel(target);}
        if(mounted){if(_verticalGuide)_closeVerticalGuide();_finishPreview(false);}
        return;
      }
      if(choice==1){r['auto']=true;}else if(choice==2||r['auto']!=true){setState(()=>_reminders.remove(id));}
      await _saveReminders();
    } finally {
      _reminderAlertRoute=null;_reminderAlertId=null;_lastInteraction=DateTime.now();
      if(mounted&&!_exiting&&_closing==null)_playerFocus.requestFocus();
    }
  }

  Future<void> _checkReminders() async {
    if(!mounted||widget.settingsOnly||_checkingReminders||_dialogBusy||_switching||_settingsOpen||_preparingCatalog||_exiting||_closing!=null)return;
    _checkingReminders=true;
    try {
      final now=DateTime.now().millisecondsSinceEpoch;
      for(final entry in _reminders.entries.toList()){
        if(!mounted)return;
        final r=entry.value as Map;
        final start=r['start'] as int, stop=r['stop'] as int;
        if(now>=stop){
          if(_reminderAlertId==entry.key)continue;
          setState(()=>_reminders.remove(entry.key));await _saveReminders();continue;
        }
        if(now>=start&&r['auto']==true){
          if(_reminderAlertId!=null&&_reminderAlertId!=entry.key)continue;
          final route=_reminderAlertRoute;
          if(_reminderAlertId==entry.key&&(route==null||!route.isCurrent))continue;
          if(_reminderAlertId==null&&ModalRoute.of(context)?.isCurrent!=true)continue;
          final index=_channelIndices[r['channel']];
          if(index==null)continue;
          setState(()=>_reminders.remove(entry.key));
          if(route!=null&&route.isCurrent)route.navigator?.pop(3);
          await _saveReminders();
          if(!mounted)return;
          if(!_tuned){
            setState((){_channelIndex=index;_highlightIndex=index;_tuned=true;});
            await _start();
          }else{await _switchChannel(index);}
          if(mounted){if(_verticalGuide)_closeVerticalGuide();_finishPreview(false);}
          _lastInteraction=DateTime.now();
          break;
        }
        if(_reminderAlertId==null&&ModalRoute.of(context)?.isCurrent==true&&r['notified']!=true&&now>=start-(r['minutes'] as int)*60000){
          r['notified']=true;await _saveReminders();
          if(!mounted)return;
          unawaited(_showReminderAlert(entry.key,r));
          break;
        }
      }
    }finally{_checkingReminders=false;}
  }
  Future<void> _chooseRecMargin(bool pre) async {
    final choice=await _consultationDialog<int>(builder:(_)=>_VisionReminderMenu(title:pre?'Margen antes':'Margen después',rows:[for(final m in [0,1,2,5,10])(m,'$m minutos','',Icons.timer),(-1,'Volver','',Icons.arrow_back)]));
    if(choice!=null&&choice>=0){await _visionRecorder.margins(pre:pre?choice:null,post:pre?null:choice);if(mounted)setState((){});}
  }
  bool _recordingsOpen=false;
  bool _recordConflictBusy=false,_liveReleasedForRecording=false;
  final Set<String> _checkedScheduledLiveConflicts={};
  bool _recordingPlayback=false;
  final Set<String> _seenWriting={};
  final Set<String> _seenRecordingFailures={};
  final List<Map<String,dynamic>> _pendingRecNotices=[];
  bool get _canShowRecNotice=>mounted&&!_backgrounded&&_closing==null&&_tuned&&!_recordingPlayback&&!_settingsOpen&&!_dialogBusy&&ModalRoute.of(context)?.isCurrent==true;
  final List<Map<String,dynamic>> _recNotices=[];
  Timer? _recNoticeTimer;
  void _advanceRecNotice(){
    _recNoticeTimer?.cancel();
    if(!mounted||_recNotices.isEmpty)return;
    _recNoticeTimer=Timer(const Duration(seconds:7),(){
      if(!mounted)return;
      if(_recNotices.isNotEmpty)setState(()=>_recNotices.removeAt(0));
      _advanceRecNotice();
    });
  }
  _VisionChasePlayback? _sharedRecording;
  Timer? _sharedRecordingTimer;
  bool _sharedTransition=false,_sharedWaiting=false;
  String? _sharedKey(_Channel channel,{bool reserve=false}){
    if(!widget.useExoPlayer||widget.forceHls||_visionRecorder.channelLimit(channel)!=1)return null;
    final now=DateTime.now().millisecondsSinceEpoch;
    for(final e in _visionRecorder.jobs.entries){
      final j=e.value;
      if(j['url']!=channel.url)continue;
      if(['recording','stopping'].contains(j['state']))return e.key;
      if(reserve&&j['state']=='scheduled'&&(j['start'] as int)<=now+5000&&(j['stop'] as int)>now)return e.key;
    }
    return null;
  }
  Future<void> _clearSharedRecording()async{
    final old=_sharedRecording;_sharedRecording=null;_sharedWaiting=false;
    await old?.close();
  }
  Future<void> _openSharedRecording(Player player,String key)async{
    _sharedTransition=true;_sharedWaiting=true;
    _sourceGeneration++;_sourceDeadline?.cancel();_sourceRetry?.cancel();_sourceFailurePending=false;
    try{
      await player.stop();
      final wait=Stopwatch()..start();
      while(mounted&&_closing==null&&identical(player,_player)&&wait.elapsedMilliseconds<20000){
        await _visionRecorder.refreshConnections();
        final j=_visionRecorder.jobs[key];
        if(j==null||!_visionRecorder.active(j))break;
        final remote=j['storage']=='smb';
        final path=remote?j['smbPartial']:j['partial'];
        if(path is String&&j['writing']==true){
          final session=_VisionChasePlayback(key,path,nearLive:true,remote:remote);
          _sharedRecording=session;
          try{
            await session.start();
            if(!mounted||_closing!=null||!identical(player,_player)||_sharedRecording!=session){await session.close();return;}
            // The sliding live playlist only contains the most recent segments.
            // Chase Play uses its separate full-history EVENT playlist.
            await player.open(Media(session.url),isLive:true,play:true);
            if(!mounted||_closing!=null||!identical(player,_player))return;
            _sharedWaiting=false;
            debugPrint('[VisionChase] shared recording opened');
            _scheduleResize();return;
          }catch(e){debugPrint('[VisionChase] shared open: $e');await _clearSharedRecording();break;}
        }
        await Future<void>.delayed(const Duration(milliseconds:350));
      }
      if(mounted&&_closing==null&&identical(player,_player)){_sharedWaiting=true;setState(()=>_ready=false);}
    }catch(e){debugPrint('[VisionChase] shared handoff: $e');}
    finally{_sharedTransition=false;}
  }
  bool _liveRecordingConflict(String url){
    if(!_tuned||_player==null||_failed||_recordingPlayback||_liveReleasedForRecording)return false;
    final live=_playingSource;
    if(_visionRecorder.provider(live.url)!=_visionRecorder.provider(url)||live.url==url)return false;
    final occupied=_visionRecorder.jobs.values.where((j)=>['recording','stopping'].contains(j['state'])&&_visionRecorder.provider(j['url']?.toString()??'')==_visionRecorder.provider(url)).map((j)=>j['url']).toSet();
    final connections={...occupied,live.url,url};
    final target=widget.channels.where((c)=>c.url==url).firstOrNull;
    return connections.length>(target==null?_visionRecorder.providerLimit(url):_visionRecorder.channelLimit(target));
  }
  Future<bool> _resolveLiveRecordingConflict(String url,String title)async{
    if(!_liveRecordingConflict(url))return true;
    if(_recordConflictBusy||!mounted)return false;
    _recordConflictBusy=true;
    try{
      final provider=_visionRecorder.provider(url);
      final alternative=_availableSources(_channel).where((c)=>_visionRecorder.provider(c.url)!=provider&&_visionRecorder.connectionBlockers(c,reserveSoon:true).isEmpty).firstOrNull;
      final choice=await _consultationDialog<int>(builder:(_)=>_VisionReminderMenu(title:'Conflicto de conexiones',subtitle:'Estás viendo ${_name(_channel)}. El proveedor no tiene otra conexión libre para grabar $title.',rows:[
        if(alternative!=null)(2,'Cambiar a una fuente alternativa','Continuar viendo el canal',Icons.swap_horiz),
        (1,'Detener directo e iniciar grabación','Liberar conexión',Icons.fiber_manual_record),
        (0,'Cancelar grabación','Mantener el directo',Icons.close),
      ]));
      if(!mounted||choice==null||choice==0)return false;
      if(choice==2&&alternative!=null){await _selectPlaybackSource(alternative,manual:true);return _visionRecorder.provider(_playingSource.url)!=provider;}
      if(!await _tsEndForOtherPlayback()||!mounted)return false;
      _sourceGeneration++;_sourceDeadline?.cancel();_sourceRetry?.cancel();_sourceFailurePending=false;
      _liveReleasedForRecording=true;
      try{await _player?.stop();}catch(_){_liveReleasedForRecording=false;return false;}
      if(mounted)setState((){_ready=false;_failed=false;_sourceNotice='Directo detenido · conexión reservada para grabación';});
      await Future<void>.delayed(const Duration(milliseconds:500));
      return mounted;
    }finally{_recordConflictBusy=false;}
  }
  String? _remoteNativeLiveLast;
  void _syncRemoteNativeLive({bool clear=false}){
    if(!Platform.isAndroid||widget.settingsOnly)return;
    final active=!clear&&mounted&&!_backgrounded&&!_screenOff&&_closing==null&&_tuned&&_player!=null&&!_failed&&!_recordingPlayback&&!_liveReleasedForRecording;
    final url=active?_playingSource.url:'';
    final split=active&&_visionSplitEligible(_playingSource,widget.useExoPlayer,widget.forceHls);
    final key=jsonEncode([url,split]);
    if(key==_remoteNativeLiveLast)return;
    _remoteNativeLiveLast=key;
    unawaited(const MethodChannel('com.plezy/vision_remote_probe').invokeMethod<void>('live',{'url':url,'split':split}).catchError((Object _){_remoteNativeLiveLast=null;}));
  }
  Future<void> _checkScheduledLiveConflicts()async{
    _syncRemoteNativeLive();
    if(!mounted||!_tuned||_player==null||_failed||_recordingPlayback||_liveReleasedForRecording||_recordConflictBusy||_closing!=null||_switching||_associationTesting||_settingsOpen||ModalRoute.of(context)?.isCurrent!=true)return;
    final liveUrl=_playingSource.url;
    final liveProvider=_visionRecorder.provider(liveUrl);
    final now=DateTime.now().millisecondsSinceEpoch;
    for(final e in _visionRecorder.jobs.entries.toList()){
      final j=e.value,url=j['url']?.toString()??'';
      if(j['state']!='scheduled'||url==liveUrl||_visionRecorder.provider(url)!=liveProvider||(j['start'] as int)>now+15000||(j['start'] as int)<=now||_checkedScheduledLiveConflicts.contains(e.key)||!_liveRecordingConflict(url))continue;
      _checkedScheduledLiveConflicts.add(e.key);
      if(!await _resolveLiveRecordingConflict(url,j['title']?.toString()??'Grabación'))await _visionRecorder.cancel(e.key);
      break;
    }
  }
  Future<void> _checkSharedRecording()async{
    if(!mounted||_closing!=null||_exiting||_switching||_sourceOpening||_sharedTransition||_associationTesting||_recordingPlayback||_tsBuffer!=null||!_tuned)return;
    final player=_player;if(player==null)return;
    if(_liveReleasedForRecording)return;
    if(_visionSplitEligible(_playingSource,widget.useExoPlayer,widget.forceHls))return;
    final session=_sharedRecording;
    final key=_sharedKey(_playingSource,reserve:true);
    if(session!=null){
      if(_visionRecorder.active(_visionRecorder.jobs[session.key]??{}))return;
      _sharedTransition=true;
      try{await player.stop();await _clearSharedRecording();if(mounted&&_closing==null&&identical(player,_player)){setState((){_ready=false;_failed=false;});await _openChannel(player);}}catch(e){debugPrint('[VisionChase] return live: $e');}
      finally{_sharedTransition=false;}
      return;
    }
    if(key!=null){await _openSharedRecording(player,key);return;}
    if(_sharedWaiting){
      _sharedTransition=true;
      try{await _clearSharedRecording();if(mounted&&_closing==null&&identical(player,_player)){setState(()=>_sourceNotice='');await _openChannel(player);}}catch(e){debugPrint('[VisionChase] restore: $e');}finally{_sharedTransition=false;}
    }
  }
  void _flushRecordingNotices(){
    if(!_canShowRecNotice||_pendingRecNotices.isEmpty)return;
    setState((){_recNotices.addAll(_pendingRecNotices);_pendingRecNotices.clear();});
    if(_recNoticeTimer?.isActive!=true)_advanceRecNotice();
  }
  void _recordingChanged(){
    if(!mounted)return;
    if(_pipSource!=null&&!_pipAllowed(_pipSource!))unawaited(_closeInternalPip());
    unawaited(_checkSharedRecording());
    final newKeys=_visionRecorder.writing.difference(_seenWriting);
    _seenWriting.addAll(_visionRecorder.writing);
    final failures=_visionRecorder.jobs.entries.where((e)=>e.value['state']=='failed'||e.value['state']=='interrupted').toList();
    final freshFailures=failures.where((e)=>_seenRecordingFailures.add(e.key)).toList();
    setState((){
      if(!_visionRecorder.notifyStart){_recNotices.clear();_pendingRecNotices.clear();_recNoticeTimer?.cancel();return;}
      for(final key in newKeys){
        final j=_visionRecorder.jobs[key];
        if(j!=null)_pendingRecNotices.add({...j,'noticeKey':key});
      }
      for(final e in freshFailures){
        _pendingRecNotices.removeWhere((j)=>j['noticeKey']==e.key);
        _recNotices.removeWhere((j)=>j['noticeKey']==e.key);
        _pendingRecNotices.add({...e.value,'noticeKey':e.key,'noticeFailed':true});
      }
      if(_recNotices.isEmpty)_recNoticeTimer?.cancel();
    });
    _flushRecordingNotices();
  }
  Widget _recordingNotice(){
    final j=_recNotices.first;
    final failed=j['noticeFailed']==true;
    final start=DateTime.fromMillisecondsSinceEpoch((j['programmeStart']??j['start']) as int);
    final stop=DateTime.fromMillisecondsSinceEpoch((j['programmeStop']??j['stop']) as int);
    final logo=j['logo'] as String? ??'',poster=j['poster'] as String? ??'';
    return IgnorePointer(child:Material(color:_iptvColors.background.withAlpha(0xF5),borderRadius:BorderRadius.circular(12),child:Container(width:365,padding:const EdgeInsets.all(14),decoration:BoxDecoration(border:Border.all(color:_iptvLegacy(const Color(0xFF485467),_iptvColors.secondary)),borderRadius:BorderRadius.circular(12)),child:Column(mainAxisSize:MainAxisSize.min,crossAxisAlignment:CrossAxisAlignment.start,children:[
      Row(children:[Icon(Icons.fiber_manual_record,color:Colors.redAccent,size:17),SizedBox(width:8),Expanded(child:Text(failed?'Error de grabación':'Grabación iniciada',style:TextStyle(color:Colors.redAccent,fontSize:15,fontWeight:FontWeight.bold))),Text(_clock(DateTime.now()),style:TextStyle(color:_iptvColors.secondary,fontSize:12))]),
      Divider(color:_iptvLegacy(const Color(0xFF485467),_iptvColors.secondary)),
      Row(crossAxisAlignment:CrossAxisAlignment.start,children:[
        if(poster.startsWith('http'))...[SizedBox(width:56,height:80,child:ClipRRect(borderRadius:BorderRadius.circular(5),child:Image.network(poster,fit:BoxFit.cover,errorBuilder:(_,__,___)=>Icon(Icons.movie,color:_iptvLegacy(Colors.white54,_iptvColors.secondary))))),SizedBox(width:10)],
        Expanded(child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
          EpgColorText(j['title'] as String? ??'',maxLines:2,overflow:TextOverflow.ellipsis,style:TextStyle(color:_iptvColors.text,fontSize:17,fontWeight:FontWeight.bold)),
          SizedBox(height:4),Text(j['name'] as String? ??'',maxLines:1,overflow:TextOverflow.ellipsis,style:TextStyle(color:_iptvColors.focus,fontSize:13)),
          Text('${_clock(start)} – ${_clock(stop)} · ${stop.difference(start).inMinutes} min',style:TextStyle(color:_iptvColors.secondary,fontSize:12)),
          if(failed)Text(j['reason']?.toString()??'La grabación se ha interrumpido',maxLines:2,overflow:TextOverflow.ellipsis,style:TextStyle(color:Colors.redAccent,fontSize:12)),
        ])),
        if(logo.startsWith('http'))SizedBox(width:48,height:35,child:Image.network(logo,fit:BoxFit.contain,errorBuilder:(_,__,___)=>SizedBox.shrink())),
      ]),
    ]))));
  }
  Widget _recordingMark(_Channel c,_Programme p,{double scale=1}){
    final marker=_visionRecorder.marker(c,p);
    if(marker=='rec')return Padding(padding:EdgeInsets.only(right:3*scale),child:Icon(Icons.fiber_manual_record,color:Colors.redAccent,size:13*scale));
    if(marker!='scheduled')return const SizedBox.shrink();
    return Padding(padding:EdgeInsets.only(right:3*scale),child:Container(
      width:16*scale,height:16*scale,alignment:Alignment.center,
      decoration:BoxDecoration(color:const Color(0xFFB91C1C),shape:BoxShape.circle,border:Border.all(color:Colors.white,width:1)),
      child:Icon(Icons.schedule,color:Colors.white,size:12*scale),
    ));
  }
  Future<void> _manageRecordings() async {
    await _visionRecorder.initialize();
    if(!mounted)return;
    _recordingsOpen=true;
    try{await _recordingCategory(3);}
    finally{_recordingsOpen=false;_lastInteraction=DateTime.now();}
  }
  String _recordingSize(dynamic raw){
    final bytes=raw is num?raw.toDouble():0.0;
    return bytes>=1073741824?'${(bytes/1073741824).toStringAsFixed(2)} GB':'${(bytes/1048576).toStringAsFixed(1)} MB';
  }
  Future<void> _showRecordingDiagnostics() async {
    try{
      final log=await _visionRecorder.diagnostics();if(!mounted)return;
      debugPrint('[VisionREC] Persisted diagnostic:',wrapWidth:1200);
      for(final line in log.split('\n')){debugPrint('[VisionREC] $line',wrapWidth:1200);}
      final lines=log.split('\n').reversed.take(40).toList();
      await _consultationDialog<int>(builder:(_)=>_VisionReminderMenu(title:'Diagnóstico de grabaciones',subtitle:'Últimos eventos · también disponibles en Logcat',rows:[for(var i=0;i<lines.length;i++)(i,lines[i],'',Icons.info_outline),(-1,'Volver','',Icons.arrow_back)]));
    }catch(_){}
  }
  Future<void> _manageRecordingStorage() async {
    while(mounted){
      final destination=await _consultationDialog<int>(builder:(_)=>_VisionReminderMenu(title:'Gestionar almacenamiento',rows:const [(0,'Local','',Icons.storage),(1,'SMB','Carpeta de grabaciones en red',Icons.folder_shared)]));
      if(destination==null||!mounted)return;
      await _manageRecordingStorageLocation(destination==1);
    }
  }
  Future<void> _manageRecordingStorageLocation(bool remote) async {
    const smb=MethodChannel('plezy/vision_smb');
    while(mounted){
      try{
        final data=remote?Map<String,dynamic>.from(jsonDecode(await smb.invokeMethod<String>('recordingStorage')??'{}') as Map):await _visionRecorder.storage();if(!mounted)return;
        final files=(data['files'] as List? ?? const []).map((e)=>Map<String,dynamic>.from(e as Map)).toList();
        final summary='Total: ${_recordingSize(data['total'])} · Libre: ${_recordingSize(data['free'])}\nGrabaciones: ${_recordingSize(data['recordings'])}${remote?'':' · Servicio: ${data['service']==true?'Activo':'Inactivo'}'}';
        final removable=files.where((f)=>f['active']!=true).toList();
        final hasHistory=_visionRecorder.jobs.values.any((j)=>!_visionRecorder.active(j)&&(j['storage']=='smb')==remote);
        final choice=await _consultationDialog<int>(builder:(_)=>_VisionReminderMenu(title:remote?'Almacenamiento SMB':'Almacenamiento local',subtitle:summary,submenuIds:{for(var i=0;i<files.length;i++)i},destructiveIds:const {-2},rows:[
          if(removable.isNotEmpty||hasHistory)(-2,'Borrar todo','Archivos e historial de grabaciones',Icons.delete_outline),
          for(var i=0;i<files.length;i++)(i,files[i]['title'] as String,'${_recordingSize(files[i]['bytes'])} · ${files[i]['active']==true?'En curso':files[i]['orphan']==true?'Huérfano':(files[i]['name'] as String).endsWith('.part')?'Temporal':'Archivo de grabación'}',Icons.video_library),
          (-1,'Volver','',Icons.arrow_back)]));
        if(!mounted||choice==null||choice==-1)return;
        if(choice==-2){
          final confirm=await _consultationDialog<int>(builder:(_)=>_VisionReminderMenu(title:'Confirmar eliminación de todas las grabaciones',subtitle:'${remote?'SMB':'Local'} · ${removable.length} archivos e historial. Se conservan las grabaciones activas y programadas.',rows:const [(1,'OK','',Icons.check)]));
          if(confirm==1){
            int failures=0;
            for(final f in removable){
              final name=f['name'] as String;
              try{
                await _visionRecorder.refreshConnections();
                if(_visionRecorder.jobs.values.any((j)=>_visionRecorder.active(j)&&[j['smbFile'],j['smbPartial'],j['path'],j['partial']].any((p)=>p is String&&p.split('/').last==name)))continue;
                if(remote){if(await smb.invokeMethod<bool>('recordingManageStorage',{'name':name,'recover':false})!=true)failures++;}else{await _visionRecorder.manageFile(name,recover:false);}
              }catch(_){failures++;}
            }
            await _visionRecorder.purgeEmpty(remote);await _visionRecorder.refreshConnections();await _visionRecorder.refreshNetworkCatalog();visionDiscoverIptvChanged.value++;
            if(failures>0&&mounted)await _consultationDialog<int>(builder:(_)=>_VisionReminderMenu(title:'Eliminación parcial',subtitle:'No se pudieron eliminar $failures archivos.',rows:const [(1,'OK','',Icons.check)]));
          }
          continue;
        }
        if(choice<0||choice>=files.length)return;
        final f=files[choice],name=f['name'] as String;
        final action=await _consultationDialog<int>(builder:(_)=>_VisionReminderMenu(title:f['title'] as String,subtitle:'$name\n${_recordingSize(f['bytes'])}',rows:[
          if(f['active']!=true&&(f['orphan']==true||name.endsWith('.part'))&&(f['bytes'] as num)>376)(1,'Recuperar archivo','',Icons.restore),
          if(f['active']!=true)(2,'Eliminar archivo','',Icons.delete_outline),
          (0,'Volver','',Icons.arrow_back)]));
        if(!mounted)return;
        if(action==1){if(remote){await smb.invokeMethod<bool>('recordingManageStorage',{'name':name,'recover':true});await _visionRecorder.refreshConnections();visionDiscoverIptvChanged.value++;}else{await _visionRecorder.manageFile(name,recover:true);}}
        if(action==2){
          final confirm=await _consultationDialog<int>(builder:(_)=>_VisionReminderMenu(title:'Confirmar eliminación',subtitle:f['title'] as String,rows:const [(1,'OK','',Icons.check)]));
          if(confirm==1){if(remote){await smb.invokeMethod<bool>('recordingManageStorage',{'name':name,'recover':false});await _visionRecorder.refreshConnections();visionDiscoverIptvChanged.value++;}else{await _visionRecorder.manageFile(name,recover:false);}}
        }
      }catch(e){if(mounted)await _consultationDialog<int>(builder:(_)=>_VisionReminderMenu(title:'No se pudo completar la operación',subtitle:e is PlatformException?e.message??'Error de almacenamiento':'Error de almacenamiento',rows:const [(0,'Volver','',Icons.arrow_back)]));return;}
    }
  }
  String _recordingLogo(Map j){
    final saved=(j['displayLogo'] as String? ?? j['logo'] as String? ?? '');
    if(saved.isNotEmpty)return saved;
    for(final c in widget.channels){if(c.url==j['url'])return _logo(c);}
    return '';
  }
  Future<void> _recordingCategory(int category) async {
    String? selectedKey;
    const labels={'scheduled':'Programada','recording':'Grabando','stopping':'Deteniendo','completed':'Finalizada','stopped':'Grabación parcial','failed':'Error','missed':'No realizada','interrupted':'Interrumpida'};
    while(mounted){
      await _visionRecorder.refreshNetworkCatalog();
      if(!mounted)return;
      final entries=[..._visionRecorder.jobs.entries.where((e)=>_visionRecorder.active(e.value)),..._visionRecorder.completedEntries];
      entries.sort(_visionRecordingOrder);
      final sizes=<String,int>{};
      for(final entry in entries){sizes[entry.key]=await _visionRecorder.fileSize(entry.value);}
      if(!mounted)return;
      String details(Map j,int bytes){
        final date=DateTime.fromMillisecondsSinceEpoch(((j['captureStart']??j['start']) as num?)?.toInt()??0);
        final length=bytes>0?' · ${_recordingSize(bytes)}':'';
        final destination=j['storage']=='smb'?' · SMB':' · Local';
        final duration=j['captureStart'] is int&&j['captureEnd'] is int?' · ${Duration(milliseconds:(j['captureEnd'] as int)-(j['captureStart'] as int)).inMinutes} min':'';
        final state=bytes>0&&['failed','interrupted'].contains(j['state'])?'Grabación parcial':labels[j['state']]??'';
        final repair=switch(j['tsRepairState']){'queued'=>' · Reparación pendiente','running'=>' · Reparando ${j['tsRepairPercent']??0}%','ready'=>' · Índice reparado','error'=>' · Reparación no completada',_=>''};
        return '$state · ${j['name']} · ${_dateLabel(date)} ${_clock(date)}$destination$length$duration$repair';
      }
      List<(int,String,IconData)> actions(Map j,int bytes)=>[
        if(j['storage']=='smb'?(!_visionRecorder.active(j)?(j['smbFile']??j['smbPartial']) is String&&bytes>0:widget.useExoPlayer&&j['smbPartial'] is String&&bytes>0&&['recording','stopping'].contains(j['state'])):bytes>0&&(!_visionRecorder.active(j)||(widget.useExoPlayer&&['recording','stopping'].contains(j['state']))))(2,_visionRecorder.active(j)?'Reproducir desde el principio':'Reproducir',Icons.play_arrow),
        if(bytes>0&&_canAnalyzeRecordingTs(j))(4,'Analizar índice temporal',Icons.analytics_outlined),
        if(bytes>0&&_canRepairRecordingTs(j)&&!['queued','running'].contains(j['tsRepairState']))(5,'Reparar índice temporal',Icons.build),
        if(['queued','running'].contains(j['tsRepairState']))(6,'Cancelar reparación',Icons.close),
        if(!_visionRecorder.active(j))(3,'Eliminar',Icons.delete_outline),
        if(j['state']=='scheduled'||j['state']=='recording')(1,j['state']=='scheduled'?'Cancelar grabación':'Detener grabación',Icons.stop),
      ];
      final choice=await _consultationDialog<(String,int)>(builder:(_)=>_VisionRecordingList(
        entries:entries,initialKey:selectedKey,sizes:sizes,details:details,logo:_recordingLogo,actions:actions,networkUnavailable:_visionRecorder.catalogUnavailable));
      if(!mounted||choice==null)return;
      selectedKey=choice.$1;
      final key=choice.$1;
      final current=_visionRecorder.jobs[key]??_visionRecorder.networkCatalog[key];
      if(current==null)continue;
      final entry=MapEntry(key,current);
      final j=entry.value;
      if(choice.$2==2)await _playRecording(j,key:entry.key);
      if(choice.$2==4)await _analyzeRecordingTs(context,j);
      if(choice.$2==5)await _repairRecordingTs(context,j);
      if(choice.$2==6)await _visionRecorder.cancelAutoRepairTs(key);
    }
  }
  Future<void> _playRecording(Map j,{required String key}) async {
    if(_pipChannel!=null)await _closeInternalPip();
    if(_switching||_sourceOpening||_sharedTransition||_closing!=null||!mounted)return;
    final growing=['recording','stopping'].contains(j['state']);
    final remote=j['storage']=='smb';
    final original=(remote?(growing?j['smbPartial']:j['smbFile']??j['smbPartial']):(growing?j['partial']:j['path']??j['partial'])) as String?;
    if(original==null||(!remote&&await _visionRecorder.fileSize(j)==0)||!mounted)return;
    if(growing&&!widget.useExoPlayer)return;
    final path=growing?original:await _chooseRecordingPath(context,j,original);
    if(path==null||!mounted)return;
    final playbackJob=remote&&!growing?{...j,'smbFile':path}:j;
    if(!await _tsEndForOtherPlayback())return;
    // Resolve the original channel and programme for recordings made before rich metadata was stored.
    _Channel? recordedChannel;
    _Programme? recordedProgramme;
    try{
      final identity=jsonDecode(j['programmeId'] as String) as List;
      final id=identity.first as String;
      final index=_channelIndices[id];
      if(index!=null){
        recordedChannel=widget.channels[index];
        final entries=_guide[widget.epgId(recordedChannel)]??const <_Programme>[];
        recordedProgramme=entries.where((p)=>p.start.millisecondsSinceEpoch==identity[1]).firstOrNull;
      }
    }catch(_){}
    final resolvedLogo=recordedChannel==null?(j['displayLogo'] as String? ??j['logo'] as String? ??''):_logo(recordedChannel);
    final resolvedTitle=recordedProgramme?.title??j['coloredTitle'] as String? ??j['title'] as String;
    final resolvedDescription=recordedProgramme?.displayDescription??j['description'] as String? ??'';
    final resolvedSubtitle=recordedProgramme?.subtitle??j['subtitle'] as String? ??'';
    final resolvedSource=recordedChannel==null?(j['sourceLabel'] as String? ??''):'Fuente: ${recordedChannel.sourceName} / ${recordedChannel.group}';
    final resolvedPoster=recordedProgramme?.poster??j['poster'] as String? ??'';
    final resolvedName=recordedChannel==null?(j['name'] as String? ??''):_name(recordedChannel);
    final start=DateTime.fromMillisecondsSinceEpoch((j['programmeStart']??j['start']) as int);
    final stop=DateTime.fromMillisecondsSinceEpoch((j['programmeStop']??j['stop']) as int);
    final suspendedShared=_sharedRecording;
    _associationTesting=true;_associationWasTuned=_tuned&&_player!=null;
    final chase=growing?_VisionChasePlayback(key,path,remote:remote):null;
    var smb=remote&&!growing?_VisionSmbPlayback(playbackJob):null;
    setState(()=>_recordingPlayback=true);
    unawaited(_wakelock.setEnabled(true));
    _sourceGeneration++;_sourceDeadline?.cancel();_sourceRetry?.cancel();_sourceFailurePending=false;_statsRetry?.cancel();_afrGeneration++;
    try{
      await _errors?.cancel();await _frames?.cancel();await _sourceBuffering?.cancel();
      _errors=null;_frames=null;_sourceBuffering=null;
      final old=_player;_player=null;
      if(old!=null){if(widget.afr){try{await old.clearVideoFrameRate();}catch(_){}}try{await old.dispose();}catch(_){}}
      if(suspendedShared!=null&&identical(_sharedRecording,suspendedShared)){await _clearSharedRecording();}
      if(!mounted)return;
      setState(()=>_ready=false);
      final p=Player(useExoPlayer:widget.useExoPlayer,hardwareDecoding:true);_associationPlayer=p;
      setState((){});
      final status=ValueNotifier<String>('Abriendo grabación…');
      _associationErrors=p.streams.error.listen((_){status.value='No se pudo reproducir el archivo';});
      Future<void> fullBounds() async {
        if(!mounted||_associationPlayer!=p)return;
        final size=MediaQuery.sizeOf(context),dpr=MediaQuery.devicePixelRatioOf(context);
        try{await MethodChannel(p is PlayerAndroid?'com.plezy/exo_player':'com.plezy/mpv_player').invokeMethod<void>('setIptvBounds',{'left':0,'top':0,'width':(size.width*dpr).round(),'height':(size.height*dpr).round()});}catch(_){}
      }
      _associationFrames=p.streams.playbackRestart.listen((_){status.value='';unawaited(fullBounds());});
      Future<void> reopenRecording(int position)async{
        if(!mounted||_associationPlayer!=p)throw StateError('Reproductor cerrado');
        await p.stop();
        if(remote&&!growing){await smb?.close();smb=_VisionSmbPlayback(playbackJob);await smb!.start();}
        if(chase!=null&&!chase.available){throw StateError('Grabación todavía no disponible');}
        await p.open(Media(smb?.url??chase?.url??Uri.file(path).toString()),isLive:chase!=null,play:false).timeout(const Duration(seconds:20));
        if(position>0)await p.seek(Duration(milliseconds:position)).timeout(const Duration(seconds:10));
        await p.play();await fullBounds();
      }
      try{
        await p.setAudioPassthrough(widget.passthrough);
        if(chase!=null)await chase.start();
        await smb?.start();
        await p.open(Media(smb?.url??chase?.url??Uri.file(path).toString()),isLive:chase!=null).timeout(const Duration(seconds:15));
        await fullBounds();
      }catch(_){status.value='No se pudo reproducir el archivo';}
      if(!mounted){await _releaseAssociationPlayer();status.dispose();return;}
      try{
        await _consultationDialog<void>(barrierColor:Colors.transparent,builder:(ctx){
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if(!mounted||_associationPlayer!=p)return;
            unawaited(fullBounds());
          });
          return _VisionRecordingPlayback(chase:chase,player:p,reopen:reopenRecording,passthrough:widget.passthrough,title:resolvedTitle,status:status,poster:resolvedPoster,logo:resolvedLogo,description:resolvedDescription,channel:resolvedName,date:'${_dateLabel(start)} · ${_clock(start)} – ${_clock(stop)}',subtitle:resolvedSubtitle,source:resolvedSource,seconds:_bannerSeconds,opacity:_bannerOpacity,showPoster:_showBannerPoster,showTechnical:_showBannerTechnical);
        });
      }finally{await _releaseAssociationPlayer();status.dispose();}
    }finally{await chase?.close();await smb?.close();if(mounted)setState(()=>_recordingPlayback=false);await _finishAssociationPreview();if(mounted&&!_associationWasTuned)unawaited(_wakelock.setEnabled(false));}
  }
  _Channel _recordingSource(_Channel c,_Programme p){
    final immediate=!p.start.subtract(Duration(minutes:_visionRecorder.before)).isAfter(DateTime.now());
    if(immediate&&_tuned&&_player!=null&&!_failed&&!_recordingPlayback&&!_liveReleasedForRecording&&_associatedIds(c.favoriteId).contains(_playingSource.favoriteId))return _playingSource;
    final sources=_recordingCandidates(c);
    final raw=widget.custom['lastWorkingSources'];
    final remembered=raw is Map?raw[c.favoriteId]:null;
    final ordered=[...sources.where((s)=>s.favoriteId==remembered),...sources.where((s)=>s.favoriteId!=remembered)];
    return ordered.where((s)=>_visionRecorder.conflicts(s,p).isEmpty).firstOrNull??ordered.firstOrNull??c;
  }
  List<_Channel> _recordingCandidates(_Channel c)=>_availableSources(c).where(_visionRecorder.supported).toList();
  Future<void> _programmeRecordAction(_Channel c,_Programme p) async {
    if(_pipChannel!=null)await _closeInternalPip();
    await _visionRecorder.initialize();if(!mounted)return;
    try{await _visionRecorder.refreshProviderLimits();await _visionRecorder.refreshConnections();}catch(e){debugPrint('[VisionREC] limit refresh: ${e.runtimeType}');}
    if(!mounted)return;
    final activeRecording=_visionRecorder.activeId(c,p);
    if(mounted){
      if(activeRecording!=null){await _visionRecorder.cancel(activeRecording);}else{
        final source=_recordingSource(c,p);
        if(!_visionRecorder.supported(source)){await _consultationDialog<int>(builder:(_)=>const _VisionReminderMenu(title:'Fuente no compatible con grabaciones',subtitle:'Selecciona otra fuente antes de grabar.',rows:[(0,'Volver','',Icons.arrow_back)]));return;}
        final conflicts=_visionRecorder.conflicts(source,p);
        if(conflicts.isNotEmpty){
          final names=conflicts.map((e)=>e.value['title']).join(' · ');
          final choice=await _consultationDialog<int>(builder:(_)=>_VisionReminderMenu(title:'Conflicto de grabaciones',subtitle:'Coincide con: $names\nMáximo global: ${_visionRecorder.maxTotal} · Conexiones de la lista: ${_visionRecorder.channelLimit(source)}',rows:[
            (0,'Mantener grabaciones existentes','',Icons.check),
            (1,'Sustituir por la nueva grabación',epgPlainText(p.title),Icons.swap_horiz),
            (-1,'Cancelar','',Icons.arrow_back)]));
          if(choice!=1||!mounted)return;
          for(final e in conflicts){await _visionRecorder.cancel(e.key);}
        }
        try{
          // Independent providers and the currently playing URL keep the original capture path.
          final sameProviderConflict=_tuned&&_player!=null&&source.url!=_playingSource.url&&_visionRecorder.provider(source.url)==_visionRecorder.provider(_playingSource.url);
          if(sameProviderConflict&&!p.start.subtract(Duration(minutes:_visionRecorder.before)).isAfter(DateTime.now())&&_liveRecordingConflict(source.url)){
            if(!await _resolveLiveRecordingConflict(source.url,epgPlainText(p.title)))return;
          }
          final handoff=!_visionSplitEligible(source,widget.useExoPlayer,widget.forceHls)&&widget.useExoPlayer&&!widget.forceHls&&_visionRecorder.channelLimit(source)==1&&_tuned&&_player!=null&&_tsBuffer==null&&_playingSource.url==source.url&&!p.start.subtract(Duration(minutes:_visionRecorder.before)).isAfter(DateTime.now());
          if(handoff){_sharedTransition=true;_sharedWaiting=true;_sourceDeadline?.cancel();_sourceRetry?.cancel();_sourceFailurePending=false;}
          try{
            if(handoff){final clock=Stopwatch()..start();await _player!.stop();debugPrint('[VisionChase] upstream player stopped in ${clock.elapsedMilliseconds}ms before capture');await Future<void>.delayed(const Duration(milliseconds:250));}
            await _visionRecorder.schedule(c,p,_name(c),displayLogo:_logo(c),captureSource:source,candidates:_recordingCandidates(c));
          }finally{if(handoff)_sharedTransition=false;}
          if(handoff)unawaited(_checkSharedRecording());
        }catch(e){if(mounted)await _consultationDialog<int>(builder:(_)=>_VisionReminderMenu(title:'No se pudo programar la grabación',subtitle:'Comprueba los límites y los permisos del sistema.',rows:const [(0,'Volver','',Icons.arrow_back)]));}
      }
      if(mounted)setState((){});return;
    }
  }
  Future<void> _programmeContext({bool direct = false}) async {
    final synopsis = direct && _verticalGuide && _verticalColumn == 2;
    if (!_programmeHasFocus && !synopsis) return;
    final vertical = _verticalGuide;
    final c = widget.channels[vertical?_verticalSelected:_highlightIndex];
    final p = vertical?_verticalProgramme:_selectedProgramme;
    if (p==null) return;
    final entries = List<_Programme>.of(_guide[widget.epgId(c)] ?? const <_Programme>[]);
    final initial=entries.indexWhere((e)=>e.start==p.start&&e.stop==p.stop);
    if(initial<0)return;
    await _visionRecorder.initialize();
    if(!mounted)return;
    final activeRecording=_visionRecorder.activeId(c,p);
    final action=direct ? 'info' : await _consultationDialog<String>(barrierColor:Colors.black26,builder:(ctx)=>AlertDialog(
      backgroundColor:_iptvColors.panel,title:EpgColorText(p.title,maxLines:2,overflow:TextOverflow.ellipsis),
      content:Column(mainAxisSize:MainAxisSize.min,crossAxisAlignment:CrossAxisAlignment.stretch,children:[
        Text('${_name(c)} · ${_clock(p.start)} – ${_clock(p.stop)}',style:TextStyle(color:_iptvColors.secondary,fontSize:13)),
        SizedBox(height:12),TextButton.icon(autofocus:true,style:_iptvDialogButtonStyle,icon:Icon(Icons.info_outline),label:Text('Información'),onPressed:()=>Navigator.pop(ctx,'info')),
        if(p.stop.isAfter(DateTime.now())&&(activeRecording!=null||_visionRecorder.supported(_recordingSource(c,p))))TextButton.icon(style:_iptvDialogButtonStyle,icon:Icon(Icons.fiber_manual_record),label:Text(activeRecording==null?'Grabar programa':_visionRecorder.jobs[activeRecording]?['state']=='scheduled'?'Cancelar grabación':'Detener grabación'),onPressed:()=>Navigator.pop(ctx,'record')),
        if(p.start.isAfter(DateTime.now()))TextButton.icon(style:_iptvDialogButtonStyle,icon:Icon(Icons.notifications),label:Text(_reminders.containsKey(_reminderId(c,p))?'Cancelar recordatorio':'Recordar programa'),onPressed:()=>Navigator.pop(ctx,'reminder')),
        if(!vertical)Focus(onKeyEvent:(_,event){if(event.logicalKey!=LogicalKeyboardKey.arrowRight)return KeyEventResult.ignored;if(event is KeyUpEvent)Navigator.pop(ctx,'channel');return KeyEventResult.handled;},child:TextButton(style:_iptvDialogButtonStyle,onPressed:()=>Navigator.pop(ctx,'channel'),child:Row(children:[Icon(Icons.settings),SizedBox(width:8),Expanded(child:Text('Opciones del canal')),Icon(Icons.chevron_right)]))),
      ]),
    ));
    if(mounted&&action=='record'){await _programmeRecordAction(c,p);return;}
    if(mounted&&action=='channel'){await _channelContext();return;}
    if(mounted&&action=='reminder'){await _editReminder(c,p);return;}
    if(!mounted||action!='info')return;
    await Future<void>.delayed(const Duration(milliseconds:200));
    if(!mounted)return;
    var last=initial;
    await _consultationDialog<void>(barrierColor:Colors.black54,builder:(_)=>_ProgrammeInfoDialog(entries:entries,initial:initial,channelName:_name(c),channelLogo:_logo(c),channelNumber:vertical?_verticalRows.indexOf(_verticalSelected)+1:_channelNumber(_highlightIndex),onSelected:(i)=>last=i,canRecord:(p)=>(_visionRecorder.activeId(c,p)!=null||_visionRecorder.supported(_recordingSource(c,p)))&&p.stop.isAfter(DateTime.now()),isRecorded:(p)=>_visionRecorder.activeId(c,p)!=null,isReminded:(p)=>_reminders.containsKey(_reminderId(c,p)),onRecord:(p)=>_programmeRecordAction(c,p),onReminder:(p)=>_editReminder(c,p)));
    if(!mounted)return;
    final target=entries[last];
    final index=_channelIndices[c.favoriteId];
    if(index==null)return;
    setState((){
      if(vertical){
        _verticalChannelIndex=index;_verticalColumn=synopsis?2:1;_verticalProgrammeStart=target.start;_syncVerticalProgramme();
      }else{
        _highlightIndex=index;_groupFocus=false;_inProgrammes=true;
        final now=DateTime.now(),base=DateTime(now.year,now.month,now.day,now.hour,now.minute<30?0:30);
        _timeShift=(target.start.difference(base).inSeconds/1800).floor();
        _guideAnchor=target.start;
        _programmeIndex=_programmes(index).indexWhere((e)=>e.start==target.start&&e.stop==target.stop);
      }
    });
    if(vertical)_scrollVerticalBoth();else _scrollPreview();
    _scheduleGuidePage();
  }

  Future<void> _hideFromGuide(String source, String value, {required bool group}) async {
    final prefs = await SharedPreferences.getInstance();
    final lists = _iptvLists(prefs);
    final index = lists.indexWhere((l)=>l['id']==source);
    if (!mounted || index<0) return;
    final item=lists[index];
    final hidden=group?_hiddenGroups(item):_hiddenChannels(item);
    if(!hidden.add(value))return;
    item[group?'hiddenGroups':'hiddenChannels']=jsonEncode(hidden.toList());
    await _saveLists(prefs,lists);
    if (!mounted) return;
    await _applyListChanges(keepSettings:true);
    if (!mounted || _exiting) return;
    setState(() {
      if (_verticalGuide) {
        if (!_verticalGroups.contains(_verticalGroupKey) || _verticalRows.isEmpty) _verticalGroupKey=_fallbackGroup;
        _verticalGroupFocus=_verticalGroupKey;
        final rows=_verticalRows;
        if(rows.isNotEmpty&&!rows.contains(_verticalSelected)) _verticalChannelIndex=rows.first;
        _syncVerticalProgramme(reset:true);
      } else {
        if (_visibleIndices.isEmpty) { _groupIndex=_groups.indexOf(_fallbackGroup).clamp(0,_groups.length-1).toInt(); _recentOnly=false; }
        final rows=_visibleIndices;
        if(rows.isNotEmpty&&!rows.contains(_highlightIndex)) _highlightIndex=rows.first;
        _stepProgramme(0);
      }
    });
    _scrollPreview(); _scrollGroup(); if(_verticalGuide){_scrollVerticalBoth();_scrollVerticalGroups();}
    visionDiscoverIptvChanged.value++;
  }

  bool get _groupHasFocus => _verticalGuide ? _verticalColumn == -1 : _preview && _groupFocus && !_menuOpen;
  Future<void> _groupContext() async {
    final key=_verticalGuide?_verticalGroupFocus:_selectedGroup;
    if(key==null||key=='Últimos canales')return;
    final parts=_groupParts(key);
    final actual=parts!=null&&parts[1]!=null&&parts[1]!='';
    final action=await _consultationDialog<String>(builder:(ctx)=>AlertDialog(
      backgroundColor:_iptvColors.panel,title:Text(_groupLabel(key)),
      content:Column(mainAxisSize:MainAxisSize.min,crossAxisAlignment:CrossAxisAlignment.stretch,children:[
        TextButton.icon(autofocus:true,style:_iptvDialogButtonStyle,onPressed:()=>Navigator.pop(ctx,'favorites'),icon:Icon(Icons.star_border),label:Text('Gestionar favoritos')),
        TextButton.icon(style:_iptvDialogButtonStyle,onPressed:()=>Navigator.pop(ctx,'bulkEpg'),icon:Icon(Icons.calendar_today),label:Text('Asignar EPG automáticamente')),
        if(parts!=null)TextButton.icon(style:_iptvDialogButtonStyle,onPressed:()=>Navigator.pop(ctx,'names'),icon:Icon(Icons.edit),label:Text('Editar nombres de canales')),
        if(parts!=null)TextButton.icon(style:_iptvDialogButtonStyle,onPressed:()=>Navigator.pop(ctx,'manageGroups'),icon:Icon(Icons.folder_open),label:Text('Gestionar grupos')),
        if(actual)TextButton.icon(style:_iptvDialogButtonStyle,onPressed:()=>Navigator.pop(ctx,'hide'),icon:Icon(Icons.visibility_off),label:Text('Ocultar grupo')),
        TextButton(style:_iptvDialogButtonStyle,onPressed:()=>Navigator.pop(ctx),child:Text('Cancelar')),
      ]),
    ));
    if(!mounted)return;
    if(action=='favorites')await _batchFavorites(key);
    if(action=='bulkEpg')await _batchAssignEpg(key);
    if(action=='names'&&parts!=null)await _editNames(parts[0] as String,parts[1]==''?null:parts[1] as String?);
    if(action=='manageGroups'&&parts!=null)await _manageGroupsFromGuide(parts[0] as String,parts[1] as String?);
    if(action=='hide'&&parts!=null){
      final yes=await _consultationDialog<bool>(builder:(ctx)=>AlertDialog(title:Text('Ocultar grupo'),content:Text('Podrás recuperarlo desde Gestionar grupos. Los favoritos se conservan.'),actions:[TextButton(autofocus:true,style:_iptvDialogButtonStyle,onPressed:()=>Navigator.pop(ctx,true),child:Text('OK'))]));
      if(yes==true&&mounted)await _hideFromGuide(parts[0] as String,parts[1] as String,group:true);
    }
  }

  String? get _quickAccessChannelId { final value=widget.custom['quickAccessChannelId']; return value is String&&value.isNotEmpty?value:null; }
  Future<void> _setQuickAccessChannel(_Channel channel) async { final current=_quickAccessChannelId; setState((){if(current==channel.favoriteId)widget.custom.remove('quickAccessChannelId');else widget.custom['quickAccessChannelId']=channel.favoriteId;}); await _saveCustom(); }
  Future<void> _channelContext() async {
    final vertical = _verticalGuide;
    if (vertical ? _verticalRows.isEmpty : _visibleIndices.isEmpty) return;
    final c = widget.channels[vertical ? _verticalSelected : _highlightIndex];
    final compactButtonStyle=_iptvDialogButtonStyle.copyWith(alignment:Alignment.centerLeft,backgroundColor:WidgetStateProperty.resolveWith((states)=>states.contains(WidgetState.focused)?_iptvColors.focus:_iptvColors.button),foregroundColor:WidgetStateProperty.resolveWith((states)=>states.contains(WidgetState.focused)?_iptvColors.focusedText:_iptvColors.text),padding:const WidgetStatePropertyAll(EdgeInsets.symmetric(horizontal:12,vertical:10)),minimumSize:const WidgetStatePropertyAll(Size(double.infinity,48)),visualDensity:const VisualDensity(horizontal:0,vertical:-1));
    final quickAccess=_quickAccessChannelId==c.favoriteId;
    final action = await _consultationDialog<String>(barrierColor: Colors.black26, builder: (ctx) => AlertDialog(
      backgroundColor: _iptvColors.panel, shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)), title: Text(_name(c), style: TextStyle(color: _iptvColors.text, fontSize: 18)),
      content: SizedBox(width: 320, child: SingleChildScrollView(child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        if(Platform.isAndroid&&_ready&&_player!=null&&_tsBuffer==null&&!_associatedIds(_channel.favoriteId).contains(c.favoriteId))Padding(padding: const EdgeInsets.only(bottom: 4), child: TextButton.icon(style:compactButtonStyle,icon:Icon(Icons.picture_in_picture_alt,size:17),label:Text(_pipChannel==null?'Reproducir en PiP':'Cambiar canal PiP',style:const TextStyle(fontSize:13)),onPressed:()=>Navigator.pop(ctx,'pip'))),
        Padding(padding: const EdgeInsets.only(bottom: 4), child: TextButton.icon(autofocus: true, style: compactButtonStyle, icon: Icon(Icons.edit, size: 17), label: Text('Renombrar canal',style:const TextStyle(fontSize:13)), onPressed: () => Navigator.pop(ctx, 'rename'))),
        if (!(vertical ? _verticalGroupKey=='Últimos canales' : _recentOnly)) Padding(padding: const EdgeInsets.only(bottom: 4), child: TextButton.icon(style: compactButtonStyle, icon: Icon(Icons.swap_vert, size: 17), label: Text('Ordenar canales',style:const TextStyle(fontSize:13)), onPressed: () => Navigator.pop(ctx, 'move'))),
        Padding(padding: const EdgeInsets.only(bottom: 4), child: TextButton.icon(style: compactButtonStyle, icon: Icon(Icons.image, size: 17), label: Text('Origen del logotipo',style:const TextStyle(fontSize:13)), onPressed: () => Navigator.pop(ctx, 'logo'))),
        Padding(padding: const EdgeInsets.only(bottom: 4), child: TextButton.icon(style: compactButtonStyle, icon: Icon(Icons.calendar_today, size: 17), label: Text('Asignar EPG',style:const TextStyle(fontSize:13)), onPressed: () => Navigator.pop(ctx, 'epg'))),
        Padding(padding: const EdgeInsets.only(bottom: 4), child: TextButton.icon(style: compactButtonStyle, icon: Icon(Icons.star_border, size: 17), label: Text(widget.isFavorite(c) ? 'Quitar de favoritos' : 'Añadir a favoritos',style:const TextStyle(fontSize:13)), onPressed: () => Navigator.pop(ctx, 'favorite'))),
        Padding(padding: const EdgeInsets.only(bottom: 4), child: TextButton.icon(style:compactButtonStyle,icon:Icon(quickAccess?Icons.flash_off:Icons.flash_on,size:17),label:Text(quickAccess?'Quitar acceso rápido':'Establecer como canal de acceso rápido',textAlign:TextAlign.left,style:const TextStyle(fontSize:13)),onPressed:()=>Navigator.pop(ctx,'quickAccess'))),
         Padding(padding: const EdgeInsets.only(bottom: 4), child: TextButton.icon(style: compactButtonStyle, icon: Icon(Icons.visibility_off, size: 17), label: Text('Ocultar canal',style:const TextStyle(fontSize:13)), onPressed: () => Navigator.pop(ctx, 'hide'))),
        if(_availableSources(c).length>1)Padding(padding: const EdgeInsets.only(bottom: 4), child: TextButton.icon(style:compactButtonStyle,icon:Icon(Icons.swap_horiz,size:17),label:Text('Seleccionar fuente',style:const TextStyle(fontSize:13)),onPressed:()=>Navigator.pop(ctx,'selectSource'))),
        Padding(padding: const EdgeInsets.only(bottom: 4), child: TextButton.icon(style: compactButtonStyle, icon: Icon(Icons.link, size: 17), label: Text('Gestionar fuentes alternativas',style:const TextStyle(fontSize:13)), onPressed: () => Navigator.pop(ctx, 'sources'))),
        if(_canAddToSourceGroup(c))Padding(padding: const EdgeInsets.only(bottom: 4), child: TextButton.icon(style:compactButtonStyle,icon:Icon(Icons.playlist_add,size:17),label:Text('Añadir a grupo de fuentes alternativas',style:const TextStyle(fontSize:13)),onPressed:()=>Navigator.pop(ctx,'addSourceGroup'))),
      ]))),
    ));
    if (!mounted) return;
    if (action == 'pip') await _chooseInternalPipChannel(c);
    if (action == 'selectSource') await _choosePlaybackSource(c);
    if (action == 'sources') await _manageSources(c);
    if (action == 'addSourceGroup') await _addToSourceGroup(c);
    if (action == 'favorite') await _toggleGuideFavorite(c);
    if (action == 'quickAccess') await _setQuickAccessChannel(c);
    if (action == 'hide') await _hideFromGuide(c.source,c.favoriteId,group:false);
    if (action == 'rename' || action == 'move' || action == 'logo') {
      await Future<void>.delayed(const Duration(milliseconds: 200));
      if (!mounted) return;
      if (action == 'rename') await _renameChannel(c);
      if (action == 'move') await _moveChannel(c);
      if (action == 'logo') await _chooseLogo(c);
    }
    if (action == 'epg') { await Future<void>.delayed(const Duration(milliseconds: 200)); if (mounted) await _assignEpg(c); }
    if (mounted) { _playerFocus.requestFocus(); _scheduleResize(); }
  }

  Future<void> _batchAssignEpg(String key) async {
    final rows=key=='Favoritos'?[for(final id in widget.favoriteOrder())if(_channelIndices.containsKey(id))_channelIndices[id]!]:(_groupRows[key]??const <int>[]);
    final seen=<String>{};
    final catalogues=<Map<String,String>,VisionEpgMatchIndex>{};
    final proposals=<_EpgProposal>[];
    for(final i in rows){
      final c=widget.epgPrincipal(widget.channels[i]);
      if(!seen.add(c.favoriteId))continue;
      final names=widget.epgNames(c);
      if(names.containsKey(widget.rawEpgId(c)))continue;
      final index=catalogues.putIfAbsent(names,()=>VisionEpgMatchIndex(names,_normalizeIptvSearch));
      final match=index.match([_name(c),c.name,c.tvgId]);
      proposals.add(_EpgProposal(c,_name(c),_logo(c),names,match.$1,match.$2));
      if(proposals.length%100==0){await Future<void>.delayed(Duration.zero);if(!mounted)return;}
    }
    if(!mounted)return;
    if(proposals.isEmpty){
      await _consultationDialog<void>(builder:(ctx)=>AlertDialog(title:Text('Asignar EPG automáticamente'),content:Text('Todos los canales de este grupo tienen EPG asignada.'),actions:[TextButton(autofocus:true,style:_iptvDialogButtonStyle,onPressed:()=>Navigator.pop(ctx),child:Text('OK'))]));
      return;
    }
    Map<_Channel,String>? selected;
    _epgBatchReview=true;
    try{
      selected=await _consultationDialog<Map<_Channel,String>>(builder:(_)=>_EpgBatchDialog(title:_groupLabel(key),proposals:proposals,onChoose:_chooseBatchEpg));
    }finally{
      _epgBatchReview=false;
      _lastInteraction=DateTime.now();
    }
    if(!mounted||selected==null||selected.isEmpty)return;
    try{
      final count=await widget.onBulkAssignEpg(selected);
      if(!mounted)return;
      _remoteCatalogSignature=null;_queueRemoteCatalog();
      setState((){
        final at=_guideAnchor??DateTime.now();
        _programmeIndex=_programmes(_highlightIndex).indexWhere((p)=>!at.isBefore(p.start)&&at.isBefore(p.stop));
        if(_verticalGuide)_syncVerticalProgramme(reset:true);
      });
      _scheduleGuidePage();
      await _consultationDialog<void>(builder:(ctx)=>AlertDialog(title:Text('Asignación EPG'),content:Text('$count asignaciones guardadas.'),actions:[TextButton(autofocus:true,style:_iptvDialogButtonStyle,onPressed:()=>Navigator.pop(ctx),child:Text('OK'))]));
    }catch(_){
      if(mounted)await _consultationDialog<void>(builder:(ctx)=>AlertDialog(title:Text('Asignación EPG'),content:Text('No se pudieron guardar las asignaciones. Inténtalo de nuevo.'),actions:[TextButton(autofocus:true,style:_iptvDialogButtonStyle,onPressed:()=>Navigator.pop(ctx),child:Text('OK'))]));
    }
  }

  Future<String?> _chooseBatchEpg(_EpgProposal p)async{
    try{
      return await _consultationDialog<String>(builder:(ctx){
        _epgManualRoute=ModalRoute.of(ctx);
        return _EpgChannelPicker(title:p.name,ids:p.names.keys.toList(),names:p.names,selectedId:p.id??'',allowReset:false);
      });
    }finally{
      _epgManualRoute=null;
      _lastInteraction=DateTime.now();
    }
  }

  Future<void> _assignEpg(_Channel c) async {
    final names = widget.epgNames(c);
    final ids = names.keys.toList();
    String? selected;
    try{
      selected=await showDialog<String>(context:context,barrierColor:Colors.black26,builder:(ctx){
        _epgManualRoute=ModalRoute.of(ctx);
        return _EpgChannelPicker(title:_name(c),ids:ids,names:names,selectedId:widget.rawEpgId(c));
      });
    }finally{
      _epgManualRoute=null;
      _lastInteraction=DateTime.now();
    }
    if (!mounted || selected == null) return;
    await widget.onAssignEpg(c, selected.isEmpty ? null : selected);
    _remoteCatalogSignature=null;_queueRemoteCatalog();
    if (mounted) setState(() { final at = _guideAnchor ?? DateTime.now(); _programmeIndex = _programmes(_highlightIndex).indexWhere((p) => !at.isBefore(p.start) && at.isBefore(p.stop)); });
  }

  static const _pipNative=MethodChannel('com.plezy/vision_internal_pip');
  _Channel? _pipChannel,_pipSource;
  bool _pipBusy=false,_pipAudio=false;
  int _pipGeneration=0;
  Timer? _pipDeadline,_pipOkHold;
  bool _pipMoving=false,_pipOkDown=false,_pipLong=false,_pipControlBusy=false;
  int _pipCorner=3,_pipOriginalCorner=3;
  String? _pipGroup;
  double? _pipMainVolume;
  void _pipThemeChanged(){if(_pipChannel!=null)unawaited(_pipDecoration());}
  Future<void> _pipDecoration()async{
    try{await _pipNative.invokeMethod<void>('decoration',{'corner':_pipCorner,'focused':_pipAudio,'moving':_pipMoving,'focusColor':_palette.focus.value.toSigned(32)});}catch(_){}
  }
  Future<void> _pipFocus(bool secondary)async{
    if(_pipChannel==null||_pipAudio==secondary)return;
    try{
      if(secondary){_pipMainVolume=_player?.state.volume.toDouble()??100;await _player?.setVolume(0);await _pipNative.invokeMethod<void>('audio',{'enabled':true});}
      else{await _pipNative.invokeMethod<void>('audio',{'enabled':false});await _player?.setVolume(_pipMainVolume??100);_pipMainVolume=null;}
      if(mounted)setState(()=>_pipAudio=secondary);
      await _pipDecoration();
    }catch(_){try{await _pipNative.invokeMethod<void>('audio',{'enabled':false});await _player?.setVolume(_pipMainVolume??100);}catch(_){}if(mounted)setState(()=>_pipAudio=false);_pipMainVolume=null;await _pipDecoration();}
  }
  void _pipMoveEnd({required bool save}){
    if(!_pipMoving)return;
    setState((){if(!save)_pipCorner=_pipOriginalCorner;_pipMoving=false;});
    unawaited(_pipDecoration());
    if(save)unawaited(SharedPreferences.getInstance().then((p)=>p.setInt('vision_iptv_pip_corner',_pipCorner)).then<void>((_){}));
  }
  List<int> _pipZapRows(_Channel c,String? group){
    final rows=group=='Favoritos'?[for(final id in widget.favoriteOrder())if(_channelIndices.containsKey(id))_channelIndices[id]!]:group=='Últimos canales'?[for(final id in _displayRecent)if(_channelIndices.containsKey(id))_channelIndices[id]!]:_groupRows[group??_groupKey(c.source,c.group)]??const <int>[];
    if(rows.any((i)=>widget.channels[i].favoriteId==c.favoriteId))return rows;
    return [for(var i=0;i<widget.channels.length;i++)if(widget.channels[i].source==c.source&&widget.channels[i].group==c.group&&(!widget.isHidden(widget.channels[i])||widget.isFavorite(widget.channels[i]))&&!widget.isIndividuallyHidden(widget.channels[i]))i];
  }
  Future<void> _pipZap(int delta)async{
    if(_pipControlBusy||_pipBusy||_switching||_sourceOpening||_pipChannel==null)return;
    _pipControlBusy=true;
    try{
      final secondary=_pipAudio;
      final current=secondary?_pipChannel!:_channel;
      final group=secondary?_pipGroup:_tunedGroup;
      final rows=_pipZapRows(current,group);
      final pos=rows.indexWhere((i)=>widget.channels[i].favoriteId==current.favoriteId);
      if(pos<0||rows.length<2)return;
      for(var n=1;n<rows.length;n++){
        final index=rows[(pos+delta*n+rows.length)%rows.length],c=widget.channels[index];
        if(_associatedIds((secondary?_channel:_pipChannel!).favoriteId).contains(c.favoriteId))continue;
        if(secondary){await _chooseInternalPipChannel(c,group:group,keepFocus:true);}
        else{await _switchChannel(index);}
        break;
      }
    }finally{_pipControlBusy=false;}
  }
  KeyEventResult? _pipKey(KeyEvent event){
    final key=event.logicalKey;
    final ok=key==LogicalKeyboardKey.select||key==LogicalKeyboardKey.enter||key==LogicalKeyboardKey.numpadEnter;
    final back=key==LogicalKeyboardKey.goBack||key==LogicalKeyboardKey.escape||key==LogicalKeyboardKey.browserBack;
    final left=key==LogicalKeyboardKey.arrowLeft,right=key==LogicalKeyboardKey.arrowRight,up=key==LogicalKeyboardKey.arrowUp,down=key==LogicalKeyboardKey.arrowDown;
    if(_pipMoving){
      if(ok){if(event is KeyUpEvent){if(_pipLong){_pipLong=false;_pipOkDown=false;}else _pipMoveEnd(save:true);}return KeyEventResult.handled;}
      if(back){if(event is KeyUpEvent)_pipMoveEnd(save:false);return KeyEventResult.handled;}
      if(left||right||up||down){if(event is KeyDownEvent){setState(()=>_pipCorner=left?_pipCorner&2:right?(_pipCorner&2)|1:up?_pipCorner&1:(_pipCorner&1)|2);unawaited(_pipDecoration());}return KeyEventResult.handled;}
      return KeyEventResult.handled;
    }
    if(ok&&_pipAudio){
      if(event is KeyDownEvent){_pipOkDown=true;_pipLong=false;_pipOkHold?.cancel();_pipOkHold=Timer(const Duration(milliseconds:500),(){if(mounted&&_pipOkDown&&_pipAudio&&_pipChannel!=null){setState((){_pipLong=true;_pipMoving=true;_pipOriginalCorner=_pipCorner;_showName=false;});unawaited(_pipDecoration());}});}
      if(event is KeyUpEvent){_pipOkHold?.cancel();final short=_pipOkDown&&!_pipLong;_pipOkDown=false;_pipLong=false;if(short&&!_pipControlBusy&&!_pipBusy){_pipControlBusy=true;unawaited(_pipAction(3).whenComplete(()=>_pipControlBusy=false));}}
      return KeyEventResult.handled;
    }
    if(left||right){if(event is KeyDownEvent&&!_pipControlBusy){_pipControlBusy=true;_timer?.cancel();setState(()=>_showName=false);unawaited(_pipFocus(!_pipAudio).whenComplete(()=>_pipControlBusy=false));}return KeyEventResult.handled;}
    if(up||down){if(event is KeyDownEvent)unawaited(_pipZap(up?1:-1));return KeyEventResult.handled;}
    return null;
  }
  bool _pipAllowed(_Channel source,{_Channel? primary}){
    final main=primary??_playingSource;
    if(source.url==main.url)return false;
    final provider=_visionRecorder.provider(source.url);
    final used=<String>{source.url};
    if(_visionRecorder.provider(main.url)==provider)used.add(main.url);
    for(final j in _visionRecorder.jobs.values){
      final url=j['url'];
      if(url is String&&_visionRecorder.provider(url)==provider&&(['recording','stopping'].contains(j['state'])||(j['state']=='scheduled'&&(j['start'] as num? ??0)<=DateTime.now().millisecondsSinceEpoch+15000)))used.add(url);
    }
    return used.length<=_visionRecorder.channelLimit(source)&&(_visionRecorder.provider(main.url)!=provider||used.length<=_visionRecorder.channelLimit(main));
  }
  Future<void> _closeInternalPip() async{
    _pipGeneration++;_pipDeadline?.cancel();_pipOkHold?.cancel();
    final restore=_pipAudio;
    if(_pipMoving)_pipCorner=_pipOriginalCorner;
    _pipMoving=false;_pipOkDown=false;_pipLong=false;
    _pipChannel=null;_pipSource=null;_pipAudio=false;_pipBusy=false;_pipGroup=null;
    try{await _pipNative.invokeMethod<void>('close');}catch(_){}
    if(restore){try{await _player?.setVolume(_pipMainVolume??100);}catch(_){}}_pipMainVolume=null;
    if(mounted)setState((){});
  }
  Future<void> _pipVisible(bool value) async{
    if(_pipChannel!=null){try{await _pipNative.invokeMethod<void>('visible',{'value':value});}catch(_){}}
  }
  Future<void> _pickInternalPip() async{
    if(_pipBusy||!mounted||!_ready||_player==null||_tsBuffer!=null)return;
    final all=<int>[for(var i=0;i<widget.channels.length;i++)if(i!=_channelIndex&&(!widget.isHidden(widget.channels[i])||widget.isFavorite(widget.channels[i]))&&!widget.isIndividuallyHidden(widget.channels[i]))i];
    if(all.isEmpty)return;
    final groups=<String,List<int>>{};
    final allowed=all.toSet();
    final favorites=[for(final id in widget.favoriteOrder())if(_channelIndices.containsKey(id)&&allowed.contains(_channelIndices[id]))_channelIndices[id]!];
    if(favorites.isNotEmpty)groups['Favoritos']=favorites;
    for(final source in _sourceLabels.keys){for(final group in _sourceGroups[source]??const <String>[]){final rows=(_groupRows[_groupKey(source,group)]??const <int>[]).where(allowed.contains).toList();if(rows.isNotEmpty)groups[(_sourceLabels[source]??source)+' / '+group]=rows;}}
    final names=groups.keys.toList();
    await _pipVisible(false);
    try{
      while(mounted){
        final choice=await _consultationDialog<int>(builder:(_)=>_VisionReminderMenu(title:'Seleccionar grupo PiP',rows:[(-2,'Buscar canal','Todas las listas',Icons.search),for(var i=0;i<names.length;i++)(i,names[i],'${groups[names[i]]!.length} canales',Icons.folder)]));
        if(choice==null||!mounted)return;
        List<int> rows;
        if(choice==-2){
          final query=await _askListField('Buscar canal PiP','',isUrl:false);
          if(query==null||!mounted)continue;
          final terms=_normalizeIptvSearch(query).trim().split(RegExp(r'\s+')).where((t)=>t.isNotEmpty);
          rows=all.where((i)=>terms.every((t)=>_normalizeIptvSearch(_name(widget.channels[i])).contains(t))).toList();
        }else{if(choice<0||choice>=names.length)return;rows=groups[names[choice]]!;}
        if(rows.isEmpty)continue;
        final chosen=await _consultationDialog<int>(builder:(_)=>_VisionReminderMenu(title:'Seleccionar canal PiP',rows:[for(final i in rows)(i,_name(widget.channels[i]),widget.channels[i].sourceName+' / '+widget.channels[i].group,Icons.tv)]));
        if(chosen==null||!mounted)continue;
        await _chooseInternalPipChannel(widget.channels[chosen],group:choice>=0&&names[choice]=='Favoritos'?'Favoritos':null);return;
      }
    }finally{if(mounted)await _pipVisible(!_smallVideo);}
  }
  Future<void> _chooseInternalPipChannel(_Channel c,{String? group,bool keepFocus=false}) async{
    if(!mounted||_closing!=null||_pipBusy||!_ready||_player==null||_tsBuffer!=null)return;
    if(_associatedIds(_channel.favoriteId).contains(c.favoriteId))return;
    await _visionRecorder.refreshConnections();
    if(!mounted)return;
    final preferred=_preferredTuneSource(c);
    final sources=[preferred,..._availableSources(c).where((s)=>s.favoriteId!=preferred.favoriteId)];
    final source=sources.where((s)=>_pipAllowed(s)).firstOrNull;
    if(source==null){await _consultationDialog<int>(builder:(_)=>const _VisionReminderMenu(title:'Conexiones insuficientes para PiP',subtitle:'El canal principal y las grabaciones tienen prioridad.',rows:[(0,'OK','',Icons.check)]));return;}
    final selectedGroup=group??(_verticalGuide?_verticalGroupKey:_preview?(_recentOnly?'Últimos canales':_selectedGroup):null)??_groupKey(c.source,c.group);
    await _openInternalPip(c,source,group:selectedGroup,focus:keepFocus&&_pipAudio);
    if(mounted){if(_verticalGuide)_closeVerticalGuide();else if(_preview)_finishPreview(false);await _pipVisible(true);}
  }
  Future<void> _openInternalPip(_Channel c,_Channel source,{String? group,bool focus=false}) async{
    await _closeInternalPip();
    if(!mounted||_closing!=null||_backgrounded)return;
    final generation=++_pipGeneration;
    _pipNative.setMethodCallHandler((call)async{
      if(!mounted||call.arguments!=_pipGeneration)return;
      if(call.method=='ready'){_pipDeadline?.cancel();setState(()=>_pipBusy=false);}
      if(call.method=='failed'){await _closeInternalPip();if(mounted)_tsNotify('No se pudo reproducir el canal PiP');}
    });
    final dash=Uri.parse(source.url).path.toLowerCase().endsWith('.mpd')||['dash','mpd'].contains(source.manifestType);
    String? license,licenseUrl;
    try{
      if(['clearkey','org.w3.clearkey'].contains(source.drmType)){(license,licenseUrl)=_visionClearKeyLicense(source.drmLicense);}
      final url=_visionSplitEligible(source,true,false)?await _visionSplitUrl(source.url):source.url;
      if(!mounted||generation!=_pipGeneration)return;
      final prefs=await SharedPreferences.getInstance();if(!mounted||generation!=_pipGeneration)return;
      _pipCorner=(prefs.getInt('vision_iptv_pip_corner')??3).clamp(0,3).toInt();
      setState((){_pipChannel=c;_pipSource=source;_pipGroup=group??_groupKey(c.source,c.group);_pipBusy=true;_showName=false;});
      _pipDeadline=Timer(const Duration(seconds:15),(){if(generation==_pipGeneration&&_pipBusy){unawaited(_closeInternalPip());if(mounted)_tsNotify('No se pudo abrir PiP');}});
      await _pipNative.invokeMethod<bool>('open',{'url':url,'dash':dash,'license':license,'licenseUrl':licenseUrl,'generation':generation});
      if(!mounted||generation!=_pipGeneration)return;
      await _pipDecoration();if(focus)await _pipFocus(true);
    }catch(_){if(generation==_pipGeneration){await _closeInternalPip();if(mounted)_tsNotify('No se pudo abrir PiP');}}
  }
  Future<void> _pipAction(int action) async{
    if(!mounted)return;
    if(action==1){await _pickInternalPip();return;}
    if(action==2&&_pipChannel!=null)await _pipFocus(!_pipAudio);
    if(action==3&&_pipChannel!=null){
      final old=_channel,oldSource=_playingSource,secondary=_pipSource;
      final oldGroup=_tunedGroup,newGroup=_pipGroup;
      final index=_channelIndices[_pipChannel!.favoriteId];
      await _closeInternalPip();
      if(index!=null&&secondary!=null){
        if(newGroup!=null){_tunedGroup=newGroup;_tunedRecent=newGroup=='Últimos canales';_restoreTuneContext();}
        await _switchChannel(index,manualSource:secondary);
        if(mounted&&_channelIndex==index&&_pipAllowed(oldSource))await _openInternalPip(old,oldSource,group:oldGroup);
      }
    }
    if(action==4)await _closeInternalPip();
  }
  Future<void> _options() async {
    final selected=_channel;
    final now=DateTime.now();
    final programme=(_guide[widget.epgId(selected)]??const <_Programme>[]).where((p)=>!now.isBefore(p.start)&&now.isBefore(p.stop)).firstOrNull;
    final recording=programme!=null&&_visionRecorder.activeId(selected,programme)!=null;
    final logo=_logo(selected);
    final originalFavorite=widget.isFavorite(selected);
    var favorite=originalFavorite;
    final epgId=widget.rawEpgId(selected);
    final epgNames=widget.epgNames(selected);
    final hasEpg=epgId.trim().isNotEmpty&&(epgNames.containsKey(epgId)||(_guide[widget.epgId(selected)]?.isNotEmpty??false));
    final items=<(String,IconData,bool,Color?)>[
      ('favorite',Icons.star_border,true,null),
      if(_availableSources(selected).length>1)('source',Icons.layers_outlined,true,null),
      if(_availableSources(selected).length>1&&_availableSources(selected).first.favoriteId!=_playingSource.favoriteId)('primary',Icons.vertical_align_top,true,null),
      if(_pipChannel==null)('pip',Icons.picture_in_picture_alt,Platform.isAndroid&&_ready&&!_failed&&_tsBuffer==null,null),
      if(_pipChannel!=null)...[('pipSwap',Icons.swap_horiz,!_pipBusy,null),('pipAudio',_pipAudio?Icons.volume_up:Icons.volume_off,!_pipBusy,null),('pipChannel',Icons.tv,!_pipBusy,null),('pipClose',Icons.close,true,Colors.redAccent)],
      if(programme!=null&&(recording||_visionRecorder.supported(_playingSource)))('record',recording?Icons.stop_circle_outlined:Icons.fiber_manual_record,true,Colors.redAccent),
      if(!hasEpg)('epg',Icons.calendar_today,true,null),
    ];
    _timer?.cancel();
    if(mounted)setState(()=>_showName=false);
    int index=_pipChannel==null?0:items.indexWhere((item)=>item.$1=='pipSwap');
    if(!items[index].$3)index=0;
    bool selectDown=false;
    String label(String action)=>switch(action){'favorite'=>favorite?'Quitar de favoritos':'Añadir a favoritos','source'=>'Elegir fuente alternativa','primary'=>'Establecer como fuente principal','pipSwap'=>'Intercambiar canales','pipAudio'=>_pipAudio?'Audio del canal principal':'Audio del canal PiP','pipChannel'=>'Cambiar canal PiP','pipClose'=>'Cerrar PiP','record'=>recording?'Detener grabación':'Grabar programa','epg'=>'Asignar EPG',_=>'PiP'};
    void activate(BuildContext ctx,StateSetter update,int n){
      if(!items[n].$3)return;
      if(items[n].$1=='favorite'){update(()=>favorite=!favorite);return;}
      Navigator.pop(ctx,items[n].$1);
    }
    final action=await _consultationDialog<String>(barrierColor:Colors.transparent,builder:(ctx)=>StatefulBuilder(builder:(ctx,update)=>Material(
      type:MaterialType.transparency,
      child:SafeArea(child:Align(alignment:Alignment.bottomCenter,child:Padding(padding:EdgeInsets.only(bottom:_pipChannel==null||_pipCorner<2?32:MediaQuery.sizeOf(ctx).width*.30*9/16+MediaQuery.sizeOf(ctx).height*.045+12),child:Focus(
        autofocus:true,
        onKeyEvent:(_,event){
          final k=event.logicalKey;
          if(k==LogicalKeyboardKey.arrowLeft||k==LogicalKeyboardKey.arrowRight){
            if(event is KeyDownEvent||event is KeyRepeatEvent){
              final delta=k==LogicalKeyboardKey.arrowRight?1:-1;
              update((){int next=index;do{next=(next+delta+items.length)%items.length;}while(!items[next].$3);index=next;});
            }
            return KeyEventResult.handled;
          }
          if(k==LogicalKeyboardKey.select||k==LogicalKeyboardKey.enter||k==LogicalKeyboardKey.numpadEnter){
            if(event is KeyDownEvent)selectDown=true;
            if(event is KeyUpEvent&&selectDown){selectDown=false;activate(ctx,update,index);}
            return KeyEventResult.handled;
          }
          if(k==LogicalKeyboardKey.goBack||k==LogicalKeyboardKey.escape||k==LogicalKeyboardKey.browserBack||k==LogicalKeyboardKey.contextMenu){
            if(event is KeyUpEvent)Navigator.pop(ctx);
            return KeyEventResult.handled;
          }
          return KeyEventResult.handled;
        },
        child:Column(mainAxisSize:MainAxisSize.min,children:[
          if(_pipChannel!=null)Padding(padding:const EdgeInsets.only(bottom:5),child:Text('PiP: ${_name(_pipChannel!)} · Audio: ${_pipAudio?'PiP':'Principal'}',style:TextStyle(color:_iptvColors.text,fontSize:13,shadows:const [Shadow(color:Colors.black,blurRadius:5)]))),
          Container(padding:const EdgeInsets.symmetric(horizontal:14,vertical:10),decoration:BoxDecoration(
            color:_iptvColors.background.withAlpha((_bannerOpacity*255/100).round()),borderRadius:BorderRadius.circular(14)),
            child:Row(mainAxisSize:MainAxisSize.min,children:[
              SizedBox(width:112,height:76,child:logo.isEmpty?Icon(Icons.tv,color:_iptvColors.text,size:58):Image.network(logo,fit:BoxFit.contain,errorBuilder:(_,_,_)=>Icon(Icons.tv,color:_iptvColors.text,size:58))),
              const SizedBox(width:16),
              for(var n=0;n<items.length;n++) Padding(padding:const EdgeInsets.symmetric(horizontal:5),child:GestureDetector(
                onTap:items[n].$3?()=>activate(ctx,update,n):null,
                child:Container(width:52,height:52,decoration:BoxDecoration(color:n==index?_iptvColors.focus:Colors.transparent,borderRadius:BorderRadius.circular(9)),
                  child:Icon(items[n].$1=='favorite'?(favorite?Icons.star:Icons.star_border):items[n].$2,size:32,
                    color:items[n].$1=='favorite'?(favorite?Colors.amber:Colors.white):!items[n].$3?_iptvColors.secondary.withValues(alpha:.45):n==index?_iptvColors.focusedText:items[n].$4??_iptvColors.text)),
              )),
            ])),
          const SizedBox(height:4),
          SizedBox(width:156.0+62.0*items.length,height:24,child:Stack(clipBehavior:Clip.none,children:[
            Positioned(left:142.0+62.0*index+31.0-100.0,width:200,child:Text(label(items[index].$1),textAlign:TextAlign.center,maxLines:1,
              style:const TextStyle(color:Colors.white,fontSize:12,shadows:[Shadow(color:Colors.black,blurRadius:4,offset:Offset(0,1))]))),
          ])),
        ]),
      )))),
    )));
    if(!mounted)return;
    if(favorite!=originalFavorite&&widget.isFavorite(selected)!=favorite){await widget.onFavorite(selected);if(mounted)setState((){});}
    if(!mounted)return;
    if(action=='epg')await _assignEpg(selected);
    if(action=='source')await _choosePlaybackSource(selected);
    if(action=='primary')await _promotePlayingSource();
    if(action=='pip'||action=='pipChannel')await _pipAction(1);
    if(action=='pipAudio')await _pipAction(2);
    if(action=='pipSwap')await _pipAction(3);
    if(action=='pipClose')await _pipAction(4);
    if(action=='record'&&programme!=null)await _programmeRecordAction(selected,programme);
    if(mounted)_playerFocus.requestFocus();
  }
  final _channelScroll = ScrollController();
  _Channel get _channel => widget.channels[_channelIndex];

  // Logical channel identity remains independent of the selected stream.
  List<List<String>> get _sourceAssociations {
    final raw=widget.custom['sourceAssociations'];
    if(raw is! List)return [];
    final used=<String>{};
    return [for(final group in raw.whereType<List>()) [for(final id in group.whereType<String>()) if(used.add(id))id]].where((g)=>g.length>1).toList();
  }
  List<String> _associatedIds(String id) => _sourceAssociations.firstWhere((g)=>g.contains(id),orElse:()=>[id]);
  bool get _failoverEnabled=>widget.custom['failoverEnabled']!=false;
  Future<void> _toggleFailover()async{
    if(!mounted)return;
    setState(()=>widget.custom['failoverEnabled']=!_failoverEnabled);
    if(!_failoverEnabled){_sourceRetry?.cancel();_sourceDeadline?.cancel();_sourceFailurePending=false;}
    else if(_sourceOpening&&!_ready){_armSourceDeadline();}
    await _saveCustom();
  }
  Future<void> _openFailoverSettings()async{
    int selected=0;
    while(mounted){
      final choice=await _consultationDialog<int>(builder:(_)=>_VisionReminderMenu(
        title:'Failover automático',subtitle:'Ajustes globales de fuentes alternativas',initialIndex:selected,rows:[
        (0,'Conmutación automática',_failoverEnabled?'Sí':'No',Icons.swap_horiz),
        (1,'Tiempo de espera','${_failoverSeconds} s',Icons.timer),
        (2,'Última fuente válida',_preferLastSource?'Sí':'No',Icons.check_circle_outline),
        (3,'Aviso de cambio',_failoverNotice?'Sí':'No',Icons.notifications),
        (4,'Detectar pantalla negra',_blackDetect?'Sí':'No',Icons.monitor),
        (5,'Tiempo pantalla negra','${_blackSeconds} s',Icons.timer),
        (-1,'Volver','',Icons.arrow_back),
      ]));
      if(!mounted||choice==null||choice<0||choice>5)return;
      selected=choice;
      if(choice==0){await _toggleFailover();continue;}
      setState((){
        if(choice==1){const values=[3,5,10,15];widget.custom['failoverSeconds']=values[(values.indexOf(_failoverSeconds)+1)%values.length];}
        if(choice==2)widget.custom['preferLastSource']=!_preferLastSource;
        if(choice==3)widget.custom['failoverNotice']=!_failoverNotice;
        if(choice==4){widget.custom['failoverBlackDetect']=!_blackDetect;_blackSince=null;}
        if(choice==5){const values=[5,10,15,20,30];widget.custom['failoverBlackSeconds']=values[(values.indexOf(_blackSeconds)+1)%values.length];_blackSince=null;}
      });
      if(choice==1&&_sourceDeadline?.isActive==true)_armSourceDeadline();
      await _saveCustom();
    }
  }
  bool get _blackDetect=>widget.custom['failoverBlackDetect']!=false;
  int get _blackSeconds {final v=widget.custom['failoverBlackSeconds'];return v is int&&[5,10,15,20,30].contains(v)?v:10;}
  int get _failoverSeconds {final value=widget.custom['failoverSeconds'];return value is int&&[3,5,10,15].contains(value)?value:10;}
  bool get _failoverNotice=>widget.custom['failoverNotice']!=false;
  bool get _preferLastSource=>widget.custom['preferLastSource']==true;
  _Channel? _sourceOverride;
  String? _sourceSessionId;
  final Set<String> _attemptedSources={};
  bool _sourceCycleAfterSuccess=false;
  Timer? _sourceDeadline, _sourceRetry;
  StreamSubscription<bool>? _sourceBuffering;
  bool _sourceFailurePending=false, _sourceOpening=false;
  int _sourceGeneration=0;
  String _sourceNotice='';
  Timer? _sourceNoticeTimer;
  _Channel get _playingSource=>_sourceOverride??_channel;
  String? _tunedGroup;
  bool _tunedRecent=false;
  Future<void> _saveTuneContext() async {
    final snapshot=jsonEncode({'id':_channel.favoriteId,'group':_tunedGroup,'recent':_tunedRecent,'source':_playingSource.toResumeJson()});
    final prefs=await SharedPreferences.getInstance();
    await prefs.setString('vision_iptv_tune_context',snapshot);
  }
  void _rememberTuneContext(){
    _tunedGroup=_verticalGuide?_verticalGroupKey:_selectedGroup;
    _tunedRecent=_verticalGuide?_verticalGroupKey=='Últimos canales':_recentOnly;
  }
  void _restoreTuneContext(){
    final key=_tunedGroup;
    if(key==null)return;
    final p=_groupParts(key);
    if(p!=null&&p[1]!=null){_expandedSources.add(p[0] as String);_groupTree=null;}
    if(_groups.contains(key)){_groupIndex=_groups.indexOf(key);_recentOnly=_tunedRecent;}
    else if(_tunedRecent){_recentOnly=true;}
  }
  _Channel _preferredTuneSource(_Channel channel){
    final sources=_availableSources(channel);
    if(sources.isEmpty)return channel;
    if(_failoverEnabled&&_preferLastSource){
      final last=widget.custom['lastWorkingSources'];
      if(last is Map){
        final anchor=_iptvAssociationPrincipals(widget.custom)[channel.favoriteId]??channel.favoriteId;
        final id=last[anchor]??last[channel.favoriteId];
        final remembered=sources.where((c)=>c.favoriteId==id).firstOrNull;
        if(remembered!=null)return remembered;
      }
    }
    return sources.first;
  }
  Future<void> _promotePlayingSource() async{
    final current=_playingSource.favoriteId;
    final ids=List<String>.of(_associatedIds(_channel.favoriteId));
    if(ids.length<2||ids.first==current||!ids.contains(current))return;
    final previous=ids.first;
    final anchor=_iptvAssociationPrincipals(widget.custom)[previous]??previous;
    final groups=_sourceAssociations.map((g)=>g.contains(previous)?[current,...g.where((id)=>id!=current)]:g).toList();
    final anchors=Map<String,dynamic>.from(widget.custom['sourceIdentityAnchors'] as Map? ?? {});
    anchors.remove(previous);anchors[current]=anchor;
    final last=Map<String,dynamic>.from(widget.custom['lastWorkingSources'] as Map? ?? {});
    for(final id in ids){last[id]=current;}
    setState((){widget.custom['sourceAssociations']=groups;widget.custom['sourceIdentityAnchors']=anchors;widget.custom['lastWorkingSources']=last;});
    await _saveCustom();
    await widget.onAssociationsChanged();
    visionDiscoverIptvChanged.value++;
    if(mounted){setState((){});_scheduleGuidePage();}
  }
  void _resetSourceSession(){
    _associationResume=false;
    _rememberTuneContext();
    _sourceGeneration++;_sourceDeadline?.cancel();_sourceRetry?.cancel();
    _sourceFailurePending=false;_sourceOpening=false;_sourceOverride=null;
    _sourceSessionId=_channel.favoriteId;_attemptedSources.clear();_sourceCycleAfterSuccess=false;
    final preferred=_preferredTuneSource(_channel);if(preferred.favoriteId!=_channel.favoriteId)_sourceOverride=preferred;
    _sourceNoticeTimer?.cancel();_sourceNotice='';
  }
  List<_Channel> _availableSources(_Channel c){
    final ids=_associatedIds(c.favoriteId);
    final byId={for(final item in widget.channels)item.favoriteId:item};
    return [for(final id in ids)if(byId.containsKey(id))byId[id]!];
  }
  void _announceSource(_Channel source){
    if(!_failoverNotice||!mounted)return;
    _sourceNoticeTimer?.cancel();
    setState(()=>_sourceNotice='Fuente: ${_name(source)} · ${source.sourceName} / ${source.group}');
    _sourceNoticeTimer=Timer(const Duration(seconds:4),(){if(mounted)setState(()=>_sourceNotice='');});
  }
  void _armSourceDeadline(){
    _sourceDeadline?.cancel();
    if(_screenOff||_backgrounded||_closing!=null)return;
    if(!_recoveringStartup&&(!_failoverEnabled||_associatedIds(_channel.favoriteId).length<2))return;
    final gen=_sourceGeneration;
    _sourceDeadline=Timer(Duration(seconds:_failoverSeconds),(){if(mounted&&gen==_sourceGeneration)_sourceFailure();});
  }
  bool _startupFallbackTried=false;
  bool _startupRecovery=true;
  bool get _recoveringStartup => _startupRecovery && widget.startFullscreen && !widget.fromDiscover && _autoFirstReady==null;
  Future<void> _exhaustedSources() async {
    if(!mounted || _closing!=null || _exiting)return;
    setState(()=>_failed=true);
    if(!_recoveringStartup)return;
    if(!_startupFallbackTried){
      _startupFallbackTried=true;
      final favorites=widget.favoriteOrder();
      if(favorites.isNotEmpty){
        final index=_channelIndices[favorites.first];
        if(index!=null && index!=_channelIndex){
          setState((){_groupIndex=_groups.indexOf('Favoritos').clamp(0,_groups.length-1).toInt();_recentOnly=false;});
          await _switchChannel(index);
          return;
        }
      }
    }
    _startupRecovery=false;
    _finishPreview(true);
  }
  void _sourceFailure(){
    if(_screenOff||_backgrounded)return;
    if(_associationTesting||_sharedTransition||_sharedWaiting||_sharedRecording!=null||_liveReleasedForRecording)return;
    if(!mounted||_exiting||_closing!=null)return;
    if(_tsBuffer!=null){_tsNotify('Error de reproducción del búfer');return;}
    _sourceDeadline?.cancel();
    if(!_recoveringStartup&&(!_failoverEnabled||_associatedIds(_channel.favoriteId).length<2)){
      setState(()=>_failed=true);_beginCatalog();return;
    }
    _sourceFailurePending=true;_beginCatalog();
    _sourceRetry?.cancel();
    final gen=_sourceGeneration;
    _sourceRetry=Timer(const Duration(milliseconds:150),(){if(mounted&&gen==_sourceGeneration)unawaited(_tryNextSource());});
  }
  Future<void> _tryNextSource() async {
    if(!mounted||_screenOff||_backgrounded||_exiting||_closing!=null||!_sourceFailurePending)return;
    if(_switching||_sourceOpening||_preparingCatalog){
      final gen=_sourceGeneration;
      _sourceRetry=Timer(const Duration(milliseconds:250),(){if(mounted&&gen==_sourceGeneration)unawaited(_tryNextSource());});return;
    }
    _sourceFailurePending=false;
    if(!_failoverEnabled){await _exhaustedSources();return;}
    final current=_playingSource.favoriteId;
    final sources=_availableSources(_channel);
    final currentIndex=sources.indexWhere((c)=>c.favoriteId==current);
    final freshAfterSuccess=_sourceCycleAfterSuccess;

    // A working source gets one more attempt at the end of the next cycle.
    if(freshAfterSuccess){_attemptedSources.clear();_sourceCycleAfterSuccess=false;}
    else {_attemptedSources.add(current);}
    final ordered=currentIndex<0?sources:[...sources.skip(currentIndex+1),...sources.take(currentIndex+1)];
    final candidates=ordered.where((c)=>!_attemptedSources.contains(c.favoriteId)&&_visionRecorder.connectionBlockers(c).isEmpty).toList();

    if(candidates.isEmpty){await _exhaustedSources();return;}
    await _selectPlaybackSource(candidates.first);
  }
  Future<void> _selectPlaybackSource(_Channel source,{bool manual=false}) async {
    if(!mounted||_exiting||_closing!=null||_switching||_sourceOpening)return;
    if(manual){if(!await _allowLiveConnection(source)||!mounted)return;}else if(_visionRecorder.connectionBlockers(source).isNotEmpty)return;
    if(_pipSource!=null&&!_pipAllowed(_pipSource!,primary:source))await _closeInternalPip();
    if(_pipAudio)await _pipFocus(false);
    if(_tsBuffer!=null){if(!await _tsConfirmEnd())return;try{await _player?.stop();}catch(_){}await _tsClear();if(!mounted||_closing!=null)return;}
    _sourceGeneration++;_sourceDeadline?.cancel();_sourceRetry?.cancel();_sourceFailurePending=false;
    if(manual){_attemptedSources.clear();_sourceCycleAfterSuccess=false;}
    _attemptedSources.add(source.favoriteId);
    _sourceSessionId=_channel.favoriteId;
    final old=_player;
    setState((){_switching=true;_sourceOverride=source;_ready=false;_failed=false;_technical='';_compactTechnical='';_statsAttempts=0;});
    _statsRetry?.cancel();_afrGeneration++;
    _announceSource(source);
    try {
      await _errors?.cancel();await _frames?.cancel();await _sourceBuffering?.cancel();
      _errors=null;_frames=null;_sourceBuffering=null;_player=null;
      if(old!=null){if(widget.afr){try{await old.clearVideoFrameRate();}catch(_){}}try{await old.dispose();}catch(_){}}
      if(!mounted||_closing!=null)return;
      _startup..reset()..start();
      await _start();
    } finally {_switching=false;}
  }
  Timer? _signalTimer;
  bool _signalBusy=false;
  int _signalGeneration=-1;
  String? _signalSource;
  DateTime? _blackSince;
  bool _signalValidated=false;
  bool get _signalEnabled=>Platform.isAndroid&&widget.useExoPlayer&&_failoverEnabled&&_blackDetect&&_associatedIds(_channel.favoriteId).length>1&&(_playingSource.drmType??'').isEmpty&&(_playingSource.drmLicense??'').isEmpty;
  bool get _signalEligible=>mounted&&!_backgrounded&&!_exiting&&_closing==null&&_tuned&&_ready&&!_failed&&!_switching&&!_sourceOpening&&!_sourceFailurePending&&!_associationTesting&&!_recordingPlayback&&!_sharedTransition&&!_sharedWaiting&&_sharedRecording==null&&!_liveReleasedForRecording&&_tsBuffer==null&&!_settingsOpen&&!_pipAudio&&_player!=null&&(!_smallVideo||_showGuidePreview);
  void _watchWorkingSource(){
    if(!_signalEnabled){_rememberWorkingSource();return;}
    _signalGeneration=_sourceGeneration;_signalSource=_playingSource.favoriteId;
    _blackSince=null;_signalValidated=false;
  }
  Future<void> _probeSignal() async{
    if(_signalBusy||!mounted||widget.settingsOnly)return;
    if(!_signalEligible||!_signalEnabled){_blackSince=null;return;}
    final generation=_sourceGeneration,source=_playingSource.favoriteId,player=_player;
    if(_signalGeneration!=generation||_signalSource!=source){
      _signalGeneration=generation;_signalSource=source;_blackSince=null;_signalValidated=false;
    }
    _signalBusy=true;
    try{
      final sample=await const MethodChannel('com.plezy/exo_player').invokeMapMethod<String,dynamic>('sampleVisionSignal').timeout(const Duration(seconds:2));
      if(!mounted||generation!=_sourceGeneration||source!=_playingSource.favoriteId||!identical(player,_player)||!_signalEligible||!_signalEnabled)return;
      if(sample==null||sample['black'] is! bool){_blackSince=null;return;}
      if(sample['black']==false||sample['silent']==false){
        _blackSince=null;
        if(!_signalValidated){_signalValidated=true;_rememberWorkingSource();}
        return;
      }
      if(sample['silent']!=true){_blackSince=null;return;}
      final now=DateTime.now();
      _blackSince??=now;
      if(now.difference(_blackSince!).inMilliseconds>=_blackSeconds*1000){
        _blackSince=null;
        final raw=widget.custom['lastWorkingSources'];
        if(raw is Map){final values=Map<String,dynamic>.from(raw);values.removeWhere((k,v)=>v==source&&_associatedIds(_channel.favoriteId).contains(k));widget.custom['lastWorkingSources']=values;await _saveCustom();}
        final prefs=await SharedPreferences.getInstance();
        final saved=_readIptvMap(prefs.getString('vision_iptv_tune_context'));
        final previous=saved['source'] is Map?_Channel.fromResumeJson(jsonEncode(saved['source'])):null;
        if(saved['id']==_channel.favoriteId&&previous?.favoriteId==source){saved.remove('source');await prefs.setString('vision_iptv_tune_context',jsonEncode(saved));}
        if(mounted&&generation==_sourceGeneration&&source==_playingSource.favoriteId&&_signalEligible){debugPrint('[VisionIPTV] persistent black and silence; failover');_sourceFailure();}
      }
    }catch(_){_blackSince=null;}finally{_signalBusy=false;}
  }
  void _rememberWorkingSource(){
    _attemptedSources.clear();_sourceCycleAfterSuccess=true;
    unawaited(_saveTuneContext());
    if(_associatedIds(_channel.favoriteId).length<2)return;
    final raw=widget.custom['lastWorkingSources'];
    final values=raw is Map?Map<String,dynamic>.from(raw):<String,dynamic>{};
    final ids=_associatedIds(_channel.favoriteId);
    if(ids.every((id)=>values[id]==_playingSource.favoriteId))return;
    for(final id in ids){values[id]=_playingSource.favoriteId;}
    widget.custom['lastWorkingSources']=values;unawaited(_saveCustom());
  }

  bool _associationTesting=false;
  Player? _associationPlayer;
  StreamSubscription<void>? _associationFrames;
  StreamSubscription<dynamic>? _associationErrors;
  final _associationVideoKey=GlobalKey();
  final _associationStatus=ValueNotifier<String>('OK prolongado para probar');
  Timer? _associationStatsRetry;
  int _associationStatsGeneration=0;
  bool _associationStatsReading=false;
  Future<void> _associationQueue=Future<void>.value();
  bool _associationWasTuned=false;
  bool _associationResume=false;
  Future<void> _releaseAssociationPlayer() async{
    _associationStatsGeneration++;_associationStatsRetry?.cancel();_associationStatsReading=false;
    await _associationFrames?.cancel();await _associationErrors?.cancel();
    _associationFrames=null;_associationErrors=null;
    final p=_associationPlayer;_associationPlayer=null;
    if(p!=null){try{await p.dispose();}catch(_){}}
  }
  void _resizeAssociation(){
    WidgetsBinding.instance.addPostFrameCallback((_){
      if(!mounted||!_associationTesting||_associationPlayer==null)return;
      final box=_associationVideoKey.currentContext?.findRenderObject();
      if(box is! RenderBox||!box.hasSize)return;
      final pos=box.localToGlobal(Offset.zero),dpr=MediaQuery.devicePixelRatioOf(context);
      final channel=MethodChannel(_associationPlayer is PlayerAndroid?'com.plezy/exo_player':'com.plezy/mpv_player');
      unawaited(channel.invokeMethod<void>('setIptvBounds',{'left':(pos.dx*dpr).round(),'top':(pos.dy*dpr).round(),'width':(box.size.width*dpr).round(),'height':(box.size.height*dpr).round()}).catchError((Object _){}));
    });
  }
  Future<void> _readAssociationStats(Player player,int generation,[int attempt=0]) async{
    if(!mounted||generation!=_associationStatsGeneration||!identical(player,_associationPlayer)||_associationStatsReading)return;
    _associationStatsReading=true;
    int? width,height;double? fps;
    try{
      final stats=player.providesNativeStats?await player.getStats():<String,dynamic>{};
      Future<String> field(String native,String property)async{
        final value=stats[native]??stats[property]??await player.getProperty(property);
        return value?.toString()??'';
      }
      width=int.tryParse(await field('videoWidth','video-params/w'));
      height=int.tryParse(await field('videoHeight','video-params/h'));
      fps=double.tryParse(await field('videoFps','container-fps'));
      if(fps==null||!fps.isFinite||fps<=0){try{fps=(await PlayerOutputFormat.read(player)).fps;}catch(_){}}
    }catch(_){}
    if(!mounted||generation!=_associationStatsGeneration||!identical(player,_associationPlayer))return;
    _associationStatsReading=false;
    if(!_associationStatus.value.startsWith('En reproducción'))return;
    final resolution=width!=null&&height!=null&&width>0&&height>0?'$width × $height':'Resolución —';
    final validFps=fps!=null&&fps.isFinite&&fps>0;
    final fpsText=validFps?'${fps!.round()} fps':'— fps';
    _associationStatus.value='En reproducción · $resolution · $fpsText';
    if((!validFps||width==null||height==null||width<=0||height<=0)&&attempt<12){
      _associationStatsRetry?.cancel();
      _associationStatsRetry=Timer(const Duration(milliseconds:600),()=>unawaited(_readAssociationStats(player,generation,attempt+1)));
    }
  }
  Future<void> _testAssociation(_Channel source){
    if(_pipChannel!=null)unawaited(_closeInternalPip());
    _associationQueue=_associationQueue.then((_)async{
      if(!mounted||_exiting||_closing!=null)return;
      if(!_associationTesting){
        if(!await _tsEndForOtherPlayback())return;
        _associationTesting=true;_associationWasTuned=_tuned&&_player!=null;
        _sourceGeneration++;_sourceDeadline?.cancel();_sourceRetry?.cancel();_sourceFailurePending=false;_statsRetry?.cancel();_afrGeneration++;
        await _errors?.cancel();await _frames?.cancel();await _sourceBuffering?.cancel();
        _errors=null;_frames=null;_sourceBuffering=null;
        final old=_player;_player=null;
        if(old!=null){if(widget.afr){try{await old.clearVideoFrameRate();}catch(_){}}try{await old.dispose();}catch(_){}}
        if(mounted)setState((){_ready=false;});
      }
      await _releaseAssociationPlayer();
      if(!mounted||_closing!=null)return;
      _associationStatus.value='Conectando · ${_name(source)}';
      try{
        final p=Player(useExoPlayer:widget.useExoPlayer,hardwareDecoding:true);_associationPlayer=p;
        _associationErrors=p.streams.error.listen((_){if(mounted&&identical(p,_associationPlayer))_associationStatus.value='No se pudo reproducir la fuente';});
        _associationFrames=p.streams.playbackRestart.listen((_){
          if(!mounted||!identical(p,_associationPlayer))return;
          if(!_associationStatus.value.startsWith('En reproducción'))_associationStatus.value='En reproducción';_resizeAssociation();
          unawaited(_readAssociationStats(p,_associationStatsGeneration));
        });
        try{if(widget.useExoPlayer)await p.setProperty('tunneled-playback','no');await p.setProperty('hwdec','mediacodec,mediacodec-copy');}catch(_){}
        _associationStatus.value='Abriendo · ${_name(source)}';_resizeAssociation();
        await _openVisionIptvMedia(p,source,widget.useExoPlayer,widget.forceHls).timeout(const Duration(seconds:15));
        _resizeAssociation();
      }catch(_){if(mounted)_associationStatus.value='No se pudo reproducir la fuente';}
    }).catchError((Object _){});
    return _associationQueue;
  }
  Widget _associationPreview(double videoHeight)=>ValueListenableBuilder<String>(valueListenable:_associationStatus,builder:(_,status,__){
    final p=_associationPlayer;final ready=status.startsWith('En reproducción');
    _resizeAssociation();
    return Column(crossAxisAlignment:CrossAxisAlignment.stretch,children:[
      Center(child:SizedBox(height:videoHeight,width:videoHeight*16/9,child:Stack(fit:StackFit.expand,children:[
        if(ready&&p!=null)CustomPaint(painter:_DiscoverVideoHole(_iptvLegacy(const Color(0xFF171C25),_iptvColors.panel))),
        SizedBox(key:_associationVideoKey,child:ready&&p!=null?SizedBox.expand():ColoredBox(color:Colors.black,child:Center(child:Icon(Icons.play_arrow,color:_iptvColors.secondary)))),
        if(!ready&&p!=null)Center(child:Icon(Icons.tv,color:_iptvColors.secondary)),
      ]))),
      SizedBox(height:18,child:Center(child:Text(ready?(status=='En reproducción'?'Leyendo resolución y FPS…':status.substring('En reproducción · '.length)):status,maxLines:1,overflow:TextOverflow.ellipsis,style:TextStyle(fontSize:11,color:_iptvColors.focus)))),
    ]);
  });
  Future<void> _finishAssociationPreview() async{
    await _associationQueue;
    if(!_associationTesting)return;
    await _releaseAssociationPlayer();_associationTesting=false;
    if(!mounted||_closing!=null)return;
    _associationStatus.value='OK prolongado para probar';
    if(_associationWasTuned){
      _associationResume=true;_switching=true;_ready=false;
      try{await _start();}finally{_switching=false;}
    }
    if(mounted){setState((){});_scheduleResize();}
  }
  bool _canAddToSourceGroup(_Channel channel) {
    // Never silently split or merge existing associations.
    return _associatedIds(channel.favoriteId).length == 1 && _sourceAssociations.isNotEmpty;
  }

  Future<void> _addToSourceGroup(_Channel channel) async {
    if (!_canAddToSourceGroup(channel)) return;
    final catalog = {for (final c in widget.channels) c.favoriteId: c};
    final groups = _sourceAssociations.where((g) => catalog.containsKey(g.first)).toList();
    groups.sort((a,b) => _normalizeIptvSearch(_name(catalog[a.first]!)).compareTo(_normalizeIptvSearch(_name(catalog[b.first]!))));
    if (groups.isEmpty) return;
    final chosen = await _consultationDialog<String>(builder: (ctx) => _ExistingSourceGroupPicker(
      channelName: _name(channel),
      entries: [for (final g in groups) (
        id: g.first,
        name: _name(catalog[g.first]!),
        origin: '${catalog[g.first]!.sourceName} / ${catalog[g.first]!.group}',
        count: g.length,
        logo: _logo(catalog[g.first]!),
      )],
    ));
    if (!mounted || chosen == null || _associatedIds(channel.favoriteId).length > 1) return;
    final updated = _sourceAssociations;
    final index = updated.indexWhere((g) => g.first == chosen);
    if (index < 0) return;
    updated[index].add(channel.favoriteId);
    setState(() { widget.custom['sourceAssociations'] = updated; });
    await _saveCustom();
    await widget.onAssociationsChanged();
    visionDiscoverIptvChanged.value++;
    if (mounted) { setState(() {}); _scheduleGuidePage(); }
  }

  Future<void> _manageSources(_Channel channel) async {
    final ids=List<String>.of(_associatedIds(channel.favoriteId));
    final originalIds=ids.toSet();
    final originalAnchor=_iptvAssociationPrincipals(widget.custom)[channel.favoriteId]??ids.first;
    final catalog={for(final c in widget.channels)c.favoriteId:c};
    String query=_name(channel).trim().split(RegExp(r'\s+')).take(3).join(' ');
    bool? saved;
    try{saved=await _consultationDialog<bool>(builder:(ctx)=>_SourceAssociationDialog(
      channelName:_name(channel), channelLogo:_logo(channel), channelId:channel.favoriteId,
      ids:ids, initialQuery:query,
      editQuery:(q)=>_askListField('Buscar',q,isUrl:false),
      search:(q){
        final terms=_normalizeIptvSearch(q).trim().split(RegExp(r'\s+')).where((t)=>t.isNotEmpty).toList();
        return catalog.values.where((c)=>terms.every((t)=>_normalizeIptvSearch('${_name(c)} ${c.name}').contains(t))).map((c)=>c.favoriteId).toList();
      },
      name:(id)=>catalog[id]==null?'Fuente no disponible':_name(catalog[id]!),
      origin:(id)=>catalog[id]==null?'':'(${catalog[id]!.sourceName}/${catalog[id]!.group})',
      members:_associatedIds,
      preview:_associationPreview,onTest:(id){final c=catalog[id];if(c!=null)unawaited(_testAssociation(c));},blockRelease:(key)=>_blockedGuideOk=key,
    ));}finally{await _finishAssociationPreview();}
    if(saved!=true||!mounted)return;
    final affected=ids.toSet()..addAll(originalIds);
    final groups=<List<String>>[];
    for(final group in _sourceAssociations){
      final remaining=group.where((id)=>!affected.contains(id)).toList();
      if(remaining.length>1)groups.add(remaining);
    }
    if(ids.length>1)groups.add(ids);
    final anchors=Map<String,dynamic>.from(widget.custom['sourceIdentityAnchors'] as Map? ?? {});
    anchors.removeWhere((key,value)=>!groups.any((g)=>g.first==key));
    if(ids.length>1)anchors[ids.first]=ids.contains(originalAnchor)?originalAnchor:ids.first;
    setState((){widget.custom['sourceIdentityAnchors']=anchors;widget.custom['sourceAssociations']=groups;});
    await _saveCustom();
    await widget.onAssociationsChanged();
    visionDiscoverIptvChanged.value++;
    if(mounted){setState((){});_scheduleGuidePage();}
  }
  Future<void> _choosePlaybackSource(_Channel channel) async {
    final sources=_availableSources(channel);
    if(sources.length<2)return;
    final activeId=_playingSource.favoriteId;
    final same=_tuned&&sources.any((c)=>c.favoriteId==activeId);
    final initial=sources.indexWhere((c)=>c.favoriteId==(same?activeId:channel.favoriteId));
    final recordingIds={for(var i=0;i<sources.length;i++)if(_visionRecorder.jobs.values.any((j)=>j['url']==sources[i].url&&['recording','stopping'].contains(j['state'])))i};
    final chosen=await _consultationDialog<int>(builder:(_)=>_VisionReminderMenu(
      title:'Seleccionar fuente · ${_name(channel)}',
      subtitle:_failoverEnabled?'Failover automático activado':'Failover automático desactivado',
      initialIndex:initial<0?0:initial,recordingIds:recordingIds,
      rows:[for(var i=0;i<sources.length;i++)(i,'${i+1}. ${_name(sources[i])}', '${sources[i].sourceName} / ${sources[i].group}${i==0?' · Principal':''}${same&&sources[i].favoriteId==_playingSource.favoriteId?' · Actual':''}',same&&sources[i].favoriteId==_playingSource.favoriteId?Icons.check_circle:Icons.play_arrow),(-1,'Cancelar','',Icons.arrow_back)]));
    if(!mounted||chosen==null||chosen<0||chosen>=sources.length)return;
    final source=sources[chosen];
    if(same){
      if(source.favoriteId!=_playingSource.favoriteId||_failed)await _selectPlaybackSource(source,manual:true);
      return;
    }
    final index=widget.channels.indexWhere((c)=>c.favoriteId==channel.favoriteId);
    if(index>=0)await _switchChannel(index,manualSource:source);
  }

  @override
  void initState() {
    super.initState();
    unawaited(_loadPalette());
    if (widget.settingsOnly) {
      _channelIndex = 0; _highlightIndex = 0;
      _preview = false; _showName = false;
      unawaited(_openSettings());
      return;
    }
    _footballTuneOwner=this;
    _remoteCommandTimer=Timer.periodic(const Duration(milliseconds:500),(_)=>unawaited(_pollRemoteCommand()));
    VisionGoalSurface.register(this,context,40,_goalContext);
    visionDiscoverIptvChanged.addListener(_queueRemoteCatalog);
    _visionPalette.addListener(_pipThemeChanged);
    _queueRemoteCatalog();
    _seenWriting.addAll(_visionRecorder.writing);
    _seenRecordingFailures.addAll(_visionRecorder.jobs.entries.where((e)=>e.value['state']=='failed'||e.value['state']=='interrupted').map((e)=>e.key));
    _visionRecorder.changes.addListener(_recordingChanged);
    _signalTimer=Timer.periodic(const Duration(seconds:1),(_)=>unawaited(_probeSignal()));
    _sharedRecordingTimer=Timer.periodic(const Duration(seconds:1),(_){unawaited(_checkSharedRecording());unawaited(_checkScheduledLiveConflicts());_flushRecordingNotices();});
    unawaited(_visionRecorder.initialize());
    unawaited(_loadReminders());
    _reminderTimer=Timer.periodic(const Duration(seconds:5),(_)=>unawaited(_checkReminders()));
    FocusManager.instance.addEarlyKeyEventHandler(_iptvEarlyKey);
    _consultationIdle = Timer.periodic(const Duration(seconds: 1), (_) => _checkConsultationIdle());
    _rebuildChannelIndices();
    if (_preparingCatalog) _catalogFallback = Timer(const Duration(seconds: 4), _beginCatalog);
    _channelIndex = widget.channels.indexOf(widget.channel!);
    if (_channelIndex < 0) _channelIndex = 0;
    _highlightIndex = _channelIndex;
    if(widget.fromDiscover&&widget.isFavorite(_channel))_groupIndex=_groups.indexOf('Favoritos');
    else if (!_showAllGroups) _groupIndex=_groups.indexOf(_fallbackGroup).clamp(0,_groups.length-1).toInt();
    _preview = !widget.startFullscreen;
    _showName = false;
    _tuned = widget.startFullscreen;
    _switching = _tuned;
    widget.guideSource.addListener(_guideChanged);
    _autoRefreshTimer = Timer.periodic(const Duration(seconds:15), (_) { unawaited(_runAutomaticRefresh()); });
    _clockTimer = Timer.periodic(const Duration(seconds: 30), (_) { if (mounted && (_preview || _verticalGuide || _showName)) setState(() {}); });
    if (_preview) _stepProgramme(0);
    WidgetsBinding.instance.addObserver(this);
    WidgetsBinding.instance.addPostFrameCallback((_) { if (mounted) { _scrollPreview(); unawaited(_initialScreenStart()); } });
  }

  Future<void> _initialScreenStart() async {
    if(Platform.isAndroid){
      _screenNative.setMethodCallHandler((call) async {
        if(call.method=='screenState'&&call.arguments is Map&&mounted){
          _applyScreenState(Map<dynamic,dynamic>.from(call.arguments as Map));
        }
      });
      try{
        final state=await _screenNative.invokeMapMethod<dynamic,dynamic>('state');
        if(mounted&&state!=null)_applyScreenState(state);
      }catch(_){}
    }
    if(mounted&&_tuned&&!_backgrounded&&!_screenOff&&_closing==null)await _start();
  }

  Future<void> _start() async {
    try {
      if (!mounted || _screenOff || _backgrounded || _closing != null) return;
      if(_sourceSessionId!=_channel.favoriteId){
        await _visionRecorder.refreshConnections();
        if(!mounted||_closing!=null)return;
        _resetSourceSession();
        if(widget.startFullscreen&&_autoFirstReady==null&&(!widget.fromDiscover||_fullscreenHandoff==null)){
          final prefs=await SharedPreferences.getInstance();
          final saved=_readIptvMap(prefs.getString('vision_iptv_tune_context'));
          final ids=_associatedIds(_channel.favoriteId);
          final matches=!widget.fromDiscover&&saved['id']==_channel.favoriteId;
          if(matches){
            _tunedGroup=saved['group'] as String?;_tunedRecent=saved['recent']==true;_restoreTuneContext();
          }
          final remembered=matches&&saved['source'] is Map?_Channel.fromResumeJson(jsonEncode(saved['source'])):null;
          final validRemembered=_failoverEnabled&&_preferLastSource&&remembered!=null&&ids.contains(remembered.favoriteId)&&_iptvLists(prefs).any((l)=>l['id']==remembered.source&&l['active']=='true');
          final last=widget.custom['lastWorkingSources'];
          final anchor=_iptvAssociationPrincipals(widget.custom)[_channel.favoriteId]??_channel.favoriteId;
          final lastId=last is Map?last[anchor]??last[_channel.favoriteId]:null;
          final desiredId=_failoverEnabled&&_preferLastSource?(validRemembered?remembered!.favoriteId:(ids.contains(lastId)?lastId:ids.first)):ids.first;
          // Quick start initially contains only the logical channel, not its alternatives.
          // Reuse a validated snapshot immediately; load the catalogue if necessary.
          if(_preparingCatalog&&ids.length>1&&((!validRemembered&&!widget.channels.any((c)=>c.favoriteId==desiredId))||_visionRecorder.jobs.values.any((j)=>j['state']=='recording'))){
            if(!_catalogStarted){_catalogStarted=true;_catalogFallback?.cancel();await _completeCatalog();}
            else{while(mounted&&_preparingCatalog&&_closing==null){await Future<void>.delayed(const Duration(milliseconds:50));}}
            if(!mounted||_closing!=null)return;
          }
          final sources=_availableSources(_channel);
          final preferred=sources.where((c)=>c.favoriteId==desiredId).firstOrNull??_preferredTuneSource(_channel);
          _sourceOverride=preferred;
          if(validRemembered){
            final savedSource=remembered!;
            _sourceOverride=sources.where((c)=>c.favoriteId==savedSource.favoriteId).firstOrNull??(_preparingCatalog?savedSource:preferred);
          }
        }
        final recordingSource=_activeRecordingSource(_channel);if(recordingSource!=null)_sourceOverride=recordingSource;
      }
      _startup.start();
      unawaited(_wakelock.setEnabled(true));
      await PlaybackCoordinator.instance.claimVideo();
      debugPrint('[VisionIPTV] claim: ${_startup.elapsedMilliseconds} ms');
      if (!mounted || _closing != null) return;
      final pending=_fullscreenHandoff;
      final adopt=widget.fromDiscover&&pending!=null&&pending.id==_channel.favoriteId;
      final player=adopt?pending.player:Player(useExoPlayer:widget.useExoPlayer,hardwareDecoding:true);
      if(adopt){_fullscreenHandoff=null;_sourceOverride=pending.source;_attemptedSources.add(pending.source.favoriteId);}
      _player = player;
      _errors = player.streams.error.listen((_) {
        if (mounted&&identical(player,_player)) _sourceFailure();
      });
      _sourceBuffering=player.streams.buffering.listen((buffering){if(!mounted||!identical(player,_player))return;if(_sharedRecording!=null||_sharedTransition){debugPrint('[VisionChase] shared buffering=$buffering pos=${player.state.position.inMilliseconds} indexed=${_sharedRecording?.seconds}');return;}if(_switching||!_ready||_tsBuffer!=null)return;if(buffering){_armSourceDeadline();}else{_sourceDeadline?.cancel();}});
      _frames = player.streams.playbackRestart.listen((_) {
        if (mounted&&identical(player,_player)&&_closing==null) {
          if (!_ready) {
            debugPrint('[VisionIPTV] playback restart: ${_startup.elapsedMilliseconds} ms');
          }
          final firstFrame = !_ready;
          _sourceDeadline?.cancel();_sourceRetry?.cancel();_sourceFailurePending=false;
          setState(() { _ready = true; _failed = false; });
          if(_tsBuffer!=null){if(_tsFrozenFrame!=null&&!_tsPaused)setState(()=>_tsFrozenFrame=null);_scheduleResize();return;}
          if(firstFrame&&!_associationResume)_watchWorkingSource();
          if(firstFrame&&_associationResume){_associationResume=false;if(widget.afr)unawaited(_matchIptvRate(player,_afrGeneration));}
          else if (firstFrame) { _autoFirstReady ??= DateTime.now(); _scheduleDiscoverWarm(); _lastInteraction = DateTime.now(); _beginCatalog(); unawaited(widget.onTuned(_channel)); if (widget.afr) unawaited(_matchIptvRate(player, _afrGeneration)); }
          _scheduleResize();
          unawaited(_readStats());
        }
      });
      if(adopt){
        setState((){_ready=true;_failed=false;_preview=false;_showName=false;});
        _autoFirstReady??=DateTime.now();_scheduleDiscoverWarm();_beginCatalog();
        _watchWorkingSource();unawaited(widget.onTuned(_channel));
        try{await player.setAudioPassthrough(widget.passthrough);}catch(_){}
        if(widget.afr)unawaited(_matchIptvRate(player,_afrGeneration));
        _scheduleResize();unawaited(_readStats());
        debugPrint('[VisionIPTV] Fullscreen adopted existing live player');
        return;
      }
      setState(() {});
      try {
        if (widget.useExoPlayer) {
          await player.setProperty('tunneled-playback', widget.tunneling ? 'yes' : 'no');
          await player.setProperty('hwdec', 'mediacodec,mediacodec-copy');
        } else {
          await player.setProperty('hwdec', 'mediacodec,mediacodec-copy');
          if (widget.buffer != 'normal') {
            final minimum = widget.buffer == 'minimum';
            for (final entry in <String, String>{
              'cache-pause-initial': minimum ? 'no' : 'yes',
              'cache-pause-wait': minimum ? '0' : '1',
              'cache-secs': minimum ? '1' : '3',
            }.entries) {
              try {
                await player.setProperty(entry.key, entry.value);
              } catch (error) {
                debugPrint('[VisionIPTV] buffer property ${entry.key}: $error');
              }
            }
          }
          debugPrint('[VisionIPTV] MPV buffer: ${widget.buffer}');
        }
      } catch (_) {
        // Keep the backend default if an optional setting is unsupported.
      }
      if (!mounted || _closing != null) return;
      try { await player.setAudioPassthrough(widget.passthrough); } catch (_) {}
      if(!mounted||_closing!=null||!identical(player,_player))return;
      await _openChannel(player);
    } catch (error) {
      _beginCatalog();
      debugPrint('[VisionDRM] playback preparation failed: ${error.runtimeType}');
      unawaited(_wakelock.setEnabled(false));
      if (mounted) _sourceFailure();
    } finally {
      _switching = false;
    }
  }

  Future<void> _openChannel(Player player) async {
      await _visionRecorder.refreshConnections();
      if(!mounted||_closing!=null||!identical(player,_player))return;
      final sharedKey=_sharedKey(_playingSource,reserve:true);
      final split=_visionSplitEligible(_playingSource,widget.useExoPlayer,widget.forceHls);
      if(sharedKey!=null&&!split){await _openSharedRecording(player,sharedKey);return;}
      if(sharedKey==null&&_visionRecorder.connectionBlockers(_playingSource).isNotEmpty){_attemptedSources.add(_playingSource.favoriteId);_sourceFailure();return;}
      _afrGeneration++;
      debugPrint('[VisionIPTV] opening: ${_startup.elapsedMilliseconds} ms');
      _attemptedSources.add(_playingSource.favoriteId);
      _sourceOpening=true;_armSourceDeadline();
      try{await _openVisionIptvMedia(player, _playingSource, widget.useExoPlayer, widget.forceHls);}finally{_sourceOpening=false;}
      debugPrint('[VisionIPTV] open returned: ${_startup.elapsedMilliseconds} ms');
      if (mounted) { _scheduleResize(); if (!_preview && _ready) unawaited(widget.onFullscreen(_channel)); _hideLater(); }
  }

  Future<void> _matchIptvRate(Player player, int generation) async {
    if (!Platform.isAndroid) return;
    try {
      for (var i = 0; i < 10; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 500));
        if (!mounted || _closing != null || player != _player || generation != _afrGeneration) return;
        final format = await PlayerOutputFormat.read(player);
        final fps = format.fps;
        if (!mounted || _closing != null || player != _player || generation != _afrGeneration) return;
        if (fps == null || !fps.isFinite || fps < 10 || fps > 120) continue;
        _afrSwitching = true;
        try { await player.setVideoFrameRate(fps, 0); }
        finally { _afrSwitching = false; }
        return;
      }
    } catch (_) { _afrSwitching = false; }
  }

  _VisionTimeshiftBuffer? _tsBuffer;
  bool _tsBusy=false,_tsPaused=true,_tsOpened=false,_tsPanel=true;
  int _tsFocus=1;
  LogicalKeyboardKey? _tsScrubKey;
  Future<void> _tsDirection(int direction) => _tsSeek(direction*_visionSeekSeconds);
  Timer? _tsTimer,_tsHideTimer,_tsSeekTimer,_tsProgressTimer;
  final Stopwatch _tsElapsed=Stopwatch();
  bool _tsSeeking=false,_tsProgress=false;
  int? _tsSeekTarget;
  int _tsSeekDelta=0;
  bool _tsConfirming=false,_tsLifecyclePaused=false;
  String _tsMessage='';
  Uint8List? _tsFrozenFrame;
  DateTime? _tsStartedAt;
  void _tsShowPanel(){
    if(!mounted||_tsBuffer==null)return;
    _tsHideTimer?.cancel();
    _tsProgressTimer?.cancel();
    setState((){_tsPanel=true;_tsProgress=false;});
    if(_bannerSeconds>0)_tsHideTimer=Timer(Duration(seconds:_bannerSeconds),(){if(mounted&&_tsBuffer!=null)setState(()=>_tsPanel=false);});
  }
  void _tsHidePanel(){
    _tsHideTimer?.cancel();
    if(mounted)setState(()=>_tsPanel=false);
  }
  Future<bool> _tsConfirmEnd() async {
    if(_tsBuffer==null)return true;
    if(_tsConfirming||_tsBusy||_tsSeeking||!mounted)return false;
    _tsConfirming=true;
    try{
      final choice=await _consultationDialog<int>(builder:(_)=>_VisionReminderMenu(title:'Finalizar Timeshift',subtitle:'Se perderá el contenido almacenado en el búfer. ¿Deseas continuar?',rows:const [(1,'OK','',Icons.check)]));
      return mounted&&choice==1;
    }finally{_tsConfirming=false;if(mounted)_playerFocus.requestFocus();}
  }
  Future<void> _tsResumePrompt() async {if(await _tsConfirmEnd()){await _tsLive();}}
  Future<bool> _tsEndForOtherPlayback() async {
    if(_tsBuffer==null)return true;
    if(!await _tsConfirmEnd())return false;
    await _tsLive();
    return mounted&&_tsBuffer==null;
  }
  Future<void> _tsStart() async {
    if(_pipChannel!=null)await _closeInternalPip();
    if(_sharedRecording!=null||_sharedWaiting||_sharedTransition)return;
    if(_tsBusy||_tsBuffer!=null||_switching||_sourceOpening||_closing!=null||!_ready||_player==null)return;
    _tsBusy=true;
    final player=_player!;
    try{
      final prefs=await SharedPreferences.getInstance();
      if(prefs.getBool('vision_iptv_timeshift')!=true)return;
      if(!widget.useExoPlayer||widget.forceHls||!_visionRecorder.supported(_playingSource)){_tsNotify('Timeshift disponible solo con ExoPlayer y MPEG-TS');return;}
      final source=_playingSource;
      await _visionRecorder.refreshConnections();
      if(_visionRecorder.connectionBlockers(source,reserveSoon:true).any((key)=>_visionRecorder.jobs[key]?['url']!=source.url)){if(mounted)_tsNotify('Timeshift no disponible: conexión reservada para grabación');return;}
      final remote=Platform.isAndroid&&(prefs.getBool('vision_iptv_timeshift_smb')??false);
      final rawGb=prefs.getInt('vision_iptv_timeshift_gb')??5;
      final gb=_timeshiftSizes.contains(rawGb)?rawGb:5;
      if(!remote){
        final storage=await _visionRecorder.storage();
        if((storage['free'] as num? ?? 0)<_VisionTimeshiftBuffer.reserveBytes+32*1024*1024){if(mounted)_tsNotify('Espacio insuficiente para Timeshift');return;}
      }
      if(!mounted||_closing!=null||!identical(player,_player))return;
      _sourceDeadline?.cancel();_sourceRetry?.cancel();_sourceFailurePending=false;
      final captureUrl=_visionSplitEligible(source,widget.useExoPlayer,widget.forceHls)?await _visionSplitUrl(source.url):source.url;
      if(!mounted||_closing!=null||!identical(player,_player))return;
      final session=_VisionTimeshiftBuffer(captureUrl,remote:remote,maxBytes:remote?gb*1024*1024*1024:_VisionTimeshiftBuffer.localMaxBytes,canContinue:() async {
        if(!mounted||_closing!=null)return false;
        await _visionRecorder.refreshConnections();
        if(_visionRecorder.connectionBlockers(source,reserveSoon:true).any((key)=>_visionRecorder.jobs[key]?['url']!=source.url))return false;
        if(remote)return true; // SMB worker checks reserve before every segment write.
        final disk=await _visionRecorder.storage();
        return (disk['free'] as num? ?? 0)>_VisionTimeshiftBuffer.reserveBytes+32*1024*1024;
      },changed:(){if(mounted&&_tsBuffer!=null)setState((){});});
      setState((){_tsBuffer=session;_tsPaused=true;_tsOpened=false;_tsPanel=true;_tsFocus=1;_showName=false;_tsMessage='';});
      _timer?.cancel();
      // Keep the native video surface paused; subscribe the buffer to the
      // existing hub before the viewer is ever switched to its HLS playlist.
      _tsStartedAt=DateTime.now();
      _tsElapsed..reset()..start();
      await player.pause();
      await session.start();
      if(!await session.attached.timeout(const Duration(seconds:15),onTimeout:()=>false))throw StateError('No se pudo conectar el búfer');
      if(!mounted||_closing!=null||_tsBuffer!=session){await session.close();return;}
      debugPrint('[VisionTS] split buffer attached; native frame retained');
      _tsShowPanel();
      _tsTimer?.cancel();
      _tsTimer=Timer.periodic(const Duration(seconds:1),(_){if(mounted&&_tsBuffer!=null)setState((){});});
    }catch(e){if(mounted){await _tsClear();if(_closing==null&&identical(player,_player)){try{await _openChannel(player);}catch(_){_sourceFailure();}}_tsNotify('No se pudo iniciar Timeshift');}}
    finally{_tsBusy=false;if(mounted)setState((){});}
  }
  void _tsNotify(String message){
    if(!mounted)return;
    setState(()=>_tsMessage=message);
    Future<void>.delayed(const Duration(seconds:4),(){if(mounted&&_tsMessage==message)setState(()=>_tsMessage='');});
  }
  Future<void> _tsClear({bool closeBuffer=true}) async {
    final session=_tsBuffer;_tsBuffer=null;
    _tsTimer?.cancel();_tsTimer=null;_tsHideTimer?.cancel();_tsHideTimer=null;
    _tsSeekTimer?.cancel();_tsProgressTimer?.cancel();_tsSeekTarget=null;_tsProgress=false;_tsSeekDelta=0;_tsElapsed..stop()..reset();
    _tsOpened=false;_tsPaused=true;_tsFrozenFrame=null;_tsStartedAt=null;
    _tsScrubKey=null;
    if(closeBuffer&&session!=null)await session.close();
  }
  Future<void> _tsToggle() async {
    if(_tsBusy||_tsSeeking)return;
    _tsSeekTimer?.cancel();_tsSeekTarget=null;
    final session=_tsBuffer,player=_player;
    if(session==null){await _tsStart();return;}
    if(player==null)return;
    _tsBusy=true;
    try{
      if(!_tsOpened){
        if(!session.available){_tsNotify(session.ended?'No hay vídeo almacenado':'Preparando búfer…');return;}
        _tsPaused=false;
        try{await player.open(Media(session.url),isLive:true,play:true);}catch(_){_tsPaused=true;rethrow;}
        if(!mounted||_tsBuffer!=session)return;
        _tsOpened=true;
      }else if(_tsPaused){await player.play();_tsPaused=false;}
      else{await player.pause();_tsPaused=true;}
    }catch(_){_tsNotify('No se pudo reproducir el búfer');}
    finally{_tsBusy=false;if(mounted&&_tsBuffer!=null){if(_tsPaused){_tsFocus=1;_tsShowPanel();}else{_tsHidePanel();}}}
  }
  Future<void> _tsSeek(int delta,{bool preview=false}) async {
    final player=_player,session=_tsBuffer;
    if(_tsBusy||_tsConfirming||player==null||session==null||!_tsOpened)return;
    final maxMs=(session.seconds*1000).round();
    final origin=_tsSeekTarget??player.state.position.inMilliseconds;
    _tsSeekTarget=(origin+delta*1000).clamp(0,maxMs>1000?maxMs-1000:0).toInt();
    _tsSeekDelta=delta;
    if(!_tsPanel&&!_preview&&!_verticalGuide){
      _tsProgressTimer?.cancel();
      if(mounted)setState(()=>_tsProgress=true);
      _tsProgressTimer=Timer(const Duration(seconds:3),(){if(mounted)setState(()=>_tsProgress=false);});
    }else if(mounted){setState((){});}
    _tsSeekTimer?.cancel();
    if(!preview)_tsSeekTimer=Timer(const Duration(milliseconds:300),()=>unawaited(_tsDrainSeek()));
  }
  Future<void> _tsDrainSeek() async {
    if(_tsSeeking||_tsBusy||_tsConfirming||_tsSeekTarget==null)return;
    final player=_player,session=_tsBuffer;
    if(player==null||session==null||!_tsOpened){_tsSeekTarget=null;return;}
    _tsSeeking=true;
    try{
      while(mounted&&_tsScrubKey==null&&identical(_tsBuffer,session)&&identical(_player,player)&&_tsSeekTarget!=null){
        final target=_tsSeekTarget!;
        debugPrint('[VisionTS] seek target=${target}ms position=${player.state.position.inMilliseconds}ms');
        await player.seek(Duration(milliseconds:target));
        await Future<void>.delayed(const Duration(milliseconds:700));
        if(_tsScrubKey==null&&_tsSeekTarget==target)_tsSeekTarget=null;
      }
    }catch(e){_tsSeekTarget=null;_tsNotify('No se pudo desplazar el búfer');debugPrint('[VisionTS] seek: ${e.runtimeType}');}
    finally{_tsSeeking=false;if(mounted)setState((){});}
  }
  int get _tsPosition=>_tsOpened?((_tsSeekTarget??_player?.state.position.inMilliseconds??0)~/1000):0;
  // The upstream may deliver a burst of older TS packets on reconnect.
  // Show elapsed local time as an estimate of the live edge, not the sum of EXTINF.
  int get _tsDelay=>(_tsElapsed.elapsed.inSeconds-_tsPosition).clamp(0,1<<30).toInt();
  Widget _tsSeekProgress(){
    final b=_tsBuffer!;
    final total=b.seconds.floor(),pos=_tsPosition;
    final fraction=total<=0?0.0:(pos/total).clamp(0.0,1.0).toDouble();
    final base=_tsStartedAt??DateTime.now();
    return IgnorePointer(child:Container(padding:const EdgeInsets.symmetric(horizontal:20,vertical:12),decoration:BoxDecoration(color:_iptvColors.background.withAlpha(0xDD),borderRadius:BorderRadius.circular(10)),child:Column(mainAxisSize:MainAxisSize.min,children:[
      Row(mainAxisAlignment:MainAxisAlignment.center,children:[Icon(_tsSeekDelta<0?Icons.fast_rewind:Icons.fast_forward,color:_iptvColors.text,size:22),SizedBox(width:8),Text(_tsSeekDelta<0?'−$_visionSeekSeconds s':'+$_visionSeekSeconds s',style:TextStyle(color:_iptvColors.text,fontSize:15))]),
      SizedBox(height:8),
      Row(children:[Text(_clock(base.add(Duration(seconds:pos))),style:TextStyle(color:_iptvColors.secondary,fontSize:13)),const Spacer(),Text(b.ended?'Fin del búfer':'Directo · aprox. −${_tsClock(_tsDelay)}',style:TextStyle(color:_iptvColors.secondary,fontSize:13))]),
      SizedBox(height:6),
      ClipRRect(borderRadius:BorderRadius.circular(4),child:LinearProgressIndicator(value:fraction,minHeight:5,color:_iptvColors.accent,backgroundColor:Colors.white24)),
    ])));
  }
  Future<void> _tsLive() async {
    if(_tsBusy||_tsSeeking||_tsBuffer==null)return;
    _tsSeekTimer?.cancel();_tsSeekTarget=null;
    _tsBusy=true;
    final player=_player,session=_tsBuffer!;
    try{
      if(player!=null)await player.stop();
      await _tsClear(closeBuffer:false);
      if(!mounted||_closing!=null||player==null)return;
      setState((){_ready=false;_failed=false;});
      // Capture remains attached until the new live consumer starts.
      await _openChannel(player);
      final wait=Stopwatch()..start();
      while(mounted&&_closing==null&&identical(player,_player)&&!_ready&&!_failed&&wait.elapsedMilliseconds<5000){
        await Future<void>.delayed(const Duration(milliseconds:80));
      }
    }catch(_){if(mounted)_sourceFailure();}
    finally{
      try{await session.close();}catch(_){}
      _tsBusy=false;if(mounted)setState((){});
    }
  }
  Future<void> _tsAction(int id) async {
    if(id==0){await _tsDirection(-1);}else if(id==1){await _tsToggle();}else if(id==2){await _tsDirection(1);}else{await _tsLive();}
  }
  String _tsClock(int seconds)=>Duration(seconds:seconds<0?0:seconds).toString().split('.').first;
  Widget _tsOverlay(){
    final b=_tsBuffer!;
    final pos=_tsPosition;
    final total=b.seconds.floor();
    final offset=_tsDelay;
    final fraction=total<=0?0.0:(pos/total).clamp(0.0,1.0).toDouble();
    final base=_tsStartedAt??DateTime.now();
    final viewing=base.add(Duration(seconds:pos));
    final edge=b.ended?base.add(Duration(seconds:total)):base.add(_tsElapsed.elapsed);
    final current=(_guide[widget.epgId(_channel)]??const <_Programme>[]).where((p)=>!viewing.isBefore(p.start)&&viewing.isBefore(p.stop)).firstOrNull;
    final poster=current?.poster??'',logo=_logo(_channel);
    final source=_playingSource;
    Widget button(int id,IconData icon,String name)=>Semantics(button:true,label:name,child:GestureDetector(onTap:(){setState(()=>_tsFocus=id);unawaited(_tsAction(id));},child:Container(width:52,height:32,margin:const EdgeInsets.symmetric(horizontal:4),decoration:BoxDecoration(color:_tsFocus==id?_iptvColors.focus:_iptvColors.button,borderRadius:BorderRadius.circular(8)),child:Center(child:Icon(icon,size:22,color:_tsFocus==id? _iptvColors.focusedText :_iptvColors.text)))));
    return Container(padding:const EdgeInsets.all(16),decoration:BoxDecoration(color:_iptvColors.background.withAlpha((_bannerOpacity*255/100).round()),borderRadius:BorderRadius.circular(14)),child:Column(mainAxisSize:MainAxisSize.min,crossAxisAlignment:CrossAxisAlignment.start,children:[
      Row(crossAxisAlignment:CrossAxisAlignment.start,children:[
        if(_showBannerPoster&&poster.startsWith('http'))...[
          ClipRRect(borderRadius:BorderRadius.circular(7),child:Image.network(poster,width:96,height:144,cacheHeight:288,fit:BoxFit.contain,errorBuilder:(_,__,___)=>SizedBox.shrink())),SizedBox(width:16)],
        Expanded(child:Column(mainAxisSize:MainAxisSize.min,crossAxisAlignment:CrossAxisAlignment.start,children:[
          Row(children:[Expanded(child:Text('Información del programa',style:TextStyle(color:_iptvColors.focus,fontSize:13))),Text(current==null?_clock(viewing):'${_clock(current.start)} – ${_clock(current.stop)}',style:TextStyle(color:_iptvColors.secondary,fontSize:13))]),
          SizedBox(height:5),
          EpgColorText(current?.title??_name(_channel),maxLines:2,overflow:TextOverflow.ellipsis,style:TextStyle(color:_iptvColors.text,fontSize:19,fontWeight:FontWeight.bold)),
          SizedBox(height:5),
          Text('Timeshift · ${b.ended?'Búfer cerrado':_tsPaused?'En pausa':'En diferido'}',style:TextStyle(color:_iptvColors.focus,fontSize:14)),
          Row(children:[Expanded(flex:3,child:EpgColorText(current?.subtitle??'',maxLines:2,overflow:TextOverflow.ellipsis,style:TextStyle(color:_iptvColors.secondary,fontSize:13))),SizedBox(width:12),Flexible(flex:2,child:Align(alignment:Alignment.centerRight,child:Text('Fuente: ${source.sourceName} / ${source.group}',maxLines:1,overflow:TextOverflow.ellipsis,style:TextStyle(color:_iptvColors.secondary,fontSize:12))))]),
          if(current!=null&&current.displayDescription.isNotEmpty)...[SizedBox(height:8),EpgColorText(current.displayDescription,maxLines:4,overflow:TextOverflow.ellipsis,style:TextStyle(color:_iptvColors.text,fontSize:14))],
        ])),
      ]),
      SizedBox(height:12),
      Row(crossAxisAlignment:CrossAxisAlignment.center,children:[
        SizedBox(width:96,height:64,child:logo.isEmpty?Icon(Icons.tv,color:_iptvColors.text,size:36):Image.network(logo,cacheWidth:240,fit:BoxFit.contain,errorBuilder:(_,__,___)=>Icon(Icons.tv,color:_iptvColors.text,size:36))),
        SizedBox(width:16),
        Expanded(child:Column(mainAxisSize:MainAxisSize.min,children:[
          Row(children:[Text(_clock(viewing),style:TextStyle(color:_iptvColors.secondary,fontSize:14)),Expanded(child:Row(mainAxisAlignment:MainAxisAlignment.center,children:[Flexible(child:Text(_name(_channel),maxLines:1,overflow:TextOverflow.ellipsis,style:TextStyle(color:_iptvColors.text,fontSize:21,fontWeight:FontWeight.bold))),if(_showBannerTechnical&&_compactTechnical.isNotEmpty)...[SizedBox(width:12),Flexible(child:Text(_compactTechnical,maxLines:1,overflow:TextOverflow.ellipsis,style:TextStyle(color:_iptvColors.secondary,fontSize:13)))]])),Text(b.ended?_clock(edge):'● ${_clock(edge)}',style:TextStyle(color:b.ended?_iptvColors.secondary:Colors.redAccent,fontSize:14))]),
          SizedBox(height:8),
          ClipRRect(borderRadius:BorderRadius.circular(4),child:LinearProgressIndicator(value:fraction,minHeight:6,color:_iptvColors.accent,backgroundColor:Colors.white24)),
          SizedBox(height:5),
          Row(children:[Text('Aprox. −${_tsClock(offset)} del directo',style:TextStyle(color:_iptvColors.secondary,fontSize:12)),const Spacer(),Text('Búfer ${b.remote?'SMB':'local'}: ${(b.bytes/1048576).toStringAsFixed(0)} MB / ${b.remote?'${b.maxBytes~/1073741824} GB':'512 MB'}',style:TextStyle(color:_iptvColors.secondary,fontSize:12))]),
        ])),
      ]),
      if(b.reason.isNotEmpty)Text(b.reason,style:TextStyle(color:Colors.amber,fontSize:12)),
      if(_tsMessage.isNotEmpty)Text(_tsMessage,style:TextStyle(color:Colors.amber,fontSize:12)),
      SizedBox(height:12),
      Row(mainAxisAlignment:MainAxisAlignment.center,children:[button(0,Icons.fast_rewind,'−$_visionSeekSeconds s'),button(1,_tsPaused?Icons.play_arrow:Icons.pause,_tsPaused?'Reproducir':'Pausa'),button(2,Icons.fast_forward,'+$_visionSeekSeconds s'),button(3,Icons.live_tv,'Directo')]),
    ]));
  }
  KeyEventResult? _tsKey(KeyEvent event){
    final k=event.logicalKey;
    final media=k==LogicalKeyboardKey.mediaPlayPause||k==LogicalKeyboardKey.mediaPause||k==LogicalKeyboardKey.mediaPlay;
    final active=_tsBuffer!=null;
    if(!active&&!media)return null;
    if(!active&&media){if(event is KeyUpEvent&&k!=LogicalKeyboardKey.mediaPlay)unawaited(_tsStart());return KeyEventResult.handled;}
    if(_tsBusy||_tsConfirming)return KeyEventResult.handled;
    final scrub=k==LogicalKeyboardKey.mediaRewind||k==LogicalKeyboardKey.mediaFastForward||(!_tsPanel&&(k==LogicalKeyboardKey.arrowLeft||k==LogicalKeyboardKey.arrowRight));
    if(scrub||_tsScrubKey==k){
      if(event is KeyDownEvent||event is KeyRepeatEvent){
        if(!_tsOpened)return KeyEventResult.handled;
        _tsScrubKey=k;
        unawaited(_tsSeek((k==LogicalKeyboardKey.mediaRewind||k==LogicalKeyboardKey.arrowLeft?-1:1)*_visionSeekSeconds,preview:true));
      }else if(event is KeyUpEvent&&_tsScrubKey==k){
        _tsScrubKey=null;
        _tsSeekTimer?.cancel();_tsSeekTimer=Timer(const Duration(milliseconds:300),()=>unawaited(_tsDrainSeek()));
      }
      return KeyEventResult.handled;
    }
    if(event is! KeyUpEvent)return KeyEventResult.handled;
    if(media){
      if(k==LogicalKeyboardKey.mediaPause&&!_tsPaused||k==LogicalKeyboardKey.mediaPlay&&_tsPaused||k==LogicalKeyboardKey.mediaPlayPause)unawaited(_tsToggle());
    }else if(k==LogicalKeyboardKey.mediaStop){
      unawaited(_tsEndForOtherPlayback());
    }else if(k==LogicalKeyboardKey.mediaRewind||k==LogicalKeyboardKey.mediaFastForward){
      unawaited(_tsDirection(k==LogicalKeyboardKey.mediaRewind?-1:1));
    }else if(k==LogicalKeyboardKey.goBack||k==LogicalKeyboardKey.escape||k==LogicalKeyboardKey.browserBack){
      if(_tsPanel)_tsHidePanel();else _previewMode(true);
    }else if(k==LogicalKeyboardKey.select||k==LogicalKeyboardKey.enter){
      if(!_tsPanel){if(_tsPaused)unawaited(_tsToggle());else _tsShowPanel();}
      else unawaited(_tsAction(_tsFocus));
    }else if(k==LogicalKeyboardKey.arrowLeft||k==LogicalKeyboardKey.arrowRight){
      if(_tsPanel){setState(()=>_tsFocus=(_tsFocus+(k==LogicalKeyboardKey.arrowLeft?-1:1)+4)%4);_tsShowPanel();}
      else if(!_tsPaused)unawaited(_tsDirection(k==LogicalKeyboardKey.arrowLeft?-1:1));
    }else if(k==LogicalKeyboardKey.arrowUp||k==LogicalKeyboardKey.arrowDown){
      if(!_tsPaused&&!_tsPanel){final rows=_visibleIndices;if(rows.isNotEmpty){final pos=rows.indexOf(_channelIndex);unawaited(_switchChannel(rows[(pos+(k==LogicalKeyboardKey.arrowUp?1:-1)+rows.length)%rows.length]));}}
    }
    return KeyEventResult.handled;
  }
  bool _connectionPrompt=false;
  Future<bool> _allowLiveConnection(_Channel channel) async {
    if(_connectionPrompt)return false;
    _connectionPrompt=true;
    try{
      await _visionRecorder.refreshConnections();
      if(!mounted)return false;
      final blockers=_visionRecorder.connectionBlockers(channel);
      final shared=_sharedKey(channel);
      if(blockers.isEmpty||shared!=null)return true;
      final titles=blockers.map((key)=>_visionRecorder.jobs[key]?['title']?.toString()??'Grabación').join(' · ');
      final choice=await _consultationDialog<int>(builder:(_)=>_VisionReminderMenu(title:'Conflicto de conexiones',subtitle:'Grabación en curso: $titles. Para ver ${_name(channel)} debes detener la grabación.',rows:const [(0,'Mantener grabación','No cambiar de canal',Icons.videocam),(1,'Detener grabación y cambiar','',Icons.stop)]));
      if(choice!=1||!mounted)return false;
      for(final key in blockers){await _visionRecorder.cancel(key);}
      for(var i=0;i<30&&mounted;i++){
        await _visionRecorder.refreshConnections();
        if(_visionRecorder.connectionBlockers(channel).isEmpty)return true;
        await Future<void>.delayed(const Duration(milliseconds:250));
      }
      if(mounted)await _consultationDialog<int>(builder:(_)=>const _VisionReminderMenu(title:'Grabación todavía en curso',subtitle:'No se ha cambiado de canal.',rows:[(0,'Volver','',Icons.arrow_back)]));
      return false;
    }catch(_){return false;}finally{_connectionPrompt=false;}
  }
  _Channel? _activeRecordingSource(_Channel channel){
    final sources=_availableSources(channel);
    for(final source in sources){
      if(_visionRecorder.jobs.values.any((j)=>j['url']==source.url&&j['state']=='recording'))return source;
    }
    return null;
  }
  Future<void> _switchChannel(int index,{_Channel? manualSource}) async {
    final player = _player;
    if (!mounted || _closing != null || _switching || _sharedTransition || widget.channels.isEmpty) return;
    final recreate=_failed||player==null;
    final next = (index % widget.channels.length + widget.channels.length) % widget.channels.length;
    if (next == _channelIndex && _tuned && manualSource==null && !_failed&&!_liveReleasedForRecording) return;
    await _visionRecorder.refreshConnections();
    if(!mounted||_closing!=null||_switching)return;
    final selectedSource=manualSource??_activeRecordingSource(widget.channels[next])??_preferredTuneSource(widget.channels[next]);
    final target=selectedSource;
    if(!await _allowLiveConnection(target)||!mounted||_closing!=null||_switching)return;
    if(_pipSource!=null&&!_pipAllowed(_pipSource!,primary:target))await _closeInternalPip();
    _liveReleasedForRecording=false;
    if(_tsBuffer!=null){if(!await _tsConfirmEnd())return;if(!mounted||_closing!=null)return;try{await player?.stop();}catch(_){}await _tsClear();if(!mounted||_closing!=null)return;}
    _timer?.cancel();
    setState(() {
      _switching = true;
      _channelIndex = next;
      _tuned = true;
      _bannerProgramme = null; _bannerChannelId=null;
      if (_highlightIndex != next) {
        _highlightIndex = next;
        _guideAnchor = null; _timeShift = 0;
        _stepProgramme(0);
      }
      _showChannels = false;
      _ready = false;
      _failed = false;
      _pendingTuneBanner = _preview || _verticalGuide;
      _showName = !_pendingTuneBanner;
      _statsRetry?.cancel();_statsAttempts=0;
      _technical = ''; _compactTechnical='';
      _technicalVisible = false;
    });
    await _clearSharedRecording();
    _resetSourceSession();
    _sourceOverride=selectedSource;_attemptedSources.clear();_attemptedSources.add(selectedSource.favoriteId);
    _scheduleGuidePage();
    _afrGeneration++;
    _startup..reset()..start();
    try {
      if(recreate){
        await _errors?.cancel(); await _frames?.cancel(); await _sourceBuffering?.cancel();
        _errors=null;_frames=null;_sourceBuffering=null;
        _player=null;
        if(player!=null){if(widget.afr){try{await player.clearVideoFrameRate();}catch(_){}}try{await player.dispose();}catch(_){}}
        if(!mounted||_closing!=null)return;
        await _start(); return;
      }
      await player!.stop();
      if (!mounted || _closing != null) return;
      unawaited(_wakelock.setEnabled(true));
      await _openChannel(player!);
    } catch (error) {
      debugPrint('[VisionIPTV] channel switch failed: ${error.runtimeType}');
      if (mounted && _closing == null) _sourceFailure();
    } finally {
      _switching = false;
    }
  }

  List<int> get _popupIndices => _visibleIndices;

  void _scrollToHighlight() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_showChannels || !_channelScroll.hasClients) return;
      final position = _channelScroll.position;
      final target = (_popupIndices.indexOf(_highlightIndex) * 56.0 - position.viewportDimension / 2 + 28)
          .clamp(0.0, position.maxScrollExtent).toDouble();
      _channelScroll.jumpTo(target);
    });
  }

  void _toggleChannels() {
    setState(() {
      _showChannels = !_showChannels;
      _highlightIndex = _channelIndex;
    });
    if (_showChannels) {
      _timer?.cancel();
      _scrollToHighlight();
    } else {
      _hideLater();
    }
  }

  String _compactTechnical = '';
  Timer? _statsRetry;
  int _statsAttempts=0;
  Future<void> _readStats() async {
    final player = _player;
    if (player == null || _readingStats || _closing != null) return;
    _readingStats = true;
    final generation=_afrGeneration;
    try {
      final engine = await player.runtimePlayerType();
      final stats = player.providesNativeStats ? await player.getStats() : <String, dynamic>{};
      Future<String> field(String native, String property) async {
        final value = stats[native] ?? stats[property] ?? await player.getProperty(property);
        return value?.toString() ?? '—';
      }
      final values = await Future.wait([
        field('videoWidth', 'video-params/w'),
        field('videoHeight', 'video-params/h'),
        field('videoCodec', 'video-codec'),
        field('videoFps', 'container-fps'),
        field('audioCodec', 'audio-codec-name'),
        field('videoDroppedFrames', 'frame-drop-count'),
      ]);
      final decoder = engine.toLowerCase() == 'mpv' ? await field('hwdec-current', 'hwdec-current') : (stats['videoDecoderName']?.toString() ?? '—');
      if (widget.useExoPlayer) {
        debugPrint('[VisionIPTV] requested ExoPlayer; actual: $engine; decoder: $decoder; stats engine: ${stats['playerType']}');
      }
      final tunnel = stats['tunneledPlayback'];
      final tunnelInfo = tunnel is bool ? (tunnel ? ' · Tunneling activo' : ' · Tunneling inactivo') : '';
      var fps=double.tryParse(values[3]);
      if(fps==null||!fps.isFinite||fps<=0){try{fps=(await PlayerOutputFormat.read(player)).fps;}catch(_){}}
      if (mounted && _closing == null && identical(player, _player)&&generation==_afrGeneration) {
        final h=int.tryParse(values[1]);
        if((fps==null||!fps.isFinite||fps<=0)&&_statsAttempts++<8){_statsRetry?.cancel();_statsRetry=Timer(const Duration(milliseconds:600),(){if(mounted&&generation==_afrGeneration&&identical(player,_player)&&!_failed)unawaited(_readStats());});}
        final compact=[if(h!=null&&h>0)'${h}p',if(fps!=null&&fps.isFinite&&fps>0)'${fps.round()} fps'].join(' · ');
        setState(() { _compactTechnical=compact; _technical = '${engine.toUpperCase()} · ${values[0]} × ${values[1]} · ${values[2]} · ${values[3]} fps · Audio: ${values[4]} · Frames perdidos: ${values[5]}\nDecodificador: $decoder$tunnelInfo'; });
      }
    } catch (_) {
      // Stats are optional and must never interrupt live playback.
    } finally {
      _readingStats = false;
    }
  }

  void _hideLater() {
    _timer?.cancel();
    if (_bannerSeconds == 0) return;
    _timer = Timer(Duration(seconds: _bannerSeconds), () {
      if (mounted) setState(() { _showName = false; _bannerProgramme = null; _bannerChannelId=null; });
    });
  }

  Future<void> _close(){
    final background=_backgroundRelease;
    if(background!=null&&identical(_closing,background)){
      _backgroundRelease=null;
      return _closing=background.then((_)=>_release());
    }
    return _closing??=_release();
  }
  Future<void> _release() async {
    await _closeInternalPip();
    _sharedRecordingTimer?.cancel();await _clearSharedRecording();
    await _tsClear();
    _sourceGeneration++;_sourceDeadline?.cancel();_sourceRetry?.cancel();_sourceNoticeTimer?.cancel();await _sourceBuffering?.cancel();
    await _associationQueue;await _releaseAssociationPlayer();
    unawaited(_wakelock.setEnabled(false));
    await _errors?.cancel();
    await _frames?.cancel();
    final player = _player;
    _player = null;
    if (player != null) {
      if (widget.afr) { try { await player.clearVideoFrameRate(); } catch (_) {} }
      try { await player.dispose(); } catch (_) {}
    }
  }

  Future<void> _releaseLiveForBackground() async {
    _sourceGeneration++;_afrGeneration++;
    await _closeInternalPip();
    _sourceDeadline?.cancel();_sourceRetry?.cancel();_statsRetry?.cancel();
    _sourceFailurePending=false;
    await _errors?.cancel();await _frames?.cancel();await _sourceBuffering?.cancel();
    _errors=null;_frames=null;_sourceBuffering=null;
    final old=_player;_player=null;
    if(old!=null){
      try{await old.stop();}catch(_){}
      if(widget.afr){try{await old.clearVideoFrameRate();}catch(_){}}
      try{await old.dispose();}catch(_){}
    }
    if(_tsBuffer!=null)await _tsClear();
    await _clearSharedRecording();
    unawaited(_wakelock.setEnabled(false));
    if(mounted)setState(()=>_ready=false);
  }
  Future<void> _resumeLiveFromBackground() async {
    if(_resumingLive)return;
    final pending=_backgroundRelease;
    if(pending==null)return;
    _resumingLive=true;
    try{
      await pending;
      if(!mounted||_exiting||_backgrounded||!identical(_closing,pending))return;
      // Let an interrupted start or channel switch unwind before reopening.
      for(var i=0;i<40&&(_switching||_sourceOpening||_sharedTransition);i++){
        await Future<void>.delayed(const Duration(milliseconds:100));
        if(!mounted||_exiting||_backgrounded||!identical(_closing,pending))return;
      }
      if(!mounted||_exiting||_backgrounded||!identical(_closing,pending))return;
      _backgroundRelease=null;_closing=null;
      _switching=false;_sourceOpening=false;_sourceFailurePending=false;
      _sharedTransition=false;_sharedWaiting=false;
      _attemptedSources.clear();_sourceCycleAfterSuccess=false;
      _lastInteraction=DateTime.now();
      setState((){_ready=false;_failed=false;_technical='';_compactTechnical='';_statsAttempts=0;});
      if(_tuned&&!_liveReleasedForRecording){
        _switching=true;
        _startup..reset()..start();
        final recordingSource=_activeRecordingSource(_channel);if(recordingSource!=null)_sourceOverride=recordingSource;
        debugPrint('[VisionIPTV] restoring live playback after HOME/screen wake');
        await _start();
      }
      if(mounted&&!_backgrounded&&!_exiting&&_closing==null){
        _scheduleResize();
        if(ModalRoute.of(context)?.isCurrent==true)_playerFocus.requestFocus();
      }
    }finally{
      _resumingLive=false;
      if(mounted&&!_backgrounded&&!_exiting&&_backgroundRelease!=null&&identical(_closing,_backgroundRelease))unawaited(_resumeLiveFromBackground());
    }
  }

  void _suspendLive({required bool screen}){
    if(!mounted||_exiting)return;
    if(_recordingPlayback||_associationTesting)return;
    if(_backgroundRelease!=null){_backgrounded=true;return;}
    if(_closing!=null)return;
    if(_editingGroupOrder)_finishGroupOrder();
    if(_editingChannelOrder)_finishChannelOrder();
    _backgrounded=true;
    _blackSince=null;_sourceGeneration++;
    _sourceDeadline?.cancel();_sourceRetry?.cancel();_sourceNoticeTimer?.cancel();
    _sourceFailurePending=false;
    _syncRemoteNativeLive(clear:true);
    final release=Future<void>.microtask(_releaseLiveForBackground);
    _backgroundRelease=release;_closing=release;
    debugPrint('[VisionIPTV] suspend live playback for ${screen?'SCREEN_OFF':'HOME'}');
  }
  void _maybeResumeLive(){
    if(!mounted||_screenOff||_lifecycleInBackground||!_screenActivityStarted)return;
    _backgrounded=false;
    if(_backgroundRelease!=null)unawaited(_resumeLiveFromBackground());
  }
  void _applyScreenState(Map<dynamic,dynamic> state){
    if(!mounted||_exiting)return;
    _screenActivityStarted=state['started']!=false;
    final wasOff=_screenOff;
    _screenOff=state['interactive']==false;
    if(_screenOff){_tsLifecyclePaused=false;_suspendLive(screen:true);}
    else if(wasOff||_backgroundRelease!=null){_maybeResumeLive();}
  }
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if(state!=AppLifecycleState.resumed)_cancelProgrammeHold();
    if(state==AppLifecycleState.detached){unawaited(_close());return;}
    if(state==AppLifecycleState.paused){
      if(!_screenOff&&(_afrSwitching||_externalPicker))return;
      _lifecycleInBackground=true;
      if(!_screenOff&&_tsBuffer!=null){_tsLifecyclePaused=true;return;}
      _suspendLive(screen:_screenOff);
    }else if(state==AppLifecycleState.resumed){
      _lifecycleInBackground=false;
      if(_tsLifecyclePaused){_tsLifecyclePaused=false;if(mounted&&_tsBuffer!=null&&!_screenOff){unawaited(_tsResumePrompt());return;}}
      _maybeResumeLive();
    }
  }

  @override
  void dispose() {
    VisionGoalSurface.unregister(this);
    if(identical(_footballTuneOwner,this))_footballTuneOwner=null;
    _remoteCatalogTimer?.cancel();_remoteCommandTimer?.cancel();_discoverWarmTimer?.cancel();
    visionDiscoverIptvChanged.removeListener(_queueRemoteCatalog);
    _visionPalette.removeListener(_pipThemeChanged);
    _signalTimer?.cancel();
    if(Platform.isAndroid&&!widget.settingsOnly)_screenNative.setMethodCallHandler(null);
    _pipNative.setMethodCallHandler(null);_pipDeadline?.cancel();_pipOkHold?.cancel();_quickAccessOkHold?.cancel();_vodLongPressTimer?.cancel();
    _syncRemoteNativeLive(clear:true);
    if (!widget.settingsOnly) {
      FocusManager.instance.removeEarlyKeyEventHandler(_iptvEarlyKey);
      widget.guideSource.removeListener(_guideChanged);
      WidgetsBinding.instance.removeObserver(this);
    }
    _groupOrderSaveTimer?.cancel();
    if(_editingGroupOrder)_applyGroupOrder();
    _orderSaveTimer?.cancel();
    if(_editingChannelOrder)_applyChannelOrder();
    _consultationIdle?.cancel();
    _timer?.cancel();
    _channelScroll.dispose();
    _cancelProgrammeHold(rebuild:false); _backHold?.cancel(); _favoriteHold?.cancel(); _statusTimer?.cancel();
    _statsRetry?.cancel();
    _clockTimer?.cancel(); _guidePageTimer?.cancel(); _catalogFallback?.cancel(); _autoRefreshTimer?.cancel();
    _recNoticeTimer?.cancel();
    _sharedRecordingTimer?.cancel();
    _visionRecorder.changes.removeListener(_recordingChanged);
    _reminderTimer?.cancel();
    _verticalChannelsScroll.dispose(); _verticalProgrammesScroll.dispose(); _verticalSynopsisScroll.dispose(); _verticalGroupsScroll.dispose();
    _groupScroll.dispose();
    _settingsScroll.dispose();
    _previewScroll.dispose();
    _playerFocus.dispose();
    if (!widget.settingsOnly) unawaited(_close());
    super.dispose();
  }

  String _dateLabel(DateTime d) {
    const days = ['lun.', 'mar.', 'mié.', 'jue.', 'vie.', 'sáb.', 'dom.'];
    const months = ['ene.', 'feb.', 'mar.', 'abr.', 'may.', 'jun.', 'jul.', 'ago.', 'sep.', 'oct.', 'nov.', 'dic.'];
    final local = d.toLocal();
    return '${days[local.weekday - 1]}, ${local.day} ${months[local.month - 1]}';
  }
  String _slotLabel(DateTime d){
    final local=d.toLocal(),now=DateTime.now();
    return local.year==now.year&&local.month==now.month&&local.day==now.day
      ?_clock(local):'${_dateLabel(local)}, ${_clock(local)}';
  }

  Rect _verticalVideoRect(Size size) {
    final usable = (size.width - 40).clamp(1.0, 10000.0).toDouble();
    final width = (usable * .41 - 8).clamp(1.0, 10000.0).toDouble();
    final height = (width * 9 / 16).clamp(1.0, (size.height * .48).clamp(1.0,10000.0).toDouble()).toDouble();
    return Rect.fromLTWH(size.width - 20 - width, 44, width, height);
  }
  List<int> get _verticalRows {
    if(_editingChannelOrder&&_orderVertical)return _orderRows;
    final key = _verticalGroupKey ?? _groupKey(_channel.source,_channel.group);
    final rows = key == 'Favoritos' || key == 'Últimos canales' ? [for (final id in (key=='Favoritos'?widget.favoriteOrder():_displayRecent)) if (_channelIndices.containsKey(id) && (key=='Favoritos'||!widget.isHidden(widget.channels[_channelIndices[id]!])||widget.isFavorite(widget.channels[_channelIndices[id]!]))) _channelIndices[id]!] : (_groupRows[key] ?? const <int>[]);
    return rows;
  }
  int get _verticalSelected => (_verticalChannelIndex ?? _channelIndex).clamp(0,widget.channels.length-1).toInt();
  List<_Programme> get _verticalProgrammes => _verticalRows.isEmpty ? const <_Programme>[] : (_guide[widget.epgId(widget.channels[_verticalSelected])] ?? const <_Programme>[]);
  _Programme? get _verticalProgramme {
    final entries = _verticalProgrammes;
    return _verticalProgrammeIndex >= 0 && _verticalProgrammeIndex < entries.length ? entries[_verticalProgrammeIndex] : null;
  }
  void _syncVerticalProgramme({bool reset = false}) {
    final entries = _verticalProgrammes;
    final now = DateTime.now();
    final anchor = reset ? null : _verticalProgrammeStart;
    var index = anchor == null ? -1 : entries.indexWhere((p) => p.start == anchor);
    if (index < 0) index = entries.indexWhere((p) => !now.isBefore(p.start) && now.isBefore(p.stop));
    if (index < 0) index = entries.indexWhere((p) => p.start.isAfter(now));
    if (index < 0 && entries.isNotEmpty) index = entries.length - 1;
    _verticalProgrammeIndex = index;
    _verticalProgrammeStart = index < 0 ? null : entries[index].start;
  }
  bool _verticalDayStarts(List<_Programme> entries,int i) { if (i == 0) return true; final a = entries[i-1].start.toLocal(), b = entries[i].start.toLocal(); return a.year != b.year || a.month != b.month || a.day != b.day; }
  List<int?> _verticalScheduleRows(List<_Programme> entries) => [for (var i=0;i<entries.length;i++) ...[if (_verticalDayStarts(entries,i)) null, i]];
  void _scrollVertical(ScrollController controller,int index,double extent) {
    if (index < 0) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_verticalGuide || !controller.hasClients) return;
      final p = controller.position;
      final row = identical(controller,_verticalProgrammesScroll) ? _verticalScheduleRows(_verticalProgrammes).indexOf(index) : index;
      if (row < 0) return;
      final actualExtent = identical(controller,_verticalProgrammesScroll) ? _verticalProgrammeExtent : _verticalChannelExtent;
      controller.jumpTo((row * actualExtent - p.viewportDimension / 2 + actualExtent / 2).clamp(0.0,p.maxScrollExtent).toDouble());
    });
  }
  void _scrollVerticalBoth() {
    _scrollVertical(_verticalChannelsScroll,_verticalRows.indexOf(_verticalSelected),_verticalChannelExtent);
    _scrollVertical(_verticalProgrammesScroll,_verticalProgrammeIndex,_verticalProgrammeExtent);
  }
  void _openVerticalGuide() {
    unawaited(_pipVisible(false));
    if (_verticalGuide || _preview || _zooming) return;
    _timer?.cancel();
    _pendingChannelWrap = null; _fastScroll = false;
    setState(() {
      _verticalGuide = true; _showName = false; _showChannels = false;
      _verticalColumn = 0; _verticalChannelIndex = _channelIndex;
      _verticalGroupKey = _tunedRecent?'Últimos canales':_tunedGroup??(_selectedGroup == 'Favoritos' && !_recentOnly && widget.isFavorite(_channel) ? 'Favoritos' : _groupKey(_channel.source,_channel.group));
      _verticalProgrammeStart = null; _syncVerticalProgramme(reset:true);
    });
    if (_preparingCatalog) _beginCatalog();
    _scheduleResize(); _scheduleGuidePage(); _scrollVerticalBoth();
  }
  void _closeVerticalGuide() {
    if (!_verticalGuide) return;
    _pendingChannelWrap = null; _fastScroll = false;
    final showTune = _pendingTuneBanner; _pendingTuneBanner = false;
    setState(() {
      if (_verticalGroupKey == 'Favoritos' && widget.isFavorite(_channel)) {
        _recentOnly = false; _groupIndex = _groups.indexOf('Favoritos');
      } else if (_selectedGroup == 'Favoritos' && (!widget.isFavorite(_channel) || _verticalGroupKey != 'Favoritos')) {
        _recentOnly = false; _groupIndex = _groups.indexOf(_fallbackGroup).clamp(0,_groups.length-1).toInt();
      }
      _verticalGuide = false; _showName = showTune; _bannerProgramme = null; _bannerChannelId=null; _verticalChannelIndex = null; _verticalGroupKey = null;
    });
    if (showTune) _hideLater();
    unawaited(_pipVisible(true));
    _scheduleResize(); _scheduleGuidePage(); _playerFocus.requestFocus();
  }
  void _moveVertical(int delta, {bool wrap = true}) {
    if (_preparingCatalog) return;
    if (_verticalColumn == -2) { setState(()=>_moveMenu(delta)); return; }
    if (_verticalColumn == -1) { _moveVerticalGroup(delta); return; }
    if (_verticalColumn == 2) {
      if (_verticalSynopsisScroll.hasClients) { final p = _verticalSynopsisScroll.position; _verticalSynopsisScroll.jumpTo((p.pixels + delta * 42).clamp(0.0,p.maxScrollExtent).toDouble()); }
      return;
    }
    if (_verticalSynopsisScroll.hasClients) _verticalSynopsisScroll.jumpTo(0);
    if (_verticalColumn == 0) {
      final rows = _verticalRows;
      if (rows.isEmpty) return;
      final pos = rows.indexOf(_verticalSelected);
      if (!wrap && pos >= 0 && (pos + delta < 0 || pos + delta >= rows.length)) return;
      final next = rows[(pos + delta + rows.length) % rows.length];
      setState(() { _verticalChannelIndex = next; _verticalProgrammeStart = null; _syncVerticalProgramme(reset:true); });
      _scheduleGuidePage(); _scrollVerticalBoth();
    } else {
      final entries = _verticalProgrammes;
      if (entries.isEmpty) return;
      setState(() {
        _verticalProgrammeIndex = (_verticalProgrammeIndex + delta).clamp(0,entries.length-1).toInt();
        _verticalProgrammeStart = entries[_verticalProgrammeIndex].start;
      });
      _scrollVertical(_verticalProgrammesScroll,_verticalProgrammeIndex,_verticalProgrammeExtent);
    }
  }
  Future<void> _confirmVertical() async {
    if (_preparingCatalog || _switching) return;
    if (_verticalColumn == -2) { await _activateVerticalMenu(); return; }
    if (_verticalColumn == -1) { _chooseVerticalGroup(); return; }
    if (_verticalColumn == 2) { if (_verticalProgramme != null) await _withDialog(() => _programmeContext(direct: true)); return; }
    if (_verticalColumn == 0 || _verticalColumn == 1) {
      if (_verticalRows.isEmpty) return;
      if (_verticalColumn==1) { final p=_verticalProgramme; if(p==null)return; if(!_isOnAir(p)){await _withDialog(_programmeContext);return;} }
      final target = _verticalSelected;
      if (target == _channelIndex && !_failed) { _closeVerticalGuide(); return; }
      await _switchChannel(target);
      if (!mounted || !_verticalGuide) return;
      setState(() { _showName = false; _verticalChannelIndex = _channelIndex; _syncVerticalProgramme(reset:true); });
      _scheduleGuidePage(); _scrollVerticalBoth();
    }
  }
  Future<void> _activateVerticalMenu() async {
    switch (_menuIndex) {
      case 0:
      case 1:
      case 2:
        setState(() { _verticalGroupFocus = _menuIndex==0?_fallbackGroup:_menuIndex==1?'Favoritos':'Últimos canales'; });
        _chooseVerticalGroup(enterChannels:true);
        break;
      case 3:
        await _refreshGuideWithProgress();
        break;
      case 4:
        await _openSettings();
        break;
      case 7:
        await _withDialog(_manageRecordings);
        break;
      case 6:
        await _withDialog(_openIptvSearch);
        break;
      case 5:
        await _exitIptv();
        break;
    }
  }
  Future<void> _previousChannel() async {
    if (_switching || _preparingCatalog) return;
    for (final id in widget.recent()) {
      final index = _channelIndices[id];
      if (id == _channel.favoriteId || index == null || index == _channelIndex) continue;
      final c = widget.channels[index];
      if (widget.isIndividuallyHidden(c) || (widget.isHidden(c) && !widget.isFavorite(c))) continue;
      await _switchChannel(index);
      return;
    }
  }
  Widget _verticalGuidePanel(Rect video) {
    final rows = _verticalRows;
    final programmes = _verticalProgrammes;
    final programmeRows = _verticalScheduleRows(programmes);
    final selected = _verticalProgramme;
    final now = DateTime.now();
    final focusedChannel = widget.channels[_verticalSelected];
    final blue = _iptvColors.focus, surface = _iptvColors.button, header = _iptvLegacy(const Color(0xFF303847),_iptvColors.panel);
    final muted = _iptvColors.secondary;
    final key = _verticalGroupKey ?? _groupKey(_channel.source,_channel.group);
    final parts = _groupParts(key);
    final groupLabel = key == 'Favoritos' ? 'Todas las listas • Favoritos' : key == 'Todos' ? 'Todas las listas • Todos los canales' : parts == null ? _groupLabel(key) : '${_sourceLabels[parts[0]] ?? 'Lista IPTV'} • ${parts[1] == null || parts[1] == '' ? 'Todos' : parts[1]}';
    final date = now.toLocal();
    const days = ['lun.','mar.','mié.','jue.','vie.','sáb.','dom.'];
    const months = ['ene.','feb.','mar.','abr.','may.','jun.','jul.','ago.','sep.','oct.','nov.','dic.'];
    String dayLabel(DateTime d) {
      final local = d.toLocal();
      final today = DateTime(date.year,date.month,date.day);
      final day = DateTime(local.year,local.month,local.day);
      if (day == today) return 'Hoy';
      if (day == DateTime(date.year,date.month,date.day+1)) return 'Mañana';
      if (day == DateTime(date.year,date.month,date.day-1)) return 'Ayer';
      return '${days[local.weekday-1]} ${local.day} ${months[local.month-1]}';
    }
    _Programme? currentFor(_Channel c) {
      for (final p in _guide[widget.epgId(c)] ?? const <_Programme>[]) {
        if (!now.isBefore(p.start) && now.isBefore(p.stop)) return p;
      }
      return null;
    }
    double progress(_Programme p) => (now.difference(p.start).inSeconds / p.stop.difference(p.start).inSeconds.clamp(1,9999999)).clamp(0.0,1.0).toDouble();
    Widget logoFor(_Channel c,double width,double height,Color fg) {
      final logo = _logo(c);
      return SizedBox(width:width,height:height,child:logo.isEmpty?Icon(Icons.tv,color:fg,size:height*.6):Image.network(logo,cacheWidth:128,fit:BoxFit.contain,errorBuilder:(_,__,___)=>Icon(Icons.tv,color:fg,size:height*.6)));
    }
    Widget panel(Widget child) => DecoratedBox(decoration:BoxDecoration(color:surface,borderRadius:BorderRadius.circular(9)),child:ClipRRect(borderRadius:BorderRadius.circular(9),child:child));
    return Padding(padding:const EdgeInsets.fromLTRB(20,8,20,10),child:Column(children:[
      SizedBox(height:28,child:Row(children:[
        Expanded(child:Text(_editingGroupOrder?'Ordenando grupos · $_groupOrderHint':_editingChannelOrder?'Ordenando canales · $_channelOrderHint':'Plezy Vision  |  IPTV · Guía de programación',maxLines:1,overflow:TextOverflow.ellipsis,style:TextStyle(color:(_editingChannelOrder||_editingGroupOrder)?blue:muted,fontSize:15,fontWeight:FontWeight.w600))),
        Text('${days[date.weekday-1]}, ${date.day} ${months[date.month-1]} ${_clock(now)}',style:TextStyle(color:blue,fontSize:15,fontWeight:FontWeight.bold)),
      ])),
      SizedBox(height:8),
      Expanded(child:LayoutBuilder(builder:(_,constraints) {
        final rightWidth = video.width;
        final leftWidth = (constraints.maxWidth * .28).clamp(1.0,10000.0).toDouble();
        final headerHeight = (constraints.maxHeight * .10).clamp(35.0,52.0).toDouble();
        _verticalChannelExtent = ((constraints.maxHeight-headerHeight-8)/8).clamp(1.0,10000.0).toDouble();
        _verticalProgrammeExtent = ((constraints.maxHeight-headerHeight-8)/13).clamp(24.0,55.0).toDouble();
        final movableWidth = constraints.maxWidth-rightWidth-12;
        final programmeWidth = (movableWidth-leftWidth-10).clamp(1.0,10000.0).toDouble();
        final groupWidth = programmeWidth;
        final menuWidth = leftWidth;
        final groupKeys = _verticalGroups;
        _verticalGroupExtent = ((constraints.maxHeight-headerHeight-8)/12).clamp(30.0,55.0).toDouble();
        final groupPanel = SizedBox(width:groupWidth,child:panel(Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
          Container(height:headerHeight,color:header,padding:const EdgeInsets.symmetric(horizontal:10),alignment:Alignment.centerLeft,child:Text('Grupos',style:TextStyle(color:_iptvColors.text,fontSize:16,fontWeight:FontWeight.bold))),
          SizedBox(height:4),Expanded(child:ListView.builder(padding:const EdgeInsets.symmetric(horizontal:5),controller:_verticalGroupsScroll,itemExtent:_verticalGroupExtent,itemCount:groupKeys.length,cacheExtent:_verticalGroupExtent*2,addAutomaticKeepAlives:false,itemBuilder:(_,i){
            final g=groupKeys[i], p=_groupParts(g); final isHeader=p!=null&&p[1]==null; final focused=_verticalColumn==-1&&g==_verticalGroupFocus; final fg=focused? _iptvLegacy(_iptvColors.background,_iptvColors.focusedText) :_iptvColors.text;
            return Container(margin:const EdgeInsets.only(bottom:2),padding:EdgeInsets.only(left:p!=null&&!isHeader?20:8,right:8),decoration:BoxDecoration(color:focused?(_editingGroupOrder?blue:_iptvLegacy(const Color(0xFFE3EEFF),_iptvColors.focus)):g==key?_iptvLegacy(const Color(0xFF39485B),_iptvColors.button):Colors.transparent,borderRadius:BorderRadius.circular(6)),child:Row(children:[
              if(isHeader) Icon(_expandedSources.contains(p![0])?Icons.expand_more:Icons.chevron_right,color:fg,size:17) else if(g=='Favoritos') Icon(Icons.star_border,color:fg,size:16) else if(g=='Todos') Icon(Icons.list,color:fg,size:16),
              SizedBox(width:6),Expanded(child:Text(_groupLabel(g),maxLines:1,overflow:TextOverflow.ellipsis,style:TextStyle(color:fg,fontSize:14,fontWeight:isHeader?FontWeight.bold:FontWeight.normal))),
              if(_editingGroupOrder&&focused&&_groupOrderPicked)Icon(Icons.swap_vert,color:fg,size:20),
            ]));
          })),SizedBox(height:4),
        ])));
        final menuPanel = SizedBox(width:menuWidth,child:panel(Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
          Container(height:headerHeight,color:header,padding:const EdgeInsets.symmetric(horizontal:10),alignment:Alignment.centerLeft,child:Text('IPTV',style:TextStyle(color:_iptvColors.text,fontSize:16,fontWeight:FontWeight.bold))),
          SizedBox(height:4),
          Expanded(child:ListView.builder(padding:const EdgeInsets.symmetric(horizontal:5),itemExtent:_verticalGroupExtent,itemCount:_visibleMenuIndices.length,itemBuilder:(_,row){
            final i=_visibleMenuIndices[row];
            final focused=_verticalColumn==-2&&i==_menuIndex,fg=focused? _iptvLegacy(_iptvColors.background,_iptvColors.focusedText) :_iptvColors.text;
            return Container(margin:const EdgeInsets.only(bottom:2),padding:const EdgeInsets.symmetric(horizontal:8),decoration:BoxDecoration(color:focused?_iptvLegacy(const Color(0xFFE3EEFF),_iptvColors.focus):Colors.transparent,borderRadius:BorderRadius.circular(6)),child:Row(children:[Icon(_menuIcons[i],color:fg,size:18),SizedBox(width:8),Expanded(child:Text(_menuLabels[i],maxLines:2,overflow:TextOverflow.ellipsis,style:TextStyle(color:fg,fontSize:14))),if(i==7&&_visionRecorder.recordingCount>0)Text('● ${_visionRecorder.recordingCount}',style:TextStyle(color:Colors.redAccent,fontSize:12))]));
          })),
          if(_menuStatus.isNotEmpty) Padding(padding:const EdgeInsets.all(8),child:Text(_menuStatus,style:TextStyle(color:muted,fontSize:11))),
        ])));
        return Row(crossAxisAlignment:CrossAxisAlignment.start,children:[
          SizedBox(width:movableWidth,height:constraints.maxHeight,child:ClipRect(child:Stack(children:[
            AnimatedPositioned(duration:const Duration(milliseconds:180),curve:Curves.easeOutCubic,left:_verticalColumn==-2?0:_verticalColumn==-1?-(menuWidth+10):-(menuWidth+10+groupWidth+10),top:0,bottom:0,width:menuWidth+10+groupWidth+10+movableWidth,child:Row(children:[
          menuPanel,SizedBox(width:10),groupPanel,SizedBox(width:10),
          SizedBox(width:leftWidth,child:panel(Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
            Container(height:headerHeight,color:header,padding:const EdgeInsets.symmetric(horizontal:10),alignment:Alignment.centerLeft,child:Text(groupLabel,maxLines:2,overflow:TextOverflow.ellipsis,style:TextStyle(color:_iptvColors.text,fontSize:15,fontWeight:FontWeight.bold))),
            SizedBox(height:4),
            Expanded(child:_preparingCatalog ? Center(child:Text('Preparando guía…',style:TextStyle(color:muted))) :
              rows.isEmpty ? Center(child:Text('Sin canales',style:TextStyle(color:muted))) : ListView.builder(padding:const EdgeInsets.symmetric(horizontal:5),controller:_verticalChannelsScroll,itemExtent:_verticalChannelExtent,itemCount:rows.length,cacheExtent:_verticalChannelExtent*2,addAutomaticKeepAlives:false,itemBuilder:(_,i) {
                final index = rows[i], c = widget.channels[index];
                final chosen = index == _verticalSelected, focused = chosen && _verticalColumn == 0;
                final fg = focused ? _iptvLegacy(_iptvColors.background,_iptvColors.focusedText) : _iptvColors.text;
                final live = currentFor(c);
                final h = _verticalChannelExtent;
                return Container(key:ValueKey(c.favoriteId),margin:const EdgeInsets.only(bottom:2),padding:const EdgeInsets.symmetric(horizontal:7),
                  decoration:BoxDecoration(color:focused?(_editingChannelOrder?blue:_iptvLegacy(const Color(0xFFE3EEFF),_iptvColors.focus)):chosen?_iptvLegacy(const Color(0xFF39485B),_iptvColors.button):Colors.transparent,borderRadius:BorderRadius.circular(7)),
                  child:Row(children:[
                    logoFor(c,(h*.82).clamp(24.0,54.0).toDouble(),(h*.64).clamp(20.0,42.0).toDouble(),fg),
                    SizedBox(width:7),Expanded(child:Column(mainAxisAlignment:MainAxisAlignment.center,crossAxisAlignment:CrossAxisAlignment.start,children:[
                      _IptvMarquee(text:'${i+1}  ${_name(c)}',active:focused,style:TextStyle(color:fg,fontSize:14,fontWeight:FontWeight.w600)),
                      if (live != null) ...[
                        EpgColorText(live.title,maxLines:1,overflow:TextOverflow.ellipsis,style:TextStyle(color:focused?_iptvLegacy(const Color(0xFF34485E),_iptvColors.focusedText):blue,fontSize:12)),
                        SizedBox(height:3),
                        LinearProgressIndicator(value:progress(live),minHeight:2,color:focused?_iptvLegacy(const Color(0xFF307BD6),_iptvColors.accent):_iptvColors.accent,backgroundColor:focused?Colors.black26:Colors.white24),
                      ],
                    ])),
                    if(_editingChannelOrder&&focused&&_channelOrderPicked)Icon(Icons.swap_vert,color:fg,size:20),
                    if(_associatedIds(c.favoriteId).length>1)Icon(Icons.link,color:focused?fg:_iptvColors.focus,size:15),
                    if (widget.isFavorite(c)) Padding(padding:EdgeInsets.only(left:3),child:Icon(Icons.star,color:Colors.amber,size:12)),
                    if (index == _channelIndex) Icon(Icons.play_arrow,color:fg,size:15),
                  ]));
              })),
            SizedBox(height:4),
          ]))),
          SizedBox(width:10),
          SizedBox(width:programmeWidth,child:panel(Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
            Container(height:headerHeight,color:header,padding:const EdgeInsets.symmetric(horizontal:9),child:Row(children:[
              logoFor(focusedChannel,headerHeight*.85,headerHeight*.75,_iptvColors.text),
              SizedBox(width:8),Expanded(child:Column(mainAxisAlignment:MainAxisAlignment.center,crossAxisAlignment:CrossAxisAlignment.start,children:[
                Text(_name(focusedChannel),maxLines:1,overflow:TextOverflow.ellipsis,style:TextStyle(color:_iptvColors.text,fontSize:16,fontWeight:FontWeight.bold)),
                Text([focusedChannel.sourceName,focusedChannel.group].where((v)=>v.isNotEmpty).join(' • '),maxLines:1,overflow:TextOverflow.ellipsis,style:TextStyle(color:muted,fontSize:12)),
              ])),
            ])),
            SizedBox(height:4),
            Expanded(child:programmes.isEmpty?Center(child:Text('Sin programación',style:TextStyle(color:muted))):
              ListView.builder(padding:const EdgeInsets.symmetric(horizontal:5),controller:_verticalProgrammesScroll,itemExtent:_verticalProgrammeExtent,itemCount:programmeRows.length,cacheExtent:_verticalProgrammeExtent*2,addAutomaticKeepAlives:false,itemBuilder:(_,row) {
                final i = programmeRows[row];
                if (i == null) { final next = programmeRows[row+1]!; return Padding(padding:const EdgeInsets.symmetric(horizontal:7),child:Align(alignment:Alignment.centerLeft,child:Text(dayLabel(programmes[next].start),maxLines:1,overflow:TextOverflow.ellipsis,style:TextStyle(color:blue,fontSize:14,fontWeight:FontWeight.bold)))); }
                final p = programmes[i], chosen = i == _verticalProgrammeIndex, focused = chosen && _verticalColumn == 1;
                final live = !now.isBefore(p.start) && now.isBefore(p.stop);
                final fg = focused? _iptvLegacy(_iptvColors.background,_iptvColors.focusedText) :live?blue:_iptvColors.text;
                return Container(margin:const EdgeInsets.only(bottom:2),padding:const EdgeInsets.symmetric(horizontal:7),
                  decoration:BoxDecoration(color:focused?_iptvLegacy(const Color(0xFFE3EEFF),_iptvColors.focus):chosen?_iptvLegacy(const Color(0xFF39485B),_iptvColors.button):Colors.transparent,borderRadius:BorderRadius.circular(6)),
                  child:Row(children:[
                    SizedBox(width:50,child:Text(_clock(p.start),style:TextStyle(color:fg,fontSize:13))),
                    Expanded(child:EpgColorText(p.title,maxLines:1,overflow:TextOverflow.ellipsis,style:TextStyle(color:fg,fontSize:14,fontWeight:focused?FontWeight.w600:FontWeight.normal))),
                    _recordingMark(widget.channels[_verticalSelected],p),
                    if(_reminders.containsKey(_reminderId(widget.channels[_verticalSelected],p)))Icon(Icons.notifications,color:focused?fg:Colors.amber,size:14),
                    if (live) Icon(Icons.play_arrow,color:fg,size:13),
                  ]));
              })),
            SizedBox(height:4),
          ]))),
          ])),
          if (_settingsOpen) Positioned.fill(child:_iptvSettingsPanel()),
          ]))),
          SizedBox(width:12),
          SizedBox(width:rightWidth,child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
            if (_showGuidePreview) SizedBox(height:video.height) else if (selected!=null && selected.poster.startsWith('http')) SizedBox(height:(constraints.maxHeight*.48).clamp(1.0,constraints.maxHeight).toDouble(),width:rightWidth,child:Padding(padding:const EdgeInsets.all(3),child:ClipRRect(borderRadius:BorderRadius.circular(9),child:Image.network(selected.poster,cacheHeight:512,fit:BoxFit.contain,errorBuilder:(_,__,___)=>SizedBox.shrink())))),
            SizedBox(height:10),
            Expanded(child:DecoratedBox(decoration:BoxDecoration(color:surface,borderRadius:BorderRadius.circular(9),border:Border.all(color:_verticalColumn==2?blue:Colors.transparent,width:2)),child:Padding(padding:const EdgeInsets.all(10),child:selected==null?Center(child:Text('Sin programación',style:TextStyle(color:muted))):Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
              EpgColorText(selected.title,maxLines:2,overflow:TextOverflow.ellipsis,style:TextStyle(color:_iptvColors.text,fontSize:17,fontWeight:FontWeight.bold)),
              SizedBox(height:5),
              Row(children:[
                Text('${_clock(selected.start)} – ${_clock(selected.stop)}',style:TextStyle(color:muted,fontSize:12)),
                if (!now.isBefore(selected.start)&&now.isBefore(selected.stop)) ...[
                  SizedBox(width:7),Expanded(child:LinearProgressIndicator(value:progress(selected),minHeight:3,color:_iptvColors.accent,backgroundColor:Colors.white24)),
                  SizedBox(width:7),Text('${selected.stop.difference(now).inMinutes} min',style:TextStyle(color:muted,fontSize:12)),
                ],
              ]),
              if (selected.subtitle.isNotEmpty) Padding(padding: const EdgeInsets.only(top: 4), child: EpgColorText(selected.subtitle, maxLines: 2, overflow: TextOverflow.ellipsis, style: TextStyle(color: _iptvColors.secondary, fontSize: 12))),
              SizedBox(height:8),
              Expanded(child:LayoutBuilder(builder:(_,c) => Row(crossAxisAlignment:CrossAxisAlignment.start,children:[
                if (_showGuidePreview && selected.poster.startsWith('http') && c.maxWidth>=170 && c.maxHeight>=65 && !_fastScroll) ...[
                  SizedBox(width:(c.maxWidth*.29).clamp(40.0,112.0).toDouble(),height:c.maxHeight,child:ClipRRect(borderRadius:BorderRadius.circular(6),child:Image.network(selected.poster,cacheHeight:256,fit:BoxFit.contain,alignment:Alignment.topCenter,errorBuilder:(_,__,___)=>SizedBox.shrink()))),
                  SizedBox(width:9),
                ],
                Expanded(child:Scrollbar(controller:_verticalSynopsisScroll,thumbVisibility:_verticalColumn==2,child:SingleChildScrollView(controller:_verticalSynopsisScroll,padding:const EdgeInsets.only(right:8),child:EpgColorText(selected.displayDescription,style:TextStyle(color:_iptvColors.text,fontSize:14,height:1.22))))),
              ]))),
            ])))),
          ])),
        ]);
      })),
    ]));
  }

  Widget _previewDetails({bool includePoster = true}) {
    final channel = widget.channels[_highlightIndex];
    final now = DateTime.now();
    _Programme? p = _selectedProgramme;
    if (p == null) { for (final entry in _guide[widget.epgId(channel)] ?? const <_Programme>[]) { if (!now.isBefore(entry.start) && now.isBefore(entry.stop)) { p = entry; break; } } }
    final live = p != null && !now.isBefore(p.start) && now.isBefore(p.stop);
    final progress = p == null ? 0.0 : (now.difference(p.start).inSeconds / p.stop.difference(p.start).inSeconds.clamp(1, 9999999)).clamp(0.0, 1.0).toDouble();
    final poster = p?.poster ?? '';
    final details = Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Row(children: [
        Expanded(child: EpgColorText(p?.title ?? _name(channel), maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 17, fontWeight: FontWeight.bold))),
        if (widget.isFavorite(channel)) Icon(Icons.star, color: Colors.amber, size: 20),
      ]),
      SizedBox(height: 5),
      Row(children: [
        if (p != null) Text('${_clock(p.start)} – ${_clock(p.stop)}', style: TextStyle(color: _iptvColors.secondary, fontSize: 14)),
        if (live) ...[
          SizedBox(width: 10),
          SizedBox(width: 45, child: LinearProgressIndicator(value: progress, color: _iptvColors.accent, backgroundColor: Colors.white24)),
          SizedBox(width: 8),
          Text('${p!.stop.difference(now).inMinutes} min', style: TextStyle(color: _iptvColors.secondary)),
        ],
        const Spacer(),
        Flexible(child: Text([channel.sourceName, channel.group].where((v) => v.isNotEmpty).join(' - '), maxLines: 1, overflow: TextOverflow.ellipsis, textAlign: TextAlign.right, style: TextStyle(color: _iptvColors.secondary, fontSize: 12))),
      ]),
      if (p != null && p.subtitle.isNotEmpty) EpgColorText(p.subtitle, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(color: _iptvColors.secondary, fontSize: 12)),
      SizedBox(height: 7),
      Expanded(child: EpgColorText(p?.displayDescription ?? '', maxLines: 6, overflow: TextOverflow.ellipsis, style: TextStyle(color: _iptvColors.secondary, fontSize: 14))),
    ]);
    if (!includePoster || poster.isEmpty || _fastScroll || !poster.startsWith('http')) return details;
    return Row(children: [Expanded(child: details), SizedBox(width: 12), SizedBox(width: 108, height: 162, child: ClipRRect(borderRadius: BorderRadius.circular(9), child: Image.network(poster, cacheHeight: 324, fit: BoxFit.contain, errorBuilder: (_, _, _) => SizedBox.shrink())))]);
  }

  Widget _gridPoster() {
    final c=widget.channels[_highlightIndex];
    final poster=(_selectedProgramme ?? (_guide[widget.epgId(c)]??const <_Programme>[]).where(_isOnAir).firstOrNull)?.poster??'';
    return poster.startsWith('http')&&!_fastScroll?Image.network(poster,cacheHeight:324,fit:BoxFit.contain,errorBuilder:(_,__,___)=>SizedBox.shrink()):SizedBox.shrink();
  }

  Widget _groupTile(int index, Color focus, Color surface) {
    final key = _groups[index], p = _groupParts(key);
    final header = p != null && p[1] == null;
    final selected = index == _groupIndex;
    final fg = selected ? _iptvColors.focusedText : _iptvColors.text;
    return Container(height: 36, margin: const EdgeInsets.only(bottom: 2), padding: EdgeInsets.only(left: p != null && !header ? 20 : 9, right: 6),
      decoration: BoxDecoration(color: selected ? focus : header ? _iptvLegacy(const Color(0xFF343A45),_iptvColors.button) : surface, borderRadius: BorderRadius.circular(7)),
      child: Row(children: [
        if (key == 'Favoritos') Icon(Icons.star, size: 16, color: selected ? _iptvColors.focusedText : Colors.amber),
        if (header) Icon(_expandedSources.contains(p[0]) ? Icons.expand_more : Icons.chevron_right, size: 17, color: fg),
        if (header || key == 'Favoritos') SizedBox(width: 5),
        Expanded(child: Text(_groupLabel(key), maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(color: fg, fontSize: 13, fontWeight: header ? FontWeight.bold : FontWeight.normal))),
        if(_editingGroupOrder&&selected&&_groupOrderPicked)Icon(Icons.swap_vert,color:fg,size:20),
      ]));
  }

  Widget _previewGuide() {
    if (_preparingCatalog) return Center(child: Column(mainAxisSize: MainAxisSize.min, children: [CircularProgressIndicator(), SizedBox(height: 12), Text('Preparando guía…', style: TextStyle(color: _iptvColors.secondary))]));
    if (_catalogError != null && !_menuOpen && !_settingsOpen) return Center(child: Text(_catalogError!, style: TextStyle(color: _iptvColors.secondary)));
    final now = DateTime.now(), start = _windowStart;
    final end = start.add(const Duration(hours: 2));
    final rows = _visibleIndices;
    final surface = _iptvColors.button, focus = _iptvColors.focus;
    Widget side(double width,bool shown,Widget child) => TweenAnimationBuilder<double>(
      tween:Tween<double>(end:shown?width:0),duration:const Duration(milliseconds:180),curve:Curves.easeOutCubic,
      builder:(_,value,content)=>SizedBox(width:value,child:ClipRect(child:OverflowBox(alignment:Alignment.centerRight,minWidth:width,maxWidth:width,child:content))),child:child);
    final groupIndices=_visibleGroupIndices.where((i)=>i>=2).toList();
    return Row(children:[
      side(236,_menuOpen||_settingsOpen,Row(children:[_iptvMenu(),SizedBox(width:12)])),
      side(180,_groupFocus&&!_menuOpen&&!_settingsOpen,Row(children:[
        SizedBox(width:170,child:Column(children:[
          _groupTile(1,focus,surface),
          if(_showAllGroups)_groupTile(0,focus,surface),
          Expanded(child:ListView.builder(controller:_groupScroll,itemExtent:38,itemCount:groupIndices.length,itemBuilder:(_,i)=>_groupTile(groupIndices[i],focus,surface))),
        ])),SizedBox(width:10),
      ])),
      Expanded(child:_settingsOpen?_iptvSettingsPanel():_guideGrid(rows,now,start,end,surface,focus)),
    ]);
  }

  Widget _guideGrid(List<int> rows, DateTime now, DateTime start, DateTime end, Color surface, Color focus) {
    return LayoutBuilder(builder: (_, constraints) {
        final channelWidth = constraints.maxWidth < 300 ? (constraints.maxWidth*.65).clamp(90.0,235.0).toDouble() : 235.0;
        final width = (constraints.maxWidth - channelWidth).clamp(1.0, 10000.0).toDouble();
        double x(DateTime d) => (d.difference(start).inSeconds / 7200 * width).clamp(0.0, width).toDouble();
        return Column(children: [
          if(_editingChannelOrder||_editingGroupOrder)SizedBox(height:22,child:Align(alignment:Alignment.centerLeft,child:Text(_editingGroupOrder?'Ordenando grupos · $_groupOrderHint':'Ordenando canales · $_channelOrderHint',maxLines:1,overflow:TextOverflow.ellipsis,style:TextStyle(color:focus,fontSize:13,fontWeight:FontWeight.bold)))),
          SizedBox(height: 25, child: Row(children: [
            SizedBox(width: channelWidth, child: Text('${_dateLabel(now)} ${_clock(now)}', style: TextStyle(color: _iptvColors.focus, fontWeight: FontWeight.bold))),
            for (var i = 0; i < 4; i++) SizedBox(width: width / 4, child: Padding(padding:const EdgeInsets.only(right:5),child:FittedBox(fit:BoxFit.scaleDown,alignment:Alignment.centerLeft,child:Text(_slotLabel(start.add(Duration(minutes: 30 * i))),maxLines:1,style:TextStyle(color:_iptvColors.secondary))))),
          ])),
          Expanded(child: rows.isEmpty ? Center(child: Text('No hay canales en este grupo', style: TextStyle(color: _iptvColors.text))) :
            LayoutBuilder(builder:(_,rowConstraints){
              final extent=rowConstraints.maxHeight/_guideRows;
              if(!extent.isFinite||extent<=0)return const SizedBox.shrink();
              _previewRowExtent=extent;
              final scale=(extent/54).clamp(.65,1.4).toDouble();
              final programmeFont=(12*scale).clamp(9.0,17.0).toDouble();
              final channelFont=(13*scale).clamp(10.0,18.0).toDouble();
              // Align after layout, including first attach, size and settings changes.
              _queuePreviewAlignment();
              return NotificationListener<ScrollEndNotification>(
                onNotification:(_){_queuePreviewAlignment();return false;},
                child:ListView.builder(controller:_previewScroll,padding:EdgeInsets.zero,itemExtent:extent,cacheExtent:extent*2,addAutomaticKeepAlives:false,itemCount:rows.length,itemBuilder:(_,row){
              final i = rows[row], channel = widget.channels[i];
              final focused = !_menuOpen && !_groupFocus && i == _highlightIndex;
              final programmes = _programmes(i);
              final channelFocused = focused && !_inProgrammes;
              return Row(key:ValueKey(channel.favoriteId),children: [
                Container(width: channelWidth, margin: EdgeInsets.symmetric(vertical:2*scale), padding:EdgeInsets.all(6*scale),
                  decoration:_editingChannelOrder&&focused?BoxDecoration(color:_iptvLegacy(const Color(0xFF30465B),_iptvColors.button),border:Border.all(color:focus),borderRadius:BorderRadius.circular(6)):null,
                  child: Row(children: [
                    SizedBox(width:28*scale,child:Text('${row+1}',maxLines:1,overflow:TextOverflow.ellipsis,style:TextStyle(fontSize:channelFont,color: channelFocused ? _iptvLegacy(const Color(0xFF2196F3),_iptvColors.accent) : (_tuned && i == _channelIndex ? focus : _iptvColors.secondary)))),
                    SizedBox(width:42*scale,height:30*scale,child:_logo(channel).isEmpty?Icon(Icons.tv,size:20*scale,color: channelFocused ? _iptvLegacy(const Color(0xFF2196F3),_iptvColors.accent) : _iptvColors.text) : Image.network(_logo(channel), cacheWidth: 128, fit: BoxFit.contain, errorBuilder: (_, _, _) => Icon(Icons.tv,size:20*scale,color:channelFocused ? _iptvLegacy(const Color(0xFF2196F3),_iptvColors.accent) : _iptvColors.text))),
                    SizedBox(width:7*scale),
                    Expanded(child:_IptvMarquee(text:_name(channel),active:focused,style:TextStyle(color:focused?focus:_iptvColors.text,fontSize:channelFont))),
                    if(_editingChannelOrder&&focused&&_channelOrderPicked)Icon(Icons.swap_vert,color:focus,size:20*scale),
                    if(_associatedIds(channel.favoriteId).length>1)Icon(Icons.link,color:_iptvColors.focus,size:15*scale),
                    if (_tuned && i == _channelIndex) Icon(Icons.play_arrow, color: channelFocused ? _iptvLegacy(const Color(0xFF2196F3),_iptvColors.accent) : focus,size:15*scale),
                    if (widget.isFavorite(channel)) Icon(Icons.star,color:Colors.amber,size:14*scale),
                  ])),
                SizedBox(width: width, child: Stack(fit: StackFit.expand, children: [
                  if (programmes.isEmpty) Container(margin:EdgeInsets.all(2*scale),alignment:Alignment.centerLeft,padding:EdgeInsets.all(6*scale),
                    decoration: BoxDecoration(color: focused && _inProgrammes ? focus : surface, borderRadius: BorderRadius.circular(6)), child: Text('Sin programación',maxLines:1,overflow:TextOverflow.ellipsis,style:TextStyle(fontSize:programmeFont,color:focused ? _iptvColors.focusedText : _iptvColors.secondary))),
                  for (var j = 0; j < programmes.length; j++)
                    if (x(programmes[j].stop) - x(programmes[j].start) > 3) Positioned(left: x(programmes[j].start), width: x(programmes[j].stop) - x(programmes[j].start), top:2*scale,bottom:2*scale,
                      child:Container(margin:EdgeInsets.symmetric(horizontal:2*scale),padding:EdgeInsets.all(4*scale),
                        decoration: BoxDecoration(color: _editingChannelOrder&&focused&&_channelOrderPicked?_iptvLegacy(const Color(0xFF30465B),_iptvColors.button):focused && _inProgrammes && _programmeIndex == j ? focus : (!now.isBefore(programmes[j].start) && now.isBefore(programmes[j].stop) ? _iptvLegacy(const Color(0xFF656565),_iptvColors.button) : surface),
                          border: Border.all(color: _iptvLegacy(const Color(0xFF485467),_iptvColors.secondary)), borderRadius: BorderRadius.horizontal(left: programmes[j].start.isBefore(start) ? Radius.zero : const Radius.circular(6), right: programmes[j].stop.isAfter(end) ? Radius.zero : const Radius.circular(6))),
                        child: Align(alignment: Alignment.centerLeft, child: Row(children:[
                          if(_reminders.containsKey(_reminderId(channel,programmes[j])))Padding(padding:EdgeInsets.only(right:3*scale),child:Icon(Icons.notifications,size:13*scale,color:focused && _inProgrammes && _programmeIndex == j ? _iptvColors.focusedText : Colors.amber)),
                          _recordingMark(channel,programmes[j],scale:scale),
                          Expanded(child:EpgColorText(programmes[j].title, maxLines: 2, overflow: TextOverflow.ellipsis,
                          style: TextStyle(color: focused && _inProgrammes && _programmeIndex == j ? _iptvColors.focusedText : _iptvColors.text, fontSize:programmeFont)))])))),
                  if (focused && _inProgrammes && _programmeIndex < 0 && programmes.isNotEmpty)
                    Builder(builder: (_) {
                      final at = _guideAnchor ?? now;
                      var left = start;
                      var right = end;
                      for (final p in programmes) {
                        if (!p.stop.isAfter(at) && p.stop.isAfter(left)) left = p.stop;
                        if (p.start.isAfter(at) && p.start.isBefore(right)) right = p.start;
                      }
                      final w = x(right) - x(left);
                      if (w <= 3) return SizedBox.shrink();
                      return Positioned(left: x(left), width: w, top:2*scale,bottom:2*scale,
                        child:Container(margin:EdgeInsets.symmetric(horizontal:2*scale),padding:EdgeInsets.all(4*scale),
                          decoration: BoxDecoration(color: focus, borderRadius: BorderRadius.circular(6)),
                          alignment: Alignment.centerLeft, child: Text('Sin programación', maxLines: 1, overflow: TextOverflow.ellipsis, style:TextStyle(color:_iptvColors.focusedText,fontSize:programmeFont))));
                    }),
                  if (!now.isBefore(start) && now.isBefore(end)) Positioned(left: x(now), top: 0, bottom: 0, child: IgnorePointer(child: Container(width: 2, color: focus.withAlpha(160)))),
                ])),
              ]);
            }));
            })),
        ]);
      });
  }

  void _stepBanner(int delta) {
    final entries = _guide[widget.epgId(_bannerChannel)] ?? const <_Programme>[];
    final current = _bannerProgramme ?? _bannerCurrent;
    final index = current == null ? -1 : entries.indexOf(current);
    final target = index + delta;
    if (index >= 0 && target >= 0 && target < entries.length) setState(() => _bannerProgramme = entries[target]);
    _hideLater();
  }

  int _channelNumber(int index) {
    final rows=index==_channelIndex&&_tunedGroup!=null?(_tunedRecent?[for(final id in _displayRecent)if(_channelIndices.containsKey(id))_channelIndices[id]!]:_tunedGroup=='Favoritos'?[for(final id in widget.favoriteOrder())if(_channelIndices.containsKey(id))_channelIndices[id]!]:_groupRows[_tunedGroup]??_visibleIndices):_visibleIndices;
    final pos=rows.indexOf(index);return pos>=0?pos+1:index+1;
  }

  Widget _infoBanner() {
    final channel=_bannerChannel;
    final current = _bannerProgramme ?? _bannerCurrent;
    final entries = _guide[widget.epgId(channel)] ?? const <_Programme>[];
    final index = current == null ? -1 : entries.indexOf(current);
    final next = index >= 0 && index + 1 < entries.length ? entries[index + 1] : _bannerProgramme == null ? entries.where((p)=>p.start.isAfter(DateTime.now())).firstOrNull : null;
    final now = DateTime.now();
    final progress = current == null ? 0.0 : (now.difference(current.start).inSeconds / current.stop.difference(current.start).inSeconds.clamp(1, 9999999)).clamp(0.0, 1.0).toDouble();
    final number = _channelNumber(_bannerIndex);
    final poster = current?.poster ?? '';
    final logo = _logo(channel);
    final remaining = current == null ? 0 : current.stop.difference(now).inMinutes.clamp(0, 999999);
    final live = current != null && !now.isBefore(current.start) && now.isBefore(current.stop);
    final source=_bannerIndex==_channelIndex?_playingSource:channel;
    final sourceLabel='Fuente: ${source.sourceName} / ${source.group}';
    Widget sourceText()=>Text(sourceLabel,maxLines:1,overflow:TextOverflow.ellipsis,textAlign:TextAlign.right,style:TextStyle(color:_iptvColors.secondary,fontSize:12));
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(color: _iptvColors.background.withAlpha((_bannerOpacity*255/100).round()), borderRadius: BorderRadius.circular(14)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
        if (current != null) ...[
          Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            if (_showBannerPoster && poster.startsWith('http')) ...[
              ClipRRect(borderRadius: BorderRadius.circular(7), child: Image.network(poster, width: 96, height: 144, cacheHeight: 288, fit: BoxFit.contain, errorBuilder: (_, _, _) => SizedBox.shrink())),
              SizedBox(width: 16),
            ],
            Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
              Row(crossAxisAlignment:CrossAxisAlignment.start,children:[if(index>0)Padding(padding:EdgeInsets.only(right:6),child:Icon(Icons.chevron_left,color:_iptvColors.focus)),Expanded(child:EpgColorText(current.title, maxLines: 2, overflow: TextOverflow.ellipsis, style: TextStyle(color: _iptvColors.text, fontSize: 19, fontWeight: FontWeight.bold))),if(index>=0&&index+1<entries.length)Padding(padding:EdgeInsets.only(left:6),child:Icon(Icons.chevron_right,color:_iptvColors.focus)),SizedBox(width:12),Text(_clock(now),style:TextStyle(color:_iptvColors.text,fontSize:19,fontWeight:FontWeight.bold))]),
              SizedBox(height: 5),
              if (live) Text('En emisión · Quedan $remaining min', maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(color: _iptvColors.secondary, fontSize: 14)),
              Row(children:[
                Expanded(flex:3,child:current.subtitle.isEmpty?SizedBox.shrink():EpgColorText(current.subtitle,maxLines:2,overflow:TextOverflow.ellipsis,style:TextStyle(color:_iptvColors.secondary,fontSize:13))),
                SizedBox(width:12),
                Flexible(flex:2,child:Align(alignment:Alignment.centerRight,child:sourceText())),
              ]),
              if (current.displayDescription.isNotEmpty) ...[
                SizedBox(height: 8),
                EpgColorText(current.displayDescription, maxLines: 4, overflow: TextOverflow.ellipsis, style: TextStyle(color: _iptvColors.text, fontSize: 14)),
              ],
              if (next != null) Padding(padding: const EdgeInsets.only(top: 8), child: EpgColorText('A continuación · ${_clock(next.start)} · ${next.title}', maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(color: _iptvColors.secondary, fontSize: 13))),
            ])),
          ]),
        ] else ...[
          SizedBox(height: 6),
          Row(children:[Expanded(child:Text('Sin programación',style:TextStyle(color:_iptvColors.secondary,fontSize:14))),Expanded(child:sourceText()),SizedBox(width:12),Text(_clock(now),style:TextStyle(color:_iptvColors.text,fontSize:19,fontWeight:FontWeight.bold))]),
          if (next != null) Padding(padding: const EdgeInsets.only(top: 8), child: EpgColorText('A continuación · ${_clock(next.start)} · ${next.title}', maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(color: _iptvColors.secondary))),
        ],
        SizedBox(height: 12),
        Row(crossAxisAlignment: CrossAxisAlignment.center, children: [
          SizedBox(width: 96, height: 64, child: logo.isEmpty ? Icon(Icons.tv, color: _iptvColors.text, size: 36) : Image.network(logo, cacheWidth: 240, fit: BoxFit.contain, errorBuilder: (_, _, _) => Icon(Icons.tv, color: _iptvColors.text, size: 36))),
          SizedBox(width: 16),
          Expanded(child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [
              SizedBox(width:58,child:Text(current==null?'':_clock(current.start),style:TextStyle(color:_iptvColors.secondary,fontSize:14))),
              Expanded(child:Row(mainAxisAlignment:MainAxisAlignment.center,children:[
                Flexible(child:Text('$number · ${_name(channel)}',maxLines:1,overflow:TextOverflow.ellipsis,style:TextStyle(color:_iptvColors.text,fontSize:21,fontWeight:FontWeight.bold))),
                if(_bannerIndex==_channelIndex&&_associatedIds(channel.favoriteId).length>1&&_playingSource.favoriteId!=_associatedIds(channel.favoriteId).first)...[SizedBox(width:8),Icon(Icons.link,color:_iptvColors.focus,size:21)],
                if (widget.isFavorite(channel)) ...[SizedBox(width:8),Icon(Icons.star,color:Colors.amber,size:22)],
                if(_showBannerTechnical&&_bannerIndex==_channelIndex&&_compactTechnical.isNotEmpty)...[SizedBox(width:12),Text(_compactTechnical,style:TextStyle(color:_iptvColors.secondary,fontSize:13))],
              ])),
              SizedBox(width:58,child:Text(current==null?'':_clock(current.stop),textAlign:TextAlign.right,style:TextStyle(color:_iptvColors.secondary,fontSize:14))),
            ]),
            if (current != null) ...[
              SizedBox(height: 8),
              ClipRRect(borderRadius: BorderRadius.circular(4), child: LinearProgressIndicator(value: progress, minHeight: 6, color: _iptvColors.accent, backgroundColor: Colors.white24)),
            ],
          ])),
        ]),
        if (_technicalVisible && _technical.isNotEmpty) Padding(padding: const EdgeInsets.only(top: 6), child: Text(_technical, style: TextStyle(color: _iptvColors.secondary, fontSize: 12))),
      ]),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (widget.settingsOnly) return _standaloneSettings();
    if(_recordingPlayback)return PopScope(canPop:false,child:Scaffold(backgroundColor:Colors.transparent,body:_associationPlayer==null?ColoredBox(color:Colors.black):Video(player:_associationPlayer!)));
    final verticalVideo = _verticalVideoRect(MediaQuery.sizeOf(context));
    return PopScope(
    canPop: _exiting,
    onPopInvokedWithResult: (didPop, _) { if (!didPop && !_exiting && !_dialogBusy && _backHold == null) _backShort(); },
    child: Scaffold(
      backgroundColor: Colors.transparent,
      body: Focus(focusNode: _playerFocus, autofocus: true, onKeyEvent: (_, event) {
        final key = event.logicalKey;
        _lastInteraction = DateTime.now();
        if(_programmeHeldKey!=null&&event is KeyDownEvent&&key!=_programmeHeldKey)_cancelProgrammeHold();
        if (_zooming || _applyingLists || _backgrounded || _backgroundRelease!=null) {if(_programmeHeldKey!=null)_cancelProgrammeHold();return KeyEventResult.handled;}
        if (_dialogBusy) return KeyEventResult.ignored;
        if(_pipChannel!=null&&!_preview&&!_verticalGuide&&!_settingsOpen&&!_showChannels){final pip=_pipKey(event);if(pip!=null)return pip;}
        if(!_preview&&!_verticalGuide&&!_settingsOpen&&!_showChannels){
          final shared=_sharedRecording,player=_player;
          if(shared!=null&&player!=null){
            final media=key==LogicalKeyboardKey.mediaPlayPause||key==LogicalKeyboardKey.mediaPause||key==LogicalKeyboardKey.mediaPlay||key==LogicalKeyboardKey.mediaRewind||key==LogicalKeyboardKey.mediaFastForward;
            if(media){
              if(event is KeyUpEvent&&!_sharedTransition){
                if(key==LogicalKeyboardKey.mediaPlayPause)unawaited(player.playOrPause());
                else if(key==LogicalKeyboardKey.mediaPause)unawaited(player.pause());
                else if(key==LogicalKeyboardKey.mediaPlay)unawaited(player.play());
                else{
                  final max=((shared.seconds*1000).round()-1000).clamp(0,1<<30).toInt();
                  final pos=(player.state.position.inMilliseconds+(key==LogicalKeyboardKey.mediaRewind?-_visionSeekSeconds*1000:_visionSeekSeconds*1000)).clamp(0,max).toInt();
                  unawaited(player.seek(Duration(milliseconds:pos)));
                }
              }
              return KeyEventResult.handled;
            }
          }
          final ts=_tsKey(event);if(ts!=null)return ts;
        }
        if(_editingGroupOrder)return _groupOrderKey(event);
        if(_editingChannelOrder)return _channelOrderKey(event);
        if (event is KeyUpEvent && (key == LogicalKeyboardKey.goBack || key == LogicalKeyboardKey.escape || key == LogicalKeyboardKey.browserBack) && _backHold == null) return KeyEventResult.handled;
        if (key == LogicalKeyboardKey.goBack || key == LogicalKeyboardKey.escape || key == LogicalKeyboardKey.browserBack) {
          if (event is KeyDownEvent) { _backLong = false; _backHold?.cancel(); _backHold = Timer(const Duration(milliseconds: 450), () { _backLong = true; unawaited(_exitIptv()); }); }
          if (event is KeyUpEvent) { _backHold?.cancel(); _backHold = null; if (!_backLong) _backShort(); }
          return KeyEventResult.handled;
        }
        // Long-press Up opens IPTV movies; long-press Down opens IPTV series.
        // This must run OUTSIDE the vertical-guide handler: it is only for fullscreen TV.
        if (!_preview && !_verticalGuide && !_showChannels && !_settingsOpen &&
            !_menuOpen && !_dialogBusy && !_preparingCatalog &&
            (key == LogicalKeyboardKey.arrowUp || key == LogicalKeyboardKey.arrowDown)) {
          if (event is KeyDownEvent) {
            _vodLongPressTimer?.cancel();
            _vodHeldArrow = key;
            _vodOriginChannelIndex = _channelIndex;
            _vodLongPressTriggered = false;
            _vodLongPressTimer = Timer(const Duration(milliseconds: 700), () {
              if (!mounted || _vodHeldArrow != key || _preview || _verticalGuide ||
                  _showChannels || _settingsOpen || _menuOpen || _dialogBusy ||
                  _vodCatalogOpening || _exiting) return;
              _vodLongPressTriggered = true;
              unawaited(_openVodCatalogFromLiveTv(
                key == LogicalKeyboardKey.arrowUp ? 0 : 1,
                restoreChannelIndex: _vodOriginChannelIndex,
              ));
            });
          } else if (event is KeyRepeatEvent && _vodHeldArrow == key) {
            // Do not let the remote's repeat events zap channels during a hold.
            return KeyEventResult.handled;
          } else if (event is KeyUpEvent && _vodHeldArrow == key) {
            _vodLongPressTimer?.cancel();
            _vodLongPressTimer = null;
            _vodHeldArrow = null;
            if (_vodLongPressTriggered) {
              _vodLongPressTriggered = false;
              return KeyEventResult.handled;
            }
          }
        }
        if (_verticalGuide && !_settingsOpen) {
        if (key == LogicalKeyboardKey.contextMenu) { if (event is KeyDownEvent) _contextSelectDown = (_verticalColumn==0 && _verticalRows.isNotEmpty)||_programmeHasFocus||_groupHasFocus; if (event is KeyUpEvent && _contextSelectDown) { _contextSelectDown=false; unawaited(_withDialog(_groupHasFocus?_groupContext:_programmeHasFocus?_programmeContext:_channelContext)); } return KeyEventResult.handled; }
          if ((_verticalColumn==-1||_verticalColumn==0||_verticalColumn==1) && (key==LogicalKeyboardKey.select||key==LogicalKeyboardKey.enter)) return _guideOk(event,vertical:true);
          if (_verticalColumn == 2 && (key == LogicalKeyboardKey.select || key == LogicalKeyboardKey.enter)) {
            if (event is KeyDownEvent) _guideSelectDown = true;
            if (event is KeyUpEvent && _guideSelectDown) { _guideSelectDown = false; unawaited(_confirmVertical()); }
            return KeyEventResult.handled;
          }
          if (_verticalColumn == 0 && (key == LogicalKeyboardKey.arrowUp || key == LogicalKeyboardKey.arrowDown)) { _guideChannelArrow(event,vertical:true); return KeyEventResult.handled; }
          if (event is KeyUpEvent) { if (_fastScroll) setState(() => _fastScroll = false); return KeyEventResult.handled; }
          if (event is KeyDownEvent || event is KeyRepeatEvent) {
            if (key == LogicalKeyboardKey.arrowUp || key == LogicalKeyboardKey.arrowDown) {
              if (event is KeyRepeatEvent && !_fastScroll) setState(() => _fastScroll = true);
              _moveVertical(key == LogicalKeyboardKey.arrowDown ? 1 : -1);
            } else if (event is KeyDownEvent) {
              if (key == LogicalKeyboardKey.arrowRight) { if (_verticalColumn == -2) { setState(()=>_verticalColumn=-1); _scrollVerticalGroups(); } else if (_verticalColumn == -1) { _chooseVerticalGroup(enterChannels:true); } else { setState(() => _verticalColumn = (_verticalColumn + 1).clamp(0,2).toInt()); if (_verticalColumn == 1) _scrollVerticalBoth(); } }
              if (key == LogicalKeyboardKey.arrowLeft) { if (_verticalColumn > 0) { setState(() => _verticalColumn--); _scrollVerticalBoth(); } else if (_verticalColumn == 0) { _openVerticalGroups(); } else if (_verticalColumn == -1) { setState(()=>_verticalColumn=-2); } }
              if (key == LogicalKeyboardKey.select || key == LogicalKeyboardKey.enter) unawaited(_confirmVertical());
            }
          }
          return KeyEventResult.handled;
        }
        if (_preparingCatalog) {
          if (event is KeyDownEvent && key == LogicalKeyboardKey.arrowLeft && !_preview && !_showName) { _openVerticalGuide(); }
          if (event is KeyDownEvent && (key == LogicalKeyboardKey.select || key == LogicalKeyboardKey.enter) && !_preview) { setState(() => _showName = !_showName); _hideLater(); }
          return KeyEventResult.handled;
        }
        if ((_preview || _verticalGuide) && _settingsOpen) {
          if (key == LogicalKeyboardKey.arrowRight) {
            if(event is KeyUpEvent && _settingOpens(_settingKeys[_settingsIndex])) unawaited(_withDialog(_activateSetting));
            return KeyEventResult.handled;
          }
          if (key == LogicalKeyboardKey.select || key == LogicalKeyboardKey.enter) {
            if (event is KeyDownEvent) _settingsSelectDown = true;
            if (event is KeyUpEvent && _settingsSelectDown) { _settingsSelectDown = false; unawaited(_withDialog(_activateSetting)); }
            return KeyEventResult.handled;
          }
          if (event is! KeyDownEvent && event is! KeyRepeatEvent) return KeyEventResult.handled;
          if (key == LogicalKeyboardKey.arrowUp || key == LogicalKeyboardKey.arrowDown) { _moveSetting(key == LogicalKeyboardKey.arrowDown ? 1 : -1); }
          else if (key == LogicalKeyboardKey.arrowLeft) { _closeSettings(); }

          return KeyEventResult.handled;
        }
        if (_preview && _menuOpen) {
          if (key == LogicalKeyboardKey.select || key == LogicalKeyboardKey.enter) {
            if (event is KeyDownEvent) _menuSelectDown = true;
            if (event is KeyUpEvent && _menuSelectDown) { _menuSelectDown = false; unawaited(_activateMenu()); }
            return KeyEventResult.handled;
          }
          if (event is! KeyDownEvent && event is! KeyRepeatEvent) return KeyEventResult.handled;
          if (key == LogicalKeyboardKey.arrowUp || key == LogicalKeyboardKey.arrowDown) {
            setState(() => _moveMenu(key == LogicalKeyboardKey.arrowDown ? 1 : -1));
          } else if (key == LogicalKeyboardKey.arrowRight) { _closeMenu(); }

          return KeyEventResult.handled;
        }
        if (_preview && (key==LogicalKeyboardKey.arrowLeft||key==LogicalKeyboardKey.arrowRight)) return _guideHorizontalArrow(event);
        if (_preview && (key == LogicalKeyboardKey.select || key == LogicalKeyboardKey.enter)) return _guideOk(event,vertical:false);
        if (key == LogicalKeyboardKey.contextMenu) {
          if (event is KeyDownEvent) _contextSelectDown = true;
          if (event is KeyUpEvent && _contextSelectDown) {
            _contextSelectDown = false;
            unawaited(_withDialog(_preview ? (_groupHasFocus ? _groupContext : _programmeHasFocus ? _programmeContext : _channelContext) : _options));
          }
          return KeyEventResult.handled;
        }
        if (_preview && !_groupFocus && (key == LogicalKeyboardKey.arrowUp || key == LogicalKeyboardKey.arrowDown)) {
          _guideChannelArrow(event,vertical:false);
          return KeyEventResult.handled;
        }
        if (_preview && _groupFocus && (key == LogicalKeyboardKey.arrowUp || key == LogicalKeyboardKey.arrowDown)) {
          if (event is KeyDownEvent || event is KeyRepeatEvent) { if (event is KeyRepeatEvent && !_fastScroll) setState(()=>_fastScroll=true); _selectGroup(_groupIndex+(key==LogicalKeyboardKey.arrowDown?1:-1)); }
          if (event is KeyUpEvent && _fastScroll) setState(()=>_fastScroll=false);
          return KeyEventResult.handled;
        }
        if (!_preview && (key == LogicalKeyboardKey.select || key == LogicalKeyboardKey.enter || key == LogicalKeyboardKey.numpadEnter)) {
          if(event is KeyDownEvent){
            _quickAccessOkDown=true;_quickAccessLong=false;_quickAccessOkHold?.cancel();
            if(_quickAccessChannelId!=null){
              _quickAccessOkHold=Timer(const Duration(milliseconds:1500),(){
                if(!mounted||!_quickAccessOkDown||_preview||_verticalGuide||_showChannels||_settingsOpen||_menuOpen||_dialogBusy)return;
                _quickAccessLong=true;
                final id=_quickAccessChannelId;
                if(id==null||id==_channel.favoriteId)return;
                final target=widget.channels.indexWhere((channel)=>channel.favoriteId==id);
                if(target>=0){
                  final channel=widget.channels[target];
                  if(widget.isFavorite(channel)){
                    setState(()=>_groupIndex=_groups.indexOf('Favoritos').clamp(0,_groups.length-1).toInt());
                    _recentOnly=false;
                    _highlightIndex=target;
                    _programmeIndex=-1;_guideAnchor=null;_timeShift=0;
                    _stepProgramme(0);
                    _scrollPreview();
                  }
                  unawaited(_switchChannel(target));
                }
              });
            }
            return KeyEventResult.handled;
          }
          if(event is KeyRepeatEvent)return KeyEventResult.handled;
          if(event is KeyUpEvent){
            _quickAccessOkHold?.cancel();
            final pressed=_quickAccessOkDown,long=_quickAccessLong;
            _quickAccessOkDown=false;_quickAccessLong=false;
            if(pressed&&!long){
              if(_showName&&!_showChannels){final target=_bannerIndex;if(target!=_channelIndex)unawaited(_switchChannel(target));}
              else{setState((){_technicalVisible=false;if(_bannerSeconds==0&&_showName&&_bannerProgramme==null){_showName=false;}else{_showName=true;}_bannerProgramme=null;_bannerChannelId=null;});_hideLater();}
            }
            return KeyEventResult.handled;
          }
        }
        if (event is! KeyDownEvent) return KeyEventResult.ignored;
        if (_preview) {
          if (key == LogicalKeyboardKey.arrowUp || key == LogicalKeyboardKey.arrowDown) {
            final delta = key == LogicalKeyboardKey.arrowDown ? 1 : -1;
            if (_groupFocus) { _selectGroup(_groupIndex + delta); } else { _moveRow(delta); }
            return KeyEventResult.handled;
          }
          if (key == LogicalKeyboardKey.select || key == LogicalKeyboardKey.enter) { unawaited(_confirmGuide()); return KeyEventResult.handled; }
          return KeyEventResult.ignored;
        }
        if (key == LogicalKeyboardKey.arrowLeft) { if (_showName) { _stepBanner(-1); } else { _openVerticalGuide(); } return KeyEventResult.handled; }
        if (key == LogicalKeyboardKey.arrowUp || key == LogicalKeyboardKey.arrowDown) {
          final delta = key == LogicalKeyboardKey.arrowUp ? 1 : -1;
          if(_showName&&!_showChannels){_stepBannerChannel(delta);return KeyEventResult.handled;}
          if (_showChannels) {
            final rows = _popupIndices;
            if (rows.isNotEmpty) setState(() => _highlightIndex = rows[(rows.indexOf(_highlightIndex) - delta).clamp(0, rows.length - 1).toInt()]);
            _scrollToHighlight();
          } else {
            final rows = _visibleIndices;
            if (rows.isNotEmpty) { final pos = rows.indexOf(_channelIndex); unawaited(_switchChannel(rows[(pos + delta + rows.length) % rows.length])); }
          }
          return KeyEventResult.handled;
        }
        if (key == LogicalKeyboardKey.escape && _showChannels) {
          _toggleChannels();
          return KeyEventResult.handled;
        }
        if (key == LogicalKeyboardKey.arrowRight) {
          if (_showName) { _stepBanner(1); return KeyEventResult.handled; }
          unawaited(_previousChannel());
          return KeyEventResult.handled;
        }
        return KeyEventResult.ignored;
      }, child: Stack(fit: StackFit.expand, children: [
        if (_verticalGuide && _showGuidePreview) Positioned.fill(child: IgnorePointer(child: CustomPaint(painter: _ZoomAperture(verticalVideo)))),
        if (_verticalGuide && !_showGuidePreview) Positioned.fill(child:ColoredBox(color:_iptvColors.background)),
        if (_verticalGuide) Positioned.fill(child:_verticalGuidePanel(verticalVideo)),
        if (_zooming && _zoomRect != null) Positioned.fill(child: IgnorePointer(child: CustomPaint(painter: _ZoomAperture(_zoomRect!)))),
        if (_preview && !_zooming) Positioned(left: 0, right: 0, top: 0, height: 16, child: ColoredBox(color: _iptvColors.background)),
        if (_preview && !_zooming) Positioned(right: 0, left: 308, top: 16, height: 162, child: ColoredBox(color: _iptvColors.background)),
        if (_preview && !_zooming) Positioned(left: 0, width: 20, top: 16, height: 162, child: ColoredBox(color: _iptvColors.background)),
        if (_preview && !_zooming) Positioned(left: 0, right: 0, top: 178, bottom: 0, child: ColoredBox(color: _iptvColors.background)),
        if (_preview && !_showGuidePreview && !_zooming) Positioned(left:20,top:16,width:288,height:162,child:ColoredBox(color:_iptvColors.background,child:_gridPoster())),
        if (_preview && _showGuidePreview && !_tuned) Positioned(left: 20, width: 288, top: 16, height: 162, child: ColoredBox(color: _iptvColors.button, child: Center(child: Text('Selecciona un canal', style: TextStyle(color: _iptvColors.secondary))))),
        if (_preview && !_zooming) Positioned(left: 328, right: 20, top: 16, height: 162, child: DefaultTextStyle.merge(style: TextStyle(color: _iptvColors.text), child: _previewDetails(includePoster:_showGuidePreview))),
        if (_preview && !_zooming) Positioned(left: 20, right: 20, top: 184, bottom: 20, child: _previewGuide()),
        if (_player != null) Positioned(
          key: const ValueKey('vision-iptv-video'),
          top: _verticalGuide ? verticalVideo.top : _zoomRect?.top ?? (_preview ? 16 : 0), right: _zoomRect != null || _smallVideo ? null : 0,
          left: _verticalGuide ? verticalVideo.left : _zoomRect?.left ?? (_preview ? 20 : 0), bottom: _zoomRect != null || _smallVideo ? null : 0,
          width: _verticalGuide ? verticalVideo.width : _zoomRect?.width ?? (_preview ? 288 : null), height: _verticalGuide ? verticalVideo.height : _zoomRect?.height ?? (_preview ? 162 : null),
          child: SizedBox(key: _videoKey, child: Opacity(opacity: !_showGuidePreview && _smallVideo && !_zooming ? 0 : 1, child: Video(player: _player!,backgroundColor:_ready?Colors.transparent:Colors.black)))),
        if(_tsFrozenFrame!=null&&(!_smallVideo||_showGuidePreview))Positioned(
          top:_verticalGuide?verticalVideo.top:(_preview?16:0),left:_verticalGuide?verticalVideo.left:(_preview?20:0),
          width:_verticalGuide?verticalVideo.width:(_preview?288:null),height:_verticalGuide?verticalVideo.height:(_preview?162:null),
          right:_smallVideo?null:0,bottom:_smallVideo?null:0,
          child:IgnorePointer(child:ColoredBox(color:Colors.black,child:Image.memory(_tsFrozenFrame!,fit:BoxFit.contain,gaplessPlayback:true)))),
        if(_pipMoving&&!_preview&&!_verticalGuide)Positioned(left:0,right:0,top:12,child:Center(child:Material(color:Colors.black87,borderRadius:BorderRadius.circular(8),child:Padding(padding:const EdgeInsets.symmetric(horizontal:16,vertical:8),child:Text('Flechas: mover PiP · OK: confirmar · Atrás: cancelar',style:TextStyle(color:Colors.white,fontSize:15)))))),
        if(_tsBuffer!=null&&_tsPaused&&!_tsPanel&&!_preview&&!_verticalGuide)Center(child:IgnorePointer(child:Icon(Icons.pause_circle_filled,size:68,color:_iptvColors.secondary))),
        if (_preview && _showGuidePreview && !_zooming) Positioned(left: 20, top: 16, width: 288, height: 162, child: IgnorePointer(child: CustomPaint(painter: _PreviewCornerMask()))),
        if (_verticalGuide && _showGuidePreview) Positioned.fromRect(rect:verticalVideo,child:IgnorePointer(child:CustomPaint(painter:_PreviewCornerMask()))),
        if ((_showGuidePreview || !_smallVideo) && _showLoadingIndicator && _tuned && !_ready && !_failed && (_smallVideo || _autoFirstReady!=null)) Positioned(
          top: _verticalGuide ? verticalVideo.top + verticalVideo.height/2-14 : _preview ? 70 : 0, right: _smallVideo ? null : 0,
          left: _verticalGuide ? verticalVideo.left + verticalVideo.width/2-14 : _preview ? 140 : 0, bottom: _smallVideo ? null : 0,
          child: Center(child: CircularProgressIndicator())),
        if(!_smallVideo&&!_settingsOpen&&_visionRecorder.recordingCount>0)Positioned(top:20,right:24,child:Material(color:_iptvColors.background.withAlpha(0xCC),borderRadius:BorderRadius.circular(6),child:Padding(padding:EdgeInsets.symmetric(horizontal:10,vertical:6),child:Text('● REC',style:TextStyle(color:Colors.redAccent,fontWeight:FontWeight.bold))))),
        if(_recNotices.isNotEmpty&&_canShowRecNotice)Positioned(top:54,right:24,child:_recordingNotice()),
        if(_sourceNotice.isNotEmpty&&!_settingsOpen)Positioned(top:24,right:24,child:Material(color:_iptvColors.background.withAlpha(0xDD),borderRadius:BorderRadius.circular(8),child:Padding(padding:const EdgeInsets.all(12),child:Text(_sourceNotice,style:TextStyle(color:_iptvColors.text))))),
        if (_failed && (_showGuidePreview || !_smallVideo)) Positioned(top: _verticalGuide ? verticalVideo.top + 12 : _preview ? 70 : 0, right: _verticalGuide ? 20 : _preview ? null : 0,
          left: _verticalGuide ? verticalVideo.left : _preview ? 20 : 0, bottom: _smallVideo ? null : 0,
          child: Center(child: Text('No se pudo reproducir el canal.'))),
        if(_tsBuffer!=null&&_tsPanel&&!_preview&&!_verticalGuide)Positioned(left:24,right:24,bottom:24,child:_tsOverlay()),

        if(_tsBuffer!=null&&_tsProgress&&!_tsPanel&&!_preview&&!_verticalGuide)Positioned(left:24,right:24,bottom:24,child:_tsSeekProgress()),
        if(_tsBuffer==null&&_tsMessage.isNotEmpty&&!_preview&&!_verticalGuide)Positioned(left:24,right:24,bottom:24,child:Center(child:Text(_tsMessage,style:TextStyle(color:Colors.amber)))),
        if (_tsBuffer==null && !_preview && !_verticalGuide && _showName && !_showChannels) Positioned(left: 24, right: 24, bottom: 24, child: _infoBanner()),
        if ((_preview || _verticalGuide) && _technicalVisible && _showName) Positioned(left: 20, bottom: 20, right: 20, child: ColoredBox(color: Colors.black87, child: Padding(padding: const EdgeInsets.all(12), child: Text(_technical, style: TextStyle(color: _iptvColors.text))))),
        if (_showChannels) Align(alignment: Alignment.centerLeft, child: SizedBox(
          width: 340,
          child: ColoredBox(color: _iptvLegacy(const Color(0xEB000000),_iptvColors.panel.withAlpha(0xEB)),
            child: SafeArea(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Padding(padding: EdgeInsets.all(16), child: Text('Canales IPTV', style: TextStyle(color: _iptvColors.text, fontSize: 22))),
              Expanded(child: ListView.builder(
                controller: _channelScroll,
                itemExtent: 56,
                cacheExtent: 112, addAutomaticKeepAlives: false,
                itemCount: _popupIndices.length,
                itemBuilder: (_, row) {
                  final index = _popupIndices[row];
                  final channel = widget.channels[index];
                  final focused = index == _highlightIndex;
                  final current = index == _channelIndex;
                  return Container(
                    color: focused ? _iptvLegacy(Colors.blue.shade700,_iptvColors.focus) : Colors.transparent,
                    padding: const EdgeInsets.symmetric(horizontal: 12),
                    child: Row(children: [
                      SizedBox(width: 32, child: Text('${_channelNumber(index)}', style: TextStyle(color: _iptvColors.secondary))),
                      SizedBox(width: 40, height: 32, child: _logo(channel).isEmpty
                        ? Icon(Icons.tv, color: _iptvColors.secondary)
                        : Image.network(_logo(channel), cacheWidth: 128, fit: BoxFit.contain, errorBuilder: (_, _, _) => Icon(Icons.tv, color: _iptvColors.secondary))),
                      SizedBox(width: 10),
                      Expanded(child: Text(_name(channel), maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(color: _iptvColors.text))),
                      if (current) Icon(Icons.play_arrow, color: _iptvColors.text),
                    ]),
                  );
                },
              )),
              Padding(padding: EdgeInsets.all(12), child: Text('OK: sintonizar · Atrás: cerrar', style: TextStyle(color: _iptvColors.secondary))),
            ])),
          ),
        )),
      ])),
    ),
  );
  }
}


class _PreviewCornerMask extends CustomPainter {
  const _PreviewCornerMask();
  @override
  void paint(Canvas canvas, Size size) {
    final bounds = Offset.zero & size;
    final outside = Path()..addRect(bounds);
    final inside = Path()..addRRect(RRect.fromRectAndRadius(bounds, const Radius.circular(12)));
    canvas.drawPath(Path.combine(PathOperation.difference, outside, inside), Paint()..color = _iptvColors.background);
  }
  @override
  bool shouldRepaint(covariant _PreviewCornerMask oldDelegate) => true;
}

class _ZoomAperture extends CustomPainter {
  const _ZoomAperture(this.rect);
  final Rect rect;
  @override
  void paint(Canvas canvas, Size size) {
    final outside = Path()..addRect(Offset.zero & size);
    final inside = Path()..addRect(rect);
    canvas.drawPath(Path.combine(PathOperation.difference, outside, inside), Paint()..color = _iptvColors.background);
  }
  @override
  bool shouldRepaint(covariant _ZoomAperture oldDelegate) => true;
}

class _EpgProposal {
  _EpgProposal(this.channel,this.name,this.logo,this.names,this.id,this.confident);
  final _Channel channel;
  final String name,logo;
  final Map<String,String> names;
  String? id;
  bool confident,manual=false;
}

class _EpgBatchDialog extends StatefulWidget {
  const _EpgBatchDialog({required this.title,required this.proposals,required this.onChoose});
  final String title;
  final List<_EpgProposal> proposals;
  final Future<String?> Function(_EpgProposal) onChoose;
  @override State<_EpgBatchDialog> createState()=>_EpgBatchDialogState();
}
class _EpgBatchDialogState extends State<_EpgBatchDialog>{
  final _focus=FocusNode();
  final _scroll=ScrollController();
  late final _selected=<int>{for(var i=0;i<widget.proposals.length;i++)if(widget.proposals[i].confident&&widget.proposals[i].id!=null)i};
  int _index=0,_action=2;
  bool _footer=false,_okDown=false,_long=false,_choosing=false;
  Timer? _hold;
  @override void dispose(){_hold?.cancel();_focus.dispose();_scroll.dispose();super.dispose();}
  void _center(){
    WidgetsBinding.instance.addPostFrameCallback((_){
      if(!mounted||!_scroll.hasClients)return;
      final p=_scroll.position;
      _scroll.jumpTo((_index*56.0-p.viewportDimension/2+28).clamp(0.0,p.maxScrollExtent).toDouble());
    });
  }
  Future<void> _choose()async{
    if(_footer||_choosing)return;
    final p=widget.proposals[_index];
    if(p.names.isEmpty)return;
    _choosing=true;
    _hold?.cancel();_okDown=false;
    try{
      final id=await widget.onChoose(p);
      if(!mounted||id==null||id.isEmpty||!p.names.containsKey(id))return;
      setState((){p.id=id;p.manual=true;p.confident=true;_selected.add(_index);});
    }finally{
      _choosing=false;
      if(mounted){_okDown=false;_focus.requestFocus();_center();}
    }
  }
  void _activate(){
    if(_footer){
      if(_action==3){Navigator.pop(context);return;}
      if(_action==2){
        if(_selected.isEmpty)return;
        Navigator.pop(context,{for(final i in _selected)if(widget.proposals[i].id!=null)widget.proposals[i].channel:widget.proposals[i].id!});
        return;
      }
      setState((){
        if(_action==0){_selected.addAll([for(var i=0;i<widget.proposals.length;i++)if(widget.proposals[i].id!=null)i]);}
        else{_selected.clear();}
      });
      return;
    }
    final p=widget.proposals[_index];
    if(p.id==null){unawaited(_choose());return;}
    setState((){if(!_selected.remove(_index))_selected.add(_index);});
  }
  KeyEventResult _key(FocusNode _,KeyEvent e){
    if(ModalRoute.of(context)?.isCurrent!=true||_choosing)return KeyEventResult.ignored;
    final k=e.logicalKey;
    final ok=k==LogicalKeyboardKey.select||k==LogicalKeyboardKey.enter||k==LogicalKeyboardKey.numpadEnter||k==LogicalKeyboardKey.space;
    if(ok){
      if(e is KeyDownEvent){
        _okDown=true;_long=false;_hold?.cancel();
        if(!_footer)_hold=Timer(const Duration(milliseconds:500),(){
          if(mounted&&_okDown){_long=true;unawaited(_choose());}
        });
      }
      if(e is KeyUpEvent){_hold?.cancel();if(_okDown&&!_long)_activate();_okDown=false;}
      return KeyEventResult.handled;
    }
    if(k==LogicalKeyboardKey.arrowUp||k==LogicalKeyboardKey.arrowDown||
       k==LogicalKeyboardKey.arrowLeft||k==LogicalKeyboardKey.arrowRight){
      if(e is! KeyUpEvent){
        _hold?.cancel();_okDown=false;
        setState((){
          if(_footer){
            if(k==LogicalKeyboardKey.arrowUp)_footer=false;
            else if(k==LogicalKeyboardKey.arrowLeft||k==LogicalKeyboardKey.arrowRight)_action=(_action+(k==LogicalKeyboardKey.arrowRight?1:-1)).clamp(0,3).toInt();
          }else if(k==LogicalKeyboardKey.arrowRight||k==LogicalKeyboardKey.arrowDown&&_index==widget.proposals.length-1){
            _footer=true;_action=2;
          }else if(k==LogicalKeyboardKey.arrowDown||k==LogicalKeyboardKey.arrowUp){
            _index=(_index+(k==LogicalKeyboardKey.arrowDown?1:-1)).clamp(0,widget.proposals.length-1).toInt();
          }
        });_center();
      }
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }
  Widget _row(int i){
    final p=widget.proposals[i],focused=!_footer&&i==_index;
    final color=focused?_iptvColors.focusedText:_iptvColors.text;
    final secondary=focused?_iptvColors.focusedText:_iptvColors.secondary;
    final detail=p.id==null?(p.names.isEmpty?'Sin fuente EPG disponible':'Sin coincidencia · elegir manualmente'):p.manual?'Manual':p.confident?'Alta confianza':'Revisar coincidencia';
    return GestureDetector(onTap:(){setState((){_footer=false;_index=i;});_activate();},onLongPress:(){setState((){_footer=false;_index=i;});unawaited(_choose());},
      child:Container(margin:const EdgeInsets.only(bottom:4),padding:const EdgeInsets.symmetric(horizontal:10),
        decoration:BoxDecoration(color:focused?_iptvColors.focus:_iptvColors.button,borderRadius:BorderRadius.circular(8)),
        child:Row(children:[
          SizedBox(width:30,height:30,child:Center(child:Container(width:23,height:23,
            decoration:BoxDecoration(
              color:_selected.contains(i)?color:Colors.transparent,
              border:Border.all(color:color,width:2),
              borderRadius:BorderRadius.circular(4)),
            child:_selected.contains(i)?Icon(Icons.check,size:19,color:focused?_iptvColors.focus:_iptvColors.panel):null))),
          const SizedBox(width:8),
          SizedBox(width:44,height:30,child:p.logo.startsWith('http')?Image.network(p.logo,fit:BoxFit.contain,cacheWidth:128,errorBuilder:(_,__,___)=>SizedBox.shrink()):Icon(Icons.tv,color:secondary,size:20)),
          const SizedBox(width:8),
          Expanded(child:Text(p.name,maxLines:1,overflow:TextOverflow.ellipsis,style:TextStyle(color:color,fontSize:14))),
          Icon(Icons.arrow_forward,color:secondary,size:18),const SizedBox(width:10),
          Expanded(child:Column(mainAxisAlignment:MainAxisAlignment.center,crossAxisAlignment:CrossAxisAlignment.start,children:[
            Text(p.id==null?'Sin asignar':p.names[p.id]??p.id!,maxLines:1,overflow:TextOverflow.ellipsis,style:TextStyle(color:color,fontSize:14)),
            Text(detail,maxLines:1,overflow:TextOverflow.ellipsis,style:TextStyle(color:secondary,fontSize:11)),
          ])),
        ])));
  }
  @override Widget build(BuildContext context){
    final matches=widget.proposals.where((p)=>p.id!=null).length;
    final buttons=['Seleccionar todas','Desmarcar todas','Validar ${_selected.length}','Cancelar'];
    return Dialog(backgroundColor:_iptvColors.panel,insetPadding:const EdgeInsets.all(16),shape:RoundedRectangleBorder(borderRadius:BorderRadius.circular(14)),
      child:SizedBox(width:760,height:(MediaQuery.sizeOf(context).height-40).clamp(240.0,500.0).toDouble(),
        child:Padding(padding:const EdgeInsets.all(16),child:Focus(focusNode:_focus,autofocus:true,onKeyEvent:_key,
          child:Column(crossAxisAlignment:CrossAxisAlignment.stretch,children:[
            Text('Asignar EPG · ${widget.title}',maxLines:1,overflow:TextOverflow.ellipsis,style:TextStyle(fontSize:20,fontWeight:FontWeight.bold)),
            Text('${widget.proposals.length} sin EPG · $matches coincidencias · ${_selected.length} seleccionadas',style:TextStyle(color:_iptvColors.secondary,fontSize:13)),
            const SizedBox(height:8),
            Expanded(child:ListView.builder(controller:_scroll,itemExtent:56,itemCount:widget.proposals.length,itemBuilder:(_,i)=>_row(i))),
            const SizedBox(height:8),
            Row(children:[for(var i=0;i<buttons.length;i++)Expanded(child:GestureDetector(onTap:(){setState((){_footer=true;_action=i;});_activate();},child:Container(
              margin:const EdgeInsets.symmetric(horizontal:3),padding:const EdgeInsets.all(10),
              decoration:BoxDecoration(color:_footer&&_action==i?_iptvColors.focus:_iptvColors.button,borderRadius:BorderRadius.circular(8)),
              child:Text(buttons[i],textAlign:TextAlign.center,maxLines:1,overflow:TextOverflow.ellipsis,
                style:TextStyle(fontSize:12,color:_footer&&_action==i?_iptvColors.focusedText:_iptvColors.text)))))]),
            const SizedBox(height:6),
            Text('↑ ↓ Navegar · OK Marcar/desmarcar · OK prolongado Cambiar EPG · → Acciones · ATRÁS Cancelar',textAlign:TextAlign.center,style:TextStyle(color:_iptvColors.secondary,fontSize:11)),
          ])))));
  }
}

class _EpgChannelPicker extends StatefulWidget {
  const _EpgChannelPicker({required this.title, required this.ids, required this.names, required this.selectedId,this.allowReset=true});
  final bool allowReset;
  final String title, selectedId;
  final List<String> ids;
  final Map<String, String> names;
  @override
  State<_EpgChannelPicker> createState() => _EpgChannelPickerState();
}
class _EpgChannelPickerState extends State<_EpgChannelPicker> {
  final _search = FocusNode();
  final _results = FocusNode();
  final _cancel = FocusNode();
  final _reset = FocusNode();
  final _scroll = ScrollController();
  int _index = 0;
  bool _okPressed=false;
  FocusNode? _actionPressed;
  late final Map<String, String> _searchKeys = {for (final id in widget.ids) id: _normalizeIptvSearch('${widget.names[id] ?? id} $id')};
  late List<String> _filtered = widget.ids;
  late final TextEditingController _queryController;
  @override
  void initState() {
    super.initState();
    final words = widget.title.trim().split(RegExp(r'\s+')).where((word) => word.isNotEmpty).take(3).toList();
    var initial = words.join(' ');
    _filtered = _matches(initial);
    if (_filtered.isEmpty) {
      for (final word in words) {
        final matches = _matches(word);
        if (matches.isNotEmpty) {
          initial = word;
          _filtered = matches;
          break;
        }
      }
    }
    _queryController = TextEditingController(text: initial);
  }
  List<String> _matches(String query) {
    final terms=visionEpgSearchTerms(query,_normalizeIptvSearch);
    return terms.isEmpty?widget.ids:widget.ids.where((id)=>visionEpgSearchMatches(_searchKeys[id]!,terms)).toList();
  }
  void _filter(String query) {
    setState(() { _filtered = _matches(query); _index = 0; });
    if (_scroll.hasClients) _scroll.jumpTo(0);
  }
  void _move(int delta) {
    final rows = _filtered;
    if (rows.isEmpty) return;
    setState(() => _index = (_index + delta).clamp(0, rows.length - 1).toInt());
    if (_scroll.hasClients) {
      final p = _scroll.position;
      _scroll.jumpTo((_index * 44.0 - p.viewportDimension / 2 + 22).clamp(0.0, p.maxScrollExtent).toDouble());
    }
  }
  void _focusFooter(){_okPressed=false;_actionPressed=null;_cancel.requestFocus();}
  void _focusResultsOrFooter(){if(_filtered.isEmpty){_focusFooter();}else{_results.requestFocus();}}
  KeyEventResult _footerKey(FocusNode node,KeyEvent e){
    final k=e.logicalKey;
    final ok=k==LogicalKeyboardKey.select||k==LogicalKeyboardKey.enter||k==LogicalKeyboardKey.numpadEnter||k==LogicalKeyboardKey.space;
    if(ok){
      if(e is KeyDownEvent)_actionPressed=node;
      if(e is KeyUpEvent){
        final pressed=identical(_actionPressed,node)&&node.hasFocus;
        _actionPressed=null;
        if(pressed){if(identical(node,_reset)&&widget.allowReset){Navigator.pop(context,'');}else if(identical(node,_cancel)){Navigator.pop(context);}}
      }
      return KeyEventResult.handled;
    }
    if(k==LogicalKeyboardKey.arrowUp||k==LogicalKeyboardKey.arrowDown||k==LogicalKeyboardKey.arrowLeft||k==LogicalKeyboardKey.arrowRight){
      if(e is KeyDownEvent){
        _actionPressed=null;
        if(k==LogicalKeyboardKey.arrowUp){
          if(_filtered.isEmpty){_search.requestFocus();}else{_results.requestFocus();}
        }else if(k==LogicalKeyboardKey.arrowRight&&widget.allowReset){_reset.requestFocus();}
        else if(k==LogicalKeyboardKey.arrowLeft){_cancel.requestFocus();}
      }
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }
  @override
  void dispose() { _queryController.dispose(); _search.dispose(); _results.dispose(); _cancel.dispose(); _reset.dispose(); _scroll.dispose(); super.dispose(); }
  @override
  Widget build(BuildContext context) {
    final rows = _filtered;
    return AlertDialog(
      backgroundColor: _iptvColors.panel, shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)), title: Text('Asignar EPG · ${widget.title}', style: TextStyle(color: _iptvColors.text, fontSize: 18, fontWeight: FontWeight.bold)),
      content: SizedBox(width: 500, height: (MediaQuery.sizeOf(context).height - 150).clamp(180.0, 420.0).toDouble(), child: Column(children: [
        Focus(onKeyEvent: (_, e) {
          if (e is KeyDownEvent && e.logicalKey == LogicalKeyboardKey.arrowDown) { _focusResultsOrFooter(); return KeyEventResult.handled; }
          return KeyEventResult.ignored;
        }, child: TextField(controller: _queryController, focusNode: _search, style: TextStyle(color: _iptvColors.text, fontSize: 14),
          decoration: InputDecoration(prefixIcon: Icon(Icons.search, color: _iptvColors.focus), hintText: 'Buscar canal EPG',
            filled: true, fillColor: _iptvColors.button, isDense: true,
            enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(7), borderSide: BorderSide.none),
            focusedBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(7), borderSide: BorderSide(color: _iptvColors.focus)),
            suffixIcon: IconButton(onPressed: () { _queryController.clear(); _filter(''); }, icon: Icon(Icons.clear, size: 18))),

          onSubmitted: (_) => _focusResultsOrFooter(),
          onChanged: _filter)),
        Expanded(child: Focus(focusNode: _results, autofocus: true, onFocusChange: (focused) {if(!focused)_okPressed=false;if(mounted)setState(() {});}, onKeyEvent: (_, e) {
          final k = e.logicalKey;
          if (e is KeyDownEvent || e is KeyRepeatEvent) {
            if (k == LogicalKeyboardKey.arrowUp) { if (_index == 0) { _search.requestFocus(); } else { _move(-1); } return KeyEventResult.handled; }
            if (k == LogicalKeyboardKey.arrowDown) {
              if(rows.isEmpty||_index>=rows.length-1){if(e is KeyDownEvent)_focusFooter();}else{_move(1);}
              return KeyEventResult.handled;
            }
            if(k==LogicalKeyboardKey.arrowRight){if(e is KeyDownEvent)_focusFooter();return KeyEventResult.handled;}
          }
          if (k == LogicalKeyboardKey.select || k == LogicalKeyboardKey.enter || k == LogicalKeyboardKey.numpadEnter) {
            if (e is KeyDownEvent) _okPressed=true;
            if (e is KeyUpEvent) { final pressed=_okPressed; _okPressed=false; if(pressed&&rows.isNotEmpty) Navigator.pop(context, rows[_index]); }
            return KeyEventResult.handled;
          }
          return KeyEventResult.ignored;
        }, child: ExcludeFocus(child: rows.isEmpty ? Center(child: Text('No hay canales EPG disponibles')) : ListView.builder(
          controller: _scroll, itemExtent: 44, itemCount: rows.length, itemBuilder: (_, i) {
            final id = rows[i];
            final focused = _results.hasFocus && i == _index;
            final color = focused ? _iptvColors.focusedText : _iptvColors.text;
            return GestureDetector(onTap: () => Navigator.pop(context, id), child: Container(
              margin: const EdgeInsets.only(bottom: 2), padding: const EdgeInsets.symmetric(horizontal: 9),
              decoration: BoxDecoration(color: focused ? _iptvColors.focus : Colors.transparent, borderRadius: BorderRadius.circular(7)),
              child: Row(children: [
                Expanded(child: Column(mainAxisAlignment: MainAxisAlignment.center, crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(widget.names[id] ?? id, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(color: color, fontSize: 13)),
                  Text(id, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(color: focused ? _iptvLegacy(Colors.black87,_iptvColors.focusedText) : _iptvColors.secondary, fontSize: 11)),
                ])),
                if (id == widget.selectedId) Icon(Icons.check, color: color, size: 17),
              ])));
          })))),
      ])),
      actions: [Focus(canRequestFocus:false,onKeyEvent:(_,e)=>_footerKey(_cancel,e),child:TextButton(focusNode:_cancel,style: _iptvDialogButtonStyle, onPressed: () => Navigator.pop(context), child: Text('Cancelar'))),
        if(widget.allowReset)Focus(canRequestFocus:false,onKeyEvent:(_,e)=>_footerKey(_reset,e),child:TextButton(focusNode:_reset,style: _iptvDialogButtonStyle, onPressed: () => Navigator.pop(context, ''), child: Text('Restablecer automática')))],
    );
  }
}


List<String> _mergeIptvOrder(Iterable<String> preferred,Iterable<String> available){
  final all=available.toSet();
  return <String>{...preferred.where(all.contains),...all}.toList();
}
class _VisionGroupManager extends StatefulWidget{
  const _VisionGroupManager({required this.title,required this.groups,required this.hidden,this.initial});
  final String title;
  final List<String> groups;
  final Set<String> hidden;
  final String? initial;
  @override State<_VisionGroupManager> createState()=>_VisionGroupManagerState();
}
class _VisionGroupManagerState extends State<_VisionGroupManager>{
  late final List<String> _groups=List.of(widget.groups);
  late final Set<String> _hidden=Set.of(widget.hidden);
  late int _index=widget.initial==null?0:widget.groups.indexOf(widget.initial!).clamp(0,widget.groups.length-1).toInt();
  final _scroll=ScrollController();
  bool _moving=false,_footer=false,_long=false,_backDown=false;
  int _action=2;
  Timer? _hold;
  static const _buttons=['Mostrar todos','Ocultar todos','Guardar cambios'];
  @override void initState(){super.initState();_center();}
  @override void dispose(){_hold?.cancel();_scroll.dispose();super.dispose();}
  void _center(){WidgetsBinding.instance.addPostFrameCallback((_){if(!mounted||!_scroll.hasClients)return;final p=_scroll.position;_scroll.jumpTo((_index*48.0-p.viewportDimension/2+24).clamp(0.0,p.maxScrollExtent).toDouble());});}
  void _activate(){
    if(_footer){
      if(_action==2){Navigator.pop(context,(Set<String>.of(_hidden),List<String>.of(_groups)));return;}
      setState((){if(_action==0)_hidden.removeAll(_groups);else _hidden.addAll(_groups);});return;
    }
    setState((){if(_moving){_moving=false;}else{final g=_groups[_index];if(!_hidden.remove(g))_hidden.add(g);}});
  }
  void _startMove(){if(_footer||_groups.length<2||_moving)return;setState(()=>_moving=true);}
  void _move(int delta,{bool edge=false}){
    if(_footer){if(delta<0){setState(()=>_footer=false);_center();}return;}
    final next=edge?(delta<0?0:_groups.length-1):_moving?(_index+delta+_groups.length)%_groups.length:_index+delta;
    if(next<0)return;
    if(next>=_groups.length){setState(()=>_footer=true);return;}
    setState((){if(_moving)_groups.insert(next,_groups.removeAt(_index));_index=next;});_center();
  }
  KeyEventResult _key(FocusNode _,KeyEvent e){
    final k=e.logicalKey;
    final ok=k==LogicalKeyboardKey.select||k==LogicalKeyboardKey.enter||k==LogicalKeyboardKey.numpadEnter||k==LogicalKeyboardKey.space;
    final back=k==LogicalKeyboardKey.goBack||k==LogicalKeyboardKey.escape||k==LogicalKeyboardKey.browserBack;
    if(back){if(e is KeyDownEvent)_backDown=true;if(e is KeyUpEvent&&_backDown){_backDown=false;Navigator.pop(context);}return KeyEventResult.handled;}
    if(ok){
      if(e is KeyDownEvent){_long=false;_hold?.cancel();if(!_moving&&!_footer)_hold=Timer(const Duration(milliseconds:450),(){if(mounted){_long=true;_startMove();}});}
      if(e is KeyUpEvent){_hold?.cancel();if(!_long)_activate();}
      return KeyEventResult.handled;
    }
    if(k==LogicalKeyboardKey.arrowUp||k==LogicalKeyboardKey.arrowDown){if(e is! KeyUpEvent)_move(k==LogicalKeyboardKey.arrowDown?1:-1);return KeyEventResult.handled;}
    if(k==LogicalKeyboardKey.arrowLeft||k==LogicalKeyboardKey.arrowRight){
      if(e is! KeyUpEvent){final d=k==LogicalKeyboardKey.arrowRight?1:-1;if(_moving){_move(d,edge:true);}else if(_footer){setState(()=>_action=(_action+d).clamp(0,2).toInt());}else if(d>0){setState(()=>_footer=true);}}
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }
  @override Widget build(BuildContext context)=>Dialog(backgroundColor:_iptvColors.panel,insetPadding:const EdgeInsets.all(16),child:SizedBox(width:680,height:(MediaQuery.sizeOf(context).height-40).clamp(240.0,500.0).toDouble(),child:Padding(padding:const EdgeInsets.all(16),child:Focus(autofocus:true,onKeyEvent:_key,child:Column(crossAxisAlignment:CrossAxisAlignment.stretch,children:[
    Text(widget.title,maxLines:1,overflow:TextOverflow.ellipsis,style:TextStyle(fontSize:20,fontWeight:FontWeight.bold)),
    Text('${_groups.where((g)=>!_hidden.contains(g)).length} de ${_groups.length} visibles',style:TextStyle(color:_iptvColors.secondary,fontSize:13)),
    SizedBox(height:8),
    Expanded(child:ListView.builder(controller:_scroll,itemExtent:48,itemCount:_groups.length,itemBuilder:(_,i){
      final g=_groups[i],focused=!_footer&&i==_index,color=focused?_iptvColors.focusedText:_iptvColors.text;
      return GestureDetector(onTap:(){setState((){_footer=false;_index=i;});_activate();},onLongPress:(){setState((){_footer=false;_index=i;});_startMove();},child:Container(margin:const EdgeInsets.only(bottom:4),padding:const EdgeInsets.symmetric(horizontal:10),decoration:BoxDecoration(color:focused?_iptvColors.focus:_iptvColors.button,borderRadius:BorderRadius.circular(8)),child:Row(children:[
        Icon(_hidden.contains(g)?Icons.visibility_off:Icons.visibility,color:color),SizedBox(width:10),Text('${i+1}',style:TextStyle(color:color)),SizedBox(width:10),Expanded(child:Text(g,maxLines:1,overflow:TextOverflow.ellipsis,style:TextStyle(color:color))),Icon(focused&&_moving?Icons.swap_vert:Icons.drag_handle,color:color),
      ])));
    })),
    SizedBox(height:8),
    Row(children:[for(var i=0;i<_buttons.length;i++)Expanded(child:GestureDetector(onTap:(){setState((){_footer=true;_action=i;_moving=false;});_activate();},child:Container(margin:const EdgeInsets.symmetric(horizontal:3),padding:const EdgeInsets.all(10),decoration:BoxDecoration(color:_footer&&_action==i?_iptvColors.focus:_iptvColors.button,borderRadius:BorderRadius.circular(8)),child:Text(_buttons[i],textAlign:TextAlign.center,style:TextStyle(fontSize:12,color:_footer&&_action==i?_iptvColors.focusedText:_iptvColors.text)))))]),
    SizedBox(height:6),
    Text(_moving?'↑ ↓ Mover · ← Inicio · → Final · OK Soltar':'OK Mostrar/ocultar · OK prolongado Mover · → Acciones · Atrás Cancelar',textAlign:TextAlign.center,style:TextStyle(color:_iptvColors.secondary,fontSize:11)),
  ])))));
}

class _IptvBatchDialog extends StatefulWidget{
  const _IptvBatchDialog({required this.title,required this.names,this.logos,this.initial=0,this.selected,this.reset,this.linked,this.cyclic=false});
  final String title;
  final List<String> names;
  final List<String>? logos;
  final int initial;
  final Set<int>? selected;
  final List<int>? reset;
  final Set<int>? linked;
  final bool cyclic;
  @override State<_IptvBatchDialog> createState()=>_IptvBatchDialogState();
}
class _IptvBatchDialogState extends State<_IptvBatchDialog>{
  late final List<int> _order=List.generate(widget.names.length,(i)=>i);
  late final Set<int> _selected={...?widget.selected};
  late int _index=widget.initial;
  final _scroll=ScrollController();
  bool _moving=false,_actions=false;
  int _action=0;
  bool get _checks=>widget.selected!=null;
  List<String> get _buttons=>_checks?['Seleccionar todos','Deseleccionar todos','Guardar cambios','Cancelar']:[if(widget.reset!=null)'Orden original','Guardar orden','Cancelar'];
  int get _saveIndex=>_buttons.length-2;
  @override void initState(){super.initState();_center();}
  @override void dispose(){_scroll.dispose();super.dispose();}
  void _center(){WidgetsBinding.instance.addPostFrameCallback((_){if(!mounted||!_scroll.hasClients)return;final p=_scroll.position;_scroll.jumpTo((_index*48.0-p.viewportDimension/2+24).clamp(0.0,p.maxScrollExtent).toDouble());});}
  void _activate(){
    if(_actions){
      if(_action==_saveIndex){Navigator.pop(context,_checks?[for(final i in _order)if(_selected.contains(i))i]:List<int>.of(_order));return;}
      if(_action==_buttons.length-1){Navigator.pop(context);return;}
      setState((){if(_checks){if(_action==0)_selected.addAll(_order);else _selected.clear();}else if(widget.reset!=null){_order..clear()..addAll(widget.reset!);_index=0;}});_center();return;
    }
    if(_order.isEmpty)return;
    setState((){if(_checks){final id=_order[_index];if(!_selected.remove(id))_selected.add(id);}else{_moving=!_moving;}});
  }
  void _move(int delta){
    if(_actions){if(delta<0){setState(()=>_actions=false);_center();}return;}
    if(_order.isEmpty)return;
    final next=widget.cyclic?(_index+delta+_order.length)%_order.length:_index+delta;
    if(next<0)return;
    if(next>=_order.length){if(!_moving)setState((){_actions=true;_action=_saveIndex;});return;}
    setState((){if(_moving)_order.insert(next,_order.removeAt(_index));_index=next;});_center();
  }
  KeyEventResult _key(FocusNode n,KeyEvent e){
    final k=e.logicalKey;
    final ok=k==LogicalKeyboardKey.select||k==LogicalKeyboardKey.enter||k==LogicalKeyboardKey.numpadEnter||k==LogicalKeyboardKey.space;
    final back=k==LogicalKeyboardKey.goBack||k==LogicalKeyboardKey.escape||k==LogicalKeyboardKey.browserBack;
    if(ok||back){if(e is KeyDownEvent){if(ok)_activate();else if(_moving)setState(()=>_moving=false);else Navigator.pop(context);}return KeyEventResult.handled;}
    if(k==LogicalKeyboardKey.arrowUp||k==LogicalKeyboardKey.arrowDown){if(e is! KeyUpEvent)_move(k==LogicalKeyboardKey.arrowDown?1:-1);return KeyEventResult.handled;}
    if(k==LogicalKeyboardKey.arrowLeft||k==LogicalKeyboardKey.arrowRight){
      if(e is! KeyUpEvent)setState((){if(!_actions){_moving=false;_actions=true;_action=_saveIndex;}else{_action=(_action+(k==LogicalKeyboardKey.arrowRight?1:-1)).clamp(0,_buttons.length-1).toInt();}});
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }
  Widget _row(int i){
    final id=_order[i],focused=!_actions&&i==_index;
    final color=focused? _iptvColors.focusedText :_iptvColors.text;
    final logo=widget.logos?[id]??'';
    return GestureDetector(onTap:(){setState((){_actions=false;_index=i;});_activate();},child:Container(
      margin:const EdgeInsets.only(bottom:4),padding:const EdgeInsets.symmetric(horizontal:10),
      decoration:BoxDecoration(color:focused?_iptvColors.focus:_iptvColors.button,borderRadius:BorderRadius.circular(8)),
      child:Row(children:[
        if(_checks)Icon(_selected.contains(id)?Icons.check_box:Icons.check_box_outline_blank,color:color)else SizedBox(width:30,child:Text('${i+1}',style:TextStyle(color:color))),
        if(logo.isNotEmpty)...[SizedBox(width:8),SizedBox(width:44,height:30,child:Image.network(logo,fit:BoxFit.contain,cacheWidth:128,errorBuilder:(_,__,___)=>SizedBox.shrink()))],
        SizedBox(width:8),Expanded(child:Text(widget.names[id],maxLines:1,overflow:TextOverflow.ellipsis,style:TextStyle(color:color,fontSize:14))),
        if(widget.linked?.contains(id)==true)Icon(Icons.link,color:focused? _iptvColors.focusedText :_iptvColors.focus,size:18),
        if(!_checks)Icon(focused&&_moving?Icons.swap_vert:Icons.drag_handle,color:color,size:18),
      ])));
  }
  @override Widget build(BuildContext context)=>Dialog(backgroundColor:_iptvColors.panel,insetPadding:const EdgeInsets.all(16),shape:RoundedRectangleBorder(borderRadius:BorderRadius.circular(14)),child:SizedBox(width:680,height:(MediaQuery.sizeOf(context).height-40).clamp(240.0,500.0).toDouble(),child:Padding(padding:const EdgeInsets.all(16),child:Focus(autofocus:true,onKeyEvent:_key,child:Column(crossAxisAlignment:CrossAxisAlignment.stretch,children:[
    Text(widget.title,maxLines:1,overflow:TextOverflow.ellipsis,style:TextStyle(fontSize:20,fontWeight:FontWeight.bold)),
    Text(_checks?'${_selected.length} de ${_order.length} favoritos':_moving?'Moviendo · OK para soltar':'${_order.length} elementos · OK para seleccionar',style:TextStyle(color:_iptvColors.secondary,fontSize:12)),
    SizedBox(height:10),
    Expanded(child:ListView.builder(controller:_scroll,itemExtent:48,itemCount:_order.length,itemBuilder:(_,i)=>_row(i))),
    SizedBox(height:8),
    Row(children:[for(var i=0;i<_buttons.length;i++)Expanded(child:GestureDetector(onTap:(){setState((){_actions=true;_action=i;});_activate();},child:Container(margin:const EdgeInsets.symmetric(horizontal:3),padding:const EdgeInsets.symmetric(vertical:10,horizontal:4),decoration:BoxDecoration(color:_actions&&_action==i?_iptvColors.focus:_iptvLegacy(const Color(0xFF303B4D),_iptvColors.button),borderRadius:BorderRadius.circular(8)),child:Text(_buttons[i],textAlign:TextAlign.center,maxLines:2,style:TextStyle(color:_actions&&_action==i? _iptvColors.focusedText :_iptvColors.text,fontSize:12,fontWeight:FontWeight.w600)))))]),
    SizedBox(height:6),Text(_checks?'↑ ↓ Navegar · OK Marcar · ← → Acciones':'↑ ↓ Navegar / mover · OK Seleccionar / soltar · ← → Acciones',textAlign:TextAlign.center,style:TextStyle(color:_iptvColors.secondary,fontSize:11)),
  ]))))); 
}


class _IptvMarquee extends StatefulWidget{
  const _IptvMarquee({required this.text,required this.active,required this.style});
  final String text;final bool active;final TextStyle style;
  @override State<_IptvMarquee> createState()=>_IptvMarqueeState();
}
class _IptvMarqueeState extends State<_IptvMarquee>{
  final _scroll=ScrollController();Timer? _timer;int _generation=0;
  void _restart(){
    _timer?.cancel();final g=++_generation;
    WidgetsBinding.instance.addPostFrameCallback((_){if(!mounted||g!=_generation||!_scroll.hasClients)return;_scroll.jumpTo(0);if(widget.active)_timer=Timer(const Duration(seconds:1),()=>_run(g));});
  }
  Future<void> _run(int g) async{
    if(!mounted||g!=_generation||!_scroll.hasClients)return;
    final end=_scroll.position.maxScrollExtent;if(end<=0)return;
    await _scroll.animateTo(end,duration:Duration(milliseconds:(end*35).round().clamp(800,15000).toInt()),curve:Curves.linear);
    if(!mounted||g!=_generation)return;
    _timer=Timer(const Duration(seconds:1),(){if(mounted&&g==_generation){_scroll.jumpTo(0);_timer=Timer(const Duration(seconds:1),()=>_run(g));}});
  }
  @override void initState(){super.initState();_restart();}
  @override void didUpdateWidget(covariant _IptvMarquee old){super.didUpdateWidget(old);if(old.text!=widget.text||old.active!=widget.active)_restart();}
  @override void dispose(){_timer?.cancel();_generation++;_scroll.dispose();super.dispose();}
  @override Widget build(BuildContext context)=>widget.active?SingleChildScrollView(controller:_scroll,scrollDirection:Axis.horizontal,physics:const NeverScrollableScrollPhysics(),child:Text(widget.text,maxLines:1,style:widget.style)):Text(widget.text,maxLines:1,overflow:TextOverflow.ellipsis,style:widget.style);
}
class _IptvSearchDialog extends StatefulWidget{
  const _IptvSearchDialog({required this.search,required this.name,required this.logo,required this.associated,required this.onContext,required this.onProgramme,required this.editQuery,required this.blockRelease});
  final Future<List<_IptvSearchHit>> Function(String,bool) search;
  final String Function(_Channel) name,logo;
  final bool Function(_Channel) associated;
  final Future<void> Function(_Channel) onContext;
  final Future<void> Function(_IptvSearchHit) onProgramme;
  final Future<String?> Function(String) editQuery;
  final void Function(PhysicalKeyboardKey) blockRelease;
  @override State<_IptvSearchDialog> createState()=>_IptvSearchDialogState();
}
class _IptvSearchDialogState extends State<_IptvSearchDialog>{
  final _query=TextEditingController();final _focus=FocusNode();final _scroll=ScrollController();
  List<_IptvSearchHit> _hits=[];bool _programmes=false,_editing=false,_busy=false,_long=false;int _zone=0,_index=0,_gen=0;Timer? _debounce,_hold;
  void _search(){
    _debounce?.cancel();final g=++_gen;
    setState(()=>_busy=true);
    _debounce=Timer(const Duration(milliseconds:250),()async{
      List<_IptvSearchHit> hits=[];try{hits=await widget.search(_query.text,_programmes);}catch(_){}
      if(!mounted||g!=_gen)return;
      setState((){_hits=hits;_index=0;_busy=false;});if(_scroll.hasClients)_scroll.jumpTo(0);
    });
  }
  @override void initState(){super.initState();_search();}
  @override void dispose(){_debounce?.cancel();_hold?.cancel();_query.dispose();_focus.dispose();_scroll.dispose();super.dispose();}
  double get _resultExtent=>_programmes?78.0:60.0;
  bool _contextOpen=false,_searchBackDown=false;
  Future<void> _context() async{if(_hits.isEmpty||_busy||_contextOpen)return;_contextOpen=true;try{await widget.onContext(_hits[_index].channel);}finally{_contextOpen=false;if(mounted){setState((){});_focus.requestFocus();}}}
  Future<void> _activate() async{
    if(_zone==0){setState(()=>_programmes=!_programmes);_search();return;}
    if(_zone==1){setState(()=>_editing=true);final q=await widget.editQuery(_query.text);if(!mounted)return;setState((){_editing=false;_zone=2;if(q!=null)_query.text=q;});if(q!=null)_search();_focus.requestFocus();return;}
    if(_hits.isEmpty||_busy)return;
    final hit=_hits[_index],p=hit.programme;
    if(p!=null&&p.start.isAfter(DateTime.now())){await widget.onProgramme(hit);if(mounted)_focus.requestFocus();return;}
    if(mounted)Navigator.pop(context,hit);
  }
  void _move(int d){
    setState((){if(_zone==2&&_hits.isNotEmpty){if(_index==0&&d<0)_zone=1;else _index=(_index+d).clamp(0,_hits.length-1).toInt();}else{_zone=(_zone+d).clamp(0,2).toInt();}});
    if(_zone==2&&_scroll.hasClients){final p=_scroll.position;_scroll.jumpTo((_index*_resultExtent-p.viewportDimension/2+_resultExtent/2).clamp(0.0,p.maxScrollExtent).toDouble());}
  }
  KeyEventResult _key(FocusNode n,KeyEvent e){
    if(_editing||_contextOpen||ModalRoute.of(context)?.isCurrent!=true)return KeyEventResult.ignored;
    final k=e.logicalKey,ok=k==LogicalKeyboardKey.select||k==LogicalKeyboardKey.enter||k==LogicalKeyboardKey.numpadEnter||k==LogicalKeyboardKey.space;
    if(ok){if(e is KeyDownEvent){_long=false;_hold?.cancel();if(_zone==2&&!_busy&&_hits.isNotEmpty)_hold=Timer(const Duration(milliseconds:400),(){if(!mounted||_long)return;_long=true;widget.blockRelease(e.physicalKey);unawaited(_context());});}if(e is KeyRepeatEvent&&_zone==2&&!_long&&!_busy&&_hits.isNotEmpty){_hold?.cancel();_long=true;widget.blockRelease(e.physicalKey);unawaited(_context());}if(e is KeyUpEvent){_hold?.cancel();if(!_long)unawaited(_activate());}return KeyEventResult.handled;}
    if(k==LogicalKeyboardKey.goBack||k==LogicalKeyboardKey.escape||k==LogicalKeyboardKey.browserBack){if(e is KeyDownEvent)_searchBackDown=true;if(e is KeyUpEvent&&_searchBackDown){_searchBackDown=false;Navigator.pop(context);}return KeyEventResult.handled;}
    if(k==LogicalKeyboardKey.contextMenu){if(e is KeyUpEvent&&_zone==2)unawaited(_context());return KeyEventResult.handled;}
    if(k==LogicalKeyboardKey.arrowUp||k==LogicalKeyboardKey.arrowDown){if(e is! KeyUpEvent)_move(k==LogicalKeyboardKey.arrowDown?1:-1);return KeyEventResult.handled;}
    if(k==LogicalKeyboardKey.arrowLeft||k==LogicalKeyboardKey.arrowRight){if(e is KeyDownEvent&&_zone==0){setState(()=>_programmes=!_programmes);_search();}return KeyEventResult.handled;}
    return KeyEventResult.ignored;
  }
  void _finishEdit(){setState((){_editing=false;_zone=2;});WidgetsBinding.instance.addPostFrameCallback((_){if(mounted)_focus.requestFocus();});}
  Widget _bar(String text,int zone)=>GestureDetector(onTap:(){setState(()=>_zone=zone);unawaited(_activate());},child:Container(padding:const EdgeInsets.all(10),decoration:BoxDecoration(color:_zone==zone?_iptvColors.focus:_iptvColors.button,borderRadius:BorderRadius.circular(8)),child:Text(text,style:TextStyle(color:_zone==zone? _iptvColors.focusedText :_iptvColors.text))));
  @override Widget build(BuildContext context)=>Dialog(backgroundColor:_iptvColors.panel,child:SizedBox(width:700,height:(MediaQuery.sizeOf(context).height-50).clamp(240.0,500.0).toDouble(),child:Padding(padding:const EdgeInsets.all(16),child:Focus(focusNode:_focus,autofocus:true,onKeyEvent:_key,child:Column(crossAxisAlignment:CrossAxisAlignment.stretch,children:[
    Text('Buscar en TV en vivo',style:TextStyle(fontSize:20,fontWeight:FontWeight.bold)),SizedBox(height:8),
    _bar(_programmes?'Buscar programas  ·  ← → Cambiar':'Buscar canales  ·  ← → Cambiar',0),SizedBox(height:6),
    _bar(_query.text.isEmpty?'Introducir búsqueda':_query.text,1),
    SizedBox(height:8),
    Expanded(child:_busy?Center(child:CircularProgressIndicator()):_hits.isEmpty?Center(child:Text('Sin resultados')):ListView.builder(controller:_scroll,itemExtent:_resultExtent,itemCount:_hits.length,itemBuilder:(_,i){
      final hit=_hits[i],c=hit.channel,p=hit.programme,active=_zone==2&&_index==i;final color=active? _iptvColors.focusedText :_iptvColors.text;final logo=widget.logo(c);
      return GestureDetector(onTap:(){setState((){_zone=2;_index=i;});unawaited(_activate());},onLongPress:(){setState((){_zone=2;_index=i;});unawaited(_context());},child:Container(margin:const EdgeInsets.only(bottom:4),padding:const EdgeInsets.all(6),decoration:BoxDecoration(color:active?_iptvColors.focus:_iptvColors.button,borderRadius:BorderRadius.circular(8)),child:Row(children:[
        SizedBox(width:48,height:36,child:logo.isEmpty?Icon(Icons.tv,color:color):Image.network(logo,fit:BoxFit.contain,cacheWidth:128,errorBuilder:(_,__,___)=>Icon(Icons.tv,color:color))),
        SizedBox(width:8),Expanded(child:Column(mainAxisAlignment:MainAxisAlignment.center,crossAxisAlignment:CrossAxisAlignment.start,children:[Text(p==null?widget.name(c):epgPlainText(p.title),maxLines:1,overflow:TextOverflow.ellipsis,style:TextStyle(color:color,fontWeight:FontWeight.bold)),if(p!=null)Text('${widget.name(c)} · ${p.start.toLocal().day}/${p.start.toLocal().month} ${p.start.toLocal().hour.toString().padLeft(2,'0')}:${p.start.toLocal().minute.toString().padLeft(2,'0')}',maxLines:1,overflow:TextOverflow.ellipsis,style:TextStyle(color:color,fontSize:12)),Text('${c.sourceName} / ${c.group}',maxLines:1,overflow:TextOverflow.ellipsis,style:TextStyle(color:active? _iptvLegacy(Colors.black87,_iptvColors.focusedText) :_iptvColors.focus,fontSize:12))])),
        if(widget.associated(c))Icon(Icons.link,color:active? _iptvColors.focusedText :_iptvColors.focus),
      ])));
    })),
    Text('OK Abrir · OK prolongado / MENÚ Opciones · ATRÁS Volver',textAlign:TextAlign.center,style:TextStyle(fontSize:11,color:_iptvColors.secondary)),
  ])))));
}

typedef _ExistingSourceGroup = ({String id, String name, String origin, int count, String logo});

class _ExistingSourceGroupPicker extends StatefulWidget {
  const _ExistingSourceGroupPicker({required this.channelName, required this.entries});
  final String channelName;
  final List<_ExistingSourceGroup> entries;
  @override State<_ExistingSourceGroupPicker> createState() => _ExistingSourceGroupPickerState();
}

class _ExistingSourceGroupPickerState extends State<_ExistingSourceGroupPicker> {
  final _focus = FocusNode();
  final _scroll = ScrollController();
  int _index = 0;
  bool _backDown = false, _okDown = false;
  static const double _extent = 66;
  @override void dispose() { _focus.dispose(); _scroll.dispose(); super.dispose(); }
  void _choose() => Navigator.pop(context, widget.entries[_index].id);
  KeyEventResult _key(FocusNode node, KeyEvent event) {
    final key = event.logicalKey;
    if (key == LogicalKeyboardKey.arrowUp || key == LogicalKeyboardKey.arrowDown) {
      if (event is! KeyUpEvent) {
        setState(() => _index = (_index + (key == LogicalKeyboardKey.arrowDown ? 1 : -1)) % widget.entries.length);
        if (_scroll.hasClients) {
          final p = _scroll.position;
          _scroll.jumpTo((_index * _extent - p.viewportDimension / 2 + _extent / 2).clamp(0.0,p.maxScrollExtent).toDouble());
        }
      }
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.select || key == LogicalKeyboardKey.enter || key == LogicalKeyboardKey.numpadEnter || key == LogicalKeyboardKey.space) {
      if (event is KeyDownEvent) _okDown = true;
      if (event is KeyUpEvent && _okDown) { _okDown = false; _choose(); }
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.goBack || key == LogicalKeyboardKey.escape || key == LogicalKeyboardKey.browserBack) {
      if (event is KeyDownEvent) _backDown = true;
      if (event is KeyUpEvent && _backDown) { _backDown = false; Navigator.pop(context); }
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }
  @override Widget build(BuildContext context) => Dialog(
    backgroundColor: _iptvColors.panel,
    child: SizedBox(width: 650, height: (MediaQuery.sizeOf(context).height - 70).clamp(200.0, 460.0).toDouble(),
      child: Padding(padding: const EdgeInsets.all(16), child: Focus(focusNode: _focus, autofocus: true, onKeyEvent: _key,
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text('Añadir a grupo de fuentes alternativas', style: TextStyle(fontSize:20,fontWeight:FontWeight.bold)),
          SizedBox(height:6),
          Text('Canal: ${widget.channelName}', maxLines:1, overflow:TextOverflow.ellipsis, style:TextStyle(color:_iptvColors.secondary)),
          SizedBox(height:12),
          Expanded(child: ListView.builder(controller:_scroll,itemExtent:_extent,itemCount:widget.entries.length,itemBuilder:(_,i) {
            final entry=widget.entries[i], active=i==_index;
            final color=active? _iptvColors.focusedText :_iptvColors.text;
            return GestureDetector(onTap:(){setState(()=>_index=i);_choose();},child:Container(
              margin:const EdgeInsets.only(bottom:4),padding:const EdgeInsets.all(8),
              decoration:BoxDecoration(color:active?_iptvColors.focus:_iptvColors.button,borderRadius:BorderRadius.circular(8)),
              child:Row(children:[
                SizedBox(width:48,height:38,child:entry.logo.isEmpty?Icon(Icons.tv,color:color):Image.network(entry.logo,fit:BoxFit.contain,cacheWidth:128,errorBuilder:(_,__,___)=>Icon(Icons.tv,color:color))),
                SizedBox(width:10),
                Expanded(child:Column(mainAxisAlignment:MainAxisAlignment.center,crossAxisAlignment:CrossAxisAlignment.start,children:[
                  Text(entry.name,maxLines:1,overflow:TextOverflow.ellipsis,style:TextStyle(color:color,fontWeight:FontWeight.bold)),
                  Text(entry.origin,maxLines:1,overflow:TextOverflow.ellipsis,style:TextStyle(color:active? _iptvLegacy(Colors.black87,_iptvColors.focusedText) :_iptvColors.focus,fontSize:12)),
                ])),
                Text('${entry.count} fuentes',style:TextStyle(color:color,fontSize:12)),
              ])));
          })),
          SizedBox(height:8),
          Text('OK Añadir · ATRÁS Cancelar',textAlign:TextAlign.center,style:TextStyle(fontSize:12,color:_iptvColors.secondary)),
        ])))));
}

class _SourceAssociationDialog extends StatefulWidget {
  const _SourceAssociationDialog({required this.channelName,required this.channelLogo,required this.channelId,required this.ids,required this.initialQuery,required this.search,required this.editQuery,required this.name,required this.origin,required this.members,required this.preview,required this.onTest,required this.blockRelease});
  final String channelName,channelLogo,channelId,initialQuery;
  final List<String> ids;
  final List<String> Function(String) search,members;
  final Future<String?> Function(String) editQuery;
  final String Function(String) name,origin;
  final Widget Function(double) preview;
  final void Function(String) onTest;
  final void Function(PhysicalKeyboardKey) blockRelease;
  @override State<_SourceAssociationDialog> createState()=>_SourceAssociationDialogState();
}
class _SourceAssociationDialogState extends State<_SourceAssociationDialog> {
  late final _query=TextEditingController(text:widget.initialQuery);
  late List<String> _results=widget.search(widget.initialQuery);
  final _searchFocus=FocusNode(),_resultsFocus=FocusNode(),_sourcesFocus=FocusNode(),_settingsFocus=FocusNode();
  final _resultScroll=ScrollController(),_sourceScroll=ScrollController(),_settingsPanelScroll=ScrollController();
  int _result=0,_source=0,_setting=0;
  bool _editing=false,_reorder=false;
  Timer? _testHold;bool _testLong=false,_associationBackDown=false;
  List<String> get _ids=>widget.ids;
  @override void dispose(){
    _testHold?.cancel();_query.dispose();_searchFocus.dispose();_resultsFocus.dispose();_sourcesFocus.dispose();_settingsFocus.dispose();
    _resultScroll.dispose();_sourceScroll.dispose();_settingsPanelScroll.dispose();super.dispose();
  }
  void _scroll(ScrollController controller,int index,double extent){
    if(!controller.hasClients)return;
    final p=controller.position;
    final top=index*extent,bottom=top+extent;
    final target=top<p.pixels?top:bottom>p.pixels+p.viewportDimension?bottom-p.viewportDimension:p.pixels;
    controller.jumpTo(target.clamp(0.0,p.maxScrollExtent).toDouble());
  }
  void _selectResult(int index){
    if(_results.isEmpty)return;
    final id=_results[index];
    setState((){
      if(_ids.contains(id)){if(id!=widget.channelId)_ids.remove(id);}
      else{for(final member in widget.members(id)){if(!_ids.contains(member))_ids.add(member);}}
      _source=_source.clamp(0,_ids.length-1).toInt();
    });
  }
  void _moveSource(int delta){
    final next=_source+delta;
    if(next<0||next>=_ids.length)return;
    setState((){if(_reorder)_ids.insert(next,_ids.removeAt(_source));_source=next;});
    _scroll(_sourceScroll,_source,54);
  }
  Future<void> _editSearch()async{if(_editing)return;setState(()=>_editing=true);final value=await widget.editQuery(_query.text);if(!mounted)return;setState((){_editing=false;if(value!=null){_query.text=value;_results=widget.search(value);_result=0;}});WidgetsBinding.instance.addPostFrameCallback((_){if(mounted)(_results.isEmpty?_searchFocus:_resultsFocus).requestFocus();});}
  void _save()=>Navigator.pop(context,true);
  void _settingAction(int i){if(i==0)_save();else Navigator.pop(context,false);}
  bool _isOk(LogicalKeyboardKey k)=>k==LogicalKeyboardKey.select||k==LogicalKeyboardKey.enter||k==LogicalKeyboardKey.numpadEnter||k==LogicalKeyboardKey.space;
  bool _isBack(LogicalKeyboardKey k)=>k==LogicalKeyboardKey.goBack||k==LogicalKeyboardKey.escape||k==LogicalKeyboardKey.browserBack;
  KeyEventResult _keys(int zone,KeyEvent e){
    final k=e.logicalKey;
    final arrow=k==LogicalKeyboardKey.arrowLeft||k==LogicalKeyboardKey.arrowRight||k==LogicalKeyboardKey.arrowUp||k==LogicalKeyboardKey.arrowDown;
    if(!arrow&&!_isOk(k)&&!_isBack(k)&&k!=LogicalKeyboardKey.contextMenu)return KeyEventResult.ignored;
    if(_isOk(k)&&(zone==1||zone==2)){
      String? selected()=>zone==1?(_results.isEmpty?null:_results[_result]):_ids[_source];
      void test(){final id=selected();if(id==null||_testLong||!mounted)return;_testLong=true;widget.blockRelease(e.physicalKey);widget.onTest(id);}
      if(e is KeyDownEvent){_testLong=false;_testHold?.cancel();_testHold=Timer(const Duration(milliseconds:400),test);}
      if(e is KeyRepeatEvent){_testHold?.cancel();test();}
      if(e is KeyUpEvent){_testHold?.cancel();if(!_testLong){if(zone==1)_selectResult(_result);else setState(()=>_reorder=!_reorder);}}
      return KeyEventResult.handled;
    }
    if(_isBack(k)){
      if(e is KeyDownEvent)_associationBackDown=true;
      if(e is KeyUpEvent&&_associationBackDown){_associationBackDown=false;
        if(_reorder){setState(()=>_reorder=false);}
        else{Navigator.pop(context,false);}
      }
      return KeyEventResult.handled;
    }
    if(zone==0&&_isOk(k)){if(e is KeyUpEvent)unawaited(_editSearch());return KeyEventResult.handled;}
    if(e is KeyUpEvent)return KeyEventResult.handled;
    if(k==LogicalKeyboardKey.arrowRight){
      if(zone==0||zone==1){_sourcesFocus.requestFocus();}
      else if(zone==2){setState(()=>_reorder=false);_settingsFocus.requestFocus();}
    }else if(k==LogicalKeyboardKey.arrowLeft){
      if(zone==3){_sourcesFocus.requestFocus();}
      else if(zone==2){setState(()=>_reorder=false);(_results.isEmpty?_searchFocus:_resultsFocus).requestFocus();}
    }else if(k==LogicalKeyboardKey.arrowDown||k==LogicalKeyboardKey.arrowUp){
      final delta=k==LogicalKeyboardKey.arrowDown?1:-1;
      if(zone==0&&delta>0){(_results.isEmpty?_sourcesFocus:_resultsFocus).requestFocus();}
      if(zone==1){
        if(_result==0&&delta<0)_searchFocus.requestFocus();
        else if(_results.isNotEmpty){setState(()=>_result=(_result+delta).clamp(0,_results.length-1).toInt());_scroll(_resultScroll,_result,54);}
      }
      if(zone==2){
        if(!_reorder&&delta>0&&_source==_ids.length-1){setState(()=>_setting=0);_settingsFocus.requestFocus();WidgetsBinding.instance.addPostFrameCallback((_){if(mounted)_scroll(_settingsPanelScroll,_setting,38);});}
        else{_moveSource(delta);}
      }
      if(zone==3){setState(()=>_setting=(_setting+delta).clamp(0,1).toInt());_scroll(_settingsPanelScroll,_setting,38);}
    }else if(e is KeyDownEvent&&_isOk(k)){
      if(zone==0){setState(()=>_editing=true);}
      if(zone==1)_selectResult(_result);
      if(zone==2)setState(()=>_reorder=!_reorder);
      if(zone==3)_settingAction(_setting);
    }else if(e is KeyDownEvent&&k==LogicalKeyboardKey.contextMenu&&zone==2){
      if(_ids[_source]!=widget.channelId)setState(()=>{_ids.removeAt(_source),_source=_source.clamp(0,_ids.length-1).toInt(),_reorder=false});
    }
    return KeyEventResult.handled;
  }
  Widget _zone(FocusNode node,int zone,Widget child,{bool autofocus=false})=>Focus(
    focusNode:node,autofocus:autofocus,onFocusChange:(_){if(mounted)setState((){});},
    onKeyEvent:(_,event)=>_keys(zone,event),child:child);
  Widget _tile({required bool focused,required Widget child,required VoidCallback action,double height=54})=>GestureDetector(
    onTap:action,child:Container(height:height,margin:const EdgeInsets.symmetric(vertical:3),padding:const EdgeInsets.symmetric(horizontal:9),
      decoration:BoxDecoration(color:focused?_iptvColors.focus:_iptvColors.button,borderRadius:BorderRadius.circular(8)),
      child:DefaultTextStyle.merge(style:TextStyle(color:focused? _iptvColors.focusedText :_iptvColors.text,fontSize:13),child:IconTheme.merge(data:IconThemeData(color:focused? _iptvColors.focusedText :_iptvColors.secondary,size:18),child:child))));
  Widget _channelText(String id)=>Expanded(child:Column(mainAxisAlignment:MainAxisAlignment.center,crossAxisAlignment:CrossAxisAlignment.start,children:[
    Text(widget.name(id),maxLines:1,overflow:TextOverflow.ellipsis,style:TextStyle(fontWeight:FontWeight.w600)),
    Text(widget.origin(id),maxLines:1,overflow:TextOverflow.ellipsis,style:TextStyle(fontSize:11)),
  ]));
  Widget _panel(String title,Widget child)=>Expanded(child:Container(padding:const EdgeInsets.all(10),decoration:BoxDecoration(color:_iptvLegacy(const Color(0xFF171C25),_iptvColors.panel),borderRadius:BorderRadius.circular(12)),child:Column(crossAxisAlignment:CrossAxisAlignment.stretch,children:[
    Text(title,style:TextStyle(color:_iptvColors.focus,fontSize:14,fontWeight:FontWeight.bold)),SizedBox(height:8),Expanded(child:child),
  ])));
  @override Widget build(BuildContext context){
    final screen=MediaQuery.sizeOf(context);
    final settings=['Guardar asociación','Cancelar'];
    return Dialog(backgroundColor:_iptvColors.panel,insetPadding:const EdgeInsets.all(14),shape:RoundedRectangleBorder(borderRadius:BorderRadius.circular(14)),
      child:SizedBox(width:screen.width-28,height:screen.height-28,child:Padding(padding:const EdgeInsets.all(12),child:Column(crossAxisAlignment:CrossAxisAlignment.stretch,children:[
        Row(children:[
          SizedBox(width:72,height:44,child:widget.channelLogo.isEmpty?Icon(Icons.tv,size:32):Image.network(widget.channelLogo,fit:BoxFit.contain,cacheWidth:192,errorBuilder:(_,__,___)=>Icon(Icons.tv,size:32))),
          SizedBox(width:12),Expanded(child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
            Text(widget.channelName,maxLines:1,overflow:TextOverflow.ellipsis,style:TextStyle(fontSize:21,fontWeight:FontWeight.bold)),
            Text('Fuentes alternativas · ${_ids.length-1} asociadas',style:TextStyle(color:_iptvColors.secondary,fontSize:12)),
          ])),
        ]),SizedBox(height:10),
        Expanded(child:Row(crossAxisAlignment:CrossAxisAlignment.stretch,children:[
          _panel('Buscar canales',Column(crossAxisAlignment:CrossAxisAlignment.stretch,children:[
            _zone(_searchFocus,0,_tile(focused:_searchFocus.hasFocus,height:38,action:()=>unawaited(_editSearch()),child:Row(children:[Icon(Icons.search),SizedBox(width:7),Expanded(child:Text(_query.text.isEmpty?'Buscar canal':_query.text,maxLines:1,overflow:TextOverflow.ellipsis))]))),
            SizedBox(height:4),
            Expanded(child:_zone(_resultsFocus,1,_results.isEmpty?Center(child:Text('Sin resultados')):ListView.builder(controller:_resultScroll,itemExtent:54,itemCount:_results.length,itemBuilder:(_,i){
              final id=_results[i];return _tile(height:48,focused:_resultsFocus.hasFocus&&_result==i,action:(){_resultsFocus.requestFocus();setState(()=>_result=i);_selectResult(i);},child:Row(children:[Icon(_ids.contains(id)?Icons.check_box:Icons.check_box_outline_blank),SizedBox(width:7),_channelText(id)]));
            }))),
          ])),
          SizedBox(width:10),
          _panel('Prioridad de fuentes',Column(crossAxisAlignment:CrossAxisAlignment.stretch,children:[
            Text('1 = principal · EPG compartida',style:TextStyle(fontSize:11,color:_iptvColors.secondary)),
            Expanded(child:_zone(_sourcesFocus,2,ListView.builder(controller:_sourceScroll,itemExtent:54,itemCount:_ids.length,itemBuilder:(_,i){
              final id=_ids[i];return _tile(height:48,focused:_sourcesFocus.hasFocus&&_source==i,action:(){_sourcesFocus.requestFocus();setState(()=>_source=i);},child:Row(children:[Text('${i+1}',style:TextStyle(fontWeight:FontWeight.bold)),SizedBox(width:8),_channelText(id),if(id!=widget.channelId)GestureDetector(onTap:(){setState((){_ids.remove(id);_source=_source.clamp(0,_ids.length-1).toInt();_reorder=false;});},child:Icon(Icons.delete_outline)),if(_sourcesFocus.hasFocus&&_source==i)Icon(_reorder?Icons.swap_vert:Icons.unfold_more)]));
            }),autofocus:true)),
            Row(children:[
              Expanded(child:Text(_reorder?'↑ ↓ Cambiar orden · OK Terminar':'OK Reordenar · MENÚ Quitar',style:TextStyle(fontSize:11,color:_iptvColors.secondary))),
              GestureDetector(onTap:(){setState(()=>_reorder=true);_moveSource(-1);setState(()=>_reorder=false);},child:Icon(Icons.arrow_upward,size:20)),
              SizedBox(width:10),
              GestureDetector(onTap:(){setState(()=>_reorder=true);_moveSource(1);setState(()=>_reorder=false);},child:Icon(Icons.arrow_downward,size:20)),
            ]),
          ])),
          SizedBox(width:10),
          _panel('Vista previa',LayoutBuilder(builder:(context,box){
            final rowHeight=38.0;
            final videoHeight=(box.maxHeight-2*rowHeight-22).clamp(0.0,box.maxWidth*9/16).toDouble();
            return Column(crossAxisAlignment:CrossAxisAlignment.stretch,children:[
              widget.preview(videoHeight),SizedBox(height:4),
              Expanded(child:_zone(_settingsFocus,3,ListView(controller:_settingsPanelScroll,itemExtent:rowHeight,padding:EdgeInsets.zero,physics:const ClampingScrollPhysics(),children:[
                for(int i=0;i<2;i++)_tile(height:rowHeight-6,focused:_settingsFocus.hasFocus&&_setting==i,action:(){_settingsFocus.requestFocus();setState(()=>_setting=i);_settingAction(i);},child:Row(children:[
                  Expanded(child:Text(settings[i],maxLines:1,overflow:TextOverflow.ellipsis,style:TextStyle(fontWeight:i==0?FontWeight.bold:FontWeight.normal))),
                  if(i==0)Icon(Icons.check),if(i==1)Icon(Icons.close),
                ])),
              ]))),
            ]);
          })),
        ])),SizedBox(height:8),
        Text('← → Cambiar panel    ↑ ↓ Navegar    OK Seleccionar    OK largo Probar    MENÚ Quitar    ATRÁS Cancelar',textAlign:TextAlign.center,style:TextStyle(fontSize:11,color:_iptvColors.secondary)),
      ]))));
  }
}

ButtonStyle get _iptvDialogButtonStyle => ButtonStyle(
  backgroundColor: WidgetStateProperty.resolveWith((states) => states.contains(WidgetState.focused) ? _iptvColors.focus : Colors.transparent),
  foregroundColor: WidgetStateProperty.resolveWith((states) => states.contains(WidgetState.focused) ? _iptvColors.focusedText : _iptvColors.text),
  shape: WidgetStatePropertyAll(RoundedRectangleBorder(borderRadius: BorderRadius.circular(7))),
);

Map<String, dynamic> _readIptvMap(String? value) {
  try { return Map<String, dynamic>.from(jsonDecode(value ?? '{}') as Map); } catch (_) { return {}; }
}

class _ProgrammeInfoDialog extends StatefulWidget {
  const _ProgrammeInfoDialog({required this.entries,required this.initial,required this.channelName,required this.channelLogo,required this.channelNumber,required this.onSelected,required this.canRecord,required this.isRecorded,required this.isReminded,required this.onRecord,required this.onReminder});
  final List<_Programme> entries;
  final int initial,channelNumber;
  final String channelName,channelLogo;
  final ValueChanged<int> onSelected;
  final bool Function(_Programme) canRecord,isRecorded,isReminded;
  final Future<void> Function(_Programme) onRecord,onReminder;
  @override State<_ProgrammeInfoDialog> createState()=>_ProgrammeInfoDialogState();
}
class _ProgrammeInfoDialogState extends State<_ProgrammeInfoDialog>{
  late int _index=widget.initial;
  int _action=-1;
  bool _actionBusy=false;
  List<int> get _actions {final p=widget.entries[_index];return [if(widget.canRecord(p)||widget.isRecorded(p))0,if(p.start.isAfter(DateTime.now())||widget.isReminded(p))1];}
  Future<void> _runAction(int action) async {if(_actionBusy||!_actions.contains(action))return;setState((){_action=-1;_actionBusy=true;});try{final p=widget.entries[_index];if(action==0){await widget.onRecord(p);}else{await widget.onReminder(p);}}finally{if(mounted){setState(()=>_actionBusy=false);_focus.requestFocus();}}}
  Widget _actionButton(int id,bool marked)=>GestureDetector(onTap:()=>unawaited(_runAction(id)),child:Container(width:34,height:30,decoration:BoxDecoration(color:_action==id?_iptvColors.focus:_iptvLegacy(const Color(0xFF303948),_iptvColors.button),borderRadius:BorderRadius.circular(6)),child:Icon(id==0?(marked?Icons.fiber_manual_record:Icons.radio_button_unchecked):marked?Icons.notifications_active:Icons.notifications_none,size:20,color:id==0?(marked?Colors.redAccent:_action==id? _iptvColors.focusedText :_iptvColors.text):_action==id? _iptvColors.focusedText :marked?_iptvColors.focus:_iptvColors.text)));
  final _scroll=ScrollController();
  final _focus=FocusNode();
  String _time(DateTime d){final t=d.toLocal();return '${t.hour.toString().padLeft(2,'0')}:${t.minute.toString().padLeft(2,'0')}';}
  String _date(DateTime d){final t=d.toLocal();const days=['Lunes','Martes','Miércoles','Jueves','Viernes','Sábado','Domingo'];const months=['enero','febrero','marzo','abril','mayo','junio','julio','agosto','septiembre','octubre','noviembre','diciembre'];return '${days[t.weekday-1]}, ${t.day} de ${months[t.month-1]}';}
  void _move(int delta){final next=(_index+delta).clamp(0,widget.entries.length-1).toInt();if(next==_index)return;setState(()=>_index=next);widget.onSelected(next);if(_scroll.hasClients)_scroll.jumpTo(0);}
  @override void dispose(){_scroll.dispose();_focus.dispose();super.dispose();}
  @override Widget build(BuildContext context){
    final p=widget.entries[_index],now=DateTime.now();
    final live=!now.isBefore(p.start)&&now.isBefore(p.stop);
    final minutes=p.stop.difference(p.start).inMinutes;
    final blue =_iptvColors.focus;
    return Dialog(backgroundColor:_iptvColors.panel,insetPadding:const EdgeInsets.symmetric(horizontal:28,vertical:24),shape:RoundedRectangleBorder(borderRadius:BorderRadius.circular(14)),child:Focus(focusNode:_focus,autofocus:true,onKeyEvent:(_,event){
      final k=event.logicalKey;
      final actions=_actions;
      if(_actionBusy)return KeyEventResult.handled;
      if(k==LogicalKeyboardKey.goBack||k==LogicalKeyboardKey.escape||k==LogicalKeyboardKey.browserBack||k==LogicalKeyboardKey.select||k==LogicalKeyboardKey.enter||k==LogicalKeyboardKey.numpadEnter){
        if(event is KeyUpEvent){
          final back=k==LogicalKeyboardKey.goBack||k==LogicalKeyboardKey.escape||k==LogicalKeyboardKey.browserBack;
          if(_action>=0){if(back){setState(()=>_action=-1);}else{unawaited(_runAction(_action));}}
          else{Navigator.pop(context);}
        }
        return KeyEventResult.handled;
      }
      if(event is KeyDownEvent||event is KeyRepeatEvent){
        if(k==LogicalKeyboardKey.arrowLeft||k==LogicalKeyboardKey.arrowRight){
          final delta=k==LogicalKeyboardKey.arrowLeft?-1:1;
          if(_action>=0&&actions.isNotEmpty){setState(()=>_action=actions[(actions.indexOf(_action)+delta).clamp(0,actions.length-1).toInt()]);}
          else{_move(delta);}
          return KeyEventResult.handled;
        }
        if(k==LogicalKeyboardKey.arrowUp||k==LogicalKeyboardKey.arrowDown){
          if(actions.isNotEmpty&&_action<0){if(event is KeyDownEvent)setState(()=>_action=actions.first);}
          else if(_scroll.hasClients){final pos=_scroll.position;_scroll.jumpTo((pos.pixels+(k==LogicalKeyboardKey.arrowDown?48:-48)).clamp(0.0,pos.maxScrollExtent).toDouble());}
          return KeyEventResult.handled;
        }
      }return KeyEventResult.ignored;
    },child:ConstrainedBox(constraints:const BoxConstraints(maxWidth:900,maxHeight:490),child:Padding(padding:const EdgeInsets.all(20),child:Column(crossAxisAlignment:CrossAxisAlignment.stretch,children:[
      Row(children:[Expanded(child:Text('Información del programa',style:TextStyle(color:_iptvColors.secondary,fontSize:14))),Text(_time(now),style:TextStyle(color:blue,fontSize:15))]),
      SizedBox(height:7),
      Divider(color:Colors.white24),
      Expanded(child:Row(crossAxisAlignment:CrossAxisAlignment.start,children:[
        SizedBox(width:30,child:Center(child:Icon(Icons.chevron_left,size:30,color:_index>0?blue:Colors.white24))),
        Flexible(flex:3,child:LayoutBuilder(builder:(_,constraints){
          final h=constraints.maxHeight;
          final posterHeight=(h*(_actions.isEmpty ? 0.575 : 0.50)).clamp(0.0,212.75).toDouble();
          return Column(mainAxisAlignment:MainAxisAlignment.center,children:[
            if(p.poster.startsWith('http'))...[
              SizedBox(height:posterHeight,width:posterHeight*2/3,child:ClipRRect(borderRadius:BorderRadius.circular(10),child:Image.network(p.poster,key:ValueKey(p.poster),fit:BoxFit.cover,cacheHeight:480,errorBuilder:(_,__,___)=>Icon(Icons.image_not_supported_outlined,color:Colors.white38,size:42)))),
              SizedBox(height:h*.025),
            ],
            SizedBox(height:(h*.15).clamp(0.0,62.0).toDouble(),width:112,child:widget.channelLogo.isNotEmpty?Image.network(widget.channelLogo,fit:BoxFit.contain,cacheWidth:256,errorBuilder:(_,__,___)=>Icon(Icons.tv,color:_iptvLegacy(Colors.white54,_iptvColors.secondary))):Icon(Icons.tv,color:_iptvLegacy(Colors.white54,_iptvColors.secondary))),
            if(_actions.isNotEmpty)...[SizedBox(height:h*.045),Row(mainAxisAlignment:MainAxisAlignment.center,children:[for(final id in _actions)...[if(id!=_actions.first)SizedBox(width:8),_actionButton(id,id==0?widget.isRecorded(p):widget.isReminded(p))]])],
            SizedBox(height:8),
          ]);
        })),SizedBox(width:18),
        Expanded(flex:8,child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
          EpgColorText(p.title,maxLines:2,overflow:TextOverflow.ellipsis,style:TextStyle(color:_iptvColors.text,fontSize:25,fontWeight:FontWeight.bold)),
          SizedBox(height:5),Text('${_date(p.start)}',style:TextStyle(color:blue,fontSize:14)),
          SizedBox(height:5),Text('${_time(p.start)} – ${_time(p.stop)} · $minutes min',style:TextStyle(color:_iptvColors.secondary,fontSize:14)),
          if(live)...[SizedBox(height:6),Row(children:[Text('En emisión',style:TextStyle(color:blue)),const Spacer(),Text('${p.stop.difference(now).inMinutes} min restantes',style:TextStyle(color:_iptvColors.secondary,fontSize:12))]),SizedBox(height:4),LinearProgressIndicator(value:(now.difference(p.start).inSeconds/p.stop.difference(p.start).inSeconds.clamp(1,99999999)).clamp(0.0,1.0).toDouble(),color:_iptvColors.accent,backgroundColor:Colors.white24,minHeight:3)],
          if (p.subtitle.isNotEmpty) Padding(padding: const EdgeInsets.only(top: 6), child: EpgColorText(p.subtitle, maxLines: 2, overflow: TextOverflow.ellipsis, style: TextStyle(color: _iptvColors.secondary, fontSize: 14))),
          SizedBox(height:18),
          Expanded(child:Scrollbar(controller:_scroll,thumbVisibility:true,child:SingleChildScrollView(controller:_scroll,padding:const EdgeInsets.only(right:12),child:EpgColorText(p.displayDescription.isEmpty?'Sin información adicional.':p.displayDescription,style:TextStyle(color:_iptvColors.text,fontSize:15,height:1.35))))),
        ])),
        SizedBox(width:30,child:Center(child:Icon(Icons.chevron_right,size:30,color:_index<widget.entries.length-1?blue:Colors.white24))),
      ])),
      Divider(color:Colors.white24),
      SizedBox(height:7),
      Row(children:[
        Expanded(child:EpgColorText(_index>0?widget.entries[_index-1].title:'',maxLines:1,overflow:TextOverflow.ellipsis,style:TextStyle(color:_iptvColors.secondary,fontSize:12))),
        Text('${_index+1} / ${widget.entries.length}',style:TextStyle(color:blue,fontWeight:FontWeight.bold)),
        Expanded(child:EpgColorText(_index+1<widget.entries.length?widget.entries[_index+1].title:'',textAlign:TextAlign.right,maxLines:1,overflow:TextOverflow.ellipsis,style:TextStyle(color:_iptvColors.secondary,fontSize:12))),
      ]),
      SizedBox(height:11),Center(child:Text('← Anterior   ·   Siguiente →   ·   Atrás: volver a la guía',style:TextStyle(color:_iptvLegacy(Colors.white54,_iptvColors.secondary),fontSize:11))),
    ]))))); 
  }
}

class _ChannelOrderDialog extends StatefulWidget {
  const _ChannelOrderDialog({required this.names, required this.original});
  final List<String> names;
  final int original;
  @override
  State<_ChannelOrderDialog> createState() => _ChannelOrderDialogState();
}
class _ChannelOrderDialogState extends State<_ChannelOrderDialog> {
  late int _position = widget.original;
  late final List<String> _names = List.of(widget.names);
  final _scroll = ScrollController();
  bool _selectDown = false;
  void _move(int delta) {
    final next = (_position + delta).clamp(0, _names.length - 1).toInt();
    if (next == _position) return;
    setState(() { _names.insert(next, _names.removeAt(_position)); _position = next; });
    _center();
  }
  void _center() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_scroll.hasClients) return;
      final p = _scroll.position;
      _scroll.jumpTo((_position * 38.0 - p.viewportDimension / 2 + 19).clamp(0.0, p.maxScrollExtent).toDouble());
    });
  }
  @override
  void initState() { super.initState(); _center(); }
  @override
  void dispose() { _scroll.dispose(); super.dispose(); }
  @override
  Widget build(BuildContext context) => AlertDialog(
    backgroundColor: _iptvColors.panel, title: Text('Mover canal'),
    content: SizedBox(width: 480, height: (MediaQuery.sizeOf(context).height - 150).clamp(160.0, 380.0).toDouble(),
      child: Focus(autofocus: true, onKeyEvent: (_, e) {
        final k = e.logicalKey;
        if (k == LogicalKeyboardKey.arrowUp || k == LogicalKeyboardKey.arrowDown) {
          if (e is KeyDownEvent || e is KeyRepeatEvent) _move(k == LogicalKeyboardKey.arrowUp ? -1 : 1);
          return KeyEventResult.handled;
        }
        if (k == LogicalKeyboardKey.select || k == LogicalKeyboardKey.enter) {
          if (e is KeyDownEvent) _selectDown = true;
          if (e is KeyUpEvent && _selectDown) Navigator.pop(context, _position);
          return KeyEventResult.handled;
        }
        return KeyEventResult.ignored;
      }, child: Column(children: [
        Text('Arriba / Abajo: mover · OK: guardar · Atrás: cancelar'),
        Expanded(child: ListView.builder(controller: _scroll, itemExtent: 38, itemCount: _names.length, itemBuilder: (_, i) =>
          Container(margin: const EdgeInsets.only(bottom: 2), padding: const EdgeInsets.symmetric(horizontal: 9),
            decoration: BoxDecoration(color: i == _position ? _iptvColors.focus : Colors.transparent, borderRadius: BorderRadius.circular(7)),
            alignment: Alignment.centerLeft,
            child: Text('${i+1} · ${_names[i]}', maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(color: i == _position ? _iptvColors.focusedText : _iptvColors.text))))),
      ]))));
}
class _VisionRecordingPlayback extends StatefulWidget {
  const _VisionRecordingPlayback({this.chase,required this.reopen,required this.passthrough,required this.player,required this.title,required this.status,required this.poster,required this.logo,required this.description,required this.channel,required this.date,required this.subtitle,required this.source,required this.seconds,required this.opacity,required this.showPoster,required this.showTechnical});
  final String poster,logo,description,channel,date,subtitle,source,title;
  final int seconds,opacity;
  final bool showPoster,showTechnical,passthrough;
  final Future<void> Function(int) reopen;
  final Player player;
  final ValueNotifier<String> status;
  final _VisionChasePlayback? chase;
  @override State<_VisionRecordingPlayback> createState()=>_VisionRecordingPlaybackState();
}
class _VisionRecordingPlaybackState extends State<_VisionRecordingPlayback> {
  final _focus=FocusNode();
  Timer? _timer,_hide;
  StreamSubscription<bool>? _completed;
  bool _controls=true,_backDown=false,_returning=false,_selectDown=false,_openingControls=false,_statsReading=false;
  int _selected=1,_statsAttempts=0;
  bool _scrubbing=false,_menuActive=false,_muteFast=true,_rateBusy=false;
  int _scrubOrigin=0;
  double _rate=1.0;
  double? _savedVolume;
  int _lastGood=0,_retries=0;
  bool _retryFailed=false;
  Future<void> _retryRecording({bool manual=false})async{
    if(!mounted||_returning||_recovering||_seeking)return;
    if(manual){_retries=0;_retryFailed=false;}
    _recovering=true;_seekTarget=null;_scrubbing=false;
    try{
      while(mounted&&!_returning&&_retries<3){
        _retries++;widget.status.value='Recuperando grabación… ($_retries/3)';
        await Future<void>.delayed(Duration(milliseconds:500*_retries));
        if(!mounted||_returning)return;
        try{await widget.reopen(_lastGood);if(!mounted||_returning)return;widget.status.value='';_paused=false;await _applyRate(_rate);return;}catch(_){}
      }
      if(mounted&&!_returning){_retryFailed=true;widget.status.value='No se pudo reproducir el archivo. OK: reintentar · Atrás: salir';}
    }finally{_recovering=false;}
  }
  Future<void> _direction(int direction)=>_seek(direction*_visionSeekSeconds);
  bool _initialHidePending=true, _seeking=false, _progress=false, _recovering=false, _paused=false;
  Timer? _progressTimer;
  int? _seekTarget;
  int _seekDelta=0,_lastRecoveryEdge=0;
  bool _wasPlaying=false;
  String _technical='';
  void _show(){
    if(!mounted||_returning)return;
    setState(()=>_controls=true);
    _hide?.cancel();
    if(widget.seconds>0&&!_paused&&!_scrubbing&&!_menuActive)_hide=Timer(Duration(seconds:widget.seconds),(){if(mounted&&!_paused&&!_scrubbing&&!_menuActive)setState(()=>_controls=false);});
  }
  void _exit(){
    if(!mounted||_returning)return;
    final route=ModalRoute.of(context);
    if(route?.isCurrent!=true)return;
    _returning=true;
    route?.navigator?.pop();
  }
  void _checkEnd(){
    if(!mounted||_returning)return;
    final p=widget.player, c=widget.chase;
    if(_recovering||_seeking||_scrubbing||_menuActive||_seekTarget!=null||widget.status.value.isNotEmpty||!p.state.completed)return;
    if(c==null){_exit();return;}
    if(_paused||_seeking||_recovering)return;
    final edge=(c.seconds*1000).round(), pos=p.state.position.inMilliseconds;
    if(c.ended&&edge-pos<=1000){_exit();return;}
    if(edge>_lastRecoveryEdge&&edge-pos>1000){
      _lastRecoveryEdge=edge;
      _recovering=true;
      unawaited(_resumeChase(pos));
    }
  }
  Future<void> _resumeChase(int pos) async {
    final p=widget.player,c=widget.chase!;
    try{
      await p.open(Media(c.url),isLive:true,play:false);
      if(!mounted||_returning)return;
      final max=_seekLimit;
      await p.seek(Duration(milliseconds:pos.clamp(0,max).toInt()));
      if(mounted&&!_returning&&!_paused)await p.play();
    }catch(e){debugPrint('[VisionChase] recovery: $e');}
    finally{_recovering=false;}
  }
  Future<void> _readTechnical() async {
    if(!widget.showTechnical||_statsReading||_statsAttempts>=8||_technical.isNotEmpty||!mounted||_returning||!widget.player.state.hasRenderedFrame)return;
    _statsReading=true;_statsAttempts++;
    try{
      final p=widget.player;
      final stats=p.providesNativeStats?await p.getStats():<String,dynamic>{};
      Future<String> field(String key,String prop)async=>(stats[key]??stats[prop]??await p.getProperty(prop))?.toString()??'';
      final h=int.tryParse(await field('videoHeight','video-params/h'));
      var fps=double.tryParse(await field('videoFps','container-fps'));
      if(fps==null||!fps.isFinite||fps<=0){try{fps=(await PlayerOutputFormat.read(p)).fps;}catch(_){}}
      final video=await field('videoCodec','video-codec');
      final audio=await field('audioCodec','audio-codec-name');
      final label=[if(h!=null&&h>0)'${h}p',if(fps!=null&&fps.isFinite&&fps>0)'${fps.round()} fps',if(video.isNotEmpty&&video!='—')video,if(audio.isNotEmpty&&audio!='—')audio].join(' · ');
      if(mounted&&!_returning)setState(()=>_technical=label);
    }catch(_){}finally{_statsReading=false;}
  }
  @override void initState(){
    super.initState();
    _completed=widget.player.streams.completed.listen((done){if(done)_checkEnd();});
    unawaited(SharedPreferences.getInstance().then((prefs){if(mounted)setState(()=>_muteFast=prefs.getBool('vision_recording_mute_fast')??true);}));
    WidgetsBinding.instance.addPostFrameCallback((_) {if(mounted){_focus.requestFocus();_show();_checkEnd();}});
    _timer=Timer.periodic(const Duration(milliseconds:500),(_){
      if(!mounted||_returning)return;
      if(widget.status.value.startsWith('No se pudo reproducir')&&!_retryFailed&&!_recovering&&!_seeking){unawaited(_retryRecording());return;}
      if(widget.status.value.isEmpty&&!_recovering&&widget.player.state.playing&&widget.player.state.hasRenderedFrame){final pos=widget.player.state.position.inMilliseconds;if(pos>0){if((pos-_lastGood).abs()>10000)_retries=0;_lastGood=pos;}}
      _checkEnd();
      if(_initialHidePending&&widget.player.state.playing){_initialHidePending=false;if(_controls)_show();}
      if(widget.player.state.playing&&!_wasPlaying&&_controls&&!_paused)_show();
      _wasPlaying=widget.player.state.playing;
      if(!_returning){if(_controls||_progress)setState((){});unawaited(_readTechnical());}
    });
  }
  @override void dispose(){_completed?.cancel();_timer?.cancel();_hide?.cancel();_progressTimer?.cancel();_focus.dispose();super.dispose();}
  String clock(Duration d)=>d.toString().split('.').first;
  int get _seekLimit {
    final native=widget.player.state.duration.inMilliseconds;
    final c=widget.chase;
    if(c==null)return native>0?native:0;
    final indexed=(c.seconds*1000).round();
    final known=native>0&&native<indexed?native:indexed;
    return (known-1000).clamp(0,known).toInt();
  }
  Future<void> _seek(int seconds) async {
    if(_seeking||_recovering||_returning||_rateBusy||widget.player.state.buffering)return;
    await _seekOnce(widget.player.state.position.inMilliseconds+seconds*1000);
  }
  Future<void> _seekOnce(int target) async {
    if(!mounted||_returning||_recovering||_seeking||_seekLimit<=0)return;
    final p=widget.player;
    final requested=target.clamp(0,_seekLimit).toInt();
    setState((){_seeking=true;_scrubbing=false;_seekTarget=requested;});
    try{
      await p.seek(Duration(milliseconds:requested));
      if(!mounted||_returning)return;
      if(!_paused&&widget.chase!=null&&!p.state.playing)await p.play();
    }catch(e){debugPrint('[VisionREC] seek: ${e.runtimeType}');}
    finally{if(mounted&&!_returning){setState((){_seeking=false;_seekTarget=null;});_show();}}
  }
  void _startScrub(){
    if(_seeking||_recovering||_returning||_seekLimit<=0)return;
    _hide?.cancel();
    setState((){_scrubbing=true;_controls=true;_scrubOrigin=widget.player.state.position.inMilliseconds;_seekTarget=_scrubOrigin.clamp(0,_seekLimit).toInt();});
  }
  void _moveScrub(int seconds){
    if(!_scrubbing)return;
    setState(()=>_seekTarget=((_seekTarget??_scrubOrigin)+seconds*1000).clamp(0,_seekLimit).toInt());
  }
  void _cancelScrub(){setState((){_scrubbing=false;_seekTarget=null;});_show();}
  Future<void> _applyRate(double rate)async{
    final p=widget.player;
    if(rate!=1&&_muteFast){_savedVolume??=p.state.volume;await p.setVolume(0);}
    else if(_savedVolume!=null){await p.setVolume(_savedVolume!);_savedVolume=null;}
    await p.setRate(rate);
    if(rate==1)await p.setAudioPassthrough(widget.passthrough);
    if(mounted)setState(()=>_rate=rate);
  }
  Future<void> _speedMenu()async{
    if(_rateBusy||_seeking||_recovering)return;
    _hide?.cancel();_menuActive=true;
    try{
      final choice=await showDialog<int>(context:context,builder:(_)=>_VisionReminderMenu(title:'Velocidad de reproducción',rows:[for(final n in [1,2,3,4,5,8])(n,'×$n',_rate==n?'Actual':'',Icons.speed),(0,'Audio en avance rápido',_muteFast?'Desactivado':'Activado',Icons.volume_up),(-1,'Cancelar','',Icons.close)]));
      if(!mounted||choice==null||choice<0)return;
      _rateBusy=true;
      if(choice==0){_muteFast=!_muteFast;final prefs=await SharedPreferences.getInstance();await prefs.setBool('vision_recording_mute_fast',_muteFast);await _applyRate(_rate);}
      else{await _applyRate(choice.toDouble());}
    }catch(e){debugPrint('[VisionREC] rate: ${e.runtimeType}');}
    finally{_rateBusy=false;_menuActive=false;if(mounted){_focus.requestFocus();_show();}}
  }
  Future<void> _goToTime()async{
    if(_seeking||_recovering||_returning)return;
    _hide?.cancel();_menuActive=true;
    final current=widget.player.state.position.inSeconds;
    var values=[current~/3600,(current~/60)%60,current%60];
    var field=0;
    try{
      final target=await showDialog<int>(context:context,builder:(ctx)=>StatefulBuilder(builder:(ctx,update){
        return Dialog(backgroundColor:_iptvColors.panel,child:Focus(autofocus:true,onKeyEvent:(_,ev){
          final k=ev.logicalKey;
          if(ev is KeyDownEvent||ev is KeyRepeatEvent){
            if(k==LogicalKeyboardKey.arrowLeft||k==LogicalKeyboardKey.arrowRight){update(()=>field=(field+(k==LogicalKeyboardKey.arrowLeft?2:1))%3);return KeyEventResult.handled;}
            if(k==LogicalKeyboardKey.arrowUp||k==LogicalKeyboardKey.arrowDown){update(()=>values[field]=(values[field]+(k==LogicalKeyboardKey.arrowUp?1:-1)).clamp(0,field==0?(_seekLimit~/3600000):59).toInt());return KeyEventResult.handled;}
          }
          if(ev is KeyUpEvent&&(k==LogicalKeyboardKey.select||k==LogicalKeyboardKey.enter||k==LogicalKeyboardKey.numpadEnter)){Navigator.pop(ctx,(values[0]*3600+values[1]*60+values[2])*1000);return KeyEventResult.handled;}
          if(ev is KeyUpEvent&&(k==LogicalKeyboardKey.goBack||k==LogicalKeyboardKey.escape||k==LogicalKeyboardKey.browserBack)){Navigator.pop(ctx);return KeyEventResult.handled;}
          return KeyEventResult.ignored;
        },child:Padding(padding:const EdgeInsets.all(24),child:Column(mainAxisSize:MainAxisSize.min,children:[Text('Ir a tiempo',style:TextStyle(color:_iptvColors.text,fontSize:22)),const SizedBox(height:20),Row(mainAxisSize:MainAxisSize.min,children:[for(var n=0;n<3;n++)Container(margin:const EdgeInsets.all(6),padding:const EdgeInsets.all(12),color:field==n?_iptvColors.focus:_iptvColors.button,child:Text(values[n].toString().padLeft(2,'0'),style:TextStyle(fontSize:28,color:field==n?_iptvColors.focusedText:_iptvColors.text)))]),Text('← → Campo · ↑ ↓ Valor · OK Confirmar',style:TextStyle(color:_iptvColors.secondary))]))));
      }));
      if(mounted&&target!=null)await _seekOnce(target);
    }finally{_menuActive=false;if(mounted){_focus.requestFocus();_show();}}
  }
  Future<void> _action(int index) async {
    if(_returning)return;
    final p=widget.player;
    try{
      if(index==0){await _direction(-1);return;}
      if(index==2){await _direction(1);return;}
      if(index==3){_exit();return;}
      if(index==4){_startScrub();return;}
      if(index==5){await _speedMenu();return;}
      if(index==6){await _goToTime();return;}
      if(_seeking||_recovering)return;
      _paused=p.state.playing;
      if(_paused){await p.pause();if(mounted)_show();}
      else{await p.play();if(mounted){_hide?.cancel();setState(()=>_controls=false);}}
    }catch(_){}
  }
  Widget _control(int i,IconData icon,String label){
    final focused=_selected==i;
    return Semantics(button:true,label:label,child:GestureDetector(onTap:(){setState(()=>_selected=i);unawaited(_action(i));},child:Container(
      width:52,height:32,margin:const EdgeInsets.symmetric(horizontal:4),
      decoration:BoxDecoration(color:focused?_iptvColors.focus:_iptvColors.button,borderRadius:BorderRadius.circular(8)),
      child:Center(child:i==5?Text('×${_rate.toStringAsFixed(0)}',style:TextStyle(color:focused?_iptvColors.focusedText:_iptvColors.text,fontSize:17,fontWeight:FontWeight.bold)):Icon(icon,size:22,color:focused? _iptvColors.focusedText :_iptvColors.text)),
    )));
  }
  Widget _seekProgress(Duration position,Duration duration){
    return IgnorePointer(child:Container(padding:const EdgeInsets.symmetric(horizontal:20,vertical:12),decoration:BoxDecoration(color:_iptvColors.background.withAlpha(0xDD),borderRadius:BorderRadius.circular(10)),child:Column(mainAxisSize:MainAxisSize.min,children:[
      Row(mainAxisAlignment:MainAxisAlignment.center,children:[Icon(_seekDelta<0?Icons.fast_rewind:Icons.fast_forward,color:_iptvColors.text,size:22),SizedBox(width:8),Text(_seekDelta<0?'−$_visionSeekSeconds s':'+$_visionSeekSeconds s',style:TextStyle(color:_iptvColors.text,fontSize:15))]),
      SizedBox(height:8),
      Row(children:[Text(clock(position),style:TextStyle(color:_iptvColors.secondary,fontSize:13)),const Spacer(),Text(clock(duration),style:TextStyle(color:_iptvColors.secondary,fontSize:13))]),
      SizedBox(height:6),
      ClipRRect(borderRadius:BorderRadius.circular(4),child:LinearProgressIndicator(value:duration.inMilliseconds>0?(position.inMilliseconds/duration.inMilliseconds).clamp(0.0,1.0).toDouble():0.0,minHeight:5,color:_iptvColors.accent,backgroundColor:Colors.white24)),
    ])));
  }
  @override Widget build(BuildContext context){
    final p=widget.player;
    final duration=widget.chase!=null?Duration(milliseconds:(widget.chase!.seconds*1000).round()):p.state.duration,position=Duration(milliseconds:_seekTarget??p.state.position.inMilliseconds);
    return Material(type:MaterialType.transparency,child:Focus(focusNode:_focus,autofocus:true,onKeyEvent:(_,event){
      final k=event.logicalKey;
      if(_scrubbing){
        if(event is KeyDownEvent||event is KeyRepeatEvent){if(k==LogicalKeyboardKey.arrowLeft||k==LogicalKeyboardKey.arrowRight){_moveScrub((k==LogicalKeyboardKey.arrowLeft?-1:1)*_visionSeekSeconds);}}
        if(event is KeyUpEvent){if(k==LogicalKeyboardKey.select||k==LogicalKeyboardKey.enter||k==LogicalKeyboardKey.numpadEnter){unawaited(_seekOnce(_seekTarget??_scrubOrigin));}else if(k==LogicalKeyboardKey.goBack||k==LogicalKeyboardKey.escape||k==LogicalKeyboardKey.browserBack){_cancelScrub();}}
        return KeyEventResult.handled;
      }
      if(_retryFailed){if(event is KeyUpEvent){if(k==LogicalKeyboardKey.select||k==LogicalKeyboardKey.enter)unawaited(_retryRecording(manual:true));else if(k==LogicalKeyboardKey.goBack||k==LogicalKeyboardKey.escape||k==LogicalKeyboardKey.browserBack||k==LogicalKeyboardKey.mediaStop)_exit();}return KeyEventResult.handled;}
      if(k==LogicalKeyboardKey.goBack||k==LogicalKeyboardKey.escape||k==LogicalKeyboardKey.browserBack){
        if(event is KeyDownEvent)_backDown=true;
        if(event is KeyUpEvent&&_backDown){_backDown=false;if(_controls){_hide?.cancel();setState(()=>_controls=false);}else{_exit();}}
        return KeyEventResult.handled;
      }
      if(k==LogicalKeyboardKey.select||k==LogicalKeyboardKey.enter||k==LogicalKeyboardKey.numpadEnter){
        if(event is KeyDownEvent){_selectDown=true;_openingControls=!_controls;if(_openingControls){if(!_paused)_show();}else _hide?.cancel();}
        if(event is KeyUpEvent&&_selectDown){_selectDown=false;if(_openingControls){_openingControls=false;if(_paused){unawaited(_action(1));}else{_show();}}else{unawaited(_action(_selected));}}
        return KeyEventResult.handled;
      }
      if(event is! KeyUpEvent)return KeyEventResult.handled;
      if(k==LogicalKeyboardKey.arrowLeft||k==LogicalKeyboardKey.arrowRight){
        if(_controls){setState(()=>_selected=((){const order=[0,1,2,4,5,6,3];return order[(order.indexOf(_selected)+(k==LogicalKeyboardKey.arrowLeft?6:1))%7];})());_show();}else if(!_paused){unawaited(_direction(k==LogicalKeyboardKey.arrowLeft?-1:1));}return KeyEventResult.handled;
      }
      if(k==LogicalKeyboardKey.arrowUp||k==LogicalKeyboardKey.arrowDown){
        if(_controls&&k==LogicalKeyboardKey.arrowUp){_startScrub();}else if(_controls){_hide?.cancel();setState(()=>_controls=false);}else{_show();}
        return KeyEventResult.handled;
      }
      if(event is KeyUpEvent){
        if(k==LogicalKeyboardKey.mediaPlayPause){unawaited(_action(1));return KeyEventResult.handled;}
        if(k==LogicalKeyboardKey.mediaStop){_exit();return KeyEventResult.handled;}
        if(k==LogicalKeyboardKey.mediaRewind||k==LogicalKeyboardKey.mediaFastForward){unawaited(_action(k==LogicalKeyboardKey.mediaRewind?0:2));return KeyEventResult.handled;}
      }
      return KeyEventResult.ignored;
    },child:Stack(fit:StackFit.expand,children:[
      ValueListenableBuilder<String>(valueListenable:widget.status,builder:(_,status,__)=>status.isEmpty?SizedBox.expand():ColoredBox(color:Colors.black,child:Center(child:Text(status,style:TextStyle(color:_iptvColors.text,fontSize:18))))),

      if(!_controls&&_progress)Positioned(left:24,right:24,bottom:24,child:_seekProgress(position,duration)),
      if(_controls)Positioned(left:24,right:24,bottom:24,child:Container(padding:const EdgeInsets.all(16),decoration:BoxDecoration(color:_iptvColors.background.withAlpha((widget.opacity*255/100).round()),borderRadius:BorderRadius.circular(14)),child:Column(mainAxisSize:MainAxisSize.min,crossAxisAlignment:CrossAxisAlignment.start,children:[
        Row(crossAxisAlignment:CrossAxisAlignment.start,children:[
          if(widget.showPoster&&widget.poster.startsWith('http'))...[
            ClipRRect(borderRadius:BorderRadius.circular(7),child:Image.network(widget.poster,width:96,height:144,cacheHeight:288,fit:BoxFit.contain,errorBuilder:(_,__,___)=>SizedBox.shrink())),SizedBox(width:16)],
          Expanded(child:Column(crossAxisAlignment:CrossAxisAlignment.start,mainAxisSize:MainAxisSize.min,children:[
            Row(children:[Expanded(child:Text('Información del programa',style:TextStyle(color:_iptvColors.focus,fontSize:13))),Text(widget.date,style:TextStyle(color:_iptvColors.secondary,fontSize:13))]),
            SizedBox(height:5),
            EpgColorText(widget.title,maxLines:2,overflow:TextOverflow.ellipsis,style:TextStyle(color:_iptvColors.text,fontSize:19,fontWeight:FontWeight.bold)),
            SizedBox(height:5),
            Text('${widget.chase?.recording==true?'● Grabando · ': 'Grabación · '}${p.state.playing?'En reproducción':'En pausa'}',style:TextStyle(color:_iptvColors.secondary,fontSize:14)),
            Row(children:[Expanded(flex:3,child:EpgColorText(widget.subtitle,maxLines:2,overflow:TextOverflow.ellipsis,style:TextStyle(color:_iptvColors.secondary,fontSize:13))),SizedBox(width:12),Flexible(flex:2,child:Align(alignment:Alignment.centerRight,child:Text(widget.source,maxLines:1,overflow:TextOverflow.ellipsis,style:TextStyle(color:_iptvColors.secondary,fontSize:12))))]),
            if(widget.description.isNotEmpty)...[SizedBox(height:8),EpgColorText(widget.description,maxLines:4,overflow:TextOverflow.ellipsis,style:TextStyle(color:_iptvColors.text,fontSize:14))],
          ])),
        ]),
        SizedBox(height:12),
        Row(crossAxisAlignment:CrossAxisAlignment.center,children:[
          SizedBox(width:96,height:64,child:widget.logo.isEmpty?Icon(Icons.tv,color:_iptvColors.text,size:36):Image.network(widget.logo,cacheWidth:240,fit:BoxFit.contain,errorBuilder:(_,__,___)=>Icon(Icons.tv,color:_iptvColors.text,size:36))),
          SizedBox(width:16),
          Expanded(child:Column(mainAxisSize:MainAxisSize.min,children:[
            Row(children:[Text(clock(position),style:TextStyle(color:_scrubbing?_iptvColors.focus:_iptvColors.secondary,fontSize:14)),Expanded(child:Row(mainAxisAlignment:MainAxisAlignment.center,children:[Flexible(child:Text(widget.channel,maxLines:1,overflow:TextOverflow.ellipsis,style:TextStyle(color:_iptvColors.text,fontSize:21,fontWeight:FontWeight.bold))),if(widget.showTechnical&&_technical.isNotEmpty)...[SizedBox(width:12),Flexible(child:Text(_technical,maxLines:1,overflow:TextOverflow.ellipsis,style:TextStyle(color:_iptvColors.secondary,fontSize:13)))]])),Text(clock(duration),style:TextStyle(color:_iptvColors.secondary,fontSize:14))]),
            if(_scrubbing)Text('${position.inMilliseconds>=_scrubOrigin?'+':'−'}${clock(Duration(milliseconds:(position.inMilliseconds-_scrubOrigin).abs()))} · ← → Desplazar · OK Confirmar · Atrás Cancelar',style:TextStyle(color:_iptvColors.focus,fontSize:14)),
            SizedBox(height:8),
            ClipRRect(borderRadius:BorderRadius.circular(4),child:LinearProgressIndicator(value:duration.inMilliseconds>0?(position.inMilliseconds/duration.inMilliseconds).clamp(0.0,1.0).toDouble():0.0,minHeight:6,color:_iptvColors.accent,backgroundColor:Colors.white24)),
          ])),
        ]),
        SizedBox(height:12),
        Row(mainAxisAlignment:MainAxisAlignment.center,children:[_control(0,Icons.fast_rewind,'−$_visionSeekSeconds s'),_control(1,p.state.playing?Icons.pause:Icons.play_arrow,p.state.playing?'Pausa':'Reproducir'),_control(2,Icons.fast_forward,'+$_visionSeekSeconds s'),_control(4,Icons.linear_scale,'Desplazar barra'),_control(5,Icons.speed,'Velocidad ×${_rate.toStringAsFixed(0)}'),_control(6,Icons.access_time,'Ir a tiempo'),_control(3,Icons.stop,'Salir')]),
      ]))),
    ])));
  }
}

int _visionRecordingOrder(MapEntry<String,Map<String,dynamic>> a,MapEntry<String,Map<String,dynamic>> b){
  num date(Map j)=>(j['captureStart'] as num?)??(j['start'] as num?)??0;
  final order=date(b.value).compareTo(date(a.value));
  return order==0?a.key.compareTo(b.key):order;
}
class _VisionRecordingList extends StatefulWidget {
  const _VisionRecordingList({required this.entries,required this.initialKey,required this.sizes,required this.details,required this.logo,required this.actions,required this.networkUnavailable});
  final List<MapEntry<String,Map<String,dynamic>>> entries;
  final String? initialKey;
  final Map<String,int> sizes;
  final String Function(Map,int) details;
  final String Function(Map) logo;
  final List<(int,String,IconData)> Function(Map,int) actions;
  final bool networkUnavailable;
  @override State<_VisionRecordingList> createState()=>_VisionRecordingListState();
}
class _VisionRecordingListState extends State<_VisionRecordingList>{
  final _scroll=ScrollController();
  late List<MapEntry<String,Map<String,dynamic>>> _entries=List.of(widget.entries);
  late Map<String,int> _sizes=Map.of(widget.sizes);
  late int _index=_entries.indexWhere((e)=>e.key==widget.initialKey).clamp(0,_entries.isEmpty?0:_entries.length-1).toInt();
  bool _refreshing=false,_refreshAgain=false;
  Timer? _actionRefreshTimer;
  Future<void> _refresh() async {
    if(!mounted)return;
    if(_refreshing){_refreshAgain=true;return;}
    _refreshing=true;
    try{
      do{
        _refreshAgain=false;
        final next=[..._visionRecorder.jobs.entries.where((e)=>_visionRecorder.active(e.value)),..._visionRecorder.completedEntries]..sort(_visionRecordingOrder);
        final sizes=<String,int>{};
        for(final e in next){sizes[e.key]=await _visionRecorder.fileSize(e.value);}
        if(!mounted)return;
        final key=_entries.isEmpty?null:_entries[_index].key;
        final oldActions=_entries.isEmpty?<(int,String,IconData)>[]:widget.actions(_entries[_index].value,_sizes[key]??0);
        final actionId=_action>=0&&_action<oldActions.length?oldActions[_action].$1:null;
        final found=next.indexWhere((e)=>e.key==key);
        final nextIndex=found>=0?found:_index.clamp(0,next.isEmpty?0:next.length-1).toInt();
        final nextActions=next.isEmpty?<(int,String,IconData)>[]:widget.actions(next[nextIndex].value,sizes[next[nextIndex].key]??0);
        final match=actionId==null?-1:nextActions.indexWhere((a)=>a.$1==actionId);
        final nextAction=found>=0&&_action>=0&&nextActions.isNotEmpty?(match>=0?match:0):-1;
        final moved=nextIndex!=_index;
        setState((){_entries=next;_sizes=sizes;_index=nextIndex;_action=nextAction;if(actionId!=null&&match<0)_ok=false;});
        if(moved)_reveal();
      }while(_refreshAgain&&mounted);
    }finally{_refreshing=false;}
  }
  int _action=-1;
  bool _ok=false,_cancelBusy=false;
  Future<void> _confirmRecordingAction(String key,int action) async{
    if(_cancelBusy)return;
    final job=_visionRecorder.jobs[key]??_visionRecorder.networkCatalog[key];
    if(job==null)return;
    final deleting=action==3;
    final scheduled=job['state']=='scheduled';
    if(deleting?_visionRecorder.active(job):!['scheduled','recording'].contains(job['state']))return;
    _cancelBusy=true;
    try{
      final confirmed=await showDialog<int>(context:context,barrierDismissible:false,builder:(_)=>_VisionReminderMenu(
        title:deleting?'Confirmar eliminación':scheduled?'Confirmar cancelación':'Confirmar detención',
        subtitle:job['title']?.toString()??'',rows:const [(1,'OK','',Icons.check)]));
      if(!mounted||confirmed!=1)return;
      final current=_visionRecorder.jobs[key]??_visionRecorder.networkCatalog[key];
      if(current==null)return;
      if(deleting){if(_visionRecorder.active(current))return;await _visionRecorder.delete(key);}
      else{if(!['scheduled','recording'].contains(current['state']))return;await _visionRecorder.cancel(key);}
      if(mounted){setState(()=>_action=-1);await _refresh();}
    }catch(_){
      if(mounted)await showDialog<int>(context:context,builder:(_)=>_VisionReminderMenu(title:deleting?'No se pudo eliminar el archivo':'No se pudo detener o cancelar la grabación',rows:const [(1,'OK','',Icons.check)]));
    }finally{_cancelBusy=false;}
  }
  void _move(int delta){
    if(_entries.isEmpty)return;
    setState((){_action=-1;_ok=false;_index=(_index+delta).clamp(0,_entries.length-1).toInt();});
    _reveal();
  }
  void _reveal(){WidgetsBinding.instance.addPostFrameCallback((_){if(mounted&&_scroll.hasClients){final p=_scroll.position;final top=_index*64.0;final offset=p.pixels;if(top<offset)_scroll.jumpTo(top.clamp(0.0,p.maxScrollExtent).toDouble());else if(top+64>offset+p.viewportDimension)_scroll.jumpTo((top+64-p.viewportDimension).clamp(0.0,p.maxScrollExtent).toDouble());}});}
  @override void initState(){super.initState();_visionRecorder.changes.addListener(_refresh);_actionRefreshTimer=Timer.periodic(const Duration(seconds:2),(_)=>unawaited(_refresh()));_reveal();unawaited(_refresh());}
  @override void dispose(){_actionRefreshTimer?.cancel();_visionRecorder.changes.removeListener(_refresh);_scroll.dispose();super.dispose();}
  @override Widget build(BuildContext context){
    final entries=_entries;
    final entry=entries.isEmpty?null:entries[_index];
    final j=entry?.value;
    final actions=j==null?<(int,String,IconData)>[]:widget.actions(j,_sizes[entry!.key]??0);
    final actionIndex=_action>=actions.length?actions.length-1:_action;
    final poster=j?['poster']?.toString()??'';
    final logo=j==null?'':widget.logo(j);
    void activate(int i){if(_cancelBusy||entry==null||i<0||i>=actions.length)return;
      final action=actions[i].$1;
      if(action==1||action==3){unawaited(_confirmRecordingAction(entry.key,action));return;}
      Navigator.pop(context,(entry.key,action));
    }
    return Dialog(backgroundColor:_iptvColors.panel,insetPadding:const EdgeInsets.symmetric(horizontal:32,vertical:24),child:SizedBox(width:1000,height:500,child:Padding(padding:const EdgeInsets.all(18),child:Focus(autofocus:true,onKeyEvent:(_,event){
      if(_cancelBusy)return KeyEventResult.handled;
      final k=event.logicalKey;
      final back=k==LogicalKeyboardKey.goBack||k==LogicalKeyboardKey.escape||k==LogicalKeyboardKey.browserBack;
      if(back){if(event is KeyUpEvent){if(_action>=0)setState(()=>_action=-1);else Navigator.pop(context);}return KeyEventResult.handled;}
      if(k==LogicalKeyboardKey.select||k==LogicalKeyboardKey.enter||k==LogicalKeyboardKey.numpadEnter){
        if(event is KeyDownEvent)_ok=true;
        if(event is KeyUpEvent&&_ok){_ok=false;if(actionIndex>=0)activate(actionIndex);else if(actions.isNotEmpty)setState(()=>_action=0);}
        return KeyEventResult.handled;
      }
      if(event is KeyDownEvent||event is KeyRepeatEvent){
        if(k==LogicalKeyboardKey.arrowRight){if(actions.isNotEmpty)setState(()=>_action=(actionIndex+1).clamp(0,actions.length-1).toInt());}
        else if(k==LogicalKeyboardKey.arrowLeft){if(_action>=0)setState(()=>_action=actionIndex-1);}
        else if(k==LogicalKeyboardKey.arrowUp||k==LogicalKeyboardKey.arrowDown){_move(k==LogicalKeyboardKey.arrowUp?-1:1);}
      }
      return KeyEventResult.handled;
    },child:Column(crossAxisAlignment:CrossAxisAlignment.stretch,children:[
      Expanded(child:Row(crossAxisAlignment:CrossAxisAlignment.start,children:[
        Expanded(flex:5,child:Column(crossAxisAlignment:CrossAxisAlignment.stretch,children:[
          Text('Grabaciones',style:TextStyle(color:_iptvColors.text,fontSize:24,fontWeight:FontWeight.bold)),
          Text('${entries.length} grabaciones · ${entries.where((e)=>['recording','stopping'].contains(e.value['state'])).length} en curso${widget.networkUnavailable?' · SMB no disponible':''}',style:TextStyle(color:_iptvColors.secondary,fontSize:13)),
          const SizedBox(height:12),
          Expanded(child:entries.isEmpty?Center(child:Text('No hay grabaciones',style:TextStyle(color:_iptvColors.secondary))):ListView.builder(controller:_scroll,itemExtent:64,itemCount:entries.length,itemBuilder:(_,i){
          final e=entries[i],v=e.value,selected=i==_index,focused=selected&&_action<0,live=['recording','stopping'].contains(v['state']),scheduled=v['state']=='scheduled';
          final fg=focused?_iptvColors.focusedText:_iptvColors.text;
          final rowActions=selected?actions:const <(int,String,IconData)>[];
          final expanded=selected&&actionIndex>=0&&rowActions.isNotEmpty;
          return GestureDetector(onTap:(){setState((){_index=i;_action=-1;});},child:Container(margin:const EdgeInsets.only(bottom:5),padding:const EdgeInsets.symmetric(horizontal:10),decoration:BoxDecoration(color:focused?_iptvColors.focus:_iptvColors.button,borderRadius:BorderRadius.circular(7),border:selected&&!focused?Border.all(color:_iptvColors.focus):null),child:Row(children:[
            Icon(live?Icons.fiber_manual_record:scheduled?Icons.schedule:Icons.video_library,color:live?Colors.redAccent:fg,size:20),const SizedBox(width:9),
            Expanded(child:Column(mainAxisAlignment:MainAxisAlignment.center,crossAxisAlignment:CrossAxisAlignment.start,children:[
              Text(v['title']?.toString()??'',maxLines:1,overflow:TextOverflow.ellipsis,style:TextStyle(color:fg,fontSize:15,fontWeight:FontWeight.w600)),
              Text(widget.details(v,_sizes[e.key]??0),maxLines:1,overflow:TextOverflow.ellipsis,style:TextStyle(color:focused?fg:_iptvColors.secondary,fontSize:12)),
            ])),if(live&&!expanded)const Text('REC',style:TextStyle(color:Colors.redAccent,fontWeight:FontWeight.bold,fontSize:12)),
            if(selected)AnimatedSize(duration:const Duration(milliseconds:160),alignment:Alignment.centerRight,curve:Curves.easeOut,child:expanded?Row(mainAxisSize:MainAxisSize.min,children:[
              const SizedBox(width:4),
              for(var n=0;n<rowActions.length;n++)GestureDetector(
                behavior:HitTestBehavior.opaque,
                onTap:(){if(_cancelBusy)return;setState(()=>_action=n);activate(n);},
                child:Tooltip(message:rowActions[n].$2,child:Container(
                  margin:const EdgeInsets.only(left:4),width:38,height:40,
                  decoration:BoxDecoration(color:n==actionIndex?_iptvColors.focus:Colors.transparent,borderRadius:BorderRadius.circular(6)),
                  child:Icon(rowActions[n].$3,size:24,color:n==actionIndex?_iptvColors.focusedText:rowActions[n].$1==2?_iptvColors.text:Colors.redAccent),
                )),
              ),
            ]):Icon(Icons.chevron_right,color:fg)),
          ])));
        })),
        ])),
        const SizedBox(width:20),
        Expanded(flex:6,child:j==null?const SizedBox.shrink():Column(crossAxisAlignment:CrossAxisAlignment.stretch,children:[
          Row(crossAxisAlignment:CrossAxisAlignment.start,children:[
            if(poster.startsWith('http'))... [SizedBox(width:110,height:158,child:ClipRRect(borderRadius:BorderRadius.circular(8),child:Image.network(poster,fit:BoxFit.cover,cacheHeight:360,errorBuilder:(_,__,___)=>const Icon(Icons.image_not_supported_outlined)))),const SizedBox(width:14)],
            Expanded(child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
              if(logo.startsWith('http'))SizedBox(width:110,height:56,child:Image.network(logo,fit:BoxFit.contain,errorBuilder:(_,__,___)=>const Icon(Icons.tv))),
              EpgColorText(j['coloredTitle']?.toString()??j['title']?.toString()??'',maxLines:2,overflow:TextOverflow.ellipsis,style:TextStyle(color:_iptvColors.text,fontSize:21,fontWeight:FontWeight.bold)),
              const SizedBox(height:6),Text(widget.details(j,_sizes[entry!.key]??0),style:TextStyle(color:_iptvColors.secondary,fontSize:13)),
            ])),
          ]),
          const SizedBox(height:10),
          Expanded(child:ClipRect(child:SingleChildScrollView(padding:const EdgeInsets.only(bottom:8),child:EpgColorText(j['description']?.toString()??'',style:TextStyle(color:_iptvColors.text,fontSize:15,height:1.25))))),
        ])),
      ])),
      const SizedBox(height:10),Text(actionIndex>=0?'${actions[actionIndex].$2} · OK: confirmar · ← → Opciones · ↑ ↓ Grabaciones · Atrás: cerrar opciones':'↑↓ Grabaciones · → Opciones · Atrás: volver',maxLines:1,overflow:TextOverflow.ellipsis,style:TextStyle(color:_iptvColors.secondary,fontSize:12)),
    ])))));
  }
}

// Read-only sports reports share the IPTV palette and use one explicit
// remote focus owner. Arrows scroll the report; horizontal arrows choose actions.
class _VisionSportsDiagnosticMenu extends StatefulWidget{
  const _VisionSportsDiagnosticMenu({required this.title,required this.result,this.actions=const [(0,'Cerrar')]});
  final String title;
  final Future<String> result;
  final List<(int,String)> actions;
  @override State<_VisionSportsDiagnosticMenu> createState()=>_VisionSportsDiagnosticMenuState();
}
class _VisionSportsDiagnosticMenuState extends State<_VisionSportsDiagnosticMenu>{
  final _focus=FocusNode();
  final _scroll=ScrollController();
  late int _action=widget.actions.length-1;
  bool _down=false;
  @override void dispose(){_focus.dispose();_scroll.dispose();super.dispose();}
  void _close(int? result){if(ModalRoute.of(context)?.isCurrent==true)Navigator.pop(context,result);}
  KeyEventResult _key(FocusNode _,KeyEvent event){
    final k=event.logicalKey;
    if(k==LogicalKeyboardKey.goBack||k==LogicalKeyboardKey.escape||k==LogicalKeyboardKey.browserBack){if(event is KeyUpEvent)_close(null);return KeyEventResult.handled;}
    if(k==LogicalKeyboardKey.select||k==LogicalKeyboardKey.enter||k==LogicalKeyboardKey.numpadEnter||k==LogicalKeyboardKey.space){
      if(event is KeyDownEvent)_down=true;
      if(event is KeyUpEvent&&_down){_down=false;_close(widget.actions[_action].$1);}
      return KeyEventResult.handled;
    }
    if(event is KeyDownEvent||event is KeyRepeatEvent){
      if(k==LogicalKeyboardKey.arrowLeft||k==LogicalKeyboardKey.arrowRight){setState(()=>_action=(_action+(k==LogicalKeyboardKey.arrowLeft?-1:1)).clamp(0,widget.actions.length-1).toInt());return KeyEventResult.handled;}
      if(k==LogicalKeyboardKey.arrowUp||k==LogicalKeyboardKey.arrowDown){
        if(_scroll.hasClients){final p=_scroll.position;_scroll.jumpTo((p.pixels+(k==LogicalKeyboardKey.arrowDown?96:-96)).clamp(0.0,p.maxScrollExtent).toDouble());}
        return KeyEventResult.handled;
      }
    }
    return KeyEventResult.ignored;
  }
  @override Widget build(BuildContext context){
    final screen=MediaQuery.sizeOf(context);
    return Dialog(backgroundColor:_iptvColors.panel,shape:RoundedRectangleBorder(borderRadius:BorderRadius.circular(10)),insetPadding:const EdgeInsets.symmetric(horizontal:32,vertical:18),
      child:Focus(focusNode:_focus,autofocus:true,onKeyEvent:_key,child:SizedBox(width:(screen.width*.78).clamp(280.0,720.0).toDouble(),height:(screen.height*.78).clamp(220.0,480.0).toDouble(),
        child:Padding(padding:const EdgeInsets.all(16),child:Column(crossAxisAlignment:CrossAxisAlignment.stretch,children:[
          Text(widget.title,style:TextStyle(color:_iptvColors.text,fontSize:20,fontWeight:FontWeight.bold)),
          const SizedBox(height:12),
          Expanded(child:FutureBuilder<String>(future:widget.result,builder:(_,snapshot){
            if(snapshot.connectionState!=ConnectionState.done)return Center(child:Text('Consultando…',style:TextStyle(color:_iptvColors.secondary)));
            return Scrollbar(controller:_scroll,thumbVisibility:true,child:SingleChildScrollView(controller:_scroll,padding:const EdgeInsets.only(right:12),child:Text(snapshot.data??'No se pudo completar la consulta.',style:TextStyle(color:_iptvColors.text,fontSize:14,height:1.35))));
          })),
          const SizedBox(height:12),
          Row(mainAxisAlignment:MainAxisAlignment.end,children:[
            for(var i=0;i<widget.actions.length;i++)Flexible(child:GestureDetector(onTap:()=>_close(widget.actions[i].$1),child:Container(margin:const EdgeInsets.only(left:8),padding:const EdgeInsets.symmetric(horizontal:14,vertical:11),
              decoration:BoxDecoration(color:i==_action?_iptvColors.focus:_iptvColors.button,borderRadius:BorderRadius.circular(7)),
              child:Text(widget.actions[i].$2,maxLines:1,overflow:TextOverflow.ellipsis,style:TextStyle(color:i==_action?_iptvColors.focusedText:_iptvColors.text,fontSize:14,fontWeight:FontWeight.w600))))),
          ]),
          const SizedBox(height:6),
          Text('↑↓ Desplazar · ←→ Botones · OK Seleccionar · Atrás Volver',style:TextStyle(color:_iptvColors.secondary,fontSize:12)),
        ])))));
  }
}

// Shared TV-first selector: a single focus owner, compact scrolling rows,
// and an always visible action footer independent from list length.
class _VisionSportsSettingsRow{
  const _VisionSportsSettingsRow({required this.title,this.subtitle='',this.checked,this.icon=Icons.chevron_right,required this.action});
  final String title,subtitle;
  final bool? checked;
  final IconData icon;
  final Future<void> Function() action;
}
class _VisionSportsSettingsMenu extends StatefulWidget{
  const _VisionSportsSettingsMenu({required this.title,this.subtitle='',required this.rows,this.canSave});
  final String title,subtitle;
  final List<_VisionSportsSettingsRow> Function() rows;
  final bool Function()? canSave;
  @override State<_VisionSportsSettingsMenu> createState()=>_VisionSportsSettingsMenuState();
}
class _VisionSportsSettingsMenuState extends State<_VisionSportsSettingsMenu>{
  final _focus=FocusNode();
  final _scroll=ScrollController();
  int _index=0,_footer=-1;
  bool _selectDown=false,_busy=false;
  static const _extent=48.0;
  @override void dispose(){_focus.dispose();_scroll.dispose();super.dispose();}
  void _reveal(){
    if(!_scroll.hasClients)return;
    final p=_scroll.position;
    final top=_index*_extent,bottom=top+_extent;
    final target=top<p.pixels?top:bottom>p.pixels+p.viewportDimension?bottom-p.viewportDimension:p.pixels;
    _scroll.jumpTo(target.clamp(0.0,p.maxScrollExtent).toDouble());
  }
  void _move(int delta){
    final count=widget.rows().length;
    if(count==0){setState(()=>_footer=0);return;}
    setState((){if(_footer>=0){if(delta<0)_footer=-1;}else if(delta>0&&_index==count-1){_footer=0;}else{_index=(_index+delta).clamp(0,count-1).toInt();}});
    _reveal();
  }
  Future<void> _activate()async{
    if(_busy||!mounted)return;
    if(_footer>=0){if(_footer==0||(widget.canSave?.call()??true))Navigator.pop(context,_footer==1);return;}
    final rows=widget.rows();
    if(_index>=rows.length)return;
    _busy=true;
    try{await rows[_index].action();}finally{
      _busy=false;
      if(mounted){setState((){});if(ModalRoute.of(context)?.isCurrent==true)_focus.requestFocus();WidgetsBinding.instance.addPostFrameCallback((_){if(mounted)_reveal();});}
    }
  }
  KeyEventResult _key(FocusNode _,KeyEvent event){
    final k=event.logicalKey;
    if(k==LogicalKeyboardKey.goBack||k==LogicalKeyboardKey.escape||k==LogicalKeyboardKey.browserBack){
      if(event is KeyUpEvent&&!_busy)Navigator.pop(context,false);
      return KeyEventResult.handled;
    }
    if(_busy)return KeyEventResult.handled;
    if(k==LogicalKeyboardKey.select||k==LogicalKeyboardKey.enter||k==LogicalKeyboardKey.numpadEnter||k==LogicalKeyboardKey.space){
      if(event is KeyDownEvent)_selectDown=true;
      if(event is KeyUpEvent&&_selectDown){_selectDown=false;unawaited(_activate());}
      return KeyEventResult.handled;
    }
    if(event is KeyDownEvent||event is KeyRepeatEvent){
      if(k==LogicalKeyboardKey.arrowUp||k==LogicalKeyboardKey.arrowDown){_move(k==LogicalKeyboardKey.arrowUp?-1:1);return KeyEventResult.handled;}
      if(k==LogicalKeyboardKey.arrowRight){setState(()=>_footer=_footer<0?0:1);return KeyEventResult.handled;}
      if(k==LogicalKeyboardKey.arrowLeft){setState(()=>_footer=_footer==1?0:-1);return KeyEventResult.handled;}
    }
    return KeyEventResult.ignored;
  }
  @override Widget build(BuildContext context){
    final rows=widget.rows(),screen=MediaQuery.sizeOf(context);
    Widget button(int i,String label){
      final focused=_footer==i;
      final allowed=i==0||(widget.canSave?.call()??true);
      return GestureDetector(onTap:(){if(!_busy&&allowed)Navigator.pop(context,i==1);},child:Container(
        constraints:const BoxConstraints(minWidth:132,minHeight:42),alignment:Alignment.center,
        decoration:BoxDecoration(color:focused?_iptvColors.focus:_iptvColors.button,borderRadius:BorderRadius.circular(7)),
        child:Text(label,style:TextStyle(color:!allowed?_iptvColors.secondary:focused?_iptvColors.focusedText:_iptvColors.text,fontSize:15,fontWeight:FontWeight.w600))));
    }
    return Dialog(backgroundColor:_iptvColors.panel,shape:RoundedRectangleBorder(borderRadius:BorderRadius.circular(10)),insetPadding:const EdgeInsets.symmetric(horizontal:32,vertical:18),
      child:Focus(focusNode:_focus,autofocus:true,onKeyEvent:_key,child:SizedBox(
        width:screen.width*.72>720?720:screen.width*.72,
        height:(screen.height*.88).clamp(260.0,640.0).toDouble(),
        child:Padding(padding:const EdgeInsets.all(16),child:Column(crossAxisAlignment:CrossAxisAlignment.stretch,children:[
          Text(widget.title,style:TextStyle(color:_iptvColors.text,fontSize:22,fontWeight:FontWeight.bold)),
          if(widget.subtitle.isNotEmpty)Text(widget.subtitle,maxLines:2,overflow:TextOverflow.ellipsis,style:TextStyle(color:_iptvColors.secondary,fontSize:13)),
          const SizedBox(height:10),
          Expanded(child:Scrollbar(controller:_scroll,thumbVisibility:rows.length*_extent>screen.height*.55,child:ListView.builder(
            controller:_scroll,itemExtent:_extent,itemCount:rows.length,itemBuilder:(_,i){
              final row=rows[i],focused=_footer<0&&_index==i;
              final fg=focused?_iptvColors.focusedText:_iptvColors.text;
              return GestureDetector(onTap:(){if(_busy)return;setState((){_index=i;_footer=-1;});unawaited(_activate());},child:Container(
                margin:const EdgeInsets.only(bottom:4),padding:const EdgeInsets.symmetric(horizontal:12),
                decoration:BoxDecoration(color:focused?_iptvColors.focus:_iptvColors.button,borderRadius:BorderRadius.circular(7)),
                child:Row(children:[
                  Icon(row.checked==null?row.icon:(row.checked! ? Icons.check_box : Icons.check_box_outline_blank),color:fg,size:21),
                  const SizedBox(width:10),
                  Expanded(child:Column(mainAxisAlignment:MainAxisAlignment.center,crossAxisAlignment:CrossAxisAlignment.start,children:[
                    Text(row.title,maxLines:1,overflow:TextOverflow.ellipsis,style:TextStyle(color:fg,fontSize:15)),
                    if(row.subtitle.isNotEmpty)Text(row.subtitle,maxLines:1,overflow:TextOverflow.ellipsis,style:TextStyle(color:focused?_iptvColors.focusedText:_iptvColors.secondary,fontSize:11)),
                  ])),
                  if(row.checked==null)Icon(Icons.chevron_right,color:fg,size:20),
                ])));
            }))),
          const SizedBox(height:10),
          Row(mainAxisAlignment:MainAxisAlignment.end,children:[button(0,'Cancelar'),const SizedBox(width:10),button(1,'Guardar')]),
          const SizedBox(height:6),
          Text('↑↓ Lista · → Botones · ← Volver a la lista · OK Seleccionar · Atrás Cancelar',maxLines:2,style:TextStyle(color:_iptvColors.secondary,fontSize:12)),
        ])))));
  }
}

class _VisionReminderMenu extends StatefulWidget {
  const _VisionReminderMenu({required this.title,required this.rows,this.subtitle='',this.programmeAlert=false,this.poster='',this.logo='',this.description='',this.automatic=false,this.initialIndex=0,this.submenuIds=const <int>{},this.recordingInfo=false,this.recordingIds=const <int>{},this.destructiveIds=const <int>{}});
  final String title,subtitle,poster,logo,description;
  final bool programmeAlert,automatic,recordingInfo;
  final int initialIndex;
  final Set<int> submenuIds,recordingIds,destructiveIds;
  final List<(int,String,String,IconData)> rows;
  @override State<_VisionReminderMenu> createState()=>_VisionReminderMenuState();
}
class _VisionReminderMenuState extends State<_VisionReminderMenu>{
  List<(int,String,String,IconData)> get _rows=>widget.rows.where((row)=>row.$2!='Volver').toList();
  late int _index=_rows.isEmpty?0:widget.initialIndex.clamp(0,_rows.length-1).toInt();
  @override void initState(){super.initState();WidgetsBinding.instance.addPostFrameCallback((_){if(mounted&&_index>0&&_scroll.hasClients){final p=_scroll.position;_scroll.jumpTo((_index*58.0-p.viewportDimension/2+29).clamp(0.0,p.maxScrollExtent).toDouble());}});}
  final _focus=FocusNode();
  final _scroll=ScrollController();
  bool _selectDown=false;
  void _move(int delta){
    if(_rows.isEmpty)return;
    setState(()=>_index=(_index+delta+_rows.length)%_rows.length);
    WidgetsBinding.instance.addPostFrameCallback((_){if(mounted&&_scroll.hasClients){final p=_scroll.position;_scroll.jumpTo((_index*58.0-p.viewportDimension/2+29).clamp(0.0,p.maxScrollExtent).toDouble());}});
  }
  @override void dispose(){_focus.dispose();_scroll.dispose();super.dispose();}
  @override Widget build(BuildContext context)=>Dialog(
    backgroundColor:_iptvColors.panel,shape:RoundedRectangleBorder(borderRadius:BorderRadius.circular(10)),
    child:Focus(focusNode:_focus,autofocus:true,onKeyEvent:(_,event){
      final k=event.logicalKey;
      if(k==LogicalKeyboardKey.arrowRight){if(event is KeyUpEvent&&_rows.isNotEmpty&&widget.submenuIds.contains(_rows[_index].$1))Navigator.pop(context,_rows[_index].$1);return KeyEventResult.handled;}
      if(k==LogicalKeyboardKey.arrowLeft){if(event is KeyUpEvent)Navigator.pop(context);return KeyEventResult.handled;}
      if(k==LogicalKeyboardKey.select||k==LogicalKeyboardKey.enter||k==LogicalKeyboardKey.numpadEnter){
        if(event is KeyDownEvent)_selectDown=true;
        if(event is KeyUpEvent&&_selectDown){_selectDown=false;if(_rows.isNotEmpty)Navigator.pop(context,_rows[_index].$1);}
        return KeyEventResult.handled;
      }
      if(k==LogicalKeyboardKey.goBack||k==LogicalKeyboardKey.escape||k==LogicalKeyboardKey.browserBack){if(event is KeyUpEvent)Navigator.pop(context);return KeyEventResult.handled;}
      if(event is KeyDownEvent||event is KeyRepeatEvent){
        if(k==LogicalKeyboardKey.arrowUp||k==LogicalKeyboardKey.arrowDown){_move(k==LogicalKeyboardKey.arrowUp?-1:1);return KeyEventResult.handled;}
      }
      return KeyEventResult.ignored;
    },child:ConstrainedBox(constraints:BoxConstraints(maxWidth:widget.programmeAlert?790:570,maxHeight:widget.programmeAlert?540:440),child:Padding(padding:const EdgeInsets.all(16),child:Column(mainAxisSize:MainAxisSize.min,crossAxisAlignment:CrossAxisAlignment.stretch,children:[
      if(widget.programmeAlert)...[
        Row(children:[Icon(widget.recordingInfo?Icons.fiber_manual_record:Icons.notifications_active,color:_iptvColors.focus,size:22),SizedBox(width:8),Text(widget.recordingInfo?'Información de la grabación':'Recordatorio de programa',style:TextStyle(color:_iptvColors.focus,fontSize:15,fontWeight:FontWeight.w600))]),
        SizedBox(height:12),
        Row(crossAxisAlignment:CrossAxisAlignment.start,children:[
          if(widget.poster.startsWith('http'))...[
            SizedBox(width:108,height:158,child:ClipRRect(borderRadius:BorderRadius.circular(8),child:Image.network(widget.poster,fit:BoxFit.cover,cacheHeight:360,errorBuilder:(_,__,___)=>Icon(Icons.image_not_supported_outlined,color:Colors.white38)))),
            SizedBox(width:16),
          ],
          Expanded(child:Column(crossAxisAlignment:CrossAxisAlignment.start,mainAxisSize:MainAxisSize.min,children:[
            Text(widget.title,maxLines:2,overflow:TextOverflow.ellipsis,style:TextStyle(color:_iptvColors.text,fontSize:23,fontWeight:FontWeight.bold)),
            SizedBox(height:6),
            Text(widget.subtitle,maxLines:2,overflow:TextOverflow.ellipsis,style:TextStyle(color:_iptvColors.focus,fontSize:14)),
            if(widget.description.isNotEmpty)...[
              SizedBox(height:8),
              EpgColorText(widget.description,maxLines:4,overflow:TextOverflow.ellipsis,style:TextStyle(color:_iptvColors.secondary,fontSize:14,height:1.25)),
            ],
            if(widget.automatic)Padding(padding:EdgeInsets.only(top:6),child:Text('Cambio automático al comenzar',style:TextStyle(color:_iptvColors.focus,fontSize:12))),
          ])),
          SizedBox(width:12),
          SizedBox(width:65,height:44,child:widget.logo.startsWith('http')?Image.network(widget.logo,fit:BoxFit.contain,cacheWidth:180,errorBuilder:(_,__,___)=>Icon(Icons.tv,color:_iptvLegacy(Colors.white54,_iptvColors.secondary))):Icon(Icons.tv,color:_iptvLegacy(Colors.white54,_iptvColors.secondary))),
        ]),
        SizedBox(height:8),Divider(color:Colors.white24),
      ]else...[
        Text(widget.title,maxLines:2,overflow:TextOverflow.ellipsis,style:TextStyle(color:_iptvColors.text,fontSize:20,fontWeight:FontWeight.bold)),
        if(widget.subtitle.isNotEmpty)Text(widget.subtitle,style:TextStyle(color:_iptvColors.secondary,fontSize:13)),
      ],
      SizedBox(height:12),
      Flexible(child:ListView.builder(shrinkWrap:true,controller:_scroll,itemExtent:58,itemCount:_rows.length,itemBuilder:(_,i){
        final row=_rows[i],focused=i==_index,fg=focused? _iptvColors.focusedText :_iptvColors.text;
        return GestureDetector(onTap:()=>Navigator.pop(context,row.$1),child:Container(margin:const EdgeInsets.only(bottom:4),padding:const EdgeInsets.symmetric(horizontal:12),decoration:BoxDecoration(color:focused?_iptvColors.focus:_iptvColors.button,borderRadius:BorderRadius.circular(7)),child:Row(children:[
          Icon(row.$4,color:widget.destructiveIds.contains(row.$1)?Colors.redAccent:fg,size:19),SizedBox(width:10),Expanded(child:Column(mainAxisAlignment:MainAxisAlignment.center,crossAxisAlignment:CrossAxisAlignment.start,children:[Text(row.$2,maxLines:1,overflow:TextOverflow.ellipsis,style:TextStyle(color:fg,fontSize:14)),if(row.$3.isNotEmpty)Text(row.$3,maxLines:1,overflow:TextOverflow.ellipsis,style:TextStyle(color:focused? _iptvLegacy(Colors.black87,_iptvColors.focusedText) :_iptvColors.secondary,fontSize:12))])),if(widget.recordingIds.contains(row.$1))... [Icon(Icons.fiber_manual_record,color:Colors.redAccent,size:15),Text(' REC',style:TextStyle(color:Colors.redAccent,fontSize:12,fontWeight:FontWeight.bold)),const SizedBox(width:8)],if(widget.submenuIds.contains(row.$1))Icon(Icons.chevron_right,color:fg,size:18) else SizedBox(width:18),
        ])));
      })),
      SizedBox(height:6),Text('↑↓ Mover · OK: seleccionar · Atrás: volver',style:TextStyle(color:_iptvColors.secondary,fontSize:12)),
    ])))));
}
class _VisionReminderMinutes extends StatefulWidget{
  const _VisionReminderMinutes({required this.initial});
  final int initial;
  @override State<_VisionReminderMinutes> createState()=>_VisionReminderMinutesState();
}
class _VisionReminderMinutesState extends State<_VisionReminderMinutes>{
  late int _minutes=widget.initial.clamp(0,1440).toInt();
  int _index=0;
  bool _down=false;
  final _focus=FocusNode();
  @override void dispose(){_focus.dispose();super.dispose();}
  @override Widget build(BuildContext context)=>Dialog(backgroundColor:_iptvColors.panel,child:Focus(focusNode:_focus,autofocus:true,onKeyEvent:(_,event){
    final k=event.logicalKey;
    if(k==LogicalKeyboardKey.select||k==LogicalKeyboardKey.enter||k==LogicalKeyboardKey.numpadEnter){
      if(event is KeyDownEvent)_down=true;
      if(event is KeyUpEvent&&_down){_down=false;if(_index==1)Navigator.pop(context,_minutes);else if(_index==2)Navigator.pop(context);else setState(()=>_index=1);}
      return KeyEventResult.handled;
    }
    if(event is KeyDownEvent||event is KeyRepeatEvent){
      if(k==LogicalKeyboardKey.arrowUp||k==LogicalKeyboardKey.arrowDown){setState(()=>_index=(_index+(k==LogicalKeyboardKey.arrowUp?2:1))%3);return KeyEventResult.handled;}
      if(k==LogicalKeyboardKey.arrowLeft||k==LogicalKeyboardKey.arrowRight){if(_index==0)setState(()=>_minutes=(_minutes+(k==LogicalKeyboardKey.arrowLeft?-1:1)).clamp(0,1440).toInt());return KeyEventResult.handled;}
      if(k==LogicalKeyboardKey.goBack||k==LogicalKeyboardKey.escape||k==LogicalKeyboardKey.browserBack){Navigator.pop(context);return KeyEventResult.handled;}
    }
    return KeyEventResult.ignored;
  },child:SizedBox(width:420,child:Padding(padding:const EdgeInsets.all(16),child:Column(mainAxisSize:MainAxisSize.min,crossAxisAlignment:CrossAxisAlignment.stretch,children:[
    Text('Antelación personalizada',style:TextStyle(color:_iptvColors.text,fontSize:20,fontWeight:FontWeight.bold)),SizedBox(height:12),
    for(var i=0;i<3;i++)Container(height:44,margin:const EdgeInsets.only(bottom:4),padding:const EdgeInsets.symmetric(horizontal:12),alignment:Alignment.centerLeft,decoration:BoxDecoration(color:i==_index?_iptvColors.focus:_iptvColors.button,borderRadius:BorderRadius.circular(7)),child:Text(i==0?'‹   $_minutes minutos   ›':i==1?'Guardar':'Cancelar',style:TextStyle(color:i==_index? _iptvColors.focusedText :_iptvColors.text,fontSize:14))),
    Text('←→ Ajustar minutos · ↑↓ Mover · OK: seleccionar',style:TextStyle(color:_iptvColors.secondary,fontSize:12)),
  ])))));
}
