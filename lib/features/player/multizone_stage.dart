import 'package:material_ui/material_ui.dart';

import '../../core/analytics/pop_recorder.dart';
import '../../core/cache/offline_cache.dart';
import '../../core/i18n/app_localizations.dart';
import '../../core/models/manifest.dart';
import '../../core/sync/ntp_clock.dart';
import '../../core/sync/playback_priority.dart';
import 'interactive_controller.dart';
import 'signage_webview.dart';
import 'zone_player.dart';

/// Renders a verified Manifest's multizone template or a built-in safe fallback screen.
class MultizoneStage extends StatelessWidget {
  final Manifest? manifest;
  final SignedManifestEnvelope? signedEnvelope;
  final List<int>? pinnedServerPubKey;
  final PrePlaybackGate? gate;
  final NtpClock clock;
  final bool enableMediaKit;
  final InteractiveController? interactiveController;
  final PopRecorder? popRecorder;
  final GlobalKey? screenshotBoundaryKey;
  final DeeplinkHandler? onDeeplink;
  final void Function(TamperEvent event, AssetSpec asset)? onTamperDetected;
  final bool displayStandby;
  final int cacheRevision;

  const MultizoneStage({
    super.key,
    required this.manifest,
    this.signedEnvelope,
    this.pinnedServerPubKey,
    this.gate,
    required this.clock,
    this.enableMediaKit = true,
    this.interactiveController,
    this.popRecorder,
    this.screenshotBoundaryKey,
    this.onDeeplink,
    this.onTamperDetected,
    this.displayStandby = false,
    this.cacheRevision = 0,
  });

  @override
  Widget build(BuildContext context) {
    final man = manifest;
    final localeCode = interactiveController?.activeLocale ?? man?.locale ?? 'it';
    final l10n = AppLocalizations(localeCode);
    if (displayStandby) {
      Widget standby = Directionality(
        textDirection: l10n.textDirection,
        child: Scaffold(
          backgroundColor: Colors.black,
          body: Stack(
            children: [
              Positioned(
                right: 16,
                bottom: 16,
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                  decoration: BoxDecoration(
                    color: Colors.white.withValues(alpha: 0.08),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Text(
                    'STANDBY • Schermo OFF',
                    style: TextStyle(
                      color: Colors.white.withValues(alpha: 0.35),
                      fontSize: 11,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      );
      if (screenshotBoundaryKey != null) {
        standby = RepaintBoundary(key: screenshotBoundaryKey, child: standby);
      }
      return standby;
    }
    TemplateSpec? activeTemplate;
    if (man != null) {
      final overrideId = interactiveController?.activeTemplateOverrideId;
      if (overrideId != null && overrideId.isNotEmpty) {
        for (final t in [man.template, ...man.extraTemplates]) {
          if (t.id == overrideId) {
            activeTemplate = t;
            break;
          }
        }
      }
      activeTemplate ??= PlaybackPriorityEngine.resolveActiveTemplate(
        nowUtc: DateTime.fromMillisecondsSinceEpoch(clock.nowUtcMs(), isUtc: true),
        manifest: man,
      );
    }

    if (man == null || activeTemplate == null || activeTemplate.zones.isEmpty) {
      return Directionality(
        textDirection: l10n.textDirection,
        child: Scaffold(
          backgroundColor: const Color(0xFF020617),
          body: Center(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Icon(Icons.tv, size: 64, color: Color(0xFF6366F1)),
                const SizedBox(height: 16),
                Text(
                  man?.fallback?.label ?? 'WhySignage',
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 28,
                    fontWeight: FontWeight.bold,
                  ),
                ),
                const SizedBox(height: 8),
                Text(
                  l10n.tr('waiting_content'),
                  style: const TextStyle(color: Color(0xFF94A3B8), fontSize: 14),
                ),
              ],
            ),
          ),
        ),
      );
    }

    final resolvedTemplate = activeTemplate;
    final playlistsById = {for (final p in man.playlists) p.id: p};
    final assetsById = {for (final a in man.assets) a.id: a};
    final sortedZones = [...resolvedTemplate.zones]
      ..sort((a, b) => a.zIndex.compareTo(b.zIndex));

    Widget stage = Directionality(
      textDirection: l10n.textDirection,
      child: Scaffold(
        backgroundColor: Colors.black,
        body: LayoutBuilder(
          builder: (context, constraints) {
            final stageW = constraints.maxWidth;
            final stageH = constraints.maxHeight;

            return Stack(
              children: sortedZones.map((z) {
                final isNormalized = z.w <= 1.0 && z.h <= 1.0 && z.x <= 1.0 && z.y <= 1.0;
                final left = isNormalized ? z.x * stageW : (z.x / resolvedTemplate.width) * stageW;
                final top = isNormalized ? z.y * stageH : (z.y / resolvedTemplate.height) * stageH;
                final width = isNormalized ? z.w * stageW : (z.w / resolvedTemplate.width) * stageW;
                final height = isNormalized ? z.h * stageH : (z.h / resolvedTemplate.height) * stageH;

                final activePlaylistId =
                    interactiveController?.playlistOverrideFor(z.id) ?? z.playlistId;

                Widget child = ZonePlayer(
                  key: ValueKey('zone-${z.id}'),
                  zone: z,
                  playlist: playlistsById[activePlaylistId],
                  zoneOverrides: man.zoneOverrides,
                  assetsById: assetsById,
                  signedEnvelope: signedEnvelope,
                  pinnedServerPubKey: pinnedServerPubKey,
                  gate: gate,
                  clock: clock,
                  enableMediaKit: enableMediaKit,
                  interactiveController: interactiveController,
                  popRecorder: popRecorder,
                  deviceId: man.deviceId,
                  masterVolume: man.deviceConfig?.masterVolume ?? 100,
                  cacheRevision: cacheRevision,
                  onDeeplink: onDeeplink,
                  onTamperDetected: onTamperDetected,
                );

                if (z.rotation != 0) {
                  child = Transform.rotate(angle: z.rotation, child: child);
                }
                if (z.opacity < 1.0) {
                  child = Opacity(opacity: z.opacity.clamp(0.0, 1.0), child: child);
                }

                return Positioned(
                  left: left,
                  top: top,
                  width: width,
                  height: height,
                  child: child,
                );
              }).toList(),
            );
          },
        ),
      ),
    );

    if (screenshotBoundaryKey != null) {
      stage = RepaintBoundary(key: screenshotBoundaryKey, child: stage);
    }
    return stage;
  }
}
