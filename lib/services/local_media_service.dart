import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';

int compareLocalMediaPaths(String left, String right) {
  final leftParts = RegExp(r'\d+|\D+').allMatches(left.toLowerCase()).map((match) => match.group(0)!).toList();
  final rightParts = RegExp(r'\d+|\D+').allMatches(right.toLowerCase()).map((match) => match.group(0)!).toList();
  final sharedLength = leftParts.length < rightParts.length ? leftParts.length : rightParts.length;

  for (var index = 0; index < sharedLength; index++) {
    final leftPart = leftParts[index];
    final rightPart = rightParts[index];
    final leftNumber = BigInt.tryParse(leftPart);
    final rightNumber = BigInt.tryParse(rightPart);
    final comparison = leftNumber != null && rightNumber != null
        ? leftNumber.compareTo(rightNumber)
        : leftPart.compareTo(rightPart);
    if (comparison != 0) return comparison;
  }

  final lengthComparison = leftParts.length.compareTo(rightParts.length);
  return lengthComparison != 0 ? lengthComparison : left.compareTo(right);
}

enum LocalMediaCategory { movie, tvShow }

/// A video selected from an iOS document provider.
///
/// [accessToken] identifies the native security-scoped resource. It must stay
/// active while the player reads [uri], then be released with
/// [LocalMediaService.release].
class LocalMediaFile {
  final String uri;
  final String name;
  final String accessToken;

  const LocalMediaFile({required this.uri, required this.name, required this.accessToken});

  factory LocalMediaFile.fromMap(Map<Object?, Object?> value) {
    final uri = value['uri'];
    final name = value['name'];
    final accessToken = value['accessToken'];
    if (uri is! String ||
        uri.isEmpty ||
        name is! String ||
        name.isEmpty ||
        accessToken is! String ||
        accessToken.isEmpty) {
      throw const FormatException('Invalid local media picker response');
    }
    return LocalMediaFile(uri: uri, name: name, accessToken: accessToken);
  }

  String get displayTitle {
    final title = p.basenameWithoutExtension(name).trim();
    return title.isEmpty ? name : title;
  }
}

class LocalMediaFolder {
  final String id;
  final String name;
  final bool isAvailable;

  const LocalMediaFolder({required this.id, required this.name, required this.isAvailable});

  factory LocalMediaFolder.fromMap(Map<Object?, Object?> value) {
    final id = value['id'];
    final name = value['name'];
    if (id is! String || id.isEmpty || name is! String || name.isEmpty) {
      throw const FormatException('Invalid local media folder response');
    }
    return LocalMediaFolder(id: id, name: name, isAvailable: value['isAvailable'] == true);
  }
}

class LocalMediaVideo {
  static final _seasonEpisodePattern = RegExp(
    r'(?:^|[^a-z0-9])s\d{1,3}[\s._-]*e\d{1,4}(?:[^a-z0-9]|$)',
    caseSensitive: false,
  );
  static final _alternateEpisodePattern = RegExp(
    r'(?:^|[^a-z0-9])\d{1,3}x\d{1,4}(?:[^a-z0-9]|$)',
    caseSensitive: false,
  );
  static final _seasonDirectoryPattern = RegExp(r'(?:^|/)(?:season|series)[\s._-]*\d+(?:/|$)', caseSensitive: false);
  static final _namedEpisodePattern = RegExp(
    r'(?:^|[\s._/-])(?:episode|ep)[\s._-]*\d+(?:[^a-z0-9]|$)',
    caseSensitive: false,
  );
  static final _hebrewEpisodePattern = RegExp(r'(?:^|[\s._/-])(?:עונה|פרק)[\s._-]*\d+(?:[\s._/-]|$)');

  final String id;
  final String folderId;
  final String uri;
  final String name;
  final String relativePath;
  final int? sizeBytes;
  final String? subtitleUri;
  final String? subtitleName;

  const LocalMediaVideo({
    required this.id,
    required this.folderId,
    required this.uri,
    required this.name,
    required this.relativePath,
    this.sizeBytes,
    this.subtitleUri,
    this.subtitleName,
  });

