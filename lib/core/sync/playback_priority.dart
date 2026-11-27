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
      final activeItems = basePlaylist.items
          .where((it) => isPlaylistItemActive(utc, it))
          .toList()
        ..sort((a, b) => a.order.compareTo(b.order));
      if (activeItems.isNotEmpty) {
        if (basePlaylist.syncEnabled) {
          final firstInfIdx = activeItems.indexWhere((it) => it.infinite);
          if (firstInfIdx >= 0) {
            var prefixMs = 0;
            for (var i = 0; i < firstInfIdx; i++) {
              prefixMs += activeItems[i].durationMs > 0
                  ? activeItems[i].durationMs
                  : 10000;
            }
            final elapsed = utc.millisecondsSinceEpoch - basePlaylist.epochAnchorMs;
            if (firstInfIdx == 0 || elapsed < 0 || elapsed >= prefixMs) {
              return PlaybackDecision(
                priority: priorityBase,
                source: 'playlist',
                playlistItem: activeItems[firstInfIdx],
                seekOffsetMs: 0,
              );
            }
            var cursor = 0;
            for (var i = 0; i < firstInfIdx; i++) {
              final dur = activeItems[i].durationMs > 0
                  ? activeItems[i].durationMs
                  : 10000;
              if (elapsed < cursor + dur) {
                return PlaybackDecision(
                  priority: priorityBase,
                  source: 'playlist',
                  playlistItem: activeItems[i],
                  seekOffsetMs: elapsed - cursor,
                );
              }
              cursor += dur;
            }
          }
          final syncItems = activeItems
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
            playlistItem: activeItems[st.itemIndex],
            seekOffsetMs: st.seekOffsetMs,
          );
        }
        return PlaybackDecision(
          priority: priorityBase,
          source: 'playlist',
          playlistItem: activeItems.first,
        );
      }
    }

    return const PlaybackDecision(priority: priorityFallback, source: 'fallback');
  }

  static TemplateSpec resolveActiveTemplate({
    required DateTime nowUtc,
    required Manifest manifest,
  }) {
    final utc = nowUtc.toUtc();
    final matching = <TemplateScheduleSpec>[];
    for (final ts in manifest.templateSchedules) {
      if (!ts.enabled) continue;
      if (_isWindowActive(
        utc,
        startDate: ts.startDate,
        endDate: ts.endDate,
        daysOfWeek: ts.daysOfWeek,
        startHhmm: ts.startHhmm,
        endHhmm: ts.endHhmm,
      )) {
        matching.add(ts);
      }
    }
    if (matching.isNotEmpty) {
      matching.sort((a, b) => a.priority.compareTo(b.priority));
      final targetId = matching.first.templateId;
      for (final t in [manifest.template, ...manifest.extraTemplates]) {
        if (t.id == targetId) return t;
      }
    }
    return manifest.template;
  }

  static bool isPlaylistItemActive(DateTime utc, PlaylistItemSpec item) {
    final rule = item.scheduleRule;
    if (rule == null) return true;
    return _isWindowActive(
      utc,
      startDate: rule.startDate,
      endDate: rule.endDate,
      daysOfWeek: rule.daysOfWeek,
      startHhmm: rule.startHhmm,
      endHhmm: rule.endHhmm,
    );
  }

  static bool _isWindowActive(
    DateTime utc, {
    String startDate = '',
    String endDate = '',
    List<int> daysOfWeek = const [],
    String startHhmm = '',
    String endHhmm = '',
  }) {
    final ymd =
        '${utc.year.toString().padLeft(4, '0')}-${utc.month.toString().padLeft(2, '0')}-${utc.day.toString().padLeft(2, '0')}';
    if (startDate.isNotEmpty && ymd.compareTo(startDate) < 0) {
      return false;
    }
    if (endDate.isNotEmpty && ymd.compareTo(endDate) > 0) {
      return false;
    }
    if (daysOfWeek.isNotEmpty) {
      // Go time.Weekday uses 0=Sunday..6=Saturday; Dart uses 1=Monday..7=Sunday
      final goWeekday = utc.weekday == DateTime.sunday ? 0 : utc.weekday;
      if (!daysOfWeek.contains(goWeekday)) {
        return false;
      }
    }
    if (startHhmm.isNotEmpty && endHhmm.isNotEmpty) {
      final hhmm =
          '${utc.hour.toString().padLeft(2, '0')}:${utc.minute.toString().padLeft(2, '0')}';
      if (startHhmm.compareTo(endHhmm) <= 0) {
        if (hhmm.compareTo(startHhmm) < 0 || hhmm.compareTo(endHhmm) >= 0) {
          return false;
        }
      } else {
        if (hhmm.compareTo(startHhmm) < 0 && hhmm.compareTo(endHhmm) >= 0) {
          return false;
        }
      }
    }
    return true;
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
