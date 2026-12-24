import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:cryptography/cryptography.dart';
import 'package:flutter_inappwebview_platform_interface/flutter_inappwebview_platform_interface.dart'
    as inapp;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:whysignage_player/core/cache/html5_bundle_server.dart';
import 'package:whysignage_player/core/cache/offline_cache.dart';
import 'package:whysignage_player/core/crypto/signage_crypto.dart';
import 'package:whysignage_player/core/models/manifest.dart';
import 'package:whysignage_player/core/sync/ntp_clock.dart';
import 'package:whysignage_player/features/player/interactive_controller.dart';
import 'package:whysignage_player/features/player/matchday_display.dart';
import 'package:whysignage_player/features/player/signage_webview.dart';
import 'package:whysignage_player/features/player/zone_player.dart';

class _RealHttpOverrides extends HttpOverrides {}

class _FakePlatformLocalStorage extends inapp.PlatformLocalStorage {
  int clearCalls = 0;

  _FakePlatformLocalStorage(super.params) : super.implementation();

  @override
  inapp.PlatformInAppWebViewController? get controller => params.controller;

  @override
  Future<void> clear() async {
    clearCalls++;
  }

  @override
  void dispose() {}
}

class _FakePlatformSessionStorage extends inapp.PlatformSessionStorage {
  int clearCalls = 0;

  _FakePlatformSessionStorage(super.params) : super.implementation();

  @override
  inapp.PlatformInAppWebViewController? get controller => params.controller;

  @override
  Future<void> clear() async {
    clearCalls++;
  }

  @override
  void dispose() {}
}

class _FakePlatformWebStorage extends inapp.PlatformWebStorage {
  _FakePlatformWebStorage(super.params) : super.implementation();

  @override
  void dispose() {
    localStorage.dispose();
    sessionStorage.dispose();
  }
}

class _FakePlatformCookieManager extends inapp.PlatformCookieManager {
  int deleteAllCookiesCalls = 0;

  _FakePlatformCookieManager(super.params) : super.implementation();

  @override
  Future<bool> deleteAllCookies() async {
    deleteAllCookiesCalls++;
    return true;
  }
}

class _FakePlatformInAppWebViewController
    extends inapp.PlatformInAppWebViewController {
  final _FakeInAppWebViewPlatform owner;
  final List<Uri> loadedUrls = <Uri>[];
  final List<String> loadedHtml = <String>[];
  final List<String> evaluatedScripts = <String>[];
  final List<String> cdpMethods = <String>[];
  final Map<String, inapp.JavaScriptHandlerCallback> jsHandlers =
      <String, inapp.JavaScriptHandlerCallback>{};
  late final _FakePlatformLocalStorage fakeLocalStorage;
  late final _FakePlatformSessionStorage fakeSessionStorage;
  late final _FakePlatformWebStorage fakeWebStorage;
  int scrollToZeroCalls = 0;

  _FakePlatformInAppWebViewController(this.owner, super.params)
    : super.implementation() {
    fakeLocalStorage = _FakePlatformLocalStorage(
      inapp.PlatformLocalStorageCreationParams(
        inapp.PlatformStorageCreationParams(
          controller: this,
          webStorageType: inapp.WebStorageType.LOCAL_STORAGE,
        ),
      ),
    );
    fakeSessionStorage = _FakePlatformSessionStorage(
      inapp.PlatformSessionStorageCreationParams(
        inapp.PlatformStorageCreationParams(
          controller: this,
          webStorageType: inapp.WebStorageType.SESSION_STORAGE,
        ),
      ),
    );
    fakeWebStorage = _FakePlatformWebStorage(
      inapp.PlatformWebStorageCreationParams(
        localStorage: fakeLocalStorage,
        sessionStorage: fakeSessionStorage,
      ),
    );
  }

  @override
  inapp.PlatformWebStorage get webStorage => fakeWebStorage;

  @override
  void addJavaScriptHandler({
    required String handlerName,
    required inapp.JavaScriptHandlerCallback callback,
  }) {
    jsHandlers[handlerName] = callback;
  }

  @override
  inapp.JavaScriptHandlerCallback? removeJavaScriptHandler({
    required String handlerName,
  }) {
    return jsHandlers.remove(handlerName);
  }

  @override
  bool hasJavaScriptHandler({required String handlerName}) {
    return jsHandlers.containsKey(handlerName);
  }

  @override
  Future<void> loadUrl({
    required inapp.URLRequest urlRequest,
    Uri? iosAllowingReadAccessTo,
    inapp.WebUri? allowingReadAccessTo,
  }) async {
    final uri = urlRequest.url?.uriValue;
    if (uri != null) {
      loadedUrls.add(uri);
    }
  }

  @override
  Future<void> loadData({
    required String data,
    String mimeType = 'text/html',
    String encoding = 'utf8',
    inapp.WebUri? baseUrl,
    Uri? androidHistoryUrl,
    inapp.WebUri? historyUrl,
    Uri? iosAllowingReadAccessTo,
    inapp.WebUri? allowingReadAccessTo,
  }) async {
    loadedHtml.add(data);
  }

  @override
  Future<dynamic> evaluateJavascript({
    required String source,
    inapp.ContentWorld? contentWorld,
  }) async {
    evaluatedScripts.add(source);
    return null;
  }

  @override
  Future<void> clearAllCache({bool includeDiskFiles = true}) async {
    owner.clearAllCacheCalls++;
  }

  @override
  Future<dynamic> callDevToolsProtocolMethod({
    required String methodName,
    Map<String, dynamic>? parameters,
  }) async {
    cdpMethods.add(methodName);
    return <String, dynamic>{};
  }

  @override
  Future<void> scrollTo({
    required int x,
    required int y,
    bool animated = false,
  }) async {
    if (x == 0 && y == 0) {
      scrollToZeroCalls++;
    }
  }

  @override
  void dispose({bool isKeepAlive = false}) {}
}

