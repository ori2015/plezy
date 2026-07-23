import 'dart:io';

import 'package:collection/collection.dart';
import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:material_symbols_icons/symbols.dart';

import '../../i18n/strings.g.dart';
import '../../media/media_backend.dart';
import '../../media/media_item.dart';
import '../../media/media_kind.dart';
import '../../services/local_media_metadata_service.dart';
import '../../services/local_media_service.dart';
import '../../theme/mono_tokens.dart';
import '../../utils/video_player_navigation.dart';
import '../../widgets/app_icon.dart';

enum _LocalMediaFilter {
  all,
  tvShows,
  movies;

  LocalMediaCategory? get category => switch (this) {
    all => null,
    tvShows => LocalMediaCategory.tvShow,
    movies => LocalMediaCategory.movie,
  };
}

class LocalMediaLibrary extends StatefulWidget {
  const LocalMediaLibrary({super.key});

  @override
  State<LocalMediaLibrary> createState() => LocalMediaLibraryState();
}

class LocalMediaLibraryState extends State<LocalMediaLibrary> {
  LocalMediaLibrarySnapshot? _library;
  Map<String, LocalMediaProgress> _progress = const {};
  Map<String, LocalMediaMetadata> _metadata = const {};
  bool _isLoading = true;
  String? _error;
  String? _browseFolderId;
  String _browseDirectory = '';
  _LocalMediaFilter _mediaFilter = _LocalMediaFilter.all;

  @override
  void initState() {
    super.initState();
    reload();
  }

  Future<void> reload() async {
    if (mounted) {
      setState(() {
        _isLoading = true;
        _error = null;
      });
    }
    try {
      final results = await Future.wait<Object>([
        LocalMediaService.instance.loadLibrary(),
        LocalMediaService.instance.progress.loadAll(),
        LocalMediaMetadataService.instance.loadAll(),
      ]);
      if (!mounted) return;
      final library = results[0] as LocalMediaLibrarySnapshot;
      setState(() {
        _library = library;
        _progress = results[1] as Map<String, LocalMediaProgress>;
        _metadata = results[2] as Map<String, LocalMediaMetadata>;
        _isLoading = false;
        _syncBrowseLocation(library);
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _error = t.downloads.localMediaScanFailed;
        _isLoading = false;
      });
    }
  }

  Future<void> addFolder() async {
    try {
      final library = await LocalMediaService.instance.pickFolder();
      if (library == null || !mounted) return;
      final progress = await LocalMediaService.instance.progress.loadAll();
      if (!mounted) return;
      setState(() {
        _library = library;
        _progress = progress;
        _error = null;
        _isLoading = false;
        _syncBrowseLocation(library);
      });
    } catch (_) {
      if (!mounted) return;
      setState(() => _error = t.downloads.localMediaScanFailed);
    }
  }

  Future<void> _removeFolder(LocalMediaFolder folder) async {
    final confirmed =
        await showDialog<bool>(
          context: context,
          builder: (context) => AlertDialog(
            title: Text(t.downloads.removeLocalFolder),
            content: Text(t.downloads.removeLocalFolderConfirm(folder: folder.name)),
            actions: [
              TextButton(onPressed: () => Navigator.pop(context, false), child: Text(t.common.cancel)),
              FilledButton(onPressed: () => Navigator.pop(context, true), child: Text(t.downloads.removeLocalFolder)),
            ],
          ),
        ) ??
        false;
    if (!confirmed) return;
    await LocalMediaService.instance.removeFolder(folder.id);
    await reload();
  }

