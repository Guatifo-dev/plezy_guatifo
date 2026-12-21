import 'package:flutter_test/flutter_test.dart';
import 'package:plezy/services/iptv_vod_parser.dart';
import 'package:plezy/models/iptv_vod_item.dart';

void main() {
  group('IptvVodParser M3U', () {
    test('extracts movie metadata and ignores live streams', () {
      const playlist = '''
#EXTM3U
#EXTINF:-1 tvg-name="Película" tvg-logo="https://img/movie.jpg" group-title="Películas",Película de prueba (2024)
https://cdn.example/movie.mp4
#EXTINF:-1 tvg-name="Canal" group-title="Deportes",Canal en directo
https://cdn.example/live/index.m3u8
''';
      final items = IptvVodParser.parseM3u(playlist, sourceId: 'lista-1');
      expect(items, hasLength(1));
      expect(items.single.kind, IptvVodKind.movie);
      expect(items.single.title, 'Película de prueba (2024)');
      expect(items.single.posterUrl, 'https://img/movie.jpg');
      expect(items.single.sourceId, 'lista-1');
    });
  });


    test('lists M3U VOD groups separately for movies and series', () {
      const playlist = '''
#EXTM3U
#EXTINF:-1 group-title="ES - Películas",Película
https://cdn.example/movie.mp4
#EXTINF:-1 group-title="EN - Movies",Film
https://cdn.example/film.mkv
#EXTINF:-1 group-title="ES - Series",Serie
https://cdn.example/episode.mp4
#EXTINF:-1 group-title="Deportes",Canal
https://cdn.example/live/index.m3u8
''';
      final groups = IptvVodParser.parseM3uGroups(playlist);
      expect(groups['movie'], containsAll(['ES - Películas', 'EN - Movies']));
      expect(groups['series'], ['ES - Series']);
    });

    test('imports only selected M3U VOD groups', () {
      const playlist = '''
#EXTM3U
#EXTINF:-1 group-title="ES - Películas",Película
https://cdn.example/movie.mp4
#EXTINF:-1 group-title="EN - Movies",Film
https://cdn.example/film.mkv
''';
      final items = IptvVodParser.parseM3u(playlist, sourceId: 'lista-1',
          allowedGroups: {'ES - Películas'});
      expect(items, hasLength(1));
      expect(items.single.title, 'Película');
    });

  group('IptvVodParser Xtream', () {
    test('builds movie stream URLs and preserves category metadata', () {
      final items = IptvVodParser.parseXtreamMovies([
        {'stream_id': 42, 'name': 'Film', 'category_id': '7',
          'container_extension': 'mkv', 'info': {'plot': 'Synopsis', 'rating': '7.5'}},
      ], sourceId: 'xt-1', baseUrl: 'https://iptv.example:8443/',
          username: 'user', password: 'pass', categories: {'7': 'Cinema'});
      expect(items.single.streamUrl,
          'https://iptv.example:8443/movie/user/pass/42.mkv');
      expect(items.single.categoryName, 'Cinema');
      expect(items.single.rating, 7.5);
    });

    test('keeps episode artwork URLs out of the synopsis and accepts description fields', () {
      final items = IptvVodParser.parseXtreamEpisodes({
        'episodes': {'1': [
          {
            'id': 100,
            'name': 'El comienzo',
            'episode_num': 7,
            'container_extension': 'mkv',
            'info': {
              'plot': 'https://img.example/episode-7.jpg',
              'description': 'Una sinopsis válida del episodio.',
              'cover_big': 'https://img.example/episode-cover.jpg',
            },
          }
        ]}
      }, sourceId: 'xt-1', seriesId: '10', seriesTitle: 'Serie',
          baseUrl: 'https://iptv.example', username: 'u', password: 'p');
      expect(items.single.title, 'El comienzo');
      expect(items.single.seasonNumber, 1);
      expect(items.single.episodeNumber, 7);
      expect(items.single.posterUrl, 'https://img.example/episode-cover.jpg');
      expect(items.single.plot, 'Una sinopsis válida del episodio.');
    });

    test('parses series episodes with season and episode numbers', () {
      final items = IptvVodParser.parseXtreamEpisodes({
        'episodes': {'2': [
          {'id': 99, 'title': 'Capítulo', 'episode_num': 3,
            'container_extension': 'mp4'}
        ]}
      }, sourceId: 'xt-1', seriesId: '10', seriesTitle: 'Serie',
          baseUrl: 'https://iptv.example', username: 'u', password: 'p');
      expect(items.single.kind, IptvVodKind.episode);
      expect(items.single.seasonNumber, 2);
      expect(items.single.episodeNumber, 3);
      expect(items.single.streamUrl, 'https://iptv.example/series/u/p/99.mp4');
    });
  });
}
