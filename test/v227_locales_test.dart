import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:whysignage_player/core/i18n/app_localizations.dart';
import 'package:whysignage_player/core/models/manifest.dart';
import 'package:whysignage_player/core/sync/ntp_clock.dart';
import 'package:whysignage_player/core/wayfinder/astar_router.dart';
import 'package:whysignage_player/core/wayfinder/wayfinder_models.dart';
import 'package:whysignage_player/features/player/clock_widget.dart';
import 'package:whysignage_player/features/wayfinder/wayfinder_view.dart';

void main() {
  test('AppLocalizations translates core keys for all 14 supported locales', () {
    expect(AppLocalizations.supportedLocales.length, 14);
    const sampleKeys = [
      'app_title',
      'connect',
      'quarantine_title',
      'check_status',
      'waiting_content',
      'revoked',
      'kiosk_unlock_title',
      'cancel',
      'unlock',
    ];
    for (final code in AppLocalizations.supportedLocales) {
      final loc = AppLocalizations(code);
      for (final k in sampleKeys) {
        final v = loc.tr(k);
        expect(v.trim().isNotEmpty, isTrue, reason: 'Empty $k for $code');
        expect(v, isNot(equals(k)), reason: 'Untranslated $k for $code');
      }
      expect(loc.isRtl, code == 'ar' || code == 'he');
    }
    expect(AppLocalizations.normalize('pt_br'), 'pt-BR');
    expect(AppLocalizations.normalize('pt_pt'), 'pt-PT');
  });

  test('WayfinderRouter produces localized instructions for all 10 new locales', () {
    const building = WayfinderBuilding(
      id: 'b-14',
      name: 'Hub',
      floors: [
        WayfinderFloor(id: 'f0', level: 0, label: '0F', widthM: 40, heightM: 30),
        WayfinderFloor(id: 'f1', level: 1, label: '1F', widthM: 40, heightM: 30),
      ],
      nodes: [
        WayfinderNode(id: 'n0', floorId: 'f0', x: 0, y: 0, kind: 'kiosk', accessible: true, label: 'Start'),
        WayfinderNode(id: 'n1', floorId: 'f1', x: 10, y: 0, kind: 'poi', accessible: true, label: 'Hall'),
      ],
      edges: [
        WayfinderEdge(id: 'e1', fromNodeId: 'n0', toNodeId: 'n1', distanceM: 12, accessible: true, bidirectional: true, kind: 'elevator'),
      ],
      pois: [
        WayfinderPoi(id: 'poi-1', nodeId: 'n1', floorId: 'f1', name: 'Hall', category: 'info'),
      ],
    );

    const expectedSubstr = <String, String>{
      'es': 'ascensor',
      'fr': 'ascenseur',
      'de': 'Aufzug',
      'pt-PT': 'Apanhe o elevador',
      'pt-BR': 'Pegue o elevador',
      'pl': 'windą',
      'ru': 'лифте',
      'zh': '乘电梯',
      'hi': 'लिफ्ट',
      'ja': 'エレベーター',
    };
    expectedSubstr.forEach((loc, token) {
      final res = WayfinderRouter.findRoute(
        building,
        fromNodeId: 'n0',
        toPoiId: 'poi-1',
        locale: loc,
      );
      expect(res.steps.first.instruction, contains(token));
    });
  });

  testWidgets('ClockWidget and WayfinderView render cleanly across new locales', (tester) async {
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() => tester.view.resetPhysicalSize());

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ClockWidget(
            clock: NtpClock(),
            locale: 'ja',
            config: const ClockConfigSpec(
              mode: 'digital',
              style: 'modern',
              format24h: true,
              showSeconds: false,
              showDate: true,
              dateFormat: 'weekday_date',
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    expect(find.byType(ClockWidget), findsOneWidget);

    const building = WayfinderBuilding(
      id: 'b-ui',
      name: 'Global Campus',
      floors: [WayfinderFloor(id: 'f0', level: 0, label: 'G', widthM: 50, heightM: 30)],
      nodes: [WayfinderNode(id: 'k', floorId: 'f0', x: 5, y: 5, kind: 'kiosk', accessible: true)],
      edges: [],
      pois: [WayfinderPoi(id: 'p1', nodeId: 'k', floorId: 'f0', name: 'Reception', category: 'info')],
    );

    await tester.pumpWidget(
      MaterialApp(
        home: WayfinderView(
          building: building,
          kioskNodeId: 'k',
          locale: 'pt-BR',
        ),
      ),
    );
    await tester.pump();
    expect(find.text('PT-BR'), findsOneWidget);
    expect(find.text('JA'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
