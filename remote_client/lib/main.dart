import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:xml/xml_events.dart';
import 'package:xml/xml.dart';
import 'dart:math';
import 'package:crypto/crypto.dart';
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:mobile_scanner/mobile_scanner.dart';
import 'package:sqflite/sqflite.dart';

Future<void> main() async {WidgetsFlutterBinding.ensureInitialized();await SystemChrome.setPreferredOrientations([DeviceOrientation.portraitUp]);runApp(const RemoteApp());}
class RemoteApp extends StatelessWidget{
 const RemoteApp({super.key});
 @override Widget build(BuildContext context)=>MaterialApp(title:'PlezyVision Remote',debugShowCheckedModeBanner:false,theme:ThemeData.dark(useMaterial3:true).copyWith(colorScheme:ColorScheme.fromSeed(seedColor:Colors.deepOrange,brightness:Brightness.dark)),home:const RemoteHome());
}
class RemoteApi{
 RemoteApi(this.host,this.secret);
 final String host,secret;
 String mac(String value)=>Hmac(sha256,utf8.encode(secret)).convert(utf8.encode(value)).toString();
 Future<Map<String,dynamic>> call(String path,{Map<String,String>? query,Map<String,dynamic>? data})async{
  final uri=Uri.http('$host:8766',path,query);
  final method=data==null?'GET':'POST',raw=data==null?'':jsonEncode(data),stamp=DateTime.now().millisecondsSinceEpoch;
  final random=Random.secure(),nonce=List.generate(16,(_)=>random.nextInt(256).toRadixString(16).padLeft(2,'0')).join();
  final target=uri.path+(uri.hasQuery?'?${uri.query}':'');
  final headers={'X-Vision-Time':'$stamp','X-Vision-Nonce':nonce,'X-Vision-Mac':mac('$method\n$target\n$stamp\n$nonce\n$raw'),'Content-Type':'application/json'};
  final response=await (data==null?http.get(uri,headers:headers):http.post(uri,headers:headers,body:raw)).timeout(const Duration(seconds:20));
  final body=utf8.decode(response.bodyBytes);
  if(response.statusCode==401)throw Exception('Clave incorrecta o reloj desajustado');
  if(response.headers['x-vision-mac']!=mac('$nonce\n${response.statusCode}\n$body'))throw Exception('Respuesta no autenticada');
  final result=Map<String,dynamic>.from(jsonDecode(body) as Map);
  if(response.statusCode!=200)throw Exception(result['error']??'Error de conexión');
  return result;
 }
}
// The server supplies encrypted player envelopes, not plaintext stream URLs.
class LocalEpg {
 LocalEpg(this.scope);
 final String scope;
 static String normalize(String s)=>s.toLowerCase().replaceAll(RegExp(r'\[/?color[^\]]*\]',caseSensitive:false),'').replaceAll(RegExp('[áàäâ]'),'a').replaceAll(RegExp('[éèëê]'),'e').replaceAll(RegExp('[íìïî]'),'i').replaceAll(RegExp('[óòöô]'),'o').replaceAll(RegExp('[úùüû]'),'u');
 Future<Database> db()async=>openDatabase((await getDatabasesPath())+'/vision_epg_v1.sqlite',version:1,onCreate:(d,_)async{
  await d.execute('CREATE TABLE programmes(scope TEXT, generation TEXT, source TEXT, channel TEXT, start INTEGER, stop INTEGER, title TEXT, payload TEXT, PRIMARY KEY(scope,generation,source,channel,start,stop))');
  await d.execute('CREATE INDEX epg_lookup ON programmes(scope,generation,source,channel,stop,start)');
  await d.execute('CREATE TABLE snapshots(scope TEXT PRIMARY KEY, generation TEXT, revision TEXT, synced INTEGER)');
 });
 Future<Map<String,dynamic>?> snapshot()async{final d=await db();final rows=await d.query('snapshots',where:'scope=?',whereArgs:[scope]);return rows.isEmpty?null:rows.first;}
 static int? xmlTime(String raw){
  final m=RegExp(r'^(\d{4})(\d{2})(\d{2})(\d{2})(\d{2})(\d{2})?\s*([+-]\d{4}|Z)?').firstMatch(raw);
  if(m==null)return null;
  final parts=[for(var i=1;i<=6;i++)int.tryParse(m.group(i)??'0')??0];
  final date=DateTime.utc(parts[0],parts[1],parts[2],parts[3],parts[4],parts[5]);
  final zone=m.group(7);
  final offset=zone==null||zone=='Z'?0:(zone.startsWith('-')?-1:1)*(int.parse(zone.substring(1,3))*60+int.parse(zone.substring(3,5)));
  return date.subtract(Duration(minutes:offset)).millisecondsSinceEpoch;
 }
 static Stream<Map<String,dynamic>> parseFeed(File file,Set<String> ids,int now)async*{
  final signature=await file.openRead(0,2).expand((x)=>x).toList();
  Stream<List<int>> bytes=file.openRead();
  if(signature.length==2&&signature[0]==31&&signature[1]==139)bytes=gzip.decoder.bind(bytes);
  await for(final nodes in bytes.transform(const Utf8Decoder(allowMalformed:true)).toXmlEvents().selectSubtreeEvents((event)=>event.name=='programme').toXmlNodes()){
   for(final p in nodes.whereType<XmlElement>()){
   final id=p.getAttribute('channel')??'';if(!ids.contains(id))continue;
   final start=xmlTime(p.getAttribute('start')??''),stop=xmlTime(p.getAttribute('stop')??'');
   if(start==null||stop==null||stop<=now||start>=now+7*86400000)continue;
   String field(String key)=>p.getElement(key)?.innerText??'';
   final title=field('title'),desc=field('desc'),subtitle=field('sub-title');
   final date=field('date');final year=date.length>=4?int.tryParse(date.substring(0,4)):null;
   final episode=field('episode-num');
   yield {'epgId':id,'start':start,'stop':stop,'title':title.replaceAll(RegExp(r'\[/?COLOR[^\]]*\]',caseSensitive:false),''),'coloredTitle':title,'description':desc,'coloredDescription':desc,'poster':p.getElement('icon')?.getAttribute('src')??'','subtitle':subtitle,'year':year,'episode':episode,'recordable':false};
   }
  }
 }
 Future<String> sync(List<Map<String,dynamic>> channels,{bool force=false,void Function(String)? progress})async{
  final d=await db();
  final sources=<String,Set<String>>{},urls=<String,String>{};
  var assigned=0;
  for(final c in channels){final source=c['epgSource']?.toString(),id=c['epgId']?.toString(),url=c['epgUrl']?.toString();if(source==null||id==null||id.isEmpty||url==null||url.isEmpty)continue;assigned++;urls[source]=url;(sources[source]??=<String>{}).add(id);}
  if(sources.isEmpty)throw Exception('Catálogo: 0 fuentes y 0 asignaciones EPG de ${channels.length} canales. Sincroniza el catálogo con el Fire TV.');
  final summary='${sources.length} fuentes · $assigned asignaciones EPG';
  progress?.call(summary);
  final revision=sha256.convert(utf8.encode(jsonEncode([for(final key in (sources.keys.toList()..sort()))[key,...(sources[key]!.toList()..sort())]]))).toString();
  final previous=await snapshot(),now=DateTime.now().millisecondsSinceEpoch;
  if(!force&&previous?['revision']==revision&&now-(previous?['synced'] as int? ?? 0)<12*3600000)return '$summary · EPG local al día';
  final generation=previous?['generation']?.toString()??now.toString();
  final staging='staging_$now';
  final reports=<String>[];
  var successes=0,total=0,index=0;
  for(final source in sources.keys){
   index++;
   final uri=Uri.parse(urls[source]!);
   final label='Fuente $index (${uri.host})';
   var stage='Descarga HTTP',count=0;
   Directory? temporary;
   final matched=<String>{};
   final client=http.Client();
   try{
    progress?.call('$summary · $label: descargando');
    temporary=await Directory.systemTemp.createTemp('remote_epg_');
    final file=File('${temporary.path}/feed');
    final response=await client.send(http.Request('GET',uri)).timeout(const Duration(minutes:2));
    if(response.statusCode!=200)throw StateError('HTTP ${response.statusCode}');
    await response.stream.timeout(const Duration(seconds:60)).pipe(file.openWrite());
    stage='XML/GZ';
    progress?.call('$summary · $label: procesando');
    var batch=d.batch(),pending=0;
    await for(final p in parseFeed(file,sources[source]!,now)){
     matched.add(p['epgId'].toString());
     batch.insert('programmes',{'scope':scope,'generation':staging,'source':source,'channel':p['epgId'],'start':p['start'],'stop':p['stop'],'title':normalize(p['title']?.toString()??''),'payload':jsonEncode(p)},conflictAlgorithm:ConflictAlgorithm.replace);
     count++;pending++;
     if(pending>=500){stage='SQLite';await batch.commit(noResult:true);batch=d.batch();pending=0;stage='XML/GZ';}
    }
    stage='SQLite';
    if(pending>0)await batch.commit(noResult:true);
    if(count==0){stage='Asignaciones';throw StateError('0 programas coincidentes de ${sources[source]!.length} identificadores');}
    await d.transaction((tx)async{
     await tx.delete('programmes',where:'scope=? AND source=? AND generation=?',whereArgs:[scope,source,generation]);
     await tx.update('programmes',{'generation':generation},where:'scope=? AND source=? AND generation=?',whereArgs:[scope,source,staging]);
     await tx.insert('snapshots',{'scope':scope,'generation':generation,'revision':'','synced':0},conflictAlgorithm:ConflictAlgorithm.replace);
    });
    successes++;total+=count;reports.add('$label: $count programas · ${matched.length}/${sources[source]!.length} IDs');
   }catch(e){
    await d.delete('programmes',where:'scope=? AND source=? AND generation=?',whereArgs:[scope,source,staging]);
    final detail=e.toString().replaceAll(RegExp(r'https?://[^\s]+'),'[URL]').replaceAll(RegExp(r'[\r\n]+'),' ');
    reports.add('$label: $stage · ${detail.length>180?detail.substring(0,180):detail}');
   }finally{client.close();try{await temporary?.delete(recursive:true);}catch(_){}}
  }
  if(successes==sources.length){
   await d.transaction((tx)async{
    await tx.delete('programmes',where:'scope=? AND generation<>?',whereArgs:[scope,generation]);
    await tx.insert('snapshots',{'scope':scope,'generation':generation,'revision':revision,'synced':now},conflictAlgorithm:ConflictAlgorithm.replace);
   });
  }
  return '$summary · $successes/${sources.length} actualizadas · $total programas\n${reports.join('\n')}';
 }
 Future<Map<String,({String title,int start,int stop})>> currentTitles()async{
  final meta=await snapshot();if(meta==null)return {};
  final d=await db(),now=DateTime.now().millisecondsSinceEpoch;
  final rows=await d.query('programmes',columns:['source','channel','payload','start','stop'],where:'scope=? AND generation=? AND start<=? AND stop>?',whereArgs:[scope,meta['generation'],now,now],orderBy:'start DESC');
  final titles=<String,({String title,int start,int stop})>{};
  for(final row in rows){final p=jsonDecode(row['payload'] as String) as Map;final start=row['start'],stop=row['stop'];if(start is! int||stop is! int||stop<=start)continue;titles.putIfAbsent(jsonEncode([row['source'],row['channel']]),()=>(title:p['coloredTitle']?.toString()??p['title']?.toString()??'',start:start,stop:stop));}
  return titles;
 }
 Future<List<Map<String,dynamic>>> query(List<Map<String,dynamic>> channels,{String? channel,String? q})async{
  final meta=await snapshot();if(meta==null)throw Exception('Sin EPG local. Actualiza la EPG desde Ajustes.');
  final d=await db(),now=DateTime.now().millisecondsSinceEpoch;
  final byKey=<String,Map<String,dynamic>>{};
  for(final c in channels){if(c['epgSource']==null||c['epgId']==null)continue;if(channel!=null&&c['id']!=channel)continue;byKey.putIfAbsent(jsonEncode([c['epgSource'],c['epgId']]),()=>c);}
  if(byKey.isEmpty)return [];
  final terms=normalize(q??'').split(RegExp(r'\s+')).where((s)=>s.isNotEmpty).toList();
  final args=<Object?>[scope,meta['generation'],now];
  var where='scope=? AND generation=? AND stop>?';
  if(channel!=null){final c=byKey.values.first;where+=' AND source=? AND channel=?';args.addAll([c['epgSource'],c['epgId']]);}
  for(final term in terms){where+=' AND instr(title,?)>0';args.add(term);}
  final result=<Map<String,dynamic>>[];
  for(var offset=0;;offset+=500){
   final page=await d.query('programmes',where:where,whereArgs:args,orderBy:'start',limit:500,offset:offset);
   for(final row in page){
    final c=byKey[jsonEncode([row['source'],row['channel']])];if(c==null)continue;
    final p=Map<String,dynamic>.from(jsonDecode(row['payload'] as String) as Map);
    result.add({...p,'channel':c['id'],'name':c['name'],'logo':c['logo'],'source':c['source'],'group':c['group'],'recordable':false});
    if(result.length>=(channel==null?300:100))return result;
   }
   if(page.length<500)return result;
  }
 }
}
class OfflineRemoteApi extends RemoteApi{
 OfflineRemoteApi(super.host,super.secret,this.channels);
 LocalEpg get epg=>LocalEpg(sha256.convert(utf8.encode('$host:$secret')).toString());
 final List<Map<String,dynamic>> channels;
 @override Future<Map<String,dynamic>> call(String path,{Map<String,String>? query,Map<String,dynamic>? data})async{
  if(path=='/v1/playback/release'||path=='/v1/playback/renew')return {'ok':true};
  if(path=='/v1/guide'||path=='/v1/search')return {'items':await epg.query(channels,channel:path=='/v1/guide'?(query?['channel']):null,q:query?['q'])};
  if(path!='/v1/playback')throw Exception('Función disponible solo con el Fire TV conectado');
  final channel=channels.firstWhere((c)=>c['id']==data?['channel'],orElse:()=>throw Exception('Canal no sincronizado'));
  final all=(channel['offlineSources'] as List? ?? []).whereType<Map>().map((e)=>Map<String,dynamic>.from(e)).toList();
  final requested=data?['source']?.toString(),skip=(data?['skip'] as List? ?? []).map((e)=>e.toString()).toSet();
  final auto=channel['failover']==true;
  final candidates=all.where((s)=>!skip.contains(s['source'].toString())&&(requested!=null?s['source']==requested:auto||s['source']==channel['offlinePrimary'])).toList();
  if(candidates.isEmpty)throw Exception('No hay fuentes directas compatibles en la copia sincronizada');
  return {...candidates.first,'failover':auto,'timeout':channel['timeout'],'notice':channel['notice'],'sources':[for(final s in all){'id':s['source'],'label':s['sourceLabel']}]};
 }
}
class RemoteHome extends StatefulWidget{
 const RemoteHome({super.key});
 @override State<RemoteHome> createState()=>_RemoteHomeState();
}
class _RemoteHomeState extends State<RemoteHome>{
 final host=TextEditingController(),secret=TextEditingController(),search=TextEditingController();
 RemoteApi? api;
 Timer? connectionTimer;
 bool offline=false,connecting=false,showPairing=false;
 DateTime? lastSync;
 String? catalogRevision;
 bool checkingConnection=false,epgSyncing=false;
 Map<String,({String title,int start,int stop})> currentTitles={};
 Future<void> refreshCurrentTitles()async{final client=api;if(client==null)return;try{final titles=await LocalEpg(sha256.convert(utf8.encode('${client.host}:${client.secret}')).toString()).currentTitles();if(mounted&&identical(api,client))setState(()=>currentTitles=titles);}catch(_){}}
 Widget channelSubtitle(Map<String,dynamic> c){
  final programme=currentTitles[jsonEncode([c['epgSource'],c['epgId']])];
  final now=DateTime.now().millisecondsSinceEpoch;
  if(programme==null||programme.title.isEmpty||now<programme.start||now>=programme.stop)return Text('${c['source']} · ${c['group']}');
  final progress=((now-programme.start)/(programme.stop-programme.start)).clamp(0.0,1.0).toDouble();
  return Column(mainAxisSize:MainAxisSize.min,crossAxisAlignment:CrossAxisAlignment.start,children:[
   EpgColorText(channelProgrammeTitle(programme.title),maxLines:1,overflow:TextOverflow.ellipsis),
   const SizedBox(height:4),
   LinearProgressIndicator(value:progress,minHeight:3,borderRadius:BorderRadius.circular(3),color:Colors.orangeAccent,backgroundColor:Theme.of(context).colorScheme.surfaceContainerHighest,semanticsLabel:'Progreso del programa',semanticsValue:'${(progress*100).round()} %'),
  ]);
 }
 String channelProgrammeTitle(String title){
  final plain=epgPlainText(title);
  final suffix=RegExp(r'\s*(?:[-–—·:]\s*)?\(?\s*(?:T\s*\d+\s*(?:E|Ep\.?)\s*\d+|S\s*\d+\s*E\s*\d+|Temporada\s*\d+(?:\s*[,·–-]?\s*(?:Episodio|Cap[ií]tulo)\s*\d+)?|(?:Episodio|Cap[ií]tulo)\s*\d+|\d+\s*x\s*\d+)\s*\)?\s*$',caseSensitive:false).firstMatch(plain);
  if(suffix==null)return title;
  final end=suffix.start;var visible=0,offset=0;final out=StringBuffer();
  for(final tag in _epgColorTag.allMatches(title)){
   final part=title.substring(offset,tag.start);final remaining=end-visible;
   if(remaining<=0)return out.toString().trimRight();
   if(part.length>=remaining){out.write(part.substring(0,remaining));return out.toString().trimRight();}
   out.write(part);out.write(tag.group(0));visible+=part.length;offset=tag.end;
  }
  if(end>visible)out.write(title.substring(offset,offset+end-visible));return out.toString().trimRight();
 }
 DateTime? lastEpgCheck;
 String epgStatus='',epgDiagnostic='';
 Timer? epgNoticeTimer;
 void finishEpgNotice(String report,String notice){
  if(!mounted)return;
  epgNoticeTimer?.cancel();
  setState((){epgDiagnostic=report;epgStatus=notice;});
  epgNoticeTimer=Timer(const Duration(seconds:3),(){if(mounted)setState(()=>epgStatus='');});
 }
 Future<void> syncEpg(RemoteApi client,{bool force=false})async{
  if(epgSyncing)return;
  if(!force&&lastEpgCheck!=null&&DateTime.now().difference(lastEpgCheck!).inMinutes<15)return;
  epgNoticeTimer?.cancel();epgSyncing=true;lastEpgCheck=DateTime.now();if(mounted)setState(()=>epgStatus='Sincronizando EPG…');
  try{final report=await LocalEpg(sha256.convert(utf8.encode('${client.host}:${client.secret}')).toString()).sync(List.of(channels),force:force,progress:(value){if(mounted)setState(()=>epgDiagnostic=value);});await refreshCurrentTitles();final counts=RegExp(r'(\d+)/(\d+) actualizadas').firstMatch(report);final ok=counts==null||counts.group(1)==counts.group(2);finishEpgNotice(report,ok?'EPG actualizada':'EPG incompleta · Consulta el diagnóstico');}
  catch(e){finishEpgNotice('EPG: '+e.toString().replaceAll(RegExp(r'https?://[^\s]+'),'[URL]'),'Error EPG · Se conserva la copia anterior');}
  finally{epgSyncing=false;if(mounted)setState((){});}
 }
 static const modeKey='remote_autonomous_mode';
 String get cacheKey=>'remote_catalog_v1';
 bool busy=false,hide=true,favorites=false;
 int tab=0;
 String message='',catalogProgress='',connectionDiagnostic='';String? group,source;
 Timer? connectionNoticeTimer;
 Future<Map<String,dynamic>> catalogGet(RemoteApi client,String path,{Map<String,String>? query})async{
  for(var attempt=0;;attempt++){
   try{return await client.call(path,query:query);}
   catch(e){if(e is! TimeoutException&&e is! http.ClientException&&e is! SocketException&&e is! HttpException)rethrow;if(attempt>=3)rethrow;await Future<void>.delayed(Duration(milliseconds:500*(1<<attempt)));if(!mounted)rethrow;}
  }
 }
 void connectionNotice(Object e){
  if(!mounted)return;connectionNoticeTimer?.cancel();
  final detail=error(e).replaceAll(RegExp(r'https?://[^\s]+'),'[URL]');
  setState((){connectionDiagnostic=detail;message=api==null?'No se pudo conectar al servidor. Comprueba la red y la clave.':'No se pudo sincronizar. Se conserva el catálogo anterior.';});
  connectionNoticeTimer=Timer(const Duration(seconds:3),(){if(mounted&&api!=null)setState(()=>message='');});
 }
 final storage=const FlutterSecureStorage();
 final programmeSearch=TextEditingController();
 List<Map<String,dynamic>> programmes=[];
 String groupKey(Map<String,dynamic> c)=>jsonEncode([c['sourceId']??c['source'],c['group']]);
 String sourceKey(Map<String,dynamic> c)=>(c['sourceId']??c['source']).toString();
 String norm(String v)=>v.toLowerCase().replaceAll(RegExp('[áàäâ]'),'a').replaceAll(RegExp('[éèëê]'),'e').replaceAll(RegExp('[íìïî]'),'i').replaceAll(RegExp('[óòöô]'),'o').replaceAll(RegExp('[úùüû]'),'u');
 List<Map<String,dynamic>> channels=[],recordings=[];
 List<Map<String,dynamic>> rows(dynamic value)=>(value as List? ?? []).map((e)=>Map<String,dynamic>.from(e as Map)).toList();
 @override void initState(){super.initState();restore();recordingTimer=Timer.periodic(const Duration(seconds:5),(_){if(tab==1&&!offline)unawaited(refreshRecordings());});connectionTimer=Timer.periodic(const Duration(seconds:20),(_){unawaited(checkConnection());unawaited(refreshCurrentTitles());final client=api;if(client!=null)unawaited(syncEpg(client));});}
 Future<void> restore()async{try{
  final p=await SharedPreferences.getInstance();final key=await storage.read(key:'remote_secret');if(!mounted)return;
  await p.remove('remote_port');host.text=p.getString('host')??'';secret.text=key??'';
  if(host.text.isNotEmpty&&secret.text.isNotEmpty){
   final preferOffline=p.getBool(modeKey)??false;
   if(preferOffline){
    if(!await loadCache()) {if(mounted)setState(()=>message='No hay copia local. Conecta manualmente para sincronizar.');}
   }else{
    await connect(automatic:true);
    if(mounted&&api==null&&await loadCache())await saveMode(true);
   }
  }
 }catch(e){if(mounted)setState(()=>message=error(e));}}
 Future<void> saveMode(bool autonomous)async{final p=await SharedPreferences.getInstance();await p.setBool(modeKey,autonomous);}
 Future<bool> loadCache()async{
  try{
   final p=await SharedPreferences.getInstance();final raw=p.getString(cacheKey);if(raw==null)return false;
   final doc=jsonDecode(raw) as Map;
   if(doc['host']!=host.text.trim()||doc['fingerprint']!=sha256.convert(utf8.encode(secret.text.trim().toLowerCase())).toString())return false;
   final items=rows(doc['items']);if(!mounted)return false;
   setState((){channels=items;lastSync=DateTime.tryParse(doc['synced']?.toString()??'');catalogRevision=doc['revision']?.toString();offline=true;api=OfflineRemoteApi(host.text.trim(),secret.text.trim().toLowerCase(),items);tab=0;recordings=[];programmes=[];if(source!=null&&!items.any((c)=>sourceKey(c)==source)){source=null;group=null;}if(group!=null&&!items.any((c)=>groupKey(c)==group))group=null;message='';});
   unawaited(refreshCurrentTitles());final client=api;if(client!=null)unawaited(syncEpg(client));
   return true;
  }catch(_){return false;}
 }
 Future<void> checkConnection()async{
  if(!mounted||busy||connecting||checkingConnection||offline||showPairing||host.text.isEmpty||secret.text.isEmpty)return;
  final client=api;if(client==null)return;
  checkingConnection=true;
  try{
   final status=await client.call('/v1/status').timeout(const Duration(seconds:5));
   final revision=status['catalogRevision']?.toString();
   if(mounted&&!offline&&identical(api,client)&&revision!=null&&revision!=catalogRevision)await connect(automatic:true,refreshOnly:true);

  }on TimeoutException{if(mounted&&!offline&&identical(api,client)&&await loadCache())await saveMode(true);}
  on http.ClientException{if(mounted&&!offline&&identical(api,client)&&await loadCache())await saveMode(true);}
  catch(_){}
  finally{checkingConnection=false;}
 }
 Future<void> unlink()async{await storage.delete(key:'remote_secret');final p=await SharedPreferences.getInstance();await p.remove('host');await p.remove('remote_port');await p.remove(cacheKey);await p.remove(modeKey);if(mounted)setState((){api=null;offline=false;showPairing=false;lastSync=null;channels=[];recordings=[];programmes=[];secret.clear();host.clear();message='';});}
 Future<void> scan()async{final raw=await Navigator.push<String>(context,MaterialPageRoute(builder:(_)=>const ScanPage()));if(raw==null||!mounted)return;try{final data=jsonDecode(raw) as Map;host.text=data['host'] as String;secret.text=data['secret'] as String;await connect();}catch(_){if(mounted)setState(()=>message='QR de emparejamiento no válido');}}
 @override void dispose(){recordingTimer?.cancel();connectionTimer?.cancel();epgNoticeTimer?.cancel();connectionNoticeTimer?.cancel();host.dispose();secret.dispose();search.dispose();programmeSearch.dispose();super.dispose();}
 String error(Object e)=>e.toString().replaceFirst('Exception: ','');
 Future<void> chooseMode()async{
  final selected=await Navigator.push<int>(context,MaterialPageRoute(builder:(ctx)=>RemoteSettingsPage(
   offline:offline,server:host.text,channelCount:channels.length,epgSyncing:epgSyncing,lastCopy:time(lastSync?.millisecondsSinceEpoch),
  )));
  if(!mounted||selected==null)return;
  if(selected==5){await connect(automatic:true);return;}
  if(selected==6){setState((){showPairing=true;message='';});return;}
  if(selected==7){final confirmed=await showDialog<bool>(context:context,builder:(ctx)=>AlertDialog(title:const Text('Desvincular servidor'),content:const Text('Se eliminarán la IP, la clave de emparejamiento y la copia local del catálogo de canales. ¿Continuar?'),actions:[TextButton(onPressed:()=>Navigator.pop(ctx,false),child:const Text('Cancelar')),FilledButton(onPressed:()=>Navigator.pop(ctx,true),child:const Text('Desvincular'))]));if(confirmed==true&&mounted)await unlink();return;}
  if(selected==4){await showDialog<void>(context:context,builder:(ctx)=>AlertDialog(title:const Text('Diagnóstico de conexión'),content:SingleChildScrollView(child:SelectableText(connectionDiagnostic.isEmpty?'Sin errores registrados.':connectionDiagnostic)),actions:[TextButton(onPressed:()=>Navigator.pop(ctx),child:const Text('Cerrar'))]));return;}
  if(selected==3){await showDialog<void>(context:context,builder:(ctx)=>AlertDialog(title:const Text('Diagnóstico EPG'),content:SingleChildScrollView(child:SelectableText(epgDiagnostic.isEmpty?'Todavía no hay diagnóstico. Actualiza la EPG.':epgDiagnostic)),actions:[TextButton(onPressed:()=>Navigator.pop(ctx),child:const Text('Cerrar'))]));return;}
  if(selected==2){final client=api;if(client!=null)await syncEpg(client,force:true);return;}
  if((selected==1)==offline)return;
  if(selected==1){if(await loadCache()){await saveMode(true);}else if(mounted){setState(()=>message='No hay copia local. Sincroniza primero con el servidor.');}}
  else{await connect(automatic:true);}
 }
 Future<void> connect({bool automatic=false,bool refreshOnly=false})async{
  if(connecting||(refreshOnly&&offline))return;
  final ip=host.text.trim(),key=secret.text.trim().toLowerCase();
  final parts=ip.split('.').map(int.tryParse).toList();
  if(parts.length!=4||parts.any((p)=>p==null||p<0||p>255)||!(parts[0]==10||parts[0]==192&&parts[1]==168||parts[0]==172&&(parts[1]??0)>=16&&(parts[1]??0)<=31)||!RegExp(r'^[a-f0-9]{32}$').hasMatch(key)){setState(()=>message='Introduce la IP local y la clave de 32 caracteres que muestra el Fire TV.');return;}
  connecting=true;
  connectionNoticeTimer?.cancel();
  if(!refreshOnly)setState((){busy=true;message='';catalogProgress='Conectando…';});
  try{
   final client=RemoteApi(ip,key);
   final status=await catalogGet(client,'/v1/status');
   final hybrid=status['offlineCatalog']==true;
   final revision=status['catalogRevision']?.toString();
   final prefs=await SharedPreferences.getInstance();
   final fingerprint=sha256.convert(utf8.encode(key)).toString();
   final expected=(status['channels'] as num?)?.toInt();
   final result=<Map<String,dynamic>>[];
   DateTime? cachedSync;
   if(hybrid&&revision!=null&&revision.isNotEmpty&&expected!=null){
    try{
     final raw=prefs.getString(cacheKey);
     if(raw!=null){
      final doc=jsonDecode(raw) as Map;
      if(doc['host']==ip&&doc['fingerprint']==fingerprint&&doc['revision']==revision){
       final items=rows(doc['items']);
       if(items.length==expected){result.addAll(items);cachedSync=DateTime.tryParse(doc['synced']?.toString()??'');}
      }
     }
    }catch(_){}
   }
   final reused=hybrid&&revision!=null&&expected!=null&&result.length==expected&&cachedSync!=null;
   if(!reused){
    result.clear();
    int? total;
    do{
     if(!mounted||(refreshOnly&&offline))return;
     if(!refreshOnly)setState(()=>catalogProgress='Sincronizando canales: ${result.length} de ${total??expected??"…"}');
     final response=await catalogGet(client,hybrid?'/v1/offline-catalog':'/v1/channels',query:{'offset':'${result.length}'});
     if(revision!=null&&response['catalogRevision']?.toString()!=revision)throw Exception('El catálogo cambió durante la sincronización. Vuelve a sincronizar.');
     final count=(response['total'] as num).toInt();
     if(total!=null&&total!=count||expected!=null&&expected!=count)throw Exception('El catálogo cambió durante la sincronización.');
     total=count;
     final page=rows(response['items']);
     if(page.isEmpty&&result.length<total||result.length+page.length>total)throw Exception('Catálogo incompleto');
     result.addAll(page);
    }while(result.length<total!);
   }
   if(!mounted||(refreshOnly&&offline))return;
   await prefs.setString('host',ip);await storage.write(key:'remote_secret',value:key);
   final synced=reused?cachedSync!:DateTime.now();
   if(hybrid&&!reused)await prefs.setString(cacheKey,jsonEncode({'host':ip,'fingerprint':fingerprint,'synced':synced.toIso8601String(),'revision':revision,'items':result}));
   if(!refreshOnly)await saveMode(false);
   if(mounted&&(!refreshOnly||!offline))setState((){if(!refreshOnly){api=client;offline=false;showPairing=false;recordings=[];programmes=[];tab=0;}catalogRevision=revision;lastSync=hybrid?synced:null;channels=result;if(!automatic){group=null;source=null;favorites=false;}if(source!=null&&!result.any((c)=>sourceKey(c)==source)){source=null;group=null;}if(group!=null&&!result.any((c)=>groupKey(c)==group))group=null;message='';});
   if(hybrid&&mounted&&!offline){unawaited(refreshCurrentTitles());unawaited(syncEpg(api??client));}
  }catch(e){
   if(mounted&&!refreshOnly)connectionNotice(e);
  }
  finally{connecting=false;if(mounted)setState((){busy=false;catalogProgress='';});}
 }
 Timer? recordingTimer;
 bool refreshingRecordings=false;
 Future<void> refreshRecordings()async{
  if(api==null||refreshingRecordings)return;
  final client=api!;refreshingRecordings=true;
  try{final result=await client.call('/v1/recordings');if(mounted&&identical(api,client))setState(()=>recordings=rows(result['items'])..sort((a,b)=>(b['start'] as num? ?? 0).compareTo(a['start'] as num? ?? 0)));}
  catch(_){}finally{refreshingRecordings=false;}
 }
 Future<void> recordingInfo(Map<String,dynamic> r)async{
  await showDialog<void>(context:context,builder:(ctx)=>AlertDialog(title:EpgColorText((r['coloredTitle']??r['title']??'').toString()),content:SingleChildScrollView(child:Column(mainAxisSize:MainAxisSize.min,children:[Text('${r['name']} · ${time(r['programmeStart']??r['start'])}'),RecordingStatus(state:r['state']?.toString()??''),ProgrammeDetails(programme:{...r,'coloredDescription':r['description']}),if(r['sourceLabel']!=null)Text(r['sourceLabel'].toString())])),actions:[TextButton(onPressed:()=>Navigator.pop(ctx),child:const Text('Cerrar'))]));
 }
 Future<void> deleteRecording(Map<String,dynamic> r)async{
  final client=api;if(client==null||['scheduled','recording','stopping'].contains(r['state']))return;
  final ok=await showDialog<bool>(context:context,builder:(ctx)=>AlertDialog(title:const Text('Eliminar grabación'),content:Text('¿Eliminar definitivamente ${r['title']} y su archivo?'),actions:[TextButton(onPressed:()=>Navigator.pop(ctx,false),child:const Text('Cancelar')),FilledButton(onPressed:()=>Navigator.pop(ctx,true),child:const Text('Eliminar'))]));
  if(ok!=true||!mounted)return;
  try{await client.call('/v1/delete',data:{'id':r['id']});await loadRecordings();}catch(e){if(mounted)setState(()=>message=error(e));}
 }
 Future<void> manageRecording(Map<String,dynamic> r)async{
  final client=api;if(client==null||!['scheduled','recording'].contains(r['state']))return;
  final action=r['state']=='scheduled'?'Cancelar':'Detener';
  final ok=await showDialog<bool>(context:context,builder:(ctx)=>AlertDialog(title:Text('$action grabación'),content:Text(r['title']?.toString()??''),actions:[TextButton(onPressed:()=>Navigator.pop(ctx,false),child:const Text('Volver')),FilledButton(onPressed:()=>Navigator.pop(ctx,true),child:Text(action))]));
  if(ok!=true||!mounted)return;
  try{await client.call('/v1/cancel',data:{'id':r['id']});await refreshRecordings();}catch(e){if(mounted)setState(()=>message=error(e));}
 }
 Future<void> loadRecordings()async{
  final client=api;if(client==null)return;
  setState((){busy=true;message='';});
  try{final result=await client.call('/v1/recordings');if(mounted)setState(()=>recordings=rows(result['items'])..sort((a,b)=>(b['start'] as num? ?? 0).compareTo(a['start'] as num? ?? 0)));}
  catch(e){if(mounted)setState(()=>message=error(e));}finally{if(mounted)setState(()=>busy=false);}
 }
 String time(dynamic ms){if(ms is! num)return '';final d=DateTime.fromMillisecondsSinceEpoch(ms.toInt());return '${d.day}/${d.month} · ${d.hour.toString().padLeft(2,'0')}:${d.minute.toString().padLeft(2,'0')}';}
 Future<void> guide(Map<String,dynamic> channel)async{
  final client=api;if(client==null)return;
  await Navigator.push(context,MaterialPageRoute(builder:(_)=>GuidePage(client:client,channel:channel)));
 }
 Future<void> findProgrammes()async{
  final client=api,q=programmeSearch.text.trim();if(client==null||q.length<2)return;
  setState((){busy=true;message='';programmes=[];});
  try{final r=await client.call('/v1/search',query:{'q':q});if(mounted)setState(()=>programmes=rows(r['items']));}
  catch(e){if(mounted)setState(()=>message=error(e));}finally{if(mounted)setState(()=>busy=false);}
 }
 Future<void> recordResult(Map<String,dynamic> p)async{
  final client=api;if(client==null)return;
  final ok=await showDialog<bool>(context:context,builder:(ctx)=>AlertDialog(title:const Text('Programar grabación'),content:Text('${p['title']}\n${time(p['start'])}'),actions:[TextButton(onPressed:()=>Navigator.pop(ctx,false),child:const Text('Cancelar')),FilledButton(onPressed:()=>Navigator.pop(ctx,true),child:const Text('Grabar'))]));
  if(ok!=true||!mounted)return;setState(()=>busy=true);
  try{await client.call('/v1/schedule',data:{'channel':p['channel'],'start':p['start'],'stop':p['stop']});if(mounted)ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:Text('Grabación confirmada por el Fire TV')));}
  catch(e){if(mounted)setState(()=>message=error(e));}finally{if(mounted)setState(()=>busy=false);}
 }
 Future<void> playChannel(List<Map<String,dynamic>> list,int index)async{
  final client=api;if(client==null)return;
  await Navigator.push(context,MaterialPageRoute(builder:(_)=>RemotePlayerPage(client:client,channels:List.of(list),initial:index)));
 }
 Widget logo(Map<String,dynamic> c){final url=c['logo']?.toString()??'';return SizedBox(width:48,height:40,child:url.startsWith('http://')||url.startsWith('https://')?Image.network(url,fit:BoxFit.contain,errorBuilder:(_,__,___)=>const Icon(Icons.tv)):const Icon(Icons.tv));}
 @override Widget build(BuildContext context){
  final connected=api!=null&&!showPairing;
  final sources=<String,String>{for(final c in channels)sourceKey(c):c['source'].toString()};
  final groups=<String,String>{for(final c in channels)if(source==null||sourceKey(c)==source)groupKey(c):source==null?"${c['source']} · ${c['group']}":c['group'].toString()};
  final visible=channels.where((c)=>(favorites?c['favorite']==true:(source==null||sourceKey(c)==source)&&(group==null||group==groupKey(c)))&&norm('${c['name']} ${c['source']}').contains(norm(search.text))).toList();
  if(favorites)visible.sort((a,b)=>(a['favoriteRank'] as num? ?? 999999).compareTo(b['favoriteRank'] as num? ?? 999999));
  final theme=Theme.of(context),colors=theme.colorScheme;
  const accent=Colors.orangeAccent;
  Widget filter(IconData icon,Widget child)=>Container(height:46,padding:const EdgeInsets.symmetric(horizontal:10),decoration:BoxDecoration(color:colors.surfaceContainerHigh,borderRadius:BorderRadius.circular(12)),child:Row(children:[Icon(icon,color:accent,size:19),const SizedBox(width:8),Expanded(child:DropdownButtonHideUnderline(child:child))]));
  Widget panel(List<Widget> children)=>Container(margin:const EdgeInsets.fromLTRB(12,4,12,8),padding:const EdgeInsets.all(10),decoration:BoxDecoration(color:colors.surfaceContainer,borderRadius:BorderRadius.circular(16)),child:Column(mainAxisSize:MainAxisSize.min,children:children));
  Widget searchBox(TextEditingController controller,String hint,{ValueChanged<String>? onChanged,ValueChanged<String>? onSubmitted,Widget? suffix})=>TextField(controller:controller,onChanged:onChanged,onSubmitted:onSubmitted,decoration:InputDecoration(hintText:hint,prefixIcon:const Icon(Icons.search,size:22),suffixIcon:suffix,filled:true,fillColor:colors.surfaceContainerHigh,isDense:true,contentPadding:const EdgeInsets.symmetric(horizontal:12,vertical:12),border:OutlineInputBorder(borderRadius:BorderRadius.circular(12),borderSide:BorderSide.none)));
  return PopScope(canPop:false,onPopInvokedWithResult:(didPop,_)async{if(!didPop){await const MethodChannel('plezyvision.remote/task').invokeMethod<void>('background');}},child:Scaffold(appBar:AppBar(title:const Text('PlezyVision Remote'),actions:[if(connected)Tooltip(message:offline?'Modo autónomo':'Conectado al Fire TV',child:Padding(padding:const EdgeInsets.symmetric(horizontal:7),child:Icon(offline?Icons.smartphone:Icons.tv,color:offline?accent:Colors.greenAccent,size:24))),if(connected)IconButton(icon:const Icon(Icons.settings),tooltip:'Ajustes',onPressed:busy||connecting?null:chooseMode)]),body:SafeArea(child:!connected?ListView(padding:const EdgeInsets.all(24),children:[
   const Icon(Icons.tv,size:72,color:Colors.deepOrangeAccent),const SizedBox(height:20),Text('Conectar con tu Fire TV',style:Theme.of(context).textTheme.headlineSmall),const SizedBox(height:12),const Text('En TV en vivo → Ajustes IPTV → PlezyVision Remote, activa el servidor. '),const SizedBox(height:20),
   TextField(controller:host,decoration:const InputDecoration(labelText:'IP del Fire TV',hintText:'192.168.1.20',border:OutlineInputBorder()),keyboardType:TextInputType.url),const SizedBox(height:12),
   TextField(controller:secret,obscureText:hide,autocorrect:false,enableSuggestions:false,decoration:InputDecoration(labelText:'Clave de emparejamiento',border:const OutlineInputBorder(),suffixIcon:IconButton(onPressed:()=>setState(()=>hide=!hide),icon:Icon(hide?Icons.visibility:Icons.visibility_off)))),const SizedBox(height:16),
   const SizedBox(height:16),
   FilledButton.icon(onPressed:busy?null:connect,icon:const Icon(Icons.link),label:const Text('Conectar')),OutlinedButton.icon(onPressed:busy?null:scan,icon:const Icon(Icons.qr_code_scanner),label:const Text('Escanear QR')),if(busy)const LinearProgressIndicator(),if(catalogProgress.isNotEmpty)Text(catalogProgress),if(message.isNotEmpty)Padding(padding:const EdgeInsets.only(top:12),child:Text(message,style:TextStyle(color:Theme.of(context).colorScheme.error))),const SizedBox(height:20),const Text('Solo red local de confianza. No abras el puerto en el router.'),
  ]):Column(children:[
   if(epgSyncing)const LinearProgressIndicator(),if(epgStatus.isNotEmpty)Padding(padding:const EdgeInsets.symmetric(horizontal:12,vertical:2),child:Text(epgStatus,style:const TextStyle(fontSize:12))),
   if(busy)const LinearProgressIndicator(),if(catalogProgress.isNotEmpty)Text(catalogProgress),if(message.isNotEmpty)Padding(padding:const EdgeInsets.all(8),child:Text(message)),
   if(tab==0)...[
    panel([
     searchBox(search,'Buscar canales…',onChanged:(_)=>setState((){})),
     const SizedBox(height:8),
     SizedBox(width:double.infinity,child:SegmentedButton<bool>(
      segments:const [ButtonSegment(value:true,icon:Icon(Icons.star_outline),label:Text('Favoritos')),ButtonSegment(value:false,icon:Icon(Icons.list),label:Text('Todos'))],
      selected:{favorites},showSelectedIcon:false,
      style:ButtonStyle(visualDensity:VisualDensity.compact,backgroundColor:WidgetStateProperty.resolveWith((states)=>states.contains(WidgetState.selected)?accent.withValues(alpha:.17):colors.surfaceContainerHigh),foregroundColor:WidgetStateProperty.resolveWith((states)=>states.contains(WidgetState.selected)?accent:colors.onSurfaceVariant),side:WidgetStatePropertyAll(BorderSide(color:colors.outlineVariant.withValues(alpha:.35)))),
      onSelectionChanged:(v){if(v.first!=favorites)setState((){favorites=v.first;source=null;group=null;});},
     )),
     if(!favorites)...[
      const SizedBox(height:8),
      filter(Icons.layers_outlined,DropdownButton<String>(isExpanded:true,value:sources.containsKey(source)?source:null,hint:const Text('Todas las listas'),items:[const DropdownMenuItem<String>(value:null,child:Text('Todas las listas')),for(final e in sources.entries)DropdownMenuItem(value:e.key,child:Text(e.value,overflow:TextOverflow.ellipsis))],onChanged:(v)=>setState((){source=v;group=null;}))),
      const SizedBox(height:6),
      filter(Icons.folder_outlined,DropdownButton<String>(isExpanded:true,value:groups.containsKey(group)?group:null,hint:const Text('Todos los grupos'),items:[const DropdownMenuItem<String>(value:null,child:Text('Todos los grupos')),for(final e in groups.entries)DropdownMenuItem(value:e.key,child:Text(e.value,overflow:TextOverflow.ellipsis))],onChanged:(v)=>setState(()=>group=v))),
     ],
    ]),
    Expanded(child:Container(margin:const EdgeInsets.fromLTRB(12,0,12,6),decoration:BoxDecoration(color:colors.surfaceContainer,borderRadius:BorderRadius.circular(16)),clipBehavior:Clip.antiAlias,child:ListView.separated(itemCount:visible.length,separatorBuilder:(_,__)=>Divider(height:1,indent:68,endIndent:12,color:colors.outlineVariant.withValues(alpha:.4)),itemBuilder:(_,i){final c=visible[i];return ListTile(contentPadding:const EdgeInsets.symmetric(horizontal:10),leading:logo(c),title:Text(c['name']?.toString()??'',style:theme.textTheme.titleSmall?.copyWith(fontWeight:FontWeight.w600)),subtitle:channelSubtitle(c),trailing:IconButton(icon:Icon(Icons.chevron_right,size:36,color:colors.onSurfaceVariant),tooltip:'Abrir EPG',onPressed:()=>guide(c)),onTap:offline&&(c['offlineSources'] as List? ?? []).isEmpty?null:()=>playChannel(visible,i));}))),
   ]else if(tab==2)...[
    panel([searchBox(programmeSearch,'Buscar programas EPG',onSubmitted:(_)=>findProgrammes(),suffix:IconButton(onPressed:busy?null:findProgrammes,icon:const Icon(Icons.search,color:accent)))]),
    Expanded(child:ListView.builder(itemCount:programmes.length,itemBuilder:(_,i){final p=programmes[i];return Card(margin:const EdgeInsets.fromLTRB(12,3,12,3),color:colors.surfaceContainer,shape:RoundedRectangleBorder(borderRadius:BorderRadius.circular(14)),child:ExpansionTile(leading:logo(p),title:EpgColorText((p['coloredTitle']??p['title']??'').toString()),subtitle:Text('${p['name']} · ${time(p['start'])}'),children:[ProgrammeDetails(programme:p),if(!offline)RecordingControl(client:api!,programme:p,channel:p['channel'].toString())]));})),
   ]else...[
    panel([Row(children:[const Icon(Icons.video_library_outlined,color:accent),const SizedBox(width:10),Expanded(child:Text('Grabaciones',style:theme.textTheme.titleMedium?.copyWith(fontWeight:FontWeight.w600))),TextButton.icon(onPressed:busy?null:loadRecordings,icon:const Icon(Icons.refresh),label:const Text('Actualizar'))])]),
    Expanded(child:ListView.builder(itemCount:recordings.length,itemBuilder:(_,i){final r=recordings[i];return Card(key:ValueKey(r['id']),margin:const EdgeInsets.fromLTRB(12,3,12,3),color:colors.surfaceContainer,clipBehavior:Clip.antiAlias,shape:RoundedRectangleBorder(borderRadius:BorderRadius.circular(14)),child:RecordingSwipeRow(recording:r,time:time(r['start']),onManage:()=>manageRecording(r),onDelete:()=>deleteRecording(r),onInfo:()=>recordingInfo(r)));})),
   ],
  ])),bottomNavigationBar:connected?NavigationBar(height:66,backgroundColor:colors.surfaceContainer,indicatorColor:accent.withValues(alpha:.18),selectedIndex:tab,onDestinationSelected:(v){if(offline&&v==1){ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:Text('Disponible cuando se conecte el Fire TV')));return;}setState(()=>tab=v);if(v==1)loadRecordings();},destinations:const [NavigationDestination(icon:Icon(Icons.tv_outlined),selectedIcon:Icon(Icons.tv,color:Colors.orangeAccent),label:'Canales y EPG'),NavigationDestination(icon:Icon(Icons.video_library_outlined),selectedIcon:Icon(Icons.video_library,color:Colors.orangeAccent),label:'Grabaciones'),NavigationDestination(icon:Icon(Icons.search),selectedIcon:Icon(Icons.search,color:Colors.orangeAccent),label:'Buscar EPG')]):null));
 }
}

