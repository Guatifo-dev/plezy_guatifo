import 'package:flutter_test/flutter_test.dart';
import 'package:plezy/services/vision_epg_match.dart';

void main(){
  final index=VisionEpgMatchIndex({
    'one':'DAZN 1','two':'DAZN 2','shift':'DAZN 1 +1',
    'regional':'La 1 Andalucía','national':'La 1',
    'amb1':'Canal X HD','amb2':'Canal X SD',
  },(s)=>s.toLowerCase());
  test('quality tags do not change channel identity',(){
    expect(index.match(['ES DAZN 1 FHD','DAZN 1 FHD','']),('one',true));
    expect(index.match(['DAZN 2 HEVC','DAZN 2','']),('two',true));
  });
  test('number, shift and region remain distinct',(){
    expect(index.match(['DAZN 3 HD','DAZN 3','']),(null,false));
    expect(index.match(['DAZN 1 +1 HD','DAZN 1 +1','']),('shift',true));
    expect(index.match(['La 1 Galicia','La 1 Galicia','']).$2,isFalse);
  });
  test('partial display names and provider identifiers yield reviewable matches',(){
    final extra=VisionEpgMatchIndex({'antena3.es':'Antena 3','telecinco.es':'Telecinco España','hollywood.es':'Canal Hollywood'},(s)=>s.toLowerCase());
    expect(extra.match(['ES: Antena 3 FHD','ES: Antena 3 FHD','']).$1,'antena3.es');
    expect(extra.match(['Telecinco','Telecinco','']).$1,'telecinco.es');
    expect(extra.match(['Hollywood','Hollywood','']),('hollywood.es',false));
    expect(extra.match(['Antena 4','Antena 4','']),(null,false));
  });
  test('ambiguous matches require review',(){
    final m=index.match(['Canal X','Canal X','']);
    expect(m.$1,isNotNull);
    expect(m.$2,isFalse);
  });
}
