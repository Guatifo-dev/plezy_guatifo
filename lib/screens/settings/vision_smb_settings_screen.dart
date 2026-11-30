import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../../services/vision_smb.dart';

class VisionSmbSettingsScreen extends StatefulWidget {
  const VisionSmbSettingsScreen({super.key});
  @override State<VisionSmbSettingsScreen> createState()=>_VisionSmbSettingsScreenState();
}
class _VisionSmbSettingsScreenState extends State<VisionSmbSettingsScreen>{
  final _fields={for(final k in ['name','host','user','password']) k:TextEditingController()};
  Map<String,dynamic> _config={};
  bool _busy=true,_connected=false;
  String _status='';
  @override void initState(){super.initState();_load();}
  Future<void> _load() async{
    try{
      final c=await VisionSmb.config();
      if(!mounted)return;
      for(final k in ['name','host','user']){_fields[k]!.text=c[k]?.toString()??'';}
      setState(()=>_config=c);
    }catch(e){if(mounted)setState(()=>_status='Error: $e');}
    finally{if(mounted)setState(()=>_busy=false);}
  }
  @override void dispose(){for(final c in _fields.values){c.dispose();}super.dispose();}
  Future<void> _connect() async{
    if(_busy)return;
    setState((){_busy=true;_status='Conectando…';_connected=false;});
    try{
      final data=<String,dynamic>{for(final k in ['name','host','user'])k:_fields[k]!.text.trim(),'domain':_config['domain']??''};
      final pwd=_fields['password']!.text;
      if(pwd.isNotEmpty||_config['hasPassword']!=true)data['password']=pwd;
      await VisionSmb.save(data);
      final c=await VisionSmb.config();
      final shares=await VisionSmb.shares();
      if(!mounted)return;
      setState((){_config=c;_connected=true;_status='Conectado · '+shares.length.toString()+' carpetas compartidas';});
      _fields['password']!.clear();
    }catch(e){if(mounted)setState(()=>_status='No se pudo conectar: '+(e is PlatformException?(e.message??e.code):e.toString()));}
    finally{if(mounted)setState(()=>_busy=false);}
  }
  Future<void> _pick(String kind) async{
    if(_busy)return;
    final picked=await Navigator.of(context).push<(String,String)>(MaterialPageRoute(builder:(_)=>const _SmbFolderScreen()));
    if(picked==null||!mounted)return;
    setState(()=>_busy=true);
    try{
      await VisionSmb.setFolder(kind,picked.$1,picked.$2);
      final c=await VisionSmb.config();
      if(mounted)setState((){_config=c;_status='Carpeta guardada';});
    }catch(e){if(mounted)setState(()=>_status='Error: $e');}
    finally{if(mounted)setState(()=>_busy=false);}
  }
  Future<void> _test() async{
    setState((){_busy=true;_status='Comprobando lectura y escritura…';});
    try{await VisionSmb.test();if(mounted)setState(()=>_status='Lectura y escritura correctas');}
    catch(e){if(mounted)setState(()=>_status='Error: $e');}
    finally{if(mounted)setState(()=>_busy=false);}
  }
  Widget _field(String key,String label)=>Padding(padding:const EdgeInsets.symmetric(vertical:5),child:TextField(controller:_fields[key],enabled:!_busy,obscureText:key=='password',autocorrect:false,enableSuggestions:false,decoration:InputDecoration(labelText:label,hintText:key=='password'&&_config['hasPassword']==true?'•••••• (conservar si vacío)':null,border:const OutlineInputBorder(),isDense:true),onChanged:(_){if(_connected)setState(()=>_connected=false);}));
  String _folder(String k){final share=_config[k+'Share']?.toString()??'';return share.isEmpty?'Seleccionar carpeta':share+'/'+(_config[k]?.toString()??'');}
  @override Widget build(BuildContext context)=>Scaffold(backgroundColor:const Color(0xFF1B202A),appBar:AppBar(title:const Text('Almacenamiento en red')),body:Padding(padding:const EdgeInsets.all(16),child:Row(crossAxisAlignment:CrossAxisAlignment.start,children:[
    Expanded(child:ListView(children:[
      _field('name','Nombre del servidor'),_field('host','Dirección IP'),_field('user','Usuario'),_field('password','Contraseña'),
      const SizedBox(height:8),FilledButton(onPressed:_busy?null:_connect,child:const Text('Conectar')),
      if(_busy)const LinearProgressIndicator(),
      Padding(padding:const EdgeInsets.all(8),child:Text(_status)),
    ])),
    const SizedBox(width:24),
    Expanded(child:ListView(children:[
      const Text('Carpetas de almacenamiento',style:TextStyle(fontSize:20,fontWeight:FontWeight.bold)),
      for(final entry in {'backup':'Copias de seguridad','rec':'Grabaciones (futuro)','timeshift':'Timeshift (futuro)'}.entries)
        Padding(padding:const EdgeInsets.symmetric(vertical:5),child:OutlinedButton(onPressed:!_connected||_busy?null:()=>_pick(entry.key),child:Padding(padding:const EdgeInsets.all(8),child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[Text(entry.value),Text(_folder(entry.key),style:const TextStyle(fontSize:12))])))),
      FilledButton(onPressed:_busy||!_connected||(_config['backupShare']??'')==''?null:_test,child:const Text('Comprobar conexión y permisos')),
      TextButton(onPressed:_busy?null:()=>Navigator.pop(context),child:const Text('Volver')),
    ])),
  ])));
}
class _SmbFolderScreen extends StatefulWidget{
  const _SmbFolderScreen();
  @override State<_SmbFolderScreen> createState()=>_SmbFolderScreenState();
}
class _SmbFolderScreenState extends State<_SmbFolderScreen>{
  String? _share;
  final List<String> _parts=[];
  List<String> _rows=[];
  bool _busy=true;
  String _error='';
  String get _path=>_parts.join('/');
  @override void initState(){super.initState();_load();}
  Future<void> _load() async{
    setState((){_busy=true;_error='';_rows=[];});
    try{
      final rows=_share==null?await VisionSmb.shares():await VisionSmb.folders(_share!,_path);
      if(mounted)setState(()=>_rows=rows);
    }catch(e){if(mounted)setState(()=>_error='No se pudo explorar: '+(e is PlatformException?(e.message??e.code):e.toString()));}
    finally{if(mounted)setState(()=>_busy=false);}
  }
  void _up(){if(_busy)return;if(_parts.isNotEmpty){_parts.removeLast();_load();}else if(_share!=null){_share=null;_load();}else{Navigator.pop(context);}}
  Future<void> _mkdir() async{
    final c=TextEditingController();
    final name=await showDialog<String>(context:context,builder:(ctx)=>AlertDialog(title:const Text('Crear carpeta'),content:TextField(controller:c,autofocus:true,onSubmitted:(v)=>Navigator.pop(ctx,v)),actions:[TextButton(onPressed:()=>Navigator.pop(ctx),child:const Text('Cancelar')),TextButton(onPressed:()=>Navigator.pop(ctx,c.text),child:const Text('Crear'))]));
    Future<void>.delayed(const Duration(milliseconds:350),c.dispose);
    if(name==null||!mounted||name.trim().isEmpty)return;
    if(name.contains('/')||name.contains('\\')||name=='.'||name=='..')return;
    setState(()=>_busy=true);
    try{await VisionSmb.mkdir(_share!,[..._parts,name.trim()].join('/'));if(mounted)await _load();}
    catch(e){if(mounted)setState((){_busy=false;_error='No se pudo crear: $e';});}
  }
  @override Widget build(BuildContext context)=>PopScope(canPop:_share==null&&!_busy,onPopInvokedWithResult:(didPop,result){if(!didPop)_up();},child:Scaffold(backgroundColor:const Color(0xFF1B202A),appBar:AppBar(title:Text(_share==null?'Carpetas compartidas':_share!+'/'+_path),leading:IconButton(onPressed:_busy?null:_up,icon:const Icon(Icons.arrow_back))),body:Padding(padding:const EdgeInsets.all(16),child:Column(crossAxisAlignment:CrossAxisAlignment.stretch,children:[
    if(_share!=null)Row(children:[Expanded(child:FilledButton(autofocus:true,onPressed:_busy||_error.isNotEmpty?null:()=>Navigator.pop(context,(_share!,_path)),child:const Text('Seleccionar esta carpeta'))),const SizedBox(width:10),OutlinedButton(onPressed:_busy?null:_mkdir,child:const Text('Crear carpeta'))]),
    if(_busy)const LinearProgressIndicator(),
    if(_error.isNotEmpty)Text(_error),
    Expanded(child:ListView.builder(itemCount:_rows.length,itemBuilder:(_,i)=>Padding(padding:const EdgeInsets.symmetric(vertical:3),child:TextButton(autofocus:_share==null&&i==0,onPressed:_busy?null:(){if(_share==null){_share=_rows[i];}else{_parts.add(_rows[i]);}_load();},child:Row(children:[const Icon(Icons.folder),const SizedBox(width:12),Expanded(child:Text(_rows[i])),const Icon(Icons.chevron_right)]))))),
    TextButton(onPressed:_busy?null:_up,child:const Text('Atrás')),
  ]))));
}
