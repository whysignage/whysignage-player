import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';

import '../../core/models/manifest.dart';

/// Pure chroma-key alpha calculator matching [shaders/chroma_key.frag] and Web preview canvas.
double computeChromaKeyAlpha({
  required int r,
  required int g,
  required int b,
  required int keyR,
  required int keyG,
  required int keyB,
  required double tolerance,
  required double softness,
}) {
  final nr = r / 255.0;
  final ng = g / 255.0;
  final nb = b / 255.0;
  final kr = keyR / 255.0;
  final kg = keyG / 255.0;
  final kb = keyB / 255.0;

  final pixCb = -0.1146 * nr - 0.3854 * ng + 0.5000 * nb;
  final pixCr = 0.5000 * nr - 0.4542 * ng - 0.0458 * nb;
  final keyCb = -0.1146 * kr - 0.3854 * kg + 0.5000 * kb;
  final keyCr = 0.5000 * kr - 0.4542 * kg - 0.0458 * kb;

  final keySat = math.sqrt(keyCb * keyCb + keyCr * keyCr);
  final dCb = pixCb - keyCb;
  final dCr = pixCr - keyCr;
  final chromaDist = math.sqrt(dCb * dCb + dCr * dCr);

  final dr = nr - kr;
  final dg = ng - kg;
  final db = nb - kb;
  final rgbDist = math.sqrt(dr * dr + dg * dg + db * db) / 1.7320508;

  double smoothstep(double edge0, double edge1, double x) {
    final t = ((x - edge0) / (edge1 - edge0)).clamp(0.0, 1.0);
    return t * t * (3.0 - 2.0 * t);
  }

  final satWeight = smoothstep(0.02, 0.12, keySat);
  final dist = rgbDist * (1.0 - satWeight) + (chromaDist * 1.45) * satWeight;
  final tol = tolerance.clamp(0.0, 1.0);
  final soft = math.max(0.001, softness.clamp(0.0, 0.5));
  return smoothstep(tol, tol + soft, dist);
}

/// Applies GPU GLSL FragmentShader chroma-keying on Impeller (both images and videos)
/// with CPU pixel-buffer fallback for Skia image rendering.
class ChromaKeyFilter extends StatefulWidget {
  final ChromaKeySpec? chromaKey;
  final File? imageFile;
  final BoxFit fit;
  final Widget child;

  const ChromaKeyFilter({
    super.key,
    required this.chromaKey,
    this.imageFile,
    this.fit = BoxFit.cover,
    required this.child,
  });

  @override
  State<ChromaKeyFilter> createState() => _ChromaKeyFilterState();
}

class _ChromaKeyFilterState extends State<ChromaKeyFilter> {
  static Future<ui.FragmentProgram>? _programFuture;

  ui.FragmentShader? _shader;
  ui.Image? _fallbackImage;
  bool _shaderUnavailable = false;

  @override
  void initState() {
    super.initState();
    _syncFilter();
  }

  @override
  void didUpdateWidget(covariant ChromaKeyFilter oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.chromaKey != widget.chromaKey ||
        oldWidget.imageFile?.path != widget.imageFile?.path) {
      _syncFilter();
    }
  }

  @override
  void dispose() {
    _shader?.dispose();
    _fallbackImage?.dispose();
    super.dispose();
  }

  void _syncFilter() {
    final ck = widget.chromaKey;
    if (ck == null || !ck.enabled) {
      _fallbackImage?.dispose();
      _fallbackImage = null;
      return;
    }

    if (ui.ImageFilter.isShaderFilterSupported && !_shaderUnavailable) {
      unawaited(_ensureShader(ck));
    } else if (widget.imageFile != null) {
      unawaited(_processFallbackImage(widget.imageFile!, ck));
    }
  }

  Future<void> _ensureShader(ChromaKeySpec ck) async {
    try {
      _programFuture ??= ui.FragmentProgram.fromAsset('shaders/chroma_key.frag');
      final program = await _programFuture!;
      if (!mounted) return;
      final shader = program.fragmentShader();
      final color = ck.parsedColor;
      shader.setFloat(2, color.r);
      shader.setFloat(3, color.g);
      shader.setFloat(4, color.b);
      shader.setFloat(5, ck.tolerance.clamp(0.0, 1.0));
      shader.setFloat(6, ck.softness.clamp(0.0, 0.5));
      setState(() {
        _shader?.dispose();
        _shader = shader;
      });
    } catch (_) {
      _shaderUnavailable = true;
      if (widget.imageFile != null && mounted) {
        unawaited(_processFallbackImage(widget.imageFile!, ck));
      }
    }
  }

  Future<void> _processFallbackImage(File file, ChromaKeySpec ck) async {
    try {
      final bytes = await file.readAsBytes();
      final codec = await ui.instantiateImageCodec(bytes);
      final frame = await codec.getNextFrame();
      final src = frame.image;
      final byteData = await src.toByteData(format: ui.ImageByteFormat.rawRgba);
      if (byteData == null) return;
      final pixels = Uint8List.fromList(byteData.buffer.asUint8List());
      final c = ck.parsedColor;
      final keyR = (c.r * 255).round();
      final keyG = (c.g * 255).round();
      final keyB = (c.b * 255).round();

      for (var i = 0; i < pixels.length; i += 4) {
        final origA = pixels[i + 3];
        if (origA == 0) continue;
        final alphaMask = computeChromaKeyAlpha(
          r: pixels[i],
          g: pixels[i + 1],
          b: pixels[i + 2],
          keyR: keyR,
          keyG: keyG,
          keyB: keyB,
          tolerance: ck.tolerance,
          softness: ck.softness,
        );
        pixels[i + 3] = (origA * alphaMask).round().clamp(0, 255);
      }

      final completer = Completer<ui.Image>();
      ui.decodeImageFromPixels(
        pixels,
        src.width,
        src.height,
        ui.PixelFormat.rgba8888,
        (img) => completer.complete(img),
      );
      final outImg = await completer.future;
      src.dispose();
      if (!mounted) {
        outImg.dispose();
        return;
      }
      setState(() {
        _fallbackImage?.dispose();
        _fallbackImage = outImg;
      });
    } catch (_) {
      // Retain unfiltered child on decode failure
    }
  }

  @override
  Widget build(BuildContext context) {
    final ck = widget.chromaKey;
    if (ck == null || !ck.enabled) {
      return widget.child;
    }

    final shader = _shader;
    if (shader != null && ui.ImageFilter.isShaderFilterSupported && !_shaderUnavailable) {
      final color = ck.parsedColor;
      shader.setFloat(2, color.r);
      shader.setFloat(3, color.g);
      shader.setFloat(4, color.b);
      shader.setFloat(5, ck.tolerance.clamp(0.0, 1.0));
      shader.setFloat(6, ck.softness.clamp(0.0, 0.5));
      return ImageFiltered(
        imageFilter: ui.ImageFilter.shader(shader),
        child: widget.child,
      );
    }

    if (_fallbackImage != null) {
      return RawImage(
        image: _fallbackImage,
        fit: widget.fit,
        width: double.infinity,
        height: double.infinity,
      );
    }

    return widget.child;
  }
}
