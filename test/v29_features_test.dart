import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:whysignage_player/core/i18n/app_localizations.dart';
import 'package:whysignage_player/core/network/supervisor_bridge.dart';
import 'package:whysignage_player/core/wayfinder/astar_router.dart';
import 'package:whysignage_player/core/wayfinder/wayfinder_models.dart';
import 'package:whysignage_player/features/wayfinder/wayfinder_view.dart';

void main() {
  group('v2.9 Supervisor reboot, Hebrew RTL i18n & Wayfinder', () {
    test('SupervisorBridge.requestReboot posts to /local/v1/system/reboot', () async {
      String? seenPath;
      Map<String, dynamic>? seenBody;

      final client = MockClient((request) async {
        if (request.url.path == '/healthz') {
          return http.Response('{"status":"ok"}', 200);
        }
        seenPath = request.url.path;
        seenBody = jsonDecode(request.body) as Map<String, dynamic>;
        return http.Response('{"status":"reboot_scheduled","mode":"os"}', 202);
      });

      final bridge = SupervisorBridge(client: client);
      final ok = await bridge.requestReboot(mode: 'os');
      expect(ok, isTrue);
      expect(seenPath, equals('/local/v1/system/reboot'));
      expect(seenBody?['mode'], equals('os'));
    });

    test('AppLocalizations enables RTL and Hebrew strings for locale he', () {
      const l10n = AppLocalizations('he');
      expect(l10n.isRtl, isTrue);
      expect(l10n.textDirection, equals(TextDirection.rtl));
      expect(l10n.tr('connect'), equals('התחבר וצור קוד'));
      expect(l10n.tr('waiting_content'), contains('מצב לא מקוון'));
    });

    test('AStarRouter formats Hebrew instructions for elevator and corridor steps', () {
      final bldg = WayfinderBuilding(
        id: 'b-he',
        name: 'מגדל',
        defaultLocale: 'he',
        floors: const [
          WayfinderFloor(id: 'f0', level: 0, label: 'קומה 0', widthM: 40, heightM: 30),
          WayfinderFloor(id: 'f1', level: 1, label: 'קומה 1', widthM: 40, heightM: 30),
        ],
        nodes: const [
          WayfinderNode(id: 'kiosk', floorId: 'f0', x: 5, y: 5, kind: 'kiosk', accessible: true, label: 'כניסה'),
          WayfinderNode(id: 'elev', floorId: 'f1', x: 20, y: 5, kind: 'elevator', accessible: true, label: 'מעלית'),
        ],
        edges: const [
          WayfinderEdge(
            id: 'e1',
            fromNodeId: 'kiosk',
            toNodeId: 'elev',
            distanceM: 14,
            accessible: true,
            bidirectional: true,
            kind: 'elevator',
          ),
        ],
        pois: const [
          WayfinderPoi(id: 'p1', nodeId: 'elev', floorId: 'f1', name: 'מעלית', category: 'info'),
        ],
      );

      final res = WayfinderRouter.findRoute(
        bldg,
        fromNodeId: 'kiosk',
        toNodeId: 'elev',
        locale: 'he',
      );
      expect(res.steps.length, equals(1));
      expect(res.steps.first.instruction, contains('עלה במעלית אל קומה 1'));
    });

    testWidgets('WayfinderView supports switching to HE (RTL)', (tester) async {
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() => tester.view.resetPhysicalSize());
      final bldg = WayfinderBuilding(
        id: 'b-ui-he',
        name: 'Central Hub',
        defaultLocale: 'it',
        floors: const [
          WayfinderFloor(id: 'f0', level: 0, label: 'Piano 0', widthM: 60, heightM: 40),
        ],
        nodes: const [
          WayfinderNode(id: 'kiosk', floorId: 'f0', x: 5, y: 5, kind: 'kiosk', accessible: true, label: 'Totem'),
          WayfinderNode(id: 'room', floorId: 'f0', x: 30, y: 20, kind: 'poi', accessible: true, label: 'Room A'),
        ],
        edges: const [
          WayfinderEdge(id: 'e1', fromNodeId: 'kiosk', toNodeId: 'room', distanceM: 25, accessible: true, bidirectional: true),
        ],
        pois: const [
          WayfinderPoi(id: 'p-room', nodeId: 'room', floorId: 'f0', name: 'Room A', category: 'office', i18nNames: {'he': 'חדר א'}),
        ],
      );

      await tester.pumpWidget(
        MaterialApp(
          home: WayfinderView(building: bldg, kioskNodeId: 'kiosk', locale: 'it'),
        ),
      );

      await tester.tap(find.text('HE'));
      await tester.pumpAndSettle();

      expect(find.text('מסלול נגיש (PMR)'), findsOneWidget);
      final dir = tester.widget<Directionality>(
        find.descendant(of: find.byType(WayfinderView), matching: find.byType(Directionality)).first,
      );
      expect(dir.textDirection, equals(TextDirection.rtl));
    });
  });
}
