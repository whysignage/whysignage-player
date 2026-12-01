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

/// Evaluates Priority 1..5 deterministically — exact Dart mirror of Go pkg/protocol/playback_priority.go,
/// plus PowerSchedule and BandwidthPolicy evaluation supporting both UTC ("utc") and display local ("local") modes.
class PlaybackPriorityEngine {
  static const int priorityEmergency = 1;
  static const int priorityTrigger = 2;
  static const int priorityTimedSlot = 3;
  static const int priorityBase = 4;
  static const int priorityFallback = 5;

  static DateTime _evalClock(
    DateTime nowUtc,
    String timeMode, {
    Duration? localUtcOffset,
    bool emptyDefaultsToLocal = false,
  }) {
    final m = timeMode.trim().toLowerCase();
    final isLocal = m == 'local' || (m.isEmpty && emptyDefaultsToLocal);
    if (!isLocal) {
      return nowUtc.toUtc();
    }
    if (localUtcOffset != null) {
      return nowUtc.toUtc().add(localUtcOffset);
    }
    return nowUtc.toLocal();
  }

  static DateTime? parseAssetTimestampUtc(String? raw) {
    final trimmed = raw?.trim() ?? '';
    if (trimmed.isEmpty) return null;
    final parsed = DateTime.tryParse(trimmed);
    if (parsed == null) return null;
    return parsed.toUtc();
  }

  static bool isAssetValidAt(DateTime nowUtc, AssetSpec asset) {
    final utc = nowUtc.toUtc();
    final validFrom = parseAssetTimestampUtc(asset.validFrom);
    if (validFrom != null && utc.isBefore(validFrom)) {
      return false;
    }
    final expiresAt = parseAssetTimestampUtc(asset.expiresAt);
    if (expiresAt != null && !utc.isBefore(expiresAt)) {
      return false;
    }
    return true;
  }

