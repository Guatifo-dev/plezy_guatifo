import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:plezy/services/iptv_vod_progress_store.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  test('partial progress remains available for resume and thumbnail display', () async {
    final store = IptvVodProgressStore();

    await store.save('episode-partial', 45000, 100000);

    expect(await store.loadOffset('episode-partial'), 45000);
    final progress = await store.loadProgress('episode-partial');
    expect(progress.offsetMs, 45000);
    expect(progress.durationMs, 100000);
  });

  test('90 percent completion is hidden from resume but retained for watched thumbnail', () async {
    final store = IptvVodProgressStore();

    await store.save('episode-watched', 90000, 100000);

    expect(await store.loadOffset('episode-watched'), 0);
    final progress = await store.loadProgress('episode-watched');
    expect(progress.offsetMs, 90000);
    expect(progress.durationMs, 100000);
    expect(progress.offsetMs / progress.durationMs, greaterThanOrEqualTo(0.9));
  });

  test('restarting an episode clears its old watched marker', () async {
    final store = IptvVodProgressStore();

    await store.save('episode-rewatch', 90000, 100000);
    await store.clear('episode-rewatch');

    expect(await store.loadOffset('episode-rewatch'), 0);
    final progress = await store.loadProgress('episode-rewatch');
    expect(progress.offsetMs, 0);
    expect(progress.durationMs, 0);
  });
}
