import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:cryptography/cryptography.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:whysignage_player/core/cache/html5_bundle_server.dart';
import 'package:whysignage_player/core/cache/offline_cache.dart';
import 'package:whysignage_player/core/crypto/signage_crypto.dart';
import 'package:whysignage_player/core/models/manifest.dart';
import 'package:whysignage_player/core/sync/ntp_clock.dart';
import 'package:whysignage_player/features/player/interactive_controller.dart';
import 'package:whysignage_player/features/player/linux_webview_host.dart';
import 'package:whysignage_player/features/player/signage_webview.dart';
import 'package:whysignage_player/features/player/zone_player.dart';

class _RealHttpOverrides extends HttpOverrides {}

class _FakeLinuxWebKitViewRecord {
  final int viewId;
  final int textureId;
  int width;
  int height;
  bool disposed = false;
  final List<String> loadedUrls = <String>[];
  final List<String?> trustedScopePrefixes = <String?>[];
  final List<String> loadedHtml = <String>[];
  final List<String> evaluatedScripts = <String>[];
  final List<String> clearedKinds = <String>[];
  final List<Offset> scrollCalls = <Offset>[];
  final List<Map<String, dynamic>> pointerEvents = <Map<String, dynamic>>[];

  _FakeLinuxWebKitViewRecord({
    required this.viewId,
    required this.textureId,
    required this.width,
    required this.height,
  });
}

class _FakeLinuxWebKitBackend {
  static const String channelName = 'whysignage/linux_webview';
  static const StandardMethodCodec _codec = StandardMethodCodec();

  int _nextViewId = 0;
  int _nextTextureId = 100;
  bool failCreate = false;
  final Map<int, _FakeLinuxWebKitViewRecord> views =
      <int, _FakeLinuxWebKitViewRecord>{};

