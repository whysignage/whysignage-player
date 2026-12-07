import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:whysignage_player/core/models/device_identity.dart';
import 'package:whysignage_player/core/system/device_capabilities.dart';
import 'package:whysignage_player/core/ui/tv_focus_wrapper.dart';
import 'package:whysignage_player/features/onboarding/onboarding_screen.dart';

void main() {
  test('tvOverscanPadding applies 5% margin for TV and zero otherwise', () {
    const tvViewport = Size(1920, 1080);
    expect(
      tvOverscanPadding(tvViewport, isTv: true),
      const EdgeInsets.symmetric(horizontal: 96, vertical: 54),
    );
    expect(tvOverscanPadding(tvViewport, isTv: false), EdgeInsets.zero);
  });

  test('DeviceCapabilitiesEnvelope serializes android_tv, fire_tv, and linux accurately', () {
    final fire = DeviceCapabilitiesEnvelope.buildForPlatform(
      osName: 'android',
      isFireOs: true,
      isAndroidTv: false,
      supportsHevc: true,
      supportsAv1: true,
      diskFreeMb: 2048,
    );
    final fireJson = fire.toJson();
    expect(fire.isTv, isTrue);
    expect(fireJson['platform'], 'fire_tv');
    expect(fireJson['runtime_engine'], 'flutter_mpv');
    final fireCaps = fireJson['capabilities'] as Map<String, dynamic>;
    expect(fireCaps['remote_dpad'], isTrue);
    expect(fireCaps['rtsp_native'], isTrue);
    expect(fireCaps['video_codecs'], ['h264', 'hevc', 'av1']);
    expect(fireCaps['pqc_hybrid_v2'], isTrue);

    final androidTv = DeviceCapabilitiesEnvelope.buildForPlatform(
      osName: 'android',
      isAndroidTv: true,
      isFireOs: false,
      hasTouchscreen: false,
    );
    expect(androidTv.isTv, isTrue);
    expect(androidTv.platform, 'android_tv');
    expect(androidTv.capabilities.touchInteractive, isFalse);

    final desktop = DeviceCapabilitiesEnvelope.buildForPlatform(osName: 'linux');
    expect(desktop.isTv, isFalse);
    expect(desktop.capabilities.maxConcurrentVideos, 4);
  });

  test('AndroidManifest and Gradle support Android TV / Fire TV without GMS', () {
    final manifest =
        File('android/app/src/main/AndroidManifest.xml').readAsStringSync();
    expect(manifest, contains('android.software.leanback" android:required="false"'));
    expect(manifest, contains('android.hardware.touchscreen" android:required="false"'));
    expect(manifest, contains('android.intent.category.LEANBACK_LAUNCHER'));
    expect(manifest, contains('android:banner="@drawable/tv_banner"'));
    expect(manifest, contains('android.permission.RECEIVE_BOOT_COMPLETED'));
    expect(manifest, contains('android.permission.WAKE_LOCK'));

    expect(
      File('android/app/src/main/res/drawable-xhdpi/tv_banner.png').existsSync(),
      isTrue,
    );

    final gradle = File('android/app/build.gradle.kts').readAsStringSync();
    expect(gradle.contains('com.google.android.gms'), isFalse);
    expect(gradle.contains('firebase'), isFalse);
  });

  testWidgets('TvFocusableScope traverses D-pad arrows, activates with Select, and handles Back',
      (tester) async {
    var firstActivated = false;
    var secondActivated = false;
    var backPressed = false;

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: TvFocusableScope(
            applyOverscanSafeArea: true,
            onBack: () => backPressed = true,
            child: Column(
              children: [
                TextButton(
                  key: const Key('tv-btn-1'),
                  autofocus: true,
                  onPressed: () => firstActivated = true,
                  child: const Text('First Action'),
                ),
                TextButton(
                  key: const Key('tv-btn-2'),
                  onPressed: () => secondActivated = true,
                  child: const Text('Second Action'),
                ),
              ],
            ),
          ),
        ),
      ),
    );
    await tester.pump();

    await tester.sendKeyEvent(LogicalKeyboardKey.select);
    await tester.pump();
    expect(firstActivated, isTrue);

    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pump();
    expect(secondActivated, isTrue);

    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pump();
    expect(backPressed, isTrue);

    final shortcuts = tester.widget<Shortcuts>(find.descendant(
      of: find.byType(TvFocusableScope),
      matching: find.byType(Shortcuts),
    ));
    expect(
      shortcuts.shortcuts.keys.any(
        (k) => k is SingleActivator && k.trigger == LogicalKeyboardKey.goBack,
      ),
      isTrue,
    );
  });

  testWidgets('OnboardingScreen renders cleanly in 1920x1080 TV overscan mode', (tester) async {
    tester.view.physicalSize = const Size(1920, 1080);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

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
          isTvMode: true,
          localeCode: 'it',
          onPairSubmit: ({
            required String serverId,
            required String serverUrl,
            required String relayUrl,
            required String enrollmentToken,
          }) async {},
          onPollNow: () {},
          onOpenLinuxPoc: () {},
          onStartOfflineDemo: () {},
        ),
      ),
    );
    await tester.pump();
    expect(find.byType(TvFocusableScope), findsOneWidget);
    expect(find.byKey(const Key('try-offline-demo-button')), findsOneWidget);
  });
}
