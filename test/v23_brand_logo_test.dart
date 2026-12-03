import 'dart:io';

import 'package:flutter_svg/flutter_svg.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:whysignage_player/core/models/device_identity.dart';
import 'package:whysignage_player/core/models/manifest.dart';
import 'package:whysignage_player/core/sync/ntp_clock.dart';
import 'package:whysignage_player/core/ui/brand_logo.dart';
import 'package:whysignage_player/features/onboarding/onboarding_screen.dart';
import 'package:whysignage_player/features/player/multizone_stage.dart';

void main() {
  testWidgets('WhySignageBrandLogo renders SvgPicture for icon/full dark and light variants',
      (WidgetTester tester) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Column(
          children: [
            WhySignageBrandLogo(
              variant: BrandLogoVariant.icon,
              dark: true,
              width: 48,
              height: 48,
            ),
            WhySignageBrandLogo(
              variant: BrandLogoVariant.full,
              dark: false,
              height: 80,
            ),
          ],
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byType(SvgPicture), findsNWidgets(2));
  });

  test('Dark SVG assets use the official white and red without blue', () {
    for (final path in [
      'assets/brand/whysignage-icon-dark.svg',
      'assets/brand/whysignage-logo-dark.svg',
    ]) {
      final svg = File(path).readAsStringSync();
      expect(svg.contains('#FFFFFF'), isTrue, reason: '$path missing #FFFFFF');
      expect(svg.contains('#FF0000'), isTrue, reason: '$path missing #FF0000');
      expect(svg.contains('#041F57'), isFalse, reason: '$path still has #041F57');
    }
  });

  testWidgets('OnboardingScreen uses WhySignageBrandLogo instead of generic TV icon',
      (WidgetTester tester) async {
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() => tester.view.resetPhysicalSize());

    await tester.pumpWidget(
      MaterialApp(
        home: OnboardingScreen(
          identity: const DeviceIdentity(
            ed25519SeedB64: 'seed',
            ed25519PublicB64: 'pub',
            x25519PrivateB64: 'xpriv',
            x25519PublicB64: 'xpub',
          ),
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
    await tester.pumpAndSettle();

    expect(find.byType(WhySignageBrandLogo), findsOneWidget);
    expect(find.byIcon(Icons.tv), findsNothing);
  });

  testWidgets('MultizoneStage fallback screen displays WhySignageBrandLogo and Powered by WhySignage badge',
      (WidgetTester tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: MultizoneStage(
          manifest: const Manifest(
            version: 1,
            manifestId: 'm-empty',
            workspaceId: 'ws-1',
            deviceId: 'dev-1',
            issuedAtUtc: '2026-11-27T10:00:00Z',
            template: TemplateSpec(
              id: 't-empty',
              name: 'Empty',
              width: 1920,
              height: 1080,
              zones: [],
            ),
            playlists: [],
            assets: [],
          ),
          clock: NtpClock(),
          enableMediaKit: false,
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byType(WhySignageBrandLogo), findsNWidgets(2));
    expect(find.byIcon(Icons.tv), findsNothing);
    expect(find.text('WhySignage'), findsOneWidget);
    expect(find.text('Powered by WhySignage'), findsOneWidget);
  });
}