class RemotePlayerPage extends StatefulWidget {
 const RemotePlayerPage({super.key,required this.client,required this.channels,required this.initial});
 final RemoteApi client;final List<Map<String,dynamic>> channels;final int initial;
 @override State<RemotePlayerPage> createState()=>_RemotePlayerPageState();
}
class _RemotePlayerPageState extends State<RemotePlayerPage> with WidgetsBindingObserver {
 late int index=widget.initial;
 Map<String,dynamic>? stream;
 Timer? timer,watchdog,sourceDeadline,noticeTimer;
 final attempted=<String>{};
 String sourceNotice="";
 bool sourceChanging=false;
 List<Map<String,dynamic>> sources=[];
 bool busy=false,closed=false,renewing=false,full=false,controlsVisible=true;
 bool? manualFull;
 Timer? rotationTimer;
 static const playerUi=MethodChannel('plezyvision.remote/player_ui');
 String message='';
 int generation=0;
 @override void initState(){
  super.initState();WidgetsBinding.instance.addObserver(this);
  playerUi.setMethodCallHandler((call)async{
   if(!mounted||closed)return;
   final args=call.arguments;
   if(args is! Map||args['lease']!=stream?['lease'])return;
   if(call.method=='controls')setState(()=>controlsVisible=args['visible']==true);
   if(call.method=='ready'){sourceDeadline?.cancel();}
   if(call.method=='buffering')armSourceDeadline();
   if(call.method=='failed')unawaited(nextSource());
  });
  unawaited(windowMode('sensor'));
  open(index);
 }
 Future<void> windowMode(String mode,{bool? immersive})async{
  try{await playerUi.invokeMethod<void>('window',{'mode':mode,'immersive':immersive??full});}catch(_){}
 }
 bool landscape(){
  final views=WidgetsBinding.instance.platformDispatcher.views;
  if(views.isEmpty)return false;
  final size=views.first.physicalSize;
  return size.width>size.height;
 }
 @override void didChangeMetrics(){
  if(!mounted||closed)return;
  WidgetsBinding.instance.addPostFrameCallback((_){
   if(!mounted||closed)return;
   final horizontal=landscape();
   if(manualFull!=null&&horizontal==manualFull){
    manualFull=null;rotationTimer?.cancel();
    unawaited(windowMode('sensor',immersive:horizontal));
   }
   final next=manualFull??horizontal;
   if(next!=full){setState((){full=next;controlsVisible=true;});unawaited(windowMode('keep'));}
  });
 }
 Future<void> release(Map<String,dynamic>? old)async{
  if(old==null)return;
  try{await widget.client.call('/v1/playback/release',data:{'lease':old['lease']}).timeout(const Duration(seconds:3));}catch(_){}
 }
 void clearTimers(){timer?.cancel();watchdog?.cancel();sourceDeadline?.cancel();noticeTimer?.cancel();}
 void armSourceDeadline(){
  sourceDeadline?.cancel();final value=stream;if(value==null||value["failover"]!=true)return;
  sourceDeadline=Timer(Duration(seconds:(value["timeout"] as num? ?? 10).toInt()),()=>unawaited(nextSource()));
 }
 Future<void> nextSource()async{
  final value=stream;if(value==null||closed||busy||sourceChanging)return;
  if(value["failover"]!=true){await stop("No se pudo reproducir el canal");return;}
  attempted.add(value["source"].toString());
  await open(index,continuing:true);
 }
 Future<void> chooseSource()async{
  final selected=await showDialog<String>(context:context,builder:(ctx)=>SimpleDialog(title:const Text("Fuente de reproducción"),children:[for(final s in sources)SimpleDialogOption(onPressed:()=>Navigator.pop(ctx,s["id"].toString()),child:Text(s["label"]?.toString()??"Fuente"))]));
  if(selected!=null&&mounted)await open(index,requested:selected);
 }
 void armWatchdog(){watchdog?.cancel();watchdog=Timer(const Duration(seconds:15),()=>stop('Se perdió la autorización de reproducción'));}
 Future<void> stop(String why)async{
  generation++;clearTimers();final old=stream;stream=null;
  if(mounted)setState((){busy=false;message=why;});
  await WidgetsBinding.instance.endOfFrame;
  await release(old);
 }
 Future<void> open(int next,{bool continuing=false,String? requested})async{
  if(busy||closed||next<0||next>=widget.channels.length)return;
  final epoch=++generation;clearTimers();final old=stream;
  if(!continuing){attempted.clear();sources=[];}
  sourceChanging=true;
  setState((){stream=null;busy=true;message='';sourceNotice='';index=next;controlsVisible=true;});
  await WidgetsBinding.instance.endOfFrame;
  await release(old);
  if(!mounted||closed||epoch!=generation)return;
  try{
   final value=await widget.client.call('/v1/playback',data:{'channel':widget.channels[next]['id'],'skip':attempted.toList(),if(requested!=null)'source':requested});
   if(!mounted||closed||epoch!=generation){await release(value);return;}
   setState((){
    stream=value;
    sources=(value['sources'] as List? ?? []).whereType<Map>().map((e)=>Map<String,dynamic>.from(e)).toList();
    if(continuing&&value['notice']==true)sourceNotice='Fuente: '+(value['sourceLabel']?.toString()??'');
   });
   if(sourceNotice.isNotEmpty)noticeTimer=Timer(const Duration(seconds:4),(){if(mounted)setState(()=>sourceNotice='');});
   armWatchdog();armSourceDeadline();
   timer=Timer.periodic(const Duration(seconds:5),(_)=>renew());
  }catch(e){if(mounted&&epoch==generation)setState(()=>message=e.toString().replaceFirst('Exception: ',''));}
  finally{if(mounted&&epoch==generation){sourceChanging=false;setState(()=>busy=false);}}
 }
 Future<void> renew()async{
  final current=stream;if(current==null||renewing)return;renewing=true;
  try{await widget.client.call('/v1/playback/renew',data:{'lease':current['lease']}).timeout(const Duration(seconds:5));if(mounted&&identical(stream,current))armWatchdog();}
  catch(_){if(mounted&&identical(stream,current))await stop('Reproducción detenida: conexión no disponible o reservada para grabaciones');}
  finally{renewing=false;}
 }
 Future<void> toggleFull()async{
  final next=!full;
  rotationTimer?.cancel();
  setState((){full=next;manualFull=next;controlsVisible=true;});
  await windowMode(next?'landscape':'portrait');
  if(!mounted||closed)return;
  rotationTimer=Timer(const Duration(milliseconds:1800),(){
   if(!mounted||closed)return;
   if(landscape()==next){manualFull=null;unawaited(windowMode('sensor'));}
   // If the device ignores forced orientation, retain the requested full-screen layout.
  });
 }
 @override void didChangeAppLifecycleState(AppLifecycleState state){
  if(state==AppLifecycleState.paused||state==AppLifecycleState.detached||state==AppLifecycleState.hidden){unawaited(stop('Reproducción pausada al salir de la aplicación'));}
 }
 @override void dispose(){
  closed=true;generation++;WidgetsBinding.instance.removeObserver(this);clearTimers();unawaited(release(stream));
  rotationTimer?.cancel();playerUi.setMethodCallHandler(null);
  unawaited(windowMode('portrait',immersive:false));super.dispose();
 }
 @override Widget build(BuildContext context){
  final c=widget.channels[index],data=stream;
  final video=data==null?Center(child:busy?const CircularProgressIndicator():Padding(padding:const EdgeInsets.all(20),child:Text(message.isEmpty?'Sin reproducción':message,textAlign:TextAlign.center))):AndroidView(key:ValueKey(data['lease']),viewType:'vision-remote-player',creationParams:{...data,'secret':widget.client.secret},creationParamsCodec:const StandardMessageCodec());
  final controls=Row(mainAxisAlignment:MainAxisAlignment.spaceEvenly,children:[
   IconButton(onPressed:busy||index==0?null:()=>open(index-1),icon:const Icon(Icons.skip_previous),tooltip:'Canal anterior'),
   if(data==null&&!busy)IconButton(onPressed:()=>open(index),icon:const Icon(Icons.refresh),tooltip:'Reintentar'),
   Flexible(child:Text(c['name']?.toString()??'',maxLines:1,overflow:TextOverflow.ellipsis)),
   IconButton(onPressed:busy||index+1>=widget.channels.length?null:()=>open(index+1),icon:const Icon(Icons.skip_next),tooltip:'Canal siguiente'),
   if(sources.length>1)IconButton(onPressed:busy?null:chooseSource,icon:const Icon(Icons.swap_horiz),tooltip:'Cambiar fuente'),
   IconButton(onPressed:toggleFull,icon:Icon(full?Icons.fullscreen_exit:Icons.fullscreen),tooltip:'Pantalla completa'),
  ]);
  final safe=MediaQuery.of(context).viewPadding;
  return PopScope(canPop:!full,onPopInvokedWithResult:(didPop,_) {if(!didPop&&full)unawaited(toggleFull());},
   child:Scaffold(backgroundColor:Colors.black,body:LayoutBuilder(builder:(context,box){
    final videoTop=full?0.0:safe.top+56.0;
    final videoHeight=full?box.maxHeight:box.maxWidth*9/16;
    // Keep the AndroidView at the same element position across rotation and resizing.
    return Stack(fit:StackFit.expand,children:[
     Positioned(key:const ValueKey('video-surface'),left:0,right:0,top:videoTop,height:videoHeight,child:video),
     if(!full)Positioned(top:safe.top,left:0,right:0,height:56,child:Row(children:[IconButton(onPressed:()=>Navigator.pop(context),icon:const Icon(Icons.arrow_back)),Expanded(child:Text(c['name']?.toString()??'TV en vivo',maxLines:1,overflow:TextOverflow.ellipsis))])),
     if(!full)Positioned(top:videoTop+videoHeight,left:0,right:0,child:Column(children:[controls,Padding(padding:const EdgeInsets.all(12),child:Text('${c['source']} · ${c['group']}'))])),
     if(sourceNotice.isNotEmpty)Positioned(left:12,right:12,bottom:24,child:IgnorePointer(child:Center(child:Material(color:Colors.black87,child:Padding(padding:const EdgeInsets.all(8),child:Text(sourceNotice)))))),
     if(full&&(controlsVisible||data==null))Positioned(top:safe.top+4,left:safe.left+8,right:safe.right+8,child:Material(color:Colors.black54,borderRadius:BorderRadius.circular(12),child:Row(children:[
      IconButton(onPressed:(){toggleFull();},icon:const Icon(Icons.arrow_back),tooltip:'Salir de pantalla completa'),
      Expanded(child:controls),
     ]))),
    ]);
   })));
 }
}

