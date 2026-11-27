import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:whysignage_player/core/models/device_identity.dart';
import 'package:whysignage_player/core/models/manifest.dart';
import 'package:whysignage_player/core/sync/ntp_clock.dart';
import 'package:whysignage_player/features/onboarding/onboarding_screen.dart';
import 'package:whysignage_player/features/player/multizone_stage.dart';
import 'package:whysignage_player/features/player/signage_webview.dart';

void main() {
  testWidgets('OnboardingScreen submits Server ID and displays physical screen confirmation code',
      (tester) async {
    String? capturedServerId;
    const baseIdentity = DeviceIdentity(
      ed25519SeedB64: 'seed',
      ed25519PublicB64: 'pub',
      x25519PrivateB64: 'xpriv',
      x25519PublicB64: 'xpub',
    );

    await tester.pumpWidget(
      MaterialApp(
        home: OnboardingScreen(
          identity: baseIdentity,
          onPairSubmit: ({
            required String serverId,
            required String serverUrl,
            required String relayUrl,
            required String enrollmentToken,
          }) async {
            capturedServerId = serverId;
          },
          onPollNow: () {},
          onOpenLinuxPoc: () {},
        ),
      ),
    );

    await tester.enterText(find.byType(TextField).first, 'srv-k7x9-m2p4-9a8b');
    await tester.tap(find.text('Connetti e Genera Codice'));
    await tester.pump();
    expect(capturedServerId, 'srv-k7x9-m2p4-9a8b');

    // Pending approval displays physical confirmation code
    await tester.pumpWidget(
      MaterialApp(
        home: OnboardingScreen(
          identity: baseIdentity.copyWith(
            serverId: 'srv-k7x9-m2p4-9a8b',
            pairingState: PairingState.pendingApproval,
          ),
          confirmationCode: 'K7X9-M2P4',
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

    expect(find.text('QUARANTENA ZERO-TRUST (PENDING_APPROVAL)'), findsOneWidget);
    expect(find.text('K7X9-M2P4'), findsOneWidget);
  });

  testWidgets('MultizoneStage renders safe fallback and multizone layout', (tester) async {
    final clock = NtpClock();

    // 1. Safe fallback when manifest is null
    await tester.pumpWidget(
      MaterialApp(
        home: MultizoneStage(
          manifest: null,
          clock: clock,
          enableMediaKit: false,
        ),
      ),
    );
    expect(find.text('WhySignage'), findsOneWidget);

    // 2. Multizone layout renders zones without media_kit native bindings
    const manifest = Manifest(
      version: 1,
      manifestId: 'm1',
      workspaceId: 'w1',
      deviceId: 'd1',
      issuedAtUtc: '2026-11-26T12:00:00Z',
      template: TemplateSpec(
        id: 't1',
        name: 'Dual',
        width: 1920,
        height: 1080,
        zones: [
          ZoneSpec(
            id: 'z1',
            name: 'Main Zone',
            x: 0,
            y: 0,
            w: 0.7,
            h: 1,
            zIndex: 1,
            audioEnabled: true,
            volume: 80,
            interactive: false,
            playlistId: 'p1',
          ),
          ZoneSpec(
            id: 'z2',
            name: 'Side Widget',
            x: 0.7,
            y: 0,
            w: 0.3,
            h: 1,
            zIndex: 2,
            audioEnabled: false,
            volume: 0,
            interactive: true,
            playlistId: 'p2',
          ),
        ],
      ),
      playlists: [],
      assets: [],
    );

    await tester.pumpWidget(
      MaterialApp(
        home: MultizoneStage(
          manifest: manifest,
          clock: clock,
          enableMediaKit: false,
        ),
      ),
    );
    expect(find.byKey(const ValueKey('zone-z1')), findsOneWidget);
    expect(find.byKey(const ValueKey('zone-z2')), findsOneWidget);
    expect(find.text('Main Zone'), findsNothing);
    expect(find.text('Side Widget'), findsNothing);
  });

  test('SignageWebView deeplink allowlist enforces zone permissions', () {
    expect(
      SignageWebView.isActionAllowed(
        Uri.parse('whysignage://playlist/switch?zone=main&id=promo'),
        ['playlist.switch'],
      ),
      true,
    );
    expect(
      SignageWebView.isActionAllowed(
        Uri.parse('whysignage://template/load?id=admin'),
        ['playlist.switch'],
      ),
      false,
    );
  });
}
