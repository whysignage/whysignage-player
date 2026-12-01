import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:whysignage_player/core/videowall/bezel_viewport.dart';
import 'package:whysignage_player/features/player/videowall_tile_view.dart';

void main() {
  test('TileViewport.compute computes bezel gaps with exact Go pkg/videowall parity',
      () {
    const layout = VideowallLayout(
      id: 'vw-1',
      name: '2x2 LCD Wall',
      rows: 2,
      cols: 2,
      screenWidthMm: 1000,
      screenHeightMm: 500,
      bezelLeftMm: 5,
      bezelRightMm: 5,
      bezelTopMm: 5,
      bezelBottomMm: 5,
    );

    final t00 = TileViewport.compute(layout, 0, 0);
    final t01 = TileViewport.compute(layout, 0, 1);

    expect(t00.totalCanvasWidthMm, 2010);
    expect(t00.totalCanvasHeightMm, 1010);
    expect(t00.cropX, 0.0);
    expect(t00.cropX + t00.cropW, lessThan(t01.cropX));
  });

  testWidgets('VideowallTileView renders clipped tile child smoothly',
      (WidgetTester tester) async {
    const layout = VideowallLayout(
      id: 'vw-seamless',
      name: '2x2 Seamless',
      rows: 2,
      cols: 2,
      screenWidthMm: 1000,
      screenHeightMm: 500,
    );
    final viewport = TileViewport.compute(layout, 1, 1);

    await tester.pumpWidget(
      MaterialApp(
        home: SizedBox(
          width: 400,
          height: 200,
          child: VideowallTileView(
            viewport: viewport,
            child: const DecoratedBox(
              decoration: BoxDecoration(color: Color(0xFF0EA5E9)),
              child: Text('Master Canvas'),
            ),
          ),
        ),
      ),
    );

    expect(find.byType(VideowallTileView), findsOneWidget);
    expect(find.text('Master Canvas'), findsOneWidget);
  });
}
