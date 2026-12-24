import 'dart:convert';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

/// Captures a PNG snapshot from a RepaintBoundary key and encodes it as Base64 for remote Live Screenshot.
///
/// On macOS, native `WKWebView` platform views render in AppKit subviews outside
/// Flutter's `RenderRepaintBoundary` rasterizer (producing a black/empty region).
/// When running on macOS, `ScreenshotCapturer` sends the already-captured Flutter
/// boundary PNG and its logical bounds in the Flutter root coordinate space to
/// `whysignage/window_control` (`compositeWebViewSnapshots`), which snapshots only
/// visible descendant `WKWebView` instances inside the player's Flutter view and
/// composites them with clipping and scale alignment—never capturing outside the
/// player boundary or other apps/windows.
class ScreenshotCapturer {
  static const MethodChannel _defaultChannel =
      MethodChannel('whysignage/window_control');

  /// Test seam for overriding the MethodChannel used for macOS WKWebView compositing.
  @visibleForTesting
  static MethodChannel? debugChannelOverride;

  /// Test seam for forcing or disabling macOS native WebView compositing in tests.
  @visibleForTesting
  static bool? debugIsMacOSOverride;

  static bool get _shouldCompositeMacOSWebViews =>
      debugIsMacOSOverride ??
      (!kIsWeb && defaultTargetPlatform == TargetPlatform.macOS);

  /// Computes the axis-aligned bounding rectangle of [boundary] in the root
  /// [RenderObject] logical coordinate space (top-left origin, logical points).
  @visibleForTesting
  static Rect? computeBoundaryRectInRoot(RenderRepaintBoundary boundary) {
    if (!boundary.attached || !boundary.hasSize) return null;
    final size = boundary.size;
    if (size.width <= 0 || size.height <= 0) return null;
    final transform = boundary.getTransformTo(null);
    final rect = MatrixUtils.transformRect(
      transform,
      Offset.zero & size,
    );
    if (!rect.left.isFinite ||
        !rect.top.isFinite ||
        !rect.width.isFinite ||
        !rect.height.isFinite ||
        rect.width <= 0 ||
        rect.height <= 0) {
      return null;
    }
    return rect;
  }

  static Future<Uint8List?> capturePngBytes(
    GlobalKey boundaryKey, {
    double pixelRatio = 0.75,
  }) async {
    final renderObj = boundaryKey.currentContext?.findRenderObject();
    if (renderObj is! RenderRepaintBoundary) return null;
    final ui.Image image = await renderObj.toImage(pixelRatio: pixelRatio);
    ByteData? byteData;
    try {
      byteData = await image.toByteData(format: ui.ImageByteFormat.png);
    } finally {
      image.dispose();
    }
    if (byteData == null) return null;
    final basePng = Uint8List.sublistView(byteData);
    if (!_shouldCompositeMacOSWebViews) {
      return basePng;
    }
    final boundaryRect = computeBoundaryRectInRoot(renderObj);
    if (boundaryRect == null) {
      return basePng;
    }
    final channel = debugChannelOverride ?? _defaultChannel;
    try {
      final composited = await channel.invokeMethod<Uint8List>(
        'compositeWebViewSnapshots',
        <String, Object>{
          'flutter_png': basePng,
          'pixel_ratio': pixelRatio,
          'boundary_rect': <String, double>{
            'x': boundaryRect.left,
            'y': boundaryRect.top,
            'width': boundaryRect.width,
            'height': boundaryRect.height,
          },
        },
      );
      if (composited != null && composited.isNotEmpty) {
        return composited;
      }
    } on MissingPluginException {
      return basePng;
    } on PlatformException {
      return basePng;
    } catch (_) {
      return basePng;
    }
    return basePng;
  }

  static Future<String?> captureBase64(
    GlobalKey boundaryKey, {
    double pixelRatio = 0.75,
  }) async {
    final pngBytes = await capturePngBytes(
      boundaryKey,
      pixelRatio: pixelRatio,
    );
    if (pngBytes == null || pngBytes.isEmpty) return null;
    return base64Encode(pngBytes);
  }
}
