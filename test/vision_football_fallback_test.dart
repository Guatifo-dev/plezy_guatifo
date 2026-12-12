import 'package:flutter_test/flutter_test.dart';
import 'package:plezy/services/vision_football_api.dart';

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

}
