import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:webview_flutter/webview_flutter.dart';

import 'interactive_controller.dart';

typedef DeeplinkHandler = void Function(Uri uri);

/// Store-Safe WebView adapter supporting whysignage:// allowlist interception and Linux offscreen PoC fallback.
class SignageWebView extends StatefulWidget {
  final String url;
  final bool interactive;
  final List<String> allowedActions;
  final DeeplinkHandler? onDeeplink;
  final int sessionResetVersion;

  const SignageWebView({
    super.key,
    required this.url,
    this.interactive = false,
    this.allowedActions = const [],
    this.onDeeplink,
    this.sessionResetVersion = 0,
  });

  /// Evaluates whether a whysignage:// URI is permitted by the zone's allowlist.
  static bool isActionAllowed(Uri uri, List<String> allowedActions) {
    return InteractiveController.isActionAllowed(uri, allowedActions);
  }

  @override
  State<SignageWebView> createState() => _SignageWebViewState();
}

class _SignageWebViewState extends State<SignageWebView> {
  WebViewController? _controller;

  bool get _supportsInlineWebView =>
      Platform.isAndroid || Platform.isIOS || Platform.isMacOS || Platform.isWindows;

  @override
  void initState() {
    super.initState();
    if (_supportsInlineWebView) {
      try {
        final ctrl = WebViewController()
          ..setJavaScriptMode(JavaScriptMode.unrestricted)
          ..setNavigationDelegate(
            NavigationDelegate(
              onNavigationRequest: (req) {
                final uri = Uri.tryParse(req.url);
                if (uri != null && uri.scheme == 'whysignage') {
                  if (SignageWebView.isActionAllowed(uri, widget.allowedActions)) {
                    widget.onDeeplink?.call(uri);
                  }
                  return NavigationDecision.prevent;
                }
                return NavigationDecision.navigate;
              },
            ),
          );
        final parsed = Uri.tryParse(widget.url);
        if (parsed != null) {
          ctrl.loadRequest(parsed);
        }
        _controller = ctrl;
      } catch (_) {
        // Fallback cleanly in widget test environments without platform WebView impl.
        _controller = null;
      }
    }
  }

  @override
  void didUpdateWidget(covariant SignageWebView oldWidget) {
    super.didUpdateWidget(oldWidget);
    final ctrl = _controller;
    if (ctrl == null) return;
    if (oldWidget.sessionResetVersion != widget.sessionResetVersion) {
      ctrl.clearCache();
      ctrl.clearLocalStorage();
      final parsed = Uri.tryParse(widget.url);
      if (parsed != null) {
        ctrl.loadRequest(parsed);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_controller != null) {
      return IgnorePointer(
        ignoring: !widget.interactive,
        child: WebViewWidget(controller: _controller!),
      );
    }

    // Linux Desktop offscreen texture / headless fallback representation (see docs/LINUX_POC.md).
    return IgnorePointer(
      ignoring: !widget.interactive,
      child: Container(
        color: const Color(0xCC0F172A),
        padding: const EdgeInsets.all(16),
        child: Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.public, color: Color(0xFF818CF8), size: 32),
              const SizedBox(height: 8),
              const Text(
                'WebView / Plugin Widget',
                style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold),
              ),
              const SizedBox(height: 4),
              Text(
                widget.url,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(color: Color(0xFF94A3B8), fontSize: 12),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
