import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart' as crypto;
import 'package:path/path.dart' as p;

import '../crypto/pqc_envelope.dart';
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

class CacheEvictionReport {
  final List<String> evictedHashes;
  final int freedBytes;
  final int remainingBytes;

  const CacheEvictionReport({
    required this.evictedHashes,
    required this.freedBytes,
    required this.remainingBytes,
  });
}

class _CacheEntry {
  final int sizeBytes;
  int lastUsedAtMs;

  _CacheEntry({required this.sizeBytes, required this.lastUsedAtMs});

  factory _CacheEntry.fromJson(Map<String, dynamic> json) {
    return _CacheEntry(
      sizeBytes: (json['size_bytes'] as num?)?.toInt() ?? 0,
      lastUsedAtMs: (json['last_used_at_ms'] as num?)?.toInt() ?? 0,
    );
  }

  Map<String, dynamic> toJson() => {
        'size_bytes': sizeBytes,
        'last_used_at_ms': lastUsedAtMs,
      };
}

class _VerifiedBlobFingerprint {
  final int sizeBytes;
  final int modifiedMicros;
  final String sampledChunkSha256;

  const _VerifiedBlobFingerprint({
    required this.sizeBytes,
    required this.modifiedMicros,
    required this.sampledChunkSha256,
  });
}

/// Offline-First Content-Addressable Storage with Pre-Playback Integrity Gate,
/// LRU smart space management, atomic tamper replacement, and server tombstone purging.
class OfflineCache {
  static const int defaultMaxCacheBytes = 2 * 1024 * 1024 * 1024; // 2 GiB
  static final RegExp _sha256Pattern = RegExp(r'^[0-9a-f]{64}$');

  final Directory rootDir;
  final int maxCacheBytes;
  final bool enforceReadOnly;
  late final Directory _blobsDir;
  late final Directory _tmpDir;
  late final Directory _quarantineDir;
  late final File _indexFile;
  final Map<String, _CacheEntry> _entries = {};
  final Map<String, _VerifiedBlobFingerprint> _verifiedFingerprints = {};
  final Set<String> _writingHashes = <String>{};
  final Set<String> _checkingWatchHashes = <String>{};
  final Set<String> _verifyingHashes = <String>{};
  final Map<String, Future<void>> _watchInspectFutures = {};
  final Map<String, TamperEvent> _recentWatchTampers = {};
  final Map<String, StreamSubscription<FileSystemEvent>> _watchSubs = {};
  bool _tamperWatchActive = false;
  bool _useShardWatchers = false;
  Future<void> Function(
    String sha256Hex,
    String actualSha256,
    String quarantinedPath,
  )? _onBlobTampered;
  bool _indexLoaded = false;
  int _tmpSeq = 0;
  Future<void> _indexSaveChain = Future<void>.value();
  int fullHashVerificationCount = 0;
  int fastPathVerificationHits = 0;

  bool get isTamperWatchActive => _tamperWatchActive && _watchSubs.isNotEmpty;

  OfflineCache(
    this.rootDir, {
    this.maxCacheBytes = defaultMaxCacheBytes,
    bool? enforceReadOnly,
  }) : enforceReadOnly =
            enforceReadOnly ?? !Platform.environment.containsKey('FLUTTER_TEST') {
    _blobsDir = Directory(p.join(rootDir.path, 'blobs'));
    _tmpDir = Directory(p.join(rootDir.path, 'tmp'));
    _quarantineDir = Directory(p.join(rootDir.path, 'quarantine'));
    _indexFile = File(p.join(rootDir.path, 'cache_index.json'));
  }

  Future<void> init() async {
    await _blobsDir.create(recursive: true);
    await _tmpDir.create(recursive: true);
    await _quarantineDir.create(recursive: true);
    await _ensureIndexLoaded();
  }

  // Multiple manifest entries can refer to the same stored blob.
  // Keep malformed references in the denominator so they cannot imply sync.
  static Set<String> telemetryHashes(Iterable<String> hashes) =>
      hashes.map((hash) => hash.trim().toLowerCase()).toSet();

  String _normHash(String sha256Hex) => sha256Hex.trim().toLowerCase();

