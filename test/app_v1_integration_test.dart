import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:whysignage_player/core/edge_ai/edge_plugin_sdk.dart';
import 'package:whysignage_player/core/videowall/bezel_viewport.dart';
import 'package:whysignage_player/core/wayfinder/wayfinder_models.dart';
import 'package:whysignage_player/features/player/interactive_controller.dart';
import 'package:whysignage_player/features/player/videowall_tile_view.dart';
import 'package:whysignage_player/features/wayfinder/wayfinder_view.dart';

void main() {
  testWidgets(
      'InteractiveController opens and closes WayfinderView overlay and routes Edge AI voice intents inside VideowallTileView',
      (WidgetTester tester) async {
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() => tester.view.resetPhysicalSize());

    final ctrl = InteractiveController(defaultLocale: 'it');
    final voiceRouter = LocalVoiceIntentRouter(ctrl);
    const layout = VideowallLayout(
      id: 'vw-int',
      name: 'Wall 1x2',
      rows: 1,
      cols: 2,
      screenWidthMm: 1000,
      screenHeightMm: 600,
    );
    final viewport = TileViewport.compute(layout, 0, 0);
    const building = WayfinderBuilding(
      id: 'bldg-hq',
      name: 'Sede v1.0.0',
      floors: [
        WayfinderFloor(
            id: 'f0', level: 0, label: 'Piano Terra', widthM: 60, heightM: 40),
      ],
      nodes: [
        WayfinderNode(
            id: 'kiosk',
            floorId: 'f0',
            x: 10,
            y: 20,
            kind: 'kiosk',
            accessible: true,
            label: 'Ingresso'),
      ],
      edges: [],
      pois: [
        WayfinderPoi(
          id: 'p1',
          nodeId: 'kiosk',
          floorId: 'f0',
          name: 'Reception',
          category: 'info',
        ),
      ],
    );

    await tester.pumpWidget(
      MaterialApp(
        home: ListenableBuilder(
          listenable: ctrl,
          builder: (context, _) => Stack(
            children: [
              VideowallTileView(
                viewport: viewport,
                child: const Text('Stage Root'),
              ),
              if (ctrl.activeWayfinderBuildingId != null)
                Positioned.fill(
                  child: WayfinderView(
                    building: building,
                    kioskNodeId: 'kiosk',
                    onClose: ctrl.closeWayfinder,
                  ),
                ),
            ],
          ),
        ),
      ),
    );

    expect(find.byType(WayfinderView), findsNothing);
    expect(
      voiceRouter.routeIntent('wayfinder:bldg-hq', allowedActions: ['wayfinder.open']),
      isTrue,
    );
    await tester.pumpAndSettle();

    expect(find.byType(WayfinderView), findsOneWidget);
    expect(find.text('Sede v1.0.0'), findsOneWidget);

    await tester.tap(find.byIcon(Icons.close));
    await tester.pumpAndSettle();
    expect(find.byType(WayfinderView), findsNothing);
    ctrl.dispose();
  });
}
