import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:whysignage_player/core/analytics/pop_recorder.dart';
import 'package:whysignage_player/features/player/interactive_controller.dart';

void main() {
  test('InteractiveController enforces allowlist, handles deeplinks, and resets on inactivity',
      () async {
    final tmp = await Directory.systemTemp.createTemp('ws_interactive_');
    addTearDown(() => tmp.delete(recursive: true));

    final recorder = PopRecorder(tmp);
    var sessionResetCalls = 0;

    final ctrl = InteractiveController(
      defaultLocale: 'it',
      inactivityTimeoutSec: 1,
      recorder: recorder,
      deviceId: 'dev-1',
      onSessionReset: () async {
        sessionResetCalls++;
      },
    );
    addTearDown(ctrl.dispose);

    // 1. Disallowed deeplink is rejected
    final rejected = ctrl.handleDeeplink(
      Uri.parse('whysignage://template/load?id=secret'),
      sourceZoneId: 'z1',
      allowedActions: const ['playlist.switch', 'zone.audio', 'locale.set'],
    );
    expect(rejected, false);
    expect(ctrl.activeTemplateOverrideId, isNull);

    // 2. Allowed deeplinks update zone playlist, mute, and locale
    expect(
      ctrl.handleDeeplink(
        Uri.parse('whysignage://playlist/switch?zone=z1&id=promo_estate'),
        sourceZoneId: 'z1',
        allowedActions: const ['playlist.switch', 'zone.audio', 'locale.set'],
      ),
      true,
    );
    expect(
      ctrl.handleDeeplink(
        Uri.parse('whysignage://zone/mute?zone=z1&muted=false'),
        sourceZoneId: 'z1',
        allowedActions: const ['playlist.switch', 'zone.audio', 'locale.set'],
      ),
      true,
    );
    expect(
      ctrl.handleDeeplink(
        Uri.parse('whysignage://locale/set?lang=ar'),
        sourceZoneId: 'z1',
        allowedActions: const ['playlist.switch', 'zone.audio', 'locale.set'],
      ),
      true,
    );

    expect(ctrl.playlistOverrideFor('z1'), 'promo_estate');
    expect(ctrl.muteOverrideFor('z1'), false);
    expect(ctrl.activeLocale, 'ar');

    // 3. Wait for inactivity timeout -> resets overrides, restores 'it', fires WebView cleanup & session_end
    await Future<void>.delayed(const Duration(milliseconds: 1200));
    expect(ctrl.playlistOverrideFor('z1'), isNull);
    expect(ctrl.muteOverrideFor('z1'), isNull);
    expect(ctrl.activeLocale, 'it');
    expect(sessionResetCalls, 1);
    expect(recorder.pendingInteractions.any((e) => e.eventType == 'session_end'), true);
  });
}
