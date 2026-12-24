import 'package:flutter/widgets.dart';
import 'package:flutter_inappwebview_platform_interface/flutter_inappwebview_platform_interface.dart';

/// Retain the native Windows view across rebuilds until its zone is removed.
class WindowsWebViewHost extends StatefulWidget {
  const WindowsWebViewHost(this.params, {super.key});
  final PlatformInAppWebViewWidgetCreationParams params;
  @override
  State<WindowsWebViewHost> createState() => _WindowsWebViewHostState();
}

class _WindowsWebViewHostState extends State<WindowsWebViewHost> {
  late final _view = PlatformInAppWebViewWidget(widget.params);
  @override
  Widget build(BuildContext context) => _view.build(context);
  @override
  void dispose() {
    _view.dispose();
    super.dispose();
  }
}