  factory LocalMediaVideo.fromMap(Map<Object?, Object?> value) {
    final id = value['id'];
    final folderId = value['folderId'];
    final uri = value['uri'];
    final name = value['name'];
    final relativePath = value['relativePath'];
    final subtitleUri = value['subtitleUri'];
    final subtitleName = value['subtitleName'];
    if (id is! String ||
        id.isEmpty ||
        folderId is! String ||
        folderId.isEmpty ||
        uri is! String ||
        uri.isEmpty ||
        name is! String ||
        name.isEmpty ||
        relativePath is! String ||
        relativePath.isEmpty) {
      throw const FormatException('Invalid local media video response');
    }
    return LocalMediaVideo(
      id: id,
      folderId: folderId,
      uri: uri,
      name: name,
      relativePath: relativePath,
      sizeBytes: (value['sizeBytes'] as num?)?.toInt(),
      subtitleUri: subtitleUri is String && subtitleUri.isNotEmpty ? subtitleUri : null,
      subtitleName: subtitleName is String && subtitleName.isNotEmpty ? subtitleName : null,
    );
  }

  String get displayTitle {
    final title = p.basenameWithoutExtension(name).trim();
    return title.isEmpty ? name : title;
  }

  String? get parentPath {
    final parent = p.dirname(relativePath);
    return parent == '.' ? null : parent;
  }

  LocalMediaCategory get category {
    final path = relativePath.replaceAll(r'\', '/');
    if (_seasonEpisodePattern.hasMatch(path) ||
        _alternateEpisodePattern.hasMatch(path) ||
        _seasonDirectoryPattern.hasMatch(path) ||
        _namedEpisodePattern.hasMatch(path) ||
        _hebrewEpisodePattern.hasMatch(path)) {
      return LocalMediaCategory.tvShow;
    }
    return LocalMediaCategory.movie;
  }
}

class LocalMediaLibrarySnapshot {
  final List<LocalMediaFolder> folders;
  final List<LocalMediaVideo> videos;

  const LocalMediaLibrarySnapshot({required this.folders, required this.videos});

  factory LocalMediaLibrarySnapshot.fromMap(Map<Object?, Object?> value) {
    final rawFolders = value['folders'];
    final rawVideos = value['videos'];
    if (rawFolders is! List || rawVideos is! List) {
      throw const FormatException('Invalid local media library response');
    }

    final folders = rawFolders
        .whereType<Map>()
        .map((folder) => LocalMediaFolder.fromMap(folder))
        .toList(growable: false);
    final folderOrder = {for (var index = 0; index < folders.length; index++) folders[index].id: index};
    final videos = rawVideos.whereType<Map>().map((video) => LocalMediaVideo.fromMap(video)).toList(growable: false)
      ..sort((a, b) {
        final folderComparison = (folderOrder[a.folderId] ?? folders.length).compareTo(
          folderOrder[b.folderId] ?? folders.length,
        );
        return folderComparison != 0 ? folderComparison : compareLocalMediaPaths(a.relativePath, b.relativePath);
      });
    return LocalMediaLibrarySnapshot(folders: folders, videos: videos);
  }

  LocalMediaBrowseLevel browse(String folderId, {String relativeDirectory = '', LocalMediaCategory? category}) {
    final normalizedDirectory = relativeDirectory.split('/').where((segment) => segment.isNotEmpty).join('/');
    final prefix = normalizedDirectory.isEmpty ? '' : '$normalizedDirectory/';
    final directories = <String, int>{};
    final directVideos = <LocalMediaVideo>[];

    for (final video in videos) {
      if (video.folderId != folderId ||
          !video.relativePath.startsWith(prefix) ||
          (category != null && video.category != category)) {
        continue;
      }
      final remainingPath = video.relativePath.substring(prefix.length);
      final separatorIndex = remainingPath.indexOf('/');
      if (separatorIndex < 0) {
        directVideos.add(video);
      } else {
        final directoryName = remainingPath.substring(0, separatorIndex);
        directories.update(directoryName, (count) => count + 1, ifAbsent: () => 1);
      }
    }

    final childDirectories =
        directories.entries
            .map(
              (entry) => LocalMediaDirectory(
                folderId: folderId,
                name: entry.key,
                relativePath: normalizedDirectory.isEmpty ? entry.key : '$normalizedDirectory/${entry.key}',
                videoCount: entry.value,
              ),
            )
            .toList()
          ..sort((a, b) => compareLocalMediaPaths(a.name, b.name));
    directVideos.sort((a, b) => compareLocalMediaPaths(a.name, b.name));
    return LocalMediaBrowseLevel(directories: childDirectories, videos: directVideos);
  }
}

class LocalMediaDirectory {
  final String folderId;
  final String name;
  final String relativePath;
  final int videoCount;

