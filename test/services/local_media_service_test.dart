import 'package:flutter_test/flutter_test.dart';
import 'package:plezy/services/local_media_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  group('LocalMediaFile', () {
    test('parses the native picker response', () {
      final file = LocalMediaFile.fromMap({
        'uri': 'file:///Volumes/USB/My%20Movie.mkv',
        'name': 'My Movie.mkv',
        'accessToken': 'token-1',
      });

      expect(file.uri, 'file:///Volumes/USB/My%20Movie.mkv');
      expect(file.name, 'My Movie.mkv');
      expect(file.accessToken, 'token-1');
      expect(file.displayTitle, 'My Movie');
    });

    test('rejects incomplete picker responses', () {
      expect(() => LocalMediaFile.fromMap({'uri': 'file:///movie.mkv', 'name': 'movie.mkv'}), throwsFormatException);
    });
  });

  group('LocalMediaLibrarySnapshot', () {
    test('parses folders and sorts videos by relative path', () {
      final library = LocalMediaLibrarySnapshot.fromMap({
        'folders': [
          {'id': 'folder-1', 'name': 'USB', 'isAvailable': true},
        ],
        'videos': [
          {
            'id': 'folder-1:Season 10/Episode 1.mkv',
            'folderId': 'folder-1',
            'uri': 'file:///USB/Season%2010/Episode%201.mkv',
            'name': 'Episode 1.mkv',
            'relativePath': 'Season 10/Episode 1.mkv',
          },
          {
            'id': 'folder-1:Season 2/Episode 1.mkv',
            'folderId': 'folder-1',
            'uri': 'file:///USB/Season%202/Episode%201.mkv',
            'name': 'Episode 1.mkv',
            'relativePath': 'Season 2/Episode 1.mkv',
          },
          {
            'id': 'folder-1:Season 1/Episode 1.mkv',
            'folderId': 'folder-1',
            'uri': 'file:///USB/Season%201/Episode%201.mkv',
            'name': 'Episode 1.mkv',
            'relativePath': 'Season 1/Episode 1.mkv',
            'subtitleUri': 'file:///USB/Season%201/Episode%201.srt',
            'subtitleName': 'Episode 1.srt',
          },
        ],
      });

      expect(library.folders.single.name, 'USB');
      expect(library.folders.single.isAvailable, isTrue);
      expect(library.videos.first.relativePath, 'Season 1/Episode 1.mkv');
      expect(library.videos.first.parentPath, 'Season 1');
      expect(library.videos.first.subtitleUri, 'file:///USB/Season%201/Episode%201.srt');
      expect(library.videos.first.subtitleName, 'Episode 1.srt');
      expect(library.videos.map((video) => video.relativePath), [
        'Season 1/Episode 1.mkv',
        'Season 2/Episode 1.mkv',
        'Season 10/Episode 1.mkv',
      ]);
    });

    test('builds hierarchical directory levels from relative video paths', () {
      final library = LocalMediaLibrarySnapshot.fromMap({
        'folders': [
          {'id': 'drive-1', 'name': 'USB', 'isAvailable': true},
        ],
        'videos': [
          for (final path in [
            'החיים זה לא הכל/Season 10/החיים זה לא הכל - S10E01.mp4',
            'החיים זה לא הכל/Season 2/החיים זה לא הכל - S02E10.mp4',
            'החיים זה לא הכל/Season 2/החיים זה לא הכל - S02E02.mp4',
            'החיים זה לא הכל/Season 1/החיים זה לא הכל - S01E01.mp4',
            'Movies/Dune.2021.1080p.mkv',
          ])
            {
              'id': 'drive-1:$path',
              'folderId': 'drive-1',
              'uri': 'file:///USB/$path',
              'name': path.split('/').last,
              'relativePath': path,
            },
        ],
      });

      final drive = library.browse('drive-1');
      expect(drive.directories.map((directory) => directory.name), containsAll(['Movies', 'החיים זה לא הכל']));
      expect(drive.videos, isEmpty);

      final shows = library.browse('drive-1', category: LocalMediaCategory.tvShow);
      expect(shows.directories.map((directory) => directory.name), ['החיים זה לא הכל']);
      final movies = library.browse('drive-1', category: LocalMediaCategory.movie);
      expect(movies.directories.map((directory) => directory.name), ['Movies']);

      final series = library.browse('drive-1', relativeDirectory: 'החיים זה לא הכל');
      expect(series.directories.map((directory) => directory.name), ['Season 1', 'Season 2', 'Season 10']);
      expect(series.directories[1].videoCount, 2);

      final season = library.browse('drive-1', relativeDirectory: 'החיים זה לא הכל/Season 2');
      expect(season.directories, isEmpty);
      expect(season.videos.map((video) => video.name), [
        'החיים זה לא הכל - S02E02.mp4',
        'החיים זה לא הכל - S02E10.mp4',
      ]);
      expect(season.videos.every((video) => video.category == LocalMediaCategory.tvShow), isTrue);
      expect(library.browse('drive-1', relativeDirectory: 'Movies').videos.single.category, LocalMediaCategory.movie);
    });

    test('classifies common English and Hebrew episode naming patterns', () {
      LocalMediaVideo video(String path) => LocalMediaVideo(
        id: path,
        folderId: 'drive-1',
        uri: 'file:///USB/$path',
        name: path.split('/').last,
        relativePath: path,
      );

      for (final path in [
        'Show/Show.S03E07.mkv',
        'Show/Show.3x07.mkv',
        'Show/Season 3/Episode 7.mkv',
        'סדרה/עונה 3/פרק 7.mp4',
      ]) {
        expect(video(path).category, LocalMediaCategory.tvShow, reason: path);
      }
      expect(video('Movies/Dune.2021.1080p.mkv').category, LocalMediaCategory.movie);
    });
  });

  group('LocalMediaProgressStore', () {
    setUp(() {
      SharedPreferences.setMockInitialValues({});
    });

    test('persists resume progress below the watched threshold', () async {
      final store = LocalMediaProgressStore();
      await store.record('video-1', positionMs: 30 * 60 * 1000, durationMs: 60 * 60 * 1000);

      final progress = await LocalMediaProgressStore().get('video-1');
      expect(progress?.watched, isFalse);
      expect(progress?.resumePositionMs, 30 * 60 * 1000);
      expect(progress?.fraction, closeTo(0.5, 0.001));
    });

    test('marks playback watched at ninety percent and disables resume', () async {
      final store = LocalMediaProgressStore();
      await store.record('video-2', positionMs: 54 * 60 * 1000, durationMs: 60 * 60 * 1000);

      final progress = await store.get('video-2');
      expect(progress?.watched, isTrue);
      expect(progress?.resumePositionMs, isNull);
    });

    test('keeps watched status while remembering an interrupted rewatch', () async {
      final store = LocalMediaProgressStore();
      await store.record('video-3', positionMs: 60 * 60 * 1000, durationMs: 60 * 60 * 1000);
      await store.record('video-3', positionMs: 15 * 60 * 1000, durationMs: 60 * 60 * 1000);

      final progress = await store.get('video-3');
      expect(progress?.watched, isTrue);
      expect(progress?.resumePositionMs, 15 * 60 * 1000);
    });
  });
}
