import 'dart:async';
import 'dart:io';

import 'package:flutter_svg/flutter_svg.dart';
import 'package:material_ui/material_ui.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';
import 'package:pdfrx/pdfrx.dart';

import '../../core/analytics/pop_recorder.dart';
import '../../core/cache/offline_cache.dart';
import '../../core/models/manifest.dart';
import '../../core/sync/deterministic_sync.dart';
import '../../core/sync/ntp_clock.dart';
import '../../core/sync/playback_priority.dart';
import 'interactive_controller.dart';
import 'signage_webview.dart';

/// Plays a single Zone with Priority 1..5 resolution, Pre-Playback Integrity Gate, independent audio, and PoP logging.
class ZonePlayer extends StatefulWidget {
  final ZoneSpec zone;
  final PlaylistSpec? playlist;
  final List<ZoneOverrideSpec> zoneOverrides;
  final Map<String, AssetSpec> assetsById;
  final SignedManifestEnvelope? signedEnvelope;
  final List<int>? pinnedServerPubKey;
  final PrePlaybackGate? gate;
  final NtpClock clock;
  final bool enableMediaKit;
  final InteractiveController? interactiveController;
  final PopRecorder? popRecorder;
  final String deviceId;
  final int masterVolume;
  final DeeplinkHandler? onDeeplink;
  final void Function(TamperEvent event, AssetSpec asset)? onTamperDetected;

  const ZonePlayer({
    super.key,
    required this.zone,
    required this.playlist,
    this.zoneOverrides = const [],
    required this.assetsById,
    required this.signedEnvelope,
    required this.pinnedServerPubKey,
    required this.gate,
    required this.clock,
    this.enableMediaKit = true,
    this.interactiveController,
    this.popRecorder,
    this.deviceId = '',
    this.masterVolume = 100,
    this.onDeeplink,
    this.onTamperDetected,
  });

  @override
  State<ZonePlayer> createState() => _ZonePlayerState();
}

class _ZonePlayerState extends State<ZonePlayer> {
  Player? _videoPlayer;
  Player? _standbyPlayer;
  VideoController? _videoController;
  final PdfViewerController _pdfController = PdfViewerController();
  Timer? _tickTimer;
  Timer? _boundaryTimer;
  Timer? _pdfPageTimer;
  StreamSubscription<bool>? _videoCompletedSub;
  int _localLoopIndex = 0;
  DateTime? _localItemStartedAt;
  File? _verifiedFile;
  String? _tamperNotice;
  String? _loadedKey;
  String? _prebufferedKey;
  String _activeType = 'image';
  String _activeTransition = 'fade';
  String? _activeUrl;
  bool _activeInteractive = false;
  DateTime? _itemStartedAt;
  String? _activeMediaId;
  String _activeFilename = '';
  final Set<String> _quarantinedMediaIds = {};

  @override
  void initState() {
    super.initState();
    if (widget.enableMediaKit) {
      try {
        _videoPlayer = Player();
        _standbyPlayer = Player();
        _videoController = VideoController(_videoPlayer!);
        _videoCompletedSub = _videoPlayer!.stream.completed.listen((done) {
          if (!done || !mounted) return;
          final pl = widget.playlist;
          if (pl == null || pl.syncEnabled || pl.items.isEmpty) return;
          if (pl.items.length > 1) {
            _localLoopIndex++;
            _localItemStartedAt = null;
            unawaited(_syncSchedule());
          } else if (_activeType == 'video' || _activeType == 'audio') {
            unawaited(_videoPlayer?.seek(Duration.zero));
            unawaited(_videoPlayer?.play());
          }
        });
      } catch (_) {
        _videoPlayer = null;
        _standbyPlayer = null;
        _videoController = null;
      }
    }
    _syncSchedule();
    _tickTimer = Timer.periodic(const Duration(milliseconds: 500), (_) => _syncSchedule());
    _pdfPageTimer = Timer.periodic(const Duration(seconds: 5), (_) => _advancePdfIfIdle());
  }

  String _playlistSignature(PlaylistSpec? pl) {
    if (pl == null) return '';
    final itemsSig = pl.items
        .map((it) => '${it.id}:${it.mediaId ?? ''}:${it.url ?? ''}:${it.durationMs}:${it.order}:${it.transition}')
        .join(',');
    return '${pl.id}|${pl.syncEnabled}|${pl.epochAnchorMs}|$itemsSig';
  }