class _FakePlatformInAppWebViewWidget extends inapp.PlatformInAppWebViewWidget {
  final _FakeInAppWebViewPlatform owner;
  late final _FakePlatformInAppWebViewController fakeController;
  late final inapp.PlatformInAppWebViewController appController;
  bool _createdNotified = false;
  bool disposed = false;

  _FakePlatformInAppWebViewWidget(this.owner, super.params)
    : super.implementation() {
    fakeController = _FakePlatformInAppWebViewController(
      owner,
      inapp.PlatformInAppWebViewControllerCreationParams(
        id: owner.widgets.length + 1,
        webviewParams: params,
      ),
    );
    appController = fakeController;
    owner.widgets.add(this);
  }

  @override
  Widget build(BuildContext context) {
    if (!_createdNotified) {
      _createdNotified = true;
      scheduleMicrotask(() {
        if (!disposed) {
          params.onWebViewCreated?.call(appController);
        }
      });
    }
    return const SizedBox.expand(key: ValueKey('fake-windows-webview2'));
  }

  Future<inapp.NavigationActionPolicy?> simulateNavigation(
    String url, {
    bool isForMainFrame = true,
  }) async {
    final cb = params.shouldOverrideUrlLoading;
    if (cb == null) return null;
    return cb(
      appController,
      inapp.NavigationAction(
        request: inapp.URLRequest(url: inapp.WebUri(url)),
        isForMainFrame: isForMainFrame,
      ),
    );
  }

  Future<bool?> simulateCreateWindow(String url) async {
    final cb = params.onCreateWindow;
    if (cb == null) return null;
    return cb(
      appController,
      inapp.CreateWindowAction(
        request: inapp.URLRequest(url: inapp.WebUri(url)),
        windowId: 7,
        isForMainFrame: true,
      ),
    );
  }

  Future<inapp.PermissionResponse?> simulatePermissionRequest(
    List<inapp.PermissionResourceType> resources,
  ) async {
    final cb = params.onPermissionRequest;
    if (cb == null) return null;
    return cb(
      appController,
      inapp.PermissionRequest(
        origin: inapp.WebUri('http://127.0.0.1:18080'),
        resources: resources,
      ),
    );
  }

