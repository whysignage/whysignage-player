import 'package:flutter/services.dart';

/// Maximum horizontal error (meters) accepted for automatic OS geolocation.
const double kMaxPreciseLocationAccuracyMeters = 150.0;

enum GeolocationStatus {
  ok,
  denied,
  disabled,
  unavailable,
  timeout,
}

GeolocationStatus _parseGeolocationStatus(String? raw) {
  switch (raw?.trim().toLowerCase()) {
    case 'ok':
      return GeolocationStatus.ok;
    case 'denied':
      return GeolocationStatus.denied;
    case 'disabled':
      return GeolocationStatus.disabled;
    case 'timeout':
      return GeolocationStatus.timeout;
    default:
      return GeolocationStatus.unavailable;
  }
}

class DeviceLocationFix {
  final GeolocationStatus status;
  final double? lat;
  final double? lng;
  final double? accuracyMeters;
  final String source;
  final String? errorMessage;

  const DeviceLocationFix({
    required this.status,
    this.lat,
    this.lng,
    this.accuracyMeters,
    this.source = 'os_location',
    this.errorMessage,
  });

  factory DeviceLocationFix.fromChannelMap(Map<Object?, Object?> raw) {
    final status = _parseGeolocationStatus(raw['status']?.toString());
    final latNum = raw['lat'];
    final lngNum = raw['lng'];
    final accNum = raw['accuracy_meters'];
    return DeviceLocationFix(
      status: status,
      lat: latNum is num ? latNum.toDouble() : null,
      lng: lngNum is num ? lngNum.toDouble() : null,
      accuracyMeters: accNum is num ? accNum.toDouble() : null,
      source: raw['source']?.toString() ?? 'os_location',
      errorMessage: raw['error']?.toString(),
    );
  }

  /// Returns true only when the OS returned valid finite coordinates within [maxAccuracyMeters].
  bool isPrecise({
    double maxAccuracyMeters = kMaxPreciseLocationAccuracyMeters,
  }) {
    if (status != GeolocationStatus.ok) return false;
    final latitude = lat;
    final longitude = lng;
    final accuracy = accuracyMeters;
    if (latitude == null || longitude == null || accuracy == null) return false;
    if (!latitude.isFinite || !longitude.isFinite || !accuracy.isFinite) {
      return false;
    }
    if (latitude < -90 || latitude > 90 || longitude < -180 || longitude > 180) {
      return false;
    }
    if (latitude == 0.0 && longitude == 0.0) return false;
    return accuracy > 0 && accuracy <= maxAccuracyMeters;
  }

  Map<String, dynamic> toReportPayload({required bool force}) => {
        'status': status.name,
        if (lat != null) 'lat': lat,
        if (lng != null) 'lng': lng,
        if (accuracyMeters != null) 'accuracy_meters': accuracyMeters,
        'source': source,
        'force': force,
      };
}

/// Requests OS-provided geolocation from the native host runner.
class DeviceGeolocationBridge {
  static const MethodChannel defaultChannel =
      MethodChannel('whysignage/geolocation');

  final MethodChannel _channel;

  const DeviceGeolocationBridge([MethodChannel? channel])
      : _channel = channel ?? defaultChannel;

  Future<DeviceLocationFix> getCurrentLocation({
    double maxAccuracyMeters = kMaxPreciseLocationAccuracyMeters,
    int timeoutSec = 10,
  }) async {
    try {
      final raw = await _channel.invokeMapMethod<Object?, Object?>(
        'getCurrentLocation',
        {
          'max_accuracy_meters': maxAccuracyMeters,
          'timeout_sec': timeoutSec,
        },
      );
      if (raw == null) {
        return const DeviceLocationFix(status: GeolocationStatus.unavailable);
      }
      return DeviceLocationFix.fromChannelMap(raw);
    } on MissingPluginException {
      return const DeviceLocationFix(status: GeolocationStatus.unavailable);
    } on PlatformException catch (e) {
      return DeviceLocationFix(
        status: GeolocationStatus.unavailable,
        errorMessage: e.message,
      );
    }
  }
}
