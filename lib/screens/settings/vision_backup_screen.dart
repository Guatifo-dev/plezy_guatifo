import 'dart:io';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../../database/app_database.dart';
import '../../services/file_picker_service.dart';
import '../../services/vision_backup_service.dart';
import '../../services/vision_smb.dart';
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
  Future<bool> _confirm(String title,String message,{String action='Aceptar'}) async =>
    await showDialog<bool>(context:context,builder:(ctx)=>AlertDialog(
      title:Text(title),content:Text(message),
      actions:[TextButton(autofocus:true,onPressed:()=>Navigator.pop(ctx,false),child:const Text('Cancelar')),
        FilledButton(onPressed:()=>Navigator.pop(ctx,true),child:Text(action))]))==true;

  Future<String?> _password({required bool creating}) async {
    final first=TextEditingController(),second=TextEditingController();
    String? error;
    final result=await showDialog<String>(context:context,builder:(ctx)=>StatefulBuilder(builder:(ctx,update){
      void submit(){
        if(first.text.length<8){update(()=>error='Introduce al menos 8 caracteres');return;}
        if(creating&&first.text!=second.text){update(()=>error='Las contraseñas no coinciden');return;}
        Navigator.pop(ctx,first.text);
      }
      return AlertDialog(
        title:Text(creating?'Proteger copia de seguridad':'Contraseña de la copia'),
        content:SizedBox(width:420,child:Column(mainAxisSize:MainAxisSize.min,children:[
          if(creating)const Text('La copia contiene credenciales, listas y claves. Se cifra con esta contraseña. Consérvala: sin ella no podrás restaurarla.'),
          const SizedBox(height:8),
          TextField(controller:first,autofocus:true,obscureText:true,autocorrect:false,enableSuggestions:false,
            textInputAction:creating?TextInputAction.next:TextInputAction.done,
            decoration:const InputDecoration(labelText:'Contraseña (mínimo 8 caracteres)'),
            onSubmitted:creating?null:(_)=>submit()),
          if(creating)TextField(controller:second,obscureText:true,autocorrect:false,enableSuggestions:false,
            decoration:const InputDecoration(labelText:'Repetir contraseña'),onSubmitted:(_)=>submit()),
          if(error!=null)Text(error!,style:TextStyle(color:Theme.of(ctx).colorScheme.error)),
        ])),
        actions:[TextButton(onPressed:()=>Navigator.pop(ctx),child:const Text('Cancelar')),
          FilledButton(onPressed:submit,child:Text(creating?'Guardar':'Continuar'))],
      );
    }));
    Future<void>.delayed(const Duration(milliseconds:350),(){first.dispose();second.dispose();});
    return result;
  }

  Future<String?> _pick(List<String> labels,{required String title,bool allowOther=false}) async {
    if(labels.isEmpty&&!allowOther)return null;
    return showDialog<String>(context:context,builder:(ctx)=>AlertDialog(
      title:Text(title),content:SizedBox(width:520,height:280,child:ListView(children:[
        for(var i=0;i<labels.length;i++)TextButton(autofocus:i==0,onPressed:()=>Navigator.pop(ctx,labels[i]),child:Text(labels[i],maxLines:2,overflow:TextOverflow.ellipsis)),
        if(allowOther)TextButton(autofocus:labels.isEmpty,onPressed:()=>Navigator.pop(ctx,'__other__'),child:const Text('Elegir otro archivo…')),
      ])),actions:[TextButton(onPressed:()=>Navigator.pop(ctx),child:const Text('Cancelar'))]));
  }

  void _message(String value){if(mounted)setState(()=>_status=value);}
  Future<void> _save(bool network) async {
    final database=context.read<AppDatabase>();
    final password=await _password(creating:true);
    if(password==null||!mounted)return;
    if(network){
      final exists=await VisionSmb.exists(VisionBackupService.fileName);
      if(!mounted)return;
      if(exists&&!await _confirm('Sobrescribir copia en red','Se sustituirá ${VisionBackupService.fileName}.',action:'Sobrescribir'))return;
      final bytes=await VisionBackupService.create(database,password);
      await VisionBackupService.writeNetwork(bytes,overwrite:exists);
      _message('Copia integral guardada en SMB: ${VisionBackupService.fileName}');
      return;
    }
    final target=await VisionBackupService.publicFile();
    final permission=await VisionBackupService.requestPublicPermission();
    if(!mounted)return;
    final bytes=await VisionBackupService.create(database,password);
    if(!mounted)return;
    if(permission){
      try{
        if(await target.exists()&&!await _confirm('Sobrescribir copia local',target.path,action:'Sobrescribir'))return;
        await VisionBackupService.writeLocal(target,bytes);
        _message('Copia integral guardada: ${target.path}');
        return;
      } on FileSystemException {
        // Never fall back to app-private storage. The system document picker
        // is the only alternate local export route.
      }
    }
    try {
      final path=await FilePickerService.instance.saveFile(dialogTitle:'Guardar copia integral',
          fileName:VisionBackupService.fileName,bytes:bytes,type:FileType.custom,allowedExtensions:['json']);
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
      source=await _pick(files,title:'Restaurar desde SMB');
      if(source==null)return;
      bytes=await VisionBackupService.readNetwork(source);
    }else{
      await VisionBackupService.requestPublicPermission();
      final files=await VisionBackupService.localBackups();
      if(!mounted)return;
      source=await _pick(files.map((f)=>f.path).toList(),title:'Restaurar copia local',allowOther:true);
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
    final password=old?'':await _password(creating:false);
    if(password==null||!mounted)return;
    final data=await VisionBackupService.decode(envelope,password);
    if(!mounted)return;
    final confirmed=await _confirm(old?'Restaurar copia IPTV antigua':'Restaurar toda la configuración',
      old?'Esta copia sustituye solo los ajustes IPTV originales. Plezy Vision se cerrará; vuelve a abrirla para aplicarlos.':
      'Se sustituirán los ajustes, perfiles, conexiones, IPTV y SMB por los de $source. No se incluyen los archivos de vídeo. Plezy Vision se cerrará; vuelve a abrirla para aplicar los cambios.',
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
        const Text('Los dos menús guardan la misma configuración integral. Las copias nuevas están cifradas.',style:TextStyle(color:Colors.white70)),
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