  static PlaybackDecision resolveZonePlayback({
    required DateTime nowUtc,
    required String zoneId,
    required List<ZoneOverrideSpec> overrides,
    PlaylistSpec? basePlaylist,
    Duration? localUtcOffset,
    Map<String, AssetSpec>? assetsById,
  }) {
    final utc = nowUtc.toUtc();
    final matching = <ZoneOverrideSpec>[];
    for (final ov in overrides) {
      if (!ov.enabled) continue;
      if (ov.zoneId != zoneId && ov.zoneId != '*') continue;
      if (assetsById != null && ov.mediaId != null && ov.mediaId!.isNotEmpty) {
        final asset = assetsById[ov.mediaId!];
        if (asset != null && !isAssetValidAt(utc, asset)) {
          continue;
        }
      }
      if (_isOverrideActive(utc, ov, localUtcOffset: localUtcOffset)) {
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
          .where(
            (it) => isPlaylistItemActive(
              utc,
              it,
              localUtcOffset: localUtcOffset,
              assetsById: assetsById,
            ),
          )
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
            final elapsed =
                utc.millisecondsSinceEpoch - basePlaylist.epochAnchorMs;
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
              .map((it) => SyncItem(
                  id: it.id, durationMs: it.durationMs > 0 ? it.durationMs : 10000))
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
    Duration? localUtcOffset,
  }) {
    final utc = nowUtc.toUtc();
    final matching = <TemplateScheduleSpec>[];
    for (final ts in manifest.templateSchedules) {
      if (!ts.enabled) continue;
      final eval = _evalClock(
        utc,
        ts.timeMode,
        localUtcOffset: localUtcOffset,
      );
      if (_isWindowActive(
        eval,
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

  static bool isPlaylistItemActive(
    DateTime utc,
    PlaylistItemSpec item, {
    Duration? localUtcOffset,
    Map<String, AssetSpec>? assetsById,
  }) {
    if (assetsById != null && item.mediaId != null && item.mediaId!.isNotEmpty) {
      final asset = assetsById[item.mediaId!];
      if (asset != null && !isAssetValidAt(utc, asset)) {
        return false;
      }
    }
    final rule = item.scheduleRule;
    if (rule == null) return true;
    final eval = _evalClock(
      utc,
      rule.timeMode,
      localUtcOffset: localUtcOffset,
    );
    return _isWindowActive(
      eval,
      startDate: rule.startDate,
      endDate: rule.endDate,
      daysOfWeek: rule.daysOfWeek,
      startHhmm: rule.startHhmm,
      endHhmm: rule.endHhmm,
    );
  }

  static bool isPowerScheduleOn({
    required DateTime nowUtc,
    required PowerScheduleSpec schedule,
    Duration? localUtcOffset,
  }) {
    if (!schedule.enabled) return true;
    final eval = _evalClock(
      nowUtc,
      schedule.timeMode,
      localUtcOffset: localUtcOffset,
      emptyDefaultsToLocal: true,
    );
    if (schedule.daysOfWeek.isNotEmpty) {
      final goWeekday = eval.weekday == DateTime.sunday ? 0 : eval.weekday;
      if (!schedule.daysOfWeek.contains(goWeekday)) {
        return false;
      }
    }
    final wakeMin = _parseHhmmMinutes(schedule.wakeHhmm);
    final sleepMin = _parseHhmmMinutes(schedule.sleepHhmm);
    if (wakeMin == null || sleepMin == null || wakeMin == sleepMin) {
      return true;
    }
    final cur = eval.hour * 60 + eval.minute;
    if (wakeMin < sleepMin) {
      return cur >= wakeMin && cur < sleepMin;
    }
    return cur >= wakeMin || cur < sleepMin;
  }

  static bool canDownloadNow({
    required DateTime nowUtc,
    BandwidthPolicySpec? policy,
    bool isEmergency = false,
    Duration? localUtcOffset,
  }) {
    if (policy == null) return true;
    if (isEmergency && policy.bypassForEmergency) return true;
    if (!policy.pauseOutsideWindow) return true;
    final startMin = _parseHhmmMinutes(policy.windowStartHhmm);
    final endMin = _parseHhmmMinutes(policy.windowEndHhmm);
    if (startMin == null || endMin == null || startMin == endMin) {
      return true;
    }
    final eval = _evalClock(
      nowUtc,
      policy.timeMode,
      localUtcOffset: localUtcOffset,
      emptyDefaultsToLocal: true,
    );
    final cur = eval.hour * 60 + eval.minute;
    if (startMin < endMin) {
      return cur >= startMin && cur < endMin;
    }
    return cur >= startMin || cur < endMin;
  }

  static int effectiveDownloadBytesPerSec({
    BandwidthPolicySpec? policy,
    DeviceConfigSpec? deviceConfig,
    bool isEmergency = false,
  }) {
    if (isEmergency && (policy?.bypassForEmergency ?? true)) {
      return 0;
    }
    final polCap = (policy?.maxBytesPerSec ?? 0) > 0 ? policy!.maxBytesPerSec : 0;
    final devCap = (deviceConfig?.bandwidthKbps ?? 0) > 0
        ? (deviceConfig!.bandwidthKbps * 1000 ~/ 8)
        : 0;
    if (polCap > 0 && devCap > 0) {
      return polCap < devCap ? polCap : devCap;
    }
    return polCap > 0 ? polCap : devCap;
  }

  static int? _parseHhmmMinutes(String raw) {
    final parts = raw.trim().split(':');
    if (parts.length != 2) return null;
    final h = int.tryParse(parts[0]);
    final m = int.tryParse(parts[1]);
    if (h == null || m == null || h < 0 || h > 23 || m < 0 || m > 59) {
      return null;
    }
    return h * 60 + m;
  }

  static bool _isWindowActive(
    DateTime eval, {
    String startDate = '',
    String endDate = '',
    List<int> daysOfWeek = const [],
    String startHhmm = '',
    String endHhmm = '',
  }) {
    final ymd =
        '${eval.year.toString().padLeft(4, '0')}-${eval.month.toString().padLeft(2, '0')}-${eval.day.toString().padLeft(2, '0')}';
    if (startDate.isNotEmpty && ymd.compareTo(startDate) < 0) {
      return false;
    }
    if (endDate.isNotEmpty && ymd.compareTo(endDate) > 0) {
      return false;
    }
    if (daysOfWeek.isNotEmpty) {
      // Go time.Weekday uses 0=Sunday..6=Saturday; Dart uses 1=Monday..7=Sunday
      final goWeekday = eval.weekday == DateTime.sunday ? 0 : eval.weekday;
      if (!daysOfWeek.contains(goWeekday)) {
        return false;
      }
    }
    if (startHhmm.isNotEmpty && endHhmm.isNotEmpty) {
      final hhmm =
          '${eval.hour.toString().padLeft(2, '0')}:${eval.minute.toString().padLeft(2, '0')}';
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

  /// Evaluates ZoneOverride recurrence rules with 1:1 Go parity:
  /// "", "daily", "always", "weekdays", "weekends", RFC5545 "RRULE:..." (BYDAY),
  /// or comma-separated day tokens ("mon,wed,fri", "mo,we,fr", "0,6").
  static bool matchesRecurrenceRule(String rule, int dartWeekday) {
    final goWd = dartWeekday == DateTime.sunday ? 0 : dartWeekday; // 0=Sun..6=Sat
    final r = rule.trim().toLowerCase();
    if (r.isEmpty || r == 'daily' || r == 'always') {
      return true;
    }
    if (r == 'weekdays') {
      return goWd != 0 && goWd != 6;
    }
    if (r == 'weekends') {
      return goWd == 0 || goWd == 6;
    }

    var daySpec = r;
    if (r.startsWith('rrule:')) {
      final parts = r.substring('rrule:'.length).split(';');
      String? byDay;
      for (final part in parts) {
        if (part.startsWith('byday=')) {
          byDay = part.substring('byday='.length);
          break;
        }
      }
      if (byDay == null) {
        return true;
      }
      daySpec = byDay;
    }

    final allowed = <int>{};
    for (final raw in daySpec.split(',')) {
      final tok = raw.trim();
      if (tok.isEmpty) continue;
      switch (tok) {
        case 'sun':
        case 'su':
        case '0':
        case '7':
          allowed.add(0);
        case 'mon':
        case 'mo':
        case '1':
          allowed.add(1);
        case 'tue':
        case 'tu':
        case '2':
          allowed.add(2);
        case 'wed':
        case 'we':
        case '3':
          allowed.add(3);
        case 'thu':
        case 'th':
        case '4':
          allowed.add(4);
        case 'fri':
        case 'fr':
        case '5':
          allowed.add(5);
        case 'sat':
        case 'sa':
        case '6':
          allowed.add(6);
      }
    }
    if (allowed.isEmpty) {
      return true;
    }
    return allowed.contains(goWd);
  }

  static bool _isOverrideActive(
    DateTime utc,
    ZoneOverrideSpec ov, {
    Duration? localUtcOffset,
  }) {
    if (ov.startTimeUtc.isNotEmpty) {
      final start = DateTime.tryParse(ov.startTimeUtc)?.toUtc();
      if (start == null || utc.isBefore(start)) return false;
    }
    if (ov.endTimeUtc.isNotEmpty) {
      final end = DateTime.tryParse(ov.endTimeUtc)?.toUtc();
      if (end == null || !utc.isBefore(end)) return false;
    }
    final eval = _evalClock(
      utc,
      ov.timeMode,
      localUtcOffset: localUtcOffset,
    );
    if (!matchesRecurrenceRule(ov.recurrenceRule, eval.weekday)) {
      return false;
    }
    if (ov.dailyStartHhmm.isNotEmpty && ov.dailyEndHhmm.isNotEmpty) {
      final hh = eval.hour.toString().padLeft(2, '0');
      final mm = eval.minute.toString().padLeft(2, '0');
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
