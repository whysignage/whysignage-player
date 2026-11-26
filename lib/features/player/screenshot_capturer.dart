import 'dart:convert';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:material_ui/material_ui.dart';

/// Captures a PNG snapshot from a RepaintBoundary key and encodes it as Base64 for remote Live Screenshot.
class ScreenshotCapturer {
  static Future<String?> captureBase64(
    GlobalKey boundaryKey, {
    double pixelRatio = 0.75,
  }) async {
    final renderObj = boundaryKey.currentContext?.findRenderObject();
    if (renderObj is! RenderRepaintBoundary) return null;
    final image = await renderObj.toImage(pixelRatio: pixelRatio);
    final byteData = await image.toByteData(format: ui.ImageByteFormat.png);
    if (byteData == null) return null;
    return base64Encode(byteData.buffer.asUint8List());
  }
}
