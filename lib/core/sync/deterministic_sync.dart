class SyncItem {
  final String id;
  final int durationMs;

  const SyncItem({required this.id, required this.durationMs});
}

class SyncPlaybackState {
  final int cycleDurationMs;
  final int cyclePositionMs;
  final int itemIndex;
  final int seekOffsetMs;
  final int remainingMs;
  final int nextItemIndex;
  final bool shouldPrebuffer;

  const SyncPlaybackState({
    required this.cycleDurationMs,
    required this.cyclePositionMs,
    required this.itemIndex,
    required this.seekOffsetMs,
    required this.remainingMs,
    required this.nextItemIndex,
    required this.shouldPrebuffer,
  });
}

/// Deterministic NTP/Epoch playback state engine — exact Dart mirror of Go pkg/protocol/sync.go.
class DeterministicSyncEngine {
  static SyncPlaybackState computePlaybackState({
    required int nowUtcMs,
    required int epochAnchorMs,
    required List<SyncItem> items,
    int prebufferWindowMs = 2000,
  }) {
    if (items.isEmpty) {
      throw ArgumentError('sync playlist has no items');
    }
    var totalDuration = 0;
    for (final item in items) {
      if (item.durationMs <= 0) {
        throw ArgumentError('all sync items must have positive durationMs');
      }
      totalDuration += item.durationMs;
    }

    final delta = nowUtcMs - epochAnchorMs;
    final cyclePos = ((delta % totalDuration) + totalDuration) % totalDuration;

    var elapsed = 0;
    for (var idx = 0; idx < items.length; idx++) {
      final item = items[idx];
      final itemEnd = elapsed + item.durationMs;
      if (cyclePos < itemEnd) {
        final seekOffset = cyclePos - elapsed;
        final remaining = itemEnd - cyclePos;
        final nextIdx = (idx + 1) % items.length;
        return SyncPlaybackState(
          cycleDurationMs: totalDuration,
          cyclePositionMs: cyclePos,
          itemIndex: idx,
          seekOffsetMs: seekOffset,
          remainingMs: remaining,
          nextItemIndex: nextIdx,
          shouldPrebuffer: prebufferWindowMs > 0 && remaining <= prebufferWindowMs,
        );
      }
      elapsed = itemEnd;
    }

    throw StateError('unreachable cycle state');
  }

  /// Micro-correction factor clamped to [0.995, 1.005] when drift exceeds ±40ms.
  static double computePlaybackRate({
    required int actualOffsetMs,
    required int expectedOffsetMs,
  }) {
    final drift = expectedOffsetMs - actualOffsetMs;
    if (drift >= -40 && drift <= 40) {
      return 1.0;
    }
    var adj = drift / 10000.0;
    if (adj > 0.005) adj = 0.005;
    if (adj < -0.005) adj = -0.005;
    return 1.0 + adj;
  }
}