  const LocalMediaDirectory({
    required this.folderId,
    required this.name,
    required this.relativePath,
    required this.videoCount,
  });
}

class LocalMediaBrowseLevel {
  final List<LocalMediaDirectory> directories;
  final List<LocalMediaVideo> videos;

  const LocalMediaBrowseLevel({required this.directories, required this.videos});

  bool get isEmpty => directories.isEmpty && videos.isEmpty;
}

class LocalMediaProgress {
  final int positionMs;
  final int durationMs;
  final bool watched;
  final int updatedAt;

  const LocalMediaProgress({
    required this.positionMs,
    required this.durationMs,
    required this.watched,
    required this.updatedAt,
  });

  factory LocalMediaProgress.fromJson(Map<String, Object?> json) {
    return LocalMediaProgress(
      positionMs: (json['positionMs'] as num?)?.toInt() ?? 0,
      durationMs: (json['durationMs'] as num?)?.toInt() ?? 0,
      watched: json['watched'] == true,
      updatedAt: (json['updatedAt'] as num?)?.toInt() ?? 0,
    );
  }

  Map<String, Object?> toJson() => {
    'positionMs': positionMs,
    'durationMs': durationMs,
    'watched': watched,
    'updatedAt': updatedAt,
  };

  double get fraction => durationMs <= 0 ? 0 : (positionMs / durationMs).clamp(0, 1);

  int? get resumePositionMs {
    if (positionMs <= 0 || durationMs <= 0) return null;
    return positionMs / durationMs < LocalMediaProgressStore.watchedThreshold ? positionMs : null;
  }
}

class LocalMediaProgressStore {
  static const _preferenceKey = 'local_media_progress_v1';
  static const watchedThreshold = 0.9;

  SharedPreferences? _preferences;
  Map<String, LocalMediaProgress>? _progress;
  Future<void> _pendingWrite = Future<void>.value();

  Future<Map<String, LocalMediaProgress>> loadAll() async {
    final existing = _progress;
    if (existing != null) return Map.unmodifiable(existing);

    final preferences = _preferences ??= await SharedPreferences.getInstance();
    final raw = preferences.getString(_preferenceKey);
    final parsed = <String, LocalMediaProgress>{};
    if (raw != null) {
      try {
        final decoded = jsonDecode(raw);
        if (decoded is Map) {
          for (final entry in decoded.entries) {
            if (entry.key is String && entry.value is Map) {
              parsed[entry.key as String] = LocalMediaProgress.fromJson(Map<String, Object?>.from(entry.value as Map));
            }
          }
        }
      } catch (_) {
        // A corrupt entry must not make the external-media library unusable.
      }
    }
    _progress = parsed;
    return Map.unmodifiable(parsed);
  }

  Future<LocalMediaProgress?> get(String mediaId) async => (await loadAll())[mediaId];

  Future<void> record(String mediaId, {required int positionMs, required int durationMs}) async {
    if (mediaId.isEmpty || durationMs <= 0) return;
    await loadAll();
    final clampedPosition = positionMs.clamp(0, durationMs);
    final previous = _progress![mediaId];
    _progress![mediaId] = LocalMediaProgress(
      positionMs: clampedPosition,
      durationMs: durationMs,
      watched: previous?.watched == true || clampedPosition / durationMs >= watchedThreshold,
      updatedAt: DateTime.now().millisecondsSinceEpoch,
    );
    await _persist(_progress!);
  }

