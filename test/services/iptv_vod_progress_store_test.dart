import 'package:flutter_test/flutter_test.dart';
import 'package:plezy/services/iptv_vod_progress_store.dart';

import '../test_helpers/prefs.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    resetSharedPreferencesForTest();
  });

  test('keeps a 90 percent watched offset for the thumbnail but not for resume', () async {
    final store = IptvVodProgressStore();

    await store.save('episode-90', 90000, 100000);

    expect(await store.loadProgress('episode-90'), (offsetMs: 90000, durationMs: 100000));
    expect(await store.loadOffset('episode-90'), 0);
  });

  test('keeps a fully watched offset for the thumbnail but not for resume', () async {
    final store = IptvVodProgressStore();

    await store.save('episode-100', 100000, 100000);

    expect(await store.loadProgress('episode-100'), (offsetMs: 100000, durationMs: 100000));
    expect(await store.loadOffset('episode-100'), 0);
  });

  test('keeps an incomplete episode resumable below 90 percent', () async {
    final store = IptvVodProgressStore();

    await store.save('episode-89', 89999, 100000);

    expect(await store.loadProgress('episode-89'), (offsetMs: 89999, durationMs: 100000));
    expect(await store.loadOffset('episode-89'), 89999);
  });
}
