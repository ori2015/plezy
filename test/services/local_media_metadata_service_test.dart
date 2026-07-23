import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:plezy/services/credential_vault.dart';
import 'package:plezy/services/local_media_metadata_service.dart';
import 'package:plezy/services/local_media_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../test_helpers/prefs.dart';

LocalMediaVideo _video(String path) => LocalMediaVideo(
  id: path,
  folderId: 'drive',
  uri: 'file:///USB/$path',
  name: path.split('/').last,
  relativePath: path,
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('local media TMDB naming', () {
    test('extracts clean movie titles and years', () {
      final identity = parseLocalMediaSearchIdentity(_video('Movies/Dune.2021.2160p.NF.WEB-DL.DDP5.1.Atmos.H.265.mkv'));

      expect(identity.query, 'Dune');
      expect(identity.year, 2021);
      expect(identity.seasonNumber, isNull);
      expect(identity.episodeNumber, isNull);
    });

    test('extracts show title, season and episode', () {
      final identity = parseLocalMediaSearchIdentity(_video('החיים זה לא הכל/Season 2/החיים זה לא הכל - S02E10.mp4'));

      expect(identity.query, 'החיים זה לא הכל');
      expect(identity.seasonNumber, 2);
      expect(identity.episodeNumber, 10);
    });

    test('uses selected folder name when the relative path starts at a season', () {
      final identity = parseLocalMediaSearchIdentity(
        _video('Season 1/Episode 3.mkv'),
        folderName: 'The Recruit (2022)',
      );

      expect(identity.query, 'The Recruit');
      expect(identity.year, isNull);
      expect(identity.seasonNumber, 1);
      expect(identity.episodeNumber, 3);
    });

    test('removes season, quality and release group noise from show folders', () {
      final identity = parseLocalMediaSearchIdentity(
        _video(
          'The.Recruit.2022.S02.1080p.NF.WEB-DL.DDP5.1.Atmos.H.264-playWEB/'
          'The.Recruit.2022.S02E03.mkv',
        ),
      );

      expect(identity.query, 'The Recruit');
      expect(identity.year, 2022);
      expect(identity.seasonNumber, 2);
      expect(identity.episodeNumber, 3);
    });
  });

  group('LocalMediaMetadataService', () {
    late Directory supportDirectory;

    setUp(() async {
      resetSharedPreferencesForTest();
      CredentialVault.resetKeyForTesting();
      supportDirectory = await Directory.systemTemp.createTemp('plezy_tmdb_test_');
    });

    tearDown(() async {
      if (await supportDirectory.exists()) {
        await supportDirectory.delete(recursive: true);
      }
    });

    test('stores the protected key and keeps metadata and artwork available offline', () async {
      final client = MockClient((request) async {
        switch (request.url.path) {
          case '/3/search/movie':
            return http.Response('{"results":[{"id":438631}]}', 200);
          case '/3/movie/438631':
            return http.Response.bytes(
              utf8.encode('''
              {
                "id": 438631,
                "title": "Dune",
                "original_title": "Dune",
                "overview": "A noble family becomes embroiled in a war.",
                "release_date": "2021-09-15",
                "vote_average": 7.8,
                "poster_path": "/dune-poster.jpg",
                "backdrop_path": "/dune-backdrop.jpg",
                "genres": [{"name": "Science Fiction"}],
                "credits": {
                  "cast": [{"name": "Timothée Chalamet"}],
                  "crew": [{"name": "Denis Villeneuve", "job": "Director"}]
                }
              }
              '''),
              200,
              headers: const {'content-type': 'application/json; charset=utf-8'},
            );
          case '/3/search/tv':
            return http.Response('{"results":[{"id":1399}]}', 200);
          case '/3/tv/1399':
            return http.Response('''
              {
                "id": 1399,
                "name": "Example Show",
                "original_name": "Example Show",
                "overview": "The show overview.",
                "first_air_date": "2011-04-17",
                "vote_average": 8.4,
                "poster_path": "/show-poster.jpg",
                "backdrop_path": "/show-backdrop.jpg",
                "genres": [{"name": "Drama"}],
                "aggregate_credits": {"cast": [{"name": "Show Actor"}]}
              }
              ''', 200);
          case '/3/tv/1399/season/1/episode/2':
            return http.Response('''
              {
                "id": 63057,
                "name": "The Second Episode",
                "overview": "The episode overview.",
                "air_date": "2011-04-24",
                "vote_average": 8.1,
                "still_path": "/episode-still.jpg",
                "credits": {
                  "cast": [{"name": "Episode Actor"}],
                  "crew": [{"name": "Episode Director", "job": "Director"}]
                }
              }
              ''', 200);
          case '/t/p/w500/dune-poster.jpg':
          case '/t/p/w780/dune-backdrop.jpg':
          case '/t/p/w500/show-poster.jpg':
          case '/t/p/w500/episode-still.jpg':
            return http.Response.bytes([1, 2, 3, 4], 200);
          default:
            return http.Response('not found', 404);
        }
      });
      final service = LocalMediaMetadataService(client: client, supportDirectory: () async => supportDirectory);
      await service.saveApiKey('secret-key');
      expect(await service.loadApiKey(), 'secret-key');
      final preferences = await SharedPreferences.getInstance();
      expect(preferences.getString('local_media_tmdb_api_key_v1'), isNot(contains('secret-key')));

      final library = LocalMediaLibrarySnapshot(
        folders: const [LocalMediaFolder(id: 'drive', name: 'USB', isAvailable: true)],
        videos: [_video('Movies/Dune.2021.2160p.mkv'), _video('Example Show/Season 1/Example.Show.S01E02.mkv')],
      );
      final progressUpdates = <LocalMediaScanProgress>[];
      final result = await service.scan(library, language: 'en-US', onProgress: progressUpdates.add);

      expect(result.matched, 2);
      expect(progressUpdates.first.processed, 0);
      expect(progressUpdates.first.current, 1);
      expect(progressUpdates.last.processed, 2);
      expect(progressUpdates.last.matched, 2);
      expect(progressUpdates.last.fraction, 1);
      final allMetadata = await service.loadAll();
      expect(
        recognizedLocalMediaVideos(library, allMetadata, category: LocalMediaCategory.movie).map((video) => video.name),
        ['Dune.2021.2160p.mkv'],
      );
      final categorizedShows = groupRecognizedLocalTvShows(library, allMetadata);
      expect(categorizedShows.keys, ['Example Show']);
      expect(categorizedShows['Example Show']!.single.name, 'Example.Show.S01E02.mkv');
      final metadata = allMetadata[_video('Movies/Dune.2021.2160p.mkv').id]!;
      expect(metadata.title, 'Dune');
      expect(metadata.overview, isNotEmpty);
      expect(metadata.genres, ['Science Fiction']);
      expect(metadata.cast, ['Timothée Chalamet']);
      expect(metadata.directors, ['Denis Villeneuve']);
      expect(await File(metadata.posterFile!).exists(), isTrue);
      expect(await File(metadata.backdropFile!).exists(), isTrue);
      final episode = allMetadata[_video('Example Show/Season 1/Example.Show.S01E02.mkv').id]!;
      expect(episode.title, 'The Second Episode');
      expect(episode.seriesTitle, 'Example Show');
      expect(episode.seasonNumber, 1);
      expect(episode.episodeNumber, 2);
      expect(episode.cast, ['Episode Actor']);
      expect(episode.directors, ['Episode Director']);

      final offlineService = LocalMediaMetadataService(
        client: MockClient((_) async => throw const SocketException('offline')),
        supportDirectory: () async => supportDirectory,
      );
      final offlineMetadata = await offlineService.loadAll();
      expect(offlineMetadata, hasLength(2));
      expect(offlineMetadata.values.map((item) => item.title), containsAll(['Dune', 'The Second Episode']));
      expect((await offlineService.cacheInfo()).sizeBytes, greaterThan(0));

      await offlineService.clearCache();
      expect(await offlineService.loadAll(), isEmpty);
      expect((await offlineService.cacheInfo()).sizeBytes, 0);
    });

    test('recovers completed matches after a scan is interrupted', () async {
      final service = LocalMediaMetadataService(
        client: MockClient((request) async {
          if (request.url.path == '/3/search/movie') {
            final query = request.url.queryParameters['query'];
            if (query == 'Dune') {
              return http.Response('{"results":[{"id":438631}]}', 200);
            }
            return http.Response('temporary failure', 500);
          }
          if (request.url.path == '/3/movie/438631') {
            return http.Response('''
              {
                "id": 438631,
                "title": "Dune",
                "overview": "Recovered from the partial scan.",
                "release_date": "2021-09-15",
                "genres": [],
                "credits": {"cast": [], "crew": []}
              }
              ''', 200);
          }
          return http.Response('not found', 404);
        }),
        supportDirectory: () async => supportDirectory,
      );
      final dune = _video('Movies/Dune.2021.mkv');
      final failed = _video('Movies/Failure.2022.mkv');
      final library = LocalMediaLibrarySnapshot(
        folders: const [LocalMediaFolder(id: 'drive', name: 'USB', isAvailable: true)],
        videos: [dune, failed],
      );

      await expectLater(
        service.scan(library, apiKey: 'secret-key', language: 'en-US'),
        throwsA(isA<TmdbApiException>()),
      );
      final journal = File('${supportDirectory.path}/local_media_tmdb/scan-progress-v1.jsonl');
      await journal.writeAsBytes([0x7b, 0xd7], mode: FileMode.append, flush: true);

      final restartedService = LocalMediaMetadataService(
        client: MockClient((_) async => throw const SocketException('offline')),
        supportDirectory: () async => supportDirectory,
      );
      final recovered = await restartedService.loadAll();
      expect(recovered[dune.id]?.title, 'Dune');
      expect(recovered, isNot(contains(failed.id)));

      final secondRestart = LocalMediaMetadataService(
        client: MockClient((_) async => throw const SocketException('offline')),
        supportDirectory: () async => supportDirectory,
      );
      final compacted = await secondRestart.loadAll();
      expect(compacted[dune.id]?.overview, 'Recovered from the partial scan.');
      expect(compacted, hasLength(1));
    });
  });
}