  @override
  void didUpdateWidget(covariant ZonePlayer oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.zone.audioEnabled != widget.zone.audioEnabled ||
        oldWidget.zone.volume != widget.zone.volume ||
        oldWidget.masterVolume != widget.masterVolume) {
      _applyAudio();
    }
    if (_playlistSignature(oldWidget.playlist) != _playlistSignature(widget.playlist) ||
        oldWidget.zoneOverrides.length != widget.zoneOverrides.length) {
      _boundaryTimer?.cancel();
      _boundaryTimer = null;
      _loadedKey = null;
      _localLoopIndex = 0;
      _localItemStartedAt = null;
      _syncSchedule();
    }
  }

  @override
  void dispose() {
    _flushActivePop();
    _videoCompletedSub?.cancel();
    _tickTimer?.cancel();
    _boundaryTimer?.cancel();
    _pdfPageTimer?.cancel();
    _standbyPlayer?.dispose();
    _videoPlayer?.dispose();
    super.dispose();
  }

  void _advancePdfIfIdle() {
    if (_activeType != 'pdf' || _activeInteractive || !_pdfController.isReady) return;
    final total = _pdfController.pageCount;
    if (total <= 1) return;
    final current = _pdfController.pageNumber ?? 1;
    final next = current >= total ? 1 : current + 1;
    unawaited(_pdfController.goToPage(pageNumber: next));
  }

  void _applyAudio() {
    final mutedOverride = widget.interactiveController?.muteOverrideFor(widget.zone.id);
    final volOverride = widget.interactiveController?.volumeOverrideFor(widget.zone.id);
    final enabled = mutedOverride != null ? !mutedOverride : widget.zone.audioEnabled;
    final rawVol = (volOverride ?? widget.zone.volume).toDouble().clamp(0.0, 100.0);
    final masterFactor = widget.masterVolume.toDouble().clamp(0.0, 100.0) / 100.0;
    final vol = enabled ? (rawVol * masterFactor) : 0.0;
    _videoPlayer?.setVolume(vol);
  }

  void _flushActivePop() {
    if (widget.popRecorder == null || _itemStartedAt == null || _activeMediaId == null) {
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

    final syncItems = activeItems
        .map((it) => SyncItem(id: it.id, durationMs: it.durationMs > 0 ? it.durationMs : 10000))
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

  Future<void> _syncSchedule() async {
    final now = DateTime.fromMillisecondsSinceEpoch(widget.clock.nowUtcMs(), isUtc: true);
    final decision = PlaybackPriorityEngine.resolveZonePlayback(
      nowUtc: now,
      zoneId: widget.zone.id,
      overrides: widget.zoneOverrides,
      basePlaylist: widget.playlist,
    );

    if (decision.priority == PlaybackPriorityEngine.priorityFallback) {
      _boundaryTimer?.cancel();
      _boundaryTimer = null;
      return;
    }

    String itemKey;
    String? mediaId;
    String type;
    String? url;
    String transition = 'fade';
    bool interactive = widget.zone.interactive;
    var seekMs = decision.seekOffsetMs;

    if (decision.override != null) {
      _boundaryTimer?.cancel();
      _boundaryTimer = null;
      final ov = decision.override!;
      itemKey = 'ov:${ov.id}';
      mediaId = ov.mediaId;
      type = ov.type;
      url = ov.url;
    } else {
      final pl = widget.playlist!;
      final activeItems = pl.items
          .where((it) => PlaybackPriorityEngine.isPlaylistItemActive(now, it))
          .toList()
        ..sort((a, b) => a.order.compareTo(b.order));
      if (activeItems.isEmpty) {
        _boundaryTimer?.cancel();
        _boundaryTimer = null;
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
        final durMs = item.durationMs > 0 ? item.durationMs : 10000;
        if (activeItems.length > 1 &&
            now.difference(_localItemStartedAt!).inMilliseconds >= durMs) {
          _localLoopIndex = (_localLoopIndex + 1) % activeItems.length;
          _localItemStartedAt = now;
          item = activeItems[_localLoopIndex];
        }
      }

      if (item.mediaId != null && _quarantinedMediaIds.contains(item.mediaId)) {
        final replacement = activeItems.cast<PlaylistItemSpec?>().firstWhere(
              (cand) =>
                  cand != null &&
                  (cand.mediaId == null || !_quarantinedMediaIds.contains(cand.mediaId)),
              orElse: () => null,
            );
        if (replacement != null) {
          item = replacement;
        }
      }
      itemKey = 'pl:${pl.id}:${item.id}:${item.mediaId ?? item.url ?? ''}:${item.durationMs}';
      mediaId = item.mediaId;
      type = item.type;
      url = item.url;
      transition = item.transition;
      interactive = item.interactiveOverride ?? widget.zone.interactive;

      if (pl.syncEnabled &&
          (_loadedKey != itemKey || _boundaryTimer == null || !_boundaryTimer!.isActive)) {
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
    }

    if (_loadedKey == itemKey) {
      if (_activeTransition != transition && mounted) {
        setState(() => _activeTransition = transition);
      }
      // Ongoing deterministic video drift speed correction & K+1 pre-buffering
      final pl = widget.playlist;
      if (pl != null &&
          pl.syncEnabled &&
          (_activeType == 'video' || _activeType == 'stream') &&
          _videoPlayer != null) {
        final actualMs = _videoPlayer!.state.position.inMilliseconds;
        final drift = (seekMs - actualMs).abs();
        if (drift > 1500) {
          await _videoPlayer!.seek(Duration(milliseconds: seekMs));
          await _videoPlayer!.setRate(1.0);
        } else {
          final rate = DeterministicSyncEngine.computePlaybackRate(
            actualOffsetMs: actualMs,
            expectedOffsetMs: seekMs,
          );
          await _videoPlayer!.setRate(rate);
        }

        if (_standbyPlayer != null && pl.items.length > 1) {
          final syncItems =
              pl.items.map((e) => SyncItem(id: e.id, durationMs: e.durationMs)).toList();
          final syncState = DeterministicSyncEngine.computePlaybackState(
            nowUtcMs: now.millisecondsSinceEpoch,
            epochAnchorMs: pl.epochAnchorMs,
            items: syncItems,
          );
          if (syncState.shouldPrebuffer) {
            final nextItem = pl.items[syncState.nextItemIndex];
            final nextKey = 'pl:${pl.id}:${nextItem.id}';
            if (_prebufferedKey != nextKey && (nextItem.type == 'video' || nextItem.type == 'stream')) {
              _prebufferedKey = nextKey;
              final nextAsset = nextItem.mediaId != null ? widget.assetsById[nextItem.mediaId!] : null;
              final nextTarget = nextAsset?.downloadPath ?? nextItem.url;
              if (nextTarget != null && nextTarget.isNotEmpty) {
                unawaited(_standbyPlayer!.open(Media(nextTarget), play: false));
              }
            }
          }
        }
      }
      return;
    }
    _flushActivePop();
    _loadedKey = itemKey;
    _itemStartedAt = DateTime.now().toUtc();
    _activeMediaId = mediaId;
    _activeFilename = '';

    File? resolvedFile;
    String? tamperErr;

    if (mediaId != null && mediaId.isNotEmpty) {
      final asset = widget.assetsById[mediaId];
      if (asset != null) {
        _activeFilename = asset.filename;
        if (widget.gate != null &&
            widget.signedEnvelope != null &&
            widget.pinnedServerPubKey != null) {
          try {
            resolvedFile = await widget.gate!.verifyAndPrepare(
              envelope: widget.signedEnvelope!,
              pinnedServerPubKey: widget.pinnedServerPubKey!,
              asset: asset,
            );
          } on TamperDetectedException catch (e) {
            _quarantinedMediaIds.add(asset.id);
            widget.onTamperDetected?.call(e.event, asset);
            final hasAlternative = widget.playlist != null &&
                widget.playlist!.items.any((it) =>
                    it.mediaId == null || !_quarantinedMediaIds.contains(it.mediaId));
            if (hasAlternative) {
              _loadedKey = null;
              if (mounted) {
                unawaited(_syncSchedule());
              }
              return;
            }
            tamperErr = 'Integrità bloccata (TAMPER_DETECTED): ${e.event.assetId}';
            resolvedFile = null;
          } catch (_) {
            resolvedFile = null;
          }
        }
      }
    }

    if (!mounted) return;
    setState(() {
      _verifiedFile = resolvedFile;
      _tamperNotice = tamperErr;
      _activeType = type;
      _activeTransition = transition;
      _activeUrl = url;
      _activeInteractive = interactive;
    });

    if ((type == 'video' || type == 'stream' || type == 'audio') &&
        _videoPlayer != null) {
      final mediaTarget = resolvedFile?.path ?? url;
      if (mediaTarget != null && mediaTarget.isNotEmpty) {
        await _videoPlayer!.open(Media(mediaTarget), play: true);
        _applyAudio();
        if (seekMs > 250) {
          await _videoPlayer!.seek(Duration(milliseconds: seekMs));
        }
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final pl = widget.playlist;
    final hasOverrides = widget.zoneOverrides.isNotEmpty;
    if ((pl == null || pl.items.isEmpty) && !hasOverrides && _loadedKey == null) {
      return _ZonePlaceholder(
        title: widget.zone.name,
        subtitle: widget.zone.audioEnabled ? 'Audio ${widget.zone.volume}%' : 'Muto',
      );
    }

    if (_tamperNotice != null) {
      return _ZonePlaceholder(
        title: 'Contenuto in Quarantena',
        subtitle: _tamperNotice!,
        isWarning: true,
      );
    }

    Widget content;
    switch (_activeType) {
      case 'video':
      case 'stream':
        content = _videoController != null
            ? Video(controller: _videoController!, controls: NoVideoControls)
            : _ZonePlaceholder(title: widget.zone.name, subtitle: 'Video: ${_loadedKey ?? ''}');
        break;
      case 'image':
        Widget imgContent;
        if (_verifiedFile != null) {
          if (_verifiedFile!.path.toLowerCase().endsWith('.svg')) {
            imgContent = ColoredBox(
              color: Colors.black,
              child: SvgPicture.file(_verifiedFile!, fit: BoxFit.contain),
            );
          } else {
            imgContent = Image.file(_verifiedFile!, fit: BoxFit.cover);
          }
        } else {
          imgContent = _ZonePlaceholder(title: widget.zone.name, subtitle: 'In attesa di cache media');
        }
        final sizedContent = SizedBox.expand(child: imgContent);
        final currentKey = ValueKey(_loadedKey ?? 'empty');
        final switchDuration = _activeTransition == 'none'
            ? Duration.zero
            : _activeTransition == 'slide'
                ? const Duration(milliseconds: 450)
                : const Duration(milliseconds: 350);
        content = AnimatedSwitcher(
          duration: switchDuration,
          reverseDuration: switchDuration,
          transitionBuilder: (child, animation) {
            if (_activeTransition == 'none') {
              return child;
            }
            if (_activeTransition == 'slide') {
              final isIncoming = child.key == currentKey;
              final curved = CurvedAnimation(parent: animation, curve: Curves.easeInOutCubic);
              final tween = isIncoming
                  ? Tween<Offset>(begin: const Offset(1.0, 0), end: Offset.zero)
                  : Tween<Offset>(begin: const Offset(-1.0, 0), end: Offset.zero);
              return SlideTransition(
                position: tween.animate(curved),
                child: child,
              );
            }
            return FadeTransition(opacity: animation, child: child);
          },
          child: KeyedSubtree(
            key: currentKey,
            child: sizedContent,
          ),
        );
        break;
      case 'audio':
        content = widget.zone.w <= 0.05
            ? const SizedBox.shrink()
            : _ZonePlaceholder(
                title: widget.zone.name,
                subtitle:
                    'Audio: ${_activeFilename.isNotEmpty ? _activeFilename : (_loadedKey ?? '')}',
              );
        break;
      case 'pdf':
        content = _verifiedFile != null
            ? PdfViewer.file(_verifiedFile!.path, controller: _pdfController)
            : _ZonePlaceholder(title: widget.zone.name, subtitle: 'PDF in attesa di download');
        break;
      case 'web':
        content = SignageWebView(
          url: _activeUrl ?? 'about:blank',
          interactive: _activeInteractive,
          allowedActions: widget.zone.allowedActions,
          sessionResetVersion: widget.interactiveController?.sessionResetVersion ?? 0,
          onDeeplink: (uri) {
            widget.interactiveController?.handleDeeplink(
              uri,
              sourceZoneId: widget.zone.id,
              allowedActions: widget.zone.allowedActions,
            );
            widget.onDeeplink?.call(uri);
          },
        );
        break;
      default:
        content = _ZonePlaceholder(title: widget.zone.name, subtitle: _activeType);
    }

    return Listener(
      onPointerDown: _activeInteractive
          ? (_) => widget.interactiveController?.touchActivity(zoneId: widget.zone.id)
          : null,
      child: IgnorePointer(
        ignoring: !_activeInteractive,
        child: ClipRect(child: content),
      ),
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
              color: isWarning ? const Color(0xFFFCA5A5) : const Color(0xFF818CF8),
              size: 28,
            ),
            const SizedBox(height: 6),
            Text(
              title,
              style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w600, fontSize: 13),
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
