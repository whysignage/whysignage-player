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
          final proj = viewport.computeProjection(
            constraints.maxWidth,
            constraints.maxHeight,
          );

          return Stack(
            clipBehavior: Clip.hardEdge,
            children: [
              Positioned(
                left: proj.offsetX,
                top: proj.offsetY,
                width: proj.fullWidth,
                height: proj.fullHeight,
                child: child,
              ),
            ],
          );
        },
      ),
    );
  }
}
