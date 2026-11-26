import 'package:flutter_test/flutter_test.dart';
import 'package:whysignage_player/core/wayfinder/astar_router.dart';
import 'package:whysignage_player/core/wayfinder/wayfinder_models.dart';

WayfinderBuilding _sampleBuilding() => const WayfinderBuilding(
      id: 'bldg-hq',
      name: 'Sede Centrale',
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
          x: 0,
          y: 0,
          kind: 'kiosk',
          accessible: true,
          label: 'Reception',
        ),
        WayfinderNode(
          id: 'stairs0',
          floorId: 'f0',
          x: 10,
          y: 0,
          kind: 'stairs',
          accessible: false,
        ),
        WayfinderNode(
          id: 'stairs1',
          floorId: 'f1',
          x: 10,
          y: 0,
          kind: 'stairs',
          accessible: false,
        ),
        WayfinderNode(
          id: 'elev0',
          floorId: 'f0',
          x: 10,
          y: 20,
          kind: 'elevator',
          accessible: true,
        ),
        WayfinderNode(
          id: 'elev1',
          floorId: 'f1',
          x: 10,
          y: 20,
          kind: 'elevator',
          accessible: true,
        ),
        WayfinderNode(
          id: 'room',
          floorId: 'f1',
          x: 25,
          y: 0,
          kind: 'poi',
          accessible: true,
          label: 'Auditorium',
        ),
      ],
      edges: [
        WayfinderEdge(
          id: 'e1',
          fromNodeId: 'kiosk',
          toNodeId: 'stairs0',
          distanceM: 10,
          accessible: true,
          bidirectional: true,
          kind: 'walk',
        ),
        WayfinderEdge(
          id: 'e2',
          fromNodeId: 'stairs0',
          toNodeId: 'stairs1',
          distanceM: 4,
          accessible: false,
          bidirectional: true,
          kind: 'stairs',
        ),
        WayfinderEdge(
          id: 'e3',
          fromNodeId: 'stairs1',
          toNodeId: 'room',
          distanceM: 15,
          accessible: true,
          bidirectional: true,
          kind: 'walk',
        ),
        WayfinderEdge(
          id: 'e4',
          fromNodeId: 'kiosk',
          toNodeId: 'elev0',
          distanceM: 22,
          accessible: true,
          bidirectional: true,
          kind: 'walk',
        ),
        WayfinderEdge(
          id: 'e5',
          fromNodeId: 'elev0',
          toNodeId: 'elev1',
          distanceM: 4,
          accessible: true,
          bidirectional: true,
          kind: 'elevator',
        ),
        WayfinderEdge(
          id: 'e6',
          fromNodeId: 'elev1',
          toNodeId: 'room',
          distanceM: 25,
          accessible: true,
          bidirectional: true,
          kind: 'walk',
        ),
      ],
      pois: [
        WayfinderPoi(
          id: 'poi-auditorium',
          nodeId: 'room',
          floorId: 'f1',
          name: 'Auditorium',
          category: 'event',
        ),
      ],
    );

void main() {
  test('A* routes via shortest stairs path and avoids stairs in accessibleOnly mode',
      () {
    final b = _sampleBuilding();

    final shortest = WayfinderRouter.findRoute(
      b,
      fromNodeId: 'kiosk',
      toPoiId: 'poi-auditorium',
      locale: 'it',
    );
    expect(shortest.totalDistanceM, 29.0);
    expect(shortest.floorsTraversed, ['f0', 'f1']);

    final accessible = WayfinderRouter.findRoute(
      b,
      fromNodeId: 'kiosk',
      toPoiId: 'poi-auditorium',
      accessibleOnly: true,
      locale: 'en',
    );
    expect(accessible.totalDistanceM, 51.0);
    expect(accessible.nodeIds.contains('elev0'), isTrue);
    expect(accessible.nodeIds.contains('stairs0'), isFalse);
    expect(accessible.steps[1].instruction, contains('elevator'));
  });

  test('throws WayfinderRouteException on missing endpoint', () {
    final b = _sampleBuilding();
    expect(
      () => WayfinderRouter.findRoute(b, fromNodeId: 'unknown', toNodeId: 'room'),
      throwsA(isA<WayfinderRouteException>()),
    );
  });
}
