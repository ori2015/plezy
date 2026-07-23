import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:http/http.dart' as http;
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../utils/app_logger.dart';
import 'credential_vault.dart';
import 'local_media_service.dart';

class LocalMediaMetadata {
  final String mediaId;
  final int tmdbId;
  final LocalMediaCategory category;
  final String title;
  final String? originalTitle;
  final String? overview;
  final int? year;
  final String? releaseDate;
  final double? rating;
  final List<String> genres;
  final List<String> cast;
  final List<String> directors;
  final String? seriesTitle;
  final int? seasonNumber;
  final int? episodeNumber;
  final String? posterFile;
  final String? backdropFile;
  final int scannedAt;

  const LocalMediaMetadata({
    required this.mediaId,
    required this.tmdbId,
    required this.category,
    required this.title,
    required this.originalTitle,
    required this.overview,
    required this.year,
    required this.releaseDate,
    required this.rating,
    required this.genres,
    required this.cast,
    required this.directors,
    required this.seriesTitle,
    required this.seasonNumber,
    required this.episodeNumber,
    required this.posterFile,
    required this.backdropFile,
    required this.scannedAt,
  });

  factory LocalMediaMetadata.fromJson(Map<String, Object?> json) {
    return LocalMediaMetadata(
      mediaId: json['mediaId'] as String? ?? '',
      tmdbId: (json['tmdbId'] as num?)?.toInt() ?? 0,
      category: json['category'] == LocalMediaCategory.tvShow.name
          ? LocalMediaCategory.tvShow
          : LocalMediaCategory.movie,
      title: json['title'] as String? ?? '',
      originalTitle: json['originalTitle'] as String?,
      overview: json['overview'] as String?,
      year: (json['year'] as num?)?.toInt(),
      releaseDate: json['releaseDate'] as String?,
      rating: (json['rating'] as num?)?.toDouble(),
      genres: _stringList(json['genres']),
      cast: _stringList(json['cast']),
      directors: _stringList(json['directors']),
      seriesTitle: json['seriesTitle'] as String?,
      seasonNumber: (json['seasonNumber'] as num?)?.toInt(),
      episodeNumber: (json['episodeNumber'] as num?)?.toInt(),
      posterFile: json['posterFile'] as String?,
      backdropFile: json['backdropFile'] as String?,
      scannedAt: (json['scannedAt'] as num?)?.toInt() ?? 0,
    );
  }

  Map<String, Object?> toJson() => {
    'mediaId': mediaId,
    'tmdbId': tmdbId,
    'category': category.name,
    'title': title,
    'originalTitle': originalTitle,
    'overview': overview,
    'year': year,
    'releaseDate': releaseDate,
    'rating': rating,
    'genres': genres,
    'cast': cast,
    'directors': directors,
    'seriesTitle': seriesTitle,
    'seasonNumber': seasonNumber,
    'episodeNumber': episodeNumber,
    'posterFile': posterFile,
    'backdropFile': backdropFile,
    'scannedAt': scannedAt,
  };

  static List<String> _stringList(Object? value) =>
      value is List ? value.whereType<String>().toList(growable: false) : const [];
}

class LocalMediaScanResult {
  final int total;
  final int matched;
  final int unmatched;

  const LocalMediaScanResult({required this.total, required this.matched, required this.unmatched});
}

class LocalMediaScanProgress {
  final int processed;
  final int total;
  final int matched;
  final String currentFile;

  const LocalMediaScanProgress({
    required this.processed,
    required this.total,
    required this.matched,
    required this.currentFile,
  });

  double get fraction => total <= 0 ? 0 : (processed / total).clamp(0, 1);
  int get current => total <= 0 ? 0 : (processed + 1).clamp(1, total);
}

class LocalMediaMetadataCacheInfo {
  final int itemCount;
  final int sizeBytes;

  const LocalMediaMetadataCacheInfo({required this.itemCount, required this.sizeBytes});
}

class LocalMediaSearchIdentity {
  final String query;
  final int? year;
  final int? seasonNumber;
  final int? episodeNumber;

