import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:whysignage_player/core/i18n/app_localizations.dart';
import 'package:whysignage_player/features/onboarding/tv_boot_permission.dart';

void main() {
  const channel = MethodChannel('whysignage/window_control');
  for (final supported in [true, false]) {
    testWidgets('TV boot settings available: $supported', (tester) async {
      final messenger = tester.binding.defaultBinaryMessenger;
      var opened = false;
      messenger.setMockMethodCallHandler(channel, (call) async {
        if (call.method == 'canStartOverHome') return opened && supported;
        expect(call.method, 'openBootPermission');
        opened = true;
        return supported;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      const strings = AppLocalizations('en');
      await tester.pumpWidget(const MaterialApp(
        home: Scaffold(body: TvBootPermission(strings)),
      ));
      await tester.pumpAndSettle();
      expect(opened, isFalse);
      await tester.tap(find.text(strings.tr('boot_settings')));
      await tester.pumpAndSettle();
      expect(opened, isTrue);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pumpAndSettle();
      expect(find.text(strings.tr(supported ? 'boot_granted' : 'boot_unavailable')), findsOneWidget);
    });
  }
}