  File blobFileFor(String sha256Hex) {
    final norm = _normHash(sha256Hex);
    return File(p.join(_blobsDir.path, norm.substring(0, 2), norm));
  }

  Future<void> _ensureIndexLoaded() async {
    if (_indexLoaded) return;
    _indexLoaded = true;
    try {
      if (await _indexFile.exists()) {
        final raw = jsonDecode(await _indexFile.readAsString());
        if (raw is Map<String, dynamic>) {
          for (final entry in raw.entries) {
            if (entry.value is Map<String, dynamic>) {
              _entries[entry.key] =
                  _CacheEntry.fromJson(entry.value as Map<String, dynamic>);
            }
          }
        }
      }
    } catch (_) {
      // Rebuild cleanly from disk on corrupt index
      _entries.clear();
    }
  }

  Future<void> _saveIndex() {
    _indexSaveChain = _indexSaveChain.then((_) async {
      try {
        final encoded = jsonEncode({
          for (final e in _entries.entries) e.key: e.value.toJson(),
        });
        await _tmpDir.create(recursive: true);
        final tmpIdx = File(
          p.join(
            _tmpDir.path,
            'idx_${DateTime.now().microsecondsSinceEpoch}_${_tmpSeq++}.json',
          ),
        );
        await tmpIdx.writeAsString(encoded, flush: true);
        await _safeRenameFile(tmpIdx, _indexFile.path);
      } catch (_) {
        // Non-fatal index persistence failure
      }
    });
    return _indexSaveChain;
  }

  Future<void> touchBlob(String sha256Hex, {int? sizeBytes, int? nowMs}) async {
    await init();
    final norm = _normHash(sha256Hex);
    if (norm.length < 2) return;
    final f = blobFileFor(norm);
    final sz = sizeBytes ?? (await f.exists() ? await f.length() : 0);
    if (sz <= 0 && !await f.exists()) return;
    final ts = nowMs ?? DateTime.now().toUtc().millisecondsSinceEpoch;
    _entries[norm] = _CacheEntry(sizeBytes: sz, lastUsedAtMs: ts);
    await _saveIndex();
  }

  Future<bool> hasVerifiedBlob(String sha256Hex) async {
    final norm = _normHash(sha256Hex);
    if (norm.length < 2) return false;
    final f = blobFileFor(norm);
    if (!await f.exists()) return false;
    final actual = await SignageCrypto.sha256File(f);
    if (actual != norm) {
      return false;
    }
    await touchBlob(norm, sizeBytes: await f.length());
    return true;
  }

  /// Counts how many unique hashes from [sha256Hashes] are currently persisted in local CAS blobs.
  Future<int> countVerifiedBlobs(Iterable<String> sha256Hashes) async {
    await init();
    final unique = <String>{};
    for (final raw in sha256Hashes) {
      final norm = _normHash(raw);
      if (norm.length >= 2) {
        unique.add(norm);
      }
    }
    var count = 0;
    for (final norm in unique) {
      final f = blobFileFor(norm);
      if (await f.exists() && (_entries.containsKey(norm) || await f.length() > 0)) {
        count++;
      }
    }
    return count;
  }

  Future<void> _setPosixReadOnly(File file, bool readOnly) async {
    if (!enforceReadOnly || (!Platform.isMacOS && !Platform.isLinux)) return;
    try {
      await Process.run('chmod', [readOnly ? '0444' : '0644', file.path]);
    } catch (_) {
      // Best-effort on restricted filesystems
    }
  }