  const LocalMediaSearchIdentity({
    required this.query,
    required this.year,
    required this.seasonNumber,
    required this.episodeNumber,
  });
}

List<LocalMediaVideo> recognizedLocalMediaVideos(
  LocalMediaLibrarySnapshot library,
  Map<String, LocalMediaMetadata> metadata, {
  required LocalMediaCategory category,
}) {
  final videos = [
    for (final video in library.videos)
      if (metadata[video.id]?.category == category) video,
  ];
  videos.sort((a, b) => compareLocalMediaPaths(a.relativePath, b.relativePath));
  return videos;
}

Map<String, List<LocalMediaVideo>> groupRecognizedLocalTvShows(
  LocalMediaLibrarySnapshot library,
  Map<String, LocalMediaMetadata> metadata,
) {
  final shows = <String, List<LocalMediaVideo>>{};
  for (final video in recognizedLocalMediaVideos(library, metadata, category: LocalMediaCategory.tvShow)) {
    final title = metadata[video.id]?.seriesTitle?.trim();
    if (title == null || title.isEmpty) continue;
    shows.putIfAbsent(title, () => []).add(video);
  }
  return shows;
}

final _sxePattern = RegExp(r'(?<![a-z0-9])s(\d{1,3})[\s._-]*e(\d{1,4})(?![a-z0-9])', caseSensitive: false);
final _xPattern = RegExp(r'(?<![a-z0-9])(\d{1,3})x(\d{1,4})(?![a-z0-9])', caseSensitive: false);
final _seasonPattern = RegExp(r'(?:season|series|עונה)[\s._-]*(\d+)', caseSensitive: false);
final _episodePattern = RegExp(r'(?:episode|ep|פרק)[\s._-]*(\d+)', caseSensitive: false);
final _standaloneSeasonPattern = RegExp(r'\b(?:s|season|series|עונה)[\s._-]*\d{1,3}\b', caseSensitive: false);
final _yearPattern = RegExp(r'(?<!\d)((?:19|20)\d{2})(?!\d)');
final _releaseTokenPattern = RegExp(
  r'\b(?:2160p|1080p|720p|480p|uhd|bluray|brrip|webrip|web[\s.-]*dl|hdtv|remux|'
  r'x26[45]|h[\s.-]*26[45]|hevc|av1|hdr10?|dv|dolby[\s.-]*vision|ddp?\d(?:\.\d)?|dts|aac|'
  r'atmos|proper|repack|extended|unrated|multi|dual|nf|amzn|dsnp|stan|now)\b',
  caseSensitive: false,
);

