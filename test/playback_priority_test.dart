import 'package:flutter_test/flutter_test.dart';
import 'package:whysignage_player/core/models/manifest.dart';
import 'package:whysignage_player/core/sync/playback_priority.dart';

void main() {
  group('PlaybackPriorityEngine parity with Go pkg/protocol/playback_priority.go', () {
    final basePl = PlaylistSpec(
      id: 'pl-1',
      name: 'Base Loop',
      syncEnabled: true,
      epochAnchorMs: DateTime.utc(2026, 11, 26).millisecondsSinceEpoch,
      items: const [
        PlaylistItemSpec(
          id: 'base-1',
          mediaId: 'm-base',
          type: 'video',
          durationMs: 10000,
          order: 0,
        ),
      ],
    );

    const timed = ZoneOverrideSpec(
      id: 'ov-lunch',
      zoneId: 'z1',
      mediaId: 'm-lunch',
      type: 'image',
      startTimeUtc: '2026-11-26T00:00:00Z',
      endTimeUtc: '2026-11-27T00:00:00Z',
      recurrenceRule: 'daily',
      dailyStartHhmm: '12:00',
      dailyEndHhmm: '12:05',
      priority: PlaybackPriorityEngine.priorityTimedSlot,
      enabled: true,
    );

    const emergency = ZoneOverrideSpec(
      id: 'ov-fire',
      zoneId: '*',
      mediaId: 'm-evac',
      type: 'image',
      priority: PlaybackPriorityEngine.priorityEmergency,
      enabled: true,
    );

    test('preempts base playlist during timed slot and restores after end', () {
      final before = DateTime.utc(2026, 11, 26, 11, 59, 30);
      final d1 = PlaybackPriorityEngine.resolveZonePlayback(
        nowUtc: before,
        zoneId: 'z1',
        overrides: const [timed],
        basePlaylist: basePl,
      );
      expect(d1.priority, PlaybackPriorityEngine.priorityBase);
      expect(d1.source, 'playlist');
      expect(d1.playlistItem?.id, 'base-1');

      final during = DateTime.utc(2026, 11, 26, 12, 2, 0);
      final d2 = PlaybackPriorityEngine.resolveZonePlayback(
        nowUtc: during,
        zoneId: 'z1',
        overrides: const [timed],
        basePlaylist: basePl,
      );
      expect(d2.priority, PlaybackPriorityEngine.priorityTimedSlot);
      expect(d2.source, 'timed_slot');
      expect(d2.override?.id, 'ov-lunch');

      final after = DateTime.utc(2026, 11, 26, 12, 5, 0);
      final d3 = PlaybackPriorityEngine.resolveZonePlayback(
        nowUtc: after,
        zoneId: 'z1',
        overrides: const [timed],
        basePlaylist: basePl,
      );
      expect(d3.priority, PlaybackPriorityEngine.priorityBase);
      expect(d3.source, 'playlist');

      final d4 = PlaybackPriorityEngine.resolveZonePlayback(
        nowUtc: during,
        zoneId: 'z1',
        overrides: const [timed, emergency],
        basePlaylist: basePl,
      );
      expect(d4.priority, PlaybackPriorityEngine.priorityEmergency);
      expect(d4.source, 'emergency');

      final d5 = PlaybackPriorityEngine.resolveZonePlayback(
        nowUtc: before,
        zoneId: 'z1',
        overrides: const [],
        basePlaylist: null,
      );
      expect(d5.priority, PlaybackPriorityEngine.priorityFallback);
      expect(d5.source, 'fallback');
    });
  });
}
