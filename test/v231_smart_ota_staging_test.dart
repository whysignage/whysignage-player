import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:whysignage_player/core/cache/offline_cache.dart';
import 'package:whysignage_player/core/config/player_version.dart';
import 'package:whysignage_player/core/crypto/signage_crypto.dart';
import 'package:whysignage_player/core/ota/staged_ota_manager.dart';

Future<Map<String, dynamic>> _signOtaManifest(
  SimpleKeyPair serverKey,
  Map<String, dynamic> manifest,
) async {
  final rawBytes = utf8.encode(jsonEncode(manifest));
  final sig = await Ed25519().sign(rawBytes, keyPair: serverKey);
  final pub = await serverKey.extractPublicKey();
  return {
    'manifest_bytes_b64': base64Encode(rawBytes),
    'signature_b64': base64Encode(sig.bytes),
    'server_public_key_b64': base64Encode(pub.bytes),
    if (manifest['apply_policy'] != null)
      'apply_policy': manifest['apply_policy'],
  };
}

void main() {
  group('v2.31 StagedOtaManager smart pre-staging & progressive rollback telemetry', () {
    test('uses real kPlayerAppVersion (not hardcoded 2.26.0) and skips already-installed versions', () async {
      final tmp = await Directory.systemTemp.createTemp('ws_ota_test_ver_');
      addTearDown(() async {
        if (await tmp.exists()) await tmp.delete(recursive: true);
      });

      final serverKey = await Ed25519().newKeyPair();
      final pubB64 = base64Encode((await serverKey.extractPublicKey()).bytes);
      final binBytes = Uint8List.fromList(utf8.encode('fake-binary-v230'));
      final sha = SignageCrypto.sha256Hex(binBytes);

      final env = await _signOtaManifest(serverKey, {
        'release_id': 'ota-old-230',
        'channel': 'stable',
        'version': '2.30.0',
        'os_type': 'linux',
        'arch': 'amd64',
        'binary_sha256': sha,
        'size_bytes': binBytes.length,
        'download_path': '/api/v1/device/blobs/$sha',
      });

      var downloadCalls = 0;
      var applyCalls = 0;
      final mgr = StagedOtaManager(
        stagingDir: tmp,
        currentVersion: kPlayerAppVersion,
      );
      expect(StagedOtaManager.compareSemver(kPlayerAppVersion, '2.31.0'), greaterThanOrEqualTo(0));

      final res = await mgr.processSignedEnvelope(
        envelope: env,
        pinnedServerPubB64: pubB64,
        lastAppliedReleaseId: '',
        downloadBinary: (_) async {
          downloadCalls++;
          return binBytes;
        },
        applyToSupervisor: ({
          required envelope,
          required pinnedServerPubB64,
          required binaryBytes,
        }) async {
          applyCalls++;
          return {'rolled_back': false};
        },
        reportStatus: ({
          required releaseId,
          required state,
          rolloutId,
          reportedVersion,
          errorMessage,
        }) async {},
        reportTamper: (_) async {},
      );

      expect(res.outcome, StagedOtaOutcomeType.noop);
      expect(downloadCalls, 0);
      expect(applyCalls, 0);
    });

    test('pre-stages silently during store hours (allow_apply_now=false) and applies from disk without re-downloading during off-duty window', () async {
      final tmp = await Directory.systemTemp.createTemp('ws_ota_test_stage_');
      addTearDown(() async {
        if (await tmp.exists()) await tmp.delete(recursive: true);
      });

      final serverKey = await Ed25519().newKeyPair();
      final pubB64 = base64Encode((await serverKey.extractPublicKey()).bytes);
      final binBytes = Uint8List.fromList(utf8.encode('whysignage-player-2.32.0-binary'));
      final sha = SignageCrypto.sha256Hex(binBytes);

      final reports = <Map<String, dynamic>>[];
      var downloadCalls = 0;
      var applyCalls = 0;
      var persistedRelease = '';

      final mgr = StagedOtaManager(
        stagingDir: tmp,
        currentVersion: '2.31.0',
      );

      // Phase 1: store open -> allow_download=true, allow_apply_now=false
      final openEnv = await _signOtaManifest(serverKey, {
        'release_id': 'ota-232',
        'channel': 'stable',
        'version': '2.32.0',
        'os_type': 'linux',
        'arch': 'amd64',
        'binary_sha256': sha,
        'size_bytes': binBytes.length,
        'download_path': '/api/v1/device/blobs/$sha',
        'apply_policy': {
          'mode': 'smart_off_hours',
          'allow_download': true,
          'allow_apply_now': false,
          'reason': 'eco_power_active',
          'rollout_id': 'roll-canary-1',
          'wave_index': 0,
        },
      });

      final r1 = await mgr.processSignedEnvelope(
        envelope: openEnv,
        pinnedServerPubB64: pubB64,
        lastAppliedReleaseId: persistedRelease,
        downloadBinary: (_) async {
          downloadCalls++;
          return binBytes;
        },
        applyToSupervisor: ({
          required envelope,
          required pinnedServerPubB64,
          required binaryBytes,
        }) async {
          applyCalls++;
          return {'rolled_back': false};
        },
        reportStatus: ({
          required releaseId,
          required state,
          rolloutId,
          reportedVersion,
          errorMessage,
        }) async {
          reports.add({
            'release_id': releaseId,
            'state': state,
            'rollout_id': rolloutId,
            'reported_version': reportedVersion,
          });
        },
        reportTamper: (_) async {},
        onAppliedPersist: (id) async => persistedRelease = id,
      );

      expect(r1.outcome, StagedOtaOutcomeType.staged);
      expect(downloadCalls, 1);
      expect(applyCalls, 0);
      expect(await mgr.stagedFileFor('ota-232').exists(), isTrue);
      expect(reports.last['state'], 'staged');
      expect(reports.last['rollout_id'], 'roll-canary-1');

      // Phase 2: store closes -> allow_apply_now=true; MUST reuse cached binary without re-downloading!
      final closedEnv = await _signOtaManifest(serverKey, {
        'release_id': 'ota-232',
        'channel': 'stable',
        'version': '2.32.0',
        'os_type': 'linux',
        'arch': 'amd64',
        'binary_sha256': sha,
        'size_bytes': binBytes.length,
        'download_path': '/api/v1/device/blobs/$sha',
        'apply_policy': {
          'mode': 'smart_off_hours',
          'allow_download': true,
          'allow_apply_now': true,
          'reason': 'eco_power_standby',
          'rollout_id': 'roll-canary-1',
          'wave_index': 0,
        },
      });

      final r2 = await mgr.processSignedEnvelope(
        envelope: closedEnv,
        pinnedServerPubB64: pubB64,
        lastAppliedReleaseId: persistedRelease,
        downloadBinary: (_) async {
          downloadCalls++;
          return binBytes;
        },
        applyToSupervisor: ({
          required envelope,
          required pinnedServerPubB64,
          required binaryBytes,
        }) async {
          applyCalls++;
          expect(binaryBytes, equals(binBytes));
          return {'rolled_back': false};
        },
        reportStatus: ({
          required releaseId,
          required state,
          rolloutId,
          reportedVersion,
          errorMessage,
        }) async {
          reports.add({
            'release_id': releaseId,
            'state': state,
            'rollout_id': rolloutId,
            'reported_version': reportedVersion,
          });
        },
        reportTamper: (_) async {},
        onAppliedPersist: (id) async => persistedRelease = id,
      );

      expect(r2.outcome, StagedOtaOutcomeType.applied);
      expect(downloadCalls, 1); // Zero extra network downloads at maintenance time!
      expect(applyCalls, 1);
      expect(persistedRelease, 'ota-232');
      expect(reports.last['state'], 'applied');
      expect(reports.last['reported_version'], '2.32.0');
    });

    test('reports rolled_back to Core circuit-breaker and rejects tampered SHA-256 binaries', () async {
      final tmp = await Directory.systemTemp.createTemp('ws_ota_test_rb_');
      addTearDown(() async {
        if (await tmp.exists()) await tmp.delete(recursive: true);
      });

      final serverKey = await Ed25519().newKeyPair();
      final pubB64 = base64Encode((await serverKey.extractPublicKey()).bytes);
      final goodBytes = Uint8List.fromList(utf8.encode('good-binary'));
      final badBytes = Uint8List.fromList(utf8.encode('tampered-binary'));
      final goodSha = SignageCrypto.sha256Hex(goodBytes);

      final env = await _signOtaManifest(serverKey, {
        'release_id': 'ota-233',
        'channel': 'canary',
        'version': '2.33.0',
        'os_type': 'linux',
        'arch': 'amd64',
        'binary_sha256': goodSha,
        'size_bytes': goodBytes.length,
        'download_path': '/api/v1/device/blobs/$goodSha',
        'apply_policy': {
          'mode': 'immediate',
          'allow_download': true,
          'allow_apply_now': true,
          'rollout_id': 'roll-cb-1',
        },
      });

      final mgr = StagedOtaManager(stagingDir: tmp, currentVersion: '2.31.0');

      // 1. Tampered download rejected before staging/applying
      TamperEvent? recordedTamper;
      final tamperRes = await mgr.processSignedEnvelope(
        envelope: env,
        pinnedServerPubB64: pubB64,
        lastAppliedReleaseId: '',
        downloadBinary: (_) async => badBytes,
        applyToSupervisor: ({
          required envelope,
          required pinnedServerPubB64,
          required binaryBytes,
        }) async {
          fail('supervisor must never be called on tampered binary');
        },
        reportStatus: ({
          required releaseId,
          required state,
          rolloutId,
          reportedVersion,
          errorMessage,
        }) async {},
        reportTamper: (ev) async => recordedTamper = ev,
      );
      expect(tamperRes.outcome, StagedOtaOutcomeType.tamperRejected);
      expect(recordedTamper, isNotNull);

      // 2. Supervisor rollback reports 'rolled_back' back to server
      final states = <String>[];
      final rbRes = await mgr.processSignedEnvelope(
        envelope: env,
        pinnedServerPubB64: pubB64,
        lastAppliedReleaseId: '',
        downloadBinary: (_) async => goodBytes,
        applyToSupervisor: ({
          required envelope,
          required pinnedServerPubB64,
          required binaryBytes,
        }) async =>
            {'rolled_back': true, 'last_error': 'healthcheck_timeout_30s'},
        reportStatus: ({
          required releaseId,
          required state,
          rolloutId,
          reportedVersion,
          errorMessage,
        }) async {
          states.add(state);
        },
        reportTamper: (_) async {},
      );
      expect(rbRes.outcome, StagedOtaOutcomeType.rolledBack);
      expect(states, contains('rolled_back'));
    });

    test('blocks OTA download/apply when min_core_version exceeds portal server_core_version', () async {
      final tmp = await Directory.systemTemp.createTemp('ws_ota_test_mincore_');
      addTearDown(() async {
        if (await tmp.exists()) await tmp.delete(recursive: true);
      });

      final serverKey = await Ed25519().newKeyPair();
      final pubB64 = base64Encode((await serverKey.extractPublicKey()).bytes);
      final binBytes = Uint8List.fromList(utf8.encode('future-player-binary'));
      final sha = SignageCrypto.sha256Hex(binBytes);

      final env = await _signOtaManifest(serverKey, {
        'release_id': 'ota-240',
        'channel': 'stable',
        'version': '2.40.0',
        'os_type': 'linux',
        'arch': 'amd64',
        'binary_sha256': sha,
        'size_bytes': binBytes.length,
        'download_path': '/api/v1/device/blobs/$sha',
        'min_core_version': '2.60.0',
        'apply_policy': {
          'mode': 'immediate',
          'allow_download': true,
          'allow_apply_now': true,
        },
      });

      final mgr = StagedOtaManager(stagingDir: tmp, currentVersion: '2.32.0');
      var downloads = 0;
      var applies = 0;
      final reports = <Map<String, dynamic>>[];

      // 1. Portal is 2.53.0 < required 2.60.0 -> refuse BEFORE downloading
      env['server_core_version'] = '2.53.0';
      final blocked = await mgr.processSignedEnvelope(
        envelope: env,
        pinnedServerPubB64: pubB64,
        lastAppliedReleaseId: '',
        downloadBinary: (_) async {
          downloads++;
          return binBytes;
        },
        applyToSupervisor: ({
          required envelope,
          required pinnedServerPubB64,
          required binaryBytes,
        }) async {
          applies++;
          return {'rolled_back': false};
        },
        reportStatus: ({
          required releaseId,
          required state,
          rolloutId,
          reportedVersion,
          errorMessage,
        }) async {
          reports.add({'state': state, 'error': errorMessage});
        },
        reportTamper: (_) async {},
      );
      expect(blocked.outcome, StagedOtaOutcomeType.noop);
      expect(blocked.reason, 'core_version_too_old');
      expect(downloads, 0);
      expect(applies, 0);
      expect(reports.single['state'], 'deferred');
      expect(reports.single['error'], 'core_version_too_old:requires_2.60.0');

      // 2. Portal upgraded to 2.60.0 -> download and apply succeeds
      env['server_core_version'] = '2.60.0';
      final allowed = await mgr.processSignedEnvelope(
        envelope: env,
        pinnedServerPubB64: pubB64,
        lastAppliedReleaseId: '',
        downloadBinary: (_) async {
          downloads++;
          return binBytes;
        },
        applyToSupervisor: ({
          required envelope,
          required pinnedServerPubB64,
          required binaryBytes,
        }) async {
          applies++;
          return {'rolled_back': false};
        },
        reportStatus: ({
          required releaseId,
          required state,
          rolloutId,
          reportedVersion,
          errorMessage,
        }) async {},
        reportTamper: (_) async {},
      );
      expect(allowed.outcome, StagedOtaOutcomeType.applied);
      expect(downloads, 1);
      expect(applies, 1);
    });
  });
}
