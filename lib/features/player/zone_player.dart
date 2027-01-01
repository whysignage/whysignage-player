import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter_svg/flutter_svg.dart';
import 'package:http/http.dart' as http;
import 'package:material_ui/material_ui.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';
import 'package:pdfrx/pdfrx.dart';

import '../../core/analytics/pop_recorder.dart';
import '../../core/cache/html5_bundle_server.dart';
import '../../core/cache/offline_cache.dart';
import '../../core/cache/plugin_widget_context.dart';
import '../../core/crypto/pqc_envelope.dart';
import '../../core/crypto/signage_crypto.dart';
import '../../core/i18n/app_localizations.dart';
import '../../core/matchday/matchday_client.dart';
import '../../core/models/manifest.dart';
import '../../core/sync/deterministic_sync.dart';
import '../../core/sync/ntp_clock.dart';
import '../../core/sync/playback_priority.dart';
import '../../core/wayfinder/wayfinder_models.dart';
import '../wayfinder/wayfinder_view.dart';
import 'chroma_key_filter.dart';
import 'clock_widget.dart';
import 'data_bound_widget.dart';
import 'emergency_alert_banner.dart';
import 'interactive_controller.dart';
import 'matchday_display.dart';
import 'signage_webview.dart';
import 'zone_transitions.dart';

/// Computes target audio volume [0.0 .. 100.0] for the currently active zone item.
/// Non-video/non-audio items strictly return 0.0 so outgoing muted or paused videos
/// never leak audio during cross-content transitions.
double computeEffectiveZoneAudioVolume({
  required String itemType,
  required bool? itemAudioOverride,
  required bool zoneAudioEnabled,
  required int zoneVolume,
  required int masterVolume,
  bool? interactiveMutedOverride,
  int? interactiveVolumeOverride,
}) {
  if (itemType != 'video' && itemType != 'stream' && itemType != 'audio') {
    return 0.0;
  }
  final baseEnabled = itemAudioOverride ?? zoneAudioEnabled;
  final enabled = interactiveMutedOverride != null
      ? !interactiveMutedOverride
      : baseEnabled;
  final rawVol = (interactiveVolumeOverride ?? zoneVolume).toDouble().clamp(
    0.0,
    100.0,
  );
  final masterFactor = masterVolume.toDouble().clamp(0.0, 100.0) / 100.0;
  return enabled ? (rawVol * masterFactor) : 0.0;
}

/// Resolves the verified local CAS file path (or remote stream URL when no CAS asset applies)
/// for K+1 standby pre-buffering. Never returns relative `/api/v1/...` server paths.
Future<String?> resolvePrebufferMediaTarget({
  required PlaylistItemSpec nextItem,
  required Map<String, AssetSpec> assetsById,
  PrePlaybackGate? gate,
  SignedManifestEnvelope? signedEnvelope,
  List<int>? pinnedServerPubKey,
  PlaybackManifestTrust? manifestTrust,
}) async {
  final mediaId = (nextItem.mediaId ?? '').trim();
  if (mediaId.isNotEmpty) {
    final asset = assetsById[mediaId];
    if (asset != null &&
        gate != null &&
        signedEnvelope != null &&
        pinnedServerPubKey != null) {
      try {
        final f = await gate.verifyAndPrepare(
          envelope: signedEnvelope,
          pinnedServerPubKey: pinnedServerPubKey,
          manifestTrust: manifestTrust,
          asset: asset,
        );
        return f.path;
      } catch (_) {
        return null;
      }
    }
    return null;
  }

  final rawUrl = (nextItem.url ?? '').trim();
  final lower = rawUrl.toLowerCase();
  if (lower.startsWith('http://') ||
      lower.startsWith('https://') ||
      lower.startsWith('rtsp://') ||
      lower.startsWith('rtmp://') ||
      lower.startsWith('file://')) {
    return rawUrl;
  }
  return null;
}

/// Parses a device plugin client widget URL (`/api/v1/device/plugins/{id}/assets/{entrypoint...}`).
({String pluginId, String entrypoint})? parseDevicePluginAssetUrl(
  String? rawUrl,
) {
  final trimmed = (rawUrl ?? '').trim();
  if (trimmed.isEmpty) return null;
  final parsed = Uri.tryParse(trimmed);
  final path = parsed != null && parsed.path.isNotEmpty ? parsed.path : trimmed;
  const prefix = '/api/v1/device/plugins/';
  final idx = path.indexOf(prefix);
  if (idx < 0) return null;
  final rest = path.substring(idx + prefix.length);
  final segs = rest.split('/').where((s) => s.isNotEmpty).toList();
  if (segs.length < 3 || segs[1] != 'assets') return null;
  final pluginId = Uri.decodeComponent(segs[0]);
  final entrypoint = segs.sublist(2).join('/');
  if (pluginId.isEmpty || entrypoint.isEmpty) return null;
  return (pluginId: pluginId, entrypoint: entrypoint);
}

/// Computes automatic page-advance interval in seconds for multi-page PDF slots.
/// Returns `null` when only a single page exists (or page count is unknown).
int? computePdfAutoAdvanceSeconds({
  required int itemDurationMs,
  required int pageCount,
  required bool infinite,
}) {
  if (pageCount <= 1) return null;
  if (infinite || itemDurationMs <= 0) return 5;
  final rawSec = (itemDurationMs / 1000.0 / pageCount).round();
  return rawSec.clamp(2, 30);
}

/// Compact high-contrast touch page navigation bar overlaid on interactive PDF zones.
class PdfControlsOverlay extends StatelessWidget {
  final int currentPage;
  final int pageCount;
  final ValueChanged<int> onPrev;
  final ValueChanged<int> onNext;

  const PdfControlsOverlay({
    super.key,
    required this.currentPage,
    required this.pageCount,
    required this.onPrev,
    required this.onNext,
  });

  @override
  Widget build(BuildContext context) {
    final canPrev = currentPage > 1;
    final canNext = currentPage < pageCount;
    return Container(
      decoration: BoxDecoration(
        color: Colors.black87,
        borderRadius: BorderRadius.circular(24),
        border: Border.all(color: Colors.white24),
      ),
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          IconButton(
            tooltip: 'Pagina precedente',
            icon: const Icon(Icons.chevron_left, color: Colors.white),
            disabledColor: Colors.white38,
            onPressed: canPrev ? () => onPrev(currentPage - 1) : null,
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8),
            child: Text(
              'Pagina $currentPage / $pageCount',
              style: const TextStyle(
                color: Colors.white,
                fontSize: 13,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
          IconButton(
            tooltip: 'Pagina successiva',
            icon: const Icon(Icons.chevron_right, color: Colors.white),
            disabledColor: Colors.white38,
            onPressed: canNext ? () => onNext(currentPage + 1) : null,
          ),
        ],
      ),
    );
  }
}

/// Plays a single Zone with Priority 1..5 resolution, Pre-Playback Integrity Gate,
/// unified cross-content transitions, dual video slots, per-slot audio, chroma-keying, and PoP logging.
class ZonePlayer extends StatefulWidget {
  final ZoneSpec zone;
  final PlaylistSpec? playlist;
  final List<ZoneOverrideSpec> zoneOverrides;
  final Map<String, AssetSpec> assetsById;
  final Map<String, DataSourceSnapshotSpec> dataSourcesById;
  final Map<String, WayfinderBuilding> wayfinderBuildingsById;
  final String pwaBaseUrl;
  final String locale;
  final Color accentColor;
  final SignedManifestEnvelope? signedEnvelope;
  final List<int>? pinnedServerPubKey;
  final PlaybackManifestTrust? manifestTrust;
  final String? pinnedServerPubMldsa65B64u;
  final String? pinnedServerKeyId;
  final String minCryptoProfile;
  final PrePlaybackGate? gate;
  final MatchdayReadClient? matchdayClient;
  final NtpClock clock;
  final bool enableMediaKit;
  final InteractiveController? interactiveController;
  final PopRecorder? popRecorder;
  final String deviceId;
  final int masterVolume;
  final int cacheRevision;
  final String? inheritedFit;
  final String? inheritedBackground;
  final String emergencyArrowDirection;
  final DeeplinkHandler? onDeeplink;
  final BridgeRequestHandler? onBridgeRequest;
  final void Function(TamperEvent event, AssetSpec asset)? onTamperDetected;
  final void Function(String error)? onDecodeError;
  final void Function(String error)? onWebError;
  final Future<void> Function(Uri uri)? onBeaconUrl;
  final void Function(String zoneId, bool audioActive)?
  onZoneAudioActiveChanged;

