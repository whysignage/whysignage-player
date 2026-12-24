import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path_provider/path_provider.dart';
import 'package:webview_flutter/webview_flutter.dart';

import '../../core/cache/html5_bundle_server.dart';
import '../../core/edge_ai/edge_plugin_sdk.dart';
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
  final String zoneId;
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
    this.zoneId = 'main',
    this.interactive = false,
    this.allowedActions = const [],
    this.onDeeplink,
    this.onBridgeRequest,
    this.onWebError,
    this.sessionResetVersion = 0,
  });

  /// Broadcasts an inbound SDK bridge event (e.g. `audio.track_changed`) to all active WebViews.
  static final StreamController<Map<String, dynamic>> _globalEventController =
      StreamController<Map<String, dynamic>>.broadcast();

  static Stream<Map<String, dynamic>> get globalEventsStream => _globalEventController.stream;

  static void emitGlobalEvent(String eventName, dynamic payload) {
    _globalEventController.add(<String, dynamic>{
      'event': eventName,
      'payload': payload,
    });
  }

  /// Optional directory override for zone-scoped persistent bridge KV storage (useful in tests).
  static Directory? kvStorageDirOverride;
  static final Map<String, Map<String, dynamic>> _kvStoreByZone = <String, Map<String, dynamic>>{};

  static String _sanitizeZoneKey(String zoneId) {
    final clean = zoneId.trim().replaceAll(RegExp(r'[^a-zA-Z0-9_-]'), '_');
    return clean.isEmpty ? 'main' : clean;
  }

  static Future<File> _kvFileForZone(String zoneId) async {
    final dir = kvStorageDirOverride ??
        Directory('${(await getApplicationSupportDirectory()).path}/isolated-widget-storage');
    return File('${dir.path}/zone_${_sanitizeZoneKey(zoneId)}.json');
  }

  static Future<Map<String, dynamic>> _loadZoneKv(String zoneId) async {
    final key = _sanitizeZoneKey(zoneId);
    final existing = _kvStoreByZone[key];
    if (existing != null) return existing;
    final loaded = <String, dynamic>{};
    try {
      final file = await _kvFileForZone(key);
      if (await file.exists() && await file.length() <= 512 * 1024) {
        final raw = await file.readAsString();
        final decoded = jsonDecode(raw);
        if (decoded is Map) {
          decoded.forEach((k, v) => loaded[k.toString()] = v);
        }
      }
    } catch (_) {}
    _kvStoreByZone[key] = loaded;
    return loaded;
  }

  static Future<void> _persistZoneKv(String zoneId, Map<String, dynamic> map) async {
    final key = _sanitizeZoneKey(zoneId);
    final encoded = jsonEncode(map);
    if (utf8.encode(encoded).length > 512 * 1024) throw StateError('Widget storage quota exceeded');
    try {
      final file = await _kvFileForZone(key);
      await file.parent.create(recursive: true);
      await file.writeAsString(encoded, flush: true);
    } catch (_) {
      // Preserve volatile storage when platform storage is unavailable.
    }
    _kvStoreByZone[key] = map;
  }

  /// Resolves effective allowedActions for a web/plugin zone item.
  /// Preserves explicit zone-level restrictions when configured; when empty,
  /// derives declared permissions for official device-signed AI plugins.
  static List<String> resolveEffectiveAllowedActions({
    required List<String> zoneAllowedActions,
    String? itemRawUrl,
    String? activeUrl,
  }) {
    if (zoneAllowedActions.isNotEmpty) {
      return zoneAllowedActions;
    }
    final target = Uri.tryParse(activeUrl ?? '');
    if (target == null || !LocalHtml5BundleServer.instance.isIsolatedContent(target)) {
      return const [];
    }
    final parts = target.pathSegments;
    final id = parts.length >= 3 && parts.first == 'plugins' ? parts[1] : '';
    if (id == 'com.whysignage.ai-voice-kiosk') {
      return const ['ai.voice.local', 'wayfinder.open', 'events.emit', 'locale.set'];
    }
    if (id == 'com.whysignage.ai-audience-counter') {
      return const ['ai.vision.anonymous', 'events.emit', 'storage.kv', 'locale.set'];
    }
    return const [];
  }

  /// Strictly enforces zero-trust deny-by-default permissions for WebView microphone/camera requests.
  static bool isWebViewPermissionAllowed(
    Set<WebViewPermissionResourceType> types,
    List<String> allowedActions,
  ) {
    if (types.isEmpty || allowedActions.isEmpty) return false;
    final cleanAllowed = allowedActions
        .map((a) => a.trim().toLowerCase())
        .where((a) => a.isNotEmpty)
        .toSet();
    if (cleanAllowed.contains('*')) return true;

    for (final t in types) {
      if (t == WebViewPermissionResourceType.microphone) {
        final ok = cleanAllowed.contains('ai') ||
            cleanAllowed.contains('ai.*') ||
            cleanAllowed.contains('ai.voice.local');
        if (!ok) return false;
      } else if (t == WebViewPermissionResourceType.camera) {
        final ok = cleanAllowed.contains('ai') ||
            cleanAllowed.contains('ai.*') ||
            cleanAllowed.contains('ai.vision.anonymous');
        if (!ok) return false;
      } else {
        return false;
      }
    }
    return true;
  }

  /// Test seam for overriding Android OS permission prompt behavior in headless tests.
  static Future<bool> Function({bool camera, bool microphone})?
      osPermissionRequesterOverride;

  /// Enforces zone manifest allowlist first, then prompts Android OS runtime permissions if needed.
  static Future<bool> handleWebViewPermissionRequest({
    required Set<WebViewPermissionResourceType> types,
    required List<String> allowedActions,
    required Future<void> Function() grant,
    required Future<void> Function() deny,
  }) async {
    if (!isWebViewPermissionAllowed(types, allowedActions)) {
      await deny();
      return false;
    }
    final needsCamera = types.contains(WebViewPermissionResourceType.camera);
    final needsMicrophone =
        types.contains(WebViewPermissionResourceType.microphone);
    final requester = osPermissionRequesterOverride ??
        ({bool camera = false, bool microphone = false}) =>
            const DeviceMediaPermissionBridge().ensurePermissions(
              camera: camera,
              microphone: microphone,
            );
    final granted = await requester(
      camera: needsCamera,
      microphone: needsMicrophone,
    );
    if (granted) {
      await grant();
      return true;
    }
    await deny();
    return false;
  }

  /// Strictly enforces zero-trust deny-by-default permissions for sensitive bridge capabilities.
  static bool isBridgeActionAllowed(Uri uri, List<String> allowedActions) {
    if (allowedActions.isEmpty) return false;
    final cleanAllowed = allowedActions
        .map((a) => a.trim().toLowerCase())
        .where((a) => a.isNotEmpty)
        .toSet();
    if (cleanAllowed.contains('*')) return true;

    final host = uri.host.toLowerCase();
    final segs = uri.pathSegments.map((s) => s.toLowerCase()).join('.');
    final full = segs.isEmpty ? host : '$host.$segs';

    if (host == 'ai') {
      return cleanAllowed.any(
        (a) => a == 'ai' || a == 'ai.*' || a == 'ai.vision.anonymous' || a == 'ai.voice.local' || a == full,
      );
    }
    if (host == 'sensors') {
      return cleanAllowed.any(
        (a) => a == 'sensors' || a == 'sensors.*' || a == 'sensors.read' || a == full,
      );
    }
    if (host == 'kv' || host == 'storage') {
      if (cleanAllowed.any((a) => a == 'kv' || a == 'kv.*' || a == 'storage' || a == 'storage.*' || a == full)) {
        return true;
      }
      if (full.startsWith('storage.') && cleanAllowed.contains('kv.${full.substring(8)}')) {
        return true;
      }
      if (full.startsWith('kv.') && cleanAllowed.contains('storage.${full.substring(3)}')) {
        return true;
      }
      return false;
    }
    if (host == 'http' || host == 'network') {
      return cleanAllowed.any(
        (a) => a == 'http' || a == 'http.*' || a == 'http.fetch' || a == 'network' || a == 'network.*' || a == 'network.http' || a == full,
      );
    }
    if (host == 'videowall' || host == 'sync') {
      return cleanAllowed.any(
        (a) => a == 'videowall' || a == 'videowall.*' || a == 'sync' || a == 'sync.*' || a == full,
      );
    }
    return InteractiveController.isActionAllowed(uri, allowedActions);
  }

  /// Checks whether an [InternetAddress] is loopback, private, link-local, metadata, ULA, or CGNAT.
  static bool isPrivateOrReservedIp(InternetAddress addr) {
    final raw = addr.rawAddress;
    if (addr.type == InternetAddressType.IPv4 && raw.length == 4) {
      final b0 = raw[0];
      final b1 = raw[1];
      if (b0 == 0 || b0 == 10 || b0 == 127) return true;
      if (b0 == 169 && b1 == 254) return true;
      if (b0 == 172 && b1 >= 16 && b1 <= 31) return true;
      if (b0 == 192 && b1 == 168) return true;
      if (b0 == 100 && b1 >= 64 && b1 <= 127) return true;
      if (b0 >= 224) return true;
      return false;
    }
    if (addr.type == InternetAddressType.IPv6 && raw.length == 16) {
      final isZero = raw.every((b) => b == 0);
      if (isZero) return true;
      final isLoopback = raw.take(15).every((b) => b == 0) && raw[15] == 1;
      if (isLoopback) return true;
      // IPv4-mapped IPv6 ::ffff:a.b.c.d
      final isV4Mapped =
          raw.take(10).every((b) => b == 0) && raw[10] == 0xff && raw[11] == 0xff;
      if (isV4Mapped) {
        final v4 = InternetAddress.fromRawAddress(Uint8List.fromList(raw.sublist(12)));
        return isPrivateOrReservedIp(v4);
      }
      // Link-local fe80::/10
      if (raw[0] == 0xfe && (raw[1] & 0xc0) == 0x80) return true;
      // ULA fc00::/7
      if ((raw[0] & 0xfe) == 0xfc) return true;
      // Multicast ff00::/8
      if (raw[0] == 0xff) return true;
      return false;
    }
    return true;
  }

  /// Synchronous syntactic SSRF check prior to DNS resolution.
  static bool isSafeBridgeHttpUri(Uri? uri) {
    if (uri == null || (uri.scheme != 'http' && uri.scheme != 'https')) {
      return false;
    }
    var host = uri.host.trim().toLowerCase();
    if (host.isEmpty) return false;
    if (host.startsWith('[') && host.endsWith(']')) {
      host = host.substring(1, host.length - 1);
    }
    if (host == 'localhost' ||
        host.endsWith('.localhost') ||
        host.endsWith('.local') ||
        host.endsWith('.internal')) {
      return false;
    }
    final parsed = InternetAddress.tryParse(host);
    if (parsed != null && isPrivateOrReservedIp(parsed)) {
      return false;
    }
    return true;
  }

  /// Default bridge request handler for zone-scoped KV/storage, SSRF-guarded HTTP, and fallback telemetry.
  static Future<dynamic> handleDefaultBridgeRequest(
    String action,
    Map<String, dynamic> params, {
    String zoneId = 'main',
  }) async {
    switch (action) {
      case 'kv.get':
      case 'storage.get':
        final store = Map<String, dynamic>.of(await _loadZoneKv(zoneId));
        final key = (params['key'] ?? '').toString();
        return store[key];
      case 'kv.set':
      case 'storage.set':
        final store = Map<String, dynamic>.of(await _loadZoneKv(zoneId));
        final key = (params['key'] ?? '').toString();
        store[key] = params['value'];
        await _persistZoneKv(zoneId, store);
        return true;
      case 'kv.remove':
      case 'kv.delete':
      case 'storage.remove':
      case 'storage.delete':
        final store = Map<String, dynamic>.of(await _loadZoneKv(zoneId));
        final key = (params['key'] ?? '').toString();
        store.remove(key);
        await _persistZoneKv(zoneId, store);
        return true;
      case 'kv.clear':
      case 'storage.clear':
        final store = Map<String, dynamic>.of(await _loadZoneKv(zoneId));
        store.clear();
        await _persistZoneKv(zoneId, store);
        return true;
      case 'kv.list':
      case 'storage.list':
        final store = Map<String, dynamic>.of(await _loadZoneKv(zoneId));
        return store.keys.toList()..sort();
      case 'ai.getTelemetry':
        return <String, dynamic>{'active': false, 'occupancy_count': 0};
      case 'sensors.getState':
        return <String, dynamic>{'sensors': const <String, dynamic>{}};
      case 'videowall.syncStatus':
        return <String, dynamic>{
          'synced': false,
          'offset_ms': 0,
          'clock_utc_ms': DateTime.now().toUtc().millisecondsSinceEpoch,
        };
      case 'http.fetch':
      case 'network.http':
        final rawUrl = (params['url'] ?? '').toString().trim();
        final uri = Uri.tryParse(rawUrl);
        if (!isSafeBridgeHttpUri(uri)) {
          throw StateError('Blocked unsafe HTTP bridge target: $rawUrl');
        }
        if (uri!.userInfo.isNotEmpty) throw StateError('Credentials in bridge URLs are not permitted');
        final cleanHost = uri.host.replaceAll('[', '').replaceAll(']', '');
        final numeric = InternetAddress.tryParse(cleanHost);
        final resolved = numeric != null ? [numeric] :
            await InternetAddress.lookup(cleanHost).timeout(const Duration(seconds: 5));
        if (resolved.isEmpty || resolved.any(isPrivateOrReservedIp)) {
          throw StateError('Blocked private/reserved bridge target');
        }
        final client = HttpClient()
          ..connectionTimeout = const Duration(seconds: 8)
          ..findProxy = ((_) => 'DIRECT')
          ..connectionFactory = (target, proxyHost, proxyPort) {
            if (proxyHost != null || proxyPort != null ||
                target.host != uri.host || target.port != uri.port) {
              throw StateError('Bridge destination changed');
            }
            // Connect only to an address from the validated lookup. HttpClient
            // still uses the original URL host for SNI/certificate verification.
            return Socket.startConnect(resolved.first, target.port);
          };
        try {
          final method = (params['method'] ?? 'GET').toString().toUpperCase();
          if (!const {'GET', 'HEAD', 'POST', 'PUT', 'PATCH', 'DELETE'}.contains(method)) {
            throw StateError('HTTP bridge method denied');
          }
          final req = await client.openUrl(method, uri).timeout(const Duration(seconds: 8));
          req.followRedirects = false;
          final hdrs = params['headers'];
          if (hdrs is Map) {
            hdrs.forEach((k, v) {
              final name = k.toString().toLowerCase();
              if (v != null && const {'accept', 'authorization', 'content-type'}.contains(name)) {
                req.headers.set(name, v.toString());
              }
            });
          }
          final body = params['body'];
          if (body != null) {
            final bytes = utf8.encode(body is String ? body : jsonEncode(body));
            if (bytes.length > 1024 * 1024) throw StateError('HTTP bridge request too large');
            req.add(bytes);
          }
          final resp = await req.close().timeout(const Duration(seconds: 8));
          final response = BytesBuilder(copy: false);
          await resp.forEach((chunk) {
            if (response.length + chunk.length > 4 * 1024 * 1024) {
              throw StateError('HTTP bridge response too large');
            }
            response.add(chunk);
          }).timeout(const Duration(seconds: 8));
          final bytes = response.takeBytes();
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
  StreamSubscription<Map<String, dynamic>>? _globalEventSub;
  Uri? _trustedDocument;
  String? _bridgeCapability;

  bool _isTrustedDocument(Uri? uri) =>
      uri != null && _trustedDocument != null && uri.hasAuthority &&
      uri.origin == _trustedDocument!.origin &&
      LocalHtml5BundleServer.instance.isIsolatedContent(uri);


  bool get _supportsInlineWebView =>
      WebViewPlatform.instance != null &&
      (Platform.isAndroid || Platform.isIOS || Platform.isMacOS || Platform.isWindows);

  void _handleBridgeRawMessage(String raw) {
    final capability = _bridgeCapability;
    if (capability == null || raw.length > 64 * 1024) return;
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map<String, dynamic> || decoded['capability'] != capability) return;
      final reqId = decoded['requestId'] as String?;
      final action = (decoded['action'] as String? ?? '').trim();
      if (reqId != null && reqId.isNotEmpty && action.isNotEmpty) {
        final rawParams = decoded['params'];
        final params = rawParams is Map ? Map<String, dynamic>.from(rawParams) : <String, dynamic>{};
        unawaited(_dispatchBridgeRequest(reqId, action, params));
        return;
      }
      final uri = SignageWebView.parseBridgeMessage(raw);
      if (uri != null && SignageWebView.isBridgeActionAllowed(uri, widget.allowedActions)) {
        widget.onDeeplink?.call(uri);
      }
    } catch (_) {}
  }

  Future<void> _dispatchBridgeRequest(
    String requestId,
    String action,
    Map<String, dynamic> params,
  ) async {
    final capability = _bridgeCapability;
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
      final trusted = _trustedDocument;
      final scope = trusted == null ? null : LocalHtml5BundleServer.instance.contentIsolationScope(trusted);
      if (scope == null) return;
      final isolatedZone = sha256.convert(utf8.encode(jsonEncode([scope, widget.zoneId]))).toString();
      if (action.startsWith('kv.') || action.startsWith('storage.') ||
          action == 'http.fetch' || action == 'network.http' || widget.onBridgeRequest == null) {
        result = await SignageWebView.handleDefaultBridgeRequest(action, params, zoneId: isolatedZone);
      } else {
        result = await widget.onBridgeRequest!(action, {
          ...params,
          '_trusted_zone_actions': widget.allowedActions,
        });
      }
      if (capability == _bridgeCapability) _resolveJsBridge(requestId, null, result);
    } catch (err) {
      if (capability == _bridgeCapability) _resolveJsBridge(requestId, err.toString(), null);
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
    if (parsed != null && mounted &&
        (const {'https', 'http'}.contains(parsed.scheme) || parsed.toString() == 'about:blank')) {
      _bridgeCapability = null;
      _trustedDocument = LocalHtml5BundleServer.instance.isIsolatedContent(parsed) ? parsed : null;
      await ctrl.loadRequest(parsed);
    }
  }

  @override
  void initState() {
    super.initState();
    if (_supportsInlineWebView) {
      try {
        final ctrl = WebViewController(
          onPermissionRequest: (WebViewPermissionRequest request) {
            // The portable WebView API omits request origin/frame. Native
            // plugin bridge actions are gated separately; anonymous requests
            // must not inherit camera/mic permissions.
            unawaited(request.deny());
          },
        );
        ctrl
          ..setJavaScriptMode(JavaScriptMode.unrestricted)
          ..setNavigationDelegate(
            NavigationDelegate(
              onNavigationRequest: (req) {
                final uri = Uri.tryParse(req.url);
                if (uri == null) return NavigationDecision.prevent;
                if (_trustedDocument != null && !_isTrustedDocument(uri)) {
                  return NavigationDecision.prevent;
                }
                return const {'http', 'https'}.contains(uri.scheme) || uri.toString() == 'about:blank'
                    ? NavigationDecision.navigate : NavigationDecision.prevent;
              },
              onPageStarted: (_) { _bridgeCapability = null; },
              onWebResourceError: (err) {
                widget.onWebError?.call('WebView error (${err.errorCode}): ${err.description}');
              },
              onPageFinished: (url) {
                if (!_isTrustedDocument(Uri.tryParse(url))) return;
                final rng = Random.secure();
                final capability = base64UrlEncode(List<int>.generate(32, (_) => rng.nextInt(256)));
                _bridgeCapability = capability;
                final guard = 'if (window.top !== window || window.location.href !== ${jsonEncode(url)}) return;';
                final script = '(function(__WHYSIGNAGE_BRIDGE_CAPABILITY__){$guard$kWhySignageSdkJs})(${jsonEncode(capability)});';
                unawaited(ctrl.runJavaScript(script));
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
    _globalEventSub = SignageWebView._globalEventController.stream.listen((ev) {
      final ctrl = _controller;
      if (ctrl == null || !mounted || _bridgeCapability == null) return;
      final name = ev['event'] as String? ?? '';
      if (name.isEmpty) return;
      final js =
          'window.__wsBridgeEmit && window.__wsBridgeEmit(${jsonEncode(name)}, ${jsonEncode(ev['payload'])});';
      unawaited(ctrl.runJavaScript(js));
    });
  }

  @override
  void dispose() {
    unawaited(_globalEventSub?.cancel());
    unawaited(
      _controller
          ?.loadHtmlString('<!DOCTYPE html><html><body></body></html>')
          .catchError((Object _) {}),
    );
    super.dispose();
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
