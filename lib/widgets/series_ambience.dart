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
  static bool _combined=false,_musicDone=false,_noTrailer=false,_musicMissing=false;
  static Completer<void>? _musicGate;
  static String? _musicUrl;
  static double _volume=0.3;
  static String? seriesKey(MediaItem? item){
    final id=item==null?null:item.isShow?item.id:item.isSeason?(item.grandparentId??item.parentId):item.isEpisode?item.grandparentId:null;
    return id==null?null:'${item?.serverId}:$id';
  }
  static void _unlock(){final gate=_musicGate;_musicGate=null;if(gate!=null&&!gate.isCompleted)gate.complete();}
  static final _cache=<String,String?>{};
  static Future<void> _call(String method,[Map<String,dynamic>? args]) async {
    try{await _channel.invokeMethod<void>(method,args);}catch(_){}
  }
  static void _initialize(){
    if(_initialized)return;
    _initialized=true;
    _channel.setMethodCallHandler((call)async{
      if(call.arguments!=_key)return;
      if(call.method=='musicFinished'||call.method=='musicUnavailable'){if(call.method=='musicUnavailable')_musicMissing=true;_musicDone=true;_unlock();}
    });
    PlexTrailerPreview.activeTrailerUrl.addListener(_sync);
    PlexTrailerPreview.trailerFinished.addListener(_sync);
  }
  static bool get _blocked=>_trailerPending||(PlexTrailerPreview.activeTrailerUrl.value!=null&&!PlexTrailerPreview.trailerFinished.value);
  static void _sync(){
    if(_owner==null)return;
    if(PlexTrailerPreview.activeTrailerUrl.value!=null)_trailerPending=false;
    if(_combined&&_musicDone&&PlexTrailerPreview.trailerFinished.value&&_musicUrl!=null&&!_noTrailer){
      _musicDone=false;_musicGate=Completer<void>();
      unawaited(_call('restart'));
      PlexTrailerPreview.repeatAfterMusic();
      return;
    }
    if(_opened&&!_combined)unawaited(_call(_blocked?'pause':'resume'));
  }
  static bool needsTrailerFallbackDelay(MediaItem item)=>_combined&&_musicMissing&&seriesKey(item)==_key;
  static Future<void> beforeTrailer(MediaItem item)async{
    if(_key==null||seriesKey(item)!=_key)return;
    if(_combined){
      await _musicGate?.future;
      return;
    }
    _trailerPending=true;
    if(_opened)await _call('pause');
  }
  static bool waitsForMusic(MediaItem item)=>seriesKey(item)!=null&&SettingsService.instance.read(SettingsService.seriesAmbience)==SeriesAmbience.both;
  static void noTrailer(MediaItem item){
    if(seriesKey(item)!=_key||!_combined)return;
    _noTrailer=true;
    unawaited(_call('loop'));
  }
  static void trailerAborted(){_trailerPending=false;}
  static void select(Object owner,MediaItem? item,MediaServerClient? client,SeriesAmbience mode,double volume){
    _initialize();
    _release?.cancel();
    _owner=owner;
    final id=item==null?null:item.isShow?item.id:item.isSeason?(item.grandparentId??item.parentId):item.isEpisode?item.grandparentId:null;
    final key=id==null||client is! PlexClient||!(mode==SeriesAmbience.music||mode==SeriesAmbience.both)?null:'${item?.serverId}:$id';
    final combined=mode==SeriesAmbience.both;
    if(key==_key&&combined==_combined)return;
    _unlock();_combined=combined;_musicDone=false;_noTrailer=false;_musicMissing=false;_musicUrl=null;_volume=volume;
    if(key!=null&&combined)_musicGate=Completer<void>();
    final generation=++_generation;
    _delay?.cancel();_key=key;_opened=false;_trailerPending=false;
    unawaited(_call('fadeStop'));
    if(key==null||id==null||client is! PlexClient)return;
    _delay=Timer(const Duration(seconds:1),()async{
      final url=_cache.containsKey(key)?_cache[key]:await client.fetchSeriesThemeUrl(id);
      if(generation!=_generation||_owner==null)return;
      if(url==null){_musicMissing=true;_musicDone=true;_unlock();return;}
      _musicUrl=url;
      if(_cache.length>=64)_cache.remove(_cache.keys.first);
      _cache[key]=url;
      _opened=true;
      await _call('open',{'key':key,'url':url,'volume':volume,'paused':_combined?false:_blocked,'loop':!_combined||_noTrailer});
    });
  }
  static void release(Object owner){
    if(_owner!=owner)return;
    // Allow the next visible spotlight to claim the same series without a pause.
    _release?.cancel();
    _release=Timer(const Duration(seconds:3),(){
      if(_owner!=owner)return;
      _owner=null;_key=null;_opened=false;_trailerPending=false;++_generation;_delay?.cancel();_unlock();
      unawaited(_call('fadeStop'));
    });
  }
  static Future<void> stopForPlayback()async{
    _release?.cancel();_delay?.cancel();++_generation;
    _key=null;_owner=null;_opened=false;_trailerPending=false;_unlock();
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
