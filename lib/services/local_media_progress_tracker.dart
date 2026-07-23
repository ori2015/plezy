import 'dart:async';

import '../mpv/mpv.dart';
import 'local_media_service.dart';

/// Periodically persists resume/watched state for a standalone local video.
class LocalMediaProgressTracker {
  final String mediaId;
  final Player player;
  final LocalMediaProgressStore store;
  final Duration updateInterval;

  Timer? _timer;
  Future<void>? _stoppedProgressFuture;

  LocalMediaProgressTracker({
    required this.mediaId,
    required this.player,
    required this.store,
    this.updateInterval = const Duration(seconds: 10),
  });

  void startTracking() {
    _timer ??= Timer.periodic(updateInterval, (_) => unawaited(_record()));
  }

  Future<void> sendStoppedProgressOnce({Duration? positionOverride}) {
    final existing = _stoppedProgressFuture;
    if (existing != null) return existing;
    final future = _record(positionOverride: positionOverride);
    _stoppedProgressFuture = future;
    return future;
  }

  Future<void> _record({Duration? positionOverride}) async {
    final durationMs = player.state.duration.inMilliseconds;
    if (durationMs <= 0) return;
    await store.record(
      mediaId,
      positionMs: (positionOverride ?? player.state.position).inMilliseconds,
      durationMs: durationMs,
    );
  }

  void dispose() {
    _timer?.cancel();
    _timer = null;
  }
}
