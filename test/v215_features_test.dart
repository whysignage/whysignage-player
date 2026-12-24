import 'dart:convert';
import 'dart:io';

import 'package:cryptography/cryptography.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:whysignage_player/core/cache/offline_cache.dart';
import 'package:whysignage_player/core/crypto/signage_crypto.dart';
import 'package:whysignage_player/core/models/manifest.dart';
import 'package:whysignage_player/features/player/zone_player.dart';

void main() {
  group('v2.15 K+1 verified local pre-buffering & cache count telemetry', () {
    test('resolvePrebufferMediaTarget verifies CAS blob, rejects tampered/uncached, and resolves stream URLs', () async {
      final tmpDir = await Directory.systemTemp.createTemp('ws-prebuf-v215-');
      final cache = OfflineCache(tmpDir);
      try {
        final ed25519 = Ed25519();
        final serverKp = await ed25519.newKeyPair();
        final serverPub = await serverKp.extractPublicKey();

        final goodBytes = utf8.encode('verified-video-k-plus-1-payload');
        final goodSha = SignageCrypto.sha256Hex(goodBytes);
        final cachedFile = await cache.storeVerifiedBytes(goodSha, goodBytes);

        final missingSha = SignageCrypto.sha256Hex(utf8.encode('missing-from-disk'));

        final goodAsset = AssetSpec(
          id: 'med-good',
          filename: 'promo.mp4',
          mimeType: 'video/mp4',
          sizeBytes: goodBytes.length,
          durationMs: 10000,
          sha256Hash: goodSha,
          downloadPath: '/api/v1/device/blobs/$goodSha',
        );
        final uncachedAsset = AssetSpec(
          id: 'med-missing',
          filename: 'missing.mp4',
          mimeType: 'video/mp4',
          sizeBytes: 128,
          durationMs: 10000,
          sha256Hash: missingSha,
          downloadPath: '/api/v1/device/blobs/$missingSha',
        );

        final manifest = Manifest(
          version: 1,
          manifestId: 'man-1',
          workspaceId: 'ws-1',
          deviceId: 'dev-1',
          issuedAtUtc: '2026-11-28T22:00:00Z',
          template: const TemplateSpec(
            id: 'tpl-1',
            name: 'Main',
            width: 1920,
            height: 1080,
            zones: [],
          ),
          playlists: const [],
          assets: [goodAsset, uncachedAsset],
        );
        final env = await SignageCrypto.signManifestForTest(manifest, serverKp);
        final gate = PrePlaybackGate(cache: cache);
        final assetsById = {'med-good': goodAsset, 'med-missing': uncachedAsset};

        // 1. Cached verified asset resolves to local CAS file path
        final target1 = await resolvePrebufferMediaTarget(
          nextItem: const PlaylistItemSpec(
            id: 'it-1',
            mediaId: 'med-good',
            type: 'video',
            durationMs: 10000,
            order: 0,
            url: '/api/v1/device/blobs/ignored-relative',
          ),
          assetsById: assetsById,
          gate: gate,
          signedEnvelope: env,
          pinnedServerPubKey: serverPub.bytes,
        );
        expect(target1, cachedFile.path);

        // 2. Missing CAS asset returns null and NEVER exposes relative /api/v1/... URL
        final targetMissing = await resolvePrebufferMediaTarget(
          nextItem: const PlaylistItemSpec(
            id: 'it-2',
            mediaId: 'med-missing',
            type: 'video',
            durationMs: 10000,
            order: 1,
          ),
          assetsById: assetsById,
          gate: gate,
          signedEnvelope: env,
          pinnedServerPubKey: serverPub.bytes,
        );
        expect(targetMissing, isNull);

        // 3. Tampered CAS blob is quarantined and rejected (returns null)
        await cachedFile.writeAsBytes(utf8.encode('tampered-video-bytes'), flush: true);
        final targetTampered = await resolvePrebufferMediaTarget(
          nextItem: const PlaylistItemSpec(
            id: 'it-1',
            mediaId: 'med-good',
            type: 'video',
            durationMs: 10000,
            order: 0,
          ),
          assetsById: assetsById,
          gate: gate,
          signedEnvelope: env,
          pinnedServerPubKey: serverPub.bytes,
        );
        expect(targetTampered, isNull);

        // 4. Live stream URL without mediaId resolves cleanly; relative paths without mediaId are rejected
        final streamTarget = await resolvePrebufferMediaTarget(
          nextItem: const PlaylistItemSpec(
            id: 'it-stream',
            type: 'stream',
            durationMs: 10000,
            order: 2,
            url: 'rtsp://cam.local/live',
          ),
          assetsById: assetsById,
        );
        expect(streamTarget, 'rtsp://cam.local/live');

        final badRelTarget = await resolvePrebufferMediaTarget(
          nextItem: const PlaylistItemSpec(
            id: 'it-rel',
            type: 'video',
            durationMs: 10000,
            order: 3,
            url: '/api/v1/device/blobs/something',
          ),
          assetsById: assetsById,
        );
        expect(badRelTarget, isNull);
      } finally {
        if (await tmpDir.exists()) {
          await tmpDir.delete(recursive: true);
        }
      }
    });

    test('OfflineCache.countVerifiedBlobs counts unique stored blobs accurately', () async {
      final tmpDir = await Directory.systemTemp.createTemp('ws-count-v215-');
      final cache = OfflineCache(tmpDir);
      try {
        final b1 = utf8.encode('blob-one');
        final b2 = utf8.encode('blob-two');
        final h1 = SignageCrypto.sha256Hex(b1);
        final h2 = SignageCrypto.sha256Hex(b2);
        final hMissing = SignageCrypto.sha256Hex(utf8.encode('blob-missing'));

        await cache.storeVerifiedBytes(h1, b1);
        await cache.storeVerifiedBytes(h2, b2);

        final count = await cache.countVerifiedBlobs([h1, h1.toUpperCase(), h2, hMissing, '']);
        expect(count, 2);
        final shared = OfflineCache.telemetryHashes([h1, h1, ' ${h1.toUpperCase()} ', h2]);
        expect(shared.length, 2);
        expect(await cache.countVerifiedBlobs(shared), shared.length);
        final missing = OfflineCache.telemetryHashes([...shared, hMissing]);
        expect(await cache.countVerifiedBlobs(missing), lessThan(missing.length));
        expect(OfflineCache.telemetryHashes([]), isEmpty);
      } finally {
        if (await tmpDir.exists()) {
          await tmpDir.delete(recursive: true);
        }
      }
    });
  });
}