  void install() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(const MethodChannel(channelName), _onCall);
  }

  void uninstall() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(const MethodChannel(channelName), null);
  }

  Future<Object?> _onCall(MethodCall call) async {
    final args = call.arguments is Map
        ? Map<String, dynamic>.from(call.arguments as Map)
        : const <String, dynamic>{};
    switch (call.method) {
      case 'create':
        if (failCreate) {
          throw PlatformException(
            code: 'WEBVIEW_CREATE_FAILED',
            message: 'Simulated WebKitGTK creation failure',
          );
        }
        final viewId = ++_nextViewId;
        final textureId = ++_nextTextureId;
        final rec = _FakeLinuxWebKitViewRecord(
          viewId: viewId,
          textureId: textureId,
          width: (args['width'] as num?)?.toInt() ?? 800,
          height: (args['height'] as num?)?.toInt() ?? 600,
        );
        views[viewId] = rec;
        return <String, dynamic>{'viewId': viewId, 'textureId': textureId};
      case 'dispose':
        final id = (args['viewId'] as num?)?.toInt();
        if (id != null) {
          views[id]?.disposed = true;
        }
        return true;
      case 'resize':
        final rec = views[(args['viewId'] as num?)?.toInt() ?? -1];
        if (rec != null) {
          rec.width = (args['width'] as num?)?.toInt() ?? rec.width;
          rec.height = (args['height'] as num?)?.toInt() ?? rec.height;
        }
        return true;
      case 'loadUrl':
        final rec = views[(args['viewId'] as num?)?.toInt() ?? -1];
        if (rec != null) {
          rec.loadedUrls.add((args['url'] ?? '').toString());
          rec.trustedScopePrefixes.add(args['trustedScopePrefix'] as String?);
        }
        return true;
      case 'loadHtml':
        final rec = views[(args['viewId'] as num?)?.toInt() ?? -1];
        if (rec != null) {
          rec.loadedHtml.add((args['html'] ?? '').toString());
        }
        return true;
      case 'evaluateJavascript':
        final rec = views[(args['viewId'] as num?)?.toInt() ?? -1];
        if (rec != null) {
          rec.evaluatedScripts.add((args['source'] ?? '').toString());
        }
        return true;
      case 'clearData':
        final rec = views[(args['viewId'] as num?)?.toInt() ?? -1];
        if (rec != null) {
          rec.clearedKinds.add((args['kind'] ?? 'all').toString());
        }
        return true;
      case 'scrollTo':
        final rec = views[(args['viewId'] as num?)?.toInt() ?? -1];
        if (rec != null) {
          rec.scrollCalls.add(
            Offset(
              ((args['x'] as num?) ?? 0).toDouble(),
              ((args['y'] as num?) ?? 0).toDouble(),
            ),
          );
        }
        return true;
      case 'pointerEvent':
        final rec = views[(args['viewId'] as num?)?.toInt() ?? -1];
        if (rec != null) {
          rec.pointerEvents.add(args);
        }
        return true;
      default:
        throw MissingPluginException('Unimplemented method ${call.method}');
    }
  }

  Future<void> emitToDart(String method, Map<String, dynamic> payload) async {
    final encoded = _codec.encodeMethodCall(MethodCall(method, payload));
    final completer = Completer<void>();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .handlePlatformMessage(channelName, encoded, (_) {
          completer.complete();
        });
    await completer.future;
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

  late _FakeLinuxWebKitBackend backend;

  setUp(() {
    backend = _FakeLinuxWebKitBackend()..install();
    SignageWebView.debugIsLinuxOverride = true;
    SignageWebView.debugIsWindowsOverride = false;
  });

  tearDown(() async {
    SignageWebView.debugIsLinuxOverride = null;
    SignageWebView.debugIsWindowsOverride = null;
    SignageWebView.linuxWebViewDriverFactoryOverride = null;
    LinuxWebViewChannelDispatcher.debugChannelOverride = null;
    backend.uninstall();
    await LocalHtml5BundleServer.instance.stop();
  });

  testWidgets(
    'Linux WebKitGTK 4.1 offscreen texture driver renders Texture widget, forwards pointer input, '
    'enforces isolated trusted capability bridge & allowlists, and fails closed on TLS/navigation errors',
    (tester) async {
      final tmp = await tester.runAsync(
        () => Directory.systemTemp.createTemp('ws_linux_webkit_test_'),
      );
      addTearDown(() => tmp!.delete(recursive: true));

      SignageWebView.kvStorageDirOverride = Directory(p.join(tmp!.path, 'kv'));
      addTearDown(() {
        SignageWebView.kvStorageDirOverride = null;
      });

      final pluginHtmlFile = File(p.join(tmp.path, 'index.html'));
      await tester.runAsync(
        () => pluginHtmlFile.writeAsString(
          '<!doctype html><html><head></head><body>Linux Ticker</body></html>',
        ),
      );

      final trustedPluginUrl = await tester.runAsync(
        () => LocalHtml5BundleServer.instance.preparePluginWidgetUrl(
          'com.whysignage.linux-ticker',
          'index.html',
          <String, File>{'index.html': pluginHtmlFile},
          verifiedContext: const <String, dynamic>{
            'pluginId': 'com.whysignage.linux-ticker',
            'config': <String, dynamic>{'headline': 'Linux Ready'},
          },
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
                body: Center(
                  child: SizedBox(
                    width: 640,
                    height: 360,
                    child: SignageWebView(
                      url: trustedPluginUrl!,
                      zoneId: 'zone-linux',
                      interactive: true,
                      allowedActions: const <String>[
                        'locale.set',
                        'storage.kv',
                      ],
                      sessionResetVersion: resetVersion,
                      onDeeplink: receivedDeeplinks.add,
                      onWebError: webErrors.add,
                    ),
                  ),
                ),
              ),
            );
          },
        ),
      );
      await tester.pump();
      await tester.pump();

      // 1. Placeholder is NOT shown; offscreen WebKitGTK Texture widget is mounted.
      expect(find.text('WebView / Plugin Widget'), findsNothing);
      expect(backend.views, hasLength(1));
      final rec = backend.views.values.single;
      expect(
        find.byKey(ValueKey<String>('linux-webkitgtk-texture-${rec.textureId}')),
        findsOneWidget,
      );
      expect(rec.loadedUrls, contains(trustedPluginUrl));
      expect(
        rec.trustedScopePrefixes.last,
        '/plugins/com.whysignage.linux-ticker/',
      );

      // 2. Pointer input (down, move, up, scroll) forwards scaled coordinates when interactive=true.
      final textureFinder = find.byType(Texture);
      final topLeft = tester.getTopLeft(textureFinder);
      final gesture = await tester.startGesture(topLeft + const Offset(120, 80));
      await tester.pump();
      await gesture.moveBy(const Offset(30, 20));
      await tester.pump();
      await gesture.up();
      await tester.pump();

      final scrollPointer = TestPointer(2, PointerDeviceKind.mouse);
      scrollPointer.hover(topLeft + const Offset(200, 100));
      await tester.sendEventToBinding(
        scrollPointer.scroll(const Offset(0, 80)),
      );
      await tester.pump();

      expect(
        rec.pointerEvents.map((e) => e['kind']),
        containsAllInOrder(<String>['down', 'move', 'up', 'scroll']),
      );

      // 3. Defense-in-depth navigation check aborts to about:blank if native reports an unauthorized load.
      await backend.emitToDart('onNavigationDecision', <String, dynamic>{
        'viewId': rec.viewId,
        'url': 'https://evil.example.com/escape',
        'allowed': true,
      });
      await tester.pump();
      expect(rec.loadedUrls.last, 'about:blank');

      // 4. Capability-gated JS SDK injection ONLY on trusted isolated document.
      rec.evaluatedScripts.clear();
      await backend.emitToDart('onPageFinished', <String, dynamic>{
        'viewId': rec.viewId,
        'url': 'https://untrusted.example.com/index.html',
      });
      await tester.pump();
      expect(_extractInjectedCapability(rec.evaluatedScripts), isNull);

      rec.evaluatedScripts.clear();
      await backend.emitToDart('onPageFinished', <String, dynamic>{
        'viewId': rec.viewId,
        'url': trustedPluginUrl,
      });
      await tester.pump();

      final capability = _extractInjectedCapability(rec.evaluatedScripts);
      expect(capability, isNotNull);
      expect(capability!.length, greaterThanOrEqualTo(32));

      // Rejects forged or missing capability messages.
      await backend.emitToDart('onBridgeMessage', <String, dynamic>{
        'viewId': rec.viewId,
        'message': jsonEncode(<String, dynamic>{
          'action': 'locale.set',
          'params': <String, dynamic>{'lang': 'en'},
        }),
      });
      await backend.emitToDart('onBridgeMessage', <String, dynamic>{
        'viewId': rec.viewId,
        'message': jsonEncode(<String, dynamic>{
          'capability': 'forged-token',
          'action': 'locale.set',
          'params': <String, dynamic>{'lang': 'en'},
        }),
      });
      expect(receivedDeeplinks, isEmpty);

      // Accepts allowlisted deeplink with valid capability and blocks non-allowlisted action.
      await backend.emitToDart('onBridgeMessage', <String, dynamic>{
        'viewId': rec.viewId,
        'message': jsonEncode(<String, dynamic>{
          'capability': capability,
          'action': 'locale.set',
          'params': <String, dynamic>{'lang': 'fr'},
        }),
      });
      await backend.emitToDart('onBridgeMessage', <String, dynamic>{
        'viewId': rec.viewId,
        'message': jsonEncode(<String, dynamic>{
          'capability': capability,
          'action': 'playlist.switch',
          'params': <String, dynamic>{'id': 'pl-hijack'},
        }),
      });
      expect(receivedDeeplinks, <Uri>[
        Uri.parse('whysignage://locale/set?lang=fr'),
      ]);

      // Request/response bridge calls enforce zone-isolated storage and reject ungranted capabilities.
      rec.evaluatedScripts.clear();
      await tester.runAsync(() async {
        Future<void> waitForReply(String requestId) async {
          final elapsed = Stopwatch()..start();
          while (!rec.evaluatedScripts.any(
            (script) => script.contains('"$requestId"'),
          )) {
            if (elapsed.elapsed > const Duration(seconds: 5)) {
              fail('Timed out waiting for bridge reply $requestId');
            }
            await Future<void>.delayed(const Duration(milliseconds: 10));
          }
        }

        await backend.emitToDart('onBridgeMessage', <String, dynamic>{
          'viewId': rec.viewId,
          'message': jsonEncode(<String, dynamic>{
            'capability': capability,
            'requestId': 'req-kv-set',
            'action': 'storage.set',
            'params': <String, dynamic>{'key': 'hits', 'value': 42},
          }),
        });
        await waitForReply('req-kv-set');
        await backend.emitToDart('onBridgeMessage', <String, dynamic>{
          'viewId': rec.viewId,
          'message': jsonEncode(<String, dynamic>{
            'capability': capability,
            'requestId': 'req-kv-get',
            'action': 'storage.get',
            'params': <String, dynamic>{'key': 'hits'},
          }),
        });
        await waitForReply('req-kv-get');
        await backend.emitToDart('onBridgeMessage', <String, dynamic>{
          'viewId': rec.viewId,
          'message': jsonEncode(<String, dynamic>{
            'capability': capability,
            'requestId': 'req-http-denied',
            'action': 'http.fetch',
            'params': <String, dynamic>{'url': 'https://api.example.com/v1'},
          }),
        });
        await waitForReply('req-http-denied');
      });

      expect(
        rec.evaluatedScripts.any((s) => s.contains('"req-kv-set", null, true')),
        isTrue,
      );
      expect(
        rec.evaluatedScripts.any((s) => s.contains('"req-kv-get", null, 42')),
        isTrue,
      );
      expect(
        rec.evaluatedScripts.any(
          (s) =>
              s.contains('"req-http-denied"') &&
              s.contains('Action not allowed: http.fetch'),
        ),
        isTrue,
      );

      // Inbound global SDK events forward to active trusted Linux WebView.
      rec.evaluatedScripts.clear();
      SignageWebView.emitGlobalEvent(
        'audio.track_changed',
        const <String, dynamic>{'title': 'Granellik Live'},
      );
      await tester.pump();
      expect(
        rec.evaluatedScripts.any(
          (s) =>
              s.contains('window.__wsBridgeEmit') &&
              s.contains('"audio.track_changed"'),
        ),
        isTrue,
      );

      // TLS fail-closed error reporting surfaces through onWebError.
      await backend.emitToDart('onWebError', <String, dynamic>{
        'viewId': rec.viewId,
        'code': 2,
        'description':
            'WebView TLS error (0x2): certificate verification failed for https://expired.example.com/',
        'isTlsError': true,
      });
      expect(
        webErrors.single,
        contains('WebView TLS error (0x2): certificate verification failed'),
      );

      // Page navigation start invalidates prior capability immediately.
      await backend.emitToDart('onPageStarted', <String, dynamic>{
        'viewId': rec.viewId,
        'url': trustedPluginUrl,
      });
      await backend.emitToDart('onBridgeMessage', <String, dynamic>{
        'viewId': rec.viewId,
        'message': jsonEncode(<String, dynamic>{
          'capability': capability,
          'action': 'locale.set',
          'params': <String, dynamic>{'lang': 'es'},
        }),
      });
      expect(receivedDeeplinks, hasLength(1));

      // 5. Session reset clears cache, localStorage, cookies, sessionStorage, scroll, and reloads target.
      triggerSessionReset();
      await tester.pump();
      await tester.pump();

      expect(
        rec.clearedKinds,
        containsAll(<String>['cache', 'localStorage', 'cookies']),
      );
      expect(rec.scrollCalls, contains(Offset.zero));
      expect(
        rec.evaluatedScripts.any((s) => s.contains('sessionStorage.clear()')),
        isTrue,
      );

      // Unmounting disposes the native ephemeral WebKitGTK view and texture.
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
      expect(rec.disposed, isTrue);
    },
  );

  testWidgets(
    'Multiple simultaneous Linux SignageWebView zones allocate isolated ephemeral viewIds/textures '
    'and non-interactive zones ignore pointer input',
    (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Row(
              children: const <Widget>[
                SizedBox(
                  width: 300,
                  height: 200,
                  child: SignageWebView(
                    url: 'https://portal-a.example.com/screen',
                    zoneId: 'zone-a',
                    interactive: false,
                    allowedActions: <String>['*'],
                  ),
                ),
                SizedBox(
                  width: 300,
                  height: 200,
                  child: SignageWebView(
                    url: 'file:///etc/passwd',
                    zoneId: 'zone-b',
                    interactive: true,
                    allowedActions: <String>['*'],
                  ),
                ),
              ],
            ),
          ),
        ),
      );
      await tester.pump();
      await tester.pump();

      expect(backend.views, hasLength(2));
      final viewsList = backend.views.values.toList();
      final viewA = viewsList[0];
      final viewB = viewsList[1];

      expect(viewA.viewId, isNot(equals(viewB.viewId)));
      expect(viewA.textureId, isNot(equals(viewB.textureId)));

      // View A loaded untrusted HTTPS URL without trustedScopePrefix and never gets JS capability.
      expect(viewA.loadedUrls.last, 'https://portal-a.example.com/screen');
      expect(viewA.trustedScopePrefixes.last, isNull);
      await backend.emitToDart('onPageFinished', <String, dynamic>{
        'viewId': viewA.viewId,
        'url': 'https://portal-a.example.com/screen',
      });
      await tester.pump();
      expect(_extractInjectedCapability(viewA.evaluatedScripts), isNull);

      // View A has interactive: false -> tapping it does not forward pointer events.
      await tester.tap(
        find.byKey(
          ValueKey<String>('linux-webkitgtk-texture-${viewA.textureId}'),
        ),
        warnIfMissed: false,
      );
      await tester.pump();
      expect(viewA.pointerEvents, isEmpty);

      // View B had dangerous file:// URL -> fails closed to about:blank.
      expect(viewB.loadedUrls.last, 'about:blank');
    },
  );

  testWidgets(
    'ZonePlayer mounts Linux WebKitGTK Texture for verified signed plugin widget and enforces derived allowlists',
    (tester) async {
      final fixtures = await tester.runAsync(() async {
        final dir = await Directory.systemTemp.createTemp(
          'ws_linux_zone_plugin_',
        );
        final cache = OfflineCache(dir, enforceReadOnly: false);
        await cache.init();
        final gate = PrePlaybackGate(cache: cache);

        final serverKp = await Ed25519().newKeyPair();
        final serverPub = await serverKp.extractPublicKey();

        final htmlBytes = utf8.encode(
          '<!doctype html><html><head></head><body>Linux Audience Counter</body></html>',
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
            'config': <String, dynamic>{'threshold': 2},
          },
        );
        final manifest = Manifest(
          version: 1,
          manifestId: 'man-linux-plugin',
          workspaceId: 'ws-1',
          deviceId: 'dev-linux-1',
          issuedAtUtc: '2026-12-24T00:00:00Z',
          template: const TemplateSpec(
            id: 'tpl-linux',
            name: 'Linux Layout',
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
                playlistId: 'pl-linux',
              ),
            ],
          ),
          playlists: const <PlaylistSpec>[
            PlaylistSpec(
              id: 'pl-linux',
              name: 'Plugin Loop',
              syncEnabled: false,
              epochAnchorMs: 0,
              items: <PlaylistItemSpec>[
                PlaylistItemSpec(
                  id: 'it-plugin',
                  type: 'web',
                  url:
                      '/api/v1/device/plugins/com.whysignage.ai-audience-counter/assets/widget/index.html',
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
          if (backend.views.isNotEmpty &&
              backend.views.values.first.loadedUrls.isNotEmpty) {
            break;
          }
        }
        await tester.pump();

        expect(backend.views, hasLength(1));
        final rec = backend.views.values.single;
        expect(
          find.byKey(
            ValueKey<String>('linux-webkitgtk-texture-${rec.textureId}'),
          ),
          findsOneWidget,
        );
        final loadedUrl = rec.loadedUrls.last;
        expect(loadedUrl, startsWith('http://127.0.0.1:'));
        expect(
          loadedUrl,
          contains(
            '/plugins/com.whysignage.ai-audience-counter/widget/index.html',
          ),
        );

        rec.evaluatedScripts.clear();
        await backend.emitToDart('onPageFinished', <String, dynamic>{
          'viewId': rec.viewId,
          'url': loadedUrl,
        });
        await tester.pump();

        final capability = _extractInjectedCapability(rec.evaluatedScripts);
        expect(capability, isNotNull);

        await backend.emitToDart('onBridgeMessage', <String, dynamic>{
          'viewId': rec.viewId,
          'message': jsonEncode(<String, dynamic>{
            'capability': capability,
            'action': 'locale.set',
            'params': <String, dynamic>{'lang': 'de'},
          }),
        });
        await backend.emitToDart('onBridgeMessage', <String, dynamic>{
          'viewId': rec.viewId,
          'message': jsonEncode(<String, dynamic>{
            'capability': capability,
            'action': 'template.load',
            'params': <String, dynamic>{'id': 'tpl-hijack'},
          }),
        });
        expect(interactiveCtrl.activeLocale, 'de');
        expect(interactiveCtrl.activeTemplateOverrideId, isNull);

        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump();
        await tester.runAsync(() => LocalHtml5BundleServer.instance.stop());
      }, _RealHttpOverrides());
    },
  );
}
