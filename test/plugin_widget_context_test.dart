import 'package:flutter_test/flutter_test.dart';
import 'package:whysignage_player/core/cache/plugin_widget_context.dart';
import 'package:whysignage_player/core/models/manifest.dart';

void main() {
  test('signed public configuration survives the asset model round trip', () {
    final asset = AssetSpec.fromJson({
      'id': 'plugin-asset:example:index.html',
      'plugin_widget_context': {
        'pluginId': 'example',
        'config': {'text': 'Updated ticker'},
      },
    });
    expect(asset.pluginWidgetContext?['config'], {'text': 'Updated ticker'});
    expect(asset.toJson()['plugin_widget_context'], asset.pluginWidgetContext);
  });

  test('injects configuration before scripts and prevents script breakout', () {
    final html = injectVerifiedPluginWidgetContext(
      '<html><head lang="en"><script>runWidget()</script></head></html>',
      {'pluginId': 'example', 'config': {'text': '</script><img src=x>'}},
    );
    expect(html.indexOf('__WHYSIGNAGE_CONTEXT__'), lessThan(html.indexOf('runWidget()')));
    expect(html, contains(r'\u003c/script\u003e'));
    expect(html, isNot(contains('</script><img')));
  });

  test('local widget URL retains Matchday game ID and original query', () {
    final url = localPluginWidgetUri(
      Uri.parse('http://127.0.0.1:18080/plugins/example/index.html'),
      Uri.parse('/api/v1/device/plugins/example/assets/index.html?team=A%26B#game-42'),
      'revision-2',
    );
    expect(url.queryParameters['team'], 'A&B');
    expect(url.queryParameters['_ws_revision'], 'revision-2');
    expect(url.fragment, 'game-42');
  });

  test('revision is stable under asset reorder and changes on config edit', () {
    expect(pluginWidgetRevision(['a', 'b']), pluginWidgetRevision(['b', 'a']));
    expect(pluginWidgetRevision(['a', 'config1']), isNot(pluginWidgetRevision(['a', 'config2'])));
  });
}
