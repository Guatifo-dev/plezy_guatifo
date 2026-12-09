import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../media/media_item.dart';
import '../media/media_item_types.dart';
import '../media/media_server_client.dart';
import '../services/plex_client.dart';
import '../services/settings_service.dart';
import 'plex_trailer_preview.dart';
import 'settings_builder.dart';

/// One music session across Discover and the series detail route.
abstract final class SeriesAmbienceSession {
  static const _channel=MethodChannel('com.guatifo.plezy/series_theme');
  static Object? _owner;
  static String? _key;
  static Timer? _delay,_release;
  static int _generation=0;
  static bool _opened=false,_trailerPending=false,_initialized=false;
  static final _cache=<String,String?>{};
  static Future<void> _call(String method,[Map<String,dynamic>? args]) async {
    try{await _channel.invokeMethod<void>(method,args);}catch(_){}
  }
  static void _initialize(){
    if(_initialized)return;
    _initialized=true;
    PlexTrailerPreview.activeTrailerUrl.addListener(_sync);
    PlexTrailerPreview.trailerFinished.addListener(_sync);
  }
  static bool get _blocked=>_trailerPending||(PlexTrailerPreview.activeTrailerUrl.value!=null&&!PlexTrailerPreview.trailerFinished.value);
  static void _sync(){
    if(!_opened||_owner==null)return;
    if(PlexTrailerPreview.activeTrailerUrl.value!=null)_trailerPending=false;
    unawaited(_call(_blocked?'pause':'resume'));
  }
  static Future<void> beforeTrailer()async{
    if(_key==null)return;
    _trailerPending=true;
    if(_opened)await _call('pause');
  }
  static void trailerAborted(){_trailerPending=false;_sync();}
  static void select(Object owner,MediaItem? item,MediaServerClient? client,SeriesAmbience mode,double volume){
    _initialize();
    _release?.cancel();
    _owner=owner;
    final id=item==null?null:item.isShow?item.id:item.isSeason?(item.grandparentId??item.parentId):item.isEpisode?item.grandparentId:null;
    final key=id==null||client is! PlexClient||!(mode==SeriesAmbience.music||mode==SeriesAmbience.both)?null:'${item?.serverId}:$id';
    if(key==_key)return;
    final generation=++_generation;
    _delay?.cancel();_key=key;_opened=false;_trailerPending=false;
    unawaited(_call('fadeStop'));
    if(key==null||id==null||client is! PlexClient)return;
    _delay=Timer(const Duration(seconds:1),()async{
      final url=_cache.containsKey(key)?_cache[key]:await client.fetchSeriesThemeUrl(id);
      if(generation!=_generation||_owner==null)return;
      if(url==null)return;
      if(_cache.length>=64)_cache.remove(_cache.keys.first);
      _cache[key]=url;
      _opened=true;
      await _call('open',{'key':key,'url':url,'volume':volume,'paused':_blocked});
    });
  }
  static void release(Object owner){
    if(_owner!=owner)return;
    // Allow the next visible spotlight to claim the same series without a pause.
    _release?.cancel();
    _release=Timer(const Duration(milliseconds:250),(){
      if(_owner!=owner)return;
      _owner=null;_key=null;_opened=false;_trailerPending=false;++_generation;_delay?.cancel();
      unawaited(_call('fadeStop'));
    });
  }
  static Future<void> stopForPlayback()async{
    _release?.cancel();_delay?.cancel();++_generation;
    _key=null;_owner=null;_opened=false;_trailerPending=false;
    await _call('stop');
  }
}

class SeriesAmbienceHost extends StatefulWidget {
  const SeriesAmbienceHost({super.key,required this.item,required this.client,required this.enabled,required this.child});
  final MediaItem? item;
  final MediaServerClient? client;
  final bool enabled;
  final Widget child;
  @override
  State<SeriesAmbienceHost> createState()=>_SeriesAmbienceHostState();
}

class _SeriesAmbienceHostState extends State<SeriesAmbienceHost> with WidgetsBindingObserver {
  final _owner=Object();
  bool _foreground=true;
  @override
  void initState(){super.initState();WidgetsBinding.instance.addObserver(this);}
  @override
  void didChangeAppLifecycleState(AppLifecycleState state){
    _foreground=state==AppLifecycleState.resumed;
    if(!_foreground){unawaited(SeriesAmbienceSession.stopForPlayback());}
    if(mounted)setState((){});
  }
  @override
  void dispose(){WidgetsBinding.instance.removeObserver(this);SeriesAmbienceSession.release(_owner);super.dispose();}
  @override
  Widget build(BuildContext context){
    final active=widget.enabled&&_foreground&&TickerMode.of(context)&&(ModalRoute.of(context)?.isCurrent??true);
    return SettingValueBuilder<SeriesAmbience>(
      pref:SettingsService.seriesAmbience,
      builder:(context,mode,_)=>SettingValueBuilder<SeriesThemeVolume>(
        pref:SettingsService.seriesThemeVolume,
        builder:(context,volume,_){
          WidgetsBinding.instance.addPostFrameCallback((_){
            if(!mounted)return;
            if(active&&widget.enabled&&(ModalRoute.of(this.context)?.isCurrent??true)){
              SeriesAmbienceSession.select(_owner,widget.item,widget.client,mode,(volume.index+1)/10.0);
              if((mode==SeriesAmbience.music||mode==SeriesAmbience.off)&&PlexTrailerPreview.isActiveFor(widget.item)){
                unawaited(PlexTrailerPreview.stop());
              }
            }else{SeriesAmbienceSession.release(_owner);}
          });
          return widget.child;
        },
      ),
    );
  }
}
