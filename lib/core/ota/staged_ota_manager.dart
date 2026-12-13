// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import '../cache/offline_cache.dart';
import '../config/player_version.dart';
import '../crypto/pqc_envelope.dart';
import '../crypto/signage_crypto.dart';

/// Parsed server-issued apply policy embedded inside a signed OTA manifest/envelope.
class OtaApplyPolicy {
  const OtaApplyPolicy({
    required this.mode,
    required this.allowDownload,
    required this.allowApplyNow,
    this.reason = '',
    this.scheduleSource = '',
    this.nextWindowUtc = '',
    this.rolloutId = '',
    this.waveIndex = 0,
  });

  final String mode;
  final bool allowDownload;
  final bool allowApplyNow;
  final String reason;
  final String scheduleSource;
  final String nextWindowUtc;
  final String rolloutId;
  final int waveIndex;

  static OtaApplyPolicy fromSources(
    Map<String, dynamic> manifest,
    Map<String, dynamic> envelope,
  ) {
    final raw = manifest['apply_policy'] ?? envelope['apply_policy'];
    if (raw is Map) {
      return OtaApplyPolicy(
        mode: (raw['mode'] as String? ?? 'smart_off_hours').trim(),
        allowDownload: raw['allow_download'] != false,
        allowApplyNow: raw['allow_apply_now'] != false,
        reason: (raw['reason'] as String? ?? '').trim(),
        scheduleSource: (raw['schedule_source'] as String? ?? '').trim(),
        nextWindowUtc: (raw['next_window_utc'] as String? ?? '').trim(),
        rolloutId: (raw['rollout_id'] as String? ?? '').trim(),
        waveIndex: (raw['wave_index'] as num?)?.toInt() ?? 0,
      );
    }
    // Backward compatibility with pre-v2.52 Core servers that omit apply_policy.
    return const OtaApplyPolicy(
      mode: 'immediate',
      allowDownload: true,
      allowApplyNow: true,
    );
  }
}

enum StagedOtaOutcomeType {
  noop,
  acked,
  staged,
  applied,
  rolledBack,
  tamperRejected,
  failed,
}

class StagedOtaResult {
  const StagedOtaResult({
    required this.outcome,
    this.releaseId = '',
    this.targetVersion = '',
    this.reason = '',
  });

  final StagedOtaOutcomeType outcome;
  final String releaseId;
  final String targetVersion;
  final String reason;
}

typedef OtaDownloadFn = Future<Uint8List> Function(String downloadPath);
typedef OtaSupervisorApplyFn = Future<Map<String, dynamic>?> Function({
  required Map<String, dynamic> envelope,
  required String pinnedServerPubB64,
  required List<int> binaryBytes,
});
typedef OtaStatusReportFn = Future<void> Function({
  required String releaseId,
  required String state,
  String? rolloutId,
  String? reportedVersion,
  String? errorMessage,
});
typedef OtaTamperReportFn = Future<void> Function(TamperEvent event);

/// Pure-Dart manager for zero-disruption OTA pre-staging, SHA-256 verification,
/// off-duty apply gating, and progressive rollout telemetry reporting.
class StagedOtaManager {
  StagedOtaManager({
    required this.stagingDir,
    this.currentVersion = kPlayerAppVersion,
  });

  final Directory stagingDir;
  final String currentVersion;

  static int compareSemver(String a, String b) {
    List<int> parse(String raw) {
      final clean = raw.trim().replaceFirst(RegExp(r'^[vV]'), '').split(RegExp(r'[+-]')).first;
      return clean.split('.').map((p) => int.tryParse(p) ?? 0).toList();
    }

    final pa = parse(a);
    final pb = parse(b);
    final len = [pa.length, pb.length, 3].reduce((x, y) => x > y ? x : y);
    for (var i = 0; i < len; i++) {
      final va = i < pa.length ? pa[i] : 0;
      final vb = i < pb.length ? pb[i] : 0;
      if (va < vb) return -1;
      if (va > vb) return 1;
    }
    return 0;
  }

  File stagedFileFor(String releaseId) {
    final safe = releaseId.replaceAll(RegExp(r'[^a-zA-Z0-9._-]'), '_');
    return File('${stagingDir.path}${Platform.pathSeparator}ota_staged_$safe.bin');
  }