  Future<inapp.GeolocationPermissionShowPromptResponse?>
  simulateGeolocationPrompt(String origin) async {
    final cb = params.onGeolocationPermissionsShowPrompt;
    if (cb == null) return null;
    return cb(appController, origin);
  }

  void simulateLoadStart(String url) {
    params.onLoadStart?.call(appController, inapp.WebUri(url));
  }

  void simulateLoadStop(String url) {
    params.onLoadStop?.call(appController, inapp.WebUri(url));
  }

  Future<dynamic> invokeBridgeHandler(dynamic rawPayload) async {
    final handler = fakeController.jsHandlers['__wsWindowsBridgeMessage'];
    expect(handler, isNotNull);
    return handler!(<dynamic>[rawPayload]);
  }

  @override
  T controllerFromPlatform<T>(inapp.PlatformInAppWebViewController controller) {
    return appController as T;
  }

  @override
  void dispose() {
    disposed = true;
  }
}

class _FakeInAppWebViewPlatform extends inapp.InAppWebViewPlatform {
  final List<_FakePlatformInAppWebViewWidget> widgets =
      <_FakePlatformInAppWebViewWidget>[];
  late final _FakePlatformCookieManager cookieManager =
      _FakePlatformCookieManager(
        const inapp.PlatformCookieManagerCreationParams(),
      );
  late final _FakePlatformInAppWebViewController staticController =
      _FakePlatformInAppWebViewController(
        this,
        const inapp.PlatformInAppWebViewControllerCreationParams(id: 'static'),
      );
  int clearAllCacheCalls = 0;

  @override
  inapp.PlatformInAppWebViewWidget createPlatformInAppWebViewWidget(
    inapp.PlatformInAppWebViewWidgetCreationParams params,
  ) {
    return _FakePlatformInAppWebViewWidget(this, params);
  }

  @override
  inapp.PlatformInAppWebViewController createPlatformInAppWebViewController(
    inapp.PlatformInAppWebViewControllerCreationParams params,
  ) {
    return _FakePlatformInAppWebViewController(this, params);
  }

  @override
  inapp.PlatformInAppWebViewController
  createPlatformInAppWebViewControllerStatic() {
    return staticController;
  }

  @override
  inapp.PlatformCookieManager createPlatformCookieManager(
    inapp.PlatformCookieManagerCreationParams params,
  ) {
    return cookieManager;
  }
}

