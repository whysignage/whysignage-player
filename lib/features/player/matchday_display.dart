import 'windows_webview_host.dart';

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_inappwebview_platform_interface/flutter_inappwebview_platform_interface.dart'
    as inapp;
import 'package:material_ui/material_ui.dart';
import 'package:webview_flutter/webview_flutter.dart';

import '../../core/matchday/matchday_client.dart';

const String kMatchdayConnectMessageType = 'whysignage:matchday:connect';
const String kMatchdayStateMessageType = 'matchday:state';
const String kMatchdayClearMessageType = 'matchday:clear';

const String kMatchdayConnectingStatus = 'Matchday · connessione…';
const String kMatchdayUnavailableStatus =
    'Matchday · tabellone non disponibile';

const Duration kMatchdayRequestBudget = Duration(milliseconds: 3200);
const Duration kMatchdayPollInterval = Duration(milliseconds: 750);
const Duration kMatchdayOpenRetryInterval = Duration(milliseconds: 3000);
const Duration kMatchdayStaleClearThreshold = Duration(milliseconds: 5000);

const String kMatchdayHostBaseUrl = 'https://matchday.whysignage.invalid/';

/// Exact CSP guard prepended to the sandboxed Matchday widget `srcdoc`, matching
/// `whysignage-web-player/src/renderer/matchday.ts`.
const String kMatchdayIframeCspGuard =
    '<meta http-equiv="Content-Security-Policy" content="'
    "default-src 'none'; "
    "script-src 'unsafe-inline'; "
    "style-src 'unsafe-inline'; "
    'img-src blob: data:; '
    "connect-src 'none'; "
    "form-action 'none'; "
    "base-uri 'none'"
    '">';

/// Static host shell loaded into the dedicated Matchday WebView.
/// Mounts the fetched widget inside `<iframe sandbox="allow-scripts">` (opaque
/// origin without `allow-same-origin`) and communicates strictly over a private
/// one-way `MessageChannel` transferred via `whysignage:matchday:connect`.
final String kMatchdayHostShellHtml =
    '''<!doctype html>
<html lang="it">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<meta http-equiv="Content-Security-Policy" content="connect-src 'none'; img-src blob: data:; media-src 'none'; font-src 'none'; object-src 'none'; form-action 'none'; base-uri 'none'">
<title>Matchday Host</title>
<style>
  html, body, #stage {
    margin: 0;
    padding: 0;
    width: 100%;
    height: 100%;
    overflow: hidden;
    background: #0a111f;
    color: #a9b5ca;
    font-family: system-ui, -apple-system, BlinkMacSystemFont, "Segoe UI", sans-serif;
  }
  #stage {
    display: flex;
    align-items: center;
    justify-content: center;
  }
  p.status {
    margin: 0;
    padding: 1rem;
    font-size: 1rem;
    text-align: center;
  }
  iframe {
    width: 100%;
    height: 100%;
    border: 0;
    display: block;
  }
</style>
</head>
<body>
<div id="stage"><p class="status">$kMatchdayConnectingStatus</p></div>
<script>'use strict';
(function () {
  const stage = document.getElementById('stage');
  const guard = ${jsonEncode(kMatchdayIframeCspGuard)};
  let port = null;
  let mountSeq = 0;
  let pendingState = null;
  let pendingClear = false;
  const pendingImages = new Map();

  function closePort() {
    if (port) {
      try { port.close(); } catch (_) {}
      port = null;
    }
    pendingState = null;
    pendingClear = false;
    pendingImages.clear();
  }

  function b64ToPngBlob(b64) {
    const bin = atob(b64);
    const out = new Uint8Array(bin.length);
    for (let i = 0; i < bin.length; i++) {
      out[i] = bin.charCodeAt(i);
    }
    return new Blob([out], { type: 'image/png' });
  }

  Object.defineProperty(window, '__wsMatchdayHost', {
    configurable: false,
    enumerable: false,
    writable: false,
    value: Object.freeze({
      setStatus: function (text) {
        mountSeq++;
        closePort();
        const p = document.createElement('p');
        p.className = 'status';
        p.textContent = String(text || '');
        stage.replaceChildren(p);
      },
      mountWidget: function (html) {
        const seq = ++mountSeq;
        closePort();
        const frame = document.createElement('iframe');
        frame.title = 'Matchday scoreboard';
        frame.setAttribute('sandbox', 'allow-scripts');
        frame.style.cssText = 'width:100%;height:100%;border:0';
        frame.addEventListener('load', function () {
          if (seq !== mountSeq || !frame.contentWindow) return;
          const channel = new MessageChannel();
          frame.contentWindow.postMessage({ type: '$kMatchdayConnectMessageType' }, '*', [channel.port2]);
          port = channel.port1;
          if (pendingClear) {
            pendingClear = false;
            port.postMessage({ type: '$kMatchdayClearMessageType' });
          } else if (pendingState !== null) {
            const imgs = Array.from(pendingImages.entries());
            const st = pendingState;
            pendingState = null;
            pendingImages.clear();
            port.postMessage({ type: '$kMatchdayStateMessageType', state: st, images: imgs });
          }
        }, { once: true });
        frame.srcdoc = guard + String(html || '');
        stage.replaceChildren(frame);
      },
      postState: function (payload) {
        if (!payload || !payload.state) return;
        const entries = Array.isArray(payload.images) ? payload.images : [];
        if (!port) {
          for (let i = 0; i < entries.length; i++) {
            const item = entries[i];
            if (Array.isArray(item) && typeof item[0] === 'string' && typeof item[1] === 'string') {
              pendingImages.set(item[0], b64ToPngBlob(item[1]));
            }
          }
          pendingState = payload.state;
          pendingClear = false;
          return;
        }
        const images = [];
        for (let i = 0; i < entries.length; i++) {
          const item = entries[i];
          if (Array.isArray(item) && typeof item[0] === 'string' && typeof item[1] === 'string') {
            images.push([item[0], b64ToPngBlob(item[1])]);
          }
        }
        port.postMessage({ type: '$kMatchdayStateMessageType', state: payload.state, images: images });
      },
      postClear: function () {
        if (!port) {
          pendingState = null;
          pendingImages.clear();
          pendingClear = true;
          return;
        }
        port.postMessage({ type: '$kMatchdayClearMessageType' });
      },
      dispose: function () {
        mountSeq++;
        closePort();
        stage.replaceChildren();
      }
    })
  });
})();
</script>
</body>
</html>
''';

