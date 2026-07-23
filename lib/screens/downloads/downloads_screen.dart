import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import '../../media/ids.dart';
import 'package:material_symbols_icons/symbols.dart';
import 'package:provider/provider.dart';
import '../../focus/focusable_action_bar.dart';
import '../../media/media_item.dart';
import '../../providers/download_provider.dart';
import '../../providers/multi_server_provider.dart';
import '../../services/music/music_playback_service.dart';
import '../../services/local_media_metadata_service.dart';
import '../../services/local_media_service.dart';
import '../../theme/mono_tokens.dart';
import '../../utils/music_navigation.dart';
import '../../utils/video_player_navigation.dart';
import '../../utils/snackbar_helper.dart';
import '../../media/media_backend.dart';
import '../../media/media_kind.dart';
import '../../widgets/app_icon.dart';
import '../../widgets/focusable_tab_chip.dart';
import '../../widgets/music/mini_player.dart';
import '../../widgets/music/track_row.dart';
import '../../services/settings_service.dart';
import '../../widgets/settings_builder.dart';
import '../../utils/global_key_utils.dart';
import '../../mixins/tab_navigation_mixin.dart';
import '../../mixins/refreshable.dart';
import '../../utils/media_image_helper.dart';
import '../../utils/platform_detector.dart';
import '../../widgets/desktop_app_bar.dart';
import '../../widgets/focusable_media_card.dart';
import '../../widgets/media_card_sliver_layout.dart';
import '../../widgets/download_tree_view.dart';
import '../main_screen.dart';
import '../libraries/state_messages.dart';
import '../../i18n/strings.g.dart';
import 'local_media_library.dart';
import 'sync_rules_screen.dart';

class DownloadsScreen extends StatefulWidget {
  const DownloadsScreen({super.key});

  @override
  State<DownloadsScreen> createState() => DownloadsScreenState();
}

