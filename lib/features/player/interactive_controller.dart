import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../core/analytics/pop_recorder.dart';

typedef SessionResetCallback = Future<void> Function();
typedef CustomEventCallback = void Function(
  String zoneId,
  String name,
  String meta,
);

/// Manages interactive whysignage:// deeplink actions, locale switching, and inactivity auto-reset.
class InteractiveController extends ChangeNotifier {
  String defaultLocale;
  int inactivityTimeoutSec;
  String? returnTemplateId;
  final PopRecorder? recorder;
  String deviceId;
  final SessionResetCallback? onSessionReset;
  final CustomEventCallback? onCustomEvent;

  final Map<String, String> _zonePlaylistOverrides = {};
  final Map<String, bool> _zoneMuteOverrides = {};
  final Map<String, int> _zoneVolumeOverrides = {};
  String? _activeTemplateOverrideId;
  String? _activeWayfinderBuildingId;
  String? _activeWayfinderDestId;
  int? _sessionTimeoutOverrideSec;
  int _sessionResetVersion = 0;
  String _activeLocale;
  Timer? _inactivityTimer;
  DateTime? _sessionStartedAt;

  InteractiveController({
    this.defaultLocale = 'it',
    this.inactivityTimeoutSec = 0,
    this.returnTemplateId,
    this.recorder,
    this.deviceId = '',
    this.onSessionReset,
    this.onCustomEvent,
  }) : _activeLocale = defaultLocale;

  String get activeLocale => _activeLocale;
  String? get activeTemplateOverrideId => _activeTemplateOverrideId;
  String? get activeWayfinderBuildingId => _activeWayfinderBuildingId;
  String? get activeWayfinderDestId => _activeWayfinderDestId;
  int get effectiveInactivityTimeoutSec =>
      _sessionTimeoutOverrideSec ?? inactivityTimeoutSec;
  int get sessionResetVersion => _sessionResetVersion;

  void reconfigure({
    String? defaultLocale,
    int? inactivityTimeoutSec,
    String? returnTemplateId,
  }) {
    var changed = false;
    if (defaultLocale != null &&
        defaultLocale.isNotEmpty &&
        defaultLocale != this.defaultLocale) {
      this.defaultLocale = defaultLocale;
      if (_sessionStartedAt == null) {
        _activeLocale = this.defaultLocale;
      }
      changed = true;
    }
    if (inactivityTimeoutSec != null &&
        inactivityTimeoutSec >= 0 &&
        inactivityTimeoutSec != this.inactivityTimeoutSec) {
      this.inactivityTimeoutSec = inactivityTimeoutSec;
      changed = true;
    }
    final normalizedRet =
        (returnTemplateId != null && returnTemplateId.trim().isNotEmpty)
        ? returnTemplateId.trim()
        : null;
    if (normalizedRet != this.returnTemplateId) {
      this.returnTemplateId = normalizedRet;
      changed = true;
    }
    if (changed) notifyListeners();
  }

  void closeWayfinder() {
    _activeWayfinderBuildingId = null;
    _activeWayfinderDestId = null;
    notifyListeners();
  }

  String? playlistOverrideFor(String zoneId) => _zonePlaylistOverrides[zoneId];
  bool? muteOverrideFor(String zoneId) => _zoneMuteOverrides[zoneId];
  int? volumeOverrideFor(String zoneId) => _zoneVolumeOverrides[zoneId];