String _encodeJsJsonLiteral(Object? value) {
  return jsonEncode(value)
      .replaceAll('\u2028', r'\u2028')
      .replaceAll('\u2029', r'\u2029');
}

final RegExp _webView2HostDataUriPattern = RegExp(
  r'^data:text/html(?:;[a-zA-Z0-9._=-]+)*,',
  caseSensitive: false,
);

/// Evaluates whether a WebView navigation request is permitted inside Matchday's
/// isolated host shell (`about:srcdoc`, `about:blank`, [kMatchdayHostBaseUrl], or
/// WebView2's `NavigateToString` synthetic `data:text/html` host document).
bool isAllowedMatchdayNavigationUrl(String rawUrl) {
  final trimmed = rawUrl.trim();
  return trimmed == 'about:srcdoc' ||
      trimmed == 'about:blank' ||
      trimmed == kMatchdayHostBaseUrl ||
      _webView2HostDataUriPattern.hasMatch(trimmed);
}

typedef MatchdayLogoPayload = ({String id, Uint8List pngBytes});

abstract class MatchdaySurfaceSink {
  void setStatus(String status);
  Future<void> mountWidget(String widgetHtml);
  Future<void> postState(
    Map<String, dynamic> state,
    List<MatchdayLogoPayload> images,
  );
  Future<void> postClear();
  Future<void> disposeSurface();
}

/// Polling and lifecycle state machine mirroring `mountMatchday` in
/// `whysignage-web-player/src/renderer/matchday.ts`.
class MatchdaySessionController {
  final String gameId;
  final MatchdayReadClient? client;
  final MatchdaySurfaceSink sink;
  final Duration requestBudget;
  final Duration pollInterval;
  final Duration openRetryInterval;
  final Duration staleClearThreshold;
  final DateTime Function() _now;

  final Set<String> _deliveredLogos = <String>{};
  final Set<MatchdayCancelToken> _activeTokens = <MatchdayCancelToken>{};
  Timer? _timer;
  DateTime? _lastFrameAt;
  bool _widgetMounted = false;
  bool _started = false;
  bool _disposed = false;

