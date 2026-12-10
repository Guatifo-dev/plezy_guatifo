import 'dart:io';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../services/file_picker_service.dart';
import '../../services/vision_backup_service.dart';
import 'vision_smb_settings_screen.dart';

/// The same screen is opened from Discover, IPTV and first-run sign-in.
class VisionBackupScreen extends StatefulWidget {
  const VisionBackupScreen({super.key,this.restoreOnly=false});
  final bool restoreOnly;
  @override State<VisionBackupScreen> createState()=>_VisionBackupScreenState();
}

class _VisionBackupScreenState extends State<VisionBackupScreen> {
  final _focus=FocusNode(debugLabel:'Vision backup navigation');
  final _scroll=ScrollController();
  bool _busy=false,_okDown=false;
  int _index=0;
  String _status='';
  List<(int,String,String,IconData)> get _rows=>[
    if(!widget.restoreOnly)(0,'Guardar copia local','Toda la configuración',Icons.save),
    (1,'Restaurar copia local','Descargas o elegir archivo',Icons.folder_open),
    if(!widget.restoreOnly)(2,'Guardar copia en red','Carpeta de copias SMB',Icons.cloud_upload),
    (3,'Restaurar copia desde red','Seleccionar archivo SMB',Icons.cloud_download),
    (4,'Configurar servidor SMB','Necesario si aún no tienes acceso a la copia de red',Icons.folder_shared),
    (5,'Volver','',Icons.arrow_back),
  ];
  @override void initState(){
    super.initState();
    VisionBackupService.lastRestoreStatus().then((v){if(mounted&&v!=null)setState(()=>_status=v);}).catchError((Object _){});
  }
  @override void dispose(){_focus.dispose();_scroll.dispose();super.dispose();}
  void _refocus(){WidgetsBinding.instance.addPostFrameCallback((_){if(mounted)_focus.requestFocus();});}
  void _move(int delta){
    setState(()=>_index=(_index+delta+_rows.length)%_rows.length);
    if(_scroll.hasClients){final p=_scroll.position;_scroll.jumpTo((_index*62.0-p.viewportDimension/2+31).clamp(0.0,p.maxScrollExtent).toDouble());}
  }
  KeyEventResult _key(FocusNode node,KeyEvent e){
    if(ModalRoute.of(context)?.isCurrent!=true)return KeyEventResult.ignored;
    final k=e.logicalKey;
    if(k==LogicalKeyboardKey.arrowUp||k==LogicalKeyboardKey.arrowDown){
      if(e is! KeyUpEvent&&!_busy)_move(k==LogicalKeyboardKey.arrowDown?1:-1);
      return KeyEventResult.handled;
    }
    if(k==LogicalKeyboardKey.select||k==LogicalKeyboardKey.enter||k==LogicalKeyboardKey.numpadEnter||k==LogicalKeyboardKey.space){
      if(e is KeyDownEvent)_okDown=true;
      if(e is KeyUpEvent&&_okDown){_okDown=false;_activate();}
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }
  static final _dialogButtonStyle=ButtonStyle(
    backgroundColor:WidgetStateProperty.resolveWith<Color?>((states)=>
      states.contains(WidgetState.focused)?const Color(0xFF90CAF9):const Color(0xFF303948)),
    foregroundColor:WidgetStateProperty.resolveWith<Color?>((states)=>
      states.contains(WidgetState.focused)?Colors.black:Colors.white),
    side:WidgetStateProperty.resolveWith<BorderSide?>((states)=>
      states.contains(WidgetState.focused)?const BorderSide(color:Colors.white,width:2):BorderSide.none),
    shape:WidgetStatePropertyAll(RoundedRectangleBorder(borderRadius:BorderRadius.circular(6))),
    padding:const WidgetStatePropertyAll(EdgeInsets.symmetric(horizontal:16,vertical:12)),
  );

  Future<bool> _confirm(String title,String message,{String action='Aceptar'}) async =>
    await showDialog<bool>(context:context,builder:(ctx)=>AlertDialog(
      title:Text(title),content:Text(message),
      actions:[TextButton(autofocus:true,style:_dialogButtonStyle,onPressed:()=>Navigator.pop(ctx,false),child:const Text('Cancelar')),
        TextButton(style:_dialogButtonStyle,onPressed:()=>Navigator.pop(ctx,true),child:Text(action))]))==true;

  // Only encrypted files produced by the previous version need a password.
  Future<String?> _password() async {
    final controller=TextEditingController();
    final result=await showDialog<String>(context:context,builder:(ctx)=>AlertDialog(
      title:const Text('Contraseña de la copia antigua'),
      content:TextField(controller:controller,autofocus:true,obscureText:true,
        autocorrect:false,enableSuggestions:false,
        onSubmitted:(v)=>Navigator.pop(ctx,v)),
      actions:[TextButton(style:_dialogButtonStyle,onPressed:()=>Navigator.pop(ctx),child:const Text('Cancelar')),
        TextButton(style:_dialogButtonStyle,onPressed:()=>Navigator.pop(ctx,controller.text),child:const Text('Continuar'))],
    ));
    Future<void>.delayed(const Duration(milliseconds:350),controller.dispose);
    return result;
  }

  Future<String?> _pick(List<String> labels,{required String title,bool allowOther=false,
      required Future<void> Function(String) delete}) async {
    final remaining=List<String>.of(labels);
    while(mounted){
      if(remaining.isEmpty&&!allowOther)return null;
      final choice=await showDialog<(String,bool)>(context:context,builder:(_)=>
        _VisionBackupPicker(title:title,files:remaining,allowOther:allowOther));
      if(choice==null||!mounted)return null;
      if(!choice.$2)return choice.$1;
      final name=choice.$1;
      if(await _confirm('Eliminar copia de seguridad','¿Eliminar definitivamente esta copia?\n$name',action:'Eliminar')){
        await delete(name);
        remaining.remove(name);
        _message('Copia eliminada');
      }
    }
    return null;
  }

  void _message(String value){if(mounted)setState(()=>_status=value);}
  Future<void> _save(bool network) async {
    final now=DateTime.now();
    if(network){
      final name=await VisionBackupService.nextNetworkName(now);
      final bytes=await VisionBackupService.create();
      await VisionBackupService.writeNetwork(name,bytes);
      _message('Copia integral guardada en SMB: $name');
      return;
    }
    final permission=await VisionBackupService.requestPublicPermission();
    if(!mounted)return;
    final bytes=await VisionBackupService.create();
    if(!mounted)return;
    if(permission){
      try{
        final target=await VisionBackupService.nextLocalFile(now);
        await VisionBackupService.writeLocal(target,bytes);
        _message('Copia integral guardada: ${target.path}');
        return;
      } on FileSystemException {
        // Never fall back to app-private storage.
      }
    }
    try {
      final path=await FilePickerService.instance.saveFile(dialogTitle:'Guardar copia integral',
          fileName:VisionBackupService.backupName(now),bytes:bytes,type:FileType.custom,allowedExtensions:['json']);
      if(path!=null)_message('Copia guardada en el destino seleccionado: $path');
      else _message('No se guardó ninguna copia. Usa Descargas o SMB.');
    }catch(_){throw const FormatException('No hay acceso a Descargas ni selector de archivos. Usa la copia en red SMB.');}
  }

  Future<void> _restore(bool network) async {
    if(await VisionBackupService.activeRecording())throw const FormatException('Detén las grabaciones activas antes de restaurar');
    if(!mounted)return;
    Uint8List? bytes;
    String? source;
    if(network){
      final files=await VisionBackupService.networkBackups();
      if(!mounted)return;
      if(files.isEmpty){_message('No hay copias en la carpeta SMB');return;}
      source=await _pick(files,title:'Restaurar desde SMB',delete:VisionBackupService.deleteNetwork);
      if(source==null)return;
      bytes=await VisionBackupService.readNetwork(source);
    }else{
      await VisionBackupService.requestPublicPermission();
      final files=await VisionBackupService.localBackups();
      if(!mounted)return;
      source=await _pick(files.map((f)=>f.path).toList(),title:'Restaurar copia local',allowOther:true,delete:VisionBackupService.deleteLocal);
      if(source==null)return;
      if(source=='__other__'){
        try{
          final picked=await FilePickerService.instance.pickFiles(type:FileType.custom,allowedExtensions:['json']);
          if(picked==null||picked.files.isEmpty)return;
          final item=picked.files.single;
          source=item.name;
          if(item.size>VisionBackupService.maxBytes)throw const FormatException('Archivo demasiado grande');
          final path=item.path;
          if(path==null){bytes=item.bytes;}else{bytes=await VisionBackupService.readLocal(File(path));}
        }catch(_){throw const FormatException('No se pudo abrir el selector. Usa la carpeta Descargas o SMB.');}
      }else{
        bytes=await VisionBackupService.readLocal(File(source));
      }
    }
    if(bytes==null||!mounted)return;
    final envelope=VisionBackupService.envelope(bytes);
    final old=VisionBackupService.isLegacy(envelope);
    final password=VisionBackupService.needsPassword(envelope)?await _password():'';
    if(password==null||!mounted)return;
    final data=await VisionBackupService.decode(envelope,password);
    if(!mounted)return;
    final confirmed=await _confirm(old?'Restaurar copia IPTV antigua':'Restaurar toda la configuración',
      old?'Esta copia sustituye solo los ajustes IPTV originales. Plezy Vision se cerrará; vuelve a abrirla para aplicarlos.':
      'Se sustituirán los ajustes de Plezy Vision, IPTV y SMB por los de $source. La sesión actual de Plex se conserva. No se incluyen los archivos de vídeo. Plezy Vision se cerrará; vuelve a abrirla para aplicar los cambios.',
      action:'Restaurar');
    if(!confirmed||!mounted)return;
    await VisionBackupService.stageAndClose(data);
    _message('Restauración preparada. Vuelve a abrir Plezy Vision.');
  }

  Future<void> _activate() async {
    if(_busy)return;
    final action=_rows[_index].$1;
    if(action==5){Navigator.pop(context);return;}
    if(action==4){
      await Navigator.of(context).push(MaterialPageRoute(builder:(_)=>const VisionSmbSettingsScreen()));
      _refocus();return;
    }
    setState((){_busy=true;_status='Procesando…';});
    try{
      if(action==0||action==2){await _save(action==2);}else{await _restore(action==3);}
      if(mounted&&_status=='Procesando…')_message('Operación cancelada');
    }catch(e){
      _message(e is FormatException?e.message:e is PlatformException?(e.message??'Error de almacenamiento'):'No se pudo completar la operación. Comprueba el almacenamiento.');
    }finally{
      if(mounted){setState(()=>_busy=false);_refocus();}
    }
  }

  @override Widget build(BuildContext context)=>PopScope(
    canPop:!_busy,
    child:Scaffold(backgroundColor:const Color(0xFF1B202A),body:SafeArea(child:Focus(
      focusNode:_focus,autofocus:true,onKeyEvent:_key,
      child:Padding(padding:const EdgeInsets.all(16),child:Column(crossAxisAlignment:CrossAxisAlignment.stretch,children:[
        const Text('Copia de seguridad · Plezy Vision',style:TextStyle(fontSize:22,fontWeight:FontWeight.bold)),
        const SizedBox(height:8),
        const Text('Los dos menús guardan la misma configuración, sin contraseña. La sesión de Plex no se incluye. Guarda el archivo en un lugar privado.',style:TextStyle(color:Colors.white70)),
        const SizedBox(height:8),
        Expanded(child:ListView.builder(controller:_scroll,itemCount:_rows.length,itemBuilder:(_,i){
          final row=_rows[i],active=i==_index,fg=active?Colors.black:Colors.white;
          return GestureDetector(onTap:_busy?null:(){setState(()=>_index=i);_activate();},child:Container(
            constraints:const BoxConstraints(minHeight:60),margin:const EdgeInsets.only(bottom:4),padding:const EdgeInsets.symmetric(horizontal:14,vertical:6),
            decoration:BoxDecoration(color:active?const Color(0xFF90CAF9):const Color(0xFF242A36),borderRadius:BorderRadius.circular(7)),
            child:Row(children:[Icon(row.$4,color:fg),const SizedBox(width:12),Expanded(child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
              Text(row.$2,style:TextStyle(color:fg,fontSize:16)),if(row.$3.isNotEmpty)Text(row.$3,style:TextStyle(color:active?Colors.black87:Colors.white70,fontSize:13)),
            ])),Icon(Icons.chevron_right,color:fg)])));
        })),
        if(_busy)const LinearProgressIndicator(),
        if(_status.isNotEmpty)Text(_status,style:const TextStyle(color:Colors.white),maxLines:3,overflow:TextOverflow.ellipsis),
        const Text('↑ ↓ Seleccionar · OK Abrir · ATRÁS Volver',style:TextStyle(color:Colors.white70,fontSize:12)),
      ])),
    ))));
}

