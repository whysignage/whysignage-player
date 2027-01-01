import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:whysignage_player/features/player/signage_webview.dart';

void main() {
  testWidgets(
    'macOS uses integral web view dimensions inside fractional zones',
    (tester) async {
      const key = ValueKey('view');
      for (final size in [
        const Size(337.5, 600),
        const Size(800, 449.75),
        const Size(800, 450),
      ]) {
        await tester.pumpWidget(
          Center(
            child: SizedBox.fromSize(
              size: size,
              child: const MacWebViewBounds(child: SizedBox.expand(key: key)),
            ),
          ),
        );
        expect(tester.getSize(find.byType(MacWebViewBounds)), size);
        expect(
          tester.getSize(find.byKey(key)),
          Size(size.width.floorToDouble(), size.height.floorToDouble()),
        );
      }
    },
  );
}
