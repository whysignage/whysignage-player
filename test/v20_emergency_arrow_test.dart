import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:whysignage_player/core/models/manifest.dart';
import 'package:whysignage_player/core/sync/ntp_clock.dart';
import 'package:whysignage_player/features/player/emergency_alert_banner.dart';
import 'package:whysignage_player/features/player/multizone_stage.dart';

class _TestClock extends NtpClock {
  final int fixedMs;
  _TestClock(this.fixedMs);

  @override
  int nowUtcMs() => fixedMs;
}

void main() {
  testWidgets('EmergencyAlertBanner omits arrow when direction is empty',
      (WidgetTester tester) async {
    const ov = ZoneOverrideSpec(
      id: 'em-1',
      name: 'EVACUAZIONE EDIFICIO',
      zoneId: '*',
      type: 'emergency',
      url: 'emergency://critical?body=Recarsi+al+punto+di+raccolta',
      priority: 1,
      enabled: true,
    );

    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: EmergencyAlertBanner(
            alertOverride: ov,
            emergencyArrowDirection: '',
          ),
        ),
      ),
    );

    expect(find.text('EVACUAZIONE EDIFICIO'), findsOneWidget);
    expect(find.text('Recarsi al punto di raccolta'), findsOneWidget);
    expect(find.byKey(const Key('emergency-direction-arrow')), findsNothing);
  });

  testWidgets('EmergencyAlertBanner renders rotated arrow for configured 8-way direction',
      (WidgetTester tester) async {
    const ov = ZoneOverrideSpec(
      id: 'em-2',
      name: 'USCITA DI EMERGENZA',
      zoneId: '*',
      type: 'emergency',
      url: 'emergency://critical?body=Seguire+la+freccia',
      priority: 1,
      enabled: true,
    );

    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: EmergencyAlertBanner(
            alertOverride: ov,
            emergencyArrowDirection: 'down_right',
          ),
        ),
      ),
    );

    final arrowFinder = find.byKey(const Key('emergency-direction-arrow'));
    expect(arrowFinder, findsOneWidget);
    final transform = tester.widget<Transform>(
      find.descendant(of: arrowFinder, matching: find.byType(Transform)),
    );
    // RotationZ angle = 3 * pi / 4
    expect(
      transform.transform.entry(0, 0),
      moreOrLessEquals(math.cos(3 * math.pi / 4), epsilon: 0.001),
    );
    expect(find.text('USCITA DI EMERGENZA'), findsOneWidget);
  });

  testWidgets('MultizoneStage passes deviceConfig emergencyArrowDirection into global EmergencyAlertBanner',
      (WidgetTester tester) async {
    final clock = _TestClock(DateTime.utc(2026, 11, 27, 15, 0, 0).millisecondsSinceEpoch);
    const man = Manifest(
      version: 1,
      manifestId: 'man-em-arrow',
      workspaceId: 'ws-1',
      deviceId: 'dev-1',
      issuedAtUtc: '2026-11-27T15:00:00Z',
      deviceConfig: DeviceConfigSpec(emergencyArrowDirection: 'left'),
      template: TemplateSpec(
        id: 'tpl-1',
        name: 'Default',
        width: 1920,
        height: 1080,
        zones: [],
      ),
      zoneOverrides: [
        ZoneOverrideSpec(
          id: 'ov-em',
          name: 'EMERGENZA CORRIDOIO',
          zoneId: '*',
          type: 'emergency',
          url: 'emergency://critical?body=Uscire+a+sinistra',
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

    expect(find.text('EMERGENZA CORRIDOIO'), findsOneWidget);
    expect(find.byKey(const Key('emergency-direction-arrow')), findsOneWidget);
  });
}
