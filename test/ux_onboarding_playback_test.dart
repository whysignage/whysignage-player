import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:whysignage_player/core/crypto/signage_crypto.dart';
import 'package:whysignage_player/core/models/device_identity.dart';
import 'package:whysignage_player/core/models/manifest.dart';
import 'package:whysignage_player/core/network/device_ws_client.dart';
import 'package:whysignage_player/core/network/pairing_service.dart';
import 'package:whysignage_player/core/sync/ntp_clock.dart';
import 'package:whysignage_player/core/sync/playback_priority.dart';
import 'package:whysignage_player/features/onboarding/onboarding_screen.dart';
import 'package:whysignage_player/features/player/multizone_stage.dart';
import 'package:whysignage_player/features/player/zone_player.dart';

class _FakeNtpClock extends NtpClock {
  int fakeNowMs = 1700000000000;

  @override
  int nowUtcMs() => fakeNowMs;
}

void main() {
  const baseIdentity = DeviceIdentity(
    ed25519SeedB64: 'seed',
    ed25519PublicB64: 'pub',
    x25519PrivateB64: 'xpriv',
    x25519PublicB64: 'xpub',
  );

  testWidgets('OnboardingScreen requires Server ID unless QR link is provided and supports cancel',
      (tester) async {
    String? capturedServerId;
    bool cancelled = false;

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
          onCancelPairing: () => cancelled = true,
          onOpenLinuxPoc: () {},
        ),
      ),
    );

    // Submitting without Server ID shows validation error and does not call onPairSubmit
    await tester.tap(find.text('Connetti e Genera Codice'));
    await tester.pump();
    expect(capturedServerId, isNull);
    expect(find.textContaining('Inserisci il Server ID'), findsOneWidget);

    // Providing a QR link auto-populates Server ID on submit
    final qrField = find.byWidgetPredicate(
      (w) => w is TextField && (w.decoration?.labelText?.contains('Link QR') ?? false),
    );
    await tester.enterText(qrField, 'whysignage://pair?server_id=srv-qr-1234');
    await tester.tap(find.text('Connetti e Genera Codice'));
    await tester.pump();
    expect(capturedServerId, equals('srv-qr-1234'));

    // Pending approval shows Annulla / Riprova abbinamento button
    await tester.pumpWidget(
      MaterialApp(
        home: OnboardingScreen(
          identity: baseIdentity.copyWith(
            serverId: 'srv-qr-1234',
            pairingState: PairingState.pendingApproval,
          ),
          confirmationCode: 'A1B2-C3D4',
          onPairSubmit: ({
            required String serverId,
            required String serverUrl,
            required String relayUrl,
            required String enrollmentToken,
          }) async {},
          onPollNow: () {},
          onCancelPairing: () => cancelled = true,
          onOpenLinuxPoc: () {},
        ),
      ),
    );

    expect(find.text('Annulla / Riprova abbinamento'), findsOneWidget);
    await tester.tap(find.text('Annulla / Riprova abbinamento'));
    await tester.pump();
    expect(cancelled, isTrue);
  });

  testWidgets('ZonePlayer rotates sequentially through non-synced playlist items',
      (tester) async {
    final clock = _FakeNtpClock();
    const playlist = PlaylistSpec(
      id: 'pl-seq',
      name: 'Sequential Images',
      syncEnabled: false,
      epochAnchorMs: 0,
      items: [
        PlaylistItemSpec(
          id: 'item-1',
          mediaId: 'med-1',
          type: 'image',
          durationMs: 1000,
          order: 0,
        ),
        PlaylistItemSpec(
          id: 'item-2',
          mediaId: 'med-2',
          type: 'image',
          durationMs: 1000,
          order: 1,
        ),
      ],
    );

    const zone = ZoneSpec(
      id: 'main',
      name: 'Main Zone',
      x: 0,
      y: 0,
      w: 1,
      h: 1,
      zIndex: 1,
      audioEnabled: false,
      volume: 0,
      interactive: false,
      playlistId: 'pl-seq',
    );

    await tester.pumpWidget(
      MaterialApp(
        home: ZonePlayer(
          zone: zone,
          playlist: playlist,
          assetsById: const {},
          signedEnvelope: null,
          pinnedServerPubKey: null,
          gate: null,
          clock: clock,
          enableMediaKit: false,
        ),
      ),
    );
    await tester.pump();
    expect(find.byKey(const ValueKey('pl:pl-seq:item-1:med-1:1000')), findsOneWidget);

    // Advance fake NTP clock past item-1 duration (1000ms) and trigger 500ms tick timer -> rotates to item-2
    clock.fakeNowMs += 1100;
    await tester.pump(const Duration(milliseconds: 600));
    await tester.pump();
    expect(find.byKey(const ValueKey('pl:pl-seq:item-2:med-2:1000')), findsOneWidget);
  });

  testWidgets('MultizoneStage renders black standby view when displayStandby is true',
      (tester) async {
    final clock = NtpClock();
    await tester.pumpWidget(
      MaterialApp(
        home: MultizoneStage(
          manifest: null,
          clock: clock,
          enableMediaKit: false,
          displayStandby: true,
        ),
      ),
    );
    expect(find.text('STANDBY • Schermo OFF'), findsOneWidget);
  });

  test('PairingService isolates storageKey and Ed25519 identity per profileName', () async {
    SharedPreferences.setMockInitialValues({});
    final defaultSvc = PairingService();
    final secondSvc = PairingService(profileName: 'display-2');
    expect(defaultSvc.storageKey, isNot(equals(secondSvc.storageKey)));
    expect(secondSvc.storageKey, endsWith('_display-2'));

    final id1 = await defaultSvc.loadOrCreateIdentity();
    final id2 = await secondSvc.loadOrCreateIdentity();
    expect(id1.ed25519PublicB64, isNot(equals(id2.ed25519PublicB64)));
  });

  testWidgets(
      'ZonePlayer switches at exact NTP sync boundary and renders slide/none transitions on live update',
      (tester) async {
    final clock = _FakeNtpClock()..fakeNowMs = 1700000000900; // 100ms before 1000ms boundary
    const zone = ZoneSpec(
      id: 'main',
      name: 'Main Zone',
      x: 0,
      y: 0,
      w: 1,
      h: 1,
      zIndex: 1,
      audioEnabled: false,
      volume: 0,
      interactive: false,
      playlistId: 'pl-sync',
    );
    const initialPlaylist = PlaylistSpec(
      id: 'pl-sync',
      name: 'Initially Unsynced',
      syncEnabled: false,
      epochAnchorMs: 1700000000000,
      items: [
        PlaylistItemSpec(
          id: 'item-1',
          mediaId: 'med-1',
          type: 'image',
          durationMs: 1000,
          order: 0,
          transition: 'fade',
        ),
        PlaylistItemSpec(
          id: 'item-2',
          mediaId: 'med-2',
          type: 'image',
          durationMs: 1000,
          order: 1,
          transition: 'fade',
        ),
      ],
    );

    await tester.pumpWidget(
      MaterialApp(
        home: ZonePlayer(
          zone: zone,
          playlist: initialPlaylist,
          assetsById: const {},
          signedEnvelope: null,
          pinnedServerPubKey: null,
          gate: null,
          clock: clock,
          enableMediaKit: false,
        ),
      ),
    );
    await tester.pump();
    expect(find.byKey(const ValueKey('pl:pl-sync:item-1:med-1:1000')), findsOneWidget);

    // Live update via manifest refresh: enable NTP sync + set slide transition
    const syncedSlidePlaylist = PlaylistSpec(
      id: 'pl-sync',
      name: 'Synced Slide',
      syncEnabled: true,
      epochAnchorMs: 1700000000000,
      items: [
        PlaylistItemSpec(
          id: 'item-1',
          mediaId: 'med-1',
          type: 'image',
          durationMs: 1000,
          order: 0,
          transition: 'slide',
        ),
        PlaylistItemSpec(
          id: 'item-2',
          mediaId: 'med-2',
          type: 'image',
          durationMs: 1000,
          order: 1,
          transition: 'slide',
        ),
      ],
    );

    await tester.pumpWidget(
      MaterialApp(
        home: ZonePlayer(
          zone: zone,
          playlist: syncedSlidePlaylist,
          assetsById: const {},
          signedEnvelope: null,
          pinnedServerPubKey: null,
          gate: null,
          clock: clock,
          enableMediaKit: false,
        ),
      ),
    );
    await tester.pump();
    expect(find.byKey(const ValueKey('pl:pl-sync:item-1:med-1:1000')), findsOneWidget);

    // Advance fake clock past the 1000ms epoch boundary and pump ONLY 115ms (well before 500ms tick)
    clock.fakeNowMs = 1700000001015;
    await tester.pump(const Duration(milliseconds: 115));
    await tester.pump(const Duration(milliseconds: 60));

    expect(find.byKey(const ValueKey('pl:pl-sync:item-2:med-2:1000')), findsOneWidget);
    expect(find.byType(SlideTransition), findsWidgets);

    final switcher = tester.widget<AnimatedSwitcher>(find.byType(AnimatedSwitcher));
    expect(switcher.duration, const Duration(milliseconds: 450));

    // Updating transition to 'none' switches AnimatedSwitcher duration to Duration.zero
    const nonePlaylist = PlaylistSpec(
      id: 'pl-sync',
      name: 'Synced None',
      syncEnabled: true,
      epochAnchorMs: 1700000000000,
      items: [
        PlaylistItemSpec(
          id: 'item-1',
          mediaId: 'med-1',
          type: 'image',
          durationMs: 1000,
          order: 0,
          transition: 'none',
        ),
        PlaylistItemSpec(
          id: 'item-2',
          mediaId: 'med-2',
          type: 'image',
          durationMs: 1000,
          order: 1,
          transition: 'none',
        ),
      ],
    );
    await tester.pumpWidget(
      MaterialApp(
        home: ZonePlayer(
          zone: zone,
          playlist: nonePlaylist,
          assetsById: const {},
          signedEnvelope: null,
          pinnedServerPubKey: null,
          gate: null,
          clock: clock,
          enableMediaKit: false,
        ),
      ),
    );
    await tester.pump();
    final noneSwitcher = tester.widget<AnimatedSwitcher>(find.byType(AnimatedSwitcher));
    expect(noneSwitcher.duration, Duration.zero);
  });

  test('PlaybackPriorityEngine sorts active items by order for deterministic sync', () {
    const playlist = PlaylistSpec(
      id: 'pl-ord',
      name: 'Ordered Sync',
      syncEnabled: true,
      epochAnchorMs: 1700000000000,
      items: [
        PlaylistItemSpec(id: 'second', type: 'image', durationMs: 1000, order: 1),
        PlaylistItemSpec(id: 'first', type: 'image', durationMs: 1000, order: 0),
      ],
    );
    final decision = PlaybackPriorityEngine.resolveZonePlayback(
      nowUtc: DateTime.fromMillisecondsSinceEpoch(1700000000100, isUtc: true),
      zoneId: 'main',
      overrides: const [],
      basePlaylist: playlist,
    );
    expect(decision.playlistItem?.id, equals('first'));
  });

  test('DeviceWsClient invokes onConnected immediately after WebSocket connect', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final serverSub = server.listen((req) async {
      if (WebSocketTransformer.isUpgradeRequest(req)) {
        final ws = await WebSocketTransformer.upgrade(req);
        unawaited(ws.drain<void>());
      } else {
        req.response.statusCode = 404;
        await req.response.close();
      }
    });

    final identity = (await SignageCrypto.generateIdentity()).copyWith(
      deviceId: 'dev-ws-test',
      serverUrl: 'http://127.0.0.1:${server.port}',
      pairingState: PairingState.approved,
    );

    final connectedCompleter = Completer<void>();
    final client = DeviceWsClient(
      identity: identity,
      onMessage: (_, __) {},
      onConnected: () {
        if (!connectedCompleter.isCompleted) {
          connectedCompleter.complete();
        }
      },
    );

    await client.connect();
    await connectedCompleter.future.timeout(const Duration(seconds: 3));
    expect(client.isConnected, isTrue);

    await client.dispose();
    await serverSub.cancel();
    await server.close(force: true);
  });
}
