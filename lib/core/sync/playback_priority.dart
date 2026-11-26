import '../models/manifest.dart';
import 'deterministic_sync.dart';

class PlaybackDecision {
  final int priority;
  final String source; // emergency, trigger, timed_slot, playlist, fallback
  final ZoneOverrideSpec? override;
  final PlaylistItemSpec? playlistItem;
  final int seekOffsetMs;

  const PlaybackDecision({
    required this.priority,
    required this.source,
    this.override,
    this.playlistItem,
    this.seekOffsetMs = 0,
  });
}

/// Evaluates Priority 1..5 deterministically — exact Dart mirror of Go pkg/protocol/playback_priority.go.
class PlaybackPriorityEngine {
  static const int priorityEmergency = 1;
  static const int priorityTrigger = 2;
  static const int priorityTimedSlot = 3;
  static const int priorityBase = 4;
  static const int priorityFallback = 5;

  static PlaybackDecision resolveZonePlayback({
    required DateTime nowUtc,
    required String zoneId,
    required List<ZoneOverrideSpec> overrides,
    PlaylistSpec? basePlaylist,
  }) {
    final utc = nowUtc.toUtc();
    final matching = <ZoneOverrideSpec>[];
    for (final ov in overrides) {
      if (!ov.enabled) continue;
      if (ov.zoneId != zoneId && ov.zoneId != '*') continue;
      if (_isOverrideActive(utc, ov)) {
        matching.add(ov);
      }
    }

    if (matching.isNotEmpty) {
      matching.sort((a, b) => a.priority.compareTo(b.priority));
      final top = matching.first;
      var src = 'timed_slot';
      if (top.priority == priorityEmergency) src = 'emergency';
      if (top.priority == priorityTrigger) src = 'trigger';
      return PlaybackDecision(priority: top.priority, source: src, override: top);
    }

    if (basePlaylist != null && basePlaylist.items.isNotEmpty) {
      if (basePlaylist.syncEnabled) {
        final syncItems = basePlaylist.items
            .map((it) => SyncItem(id: it.id, durationMs: it.durationMs > 0 ? it.durationMs : 10000))
            .toList();
        final st = DeterministicSyncEngine.computePlaybackState(
          nowUtcMs: utc.millisecondsSinceEpoch,
          epochAnchorMs: basePlaylist.epochAnchorMs,
          items: syncItems,
        );
        return PlaybackDecision(
          priority: priorityBase,
          source: 'playlist',
          playlistItem: basePlaylist.items[st.itemIndex],
          seekOffsetMs: st.seekOffsetMs,
        );
      }
      return PlaybackDecision(
        priority: priorityBase,
        source: 'playlist',
        playlistItem: basePlaylist.items.first,
      );
    }

    return const PlaybackDecision(priority: priorityFallback, source: 'fallback');
  }

  static bool _isOverrideActive(DateTime utc, ZoneOverrideSpec ov) {
    if (ov.startTimeUtc.isNotEmpty) {
      final start = DateTime.tryParse(ov.startTimeUtc)?.toUtc();
      if (start == null || utc.isBefore(start)) return false;
    }
    if (ov.endTimeUtc.isNotEmpty) {
      final end = DateTime.tryParse(ov.endTimeUtc)?.toUtc();
      if (end == null || !utc.isBefore(end)) return false;
    }
    if (ov.recurrenceRule.trim().toLowerCase() == 'weekdays') {
      if (utc.weekday == DateTime.saturday || utc.weekday == DateTime.sunday) {
        return false;
      }
    }
    if (ov.dailyStartHhmm.isNotEmpty && ov.dailyEndHhmm.isNotEmpty) {
      final hh = utc.hour.toString().padLeft(2, '0');
      final mm = utc.minute.toString().padLeft(2, '0');
      final hhmm = '$hh:$mm';
      if (ov.dailyStartHhmm.compareTo(ov.dailyEndHhmm) <= 0) {
        if (hhmm.compareTo(ov.dailyStartHhmm) < 0 ||
            hhmm.compareTo(ov.dailyEndHhmm) >= 0) {
          return false;
        }
      } else {
        if (hhmm.compareTo(ov.dailyStartHhmm) < 0 &&
            hhmm.compareTo(ov.dailyEndHhmm) >= 0) {
          return false;
        }
      }
    }
    return true;
  }
}
