import 'package:flutter/services.dart';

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

/// Desired window presentation state pushed remotely via signed device config.
class WindowModeState {
  final bool fullscreen;
  final bool alwaysOnTop;
  final bool kioskMode;

  const WindowModeState({
    this.fullscreen = false,
    this.alwaysOnTop = false,
    this.kioskMode = false,
  });

  static const WindowModeState normal = WindowModeState();

  bool get effectiveFullscreen => fullscreen || kioskMode;
  bool get effectiveAlwaysOnTop => alwaysOnTop || kioskMode;
  bool get isLocked => fullscreen || alwaysOnTop || kioskMode;
  String get signature => '$fullscreen|$alwaysOnTop|$kioskMode';

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is WindowModeState &&
          fullscreen == other.fullscreen &&
          alwaysOnTop == other.alwaysOnTop &&
          kioskMode == other.kioskMode;

  @override
  int get hashCode => Object.hash(fullscreen, alwaysOnTop, kioskMode);
}

class KioskEscapeResult {
  final int consecutiveCount;
  final bool triggered;

  const KioskEscapeResult({
    required this.consecutiveCount,
    required this.triggered,
  });
}

/// Detects 10 consecutive ESC key presses within 10 seconds to safely exit
/// local fullscreen / always-on-top / kiosk locks.
class KioskEscapeDetector {
  final int requiredPresses;
  final Duration window;
  final DateTime Function() _now;
  final List<DateTime> _timestamps = [];

  KioskEscapeDetector({
    this.requiredPresses = 10,
    this.window = const Duration(seconds: 10),
    DateTime Function()? now,
  }) : _now = now ?? DateTime.now;

  int get currentStreak => _timestamps.length;

  KioskEscapeResult recordKeyPress({required bool isEscapeKey}) {
    if (!isEscapeKey) {
      _timestamps.clear();
      return const KioskEscapeResult(consecutiveCount: 0, triggered: false);
    }

    final current = _now();
    _timestamps.removeWhere((ts) => current.difference(ts) > window);
    _timestamps.add(current);

    if (_timestamps.length >= requiredPresses) {
      _timestamps.clear();
      return KioskEscapeResult(
        consecutiveCount: requiredPresses,
        triggered: true,
      );
    }

    return KioskEscapeResult(
      consecutiveCount: _timestamps.length,
      triggered: false,
    );
  }

  void reset() {
    _timestamps.clear();
  }
}

/// Bridges Flutter window/kiosk mode commands to the native macOS runner window.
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
      final res = await _channel.invokeMethod<bool>('setWindowMode', {
        'fullscreen': mode.effectiveFullscreen,
        'always_on_top': mode.effectiveAlwaysOnTop,
        'kiosk_mode': mode.kioskMode,
        'allow_local_escape': allowLocalEscape,
      });
      return res ?? true;
    } on MissingPluginException {
      return false;
    } on PlatformException {
      return false;
    }
  }

  Future<bool> exitKioskMode() {
    return applyWindowMode(WindowModeState.normal, allowLocalEscape: true);
  }
}
