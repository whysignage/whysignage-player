import 'device_capabilities.dart';

typedef HardwarePowerCommand = Future<bool> Function(
  String protocol,
  String action,
  int brightnessPct,
);

class EcoPowerState {
  final String mode; // active | dimmed | standby | blackout_overlay
  final String protocolUsed;
  final double blackoutOpacity;
  final int brightnessPct;
  final bool fallbackApplied;

  const EcoPowerState({
    required this.mode,
    required this.protocolUsed,
    required this.blackoutOpacity,
    required this.brightnessPct,
    required this.fallbackApplied,
  });
}

class EcoPowerController {
  final DeviceCapabilitiesSpec capabilities;
  final HardwarePowerCommand? hardwareExecutor;
  final double panelWattage;
  final double kwhTariffEur;
  final double co2KgPerKwh;

  EcoPowerState _state = const EcoPowerState(
    mode: 'active',
    protocolUsed: 'none',
    blackoutOpacity: 0.0,
    brightnessPct: 100,
    fallbackApplied: false,
  );
  double _savedKwh = 0.0;
  double _savedEur = 0.0;
  double _savedCo2Kg = 0.0;

  EcoPowerController({
    required this.capabilities,
    this.hardwareExecutor,
    this.panelWattage = 65.0,
    this.kwhTariffEur = 0.28,
    this.co2KgPerKwh = 0.256,
  });

  /// Returns true when a workspace `power_control` / `dim_level` broadcast targets this device
  /// (`""`, `"*"`, `"all"`, or exact [ownDeviceId] match).
  static bool matchesTargetDevice(String? targetDeviceId, String? ownDeviceId) {
    final target = (targetDeviceId ?? '').trim();
    if (target.isEmpty || target == '*' || target.toLowerCase() == 'all') {
      return true;
    }
    final own = (ownDeviceId ?? '').trim();
    if (own.isEmpty) {
      return false;
    }
    return target == own;
  }

  EcoPowerState get state => _state;
  double get totalKwhSaved => _savedKwh;
  double get totalEurSaved => _savedEur;
  double get totalCo2KgSaved => _savedCo2Kg;

  /// Executes power_off, power_on, or dim using CEC / DDC-CI if supported,
  /// automatically falling back to a transparent #000000 blackout/dim overlay.
  Future<EcoPowerState> applyCommand({
    required String action,
    int brightnessPct = 30,
  }) async {
    final cleanAction = action.trim().toLowerCase();
    final targetBrightness = cleanAction == 'power_on'
        ? 100
        : (cleanAction == 'power_off' ? 0 : brightnessPct.clamp(0, 100));

    String candidateProto = 'blackout_fallback';
    if ((cleanAction == 'power_off' || cleanAction == 'power_on') &&
        capabilities.hdmiCec) {
      candidateProto = 'hdmi_cec';
    } else if (cleanAction == 'dim' && capabilities.ddcCi) {
      candidateProto = 'ddc_ci';
    }

    var hwSucceeded = false;
    if (candidateProto != 'blackout_fallback' && hardwareExecutor != null) {
      try {
        hwSucceeded = await hardwareExecutor!(
          candidateProto,
          cleanAction,
          targetBrightness,
        );
      } catch (_) {
        hwSucceeded = false;
      }
    }

    if (hwSucceeded) {
      _state = EcoPowerState(
        mode: cleanAction == 'power_on'
            ? 'active'
            : (cleanAction == 'power_off' ? 'standby' : 'dimmed'),
        protocolUsed: candidateProto,
        blackoutOpacity: 0.0,
        brightnessPct: targetBrightness,
        fallbackApplied: false,
      );
      return _state;
    }

    // Automatic capability-aware blackout overlay (#000000) fallback
    final overlayOpacity = cleanAction == 'power_on'
        ? 0.0
        : (cleanAction == 'power_off'
            ? 1.0
            : (100 - targetBrightness) / 100.0);

    _state = EcoPowerState(
      mode: cleanAction == 'power_on' ? 'active' : 'blackout_overlay',
      protocolUsed: 'blackout_fallback',
      blackoutOpacity: overlayOpacity,
      brightnessPct: targetBrightness,
      fallbackApplied: cleanAction != 'power_on',
    );
    return _state;
  }

  /// Accumulates ESG energy savings across dimmed/off intervals.
  void recordSavings({
    required double durationHours,
    int? overrideBrightnessPct,
  }) {
    if (durationHours <= 0) return;
    final b = overrideBrightnessPct ?? _state.brightnessPct;
    final factor = (100 - b.clamp(0, 100)) / 100.0;
    final kwh = (panelWattage / 1000.0) * durationHours * factor;
    _savedKwh += kwh;
    _savedEur += kwh * kwhTariffEur;
    _savedCo2Kg += kwh * co2KgPerKwh;
  }
}
