import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:webview_flutter/webview_flutter.dart';

import '../../core/cache/html5_bundle_server.dart';
import 'interactive_controller.dart';

typedef DeeplinkHandler = void Function(Uri uri);
typedef BridgeRequestHandler = Future<dynamic> Function(
  String action,
  Map<String, dynamic> params,
);

/// Store-Safe WebView adapter supporting whysignage:// allowlist interception,
/// automatic WhySignage JS SDK injection, and Linux offscreen PoC fallback.
class SignageWebView extends StatefulWidget {
  static const String sdkScript = kWhySignageSdkJs;

  final String url;
  final String baseUrl;
  final bool interactive;
  final List<String> allowedActions;
  final DeeplinkHandler? onDeeplink;
  final BridgeRequestHandler? onBridgeRequest;
  final void Function(String message)? onWebError;
  final int sessionResetVersion;

  const SignageWebView({
    super.key,
    required this.url,
    this.baseUrl = '',
    this.interactive = false,
    this.allowedActions = const [],
    this.onDeeplink,
    this.onBridgeRequest,
    this.onWebError,
    this.sessionResetVersion = 0,
  });

  static bool isBridgeActionAllowed(Uri uri, List<String> allowedActions) {
    final host = uri.host.toLowerCase();
    if (host == 'ai' || host == 'sensors' || host == 'kv' || host == 'http') {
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
  static final Map<String, dynamic> _localKvStore = <String, dynamic>{};
  WebViewController? _controller;

  bool get _supportsInlineWebView =>
      Platform.isAndroid || Platform.isIOS || Platform.isMacOS || Platform.isWindows;

  void _handleBridgeRawMessage(String raw) {
    try {
      final decoded = jsonDecode(raw);
      if (decoded is Map<String, dynamic>) {
        final reqId = decoded['requestId'] as String?;
        final action = (decoded['action'] as String? ?? '').trim();
        if (reqId != null && reqId.isNotEmpty && action.isNotEmpty) {
          final rawParams = decoded['params'];
          final params = rawParams is Map
              ? Map<String, dynamic>.from(rawParams)
              : <String, dynamic>{};
          unawaited(_dispatchBridgeRequest(reqId, action, params));
          return;
        }
      }
    } catch (_) {}

    final uri = SignageWebView.parseBridgeMessage(raw);
    if (uri != null &&
        SignageWebView.isBridgeActionAllowed(uri, widget.allowedActions)) {
      widget.onDeeplink?.call(uri);
    }
  }

  Future<void> _dispatchBridgeRequest(
    String requestId,
    String action,
    Map<String, dynamic> params,
  ) async {
    final syntheticUri = Uri(
      scheme: 'whysignage',
      host: action.split('.').first.toLowerCase(),
      pathSegments: action.split('.').skip(1).toList(),
    );
    if (!SignageWebView.isBridgeActionAllowed(syntheticUri, widget.allowedActions)) {
      _resolveJsBridge(requestId, 'Action not allowed: $action', null);
      return;
    }
    try {
      dynamic result;
      if (widget.onBridgeRequest != null) {
        result = await widget.onBridgeRequest!(action, params);
      } else {
        result = await _handleDefaultBridgeRequest(action, params);
      }
      _resolveJsBridge(requestId, null, result);
    } catch (err) {
      _resolveJsBridge(requestId, err.toString(), null);
    }
  }

  Future<dynamic> _handleDefaultBridgeRequest(
    String action,
    Map<String, dynamic> params,
  ) async {
    switch (action) {
      case 'kv.get':
        final key = (params['key'] ?? '').toString();
        return _localKvStore[key];
      case 'kv.set':
        final key = (params['key'] ?? '').toString();
        _localKvStore[key] = params['value'];
        return true;
      case 'kv.remove':
      case 'kv.delete':
        final key = (params['key'] ?? '').toString();
        _localKvStore.remove(key);
        return true;
      case 'kv.clear':
        _localKvStore.clear();
        return true;
      case 'ai.getTelemetry':
        return <String, dynamic>{'active': false, 'audience_count': 0};
      case 'sensors.getState':
        return <String, dynamic>{'sensors': const <String, dynamic>{}};
      case 'http.fetch':
        final rawUrl = (params['url'] ?? '').toString().trim();
        final uri = Uri.tryParse(rawUrl);
        if (uri == null || (uri.scheme != 'http' && uri.scheme != 'https')) {
          throw ArgumentError('Unsupported URL scheme');
        }
        final host = uri.host.toLowerCase();
        if (host == 'localhost' || host == '127.0.0.1' || host == '::1') {
          throw StateError('Loopback fetch blocked');
        }
        final client = HttpClient()..connectionTimeout = const Duration(seconds: 8);
        try {
          final method = (params['method'] ?? 'GET').toString().toUpperCase();
          final req = await client.openUrl(method, uri);
          final hdrs = params['headers'];
          if (hdrs is Map) {
            hdrs.forEach((k, v) {
              if (v != null) req.headers.set(k.toString(), v.toString());
            });
          }
          final body = params['body'];
          if (body != null) {
            req.write(body is String ? body : jsonEncode(body));
          }
          final resp = await req.close();
          final bytes = await resp.fold<List<int>>(<int>[], (a, b) => a..addAll(b));
          return <String, dynamic>{
            'status': resp.statusCode,
            'ok': resp.statusCode >= 200 && resp.statusCode < 300,
            'body': utf8.decode(bytes, allowMalformed: true),
          };
        } finally {
          client.close(force: true);
        }
      default:
        throw UnsupportedError('Unsupported bridge request: $action');
    }
  }

  void _resolveJsBridge(String requestId, String? error, dynamic result) {
    final ctrl = _controller;
    if (ctrl == null || !mounted) return;
    final js =
        'window.__wsBridgeResolve && window.__wsBridgeResolve(${jsonEncode(requestId)}, ${jsonEncode(error)}, ${jsonEncode(result)});';
    unawaited(ctrl.runJavaScript(js));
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
      unawaited(() async {
        await SignageWebView.performSessionCleanup(
          clearCache: ctrl.clearCache,
          clearLocalStorage: ctrl.clearLocalStorage,
          clearCookies: () => WebViewCookieManager().clearCookies(),
          scrollTo: ctrl.scrollTo,
          runJavaScript: ctrl.runJavaScript,
        );
        if (mounted) {
          await _loadCurrentTarget(ctrl);
        }
      }());
    } else if (oldWidget.url != widget.url || oldWidget.baseUrl != widget.baseUrl) {
      unawaited(_loadCurrentTarget(ctrl));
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
