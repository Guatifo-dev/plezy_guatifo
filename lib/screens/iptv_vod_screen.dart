import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../models/iptv_vod_item.dart';
import '../services/iptv_vod_catalog_service.dart';

class IptvVodScreen extends StatefulWidget {
  final int initialTab;
  const IptvVodScreen({super.key, this.initialTab = 0});
  @override
  State<IptvVodScreen> createState() => _IptvVodScreenState();
}

class _IptvVodScreenState extends State<IptvVodScreen> {
  final _service = IptvVodCatalogService();
  late Future<List<IptvVodItem>> _catalog = _service.load();
  late int _tab = widget.initialTab.clamp(0, 1).toInt();
  String _query = '';

  Future<void> _refresh() async {
    final next = _service.load(refresh: true);
    setState(() => _catalog = next);
    await next;
  }

  Future<void> _configureGroups() async {
    final groupsFuture = _service.loadGroups();
    final groups = await groupsFuture;
    if (!mounted) return;
    final prefs = await SharedPreferences.getInstance();
    Map<String, Map<String, List<String>>> selected = {};
    try {
      final raw = jsonDecode(prefs.getString(IptvVodCatalogService.selectionKey) ?? '{}') as Map;
      selected = raw.map((key,value) {
        final map=value as Map;
        return MapEntry('$key', {
          'movie': (map['movie'] as List? ?? const []).whereType<String>().toList(),
          'series': (map['series'] as List? ?? const []).whereType<String>().toList(),
        });
      });
    } catch (_) {}
    selected = {
      for(final entry in groups.entries)
        entry.key: {
          'movie': List<String>.from(selected[entry.key]?['movie'] ?? const []),
          'series': List<String>.from(selected[entry.key]?['series'] ?? const []),
        }
    };
    final draft = <String, Map<String, List<String>>>{
      for(final entry in selected.entries)
        entry.key: {
          'movie': List<String>.from(entry.value['movie']!),
          'series': List<String>.from(entry.value['series']!),
        }
    };
    final sources = jsonDecode(prefs.getString('vision_iptv_lists') ?? '[]') as List? ?? [];
    final names = {for(final row in sources.whereType<Map>()) '${row['id']}': '${row['name']??'Lista IPTV'}'};
    var kind = _tab;
    final saved = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => StatefulBuilder(builder: (ctx, update) {
        final hasGroups = groups.values.any((v)=>(v['movie']??[]).isNotEmpty||(v['series']??[]).isNotEmpty);
        return AlertDialog(
          title: const Text('Grupos de VOD por lista IPTV'),
          content: SizedBox(width:560,height:MediaQuery.sizeOf(ctx).height*.65,
            child: Column(children:[
              SegmentedButton<int>(
                segments: const [
                  ButtonSegment(value:0,label:Text('Películas'),icon:Icon(Icons.movie)),
                  ButtonSegment(value:1,label:Text('Series'),icon:Icon(Icons.tv)),
                ],
                selected:{kind},onSelectionChanged:(v)=>update(()=>kind=v.first)),
              const SizedBox(height:8),
              Expanded(child: ListView(
                children:[
                  for(final entry in groups.entries) ...[
                    Padding(padding:const EdgeInsets.only(top:12,bottom:4),
                      child:Text(names[entry.key]??'Lista IPTV',style:Theme.of(ctx).textTheme.titleMedium)),
                    Row(children:[
                      TextButton(onPressed:()=>update(()=>draft[entry.key]![kind==0?'movie':'series']=List<String>.from(entry.value[kind==0?'movie':'series']??const [])),child:const Text('Todos')),
                      TextButton(onPressed:()=>update(()=>draft[entry.key]![kind==0?'movie':'series']=[]),child:const Text('Ninguno')),
                    ]),
                    for(final group in entry.value[kind==0?'movie':'series']??const <String>[])
                      CheckboxListTile(
                        dense:true,contentPadding:EdgeInsets.zero,
                        title:Text(group),
                        value:(draft[entry.key]![kind==0?'movie':'series'] ?? const <String>[]).contains(group),
                        onChanged:(v)=>update((){
                          final list=draft[entry.key]![kind==0?'movie':'series'] ?? <String>[];
                          draft[entry.key]![kind==0?'movie':'series'] = list;
                          if(v==true&&!list.contains(group))list.add(group);
                          if(v!=true)list.remove(group);
                        })),
                  ],
                ],
              )),
              if(!hasGroups) const Text('No se pudieron obtener grupos VOD de las listas activas.'),
            ])),
          actions:[
            TextButton(onPressed:()=>Navigator.pop(ctx,false),child:const Text('Cancelar')),
            FilledButton(onPressed:()=>Navigator.pop(ctx,true),child:const Text('Guardar selección')),
          ],
        );
      }),
    );
    if(saved==true){
      await _service.saveSelections(draft);
      await _refresh();
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('IPTV · Películas y series'),
        actions: [
          IconButton(tooltip:'Elegir grupos VOD',onPressed:_configureGroups,icon:const Icon(Icons.filter_list)),
          IconButton(tooltip:'Actualizar catálogo',onPressed:_refresh,icon:const Icon(Icons.refresh)),
        ],
      ),
      body: Column(children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 12, 20, 8),
          child: Row(children: [
            Expanded(child: SegmentedButton<int>(
              segments: const [
                ButtonSegment(value: 0, label: Text('Películas'), icon: Icon(Icons.movie)),
                ButtonSegment(value: 1, label: Text('Series'), icon: Icon(Icons.tv)),
              ],
              selected: {_tab},
              onSelectionChanged: (value) => setState(() => _tab = value.first),
            )),
          ]),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 8),
          child: TextField(
            decoration: const InputDecoration(prefixIcon: Icon(Icons.search),hintText:'Buscar en el catálogo',border:OutlineInputBorder()),
            onChanged:(value)=>setState(()=>_query=value.trim().toLowerCase()),
          ),
        ),
        Expanded(child: FutureBuilder<List<IptvVodItem>>(
          future:_catalog,
          builder:(context,snapshot){
            if(snapshot.connectionState==ConnectionState.waiting)return const Center(child:CircularProgressIndicator());
            if(snapshot.hasError)return Center(child:Text('No se pudo cargar el catálogo: ${snapshot.error}'));
            final kind=_tab==0?IptvVodKind.movie:IptvVodKind.series;
            final items=(snapshot.data??const <IptvVodItem>[]).where((item)=>item.kind==kind&&item.title.toLowerCase().contains(_query)).toList();
            if(items.isEmpty)return Center(child:Padding(padding:const EdgeInsets.all(24),child:Column(mainAxisSize:MainAxisSize.min,children:[
              const Icon(Icons.filter_list,size:42),
              const SizedBox(height:12),
              const Text('No hay contenido de los grupos seleccionados.'),
              const SizedBox(height:8),
              FilledButton.icon(onPressed:_configureGroups,icon:const Icon(Icons.tune),label:const Text('Elegir grupos VOD')),
            ])));
            return GridView.builder(
              padding:const EdgeInsets.all(20),
              gridDelegate:const SliverGridDelegateWithMaxCrossAxisExtent(maxCrossAxisExtent:190,childAspectRatio:.62,crossAxisSpacing:14,mainAxisSpacing:18),
              itemCount:items.length,
              itemBuilder:(context,index){
                final item=items[index];
                return Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
                  Expanded(child:ClipRRect(borderRadius:BorderRadius.circular(8),child:item.posterUrl==null
                    ?Container(color:Theme.of(context).colorScheme.surfaceContainerHighest,child:const Center(child:Icon(Icons.movie,size:42)))
                    :Image.network(item.posterUrl!,fit:BoxFit.cover,width:double.infinity,errorBuilder:(_,__,___)=>const Center(child:Icon(Icons.broken_image))))),
                  const SizedBox(height:7),
                  Text(item.title,maxLines:2,overflow:TextOverflow.ellipsis,style:Theme.of(context).textTheme.titleSmall),
                  if(item.year!=null)Text('${item.year}',style:Theme.of(context).textTheme.bodySmall),
                ]);
              },
            );
          },
        )),
      ]),
    );
  }
}