  const ZonePlayer({
    super.key,
    required this.zone,
    required this.playlist,
    this.zoneOverrides = const [],
    required this.assetsById,
    this.dataSourcesById = const {},
    this.wayfinderBuildingsById = const {},
    this.pwaBaseUrl = 'https://signage.local',
    this.locale = 'it',
    this.accentColor = const Color(0xFF2563EB),
    required this.signedEnvelope,
    required this.pinnedServerPubKey,
    this.manifestTrust,
    this.pinnedServerPubMldsa65B64u,
    this.pinnedServerKeyId,
    this.minCryptoProfile = pqcProfileEd25519V1,
    required this.gate,
    this.matchdayClient,
    required this.clock,
    this.enableMediaKit = true,
    this.interactiveController,
    this.popRecorder,
    this.deviceId = '',
    this.masterVolume = 100,
    this.cacheRevision = 0,
    this.inheritedFit,
    this.inheritedBackground,
    this.emergencyArrowDirection = '',
    this.onDeeplink,
    this.onBridgeRequest,
    this.onTamperDetected,
    this.onDecodeError,
    this.onWebError,
    this.onBeaconUrl,
    this.onZoneAudioActiveChanged,
  });

  /// Returns true when the asset is an SVG graphic based on MIME type, original filename, or file path.
  static bool isSvgMedia({
    String? mimeType,
    String? filename,
    String? filePath,
  }) {
    final mime = (mimeType ?? '').trim().toLowerCase();
    if (mime.contains('svg')) return true;
    if ((filename ?? '').trim().toLowerCase().endsWith('.svg')) return true;
    if ((filePath ?? '').trim().toLowerCase().endsWith('.svg')) return true;
    return false;
  }

  @override
  State<ZonePlayer> createState() => _ZonePlayerState();
}

class _ZonePlayerState extends State<ZonePlayer> {
  final List<Player> _players = [];
  final List<VideoController> _videoControllers = [];
  final List<StreamSubscription<bool>> _videoCompletedSubs = [];
  final List<StreamSubscription<String>> _videoErrorSubs = [];
  int _activeVideoSlot = 0;

  final PdfViewerController _pdfController = PdfViewerController();
  Timer? _tickTimer;
  Timer? _boundaryTimer;
  Timer? _outgoingPauseTimer;
  Timer? _pdfPageTimer;
  int _pdfCurrentPage = 1;
  int _pdfPageCount = 0;
  int _pdfTimerIntervalSec = 5;
  DateTime? _pdfLastManualTouchAt;
  int _localLoopIndex = 0;
  DateTime? _localItemStartedAt;
  File? _verifiedFile;
  String? _tamperNotice;
  String? _displayedKey;
  String? _loadingKey;
  String? _prebufferedKey;
  String? _prebufferInFlightKey;
  int _prebufferedSlot = -1;
  String? _prebufferedTarget;
  String _activeType = 'image';
  PlaylistItemSpec? _displayedItem;
  AssetSpec? _activeAsset;
  bool? _activeItemAudioOverride;
  ZoneTransitionType _activeTransitionType = ZoneTransitionType.none;
  TransitionDirection _activeTransitionDirection = TransitionDirection.left;
  String? _activeUrl;
  String? _activeMatchdayId;
  String? _activeDataSourceId;
  String _activeWidgetLayout = 'table';
  String _activeWidgetTitle = '';
  String? _activeWayfinderBuildingId;
  ClockConfigSpec? _activeClockConfig;
  ZoneOverrideSpec? _activeOverride;
  bool _activeInteractive = false;
  DateTime? _itemStartedAt;
  String? _activeMediaId;
  String _activeFilename = '';
  int _syncGeneration = 0;
  bool _openingFirstVideo = false;

  Future<void> _revealFirstVideo(VideoController controller, int gen) async {
    try {
      // Android can report a texture resize before pixels are composited.
      // Let the view attach, then fade the cover over the first frames.
      await controller.waitUntilFirstFrameRendered
          .timeout(const Duration(milliseconds: 900));
      if (!mounted || gen != _syncGeneration) return;
      await WidgetsBinding.instance.endOfFrame;
      await Future<void>.delayed(const Duration(milliseconds: 450));
    } catch (_) {
      // Fall through to the normal player error and retry UI.
    }
    if (mounted && gen == _syncGeneration && _openingFirstVideo) {
      setState(() => _openingFirstVideo = false);
    }
  }

  Widget _openingSurface() => const ColoredBox(
    color: Color(0xFF0B101B),
    child: Center(child: CircularProgressIndicator()),
  );
  final Set<String> _quarantinedMediaIds = {};

  @override
  void initState() {
    super.initState();
    widget.interactiveController?.addListener(_onInteractiveChanged);
    if (widget.enableMediaKit) {
      try {
        for (var slot = 0; slot < 2; slot++) {
          final player = Player();
          try {
            unawaited((player.platform as dynamic).setProperty('alpha', 'yes'));
          } catch (_) {}
          final ctrl = VideoController(player);
          final slotIdx = slot;
          final sub = player.stream.completed.listen((done) {
            if (!done || !mounted || slotIdx != _activeVideoSlot) return;
            if (_displayedItem?.infinite == true) {
              if (_activeType == 'video' || _activeType == 'audio') {
                _flushActivePop();
                if (_activeMediaId != null) {
                  _itemStartedAt = DateTime.now().toUtc();
                }
                unawaited(player.seek(Duration.zero));
                unawaited(player.play());
              }
              return;
            }
            final pl = widget.playlist;
            if (pl == null || pl.syncEnabled || pl.items.isEmpty) return;
            if (pl.items.length > 1) {
              _localLoopIndex++;
              _localItemStartedAt = null;
              unawaited(_syncSchedule());
            } else if (_activeType == 'video' || _activeType == 'audio') {
              _flushActivePop();
              if (_activeMediaId != null) {
                _itemStartedAt = DateTime.now().toUtc();
              }
              unawaited(player.seek(Duration.zero));
              unawaited(player.play());
            }
          });
          final errSub = player.stream.error.listen((err) {
            if (err.trim().isNotEmpty) {
              if (mounted && slotIdx == _activeVideoSlot) {
                final badId = _activeMediaId;
                final pl = widget.playlist;
                if (badId != null &&
                    badId.isNotEmpty &&
                    pl != null &&
                    pl.items.length > 1) {
                  _quarantinedMediaIds.add(badId);
                  _localLoopIndex++;
                  _localItemStartedAt = null;
                  unawaited(_syncSchedule());
                }
              }
              widget.onDecodeError?.call(err.trim());
            }
          });
          _players.add(player);
          _videoControllers.add(ctrl);
          _videoCompletedSubs.add(sub);
          _videoErrorSubs.add(errSub);
        }
      } catch (_) {
        for (final sub in _videoCompletedSubs) {
          unawaited(sub.cancel());
        }
        for (final sub in _videoErrorSubs) {
          unawaited(sub.cancel());
        }
        for (final p in _players) {
          unawaited(p.dispose());
        }
        _videoCompletedSubs.clear();
        _videoErrorSubs.clear();
        _players.clear();
        _videoControllers.clear();
      }
    }
    _syncSchedule();
    _tickTimer = Timer.periodic(
      const Duration(milliseconds: 500),
      (_) => _syncSchedule(),
    );
    _pdfPageTimer = Timer.periodic(
      const Duration(seconds: 5),
      (_) => _advancePdfIfIdle(),
    );
  }

  String _playlistSignature(PlaylistSpec? pl) {
    if (pl == null) return '';
    final itemsSig = pl.items
        .map(
          (it) =>
              '${it.id}:${it.mediaId ?? ''}:${it.url ?? ''}:${it.dataSourceId ?? ''}:${it.widgetLayout}:${it.widgetTitle ?? ''}:${it.wayfinderBuildingId ?? ''}:${it.clockConfig?.toJson() ?? ''}:${it.scheduleRule?.toJson() ?? ''}:${it.durationMs}:${it.infinite}:${it.order}:${it.transition}:${it.transitionDirection}:${it.transitionOverride}:${it.audioEnabled}',
        )
        .join(',');
    return '${pl.id}|${pl.syncEnabled}|${pl.epochAnchorMs}|${pl.defaultTransition}|${pl.defaultTransitionDirection}|$itemsSig';
  }

  @override
  void didUpdateWidget(covariant ZonePlayer oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.interactiveController != widget.interactiveController) {
      oldWidget.interactiveController?.removeListener(_onInteractiveChanged);
      widget.interactiveController?.addListener(_onInteractiveChanged);
      _applyAudio();
    }
    if (oldWidget.zone.audioEnabled != widget.zone.audioEnabled ||
        oldWidget.zone.volume != widget.zone.volume ||
        oldWidget.masterVolume != widget.masterVolume) {
      _applyAudio();
    }
    final activeId = _activeMediaId;
    final oldAssetChroma = activeId != null
        ? oldWidget.assetsById[activeId]?.chromaKey
        : null;
    final newAsset = activeId != null ? widget.assetsById[activeId] : null;
    final chromaChanged = oldAssetChroma != newAsset?.chromaKey;
    final zoneVisualChanged =
        oldWidget.zone.fit != widget.zone.fit ||
        oldWidget.zone.background != widget.zone.background;

