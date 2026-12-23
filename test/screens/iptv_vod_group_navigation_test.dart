import 'package:flutter_test/flutter_test.dart';
import 'package:plezy/screens/iptv_vod_group_navigation.dart';

void main() {
  group('buildIptvVodGroupOrder', () {
    test('omits Continue Watching when no series qualify', () {
      expect(buildIptvVodGroupOrder(
        isSeriesTab: true, hasContinueWatching: false, showAllGroup: true,
        categories: const ['Drama', 'Comedia'],
      ), ['__all__', 'Drama', 'Comedia']);
    });
    test('adds Continue Watching only when it has content', () {
      expect(buildIptvVodGroupOrder(
        isSeriesTab: true, hasContinueWatching: true, showAllGroup: true,
        categories: const ['Drama'],
      ), ['__continue_watching__', '__all__', 'Drama']);
    });
    test('never adds Continue Watching to the movies tab', () {
      expect(buildIptvVodGroupOrder(
        isSeriesTab: false, hasContinueWatching: true, showAllGroup: true,
        categories: const ['Acción'],
      ), ['__all__', 'Acción']);
    });
  });
  group('resolveIptvVodGroupSelection', () {
    test('preserves selected category by key when earlier row disappears', () {
      expect(resolveIptvVodGroupSelection(
        previousOrder: const ['__continue_watching__', '__all__', 'Drama', 'Comedia'],
        selectedGroup: 'Comedia',
        nextOrder: const ['__all__', 'Drama', 'Comedia'],
      ), 'Comedia');
    });
    test('reuses removed row position instead of carrying stale index', () {
      expect(resolveIptvVodGroupSelection(
        previousOrder: const ['__continue_watching__', '__all__', 'Drama', 'Comedia'],
        selectedGroup: '__continue_watching__',
        nextOrder: const ['__all__', 'Drama', 'Comedia'],
      ), '__all__');
    });
    test('clamps a removed final row to the last remaining group', () {
      expect(resolveIptvVodGroupSelection(
        previousOrder: const ['__all__', 'Drama', 'Comedia'],
        selectedGroup: 'Comedia',
        nextOrder: const ['__all__', 'Drama'],
      ), 'Drama');
    });
    test('prefers Continue Watching on initial entry only when eligible', () {
      expect(resolveIptvVodGroupSelection(
        previousOrder: const ['__all__', 'Drama'],
        selectedGroup: '__all__',
        nextOrder: const ['__continue_watching__', '__all__', 'Drama'],
        preferContinueWatching: true,
      ), '__continue_watching__');
    });
  });
}
