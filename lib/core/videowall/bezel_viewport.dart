class VideowallLayout {
  final String id;
  final String name;
  final int rows;
  final int cols;
  final double screenWidthMm;
  final double screenHeightMm;
  final double bezelTopMm;
  final double bezelBottomMm;
  final double bezelLeftMm;
  final double bezelRightMm;

  const VideowallLayout({
    required this.id,
    required this.name,
    required this.rows,
    required this.cols,
    required this.screenWidthMm,
    required this.screenHeightMm,
    this.bezelTopMm = 0,
    this.bezelBottomMm = 0,
    this.bezelLeftMm = 0,
    this.bezelRightMm = 0,
  });

  factory VideowallLayout.fromJson(Map<String, dynamic> json) =>
      VideowallLayout(
        id: json['id'] as String? ?? '',
        name: json['name'] as String? ?? '',
        rows: (json['rows'] as num?)?.toInt() ?? 1,
        cols: (json['cols'] as num?)?.toInt() ?? 1,
        screenWidthMm: (json['screen_width_mm'] as num?)?.toDouble() ?? 1200,
        screenHeightMm: (json['screen_height_mm'] as num?)?.toDouble() ?? 680,
        bezelTopMm: (json['bezel_top_mm'] as num?)?.toDouble() ?? 0,
        bezelBottomMm: (json['bezel_bottom_mm'] as num?)?.toDouble() ?? 0,
        bezelLeftMm: (json['bezel_left_mm'] as num?)?.toDouble() ?? 0,
        bezelRightMm: (json['bezel_right_mm'] as num?)?.toDouble() ?? 0,
      );
}

/// Bezel-compensated normalized [0..1] viewport mirroring whysignage-core/pkg/videowall.
class TileViewport {
  final int row;
  final int col;
  final double cropX;
  final double cropY;
  final double cropW;
  final double cropH;
  final double totalCanvasWidthMm;
  final double totalCanvasHeightMm;

  const TileViewport({
    required this.row,
    required this.col,
    required this.cropX,
    required this.cropY,
    required this.cropW,
    required this.cropH,
    required this.totalCanvasWidthMm,
    required this.totalCanvasHeightMm,
  });

  static double _round6(double v) => (v * 1e6).round() / 1e6;

  static TileViewport compute(VideowallLayout layout, int row, int col) {
    if (layout.rows <= 0 || layout.cols <= 0) {
      throw ArgumentError('rows and cols must be > 0');
    }
    if (row < 0 || row >= layout.rows || col < 0 || col >= layout.cols) {
      throw RangeError('tile ($row, $col) out of bounds');
    }
    if (layout.screenWidthMm <= 0 || layout.screenHeightMm <= 0) {
      throw ArgumentError('screen physical dimensions must be > 0');
    }

    final hGap = layout.bezelLeftMm + layout.bezelRightMm;
    final vGap = layout.bezelTopMm + layout.bezelBottomMm;

    final totalW =
        layout.cols * layout.screenWidthMm + (layout.cols - 1) * hGap;
    final totalH =
        layout.rows * layout.screenHeightMm + (layout.rows - 1) * vGap;

    final offsetX = col * (layout.screenWidthMm + hGap);
    final offsetY = row * (layout.screenHeightMm + vGap);

    return TileViewport(
      row: row,
      col: col,
      cropX: _round6(offsetX / totalW),
      cropY: _round6(offsetY / totalH),
      cropW: _round6(layout.screenWidthMm / totalW),
      cropH: _round6(layout.screenHeightMm / totalH),
      totalCanvasWidthMm: _round6(totalW),
      totalCanvasHeightMm: _round6(totalH),
    );
  }
}
