import 'package:material_ui/material_ui.dart';
import 'package:whysignage_player/features/player/signage_webview.dart';

void main() {
  runApp(
    const Directionality(
      textDirection: TextDirection.ltr,
      child: ColoredBox(
        color: Color(0xff000000),
        child: Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              SizedBox(
                width: 337.5,
                height: 320,
                child: SignageWebView(
                  url: 'http://127.0.0.1:51363/edge.html',
                  zoneId: 'fractional',
                ),
              ),
              SizedBox(height: 10),
              SizedBox(
                width: 337,
                height: 180.5,
                child: SignageWebView(
                  url: 'http://127.0.0.1:51363/edge.html',
                  zoneId: 'integer',
                ),
              ),
            ],
          ),
        ),
      ),
    ),
  );
}
