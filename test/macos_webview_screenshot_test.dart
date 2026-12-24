import 'dart:convert';

import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:whysignage_player/features/player/screenshot_capturer.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const testChannel = MethodChannel(
    'whysignage/window_control_screenshot_test',
  );

  tearDown(() {
    ScreenshotCapturer.debugChannelOverride = null;
    ScreenshotCapturer.debugIsMacOSOverride = null;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(testChannel, null);
  });

  testWidgets(
    'ScreenshotCapturer invokes macOS WKWebView compositor with exact player boundary rect and pixelRatio',
    (tester) async {
      final boundaryKey = GlobalKey();
      MethodCall? recordedCall;
      final syntheticMergedPng = Uint8List.fromList(<int>[
        0x89,
        0x50,
        0x4E,
        0x47,
        0x0D,
        0x0A,
        0x1A,
        0x0A,
        0xAA,
        0xBB,
      ]);

      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(testChannel, (call) async {
            recordedCall = call;
            return syntheticMergedPng;
          });

      ScreenshotCapturer.debugChannelOverride = testChannel;
      ScreenshotCapturer.debugIsMacOSOverride = true;

      await tester.pumpWidget(
        Directionality(
          textDirection: TextDirection.ltr,
          child: Align(
            alignment: Alignment.topLeft,
            child: Padding(
              padding: const EdgeInsets.only(left: 24, top: 36),
              child: SizedBox(
                width: 320,
                height: 180,
                child: RepaintBoundary(
                  key: boundaryKey,
                  child: const ColoredBox(color: Color(0xFF1E293B)),
                ),
              ),
            ),
          ),
        ),
      );

      final renderObj =
          boundaryKey.currentContext!.findRenderObject()!
              as RenderRepaintBoundary;
      final rect = ScreenshotCapturer.computeBoundaryRectInRoot(renderObj);
      expect(rect, equals(const Rect.fromLTWH(24, 36, 320, 180)));

      final b64 = await tester.runAsync(
        () => ScreenshotCapturer.captureBase64(boundaryKey, pixelRatio: 0.75),
      );

      expect(b64, equals(base64Encode(syntheticMergedPng)));
      expect(recordedCall, isNotNull);
      expect(recordedCall!.method, equals('compositeWebViewSnapshots'));

      final args = Map<String, Object?>.from(recordedCall!.arguments as Map);
      expect(args['pixel_ratio'], equals(0.75));
      final basePng = args['flutter_png'] as Uint8List;
      expect(
        basePng.sublist(0, 8),
        equals(<int>[0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]),
      );

      final rectMap = Map<String, Object?>.from(args['boundary_rect'] as Map);
      expect(rectMap['x'], equals(24.0));
      expect(rectMap['y'], equals(36.0));
      expect(rectMap['width'], equals(320.0));
      expect(rectMap['height'], equals(180.0));
    },
  );

  testWidgets(
    'ScreenshotCapturer falls back cleanly to Flutter boundary PNG when non-macOS or channel unavailable',
    (tester) async {
      final boundaryKey = GlobalKey();
      int channelCalls = 0;

      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(testChannel, (call) async {
            channelCalls++;
            throw PlatformException(code: 'ERR', message: 'simulated failure');
          });

      await tester.pumpWidget(
        Directionality(
          textDirection: TextDirection.ltr,
          child: SizedBox(
            width: 120,
            height: 80,
            child: RepaintBoundary(
              key: boundaryKey,
              child: const ColoredBox(color: Color(0xFF0F172A)),
            ),
          ),
        ),
      );

      // Non-macOS does not invoke native compositing channel.
      ScreenshotCapturer.debugChannelOverride = testChannel;
      ScreenshotCapturer.debugIsMacOSOverride = false;
      final nonMacB64 = await tester.runAsync(
        () => ScreenshotCapturer.captureBase64(boundaryKey, pixelRatio: 0.5),
      );
      expect(nonMacB64, isNotNull);
      expect(channelCalls, equals(0));
      final nonMacBytes = base64Decode(nonMacB64!);
      expect(
        nonMacBytes.sublist(0, 8),
        equals(<int>[0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]),
      );

      // macOS falls back to the Flutter RepaintBoundary PNG if channel throws or returns null.
      ScreenshotCapturer.debugIsMacOSOverride = true;
      final fallbackB64 = await tester.runAsync(
        () => ScreenshotCapturer.captureBase64(boundaryKey, pixelRatio: 0.5),
      );
      expect(channelCalls, equals(1));
      expect(fallbackB64, isNotNull);
      expect(
        base64Decode(fallbackB64!).sublist(0, 8),
        equals(<int>[0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]),
      );
    },
  );
}
