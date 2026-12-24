import 'dart:convert';
import 'dart:io';

import 'package:cryptography/cryptography.dart';
import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:whysignage_player/core/analytics/pop_recorder.dart';
import 'package:whysignage_player/core/cache/offline_cache.dart';
import 'package:whysignage_player/core/crypto/signage_crypto.dart';
import 'package:whysignage_player/core/models/manifest.dart';
import 'package:whysignage_player/core/sync/ntp_clock.dart';
import 'package:whysignage_player/features/player/interactive_controller.dart';
import 'package:whysignage_player/features/player/zone_player.dart';

import 'support/temporary_files.dart';

void main() {
  test('ZonePlayer.isSvgMedia identifies CAS extensionless blobs via mimeType or filename', () {
    expect(
      ZonePlayer.isSvgMedia(
        mimeType: 'image/svg+xml',
        filename: 'icon',
        filePath: '/tmp/blobs/0123abcd',
      ),
      isTrue,
    );
    expect(
      ZonePlayer.isSvgMedia(
        mimeType: 'application/octet-stream',
        filename: 'brand_logo.svg',
        filePath: '/tmp/blobs/0123abcd',
      ),
      isTrue,
    );
    expect(
      ZonePlayer.isSvgMedia(
        mimeType: 'image/png',
        filename: 'banner.png',
        filePath: '/tmp/blobs/0123abcd',
      ),
      isFalse,
    );
  });

  testWidgets('ZonePlayer renders CAS extensionless SVG via SvgPicture and records 2D normalized touch coordinates',
      (WidgetTester tester) async {
    final prep = await tester.runAsync(() async {
      final tmp = await Directory.systemTemp.createTemp('ws_v218_zone_');
      final cache = OfflineCache(tmp);
      await cache.init();
      final svgBytes = utf8.encode(
        '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 100 100"><rect width="100" height="100" fill="#2563eb"/></svg>',
      );
      final svgSha = SignageCrypto.sha256Hex(svgBytes);
      await cache.storeVerifiedBytes(svgSha, svgBytes);

      final ed = Ed25519();
      final kp = await ed.newKeyPair();
      final pub = await kp.extractPublicKey();

      final asset = AssetSpec(
        id: 'med-svg-1',
        filename: 'floor_map.svg',
        mimeType: 'image/svg+xml',
        sizeBytes: svgBytes.length,
        durationMs: 10000,
        sha256Hash: svgSha,
        downloadPath: '/api/v1/device/blobs/$svgSha',
      );
      const zone = ZoneSpec(
        id: 'z-svg',
        name: 'SVG Zone',
        x: 0.25,
        y: 0.50,
        w: 0.50,
        h: 0.50,
        zIndex: 1,
        audioEnabled: false,
        volume: 100,
        interactive: true,
        playlistId: 'pl-svg',
      );
      final playlist = PlaylistSpec(
        id: 'pl-svg',
        name: 'SVG Loop',
        syncEnabled: false,
        epochAnchorMs: 1767225600000,
        items: const [
          PlaylistItemSpec(
            id: 'it-svg',
            mediaId: 'med-svg-1',
            type: 'image',
            durationMs: 10000,
            order: 0,
          ),
        ],
      );
      final manifest = Manifest(
        version: 1,
        manifestId: 'man-v218',
        workspaceId: 'ws-1',
        deviceId: 'dev-1',
        issuedAtUtc: '2026-11-28T22:50:00Z',
        template: TemplateSpec(
          id: 'tpl-1',
          name: 'T1',
          width: 1920,
          height: 1080,
          zones: [zone],
        ),
        playlists: [playlist],
        assets: [asset],
      );
      final env = await SignageCrypto.signManifestForTest(manifest, kp);
      return (
        tmp: tmp,
        cache: cache,
        pub: pub,
        asset: asset,
        zone: zone,
        playlist: playlist,
        env: env,
      );
    });

    final p = prep!;
    final recorder = PopRecorder(p.tmp);
    final ctrl = InteractiveController(
      defaultLocale: 'it',
      recorder: recorder,
      deviceId: 'dev-1',
    );
    try {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Center(
              child: SizedBox(
                width: 200,
                height: 100,
                child: ZonePlayer(
                  zone: p.zone,
                  playlist: p.playlist,
                  assetsById: {p.asset.id: p.asset},
                  signedEnvelope: p.env,
                  pinnedServerPubKey: p.pub.bytes,
                  gate: PrePlaybackGate(cache: p.cache),
                  clock: NtpClock(),
                  enableMediaKit: false,
                  interactiveController: ctrl,
                  popRecorder: recorder,
                  deviceId: 'dev-1',
                ),
              ),
            ),
          ),
        ),
      );

      for (var i = 0; i < 40; i++) {
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
        await tester.pump();
        if (find.byType(SvgPicture).evaluate().isNotEmpty) {
          break;
        }
      }

      expect(find.byType(SvgPicture), findsOneWidget);

      await tester.tapAt(tester.getCenter(find.byType(ZonePlayer)));
      await tester.pump();
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
      await tester.pump();

      expect(recorder.pendingInteractions, isNotEmpty);
      final recorded = recorder.pendingInteractions.last;
      expect(recorded.zoneId, 'z-svg');
      expect(recorded.xNorm, closeTo(0.50, 0.05));
      expect(recorded.yNorm, closeTo(0.75, 0.05));
      expect(recorded.toJson()['x_norm'], recorded.xNorm);

      await tester.pumpWidget(const SizedBox.shrink());
    } finally {
      ctrl.dispose();
      await drainWidgetFileWrites(tester);
      await tester.runAsync(() async {
        await Future<void>.delayed(const Duration(milliseconds: 50));
        if (await p.tmp.exists()) {
          await p.tmp.delete(recursive: true);
        }
      });
    }
  });
}
