import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:whysignage_player/core/models/manifest.dart';
import 'package:whysignage_player/core/network/supervisor_bridge.dart';

void main() {
  test('DisplayOutputSpec serializes extended_videowall mode and bezel_config', () {
    final out = DisplayOutputSpec.fromJson({
      'id': 'out-1',
      'output_port': 'HDMI-2',
      'name': 'Left Videowall Tile',
      'template_id': 'tpl-wall',
      'resolution': '1920x1080',
      'orientation': 'landscape',
      'x_offset': 0,
      'y_offset': 0,
      'mode': 'extended_videowall',
      'bezel_config': {
        'right_mm': 12.5,
        'total_canvas_width_px': 3840,
        'total_canvas_height_px': 1080,
      },
      'enabled': true,
    });

    expect(out.mode, equals('extended_videowall'));
    expect(out.bezelConfig?.rightMm, equals(12.5));
    expect(out.bezelConfig?.totalCanvasWidthPx, equals(3840));
    final encoded = out.toJson();
    expect(encoded['mode'], equals('extended_videowall'));
    expect((encoded['bezel_config'] as Map)['total_canvas_height_px'], equals(1080));
  });

  test('SupervisorBridge executes remote shell, fetches logs and support bundle ZIP', () async {
    final mockZip = Uint8List.fromList([80, 75, 3, 4, 1, 2, 3]);
    final client = MockClient((req) async {
      switch (req.url.path) {
        case '/healthz':
          return http.Response('{"status":"ok"}', 200);
        case '/local/v1/shell/exec':
          final body = jsonDecode(req.body) as Map<String, dynamic>;
          return http.Response(
            jsonEncode({
              'exit_code': 0,
              'stdout': 'ok:${body['command']}',
              'stderr': '',
              'duration_ms': 4,
            }),
            200,
          );
        case '/local/v1/logs':
          return http.Response(
            jsonEncode([
              {
                'timestamp': '2026-11-29T10:30:00Z',
                'level': 'info',
                'source': 'supervisor',
                'message': 'ready',
              }
            ]),
            200,
          );
        case '/local/v1/support-bundle.zip':
          return http.Response.bytes(mockZip, 200);
        default:
          return http.Response('not found', 404);
      }
    });

    final bridge = SupervisorBridge(client: client);
    final sh = await bridge.execShellCommand('uname -a', timeoutSec: 5);
    expect(sh?['exit_code'], equals(0));
    expect(sh?['stdout'], equals('ok:uname -a'));

    final logs = await bridge.fetchLogs(tail: 50);
    expect(logs?.length, equals(1));
    expect(logs?.first['message'], equals('ready'));

    final bundle = await bridge.fetchSupportBundleBytes();
    expect(bundle, equals(mockZip));
  });
}
