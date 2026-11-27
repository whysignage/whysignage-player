import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import '../crypto/signage_crypto.dart';
import '../models/manifest.dart';

/// Verifies a plaintext Kiosk unlock password against a signed manifest's
/// salted SHA-256 hash (`sha256$<saltHex>$<digestHex>`).
bool verifyKioskUnlockPassword(String password, String storedHash) {
  final parts = storedHash.trim().split('\$');
  if (parts.length != 3 ||
      parts[0] != 'sha256' ||
      parts[1].length < 16 ||
      parts[2].length != 64) {
    return false;
  }
  final expected =
      SignageCrypto.sha256Hex(utf8.encode('${parts[1]}:$password'))
          .toLowerCase();
  final actual = parts[2].toLowerCase();
  var diff = 0;
  for (var i = 0; i < expected.length; i++) {
    diff |= expected.codeUnitAt(i) ^ actual.codeUnitAt(i);
  }
  return diff == 0;
}

/// Returns true when [serverUrl] points to the local machine (localhost / loopback),
/// where a safety ESC-burst escape hatch is enabled for local kiosk testing.
bool isLocalServerUrl(String? serverUrl) {
  final raw = serverUrl?.trim() ?? '';
  if (raw.isEmpty) return false;
  var uri = Uri.tryParse(raw);
  if (uri == null || uri.host.isEmpty) {
    uri = Uri.tryParse('http://$raw');
  }
  final host = uri?.host.toLowerCase() ?? '';
  if (host.isEmpty) return false;
  return host == 'localhost' ||
      host == '127.0.0.1' ||
      host == '::1' ||
      host.startsWith('127.') ||
      host.endsWith('.localhost');
}

/// Parses a `"WxH"` resolution string (within 100..15360 bounds).
({int width, int height})? parseResolutionString(String? raw) {
  if (raw == null) return null;
  final parts = raw.trim().toLowerCase().split('x');
  if (parts.length != 2) return null;
  final w = int.tryParse(parts[0].trim());
  final h = int.tryParse(parts[1].trim());
  if (w == null || h == null || w < 100 || h < 100 || w > 15360 || h > 15360) {
    return null;
  }
  return (width: w, height: h);
}

/// Resolves target display/window resolution from template enforcement or custom config.
({int width, int height})? resolveTargetWindowResolution({
  required DeviceConfigSpec? config,
  required TemplateSpec? template,
}) {
  if (config?.forceTemplateResolution == true &&
      template != null &&
      template.width >= 100 &&
      template.height >= 100) {
    return (width: template.width, height: template.height);
  }
  return parseResolutionString(config?.resolution);
}

/// Desired window presentation state pushed remotely via signed device config.
class WindowModeState {
  final bool fullscreen;
  final bool alwaysOnTop;
  final bool kioskMode;
  final int? targetWidth;
  final int? targetHeight;
  final bool transparentBackground;

  const WindowModeState({
    this.fullscreen = false,
    this.alwaysOnTop = false,
    this.kioskMode = false,
    this.targetWidth,
    this.targetHeight,
    this.transparentBackground = false,
  });

  static const WindowModeState normal = WindowModeState();

  bool get effectiveFullscreen => fullscreen || kioskMode;
  bool get effectiveAlwaysOnTop => alwaysOnTop || kioskMode;
  bool get isLocked => fullscreen || alwaysOnTop || kioskMode;
  String get signature =>
      '$fullscreen|$alwaysOnTop|$kioskMode|${targetWidth ?? 0}x${targetHeight ?? 0}|$transparentBackground';

  WindowModeState copyWith({
    bool? fullscreen,
    bool? alwaysOnTop,
    bool? kioskMode,
    int? targetWidth,
    int? targetHeight,
    bool? transparentBackground,
  }) {
    return WindowModeState(
      fullscreen: fullscreen ?? this.fullscreen,
      alwaysOnTop: alwaysOnTop ?? this.alwaysOnTop,
      kioskMode: kioskMode ?? this.kioskMode,
      targetWidth: targetWidth ?? this.targetWidth,
      targetHeight: targetHeight ?? this.targetHeight,
      transparentBackground:
          transparentBackground ?? this.transparentBackground,
    );
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is WindowModeState &&
          fullscreen == other.fullscreen &&
          alwaysOnTop == other.alwaysOnTop &&
          kioskMode == other.kioskMode &&
          targetWidth == other.targetWidth &&
          targetHeight == other.targetHeight &&
          transparentBackground == other.transparentBackground;

  @override
  int get hashCode => Object.hash(
        fullscreen,
        alwaysOnTop,
        kioskMode,
        targetWidth,
        targetHeight,
        transparentBackground,
      );
}

class KeyBurstResult {
  final int consecutiveCount;
  final bool triggered;

