import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:whysignage_player/core/analytics/pop_recorder.dart';
import 'package:whysignage_player/core/cache/offline_cache.dart';
import 'package:whysignage_player/core/models/device_identity.dart';
import 'package:whysignage_player/core/models/manifest.dart';
import 'package:whysignage_player/core/sync/ntp_clock.dart';
import 'package:whysignage_player/features/onboarding/onboarding_screen.dart';
import 'package:whysignage_player/features/player/interactive_controller.dart';
import 'package:whysignage_player/features/player/multizone_stage.dart';
import 'package:whysignage_player/features/player/signage_webview.dart';

void main() {
  test('SignageWebView.performSessionCleanup clears cache, storage, cookies, and scroll even if a backend throws',
      () async {
    final calls = <String>[];
    await SignageWebView.performSessionCleanup(
      clearCache: () async => calls.add('cache'),
      clearLocalStorage: () async => calls.add('localStorage'),
      clearCookies: () async {
        calls.add('cookies_throw');
        throw UnimplementedError('mock unsupported');
      },
      scrollTo: (x, y) async => calls.add('scroll:$x,$y'),
      runJavaScript: (js) async => calls.add('js:${js.contains('sessionStorage')}'),
    );

    expect(calls, [
      'cache',
      'localStorage',
      'cookies_throw',
      'scroll:0,0',
      'js:true',
    ]);
  });

  test('InteractiveController handles whysignage://event/emit allowlist and forwards custom event',
      () async {
    final tmp = await Directory.systemTemp.createTemp('ws_v217_evt_');
    addTearDown(() => tmp.delete(recursive: true));

    final recorder = PopRecorder(tmp);
    String? emittedZone;
    String? emittedName;
    String? emittedMeta;

    final ctrl = InteractiveController(
      defaultLocale: 'it',
      recorder: recorder,
      deviceId: 'dev-1',
      onCustomEvent: (zoneId, name, meta) {
        emittedZone = zoneId;
        emittedName = name;
        emittedMeta = meta;
      },
    );
    addTearDown(ctrl.dispose);

    final blocked = ctrl.handleDeeplink(
      Uri.parse('whysignage://event/emit?name=cta&meta=x'),
      sourceZoneId: 'z-web',
      allowedActions: const ['locale.set'],
    );
    expect(blocked, isFalse);
    expect(emittedName, isNull);

    final allowed = ctrl.handleDeeplink(
      Uri.parse('whysignage://event/emit?name=button_cta_clicked&meta=offerta_1'),
      sourceZoneId: 'z-web',
      allowedActions: const ['events.emit'],
    );
    expect(allowed, isTrue);
    expect(emittedZone, 'z-web');
    expect(emittedName, 'button_cta_clicked');
    expect(emittedMeta, 'offerta_1');
    await Future<void>.delayed(const Duration(milliseconds: 50));
  });

  test('OfflineCache persists white-label branding across restarts', () async {
    final tmp = await Directory.systemTemp.createTemp('ws_v217_brand_');
    addTearDown(() => tmp.delete(recursive: true));

    final cache = OfflineCache(tmp);
    await cache.saveCachedBranding(
      const FallbackSpec(
        mode: 'white_label',
        label: 'Acme Signage',
        subtitle: 'Display Hub Privato',
        primaryColor: '#10b981',
        hidePoweredBy: true,
      ),
    );

    final cacheReloaded = OfflineCache(tmp);
    final loaded = await cacheReloaded.loadCachedBranding();
    expect(loaded, isNotNull);
    expect(loaded!.label, 'Acme Signage');
    expect(loaded.subtitle, 'Display Hub Privato');
    expect(loaded.primaryColor, '#10b981');
    expect(loaded.hidePoweredBy, isTrue);
  });

  testWidgets('OnboardingScreen and MultizoneStage render persisted white-label branding',
      (WidgetTester tester) async {
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() => tester.view.resetPhysicalSize());

    const branding = FallbackSpec(
      mode: 'white_label',
      label: 'Acme Retail TV',
      subtitle: 'Terminale Negozio Autorizzato',
      primaryColor: '#0ea5e9',
      hidePoweredBy: true,
    );

    await tester.pumpWidget(
      MaterialApp(
        home: OnboardingScreen(
          identity: const DeviceIdentity(
            ed25519SeedB64: 'seed',
            ed25519PublicB64: 'pub',
            x25519PrivateB64: 'xpriv',
            x25519PublicB64: 'xpub',
          ),
          branding: branding,
          onPairSubmit: ({
            required String serverId,
            required String serverUrl,
            required String relayUrl,
            required String enrollmentToken,
          }) async {},
          onPollNow: () {},
          onOpenLinuxPoc: () {},
        ),
      ),
    );
    await tester.pump();
    expect(find.text('Acme Retail TV'), findsOneWidget);
    expect(find.text('Terminale Negozio Autorizzato'), findsOneWidget);

    await tester.pumpWidget(
      MaterialApp(
        home: MultizoneStage(
          manifest: null,
          clock: NtpClock(),
          enableMediaKit: false,
          cachedBranding: branding,
        ),
      ),
    );
    await tester.pump();
    expect(find.text('Acme Retail TV'), findsOneWidget);
    expect(find.text('Terminale Negozio Autorizzato'), findsOneWidget);
    expect(find.text('Powered by WhySignage'), findsNothing);
  });
}
