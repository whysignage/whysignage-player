import 'dart:io';

import 'package:cryptography/cryptography.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:whysignage_player/core/cache/offline_cache.dart';
import 'package:whysignage_player/core/crypto/signage_crypto.dart';
import 'package:whysignage_player/core/models/manifest.dart';
import 'package:whysignage_player/core/sync/playback_priority.dart';

void main() {
  test('PlaybackPriorityEngine.matchesRecurrenceRule matches Go parity for weekends, CSV days, and RRULE', () {
    // DateTime.monday=1, DateTime.wednesday=3, DateTime.saturday=6, DateTime.sunday=7
    expect(PlaybackPriorityEngine.matchesRecurrenceRule('weekends', DateTime.saturday), isTrue);
    expect(PlaybackPriorityEngine.matchesRecurrenceRule('weekends', DateTime.sunday), isTrue);
    expect(PlaybackPriorityEngine.matchesRecurrenceRule('weekends', DateTime.monday), isFalse);

    expect(PlaybackPriorityEngine.matchesRecurrenceRule('mon,wed,fri', DateTime.monday), isTrue);
    expect(PlaybackPriorityEngine.matchesRecurrenceRule('mon,wed,fri', DateTime.wednesday), isTrue);
    expect(PlaybackPriorityEngine.matchesRecurrenceRule('mon,wed,fri', DateTime.saturday), isFalse);

    expect(PlaybackPriorityEngine.matchesRecurrenceRule('RRULE:FREQ=WEEKLY;BYDAY=SA,SU', DateTime.sunday), isTrue);
    expect(PlaybackPriorityEngine.matchesRecurrenceRule('RRULE:FREQ=WEEKLY;BYDAY=SA,SU', DateTime.tuesday), isFalse);

    final satUtc = DateTime.utc(2026, 12, 5, 12, 2); // Saturday
    final monUtc = DateTime.utc(2026, 11, 30, 12, 2); // Monday
    const ov = ZoneOverrideSpec(
      id: 'ov-wknd',
      name: 'Weekend Promo',
      zoneId: 'z-1',
      type: 'image',
      dailyStartHhmm: '12:00',
      dailyEndHhmm: '12:05',
      recurrenceRule: 'weekends',
      priority: 3,
      enabled: true,
    );
    const base = PlaylistSpec(
      id: 'pl-1',
      name: 'Base',
      syncEnabled: false,
      epochAnchorMs: 1767225600000,
      items: [PlaylistItemSpec(id: 'it-1', type: 'image', durationMs: 5000, order: 0)],
    );

    expect(
      PlaybackPriorityEngine.resolveZonePlayback(
        nowUtc: satUtc,
        zoneId: 'z-1',
        overrides: const [ov],
        basePlaylist: base,
      ).source,
      equals('timed_slot'),
    );
    expect(
      PlaybackPriorityEngine.resolveZonePlayback(
        nowUtc: monUtc,
        zoneId: 'z-1',
        overrides: const [ov],
        basePlaylist: base,
      ).source,
      equals('playlist'),
    );
  });

  test('PrePlaybackGate uses sampled fast-path for large watched blobs and rejects spoofed mtime/size tamper', () async {
    final tmpDir = await Directory.systemTemp.createTemp('ws_v219_fastpath_');
    final cache = OfflineCache(tmpDir);
    await cache.init();
    addTearDown(() async {
      await cache.stopTamperWatch();
      if (await tmpDir.exists()) {
        await tmpDir.delete(recursive: true);
      }
    });

    await cache.startTamperWatch(
      onBlobTampered: (sha, actual, qPath) async {},
    );

    // 256 KiB payload > test threshold (4 KiB) so head/middle/tail sampling runs (> 192 KiB)
    final payload = List<int>.generate(256 * 1024, (i) => (i * 31) & 0xFF);
    final expectedSha = SignageCrypto.sha256Hex(payload);
    final blobFile = await cache.storeVerifiedBytes(expectedSha, payload);

    final kp = await Ed25519().newKeyPair();
    final pub = await kp.extractPublicKey();
    final asset = AssetSpec(
      id: 'vid-large',
      filename: 'promo_4k.mp4',
      mimeType: 'video/mp4',
      sizeBytes: payload.length,
      durationMs: 15000,
      sha256Hash: expectedSha,
      downloadPath: '/api/v1/device/blobs/$expectedSha',
    );
    final manifest = Manifest(
      version: 1,
      manifestId: 'man-v219',
      workspaceId: 'ws-1',
      deviceId: 'dev-1',
      issuedAtUtc: '2026-11-29T08:00:00Z',
      template: const TemplateSpec(id: 't1', name: 'T1', width: 1920, height: 1080, zones: []),
      playlists: const [],
      assets: [asset],
    );
    final env = await SignageCrypto.signManifestForTest(manifest, kp);

    final reported = <TamperEvent>[];
    final gate = PrePlaybackGate(
      cache: cache,
      largeFileFastPathBytes: 4096,
      onTamperDetected: (ev) async => reported.add(ev),
    );

    // 1st playback: performs full SHA-256 verification and records fast-path fingerprint
    await gate.verifyAndPrepare(envelope: env, pinnedServerPubKey: pub.bytes, asset: asset);
    expect(cache.fullHashVerificationCount, equals(1));
    expect(cache.fastPathVerificationHits, equals(0));

    // 2nd playback: FSEvents active + fingerprint matches -> fast-path without full re-hash
    await gate.verifyAndPrepare(envelope: env, pinnedServerPubKey: pub.bytes, asset: asset);
    expect(cache.fullHashVerificationCount, equals(1));
    expect(cache.fastPathVerificationHits, equals(1));

    // 3rd check: tamper middle bytes keeping SAME length and restoring original mtime
    final origMod = await blobFile.lastModified();
    final mutated = List<int>.from(payload);
    mutated[128 * 1024] ^= 0xFF;
    await blobFile.writeAsBytes(mutated, flush: true);
    await blobFile.setLastModified(origMod);

    await expectLater(
      () => gate.verifyAndPrepare(envelope: env, pinnedServerPubKey: pub.bytes, asset: asset),
      throwsA(isA<TamperDetectedException>()),
    );
    expect(reported, isNotEmpty);
  });
}
