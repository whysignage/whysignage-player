import 'package:flutter_test/flutter_test.dart';
import 'package:whysignage_player/core/cache/html5_bundle_server.dart';
import 'package:whysignage_player/core/system/device_capabilities.dart';
import 'package:whysignage_player/core/system/eco_power_controller.dart';
import 'package:whysignage_player/core/triggers/scan_and_check_controller.dart';
import 'package:whysignage_player/features/player/signage_webview.dart';

void main() {
  test('EcoPowerController.matchesTargetDevice filters targeted device_id cleanly', () {
    expect(EcoPowerController.matchesTargetDevice('dev-other', 'dev-mine'), isFalse);
    expect(EcoPowerController.matchesTargetDevice('dev-mine', 'dev-mine'), isTrue);
    expect(EcoPowerController.matchesTargetDevice('*', 'dev-mine'), isTrue);
    expect(EcoPowerController.matchesTargetDevice('', 'dev-mine'), isTrue);
    expect(EcoPowerController.matchesTargetDevice('all', 'dev-mine'), isTrue);
    expect(EcoPowerController.matchesTargetDevice('dev-other', null), isFalse);
    expect(EcoPowerController.matchesTargetDevice('dev-other', ''), isFalse);
  });

  test('kWhySignageSdkJs exposes __wsBridgeEmit before re-init guard and dispatches CustomEvent', () {
    final emitIdx = kWhySignageSdkJs.indexOf('window.__wsBridgeEmit');
    final guardIdx = kWhySignageSdkJs.indexOf('if (existing.__initialized && !nativeCapability)');
    expect(emitIdx, greaterThan(-1));
    expect(guardIdx, greaterThan(emitIdx));
    expect(kWhySignageSdkJs, contains("CustomEvent('whysignage:' + event"));
  });

  test('ScanAndCheckController forwards lookups to SignageWebView.globalEventsStream', () async {
    final received = <Map<String, dynamic>>[];
    final sub = SignageWebView.globalEventsStream.listen(received.add);
    addTearDown(() => sub.cancel());

    final ctrl = ScanAndCheckController(
      displayTimeoutSec: 5,
      onLookup: (res) {
        SignageWebView.emitGlobalEvent('barcode_scanned', {
          'barcode': res.barcode,
          'found': res.found,
          if (res.item != null) 'name': res.item!.name,
        });
      },
    );
    ctrl.loadCatalog(const [
      ScanCatalogItem(
        barcode: '8001120001234',
        sku: 'SKU1',
        name: 'Espresso Pods',
        priceCents: 890,
      ),
    ]);

    final res = ctrl.lookupCode('8001120001234');
    await Future<void>.delayed(Duration.zero);

    expect(res.found, isTrue);
    expect(received.length, equals(1));
    expect(received.first['event'], equals('barcode_scanned'));
    expect(received.first['payload']['barcode'], equals('8001120001234'));
    expect(received.first['payload']['name'], equals('Espresso Pods'));
    ctrl.dispose();

    final eco = EcoPowerController(
      capabilities: const DeviceCapabilitiesSpec(hdmiCec: false, ddcCi: false),
    );
    final dim = await eco.applyCommand(action: 'dim', brightnessPct: 40);
    expect(dim.blackoutOpacity, closeTo(0.6, 0.01));
  });
}