class RemoteSettingsPage extends StatelessWidget{
 const RemoteSettingsPage({super.key,required this.offline,required this.server,required this.channelCount,required this.epgSyncing,required this.lastCopy});
 final bool offline,epgSyncing;
 final String server,lastCopy;
 final int channelCount;
 @override Widget build(BuildContext context){
  final theme=Theme.of(context),colors=theme.colorScheme;
  final accent=Colors.orangeAccent;
  Widget section(String title,List<Widget> tiles)=>Padding(
   padding:const EdgeInsets.only(bottom:18),
   child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
    Padding(padding:const EdgeInsets.fromLTRB(5,0,5,8),child:Text(title,style:theme.textTheme.labelLarge?.copyWith(color:accent,fontWeight:FontWeight.w700,letterSpacing:.7))),
    Card(margin:EdgeInsets.zero,color:colors.surfaceContainer,clipBehavior:Clip.antiAlias,shape:RoundedRectangleBorder(borderRadius:BorderRadius.circular(16)),child:Column(children:[
     for(var i=0;i<tiles.length;i++)...[if(i>0)const Divider(height:1,indent:64,endIndent:16),tiles[i]],
    ])),
   ]),
  );
  Widget tile(int action,IconData icon,String title,String subtitle,{bool? selected,bool enabled=true,bool danger=false}){
   final tint=danger?colors.error:selected==true?Colors.greenAccent:accent;
   return ListTile(
    enabled:enabled,
    contentPadding:const EdgeInsets.symmetric(horizontal:14,vertical:5),
    leading:Container(width:40,height:40,decoration:BoxDecoration(color:tint.withValues(alpha:.12),borderRadius:BorderRadius.circular(12)),child:Icon(icon,color:tint,size:23)),
    title:Text(title,style:theme.textTheme.titleSmall?.copyWith(color:danger?colors.error:null,fontWeight:FontWeight.w600)),
    subtitle:Text(subtitle,style:theme.textTheme.bodySmall?.copyWith(color:colors.onSurfaceVariant)),
    trailing:selected==null?Icon(Icons.chevron_right,color:colors.onSurfaceVariant):Icon(selected?Icons.check_circle:Icons.radio_button_unchecked,color:selected?Colors.greenAccent:colors.onSurfaceVariant),
    onTap:enabled?()=>Navigator.pop(context,action):null,
   );
  }
  final statusColor=offline?accent:Colors.greenAccent;
  return Scaffold(
   appBar:AppBar(title:const Text('Ajustes'),centerTitle:false),
   body:SafeArea(child:ListView(padding:const EdgeInsets.fromLTRB(16,8,16,24),children:[
    Container(padding:const EdgeInsets.all(18),margin:const EdgeInsets.only(bottom:22),decoration:BoxDecoration(
     gradient:LinearGradient(colors:[accent.withValues(alpha:.12),colors.surfaceContainerHigh],begin:Alignment.topLeft,end:Alignment.bottomRight),
     borderRadius:BorderRadius.circular(20),border:Border.all(color:accent.withValues(alpha:.22)),
    ),child:Row(children:[
     Container(width:56,height:56,decoration:BoxDecoration(color:statusColor.withValues(alpha:.13),borderRadius:BorderRadius.circular(16)),child:Icon(offline?Icons.smartphone:Icons.tv,size:32,color:statusColor)),
     const SizedBox(width:14),
     Expanded(child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
      Text('PlezyVision Remote',style:theme.textTheme.titleMedium?.copyWith(fontWeight:FontWeight.bold)),
      const SizedBox(height:5),Row(children:[Icon(Icons.circle,size:8,color:statusColor),const SizedBox(width:6),Expanded(child:Text(offline?'Modo autónomo':'Conectado al Fire TV',style:TextStyle(color:statusColor,fontWeight:FontWeight.w500)))]),
      const SizedBox(height:4),Text(offline?'$channelCount canales en copia local':'$server · $channelCount canales',style:theme.textTheme.bodySmall?.copyWith(color:colors.onSurfaceVariant)),
      if(lastCopy.isNotEmpty)Text('Copia local: $lastCopy',style:theme.textTheme.bodySmall?.copyWith(color:colors.onSurfaceVariant)),
     ])),
    ])),
    section('MODO DE FUNCIONAMIENTO',[
     tile(0,Icons.wifi,'Conectado al servidor','Acceso al servidor y gestión de grabaciones',selected:!offline),
     tile(1,Icons.smartphone,'Autónomo','Reproducción directa desde el móvil',selected:offline),
    ]),
    section('CANALES Y PROGRAMACIÓN',[
     tile(5,Icons.sync,'Sincronizar canales','Actualizar catálogo y favoritos',enabled:!offline),
     tile(2,Icons.calendar_month_outlined,'Actualizar EPG',epgSyncing?'Actualización en curso':'Actualizar programación televisiva',enabled:!epgSyncing),
    ]),
    section('SERVIDOR',[
     tile(6,Icons.swap_horiz,'Cambiar servidor','Configurar otra conexión'),
     tile(7,Icons.link_off,'Desvincular servidor','Eliminar emparejamiento y catálogo local',danger:true),
    ]),
    section('DIAGNÓSTICO',[
     tile(3,Icons.fact_check_outlined,'Diagnóstico EPG','Estado y detalles de las fuentes'),
     tile(4,Icons.monitor_heart_outlined,'Diagnóstico de conexión','Consultar incidencias de comunicación'),
    ]),
    Center(child:Text('PlezyVision Remote · Guatifo',style:theme.textTheme.bodySmall?.copyWith(color:colors.onSurfaceVariant))),
   ])),
  );
 }
}