  Future<void> _play(LocalMediaVideo video) async {
    final progress = _progress[video.id];
    final localMetadata = _metadata[video.id];
    final metadata = MediaItem(
      id: video.id,
      backend: MediaBackend.plex,
      kind: video.category == LocalMediaCategory.tvShow ? MediaKind.episode : MediaKind.movie,
      guid: localMetadata == null ? null : 'tmdb://${localMetadata.tmdbId}',
      title: localMetadata?.title ?? video.displayTitle,
      summary: localMetadata?.overview,
      originalTitle: localMetadata?.originalTitle,
      year: localMetadata?.year,
      originallyAvailableAt: localMetadata?.releaseDate,
      parentTitle: localMetadata?.seasonNumber == null ? null : 'Season ${localMetadata!.seasonNumber}',
      parentIndex: localMetadata?.seasonNumber,
      index: localMetadata?.episodeNumber,
      grandparentTitle: localMetadata?.seriesTitle,
      thumbPath: localMetadata?.backdropFile ?? localMetadata?.posterFile,
      artPath: localMetadata?.backdropFile,
      rating: localMetadata?.rating,
      genres: localMetadata?.genres,
      directors: localMetadata?.directors,
      durationMs: progress?.durationMs,
      viewOffsetMs: progress?.resumePositionMs,
      viewCount: progress?.watched == true ? 1 : 0,
    );
    await navigateToLocalVideo(
      context,
      metadata: metadata,
      uri: video.uri,
      subtitleUri: video.subtitleUri,
      subtitleName: video.subtitleName,
    );
    final updatedProgress = await LocalMediaService.instance.progress.loadAll();
    LocalMediaService.instance.notifyCatalogChanged();
    if (mounted) setState(() => _progress = updatedProgress);
  }

  Future<void> _openTmdbSettings() async {
    final library = _library;
    if (library == null) return;
    await showDialog<void>(
      context: context,
      builder: (context) => _TmdbMetadataDialog(
        library: library,
        onMetadataChanged: (metadata) {
          if (mounted) setState(() => _metadata = metadata);
        },
      ),
    );
  }

  Future<void> _showMetadataDetails(LocalMediaMetadata metadata) {
    return showDialog<void>(
      context: context,
      builder: (context) => _LocalMetadataDetailsDialog(metadata: metadata),
    );
  }

  void _syncBrowseLocation(LocalMediaLibrarySnapshot library) {
    final availableFolders = library.folders.where((folder) => folder.isAvailable).toList();
    final currentFolder = availableFolders.where((folder) => folder.id == _browseFolderId).firstOrNull;
    if (currentFolder == null) {
      _browseFolderId = availableFolders.length == 1 ? availableFolders.single.id : null;
      _browseDirectory = '';
      return;
    }
    if (_browseDirectory.isNotEmpty &&
        library
            .browse(currentFolder.id, relativeDirectory: _browseDirectory, category: _mediaFilter.category)
            .isEmpty) {
      _browseDirectory = '';
    }
  }

  void _openSource(LocalMediaFolder folder) {
    if (!folder.isAvailable) return;
    setState(() {
      _browseFolderId = folder.id;
      _browseDirectory = '';
    });
  }

  void _openDirectory(LocalMediaDirectory directory) {
    setState(() {
      _browseFolderId = directory.folderId;
      _browseDirectory = directory.relativePath;
    });
  }

  void _openBreadcrumbDirectory(String relativeDirectory) {
    setState(() => _browseDirectory = relativeDirectory);
  }

  void _setMediaFilter(_LocalMediaFilter filter) {
    if (_mediaFilter == filter) return;
    setState(() {
      _mediaFilter = filter;
      _browseDirectory = '';
    });
  }

  void _goUp(LocalMediaLibrarySnapshot library) {
    if (_browseDirectory.isNotEmpty) {
      final segments = _browseDirectory.split('/');
      setState(() => _browseDirectory = segments.length == 1 ? '' : segments.sublist(0, segments.length - 1).join('/'));
      return;
    }
    if (library.folders.where((folder) => folder.isAvailable).length > 1) {
      setState(() => _browseFolderId = null);
    }
  }

