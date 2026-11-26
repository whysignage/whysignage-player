import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:whysignage_player/core/models/manifest.dart';
import 'package:whysignage_player/core/network/supervisor_bridge.dart';
import 'package:whysignage_player/core/sync/ntp_clock.dart';
import 'package:whysignage_player/core/sync/playback_priority.dart';
import 'package:whysignage_player/core/triggers/hardware_trigger_watcher.dart';
import 'package:whysignage_player/features/onboarding/onboarding_screen.dart';
import 'package:whysignage_player/features/player/multizone_stage.dart';
import 'package:whysignage_player/features/player/zone_player.dart';

void main() {
  test('Manifest round-trips v1.4.0 resolution, ntp_server, transitions, extra_templates and template_schedules', () {
    final man = Manifest.fromJson({
      'version': 1,
      'manifest_id': 'man-v14',
      'workspace_id': 'ws-1',
      'device_id': 'dev-1',
      'issued_at_utc': '2026-11-26T10:00:00Z',
      'device_config': {
        'rotation_degrees': 0,
        'master_volume': 85,
        'bandwidth_kbps': 4096,
        'screenshot_interval_sec': 60,
        'resolution': '3840x2160',
        'ntp_server': 'ntp.corp.local',
      },
      'template': {
        'id': 'tpl-base',
        'name': 'Base',
        'width': 1920,
        'height': 1080,
        'zones': [],
      },
      'extra_templates': [
        {
          'id': 'tpl-evening',
          'name': 'Evening',
          'width': 1920,
          'height': 1080,
          'zones': [],
        },
      ],
      'template_schedules': [
        {
          'id': 'tsc-1',
          'name': 'Evening Show',
          'template_id': 'tpl-evening',
          'start_hhmm': '18:00',
          'end_hhmm': '23:00',
          'priority': 2,
          'enabled': true,
        },
      ],
      'playlists': [
        {
          'id': 'pl-1',
          'name': 'Promo',
          'sync_enabled': false,
          'epoch_anchor_ms': 0,
          'items': [
            {
              'id': 'it-1',
              'type': 'image',
              'duration_ms': 5000,
              'order': 0,
              'transition': 'slide',
            },
          ],
        },
      ],
      'assets': const [],
    });

    expect(man.deviceConfig?.resolution, equals('3840x2160'));
    expect(man.deviceConfig?.ntpServer, equals('ntp.corp.local'));
    expect(man.extraTemplates.length, equals(1));
    expect(man.templateSchedules.single.templateId, equals('tpl-evening'));
    expect(man.playlists.single.items.single.transition, equals('slide'));

    final raw = man.toJson();
    expect((raw['device_config'] as Map)['resolution'], equals('3840x2160'));
    expect((raw['device_config'] as Map)['ntp_server'], equals('ntp.corp.local'));
    expect((raw['template_schedules'] as List).length, equals(1));
  });

  test('PlaybackPriorityEngine.resolveActiveTemplate switches templates by UTC window', () {
    final manifest = Manifest.fromJson({
      'version': 1,
      'manifest_id': 'man-dp',
      'workspace_id': 'ws-1',
      'device_id': 'dev-1',
      'issued_at_utc': '2026-11-26T10:00:00Z',
      'template': {'id': 'tpl-default', 'name': 'Default', 'width': 1920, 'height': 1080, 'zones': []},
      'extra_templates': [
        {'id': 'tpl-lunch', 'name': 'Lunch', 'width': 1920, 'height': 1080, 'zones': []},
      ],
      'template_schedules': [
        {
          'id': 'tsc-lunch',
          'name': 'Lunch Slot',
          'template_id': 'tpl-lunch',
          'start_hhmm': '12:00',
          'end_hhmm': '14:30',
          'priority': 1,
          'enabled': true,
        },
      ],
      'playlists': const [],
      'assets': const [],
    });

    final atLunch = PlaybackPriorityEngine.resolveActiveTemplate(
      nowUtc: DateTime.utc(2026, 11, 26, 13, 0),
      manifest: manifest,
    );
    expect(atLunch.id, equals('tpl-lunch'));

    final outsideLunch = PlaybackPriorityEngine.resolveActiveTemplate(
      nowUtc: DateTime.utc(2026, 11, 26, 16, 0),
      manifest: manifest,
    );
    expect(outsideLunch.id, equals('tpl-default'));
  });

  testWidgets('MultizoneStage renders active scheduled template & ZonePlayer supports audio zones and transitions',
      (tester) async {
    final clock = NtpClock()
      ..applyExternalOffset(
        DateTime.utc(2026, 11, 26, 12, 30).millisecondsSinceEpoch -
            DateTime.now().toUtc().millisecondsSinceEpoch,
      );

    final man = Manifest.fromJson({
      'version': 1,
      'manifest_id': 'man-stage',
      'workspace_id': 'ws-1',
      'device_id': 'dev-1',
      'issued_at_utc': '2026-11-26T12:00:00Z',
      'template': {
        'id': 'tpl-base',
        'name': 'Base',
        'width': 1920,
        'height': 1080,
        'zones': [
          {
            'id': 'z-base',
            'name': 'Base Zone',
            'x': 0,
            'y': 0,
            'w': 1,
            'h': 1,
            'z_index': 1,
            'audio_enabled': false,
            'volume': 0,
            'interactive': false,
            'playlist_id': 'pl-img',
          },
        ],
      },
      'extra_templates': [
        {
          'id': 'tpl-bgm',
          'name': 'Audio Stage',
          'width': 1920,
          'height': 1080,
          'zones': [
            {
              'id': 'z-audio',
              'name': 'Lobby BGM',
              'x': 0,
              'y': 0,
              'w': 1,
              'h': 1,
              'z_index': 1,
              'audio_enabled': true,
              'volume': 80,
              'interactive': false,
              'playlist_id': 'pl-bgm',
            },
          ],
        },
      ],
      'template_schedules': [
        {
          'id': 'tsc-bgm',
          'name': 'Noon Audio',
          'template_id': 'tpl-bgm',
          'start_hhmm': '12:00',
          'end_hhmm': '13:00',
          'priority': 1,
          'enabled': true,
        },
      ],
      'playlists': [
        {
          'id': 'pl-bgm',
          'name': 'BGM Loop',
          'sync_enabled': false,
          'epoch_anchor_ms': 0,
          'items': [
            {
              'id': 'aud-1',
              'type': 'audio',
              'duration_ms': 10000,
              'order': 0,
              'transition': 'none',
            },
          ],
        },
      ],
      'assets': const [],
    });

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
    expect(find.byType(ZonePlayer), findsOneWidget);
    expect(find.text('Lobby BGM'), findsOneWidget);
  });

  test('HardwareTriggerWatcher detects GPIO sysfs edges and serial lines', () async {
    final tmpDir = await Directory.systemTemp.createTemp('ws-gpio-test-');
    try {
      final pinFile = File('${tmpDir.path}/gpio17');
      await pinFile.writeAsString('0\n');

      final captured = <HardwareTriggerEvent>[];
      final serialCtrl = StreamController<String>();
      final watcher = HardwareTriggerWatcher(
        gpioPaths: {'pin17': pinFile.path},
        onTrigger: captured.add,
      );
      watcher.attachSerialStream(serialCtrl.stream);

      await watcher.pollOnce(); // baseline = '0'
      expect(captured, isEmpty);

      await pinFile.writeAsString('1\n');
      await watcher.pollOnce(); // edge 0 -> 1
      expect(captured.length, equals(1));
      expect(captured.first.source, equals('gpio'));
      expect(captured.first.channel, equals('pin17'));
      expect(captured.first.value, equals('1'));

      serialCtrl.add('TRIGGER:zone=main');
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(captured.length, equals(2));
      expect(captured[1].source, equals('serial'));
      expect(captured[1].value, equals('zone=main'));

      await watcher.dispose();
      await serialCtrl.close();
    } finally {
      await tmpDir.delete(recursive: true);
    }
  });

  test('OnboardingScreen.parseOnboardingUri parses pair, enroll and JSON QR payloads', () {
    final pair = OnboardingScreen.parseOnboardingUri(
      'whysignage://pair?server_id=srv-123&token=etk-abc&server_url=https://cms.local&relay_url=https://relay.local',
    );
    expect(pair, isNotNull);
    expect(pair!.serverId, equals('srv-123'));
    expect(pair.enrollmentToken, equals('etk-abc'));
    expect(pair.serverUrl, equals('https://cms.local'));

    final enroll = OnboardingScreen.parseOnboardingUri(
      'whysignage://enroll?server_id=srv-456&enrollment_token=etk-xyz',
    );
    expect(enroll?.serverId, equals('srv-456'));
    expect(enroll?.enrollmentToken, equals('etk-xyz'));

    final jsonQr = OnboardingScreen.parseOnboardingUri(
      '{"server_id":"srv-json","token":"etk-json"}',
    );
    expect(jsonQr?.serverId, equals('srv-json'));
    expect(jsonQr?.enrollmentToken, equals('etk-json'));
  });

  test('SupervisorBridge fetches /local/v1/telemetry and configures /local/v1/ntp-server', () async {
    String? sentNtp;
    final mock = MockClient((req) async {
      if (req.url.path == '/healthz') {
        return http.Response('{"ok":true}', 200);
      }
      if (req.url.path == '/local/v1/telemetry') {
        return http.Response(
          jsonEncode({
            'memory_free_mb': 2048,
            'disk_free_mb': 16384,
            'soc_temp_c': 54.2,
            'ntp_offset_ms': -3,
            'uptime_sec': 4200,
            'ntp_server': 'pool.ntp.org:123',
          }),
          200,
        );
      }
      if (req.url.path == '/local/v1/ntp-server' && req.method == 'PUT') {
        final body = jsonDecode(req.body) as Map<String, dynamic>;
        sentNtp = body['ntp_server'] as String?;
        return http.Response(jsonEncode({'ntp_server': '$sentNtp:123'}), 200);
      }
      return http.Response('not found', 404);
    });

    final bridge = SupervisorBridge(client: mock);
    final tel = await bridge.fetchTelemetry();
    expect(tel, isNotNull);
    expect(tel!.memoryFreeMb, equals(2048));
    expect(tel.socTempC, closeTo(54.2, 0.01));

    final updated = await bridge.setNtpServer('ntp.corp.local');
    expect(updated, isTrue);
    expect(sentNtp, equals('ntp.corp.local'));
  });
}
