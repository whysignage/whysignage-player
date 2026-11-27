import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:whysignage_player/core/models/manifest.dart';
import 'package:whysignage_player/core/sync/ntp_clock.dart';
import 'package:whysignage_player/core/system/system_telemetry.dart';
import 'package:whysignage_player/features/player/data_bound_widget.dart';
import 'package:whysignage_player/features/player/multizone_stage.dart';

class _FixedClock extends NtpClock {
  @override
  int nowUtcMs() => 1767268800000;
}

void main() {
  testWidgets('DataBoundWidget renders table, menu, cards and ticker layouts offline',
      (tester) async {
    const source = DataSourceSnapshotSpec(
      id: 'ds-1',
      name: 'Caffetteria',
      kind: 'manual',
      syncedAt: '2026-11-27T10:30:00Z',
      cachedRows: [
        {'prodotto': 'Espresso', 'descrizione': 'Arabica', 'prezzo': '1.30€'},
        {'prodotto': 'Cappuccino', 'descrizione': 'Latte fresco', 'prezzo': '1.80€'},
      ],
    );

    for (final layout in ['table', 'menu', 'cards', 'ticker']) {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SizedBox(
              width: 900,
              height: 500,
              child: DataBoundWidget(
                source: source,
                layout: layout,
                title: 'Menu Del Giorno',
              ),
            ),
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 50));
      expect(find.textContaining('Menu Del Giorno'), findsWidgets);
      if (layout == 'ticker') {
        expect(find.textContaining('Espresso — Arabica — 1.30€'), findsWidgets);
      } else {
        expect(find.text('Espresso'), findsOneWidget);
      }
    }
  });

  testWidgets('MultizoneStage renders fullscreen Priority 1 EmergencyAlertBanner and custom White-Label fallback',
      (tester) async {
    const emergencyManifest = Manifest(
      version: 1,
      manifestId: 'man-emg',
      workspaceId: 'ws-1',
      deviceId: 'dev-1',
      issuedAtUtc: '2026-11-27T10:00:00Z',
      template: TemplateSpec(
        id: 'tpl-1',
        name: 'Main',
        width: 1920,
        height: 1080,
        zones: [
          ZoneSpec(
            id: 'z-1',
            name: 'Z1',
            x: 0,
            y: 0,
            w: 1,
            h: 1,
            zIndex: 1,
            audioEnabled: false,
            volume: 0,
            interactive: false,
            playlistId: 'pl-1',
          ),
        ],
      ),
      playlists: [],
      assets: [],
      zoneOverrides: [
        ZoneOverrideSpec(
          id: 'ov-emg',
          name: 'Evacuazione Immediata',
          zoneId: '*',
          type: 'emergency',
          url: 'emergency://critical?body=Raggiungere%20uscita%20Nord',
          priority: 1,
          enabled: true,
        ),
      ],
    );

    await tester.pumpWidget(
      MaterialApp(
        home: MultizoneStage(
          manifest: emergencyManifest,
          clock: _FixedClock(),
          enableMediaKit: false,
        ),
      ),
    );
    await tester.pump();
    expect(find.text('PRIORITY 1 • AVVISO PRIORITARIO'), findsOneWidget);
    expect(find.text('Evacuazione Immediata'), findsOneWidget);
    expect(find.text('Raggiungere uscita Nord'), findsOneWidget);

    const whiteLabelManifest = Manifest(
      version: 1,
      manifestId: 'man-wl',
      workspaceId: 'ws-1',
      deviceId: 'dev-1',
      issuedAtUtc: '2026-11-27T10:00:00Z',
      template: TemplateSpec(
        id: 'fallback',
        name: 'Fallback',
        width: 1920,
        height: 1080,
        zones: [],
      ),
      playlists: [],
      assets: [],
      fallback: FallbackSpec(
        mode: 'built_in_brand',
        label: 'Acme Retail TV',
        subtitle: 'Display pronto in attesa di palinsesto',
        primaryColor: '#0ea5e9',
        hidePoweredBy: true,
      ),
    );

    await tester.pumpWidget(
      MaterialApp(
        home: MultizoneStage(
          manifest: whiteLabelManifest,
          clock: _FixedClock(),
          enableMediaKit: false,
        ),
      ),
    );
    await tester.pump();
    expect(find.text('Acme Retail TV'), findsOneWidget);
    expect(find.text('Display pronto in attesa di palinsesto'), findsOneWidget);
    expect(find.text('Powered by WhySignage'), findsNothing);
  });

  test('SystemTelemetryCollector parses Linux /proc/stat delta and /proc/meminfo accurately', () {
    const stat1 = 'cpu  100 10 40 850 0 0 0 0 0 0\ncpu0 50 5 20 425\n';
    const stat2 = 'cpu  150 10 65 1075 0 0 0 0 0 0\ncpu0 75 5 35 535\n';
    final t1 = SystemTelemetryCollector.parseLinuxProcStatCpu(stat1);
    final t2 = SystemTelemetryCollector.parseLinuxProcStatCpu(stat2);
    // Delta active = (150+10+65)-(100+10+40) = 75; Delta total = 300 => 25.0%
    expect(SystemTelemetryCollector.parseLinuxProcStatDelta(t1, t2), equals(25.0));

    const meminfo = 'MemTotal:       16384000 kB\nMemFree:         2048000 kB\nMemAvailable:    8192000 kB\n';
    expect(SystemTelemetryCollector.parseLinuxMemInfoAvailableMb(meminfo), equals(8000));
  });
}
