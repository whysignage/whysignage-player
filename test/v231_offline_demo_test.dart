import 'memory_identity_vault.dart';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:whysignage_player/app.dart';
import 'package:whysignage_player/core/i18n/app_localizations.dart';
import 'package:whysignage_player/core/models/device_identity.dart';
import 'package:whysignage_player/features/demo/offline_demo_catalog.dart';
import 'package:whysignage_player/features/demo/offline_demo_screen.dart';
import 'package:whysignage_player/features/onboarding/onboarding_screen.dart';

import 'support/temporary_files.dart';

Future<void> _pumpUntilFound(
  WidgetTester tester,
  Finder finder, {
  Duration timeout = const Duration(seconds: 10),
}) async {
  final deadline = DateTime.now().add(timeout);
  while (DateTime.now().isBefore(deadline)) {
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 25)));
    await tester.pump(const Duration(milliseconds: 50));
    if (finder.evaluate().isNotEmpty) {
      return;
    }
  }
  fail('Timed out waiting for $finder');
}

void main() {
  test('All 14 locales define complete offline demo strings', () {
    const keys = [
      'try_offline_demo',
      'offline_demo_badge',
      'offline_demo_exit',
      'demo_scene_cafe',
      'demo_scene_corporate',
    ];
    for (final loc in AppLocalizations.supportedLocales) {
      final l10n = AppLocalizations(loc);
      for (final k in keys) {
        final v = l10n.tr(k).trim();
        expect(v, isNotEmpty, reason: 'Missing $k for locale $loc');
        expect(v, isNot(k), reason: 'Untranslated $k for locale $loc');
      }
    }
  });

  testWidgets('OnboardingScreen exposes discreet Try Offline Demo button', (tester) async {
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    var demoLaunched = false;
    const id = DeviceIdentity(
      ed25519SeedB64: 'seed',
      ed25519PublicB64: 'pub',
      x25519PrivateB64: 'xpriv',
      x25519PublicB64: 'xpub',
    );

    await tester.pumpWidget(
      MaterialApp(
        home: OnboardingScreen(
          identity: id,
          localeCode: 'en',
          onPairSubmit: ({
            required String serverId,
            required String serverUrl,
            required String relayUrl,
            required String enrollmentToken,
          }) async {},
          onPollNow: () {},
          onOpenLinuxPoc: () {},
          onStartOfflineDemo: () => demoLaunched = true,
        ),
      ),
    );

    final btn = find.byKey(const Key('try-offline-demo-button'));
    expect(btn, findsOneWidget);
    expect(find.text('Try Offline Demo'), findsOneWidget);

    await tester.ensureVisible(btn);
    await tester.tap(btn);
    await tester.pump();
    expect(demoLaunched, isTrue);
  });

  testWidgets(
      'OfflineDemoScreen renders preloaded 4-zone showcase and switches scenes in Landscape & Portrait',
      (tester) async {
    Future<void> verifyViewport(Size size) async {
      final tmpDir = Directory.systemTemp.createTempSync('ws_offline_demo_test_');
      try {
        tester.view.physicalSize = size;
        tester.view.devicePixelRatio = 1.0;

        var exited = false;
        await tester.pumpWidget(
          MaterialApp(
            home: OfflineDemoScreen(
              localeCode: 'it',
              enableMediaKit: false,
              cacheDirectory: tmpDir,
              onExit: () => exited = true,
            ),
          ),
        );

        await _pumpUntilFound(tester, find.text('Espresso Monorigine'));
        expect(find.text('Demo Offline'), findsOneWidget);
        expect(find.text('Selezione del Giorno'), findsOneWidget);
        expect(find.text('Espresso Monorigine'), findsOneWidget);
        expect(find.textContaining('Atelier Solare'), findsWidgets);

        // Switch scenario to Corporate Lobby
        await tester.tap(find.byKey(const Key('demo-scene-corporate')));
        await tester.pump();
        await _pumpUntilFound(tester, find.text('Product Design Review'));
        expect(find.text('Sale Riunioni Oggi'), findsOneWidget);
        expect(find.text('Product Design Review'), findsOneWidget);

        // Tap Exit
        await tester.tap(find.byKey(const Key('exit-offline-demo-button')));
        await tester.pump();
        expect(exited, isTrue);
      } finally {
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump();
        await removeDemoDirectory(tester, tmpDir);
      }
    }

    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    await verifyViewport(const Size(1280, 720));
    await verifyViewport(const Size(390, 844));
  });

  testWidgets('Offline demo supports TV arrows and OK from entry to exit', (
    tester,
  ) async {
    final directory = Directory.systemTemp.createTempSync('ws_demo_dpad_test_');
    addTearDown(() { if (directory.existsSync()) directory.deleteSync(recursive: true); });
    tester.view.physicalSize = const Size(1920, 1080);
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    var exits = 0;

    await tester.pumpWidget(
      MaterialApp(
        home: OfflineDemoScreen(
          localeCode: 'it',
          enableMediaKit: false,
          cacheDirectory: directory,
          onExit: () => exits++,
        ),
      ),
    );
    await _pumpUntilFound(tester, find.text('Selezione del Giorno'));
    expect(
      Focus.of(tester.element(find.text('Caffetteria & Retail'))).hasFocus,
      isTrue,
    );

    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.pump();
    expect(
      Focus.of(tester.element(find.text('Lobby Aziendale'))).hasFocus,
      isTrue,
    );
    final lobbyButton = tester.widget<TextButton>(find.widgetWithText(
      TextButton,
      'Lobby Aziendale',
    ));
    expect(
      lobbyButton.style!.side!.resolve({WidgetState.focused}),
      const BorderSide(color: Colors.white, width: 2),
    );
    expect(lobbyButton.style!.side!.resolve({})!.color, isNot(Colors.white));
    expect(find.text('Selezione del Giorno'), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.select);
    await _pumpUntilFound(tester, find.text('Sale Riunioni Oggi'));

    await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.select);
    await _pumpUntilFound(tester, find.text('Selezione del Giorno'));

    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.pump();
    if (Platform.isAndroid || Platform.isMacOS || Platform.isWindows) {
      expect(Focus.of(tester.element(find.text('This easy · EN'))).hasFocus, isTrue);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await tester.pump();
    }
    expect(
      Focus.of(tester.element(find.text('Esci dalla Demo'))).hasFocus,
      isTrue,
    );
    await tester.sendKeyEvent(LogicalKeyboardKey.select);
    await tester.pump();
    expect(exits, 1);
    await tester.pumpWidget(const SizedBox.shrink());
    await removeDemoDirectory(tester, directory);
  });

  testWidgets('WhySignageApp transitions between OnboardingScreen and OfflineDemoScreen cleanly',
      (tester) async {
    SharedPreferences.setMockInitialValues({});
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    await tester.pumpWidget(
      WhySignageApp(
        identityVault: MemoryIdentityVault(),        enableMediaKit: false,
      ),
    );

    await _pumpUntilFound(tester, find.byKey(const Key('try-offline-demo-button')));

    // Switch onboarding language to English first
    final enChip = find.byKey(const Key('onboarding-locale-en'));
    await tester.ensureVisible(enChip);
    await tester.tap(enChip);
    await tester.pump();

    final demoBtn = find.byKey(const Key('try-offline-demo-button'));
    expect(demoBtn, findsOneWidget);

    await tester.ensureVisible(demoBtn);
    await tester.tap(demoBtn);
    await tester.pump();

    await _pumpUntilFound(tester, find.text('Today’s Artisanal Menu'));
    expect(find.byType(OfflineDemoScreen), findsOneWidget);

    await tester.tap(find.byKey(const Key('exit-offline-demo-button')));
    await _pumpUntilFound(tester, find.byKey(const Key('try-offline-demo-button')));

    expect(find.byType(OfflineDemoScreen), findsNothing);
    expect(find.byKey(const Key('try-offline-demo-button')), findsOneWidget);

    // Unmount app and advance fake clock past pending 3s NtpClock.sync timeout
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds: 4));
  });

  test('OfflineDemoCatalog caches all 4 JPG blobs with verified SHA-256 and SHA-384', () async {
    TestWidgetsFlutterBinding.ensureInitialized();
    final tmpDir = Directory.systemTemp.createTempSync('ws_offline_catalog_test_');
    try {
      final prepared = await OfflineDemoCatalog.prepare(
        scenario: OfflineDemoScenario.cafeRetail,
        cacheDirectory: tmpDir,
      );
      expect(prepared.assets.length, 4);
      for (final a in prepared.assets) {
        expect(a.sha256Hash.length, 64);
        expect(a.sha384Hash?.length, 96);
        expect(await prepared.cache.hasVerifiedBlob(a.sha256Hash), isTrue);
      }
    } finally {
      if (tmpDir.existsSync()) {
        tmpDir.deleteSync(recursive: true);
      }
    }
  });
}
