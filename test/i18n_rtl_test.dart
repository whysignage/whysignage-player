import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:whysignage_player/core/i18n/app_localizations.dart';
import 'package:whysignage_player/core/models/manifest.dart';
import 'package:whysignage_player/core/sync/ntp_clock.dart';
import 'package:whysignage_player/features/player/interactive_controller.dart';
import 'package:whysignage_player/features/player/multizone_stage.dart';

void main() {
  test('AppLocalizations translates it, en, ar and flags RTL for Arabic', () {
    const itLoc = AppLocalizations('it');
    const enLoc = AppLocalizations('en');
    const arLoc = AppLocalizations('ar');

    expect(itLoc.isRtl, false);
    expect(enLoc.tr('connect'), 'Connect & Generate Code');
    expect(arLoc.isRtl, true);
    expect(arLoc.textDirection, TextDirection.rtl);
    expect(arLoc.tr('app_title'), 'مشغل WhySignage');
  });

  testWidgets('MultizoneStage switches to RTL Directionality when active locale is ar',
      (tester) async {
    final ctrl = InteractiveController(defaultLocale: 'ar');
    addTearDown(ctrl.dispose);

    await tester.pumpWidget(
      MaterialApp(
        home: MultizoneStage(
          manifest: const Manifest(
            version: 1,
            manifestId: 'm1',
            workspaceId: 'w1',
            deviceId: 'd1',
            issuedAtUtc: '2026-11-26T12:00:00Z',
            locale: 'ar',
            template: TemplateSpec(
              id: 't1',
              name: 'Empty',
              width: 1920,
              height: 1080,
              zones: [],
            ),
            playlists: [],
            assets: [],
          ),
          clock: NtpClock(),
          enableMediaKit: false,
          interactiveController: ctrl,
        ),
      ),
    );

    final dirWidget = tester.widget<Directionality>(find.byType(Directionality).last);
    expect(dirWidget.textDirection, TextDirection.rtl);
  });
}
