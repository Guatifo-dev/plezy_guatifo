import 'package:flutter_test/flutter_test.dart';
import 'package:plezy/models/iptv_vod_item.dart';

void main() {
  test('round-trips an IPTV movie without changing its source identity', () {
    final original = IptvVodItem(
      id: '481',
      sourceId: 'provider-a',
      sourceType: IptvVodSourceType.xtream,
      kind: IptvVodKind.movie,
      title: 'Example film',
      streamUrl: 'https://example.invalid/movie/481.mp4',
      categoryName: 'Drama',
      year: 2024,
      rating: 7.8,
      durationSeconds: 5400,
    );

    final restored = IptvVodItem.fromJson(original.toJson());

    expect(restored.stableKey, 'xtream:provider-a:481');
    expect(restored.title, original.title);
    expect(restored.kind, IptvVodKind.movie);
    expect(restored.durationSeconds, 5400);
    expect(restored.isPlayable, isTrue);
  });

  test('keeps series episode coordinates distinct', () {
    final episode = IptvVodItem(
      id: 'episode-9',
      sourceId: 'playlist-1',
      sourceType: IptvVodSourceType.m3u,
      kind: IptvVodKind.episode,
      title: 'Episode 9',
      streamUrl: 'https://example.invalid/episode-9.mkv',
      seriesId: 'show-1',
      seriesTitle: 'Example series',
      seasonNumber: 2,
      episodeNumber: 9,
    );

    final restored = IptvVodItem.fromJson(episode.toJson());

    expect(restored.kind, IptvVodKind.episode);
    expect(restored.seriesId, 'show-1');
    expect(restored.seasonNumber, 2);
    expect(restored.episodeNumber, 9);
  });
}