  Future<void> markWatched(String mediaId, {required bool watched}) async {
    final current = await get(mediaId);
    final duration = current?.durationMs ?? 0;
    _progress![mediaId] = LocalMediaProgress(
      positionMs: watched ? duration : 0,
      durationMs: duration,
      watched: watched,
      updatedAt: DateTime.now().millisecondsSinceEpoch,
    );
    await _persist(_progress!);
  }

  Future<void> _persist(Map<String, LocalMediaProgress> progress) {
    final encoded = jsonEncode(progress.map((key, value) => MapEntry(key, value.toJson())));
    _pendingWrite = _pendingWrite.then((_) async {
      final preferences = _preferences ??= await SharedPreferences.getInstance();
      await preferences.setString(_preferenceKey, encoded);
    });
    return _pendingWrite;
  }
}

/// Opens videos in place from iOS Files providers, including attached drives.
///
/// A native document picker is used instead of `file_picker`: file_picker
/// imports an iOS selection into the app cache, which can copy an entire
/// movie. The native channel keeps security-scoped access to the original
/// file for the duration of playback.
class LocalMediaService {
  static const _channel = MethodChannel('com.plezy/local_media');

  bool _pickerActive = false;
  final Map<String, Future<String?>> _thumbnailRequests = {};
  final StreamController<void> _libraryChanges = StreamController<void>.broadcast(sync: true);
  Future<LocalMediaLibrarySnapshot>? _libraryRequest;

  static final LocalMediaService instance = LocalMediaService._();

  LocalMediaService._();

  final LocalMediaProgressStore progress = LocalMediaProgressStore();

  bool get isSupported => Platform.isIOS;
  Stream<void> get libraryChanges => _libraryChanges.stream;
  void notifyCatalogChanged() => _libraryChanges.add(null);

  Future<LocalMediaFile?> pickVideo() async {
    if (!isSupported || _pickerActive) return null;
    _pickerActive = true;
    try {
      final response = await _channel.invokeMethod<Object?>('pickVideo');
      if (response == null) return null;
      if (response is! Map) {
        throw const FormatException('Invalid local media picker response');
      }
      return LocalMediaFile.fromMap(response);
    } finally {
      _pickerActive = false;
    }
  }

  Future<LocalMediaLibrarySnapshot?> pickFolder() async {
    if (!isSupported || _pickerActive) return null;
    _pickerActive = true;
    try {
      final response = await _channel.invokeMethod<Object?>('pickFolder');
      if (response == null) return null;
      final library = _parseLibraryResponse(response);
      _libraryChanges.add(null);
      return library;
    } finally {
      _pickerActive = false;
    }
  }

  Future<LocalMediaLibrarySnapshot> loadLibrary() async {
    if (!isSupported) return const LocalMediaLibrarySnapshot(folders: [], videos: []);
    return _libraryRequest ??= _loadLibrary();
  }

  Future<LocalMediaLibrarySnapshot> _loadLibrary() async {
    try {
      _thumbnailRequests.clear();
      final response = await _channel.invokeMethod<Object?>('loadLibrary');
      return _parseLibraryResponse(response);
    } finally {
      _libraryRequest = null;
    }
  }

  Future<void> removeFolder(String folderId) async {
    if (!isSupported || folderId.isEmpty) return;
    await _channel.invokeMethod<void>('removeFolder', {'folderId': folderId});
    _thumbnailRequests.removeWhere((key, _) => key.startsWith('$folderId:'));
    _libraryChanges.add(null);
  }

  Future<String?> loadThumbnail(LocalMediaVideo video) {
    if (!isSupported) return Future<String?>.value();
    return _thumbnailRequests.putIfAbsent(video.id, () async {
      final path = await _channel.invokeMethod<String>('loadThumbnail', {'folderId': video.folderId, 'uri': video.uri});
      return path == null || path.isEmpty ? null : path;
    });
  }

  Future<void> release(String accessToken) async {
    if (!isSupported || accessToken.isEmpty) return;
    await _channel.invokeMethod<void>('release', {'accessToken': accessToken});
  }

  LocalMediaLibrarySnapshot _parseLibraryResponse(Object? response) {
    if (response is! Map) {
      throw const FormatException('Invalid local media library response');
    }
    return LocalMediaLibrarySnapshot.fromMap(response);
  }
}