  MatchdaySessionController({
    required this.gameId,
    required this.client,
    required this.sink,
    this.requestBudget = kMatchdayRequestBudget,
    this.pollInterval = kMatchdayPollInterval,
    this.openRetryInterval = kMatchdayOpenRetryInterval,
    this.staleClearThreshold = kMatchdayStaleClearThreshold,
    DateTime Function()? now,
  }) : _now = now ?? DateTime.now;

  bool get isDisposed => _disposed;
  bool get hasActiveTimer => _timer?.isActive ?? false;

  void start() {
    if (_started || _disposed) {
      return;
    }
    _started = true;
    if (!isValidMatchdayId(gameId) || client == null) {
      sink.setStatus(kMatchdayUnavailableStatus);
      return;
    }
    sink.setStatus(kMatchdayConnectingStatus);
    unawaited(_open());
  }

  Future<T> _withBudget<T>(
    Future<T> Function(MatchdayCancelToken token) task,
  ) async {
    if (_disposed) {
      throw const MatchdayCancelledException();
    }
    final token = MatchdayCancelToken();
    _activeTokens.add(token);
    final budgetTimer = Timer(requestBudget, token.cancel);
    try {
      return await task(token);
    } finally {
      budgetTimer.cancel();
      _activeTokens.remove(token);
    }
  }

  Future<void> _clear() async {
    _lastFrameAt = null;
    _deliveredLogos.clear();
    if (!_disposed && _widgetMounted) {
      await sink.postClear();
    }
  }

  Future<void> _open() async {
    if (_disposed) {
      return;
    }
    final activeClient = client;
    if (activeClient == null) {
      sink.setStatus(kMatchdayUnavailableStatus);
      return;
    }
    try {
      final html = await _withBudget(
        (token) => activeClient.matchdayWidget(gameId, cancelToken: token),
      );
      if (_disposed) {
        return;
      }
      await sink.mountWidget(html);
      if (_disposed) {
        return;
      }
      _widgetMounted = true;
      unawaited(_draw());
    } catch (_) {
      if (!_disposed) {
        _widgetMounted = false;
        sink.setStatus(kMatchdayUnavailableStatus);
        _timer?.cancel();
        _timer = Timer(openRetryInterval, () => unawaited(_open()));
      }
    }
  }

  Future<void> _draw() async {
    if (_disposed || !_widgetMounted) {
      return;
    }
    final activeClient = client;
    if (activeClient == null) {
      return;
    }
    try {
      final data = await _withBudget(
        (token) => activeClient.matchdayFrame(gameId, cancelToken: token),
      );
      final rawRev = data.state['rev'];
      final rawTheme = data.state['theme'];
      if (data.id != gameId ||
          rawRev is! num ||
          !rawRev.isFinite ||
          rawTheme is! Map) {
        throw const FormatException('Invalid Matchday frame');
      }
      final theme = Map<String, dynamic>.from(rawTheme);
      final active = <String>[
        for (final key in const ['homeLogo', 'awayLogo', 'sponsorLogo'])
          if (theme[key] is String &&
              isValidMatchdayLogoId(theme[key] as String))
            theme[key] as String,
      ];
      _deliveredLogos.removeWhere((old) => !active.contains(old));

      final missingUnique = <String>{...active}
          .where((k) => !_deliveredLogos.contains(k))
          .toList();
      final images = <MatchdayLogoPayload>[];
      await Future.wait(
        missingUnique.map((logoKey) async {
          try {
            final bytes = await _withBudget(
              (token) => activeClient.matchdayLogo(
                gameId,
                logoKey,
                cancelToken: token,
              ),
            );
            if (bytes.length <= kMatchdayMaxLogoBytes) {
              images.add((id: logoKey, pngBytes: bytes));
            }
          } catch (_) {
            // Continue without one unavailable image.
          }
        }),
      );

      if (!_disposed && _widgetMounted) {
        _lastFrameAt = _now();
        await sink.postState(data.state, images);
        if (!_disposed) {
          for (final item in images) {
            _deliveredLogos.add(item.id);
          }
        }
      }
    } catch (e) {
      if (!_disposed) {
        final denied = e is MatchdayHttpException && e.isAccessRevoked;
        final stale =
            _lastFrameAt != null &&
            _now().difference(_lastFrameAt!) >= staleClearThreshold;
        if (denied || stale) {
          await _clear();
        }
      }
    } finally {
      if (!_disposed && _widgetMounted) {
        _timer?.cancel();
        _timer = Timer(pollInterval, () => unawaited(_draw()));
      }
    }
  }

