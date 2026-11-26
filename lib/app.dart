import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:path_provider/path_provider.dart';

import 'core/cache/offline_cache.dart';
import 'core/crypto/signage_crypto.dart';
import 'core/models/device_identity.dart';
import 'core/models/manifest.dart';
import 'core/network/pairing_service.dart';
import 'core/network/server_connector.dart';
import 'core/network/supervisor_bridge.dart';
import 'core/sync/ntp_clock.dart';
import 'features/onboarding/onboarding_screen.dart';
import 'features/player/multizone_stage.dart';
import 'features/poc_linux/linux_multizone_poc.dart';

class WhySignageApp extends StatefulWidget {
  final bool startInPoc;
  final bool enableMediaKit;

  const WhySignageApp({
    super.key,
    this.startInPoc = false,
    this.enableMediaKit = true,
  });

  @override
  State<WhySignageApp> createState() => _WhySignageAppState();
}

class _WhySignageAppState extends State<WhySignageApp> {
  final PairingService _pairingService = PairingService();
  final NtpClock _clock = NtpClock();
  final SupervisorBridge _supervisor = SupervisorBridge();

  DeviceIdentity? _identity;
  String? _confirmationCode;
  String? _errorMsg;
  bool _busy = false;
  bool _showPoc = false;

  SignedManifestEnvelope? _envelope;
  Manifest? _manifest;
  PrePlaybackGate? _gate;
  OfflineCache? _cache;
  Timer? _pollTimer;

  @override
  void initState() {
    super.initState();
    _showPoc = widget.startInPoc;
    _bootstrap();
  }

  @override
  void dispose() {
    _pollTimer?.cancel();
    super.dispose();
  }

  Future<void> _bootstrap() async {
    final id = await _pairingService.loadOrCreateIdentity();
    final appSupport = await getApplicationSupportDirectory();
    final cache = OfflineCache(appSupport);
    await cache.init();

    // Probe optional desktop supervisor daemon; fall back seamlessly to built-in SNTP.
    final supSync = await _supervisor.fetchSyncStatus();
    if (supSync != null) {
      _clock.applyExternalOffset(supSync.ntpOffsetMs);
    } else {
      unawaited(_clock.sync().catchError((_) => 0));
    }

    final gate = PrePlaybackGate(
      cache: cache,
      onTamperDetected: (ev) async {
        if (_identity != null && _identity!.pairingState == PairingState.approved) {
          final conn = ServerConnector(identity: _identity!);
          try {
            await conn.reportTamperAlert(ev);
          } finally {
            await conn.close();
          }
        }
      },
    );

    if (!mounted) return;
    setState(() {
      _identity = id;
      _cache = cache;
      _gate = gate;
    });

    if (id.pairingState == PairingState.approved) {
      unawaited(_syncManifestAndAssets());
    } else if (id.pairingState == PairingState.pendingApproval) {
      _startPairingPoller();
    }
  }

  void _startPairingPoller() {
    _pollTimer?.cancel();
    _pollTimer = Timer.periodic(const Duration(seconds: 5), (_) => _pollNow());
  }

  Future<void> _pollNow() async {
    if (_identity == null) return;
    try {
      final updated = await _pairingService.pollPairingStatus(_identity!);
      if (!mounted) return;
      setState(() => _identity = updated);
      if (updated.pairingState == PairingState.approved) {
        _pollTimer?.cancel();
        await _syncManifestAndAssets();
      }
    } catch (_) {
      // Keep polling silently while offline/pending
    }
  }

  Future<void> _syncManifestAndAssets() async {
    final id = _identity;
    final cache = _cache;
    if (id == null || cache == null || id.pinnedServerPubEd25519B64 == null) return;

    final conn = ServerConnector(identity: id);
    try {
      final env = await conn.fetchSignedManifest();
      final pinnedPub = base64Decode(id.pinnedServerPubEd25519B64!);
      final verified = await SignageCrypto.verifySignedManifest(env, pinnedPub);
      for (final asset in verified.assets) {
        await conn.downloadAssetToCache(asset, cache);
      }
      if (!mounted) return;
      setState(() {
        _envelope = env;
        _manifest = verified;
      });
    } catch (_) {
      // Offline-First: keep previously verified manifest if network is down.
    } finally {
      await conn.close();
    }
  }

  Future<void> _handlePairSubmit({
    required String serverId,
    required String serverUrl,
    required String relayUrl,
    required String enrollmentToken,
  }) async {
    if (_identity == null) return;
    setState(() {
      _busy = true;
      _errorMsg = null;
    });
    try {
      final res = await _pairingService.requestPairing(
        identity: _identity!,
        serverId: serverId,
        serverUrl: serverUrl,
        relayUrl: relayUrl,
        enrollmentToken: enrollmentToken,
      );
      if (!mounted) return;
      setState(() {
        _identity = res.identity;
        _confirmationCode = res.confirmationCode;
      });
      _startPairingPoller();
      await _pollNow();
    } catch (e) {
      if (mounted) {
        setState(() => _errorMsg = e.toString());
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'WhySignage Player',
      debugShowCheckedModeBanner: false,
      theme: ThemeData.dark(useMaterial3: true),
      home: _buildHome(),
    );
  }

  Widget _buildHome() {
    if (_showPoc) {
      return LinuxMultizonePocScreen(
        enableMediaKit: widget.enableMediaKit,
        onBack: () => setState(() => _showPoc = false),
      );
    }

    final id = _identity;
    if (id == null) {
      return const Scaffold(
        backgroundColor: Color(0xFF020617),
        body: Center(child: CircularProgressIndicator()),
      );
    }

    if (id.pairingState == PairingState.approved && id.pinnedServerPubEd25519B64 != null) {
      return MultizoneStage(
        manifest: _manifest,
        signedEnvelope: _envelope,
        pinnedServerPubKey: base64Decode(id.pinnedServerPubEd25519B64!),
        gate: _gate,
        clock: _clock,
        enableMediaKit: widget.enableMediaKit,
      );
    }

    return OnboardingScreen(
      identity: id,
      confirmationCode: _confirmationCode,
      errorMessage: _errorMsg,
      busy: _busy,
      onPairSubmit: _handlePairSubmit,
      onPollNow: _pollNow,
      onOpenLinuxPoc: () => setState(() => _showPoc = true),
    );
  }
}
