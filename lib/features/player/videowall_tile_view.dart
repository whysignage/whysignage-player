import 'package:material_ui/material_ui.dart';

import '../../core/videowall/bezel_viewport.dart';

/// Clips and translates a synchronized master canvas so this screen renders only its bezel-compensated tile.
class VideowallTileView extends StatelessWidget {
  final TileViewport viewport;
  final Widget child;

  const VideowallTileView({
    super.key,
    required this.viewport,
    required this.child,
  });

  @override
  Widget build(BuildContext context) {
    return ClipRect(
      child: LayoutBuilder(
        builder: (context, constraints) {
          final tileW = constraints.maxWidth;
          final tileH = constraints.maxHeight;
          final fullW = tileW / viewport.cropW;
          final fullH = tileH / viewport.cropH;
          final dx = -viewport.cropX * fullW;
          final dy = -viewport.cropY * fullH;

          return Stack(
            clipBehavior: Clip.hardEdge,
            children: [
              Positioned(
                left: dx,
                top: dy,
                width: fullW,
                height: fullH,
                child: child,
              ),
            ],
          );
        },
      ),
    );
  }
}