  Future<StagedOtaResult> processSignedEnvelope({
    required Map<String, dynamic> envelope,
    required String pinnedServerPubB64,
    required String lastAppliedReleaseId,
    required OtaDownloadFn downloadBinary,
    required OtaSupervisorApplyFn applyToSupervisor,
    required OtaStatusReportFn reportStatus,
    required OtaTamperReportFn reportTamper,
    String? pinnedServerPubMldsa65B64u,
    String? pinnedServerKeyId,
    String minCryptoProfile = pqcProfileEd25519V1,
    PqcSequenceStore? sequenceStore,
    String? pendingAckReleaseId,
    String? serverCoreVersion,
    Future<void> Function(String releaseId)? onAppliedPersist,
  }) async {
    final pinnedPub = base64Decode(pinnedServerPubB64.trim());
    final man = await SignageCrypto.verifySignedOtaEnvelope(
      envelope,
      pinnedPub,
      pinnedServerPubMldsa65B64u: pinnedServerPubMldsa65B64u,
      pinnedServerKeyId: pinnedServerKeyId,
      minCryptoProfile: minCryptoProfile,
      sequenceStore: sequenceStore,
    );

    final releaseId = (man['release_id'] as String? ?? '').trim();
    final manVersion = (man['version'] as String? ?? '').trim();
    final dlPath = (man['download_path'] as String? ?? '').trim();
    final expectedSha = (man['binary_sha256'] as String? ?? '').trim().toLowerCase();
    if (!RegExp(r'^[a-f0-9]{64}$').hasMatch(expectedSha)) {
      return StagedOtaResult(
        outcome: StagedOtaOutcomeType.tamperRejected,
        releaseId: releaseId,
        targetVersion: manVersion,
        reason: 'missing_or_invalid_binary_sha256',
      );
    }
    final minCoreVersion = (man['min_core_version'] as String? ?? '').trim();
    final policy = OtaApplyPolicy.fromSources(man, envelope);

    if (manVersion.isNotEmpty && compareSemver(manVersion, currentVersion) <= 0) {
      if (pendingAckReleaseId != null &&
          pendingAckReleaseId.isNotEmpty &&
          pendingAckReleaseId == releaseId) {
        await reportStatus(
          releaseId: releaseId,
          rolloutId: policy.rolloutId.isNotEmpty ? policy.rolloutId : null,
          state: 'applied',
          reportedVersion: currentVersion,
        );
        return StagedOtaResult(
          outcome: StagedOtaOutcomeType.acked,
          releaseId: releaseId,
          targetVersion: currentVersion,
        );
      }
      return StagedOtaResult(
        outcome: StagedOtaOutcomeType.noop,
        releaseId: releaseId,
        targetVersion: manVersion,
        reason: 'up_to_date',
      );
    }

    if (dlPath.isEmpty ||
        (releaseId.isNotEmpty && releaseId == lastAppliedReleaseId)) {
      return StagedOtaResult(
        outcome: StagedOtaOutcomeType.noop,
        releaseId: releaseId,
        targetVersion: manVersion,
        reason: 'already_applied_or_empty_path',
      );
    }

    if (minCoreVersion.isNotEmpty) {
      final effectiveCoreVer =
          (serverCoreVersion ?? (envelope['server_core_version'] as String? ?? '')).trim();
      if (effectiveCoreVer.isEmpty || compareSemver(effectiveCoreVer, minCoreVersion) < 0) {
        try {
          await reportStatus(
            releaseId: releaseId,
            rolloutId: policy.rolloutId.isNotEmpty ? policy.rolloutId : null,
            state: 'deferred',
            reportedVersion: currentVersion,
            errorMessage: 'core_version_too_old:requires_$minCoreVersion',
          );
        } catch (_) {
          // Non-fatal if older Core portal rejects deferred telemetry state
        }
        return StagedOtaResult(
          outcome: StagedOtaOutcomeType.noop,
          releaseId: releaseId,
          targetVersion: manVersion,
          reason: 'core_version_too_old',
        );
      }
    }

    if (!policy.allowDownload) {
      return StagedOtaResult(
        outcome: StagedOtaOutcomeType.noop,
        releaseId: releaseId,
        targetVersion: manVersion,
        reason: policy.reason.isNotEmpty ? policy.reason : 'download_deferred',
      );
    }

    // 1. Pre-stage or reuse locally cached & SHA-256 verified binary.
    if (!await stagingDir.exists()) {
      await stagingDir.create(recursive: true);
    }
    final stagedFile = stagedFileFor(releaseId.isNotEmpty ? releaseId : manVersion);
    Uint8List? binBytes;
    var newlyStaged = false;

    if (await stagedFile.exists()) {
      final cached = await stagedFile.readAsBytes();
      final cachedSha = SignageCrypto.sha256Hex(cached);
      if (cachedSha == expectedSha) {
        binBytes = cached;
      } else {
        try {
          await stagedFile.delete();
        } catch (_) {}
      }
    }

    if (binBytes == null) {
      final downloaded = await downloadBinary(dlPath);
      final actualSha = SignageCrypto.sha256Hex(downloaded);
      if (actualSha != expectedSha) {
        final tamperEvent = TamperEvent(
          assetId: releaseId.isNotEmpty ? 'ota:$releaseId' : 'ota:binary',
          expectedSha256: expectedSha,
          actualSha256: actualSha,
          quarantinedPath: 'ota-rejected-pre-apply',
          detectedAtUtc: DateTime.now().toUtc(),
        );
        await reportTamper(tamperEvent);
        await reportStatus(
          releaseId: releaseId,
          rolloutId: policy.rolloutId.isNotEmpty ? policy.rolloutId : null,
          state: 'failed',
          reportedVersion: currentVersion,
          errorMessage: 'sha256_mismatch',
        );
        return StagedOtaResult(
          outcome: StagedOtaOutcomeType.tamperRejected,
          releaseId: releaseId,
          targetVersion: manVersion,
          reason: 'sha256_mismatch',
        );
      }
      await stagedFile.writeAsBytes(downloaded, flush: true);
      binBytes = downloaded;
      newlyStaged = true;
    }

    if (newlyStaged || !policy.allowApplyNow) {
      await reportStatus(
        releaseId: releaseId,
        rolloutId: policy.rolloutId.isNotEmpty ? policy.rolloutId : null,
        state: 'staged',
        reportedVersion: currentVersion,
      );
    }

    // 2. Respect off-duty / maintenance window gate: NEVER interrupt live store playback!
    if (!policy.allowApplyNow) {
      return StagedOtaResult(
        outcome: StagedOtaOutcomeType.staged,
        releaseId: releaseId,
        targetVersion: manVersion,
        reason: policy.reason.isNotEmpty ? policy.reason : 'outside_maintenance_window',
      );
    }

    // 3. Re-verify SHA-256 right before handoff to A/B supervisor.
    final preApplySha = SignageCrypto.sha256Hex(binBytes);
    if (preApplySha != expectedSha) {
      await reportStatus(
        releaseId: releaseId,
        rolloutId: policy.rolloutId.isNotEmpty ? policy.rolloutId : null,
        state: 'failed',
        reportedVersion: currentVersion,
        errorMessage: 'staged_sha256_mismatch',
      );
      return StagedOtaResult(
        outcome: StagedOtaOutcomeType.tamperRejected,
        releaseId: releaseId,
        targetVersion: manVersion,
        reason: 'staged_sha256_mismatch',
      );
    }

    await reportStatus(
      releaseId: releaseId,
      rolloutId: policy.rolloutId.isNotEmpty ? policy.rolloutId : null,
      state: 'applying',
      reportedVersion: currentVersion,
    );

    final res = await applyToSupervisor(
      envelope: envelope,
      pinnedServerPubB64: pinnedServerPubB64,
      binaryBytes: binBytes,
    );

    if (res == null) {
      await reportStatus(
        releaseId: releaseId,
        rolloutId: policy.rolloutId.isNotEmpty ? policy.rolloutId : null,
        state: 'failed',
        reportedVersion: currentVersion,
        errorMessage: 'supervisor_unavailable_or_error',
      );
      return StagedOtaResult(
        outcome: StagedOtaOutcomeType.failed,
        releaseId: releaseId,
        targetVersion: manVersion,
        reason: 'supervisor_unavailable',
      );
    }

    if (res['rolled_back'] == true) {
      final errMsg = (res['last_error'] as String? ?? 'ota_healthcheck_rollback').trim();
      await reportStatus(
        releaseId: releaseId,
        rolloutId: policy.rolloutId.isNotEmpty ? policy.rolloutId : null,
        state: 'rolled_back',
        reportedVersion: currentVersion,
        errorMessage: errMsg,
      );
      return StagedOtaResult(
        outcome: StagedOtaOutcomeType.rolledBack,
        releaseId: releaseId,
        targetVersion: manVersion,
        reason: errMsg,
      );
    }

    if (releaseId.isNotEmpty && onAppliedPersist != null) {
      await onAppliedPersist(releaseId);
    }
    try {
      if (await stagedFile.exists()) {
        await stagedFile.delete();
      }
    } catch (_) {}

    await reportStatus(
      releaseId: releaseId,
      rolloutId: policy.rolloutId.isNotEmpty ? policy.rolloutId : null,
      state: 'applied',
      reportedVersion: manVersion.isNotEmpty ? manVersion : currentVersion,
    );
    return StagedOtaResult(
      outcome: StagedOtaOutcomeType.applied,
      releaseId: releaseId,
      targetVersion: manVersion,
    );
  }
}