String? _extractInjectedCapability(List<String> scripts) {
  final pattern = RegExp(
    r'\(function\(__WHYSIGNAGE_BRIDGE_CAPABILITY__\)\{.*\}\)\("([^"]+)"\);',
    dotAll: true,
  );
  for (final script in scripts.reversed) {
    final match = pattern.firstMatch(script);
    if (match != null) {
      return match.group(1);
    }
  }
  return null;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late _FakeInAppWebViewPlatform fakePlatform;
  inapp.InAppWebViewPlatform? previousPlatform;

  setUp(() {
    previousPlatform = inapp.InAppWebViewPlatform.instance;
    fakePlatform = _FakeInAppWebViewPlatform();
    inapp.InAppWebViewPlatform.instance = fakePlatform;
    SignageWebView.debugIsWindowsOverride = true;
    MatchdayDisplay.debugIsWindowsOverride = true;
  });

  tearDown(() async {
    SignageWebView.debugIsWindowsOverride = null;
    SignageWebView.windowsWebViewDriverFactoryOverride = null;
    MatchdayDisplay.debugIsWindowsOverride = null;
    MatchdayDisplay.webViewDriverFactoryOverride = null;
    if (previousPlatform != null) {
      inapp.InAppWebViewPlatform.instance = previousPlatform;
    }
    await LocalHtml5BundleServer.instance.stop();
  });

  testWidgets(
    'Windows WebView2 inline plugin playback enforces isolated trusted URL, '
    'capability-gated JS SDK bridge, allowlists, and fail-closed navigation/popups/permissions',
    (tester) async {
      final tmp = await tester.runAsync(
        () => Directory.systemTemp.createTemp('ws_win_webview2_test_'),
      );
      addTearDown(() => tmp!.delete(recursive: true));

      SignageWebView.kvStorageDirOverride = Directory(p.join(tmp!.path, 'kv'));
      addTearDown(() {
        SignageWebView.kvStorageDirOverride = null;
      });

      final pluginHtmlFile = File(p.join(tmp.path, 'index.html'));
      await tester.runAsync(
        () => pluginHtmlFile.writeAsString(
          '<!doctype html><html><head></head><body>Plugin Widget</body></html>',
        ),
      );

      final trustedPluginUrl = await tester.runAsync(
        () => LocalHtml5BundleServer.instance.preparePluginWidgetUrl(
          'com.whysignage.custom-ticker',
          'index.html',
          <String, File>{'index.html': pluginHtmlFile},
          verifiedContext: const <String, dynamic>{
            'pluginId': 'com.whysignage.custom-ticker',
            'config': <String, dynamic>{'headline': 'Welcome'},
          },
          revision: 'rev-1',
        ),
      );
      final otherPluginUrl = await tester.runAsync(
        () => LocalHtml5BundleServer.instance.preparePluginWidgetUrl(
          'com.whysignage.other-widget',
          'index.html',
          <String, File>{'index.html': pluginHtmlFile},
          revision: 'rev-1',
        ),
      );

      final receivedDeeplinks = <Uri>[];
      final webErrors = <String>[];
      var resetVersion = 0;

      late VoidCallback triggerSessionReset;
      await tester.pumpWidget(
        StatefulBuilder(
          builder: (context, setState) {
            triggerSessionReset = () {
              setState(() {
                resetVersion++;
              });
            };
            return MaterialApp(
              home: Scaffold(
                body: SignageWebView(
                  url: trustedPluginUrl!,
                  zoneId: 'zone-win',
                  interactive: true,
                  allowedActions: const <String>['locale.set', 'storage.kv'],
                  sessionResetVersion: resetVersion,
                  onDeeplink: receivedDeeplinks.add,
                  onWebError: webErrors.add,
                ),
              ),
            );
          },
        ),
      );
      await tester.pump();
      await tester.pump();

      expect(
        find.byKey(const ValueKey('fake-windows-webview2')),
        findsOneWidget,
      );
      expect(find.text('WebView / Plugin Widget'), findsNothing);
      expect(fakePlatform.widgets, hasLength(1));

      final view = fakePlatform.widgets.single;
      final settings = view.params.initialSettings!;

      // 1. Hardened WebView2 initial settings: no wildcard/file access, no multi-window, no devtools.
      expect(settings.javaScriptEnabled, isTrue);
      expect(settings.javaScriptCanOpenWindowsAutomatically, isFalse);
      expect(settings.supportMultipleWindows, isFalse);
      expect(settings.useShouldOverrideUrlLoading, isTrue);
      expect(settings.isInspectable, isFalse);
      expect(settings.disableContextMenu, isTrue);
      expect(settings.supportZoom, isFalse);
      expect(settings.allowFileAccessFromFileURLs, isFalse);
      expect(settings.allowUniversalAccessFromFileURLs, isFalse);

      // Initial load navigated to the exact isolated plugin URL.
      expect(
        view.fakeController.loadedUrls.map((u) => u.toString()),
        contains(trustedPluginUrl),
      );

      // 2. Fail-closed permissions, geolocation, dialogs, auth challenges, and popups.
      final permResp = await view.simulatePermissionRequest(
        <inapp.PermissionResourceType>[
          inapp.PermissionResourceType.CAMERA,
          inapp.PermissionResourceType.MICROPHONE,
        ],
      );
      expect(permResp?.action, inapp.PermissionResponseAction.DENY);

      final geoResp = await view.simulateGeolocationPrompt(
        'http://127.0.0.1:18080',
      );
      expect(geoResp?.allow, isFalse);

      final popupHandled = await view.simulateCreateWindow(
        'https://evil.example.com/popup',
      );
      expect(popupHandled, isTrue);
      expect(
        view.fakeController.loadedUrls.any((u) => u.host == 'evil.example.com'),
        isFalse,
      );

      final authResp = await view.params.onReceivedHttpAuthRequest!(
        view.appController,
        inapp.HttpAuthenticationChallenge(
          protectionSpace: inapp.URLProtectionSpace(
            host: '127.0.0.1',
            protocol: 'http',
            port: 80,
          ),
          previousFailureCount: 0,
        ),
      );
      expect(authResp?.action, inapp.HttpAuthResponseAction.CANCEL);

      final tlsResp = await view.params.onReceivedServerTrustAuthRequest!(
        view.appController,
        inapp.ServerTrustChallenge(
          protectionSpace: inapp.URLProtectionSpace(
            host: 'evil.example.com',
            protocol: 'https',
            port: 443,
          ),
        ),
      );
      expect(tlsResp?.action, inapp.ServerTrustAuthResponseAction.CANCEL);

      // 3. Fail-closed navigation guard: permits same isolated plugin scope, blocks
      // external origins, different plugin scopes, file://, javascript:, and whysignage:// navigations.
      final trustedUri = Uri.parse(trustedPluginUrl!);
      final sameScopeAsset = trustedUri
          .replace(path: '/plugins/com.whysignage.custom-ticker/app.js')
          .toString();
      expect(
        await view.simulateNavigation(sameScopeAsset),
        inapp.NavigationActionPolicy.ALLOW,
      );
      for (final blockedTarget in <String>[
        'https://evil.example.com/phish',
        otherPluginUrl!,
        'http://127.0.0.1:${trustedUri.port}/plugins/com.whysignage.other-widget/index.html',
        'file:///C:/Windows/System32/drivers/etc/hosts',
        'javascript:alert(1)',
        'whysignage://locale/set?lang=en',
      ]) {
        expect(
          await view.simulateNavigation(blockedTarget),
          inapp.NavigationActionPolicy.CANCEL,
          reason: 'Must block $blockedTarget',
        );
        expect(
          await view.simulateNavigation(blockedTarget, isForMainFrame: false),
          inapp.NavigationActionPolicy.CANCEL,
          reason: 'Must block subframe $blockedTarget',
        );
      }

      // 4. Bridge shim + capability-scoped JS SDK injection only on trusted isolated document.
      view.fakeController.evaluatedScripts.clear();
      view.simulateLoadStop('https://untrusted.example.com/index.html');
      await tester.pump();
      expect(
        _extractInjectedCapability(view.fakeController.evaluatedScripts),
        isNull,
      );

      view.fakeController.evaluatedScripts.clear();
      view.simulateLoadStop(trustedPluginUrl);
      await tester.pump();
      await tester.pump();

      expect(
        view.fakeController.evaluatedScripts.any(
          (s) => s.contains('WhySignageBridge'),
        ),
        isTrue,
      );
      final capability = _extractInjectedCapability(
        view.fakeController.evaluatedScripts,
      );
      expect(capability, isNotNull);
      expect(capability!.length, greaterThanOrEqualTo(32));

      // Rejects bridge messages missing capability or carrying wrong capability.
      await view.invokeBridgeHandler(
        jsonEncode(<String, dynamic>{
          'action': 'locale.set',
          'params': <String, dynamic>{'lang': 'en'},
        }),
      );
      await view.invokeBridgeHandler(
        jsonEncode(<String, dynamic>{
          'capability': 'forged-capability',
          'action': 'locale.set',
          'params': <String, dynamic>{'lang': 'en'},
        }),
      );
      expect(receivedDeeplinks, isEmpty);

      // Accepts allowlisted deeplink with valid capability and blocks non-allowlisted deeplink.
      await view.invokeBridgeHandler(
        jsonEncode(<String, dynamic>{
          'capability': capability,
          'action': 'locale.set',
          'params': <String, dynamic>{'lang': 'en'},
        }),
      );
      await view.invokeBridgeHandler(
        jsonEncode(<String, dynamic>{
          'capability': capability,
          'action': 'playlist.switch',
          'params': <String, dynamic>{'id': 'pl-unauthorized'},
        }),
      );
      expect(receivedDeeplinks, <Uri>[
        Uri.parse('whysignage://locale/set?lang=en'),
      ]);

      // Dispatches allowlisted request/response bridge calls (zone-isolated storage.set / storage.get)
      // and rejects disallowed actions (http.fetch).
      view.fakeController.evaluatedScripts.clear();
      await tester.runAsync(() async {
        Future<void> waitForReply(String requestId) async {
          final elapsed = Stopwatch()..start();
          while (!view.fakeController.evaluatedScripts.any(
            (script) => script.contains('"$requestId"'),
          )) {
            if (elapsed.elapsed > const Duration(seconds: 5)) {
              fail('Timed out waiting for bridge reply $requestId');
            }
            await Future<void>.delayed(const Duration(milliseconds: 10));
          }
        }

        await view.invokeBridgeHandler(
          jsonEncode(<String, dynamic>{
            'capability': capability,
            'requestId': 'req-set-1',
            'action': 'storage.set',
            'params': <String, dynamic>{'key': 'counter', 'value': 7},
          }),
        );
        await waitForReply('req-set-1');
        await view.invokeBridgeHandler(
          jsonEncode(<String, dynamic>{
            'capability': capability,
            'requestId': 'req-get-1',
            'action': 'storage.get',
            'params': <String, dynamic>{'key': 'counter'},
          }),
        );
        await waitForReply('req-get-1');
        await view.invokeBridgeHandler(
          jsonEncode(<String, dynamic>{
            'capability': capability,
            'requestId': 'req-denied-1',
            'action': 'http.fetch',
            'params': <String, dynamic>{'url': 'https://api.example.com/data'},
          }),
        );
        await waitForReply('req-denied-1');
      });

      expect(
        view.fakeController.evaluatedScripts.any(
          (s) => s.contains('"req-set-1", null, true'),
        ),
        isTrue,
      );
      expect(
        view.fakeController.evaluatedScripts.any(
          (s) => s.contains('"req-get-1", null, 7'),
        ),
        isTrue,
      );
      expect(
        view.fakeController.evaluatedScripts.any(
          (s) =>
              s.contains('"req-denied-1"') &&
              s.contains('Action not allowed: http.fetch'),
        ),
        isTrue,
      );

      // Inbound global SDK events forward to active trusted Windows WebView.
      view.fakeController.evaluatedScripts.clear();
      SignageWebView.emitGlobalEvent(
        'audio.track_changed',
        const <String, dynamic>{'title': 'Track 1'},
      );
      await tester.pump();
      expect(
        view.fakeController.evaluatedScripts.any(
          (s) =>
              s.contains('window.__wsBridgeEmit') &&
              s.contains('"audio.track_changed"'),
        ),
        isTrue,
      );

      // Page navigation start invalidates prior capability immediately.
      view.simulateLoadStart(trustedPluginUrl);
      await view.invokeBridgeHandler(
        jsonEncode(<String, dynamic>{
          'capability': capability,
          'action': 'locale.set',
          'params': <String, dynamic>{'lang': 'fr'},
        }),
      );
      expect(receivedDeeplinks, hasLength(1));

      // 5. Session reset clears cache, localStorage, cookies, sessionStorage, scroll, and reloads target.
      triggerSessionReset();
      await tester.pump();
      await tester.pump();

      expect(fakePlatform.clearAllCacheCalls, greaterThanOrEqualTo(1));
      expect(view.fakeController.fakeLocalStorage.clearCalls, 1);
      expect(
        view.fakeController.cdpMethods,
        containsAll(<String>[
          'Network.clearBrowserCache',
          'Network.clearBrowserCookies',
        ]),
      );
      expect(view.fakeController.scrollToZeroCalls, 1);
      expect(
        view.fakeController.evaluatedScripts.any(
          (s) => s.contains('sessionStorage.clear()'),
        ),
        isTrue,
      );
    },
  );

  testWidgets('Untrusted external web URL on Windows WebView2 never receives JS bridge capability '
      'and blocks cross-origin redirects and non-HTTP schemes', (tester) async {
    final receivedDeeplinks = <Uri>[];

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SignageWebView(
            url: 'https://portal.example.com/signage/welcome',
            zoneId: 'ext-zone',
            interactive: false,
            allowedActions: const <String>['*'],
            onDeeplink: receivedDeeplinks.add,
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump();

    final view = fakePlatform.widgets.single;
    expect(
      view.fakeController.loadedUrls.map((u) => u.toString()),
      contains('https://portal.example.com/signage/welcome'),
    );

    expect(
      await view.simulateNavigation('https://portal.example.com/signage/sub'),
      inapp.NavigationActionPolicy.ALLOW,
    );
    expect(
      await view.simulateNavigation('https://other-origin.example.com/escape'),
      inapp.NavigationActionPolicy.CANCEL,
    );

    view.fakeController.evaluatedScripts.clear();
    view.simulateLoadStop('https://portal.example.com/signage/welcome');
    await tester.pump();

    // No capability or WhySignage SDK is injected into untrusted external origins.
    expect(
      _extractInjectedCapability(view.fakeController.evaluatedScripts),
      isNull,
    );

    // Invalid/dangerous initial scheme fails closed to about:blank.
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SignageWebView(
            url: 'file:///C:/secrets.txt',
            zoneId: 'ext-zone',
            interactive: false,
            allowedActions: const <String>['*'],
            onDeeplink: receivedDeeplinks.add,
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump();
    expect(view.fakeController.loadedUrls.last.toString(), 'about:blank');
  });

  testWidgets('ZonePlayer mounts inline Windows WebView2 for verified signed plugin widget '
      'and enforces derived plugin allowlists', (tester) async {
    final fixtures = await tester.runAsync(() async {
      final dir = await Directory.systemTemp.createTemp('ws_win_zone_plugin_');
      final cache = OfflineCache(dir, enforceReadOnly: false);
      await cache.init();
      final gate = PrePlaybackGate(cache: cache);

      final serverKp = await Ed25519().newKeyPair();
      final serverPub = await serverKp.extractPublicKey();

      final htmlBytes = utf8.encode(
        '<!doctype html><html><head></head><body>Audience Counter</body></html>',
      );
      final sha = SignageCrypto.sha256Hex(htmlBytes);
      await cache.storeVerifiedBytes(sha, htmlBytes);

      final asset = AssetSpec(
        id: 'plugin-asset:com.whysignage.ai-audience-counter:widget/index.html',
        filename: 'widget/index.html',
        mimeType: 'text/html',
        sizeBytes: htmlBytes.length,
        durationMs: 10000,
        sha256Hash: sha,
        downloadPath: '/api/v1/device/blobs/$sha',
        tags: const <String>['plugin:com.whysignage.ai-audience-counter'],
        pluginWidgetContext: const <String, dynamic>{
          'pluginId': 'com.whysignage.ai-audience-counter',
          'config': <String, dynamic>{'threshold': 3},
        },
      );
      final manifest = Manifest(
        version: 1,
        manifestId: 'man-win-plugin',
        workspaceId: 'ws-1',
        deviceId: 'dev-win-1',
        issuedAtUtc: '2026-12-24T00:00:00Z',
        template: const TemplateSpec(
          id: 'tpl-win',
          name: 'Windows Layout',
          width: 1920,
          height: 1080,
          zones: <ZoneSpec>[
            ZoneSpec(
              id: 'main',
              name: 'Main',
              x: 0,
              y: 0,
              w: 1,
              h: 1,
              zIndex: 0,
              audioEnabled: false,
              volume: 0,
              interactive: false,
              playlistId: 'pl-win',
            ),
          ],
        ),
        playlists: const <PlaylistSpec>[
          PlaylistSpec(
            id: 'pl-win',
            name: 'Plugin Loop',
            syncEnabled: false,
            epochAnchorMs: 0,
            items: <PlaylistItemSpec>[
              PlaylistItemSpec(
                id: 'it-plugin',
                type: 'web',
                url: '/api/v1/device/plugins/com.whysignage.ai-audience-counter/assets/widget/index.html',
                durationMs: 15000,
                infinite: true,
                order: 0,
              ),
            ],
          ),
        ],
        assets: <AssetSpec>[asset],
      );
      final envelope = await SignageCrypto.signManifestForTest(
        manifest,
        serverKp,
      );
      return (
        dir: dir,
        gate: gate,
        manifest: manifest,
        asset: asset,
        envelope: envelope,
        pubBytes: serverPub.bytes,
      );
    });
    final fx = fixtures!;
    addTearDown(() => fx.dir.delete(recursive: true));

    final interactiveCtrl = InteractiveController(defaultLocale: 'it');
    addTearDown(interactiveCtrl.dispose);

    await HttpOverrides.runWithHttpOverrides(() async {
      await tester.pumpWidget(
        MaterialApp(
          home: ZonePlayer(
            zone: fx.manifest.template.zones.first,
            playlist: fx.manifest.playlists.first,
            assetsById: <String, AssetSpec>{fx.asset.id: fx.asset},
            signedEnvelope: fx.envelope,
            pinnedServerPubKey: fx.pubBytes,
            gate: fx.gate,
            clock: NtpClock(),
            enableMediaKit: false,
            interactiveController: interactiveCtrl,
          ),
        ),
      );

      for (var i = 0; i < 25; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 15)),
        );
        await tester.pump();
        if (fakePlatform.widgets.isNotEmpty &&
            fakePlatform.widgets.first.fakeController.loadedUrls.isNotEmpty) {
          break;
        }
      }

      expect(
        find.byKey(const ValueKey('fake-windows-webview2')),
        findsOneWidget,
      );
      final view = fakePlatform.widgets.single;
      final loadedUrl = view.fakeController.loadedUrls.last.toString();
      expect(loadedUrl, startsWith('http://127.0.0.1:'));
      expect(
        loadedUrl,
        contains(
          '/plugins/com.whysignage.ai-audience-counter/widget/index.html',
        ),
      );

      view.fakeController.evaluatedScripts.clear();
      view.simulateLoadStop(loadedUrl);
      await tester.pump();

      final capability = _extractInjectedCapability(
        view.fakeController.evaluatedScripts,
      );
      expect(capability, isNotNull);

      // Official audience-counter plugin gets derived locale.set + storage.kv + ai.vision.anonymous,
      // but NOT template.load.
      await view.invokeBridgeHandler(
        jsonEncode(<String, dynamic>{
          'capability': capability,
          'action': 'locale.set',
          'params': <String, dynamic>{'lang': 'de'},
        }),
      );
      await view.invokeBridgeHandler(
        jsonEncode(<String, dynamic>{
          'capability': capability,
          'action': 'template.load',
          'params': <String, dynamic>{'id': 'tpl-hijack'},
        }),
      );
      expect(interactiveCtrl.activeLocale, 'de');
      expect(interactiveCtrl.activeTemplateOverrideId, isNull);

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
      await tester.runAsync(() => LocalHtml5BundleServer.instance.stop());
    }, _RealHttpOverrides());
  });

  testWidgets(
    'MatchdayDisplay uses isolated Windows WebView2 sandbox without WhySignage bridge',
    (tester) async {
      const gameId = 'match-abcde23456abcde23456abcd25';
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(body: MatchdayDisplay(gameId: gameId, client: null)),
        ),
      );
      await tester.pump();
      await tester.pump();

      expect(
        find.byKey(const ValueKey('fake-windows-webview2')),
        findsOneWidget,
      );
      final view = fakePlatform.widgets.single;
      expect(view.fakeController.jsHandlers, isEmpty);
      expect(view.fakeController.loadedHtml, isNotEmpty);
      expect(
        view.fakeController.loadedHtml.every(
          (h) => h.contains("sandbox', 'allow-scripts'"),
        ),
        isTrue,
      );
      expect(
        await view.simulateNavigation('about:srcdoc', isForMainFrame: false),
        inapp.NavigationActionPolicy.ALLOW,
      );
      expect(
        await view.simulateNavigation(
          'data:text/html;charset=utf-8,%3C!doctype%20html%3E',
        ),
        inapp.NavigationActionPolicy.ALLOW,
      );
      expect(
        await view.simulateNavigation(
          'data:text/htmlx,<script>alert(1)</script>',
        ),
        inapp.NavigationActionPolicy.CANCEL,
      );
      expect(
        await view.simulateNavigation('https://evil.example.com/'),
        inapp.NavigationActionPolicy.CANCEL,
      );
    },
  );
}
