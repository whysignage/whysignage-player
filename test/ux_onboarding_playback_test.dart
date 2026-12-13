import 'memory_identity_vault.dart';
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:whysignage_player/core/cache/offline_cache.dart';
import 'package:whysignage_player/core/crypto/signage_crypto.dart';
import 'package:whysignage_player/core/kiosk/kiosk_window_controller.dart';
import 'package:whysignage_player/core/location/device_geolocation.dart';
import 'package:whysignage_player/core/models/device_identity.dart';
import 'package:whysignage_player/core/models/manifest.dart';
import 'package:whysignage_player/core/network/device_ws_client.dart';
import 'package:whysignage_player/core/network/lan_discovery.dart';
import 'package:whysignage_player/core/network/pairing_service.dart';
import 'package:whysignage_player/core/sync/ntp_clock.dart';
import 'package:whysignage_player/core/sync/playback_priority.dart';
import 'package:whysignage_player/features/onboarding/onboarding_screen.dart';
import 'package:whysignage_player/features/player/chroma_key_filter.dart';
import 'package:whysignage_player/features/player/multizone_stage.dart';
import 'package:whysignage_player/features/player/zone_player.dart';
import 'package:whysignage_player/features/player/zone_transitions.dart';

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
    final defaultSvc = PairingService(vault: MemoryIdentityVault());
    final secondSvc = PairingService(profileName: 'display-2', vault: MemoryIdentityVault());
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

    final switcher = tester.widget<ZoneTransitionSwitcher>(find.byType(ZoneTransitionSwitcher));
    expect(switcher.duration, const Duration(milliseconds: 450));

    // Updating transition to 'none' switches ZoneTransitionSwitcher duration to Duration.zero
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
    final noneSwitcher = tester.widget<ZoneTransitionSwitcher>(find.byType(ZoneTransitionSwitcher));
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

  test('resolveTransitionBetween handles playlist default, per-item override, and directional transitions', () {
    const pl = PlaylistSpec(
      id: 'pl-tr',
      name: 'Transitions Test',
      syncEnabled: true,
      epochAnchorMs: 0,
      defaultTransition: 'wipe',
      defaultTransitionDirection: 'down',
      items: [
        PlaylistItemSpec(
          id: 'i0',
          type: 'video',
          durationMs: 5000,
          order: 0,
          transition: '',
          transitionOverride: false,
        ),
        PlaylistItemSpec(
          id: 'i1',
          type: 'image',
          durationMs: 5000,
          order: 1,
          transition: 'flip',
          transitionDirection: 'right',
          transitionOverride: true,
        ),
      ],
    );

    final defRes = resolveTransitionBetween(
      playlist: pl,
      previousItem: pl.items[0],
      nextItem: pl.items[1],
    );
    expect(defRes.type, equals(ZoneTransitionType.wipe));
    expect(defRes.direction, equals(TransitionDirection.down));

    final ovRes = resolveTransitionBetween(
      playlist: pl,
      previousItem: pl.items[1],
      nextItem: pl.items[0],
    );
    expect(ovRes.type, equals(ZoneTransitionType.flip));
    expect(ovRes.direction, equals(TransitionDirection.right));
  });

  test('Manifest JSON round-trips chroma_key, fit, opacity, default_transition, and per-slot audio_enabled', () {
    final jsonMap = {
      'version': 1,
      'manifest_id': 'm1',
      'workspace_id': 'ws1',
      'device_id': 'd1',
      'issued_at_utc': '2026-11-26T22:00:00Z',
      'template': {
        'id': 'tpl1',
        'name': 'Layered',
        'width': 1920,
        'height': 1080,
        'zones': [
          {
            'id': 'z-top',
            'name': 'Overlay',
            'x': 0.7,
            'y': 0.05,
            'w': 0.25,
            'h': 0.25,
            'z_index': 2,
            'audio_enabled': true,
            'volume': 80,
            'interactive': false,
            'playlist_id': 'pl1',
            'background': 'transparent',
            'fit': 'contain',
            'opacity': 0.75,
          }
        ],
      },
      'playlists': [
        {
          'id': 'pl1',
          'name': 'Mix',
          'sync_enabled': true,
          'epoch_anchor_ms': 1767225600000,
          'default_transition': 'zoom',
          'default_transition_direction': 'up',
          'items': [
            {
              'id': 'it1',
              'media_id': 'med1',
              'type': 'video',
              'duration_ms': 30833,
              'order': 0,
              'transition': 'cover',
              'transition_direction': 'left',
              'transition_override': true,
              'audio_enabled': false,
            }
          ],
        }
      ],
      'assets': [
        {
          'id': 'med1',
          'filename': 'gs.mp4',
          'mime_type': 'video/mp4',
          'size_bytes': 1234,
          'duration_ms': 30833,
          'sha256_hash': 'abc',
          'download_path': '/api/v1/device/blobs/abc',
          'tags': ['promo', 'greenscreen'],
          'has_audio': true,
          'chroma_key': {
            'enabled': true,
            'color': '#00FF00',
            'tolerance': 0.28,
            'softness': 0.09,
          },
        }
      ],
    };

    final parsed = Manifest.fromJson(jsonMap);
    expect(parsed.template.zones.single.fit, equals('contain'));
    expect(parsed.template.zones.single.opacity, equals(0.75));
    expect(parsed.playlists.single.defaultTransition, equals('zoom'));
    expect(parsed.playlists.single.defaultTransitionDirection, equals('up'));
    expect(parsed.playlists.single.items.single.transitionOverride, isTrue);
    expect(parsed.playlists.single.items.single.audioEnabled, isFalse);
    expect(parsed.assets.single.tags, equals(['promo', 'greenscreen']));
    expect(parsed.assets.single.hasAudio, isTrue);
    expect(parsed.assets.single.chromaKey?.enabled, isTrue);
    expect(parsed.assets.single.chromaKey?.color, equals('#00FF00'));
  });

  test('computeChromaKeyAlpha strips green background while preserving non-green foreground', () {
    final bgAlpha = computeChromaKeyAlpha(
      r: 12,
      g: 235,
      b: 18,
      keyR: 0,
      keyG: 255,
      keyB: 0,
      tolerance: 0.28,
      softness: 0.08,
    );
    final fgAlpha = computeChromaKeyAlpha(
      r: 220,
      g: 40,
      b: 40,
      keyR: 0,
      keyG: 255,
      keyB: 0,
      tolerance: 0.28,
      softness: 0.08,
    );
    expect(bgAlpha, lessThan(0.05));
    expect(fgAlpha, greaterThan(0.95));
  });

  testWidgets(
      'ZonePlayer distinguishes pure FadeTransition from SlideTransition and supports cross-content Wipe/Zoom',
      (tester) async {
    final clock = _FakeNtpClock()..fakeNowMs = 1700000000900;
    const zone = ZoneSpec(
      id: 'main',
      name: 'Main',
      x: 0,
      y: 0,
      w: 1,
      h: 1,
      zIndex: 1,
      audioEnabled: false,
      volume: 0,
      interactive: false,
      playlistId: 'pl-cross',
    );

    // 1. Pure fade: Video -> Image uses FadeTransition ONLY (no SlideTransition)
    const fadePlaylist = PlaylistSpec(
      id: 'pl-cross',
      name: 'Cross Fade',
      syncEnabled: true,
      epochAnchorMs: 1700000000000,
      defaultTransition: 'fade',
      items: [
        PlaylistItemSpec(
          id: 'vid-1',
          mediaId: 'm-vid',
          type: 'video',
          durationMs: 1000,
          order: 0,
        ),
        PlaylistItemSpec(
          id: 'img-2',
          mediaId: 'm-img',
          type: 'image',
          durationMs: 1000,
          order: 1,
        ),
      ],
    );

    await tester.pumpWidget(
      MaterialApp(
        home: ZonePlayer(
          zone: zone,
          playlist: fadePlaylist,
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
    expect(find.byKey(const ValueKey('pl:pl-cross:vid-1:m-vid:1000')), findsOneWidget);

    clock.fakeNowMs = 1700000001020;
    await tester.pump(const Duration(milliseconds: 120));
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.byKey(const ValueKey('pl:pl-cross:img-2:m-img:1000')), findsOneWidget);
    final switcherFinder = find.byType(ZoneTransitionSwitcher);
    expect(
      find.descendant(of: switcherFinder, matching: find.byType(FadeTransition)),
      findsWidgets,
    );
    expect(
      find.descendant(of: switcherFinder, matching: find.byType(SlideTransition)),
      findsNothing,
    );

    // 2. Zoom override on image -> web
    const zoomPlaylist = PlaylistSpec(
      id: 'pl-cross',
      name: 'Cross Zoom',
      syncEnabled: true,
      epochAnchorMs: 1700000000000,
      defaultTransition: 'wipe',
      items: [
        PlaylistItemSpec(
          id: 'img-a',
          mediaId: 'm-a',
          type: 'image',
          durationMs: 1000,
          order: 0,
          transition: 'zoom',
          transitionOverride: true,
        ),
        PlaylistItemSpec(
          id: 'vid-b',
          mediaId: 'm-b',
          type: 'video',
          durationMs: 1000,
          order: 1,
        ),
      ],
    );
    clock.fakeNowMs = 1700000000900;
    await tester.pumpWidget(
      MaterialApp(
        home: ZonePlayer(
          zone: zone,
          playlist: zoomPlaylist,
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

    clock.fakeNowMs = 1700000001020;
    await tester.pump(const Duration(milliseconds: 120));
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.byType(ScaleTransition), findsWidgets);

    // Clean unmount to dispose timers cleanly
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(milliseconds: 700));
  });

  test('WipeClipper computes progressive clip rects across all 4 directions', () {
    const size = Size(1000, 500);

    expect(
      const WipeClipper(progress: 0.5, direction: TransitionDirection.left).getClip(size),
      equals(const Rect.fromLTWH(500, 0, 500, 500)),
    );
    expect(
      const WipeClipper(progress: 0.5, direction: TransitionDirection.right).getClip(size),
      equals(const Rect.fromLTWH(0, 0, 500, 500)),
    );
    expect(
      const WipeClipper(progress: 0.4, direction: TransitionDirection.up).getClip(size),
      equals(const Rect.fromLTWH(0, 300, 1000, 200)),
    );
    expect(
      const WipeClipper(progress: 0.4, direction: TransitionDirection.down).getClip(size),
      equals(const Rect.fromLTWH(0, 0, 1000, 200)),
    );
  });

  testWidgets('ZonePlayer uses 800ms WipeClipper inside ZoneTransitionSwitcher for wipe transitions',
      (tester) async {
    final clock = _FakeNtpClock()..fakeNowMs = 1700000000900;
    const zone = ZoneSpec(
      id: 'main',
      name: 'Main',
      x: 0,
      y: 0,
      w: 1,
      h: 1,
      zIndex: 1,
      audioEnabled: false,
      volume: 0,
      interactive: false,
      playlistId: 'pl-wipe',
    );
    const wipePlaylist = PlaylistSpec(
      id: 'pl-wipe',
      name: 'Wipe Playlist',
      syncEnabled: true,
      epochAnchorMs: 1700000000000,
      defaultTransition: 'wipe',
      defaultTransitionDirection: 'right',
      items: [
        PlaylistItemSpec(id: 'w1', mediaId: 'm1', type: 'image', durationMs: 1000, order: 0),
        PlaylistItemSpec(id: 'w2', mediaId: 'm2', type: 'image', durationMs: 1000, order: 1),
      ],
    );

    await tester.pumpWidget(
      MaterialApp(
        home: ZonePlayer(
          zone: zone,
          playlist: wipePlaylist,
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

    clock.fakeNowMs = 1700000001020;
    await tester.pump(const Duration(milliseconds: 120));
    await tester.pump(const Duration(milliseconds: 200));

    final switcher = tester.widget<ZoneTransitionSwitcher>(find.byType(ZoneTransitionSwitcher));
    expect(switcher.duration, equals(const Duration(milliseconds: 800)));

    final clipRects = tester
        .widgetList<ClipRect>(
          find.descendant(of: find.byType(ZoneTransitionSwitcher), matching: find.byType(ClipRect)),
        )
        .where((cr) => cr.clipper is WipeClipper)
        .toList();
    expect(clipRects, isNotEmpty);

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(milliseconds: 900));
  });

  test('computeEffectiveZoneAudioVolume mutes all non-video items cleanly during cross-transitions', () {
    expect(
      computeEffectiveZoneAudioVolume(
        itemType: 'image',
        itemAudioOverride: null,
        zoneAudioEnabled: true,
        zoneVolume: 80,
        masterVolume: 100,
      ),
      equals(0.0),
    );
    expect(
      computeEffectiveZoneAudioVolume(
        itemType: 'video',
        itemAudioOverride: false,
        zoneAudioEnabled: true,
        zoneVolume: 80,
        masterVolume: 100,
      ),
      equals(0.0),
    );
    expect(
      computeEffectiveZoneAudioVolume(
        itemType: 'video',
        itemAudioOverride: true,
        zoneAudioEnabled: false,
        zoneVolume: 80,
        masterVolume: 50,
      ),
      equals(40.0),
    );
  });

  test('OfflineCache handles checksum deduplication, atomic tamper replacement, smart LRU eviction, and tombstone purge', () async {
    final tmpDir = await Directory.systemTemp.createTemp('ws-smart-cache-');
    try {
      final cache = OfflineCache(tmpDir, maxCacheBytes: 100);
      await cache.init();

      final bytesA = List<int>.filled(40, 65);
      final bytesB = List<int>.filled(40, 66);
      final shaA = SignageCrypto.sha256Hex(bytesA);
      final shaB = SignageCrypto.sha256Hex(bytesB);

      await cache.storeVerifiedBytes(shaA, bytesA);
      await cache.touchBlob(shaA, sizeBytes: 40, nowMs: 1000);
      await cache.storeVerifiedBytes(shaB, bytesB);
      await cache.touchBlob(shaB, sizeBytes: 40, nowMs: 2000);

      expect(await cache.hasVerifiedBlob(shaA), isTrue);
      await cache.touchBlob(shaA, sizeBytes: 40, nowMs: 1000); // make A older than B again

      // Tamper local file A -> hasVerifiedBlob becomes false, storeVerifiedBytes atomically replaces corrupted bytes
      await cache.blobFileFor(shaA).writeAsBytes(utf8.encode('corrupted-local'));
      expect(await cache.hasVerifiedBlob(shaA), isFalse);
      await cache.storeVerifiedBytes(shaA, bytesA);
      await cache.touchBlob(shaA, sizeBytes: 40, nowMs: 1000);
      expect(await cache.hasVerifiedBlob(shaA), isTrue);
      await cache.touchBlob(shaA, sizeBytes: 40, nowMs: 1000); // keep A oldest unpinned

      // Under budget: keeping both unpinned A and B warm without eviction when incoming fits (20 + 80 <= 100)
      final keepReport = await cache.enforceSpaceBudget(pinnedHashes: const {}, incomingBytes: 20);
      expect(keepReport.evictedHashes, isEmpty);
      expect(await cache.blobFileFor(shaA).exists(), isTrue);

      // Over budget: incoming 40 bytes exceeds 100-byte budget (40 + 40 + 40 = 120) -> evicts oldest unpinned (A), never pinned (none here, B stays!)
      final evictReport = await cache.enforceSpaceBudget(pinnedHashes: {shaB}, incomingBytes: 40);
      expect(evictReport.evictedHashes, equals([shaA]));
      expect(await cache.blobFileFor(shaA).exists(), isFalse);
      expect(await cache.blobFileFor(shaB).exists(), isTrue);

      // Server deletion tombstone purges active blob & quarantine remnants for B
      await cache.quarantineBlob(shaB, reason: 'test');
      await cache.storeVerifiedBytes(shaB, bytesB);
      await cache.purgeHashes([shaB]);
      expect(await cache.blobFileFor(shaB).exists(), isFalse);
    } finally {
      await tmpDir.delete(recursive: true);
    }
  });

  test('isLocalServerUrl detects localhost and loopback addresses accurately', () {
    expect(isLocalServerUrl('http://localhost:8090'), isTrue);
    expect(isLocalServerUrl('http://127.0.0.1:8090'), isTrue);
    expect(isLocalServerUrl('https://[::1]:8090'), isTrue);
    expect(isLocalServerUrl('http://127.0.0.2:8090'), isTrue);
    expect(isLocalServerUrl('http://dev.localhost:8090'), isTrue);

    expect(isLocalServerUrl('https://cms.whysignage.example'), isFalse);
    expect(isLocalServerUrl('http://192.168.1.50:8090'), isFalse);
    expect(isLocalServerUrl('http://10.0.0.12:8090'), isFalse);
    expect(isLocalServerUrl(null), isFalse);
    expect(isLocalServerUrl(''), isFalse);
  });

  test('KioskEscapeDetector triggers on 10 consecutive ESC presses within 10s and resets on other keys or timeout', () {
    var clock = DateTime.utc(2026, 11, 27, 10, 0, 0);
    final detector = KioskEscapeDetector(now: () => clock);

    // 9 ESC presses do not trigger
    for (var i = 1; i <= 9; i++) {
      final res = detector.recordKeyPress(isEscapeKey: true);
      expect(res.triggered, isFalse);
      expect(res.consecutiveCount, equals(i));
      clock = clock.add(const Duration(milliseconds: 500));
    }

    // Any non-ESC key breaks the consecutive streak
    final breakRes = detector.recordKeyPress(isEscapeKey: false);
    expect(breakRes.triggered, isFalse);
    expect(breakRes.consecutiveCount, equals(0));
    expect(detector.currentStreak, equals(0));

    // Start fresh: 5 ESC presses at t=0..2s, then wait >10s -> old presses expire
    clock = DateTime.utc(2026, 11, 27, 10, 1, 0);
    for (var i = 0; i < 5; i++) {
      expect(detector.recordKeyPress(isEscapeKey: true).triggered, isFalse);
      clock = clock.add(const Duration(milliseconds: 500));
    }
    clock = clock.add(const Duration(seconds: 12));
    final afterTimeout = detector.recordKeyPress(isEscapeKey: true);
    expect(afterTimeout.consecutiveCount, equals(1));
    expect(afterTimeout.triggered, isFalse);

    // Next 9 ESC presses within window reach 10 and trigger escape
    for (var i = 2; i <= 9; i++) {
      clock = clock.add(const Duration(milliseconds: 400));
      final step = detector.recordKeyPress(isEscapeKey: true);
      expect(step.consecutiveCount, equals(i));
      expect(step.triggered, isFalse);
    }
    clock = clock.add(const Duration(milliseconds: 400));
    final triggered = detector.recordKeyPress(isEscapeKey: true);
    expect(triggered.triggered, isTrue);
    expect(triggered.consecutiveCount, equals(10));
    expect(detector.currentStreak, equals(0));
  });

  test('DeviceConfigSpec JSON round-trip and WindowControlBridge channel invocation', () async {
    TestWidgetsFlutterBinding.ensureInitialized();

    const spec = DeviceConfigSpec(
      rotationDegrees: 90,
      masterVolume: 80,
      bandwidthKbps: 2048,
      screenshotIntervalSec: 120,
      fullscreen: true,
      alwaysOnTop: true,
      kioskMode: true,
    );
    final decoded = DeviceConfigSpec.fromJson(spec.toJson());
    expect(decoded.fullscreen, isTrue);
    expect(decoded.alwaysOnTop, isTrue);
    expect(decoded.kioskMode, isTrue);
    expect(decoded.rotationDegrees, equals(90));

    final calls = <MethodCall>[];
    const channel = MethodChannel('whysignage/window_control_test');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
      calls.add(call);
      return true;
    });

    const bridge = WindowControlBridge(channel);
    final applied = await bridge.applyWindowMode(
      const WindowModeState(kioskMode: true),
      allowLocalEscape: true,
    );
    expect(applied, isTrue);
    await bridge.exitKioskMode();

    expect(calls, hasLength(2));
    expect(calls[0].method, equals('setWindowMode'));
    expect(calls[0].arguments, equals({
      'fullscreen': true,
      'always_on_top': true,
      'kiosk_mode': true,
      'allow_local_escape': true,
    }));
    expect(calls[1].arguments, equals({
      'fullscreen': false,
      'always_on_top': false,
      'kiosk_mode': false,
      'allow_local_escape': true,
    }));

    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
  });

  test('DeviceLocationFix enforces 150m precision threshold and DeviceGeolocationBridge handles OS channels', () async {
    TestWidgetsFlutterBinding.ensureInitialized();

    const preciseFix = DeviceLocationFix(
      status: GeolocationStatus.ok,
      lat: 45.4642,
      lng: 9.19,
      accuracyMeters: 25.0,
      source: 'macos_corelocation',
    );
    expect(preciseFix.isPrecise(), isTrue);
    expect(preciseFix.toReportPayload(force: false)['force'], isFalse);

    const impreciseFix = DeviceLocationFix(
      status: GeolocationStatus.ok,
      lat: 45.4642,
      lng: 9.19,
      accuracyMeters: 250.0,
      source: 'macos_corelocation',
    );
    expect(impreciseFix.isPrecise(), isFalse);

    const zeroAccuracy = DeviceLocationFix(
      status: GeolocationStatus.ok,
      lat: 45.4642,
      lng: 9.19,
      accuracyMeters: 0.0,
    );
    expect(zeroAccuracy.isPrecise(), isFalse);

    const nullIsland = DeviceLocationFix(
      status: GeolocationStatus.ok,
      lat: 0.0,
      lng: 0.0,
      accuracyMeters: 10.0,
    );
    expect(nullIsland.isPrecise(), isFalse);

    const deniedFix = DeviceLocationFix(
      status: GeolocationStatus.denied,
      lat: 45.4642,
      lng: 9.19,
      accuracyMeters: 10.0,
    );
    expect(deniedFix.isPrecise(), isFalse);

    final manifest = Manifest.fromJson({
      'version': 1,
      'manifest_id': 'm-loc',
      'workspace_id': 'ws-1',
      'device_id': 'dev-1',
      'issued_at_utc': '2026-11-27T12:00:00Z',
      'template': {'id': 'tpl-1', 'name': 'Main', 'width': 1920, 'height': 1080, 'zones': []},
      'playlists': [],
      'assets': [],
      'has_location': true,
    });
    expect(manifest.hasLocation, isTrue);
    expect(manifest.toJson()['has_location'], isTrue);

    // Bridge with mock channel
    const geoChannel = MethodChannel('whysignage/geolocation_test');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(geoChannel, (call) async {
      expect(call.method, equals('getCurrentLocation'));
      return <Object?, Object?>{
        'status': 'ok',
        'lat': 45.4642,
        'lng': 9.19,
        'accuracy_meters': 19.5,
        'source': 'macos_corelocation',
      };
    });

    const bridge = DeviceGeolocationBridge(geoChannel);
    final fix = await bridge.getCurrentLocation();
    expect(fix.isPrecise(), isTrue);
    expect(fix.lat, equals(45.4642));
    expect(fix.accuracyMeters, equals(19.5));

    // MissingPluginException falls back cleanly to unavailable
    const missingBridge = DeviceGeolocationBridge(MethodChannel('whysignage/missing_geo'));
    final fallbackFix = await missingBridge.getCurrentLocation();
    expect(fallbackFix.status, equals(GeolocationStatus.unavailable));
    expect(fallbackFix.isPrecise(), isFalse);

    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(geoChannel, null);
  });

  test('KioskEnableDetector (K x10), StageFrameGeometry (contain/cover/fill + transparent bands), and display resolution bridge', () async {
    TestWidgetsFlutterBinding.ensureInitialized();

    // 1. K x10 burst detector enables Kiosk and resets on non-K key
    var clock = DateTime.utc(2026, 11, 27, 12, 0, 0);
    final kDetector = KioskEnableDetector(now: () => clock);
    for (var i = 1; i <= 4; i++) {
      expect(kDetector.recordKeyPress(isKKey: true).consecutiveCount, equals(i));
      clock = clock.add(const Duration(milliseconds: 300));
    }
    expect(kDetector.recordKeyPress(isKKey: false).consecutiveCount, equals(0));
    for (var i = 1; i <= 9; i++) {
      clock = clock.add(const Duration(milliseconds: 300));
      expect(kDetector.recordKeyPress(isKKey: true).triggered, isFalse);
    }
    clock = clock.add(const Duration(milliseconds: 300));
    expect(kDetector.recordKeyPress(isKKey: true).triggered, isTrue);

    // 2. StageFrameGeometry & letterbox bands
    // 16:9 template (1920x1080) on 16:10 screen (1920x1200) -> horizontal top/bottom bands (60px each)
    final letterbox = computeStageFrameGeometry(
      viewportW: 1920,
      viewportH: 1200,
      templateW: 1920,
      templateH: 1080,
      displayFit: 'contain',
    );
    expect(letterbox.width, closeTo(1920, 0.01));
    expect(letterbox.height, closeTo(1080, 0.01));
    expect(letterbox.left, closeTo(0, 0.01));
    expect(letterbox.top, closeTo(60, 0.01));

    // 9:16 template (1080x1920) on 16:9 screen (1920x1080) -> vertical left/right bands
    final pillarbox = computeStageFrameGeometry(
      viewportW: 1920,
      viewportH: 1080,
      templateW: 1080,
      templateH: 1920,
      displayFit: 'contain',
    );
    expect(pillarbox.height, closeTo(1080, 0.01));
    expect(pillarbox.width, closeTo(607.5, 0.01));
    expect(pillarbox.left, closeTo((1920 - 607.5) / 2, 0.01));

    // Cover fills full height/width and overflows horizontally/vertically for crop
    final cover = computeStageFrameGeometry(
      viewportW: 1920,
      viewportH: 1200,
      templateW: 1920,
      templateH: 1080,
      displayFit: 'cover',
    );
    expect(cover.height, closeTo(1200, 0.01));
    expect(cover.width, greaterThan(1920));
    expect(cover.left, lessThan(0));

    // Fill stretches edge-to-edge
    final fill = computeStageFrameGeometry(
      viewportW: 1920,
      viewportH: 1200,
      templateW: 1920,
      templateH: 1080,
      displayFit: 'fill',
    );
    expect(fill.width, equals(1920));
    expect(fill.height, equals(1200));
    expect(fill.left, equals(0));
    expect(fill.top, equals(0));

    expect(parseLetterboxColor('transparent'), equals(Colors.transparent));
    expect(parseLetterboxColor('#112233'), equals(const Color(0xFF112233)));

    // 3. Resolution enforcement & DeviceConfigSpec JSON round-trip
    const cfg = DeviceConfigSpec(
      resolution: '1280x720',
      forceTemplateResolution: true,
      displayFit: 'cover',
      letterboxColor: 'transparent',
    );
    const tpl = TemplateSpec(id: 't1', name: '4K', width: 3840, height: 2160, zones: []);
    final enforced = resolveTargetWindowResolution(config: cfg, template: tpl);
    expect(enforced, equals((width: 3840, height: 2160)));

    final decodedCfg = DeviceConfigSpec.fromJson(cfg.toJson());
    expect(decodedCfg.forceTemplateResolution, isTrue);
    expect(decodedCfg.displayFit, equals('cover'));
    expect(decodedCfg.letterboxColor, equals('transparent'));

    // 4. Screen resolution detection via native channel
    const winChannel = MethodChannel('whysignage/window_control_res_test');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(winChannel, (call) async {
      if (call.method == 'getDisplayInfo') {
        return <Object?, Object?>{
          'width': 3456,
          'height': 2234,
          'resolution': '3456x2234',
        };
      }
      return true;
    });
    const winBridge = WindowControlBridge(winChannel);
    expect(await winBridge.detectScreenResolution(), equals('3456x2234'));

    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(winChannel, null);
  });

  test('verifyKioskUnlockPassword, DeviceConfigSpec password hash round-trip, and setCursorVisible bridge', () async {
    TestWidgetsFlutterBinding.ensureInitialized();

    // Verify salted sha256$<saltHex>$<digestHex> compatible with Go HashKioskPassword
    const salt = '0123456789abcdef0123456789abcdef';
    final digest = SignageCrypto.sha256Hex(utf8.encode('$salt:kioskSecret99'));
    final storedHash = 'sha256\$$salt\$$digest';

    expect(verifyKioskUnlockPassword('kioskSecret99', storedHash), isTrue);
    expect(verifyKioskUnlockPassword('wrongSecret', storedHash), isFalse);
    expect(verifyKioskUnlockPassword('', storedHash), isFalse);
    expect(verifyKioskUnlockPassword('kioskSecret99', 'invalid'), isFalse);

    const cfg = DeviceConfigSpec(
      kioskMode: true,
      kioskUnlockPasswordHash: 'sha256\$0123456789abcdef0123456789abcdef\$'
          'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa',
    );
    final decoded = DeviceConfigSpec.fromJson(cfg.toJson());
    expect(decoded.kioskUnlockPasswordHash, equals(cfg.kioskUnlockPasswordHash));

    final calls = <MethodCall>[];
    const channel = MethodChannel('whysignage/window_control_cursor_test');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
      calls.add(call);
      return true;
    });
    const bridge = WindowControlBridge(channel);
    expect(await bridge.setCursorVisible(true), isTrue);
    expect(await bridge.setCursorVisible(false), isTrue);
    expect(calls[0].method, equals('setCursorVisible'));
    expect(calls[0].arguments, equals({'visible': true}));
    expect(calls[1].arguments, equals({'visible': false}));

    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
  });

  testWidgets('ZonePlayer does NOT interrupt in-flight flip transition with next item fade_black on tick',
      (tester) async {
    final clock = _FakeNtpClock()..fakeNowMs = 1700000000900;
    const zone = ZoneSpec(
      id: 'main',
      name: 'Main',
      x: 0,
      y: 0,
      w: 1,
      h: 1,
      zIndex: 1,
      audioEnabled: false,
      volume: 0,
      interactive: false,
      playlistId: 'pl-flip-no-abort',
    );
    // Reproduce exact user sequence: item 0 has flip -> switches into item 1 which has fade_black
    const playlist = PlaylistSpec(
      id: 'pl-flip-no-abort',
      name: 'Flip to FadeBlack',
      syncEnabled: true,
      epochAnchorMs: 1700000000000,
      defaultTransition: 'fade',
      defaultTransitionDirection: 'left',
      items: [
        PlaylistItemSpec(
          id: 'item-flip',
          mediaId: 'm-flip',
          type: 'image',
          durationMs: 1000,
          order: 0,
          transition: 'flip',
          transitionDirection: 'left',
          transitionOverride: true,
        ),
        PlaylistItemSpec(
          id: 'item-fb',
          mediaId: 'm-fb',
          type: 'image',
          durationMs: 1000,
          order: 1,
          transition: 'fade_black',
          transitionDirection: 'left',
          transitionOverride: true,
        ),
      ],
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
    expect(find.byKey(const ValueKey('pl:pl-flip-no-abort:item-flip:m-flip:1000')), findsOneWidget);

    // Cross boundary at t=1020ms -> boundaryTimer (100ms) starts 700ms FLIP transition
    clock.fakeNowMs = 1700000001020;
    await tester.pump(const Duration(milliseconds: 120));
    await tester.pump(const Duration(milliseconds: 100));

    var switcher = tester.widget<ZoneTransitionSwitcher>(find.byType(ZoneTransitionSwitcher));
    expect(switcher.duration, equals(zoneTransitionDuration(ZoneTransitionType.flip)));

    // Simulate tickTimer firing 400ms later (total 620ms, so 500ms tick has fired while STILL mid-flip):
    // duration MUST remain flip (700ms), NOT overwritten to fadeBlack (800ms)!
    clock.fakeNowMs = 1700000001420;
    await tester.pump(const Duration(milliseconds: 400));
    switcher = tester.widget<ZoneTransitionSwitcher>(find.byType(ZoneTransitionSwitcher));
    expect(switcher.duration, equals(zoneTransitionDuration(ZoneTransitionType.flip)));
    expect(
      find.byKey(const ValueKey('pl:pl-flip-no-abort:item-fb:m-fb:1000')),
      findsOneWidget,
    );

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(milliseconds: 900));
  });

  testWidgets('All transitions including cube, iris, blur, fadeBlack, and flip build cleanly across progress states',
      (tester) async {
    expect(parseZoneTransitionType('cube'), equals(ZoneTransitionType.cube));
    expect(parseZoneTransitionType('iris'), equals(ZoneTransitionType.iris));
    expect(parseZoneTransitionType('blur'), equals(ZoneTransitionType.blur));

    final clipper = const IrisClipper(progress: 0.5);
    final path = clipper.getClip(const Size(200, 100));
    expect(path.getBounds().width, greaterThan(100));
    expect(path.getBounds().height, greaterThan(100));

    for (final trType in ZoneTransitionType.values) {
      for (final t in const [0.0, 0.25, 0.5, 0.75, 1.0]) {
        final anim = AlwaysStoppedAnimation<double>(t);
        await tester.pumpWidget(
          MaterialApp(
            home: SizedBox(
              width: 320,
              height: 180,
              child: Stack(
                fit: StackFit.expand,
                children: [
                  buildZoneTransitionWidget(
                    type: trType,
                    direction: TransitionDirection.left,
                    isIncoming: false,
                    child: const ColoredBox(color: Colors.red),
                    animation: anim,
                  ),
                  buildZoneTransitionWidget(
                    type: trType,
                    direction: TransitionDirection.left,
                    isIncoming: true,
                    child: const ColoredBox(color: Colors.blue),
                    animation: anim,
                  ),
                ],
              ),
            ),
          ),
        );
      }
    }
  });

  testWidgets('ZonePlayer applies exact transition in playlist order and keeps outgoing lockstep with incoming',
      (tester) async {
    final clock = _FakeNtpClock()..fakeNowMs = 1700000000900;
    const zone = ZoneSpec(
      id: 'main',
      name: 'Main',
      x: 0,
      y: 0,
      w: 1,
      h: 1,
      zIndex: 1,
      audioEnabled: false,
      volume: 0,
      interactive: false,
      playlistId: 'pl-ordered-seq',
    );
    // Sequence: #1 (zoom 450ms) -> #2 (cube up 750ms) -> #3 (blur 700ms) -> #1
    const playlist = PlaylistSpec(
      id: 'pl-ordered-seq',
      name: 'Ordered Transitions',
      syncEnabled: true,
      epochAnchorMs: 1700000000000,
      defaultTransition: 'fade',
      defaultTransitionDirection: 'left',
      items: [
        PlaylistItemSpec(
          id: 's1',
          mediaId: 'm1',
          type: 'image',
          durationMs: 1000,
          order: 0,
          transition: 'zoom',
          transitionDirection: 'left',
          transitionOverride: true,
        ),
        PlaylistItemSpec(
          id: 's2',
          mediaId: 'm2',
          type: 'image',
          durationMs: 1000,
          order: 1,
          transition: 'cube',
          transitionDirection: 'up',
          transitionOverride: true,
        ),
        PlaylistItemSpec(
          id: 's3',
          mediaId: 'm3',
          type: 'image',
          durationMs: 1000,
          order: 2,
          transition: 'blur',
          transitionDirection: 'left',
          transitionOverride: true,
        ),
      ],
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

    // Initial mount of #1 has no phantom outgoing->incoming transition (none / 0ms)
    var sw = tester.widget<ZoneTransitionSwitcher>(find.byType(ZoneTransitionSwitcher));
    expect(sw.transitionType, equals(ZoneTransitionType.none));
    expect(find.byKey(const ValueKey('pl:pl-ordered-seq:s1:m1:1000')), findsOneWidget);

    // #1 -> #2 MUST apply #1's zoom (450ms)
    clock.fakeNowMs = 1700000001020;
    await tester.pump(const Duration(milliseconds: 120));
    await tester.pump(const Duration(milliseconds: 100));
    sw = tester.widget<ZoneTransitionSwitcher>(find.byType(ZoneTransitionSwitcher));
    expect(sw.transitionType, equals(ZoneTransitionType.zoom));
    expect(find.byKey(const ValueKey('pl:pl-ordered-seq:s2:m2:1000')), findsOneWidget);

    // Finish zoom before crossing into #3
    clock.fakeNowMs = 1700000001900;
    await tester.pump(const Duration(milliseconds: 800));

    // #2 -> #3 MUST apply #2's cube up (750ms) AND keep #2 outgoing alive lockstep past 450ms (e.g. at 600ms)
    clock.fakeNowMs = 1700000002020;
    await tester.pump(const Duration(milliseconds: 120));
    sw = tester.widget<ZoneTransitionSwitcher>(find.byType(ZoneTransitionSwitcher));
    expect(sw.transitionType, equals(ZoneTransitionType.cube));
    expect(sw.transitionDirection, equals(TransitionDirection.up));
    await tester.pump(const Duration(milliseconds: 600));
    expect(find.byKey(const ValueKey('pl:pl-ordered-seq:s2:m2:1000')), findsOneWidget);
    expect(find.byKey(const ValueKey('pl:pl-ordered-seq:s3:m3:1000')), findsOneWidget);

    // Finish cube before crossing back into #1
    clock.fakeNowMs = 1700000002900;
    await tester.pump(const Duration(milliseconds: 350));

    // #3 -> #1 MUST apply #3's blur (700ms)
    clock.fakeNowMs = 1700000003020;
    await tester.pump(const Duration(milliseconds: 120));
    await tester.pump(const Duration(milliseconds: 100));
    sw = tester.widget<ZoneTransitionSwitcher>(find.byType(ZoneTransitionSwitcher));
    expect(sw.transitionType, equals(ZoneTransitionType.blur));
    expect(find.byKey(const ValueKey('pl:pl-ordered-seq:s1:m1:1000')), findsOneWidget);

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(milliseconds: 900));
  });

  test('LanServerDiscovery & PairingService auto-discover server on LAN by Server ID when serverUrl is empty',
      () async {
    SharedPreferences.setMockInitialValues({});
    const targetServerId = 'srv-lan-7788';
    final prevHttpOverrides = HttpOverrides.current;
    HttpOverrides.global = null;

    // Ephemeral HTTP server supporting /api/v1/public/discovery and /api/v1/pair/request
    final httpServer = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final httpSub = httpServer.listen((req) async {
      if (req.uri.path == '/api/v1/public/discovery') {
        final qId = (req.uri.queryParameters['server_id'] ?? '').trim().toLowerCase();
        if (qId == targetServerId) {
          req.response.statusCode = 200;
          req.response.headers.contentType = ContentType.json;
          req.response.write(jsonEncode({
            'matched': true,
            'server_id': targetServerId,
            'service': 'whysignage-server',
          }));
        } else {
          req.response.statusCode = 404;
        }
        await req.response.close();
        return;
      }
      if (req.uri.path == '/api/v1/pair/request' && req.method == 'POST') {
        await utf8.decoder.bind(req).join();
        req.response.statusCode = 200;
        req.response.headers.contentType = ContentType.json;
        req.response.write(jsonEncode({'device_id': 'dev-lan-01'}));
        await req.response.close();
        return;
      }
      req.response.statusCode = 404;
      await req.response.close();
    });

    // Ephemeral UDP responder answering only matching server_id probes
    final udpResponder = await RawDatagramSocket.bind(InternetAddress.loopbackIPv4, 0);
    final udpSub = udpResponder.listen((ev) {
      if (ev != RawSocketEvent.read) return;
      final dgram = udpResponder.receive();
      if (dgram == null) return;
      final probe = jsonDecode(utf8.decode(dgram.data)) as Map<String, dynamic>;
      if (probe['type'] == 'discover' &&
          probe['protocol'] == LanServerDiscovery.protocolVersion &&
          (probe['server_id'] as String?)?.toLowerCase() == targetServerId) {
        final offer = utf8.encode(jsonEncode({
          'type': 'offer',
          'protocol': LanServerDiscovery.protocolVersion,
          'server_id': targetServerId,
          'nonce': probe['nonce'],
          'scheme': 'http',
          'port': httpServer.port,
          'hostname': 'lan-test-host',
          'ips': ['127.0.0.1'],
        }));
        udpResponder.send(offer, dgram.address, dgram.port);
      }
    });

    try {
      final discovery = LanServerDiscovery(
        discoveryPort: udpResponder.port,
        timeout: const Duration(milliseconds: 800),
        fallbackLocalPorts: const [],
      );

      // Mismatching server_id returns null
      expect(await discovery.discoverByServerId('srv-wrong-0000'), isNull);

      // Matching server_id discovers exact http://127.0.0.1:<port>
      final found = await discovery.discoverByServerId('SRV-LAN-7788');
      expect(found, isNotNull);
      expect(found!.serverUrl, equals('http://127.0.0.1:${httpServer.port}'));

      // PairingService with empty serverUrl & empty relayUrl auto-discovers and pairs
      final pairingSvc = PairingService(lanDiscovery: discovery, vault: MemoryIdentityVault());
      final res = await pairingSvc.requestPairing(
        identity: baseIdentity,
        serverId: targetServerId,
        serverUrl: '',
        relayUrl: '',
      );
      expect(res.identity.deviceId, equals('dev-lan-01'));
      expect(res.identity.serverUrl, equals('http://127.0.0.1:${httpServer.port}'));
      expect(res.identity.pairingState, equals(PairingState.pendingApproval));
    } finally {
      HttpOverrides.global = prevHttpOverrides;
      await udpSub.cancel();
      udpResponder.close();
      await httpSub.cancel();
      await httpServer.close(force: true);
    }
  });

  testWidgets('OnboardingScreen submits with only Server ID (empty direct/relay URLs) and renders statusMessage',
      (tester) async {
    String? submittedId;
    String? submittedUrl;
    String? submittedRelay;

    await tester.pumpWidget(
      MaterialApp(
        home: OnboardingScreen(
          identity: baseIdentity,
          statusMessage: 'Ricerca server sulla rete locale...',
          busy: true,
          onPairSubmit: ({
            required String serverId,
            required String serverUrl,
            required String relayUrl,
            required String enrollmentToken,
          }) async {
            submittedId = serverId;
            submittedUrl = serverUrl;
            submittedRelay = relayUrl;
          },
          onPollNow: () {},
          onOpenLinuxPoc: () {},
        ),
      ),
    );
    expect(find.text('Ricerca server sulla rete locale...'), findsOneWidget);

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
            submittedId = serverId;
            submittedUrl = serverUrl;
            submittedRelay = relayUrl;
          },
          onPollNow: () {},
          onOpenLinuxPoc: () {},
        ),
      ),
    );

    final idField = find.byWidgetPredicate(
      (w) => w is TextField && (w.decoration?.labelText?.contains('Server ID') ?? false),
    );
    await tester.enterText(idField, 'srv-lan-only');

    await tester.tap(find.textContaining('Configurazione avanzata'));
    await tester.pump();
    final relayField = find.byWidgetPredicate(
      (w) => w is TextField && (w.decoration?.labelText == 'URL Nodo Relay'),
    );
    await tester.enterText(relayField, '');

    final connectBtn = find.text('Connetti e Genera Codice');
    await tester.ensureVisible(connectBtn);
    await tester.tap(connectBtn);
    await tester.pump();

    expect(submittedId, equals('srv-lan-only'));
    expect(submittedUrl, isEmpty);
    expect(submittedRelay, isEmpty);
  });
}