  void dispose() {
    if (_disposed) {
      return;
    }
    _disposed = true;
    _widgetMounted = false;
    _timer?.cancel();
    _timer = null;
    final tokens = List<MatchdayCancelToken>.from(_activeTokens);
    _activeTokens.clear();
    for (final token in tokens) {
      token.cancel();
    }
    _deliveredLogos.clear();
    _lastFrameAt = null;
    unawaited(sink.disposeSurface());
  }
}

/// Thin WebView adapter seam for native platform WebViews and deterministic tests.
abstract class MatchdayWebViewDriver {
  Future<void> initialize({
    required NavigationDecision Function(NavigationRequest request)
    onNavigationRequest,
    required void Function(String url) onPageFinished,
    required Future<void> Function(WebViewPermissionRequest request)
    onPermissionRequest,
    void Function(String message)? onWebError,
  });

  Future<void> loadHtmlString(String html, {String? baseUrl});

  Future<void> runJavaScript(String javaScript);

  Widget buildView(BuildContext context);
}

class _FlutterMatchdayWebViewDriver implements MatchdayWebViewDriver {
  WebViewController? _controller;

  @override
  Future<void> initialize({
    required NavigationDecision Function(NavigationRequest request)
    onNavigationRequest,
    required void Function(String url) onPageFinished,
    required Future<void> Function(WebViewPermissionRequest request)
    onPermissionRequest,
    void Function(String message)? onWebError,
  }) async {
    final ctrl = WebViewController(
      onPermissionRequest: (request) {
        unawaited(onPermissionRequest(request));
      },
    );
    await ctrl.setJavaScriptMode(JavaScriptMode.unrestricted);
    try {
      await ctrl.enableZoom(false);
    } catch (_) {}
    try {
      await ctrl.setBackgroundColor(const Color(0xFF0A111F));
    } catch (_) {}
    await ctrl.setNavigationDelegate(
      NavigationDelegate(
        onNavigationRequest: onNavigationRequest,
        onPageFinished: onPageFinished,
        onWebResourceError: (err) {
          onWebError?.call(
            'Matchday WebView error (${err.errorCode}): ${err.description}',
          );
        },
      ),
    );
    _controller = ctrl;
  }

  @override
  Future<void> loadHtmlString(String html, {String? baseUrl}) async {
    final ctrl = _controller;
    if (ctrl != null) {
      await ctrl.loadHtmlString(html, baseUrl: baseUrl);
    }
  }

  @override
  Future<void> runJavaScript(String javaScript) async {
    final ctrl = _controller;
    if (ctrl != null) {
      await ctrl.runJavaScript(javaScript);
    }
  }

  @override
  Widget buildView(BuildContext context) {
    final ctrl = _controller;
    if (ctrl == null) {
      return const SizedBox.shrink();
    }
    return WebViewWidget(controller: ctrl);
  }
}

class _WindowsInAppMatchdayWebViewDriver implements MatchdayWebViewDriver {
  inapp.PlatformInAppWebViewController? _controller;
  String? _pendingHtml;
  String? _pendingBaseUrl;
  NavigationDecision Function(NavigationRequest request)? _onNavigationRequest;
  void Function(String url)? _onPageFinished;
  void Function(String message)? _onWebError;

  @override
  Future<void> initialize({
    required NavigationDecision Function(NavigationRequest request)
    onNavigationRequest,
    required void Function(String url) onPageFinished,
    required Future<void> Function(WebViewPermissionRequest request)
    onPermissionRequest,
    void Function(String message)? onWebError,
  }) async {
    _onNavigationRequest = onNavigationRequest;
    _onPageFinished = onPageFinished;
    _onWebError = onWebError;
  }

