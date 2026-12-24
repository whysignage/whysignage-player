import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import '../../core/cache/html5_bundle_server.dart';

/// Thin driver abstraction for Linux WebKitGTK 4.1 offscreen texture rendering
/// (`whysignage/linux_webview`) and deterministic headless widget tests.
abstract class LinuxSignageWebViewDriver {
  Future<void> loadUrl(Uri uri, {String? trustedScopePrefix});
  Future<void> loadHtmlString(String html, {String? baseUrl});
  Future<void> runJavaScript(String javaScript);
  Future<void> clearCache();
  Future<void> clearLocalStorage();
  Future<bool> clearCookies();
  Future<void> scrollTo(int x, int y);
  void dispose();

  Widget buildView({
    required BuildContext context,
    required bool Function(Uri? uri, {required bool isMainFrame})
    onNavigationRequest,
    required void Function(Uri? uri) onPageStarted,
    required void Function(String url) onPageFinished,
    required void Function(String message) onBridgeMessage,
    void Function(String message)? onWebError,
  });
}

class _LinuxNativeCallbacks {
  final bool Function(Uri? uri, {required bool isMainFrame})
  onNavigationRequest;
  final void Function(Uri? uri) onPageStarted;
  final void Function(String url) onPageFinished;
  final void Function(String message) onBridgeMessage;
  final void Function(String message)? onWebError;

  const _LinuxNativeCallbacks({
    required this.onNavigationRequest,
    required this.onPageStarted,
    required this.onPageFinished,
    required this.onBridgeMessage,
    required this.onWebError,
  });
}

/// Central multiplexer routing `whysignage/linux_webview` native events to
/// isolated per-view [MethodChannelLinuxSignageWebViewDriver] instances.
class LinuxWebViewChannelDispatcher {
  static const MethodChannel _defaultChannel = MethodChannel(
    'whysignage/linux_webview',
  );

  static MethodChannel? _channelOverride;
  static MethodChannel? _boundChannel;
  static final Map<int, void Function(String method, Map<Object?, Object?> args)>
  _listeners = <int, void Function(String method, Map<Object?, Object?> args)>{};

  static MethodChannel get channel => _channelOverride ?? _defaultChannel;

  @visibleForTesting
  static set debugChannelOverride(MethodChannel? override) {
    if (_boundChannel != null && !identical(_boundChannel, override)) {
      _boundChannel!.setMethodCallHandler(null);
      _boundChannel = null;
    }
    _channelOverride = override;
    if (_listeners.isNotEmpty) {
      _ensureBound();
    }
  }

  static void _ensureBound() {
    final active = channel;
    if (identical(_boundChannel, active)) return;
    _boundChannel?.setMethodCallHandler(null);
    active.setMethodCallHandler(_handleNativeCall);
    _boundChannel = active;
  }

  static void register(
    int viewId,
    void Function(String method, Map<Object?, Object?> args) listener,
  ) {
    _ensureBound();
    _listeners[viewId] = listener;
  }

  static void unregister(int viewId) {
    _listeners.remove(viewId);
  }

  static Future<Object?> _handleNativeCall(MethodCall call) async {
    final rawArgs = call.arguments;
    if (rawArgs is! Map) return null;
    final viewIdRaw = rawArgs['viewId'];
    final viewId = viewIdRaw is int
        ? viewIdRaw
        : (viewIdRaw is num ? viewIdRaw.toInt() : null);
    if (viewId == null) return null;
    final listener = _listeners[viewId];
    if (listener == null) return null;
    listener(call.method, Map<Object?, Object?>.from(rawArgs));
    return null;
  }
}

