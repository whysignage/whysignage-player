import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:whysignage_player/core/models/manifest.dart';
import 'package:whysignage_player/core/sync/ntp_clock.dart';
import 'package:whysignage_player/features/player/clock_widget.dart';
import 'package:whysignage_player/features/player/multizone_stage.dart';

class _FixedUtcClock extends NtpClock {
  final int fixedMs;
  _FixedUtcClock(this.fixedMs);

  @override
  int nowUtcMs() => fixedMs;
}

void main() {
  testWidgets('ClockWidget renders hybrid digital time and title using NtpClock timezone',
      (WidgetTester tester) async {
    // 2026-06-15T12:30:45Z -> Europe/Rome CEST = 14:30:45
    final clock = _FixedUtcClock(DateTime.utc(2026, 6, 15, 12, 30, 45).millisecondsSinceEpoch);

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SizedBox(
            width: 400,
            height: 300,
            child: ClockWidget(
              config: const ClockConfigSpec(
                mode: 'hybrid',
                style: 'modern',
                format24h: true,
                showSeconds: true,
                showDate: true,
                timezone: 'Europe/Rome',
                title: 'Milano Centrale',
              ),
              clock: clock,
            ),
          ),
        ),
      ),
    );
    await tester.pump();

    expect(find.text('Milano Centrale'), findsOneWidget);
    expect(find.text('14:30:45'), findsOneWidget);
  });

  testWidgets('MultizoneStage renders ZoneSpec.fixedItem Clock when playlistId is empty',
      (WidgetTester tester) async {
    final clock = _FixedUtcClock(DateTime.utc(2026, 1, 10, 9, 15, 0).millisecondsSinceEpoch);
    const man = Manifest(
      version: 1,
      manifestId: 'man-fixed-clk',
      workspaceId: 'ws-1',
      deviceId: 'dev-1',
      issuedAtUtc: '2026-01-10T09:15:00Z',
      template: TemplateSpec(
        id: 'tpl-fixed',
        name: 'Fixed Clock Template',
        width: 1920,
        height: 1080,
        zones: [
          ZoneSpec(
            id: 'z-clk',
            name: 'Corner Clock',
            x: 0,
            y: 0,
            w: 1,
            h: 1,
            zIndex: 1,
            audioEnabled: false,
            volume: 0,
            interactive: false,
            playlistId: '',
            fixedItem: PlaylistItemSpec(
              id: 'fix-1',
              type: 'clock',
              durationMs: 10000,
              infinite: true,
              order: 0,
              clockConfig: ClockConfigSpec(
                mode: 'digital',
                timezone: 'UTC',
                showSeconds: false,
                showDate: false,
                title: 'Sala Riunioni',
              ),
            ),
          ),
        ],
      ),
      playlists: [],
      assets: [],
    );

    await tester.pumpWidget(
      MaterialApp(
        home: SizedBox(
          width: 640,
          height: 360,
          child: MultizoneStage(
            manifest: man,
            clock: clock,
            enableMediaKit: false,
          ),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 50));

    expect(find.text('Sala Riunioni'), findsOneWidget);
    expect(find.text('09:15'), findsOneWidget);
  });

  testWidgets('MultizoneStage disables contain letterboxing when videowallTile is set',
      (WidgetTester tester) async {
    final clock = _FixedUtcClock(DateTime.utc(2026, 1, 10, 9, 0, 0).millisecondsSinceEpoch);
    const man = Manifest(
      version: 1,
      manifestId: 'man-vw',
      workspaceId: 'ws-1',
      deviceId: 'dev-1',
      issuedAtUtc: '2026-01-10T09:00:00Z',
      deviceConfig: DeviceConfigSpec(displayFit: 'contain'),
      videowallTile: VideowallTileSpec(
        wallId: 'vw-1',
        row: 0,
        col: 0,
        rows: 1,
        cols: 2,
        cropX: 0,
        cropY: 0,
        cropW: 0.48,
        cropH: 1,
        totalCanvasWidthMm: 2450,
        totalCanvasHeightMm: 680,
      ),
      template: TemplateSpec(
        id: 'vw-tpl-1',
        name: 'Wall 2x1',
        width: 1920,
        height: 533,
        zones: [
          ZoneSpec(
            id: 'vw-main',
            name: 'Wall',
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
      playlists: [
        PlaylistSpec(
          id: 'pl-1',
          name: 'Wall PL',
          syncEnabled: false,
          epochAnchorMs: 0,
          items: [
            PlaylistItemSpec(
              id: 'it-1',
              type: 'clock',
              durationMs: 10000,
              order: 0,
              clockConfig: ClockConfigSpec(mode: 'digital', timezone: 'UTC', title: 'WALL'),
            ),
          ],
        ),
      ],
      assets: [],
    );

    await tester.pumpWidget(
      MaterialApp(
        home: Center(
          child: SizedBox(
            width: 800,
            height: 450,
            child: MultizoneStage(
              manifest: man,
              clock: clock,
              enableMediaKit: false,
            ),
          ),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 50));

    // Inner zone must fill exact 800x450 wall stage without contain vertical/horizontal letterbox bands
    final clockSize = tester.getSize(find.byType(ClockWidget));
    expect(clockSize.width, 800.0);
    expect(clockSize.height, 450.0);
  });
}
