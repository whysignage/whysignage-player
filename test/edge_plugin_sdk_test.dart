import 'package:flutter_test/flutter_test.dart';
import 'package:whysignage_player/core/edge_ai/edge_plugin_sdk.dart';
import 'package:whysignage_player/features/player/interactive_controller.dart';

void main() {
  test('GdprPrivacyFilter blocks PII fields and allows anonymous Edge AI events', () async {
    expect(
      () => GdprPrivacyFilter.sanitize({
        'device_id': 'dev-1',
        'occupancy_count': 3,
        'face_image': 'data:image/jpeg;base64,...',
      }),
      throwsA(isA<GdprViolationException>()),
    );

    final registry = EdgePluginRegistry();
    final captured = <AnonymousEdgeEvent>[];
    final sub = registry.events.listen(captured.add);

    final ev = registry.ingestRaw(EdgeSensorKind.visionAnonymous, {
      'device_id': 'dev-1',
      'zone_id': 'lobby',
      'occupancy_count': 5,
      'dwell_ms_avg': 4200,
      'extra_ignored': 'drop-me',
    });

    await Future<void>.delayed(Duration.zero);
    expect(ev.occupancyCount, 5);
    expect(ev.dwellMsAvg, 4200);
    expect(captured, hasLength(1));
    await sub.cancel();
    await registry.dispose();
  });

  test('LocalVoiceIntentRouter enforces InteractiveController allowlist', () {
    final ctrl = InteractiveController(defaultLocale: 'it');
    final router = LocalVoiceIntentRouter(ctrl);

    final denied = router.routeIntent(
      'wayfinder:bldg-hq',
      allowedActions: ['locale.set'],
    );
    expect(denied, isFalse);
    expect(ctrl.activeWayfinderBuildingId, isNull);

    final okWayfinder = router.routeIntent(
      'wayfinder:bldg-hq',
      allowedActions: ['wayfinder.open', 'locale.set'],
    );
    expect(okWayfinder, isTrue);
    expect(ctrl.activeWayfinderBuildingId, 'bldg-hq');

    final okLocale = router.routeIntent(
      'locale:en',
      allowedActions: ['locale.set'],
    );
    expect(okLocale, isTrue);
    expect(ctrl.activeLocale, 'en');
    ctrl.dispose();
  });
}
