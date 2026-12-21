/// Shared search terms and conservative ranking for manual and bulk EPG search.
List<String> visionEpgSearchTerms(String query,String Function(String) normalize)=>
    normalize(query).trim().split(RegExp(r'\s+')).where((t)=>t.isNotEmpty).toList();

bool visionEpgSearchMatches(String normalizedHaystack,List<String> terms)=>
    terms.every((term)=>normalizedHaystack.contains(term));

class VisionEpgMatchIndex {
  VisionEpgMatchIndex(this.names,this.normalize){
    for(final e in names.entries){
      final label=_key(e.value,true),id=_key(e.key,true);
      _entries[e.key]=(label,id,normalize(e.value+' '+e.key));
      for(final value in [e.key,e.value]){
        _add(_exact,_key(value,false),e.key);
        _add(_clean,_key(value,true),e.key);
        _add(_compact,_key(value,true).replaceAll(' ',''),e.key);
      }
      for(final word in {...label.split(' '),...id.split(' ')}){
        if(word.isNotEmpty)_add(_words,word,e.key);
      }
    }
  }
  final Map<String,String> names;
  final String Function(String) normalize;
  final _entries=<String,(String,String,String)>{};
  final _exact=<String,Set<String>>{},_clean=<String,Set<String>>{},_compact=<String,Set<String>>{},_words=<String,Set<String>>{};
  static void _add(Map<String,Set<String>> map,String key,String id){
    if(key.isNotEmpty)(map[key]??=<String>{}).add(id);
  }
  String _key(String value,bool clean){
    var v=normalize(value).replaceAll('+',' plus ').replaceAll(RegExp(r'[^a-z0-9ñçà-ž]+'),' ').trim();
    if(clean){
      v=v.replaceFirst(RegExp(r'^(?:es|esp|espana|españa|spain)\s+'),'');
      v=v.replaceAll(RegExp(r'\b(?:fhd|uhd|hd|sd|hevc|h265|h264|4k|8k|1080p|720p|2160p)\b'),' ');
      v=v.replaceFirst(RegExp(r'\s+(?:es|esp|espana|españa|spain)$'),'');
    }
    return v.trim().replaceAll(RegExp(r'\s+'),' ');
  }
  Set<String> _numbers(String value)=>RegExp(r'\d+').allMatches(value).map((m)=>m.group(0)!).toSet();
  bool _compatible(String query,String candidate){
    final a=_numbers(query),b=_numbers(candidate);
    return a.length==b.length&&a.containsAll(b)&&query.contains('plus')==candidate.contains('plus');
  }
  bool _generic(String word)=>const {'canal','channel','tv','television','deportes','sports','cine','series','es','esp','spain','plus'}.contains(word);
  int _partialScore(String query,String candidate,String haystack){
    if(query.isEmpty||candidate.isEmpty||!_compatible(query,candidate))return 0;
    if(query==candidate)return 100;
    final q=query.split(' ').where((v)=>v.isNotEmpty).toSet();
    final c=candidate.split(' ').where((v)=>v.isNotEmpty).toSet();
    final common=q.intersection(c);
    final strong=common.where((v)=>v.length>=2&&!_generic(v)&&!RegExp(r'^\d+$').hasMatch(v)).length;
    if(q.every(c.contains)&&strong>0)return 80-(c.length-q.length).clamp(0,15).toInt();
    if(c.every(q.contains)&&strong>0)return 70-(q.length-c.length).clamp(0,15).toInt();
    final terms=visionEpgSearchTerms(query,normalize);
    if(terms.isNotEmpty&&visionEpgSearchMatches(haystack,terms)&&q.any((v)=>v.length>=3&&!_generic(v)))return 55;
    if(strong>0&&common.length*2>=q.length+c.length-1)return 40+strong*5;
    return 0;
  }
  (String?,bool) match(List<String> aliases){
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
    final queries=labels.map((v)=>_key(v,true)).where((v)=>v.isNotEmpty).toSet();
    if(aliases.length>2){
      final key=_key(aliases[2],true);
      final ids=_clean[key]??const <String>{};
      if(key.isNotEmpty&&ids.isNotEmpty)return (ids.first,false);
    }
    String? best;
    var bestScore=0;
    final pool=<String>{};
    for(final query in queries){
      for(final word in query.split(' ')){
        if(word.length>=2&&!_generic(word))pool.addAll(_words[word]??const <String>{});
      }
    }
    void rank(Iterable<String> ids){
      for(final id in ids){
        final entry=_entries[id]!;
        for(final query in queries){
          final score=_partialScore(query,entry.$1,entry.$3);
          final idScore=_partialScore(query,entry.$2,entry.$3)-8;
          final value=score>idScore?score:idScore;
          if(value>bestScore){bestScore=value;best=id;}
        }
      }
    }
    rank(pool);
    if(best==null)rank(_entries.keys.where((id)=>!pool.contains(id)));
    return (best,false);
  }
}
