import 'dart:io';

import 'package:flutter/services.dart';

class DeviceCapabilitiesSpec {
  final int maxConcurrentVideos;
  final List<String> videoCodecs;
  final bool hlsSupported;
  final bool rtspNative;
  final bool hdmiCec;
  final bool autoBootSupported;
  final bool watchdogOsLevel;
  final bool offlineCachePersistent;
  final int storageQuotaMb;
  final bool pqcHybridV2;
  final bool audioLayerSupported;
  final bool audioIcyTimeshift;
  final bool audioAutoplayRequiresGesture;
  final bool touchInteractive;
  final bool remoteDpad;
  final bool ddcCi;
  final bool usbHidScanner;

  const DeviceCapabilitiesSpec({
    this.maxConcurrentVideos = 2,
    this.videoCodecs = const ['h264', 'hevc'],
    this.hlsSupported = true,
    this.rtspNative = true,
    this.hdmiCec = false,
    this.ddcCi = false,
    this.autoBootSupported = false,
    this.watchdogOsLevel = false,
    this.offlineCachePersistent = true,
    this.storageQuotaMb = 4096,
    this.pqcHybridV2 = true,
    this.audioLayerSupported = true,
    this.audioIcyTimeshift = true,
    this.audioAutoplayRequiresGesture = false,
    this.touchInteractive = false,
    this.remoteDpad = false,
    this.usbHidScanner = false,
  });

  Map<String, dynamic> toJson() => {
        'max_concurrent_videos': maxConcurrentVideos,
        'video_codecs': videoCodecs,
        'hls_supported': hlsSupported,
        'rtsp_native': rtspNative,
        'hdmi_cec': hdmiCec,
        'ddc_ci': ddcCi,
        'auto_boot_supported': autoBootSupported,
        'watchdog_os_level': watchdogOsLevel,
        'offline_cache_persistent': offlineCachePersistent,
        'storage_quota_mb': storageQuotaMb,
        'pqc_hybrid_v2': pqcHybridV2,
        'audio_layer_supported': audioLayerSupported,
        'audio_icy_timeshift': audioIcyTimeshift,
        'audio_autoplay_requires_gesture': audioAutoplayRequiresGesture,
        'touch_interactive': touchInteractive,
        'remote_dpad': remoteDpad,
        'usb_hid_scanner': usbHidScanner,
      };
}

class DeviceCapabilitiesEnvelope {
  final String platform;
  final String runtimeEngine;
  final DeviceCapabilitiesSpec capabilities;

  const DeviceCapabilitiesEnvelope({
    required this.platform,
    required this.runtimeEngine,
    required this.capabilities,
  });

  bool get isTv => platform == 'android_tv' || platform == 'fire_tv';

  Map<String, dynamic> toJson() => {
        'platform': platform,
        'runtime_engine': runtimeEngine,
        'capabilities': capabilities.toJson(),
      };