LocalMediaSearchIdentity parseLocalMediaSearchIdentity(LocalMediaVideo video, {String? folderName}) {
  final normalizedPath = video.relativePath.replaceAll(r'\', '/');
  final withoutExtension = p.basenameWithoutExtension(normalizedPath);
  final sxe = _sxePattern.firstMatch(normalizedPath);
  final alternate = _xPattern.firstMatch(normalizedPath);
  final seasonMatch = _seasonPattern.firstMatch(normalizedPath);
  final episodeMatch = _episodePattern.firstMatch(normalizedPath);
  final season = int.tryParse(sxe?.group(1) ?? alternate?.group(1) ?? seasonMatch?.group(1) ?? '');
  final episode = int.tryParse(sxe?.group(2) ?? alternate?.group(2) ?? episodeMatch?.group(1) ?? '');
  final year = int.tryParse(_yearPattern.firstMatch(normalizedPath)?.group(1) ?? '');

  String titleSource;
  if (video.category == LocalMediaCategory.tvShow) {
    final directories = normalizedPath.split('/')..removeLast();
    final seasonDirectoryIndex = directories.indexWhere((segment) => _seasonPattern.hasMatch(segment));
    if (seasonDirectoryIndex > 0) {
      titleSource = directories[seasonDirectoryIndex - 1];
    } else if (directories.isNotEmpty && seasonDirectoryIndex != 0) {
      titleSource = directories.first;
    } else if (seasonDirectoryIndex == 0 && folderName != null && folderName.trim().isNotEmpty) {
      titleSource = folderName;
    } else {
      final episodeMarker = sxe?.start ?? alternate?.start ?? episodeMatch?.start ?? withoutExtension.length;
      titleSource = withoutExtension.substring(0, episodeMarker);
    }
  } else {
    titleSource = withoutExtension;
  }

  final firstReleaseToken = _releaseTokenPattern.firstMatch(titleSource);
  final searchableTitle = firstReleaseToken == null ? titleSource : titleSource.substring(0, firstReleaseToken.start);
  var query = searchableTitle
      .replaceAll(_yearPattern, ' ')
      .replaceAll(_standaloneSeasonPattern, ' ')
      .replaceAll(_releaseTokenPattern, ' ')
      .replaceAll(RegExp(r'[()[\]{}]'), ' ');
  query = query.replaceAll(RegExp(r'[\s._-]+'), ' ').trim();
  if (query.isEmpty) {
    query = withoutExtension.replaceAll(RegExp(r'[\s._-]+'), ' ').trim();
  }
  return LocalMediaSearchIdentity(query: query, year: year, seasonNumber: season, episodeNumber: episode);
}

class TmdbApiException implements Exception {
  final int? statusCode;
  final String message;

  const TmdbApiException(this.message, {this.statusCode});

  @override
  String toString() => message;
}

class LocalMediaMetadataService {
  static const _apiKeyPreference = 'local_media_tmdb_api_key_v1';
  static const _cacheVersion = 1;
  static const _cacheDirectoryName = 'local_media_tmdb';
  static const _metadataFileName = 'metadata-v1.json';
  static const _scanJournalFileName = 'scan-progress-v1.jsonl';
  static const _maximumCacheAge = Duration(days: 180);

  static final LocalMediaMetadataService instance = LocalMediaMetadataService();

  final http.Client _client;
  final Future<Directory> Function() _supportDirectory;
  SharedPreferences? _preferences;
  Map<String, LocalMediaMetadata>? _metadata;
  final StreamController<void> _changes = StreamController<void>.broadcast(sync: true);

  LocalMediaMetadataService({http.Client? client, Future<Directory> Function()? supportDirectory})
    : _client = client ?? http.Client(),
      _supportDirectory = supportDirectory ?? getApplicationSupportDirectory;

  Stream<void> get changes => _changes.stream;

  Future<String?> loadApiKey() async {
    final preferences = _preferences ??= await SharedPreferences.getInstance();
    final stored = preferences.getString(_apiKeyPreference);
    if (stored == null || stored.isEmpty) return null;
    return CredentialVault.reveal(stored);
  }

  Future<void> saveApiKey(String apiKey) async {
    final trimmed = apiKey.trim();
    final preferences = _preferences ??= await SharedPreferences.getInstance();
    if (trimmed.isEmpty) {
      await preferences.remove(_apiKeyPreference);
      return;
    }
    await preferences.setString(_apiKeyPreference, await CredentialVault.protect(trimmed));
  }

  Future<void> validateApiKey(String apiKey) async {
    await _getJson('/authentication', apiKey: apiKey.trim());
  }

  Future<Map<String, LocalMediaMetadata>> loadAll() async {
    final existing = _metadata;
    if (existing != null) return Map.unmodifiable(existing);
    final parsed = <String, LocalMediaMetadata>{};
    var removedExpiredItems = false;
    var journalReplayed = false;
    final oldestAllowedScan = DateTime.now().subtract(_maximumCacheAge).millisecondsSinceEpoch;
    try {
      final file = await _metadataFile();
      if (await file.exists()) {
        final decoded = jsonDecode(await file.readAsString());
        if (decoded is Map && decoded['version'] == _cacheVersion && decoded['items'] is Map) {
          for (final entry in (decoded['items'] as Map).entries) {
            if (entry.key is String && entry.value is Map) {
              final metadata = LocalMediaMetadata.fromJson(Map<String, Object?>.from(entry.value as Map));
              if (metadata.mediaId.isEmpty) continue;
              parsed[entry.key as String] = metadata;
            }
          }
        }
      }
    } catch (error, stackTrace) {
      appLogger.w('Local TMDB metadata cache could not be read', error: error, stackTrace: stackTrace);
    }
    try {
      final journal = await _scanJournalFile();
      if (await journal.exists()) {
        await _replayScanJournal(journal, parsed);
        journalReplayed = true;
      }
    } catch (error, stackTrace) {
      appLogger.w('Local TMDB scan checkpoints could not be read', error: error, stackTrace: stackTrace);
    }
    parsed.removeWhere((_, metadata) {
      final expired = metadata.scannedAt < oldestAllowedScan;
      removedExpiredItems = removedExpiredItems || expired;
      return expired;
    });
    _metadata = parsed;
    if (journalReplayed || removedExpiredItems) {
      try {
        await _persist(parsed);
        if (journalReplayed) await _deleteScanJournal();
        if (removedExpiredItems) await _removeUnusedImages(parsed.values);
      } catch (error, stackTrace) {
        appLogger.w('Recovered TMDB metadata could not be compacted', error: error, stackTrace: stackTrace);
      }
    }
    return Map.unmodifiable(parsed);
  }

  Future<LocalMediaScanResult> scan(
    LocalMediaLibrarySnapshot library, {
    String? apiKey,
    String language = 'en-US',
    void Function(LocalMediaScanProgress progress)? onProgress,
  }) async {
    final resolvedKey = (apiKey ?? await loadApiKey())?.trim();
    if (resolvedKey == null || resolvedKey.isEmpty) {
      throw const TmdbApiException('A TMDB API key is required');
    }

    final current = Map<String, LocalMediaMetadata>.from(await loadAll())
      ..removeWhere((mediaId, _) => !library.videos.any((video) => video.id == mediaId));
    await _persist(current);
    await _deleteScanJournal();
    _metadata = Map<String, LocalMediaMetadata>.from(current);
    final showMatches = <String, Map<String, Object?>?>{};
    var matched = 0;
    var processed = 0;

    final folderNames = {for (final folder in library.folders) folder.id: folder.name};
    try {
      for (final video in library.videos) {
        onProgress?.call(
          LocalMediaScanProgress(
            processed: processed,
            total: library.videos.length,
            matched: matched,
            currentFile: video.relativePath,
          ),
        );
        try {
          final identity = parseLocalMediaSearchIdentity(video, folderName: folderNames[video.folderId]);
          final metadata = video.category == LocalMediaCategory.movie
              ? await _scanMovie(video, identity, resolvedKey, language)
              : await _scanEpisode(video, identity, resolvedKey, language, showMatches);
          await _appendScanCheckpoint(video.id, metadata);
          if (metadata != null) {
            current[video.id] = metadata;
            matched++;
          } else {
            current.remove(video.id);
          }
          _metadata = Map<String, LocalMediaMetadata>.from(current);
        } on TmdbApiException catch (error) {
          if (error.statusCode == 404) {
            await _appendScanCheckpoint(video.id, null);
            current.remove(video.id);
            _metadata = Map<String, LocalMediaMetadata>.from(current);
            continue;
          }
          rethrow;
        } catch (error, stackTrace) {
          appLogger.w('TMDB metadata match failed for ${video.relativePath}', error: error, stackTrace: stackTrace);
          rethrow;
        } finally {
          processed++;
          onProgress?.call(
            LocalMediaScanProgress(
              processed: processed,
              total: library.videos.length,
              matched: matched,
              currentFile: video.relativePath,
            ),
          );
        }
      }
    } catch (_) {
      _changes.add(null);
      rethrow;
    }

    _metadata = Map<String, LocalMediaMetadata>.from(current);
    await _persist(current);
    await _deleteScanJournal();
    await _removeUnusedImages(current.values);
    _changes.add(null);
    return LocalMediaScanResult(
      total: library.videos.length,
      matched: matched,
      unmatched: library.videos.length - matched,
    );
  }

  Future<void> clearCache() async {
    _metadata = {};
    final directory = await _cacheDirectory();
    if (await directory.exists()) {
      await directory.delete(recursive: true);
    }
    _changes.add(null);
  }

  Future<LocalMediaMetadataCacheInfo> cacheInfo() async {
    final items = await loadAll();
    final directory = await _cacheDirectory();
    var size = 0;
    if (await directory.exists()) {
      await for (final entity in directory.list(recursive: true, followLinks: false)) {
        if (entity is File) {
          try {
            size += await entity.length();
          } catch (_) {
            // A file can disappear while the user clears the cache.
          }
        }
      }
    }
    return LocalMediaMetadataCacheInfo(itemCount: items.length, sizeBytes: size);
  }

  Future<LocalMediaMetadata?> _scanMovie(
    LocalMediaVideo video,
    LocalMediaSearchIdentity identity,
    String apiKey,
    String language,
  ) async {
    final search = await _getJson(
      '/search/movie',
      apiKey: apiKey,
      query: {
        'query': identity.query,
        if (identity.year != null) 'primary_release_year': '${identity.year}',
        'language': language,
        'include_adult': 'false',
      },
    );
    final result = _firstResult(search);
    final id = (result?['id'] as num?)?.toInt();
    if (id == null) return null;
    final details = await _getJson(
      '/movie/$id',
      apiKey: apiKey,
      query: {'language': language, 'append_to_response': 'credits'},
    );
    final poster = await _downloadImage(_string(details['poster_path']), 'w500');
    final backdrop = await _downloadImage(_string(details['backdrop_path']), 'w780');
    final releaseDate = _string(details['release_date']);
    return LocalMediaMetadata(
      mediaId: video.id,
      tmdbId: id,
      category: LocalMediaCategory.movie,
      title: _string(details['title']) ?? identity.query,
      originalTitle: _string(details['original_title']),
      overview: _string(details['overview']),
      year: _yearFromDate(releaseDate) ?? identity.year,
      releaseDate: releaseDate,
      rating: (details['vote_average'] as num?)?.toDouble(),
      genres: _names(details['genres']),
      cast: _creditNames(details, 'cast'),
      directors: _crewNames(details, jobs: const {'Director'}),
      seriesTitle: null,
      seasonNumber: null,
      episodeNumber: null,
      posterFile: poster,
      backdropFile: backdrop,
      scannedAt: DateTime.now().millisecondsSinceEpoch,
    );
  }

  Future<LocalMediaMetadata?> _scanEpisode(
    LocalMediaVideo video,
    LocalMediaSearchIdentity identity,
    String apiKey,
    String language,
    Map<String, Map<String, Object?>?> showMatches,
  ) async {
    final showKey = '${identity.query.toLowerCase()}|${identity.year ?? ''}';
    var show = showMatches[showKey];
    if (!showMatches.containsKey(showKey)) {
      final search = await _getJson(
        '/search/tv',
        apiKey: apiKey,
        query: {
          'query': identity.query,
          if (identity.year != null) 'first_air_date_year': '${identity.year}',
          'language': language,
          'include_adult': 'false',
        },
      );
      final searchResult = _firstResult(search);
      final showId = (searchResult?['id'] as num?)?.toInt();
      show = showId == null
          ? null
          : await _getJson(
              '/tv/$showId',
              apiKey: apiKey,
              query: {'language': language, 'append_to_response': 'aggregate_credits'},
            );
      showMatches[showKey] = show;
    }
    if (show == null) return null;

    final showId = (show['id'] as num?)?.toInt();
    if (showId == null) return null;
    Map<String, Object?> details = show;
    if (identity.seasonNumber != null && identity.episodeNumber != null) {
      details = await _getJson(
        '/tv/$showId/season/${identity.seasonNumber}/episode/${identity.episodeNumber}',
        apiKey: apiKey,
        query: {'language': language, 'append_to_response': 'credits'},
      );
    }

    final showTitle = _string(show['name']) ?? identity.query;
    final releaseDate = _string(details['air_date']) ?? _string(show['first_air_date']);
    final still = _string(details['still_path']);
    final poster = await _downloadImage(_string(show['poster_path']), 'w500');
    final backdrop = await _downloadImage(still ?? _string(show['backdrop_path']), still == null ? 'w780' : 'w500');
    return LocalMediaMetadata(
      mediaId: video.id,
      tmdbId: (details['id'] as num?)?.toInt() ?? showId,
      category: LocalMediaCategory.tvShow,
      title: _string(details['name']) ?? showTitle,
      originalTitle: _string(details['original_name']) ?? _string(show['original_name']),
      overview: _string(details['overview']) ?? _string(show['overview']),
      year: _yearFromDate(releaseDate),
      releaseDate: releaseDate,
      rating: (details['vote_average'] as num?)?.toDouble() ?? (show['vote_average'] as num?)?.toDouble(),
      genres: _names(show['genres']),
      cast: details == show ? _aggregateCastNames(show) : _creditNames(details, 'cast'),
      directors: _crewNames(details, jobs: const {'Director', 'Series Director'}),
      seriesTitle: showTitle,
      seasonNumber: identity.seasonNumber,
      episodeNumber: identity.episodeNumber,
      posterFile: poster,
      backdropFile: backdrop,
      scannedAt: DateTime.now().millisecondsSinceEpoch,
    );
  }

  Future<Map<String, Object?>> _getJson(
    String path, {
    required String apiKey,
    Map<String, String> query = const {},
  }) async {
    final uri = Uri.https('api.themoviedb.org', '/3$path', {...query, 'api_key': apiKey});
    final response = await _client
        .get(uri, headers: const {'Accept': 'application/json'})
        .timeout(const Duration(seconds: 20));
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw TmdbApiException(
        response.statusCode == 401 ? 'TMDB rejected the API key' : 'TMDB request failed (${response.statusCode})',
        statusCode: response.statusCode,
      );
    }
    final decoded = jsonDecode(utf8.decode(response.bodyBytes));
    if (decoded is! Map) throw const TmdbApiException('TMDB returned an invalid response');
    return Map<String, Object?>.from(decoded);
  }

  Future<String?> _downloadImage(String? imagePath, String size) async {
    if (imagePath == null || imagePath.isEmpty) return null;
    try {
      final extension = p.extension(imagePath).toLowerCase();
      final safeExtension = RegExp(r'^\.[a-z0-9]{2,5}$').hasMatch(extension) ? extension : '.jpg';
      final fileName = '${sha256.convert(utf8.encode('$size|$imagePath'))}$safeExtension';
      final imageDirectory = Directory(p.join((await _cacheDirectory()).path, 'images'));
      final file = File(p.join(imageDirectory.path, fileName));
      if (await file.exists() && await file.length() > 0) return file.path;

      final response = await _client
          .get(Uri.https('image.tmdb.org', '/t/p/$size$imagePath'))
          .timeout(const Duration(seconds: 30));
      if (response.statusCode < 200 || response.statusCode >= 300 || response.bodyBytes.isEmpty) return null;
      await imageDirectory.create(recursive: true);
      await file.writeAsBytes(response.bodyBytes, flush: true);
      return file.path;
    } catch (error) {
      appLogger.d('TMDB artwork could not be cached', error: error);
      return null;
    }
  }

  Future<void> _persist(Map<String, LocalMediaMetadata> metadata) async {
    final file = await _metadataFile();
    await file.parent.create(recursive: true);
    final temporary = File('${file.path}.tmp');
    await temporary.writeAsString(
      jsonEncode({'version': _cacheVersion, 'items': metadata.map((key, value) => MapEntry(key, value.toJson()))}),
      flush: true,
    );
    try {
      // On iOS and other POSIX platforms this atomically replaces the old cache.
      await temporary.rename(file.path);
    } on FileSystemException {
      if (!Platform.isWindows || !await file.exists()) rethrow;
      await file.delete();
      await temporary.rename(file.path);
    }
  }

  Future<void> _appendScanCheckpoint(String mediaId, LocalMediaMetadata? metadata) async {
    final file = await _scanJournalFile();
    await file.parent.create(recursive: true);
    await file.writeAsString(
      '${jsonEncode({'mediaId': mediaId, 'metadata': metadata?.toJson()})}\n',
      mode: FileMode.append,
      flush: true,
    );
  }

  Future<void> _replayScanJournal(File file, Map<String, LocalMediaMetadata> metadata) async {
    final contents = const Utf8Decoder(allowMalformed: true).convert(await file.readAsBytes());
    final lines = const LineSplitter().convert(contents);
    for (final line in lines) {
      if (line.trim().isEmpty) continue;
      try {
        final decoded = jsonDecode(line);
        if (decoded is! Map) continue;
        final mediaId = decoded['mediaId'];
        if (mediaId is! String || mediaId.isEmpty) continue;
        final value = decoded['metadata'];
        if (value == null) {
          metadata.remove(mediaId);
        } else if (value is Map) {
          final item = LocalMediaMetadata.fromJson(Map<String, Object?>.from(value));
          if (item.mediaId.isNotEmpty) metadata[mediaId] = item;
        }
      } catch (error) {
        appLogger.d('Ignoring an incomplete local TMDB scan checkpoint', error: error);
      }
    }
  }

  Future<void> _deleteScanJournal() async {
    final file = await _scanJournalFile();
    if (await file.exists()) await file.delete();
  }

  Future<void> _removeUnusedImages(Iterable<LocalMediaMetadata> metadata) async {
    final directory = Directory(p.join((await _cacheDirectory()).path, 'images'));
    if (!await directory.exists()) return;
    final used = <String>{
      for (final item in metadata) ...[
        if (item.posterFile != null) p.normalize(item.posterFile!),
        if (item.backdropFile != null) p.normalize(item.backdropFile!),
      ],
    };
    await for (final entity in directory.list(followLinks: false)) {
      if (entity is File && !used.contains(p.normalize(entity.path))) {
        await entity.delete();
      }
    }
  }

  Future<Directory> _cacheDirectory() async => Directory(p.join((await _supportDirectory()).path, _cacheDirectoryName));

  Future<File> _metadataFile() async => File(p.join((await _cacheDirectory()).path, _metadataFileName));

  Future<File> _scanJournalFile() async => File(p.join((await _cacheDirectory()).path, _scanJournalFileName));

  static Map<String, Object?>? _firstResult(Map<String, Object?> response) {
    final results = response['results'];
    if (results is! List) return null;
    for (final result in results) {
      if (result is Map) return Map<String, Object?>.from(result);
    }
    return null;
  }

  static String? _string(Object? value) {
    final text = value is String ? value.trim() : '';
    return text.isEmpty ? null : text;
  }

  static int? _yearFromDate(String? date) {
    if (date == null || date.length < 4) return null;
    return int.tryParse(date.substring(0, 4));
  }

  static List<String> _names(Object? value) {
    if (value is! List) return const [];
    final names = <String>[];
    for (final item in value) {
      if (item is! Map) continue;
      final name = _string(item['name']);
      if (name != null) names.add(name);
    }
    return names;
  }

  static List<String> _creditNames(Map<String, Object?> details, String section) {
    final credits = details['credits'];
    if (credits is! Map) return const [];
    return _names(credits[section]).take(20).toList(growable: false);
  }

  static List<String> _aggregateCastNames(Map<String, Object?> show) {
    final credits = show['aggregate_credits'];
    if (credits is! Map) return const [];
    return _names(credits['cast']).take(20).toList(growable: false);
  }

  static List<String> _crewNames(Map<String, Object?> details, {required Set<String> jobs}) {
    final credits = details['credits'];
    if (credits is! Map || credits['crew'] is! List) return const [];
    final names = <String>{};
    for (final item in credits['crew'] as List) {
      if (item is! Map || !jobs.contains(item['job'])) continue;
      final name = _string(item['name']);
      if (name != null) names.add(name);
    }
    return names.take(10).toList(growable: false);
  }
}
