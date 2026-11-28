import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:whysignage_player/core/edge_ai/edge_plugin_sdk.dart';
import 'package:whysignage_player/features/player/interactive_controller.dart';
import 'package:whysignage_player/features/player/zone_player.dart';

void main() {
  group('v2.8 PDF auto-advance & interactive touch controls', () {
    test('computePdfAutoAdvanceSeconds computes expected bounds', () {
      expect(
        computePdfAutoAdvanceSeconds(itemDurationMs: 20000, pageCount: 1, infinite: false),
        isNull,
      );
      expect(
        computePdfAutoAdvanceSeconds(itemDurationMs: 20000, pageCount: 4, infinite: false),
        equals(5),
      );
      expect(
        computePdfAutoAdvanceSeconds(itemDurationMs: 10000, pageCount: 10, infinite: false),
        equals(2),
      );
      expect(
        computePdfAutoAdvanceSeconds(itemDurationMs: 120000, pageCount: 2, infinite: false),
        equals(30),
      );
      expect(
        computePdfAutoAdvanceSeconds(itemDurationMs: 0, pageCount: 5, infinite: true),
        equals(5),
      );
    });

    testWidgets('PdfControlsOverlay renders page indicator and dispatches prev/next callbacks', (
      tester,
    ) async {
      var prevTarget = -1;
      var nextTarget = -1;

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: PdfControlsOverlay(
              currentPage: 2,
              pageCount: 5,
              onPrev: (p) => prevTarget = p,
              onNext: (p) => nextTarget = p,
            ),
          ),
        ),
      );

      expect(find.text('Pagina 2 / 5'), findsOneWidget);
      await tester.tap(find.byTooltip('Pagina precedente'));
      await tester.tap(find.byTooltip('Pagina successiva'));
      expect(prevTarget, equals(1));
      expect(nextTarget, equals(3));

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: PdfControlsOverlay(
              currentPage: 1,
              pageCount: 5,
              onPrev: (_) {},
              onNext: (_) {},
            ),
          ),
        ),
      );
      final prevBtn = tester.widget<IconButton>(
        find.widgetWithIcon(IconButton, Icons.chevron_left),
      );
      expect(prevBtn.onPressed, isNull);

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: PdfControlsOverlay(
              currentPage: 5,
              pageCount: 5,
              onPrev: (_) {},
              onNext: (_) {},
            ),
          ),
        ),
      );
      final nextBtn = tester.widget<IconButton>(
        find.widgetWithIcon(IconButton, Icons.chevron_right),
      );
      expect(nextBtn.onPressed, isNull);
    });
  });

  group('v2.8 Edge AI reactive bridge', () {
    test('routes voice intents respecting zone allowlist and handles presence', () {
      final ctrl = InteractiveController(defaultLocale: 'it', inactivityTimeoutSec: 0);
      addTearDown(ctrl.dispose);

      final localeRes = EdgeAiReactiveBridge.handleEvent(
        AnonymousEdgeEvent(
          deviceId: 'dev-1',
          zoneId: 'main',
          sensorKind: EdgeSensorKind.voiceLocal,
          intent: 'locale:en',
          occurredAtUtc: DateTime.utc(2026, 11, 28, 19),
        ),
        controller: ctrl,
        allowedActions: const ['locale.set'],
      );
      expect(localeRes, isTrue);
      expect(ctrl.activeLocale, equals('en'));

      final wfRes = EdgeAiReactiveBridge.handleEvent(
        AnonymousEdgeEvent(
          deviceId: 'dev-1',
          zoneId: 'main',
          sensorKind: EdgeSensorKind.voiceLocal,
          intent: 'wayfinder:hq:restroom',
          occurredAtUtc: DateTime.utc(2026, 11, 28, 19),
        ),
        controller: ctrl,
        allowedActions: const ['wayfinder.open'],
      );
      expect(wfRes, isTrue);
      expect(ctrl.activeWayfinderBuildingId, equals('hq'));
      expect(ctrl.activeWayfinderDestId, equals('restroom'));

      final blockedRes = EdgeAiReactiveBridge.handleEvent(
        AnonymousEdgeEvent(
          deviceId: 'dev-1',
          zoneId: 'main',
          sensorKind: EdgeSensorKind.voiceLocal,
          intent: 'locale:fr',
          occurredAtUtc: DateTime.utc(2026, 11, 28, 19),
        ),
        controller: ctrl,
        allowedActions: const ['playlist.switch'],
      );
      expect(blockedRes, isFalse);
      expect(ctrl.activeLocale, equals('en'));

      final presenceRes = EdgeAiReactiveBridge.handleEvent(
        AnonymousEdgeEvent(
          deviceId: 'dev-1',
          zoneId: 'main',
          sensorKind: EdgeSensorKind.proximity,
          occupancyCount: 2,
          occurredAtUtc: DateTime.utc(2026, 11, 28, 19),
        ),
        controller: ctrl,
        allowedActions: const [],
      );
      expect(presenceRes, isTrue);
    });
  });
}
