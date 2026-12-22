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

  test('loads a snapshot of all stored episode progress entries', () async {
    final store = IptvVodProgressStore();

    await store.save('episode-a', 25000, 100000);
    await store.save('episode-b', 90000, 100000);

    expect(await store.loadAllProgress(), {
      'episode-a': (offsetMs: 25000, durationMs: 100000),
      'episode-b': (offsetMs: 90000, durationMs: 100000),
    });
  });

  test('saves and removes multiple episodes in one batch', () async {
    final store = IptvVodProgressStore();

    await store.saveMany({'episode-a': 100000, 'episode-b': 65000});
    expect(await store.loadAllProgress(), {
      'episode-a': (offsetMs: 100000, durationMs: 100000),
      'episode-b': (offsetMs: 65000, durationMs: 65000),
    });

    await store.removeMany(['episode-a', 'episode-b']);
    expect(await store.loadAllProgress(), isEmpty);
  });

  test('removes an episode progress entry when marked unwatched', () async {
    final store = IptvVodProgressStore();

    await store.save('episode-remove', 95000, 100000);
    await store.remove('episode-remove');

    expect(await store.loadProgress('episode-remove'), (offsetMs: 0, durationMs: 0));
    expect(await store.loadOffset('episode-remove'), 0);
  });
}
