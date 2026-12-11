/// Conservative automatic EPG matching. Never strip channel numbers, time
/// shifts or regional variants. Ambiguities are offered for manual review.
class VisionEpgMatchIndex {
  VisionEpgMatchIndex(this.names, this.normalize) {
    for(final e in names.entries){
      for(final value in [e.key,e.value]){
        _add(_exact,_key(value,false),e.key);
        _add(_clean,_key(value,true),e.key);
        _add(_compact,_key(value,true).replaceAll(' ',''),e.key);
      }
    }
  }
  final Map<String,String> names;
  final String Function(String) normalize;
  final _exact=<String,Set<String>>{},_clean=<String,Set<String>>{},_compact=<String,Set<String>>{};
  static void _add(Map<String,Set<String>> map,String key,String id){
    if(key.isNotEmpty)(map[key]??=<String>{}).add(id);
  }
  String _key(String value,bool clean){
    var v=normalize(value).replaceAll('+',' plus ').replaceAll(RegExp(r'[^\p{L}\p{N}]+',unicode:true),' ').trim();
    if(clean){
      v=v.replaceFirst(RegExp(r'^(?:es|esp|espana|españa|spain)\s+'),'');
      v=v.replaceAll(RegExp(r'\b(?:fhd|uhd|hd|sd|hevc|h265|h264|4k|8k|1080p|720p|2160p)\b'),' ');
    }
    return v.trim().replaceAll(RegExp(r'\s+'),' ');
  }
  (String?,bool) match(List<String> aliases){
    // Name and original name are evaluated together, not a stale tvg-id.
    final labels=aliases.take(2).where((v)=>v.trim().isNotEmpty).toList();
    for(final mode in [0,1,2]){
      final map=mode==0?_exact:mode==1?_clean:_compact;
      final ids=<String>{};
      for(final label in labels){
        var key=_key(label,mode!=0);
        if(mode==2)key=key.replaceAll(' ','');
        if(key.isNotEmpty)ids.addAll(map[key]??const <String>{});
      }
      if(ids.length==1)return (ids.first,mode!=2);
      if(ids.length>1)return (ids.first,false);
    }
    // A non-matching M3U tvg-id may still normalize to a guide identifier.
    // Treat that as a suggestion, not a confirmed match.
    if(aliases.length>2){
      final key=_key(aliases[2],true);
      final ids=_clean[key]??const <String>{};
      if(key.isNotEmpty&&ids.isNotEmpty)return (ids.first,false);
    }
    return (null,false);
  }
}
