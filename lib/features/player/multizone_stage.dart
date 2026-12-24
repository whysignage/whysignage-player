import 'dart:math' as math;
import 'dart:ui' show Color;

import 'package:material_ui/material_ui.dart';

import '../../core/analytics/pop_recorder.dart';
import '../../core/cache/offline_cache.dart';
import '../../core/crypto/pqc_envelope.dart';
import '../../core/i18n/app_localizations.dart';
import '../../core/matchday/matchday_client.dart';
import '../../core/models/manifest.dart';
import '../../core/sync/ntp_clock.dart';
import '../../core/sync/playback_priority.dart';
import '../../core/ui/brand_logo.dart';
import 'interactive_controller.dart';
import 'emergency_alert_banner.dart';
import 'signage_webview.dart';
import 'zone_player.dart';

class StageFrameGeometry {
  final double left;
  final double top;
  final double width;
  final double height;

  const StageFrameGeometry({
    required this.left,
    required this.top,
    required this.width,
    required this.height,
  });
}

/// Computes the rendered template rectangle inside a physical viewport according to [displayFit]:
/// - `'contain'`: keeps aspect ratio centered inside the viewport (leaving bands around edges)
/// - `'cover'`: fills viewport keeping aspect ratio (cropping overflowing edges)
/// - `'fill'`: stretches to occupy the entire viewport
StageFrameGeometry computeStageFrameGeometry({
  required double viewportW,
  required double viewportH,
  required double templateW,
  required double templateH,
  required String displayFit,
}) {
  if (viewportW <= 0 || viewportH <= 0) {
    return const StageFrameGeometry(left: 0, top: 0, width: 0, height: 0);
  }
  final normalizedFit = displayFit.trim().toLowerCase();
  if (normalizedFit == 'fill' || templateW <= 0 || templateH <= 0) {
    return StageFrameGeometry(
      left: 0,
      top: 0,
      width: viewportW,
      height: viewportH,
    );
  }
  final tplRatio = templateW / templateH;
  final viewRatio = viewportW / viewportH;

  if (normalizedFit == 'cover') {
    if (viewRatio > tplRatio) {
      final w = viewportW;
      final h = viewportW / tplRatio;
      return StageFrameGeometry(
        left: 0,
        top: (viewportH - h) / 2.0,
        width: w,
        height: h,
      );
    } else {
      final h = viewportH;
      final w = viewportH * tplRatio;
      return StageFrameGeometry(
        left: (viewportW - w) / 2.0,
        top: 0,
        width: w,
        height: h,
      );
    }
  }

  // Default: 'contain' — maintain aspect ratio cleanly within frame
  if (viewRatio > tplRatio) {
    final h = viewportH;
    final w = viewportH * tplRatio;
    return StageFrameGeometry(
      left: (viewportW - w) / 2.0,
      top: 0,
      width: w,
      height: h,
    );
  } else {
    final w = viewportW;
    final h = viewportW / tplRatio;
    return StageFrameGeometry(
      left: 0,
      top: (viewportH - h) / 2.0,
      width: w,
      height: h,
    );
  }
}

/// Parses band/letterbox background string (`"transparent"`, `#RGB`, `#RRGGBB`, `#AARRGGBB`).
Color parseLetterboxColor(String? raw) {
  final clean = raw?.trim().toLowerCase() ?? '';
  if (clean == 'transparent') return Colors.transparent;
  if (clean.isEmpty) return Colors.black;
  var hex = clean.startsWith('#') ? clean.substring(1) : clean;
  if (hex.length == 3) {
    hex = hex.split('').map((c) => '$c$c').join();
  }
  if (hex.length == 6) {
    hex = 'ff$hex';
  }
  final parsed = int.tryParse(hex, radix: 16);
  if (parsed == null) return Colors.black;
  return Color(parsed);
}