class GuidePage extends StatefulWidget{
 const GuidePage({super.key,required this.client,required this.channel});
 final RemoteApi client;final Map<String,dynamic> channel;
 @override State<GuidePage> createState()=>_GuidePageState();
}
class _GuidePageState extends State<GuidePage>{
 List<Map<String,dynamic>> items=[];bool busy=true;String message='';
 @override void initState(){super.initState();load();}
 Future<void> load()async{
  try{final r=await widget.client.call('/v1/guide',query:{'channel':widget.channel['id'].toString()});if(mounted)setState(()=>items=(r['items'] as List).map((e)=>Map<String,dynamic>.from(e as Map)).toList());}
  catch(e){if(mounted)setState(()=>message=e.toString());}finally{if(mounted)setState(()=>busy=false);}
 }
 String time(dynamic ms){final d=DateTime.fromMillisecondsSinceEpoch((ms as num).toInt());return '${d.day}/${d.month} ${d.hour.toString().padLeft(2,'0')}:${d.minute.toString().padLeft(2,'0')}';}
 Future<void> record(Map<String,dynamic> p)async{
  final ok=await showDialog<bool>(context:context,builder:(ctx)=>AlertDialog(title:const Text('Programar grabación'),content:Text('${p['title']}\n${time(p['start'])}'),actions:[TextButton(onPressed:()=>Navigator.pop(ctx,false),child:const Text('Cancelar')),FilledButton(onPressed:()=>Navigator.pop(ctx,true),child:const Text('Grabar'))]));
  if(ok!=true||!mounted)return;
  setState(()=>busy=true);
  try{await widget.client.call('/v1/schedule',data:{'channel':widget.channel['id'],'start':p['start'],'stop':p['stop']});if(mounted)ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:Text('Grabación confirmada por el Fire TV')));}
  catch(e){if(mounted)ScaffoldMessenger.of(context).showSnackBar(SnackBar(content:Text(e.toString().replaceFirst('Exception: ',''))));}finally{if(mounted)setState(()=>busy=false);}
 }
 DateTime? programmeDate(dynamic ms)=>ms is num?DateTime.fromMillisecondsSinceEpoch(ms.toInt()):null;
 DateTime dayOf(DateTime d)=>DateTime(d.year,d.month,d.day);
 String hourOf(dynamic ms){final d=programmeDate(ms);return d==null?'–': '${d.hour.toString().padLeft(2,'0')}:${d.minute.toString().padLeft(2,'0')}';}
 String dayLabel(DateTime? day,DateTime now){
  if(day==null)return 'Sin fecha';
  final today=dayOf(now),tomorrow=DateTime(now.year,now.month,now.day+1);
  if(day==today)return 'Hoy';
  if(day==tomorrow)return 'Mañana';
  const weekdays=['Lunes','Martes','Miércoles','Jueves','Viernes','Sábado','Domingo'];
  const months=['enero','febrero','marzo','abril','mayo','junio','julio','agosto','septiembre','octubre','noviembre','diciembre'];
  return '${weekdays[day.weekday-1]}, ${day.day} de ${months[day.month-1]}${day.year==now.year?'':' de ${day.year}'}';
 }
 @override Widget build(BuildContext context){
  final now=DateTime.now();
  final sorted=List<Map<String,dynamic>>.of(items)..sort((a,b)=>(a['start'] as num? ?? 0).compareTo(b['start'] as num? ?? 0));
  final groups=<DateTime?,List<Map<String,dynamic>>>{};
  for(final p in sorted){
   final start=programmeDate(p['start']),stop=programmeDate(p['stop']);
   final day=start==null?null:dayOf(start.isBefore(now)&&stop!=null&&stop.isAfter(now)?now:start);
   groups.putIfAbsent(day,()=>[]).add(p);
  }
  final rows=<Widget>[];
  for(final entry in groups.entries){
   rows.add(Container(margin:const EdgeInsets.fromLTRB(12,10,12,4),padding:const EdgeInsets.symmetric(horizontal:12,vertical:8),decoration:BoxDecoration(color:Theme.of(context).colorScheme.surfaceContainerHigh,borderRadius:BorderRadius.circular(10)),child:Row(children:[const Icon(Icons.calendar_today_outlined,size:16,color:Colors.orangeAccent),const SizedBox(width:8),Expanded(child:Text(dayLabel(entry.key,now),style:Theme.of(context).textTheme.titleSmall?.copyWith(color:Colors.orangeAccent,fontWeight:FontWeight.bold)))])));
   for(final p in entry.value){
    rows.add(Card(margin:const EdgeInsets.fromLTRB(12,2,12,2),color:Theme.of(context).colorScheme.surfaceContainer,shape:RoundedRectangleBorder(borderRadius:BorderRadius.circular(10)),child:ExpansionTile(
     key:PageStorageKey(jsonEncode([p['start'],p['stop'],p['title']])),
     tilePadding:const EdgeInsets.symmetric(horizontal:16),
     title:Row(crossAxisAlignment:CrossAxisAlignment.start,children:[
      SizedBox(width:52,child:Text(hourOf(p['start']),style:Theme.of(context).textTheme.bodyMedium?.copyWith(color:Theme.of(context).colorScheme.onSurfaceVariant))),
      const SizedBox(width:8),
      Expanded(child:EpgColorText((p['coloredTitle']??p['title']??'').toString())),
     ]),
     children:[ProgrammeDetails(programme:p),if(widget.client is! OfflineRemoteApi)RecordingControl(client:widget.client,programme:p,channel:widget.channel['id'].toString())],
    )));
   }
  }
  final url=widget.channel['logo']?.toString()??'';
  return Scaffold(appBar:AppBar(toolbarHeight:88,title:Row(children:[
   SizedBox(width:116,height:68,child:url.startsWith('http://')||url.startsWith('https://')?Image.network(url,fit:BoxFit.contain,errorBuilder:(_,__,___)=>const Icon(Icons.tv,size:44)):const Icon(Icons.tv,size:44)),
   const SizedBox(width:12),Expanded(child:Text(widget.channel['name']?.toString()??'EPG',style:Theme.of(context).textTheme.titleSmall,maxLines:2,overflow:TextOverflow.ellipsis)),
  ])),body:Column(children:[
   if(busy)const LinearProgressIndicator(),
   if(message.isNotEmpty)Text(message),
   if(!busy&&items.isEmpty)const Padding(padding:EdgeInsets.all(24),child:Text('No hay programación disponible.')),
   Expanded(child:ListView.builder(itemCount:rows.length,itemBuilder:(_,i)=>rows[i])),
  ]));
 }
}

