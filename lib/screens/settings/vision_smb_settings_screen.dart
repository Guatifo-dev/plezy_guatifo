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
    finally{if(mounted){setState(()=>_busy=false);_restoreFocus();}}
  }
  @override void dispose(){for(final c in _fields.values){c.dispose();}_menuFocus.dispose();_editFocus.dispose();_scroll.dispose();super.dispose();}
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
  final _menuFocus=FocusNode(debugLabel:'SMB settings navigation');
  final _editFocus=FocusNode(debugLabel:'SMB text editor');
  final _scroll=ScrollController();
  int _selected=0;
  bool _editing=false,_okDown=false,_backDown=false;
  static const _keys=['name','host','user','password'];
  static const _labels=['Nombre del servidor','Dirección IP','Usuario','Contraseña'];
  static const _kinds=['backup','rec','timeshift'];
  bool _enabled(int i)=>!_busy&&(i<5||i==9||(_connected&&(i<8||(_config['backupShare']??'')!='')));
  void _restoreFocus(){
    WidgetsBinding.instance.addPostFrameCallback((_){if(mounted&&!_editing)_menuFocus.requestFocus();});
  }
  void _move(int direction){
    var next=_selected;
    for(var n=0;n<10;n++){
      next=(next+direction+10)%10;
      if(_enabled(next))break;
    }
    setState(()=>_selected=next);
    _reveal();
  }
  void _reveal(){
    WidgetsBinding.instance.addPostFrameCallback((_){
      if(!mounted||!_scroll.hasClients)return;
      final p=_scroll.position;
      _scroll.jumpTo((_selected*54.0-p.viewportDimension/2+27).clamp(0.0,p.maxScrollExtent).toDouble());
    });
  }
  void _finishEdit({bool next=false}){
    if(!_editing||!mounted)return;
    _editFocus.unfocus();
    SystemChannels.textInput.invokeMethod<void>('TextInput.hide');
    setState((){_editing=false;if(next&&_selected<4)_selected++;});
    _restoreFocus();_reveal();
  }
  Future<void> _activate() async{
    if(!_enabled(_selected)||_editing)return;
    if(_selected<4){
      setState(()=>_editing=true);
      WidgetsBinding.instance.addPostFrameCallback((_){
        if(!mounted||!_editing)return;
        _editFocus.requestFocus();
        SystemChannels.textInput.invokeMethod<void>('TextInput.show');
      });
      return;
    }
    if(_selected==4){await _connect();if(mounted&&_connected)setState(()=>_selected=5);}
    else if(_selected<8){await _pick(_kinds[_selected-5]);}
    else if(_selected==8){await _test();}
    else{Navigator.pop(context);return;}
    if(mounted){_restoreFocus();_reveal();}
  }
  KeyEventResult _handleKey(FocusNode node,KeyEvent e){
    if(ModalRoute.of(context)?.isCurrent!=true)return KeyEventResult.ignored;
    final k=e.logicalKey;
    final back=k==LogicalKeyboardKey.escape||k==LogicalKeyboardKey.goBack||k==LogicalKeyboardKey.browserBack;
    if(_editing){
      if(back){if(e is KeyUpEvent)_finishEdit();return KeyEventResult.handled;}
      return KeyEventResult.ignored;
    }
    if(back){
      if(e is KeyDownEvent)_backDown=true;
      if(e is KeyUpEvent&&_backDown){_backDown=false;if(!_busy)Navigator.pop(context);}
      return KeyEventResult.handled;
    }
    if(k==LogicalKeyboardKey.arrowUp||k==LogicalKeyboardKey.arrowDown||k==LogicalKeyboardKey.tab){
      if(e is! KeyUpEvent&&!_busy)_move(k==LogicalKeyboardKey.arrowUp?-1:1);
      return KeyEventResult.handled;
    }
    if(k==LogicalKeyboardKey.arrowLeft||k==LogicalKeyboardKey.arrowRight)return KeyEventResult.handled;
    if(k==LogicalKeyboardKey.select||k==LogicalKeyboardKey.enter||k==LogicalKeyboardKey.numpadEnter||k==LogicalKeyboardKey.space){
      if(e is KeyDownEvent)_okDown=true;
      if(e is KeyUpEvent&&_okDown){_okDown=false;_activate();}
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }
  String _folder(String k){final share=_config[k+'Share']?.toString()??'';return share.isEmpty?'Seleccionar carpeta':share+'/'+(_config[k]?.toString()??'');}
  String _value(int i){
    if(i<4){
      final value=_fields[_keys[i]]!.text;
      if(i==3)return value.isNotEmpty||_config['hasPassword']==true?'••••••••':'Introducir contraseña';
      return value.isEmpty?'Introducir valor':value;
    }
    if(i>=5&&i<8)return _folder(_kinds[i-5]);
    return '';
  }
  String _label(int i)=>i<4?_labels[i]:['Conectar','Copias de seguridad','Grabaciones (futuro)','Timeshift (futuro)','Comprobar conexión y permisos','Volver'][i-4];
  Widget _row(int i){
    final active=i==_selected,enabled=_enabled(i);
    final fg=active?Colors.black:enabled?Colors.white:Colors.white38;
    return GestureDetector(onTap:enabled?(){setState(()=>_selected=i);_activate();}:null,child:Container(
      height:54,margin:const EdgeInsets.only(bottom:4),padding:const EdgeInsets.symmetric(horizontal:14),
      decoration:BoxDecoration(color:active?const Color(0xFF90CAF9):const Color(0xFF242A36),borderRadius:BorderRadius.circular(7)),
      child:Row(children:[
        Icon(i<4?Icons.edit:i==4?Icons.link:i<8?Icons.folder:i==8?Icons.network_check:Icons.arrow_back,color:fg,size:19),
        const SizedBox(width:10),Expanded(child:Text(_label(i),style:TextStyle(color:fg,fontSize:16))),
        if(i<4&&active&&_editing)Expanded(child:TextField(
          focusNode:_editFocus,controller:_fields[_keys[i]],autofocus:false,
          obscureText:i==3,autocorrect:false,enableSuggestions:false,
          style:const TextStyle(color:Colors.black),cursorColor:Colors.black,
          textInputAction:i==3?TextInputAction.done:TextInputAction.next,
          decoration:const InputDecoration(isDense:true,border:OutlineInputBorder(),contentPadding:EdgeInsets.all(8)),
          onChanged:(_){if(_connected)setState(()=>_connected=false);},
          onSubmitted:(_)=>_finishEdit(next:true),
        ))else if(_value(i).isNotEmpty)Expanded(child:Text(_value(i),textAlign:TextAlign.right,maxLines:1,overflow:TextOverflow.ellipsis,style:TextStyle(color:fg,fontSize:14))),
        const SizedBox(width:8),Icon(Icons.chevron_right,color:fg,size:18),
      ])));
  }
  @override Widget build(BuildContext context)=>PopScope(
    canPop:!_editing&&!_busy,
    onPopInvokedWithResult:(didPop,result){if(!didPop&&_editing)_finishEdit();},
    child:Scaffold(backgroundColor:const Color(0xFF1B202A),body:SafeArea(child:Focus(
      focusNode:_menuFocus,autofocus:true,onKeyEvent:_handleKey,
      child:Padding(padding:const EdgeInsets.all(16),child:Column(crossAxisAlignment:CrossAxisAlignment.stretch,children:[
        const Text('Almacenamiento en red · SMB',style:TextStyle(fontSize:22,fontWeight:FontWeight.bold)),
        const SizedBox(height:8),
        Expanded(child:ListView(controller:_scroll,children:[for(var i=0;i<10;i++)_row(i)])),
        if(_busy)const LinearProgressIndicator(),
        if(_status.isNotEmpty)Text(_status,maxLines:2,overflow:TextOverflow.ellipsis),
        const Text('↑ ↓ Seleccionar · OK Editar / Abrir · ATRÁS Volver',style:TextStyle(color:Colors.white70,fontSize:12)),
      ])),
    ))));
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
    setState((){_busy=true;_error='';_rows=[];_index=0;});
    try{
      final rows=_share==null?await VisionSmb.shares():await VisionSmb.folders(_share!,_path);
      if(mounted)setState(()=>_rows=rows);
    }catch(e){if(mounted)setState(()=>_error='No se pudo explorar: '+(e is PlatformException?(e.message??e.code):e.toString()));}
    finally{if(mounted){setState(()=>_busy=false);_refocus();}}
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
  final _focus=FocusNode(debugLabel:'SMB folder navigation');
  final _scroll=ScrollController();
  int _index=0;
  bool _okDown=false,_backDown=false;
  int get _offset=>_share==null?0:2;
  int get _count=>_rows.length+_offset+1;
  void _refocus(){WidgetsBinding.instance.addPostFrameCallback((_){if(mounted)_focus.requestFocus();});}
  void _move(int delta){
    setState(()=>_index=(_index+delta+_count)%_count);
    if(_scroll.hasClients){final p=_scroll.position;_scroll.jumpTo((_index*52.0-p.viewportDimension/2+26).clamp(0.0,p.maxScrollExtent).toDouble());}
  }
  Future<void> _activate() async{
    if(_busy)return;
    if(_index==_count-1){_up();return;}
    if(_share!=null&&_index==0){if(_error.isEmpty)Navigator.pop(context,(_share!,_path));return;}
    if(_share!=null&&_index==1){await _mkdir();if(mounted)_refocus();return;}
    final name=_rows[_index-_offset];
    if(_share==null){_share=name;}else{_parts.add(name);}
    await _load();
  }
  KeyEventResult _key(FocusNode node,KeyEvent e){
    if(ModalRoute.of(context)?.isCurrent!=true)return KeyEventResult.ignored;
    final k=e.logicalKey;
    if(k==LogicalKeyboardKey.goBack||k==LogicalKeyboardKey.escape||k==LogicalKeyboardKey.browserBack||k==LogicalKeyboardKey.arrowLeft){
      if(e is KeyDownEvent)_backDown=true;
      if(e is KeyUpEvent&&_backDown){_backDown=false;_up();}
      return KeyEventResult.handled;
    }
    if(k==LogicalKeyboardKey.arrowUp||k==LogicalKeyboardKey.arrowDown){
      if(e is! KeyUpEvent&&!_busy)_move(k==LogicalKeyboardKey.arrowDown?1:-1);
      return KeyEventResult.handled;
    }
    if(k==LogicalKeyboardKey.enter||k==LogicalKeyboardKey.select||k==LogicalKeyboardKey.numpadEnter||k==LogicalKeyboardKey.space||k==LogicalKeyboardKey.arrowRight){
      if(e is KeyDownEvent)_okDown=true;
      if(e is KeyUpEvent&&_okDown){_okDown=false;_activate();}
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }
  @override void dispose(){_focus.dispose();_scroll.dispose();super.dispose();}
  @override Widget build(BuildContext context)=>PopScope(canPop:_share==null&&!_busy,onPopInvokedWithResult:(didPop,result){if(!didPop)_up();},
    child:Scaffold(backgroundColor:const Color(0xFF1B202A),body:SafeArea(child:Focus(focusNode:_focus,autofocus:true,onKeyEvent:_key,
      child:Padding(padding:const EdgeInsets.all(16),child:Column(crossAxisAlignment:CrossAxisAlignment.stretch,children:[
        Text(_share==null?'Carpetas compartidas':_share!+'/'+_path,style:const TextStyle(fontSize:22,fontWeight:FontWeight.bold)),
        const SizedBox(height:8),
        if(_busy)const LinearProgressIndicator(),
        if(_error.isNotEmpty)Text(_error),
        Expanded(child:ListView.builder(controller:_scroll,itemExtent:52,itemCount:_count,itemBuilder:(_,i){
          final active=i==_index,fg=active?Colors.black:Colors.white;
          final back=i==_count-1,select=_share!=null&&i==0,create=_share!=null&&i==1;
          final label=back?'Atrás':select?'Seleccionar esta carpeta':create?'Crear carpeta':_rows[i-_offset];
          return GestureDetector(onTap:_busy?null:(){setState(()=>_index=i);_activate();},child:Container(
            margin:const EdgeInsets.only(bottom:4),padding:const EdgeInsets.symmetric(horizontal:12),
            decoration:BoxDecoration(color:active?const Color(0xFF90CAF9):const Color(0xFF242A36),borderRadius:BorderRadius.circular(7)),
            child:Row(children:[Icon(back?Icons.arrow_back:select?Icons.check:create?Icons.create_new_folder:Icons.folder,color:fg),const SizedBox(width:12),Expanded(child:Text(label,style:TextStyle(color:fg,fontSize:16))),Icon(Icons.chevron_right,color:fg)])));
        })),
        const Text('↑ ↓ Seleccionar · OK Abrir / Elegir · ATRÁS Subir nivel',style:TextStyle(color:Colors.white70,fontSize:12)),
      ])),
    ))));
}