  const KeyBurstResult({
    required this.consecutiveCount,
    required this.triggered,
  });
}

/// Alias preserved for callers & tests using the previous name.
typedef KioskEscapeResult = KeyBurstResult;

/// Generic detector for [requiredPresses] consecutive matching key presses within [window].
class KeyBurstDetector {
  final int requiredPresses;
  final Duration window;
  final DateTime Function() _now;
  final List<DateTime> _timestamps = [];

  KeyBurstDetector({
    this.requiredPresses = 10,
    this.window = const Duration(seconds: 10),
    DateTime Function()? now,
  }) : _now = now ?? DateTime.now;

  int get currentStreak => _timestamps.length;

  KeyBurstResult recordMatch({required bool matched}) {
    if (!matched) {
      _timestamps.clear();
      return const KeyBurstResult(consecutiveCount: 0, triggered: false);
    }

    final current = _now();
    _timestamps.removeWhere((ts) => current.difference(ts) > window);
    _timestamps.add(current);

    if (_timestamps.length >= requiredPresses) {
      _timestamps.clear();
      return KeyBurstResult(
        consecutiveCount: requiredPresses,
        triggered: true,
      );
    }

    return KeyBurstResult(
      consecutiveCount: _timestamps.length,
      triggered: false,
    );
  }

  void reset() {
    _timestamps.clear();
  }
}

/// Detects 10 consecutive ESC key presses within 10 seconds to safely exit
/// local fullscreen / always-on-top / kiosk locks.
class KioskEscapeDetector extends KeyBurstDetector {
  KioskEscapeDetector({
    super.requiredPresses = 10,
    super.window = const Duration(seconds: 10),
    super.now,
  });

  KeyBurstResult recordKeyPress({required bool isEscapeKey}) =>
      recordMatch(matched: isEscapeKey);
}

/// Detects 10 consecutive "k" key presses within 10 seconds to re-enable Kiosk mode locally.
class KioskEnableDetector extends KeyBurstDetector {
  KioskEnableDetector({
    super.requiredPresses = 10,
    super.window = const Duration(seconds: 10),
    super.now,
  });

  KeyBurstResult recordKeyPress({required bool isKKey}) =>
      recordMatch(matched: isKKey);
}

/// Bridges Flutter window/kiosk mode commands & display queries to the native runner window.
class WindowControlBridge {
  static const MethodChannel defaultChannel =
      MethodChannel('whysignage/window_control');

  final MethodChannel _channel;

  const WindowControlBridge([MethodChannel? channel])
      : _channel = channel ?? defaultChannel;

  Future<bool> applyWindowMode(
    WindowModeState mode, {
    required bool allowLocalEscape,
  }) async {
    try {
      final args = <String, dynamic>{
        'fullscreen': mode.effectiveFullscreen,
        'always_on_top': mode.effectiveAlwaysOnTop,
        'kiosk_mode': mode.kioskMode,
        'allow_local_escape': allowLocalEscape,
        if (mode.targetWidth != null && mode.targetHeight != null) ...{
          'target_width': mode.targetWidth,
          'target_height': mode.targetHeight,
        },
        if (mode.transparentBackground) 'transparent_background': true,
      };
      final res = await _channel.invokeMethod<bool>('setWindowMode', args);
      return res ?? true;
    } on MissingPluginException {
      return false;
    } on PlatformException {
      return false;
    }
  }

  Future<bool> exitKioskMode({
    int? targetWidth,
    int? targetHeight,
    bool transparentBackground = false,
  }) {
    return applyWindowMode(
      WindowModeState(
        targetWidth: targetWidth,
        targetHeight: targetHeight,
        transparentBackground: transparentBackground,
      ),
      allowLocalEscape: true,
    );
  }

  Future<bool> setCursorVisible(bool visible) async {
    try {
      final res = await _channel.invokeMethod<bool>(
        'setCursorVisible',
        {'visible': visible},
      );
      return res ?? true;
    } on MissingPluginException {
      return false;
    } on PlatformException {
      return false;
    }
  }

  /// Queries physical display resolution (`"WxH"`) from native host, falling back
  /// to Flutter's [PlatformDispatcher.displays].
  Future<String?> detectScreenResolution() async {
    try {
      final raw = await _channel.invokeMapMethod<Object?, Object?>('getDisplayInfo');
      final resStr = raw?['resolution']?.toString().trim();
      if (parseResolutionString(resStr) != null) {
        return resStr;
      }
      final w = (raw?['width'] as num?)?.round();
      final h = (raw?['height'] as num?)?.round();
      if (w != null && h != null && w >= 100 && h >= 100) {
        return '${w}x$h';
      }
    } on MissingPluginException {
      // Fallback to Flutter display metrics below
    } on PlatformException {
      // Fallback to Flutter display metrics below
    }
    try {
      final displays = WidgetsBinding.instance.platformDispatcher.displays;
      if (displays.isNotEmpty) {
        final sz = displays.first.size;
        final w = sz.width.round();
        final h = sz.height.round();
        if (w >= 100 && h >= 100) {
          return '${w}x$h';
        }
      }
    } catch (_) {}
    return null;
  }
}