  Future<File> storeVerifiedBytes(String expectedSha256, List<int> bytes) async {
    await init();
    final norm = _normHash(expectedSha256);
    final actual = SignageCrypto.sha256Hex(bytes);
    if (actual != norm) {
      final qFile = File(
        p.join(
          _quarantineDir.path,
          '${DateTime.now().toUtc().millisecondsSinceEpoch}_${norm.substring(0, 12)}_dl',
        ),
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
    _ensureShardWatched(dst.parent);
    final tmp = File(
      p.join(_tmpDir.path, '${DateTime.now().microsecondsSinceEpoch}_${_tmpSeq++}_$norm'),
    );
    _verifiedFingerprints.remove(norm);
    _recentWatchTampers.remove(norm);
    _writingHashes.add(norm);
    try {
      await tmp.writeAsBytes(bytes, flush: true);

      if (await dst.exists()) {
        final existingHash = await SignageCrypto.sha256File(dst);
        if (existingHash == norm) {
          await tmp.delete();
          await _setPosixReadOnly(dst, true);
          await touchBlob(norm, sizeBytes: bytes.length);
          return dst;
        }
        await _setPosixReadOnly(dst, false);
        if (Platform.isWindows) {
          await dst.delete();
        }
      }

      final saved = await _safeRenameFile(tmp, dst.path);
      await _setPosixReadOnly(saved, true);
      await touchBlob(norm, sizeBytes: bytes.length);
      return saved;
    } finally {
      _writingHashes.remove(norm);
    }
  }

  /// Streams bytes to a temporary file while incrementally hashing SHA-256 and enforcing optional throttling.
  Future<File> storeVerifiedStream(
    String expectedSha256,
    Stream<List<int>> stream, {
    int maxBytesPerSec = 0,
  }) async {
    await init();
    final norm = _normHash(expectedSha256);
    final dst = blobFileFor(norm);
    await dst.parent.create(recursive: true);
    _ensureShardWatched(dst.parent);
    final tmp = File(
      p.join(_tmpDir.path, 'stream_${DateTime.now().microsecondsSinceEpoch}_${_tmpSeq++}_$norm'),
    );
    crypto.Digest? finalDigest;
    final digestSink = crypto.sha256.startChunkedConversion(
      _SingleDigestSink((d) => finalDigest = d),
    );
    final sink = tmp.openWrite();
    final sw = Stopwatch()..start();
    var totalBytes = 0;
    _verifiedFingerprints.remove(norm);
    _recentWatchTampers.remove(norm);
    _writingHashes.add(norm);
    try {
      await for (final chunk in stream) {
        if (chunk.isEmpty) continue;
        sink.add(chunk);
        digestSink.add(chunk);
        totalBytes += chunk.length;
        if (maxBytesPerSec > 0) {
          final expectedMs = (totalBytes * 1000) ~/ maxBytesPerSec;
          final diffMs = expectedMs - sw.elapsedMilliseconds;
          if (diffMs > 10) {
            await Future.delayed(Duration(milliseconds: diffMs));
          }
        }
      }
      await sink.flush();
      await sink.close();
      digestSink.close();

      final actual = finalDigest?.toString() ?? '';
      if (actual != norm) {
        final prefixLen = norm.length >= 12 ? 12 : norm.length;
        final qFile = File(
          p.join(
            _quarantineDir.path,
            '${DateTime.now().toUtc().millisecondsSinceEpoch}_${norm.substring(0, prefixLen)}_dl',
          ),
        );
        try {
          if (await tmp.exists()) {
            await _safeRenameFile(tmp, qFile.path);
          }
        } catch (_) {}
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

      if (await dst.exists()) {
        final existingHash = await SignageCrypto.sha256File(dst);
        if (existingHash == norm) {
          if (await tmp.exists()) await tmp.delete();
          await _setPosixReadOnly(dst, true);
          await touchBlob(norm, sizeBytes: totalBytes);
          return dst;
        }
        await _setPosixReadOnly(dst, false);
        if (Platform.isWindows) {
          await dst.delete();
        }
      }

      final saved = await _safeRenameFile(tmp, dst.path);
      await _setPosixReadOnly(saved, true);
      await touchBlob(norm, sizeBytes: totalBytes);
      return saved;
    } catch (e) {
      try {
        await sink.close();
      } catch (_) {}
      try {
        if (await tmp.exists()) await tmp.delete();
      } catch (_) {}
      rethrow;
    } finally {
      _writingHashes.remove(norm);
    }
  }

  Future<bool> deleteBlob(String sha256Hex) async {
    await init();
    final norm = _normHash(sha256Hex);
    if (norm.length < 2) return false;
    final target = blobFileFor(norm);
    var removed = false;
    if (await target.exists()) {
      await _setPosixReadOnly(target, false);
      await target.delete();
      removed = true;
      try {
        final parent = target.parent;
        if (await parent.list().isEmpty) {
          await parent.delete();
        }
      } catch (_) {}
    }
    _entries.remove(norm);
    _verifiedFingerprints.remove(norm);
    await _saveIndex();
    return removed;
  }

  /// Removes deleted-on-server assets (active blobs + matching quarantine artifacts) from player disk.
  Future<int> purgeHashes(Iterable<String> sha256Hashes) async {
    await init();
    final normalized = sha256Hashes
        .map(_normHash)
        .where((h) => h.length >= 12)
        .toSet();
    if (normalized.isEmpty) return 0;

    var removedCount = 0;
    for (final hash in normalized) {
      if (hash.length >= 2) {
        final f = blobFileFor(hash);
        if (await f.exists()) {
          await _setPosixReadOnly(f, false);
          await f.delete();
          removedCount++;
          try {
            final parent = f.parent;
            if (await parent.list().isEmpty) {
              await parent.delete();
            }
          } catch (_) {}
        }
      }
      _entries.remove(hash);
      _verifiedFingerprints.remove(hash);
    }

    // Clean any quarantined remnants sharing those hash prefixes
    if (await _quarantineDir.exists()) {
      await for (final entity in _quarantineDir.list()) {
        if (entity is File) {
          final base = p.basename(entity.path).toLowerCase();
          for (final h in normalized) {
            if (base.contains(h.substring(0, 12))) {
              try {
                await entity.delete();
              } catch (_) {}
              break;
            }
          }
        }
      }
    }

    await _saveIndex();
    return removedCount;
  }

  /// Intelligent LRU cache eviction:
  /// - Retains unused blobs warm in cache while `totalBytes + incomingBytes <= limit`.
  /// - Evicts oldest unused blobs first whenever space is needed for active/incoming playback.
  /// - Never evicts blobs currently pinned in [pinnedHashes].
  Future<CacheEvictionReport> enforceSpaceBudget({
    required Set<String> pinnedHashes,
    int incomingBytes = 0,
    int? maxBytesOverride,
  }) async {
    await init();
    final limit = maxBytesOverride ?? maxCacheBytes;
    final pinned = pinnedHashes.map(_normHash).toSet();

    // Synchronize index against actual files on disk
    final diskHashes = <String>{};
    var totalBytes = 0;
    if (await _blobsDir.exists()) {
      await for (final entity in _blobsDir.list(recursive: true)) {
        if (entity is File) {
          final hash = _normHash(p.basename(entity.path));
          diskHashes.add(hash);
          final stat = await entity.stat();
          totalBytes += stat.size;
          final existing = _entries[hash];
          if (existing == null) {
            _entries[hash] = _CacheEntry(
              sizeBytes: stat.size,
              lastUsedAtMs: stat.modified.toUtc().millisecondsSinceEpoch,
            );
          } else if (existing.sizeBytes != stat.size) {
            _entries[hash] = _CacheEntry(
              sizeBytes: stat.size,
              lastUsedAtMs: existing.lastUsedAtMs,
            );
          }
        }
      }
    }
    _entries.removeWhere((k, _) => !diskHashes.contains(k));

    // Prune stale temp files (>1h)
    if (await _tmpDir.exists()) {
      final cutoff = DateTime.now().toUtc().subtract(const Duration(hours: 1));
      await for (final entity in _tmpDir.list()) {
        if (entity is File) {
          try {
            final st = await entity.stat();
            if (st.modified.toUtc().isBefore(cutoff)) {
              await entity.delete();
            }
          } catch (_) {}
        }
      }
    }

    final evictedHashes = <String>[];
    var freedBytes = 0;

    if (totalBytes + incomingBytes > limit) {
      final candidates = _entries.entries
          .where((e) => !pinned.contains(e.key))
          .toList()
        ..sort((a, b) {
          final cmp = a.value.lastUsedAtMs.compareTo(b.value.lastUsedAtMs);
          return cmp != 0 ? cmp : a.key.compareTo(b.key);
        });

      for (final cand in candidates) {
        if (totalBytes + incomingBytes <= limit) break;
        final f = blobFileFor(cand.key);
        if (await f.exists()) {
          await _setPosixReadOnly(f, false);
          await f.delete();
          try {
            if (await f.parent.list().isEmpty) {
              await f.parent.delete();
            }
          } catch (_) {}
        }
        _entries.remove(cand.key);
        totalBytes = (totalBytes - cand.value.sizeBytes).clamp(0, totalBytes);
        freedBytes += cand.value.sizeBytes;
        evictedHashes.add(cand.key);
      }
    }

    await _saveIndex();
    return CacheEvictionReport(
      evictedHashes: evictedHashes,
      freedBytes: freedBytes,
      remainingBytes: totalBytes,
    );
  }

  Future<String> quarantineBlob(String sha256Hex, {String reason = 'tamper'}) async {
    await init();
    final norm = _normHash(sha256Hex);
    final src = blobFileFor(norm);
    final dstPath = p.join(
      _quarantineDir.path,
      '${DateTime.now().toUtc().microsecondsSinceEpoch}_${norm.substring(0, 12)}_$reason',
    );
    if (await src.exists()) {
      await _setPosixReadOnly(src, false);
      await _safeRenameFile(src, dstPath);
    }
    _entries.remove(norm);
    _verifiedFingerprints.remove(norm);
    await _saveIndex();
    return dstPath;
  }

  void _beginPlaybackVerify(String norm) => _verifyingHashes.add(norm);

  void _endPlaybackVerify(String norm) => _verifyingHashes.remove(norm);

  Future<void> _waitForInFlightWatchInspection(String norm) async {
    final future = _watchInspectFutures[norm];
    if (future != null) {
      await future;
    }
  }

  TamperEvent? _consumeRecentWatchTamper(String norm) => _recentWatchTampers.remove(norm);

  /// Watches the verified CAS blobs directory (FSEvents / inotify / ReadDirectoryChanges)
  /// to proactively detect and quarantine external filesystem tampering even between clip switches.
  void _handleWatchEvent(FileSystemEvent event) {
    final cb = _onBlobTampered;
    if (!_tamperWatchActive || cb == null) return;
    if (event is! FileSystemModifyEvent && event is! FileSystemCreateEvent) {
      return;
    }
    final norm = p.basename(event.path).toLowerCase();
    if (!_sha256Pattern.hasMatch(norm) ||
        _writingHashes.contains(norm) ||
        _checkingWatchHashes.contains(norm) ||
        _verifyingHashes.contains(norm)) {
      return;
    }
    _checkingWatchHashes.add(norm);
    _watchInspectFutures[norm] = _inspectWatchedBlob(norm, cb);
  }

  Future<void> _inspectWatchedBlob(
    String norm,
    Future<void> Function(
      String sha256Hex,
      String actualSha256,
      String quarantinedPath,
    ) cb,
  ) async {
    try {
      final file = blobFileFor(norm);
      if (!await file.exists()) return;
      final actual = await SignageCrypto.sha256File(file);
      if (actual != norm) {
        final qPath = await quarantineBlob(norm, reason: 'fs_watch_tamper');
        _recentWatchTampers[norm] = TamperEvent(
          assetId: '',
          expectedSha256: norm,
          actualSha256: actual,
          quarantinedPath: qPath,
          detectedAtUtc: DateTime.now().toUtc(),
        );
        await cb(norm, actual, qPath);
      }
    } catch (_) {
      // Non-fatal filesystem watch inspection failure
    } finally {
      _checkingWatchHashes.remove(norm);
      _watchInspectFutures.remove(norm);
    }
  }

  void _ensureShardWatched(Directory shardDir) {
    if (!_tamperWatchActive || !_useShardWatchers) return;
    final key = shardDir.path;
    if (_watchSubs.containsKey(key) || !shardDir.existsSync()) return;
    try {
      _watchSubs[key] = shardDir.watch(recursive: false).listen(
        _handleWatchEvent,
        onError: (_) {},
      );
    } catch (_) {
      // Non-fatal shard watcher error
    }
  }

  Future<void> _startNonRecursiveShardWatchers() async {
    _useShardWatchers = true;
    _watchSubs[_blobsDir.path] = _blobsDir.watch(recursive: false).listen(
      (event) {
        if (!_tamperWatchActive) return;
        if (event is FileSystemCreateEvent) {
          final createdDir = Directory(event.path);
          if (createdDir.existsSync()) {
            _ensureShardWatched(createdDir);
            return;
          }
        }
        _handleWatchEvent(event);
      },
      onError: (_) {},
    );
    await for (final entity in _blobsDir.list(followLinks: false)) {
      if (!_tamperWatchActive) break;
      if (entity is Directory) {
        _ensureShardWatched(entity);
      }
    }
  }

  Future<void> startTamperWatch({
    required Future<void> Function(
      String sha256Hex,
      String actualSha256,
      String quarantinedPath,
    ) onBlobTampered,
  }) async {
    await init();
    await stopTamperWatch();
    _onBlobTampered = onBlobTampered;
    _tamperWatchActive = true;
    try {
      if (!Platform.isLinux) {
        try {
          _watchSubs[_blobsDir.path] = _blobsDir.watch(recursive: true).listen(
            _handleWatchEvent,
            onError: (_) {},
          );
          return;
        } on UnsupportedError {
          // Fall through to Linux-compatible non-recursive per-shard watchers.
        }
      }
      await _startNonRecursiveShardWatchers();
    } catch (_) {
      _tamperWatchActive = false;
      _useShardWatchers = false;
      _onBlobTampered = null;
      // Directory watching not supported on this filesystem/sandbox
    }
  }

  Future<void> stopTamperWatch() async {
    _tamperWatchActive = false;
    _useShardWatchers = false;
    _onBlobTampered = null;
    final subs = _watchSubs.values.toList();
    _watchSubs.clear();
    for (final sub in subs) {
      await sub.cancel();
    }
    _verifiedFingerprints.clear();
  }

  Future<String> computeSampledChunkHash(
    File file,
    int sizeBytes, {
    int chunkSize = 65536,
  }) async {
    final raf = await file.open();
    try {
      final header = utf8.encode('$sizeBytes:');
      final buffer = <int>[...header];
      if (sizeBytes <= chunkSize * 3) {
        final full = await raf.read(sizeBytes);
        buffer.addAll(full);
      } else {
        await raf.setPosition(0);
        buffer.addAll(await raf.read(chunkSize));
        await raf.setPosition((sizeBytes - chunkSize) ~/ 2);
        buffer.addAll(await raf.read(chunkSize));
        await raf.setPosition(sizeBytes - chunkSize);
        buffer.addAll(await raf.read(chunkSize));
      }
      return SignageCrypto.sha256Hex(buffer);
    } finally {
      await raf.close();
    }
  }

  Future<bool> hasValidFastPathFingerprint(String sha256Hex, File file) async {
    final norm = _normHash(sha256Hex);
    final fp = _verifiedFingerprints[norm];
    if (fp == null) return false;
    final st = await file.stat();
    if (st.size != fp.sizeBytes ||
        st.modified.toUtc().microsecondsSinceEpoch != fp.modifiedMicros) {
      _verifiedFingerprints.remove(norm);
      return false;
    }
    final sampled = await computeSampledChunkHash(file, st.size);
    if (sampled != fp.sampledChunkSha256) {
      _verifiedFingerprints.remove(norm);
      return false;
    }
    return true;
  }

  Future<void> recordVerifiedFingerprint(String sha256Hex, File file) async {
    final norm = _normHash(sha256Hex);
    final st = await file.stat();
    final sampled = await computeSampledChunkHash(file, st.size);
    _verifiedFingerprints[norm] = _VerifiedBlobFingerprint(
      sizeBytes: st.size,
      modifiedMicros: st.modified.toUtc().microsecondsSinceEpoch,
      sampledChunkSha256: sampled,
    );
  }

  Future<File> _safeRenameFile(File src, String dstPath) async {
    try {
      return await src.rename(dstPath);
    } on FileSystemException {
      final dst = File(dstPath);
      if (await dst.exists()) {
        await _setPosixReadOnly(dst, false);
        try {
          await dst.delete();
        } catch (_) {}
      }
      try {
        return await src.rename(dstPath);
      } on FileSystemException {
        final copied = await src.copy(dstPath);
        try {
          await src.delete();
        } catch (_) {}
        return copied;
      }
    }
  }

  File get _brandingFile => File(p.join(rootDir.path, 'branding_cache.json'));
  File get _manifestCacheFile => File(p.join(rootDir.path, 'manifest_cache.json'));

  /// Persists the last verified SignedManifestEnvelope JSON so cold boots without network start offline playback immediately.
  Future<void> saveManifestJson(String jsonStr) async {
    await init();
    final tmp = File('${_manifestCacheFile.path}.tmp');
    await tmp.writeAsString(jsonStr, flush: true);
    await _safeRenameFile(tmp, _manifestCacheFile.path);
  }

  /// Loads cached SignedManifestEnvelope JSON from disk if previously persisted.
  Future<String?> loadCachedManifestJson() async {
    try {
      if (!await _manifestCacheFile.exists()) return null;
      final raw = await _manifestCacheFile.readAsString();
      return raw.trim().isEmpty ? null : raw;
    } catch (_) {
      return null;
    }
  }

  /// Persists white-label fallback branding so subsequent cold boots & onboarding retain custom branding.
  Future<void> saveCachedBranding(FallbackSpec fallback) async {
    await init();
    final tmp = File('${_brandingFile.path}.tmp');
    await tmp.writeAsString(jsonEncode(fallback.toJson()), flush: true);
    await _safeRenameFile(tmp, _brandingFile.path);
  }

  /// Loads cached white-label branding from local disk if previously synced.
  Future<FallbackSpec?> loadCachedBranding() async {
    try {
      if (!await _brandingFile.exists()) return null;
      final raw = await _brandingFile.readAsString();
      if (raw.trim().isEmpty) return null;
      final decoded = jsonDecode(raw);
      if (decoded is Map<String, dynamic>) {
        return FallbackSpec.fromJson(decoded);
      }
      if (decoded is Map) {
        return FallbackSpec.fromJson(Map<String, dynamic>.from(decoded));
      }
    } catch (_) {
      // Corrupt or unreadable cached branding falls back gracefully to built-in WhySignage mark.
    }
    return null;
  }

  /// Removes extracted HTML5 `.zip` bundle directories whose SHA-256 hash is no longer in [activeSha256s].
  Future<int> gcExtractedHtml5Bundles(Set<String> activeSha256s) async {
    final htmlDir = Directory(p.join(rootDir.path, 'html5'));
    if (!await htmlDir.exists()) return 0;
    final keep = activeSha256s.map(_normHash).where((h) => h.isNotEmpty).toSet();
    var removed = 0;
    await for (final entity in htmlDir.list(followLinks: false)) {
      if (entity is! Directory) continue;
      final name = p.basename(entity.path).toLowerCase();
      if (_sha256Pattern.hasMatch(name) && !keep.contains(name)) {
        try {
          await entity.delete(recursive: true);
          removed++;
        } catch (_) {}
      }
    }
    return removed;
  }
}

/// Pre-Playback Gate: verifies Ed25519 manifest signature AND file integrity immediately before rendering.
/// Large video files (>= [largeFileFastPathBytes]) use FSEvents + metadata + sampled chunk verification
/// after initial full SHA-256 verification to prevent clip-switch lag while maintaining integrity.
/// Trust used when the active signed manifest was accepted. Keep it with that
/// envelope, including across in-memory key rotation, rather than reading a
/// newer set of pins during playback.
class PlaybackManifestTrust {
  final List<int> ed25519PublicKey;
  final String? mldsa65PublicKey;
  final String? keyId;
  final String minCryptoProfile;

  PlaybackManifestTrust({
    required List<int> ed25519PublicKey,
    this.mldsa65PublicKey,
    this.keyId,
    required this.minCryptoProfile,
  }) : ed25519PublicKey = List<int>.unmodifiable(ed25519PublicKey);
}

class PrePlaybackGate {
  static const int defaultLargeFileFastPathBytes = 16 * 1024 * 1024;

  final OfflineCache cache;
  final TamperReporter? onTamperDetected;
  final int largeFileFastPathBytes;

  const PrePlaybackGate({
    required this.cache,
    this.onTamperDetected,
    this.largeFileFastPathBytes = defaultLargeFileFastPathBytes,
  });

  Future<File> verifyAndPrepare({
    required SignedManifestEnvelope envelope,
    required List<int> pinnedServerPubKey,
    required AssetSpec asset,
    PlaybackManifestTrust? manifestTrust,
    String? pinnedServerPubMldsa65B64u,
    String? pinnedServerKeyId,
    String minCryptoProfile = pqcProfileEd25519V1,
    PqcSequenceStore? sequenceStore,
  }) async {
    // 1. Verify signed manifest against pinned server Ed25519 (+ ML-DSA-65 when PQC v2) key
    await SignageCrypto.verifySignedManifest(
      envelope,
      manifestTrust?.ed25519PublicKey ?? pinnedServerPubKey,
      pinnedServerPubMldsa65B64u: manifestTrust == null
          ? pinnedServerPubMldsa65B64u
          : manifestTrust.mldsa65PublicKey,
      pinnedServerKeyId: manifestTrust == null ? pinnedServerKeyId : manifestTrust.keyId,
      minCryptoProfile: manifestTrust?.minCryptoProfile ?? minCryptoProfile,
      sequenceStore: sequenceStore,
      skipReplayCheck: true,
    );

    // 2. Verify local cached file existence and integrity
    final expected = asset.sha256Hash.trim().toLowerCase();
    cache._beginPlaybackVerify(expected);
    try {
      await cache._waitForInFlightWatchInspection(expected);
      final file = cache.blobFileFor(expected);
      if (!await file.exists()) {
        final watchTamper = cache._consumeRecentWatchTamper(expected);
        if (watchTamper != null) {
          final event = TamperEvent(
            assetId: asset.id,
            expectedSha256: expected,
            actualSha256: watchTamper.actualSha256,
            quarantinedPath: watchTamper.quarantinedPath,
            detectedAtUtc: watchTamper.detectedAtUtc,
          );
          if (onTamperDetected != null) {
            await onTamperDetected!(event);
          }
          throw TamperDetectedException(event);
        }
        throw FileSystemException('Asset not cached locally', file.path);
      }
      FileStat? st;
      if (cache.isTamperWatchActive) {
        st = await file.stat();
        if (st.size >= largeFileFastPathBytes &&
            await cache.hasValidFastPathFingerprint(expected, file)) {
          cache.fastPathVerificationHits++;
          await cache.touchBlob(expected, sizeBytes: st.size);
          return file;
        }
      }

      cache.fullHashVerificationCount++;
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

      // Optional SHA-384 post-quantum asset integrity check (192-bit collision/preimage target)
      final expectedSha384 = asset.sha384Hash?.trim().toLowerCase() ?? '';
      if (expectedSha384.isNotEmpty || asset.hashAlg.toLowerCase() == 'sha384') {
        final actualSha384 = await SignageCrypto.sha384File(file);
        if (expectedSha384.isEmpty || actualSha384 != expectedSha384) {
          final qPath =
              await cache.quarantineBlob(expected, reason: 'pre_playback_sha384_tamper');
          final event = TamperEvent(
            assetId: asset.id,
            expectedSha256: expected,
            actualSha256: actualSha384,
            quarantinedPath: qPath,
            detectedAtUtc: DateTime.now().toUtc(),
          );
          if (onTamperDetected != null) {
            await onTamperDetected!(event);
          }
          throw TamperDetectedException(event);
        }
      }

      final sizeBytes = st?.size ?? await file.length();
      if (cache.isTamperWatchActive && sizeBytes >= largeFileFastPathBytes) {
        await cache.recordVerifiedFingerprint(expected, file);
      }
      await cache.touchBlob(expected, sizeBytes: sizeBytes);
      return file;
    } finally {
      cache._endPlaybackVerify(expected);
    }
  }
}

class _SingleDigestSink implements Sink<crypto.Digest> {
  final void Function(crypto.Digest digest) onDone;
  _SingleDigestSink(this.onDone);

  @override
  void add(crypto.Digest data) => onDone(data);

  @override
  void close() {}
}