    if (chromaChanged || zoneVisualChanged) {
      _activeAsset = newAsset;
      if (newAsset != null &&
          (_activeType == 'video' || _activeType == 'stream') &&
          _players.isNotEmpty) {
        _applyMpvChromaFallback(_players[_activeVideoSlot], newAsset.chromaKey);
      }
      if (mounted) {
        setState(() {});
      }
    }

    if (oldWidget.cacheRevision != widget.cacheRevision) {
      _quarantinedMediaIds.clear();
      _tamperNotice = null;
      _loadingKey = null;
      unawaited(_syncSchedule());
    }

    final scheduleChanged =
        _playlistSignature(oldWidget.playlist) !=
            _playlistSignature(widget.playlist) ||
        !listEquals(oldWidget.zoneOverrides, widget.zoneOverrides) ||
        oldWidget.dataSourcesById.length != widget.dataSourcesById.length ||
        (_activeDataSourceId != null &&
            oldWidget.dataSourcesById[_activeDataSourceId]?.syncedAt !=
                widget.dataSourcesById[_activeDataSourceId]?.syncedAt);
    final envelopeChanged =
        !identical(oldWidget.signedEnvelope, widget.signedEnvelope) &&
        ((oldWidget.signedEnvelope == null) !=
                (widget.signedEnvelope == null) ||
            (oldWidget.signedEnvelope != null &&
                widget.signedEnvelope != null &&
                jsonEncode(oldWidget.signedEnvelope!.toJson()) !=
                    jsonEncode(widget.signedEnvelope!.toJson())));
    final authChanged =
        envelopeChanged ||
        !listEquals(oldWidget.pinnedServerPubKey, widget.pinnedServerPubKey) ||
        oldWidget.pinnedServerKeyId != widget.pinnedServerKeyId ||
        oldWidget.pinnedServerPubMldsa65B64u !=
            widget.pinnedServerPubMldsa65B64u ||
        oldWidget.minCryptoProfile != widget.minCryptoProfile ||
        oldWidget.matchdayClient != widget.matchdayClient;
    if (scheduleChanged || authChanged) {
      if (authChanged) {
        _syncGeneration++;
      }
      if (scheduleChanged) {
        _boundaryTimer?.cancel();
        _boundaryTimer = null;
        _loadingKey = null;
        _localLoopIndex = 0;
        _localItemStartedAt = null;
      }
      final matchdayAffected =
          _activeType == 'matchday' ||
          _activeType == 'matchday_blocked' ||
          _activeMatchdayId != null ||
          _loadingKey != null;
      if (scheduleChanged || (authChanged && matchdayAffected)) {
        if (authChanged && !scheduleChanged) {
          _loadingKey = null;
        }
        if (_activeType == 'matchday' || _activeType == 'matchday_blocked') {
          _syncGeneration++;
          _displayedKey = null;
          _activeMatchdayId = null;
          _activeType = 'matchday_blocked';
          _activeTransitionType = ZoneTransitionType.none;
        }
        unawaited(_syncSchedule(fromPlaylistUpdate: scheduleChanged));
      }
    }
  }

  void _onInteractiveChanged() {
    if (!mounted) return;
    _applyAudio();
  }

  @override
  void dispose() {
    widget.onZoneAudioActiveChanged?.call(widget.zone.id, false);
    widget.interactiveController?.removeListener(_onInteractiveChanged);
    _flushActivePop();
    for (final sub in _videoCompletedSubs) {
      unawaited(sub.cancel());
    }
    for (final sub in _videoErrorSubs) {
      unawaited(sub.cancel());
    }
    _tickTimer?.cancel();
    _boundaryTimer?.cancel();
    _outgoingPauseTimer?.cancel();
    _pdfPageTimer?.cancel();
    for (final p in _players) {
      unawaited(p.dispose());
    }
    super.dispose();
  }

  void _reconfigurePdfTimer() {
    final sec =
        computePdfAutoAdvanceSeconds(
          itemDurationMs: _displayedItem?.durationMs ?? 0,
          pageCount: _pdfPageCount > 0
              ? _pdfPageCount
              : (_pdfController.isReady ? _pdfController.pageCount : 0),
          infinite: _displayedItem?.infinite == true,
        ) ??
        5;
    if (_pdfPageTimer != null && sec == _pdfTimerIntervalSec) {
      return;
    }
    _pdfTimerIntervalSec = sec;
    _pdfPageTimer?.cancel();
    _pdfPageTimer = Timer.periodic(
      Duration(seconds: sec),
      (_) => _advancePdfIfIdle(),
    );
  }

  void _jumpToPdfPage(int page) {
    final target = page.clamp(1, _pdfPageCount > 0 ? _pdfPageCount : page);
    _pdfLastManualTouchAt = DateTime.now();
    widget.interactiveController?.touchActivity(
      zoneId: widget.zone.id,
      eventType: 'pdf_page',
    );
    if (mounted) {
      setState(() => _pdfCurrentPage = target);
    }
    if (_pdfController.isReady) {
      unawaited(_pdfController.goToPage(pageNumber: target));
    }
  }

  void _advancePdfIfIdle() {
    if (_activeType != 'pdf' || _activeInteractive || !_pdfController.isReady) {
      return;
    }
    if (_pdfLastManualTouchAt != null &&
        DateTime.now().difference(_pdfLastManualTouchAt!) <
            const Duration(seconds: 15)) {
      return;
    }
    final total = _pdfController.pageCount;
    if (total <= 1) return;
    final current = _pdfController.pageNumber ?? _pdfCurrentPage;
    final next = current >= total ? 1 : current + 1;
    if (mounted) {
      setState(() => _pdfCurrentPage = next);
    }
    unawaited(_pdfController.goToPage(pageNumber: next));
  }

  double _computeTargetVolume({
    required String type,
    required bool? itemAudioOverride,
  }) {
    return computeEffectiveZoneAudioVolume(
      itemType: type,
      itemAudioOverride: itemAudioOverride,
      zoneAudioEnabled: widget.zone.audioEnabled,
      zoneVolume: widget.zone.volume,
      masterVolume: widget.masterVolume,
      interactiveMutedOverride: widget.interactiveController?.muteOverrideFor(
        widget.zone.id,
      ),
      interactiveVolumeOverride: widget.interactiveController
          ?.volumeOverrideFor(widget.zone.id),
    );
  }

  void _applyAudio() {
    if (_players.isEmpty) {
      widget.onZoneAudioActiveChanged?.call(widget.zone.id, false);
      return;
    }
    final vol = _computeTargetVolume(
      type: _activeType,
      itemAudioOverride: _activeItemAudioOverride,
    );
    widget.onZoneAudioActiveChanged?.call(
      widget.zone.id,
      _activeType == 'video' && vol > 0.0,
    );

    for (var i = 0; i < _players.length; i++) {
      unawaited(_players[i].setVolume(i == _activeVideoSlot ? vol : 0.0));
    }
  }

  void _applyMpvChromaFallback(Player player, ChromaKeySpec? ck) {
    if (ui.ImageFilter.isShaderFilterSupported) return;
    try {
      if (ck != null && ck.enabled) {
        final c = ck.parsedColor;
        final hex =
            '0x${((c.r * 255).round()).toRadixString(16).padLeft(2, '0')}${((c.g * 255).round()).toRadixString(16).padLeft(2, '0')}${((c.b * 255).round()).toRadixString(16).padLeft(2, '0')}';
        final sim = ck.tolerance.clamp(0.01, 0.99).toStringAsFixed(2);
        final blend = ck.softness.clamp(0.0, 0.5).toStringAsFixed(2);
        unawaited(
          (player.platform as dynamic).setProperty(
            'vf',
            'lavfi=[format=rgba,colorkey=$hex:$sim:$blend]',
          ),
        );
      } else {
        unawaited((player.platform as dynamic).setProperty('vf', ''));
      }
    } catch (_) {}
  }

  void _fireDoohBeacons(AssetSpec asset) {
    final targets = <String>{
      for (final u in asset.impressionUrls)
        if (u.trim().isNotEmpty) u.trim(),
      if (asset.nurl != null && asset.nurl!.trim().isNotEmpty)
        asset.nurl!.trim(),
    };
    if (targets.isEmpty) return;
    for (final raw in targets) {
      final uri = Uri.tryParse(raw);
      if (uri == null || (uri.scheme != 'http' && uri.scheme != 'https')) {
        continue;
      }
      if (widget.onBeaconUrl != null) {
        unawaited(widget.onBeaconUrl!(uri).catchError((_) {}));
      } else {
        unawaited(
          http
              .get(uri)
              .timeout(const Duration(seconds: 4))
              .then((_) {})
              .catchError((_) {}),
        );
      }
    }
  }

  void _flushActivePop() {
    if (widget.popRecorder == null ||
        _itemStartedAt == null ||
        _activeMediaId == null) {
      return;
    }
    final ended = DateTime.now().toUtc();
    final playedMs = ended.difference(_itemStartedAt!).inMilliseconds;
    if (playedMs < 200) return;
    widget.popRecorder!.recordProofOfPlay(
      ProofOfPlayEntry(
        deviceId: widget.deviceId,
        zoneId: widget.zone.id,
        mediaId: _activeMediaId!,
        filename: _activeFilename,
        startedAtUtc: _itemStartedAt!.toIso8601String(),
        endedAtUtc: ended.toIso8601String(),
        playedMs: playedMs,
      ),
    );
  }

  void _scheduleExactSyncBoundary(
    DateTime now,
    PlaylistSpec pl,
    List<PlaylistItemSpec> activeItems,
  ) {
    _boundaryTimer?.cancel();
    _boundaryTimer = null;
    if (!pl.syncEnabled || activeItems.length <= 1) return;

    final firstInfIdx = activeItems.indexWhere((it) => it.infinite);
    if (firstInfIdx >= 0) {
      var prefixMs = 0;
      for (var i = 0; i < firstInfIdx; i++) {
        prefixMs += activeItems[i].durationMs > 0
            ? activeItems[i].durationMs
            : 10000;
      }
      final elapsed = now.millisecondsSinceEpoch - pl.epochAnchorMs;
      if (firstInfIdx == 0 || elapsed < 0 || elapsed >= prefixMs) {
        return;
      }
      var cursor = 0;
      for (var i = 0; i < firstInfIdx; i++) {
        final dur = activeItems[i].durationMs > 0
            ? activeItems[i].durationMs
            : 10000;
        if (elapsed < cursor + dur) {
          final delayMs = ((cursor + dur) - elapsed).clamp(16, 60000) + 5;
          _boundaryTimer = Timer(Duration(milliseconds: delayMs), () {
            _boundaryTimer = null;
            if (mounted) unawaited(_syncSchedule());
          });
          return;
        }
        cursor += dur;
      }
      return;
    }

    final syncItems = activeItems
        .map(
          (it) => SyncItem(
            id: it.id,
            durationMs: it.durationMs > 0 ? it.durationMs : 10000,
          ),
        )
        .toList();
    final syncState = DeterministicSyncEngine.computePlaybackState(
      nowUtcMs: now.millisecondsSinceEpoch,
      epochAnchorMs: pl.epochAnchorMs,
      items: syncItems,
    );
    final delayMs = syncState.remainingMs.clamp(16, 60000) + 5;
    _boundaryTimer = Timer(Duration(milliseconds: delayMs), () {
      _boundaryTimer = null;
      if (mounted) unawaited(_syncSchedule());
    });
  }

  Future<void> _syncSchedule({bool fromPlaylistUpdate = false}) async {
    final now = DateTime.fromMillisecondsSinceEpoch(
      widget.clock.nowUtcMs(),
      isUtc: true,
    );
    final decision = PlaybackPriorityEngine.resolveZonePlayback(
      nowUtc: now,
      zoneId: widget.zone.id,
      overrides: widget.zoneOverrides,
      basePlaylist: widget.playlist,
      assetsById: widget.assetsById,
    );

    if (decision.priority == PlaybackPriorityEngine.priorityFallback) {
      _syncGeneration++;
      _boundaryTimer?.cancel();
      _boundaryTimer = null;
      _outgoingPauseTimer?.cancel();
      _outgoingPauseTimer = null;
      for (final p in _players) {
        unawaited(p.setVolume(0.0));
        unawaited(p.pause());
      }
      _flushActivePop();
      _itemStartedAt = null;
      final hasAssignedItems =
          widget.playlist != null && widget.playlist!.items.isNotEmpty;
      if (hasAssignedItems) {
        if (mounted &&
            (_activeType != 'fallback' || _displayedKey != 'fallback:empty')) {
          setState(() {
            _loadingKey = null;
            _activeType = 'fallback';
            _displayedKey = 'fallback:empty';
            _displayedItem = null;
            _activeAsset = null;
            _verifiedFile = null;
            _activeOverride = null;
            _activeMediaId = null;
            _activeUrl = null;
            _activeMatchdayId = null;
            _activeDataSourceId = null;
            _activeWayfinderBuildingId = null;
            _activeClockConfig = null;
            _tamperNotice = null;
          });
        }
      } else if (_displayedKey != null ||
          _loadingKey != null ||
          _verifiedFile != null ||
          _activeOverride != null ||
          _tamperNotice != null) {
        if (mounted) {
          setState(() {
            _loadingKey = null;
            _displayedKey = null;
            _displayedItem = null;
            _activeAsset = null;
            _verifiedFile = null;
            _activeOverride = null;
            _activeMediaId = null;
            _activeUrl = null;
            _activeMatchdayId = null;
            _activeDataSourceId = null;
            _activeWayfinderBuildingId = null;
            _activeClockConfig = null;
            _tamperNotice = null;
          });
        }
      }
      return;
    }

    String itemKey;
    String? mediaId;
    String type;
    String? url;
    String? matchdayId;
    String? dataSourceId;
    String widgetLayout = 'table';
    String widgetTitle = '';
    String? wayfinderBuildingId;
    ZoneOverrideSpec? activeOverride;
    PlaylistItemSpec? resolvedItem;
    bool interactive = widget.zone.interactive;
    var seekMs = decision.seekOffsetMs;

    if (decision.override != null) {
      _boundaryTimer?.cancel();
      _boundaryTimer = null;
      final ov = decision.override!;
      activeOverride = ov;
      itemKey = 'ov:${ov.id}';
      mediaId = ov.mediaId;
      type = ov.type;
      url = ov.url;
      if (isMatchdayEndpointReference(url)) {
        type = 'matchday_blocked';
        url = null;
        interactive = false;
      }
    } else {
      final pl = widget.playlist!;
      final activeItems =
          pl.items
              .where(
                (it) => PlaybackPriorityEngine.isPlaylistItemActive(
                  now,
                  it,
                  assetsById: widget.assetsById,
                ),
              )
              .toList()
            ..sort((a, b) => a.order.compareTo(b.order));
      if (activeItems.isEmpty) {
        _boundaryTimer?.cancel();
        _boundaryTimer = null;
        if (mounted &&
            (_activeType != 'fallback' || _displayedKey != 'fallback:empty')) {
          setState(() {
            _activeType = 'fallback';
            _displayedKey = 'fallback:empty';
            _verifiedFile = null;
          });
        }
        return;
      }

      PlaylistItemSpec item;
      if (pl.syncEnabled) {
        item = decision.playlistItem ?? activeItems.first;
      } else {
        _boundaryTimer?.cancel();
        _boundaryTimer = null;
        _localLoopIndex = _localLoopIndex % activeItems.length;
        _localItemStartedAt ??= now;
        item = activeItems[_localLoopIndex];
        if (!item.infinite) {
          final durMs = item.durationMs > 0 ? item.durationMs : 10000;
          if (activeItems.length > 1 &&
              now.difference(_localItemStartedAt!).inMilliseconds >= durMs) {
            _localLoopIndex = (_localLoopIndex + 1) % activeItems.length;
            _localItemStartedAt = now;
            item = activeItems[_localLoopIndex];
          }
        }
      }

      if (item.mediaId != null && _quarantinedMediaIds.contains(item.mediaId)) {
        final replacement = activeItems.cast<PlaylistItemSpec?>().firstWhere(
          (cand) =>
              cand != null &&
              (cand.mediaId == null ||
                  !_quarantinedMediaIds.contains(cand.mediaId)),
          orElse: () => null,
        );
        if (replacement != null) {
          item = replacement;
        }
      }
      resolvedItem = item;
      final infSuffix = item.infinite ? ':inf' : '';
      itemKey = item.type == 'databound'
          ? 'pl:${pl.id}:${item.id}:${item.dataSourceId ?? ''}:${item.widgetLayout}:${item.durationMs}$infSuffix'
          : item.type == 'wayfinder'
          ? 'pl:${pl.id}:${item.id}:${item.wayfinderBuildingId ?? ''}:${item.durationMs}$infSuffix'
          : item.type == 'clock'
          ? 'pl:${pl.id}:${item.id}:${item.clockConfig?.mode ?? 'analog'}:${item.clockConfig?.style ?? 'classic'}:${item.clockConfig?.timezone ?? 'local'}:${item.durationMs}$infSuffix'
          : 'pl:${pl.id}:${item.id}:${item.mediaId ?? item.url ?? ''}:${item.durationMs}$infSuffix';
      mediaId = item.mediaId;
      type = item.type;
      url = item.url;
      dataSourceId = item.dataSourceId;
      widgetLayout = item.widgetLayout;
      widgetTitle = item.widgetTitle ?? '';
      wayfinderBuildingId = item.wayfinderBuildingId;
      interactive = item.interactiveOverride ?? widget.zone.interactive;

      final candidateMatchdayId = matchdayIdFromVerifiedPlaylistItem(
        type: type,
        mediaId: mediaId,
        url: url,
      );
      if (candidateMatchdayId != null) {
        type = 'matchday';
        matchdayId = candidateMatchdayId;
        url = null;
        interactive = false;
      } else if (isMatchdayEndpointReference(url)) {
        type = 'matchday_blocked';
        url = null;
        interactive = false;
      }

      if (pl.syncEnabled &&
          ((_displayedKey != itemKey &&
                  !(_displayedKey?.startsWith('$itemKey:plugin:') ?? false)) ||
              _boundaryTimer == null ||
              !_boundaryTimer!.isActive)) {
        _scheduleExactSyncBoundary(now, pl, activeItems);
      }
    }

    if (type == 'web' && (url == null || url.isEmpty) && mediaId != null) {
      final asset = widget.assetsById[mediaId];
      if (asset != null) {
        if (asset.mimeType == 'application/vnd.whysignage.html5+zip') {
          url = '/api/v1/device/html5/${asset.id}/index.html';
        } else if (asset.downloadPath.isNotEmpty &&
            !asset.downloadPath.contains('/blobs/')) {
          url = asset.downloadPath;
        }
      }
      if (isMatchdayEndpointReference(url)) {
        type = 'matchday_blocked';
        url = null;
        interactive = false;
      }
    }

    // A widget's URL and playlist ID can remain constant after config or package
    // changes. Include its signed asset metadata in the playback identity.
    String? pluginRevision;
    final activePluginRef = type == 'web'
        ? parseDevicePluginAssetUrl(url)
        : null;
    if (activePluginRef != null) {
      final prefix = 'plugin-asset:${activePluginRef.pluginId}:';
      final tag = 'plugin:${activePluginRef.pluginId}';
      final matching = widget.assetsById.values.where(
        (a) => a.id.startsWith(prefix) || a.tags.contains(tag),
      );
      if (matching.isEmpty) {
        LocalHtml5BundleServer.instance.forgetPluginWidget(
          activePluginRef.pluginId,
        );
      }
      pluginRevision = pluginWidgetRevision(
        matching.map(
          (a) => jsonEncode([a.id, a.sha256Hash, a.pluginWidgetContext]),
        ),
      );
      itemKey = '$itemKey:plugin:$pluginRevision';
    } else if (type == 'matchday') {
      const prefix = 'plugin-asset:$kMatchdayPluginId:';
      const tag = 'plugin:$kMatchdayPluginId';
      final matching = widget.assetsById.values.where(
        (a) => a.id.startsWith(prefix) || a.tags.contains(tag),
      );
      if (matching.isNotEmpty) {
        pluginRevision = pluginWidgetRevision(
          matching.map(
            (a) => jsonEncode([a.id, a.sha256Hash, a.pluginWidgetContext]),
          ),
        );
        itemKey = '$itemKey:plugin:$pluginRevision';
      }
    }

    if (_displayedKey == itemKey) {
      if (fromPlaylistUpdate && resolvedItem != null) {
        final editedTransition = resolveTransitionBetween(
          playlist: widget.playlist,
          previousItem: resolvedItem,
          nextItem: resolvedItem,
        );
        _displayedItem = resolvedItem;
        _activeItemAudioOverride = resolvedItem.audioEnabled;
        _applyAudio();
        if (mounted &&
            (_activeTransitionType != editedTransition.type ||
                _activeTransitionDirection != editedTransition.direction)) {
          setState(() {
            _activeTransitionType = editedTransition.type;
            _activeTransitionDirection = editedTransition.direction;
          });
        }
      } else if (resolvedItem != null &&
          (_displayedItem?.transition != resolvedItem.transition ||
              _displayedItem?.transitionDirection !=
                  resolvedItem.transitionDirection ||
              _displayedItem?.transitionOverride !=
                  resolvedItem.transitionOverride ||
              _activeItemAudioOverride != resolvedItem.audioEnabled)) {
        _displayedItem = resolvedItem;
        _activeItemAudioOverride = resolvedItem.audioEnabled;
        _applyAudio();
      }

      // Ongoing deterministic video drift speed correction (skip seek/rate on live streams)
      final pl = widget.playlist;
      if (pl != null &&
          pl.syncEnabled &&
          _displayedItem?.infinite != true &&
          _activeType == 'video' &&
          _players.isNotEmpty) {
        final activePlayer = _players[_activeVideoSlot];
        final actualMs = activePlayer.state.position.inMilliseconds;
        final drift = (seekMs - actualMs).abs();
        if (drift > 1500) {
          await activePlayer.seek(Duration(milliseconds: seekMs));
          await activePlayer.setRate(1.0);
        } else {
          final rate = DeterministicSyncEngine.computePlaybackRate(
            actualOffsetMs: actualMs,
            expectedOffsetMs: seekMs,
          );
          await activePlayer.setRate(rate);
        }
      }
      // K+1 pre-buffering even when the active zone is currently showing image/web/pdf
      final standbyPlayer = _players.length > 1
          ? _players[1 - _activeVideoSlot]
          : null;
      if (pl != null &&
          pl.syncEnabled &&
          _displayedItem?.infinite != true &&
          standbyPlayer != null &&
          pl.items.length > 1) {
        final orderedItems =
            [...pl.items]
                .where(
                  (it) => PlaybackPriorityEngine.isPlaylistItemActive(
                    now,
                    it,
                    assetsById: widget.assetsById,
                  ),
                )
                .toList()
              ..sort((a, b) => a.order.compareTo(b.order));
        if (orderedItems.length > 1) {
          final syncItems = orderedItems
              .map(
                (e) => SyncItem(
                  id: e.id,
                  durationMs: e.durationMs > 0 ? e.durationMs : 10000,
                ),
              )
              .toList();
          final syncState = DeterministicSyncEngine.computePlaybackState(
            nowUtcMs: now.millisecondsSinceEpoch,
            epochAnchorMs: pl.epochAnchorMs,
            items: syncItems,
          );
          if (syncState.shouldPrebuffer) {
            final nextItem = orderedItems[syncState.nextItemIndex];
            final nextInfSuffix = nextItem.infinite ? ':inf' : '';
            final nextKey =
                'pl:${pl.id}:${nextItem.id}:${nextItem.mediaId ?? nextItem.url ?? ''}:${nextItem.durationMs}$nextInfSuffix';
            if (_prebufferedKey != nextKey &&
                _prebufferInFlightKey != nextKey &&
                (nextItem.type == 'video' ||
                    nextItem.type == 'stream' ||
                    nextItem.type == 'audio')) {
              _prebufferInFlightKey = nextKey;
              final standbySlot = 1 - _activeVideoSlot;
              unawaited(() async {
                try {
                  final nextTarget = await resolvePrebufferMediaTarget(
                    nextItem: nextItem,
                    assetsById: widget.assetsById,
                    gate: widget.gate,
                    signedEnvelope: widget.signedEnvelope,
                    pinnedServerPubKey: widget.pinnedServerPubKey,
                    manifestTrust: widget.manifestTrust,
                  );
                  if (!mounted || nextTarget == null || nextTarget.isEmpty) {
                    return;
                  }
                  if (standbySlot == _activeVideoSlot ||
                      standbySlot >= _players.length) {
                    return;
                  }
                  await standbyPlayer.setVolume(0.0);
                  await standbyPlayer.open(Media(nextTarget), play: false);
                  if (!mounted || standbySlot == _activeVideoSlot) {
                    return;
                  }
                  _prebufferedKey = nextKey;
                  _prebufferedSlot = standbySlot;
                  _prebufferedTarget = nextTarget;
                } finally {
                  if (_prebufferInFlightKey == nextKey) {
                    _prebufferInFlightKey = null;
                  }
                }
              }());
            }
          }
        }
      }
      return;
    }

    if (_loadingKey == itemKey && !fromPlaylistUpdate) {
      return;
    }

    final gen = ++_syncGeneration;
    _loadingKey = itemKey;
    if (Platform.isAndroid && type == 'video' && _displayedKey == null) {
      // The first schedule may resolve after the first widget build.
      if (!_openingFirstVideo) setState(() => _openingFirstVideo = true);
    }
    final previousDisplayedItem = _displayedItem;
    final resolvedTransition = previousDisplayedItem == null
        ? (type: ZoneTransitionType.none, direction: TransitionDirection.left)
        : resolveTransitionBetween(
            playlist: widget.playlist,
            previousItem: previousDisplayedItem,
            nextItem: resolvedItem,
          );

    final previousType = _activeType;
    final previousSlot = _activeVideoSlot;

    _flushActivePop();
    _itemStartedAt = null;
    _activeMediaId = null;
    _activeFilename = '';

    File? resolvedFile;
    String? tamperErr;
    final asset = (mediaId != null && mediaId.isNotEmpty)
        ? widget.assetsById[mediaId]
        : null;

    if (asset != null) {
      if (widget.gate != null &&
          widget.signedEnvelope != null &&
          widget.pinnedServerPubKey != null) {
        try {
          resolvedFile = await widget.gate!.verifyAndPrepare(
            envelope: widget.signedEnvelope!,
            pinnedServerPubKey: widget.pinnedServerPubKey!,
            manifestTrust: widget.manifestTrust,
            asset: asset,
          );
        } on TamperDetectedException catch (e) {
          _quarantinedMediaIds.add(asset.id);
          widget.onTamperDetected?.call(e.event, asset);
          final hasAlternative =
              widget.playlist != null &&
              widget.playlist!.items.any(
                (it) =>
                    it.mediaId == null ||
                    !_quarantinedMediaIds.contains(it.mediaId),
              );
          if (hasAlternative) {
            _loadingKey = null;
            if (mounted && gen == _syncGeneration) {
              unawaited(_syncSchedule());
            }
            return;
          }
          tamperErr =
              'Integrità bloccata (TAMPER_DETECTED): ${e.event.assetId}';
          resolvedFile = null;
        } catch (_) {
          resolvedFile = null;
        }
      }
    }

    if (!mounted || gen != _syncGeneration) return;

    if (type == 'matchday' && matchdayId != null) {
      var matchdayVerified = false;
      if (widget.signedEnvelope != null &&
          widget.pinnedServerPubKey != null &&
          widget.pinnedServerPubKey!.length == 32) {
        try {
          final verifiedManifest = await SignageCrypto.verifySignedManifest(
            widget.signedEnvelope!,
            widget.pinnedServerPubKey!,
            pinnedServerPubMldsa65B64u: widget.pinnedServerPubMldsa65B64u,
            pinnedServerKeyId: widget.pinnedServerKeyId,
            minCryptoProfile: widget.minCryptoProfile,
            skipReplayCheck: true,
          );
          matchdayVerified = isMatchdayIdAuthorizedInManifest(
            verifiedManifest,
            matchdayId,
          );
        } catch (_) {
          matchdayVerified = false;
        }
      }
      if (!mounted || gen != _syncGeneration) return;
      if (!matchdayVerified) {
        type = 'matchday_blocked';
        matchdayId = null;
      }
    }

    if (type == 'web' &&
        asset != null &&
        asset.mimeType == 'application/vnd.whysignage.html5+zip') {
      if (resolvedFile != null) {
        try {
          url = await LocalHtml5BundleServer.instance.prepareBundleUrl(
            resolvedFile,
            asset.sha256Hash,
          );
        } catch (_) {
          // Fall back to authenticated server URL if offline zip unpack fails
        }
      } else if (url == null || url.isEmpty) {
        url = '/api/v1/device/html5/${asset.id}/index.html';
      }
    }

    var preparedPluginCache = false;
    if (type == 'web' && url != null) {
      final pluginRef = parseDevicePluginAssetUrl(url);
      if (pluginRef != null &&
          widget.gate != null &&
          widget.signedEnvelope != null &&
          widget.pinnedServerPubKey != null) {
        final idPrefix = 'plugin-asset:${pluginRef.pluginId}:';
        final pluginTag = 'plugin:${pluginRef.pluginId}';
        final matchingAssets = widget.assetsById.values.where(
          (a) => a.id.startsWith(idPrefix) || a.tags.contains(pluginTag),
        );
        final verifiedFiles = <String, File>{};
        Map<String, dynamic>? verifiedContext;
        for (final pAsset in matchingAssets) {
          try {
            final f = await widget.gate!.verifyAndPrepare(
              envelope: widget.signedEnvelope!,
              pinnedServerPubKey: widget.pinnedServerPubKey!,
              manifestTrust: widget.manifestTrust,
              pinnedServerPubMldsa65B64u: widget.pinnedServerPubMldsa65B64u,
              pinnedServerKeyId: widget.pinnedServerKeyId,
              minCryptoProfile: widget.minCryptoProfile,
              asset: pAsset,
            );
            final rel = pAsset.filename
                .replaceAll('\\', '/')
                .replaceFirst(RegExp(r'^/+'), '');
            if (rel.isNotEmpty) {
              verifiedFiles[rel] = f;
              if (rel == pluginRef.entrypoint) {
                verifiedContext = pAsset.pluginWidgetContext;
              }
            }
          } on TamperDetectedException catch (e) {
            widget.onTamperDetected?.call(e.event, pAsset);
            tamperErr =
                'Integrità bloccata (TAMPER_DETECTED): ${e.event.assetId}';
            break;
          } catch (_) {
            // Skip missing offline cache file; fallback to direct/authenticated endpoint if online
          }
        }
        if (tamperErr == null &&
            verifiedFiles.containsKey(pluginRef.entrypoint)) {
          try {
            url = await LocalHtml5BundleServer.instance.preparePluginWidgetUrl(
              pluginRef.pluginId,
              pluginRef.entrypoint,
              verifiedFiles,
              verifiedContext: verifiedContext,
              originalUri: Uri.tryParse(url),
              revision: pluginRevision,
            );
            preparedPluginCache = true;
          } catch (_) {
            // Fall back to authenticated endpoint if offline preparation fails
          }
        }
      }
    }

    if (!preparedPluginCache && pluginRevision != null && url != null) {
      final original = Uri.tryParse(url);
      if (original != null) {
        url = localPluginWidgetUri(
          original,
          original,
          pluginRevision,
        ).toString();
      }
    }
    if (type == 'web' && url != null && url.startsWith('/api/v1/device/')) {
      url = await LocalHtml5BundleServer.instance.resolveSignedProxyUrl(url);
    }

    final isWhepStream =
        type == 'stream' &&
        url != null &&
        LocalHtml5BundleServer.isWhepStreamUrl(url);
    if (isWhepStream) {
      url = await LocalHtml5BundleServer.instance.buildWhepPlayerUrl(url);
    }

    if (!mounted || gen != _syncGeneration) return;

    final isNextVideoLike =
        type == 'video' ||
        (type == 'stream' && !isWhepStream) ||
        type == 'audio';
    final wasVideoLike =
        previousType == 'video' ||
        previousType == 'stream' ||
        previousType == 'audio';
    final nextSlot = (_players.length > 1 && isNextVideoLike)
        ? (_prebufferedKey == itemKey && _prebufferedSlot >= 0
              ? _prebufferedSlot
              : (wasVideoLike ? (1 - previousSlot) : previousSlot))
        : previousSlot;

    final animMs = zoneTransitionDuration(resolvedTransition.type)
        .inMilliseconds;
    _outgoingPauseTimer?.cancel();
    if (_players.isNotEmpty && wasVideoLike) {
      // Mute outgoing video slot immediately while keeping its frame visible for the cross-transition
      unawaited(_players[previousSlot].setVolume(0.0));
      if (!isNextVideoLike || nextSlot != previousSlot) {
        _outgoingPauseTimer = Timer(Duration(milliseconds: animMs + 150), () {
          if (mounted && _players.isNotEmpty) {
            unawaited(_players[previousSlot].pause());
          }
        });
      }
    }

    if (isNextVideoLike && _players.isNotEmpty) {
      final targetPlayer = _players[nextSlot];
      final mediaTarget = resolvedFile?.path ?? url;
      final alreadyPrebuffered =
          _prebufferedKey == itemKey &&
          _prebufferedSlot == nextSlot &&
          _prebufferedTarget == mediaTarget;
      _prebufferedKey = null;
      _prebufferedSlot = -1;
      _prebufferedTarget = null;
      if (mediaTarget != null && mediaTarget.isNotEmpty) {
        final incomingVol = _computeTargetVolume(
          type: type,
          itemAudioOverride: resolvedItem?.audioEnabled,
        );
        await targetPlayer.setVolume(incomingVol);
        _applyMpvChromaFallback(targetPlayer, asset?.chromaKey);
        if (alreadyPrebuffered) {
          if (type == 'video' && seekMs > 250) {
            await targetPlayer.seek(Duration(milliseconds: seekMs));
          }
          await targetPlayer.play();
        } else {
          await targetPlayer.open(Media(mediaTarget), play: true);
          if (!mounted || gen != _syncGeneration) return;
          // A fresh local open starts at zero. Avoid flushing its decoder.
          if (type == 'video' && (seekMs > 250 || !Platform.isAndroid ||
              previousDisplayedItem != null || resolvedFile == null)) {
            await targetPlayer.seek(
              Duration(milliseconds: seekMs > 250 ? seekMs : 0),
            );
          }
        }
        if (type != 'audio' && (targetPlayer.state.width ?? 0) <= 0) {
          try {
            await targetPlayer.stream.width
                .firstWhere((w) => w != null && w > 0)
                .timeout(const Duration(milliseconds: 250));
          } catch (_) {}
        }
      }
    }

    if (!mounted || gen != _syncGeneration) return;
    if (_openingFirstVideo && type == 'video' && tamperErr == null &&
        _videoControllers.length > nextSlot && resolvedFile != null) {
      // Attach the texture immediately. Remove the cover on first frame,
      // with a bounded fallback for Android decoders without a callback.
      unawaited(_revealFirstVideo(_videoControllers[nextSlot], gen));
    } else {
      _openingFirstVideo = false;
    }
    _itemStartedAt = tamperErr == null ? DateTime.now().toUtc() : null;
    _activeMediaId = tamperErr == null ? mediaId : null;
    _activeFilename = tamperErr == null ? (asset?.filename ?? '') : '';
    if (tamperErr == null && asset != null) {
      _fireDoohBeacons(asset);
    }
    setState(() {
      _loadingKey = null;
      _displayedKey = itemKey;
      _verifiedFile = resolvedFile;
      _tamperNotice = tamperErr;
      _activeType = type;
      _displayedItem = resolvedItem;
      _activeAsset = asset;
      _activeItemAudioOverride = resolvedItem?.audioEnabled;
      _activeTransitionType = resolvedTransition.type;
      _activeTransitionDirection = resolvedTransition.direction;
      _activeUrl = url;
      _activeMatchdayId = tamperErr == null ? matchdayId : null;
      _activeDataSourceId = dataSourceId;
      _activeWidgetLayout = widgetLayout;
      _activeWidgetTitle = widgetTitle;
      _activeWayfinderBuildingId = wayfinderBuildingId;
      _activeClockConfig = resolvedItem?.clockConfig;
      _activeOverride = activeOverride;
      _activeInteractive = interactive;
      _activeVideoSlot = nextSlot;
    });
    _applyAudio();
  }

  BoxFit _resolveBoxFit() {
    final fitMode =
        (widget.zone.hasExplicitFit
                ? widget.zone.fit
                : (widget.inheritedFit ?? widget.zone.fit))
            .trim()
            .toLowerCase();
    switch (fitMode) {
      case 'contain':
        return BoxFit.contain;
      case 'fill':
        return BoxFit.fill;
      case 'cover':
      default:
        return BoxFit.cover;
    }
  }

  Color _resolveZoneBackground() {
    final explicitBg = (widget.zone.background ?? '').trim();
    final raw = explicitBg.isNotEmpty
        ? explicitBg
        : (widget.inheritedBackground ?? '').trim();
    if (raw.isEmpty || raw.toLowerCase() == 'transparent') {
      return Colors.transparent;
    }
    var clean = raw.replaceFirst('#', '');
    if (clean.length == 6) {
      clean = 'FF$clean';
    }
    final parsed = int.tryParse(clean, radix: 16);
    if (parsed == null) return Colors.transparent;
    return Color(parsed);
  }

  Widget _buildActiveChild(BoxFit boxFit) {
    final pl = widget.playlist;
    final hasOverrides = widget.zoneOverrides.isNotEmpty;
    if ((pl == null || pl.items.isEmpty) &&
        !hasOverrides &&
        _displayedKey == null) {
      return const SizedBox.shrink();
    }

    if (_tamperNotice != null) {
      return _ZonePlaceholder(
        title: 'Contenuto in Quarantena',
        subtitle: _tamperNotice!,
        isWarning: true,
      );
    }

    if (_displayedKey == null) {
      return _openingFirstVideo ? _openingSurface() : const SizedBox.shrink();
    }

    switch (_activeType) {
      case 'stream':
        if (_activeUrl != null &&
            _activeUrl!.contains('/__whysignage_whep.html')) {
          return SignageWebView(
            url: _activeUrl!,
            baseUrl: widget.pwaBaseUrl,
            zoneId: widget.zone.id,
            interactive: false,
            allowedActions: const [],
            onWebError: widget.onWebError,
          );
        }
        continue videoCase;
      videoCase:
      case 'video':
        final controller = _videoControllers.length > _activeVideoSlot
            ? _videoControllers[_activeVideoSlot]
            : null;
        final videoWidget = controller != null
            ? Video(
                key: ValueKey(
                  'video-slot-$_activeVideoSlot-${_displayedKey ?? ''}',
                ),
                controller: controller,
                resumeUponEnteringForegroundMode: Platform.isAndroid,
                fit: boxFit,
                fill: Colors.transparent,
                controls: NoVideoControls,
              )
            : _ZonePlaceholder(
                title: widget.zone.name,
                subtitle: 'Video: ${_displayedKey ?? ''}',
              );
        return ChromaKeyFilter(
          chromaKey: _activeAsset?.chromaKey,
          fit: boxFit,
          child: Platform.isAndroid
              ? Stack(
                  fit: StackFit.expand,
                  children: [
                    videoWidget,
                    IgnorePointer(
                      child: AnimatedSwitcher(
                        duration: const Duration(milliseconds: 280),
                        switchOutCurve: Curves.easeInCubic,
                        layoutBuilder: (current, previous) => Stack(
                          fit: StackFit.expand,
                          children: [...previous, ?current],
                        ),
                        child: _openingFirstVideo ? _openingSurface() : null,
                      ),
                    ),
                  ],
                )
              : videoWidget,
        );
      case 'image':
        Widget imgContent;
        if (_verifiedFile != null) {
          final isSvg = ZonePlayer.isSvgMedia(
            mimeType: _activeAsset?.mimeType,
            filename: _activeFilename.isNotEmpty
                ? _activeFilename
                : _activeAsset?.filename,
            filePath: _verifiedFile!.path,
          );
          if (isSvg) {
            imgContent = SvgPicture.file(_verifiedFile!, fit: boxFit);
          } else {
            imgContent = Image.file(_verifiedFile!, fit: boxFit);
          }
        } else {
          imgContent = _ZonePlaceholder(
            title: widget.zone.name,
            subtitle: 'In attesa di cache media',
          );
        }
        return ChromaKeyFilter(
          chromaKey: _activeAsset?.chromaKey,
          imageFile: _verifiedFile,
          fit: boxFit,
          child: imgContent,
        );
      case 'audio':
        return widget.zone.w <= 0.05
            ? const SizedBox.shrink()
            : _ZonePlaceholder(
                title: widget.zone.name,
                subtitle:
                    'Audio: ${_activeFilename.isNotEmpty ? _activeFilename : (_displayedKey ?? '')}',
              );
      case 'pdf':
        if (_verifiedFile == null) {
          return _ZonePlaceholder(
            title: widget.zone.name,
            subtitle: AppLocalizations(widget.locale)
                .tr('pdf_waiting_download'),
          );
        }
        final viewer = PdfViewer.file(
          _verifiedFile!.path,
          key: ValueKey('pdf-${_displayedKey ?? ''}'),
          controller: _pdfController,
          params: PdfViewerParams(
            onViewerReady: (document, controller) {
              if (!mounted) return;
              setState(() {
                _pdfPageCount = document.pages.length;
                _pdfCurrentPage = controller.pageNumber ?? 1;
                _pdfLastManualTouchAt = null;
              });
              _reconfigurePdfTimer();
            },
            onPageChanged: (pageNumber) {
              if (!mounted || pageNumber == null) return;
              setState(() => _pdfCurrentPage = pageNumber);
            },
          ),
        );
        if (_activeInteractive && _pdfPageCount > 1) {
          return Stack(
            children: [
              Positioned.fill(child: viewer),
              Positioned(
                left: 0,
                right: 0,
                bottom: 16,
                child: Center(
                  child: PdfControlsOverlay(
                    currentPage: _pdfCurrentPage.clamp(1, _pdfPageCount),
                    pageCount: _pdfPageCount,
                    onPrev: _jumpToPdfPage,
                    onNext: _jumpToPdfPage,
                  ),
                ),
              ),
            ],
          );
        }
        return viewer;
      case 'matchday':
        final gameId = _activeMatchdayId;
        if (gameId == null || !isValidMatchdayId(gameId)) {
          return const ColoredBox(
            color: Color(0xFF0A111F),
            child: Center(
              child: Padding(
                padding: EdgeInsets.all(16),
                child: Text(
                  kMatchdayUnavailableStatus,
                  textAlign: TextAlign.center,
                  style: TextStyle(color: Color(0xFFA9B5CA), fontSize: 16),
                ),
              ),
            ),
          );
        }
        return MatchdayDisplay(
          key: ValueKey('matchday-${_displayedKey ?? gameId}'),
          gameId: gameId,
          client: widget.matchdayClient,
          onWebError: widget.onWebError,
        );
      case 'matchday_blocked':
        return const ColoredBox(
          color: Color(0xFF0A111F),
          child: Center(
            child: Padding(
              padding: EdgeInsets.all(16),
              child: Text(
                kMatchdayUnavailableStatus,
                textAlign: TextAlign.center,
                style: TextStyle(color: Color(0xFFA9B5CA), fontSize: 16),
              ),
            ),
          ),
        );
      case 'web':
        final effectiveAllowed = SignageWebView.resolveEffectiveAllowedActions(
          zoneAllowedActions: widget.zone.allowedActions,
          itemRawUrl: _displayedItem?.url ?? _activeOverride?.url,
          activeUrl: _activeUrl,
        );
        return SignageWebView(
          url: _activeUrl ?? 'about:blank',
          baseUrl: widget.pwaBaseUrl,
          zoneId: widget.zone.id,
          interactive: _activeInteractive,
          allowedActions: effectiveAllowed,
          sessionResetVersion:
              widget.interactiveController?.sessionResetVersion ?? 0,
          onBridgeRequest: widget.onBridgeRequest != null
              ? (action, params) {
                  if (action == 'ai.getTelemetry' ||
                      action == 'ai.voice.recordStart' ||
                      action == 'ai.voice.recordStop' ||
                      action == 'ai.voice.ask' ||
                      action == 'sensors.getState' ||
                      action == 'videowall.syncStatus' ||
                      action == 'audio.getNowPlaying') {
                    return widget.onBridgeRequest!(action, params);
                  }
                  return SignageWebView.handleDefaultBridgeRequest(
                    action,
                    params,
                    zoneId: widget.zone.id,
                  );
                }
              : null,
          onWebError: widget.onWebError,
          onDeeplink: (uri) {
            widget.interactiveController?.handleDeeplink(
              uri,
              sourceZoneId: widget.zone.id,
              allowedActions: effectiveAllowed,
            );
            widget.onDeeplink?.call(uri);
          },
        );
      case 'databound':
        final ds = _activeDataSourceId != null
            ? widget.dataSourcesById[_activeDataSourceId!]
            : null;
        return DataBoundWidget(
          source: ds,
          layout: _activeWidgetLayout,
          title: _activeWidgetTitle,
          accentColor: widget.accentColor,
        );
      case 'clock':
        return ClockWidget(
          config: _activeClockConfig ?? const ClockConfigSpec(),
          clock: widget.clock,
          locale: widget.locale,
        );
      case 'wayfinder':
        final targetBldg =
            (_activeWayfinderBuildingId != null &&
                widget.wayfinderBuildingsById.containsKey(
                  _activeWayfinderBuildingId!,
                ))
            ? widget.wayfinderBuildingsById[_activeWayfinderBuildingId!]
            : (widget.wayfinderBuildingsById.isNotEmpty
                  ? widget.wayfinderBuildingsById.values.first
                  : null);
        if (targetBldg == null) {
          final l10n = AppLocalizations(widget.locale);
          return _ZonePlaceholder(
            title: l10n.tr('wayfinder_title'),
            subtitle: l10n.tr('wayfinder_waiting_sync'),
          );
        }
        final kioskNodeId =
            targetBldg.nodes
                .where((n) => n.kind == 'kiosk')
                .map((n) => n.id)
                .firstOrNull ??
            (targetBldg.nodes.isNotEmpty ? targetBldg.nodes.first.id : 'kiosk');
        return WayfinderView(
          building: targetBldg,
          kioskNodeId: kioskNodeId,
          pwaBaseUrl: widget.pwaBaseUrl,
          locale: widget.locale,
          cache: widget.gate?.cache,
          onLocaleChanged: widget.interactiveController?.setLocale,
          sessionResetVersion:
              widget.interactiveController?.sessionResetVersion ?? 0,
          onInteraction: () => widget.interactiveController?.touchActivity(
            zoneId: widget.zone.id,
            eventType: 'wayfinder_interact',
          ),
          onRouteSelected: (bldg, poi, route) {
            widget.interactiveController?.touchActivity(
              zoneId: widget.zone.id,
              contentId: '${bldg.name} → ${poi.name}',
              eventType: 'wayfinder_route',
              deeplinkUri:
                  'whysignage://wayfinder/route?building=${Uri.encodeQueryComponent(bldg.id)}&dest=${Uri.encodeQueryComponent(poi.name)}',
            );
          },
        );
      case 'emergency':
        if (_activeOverride != null) {
          return EmergencyAlertBanner(
            alertOverride: _activeOverride!,
            emergencyArrowDirection: widget.emergencyArrowDirection,
          );
        }
        return _ZonePlaceholder(
          title: 'ALLERTA EMERGENZA',
          subtitle: _activeUrl ?? 'Avviso prioritario',
          isWarning: true,
        );
      case 'fallback':
        return _ZonePlaceholder(
          title: widget.zone.name.isNotEmpty ? widget.zone.name : 'WhySignage',
          subtitle: 'Contenuto non attivo o scaduto in questa fascia oraria',
        );
      default:
        return _ZonePlaceholder(title: widget.zone.name, subtitle: _activeType);
    }
  }

  @override
  Widget build(BuildContext context) {
    final boxFit = _resolveBoxFit();
    final zoneBg = _resolveZoneBackground();
    final currentKey = ValueKey(_displayedKey ?? 'empty');

    final Widget activeChild = SizedBox.expand(
      key: currentKey,
      child: _buildActiveChild(boxFit),
    );

    final Widget transitioned =
        (_activeType == 'matchday' ||
            _activeType == 'matchday_blocked' ||
            _displayedKey == null)
        ? activeChild
        : ZoneTransitionSwitcher(
            transitionType: _activeTransitionType,
            transitionDirection: _activeTransitionDirection,
            child: activeChild,
          );

    final Widget wrapped = zoneBg == Colors.transparent
        ? transitioned
        : ColoredBox(color: zoneBg, child: transitioned);

    return LayoutBuilder(
      builder: (context, constraints) {
        return Listener(
          onPointerDown: _activeInteractive
              ? (event) {
                  final box = context.findRenderObject() as RenderBox?;
                  final sz = (box != null && box.hasSize) ? box.size : null;
                  final w = (sz != null && sz.width > 0)
                      ? sz.width
                      : (constraints.maxWidth.isFinite &&
                                constraints.maxWidth > 0
                            ? constraints.maxWidth
                            : (context.size?.width ?? 0));
                  final h = (sz != null && sz.height > 0)
                      ? sz.height
                      : (constraints.maxHeight.isFinite &&
                                constraints.maxHeight > 0
                            ? constraints.maxHeight
                            : (context.size?.height ?? 0));
                  double? xNorm;
                  double? yNorm;
                  if (w > 0 && h > 0) {
                    xNorm =
                        (widget.zone.x +
                                (event.localPosition.dx / w) * widget.zone.w)
                            .clamp(0.0, 1.0);
                    yNorm =
                        (widget.zone.y +
                                (event.localPosition.dy / h) * widget.zone.h)
                            .clamp(0.0, 1.0);
                  }
                  widget.interactiveController?.touchActivity(
                    zoneId: widget.zone.id,
                    contentId: _activeFilename.isNotEmpty
                        ? _activeFilename
                        : (_displayedKey ?? ''),
                    xNorm: xNorm,
                    yNorm: yNorm,
                  );
                }
              : null,
          child: IgnorePointer(
            ignoring: !_activeInteractive,
            child: ClipRect(child: wrapped),
          ),
        );
      },
    );
  }
}

class _ZonePlaceholder extends StatelessWidget {
  final String title;
  final String subtitle;
  final bool isWarning;

  const _ZonePlaceholder({
    required this.title,
    required this.subtitle,
    this.isWarning = false,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      color: isWarning ? const Color(0xFF450A0A) : const Color(0xFF0F172A),
      padding: const EdgeInsets.all(12),
      child: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              isWarning ? Icons.gpp_bad : Icons.play_circle_outline,
              color: isWarning
                  ? const Color(0xFFFCA5A5)
                  : const Color(0xFF818CF8),
              size: 28,
            ),
            const SizedBox(height: 6),
            Text(
              title,
              style: const TextStyle(
                color: Colors.white,
                fontWeight: FontWeight.w600,
                fontSize: 13,
              ),
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 4),
            Text(
              subtitle,
              style: const TextStyle(color: Color(0xFF94A3B8), fontSize: 11),
              textAlign: TextAlign.center,
            ),
          ],
        ),
      ),
    );
  }
}