class DownloadsScreenState extends State<DownloadsScreen>
    with TickerProviderStateMixin, TabNavigationMixin, FocusableTab {
  // Focus nodes for tab chips
  final _queueTabChipFocusNode = FocusNode(debugLabel: 'tab_chip_queue');
  final _tvShowsTabChipFocusNode = FocusNode(debugLabel: 'tab_chip_tv_shows');
  final _moviesTabChipFocusNode = FocusNode(debugLabel: 'tab_chip_movies');
  final _musicTabChipFocusNode = FocusNode(debugLabel: 'tab_chip_music');
  final _localMediaTabChipFocusNode = FocusNode(debugLabel: 'tab_chip_local_media');
  final _actionBarKey = GlobalKey<FocusableActionBarState>();
  final _localMediaKey = GlobalKey<LocalMediaLibraryState>();

  bool get _supportsLocalMedia => LocalMediaService.instance.isSupported && !PlatformDetector.isAppleTV();

  @override
  List<FocusNode> get tabChipFocusNodes => [
    _queueTabChipFocusNode,
    _tvShowsTabChipFocusNode,
    _moviesTabChipFocusNode,
    _musicTabChipFocusNode,
    if (_supportsLocalMedia) _localMediaTabChipFocusNode,
  ];

  @override
  void initState() {
    super.initState();
    suppressAutoFocus = true; // Start suppressed
    initTabNavigation();
  }

  @override
  void dispose() {
    _queueTabChipFocusNode.dispose();
    _tvShowsTabChipFocusNode.dispose();
    _moviesTabChipFocusNode.dispose();
    _musicTabChipFocusNode.dispose();
    _localMediaTabChipFocusNode.dispose();
    disposeTabNavigation();
    super.dispose();
  }

  @override
  void onTabChanged() {
    if (!tabController.indexIsChanging) {
      super.onTabChanged();
    }
  }

  @override
  void focusActiveTabIfReady() {
    suppressAutoFocus = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      getTabChipFocusNode(tabController.index).requestFocus();
    });
  }

  /// Focus the first item in the currently active tab
  void _focusCurrentTab() {
    // Re-enable auto-focus since user is navigating into tab content
    setState(() {
      suppressAutoFocus = false;
    });

    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      // Focus will be handled by the tab content
    });
  }

  Widget _buildTabChip(String label, int index) {
    return buildTabChip(
      label,
      index,
      onSelectWhenActive: _focusCurrentTab,
      onNavigateDown: _focusCurrentTab,
      onNavigateToActions: () => _actionBarKey.currentState?.requestFocusOnFirst(),
    );
  }

  /// Build the app bar title - either tabs on desktop or simple title on mobile
  Widget _buildAppBarTitle() {
    // On desktop/TV with side nav, show tabs in app bar
    if (PlatformDetector.shouldUseSideNavigation(context)) {
      return TabChipStrip(
        children: [
          _buildTabChip(t.downloads.manage, 0),
          const SizedBox(width: 8),
          _buildTabChip(t.downloads.tvShows, 1),
          const SizedBox(width: 8),
          _buildTabChip(t.downloads.movies, 2),
          const SizedBox(width: 8),
          _buildTabChip(t.downloads.music, 3),
          if (_supportsLocalMedia) ...[const SizedBox(width: 8), _buildTabChip(t.downloads.localMedia, 4)],
        ],
      );
    }

    // On mobile, show simple title
    return Text(t.downloads.title);
  }

  Future<void> _openLocalVideo() async {
    LocalMediaFile? file;
    try {
      file = await LocalMediaService.instance.pickVideo();
      if (file == null || !mounted) return;

      final metadata = MediaItem(
        id: 'local:${file.accessToken}',
        backend: MediaBackend.plex,
        kind: MediaKind.movie,
        title: file.displayTitle,
      );
      await navigateToLocalVideo(context, metadata: metadata, uri: file.uri, persistProgress: false);
    } catch (e) {
      if (mounted) showErrorSnackBar(context, t.downloads.openVideoFileFailed);
    } finally {
      if (file != null) {
        try {
          await LocalMediaService.instance.release(file.accessToken);
        } catch (_) {
          // The picker resource is also released when the native owner dies.
        }
      }
    }
  }

  void _addLocalFolder() {
    if (!_supportsLocalMedia) return;
    setState(() => tabController.index = 4);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _localMediaKey.currentState?.addFolder();
    });
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: CustomScrollView(
        primary: false,
        slivers: [
          DesktopSliverAppBar(
            title: _buildAppBarTitle(),
            floating: true,
            pinned: true,
            backgroundColor: Theme.of(context).scaffoldBackgroundColor,
            surfaceTintColor: Colors.transparent,
            shadowColor: Colors.transparent,
            scrolledUnderElevation: 0,
            actions: [
              FocusableActionBar(
                key: _actionBarKey,
                onNavigateLeft: () => getTabChipFocusNode(tabCount - 1).requestFocus(),
                onNavigateDown: _focusCurrentTab,
                actions: [
                  if (_supportsLocalMedia)
                    FocusableAction(
                      icon: Symbols.create_new_folder_rounded,
                      tooltip: t.downloads.addLocalFolder,
                      onPressed: _addLocalFolder,
                    ),
                  if (_supportsLocalMedia)
                    FocusableAction(
                      icon: Symbols.file_open_rounded,
                      tooltip: t.downloads.openVideoFile,
                      onPressed: _openLocalVideo,
                    ),
                  FocusableAction(
                    icon: Symbols.rule_settings_rounded,
                    tooltip: t.downloads.activeSyncRules,
                    onPressed: () =>
                        Navigator.push(context, MaterialPageRoute(builder: (_) => const SyncRulesScreen())),
                  ),
                ],
              ),
            ],
          ),
          SliverFillRemaining(
            child: Column(
              children: [
                // Tab selector chips (only on mobile - desktop has them in app bar)
                if (!PlatformDetector.shouldUseSideNavigation(context))
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                    alignment: .centerLeft,
                    child: SingleChildScrollView(
                      scrollDirection: Axis.horizontal,
                      child: Row(
                        children: [
                          _buildTabChip(t.downloads.manage, 0),
                          const SizedBox(width: 8),
                          _buildTabChip(t.downloads.tvShows, 1),
                          const SizedBox(width: 8),
                          _buildTabChip(t.downloads.movies, 2),
                          const SizedBox(width: 8),
                          _buildTabChip(t.downloads.music, 3),
                          if (_supportsLocalMedia) ...[
                            const SizedBox(width: 8),
                            _buildTabChip(t.downloads.localMedia, 4),
                          ],
                        ],
                      ),
                    ),
                  ),
                // Tab content
                Expanded(
                  child: TabBarView(
                    controller: tabController,
                    children: [
                      Consumer2<DownloadProvider, MultiServerProvider>(
                        builder: (context, downloadProvider, serverProvider, _) {
                          // Resolve the owning server's client from a download's
                          // globalKey (`serverId:ratingKey`). Backend-neutral —
                          // Jellyfin downloads also surface here, so the
                          // resume/retry buttons need a [MediaServerClient]
                          // (not a [PlexClient]) for both code paths.
                          getClient(String globalKey) {
                            final serverId = parseGlobalKey(globalKey)?.serverId ?? globalKey;
                            return serverProvider.serverManager.getClient(ServerId(serverId));
                          }

                          return DownloadTreeView(
                            downloads: downloadProvider.downloads,
                            metadata: downloadProvider.metadata,
                            onPause: downloadProvider.pauseDownload,
                            onResume: (globalKey) {
                              final client = getClient(globalKey);
                              if (client != null) {
                                downloadProvider.resumeDownload(globalKey, client);
                              }
                            },
                            onRetry: (globalKey) {
                              final client = getClient(globalKey);
                              if (client != null) {
                                downloadProvider.retryDownload(globalKey, client);
                              }
                            },
                            onCancel: downloadProvider.cancelDownload,
                            onDelete: downloadProvider.deleteDownload,
                            onNavigateLeft: () => MainScreenFocusScope.focusSidebarOf(context),
                            onBack: focusTabBar,
                            suppressAutoFocus: suppressAutoFocus,
                          );
                        },
                      ),
                      _DownloadsGridContent(
                        type: DownloadType.tvShows,
                        suppressAutoFocus: suppressAutoFocus,
                        onBack: focusTabBar,
                      ),
                      _DownloadsGridContent(
                        type: DownloadType.movies,
                        suppressAutoFocus: suppressAutoFocus,
                        onBack: focusTabBar,
                      ),
                      _DownloadedMusicContent(suppressAutoFocus: suppressAutoFocus, onBack: focusTabBar),
                      if (_supportsLocalMedia) LocalMediaLibrary(key: _localMediaKey),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

enum DownloadType { manage, tvShows, movies }

class _LocalCategorizedVideo {
  final LocalMediaVideo video;
  final LocalMediaMetadata metadata;
  final LocalMediaProgress? progress;
  final MediaItem item;

  _LocalCategorizedVideo({required this.video, required this.metadata, required this.progress, String? showId})
    : item = MediaItem(
        id: video.id,
        backend: MediaBackend.plex,
        kind: video.category == LocalMediaCategory.tvShow ? MediaKind.episode : MediaKind.movie,
        guid: 'tmdb://${metadata.tmdbId}',
        title: metadata.title,
        summary: metadata.overview,
        originalTitle: metadata.originalTitle,
        year: metadata.year,
        originallyAvailableAt: metadata.releaseDate,
        parentId: metadata.seasonNumber == null || showId == null ? null : '$showId:season:${metadata.seasonNumber}',
        parentTitle: metadata.seasonNumber == null ? null : 'Season ${metadata.seasonNumber}',
        parentIndex: metadata.seasonNumber,
        index: metadata.episodeNumber,
        grandparentId: showId,
        grandparentTitle: metadata.seriesTitle,
        thumbPath: metadata.backdropFile ?? metadata.posterFile,
        artPath: metadata.backdropFile,
        rating: metadata.rating,
        genres: metadata.genres,
        directors: metadata.directors,
        durationMs: progress?.durationMs,
        viewOffsetMs: progress?.resumePositionMs,
        viewCount: progress?.watched == true ? 1 : 0,
      );

  String? get posterPath => metadata.posterFile ?? metadata.backdropFile;
}

class _DownloadGridEntry {
  final MediaItem item;
  final String? localPosterPath;
  final _LocalCategorizedVideo? localMovie;
  final List<_LocalCategorizedVideo> localEpisodes;

  const _DownloadGridEntry.server(this.item) : localPosterPath = null, localMovie = null, localEpisodes = const [];

  const _DownloadGridEntry.localMovie(this.item, this.localMovie, this.localPosterPath) : localEpisodes = const [];

  const _DownloadGridEntry.localShow(this.item, this.localEpisodes, this.localPosterPath) : localMovie = null;

  bool get isLocal => localMovie != null || localEpisodes.isNotEmpty;
}

/// Grid content for TV Shows and Movies tabs
class _DownloadsGridContent extends StatefulWidget {
  final DownloadType type;
  final bool suppressAutoFocus;
  final VoidCallback? onBack;

  const _DownloadsGridContent({required this.type, required this.suppressAutoFocus, this.onBack});

  @override
  State<_DownloadsGridContent> createState() => _DownloadsGridContentState();
}

class _DownloadsGridContentState extends State<_DownloadsGridContent> {
  final FocusNode _firstItemFocusNode = FocusNode(debugLabel: 'DownloadsGrid_firstItem');
  LocalMediaLibrarySnapshot _localLibrary = const LocalMediaLibrarySnapshot(folders: [], videos: []);
  Map<String, LocalMediaMetadata> _localMetadata = const {};
  Map<String, LocalMediaProgress> _localProgress = const {};
  final List<StreamSubscription<void>> _localSubscriptions = [];

  @override
  void initState() {
    super.initState();
    if (LocalMediaService.instance.isSupported) {
      _localSubscriptions
        ..add(LocalMediaMetadataService.instance.changes.listen((_) => unawaited(_loadLocalMedia())))
        ..add(LocalMediaService.instance.libraryChanges.listen((_) => unawaited(_loadLocalMedia())));
      unawaited(_loadLocalMedia());
    }
  }

  @override
  void dispose() {
    for (final subscription in _localSubscriptions) {
      subscription.cancel();
    }
    _firstItemFocusNode.dispose();
    super.dispose();
  }

  Future<void> _loadLocalMedia() async {
    try {
      final results = await Future.wait<Object>([
        LocalMediaService.instance.loadLibrary(),
        LocalMediaMetadataService.instance.loadAll(),
        LocalMediaService.instance.progress.loadAll(),
      ]);
      if (!mounted) return;
      setState(() {
        _localLibrary = results[0] as LocalMediaLibrarySnapshot;
        _localMetadata = results[1] as Map<String, LocalMediaMetadata>;
        _localProgress = results[2] as Map<String, LocalMediaProgress>;
      });
    } catch (_) {
      // Direct downloads remain usable if an attached drive disappears.
    }
  }

  @override
  void didUpdateWidget(_DownloadsGridContent oldWidget) {
    super.didUpdateWidget(oldWidget);
    // When suppressAutoFocus changes from true to false, focus the first item
    if (oldWidget.suppressAutoFocus && !widget.suppressAutoFocus) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _firstItemFocusNode.canRequestFocus) {
          _firstItemFocusNode.requestFocus();
        }
      });
    }
  }

  /// Navigate focus to the sidebar
  void _navigateToSidebar() {
    MainScreenFocusScope.focusSidebarOf(context);
  }

  List<_DownloadGridEntry> _entries(DownloadProvider downloadProvider) {
    final serverItems = widget.type == DownloadType.tvShows
        ? downloadProvider.downloadedShows
        : downloadProvider.downloadedMovies;
    final entries = <_DownloadGridEntry>[for (final item in serverItems) _DownloadGridEntry.server(item)];

    if (widget.type == DownloadType.movies) {
      for (final video in recognizedLocalMediaVideos(
        _localLibrary,
        _localMetadata,
        category: LocalMediaCategory.movie,
      )) {
        final local = _LocalCategorizedVideo(
          video: video,
          metadata: _localMetadata[video.id]!,
          progress: _localProgress[video.id],
        );
        entries.add(_DownloadGridEntry.localMovie(local.item, local, local.posterPath));
      }
    } else {
      for (final show in groupRecognizedLocalTvShows(_localLibrary, _localMetadata).entries) {
        final episodes = [
          for (final video in show.value)
            _LocalCategorizedVideo(
              video: video,
              metadata: _localMetadata[video.id]!,
              progress: _localProgress[video.id],
            ),
        ];
        final first = episodes.first;
        final showTitle = show.key;
        final showId = 'local-show:${showTitle.toLowerCase()}';
        final rebuiltEpisodes = [
          for (final episode in episodes)
            _LocalCategorizedVideo(
              video: episode.video,
              metadata: episode.metadata,
              progress: episode.progress,
              showId: showId,
            ),
        ];
        final watchedCount = episodes.where((episode) => episode.progress?.watched == true).length;
        final showItem = MediaItem(
          id: showId,
          backend: MediaBackend.plex,
          kind: MediaKind.show,
          title: showTitle,
          year: first.metadata.year,
          thumbPath: first.metadata.posterFile ?? first.metadata.backdropFile,
          artPath: first.metadata.backdropFile,
          leafCount: episodes.length,
          viewedLeafCount: watchedCount,
          viewCount: watchedCount == episodes.length ? 1 : 0,
        );
        entries.add(
          _DownloadGridEntry.localShow(
            showItem,
            rebuiltEpisodes,
            first.metadata.posterFile ?? first.metadata.backdropFile,
          ),
        );
      }
    }

    entries.sort((a, b) => a.item.displayTitle.toLowerCase().compareTo(b.item.displayTitle.toLowerCase()));
    return entries;
  }

  Future<void> _playLocal(_LocalCategorizedVideo local) async {
    await navigateToLocalVideo(
      context,
      metadata: local.item,
      uri: local.video.uri,
      subtitleUri: local.video.subtitleUri,
      subtitleName: local.video.subtitleName,
    );
    LocalMediaService.instance.notifyCatalogChanged();
  }

  Future<void> _openLocalEntry(_DownloadGridEntry entry) async {
    final movie = entry.localMovie;
    if (movie != null) {
      await _playLocal(movie);
      return;
    }
    if (entry.localEpisodes.isEmpty) return;
    await Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => _LocalDownloadedShowScreen(title: entry.item.displayTitle, episodes: entry.localEpisodes),
      ),
    );
    await _loadLocalMedia();
  }

  @override
  Widget build(BuildContext context) {
    return Consumer<DownloadProvider>(
      builder: (context, downloadProvider, _) {
        final entries = _entries(downloadProvider);

        if (entries.isEmpty) {
          return _buildEmptyState();
        }

        // Extra top padding for focus decoration (scale + border extends beyond item bounds)
        const effectivePadding = EdgeInsets.only(left: 8, right: 8, top: 8);

        return SettingsBuilder(
          prefs: const [SettingsService.viewMode, SettingsService.libraryDensity, SettingsService.tvFullCardLayout],
          builder: (context) {
            final settings = SettingsService.instance;
            final viewMode = settings.read(SettingsService.viewMode);
            final density = settings.read(SettingsService.libraryDensity);
            final fullCardLayout = PlatformDetector.isTV() && settings.read(SettingsService.tvFullCardLayout);

            return CustomScrollView(
              // Allow focus decoration to render outside scroll bounds.
              clipBehavior: Clip.none,
              slivers: [
                MediaCardSliverLayout(
                  viewMode: viewMode,
                  itemCount: entries.length,
                  density: density,
                  padding: effectivePadding,
                  fullBleedImage: fullCardLayout,
                  itemBuilder: (context, position) {
                    final entry = entries[position.index];
                    return FocusableMediaCard(
                      item: entry.item,
                      focusNode: position.index == 0 ? _firstItemFocusNode : null,
                      disableScale: position.disableScale,
                      onBack: widget.onBack,
                      isOffline: true, // Downloaded content works without server
                      localPosterPath: entry.localPosterPath,
                      onTap: entry.isLocal ? () => _openLocalEntry(entry) : null,
                      onLongPress: entry.isLocal ? () {} : null,
                      fullBleedImage: fullCardLayout && position.isGrid,
                      onNavigateLeft: position.isFirstColumn ? _navigateToSidebar : null,
                    );
                  },
                ),
              ],
            );
          },
        );
      },
    );
  }

  Widget _buildEmptyState() {
    return EmptyStateWidget(
      message: t.downloads.noDownloads,
      subtitle: t.downloads.noDownloadsDescription,
      icon: Symbols.download_rounded,
      iconSize: 80,
    );
  }
}

class _LocalShowRow {
  final int? seasonNumber;
  final _LocalCategorizedVideo? episode;

  const _LocalShowRow.season(this.seasonNumber) : episode = null;
  const _LocalShowRow.episode(this.episode) : seasonNumber = null;
}

class _LocalDownloadedShowScreen extends StatefulWidget {
  final String title;
  final List<_LocalCategorizedVideo> episodes;

  const _LocalDownloadedShowScreen({required this.title, required this.episodes});

  @override
  State<_LocalDownloadedShowScreen> createState() => _LocalDownloadedShowScreenState();
}

class _LocalDownloadedShowScreenState extends State<_LocalDownloadedShowScreen> {
  Map<String, LocalMediaProgress> _progress = const {};

  @override
  void initState() {
    super.initState();
    _progress = {
      for (final episode in widget.episodes)
        if (episode.progress != null) episode.video.id: episode.progress!,
    };
  }

  List<_LocalShowRow> get _rows {
    final rows = <_LocalShowRow>[];
    int? previousSeason;
    for (final episode in widget.episodes) {
      final season = episode.metadata.seasonNumber;
      if (rows.isEmpty || season != previousSeason) {
        rows.add(_LocalShowRow.season(season));
        previousSeason = season;
      }
      rows.add(_LocalShowRow.episode(episode));
    }
    return rows;
  }

  Future<void> _play(_LocalCategorizedVideo episode) async {
    final current = _LocalCategorizedVideo(
      video: episode.video,
      metadata: episode.metadata,
      progress: _progress[episode.video.id],
      showId: episode.item.grandparentId,
    );
    await navigateToLocalVideo(
      context,
      metadata: current.item,
      uri: episode.video.uri,
      subtitleUri: episode.video.subtitleUri,
      subtitleName: episode.video.subtitleName,
    );
    final progress = await LocalMediaService.instance.progress.loadAll();
    LocalMediaService.instance.notifyCatalogChanged();
    if (mounted) setState(() => _progress = progress);
  }

  String _formatPosition(int milliseconds) {
    final duration = Duration(milliseconds: milliseconds);
    final hours = duration.inHours;
    final minutes = duration.inMinutes.remainder(60).toString().padLeft(2, '0');
    final seconds = duration.inSeconds.remainder(60).toString().padLeft(2, '0');
    return hours > 0 ? '$hours:$minutes:$seconds' : '${duration.inMinutes}:$seconds';
  }

  @override
  Widget build(BuildContext context) {
    final rows = _rows;
    return Scaffold(
      appBar: AppBar(title: Text(widget.title)),
      body: ListView.builder(
        padding: const EdgeInsets.only(bottom: 24),
        itemCount: rows.length,
        itemBuilder: (context, index) {
          final row = rows[index];
          final episode = row.episode;
          if (episode == null) {
            return Padding(
              padding: const EdgeInsets.fromLTRB(16, 20, 16, 8),
              child: Text(
                row.seasonNumber == null
                    ? t.libraries.groupings.episodes
                    : t.common.seasonNumber(number: row.seasonNumber!),
                style: Theme.of(context).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700),
              ),
            );
          }

          final progress = _progress[episode.video.id] ?? episode.progress;
          final resumePosition = progress?.resumePositionMs;
          final watched = progress?.watched == true;
          final status = resumePosition != null
              ? t.downloads.localVideoResume(position: _formatPosition(resumePosition))
              : watched
              ? t.downloads.localVideoWatched
              : t.downloads.localVideoUnwatched;
          final season = episode.metadata.seasonNumber;
          final number = episode.metadata.episodeNumber;
          final episodeCode = season != null && number != null
              ? 'S${season.toString().padLeft(2, '0')}E${number.toString().padLeft(2, '0')}'
              : null;

          return ListTile(
            contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
            leading: _LocalDownloadedArtwork(episode: episode),
            title: Text(
              [episodeCode, episode.metadata.title].whereType<String>().join(' • '),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
            subtitle: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (episode.metadata.overview case final overview? when overview.isNotEmpty)
                  Text(overview, maxLines: 2, overflow: TextOverflow.ellipsis),
                Text(status, style: Theme.of(context).textTheme.bodySmall),
                if (resumePosition != null && (progress?.fraction ?? 0) > 0)
                  Padding(
                    padding: const EdgeInsets.only(top: 4),
                    child: LinearProgressIndicator(value: progress!.fraction, minHeight: 3),
                  ),
              ],
            ),
            trailing: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (episode.video.subtitleUri != null) ...[
                  const AppIcon(Symbols.closed_caption_rounded, size: 20),
                  const SizedBox(width: 8),
                ],
                AppIcon(watched ? Symbols.check_circle_rounded : Symbols.play_circle_rounded),
              ],
            ),
            onTap: () => _play(episode),
          );
        },
      ),
    );
  }
}