class ScanPage extends StatefulWidget{const ScanPage({super.key});@override State<ScanPage> createState()=>_ScanPageState();}
class _ScanPageState extends State<ScanPage>{bool done=false;@override Widget build(BuildContext context)=>Scaffold(appBar:AppBar(title:const Text('Escanear QR')),body:MobileScanner(onDetect:(capture){if(done)return;for(final code in capture.barcodes){final raw=code.rawValue;if(raw!=null){done=true;Navigator.pop(context,raw);break;}}}));}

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
class ProgrammeDetails extends StatelessWidget{
 const ProgrammeDetails({super.key,required this.programme});
 final Map<String,dynamic> programme;
 @override Widget build(BuildContext context){
  final p=programme,poster=(programme['poster']??'').toString();
  final uri=Uri.tryParse(poster);
  final valid=uri!=null&&['http','https'].contains(uri.scheme)&&uri.host.isNotEmpty;
  final year=p['year']?.toString()??'';
  final subtitle=(p['subtitle']??'').toString();
  return Padding(padding:const EdgeInsets.all(14),child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
   if(valid)Center(child:Padding(padding:const EdgeInsets.only(bottom:14),child:ClipRRect(borderRadius:BorderRadius.circular(10),child:Image.network(poster,width:150,height:225,fit:BoxFit.contain,errorBuilder:(_,__,___)=>const SizedBox.shrink())))),
   if(year.isNotEmpty)Padding(padding:const EdgeInsets.only(bottom:6),child:Text(year,style:Theme.of(context).textTheme.labelLarge)),
   if(subtitle.isNotEmpty)Padding(padding:const EdgeInsets.only(bottom:6),child:EpgColorText(subtitle,style:const TextStyle(fontWeight:FontWeight.bold))),
   EpgColorText((p['coloredDescription']??p['description']??'').toString()),
   if(p['source']!=null)Padding(padding:const EdgeInsets.only(top:10),child:Text('${p['source']} · ${p['group']??''}',style:Theme.of(context).textTheme.bodySmall)),
  ]));
 }
}