/// Keeps file selection distinct from the currently focused action. D-pad
/// navigation scrolls the focused row into view and all buttons share the same
/// high-contrast focus style.
class _VisionBackupPicker extends StatefulWidget {
  const _VisionBackupPicker({required this.title,required this.files,
    required this.allowOther});
  final String title;
  final List<String> files;
  final bool allowOther;
  @override State<_VisionBackupPicker> createState()=>_VisionBackupPickerState();
}

class _VisionBackupPickerState extends State<_VisionBackupPicker>{
  final _focus=FocusNode(debugLabel:'Backup file picker');
  final _scroll=ScrollController();
  int _selected=0;
  // -1 is the file list; 0 Cancel, 1 Delete, 2 Restore.
  int _action=-1;
  bool _okDown=false;
  bool get _hasFile=>_selected<widget.files.length;
  int get _count=>widget.files.length+(widget.allowOther?1:0);
  @override void dispose(){_focus.dispose();_scroll.dispose();super.dispose();}
  List<int> get _actions=>[0,if(_hasFile)1,2];
  void _moveRow(int delta){
    if(_count==0)return;
    setState(()=>_selected=(_selected+delta).clamp(0,_count-1).toInt());
    WidgetsBinding.instance.addPostFrameCallback((_){
      if(!mounted||!_scroll.hasClients)return;
      final p=_scroll.position;
      _scroll.jumpTo((_selected*60.0-p.viewportDimension/2+30).clamp(0.0,p.maxScrollExtent).toDouble());
    });
  }
  void _activate(){
    if(_action==0){Navigator.pop(context);return;}
    if(_action==1&&_hasFile){Navigator.pop(context,(widget.files[_selected],true));return;}
    if(_count==0)return;
    Navigator.pop(context,(_hasFile?widget.files[_selected]:'__other__',false));
  }
  KeyEventResult _key(FocusNode node,KeyEvent e){
    if(ModalRoute.of(context)?.isCurrent!=true)return KeyEventResult.ignored;
    final k=e.logicalKey;
    if(k==LogicalKeyboardKey.arrowUp||k==LogicalKeyboardKey.arrowDown||
       k==LogicalKeyboardKey.arrowLeft||k==LogicalKeyboardKey.arrowRight){
      if(e is! KeyUpEvent){
        if(_action<0){
          if(k==LogicalKeyboardKey.arrowDown){
            if(_selected+1<_count)_moveRow(1);else setState(()=>_action=2);
          }else if(k==LogicalKeyboardKey.arrowUp){_moveRow(-1);}
          else if(k==LogicalKeyboardKey.arrowRight){setState(()=>_action=2);}
          else{setState(()=>_action=0);}
        }else if(k==LogicalKeyboardKey.arrowUp){setState(()=>_action=-1);}
        else if(k==LogicalKeyboardKey.arrowLeft||k==LogicalKeyboardKey.arrowRight){
          final actions=_actions,index=actions.indexOf(_action);
          setState(()=>_action=actions[(index+(k==LogicalKeyboardKey.arrowRight?1:-1)+actions.length)%actions.length]);
        }
      }
      return KeyEventResult.handled;
    }
    if(k==LogicalKeyboardKey.select||k==LogicalKeyboardKey.enter||k==LogicalKeyboardKey.numpadEnter||k==LogicalKeyboardKey.space){
      if(e is KeyDownEvent)_okDown=true;
      if(e is KeyUpEvent&&_okDown){_okDown=false;_activate();}
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }
  Widget _actionButton(int id,String label){
    final focused=_action==id;
    return GestureDetector(onTap:(){setState(()=>_action=id);_activate();},child:Container(
      padding:const EdgeInsets.symmetric(horizontal:16,vertical:11),
      decoration:BoxDecoration(
        color:focused?const Color(0xFF90CAF9):const Color(0xFF303948),
        borderRadius:BorderRadius.circular(6),
        border:Border.all(color:focused?Colors.white:Colors.transparent,width:2)),
      child:Text(label,style:TextStyle(color:focused?Colors.black:Colors.white,fontWeight:FontWeight.w600))));
  }
  @override Widget build(BuildContext context)=>AlertDialog(
    backgroundColor:const Color(0xFF1B202A),
    title:Text(widget.title,style:const TextStyle(color:Colors.white)),
    content:Focus(focusNode:_focus,autofocus:true,onKeyEvent:_key,child:SizedBox(width:560,height:340,
      child:Column(crossAxisAlignment:CrossAxisAlignment.stretch,children:[
        const Text('Selecciona una copia · Las más recientes aparecen arriba',style:TextStyle(color:Colors.white70,fontSize:13)),
        const SizedBox(height:8),
        Expanded(child:ListView.builder(controller:_scroll,itemCount:_count,itemExtent:60,itemBuilder:(_,i){
          final selected=i==_selected,focused=selected&&_action<0,fg=focused?Colors.black:Colors.white;
          final other=i==widget.files.length;
          final path=other?'':widget.files[i];
          final name=other?'Elegir otro archivo…':path.split('/').last;
          return GestureDetector(onTap:(){setState((){_selected=i;_action=-1;});},onDoubleTap:(){setState((){_selected=i;_action=-1;});_activate();},
            child:Container(margin:const EdgeInsets.only(bottom:4),padding:const EdgeInsets.symmetric(horizontal:10),
              decoration:BoxDecoration(color:focused?const Color(0xFF90CAF9):selected?const Color(0xFF39485B):const Color(0xFF242A36),
                borderRadius:BorderRadius.circular(6),border:Border.all(color:focused?Colors.white:Colors.transparent,width:2)),
              child:Row(children:[Icon(other?Icons.folder_open:Icons.description_outlined,color:fg),const SizedBox(width:10),
                Expanded(child:Column(mainAxisAlignment:MainAxisAlignment.center,crossAxisAlignment:CrossAxisAlignment.start,children:[
                  Text(name,style:TextStyle(color:fg,fontSize:14),maxLines:1,overflow:TextOverflow.ellipsis),
                  if(!other&&path!=name)Text(path,style:TextStyle(color:focused?Colors.black87:Colors.white70,fontSize:11),maxLines:1,overflow:TextOverflow.ellipsis),
                ])),if(selected)Icon(Icons.check,color:fg,size:18)])));
        })),
        const SizedBox(height:8),
        Row(mainAxisAlignment:MainAxisAlignment.end,children:[
          _actionButton(0,'Cancelar'),const SizedBox(width:8),
          if(_hasFile)...[_actionButton(1,'Eliminar'),const SizedBox(width:8)],
          _actionButton(2,_hasFile?'Restaurar':'Elegir archivo'),
        ]),
        const SizedBox(height:6),
        const Text('↑ ↓ Archivo · ← → Acciones · OK Seleccionar',style:TextStyle(color:Colors.white70,fontSize:12)),
      ]))));
}