  @override
  Widget build(BuildContext context) {
    final library = _library;
    if (_isLoading && library == null) {
      return const Center(child: CircularProgressIndicator());
    }
    if (_error != null && library == null) {
      return _MessageState(icon: Symbols.error_rounded, title: _error!, actionLabel: t.common.retry, onAction: reload);
    }
    if (library == null || library.folders.isEmpty) {
      return _MessageState(
        icon: Symbols.folder_open_rounded,
        title: t.downloads.noLocalFolders,
        subtitle: t.downloads.noLocalFoldersDescription,
        actionLabel: t.downloads.addLocalFolder,
        onAction: addFolder,
      );
    }

    final activeFolder = library.folders.where((folder) => folder.id == _browseFolderId).firstOrNull;
    final browseLevel = activeFolder == null
        ? null
        : library.browse(activeFolder.id, relativeDirectory: _browseDirectory, category: _mediaFilter.category);
    final hasFilteredVideos =
        _mediaFilter == _LocalMediaFilter.all || library.videos.any((video) => video.category == _mediaFilter.category);
    final canGoUp = _browseDirectory.isNotEmpty || library.folders.where((folder) => folder.isAvailable).length > 1;
    return RefreshIndicator(
      onRefresh: reload,
      child: CustomScrollView(
        physics: const AlwaysScrollableScrollPhysics(),
        slivers: [
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
              child: Wrap(
                spacing: 8,
                runSpacing: 8,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  for (final folder in library.folders)
                    InputChip(
                      avatar: AppIcon(folder.isAvailable ? Symbols.folder_rounded : Symbols.usb_off_rounded, size: 18),
                      label: Text(
                        folder.isAvailable ? folder.name : t.downloads.localFolderUnavailable(folder: folder.name),
                      ),
                      selected: folder.id == _browseFolderId,
                      onPressed: folder.isAvailable ? () => _openSource(folder) : null,
                      onDeleted: () => _removeFolder(folder),
                    ),
                  ActionChip(
                    avatar: const AppIcon(Symbols.create_new_folder_rounded, size: 18),
                    label: Text(t.downloads.addLocalFolder),
                    onPressed: addFolder,
                  ),
                  ActionChip(
                    avatar: const AppIcon(Symbols.cloud_download_rounded, size: 18),
                    label: Text(t.downloads.tmdbMetadata),
                    onPressed: _openTmdbSettings,
                  ),
                ],
              ),
            ),
          ),
          if (_isLoading) const SliverToBoxAdapter(child: LinearProgressIndicator()),
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
              child: Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  ChoiceChip(
                    avatar: const AppIcon(Symbols.video_library_rounded, size: 18),
                    label: Text(t.libraries.groupings.all),
                    selected: _mediaFilter == _LocalMediaFilter.all,
                    onSelected: (_) => _setMediaFilter(_LocalMediaFilter.all),
                  ),
                  ChoiceChip(
                    avatar: const AppIcon(Symbols.tv_rounded, size: 18),
                    label: Text(t.libraries.groupings.shows),
                    selected: _mediaFilter == _LocalMediaFilter.tvShows,
                    onSelected: (_) => _setMediaFilter(_LocalMediaFilter.tvShows),
                  ),
                  ChoiceChip(
                    avatar: const AppIcon(Symbols.movie_rounded, size: 18),
                    label: Text(t.libraries.groupings.movies),
                    selected: _mediaFilter == _LocalMediaFilter.movies,
                    onSelected: (_) => _setMediaFilter(_LocalMediaFilter.movies),
                  ),
                ],
              ),
            ),
          ),
          if (_error != null)
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                child: Text(_error!, style: TextStyle(color: Theme.of(context).colorScheme.error)),
              ),
            ),
          if (activeFolder != null)
            SliverToBoxAdapter(
              child: _DirectoryBreadcrumb(
                folder: activeFolder,
                relativeDirectory: _browseDirectory,
                canGoUp: canGoUp,
                onGoUp: () => _goUp(library),
                onFolderTap: () => _openBreadcrumbDirectory(''),
                onDirectoryTap: _openBreadcrumbDirectory,
              ),
            ),
          if (library.videos.isEmpty)
            SliverFillRemaining(
              hasScrollBody: false,
              child: _MessageState(
                icon: Symbols.video_file_rounded,
                title: t.downloads.noLocalVideos,
                subtitle: t.downloads.noLocalVideosDescription,
                actionLabel: t.common.refresh,
                onAction: reload,
              ),
            )
          else if (!hasFilteredVideos)
            SliverFillRemaining(
              hasScrollBody: false,
              child: _MessageState(
                icon: Symbols.filter_alt_off_rounded,
                title: t.libraries.noItemsMatchFilters,
                actionLabel: t.libraries.resetFilters,
                onAction: () => _setMediaFilter(_LocalMediaFilter.all),
              ),
            )
          else if (activeFolder == null)
            SliverList.builder(
              itemCount: library.folders.length,
              itemBuilder: (context, index) {
                final folder = library.folders[index];
                return _LocalFolderTile(
                  name: folder.isAvailable ? folder.name : t.downloads.localFolderUnavailable(folder: folder.name),
                  isAvailable: folder.isAvailable,
                  onTap: folder.isAvailable ? () => _openSource(folder) : null,
                );
              },
            )
          else if (browseLevel == null || browseLevel.isEmpty)
            SliverFillRemaining(
              hasScrollBody: false,
              child: _MessageState(
                icon: Symbols.video_file_rounded,
                title: t.downloads.noLocalVideos,
                subtitle: t.downloads.noLocalVideosDescription,
                actionLabel: t.common.refresh,
                onAction: reload,
              ),
            )
          else
            SliverList.builder(
              itemCount: browseLevel.directories.length + browseLevel.videos.length,
              itemBuilder: (context, index) {
                if (index < browseLevel.directories.length) {
                  final directory = browseLevel.directories[index];
                  return _LocalFolderTile(
                    name: directory.name,
                    isAvailable: true,
                    onTap: () => _openDirectory(directory),
                  );
                }
                final video = browseLevel.videos[index - browseLevel.directories.length];
                return _LocalVideoTile(
                  video: video,
                  progress: _progress[video.id],
                  metadata: _metadata[video.id],
                  onInfo: _metadata[video.id] == null ? null : () => _showMetadataDetails(_metadata[video.id]!),
                  onTap: () => _play(video),
                );
              },
            ),
          const SliverPadding(padding: EdgeInsets.only(bottom: 24)),
        ],
      ),
    );
  }
}

