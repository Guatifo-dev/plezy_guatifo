/// Conservative complete-phrase translation. Unknown narration is unchanged.
class VisionFootballSpanish {
  static const labels=<String,String>{
    'goal':'Gol','normal goal':'Gol','own goal':'Gol en propia puerta','penalty':'Gol de penalti','missed penalty':'Penalti fallado','yellow card':'Tarjeta amarilla','red card':'Tarjeta roja','second yellow card':'Segunda amarilla','yellow red card':'Segunda amarilla','substitution':'Sustitución','goal cancelled':'Gol anulado','goal disallowed':'Gol anulado','penalty confirmed':'Penalti confirmado','goal confirmed':'Gol confirmado','penalty cancelled':'Penalti anulado','var review':'Revisión del VAR','var decision':'Decisión del VAR','attempt saved':'Disparo detenido','attempt missed':'Disparo fallado','attempt blocked':'Disparo bloqueado','corner':'Córner','offside':'Fuera de juego','foul':'Falta',
  };
  static String description(String source){
    final original=source.trim();
    if(original.isEmpty)return source;
    final exact=labels[original.toLowerCase()];if(exact!=null)return exact;
    final shortEvent=RegExp(r"^(penalty\s*-\s*(?:scored|missed|saved)|goal\s*-\s*scored)(?:\s+at\s+(\d+(?:\+\d+)?)[′'])?$",caseSensitive:false).firstMatch(original);
    if(shortEvent!=null){
      final kind=shortEvent.group(1)!.toLowerCase();
      final label=kind.startsWith('goal')?'Gol':kind.endsWith('scored')?'Gol de penalti':'Penalti fallado';
      return shortEvent.group(2)==null?label:label+' en el minuto '+shortEvent.group(2)!;
    }
    // Do not substitute fragments: every word of the action must match.
    final penalty=RegExp(r'^(.+?) converts the penalty with a (right|left)[ -]footed shot to the (bottom|top) (right|left) corner[.]?$',caseSensitive:false).firstMatch(original);
    if(penalty!=null){
      final foot=penalty.group(2)!.toLowerCase()=='right'?'derecha':'izquierda';
      final height=penalty.group(3)!.toLowerCase()=='bottom'?'inferior':'superior';
      final side=penalty.group(4)!.toLowerCase()=='right'?'derecha':'izquierda';
      return '${penalty.group(1)} transforma el penalti con un disparo con la pierna $foot a la esquina $height $side.';
    }
    final card=RegExp(r'^(.+?) is shown the (yellow|red) card(?: for a (bad foul|foul))?[.]?$',caseSensitive:false).firstMatch(original);
    if(card!=null){
      final color=card.group(2)!.toLowerCase()=='yellow'?'amarilla':'roja';
      final reason=card.group(3)==null?'':card.group(3)!.toLowerCase()=='bad foul'?' por una falta grave':' por una falta';
      return '${card.group(1)} recibe tarjeta $color$reason.';
    }
    final offside=RegExp(r'^Offside, (.+?)[.]?$',caseSensitive:false).firstMatch(original);
    if(offside!=null&&!offside.group(1)!.contains('.'))return 'Fuera de juego, ${offside.group(1)}.';
    final foul=RegExp(r'^Foul by (.+?)[.]?$',caseSensitive:false).firstMatch(original);
    if(foul!=null&&!foul.group(1)!.contains('.'))return 'Falta de ${foul.group(1)}.';
    final substitution=RegExp(r'^Substitution, (.+?)[.] (.+?) replaces (.+?)[.]?$',caseSensitive:false).firstMatch(original);
    if(substitution!=null&&!substitution.group(3)!.contains('.'))return 'Sustitución en ${substitution.group(1)}. Entra ${substitution.group(2)} por ${substitution.group(3)}.';
    final shot=RegExp(r'^(.+?) (right|left)[ -]footed shot from (outside the box|the centre of the box|the center of the box|the right side of the box|the left side of the box|very close range) (is saved|is blocked|misses to the left|misses to the right|is too high)[.]?$',caseSensitive:false).firstMatch(original);
    if(shot!=null){
      final foot=shot.group(2)!.toLowerCase()=='right'?'derecha':'izquierda';
      final place=switch(shot.group(3)!.toLowerCase()){'outside the box'=>'fuera del área','the centre of the box'||'the center of the box'=>'el centro del área','the right side of the box'=>'el lado derecho del área','the left side of the box'=>'el lado izquierdo del área',_=>'muy cerca de la portería'};
      final result=switch(shot.group(4)!.toLowerCase()){'is saved'=>'es detenido','is blocked'=>'es bloqueado','misses to the left'=>'se marcha a la izquierda','misses to the right'=>'se marcha a la derecha',_=>'se marcha por encima'};
      final origin=shot.group(3)!.toLowerCase()=='outside the box'?place:'desde $place';
      return 'El disparo de ${shot.group(1)} con la pierna $foot $origin $result.';
    }
    return source;
  }
  // ESPN summary sentences can repeat the name, team, action and clock
  // already displayed in the row. Match the entire sentence, not fragments:
  // a reason, assist, VAR decision or other extra information must survive.
  static bool _redundantEventNarration({required String player,required String team,required String type,required String detail,required String sourceType,required String sourceText,required bool translate,int? elapsed,int? extra}){
    if(player.trim().isEmpty||type.toLowerCase()=='subst'||sourceText.trim().isEmpty)return false;
    final rawLabel=detail.trim().isNotEmpty?detail:type;
    final kind=sourceType.trim().isNotEmpty?sourceType.trim():rawLabel.trim();
    if(kind.isEmpty)return false;
    if(translate&&description(kind).toLowerCase()!=description(rawLabel).toLowerCase())return false;
    final name=RegExp.escape(player.trim()),teamName=RegExp.escape(team.trim());
    final prefix=teamName.isEmpty?name:name+r'(?:\s+\('+teamName+r'\))?';
    final action=RegExp.escape(kind);
    final minute=RegExp(r"\s+at\s+(\d+)(?:['′]?\s*\+\s*(\d+))?['′]?\s*[.]?$",caseSensitive:false).firstMatch(sourceText.trim());
    var body=sourceText.trim();
    if(minute!=null){
      if(elapsed==null||int.tryParse(minute.group(1)!)!=elapsed||(int.tryParse(minute.group(2)??'0')??0)!=(extra??0))return false;
      body=body.substring(0,minute.start).trim();
    }
    return RegExp(r'^(?:'+prefix+r'\s+)?'+action+r'[.]?$',caseSensitive:false).hasMatch(body);
  }