class _LocalDownloadedArtwork extends StatelessWidget {
  final _LocalCategorizedVideo episode;

  const _LocalDownloadedArtwork({required this.episode});

  @override
  Widget build(BuildContext context) {
    final localPath = episode.metadata.backdropFile ?? episode.metadata.posterFile;
    Widget image(String path) => Image.file(
      File(path),
      width: 96,
      height: 54,
      fit: BoxFit.cover,
      cacheWidth: 384,
      errorBuilder: (_, _, _) => const Center(child: AppIcon(Symbols.video_file_rounded)),
    );

    return SizedBox(
      width: 96,
      height: 54,
      child: ClipRRect(
        borderRadius: BorderRadius.circular(tokens(context).radiusSm),
        child: localPath != null
            ? image(localPath)
            : FutureBuilder<String?>(
                future: LocalMediaService.instance.loadThumbnail(episode.video),
                builder: (context, snapshot) {
                  final path = snapshot.data;
                  return path == null
                      ? ColoredBox(
                          color: tokens(context).surface,
                          child: const Center(child: AppIcon(Symbols.video_file_rounded)),
                        )
                      : image(path);
                },
              ),
      ),
    );
  }
}

/// A row of the downloaded-music list: an album header ([album] non-null) or
/// a track at [trackIndex] within [albumTracks].
class _MusicListEntry {
  final MediaItem? album;
  final List<MediaItem> albumTracks;
  final int trackIndex;
  final bool isFirst;
  final bool isLast;

