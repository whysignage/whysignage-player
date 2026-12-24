import 'dart:convert';

import 'package:crypto/crypto.dart';

/// Stable revision of signed assets and their display configuration. Sorting
/// keeps an unrelated change in manifest asset ordering from reloading a widget.
String pluginWidgetRevision(Iterable<String> signedAssetDescriptions) {
  final sorted = signedAssetDescriptions.toList()..sort();
  return sha256.convert(utf8.encode(jsonEncode(sorted))).toString();
}

/// Preserve the original plugin entrypoint's query and fragment (for example,
/// Matchday's game identifier), adding a revision to invalidate the WebView.
Uri localPluginWidgetUri(Uri local, Uri? original, String? revision) {
  final query = <String>[
    if (original != null && original.hasQuery) original.query,
    if (revision != null && revision.isNotEmpty)
      '_ws_revision=${Uri.encodeQueryComponent(revision)}',
  ].join('&');
  return local.replace(
    query: query.isEmpty ? null : query,
    fragment: original?.hasFragment == true ? original!.fragment : null,
  );
}

/// Inject only context received in the verified signed manifest, before any
/// plugin script executes. Encode HTML-sensitive characters to prevent a config
/// value from terminating the script element or injecting markup.
String injectVerifiedPluginWidgetContext(
  String html,
  Map<String, dynamic> context,
) {
  final encoded = jsonEncode(context)
      .replaceAll('<', r'\u003c')
      .replaceAll('>', r'\u003e')
      .replaceAll('&', r'\u0026')
      .replaceAll('\u2028', r'\u2028')
      .replaceAll('\u2029', r'\u2029');
  final tag = '<script>window.__WHYSIGNAGE_CONTEXT__='
      'Object.assign(window.__WHYSIGNAGE_CONTEXT__||{},$encoded);</script>';
  final head = RegExp(r'<head\b[^>]*>', caseSensitive: false).firstMatch(html);
  return head == null ? '$tag\n$html' : html.replaceRange(head.end, head.end, tag);
}
