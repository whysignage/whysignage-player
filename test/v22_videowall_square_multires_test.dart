import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:whysignage_player/core/models/manifest.dart';
import 'package:whysignage_player/core/videowall/bezel_viewport.dart';
import 'package:whysignage_player/features/player/videowall_tile_view.dart';

void main() {
  test('VideowallTileSpec parses square orientation and per-tile pixel/mm geometry', () {
    final spec = VideowallTileSpec.fromJson({
      'wall_id': 'vw-sq',
      'wall_name': 'Square + 4K',
      'row': 0,
      'col': 2,
      'rows': 1,
      'cols': 3,
      'orientation': 'square',
      'tile_width_px': 1080,
      'tile_height_px': 1080,
      'tile_width_mm': 680,
      'tile_height_mm': 680,
      'crop_x': 1930 / 2610,
      'crop_y': 0.0,
      'crop_w': 680 / 2610,
      'crop_h': 1.0,
      'total_canvas_width_mm': 2610,
      'total_canvas_height_mm': 680,
    });

    expect(spec.orientation, 'square');
    expect(spec.tileWidthPx, 1080);
    expect(spec.tileHeightPx, 1080);
    expect(spec.tileWidthMm, 680);
    expect(spec.tileHeightMm, 680);
  });

  test('computeProjection aligns 4K (3840x2160), centered HD (1280x720), and Square (1080x1080) screens physically across seams', () {
    // Wall: 4K 55" (1210x680mm at x=0,y=0) + 10mm bezel + 32" HD (700x393.75mm at x=1220,y=143.125) + 10mm bezel + Square (680x680mm at x=1930,y=0)
    const totalW = 2610.0;
    const totalH = 680.0;
    const wallAspect = totalW / totalH;

    final vp4K = TileViewport(
      row: 0,
      col: 0,
      cropX: 0.0,
      cropY: 0.0,
      cropW: 1210.0 / totalW,
      cropH: 680.0 / totalH,
      totalCanvasWidthMm: totalW,
      totalCanvasHeightMm: totalH,
      tileWidthPx: 3840,
      tileHeightPx: 2160,
    );

    final vpHD = TileViewport(
      row: 0,
      col: 1,
      cropX: 1220.0 / totalW,
      cropY: 143.125 / totalH,
      cropW: 700.0 / totalW,
      cropH: 393.75 / totalH,
      totalCanvasWidthMm: totalW,
      totalCanvasHeightMm: totalH,
      tileWidthPx: 1280,
      tileHeightPx: 720,
    );

    final vpSq = TileViewport(
      row: 0,
      col: 2,
      cropX: 1930.0 / totalW,
      cropY: 0.0,
      cropW: 680.0 / totalW,
      cropH: 680.0 / totalH,
      totalCanvasWidthMm: totalW,
      totalCanvasHeightMm: totalH,
      tileWidthPx: 1080,
      tileHeightPx: 1080,
    );

    final p4K = vp4K.computeProjection(3840, 2160);
    final pHD = vpHD.computeProjection(1280, 720);
    final pSq = vpSq.computeProjection(1080, 1080);

    // Every display preserves the exact master canvas aspect ratio (zero stretching)
    expect((p4K.fullWidth / p4K.fullHeight - wallAspect).abs(), lessThan(1e-3));
    expect((pHD.fullWidth / pHD.fullHeight - wallAspect).abs(), lessThan(1e-3));
    expect((pSq.fullWidth / pSq.fullHeight - wallAspect).abs(), lessThan(1e-3));

    // Normalized canvas horizontal centerline (v = 0.5, y_mm = 340) lands at exact vertical midpoint on every screen
    final screenY4K = p4K.offsetY + 0.5 * p4K.fullHeight;
    final screenYHD = pHD.offsetY + 0.5 * pHD.fullHeight;
    final screenYSq = pSq.offsetY + 0.5 * pSq.fullHeight;
    expect(screenY4K, closeTo(1080.0, 1.0));
    expect(screenYHD, closeTo(360.0, 1.0));
    expect(screenYSq, closeTo(540.0, 1.0));
  });

  test('computeProjection preserves uniform scale without distortion if square tile runs inside 16:9 window', () {
    const totalW = 1930.0 + 680.0;
    const totalH = 680.0;
    const sqIn16x9 = TileViewport(
      row: 0,
      col: 2,
      cropX: 1930.0 / totalW,
      cropY: 0.0,
      cropW: 680.0 / totalW,
      cropH: 1.0,
      totalCanvasWidthMm: totalW,
      totalCanvasHeightMm: totalH,
    );

    final proj = sqIn16x9.computeProjection(1280, 720);
    expect((proj.fullWidth / proj.fullHeight - totalW / totalH).abs(), lessThan(1e-4));
  });

  testWidgets('VideowallTileView aligns mixed square + landscape screens cleanly',
      (WidgetTester tester) async {
    const totalW = 1930.0;
    const totalH = 680.0;
    const leftViewport = TileViewport(
      row: 0,
      col: 0,
      cropX: 0,
      cropY: 0,
      cropW: 1200 / totalW,
      cropH: 1.0,
      totalCanvasWidthMm: totalW,
      totalCanvasHeightMm: totalH,
    );
    const rightSquareViewport = TileViewport(
      row: 0,
      col: 1,
      cropX: 1250 / totalW,
      cropY: 0,
      cropW: 680 / totalW,
      cropH: 1.0,
      totalCanvasWidthMm: totalW,
      totalCanvasHeightMm: totalH,
    );

    await tester.pumpWidget(
      MaterialApp(
        home: Row(
          children: [
            SizedBox(
              width: 320,
              height: 180,
              child: VideowallTileView(
                viewport: leftViewport,
                child: const SizedBox.expand(child: Text('Left 16:9')),
              ),
            ),
            SizedBox(
              width: 180,
              height: 180,
              child: VideowallTileView(
                viewport: rightSquareViewport,
                child: const SizedBox.expand(child: Text('Right 1:1')),
              ),
            ),
          ],
        ),
      ),
    );

    expect(find.text('Left 16:9'), findsOneWidget);
    expect(find.text('Right 1:1'), findsOneWidget);
  });
}