  /// Keep meaningful source narration, even if it cannot be translated.
  static ({String title,String secondary}) eventPresentation({required String type,required String detail,required String player,required String assist,required String sourceType,required String sourceText,required bool translate,String team='',int? elapsed,int? extra}){
    final substitution=type.toLowerCase()=='subst';
    final rawLabel=detail.trim().isNotEmpty?detail:type;
    final label=translate?(substitution?'Sustitución':description(rawLabel)):(sourceType.trim().isNotEmpty?sourceType:rawLabel);
    final narration=sourceText.trim().isEmpty?'':translate?description(sourceText):sourceText;
    final primary=player.trim().isNotEmpty?player:narration.isNotEmpty?narration:label;
    final descriptions=<String>[];
    void add(String value){
      if(value.trim().isEmpty||value.trim().toLowerCase()==primary.trim().toLowerCase()||descriptions.any((v)=>v.trim().toLowerCase()==value.trim().toLowerCase()))return;
      descriptions.add(value);
    }
    if(player.trim().isNotEmpty){
      add(label);
      // The unstructured description may contain the other player in a
      // substitution, the scorer, or other information absent from athletes.
      if(!_redundantEventNarration(player:player,team:team,type:type,detail:detail,sourceType:sourceType,sourceText:sourceText,translate:translate,elapsed:elapsed,extra:extra))add(narration);
    }else if(narration.isNotEmpty){
      add(label);
    }
    if(assist.trim().isNotEmpty)add(substitution?(translate?'Cambio: ':'Substitution: ')+assist:(translate?'Asistencia: ':'Assist: ')+assist);
    return (title:primary,secondary:descriptions.join(' · '));
  }
  static String position(String source)=>const {'G':'POR','GK':'POR','D':'DEF','DF':'DEF','CB':'DFC','LB':'LI','RB':'LD','M':'MED','MF':'MED','CM':'MC','DM':'MCD','AM':'MCO','F':'DEL','FW':'DEL','ST':'DC','CF':'DC','LW':'EI','RW':'ED'}[source.toUpperCase()]??source;
}
