import 'package:flutter/material.dart';
import 'package:material_symbols_icons/symbols.dart';

import '../../i18n/strings.g.dart';
import '../../media/media_backend.dart';
import '../../media/media_item.dart';
import '../../media/media_kind.dart';
import '../../services/local_media_service.dart';
import '../../theme/mono_tokens.dart';
import '../../utils/video_player_navigation.dart';
import '../../widgets/app_icon.dart';

class LocalMediaLibrary extends StatefulWidget {
  const LocalMediaLibrary({super.key});

  @override
  State<LocalMediaLibrary> createState() => LocalMediaLibraryState();
}

class LocalMediaLibraryState extends State<LocalMediaLibrary> {
  LocalMediaLibrarySnapshot? _library;
  Map<String, LocalMediaProgress> _progress = const {};
  bool _isLoading = true;
  String? _error;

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
      ]);
      if (!mounted) return;
      setState(() {
        _library = results[0] as LocalMediaLibrarySnapshot;
        _progress = results[1] as Map<String, LocalMediaProgress>;
        _isLoading = false;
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
    final metadata = MediaItem(
      id: video.id,
      backend: MediaBackend.plex,
      kind: MediaKind.movie,
      title: video.displayTitle,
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
    if (mounted) setState(() => _progress = updatedProgress);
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

    final videos = library.videos;
    final folderNames = {for (final folder in library.folders) folder.id: folder.name};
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
                      onDeleted: () => _removeFolder(folder),
                    ),
                  ActionChip(
                    avatar: const AppIcon(Symbols.create_new_folder_rounded, size: 18),
                    label: Text(t.downloads.addLocalFolder),
                    onPressed: addFolder,
                  ),
                ],
              ),
            ),
          ),
          if (_isLoading) const SliverToBoxAdapter(child: LinearProgressIndicator()),
          if (_error != null)
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                child: Text(_error!, style: TextStyle(color: Theme.of(context).colorScheme.error)),
              ),
            ),
          if (videos.isEmpty)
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
              itemCount: videos.length,
              itemBuilder: (context, index) {
                final video = videos[index];
                return _LocalVideoTile(
                  video: video,
                  folderName: folderNames[video.folderId],
                  progress: _progress[video.id],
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

class _LocalVideoTile extends StatelessWidget {
  final LocalMediaVideo video;
  final String? folderName;
  final LocalMediaProgress? progress;
  final VoidCallback onTap;

  const _LocalVideoTile({required this.video, required this.folderName, required this.progress, required this.onTap});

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
    final location = [folderName, video.parentPath].whereType<String>().where((value) => value.isNotEmpty).join(' / ');
    final status = resumePosition != null
        ? t.downloads.localVideoResume(position: _formatPosition(resumePosition))
        : watched
        ? t.downloads.localVideoWatched
        : t.downloads.localVideoUnwatched;

    return ListTile(
      contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
      leading: Container(
        width: 48,
        height: 48,
        decoration: BoxDecoration(color: tk.surface, borderRadius: BorderRadius.circular(tk.radiusSm)),
        child: AppIcon(
          watched ? Symbols.check_circle_rounded : Symbols.play_circle_rounded,
          fill: watched ? 1 : 0,
          color: watched ? Theme.of(context).colorScheme.primary : tk.textMuted,
        ),
      ),
      title: Text(video.displayTitle, maxLines: 1, overflow: TextOverflow.ellipsis),
      subtitle: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (location.isNotEmpty) Text(location, maxLines: 1, overflow: TextOverflow.ellipsis),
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
          const AppIcon(Symbols.chevron_right_rounded),
        ],
      ),
      onTap: onTap,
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