/// MethodChannel-backed WebKitGTK 4.1 driver rendering isolated ephemeral
/// offscreen views into a Flutter [Texture] widget with pointer forwarding.
class MethodChannelLinuxSignageWebViewDriver
    implements LinuxSignageWebViewDriver {
  int? _viewId;
  Future<bool>? _creating;
  bool _disposed = false;
  bool _failed = false;

  int _width = 800;
  int _height = 600;
  int? _sentWidth;
  int? _sentHeight;

  Uri? _pendingUri;
  String? _pendingTrustedScope;
  String? _pendingHtml;
  String? _pendingBaseUrl;

  void Function()? _onUnavailable;
  _LinuxNativeCallbacks? _callbacks;
  final ValueNotifier<int?> _textureNotifier = ValueNotifier<int?>(null);
  final ValueNotifier<bool> _failedNotifier = ValueNotifier<bool>(false);

  void attachOnUnavailable(void Function()? callback) {
    _onUnavailable = callback;
  }

  static int _clampDim(double logical, double dpr, int fallback) {
    if (!logical.isFinite || logical <= 0) return fallback;
    final safeDpr = dpr.isFinite && dpr > 0 ? dpr.clamp(1.0, 3.0) : 1.0;
    final px = (logical * safeDpr).round();
    return px.clamp(1, 4096);
  }

  Future<bool> _ensureCreated({int? initialWidth, int? initialHeight}) {
    if (_disposed || _failed) return Future<bool>.value(false);
    if (_viewId != null) return Future<bool>.value(true);
    final inflight = _creating;
    if (inflight != null) return inflight;

    if (initialWidth != null && initialWidth > 0) _width = initialWidth;
    if (initialHeight != null && initialHeight > 0) _height = initialHeight;

    final future = () async {
      try {
        final resp = await LinuxWebViewChannelDispatcher.channel
            .invokeMapMethod<String, dynamic>('create', <String, dynamic>{
              'width': _width,
              'height': _height,
            });
        final viewId = (resp?['viewId'] as num?)?.toInt();
        final textureId = (resp?['textureId'] as num?)?.toInt();
        if (viewId == null || textureId == null || textureId < 0) {
          throw StateError('Invalid WebKitGTK view/texture allocation');
        }
        if (_disposed) {
          unawaited(
            LinuxWebViewChannelDispatcher.channel
                .invokeMethod<void>('dispose', <String, dynamic>{
                  'viewId': viewId,
                })
                .catchError((Object _) {}),
          );
          return false;
        }
        _viewId = viewId;
        _sentWidth = _width;
        _sentHeight = _height;
        LinuxWebViewChannelDispatcher.register(viewId, _onNativeEvent);
        _textureNotifier.value = textureId;

        if (_width != _sentWidth || _height != _sentHeight) {
          await _syncViewportSize(_width, _height);
        }

        final queuedUri = _pendingUri;
        final queuedScope = _pendingTrustedScope;
        final queuedHtml = _pendingHtml;
        final queuedBase = _pendingBaseUrl;
        _pendingUri = null;
        _pendingTrustedScope = null;
        _pendingHtml = null;
        _pendingBaseUrl = null;

        if (queuedUri != null) {
          await _invokeLoadUrl(queuedUri, queuedScope);
        } else if (queuedHtml != null) {
          await _invokeLoadHtml(queuedHtml, queuedBase);
        }
        return true;
      } on MissingPluginException {
        if (!_disposed) {
          _failed = true;
          _failedNotifier.value = true;
          _onUnavailable?.call();
        }
        return false;
      } catch (err) {
        if (!_disposed) {
          _failed = true;
          _failedNotifier.value = true;
          _callbacks?.onWebError?.call(
            'Linux WebKitGTK initialization failed: $err',
          );
          _onUnavailable?.call();
        }
        return false;
      } finally {
        _creating = null;
      }
    }();
    _creating = future;
    return future;
  }

  void _onNativeEvent(String method, Map<Object?, Object?> args) {
    if (_disposed) return;
    final cb = _callbacks;
    if (cb == null) return;

    switch (method) {
      case 'onNavigationDecision':
        final rawUrl = (args['url'] ?? '').toString();
        final uri = rawUrl.isEmpty ? null : Uri.tryParse(rawUrl);
        final dartAllowed = cb.onNavigationRequest(uri, isMainFrame: true);
        final nativeAllowed = args['allowed'] == true;
        if (nativeAllowed && !dartAllowed && _viewId != null) {
          unawaited(
            _invokeLoadUrl(Uri.parse('about:blank'), null).catchError(
              (Object _) {},
            ),
          );
        }
      case 'onPageStarted':
        final rawUrl = (args['url'] ?? '').toString();
        cb.onPageStarted(rawUrl.isEmpty ? null : Uri.tryParse(rawUrl));
      case 'onPageFinished':
        final rawUrl = (args['url'] ?? '').toString();
        if (rawUrl.isNotEmpty) {
          cb.onPageFinished(rawUrl);
        }
      case 'onBridgeMessage':
        final msg = args['message'];
        if (msg is String && msg.isNotEmpty) {
          cb.onBridgeMessage(msg);
        }
      case 'onWebError':
        final desc = (args['description'] ?? 'WebView error').toString();
        cb.onWebError?.call(desc);
    }
  }

  Future<void> _invokeLoadUrl(Uri uri, String? trustedScopePrefix) async {
    final id = _viewId;
    if (_disposed || id == null) return;
    await LinuxWebViewChannelDispatcher.channel.invokeMethod<void>(
      'loadUrl',
      <String, dynamic>{
        'viewId': id,
        'url': uri.toString(),
        if (trustedScopePrefix != null && trustedScopePrefix.isNotEmpty)
          'trustedScopePrefix': trustedScopePrefix,
      },
    );
  }

  Future<void> _invokeLoadHtml(String html, String? baseUrl) async {
    final id = _viewId;
    if (_disposed || id == null) return;
    await LinuxWebViewChannelDispatcher.channel.invokeMethod<void>(
      'loadHtml',
      <String, dynamic>{
        'viewId': id,
        'html': html,
        if (baseUrl != null && baseUrl.isNotEmpty) 'baseUrl': baseUrl,
      },
    );
  }

  Future<void> _syncViewportSize(int width, int height) async {
    _width = width;
    _height = height;
    final id = _viewId;
    if (_disposed || id == null) return;
    if (_sentWidth == width && _sentHeight == height) return;
    _sentWidth = width;
    _sentHeight = height;
    try {
      await LinuxWebViewChannelDispatcher.channel.invokeMethod<void>(
        'resize',
        <String, dynamic>{'viewId': id, 'width': width, 'height': height},
      );
    } catch (_) {}
  }

  void _sendPointerEvent({
    required String kind,
    required Offset localPosition,
    required Size widgetSize,
    int button = 1,
    Offset scrollDelta = Offset.zero,
  }) {
    final id = _viewId;
    if (_disposed || id == null) return;
    if (widgetSize.width <= 0 || widgetSize.height <= 0) return;

    final scaleX = _width / widgetSize.width;
    final scaleY = _height / widgetSize.height;
    final targetX = (localPosition.dx * scaleX).clamp(0.0, _width.toDouble());
    final targetY = (localPosition.dy * scaleY).clamp(0.0, _height.toDouble());

    unawaited(
      LinuxWebViewChannelDispatcher.channel
          .invokeMethod<void>('pointerEvent', <String, dynamic>{
            'viewId': id,
            'kind': kind,
            'x': targetX,
            'y': targetY,
            'button': button,
            if (kind == 'scroll') 'deltaX': scrollDelta.dx * scaleX,
            if (kind == 'scroll') 'deltaY': scrollDelta.dy * scaleY,
          })
          .catchError((Object _) {}),
    );
  }

  static int _resolveMouseButton(int buttonsMask) {
    if ((buttonsMask & kSecondaryMouseButton) != 0) return 2;
    if ((buttonsMask & kMiddleMouseButton) != 0) return 4;
    return 1;
  }

  @override
  Future<void> loadUrl(Uri uri, {String? trustedScopePrefix}) async {
    if (_disposed) return;
    final scope =
        trustedScopePrefix ??
        LocalHtml5BundleServer.instance.contentIsolationScope(uri);
    _pendingHtml = null;
    _pendingBaseUrl = null;
    if (_viewId == null) {
      _pendingUri = uri;
      _pendingTrustedScope = scope;
      await _ensureCreated();
      return;
    }
    _pendingUri = null;
    _pendingTrustedScope = null;
    await _invokeLoadUrl(uri, scope);
  }

  @override
  Future<void> loadHtmlString(String html, {String? baseUrl}) async {
    if (_disposed) return;
    _pendingUri = null;
    _pendingTrustedScope = null;
    if (_viewId == null) {
      _pendingHtml = html;
      _pendingBaseUrl = baseUrl;
      await _ensureCreated();
      return;
    }
    _pendingHtml = null;
    _pendingBaseUrl = null;
    await _invokeLoadHtml(html, baseUrl);
  }

  @override
  Future<void> runJavaScript(String javaScript) async {
    if (_disposed) return;
    final id = _viewId;
    if (id == null) return;
    await LinuxWebViewChannelDispatcher.channel.invokeMethod<void>(
      'evaluateJavascript',
      <String, dynamic>{'viewId': id, 'source': javaScript},
    );
  }

  @override
  Future<void> clearCache() async {
    if (_disposed) return;
    final id = _viewId;
    if (id == null) return;
    await LinuxWebViewChannelDispatcher.channel.invokeMethod<void>(
      'clearData',
      <String, dynamic>{'viewId': id, 'kind': 'cache'},
    );
  }

  @override
  Future<void> clearLocalStorage() async {
    if (_disposed) return;
    final id = _viewId;
    if (id == null) return;
    await LinuxWebViewChannelDispatcher.channel.invokeMethod<void>(
      'clearData',
      <String, dynamic>{'viewId': id, 'kind': 'localStorage'},
    );
  }

  @override
  Future<bool> clearCookies() async {
    if (_disposed) return false;
    final id = _viewId;
    if (id == null) return false;
    final ok = await LinuxWebViewChannelDispatcher.channel.invokeMethod<bool>(
      'clearData',
      <String, dynamic>{'viewId': id, 'kind': 'cookies'},
    );
    return ok ?? false;
  }

  @override
  Future<void> scrollTo(int x, int y) async {
    if (_disposed) return;
    final id = _viewId;
    if (id == null) return;
    await LinuxWebViewChannelDispatcher.channel.invokeMethod<void>(
      'scrollTo',
      <String, dynamic>{'viewId': id, 'x': x, 'y': y},
    );
  }

  @override
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    _pendingUri = null;
    _pendingTrustedScope = null;
    _pendingHtml = null;
    _pendingBaseUrl = null;
    _callbacks = null;
    _onUnavailable = null;
    final id = _viewId;
    _viewId = null;
    if (id != null) {
      LinuxWebViewChannelDispatcher.unregister(id);
      unawaited(
        LinuxWebViewChannelDispatcher.channel
            .invokeMethod<void>('dispose', <String, dynamic>{'viewId': id})
            .catchError((Object _) {}),
      );
    }
    _textureNotifier.dispose();
    _failedNotifier.dispose();
  }

  @override
  Widget buildView({
    required BuildContext context,
    required bool Function(Uri? uri, {required bool isMainFrame})
    onNavigationRequest,
    required void Function(Uri? uri) onPageStarted,
    required void Function(String url) onPageFinished,
    required void Function(String message) onBridgeMessage,
    void Function(String message)? onWebError,
  }) {
    _callbacks = _LinuxNativeCallbacks(
      onNavigationRequest: onNavigationRequest,
      onPageStarted: onPageStarted,
      onPageFinished: onPageFinished,
      onBridgeMessage: onBridgeMessage,
      onWebError: onWebError,
    );
    return _LinuxWebViewTextureHost(driver: this);
  }
}