class _TmdbMetadataDialog extends StatefulWidget {
  final LocalMediaLibrarySnapshot library;
  final ValueChanged<Map<String, LocalMediaMetadata>> onMetadataChanged;

  const _TmdbMetadataDialog({required this.library, required this.onMetadataChanged});

  @override
  State<_TmdbMetadataDialog> createState() => _TmdbMetadataDialogState();
}

class _TmdbMetadataDialogState extends State<_TmdbMetadataDialog> {
  final _apiKeyController = TextEditingController();
  bool _loading = true;
  bool _busy = false;
  bool _obscureKey = true;
  String? _message;
  bool _messageIsError = false;
  LocalMediaMetadataCacheInfo? _cacheInfo;
  LocalMediaScanProgress? _scanProgress;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _apiKeyController.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final results = await Future.wait<Object?>([
      LocalMediaMetadataService.instance.loadApiKey(),
      LocalMediaMetadataService.instance.cacheInfo(),
    ]);
    if (!mounted) return;
    _apiKeyController.text = results[0] as String? ?? '';
    setState(() {
      _cacheInfo = results[1] as LocalMediaMetadataCacheInfo;
      _loading = false;
    });
  }

  Future<void> _scan() async {
    final apiKey = _apiKeyController.text.trim();
    if (apiKey.isEmpty) {
      setState(() {
        _message = t.downloads.tmdbApiKeyRequired;
        _messageIsError = true;
      });
      return;
    }

    setState(() {
      _busy = true;
      _message = t.downloads.tmdbScanning;
      _messageIsError = false;
      _scanProgress = null;
    });
    try {
      final service = LocalMediaMetadataService.instance;
      await service.validateApiKey(apiKey);
      await service.saveApiKey(apiKey);
      if (!mounted) return;
      final result = await service.scan(
        widget.library,
        apiKey: apiKey,
        language: Localizations.localeOf(context).toLanguageTag(),
        onProgress: (progress) {
          if (mounted) setState(() => _scanProgress = progress);
        },
      );
      final metadata = await service.loadAll();
      final cacheInfo = await service.cacheInfo();
      if (!mounted) return;
      widget.onMetadataChanged(metadata);
      setState(() {
        _cacheInfo = cacheInfo;
        _message = t.downloads.tmdbScanComplete(matched: result.matched, total: result.total);
        _messageIsError = false;
        _scanProgress = null;
      });
    } on TmdbApiException catch (error) {
      await _refreshMetadataFromCache();
      if (!mounted) return;
      setState(() {
        _message = error.statusCode == 401 ? t.downloads.tmdbInvalidApiKey : t.downloads.tmdbScanFailed;
        _messageIsError = true;
      });
    } catch (_) {
      await _refreshMetadataFromCache();
      if (!mounted) return;
      setState(() {
        _message = t.downloads.tmdbScanFailed;
        _messageIsError = true;
      });
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _refreshMetadataFromCache() async {
    try {
      final service = LocalMediaMetadataService.instance;
      final metadata = await service.loadAll();
      final cacheInfo = await service.cacheInfo();
      if (!mounted) return;
      widget.onMetadataChanged(metadata);
      setState(() => _cacheInfo = cacheInfo);
    } catch (_) {
      // Keep the original scan error visible if refreshing the cache also fails.
    }
  }

  Future<void> _clearCache() async {
    final confirmed =
        await showDialog<bool>(
          context: context,
          builder: (context) => AlertDialog(
            title: Text(t.downloads.tmdbClearCache),
            content: Text(t.downloads.tmdbClearCacheConfirm),
            actions: [
              TextButton(onPressed: () => Navigator.pop(context, false), child: Text(t.common.cancel)),
              FilledButton(onPressed: () => Navigator.pop(context, true), child: Text(t.common.delete)),
            ],
          ),
        ) ??
        false;
    if (!confirmed) return;
    setState(() => _busy = true);
    await LocalMediaMetadataService.instance.clearCache();
    if (!mounted) return;
    widget.onMetadataChanged(const {});
    setState(() {
      _cacheInfo = const LocalMediaMetadataCacheInfo(itemCount: 0, sizeBytes: 0);
      _message = t.downloads.tmdbCacheCleared;
      _messageIsError = false;
      _busy = false;
    });
  }

  Future<void> _removeKey() async {
    await LocalMediaMetadataService.instance.saveApiKey('');
    if (!mounted) return;
    _apiKeyController.clear();
    setState(() {
      _message = t.downloads.tmdbKeyRemoved;
      _messageIsError = false;
    });
  }

  String _formatBytes(int bytes) {
    if (bytes < 1024) return '$bytes B';
    final kilobytes = bytes / 1024;
    if (kilobytes < 1024) return '${kilobytes.toStringAsFixed(1)} KB';
    return '${(kilobytes / 1024).toStringAsFixed(1)} MB';
  }

  @override
  Widget build(BuildContext context) {
    final cacheInfo = _cacheInfo;
    return AlertDialog(
      title: Text(t.downloads.tmdbMetadata),
      content: SizedBox(
        width: 520,
        child: _loading
            ? const Center(child: CircularProgressIndicator())
            : SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Center(child: SvgPicture.asset('assets/tmdb_logo.svg', width: 54, height: 40)),
                    const SizedBox(height: 12),
                    Text(t.downloads.tmdbMetadataDescription),
                    const SizedBox(height: 16),
                    TextField(
                      controller: _apiKeyController,
                      enabled: !_busy,
                      obscureText: _obscureKey,
                      autocorrect: false,
                      enableSuggestions: false,
                      decoration: InputDecoration(
                        labelText: t.downloads.tmdbApiKey,
                        prefixIcon: const AppIcon(Symbols.key_rounded),
                        suffixIcon: IconButton(
                          onPressed: () => setState(() => _obscureKey = !_obscureKey),
                          icon: AppIcon(_obscureKey ? Symbols.visibility_rounded : Symbols.visibility_off_rounded),
                        ),
                      ),
                      onSubmitted: _busy ? null : (_) => _scan(),
                    ),
                    const SizedBox(height: 12),
                    if (cacheInfo != null)
                      Text(
                        t.downloads.tmdbCacheStatus(
                          count: cacheInfo.itemCount,
                          size: _formatBytes(cacheInfo.sizeBytes),
                        ),
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                    if (_message != null && (!_busy || _scanProgress == null)) ...[
                      const SizedBox(height: 12),
                      Text(
                        _message!,
                        style: TextStyle(
                          color: _messageIsError ? Theme.of(context).colorScheme.error : null,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ],
                    if (_busy) ...[
                      const SizedBox(height: 12),
                      LinearProgressIndicator(value: _scanProgress?.fraction),
                      if (_scanProgress case final progress?) ...[
                        const SizedBox(height: 8),
                        Text(
                          t.downloads.tmdbScanProgress(
                            current: progress.current,
                            total: progress.total,
                            percent: (progress.fraction * 100).round(),
                          ),
                          style: Theme.of(context).textTheme.bodyMedium?.copyWith(fontWeight: FontWeight.w600),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          progress.currentFile,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: Theme.of(context).textTheme.bodySmall,
                        ),
                        const SizedBox(height: 2),
                        Text(
                          t.downloads.tmdbMatchedSoFar(matched: progress.matched),
                          style: Theme.of(context).textTheme.bodySmall,
                        ),
                      ],
                    ],
                    const SizedBox(height: 16),
                    Text(
                      t.downloads.tmdbAttribution,
                      style: Theme.of(
                        context,
                      ).textTheme.bodySmall?.copyWith(color: Theme.of(context).colorScheme.onSurfaceVariant),
                    ),
                  ],
                ),
              ),
      ),
      actions: [
        if ((cacheInfo?.itemCount ?? 0) > 0)
          TextButton(onPressed: _busy ? null : _clearCache, child: Text(t.downloads.tmdbClearCache)),
        if (_apiKeyController.text.isNotEmpty)
          TextButton(onPressed: _busy ? null : _removeKey, child: Text(t.downloads.tmdbRemoveKey)),
        TextButton(onPressed: _busy ? null : () => Navigator.pop(context), child: Text(t.common.close)),
        FilledButton.icon(
          onPressed: _busy ? null : _scan,
          icon: const AppIcon(Symbols.manage_search_rounded),
          label: Text((cacheInfo?.itemCount ?? 0) > 0 ? t.downloads.tmdbScanAgain : t.downloads.tmdbSaveAndScan),
        ),
      ],
    );
  }
}

class _LocalMetadataDetailsDialog extends StatelessWidget {
  final LocalMediaMetadata metadata;

  const _LocalMetadataDetailsDialog({required this.metadata});

  @override
  Widget build(BuildContext context) {
    final imagePath = metadata.backdropFile ?? metadata.posterFile;
    final episodeLabel = metadata.seasonNumber != null && metadata.episodeNumber != null
        ? 'S${metadata.seasonNumber!.toString().padLeft(2, '0')}E${metadata.episodeNumber!.toString().padLeft(2, '0')}'
        : null;
    final facts = [
      metadata.seriesTitle,
      episodeLabel,
      metadata.year?.toString(),
      if (metadata.rating != null) '★ ${metadata.rating!.toStringAsFixed(1)}',
    ].whereType<String>().join(' • ');

    Widget section(String title, List<String> values) => Padding(
      padding: const EdgeInsets.only(top: 14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(title, style: Theme.of(context).textTheme.titleSmall),
          const SizedBox(height: 4),
          Text(values.join(', ')),
        ],
      ),
    );

    return AlertDialog(
      title: Text(metadata.title),
      content: SizedBox(
        width: 560,
        child: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (imagePath != null) ...[
                ClipRRect(
                  borderRadius: BorderRadius.circular(tokens(context).radiusMd),
                  child: AspectRatio(
                    aspectRatio: 16 / 9,
                    child: Image.file(File(imagePath), fit: BoxFit.cover),
                  ),
                ),
                const SizedBox(height: 12),
              ],
              if (facts.isNotEmpty)
                Text(facts, style: Theme.of(context).textTheme.bodyMedium?.copyWith(fontWeight: FontWeight.w600)),
              if (metadata.overview case final overview? when overview.isNotEmpty) ...[
                const SizedBox(height: 12),
                Text(overview),
              ],
              if (metadata.genres.isNotEmpty) section(t.downloads.tmdbGenres, metadata.genres),
              if (metadata.directors.isNotEmpty) section(t.downloads.tmdbDirectors, metadata.directors),
              if (metadata.cast.isNotEmpty) section(t.downloads.tmdbCast, metadata.cast),
            ],
          ),
        ),
      ),
      actions: [TextButton(onPressed: () => Navigator.pop(context), child: Text(t.common.close))],
    );
  }
}