  const _MusicListEntry.header(MediaItem this.album)
    : albumTracks = const [],
      trackIndex = -1,
      isFirst = false,
      isLast = false;

  const _MusicListEntry.track(this.albumTracks, this.trackIndex, {required this.isFirst, required this.isLast})
    : album = null;
}

/// Music tab: downloaded tracks grouped under their album (square cover +
/// artist header, [TrackRow] entries). Tapping a track plays the album's
/// downloaded tracks in disc/track order — fully offline through the shared
/// music playback path.
class _DownloadedMusicContent extends StatefulWidget {
  final bool suppressAutoFocus;
  final VoidCallback? onBack;

  const _DownloadedMusicContent({required this.suppressAutoFocus, this.onBack});

  @override
  State<_DownloadedMusicContent> createState() => _DownloadedMusicContentState();
}

class _DownloadedMusicContentState extends State<_DownloadedMusicContent> {
  final FocusNode _firstItemFocusNode = FocusNode(debugLabel: 'DownloadsMusic_firstItem');

  @override
  void dispose() {
    _firstItemFocusNode.dispose();
    super.dispose();
  }

  @override
  void didUpdateWidget(_DownloadedMusicContent oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.suppressAutoFocus && !widget.suppressAutoFocus) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _firstItemFocusNode.canRequestFocus) {
          _firstItemFocusNode.requestFocus();
        }
      });
    }
  }

  Future<void> _playAlbumFrom(List<MediaItem> albumTracks, MediaItem track) async {
    final album = track.parentId;
    await playTracks(
      context,
      tracks: albumTracks,
      startTrack: track,
      playContext: MusicPlayContext(id: album, title: track.albumTitle ?? '', kind: MusicPlayContextKind.album),
    );
  }

  Widget _buildAlbumHeader(BuildContext context, DownloadProvider provider, MediaItem album) {
    final tk = tokens(context);
    final textTheme = Theme.of(context).textTheme;
    final artist = album.albumArtistTitle;
    final serverId = album.serverId;
    final localArt = serverId == null ? null : provider.getArtworkLocalPath(ServerId(serverId), album.thumbPath);
    final ImageProvider? localCoverImage;
    if (localArt == null) {
      localCoverImage = null;
    } else {
      final dpr = MediaImageHelper.effectiveDevicePixelRatio(context);
      final (memWidth, memHeight) = MediaImageHelper.getMemCacheDimensions(
        displayWidth: (48 * dpr).round(),
        displayHeight: (48 * dpr).round(),
        imageType: ImageType.square,
      );
      localCoverImage = MediaImageHelper.boundedDecode(
        FileImage(File(localArt)),
        memWidth: memWidth,
        memHeight: memHeight,
      );
    }
    Widget fallbackCover() => Container(
      width: 48,
      height: 48,
      color: tk.surface,
      child: AppIcon(Symbols.album_rounded, fill: 1, size: 24, color: tk.textMuted),
    );

    return Padding(
      padding: const EdgeInsets.fromLTRB(4, 16, 4, 8),
      child: Row(
        children: [
          ClipRRect(
            borderRadius: BorderRadius.circular(tk.radiusSm),
            child: localCoverImage != null
                ? Image(
                    image: localCoverImage,
                    width: 48,
                    height: 48,
                    fit: BoxFit.cover,
                    errorBuilder: (_, _, _) => fallbackCover(),
                  )
                : fallbackCover(),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: .start,
              children: [
                Text(album.displayTitle, style: textTheme.titleSmall, maxLines: 1, overflow: .ellipsis),
                if (artist != null && artist.isNotEmpty)
                  Text(
                    artist,
                    style: textTheme.bodySmall?.copyWith(color: tk.textMuted),
                    maxLines: 1,
                    overflow: .ellipsis,
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  List<_MusicListEntry> _rowModels(DownloadProvider provider) {
    final rows = <_MusicListEntry>[];
    for (final album in provider.downloadedAlbums) {
      final tracks = provider.getDownloadedTracksForAlbum(album.id);
      if (tracks.isEmpty) continue;
      rows.add(_MusicListEntry.header(album));
      for (var i = 0; i < tracks.length; i++) {
        rows.add(_MusicListEntry.track(tracks, i, isFirst: i == 0, isLast: i == tracks.length - 1));
      }
    }
    return rows;
  }

  @override
  Widget build(BuildContext context) {
    return Consumer<DownloadProvider>(
      builder: (context, downloadProvider, _) {
        final rows = _rowModels(downloadProvider);

        if (rows.isEmpty) {
          return EmptyStateWidget(
            message: t.downloads.noDownloads,
            subtitle: t.downloads.noDownloadsDescription,
            icon: Symbols.music_note_rounded,
            iconSize: 80,
          );
        }

        // Keep the last rows reachable above the floating mini-player.
        final bottomInset = context.watch<MiniPlayerInsetController?>()?.overlayHeight ?? 0;

        return ListView.builder(
          padding: EdgeInsets.fromLTRB(16, 0, 16, 16 + bottomInset),
          itemCount: rows.length,
          itemBuilder: (context, index) {
            final row = rows[index];
            final album = row.album;
            if (album != null) {
              return _buildAlbumHeader(context, downloadProvider, album);
            }
            final item = row.albumTracks[row.trackIndex];
            // Row 0 is always the first album's header, so the first track
            // row sits at index 1.
            final isFirstTrackRow = index == 1;
            return Padding(
              padding: EdgeInsets.only(top: row.isFirst ? 0 : tokens(context).groupGap),
              child: TrackRow(
                key: ValueKey(item.globalKey),
                item: item,
                isFirst: row.isFirst,
                isLast: row.isLast,
                showArtist: true,
                focusNode: isFirstTrackRow ? _firstItemFocusNode : null,
                onBack: widget.onBack,
                onTap: () => _playAlbumFrom(row.albumTracks, item),
              ),
            );
          },
        );
      },
    );
  }
}
