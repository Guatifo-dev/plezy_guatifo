import 'dart:convert';
import 'dart:math';
import 'package:crypto/crypto.dart';
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

void main()=>runApp(const RemoteApp());
class RemoteApp extends StatelessWidget{
 const RemoteApp({super.key});
 @override Widget build(BuildContext context)=>MaterialApp(title:'PlezyVision Remote',debugShowCheckedModeBanner:false,theme:ThemeData.dark(useMaterial3:true).copyWith(colorScheme:ColorScheme.fromSeed(seedColor:Colors.deepOrange,brightness:Brightness.dark)),home:const RemoteHome());
}
class RemoteApi{
 RemoteApi(this.host,this.secret);
 final String host,secret;
 String mac(String value)=>Hmac(sha256,utf8.encode(secret)).convert(utf8.encode(value)).toString();
 Future<Map<String,dynamic>> call(String path,{Map<String,String>? query,Map<String,dynamic>? data})async{
  final uri=Uri.http('$host:8765',path,query);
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
class RemoteHome extends StatefulWidget{
 const RemoteHome({super.key});
 @override State<RemoteHome> createState()=>_RemoteHomeState();
}
class _RemoteHomeState extends State<RemoteHome>{
 final host=TextEditingController(),secret=TextEditingController(),search=TextEditingController();
 RemoteApi? api;
 bool busy=false,hide=true,favorites=false;
 int tab=0;
 String message='';String? group;
 List<Map<String,dynamic>> channels=[],recordings=[];
 List<Map<String,dynamic>> rows(dynamic value)=>(value as List? ?? []).map((e)=>Map<String,dynamic>.from(e as Map)).toList();
 @override void initState(){super.initState();SharedPreferences.getInstance().then((p){if(!mounted)return;host.text=p.getString('host')??'';});}
 @override void dispose(){host.dispose();secret.dispose();search.dispose();super.dispose();}
 String error(Object e)=>e.toString().replaceFirst('Exception: ','');
 Future<void> connect()async{
  final ip=host.text.trim(),key=secret.text.trim().toLowerCase();
  final parts=ip.split('.').map(int.tryParse).toList();
  if(parts.length!=4||parts.any((p)=>p==null||p<0||p>255)||!(parts[0]==10||parts[0]==192&&parts[1]==168||parts[0]==172&&(parts[1]??0)>=16&&(parts[1]??0)<=31)||!RegExp(r'^[a-f0-9]{32}$').hasMatch(key)){setState(()=>message='Introduce la IP local y la clave de 32 caracteres que muestra el Fire TV.');return;}
  setState((){busy=true;message='';});
  try{
   final client=RemoteApi(ip,key);
   await client.call('/v1/status');
   final result=<Map<String,dynamic>>[];
   for(var offset=0;;offset+=200){
    final response=await client.call('/v1/channels',query:{'offset':'$offset'});
    final page=rows(response['items']);result.addAll(page);
    if(page.isEmpty||result.length>=(response['total'] as num))break;
   }
   final prefs=await SharedPreferences.getInstance();await prefs.setString('host',ip);
   if(mounted)setState((){api=client;channels=result;tab=0;group=null;favorites=false;});
  }catch(e){if(mounted)setState(()=>message=error(e));}
  finally{if(mounted)setState(()=>busy=false);}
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
 @override Widget build(BuildContext context){
  final connected=api!=null;
  final groups=channels.map((c)=>c['group']?.toString()??'').toSet().toList()..sort();
  final visible=channels.where((c)=>(!favorites||c['favorite']==true)&&(group==null||group==c['group'])&&('${c['name']} ${c['source']}'.toLowerCase().contains(search.text.toLowerCase()))).toList();
  return Scaffold(appBar:AppBar(title:const Text('PlezyVision Remote'),actions:[if(connected)IconButton(icon:const Icon(Icons.link_off),tooltip:'Desconectar',onPressed:()=>setState((){api=null;channels=[];recordings=[];secret.clear();message='';}))]),body:SafeArea(child:!connected?ListView(padding:const EdgeInsets.all(24),children:[
   const Icon(Icons.tv,size:72,color:Colors.deepOrangeAccent),const SizedBox(height:20),Text('Conectar con tu Fire TV',style:Theme.of(context).textTheme.headlineSmall),const SizedBox(height:12),const Text('En TV en vivo → Ajustes IPTV → Grabaciones → PlezyVision Remote, activa el servidor. Mantén IPTV abierto durante esta primera prueba.'),const SizedBox(height:20),
   TextField(controller:host,decoration:const InputDecoration(labelText:'IP del Fire TV',hintText:'192.168.1.20',border:OutlineInputBorder()),keyboardType:TextInputType.number),const SizedBox(height:12),
   TextField(controller:secret,obscureText:hide,autocorrect:false,enableSuggestions:false,decoration:InputDecoration(labelText:'Clave de emparejamiento',border:const OutlineInputBorder(),suffixIcon:IconButton(onPressed:()=>setState(()=>hide=!hide),icon:Icon(hide?Icons.visibility:Icons.visibility_off)))),const SizedBox(height:16),
   FilledButton.icon(onPressed:busy?null:connect,icon:const Icon(Icons.link),label:const Text('Conectar')),if(busy)const LinearProgressIndicator(),if(message.isNotEmpty)Padding(padding:const EdgeInsets.only(top:12),child:Text(message,style:TextStyle(color:Theme.of(context).colorScheme.error))),const SizedBox(height:20),const Text('Versión experimental · Solo red local de confianza. No abras el puerto en el router.'),
  ]):Column(children:[
   ListTile(leading:const Icon(Icons.tv,color:Colors.greenAccent),title:Text('Fire TV · ${host.text}'),subtitle:Text('${channels.length} canales disponibles')),
   if(busy)const LinearProgressIndicator(),if(message.isNotEmpty)Padding(padding:const EdgeInsets.all(8),child:Text(message)),
   if(tab==0)...[
    Padding(padding:const EdgeInsets.all(12),child:TextField(controller:search,onChanged:(_)=>setState((){}),decoration:const InputDecoration(prefixIcon:Icon(Icons.search),labelText:'Buscar canales',border:OutlineInputBorder()))),
    Padding(padding:const EdgeInsets.symmetric(horizontal:12),child:Row(children:[FilterChip(label:const Text('Favoritos'),selected:favorites,onSelected:(v)=>setState(()=>favorites=v)),const SizedBox(width:8),Expanded(child:DropdownButton<String>(isExpanded:true,value:group, hint:const Text('Todos los grupos'),items:[const DropdownMenuItem<String>(value:null,child:Text('Todos los grupos')),for(final g in groups)DropdownMenuItem(value:g,child:Text(g,overflow:TextOverflow.ellipsis))],onChanged:(v)=>setState(()=>group=v)))])),
    Expanded(child:ListView.builder(itemCount:visible.length,itemBuilder:(_,i){final c=visible[i];return ListTile(leading:Icon(c['favorite']==true?Icons.star:Icons.tv),title:Text(c['name']?.toString()??''),subtitle:Text('${c['source']} · ${c['group']}'),trailing:const Icon(Icons.chevron_right),onTap:()=>guide(c));})),
   ]else...[
    Align(alignment:Alignment.centerRight,child:TextButton.icon(onPressed:busy?null:loadRecordings,icon:const Icon(Icons.refresh),label:const Text('Actualizar'))),
    Expanded(child:ListView.builder(itemCount:recordings.length,itemBuilder:(_,i){final r=recordings[i];return ListTile(leading:const Icon(Icons.fiber_manual_record,color:Colors.redAccent),title:Text(r['title']?.toString()??''),subtitle:Text('${r['name']} · ${time(r['start'])}'),trailing:Text(r['state']?.toString()??''));})),
   ],
  ])),bottomNavigationBar:connected?NavigationBar(selectedIndex:tab,onDestinationSelected:(v){setState(()=>tab=v);if(v==1)loadRecordings();},destinations:const [NavigationDestination(icon:Icon(Icons.tv),label:'Canales y EPG'),NavigationDestination(icon:Icon(Icons.video_library),label:'Grabaciones')]):null);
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
 @override Widget build(BuildContext context)=>Scaffold(appBar:AppBar(title:Text(widget.channel['name']?.toString()??'EPG')),body:Column(children:[if(busy)const LinearProgressIndicator(),if(message.isNotEmpty)Text(message),if(!busy&&items.isEmpty)const Padding(padding:EdgeInsets.all(24),child:Text('No hay programación disponible.')),Expanded(child:ListView.builder(itemCount:items.length,itemBuilder:(_,i){final p=items[i];return Card(child:ExpansionTile(title:Text(p['title']?.toString()??''),subtitle:Text('${time(p['start'])} – ${time(p['stop'])}'),children:[Padding(padding:const EdgeInsets.all(12),child:Text(p['description']?.toString()??'')),if(p['recordable']==true)FilledButton.icon(onPressed:busy?null:()=>record(p),icon:const Icon(Icons.fiber_manual_record),label:const Text('Grabar'))]));}))]));
}
