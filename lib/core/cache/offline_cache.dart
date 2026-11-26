import 'dart:io';

import 'package:path/path.dart' as p;

import '../crypto/signage_crypto.dart';
import '../models/manifest.dart';

class TamperEvent {
  final String assetId;
  final String expectedSha256;
  final String actualSha256;
  final String quarantinedPath;
  final DateTime detectedAtUtc;

  const TamperEvent({
    required this.assetId,
    required this.expectedSha256,
    required this.actualSha256,
    required this.quarantinedPath,
    required this.detectedAtUtc,
  });
}

class TamperDetectedException implements Exception {
  final TamperEvent event;
  const TamperDetectedException(this.event);

  @override
  String toString() =>
      'TamperDetectedException(asset=${event.assetId}, expected=${event.expectedSha256}, actual=${event.actualSha256})';
}

typedef TamperReporter = Future<void> Function(TamperEvent event);

/// Offline-First Content-Addressable Storage with Pre-Playback Integrity Gate.
class OfflineCache {
  final Directory rootDir;
  late final Directory _blobsDir;
  late final Directory _tmpDir;
  late final Directory _quarantineDir;

  OfflineCache(this.rootDir) {
    _blobsDir = Directory(p.join(rootDir.path, 'blobs'));
    _tmpDir = Directory(p.join(rootDir.path, 'tmp'));
    _quarantineDir = Directory(p.join(rootDir.path, 'quarantine'));
  }

  Future<void> init() async {
    await _blobsDir.create(recursive: true);
    await _tmpDir.create(recursive: true);
    await _quarantineDir.create(recursive: true);
  }

  File blobFileFor(String sha256Hex) {
    final norm = sha256Hex.trim().toLowerCase();
    return File(p.join(_blobsDir.path, norm.substring(0, 2), norm));
  }

  Future<bool> hasVerifiedBlob(String sha256Hex) async {
    final f = blobFileFor(sha256Hex);
    if (!await f.exists()) return false;
    final actual = await SignageCrypto.sha256File(f);
    return actual == sha256Hex.trim().toLowerCase();
  }

  Future<File> storeVerifiedBytes(String expectedSha256, List<int> bytes) async {
    await init();
    final norm = expectedSha256.trim().toLowerCase();
    final actual = SignageCrypto.sha256Hex(bytes);
    if (actual != norm) {
      final qFile = File(
        p.join(_quarantineDir.path, '${DateTime.now().toUtc().millisecondsSinceEpoch}_${norm.substring(0, 12)}_dl'),
      );
      await qFile.writeAsBytes(bytes, flush: true);
      throw TamperDetectedException(
        TamperEvent(
          assetId: '',
          expectedSha256: norm,
          actualSha256: actual,
          quarantinedPath: qFile.path,
          detectedAtUtc: DateTime.now().toUtc(),
        ),
      );
    }

    final dst = blobFileFor(norm);
    await dst.parent.create(recursive: true);
    final tmp = File(p.join(_tmpDir.path, '${DateTime.now().microsecondsSinceEpoch}_$norm'));
    await tmp.writeAsBytes(bytes, flush: true);
    if (await dst.exists()) {
      await tmp.delete();
      return dst;
    }
    return tmp.rename(dst.path);
  }

  Future<String> quarantineBlob(String sha256Hex, {String reason = 'tamper'}) async {
    await init();
    final norm = sha256Hex.trim().toLowerCase();
    final src = blobFileFor(norm);
    final dstPath = p.join(
      _quarantineDir.path,
      '${DateTime.now().toUtc().microsecondsSinceEpoch}_${norm.substring(0, 12)}_$reason',
    );
    if (await src.exists()) {
      await src.rename(dstPath);
    }
    return dstPath;
  }
}

/// Pre-Playback Gate: verifies Ed25519 manifest signature AND file SHA-256 immediately before rendering.
class PrePlaybackGate {
  final OfflineCache cache;
  final TamperReporter? onTamperDetected;

  const PrePlaybackGate({required this.cache, this.onTamperDetected});

  Future<File> verifyAndPrepare({
    required SignedManifestEnvelope envelope,
    required List<int> pinnedServerPubKey,
    required AssetSpec asset,
  }) async {
    // 1. Verify signed manifest against pinned server Ed25519 key
    await SignageCrypto.verifySignedManifest(envelope, pinnedServerPubKey);

    // 2. Verify local cached file SHA-256
    final expected = asset.sha256Hash.trim().toLowerCase();
    final file = cache.blobFileFor(expected);
    if (!await file.exists()) {
      throw FileSystemException('Asset not cached locally', file.path);
    }
    final actual = await SignageCrypto.sha256File(file);
    if (actual != expected) {
      final qPath = await cache.quarantineBlob(expected, reason: 'pre_playback_tamper');
      final event = TamperEvent(
        assetId: asset.id,
        expectedSha256: expected,
        actualSha256: actual,
        quarantinedPath: qPath,
        detectedAtUtc: DateTime.now().toUtc(),
      );
      if (onTamperDetected != null) {
        await onTamperDetected!(event);
      }
      throw TamperDetectedException(event);
    }

    return file;
  }
}