class _DirectoryBreadcrumb extends StatelessWidget {
  final LocalMediaFolder folder;
  final String relativeDirectory;
  final bool canGoUp;
  final VoidCallback onGoUp;
  final VoidCallback onFolderTap;
  final ValueChanged<String> onDirectoryTap;

  const _DirectoryBreadcrumb({
    required this.folder,
    required this.relativeDirectory,
    required this.canGoUp,
    required this.onGoUp,
    required this.onFolderTap,
    required this.onDirectoryTap,
  });

  @override
  Widget build(BuildContext context) {
    final segments = relativeDirectory.isEmpty ? const <String>[] : relativeDirectory.split('/');
    return Padding(
      padding: const EdgeInsets.fromLTRB(8, 0, 8, 8),
      child: Row(
        children: [
          IconButton(icon: const AppIcon(Symbols.arrow_back_rounded), onPressed: canGoUp ? onGoUp : null),
          Expanded(
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                children: [
                  TextButton.icon(
                    onPressed: onFolderTap,
                    icon: const AppIcon(Symbols.usb_rounded, size: 18),
                    label: Text(folder.name),
                  ),
                  for (var index = 0; index < segments.length; index++) ...[
                    const AppIcon(Symbols.chevron_right_rounded, size: 18),
                    TextButton(
                      onPressed: () => onDirectoryTap(segments.take(index + 1).join('/')),
                      child: Text(segments[index]),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _LocalFolderTile extends StatelessWidget {
  final String name;
  final bool isAvailable;
  final VoidCallback? onTap;

  const _LocalFolderTile({required this.name, required this.isAvailable, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final tk = tokens(context);
    return ListTile(
      contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
      leading: Container(
        width: 48,
        height: 48,
        decoration: BoxDecoration(color: tk.surface, borderRadius: BorderRadius.circular(tk.radiusSm)),
        child: AppIcon(
          isAvailable ? Symbols.folder_rounded : Symbols.usb_off_rounded,
          color: isAvailable ? Theme.of(context).colorScheme.primary : tk.textMuted,
        ),
      ),
      title: Text(name, maxLines: 2, overflow: TextOverflow.ellipsis),
      trailing: isAvailable ? const AppIcon(Symbols.chevron_right_rounded) : null,
      onTap: onTap,
    );
  }
}

class _LocalVideoTile extends StatelessWidget {
  final LocalMediaVideo video;
  final LocalMediaProgress? progress;
  final LocalMediaMetadata? metadata;
  final VoidCallback? onInfo;
  final VoidCallback onTap;

  const _LocalVideoTile({
    required this.video,
    required this.progress,
    required this.metadata,
    required this.onInfo,
    required this.onTap,
  });

  String _formatPosition(int milliseconds) {
    final duration = Duration(milliseconds: milliseconds);
    final hours = duration.inHours;
    final minutes = duration.inMinutes.remainder(60).toString().padLeft(2, '0');
    final seconds = duration.inSeconds.remainder(60).toString().padLeft(2, '0');
    return hours > 0 ? '$hours:$minutes:$seconds' : '${duration.inMinutes}:$seconds';
  }

  @override
  Widget build(BuildContext context) {
    final tk = tokens(context);
    final watched = progress?.watched == true;
    final resumePosition = progress?.resumePositionMs;
    final progressFraction = progress?.fraction ?? 0;
    final status = resumePosition != null
        ? t.downloads.localVideoResume(position: _formatPosition(resumePosition))
        : watched
        ? t.downloads.localVideoWatched
        : t.downloads.localVideoUnwatched;
    final episodeLabel = metadata?.seasonNumber != null && metadata?.episodeNumber != null
        ? 'S${metadata!.seasonNumber!.toString().padLeft(2, '0')}E${metadata!.episodeNumber!.toString().padLeft(2, '0')}'
        : null;
    final metadataLabel = [
      metadata?.seriesTitle,
      episodeLabel,
      metadata?.year?.toString(),
    ].whereType<String>().join(' • ');

    return ListTile(
      contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
      leading: _LocalVideoThumbnail(video: video, watched: watched, metadata: metadata),
      title: Text(metadata?.title ?? video.displayTitle, maxLines: 1, overflow: TextOverflow.ellipsis),
      subtitle: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (metadataLabel.isNotEmpty)
            Text(
              metadataLabel,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: Theme.of(context).textTheme.bodySmall?.copyWith(fontWeight: FontWeight.w600),
            ),
          if (metadata?.overview case final overview? when overview.isNotEmpty)
            Text(overview, maxLines: 2, overflow: TextOverflow.ellipsis),
          Text(status, style: Theme.of(context).textTheme.bodySmall?.copyWith(color: tk.textMuted)),
          if (resumePosition != null && progressFraction > 0)
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: LinearProgressIndicator(value: progressFraction, minHeight: 3),
            ),
        ],
      ),
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (video.subtitleUri != null) ...[
            const AppIcon(Symbols.closed_caption_rounded, size: 20),
            const SizedBox(width: 8),
          ],
          if (onInfo != null)
            IconButton(tooltip: t.downloads.tmdbMetadata, onPressed: onInfo, icon: const AppIcon(Symbols.info_rounded)),
          const AppIcon(Symbols.chevron_right_rounded),
        ],
      ),
      onTap: onTap,
    );
  }
}

class _LocalVideoThumbnail extends StatelessWidget {
  final LocalMediaVideo video;
  final bool watched;
  final LocalMediaMetadata? metadata;

  const _LocalVideoThumbnail({required this.video, required this.watched, required this.metadata});

  @override
  Widget build(BuildContext context) {
    final tk = tokens(context);
    return Container(
      width: 96,
      height: 54,
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(color: tk.surface, borderRadius: BorderRadius.circular(tk.radiusSm)),
      child: Stack(
        fit: StackFit.expand,
        children: [
          if (metadata?.backdropFile ?? metadata?.posterFile case final metadataImage?)
            Image.file(
              File(metadataImage),
              fit: BoxFit.cover,
              cacheWidth: 384,
              gaplessPlayback: true,
              errorBuilder: (_, _, _) => Center(child: AppIcon(Symbols.video_file_rounded, color: tk.textMuted)),
            )
          else
            FutureBuilder<String?>(
              future: LocalMediaService.instance.loadThumbnail(video),
              builder: (context, snapshot) {
                final path = snapshot.data;
                if (path == null) {
                  return Center(child: AppIcon(Symbols.video_file_rounded, color: tk.textMuted));
                }
                return Image.file(
                  File(path),
                  fit: BoxFit.cover,
                  cacheWidth: 384,
                  gaplessPlayback: true,
                  errorBuilder: (_, _, _) => Center(child: AppIcon(Symbols.video_file_rounded, color: tk.textMuted)),
                );
              },
            ),
          Positioned(
            left: 4,
            bottom: 4,
            child: Container(
              width: 24,
              height: 24,
              decoration: BoxDecoration(color: Colors.black.withValues(alpha: 0.68), shape: BoxShape.circle),
              child: AppIcon(
                watched ? Symbols.check_rounded : Symbols.play_arrow_rounded,
                size: 18,
                color: Colors.white,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _MessageState extends StatelessWidget {
  final IconData icon;
  final String title;
  final String? subtitle;
  final String actionLabel;
  final VoidCallback onAction;

  const _MessageState({
    required this.icon,
    required this.title,
    this.subtitle,
    required this.actionLabel,
    required this.onAction,
  });

  @override
  Widget build(BuildContext context) {
    final tk = tokens(context);
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            AppIcon(icon, size: 64, color: tk.textMuted),
            const SizedBox(height: 16),
            Text(title, style: Theme.of(context).textTheme.titleLarge, textAlign: TextAlign.center),
            if (subtitle != null) ...[
              const SizedBox(height: 8),
              Text(
                subtitle!,
                style: Theme.of(context).textTheme.bodyMedium?.copyWith(color: tk.textMuted),
                textAlign: TextAlign.center,
              ),
            ],
            const SizedBox(height: 20),
            FilledButton.icon(
              onPressed: onAction,
              icon: const AppIcon(Symbols.create_new_folder_rounded),
              label: Text(actionLabel),
            ),
          ],
        ),
      ),
    );
  }
}