  @override
  Future<void> loadHtmlString(String html, {String? baseUrl}) async {
    final ctrl = _controller;
    if (ctrl == null) {
      _pendingHtml = html;
      _pendingBaseUrl = baseUrl;
      return;
    }
    _pendingHtml = null;
    _pendingBaseUrl = null;
    await ctrl.loadData(
      data: html,
      baseUrl: baseUrl != null ? inapp.WebUri(baseUrl) : null,
    );
  }

  @override
  Future<void> runJavaScript(String javaScript) async {
    final ctrl = _controller;
    if (ctrl != null) {
      await ctrl.evaluateJavascript(source: javaScript);
    }
  }

  @override
  Widget buildView(BuildContext context) {
    return WindowsWebViewHost(
      inapp.PlatformInAppWebViewWidgetCreationParams(
        initialSettings: inapp.InAppWebViewSettings(
          javaScriptEnabled: true,
          javaScriptCanOpenWindowsAutomatically: false,
          supportMultipleWindows: false,
          useShouldOverrideUrlLoading: true,
          useOnDownloadStart: true,
          isInspectable: false,
          disableContextMenu: true,
          supportZoom: false,
          allowFileAccessFromFileURLs: false,
          allowUniversalAccessFromFileURLs: false,
        ),
        onWebViewCreated: (ctrl) {
          _controller = ctrl;
          final queuedHtml = _pendingHtml;
          final queuedBase = _pendingBaseUrl;
          _pendingHtml = null;
          _pendingBaseUrl = null;
          if (queuedHtml != null) {
            unawaited(
              ctrl
                  .loadData(
                    data: queuedHtml,
                    baseUrl: queuedBase != null
                        ? inapp.WebUri(queuedBase)
                        : null,
                  )
                  .catchError((Object _) {}),
            );
          }
        },
        shouldOverrideUrlLoading: (ctrl, action) async {
          final rawUrl = action.request.url?.toString() ?? '';
          final decision =
              _onNavigationRequest?.call(
                NavigationRequest(
                  url: rawUrl,
                  isMainFrame: action.isForMainFrame,
                ),
              ) ??
              NavigationDecision.prevent;
          return decision == NavigationDecision.navigate
              ? inapp.NavigationActionPolicy.ALLOW
              : inapp.NavigationActionPolicy.CANCEL;
        },
        onCreateWindow: (ctrl, createWindowAction) async => true,
        onPermissionRequest: (ctrl, request) async => inapp.PermissionResponse(
          resources: request.resources,
          action: inapp.PermissionResponseAction.DENY,
        ),
        onGeolocationPermissionsShowPrompt: (ctrl, origin) async =>
            inapp.GeolocationPermissionShowPromptResponse(
              origin: origin,
              allow: false,
              retain: false,
            ),
        onJsAlert: (ctrl, request) async => inapp.JsAlertResponse(
          handledByClient: true,
          action: inapp.JsAlertResponseAction.CONFIRM,
        ),
        onJsConfirm: (ctrl, request) async => inapp.JsConfirmResponse(
          handledByClient: true,
          action: inapp.JsConfirmResponseAction.CANCEL,
        ),
        onJsPrompt: (ctrl, request) async => inapp.JsPromptResponse(
          handledByClient: true,
          action: inapp.JsPromptResponseAction.CANCEL,
        ),
        onPrintRequest: (ctrl, url, printJobController) async => true,
        onReceivedHttpAuthRequest: (ctrl, challenge) async =>
            inapp.HttpAuthResponse(action: inapp.HttpAuthResponseAction.CANCEL),
        onReceivedServerTrustAuthRequest: (ctrl, challenge) async =>
            inapp.ServerTrustAuthResponse(
              action: inapp.ServerTrustAuthResponseAction.CANCEL,
            ),
        onReceivedClientCertRequest: (ctrl, challenge) async =>
            inapp.ClientCertResponse(
              certificatePath: '',
              action: inapp.ClientCertResponseAction.CANCEL,
            ),
        onLoadResourceWithCustomScheme: (ctrl, request) async => null,
        onDownloadStartRequest: (ctrl, request) {},
        onLoadStop: (ctrl, url) {
          final rawUrl = url?.toString() ?? kMatchdayHostBaseUrl;
          _onPageFinished?.call(rawUrl);
        },
        onReceivedError: (ctrl, request, error) {
          if (request.isForMainFrame == false) return;
          final code = error.type.toNativeValue() ?? -1;
          _onWebError?.call(
            'Matchday WebView error ($code): ${error.description}',
          );
        },
      ),
    );
  }
}

