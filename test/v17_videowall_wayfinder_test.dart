import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:whysignage_player/core/models/manifest.dart';
import 'package:whysignage_player/core/sync/ntp_clock.dart';
import 'package:whysignage_player/core/wayfinder/wayfinder_models.dart';
import 'package:whysignage_player/features/player/zone_player.dart';
import 'package:whysignage_player/features/wayfinder/wayfinder_view.dart';

class _FixedClock extends NtpClock {
  @override
  int nowUtcMs() => 1767268800000;
}

void main() {
  test('Manifest parses videowall_tile, wayfinder_buildings, and wayfinder playlist item', () {
    final manifest = Manifest.fromJson({
      'version': 1,
      'manifest_id': 'man-vw-wf',
      'workspace_id': 'ws-1',
      'device_id': 'dev-1',
      'issued_at_utc': '2026-11-27T12:00:00Z',
      'videowall_tile': {
        'wall_id': 'vw-1',
        'wall_name': 'Lobby 2x2',
        'row': 1,
        'col': 1,
        'rows': 2,
        'cols': 2,
        'crop_x': 0.502488,
        'crop_y': 0.504950,
        'crop_w': 0.497512,
        'crop_h': 0.495050,
      },
      'wayfinder_buildings': [
        {
          'id': 'bldg-hq',
          'name': 'Campus Centrale',
          'default_locale': 'it',
          'floors': [
            {
              'id': 'f0',
              'level': 0,
              'label': 'Piano Terra',
              'width_m': 50.0,
              'height_m': 30.0,
            }
          ],
          'nodes': [
            {
              'id': 'kiosk-0',
              'floor_id': 'f0',
              'x': 5.0,
              'y': 10.0,
              'kind': 'kiosk',
              'accessible': true,
              'label': 'Ingresso',
            }
          ],
          'edges': [],
          'pois': [
            {
              'id': 'poi-1',
              'node_id': 'kiosk-0',
              'floor_id': 'f0',
              'name': 'Reception',
              'category': 'info',
            }
          ],
        }
      ],
      'template': {
        'id': 'tpl-1',
        'name': 'Kiosk',
        'width': 1920,
        'height': 1080,
        'zones': [
          {
            'id': 'z-1',
            'name': 'Main',
            'x': 0,
            'y': 0,
            'w': 1,
            'h': 1,
            'z_index': 1,
            'playlist_id': 'pl-1',
          }
        ],
      },
      'playlists': [
        {
          'id': 'pl-1',
          'name': 'Wayfinder PL',
          'sync_enabled': false,
          'epoch_anchor_ms': 1767225600000,
          'items': [
            {
              'id': 'it-wf',
              'type': 'wayfinder',
              'wayfinder_building_id': 'bldg-hq',
              'duration_ms': 15000,
              'order': 0,
            }
          ],
        }
      ],
      'assets': [],
    });

    expect(manifest.videowallTile, isNotNull);
    expect(manifest.videowallTile!.wallId, 'vw-1');
    expect(manifest.videowallTile!.row, 1);
    expect(manifest.videowallTile!.col, 1);
    expect(manifest.wayfinderBuildings.length, 1);
    expect(manifest.wayfinderBuildings.first.id, 'bldg-hq');
    expect(manifest.playlists.first.items.first.type, 'wayfinder');
    expect(manifest.playlists.first.items.first.wayfinderBuildingId, 'bldg-hq');
  });

  testWidgets('ZonePlayer embeds WayfinderView offline for type=wayfinder playlist items',
      (WidgetTester tester) async {
    tester.view.physicalSize = const Size(1280, 720);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() => tester.view.resetPhysicalSize());

    const bldg = WayfinderBuilding(
      id: 'bldg-hq',
      name: 'Campus Offline',
      defaultLocale: 'it',
      floors: [
        WayfinderFloor(id: 'f0', level: 0, label: 'Piano Terra', widthM: 50, heightM: 30),
      ],
      nodes: [
        WayfinderNode(
          id: 'kiosk-0',
          floorId: 'f0',
          x: 10,
          y: 15,
          kind: 'kiosk',
          accessible: true,
          label: 'Ingresso',
        ),
      ],
      edges: [],
      pois: [
        WayfinderPoi(
          id: 'poi-reception',
          nodeId: 'kiosk-0',
          floorId: 'f0',
          name: 'Reception Centrale',
          category: 'info',
        ),
      ],
    );

    const zone = ZoneSpec(
      id: 'z-1',
      name: 'Wayfinder Zone',
      x: 0,
      y: 0,
      w: 1,
      h: 1,
      zIndex: 1,
      audioEnabled: false,
      volume: 0,
      interactive: true,
      playlistId: 'pl-wf',
    );

    const playlist = PlaylistSpec(
      id: 'pl-wf',
      name: 'Wayfinder Playlist',
      syncEnabled: false,
      epochAnchorMs: 1767225600000,
      items: [
        PlaylistItemSpec(
          id: 'it-wf-1',
          type: 'wayfinder',
          wayfinderBuildingId: 'bldg-hq',
          durationMs: 30000,
          transition: 'fade',
          order: 0,
        ),
      ],
    );

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SizedBox(
            width: 1280,
            height: 720,
            child: ZonePlayer(
              zone: zone,
              playlist: playlist,
              assetsById: const {},
              wayfinderBuildingsById: const {'bldg-hq': bldg},
              pwaBaseUrl: 'https://signage.local',
              locale: 'it',
              signedEnvelope: null,
              pinnedServerPubKey: null,
              gate: null,
              clock: _FixedClock(),
              enableMediaKit: false,
            ),
          ),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 100));

    expect(find.byType(WayfinderView), findsOneWidget);
    expect(find.textContaining('Reception Centrale'), findsWidgets);
  });
}
