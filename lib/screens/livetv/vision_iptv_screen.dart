import 'dart:async';
import 'dart:convert';
import 'dart:io';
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
import '../settings/vision_smb_settings_screen.dart';
import 'package:crypto/crypto.dart';
import '../video_player/player_output_format.dart';
import 'package:provider/provider.dart';
import 'live_tv_screen.dart';
import '../../widgets/plex_trailer_preview.dart';
import '../video_player/wakelock_controller.dart';

final _visionRecorder = _VisionRecorder();

class _VisionTimeshiftBuffer {
  static const int maxBytes=512*1024*1024;
  static const int reserveBytes=500*1024*1024;
  final String source;
  final Future<bool> Function() canContinue;
  final void Function() changed;
  _VisionTimeshiftBuffer(this.source,{required this.canContinue,required this.changed});
  final HttpClient _client=HttpClient()..connectionTimeout=const Duration(seconds:12);
  HttpServer? _server;
  Directory? _dir;
  StreamIterator<List<int>>? _input;
  Future<void>? _task;
  bool _closed=false,_ending=false;
  bool ended=false;
  String reason='';
  int bytes=0;
  final List<(File,double)> _segments=[];
  double get seconds=>_segments.fold<double>(0,(n,s)=>n+s.$2);
  bool get available=>_segments.isNotEmpty;
  String get url=>'http://127.0.0.1:${_server!.port}/timeshift.m3u8';
  Future<void> start() async {
    final cache=await getTemporaryDirectory();
    if(_closed)throw StateError('Timeshift cerrado');
    final root=Directory('${cache.path}/vision_timeshift');
    await root.create(recursive:true);
    if(_closed)throw StateError('Timeshift cerrado');
    _dir=await root.createTemp('session_');
    if(_closed){await _dir!.delete(recursive:true);throw StateError('Timeshift cerrado');}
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
        final match=RegExp(r'^/segment_(\d+)\.ts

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
  Future<void> manageFile(String name,{required bool recover}) async {final raw=await _native.invokeMethod<String>(recover?'recoverFile':'removeFile',{'name':name});if(raw!=null)_applyNative(raw);}
  Future<void> alarmSettings() async{if(!Platform.isAndroid)return;await _native.invokeMethod<void>('alarmSettings');await _refreshAlarm();}
  int before=0,after=0,maxTotal=2,maxProvider=1;
  bool notifyStart=true;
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
    maxTotal=prefs.getInt('vision_rec_max_total')??2;maxProvider=prefs.getInt('vision_rec_max_provider')??1;
    before=prefs.getInt('vision_rec_before')??0;after=prefs.getInt('vision_rec_after')??0;
    if(Platform.isAndroid){
      final dir=await directory();
      final raw=await _native.invokeMethod<String>('initialize',{'jobs':prefs.getString(_key)??'{}','directory':dir.path,'total':maxTotal,'provider':maxProvider});
      if(raw!=null)_applyNative(raw);
      await _refreshAlarm();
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
    final path=j['path'];if(path is! String)return 0;
    try{return await File(path).length();}catch(_){return 0;}
  }
  Future<void> delete(String key) async {
    final j=jobs[key];if(j==null||active(j))return;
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
    return same.length>=maxProvider?same.take(same.length-maxProvider+1).toList():<String>[];
  }
  Future<void> refreshConnections() async {await initialize();if(Platform.isAndroid)await _nativeSnapshot();}
  Future<void> limits({int? total,int? perProvider}) async{
    final prefs=await SharedPreferences.getInstance();
    if(total!=null){maxTotal=total;await prefs.setInt('vision_rec_max_total',total);}
    if(perProvider!=null){maxProvider=perProvider;await prefs.setInt('vision_rec_max_provider',perProvider);}
    if(Platform.isAndroid)await _native.invokeMethod<void>('limits',{'total':maxTotal,'provider':maxProvider});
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
      if(same.length>=maxProvider){for(final e in same)blocked[e.key]=e;}
    }
    return blocked.values.toList();
  }
  String marker(_Channel c,_Programme p){
    final key=activeId(c,p);
    if(key==null)return '';
    if(writing.contains(key))return 'rec';
    return jobs[key]?['state']=='scheduled'?'scheduled':'';
  }
  Future<void> schedule(_Channel c,_Programme p,String name,{required String displayLogo}) async {
    await initialize();
    if(!supported(c)||!p.stop.isAfter(DateTime.now()))return;
    if(activeId(c,p)!=null||conflicts(c,p).isNotEmpty)return;
    final base=id(c,p),key=jsonEncode([base,DateTime.now().microsecondsSinceEpoch]);
    final start=p.start.subtract(Duration(minutes:before)).millisecondsSinceEpoch;
    final stop=p.stop.add(Duration(minutes:after)).millisecondsSinceEpoch;
    final job=<String,dynamic>{'programmeId':base,'poster':p.poster,'logo':displayLogo,'displayLogo':displayLogo,'coloredTitle':p.title,'subtitle':p.subtitle,'sourceLabel':'Fuente: ${c.sourceName} / ${c.group}','programmeStart':p.start.millisecondsSinceEpoch,'programmeStop':p.stop.millisecondsSinceEpoch,'description':p.displayDescription,'title':epgPlainText(p.title),'name':name,'url':c.url,'start':start,'stop':stop,'state':'scheduled'};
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
        if(now>=(j['start'] as int)&&clients.length<maxTotal&&clients.keys.where((key)=>provider(jobs[key]!['url'] as String)==provider(j['url'] as String)).length<maxProvider){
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
    if(ids.length>1){for(final id in ids){result.putIfAbsent(id,()=>ids.first);}}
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

class _Programme {
  const _Programme(this.rawTitle, this.start, this.stop, this.description, {this.poster = '', this.subtitle = ''});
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

// Import one XML element at a time into a disk-backed index. Never build a
// document tree or retain the whole decompressed XMLTV in the Dart heap.
Future<int> _indexGuide((String, String) input) async {
  final file = File(input.$1);
  final db = sqlite3.open(input.$2);
  try {
    db.execute('CREATE TABLE channels(id TEXT PRIMARY KEY, name TEXT NOT NULL, logo TEXT NOT NULL)');
    db.execute('CREATE TABLE programmes(channel TEXT, start INTEGER, stop INTEGER, title TEXT, description TEXT, poster TEXT, subtitle TEXT)');
    final channel = db.prepare('INSERT OR REPLACE INTO channels VALUES (?, ?, ?)');
    final programme = db.prepare('INSERT INTO programmes VALUES (?, ?, ?, ?, ?, ?, ?)');
    final now = DateTime.now();
    final earliest = now.subtract(const Duration(days: 1));
    final latest = now.add(const Duration(days: 3));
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
              title, desc, node.getElement('icon')?.getAttribute('src') ?? '', subtitle]);
            count++;
          }
        }
      }
      db.execute('COMMIT');
      db.execute('CREATE INDEX programme_channel_start ON programmes(channel, start)');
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
    final query = db.prepare('SELECT start,stop,title,description,poster,$subtitleColumn FROM programmes WHERE channel=? ORDER BY start');
    try {
      for (final id in input.$2.toSet()) {
        if (id.isEmpty) continue;
        result[id] = [for (final p in query.select([id])) _Programme(p['title'] as String,
          DateTime.fromMillisecondsSinceEpoch(p['start'] as int, isUtc: true),
          DateTime.fromMillisecondsSinceEpoch(p['stop'] as int, isUtc: true), p['description'] as String, poster: p['poster'] as String, subtitle: p['subtitle'] as String? ?? '')];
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
    final stmt=db.prepare('SELECT channel,start,stop,title,description,poster,$subtitle FROM programmes WHERE stop>=? ORDER BY start');
    try{
      final cursor=stmt.selectCursor([DateTime.now().millisecondsSinceEpoch]);
      while(cursor.moveNext()){
        final p=cursor.current;
        final title=p['title'] as String;
        final normalized=_normalizeIptvSearch(epgPlainText(title));
        if(!terms.every(normalized.contains))continue;
        result.add((p['channel'] as String,_Programme(title,DateTime.fromMillisecondsSinceEpoch(p['start'] as int,isUtc:true),DateTime.fromMillisecondsSinceEpoch(p['stop'] as int,isUtc:true),p['description'] as String,poster:p['poster'] as String,subtitle:p['subtitle'] as String? ?? '')));
        if(result.length>=1500)break;
      }
    }finally{stmt.dispose();}
    return result;
  }finally{db.dispose();}
}
String _applyIptvNameRules(String name,_Channel c,Map<String,dynamic> custom,{String? skip}){
  final rules=custom['nameRules'] as Map?;
  for(final key in [jsonEncode([c.source,null]),jsonEncode([c.source,c.group])]){
    if(key==skip)continue;
    final r=rules?[key];if(r is! Map)continue;
    final prefix=r['prefix']?.toString()??'',suffix=r['suffix']?.toString()??'',find=r['find']?.toString()??'',replace=r['replace']?.toString()??'';
    final original=name;
    if(prefix.isNotEmpty&&name.startsWith(prefix))name=name.substring(prefix.length).trimLeft();
    if(suffix.isNotEmpty&&name.endsWith(suffix))name=name.substring(0,name.length-suffix.length).trimRight();
    if(find.isNotEmpty)name=name.replaceAll(find,replace);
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
class VisionDiscoverChannel {
  const VisionDiscoverChannel(this._channel, this.name, this.logo, this.programme, this.description, this.schedule, this.poster, this.subtitle, {this.start, this.stop});
  final DateTime? start, stop;
  double get progress { final a=start,z=stop; if(a==null||z==null||!z.isAfter(a))return 0; return (DateTime.now().difference(a).inMilliseconds/z.difference(a).inMilliseconds).clamp(0.0,1.0).toDouble(); }
  final _Channel _channel;
  final String name, logo, programme, description, schedule, poster, subtitle;
  String get id => _channel.favoriteId;
}

final visionDiscoverIptvChanged = ValueNotifier<int>(0);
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
  final lookupIds=<String>{...ids,for(final id in ids)if(principals[id]!=null)principals[id]!}.toList();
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
    var name = (custom['names'] as Map?)?[id] as String? ?? c.name;
    var logo = c.logo;
    _Programme? programme;
    final principal=found[principals[id]]??c;
    if (principal.epgSource.isNotEmpty) {
      final disk = File('${cache.path}/vision_epg_${_sourceId(principal.epgSource)}.sqlite');
      if (await disk.exists()) {
        try {
          final epgId = overrides[principal.favoriteId] as String? ?? principal.tvgId;
          final data = await compute(_readIndexedGuide, (disk.path, [epgId], true));
          if (prefs.getBool('vision_iptv_use_epg_names') == true && (custom['names'] as Map?)?[id] == null) name = data.names[epgId] ?? name;
          final source = (custom['logos'] as Map?)?[id] ?? prefs.getString('vision_iptv_logo_source') ?? 'epg';
          if (source != 'm3u' || logo.isEmpty) logo = data.logos[epgId] ?? logo;
          for (final p in data.programmes[epgId] ?? const <_Programme>[]) {
            if (!now.isBefore(p.start) && now.isBefore(p.stop)) { programme = p; break; }
          }
        } catch (_) {}
      }
    }
    name=_applyIptvNameRules(name,c,custom);
    result.add(VisionDiscoverChannel(c, name, logo, programme?.title ?? 'Sin información EPG', programme?.displayDescription ?? '', programme == null ? '' : '${clock(programme.start)} – ${clock(programme.stop)} · En emisión', programme?.poster ?? '', programme?.subtitle ?? '',start:programme?.start,stop:programme?.stop));
  }
  return result;
}

Future<void> openVisionDiscoverChannel(BuildContext context, VisionDiscoverChannel channel) async {
  await PlexTrailerPreview.stop();
  if (!context.mounted) return;
  await Navigator.of(context).push(MaterialPageRoute<void>(builder: (routeContext) => VisionIptvScreen(
    discoverChannel: channel,
    onExit: () { if (routeContext.mounted) Navigator.of(routeContext).pop(); },
  )));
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
        }
        debugPrint('[VisionDRM] invoking native player');
        await player.open(Media(channel.url), isLive: false, dashManifest: true,
          clearKeyLicense: localLicense, clearKeyLicenseUrl: licenseUrl);
      } else {
        await player.open(Media(channel.url), isLive: forceLiveHls);
      }
      debugPrint('[VisionDRM] open returned');
}

class VisionDiscoverPreview extends StatefulWidget {
  const VisionDiscoverPreview({super.key, required this.channel});
  final VisionDiscoverChannel channel;
  @override
  State<VisionDiscoverPreview> createState() => _VisionDiscoverPreviewState();
}
class _VisionDiscoverPreviewState extends State<VisionDiscoverPreview> {
  static Future<void> _queue = Future<void>.value();
  static Future<void> get settled => _queue;
  final _video = GlobalKey();
  Player? _player;
  StreamSubscription<void>? _frames;
  StreamSubscription<dynamic>? _previewErrors;
  bool _ready = false, _failed = false, _cancelled = false, _recordingBlocked=false, _checkingConnections=false;
  Timer? _delay,_connectionTimer;
  Future<void> _releasePreview() async {
    await _frames?.cancel();await _previewErrors?.cancel();_frames=null;_previewErrors=null;
    final player=_player;_player=null;
    if(mounted&&!_cancelled)setState(()=>_ready=false);
    if(player!=null){try{await player.dispose();}catch(_){}}
  }
  Future<void> _checkConnections() async {
    if(_cancelled||!mounted||_checkingConnections)return;
    _checkingConnections=true;
    try{
      await _visionRecorder.refreshConnections();
      if(_cancelled||!mounted)return;
      final blocked=_visionRecorder.connectionBlockers(widget.channel._channel,reserveSoon:true).isNotEmpty;
      if(blocked==_recordingBlocked)return;
      setState(()=>_recordingBlocked=blocked);
      _queue=_queue.then((_)async{if(_cancelled||!mounted)return;if(_recordingBlocked){await _releasePreview();}else if(_player==null){await _start();}}).catchError((Object _){});
    }catch(_){}finally{_checkingConnections=false;}
  }
  @override
  void initState() {
    super.initState();
    _connectionTimer=Timer.periodic(const Duration(seconds:1),(_)=>unawaited(_checkConnections()));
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
      final c = widget.channel._channel;
      await _visionRecorder.refreshConnections();
      if(_cancelled||!mounted)return;
      if(_visionRecorder.connectionBlockers(c,reserveSoon:true).isNotEmpty){setState(()=>_recordingBlocked=true);return;}
      if(_recordingBlocked)setState(()=>_recordingBlocked=false);
      if(_player!=null)return;
      final player = Player(useExoPlayer: useExo, hardwareDecoding: true);
      _player = player;
      _previewErrors = player.streams.error.listen((_) { if (mounted && !_cancelled) setState(() => _failed = true); });
      _frames = player.streams.playbackRestart.listen((_) {
        if (mounted && !_cancelled) { setState(() { _ready = true; _failed = false; }); _resize(); }
      });
      setState(() {});
      try {
        if (useExo) await player.setProperty('tunneled-playback', 'no');
        await player.setProperty('hwdec', 'mediacodec,mediacodec-copy');
      } catch (_) {}
      if (_cancelled || !mounted) return;
      if(_recordingBlocked||_visionRecorder.connectionBlockers(c,reserveSoon:true).isNotEmpty){setState(()=>_recordingBlocked=true);await _releasePreview();return;}
      await _openVisionIptvMedia(player, c, useExo, prefs.getBool('vision_iptv_force_hls') ?? false);
      if (!_cancelled && mounted) _resize();
    } catch (_) {
      if (mounted && !_cancelled) setState(() => _failed = true);
    }
  }
  void _resize() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || _cancelled || _player == null) return;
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
    _delay?.cancel();_connectionTimer?.cancel();
    _queue = _queue.then((_) async {
      await _frames?.cancel();
      await _previewErrors?.cancel();
      final player = _player;
      _player = null;
      if (player != null) { try { await player.dispose(); } catch (_) {} }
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
        child: Video(player: _player!),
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
  const VisionIptvScreen({super.key, this.settingsOnly = false, this.onExit, this.discoverChannel});
  final VisionDiscoverChannel? discoverChannel;
  final VoidCallback? onExit;
  final bool settingsOnly;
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
    if (widget.discoverChannel != null) _openWhenLoaded = true;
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
    _restoring = false;
    if (widget.settingsOnly) { if (mounted) setState(() => _settingsPrefs = prefs); return; }
    if (!widget.settingsOnly && _openWhenLoaded && !_guideOpen) { _scheduleEntry(); return; }
    if (!widget.settingsOnly) {
      if (_quickStart && _resumeChannel != null && _channels.isEmpty && !_guideOpen) {
        if (_openWhenLoaded) unawaited(_openUnifiedGuide());
      } else if (_loadedPlaylist != _listSignature || _channels.isEmpty) { await _ensureCatalog(); }
      else { unawaited(_loadGuide(cacheOnly:true)); }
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
  void _scheduleEntry() { WidgetsBinding.instance.addPostFrameCallback((_) { if (mounted && _openWhenLoaded && !_guideOpen) unawaited(_openUnifiedGuide()); }); WidgetsBinding.instance.ensureVisualUpdate(); }
  Future<void> _openUnifiedGuide() async {
    if (!mounted || _guideOpen) return;
    if (_restoring) { _openWhenLoaded = true; return; }
    if (_lists.isEmpty) { await _openInitialSettings(); return; }
    if (_channels.isEmpty && !(_quickStart && _resumeChannel != null)) { _openWhenLoaded = true; await _ensureCatalog(); if (!mounted || _guideOpen || !_openWhenLoaded) return; if (_channels.isEmpty) { setState(()=>_openWhenLoaded=false); _entry.requestFocus(); return; } }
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
      await Navigator.of(context).push(MaterialPageRoute<void>(
        builder: (_) => _configuredPlayer(prefs, custom, ordered, index, first, resume: resume)));
    } finally {
      _guideOpen = false;
      if (mounted) unawaited(_restore());
      if (mounted) { if (widget.onExit != null && _lists.any((l) => l['active'] == 'true')) { widget.onExit!(); } else { _entry.requestFocus(); } }
    }
  }

  _IptvPlayer _configuredPlayer(SharedPreferences prefs, Map<String,dynamic> custom, List<_Channel> ordered, int index, int first, {_Channel? resume, bool settingsOnly = false}) =>
      _IptvPlayer(settingsOnly: settingsOnly, fromDiscover:widget.discoverChannel!=null, startFullscreen: !settingsOnly && _quickStart && index >= 0, quickStart: _quickStart, showLoadingIndicator: prefs.getBool('vision_iptv_show_loading_indicator') ?? false, showGuidePreview: prefs.getBool('vision_iptv_guide_preview') ?? true, bannerOpacity: prefs.getInt('vision_iptv_banner_opacity') ?? 93, showBannerPoster: prefs.getBool('vision_iptv_banner_poster') ?? true, showBannerTechnical: prefs.getBool('vision_iptv_banner_technical') ?? false, showRecent: prefs.getBool('vision_iptv_show_recent') ?? true, recentLimit: prefs.getInt('vision_iptv_recent_limit') ?? 30, showAllGroups: prefs.getBool('vision_iptv_show_all_groups') ?? true, onAutomaticRefresh:_automaticRefresh, hasManualRefresh:()=>_hasManualRefresh, queueManualList:_queueManualList, queueManualGuide:_queueManualGuide, epgUpdatedLabel:()=>_epgUpdatedLabel, prepareCatalog: !settingsOnly && resume != null ? () => _prepareResumeCatalog(resume,custom) : null, channel: settingsOnly || ordered.isEmpty ? null : index >= 0 ? ordered[index] : ordered[first < 0 ? 0 : first], channels: ordered,
          guide: _guide, guideSource: _guideNotifier, allChannels: ordered,
          favoriteOrder: () => _favorites.toList(), onFavoriteOrder: _reorderFavorites, onBulkFavorites: _bulkFavorites, onReloadLists: _reloadListsInPlayer,
          listStatuses: _listStatuses, listGroups: _listGroups, isHidden: _hidden, isIndividuallyHidden: _individuallyHidden, listError: () => _error,
          custom: custom, customKey: _customKey, epgLogos: () => _epgLogos, logoSource: prefs.getString('vision_iptv_logo_source') ?? 'epg', useEpgNames: prefs.getBool('vision_iptv_use_epg_names') ?? false, passthrough: _passthrough, afr: _afr,
          onFavorite: _toggleFavorite, isFavorite: (c) => _favorites.contains(c.favoriteId), onFullscreen: _rememberChannel,
          recent: () => List.unmodifiable(_recent), onTuned: (c) async { await _rememberChannel(c); final prefs = await SharedPreferences.getInstance(); if (!_activeChannelSource(prefs, c)) return; _recent = [c.favoriteId, ..._recent.where((id) => id != c.favoriteId)].take(50).toList(); await prefs.setStringList('vision_iptv_recent', _recent); visionDiscoverIptvChanged.value++; },
          onRefreshGuide: _refreshGuideNow, guideStatus: () => _epgStatus, onGuidePage: _requestGuidePage, onProgrammeSearch:_searchProgrammes,
          bannerSeconds: _bannerSeconds, epgNames: (c) => _epgCatalogues[_epgPrincipal(c).epgSource] ?? {}, rawEpgId: _rawEpgId, epgId: _resolvedEpgId,
          onAssociationsChanged: () async {_setAssociationPrincipals(custom);await _requestGuidePage(_requestedGuideChannels);},
          onAssignEpg: (c, id) async { c=_epgPrincipal(c); if (id == null) { _epgOverrides.remove(c.favoriteId); } else { _epgOverrides[c.favoriteId] = id; } final prefs = await SharedPreferences.getInstance(); await prefs.setString('vision_iptv_epg_overrides', jsonEncode(_epgOverrides)); await _reloadIndexedGuide(); },
          useExoPlayer: _useExoPlayer, tunneling: _tunneling, buffer: _buffer, forceHls: _forceHls );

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
  Future<void> _requestGuidePage(List<_Channel> channels) async {
    _requestedGuideChannels = channels.take(32).toList();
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
        for (final entry in bySource.entries) {
          final path = _guidePaths[entry.key];
          if (path == null) continue;
          try {
            final data = await compute(_readIndexedGuide,(path,entry.value.toList(),false));
            for (final p in data.programmes.entries) programmes[_epgKey(entry.key,p.key)] = p.value;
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
        final data = await compute(_readIndexedGuide,(entry.value,<String>[],true));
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
            if (!force && (!automatic || hours == 0 || DateTime.now().difference(updated) < Duration(hours:hours))) continue;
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
        if (changed || (!automatic && _guide.isEmpty)) await _reloadIndexedGuide();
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
      if (!background) { _guide = {}; _guideNotifier.value = {}; _epgCatalogues.clear(); _epgLogos = {}; }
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
    if (widget.settingsOnly) {
      final prefs = _settingsPrefs;
      if (prefs == null) return const Scaffold(body: Center(child: CircularProgressIndicator()));
      return _configuredPlayer(prefs, _readIptvMap(prefs.getString(_customKey)), <_Channel>[], -1, -1, settingsOnly: true);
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
  const _IptvPlayer({this.settingsOnly = false, this.fromDiscover=false, required this.startFullscreen, required this.quickStart, required this.showLoadingIndicator, required this.showGuidePreview, required this.bannerOpacity, required this.showBannerPoster, required this.showBannerTechnical, required this.showRecent, required this.recentLimit, required this.showAllGroups, required this.onAutomaticRefresh, required this.hasManualRefresh, required this.queueManualList, required this.queueManualGuide, required this.epgUpdatedLabel, this.prepareCatalog, required this.favoriteOrder, required this.onFavoriteOrder, required this.onBulkFavorites, required this.onReloadLists, required this.listStatuses, required this.listGroups, required this.isHidden, required this.isIndividuallyHidden, required this.listError, required this.onFullscreen, required this.bannerSeconds, required this.epgNames, required this.rawEpgId, required this.epgId, required this.onAssignEpg, required this.onAssociationsChanged, required this.recent, required this.onTuned, required this.onRefreshGuide, required this.onGuidePage, required this.onProgrammeSearch, required this.guideStatus, required this.channel, required this.channels, required this.guide, required this.guideSource, required this.allChannels, required this.onFavorite, required this.isFavorite, required this.useExoPlayer, required this.tunneling, required this.buffer, required this.forceHls, required this.custom, required this.customKey, required this.epgLogos, required this.logoSource, required this.useEpgNames, required this.passthrough, required this.afr});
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
  bool _idleClosing = false;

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
    try {
      return await showDialog<T>(context: context, barrierColor: barrierColor, builder: (ctx) {
        _consultationRoute = ModalRoute.of(ctx);
        return builder(ctx);
      });
    } finally {
      _consultationRoute = previous;
    }
  }

  void _checkConsultationIdle() {
    if(_editingChannelOrder||_editingGroupOrder||_checkingReminders||_reminderAlertId!=null||_recordingsOpen)return;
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
  static const _bannerChoices = [2, 3, 4, 5, 7, 10, 15, 0];
  int _settingsIndex = 0;
  String? _settingsSection;
  static final _settingsSections = ['section_lists','section_guide','section_reminders','section_recordings','section_appearance','section_playback','section_behavior','section_backup',if(Platform.isAndroid)'section_smb','section_remote_help'];
  static const _settingsSectionLabels = <String,String>{'section_lists':'Listas IPTV','section_guide':'Guía de programación','section_reminders':'Recordatorios','section_recordings':'Grabaciones','section_appearance':'Interfaz y apariencia','section_playback':'Reproducción','section_behavior':'Comportamiento','section_backup':'Copia de seguridad','section_smb':'Almacenamiento en red','section_remote_help':'Guía de uso del mando'};
  void _resetSettingsScroll() { if (_settingsScroll.hasClients) _settingsScroll.jumpTo(0); }
  void _leaveSettingsSection() { final section = _settingsSection; setState(() { _settingsSection = null; _settingsIndex = _settingsSections.indexOf(section ?? '').clamp(0,_settingsSections.length-1).toInt(); }); WidgetsBinding.instance.addPostFrameCallback((_) { if (!mounted || !_settingsOpen || !_settingsScroll.hasClients) return; final p = _settingsScroll.position; _settingsScroll.jumpTo((_settingsIndex*44.0-p.viewportDimension/2+22).clamp(0.0,p.maxScrollExtent).toDouble()); }); }
  String _settingsUrl = '', _settingsEpg = '', _settingsBuffer = 'minimum';
  bool _settingsExo = true, _settingsHls = false, _settingsTunnel = false;
  bool _settingsPassthrough = false, _settingsAfr = false;
  bool _settingsTimeshift=false;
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
  List<_Channel>? _pendingAutoChannels;
  bool get _autoQuiet => mounted && !_editingChannelOrder && !_editingGroupOrder && !_exiting && !_preparingCatalog && !_switching && !_zooming && !_afrSwitching && !_dialogBusy && !_applyingLists && !_settingsOpen && !_menuOpen && !_fastScroll && !_listsDirty && _ready && !_failed && DateTime.now().difference(_lastInteraction)>=const Duration(seconds:8) && (_autoFirstReady == null || DateTime.now().difference(_autoFirstReady!)>=const Duration(seconds:10));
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
      _scrollPreview();
      if (_verticalGuide) _scrollVerticalBoth();
    } catch (_) {
      if (mounted) setState(() { _preparingCatalog = false; _catalogError = 'No se pudo preparar la guía'; _groupFocus = true; });
    }
  }
  String _name(_Channel c)=>_applyIptvNameRules(_baseChannelName(c),c,widget.custom);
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
    final choice = (widget.custom['logos'] as Map?)?[c.favoriteId] as String? ?? _logoSource;
    final epg = widget.epgLogos()[widget.epgId(c)] ?? '';
    return choice == 'm3u' ? (c.logo.isNotEmpty ? c.logo : epg) : (epg.isNotEmpty ? epg : c.logo);
  }
  Future<void> _saveCustom() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(widget.customKey, jsonEncode(widget.custom));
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
  Timer? _leftHold, _backHold;
  bool _leftLong = false, _backLong = false;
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
    if(_editingGroupOrder)_finishGroupOrder();
    if(_editingChannelOrder)_finishChannelOrder();
    setState(() => _exiting = true);
    if (!widget.settingsOnly) await _close();
    if (mounted) Navigator.of(context).pop();
  }
  void _stepProgramme(int delta) {
    final entries = _guide[widget.epgId(widget.channels[_highlightIndex])] ?? const <_Programme>[];
    if (entries.isEmpty) { _programmeIndex = -1; if (delta == 0) _guideAnchor = null; return; }
    final visible = _programmes(_highlightIndex);
    final selected = _programmeIndex >= 0 && _programmeIndex < visible.length ? visible[_programmeIndex] : null;
    final now = DateTime.now();
    if (delta == 0) {
      _guideAnchor = null;
      _programmeIndex = visible.indexWhere((p) => !now.isBefore(p.start) && now.isBefore(p.stop));
      return;
    }
    final anchor = _guideAnchor ?? now;
    var index = selected == null ? entries.indexWhere((p) => p.stop.isAfter(anchor)) : entries.indexOf(selected) + delta;
    if (selected == null && delta < 0) index--;
    if (selected == null && index < 0 && delta < 0) index = entries.length - 1;
    if (index < 0 || index >= entries.length) return;
    final target = entries[index];
    final start = _windowStart;
    if (!target.stop.isAfter(start) || !target.start.isBefore(start.add(const Duration(hours: 2)))) {
      final now = DateTime.now();
      final base = DateTime(now.year, now.month, now.day, now.hour, now.minute < 30 ? 0 : 30);
      _timeShift = (target.start.difference(base).inSeconds / 1800).floor();
    }
    _programmeIndex = _programmes(_highlightIndex).indexOf(target);
    _guideAnchor = !now.isBefore(target.start) && now.isBefore(target.stop) ? null : target.start;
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
          TextButton(style:_iptvDialogButtonStyle,onPressed:()=>Navigator.pop(ctx,'sources'),child:const Text('Gestionar fuentes alternativas')),
          if(_canAddToSourceGroup(c))TextButton(style:_iptvDialogButtonStyle,onPressed:()=>Navigator.pop(ctx,'addSourceGroup'),child:const Text('Añadir a grupo de fuentes alternativas')),
          TextButton(style:_iptvDialogButtonStyle,onPressed:()=>Navigator.pop(ctx),child:const Text('Cancelar')),
        ]));});}finally{_searchContextRoute=null;}
        if(action=='favorite')await widget.onFavorite(c);
        if(action=='sources')await _manageSources(c);
        if(action=='addSourceGroup')await _addToSourceGroup(c);
      },onProgramme:(hit) async {
        final p=hit.programme!;
        await showDialog<void>(context:context,builder:(ctx)=>AlertDialog(title:Text(epgPlainText(p.title)),content:SingleChildScrollView(child:Column(mainAxisSize:MainAxisSize.min,crossAxisAlignment:CrossAxisAlignment.start,children:[Text('${_name(hit.channel)} · ${_dateLabel(p.start)} ${_clock(p.start)} – ${_clock(p.stop)}'),const SizedBox(height:10),if(p.poster.startsWith('http'))Image.network(p.poster,height:100,errorBuilder:(_,__,___)=>const SizedBox.shrink()),Text(epgPlainText(p.displayDescription))])),actions:[TextButton(autofocus:true,style:_iptvDialogButtonStyle,onPressed:()=>Navigator.pop(ctx),child:const Text('Cerrar'))]));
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
    else{_rememberTuneContext();unawaited(_saveTuneContext());}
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
    final prefs = await SharedPreferences.getInstance();
    if (!mounted || (!widget.settingsOnly && !_menuOpen && !(_verticalGuide && _verticalColumn==-2)) || _exiting) return;
    setState(() {
      _reminderMinutes=prefs.getInt('vision_iptv_reminder_minutes')??5;
      _reminderAuto=prefs.getBool('vision_iptv_reminder_auto')??false;
      _reminders..clear()..addAll(_readIptvMap(prefs.getString(_reminderPref)));
      _canBackup = _iptvLists(prefs).isNotEmpty;
      _settingsUrl = prefs.getString('vision_iptv_url') ?? '';
      _settingsEpg = _defaultEpgUrl(prefs);
      _settingsExo = prefs.getBool('vision_iptv_exo') ?? true;
      _useEpgNames = prefs.getBool('vision_iptv_use_epg_names') ?? false;
      _quickStartSetting = prefs.getBool('vision_iptv_quick_start') ?? true;
      _showLoadingIndicator = prefs.getBool('vision_iptv_show_loading_indicator') ?? false;
      _listRefreshEntry = prefs.getBool('vision_iptv_list_refresh_entry') ?? true;
      _epgRefreshEntry = prefs.getBool('vision_iptv_epg_refresh_entry') ?? true;
      _listRefreshHours = _refreshHours(prefs,false); _epgRefreshHours = _refreshHours(prefs,true);
      _settingsHls = prefs.getBool('vision_iptv_force_hls') ?? false;
      _settingsTunnel = prefs.getBool('vision_iptv_tunneling') ?? false;
      _settingsPassthrough = prefs.getBool('vision_iptv_passthrough') ?? false;
      _settingsAfr = prefs.getBool('vision_iptv_afr') ?? false;
      _settingsTimeshift=prefs.getBool('vision_iptv_timeshift')??false;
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
    _playerFocus.requestFocus();
  }

  Future<void> _applyListChanges({bool keepSettings = false}) async {
    if (_applyingLists || _switching) return;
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
      if (next.isEmpty) { _listsDirty = false; _refreshListIds.clear(); await _exitIptv(); return; }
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
      _scrollPreview(); _scrollGroup(); if (_verticalGuide) _scrollVerticalBoth(); _scheduleResize();
    } catch (_) { if (mounted) setState(() => _menuStatus = 'No se pudieron aplicar las listas'); }
    finally { if (mounted) { setState(() => _applyingLists = false); _playerFocus.requestFocus(); } }
  }

  List<String> get _settingKeys {
    switch (_settingsSection) {
      case 'section_lists': return ['lists','refresh_all','list_refresh_entry','list_refresh_hours','show_recent',if(_showRecent)'recent_limit','show_all_groups','back'];
      case 'section_reminders': return ['reminder_minutes','reminder_auto','reminders','back'];
      case 'section_recordings': return ['rec_storage',if(Platform.isAndroid)'rec_files',if(Platform.isAndroid)'rec_diagnostics','rec_before','rec_after','rec_total','rec_provider','rec_notice',if(Platform.isAndroid)'rec_alarm','back'];
      case 'section_guide': return ['guide_preview','epg','epg_refresh_entry','epg_refresh_hours','epg_updated','refresh','back'];
      case 'section_appearance': return ['logos','epg_names','banner','banner_opacity','banner_poster','banner_technical','loading_indicator','back'];
      case 'section_playback': return ['player',if (_settingsExo) ...['format','tunnel','timeshift'] else 'buffer','passthrough','afr','back'];
      case 'section_behavior': return ['quick_start','back'];
      case 'section_backup': return [if(_canBackup)'backup','restore',if(Platform.isAndroid)...[if(_canBackup)'smb_backup','smb_restore'],'back'];
      case 'section_smb': return ['smb_config','smb_test','back'];
      default: return [..._settingsSections,'back'];
    }
  }

  Future<String?> _askListField(String label, String initial, {required bool isUrl, bool secret = false}) async {
    final controller = TextEditingController(text: initial);
    final result = await showDialog<String>(context: context, barrierColor: Colors.black26, builder: (ctx) => AlertDialog(
      backgroundColor: const Color(0xFF242A36), title: Text(label),
      content: SizedBox(width: 420, child: TextField(controller: controller, autofocus: true,
        keyboardType: TextInputType.text, obscureText: secret, autocorrect: !secret, enableSuggestions: !secret, textInputAction: TextInputAction.done,
        onSubmitted: (v) => Navigator.pop(ctx, v))),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancelar')),
        FilledButton(onPressed: () => Navigator.pop(ctx, controller.text), child: const Text('Guardar')),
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
    await showDialog<void>(context:context,barrierDismissible:false,builder:(ctx)=>ValueListenableBuilder<bool>(valueListenable:done,builder:(_,finished,__)=>PopScope(canPop:finished,child:AlertDialog(title:const Text('Actualizar programación'),content:ValueListenableBuilder<String>(valueListenable:status,builder:(_,label,__)=>Column(mainAxisSize:MainAxisSize.min,children:[Text(label),if(!finished)const Padding(padding:EdgeInsets.only(top:16),child:LinearProgressIndicator())])),actions:[TextButton(autofocus:finished,onPressed:finished?()=>Navigator.pop(ctx):null,child:const Text('Cerrar'))]))));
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
          return AlertDialog(backgroundColor: const Color(0xFF1B202A), title: Text(title),
            content: SizedBox(width: 400, child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
              for(final id in ids) Padding(padding:const EdgeInsets.only(bottom:8),child:Text('${ids.length>1?(_sourceLabels[id]??'Lista IPTV')+' · ':''}${states[id]?.label??'Conectando…'}')),
              if (!finished) const Padding(padding: EdgeInsets.only(top: 16), child: LinearProgressIndicator()),
              if(finished) Text(_menuStatus),
            ])),
            actions: [TextButton(autofocus: finished, style: _iptvDialogButtonStyle, onPressed: finished ? () => Navigator.pop(ctx) : null, child: const Text('Cerrar'))]);
        }))));
    await task;
    done.dispose();
  }

  ButtonStyle get _listPanelButton => ButtonStyle(
    alignment: Alignment.centerLeft,
    padding: const WidgetStatePropertyAll(EdgeInsets.symmetric(horizontal:14,vertical:8)),
    shape: WidgetStatePropertyAll(RoundedRectangleBorder(borderRadius:BorderRadius.circular(8))),
    backgroundColor: WidgetStateProperty.resolveWith((states)=>states.contains(WidgetState.focused)?const Color(0xFF90CAF9):const Color(0xFF242A36)),
    foregroundColor: WidgetStateProperty.resolveWith((states)=>states.contains(WidgetState.focused)?const Color(0xFF10151D):Colors.white),
  );

  Widget _listEditorRow(String label,String value,VoidCallback action,{IconData icon=Icons.edit,FocusNode? focusNode,bool autofocus=false,bool opens=true}) =>
    Focus(onKeyEvent:(_,event){if(event.logicalKey!=LogicalKeyboardKey.arrowRight)return KeyEventResult.ignored;if(event is KeyUpEvent&&opens)action();return KeyEventResult.handled;},child:Padding(padding:const EdgeInsets.only(bottom:5),child:TextButton(
      focusNode:focusNode,autofocus:autofocus,style:_listPanelButton,onPressed:action,
      child:Row(children:[Icon(icon,size:18),const SizedBox(width:12),Expanded(child:Text(label,maxLines:1,overflow:TextOverflow.ellipsis)),Flexible(child:Text(value,maxLines:1,overflow:TextOverflow.ellipsis,textAlign:TextAlign.end,style:const TextStyle(fontSize:13))),const SizedBox(width:10),if(opens)const Icon(Icons.chevron_right,size:18) else const SizedBox(width:18)]))));

  Future<void> _manageLists() async {
    final prefs = await SharedPreferences.getInstance();
    if (!mounted) return;
    final lists = _iptvLists(prefs);
    var last = -1;
    while (mounted) {
      final action = await showDialog<int>(context:context,barrierColor:Colors.black26,builder:(ctx)=>Dialog(
        backgroundColor:const Color(0xFF1B202A),shape:RoundedRectangleBorder(borderRadius:BorderRadius.circular(14)),
        child:ConstrainedBox(constraints:const BoxConstraints(maxWidth:620),child:Padding(padding:const EdgeInsets.all(18),child:Column(mainAxisSize:MainAxisSize.min,crossAxisAlignment:CrossAxisAlignment.stretch,children:[
          Row(children:[const Icon(Icons.list_alt,color:Color(0xFF90CAF9)),const SizedBox(width:10),const Expanded(child:Text('Listas IPTV',style:TextStyle(fontSize:21,fontWeight:FontWeight.bold))),Text('${lists.where((l)=>l['active']=='true').length} activas · ${lists.length} listas',style:const TextStyle(fontSize:12,color:Colors.white70))]),
          const SizedBox(height:12),
          _listEditorRow('Añadir nueva lista','',()=>Navigator.pop(ctx,-1),icon:Icons.add,autofocus:last<0||last>=lists.length),
          if(lists.length>1)_listEditorRow('Ordenar listas','',()=>Navigator.pop(ctx,-3),icon:Icons.swap_vert),
          if (lists.any((l)=>l['active']=='true')) _listEditorRow('Actualizar todas las listas','',()=>Navigator.pop(ctx,-2),icon:Icons.refresh,opens:false),
          Flexible(child:ListView.builder(shrinkWrap:true,itemCount:lists.length,itemBuilder:(_,i)=>ValueListenableBuilder<Map<String,_ListStatus>>(valueListenable:widget.listStatuses,builder:(_,states,__){
            final item=lists[i],active=item['active']=='true',status=states[item['id']];
            final updated=status?.updated;
            final info=active?status?.label??'Pendiente de carga':'Inactiva';
            return Padding(padding:const EdgeInsets.only(bottom:6),child:TextButton(autofocus:last==i,style:_listPanelButton,onPressed:()=>Navigator.pop(ctx,i),child:Row(children:[
              Icon(active?Icons.check_circle:Icons.pause_circle_outline,size:23),const SizedBox(width:12),
              Expanded(child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
                Row(children:[Expanded(child:Text(item['name']??'Lista IPTV',maxLines:1,overflow:TextOverflow.ellipsis,style:const TextStyle(fontSize:16,fontWeight:FontWeight.bold))),Text(_isXtream(item)?'Xtream Codes':'M3U',style:const TextStyle(fontSize:12))]),
                const SizedBox(height:3),Text('${active?'Activa · ':''}$info',maxLines:2,overflow:TextOverflow.ellipsis,style:const TextStyle(fontSize:13)),
                if(active&&updated!=null) Text('Actualizada: ${updated.day}/${updated.month}/${updated.year} ${_clock(updated)}',style:const TextStyle(fontSize:11)),
                if(active&&status!=null&&status.vod>0) Text('${status.vod} VOD descartados',style:const TextStyle(fontSize:11)),
              ])),const SizedBox(width:12),const Icon(Icons.chevron_right,size:20)
            ])));
          }))),
          const SizedBox(height:8),Align(alignment:Alignment.centerRight,child:TextButton(style:_iptvDialogButtonStyle,onPressed:()=>Navigator.pop(ctx),child:const Text('Cerrar'))),
        ])))));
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
      Future<void> edit(String k,String label)async{final v=await _askListField(label,value(k),isUrl:false);if(v!=null&&ctx.mounted)update(()=>draft[k]=v);}
      final preview={...widget.custom,'nameRules':{...rules,key:draft}};
      final changed=channels.where((c)=>_name(c)!=_applyIptvNameRules(_baseChannelName(c),c,preview)).take(4).toList();
      return AlertDialog(backgroundColor:const Color(0xFF1B202A),title:Text('Editar nombres · ${group??list?['name']??_sourceLabels[source]??'Lista IPTV'}'),content:SizedBox(width:580,child:SingleChildScrollView(child:Column(mainAxisSize:MainAxisSize.min,crossAxisAlignment:CrossAxisAlignment.stretch,children:[
        _listEditorRow('Eliminar prefijo',value('prefix'),()=>unawaited(edit('prefix','Eliminar prefijo')),autofocus:true),
        _listEditorRow('Eliminar sufijo',value('suffix'),()=>unawaited(edit('suffix','Eliminar sufijo'))),
        _listEditorRow('Buscar texto',value('find'),()=>unawaited(edit('find','Buscar texto'))),
        _listEditorRow('Reemplazar por',value('replace'),()=>unawaited(edit('replace','Reemplazar por'))),
        const SizedBox(height:8),Text(channels.isEmpty?'Vista previa no disponible hasta cargar la lista':'Vista previa · ${channels.length} canales'),
        for(final c in changed)Padding(padding:const EdgeInsets.only(top:4),child:Text('${_name(c)} → ${_applyIptvNameRules(_baseChannelName(c),c,preview)}',maxLines:2,overflow:TextOverflow.ellipsis,style:const TextStyle(color:Color(0xFF90CAF9)))),
        if(channels.isNotEmpty&&changed.isEmpty)const Text('Sin cambios en los nombres actuales',style:TextStyle(color:Colors.white70)),
      ]))),actions:[
        TextButton(style:_iptvDialogButtonStyle,onPressed:()=>Navigator.pop(ctx,'reset'),child:const Text('Restaurar originales')),
        TextButton(style:_iptvDialogButtonStyle,onPressed:()=>Navigator.pop(ctx),child:const Text('Cancelar')),
        TextButton(style:_iptvDialogButtonStyle,onPressed:()=>Navigator.pop(ctx,'save'),child:const Text('Aplicar cambios')),
      ]);
    }));
    if(result==null||!mounted)return;
    if(result=='reset'||draft.values.every((v)=>v.toString().isEmpty)){rules.remove(key);}else{rules[key]=draft;}
    setState(()=>widget.custom['nameRules']=rules);await _saveCustom();visionDiscoverIptvChanged.value++;
  }

  Future<Map<String,dynamic>?> _fetchListAccount(Map<String,String> list) async{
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
  Future<void> _showListAccount(Map<String,String> list) async{
    Future<Map<String,dynamic>?> task=_fetchListAccount(list);
    await showDialog<void>(context:context,builder:(ctx)=>StatefulBuilder(builder:(ctx,update)=>AlertDialog(
      backgroundColor:const Color(0xFF1B202A),title:Text('Información · ${list['name']??'Lista IPTV'}'),
      content:SizedBox(width:460,child:FutureBuilder<Map<String,dynamic>?>(future:task,builder:(_,snap){
        if(snap.connectionState!=ConnectionState.done)return const Center(heightFactor:2,child:CircularProgressIndicator());
        if(snap.hasError)return const Text('No se pudo consultar la información del servidor.');
        final m=snap.data;if(m==null)return const Text('Esta lista no proporciona información de cuenta Xtream compatible.');
        DateTime? date(String k){final n=int.tryParse(m[k]?.toString()??'');return n==null||n<=0?null:DateTime.fromMillisecondsSinceEpoch(n*1000);}
        String fmt(DateTime? d)=>d==null?'No informado':'${d.day}/${d.month}/${d.year}';
        String value(String k)=>m[k]?.toString()??'No informado';
        final expiry=date('exp_date'),remaining=expiry?.difference(DateTime.now()).inDays,max=int.tryParse(value('max_connections')),active=int.tryParse(value('active_cons'));
        Widget row(String label,String v,{Color? color})=>Padding(padding:const EdgeInsets.symmetric(vertical:5),child:Row(children:[Expanded(child:Text(label)),Text(v,style:TextStyle(color:color,fontWeight:FontWeight.w600))]));
        return Column(mainAxisSize:MainAxisSize.min,children:[
          row('Estado',value('status')),row('Fecha de creación',fmt(date('created_at'))),row('Caducidad',fmt(expiry),color:remaining==null?null:remaining<7?Colors.redAccent:remaining<30?Colors.amber:null),
          row('Días restantes',remaining==null?'No informado':remaining<0?'Caducada':'$remaining'),
          const Divider(),row('Conexiones máximas',value('max_connections')),row('Conexiones activas',value('active_cons')),row('Conexiones disponibles',max==null||active==null||max<=0?'No informado':'${(max-active).clamp(0,max)}'),row('Tipo de cuenta',value('is_trial')=='1'?'Prueba':value('is_trial')=='0'?'Suscripción':'No informado'),
        ]);
      })),actions:[TextButton(autofocus:true,style:_iptvDialogButtonStyle,onPressed:()=>update(()=>task=_fetchListAccount(list)),child:const Text('Actualizar información')),TextButton(style:_iptvDialogButtonStyle,onPressed:()=>Navigator.pop(ctx),child:const Text('Cerrar'))],
    )));
  }

  Future<void> _editListPanel(SharedPreferences prefs,List<Map<String,String>> lists,int index) async {
    final fresh=index<0;
    final original=fresh?<String,String>{}:Map<String,String>.of(lists[index]);
    final draft=<String,String>{'type':'m3u','active':'true','excludeVod':'true',...original};
    final nodes=<String,FocusNode>{};
    FocusNode node(String key)=>nodes.putIfAbsent(key,()=>FocusNode());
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
    final result=await showDialog<String>(context:context,barrierDismissible:false,builder:(ctx)=>StatefulBuilder(builder:(ctx,update){
      Future<void> edit(String key,String label,{bool url=false,bool secret=false}) async {
        if(busy)return;busy=true;
        final value=await _askListField(label,draft[key]??'',isUrl:url,secret:secret);
        busy=false;if(!ctx.mounted)return;
        if(value!=null)update((){draft[key]=key=='password'?value:value.trim();error='';});
        node(key).requestFocus();
      }
      Widget field(String key,String label,String value,VoidCallback action,{IconData icon=Icons.edit,bool autofocus=false})=>_listEditorRow(label,value,action,icon:icon,focusNode:node(key),autofocus:autofocus,opens:!const {'type','active','interval','excludeVod','refresh','delete'}.contains(key));
      return Dialog(backgroundColor:const Color(0xFF1B202A),shape:RoundedRectangleBorder(borderRadius:BorderRadius.circular(14)),child:ConstrainedBox(constraints:const BoxConstraints(maxWidth:620),child:Padding(padding:const EdgeInsets.all(18),child:Column(mainAxisSize:MainAxisSize.min,crossAxisAlignment:CrossAxisAlignment.stretch,children:[
        Text(fresh?'Nueva lista IPTV':'Editar lista IPTV',style:const TextStyle(fontSize:21,fontWeight:FontWeight.bold)),
        if(!fresh) Padding(padding:const EdgeInsets.only(top:4),child:Text(_isXtream(draft)?'Xtream Codes':'M3U',style:const TextStyle(color:Color(0xFF90CAF9),fontSize:13))),
        const SizedBox(height:12),
        Flexible(child:SingleChildScrollView(child:Column(crossAxisAlignment:CrossAxisAlignment.stretch,children:[
          field('name','Nombre',(draft['name']??'').isEmpty?'Sin configurar':draft['name']!,()=>unawaited(edit('name','Nombre de la lista')),autofocus:true),
          if(fresh)field('type','Tipo',_isXtream(draft)?'Xtream Codes':'M3U',()=>update((){draft['type']=_isXtream(draft)?'m3u':'xc';if(_isXtream(draft))draft['excludeVod']='true';error='';}),icon:Icons.swap_horiz),
          field('url',_isXtream(draft)?'URL servidor':'URL M3U',configured('url'),()=>unawaited(edit('url',_isXtream(draft)?'URL del servidor Xtream':'URL M3U',url:true))),
          if(_isXtream(draft))...[
            field('user','Usuario',configured('user'),()=>unawaited(edit('user','Usuario',secret:true))),
            field('password','Contraseña',configured('password'),()=>unawaited(edit('password','Contraseña',secret:true))),
          ],
          field('epg','URL EPG',(draft['epg']??'').isEmpty?'Automática / predeterminada':'Configurada',()=>unawaited(edit('epg','URL EPG (vacía = predeterminada)',url:true))),
          field('active','Estado',draft['active']=='true'?'Activa':'Inactiva',()=>update(()=>draft['active']=draft['active']=='true'?'false':'true'),icon:Icons.power_settings_new),
          field('interval','Intervalo de actualización',draft['refreshHours']==null?'Predeterminado · ${_refreshLabel(_refreshHours(prefs,false))}':_refreshLabel(_listInterval(prefs,draft)),()=>update((){
            final values = <int>[-1,..._listRefreshChoices];
            final current = int.tryParse(draft['refreshHours']??'')??-1;
            final next = values[(values.indexOf(current)+1)%values.length];
            if(next<0){draft.remove('refreshHours');}else{draft['refreshHours']='$next';}
          }),icon:Icons.timer),
          if(!_isXtream(draft))field('excludeVod','Excluir VOD',_excludeVod(draft)?'Sí':'No',()=>update(()=>draft['excludeVod']=_excludeVod(draft)?'false':'true'),icon:Icons.video_library),
          if(!fresh)...[
            field('names','Editar nombres de canales','Prefijos y sufijos',()async{if(busy)return;busy=true;await _editNames(original['id']!,null,list:original);busy=false;if(ctx.mounted)node('names').requestFocus();},icon:Icons.edit),
            field('account','Información de la lista','Caducidad y conexiones',()async{if(busy)return;busy=true;await _showListAccount(original);busy=false;if(ctx.mounted)node('account').requestFocus();},icon:Icons.info_outline),
            field('groups','Gestionar grupos','${_hiddenGroups(draft).length} ocultos',()async{
              if(busy)return;busy=true;
              final hidden=await _manageListGroups(draft,widget.listGroups(original));
              busy=false;if(!ctx.mounted)return;
              if(hidden!=null){final encoded=jsonEncode(hidden.toList()); original['hiddenGroups']=encoded; lists[index]=Map<String,String>.of(original); await _saveLists(prefs,lists); if(ctx.mounted)update(()=>draft['hiddenGroups']=encoded);}
              if(ctx.mounted)node('groups').requestFocus();
            },icon:Icons.folder_open),
            field('groupOrder','Ordenar grupos','',()async{
              if(busy)return;busy=true;
              await _orderGroups(original['id']!,widget.listGroups(original));
              busy=false;if(ctx.mounted)node('groupOrder').requestFocus();
            },icon:Icons.swap_vert),
            field('hiddenChannels','Canales ocultos','${_hiddenChannels(draft).length}',()async{
              if(busy)return;busy=true;
              final hidden=await _manageHiddenChannels(draft);
              busy=false;if(!ctx.mounted)return;
              if(hidden!=null){final encoded=jsonEncode(hidden.toList()); original['hiddenChannels']=encoded; lists[index]=Map<String,String>.of(original); await _saveLists(prefs,lists); if(ctx.mounted)update(()=>draft['hiddenChannels']=encoded);}
              if(ctx.mounted)node('hiddenChannels').requestFocus();
            },icon:Icons.visibility_off),
            if(original['active']=='true')field('refresh','Actualizar lista','Ahora',()async{
              if(busy)return;busy=true;await _refreshListNow(original);busy=false;if(ctx.mounted)node('refresh').requestFocus();
            },icon:Icons.refresh),
            field('delete','Eliminar lista','',()async{
              final yes=await showDialog<bool>(context:ctx,builder:(confirm)=>AlertDialog(title:const Text('Eliminar lista IPTV'),content:Text('¿Eliminar ${original['name']??'esta lista'}?'),actions:[
                TextButton(autofocus:true,style:_iptvDialogButtonStyle,onPressed:()=>Navigator.pop(confirm,false),child:const Text('Cancelar')),
                TextButton(style:_iptvDialogButtonStyle,onPressed:()=>Navigator.pop(confirm,true),child:const Text('Eliminar')),
              ]));
              if(ctx.mounted&&yes==true)Navigator.pop(ctx,'delete');
              else if(ctx.mounted)node('delete').requestFocus();
            },icon:Icons.delete_outline),
          ],
        ]))),
        if(error.isNotEmpty) Padding(padding:const EdgeInsets.only(top:5),child:Text(error,style:const TextStyle(color:Color(0xFF90CAF9),fontSize:12))),
        const SizedBox(height:8),
        Row(mainAxisAlignment:MainAxisAlignment.end,children:[
          TextButton(style:_iptvDialogButtonStyle,onPressed:()=>Navigator.pop(ctx),child:const Text('Cancelar')),
          const SizedBox(width:8),
          TextButton(style:_iptvDialogButtonStyle,onPressed:(){final problem=validate();if(problem!=null){update(()=>error=problem);return;}Navigator.pop(ctx,'save');},child:Text(fresh?'Guardar lista':'Guardar cambios')),
        ]),
      ]))));
    }));
    unawaited(Future<void>.delayed(const Duration(milliseconds:350),(){for(final n in nodes.values)n.dispose();}));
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
      backgroundColor:const Color(0xFF1B202A),title:const Text('Recuperar canales ocultos'),
      content:SizedBox(width:480,height:300,child:Column(children:[
        TextButton(autofocus:true,style:_iptvDialogButtonStyle,onPressed:()=>update(()=>hidden.clear()),child:const Text('Mostrar todos')),
        Expanded(child:ListView.builder(itemCount:ids.length,itemBuilder:(_,i)=>TextButton.icon(style:_iptvDialogButtonStyle,
          icon:Icon(hidden.contains(ids[i])?Icons.visibility_off:Icons.visibility),label:Text(label(ids[i]),maxLines:2,overflow:TextOverflow.ellipsis),
          onPressed:()=>update((){if(!hidden.remove(ids[i]))hidden.add(ids[i]);})))),
      ])),
      actions:[TextButton(style:_iptvDialogButtonStyle,onPressed:()=>Navigator.pop(ctx),child:const Text('Cancelar')),
        TextButton(style:_iptvDialogButtonStyle,onPressed:()=>Navigator.pop(ctx,hidden),child:const Text('Guardar'))],
    )));
  }

  Future<Set<String>?> _manageListGroups(Map<String,String> item, List<String> groups) async {
    if (groups.isEmpty) {
      await showDialog<void>(context: context, builder: (ctx) => AlertDialog(
        title: const Text('Grupos de IPTV'), content: const Text('La lista todavía no tiene grupos cargados. Actívala y sal de ajustes para descargarla.'),
        actions: [TextButton(autofocus: true, style: _iptvDialogButtonStyle, onPressed: () => Navigator.pop(ctx), child: const Text('Aceptar'))]));
      return null;
    }
    final hidden = _hiddenGroups(item);
    return showDialog<Set<String>>(context: context, builder: (ctx) => StatefulBuilder(builder: (ctx, update) => AlertDialog(
      backgroundColor: const Color(0xFF1B202A),
      title: Text('Gestionar grupos · ${item['name']}'),
      content: SizedBox(width: 460, height: 320, child: Column(children: [
        Text('${groups.where((g) => !hidden.contains(g)).length} de ${groups.length} grupos visibles'),
        Row(children: [
          Expanded(child: TextButton(autofocus: true, style: _iptvDialogButtonStyle, onPressed: () => update(() => hidden.clear()), child: const Text('Mostrar todos'))),
          Expanded(child: TextButton(style: _iptvDialogButtonStyle, onPressed: () => update(() => hidden.addAll(groups)), child: const Text('Ocultar todos'))),
        ]),
        Expanded(child: ListView(children: [for (final group in groups) TextButton.icon(style: _iptvDialogButtonStyle, icon: Icon(hidden.contains(group) ? Icons.check_box_outline_blank : Icons.check_box),
            label: Text(group, maxLines: 1, overflow: TextOverflow.ellipsis),
            onPressed: () => update(() { if (!hidden.remove(group)) hidden.add(group); }))])),
      ])),
      actions: [
        TextButton(style: _iptvDialogButtonStyle, onPressed: () => Navigator.pop(ctx), child: const Text('Cancelar')),
        TextButton(style: _iptvDialogButtonStyle, onPressed: () => Navigator.pop(ctx, hidden), child: const Text('Guardar')),
      ],
    )));
  }

  Future<void> _saveLists(SharedPreferences prefs, List<Map<String,String>> lists) async {
    final active = lists.where((l) => l['active'] == 'true').toList();
    final m3u = active.where((l) => !_isXtream(l)).toList();
    // Clear the legacy URL first so the removed last list cannot be resurrected.
    await prefs.setString('vision_iptv_url', m3u.isEmpty ? '' : m3u.first['url'] ?? '');
    await prefs.setString('vision_iptv_lists', jsonEncode(lists));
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
      backgroundColor: const Color(0xFF242A36),
      title: Text(epg ? 'EPG predeterminada (XMLTV)' : 'Lista IPTV M3U'),
      content: TextField(controller: controller, autofocus: true, keyboardType: TextInputType.url,
        decoration: InputDecoration(hintText: epg ? 'Vacío: detección automática' : 'URL de la lista'),
        onSubmitted: (v) => Navigator.pop(ctx, v)),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancelar')),
        FilledButton(onPressed: () => Navigator.pop(ctx, controller.text), child: const Text('Guardar')),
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

  bool _settingOpens(String key) => _settingsSections.contains(key) || const {'rec_storage','rec_files','rec_diagnostics','rec_total','rec_provider','rec_before','rec_after','rec_manage','reminder_minutes','reminders','lists','m3u','epg','smb_config'}.contains(key);
  Future<void> _activateSetting() async {
    final key = _settingKeys[_settingsIndex];
    if(key=='section_recordings'){await _visionRecorder.initialize();if(!mounted)return;}
    if(key=='rec_storage'){final dir=await _visionRecorder.directory();if(mounted)await _consultationDialog<int>(builder:(_)=>_VisionReminderMenu(title:'Almacenamiento local',subtitle:dir.path,rows:const [(0,'Volver','',Icons.arrow_back)]));return;}
    if(key=='timeshift'){final prefs=await SharedPreferences.getInstance();if(!mounted)return;setState(()=>_settingsTimeshift=!_settingsTimeshift);await prefs.setBool('vision_iptv_timeshift',_settingsTimeshift);return;}
    if(key=='rec_files'){await _manageRecordingStorage();return;}
    if(key=='rec_diagnostics'){await _showRecordingDiagnostics();return;}
    if(key=='rec_alarm'){try{await _visionRecorder.alarmSettings();}catch(_){if(mounted)await _consultationDialog<int>(builder:(_)=>_VisionReminderMenu(title:'Alarmas exactas',subtitle:'El sistema no ofrece este ajuste',rows:const [(0,'Volver','',Icons.arrow_back)]));}return;}
    if(key=='rec_notice'){await _visionRecorder.toggleNotice();if(mounted)setState((){});return;}
    if(key=='rec_total'||key=='rec_provider'){
      final total=key=='rec_total';
      final limit=await _consultationDialog<int>(builder:(_)=>_VisionReminderMenu(title:total?'Grabaciones simultáneas':'Grabaciones por servidor',rows:[for(final n in [1,2,3,4])(n,'$n',n==(total?_visionRecorder.maxTotal:_visionRecorder.maxProvider)?'Actual':'',Icons.fiber_manual_record),(-1,'Volver','',Icons.arrow_back)]));
      if(limit!=null&&limit>0){await _visionRecorder.limits(total:total?limit:null,perProvider:total?null:limit);if(mounted)setState((){});}
      return;
    }
    if(key=='rec_before'||key=='rec_after'){await _chooseRecMargin(key=='rec_before');return;}
    if(key=='rec_manage'){await _manageRecordings();return;}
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
      case 'logos': await prefs.setString('vision_iptv_logo_source', _logoSource); break;
      case 'epg_names': await prefs.setBool('vision_iptv_use_epg_names', _useEpgNames); break;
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
          final yes=await showDialog<bool>(context:context,builder:(ctx)=>AlertDialog(title:const Text('Sobrescribir copia en red'),content:Text(filename),actions:[TextButton(autofocus:true,onPressed:()=>Navigator.pop(ctx,false),child:const Text('Cancelar')),TextButton(onPressed:()=>Navigator.pop(ctx,true),child:const Text('Guardar'))]));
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
      final chosen=await showDialog<String>(context:context,builder:(ctx)=>AlertDialog(title:const Text('Restaurar copia desde red'),content:SizedBox(width:480,height:300,child:ListView.builder(itemCount:files.length,itemBuilder:(_,i)=>TextButton(autofocus:i==0,style:_iptvDialogButtonStyle,onPressed:()=>Navigator.pop(ctx,files[i]),child:Text(files[i])))),actions:[TextButton(onPressed:()=>Navigator.pop(ctx),child:const Text('Cancelar'))]));
      if(chosen==null||!mounted)return;
      final bytes=await VisionSmb.read(chosen);
      final decoded=jsonDecode(utf8.decode(bytes));
      if(decoded is! Map||decoded['version']!=1||decoded['settings'] is! Map)throw const FormatException('Copia no válida');
      final values=Map<String,dynamic>.from(decoded['settings'] as Map)..remove('vision_iptv_backup_path');
      if(values.isEmpty||values.entries.any((e)=>!e.key.startsWith('vision_iptv_')||!(e.value is String||e.value is bool||e.value is int||e.value is List&&(e.value as List).every((v)=>v is String))))throw const FormatException('Ajustes no válidos');
      if(!mounted)return;
      final yes=await showDialog<bool>(context:context,builder:(ctx)=>AlertDialog(title:const Text('Restaurar configuración IPTV'),content:Text('Se sustituirán los ajustes actuales por $chosen.'),actions:[TextButton(autofocus:true,onPressed:()=>Navigator.pop(ctx,false),child:const Text('Cancelar')),TextButton(onPressed:()=>Navigator.pop(ctx,true),child:const Text('Restaurar'))]));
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
            backgroundColor: const Color(0xFF1B202A), title: const Text('Sobrescribir copia de seguridad'),
            content: Text(backup.path), actions: [
              TextButton(autofocus: true, style: _iptvDialogButtonStyle, onPressed: () => Navigator.pop(ctx,false), child: const Text('Cancelar')),
              TextButton(style: _iptvDialogButtonStyle, onPressed: () => Navigator.pop(ctx,true), child: const Text('Guardar'))]));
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
        backgroundColor: const Color(0xFF1B202A), title: const Text('Restaurar configuración IPTV'),
        content: const Text('Se sustituirán las listas, favoritos y ajustes actuales.'),
        actions: [TextButton(style: _iptvDialogButtonStyle, autofocus: true, onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancelar')),
          TextButton(style: _iptvDialogButtonStyle, onPressed: () => Navigator.pop(ctx, true), child: const Text('Restaurar'))]));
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
      child: Scaffold(backgroundColor: const Color(0xFF10151D), body: SafeArea(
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
          child: Padding(padding: const EdgeInsets.all(20), child: _settingsOpen ? _iptvSettingsPanel() : const Center(child: CircularProgressIndicator()))))),
      )),
    );
  }

  Widget _iptvSettingsPanel() {
    final labels = <String, String>{..._settingsSectionLabels,'timeshift':'Timeshift', 'rec_storage':'Carpeta de grabaciones','rec_before':'Margen antes','rec_after':'Margen después','rec_manage':'Gestionar grabaciones','rec_total':'Máximo de grabaciones simultáneas','rec_provider':'Máximo por servidor','rec_notice':'Avisar al iniciar grabación','rec_alarm':'Permiso de alarmas exactas','rec_files':'Gestionar almacenamiento','rec_diagnostics':'Diagnóstico de grabaciones','reminders':'Gestionar recordatorios','reminder_minutes':'Antelación del aviso','reminder_auto':'Cambio automático de canal', 'guide_preview':'Mostrar vista previa', 'banner_opacity':'Transparencia del panel de información', 'banner_poster':'Mostrar póster en panel de información', 'banner_technical':'Mostrar propiedades de vídeo y audio', 'show_recent':'Mostrar canales recientes', 'recent_limit':'Número de canales recientes', 'show_all_groups':'Mostrar Todos los canales', 'loading_indicator':'Mostrar indicador de carga', 'list_refresh_entry':'Actualizar al iniciar TV en vivo','epg_refresh_entry':'Actualizar al iniciar TV en vivo','list_refresh_hours':'Intervalo predeterminado', 'refresh_all':'Actualizar todas las listas','epg_refresh_hours':'Intervalo de actualización','epg_updated':'Última actualización EPG', 'm3u': 'Lista M3U activa', 'epg': 'EPG predeterminada', 'lists': 'Listas IPTV', 'quick_start': 'Inicio rápido en último canal', 'banner': 'Duración barra de información', 'player': 'Reproductor IPTV', 'format': 'Formato', 'tunnel': 'Tunneling', 'buffer': 'Búfer MPV', 'passthrough': 'Audio passthrough', 'afr': 'AFR', 'logos': 'Origen de logotipos', 'epg_names': 'Renombrar canales según EPG', 'backup': 'Guardar copia local', 'restore': 'Restaurar copia local','smb_config':'Configurar servidor SMB','smb_test':'Comprobar conexión SMB','smb_backup':'Guardar copia en red','smb_restore':'Restaurar copia desde red', 'refresh': 'Actualizar programación', 'back': 'Volver al menú'};
    final values = <String, String>{'timeshift':_settingsTimeshift?'Sí':'No','rec_files':'','rec_diagnostics':'','section_recordings':'REC MPEG-TS','rec_storage':'Local','rec_before':'${_visionRecorder.before} min','rec_after':'${_visionRecorder.after} min','rec_manage':'${_visionRecorder.jobs.length}','rec_total':'${_visionRecorder.maxTotal}','rec_provider':'${_visionRecorder.maxProvider}','rec_notice':_visionRecorder.notifyStart?'Sí':'No','rec_alarm':_visionRecorder.exactAlarm?'Disponible':'Conceder permiso','section_reminders':'Avisos y cambio de canal','reminder_minutes':_reminderMinutes==0?'Al comenzar':'$_reminderMinutes min','reminder_auto':_reminderAuto?'Sí':'No','reminders':'${_reminders.length}','section_lists':'Listas y grupos', 'section_guide':'EPG y actualización', 'section_appearance':'Aspecto e información', 'section_playback':'Motor y opciones de vídeo/audio', 'section_behavior':'Arranque', 'section_backup':'Guardar y restaurar','section_smb':'SMB2 / SMB3','smb_config':'','smb_test':'','smb_backup':'','smb_restore':'', 'section_remote_help':'Tutorial', 'guide_preview':_showGuidePreview?'Sí':'No', 'banner_opacity':'${100-_bannerOpacity}%', 'banner_poster':_showBannerPoster?'Sí':'No', 'banner_technical':_showBannerTechnical?'Sí':'No', 'show_recent':_showRecent?'Sí':'No', 'recent_limit':'$_recentLimit', 'show_all_groups':_showAllGroups?'Sí':'No', 'loading_indicator':_showLoadingIndicator ? 'Sí' : 'No', 'list_refresh_entry':_listRefreshEntry?'Sí':'No','epg_refresh_entry':_epgRefreshEntry?'Sí':'No','list_refresh_hours':_refreshLabel(_listRefreshHours), 'refresh_all':'','epg_refresh_hours':_refreshLabel(_epgRefreshHours),'epg_updated':widget.epgUpdatedLabel(), 'm3u': _settingsUrl.isEmpty ? 'Sin configurar' : 'Configurada', 'epg': _settingsEpg.isEmpty ? 'Automática desde M3U' : 'Manual', 'lists': 'Gestionar', 'quick_start': _quickStartSetting ? 'Sí' : 'No', 'banner': _bannerSeconds == 0 ? 'Permanente' : '${_bannerSeconds} s', 'player': _settingsExo ? 'ExoPlayer' : 'MPV', 'format': _settingsHls ? 'HLS' : 'Auto', 'tunnel': _settingsTunnel ? 'Sí' : 'No', 'buffer': _settingsBuffer == 'minimum' ? 'Mínimo (0)' : _settingsBuffer == 'small' ? 'Pequeño' : 'Normal', 'passthrough': _settingsPassthrough ? 'Sí' : 'No', 'afr': _settingsAfr ? 'Sí' : 'No', 'logos': _logoSource == 'epg' ? 'EPG' : 'M3U', 'epg_names': _useEpgNames ? 'Sí' : 'No', 'backup': '', 'restore': '', 'refresh': widget.guideStatus(), 'back': ''};
    final icons = <String, IconData>{'timeshift':Icons.pause_circle_outline,'section_recordings':Icons.fiber_manual_record,'rec_storage':Icons.folder,'rec_before':Icons.timer,'rec_after':Icons.timer,'rec_manage':Icons.video_library,'rec_total':Icons.fiber_manual_record,'rec_provider':Icons.dns,'rec_notice':Icons.notifications,'rec_alarm':Icons.schedule,'rec_files':Icons.storage,'rec_diagnostics':Icons.description,'section_reminders':Icons.notifications,'reminder_minutes':Icons.timer,'reminder_auto':Icons.swap_horiz,'reminders':Icons.notifications,'section_lists':Icons.list, 'section_guide':Icons.calendar_today, 'section_appearance':Icons.monitor, 'section_playback':Icons.play_circle_outline, 'section_behavior':Icons.flash_on, 'section_backup':Icons.save,'section_smb':Icons.folder_shared,'smb_config':Icons.settings,'smb_test':Icons.network_check,'smb_backup':Icons.cloud_upload,'smb_restore':Icons.cloud_download, 'section_remote_help':Icons.help_outline, 'guide_preview':Icons.tv, 'banner_opacity':Icons.opacity, 'banner_poster':Icons.image, 'banner_technical':Icons.info_outline, 'show_recent':Icons.history, 'recent_limit':Icons.format_list_numbered, 'show_all_groups':Icons.list, 'loading_indicator':Icons.hourglass_empty, 'list_refresh_entry':Icons.flash_on,'epg_refresh_entry':Icons.flash_on,'list_refresh_hours':Icons.timer, 'refresh_all':Icons.refresh,'epg_refresh_hours':Icons.timer,'epg_updated':Icons.calendar_today, 'm3u': Icons.list, 'epg': Icons.calendar_today, 'lists': Icons.playlist_add, 'quick_start': Icons.flash_on, 'banner': Icons.timer, 'player': Icons.play_circle_outline, 'format': Icons.video_settings, 'tunnel': Icons.settings_ethernet, 'buffer': Icons.memory, 'passthrough': Icons.volume_up, 'afr': Icons.monitor, 'logos': Icons.image, 'epg_names': Icons.edit, 'backup': Icons.save, 'restore': Icons.folder_open, 'refresh': Icons.refresh, 'back': Icons.arrow_back};
    final keys = _settingKeys;
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(color: const Color(0xFF1B202A), borderRadius: BorderRadius.circular(10)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(_settingsSection == null ? 'Ajustes IPTV' : 'Ajustes IPTV · ${_settingsSectionLabels[_settingsSection]}', style: const TextStyle(color: Colors.white, fontSize: 20, fontWeight: FontWeight.bold)),
        const SizedBox(height: 8),
        Expanded(child: ListView.builder(controller: _settingsScroll, itemExtent: 44, itemCount: keys.length, itemBuilder: (_, i) {
          final key = keys[i], focused = i == _settingsIndex;
          final fg = focused ? Colors.black : Colors.white;
          return Container(margin: const EdgeInsets.only(bottom: 4), padding: const EdgeInsets.symmetric(horizontal: 12),
            decoration: BoxDecoration(color: focused ? const Color(0xFF90CAF9) : const Color(0xFF242A36), borderRadius: BorderRadius.circular(7)),
            child: Row(children: [
              Icon(icons[key], size: 19, color: fg),
              const SizedBox(width: 10),
              Expanded(child: Text(key == 'back' ? (_settingsSection != null ? 'Volver a ajustes IPTV' : widget.settingsOnly ? 'Salir de ajustes' : labels[key]!) : labels[key]!, maxLines:1,overflow:TextOverflow.ellipsis, style: TextStyle(color: fg, fontSize: 14))),
              Text(values[key] ?? '', style: TextStyle(color: focused ? Colors.black87 : Colors.white70, fontSize: 13)),
              const SizedBox(width: 8),
              if(_settingOpens(key)) Icon(Icons.chevron_right, color: fg, size: 18) else const SizedBox(width:18),
            ]));
        })),
        const SizedBox(height: 4),
        Text(_applyingLists ? 'Aplicando listas…' : _listsDirty ? 'Los cambios de listas se aplican al salir de ajustes' : (_settingsSection == null ? 'OK: abrir sección · Atrás: volver al menú' : 'OK: cambiar · Atrás: volver a ajustes'), maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(color: Colors.white70, fontSize: 12)),
        if (_menuStatus.isNotEmpty) Text(_menuStatus, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(color: Colors.white70, fontSize: 11)),
      ]),
    );
  }

  Widget _iptvMenu() {
    return Container(width: 224, padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(color: const Color(0xFF1B202A), borderRadius: BorderRadius.circular(10)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        const Padding(padding: EdgeInsets.all(8), child: Text('IPTV', style: TextStyle(color: Colors.white, fontSize: 18, fontWeight: FontWeight.bold))),
        Expanded(child: ListView.builder(itemCount: _visibleMenuIndices.length, itemBuilder: (_, row) {
          final i=_visibleMenuIndices[row];
          final focused = !_settingsOpen && i == _menuIndex;
          final foreground = focused ? Colors.black : Colors.white;
          return Container(height: 36, margin: const EdgeInsets.only(bottom: 2),
            padding: const EdgeInsets.symmetric(horizontal: 9),
            decoration: BoxDecoration(color: focused ? const Color(0xFF90CAF9) : Colors.transparent, borderRadius: BorderRadius.circular(7)),
            child: Row(children: [
              Icon(_menuIcons[i], size: 19, color: foreground),
              const SizedBox(width: 9),
              Expanded(child: Text(_menuLabels[i], maxLines: 2, overflow: TextOverflow.ellipsis, style: TextStyle(color: foreground, fontSize: 13))),
              if(i==7&&_visionRecorder.recordingCount>0)Text('● ${_visionRecorder.recordingCount}',style:const TextStyle(color:Colors.redAccent,fontSize:12)),
            ]));
        })),
        if (_menuStatus.isNotEmpty) Padding(padding: const EdgeInsets.all(6), child: Text(_menuStatus, maxLines: 3, overflow: TextOverflow.ellipsis, style: const TextStyle(color: Colors.white70, fontSize: 11))),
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
    if (_zooming || value == _preview) return;
    if (_showGuidePreview && _player != null && _ready && !_failed && !_switching) { unawaited(_animatePreview(value)); return; }
    _finishPreview(value);
  }

  void _finishPreview(bool value) {
    _timer?.cancel();
    final showTune = !value && _pendingTuneBanner;
    if (showTune) _pendingTuneBanner = false;
    setState(() { _zooming = false; _zoomRect = null; _bannerProgramme = null; _bannerChannelId=null; _preview = value; _menuOpen = false; _showChannels = false; _highlightIndex = _channelIndex; _programmeIndex = -1; _inProgrammes = true; _timeShift = 0; _groupFocus = false; _showName = showTune; if(value)_restoreTuneContext(); if (!_visibleIndices.contains(_channelIndex)) { _recentOnly = false; _groupIndex = _groups.indexOf(_fallbackGroup).clamp(0,_groups.length-1).toInt(); } if (value) _stepProgramme(0); });
    _scheduleResize();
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

  void _scrollPreview() {
    _scheduleGuidePage();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_preview || !_previewScroll.hasClients) return;
      final p = _previewScroll.position;
      _previewScroll.jumpTo((_visibleIndices.indexOf(_highlightIndex) * 54.0 - p.viewportDimension / 2 + 27).clamp(0.0, p.maxScrollExtent).toDouble());
    });
  }
  Future<void> _withDialog(Future<void> Function() action) async {
    if (_dialogBusy) return;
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
    final controller = TextEditingController(text: _name(c));
    final value = await showDialog<String>(context: context, builder: (ctx) => AlertDialog(
      backgroundColor: const Color(0xFF1B202A), title: const Text('Renombrar canal'),
      content: TextField(controller: controller, autofocus: true, onSubmitted: (v) => Navigator.pop(ctx, v)),
      actions: [TextButton(style: _iptvDialogButtonStyle, onPressed: () => Navigator.pop(ctx), child: const Text('Cancelar')),
        TextButton(style: _iptvDialogButtonStyle, onPressed: () => Navigator.pop(ctx, ''), child: const Text('Nombre original')),
        TextButton(style: _iptvDialogButtonStyle, onPressed: () => Navigator.pop(ctx, controller.text), child: const Text('Guardar'))]));
    unawaited(Future<void>.delayed(const Duration(milliseconds: 350), controller.dispose));
    if (value == null || !mounted) return;
    final names = Map<String, dynamic>.from(widget.custom['names'] as Map? ?? {});
    if (value.trim().isEmpty || value.trim() == c.name) { names.remove(c.favoriteId); } else { names[c.favoriteId] = value.trim(); }
    setState(() => widget.custom['names'] = names);
    await _saveCustom();
  }

  Future<void> _chooseLogo(_Channel c) async {
    final choice = await showDialog<String>(context: context, builder: (ctx) => AlertDialog(
      backgroundColor: const Color(0xFF1B202A), title: const Text('Origen del logotipo'),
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
    _favoriteHold?.cancel();_leftHold?.cancel();_leftHold=null;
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
      final controller=_orderVertical?_verticalChannelsScroll:_previewScroll;
      final extent=_orderVertical?_verticalChannelExtent:54.0;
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
  bool _recordingPlayback=false;
  final Set<String> _seenWriting={};
  final List<Map<String,dynamic>> _recNotices=[];
  Timer? _recNoticeTimer;
  void _advanceRecNotice(){
    _recNoticeTimer?.cancel();
    if(!mounted||_recNotices.isEmpty)return;
    _recNoticeTimer=Timer(const Duration(seconds:7),(){
      if(!mounted)return;
      setState(()=>_recNotices.removeAt(0));
      _advanceRecNotice();
    });
  }
  void _recordingChanged(){
    if(!mounted)return;
    final newKeys=_visionRecorder.writing.difference(_seenWriting);
    _seenWriting..clear()..addAll(_visionRecorder.writing);
    setState((){
      if(!_visionRecorder.notifyStart){_recNotices.clear();_recNoticeTimer?.cancel();return;}
      if(!_tuned||_recordingPlayback||_settingsOpen||_dialogBusy||ModalRoute.of(context)?.isCurrent!=true)return;
      for(final key in newKeys){
        final j=_visionRecorder.jobs[key];
        if(j!=null&&j['url']!=_channel.url&&j['programmeId']!=null){
          // Programme identity also covers alternate playback URLs of the same logical channel.
          try{final id=jsonDecode(j['programmeId'] as String) as List;if(id.first==_channel.favoriteId)continue;}catch(_){}
          _recNotices.add(Map<String,dynamic>.of(j));
        }
      }
    });
    if(_recNotices.isNotEmpty&&(_recNoticeTimer?.isActive!=true))_advanceRecNotice();
  }
  Widget _recordingNotice(){
    final j=_recNotices.first;
    final start=DateTime.fromMillisecondsSinceEpoch((j['programmeStart']??j['start']) as int);
    final stop=DateTime.fromMillisecondsSinceEpoch((j['programmeStop']??j['stop']) as int);
    final logo=j['logo'] as String? ??'',poster=j['poster'] as String? ??'';
    return IgnorePointer(child:Material(color:const Color(0xF510151D),borderRadius:BorderRadius.circular(12),child:Container(width:365,padding:const EdgeInsets.all(14),decoration:BoxDecoration(border:Border.all(color:const Color(0xFF485467)),borderRadius:BorderRadius.circular(12)),child:Column(mainAxisSize:MainAxisSize.min,crossAxisAlignment:CrossAxisAlignment.start,children:[
      Row(children:[const Icon(Icons.fiber_manual_record,color:Colors.redAccent,size:17),const SizedBox(width:8),const Expanded(child:Text('Grabación iniciada',style:TextStyle(color:Colors.redAccent,fontSize:15,fontWeight:FontWeight.bold))),Text(_clock(DateTime.now()),style:const TextStyle(color:Colors.white70,fontSize:12))]),
      const Divider(color:Color(0xFF485467)),
      Row(crossAxisAlignment:CrossAxisAlignment.start,children:[
        if(poster.startsWith('http'))...[SizedBox(width:56,height:80,child:ClipRRect(borderRadius:BorderRadius.circular(5),child:Image.network(poster,fit:BoxFit.cover,errorBuilder:(_,__,___)=>const Icon(Icons.movie,color:Colors.white54)))),const SizedBox(width:10)],
        Expanded(child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
          EpgColorText(j['title'] as String? ??'',maxLines:2,overflow:TextOverflow.ellipsis,style:const TextStyle(color:Colors.white,fontSize:17,fontWeight:FontWeight.bold)),
          const SizedBox(height:4),Text(j['name'] as String? ??'',maxLines:1,overflow:TextOverflow.ellipsis,style:const TextStyle(color:Color(0xFF90CAF9),fontSize:13)),
          Text('${_clock(start)} – ${_clock(stop)} · ${stop.difference(start).inMinutes} min',style:const TextStyle(color:Colors.white70,fontSize:12)),
        ])),
        if(logo.startsWith('http'))SizedBox(width:48,height:35,child:Image.network(logo,fit:BoxFit.contain,errorBuilder:(_,__,___)=>const SizedBox.shrink())),
      ]),
    ]))));
  }
  Widget _recordingMark(_Channel c,_Programme p){final marker=_visionRecorder.marker(c,p);return marker=='rec'?const Icon(Icons.fiber_manual_record,color:Colors.redAccent,size:13):marker=='scheduled'?const Icon(Icons.schedule,color:Color(0xFF90CAF9),size:13):const SizedBox.shrink();}
  Future<void> _manageRecordings() async {
    await _visionRecorder.initialize();
    if(!mounted)return;
    _recordingsOpen=true;
    try{
      while(mounted){
        final category=await _consultationDialog<int>(builder:(_)=>_VisionReminderMenu(title:'Grabaciones',submenuIds:const {0,1,2},rows:[
          (0,'Realizadas','${_visionRecorder.jobs.values.where((j)=>!_visionRecorder.active(j)).length}',Icons.video_library),
          (1,'En curso','${_visionRecorder.jobs.values.where((j)=>j['state']=='recording'||j['state']=='stopping').length}',Icons.fiber_manual_record),
          (2,'Programadas','${_visionRecorder.jobs.values.where((j)=>j['state']=='scheduled').length}',Icons.schedule),
          (-1,'Volver','',Icons.arrow_back)]));
        if(!mounted||category==null||category<0)return;
        await _recordingCategory(category);
      }
    }finally{_recordingsOpen=false;_lastInteraction=DateTime.now();}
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
      try{
        final data=await _visionRecorder.storage();if(!mounted)return;
        final files=(data['files'] as List? ?? const []).map((e)=>Map<String,dynamic>.from(e as Map)).toList();
        final summary='Total: ${_recordingSize(data['total'])} · Libre: ${_recordingSize(data['free'])}\nGrabaciones: ${_recordingSize(data['recordings'])} · Servicio: ${data['service']==true?'Activo':'Inactivo'}';
        final choice=await _consultationDialog<int>(builder:(_)=>_VisionReminderMenu(title:'Gestionar almacenamiento',subtitle:summary,submenuIds:{for(var i=0;i<files.length;i++)i},rows:[
          for(var i=0;i<files.length;i++)(i,files[i]['title'] as String,'${_recordingSize(files[i]['bytes'])} · ${files[i]['active']==true?'En curso':files[i]['orphan']==true?'Huérfano':(files[i]['name'] as String).endsWith('.part')?'Temporal':'Archivo de grabación'}',Icons.video_library),
          (-1,'Volver','',Icons.arrow_back)]));
        if(!mounted||choice==null||choice<0)return;
        final f=files[choice],name=f['name'] as String;
        final action=await _consultationDialog<int>(builder:(_)=>_VisionReminderMenu(title:f['title'] as String,subtitle:'$name\n${_recordingSize(f['bytes'])}',rows:[
          if(f['active']!=true&&(f['orphan']==true||name.endsWith('.part'))&&(f['bytes'] as num)>376)(1,'Recuperar archivo','',Icons.restore),
          if(f['active']!=true)(2,'Eliminar archivo','',Icons.delete_outline),
          (0,'Volver','',Icons.arrow_back)]));
        if(!mounted)return;
        if(action==1)await _visionRecorder.manageFile(name,recover:true);
        if(action==2){
          final confirm=await _consultationDialog<int>(builder:(_)=>const _VisionReminderMenu(title:'¿Eliminar archivo de grabación?',rows:[(0,'Cancelar','',Icons.arrow_back),(1,'Eliminar','',Icons.delete_outline)]));
          if(confirm==1)await _visionRecorder.manageFile(name,recover:false);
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
      final entries=_visionRecorder.jobs.entries.where((e)=>category==0?!_visionRecorder.active(e.value):category==1?['recording','stopping'].contains(e.value['state']):e.value['state']=='scheduled').toList().reversed.toList();
      final sizes=<String,int>{};
      for(final entry in entries){sizes[entry.key]=await _visionRecorder.fileSize(entry.value);}
      if(!mounted)return;
      String details(Map j,int bytes){
        final date=DateTime.fromMillisecondsSinceEpoch((j['captureStart']??j['start']) as int);
        final length=bytes>0?' · ${(bytes/1048576).toStringAsFixed(1)} MB':category==0?' · Sin archivo':'';
        final duration=j['captureStart'] is int&&j['captureEnd'] is int?' · ${Duration(milliseconds:(j['captureEnd'] as int)-(j['captureStart'] as int)).inSeconds} s':'';
        return '${labels[j['state']]??''} · ${j['name']} · ${_dateLabel(date)} ${_clock(date)}$length$duration${j['reason'] is String?' · ${j['reason']}':''}';
      }
      final choice=await _consultationDialog<int>(builder:(_)=>_VisionReminderMenu(title:['Realizadas','En curso','Programadas'][category],submenuIds:{for(var i=0;i<entries.length;i++)i},initialIndex:entries.indexWhere((e)=>e.key==selectedKey),rows:[
        for(var i=0;i<entries.length;i++)(i,entries[i].value['title'] as String,details(entries[i].value,sizes[entries[i].key]??0),Icons.video_library),
        (-1,'Volver','',Icons.arrow_back)]));
      if(!mounted||choice==null||choice<0)return;
      final entry=entries[choice],j=entry.value;
      selectedKey=entry.key;
      final bytes=await _visionRecorder.fileSize(j);
      if(!mounted)return;
      final result=await _consultationDialog<int>(builder:(_)=>_VisionReminderMenu(title:j['title'] as String,subtitle:details(j,bytes),programmeAlert:true,recordingInfo:true,logo:_recordingLogo(j),poster:j['poster'] as String? ??'',description:j['description'] as String? ??'',rows:[
        if(!_visionRecorder.active(j)&&bytes>0)(2,'Reproducir','',Icons.play_arrow),
        if(!_visionRecorder.active(j))(3,'Eliminar','',Icons.delete_outline),
        if(j['state']=='scheduled'||j['state']=='recording')(1,j['state']=='scheduled'?'Cancelar grabación':'Detener grabación','',Icons.stop),
        (0,'Volver','',Icons.arrow_back)]));
      if(!mounted)return;
      if(result==1)await _visionRecorder.cancel(entry.key);
      if(result==2)await _playRecording(j);
      if(result==3){
        final confirm=await _consultationDialog<int>(builder:(_)=>_VisionReminderMenu(title:'¿Eliminar grabación?',subtitle:j['title'] as String,rows:const [(0,'Cancelar','',Icons.arrow_back),(1,'Eliminar archivo','',Icons.delete_outline)]));
        if(confirm==1){
          try{await _visionRecorder.delete(entry.key);}catch(_){if(mounted)await _consultationDialog<int>(builder:(_)=>_VisionReminderMenu(title:'No se pudo eliminar el archivo',rows:const [(0,'Volver','',Icons.arrow_back)]));}
        }
      }
    }
  }
  Future<void> _playRecording(Map j) async {
    if(_switching||_sourceOpening||_closing!=null||!mounted)return;
    final path=j['path'] as String?;
    if(path==null||await _visionRecorder.fileSize(j)==0||!mounted)return;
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
    _associationTesting=true;_associationWasTuned=_tuned&&_player!=null;
    setState(()=>_recordingPlayback=true);
    _sourceGeneration++;_sourceDeadline?.cancel();_sourceRetry?.cancel();_sourceFailurePending=false;_statsRetry?.cancel();_afrGeneration++;
    try{
      await _errors?.cancel();await _frames?.cancel();await _sourceBuffering?.cancel();
      _errors=null;_frames=null;_sourceBuffering=null;
      final old=_player;_player=null;
      if(old!=null){if(widget.afr){try{await old.clearVideoFrameRate();}catch(_){}}try{await old.dispose();}catch(_){}}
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
      try{
        await p.setAudioPassthrough(widget.passthrough);
        await p.open(Media(Uri.file(path).toString()),isLive:false).timeout(const Duration(seconds:15));
        await fullBounds();
      }catch(_){status.value='No se pudo reproducir el archivo';}
      if(!mounted){await _releaseAssociationPlayer();status.dispose();return;}
      try{
        await _consultationDialog<void>(barrierColor:Colors.transparent,builder:(ctx){
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if(!mounted||_associationPlayer!=p)return;
            unawaited(fullBounds());
          });
          return _VisionRecordingPlayback(player:p,title:resolvedTitle,status:status,poster:resolvedPoster,logo:resolvedLogo,description:resolvedDescription,channel:resolvedName,date:'${_dateLabel(start)} · ${_clock(start)} – ${_clock(stop)}',subtitle:resolvedSubtitle,source:resolvedSource,seconds:_bannerSeconds,opacity:_bannerOpacity,showPoster:_showBannerPoster,showTechnical:_showBannerTechnical);
        });
      }finally{await _releaseAssociationPlayer();status.dispose();}
    }finally{if(mounted)setState(()=>_recordingPlayback=false);await _finishAssociationPreview();}
  }
  Future<void> _programmeRecordAction(_Channel c,_Programme p) async {
    await _visionRecorder.initialize();if(!mounted)return;
    final activeRecording=_visionRecorder.activeId(c,p);
    if(mounted){
      if(activeRecording!=null){await _visionRecorder.cancel(activeRecording);}else{
        final conflicts=_visionRecorder.conflicts(c,p);
        if(conflicts.isNotEmpty){
          final names=conflicts.map((e)=>e.value['title']).join(' · ');
          final choice=await _consultationDialog<int>(builder:(_)=>_VisionReminderMenu(title:'Conflicto de grabaciones',subtitle:'Coincide con: $names',rows:[
            (0,'Mantener grabaciones existentes','',Icons.check),
            (1,'Sustituir por la nueva grabación',epgPlainText(p.title),Icons.swap_horiz),
            (-1,'Cancelar','',Icons.arrow_back)]));
          if(choice!=1||!mounted)return;
          for(final e in conflicts){await _visionRecorder.cancel(e.key);}
        }
        try{await _visionRecorder.schedule(c,p,_name(c),displayLogo:_logo(c));}catch(e){if(mounted)await _consultationDialog<int>(builder:(_)=>_VisionReminderMenu(title:'No se pudo programar la grabación',subtitle:'Comprueba los límites y los permisos del sistema.',rows:const [(0,'Volver','',Icons.arrow_back)]));}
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
      backgroundColor:const Color(0xFF1B202A),title:EpgColorText(p.title,maxLines:2,overflow:TextOverflow.ellipsis),
      content:Column(mainAxisSize:MainAxisSize.min,crossAxisAlignment:CrossAxisAlignment.stretch,children:[
        Text('${_name(c)} · ${_clock(p.start)} – ${_clock(p.stop)}',style:const TextStyle(color:Colors.white70,fontSize:13)),
        const SizedBox(height:12),TextButton.icon(autofocus:true,style:_iptvDialogButtonStyle,icon:const Icon(Icons.info_outline),label:const Text('Información'),onPressed:()=>Navigator.pop(ctx,'info')),
        if(p.stop.isAfter(DateTime.now())&&_visionRecorder.supported(c))TextButton.icon(style:_iptvDialogButtonStyle,icon:const Icon(Icons.fiber_manual_record),label:Text(activeRecording==null?'Grabar programa':_visionRecorder.jobs[activeRecording]?['state']=='scheduled'?'Cancelar grabación':'Detener grabación'),onPressed:()=>Navigator.pop(ctx,'record')),
        if(p.start.isAfter(DateTime.now()))TextButton.icon(style:_iptvDialogButtonStyle,icon:const Icon(Icons.notifications),label:Text(_reminders.containsKey(_reminderId(c,p))?'Cancelar recordatorio':'Recordar programa'),onPressed:()=>Navigator.pop(ctx,'reminder')),
        if(!vertical)Focus(onKeyEvent:(_,event){if(event.logicalKey!=LogicalKeyboardKey.arrowRight)return KeyEventResult.ignored;if(event is KeyUpEvent)Navigator.pop(ctx,'channel');return KeyEventResult.handled;},child:TextButton(style:_iptvDialogButtonStyle,onPressed:()=>Navigator.pop(ctx,'channel'),child:const Row(children:[Icon(Icons.settings),SizedBox(width:8),Expanded(child:Text('Opciones del canal')),Icon(Icons.chevron_right)]))),
      ]),
    ));
    if(mounted&&action=='record'){await _programmeRecordAction(c,p);return;}
    if(mounted&&action=='channel'){await _channelContext();return;}
    if(mounted&&action=='reminder'){await _editReminder(c,p);return;}
    if(!mounted||action!='info')return;
    await Future<void>.delayed(const Duration(milliseconds:200));
    if(!mounted)return;
    var last=initial;
    await _consultationDialog<void>(barrierColor:Colors.black54,builder:(_)=>_ProgrammeInfoDialog(entries:entries,initial:initial,channelName:_name(c),channelLogo:_logo(c),channelNumber:vertical?_verticalRows.indexOf(_verticalSelected)+1:_channelNumber(_highlightIndex),onSelected:(i)=>last=i,canRecord:(p)=>_visionRecorder.supported(c)&&p.stop.isAfter(DateTime.now()),isRecorded:(p)=>_visionRecorder.activeId(c,p)!=null,isReminded:(p)=>_reminders.containsKey(_reminderId(c,p)),onRecord:(p)=>_programmeRecordAction(c,p),onReminder:(p)=>_editReminder(c,p)));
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
      backgroundColor:const Color(0xFF1B202A),title:Text(_groupLabel(key)),
      content:Column(mainAxisSize:MainAxisSize.min,crossAxisAlignment:CrossAxisAlignment.stretch,children:[
        TextButton.icon(autofocus:true,style:_iptvDialogButtonStyle,onPressed:()=>Navigator.pop(ctx,'favorites'),icon:const Icon(Icons.star_border),label:const Text('Gestionar favoritos')),
        if(parts!=null)TextButton.icon(style:_iptvDialogButtonStyle,onPressed:()=>Navigator.pop(ctx,'names'),icon:const Icon(Icons.edit),label:const Text('Editar nombres de canales')),
        if(parts!=null)TextButton.icon(style:_iptvDialogButtonStyle,onPressed:()=>Navigator.pop(ctx,'order'),icon:const Icon(Icons.swap_vert),label:const Text('Ordenar grupos de la lista')),
        if(actual)TextButton.icon(style:_iptvDialogButtonStyle,onPressed:()=>Navigator.pop(ctx,'hide'),icon:const Icon(Icons.visibility_off),label:const Text('Ocultar grupo')),
        TextButton(style:_iptvDialogButtonStyle,onPressed:()=>Navigator.pop(ctx),child:const Text('Cancelar')),
      ]),
    ));
    if(!mounted)return;
    if(action=='favorites')await _batchFavorites(key);
    if(action=='names'&&parts!=null)await _editNames(parts[0] as String,parts[1]==''?null:parts[1] as String?);
    if(action=='order'&&parts!=null)_beginGroupOrder(key);
    if(action=='hide'&&parts!=null){
      final yes=await _consultationDialog<bool>(builder:(ctx)=>AlertDialog(title:const Text('Ocultar grupo'),content:const Text('Podrás recuperarlo desde Gestionar grupos. Los favoritos se conservan.'),actions:[TextButton(autofocus:true,style:_iptvDialogButtonStyle,onPressed:()=>Navigator.pop(ctx,false),child:const Text('Cancelar')),TextButton(style:_iptvDialogButtonStyle,onPressed:()=>Navigator.pop(ctx,true),child:const Text('Ocultar'))]));
      if(yes==true&&mounted)await _hideFromGuide(parts[0] as String,parts[1] as String,group:true);
    }
  }

  Future<void> _channelContext() async {
    final vertical = _verticalGuide;
    if (vertical ? _verticalRows.isEmpty : _visibleIndices.isEmpty) return;
    final c = widget.channels[vertical ? _verticalSelected : _highlightIndex];
    final action = await _consultationDialog<String>(barrierColor: Colors.black26, builder: (ctx) => AlertDialog(
      backgroundColor: const Color(0xFF1B202A), shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)), title: Text(_name(c), style: const TextStyle(color: Colors.white, fontSize: 18)),
      content: SizedBox(width: 300, child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        TextButton.icon(autofocus: true, style: _iptvDialogButtonStyle, icon: const Icon(Icons.edit, size: 19), label: const Text('Renombrar canal'), onPressed: () => Navigator.pop(ctx, 'rename')),
        if (!(vertical ? _verticalGroupKey=='Últimos canales' : _recentOnly)) TextButton.icon(style: _iptvDialogButtonStyle, icon: const Icon(Icons.swap_vert, size: 19), label: const Text('Ordenar canales'), onPressed: () => Navigator.pop(ctx, 'move')),
        TextButton.icon(style: _iptvDialogButtonStyle, icon: const Icon(Icons.image, size: 19), label: const Text('Origen del logotipo'), onPressed: () => Navigator.pop(ctx, 'logo')),
        TextButton.icon(style: _iptvDialogButtonStyle, icon: const Icon(Icons.calendar_today, size: 19), label: const Text('Asignar EPG'), onPressed: () => Navigator.pop(ctx, 'epg')),
        TextButton.icon(style: _iptvDialogButtonStyle, icon: const Icon(Icons.star_border, size: 19), label: Text(widget.isFavorite(c) ? 'Quitar de favoritos' : 'Añadir a favoritos'), onPressed: () => Navigator.pop(ctx, 'favorite')),
        TextButton.icon(style: _iptvDialogButtonStyle, icon: const Icon(Icons.visibility_off, size: 19), label: const Text('Ocultar canal'), onPressed: () => Navigator.pop(ctx, 'hide')),
        TextButton.icon(style: _iptvDialogButtonStyle, icon: const Icon(Icons.link, size: 19), label: const Text('Gestionar fuentes alternativas'), onPressed: () => Navigator.pop(ctx, 'sources')),
        if(_canAddToSourceGroup(c))TextButton.icon(style:_iptvDialogButtonStyle,icon:const Icon(Icons.playlist_add,size:19),label:const Text('Añadir a grupo de fuentes alternativas'),onPressed:()=>Navigator.pop(ctx,'addSourceGroup')),
      ])),
    ));
    if (!mounted) return;
    if (action == 'sources') await _manageSources(c);
    if (action == 'addSourceGroup') await _addToSourceGroup(c);
    if (action == 'favorite') await _toggleGuideFavorite(c);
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

  Future<void> _assignEpg(_Channel c) async {
    final names = widget.epgNames(c);
    final ids = names.keys.toList();
    final selected = await showDialog<String>(context: context, barrierColor: Colors.black26,
      builder: (_) => _EpgChannelPicker(title: _name(c), ids: ids, names: names, selectedId: widget.rawEpgId(c)));
    if (!mounted || selected == null) return;
    await widget.onAssignEpg(c, selected.isEmpty ? null : selected);
    if (mounted) setState(() { final at = _guideAnchor ?? DateTime.now(); _programmeIndex = _programmes(_highlightIndex).indexWhere((p) => !at.isBefore(p.start) && at.isBefore(p.stop)); });
  }

  Future<void> _options() async {
    final selected = _preview || _showChannels ? widget.channels[_highlightIndex] : _channel;
    final action = await _consultationDialog<String>(builder: (ctx) => AlertDialog(
      title: Text(_name(selected)), actions: [
        TextButton(autofocus: true, onPressed: () => Navigator.pop(ctx, 'favorite'), child: Text(widget.isFavorite(selected) ? 'Quitar de favoritos' : 'Añadir a favoritos')),
        TextButton(onPressed:()=>Navigator.pop(ctx,'sources'),child:const Text('Gestionar fuentes alternativas')),
        if(_canAddToSourceGroup(selected))TextButton(onPressed:()=>Navigator.pop(ctx,'addSourceGroup'),child:const Text('Añadir a grupo de fuentes alternativas')),
        if(_availableSources(_channel).length>1)TextButton(onPressed:()=>Navigator.pop(ctx,'source'),child:const Text('Cambiar fuente')),
        TextButton(onPressed: () => Navigator.pop(ctx, 'exit'), child: const Text('Salir de IPTV')),
        TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cerrar')),
      ]));
    if (!mounted) return;
    if(action=='sources')await _manageSources(selected);
    if(action=='addSourceGroup')await _addToSourceGroup(selected);
    if(action=='source')await _choosePlaybackSource();
    if (action == 'exit') { await _exitIptv(); return; }
    if (action == 'favorite') { await widget.onFavorite(selected); if (mounted) setState(() {}); }
    if (mounted) _playerFocus.requestFocus();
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
  int get _failoverSeconds {final value=widget.custom['failoverSeconds'];return value is int&&[3,5,10,15].contains(value)?value:10;}
  bool get _failoverNotice=>widget.custom['failoverNotice']!=false;
  bool get _preferLastSource=>widget.custom['preferLastSource']==true;
  _Channel? _sourceOverride;
  String? _sourceSessionId;
  final Set<String> _attemptedSources={};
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
    final prefs=await SharedPreferences.getInstance();
    await prefs.setString('vision_iptv_tune_context',jsonEncode({'id':_channel.favoriteId,'group':_tunedGroup,'recent':_tunedRecent,'source':_playingSource.toResumeJson()}));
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
  void _resetSourceSession(){
    _associationResume=false;
    _rememberTuneContext();
    _sourceGeneration++;_sourceDeadline?.cancel();_sourceRetry?.cancel();
    _sourceFailurePending=false;_sourceOpening=false;_sourceOverride=null;
    _sourceSessionId=_channel.favoriteId;_attemptedSources.clear();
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
    if(_associationTesting)return;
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
    if(!mounted||_exiting||_closing!=null||!_sourceFailurePending)return;
    if(_switching||_sourceOpening||_preparingCatalog){
      final gen=_sourceGeneration;
      _sourceRetry=Timer(const Duration(milliseconds:250),(){if(mounted&&gen==_sourceGeneration)unawaited(_tryNextSource());});return;
    }
    _sourceFailurePending=false;
    _attemptedSources.add(_playingSource.favoriteId);
    final candidates=_availableSources(_channel).where((c)=>!_attemptedSources.contains(c.favoriteId)&&_visionRecorder.connectionBlockers(c).isEmpty).toList();
    final last=widget.custom['lastWorkingSources'];
    if(_preferLastSource&&last is Map){
      final i=candidates.indexWhere((c)=>c.favoriteId==last[_channel.favoriteId]);
      if(i>0)candidates.insert(0,candidates.removeAt(i));
    }
    if(candidates.isEmpty){await _exhaustedSources();return;}
    await _selectPlaybackSource(candidates.first);
  }
  Future<void> _selectPlaybackSource(_Channel source,{bool manual=false}) async {
    if(!mounted||_exiting||_closing!=null||_switching||_sourceOpening)return;
    if(manual){if(!await _allowLiveConnection(source)||!mounted)return;}else if(_visionRecorder.connectionBlockers(source).isNotEmpty)return;
    _sourceGeneration++;_sourceDeadline?.cancel();_sourceRetry?.cancel();_sourceFailurePending=false;
    if(manual)_attemptedSources.clear();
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
  void _rememberWorkingSource(){
    unawaited(_saveTuneContext());
    if(!_preferLastSource||_associatedIds(_channel.favoriteId).length<2)return;
    final raw=widget.custom['lastWorkingSources'];
    final values=raw is Map?Map<String,dynamic>.from(raw):<String,dynamic>{};
    values[_channel.favoriteId]=_playingSource.favoriteId;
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
    _associationQueue=_associationQueue.then((_)async{
      if(!mounted||_exiting||_closing!=null)return;
      if(!_associationTesting){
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
        if(ready&&p!=null)CustomPaint(painter:const _DiscoverVideoHole(Color(0xFF171C25))),
        SizedBox(key:_associationVideoKey,child:ready&&p!=null?const SizedBox.expand():const ColoredBox(color:Colors.black,child:Center(child:Icon(Icons.play_arrow,color:Colors.white70)))),
        if(!ready&&p!=null)const Center(child:Icon(Icons.tv,color:Colors.white70)),
      ]))),
      SizedBox(height:18,child:Center(child:Text(ready?(status=='En reproducción'?'Leyendo resolución y FPS…':status.substring('En reproducción · '.length)):status,maxLines:1,overflow:TextOverflow.ellipsis,style:const TextStyle(fontSize:11,color:Color(0xFF90CAF9))))),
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
    final catalog={for(final c in widget.channels)c.favoriteId:c};
    String query=_name(channel).trim().split(RegExp(r'\s+')).take(3).join(' ');
    bool enabled=_failoverEnabled, notice=_failoverNotice, prefer=_preferLastSource;
    int seconds=_failoverSeconds;
    bool? saved;
    try{saved=await _consultationDialog<bool>(builder:(ctx)=>_SourceAssociationDialog(
      channelName:_name(channel), channelLogo:_logo(channel), channelId:channel.favoriteId,
      ids:ids, initialQuery:query, enabled:enabled, notice:notice, prefer:prefer, seconds:seconds,
      search:(q){
        final terms=_normalizeIptvSearch(q).trim().split(RegExp(r'\s+')).where((t)=>t.isNotEmpty).toList();
        return catalog.values.where((c)=>terms.every((t)=>_normalizeIptvSearch('${_name(c)} ${c.name}').contains(t))).map((c)=>c.favoriteId).toList();
      },
      name:(id)=>catalog[id]==null?'Fuente no disponible':_name(catalog[id]!),
      origin:(id)=>catalog[id]==null?'':'(${catalog[id]!.sourceName}/${catalog[id]!.group})',
      members:_associatedIds,
      preview:_associationPreview,onTest:(id){final c=catalog[id];if(c!=null)unawaited(_testAssociation(c));},blockRelease:(key)=>_blockedGuideOk=key,
      onSave:(auto,wait,last,show){enabled=auto;seconds=wait;prefer=last;notice=show;},
    ));}finally{await _finishAssociationPreview();}
    if(saved!=true||!mounted)return;
    final affected=ids.toSet()..addAll(originalIds);
    final groups=<List<String>>[];
    for(final group in _sourceAssociations){
      final remaining=group.where((id)=>!affected.contains(id)).toList();
      if(remaining.length>1)groups.add(remaining);
    }
    if(ids.length>1)groups.add(ids);
    setState((){widget.custom['sourceAssociations']=groups;widget.custom['failoverEnabled']=enabled;widget.custom['failoverSeconds']=seconds;widget.custom['preferLastSource']=prefer;widget.custom['failoverNotice']=notice;});
    await _saveCustom();
    await widget.onAssociationsChanged();
    visionDiscoverIptvChanged.value++;
    if(mounted){setState((){});_scheduleGuidePage();}
  }
  Future<void> _choosePlaybackSource() async {
    final sources=_availableSources(_channel);
    if(sources.length<2)return;
    final chosen=await _consultationDialog<_Channel>(builder:(ctx)=>AlertDialog(title:Text('Cambiar fuente · ${_name(_channel)}'),content:SizedBox(width:500,height:280,child:ListView.builder(itemCount:sources.length,itemBuilder:(_,i){final c=sources[i];return TextButton(style:_iptvDialogButtonStyle,autofocus:c.favoriteId==_playingSource.favoriteId,onPressed:()=>Navigator.pop(ctx,c),child:Text('${i+1}. ${_name(c)} (${c.sourceName}/${c.group})${c.favoriteId==_playingSource.favoriteId?' (Actual)':''}'));})),actions:[TextButton(onPressed:()=>Navigator.pop(ctx),child:const Text('Cancelar'))]));
    if(chosen!=null&&mounted&&(chosen.favoriteId!=_playingSource.favoriteId||_failed))await _selectPlaybackSource(chosen,manual:true);
  }

  @override
  void initState() {
    super.initState();
    if (widget.settingsOnly) {
      _channelIndex = 0; _highlightIndex = 0;
      _preview = false; _showName = false;
      unawaited(_openSettings());
      return;
    }
    _seenWriting.addAll(_visionRecorder.writing);
    _visionRecorder.changes.addListener(_recordingChanged);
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
    WidgetsBinding.instance.addPostFrameCallback((_) { if (mounted) { _scrollPreview(); if (_tuned) unawaited(_start()); } });
  }

  Future<void> _start() async {
    try {
      if (!mounted || _closing != null) return;
      if(_sourceSessionId!=_channel.favoriteId){
        _resetSourceSession();
        if(widget.startFullscreen&&!widget.fromDiscover&&_autoFirstReady==null){
          final prefs=await SharedPreferences.getInstance();
          final saved=_readIptvMap(prefs.getString('vision_iptv_tune_context'));
          if(saved['id']==_channel.favoriteId){
            _tunedGroup=saved['group'] as String?;_tunedRecent=saved['recent']==true;_restoreTuneContext();
            final source=_Channel.fromResumeJson(jsonEncode(saved['source']));
            if(_preferLastSource&&source!=null&&_associatedIds(_channel.favoriteId).contains(source.favoriteId)&&_iptvLists(prefs).any((l)=>l['id']==source.source&&l['active']=='true'))_sourceOverride=source;
          }
        }
      }
      _startup.start();
      unawaited(_wakelock.setEnabled(true));
      await PlaybackCoordinator.instance.claimVideo();
      debugPrint('[VisionIPTV] claim: ${_startup.elapsedMilliseconds} ms');
      if (!mounted || _closing != null) return;
      final player = Player(useExoPlayer: widget.useExoPlayer, hardwareDecoding: true);
      _player = player;
      _errors = player.streams.error.listen((_) {
        if (mounted&&identical(player,_player)) _sourceFailure();
      });
      _sourceBuffering=player.streams.buffering.listen((buffering){if(!mounted||!identical(player,_player)||_switching||!_ready||_tsBuffer!=null)return;if(buffering){_armSourceDeadline();}else{_sourceDeadline?.cancel();}});
      _frames = player.streams.playbackRestart.listen((_) {
        if (mounted) {
          if (!_ready) {
            debugPrint('[VisionIPTV] playback restart: ${_startup.elapsedMilliseconds} ms');
          }
          final firstFrame = !_ready;
          _sourceDeadline?.cancel();_sourceRetry?.cancel();_sourceFailurePending=false;
          setState(() { _ready = true; _failed = false; });
          if(_tsBuffer!=null){_scheduleResize();return;}
          if(firstFrame&&!_associationResume)_rememberWorkingSource();
          if(firstFrame&&_associationResume){_associationResume=false;if(widget.afr)unawaited(_matchIptvRate(player,_afrGeneration));}
          else if (firstFrame) { _autoFirstReady ??= DateTime.now(); _lastInteraction = DateTime.now(); _beginCatalog(); unawaited(widget.onTuned(_channel)); if (widget.afr) unawaited(_matchIptvRate(player, _afrGeneration)); }
          _scheduleResize();
          unawaited(_readStats());
        }
      });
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
      if(!mounted||_closing!=null)return;
      if(_visionRecorder.connectionBlockers(_playingSource).isNotEmpty){setState(()=>_failed=true);_beginCatalog();return;}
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
  Timer? _tsTimer;
  String _tsMessage='';
  Future<void> _tsStart() async {
    if(_tsBusy||_tsBuffer!=null||_switching||_sourceOpening||_closing!=null||!_ready||_player==null)return;
    _tsBusy=true;
    final player=_player!;
    try{
      final prefs=await SharedPreferences.getInstance();
      if(prefs.getBool('vision_iptv_timeshift')!=true)return;
      if(!widget.useExoPlayer||widget.forceHls||!_visionRecorder.supported(_playingSource)){_tsNotify('Timeshift disponible solo con ExoPlayer y MPEG-TS');return;}
      final source=_playingSource;
      await _visionRecorder.refreshConnections();
      if(_visionRecorder.connectionBlockers(source,reserveSoon:true).isNotEmpty){if(mounted)_tsNotify('Timeshift no disponible: conexión reservada para grabación');return;}
      final storage=await _visionRecorder.storage();
      if((storage['free'] as num? ?? 0)<_VisionTimeshiftBuffer.reserveBytes+32*1024*1024){if(mounted)_tsNotify('Espacio insuficiente para Timeshift');return;}
      if(!mounted||_closing!=null||!identical(player,_player))return;
      _sourceDeadline?.cancel();_sourceRetry?.cancel();_sourceFailurePending=false;
      final session=_VisionTimeshiftBuffer(source.url,canContinue:() async {
        if(!mounted||_closing!=null)return false;
        await _visionRecorder.refreshConnections();
        if(_visionRecorder.connectionBlockers(source,reserveSoon:true).isNotEmpty)return false;
        final disk=await _visionRecorder.storage();
        return (disk['free'] as num? ?? 0)>_VisionTimeshiftBuffer.reserveBytes+32*1024*1024;
      },changed:(){if(mounted&&_tsBuffer!=null)setState((){});});
      setState((){_tsBuffer=session;_tsPaused=true;_tsOpened=false;_tsPanel=true;_tsFocus=1;_showName=false;_tsMessage='';});
      _timer?.cancel();
      await player.stop();
      if(!mounted||_closing!=null||_tsBuffer!=session){await session.close();return;}
      await session.start();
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
  Future<void> _tsClear() async {
    final session=_tsBuffer;_tsBuffer=null;
    _tsTimer?.cancel();_tsTimer=null;
    _tsOpened=false;_tsPaused=true;
    if(session!=null)await session.close();
  }
  Future<void> _tsToggle() async {
    if(_tsBusy)return;
    final session=_tsBuffer,player=_player;
    if(session==null){await _tsStart();return;}
    if(player==null)return;
    _tsBusy=true;
    try{
      if(!_tsOpened){
        if(!session.available){_tsNotify(session.ended?'No hay vídeo almacenado':'Preparando búfer…');return;}
        await player.open(Media(session.url),isLive:true,play:true);
        if(!mounted||_tsBuffer!=session)return;
        _tsOpened=true;_tsPaused=false;
      }else if(_tsPaused){await player.play();_tsPaused=false;}
      else{await player.pause();_tsPaused=true;}
    }catch(_){_tsNotify('No se pudo reproducir el búfer');}
    finally{_tsBusy=false;if(mounted)setState(()=>_tsPanel=true);}
  }
  Future<void> _tsSeek(int delta) async {
    final player=_player,session=_tsBuffer;
    if(_tsBusy||player==null||session==null||!_tsOpened)return;
    final maxMs=(session.seconds*1000).round();
    final target=(player.state.position.inMilliseconds+delta*1000).clamp(0,maxMs>1000?maxMs-1000:0).toInt();
    try{await player.seek(Duration(milliseconds:target));}catch(_){_tsNotify('No se pudo desplazar el búfer');}
    if(mounted)setState((){});
  }
  Future<void> _tsLive() async {
    if(_tsBusy||_tsBuffer==null)return;
    _tsBusy=true;
    final player=_player;
    try{
      if(player!=null)await player.stop();
      await _tsClear();
      if(!mounted||_closing!=null||player==null)return;
      setState((){_ready=false;_failed=false;});
      await _openChannel(player);
    }catch(_){if(mounted)_sourceFailure();}
    finally{_tsBusy=false;if(mounted)setState((){});}
  }
  Future<void> _tsAction(int id) async {
    if(id==0){await _tsSeek(-30);}else if(id==1){await _tsToggle();}else if(id==2){await _tsSeek(30);}else{await _tsLive();}
  }
  String _tsClock(int seconds)=>Duration(seconds:seconds<0?0:seconds).toString().split('.').first;
  Widget _tsOverlay(){
    final b=_tsBuffer!;
    final pos=_tsOpened?(_player?.state.position.inSeconds??0):0;
    final total=b.seconds.floor();
    final offset=(total-pos).clamp(0,total).toInt();
    final fraction=total<=0?0.0:(pos/total).clamp(0.0,1.0).toDouble();
    Widget button(int id,IconData icon,String name)=>Expanded(child:GestureDetector(onTap:()=>unawaited(_tsAction(id)),child:Container(padding:const EdgeInsets.symmetric(vertical:6),margin:const EdgeInsets.symmetric(horizontal:4),decoration:BoxDecoration(color:_tsFocus==id?const Color(0xFF90CAF9):const Color(0xFF303948),borderRadius:BorderRadius.circular(7)),child:Column(mainAxisSize:MainAxisSize.min,children:[Icon(icon,color:_tsFocus==id?Colors.black:Colors.white),Text(name,style:TextStyle(color:_tsFocus==id?Colors.black:Colors.white,fontSize:12))]))));
    return Container(padding:const EdgeInsets.all(14),decoration:BoxDecoration(color:const Color(0xF0212732),borderRadius:BorderRadius.circular(12)),child:Column(mainAxisSize:MainAxisSize.min,crossAxisAlignment:CrossAxisAlignment.stretch,children:[
      Row(children:[const Text('Timeshift',style:TextStyle(color:Color(0xFF90CAF9),fontWeight:FontWeight.bold)),const Spacer(),Text(b.ended?'Búfer cerrado':_tsPaused?'En pausa':'En diferido',style:const TextStyle(color:Colors.white70))]),
      const SizedBox(height:5),Text(_name(_channel),style:const TextStyle(color:Colors.white,fontSize:18)),
      if(b.reason.isNotEmpty)Text(b.reason,style:const TextStyle(color:Colors.amber,fontSize:12)),
      if(_tsMessage.isNotEmpty)Text(_tsMessage,style:const TextStyle(color:Colors.amber,fontSize:12)),
      const SizedBox(height:6),LinearProgressIndicator(value:fraction,backgroundColor:Colors.white24,color:const Color(0xFF90CAF9)),
      const SizedBox(height:4),Row(children:[Text(_tsClock(pos),style:const TextStyle(color:Colors.white70)),const Spacer(),Text('−${_tsClock(offset)} · ${(b.bytes/1048576).toStringAsFixed(0)} MB',style:const TextStyle(color:Colors.white70))]),
      const SizedBox(height:8),Row(children:[button(0,Icons.fast_rewind,'−30 s'),button(1,_tsPaused?Icons.play_arrow:Icons.pause,_tsPaused?'Reproducir':'Pausa'),button(2,Icons.fast_forward,'+30 s'),button(3,Icons.live_tv,'Directo')]),
      const SizedBox(height:5),const Text('← → Mover · OK Seleccionar · Atrás Ocultar / volver al directo',style:TextStyle(color:Colors.white54,fontSize:11)),
    ]));
  }
  KeyEventResult? _tsKey(KeyEvent event){
    final k=event.logicalKey;
    final media=k==LogicalKeyboardKey.mediaPlayPause||k==LogicalKeyboardKey.mediaPause||k==LogicalKeyboardKey.mediaPlay;
    final active=_tsBuffer!=null;
    if(!active&&!media)return null;
    if(!active&&media){if(event is KeyUpEvent)unawaited(_tsStart());return KeyEventResult.handled;}
    if(_tsBusy)return KeyEventResult.handled;
    if(event is! KeyUpEvent)return KeyEventResult.handled;
    if(media){if(k==LogicalKeyboardKey.mediaPause&&!_tsPaused||k==LogicalKeyboardKey.mediaPlay&&_tsPaused||k==LogicalKeyboardKey.mediaPlayPause)unawaited(_tsToggle());}
    else if(k==LogicalKeyboardKey.mediaStop){unawaited(_tsLive());}
    else if(k==LogicalKeyboardKey.mediaRewind||k==LogicalKeyboardKey.mediaFastForward){unawaited(_tsSeek(k==LogicalKeyboardKey.mediaRewind?-30:30));}
    else if(k==LogicalKeyboardKey.goBack||k==LogicalKeyboardKey.escape||k==LogicalKeyboardKey.browserBack){if(_tsPanel&&!_tsPaused)setState(()=>_tsPanel=false);else unawaited(_tsLive());}
    else if(k==LogicalKeyboardKey.select||k==LogicalKeyboardKey.enter){if(!_tsPanel)setState(()=>_tsPanel=true);else unawaited(_tsAction(_tsFocus));}
    else if(k==LogicalKeyboardKey.arrowLeft||k==LogicalKeyboardKey.arrowRight){setState((){_tsPanel=true;_tsFocus=(_tsFocus+(k==LogicalKeyboardKey.arrowLeft?-1:1)+4)%4;});}
    else if(k==LogicalKeyboardKey.arrowUp||k==LogicalKeyboardKey.arrowDown){
      if(_tsPanel){setState(()=>_tsPanel=false);}
      else{final rows=_visibleIndices;if(rows.isNotEmpty){final pos=rows.indexOf(_channelIndex);unawaited(_switchChannel(rows[(pos+(k==LogicalKeyboardKey.arrowUp?1:-1)+rows.length)%rows.length]));}}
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
      if(blockers.isEmpty)return true;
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
  Future<void> _switchChannel(int index) async {
    final player = _player;
    if (!mounted || _closing != null || _switching || widget.channels.isEmpty) return;
    final recreate=_failed||player==null;
    final next = (index % widget.channels.length + widget.channels.length) % widget.channels.length;
    if (next == _channelIndex && !_failed) return;
    if(!await _allowLiveConnection(widget.channels[next])||!mounted||_closing!=null||_switching)return;
    if(_tsBuffer!=null){try{await player?.stop();}catch(_){}await _tsClear();if(!mounted||_closing!=null)return;}
    _timer?.cancel();
    setState(() {
      _switching = true;
      _channelIndex = next;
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
    _resetSourceSession();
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

  Future<void> _close() => _closing ??= _release();
  Future<void> _release() async {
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

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused && (_afrSwitching || _externalPicker)) return;
    if (state == AppLifecycleState.paused || state == AppLifecycleState.detached) {
      if(_editingGroupOrder)_finishGroupOrder();
      if(_editingChannelOrder)_finishChannelOrder();
      unawaited(_close());
      if (mounted) Navigator.of(context).maybePop();
    }
  }

  @override
  void dispose() {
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
    _leftHold?.cancel(); _backHold?.cancel(); _favoriteHold?.cancel(); _statusTimer?.cancel();
    _statsRetry?.cancel();
    _clockTimer?.cancel(); _guidePageTimer?.cancel(); _catalogFallback?.cancel(); _autoRefreshTimer?.cancel();
    _recNoticeTimer?.cancel();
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
  String _slotLabel(DateTime d) => d.hour == 0 && d.minute == 0 ? '${_dateLabel(d)}  ${_clock(d)}' : _clock(d);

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
    const blue = Color(0xFF90CAF9), surface = Color(0xFF242A36), header = Color(0xFF303847);
    const muted = Colors.white70;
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
        Text('${days[date.weekday-1]}, ${date.day} ${months[date.month-1]} ${_clock(now)}',style:const TextStyle(color:blue,fontSize:15,fontWeight:FontWeight.bold)),
      ])),
      const SizedBox(height:8),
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
          Container(height:headerHeight,color:header,padding:const EdgeInsets.symmetric(horizontal:10),alignment:Alignment.centerLeft,child:const Text('Grupos',style:TextStyle(color:Colors.white,fontSize:16,fontWeight:FontWeight.bold))),
          const SizedBox(height:4),Expanded(child:ListView.builder(padding:const EdgeInsets.symmetric(horizontal:5),controller:_verticalGroupsScroll,itemExtent:_verticalGroupExtent,itemCount:groupKeys.length,cacheExtent:_verticalGroupExtent*2,addAutomaticKeepAlives:false,itemBuilder:(_,i){
            final g=groupKeys[i], p=_groupParts(g); final isHeader=p!=null&&p[1]==null; final focused=_verticalColumn==-1&&g==_verticalGroupFocus; final fg=focused?const Color(0xFF10151D):Colors.white;
            return Container(margin:const EdgeInsets.only(bottom:2),padding:EdgeInsets.only(left:p!=null&&!isHeader?20:8,right:8),decoration:BoxDecoration(color:focused?(_editingGroupOrder?blue:const Color(0xFFE3EEFF)):g==key?const Color(0xFF39485B):Colors.transparent,borderRadius:BorderRadius.circular(6)),child:Row(children:[
              if(isHeader) Icon(_expandedSources.contains(p![0])?Icons.expand_more:Icons.chevron_right,color:fg,size:17) else if(g=='Favoritos') Icon(Icons.star_border,color:fg,size:16) else if(g=='Todos') Icon(Icons.list,color:fg,size:16),
              const SizedBox(width:6),Expanded(child:Text(_groupLabel(g),maxLines:1,overflow:TextOverflow.ellipsis,style:TextStyle(color:fg,fontSize:14,fontWeight:isHeader?FontWeight.bold:FontWeight.normal))),
              if(_editingGroupOrder&&focused&&_groupOrderPicked)Icon(Icons.swap_vert,color:fg,size:20),
            ]));
          })),const SizedBox(height:4),
        ])));
        final menuPanel = SizedBox(width:menuWidth,child:panel(Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
          Container(height:headerHeight,color:header,padding:const EdgeInsets.symmetric(horizontal:10),alignment:Alignment.centerLeft,child:const Text('IPTV',style:TextStyle(color:Colors.white,fontSize:16,fontWeight:FontWeight.bold))),
          const SizedBox(height:4),
          Expanded(child:ListView.builder(padding:const EdgeInsets.symmetric(horizontal:5),itemExtent:_verticalGroupExtent,itemCount:_visibleMenuIndices.length,itemBuilder:(_,row){
            final i=_visibleMenuIndices[row];
            final focused=_verticalColumn==-2&&i==_menuIndex,fg=focused?const Color(0xFF10151D):Colors.white;
            return Container(margin:const EdgeInsets.only(bottom:2),padding:const EdgeInsets.symmetric(horizontal:8),decoration:BoxDecoration(color:focused?const Color(0xFFE3EEFF):Colors.transparent,borderRadius:BorderRadius.circular(6)),child:Row(children:[Icon(_menuIcons[i],color:fg,size:18),const SizedBox(width:8),Expanded(child:Text(_menuLabels[i],maxLines:2,overflow:TextOverflow.ellipsis,style:TextStyle(color:fg,fontSize:14))),if(i==7&&_visionRecorder.recordingCount>0)Text('● ${_visionRecorder.recordingCount}',style:const TextStyle(color:Colors.redAccent,fontSize:12))]));
          })),
          if(_menuStatus.isNotEmpty) Padding(padding:const EdgeInsets.all(8),child:Text(_menuStatus,style:const TextStyle(color:muted,fontSize:11))),
        ])));
        return Row(crossAxisAlignment:CrossAxisAlignment.start,children:[
          SizedBox(width:movableWidth,height:constraints.maxHeight,child:ClipRect(child:Stack(children:[
            AnimatedPositioned(duration:const Duration(milliseconds:180),curve:Curves.easeOutCubic,left:_verticalColumn==-2?0:_verticalColumn==-1?-(menuWidth+10):-(menuWidth+10+groupWidth+10),top:0,bottom:0,width:menuWidth+10+groupWidth+10+movableWidth,child:Row(children:[
          menuPanel,const SizedBox(width:10),groupPanel,const SizedBox(width:10),
          SizedBox(width:leftWidth,child:panel(Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
            Container(height:headerHeight,color:header,padding:const EdgeInsets.symmetric(horizontal:10),alignment:Alignment.centerLeft,child:Text(groupLabel,maxLines:2,overflow:TextOverflow.ellipsis,style:const TextStyle(color:Colors.white,fontSize:15,fontWeight:FontWeight.bold))),
            const SizedBox(height:4),
            Expanded(child:_preparingCatalog ? const Center(child:Text('Preparando guía…',style:TextStyle(color:muted))) :
              rows.isEmpty ? const Center(child:Text('Sin canales',style:TextStyle(color:muted))) : ListView.builder(padding:const EdgeInsets.symmetric(horizontal:5),controller:_verticalChannelsScroll,itemExtent:_verticalChannelExtent,itemCount:rows.length,cacheExtent:_verticalChannelExtent*2,addAutomaticKeepAlives:false,itemBuilder:(_,i) {
                final index = rows[i], c = widget.channels[index];
                final chosen = index == _verticalSelected, focused = chosen && _verticalColumn == 0;
                final fg = focused ? const Color(0xFF10151D) : Colors.white;
                final live = currentFor(c);
                final h = _verticalChannelExtent;
                return Container(key:ValueKey(c.favoriteId),margin:const EdgeInsets.only(bottom:2),padding:const EdgeInsets.symmetric(horizontal:7),
                  decoration:BoxDecoration(color:focused?(_editingChannelOrder?blue:const Color(0xFFE3EEFF)):chosen?const Color(0xFF39485B):Colors.transparent,borderRadius:BorderRadius.circular(7)),
                  child:Row(children:[
                    logoFor(c,(h*.82).clamp(24.0,54.0).toDouble(),(h*.64).clamp(20.0,42.0).toDouble(),fg),
                    const SizedBox(width:7),Expanded(child:Column(mainAxisAlignment:MainAxisAlignment.center,crossAxisAlignment:CrossAxisAlignment.start,children:[
                      _IptvMarquee(text:'${i+1}  ${_name(c)}',active:focused,style:TextStyle(color:fg,fontSize:14,fontWeight:FontWeight.w600)),
                      if (live != null) ...[
                        EpgColorText(live.title,maxLines:1,overflow:TextOverflow.ellipsis,style:TextStyle(color:focused?const Color(0xFF34485E):blue,fontSize:12)),
                        const SizedBox(height:3),
                        LinearProgressIndicator(value:progress(live),minHeight:2,color:focused?const Color(0xFF307BD6):blue,backgroundColor:focused?Colors.black26:Colors.white24),
                      ],
                    ])),
                    if(_editingChannelOrder&&focused&&_channelOrderPicked)Icon(Icons.swap_vert,color:fg,size:20),
                    if(_associatedIds(c.favoriteId).length>1)const Icon(Icons.link,color:Color(0xFF90CAF9),size:15),
                    if (widget.isFavorite(c)) const Padding(padding:EdgeInsets.only(left:3),child:Icon(Icons.star,color:Colors.amber,size:12)),
                    if (index == _channelIndex) Icon(Icons.play_arrow,color:fg,size:15),
                  ]));
              })),
            const SizedBox(height:4),
          ]))),
          const SizedBox(width:10),
          SizedBox(width:programmeWidth,child:panel(Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
            Container(height:headerHeight,color:header,padding:const EdgeInsets.symmetric(horizontal:9),child:Row(children:[
              logoFor(focusedChannel,headerHeight*.85,headerHeight*.75,Colors.white),
              const SizedBox(width:8),Expanded(child:Column(mainAxisAlignment:MainAxisAlignment.center,crossAxisAlignment:CrossAxisAlignment.start,children:[
                Text(_name(focusedChannel),maxLines:1,overflow:TextOverflow.ellipsis,style:const TextStyle(color:Colors.white,fontSize:16,fontWeight:FontWeight.bold)),
                Text([focusedChannel.sourceName,focusedChannel.group].where((v)=>v.isNotEmpty).join(' • '),maxLines:1,overflow:TextOverflow.ellipsis,style:const TextStyle(color:muted,fontSize:12)),
              ])),
            ])),
            const SizedBox(height:4),
            Expanded(child:programmes.isEmpty?const Center(child:Text('Sin programación',style:TextStyle(color:muted))):
              ListView.builder(padding:const EdgeInsets.symmetric(horizontal:5),controller:_verticalProgrammesScroll,itemExtent:_verticalProgrammeExtent,itemCount:programmeRows.length,cacheExtent:_verticalProgrammeExtent*2,addAutomaticKeepAlives:false,itemBuilder:(_,row) {
                final i = programmeRows[row];
                if (i == null) { final next = programmeRows[row+1]!; return Padding(padding:const EdgeInsets.symmetric(horizontal:7),child:Align(alignment:Alignment.centerLeft,child:Text(dayLabel(programmes[next].start),maxLines:1,overflow:TextOverflow.ellipsis,style:const TextStyle(color:blue,fontSize:14,fontWeight:FontWeight.bold)))); }
                final p = programmes[i], chosen = i == _verticalProgrammeIndex, focused = chosen && _verticalColumn == 1;
                final live = !now.isBefore(p.start) && now.isBefore(p.stop);
                final fg = focused?const Color(0xFF10151D):live?blue:Colors.white;
                return Container(margin:const EdgeInsets.only(bottom:2),padding:const EdgeInsets.symmetric(horizontal:7),
                  decoration:BoxDecoration(color:focused?const Color(0xFFE3EEFF):chosen?const Color(0xFF39485B):Colors.transparent,borderRadius:BorderRadius.circular(6)),
                  child:Row(children:[
                    SizedBox(width:50,child:Text(_clock(p.start),style:TextStyle(color:fg,fontSize:13))),
                    Expanded(child:EpgColorText(p.title,maxLines:1,overflow:TextOverflow.ellipsis,style:TextStyle(color:fg,fontSize:14,fontWeight:focused?FontWeight.w600:FontWeight.normal))),
                    _recordingMark(widget.channels[_verticalSelected],p),
                    if(_reminders.containsKey(_reminderId(widget.channels[_verticalSelected],p)))const Icon(Icons.notifications,color:Colors.amber,size:14),
                    if (live) Icon(Icons.play_arrow,color:fg,size:13),
                  ]));
              })),
            const SizedBox(height:4),
          ]))),
          ])),
          if (_settingsOpen) Positioned.fill(child:_iptvSettingsPanel()),
          ]))),
          const SizedBox(width:12),
          SizedBox(width:rightWidth,child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
            if (_showGuidePreview) SizedBox(height:video.height) else if (selected!=null && selected.poster.startsWith('http')) SizedBox(height:(constraints.maxHeight*.48).clamp(1.0,constraints.maxHeight).toDouble(),width:rightWidth,child:Padding(padding:const EdgeInsets.all(3),child:ClipRRect(borderRadius:BorderRadius.circular(9),child:Image.network(selected.poster,cacheHeight:512,fit:BoxFit.contain,errorBuilder:(_,__,___)=>const SizedBox.shrink())))),
            const SizedBox(height:10),
            Expanded(child:DecoratedBox(decoration:BoxDecoration(color:surface,borderRadius:BorderRadius.circular(9),border:Border.all(color:_verticalColumn==2?blue:Colors.transparent,width:2)),child:Padding(padding:const EdgeInsets.all(10),child:selected==null?const Center(child:Text('Sin programación',style:TextStyle(color:muted))):Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
              EpgColorText(selected.title,maxLines:2,overflow:TextOverflow.ellipsis,style:const TextStyle(color:Colors.white,fontSize:17,fontWeight:FontWeight.bold)),
              const SizedBox(height:5),
              Row(children:[
                Text('${_clock(selected.start)} – ${_clock(selected.stop)}',style:const TextStyle(color:muted,fontSize:12)),
                if (!now.isBefore(selected.start)&&now.isBefore(selected.stop)) ...[
                  const SizedBox(width:7),Expanded(child:LinearProgressIndicator(value:progress(selected),minHeight:3,color:blue,backgroundColor:Colors.white24)),
                  const SizedBox(width:7),Text('${selected.stop.difference(now).inMinutes} min',style:const TextStyle(color:muted,fontSize:12)),
                ],
              ]),
              if (selected.subtitle.isNotEmpty) Padding(padding: const EdgeInsets.only(top: 4), child: EpgColorText(selected.subtitle, maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(color: Colors.white70, fontSize: 12))),
              const SizedBox(height:8),
              Expanded(child:LayoutBuilder(builder:(_,c) => Row(crossAxisAlignment:CrossAxisAlignment.start,children:[
                if (_showGuidePreview && selected.poster.startsWith('http') && c.maxWidth>=170 && c.maxHeight>=65 && !_fastScroll) ...[
                  SizedBox(width:(c.maxWidth*.29).clamp(40.0,112.0).toDouble(),height:c.maxHeight,child:ClipRRect(borderRadius:BorderRadius.circular(6),child:Image.network(selected.poster,cacheHeight:256,fit:BoxFit.contain,alignment:Alignment.topCenter,errorBuilder:(_,__,___)=>const SizedBox.shrink()))),
                  const SizedBox(width:9),
                ],
                Expanded(child:Scrollbar(controller:_verticalSynopsisScroll,thumbVisibility:_verticalColumn==2,child:SingleChildScrollView(controller:_verticalSynopsisScroll,padding:const EdgeInsets.only(right:8),child:EpgColorText(selected.displayDescription,style:const TextStyle(color:Colors.white,fontSize:14,height:1.22))))),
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
        Expanded(child: EpgColorText(p?.title ?? _name(channel), maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 17, fontWeight: FontWeight.bold))),
        if (widget.isFavorite(channel)) const Icon(Icons.star, color: Colors.amber, size: 20),
      ]),
      const SizedBox(height: 5),
      Row(children: [
        if (p != null) Text('${_clock(p.start)} – ${_clock(p.stop)}', style: const TextStyle(color: Colors.white70, fontSize: 14)),
        if (live) ...[
          const SizedBox(width: 10),
          SizedBox(width: 45, child: LinearProgressIndicator(value: progress, color: const Color(0xFF90CAF9), backgroundColor: Colors.white24)),
          const SizedBox(width: 8),
          Text('${p!.stop.difference(now).inMinutes} min', style: const TextStyle(color: Colors.white70)),
        ],
        const Spacer(),
        Flexible(child: Text([channel.sourceName, channel.group].where((v) => v.isNotEmpty).join(' - '), maxLines: 1, overflow: TextOverflow.ellipsis, textAlign: TextAlign.right, style: const TextStyle(color: Colors.white70, fontSize: 12))),
      ]),
      if (p != null && p.subtitle.isNotEmpty) EpgColorText(p.subtitle, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(color: Colors.white70, fontSize: 12)),
      const SizedBox(height: 7),
      Expanded(child: EpgColorText(p?.displayDescription ?? '', maxLines: 6, overflow: TextOverflow.ellipsis, style: const TextStyle(color: Colors.white70, fontSize: 14))),
    ]);
    if (!includePoster || poster.isEmpty || _fastScroll || !poster.startsWith('http')) return details;
    return Row(children: [Expanded(child: details), const SizedBox(width: 12), SizedBox(width: 108, height: 162, child: ClipRRect(borderRadius: BorderRadius.circular(9), child: Image.network(poster, cacheHeight: 324, fit: BoxFit.contain, errorBuilder: (_, _, _) => const SizedBox.shrink())))]);
  }

  Widget _gridPoster() {
    final c=widget.channels[_highlightIndex];
    final poster=(_selectedProgramme ?? (_guide[widget.epgId(c)]??const <_Programme>[]).where(_isOnAir).firstOrNull)?.poster??'';
    return poster.startsWith('http')&&!_fastScroll?Image.network(poster,cacheHeight:324,fit:BoxFit.contain,errorBuilder:(_,__,___)=>const SizedBox.shrink()):const SizedBox.shrink();
  }

  Widget _groupTile(int index, Color focus, Color surface) {
    final key = _groups[index], p = _groupParts(key);
    final header = p != null && p[1] == null;
    final selected = index == _groupIndex;
    final fg = selected ? Colors.black : Colors.white;
    return Container(height: 36, margin: const EdgeInsets.only(bottom: 2), padding: EdgeInsets.only(left: p != null && !header ? 20 : 9, right: 6),
      decoration: BoxDecoration(color: selected ? focus : header ? const Color(0xFF343A45) : surface, borderRadius: BorderRadius.circular(7)),
      child: Row(children: [
        if (key == 'Favoritos') Icon(Icons.star, size: 16, color: selected ? Colors.black : Colors.amber),
        if (header) Icon(_expandedSources.contains(p[0]) ? Icons.expand_more : Icons.chevron_right, size: 17, color: fg),
        if (header || key == 'Favoritos') const SizedBox(width: 5),
        Expanded(child: Text(_groupLabel(key), maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(color: fg, fontSize: 13, fontWeight: header ? FontWeight.bold : FontWeight.normal))),
        if(_editingGroupOrder&&selected&&_groupOrderPicked)Icon(Icons.swap_vert,color:fg,size:20),
      ]));
  }

  Widget _previewGuide() {
    if (_preparingCatalog) return const Center(child: Column(mainAxisSize: MainAxisSize.min, children: [CircularProgressIndicator(), SizedBox(height: 12), Text('Preparando guía…', style: TextStyle(color: Colors.white70))]));
    if (_catalogError != null && !_menuOpen && !_settingsOpen) return Center(child: Text(_catalogError!, style: const TextStyle(color: Colors.white70)));
    final now = DateTime.now(), start = _windowStart;
    final end = start.add(const Duration(hours: 2));
    final rows = _visibleIndices;
    const surface = Color(0xFF242A36), focus = Color(0xFF90CAF9);
    Widget side(double width,bool shown,Widget child) => TweenAnimationBuilder<double>(
      tween:Tween<double>(end:shown?width:0),duration:const Duration(milliseconds:180),curve:Curves.easeOutCubic,
      builder:(_,value,content)=>SizedBox(width:value,child:ClipRect(child:OverflowBox(alignment:Alignment.centerRight,minWidth:width,maxWidth:width,child:content))),child:child);
    final groupIndices=_visibleGroupIndices.where((i)=>i>=2).toList();
    return Row(children:[
      side(236,_menuOpen||_settingsOpen,Row(children:[_iptvMenu(),const SizedBox(width:12)])),
      side(180,_groupFocus&&!_menuOpen&&!_settingsOpen,Row(children:[
        SizedBox(width:170,child:Column(children:[
          _groupTile(1,focus,surface),
          if(_showAllGroups)_groupTile(0,focus,surface),
          Expanded(child:ListView.builder(controller:_groupScroll,itemExtent:38,itemCount:groupIndices.length,itemBuilder:(_,i)=>_groupTile(groupIndices[i],focus,surface))),
        ])),const SizedBox(width:10),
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
            SizedBox(width: channelWidth, child: Text('${_dateLabel(now)} ${_clock(now)}', style: const TextStyle(color: Color(0xFF90CAF9), fontWeight: FontWeight.bold))),
            for (var i = 0; i < 4; i++) SizedBox(width: width / 4, child: Text(_slotLabel(start.add(Duration(minutes: 30 * i))), maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(color: Colors.white70))),
          ])),
          Expanded(child: rows.isEmpty ? const Center(child: Text('No hay canales en este grupo', style: TextStyle(color: Colors.white))) :
            ListView.builder(controller: _previewScroll, itemExtent: 54, cacheExtent: 108, addAutomaticKeepAlives: false, itemCount: rows.length, itemBuilder: (_, row) {
              final i = rows[row], channel = widget.channels[i];
              final focused = !_menuOpen && !_groupFocus && i == _highlightIndex;
              final programmes = _programmes(i);
              final channelFocused = focused && !_inProgrammes;
              return Row(key:ValueKey(channel.favoriteId),children: [
                Container(width: channelWidth, margin: const EdgeInsets.symmetric(vertical: 2), padding: const EdgeInsets.all(6),
                  decoration:_editingChannelOrder&&focused?BoxDecoration(color:const Color(0xFF30465B),border:Border.all(color:focus),borderRadius:BorderRadius.circular(6)):null,
                  child: Row(children: [
                    SizedBox(width: 28, child: Text('${row+1}', style: TextStyle(color: channelFocused ? const Color(0xFF2196F3) : (_tuned && i == _channelIndex ? focus : Colors.white70)))),
                    SizedBox(width: 42, height: 30, child: _logo(channel).isEmpty ? Icon(Icons.tv, color: channelFocused ? const Color(0xFF2196F3) : Colors.white) : Image.network(_logo(channel), cacheWidth: 128, fit: BoxFit.contain, errorBuilder: (_, _, _) => Icon(Icons.tv, color: channelFocused ? const Color(0xFF2196F3) : Colors.white))),
                    const SizedBox(width: 7),
                    Expanded(child:_IptvMarquee(text:_name(channel),active:focused,style:TextStyle(color:channelFocused?const Color(0xFF2196F3):Colors.white,fontSize:13))),
                    if(_editingChannelOrder&&focused&&_channelOrderPicked)Icon(Icons.swap_vert,color:focus,size:20),
                    if(_associatedIds(channel.favoriteId).length>1)const Icon(Icons.link,color:Color(0xFF90CAF9),size:15),
                    if (_tuned && i == _channelIndex) Icon(Icons.play_arrow, color: channelFocused ? const Color(0xFF2196F3) : focus, size: 15),
                    if (widget.isFavorite(channel)) const Icon(Icons.star, color: Colors.amber, size: 14),
                  ])),
                SizedBox(width: width, child: Stack(fit: StackFit.expand, children: [
                  if (programmes.isEmpty) Container(margin: const EdgeInsets.all(2), alignment: Alignment.centerLeft, padding: const EdgeInsets.all(8),
                    decoration: BoxDecoration(color: focused && _inProgrammes ? focus : surface, borderRadius: BorderRadius.circular(6)), child: Text('Sin programación', style: TextStyle(color: focused ? Colors.black : Colors.white70))),
                  for (var j = 0; j < programmes.length; j++)
                    if (x(programmes[j].stop) - x(programmes[j].start) > 3) Positioned(left: x(programmes[j].start), width: x(programmes[j].stop) - x(programmes[j].start), top: 2, bottom: 2,
                      child: Container(margin: const EdgeInsets.symmetric(horizontal: 2), padding: const EdgeInsets.all(4),
                        decoration: BoxDecoration(color: _editingChannelOrder&&focused&&_channelOrderPicked?const Color(0xFF30465B):focused && _inProgrammes && _programmeIndex == j ? focus : (!now.isBefore(programmes[j].start) && now.isBefore(programmes[j].stop) ? const Color(0xFF656565) : surface),
                          border: Border.all(color: const Color(0xFF485467)), borderRadius: BorderRadius.horizontal(left: programmes[j].start.isBefore(start) ? Radius.zero : const Radius.circular(6), right: programmes[j].stop.isAfter(end) ? Radius.zero : const Radius.circular(6))),
                        child: Align(alignment: Alignment.centerLeft, child: EpgColorText((_visionRecorder.marker(channel,programmes[j])=='rec'?'🔴 ':_visionRecorder.marker(channel,programmes[j])=='scheduled'?'◷ ':'')+(_reminders.containsKey(_reminderId(channel,programmes[j]))?'🔔 ':'')+programmes[j].title, maxLines: 2, overflow: TextOverflow.ellipsis,
                          style: TextStyle(color: focused && _inProgrammes && _programmeIndex == j ? Colors.black : Colors.white, fontSize: 12))))),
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
                      if (w <= 3) return const SizedBox.shrink();
                      return Positioned(left: x(left), width: w, top: 2, bottom: 2,
                        child: Container(margin: const EdgeInsets.symmetric(horizontal: 2), padding: const EdgeInsets.all(4),
                          decoration: BoxDecoration(color: focus, borderRadius: BorderRadius.circular(6)),
                          alignment: Alignment.centerLeft, child: const Text('Sin programación', maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(color: Colors.black, fontSize: 12))));
                    }),
                  if (!now.isBefore(start) && now.isBefore(end)) Positioned(left: x(now), top: 0, bottom: 0, child: IgnorePointer(child: Container(width: 2, color: focus.withAlpha(160)))),
                ])),
              ]);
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
    Widget sourceText()=>Text(sourceLabel,maxLines:1,overflow:TextOverflow.ellipsis,textAlign:TextAlign.right,style:const TextStyle(color:Colors.white70,fontSize:12));
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(color: const Color(0xFF10151D).withAlpha((_bannerOpacity*255/100).round()), borderRadius: BorderRadius.circular(14)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
        if (current != null) ...[
          Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            if (_showBannerPoster && poster.startsWith('http')) ...[
              ClipRRect(borderRadius: BorderRadius.circular(7), child: Image.network(poster, width: 96, height: 144, cacheHeight: 288, fit: BoxFit.contain, errorBuilder: (_, _, _) => const SizedBox.shrink())),
              const SizedBox(width: 16),
            ],
            Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
              Row(crossAxisAlignment:CrossAxisAlignment.start,children:[if(index>0)const Padding(padding:EdgeInsets.only(right:6),child:Icon(Icons.chevron_left,color:Color(0xFF90CAF9))),Expanded(child:EpgColorText(current.title, maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(color: Colors.white, fontSize: 19, fontWeight: FontWeight.bold))),if(index>=0&&index+1<entries.length)const Padding(padding:EdgeInsets.only(left:6),child:Icon(Icons.chevron_right,color:Color(0xFF90CAF9))),const SizedBox(width:12),Text(_clock(now),style:const TextStyle(color:Colors.white,fontSize:19,fontWeight:FontWeight.bold))]),
              const SizedBox(height: 5),
              if (live) Text('En emisión · Quedan $remaining min', maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(color: Colors.white70, fontSize: 14)),
              Row(children:[
                Expanded(flex:3,child:current.subtitle.isEmpty?const SizedBox.shrink():EpgColorText(current.subtitle,maxLines:2,overflow:TextOverflow.ellipsis,style:const TextStyle(color:Colors.white70,fontSize:13))),
                const SizedBox(width:12),
                Flexible(flex:2,child:Align(alignment:Alignment.centerRight,child:sourceText())),
              ]),
              if (current.displayDescription.isNotEmpty) ...[
                const SizedBox(height: 8),
                EpgColorText(current.displayDescription, maxLines: 4, overflow: TextOverflow.ellipsis, style: const TextStyle(color: Colors.white, fontSize: 14)),
              ],
              if (next != null) Padding(padding: const EdgeInsets.only(top: 8), child: EpgColorText('A continuación · ${_clock(next.start)} · ${next.title}', maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(color: Colors.white70, fontSize: 13))),
            ])),
          ]),
        ] else ...[
          const SizedBox(height: 6),
          Row(children:[const Expanded(child:Text('Sin programación',style:TextStyle(color:Colors.white70,fontSize:14))),Expanded(child:sourceText()),const SizedBox(width:12),Text(_clock(now),style:const TextStyle(color:Colors.white,fontSize:19,fontWeight:FontWeight.bold))]),
          if (next != null) Padding(padding: const EdgeInsets.only(top: 8), child: EpgColorText('A continuación · ${_clock(next.start)} · ${next.title}', maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(color: Colors.white70))),
        ],
        const SizedBox(height: 12),
        Row(crossAxisAlignment: CrossAxisAlignment.center, children: [
          SizedBox(width: 96, height: 64, child: logo.isEmpty ? const Icon(Icons.tv, color: Colors.white, size: 36) : Image.network(logo, cacheWidth: 240, fit: BoxFit.contain, errorBuilder: (_, _, _) => const Icon(Icons.tv, color: Colors.white, size: 36))),
          const SizedBox(width: 16),
          Expanded(child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [
              SizedBox(width:58,child:Text(current==null?'':_clock(current.start),style:const TextStyle(color:Colors.white70,fontSize:14))),
              Expanded(child:Row(mainAxisAlignment:MainAxisAlignment.center,children:[
                Flexible(child:Text('$number · ${_name(channel)}',maxLines:1,overflow:TextOverflow.ellipsis,style:const TextStyle(color:Colors.white,fontSize:21,fontWeight:FontWeight.bold))),
                if(_bannerIndex==_channelIndex&&_associatedIds(channel.favoriteId).length>1&&_playingSource.favoriteId!=_associatedIds(channel.favoriteId).first)...[const SizedBox(width:8),const Icon(Icons.link,color:Color(0xFF90CAF9),size:21)],
                if (widget.isFavorite(channel)) ...[const SizedBox(width:8),const Icon(Icons.star,color:Colors.amber,size:22)],
                if(_showBannerTechnical&&_bannerIndex==_channelIndex&&_compactTechnical.isNotEmpty)...[const SizedBox(width:12),Text(_compactTechnical,style:const TextStyle(color:Colors.white70,fontSize:13))],
              ])),
              SizedBox(width:58,child:Text(current==null?'':_clock(current.stop),textAlign:TextAlign.right,style:const TextStyle(color:Colors.white70,fontSize:14))),
            ]),
            if (current != null) ...[
              const SizedBox(height: 8),
              ClipRRect(borderRadius: BorderRadius.circular(4), child: LinearProgressIndicator(value: progress, minHeight: 6, color: const Color(0xFF90CAF9), backgroundColor: Colors.white24)),
            ],
          ])),
        ]),
        if (_technicalVisible && _technical.isNotEmpty) Padding(padding: const EdgeInsets.only(top: 6), child: Text(_technical, style: const TextStyle(color: Colors.white70, fontSize: 12))),
      ]),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (widget.settingsOnly) return _standaloneSettings();
    if(_recordingPlayback)return PopScope(canPop:false,child:Scaffold(backgroundColor:Colors.transparent,body:_associationPlayer==null?const ColoredBox(color:Colors.black):Video(player:_associationPlayer!)));
    final verticalVideo = _verticalVideoRect(MediaQuery.sizeOf(context));
    return PopScope(
    canPop: _exiting,
    onPopInvokedWithResult: (didPop, _) { if (!didPop && !_exiting && !_dialogBusy && _backHold == null) _backShort(); },
    child: Scaffold(
      backgroundColor: Colors.transparent,
      body: Focus(focusNode: _playerFocus, autofocus: true, onKeyEvent: (_, event) {
        final key = event.logicalKey;
        _lastInteraction = DateTime.now();
        if (_zooming || _applyingLists) return KeyEventResult.handled;
        if (_dialogBusy) return KeyEventResult.ignored;
        if(!_preview&&!_verticalGuide&&!_settingsOpen&&!_showChannels){final ts=_tsKey(event);if(ts!=null)return ts;}
        if(_editingGroupOrder)return _groupOrderKey(event);
        if(_editingChannelOrder)return _channelOrderKey(event);
        if (event is KeyUpEvent && (key == LogicalKeyboardKey.goBack || key == LogicalKeyboardKey.escape || key == LogicalKeyboardKey.browserBack) && _backHold == null) return KeyEventResult.handled;
        if (key == LogicalKeyboardKey.goBack || key == LogicalKeyboardKey.escape || key == LogicalKeyboardKey.browserBack) {
          if (event is KeyDownEvent) { _backLong = false; _backHold?.cancel(); _backHold = Timer(const Duration(milliseconds: 450), () { _backLong = true; unawaited(_exitIptv()); }); }
          if (event is KeyUpEvent) { _backHold?.cancel(); _backHold = null; if (!_backLong) _backShort(); }
          return KeyEventResult.handled;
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
        if (_preview && key == LogicalKeyboardKey.arrowLeft) {
          if (event is KeyDownEvent) { _leftLong = false; _leftHold?.cancel(); _leftHold = Timer(const Duration(milliseconds: 400), () { if (mounted) setState(() { _leftLong = true; if (!_groupFocus) { _inProgrammes = true; _stepProgramme(-1); } }); }); }
          if (event is KeyUpEvent) { _leftHold?.cancel(); _leftHold = null; if (!_leftLong) { if (_groupFocus) { setState(() { _menuOpen = true; _menuStatus = ''; }); } else if (!_inProgrammes) { setState(() => _groupFocus = true); _scrollGroup(); } else if (_onCurrentProgramme) { setState(() => _groupFocus = true); _scrollGroup(); } else { setState(() => _stepProgramme(-1)); } } }
          return KeyEventResult.handled;
        }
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
        if (event is! KeyDownEvent) return KeyEventResult.ignored;
        if (_preview) {
          if (key == LogicalKeyboardKey.arrowUp || key == LogicalKeyboardKey.arrowDown) {
            final delta = key == LogicalKeyboardKey.arrowDown ? 1 : -1;
            if (_groupFocus) { _selectGroup(_groupIndex + delta); } else { _moveRow(delta); }
            return KeyEventResult.handled;
          }
          if (key == LogicalKeyboardKey.select || key == LogicalKeyboardKey.enter) { unawaited(_confirmGuide()); return KeyEventResult.handled; }
          if (key == LogicalKeyboardKey.arrowRight) {
            setState(() {
              if (_groupFocus) { if (_visibleIndices.isNotEmpty) { _groupFocus = false; _inProgrammes = true; _programmeIndex = -1; _stepProgramme(0); } }
              else { if (!_inProgrammes) { _inProgrammes=true; _stepProgramme(0); } else { _stepProgramme(1); } }
            });
            return KeyEventResult.handled;
          }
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
        if (key == LogicalKeyboardKey.select || key == LogicalKeyboardKey.enter) {
          if (_showName && !_showChannels) {
            final target = _bannerIndex;
            if (target != _channelIndex) unawaited(_switchChannel(target));
            return KeyEventResult.handled;
          }
          setState(() { _technicalVisible = false; if (_bannerSeconds == 0 && _showName && _bannerProgramme == null) { _showName = false; } else { _showName = true; } _bannerProgramme = null; _bannerChannelId=null; });
          _hideLater();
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
        if (_verticalGuide && !_showGuidePreview) const Positioned.fill(child:ColoredBox(color:Color(0xFF10151D))),
        if (_verticalGuide) Positioned.fill(child:_verticalGuidePanel(verticalVideo)),
        if (_zooming && _zoomRect != null) Positioned.fill(child: IgnorePointer(child: CustomPaint(painter: _ZoomAperture(_zoomRect!)))),
        if (_preview && !_zooming) const Positioned(left: 0, right: 0, top: 0, height: 16, child: ColoredBox(color: Color(0xFF10151D))),
        if (_preview && !_zooming) const Positioned(right: 0, left: 308, top: 16, height: 162, child: ColoredBox(color: Color(0xFF10151D))),
        if (_preview && !_zooming) const Positioned(left: 0, width: 20, top: 16, height: 162, child: ColoredBox(color: Color(0xFF10151D))),
        if (_preview && !_zooming) const Positioned(left: 0, right: 0, top: 178, bottom: 0, child: ColoredBox(color: Color(0xFF10151D))),
        if (_preview && !_showGuidePreview && !_zooming) Positioned(left:20,top:16,width:288,height:162,child:ColoredBox(color:const Color(0xFF10151D),child:_gridPoster())),
        if (_preview && _showGuidePreview && !_tuned) const Positioned(left: 20, width: 288, top: 16, height: 162, child: ColoredBox(color: Color(0xFF242A36), child: Center(child: Text('Selecciona un canal', style: TextStyle(color: Colors.white70))))),
        if (_preview && !_zooming) Positioned(left: 328, right: 20, top: 16, height: 162, child: DefaultTextStyle.merge(style: const TextStyle(color: Colors.white), child: _previewDetails(includePoster:_showGuidePreview))),
        if (_preview && !_zooming) Positioned(left: 20, right: 20, top: 184, bottom: 20, child: _previewGuide()),
        if (_player != null) Positioned(
          key: const ValueKey('vision-iptv-video'),
          top: _verticalGuide ? verticalVideo.top : _zoomRect?.top ?? (_preview ? 16 : 0), right: _zoomRect != null || _smallVideo ? null : 0,
          left: _verticalGuide ? verticalVideo.left : _zoomRect?.left ?? (_preview ? 20 : 0), bottom: _zoomRect != null || _smallVideo ? null : 0,
          width: _verticalGuide ? verticalVideo.width : _zoomRect?.width ?? (_preview ? 288 : null), height: _verticalGuide ? verticalVideo.height : _zoomRect?.height ?? (_preview ? 162 : null),
          child: SizedBox(key: _videoKey, child: Opacity(opacity: !_showGuidePreview && _smallVideo && !_zooming ? 0 : 1, child: Video(player: _player!)))),
        if (_preview && _showGuidePreview && !_zooming) const Positioned(left: 20, top: 16, width: 288, height: 162, child: IgnorePointer(child: CustomPaint(painter: _PreviewCornerMask()))),
        if (_verticalGuide && _showGuidePreview) Positioned.fromRect(rect:verticalVideo,child:const IgnorePointer(child:CustomPaint(painter:_PreviewCornerMask()))),
        if ((_showGuidePreview || !_smallVideo) && _showLoadingIndicator && _tuned && !_ready && !_failed && (_smallVideo || _autoFirstReady!=null)) Positioned(
          top: _verticalGuide ? verticalVideo.top + verticalVideo.height/2-14 : _preview ? 70 : 0, right: _smallVideo ? null : 0,
          left: _verticalGuide ? verticalVideo.left + verticalVideo.width/2-14 : _preview ? 140 : 0, bottom: _smallVideo ? null : 0,
          child: const Center(child: CircularProgressIndicator())),
        if(!_smallVideo&&!_settingsOpen&&_visionRecorder.recordingCount>0)Positioned(top:20,right:24,child:Material(color:const Color(0xCC10151D),borderRadius:BorderRadius.circular(6),child:const Padding(padding:EdgeInsets.symmetric(horizontal:10,vertical:6),child:Text('● REC',style:TextStyle(color:Colors.redAccent,fontWeight:FontWeight.bold))))),
        if(_recNotices.isNotEmpty&&!_settingsOpen)Positioned(top:54,right:24,child:_recordingNotice()),
        if(_sourceNotice.isNotEmpty&&!_settingsOpen)Positioned(top:24,right:24,child:Material(color:const Color(0xDD10151D),borderRadius:BorderRadius.circular(8),child:Padding(padding:const EdgeInsets.all(12),child:Text(_sourceNotice,style:const TextStyle(color:Colors.white))))),
        if (_failed && (_showGuidePreview || !_smallVideo)) Positioned(top: _verticalGuide ? verticalVideo.top + 12 : _preview ? 70 : 0, right: _verticalGuide ? 20 : _preview ? null : 0,
          left: _verticalGuide ? verticalVideo.left : _preview ? 20 : 0, bottom: _smallVideo ? null : 0,
          child: const Center(child: Text('No se pudo reproducir el canal.'))),
        if(_tsBuffer!=null&&_tsPanel&&!_preview&&!_verticalGuide)Positioned(left:24,right:24,bottom:24,child:_tsOverlay()),
        if(_tsBuffer==null&&_tsMessage.isNotEmpty&&!_preview&&!_verticalGuide)Positioned(left:24,right:24,bottom:24,child:Center(child:Text(_tsMessage,style:const TextStyle(color:Colors.amber)))),
        if (_tsBuffer==null && !_preview && !_verticalGuide && _showName && !_showChannels) Positioned(left: 24, right: 24, bottom: 24, child: _infoBanner()),
        if ((_preview || _verticalGuide) && _technicalVisible && _showName) Positioned(left: 20, bottom: 20, right: 20, child: ColoredBox(color: Colors.black87, child: Padding(padding: const EdgeInsets.all(12), child: Text(_technical, style: const TextStyle(color: Colors.white))))),
        if (_showChannels) Align(alignment: Alignment.centerLeft, child: SizedBox(
          width: 340,
          child: ColoredBox(color: const Color(0xEB000000),
            child: SafeArea(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              const Padding(padding: EdgeInsets.all(16), child: Text('Canales IPTV', style: TextStyle(color: Colors.white, fontSize: 22))),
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
                    color: focused ? Colors.blue.shade700 : Colors.transparent,
                    padding: const EdgeInsets.symmetric(horizontal: 12),
                    child: Row(children: [
                      SizedBox(width: 32, child: Text('${_channelNumber(index)}', style: const TextStyle(color: Colors.white70))),
                      SizedBox(width: 40, height: 32, child: _logo(channel).isEmpty
                        ? const Icon(Icons.tv, color: Colors.white70)
                        : Image.network(_logo(channel), cacheWidth: 128, fit: BoxFit.contain, errorBuilder: (_, _, _) => const Icon(Icons.tv, color: Colors.white70))),
                      const SizedBox(width: 10),
                      Expanded(child: Text(_name(channel), maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(color: Colors.white))),
                      if (current) const Icon(Icons.play_arrow, color: Colors.white),
                    ]),
                  );
                },
              )),
              const Padding(padding: EdgeInsets.all(12), child: Text('OK: sintonizar · Atrás: cerrar', style: TextStyle(color: Colors.white70))),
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
    canvas.drawPath(Path.combine(PathOperation.difference, outside, inside), Paint()..color = const Color(0xFF10151D));
  }
  @override
  bool shouldRepaint(covariant _PreviewCornerMask oldDelegate) => false;
}

class _ZoomAperture extends CustomPainter {
  const _ZoomAperture(this.rect);
  final Rect rect;
  @override
  void paint(Canvas canvas, Size size) {
    final outside = Path()..addRect(Offset.zero & size);
    final inside = Path()..addRect(rect);
    canvas.drawPath(Path.combine(PathOperation.difference, outside, inside), Paint()..color = const Color(0xFF10151D));
  }
  @override
  bool shouldRepaint(covariant _ZoomAperture oldDelegate) => oldDelegate.rect != rect;
}

class _EpgChannelPicker extends StatefulWidget {
  const _EpgChannelPicker({required this.title, required this.ids, required this.names, required this.selectedId});
  final String title, selectedId;
  final List<String> ids;
  final Map<String, String> names;
  @override
  State<_EpgChannelPicker> createState() => _EpgChannelPickerState();
}
class _EpgChannelPickerState extends State<_EpgChannelPicker> {
  final _search = FocusNode();
  final _results = FocusNode();
  final _scroll = ScrollController();
  int _index = 0;
  late final Map<String, String> _searchKeys = {for (final id in widget.ids) id: '${widget.names[id]} $id'.toLowerCase()};
  late List<String> _filtered = widget.ids;
  late final TextEditingController _queryController;
  @override
  void initState() {
    super.initState();
    final initial = widget.title.trim().split(RegExp(r'\s+')).take(3).join(' ');
    _queryController = TextEditingController(text: initial);
    _filtered = _matches(initial);
  }
  List<String> _matches(String query) {
    final terms = query.toLowerCase().trim().split(RegExp(r'\s+')).where((t) => t.isNotEmpty).toList();
    return terms.isEmpty ? widget.ids : widget.ids.where((id) => terms.every((term) => _searchKeys[id]!.contains(term))).toList();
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
  @override
  void dispose() { _queryController.dispose(); _search.dispose(); _results.dispose(); _scroll.dispose(); super.dispose(); }
  @override
  Widget build(BuildContext context) {
    final rows = _filtered;
    return AlertDialog(
      backgroundColor: const Color(0xFF1B202A), shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)), title: Text('Asignar EPG · ${widget.title}', style: const TextStyle(color: Colors.white, fontSize: 18, fontWeight: FontWeight.bold)),
      content: SizedBox(width: 500, height: (MediaQuery.sizeOf(context).height - 150).clamp(180.0, 420.0).toDouble(), child: Column(children: [
        Focus(onKeyEvent: (_, e) {
          if (e is KeyDownEvent && e.logicalKey == LogicalKeyboardKey.arrowDown) { _results.requestFocus(); return KeyEventResult.handled; }
          return KeyEventResult.ignored;
        }, child: TextField(controller: _queryController, focusNode: _search, style: const TextStyle(color: Colors.white, fontSize: 14),
          decoration: InputDecoration(prefixIcon: const Icon(Icons.search, color: Color(0xFF90CAF9)), hintText: 'Buscar canal EPG',
            filled: true, fillColor: const Color(0xFF242A36), isDense: true,
            enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(7), borderSide: BorderSide.none),
            focusedBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(7), borderSide: const BorderSide(color: Color(0xFF90CAF9))),
            suffixIcon: IconButton(onPressed: () { _queryController.clear(); _filter(''); }, icon: const Icon(Icons.clear, size: 18))),

          onSubmitted: (_) => _results.requestFocus(),
          onChanged: _filter)),
        Expanded(child: Focus(focusNode: _results, autofocus: true, onFocusChange: (_) => setState(() {}), onKeyEvent: (_, e) {
          final k = e.logicalKey;
          if (e is KeyDownEvent || e is KeyRepeatEvent) {
            if (k == LogicalKeyboardKey.arrowUp) { if (_index == 0) { _search.requestFocus(); } else { _move(-1); } return KeyEventResult.handled; }
            if (k == LogicalKeyboardKey.arrowDown) { _move(1); return KeyEventResult.handled; }
          }
          if (k == LogicalKeyboardKey.select || k == LogicalKeyboardKey.enter) {
            if (e is KeyUpEvent && rows.isNotEmpty) Navigator.pop(context, rows[_index]);
            return KeyEventResult.handled;
          }
          return KeyEventResult.ignored;
        }, child: ExcludeFocus(child: rows.isEmpty ? const Center(child: Text('No hay canales EPG disponibles')) : ListView.builder(
          controller: _scroll, itemExtent: 44, itemCount: rows.length, itemBuilder: (_, i) {
            final id = rows[i];
            final focused = _results.hasFocus && i == _index;
            final color = focused ? Colors.black : Colors.white;
            return GestureDetector(onTap: () => Navigator.pop(context, id), child: Container(
              margin: const EdgeInsets.only(bottom: 2), padding: const EdgeInsets.symmetric(horizontal: 9),
              decoration: BoxDecoration(color: focused ? const Color(0xFF90CAF9) : Colors.transparent, borderRadius: BorderRadius.circular(7)),
              child: Row(children: [
                Expanded(child: Column(mainAxisAlignment: MainAxisAlignment.center, crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(widget.names[id] ?? id, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(color: color, fontSize: 13)),
                  Text(id, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(color: focused ? Colors.black87 : Colors.white70, fontSize: 11)),
                ])),
                if (id == widget.selectedId) Icon(Icons.check, color: color, size: 17),
              ])));
          })))),
      ])),
      actions: [TextButton(style: _iptvDialogButtonStyle, onPressed: () => Navigator.pop(context), child: const Text('Cancelar')),
        TextButton(style: _iptvDialogButtonStyle, onPressed: () => Navigator.pop(context, ''), child: const Text('Restablecer automática'))],
    );
  }
}


List<String> _mergeIptvOrder(Iterable<String> preferred,Iterable<String> available){
  final all=available.toSet();
  return <String>{...preferred.where(all.contains),...all}.toList();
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
    final color=focused?Colors.black:Colors.white;
    final logo=widget.logos?[id]??'';
    return GestureDetector(onTap:(){setState((){_actions=false;_index=i;});_activate();},child:Container(
      margin:const EdgeInsets.only(bottom:4),padding:const EdgeInsets.symmetric(horizontal:10),
      decoration:BoxDecoration(color:focused?const Color(0xFF90CAF9):const Color(0xFF242A36),borderRadius:BorderRadius.circular(8)),
      child:Row(children:[
        if(_checks)Icon(_selected.contains(id)?Icons.check_box:Icons.check_box_outline_blank,color:color)else SizedBox(width:30,child:Text('${i+1}',style:TextStyle(color:color))),
        if(logo.isNotEmpty)...[const SizedBox(width:8),SizedBox(width:44,height:30,child:Image.network(logo,fit:BoxFit.contain,cacheWidth:128,errorBuilder:(_,__,___)=>const SizedBox.shrink()))],
        const SizedBox(width:8),Expanded(child:Text(widget.names[id],maxLines:1,overflow:TextOverflow.ellipsis,style:TextStyle(color:color,fontSize:14))),
        if(widget.linked?.contains(id)==true)Icon(Icons.link,color:focused?Colors.black:const Color(0xFF90CAF9),size:18),
        if(!_checks)Icon(focused&&_moving?Icons.swap_vert:Icons.drag_handle,color:color,size:18),
      ])));
  }
  @override Widget build(BuildContext context)=>Dialog(backgroundColor:const Color(0xFF1B202A),insetPadding:const EdgeInsets.all(16),shape:RoundedRectangleBorder(borderRadius:BorderRadius.circular(14)),child:SizedBox(width:680,height:(MediaQuery.sizeOf(context).height-40).clamp(240.0,500.0).toDouble(),child:Padding(padding:const EdgeInsets.all(16),child:Focus(autofocus:true,onKeyEvent:_key,child:Column(crossAxisAlignment:CrossAxisAlignment.stretch,children:[
    Text(widget.title,maxLines:1,overflow:TextOverflow.ellipsis,style:const TextStyle(fontSize:20,fontWeight:FontWeight.bold)),
    Text(_checks?'${_selected.length} de ${_order.length} favoritos':_moving?'Moviendo · OK para soltar':'${_order.length} elementos · OK para seleccionar',style:const TextStyle(color:Colors.white70,fontSize:12)),
    const SizedBox(height:10),
    Expanded(child:ListView.builder(controller:_scroll,itemExtent:48,itemCount:_order.length,itemBuilder:(_,i)=>_row(i))),
    const SizedBox(height:8),
    Row(children:[for(var i=0;i<_buttons.length;i++)Expanded(child:GestureDetector(onTap:(){setState((){_actions=true;_action=i;});_activate();},child:Container(margin:const EdgeInsets.symmetric(horizontal:3),padding:const EdgeInsets.symmetric(vertical:10,horizontal:4),decoration:BoxDecoration(color:_actions&&_action==i?const Color(0xFF90CAF9):const Color(0xFF303B4D),borderRadius:BorderRadius.circular(8)),child:Text(_buttons[i],textAlign:TextAlign.center,maxLines:2,style:TextStyle(color:_actions&&_action==i?Colors.black:Colors.white,fontSize:12,fontWeight:FontWeight.w600)))))]),
    const SizedBox(height:6),Text(_checks?'↑ ↓ Navegar · OK Marcar · ← → Acciones':'↑ ↓ Navegar / mover · OK Seleccionar / soltar · ← → Acciones',textAlign:TextAlign.center,style:const TextStyle(color:Colors.white70,fontSize:11)),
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
  Widget _bar(String text,int zone)=>GestureDetector(onTap:(){setState(()=>_zone=zone);unawaited(_activate());},child:Container(padding:const EdgeInsets.all(10),decoration:BoxDecoration(color:_zone==zone?const Color(0xFF90CAF9):const Color(0xFF242A36),borderRadius:BorderRadius.circular(8)),child:Text(text,style:TextStyle(color:_zone==zone?Colors.black:Colors.white))));
  @override Widget build(BuildContext context)=>Dialog(backgroundColor:const Color(0xFF1B202A),child:SizedBox(width:700,height:(MediaQuery.sizeOf(context).height-50).clamp(240.0,500.0).toDouble(),child:Padding(padding:const EdgeInsets.all(16),child:Focus(focusNode:_focus,autofocus:true,onKeyEvent:_key,child:Column(crossAxisAlignment:CrossAxisAlignment.stretch,children:[
    const Text('Buscar en TV en vivo',style:TextStyle(fontSize:20,fontWeight:FontWeight.bold)),const SizedBox(height:8),
    _bar(_programmes?'Buscar programas  ·  ← → Cambiar':'Buscar canales  ·  ← → Cambiar',0),const SizedBox(height:6),
    _bar(_query.text.isEmpty?'Introducir búsqueda':_query.text,1),
    const SizedBox(height:8),
    Expanded(child:_busy?const Center(child:CircularProgressIndicator()):_hits.isEmpty?const Center(child:Text('Sin resultados')):ListView.builder(controller:_scroll,itemExtent:_resultExtent,itemCount:_hits.length,itemBuilder:(_,i){
      final hit=_hits[i],c=hit.channel,p=hit.programme,active=_zone==2&&_index==i;final color=active?Colors.black:Colors.white;final logo=widget.logo(c);
      return GestureDetector(onTap:(){setState((){_zone=2;_index=i;});unawaited(_activate());},onLongPress:(){setState((){_zone=2;_index=i;});unawaited(_context());},child:Container(margin:const EdgeInsets.only(bottom:4),padding:const EdgeInsets.all(6),decoration:BoxDecoration(color:active?const Color(0xFF90CAF9):const Color(0xFF242A36),borderRadius:BorderRadius.circular(8)),child:Row(children:[
        SizedBox(width:48,height:36,child:logo.isEmpty?Icon(Icons.tv,color:color):Image.network(logo,fit:BoxFit.contain,cacheWidth:128,errorBuilder:(_,__,___)=>Icon(Icons.tv,color:color))),
        const SizedBox(width:8),Expanded(child:Column(mainAxisAlignment:MainAxisAlignment.center,crossAxisAlignment:CrossAxisAlignment.start,children:[Text(p==null?widget.name(c):epgPlainText(p.title),maxLines:1,overflow:TextOverflow.ellipsis,style:TextStyle(color:color,fontWeight:FontWeight.bold)),if(p!=null)Text('${widget.name(c)} · ${p.start.toLocal().day}/${p.start.toLocal().month} ${p.start.toLocal().hour.toString().padLeft(2,'0')}:${p.start.toLocal().minute.toString().padLeft(2,'0')}',maxLines:1,overflow:TextOverflow.ellipsis,style:TextStyle(color:color,fontSize:12)),Text('${c.sourceName} / ${c.group}',maxLines:1,overflow:TextOverflow.ellipsis,style:TextStyle(color:active?Colors.black87:const Color(0xFF90CAF9),fontSize:12))])),
        if(widget.associated(c))Icon(Icons.link,color:active?Colors.black:const Color(0xFF90CAF9)),
      ])));
    })),
    const Text('OK Abrir · OK prolongado / MENÚ Opciones · ATRÁS Volver',textAlign:TextAlign.center,style:TextStyle(fontSize:11,color:Colors.white70)),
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
    backgroundColor: const Color(0xFF1B202A),
    child: SizedBox(width: 650, height: (MediaQuery.sizeOf(context).height - 70).clamp(200.0, 460.0).toDouble(),
      child: Padding(padding: const EdgeInsets.all(16), child: Focus(focusNode: _focus, autofocus: true, onKeyEvent: _key,
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          const Text('Añadir a grupo de fuentes alternativas', style: TextStyle(fontSize:20,fontWeight:FontWeight.bold)),
          const SizedBox(height:6),
          Text('Canal: ${widget.channelName}', maxLines:1, overflow:TextOverflow.ellipsis, style:const TextStyle(color:Colors.white70)),
          const SizedBox(height:12),
          Expanded(child: ListView.builder(controller:_scroll,itemExtent:_extent,itemCount:widget.entries.length,itemBuilder:(_,i) {
            final entry=widget.entries[i], active=i==_index;
            final color=active?Colors.black:Colors.white;
            return GestureDetector(onTap:(){setState(()=>_index=i);_choose();},child:Container(
              margin:const EdgeInsets.only(bottom:4),padding:const EdgeInsets.all(8),
              decoration:BoxDecoration(color:active?const Color(0xFF90CAF9):const Color(0xFF242A36),borderRadius:BorderRadius.circular(8)),
              child:Row(children:[
                SizedBox(width:48,height:38,child:entry.logo.isEmpty?Icon(Icons.tv,color:color):Image.network(entry.logo,fit:BoxFit.contain,cacheWidth:128,errorBuilder:(_,__,___)=>Icon(Icons.tv,color:color))),
                const SizedBox(width:10),
                Expanded(child:Column(mainAxisAlignment:MainAxisAlignment.center,crossAxisAlignment:CrossAxisAlignment.start,children:[
                  Text(entry.name,maxLines:1,overflow:TextOverflow.ellipsis,style:TextStyle(color:color,fontWeight:FontWeight.bold)),
                  Text(entry.origin,maxLines:1,overflow:TextOverflow.ellipsis,style:TextStyle(color:active?Colors.black87:const Color(0xFF90CAF9),fontSize:12)),
                ])),
                Text('${entry.count} fuentes',style:TextStyle(color:color,fontSize:12)),
              ])));
          })),
          const SizedBox(height:8),
          const Text('OK Añadir · ATRÁS Cancelar',textAlign:TextAlign.center,style:TextStyle(fontSize:12,color:Colors.white70)),
        ])))));
}

class _SourceAssociationDialog extends StatefulWidget {
  const _SourceAssociationDialog({required this.channelName,required this.channelLogo,required this.channelId,required this.ids,required this.initialQuery,required this.enabled,required this.notice,required this.prefer,required this.seconds,required this.search,required this.name,required this.origin,required this.members,required this.onSave,required this.preview,required this.onTest,required this.blockRelease});
  final String channelName,channelLogo,channelId,initialQuery;
  final List<String> ids;
  final bool enabled,notice,prefer;
  final int seconds;
  final List<String> Function(String) search,members;
  final String Function(String) name,origin;
  final void Function(bool,int,bool,bool) onSave;
  final Widget Function(double) preview;
  final void Function(String) onTest;
  final void Function(PhysicalKeyboardKey) blockRelease;
  @override State<_SourceAssociationDialog> createState()=>_SourceAssociationDialogState();
}
class _SourceAssociationDialogState extends State<_SourceAssociationDialog> {
  late final _query=TextEditingController(text:widget.initialQuery);
  late List<String> _results=widget.search(widget.initialQuery);
  late bool _auto=widget.enabled,_notice=widget.notice,_prefer=widget.prefer;
  late int _seconds=widget.seconds;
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
  void _save(){widget.onSave(_auto,_seconds,_prefer,_notice);Navigator.pop(context,true);}
  void _settingAction(int i){
    if(i==4){_save();return;}
    if(i==5){Navigator.pop(context,false);return;}
    setState((){
      if(i==0)_auto=!_auto;
      if(i==1){const values=[3,5,10,15];_seconds=values[(values.indexOf(_seconds)+1)%values.length];}
      if(i==2)_prefer=!_prefer;
      if(i==3)_notice=!_notice;
    });
  }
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
        if(!_reorder&&delta>0&&_source==_ids.length-1){setState(()=>_setting=4);_settingsFocus.requestFocus();WidgetsBinding.instance.addPostFrameCallback((_){if(mounted)_scroll(_settingsPanelScroll,_setting,38);});}
        else{_moveSource(delta);}
      }
      if(zone==3){setState(()=>_setting=(_setting+delta).clamp(0,5).toInt());_scroll(_settingsPanelScroll,_setting,38);}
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
      decoration:BoxDecoration(color:focused?const Color(0xFF90CAF9):const Color(0xFF242A36),borderRadius:BorderRadius.circular(8)),
      child:DefaultTextStyle.merge(style:TextStyle(color:focused?Colors.black:Colors.white,fontSize:13),child:IconTheme.merge(data:IconThemeData(color:focused?Colors.black:Colors.white70,size:18),child:child))));
  Widget _channelText(String id)=>Expanded(child:Column(mainAxisAlignment:MainAxisAlignment.center,crossAxisAlignment:CrossAxisAlignment.start,children:[
    Text(widget.name(id),maxLines:1,overflow:TextOverflow.ellipsis,style:const TextStyle(fontWeight:FontWeight.w600)),
    Text(widget.origin(id),maxLines:1,overflow:TextOverflow.ellipsis,style:const TextStyle(fontSize:11)),
  ]));
  Widget _panel(String title,Widget child)=>Expanded(child:Container(padding:const EdgeInsets.all(10),decoration:BoxDecoration(color:const Color(0xFF171C25),borderRadius:BorderRadius.circular(12)),child:Column(crossAxisAlignment:CrossAxisAlignment.stretch,children:[
    Text(title,style:const TextStyle(color:Color(0xFF90CAF9),fontSize:14,fontWeight:FontWeight.bold)),const SizedBox(height:8),Expanded(child:child),
  ])));
  @override Widget build(BuildContext context){
    final screen=MediaQuery.sizeOf(context);
    final settings=['Conmutación automática','Tiempo de espera','Última fuente válida','Aviso de cambio','Guardar asociación','Cancelar'];
    final values=[_auto?'Sí':'No','${_seconds}s',_prefer?'Sí':'No',_notice?'Sí':'No','',''];
    return Dialog(backgroundColor:const Color(0xFF1B202A),insetPadding:const EdgeInsets.all(14),shape:RoundedRectangleBorder(borderRadius:BorderRadius.circular(14)),
      child:SizedBox(width:screen.width-28,height:screen.height-28,child:Padding(padding:const EdgeInsets.all(12),child:Column(crossAxisAlignment:CrossAxisAlignment.stretch,children:[
        Row(children:[
          SizedBox(width:72,height:44,child:widget.channelLogo.isEmpty?const Icon(Icons.tv,size:32):Image.network(widget.channelLogo,fit:BoxFit.contain,cacheWidth:192,errorBuilder:(_,__,___)=>const Icon(Icons.tv,size:32))),
          const SizedBox(width:12),Expanded(child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
            Text(widget.channelName,maxLines:1,overflow:TextOverflow.ellipsis,style:const TextStyle(fontSize:21,fontWeight:FontWeight.bold)),
            Text('Fuentes alternativas · ${_ids.length-1} asociadas',style:const TextStyle(color:Colors.white70,fontSize:12)),
          ])),
        ]),const SizedBox(height:10),
        Expanded(child:Row(crossAxisAlignment:CrossAxisAlignment.stretch,children:[
          _panel('Buscar canales',Column(crossAxisAlignment:CrossAxisAlignment.stretch,children:[
            _editing?TextField(controller:_query,autofocus:true,textInputAction:TextInputAction.search,onChanged:(q)=>setState((){_results=widget.search(q);_result=0;}),onSubmitted:(_){setState(()=>_editing=false);WidgetsBinding.instance.addPostFrameCallback((_) {if(mounted)(_results.isEmpty?_searchFocus:_resultsFocus).requestFocus();});},decoration:const InputDecoration(isDense:true,prefixIcon:Icon(Icons.search),hintText:'Buscar',border:OutlineInputBorder())):
            _zone(_searchFocus,0,_tile(focused:_searchFocus.hasFocus,height:38,action:()=>setState(()=>_editing=true),child:Row(children:[const Icon(Icons.search),const SizedBox(width:7),Expanded(child:Text(_query.text.isEmpty?'Buscar canal':_query.text,maxLines:1,overflow:TextOverflow.ellipsis))]))),
            const SizedBox(height:4),
            Expanded(child:_zone(_resultsFocus,1,_results.isEmpty?const Center(child:Text('Sin resultados')):ListView.builder(controller:_resultScroll,itemExtent:54,itemCount:_results.length,itemBuilder:(_,i){
              final id=_results[i];return _tile(height:48,focused:_resultsFocus.hasFocus&&_result==i,action:(){_resultsFocus.requestFocus();setState(()=>_result=i);_selectResult(i);},child:Row(children:[Icon(_ids.contains(id)?Icons.check_box:Icons.check_box_outline_blank),const SizedBox(width:7),_channelText(id)]));
            }))),
          ])),
          const SizedBox(width:10),
          _panel('Prioridad de fuentes',Column(crossAxisAlignment:CrossAxisAlignment.stretch,children:[
            const Text('1 = principal · EPG compartida',style:TextStyle(fontSize:11,color:Colors.white70)),
            Expanded(child:_zone(_sourcesFocus,2,ListView.builder(controller:_sourceScroll,itemExtent:54,itemCount:_ids.length,itemBuilder:(_,i){
              final id=_ids[i];return _tile(height:48,focused:_sourcesFocus.hasFocus&&_source==i,action:(){_sourcesFocus.requestFocus();setState(()=>_source=i);},child:Row(children:[Text('${i+1}',style:const TextStyle(fontWeight:FontWeight.bold)),const SizedBox(width:8),_channelText(id),if(id!=widget.channelId)GestureDetector(onTap:(){setState((){_ids.remove(id);_source=_source.clamp(0,_ids.length-1).toInt();_reorder=false;});},child:const Icon(Icons.delete_outline)),if(_sourcesFocus.hasFocus&&_source==i)Icon(_reorder?Icons.swap_vert:Icons.unfold_more)]));
            }),autofocus:true)),
            Row(children:[
              Expanded(child:Text(_reorder?'↑ ↓ Cambiar orden · OK Terminar':'OK Reordenar · MENÚ Quitar',style:const TextStyle(fontSize:11,color:Colors.white70))),
              GestureDetector(onTap:(){setState(()=>_reorder=true);_moveSource(-1);setState(()=>_reorder=false);},child:const Icon(Icons.arrow_upward,size:20)),
              const SizedBox(width:10),
              GestureDetector(onTap:(){setState(()=>_reorder=true);_moveSource(1);setState(()=>_reorder=false);},child:const Icon(Icons.arrow_downward,size:20)),
            ]),
          ])),
          const SizedBox(width:10),
          _panel('Vista previa y configuración',LayoutBuilder(builder:(context,box){
            final rowHeight=((box.maxHeight-62)/6).clamp(24.0,38.0).toDouble();
            final videoHeight=(box.maxHeight-6*rowHeight-22).clamp(0.0,box.maxWidth*9/16).toDouble();
            return Column(crossAxisAlignment:CrossAxisAlignment.stretch,children:[
              widget.preview(videoHeight),const SizedBox(height:4),
              Expanded(child:_zone(_settingsFocus,3,ListView(controller:_settingsPanelScroll,itemExtent:rowHeight,padding:EdgeInsets.zero,physics:const ClampingScrollPhysics(),children:[
                for(int i=0;i<6;i++)_tile(height:rowHeight-6,focused:_settingsFocus.hasFocus&&_setting==i,action:(){_settingsFocus.requestFocus();setState(()=>_setting=i);_settingAction(i);},child:Row(children:[
                  Expanded(child:Text(settings[i],maxLines:1,overflow:TextOverflow.ellipsis,style:TextStyle(fontWeight:i==4?FontWeight.bold:FontWeight.normal))),
                  if(i<4)Text(values[i],style:const TextStyle(fontWeight:FontWeight.bold)),if(i==4)const Icon(Icons.check),if(i==5)const Icon(Icons.close),
                ])),
              ]))),
            ]);
          })),
        ])),const SizedBox(height:8),
        const Text('← → Cambiar panel    ↑ ↓ Navegar    OK Seleccionar    OK largo Probar    MENÚ Quitar    ATRÁS Cancelar',textAlign:TextAlign.center,style:TextStyle(fontSize:11,color:Colors.white70)),
      ]))));
  }
}

final _iptvDialogButtonStyle = ButtonStyle(
  backgroundColor: WidgetStateProperty.resolveWith((states) => states.contains(WidgetState.focused) ? const Color(0xFF90CAF9) : Colors.transparent),
  foregroundColor: WidgetStateProperty.resolveWith((states) => states.contains(WidgetState.focused) ? Colors.black : Colors.white),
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
  Widget _actionButton(int id,bool marked)=>GestureDetector(onTap:()=>unawaited(_runAction(id)),child:Container(width:34,height:30,decoration:BoxDecoration(color:_action==id?const Color(0xFF90CAF9):const Color(0xFF303948),borderRadius:BorderRadius.circular(6)),child:Icon(id==0?(marked?Icons.fiber_manual_record:Icons.radio_button_unchecked):marked?Icons.notifications_active:Icons.notifications_none,size:20,color:id==0?(marked?Colors.redAccent:_action==id?Colors.black:Colors.white):_action==id?Colors.black:marked?const Color(0xFF90CAF9):Colors.white)));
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
    const blue=Color(0xFF90CAF9);
    return Dialog(backgroundColor:const Color(0xFF1B202A),insetPadding:const EdgeInsets.symmetric(horizontal:28,vertical:24),shape:RoundedRectangleBorder(borderRadius:BorderRadius.circular(14)),child:Focus(focusNode:_focus,autofocus:true,onKeyEvent:(_,event){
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
      Row(children:[const Expanded(child:Text('Información del programa',style:TextStyle(color:Colors.white70,fontSize:14))),Text(_time(now),style:const TextStyle(color:blue,fontSize:15))]),
      const SizedBox(height:7),
      const Divider(color:Colors.white24),
      Expanded(child:Row(crossAxisAlignment:CrossAxisAlignment.start,children:[
        SizedBox(width:30,child:Center(child:Icon(Icons.chevron_left,size:30,color:_index>0?blue:Colors.white24))),
        Flexible(flex:3,child:LayoutBuilder(builder:(_,constraints){
          final h=constraints.maxHeight;
          final posterHeight=(h*(_actions.isEmpty ? 0.575 : 0.50)).clamp(0.0,212.75).toDouble();
          return Column(mainAxisAlignment:MainAxisAlignment.center,children:[
            if(p.poster.startsWith('http'))...[
              SizedBox(height:posterHeight,width:posterHeight*2/3,child:ClipRRect(borderRadius:BorderRadius.circular(10),child:Image.network(p.poster,key:ValueKey(p.poster),fit:BoxFit.cover,cacheHeight:480,errorBuilder:(_,__,___)=>const Icon(Icons.image_not_supported_outlined,color:Colors.white38,size:42)))),
              SizedBox(height:h*.025),
            ],
            SizedBox(height:(h*.15).clamp(0.0,62.0).toDouble(),width:112,child:widget.channelLogo.isNotEmpty?Image.network(widget.channelLogo,fit:BoxFit.contain,cacheWidth:256,errorBuilder:(_,__,___)=>const Icon(Icons.tv,color:Colors.white54)):const Icon(Icons.tv,color:Colors.white54)),
            if(_actions.isNotEmpty)...[SizedBox(height:h*.045),Row(mainAxisAlignment:MainAxisAlignment.center,children:[for(final id in _actions)...[if(id!=_actions.first)const SizedBox(width:8),_actionButton(id,id==0?widget.isRecorded(p):widget.isReminded(p))]])],
            const SizedBox(height:8),
          ]);
        })),const SizedBox(width:18),
        Expanded(flex:8,child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
          EpgColorText(p.title,maxLines:2,overflow:TextOverflow.ellipsis,style:const TextStyle(color:Colors.white,fontSize:25,fontWeight:FontWeight.bold)),
          const SizedBox(height:5),Text('${_date(p.start)}',style:const TextStyle(color:blue,fontSize:14)),
          const SizedBox(height:5),Text('${_time(p.start)} – ${_time(p.stop)} · $minutes min',style:const TextStyle(color:Colors.white70,fontSize:14)),
          if(live)...[const SizedBox(height:6),Row(children:[const Text('En emisión',style:TextStyle(color:blue)),const Spacer(),Text('${p.stop.difference(now).inMinutes} min restantes',style:const TextStyle(color:Colors.white70,fontSize:12))]),const SizedBox(height:4),LinearProgressIndicator(value:(now.difference(p.start).inSeconds/p.stop.difference(p.start).inSeconds.clamp(1,99999999)).clamp(0.0,1.0).toDouble(),color:blue,backgroundColor:Colors.white24,minHeight:3)],
          if (p.subtitle.isNotEmpty) Padding(padding: const EdgeInsets.only(top: 6), child: EpgColorText(p.subtitle, maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(color: Colors.white70, fontSize: 14))),
          const SizedBox(height:18),
          Expanded(child:Scrollbar(controller:_scroll,thumbVisibility:true,child:SingleChildScrollView(controller:_scroll,padding:const EdgeInsets.only(right:12),child:EpgColorText(p.displayDescription.isEmpty?'Sin información adicional.':p.displayDescription,style:const TextStyle(color:Colors.white,fontSize:15,height:1.35))))),
        ])),
        SizedBox(width:30,child:Center(child:Icon(Icons.chevron_right,size:30,color:_index<widget.entries.length-1?blue:Colors.white24))),
      ])),
      const Divider(color:Colors.white24),
      const SizedBox(height:7),
      Row(children:[
        Expanded(child:EpgColorText(_index>0?widget.entries[_index-1].title:'',maxLines:1,overflow:TextOverflow.ellipsis,style:const TextStyle(color:Colors.white70,fontSize:12))),
        Text('${_index+1} / ${widget.entries.length}',style:const TextStyle(color:blue,fontWeight:FontWeight.bold)),
        Expanded(child:EpgColorText(_index+1<widget.entries.length?widget.entries[_index+1].title:'',textAlign:TextAlign.right,maxLines:1,overflow:TextOverflow.ellipsis,style:const TextStyle(color:Colors.white70,fontSize:12))),
      ]),
      const SizedBox(height:11),const Center(child:Text('← Anterior   ·   Siguiente →   ·   Atrás: volver a la guía',style:TextStyle(color:Colors.white54,fontSize:11))),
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
    backgroundColor: const Color(0xFF1B202A), title: const Text('Mover canal'),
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
        const Text('Arriba / Abajo: mover · OK: guardar · Atrás: cancelar'),
        Expanded(child: ListView.builder(controller: _scroll, itemExtent: 38, itemCount: _names.length, itemBuilder: (_, i) =>
          Container(margin: const EdgeInsets.only(bottom: 2), padding: const EdgeInsets.symmetric(horizontal: 9),
            decoration: BoxDecoration(color: i == _position ? const Color(0xFF90CAF9) : Colors.transparent, borderRadius: BorderRadius.circular(7)),
            alignment: Alignment.centerLeft,
            child: Text('${i+1} · ${_names[i]}', maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(color: i == _position ? Colors.black : Colors.white))))),
      ]))));
}
class _VisionRecordingPlayback extends StatefulWidget {
  const _VisionRecordingPlayback({required this.player,required this.title,required this.status,required this.poster,required this.logo,required this.description,required this.channel,required this.date,required this.subtitle,required this.source,required this.seconds,required this.opacity,required this.showPoster,required this.showTechnical});
  final String poster,logo,description,channel,date,subtitle,source,title;
  final int seconds,opacity;
  final bool showPoster,showTechnical;
  final Player player;
  final ValueNotifier<String> status;
  @override State<_VisionRecordingPlayback> createState()=>_VisionRecordingPlaybackState();
}
class _VisionRecordingPlaybackState extends State<_VisionRecordingPlayback> {
  final _focus=FocusNode();
  Timer? _timer,_hide;
  StreamSubscription<bool>? _completed;
  bool _controls=true,_backDown=false,_returning=false,_selectDown=false,_openingControls=false,_statsReading=false;
  int _selected=1,_statsAttempts=0;
  String _technical='';
  void _show(){
    if(!mounted||_returning)return;
    setState(()=>_controls=true);
    _hide?.cancel();
    if(widget.seconds>0&&widget.player.state.playing)_hide=Timer(Duration(seconds:widget.seconds),(){if(mounted&&widget.player.state.playing)setState(()=>_controls=false);});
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
    if(widget.player.state.completed)_exit();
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
    _completed=widget.player.streams.completed.listen((done){if(done)_exit();});
    WidgetsBinding.instance.addPostFrameCallback((_) {if(mounted){_focus.requestFocus();_show();_checkEnd();}});
    _timer=Timer.periodic(const Duration(milliseconds:500),(_){
      if(!mounted||_returning)return;
      _checkEnd();
      if(!_returning){if(_controls)setState((){});unawaited(_readTechnical());}
    });
  }
  @override void dispose(){_completed?.cancel();_timer?.cancel();_hide?.cancel();_focus.dispose();super.dispose();}
  String clock(Duration d)=>d.toString().split('.').first;
  Future<void> _seek(int seconds)async{
    final p=widget.player;
    final duration=p.state.duration.inMilliseconds;
    if(duration<=0)return;
    final ms=(p.state.position.inMilliseconds+seconds*1000).clamp(0,duration).toInt();
    await p.seek(Duration(milliseconds:ms));
  }
  Future<void> _action(int index) async {
    if(_returning)return;
    final p=widget.player;
    try{
      if(index==0)await _seek(-30);
      else if(index==1)await p.playOrPause();
      else if(index==2){_exit();return;}
      else if(index==3)await _seek(30);
      if(mounted)_show();
    }catch(_){}
  }
  Widget _control(int i,IconData icon,String label){
    final focused=_selected==i;
    return GestureDetector(onTap:(){setState(()=>_selected=i);unawaited(_action(i));},child:Container(
      width:110,height:52,margin:const EdgeInsets.symmetric(horizontal:5),
      decoration:BoxDecoration(color:focused?const Color(0xFF90CAF9):const Color(0xFF242A36),borderRadius:BorderRadius.circular(8)),
      child:Row(mainAxisAlignment:MainAxisAlignment.center,children:[Icon(icon,size:22,color:focused?Colors.black:Colors.white),const SizedBox(width:5),Flexible(child:Text(label,maxLines:1,overflow:TextOverflow.ellipsis,style:TextStyle(color:focused?Colors.black:Colors.white,fontSize:13,fontWeight:focused?FontWeight.w600:FontWeight.normal)))]),
    ));
  }
  @override Widget build(BuildContext context){
    final p=widget.player;
    final duration=p.state.duration,position=p.state.position;
    return Material(type:MaterialType.transparency,child:Focus(focusNode:_focus,autofocus:true,onKeyEvent:(_,event){
      final k=event.logicalKey;
      if(k==LogicalKeyboardKey.goBack||k==LogicalKeyboardKey.escape||k==LogicalKeyboardKey.browserBack){
        if(event is KeyDownEvent)_backDown=true;
        if(event is KeyUpEvent&&_backDown){_backDown=false;if(_controls){_hide?.cancel();setState(()=>_controls=false);}else{_exit();}}
        return KeyEventResult.handled;
      }
      if(k==LogicalKeyboardKey.select||k==LogicalKeyboardKey.enter||k==LogicalKeyboardKey.numpadEnter){
        if(event is KeyDownEvent){_selectDown=true;_openingControls=!_controls;if(_openingControls)_show();else _hide?.cancel();}
        if(event is KeyUpEvent&&_selectDown){_selectDown=false;if(_openingControls){_openingControls=false;_show();}else{unawaited(_action(_selected));}}
        return KeyEventResult.handled;
      }
      if(event is! KeyDownEvent&&event is! KeyRepeatEvent)return KeyEventResult.handled;
      if(k==LogicalKeyboardKey.arrowLeft||k==LogicalKeyboardKey.arrowRight){
        if(!_controls){_show();return KeyEventResult.handled;}
        setState(()=>_selected=(_selected+(k==LogicalKeyboardKey.arrowLeft?3:1))%4);_show();return KeyEventResult.handled;
      }
      if(k==LogicalKeyboardKey.arrowUp||k==LogicalKeyboardKey.arrowDown){
        if(_controls){_hide?.cancel();setState(()=>_controls=false);}else{_show();}
        return KeyEventResult.handled;
      }
      if(event is KeyDownEvent){
        if(k==LogicalKeyboardKey.mediaPlayPause){unawaited(_action(1));return KeyEventResult.handled;}
        if(k==LogicalKeyboardKey.mediaStop){_exit();return KeyEventResult.handled;}
        if(k==LogicalKeyboardKey.mediaRewind||k==LogicalKeyboardKey.mediaFastForward){unawaited(_action(k==LogicalKeyboardKey.mediaRewind?0:3));return KeyEventResult.handled;}
      }
      return KeyEventResult.ignored;
    },child:Stack(fit:StackFit.expand,children:[
      ValueListenableBuilder<String>(valueListenable:widget.status,builder:(_,status,__)=>status.isEmpty?const SizedBox.expand():ColoredBox(color:Colors.black,child:Center(child:Text(status,style:const TextStyle(color:Colors.white,fontSize:18))))),
      if(_controls)Positioned(left:24,right:24,bottom:24,child:Container(padding:const EdgeInsets.all(16),decoration:BoxDecoration(color:const Color(0xFF10151D).withAlpha((widget.opacity*255/100).round()),borderRadius:BorderRadius.circular(14)),child:Column(mainAxisSize:MainAxisSize.min,crossAxisAlignment:CrossAxisAlignment.start,children:[
        Row(crossAxisAlignment:CrossAxisAlignment.start,children:[
          if(widget.showPoster&&widget.poster.startsWith('http'))...[
            ClipRRect(borderRadius:BorderRadius.circular(7),child:Image.network(widget.poster,width:96,height:144,cacheHeight:288,fit:BoxFit.contain,errorBuilder:(_,__,___)=>const SizedBox.shrink())),const SizedBox(width:16)],
          Expanded(child:Column(crossAxisAlignment:CrossAxisAlignment.start,mainAxisSize:MainAxisSize.min,children:[
            Row(children:[const Expanded(child:Text('Información del programa',style:TextStyle(color:Color(0xFF90CAF9),fontSize:13))),Text(widget.date,style:const TextStyle(color:Colors.white70,fontSize:13))]),
            const SizedBox(height:5),
            EpgColorText(widget.title,maxLines:2,overflow:TextOverflow.ellipsis,style:const TextStyle(color:Colors.white,fontSize:19,fontWeight:FontWeight.bold)),
            const SizedBox(height:5),
            Text('Grabación · ${p.state.playing?'En reproducción':'En pausa'}',style:const TextStyle(color:Colors.white70,fontSize:14)),
            Row(children:[Expanded(flex:3,child:EpgColorText(widget.subtitle,maxLines:2,overflow:TextOverflow.ellipsis,style:const TextStyle(color:Colors.white70,fontSize:13))),const SizedBox(width:12),Flexible(flex:2,child:Align(alignment:Alignment.centerRight,child:Text(widget.source,maxLines:1,overflow:TextOverflow.ellipsis,style:const TextStyle(color:Colors.white70,fontSize:12))))]),
            if(widget.description.isNotEmpty)...[const SizedBox(height:8),EpgColorText(widget.description,maxLines:4,overflow:TextOverflow.ellipsis,style:const TextStyle(color:Colors.white,fontSize:14))],
          ])),
        ]),
        const SizedBox(height:12),
        Row(crossAxisAlignment:CrossAxisAlignment.center,children:[
          SizedBox(width:96,height:64,child:widget.logo.isEmpty?const Icon(Icons.tv,color:Colors.white,size:36):Image.network(widget.logo,cacheWidth:240,fit:BoxFit.contain,errorBuilder:(_,__,___)=>const Icon(Icons.tv,color:Colors.white,size:36))),
          const SizedBox(width:16),
          Expanded(child:Column(mainAxisSize:MainAxisSize.min,children:[
            Row(children:[Text(clock(position),style:const TextStyle(color:Colors.white70,fontSize:14)),Expanded(child:Row(mainAxisAlignment:MainAxisAlignment.center,children:[Flexible(child:Text(widget.channel,maxLines:1,overflow:TextOverflow.ellipsis,style:const TextStyle(color:Colors.white,fontSize:21,fontWeight:FontWeight.bold))),if(widget.showTechnical&&_technical.isNotEmpty)...[const SizedBox(width:12),Flexible(child:Text(_technical,maxLines:1,overflow:TextOverflow.ellipsis,style:const TextStyle(color:Colors.white70,fontSize:13)))]])),Text(clock(duration),style:const TextStyle(color:Colors.white70,fontSize:14))]),
            const SizedBox(height:8),
            ClipRRect(borderRadius:BorderRadius.circular(4),child:LinearProgressIndicator(value:duration.inMilliseconds>0?(position.inMilliseconds/duration.inMilliseconds).clamp(0.0,1.0).toDouble():0.0,minHeight:6,color:const Color(0xFF90CAF9),backgroundColor:Colors.white24)),
          ])),
        ]),
        const SizedBox(height:12),
        Row(mainAxisAlignment:MainAxisAlignment.center,children:[_control(0,Icons.fast_rewind,'−30 s'),_control(1,p.state.playing?Icons.pause:Icons.play_arrow,p.state.playing?'Pausa':'Reproducir'),_control(2,Icons.stop,'Detener'),_control(3,Icons.fast_forward,'+30 s')]),
      ]))),
    ])));
  }
}

class _VisionReminderMenu extends StatefulWidget {
  const _VisionReminderMenu({required this.title,required this.rows,this.subtitle='',this.programmeAlert=false,this.poster='',this.logo='',this.description='',this.automatic=false,this.initialIndex=0,this.submenuIds=const <int>{},this.recordingInfo=false});
  final String title,subtitle,poster,logo,description;
  final bool programmeAlert,automatic,recordingInfo;
  final int initialIndex;
  final Set<int> submenuIds;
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
    backgroundColor:const Color(0xFF1B202A),shape:RoundedRectangleBorder(borderRadius:BorderRadius.circular(10)),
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
        Row(children:[Icon(widget.recordingInfo?Icons.fiber_manual_record:Icons.notifications_active,color:const Color(0xFF90CAF9),size:22),const SizedBox(width:8),Text(widget.recordingInfo?'Información de la grabación':'Recordatorio de programa',style:const TextStyle(color:Color(0xFF90CAF9),fontSize:15,fontWeight:FontWeight.w600))]),
        const SizedBox(height:12),
        Row(crossAxisAlignment:CrossAxisAlignment.start,children:[
          if(widget.poster.startsWith('http'))...[
            SizedBox(width:108,height:158,child:ClipRRect(borderRadius:BorderRadius.circular(8),child:Image.network(widget.poster,fit:BoxFit.cover,cacheHeight:360,errorBuilder:(_,__,___)=>const Icon(Icons.image_not_supported_outlined,color:Colors.white38)))),
            const SizedBox(width:16),
          ],
          Expanded(child:Column(crossAxisAlignment:CrossAxisAlignment.start,mainAxisSize:MainAxisSize.min,children:[
            Text(widget.title,maxLines:2,overflow:TextOverflow.ellipsis,style:const TextStyle(color:Colors.white,fontSize:23,fontWeight:FontWeight.bold)),
            const SizedBox(height:6),
            Text(widget.subtitle,maxLines:2,overflow:TextOverflow.ellipsis,style:const TextStyle(color:Color(0xFF90CAF9),fontSize:14)),
            if(widget.description.isNotEmpty)...[
              const SizedBox(height:8),
              EpgColorText(widget.description,maxLines:4,overflow:TextOverflow.ellipsis,style:const TextStyle(color:Colors.white70,fontSize:14,height:1.25)),
            ],
            if(widget.automatic)const Padding(padding:EdgeInsets.only(top:6),child:Text('Cambio automático al comenzar',style:TextStyle(color:Color(0xFF90CAF9),fontSize:12))),
          ])),
          const SizedBox(width:12),
          SizedBox(width:65,height:44,child:widget.logo.startsWith('http')?Image.network(widget.logo,fit:BoxFit.contain,cacheWidth:180,errorBuilder:(_,__,___)=>const Icon(Icons.tv,color:Colors.white54)):const Icon(Icons.tv,color:Colors.white54)),
        ]),
        const SizedBox(height:8),const Divider(color:Colors.white24),
      ]else...[
        Text(widget.title,maxLines:2,overflow:TextOverflow.ellipsis,style:const TextStyle(color:Colors.white,fontSize:20,fontWeight:FontWeight.bold)),
        if(widget.subtitle.isNotEmpty)Text(widget.subtitle,style:const TextStyle(color:Colors.white70,fontSize:13)),
      ],
      const SizedBox(height:12),
      Flexible(child:ListView.builder(shrinkWrap:true,controller:_scroll,itemExtent:58,itemCount:_rows.length,itemBuilder:(_,i){
        final row=_rows[i],focused=i==_index,fg=focused?Colors.black:Colors.white;
        return GestureDetector(onTap:()=>Navigator.pop(context,row.$1),child:Container(margin:const EdgeInsets.only(bottom:4),padding:const EdgeInsets.symmetric(horizontal:12),decoration:BoxDecoration(color:focused?const Color(0xFF90CAF9):const Color(0xFF242A36),borderRadius:BorderRadius.circular(7)),child:Row(children:[
          Icon(row.$4,color:fg,size:19),const SizedBox(width:10),Expanded(child:Column(mainAxisAlignment:MainAxisAlignment.center,crossAxisAlignment:CrossAxisAlignment.start,children:[Text(row.$2,maxLines:1,overflow:TextOverflow.ellipsis,style:TextStyle(color:fg,fontSize:14)),if(row.$3.isNotEmpty)Text(row.$3,maxLines:1,overflow:TextOverflow.ellipsis,style:TextStyle(color:focused?Colors.black87:Colors.white70,fontSize:12))])),if(widget.submenuIds.contains(row.$1))Icon(Icons.chevron_right,color:fg,size:18) else const SizedBox(width:18),
        ])));
      })),
      const SizedBox(height:6),const Text('↑↓ Mover · OK: seleccionar · Atrás: volver',style:TextStyle(color:Colors.white70,fontSize:12)),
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
  @override Widget build(BuildContext context)=>Dialog(backgroundColor:const Color(0xFF1B202A),child:Focus(focusNode:_focus,autofocus:true,onKeyEvent:(_,event){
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
    const Text('Antelación personalizada',style:TextStyle(color:Colors.white,fontSize:20,fontWeight:FontWeight.bold)),const SizedBox(height:12),
    for(var i=0;i<3;i++)Container(height:44,margin:const EdgeInsets.only(bottom:4),padding:const EdgeInsets.symmetric(horizontal:12),alignment:Alignment.centerLeft,decoration:BoxDecoration(color:i==_index?const Color(0xFF90CAF9):const Color(0xFF242A36),borderRadius:BorderRadius.circular(7)),child:Text(i==0?'‹   $_minutes minutos   ›':i==1?'Guardar':'Cancelar',style:TextStyle(color:i==_index?Colors.black:Colors.white,fontSize:14))),
    const Text('←→ Ajustar minutos · ↑↓ Mover · OK: seleccionar',style:TextStyle(color:Colors.white70,fontSize:12)),
  ])))));
}
).firstMatch(request.uri.path);
        final i=match==null?-1:int.parse(match.group(1)!);
        if(i<0||i>=_segments.length){response.statusCode=404;return;}
        final file=_segments[i].$1;
        response.headers.contentType=ContentType('video','mp2t');
        response.contentLength=await file.length();
        await response.addStream(file.openRead());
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
      final file=File('${_dir!.path}/segment_${_segments.length}.ts');
      await file.writeAsBytes(data,flush:false);
      bytes+=data.length;_segments.add((file,duration));changed();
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
          if(segment.length>377&&((time>=4&&(flags&64)!=0&&payloadStart)||time>=8||segment.length>=12*1024*1024)){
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
  }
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
  Future<void> manageFile(String name,{required bool recover}) async {final raw=await _native.invokeMethod<String>(recover?'recoverFile':'removeFile',{'name':name});if(raw!=null)_applyNative(raw);}
  Future<void> alarmSettings() async{if(!Platform.isAndroid)return;await _native.invokeMethod<void>('alarmSettings');await _refreshAlarm();}
  int before=0,after=0,maxTotal=2,maxProvider=1;
  bool notifyStart=true;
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
    maxTotal=prefs.getInt('vision_rec_max_total')??2;maxProvider=prefs.getInt('vision_rec_max_provider')??1;
    before=prefs.getInt('vision_rec_before')??0;after=prefs.getInt('vision_rec_after')??0;
    if(Platform.isAndroid){
      final dir=await directory();
      final raw=await _native.invokeMethod<String>('initialize',{'jobs':prefs.getString(_key)??'{}','directory':dir.path,'total':maxTotal,'provider':maxProvider});
      if(raw!=null)_applyNative(raw);
      await _refreshAlarm();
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
    final path=j['path'];if(path is! String)return 0;
    try{return await File(path).length();}catch(_){return 0;}
  }
  Future<void> delete(String key) async {
    final j=jobs[key];if(j==null||active(j))return;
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
    return same.length>=maxProvider?same.take(same.length-maxProvider+1).toList():<String>[];
  }
  Future<void> refreshConnections() async {await initialize();if(Platform.isAndroid)await _nativeSnapshot();}
  Future<void> limits({int? total,int? perProvider}) async{
    final prefs=await SharedPreferences.getInstance();
    if(total!=null){maxTotal=total;await prefs.setInt('vision_rec_max_total',total);}
    if(perProvider!=null){maxProvider=perProvider;await prefs.setInt('vision_rec_max_provider',perProvider);}
    if(Platform.isAndroid)await _native.invokeMethod<void>('limits',{'total':maxTotal,'provider':maxProvider});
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
      if(same.length>=maxProvider){for(final e in same)blocked[e.key]=e;}
    }
    return blocked.values.toList();
  }
  String marker(_Channel c,_Programme p){
    final key=activeId(c,p);
    if(key==null)return '';
    if(writing.contains(key))return 'rec';
    return jobs[key]?['state']=='scheduled'?'scheduled':'';
  }
  Future<void> schedule(_Channel c,_Programme p,String name,{required String displayLogo}) async {
    await initialize();
    if(!supported(c)||!p.stop.isAfter(DateTime.now()))return;
    if(activeId(c,p)!=null||conflicts(c,p).isNotEmpty)return;
    final base=id(c,p),key=jsonEncode([base,DateTime.now().microsecondsSinceEpoch]);
    final start=p.start.subtract(Duration(minutes:before)).millisecondsSinceEpoch;
    final stop=p.stop.add(Duration(minutes:after)).millisecondsSinceEpoch;
    final job=<String,dynamic>{'programmeId':base,'poster':p.poster,'logo':displayLogo,'displayLogo':displayLogo,'coloredTitle':p.title,'subtitle':p.subtitle,'sourceLabel':'Fuente: ${c.sourceName} / ${c.group}','programmeStart':p.start.millisecondsSinceEpoch,'programmeStop':p.stop.millisecondsSinceEpoch,'description':p.displayDescription,'title':epgPlainText(p.title),'name':name,'url':c.url,'start':start,'stop':stop,'state':'scheduled'};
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
        if(now>=(j['start'] as int)&&clients.length<maxTotal&&clients.keys.where((key)=>provider(jobs[key]!['url'] as String)==provider(j['url'] as String)).length<maxProvider){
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
    if(ids.length>1){for(final id in ids){result.putIfAbsent(id,()=>ids.first);}}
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

class _Programme {
  const _Programme(this.rawTitle, this.start, this.stop, this.description, {this.poster = '', this.subtitle = ''});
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

// Import one XML element at a time into a disk-backed index. Never build a
// document tree or retain the whole decompressed XMLTV in the Dart heap.
Future<int> _indexGuide((String, String) input) async {
  final file = File(input.$1);
  final db = sqlite3.open(input.$2);
  try {
    db.execute('CREATE TABLE channels(id TEXT PRIMARY KEY, name TEXT NOT NULL, logo TEXT NOT NULL)');
    db.execute('CREATE TABLE programmes(channel TEXT, start INTEGER, stop INTEGER, title TEXT, description TEXT, poster TEXT, subtitle TEXT)');
    final channel = db.prepare('INSERT OR REPLACE INTO channels VALUES (?, ?, ?)');
    final programme = db.prepare('INSERT INTO programmes VALUES (?, ?, ?, ?, ?, ?, ?)');
    final now = DateTime.now();
    final earliest = now.subtract(const Duration(days: 1));
    final latest = now.add(const Duration(days: 3));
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
              title, desc, node.getElement('icon')?.getAttribute('src') ?? '', subtitle]);
            count++;
          }
        }
      }
      db.execute('COMMIT');
      db.execute('CREATE INDEX programme_channel_start ON programmes(channel, start)');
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
    final query = db.prepare('SELECT start,stop,title,description,poster,$subtitleColumn FROM programmes WHERE channel=? ORDER BY start');
    try {
      for (final id in input.$2.toSet()) {
        if (id.isEmpty) continue;
        result[id] = [for (final p in query.select([id])) _Programme(p['title'] as String,
          DateTime.fromMillisecondsSinceEpoch(p['start'] as int, isUtc: true),
          DateTime.fromMillisecondsSinceEpoch(p['stop'] as int, isUtc: true), p['description'] as String, poster: p['poster'] as String, subtitle: p['subtitle'] as String? ?? '')];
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
    final stmt=db.prepare('SELECT channel,start,stop,title,description,poster,$subtitle FROM programmes WHERE stop>=? ORDER BY start');
    try{
      final cursor=stmt.selectCursor([DateTime.now().millisecondsSinceEpoch]);
      while(cursor.moveNext()){
        final p=cursor.current;
        final title=p['title'] as String;
        final normalized=_normalizeIptvSearch(epgPlainText(title));
        if(!terms.every(normalized.contains))continue;
        result.add((p['channel'] as String,_Programme(title,DateTime.fromMillisecondsSinceEpoch(p['start'] as int,isUtc:true),DateTime.fromMillisecondsSinceEpoch(p['stop'] as int,isUtc:true),p['description'] as String,poster:p['poster'] as String,subtitle:p['subtitle'] as String? ?? '')));
        if(result.length>=1500)break;
      }
    }finally{stmt.dispose();}
    return result;
  }finally{db.dispose();}
}
String _applyIptvNameRules(String name,_Channel c,Map<String,dynamic> custom,{String? skip}){
  final rules=custom['nameRules'] as Map?;
  for(final key in [jsonEncode([c.source,null]),jsonEncode([c.source,c.group])]){
    if(key==skip)continue;
    final r=rules?[key];if(r is! Map)continue;
    final prefix=r['prefix']?.toString()??'',suffix=r['suffix']?.toString()??'',find=r['find']?.toString()??'',replace=r['replace']?.toString()??'';
    final original=name;
    if(prefix.isNotEmpty&&name.startsWith(prefix))name=name.substring(prefix.length).trimLeft();
    if(suffix.isNotEmpty&&name.endsWith(suffix))name=name.substring(0,name.length-suffix.length).trimRight();
    if(find.isNotEmpty)name=name.replaceAll(find,replace);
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
class VisionDiscoverChannel {
  const VisionDiscoverChannel(this._channel, this.name, this.logo, this.programme, this.description, this.schedule, this.poster, this.subtitle, {this.start, this.stop});
  final DateTime? start, stop;
  double get progress { final a=start,z=stop; if(a==null||z==null||!z.isAfter(a))return 0; return (DateTime.now().difference(a).inMilliseconds/z.difference(a).inMilliseconds).clamp(0.0,1.0).toDouble(); }
  final _Channel _channel;
  final String name, logo, programme, description, schedule, poster, subtitle;
  String get id => _channel.favoriteId;
}

final visionDiscoverIptvChanged = ValueNotifier<int>(0);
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
  final lookupIds=<String>{...ids,for(final id in ids)if(principals[id]!=null)principals[id]!}.toList();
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
    var name = (custom['names'] as Map?)?[id] as String? ?? c.name;
    var logo = c.logo;
    _Programme? programme;
    final principal=found[principals[id]]??c;
    if (principal.epgSource.isNotEmpty) {
      final disk = File('${cache.path}/vision_epg_${_sourceId(principal.epgSource)}.sqlite');
      if (await disk.exists()) {
        try {
          final epgId = overrides[principal.favoriteId] as String? ?? principal.tvgId;
          final data = await compute(_readIndexedGuide, (disk.path, [epgId], true));
          if (prefs.getBool('vision_iptv_use_epg_names') == true && (custom['names'] as Map?)?[id] == null) name = data.names[epgId] ?? name;
          final source = (custom['logos'] as Map?)?[id] ?? prefs.getString('vision_iptv_logo_source') ?? 'epg';
          if (source != 'm3u' || logo.isEmpty) logo = data.logos[epgId] ?? logo;
          for (final p in data.programmes[epgId] ?? const <_Programme>[]) {
            if (!now.isBefore(p.start) && now.isBefore(p.stop)) { programme = p; break; }
          }
        } catch (_) {}
      }
    }
    name=_applyIptvNameRules(name,c,custom);
    result.add(VisionDiscoverChannel(c, name, logo, programme?.title ?? 'Sin información EPG', programme?.displayDescription ?? '', programme == null ? '' : '${clock(programme.start)} – ${clock(programme.stop)} · En emisión', programme?.poster ?? '', programme?.subtitle ?? '',start:programme?.start,stop:programme?.stop));
  }
  return result;
}

Future<void> openVisionDiscoverChannel(BuildContext context, VisionDiscoverChannel channel) async {
  await PlexTrailerPreview.stop();
  if (!context.mounted) return;
  await Navigator.of(context).push(MaterialPageRoute<void>(builder: (routeContext) => VisionIptvScreen(
    discoverChannel: channel,
    onExit: () { if (routeContext.mounted) Navigator.of(routeContext).pop(); },
  )));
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
        }
        debugPrint('[VisionDRM] invoking native player');
        await player.open(Media(channel.url), isLive: false, dashManifest: true,
          clearKeyLicense: localLicense, clearKeyLicenseUrl: licenseUrl);
      } else {
        await player.open(Media(channel.url), isLive: forceLiveHls);
      }
      debugPrint('[VisionDRM] open returned');
}

class VisionDiscoverPreview extends StatefulWidget {
  const VisionDiscoverPreview({super.key, required this.channel});
  final VisionDiscoverChannel channel;
  @override
  State<VisionDiscoverPreview> createState() => _VisionDiscoverPreviewState();
}
class _VisionDiscoverPreviewState extends State<VisionDiscoverPreview> {
  static Future<void> _queue = Future<void>.value();
  static Future<void> get settled => _queue;
  final _video = GlobalKey();
  Player? _player;
  StreamSubscription<void>? _frames;
  StreamSubscription<dynamic>? _previewErrors;
  bool _ready = false, _failed = false, _cancelled = false, _recordingBlocked=false, _checkingConnections=false;
  Timer? _delay,_connectionTimer;
  Future<void> _releasePreview() async {
    await _frames?.cancel();await _previewErrors?.cancel();_frames=null;_previewErrors=null;
    final player=_player;_player=null;
    if(mounted&&!_cancelled)setState(()=>_ready=false);
    if(player!=null){try{await player.dispose();}catch(_){}}
  }
  Future<void> _checkConnections() async {
    if(_cancelled||!mounted||_checkingConnections)return;
    _checkingConnections=true;
    try{
      await _visionRecorder.refreshConnections();
      if(_cancelled||!mounted)return;
      final blocked=_visionRecorder.connectionBlockers(widget.channel._channel,reserveSoon:true).isNotEmpty;
      if(blocked==_recordingBlocked)return;
      setState(()=>_recordingBlocked=blocked);
      _queue=_queue.then((_)async{if(_cancelled||!mounted)return;if(_recordingBlocked){await _releasePreview();}else if(_player==null){await _start();}}).catchError((Object _){});
    }catch(_){}finally{_checkingConnections=false;}
  }
  @override
  void initState() {
    super.initState();
    _connectionTimer=Timer.periodic(const Duration(seconds:1),(_)=>unawaited(_checkConnections()));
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
      final c = widget.channel._channel;
      await _visionRecorder.refreshConnections();
      if(_cancelled||!mounted)return;
      if(_visionRecorder.connectionBlockers(c,reserveSoon:true).isNotEmpty){setState(()=>_recordingBlocked=true);return;}
      if(_recordingBlocked)setState(()=>_recordingBlocked=false);
      if(_player!=null)return;
      final player = Player(useExoPlayer: useExo, hardwareDecoding: true);
      _player = player;
      _previewErrors = player.streams.error.listen((_) { if (mounted && !_cancelled) setState(() => _failed = true); });
      _frames = player.streams.playbackRestart.listen((_) {
        if (mounted && !_cancelled) { setState(() { _ready = true; _failed = false; }); _resize(); }
      });
      setState(() {});
      try {
        if (useExo) await player.setProperty('tunneled-playback', 'no');
        await player.setProperty('hwdec', 'mediacodec,mediacodec-copy');
      } catch (_) {}
      if (_cancelled || !mounted) return;
      if(_recordingBlocked||_visionRecorder.connectionBlockers(c,reserveSoon:true).isNotEmpty){setState(()=>_recordingBlocked=true);await _releasePreview();return;}
      await _openVisionIptvMedia(player, c, useExo, prefs.getBool('vision_iptv_force_hls') ?? false);
      if (!_cancelled && mounted) _resize();
    } catch (_) {
      if (mounted && !_cancelled) setState(() => _failed = true);
    }
  }
  void _resize() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || _cancelled || _player == null) return;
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
    _delay?.cancel();_connectionTimer?.cancel();
    _queue = _queue.then((_) async {
      await _frames?.cancel();
      await _previewErrors?.cancel();
      final player = _player;
      _player = null;
      if (player != null) { try { await player.dispose(); } catch (_) {} }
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
        child: Video(player: _player!),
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
  const VisionIptvScreen({super.key, this.settingsOnly = false, this.onExit, this.discoverChannel});
  final VisionDiscoverChannel? discoverChannel;
  final VoidCallback? onExit;
  final bool settingsOnly;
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
    if (widget.discoverChannel != null) _openWhenLoaded = true;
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
    _restoring = false;
    if (widget.settingsOnly) { if (mounted) setState(() => _settingsPrefs = prefs); return; }
    if (!widget.settingsOnly && _openWhenLoaded && !_guideOpen) { _scheduleEntry(); return; }
    if (!widget.settingsOnly) {
      if (_quickStart && _resumeChannel != null && _channels.isEmpty && !_guideOpen) {
        if (_openWhenLoaded) unawaited(_openUnifiedGuide());
      } else if (_loadedPlaylist != _listSignature || _channels.isEmpty) { await _ensureCatalog(); }
      else { unawaited(_loadGuide(cacheOnly:true)); }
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
  void _scheduleEntry() { WidgetsBinding.instance.addPostFrameCallback((_) { if (mounted && _openWhenLoaded && !_guideOpen) unawaited(_openUnifiedGuide()); }); WidgetsBinding.instance.ensureVisualUpdate(); }
  Future<void> _openUnifiedGuide() async {
    if (!mounted || _guideOpen) return;
    if (_restoring) { _openWhenLoaded = true; return; }
    if (_lists.isEmpty) { await _openInitialSettings(); return; }
    if (_channels.isEmpty && !(_quickStart && _resumeChannel != null)) { _openWhenLoaded = true; await _ensureCatalog(); if (!mounted || _guideOpen || !_openWhenLoaded) return; if (_channels.isEmpty) { setState(()=>_openWhenLoaded=false); _entry.requestFocus(); return; } }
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
      await Navigator.of(context).push(MaterialPageRoute<void>(
        builder: (_) => _configuredPlayer(prefs, custom, ordered, index, first, resume: resume)));
    } finally {
      _guideOpen = false;
      if (mounted) unawaited(_restore());
      if (mounted) { if (widget.onExit != null && _lists.any((l) => l['active'] == 'true')) { widget.onExit!(); } else { _entry.requestFocus(); } }
    }
  }

  _IptvPlayer _configuredPlayer(SharedPreferences prefs, Map<String,dynamic> custom, List<_Channel> ordered, int index, int first, {_Channel? resume, bool settingsOnly = false}) =>
      _IptvPlayer(settingsOnly: settingsOnly, fromDiscover:widget.discoverChannel!=null, startFullscreen: !settingsOnly && _quickStart && index >= 0, quickStart: _quickStart, showLoadingIndicator: prefs.getBool('vision_iptv_show_loading_indicator') ?? false, showGuidePreview: prefs.getBool('vision_iptv_guide_preview') ?? true, bannerOpacity: prefs.getInt('vision_iptv_banner_opacity') ?? 93, showBannerPoster: prefs.getBool('vision_iptv_banner_poster') ?? true, showBannerTechnical: prefs.getBool('vision_iptv_banner_technical') ?? false, showRecent: prefs.getBool('vision_iptv_show_recent') ?? true, recentLimit: prefs.getInt('vision_iptv_recent_limit') ?? 30, showAllGroups: prefs.getBool('vision_iptv_show_all_groups') ?? true, onAutomaticRefresh:_automaticRefresh, hasManualRefresh:()=>_hasManualRefresh, queueManualList:_queueManualList, queueManualGuide:_queueManualGuide, epgUpdatedLabel:()=>_epgUpdatedLabel, prepareCatalog: !settingsOnly && resume != null ? () => _prepareResumeCatalog(resume,custom) : null, channel: settingsOnly || ordered.isEmpty ? null : index >= 0 ? ordered[index] : ordered[first < 0 ? 0 : first], channels: ordered,
          guide: _guide, guideSource: _guideNotifier, allChannels: ordered,
          favoriteOrder: () => _favorites.toList(), onFavoriteOrder: _reorderFavorites, onBulkFavorites: _bulkFavorites, onReloadLists: _reloadListsInPlayer,
          listStatuses: _listStatuses, listGroups: _listGroups, isHidden: _hidden, isIndividuallyHidden: _individuallyHidden, listError: () => _error,
          custom: custom, customKey: _customKey, epgLogos: () => _epgLogos, logoSource: prefs.getString('vision_iptv_logo_source') ?? 'epg', useEpgNames: prefs.getBool('vision_iptv_use_epg_names') ?? false, passthrough: _passthrough, afr: _afr,
          onFavorite: _toggleFavorite, isFavorite: (c) => _favorites.contains(c.favoriteId), onFullscreen: _rememberChannel,
          recent: () => List.unmodifiable(_recent), onTuned: (c) async { await _rememberChannel(c); final prefs = await SharedPreferences.getInstance(); if (!_activeChannelSource(prefs, c)) return; _recent = [c.favoriteId, ..._recent.where((id) => id != c.favoriteId)].take(50).toList(); await prefs.setStringList('vision_iptv_recent', _recent); visionDiscoverIptvChanged.value++; },
          onRefreshGuide: _refreshGuideNow, guideStatus: () => _epgStatus, onGuidePage: _requestGuidePage, onProgrammeSearch:_searchProgrammes,
          bannerSeconds: _bannerSeconds, epgNames: (c) => _epgCatalogues[_epgPrincipal(c).epgSource] ?? {}, rawEpgId: _rawEpgId, epgId: _resolvedEpgId,
          onAssociationsChanged: () async {_setAssociationPrincipals(custom);await _requestGuidePage(_requestedGuideChannels);},
          onAssignEpg: (c, id) async { c=_epgPrincipal(c); if (id == null) { _epgOverrides.remove(c.favoriteId); } else { _epgOverrides[c.favoriteId] = id; } final prefs = await SharedPreferences.getInstance(); await prefs.setString('vision_iptv_epg_overrides', jsonEncode(_epgOverrides)); await _reloadIndexedGuide(); },
          useExoPlayer: _useExoPlayer, tunneling: _tunneling, buffer: _buffer, forceHls: _forceHls );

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
  Future<void> _requestGuidePage(List<_Channel> channels) async {
    _requestedGuideChannels = channels.take(32).toList();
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
        for (final entry in bySource.entries) {
          final path = _guidePaths[entry.key];
          if (path == null) continue;
          try {
            final data = await compute(_readIndexedGuide,(path,entry.value.toList(),false));
            for (final p in data.programmes.entries) programmes[_epgKey(entry.key,p.key)] = p.value;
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
        final data = await compute(_readIndexedGuide,(entry.value,<String>[],true));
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
            if (!force && (!automatic || hours == 0 || DateTime.now().difference(updated) < Duration(hours:hours))) continue;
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
        if (changed || (!automatic && _guide.isEmpty)) await _reloadIndexedGuide();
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
      if (!background) { _guide = {}; _guideNotifier.value = {}; _epgCatalogues.clear(); _epgLogos = {}; }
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
    if (widget.settingsOnly) {
      final prefs = _settingsPrefs;
      if (prefs == null) return const Scaffold(body: Center(child: CircularProgressIndicator()));
      return _configuredPlayer(prefs, _readIptvMap(prefs.getString(_customKey)), <_Channel>[], -1, -1, settingsOnly: true);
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
  const _IptvPlayer({this.settingsOnly = false, this.fromDiscover=false, required this.startFullscreen, required this.quickStart, required this.showLoadingIndicator, required this.showGuidePreview, required this.bannerOpacity, required this.showBannerPoster, required this.showBannerTechnical, required this.showRecent, required this.recentLimit, required this.showAllGroups, required this.onAutomaticRefresh, required this.hasManualRefresh, required this.queueManualList, required this.queueManualGuide, required this.epgUpdatedLabel, this.prepareCatalog, required this.favoriteOrder, required this.onFavoriteOrder, required this.onBulkFavorites, required this.onReloadLists, required this.listStatuses, required this.listGroups, required this.isHidden, required this.isIndividuallyHidden, required this.listError, required this.onFullscreen, required this.bannerSeconds, required this.epgNames, required this.rawEpgId, required this.epgId, required this.onAssignEpg, required this.onAssociationsChanged, required this.recent, required this.onTuned, required this.onRefreshGuide, required this.onGuidePage, required this.onProgrammeSearch, required this.guideStatus, required this.channel, required this.channels, required this.guide, required this.guideSource, required this.allChannels, required this.onFavorite, required this.isFavorite, required this.useExoPlayer, required this.tunneling, required this.buffer, required this.forceHls, required this.custom, required this.customKey, required this.epgLogos, required this.logoSource, required this.useEpgNames, required this.passthrough, required this.afr});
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
  bool _idleClosing = false;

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
    try {
      return await showDialog<T>(context: context, barrierColor: barrierColor, builder: (ctx) {
        _consultationRoute = ModalRoute.of(ctx);
        return builder(ctx);
      });
    } finally {
      _consultationRoute = previous;
    }
  }

  void _checkConsultationIdle() {
    if(_editingChannelOrder||_editingGroupOrder||_checkingReminders||_reminderAlertId!=null||_recordingsOpen)return;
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
  static const _bannerChoices = [2, 3, 4, 5, 7, 10, 15, 0];
  int _settingsIndex = 0;
  String? _settingsSection;
  static final _settingsSections = ['section_lists','section_guide','section_reminders','section_recordings','section_appearance','section_playback','section_behavior','section_backup',if(Platform.isAndroid)'section_smb','section_remote_help'];
  static const _settingsSectionLabels = <String,String>{'section_lists':'Listas IPTV','section_guide':'Guía de programación','section_reminders':'Recordatorios','section_recordings':'Grabaciones','section_appearance':'Interfaz y apariencia','section_playback':'Reproducción','section_behavior':'Comportamiento','section_backup':'Copia de seguridad','section_smb':'Almacenamiento en red','section_remote_help':'Guía de uso del mando'};
  void _resetSettingsScroll() { if (_settingsScroll.hasClients) _settingsScroll.jumpTo(0); }
  void _leaveSettingsSection() { final section = _settingsSection; setState(() { _settingsSection = null; _settingsIndex = _settingsSections.indexOf(section ?? '').clamp(0,_settingsSections.length-1).toInt(); }); WidgetsBinding.instance.addPostFrameCallback((_) { if (!mounted || !_settingsOpen || !_settingsScroll.hasClients) return; final p = _settingsScroll.position; _settingsScroll.jumpTo((_settingsIndex*44.0-p.viewportDimension/2+22).clamp(0.0,p.maxScrollExtent).toDouble()); }); }
  String _settingsUrl = '', _settingsEpg = '', _settingsBuffer = 'minimum';
  bool _settingsExo = true, _settingsHls = false, _settingsTunnel = false;
  bool _settingsPassthrough = false, _settingsAfr = false;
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
  List<_Channel>? _pendingAutoChannels;
  bool get _autoQuiet => mounted && !_editingChannelOrder && !_editingGroupOrder && !_exiting && !_preparingCatalog && !_switching && !_zooming && !_afrSwitching && !_dialogBusy && !_applyingLists && !_settingsOpen && !_menuOpen && !_fastScroll && !_listsDirty && _ready && !_failed && DateTime.now().difference(_lastInteraction)>=const Duration(seconds:8) && (_autoFirstReady == null || DateTime.now().difference(_autoFirstReady!)>=const Duration(seconds:10));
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
      _scrollPreview();
      if (_verticalGuide) _scrollVerticalBoth();
    } catch (_) {
      if (mounted) setState(() { _preparingCatalog = false; _catalogError = 'No se pudo preparar la guía'; _groupFocus = true; });
    }
  }
  String _name(_Channel c)=>_applyIptvNameRules(_baseChannelName(c),c,widget.custom);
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
    final choice = (widget.custom['logos'] as Map?)?[c.favoriteId] as String? ?? _logoSource;
    final epg = widget.epgLogos()[widget.epgId(c)] ?? '';
    return choice == 'm3u' ? (c.logo.isNotEmpty ? c.logo : epg) : (epg.isNotEmpty ? epg : c.logo);
  }
  Future<void> _saveCustom() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(widget.customKey, jsonEncode(widget.custom));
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
  Timer? _leftHold, _backHold;
  bool _leftLong = false, _backLong = false;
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
    if(_editingGroupOrder)_finishGroupOrder();
    if(_editingChannelOrder)_finishChannelOrder();
    setState(() => _exiting = true);
    if (!widget.settingsOnly) await _close();
    if (mounted) Navigator.of(context).pop();
  }
  void _stepProgramme(int delta) {
    final entries = _guide[widget.epgId(widget.channels[_highlightIndex])] ?? const <_Programme>[];
    if (entries.isEmpty) { _programmeIndex = -1; if (delta == 0) _guideAnchor = null; return; }
    final visible = _programmes(_highlightIndex);
    final selected = _programmeIndex >= 0 && _programmeIndex < visible.length ? visible[_programmeIndex] : null;
    final now = DateTime.now();
    if (delta == 0) {
      _guideAnchor = null;
      _programmeIndex = visible.indexWhere((p) => !now.isBefore(p.start) && now.isBefore(p.stop));
      return;
    }
    final anchor = _guideAnchor ?? now;
    var index = selected == null ? entries.indexWhere((p) => p.stop.isAfter(anchor)) : entries.indexOf(selected) + delta;
    if (selected == null && delta < 0) index--;
    if (selected == null && index < 0 && delta < 0) index = entries.length - 1;
    if (index < 0 || index >= entries.length) return;
    final target = entries[index];
    final start = _windowStart;
    if (!target.stop.isAfter(start) || !target.start.isBefore(start.add(const Duration(hours: 2)))) {
      final now = DateTime.now();
      final base = DateTime(now.year, now.month, now.day, now.hour, now.minute < 30 ? 0 : 30);
      _timeShift = (target.start.difference(base).inSeconds / 1800).floor();
    }
    _programmeIndex = _programmes(_highlightIndex).indexOf(target);
    _guideAnchor = !now.isBefore(target.start) && now.isBefore(target.stop) ? null : target.start;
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
          TextButton(style:_iptvDialogButtonStyle,onPressed:()=>Navigator.pop(ctx,'sources'),child:const Text('Gestionar fuentes alternativas')),
          if(_canAddToSourceGroup(c))TextButton(style:_iptvDialogButtonStyle,onPressed:()=>Navigator.pop(ctx,'addSourceGroup'),child:const Text('Añadir a grupo de fuentes alternativas')),
          TextButton(style:_iptvDialogButtonStyle,onPressed:()=>Navigator.pop(ctx),child:const Text('Cancelar')),
        ]));});}finally{_searchContextRoute=null;}
        if(action=='favorite')await widget.onFavorite(c);
        if(action=='sources')await _manageSources(c);
        if(action=='addSourceGroup')await _addToSourceGroup(c);
      },onProgramme:(hit) async {
        final p=hit.programme!;
        await showDialog<void>(context:context,builder:(ctx)=>AlertDialog(title:Text(epgPlainText(p.title)),content:SingleChildScrollView(child:Column(mainAxisSize:MainAxisSize.min,crossAxisAlignment:CrossAxisAlignment.start,children:[Text('${_name(hit.channel)} · ${_dateLabel(p.start)} ${_clock(p.start)} – ${_clock(p.stop)}'),const SizedBox(height:10),if(p.poster.startsWith('http'))Image.network(p.poster,height:100,errorBuilder:(_,__,___)=>const SizedBox.shrink()),Text(epgPlainText(p.displayDescription))])),actions:[TextButton(autofocus:true,style:_iptvDialogButtonStyle,onPressed:()=>Navigator.pop(ctx),child:const Text('Cerrar'))]));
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
    else{_rememberTuneContext();unawaited(_saveTuneContext());}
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
    final prefs = await SharedPreferences.getInstance();
    if (!mounted || (!widget.settingsOnly && !_menuOpen && !(_verticalGuide && _verticalColumn==-2)) || _exiting) return;
    setState(() {
      _reminderMinutes=prefs.getInt('vision_iptv_reminder_minutes')??5;
      _reminderAuto=prefs.getBool('vision_iptv_reminder_auto')??false;
      _reminders..clear()..addAll(_readIptvMap(prefs.getString(_reminderPref)));
      _canBackup = _iptvLists(prefs).isNotEmpty;
      _settingsUrl = prefs.getString('vision_iptv_url') ?? '';
      _settingsEpg = _defaultEpgUrl(prefs);
      _settingsExo = prefs.getBool('vision_iptv_exo') ?? true;
      _useEpgNames = prefs.getBool('vision_iptv_use_epg_names') ?? false;
      _quickStartSetting = prefs.getBool('vision_iptv_quick_start') ?? true;
      _showLoadingIndicator = prefs.getBool('vision_iptv_show_loading_indicator') ?? false;
      _listRefreshEntry = prefs.getBool('vision_iptv_list_refresh_entry') ?? true;
      _epgRefreshEntry = prefs.getBool('vision_iptv_epg_refresh_entry') ?? true;
      _listRefreshHours = _refreshHours(prefs,false); _epgRefreshHours = _refreshHours(prefs,true);
      _settingsHls = prefs.getBool('vision_iptv_force_hls') ?? false;
      _settingsTunnel = prefs.getBool('vision_iptv_tunneling') ?? false;
      _settingsPassthrough = prefs.getBool('vision_iptv_passthrough') ?? false;
      _settingsAfr = prefs.getBool('vision_iptv_afr') ?? false;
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
    _playerFocus.requestFocus();
  }

  Future<void> _applyListChanges({bool keepSettings = false}) async {
    if (_applyingLists || _switching) return;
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
      if (next.isEmpty) { _listsDirty = false; _refreshListIds.clear(); await _exitIptv(); return; }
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
      _scrollPreview(); _scrollGroup(); if (_verticalGuide) _scrollVerticalBoth(); _scheduleResize();
    } catch (_) { if (mounted) setState(() => _menuStatus = 'No se pudieron aplicar las listas'); }
    finally { if (mounted) { setState(() => _applyingLists = false); _playerFocus.requestFocus(); } }
  }

  List<String> get _settingKeys {
    switch (_settingsSection) {
      case 'section_lists': return ['lists','refresh_all','list_refresh_entry','list_refresh_hours','show_recent',if(_showRecent)'recent_limit','show_all_groups','back'];
      case 'section_reminders': return ['reminder_minutes','reminder_auto','reminders','back'];
      case 'section_recordings': return ['rec_storage',if(Platform.isAndroid)'rec_files',if(Platform.isAndroid)'rec_diagnostics','rec_before','rec_after','rec_total','rec_provider','rec_notice',if(Platform.isAndroid)'rec_alarm','back'];
      case 'section_guide': return ['guide_preview','epg','epg_refresh_entry','epg_refresh_hours','epg_updated','refresh','back'];
      case 'section_appearance': return ['logos','epg_names','banner','banner_opacity','banner_poster','banner_technical','loading_indicator','back'];
      case 'section_playback': return ['player',if (_settingsExo) ...['format','tunnel'] else 'buffer','passthrough','afr','back'];
      case 'section_behavior': return ['quick_start','back'];
      case 'section_backup': return [if(_canBackup)'backup','restore',if(Platform.isAndroid)...[if(_canBackup)'smb_backup','smb_restore'],'back'];
      case 'section_smb': return ['smb_config','smb_test','back'];
      default: return [..._settingsSections,'back'];
    }
  }

  Future<String?> _askListField(String label, String initial, {required bool isUrl, bool secret = false}) async {
    final controller = TextEditingController(text: initial);
    final result = await showDialog<String>(context: context, barrierColor: Colors.black26, builder: (ctx) => AlertDialog(
      backgroundColor: const Color(0xFF242A36), title: Text(label),
      content: SizedBox(width: 420, child: TextField(controller: controller, autofocus: true,
        keyboardType: TextInputType.text, obscureText: secret, autocorrect: !secret, enableSuggestions: !secret, textInputAction: TextInputAction.done,
        onSubmitted: (v) => Navigator.pop(ctx, v))),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancelar')),
        FilledButton(onPressed: () => Navigator.pop(ctx, controller.text), child: const Text('Guardar')),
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
    await showDialog<void>(context:context,barrierDismissible:false,builder:(ctx)=>ValueListenableBuilder<bool>(valueListenable:done,builder:(_,finished,__)=>PopScope(canPop:finished,child:AlertDialog(title:const Text('Actualizar programación'),content:ValueListenableBuilder<String>(valueListenable:status,builder:(_,label,__)=>Column(mainAxisSize:MainAxisSize.min,children:[Text(label),if(!finished)const Padding(padding:EdgeInsets.only(top:16),child:LinearProgressIndicator())])),actions:[TextButton(autofocus:finished,onPressed:finished?()=>Navigator.pop(ctx):null,child:const Text('Cerrar'))]))));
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
          return AlertDialog(backgroundColor: const Color(0xFF1B202A), title: Text(title),
            content: SizedBox(width: 400, child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
              for(final id in ids) Padding(padding:const EdgeInsets.only(bottom:8),child:Text('${ids.length>1?(_sourceLabels[id]??'Lista IPTV')+' · ':''}${states[id]?.label??'Conectando…'}')),
              if (!finished) const Padding(padding: EdgeInsets.only(top: 16), child: LinearProgressIndicator()),
              if(finished) Text(_menuStatus),
            ])),
            actions: [TextButton(autofocus: finished, style: _iptvDialogButtonStyle, onPressed: finished ? () => Navigator.pop(ctx) : null, child: const Text('Cerrar'))]);
        }))));
    await task;
    done.dispose();
  }

  ButtonStyle get _listPanelButton => ButtonStyle(
    alignment: Alignment.centerLeft,
    padding: const WidgetStatePropertyAll(EdgeInsets.symmetric(horizontal:14,vertical:8)),
    shape: WidgetStatePropertyAll(RoundedRectangleBorder(borderRadius:BorderRadius.circular(8))),
    backgroundColor: WidgetStateProperty.resolveWith((states)=>states.contains(WidgetState.focused)?const Color(0xFF90CAF9):const Color(0xFF242A36)),
    foregroundColor: WidgetStateProperty.resolveWith((states)=>states.contains(WidgetState.focused)?const Color(0xFF10151D):Colors.white),
  );

  Widget _listEditorRow(String label,String value,VoidCallback action,{IconData icon=Icons.edit,FocusNode? focusNode,bool autofocus=false,bool opens=true}) =>
    Focus(onKeyEvent:(_,event){if(event.logicalKey!=LogicalKeyboardKey.arrowRight)return KeyEventResult.ignored;if(event is KeyUpEvent&&opens)action();return KeyEventResult.handled;},child:Padding(padding:const EdgeInsets.only(bottom:5),child:TextButton(
      focusNode:focusNode,autofocus:autofocus,style:_listPanelButton,onPressed:action,
      child:Row(children:[Icon(icon,size:18),const SizedBox(width:12),Expanded(child:Text(label,maxLines:1,overflow:TextOverflow.ellipsis)),Flexible(child:Text(value,maxLines:1,overflow:TextOverflow.ellipsis,textAlign:TextAlign.end,style:const TextStyle(fontSize:13))),const SizedBox(width:10),if(opens)const Icon(Icons.chevron_right,size:18) else const SizedBox(width:18)]))));

  Future<void> _manageLists() async {
    final prefs = await SharedPreferences.getInstance();
    if (!mounted) return;
    final lists = _iptvLists(prefs);
    var last = -1;
    while (mounted) {
      final action = await showDialog<int>(context:context,barrierColor:Colors.black26,builder:(ctx)=>Dialog(
        backgroundColor:const Color(0xFF1B202A),shape:RoundedRectangleBorder(borderRadius:BorderRadius.circular(14)),
        child:ConstrainedBox(constraints:const BoxConstraints(maxWidth:620),child:Padding(padding:const EdgeInsets.all(18),child:Column(mainAxisSize:MainAxisSize.min,crossAxisAlignment:CrossAxisAlignment.stretch,children:[
          Row(children:[const Icon(Icons.list_alt,color:Color(0xFF90CAF9)),const SizedBox(width:10),const Expanded(child:Text('Listas IPTV',style:TextStyle(fontSize:21,fontWeight:FontWeight.bold))),Text('${lists.where((l)=>l['active']=='true').length} activas · ${lists.length} listas',style:const TextStyle(fontSize:12,color:Colors.white70))]),
          const SizedBox(height:12),
          _listEditorRow('Añadir nueva lista','',()=>Navigator.pop(ctx,-1),icon:Icons.add,autofocus:last<0||last>=lists.length),
          if(lists.length>1)_listEditorRow('Ordenar listas','',()=>Navigator.pop(ctx,-3),icon:Icons.swap_vert),
          if (lists.any((l)=>l['active']=='true')) _listEditorRow('Actualizar todas las listas','',()=>Navigator.pop(ctx,-2),icon:Icons.refresh,opens:false),
          Flexible(child:ListView.builder(shrinkWrap:true,itemCount:lists.length,itemBuilder:(_,i)=>ValueListenableBuilder<Map<String,_ListStatus>>(valueListenable:widget.listStatuses,builder:(_,states,__){
            final item=lists[i],active=item['active']=='true',status=states[item['id']];
            final updated=status?.updated;
            final info=active?status?.label??'Pendiente de carga':'Inactiva';
            return Padding(padding:const EdgeInsets.only(bottom:6),child:TextButton(autofocus:last==i,style:_listPanelButton,onPressed:()=>Navigator.pop(ctx,i),child:Row(children:[
              Icon(active?Icons.check_circle:Icons.pause_circle_outline,size:23),const SizedBox(width:12),
              Expanded(child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
                Row(children:[Expanded(child:Text(item['name']??'Lista IPTV',maxLines:1,overflow:TextOverflow.ellipsis,style:const TextStyle(fontSize:16,fontWeight:FontWeight.bold))),Text(_isXtream(item)?'Xtream Codes':'M3U',style:const TextStyle(fontSize:12))]),
                const SizedBox(height:3),Text('${active?'Activa · ':''}$info',maxLines:2,overflow:TextOverflow.ellipsis,style:const TextStyle(fontSize:13)),
                if(active&&updated!=null) Text('Actualizada: ${updated.day}/${updated.month}/${updated.year} ${_clock(updated)}',style:const TextStyle(fontSize:11)),
                if(active&&status!=null&&status.vod>0) Text('${status.vod} VOD descartados',style:const TextStyle(fontSize:11)),
              ])),const SizedBox(width:12),const Icon(Icons.chevron_right,size:20)
            ])));
          }))),
          const SizedBox(height:8),Align(alignment:Alignment.centerRight,child:TextButton(style:_iptvDialogButtonStyle,onPressed:()=>Navigator.pop(ctx),child:const Text('Cerrar'))),
        ])))));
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
      Future<void> edit(String k,String label)async{final v=await _askListField(label,value(k),isUrl:false);if(v!=null&&ctx.mounted)update(()=>draft[k]=v);}
      final preview={...widget.custom,'nameRules':{...rules,key:draft}};
      final changed=channels.where((c)=>_name(c)!=_applyIptvNameRules(_baseChannelName(c),c,preview)).take(4).toList();
      return AlertDialog(backgroundColor:const Color(0xFF1B202A),title:Text('Editar nombres · ${group??list?['name']??_sourceLabels[source]??'Lista IPTV'}'),content:SizedBox(width:580,child:SingleChildScrollView(child:Column(mainAxisSize:MainAxisSize.min,crossAxisAlignment:CrossAxisAlignment.stretch,children:[
        _listEditorRow('Eliminar prefijo',value('prefix'),()=>unawaited(edit('prefix','Eliminar prefijo')),autofocus:true),
        _listEditorRow('Eliminar sufijo',value('suffix'),()=>unawaited(edit('suffix','Eliminar sufijo'))),
        _listEditorRow('Buscar texto',value('find'),()=>unawaited(edit('find','Buscar texto'))),
        _listEditorRow('Reemplazar por',value('replace'),()=>unawaited(edit('replace','Reemplazar por'))),
        const SizedBox(height:8),Text(channels.isEmpty?'Vista previa no disponible hasta cargar la lista':'Vista previa · ${channels.length} canales'),
        for(final c in changed)Padding(padding:const EdgeInsets.only(top:4),child:Text('${_name(c)} → ${_applyIptvNameRules(_baseChannelName(c),c,preview)}',maxLines:2,overflow:TextOverflow.ellipsis,style:const TextStyle(color:Color(0xFF90CAF9)))),
        if(channels.isNotEmpty&&changed.isEmpty)const Text('Sin cambios en los nombres actuales',style:TextStyle(color:Colors.white70)),
      ]))),actions:[
        TextButton(style:_iptvDialogButtonStyle,onPressed:()=>Navigator.pop(ctx,'reset'),child:const Text('Restaurar originales')),
        TextButton(style:_iptvDialogButtonStyle,onPressed:()=>Navigator.pop(ctx),child:const Text('Cancelar')),
        TextButton(style:_iptvDialogButtonStyle,onPressed:()=>Navigator.pop(ctx,'save'),child:const Text('Aplicar cambios')),
      ]);
    }));
    if(result==null||!mounted)return;
    if(result=='reset'||draft.values.every((v)=>v.toString().isEmpty)){rules.remove(key);}else{rules[key]=draft;}
    setState(()=>widget.custom['nameRules']=rules);await _saveCustom();visionDiscoverIptvChanged.value++;
  }

  Future<Map<String,dynamic>?> _fetchListAccount(Map<String,String> list) async{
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
  Future<void> _showListAccount(Map<String,String> list) async{
    Future<Map<String,dynamic>?> task=_fetchListAccount(list);
    await showDialog<void>(context:context,builder:(ctx)=>StatefulBuilder(builder:(ctx,update)=>AlertDialog(
      backgroundColor:const Color(0xFF1B202A),title:Text('Información · ${list['name']??'Lista IPTV'}'),
      content:SizedBox(width:460,child:FutureBuilder<Map<String,dynamic>?>(future:task,builder:(_,snap){
        if(snap.connectionState!=ConnectionState.done)return const Center(heightFactor:2,child:CircularProgressIndicator());
        if(snap.hasError)return const Text('No se pudo consultar la información del servidor.');
        final m=snap.data;if(m==null)return const Text('Esta lista no proporciona información de cuenta Xtream compatible.');
        DateTime? date(String k){final n=int.tryParse(m[k]?.toString()??'');return n==null||n<=0?null:DateTime.fromMillisecondsSinceEpoch(n*1000);}
        String fmt(DateTime? d)=>d==null?'No informado':'${d.day}/${d.month}/${d.year}';
        String value(String k)=>m[k]?.toString()??'No informado';
        final expiry=date('exp_date'),remaining=expiry?.difference(DateTime.now()).inDays,max=int.tryParse(value('max_connections')),active=int.tryParse(value('active_cons'));
        Widget row(String label,String v,{Color? color})=>Padding(padding:const EdgeInsets.symmetric(vertical:5),child:Row(children:[Expanded(child:Text(label)),Text(v,style:TextStyle(color:color,fontWeight:FontWeight.w600))]));
        return Column(mainAxisSize:MainAxisSize.min,children:[
          row('Estado',value('status')),row('Fecha de creación',fmt(date('created_at'))),row('Caducidad',fmt(expiry),color:remaining==null?null:remaining<7?Colors.redAccent:remaining<30?Colors.amber:null),
          row('Días restantes',remaining==null?'No informado':remaining<0?'Caducada':'$remaining'),
          const Divider(),row('Conexiones máximas',value('max_connections')),row('Conexiones activas',value('active_cons')),row('Conexiones disponibles',max==null||active==null||max<=0?'No informado':'${(max-active).clamp(0,max)}'),row('Tipo de cuenta',value('is_trial')=='1'?'Prueba':value('is_trial')=='0'?'Suscripción':'No informado'),
        ]);
      })),actions:[TextButton(autofocus:true,style:_iptvDialogButtonStyle,onPressed:()=>update(()=>task=_fetchListAccount(list)),child:const Text('Actualizar información')),TextButton(style:_iptvDialogButtonStyle,onPressed:()=>Navigator.pop(ctx),child:const Text('Cerrar'))],
    )));
  }

  Future<void> _editListPanel(SharedPreferences prefs,List<Map<String,String>> lists,int index) async {
    final fresh=index<0;
    final original=fresh?<String,String>{}:Map<String,String>.of(lists[index]);
    final draft=<String,String>{'type':'m3u','active':'true','excludeVod':'true',...original};
    final nodes=<String,FocusNode>{};
    FocusNode node(String key)=>nodes.putIfAbsent(key,()=>FocusNode());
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
    final result=await showDialog<String>(context:context,barrierDismissible:false,builder:(ctx)=>StatefulBuilder(builder:(ctx,update){
      Future<void> edit(String key,String label,{bool url=false,bool secret=false}) async {
        if(busy)return;busy=true;
        final value=await _askListField(label,draft[key]??'',isUrl:url,secret:secret);
        busy=false;if(!ctx.mounted)return;
        if(value!=null)update((){draft[key]=key=='password'?value:value.trim();error='';});
        node(key).requestFocus();
      }
      Widget field(String key,String label,String value,VoidCallback action,{IconData icon=Icons.edit,bool autofocus=false})=>_listEditorRow(label,value,action,icon:icon,focusNode:node(key),autofocus:autofocus,opens:!const {'type','active','interval','excludeVod','refresh','delete'}.contains(key));
      return Dialog(backgroundColor:const Color(0xFF1B202A),shape:RoundedRectangleBorder(borderRadius:BorderRadius.circular(14)),child:ConstrainedBox(constraints:const BoxConstraints(maxWidth:620),child:Padding(padding:const EdgeInsets.all(18),child:Column(mainAxisSize:MainAxisSize.min,crossAxisAlignment:CrossAxisAlignment.stretch,children:[
        Text(fresh?'Nueva lista IPTV':'Editar lista IPTV',style:const TextStyle(fontSize:21,fontWeight:FontWeight.bold)),
        if(!fresh) Padding(padding:const EdgeInsets.only(top:4),child:Text(_isXtream(draft)?'Xtream Codes':'M3U',style:const TextStyle(color:Color(0xFF90CAF9),fontSize:13))),
        const SizedBox(height:12),
        Flexible(child:SingleChildScrollView(child:Column(crossAxisAlignment:CrossAxisAlignment.stretch,children:[
          field('name','Nombre',(draft['name']??'').isEmpty?'Sin configurar':draft['name']!,()=>unawaited(edit('name','Nombre de la lista')),autofocus:true),
          if(fresh)field('type','Tipo',_isXtream(draft)?'Xtream Codes':'M3U',()=>update((){draft['type']=_isXtream(draft)?'m3u':'xc';if(_isXtream(draft))draft['excludeVod']='true';error='';}),icon:Icons.swap_horiz),
          field('url',_isXtream(draft)?'URL servidor':'URL M3U',configured('url'),()=>unawaited(edit('url',_isXtream(draft)?'URL del servidor Xtream':'URL M3U',url:true))),
          if(_isXtream(draft))...[
            field('user','Usuario',configured('user'),()=>unawaited(edit('user','Usuario',secret:true))),
            field('password','Contraseña',configured('password'),()=>unawaited(edit('password','Contraseña',secret:true))),
          ],
          field('epg','URL EPG',(draft['epg']??'').isEmpty?'Automática / predeterminada':'Configurada',()=>unawaited(edit('epg','URL EPG (vacía = predeterminada)',url:true))),
          field('active','Estado',draft['active']=='true'?'Activa':'Inactiva',()=>update(()=>draft['active']=draft['active']=='true'?'false':'true'),icon:Icons.power_settings_new),
          field('interval','Intervalo de actualización',draft['refreshHours']==null?'Predeterminado · ${_refreshLabel(_refreshHours(prefs,false))}':_refreshLabel(_listInterval(prefs,draft)),()=>update((){
            final values = <int>[-1,..._listRefreshChoices];
            final current = int.tryParse(draft['refreshHours']??'')??-1;
            final next = values[(values.indexOf(current)+1)%values.length];
            if(next<0){draft.remove('refreshHours');}else{draft['refreshHours']='$next';}
          }),icon:Icons.timer),
          if(!_isXtream(draft))field('excludeVod','Excluir VOD',_excludeVod(draft)?'Sí':'No',()=>update(()=>draft['excludeVod']=_excludeVod(draft)?'false':'true'),icon:Icons.video_library),
          if(!fresh)...[
            field('names','Editar nombres de canales','Prefijos y sufijos',()async{if(busy)return;busy=true;await _editNames(original['id']!,null,list:original);busy=false;if(ctx.mounted)node('names').requestFocus();},icon:Icons.edit),
            field('account','Información de la lista','Caducidad y conexiones',()async{if(busy)return;busy=true;await _showListAccount(original);busy=false;if(ctx.mounted)node('account').requestFocus();},icon:Icons.info_outline),
            field('groups','Gestionar grupos','${_hiddenGroups(draft).length} ocultos',()async{
              if(busy)return;busy=true;
              final hidden=await _manageListGroups(draft,widget.listGroups(original));
              busy=false;if(!ctx.mounted)return;
              if(hidden!=null){final encoded=jsonEncode(hidden.toList()); original['hiddenGroups']=encoded; lists[index]=Map<String,String>.of(original); await _saveLists(prefs,lists); if(ctx.mounted)update(()=>draft['hiddenGroups']=encoded);}
              if(ctx.mounted)node('groups').requestFocus();
            },icon:Icons.folder_open),
            field('groupOrder','Ordenar grupos','',()async{
              if(busy)return;busy=true;
              await _orderGroups(original['id']!,widget.listGroups(original));
              busy=false;if(ctx.mounted)node('groupOrder').requestFocus();
            },icon:Icons.swap_vert),
            field('hiddenChannels','Canales ocultos','${_hiddenChannels(draft).length}',()async{
              if(busy)return;busy=true;
              final hidden=await _manageHiddenChannels(draft);
              busy=false;if(!ctx.mounted)return;
              if(hidden!=null){final encoded=jsonEncode(hidden.toList()); original['hiddenChannels']=encoded; lists[index]=Map<String,String>.of(original); await _saveLists(prefs,lists); if(ctx.mounted)update(()=>draft['hiddenChannels']=encoded);}
              if(ctx.mounted)node('hiddenChannels').requestFocus();
            },icon:Icons.visibility_off),
            if(original['active']=='true')field('refresh','Actualizar lista','Ahora',()async{
              if(busy)return;busy=true;await _refreshListNow(original);busy=false;if(ctx.mounted)node('refresh').requestFocus();
            },icon:Icons.refresh),
            field('delete','Eliminar lista','',()async{
              final yes=await showDialog<bool>(context:ctx,builder:(confirm)=>AlertDialog(title:const Text('Eliminar lista IPTV'),content:Text('¿Eliminar ${original['name']??'esta lista'}?'),actions:[
                TextButton(autofocus:true,style:_iptvDialogButtonStyle,onPressed:()=>Navigator.pop(confirm,false),child:const Text('Cancelar')),
                TextButton(style:_iptvDialogButtonStyle,onPressed:()=>Navigator.pop(confirm,true),child:const Text('Eliminar')),
              ]));
              if(ctx.mounted&&yes==true)Navigator.pop(ctx,'delete');
              else if(ctx.mounted)node('delete').requestFocus();
            },icon:Icons.delete_outline),
          ],
        ]))),
        if(error.isNotEmpty) Padding(padding:const EdgeInsets.only(top:5),child:Text(error,style:const TextStyle(color:Color(0xFF90CAF9),fontSize:12))),
        const SizedBox(height:8),
        Row(mainAxisAlignment:MainAxisAlignment.end,children:[
          TextButton(style:_iptvDialogButtonStyle,onPressed:()=>Navigator.pop(ctx),child:const Text('Cancelar')),
          const SizedBox(width:8),
          TextButton(style:_iptvDialogButtonStyle,onPressed:(){final problem=validate();if(problem!=null){update(()=>error=problem);return;}Navigator.pop(ctx,'save');},child:Text(fresh?'Guardar lista':'Guardar cambios')),
        ]),
      ]))));
    }));
    unawaited(Future<void>.delayed(const Duration(milliseconds:350),(){for(final n in nodes.values)n.dispose();}));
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
      backgroundColor:const Color(0xFF1B202A),title:const Text('Recuperar canales ocultos'),
      content:SizedBox(width:480,height:300,child:Column(children:[
        TextButton(autofocus:true,style:_iptvDialogButtonStyle,onPressed:()=>update(()=>hidden.clear()),child:const Text('Mostrar todos')),
        Expanded(child:ListView.builder(itemCount:ids.length,itemBuilder:(_,i)=>TextButton.icon(style:_iptvDialogButtonStyle,
          icon:Icon(hidden.contains(ids[i])?Icons.visibility_off:Icons.visibility),label:Text(label(ids[i]),maxLines:2,overflow:TextOverflow.ellipsis),
          onPressed:()=>update((){if(!hidden.remove(ids[i]))hidden.add(ids[i]);})))),
      ])),
      actions:[TextButton(style:_iptvDialogButtonStyle,onPressed:()=>Navigator.pop(ctx),child:const Text('Cancelar')),
        TextButton(style:_iptvDialogButtonStyle,onPressed:()=>Navigator.pop(ctx,hidden),child:const Text('Guardar'))],
    )));
  }

  Future<Set<String>?> _manageListGroups(Map<String,String> item, List<String> groups) async {
    if (groups.isEmpty) {
      await showDialog<void>(context: context, builder: (ctx) => AlertDialog(
        title: const Text('Grupos de IPTV'), content: const Text('La lista todavía no tiene grupos cargados. Actívala y sal de ajustes para descargarla.'),
        actions: [TextButton(autofocus: true, style: _iptvDialogButtonStyle, onPressed: () => Navigator.pop(ctx), child: const Text('Aceptar'))]));
      return null;
    }
    final hidden = _hiddenGroups(item);
    return showDialog<Set<String>>(context: context, builder: (ctx) => StatefulBuilder(builder: (ctx, update) => AlertDialog(
      backgroundColor: const Color(0xFF1B202A),
      title: Text('Gestionar grupos · ${item['name']}'),
      content: SizedBox(width: 460, height: 320, child: Column(children: [
        Text('${groups.where((g) => !hidden.contains(g)).length} de ${groups.length} grupos visibles'),
        Row(children: [
          Expanded(child: TextButton(autofocus: true, style: _iptvDialogButtonStyle, onPressed: () => update(() => hidden.clear()), child: const Text('Mostrar todos'))),
          Expanded(child: TextButton(style: _iptvDialogButtonStyle, onPressed: () => update(() => hidden.addAll(groups)), child: const Text('Ocultar todos'))),
        ]),
        Expanded(child: ListView(children: [for (final group in groups) TextButton.icon(style: _iptvDialogButtonStyle, icon: Icon(hidden.contains(group) ? Icons.check_box_outline_blank : Icons.check_box),
            label: Text(group, maxLines: 1, overflow: TextOverflow.ellipsis),
            onPressed: () => update(() { if (!hidden.remove(group)) hidden.add(group); }))])),
      ])),
      actions: [
        TextButton(style: _iptvDialogButtonStyle, onPressed: () => Navigator.pop(ctx), child: const Text('Cancelar')),
        TextButton(style: _iptvDialogButtonStyle, onPressed: () => Navigator.pop(ctx, hidden), child: const Text('Guardar')),
      ],
    )));
  }

  Future<void> _saveLists(SharedPreferences prefs, List<Map<String,String>> lists) async {
    final active = lists.where((l) => l['active'] == 'true').toList();
    final m3u = active.where((l) => !_isXtream(l)).toList();
    // Clear the legacy URL first so the removed last list cannot be resurrected.
    await prefs.setString('vision_iptv_url', m3u.isEmpty ? '' : m3u.first['url'] ?? '');
    await prefs.setString('vision_iptv_lists', jsonEncode(lists));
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
      backgroundColor: const Color(0xFF242A36),
      title: Text(epg ? 'EPG predeterminada (XMLTV)' : 'Lista IPTV M3U'),
      content: TextField(controller: controller, autofocus: true, keyboardType: TextInputType.url,
        decoration: InputDecoration(hintText: epg ? 'Vacío: detección automática' : 'URL de la lista'),
        onSubmitted: (v) => Navigator.pop(ctx, v)),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancelar')),
        FilledButton(onPressed: () => Navigator.pop(ctx, controller.text), child: const Text('Guardar')),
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

  bool _settingOpens(String key) => _settingsSections.contains(key) || const {'rec_storage','rec_files','rec_diagnostics','rec_total','rec_provider','rec_before','rec_after','rec_manage','reminder_minutes','reminders','lists','m3u','epg','smb_config'}.contains(key);
  Future<void> _activateSetting() async {
    final key = _settingKeys[_settingsIndex];
    if(key=='section_recordings'){await _visionRecorder.initialize();if(!mounted)return;}
    if(key=='rec_storage'){final dir=await _visionRecorder.directory();if(mounted)await _consultationDialog<int>(builder:(_)=>_VisionReminderMenu(title:'Almacenamiento local',subtitle:dir.path,rows:const [(0,'Volver','',Icons.arrow_back)]));return;}
    if(key=='rec_files'){await _manageRecordingStorage();return;}
    if(key=='rec_diagnostics'){await _showRecordingDiagnostics();return;}
    if(key=='rec_alarm'){try{await _visionRecorder.alarmSettings();}catch(_){if(mounted)await _consultationDialog<int>(builder:(_)=>_VisionReminderMenu(title:'Alarmas exactas',subtitle:'El sistema no ofrece este ajuste',rows:const [(0,'Volver','',Icons.arrow_back)]));}return;}
    if(key=='rec_notice'){await _visionRecorder.toggleNotice();if(mounted)setState((){});return;}
    if(key=='rec_total'||key=='rec_provider'){
      final total=key=='rec_total';
      final limit=await _consultationDialog<int>(builder:(_)=>_VisionReminderMenu(title:total?'Grabaciones simultáneas':'Grabaciones por servidor',rows:[for(final n in [1,2,3,4])(n,'$n',n==(total?_visionRecorder.maxTotal:_visionRecorder.maxProvider)?'Actual':'',Icons.fiber_manual_record),(-1,'Volver','',Icons.arrow_back)]));
      if(limit!=null&&limit>0){await _visionRecorder.limits(total:total?limit:null,perProvider:total?null:limit);if(mounted)setState((){});}
      return;
    }
    if(key=='rec_before'||key=='rec_after'){await _chooseRecMargin(key=='rec_before');return;}
    if(key=='rec_manage'){await _manageRecordings();return;}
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
      case 'logos': await prefs.setString('vision_iptv_logo_source', _logoSource); break;
      case 'epg_names': await prefs.setBool('vision_iptv_use_epg_names', _useEpgNames); break;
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
          final yes=await showDialog<bool>(context:context,builder:(ctx)=>AlertDialog(title:const Text('Sobrescribir copia en red'),content:Text(filename),actions:[TextButton(autofocus:true,onPressed:()=>Navigator.pop(ctx,false),child:const Text('Cancelar')),TextButton(onPressed:()=>Navigator.pop(ctx,true),child:const Text('Guardar'))]));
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
      final chosen=await showDialog<String>(context:context,builder:(ctx)=>AlertDialog(title:const Text('Restaurar copia desde red'),content:SizedBox(width:480,height:300,child:ListView.builder(itemCount:files.length,itemBuilder:(_,i)=>TextButton(autofocus:i==0,style:_iptvDialogButtonStyle,onPressed:()=>Navigator.pop(ctx,files[i]),child:Text(files[i])))),actions:[TextButton(onPressed:()=>Navigator.pop(ctx),child:const Text('Cancelar'))]));
      if(chosen==null||!mounted)return;
      final bytes=await VisionSmb.read(chosen);
      final decoded=jsonDecode(utf8.decode(bytes));
      if(decoded is! Map||decoded['version']!=1||decoded['settings'] is! Map)throw const FormatException('Copia no válida');
      final values=Map<String,dynamic>.from(decoded['settings'] as Map)..remove('vision_iptv_backup_path');
      if(values.isEmpty||values.entries.any((e)=>!e.key.startsWith('vision_iptv_')||!(e.value is String||e.value is bool||e.value is int||e.value is List&&(e.value as List).every((v)=>v is String))))throw const FormatException('Ajustes no válidos');
      if(!mounted)return;
      final yes=await showDialog<bool>(context:context,builder:(ctx)=>AlertDialog(title:const Text('Restaurar configuración IPTV'),content:Text('Se sustituirán los ajustes actuales por $chosen.'),actions:[TextButton(autofocus:true,onPressed:()=>Navigator.pop(ctx,false),child:const Text('Cancelar')),TextButton(onPressed:()=>Navigator.pop(ctx,true),child:const Text('Restaurar'))]));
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
            backgroundColor: const Color(0xFF1B202A), title: const Text('Sobrescribir copia de seguridad'),
            content: Text(backup.path), actions: [
              TextButton(autofocus: true, style: _iptvDialogButtonStyle, onPressed: () => Navigator.pop(ctx,false), child: const Text('Cancelar')),
              TextButton(style: _iptvDialogButtonStyle, onPressed: () => Navigator.pop(ctx,true), child: const Text('Guardar'))]));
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
        backgroundColor: const Color(0xFF1B202A), title: const Text('Restaurar configuración IPTV'),
        content: const Text('Se sustituirán las listas, favoritos y ajustes actuales.'),
        actions: [TextButton(style: _iptvDialogButtonStyle, autofocus: true, onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancelar')),
          TextButton(style: _iptvDialogButtonStyle, onPressed: () => Navigator.pop(ctx, true), child: const Text('Restaurar'))]));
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
      child: Scaffold(backgroundColor: const Color(0xFF10151D), body: SafeArea(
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
          child: Padding(padding: const EdgeInsets.all(20), child: _settingsOpen ? _iptvSettingsPanel() : const Center(child: CircularProgressIndicator()))))),
      )),
    );
  }

  Widget _iptvSettingsPanel() {
    final labels = <String, String>{..._settingsSectionLabels, 'rec_storage':'Carpeta de grabaciones','rec_before':'Margen antes','rec_after':'Margen después','rec_manage':'Gestionar grabaciones','rec_total':'Máximo de grabaciones simultáneas','rec_provider':'Máximo por servidor','rec_notice':'Avisar al iniciar grabación','rec_alarm':'Permiso de alarmas exactas','rec_files':'Gestionar almacenamiento','rec_diagnostics':'Diagnóstico de grabaciones','reminders':'Gestionar recordatorios','reminder_minutes':'Antelación del aviso','reminder_auto':'Cambio automático de canal', 'guide_preview':'Mostrar vista previa', 'banner_opacity':'Transparencia del panel de información', 'banner_poster':'Mostrar póster en panel de información', 'banner_technical':'Mostrar propiedades de vídeo y audio', 'show_recent':'Mostrar canales recientes', 'recent_limit':'Número de canales recientes', 'show_all_groups':'Mostrar Todos los canales', 'loading_indicator':'Mostrar indicador de carga', 'list_refresh_entry':'Actualizar al iniciar TV en vivo','epg_refresh_entry':'Actualizar al iniciar TV en vivo','list_refresh_hours':'Intervalo predeterminado', 'refresh_all':'Actualizar todas las listas','epg_refresh_hours':'Intervalo de actualización','epg_updated':'Última actualización EPG', 'm3u': 'Lista M3U activa', 'epg': 'EPG predeterminada', 'lists': 'Listas IPTV', 'quick_start': 'Inicio rápido en último canal', 'banner': 'Duración barra de información', 'player': 'Reproductor IPTV', 'format': 'Formato', 'tunnel': 'Tunneling', 'buffer': 'Búfer MPV', 'passthrough': 'Audio passthrough', 'afr': 'AFR', 'logos': 'Origen de logotipos', 'epg_names': 'Renombrar canales según EPG', 'backup': 'Guardar copia local', 'restore': 'Restaurar copia local','smb_config':'Configurar servidor SMB','smb_test':'Comprobar conexión SMB','smb_backup':'Guardar copia en red','smb_restore':'Restaurar copia desde red', 'refresh': 'Actualizar programación', 'back': 'Volver al menú'};
    final values = <String, String>{'rec_files':'','rec_diagnostics':'','section_recordings':'REC MPEG-TS','rec_storage':'Local','rec_before':'${_visionRecorder.before} min','rec_after':'${_visionRecorder.after} min','rec_manage':'${_visionRecorder.jobs.length}','rec_total':'${_visionRecorder.maxTotal}','rec_provider':'${_visionRecorder.maxProvider}','rec_notice':_visionRecorder.notifyStart?'Sí':'No','rec_alarm':_visionRecorder.exactAlarm?'Disponible':'Conceder permiso','section_reminders':'Avisos y cambio de canal','reminder_minutes':_reminderMinutes==0?'Al comenzar':'$_reminderMinutes min','reminder_auto':_reminderAuto?'Sí':'No','reminders':'${_reminders.length}','section_lists':'Listas y grupos', 'section_guide':'EPG y actualización', 'section_appearance':'Aspecto e información', 'section_playback':'Motor y opciones de vídeo/audio', 'section_behavior':'Arranque', 'section_backup':'Guardar y restaurar','section_smb':'SMB2 / SMB3','smb_config':'','smb_test':'','smb_backup':'','smb_restore':'', 'section_remote_help':'Tutorial', 'guide_preview':_showGuidePreview?'Sí':'No', 'banner_opacity':'${100-_bannerOpacity}%', 'banner_poster':_showBannerPoster?'Sí':'No', 'banner_technical':_showBannerTechnical?'Sí':'No', 'show_recent':_showRecent?'Sí':'No', 'recent_limit':'$_recentLimit', 'show_all_groups':_showAllGroups?'Sí':'No', 'loading_indicator':_showLoadingIndicator ? 'Sí' : 'No', 'list_refresh_entry':_listRefreshEntry?'Sí':'No','epg_refresh_entry':_epgRefreshEntry?'Sí':'No','list_refresh_hours':_refreshLabel(_listRefreshHours), 'refresh_all':'','epg_refresh_hours':_refreshLabel(_epgRefreshHours),'epg_updated':widget.epgUpdatedLabel(), 'm3u': _settingsUrl.isEmpty ? 'Sin configurar' : 'Configurada', 'epg': _settingsEpg.isEmpty ? 'Automática desde M3U' : 'Manual', 'lists': 'Gestionar', 'quick_start': _quickStartSetting ? 'Sí' : 'No', 'banner': _bannerSeconds == 0 ? 'Permanente' : '${_bannerSeconds} s', 'player': _settingsExo ? 'ExoPlayer' : 'MPV', 'format': _settingsHls ? 'HLS' : 'Auto', 'tunnel': _settingsTunnel ? 'Sí' : 'No', 'buffer': _settingsBuffer == 'minimum' ? 'Mínimo (0)' : _settingsBuffer == 'small' ? 'Pequeño' : 'Normal', 'passthrough': _settingsPassthrough ? 'Sí' : 'No', 'afr': _settingsAfr ? 'Sí' : 'No', 'logos': _logoSource == 'epg' ? 'EPG' : 'M3U', 'epg_names': _useEpgNames ? 'Sí' : 'No', 'backup': '', 'restore': '', 'refresh': widget.guideStatus(), 'back': ''};
    final icons = <String, IconData>{'section_recordings':Icons.fiber_manual_record,'rec_storage':Icons.folder,'rec_before':Icons.timer,'rec_after':Icons.timer,'rec_manage':Icons.video_library,'rec_total':Icons.fiber_manual_record,'rec_provider':Icons.dns,'rec_notice':Icons.notifications,'rec_alarm':Icons.schedule,'rec_files':Icons.storage,'rec_diagnostics':Icons.description,'section_reminders':Icons.notifications,'reminder_minutes':Icons.timer,'reminder_auto':Icons.swap_horiz,'reminders':Icons.notifications,'section_lists':Icons.list, 'section_guide':Icons.calendar_today, 'section_appearance':Icons.monitor, 'section_playback':Icons.play_circle_outline, 'section_behavior':Icons.flash_on, 'section_backup':Icons.save,'section_smb':Icons.folder_shared,'smb_config':Icons.settings,'smb_test':Icons.network_check,'smb_backup':Icons.cloud_upload,'smb_restore':Icons.cloud_download, 'section_remote_help':Icons.help_outline, 'guide_preview':Icons.tv, 'banner_opacity':Icons.opacity, 'banner_poster':Icons.image, 'banner_technical':Icons.info_outline, 'show_recent':Icons.history, 'recent_limit':Icons.format_list_numbered, 'show_all_groups':Icons.list, 'loading_indicator':Icons.hourglass_empty, 'list_refresh_entry':Icons.flash_on,'epg_refresh_entry':Icons.flash_on,'list_refresh_hours':Icons.timer, 'refresh_all':Icons.refresh,'epg_refresh_hours':Icons.timer,'epg_updated':Icons.calendar_today, 'm3u': Icons.list, 'epg': Icons.calendar_today, 'lists': Icons.playlist_add, 'quick_start': Icons.flash_on, 'banner': Icons.timer, 'player': Icons.play_circle_outline, 'format': Icons.video_settings, 'tunnel': Icons.settings_ethernet, 'buffer': Icons.memory, 'passthrough': Icons.volume_up, 'afr': Icons.monitor, 'logos': Icons.image, 'epg_names': Icons.edit, 'backup': Icons.save, 'restore': Icons.folder_open, 'refresh': Icons.refresh, 'back': Icons.arrow_back};
    final keys = _settingKeys;
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(color: const Color(0xFF1B202A), borderRadius: BorderRadius.circular(10)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(_settingsSection == null ? 'Ajustes IPTV' : 'Ajustes IPTV · ${_settingsSectionLabels[_settingsSection]}', style: const TextStyle(color: Colors.white, fontSize: 20, fontWeight: FontWeight.bold)),
        const SizedBox(height: 8),
        Expanded(child: ListView.builder(controller: _settingsScroll, itemExtent: 44, itemCount: keys.length, itemBuilder: (_, i) {
          final key = keys[i], focused = i == _settingsIndex;
          final fg = focused ? Colors.black : Colors.white;
          return Container(margin: const EdgeInsets.only(bottom: 4), padding: const EdgeInsets.symmetric(horizontal: 12),
            decoration: BoxDecoration(color: focused ? const Color(0xFF90CAF9) : const Color(0xFF242A36), borderRadius: BorderRadius.circular(7)),
            child: Row(children: [
              Icon(icons[key], size: 19, color: fg),
              const SizedBox(width: 10),
              Expanded(child: Text(key == 'back' ? (_settingsSection != null ? 'Volver a ajustes IPTV' : widget.settingsOnly ? 'Salir de ajustes' : labels[key]!) : labels[key]!, maxLines:1,overflow:TextOverflow.ellipsis, style: TextStyle(color: fg, fontSize: 14))),
              Text(values[key] ?? '', style: TextStyle(color: focused ? Colors.black87 : Colors.white70, fontSize: 13)),
              const SizedBox(width: 8),
              if(_settingOpens(key)) Icon(Icons.chevron_right, color: fg, size: 18) else const SizedBox(width:18),
            ]));
        })),
        const SizedBox(height: 4),
        Text(_applyingLists ? 'Aplicando listas…' : _listsDirty ? 'Los cambios de listas se aplican al salir de ajustes' : (_settingsSection == null ? 'OK: abrir sección · Atrás: volver al menú' : 'OK: cambiar · Atrás: volver a ajustes'), maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(color: Colors.white70, fontSize: 12)),
        if (_menuStatus.isNotEmpty) Text(_menuStatus, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(color: Colors.white70, fontSize: 11)),
      ]),
    );
  }

  Widget _iptvMenu() {
    return Container(width: 224, padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(color: const Color(0xFF1B202A), borderRadius: BorderRadius.circular(10)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        const Padding(padding: EdgeInsets.all(8), child: Text('IPTV', style: TextStyle(color: Colors.white, fontSize: 18, fontWeight: FontWeight.bold))),
        Expanded(child: ListView.builder(itemCount: _visibleMenuIndices.length, itemBuilder: (_, row) {
          final i=_visibleMenuIndices[row];
          final focused = !_settingsOpen && i == _menuIndex;
          final foreground = focused ? Colors.black : Colors.white;
          return Container(height: 36, margin: const EdgeInsets.only(bottom: 2),
            padding: const EdgeInsets.symmetric(horizontal: 9),
            decoration: BoxDecoration(color: focused ? const Color(0xFF90CAF9) : Colors.transparent, borderRadius: BorderRadius.circular(7)),
            child: Row(children: [
              Icon(_menuIcons[i], size: 19, color: foreground),
              const SizedBox(width: 9),
              Expanded(child: Text(_menuLabels[i], maxLines: 2, overflow: TextOverflow.ellipsis, style: TextStyle(color: foreground, fontSize: 13))),
              if(i==7&&_visionRecorder.recordingCount>0)Text('● ${_visionRecorder.recordingCount}',style:const TextStyle(color:Colors.redAccent,fontSize:12)),
            ]));
        })),
        if (_menuStatus.isNotEmpty) Padding(padding: const EdgeInsets.all(6), child: Text(_menuStatus, maxLines: 3, overflow: TextOverflow.ellipsis, style: const TextStyle(color: Colors.white70, fontSize: 11))),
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
    if (_zooming || value == _preview) return;
    if (_showGuidePreview && _player != null && _ready && !_failed && !_switching) { unawaited(_animatePreview(value)); return; }
    _finishPreview(value);
  }

  void _finishPreview(bool value) {
    _timer?.cancel();
    final showTune = !value && _pendingTuneBanner;
    if (showTune) _pendingTuneBanner = false;
    setState(() { _zooming = false; _zoomRect = null; _bannerProgramme = null; _bannerChannelId=null; _preview = value; _menuOpen = false; _showChannels = false; _highlightIndex = _channelIndex; _programmeIndex = -1; _inProgrammes = true; _timeShift = 0; _groupFocus = false; _showName = showTune; if(value)_restoreTuneContext(); if (!_visibleIndices.contains(_channelIndex)) { _recentOnly = false; _groupIndex = _groups.indexOf(_fallbackGroup).clamp(0,_groups.length-1).toInt(); } if (value) _stepProgramme(0); });
    _scheduleResize();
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

  void _scrollPreview() {
    _scheduleGuidePage();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_preview || !_previewScroll.hasClients) return;
      final p = _previewScroll.position;
      _previewScroll.jumpTo((_visibleIndices.indexOf(_highlightIndex) * 54.0 - p.viewportDimension / 2 + 27).clamp(0.0, p.maxScrollExtent).toDouble());
    });
  }
  Future<void> _withDialog(Future<void> Function() action) async {
    if (_dialogBusy) return;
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
    final controller = TextEditingController(text: _name(c));
    final value = await showDialog<String>(context: context, builder: (ctx) => AlertDialog(
      backgroundColor: const Color(0xFF1B202A), title: const Text('Renombrar canal'),
      content: TextField(controller: controller, autofocus: true, onSubmitted: (v) => Navigator.pop(ctx, v)),
      actions: [TextButton(style: _iptvDialogButtonStyle, onPressed: () => Navigator.pop(ctx), child: const Text('Cancelar')),
        TextButton(style: _iptvDialogButtonStyle, onPressed: () => Navigator.pop(ctx, ''), child: const Text('Nombre original')),
        TextButton(style: _iptvDialogButtonStyle, onPressed: () => Navigator.pop(ctx, controller.text), child: const Text('Guardar'))]));
    unawaited(Future<void>.delayed(const Duration(milliseconds: 350), controller.dispose));
    if (value == null || !mounted) return;
    final names = Map<String, dynamic>.from(widget.custom['names'] as Map? ?? {});
    if (value.trim().isEmpty || value.trim() == c.name) { names.remove(c.favoriteId); } else { names[c.favoriteId] = value.trim(); }
    setState(() => widget.custom['names'] = names);
    await _saveCustom();
  }

  Future<void> _chooseLogo(_Channel c) async {
    final choice = await showDialog<String>(context: context, builder: (ctx) => AlertDialog(
      backgroundColor: const Color(0xFF1B202A), title: const Text('Origen del logotipo'),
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
    _favoriteHold?.cancel();_leftHold?.cancel();_leftHold=null;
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
      final controller=_orderVertical?_verticalChannelsScroll:_previewScroll;
      final extent=_orderVertical?_verticalChannelExtent:54.0;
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
  bool _recordingPlayback=false;
  final Set<String> _seenWriting={};
  final List<Map<String,dynamic>> _recNotices=[];
  Timer? _recNoticeTimer;
  void _advanceRecNotice(){
    _recNoticeTimer?.cancel();
    if(!mounted||_recNotices.isEmpty)return;
    _recNoticeTimer=Timer(const Duration(seconds:7),(){
      if(!mounted)return;
      setState(()=>_recNotices.removeAt(0));
      _advanceRecNotice();
    });
  }
  void _recordingChanged(){
    if(!mounted)return;
    final newKeys=_visionRecorder.writing.difference(_seenWriting);
    _seenWriting..clear()..addAll(_visionRecorder.writing);
    setState((){
      if(!_visionRecorder.notifyStart){_recNotices.clear();_recNoticeTimer?.cancel();return;}
      if(!_tuned||_recordingPlayback||_settingsOpen||_dialogBusy||ModalRoute.of(context)?.isCurrent!=true)return;
      for(final key in newKeys){
        final j=_visionRecorder.jobs[key];
        if(j!=null&&j['url']!=_channel.url&&j['programmeId']!=null){
          // Programme identity also covers alternate playback URLs of the same logical channel.
          try{final id=jsonDecode(j['programmeId'] as String) as List;if(id.first==_channel.favoriteId)continue;}catch(_){}
          _recNotices.add(Map<String,dynamic>.of(j));
        }
      }
    });
    if(_recNotices.isNotEmpty&&(_recNoticeTimer?.isActive!=true))_advanceRecNotice();
  }
  Widget _recordingNotice(){
    final j=_recNotices.first;
    final start=DateTime.fromMillisecondsSinceEpoch((j['programmeStart']??j['start']) as int);
    final stop=DateTime.fromMillisecondsSinceEpoch((j['programmeStop']??j['stop']) as int);
    final logo=j['logo'] as String? ??'',poster=j['poster'] as String? ??'';
    return IgnorePointer(child:Material(color:const Color(0xF510151D),borderRadius:BorderRadius.circular(12),child:Container(width:365,padding:const EdgeInsets.all(14),decoration:BoxDecoration(border:Border.all(color:const Color(0xFF485467)),borderRadius:BorderRadius.circular(12)),child:Column(mainAxisSize:MainAxisSize.min,crossAxisAlignment:CrossAxisAlignment.start,children:[
      Row(children:[const Icon(Icons.fiber_manual_record,color:Colors.redAccent,size:17),const SizedBox(width:8),const Expanded(child:Text('Grabación iniciada',style:TextStyle(color:Colors.redAccent,fontSize:15,fontWeight:FontWeight.bold))),Text(_clock(DateTime.now()),style:const TextStyle(color:Colors.white70,fontSize:12))]),
      const Divider(color:Color(0xFF485467)),
      Row(crossAxisAlignment:CrossAxisAlignment.start,children:[
        if(poster.startsWith('http'))...[SizedBox(width:56,height:80,child:ClipRRect(borderRadius:BorderRadius.circular(5),child:Image.network(poster,fit:BoxFit.cover,errorBuilder:(_,__,___)=>const Icon(Icons.movie,color:Colors.white54)))),const SizedBox(width:10)],
        Expanded(child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
          EpgColorText(j['title'] as String? ??'',maxLines:2,overflow:TextOverflow.ellipsis,style:const TextStyle(color:Colors.white,fontSize:17,fontWeight:FontWeight.bold)),
          const SizedBox(height:4),Text(j['name'] as String? ??'',maxLines:1,overflow:TextOverflow.ellipsis,style:const TextStyle(color:Color(0xFF90CAF9),fontSize:13)),
          Text('${_clock(start)} – ${_clock(stop)} · ${stop.difference(start).inMinutes} min',style:const TextStyle(color:Colors.white70,fontSize:12)),
        ])),
        if(logo.startsWith('http'))SizedBox(width:48,height:35,child:Image.network(logo,fit:BoxFit.contain,errorBuilder:(_,__,___)=>const SizedBox.shrink())),
      ]),
    ]))));
  }
  Widget _recordingMark(_Channel c,_Programme p){final marker=_visionRecorder.marker(c,p);return marker=='rec'?const Icon(Icons.fiber_manual_record,color:Colors.redAccent,size:13):marker=='scheduled'?const Icon(Icons.schedule,color:Color(0xFF90CAF9),size:13):const SizedBox.shrink();}
  Future<void> _manageRecordings() async {
    await _visionRecorder.initialize();
    if(!mounted)return;
    _recordingsOpen=true;
    try{
      while(mounted){
        final category=await _consultationDialog<int>(builder:(_)=>_VisionReminderMenu(title:'Grabaciones',submenuIds:const {0,1,2},rows:[
          (0,'Realizadas','${_visionRecorder.jobs.values.where((j)=>!_visionRecorder.active(j)).length}',Icons.video_library),
          (1,'En curso','${_visionRecorder.jobs.values.where((j)=>j['state']=='recording'||j['state']=='stopping').length}',Icons.fiber_manual_record),
          (2,'Programadas','${_visionRecorder.jobs.values.where((j)=>j['state']=='scheduled').length}',Icons.schedule),
          (-1,'Volver','',Icons.arrow_back)]));
        if(!mounted||category==null||category<0)return;
        await _recordingCategory(category);
      }
    }finally{_recordingsOpen=false;_lastInteraction=DateTime.now();}
  }
  String _recordingSize(dynamic raw){
    final bytes=raw is num?raw.toDouble():0.0;
    return bytes>=1073741824?'${(bytes/1073741824).toStringAsFixed(2)} GB':'${(bytes/1048576).toStringAsFixed(1)} MB';
  }
  Future<void> _showRecordingDiagnostics() async {
    try{
      final log=await _visionRecorder.diagnostics();if(!mounted)return;
      debugPrint('[VisionREC] Persisted diagnostic:\n$log',wrapWidth:1200);
      final lines=log.split('\n').reversed.take(40).toList();
      await _consultationDialog<int>(builder:(_)=>_VisionReminderMenu(title:'Diagnóstico de grabaciones',subtitle:'Últimos eventos · también disponibles en Logcat',rows:[for(var i=0;i<lines.length;i++)(i,lines[i],'',Icons.info_outline),(-1,'Volver','',Icons.arrow_back)]));
    }catch(_){}
  }
  Future<void> _manageRecordingStorage() async {
    while(mounted){
      try{
        final data=await _visionRecorder.storage();if(!mounted)return;
        final files=(data['files'] as List? ?? const []).map((e)=>Map<String,dynamic>.from(e as Map)).toList();
        final summary='Total: ${_recordingSize(data['total'])} · Libre: ${_recordingSize(data['free'])}\nGrabaciones: ${_recordingSize(data['recordings'])} · Servicio: ${data['service']==true?'Activo':'Inactivo'}';
        final choice=await _consultationDialog<int>(builder:(_)=>_VisionReminderMenu(title:'Gestionar almacenamiento',subtitle:summary,submenuIds:{for(var i=0;i<files.length;i++)i},rows:[
          for(var i=0;i<files.length;i++)(i,files[i]['title'] as String,'${_recordingSize(files[i]['bytes'])} · ${files[i]['active']==true?'En curso':files[i]['orphan']==true?'Huérfano':(files[i]['name'] as String).endsWith('.part')?'Temporal':'Archivo de grabación'}',Icons.video_library),
          (-1,'Volver','',Icons.arrow_back)]));
        if(!mounted||choice==null||choice<0)return;
        final f=files[choice],name=f['name'] as String;
        final action=await _consultationDialog<int>(builder:(_)=>_VisionReminderMenu(title:f['title'] as String,subtitle:'$name\n${_recordingSize(f['bytes'])}',rows:[
          if(f['active']!=true&&(f['orphan']==true||name.endsWith('.part'))&&(f['bytes'] as num)>376)(1,'Recuperar archivo','',Icons.restore),
          if(f['active']!=true)(2,'Eliminar archivo','',Icons.delete_outline),
          (0,'Volver','',Icons.arrow_back)]));
        if(!mounted)return;
        if(action==1)await _visionRecorder.manageFile(name,recover:true);
        if(action==2){
          final confirm=await _consultationDialog<int>(builder:(_)=>const _VisionReminderMenu(title:'¿Eliminar archivo de grabación?',rows:[(0,'Cancelar','',Icons.arrow_back),(1,'Eliminar','',Icons.delete_outline)]));
          if(confirm==1)await _visionRecorder.manageFile(name,recover:false);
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
      final entries=_visionRecorder.jobs.entries.where((e)=>category==0?!_visionRecorder.active(e.value):category==1?['recording','stopping'].contains(e.value['state']):e.value['state']=='scheduled').toList().reversed.toList();
      final sizes=<String,int>{};
      for(final entry in entries){sizes[entry.key]=await _visionRecorder.fileSize(entry.value);}
      if(!mounted)return;
      String details(Map j,int bytes){
        final date=DateTime.fromMillisecondsSinceEpoch((j['captureStart']??j['start']) as int);
        final length=bytes>0?' · ${(bytes/1048576).toStringAsFixed(1)} MB':category==0?' · Sin archivo':'';
        final duration=j['captureStart'] is int&&j['captureEnd'] is int?' · ${Duration(milliseconds:(j['captureEnd'] as int)-(j['captureStart'] as int)).inSeconds} s':'';
        return '${labels[j['state']]??''} · ${j['name']} · ${_dateLabel(date)} ${_clock(date)}$length$duration${j['reason'] is String?' · ${j['reason']}':''}';
      }
      final choice=await _consultationDialog<int>(builder:(_)=>_VisionReminderMenu(title:['Realizadas','En curso','Programadas'][category],submenuIds:{for(var i=0;i<entries.length;i++)i},initialIndex:entries.indexWhere((e)=>e.key==selectedKey),rows:[
        for(var i=0;i<entries.length;i++)(i,entries[i].value['title'] as String,details(entries[i].value,sizes[entries[i].key]??0),Icons.video_library),
        (-1,'Volver','',Icons.arrow_back)]));
      if(!mounted||choice==null||choice<0)return;
      final entry=entries[choice],j=entry.value;
      selectedKey=entry.key;
      final bytes=await _visionRecorder.fileSize(j);
      if(!mounted)return;
      final result=await _consultationDialog<int>(builder:(_)=>_VisionReminderMenu(title:j['title'] as String,subtitle:details(j,bytes),programmeAlert:true,recordingInfo:true,logo:_recordingLogo(j),poster:j['poster'] as String? ??'',description:j['description'] as String? ??'',rows:[
        if(!_visionRecorder.active(j)&&bytes>0)(2,'Reproducir','',Icons.play_arrow),
        if(!_visionRecorder.active(j))(3,'Eliminar','',Icons.delete_outline),
        if(j['state']=='scheduled'||j['state']=='recording')(1,j['state']=='scheduled'?'Cancelar grabación':'Detener grabación','',Icons.stop),
        (0,'Volver','',Icons.arrow_back)]));
      if(!mounted)return;
      if(result==1)await _visionRecorder.cancel(entry.key);
      if(result==2)await _playRecording(j);
      if(result==3){
        final confirm=await _consultationDialog<int>(builder:(_)=>_VisionReminderMenu(title:'¿Eliminar grabación?',subtitle:j['title'] as String,rows:const [(0,'Cancelar','',Icons.arrow_back),(1,'Eliminar archivo','',Icons.delete_outline)]));
        if(confirm==1){
          try{await _visionRecorder.delete(entry.key);}catch(_){if(mounted)await _consultationDialog<int>(builder:(_)=>_VisionReminderMenu(title:'No se pudo eliminar el archivo',rows:const [(0,'Volver','',Icons.arrow_back)]));}
        }
      }
    }
  }
  Future<void> _playRecording(Map j) async {
    if(_switching||_sourceOpening||_closing!=null||!mounted)return;
    final path=j['path'] as String?;
    if(path==null||await _visionRecorder.fileSize(j)==0||!mounted)return;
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
    _associationTesting=true;_associationWasTuned=_tuned&&_player!=null;
    setState(()=>_recordingPlayback=true);
    _sourceGeneration++;_sourceDeadline?.cancel();_sourceRetry?.cancel();_sourceFailurePending=false;_statsRetry?.cancel();_afrGeneration++;
    try{
      await _errors?.cancel();await _frames?.cancel();await _sourceBuffering?.cancel();
      _errors=null;_frames=null;_sourceBuffering=null;
      final old=_player;_player=null;
      if(old!=null){if(widget.afr){try{await old.clearVideoFrameRate();}catch(_){}}try{await old.dispose();}catch(_){}}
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
      try{
        await p.setAudioPassthrough(widget.passthrough);
        await p.open(Media(Uri.file(path).toString()),isLive:false).timeout(const Duration(seconds:15));
        await fullBounds();
      }catch(_){status.value='No se pudo reproducir el archivo';}
      if(!mounted){await _releaseAssociationPlayer();status.dispose();return;}
      try{
        await _consultationDialog<void>(barrierColor:Colors.transparent,builder:(ctx){
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if(!mounted||_associationPlayer!=p)return;
            unawaited(fullBounds());
          });
          return _VisionRecordingPlayback(player:p,title:resolvedTitle,status:status,poster:resolvedPoster,logo:resolvedLogo,description:resolvedDescription,channel:resolvedName,date:'${_dateLabel(start)} · ${_clock(start)} – ${_clock(stop)}',subtitle:resolvedSubtitle,source:resolvedSource,seconds:_bannerSeconds,opacity:_bannerOpacity,showPoster:_showBannerPoster,showTechnical:_showBannerTechnical);
        });
      }finally{await _releaseAssociationPlayer();status.dispose();}
    }finally{if(mounted)setState(()=>_recordingPlayback=false);await _finishAssociationPreview();}
  }
  Future<void> _programmeRecordAction(_Channel c,_Programme p) async {
    await _visionRecorder.initialize();if(!mounted)return;
    final activeRecording=_visionRecorder.activeId(c,p);
    if(mounted){
      if(activeRecording!=null){await _visionRecorder.cancel(activeRecording);}else{
        final conflicts=_visionRecorder.conflicts(c,p);
        if(conflicts.isNotEmpty){
          final names=conflicts.map((e)=>e.value['title']).join(' · ');
          final choice=await _consultationDialog<int>(builder:(_)=>_VisionReminderMenu(title:'Conflicto de grabaciones',subtitle:'Coincide con: $names',rows:[
            (0,'Mantener grabaciones existentes','',Icons.check),
            (1,'Sustituir por la nueva grabación',epgPlainText(p.title),Icons.swap_horiz),
            (-1,'Cancelar','',Icons.arrow_back)]));
          if(choice!=1||!mounted)return;
          for(final e in conflicts){await _visionRecorder.cancel(e.key);}
        }
        try{await _visionRecorder.schedule(c,p,_name(c),displayLogo:_logo(c));}catch(e){if(mounted)await _consultationDialog<int>(builder:(_)=>_VisionReminderMenu(title:'No se pudo programar la grabación',subtitle:'Comprueba los límites y los permisos del sistema.',rows:const [(0,'Volver','',Icons.arrow_back)]));}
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
      backgroundColor:const Color(0xFF1B202A),title:EpgColorText(p.title,maxLines:2,overflow:TextOverflow.ellipsis),
      content:Column(mainAxisSize:MainAxisSize.min,crossAxisAlignment:CrossAxisAlignment.stretch,children:[
        Text('${_name(c)} · ${_clock(p.start)} – ${_clock(p.stop)}',style:const TextStyle(color:Colors.white70,fontSize:13)),
        const SizedBox(height:12),TextButton.icon(autofocus:true,style:_iptvDialogButtonStyle,icon:const Icon(Icons.info_outline),label:const Text('Información'),onPressed:()=>Navigator.pop(ctx,'info')),
        if(p.stop.isAfter(DateTime.now())&&_visionRecorder.supported(c))TextButton.icon(style:_iptvDialogButtonStyle,icon:const Icon(Icons.fiber_manual_record),label:Text(activeRecording==null?'Grabar programa':_visionRecorder.jobs[activeRecording]?['state']=='scheduled'?'Cancelar grabación':'Detener grabación'),onPressed:()=>Navigator.pop(ctx,'record')),
        if(p.start.isAfter(DateTime.now()))TextButton.icon(style:_iptvDialogButtonStyle,icon:const Icon(Icons.notifications),label:Text(_reminders.containsKey(_reminderId(c,p))?'Cancelar recordatorio':'Recordar programa'),onPressed:()=>Navigator.pop(ctx,'reminder')),
        if(!vertical)Focus(onKeyEvent:(_,event){if(event.logicalKey!=LogicalKeyboardKey.arrowRight)return KeyEventResult.ignored;if(event is KeyUpEvent)Navigator.pop(ctx,'channel');return KeyEventResult.handled;},child:TextButton(style:_iptvDialogButtonStyle,onPressed:()=>Navigator.pop(ctx,'channel'),child:const Row(children:[Icon(Icons.settings),SizedBox(width:8),Expanded(child:Text('Opciones del canal')),Icon(Icons.chevron_right)]))),
      ]),
    ));
    if(mounted&&action=='record'){await _programmeRecordAction(c,p);return;}
    if(mounted&&action=='channel'){await _channelContext();return;}
    if(mounted&&action=='reminder'){await _editReminder(c,p);return;}
    if(!mounted||action!='info')return;
    await Future<void>.delayed(const Duration(milliseconds:200));
    if(!mounted)return;
    var last=initial;
    await _consultationDialog<void>(barrierColor:Colors.black54,builder:(_)=>_ProgrammeInfoDialog(entries:entries,initial:initial,channelName:_name(c),channelLogo:_logo(c),channelNumber:vertical?_verticalRows.indexOf(_verticalSelected)+1:_channelNumber(_highlightIndex),onSelected:(i)=>last=i,canRecord:(p)=>_visionRecorder.supported(c)&&p.stop.isAfter(DateTime.now()),isRecorded:(p)=>_visionRecorder.activeId(c,p)!=null,isReminded:(p)=>_reminders.containsKey(_reminderId(c,p)),onRecord:(p)=>_programmeRecordAction(c,p),onReminder:(p)=>_editReminder(c,p)));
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
      backgroundColor:const Color(0xFF1B202A),title:Text(_groupLabel(key)),
      content:Column(mainAxisSize:MainAxisSize.min,crossAxisAlignment:CrossAxisAlignment.stretch,children:[
        TextButton.icon(autofocus:true,style:_iptvDialogButtonStyle,onPressed:()=>Navigator.pop(ctx,'favorites'),icon:const Icon(Icons.star_border),label:const Text('Gestionar favoritos')),
        if(parts!=null)TextButton.icon(style:_iptvDialogButtonStyle,onPressed:()=>Navigator.pop(ctx,'names'),icon:const Icon(Icons.edit),label:const Text('Editar nombres de canales')),
        if(parts!=null)TextButton.icon(style:_iptvDialogButtonStyle,onPressed:()=>Navigator.pop(ctx,'order'),icon:const Icon(Icons.swap_vert),label:const Text('Ordenar grupos de la lista')),
        if(actual)TextButton.icon(style:_iptvDialogButtonStyle,onPressed:()=>Navigator.pop(ctx,'hide'),icon:const Icon(Icons.visibility_off),label:const Text('Ocultar grupo')),
        TextButton(style:_iptvDialogButtonStyle,onPressed:()=>Navigator.pop(ctx),child:const Text('Cancelar')),
      ]),
    ));
    if(!mounted)return;
    if(action=='favorites')await _batchFavorites(key);
    if(action=='names'&&parts!=null)await _editNames(parts[0] as String,parts[1]==''?null:parts[1] as String?);
    if(action=='order'&&parts!=null)_beginGroupOrder(key);
    if(action=='hide'&&parts!=null){
      final yes=await _consultationDialog<bool>(builder:(ctx)=>AlertDialog(title:const Text('Ocultar grupo'),content:const Text('Podrás recuperarlo desde Gestionar grupos. Los favoritos se conservan.'),actions:[TextButton(autofocus:true,style:_iptvDialogButtonStyle,onPressed:()=>Navigator.pop(ctx,false),child:const Text('Cancelar')),TextButton(style:_iptvDialogButtonStyle,onPressed:()=>Navigator.pop(ctx,true),child:const Text('Ocultar'))]));
      if(yes==true&&mounted)await _hideFromGuide(parts[0] as String,parts[1] as String,group:true);
    }
  }

  Future<void> _channelContext() async {
    final vertical = _verticalGuide;
    if (vertical ? _verticalRows.isEmpty : _visibleIndices.isEmpty) return;
    final c = widget.channels[vertical ? _verticalSelected : _highlightIndex];
    final action = await _consultationDialog<String>(barrierColor: Colors.black26, builder: (ctx) => AlertDialog(
      backgroundColor: const Color(0xFF1B202A), shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)), title: Text(_name(c), style: const TextStyle(color: Colors.white, fontSize: 18)),
      content: SizedBox(width: 300, child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        TextButton.icon(autofocus: true, style: _iptvDialogButtonStyle, icon: const Icon(Icons.edit, size: 19), label: const Text('Renombrar canal'), onPressed: () => Navigator.pop(ctx, 'rename')),
        if (!(vertical ? _verticalGroupKey=='Últimos canales' : _recentOnly)) TextButton.icon(style: _iptvDialogButtonStyle, icon: const Icon(Icons.swap_vert, size: 19), label: const Text('Ordenar canales'), onPressed: () => Navigator.pop(ctx, 'move')),
        TextButton.icon(style: _iptvDialogButtonStyle, icon: const Icon(Icons.image, size: 19), label: const Text('Origen del logotipo'), onPressed: () => Navigator.pop(ctx, 'logo')),
        TextButton.icon(style: _iptvDialogButtonStyle, icon: const Icon(Icons.calendar_today, size: 19), label: const Text('Asignar EPG'), onPressed: () => Navigator.pop(ctx, 'epg')),
        TextButton.icon(style: _iptvDialogButtonStyle, icon: const Icon(Icons.star_border, size: 19), label: Text(widget.isFavorite(c) ? 'Quitar de favoritos' : 'Añadir a favoritos'), onPressed: () => Navigator.pop(ctx, 'favorite')),
        TextButton.icon(style: _iptvDialogButtonStyle, icon: const Icon(Icons.visibility_off, size: 19), label: const Text('Ocultar canal'), onPressed: () => Navigator.pop(ctx, 'hide')),
        TextButton.icon(style: _iptvDialogButtonStyle, icon: const Icon(Icons.link, size: 19), label: const Text('Gestionar fuentes alternativas'), onPressed: () => Navigator.pop(ctx, 'sources')),
        if(_canAddToSourceGroup(c))TextButton.icon(style:_iptvDialogButtonStyle,icon:const Icon(Icons.playlist_add,size:19),label:const Text('Añadir a grupo de fuentes alternativas'),onPressed:()=>Navigator.pop(ctx,'addSourceGroup')),
      ])),
    ));
    if (!mounted) return;
    if (action == 'sources') await _manageSources(c);
    if (action == 'addSourceGroup') await _addToSourceGroup(c);
    if (action == 'favorite') await _toggleGuideFavorite(c);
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

  Future<void> _assignEpg(_Channel c) async {
    final names = widget.epgNames(c);
    final ids = names.keys.toList();
    final selected = await showDialog<String>(context: context, barrierColor: Colors.black26,
      builder: (_) => _EpgChannelPicker(title: _name(c), ids: ids, names: names, selectedId: widget.rawEpgId(c)));
    if (!mounted || selected == null) return;
    await widget.onAssignEpg(c, selected.isEmpty ? null : selected);
    if (mounted) setState(() { final at = _guideAnchor ?? DateTime.now(); _programmeIndex = _programmes(_highlightIndex).indexWhere((p) => !at.isBefore(p.start) && at.isBefore(p.stop)); });
  }

  Future<void> _options() async {
    final selected = _preview || _showChannels ? widget.channels[_highlightIndex] : _channel;
    final action = await _consultationDialog<String>(builder: (ctx) => AlertDialog(
      title: Text(_name(selected)), actions: [
        TextButton(autofocus: true, onPressed: () => Navigator.pop(ctx, 'favorite'), child: Text(widget.isFavorite(selected) ? 'Quitar de favoritos' : 'Añadir a favoritos')),
        TextButton(onPressed:()=>Navigator.pop(ctx,'sources'),child:const Text('Gestionar fuentes alternativas')),
        if(_canAddToSourceGroup(selected))TextButton(onPressed:()=>Navigator.pop(ctx,'addSourceGroup'),child:const Text('Añadir a grupo de fuentes alternativas')),
        if(_availableSources(_channel).length>1)TextButton(onPressed:()=>Navigator.pop(ctx,'source'),child:const Text('Cambiar fuente')),
        TextButton(onPressed: () => Navigator.pop(ctx, 'exit'), child: const Text('Salir de IPTV')),
        TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cerrar')),
      ]));
    if (!mounted) return;
    if(action=='sources')await _manageSources(selected);
    if(action=='addSourceGroup')await _addToSourceGroup(selected);
    if(action=='source')await _choosePlaybackSource();
    if (action == 'exit') { await _exitIptv(); return; }
    if (action == 'favorite') { await widget.onFavorite(selected); if (mounted) setState(() {}); }
    if (mounted) _playerFocus.requestFocus();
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
  int get _failoverSeconds {final value=widget.custom['failoverSeconds'];return value is int&&[3,5,10,15].contains(value)?value:10;}
  bool get _failoverNotice=>widget.custom['failoverNotice']!=false;
  bool get _preferLastSource=>widget.custom['preferLastSource']==true;
  _Channel? _sourceOverride;
  String? _sourceSessionId;
  final Set<String> _attemptedSources={};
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
    final prefs=await SharedPreferences.getInstance();
    await prefs.setString('vision_iptv_tune_context',jsonEncode({'id':_channel.favoriteId,'group':_tunedGroup,'recent':_tunedRecent,'source':_playingSource.toResumeJson()}));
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
  void _resetSourceSession(){
    _associationResume=false;
    _rememberTuneContext();
    _sourceGeneration++;_sourceDeadline?.cancel();_sourceRetry?.cancel();
    _sourceFailurePending=false;_sourceOpening=false;_sourceOverride=null;
    _sourceSessionId=_channel.favoriteId;_attemptedSources.clear();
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
    if(_associationTesting)return;
    if(!mounted||_exiting||_closing!=null)return;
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
    if(!mounted||_exiting||_closing!=null||!_sourceFailurePending)return;
    if(_switching||_sourceOpening||_preparingCatalog){
      final gen=_sourceGeneration;
      _sourceRetry=Timer(const Duration(milliseconds:250),(){if(mounted&&gen==_sourceGeneration)unawaited(_tryNextSource());});return;
    }
    _sourceFailurePending=false;
    _attemptedSources.add(_playingSource.favoriteId);
    final candidates=_availableSources(_channel).where((c)=>!_attemptedSources.contains(c.favoriteId)&&_visionRecorder.connectionBlockers(c).isEmpty).toList();
    final last=widget.custom['lastWorkingSources'];
    if(_preferLastSource&&last is Map){
      final i=candidates.indexWhere((c)=>c.favoriteId==last[_channel.favoriteId]);
      if(i>0)candidates.insert(0,candidates.removeAt(i));
    }
    if(candidates.isEmpty){await _exhaustedSources();return;}
    await _selectPlaybackSource(candidates.first);
  }
  Future<void> _selectPlaybackSource(_Channel source,{bool manual=false}) async {
    if(!mounted||_exiting||_closing!=null||_switching||_sourceOpening)return;
    if(manual){if(!await _allowLiveConnection(source)||!mounted)return;}else if(_visionRecorder.connectionBlockers(source).isNotEmpty)return;
    _sourceGeneration++;_sourceDeadline?.cancel();_sourceRetry?.cancel();_sourceFailurePending=false;
    if(manual)_attemptedSources.clear();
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
  void _rememberWorkingSource(){
    unawaited(_saveTuneContext());
    if(!_preferLastSource||_associatedIds(_channel.favoriteId).length<2)return;
    final raw=widget.custom['lastWorkingSources'];
    final values=raw is Map?Map<String,dynamic>.from(raw):<String,dynamic>{};
    values[_channel.favoriteId]=_playingSource.favoriteId;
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
    _associationQueue=_associationQueue.then((_)async{
      if(!mounted||_exiting||_closing!=null)return;
      if(!_associationTesting){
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
        if(ready&&p!=null)CustomPaint(painter:const _DiscoverVideoHole(Color(0xFF171C25))),
        SizedBox(key:_associationVideoKey,child:ready&&p!=null?const SizedBox.expand():const ColoredBox(color:Colors.black,child:Center(child:Icon(Icons.play_arrow,color:Colors.white70)))),
        if(!ready&&p!=null)const Center(child:Icon(Icons.tv,color:Colors.white70)),
      ]))),
      SizedBox(height:18,child:Center(child:Text(ready?(status=='En reproducción'?'Leyendo resolución y FPS…':status.substring('En reproducción · '.length)):status,maxLines:1,overflow:TextOverflow.ellipsis,style:const TextStyle(fontSize:11,color:Color(0xFF90CAF9))))),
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
    final catalog={for(final c in widget.channels)c.favoriteId:c};
    String query=_name(channel).trim().split(RegExp(r'\s+')).take(3).join(' ');
    bool enabled=_failoverEnabled, notice=_failoverNotice, prefer=_preferLastSource;
    int seconds=_failoverSeconds;
    bool? saved;
    try{saved=await _consultationDialog<bool>(builder:(ctx)=>_SourceAssociationDialog(
      channelName:_name(channel), channelLogo:_logo(channel), channelId:channel.favoriteId,
      ids:ids, initialQuery:query, enabled:enabled, notice:notice, prefer:prefer, seconds:seconds,
      search:(q){
        final terms=_normalizeIptvSearch(q).trim().split(RegExp(r'\s+')).where((t)=>t.isNotEmpty).toList();
        return catalog.values.where((c)=>terms.every((t)=>_normalizeIptvSearch('${_name(c)} ${c.name}').contains(t))).map((c)=>c.favoriteId).toList();
      },
      name:(id)=>catalog[id]==null?'Fuente no disponible':_name(catalog[id]!),
      origin:(id)=>catalog[id]==null?'':'(${catalog[id]!.sourceName}/${catalog[id]!.group})',
      members:_associatedIds,
      preview:_associationPreview,onTest:(id){final c=catalog[id];if(c!=null)unawaited(_testAssociation(c));},blockRelease:(key)=>_blockedGuideOk=key,
      onSave:(auto,wait,last,show){enabled=auto;seconds=wait;prefer=last;notice=show;},
    ));}finally{await _finishAssociationPreview();}
    if(saved!=true||!mounted)return;
    final affected=ids.toSet()..addAll(originalIds);
    final groups=<List<String>>[];
    for(final group in _sourceAssociations){
      final remaining=group.where((id)=>!affected.contains(id)).toList();
      if(remaining.length>1)groups.add(remaining);
    }
    if(ids.length>1)groups.add(ids);
    setState((){widget.custom['sourceAssociations']=groups;widget.custom['failoverEnabled']=enabled;widget.custom['failoverSeconds']=seconds;widget.custom['preferLastSource']=prefer;widget.custom['failoverNotice']=notice;});
    await _saveCustom();
    await widget.onAssociationsChanged();
    visionDiscoverIptvChanged.value++;
    if(mounted){setState((){});_scheduleGuidePage();}
  }
  Future<void> _choosePlaybackSource() async {
    final sources=_availableSources(_channel);
    if(sources.length<2)return;
    final chosen=await _consultationDialog<_Channel>(builder:(ctx)=>AlertDialog(title:Text('Cambiar fuente · ${_name(_channel)}'),content:SizedBox(width:500,height:280,child:ListView.builder(itemCount:sources.length,itemBuilder:(_,i){final c=sources[i];return TextButton(style:_iptvDialogButtonStyle,autofocus:c.favoriteId==_playingSource.favoriteId,onPressed:()=>Navigator.pop(ctx,c),child:Text('${i+1}. ${_name(c)} (${c.sourceName}/${c.group})${c.favoriteId==_playingSource.favoriteId?' (Actual)':''}'));})),actions:[TextButton(onPressed:()=>Navigator.pop(ctx),child:const Text('Cancelar'))]));
    if(chosen!=null&&mounted&&(chosen.favoriteId!=_playingSource.favoriteId||_failed))await _selectPlaybackSource(chosen,manual:true);
  }

  @override
  void initState() {
    super.initState();
    if (widget.settingsOnly) {
      _channelIndex = 0; _highlightIndex = 0;
      _preview = false; _showName = false;
      unawaited(_openSettings());
      return;
    }
    _seenWriting.addAll(_visionRecorder.writing);
    _visionRecorder.changes.addListener(_recordingChanged);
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
    WidgetsBinding.instance.addPostFrameCallback((_) { if (mounted) { _scrollPreview(); if (_tuned) unawaited(_start()); } });
  }

  Future<void> _start() async {
    try {
      if (!mounted || _closing != null) return;
      if(_sourceSessionId!=_channel.favoriteId){
        _resetSourceSession();
        if(widget.startFullscreen&&!widget.fromDiscover&&_autoFirstReady==null){
          final prefs=await SharedPreferences.getInstance();
          final saved=_readIptvMap(prefs.getString('vision_iptv_tune_context'));
          if(saved['id']==_channel.favoriteId){
            _tunedGroup=saved['group'] as String?;_tunedRecent=saved['recent']==true;_restoreTuneContext();
            final source=_Channel.fromResumeJson(jsonEncode(saved['source']));
            if(_preferLastSource&&source!=null&&_associatedIds(_channel.favoriteId).contains(source.favoriteId)&&_iptvLists(prefs).any((l)=>l['id']==source.source&&l['active']=='true'))_sourceOverride=source;
          }
        }
      }
      _startup.start();
      unawaited(_wakelock.setEnabled(true));
      await PlaybackCoordinator.instance.claimVideo();
      debugPrint('[VisionIPTV] claim: ${_startup.elapsedMilliseconds} ms');
      if (!mounted || _closing != null) return;
      final player = Player(useExoPlayer: widget.useExoPlayer, hardwareDecoding: true);
      _player = player;
      _errors = player.streams.error.listen((_) {
        if (mounted&&identical(player,_player)) _sourceFailure();
      });
      _sourceBuffering=player.streams.buffering.listen((buffering){if(!mounted||!identical(player,_player)||_switching||!_ready)return;if(buffering){_armSourceDeadline();}else{_sourceDeadline?.cancel();}});
      _frames = player.streams.playbackRestart.listen((_) {
        if (mounted) {
          if (!_ready) {
            debugPrint('[VisionIPTV] playback restart: ${_startup.elapsedMilliseconds} ms');
          }
          final firstFrame = !_ready;
          _sourceDeadline?.cancel();_sourceRetry?.cancel();_sourceFailurePending=false;
          setState(() { _ready = true; _failed = false; });
          if(firstFrame&&!_associationResume)_rememberWorkingSource();
          if(firstFrame&&_associationResume){_associationResume=false;if(widget.afr)unawaited(_matchIptvRate(player,_afrGeneration));}
          else if (firstFrame) { _autoFirstReady ??= DateTime.now(); _lastInteraction = DateTime.now(); _beginCatalog(); unawaited(widget.onTuned(_channel)); if (widget.afr) unawaited(_matchIptvRate(player, _afrGeneration)); }
          _scheduleResize();
          unawaited(_readStats());
        }
      });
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
      if(!mounted||_closing!=null)return;
      if(_visionRecorder.connectionBlockers(_playingSource).isNotEmpty){setState(()=>_failed=true);_beginCatalog();return;}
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

  bool _connectionPrompt=false;
  Future<bool> _allowLiveConnection(_Channel channel) async {
    if(_connectionPrompt)return false;
    _connectionPrompt=true;
    try{
      await _visionRecorder.refreshConnections();
      if(!mounted)return false;
      final blockers=_visionRecorder.connectionBlockers(channel);
      if(blockers.isEmpty)return true;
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
  Future<void> _switchChannel(int index) async {
    final player = _player;
    if (!mounted || _closing != null || _switching || widget.channels.isEmpty) return;
    final recreate=_failed||player==null;
    final next = (index % widget.channels.length + widget.channels.length) % widget.channels.length;
    if (next == _channelIndex && !_failed) return;
    if(!await _allowLiveConnection(widget.channels[next])||!mounted||_closing!=null||_switching)return;
    _timer?.cancel();
    setState(() {
      _switching = true;
      _channelIndex = next;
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
    _resetSourceSession();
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

  Future<void> _close() => _closing ??= _release();
  Future<void> _release() async {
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

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused && (_afrSwitching || _externalPicker)) return;
    if (state == AppLifecycleState.paused || state == AppLifecycleState.detached) {
      if(_editingGroupOrder)_finishGroupOrder();
      if(_editingChannelOrder)_finishChannelOrder();
      unawaited(_close());
      if (mounted) Navigator.of(context).maybePop();
    }
  }

  @override
  void dispose() {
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
    _leftHold?.cancel(); _backHold?.cancel(); _favoriteHold?.cancel(); _statusTimer?.cancel();
    _statsRetry?.cancel();
    _clockTimer?.cancel(); _guidePageTimer?.cancel(); _catalogFallback?.cancel(); _autoRefreshTimer?.cancel();
    _recNoticeTimer?.cancel();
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
  String _slotLabel(DateTime d) => d.hour == 0 && d.minute == 0 ? '${_dateLabel(d)}  ${_clock(d)}' : _clock(d);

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
    const blue = Color(0xFF90CAF9), surface = Color(0xFF242A36), header = Color(0xFF303847);
    const muted = Colors.white70;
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
        Text('${days[date.weekday-1]}, ${date.day} ${months[date.month-1]} ${_clock(now)}',style:const TextStyle(color:blue,fontSize:15,fontWeight:FontWeight.bold)),
      ])),
      const SizedBox(height:8),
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
          Container(height:headerHeight,color:header,padding:const EdgeInsets.symmetric(horizontal:10),alignment:Alignment.centerLeft,child:const Text('Grupos',style:TextStyle(color:Colors.white,fontSize:16,fontWeight:FontWeight.bold))),
          const SizedBox(height:4),Expanded(child:ListView.builder(padding:const EdgeInsets.symmetric(horizontal:5),controller:_verticalGroupsScroll,itemExtent:_verticalGroupExtent,itemCount:groupKeys.length,cacheExtent:_verticalGroupExtent*2,addAutomaticKeepAlives:false,itemBuilder:(_,i){
            final g=groupKeys[i], p=_groupParts(g); final isHeader=p!=null&&p[1]==null; final focused=_verticalColumn==-1&&g==_verticalGroupFocus; final fg=focused?const Color(0xFF10151D):Colors.white;
            return Container(margin:const EdgeInsets.only(bottom:2),padding:EdgeInsets.only(left:p!=null&&!isHeader?20:8,right:8),decoration:BoxDecoration(color:focused?(_editingGroupOrder?blue:const Color(0xFFE3EEFF)):g==key?const Color(0xFF39485B):Colors.transparent,borderRadius:BorderRadius.circular(6)),child:Row(children:[
              if(isHeader) Icon(_expandedSources.contains(p![0])?Icons.expand_more:Icons.chevron_right,color:fg,size:17) else if(g=='Favoritos') Icon(Icons.star_border,color:fg,size:16) else if(g=='Todos') Icon(Icons.list,color:fg,size:16),
              const SizedBox(width:6),Expanded(child:Text(_groupLabel(g),maxLines:1,overflow:TextOverflow.ellipsis,style:TextStyle(color:fg,fontSize:14,fontWeight:isHeader?FontWeight.bold:FontWeight.normal))),
              if(_editingGroupOrder&&focused&&_groupOrderPicked)Icon(Icons.swap_vert,color:fg,size:20),
            ]));
          })),const SizedBox(height:4),
        ])));
        final menuPanel = SizedBox(width:menuWidth,child:panel(Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
          Container(height:headerHeight,color:header,padding:const EdgeInsets.symmetric(horizontal:10),alignment:Alignment.centerLeft,child:const Text('IPTV',style:TextStyle(color:Colors.white,fontSize:16,fontWeight:FontWeight.bold))),
          const SizedBox(height:4),
          Expanded(child:ListView.builder(padding:const EdgeInsets.symmetric(horizontal:5),itemExtent:_verticalGroupExtent,itemCount:_visibleMenuIndices.length,itemBuilder:(_,row){
            final i=_visibleMenuIndices[row];
            final focused=_verticalColumn==-2&&i==_menuIndex,fg=focused?const Color(0xFF10151D):Colors.white;
            return Container(margin:const EdgeInsets.only(bottom:2),padding:const EdgeInsets.symmetric(horizontal:8),decoration:BoxDecoration(color:focused?const Color(0xFFE3EEFF):Colors.transparent,borderRadius:BorderRadius.circular(6)),child:Row(children:[Icon(_menuIcons[i],color:fg,size:18),const SizedBox(width:8),Expanded(child:Text(_menuLabels[i],maxLines:2,overflow:TextOverflow.ellipsis,style:TextStyle(color:fg,fontSize:14))),if(i==7&&_visionRecorder.recordingCount>0)Text('● ${_visionRecorder.recordingCount}',style:const TextStyle(color:Colors.redAccent,fontSize:12))]));
          })),
          if(_menuStatus.isNotEmpty) Padding(padding:const EdgeInsets.all(8),child:Text(_menuStatus,style:const TextStyle(color:muted,fontSize:11))),
        ])));
        return Row(crossAxisAlignment:CrossAxisAlignment.start,children:[
          SizedBox(width:movableWidth,height:constraints.maxHeight,child:ClipRect(child:Stack(children:[
            AnimatedPositioned(duration:const Duration(milliseconds:180),curve:Curves.easeOutCubic,left:_verticalColumn==-2?0:_verticalColumn==-1?-(menuWidth+10):-(menuWidth+10+groupWidth+10),top:0,bottom:0,width:menuWidth+10+groupWidth+10+movableWidth,child:Row(children:[
          menuPanel,const SizedBox(width:10),groupPanel,const SizedBox(width:10),
          SizedBox(width:leftWidth,child:panel(Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
            Container(height:headerHeight,color:header,padding:const EdgeInsets.symmetric(horizontal:10),alignment:Alignment.centerLeft,child:Text(groupLabel,maxLines:2,overflow:TextOverflow.ellipsis,style:const TextStyle(color:Colors.white,fontSize:15,fontWeight:FontWeight.bold))),
            const SizedBox(height:4),
            Expanded(child:_preparingCatalog ? const Center(child:Text('Preparando guía…',style:TextStyle(color:muted))) :
              rows.isEmpty ? const Center(child:Text('Sin canales',style:TextStyle(color:muted))) : ListView.builder(padding:const EdgeInsets.symmetric(horizontal:5),controller:_verticalChannelsScroll,itemExtent:_verticalChannelExtent,itemCount:rows.length,cacheExtent:_verticalChannelExtent*2,addAutomaticKeepAlives:false,itemBuilder:(_,i) {
                final index = rows[i], c = widget.channels[index];
                final chosen = index == _verticalSelected, focused = chosen && _verticalColumn == 0;
                final fg = focused ? const Color(0xFF10151D) : Colors.white;
                final live = currentFor(c);
                final h = _verticalChannelExtent;
                return Container(key:ValueKey(c.favoriteId),margin:const EdgeInsets.only(bottom:2),padding:const EdgeInsets.symmetric(horizontal:7),
                  decoration:BoxDecoration(color:focused?(_editingChannelOrder?blue:const Color(0xFFE3EEFF)):chosen?const Color(0xFF39485B):Colors.transparent,borderRadius:BorderRadius.circular(7)),
                  child:Row(children:[
                    logoFor(c,(h*.82).clamp(24.0,54.0).toDouble(),(h*.64).clamp(20.0,42.0).toDouble(),fg),
                    const SizedBox(width:7),Expanded(child:Column(mainAxisAlignment:MainAxisAlignment.center,crossAxisAlignment:CrossAxisAlignment.start,children:[
                      _IptvMarquee(text:'${i+1}  ${_name(c)}',active:focused,style:TextStyle(color:fg,fontSize:14,fontWeight:FontWeight.w600)),
                      if (live != null) ...[
                        EpgColorText(live.title,maxLines:1,overflow:TextOverflow.ellipsis,style:TextStyle(color:focused?const Color(0xFF34485E):blue,fontSize:12)),
                        const SizedBox(height:3),
                        LinearProgressIndicator(value:progress(live),minHeight:2,color:focused?const Color(0xFF307BD6):blue,backgroundColor:focused?Colors.black26:Colors.white24),
                      ],
                    ])),
                    if(_editingChannelOrder&&focused&&_channelOrderPicked)Icon(Icons.swap_vert,color:fg,size:20),
                    if(_associatedIds(c.favoriteId).length>1)const Icon(Icons.link,color:Color(0xFF90CAF9),size:15),
                    if (widget.isFavorite(c)) const Padding(padding:EdgeInsets.only(left:3),child:Icon(Icons.star,color:Colors.amber,size:12)),
                    if (index == _channelIndex) Icon(Icons.play_arrow,color:fg,size:15),
                  ]));
              })),
            const SizedBox(height:4),
          ]))),
          const SizedBox(width:10),
          SizedBox(width:programmeWidth,child:panel(Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
            Container(height:headerHeight,color:header,padding:const EdgeInsets.symmetric(horizontal:9),child:Row(children:[
              logoFor(focusedChannel,headerHeight*.85,headerHeight*.75,Colors.white),
              const SizedBox(width:8),Expanded(child:Column(mainAxisAlignment:MainAxisAlignment.center,crossAxisAlignment:CrossAxisAlignment.start,children:[
                Text(_name(focusedChannel),maxLines:1,overflow:TextOverflow.ellipsis,style:const TextStyle(color:Colors.white,fontSize:16,fontWeight:FontWeight.bold)),
                Text([focusedChannel.sourceName,focusedChannel.group].where((v)=>v.isNotEmpty).join(' • '),maxLines:1,overflow:TextOverflow.ellipsis,style:const TextStyle(color:muted,fontSize:12)),
              ])),
            ])),
            const SizedBox(height:4),
            Expanded(child:programmes.isEmpty?const Center(child:Text('Sin programación',style:TextStyle(color:muted))):
              ListView.builder(padding:const EdgeInsets.symmetric(horizontal:5),controller:_verticalProgrammesScroll,itemExtent:_verticalProgrammeExtent,itemCount:programmeRows.length,cacheExtent:_verticalProgrammeExtent*2,addAutomaticKeepAlives:false,itemBuilder:(_,row) {
                final i = programmeRows[row];
                if (i == null) { final next = programmeRows[row+1]!; return Padding(padding:const EdgeInsets.symmetric(horizontal:7),child:Align(alignment:Alignment.centerLeft,child:Text(dayLabel(programmes[next].start),maxLines:1,overflow:TextOverflow.ellipsis,style:const TextStyle(color:blue,fontSize:14,fontWeight:FontWeight.bold)))); }
                final p = programmes[i], chosen = i == _verticalProgrammeIndex, focused = chosen && _verticalColumn == 1;
                final live = !now.isBefore(p.start) && now.isBefore(p.stop);
                final fg = focused?const Color(0xFF10151D):live?blue:Colors.white;
                return Container(margin:const EdgeInsets.only(bottom:2),padding:const EdgeInsets.symmetric(horizontal:7),
                  decoration:BoxDecoration(color:focused?const Color(0xFFE3EEFF):chosen?const Color(0xFF39485B):Colors.transparent,borderRadius:BorderRadius.circular(6)),
                  child:Row(children:[
                    SizedBox(width:50,child:Text(_clock(p.start),style:TextStyle(color:fg,fontSize:13))),
                    Expanded(child:EpgColorText(p.title,maxLines:1,overflow:TextOverflow.ellipsis,style:TextStyle(color:fg,fontSize:14,fontWeight:focused?FontWeight.w600:FontWeight.normal))),
                    _recordingMark(widget.channels[_verticalSelected],p),
                    if(_reminders.containsKey(_reminderId(widget.channels[_verticalSelected],p)))const Icon(Icons.notifications,color:Colors.amber,size:14),
                    if (live) Icon(Icons.play_arrow,color:fg,size:13),
                  ]));
              })),
            const SizedBox(height:4),
          ]))),
          ])),
          if (_settingsOpen) Positioned.fill(child:_iptvSettingsPanel()),
          ]))),
          const SizedBox(width:12),
          SizedBox(width:rightWidth,child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
            if (_showGuidePreview) SizedBox(height:video.height) else if (selected!=null && selected.poster.startsWith('http')) SizedBox(height:(constraints.maxHeight*.48).clamp(1.0,constraints.maxHeight).toDouble(),width:rightWidth,child:Padding(padding:const EdgeInsets.all(3),child:ClipRRect(borderRadius:BorderRadius.circular(9),child:Image.network(selected.poster,cacheHeight:512,fit:BoxFit.contain,errorBuilder:(_,__,___)=>const SizedBox.shrink())))),
            const SizedBox(height:10),
            Expanded(child:DecoratedBox(decoration:BoxDecoration(color:surface,borderRadius:BorderRadius.circular(9),border:Border.all(color:_verticalColumn==2?blue:Colors.transparent,width:2)),child:Padding(padding:const EdgeInsets.all(10),child:selected==null?const Center(child:Text('Sin programación',style:TextStyle(color:muted))):Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
              EpgColorText(selected.title,maxLines:2,overflow:TextOverflow.ellipsis,style:const TextStyle(color:Colors.white,fontSize:17,fontWeight:FontWeight.bold)),
              const SizedBox(height:5),
              Row(children:[
                Text('${_clock(selected.start)} – ${_clock(selected.stop)}',style:const TextStyle(color:muted,fontSize:12)),
                if (!now.isBefore(selected.start)&&now.isBefore(selected.stop)) ...[
                  const SizedBox(width:7),Expanded(child:LinearProgressIndicator(value:progress(selected),minHeight:3,color:blue,backgroundColor:Colors.white24)),
                  const SizedBox(width:7),Text('${selected.stop.difference(now).inMinutes} min',style:const TextStyle(color:muted,fontSize:12)),
                ],
              ]),
              if (selected.subtitle.isNotEmpty) Padding(padding: const EdgeInsets.only(top: 4), child: EpgColorText(selected.subtitle, maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(color: Colors.white70, fontSize: 12))),
              const SizedBox(height:8),
              Expanded(child:LayoutBuilder(builder:(_,c) => Row(crossAxisAlignment:CrossAxisAlignment.start,children:[
                if (_showGuidePreview && selected.poster.startsWith('http') && c.maxWidth>=170 && c.maxHeight>=65 && !_fastScroll) ...[
                  SizedBox(width:(c.maxWidth*.29).clamp(40.0,112.0).toDouble(),height:c.maxHeight,child:ClipRRect(borderRadius:BorderRadius.circular(6),child:Image.network(selected.poster,cacheHeight:256,fit:BoxFit.contain,alignment:Alignment.topCenter,errorBuilder:(_,__,___)=>const SizedBox.shrink()))),
                  const SizedBox(width:9),
                ],
                Expanded(child:Scrollbar(controller:_verticalSynopsisScroll,thumbVisibility:_verticalColumn==2,child:SingleChildScrollView(controller:_verticalSynopsisScroll,padding:const EdgeInsets.only(right:8),child:EpgColorText(selected.displayDescription,style:const TextStyle(color:Colors.white,fontSize:14,height:1.22))))),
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
        Expanded(child: EpgColorText(p?.title ?? _name(channel), maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 17, fontWeight: FontWeight.bold))),
        if (widget.isFavorite(channel)) const Icon(Icons.star, color: Colors.amber, size: 20),
      ]),
      const SizedBox(height: 5),
      Row(children: [
        if (p != null) Text('${_clock(p.start)} – ${_clock(p.stop)}', style: const TextStyle(color: Colors.white70, fontSize: 14)),
        if (live) ...[
          const SizedBox(width: 10),
          SizedBox(width: 45, child: LinearProgressIndicator(value: progress, color: const Color(0xFF90CAF9), backgroundColor: Colors.white24)),
          const SizedBox(width: 8),
          Text('${p!.stop.difference(now).inMinutes} min', style: const TextStyle(color: Colors.white70)),
        ],
        const Spacer(),
        Flexible(child: Text([channel.sourceName, channel.group].where((v) => v.isNotEmpty).join(' - '), maxLines: 1, overflow: TextOverflow.ellipsis, textAlign: TextAlign.right, style: const TextStyle(color: Colors.white70, fontSize: 12))),
      ]),
      if (p != null && p.subtitle.isNotEmpty) EpgColorText(p.subtitle, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(color: Colors.white70, fontSize: 12)),
      const SizedBox(height: 7),
      Expanded(child: EpgColorText(p?.displayDescription ?? '', maxLines: 6, overflow: TextOverflow.ellipsis, style: const TextStyle(color: Colors.white70, fontSize: 14))),
    ]);
    if (!includePoster || poster.isEmpty || _fastScroll || !poster.startsWith('http')) return details;
    return Row(children: [Expanded(child: details), const SizedBox(width: 12), SizedBox(width: 108, height: 162, child: ClipRRect(borderRadius: BorderRadius.circular(9), child: Image.network(poster, cacheHeight: 324, fit: BoxFit.contain, errorBuilder: (_, _, _) => const SizedBox.shrink())))]);
  }

  Widget _gridPoster() {
    final c=widget.channels[_highlightIndex];
    final poster=(_selectedProgramme ?? (_guide[widget.epgId(c)]??const <_Programme>[]).where(_isOnAir).firstOrNull)?.poster??'';
    return poster.startsWith('http')&&!_fastScroll?Image.network(poster,cacheHeight:324,fit:BoxFit.contain,errorBuilder:(_,__,___)=>const SizedBox.shrink()):const SizedBox.shrink();
  }

  Widget _groupTile(int index, Color focus, Color surface) {
    final key = _groups[index], p = _groupParts(key);
    final header = p != null && p[1] == null;
    final selected = index == _groupIndex;
    final fg = selected ? Colors.black : Colors.white;
    return Container(height: 36, margin: const EdgeInsets.only(bottom: 2), padding: EdgeInsets.only(left: p != null && !header ? 20 : 9, right: 6),
      decoration: BoxDecoration(color: selected ? focus : header ? const Color(0xFF343A45) : surface, borderRadius: BorderRadius.circular(7)),
      child: Row(children: [
        if (key == 'Favoritos') Icon(Icons.star, size: 16, color: selected ? Colors.black : Colors.amber),
        if (header) Icon(_expandedSources.contains(p[0]) ? Icons.expand_more : Icons.chevron_right, size: 17, color: fg),
        if (header || key == 'Favoritos') const SizedBox(width: 5),
        Expanded(child: Text(_groupLabel(key), maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(color: fg, fontSize: 13, fontWeight: header ? FontWeight.bold : FontWeight.normal))),
        if(_editingGroupOrder&&selected&&_groupOrderPicked)Icon(Icons.swap_vert,color:fg,size:20),
      ]));
  }

  Widget _previewGuide() {
    if (_preparingCatalog) return const Center(child: Column(mainAxisSize: MainAxisSize.min, children: [CircularProgressIndicator(), SizedBox(height: 12), Text('Preparando guía…', style: TextStyle(color: Colors.white70))]));
    if (_catalogError != null && !_menuOpen && !_settingsOpen) return Center(child: Text(_catalogError!, style: const TextStyle(color: Colors.white70)));
    final now = DateTime.now(), start = _windowStart;
    final end = start.add(const Duration(hours: 2));
    final rows = _visibleIndices;
    const surface = Color(0xFF242A36), focus = Color(0xFF90CAF9);
    Widget side(double width,bool shown,Widget child) => TweenAnimationBuilder<double>(
      tween:Tween<double>(end:shown?width:0),duration:const Duration(milliseconds:180),curve:Curves.easeOutCubic,
      builder:(_,value,content)=>SizedBox(width:value,child:ClipRect(child:OverflowBox(alignment:Alignment.centerRight,minWidth:width,maxWidth:width,child:content))),child:child);
    final groupIndices=_visibleGroupIndices.where((i)=>i>=2).toList();
    return Row(children:[
      side(236,_menuOpen||_settingsOpen,Row(children:[_iptvMenu(),const SizedBox(width:12)])),
      side(180,_groupFocus&&!_menuOpen&&!_settingsOpen,Row(children:[
        SizedBox(width:170,child:Column(children:[
          _groupTile(1,focus,surface),
          if(_showAllGroups)_groupTile(0,focus,surface),
          Expanded(child:ListView.builder(controller:_groupScroll,itemExtent:38,itemCount:groupIndices.length,itemBuilder:(_,i)=>_groupTile(groupIndices[i],focus,surface))),
        ])),const SizedBox(width:10),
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
            SizedBox(width: channelWidth, child: Text('${_dateLabel(now)} ${_clock(now)}', style: const TextStyle(color: Color(0xFF90CAF9), fontWeight: FontWeight.bold))),
            for (var i = 0; i < 4; i++) SizedBox(width: width / 4, child: Text(_slotLabel(start.add(Duration(minutes: 30 * i))), maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(color: Colors.white70))),
          ])),
          Expanded(child: rows.isEmpty ? const Center(child: Text('No hay canales en este grupo', style: TextStyle(color: Colors.white))) :
            ListView.builder(controller: _previewScroll, itemExtent: 54, cacheExtent: 108, addAutomaticKeepAlives: false, itemCount: rows.length, itemBuilder: (_, row) {
              final i = rows[row], channel = widget.channels[i];
              final focused = !_menuOpen && !_groupFocus && i == _highlightIndex;
              final programmes = _programmes(i);
              final channelFocused = focused && !_inProgrammes;
              return Row(key:ValueKey(channel.favoriteId),children: [
                Container(width: channelWidth, margin: const EdgeInsets.symmetric(vertical: 2), padding: const EdgeInsets.all(6),
                  decoration:_editingChannelOrder&&focused?BoxDecoration(color:const Color(0xFF30465B),border:Border.all(color:focus),borderRadius:BorderRadius.circular(6)):null,
                  child: Row(children: [
                    SizedBox(width: 28, child: Text('${row+1}', style: TextStyle(color: channelFocused ? const Color(0xFF2196F3) : (_tuned && i == _channelIndex ? focus : Colors.white70)))),
                    SizedBox(width: 42, height: 30, child: _logo(channel).isEmpty ? Icon(Icons.tv, color: channelFocused ? const Color(0xFF2196F3) : Colors.white) : Image.network(_logo(channel), cacheWidth: 128, fit: BoxFit.contain, errorBuilder: (_, _, _) => Icon(Icons.tv, color: channelFocused ? const Color(0xFF2196F3) : Colors.white))),
                    const SizedBox(width: 7),
                    Expanded(child:_IptvMarquee(text:_name(channel),active:focused,style:TextStyle(color:channelFocused?const Color(0xFF2196F3):Colors.white,fontSize:13))),
                    if(_editingChannelOrder&&focused&&_channelOrderPicked)Icon(Icons.swap_vert,color:focus,size:20),
                    if(_associatedIds(channel.favoriteId).length>1)const Icon(Icons.link,color:Color(0xFF90CAF9),size:15),
                    if (_tuned && i == _channelIndex) Icon(Icons.play_arrow, color: channelFocused ? const Color(0xFF2196F3) : focus, size: 15),
                    if (widget.isFavorite(channel)) const Icon(Icons.star, color: Colors.amber, size: 14),
                  ])),
                SizedBox(width: width, child: Stack(fit: StackFit.expand, children: [
                  if (programmes.isEmpty) Container(margin: const EdgeInsets.all(2), alignment: Alignment.centerLeft, padding: const EdgeInsets.all(8),
                    decoration: BoxDecoration(color: focused && _inProgrammes ? focus : surface, borderRadius: BorderRadius.circular(6)), child: Text('Sin programación', style: TextStyle(color: focused ? Colors.black : Colors.white70))),
                  for (var j = 0; j < programmes.length; j++)
                    if (x(programmes[j].stop) - x(programmes[j].start) > 3) Positioned(left: x(programmes[j].start), width: x(programmes[j].stop) - x(programmes[j].start), top: 2, bottom: 2,
                      child: Container(margin: const EdgeInsets.symmetric(horizontal: 2), padding: const EdgeInsets.all(4),
                        decoration: BoxDecoration(color: _editingChannelOrder&&focused&&_channelOrderPicked?const Color(0xFF30465B):focused && _inProgrammes && _programmeIndex == j ? focus : (!now.isBefore(programmes[j].start) && now.isBefore(programmes[j].stop) ? const Color(0xFF656565) : surface),
                          border: Border.all(color: const Color(0xFF485467)), borderRadius: BorderRadius.horizontal(left: programmes[j].start.isBefore(start) ? Radius.zero : const Radius.circular(6), right: programmes[j].stop.isAfter(end) ? Radius.zero : const Radius.circular(6))),
                        child: Align(alignment: Alignment.centerLeft, child: EpgColorText((_visionRecorder.marker(channel,programmes[j])=='rec'?'🔴 ':_visionRecorder.marker(channel,programmes[j])=='scheduled'?'◷ ':'')+(_reminders.containsKey(_reminderId(channel,programmes[j]))?'🔔 ':'')+programmes[j].title, maxLines: 2, overflow: TextOverflow.ellipsis,
                          style: TextStyle(color: focused && _inProgrammes && _programmeIndex == j ? Colors.black : Colors.white, fontSize: 12))))),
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
                      if (w <= 3) return const SizedBox.shrink();
                      return Positioned(left: x(left), width: w, top: 2, bottom: 2,
                        child: Container(margin: const EdgeInsets.symmetric(horizontal: 2), padding: const EdgeInsets.all(4),
                          decoration: BoxDecoration(color: focus, borderRadius: BorderRadius.circular(6)),
                          alignment: Alignment.centerLeft, child: const Text('Sin programación', maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(color: Colors.black, fontSize: 12))));
                    }),
                  if (!now.isBefore(start) && now.isBefore(end)) Positioned(left: x(now), top: 0, bottom: 0, child: IgnorePointer(child: Container(width: 2, color: focus.withAlpha(160)))),
                ])),
              ]);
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
    Widget sourceText()=>Text(sourceLabel,maxLines:1,overflow:TextOverflow.ellipsis,textAlign:TextAlign.right,style:const TextStyle(color:Colors.white70,fontSize:12));
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(color: const Color(0xFF10151D).withAlpha((_bannerOpacity*255/100).round()), borderRadius: BorderRadius.circular(14)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
        if (current != null) ...[
          Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            if (_showBannerPoster && poster.startsWith('http')) ...[
              ClipRRect(borderRadius: BorderRadius.circular(7), child: Image.network(poster, width: 96, height: 144, cacheHeight: 288, fit: BoxFit.contain, errorBuilder: (_, _, _) => const SizedBox.shrink())),
              const SizedBox(width: 16),
            ],
            Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
              Row(crossAxisAlignment:CrossAxisAlignment.start,children:[if(index>0)const Padding(padding:EdgeInsets.only(right:6),child:Icon(Icons.chevron_left,color:Color(0xFF90CAF9))),Expanded(child:EpgColorText(current.title, maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(color: Colors.white, fontSize: 19, fontWeight: FontWeight.bold))),if(index>=0&&index+1<entries.length)const Padding(padding:EdgeInsets.only(left:6),child:Icon(Icons.chevron_right,color:Color(0xFF90CAF9))),const SizedBox(width:12),Text(_clock(now),style:const TextStyle(color:Colors.white,fontSize:19,fontWeight:FontWeight.bold))]),
              const SizedBox(height: 5),
              if (live) Text('En emisión · Quedan $remaining min', maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(color: Colors.white70, fontSize: 14)),
              Row(children:[
                Expanded(flex:3,child:current.subtitle.isEmpty?const SizedBox.shrink():EpgColorText(current.subtitle,maxLines:2,overflow:TextOverflow.ellipsis,style:const TextStyle(color:Colors.white70,fontSize:13))),
                const SizedBox(width:12),
                Flexible(flex:2,child:Align(alignment:Alignment.centerRight,child:sourceText())),
              ]),
              if (current.displayDescription.isNotEmpty) ...[
                const SizedBox(height: 8),
                EpgColorText(current.displayDescription, maxLines: 4, overflow: TextOverflow.ellipsis, style: const TextStyle(color: Colors.white, fontSize: 14)),
              ],
              if (next != null) Padding(padding: const EdgeInsets.only(top: 8), child: EpgColorText('A continuación · ${_clock(next.start)} · ${next.title}', maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(color: Colors.white70, fontSize: 13))),
            ])),
          ]),
        ] else ...[
          const SizedBox(height: 6),
          Row(children:[const Expanded(child:Text('Sin programación',style:TextStyle(color:Colors.white70,fontSize:14))),Expanded(child:sourceText()),const SizedBox(width:12),Text(_clock(now),style:const TextStyle(color:Colors.white,fontSize:19,fontWeight:FontWeight.bold))]),
          if (next != null) Padding(padding: const EdgeInsets.only(top: 8), child: EpgColorText('A continuación · ${_clock(next.start)} · ${next.title}', maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(color: Colors.white70))),
        ],
        const SizedBox(height: 12),
        Row(crossAxisAlignment: CrossAxisAlignment.center, children: [
          SizedBox(width: 96, height: 64, child: logo.isEmpty ? const Icon(Icons.tv, color: Colors.white, size: 36) : Image.network(logo, cacheWidth: 240, fit: BoxFit.contain, errorBuilder: (_, _, _) => const Icon(Icons.tv, color: Colors.white, size: 36))),
          const SizedBox(width: 16),
          Expanded(child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [
              SizedBox(width:58,child:Text(current==null?'':_clock(current.start),style:const TextStyle(color:Colors.white70,fontSize:14))),
              Expanded(child:Row(mainAxisAlignment:MainAxisAlignment.center,children:[
                Flexible(child:Text('$number · ${_name(channel)}',maxLines:1,overflow:TextOverflow.ellipsis,style:const TextStyle(color:Colors.white,fontSize:21,fontWeight:FontWeight.bold))),
                if(_bannerIndex==_channelIndex&&_associatedIds(channel.favoriteId).length>1&&_playingSource.favoriteId!=_associatedIds(channel.favoriteId).first)...[const SizedBox(width:8),const Icon(Icons.link,color:Color(0xFF90CAF9),size:21)],
                if (widget.isFavorite(channel)) ...[const SizedBox(width:8),const Icon(Icons.star,color:Colors.amber,size:22)],
                if(_showBannerTechnical&&_bannerIndex==_channelIndex&&_compactTechnical.isNotEmpty)...[const SizedBox(width:12),Text(_compactTechnical,style:const TextStyle(color:Colors.white70,fontSize:13))],
              ])),
              SizedBox(width:58,child:Text(current==null?'':_clock(current.stop),textAlign:TextAlign.right,style:const TextStyle(color:Colors.white70,fontSize:14))),
            ]),
            if (current != null) ...[
              const SizedBox(height: 8),
              ClipRRect(borderRadius: BorderRadius.circular(4), child: LinearProgressIndicator(value: progress, minHeight: 6, color: const Color(0xFF90CAF9), backgroundColor: Colors.white24)),
            ],
          ])),
        ]),
        if (_technicalVisible && _technical.isNotEmpty) Padding(padding: const EdgeInsets.only(top: 6), child: Text(_technical, style: const TextStyle(color: Colors.white70, fontSize: 12))),
      ]),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (widget.settingsOnly) return _standaloneSettings();
    if(_recordingPlayback)return PopScope(canPop:false,child:Scaffold(backgroundColor:Colors.transparent,body:_associationPlayer==null?const ColoredBox(color:Colors.black):Video(player:_associationPlayer!)));
    final verticalVideo = _verticalVideoRect(MediaQuery.sizeOf(context));
    return PopScope(
    canPop: _exiting,
    onPopInvokedWithResult: (didPop, _) { if (!didPop && !_exiting && !_dialogBusy && _backHold == null) _backShort(); },
    child: Scaffold(
      backgroundColor: Colors.transparent,
      body: Focus(focusNode: _playerFocus, autofocus: true, onKeyEvent: (_, event) {
        final key = event.logicalKey;
        _lastInteraction = DateTime.now();
        if (_zooming || _applyingLists) return KeyEventResult.handled;
        if (_dialogBusy) return KeyEventResult.ignored;
        if(_editingGroupOrder)return _groupOrderKey(event);
        if(_editingChannelOrder)return _channelOrderKey(event);
        if (event is KeyUpEvent && (key == LogicalKeyboardKey.goBack || key == LogicalKeyboardKey.escape || key == LogicalKeyboardKey.browserBack) && _backHold == null) return KeyEventResult.handled;
        if (key == LogicalKeyboardKey.goBack || key == LogicalKeyboardKey.escape || key == LogicalKeyboardKey.browserBack) {
          if (event is KeyDownEvent) { _backLong = false; _backHold?.cancel(); _backHold = Timer(const Duration(milliseconds: 450), () { _backLong = true; unawaited(_exitIptv()); }); }
          if (event is KeyUpEvent) { _backHold?.cancel(); _backHold = null; if (!_backLong) _backShort(); }
          return KeyEventResult.handled;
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
        if (_preview && key == LogicalKeyboardKey.arrowLeft) {
          if (event is KeyDownEvent) { _leftLong = false; _leftHold?.cancel(); _leftHold = Timer(const Duration(milliseconds: 400), () { if (mounted) setState(() { _leftLong = true; if (!_groupFocus) { _inProgrammes = true; _stepProgramme(-1); } }); }); }
          if (event is KeyUpEvent) { _leftHold?.cancel(); _leftHold = null; if (!_leftLong) { if (_groupFocus) { setState(() { _menuOpen = true; _menuStatus = ''; }); } else if (!_inProgrammes) { setState(() => _groupFocus = true); _scrollGroup(); } else if (_onCurrentProgramme) { setState(() => _groupFocus = true); _scrollGroup(); } else { setState(() => _stepProgramme(-1)); } } }
          return KeyEventResult.handled;
        }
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
        if (event is! KeyDownEvent) return KeyEventResult.ignored;
        if (_preview) {
          if (key == LogicalKeyboardKey.arrowUp || key == LogicalKeyboardKey.arrowDown) {
            final delta = key == LogicalKeyboardKey.arrowDown ? 1 : -1;
            if (_groupFocus) { _selectGroup(_groupIndex + delta); } else { _moveRow(delta); }
            return KeyEventResult.handled;
          }
          if (key == LogicalKeyboardKey.select || key == LogicalKeyboardKey.enter) { unawaited(_confirmGuide()); return KeyEventResult.handled; }
          if (key == LogicalKeyboardKey.arrowRight) {
            setState(() {
              if (_groupFocus) { if (_visibleIndices.isNotEmpty) { _groupFocus = false; _inProgrammes = true; _programmeIndex = -1; _stepProgramme(0); } }
              else { if (!_inProgrammes) { _inProgrammes=true; _stepProgramme(0); } else { _stepProgramme(1); } }
            });
            return KeyEventResult.handled;
          }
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
        if (key == LogicalKeyboardKey.select || key == LogicalKeyboardKey.enter) {
          if (_showName && !_showChannels) {
            final target = _bannerIndex;
            if (target != _channelIndex) unawaited(_switchChannel(target));
            return KeyEventResult.handled;
          }
          setState(() { _technicalVisible = false; if (_bannerSeconds == 0 && _showName && _bannerProgramme == null) { _showName = false; } else { _showName = true; } _bannerProgramme = null; _bannerChannelId=null; });
          _hideLater();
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
        if (_verticalGuide && !_showGuidePreview) const Positioned.fill(child:ColoredBox(color:Color(0xFF10151D))),
        if (_verticalGuide) Positioned.fill(child:_verticalGuidePanel(verticalVideo)),
        if (_zooming && _zoomRect != null) Positioned.fill(child: IgnorePointer(child: CustomPaint(painter: _ZoomAperture(_zoomRect!)))),
        if (_preview && !_zooming) const Positioned(left: 0, right: 0, top: 0, height: 16, child: ColoredBox(color: Color(0xFF10151D))),
        if (_preview && !_zooming) const Positioned(right: 0, left: 308, top: 16, height: 162, child: ColoredBox(color: Color(0xFF10151D))),
        if (_preview && !_zooming) const Positioned(left: 0, width: 20, top: 16, height: 162, child: ColoredBox(color: Color(0xFF10151D))),
        if (_preview && !_zooming) const Positioned(left: 0, right: 0, top: 178, bottom: 0, child: ColoredBox(color: Color(0xFF10151D))),
        if (_preview && !_showGuidePreview && !_zooming) Positioned(left:20,top:16,width:288,height:162,child:ColoredBox(color:const Color(0xFF10151D),child:_gridPoster())),
        if (_preview && _showGuidePreview && !_tuned) const Positioned(left: 20, width: 288, top: 16, height: 162, child: ColoredBox(color: Color(0xFF242A36), child: Center(child: Text('Selecciona un canal', style: TextStyle(color: Colors.white70))))),
        if (_preview && !_zooming) Positioned(left: 328, right: 20, top: 16, height: 162, child: DefaultTextStyle.merge(style: const TextStyle(color: Colors.white), child: _previewDetails(includePoster:_showGuidePreview))),
        if (_preview && !_zooming) Positioned(left: 20, right: 20, top: 184, bottom: 20, child: _previewGuide()),
        if (_player != null) Positioned(
          key: const ValueKey('vision-iptv-video'),
          top: _verticalGuide ? verticalVideo.top : _zoomRect?.top ?? (_preview ? 16 : 0), right: _zoomRect != null || _smallVideo ? null : 0,
          left: _verticalGuide ? verticalVideo.left : _zoomRect?.left ?? (_preview ? 20 : 0), bottom: _zoomRect != null || _smallVideo ? null : 0,
          width: _verticalGuide ? verticalVideo.width : _zoomRect?.width ?? (_preview ? 288 : null), height: _verticalGuide ? verticalVideo.height : _zoomRect?.height ?? (_preview ? 162 : null),
          child: SizedBox(key: _videoKey, child: Opacity(opacity: !_showGuidePreview && _smallVideo && !_zooming ? 0 : 1, child: Video(player: _player!)))),
        if (_preview && _showGuidePreview && !_zooming) const Positioned(left: 20, top: 16, width: 288, height: 162, child: IgnorePointer(child: CustomPaint(painter: _PreviewCornerMask()))),
        if (_verticalGuide && _showGuidePreview) Positioned.fromRect(rect:verticalVideo,child:const IgnorePointer(child:CustomPaint(painter:_PreviewCornerMask()))),
        if ((_showGuidePreview || !_smallVideo) && _showLoadingIndicator && _tuned && !_ready && !_failed && (_smallVideo || _autoFirstReady!=null)) Positioned(
          top: _verticalGuide ? verticalVideo.top + verticalVideo.height/2-14 : _preview ? 70 : 0, right: _smallVideo ? null : 0,
          left: _verticalGuide ? verticalVideo.left + verticalVideo.width/2-14 : _preview ? 140 : 0, bottom: _smallVideo ? null : 0,
          child: const Center(child: CircularProgressIndicator())),
        if(!_smallVideo&&!_settingsOpen&&_visionRecorder.recordingCount>0)Positioned(top:20,right:24,child:Material(color:const Color(0xCC10151D),borderRadius:BorderRadius.circular(6),child:const Padding(padding:EdgeInsets.symmetric(horizontal:10,vertical:6),child:Text('● REC',style:TextStyle(color:Colors.redAccent,fontWeight:FontWeight.bold))))),
        if(_recNotices.isNotEmpty&&!_settingsOpen)Positioned(top:54,right:24,child:_recordingNotice()),
        if(_sourceNotice.isNotEmpty&&!_settingsOpen)Positioned(top:24,right:24,child:Material(color:const Color(0xDD10151D),borderRadius:BorderRadius.circular(8),child:Padding(padding:const EdgeInsets.all(12),child:Text(_sourceNotice,style:const TextStyle(color:Colors.white))))),
        if (_failed && (_showGuidePreview || !_smallVideo)) Positioned(top: _verticalGuide ? verticalVideo.top + 12 : _preview ? 70 : 0, right: _verticalGuide ? 20 : _preview ? null : 0,
          left: _verticalGuide ? verticalVideo.left : _preview ? 20 : 0, bottom: _smallVideo ? null : 0,
          child: const Center(child: Text('No se pudo reproducir el canal.'))),
        if (!_preview && !_verticalGuide && _showName && !_showChannels) Positioned(left: 24, right: 24, bottom: 24, child: _infoBanner()),
        if ((_preview || _verticalGuide) && _technicalVisible && _showName) Positioned(left: 20, bottom: 20, right: 20, child: ColoredBox(color: Colors.black87, child: Padding(padding: const EdgeInsets.all(12), child: Text(_technical, style: const TextStyle(color: Colors.white))))),
        if (_showChannels) Align(alignment: Alignment.centerLeft, child: SizedBox(
          width: 340,
          child: ColoredBox(color: const Color(0xEB000000),
            child: SafeArea(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              const Padding(padding: EdgeInsets.all(16), child: Text('Canales IPTV', style: TextStyle(color: Colors.white, fontSize: 22))),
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
                    color: focused ? Colors.blue.shade700 : Colors.transparent,
                    padding: const EdgeInsets.symmetric(horizontal: 12),
                    child: Row(children: [
                      SizedBox(width: 32, child: Text('${_channelNumber(index)}', style: const TextStyle(color: Colors.white70))),
                      SizedBox(width: 40, height: 32, child: _logo(channel).isEmpty
                        ? const Icon(Icons.tv, color: Colors.white70)
                        : Image.network(_logo(channel), cacheWidth: 128, fit: BoxFit.contain, errorBuilder: (_, _, _) => const Icon(Icons.tv, color: Colors.white70))),
                      const SizedBox(width: 10),
                      Expanded(child: Text(_name(channel), maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(color: Colors.white))),
                      if (current) const Icon(Icons.play_arrow, color: Colors.white),
                    ]),
                  );
                },
              )),
              const Padding(padding: EdgeInsets.all(12), child: Text('OK: sintonizar · Atrás: cerrar', style: TextStyle(color: Colors.white70))),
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
    canvas.drawPath(Path.combine(PathOperation.difference, outside, inside), Paint()..color = const Color(0xFF10151D));
  }
  @override
  bool shouldRepaint(covariant _PreviewCornerMask oldDelegate) => false;
}

class _ZoomAperture extends CustomPainter {
  const _ZoomAperture(this.rect);
  final Rect rect;
  @override
  void paint(Canvas canvas, Size size) {
    final outside = Path()..addRect(Offset.zero & size);
    final inside = Path()..addRect(rect);
    canvas.drawPath(Path.combine(PathOperation.difference, outside, inside), Paint()..color = const Color(0xFF10151D));
  }
  @override
  bool shouldRepaint(covariant _ZoomAperture oldDelegate) => oldDelegate.rect != rect;
}

class _EpgChannelPicker extends StatefulWidget {
  const _EpgChannelPicker({required this.title, required this.ids, required this.names, required this.selectedId});
  final String title, selectedId;
  final List<String> ids;
  final Map<String, String> names;
  @override
  State<_EpgChannelPicker> createState() => _EpgChannelPickerState();
}
class _EpgChannelPickerState extends State<_EpgChannelPicker> {
  final _search = FocusNode();
  final _results = FocusNode();
  final _scroll = ScrollController();
  int _index = 0;
  late final Map<String, String> _searchKeys = {for (final id in widget.ids) id: '${widget.names[id]} $id'.toLowerCase()};
  late List<String> _filtered = widget.ids;
  late final TextEditingController _queryController;
  @override
  void initState() {
    super.initState();
    final initial = widget.title.trim().split(RegExp(r'\s+')).take(3).join(' ');
    _queryController = TextEditingController(text: initial);
    _filtered = _matches(initial);
  }
  List<String> _matches(String query) {
    final terms = query.toLowerCase().trim().split(RegExp(r'\s+')).where((t) => t.isNotEmpty).toList();
    return terms.isEmpty ? widget.ids : widget.ids.where((id) => terms.every((term) => _searchKeys[id]!.contains(term))).toList();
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
  @override
  void dispose() { _queryController.dispose(); _search.dispose(); _results.dispose(); _scroll.dispose(); super.dispose(); }
  @override
  Widget build(BuildContext context) {
    final rows = _filtered;
    return AlertDialog(
      backgroundColor: const Color(0xFF1B202A), shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)), title: Text('Asignar EPG · ${widget.title}', style: const TextStyle(color: Colors.white, fontSize: 18, fontWeight: FontWeight.bold)),
      content: SizedBox(width: 500, height: (MediaQuery.sizeOf(context).height - 150).clamp(180.0, 420.0).toDouble(), child: Column(children: [
        Focus(onKeyEvent: (_, e) {
          if (e is KeyDownEvent && e.logicalKey == LogicalKeyboardKey.arrowDown) { _results.requestFocus(); return KeyEventResult.handled; }
          return KeyEventResult.ignored;
        }, child: TextField(controller: _queryController, focusNode: _search, style: const TextStyle(color: Colors.white, fontSize: 14),
          decoration: InputDecoration(prefixIcon: const Icon(Icons.search, color: Color(0xFF90CAF9)), hintText: 'Buscar canal EPG',
            filled: true, fillColor: const Color(0xFF242A36), isDense: true,
            enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(7), borderSide: BorderSide.none),
            focusedBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(7), borderSide: const BorderSide(color: Color(0xFF90CAF9))),
            suffixIcon: IconButton(onPressed: () { _queryController.clear(); _filter(''); }, icon: const Icon(Icons.clear, size: 18))),

          onSubmitted: (_) => _results.requestFocus(),
          onChanged: _filter)),
        Expanded(child: Focus(focusNode: _results, autofocus: true, onFocusChange: (_) => setState(() {}), onKeyEvent: (_, e) {
          final k = e.logicalKey;
          if (e is KeyDownEvent || e is KeyRepeatEvent) {
            if (k == LogicalKeyboardKey.arrowUp) { if (_index == 0) { _search.requestFocus(); } else { _move(-1); } return KeyEventResult.handled; }
            if (k == LogicalKeyboardKey.arrowDown) { _move(1); return KeyEventResult.handled; }
          }
          if (k == LogicalKeyboardKey.select || k == LogicalKeyboardKey.enter) {
            if (e is KeyUpEvent && rows.isNotEmpty) Navigator.pop(context, rows[_index]);
            return KeyEventResult.handled;
          }
          return KeyEventResult.ignored;
        }, child: ExcludeFocus(child: rows.isEmpty ? const Center(child: Text('No hay canales EPG disponibles')) : ListView.builder(
          controller: _scroll, itemExtent: 44, itemCount: rows.length, itemBuilder: (_, i) {
            final id = rows[i];
            final focused = _results.hasFocus && i == _index;
            final color = focused ? Colors.black : Colors.white;
            return GestureDetector(onTap: () => Navigator.pop(context, id), child: Container(
              margin: const EdgeInsets.only(bottom: 2), padding: const EdgeInsets.symmetric(horizontal: 9),
              decoration: BoxDecoration(color: focused ? const Color(0xFF90CAF9) : Colors.transparent, borderRadius: BorderRadius.circular(7)),
              child: Row(children: [
                Expanded(child: Column(mainAxisAlignment: MainAxisAlignment.center, crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(widget.names[id] ?? id, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(color: color, fontSize: 13)),
                  Text(id, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(color: focused ? Colors.black87 : Colors.white70, fontSize: 11)),
                ])),
                if (id == widget.selectedId) Icon(Icons.check, color: color, size: 17),
              ])));
          })))),
      ])),
      actions: [TextButton(style: _iptvDialogButtonStyle, onPressed: () => Navigator.pop(context), child: const Text('Cancelar')),
        TextButton(style: _iptvDialogButtonStyle, onPressed: () => Navigator.pop(context, ''), child: const Text('Restablecer automática'))],
    );
  }
}


List<String> _mergeIptvOrder(Iterable<String> preferred,Iterable<String> available){
  final all=available.toSet();
  return <String>{...preferred.where(all.contains),...all}.toList();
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
    final color=focused?Colors.black:Colors.white;
    final logo=widget.logos?[id]??'';
    return GestureDetector(onTap:(){setState((){_actions=false;_index=i;});_activate();},child:Container(
      margin:const EdgeInsets.only(bottom:4),padding:const EdgeInsets.symmetric(horizontal:10),
      decoration:BoxDecoration(color:focused?const Color(0xFF90CAF9):const Color(0xFF242A36),borderRadius:BorderRadius.circular(8)),
      child:Row(children:[
        if(_checks)Icon(_selected.contains(id)?Icons.check_box:Icons.check_box_outline_blank,color:color)else SizedBox(width:30,child:Text('${i+1}',style:TextStyle(color:color))),
        if(logo.isNotEmpty)...[const SizedBox(width:8),SizedBox(width:44,height:30,child:Image.network(logo,fit:BoxFit.contain,cacheWidth:128,errorBuilder:(_,__,___)=>const SizedBox.shrink()))],
        const SizedBox(width:8),Expanded(child:Text(widget.names[id],maxLines:1,overflow:TextOverflow.ellipsis,style:TextStyle(color:color,fontSize:14))),
        if(widget.linked?.contains(id)==true)Icon(Icons.link,color:focused?Colors.black:const Color(0xFF90CAF9),size:18),
        if(!_checks)Icon(focused&&_moving?Icons.swap_vert:Icons.drag_handle,color:color,size:18),
      ])));
  }
  @override Widget build(BuildContext context)=>Dialog(backgroundColor:const Color(0xFF1B202A),insetPadding:const EdgeInsets.all(16),shape:RoundedRectangleBorder(borderRadius:BorderRadius.circular(14)),child:SizedBox(width:680,height:(MediaQuery.sizeOf(context).height-40).clamp(240.0,500.0).toDouble(),child:Padding(padding:const EdgeInsets.all(16),child:Focus(autofocus:true,onKeyEvent:_key,child:Column(crossAxisAlignment:CrossAxisAlignment.stretch,children:[
    Text(widget.title,maxLines:1,overflow:TextOverflow.ellipsis,style:const TextStyle(fontSize:20,fontWeight:FontWeight.bold)),
    Text(_checks?'${_selected.length} de ${_order.length} favoritos':_moving?'Moviendo · OK para soltar':'${_order.length} elementos · OK para seleccionar',style:const TextStyle(color:Colors.white70,fontSize:12)),
    const SizedBox(height:10),
    Expanded(child:ListView.builder(controller:_scroll,itemExtent:48,itemCount:_order.length,itemBuilder:(_,i)=>_row(i))),
    const SizedBox(height:8),
    Row(children:[for(var i=0;i<_buttons.length;i++)Expanded(child:GestureDetector(onTap:(){setState((){_actions=true;_action=i;});_activate();},child:Container(margin:const EdgeInsets.symmetric(horizontal:3),padding:const EdgeInsets.symmetric(vertical:10,horizontal:4),decoration:BoxDecoration(color:_actions&&_action==i?const Color(0xFF90CAF9):const Color(0xFF303B4D),borderRadius:BorderRadius.circular(8)),child:Text(_buttons[i],textAlign:TextAlign.center,maxLines:2,style:TextStyle(color:_actions&&_action==i?Colors.black:Colors.white,fontSize:12,fontWeight:FontWeight.w600)))))]),
    const SizedBox(height:6),Text(_checks?'↑ ↓ Navegar · OK Marcar · ← → Acciones':'↑ ↓ Navegar / mover · OK Seleccionar / soltar · ← → Acciones',textAlign:TextAlign.center,style:const TextStyle(color:Colors.white70,fontSize:11)),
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
  Widget _bar(String text,int zone)=>GestureDetector(onTap:(){setState(()=>_zone=zone);unawaited(_activate());},child:Container(padding:const EdgeInsets.all(10),decoration:BoxDecoration(color:_zone==zone?const Color(0xFF90CAF9):const Color(0xFF242A36),borderRadius:BorderRadius.circular(8)),child:Text(text,style:TextStyle(color:_zone==zone?Colors.black:Colors.white))));
  @override Widget build(BuildContext context)=>Dialog(backgroundColor:const Color(0xFF1B202A),child:SizedBox(width:700,height:(MediaQuery.sizeOf(context).height-50).clamp(240.0,500.0).toDouble(),child:Padding(padding:const EdgeInsets.all(16),child:Focus(focusNode:_focus,autofocus:true,onKeyEvent:_key,child:Column(crossAxisAlignment:CrossAxisAlignment.stretch,children:[
    const Text('Buscar en TV en vivo',style:TextStyle(fontSize:20,fontWeight:FontWeight.bold)),const SizedBox(height:8),
    _bar(_programmes?'Buscar programas  ·  ← → Cambiar':'Buscar canales  ·  ← → Cambiar',0),const SizedBox(height:6),
    _bar(_query.text.isEmpty?'Introducir búsqueda':_query.text,1),
    const SizedBox(height:8),
    Expanded(child:_busy?const Center(child:CircularProgressIndicator()):_hits.isEmpty?const Center(child:Text('Sin resultados')):ListView.builder(controller:_scroll,itemExtent:_resultExtent,itemCount:_hits.length,itemBuilder:(_,i){
      final hit=_hits[i],c=hit.channel,p=hit.programme,active=_zone==2&&_index==i;final color=active?Colors.black:Colors.white;final logo=widget.logo(c);
      return GestureDetector(onTap:(){setState((){_zone=2;_index=i;});unawaited(_activate());},onLongPress:(){setState((){_zone=2;_index=i;});unawaited(_context());},child:Container(margin:const EdgeInsets.only(bottom:4),padding:const EdgeInsets.all(6),decoration:BoxDecoration(color:active?const Color(0xFF90CAF9):const Color(0xFF242A36),borderRadius:BorderRadius.circular(8)),child:Row(children:[
        SizedBox(width:48,height:36,child:logo.isEmpty?Icon(Icons.tv,color:color):Image.network(logo,fit:BoxFit.contain,cacheWidth:128,errorBuilder:(_,__,___)=>Icon(Icons.tv,color:color))),
        const SizedBox(width:8),Expanded(child:Column(mainAxisAlignment:MainAxisAlignment.center,crossAxisAlignment:CrossAxisAlignment.start,children:[Text(p==null?widget.name(c):epgPlainText(p.title),maxLines:1,overflow:TextOverflow.ellipsis,style:TextStyle(color:color,fontWeight:FontWeight.bold)),if(p!=null)Text('${widget.name(c)} · ${p.start.toLocal().day}/${p.start.toLocal().month} ${p.start.toLocal().hour.toString().padLeft(2,'0')}:${p.start.toLocal().minute.toString().padLeft(2,'0')}',maxLines:1,overflow:TextOverflow.ellipsis,style:TextStyle(color:color,fontSize:12)),Text('${c.sourceName} / ${c.group}',maxLines:1,overflow:TextOverflow.ellipsis,style:TextStyle(color:active?Colors.black87:const Color(0xFF90CAF9),fontSize:12))])),
        if(widget.associated(c))Icon(Icons.link,color:active?Colors.black:const Color(0xFF90CAF9)),
      ])));
    })),
    const Text('OK Abrir · OK prolongado / MENÚ Opciones · ATRÁS Volver',textAlign:TextAlign.center,style:TextStyle(fontSize:11,color:Colors.white70)),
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
    backgroundColor: const Color(0xFF1B202A),
    child: SizedBox(width: 650, height: (MediaQuery.sizeOf(context).height - 70).clamp(200.0, 460.0).toDouble(),
      child: Padding(padding: const EdgeInsets.all(16), child: Focus(focusNode: _focus, autofocus: true, onKeyEvent: _key,
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          const Text('Añadir a grupo de fuentes alternativas', style: TextStyle(fontSize:20,fontWeight:FontWeight.bold)),
          const SizedBox(height:6),
          Text('Canal: ${widget.channelName}', maxLines:1, overflow:TextOverflow.ellipsis, style:const TextStyle(color:Colors.white70)),
          const SizedBox(height:12),
          Expanded(child: ListView.builder(controller:_scroll,itemExtent:_extent,itemCount:widget.entries.length,itemBuilder:(_,i) {
            final entry=widget.entries[i], active=i==_index;
            final color=active?Colors.black:Colors.white;
            return GestureDetector(onTap:(){setState(()=>_index=i);_choose();},child:Container(
              margin:const EdgeInsets.only(bottom:4),padding:const EdgeInsets.all(8),
              decoration:BoxDecoration(color:active?const Color(0xFF90CAF9):const Color(0xFF242A36),borderRadius:BorderRadius.circular(8)),
              child:Row(children:[
                SizedBox(width:48,height:38,child:entry.logo.isEmpty?Icon(Icons.tv,color:color):Image.network(entry.logo,fit:BoxFit.contain,cacheWidth:128,errorBuilder:(_,__,___)=>Icon(Icons.tv,color:color))),
                const SizedBox(width:10),
                Expanded(child:Column(mainAxisAlignment:MainAxisAlignment.center,crossAxisAlignment:CrossAxisAlignment.start,children:[
                  Text(entry.name,maxLines:1,overflow:TextOverflow.ellipsis,style:TextStyle(color:color,fontWeight:FontWeight.bold)),
                  Text(entry.origin,maxLines:1,overflow:TextOverflow.ellipsis,style:TextStyle(color:active?Colors.black87:const Color(0xFF90CAF9),fontSize:12)),
                ])),
                Text('${entry.count} fuentes',style:TextStyle(color:color,fontSize:12)),
              ])));
          })),
          const SizedBox(height:8),
          const Text('OK Añadir · ATRÁS Cancelar',textAlign:TextAlign.center,style:TextStyle(fontSize:12,color:Colors.white70)),
        ])))));
}

class _SourceAssociationDialog extends StatefulWidget {
  const _SourceAssociationDialog({required this.channelName,required this.channelLogo,required this.channelId,required this.ids,required this.initialQuery,required this.enabled,required this.notice,required this.prefer,required this.seconds,required this.search,required this.name,required this.origin,required this.members,required this.onSave,required this.preview,required this.onTest,required this.blockRelease});
  final String channelName,channelLogo,channelId,initialQuery;
  final List<String> ids;
  final bool enabled,notice,prefer;
  final int seconds;
  final List<String> Function(String) search,members;
  final String Function(String) name,origin;
  final void Function(bool,int,bool,bool) onSave;
  final Widget Function(double) preview;
  final void Function(String) onTest;
  final void Function(PhysicalKeyboardKey) blockRelease;
  @override State<_SourceAssociationDialog> createState()=>_SourceAssociationDialogState();
}
class _SourceAssociationDialogState extends State<_SourceAssociationDialog> {
  late final _query=TextEditingController(text:widget.initialQuery);
  late List<String> _results=widget.search(widget.initialQuery);
  late bool _auto=widget.enabled,_notice=widget.notice,_prefer=widget.prefer;
  late int _seconds=widget.seconds;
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
  void _save(){widget.onSave(_auto,_seconds,_prefer,_notice);Navigator.pop(context,true);}
  void _settingAction(int i){
    if(i==4){_save();return;}
    if(i==5){Navigator.pop(context,false);return;}
    setState((){
      if(i==0)_auto=!_auto;
      if(i==1){const values=[3,5,10,15];_seconds=values[(values.indexOf(_seconds)+1)%values.length];}
      if(i==2)_prefer=!_prefer;
      if(i==3)_notice=!_notice;
    });
  }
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
        if(!_reorder&&delta>0&&_source==_ids.length-1){setState(()=>_setting=4);_settingsFocus.requestFocus();WidgetsBinding.instance.addPostFrameCallback((_){if(mounted)_scroll(_settingsPanelScroll,_setting,38);});}
        else{_moveSource(delta);}
      }
      if(zone==3){setState(()=>_setting=(_setting+delta).clamp(0,5).toInt());_scroll(_settingsPanelScroll,_setting,38);}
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
      decoration:BoxDecoration(color:focused?const Color(0xFF90CAF9):const Color(0xFF242A36),borderRadius:BorderRadius.circular(8)),
      child:DefaultTextStyle.merge(style:TextStyle(color:focused?Colors.black:Colors.white,fontSize:13),child:IconTheme.merge(data:IconThemeData(color:focused?Colors.black:Colors.white70,size:18),child:child))));
  Widget _channelText(String id)=>Expanded(child:Column(mainAxisAlignment:MainAxisAlignment.center,crossAxisAlignment:CrossAxisAlignment.start,children:[
    Text(widget.name(id),maxLines:1,overflow:TextOverflow.ellipsis,style:const TextStyle(fontWeight:FontWeight.w600)),
    Text(widget.origin(id),maxLines:1,overflow:TextOverflow.ellipsis,style:const TextStyle(fontSize:11)),
  ]));
  Widget _panel(String title,Widget child)=>Expanded(child:Container(padding:const EdgeInsets.all(10),decoration:BoxDecoration(color:const Color(0xFF171C25),borderRadius:BorderRadius.circular(12)),child:Column(crossAxisAlignment:CrossAxisAlignment.stretch,children:[
    Text(title,style:const TextStyle(color:Color(0xFF90CAF9),fontSize:14,fontWeight:FontWeight.bold)),const SizedBox(height:8),Expanded(child:child),
  ])));
  @override Widget build(BuildContext context){
    final screen=MediaQuery.sizeOf(context);
    final settings=['Conmutación automática','Tiempo de espera','Última fuente válida','Aviso de cambio','Guardar asociación','Cancelar'];
    final values=[_auto?'Sí':'No','${_seconds}s',_prefer?'Sí':'No',_notice?'Sí':'No','',''];
    return Dialog(backgroundColor:const Color(0xFF1B202A),insetPadding:const EdgeInsets.all(14),shape:RoundedRectangleBorder(borderRadius:BorderRadius.circular(14)),
      child:SizedBox(width:screen.width-28,height:screen.height-28,child:Padding(padding:const EdgeInsets.all(12),child:Column(crossAxisAlignment:CrossAxisAlignment.stretch,children:[
        Row(children:[
          SizedBox(width:72,height:44,child:widget.channelLogo.isEmpty?const Icon(Icons.tv,size:32):Image.network(widget.channelLogo,fit:BoxFit.contain,cacheWidth:192,errorBuilder:(_,__,___)=>const Icon(Icons.tv,size:32))),
          const SizedBox(width:12),Expanded(child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
            Text(widget.channelName,maxLines:1,overflow:TextOverflow.ellipsis,style:const TextStyle(fontSize:21,fontWeight:FontWeight.bold)),
            Text('Fuentes alternativas · ${_ids.length-1} asociadas',style:const TextStyle(color:Colors.white70,fontSize:12)),
          ])),
        ]),const SizedBox(height:10),
        Expanded(child:Row(crossAxisAlignment:CrossAxisAlignment.stretch,children:[
          _panel('Buscar canales',Column(crossAxisAlignment:CrossAxisAlignment.stretch,children:[
            _editing?TextField(controller:_query,autofocus:true,textInputAction:TextInputAction.search,onChanged:(q)=>setState((){_results=widget.search(q);_result=0;}),onSubmitted:(_){setState(()=>_editing=false);WidgetsBinding.instance.addPostFrameCallback((_) {if(mounted)(_results.isEmpty?_searchFocus:_resultsFocus).requestFocus();});},decoration:const InputDecoration(isDense:true,prefixIcon:Icon(Icons.search),hintText:'Buscar',border:OutlineInputBorder())):
            _zone(_searchFocus,0,_tile(focused:_searchFocus.hasFocus,height:38,action:()=>setState(()=>_editing=true),child:Row(children:[const Icon(Icons.search),const SizedBox(width:7),Expanded(child:Text(_query.text.isEmpty?'Buscar canal':_query.text,maxLines:1,overflow:TextOverflow.ellipsis))]))),
            const SizedBox(height:4),
            Expanded(child:_zone(_resultsFocus,1,_results.isEmpty?const Center(child:Text('Sin resultados')):ListView.builder(controller:_resultScroll,itemExtent:54,itemCount:_results.length,itemBuilder:(_,i){
              final id=_results[i];return _tile(height:48,focused:_resultsFocus.hasFocus&&_result==i,action:(){_resultsFocus.requestFocus();setState(()=>_result=i);_selectResult(i);},child:Row(children:[Icon(_ids.contains(id)?Icons.check_box:Icons.check_box_outline_blank),const SizedBox(width:7),_channelText(id)]));
            }))),
          ])),
          const SizedBox(width:10),
          _panel('Prioridad de fuentes',Column(crossAxisAlignment:CrossAxisAlignment.stretch,children:[
            const Text('1 = principal · EPG compartida',style:TextStyle(fontSize:11,color:Colors.white70)),
            Expanded(child:_zone(_sourcesFocus,2,ListView.builder(controller:_sourceScroll,itemExtent:54,itemCount:_ids.length,itemBuilder:(_,i){
              final id=_ids[i];return _tile(height:48,focused:_sourcesFocus.hasFocus&&_source==i,action:(){_sourcesFocus.requestFocus();setState(()=>_source=i);},child:Row(children:[Text('${i+1}',style:const TextStyle(fontWeight:FontWeight.bold)),const SizedBox(width:8),_channelText(id),if(id!=widget.channelId)GestureDetector(onTap:(){setState((){_ids.remove(id);_source=_source.clamp(0,_ids.length-1).toInt();_reorder=false;});},child:const Icon(Icons.delete_outline)),if(_sourcesFocus.hasFocus&&_source==i)Icon(_reorder?Icons.swap_vert:Icons.unfold_more)]));
            }),autofocus:true)),
            Row(children:[
              Expanded(child:Text(_reorder?'↑ ↓ Cambiar orden · OK Terminar':'OK Reordenar · MENÚ Quitar',style:const TextStyle(fontSize:11,color:Colors.white70))),
              GestureDetector(onTap:(){setState(()=>_reorder=true);_moveSource(-1);setState(()=>_reorder=false);},child:const Icon(Icons.arrow_upward,size:20)),
              const SizedBox(width:10),
              GestureDetector(onTap:(){setState(()=>_reorder=true);_moveSource(1);setState(()=>_reorder=false);},child:const Icon(Icons.arrow_downward,size:20)),
            ]),
          ])),
          const SizedBox(width:10),
          _panel('Vista previa y configuración',LayoutBuilder(builder:(context,box){
            final rowHeight=((box.maxHeight-62)/6).clamp(24.0,38.0).toDouble();
            final videoHeight=(box.maxHeight-6*rowHeight-22).clamp(0.0,box.maxWidth*9/16).toDouble();
            return Column(crossAxisAlignment:CrossAxisAlignment.stretch,children:[
              widget.preview(videoHeight),const SizedBox(height:4),
              Expanded(child:_zone(_settingsFocus,3,ListView(controller:_settingsPanelScroll,itemExtent:rowHeight,padding:EdgeInsets.zero,physics:const ClampingScrollPhysics(),children:[
                for(int i=0;i<6;i++)_tile(height:rowHeight-6,focused:_settingsFocus.hasFocus&&_setting==i,action:(){_settingsFocus.requestFocus();setState(()=>_setting=i);_settingAction(i);},child:Row(children:[
                  Expanded(child:Text(settings[i],maxLines:1,overflow:TextOverflow.ellipsis,style:TextStyle(fontWeight:i==4?FontWeight.bold:FontWeight.normal))),
                  if(i<4)Text(values[i],style:const TextStyle(fontWeight:FontWeight.bold)),if(i==4)const Icon(Icons.check),if(i==5)const Icon(Icons.close),
                ])),
              ]))),
            ]);
          })),
        ])),const SizedBox(height:8),
        const Text('← → Cambiar panel    ↑ ↓ Navegar    OK Seleccionar    OK largo Probar    MENÚ Quitar    ATRÁS Cancelar',textAlign:TextAlign.center,style:TextStyle(fontSize:11,color:Colors.white70)),
      ]))));
  }
}

final _iptvDialogButtonStyle = ButtonStyle(
  backgroundColor: WidgetStateProperty.resolveWith((states) => states.contains(WidgetState.focused) ? const Color(0xFF90CAF9) : Colors.transparent),
  foregroundColor: WidgetStateProperty.resolveWith((states) => states.contains(WidgetState.focused) ? Colors.black : Colors.white),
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
  Widget _actionButton(int id,bool marked)=>GestureDetector(onTap:()=>unawaited(_runAction(id)),child:Container(width:34,height:30,decoration:BoxDecoration(color:_action==id?const Color(0xFF90CAF9):const Color(0xFF303948),borderRadius:BorderRadius.circular(6)),child:Icon(id==0?Icons.fiber_manual_record:marked?Icons.notifications_active:Icons.notifications_none,size:20,color:id==0?(marked?Colors.red:Colors.redAccent):_action==id?Colors.black:marked?const Color(0xFF90CAF9):Colors.white)));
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
    const blue=Color(0xFF90CAF9);
    return Dialog(backgroundColor:const Color(0xFF1B202A),insetPadding:const EdgeInsets.symmetric(horizontal:28,vertical:24),shape:RoundedRectangleBorder(borderRadius:BorderRadius.circular(14)),child:Focus(focusNode:_focus,autofocus:true,onKeyEvent:(_,event){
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
      Row(children:[const Expanded(child:Text('Información del programa',style:TextStyle(color:Colors.white70,fontSize:14))),Text(_time(now),style:const TextStyle(color:blue,fontSize:15))]),
      const SizedBox(height:7),
      const Divider(color:Colors.white24),
      Expanded(child:Row(crossAxisAlignment:CrossAxisAlignment.start,children:[
        SizedBox(width:30,child:Center(child:Icon(Icons.chevron_left,size:30,color:_index>0?blue:Colors.white24))),
        Flexible(flex:3,child:LayoutBuilder(builder:(_,constraints){
          final h=constraints.maxHeight;
          final posterHeight=(h*(_actions.isEmpty ? 0.575 : 0.50)).clamp(0.0,212.75).toDouble();
          return Column(mainAxisAlignment:MainAxisAlignment.center,children:[
            if(p.poster.startsWith('http'))...[
              SizedBox(height:posterHeight,width:posterHeight*2/3,child:ClipRRect(borderRadius:BorderRadius.circular(10),child:Image.network(p.poster,key:ValueKey(p.poster),fit:BoxFit.cover,cacheHeight:480,errorBuilder:(_,__,___)=>const Icon(Icons.image_not_supported_outlined,color:Colors.white38,size:42)))),
              SizedBox(height:h*.025),
            ],
            SizedBox(height:(h*.15).clamp(0.0,62.0).toDouble(),width:112,child:widget.channelLogo.isNotEmpty?Image.network(widget.channelLogo,fit:BoxFit.contain,cacheWidth:256,errorBuilder:(_,__,___)=>const Icon(Icons.tv,color:Colors.white54)):const Icon(Icons.tv,color:Colors.white54)),
            if(_actions.isNotEmpty)...[SizedBox(height:h*.045),Row(mainAxisAlignment:MainAxisAlignment.center,children:[for(final id in _actions)...[if(id!=_actions.first)const SizedBox(width:8),_actionButton(id,id==0?widget.isRecorded(p):widget.isReminded(p))]])],
            const SizedBox(height:8),
          ]);
        })),const SizedBox(width:18),
        Expanded(flex:8,child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
          EpgColorText(p.title,maxLines:2,overflow:TextOverflow.ellipsis,style:const TextStyle(color:Colors.white,fontSize:25,fontWeight:FontWeight.bold)),
          const SizedBox(height:5),Text('${_date(p.start)}',style:const TextStyle(color:blue,fontSize:14)),
          const SizedBox(height:5),Text('${_time(p.start)} – ${_time(p.stop)} · $minutes min',style:const TextStyle(color:Colors.white70,fontSize:14)),
          if(live)...[const SizedBox(height:6),Row(children:[const Text('En emisión',style:TextStyle(color:blue)),const Spacer(),Text('${p.stop.difference(now).inMinutes} min restantes',style:const TextStyle(color:Colors.white70,fontSize:12))]),const SizedBox(height:4),LinearProgressIndicator(value:(now.difference(p.start).inSeconds/p.stop.difference(p.start).inSeconds.clamp(1,99999999)).clamp(0.0,1.0).toDouble(),color:blue,backgroundColor:Colors.white24,minHeight:3)],
          if (p.subtitle.isNotEmpty) Padding(padding: const EdgeInsets.only(top: 6), child: EpgColorText(p.subtitle, maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(color: Colors.white70, fontSize: 14))),
          const SizedBox(height:18),
          Expanded(child:Scrollbar(controller:_scroll,thumbVisibility:true,child:SingleChildScrollView(controller:_scroll,padding:const EdgeInsets.only(right:12),child:EpgColorText(p.displayDescription.isEmpty?'Sin información adicional.':p.displayDescription,style:const TextStyle(color:Colors.white,fontSize:15,height:1.35))))),
        ])),
        SizedBox(width:30,child:Center(child:Icon(Icons.chevron_right,size:30,color:_index<widget.entries.length-1?blue:Colors.white24))),
      ])),
      const Divider(color:Colors.white24),
      const SizedBox(height:7),
      Row(children:[
        Expanded(child:EpgColorText(_index>0?widget.entries[_index-1].title:'',maxLines:1,overflow:TextOverflow.ellipsis,style:const TextStyle(color:Colors.white70,fontSize:12))),
        Text('${_index+1} / ${widget.entries.length}',style:const TextStyle(color:blue,fontWeight:FontWeight.bold)),
        Expanded(child:EpgColorText(_index+1<widget.entries.length?widget.entries[_index+1].title:'',textAlign:TextAlign.right,maxLines:1,overflow:TextOverflow.ellipsis,style:const TextStyle(color:Colors.white70,fontSize:12))),
      ]),
      const SizedBox(height:11),const Center(child:Text('← Anterior   ·   Siguiente →   ·   Atrás: volver a la guía',style:TextStyle(color:Colors.white54,fontSize:11))),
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
    backgroundColor: const Color(0xFF1B202A), title: const Text('Mover canal'),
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
        const Text('Arriba / Abajo: mover · OK: guardar · Atrás: cancelar'),
        Expanded(child: ListView.builder(controller: _scroll, itemExtent: 38, itemCount: _names.length, itemBuilder: (_, i) =>
          Container(margin: const EdgeInsets.only(bottom: 2), padding: const EdgeInsets.symmetric(horizontal: 9),
            decoration: BoxDecoration(color: i == _position ? const Color(0xFF90CAF9) : Colors.transparent, borderRadius: BorderRadius.circular(7)),
            alignment: Alignment.centerLeft,
            child: Text('${i+1} · ${_names[i]}', maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(color: i == _position ? Colors.black : Colors.white))))),
      ]))));
}
class _VisionRecordingPlayback extends StatefulWidget {
  const _VisionRecordingPlayback({required this.player,required this.title,required this.status,required this.poster,required this.logo,required this.description,required this.channel,required this.date,required this.subtitle,required this.source,required this.seconds,required this.opacity,required this.showPoster,required this.showTechnical});
  final String poster,logo,description,channel,date,subtitle,source,title;
  final int seconds,opacity;
  final bool showPoster,showTechnical;
  final Player player;
  final ValueNotifier<String> status;
  @override State<_VisionRecordingPlayback> createState()=>_VisionRecordingPlaybackState();
}
class _VisionRecordingPlaybackState extends State<_VisionRecordingPlayback> {
  final _focus=FocusNode();
  Timer? _timer,_hide;
  StreamSubscription<bool>? _completed;
  bool _controls=true,_backDown=false,_returning=false,_selectDown=false,_openingControls=false,_statsReading=false;
  int _selected=1,_statsAttempts=0;
  String _technical='';
  void _show(){
    if(!mounted||_returning)return;
    setState(()=>_controls=true);
    _hide?.cancel();
    if(widget.seconds>0&&widget.player.state.playing)_hide=Timer(Duration(seconds:widget.seconds),(){if(mounted&&widget.player.state.playing)setState(()=>_controls=false);});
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
    if(widget.player.state.completed)_exit();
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
    _completed=widget.player.streams.completed.listen((done){if(done)_exit();});
    WidgetsBinding.instance.addPostFrameCallback((_) {if(mounted){_focus.requestFocus();_show();_checkEnd();}});
    _timer=Timer.periodic(const Duration(milliseconds:500),(_){
      if(!mounted||_returning)return;
      _checkEnd();
      if(!_returning){if(_controls)setState((){});unawaited(_readTechnical());}
    });
  }
  @override void dispose(){_completed?.cancel();_timer?.cancel();_hide?.cancel();_focus.dispose();super.dispose();}
  String clock(Duration d)=>d.toString().split('.').first;
  Future<void> _seek(int seconds)async{
    final p=widget.player;
    final duration=p.state.duration.inMilliseconds;
    if(duration<=0)return;
    final ms=(p.state.position.inMilliseconds+seconds*1000).clamp(0,duration).toInt();
    await p.seek(Duration(milliseconds:ms));
  }
  Future<void> _action(int index) async {
    if(_returning)return;
    final p=widget.player;
    try{
      if(index==0)await _seek(-30);
      else if(index==1)await p.playOrPause();
      else if(index==2){_exit();return;}
      else if(index==3)await _seek(30);
      if(mounted)_show();
    }catch(_){}
  }
  Widget _control(int i,IconData icon,String label){
    final focused=_selected==i;
    return GestureDetector(onTap:(){setState(()=>_selected=i);unawaited(_action(i));},child:Container(
      width:110,height:52,margin:const EdgeInsets.symmetric(horizontal:5),
      decoration:BoxDecoration(color:focused?const Color(0xFF90CAF9):const Color(0xFF242A36),borderRadius:BorderRadius.circular(8)),
      child:Row(mainAxisAlignment:MainAxisAlignment.center,children:[Icon(icon,size:22,color:focused?Colors.black:Colors.white),const SizedBox(width:5),Flexible(child:Text(label,maxLines:1,overflow:TextOverflow.ellipsis,style:TextStyle(color:focused?Colors.black:Colors.white,fontSize:13,fontWeight:focused?FontWeight.w600:FontWeight.normal)))]),
    ));
  }
  @override Widget build(BuildContext context){
    final p=widget.player;
    final duration=p.state.duration,position=p.state.position;
    return Material(type:MaterialType.transparency,child:Focus(focusNode:_focus,autofocus:true,onKeyEvent:(_,event){
      final k=event.logicalKey;
      if(k==LogicalKeyboardKey.goBack||k==LogicalKeyboardKey.escape||k==LogicalKeyboardKey.browserBack){
        if(event is KeyDownEvent)_backDown=true;
        if(event is KeyUpEvent&&_backDown){_backDown=false;if(_controls){_hide?.cancel();setState(()=>_controls=false);}else{_exit();}}
        return KeyEventResult.handled;
      }
      if(k==LogicalKeyboardKey.select||k==LogicalKeyboardKey.enter||k==LogicalKeyboardKey.numpadEnter){
        if(event is KeyDownEvent){_selectDown=true;_openingControls=!_controls;if(_openingControls)_show();else _hide?.cancel();}
        if(event is KeyUpEvent&&_selectDown){_selectDown=false;if(_openingControls){_openingControls=false;_show();}else{unawaited(_action(_selected));}}
        return KeyEventResult.handled;
      }
      if(event is! KeyDownEvent&&event is! KeyRepeatEvent)return KeyEventResult.handled;
      if(k==LogicalKeyboardKey.arrowLeft||k==LogicalKeyboardKey.arrowRight){
        if(!_controls){_show();return KeyEventResult.handled;}
        setState(()=>_selected=(_selected+(k==LogicalKeyboardKey.arrowLeft?3:1))%4);_show();return KeyEventResult.handled;
      }
      if(k==LogicalKeyboardKey.arrowUp||k==LogicalKeyboardKey.arrowDown){
        if(_controls){_hide?.cancel();setState(()=>_controls=false);}else{_show();}
        return KeyEventResult.handled;
      }
      if(event is KeyDownEvent){
        if(k==LogicalKeyboardKey.mediaPlayPause){unawaited(_action(1));return KeyEventResult.handled;}
        if(k==LogicalKeyboardKey.mediaStop){_exit();return KeyEventResult.handled;}
        if(k==LogicalKeyboardKey.mediaRewind||k==LogicalKeyboardKey.mediaFastForward){unawaited(_action(k==LogicalKeyboardKey.mediaRewind?0:3));return KeyEventResult.handled;}
      }
      return KeyEventResult.ignored;
    },child:Stack(fit:StackFit.expand,children:[
      ValueListenableBuilder<String>(valueListenable:widget.status,builder:(_,status,__)=>status.isEmpty?const SizedBox.expand():ColoredBox(color:Colors.black,child:Center(child:Text(status,style:const TextStyle(color:Colors.white,fontSize:18))))),
      if(_controls)Positioned(left:24,right:24,bottom:24,child:Container(padding:const EdgeInsets.all(16),decoration:BoxDecoration(color:const Color(0xFF10151D).withAlpha((widget.opacity*255/100).round()),borderRadius:BorderRadius.circular(14)),child:Column(mainAxisSize:MainAxisSize.min,crossAxisAlignment:CrossAxisAlignment.start,children:[
        Row(crossAxisAlignment:CrossAxisAlignment.start,children:[
          if(widget.showPoster&&widget.poster.startsWith('http'))...[
            ClipRRect(borderRadius:BorderRadius.circular(7),child:Image.network(widget.poster,width:96,height:144,cacheHeight:288,fit:BoxFit.contain,errorBuilder:(_,__,___)=>const SizedBox.shrink())),const SizedBox(width:16)],
          Expanded(child:Column(crossAxisAlignment:CrossAxisAlignment.start,mainAxisSize:MainAxisSize.min,children:[
            Row(children:[const Expanded(child:Text('Información del programa',style:TextStyle(color:Color(0xFF90CAF9),fontSize:13))),Text(widget.date,style:const TextStyle(color:Colors.white70,fontSize:13))]),
            const SizedBox(height:5),
            EpgColorText(widget.title,maxLines:2,overflow:TextOverflow.ellipsis,style:const TextStyle(color:Colors.white,fontSize:19,fontWeight:FontWeight.bold)),
            const SizedBox(height:5),
            Text('Grabación · ${p.state.playing?'En reproducción':'En pausa'}',style:const TextStyle(color:Colors.white70,fontSize:14)),
            Row(children:[Expanded(flex:3,child:EpgColorText(widget.subtitle,maxLines:2,overflow:TextOverflow.ellipsis,style:const TextStyle(color:Colors.white70,fontSize:13))),const SizedBox(width:12),Flexible(flex:2,child:Align(alignment:Alignment.centerRight,child:Text(widget.source,maxLines:1,overflow:TextOverflow.ellipsis,style:const TextStyle(color:Colors.white70,fontSize:12))))]),
            if(widget.description.isNotEmpty)...[const SizedBox(height:8),EpgColorText(widget.description,maxLines:4,overflow:TextOverflow.ellipsis,style:const TextStyle(color:Colors.white,fontSize:14))],
          ])),
        ]),
        const SizedBox(height:12),
        Row(crossAxisAlignment:CrossAxisAlignment.center,children:[
          SizedBox(width:96,height:64,child:widget.logo.isEmpty?const Icon(Icons.tv,color:Colors.white,size:36):Image.network(widget.logo,cacheWidth:240,fit:BoxFit.contain,errorBuilder:(_,__,___)=>const Icon(Icons.tv,color:Colors.white,size:36))),
          const SizedBox(width:16),
          Expanded(child:Column(mainAxisSize:MainAxisSize.min,children:[
            Row(children:[Text(clock(position),style:const TextStyle(color:Colors.white70,fontSize:14)),Expanded(child:Row(mainAxisAlignment:MainAxisAlignment.center,children:[Flexible(child:Text(widget.channel,maxLines:1,overflow:TextOverflow.ellipsis,style:const TextStyle(color:Colors.white,fontSize:21,fontWeight:FontWeight.bold))),if(widget.showTechnical&&_technical.isNotEmpty)...[const SizedBox(width:12),Flexible(child:Text(_technical,maxLines:1,overflow:TextOverflow.ellipsis,style:const TextStyle(color:Colors.white70,fontSize:13)))]])),Text(clock(duration),style:const TextStyle(color:Colors.white70,fontSize:14))]),
            const SizedBox(height:8),
            ClipRRect(borderRadius:BorderRadius.circular(4),child:LinearProgressIndicator(value:duration.inMilliseconds>0?(position.inMilliseconds/duration.inMilliseconds).clamp(0.0,1.0).toDouble():0.0,minHeight:6,color:const Color(0xFF90CAF9),backgroundColor:Colors.white24)),
          ])),
        ]),
        const SizedBox(height:12),
        Row(mainAxisAlignment:MainAxisAlignment.center,children:[_control(0,Icons.fast_rewind,'−30 s'),_control(1,p.state.playing?Icons.pause:Icons.play_arrow,p.state.playing?'Pausa':'Reproducir'),_control(2,Icons.stop,'Detener'),_control(3,Icons.fast_forward,'+30 s')]),
      ]))),
    ])));
  }
}

class _VisionReminderMenu extends StatefulWidget {
  const _VisionReminderMenu({required this.title,required this.rows,this.subtitle='',this.programmeAlert=false,this.poster='',this.logo='',this.description='',this.automatic=false,this.initialIndex=0,this.submenuIds=const <int>{},this.recordingInfo=false});
  final String title,subtitle,poster,logo,description;
  final bool programmeAlert,automatic,recordingInfo;
  final int initialIndex;
  final Set<int> submenuIds;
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
    backgroundColor:const Color(0xFF1B202A),shape:RoundedRectangleBorder(borderRadius:BorderRadius.circular(10)),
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
        Row(children:[Icon(widget.recordingInfo?Icons.fiber_manual_record:Icons.notifications_active,color:const Color(0xFF90CAF9),size:22),const SizedBox(width:8),Text(widget.recordingInfo?'Información de la grabación':'Recordatorio de programa',style:const TextStyle(color:Color(0xFF90CAF9),fontSize:15,fontWeight:FontWeight.w600))]),
        const SizedBox(height:12),
        Row(crossAxisAlignment:CrossAxisAlignment.start,children:[
          if(widget.poster.startsWith('http'))...[
            SizedBox(width:108,height:158,child:ClipRRect(borderRadius:BorderRadius.circular(8),child:Image.network(widget.poster,fit:BoxFit.cover,cacheHeight:360,errorBuilder:(_,__,___)=>const Icon(Icons.image_not_supported_outlined,color:Colors.white38)))),
            const SizedBox(width:16),
          ],
          Expanded(child:Column(crossAxisAlignment:CrossAxisAlignment.start,mainAxisSize:MainAxisSize.min,children:[
            Text(widget.title,maxLines:2,overflow:TextOverflow.ellipsis,style:const TextStyle(color:Colors.white,fontSize:23,fontWeight:FontWeight.bold)),
            const SizedBox(height:6),
            Text(widget.subtitle,maxLines:2,overflow:TextOverflow.ellipsis,style:const TextStyle(color:Color(0xFF90CAF9),fontSize:14)),
            if(widget.description.isNotEmpty)...[
              const SizedBox(height:8),
              EpgColorText(widget.description,maxLines:4,overflow:TextOverflow.ellipsis,style:const TextStyle(color:Colors.white70,fontSize:14,height:1.25)),
            ],
            if(widget.automatic)const Padding(padding:EdgeInsets.only(top:6),child:Text('Cambio automático al comenzar',style:TextStyle(color:Color(0xFF90CAF9),fontSize:12))),
          ])),
          const SizedBox(width:12),
          SizedBox(width:65,height:44,child:widget.logo.startsWith('http')?Image.network(widget.logo,fit:BoxFit.contain,cacheWidth:180,errorBuilder:(_,__,___)=>const Icon(Icons.tv,color:Colors.white54)):const Icon(Icons.tv,color:Colors.white54)),
        ]),
        const SizedBox(height:8),const Divider(color:Colors.white24),
      ]else...[
        Text(widget.title,maxLines:2,overflow:TextOverflow.ellipsis,style:const TextStyle(color:Colors.white,fontSize:20,fontWeight:FontWeight.bold)),
        if(widget.subtitle.isNotEmpty)Text(widget.subtitle,style:const TextStyle(color:Colors.white70,fontSize:13)),
      ],
      const SizedBox(height:12),
      Flexible(child:ListView.builder(shrinkWrap:true,controller:_scroll,itemExtent:58,itemCount:_rows.length,itemBuilder:(_,i){
        final row=_rows[i],focused=i==_index,fg=focused?Colors.black:Colors.white;
        return GestureDetector(onTap:()=>Navigator.pop(context,row.$1),child:Container(margin:const EdgeInsets.only(bottom:4),padding:const EdgeInsets.symmetric(horizontal:12),decoration:BoxDecoration(color:focused?const Color(0xFF90CAF9):const Color(0xFF242A36),borderRadius:BorderRadius.circular(7)),child:Row(children:[
          Icon(row.$4,color:fg,size:19),const SizedBox(width:10),Expanded(child:Column(mainAxisAlignment:MainAxisAlignment.center,crossAxisAlignment:CrossAxisAlignment.start,children:[Text(row.$2,maxLines:1,overflow:TextOverflow.ellipsis,style:TextStyle(color:fg,fontSize:14)),if(row.$3.isNotEmpty)Text(row.$3,maxLines:1,overflow:TextOverflow.ellipsis,style:TextStyle(color:focused?Colors.black87:Colors.white70,fontSize:12))])),if(widget.submenuIds.contains(row.$1))Icon(Icons.chevron_right,color:fg,size:18) else const SizedBox(width:18),
        ])));
      })),
      const SizedBox(height:6),const Text('↑↓ Mover · OK: seleccionar · Atrás: volver',style:TextStyle(color:Colors.white70,fontSize:12)),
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
  @override Widget build(BuildContext context)=>Dialog(backgroundColor:const Color(0xFF1B202A),child:Focus(focusNode:_focus,autofocus:true,onKeyEvent:(_,event){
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
    const Text('Antelación personalizada',style:TextStyle(color:Colors.white,fontSize:20,fontWeight:FontWeight.bold)),const SizedBox(height:12),
    for(var i=0;i<3;i++)Container(height:44,margin:const EdgeInsets.only(bottom:4),padding:const EdgeInsets.symmetric(horizontal:12),alignment:Alignment.centerLeft,decoration:BoxDecoration(color:i==_index?const Color(0xFF90CAF9):const Color(0xFF242A36),borderRadius:BorderRadius.circular(7)),child:Text(i==0?'‹   $_minutes minutos   ›':i==1?'Guardar':'Cancelar',style:TextStyle(color:i==_index?Colors.black:Colors.white,fontSize:14))),
    const Text('←→ Ajustar minutos · ↑↓ Mover · OK: seleccionar',style:TextStyle(color:Colors.white70,fontSize:12)),
  ])))));
}