class RecordingStatus extends StatelessWidget{
 const RecordingStatus({super.key,required this.state});
 final String state;
 @override Widget build(BuildContext context){
  final label=switch(state){'scheduled'=>'Programada','recording'=>'Grabando','stopping'=>'Deteniendo','completed'=>'Grabada','finished'=>'Grabada','failed'=>'Error','stopped'=>'Detenida',_=>state};
  final color=switch(state){'scheduled'=>Colors.amber,'recording'||'stopping'=>Colors.redAccent,'completed'||'finished'=>Colors.greenAccent,_=>Colors.grey};
  return Row(mainAxisSize:MainAxisSize.min,children:[Icon(state=='scheduled'?Icons.schedule:state=='recording'?Icons.fiber_manual_record:state=='stopping'?Icons.stop:Icons.info_outline,color:color,size:18),const SizedBox(width:5),Text(label,style:TextStyle(color:color))]);
 }
}
class RecordingControl extends StatefulWidget{
 const RecordingControl({super.key,required this.client,required this.programme,required this.channel});
 final RemoteApi client;final Map<String,dynamic> programme;final String channel;
 @override State<RecordingControl> createState()=>_RecordingControlState();
}
class _RecordingControlState extends State<RecordingControl>{
 Timer? timer;Map<String,dynamic>? job;bool busy=false,loaded=false,refreshing=false;String? failure;
 @override void initState(){super.initState();refresh();timer=Timer.periodic(const Duration(seconds:5),(_)=>refresh());}
 @override void dispose(){timer?.cancel();super.dispose();}
 @override void didUpdateWidget(covariant RecordingControl old){super.didUpdateWidget(old);if(old.channel!=widget.channel||old.programme['start']!=widget.programme['start']){job=null;loaded=false;refresh();}}
 Future<void> refresh()async{
  if(refreshing)return;refreshing=true;
  try{final response=await widget.client.call('/v1/recordings');final matches=(response['items'] as List? ?? []).whereType<Map>().where((r)=>r['channel']==widget.channel&&r['programmeStart']==widget.programme['start']).map((r)=>Map<String,dynamic>.from(r)).toList();
   final active=matches.where((r)=>['scheduled','recording','stopping'].contains(r['state'])).toList();
   if(mounted)setState((){job=active.isNotEmpty?active.last:matches.isNotEmpty?matches.last:null;loaded=true;failure=null;});
  }catch(e){if(mounted)setState(()=>failure=e.toString().replaceFirst('Exception: ',''));}finally{refreshing=false;}
 }
 Future<void> act()async{
  final state=job?['state'];final active=['scheduled','recording'].contains(state);final label=state=='scheduled'?'Cancelar':state=='recording'?'Detener':'Grabar';
  final ok=await showDialog<bool>(context:context,builder:(ctx)=>AlertDialog(title:Text('$label grabación'),content:Text(widget.programme['title']?.toString()??''),actions:[TextButton(onPressed:()=>Navigator.pop(ctx,false),child:const Text('Volver')),FilledButton(onPressed:()=>Navigator.pop(ctx,true),child:Text(label))]));
  if(ok!=true||!mounted)return;setState(()=>busy=true);
  try{if(active){await widget.client.call('/v1/cancel',data:{'id':job!['id']});}else{await widget.client.call('/v1/schedule',data:{'channel':widget.channel,'start':widget.programme['start'],'stop':widget.programme['stop']});}
   await refresh();
  }catch(e){if(mounted)ScaffoldMessenger.of(context).showSnackBar(SnackBar(content:Text(e.toString().replaceFirst('Exception: ',''))));}finally{if(mounted)setState(()=>busy=false);}
 }
 @override Widget build(BuildContext context){
  final state=job?['state']?.toString()??'';
  final active=['scheduled','recording','stopping'].contains(state);
  final finished=['completed','finished'].contains(state);
  if(!loaded)return Padding(padding:const EdgeInsets.all(8),child:failure==null?const LinearProgressIndicator():TextButton(onPressed:refresh,child:const Text('Reintentar estado de grabación')));
  return Padding(padding:const EdgeInsets.all(8),child:Column(children:[
   if(state.isNotEmpty)RecordingStatus(state:state),
   if(active||(!finished&&widget.programme['recordable']==true))FilledButton.icon(onPressed:busy||state=='stopping'?null:act,icon:Icon(active?Icons.stop:Icons.fiber_manual_record),label:Text(state=='scheduled'?'Cancelar':state=='recording'?'Detener':state=='stopping'?'Deteniendo':'Grabar')),
  ]));
 }
}