/// Native Flutter Matchday scoreboard display backed by an isolated WebView
/// sandbox (`<iframe sandbox="allow-scripts">`) and private `MessageChannel`.
/// Never exposes device credentials, headers, URLs, or JS bridges to the widget.
class MatchdayDisplay extends StatefulWidget {
  /// Optional test seam for headless widget tests without a platform WebView plugin.
  static MatchdayWebViewDriver Function()? webViewDriverFactoryOverride;

  /// Optional test seam for exercising the Windows WebView2 Matchday driver.
  @visibleForTesting
  static bool? debugIsWindowsOverride;

  final String gameId;
  final MatchdayReadClient? client;
  final void Function(String message)? onWebError;
  final Duration requestBudget;
  final Duration pollInterval;
  final Duration openRetryInterval;
  final Duration staleClearThreshold;
  final DateTime Function()? now;

  const MatchdayDisplay({
    super.key,
    required this.gameId,
    required this.client,
    this.onWebError,
    this.requestBudget = kMatchdayRequestBudget,
    this.pollInterval = kMatchdayPollInterval,
    this.openRetryInterval = kMatchdayOpenRetryInterval,
    this.staleClearThreshold = kMatchdayStaleClearThreshold,
    this.now,
  });

  @override
  State<MatchdayDisplay> createState() => _MatchdayDisplayState();
}