  static DeviceCapabilitiesEnvelope buildForPlatform({
    required String osName,
    bool isAndroidTv = false,
    bool isFireOs = false,
    bool hasTouchscreen = false,
    bool supportsHevc = true,
    bool supportsAv1 = false,
    int diskFreeMb = 4096,
    bool pqcHybridV2 = true,
  }) {
    final codecs = <String>['h264', if (supportsHevc) 'hevc', if (supportsAv1) 'av1'];
    final cleanOs = osName.trim().toLowerCase();

    if (cleanOs == 'android') {
      final plat = isFireOs
          ? 'fire_tv'
          : (isAndroidTv ? 'android_tv' : 'android');
      final isTv = isFireOs || isAndroidTv;
      return DeviceCapabilitiesEnvelope(
        platform: plat,
        runtimeEngine: 'flutter_mpv',
        capabilities: DeviceCapabilitiesSpec(
          maxConcurrentVideos: isTv ? 2 : 1,
          videoCodecs: codecs,
          hlsSupported: true,
          rtspNative: true,
          hdmiCec: isTv,
          ddcCi: false,
          autoBootSupported: isTv,
          watchdogOsLevel: isTv,
          offlineCachePersistent: true,
          storageQuotaMb: diskFreeMb > 0 ? diskFreeMb : 2048,
          pqcHybridV2: pqcHybridV2,
          audioLayerSupported: true,
          audioIcyTimeshift: true,
          audioAutoplayRequiresGesture: false,
          touchInteractive: hasTouchscreen && !isTv,
          remoteDpad: isTv,
          usbHidScanner: true,
        ),
      );
    }

    if (cleanOs == 'ios') {
      return DeviceCapabilitiesEnvelope(
        platform: 'ios',
        runtimeEngine: 'flutter_mpv',
        capabilities: DeviceCapabilitiesSpec(
          maxConcurrentVideos: 2,
          videoCodecs: codecs,
          hlsSupported: true,
          rtspNative: true,
          hdmiCec: false,
          autoBootSupported: false,
          watchdogOsLevel: false,
          offlineCachePersistent: true,
          storageQuotaMb: diskFreeMb > 0 ? diskFreeMb : 4096,
          pqcHybridV2: pqcHybridV2,
          audioLayerSupported: true,
          audioIcyTimeshift: true,
          audioAutoplayRequiresGesture: false,
          touchInteractive: true,
          remoteDpad: false,
        ),
      );
    }

    final desktopPlat = (cleanOs == 'macos' || cleanOs == 'windows' || cleanOs == 'linux')
        ? cleanOs
        : 'linux';
    return DeviceCapabilitiesEnvelope(
      platform: desktopPlat,
      runtimeEngine: 'flutter_mpv',
      capabilities: DeviceCapabilitiesSpec(
        maxConcurrentVideos: 4,
        videoCodecs: codecs,
        hlsSupported: true,
        rtspNative: true,
        hdmiCec: desktopPlat == 'linux' || desktopPlat == 'windows',
        ddcCi: desktopPlat == 'linux' || desktopPlat == 'windows',
        autoBootSupported: true,
        watchdogOsLevel: true,
        offlineCachePersistent: true,
        storageQuotaMb: diskFreeMb > 0 ? diskFreeMb : 8192,
        pqcHybridV2: pqcHybridV2,
        audioLayerSupported: true,
        audioIcyTimeshift: true,
        audioAutoplayRequiresGesture: false,
        touchInteractive: hasTouchscreen,
        remoteDpad: true,
        usbHidScanner: true,
      ),
    );
  }

  static Future<DeviceCapabilitiesEnvelope> detect({
    MethodChannel channel = const MethodChannel('whysignage/window_control'),
    bool supportsHevc = true,
    int diskFreeMb = 4096,
    bool pqcHybridV2 = true,
  }) async {
    var isTv = false;
    var isFireOs = false;
    var hasTouch = Platform.isIOS || Platform.isAndroid;
    var supportsAv1 = false;

    if (Platform.isAndroid) {
      try {
        final raw = await channel.invokeMapMethod<String, dynamic>('getPlatformDetails');
        if (raw != null) {
          isTv = raw['is_tv'] as bool? ?? false;
          isFireOs = raw['is_fire_os'] as bool? ?? false;
          hasTouch = raw['has_touchscreen'] as bool? ?? hasTouch;
        }
      } catch (_) {}
      try {
        final codecs = await channel.invokeMapMethod<String, dynamic>('getCodecCapabilities');
        if (codecs != null) {
          supportsHevc = codecs['hevc_hw'] as bool? ?? supportsHevc;
          supportsAv1 = codecs['av1_hw'] as bool? ?? false;
        }
      } catch (_) {}
    }

    return buildForPlatform(
      osName: Platform.operatingSystem,
      isAndroidTv: isTv,
      isFireOs: isFireOs,
      hasTouchscreen: hasTouch,
      supportsHevc: supportsHevc,
      supportsAv1: supportsAv1,
      diskFreeMb: diskFreeMb,
      pqcHybridV2: pqcHybridV2,
    );
  }
}
