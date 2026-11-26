import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';
import 'package:pdfrx/pdfrx.dart';

import '../../core/cache/offline_cache.dart';
import '../../core/models/manifest.dart';
import '../../core/sync/deterministic_sync.dart';
import '../../core/sync/ntp_clock.dart';
import 'signage_webview.dart';

/// Plays a single Zone's playlist with Pre-Playback Integrity Gate, independent audio, and NTP/Epoch deterministic sync.
class ZonePlayer extends StatefulWidget {
  final ZoneSpec zone;
  final PlaylistSpec? playlist;
  final Map<String, AssetSpec> assetsById;
  final SignedManifestEnvelope? signedEnvelope;
  final List<int>? pinnedServerPubKey;
  final PrePlaybackGate? gate;
  final NtpClock clock;
  final bool enableMediaKit;
  final DeeplinkHandler? onDeeplink;

  const ZonePlayer({
    super.key,
    required this.zone,
    required this.playlist,
    required this.assetsById,
    required this.signedEnvelope,
    required this.pinnedServerPubKey,
    required this.gate,
    required this.clock,
    this.enableMediaKit = true,
    this.onDeeplink,
  });

  @override
  State<ZonePlayer> createState() => _ZonePlayerState();
}

class _ZonePlayerState extends State<ZonePlayer> {
  Player? _videoPlayer;
  VideoController? _videoController;
  Timer? _tickTimer;
  int _activeIndex = 0;
  File? _verifiedFile;
  String? _tamperNotice;
  String? _loadedItemId;

  @override
  void initState() {
    super.initState();
    if (widget.enableMediaKit) {
      try {
        _videoPlayer = Player();
        _videoController = VideoController(_videoPlayer!);
      } catch (_) {
        _videoPlayer = null;
        _videoController = null;
      }
    }
    _syncSchedule();
    _tickTimer = Timer.periodic(const Duration(milliseconds: 500), (_) => _syncSchedule());
  }

  @override
  void didUpdateWidget(covariant ZonePlayer oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.zone.audioEnabled != widget.zone.audioEnabled ||
        oldWidget.zone.volume != widget.zone.volume) {
      _applyAudio();
    }
    if (oldWidget.playlist?.id != widget.playlist?.id) {
      _loadedItemId = null;
      _syncSchedule();
    }
  }

  @override
  void dispose() {
    _tickTimer?.cancel();
    _videoPlayer?.dispose();
    super.dispose();
  }

  void _applyAudio() {
    final vol = widget.zone.audioEnabled ? widget.zone.volume.toDouble().clamp(0.0, 100.0) : 0.0;
    _videoPlayer?.setVolume(vol);
  }

  Future<void> _syncSchedule() async {
    final pl = widget.playlist;
    if (pl == null || pl.items.isEmpty) return;

    var nextIdx = _activeIndex % pl.items.length;
    var seekMs = 0;

    if (pl.syncEnabled) {
      final syncItems = pl.items
          .map((e) => SyncItem(id: e.id, durationMs: e.durationMs > 0 ? e.durationMs : 10000))
          .toList();
      final state = DeterministicSyncEngine.computePlaybackState(
        nowUtcMs: widget.clock.nowUtcMs(),
        epochAnchorMs: pl.epochAnchorMs,
        items: syncItems,
      );
      nextIdx = state.itemIndex;
      seekMs = state.seekOffsetMs;
    }

    final item = pl.items[nextIdx];
    if (_loadedItemId == item.id) return;
    _loadedItemId = item.id;

    File? resolvedFile;
    String? tamperErr;

    if (item.mediaId != null && item.mediaId!.isNotEmpty) {
      final asset = widget.assetsById[item.mediaId!];
      if (asset != null &&
          widget.gate != null &&
          widget.signedEnvelope != null &&
          widget.pinnedServerPubKey != null) {
        try {
          resolvedFile = await widget.gate!.verifyAndPrepare(
            envelope: widget.signedEnvelope!,
            pinnedServerPubKey: widget.pinnedServerPubKey!,
            asset: asset,
          );
        } on TamperDetectedException catch (e) {
          tamperErr = 'Integrità bloccata (TAMPER_DETECTED): ${e.event.assetId}';
          resolvedFile = null;
        } catch (_) {
          resolvedFile = null;
        }
      }
    }

    if (!mounted) return;
    setState(() {
      _activeIndex = nextIdx;
      _verifiedFile = resolvedFile;
      _tamperNotice = tamperErr;
    });

    if ((item.type == 'video' || item.type == 'stream') && _videoPlayer != null) {
      final mediaTarget = resolvedFile?.path ?? item.url;
      if (mediaTarget != null && mediaTarget.isNotEmpty) {
        await _videoPlayer!.open(Media(mediaTarget), play: true);
        _applyAudio();
        if (pl.syncEnabled && seekMs > 250) {
          await _videoPlayer!.seek(Duration(milliseconds: seekMs));
        }
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final pl = widget.playlist;
    if (pl == null || pl.items.isEmpty) {
      return _ZonePlaceholder(
        title: widget.zone.name,
        subtitle: widget.zone.audioEnabled ? 'Audio ${widget.zone.volume}%' : 'Muto',
      );
    }

    final item = pl.items[_activeIndex % pl.items.length];
    final isInteractive = item.interactiveOverride ?? widget.zone.interactive;

    if (_tamperNotice != null) {
      return _ZonePlaceholder(
        title: 'Contenuto in Quarantena',
        subtitle: _tamperNotice!,
        isWarning: true,
      );
    }

    Widget content;
    switch (item.type) {
      case 'video':
      case 'stream':
        content = _videoController != null
            ? Video(controller: _videoController!, controls: NoVideoControls)
            : _ZonePlaceholder(title: widget.zone.name, subtitle: 'Video: ${item.id}');
        break;
      case 'image':
        if (_verifiedFile != null) {
          if (_verifiedFile!.path.toLowerCase().endsWith('.svg')) {
            content = SvgPicture.file(_verifiedFile!, fit: BoxFit.contain);
          } else {
            content = Image.file(_verifiedFile!, fit: BoxFit.cover);
          }
        } else {
          content = _ZonePlaceholder(title: widget.zone.name, subtitle: 'In attesa di cache media');
        }
        break;
      case 'pdf':
        content = _verifiedFile != null
            ? PdfViewer.file(_verifiedFile!.path)
            : _ZonePlaceholder(title: widget.zone.name, subtitle: 'PDF in attesa di download');
        break;
      case 'web':
        content = SignageWebView(
          url: item.url ?? 'about:blank',
          interactive: isInteractive,
          allowedActions: widget.zone.allowedActions,
          onDeeplink: widget.onDeeplink,
        );
        break;
      default:
        content = _ZonePlaceholder(title: widget.zone.name, subtitle: item.type);
    }

    return IgnorePointer(
      ignoring: !isInteractive,
      child: ClipRect(child: content),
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