  static bool isActionAllowed(Uri uri, List<String> allowedActions) {
    if (uri.scheme != 'whysignage') return false;
    final pathJoined = uri.pathSegments.join('.');
    final actionKey = pathJoined.isEmpty ? uri.host : '${uri.host}.$pathJoined';
    // Support both exact ("playlist.switch") and prefix ("zone.audio" matching "zone/mute" & "zone/volume")
    if (allowedActions.contains('*') || allowedActions.contains(actionKey)) {
      return true;
    }
    if ((actionKey == 'zone.mute' || actionKey == 'zone.volume') &&
        allowedActions.contains('zone.audio')) {
      return true;
    }
    if (actionKey == 'event.emit' && allowedActions.contains('events.emit')) {
      return true;
    }
    if ((actionKey == 'ai' || actionKey.startsWith('ai.')) &&
        (allowedActions.contains('ai') ||
            allowedActions.contains('ai.*') ||
            allowedActions.contains('ai.vision.anonymous') ||
            allowedActions.contains('ai.voice.local'))) {
      return true;
    }
    if ((actionKey == 'sensors' || actionKey.startsWith('sensors.')) &&
        (allowedActions.contains('sensors') ||
            allowedActions.contains('sensors.*') ||
            allowedActions.contains('sensors.read'))) {
      return true;
    }
    if ((actionKey == 'kv' ||
            actionKey.startsWith('kv.') ||
            actionKey == 'storage' ||
            actionKey.startsWith('storage.')) &&
        (allowedActions.contains('kv') ||
            allowedActions.contains('kv.*') ||
            allowedActions.contains('storage') ||
            allowedActions.contains('storage.*') ||
            allowedActions.contains('storage.kv') ||
            allowedActions.contains('kv.storage'))) {
      return true;
    }
    if ((actionKey == 'http' ||
            actionKey.startsWith('http.') ||
            actionKey == 'network' ||
            actionKey.startsWith('network.')) &&
        (allowedActions.contains('http') ||
            allowedActions.contains('http.*') ||
            allowedActions.contains('network') ||
            allowedActions.contains('network.*') ||
            allowedActions.contains('network.http'))) {
      return true;
    }
    if ((actionKey == 'videowall' ||
            actionKey.startsWith('videowall.') ||
            actionKey == 'sync' ||
            actionKey.startsWith('sync.')) &&
        (allowedActions.contains('videowall') ||
            allowedActions.contains('videowall.*') ||
            allowedActions.contains('sync') ||
            allowedActions.contains('sync.*'))) {
      return true;
    }
    return false;
  }

  void setLocale(String locale) {
    _activeLocale = locale;
    touchActivity(zoneId: 'system', eventType: 'locale_change');
    notifyListeners();
  }

  void touchActivity({
    String zoneId = 'main',
    String contentId = '',
    String eventType = 'tap',
    String deeplinkUri = '',
    double? xNorm,
    double? yNorm,
  }) {
    _sessionStartedAt ??= DateTime.now().toUtc();
    recorder?.recordInteraction(
      TouchInteractionEntry(
        deviceId: deviceId,
        zoneId: zoneId,
        contentId: contentId,
        eventType: eventType,
        deeplinkUri: deeplinkUri,
        xNorm: xNorm?.clamp(0.0, 1.0),
        yNorm: yNorm?.clamp(0.0, 1.0),
        occurredAtUtc: DateTime.now().toUtc().toIso8601String(),
      ),
    );
    _armInactivityTimer();
  }

