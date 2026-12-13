import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:whysignage_player/core/cache/html5_bundle_server.dart';
import 'package:whysignage_player/core/models/device_identity.dart';
import 'package:whysignage_player/features/onboarding/onboarding_screen.dart';
import 'package:whysignage_player/features/player/zone_player.dart';

class _DirectHttpOverrides extends HttpOverrides {}

void main() {
  test('parseDevicePluginAssetUrl extracts pluginId and entrypoint path', () {
    final rel = parseDevicePluginAssetUrl('/api/v1/device/plugins/com.acme.ticker/assets/widget/index.html');
    expect(rel, isNotNull);
    expect(rel!.pluginId, 'com.acme.ticker');
    expect(rel.entrypoint, 'widget/index.html');

    final abs = parseDevicePluginAssetUrl('https://cms.local:8090/api/v1/device/plugins/my-plugin/assets/index.html');
    expect(abs, isNotNull);
    expect(abs!.pluginId, 'my-plugin');
    expect(abs.entrypoint, 'index.html');

    expect(parseDevicePluginAssetUrl('https://example.com/other/path'), isNull);
  });

  test('LocalHtml5BundleServer serves verified plugin widget offline with SDK injection and path guard', () async {
    await HttpOverrides.runWithHttpOverrides(() async {
      final tmpDir = await Directory.systemTemp.createTemp('ws-plugin-widget-test-');
      final srv = LocalHtml5BundleServer();
      try {
        final htmlFile = File('${tmpDir.path}/verified_html.blob');
        await htmlFile.writeAsString('<html><head><title>Widget</title></head><body>Hi</body></html>');
        final jsFile = File('${tmpDir.path}/verified_js.blob');
        await jsFile.writeAsString('window.__tickerReady = true;');

        final entryUrl = await srv.preparePluginWidgetUrl(
          'com.acme.ticker',
          'widget/index.html',
          {
            'widget/index.html': htmlFile,
            'widget/app.js': jsFile,
          },
        );

        final client = HttpClient();
        try {
          final htmlReq = await client.getUrl(Uri.parse(entryUrl));
          final htmlResp = await htmlReq.close();
          final htmlBody = await utf8.decodeStream(htmlResp);
          expect(htmlResp.statusCode, HttpStatus.ok);
          expect(htmlResp.headers.contentType?.mimeType, 'text/html');
          expect(htmlBody, contains('/__whysignage_sdk.js'));
          expect(htmlBody, contains('Hi'));

          final jsUri = Uri.parse(entryUrl).resolve('app.js');
          final jsReq = await client.getUrl(jsUri);
          final jsResp = await jsReq.close();
          final jsBody = await utf8.decodeStream(jsResp);
          expect(jsResp.statusCode, HttpStatus.ok);
          expect(jsResp.headers.contentType?.mimeType, 'application/javascript');
          expect(jsBody, contains('__tickerReady'));

          final traversalUri = Uri.parse(entryUrl).resolve('/plugins/com.acme.ticker/../secret');
          final travReq = await client.getUrl(traversalUri);
          final travResp = await travReq.close();
          await travResp.drain<void>();
          expect(travResp.statusCode, anyOf(HttpStatus.forbidden, HttpStatus.notFound));
        } finally {
          client.close(force: true);
        }
      } finally {
        await srv.stop();
        if (await tmpDir.exists()) {
          await tmpDir.delete(recursive: true);
        }
      }
    }, _DirectHttpOverrides());
  });

  testWidgets('OnboardingScreen switches across it, en, ar (RTL), and he (RTL) locales', (tester) async {
    const identity = DeviceIdentity(
      ed25519SeedB64: 'seed',
      ed25519PublicB64: 'pub',
      x25519PrivateB64: 'xpriv',
      x25519PublicB64: 'xpub',
    );
    String? latestLocale;

    await tester.pumpWidget(
      MaterialApp(
        home: OnboardingScreen(
          identity: identity,
          onPairSubmit: ({
            required String serverId,
            required String serverUrl,
            required String relayUrl,
            required String enrollmentToken,
          }) async {},
          onPollNow: () {},
          onOpenLinuxPoc: () {},
          onLocaleChanged: (loc) => latestLocale = loc,
        ),
      ),
    );

    expect(find.text('Connetti e Genera Codice'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('onboarding-locale-en')));
    await tester.pumpAndSettle();
    expect(latestLocale, 'en');
    expect(find.text('Connect & Generate Code'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('onboarding-locale-ar')));
    await tester.pumpAndSettle();
    expect(latestLocale, 'ar');
    expect(find.text('اتصال وإنشاء الرمز'), findsOneWidget);
    final arDir = tester.widget<Directionality>(
      find.ancestor(of: find.byType(Scaffold), matching: find.byType(Directionality)).first,
    );
    expect(arDir.textDirection, TextDirection.rtl);

    await tester.tap(find.byKey(const ValueKey('onboarding-locale-he')));
    await tester.pumpAndSettle();
    expect(latestLocale, 'he');
    expect(find.text('התחבר וצור קוד'), findsOneWidget);
    final heDir = tester.widget<Directionality>(
      find.ancestor(of: find.byType(Scaffold), matching: find.byType(Directionality)).first,
    );
    expect(heDir.textDirection, TextDirection.rtl);
  });
}
