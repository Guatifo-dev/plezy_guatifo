import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_symbols_icons/symbols.dart';
import 'package:plezy/media/media_kind.dart';
import 'package:plezy/services/settings_service.dart';
import 'package:plezy/theme/mono_theme.dart';
import 'package:plezy/widgets/media_progress_bar.dart';
import 'package:plezy/widgets/unwatched_count_badge.dart';
import 'package:plezy/widgets/watched_indicator.dart';

import '../test_helpers/media_items.dart';
import '../test_helpers/prefs.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() async {
    resetSharedPreferencesForTest();
    SettingsService.resetForTesting();
    await SettingsService.getInstance();
  });

  Future<void> pump(WidgetTester tester, WatchedIndicator indicator) => tester.pumpWidget(
    MaterialApp(
      theme: monoTheme(MonoPalette.dark),
      home: SizedBox(width: 200, height: 300, child: indicator),
    ),
  );

  final watchedMovie = testMediaItem(id: 'movie', kind: MediaKind.movie, viewCount: 1);

  testWidgets('shows the watched checkmark by default', (tester) async {
    await pump(tester, WatchedIndicator(item: watchedMovie));

    expect(find.byIcon(Symbols.check_rounded), findsOneWidget);
  });

  testWidgets('episode progress at 90 percent shows a green watched check instead of a progress bar', (tester) async {
    final episode = testMediaItem(
      id: 'episode-90',
      kind: MediaKind.episode,
      durationMs: 100000,
      viewOffsetMs: 90000,
      viewCount: 0,
    );

    await pump(tester, WatchedIndicator(item: episode));

    expect(find.byIcon(Symbols.check_rounded), findsOneWidget);
    expect(find.byType(MediaProgressBar), findsNothing);
    final check = tester.widget<Icon>(find.byIcon(Symbols.check_rounded));
    expect(check.color, Colors.white);
  });

  testWidgets('server-watched episode keeps a green check after its offset is cleared', (tester) async {
    final episode = testMediaItem(
      id: 'episode-server-watched',
      kind: MediaKind.episode,
      viewCount: 1,
    );

    await pump(tester, WatchedIndicator(item: episode));

    expect(find.byIcon(Symbols.check_rounded), findsOneWidget);
    final check = tester.widget<Icon>(find.byIcon(Symbols.check_rounded));
    expect(check.color, Colors.white);
    final badge = tester.widget<Container>(
      find.ancestor(of: find.byIcon(Symbols.check_rounded), matching: find.byType(Container)).first,
    );
    expect((badge.decoration as BoxDecoration).color, Colors.green.shade600);
  });

  testWidgets('episode progress below 90 percent keeps the progress bar', (tester) async {
    final episode = testMediaItem(
      id: 'episode-89',
      kind: MediaKind.episode,
      durationMs: 100000,
      viewOffsetMs: 89999,
      viewCount: 0,
    );

    await pump(tester, WatchedIndicator(item: episode));

    expect(find.byIcon(Symbols.check_rounded), findsNothing);
    expect(find.byType(MediaProgressBar), findsOneWidget);
  });

  testWidgets('hides only the checkmark when watched indicators are off (#1998)', (tester) async {
    await SettingsService.instance.write(SettingsService.showWatchedIndicators, false);
    final partiallyWatchedShow = testMediaItem(id: 'show', kind: MediaKind.show, leafCount: 10, viewedLeafCount: 4);
    final inProgressMovie = testMediaItem(
      id: 'movie-2',
      kind: MediaKind.movie,
      durationMs: 100000,
      viewOffsetMs: 50000,
    );

    await pump(tester, WatchedIndicator(item: watchedMovie));
    expect(find.byIcon(Symbols.check_rounded), findsNothing);

    await pump(tester, WatchedIndicator(item: partiallyWatchedShow));
    expect(find.byType(UnwatchedCountBadge), findsOneWidget, reason: 'unwatched counts are a separate pref');

    await pump(tester, WatchedIndicator(item: inProgressMovie));
    expect(find.byType(MediaProgressBar), findsOneWidget, reason: 'progress bars are not indicators');
  });
}