  bool handleDeeplink(
    Uri uri, {
    required String sourceZoneId,
    required List<String> allowedActions,
  }) {
    if (!isActionAllowed(uri, allowedActions)) {
      return false;
    }
    final actionKey = uri.pathSegments.isEmpty
        ? uri.host
        : '${uri.host}.${uri.pathSegments.join('.')}';

    switch (actionKey) {
      case 'playlist.switch':
        final z = uri.queryParameters['zone'] ?? sourceZoneId;
        final id = uri.queryParameters['id'] ?? '';
        if (id.isNotEmpty) {
          _zonePlaylistOverrides[z] = id;
        }
        break;
      case 'template.load':
        final id = uri.queryParameters['id'] ?? '';
        if (id.isNotEmpty) {
          _activeTemplateOverrideId = id;
        }
        final customTimeout = int.tryParse(
          uri.queryParameters['timeout'] ?? '',
        );
        if (customTimeout != null && customTimeout > 0) {
          _sessionTimeoutOverrideSec = customTimeout;
        }
        break;
      case 'zone.mute':
        final z = uri.queryParameters['zone'] ?? sourceZoneId;
        final muted = uri.queryParameters['muted'] == 'true';
        _zoneMuteOverrides[z] = muted;
        break;
      case 'zone.volume':
        final z = uri.queryParameters['zone'] ?? sourceZoneId;
        final vol = int.tryParse(uri.queryParameters['volume'] ?? '');
        if (vol != null) {
          _zoneVolumeOverrides[z] = vol.clamp(0, 100);
        }
        break;
      case 'locale.set':
        final lang =
            uri.queryParameters['lang'] ??
            uri.queryParameters['loc'] ??
            defaultLocale;
        _activeLocale = lang;
        break;
      case 'wayfinder.open':
        final bldgId =
            uri.queryParameters['building'] ??
            uri.queryParameters['id'] ??
            'default';
        _activeWayfinderBuildingId = bldgId;
        final dest =
            (uri.queryParameters['dest'] ?? uri.queryParameters['to'] ?? '')
                .trim();
        _activeWayfinderDestId = dest.isEmpty ? null : dest;
        break;
      case 'event.emit':
        final evName = (uri.queryParameters['name'] ?? '').trim();
        final evMeta = (uri.queryParameters['meta'] ?? '').trim();
        onCustomEvent?.call(sourceZoneId, evName, evMeta);
        touchActivity(
          zoneId: sourceZoneId,
          contentId: evName,
          eventType: 'custom_event',
          deeplinkUri: uri.toString(),
        );
        notifyListeners();
        return true;
      default:
        if (actionKey == 'ai' ||
            actionKey.startsWith('ai.') ||
            actionKey == 'sensors' ||
            actionKey.startsWith('sensors.')) {
          final meta = uri.queryParameters.isEmpty
              ? ''
              : uri.queryParameters.entries
                    .map((e) => '${e.key}=${e.value}')
                    .join('&');
          onCustomEvent?.call(sourceZoneId, actionKey, meta);
        }
        break;
    }

    touchActivity(
      zoneId: sourceZoneId,
      eventType: 'deeplink',
      deeplinkUri: uri.toString(),
    );
    notifyListeners();
    return true;
  }

  void _armInactivityTimer() {
    _inactivityTimer?.cancel();
    final timeoutSec = effectiveInactivityTimeoutSec;
    if (timeoutSec <= 0) return;
    _inactivityTimer = Timer(
      Duration(seconds: timeoutSec),
      () => resetSession(),
    );
  }

  Future<void> resetSession() async {
    _inactivityTimer?.cancel();
    final now = DateTime.now().toUtc();
    final sessionMs = _sessionStartedAt != null
        ? now.difference(_sessionStartedAt!).inMilliseconds
        : 0;
    _sessionStartedAt = null;

    _zonePlaylistOverrides.clear();
    _zoneMuteOverrides.clear();
    _zoneVolumeOverrides.clear();
    _activeTemplateOverrideId =
        (returnTemplateId != null && returnTemplateId!.isNotEmpty)
        ? returnTemplateId
        : null;
    _activeWayfinderBuildingId = null;
    _activeWayfinderDestId = null;
    _sessionTimeoutOverrideSec = null;
    _activeLocale = defaultLocale;
    _sessionResetVersion++;

    if (recorder != null) {
      await recorder!.recordInteraction(
        TouchInteractionEntry(
          deviceId: deviceId,
          zoneId: 'system',
          eventType: 'session_end',
          sessionDurationMs: sessionMs,
          occurredAtUtc: now.toIso8601String(),
        ),
      );
    }
    if (onSessionReset != null) {
      await onSessionReset!();
    }
    notifyListeners();
  }

  @override
  void dispose() {
    _inactivityTimer?.cancel();
    super.dispose();
  }
}
