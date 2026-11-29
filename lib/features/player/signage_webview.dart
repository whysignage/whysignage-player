import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:webview_flutter/webview_flutter.dart';

import '../../core/cache/html5_bundle_server.dart';
import 'interactive_controller.dart';

typedef DeeplinkHandler = void Function(Uri uri);

/// Store-Safe WebView adapter supporting whysignage:// allowlist interception,
/// automatic WhySignage JS SDK injection, and Linux offscreen PoC fallback.
class SignageWebView extends StatefulWidget {
  static const String sdkScript = kWhySignageSdkJs;

  final String url;
  final String baseUrl;
  final bool interactive;
  final List<String> allowedActions;
  final DeeplinkHandler? onDeeplink;
  final void Function(String message)? onWebError;
  final int sessionResetVersion;

  const SignageWebView({
    super.key,
    required this.url,
    this.baseUrl = '',
    this.interactive = false,
    this.allowedActions = const [],
    this.onDeeplink,
    this.onWebError,
    this.sessionResetVersion = 0,
  });

  static bool isBridgeActionAllowed(Uri uri, List<String> allowedActions) {
    final host = uri.host.toLowerCase();
    if (host == 'ai' || host == 'sensors') {
      if (allowedActions.isEmpty) return true;
      return allowedActions.any((a) {
            final clean = a.trim().toLowerCase();
            return clean == host || clean == '$host.*' || clean == '*';
          }) ||
          InteractiveController.isActionAllowed(uri, allowedActions);
    }
    return InteractiveController.isActionAllowed(uri, allowedActions);
  }

  /// Resolves relative paths (e.g. `/api/v1/device/html5/...`) against [baseUrl].
  static Uri? resolveTargetUri(String rawUrl, {String baseUrl = ''}) {
    final trimmed = rawUrl.trim();
    if (trimmed.isEmpty) return null;
    if (trimmed.startsWith('/') && baseUrl.trim().isNotEmpty) {
      final cleanBase = baseUrl.trim().replaceAll(RegExp(r'/+$'), '');
      return Uri.tryParse('$cleanBase$trimmed');
    }
    return Uri.tryParse(trimmed);
  }

  /// Evaluates whether a whysignage:// URI is permitted by the zone's allowlist.
  static bool isActionAllowed(Uri uri, List<String> allowedActions) {
    return InteractiveController.isActionAllowed(uri, allowedActions);
  }

  /// Performs complete kiosk WebView privacy cleanup (cache, localStorage, cookies, sessionStorage, scroll).
  static Future<void> performSessionCleanup({
    required Future<void> Function() clearCache,
    required Future<void> Function() clearLocalStorage,
    required Future<bool> Function() clearCookies,
    required Future<void> Function(int x, int y) scrollTo,
    required Future<void> Function(String js) runJavaScript,
  }) async {
    Future<void> safeRun(Future<dynamic> Function() fn) async {
      try {
        await fn();
      } catch (_) {
        // Platform WebView backend may omit optional reset APIs; continue remaining cleanup steps.
      }
    }

    await safeRun(clearCache);
    await safeRun(clearLocalStorage);
    await safeRun(clearCookies);
    await safeRun(() => scrollTo(0, 0));
    await safeRun(
      () => runJavaScript(
        'try{window.scrollTo(0,0);sessionStorage.clear();}catch(e){}',
      ),
    );
  }

  /// Parses postMessage / JavaScriptChannel JSON bridge payloads into whysignage:// URIs.
  static Uri? parseBridgeMessage(String raw) {
    try {
      final decoded = jsonDecode(raw);
      if (decoded is Map<String, dynamic>) {
        final rawUri = (decoded['uri'] ?? decoded['deeplinkUri']) as String?;
        if (rawUri != null && rawUri.startsWith('whysignage://')) {
          return Uri.tryParse(rawUri);
        }
        final action = decoded['action'] as String?;
        if (action != null && action.isNotEmpty) {
          final cleanAction = action.replaceAll('.', '/').replaceFirst(RegExp(r'^/+'), '');
          final paramsRaw = decoded['params'] ?? decoded['payload'];
          final qp = <String, String>{};
          if (paramsRaw is Map) {
            for (final entry in paramsRaw.entries) {
              if (entry.value != null) {
                qp[entry.key.toString()] = entry.value.toString();
              }
            }
          }
          final parts = cleanAction.split('/');
          final host = parts.first;
          final pathSegs = parts.length > 1 ? parts.sublist(1) : const <String>[];
          return Uri(
            scheme: 'whysignage',
            host: host,
            pathSegments: pathSegs,
            queryParameters: qp.isEmpty ? null : qp,
          );
        }
      }
    } catch (_) {
      final trimmed = raw.trim();
      if (trimmed.startsWith('whysignage://')) {
        return Uri.tryParse(trimmed);
      }
    }
    return null;
  }