class RecordingSwipeRow extends StatefulWidget{
 const RecordingSwipeRow({super.key,required this.recording,required this.time,required this.onManage,required this.onDelete,required this.onInfo});
 final Map<String,dynamic> recording;final String time;final VoidCallback onManage,onDelete,onInfo;
 @override State<RecordingSwipeRow> createState()=>_RecordingSwipeRowState();
}
class _RecordingSwipeRowState extends State<RecordingSwipeRow>{
 double offset=0;
 @override Widget build(BuildContext context){
  final r=widget.recording,state=r['state']?.toString()??'';
  final active=['scheduled','recording','stopping'].contains(state);
  final actions=<({IconData icon,String label,Color color,VoidCallback? action})>[
   if(active)(icon:state=='scheduled'?Icons.event_busy:Icons.stop,label:state=='scheduled'?'Cancelar':'Detener',color:Colors.red.shade700,action:state=='stopping'?null:widget.onManage),
   if(!active)(icon:Icons.play_arrow,label:'Reproducir',color:Colors.grey.shade800,action:null),
   (icon:Icons.info_outline,label:'Información',color:Colors.blueGrey.shade700,action:widget.onInfo),
   if(!active)(icon:Icons.delete_outline,label:'Eliminar',color:Colors.red.shade700,action:widget.onDelete),
  ];
  return LayoutBuilder(builder:(context,constraints){
   final width=(actions.length*88.0).clamp(0.0,constraints.maxWidth*0.86).toDouble();
   final shown=offset.clamp(0.0,width).toDouble();
   return ClipRect(child:GestureDetector(
    onHorizontalDragUpdate:(d)=>setState(()=>offset=(offset-d.delta.dx).clamp(0.0,width).toDouble()),
    onHorizontalDragEnd:(d)=>setState(()=>offset=d.primaryVelocity!=null&&d.primaryVelocity! < -200?width:d.primaryVelocity!=null&&d.primaryVelocity! > 200?0:shown>width/2?width:0),
    child:Stack(children:[
     Positioned.fill(
       child: Align(
         alignment: Alignment.centerRight,
         child: SizedBox(
           width: width,
           child: Row(
             children: [
               for (final a in actions)
                 Expanded(
                   child: Material(
                     color: a.color,
                     child: InkWell(
                       onTap: a.action == null ? null : () {
                         setState(() => offset = 0);
                         a.action!();
                       },
                       child: Center(
                         child: Column(
                           mainAxisSize: MainAxisSize.min,
                           children: [
                             Icon(a.icon, color: a.action == null ? Colors.white38 : Colors.white),
                             Text(a.label, style: TextStyle(fontSize: 11, color: a.action == null ? Colors.white38 : Colors.white), textAlign: TextAlign.center),
                           ],
                         ),
                       ),
                     ),
                   ),
                 ),
             ],
           ),
         ),
       ),
     ),
     Transform.translate(offset:Offset(-shown,0),child:Material(color:Theme.of(context).colorScheme.surfaceContainer,child:ListTile(leading:const Icon(Icons.fiber_manual_record,color:Colors.redAccent),title:Text(r['title']?.toString()??''),subtitle:Text('${r['name']} · ${widget.time}'),trailing:RecordingStatus(state:state),onTap:()=>setState(()=>offset=shown>0?0:width)))),
    ]),
   ));
  });
 }
}