class _MatchdayDisplayState extends State<MatchdayDisplay>
    implements MatchdaySurfaceSink {
  MatchdayWebViewDriver? _driver;
  Completer<bool>? _hostReadyCompleter;
  bool _hostReady = false;
  bool _hasMountedWidget = false;
  MatchdaySessionController? _session;
  String _statusText = kMatchdayConnectingStatus;

  MatchdayWebViewDriver? _createDriver() {
    final overrideFactory = MatchdayDisplay.webViewDriverFactoryOverride;
    if (overrideFactory != null) {
      return overrideFactory();
    }
    final isWindows =
        MatchdayDisplay.debugIsWindowsOverride ?? Platform.isWindows;
    if (isWindows && inapp.InAppWebViewPlatform.instance != null) {
      return _WindowsInAppMatchdayWebViewDriver();
    }
    if (!isWindows && WebViewPlatform.instance != null) {
      return _FlutterMatchdayWebViewDriver();
    }
    return null;
  }

  @override
  void initState() {
    super.initState();
    _initDriverAndSession();
  }

  void _initDriverAndSession() {
    _statusText = kMatchdayConnectingStatus;
    _hostReady = false;
    _hasMountedWidget = false;
    final readyCompleter = Completer<bool>();
    _hostReadyCompleter = readyCompleter;
    final driver = _createDriver();
    _driver = driver;

    if (driver != null) {
      unawaited(() async {
        try {
          await driver.initialize(
            onNavigationRequest: (req) =>
                isAllowedMatchdayNavigationUrl(req.url)
                ? NavigationDecision.navigate
                : NavigationDecision.prevent,
            onPageFinished: (url) {
              if (url.trim() == 'about:blank') {
                return;
              }
              _hostReady = true;
              if (!readyCompleter.isCompleted) {
                readyCompleter.complete(true);
              }
              if (!_hasMountedWidget &&
                  _statusText != kMatchdayConnectingStatus) {
                final jsArg = _encodeJsJsonLiteral(_statusText);
                unawaited(
                  driver
                      .runJavaScript(
                        'if(window.__wsMatchdayHost)window.__wsMatchdayHost.setStatus($jsArg);',
                      )
                      .catchError((_) {}),
                );
              }
            },
            onPermissionRequest: (req) => req.deny(),
            onWebError: widget.onWebError,
          );
          if (!mounted || !identical(_driver, driver)) {
            return;
          }
          setState(() {});
          await driver.loadHtmlString(
            kMatchdayHostShellHtml,
            baseUrl: kMatchdayHostBaseUrl,
          );
        } catch (_) {
          if (mounted) {
            setState(() {
              _driver = null;
            });
          }
          if (!readyCompleter.isCompleted) {
            readyCompleter.complete(false);
          }
        }
      }());
    } else {
      readyCompleter.complete(false);
    }

    _startSession();
  }

  void _startSession() {
    _session?.dispose();
    _hasMountedWidget = false;
    final session = MatchdaySessionController(
      gameId: widget.gameId,
      client: widget.client,
      sink: this,
      requestBudget: widget.requestBudget,
      pollInterval: widget.pollInterval,
      openRetryInterval: widget.openRetryInterval,
      staleClearThreshold: widget.staleClearThreshold,
      now: widget.now,
    );
    _session = session;
    session.start();
  }

  Future<MatchdayWebViewDriver?> _awaitReadyDriver() async {
    final activeDriver = _driver;
    if (activeDriver == null) {
      return null;
    }
    if (_hostReady) {
      return activeDriver;
    }
    final completer = _hostReadyCompleter;
    if (completer == null) {
      return null;
    }
    final ok = await completer.future;
    if (!ok || !mounted || _driver != activeDriver) {
      return null;
    }
    return activeDriver;
  }

  @override
  void setStatus(String status) {
    _hasMountedWidget = false;
    if (mounted && _statusText != status) {
      setState(() {
        _statusText = status;
      });
    } else {
      _statusText = status;
    }
    final activeDriver = _driver;
    if (activeDriver != null && _hostReady) {
      final jsArg = _encodeJsJsonLiteral(status);
      unawaited(
        activeDriver
            .runJavaScript(
              'if(window.__wsMatchdayHost)window.__wsMatchdayHost.setStatus($jsArg);',
            )
            .catchError((_) {}),
      );
    }
  }

  @override
  Future<void> mountWidget(String widgetHtml) async {
    _hasMountedWidget = true;
    final activeDriver = await _awaitReadyDriver();
    if (activeDriver == null) {
      return;
    }
    final jsArg = _encodeJsJsonLiteral(widgetHtml);
    await activeDriver.runJavaScript(
      'if(window.__wsMatchdayHost)window.__wsMatchdayHost.mountWidget($jsArg);',
    );
  }

  @override
  Future<void> postState(
    Map<String, dynamic> state,
    List<MatchdayLogoPayload> images,
  ) async {
    final activeDriver = await _awaitReadyDriver();
    if (activeDriver == null) {
      return;
    }
    final payload = <String, dynamic>{
      'state': state,
      'images': <List<String>>[
        for (final item in images)
          <String>[item.id, base64Encode(item.pngBytes)],
      ],
    };
    final jsArg = _encodeJsJsonLiteral(payload);
    await activeDriver.runJavaScript(
      'if(window.__wsMatchdayHost)window.__wsMatchdayHost.postState($jsArg);',
    );
  }

  @override
  Future<void> postClear() async {
    final activeDriver = await _awaitReadyDriver();
    if (activeDriver == null) {
      return;
    }
    await activeDriver.runJavaScript(
      'if(window.__wsMatchdayHost)window.__wsMatchdayHost.postClear();',
    );
  }

  @override
  Future<void> disposeSurface() async {
    final activeDriver = _driver;
    if (activeDriver != null && _hostReady) {
      try {
        await activeDriver.runJavaScript(
          'if(window.__wsMatchdayHost)window.__wsMatchdayHost.dispose();',
        );
      } catch (_) {}
    }
  }

  @override
  void didUpdateWidget(covariant MatchdayDisplay oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.gameId != widget.gameId ||
        oldWidget.client != widget.client) {
      _startSession();
    }
  }

  @override
  void dispose() {
    final completer = _hostReadyCompleter;
    if (completer != null && !completer.isCompleted) {
      completer.complete(false);
    }
    final activeSession = _session;
    _session = null;
    activeSession?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final activeDriver = _driver;
    if (activeDriver != null) {
      return IgnorePointer(
        ignoring: true,
        child: ColoredBox(
          color: const Color(0xFF0A111F),
          child: activeDriver.buildView(context),
        ),
      );
    }
    return IgnorePointer(
      ignoring: true,
      child: ColoredBox(
        color: const Color(0xFF0A111F),
        child: Center(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Text(
              _statusText,
              textAlign: TextAlign.center,
              style: const TextStyle(color: Color(0xFFA9B5CA), fontSize: 16),
            ),
          ),
        ),
      ),
    );
  }
}