  @override
  State<SignageWebView> createState() => _SignageWebViewState();
}

class _SignageWebViewState extends State<SignageWebView> {
  WebViewController? _controller;

  bool get _supportsInlineWebView =>
      Platform.isAndroid || Platform.isIOS || Platform.isMacOS || Platform.isWindows;

  void _handleBridgeRawMessage(String raw) {
    final uri = SignageWebView.parseBridgeMessage(raw);
    if (uri != null &&
        SignageWebView.isBridgeActionAllowed(uri, widget.allowedActions)) {
      widget.onDeeplink?.call(uri);
    }
  }

  Future<void> _loadCurrentTarget(WebViewController ctrl) async {
    var effectiveUrl = widget.url;
    if (effectiveUrl.startsWith('/api/v1/device/')) {
      effectiveUrl = await LocalHtml5BundleServer.instance.resolveSignedProxyUrl(effectiveUrl);
    }
    final parsed = SignageWebView.resolveTargetUri(effectiveUrl, baseUrl: widget.baseUrl);
    if (parsed != null && mounted) {
      await ctrl.loadRequest(parsed);
    }
  }

  @override
  void initState() {
    super.initState();
    if (_supportsInlineWebView) {
      try {
        final ctrl = WebViewController();
        ctrl
          ..setJavaScriptMode(JavaScriptMode.unrestricted)
          ..setNavigationDelegate(
            NavigationDelegate(
              onNavigationRequest: (req) {
                final uri = Uri.tryParse(req.url);
                if (uri != null && uri.scheme == 'whysignage') {
                  if (SignageWebView.isBridgeActionAllowed(uri, widget.allowedActions)) {
                    widget.onDeeplink?.call(uri);
                  }
                  return NavigationDecision.prevent;
                }
                return NavigationDecision.navigate;
              },
              onWebResourceError: (err) {
                widget.onWebError?.call('WebView error (${err.errorCode}): ${err.description}');
              },
              onPageFinished: (_) {
                ctrl.runJavaScript(kWhySignageSdkJs);
              },
            ),
          )
          ..addJavaScriptChannel(
            'WhySignageBridge',
            onMessageReceived: (JavaScriptMessage msg) => _handleBridgeRawMessage(msg.message),
          )
          ..addJavaScriptChannel(
            'WhySignageNative',
            onMessageReceived: (JavaScriptMessage msg) => _handleBridgeRawMessage(msg.message),
          );
        unawaited(_loadCurrentTarget(ctrl));
        _controller = ctrl;
      } catch (_) {
        // Fallback cleanly in widget test environments without platform WebView impl.
        _controller = null;
      }
    }
  }

  @override
  void didUpdateWidget(covariant SignageWebView oldWidget) {
    super.didUpdateWidget(oldWidget);
    final ctrl = _controller;
    if (ctrl == null) return;
    if (oldWidget.sessionResetVersion != widget.sessionResetVersion) {
      final parsed = SignageWebView.resolveTargetUri(widget.url, baseUrl: widget.baseUrl);
      unawaited(() async {
        await SignageWebView.performSessionCleanup(
          clearCache: ctrl.clearCache,
          clearLocalStorage: ctrl.clearLocalStorage,
          clearCookies: () => WebViewCookieManager().clearCookies(),
          scrollTo: ctrl.scrollTo,
          runJavaScript: ctrl.runJavaScript,
        );
        if (mounted && parsed != null) {
          await ctrl.loadRequest(parsed);
        }
      }());
    } else if (oldWidget.url != widget.url || oldWidget.baseUrl != widget.baseUrl) {
      final parsed = SignageWebView.resolveTargetUri(widget.url, baseUrl: widget.baseUrl);
      if (parsed != null) {
        ctrl.loadRequest(parsed);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_controller != null) {
      return IgnorePointer(
        ignoring: !widget.interactive,
        child: WebViewWidget(controller: _controller!),
      );
    }

    // Linux Desktop offscreen texture / headless fallback representation (see docs/LINUX_POC.md).
    return IgnorePointer(
      ignoring: !widget.interactive,
      child: Container(
        color: const Color(0xCC0F172A),
        padding: const EdgeInsets.all(16),
        child: Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.public, color: Color(0xFF818CF8), size: 32),
              const SizedBox(height: 8),
              const Text(
                'WebView / Plugin Widget',
                style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold),
              ),
              const SizedBox(height: 4),
              Text(
                widget.url,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(color: Color(0xFF94A3B8), fontSize: 12),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