class _LinuxWebViewTextureHost extends StatefulWidget {
  final MethodChannelLinuxSignageWebViewDriver driver;

  const _LinuxWebViewTextureHost({required this.driver});

  @override
  State<_LinuxWebViewTextureHost> createState() =>
      _LinuxWebViewTextureHostState();
}

class _LinuxWebViewTextureHostState extends State<_LinuxWebViewTextureHost> {
  int _activeButton = 1;

  void _scheduleEnsureAndResize(Size logicalSize, double devicePixelRatio) {
    final targetW = MethodChannelLinuxSignageWebViewDriver._clampDim(
      logicalSize.width,
      devicePixelRatio,
      800,
    );
    final targetH = MethodChannelLinuxSignageWebViewDriver._clampDim(
      logicalSize.height,
      devicePixelRatio,
      600,
    );
    final drv = widget.driver;
    if (drv._viewId == null && !drv._failed && !drv._disposed) {
      unawaited(
        drv._ensureCreated(initialWidth: targetW, initialHeight: targetH),
      );
    } else if (drv._sentWidth != targetW || drv._sentHeight != targetH) {
      unawaited(drv._syncViewportSize(targetW, targetH));
    }
  }

  @override
  Widget build(BuildContext context) {
    final dpr = MediaQuery.maybeDevicePixelRatioOf(context) ?? 1.0;
    return LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.hasBoundedWidth && constraints.maxWidth > 0
            ? constraints.maxWidth
            : 800.0;
        final height = constraints.hasBoundedHeight && constraints.maxHeight > 0
            ? constraints.maxHeight
            : 600.0;
        final widgetSize = Size(width, height);
        final phase = SchedulerBinding.instance.schedulerPhase;
        if (phase == SchedulerPhase.persistentCallbacks ||
            phase == SchedulerPhase.midFrameMicrotasks) {
          SchedulerBinding.instance.addPostFrameCallback((_) {
            if (mounted) {
              _scheduleEnsureAndResize(widgetSize, dpr);
            }
          });
        } else {
          _scheduleEnsureAndResize(widgetSize, dpr);
        }

        return ValueListenableBuilder<bool>(
          valueListenable: widget.driver._failedNotifier,
          builder: (context, failed, _) {
            if (failed) {
              return const ColoredBox(color: Color(0xFF0A111F));
            }
            return ValueListenableBuilder<int?>(
              valueListenable: widget.driver._textureNotifier,
              builder: (context, textureId, _) {
                if (textureId == null) {
                  return const ColoredBox(color: Color(0xFF0A111F));
                }
                return Listener(
                  behavior: HitTestBehavior.opaque,
                  onPointerDown: (event) {
                    _activeButton =
                        MethodChannelLinuxSignageWebViewDriver._resolveMouseButton(
                          event.buttons,
                        );
                    widget.driver._sendPointerEvent(
                      kind: 'down',
                      localPosition: event.localPosition,
                      widgetSize: widgetSize,
                      button: _activeButton,
                    );
                  },
                  onPointerMove: (event) {
                    widget.driver._sendPointerEvent(
                      kind: 'move',
                      localPosition: event.localPosition,
                      widgetSize: widgetSize,
                      button: _activeButton,
                    );
                  },
                  onPointerHover: (event) {
                    widget.driver._sendPointerEvent(
                      kind: 'hover',
                      localPosition: event.localPosition,
                      widgetSize: widgetSize,
                    );
                  },
                  onPointerUp: (event) {
                    widget.driver._sendPointerEvent(
                      kind: 'up',
                      localPosition: event.localPosition,
                      widgetSize: widgetSize,
                      button: _activeButton,
                    );
                  },
                  onPointerCancel: (event) {
                    widget.driver._sendPointerEvent(
                      kind: 'up',
                      localPosition: event.localPosition,
                      widgetSize: widgetSize,
                      button: _activeButton,
                    );
                  },
                  onPointerSignal: (signal) {
                    if (signal is PointerScrollEvent) {
                      widget.driver._sendPointerEvent(
                        kind: 'scroll',
                        localPosition: signal.localPosition,
                        widgetSize: widgetSize,
                        scrollDelta: signal.scrollDelta,
                      );
                    }
                  },
                  child: SizedBox.expand(
                    child: Texture(
                      key: ValueKey<String>('linux-webkitgtk-texture-$textureId'),
                      textureId: textureId,
                    ),
                  ),
                );
              },
            );
          },
        );
      },
    );
  }
}
