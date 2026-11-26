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
  });

  @override
  Widget build(BuildContext context) {
    final man = manifest;
    final localeCode = interactiveController?.activeLocale ?? man?.locale ?? 'it';
    final l10n = AppLocalizations(localeCode);
    final activeTemplate = man == null
        ? null
        : PlaybackPriorityEngine.resolveActiveTemplate(
            nowUtc: DateTime.fromMillisecondsSinceEpoch(clock.nowUtcMs(), isUtc: true),
            manifest: man,
          );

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

    final playlistsById = {for (final p in man.playlists) p.id: p};
    final assetsById = {for (final a in man.assets) a.id: a};
    final sortedZones = [...activeTemplate.zones]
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
                final left = isNormalized ? z.x * stageW : (z.x / activeTemplate.width) * stageW;
                final top = isNormalized ? z.y * stageH : (z.y / activeTemplate.height) * stageH;
                final width = isNormalized ? z.w * stageW : (z.w / activeTemplate.width) * stageW;
                final height = isNormalized ? z.h * stageH : (z.h / activeTemplate.height) * stageH;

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
                  onDeeplink: onDeeplink,
                );

                if (z.rotation != 0) {
                  child = Transform.rotate(angle: z.rotation, child: child);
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