Color parseAccentColorHex(String? raw, {Color fallback = const Color(0xFF2563EB)}) {
  final clean = raw?.trim().toLowerCase() ?? '';
  if (clean.isEmpty || clean == '#6366f1') return fallback;
  var hex = clean.startsWith('#') ? clean.substring(1) : clean;
  if (hex.length == 6) {
    hex = 'ff$hex';
  }
  final parsed = int.tryParse(hex, radix: 16);
  if (parsed == null) return fallback;
  return Color(parsed);
}

/// Renders a verified Manifest's multizone template or a built-in safe fallback screen.
class MultizoneStage extends StatelessWidget {
  final Manifest? manifest;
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
  final GlobalKey? screenshotBoundaryKey;
  final DeeplinkHandler? onDeeplink;
  final BridgeRequestHandler? onBridgeRequest;
  final void Function(TamperEvent event, AssetSpec asset)? onTamperDetected;
  final void Function(String error)? onDecodeError;
  final void Function(String error)? onWebError;
  final void Function(String zoneId, bool audioActive)? onZoneAudioActiveChanged;
  final bool displayStandby;
  final int cacheRevision;
  final String pwaBaseUrl;
  final FallbackSpec? cachedBranding;

  const MultizoneStage({
    super.key,
    required this.manifest,
    this.signedEnvelope,
    this.pinnedServerPubKey,
    this.manifestTrust,
    this.pinnedServerPubMldsa65B64u,
    this.pinnedServerKeyId,
    this.minCryptoProfile = pqcProfileEd25519V1,
    this.gate,
    this.matchdayClient,
    required this.clock,
    this.enableMediaKit = true,
    this.interactiveController,
    this.popRecorder,
    this.screenshotBoundaryKey,
    this.onDeeplink,
    this.onBridgeRequest,
    this.onTamperDetected,
    this.onDecodeError,
    this.onWebError,
    this.onZoneAudioActiveChanged,
    this.displayStandby = false,
    this.cacheRevision = 0,
    this.pwaBaseUrl = 'https://signage.local',
    this.cachedBranding,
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
                    l10n.tr('standby_banner'),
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
    final emergencyArrow = man?.deviceConfig?.emergencyArrowDirection ?? '';
    final nowUtc = DateTime.fromMillisecondsSinceEpoch(clock.nowUtcMs(), isUtc: true);
    if (man != null && man.zoneOverrides.isNotEmpty) {
      final globalDecision = PlaybackPriorityEngine.resolveZonePlayback(
        nowUtc: nowUtc,
        zoneId: '*',
        overrides: man.zoneOverrides,
      );
      if (globalDecision.override != null &&
          globalDecision.override!.priority == 1 &&
          (globalDecision.override!.type == 'emergency' ||
              globalDecision.override!.type == 'alert')) {
        Widget alert = Directionality(
          textDirection: l10n.textDirection,
          child: Scaffold(
            backgroundColor: Colors.black,
            body: EmergencyAlertBanner(
              alertOverride: globalDecision.override!,
              emergencyArrowDirection: emergencyArrow,
            ),
          ),
        );
        if (screenshotBoundaryKey != null) {
          alert = RepaintBoundary(key: screenshotBoundaryKey, child: alert);
        }
        return alert;
      }
    }

    TemplateSpec? activeTemplate;
    if (man != null) {
      final overrideId = interactiveController?.activeTemplateOverrideId;
      if (overrideId != null && overrideId.isNotEmpty) {
        activeTemplate = man.templateById(overrideId);
      }
      if (activeTemplate == null && man.zoneOverrides.isNotEmpty) {
        final tplDecision = PlaybackPriorityEngine.resolveZonePlayback(
          nowUtc: nowUtc,
          zoneId: '*',
          overrides: man.zoneOverrides,
        );
        final ovTplId = tplDecision.override?.templateId?.trim() ?? '';
        if (ovTplId.isNotEmpty) {
          activeTemplate = man.templateById(ovTplId);
        }
      }
      activeTemplate ??= PlaybackPriorityEngine.resolveActiveTemplate(
        nowUtc: nowUtc,
        manifest: man,
      );
    }

    final fallbackSpec = man?.fallback ?? cachedBranding;
    final brandAccent = parseAccentColorHex(fallbackSpec?.primaryColor);

    if (man == null || activeTemplate == null || activeTemplate.zones.isEmpty) {
      final brandLabel = (fallbackSpec?.label.trim().isNotEmpty == true)
          ? fallbackSpec!.label.trim()
          : 'WhySignage';
      final brandSubtitle = (fallbackSpec?.subtitle.trim().isNotEmpty == true)
          ? fallbackSpec!.subtitle.trim()
          : l10n.tr('waiting_content');
      final logoUrl = fallbackSpec?.logoUrl.trim() ?? '';
      final hidePowered = fallbackSpec?.hidePoweredBy ?? false;

      Widget fallbackScreen = Directionality(
        textDirection: l10n.textDirection,
        child: Scaffold(
          backgroundColor: const Color(0xFF0A0C10),
          body: Stack(
            children: [
              Center(
                child: Padding(
                  padding: const EdgeInsets.all(24),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      WhySignageBrandLogo(
                        variant: BrandLogoVariant.icon,
                        width: 96,
                        height: 96,
                        borderRadius: 18,
                        customLogoUrl: logoUrl,
                      ),
                      const SizedBox(height: 16),
                      Text(
                        brandLabel,
                        textAlign: TextAlign.center,
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 28,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                      const SizedBox(height: 8),
                      Text(
                        brandSubtitle,
                        textAlign: TextAlign.center,
                        style: const TextStyle(color: Color(0xFF94A3B8), fontSize: 14),
                      ),
                    ],
                  ),
                ),
              ),
              if (!hidePowered)
                const Positioned(
                  right: 16,
                  bottom: 12,
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      WhySignageBrandLogo(
                        variant: BrandLogoVariant.icon,
                        width: 16,
                        height: 16,
                        borderRadius: 4,
                      ),
                      SizedBox(width: 6),
                      Text(
                        'Powered by WhySignage',
                        style: TextStyle(color: Color(0xFF475569), fontSize: 11),
                      ),
                    ],
                  ),
                ),
            ],
          ),
        ),
      );
      if (screenshotBoundaryKey != null) {
        fallbackScreen = RepaintBoundary(key: screenshotBoundaryKey, child: fallbackScreen);
      }
      return fallbackScreen;
    }

    final resolvedTemplate = activeTemplate;
    final playlistsById = {for (final p in man.playlists) p.id: p};
    final assetsById = {for (final a in man.assets) a.id: a};
    final dataSourcesById = {for (final d in man.dataSources) d.id: d};
    final wayfinderBuildingsById = {
      for (final b in man.wayfinderBuildings) b.id: b,
    };
    final sortedZones = [...resolvedTemplate.zones]
      ..sort((a, b) => a.zIndex.compareTo(b.zIndex));

    final displayFit = man.deviceConfig?.displayFit ?? 'contain';
    final effectiveStageFit = man.videowallTile != null ? 'fill' : displayFit;
    final effectiveZoneFit = man.videowallTile != null ? 'cover' : displayFit;
    final letterboxRaw = man.deviceConfig?.letterboxColor ?? '#000000';
    final letterboxBg = parseLetterboxColor(letterboxRaw);

    Widget stage = Directionality(
      textDirection: l10n.textDirection,
      child: Scaffold(
        backgroundColor: letterboxBg,
        body: LayoutBuilder(
          builder: (context, constraints) {
            final frame = computeStageFrameGeometry(
              viewportW: constraints.maxWidth,
              viewportH: constraints.maxHeight,
              templateW: resolvedTemplate.width.toDouble(),
              templateH: resolvedTemplate.height.toDouble(),
              displayFit: effectiveStageFit,
            );
            final stageW = frame.width;
            final stageH = frame.height;

            return ClipRect(
              child: Stack(
                clipBehavior: Clip.hardEdge,
                children: [
                  Positioned(
                    left: frame.left,
                    top: frame.top,
                    width: stageW,
                    height: stageH,
                    child: Stack(
                      children: sortedZones.map((z) {
                        final isNormalized =
                            z.w <= 1.0 && z.h <= 1.0 && z.x <= 1.0 && z.y <= 1.0;
                        final left = isNormalized
                            ? z.x * stageW
                            : (z.x / resolvedTemplate.width) * stageW;
                        final top = isNormalized
                            ? z.y * stageH
                            : (z.y / resolvedTemplate.height) * stageH;
                        final width = isNormalized
                            ? z.w * stageW
                            : (z.w / resolvedTemplate.width) * stageW;
                        final height = isNormalized
                            ? z.h * stageH
                            : (z.h / resolvedTemplate.height) * stageH;

                        final activePlaylistId =
                            interactiveController?.playlistOverrideFor(z.id) ??
                                z.playlistId;

                        PlaylistSpec? zonePlaylist = playlistsById[activePlaylistId];
                        if (zonePlaylist == null &&
                            activePlaylistId.isEmpty &&
                            z.fixedItem != null) {
                          zonePlaylist = PlaylistSpec(
                            id: 'fixed-${z.id}',
                            name: z.name,
                            syncEnabled: false,
                            epochAnchorMs: 0,
                            items: [z.fixedItem!.copyWith(infinite: true)],
                          );
                        }

                        Widget child = ZonePlayer(
                          key: ValueKey('zone-${z.id}'),
                          zone: z,
                          playlist: zonePlaylist,
                          zoneOverrides: man.zoneOverrides,
                          assetsById: assetsById,
                          dataSourcesById: dataSourcesById,
                          wayfinderBuildingsById: wayfinderBuildingsById,
                          pwaBaseUrl: pwaBaseUrl,
                          locale: localeCode,
                          accentColor: brandAccent,
                          signedEnvelope: signedEnvelope,
                          pinnedServerPubKey: pinnedServerPubKey,
                          manifestTrust: manifestTrust,
                          pinnedServerPubMldsa65B64u: pinnedServerPubMldsa65B64u,
                          pinnedServerKeyId: pinnedServerKeyId,
                          minCryptoProfile: minCryptoProfile,
                          gate: gate,
                          matchdayClient: matchdayClient,
                          clock: clock,
                          enableMediaKit: enableMediaKit,
                          interactiveController: interactiveController,
                          popRecorder: popRecorder,
                          deviceId: man.deviceId,
                          masterVolume: man.deviceConfig?.masterVolume ?? 100,
                          cacheRevision: cacheRevision,
                          inheritedFit: effectiveZoneFit,
                          inheritedBackground: letterboxRaw,
                          emergencyArrowDirection: emergencyArrow,
                          onDeeplink: onDeeplink,
                          onBridgeRequest: onBridgeRequest,
                          onTamperDetected: onTamperDetected,
                          onDecodeError: onDecodeError,
                          onWebError: onWebError,
                          onZoneAudioActiveChanged: onZoneAudioActiveChanged,
                        );

                        if (z.borderRadius > 0) {
                          child = ClipRRect(
                            borderRadius: BorderRadius.circular(z.borderRadius),
                            child: child,
                          );
                        }
                        if (z.borderWidth > 0) {
                          child = DecoratedBox(
                            position: DecorationPosition.foreground,
                            decoration: BoxDecoration(
                              border: Border.all(
                                color: parseAccentColorHex(
                                  z.borderColor,
                                  fallback: Colors.white,
                                ),
                                width: z.borderWidth,
                              ),
                              borderRadius: z.borderRadius > 0
                                  ? BorderRadius.circular(z.borderRadius)
                                  : null,
                            ),
                            child: child,
                          );
                        }
                        if (z.rotation != 0) {
                          child = Transform.rotate(
                            angle: z.rotation * math.pi / 180.0,
                            child: child,
                          );
                        }
                        if (z.opacity < 1.0) {
                          child = Opacity(
                            opacity: z.opacity.clamp(0.0, 1.0),
                            child: child,
                          );
                        }

                        return Positioned(
                          left: left,
                          top: top,
                          width: width,
                          height: height,
                          child: child,
                        );
                      }).toList(),
                    ),
                  ),
                ],
              ),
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
