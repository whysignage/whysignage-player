import 'dart:convert';
import 'dart:io';

import 'package:cryptography/cryptography.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:whysignage_player/core/cache/offline_cache.dart';
import 'package:whysignage_player/core/crypto/signage_crypto.dart';
import 'package:whysignage_player/core/models/manifest.dart';
import 'package:whysignage_player/core/network/supervisor_bridge.dart';
import 'package:whysignage_player/core/sync/ntp_clock.dart';
import 'package:whysignage_player/core/wayfinder/wayfinder_models.dart';
import 'package:whysignage_player/features/player/interactive_controller.dart';
import 'package:whysignage_player/features/player/multizone_stage.dart';
import 'package:whysignage_player/features/player/zone_player.dart';
import 'package:whysignage_player/features/wayfinder/wayfinder_view.dart';

void main() {
  test('Manifest parses and serializes bandwidth_policy and power_schedule (including Dashboard on_hhmm/off_hhmm)', () {
    final man = Manifest.fromJson({
      'version': 1,
      'manifest_id': 'man-v15',
      'workspace_id': 'ws-1',
      'device_id': 'dev-1',
      'issued_at_utc': '2026-11-26T17:00:00Z',
      'template': {'id': 'tpl-1', 'name': 'Main', 'width': 1920, 'height': 1080, 'zones': []},
      'bandwidth_policy': {
        'window_start_hhmm': '01:00',
        'window_end_hhmm': '05:00',
        'max_bytes_per_sec': 524288,
        'bypass_for_emergency': true,
        'pause_outside_window': true,
      },
      'power_schedule': {
        'enabled': true,
        'on_hhmm': '07:30',
        'off_hhmm': '21:00',
        'days': [1, 2, 3, 4, 5],
      },
      'playlists': const [],
      'assets': const [],
    });

    expect(man.bandwidthPolicy?.maxBytesPerSec, equals(524288));
    expect(man.bandwidthPolicy?.pauseOutsideWindow, isTrue);
    expect(man.powerSchedule?.enabled, isTrue);
    expect(man.powerSchedule?.wakeHhmm, equals('07:30'));
    expect(man.powerSchedule?.sleepHhmm, equals('21:00'));

    final encoded = man.toJson();
    expect((encoded['power_schedule'] as Map)['wake_hhmm'], equals('07:30'));
    expect((encoded['bandwidth_policy'] as Map)['max_bytes_per_sec'], equals(524288));
  });

  test('SupervisorBridge sends display power state, power schedule and bandwidth policy', () async {
    final calls = <String>[];
    final mock = MockClient((req) async {
      calls.add('${req.method} ${req.url.path}');
      if (req.url.path == '/healthz') return http.Response('ok', 200);
      return http.Response('{}', 200);
    });

    final bridge = SupervisorBridge(client: mock);
    expect(
      await bridge.setDisplayPower(false, input: 'HDMI1'),
      isTrue,
    );
    expect(
      await bridge.updatePowerSchedule(
        const PowerScheduleSpec(enabled: true, wakeHhmm: '08:00', sleepHhmm: '20:00'),
      ),
      isTrue,
    );
    expect(
      await bridge.updateDownloadPolicy(
        const BandwidthPolicySpec(maxBytesPerSec: 102400, pauseOutsideWindow: true),
      ),
      isTrue,
    );

    expect(calls, contains('POST /api/power/state'));
    expect(calls, contains('PUT /api/power/schedule'));
    expect(calls, contains('PUT /api/cache/policy'));
  });

  testWidgets('ZonePlayer reports TamperEvent on tampered asset and advances to fallback item', (tester) async {
    final prep = await tester.runAsync(() async {
      final tmpDir = await Directory.systemTemp.createTemp('ws-tamper-zone-');
      final serverKp = await Ed25519().newKeyPair();
      final serverPub = await serverKp.extractPublicKey();

      const badBytes = [1, 2, 3, 4];
      final expectedSha = SignageCrypto.sha256Hex(badBytes);
      const validText = 'ok';
      final validSha = SignageCrypto.sha256Hex(utf8.encode(validText));

      final man = Manifest(
        version: 1,
        manifestId: 'man-tamper',
        workspaceId: 'ws-1',
        deviceId: 'dev-1',
        issuedAtUtc: '2026-11-26T17:00:00Z',
        template: const TemplateSpec(id: 'tpl-1', name: 'T', width: 1920, height: 1080, zones: []),
        playlists: const [
          PlaylistSpec(
            id: 'pl-1',
            name: 'PL',
            syncEnabled: false,
            epochAnchorMs: 0,
            items: [
              PlaylistItemSpec(id: 'it-bad', mediaId: 'med-bad', type: 'image', durationMs: 10000, order: 0),
              PlaylistItemSpec(id: 'it-web', mediaId: 'med-ok', type: 'audio', durationMs: 10000, order: 1),
            ],
          ),
        ],
        assets: [
          AssetSpec(
            id: 'med-bad',
            filename: 'bad.png',
            mimeType: 'image/png',
            sizeBytes: 4,
            durationMs: 10000,
            sha256Hash: expectedSha,
            downloadPath: '/api/v1/device/blobs/$expectedSha',
          ),
          AssetSpec(
            id: 'med-ok',
            filename: 'bgm.mp3',
            mimeType: 'audio/mpeg',
            sizeBytes: 2,
            durationMs: 10000,
            sha256Hash: validSha,
            downloadPath: '/api/v1/device/blobs/$validSha',
          ),
        ],
      );
      final env = await SignageCrypto.signManifestForTest(man, serverKp);
      final cache = OfflineCache(tmpDir);
      await cache.init();
      final storedBad = await cache.storeVerifiedBytes(expectedSha, badBytes);
      await cache.storeVerifiedBytes(validSha, utf8.encode(validText));
      await storedBad.writeAsBytes(utf8.encode('TAMPERED!'));
      return (tmpDir: tmpDir, man: man, env: env, serverPub: serverPub, cache: cache);
    });

    final p = prep!;
    try {
      final gate = PrePlaybackGate(cache: p.cache);
      final tamperEvents = <TamperEvent>[];

      await tester.pumpWidget(
        MaterialApp(
          home: ZonePlayer(
            zone: const ZoneSpec(
              id: 'z-main',
              name: 'Main',
              x: 0,
              y: 0,
              w: 1,
              h: 1,
              zIndex: 1,
              audioEnabled: true,
              volume: 80,
              interactive: false,
              playlistId: 'pl-1',
            ),
            playlist: p.man.playlists.first,
            assetsById: {for (final a in p.man.assets) a.id: a},
            signedEnvelope: p.env,
            pinnedServerPubKey: p.serverPub.bytes,
            gate: gate,
            clock: NtpClock(),
            enableMediaKit: false,
            onTamperDetected: (ev, _) => tamperEvents.add(ev),
          ),
        ),
      );

      for (var i = 0; i < 150; i++) {
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
        await tester.pump();
        if (tamperEvents.isNotEmpty && find.textContaining('bgm.mp3').evaluate().isNotEmpty) {
          break;
        }
      }

      expect(tamperEvents.length, greaterThanOrEqualTo(1));
      expect(tamperEvents.first.assetId, equals('med-bad'));
      expect(find.textContaining('bgm.mp3'), findsOneWidget);

      await tester.pumpWidget(const SizedBox.shrink());
    } finally {
      await tester.runAsync(() => p.tmpDir.delete(recursive: true));
    }
  });

  testWidgets('MultizoneStage applies InteractiveController activeTemplateOverrideId', (tester) async {
    final ctrl = InteractiveController(defaultLocale: 'it');
    const man = Manifest(
      version: 1,
      manifestId: 'man-tpl-ov',
      workspaceId: 'ws-1',
      deviceId: 'dev-1',
      issuedAtUtc: '2026-11-26T17:00:00Z',
      template: TemplateSpec(
        id: 'tpl-default',
        name: 'Default',
        width: 1920,
        height: 1080,
        zones: [
          ZoneSpec(id: 'z1', name: 'Base Zone', x: 0, y: 0, w: 1, h: 1, zIndex: 1, audioEnabled: false, volume: 0, interactive: false, playlistId: ''),
        ],
      ),
      extraTemplates: [
        TemplateSpec(
          id: 'tpl-kiosk',
          name: 'Interactive Kiosk',
          width: 1920,
          height: 1080,
          zones: [
            ZoneSpec(id: 'z2', name: 'Kiosk Override Zone', x: 0, y: 0, w: 1, h: 1, zIndex: 1, audioEnabled: false, volume: 0, interactive: true, playlistId: ''),
          ],
        ),
      ],
      playlists: [],
      assets: [],
    );

    ctrl.handleDeeplink(
      Uri.parse('whysignage://template/load?id=tpl-kiosk'),
      sourceZoneId: 'main',
      allowedActions: const ['template.load'],
    );

    await tester.pumpWidget(
      MaterialApp(
        home: MultizoneStage(
          manifest: man,
          clock: NtpClock(),
          enableMediaKit: false,
          interactiveController: ctrl,
        ),
      ),
    );
    await tester.pump();
    expect(find.byKey(const ValueKey('zone-z2')), findsOneWidget);
    expect(find.byKey(const ValueKey('zone-z1')), findsNothing);
    expect(find.text('Kiosk Override Zone'), findsNothing);

    await ctrl.resetSession();
  });

  testWidgets('WayfinderView switches UI language and RTL directionality dynamically', (tester) async {
    String? changedLocale;
    const bldg = WayfinderBuilding(
      id: 'bldg-rtl',
      name: 'Expo Hall',
      defaultLocale: 'it',
      floors: [WayfinderFloor(id: 'f0', level: 0, label: 'PT', widthM: 40, heightM: 20)],
      nodes: [
        WayfinderNode(id: 'k1', floorId: 'f0', x: 5, y: 5, kind: 'kiosk', accessible: true, label: 'Start'),
        WayfinderNode(id: 'p1', floorId: 'f0', x: 20, y: 5, kind: 'poi', accessible: true, label: 'Info'),
      ],
      edges: [WayfinderEdge(id: 'e1', fromNodeId: 'k1', toNodeId: 'p1', distanceM: 15, accessible: true, bidirectional: true)],
      pois: [
        WayfinderPoi(
          id: 'poi-1',
          nodeId: 'p1',
          floorId: 'f0',
          name: 'Informazioni',
          category: 'info',
          i18nNames: {'en': 'Information Desk', 'ar': 'مكتب المعلومات'},
        ),
      ],
    );

    await tester.pumpWidget(
      MaterialApp(
        home: SizedBox(
          width: 1200,
          height: 800,
          child: WayfinderView(
            building: bldg,
            kioskNodeId: 'k1',
            locale: 'it',
            onLocaleChanged: (l) => changedLocale = l,
          ),
        ),
      ),
    );
    await tester.pump();
    expect(find.text('Informazioni'), findsOneWidget);

    await tester.tap(find.text('AR'));
    await tester.pump();

    expect(changedLocale, equals('ar'));
    expect(find.text('مكتب المعلومات'), findsOneWidget);
    final dirWidget = tester.widget<Directionality>(
      find.descendant(of: find.byType(WayfinderView), matching: find.byType(Directionality)).first,
    );
    expect(dirWidget.textDirection, equals(TextDirection.rtl));
  });
}
