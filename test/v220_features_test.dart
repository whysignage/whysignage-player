import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:whysignage_player/core/analytics/pop_recorder.dart';
import 'package:whysignage_player/core/models/manifest.dart';
import 'package:whysignage_player/core/sync/ntp_clock.dart';
import 'package:whysignage_player/core/wayfinder/wayfinder_models.dart';
import 'package:whysignage_player/features/player/interactive_controller.dart';
import 'package:whysignage_player/features/player/zone_player.dart';
import 'package:whysignage_player/features/wayfinder/wayfinder_view.dart';

import 'support/temporary_files.dart';

void main() {
  testWidgets(
      'ZonePlayer WayfinderView records wayfinder_route analytics on POI selection and resets locale/search/accessible filter on inactivity',
      (WidgetTester tester) async {
    tester.view.physicalSize = const Size(1280, 720);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() => tester.view.resetPhysicalSize());

    final tmp = await tester.runAsync(
      () => Directory.systemTemp.createTemp('ws_v220_wf_'),
    );
    final recorder = PopRecorder(tmp!);
    final ctrl = InteractiveController(
      defaultLocale: 'it',
      recorder: recorder,
      deviceId: 'dev-wf-1',
    );
    try {
      const bldg = WayfinderBuilding(
        id: 'bldg-hq',
        name: 'HQ',
        defaultLocale: 'it',
        floors: [
          WayfinderFloor(id: 'f0', level: 0, label: 'Piano 0', widthM: 100, heightM: 60),
        ],
        nodes: [
          WayfinderNode(
            id: 'kiosk-0',
            floorId: 'f0',
            x: 10,
            y: 10,
            kind: 'kiosk',
            accessible: true,
            label: 'Ingresso',
          ),
          WayfinderNode(
            id: 'room-conf',
            floorId: 'f0',
            x: 80,
            y: 40,
            kind: 'room',
            accessible: true,
            label: 'Sala Convegni',
          ),
        ],
        edges: [
          WayfinderEdge(
            id: 'e1',
            fromNodeId: 'kiosk-0',
            toNodeId: 'room-conf',
            distanceM: 35,
            accessible: true,
            bidirectional: true,
          ),
        ],
        pois: [
          WayfinderPoi(
            id: 'poi-ingress',
            nodeId: 'kiosk-0',
            floorId: 'f0',
            name: 'Reception',
            category: 'info',
            i18nNames: {'en': 'Front Desk'},
          ),
          WayfinderPoi(
            id: 'poi-conf',
            nodeId: 'room-conf',
            floorId: 'f0',
            name: 'Sala Convegni',
            category: 'event',
            i18nNames: {'en': 'Conference Hall'},
          ),
        ],
      );

      const zone = ZoneSpec(
        id: 'z-wf',
        name: 'Wayfinder Zone',
        x: 0,
        y: 0,
        w: 1,
        h: 1,
        zIndex: 1,
        audioEnabled: false,
        volume: 0,
        interactive: true,
        playlistId: 'pl-wf',
      );
      const playlist = PlaylistSpec(
        id: 'pl-wf',
        name: 'Wayfinder',
        syncEnabled: false,
        epochAnchorMs: 1767225600000,
        items: [
          PlaylistItemSpec(
            id: 'it-wf',
            type: 'wayfinder',
            wayfinderBuildingId: 'bldg-hq',
            durationMs: 30000,
            order: 0,
          ),
        ],
      );

      await tester.pumpWidget(
        AnimatedBuilder(
          animation: ctrl,
          builder: (_, __) => MaterialApp(
            home: Scaffold(
              body: SizedBox(
                width: 1280,
                height: 720,
                child: ZonePlayer(
                  zone: zone,
                  playlist: playlist,
                  assetsById: const {},
                  wayfinderBuildingsById: const {'bldg-hq': bldg},
                  locale: ctrl.activeLocale,
                  signedEnvelope: null,
                  pinnedServerPubKey: null,
                  gate: null,
                  clock: NtpClock(),
                  enableMediaKit: false,
                  interactiveController: ctrl,
                  popRecorder: recorder,
                  deviceId: 'dev-wf-1',
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 100));

      expect(find.byType(WayfinderView), findsOneWidget);
      // Initial mount must not emit a spurious wayfinder_route selection event
      expect(
        recorder.pendingInteractions.where((e) => e.eventType == 'wayfinder_route'),
        isEmpty,
      );

      // Tap destination POI -> emits wayfinder_route interaction
      await tester.tap(find.text('Sala Convegni'));
      await tester.pump(const Duration(milliseconds: 50));
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));

      final routeEvents = recorder.pendingInteractions
          .where((e) => e.eventType == 'wayfinder_route')
          .toList();
      expect(routeEvents, isNotEmpty);
      expect(routeEvents.last.contentId, 'HQ → Sala Convegni');
      expect(routeEvents.last.deeplinkUri, contains('whysignage://wayfinder/route'));

      // User switches locale to EN, searches text, and enables accessible filter
      await tester.tap(find.text('EN'));
      await tester.pump(const Duration(milliseconds: 50));
      expect(ctrl.activeLocale, 'en');
      expect(find.text('Conference Hall'), findsWidgets);

      await tester.enterText(find.byType(TextField), 'Conference');
      await tester.pump(const Duration(milliseconds: 50));
      expect(find.text('Front Desk'), findsNothing);

      await tester.tap(find.byType(FilterChip));
      await tester.pump(const Duration(milliseconds: 50));
      expect(tester.widget<FilterChip>(find.byType(FilterChip)).selected, isTrue);

      // Inactivity timeout triggers resetSession -> restores 'it', clears search & accessible chip
      await tester.runAsync(() => ctrl.resetSession());
      await tester.pump(const Duration(milliseconds: 50));
      expect(ctrl.activeLocale, 'it');
      expect(tester.widget<TextField>(find.byType(TextField)).controller?.text, isEmpty);
      expect(tester.widget<FilterChip>(find.byType(FilterChip)).selected, isFalse);
      expect(find.text('Reception'), findsWidgets);

      await tester.pumpWidget(const SizedBox.shrink());
    } finally {
      ctrl.dispose();
      await drainWidgetFileWrites(tester);
      await tester.runAsync(() async {
        await Future<void>.delayed(const Duration(milliseconds: 30));
        if (await tmp.exists()) {
          await tmp.delete(recursive: true);
        }
      });
    }
  });
}
