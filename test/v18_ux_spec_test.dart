import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:whysignage_player/core/models/manifest.dart';
import 'package:whysignage_player/core/sync/ntp_clock.dart';
import 'package:whysignage_player/core/sync/playback_priority.dart';
import 'package:whysignage_player/features/player/interactive_controller.dart';
import 'package:whysignage_player/features/player/multizone_stage.dart';
import 'package:whysignage_player/features/player/zone_player.dart';

class _SteppingClock extends NtpClock {
  int currentMs;
  _SteppingClock(this.currentMs);

  @override
  int nowUtcMs() => currentMs;
}

void main() {
  testWidgets('Unassigned ZonePlayer renders nothing (no zone name, mute, or icon)',
      (WidgetTester tester) async {
    const emptyZone = ZoneSpec(
      id: 'z-unassigned',
      name: 'Zona Segreta Non Assegnata',
      x: 0,
      y: 0,
      w: 1,
      h: 1,
      zIndex: 1,
      audioEnabled: false,
      volume: 0,
      interactive: false,
      playlistId: '',
    );

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SizedBox(
            width: 800,
            height: 600,
            child: ZonePlayer(
              zone: emptyZone,
              playlist: null,
              assetsById: const {},
              signedEnvelope: null,
              pinnedServerPubKey: null,
              gate: null,
              clock: _SteppingClock(1767268800000),
              enableMediaKit: false,
            ),
          ),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 50));

    expect(find.text('Zona Segreta Non Assegnata'), findsNothing);
    expect(find.text('Muto'), findsNothing);
    expect(find.byIcon(Icons.play_circle_outline), findsNothing);
  });

  test('PlaybackPriorityEngine stays permanently locked on infinite sync items', () {
    const anchorMs = 1767225600000;
    const pl = PlaylistSpec(
      id: 'pl-inf',
      name: 'Infinite PL',
      syncEnabled: true,
      epochAnchorMs: anchorMs,
      items: [
        PlaylistItemSpec(
          id: 'it-prefix',
          type: 'web',
          url: 'https://prefix.local',
          durationMs: 5000,
          order: 0,
        ),
        PlaylistItemSpec(
          id: 'it-inf',
          type: 'web',
          url: 'https://always.local',
          durationMs: 0,
          infinite: true,
          order: 1,
        ),
        PlaylistItemSpec(
          id: 'it-never',
          type: 'web',
          url: 'https://never.local',
          durationMs: 5000,
          order: 2,
        ),
      ],
    );

    final prefixDec = PlaybackPriorityEngine.resolveZonePlayback(
      nowUtc: DateTime.fromMillisecondsSinceEpoch(anchorMs + 1000, isUtc: true),
      zoneId: 'z-1',
      overrides: const [],
      basePlaylist: pl,
    );
    expect(prefixDec.playlistItem?.id, 'it-prefix');

    final infDec1 = PlaybackPriorityEngine.resolveZonePlayback(
      nowUtc: DateTime.fromMillisecondsSinceEpoch(anchorMs + 6000, isUtc: true),
      zoneId: 'z-1',
      overrides: const [],
      basePlaylist: pl,
    );
    final infDec2 = PlaybackPriorityEngine.resolveZonePlayback(
      nowUtc: DateTime.fromMillisecondsSinceEpoch(anchorMs + 86400000, isUtc: true),
      zoneId: 'z-1',
      overrides: const [],
      basePlaylist: pl,
    );
    expect(infDec1.playlistItem?.id, 'it-inf');
    expect(infDec2.playlistItem?.id, 'it-inf');
  });

  testWidgets('ZonePlayer does not advance past infinite item even when time advances',
      (WidgetTester tester) async {
    final clock = _SteppingClock(1767268800000);
    const zone = ZoneSpec(
      id: 'z-1',
      name: 'Fixed Board',
      x: 0,
      y: 0,
      w: 1,
      h: 1,
      zIndex: 1,
      audioEnabled: false,
      volume: 0,
      interactive: false,
      playlistId: 'pl-fixed',
    );
    const pl = PlaylistSpec(
      id: 'pl-fixed',
      name: 'Fixed',
      syncEnabled: false,
      epochAnchorMs: 1767225600000,
      items: [
        PlaylistItemSpec(
          id: 'it-fixed',
          type: 'audio',
          url: 'first.mp3',
          durationMs: 0,
          infinite: true,
          order: 0,
        ),
        PlaylistItemSpec(
          id: 'it-second',
          type: 'audio',
          url: 'second.mp3',
          durationMs: 1000,
          order: 1,
        ),
      ],
    );

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SizedBox(
            width: 800,
            height: 600,
            child: ZonePlayer(
              zone: zone,
              playlist: pl,
              assetsById: const {},
              signedEnvelope: null,
              pinnedServerPubKey: null,
              gate: null,
              clock: clock,
              enableMediaKit: false,
            ),
          ),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 50));
    expect(find.textContaining('first.mp3'), findsOneWidget);

    clock.currentMs += 120000;
    await tester.pump(const Duration(milliseconds: 600));
    expect(find.textContaining('first.mp3'), findsOneWidget);
    expect(find.textContaining('second.mp3'), findsNothing);
  });

  testWidgets('MultizoneStage renders zone rotation/border/radius and InteractiveController restores returnTemplateId on reset',
      (WidgetTester tester) async {
    final ctrl = InteractiveController(
      defaultLocale: 'it',
      inactivityTimeoutSec: 5,
      returnTemplateId: 'tpl-home',
    );
    addTearDown(ctrl.dispose);

    ctrl.handleDeeplink(
      Uri.parse('whysignage://template/load?id=tpl-promo'),
      sourceZoneId: 'z-1',
      allowedActions: const ['template.load'],
    );
    expect(ctrl.activeTemplateOverrideId, 'tpl-promo');

    await ctrl.resetSession();
    expect(ctrl.activeTemplateOverrideId, 'tpl-home');

    const manifest = Manifest(
      version: 1,
      manifestId: 'man-styled',
      workspaceId: 'ws-1',
      deviceId: 'dev-1',
      issuedAtUtc: '2026-11-27T15:00:00Z',
      template: TemplateSpec(
        id: 'tpl-styled',
        name: 'Styled',
        width: 1920,
        height: 1080,
        zones: [
          ZoneSpec(
            id: 'z-styled',
            name: 'Empty Rotated',
            x: 0.1,
            y: 0.1,
            w: 0.5,
            h: 0.5,
            zIndex: 1,
            rotation: 15,
            borderColor: '#38bdf8',
            borderWidth: 3,
            borderRadius: 12,
            audioEnabled: false,
            volume: 0,
            interactive: false,
            playlistId: '',
          ),
        ],
      ),
      playlists: [],
      assets: [],
    );

    await tester.pumpWidget(
      MaterialApp(
        home: SizedBox(
          width: 960,
          height: 540,
          child: MultizoneStage(
            manifest: manifest,
            signedEnvelope: null,
            pinnedServerPubKey: null,
            gate: null,
            clock: _SteppingClock(1767268800000),
            enableMediaKit: false,
          ),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 50));

    expect(find.byType(Transform), findsWidgets);
    expect(find.byType(ClipRRect), findsWidgets);
    expect(find.text('Empty Rotated'), findsNothing);
  });
}
