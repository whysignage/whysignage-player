import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:whysignage_player/core/models/manifest.dart';
import 'package:whysignage_player/core/sync/ntp_clock.dart';
import 'package:whysignage_player/core/sync/playback_priority.dart';
import 'package:whysignage_player/features/player/multizone_stage.dart';

class _FixedClock extends NtpClock {
  final int fixedMs;
  _FixedClock(this.fixedMs);

  @override
  int nowUtcMs() => fixedMs;
}

void main() {
  test('PlaybackPriorityEngine separates absolute UTC vs display-local schedules across timezones', () {
    const romeOffset = Duration(hours: 1); // UTC+1 -> 08:30 UTC is 09:30 Rome
    const nyOffset = Duration(hours: -5); // UTC-5 -> 08:30 UTC is 03:30 NY
    final t0830Utc = DateTime.utc(2026, 11, 28, 8, 30);
    final t1430Utc = DateTime.utc(2026, 11, 28, 14, 30); // 15:30 Rome, 09:30 NY

    const ovUtc = ZoneOverrideSpec(
      id: 'ov-utc',
      zoneId: 'z1',
      type: 'image',
      mediaId: 'm-utc',
      dailyStartHhmm: '08:00',
      dailyEndHhmm: '10:00',
      timeMode: 'utc',
      priority: 3,
      enabled: true,
    );
    const ovLocal = ZoneOverrideSpec(
      id: 'ov-local',
      zoneId: 'z2',
      type: 'image',
      mediaId: 'm-local',
      dailyStartHhmm: '09:00',
      dailyEndHhmm: '10:00',
      timeMode: 'local',
      priority: 3,
      enabled: true,
    );

    // UTC triggers simultaneously in Rome & NY at 08:30 UTC
    expect(
      PlaybackPriorityEngine.resolveZonePlayback(
        nowUtc: t0830Utc,
        zoneId: 'z1',
        overrides: const [ovUtc],
        localUtcOffset: romeOffset,
      ).override?.id,
      'ov-utc',
    );
    expect(
      PlaybackPriorityEngine.resolveZonePlayback(
        nowUtc: t0830Utc,
        zoneId: 'z1',
        overrides: const [ovUtc],
        localUtcOffset: nyOffset,
      ).override?.id,
      'ov-utc',
    );

    // Local 09:00-10:00 triggers ONLY in Rome at 08:30 UTC and ONLY in NY at 14:30 UTC
    expect(
      PlaybackPriorityEngine.resolveZonePlayback(
        nowUtc: t0830Utc,
        zoneId: 'z2',
        overrides: const [ovLocal],
        localUtcOffset: romeOffset,
      ).override?.id,
      'ov-local',
    );
    expect(
      PlaybackPriorityEngine.resolveZonePlayback(
        nowUtc: t0830Utc,
        zoneId: 'z2',
        overrides: const [ovLocal],
        localUtcOffset: nyOffset,
      ).override,
      isNull,
    );
    expect(
      PlaybackPriorityEngine.resolveZonePlayback(
        nowUtc: t1430Utc,
        zoneId: 'z2',
        overrides: const [ovLocal],
        localUtcOffset: nyOffset,
      ).override?.id,
      'ov-local',
    );

    // TemplateSchedule & ItemScheduleRule also respect timeMode: 'local'
    final man = Manifest(
      version: 1,
      manifestId: 'm1',
      workspaceId: 'ws',
      deviceId: 'd1',
      issuedAtUtc: '2026-11-28T00:00:00Z',
      template: const TemplateSpec(id: 'def', name: 'Def', width: 1920, height: 1080, zones: []),
      extraTemplates: const [
        TemplateSpec(id: 'morn', name: 'Morn', width: 1920, height: 1080, zones: []),
      ],
      templateSchedules: const [
        TemplateScheduleSpec(
          id: 'ts1',
          templateId: 'morn',
          startHhmm: '09:00',
          endHhmm: '10:00',
          timeMode: 'local',
          priority: 1,
          enabled: true,
        ),
      ],
      playlists: const [],
      assets: const [],
    );

    expect(
      PlaybackPriorityEngine.resolveActiveTemplate(
        nowUtc: t0830Utc,
        manifest: man,
        localUtcOffset: romeOffset,
      ).id,
      'morn',
    );
    expect(
      PlaybackPriorityEngine.resolveActiveTemplate(
        nowUtc: t0830Utc,
        manifest: man,
        localUtcOffset: nyOffset,
      ).id,
      'def',
    );
  });

  test('PlaybackPriorityEngine evaluates PowerSchedule and BandwidthPolicy standalone', () {
    const romeOffset = Duration(hours: 1);
    const nyOffset = Duration(hours: -5);
    final sat0830Utc = DateTime.utc(2026, 11, 28, 8, 30); // Saturday 09:30 Rome, 03:30 NY

    const pwrLocal = PowerScheduleSpec(
      enabled: true,
      wakeHhmm: '09:00',
      sleepHhmm: '18:00',
      daysOfWeek: [6], // Saturday
      timeMode: 'local',
    );
    expect(
      PlaybackPriorityEngine.isPowerScheduleOn(
        nowUtc: sat0830Utc,
        schedule: pwrLocal,
        localUtcOffset: romeOffset,
      ),
      isTrue,
    );
    expect(
      PlaybackPriorityEngine.isPowerScheduleOn(
        nowUtc: sat0830Utc,
        schedule: pwrLocal,
        localUtcOffset: nyOffset,
      ),
      isFalse,
    );

    const bw = BandwidthPolicySpec(
      windowStartHhmm: '22:00',
      windowEndHhmm: '06:00',
      timeMode: 'local',
      maxBytesPerSec: 200000,
      bypassForEmergency: true,
      pauseOutsideWindow: true,
    );
    // At 08:30 UTC: 03:30 NY is INSIDE 22:00-06:00 overnight window; 09:30 Rome is OUTSIDE
    expect(
      PlaybackPriorityEngine.canDownloadNow(
        nowUtc: sat0830Utc,
        policy: bw,
        isEmergency: false,
        localUtcOffset: nyOffset,
      ),
      isTrue,
    );
    expect(
      PlaybackPriorityEngine.canDownloadNow(
        nowUtc: sat0830Utc,
        policy: bw,
        isEmergency: false,
        localUtcOffset: romeOffset,
      ),
      isFalse,
    );
    expect(
      PlaybackPriorityEngine.canDownloadNow(
        nowUtc: sat0830Utc,
        policy: bw,
        isEmergency: true,
        localUtcOffset: romeOffset,
      ),
      isTrue,
    );
    expect(
      PlaybackPriorityEngine.effectiveDownloadBytesPerSec(
        policy: bw,
        deviceConfig: const DeviceConfigSpec(bandwidthKbps: 800), // 100 KB/s < 200 KB/s
        isEmergency: false,
      ),
      100000,
    );
    expect(
      PlaybackPriorityEngine.effectiveDownloadBytesPerSec(
        policy: bw,
        deviceConfig: const DeviceConfigSpec(bandwidthKbps: 800),
        isEmergency: true,
      ),
      0,
    );
  });

  testWidgets('MultizoneStage renders EmergencyAlertBanner for CAP alert & emergency types',
      (WidgetTester tester) async {
    final clock = _FixedClock(DateTime.utc(2026, 11, 28, 10, 0).millisecondsSinceEpoch);
    const man = Manifest(
      version: 1,
      manifestId: 'man-cap',
      workspaceId: 'ws-1',
      deviceId: 'dev-1',
      issuedAtUtc: '2026-11-28T10:00:00Z',
      template: TemplateSpec(id: 'tpl-1', name: 'Base', width: 1920, height: 1080, zones: []),
      zoneOverrides: [
        ZoneOverrideSpec(
          id: 'cap-1',
          name: 'CAP EMERGENCY: Allerta Protezione Civile',
          zoneId: '*',
          type: 'alert',
          url: 'cap://CAP-1?severity=Extreme',
          priority: 1,
          enabled: true,
        ),
      ],
      playlists: [],
      assets: [],
    );

    await tester.pumpWidget(
      MaterialApp(
        home: MultizoneStage(
          manifest: man,
          clock: clock,
          enableMediaKit: false,
        ),
      ),
    );
    await tester.pump();
    expect(find.text('CAP EMERGENCY: Allerta Protezione Civile'), findsOneWidget);
  });
}
