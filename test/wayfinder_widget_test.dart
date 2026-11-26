import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:whysignage_player/core/wayfinder/wayfinder_models.dart';
import 'package:whysignage_player/features/wayfinder/qr_matrix_widget.dart';
import 'package:whysignage_player/features/wayfinder/wayfinder_view.dart';

void main() {
  testWidgets('renders WayfinderView, QR matrix handoff, and switches to accessible route',
      (WidgetTester tester) async {
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() => tester.view.resetPhysicalSize());

    const building = WayfinderBuilding(
      id: 'bldg-hq',
      name: 'Campus Milano',
      defaultLocale: 'it',
      floors: [
        WayfinderFloor(
            id: 'f0', level: 0, label: 'Piano Terra', widthM: 60, heightM: 40),
        WayfinderFloor(
            id: 'f1', level: 1, label: 'Primo Piano', widthM: 60, heightM: 40),
      ],
      nodes: [
        WayfinderNode(
            id: 'kiosk',
            floorId: 'f0',
            x: 5,
            y: 20,
            kind: 'kiosk',
            accessible: true,
            label: 'Ingresso'),
        WayfinderNode(
            id: 'stairs0',
            floorId: 'f0',
            x: 20,
            y: 10,
            kind: 'stairs',
            accessible: false),
        WayfinderNode(
            id: 'stairs1',
            floorId: 'f1',
            x: 20,
            y: 10,
            kind: 'stairs',
            accessible: false),
        WayfinderNode(
            id: 'elev0',
            floorId: 'f0',
            x: 20,
            y: 30,
            kind: 'elevator',
            accessible: true),
        WayfinderNode(
            id: 'elev1',
            floorId: 'f1',
            x: 20,
            y: 30,
            kind: 'elevator',
            accessible: true),
        WayfinderNode(
            id: 'sala',
            floorId: 'f1',
            x: 45,
            y: 20,
            kind: 'poi',
            accessible: true,
            label: 'Sala A'),
      ],
      edges: [
        WayfinderEdge(
            id: 'e1',
            fromNodeId: 'kiosk',
            toNodeId: 'stairs0',
            distanceM: 12,
            accessible: true,
            bidirectional: true,
            kind: 'walk'),
        WayfinderEdge(
            id: 'e2',
            fromNodeId: 'stairs0',
            toNodeId: 'stairs1',
            distanceM: 4,
            accessible: false,
            bidirectional: true,
            kind: 'stairs'),
        WayfinderEdge(
            id: 'e3',
            fromNodeId: 'stairs1',
            toNodeId: 'sala',
            distanceM: 14,
            accessible: true,
            bidirectional: true,
            kind: 'walk'),
        WayfinderEdge(
            id: 'e4',
            fromNodeId: 'kiosk',
            toNodeId: 'elev0',
            distanceM: 20,
            accessible: true,
            bidirectional: true,
            kind: 'walk'),
        WayfinderEdge(
            id: 'e5',
            fromNodeId: 'elev0',
            toNodeId: 'elev1',
            distanceM: 4,
            accessible: true,
            bidirectional: true,
            kind: 'elevator'),
        WayfinderEdge(
            id: 'e6',
            fromNodeId: 'elev1',
            toNodeId: 'sala',
            distanceM: 25,
            accessible: true,
            bidirectional: true,
            kind: 'walk'),
      ],
      pois: [
        WayfinderPoi(
          id: 'poi-sala',
          nodeId: 'sala',
          floorId: 'f1',
          name: 'Sala Riunioni A',
          category: 'meeting',
        ),
      ],
    );

    await tester.pumpWidget(
      const MaterialApp(
        home: WayfinderView(
          building: building,
          kioskNodeId: 'kiosk',
          pwaBaseUrl: 'https://signage.local',
        ),
      ),
    );

    expect(find.text('Campus Milano'), findsOneWidget);
    expect(find.text('Sala Riunioni A'), findsOneWidget);
    expect(find.byType(QrMatrixWidget), findsOneWidget);
    expect(find.textContaining('30.0m'), findsOneWidget);

    await tester.tap(find.text('Percorso Accessibile PMR'));
    await tester.pumpAndSettle();
    expect(find.textContaining('49.0m'), findsOneWidget);
  });
}
