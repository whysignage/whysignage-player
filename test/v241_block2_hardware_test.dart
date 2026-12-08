import 'package:flutter_test/flutter_test.dart';
import 'package:whysignage_player/core/system/device_capabilities.dart';
import 'package:whysignage_player/core/system/eco_power_controller.dart';
import 'package:whysignage_player/core/triggers/scan_and_check_controller.dart';

void main() {
  test('DeviceCapabilitiesSpec serializes ddc_ci and usb_hid_scanner per platform', () {
    final linuxEnv = DeviceCapabilitiesEnvelope.buildForPlatform(osName: 'linux');
    expect(linuxEnv.capabilities.hdmiCec, isTrue);
    expect(linuxEnv.capabilities.ddcCi, isTrue);
    expect(linuxEnv.capabilities.usbHidScanner, isTrue);

    final json = linuxEnv.capabilities.toJson();
    expect(json['ddc_ci'], isTrue);
    expect(json['usb_hid_scanner'], isTrue);

    final iosEnv = DeviceCapabilitiesEnvelope.buildForPlatform(osName: 'ios');
    expect(iosEnv.capabilities.hdmiCec, isFalse);
    expect(iosEnv.capabilities.ddcCi, isFalse);
    expect(iosEnv.capabilities.usbHidScanner, isFalse);
  });

  test('EcoPowerController uses hardware CEC/DDC when supported and falls back to blackout overlay', () async {
    final supportedCtrl = EcoPowerController(
      capabilities: const DeviceCapabilitiesSpec(hdmiCec: true, ddcCi: true),
      hardwareExecutor: (proto, action, pct) async => true,
      panelWattage: 100.0,
    );
    final offState = await supportedCtrl.applyCommand(action: 'power_off');
    expect(offState.protocolUsed, equals('hdmi_cec'));
    expect(offState.fallbackApplied, isFalse);
    expect(offState.blackoutOpacity, equals(0.0));

    final dimState = await supportedCtrl.applyCommand(action: 'dim', brightnessPct: 25);
    expect(dimState.protocolUsed, equals('ddc_ci'));
    expect(dimState.mode, equals('dimmed'));

    // Unsupported TV/browser profile automatically falls back to transparent #000000 blackout
    final fallbackCtrl = EcoPowerController(
      capabilities: const DeviceCapabilitiesSpec(hdmiCec: false, ddcCi: false),
      panelWattage: 65.0,
    );
    final fbOff = await fallbackCtrl.applyCommand(action: 'power_off');
    expect(fbOff.protocolUsed, equals('blackout_fallback'));
    expect(fbOff.fallbackApplied, isTrue);
    expect(fbOff.blackoutOpacity, equals(1.0));

    final fbDim = await fallbackCtrl.applyCommand(action: 'dim', brightnessPct: 30);
    expect(fbDim.protocolUsed, equals('blackout_fallback'));
    expect(fbDim.blackoutOpacity, closeTo(0.7, 0.001));

    fallbackCtrl.recordSavings(durationHours: 10.0, overrideBrightnessPct: 0);
    expect(fallbackCtrl.totalKwhSaved, closeTo(0.65, 0.001));
  });

  test('ScanAndCheckController scans 25,000 SKUs in under 20ms and resets after idle timer', () async {
    var returnedToIdle = false;
    final scans = <ScanLookupResult>[];
    final ctrl = ScanAndCheckController(
      displayTimeoutSec: 1,
      onLookup: scans.add,
      onIdleTimeout: () => returnedToIdle = true,
    );

    final bulk = List<ScanCatalogItem>.generate(
      25000,
      (i) => ScanCatalogItem(
        barcode: '800100${i.toString().padLeft(7, '0')}',
        name: 'Product $i',
        priceCents: 100 + i,
      ),
    );
    ctrl.loadCatalog(bulk);
    expect(ctrl.catalogSize, equals(25000));

    var t = DateTime.utc(2026, 12, 8, 10, 0, 0);
    const targetCode = '8001000024999';
    for (final ch in targetCode.split('')) {
      ctrl.handleKey(character: ch, timestamp: t);
      t = t.add(const Duration(milliseconds: 10));
    }
    ctrl.handleKey(isEnter: true, timestamp: t);

    expect(scans.length, equals(1));
    expect(scans.first.found, isTrue);
    expect(scans.first.item!.name, equals('Product 24999'));
    expect(scans.first.latencyUs, lessThan(20000));

    await Future<void>.delayed(const Duration(milliseconds: 1150));
    expect(returnedToIdle, isTrue);
    expect(ctrl.activeResult, isNull);
    ctrl.dispose();
  });
}
