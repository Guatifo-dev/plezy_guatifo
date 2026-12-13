import 'package:flutter_test/flutter_test.dart';
import 'package:plezy/services/vision_football_api.dart';
import 'package:plezy/services/vision_hypermotion_calendar.dart';
import 'package:plezy/services/vision_football_spanish.dart';

void main() {
  final kickoff = DateTime.utc(2026, 12, 12, 18);
  final time = kickoff.add(const Duration(minutes: 50));
  VisionFootballFixture fixture({
    String provider = 'API-Football',
    int? home = 1,
    int? away = 0,
    String status = '2H',
    DateTime? observed,
    DateTime? sourceTime,
    int? minute = 50,
  }) => VisionFootballFixture(
    id: provider == 'API-Football' ? 1 : -2,
    home: 'Real Madrid', away: 'Barcelona',
    homeLogo: '', awayLogo: '', homeId: 1, awayId: 2,
    kickoff: kickoff, homeGoals: home, awayGoals: away,
    status: status, minute: minute, league: 'LaLiga', leagueId: 140,
    updatedAt: observed ?? time, sourceUpdatedAt: sourceTime,
    provider: provider,
  );

  test('ESPN event classification never reads red inside scored', (){
    final cases=<String,(String,String)>{
      "Penalty - Scored at 38'":('Goal','Penalty'),
      'Penalty - Missed':('Goal','Missed Penalty'),
      'Penalty - Saved':('Goal','Missed Penalty'),
      'Goal - Scored':('Goal','Normal Goal'),
      'Own Goal':('Goal','Own Goal'),
      'Red Card':('Card','Red Card'),
      'Yellow Card':('Card','Yellow Card'),
      'Second Yellow Card':('Card','Second Yellow Card'),
      'Yellow Red Card':('Card','Second Yellow Card'),
      'Penalty Confirmed':('Var','Penalty Confirmed'),
      'Goal Disallowed':('Var','Goal Cancelled'),
      'Penalty Awarded':('Other','Penalty Awarded'),
    };
    for(final entry in cases.entries){
      final event=VisionFootballApi.classifyEspnEvent(entry.key);
      expect((event.type,event.detail),entry.value,reason:entry.key);
    }
    final original="Penalty - Scored at 38'";
    final f=fixture(provider:'ESPN');
    final d=VisionFootballApi.normalizeEspnDetail({'keyEvents':[{'type':{'text':'Penalty - Scored'},'text':original,'team':{'id':'1'},'clock':{'displayValue':"38'"},'scoringPlay':true}]},f,time);
    expect(d.events.single['detail'],'Penalty');
    expect(d.events.single['sourceText'],original);
    expect(d.events.single['sourceType'],'Penalty - Scored');
    expect(d.events.single['_espnEventVersion'],2);
    expect(VisionFootballSpanish.description(original),'Gol de penalti en el minuto 38');
  });

  test('ESPN summary display removes only fully redundant narration', (){
    final cases=[
      (type:'Goal',detail:'Normal Goal',kind:'Goal',name:'Pepe Sanchez',team:'Albacete',minute:83,extra:0,text:"Pepe Sanchez (Albacete) Goal at 83'.",label:'Gol'),
      (type:'Card',detail:'Yellow Card',kind:'Yellow Card',name:'Javi Muñoz',team:'Almería',minute:90,extra:6,text:"Javi Muñoz (Almería) Yellow Card at 90'+6'",label:'Tarjeta amarilla'),
      (type:'Goal',detail:'Penalty',kind:'Penalty - Scored',name:'Juan Perez',team:'Cadiz',minute:38,extra:0,text:"Juan Perez (Cadiz) Penalty - Scored at 38'",label:'Gol de penalti'),
      (type:'Var',detail:'Goal Cancelled',kind:'Goal Disallowed',name:'Juan Perez',team:'Cadiz',minute:42,extra:0,text:"Juan Perez (Cadiz) Goal Disallowed at 42'",label:'Gol anulado'),
    ];
    for(final c in cases){
      for(final translate in [true,false]){
        final display=VisionFootballSpanish.eventPresentation(type:c.type,detail:c.detail,player:c.name,assist:'',sourceType:c.kind,sourceText:c.text,translate:translate,team:c.team,elapsed:c.minute,extra:c.extra);
        expect(display.title,c.name);
        expect(display.secondary,translate?c.label:c.kind);
      }
    }
  });
  test('ESPN event descriptions with new information are preserved', (){
    final reasons=[
      "Javi Muñoz is shown the yellow card for a bad foul.",
      "Javi Muñoz (Almería) Yellow Card at 90'+6' for dissent.",
      "Javi Muñoz (Almería) Yellow Card at 90'+5'",
      "Another Player (Almería) Yellow Card at 90'+6'",
    ];
    for(final reason in reasons){
      final display=VisionFootballSpanish.eventPresentation(type:'Card',detail:'Yellow Card',player:'Javi Muñoz',assist:'',sourceType:'Yellow Card',sourceText:reason,translate:true,team:'Almería',elapsed:90,extra:6);
      expect(display.secondary,contains(VisionFootballSpanish.description(reason)));
    }
    final goal=VisionFootballSpanish.eventPresentation(type:'Goal',detail:'Normal Goal',player:'Pepe Sanchez',assist:'Juan Perez',sourceType:'Goal',sourceText:"Pepe Sanchez (Albacete) Goal at 83'",translate:true,team:'Albacete',elapsed:83);
    expect(goal.secondary,'Gol · Asistencia: Juan Perez');
  });

  test('ESPN narration with no structured player is never discarded', (){
    const narration='Goal! Cadiz 2, Granada 0. Juan Perez scores.';
    final f=fixture(provider:'ESPN');
    final d=VisionFootballApi.normalizeEspnDetail({'keyEvents':[{'type':{'text':'Goal'},'text':narration,'team':{'id':'1'},'clock':{'displayValue':"38'"}}]},f,time);
    final event=d.events.single;
    expect(event['sourceText'],narration);
    for(final translate in [true,false]){
      final display=VisionFootballSpanish.eventPresentation(type:'Goal',detail:'Normal Goal',player:'',assist:'',sourceType:'Goal',sourceText:event['sourceText'] as String,translate:translate);
      expect(display.title,narration);
      expect(display.secondary,translate?'Gol':'Goal');
    }
  });
  test('substitution retains both players with translation on and off', (){
    const narration='Substitution, Cadiz. Juan Perez replaces Luis Garcia.';
    final spanish=VisionFootballSpanish.eventPresentation(type:'subst',detail:'Substitution',player:'',assist:'',sourceType:'Substitution',sourceText:narration,translate:true);
    expect(spanish.title,'Sustitución en Cadiz. Entra Juan Perez por Luis Garcia.');
    final english=VisionFootballSpanish.eventPresentation(type:'subst',detail:'Substitution',player:'',assist:'',sourceType:'Substitution',sourceText:narration,translate:false);
    expect(english.title,narration);
    final partial=VisionFootballSpanish.eventPresentation(type:'subst',detail:'Substitution',player:'Juan Perez',assist:'',sourceType:'Substitution',sourceText:narration,translate:true);
    expect(partial.title,'Juan Perez');
    expect(partial.secondary,contains('Luis Garcia'));
  });
  test('ESPN substitutes recover outgoing name from matching commentary only', (){
    final f=fixture(provider:'ESPN');
    final event={'type':{'text':'Substitution'},'team':{'id':'1'},'clock':{'displayValue':"65'"},'athletesInvolved':[{'displayName':'Juan Perez'}]};
    final commentary=[
      {'time':{'displayValue':"65'"},'text':'Substitution, Barcelona. Juan Perez replaces Wrong Player.'},
      {'time':{'displayValue':"65'"},'text':'Substitution, Real Madrid. Other Player replaces Another Player.'},
      {'time':{'displayValue':"64'"},'text':'Substitution, Real Madrid. Juan Perez replaces Earlier Player.'},
      {'time':{'displayValue':"65'"},'text':'Substitution, Real Madrid. Juan Perez replaces Luis Garcia.'},
    ];
    final d=VisionFootballApi.normalizeEspnDetail({'keyEvents':[event],'commentary':commentary},f,time);
    expect(d.events.single['player']['name'],'Juan Perez');
    expect(d.events.single['assist']['name'],'Luis Garcia');
    expect(d.events.single['_espnSubstitutionVersion'],2);
    expect(d.events.single['sourceText'],commentary.last['text']);
    final ambiguous=VisionFootballApi.normalizeEspnDetail({'keyEvents':[event],'commentary':[...commentary,{'time':{'displayValue':"65'"},'text':'Substitution, Real Madrid. Juan Perez replaces Different Player.'}]},f,time);
    expect(ambiguous.events.single['assist']['name'],'');
    final missing=VisionFootballApi.normalizeEspnDetail({'keyEvents':[event]},f,time);
    expect(missing.events.single['assist']['name'],'');
  });
  test('ESPN direct replacement narration determines direction and added time', (){
    final f=fixture(provider:'ESPN');
    final event={'type':{'text':'Substitution'},'team':{'id':'1'},'clock':{'displayValue':"90'+2'"},'text':'Substitution, Real Madrid. Juan Perez replaces Luis Garcia.','athletesInvolved':[{'displayName':'Luis Garcia'},{'displayName':'Juan Perez'}]};
    final d=VisionFootballApi.normalizeEspnDetail({'keyEvents':[event]},f,time);
    expect(d.events.single['player']['name'],'Juan Perez');
    expect(d.events.single['assist']['name'],'Luis Garcia');
    expect(d.events.single['time']['extra'],2);
  });

  test('ESPN summary participants and explicit roster links recover real substitutions', (){
    final f=fixture(provider:'ESPN');
    Map<String,dynamic> p(String id,String name)=>{'athlete':{'id':id,'displayName':name}};
    final kopotun=p('394420','Vladyslav Kopotun'),izeta=p('354205','Urko Izeta');
    final sierra=p('259821','Gregorio Sierra'),luengo=p('245822','Oier Luengo'),saul=p('332595','Saúl del Cerro');
    Map<String,dynamic> event(String minute,List<Map> participants)=>{'type':{'text':'Substitution'},'team':{'id':'1'},'clock':{'displayValue':minute},'participants':participants};
    final roster={'team':{'id':'1'},'roster':[
      {...kopotun,'subbedIn':true,'subbedInFor':izeta},
      {...izeta,'subbedOut':true,'subbedOutFor':kopotun},
      {...sierra,'subbedIn':true,'subbedOut':true,'subbedInFor':luengo,'subbedOutFor':saul},
      {...luengo,'subbedOutFor':sierra},
      {...saul,'subbedInFor':sierra},
    ]};
    final d=VisionFootballApi.normalizeEspnDetail({'rosters':[roster],'keyEvents':[
      event("65'",[sierra,luengo]),
      event("75'",[kopotun,izeta]),
      event("76'",[saul,sierra]),
    ]},f,time);
    expect(d.events.map((e)=>(e['player']['name'],e['assist']['name'])).toList(),[
      ('Gregorio Sierra','Oier Luengo'),
      ('Vladyslav Kopotun','Urko Izeta'),
      ('Saúl del Cerro','Gregorio Sierra'),
    ]);
    final reversed=VisionFootballApi.normalizeEspnDetail({'rosters':[roster],'keyEvents':[event("75'",[izeta,kopotun])]},f,time);
    expect(reversed.events.single['player']['name'],'Vladyslav Kopotun');
    expect(reversed.events.single['assist']['name'],'Urko Izeta');
    final one=VisionFootballApi.normalizeEspnDetail({'rosters':[roster],'keyEvents':[event("65'",[sierra])]},f,time);
    expect(one.events.single['assist']['name'],'Oier Luengo');
    final noRoster=VisionFootballApi.normalizeEspnDetail({'keyEvents':[event("75'",[kopotun,izeta])]},f,time);
    expect(noRoster.events.single['assist']['name'],'Urko Izeta');
    final goal=VisionFootballApi.normalizeEspnDetail({'keyEvents':[{'type':{'text':'Goal'},'team':{'id':'1'},'participants':[kopotun]}]},f,time);
    expect(goal.events.single['player']['name'],'Vladyslav Kopotun');
  });

  test('structured players and raw penalty narration remain visible', (){
    const original="Penalty - Scored at 38'";
    for(final translate in [true,false]){
      final display=VisionFootballSpanish.eventPresentation(type:'Goal',detail:'Penalty',player:'Juan Perez',assist:'',sourceType:'Penalty - Scored',sourceText:original,translate:translate);
      expect(display.title,'Juan Perez');
      expect(display.secondary,contains(translate?'Gol de penalti':original));
    }
    final f=fixture(provider:'ESPN');
    final d=VisionFootballApi.normalizeEspnDetail({'keyEvents':[{'type':{'text':'Goal'},'shortText':'Juan Perez scores.','team':{'id':'1'},'athletesInvolved':[{'athlete':{'fullName':'Juan Perez'}}]}]},f,time);
    expect(d.events.single['sourceText'],'Juan Perez scores.');
    expect(d.events.single['player']['name'],'Juan Perez');
  });

  test('Discover cache matches the focused game without mixing provider IDs', (){
    final primary=fixture();
    final newer=fixture(provider:'ESPN',home:2,observed:time.add(const Duration(seconds:20)));
    final stop=kickoff.add(const Duration(hours:2));
    expect(VisionFootballApi.matchCachedScores([primary,newer],'Real Madrid - Barcelona',kickoff,stop,league:140),same(newer));
    expect(VisionFootballApi.matchCachedScores([primary,newer],'Real Madrid - Barcelona',kickoff,stop,league:140,includeEspn:false),same(primary));
    expect(VisionFootballApi.matchCachedScores([primary,newer],'Cadiz - Granada',kickoff,stop),isNull);
    expect(VisionFootballApi.matchCachedScores([primary,newer],'Real Madrid - Barcelona',kickoff,stop,league:141),isNull);
    expect(VisionFootballApi.matchCachedScores([fixture(home:null,away:null)],'Real Madrid - Barcelona',kickoff,stop),isNull);
  });
  test('Discover cache refresh uses its original expiry, not a new 60 seconds', (){
    final score=fixture();
    expect(VisionFootballApi.cachedScoreRefreshDelay(score,time.add(const Duration(seconds:20))),const Duration(seconds:40));
    expect(VisionFootballApi.cachedScoreRefreshDelay(score,time.add(const Duration(seconds:59))),const Duration(seconds:1));
    expect(VisionFootballApi.cachedScoreRefreshDelay(score,time.add(const Duration(seconds:90))),const Duration(seconds:1));
    expect(VisionFootballApi.cachedScoreRefreshDelay(null,time),const Duration(seconds:1));
  });

  test('older secondary score cannot replace primary', () {
    final primary = fixture();
    final delayed = fixture(provider: 'Football-Data.org', home: 0,
      sourceTime: time.subtract(const Duration(minutes: 5)));
    expect(VisionFootballApi.preferScore(primary, delayed), same(primary));
  });

  test('newer secondary score may advance after primary fails', () {
    final primary = fixture();
    final next = fixture(provider: 'Football-Data.org', home: 2,
      status: 'LIVE', minute: 55, sourceTime: time.add(const Duration(minutes: 5)));
    expect(VisionFootballApi.preferScore(primary, next), same(next));
  });

  test('cross-provider rollback is rejected even with a later timestamp', () {
    final primary = fixture();
    final next = fixture(provider: 'Football-Data.org', home: 0,
      sourceTime: time.add(const Duration(minutes: 5)));
    expect(VisionFootballApi.preferScore(primary, next), same(primary));
  });

  test('a completed result remains final', () {
    final completed = fixture(status: 'FT');
    final live = fixture(provider: 'Football-Data.org',
      sourceTime: time.add(const Duration(minutes: 5)));
    expect(VisionFootballApi.preferScore(completed, live), same(completed));
  });

  test('normal primary matching remains live only, fallback may match final', () {
    final finalScore = fixture(provider: 'Football-Data.org', status: 'FT');
    final end = kickoff.add(const Duration(hours: 2));
    expect(VisionFootballFixture.match([finalScore], 'Real Madrid - Barcelona',
      kickoff, end, recordDiagnostic: false), isNull);
    expect(VisionFootballFixture.match([finalScore], 'Real Madrid - Barcelona',
      kickoff, end, recordDiagnostic: false, allowFinished: true), same(finalScore));
  });
  test('a valid final takes precedence over a later observation of a live score', () {
    final live = fixture(observed: time.add(const Duration(hours: 2)));
    final completed = fixture(provider: 'Football-Data.org', status: 'FT',
      home: 2, sourceTime: time.add(const Duration(hours: 1)));
    expect(VisionFootballApi.preferScore(live, completed), same(completed));
  });

  test('a newer confirmed final can correct a previous final', () {
    final old = fixture(provider: 'Football-Data.org', status: 'FT',
      home: 2, sourceTime: time);
    final corrected = fixture(provider: 'Football-Data.org', status: 'FT',
      home: 1, sourceTime: time.add(const Duration(minutes: 5)));
    expect(VisionFootballApi.preferScore(old, corrected), same(corrected));
  });

  test('persistent final cache preserves the result and rejects live records', () {
    final original = fixture(provider: 'Football-Data.org', status: 'FT',
      home: 2, sourceTime: time);
    final restored = VisionFootballFixture.fromFinalCache(original.toFinalCache());
    expect(restored?.scoreText, original.scoreText);
    expect(restored?.kickoff, original.kickoff);
    expect(restored?.sourceUpdatedAt, original.sourceUpdatedAt);
    expect(restored?.finished, true);
    expect(VisionFootballFixture.fromFinalCache(fixture().toFinalCache()), isNull);
  });

  test('past pending fixtures need recovery but future and confirmed results do not', () {
    final now = kickoff.add(const Duration(hours: 12));
    expect(VisionFootballApi.needsFinalRecovery(fixture(status: 'NS', home: null, away: null), now), true);
    expect(VisionFootballApi.needsFinalRecovery(fixture(status: 'FT'), now), false);
    expect(VisionFootballApi.needsFinalRecovery(fixture(status: 'FT', home: null, away: null), now), true);
    expect(VisionFootballApi.needsFinalRecovery(fixture(status: 'NS'), kickoff.subtract(const Duration(hours: 1))), false);
    expect(VisionFootballApi.needsFinalRecovery(fixture(status: 'PST'), now), false);
    expect(VisionFootballApi.needsFinalRecovery(fixture(status: 'NS'), kickoff.add(const Duration(days: 8))), false);
  });

  Map<String,dynamic> detailRow({String status='FT',List<dynamic> events=const [],List<dynamic> stats=const [],List<dynamic> lineups=const []})=>{
    'fixture':{'id':123,'timestamp':kickoff.millisecondsSinceEpoch~/1000,'status':{'short':status}},
    'teams':{'home':{'id':1,'name':'Real Madrid'},'away':{'id':2,'name':'Barcelona'}},
    'goals':{'home':2,'away':1},'league':{'id':140,'name':'LaLiga'},
    'events':events,'statistics':stats,'lineups':lineups,
  };

  test('one fixture response parses all detail blocks and retains its fetch time', (){
    final row=detailRow(events:[{'type':'Goal'}],stats:[{'team':{'id':1}}],lineups:[{'team':{'id':2}}]);
    final detail=VisionFootballMatchDetail.parse(row,time)!;
    expect(detail.fixture.id,123);
    expect(detail.fixture.updatedAt,time);
    expect(detail.events.single['type'],'Goal');
    expect(detail.statistics,hasLength(1));
    expect(detail.lineups,hasLength(1));
    expect(detail.hasData,true);
  });

  test('an empty refresh preserves earlier detailed information', (){
    final old=VisionFootballMatchDetail.parse(detailRow(events:[{'type':'Goal'}],stats:[{'team':{'id':1}}]),time)!;
    final next=VisionFootballMatchDetail.parse(detailRow(),time.add(const Duration(minutes:2)))!;
    final result=next.withPrevious(old);
    expect(result.events,hasLength(1));
    expect(result.statistics,hasLength(1));
    expect(result.fixture.finished,true);
  });

  test('a stale non-final details refresh cannot revert a confirmed final', (){
    final old=VisionFootballMatchDetail.parse(detailRow(),time)!;
    final next=VisionFootballMatchDetail.parse(detailRow(status:'2H'),time.add(const Duration(minutes:2)))!;
    expect(next.withPrevious(old).fixture.finished,true);
  });

  test('plan restrictions are distinguishable from temporary API failures', (){
    const denied=VisionFootballError('Datos no disponibles para tu plan.',planRestricted:true,diagnostic:'Campo de error del proveedor: plan');
    expect(denied.planRestricted,true);
    expect(denied.diagnostic,contains('plan'));
    expect(const VisionFootballError('No se pudo contactar.').planRestricted,false);
  });

  test('ESPN scoreboard distinguishes upcoming from completed scores and keeps its provider', (){
    final row={'id':'987','date':kickoff.toIso8601String(),'competitions':[{'id':'987','status':{'type':{'name':'STATUS_SCHEDULED','state':'pre'}},'competitors':[{'homeAway':'home','score':'0','team':{'id':'1','displayName':'Cádiz'}},{'homeAway':'away','score':'0','team':{'id':'2','displayName':'Real Zaragoza'}}]}]};
    final result=VisionFootballApi.parseEspnFixture(row,141)!;
    expect(result.provider,'ESPN');
    expect(result.hasScore,false);
    expect(result.leagueId,141);
    expect(VisionFootballApi.espnLeagueForCompetition('LaLiga Hypermotion'),141);
  });

  test('ESPN detail normalizes and restores the correct provider namespace', (){
    final row={'id':'987','date':kickoff.toIso8601String(),'competitions':[{'id':'987','status':{'type':{'name':'STATUS_FINAL','state':'post','completed':true}},'competitors':[{'homeAway':'home','score':'2','team':{'id':'11','displayName':'Cádiz'}},{'homeAway':'away','score':'1','team':{'id':'22','displayName':'Real Zaragoza'}}]}]};
    final fixture=VisionFootballApi.parseEspnFixture(row,141)!;
    final detail=VisionFootballApi.normalizeEspnDetail({'keyEvents':[{'type':{'text':'Goal'},'team':{'id':'11'},'clock':{'displayValue':"42'"},'athletesInvolved':[{'displayName':'Jugador'}]}],'boxscore':{'teams':[{'team':{'id':'11'},'statistics':[{'name':'totalShots','displayValue':'8'}]}]},'rosters':[{'team':{'id':'11'},'roster':[{'athlete':{'displayName':'Jugador'},'starter':true,'jersey':'9'}]}]},fixture,time);
    expect(detail.events.single['type'],'Goal');
    expect(detail.statistics,hasLength(1));
    expect(detail.lineups,hasLength(1));
    final restored=VisionFootballMatchDetail.parse(detail.row,time)!;
    expect(restored.fixture.provider,'ESPN');
    expect(restored.fixture.id,987);
    expect(restored.fixture.scoreText,'2 – 1');
  });

  test('ESPN calendar blocks cover Friday to Monday and Tuesday to Thursday', (){
    final saturday=DateTime(2026,12,12);
    final friday=DateTime(2026,12,11);
    expect(VisionFootballApi.espnBlockStart(saturday),friday);
    expect(VisionFootballApi.espnBlockStart(DateTime(2026,12,14)),friday);
    expect(VisionFootballApi.espnAdjacentBlock(friday,1),DateTime(2026,12,15));
    expect(VisionFootballApi.espnAdjacentBlock(friday,-1),DateTime(2026,12,8));
    expect(VisionFootballApi.espnAdjacentBlock(DateTime(2026,12,8),-1),DateTime(2026,12,4));
  });

  test('official Hypermotion calendar has 42 valid rounds and 462 unique directed pairings', (){
    final pairs=<String>{};
    expect(VisionHypermotionCalendar.rounds.length,42);
    for(var i=1;i<=42;i++){final games=VisionHypermotionCalendar.games(i);expect(games.length,11);expect(games.expand((p)=>p).toSet().length,22);for(final p in games){expect(pairs.add(p.join(':')),true);}}
    expect(pairs.length,462);
    expect(VisionHypermotionCalendar.current(DateTime(2026,12,12)),18);
    expect(VisionHypermotionCalendar.date(42),DateTime(2027,6,6));
  });
  test('translate complete penalty narration and preserve unknown text', (){
    expect(VisionFootballSpanish.description('Toni converts the penalty with a right footed shot to the bottom right corner.'),'Toni transforma el penalti con un disparo con la pierna derecha a la esquina inferior derecha.');
    const unknown='Toni attempts a new unexpected action.';
    expect(VisionFootballSpanish.description(unknown),unknown);
  });

  test('CD Sabadell ESPN alias matches the official home and away fixtures', (){
    final homeIndex=VisionHypermotionCalendar.teams.indexOf('CE Sabadell FC');
    expect(homeIndex,greaterThanOrEqualTo(0));
    for(var n=1;n<=42;n++){
      final pair=VisionHypermotionCalendar.games(n).singleWhere((p)=>p.contains(homeIndex));
      final teams=VisionHypermotionCalendar.teams;
      String name(int index)=>index==homeIndex?'CD Sabadell':teams[index];
      final f=VisionFootballFixture(id:n,home:name(pair[0]),away:name(pair[1]),homeLogo:'',awayLogo:'',homeId:null,awayId:null,kickoff:VisionHypermotionCalendar.date(n),homeGoals:1,awayGoals:0,status:'FT',league:'LaLiga Hypermotion',leagueId:141,updatedAt:time,provider:'ESPN');
      expect(VisionFootballApi.hyperMatchday(f),n,reason:'Sabadell matchday '+n.toString());
    }
  });

}
