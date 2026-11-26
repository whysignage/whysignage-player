import 'package:material_ui/material_ui.dart';
import 'package:qr/qr.dart';

/// Renders any URI or text payload as a deterministic crisp QR code matrix.
class QrMatrixWidget extends StatelessWidget {
  final String data;
  final double size;
  final Color foregroundColor;
  final Color backgroundColor;

  const QrMatrixWidget({
    super.key,
    required this.data,
    this.size = 140,
    this.foregroundColor = Colors.black,
    this.backgroundColor = Colors.white,
  });

  @override
  Widget build(BuildContext context) {
    final code = QrCode(
      payload: QrPayload.fromString(data),
      errorCorrectLevel: QrErrorCorrectLevel.medium,
    );
    final image = QrImage(code);
    return Container(
      width: size,
      height: size,
      padding: const EdgeInsets.all(8),
      decoration: BoxDecoration(
        color: backgroundColor,
        borderRadius: BorderRadius.circular(8),
      ),
      child: CustomPaint(
        painter: _QrPainter(image: image, foregroundColor: foregroundColor),
      ),
    );
  }
}

class _QrPainter extends CustomPainter {
  final QrImage image;
  final Color foregroundColor;

  _QrPainter({required this.image, required this.foregroundColor});

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = foregroundColor
      ..style = PaintingStyle.fill;
    final count = image.moduleCount;
    final cell = size.width / count;
    for (var r = 0; r < count; r++) {
      for (var c = 0; c < count; c++) {
        if (image.isDark(r, c)) {
          canvas.drawRect(
            Rect.fromLTWH(c * cell, r * cell, cell, cell),
            paint,
          );
        }
      }
    }
  }

  @override
  bool shouldRepaint(covariant _QrPainter oldDelegate) =>
      oldDelegate.image != image || oldDelegate.foregroundColor != foregroundColor;
}
